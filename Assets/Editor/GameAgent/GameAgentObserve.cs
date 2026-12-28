/**
 * [INPUT]: 依赖 GameAgentLua（C#→Lua 调用）、GameAgentJson、GameAgentProtocol、GameAgentLog、
 *          UnityEngine(Transform/RectTransform/Camera/Screen)、UnityEngine.UI、UnityEngine.EventSystems
 * [OUTPUT]: 对外提供 GameAgentObserve（observe 分发、快照获取 TrySnapshot、Lua 快照富化、归一化 rect、
 *          射线遮挡判定、100ms 节流缓存、seq 分配、seq→digest 历史供 expectSeq 校验、
 *          单请求主线程预算 16ms 超时降级 partial + truncated）
 * [POS]: game-mcp 桥的观察能力实现。Lua provider 出语义与结构，本类补几何与命中（Lua 侧无法构造 Vector3[]，见 Provider/Tree.lua）
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 分工边界：
 *   Lua 侧  —— 窗口栈、组件表 + UGUI 补扫、nodeId、kind/label/state/value、digest、排序、裁剪
 *   桥侧    —— 按 instanceId 取对象算归一化 rect、EventSystem 射线校验遮挡、seq 分配、节流缓存
 *
 * M3 起 TrySnapshot 也供 GameAgentAct 复用（动作前置解析与动作后回执都要拿快照），
 * 动作路径必须 bypassCache，否则节流窗口内会拿到动作前的旧快照。
 *
 * M4 起 TrySnapshot 取快照前先拉一次事件环（GameAgentEvents.Pump），保证契约要求的
 * 「快照的 seq ≥ 已发生事件」；BuildStateSummary 抽成公共方法供 act 回执与 wait 结果共用。
 *
 * M8 起 EnrichControls 受单请求主线程预算（RequestBudgetMs）约束：超预算立即停止几何富化，
 * 返回 partial + truncated，把未核验的控件标为省略，而不是硬等或让 Editor 卡住。
 */

using System;
using System.Collections.Generic;
using UnityEngine;
using UnityEngine.EventSystems;
using UnityEngine.UI;

/// <summary>observe 的桥侧实现。</summary>
public static class GameAgentObserve
{
    /// <summary>节流窗口（契约 observe.throttleMs）。</summary>
    public const int ThrottleMs = 100;

    /// <summary>单请求主线程预算（T8.2）：几何富化超过此值降级返回 partial + truncated。</summary>
    public const double RequestBudgetMs = 16.0;

    /// <summary>seq → digest 历史容量（供 act 的 expectSeq 校验）。</summary>
    private const int DigestHistoryCapacity = 128;

    private static readonly Vector3[] WorldCorners = new Vector3[4];

    private static string cachedKey;

    /// <summary>
    /// 节流缓存存的是 result 本体而不是整条响应：JSON-RPC 信封里的 id 属于当次请求，
    /// 直接重放整条响应会让客户端等不到自己那个 id（表现为请求"卡死"直到连接被拆）。
    /// </summary>
    private static GameAgentJson cachedResult;

    private static long cachedAtTicks;

    /// <summary>缓存建立时的事件入环计数；变了就说明缓存已落后于事件，必须重采。</summary>
    private static long cachedAppendedCount;

    /// <summary>seq 由桥统一分配（契约 Snapshot.seq）。M2 无事件环，先按 observe 次数单调递增。</summary>
    private static long seqCounter;

    private static readonly Dictionary<long, string> DigestHistory = new Dictionary<long, string>();

    private static readonly List<long> DigestHistoryOrder = new List<long>();

    /// <summary>当前 seq。</summary>
    public static long CurrentSeq
    {
        get { return seqCounter; }
    }

    /// <summary>分配下一个 seq。</summary>
    public static long NextSeq()
    {
        seqCounter++;
        return seqCounter;
    }

