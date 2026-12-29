/**
 * [INPUT]: 依赖 GameAgentObserve(快照/对象查找/屏幕点)、GameAgentInput(click 注入/射线)、
 *          GameAgentFieldAct(input/set)、GameAgentDrag(拖拽状态机)、GameAgentPolicy(策略闸)、
 *          GameAgentLua(C#→Lua)、GameAgentProtocol(GameAgentFault)、GameAgentJson、GameAgentLog
 * [OUTPUT]: 对外提供 GameAgentAct（act 分发、统一前置管线、四个动词的执行与回执组装、延迟回执队列）
 * [POS]: game-mcp 桥的动作能力实现（技术实现 §5 动作执行管线、契约 methods.act）。
 *        前置顺序严格按契约 preconditions：解析 → 存在性 → 可见性 → 可用性 → expectSeq → 策略 → 暂停 → dryRun
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * M5 起实现全部四个动词：click（M3）、input / set（GameAgentFieldAct）、drag（GameAgentDrag）。
 * 动词参数按契约从 params.verbParams.<verb>.<key> 读，同时兼容 M3 客户端的顶层写法（params.point）。
 *
 * 选点：click 的 point 可给 rect 内归一化点 [nx, ny]（左上原点，0..1）；不给则中心优先、被挡自动采样，
 *        实际点随回执 hitPoint / pointAdjusted 返回（见 GameAgentInput 头注释）。
 *
 * 回执延迟：注入完成后不立刻取快照，而是等到下一帧泵（契约 Receipt.effects「到下一帧泵为止」），
 * 这样 digestAfter / state 才反映注入后的状态。drag 本身跨多帧，结束后同样再等一帧取快照。
 *
 * effects：注入前记下事件环游标，回执组装时把窗口内进入事件环的
 * window.opened/closed、toast、error、flow.changed 去重后截断 10 条（GameAgentEvents.CollectEffects）。
 */

using System;
using System.Collections.Generic;
using UnityEngine;
using UnityEngine.EventSystems;

/// <summary>act 的桥侧实现。</summary>
public static class GameAgentAct
{
    public const string ActionClick = "ui.click";
    public const string ActionInput = "ui.input";
    public const string ActionSet = "ui.set";
    public const string ActionDrag = "ui.drag";

    /// <summary>注入后至少等几帧泵再取快照。</summary>
    private const int PostFrames = 1;

    /// <summary>回执 effects 的条数上限（契约 Receipt.effects「去重截断 10 条」）。</summary>
    private const int MaxEffects = 10;

    private static readonly List<PendingAct> Pending = new List<PendingAct>();

    /// <summary>前置管线解析出来的目标。</summary>
    private sealed class Prepared
    {
        public GameAgentJson Id;
        public string ActionId;
        public string Verb;
        public string NodeId;
        public string Alias;
        public string Label;
        public string Hint;
        public string DigestBefore;
        public string Risk;
        public int InstanceId;
        public GameAgentJson Control;
        public GameAgentJson Snapshot;
    }

    private sealed class PendingAct
    {
        public GameAgentJson Id;
        public Action<string> Send;
        public IGameAgentContext Context;
        public string ActionId;
        public string NodeId;
        public string Label;
        public string Alias;
        public string DigestBefore;
        public string Risk;
        public bool BypassUi;
        public GameAgentJson Extras;
        public long EventCursor;
        public long StartTicks;
        public int FramesWaited;
    }

    /// <summary>是否还有等待回执的动作（含进行中的拖拽）。</summary>
    public static bool HasPending
    {
        get { return Pending.Count > 0 || GameAgentDrag.HasPending; }
    }

    /// <summary>清空延迟回执与进行中的拖拽（退出播放态 / 域重载）。</summary>
    public static void Reset()
    {
        Pending.Clear();
        GameAgentDrag.Reset();
        GameAgentInput.Reset();
        GameAgentPolicy.Reset();
    }

    // ------------------------------------------------------------------
    // 分发入口
    // ------------------------------------------------------------------

