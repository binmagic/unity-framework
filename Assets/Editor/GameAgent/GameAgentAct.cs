/**
 * [INPUT]: 依赖 GameAgentObserve(快照/对象查找)、GameAgentInput(click 注入)、GameAgentPolicy(策略闸)、
 *          GameAgentLua(C#→Lua)、GameAgentProtocol(GameAgentFault)、GameAgentJson、GameAgentLog
 * [OUTPUT]: 对外提供 GameAgentAct（act 分发、统一前置管线、click 执行、回执组装、延迟回执队列）
 * [POS]: game-mcp 桥的动作能力实现（技术实现 §5 动作执行管线、契约 methods.act）。
 *        前置顺序严格按契约 preconditions：解析 → 存在性 → 可见性 → 可用性 → expectSeq → 策略 → 暂停 → dryRun
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 选点：params.point 可给 rect 内归一化点 [nx, ny]（左上原点，0..1）；不给则中心优先、被挡自动采样，
 *        实际点随回执 hitPoint / pointAdjusted 返回（见 GameAgentInput 头注释）。
 *
 * 回执延迟：注入完成后不立刻取快照，而是等到下一帧泵（契约 Receipt.effects「到下一帧泵为止」），
 * 这样 digestAfter / state 才反映注入后的状态；同一队列在 M4 接事件环后顺带收集 effects。
 */

using System;
using System.Collections.Generic;
using UnityEngine;

/// <summary>act 的桥侧实现。</summary>
public static class GameAgentAct
{
    public const string ActionClick = "ui.click";

    /// <summary>回执里 tool 字段的取值（网关侧工具名）。</summary>
    private const string ClickTool = "game_click";

    /// <summary>注入后至少等几帧泵再取快照。</summary>
    private const int PostFrames = 1;

    private static readonly List<PendingAct> Pending = new List<PendingAct>();

    private sealed class PendingAct
    {
        public GameAgentJson Id;
        public Action<string> Send;
        public IGameAgentContext Context;
        public string NodeId;
        public string Label;
        public string Alias;
        public string DigestBefore;
        public string Risk;
        public bool BypassUi;
        public float PointX;
        public float PointY;
        public bool PointAdjusted;
        public long StartTicks;
        public long ExecutedTicks;
        public int FramesWaited;
    }

    /// <summary>是否还有等待回执的动作。</summary>
    public static bool HasPending
    {
        get { return Pending.Count > 0; }
    }

    /// <summary>清空延迟回执（退出播放态 / 域重载）。</summary>
    public static void Reset()
    {
        Pending.Clear();
        GameAgentInput.Reset();
        GameAgentPolicy.Reset();
    }

    // ------------------------------------------------------------------
    // 分发入口
    // ------------------------------------------------------------------

