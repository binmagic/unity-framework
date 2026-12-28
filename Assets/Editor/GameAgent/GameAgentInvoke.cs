/**
 * [INPUT]: 依赖 GameAgentProtocol(GameAgentRequest/GameAgentFault/ParseRequest)、GameAgentLua(C#→Lua)、
 *          GameAgentAct(注入原语)、GameAgentWait(等待原语)、GameAgentObserve(快照/seq)、
 *          GameAgentEvents(effects)、GameAgentPolicy(策略闸)、GameAgentQuery(gm 同步)、GameAgentJson、GameAgentLog
 * [OUTPUT]: 对外提供 GameAgentInvoke（invoke 的桥侧实现：Lua 出计划 → 桥逐步执行 → 失败即停）
 * [POS]: game-mcp M6 的自定义动作执行器（技术实现 §5.5、契约 methods.invoke）。
 *        不做 Lua→C# 回调：非注入步骤由桥把 stepJson / stateJson 递回 GameAgent.Evaluate
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 状态机由主线程泵逐帧推进（GameAgentInvoke.Tick），**不在延迟回执回调里直接启动下一步**：
 * act / wait 的回执是在它们自己的 Tick 里发出的，在回调里重入会让 Pending 列表边遍历边增长。
 * 回调只记录结果，下一步由本类自己的 Tick 启动——每步之间天然隔一帧，
 * 也正好满足「每步之间重新 Resolve / 取状态」。
 *
 * macro 内部不使用外部 expectSeq（技术实现 §5.5）：expectSeq 只用于 invoke 整体的前置校验。
 */

using System;
using System.Collections.Generic;

/// <summary>invoke 的桥侧实现。</summary>
public static class GameAgentInvoke
{
    /// <summary>整个 invoke 的总超时（一步卡住不能把桥挂死）。</summary>
    private const int DefaultTimeoutMs = 30000;

    /// <summary>单步超时（act 的延迟回执 / wait 的收敛都应有界）。</summary>
    private const int StepTimeoutMs = 15000;

    /// <summary>回执 effects 的条数上限（与 act 一致）。</summary>
    private const int MaxEffects = 10;

    private static readonly List<PendingInvoke> Pending = new List<PendingInvoke>();

    private sealed class PendingInvoke
    {
        public GameAgentJson Id;
        public Action<string> Send;
        public IGameAgentContext Context;
        public string ActionId;
        public string Risk;
        public bool BypassUi;
        public bool DryRun;
        public GameAgentJson Steps;
        public int Index;
        public List<GameAgentJson> StepReceipts;
        public long StartTicks;
        public long EventCursor;
        public string DigestBefore;

        /// <summary>当前步是否已发出且尚未收到回执。</summary>
        public bool StepInFlight;

        /// <summary>当前步是否已收到回执（待处理）。</summary>
        public bool StepDone;

        /// <summary>当前步的原始 JSON-RPC 响应。</summary>
        public string StepResponse;

        public long StepStartTicks;
    }

    /// <summary>是否还有执行中的 invoke。</summary>
    public static bool HasPending
    {
        get { return Pending.Count > 0; }
    }

    /// <summary>清空队列（退出播放态 / 域重载 / 停桥）。</summary>
    public static void Reset()
    {
        Pending.Clear();
    }

    // ------------------------------------------------------------------
    // 分发入口
    // ------------------------------------------------------------------

