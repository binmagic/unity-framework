/**
 * [INPUT]: 依赖 GameAgentLua（C#→Lua 调用）、GameAgentJson、GameAgentProtocol、GameAgentLog、
 *          UnityEngine(Transform/RectTransform/Camera/Screen)、UnityEngine.UI、UnityEngine.EventSystems
 * [OUTPUT]: 对外提供 GameAgentObserve（observe 分发、Lua 快照富化、归一化 rect、射线遮挡判定、100ms 节流缓存、seq 注入）
 * [POS]: game-mcp 桥的观察能力实现。Lua provider 出语义与结构，本类补几何与命中（Lua 侧无法构造 Vector3[]，见 Provider/Tree.lua）
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 分工边界：
 *   Lua 侧  —— 窗口栈、组件表 + UGUI 补扫、nodeId、kind/label/state/value、digest、排序、裁剪
 *   桥侧    —— 按 instanceId 取对象算归一化 rect、EventSystem 射线校验遮挡、seq 分配、节流缓存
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

    /// <summary>射线校验的复用缓冲（避免每次 observe 分配）。</summary>
    private static readonly List<RaycastResult> RaycastResults = new List<RaycastResult>(32);

    private static readonly Vector3[] WorldCorners = new Vector3[4];

    private static PointerEventData sharedPointerData;

    private static string cachedKey;

    /// <summary>
    /// 节流缓存存的是 result 本体而不是整条响应：JSON-RPC 信封里的 id 属于当次请求，
    /// 直接重放整条响应会让客户端等不到自己那个 id（表现为请求"卡死"直到连接被拆）。
    /// </summary>
    private static GameAgentJson cachedResult;

    private static long cachedAtTicks;

    /// <summary>seq 由桥统一分配（契约 Snapshot.seq）。M2 无事件环，先按 observe 次数单调递增。</summary>
    private static long seqCounter;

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
        RaycastResults.Clear();
        sharedPointerData = null;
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
        cached = false;
        response = null;

        string view = request.GetString("view");
        if (string.IsNullOrEmpty(view))
        {
            view = "screen";
        }

        string window = request.GetString("window");
        string node = request.GetString("node");
        bool detail;
        if (!request.TryGetBool("detail", out detail))
        {
            detail = false;
        }

        // 节流：同参数在窗口内直接回缓存（用当次请求的 id 重新包信封）
        string key = view + "\n" + (window ?? string.Empty) + "\n" + (node ?? string.Empty) + "\n" + detail;
        long now = System.Diagnostics.Stopwatch.GetTimestamp();
        if (cachedResult != null && key == cachedKey)
        {
            double ageMs = ElapsedMs(cachedAtTicks, now);
            if (ageMs < ThrottleMs)
            {
                cached = true;
                cachedResult.Set("cached", true);
                response = GameAgentProtocol.BuildResultResponse(request.Id, cachedResult);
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
        GameAgentFault fault;
        if (!GameAgentLua.TryCall("GameAgent.Observe", new object[] { view, args.ToJson() }, out luaJson, out fault))
        {
            response = GameAgentProtocol.BuildErrorResponse(request.Id, fault);
            return false;
        }

        GameAgentJson envelope;
        string parseError;
        if (!GameAgentJson.TryParse(luaJson, out envelope, out parseError) || envelope == null)
        {
            response = GameAgentProtocol.BuildErrorResponse(request.Id, GameAgentFault.Create(
                "GAME_ERROR", "Lua provider 返回的 JSON 无法解析: " + parseError, null));
            return false;
        }

        // provider 用 { ok, data } / { ok:false, code, message, hint } 包装
        bool ok = envelope["ok"] != null && envelope["ok"].AsBool(false);
        if (!ok)
        {
            string code = envelope["code"] != null ? envelope["code"].AsString("GAME_ERROR") : "GAME_ERROR";
            string message = envelope["message"] != null ? envelope["message"].AsString(null) : null;
            string hint = envelope["hint"] != null ? envelope["hint"].AsString(null) : null;
            response = GameAgentProtocol.BuildErrorResponse(request.Id, GameAgentFault.Create(code, message, hint));
            return false;
        }

        GameAgentJson data = envelope["data"];
        if (data == null || !data.IsObject)
        {
            response = GameAgentProtocol.BuildErrorResponse(request.Id, GameAgentFault.Create(
                "GAME_ERROR", "Lua provider 未返回 data", null));
            return false;
        }

        // 几何富化：rect + 遮挡（tree 视图无 controls，跳过）
        GameAgentJson controls = data["controls"];
        if (controls != null && controls.IsArray)
        {
            GameAgentJson filtered = EnrichControls(controls, view);
            if (filtered != null)
            {
                data.Set("controls", filtered);
            }
        }

        // 顶层字段由桥侧补齐
        GameAgentJson result = data;
        result.Set("seq", NextSeq());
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

        response = GameAgentProtocol.BuildResultResponse(request.Id, result);

        cachedKey = key;
        cachedResult = result;
        cachedAtTicks = now;

        return true;
    }

    // ------------------------------------------------------------------
    // 几何富化
    // ------------------------------------------------------------------

    /// <summary>
    /// 给每个控件算归一化 rect；screen 视图额外做遮挡过滤。
    /// 返回重建后的数组（GameAgentJson 数组没有删除 API，只能重建）；非 screen 视图返回 null 表示原数组可用。
    /// </summary>
    private static GameAgentJson EnrichControls(GameAgentJson controls, string view)
    {
        Camera uiCamera = ResolveUiCamera();
        bool filterOccluded = view == "screen";
        GameAgentJson kept = filterOccluded ? GameAgentJson.NewArray() : null;

        for (int i = 0; i < controls.Count; i++)
        {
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

        return kept;
    }

    // ------------------------------------------------------------------
    // rect
    // ------------------------------------------------------------------

    /// <summary>
    /// 取 UI 相机。UIManager 的 canvas.worldCamera 与窗口 view.canvas.worldCamera 是同一个相机，
    /// 这里直接找场景里根 Canvas 的 worldCamera（ScreenSpaceCamera 模式下才有）。
    /// </summary>
    private static Camera ResolveUiCamera()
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
    private static GameObject FindByInstanceId(int instanceId)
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
    private static bool TryGetNormalizedRect(RectTransform rt, Camera camera, out float[] norm, out bool onScreen)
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

    // ------------------------------------------------------------------
    // 遮挡
    // ------------------------------------------------------------------

    /// <summary>控件中心点射线是否被别的元素挡住。</summary>
    private static bool IsOccluded(GameObject target, RectTransform rt, Camera camera)
    {
        EventSystem es = EventSystem.current;
        if (es == null)
        {
            // 没有 EventSystem 时无法判定，保守视为未遮挡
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

        Vector3 center = (WorldCorners[0] + WorldCorners[2]) * 0.5f;
        Vector2 screenPoint = RectTransformUtility.WorldToScreenPoint(camera, center);

        if (sharedPointerData == null)
        {
            sharedPointerData = new PointerEventData(es);
        }
        else
        {
            sharedPointerData.Reset();
        }

        sharedPointerData.position = screenPoint;

        RaycastResults.Clear();
        es.RaycastAll(sharedPointerData, RaycastResults);

        if (RaycastResults.Count == 0)
        {
            // 没有任何元素命中（可能整块被 CanvasGroup 屏蔽），视为未遮挡
            return false;
        }

        GameObject top = RaycastResults[0].gameObject;
        if (top == null)
        {
            return false;
        }

        if (top == target)
        {
            return false;
        }

        // 命中自身的后代（按钮上的文字 / 图标）算命中
        if (top.transform.IsChildOf(target.transform))
        {
            return false;
        }

        return true;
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