    /// <summary>
    /// 执行 act。response 为 null 表示回执已延后，由 <see cref="Tick"/> 在下一帧泵通过 deferredSend 发出。
    /// </summary>
    public static void TryAct(
        GameAgentRequest request,
        IGameAgentContext context,
        Action<string> deferredSend,
        out string response)
    {
        response = null;

        string verb = request.GetString("verb");
        if (string.IsNullOrEmpty(verb))
        {
            response = Fail(request, GameAgentFault.Create("INVALID_ARGS", "缺少 verb", "verb 取 click（input/set/drag 自 M5 起）"));
            return;
        }

        if (verb != "click")
        {
            response = Fail(request, GameAgentFault.Create("UNSUPPORTED",
                "桥尚未实现 verb: " + verb,
                "当前里程碑（M3 动作）只提供 click；input / set / drag 自 M5 起"));
            return;
        }

        string node = request.GetString("node");
        string alias = request.GetString("alias");
        if (string.IsNullOrEmpty(node) && !string.IsNullOrEmpty(alias))
        {
            node = alias;
        }

        if (string.IsNullOrEmpty(node))
        {
            response = Fail(request, GameAgentFault.Create("INVALID_ARGS", "缺少 node（或 alias）",
                "用 game_observe 拿 nodeId"));
            return;
        }

        if (node.StartsWith("@", StringComparison.Ordinal))
        {
            response = Fail(request, GameAgentFault.Create("NODE_NOT_FOUND", "别名未注册: " + node,
                "M6 Pack 落地后支持 @alias；先用 game_observe 拿 nodeId"));
            return;
        }

        bool dryRun;
        if (!request.TryGetBool("dryRun", out dryRun))
        {
            dryRun = false;
        }

        int expectSeq;
        bool hasExpectSeq = request.TryGetInt("expectSeq", out expectSeq);

        // 可选 point：rect 内归一化点 [nx, ny]（左上原点，0..1）。不给则中心优先、被挡自动采样。
        float[] point = null;
        GameAgentJson pointNode = request.GetParam("point");
        if (pointNode != null && !pointNode.IsNull)
        {
            if (!pointNode.IsArray || pointNode.Count != 2 ||
                !pointNode[0].IsNumber || !pointNode[1].IsNumber)
            {
                response = Fail(request, GameAgentFault.Create("INVALID_ARGS",
                    "point 必须是 [nx, ny] 两个数字", "rect 内归一化坐标，左上原点，范围 0..1；不给则点中心"));
                return;
            }

            float px = (float)pointNode[0].AsDouble(0d);
            float py = (float)pointNode[1].AsDouble(0d);
            if (px < 0f || px > 1f || py < 0f || py > 1f)
            {
                response = Fail(request, GameAgentFault.Create("INVALID_ARGS",
                    "point 超出范围: [" + px + ", " + py + "]",
                    "nx / ny 都必须在 0..1 之间（相对控件 rect）"));
                return;
            }

            point = new[] { px, py };
        }

        // ---- 1) 解析 + 存在性 ----
        GameAgentJson snapshot;
        GameAgentFault fault;
        bool cached;
        if (!GameAgentObserve.TrySnapshot("node", null, node, false, context, true, out snapshot, out fault, out cached))
        {
            response = Fail(request, fault);
            return;
        }

        GameAgentJson controls = snapshot["controls"];
        GameAgentJson control = controls != null && controls.IsArray && controls.Count > 0 ? controls[0] : null;
        if (control == null || !control.IsObject)
        {
            response = Fail(request, GameAgentFault.Create("NODE_NOT_FOUND", "当前界面不存在此控件: " + node,
                "重新 game_observe，用 filter 找"));
            return;
        }

        GameAgentJson instanceIdValue = control["_instanceId"];
        int instanceId = instanceIdValue != null && instanceIdValue.IsNumber ? instanceIdValue.AsInt(0) : 0;
        if (instanceId == 0)
        {
            response = Fail(request, GameAgentFault.Create("NODE_NOT_FOUND", "控件没有可用的 instanceId: " + node,
                "重新 game_observe，用 filter 找"));
            return;
        }

        if (!HasAction(control, ActionClick))
        {
            response = Fail(request, GameAgentFault.Create("INVALID_ARGS",
                "该控件不支持 ui.click: " + node + "（kind=" + ReadString(control, "kind") + "）",
                "看控件的 actions 字段；只读控件（label 等）不能点"));
            return;
        }

        string label = ReadString(control, "label");
        string hint = ReadString(control, "hint");
        string digestBefore = ReadString(snapshot, "digest");

        // ---- 2) 可见性 ----
        GameAgentJson state = control["state"];
        bool visible = state != null && state["visible"] != null && state["visible"].AsBool(false);
        if (!visible)
        {
            response = Fail(request, GameAgentFault.Create("NODE_NOT_VISIBLE",
                "控件不可见: " + node, string.IsNullOrEmpty(hint) ? null : hint));
            return;
        }

        GameAgentJson rect = control["rect"];
        if (rect == null || !rect.IsArray || rect.Count != 4)
        {
            response = Fail(request, GameAgentFault.Create("NODE_NOT_VISIBLE",
                "控件拿不到几何（面积为 0 或对象已销毁）: " + node, "看 hints 与 window 视图确认原因"));
            return;
        }

        // ---- 3) 可用性（含 stopClicking 连点保护）----
        bool enabled = state != null && state["enabled"] != null && state["enabled"].AsBool(false);
        if (!enabled)
        {
            response = Fail(request, GameAgentFault.Create("NODE_DISABLED",
                "控件置灰或处于连点保护: " + node,
                string.IsNullOrEmpty(hint) ? "看 hints 与 window 视图确认原因" : hint));
            return;
        }

        // ---- 4) expectSeq ----
        if (hasExpectSeq)
        {
            if (expectSeq > GameAgentObserve.CurrentSeq)
            {
                response = Fail(request, GameAgentFault.Create("INVALID_ARGS",
                    "expectSeq 大于桥当前 seq: " + expectSeq + " > " + GameAgentObserve.CurrentSeq,
                    "expectSeq 必须是最近一次 observe 返回的 seq"));
                return;
            }

            string digestAt;
            if (!GameAgentObserve.TryGetDigestAt(expectSeq, out digestAt) ||
                !string.Equals(digestAt, digestBefore, StringComparison.Ordinal))
            {
                GameAgentFault stale = GameAgentFault.Create("NODE_STALE",
                    "expectSeq=" + expectSeq + " 的界面状态已变化，动作未执行",
                    "用返回的新快照重新决策");
                stale.Snapshot = TakeScreenSnapshot(context);
                response = Fail(request, stale);
                return;
            }
        }

        // ---- 5) 风险与策略 ----
        string risk = GameAgentPolicy.RiskOf(ActionClick);
        if (!GameAgentPolicy.Check(ActionClick, node, context, out fault))
        {
            response = Fail(request, fault);
            return;
        }

        // ---- 6) Editor 暂停 ----
        if (context.IsPaused)
        {
            response = Fail(request, GameAgentFault.Create("GAME_PAUSED",
                "Editor 处于播放暂停，动作未执行", "提示用户取消暂停；只读查询仍可用"));
            return;
        }

        // ---- 7) dryRun ----
        if (dryRun)
        {
            GameAgentJson receipt = BuildReceipt(
                request.Id, node, label, alias, false, true, risk, false,
                GameAgentObserve.CurrentSeq, digestBefore, digestBefore, snapshot, 0,
                "将执行：射线命中校验 → pointerEnter/Down/Up/Click/Exit 注入",
                point == null ? 0.5f : point[0], point == null ? 0.5f : point[1], false);
            response = GameAgentProtocol.BuildResultResponse(request.Id, receipt);
            return;
        }

        // ---- 8) 执行 ----
        long startTicks = System.Diagnostics.Stopwatch.GetTimestamp();

        GameObject go = GameAgentObserve.FindByInstanceId(instanceId);
        if (go == null)
        {
            response = Fail(request, GameAgentFault.Create("NODE_NOT_FOUND",
                "控件在解析后被销毁: " + node, "重新 game_observe，用 filter 找"));
            return;
        }

        GameAgentClickOutcome outcome;
        if (!GameAgentInput.TryClick(go, point, out outcome, out fault))
        {
            if (fault != null && fault.Code == "NODE_OCCLUDED")
            {
                EnrichOccluder(fault, outcome);
                fault.Snapshot = TakeScreenSnapshot(context);
            }

            response = Fail(request, fault);
            return;
        }

        if (outcome.Route == GameAgentClickRoute.LuaDirect)
        {
            string luaJson;
            GameAgentFault luaFault;
            if (!GameAgentLua.TryCall("GameAgent.DirectClick", new object[] { node }, out luaJson, out luaFault))
            {
                response = Fail(request, luaFault);
                return;
            }

            GameAgentJson envelope;
            string parseError;
            if (!GameAgentJson.TryParse(luaJson, out envelope, out parseError) || envelope == null)
            {
                response = Fail(request, GameAgentFault.Create("GAME_ERROR",
                    "DirectClick 返回的 JSON 无法解析: " + parseError, null));
                return;
            }

            if (envelope["ok"] == null || !envelope["ok"].AsBool(false))
            {
                response = Fail(request, GameAgentFault.Create(
                    envelope["code"] != null ? envelope["code"].AsString("GAME_ERROR") : "GAME_ERROR",
                    envelope["message"] != null ? envelope["message"].AsString(null) : "direct 点击失败",
                    envelope["hint"] != null ? envelope["hint"].AsString(null) : null));
                return;
            }
        }

        long executedTicks = System.Diagnostics.Stopwatch.GetTimestamp();

        // ---- 9) 回执延后到下一帧泵 ----
        PendingAct pending = new PendingAct
        {
            Id = request.Id,
            Send = deferredSend,
            Context = context,
            NodeId = node,
            Label = label,
            Alias = alias,
            DigestBefore = digestBefore,
            Risk = risk,
            BypassUi = outcome.BypassUi,
            PointX = outcome.PointX,
            PointY = outcome.PointY,
            PointAdjusted = outcome.PointAdjusted,
            StartTicks = startTicks,
            ExecutedTicks = executedTicks,
            FramesWaited = 0
        };

        Pending.Add(pending);

        GameAgentLog.VerboseLog("act click 已注入: " + node + " route=" + outcome.Route);
    }