    /// <summary>重置（退出播放态 / 域重载）。</summary>
    public static void Reset()
    {
        cachedKey = null;
        cachedResult = null;
        cachedAtTicks = 0;
        cachedAppendedCount = 0;
        DigestHistory.Clear();
        DigestHistoryOrder.Clear();
    }

    // ------------------------------------------------------------------
    // 入口
    // ------------------------------------------------------------------

    /// <summary>
    /// 执行 observe。返回完整响应 JSON 与是否命中节流缓存。
    /// </summary>
    public static bool TryObserve(
        GameAgentRequest request,
        IGameAgentContext context,
        out string response,
        out bool cached)
    {
        string view = request.GetString("view");
        if (string.IsNullOrEmpty(view))
        {
            view = "screen";
        }

        bool detail;
        if (!request.TryGetBool("detail", out detail))
        {
            detail = false;
        }

        GameAgentJson result;
        GameAgentFault fault;
        bool ok = TrySnapshot(
            view,
            request.GetString("window"),
            request.GetString("node"),
            detail,
            context,
            false,
            out result,
            out fault,
            out cached);

        response = ok
            ? GameAgentProtocol.BuildResultResponse(request.Id, result)
            : GameAgentProtocol.BuildErrorResponse(request.Id, fault);

        return ok;
    }