    /// <summary>
    /// 执行 invoke。response 为 null 表示回执延后，由 <see cref="Tick"/> 逐帧推进后经 deferredSend 发出。
    /// </summary>
    public static void TryInvoke(
        GameAgentRequest request,
        IGameAgentContext context,
        Action<string> deferredSend,
        out string response)
    {
        response = null;

        string id = request.GetString("id");
        if (string.IsNullOrEmpty(id))
        {
            response = Fail(request, GameAgentFault.Create("INVALID_ARGS", "缺少 id",
                "id 形如 <命名空间>.<名字>；用 game_manifest(section=actions) 枚举"));
            return;
        }

        bool dryRun;
        if (!request.TryGetBool("dryRun", out dryRun))
        {
            dryRun = false;
        }

        GameAgentQuery.SyncAllowGm(context);

        // ---- expectSeq：只做 invoke 整体的前置校验（macro 内部不用）----
        int expectSeq;
        if (request.TryGetInt("expectSeq", out expectSeq))
        {
            GameAgentJson before = TakeScreenSnapshot(context);
            string digestNow = ReadString(before, "digest");

            string digestAt;
            if (expectSeq > GameAgentObserve.CurrentSeq)
            {
                response = Fail(request, GameAgentFault.Create("INVALID_ARGS",
                    "expectSeq 大于桥当前 seq: " + expectSeq + " > " + GameAgentObserve.CurrentSeq,
                    "expectSeq 必须是最近一次 observe 返回的 seq"));
                return;
            }

            if (!GameAgentObserve.TryGetDigestAt(expectSeq, out digestAt) ||
                !string.Equals(digestAt, digestNow, StringComparison.Ordinal))
            {
                GameAgentFault stale = GameAgentFault.Create("NODE_STALE",
                    "expectSeq=" + expectSeq + " 的界面状态已变化，动作未执行",
                    "用返回的新快照重新决策");
                stale.Snapshot = before;
                response = Fail(request, stale);
                return;
            }
        }

        // ---- 取计划 ----
        GameAgentJson paramsNode = request.GetParam("params");
        string paramsJson = paramsNode != null && paramsNode.IsObject ? paramsNode.ToJson() : "{}";

        string luaJson;
        GameAgentFault luaFault;
        if (!GameAgentLua.TryCall("GameAgent.Plan", new object[] { id, paramsJson, dryRun },
                out luaJson, out luaFault))
        {
            response = Fail(request, luaFault);
            return;
        }

        GameAgentJson envelope;
        string parseError;
        if (!GameAgentJson.TryParse(luaJson, out envelope, out parseError) || envelope == null)
        {
            response = Fail(request, GameAgentFault.Create("GAME_ERROR",
                "Plan 返回的 JSON 无法解析: " + parseError, null));
            return;
        }

        if (envelope["ok"] == null || !envelope["ok"].AsBool(false))
        {
            response = Fail(request, GameAgentFault.Create(
                envelope["code"] != null ? envelope["code"].AsString("GAME_ERROR") : "GAME_ERROR",
                envelope["message"] != null ? envelope["message"].AsString(null) : "生成计划失败",
                envelope["hint"] != null ? envelope["hint"].AsString(null) : null));
            return;
        }

        GameAgentJson plan = envelope["data"];
        string kind = ReadString(plan, "kind");
        string risk = ReadString(plan, "risk");
        bool bypassUi = plan["bypassUi"] != null && plan["bypassUi"].AsBool(false);

        // ---- 策略闸（按 Pack 声明的 risk 判）----
        GameAgentFault policyFault;
        if (!GameAgentPolicy.Check(id, null, context, out policyFault, risk))
        {
            response = Fail(request, policyFault);
            return;
        }

        // ---- Editor 暂停 ----
        if (context.IsPaused)
        {
            response = Fail(request, GameAgentFault.Create("GAME_PAUSED",
                "Editor 处于播放暂停，动作未执行", "提示用户取消暂停；只读查询仍可用"));
            return;
        }

        GameAgentJson before2 = TakeScreenSnapshot(context);
        string digestBefore = ReadString(before2, "digest");
        long startTicks = System.Diagnostics.Stopwatch.GetTimestamp();
        long eventCursor = GameAgentEvents.LastSeq;

        // ---- handler：Lua 内已执行完，纯数据返回 ----
        if (kind == "handler")
        {
            GameAgentJson receipt = BuildReceipt(
                request.Id, id, risk, bypassUi, !dryRun, dryRun,
                GameAgentObserve.CurrentSeq, digestBefore, digestBefore, before2,
                ElapsedMs(startTicks, System.Diagnostics.Stopwatch.GetTimestamp()),
                GameAgentEvents.CollectEffects(eventCursor, MaxEffects),
                null, null);

            GameAgentJson result = plan["result"];
            if (result != null)
            {
                receipt.Set("result", result);
            }

            if (dryRun)
            {
                receipt.Set("note", ReadString(plan, "note") ?? "handler 型动作 dryRun 不执行");
            }

            response = GameAgentProtocol.BuildResultResponse(request.Id, receipt);
            return;
        }

        // ---- macro ----
        GameAgentJson steps = plan["steps"];
        if (steps == null || !steps.IsArray || steps.Count == 0)
        {
            response = Fail(request, GameAgentFault.Create("GAME_ERROR",
                "macro 计划没有 steps", "检查 Pack 的 steps 声明"));
            return;
        }

        PendingInvoke pending = new PendingInvoke
        {
            Id = request.Id,
            Send = deferredSend,
            Context = context,
            ActionId = id,
            Risk = risk,
            BypassUi = bypassUi,
            DryRun = dryRun,
            Steps = steps,
            Index = 0,
            StepReceipts = new List<GameAgentJson>(),
            StartTicks = startTicks,
            EventCursor = eventCursor,
            DigestBefore = digestBefore
        };

        if (dryRun)
        {
            // dryRun：逐步做「可解析 + 前置校验」，不产生任何注入。
            // 直接在这里跑完——act 的 dryRun 路径是同步返回的，不进延迟队列。
            string dryResponse;
            RunDryRun(pending, out dryResponse);
            response = dryResponse;
            return;
        }

        Pending.Add(pending);
        StartStep(pending);
    }

