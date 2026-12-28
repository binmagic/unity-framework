/**
 * [INPUT]: 依赖 GameAgentObserve(相机/屏幕点/对象查找)、GameAgentProtocol(GameAgentFault)、
 *          UnityEngine.UI(Button)、UnityEngine.EventSystems(EventSystem/PointerEventData/ExecuteEvents)
 * [OUTPUT]: 对外提供 GameAgentInput（click 注入：选点 → 射线命中校验 → ExecuteEvents 派发 → direct 兜底路由）
 * [POS]: game-mcp 桥的输入注入原语。旧输入栈（activeInputHandler: 0）下 Input.mousePosition 不可写，
 *        只能走 EventSystem 射线 + ExecuteEvents，这是「与玩家同通路」的可实现上限（技术实现 §0.5 / §5.1）
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 路由语义：
 *   Injected      —— 射线命中目标（或其后代）且存在指针 handler，走 ExecuteEvents 派发；bypassUi = false
 *   NativeDirect  —— 射线打不到或没有 handler，但目标上有原生 Button，直接 onClick.Invoke()；bypassUi = true
 *   LuaDirect     —— 连原生 Button 都没有，交给调用方调 GameAgent.DirectClick（Lua 组件 Click()）；bypassUi = true
 * 遮挡（选中的点首个命中不是目标或其后代）不做任何注入，回 NODE_OCCLUDED 并把遮挡者交给调用方写回执。
 *
 * 选点语义：
 *   显式 point    —— 调用方给了 rect 内归一化点（nx, ny ∈ 0..1，左上原点），只用这一个点，被挡即 NODE_OCCLUDED。
 *   自动（默认）  —— 先试中心；中心被更高层元素挡住时，在 rect 内按「离中心由近到远」采样，
 *                    取第一个命中目标自身或其后代的点。这与人类「点可见部分」一致：
 *                    全屏遮罩（Mask）+ 居中面板（Panel）的常见弹窗结构，点中心必然被 Panel 挡住，
 *                    但点面板外的遮罩区域是有效的。全部候选点都被挡才回 NODE_OCCLUDED（绝不穿透）。
 *                    实际点会随回执 hitPoint / pointAdjusted 返回，Agent 可审计。
 *
 * 射线兜底：EventSystem.RaycastAll 会因坏预制体抛异常（缺 CanvasRenderer 的占位对象）。
 *   异常一律吞掉并按「打不到任何元素」的保守语义处理，连续失败后熔断若干帧，
 *   绝不让异常冒出去打断主线程泵（那会让正在处理的请求挂死到超时）。
 */

using System;
using System.Collections.Generic;
using UnityEngine;
using UnityEngine.EventSystems;
using UnityEngine.UI;

/// <summary>click 的执行路由。</summary>
public enum GameAgentClickRoute
{
    /// <summary>未执行（被遮挡 / 出错）。</summary>
    None,

    /// <summary>走射线 + ExecuteEvents 注入。</summary>
    Injected,

    /// <summary>绕过射线直接调原生 Button.onClick。</summary>
    NativeDirect,

    /// <summary>绕过射线，由调用方调 Lua 组件的 Click()。</summary>
    LuaDirect
}

/// <summary>一次 click 的执行结果。</summary>
public sealed class GameAgentClickOutcome
{
    public GameAgentClickRoute Route = GameAgentClickRoute.None;

    /// <summary>射线首个命中的对象（未命中为 null）。</summary>
    public GameObject Hit;

    /// <summary>遮挡者（被挡时非空）。</summary>
    public GameObject Occluder;

    public string HitPath;
    public string OccluderPath;

    /// <summary>实际点击点（rect 内归一化，左上原点）。</summary>
    public float PointX = 0.5f;

    public float PointY = 0.5f;

    /// <summary>实际点击点是否偏离了 rect 中心（自动采样命中时为 true）。</summary>
    public bool PointAdjusted;

    /// <summary>是否绕过了射线（回执 bypassUi）。</summary>
    public bool BypassUi
    {
        get { return Route != GameAgentClickRoute.Injected; }
    }
}

/// <summary>输入注入原语。</summary>
public static class GameAgentInput
{
    private static readonly List<RaycastResult> RaycastResults = new List<RaycastResult>(32);