    /// <summary>
    /// 取一份快照（不含 JSON-RPC 信封）。动作管线与 observe 共用。
    /// </summary>
    /// <param name="bypassCache">true 表示跳过节流缓存并强制重新采集（动作前后必须用）。</param>
    public static bool TrySnapshot(
        string view,
        string window,
        string node,
        bool detail,
        IGameAgentContext context,
        bool bypassCache,
        out GameAgentJson result,
        out GameAgentFault fault,
        out bool cached)
    {
        result = null;
        fault = null;
        cached = false;

        if (string.IsNullOrEmpty(view))
        {
            view = "screen";
        }

        // 契约要求「observe 的 seq ≥ 已发生事件」：取快照前先把 Lua 事件缓冲拉进桥事件环，
        // 这样本次分配的 seq 一定大于此前所有事件的 seq。
        GameAgentEvents.Pump(false);

        // 节流：同参数在窗口内直接回缓存（用当次请求的 id 重新包信封）
        // 但缓存期间若已有新事件入环，缓存的 seq 就落后于事件了——必须重采。
        string key = view + "\n" + (window ?? string.Empty) + "\n" + (node ?? string.Empty) + "\n" + detail;
        long now = System.Diagnostics.Stopwatch.GetTimestamp();
        if (!bypassCache && cachedResult != null && key == cachedKey &&
            cachedAppendedCount == GameAgentEvents.AppendedCount)
        {
            double ageMs = ElapsedMs(cachedAtTicks, now);
            if (ageMs < ThrottleMs)
            {
                cached = true;
                cachedResult.Set("cached", true);
                result = cachedResult;
                GameAgentLog.VerboseLog("observe 命中节流缓存（" + ageMs.ToString("F0") + "ms）");
                return true;
            }
        }

        // 组装给 Lua 的 argsJson
        GameAgentJson args = GameAgentJson.NewObject();
        if (!string.IsNullOrEmpty(window))
        {
            args.Set("window", window);
        }

        if (!string.IsNullOrEmpty(node))
        {
            args.Set("node", node);
        }

        args.Set("detail", detail);

        string luaJson;
        GameAgentFault luaFault;
        if (!GameAgentLua.TryCall("GameAgent.Observe", new object[] { view, args.ToJson() }, out luaJson, out luaFault))
        {
            fault = luaFault;
            return false;
        }

        GameAgentJson envelope;
        string parseError;
        if (!GameAgentJson.TryParse(luaJson, out envelope, out parseError) || envelope == null)
        {
            fault = GameAgentFault.Create("GAME_ERROR", "Lua provider 返回的 JSON 无法解析: " + parseError, null);
            return false;
        }

        // provider 用 { ok, data } / { ok:false, code, message, hint } 包装
        bool ok = envelope["ok"] != null && envelope["ok"].AsBool(false);
        if (!ok)
        {
            string code = envelope["code"] != null ? envelope["code"].AsString("GAME_ERROR") : "GAME_ERROR";
            string message = envelope["message"] != null ? envelope["message"].AsString(null) : null;
            string hint = envelope["hint"] != null ? envelope["hint"].AsString(null) : null;
            fault = GameAgentFault.Create(code, message, hint);
            return false;
        }

        GameAgentJson data = envelope["data"];
        if (data == null || !data.IsObject)
        {
            fault = GameAgentFault.Create("GAME_ERROR", "Lua provider 未返回 data", null);
            return false;
        }

        // 几何富化：rect + 遮挡（tree 视图无 controls，跳过）
        // T8.2：受单请求主线程预算约束；超预算降级返回 partial + truncated，不硬等。
        bool degraded = false;
        int shown = 0;
        int total = 0;
        GameAgentJson controls = data["controls"];
        if (controls != null && controls.IsArray)
        {
            long enrichStart = System.Diagnostics.Stopwatch.GetTimestamp();
            GameAgentJson filtered = EnrichControls(controls, view, enrichStart, RequestBudgetMs,
                out degraded, out shown, out total);
            if (filtered != null)
            {
                data.Set("controls", filtered);
            }
        }

        // 顶层字段由桥侧补齐
        result = data;
        long seq = NextSeq();
        result.Set("seq", seq);
        result.Set("timeMs", context.NowMs);

        GameAgentJson game = GameAgentJson.NewObject();
        game.Set("id", context.GameId);
        game.Set("title", context.GameTitle);
        game.Set("version", context.GameVersion);
        result.Set("game", game);

        GameAgentJson session = GameAgentJson.NewObject();
        session.Set("id", context.SessionId);
        session.Set("mode", "editor");
        session.Set("paused", context.IsPaused);
        session.Set("readOnly", false);
        result.Set("session", session);

        GameAgentJson scene = GameAgentJson.NewObject();
        scene.Set("unity", UnityEngine.SceneManagement.SceneManager.GetActiveScene().name);
        result.Set("scene", scene);

        GameAgentJson flags = result["flags"];
        if (flags == null || !flags.IsObject)
        {
            flags = GameAgentJson.NewObject();
            result.Set("flags", flags);
        }

        flags.Set("paused", context.IsPaused);

        // 契约 observe.notes：命中节流缓存时标 cached: true；未命中显式给 false，便于客户端断言。
        result.Set("cached", false);

        if (degraded)
        {
            result.Set("partial", true);
            GameAgentJson truncated = GameAgentJson.NewObject();
            truncated.Set("shown", shown);
            truncated.Set("total", total);
            truncated.Set("more", "主线程预算 " + RequestBudgetMs.ToString("F0") +
                "ms 降级：未核验的控件已省略；用 observe(view=window/node) 缩小范围");
            result.Set("truncated", truncated);
            GameAgentLog.Warn("observe 超出主线程预算（" + RequestBudgetMs.ToString("F0") +
                "ms），降级返回 partial: shown=" + shown + " / total=" + total);
        }

        RecordDigest(seq, result["digest"] != null ? result["digest"].AsString(null) : null);

        // 降级快照不完整，不能进节流缓存——否则下一次同参数请求会拿到 cached: true 的残片。
        if (!degraded)
        {
            cachedKey = key;
            cachedResult = result;
            cachedAtTicks = System.Diagnostics.Stopwatch.GetTimestamp();
            cachedAppendedCount = GameAgentEvents.AppendedCount;
        }

        return true;
    }

    // ------------------------------------------------------------------
    // level-0 状态摘要（act 回执与 wait 结果共用）
    // ------------------------------------------------------------------