    // ------------------------------------------------------------------
    // 逐帧推进
    // ------------------------------------------------------------------

    /// <summary>主线程泵每帧调用。</summary>
    public static void Tick()
    {
        if (Pending.Count == 0)
        {
            return;
        }

        for (int i = Pending.Count - 1; i >= 0; i--)
        {
            PendingInvoke pending = Pending[i];
            long now = System.Diagnostics.Stopwatch.GetTimestamp();

            // 整体超时
            if (ElapsedMs(pending.StartTicks, now) > DefaultTimeoutMs)
            {
                Pending.RemoveAt(i);
                Finish(pending, false, GameAgentFault.Create("TIMEOUT",
                    "invoke 总耗时超过 " + DefaultTimeoutMs + "ms，已中止",
                    "看 steps 里已完成到第几步；拆小动作或加 ui.wait"));
                continue;
            }

            if (pending.StepInFlight && !pending.StepDone)
            {
                // 单步超时：正常情况下 act / wait 都会自己回，兜底防挂死。
                if (ElapsedMs(pending.StepStartTicks, now) > StepTimeoutMs)
                {
                    Pending.RemoveAt(i);
                    Finish(pending, false, GameAgentFault.Create("TIMEOUT",
                        "第 " + pending.Index + " 步超过 " + StepTimeoutMs + "ms 未回执，已中止",
                        "看 steps 里已完成到第几步"));
                }
                continue;
            }

            if (pending.StepDone)
            {
                pending.StepDone = false;
                pending.StepInFlight = false;

                GameAgentFault stepFault;
                if (!RecordStepResult(pending, pending.StepResponse, out stepFault))
                {
                    Pending.RemoveAt(i);
                    Finish(pending, false, stepFault);
                    continue;
                }

                pending.Index++;
                if (pending.Index >= pending.Steps.Count)
                {
                    Pending.RemoveAt(i);
                    Finish(pending, true, null);
                    continue;
                }

                StartStep(pending);
                continue;
            }

            // 既不在飞行中也没完成：说明这一步是同步返回的（前置失败），已在 StartStep 里处理。
            // 这里保守地再启动一次，避免死等。
            StartStep(pending);
        }
    }

    // ------------------------------------------------------------------
    // 单步执行
    // ------------------------------------------------------------------