    /// <summary>主线程泵每帧调用：推进延迟回执。</summary>
    public static void Tick()
    {
        if (Pending.Count == 0)
        {
            return;
        }

        for (int i = Pending.Count - 1; i >= 0; i--)
        {
            PendingAct pending = Pending[i];
            pending.FramesWaited++;

            if (pending.FramesWaited < PostFrames)
            {
                continue;
            }

            Pending.RemoveAt(i);
            Complete(pending);
        }
    }

    private static void Complete(PendingAct pending)
    {
        GameAgentJson after;
        GameAgentFault fault;
        bool cached;
        bool ok = GameAgentObserve.TrySnapshot("screen", null, null, false, pending.Context, true,
            out after, out fault, out cached);

        string digestAfter = ok ? ReadString(after, "digest") : null;

        long atSeq = GameAgentObserve.CurrentSeq;
        if (ok && after["seq"] != null)
        {
            atSeq = after["seq"].AsLong(atSeq);
        }

        double elapsedMs = ElapsedMs(pending.StartTicks, System.Diagnostics.Stopwatch.GetTimestamp());

        GameAgentJson receipt = BuildReceipt(
            pending.Id, pending.NodeId, pending.Label, pending.Alias,
            true, false, pending.Risk, pending.BypassUi,
            atSeq, pending.DigestBefore, digestAfter ?? string.Empty, ok ? after : null, elapsedMs, null,
            pending.PointX, pending.PointY, pending.PointAdjusted);

        if (!ok)
        {
            receipt.Set("note", "动作已执行，但动作后快照失败: " + (fault == null ? "?" : fault.Message));
        }

        if (pending.Send != null)
        {
            pending.Send(GameAgentProtocol.BuildResultResponse(pending.Id, receipt));
        }
    }