    /// <summary>
    /// 由快照抽出 level-0 状态摘要：flow + 窗口 id 列表 + flags + 正在过渡的窗口。
    /// 让 Agent 不必为「确认结果」再调一次 observe。
    ///
    /// transitioning 是 M4 补的：wait(until=stable) 等不到收敛时，光看 flags.busy=true
    /// 只能知道「有东西在动」，不知道是谁。工程里一个永远打不开的窗口（预制体与 Lua
    /// 路径不匹配，State 卡在 Loading）就能让 busy 永久为真——没有这一项 Agent 无从判断。
    /// </summary>
    public static GameAgentJson BuildStateSummary(GameAgentJson snapshot)
    {
        GameAgentJson state = GameAgentJson.NewObject();

        string flow = null;
        GameAgentJson windows = GameAgentJson.NewArray();
        GameAgentJson transitioning = GameAgentJson.NewArray();
        GameAgentJson flags = GameAgentJson.NewObject();

        if (snapshot != null && snapshot.IsObject)
        {
            GameAgentJson flowNode = snapshot["flow"];
            if (flowNode != null && flowNode.IsObject && flowNode["state"] != null)
            {
                flow = flowNode["state"].AsString(null);
            }

            GameAgentJson windowList = snapshot["windows"];
            if (windowList != null && windowList.IsArray)
            {
                for (int i = 0; i < windowList.Count; i++)
                {
                    GameAgentJson w = windowList[i];
                    if (w == null || !w.IsObject || w["id"] == null)
                    {
                        continue;
                    }

                    string id = w["id"].AsString("?");
                    windows.Add(id);

                    GameAgentJson flag = w["transitioning"];
                    if (flag != null && flag.IsBoolean && flag.AsBool(false))
                    {
                        transitioning.Add(id);
                    }
                }
            }

            GameAgentJson snapshotFlags = snapshot["flags"];
            if (snapshotFlags != null && snapshotFlags.IsObject)
            {
                flags = snapshotFlags;
            }
        }

        state.Set("flow", string.IsNullOrEmpty(flow) ? GameAgentJson.Null() : GameAgentJson.From(flow));
        state.Set("windows", windows);
        state.Set("transitioning", transitioning);
        state.Set("flags", flags);

        return state;
    }

    // ------------------------------------------------------------------
    // seq → digest 历史（expectSeq 校验用）
    // ------------------------------------------------------------------

    private static void RecordDigest(long seq, string digest)
    {
        if (string.IsNullOrEmpty(digest))
        {
            return;
        }

        if (!DigestHistory.ContainsKey(seq))
        {
            DigestHistoryOrder.Add(seq);
        }

        DigestHistory[seq] = digest;

        while (DigestHistoryOrder.Count > DigestHistoryCapacity)
        {
            long oldest = DigestHistoryOrder[0];
            DigestHistoryOrder.RemoveAt(0);
            DigestHistory.Remove(oldest);
        }
    }

    /// <summary>取某个 seq 对应的 digest；已被淘汰或从未记录时返回 false。</summary>
    public static bool TryGetDigestAt(long seq, out string digest)
    {
        return DigestHistory.TryGetValue(seq, out digest);
    }

    // ------------------------------------------------------------------
    // 几何富化
    // ------------------------------------------------------------------