    /// <summary>
    /// 射线专用 PointerEventData 池（T8.2）：observe 对每个控件采 25 个点，
    /// HasReachablePoint / TryRaycastFirst 每次 new 会在稳态制造大量 GC。
    /// 这两个函数只做 SafeRaycastAll，不派发事件、也不跨帧持有状态，可安全复用。
    /// click / drag 的 PointerEventData 带按压与拖拽状态，不进这个池。
    /// </summary>
    private static readonly Dictionary<EventSystem, PointerEventData> RaycastPedByEs =
        new Dictionary<EventSystem, PointerEventData>();

    private static PointerEventData GetRaycastPed(EventSystem es)
    {
        PointerEventData ped;
        if (!RaycastPedByEs.TryGetValue(es, out ped) || ped == null)
        {
            ped = new PointerEventData(es);
            RaycastPedByEs[es] = ped;
        }

        ped.Reset();
        return ped;
    }

    /// <summary>自动采样的网格档位（每档内缩比例），中心点单列。</summary>
    private static readonly float[] SampleInset = { 0.1f, 0.25f, 0.4f };

    /// <summary>自动采样的候选点缓存（首次使用时生成，按离中心距离升序）。</summary>
    private static float[] candidateCache;

    /// <summary>
    /// 射线熔断：连续失败这么多帧后，本帧起跳过射线直接走保守语义。
    /// 工程里一个坏预制体（缺 CanvasRenderer 的占位对象）会让 GraphicRaycaster.Raycast 每次都抛，
    /// 而 observe 每帧对每个节点要采 25 个点——等于桥自己每帧造几百条异常把事件环刷爆。
    /// </summary>
    private const int RaycastCircuitBreakFrames = 30;

    /// <summary>上次射线抛异常的帧号（-1 表示没有）。</summary>
    private static int raycastFailFrame = -1;

    /// <summary>累计射线异常次数（诊断用）。</summary>
    private static int raycastFailures;

    /// <summary>累计因熔断而跳过射线的次数（诊断用）。</summary>
    private static int raycastSkipped;

    /// <summary>射线异常总次数（诊断用）。</summary>
    public static int RaycastFailures
    {
        get { return raycastFailures; }
    }

    /// <summary>因熔断跳过射线的次数（诊断用）。</summary>
    public static int RaycastSkipped
    {
        get { return raycastSkipped; }
    }

    /// <summary>重置复用缓冲（退出播放态 / 域重载）。</summary>
    public static void Reset()
    {
        RaycastResults.Clear();
        raycastFailFrame = -1;
        raycastFailures = 0;
        raycastSkipped = 0;
    }

    /// <summary>
    /// 带兜底的 RaycastAll。返回 false 表示本次射线不可信（异常或熔断），调用方必须按
    /// 「打不到任何元素」的保守语义处理，绝不能当作「命中了别的东西」。
    /// </summary>
    private static bool SafeRaycastAll(EventSystem es, PointerEventData ped)
    {
        RaycastResults.Clear();

        if (raycastFailFrame >= 0 && Time.frameCount - raycastFailFrame < RaycastCircuitBreakFrames)
        {
            raycastSkipped++;
            return false;
        }

        try
        {
            es.RaycastAll(ped, RaycastResults);
            return true;
        }
        catch (Exception e)
        {
            // 坏预制体 / 缺失组件会让射线抛异常。不能让异常冒出去打断泵的请求处理（请求会挂死到超时）。
            RaycastResults.Clear();
            raycastFailures++;
            raycastFailFrame = Time.frameCount;
            GameAgentLog.VerboseLog("射线异常（已熔断 " + RaycastCircuitBreakFrames + " 帧）: " + e.Message);
            return false;
        }
    }