    // ------------------------------------------------------------------
    // 回执
    // ------------------------------------------------------------------

    private static GameAgentJson BuildReceipt(
        GameAgentJson id,
        string nodeId,
        string label,
        string alias,
        bool executed,
        bool dryRun,
        string risk,
        bool bypassUi,
        long atSeq,
        string digestBefore,
        string digestAfter,
        GameAgentJson snapshot,
        double elapsedMs,
        string dryRunPlan,
        float pointX,
        float pointY,
        bool pointAdjusted)
    {
        GameAgentJson receipt = GameAgentJson.NewObject();
        receipt.Set("ok", true);
        receipt.Set("actionId", ActionClick);
        receipt.Set("tool", ClickTool);

        GameAgentJson target = GameAgentJson.NewObject();
        target.Set("node", nodeId);
        target.Set("label", string.IsNullOrEmpty(label) ? GameAgentJson.Null() : GameAgentJson.From(label));
        target.Set("alias", string.IsNullOrEmpty(alias) ? GameAgentJson.Null() : GameAgentJson.From(alias));
        receipt.Set("target", target);

        receipt.Set("executed", executed);
        receipt.Set("dryRun", dryRun);
        receipt.Set("risk", risk);
        receipt.Set("bypassUi", bypassUi);

        // 实际点击点（rect 内归一化，左上原点）：Agent 可据此判断是否点到了想要的位置。
        GameAgentJson hitPoint = GameAgentJson.NewArray();
        hitPoint.Add(GameAgentJson.From((double)pointX));
        hitPoint.Add(GameAgentJson.From((double)pointY));
        receipt.Set("hitPoint", hitPoint);
        receipt.Set("pointAdjusted", pointAdjusted);

        receipt.Set("atSeq", atSeq);
        receipt.Set("digestBefore", digestBefore ?? string.Empty);
        receipt.Set("digestAfter", digestAfter ?? string.Empty);

        // M3 无事件环（M4 落地），先给空数组，字段不能缺。
        receipt.Set("effects", GameAgentJson.NewArray());

        receipt.Set("state", BuildState(snapshot));
        receipt.Set("elapsedMs", elapsedMs);

        if (!string.IsNullOrEmpty(dryRunPlan))
        {
            receipt.Set("dryRunPlan", dryRunPlan);
        }

        return receipt;
    }