    /// <summary>
    /// 给每个控件算归一化 rect；screen 视图额外做遮挡过滤。
    /// 返回重建后的数组（GameAgentJson 数组没有删除 API，只能重建）；非 screen 视图返回 null 表示原数组可用。
    /// </summary>
    /// <summary>供单测以小 budgetMs 直接验证降级路径（生产路径传 RequestBudgetMs）。</summary>
    internal static GameAgentJson EnrichControls(
        GameAgentJson controls,
        string view,
        long startedTicks,
        double budgetMs,
        out bool degraded,
        out int shown,
        out int total)
    {
        Camera uiCamera = ResolveUiCamera();
        bool filterOccluded = view == "screen";
        GameAgentJson kept = filterOccluded ? GameAgentJson.NewArray() : null;
        degraded = false;
        shown = 0;
        total = controls.Count;
        int processed = 0;

        for (int i = 0; i < controls.Count; i++)
        {
            // 每 4 个控件查一次预算，避免 Stopwatch 调用本身成为热点。
            // 超预算立即停止富化：未核验的控件标 rect: null，screen 视图直接不纳入 controls。
            if ((i & 3) == 0 &&
                ElapsedMs(startedTicks, System.Diagnostics.Stopwatch.GetTimestamp()) >= budgetMs)
            {
                degraded = true;
                for (int j = i; j < controls.Count; j++)
                {
                    GameAgentJson rest = controls[j];
                    if (rest != null && rest.IsObject)
                    {
                        rest.Set("rect", GameAgentJson.Null());
                    }
                }
                break;
            }

            processed++;
            GameAgentJson control = controls[i];
            if (control == null || !control.IsObject)
            {
                continue;
            }

            GameAgentJson instanceIdValue = control["_instanceId"];
            if (instanceIdValue == null || !instanceIdValue.IsNumber)
            {
                continue;
            }

            int instanceId = instanceIdValue.AsInt(0);
            GameObject go = FindByInstanceId(instanceId);
            RectTransform rt = go == null ? null : go.transform as RectTransform;

            float[] norm;
            bool onScreen;
            if (rt == null || !TryGetNormalizedRect(rt, uiCamera, out norm, out onScreen))
            {
                // 对象已销毁 / 无 RectTransform / 面积为 0：rect 留 null。
                // 拿不到几何就无法判定遮挡，screen 视图下直接剔除。
                control.Set("rect", GameAgentJson.Null());
                continue;
            }

            GameAgentJson rect = GameAgentJson.NewArray();
            rect.Add(GameAgentJson.From(norm[0]));
            rect.Add(GameAgentJson.From(norm[1]));
            rect.Add(GameAgentJson.From(norm[2]));
            rect.Add(GameAgentJson.From(norm[3]));
            control.Set("rect", rect);

            if (filterOccluded)
            {
                // 契约：screen 视图的 controls 默认只含此刻点得到的
                if (IsOccluded(go, rt, uiCamera))
                {
                    GameAgentLog.VerboseLog("控件被遮挡，已从 screen 视图剔除: " +
                        (control["id"] != null ? control["id"].AsString("?") : "?"));
                    continue;
                }

                kept.Add(control);
            }
        }

        shown = kept != null ? kept.Count : processed;
        return kept;
    }

    // ------------------------------------------------------------------
    // rect / 相机 / 对象查找（GameAgentInput 复用）
    // ------------------------------------------------------------------

    /// <summary>
    /// 取 UI 相机。UIManager 的 canvas.worldCamera 与窗口 view.canvas.worldCamera 是同一个相机，
    /// 这里直接找场景里根 Canvas 的 worldCamera（ScreenSpaceCamera 模式下才有）。
    /// </summary>
    internal static Camera ResolveUiCamera()
    {
        Canvas[] canvases = UnityEngine.Object.FindObjectsOfType<Canvas>();
        for (int i = 0; i < canvases.Length; i++)
        {
            Canvas c = canvases[i];
            if (c != null && c.isRootCanvas && c.worldCamera != null)
            {
                return c.worldCamera;
            }
        }

        return Camera.main;
    }

    /// <summary>按 InstanceID 找 GameObject（Editor 下用 EditorUtility）。</summary>
    internal static GameObject FindByInstanceId(int instanceId)
    {
        try
        {
            UnityEngine.Object obj = UnityEditor.EditorUtility.InstanceIDToObject(instanceId);
            return obj as GameObject;
        }
        catch (Exception)
        {
            return null;
        }
    }