    private static void StartStep(PendingInvoke pending)
    {
        GameAgentJson step = pending.Steps[pending.Index];
        string kind = ReadString(step, "kind");

        pending.StepInFlight = true;
        pending.StepDone = false;
        pending.StepResponse = null;
        pending.StepStartTicks = System.Diagnostics.Stopwatch.GetTimestamp();

        Action<string> capture = response =>
        {
            pending.StepResponse = response;
            pending.StepDone = true;
        };

        string immediate;
        if (kind == "ui.wait")
        {
            GameAgentRequest waitRequest = BuildWaitRequest(pending.Index, step);
            GameAgentWait.TryWait(waitRequest, pending.Context, capture, out immediate);
        }
        else if (kind == "flow.expect" || kind == "query.check" || kind == "emit")
        {
            immediate = RunEvaluateStep(pending, step);
        }
        else
        {
            GameAgentRequest actRequest = BuildActRequest(pending.Index, step);
            if (actRequest == null)
            {
                immediate = GameAgentProtocol.BuildErrorResponse(
                    GameAgentJson.From(pending.Index),
                    GameAgentFault.Create("INVALID_ARGS",
                        "第 " + pending.Index + " 步的 kind 不是可执行步骤: " + kind,
                        "kind 取 ui.click / ui.input / ui.set / ui.drag / ui.wait / flow.expect / query.check / emit"));
            }
            else
            {
                GameAgentAct.TryAct(actRequest, pending.Context, capture, out immediate);
            }
        }

        if (immediate != null)
        {
            // 同步返回：前置失败或 dryRun。直接记结果，下一帧 Tick 处理。
            pending.StepResponse = immediate;
            pending.StepDone = true;
            pending.StepInFlight = false;
        }

        GameAgentLog.VerboseLog("invoke " + pending.ActionId + " 步骤 " + pending.Index + " (" + kind + ") 已发出");
    }

    /// <summary>把一个 macro 步骤变成一条 act 请求（复用 M3/M5 的全部前置管线）。</summary>
    /// <param name="dryRun">
    /// true 时给 act 请求带上 dryRun —— 不带的话 act 会真的注入，
    /// 「invoke dryRun 零注入」就变成了一句空话（invoke 的 dryRun 必须靠 act 的 dryRun 落地）。
    /// </param>
    private static GameAgentRequest BuildActRequest(int index, GameAgentJson step, bool dryRun = false)
    {
        string kind = ReadString(step, "kind");
        string verb = null;
        if (kind == "ui.click")
        {
            verb = "click";
        }
        else if (kind == "ui.input")
        {
            verb = "input";
        }
        else if (kind == "ui.set")
        {
            verb = "set";
        }
        else if (kind == "ui.drag")
        {
            verb = "drag";
        }
        else
        {
            return null;
        }

        GameAgentJson paramsNode = GameAgentJson.NewObject();
        paramsNode.Set("verb", verb);

        if (dryRun)
        {
            paramsNode.Set("dryRun", true);
        }

        string node = ReadString(step, "node");
        if (!string.IsNullOrEmpty(node))
        {
            paramsNode.Set("node", node);
        }

        // 动词参数放 verbParams.<verb>，与契约 act.params.verbParams 同构；
        // 步骤顶层的 point 也要带过去（click 的选点）。
        GameAgentJson verbBucket = GameAgentJson.NewObject();
        GameAgentJson stepParams = step["params"];
        if (stepParams != null && stepParams.IsObject)
        {
            for (int i = 0; i < stepParams.Keys.Count; i++)
            {
                string key = stepParams.Keys[i];
                verbBucket.Set(key, stepParams[key]);
            }
        }

        if (verb == "click" && step["point"] != null)
        {
            verbBucket.Set("point", step["point"]);
        }

        GameAgentJson verbParams = GameAgentJson.NewObject();
        verbParams.Set(verb, verbBucket);
        paramsNode.Set("verbParams", verbParams);

        GameAgentJson root = GameAgentJson.NewObject();
        root.Set("id", GameAgentJson.From(index));
        root.Set("method", "act");
        root.Set("params", paramsNode);

        return GameAgentProtocol.ParseRequest(root.ToJson());
    }

    /// <summary>把一个 macro 步骤变成一条 wait 请求。</summary>
    private static GameAgentRequest BuildWaitRequest(int index, GameAgentJson step)
    {
        GameAgentJson paramsNode = GameAgentJson.NewObject();

        GameAgentJson stepParams = step["params"];
        if (stepParams != null && stepParams.IsObject)
        {
            for (int i = 0; i < stepParams.Keys.Count; i++)
            {
                string key = stepParams.Keys[i];
                paramsNode.Set(key, stepParams[key]);
            }
        }

        // 平铺写法兜底（Pack 可能把 until 直接写在步骤顶层）。
        if (paramsNode["until"] == null && step["until"] != null)
        {
            paramsNode.Set("until", step["until"]);
        }

        if (paramsNode["timeoutMs"] == null)
        {
            paramsNode.Set("timeoutMs", 5000);
        }

        GameAgentJson root = GameAgentJson.NewObject();
        root.Set("id", GameAgentJson.From(index));
        root.Set("method", "wait");
        root.Set("params", paramsNode);

        return GameAgentProtocol.ParseRequest(root.ToJson());
    }