    /// <summary>
    /// 对目标执行一次左键点击。
    /// point 为 null 表示自动选点（中心优先，被挡则 rect 内采样）；否则只用该点。
    /// 返回 false 表示未执行任何注入（遮挡 / 环境缺失），fault 已填好错误码。
    /// </summary>
    public static bool TryClick(GameObject target, float[] point, out GameAgentClickOutcome outcome, out GameAgentFault fault)
    {
        outcome = new GameAgentClickOutcome();
        fault = null;

        if (target == null)
        {
            fault = GameAgentFault.Create("NODE_NOT_FOUND", "目标对象已销毁", "重新 game_observe，用 filter 找");
            return false;
        }

        EventSystem es = EventSystem.current;
        if (es == null)
        {
            fault = GameAgentFault.Create("GAME_ERROR", "场景里没有 EventSystem，无法注入指针事件",
                "确认 UI 环境已就绪（进入 Play 且 UIManager 已起）");
            return false;
        }

        RectTransform rt = target.transform as RectTransform;
        if (rt == null)
        {
            fault = GameAgentFault.Create("NODE_NOT_VISIBLE", "目标没有 RectTransform，无法定位点击点",
                "看 hints 与 window 视图确认原因");
            return false;
        }

        Camera uiCamera = GameAgentObserve.ResolveUiCamera();

        float[] candidates = point != null ? new[] { point[0], point[1] } : Candidates();

        PointerEventData ped = new PointerEventData(es)
        {
            button = PointerEventData.InputButton.Left,
            clickCount = 1,
            clickTime = Time.unscaledTime,
            pointerId = PointerInputModule.kMouseLeftId,
            eligibleForClick = true
        };

        // 记第一个「打不到任何元素」的候选点：没有命中目标但也没被别的元素挡住时走 direct 兜底。
        bool hasMiss = false;
        float missX = 0.5f;
        float missY = 0.5f;

        GameObject firstOccluder = null;
        string firstOccluderPath = null;

        for (int i = 0; i < candidates.Length; i += 2)
        {
            float nx = candidates[i];
            float ny = candidates[i + 1];

            Vector2 screenPoint;
            if (!GameAgentObserve.TryGetScreenPoint(rt, uiCamera, nx, ny, out screenPoint))
            {
                continue;
            }

            ped.position = screenPoint;
            ped.pressPosition = screenPoint;

            // 射线不可信（异常 / 熔断）时按「打不到任何元素」处理，落到下面的 direct 兜底。
            if (!SafeRaycastAll(es, ped))
            {
                if (!hasMiss)
                {
                    hasMiss = true;
                    missX = nx;
                    missY = ny;
                }

                continue;
            }

            GameObject hit = RaycastResults.Count > 0 ? RaycastResults[0].gameObject : null;

            GameAgentLog.VerboseLog("click 候选点 (" + nx.ToString("F2") + "," + ny.ToString("F2") + ") 命中 " +
                (hit == null ? "<无>" : PathOf(hit.transform)) + " / 目标 " + target.name);

            if (hit == null)
            {
                if (!hasMiss)
                {
                    hasMiss = true;
                    missX = nx;
                    missY = ny;
                }

                continue;
            }

            // 命中校验：首个结果不是目标自身或其后代 → 该点被遮挡，绝不穿透。
            if (hit != target && !hit.transform.IsChildOf(target.transform))
            {
                if (firstOccluder == null)
                {
                    firstOccluder = hit;
                    firstOccluderPath = PathOf(hit.transform);
                }

                continue;
            }

            outcome.Hit = hit;
            outcome.HitPath = PathOf(hit.transform);
            outcome.PointX = nx;
            outcome.PointY = ny;
            outcome.PointAdjusted = point == null && (Mathf.Abs(nx - 0.5f) > 0.0001f || Mathf.Abs(ny - 0.5f) > 0.0001f);

            return Inject(es, ped, target, hit, outcome, out fault);
        }

        // 所有候选点都被更高层元素挡住 → NODE_OCCLUDED（报中心/显式点对应的遮挡者）。
        if (firstOccluder != null)
        {
            outcome.Occluder = firstOccluder;
            outcome.OccluderPath = firstOccluderPath;
            fault = GameAgentFault.Create("NODE_OCCLUDED",
                "目标被更高层元素挡住: " + firstOccluder.name,
                "先处理挡住的弹窗/引导（回执附遮挡者）");
            return false;
        }

        // 射线打不到目标（无 Graphic / 被 CanvasGroup 屏蔽）但也没被挡住 → direct 兜底。
        outcome.PointX = hasMiss ? missX : 0.5f;
        outcome.PointY = hasMiss ? missY : 0.5f;
        outcome.PointAdjusted = hasMiss && (Mathf.Abs(missX - 0.5f) > 0.0001f || Mathf.Abs(missY - 0.5f) > 0.0001f);

        return Direct(target, outcome, out fault);
    }