    /// <summary>回执内置的 level-0 状态摘要（避免 Agent 为确认结果再调一次 observe）。</summary>
    private static GameAgentJson BuildState(GameAgentJson snapshot)
    {
        GameAgentJson state = GameAgentJson.NewObject();

        string flow = null;
        GameAgentJson windows = GameAgentJson.NewArray();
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
                    if (w != null && w.IsObject && w["id"] != null)
                    {
                        windows.Add(w["id"].AsString("?"));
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
        state.Set("flags", flags);

        return state;
    }

    // ------------------------------------------------------------------
    // 辅助
    // ------------------------------------------------------------------

    private static string Fail(GameAgentRequest request, GameAgentFault fault)
    {
        return GameAgentProtocol.BuildErrorResponse(request.Id, fault);
    }

    private static string ReadString(GameAgentJson node, string key)
    {
        if (node == null || !node.IsObject)
        {
            return null;
        }

        GameAgentJson value = node[key];
        return value == null || !value.IsString ? null : value.AsString(null);
    }

    private static bool HasAction(GameAgentJson control, string action)
    {
        GameAgentJson actions = control["actions"];
        if (actions == null || !actions.IsArray)
        {
            return false;
        }

        for (int i = 0; i < actions.Count; i++)
        {
            if (string.Equals(actions[i].AsString(null), action, StringComparison.Ordinal))
            {
                return true;
            }
        }

        return false;
    }

    private static GameAgentJson TakeScreenSnapshot(IGameAgentContext context)
    {
        GameAgentJson snapshot;
        GameAgentFault fault;
        bool cached;
        return GameAgentObserve.TrySnapshot("screen", null, null, false, context, true, out snapshot, out fault, out cached)
            ? snapshot
            : null;
    }

    /// <summary>把遮挡者信息补进 fault（名字 / 层级路径 / nodeId / 窗口）。</summary>
    private static void EnrichOccluder(GameAgentFault fault, GameAgentClickOutcome outcome)
    {
        if (outcome == null || outcome.Occluder == null)
        {
            return;
        }

        string occluderNodeId = null;
        string occluderWindow = null;

        try
        {
            string json;
            GameAgentFault luaFault;
            if (GameAgentLua.TryCall("GameAgent.NodeIdOfInstance",
                    new object[] { outcome.Occluder.GetInstanceID() }, out json, out luaFault))
            {
                GameAgentJson envelope;
                string parseError;
                if (GameAgentJson.TryParse(json, out envelope, out parseError) && envelope != null &&
                    envelope["ok"] != null && envelope["ok"].AsBool(false))
                {
                    GameAgentJson data = envelope["data"];
                    if (data != null && data.IsObject)
                    {
                        occluderNodeId = ReadString(data, "nodeId");
                        occluderWindow = ReadString(data, "window");
                    }
                }
            }
        }
        catch (Exception e)
        {
            GameAgentLog.VerboseLog("反查遮挡者 nodeId 失败: " + e.Message);
        }

        string describe = "遮挡者 " + outcome.Occluder.name;
        if (!string.IsNullOrEmpty(outcome.OccluderPath))
        {
            describe += "（路径 " + outcome.OccluderPath + "）";
        }

        if (!string.IsNullOrEmpty(occluderNodeId))
        {
            describe += "，nodeId " + occluderNodeId;
        }

        if (!string.IsNullOrEmpty(occluderWindow))
        {
            describe += "，窗口 " + occluderWindow;
        }

        fault.Message = "目标被更高层元素挡住: " + describe;
        fault.Hint = "先处理挡住的弹窗/引导（" + describe + "），再重试";
    }

    private static double ElapsedMs(long from, long to)
    {
        if (from == 0)
        {
            return 0;
        }

        return (to - from) * 1000.0 / System.Diagnostics.Stopwatch.Frequency;
    }
}