    /// <summary>跑一个非注入步骤（flow.expect / query.check / emit），同步返回 JSON-RPC 响应。</summary>
    private static string RunEvaluateStep(PendingInvoke pending, GameAgentJson step)
    {
        GameAgentJson snapshot = TakeScreenSnapshot(pending.Context);
        GameAgentJson state = GameAgentObserve.BuildStateSummary(snapshot);

        string luaJson;
        GameAgentFault luaFault;
        if (!GameAgentLua.TryCall("GameAgent.Evaluate",
                new object[] { step.ToJson(), state != null ? state.ToJson() : "{}" },
                out luaJson, out luaFault))
        {
            return GameAgentProtocol.BuildErrorResponse(GameAgentJson.From(pending.Index), luaFault);
        }

        GameAgentJson envelope;
        string parseError;
        if (!GameAgentJson.TryParse(luaJson, out envelope, out parseError) || envelope == null)
        {
            return GameAgentProtocol.BuildErrorResponse(GameAgentJson.From(pending.Index),
                GameAgentFault.Create("GAME_ERROR", "Evaluate 返回的 JSON 无法解析: " + parseError, null));
        }

        if (envelope["ok"] == null || !envelope["ok"].AsBool(false))
        {
            return GameAgentProtocol.BuildErrorResponse(GameAgentJson.From(pending.Index),
                GameAgentFault.Create(
                    envelope["code"] != null ? envelope["code"].AsString("GAME_ERROR") : "GAME_ERROR",
                    envelope["message"] != null ? envelope["message"].AsString(null) : "步骤判定失败",
                    envelope["hint"] != null ? envelope["hint"].AsString(null) : null));
        }

        GameAgentJson data = envelope["data"];
        bool stepOk = data != null && data["ok"] != null && data["ok"].AsBool(false);

        if (stepOk)
        {
            return GameAgentProtocol.BuildResultResponse(GameAgentJson.From(pending.Index),
                GameAgentJson.NewObject());
        }

        return GameAgentProtocol.BuildErrorResponse(GameAgentJson.From(pending.Index),
            GameAgentFault.Create(
                data != null && data["code"] != null ? data["code"].AsString("PRECONDITION_FAILED") : "PRECONDITION_FAILED",
                data != null && data["message"] != null ? data["message"].AsString(null) : "步骤判定未通过",
                data != null && data["hint"] != null ? data["hint"].AsString(null) : null));
    }

    // ------------------------------------------------------------------
    // dryRun
    // ------------------------------------------------------------------

    /// <summary>
    /// dryRun：逐步做「可解析 + 前置校验」，不产生任何注入。
    /// 注入类步骤走 act 的 dryRun 分支（它做完整前置但不注入）；判定类步骤只回声明不执行。
    /// </summary>
    private static void RunDryRun(PendingInvoke pending, out string response)
    {
        for (int i = 0; i < pending.Steps.Count; i++)
        {
            GameAgentJson step = pending.Steps[i];
            string kind = ReadString(step, "kind");

            string stepResponse;
            if (kind == "flow.expect" || kind == "query.check" || kind == "emit")
            {
                // 判定类步骤 dryRun 不执行（emit 会真写事件，query.check 会真跑查询）。
                stepResponse = GameAgentProtocol.BuildResultResponse(GameAgentJson.From(i),
                    GameAgentJson.NewObject());
            }
            else if (kind == "ui.wait")
            {
                // wait 的 dryRun 没有意义（它不注入，只是等）；直接标记为将执行。
                stepResponse = GameAgentProtocol.BuildResultResponse(GameAgentJson.From(i),
                    GameAgentJson.NewObject());
            }
            else
            {
                GameAgentRequest actRequest = BuildActRequest(i, step, true);
                if (actRequest == null)
                {
                    response = GameAgentProtocol.BuildErrorResponse(pending.Id,
                        GameAgentFault.Create("INVALID_ARGS",
                            "第 " + i + " 步的 kind 不是可执行步骤: " + kind, null));
                    return;
                }

                // 复用 act 的 dryRun：完整前置校验 + 零注入。
                GameAgentAct.TryAct(actRequest, pending.Context, null, out stepResponse);
            }

            GameAgentFault stepFault;
            // RecordStepResult 用 pending.Index 去 steps 里取这一步的 kind / nodeId，
            // 不先对齐就会把每一步都记成第 0 步的形状。
            pending.Index = i;
            if (!RecordStepResult(pending, stepResponse, out stepFault))
            {
                response = FinishDryRun(pending, false, stepFault);
                return;
            }
        }

        response = FinishDryRun(pending, true, null);
    }