    /// <summary>命中目标后的注入：优先 ExecuteEvents（与玩家同通路），无 handler 才落 direct 兜底。</summary>
    private static bool Inject(
        EventSystem es,
        PointerEventData ped,
        GameObject target,
        GameObject hit,
        GameAgentClickOutcome outcome,
        out GameAgentFault fault)
    {
        fault = null;

        GameObject downHandler = ExecuteEvents.GetEventHandler<IPointerDownHandler>(hit);
        GameObject upHandler = ExecuteEvents.GetEventHandler<IPointerUpHandler>(hit);
        GameObject clickHandler = ExecuteEvents.GetEventHandler<IPointerClickHandler>(hit);

        if (downHandler == null && upHandler == null && clickHandler == null)
        {
            return Direct(target, outcome, out fault);
        }

        ped.pointerCurrentRaycast = RaycastResults[0];
        ped.pointerPressRaycast = RaycastResults[0];

        ExecuteEvents.ExecuteHierarchy(hit, ped, ExecuteEvents.pointerEnterHandler);

        ExecuteEvents.ExecuteHierarchy(hit, ped, ExecuteEvents.pointerDownHandler);
        ped.pointerPress = downHandler;

        ExecuteEvents.ExecuteHierarchy(hit, ped, ExecuteEvents.pointerUpHandler);

        if (clickHandler != null)
        {
            ExecuteEvents.Execute(clickHandler, ped, ExecuteEvents.pointerClickHandler);
        }

        ped.pointerPress = null;
        ped.eligibleForClick = false;

        ExecuteEvents.ExecuteHierarchy(hit, ped, ExecuteEvents.pointerExitHandler);

        outcome.Route = GameAgentClickRoute.Injected;
        return true;
    }

    /// <summary>direct 兜底：原生 Button.onClick，否则交给调用方走 Lua 组件 Click()。</summary>
    private static bool Direct(GameObject target, GameAgentClickOutcome outcome, out GameAgentFault fault)
    {
        fault = null;

        Button button = target.GetComponent<Button>();
        if (button == null)
        {
            button = target.GetComponentInChildren<Button>(true);
        }

        if (button != null && button.onClick != null)
        {
            button.onClick.Invoke();
            outcome.Route = GameAgentClickRoute.NativeDirect;
            return true;
        }

        // 交给调用方走 Lua 组件的 Click()。
        outcome.Route = GameAgentClickRoute.LuaDirect;
        return true;
    }

    /// <summary>命中对象是否是目标自身或其后代（按钮上的文字 / 图标算命中）。</summary>
    public static bool HitsTarget(GameObject hit, GameObject target)
    {
        return hit != null && target != null &&
               (hit == target || hit.transform.IsChildOf(target.transform));
    }

    /// <summary>
    /// 探测：目标 rect 内是否存在「射线命中目标自身或后代」的点。
    /// 给 observe 的遮挡判定复用，语义与 click 选点同源（中心优先，被挡则 rect 内采样）——
    /// 否则「全屏遮罩 + 居中面板」这类结构会因为中心被挡而被误判为完全不可点。
    /// 任一候选点射线打不到任何元素时按「未遮挡」处理（与既有保守语义一致）。
    /// </summary>
    public static bool HasReachablePoint(GameObject target, RectTransform rt, Camera camera, EventSystem es)
    {
        if (target == null || rt == null || es == null)
        {
            return false;
        }

        float[] candidates = Candidates();
        PointerEventData ped = GetRaycastPed(es);

        for (int i = 0; i < candidates.Length; i += 2)
        {
            Vector2 screenPoint;
            if (!GameAgentObserve.TryGetScreenPoint(rt, camera, candidates[i], candidates[i + 1], out screenPoint))
            {
                continue;
            }

            ped.Reset();
            ped.position = screenPoint;

            if (!SafeRaycastAll(es, ped))
            {
                // 射线不可信（异常 / 熔断）：无法证明被遮挡，按既有保守语义视为未遮挡。
                // 不能继续采完 25 个点——那等于每帧再主动触发上百次异常。
                return true;
            }

            GameObject hit = RaycastResults.Count > 0 ? RaycastResults[0].gameObject : null;
            if (hit == null)
            {
                // 没有任何元素命中（可能整块被 CanvasGroup 屏蔽），保守视为未遮挡。
                return true;
            }

            if (HitsTarget(hit, target))
            {
                return true;
            }
        }

        return false;
    }