    /// <summary>算归一化 rect（左上原点，范围 0..1）。</summary>
    internal static bool TryGetNormalizedRect(RectTransform rt, Camera camera, out float[] norm, out bool onScreen)
    {
        norm = null;
        onScreen = false;

        float screenW = Screen.width;
        float screenH = Screen.height;
        if (screenW <= 0 || screenH <= 0)
        {
            return false;
        }

        try
        {
            rt.GetWorldCorners(WorldCorners);
        }
        catch (Exception)
        {
            return false;
        }

        float minX = float.MaxValue;
        float minY = float.MaxValue;
        float maxX = float.MinValue;
        float maxY = float.MinValue;

        for (int i = 0; i < 4; i++)
        {
            Vector2 sp = RectTransformUtility.WorldToScreenPoint(camera, WorldCorners[i]);
            if (sp.x < minX) minX = sp.x;
            if (sp.x > maxX) maxX = sp.x;
            if (sp.y < minY) minY = sp.y;
            if (sp.y > maxY) maxY = sp.y;
        }

        float w = maxX - minX;
        float h = maxY - minY;
        if (w <= 0f || h <= 0f)
        {
            return false;
        }

        onScreen = maxX > 0f && minX < screenW && maxY > 0f && minY < screenH;

        // Unity 屏幕坐标原点在左下；对外统一左上原点（与截图标注一致）
        float left = minX;
        float top = screenH - maxY;

        norm = new[]
        {
            left / screenW,
            top / screenH,
            w / screenW,
            h / screenH
        };

        return true;
    }

    /// <summary>取控件中心的屏幕点（Unity 屏幕坐标，左下原点）。</summary>
    internal static bool TryGetScreenCenter(RectTransform rt, Camera camera, out Vector2 screenPoint)
    {
        return TryGetScreenPoint(rt, camera, 0.5f, 0.5f, out screenPoint);
    }

    /// <summary>
    /// 取控件 rect 内某个归一化点的屏幕点。
    /// nx / ny 以 rect 左上角为原点、范围 0..1（与对外 rect 字段同一坐标系），(0.5, 0.5) 即中心。
    /// </summary>
    internal static bool TryGetScreenPoint(RectTransform rt, Camera camera, float nx, float ny, out Vector2 screenPoint)
    {
        screenPoint = Vector2.zero;

        try
        {
            rt.GetWorldCorners(WorldCorners);
        }
        catch (Exception)
        {
            return false;
        }

        // GetWorldCorners 顺序：0 左下、1 左上、2 右上、3 右下。
        Vector3 top = Vector3.Lerp(WorldCorners[1], WorldCorners[2], nx);
        Vector3 bottom = Vector3.Lerp(WorldCorners[0], WorldCorners[3], nx);
        Vector3 world = Vector3.Lerp(top, bottom, ny);

        screenPoint = RectTransformUtility.WorldToScreenPoint(camera, world);
        return true;
    }

    // ------------------------------------------------------------------
    // 遮挡
    // ------------------------------------------------------------------

    /// <summary>
    /// 控件此刻是否完全点不到。
    /// 判定与 click 选点同源（中心优先，被挡则在 rect 内采样），只要有一个点能命中目标或其后代就算未遮挡；
    /// 全部候选点都被更高层元素挡住才算遮挡——否则「全屏遮罩 + 居中面板」会因中心被挡被误判为不可点。
    /// </summary>
    private static bool IsOccluded(GameObject target, RectTransform rt, Camera camera)
    {
        EventSystem es = EventSystem.current;
        if (es == null)
        {
            // 没有 EventSystem 时无法判定，保守视为未遮挡
            return false;
        }

        return !GameAgentInput.HasReachablePoint(target, rt, camera, es);
    }

    // ------------------------------------------------------------------
    // 工具
    // ------------------------------------------------------------------

    private static double ElapsedMs(long from, long to)
    {
        if (from == 0)
        {
            return 0;
        }

        return (to - from) * 1000.0 / System.Diagnostics.Stopwatch.Frequency;
    }
}