    private static string FinishDryRun(PendingInvoke pending, bool ok, GameAgentFault fault)
    {
        GameAgentJson snapshot = TakeScreenSnapshot(pending.Context);

        GameAgentJson receipt = BuildReceipt(
            pending.Id, pending.ActionId, pending.Risk, pending.BypassUi,
            false, true,
            GameAgentObserve.CurrentSeq, pending.DigestBefore, pending.DigestBefore, snapshot,
            ElapsedMs(pending.StartTicks, System.Diagnostics.Stopwatch.GetTimestamp()),
            GameAgentJson.NewArray(), ToStepsJson(pending.StepReceipts), fault);

        receipt.Set("dryRunPlan", "将执行 " + pending.Steps.Count + " 步；未产生任何注入");
        return GameAgentProtocol.BuildResultResponse(pending.Id, receipt);
    }

    // ------------------------------------------------------------------
    // 结果记录与收尾
    // ------------------------------------------------------------------

    /// <summary>解析一步的响应并记进 steps[]。失败返回 false + fault（调用方负责中止）。</summary>
    private static bool RecordStepResult(PendingInvoke pending, string response, out GameAgentFault fault)
    {
        fault = null;

        GameAgentJson step = pending.Steps[pending.Index];
        string kind = ReadString(step, "kind");
        string nodeId = ReadString(step, "node");

        GameAgentJson stepReceipt = GameAgentJson.NewObject();
        stepReceipt.Set("stepIndex", pending.Index);
        stepReceipt.Set("kind", kind ?? string.Empty);
        stepReceipt.Set("nodeId", string.IsNullOrEmpty(nodeId) ? GameAgentJson.Null() : GameAgentJson.From(nodeId));

        if (string.IsNullOrEmpty(response))
        {
            stepReceipt.Set("ok", false);
            stepReceipt.Set("code", "GAME_ERROR");
            stepReceipt.Set("hint", "该步没有返回任何响应");
            pending.StepReceipts.Add(stepReceipt);
            fault = GameAgentFault.Create("GAME_ERROR", "第 " + pending.Index + " 步没有返回响应", null);
            return false;
        }

        GameAgentJson root;
        string parseError;
        if (!GameAgentJson.TryParse(response, out root, out parseError) || root == null)
        {
            stepReceipt.Set("ok", false);
            stepReceipt.Set("code", "GAME_ERROR");
            stepReceipt.Set("hint", "响应无法解析: " + parseError);
            pending.StepReceipts.Add(stepReceipt);
            fault = GameAgentFault.Create("GAME_ERROR", "第 " + pending.Index + " 步响应无法解析: " + parseError, null);
            return false;
        }

        GameAgentJson errorNode = root["error"];
        if (errorNode != null && errorNode.IsObject)
        {
            GameAgentJson data = errorNode["data"];
            string code = data != null && data["code"] != null ? data["code"].AsString("GAME_ERROR") : "GAME_ERROR";
            string message = errorNode["message"] != null ? errorNode["message"].AsString(null) : null;
            string hint = data != null && data["hint"] != null ? data["hint"].AsString(null) : null;

            stepReceipt.Set("ok", false);
            stepReceipt.Set("code", code);
            stepReceipt.Set("hint", string.IsNullOrEmpty(hint) ? GameAgentJson.Null() : GameAgentJson.From(hint));
            pending.StepReceipts.Add(stepReceipt);

            fault = GameAgentFault.Create(code, "第 " + pending.Index + " 步失败: " + (message ?? code), hint);
            if (data != null && data["snapshot"] != null)
            {
                fault.Snapshot = data["snapshot"];
            }
            return false;
        }

        stepReceipt.Set("ok", true);
        stepReceipt.Set("code", GameAgentJson.Null());
        stepReceipt.Set("hint", GameAgentJson.Null());
        pending.StepReceipts.Add(stepReceipt);
        return true;
    }