    /// <summary>
    /// 自动模式的候选点：中心优先，其后是三档内缩网格，按离中心距离升序。
    /// 相对 rect 归一化（左上原点），内缩避免贴边被相邻元素截走。
    /// </summary>
    private static float[] Candidates()
    {
        if (candidateCache != null)
        {
            return candidateCache;
        }

        List<float[]> points = new List<float[]>();
        points.Add(new[] { 0.5f, 0.5f });

        for (int ring = 0; ring < SampleInset.Length; ring++)
        {
            float inset = SampleInset[ring];
            float low = inset;
            float high = 1f - inset;

            // 3x3 网格（去掉中心，中心已单列）
            for (int iy = 0; iy < 3; iy++)
            {
                for (int ix = 0; ix < 3; ix++)
                {
                    if (ix == 1 && iy == 1)
                    {
                        continue;
                    }

                    float nx = ix == 0 ? low : (ix == 1 ? 0.5f : high);
                    float ny = iy == 0 ? low : (iy == 1 ? 0.5f : high);
                    points.Add(new[] { nx, ny });
                }
            }
        }

        // 中心已在首位，其余按离中心距离升序（稳定排序，保留插入次序作为次级键）。
        List<float[]> rest = points.GetRange(1, points.Count - 1);
        rest.Sort((a, b) =>
        {
            float da = (a[0] - 0.5f) * (a[0] - 0.5f) + (a[1] - 0.5f) * (a[1] - 0.5f);
            float db = (b[0] - 0.5f) * (b[0] - 0.5f) + (b[1] - 0.5f) * (b[1] - 0.5f);
            return da.CompareTo(db);
        });

        float[] flat = new float[points.Count * 2];
        flat[0] = 0.5f;
        flat[1] = 0.5f;
        for (int i = 0; i < rest.Count; i++)
        {
            flat[(i + 1) * 2] = rest[i][0];
            flat[(i + 1) * 2 + 1] = rest[i][1];
        }

        candidateCache = flat;
        return candidateCache;
    }

    /// <summary>
    /// 在屏幕点做一次射线，返回首个命中。
    /// 射线不可信（异常 / 熔断）或什么都没打到时返回 false——调用方必须按「打不到」处理，
    /// 不能把不可信的射线当成「命中了别的东西」。
    /// </summary>
    public static bool TryRaycastFirst(Vector2 screenPoint, out RaycastResult first)
    {
        first = default(RaycastResult);

        EventSystem es = EventSystem.current;
        if (es == null)
        {
            return false;
        }

        PointerEventData ped = GetRaycastPed(es);
        ped.position = screenPoint;
        if (!SafeRaycastAll(es, ped) || RaycastResults.Count == 0)
        {
            return false;
        }

        first = RaycastResults[0];
        return true;
    }

    /// <summary>节点自身或祖先上是否有 ScrollRect（决定 drag 回执标 scroll 还是 gesture）。</summary>
    public static ScrollRect FindScrollRect(GameObject go)
    {
        if (go == null)
        {
            return null;
        }

        ScrollRect scroll = go.GetComponent<ScrollRect>();
        if (scroll != null)
        {
            return scroll;
        }

        return go.GetComponentInParent<ScrollRect>();
    }

    /// <summary>对象的层级路径（根/子/孙），用于回执里描述命中与遮挡者。</summary>
    public static string PathOf(Transform transform)
    {
        if (transform == null)
        {
            return null;
        }

        List<string> segments = new List<string>(8);
        Transform cursor = transform;
        int guard = 0;
        while (cursor != null && guard < 32)
        {
            segments.Add(cursor.name);
            cursor = cursor.parent;
            guard++;
        }

        segments.Reverse();
        return string.Join("/", segments.ToArray());
    }
}