    /// <summary>
    /// 执行 act。response 为 null 表示回执已延后，由 <see cref="Tick"/> 在后续帧泵通过 deferredSend 发出。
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
            response = Fail(request, GameAgentFault.Create("INVALID_ARGS", "缺少 verb",
                "verb 取 click | input | set | drag"));
            return;
        }

        string actionId = ActionIdOf(verb);
        if (actionId == null)
        {
            response = Fail(request, GameAgentFault.Create("UNSUPPORTED",
                "桥不认识的 verb: " + verb,
                "verb 取 click | input | set | drag"));
            return;
        }

        bool dryRun;
        if (!request.TryGetBool("dryRun", out dryRun))
        {
            dryRun = false;
        }

        // click 的 point 形状先校验：M3 起就是「参数错优先于目标解析」，别改这个顺序。
        float[] point = null;
        GameAgentFault fault;
        if (verb == "click" && !TryReadClickPoint(request, out point, out fault))
        {
            response = Fail(request, fault);
            return;
        }

        Prepared prepared;
        if (!TryPrepare(request, context, verb, actionId, out prepared, out fault))
        {
            response = Fail(request, fault);
            return;
        }

        if (dryRun)
        {
            response = GameAgentProtocol.BuildResultResponse(request.Id, BuildReceipt(
                prepared, false, true, GameAgentObserve.CurrentSeq,
                prepared.DigestBefore, prepared.DigestBefore, prepared.Snapshot, 0,
                DryRunPlan(verb), GameAgentJson.NewArray(), DryRunExtras(verb, point)));
            return;
        }

        long startTicks = System.Diagnostics.Stopwatch.GetTimestamp();

        // 事件游标必须在注入前记：注入本身触发的事件也要算进 effects。
        long eventCursor = GameAgentEvents.LastSeq;

        GameObject target = prepared.InstanceId == 0 ? null : GameAgentObserve.FindByInstanceId(prepared.InstanceId);
        if (prepared.InstanceId != 0 && target == null)
        {
            response = Fail(request, GameAgentFault.Create("NODE_NOT_FOUND",
                "控件在解析后被销毁: " + prepared.NodeId, "重新 game_observe，用 filter 找"));
            return;
        }

        switch (verb)
        {
            case "click":
                ExecuteClick(request, context, deferredSend, prepared, target, point, startTicks, eventCursor, out response);
                return;

            case "input":
            case "set":
                ExecuteField(request, context, deferredSend, prepared, target, verb, startTicks, eventCursor, out response);
                return;

            case "drag":
                ExecuteDrag(request, context, deferredSend, prepared, startTicks, eventCursor, out response);
                return;
        }
    }

    /// <summary>主线程泵每帧调用：先推进拖拽，再推进延迟回执。</summary>
    public static void Tick()
    {
        try
        {
            GameAgentDrag.Tick();
        }
        catch (Exception e)
        {
            GameAgentLog.Error("drag 推进异常: " + e.Message);
        }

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

    // ------------------------------------------------------------------
    // 前置管线
    // ------------------------------------------------------------------

    private static string ActionIdOf(string verb)
    {
        switch (verb)
        {
            case "click":
                return ActionClick;
            case "input":
                return ActionInput;
            case "set":
                return ActionSet;
            case "drag":
                return ActionDrag;
            default:
                return null;
        }
    }

    private static string ToolOf(string actionId)
    {
        switch (actionId)
        {
            case ActionClick:
                return "game_click";
            case ActionInput:
                return "game_input";
            case ActionSet:
                return "game_set";
            case ActionDrag:
                return "game_drag";
            default:
                return "game_act";
        }
    }

    /// <summary>动词参数：优先 params.verbParams.&lt;verb&gt;.&lt;key&gt;，退回顶层 params.&lt;key&gt;（M3 客户端写法）。</summary>
    private static GameAgentJson VerbParam(GameAgentRequest request, string verb, string key)
    {
        GameAgentJson verbParams = request.GetParam("verbParams");
        if (verbParams != null && verbParams.IsObject)
        {
            GameAgentJson bucket = verbParams[verb];
            if (bucket != null && bucket.IsObject)
            {
                GameAgentJson value = bucket[key];
                if (value != null)
                {
                    return value;
                }
            }
        }

        return request.GetParam(key);
    }

    private static bool TryReadClickPoint(GameAgentRequest request, out float[] point, out GameAgentFault fault)
    {
        point = null;
        fault = null;

        GameAgentJson pointNode = VerbParam(request, "click", "point");
        if (pointNode == null || pointNode.IsNull)
        {
            return true;
        }

        if (!pointNode.IsArray || pointNode.Count != 2 || !pointNode[0].IsNumber || !pointNode[1].IsNumber)
        {
            fault = GameAgentFault.Create("INVALID_ARGS",
                "point 必须是 [nx, ny] 两个数字", "rect 内归一化坐标，左上原点，范围 0..1；不给则点中心");
            return false;
        }

        float px = (float)pointNode[0].AsDouble(0d);
        float py = (float)pointNode[1].AsDouble(0d);
        if (px < 0f || px > 1f || py < 0f || py > 1f)
        {
            fault = GameAgentFault.Create("INVALID_ARGS",
                "point 超出范围: [" + px + ", " + py + "]",
                "nx / ny 都必须在 0..1 之间（相对控件 rect）");
            return false;
        }

        point = new[] { px, py };
        return true;
    }

    /// <summary>
    /// 统一前置：解析 → 存在性 → 可见性 → 可用性 → expectSeq → 策略 → 暂停。
    /// drag 允许不给 node（from/to 自带端点），此时只走策略与暂停两步。
    /// </summary>
    private static bool TryPrepare(
        GameAgentRequest request,
        IGameAgentContext context,
        string verb,
        string actionId,
        out Prepared prepared,
        out GameAgentFault fault)
    {
        prepared = new Prepared
        {
            Id = request.Id,
            ActionId = actionId,
            Verb = verb,
            NodeId = request.GetString("node"),
            Alias = request.GetString("alias"),
            Risk = GameAgentPolicy.RiskOf(actionId)
        };

        fault = null;

        string node = prepared.NodeId;
        if (string.IsNullOrEmpty(node) && !string.IsNullOrEmpty(prepared.Alias))
        {
            node = prepared.Alias;
            prepared.NodeId = node;
        }

        if (string.IsNullOrEmpty(node))
        {
            if (verb != "drag")
            {
                fault = GameAgentFault.Create("INVALID_ARGS", "缺少 node（或 alias）", "用 game_observe 拿 nodeId");
                return false;
            }

            // drag 可以只给 from / to：端点自带解析，这里只过策略与暂停。
            if (!GameAgentPolicy.Check(actionId, null, context, out fault))
            {
                return false;
            }

            if (context.IsPaused)
            {
                fault = GameAgentFault.Create("GAME_PAUSED", "Editor 处于播放暂停，动作未执行",
                    "提示用户取消暂停；只读查询仍可用");
                return false;
            }

            return true;
        }

        // @alias 不在这里拦：Lua 的 Observe 入口已经把它换成 nodeId（别名表在 Registry）。
        // 这里只记下原始别名，回执里原样回给 Agent。
        if (node.StartsWith("@", StringComparison.Ordinal))
        {
            prepared.Alias = node;
        }

        // ---- 1) 解析 + 存在性 ----
        GameAgentJson snapshot;
        bool cached;
        if (!GameAgentObserve.TrySnapshot("node", null, node, false, context, true, out snapshot, out fault, out cached))
        {
            return false;
        }

        GameAgentJson controls = snapshot["controls"];
        GameAgentJson control = controls != null && controls.IsArray && controls.Count > 0 ? controls[0] : null;
        if (control == null || !control.IsObject)
        {
            fault = GameAgentFault.Create("NODE_NOT_FOUND", "当前界面不存在此控件: " + node,
                "重新 game_observe，用 filter 找");
            return false;
        }

        // 别名解析后，回执与后续 direct 兜底都必须用真实 nodeId：
        // DirectClick 是按 nodeId 定位节点的，喂它一个 @alias 会直接 NODE_NOT_FOUND。
        string resolvedNodeId = ReadString(control, "id");
        if (!string.IsNullOrEmpty(resolvedNodeId))
        {
            node = resolvedNodeId;
        }

        GameAgentJson instanceIdValue = control["_instanceId"];
        int instanceId = instanceIdValue != null && instanceIdValue.IsNumber ? instanceIdValue.AsInt(0) : 0;
        if (instanceId == 0)
        {
            fault = GameAgentFault.Create("NODE_NOT_FOUND", "控件没有可用的 instanceId: " + node,
                "重新 game_observe，用 filter 找");
            return false;
        }

        if (!HasAction(control, actionId))
        {
            fault = GameAgentFault.Create("INVALID_ARGS",
                "该控件不支持 " + actionId + ": " + node + "（kind=" + ReadString(control, "kind") + "）",
                "看控件的 actions 字段；只读控件（label 等）不能操作");
            return false;
        }

        prepared.NodeId = node;
        prepared.Label = ReadString(control, "label");
        prepared.Hint = ReadString(control, "hint");
        prepared.DigestBefore = ReadString(snapshot, "digest");
        prepared.InstanceId = instanceId;
        prepared.Control = control;
        prepared.Snapshot = snapshot;

        // ---- 2) 可见性 ----
        GameAgentJson state = control["state"];
        bool visible = state != null && state["visible"] != null && state["visible"].AsBool(false);
        if (!visible)
        {
            fault = GameAgentFault.Create("NODE_NOT_VISIBLE",
                "控件不可见: " + node, string.IsNullOrEmpty(prepared.Hint) ? null : prepared.Hint);
            return false;
        }

        GameAgentJson rect = control["rect"];
        if (rect == null || !rect.IsArray || rect.Count != 4)
        {
            fault = GameAgentFault.Create("NODE_NOT_VISIBLE",
                "控件拿不到几何（面积为 0 或对象已销毁）: " + node, "看 hints 与 window 视图确认原因");
            return false;
        }

        // ---- 3) 可用性（含 stopClicking 连点保护）----
        bool enabled = state != null && state["enabled"] != null && state["enabled"].AsBool(false);
        if (!enabled)
        {
            fault = GameAgentFault.Create("NODE_DISABLED",
                "控件置灰或处于连点保护: " + node,
                string.IsNullOrEmpty(prepared.Hint) ? "看 hints 与 window 视图确认原因" : prepared.Hint);
            return false;
        }

        // ---- 4) expectSeq ----
        int expectSeq;
        if (request.TryGetInt("expectSeq", out expectSeq))
        {
            if (expectSeq > GameAgentObserve.CurrentSeq)
            {
                fault = GameAgentFault.Create("INVALID_ARGS",
                    "expectSeq 大于桥当前 seq: " + expectSeq + " > " + GameAgentObserve.CurrentSeq,
                    "expectSeq 必须是最近一次 observe 返回的 seq");
                return false;
            }

            string digestAt;
            if (!GameAgentObserve.TryGetDigestAt(expectSeq, out digestAt) ||
                !string.Equals(digestAt, prepared.DigestBefore, StringComparison.Ordinal))
            {
                GameAgentFault stale = GameAgentFault.Create("NODE_STALE",
                    "expectSeq=" + expectSeq + " 的界面状态已变化，动作未执行",
                    "用返回的新快照重新决策");
                stale.Snapshot = TakeScreenSnapshot(context);
                fault = stale;
                return false;
            }
        }

        // ---- 5) 风险与策略 ----
        if (!GameAgentPolicy.Check(actionId, node, context, out fault))
        {
            return false;
        }

        // ---- 6) Editor 暂停 ----
        if (context.IsPaused)
        {
            fault = GameAgentFault.Create("GAME_PAUSED",
                "Editor 处于播放暂停，动作未执行", "提示用户取消暂停；只读查询仍可用");
            return false;
        }

        return true;
    }

    // ------------------------------------------------------------------
    // click
    // ------------------------------------------------------------------

    private static void ExecuteClick(
        GameAgentRequest request,
        IGameAgentContext context,
        Action<string> deferredSend,
        Prepared prepared,
        GameObject target,
        float[] point,
        long startTicks,
        long eventCursor,
        out string response)
    {
        response = null;

        GameAgentClickOutcome outcome;
        GameAgentFault fault;
        if (!GameAgentInput.TryClick(target, point, out outcome, out fault))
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
            if (!GameAgentLua.TryCall("GameAgent.DirectClick", new object[] { prepared.NodeId }, out luaJson, out luaFault))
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

        GameAgentJson extras = GameAgentJson.NewObject();
        GameAgentJson hitPoint = GameAgentJson.NewArray();
        hitPoint.Add(GameAgentJson.From((double)outcome.PointX));
        hitPoint.Add(GameAgentJson.From((double)outcome.PointY));
        extras.Set("hitPoint", hitPoint);
        extras.Set("pointAdjusted", outcome.PointAdjusted);

        Pending.Add(new PendingAct
        {
            Id = prepared.Id,
            Send = deferredSend,
            Context = context,
            ActionId = prepared.ActionId,
            NodeId = prepared.NodeId,
            Label = prepared.Label,
            Alias = prepared.Alias,
            DigestBefore = prepared.DigestBefore,
            Risk = prepared.Risk,
            BypassUi = outcome.BypassUi,
            Extras = extras,
            EventCursor = eventCursor,
            StartTicks = startTicks,
            FramesWaited = 0
        });

        GameAgentLog.VerboseLog("act click 已注入: " + prepared.NodeId + " route=" + outcome.Route);
    }

    // ------------------------------------------------------------------
    // input / set
    // ------------------------------------------------------------------

    private static void ExecuteField(
        GameAgentRequest request,
        IGameAgentContext context,
        Action<string> deferredSend,
        Prepared prepared,
        GameObject target,
        string verb,
        long startTicks,
        long eventCursor,
        out string response)
    {
        response = null;

        GameAgentFieldOutcome outcome;
        GameAgentFault fault;
        bool ok = verb == "input"
            ? GameAgentFieldAct.TryInput(
                target,
                VerbParam(request, "input", "text"),
                ReadBool(request, "input", "submit"),
                ReadBool(request, "input", "clear"),
                out outcome,
                out fault)
            : GameAgentFieldAct.TrySet(
                target,
                VerbParam(request, "set", "kind"),
                VerbParam(request, "set", "value"),
                VerbParam(request, "set", "index"),
                out outcome,
                out fault);

        if (!ok)
        {
            response = Fail(request, fault);
            return;
        }

        GameAgentJson extras = GameAgentJson.NewObject();
        if (outcome.ValueAfter != null)
        {
            extras.Set("valueAfter", outcome.ValueAfter);
        }

        if (outcome.Noop)
        {
            extras.Set("noop", true);
        }

        if (!string.IsNullOrEmpty(outcome.Hint))
        {
            extras.Set("hint", outcome.Hint);
        }

        Pending.Add(new PendingAct
        {
            Id = prepared.Id,
            Send = deferredSend,
            Context = context,
            ActionId = prepared.ActionId,
            NodeId = prepared.NodeId,
            Label = prepared.Label,
            Alias = prepared.Alias,
            DigestBefore = prepared.DigestBefore,
            Risk = prepared.Risk,
            BypassUi = outcome.BypassUi,
            Extras = extras,
            EventCursor = eventCursor,
            StartTicks = startTicks,
            FramesWaited = 0
        });

        GameAgentLog.VerboseLog("act " + verb + " 已写入: " + prepared.NodeId + " noop=" + outcome.Noop);
    }

    private static bool ReadBool(GameAgentRequest request, string verb, string key)
    {
        GameAgentJson value = VerbParam(request, verb, key);
        return value != null && value.IsBoolean && value.AsBool(false);
    }

    // ------------------------------------------------------------------
    // drag
    // ------------------------------------------------------------------

    private static void ExecuteDrag(
        GameAgentRequest request,
        IGameAgentContext context,
        Action<string> deferredSend,
        Prepared prepared,
        long startTicks,
        long eventCursor,
        out string response)
    {
        response = null;

        GameAgentFault fault;
        Vector2 from;
        GameObject fromTarget;
        if (!TryResolveEndpoint(request, context, "from", out from, out fromTarget, out fault))
        {
            response = Fail(request, fault);
            return;
        }

        Vector2 to;
        GameObject toTarget;
        if (!TryResolveEndpoint(request, context, "to", out to, out toTarget, out fault))
        {
            response = Fail(request, fault);
            return;
        }

        int durationMs = GameAgentDrag.DefaultDurationMs;
        GameAgentJson durationNode = VerbParam(request, "drag", "durationMs");
        if (durationNode != null && durationNode.IsNumber)
        {
            durationMs = durationNode.AsInt(GameAgentDrag.DefaultDurationMs);
            if (durationMs <= 0)
            {
                response = Fail(request, GameAgentFault.Create("INVALID_ARGS", "durationMs 必须为正数",
                    "默认 " + GameAgentDrag.DefaultDurationMs + "，上限 " + GameAgentDrag.MaxDurationMs));
                return;
            }

            if (durationMs > GameAgentDrag.MaxDurationMs)
            {
                durationMs = GameAgentDrag.MaxDurationMs;
            }
        }

        // from 给了 nodeId 时，起点必须是这个节点自己（或其后代）——被别的元素挡住就报 NODE_OCCLUDED，
        // 不做「拖到别的东西上」这种猜测。
        if (fromTarget != null)
        {
            RaycastResult hit;
            if (!GameAgentInput.TryRaycastFirst(from, out hit))
            {
                response = Fail(request, GameAgentFault.Create("NODE_OCCLUDED",
                    "拖拽起点此刻点不到任何元素: " + prepared.NodeId,
                    "先处理挡住的弹窗/引导，再重试"));
                return;
            }

            if (!GameAgentInput.HitsTarget(hit.gameObject, fromTarget))
            {
                GameAgentFault occluded = GameAgentFault.Create("NODE_OCCLUDED",
                    "拖拽起点被更高层元素挡住: " + hit.gameObject.name,
                    "先处理挡住的弹窗/引导，再重试");
                occluded.Snapshot = TakeScreenSnapshot(context);
                response = Fail(request, occluded);
                return;
            }
        }

        GameAgentJson id = prepared.Id;
        string digestBefore = prepared.DigestBefore;
        long cursor = eventCursor;
        long started = startTicks;

        bool begun = GameAgentDrag.TryBegin(from, to, durationMs, context, result =>
        {
            if (!result.Completed)
            {
                if (deferredSend != null)
                {
                    deferredSend(GameAgentProtocol.BuildErrorResponse(id, result.Fault));
                }

                return;
            }

            GameAgentJson extras = GameAgentJson.NewObject();
            extras.Set("mode", result.Mode);
            if (result.ValueAfter != null)
            {
                extras.Set("valueAfter", result.ValueAfter);
            }

            Pending.Add(new PendingAct
            {
                Id = id,
                Send = deferredSend,
                Context = context,
                ActionId = prepared.ActionId,
                NodeId = prepared.NodeId,
                Label = prepared.Label,
                Alias = prepared.Alias,
                DigestBefore = digestBefore,
                Risk = prepared.Risk,
                BypassUi = false,
                Extras = extras,
                EventCursor = cursor,
                StartTicks = started,
                FramesWaited = 0
            });
        }, out fault);

        if (!begun)
        {
            response = Fail(request, fault);
        }
    }

    /// <summary>
    /// 解析 drag 端点：nodeId（取节点中心）或归一化屏幕点 { x, y }（左上原点，0..1）。
    /// </summary>
    private static bool TryResolveEndpoint(
        GameAgentRequest request,
        IGameAgentContext context,
        string key,
        out Vector2 point,
        out GameObject target,
        out GameAgentFault fault)
    {
        point = Vector2.zero;
        target = null;
        fault = null;

        GameAgentJson spec = VerbParam(request, "drag", key);
        if (spec == null || spec.IsNull)
        {
            fault = GameAgentFault.Create("INVALID_ARGS", "drag 缺少 " + key,
                key + " 传 nodeId，或归一化屏幕点 { x, y }（左上原点，0..1）");
            return false;
        }

        float screenW = Screen.width;
        float screenH = Screen.height;

        if (spec.IsObject && spec["x"] != null && spec["y"] != null &&
            spec["x"].IsNumber && spec["y"].IsNumber)
        {
            float nx = (float)spec["x"].AsDouble(0d);
            float ny = (float)spec["y"].AsDouble(0d);
            if (nx < 0f || nx > 1f || ny < 0f || ny > 1f)
            {
                fault = GameAgentFault.Create("INVALID_ARGS",
                    key + " 超出范围: { x: " + nx + ", y: " + ny + " }",
                    "x / y 都必须在 0..1 之间（相对屏幕，左上原点）");
                return false;
            }

            // 对外是左上原点，Unity 屏幕坐标是左下原点。
            point = new Vector2(nx * screenW, (1f - ny) * screenH);
            return true;
        }

        if (!spec.IsString)
        {
            fault = GameAgentFault.Create("INVALID_ARGS",
                key + " 必须是 nodeId 或 { x, y }",
                "nodeId 用 game_observe 拿；点用归一化屏幕坐标");
            return false;
        }

        string nodeId = spec.AsString(null);
        if (string.IsNullOrEmpty(nodeId))
        {
            fault = GameAgentFault.Create("INVALID_ARGS", key + " 的 nodeId 为空", "用 game_observe 拿 nodeId");
            return false;
        }

        GameAgentJson snapshot;
        bool cached;
        if (!GameAgentObserve.TrySnapshot("node", null, nodeId, false, context, true, out snapshot, out fault, out cached))
        {
            return false;
        }

        GameAgentJson controls = snapshot["controls"];
        GameAgentJson control = controls != null && controls.IsArray && controls.Count > 0 ? controls[0] : null;
        if (control == null || !control.IsObject)
        {
            fault = GameAgentFault.Create("NODE_NOT_FOUND", "当前界面不存在此控件: " + nodeId,
                "重新 game_observe，用 filter 找");
            return false;
        }

        GameAgentJson instanceIdValue = control["_instanceId"];
        int instanceId = instanceIdValue != null && instanceIdValue.IsNumber ? instanceIdValue.AsInt(0) : 0;
        GameObject go = instanceId == 0 ? null : GameAgentObserve.FindByInstanceId(instanceId);
        RectTransform rt = go == null ? null : go.transform as RectTransform;
        if (rt == null)
        {
            fault = GameAgentFault.Create("NODE_NOT_FOUND", "端点控件拿不到几何: " + nodeId,
                "重新 game_observe，用 filter 找");
            return false;
        }

        Camera uiCamera = GameAgentObserve.ResolveUiCamera();
        if (!GameAgentObserve.TryGetScreenPoint(rt, uiCamera, 0.5f, 0.5f, out point))
        {
            fault = GameAgentFault.Create("NODE_NOT_VISIBLE", "端点控件算不出屏幕点: " + nodeId,
                "看 hints 与 window 视图确认原因");
            return false;
        }

        target = go;
        return true;
    }

    // ------------------------------------------------------------------
    // 回执
    // ------------------------------------------------------------------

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

        GameAgentJson extras = pending.Extras ?? GameAgentJson.NewObject();
        if (!ok)
        {
            extras.Set("note", "动作已执行，但动作后快照失败: " + (fault == null ? "?" : fault.Message));
        }

        GameAgentJson receipt = BuildReceipt(
            pending.Id, pending.ActionId, pending.NodeId, pending.Label, pending.Alias,
            true, false, pending.Risk, pending.BypassUi,
            atSeq, pending.DigestBefore, digestAfter ?? string.Empty, ok ? after : null, elapsedMs, null,
            GameAgentEvents.CollectEffects(pending.EventCursor, MaxEffects), extras);

        if (pending.Send != null)
        {
            pending.Send(GameAgentProtocol.BuildResultResponse(pending.Id, receipt));
        }
    }

    private static GameAgentJson BuildReceipt(
        Prepared prepared,
        bool executed,
        bool dryRun,
        long atSeq,
        string digestBefore,
        string digestAfter,
        GameAgentJson snapshot,
        double elapsedMs,
        string dryRunPlan,
        GameAgentJson effects,
        GameAgentJson extras)
    {
        return BuildReceipt(
            prepared.Id, prepared.ActionId, prepared.NodeId, prepared.Label, prepared.Alias,
            executed, dryRun, prepared.Risk, false,
            atSeq, digestBefore, digestAfter, snapshot, elapsedMs, dryRunPlan, effects, extras);
    }

    private static GameAgentJson BuildReceipt(
        GameAgentJson id,
        string actionId,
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
        GameAgentJson effects,
        GameAgentJson extras)
    {
        GameAgentJson receipt = GameAgentJson.NewObject();
        receipt.Set("ok", true);
        receipt.Set("actionId", actionId);
        receipt.Set("tool", ToolOf(actionId));

        GameAgentJson target = GameAgentJson.NewObject();
        target.Set("node", string.IsNullOrEmpty(nodeId) ? GameAgentJson.Null() : GameAgentJson.From(nodeId));
        target.Set("label", string.IsNullOrEmpty(label) ? GameAgentJson.Null() : GameAgentJson.From(label));
        target.Set("alias", string.IsNullOrEmpty(alias) ? GameAgentJson.Null() : GameAgentJson.From(alias));
        receipt.Set("target", target);

        receipt.Set("executed", executed);
        receipt.Set("dryRun", dryRun);
        receipt.Set("risk", risk);
        receipt.Set("bypassUi", bypassUi);

        receipt.Set("atSeq", atSeq);
        receipt.Set("digestBefore", digestBefore ?? string.Empty);
        receipt.Set("digestAfter", digestAfter ?? string.Empty);

        // M4 起填真实事件（去重截断 10 条）；dryRun 不执行，恒为空数组。
        receipt.Set("effects", effects ?? GameAgentJson.NewArray());

        receipt.Set("state", GameAgentObserve.BuildStateSummary(snapshot));
        receipt.Set("elapsedMs", elapsedMs);

        if (!string.IsNullOrEmpty(dryRunPlan))
        {
            receipt.Set("dryRunPlan", dryRunPlan);
        }

        // 动词专属字段：hitPoint / pointAdjusted（click）、valueAfter / noop（input、set）、mode（drag）。
        if (extras != null && extras.IsObject)
        {
            for (int i = 0; i < extras.Keys.Count; i++)
            {
                string key = extras.Keys[i];
                receipt.Set(key, extras[key]);
            }
        }

        return receipt;
    }

    private static string DryRunPlan(string verb)
    {
        switch (verb)
        {
            case "click":
                return "将执行：射线命中校验 → pointerEnter/Down/Up/Click/Exit 注入";
            case "input":
                return "将执行：激活输入框 → 写 text（触发 onValueChanged）→ 回读校验 → 可选 submit 触发 onEndEdit";
            case "set":
                return "将执行：按 kind 写组件值（触发 onValueChanged）→ 回读校验";
            case "drag":
                return "将执行：解析 from/to → pointerDown → beginDrag → 逐帧 OnDrag → endDrag/pointerUp";
            default:
                return null;
        }
    }

    private static GameAgentJson DryRunExtras(string verb, float[] point)
    {
        if (verb != "click")
        {
            return GameAgentJson.NewObject();
        }

        GameAgentJson extras = GameAgentJson.NewObject();
        GameAgentJson hitPoint = GameAgentJson.NewArray();
        hitPoint.Add(GameAgentJson.From((double)(point == null ? 0.5f : point[0])));
        hitPoint.Add(GameAgentJson.From((double)(point == null ? 0.5f : point[1])));
        extras.Set("hitPoint", hitPoint);
        extras.Set("pointAdjusted", false);
        return extras;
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