    private static void Finish(PendingInvoke pending, bool ok, GameAgentFault fault)
    {
        GameAgentJson snapshot = TakeScreenSnapshot(pending.Context);
        string digestAfter = ReadString(snapshot, "digest");

        long atSeq = GameAgentObserve.CurrentSeq;
        if (snapshot != null && snapshot["seq"] != null)
        {
            atSeq = snapshot["seq"].AsLong(atSeq);
        }

        GameAgentJson receipt = BuildReceipt(
            pending.Id, pending.ActionId, pending.Risk, pending.BypassUi,
            ok, false, atSeq, pending.DigestBefore, digestAfter ?? string.Empty, snapshot,
            ElapsedMs(pending.StartTicks, System.Diagnostics.Stopwatch.GetTimestamp()),
            GameAgentEvents.CollectEffects(pending.EventCursor, MaxEffects),
            ToStepsJson(pending.StepReceipts), ok ? null : fault);

        if (pending.Send != null)
        {
            pending.Send(GameAgentProtocol.BuildResultResponse(pending.Id, receipt));
        }
    }

    private static GameAgentJson ToStepsJson(List<GameAgentJson> steps)
    {
        GameAgentJson arr = GameAgentJson.NewArray();
        for (int i = 0; i < steps.Count; i++)
        {
            arr.Add(steps[i]);
        }
        return arr;
    }

    /// <summary>组装 invoke 回执（契约 Receipt，含 steps[] 与 error）。</summary>
    private static GameAgentJson BuildReceipt(
        GameAgentJson id,
        string actionId,
        string risk,
        bool bypassUi,
        bool executed,
        bool dryRun,
        long atSeq,
        string digestBefore,
        string digestAfter,
        GameAgentJson snapshot,
        double elapsedMs,
        GameAgentJson effects,
        GameAgentJson steps,
        GameAgentFault fault)
    {
        GameAgentJson receipt = GameAgentJson.NewObject();
        receipt.Set("ok", fault == null);
        receipt.Set("actionId", actionId);
        receipt.Set("tool", "game_invoke");

        GameAgentJson target = GameAgentJson.NewObject();
        target.Set("node", GameAgentJson.Null());
        target.Set("label", GameAgentJson.Null());
        target.Set("alias", GameAgentJson.Null());
        receipt.Set("target", target);

        receipt.Set("executed", executed);
        receipt.Set("dryRun", dryRun);
        receipt.Set("risk", risk ?? "state_changing");
        receipt.Set("bypassUi", bypassUi);

        receipt.Set("atSeq", atSeq);
        receipt.Set("digestBefore", digestBefore ?? string.Empty);
        receipt.Set("digestAfter", digestAfter ?? string.Empty);
        receipt.Set("effects", effects ?? GameAgentJson.NewArray());
        receipt.Set("state", GameAgentObserve.BuildStateSummary(snapshot));
        receipt.Set("elapsedMs", elapsedMs);

        if (steps != null)
        {
            receipt.Set("steps", steps);
        }

        if (fault != null)
        {
            GameAgentJson error = GameAgentJson.NewObject();
            error.Set("code", fault.Code);
            error.Set("message", fault.Message);
            error.Set("hint", fault.Hint);
            error.Set("retryable", fault.Retryable);
            if (fault.Snapshot != null)
            {
                error.Set("snapshot", fault.Snapshot);
            }
            receipt.Set("error", error);
        }

        return receipt;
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

    private static GameAgentJson TakeScreenSnapshot(IGameAgentContext context)
    {
        GameAgentJson snapshot;
        GameAgentFault fault;
        bool cached;
        return GameAgentObserve.TrySnapshot("screen", null, null, false, context, true, out snapshot, out fault, out cached)
            ? snapshot
            : null;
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
