/**
 * [INPUT]: 依赖 GameAgentProtocol(ParseRequest/Dispatch/GameAgentFault/IGameAgentContext)、GameAgentRecord(读脚本)、
 *          GameAgentObserve(起点快照)、GameAgentPump(CreateContext)、GameAgentJson、GameAgentLog、UnityEditor(EditorApplication)
 * [OUTPUT]: 对外提供 GameAgentReplay（脚本回放状态机、断言校验、结果报告）
 * [POS]: game-mcp M9 T9.2 的回放器。把录制脚本在 Editor 内重放，**无 Agent 参与**：
 *        不起 socket、不经网关，直接用 GameAgentProtocol.Dispatch 复用桥的全部管线
 *        （策略闸 / 暂停门禁 / 前置管线 / 延迟回执），回放器只发请求、只收响应。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 为什么复用 Dispatch 而不是自己注入：动作的语义（遮挡采样、stopClicking、expectSeq、
 * 风险闸）全在 act 管线里。另写一套注入等于把语义抄一遍，桥修了 bug 回放不会跟着修。
 *
 * 为什么不自己推进延迟回执：act / wait 的回执由 GameAgentPump.Tick 逐帧推进。
 * 回放器再调一次 Tick 会让 Pending 列表被推进两次（回执提前发出、状态错乱）。
 * 所以回放要求桥处于运行态（IsRunning），延迟回执交给泵。
 *
 * 断言（录制时记在每步的 expect 里）：
 *   flow        —— 回放后 flow.state 必须一致
 *   windows     —— 窗口栈必须一致（顺序敏感：自顶向下）
 *   effectTypes —— 该步产生的事件类型序列必须一致
 *   digestAfter —— **只记录不断言**：digest 含控件状态位与值摘要，跨次运行易受动画/时间影响
 *
 * 失败即停：与 invoke 的 macro 一致。返回已完成步数 + 失败步详情，不继续往下跑
 * （在错误的状态上继续重放只会产生一串无意义的连锁失败）。
 */

using System;
using System.Collections.Generic;
using UnityEditor;

/// <summary>回放脚本的执行器。</summary>
public static class GameAgentReplay
{
    /// <summary>单步超时（毫秒）。超过即判失败，不让整个回放挂死。</summary>
    public const int StepTimeoutMs = 30000;

    /// <summary>两步之间的最小间隔帧数：让界面把上一步的结果反映出来。</summary>
    private const int FramesBetweenSteps = 2;

    private static readonly List<GameAgentJson> Steps = new List<GameAgentJson>();

    private static IGameAgentContext context;
    private static int index;
    private static int framesSinceDispatch;
    private static bool inFlight;
    private static bool waitingGap;
    private static string pendingResponse;
    private static long stepStartTicks;
    private static long replayStartTicks;

    private static readonly List<GameAgentJson> StepResults = new List<GameAgentJson>();
    private static string failure;
    private static int failureIndex = -1;
    private static Action<GameAgentJson> onFinished;

    /// <summary>是否正在回放。</summary>
    public static bool IsRunning
    {
        get { return context != null; }
    }

    // ------------------------------------------------------------------
    // 启动
    // ------------------------------------------------------------------

    /// <summary>
    /// 开始回放。onFinished 收到结果报告（成功或失败都有）。
    /// 返回 false 表示没能启动，fault 说明原因。
    /// </summary>
    public static bool Start(string scriptPath, Action<GameAgentJson> finished, out GameAgentFault fault)
    {
        fault = null;

        if (IsRunning)
        {
            fault = GameAgentFault.Create("BRIDGE_BUSY", "已有回放在进行", "等当前回放结束");
            return false;
        }

        GameAgentJson script;
        if (!GameAgentRecord.TryRead(scriptPath, out script, out fault))
        {
            return false;
        }

        if (!GameAgentPump.IsRunning)
        {
            fault = GameAgentFault.Create("BRIDGE_UNREACHABLE",
                "桥未运行，回放需要泵推进 act / wait 的延迟回执",
                "进入 Play 模式并确认 Tools/Game Agent/启用 已打开");
            return false;
        }

        if (EditorApplication.isPaused)
        {
            fault = GameAgentFault.Create("GAME_PAUSED",
                "Editor 处于播放暂停，动作方法不可执行", "取消暂停后重试");
            return false;
        }

        GameAgentJson steps = script["steps"];
        Steps.Clear();
        for (int i = 0; i < steps.Count; i++)
        {
            Steps.Add(steps[i]);
        }

        if (Steps.Count == 0)
        {
            fault = GameAgentFault.Create("INVALID_ARGS", "脚本没有任何步骤", "重新录制");
            return false;
        }

        // 起点校验：在错误的界面上重放动作既会失败又难排查，先拦住。
        // 脚本没记起点（录制时快照取不到）就跳过——少一个断言，不阻断回放。
        string startMismatch = VerifyStartState(script["start"]);
        if (startMismatch != null)
        {
            fault = GameAgentFault.Create("PRECONDITION_FAILED",
                "回放起点与录制起点不一致: " + startMismatch,
                "回放必须从录制时的同一个界面状态开始；重进 Play 或先手动回到起点");
            return false;
        }

        // 上下文直接用泵的：回放与 Agent 请求必须看到同一份 IsPaused / AllowGm / seq，
        // 另写一份实现迟早与泵漂移。
        context = GameAgentPump.CreateContext();

        index = 0;
        framesSinceDispatch = 0;
        inFlight = false;
        waitingGap = false;
        pendingResponse = null;
        StepResults.Clear();
        failure = null;
        failureIndex = -1;
        onFinished = finished;
        replayStartTicks = System.Diagnostics.Stopwatch.GetTimestamp();

        EditorApplication.update -= Tick;
        EditorApplication.update += Tick;

        GameAgentLog.Info("开始回放 " + Steps.Count + " 步: " + scriptPath);
        return true;
    }

    /// <summary>中止回放（不回调）。</summary>
    public static void Abort()
    {
        if (!IsRunning)
        {
            return;
        }

        GameAgentLog.Warn("回放被中止");
        Cleanup();
    }

    // ------------------------------------------------------------------
    // 逐帧推进
    // ------------------------------------------------------------------

    private static void Tick()
    {
        if (context == null)
        {
            EditorApplication.update -= Tick;
            return;
        }

        // 桥停了（退出播放态 / 域重载）就没有泵推进延迟回执，回放不可能再收敛。
        // 不主动收尾的话回放会挂到单步超时，用户只看到「回放卡住」。
        if (!GameAgentPump.IsRunning || !EditorApplication.isPlaying)
        {
            Fail(index, "BRIDGE_UNREACHABLE",
                "回放中途桥停了（退出播放态或域重载），剩余 " + (Steps.Count - index) + " 步未执行",
                "回放全程需要桥在播放态运行；重进 Play 后重新回放");
            return;
        }

        // 1) 等待上一步的回执
        if (inFlight)
        {
            if (pendingResponse != null)
            {
                string response = pendingResponse;
                pendingResponse = null;
                inFlight = false;
                HandleResponse(response);
                return;
            }

            double waitedMs = ElapsedMs(stepStartTicks, System.Diagnostics.Stopwatch.GetTimestamp());
            if (waitedMs >= StepTimeoutMs)
            {
                Fail(index, "TIMEOUT", "第 " + index + " 步等待回执超时（" + StepTimeoutMs + "ms）",
                    "录制时这一步是成功的；回放卡住通常是界面没到同样的状态");
            }

            return;
        }

        // 2) 两步之间留几帧，让界面把上一步的结果反映出来
        if (waitingGap)
        {
            framesSinceDispatch++;
            if (framesSinceDispatch < FramesBetweenSteps)
            {
                return;
            }

            waitingGap = false;
        }

        // 3) 全部完成
        if (index >= Steps.Count)
        {
            Finish();
            return;
        }

        DispatchCurrent();
    }

    private static void DispatchCurrent()
    {
        GameAgentJson step = Steps[index];
        string method = step["method"].AsString(null);
        GameAgentJson paramsNode = step["params"];

        // 拼信封 → 走 ParseRequest，让回放与 Agent 请求走同一条解析路径。
        GameAgentJson envelope = GameAgentJson.NewObject();
        envelope.Set("id", GameAgentJson.From((long)(1000 + index)));
        envelope.Set("method", method);
        envelope.Set("params", paramsNode ?? GameAgentJson.NewObject());

        GameAgentRequest request = GameAgentProtocol.ParseRequest(envelope.ToJson());
        if (request.ParseError != null)
        {
            Fail(index, "INVALID_ARGS", "第 " + index + " 步脚本无法解析: " + request.ParseError,
                "脚本由本工具录制，不要手改结构");
            return;
        }

        string response;
        bool closeConnection;
        GameAgentProtocol.Dispatch(request, context, deferred =>
        {
            pendingResponse = deferred;
        }, out response, out closeConnection);

        // 同步响应：Dispatch 直接给了；延迟回执：等 deferredSend 回调（由泵的 Tick 推进）。
        if (response != null)
        {
            pendingResponse = response;
        }

        inFlight = true;
        stepStartTicks = System.Diagnostics.Stopwatch.GetTimestamp();
    }

    private static void HandleResponse(string responseJson)
    {
        GameAgentJson response;
        string error;
        if (!GameAgentJson.TryParse(responseJson, out response, out error) || response == null || !response.IsObject)
        {
            Fail(index, "GAME_ERROR", "第 " + index + " 步回执不是合法 JSON: " + error, null);
            return;
        }

        GameAgentJson errorNode = response["error"];
        if (errorNode != null && errorNode.IsObject)
        {
            GameAgentJson data = errorNode["data"];
            string code = data != null && data["code"] != null ? data["code"].AsString("GAME_ERROR") : "GAME_ERROR";
            string message = errorNode["message"] != null ? errorNode["message"].AsString("?") : "?";
            string hint = data != null && data["hint"] != null ? data["hint"].AsString(null) : null;
            Fail(index, code, "第 " + index + " 步执行失败: " + message, hint);
            return;
        }

        GameAgentJson result = response["result"];
        if (result == null || !result.IsObject)
        {
            Fail(index, "GAME_ERROR", "第 " + index + " 步回执既无 result 也无 error", null);
            return;
        }

        // 断言
        string assertFailure = VerifyAssertions(Steps[index], result);
        if (assertFailure != null)
        {
            Fail(index, "PRECONDITION_FAILED", "第 " + index + " 步断言不符: " + assertFailure,
                "录制与回放的界面状态不一致；确认回放从同一个起点开始");
            return;
        }

        GameAgentJson stepResult = GameAgentJson.NewObject();
        stepResult.Set("index", index);
        stepResult.Set("method", Steps[index]["method"].AsString(null));
        stepResult.Set("ok", true);
        StepResults.Add(stepResult);

        index++;
        framesSinceDispatch = 0;
        waitingGap = true;
    }

    // ------------------------------------------------------------------
    // 断言
    // ------------------------------------------------------------------

    /// <summary>
    /// 校验当前界面是否等于录制起点。不一致返回差异描述；一致或无法判定返回 null。
    /// </summary>
    private static string VerifyStartState(GameAgentJson start)
    {
        if (start == null || !start.IsObject)
        {
            return null;
        }

        GameAgentJson snapshot;
        GameAgentFault fault;
        bool cached;
        if (!GameAgentObserve.TrySnapshot("screen", null, null, false, GameAgentPump.CreateContext(), true,
                out snapshot, out fault, out cached))
        {
            // 快照取不到就不判：回放本身仍会逐步断言，起点校验只是提前拦一层。
            GameAgentLog.Warn("回放起点快照取不到，跳过起点校验: " +
                (fault == null ? "?" : fault.Code + " " + fault.Message));
            return null;
        }

        GameAgentJson state = GameAgentObserve.BuildStateSummary(snapshot);

        GameAgentJson expectFlow = start["flow"];
        if (expectFlow != null && !expectFlow.IsNull)
        {
            GameAgentJson actualFlow = state["flow"];
            string expected = expectFlow.AsString(null);
            string actual = actualFlow == null || actualFlow.IsNull ? null : actualFlow.AsString(null);
            if (!string.Equals(expected, actual, StringComparison.Ordinal))
            {
                return "flow 期望 " + (expected ?? "null") + "，实际 " + (actual ?? "null");
            }
        }

        GameAgentJson expectWindows = start["windows"];
        if (expectWindows != null && expectWindows.IsArray)
        {
            string diff = CompareStringArrays(expectWindows, state["windows"]);
            if (diff != null)
            {
                return "窗口栈不一致：" + diff;
            }
        }

        return null;
    }

    private static string VerifyAssertions(GameAgentJson step, GameAgentJson result)
    {
        GameAgentJson expect = step["expect"];
        if (expect == null || !expect.IsObject)
        {
            return null;
        }

        // wait 的回执自带 state；act / invoke 的回执也带 state。都没有就跳过状态断言。
        GameAgentJson state = result["state"];

        GameAgentJson expectFlow = expect["flow"];
        if (expectFlow != null && !expectFlow.IsNull && state != null && state.IsObject)
        {
            GameAgentJson actualFlow = state["flow"];
            string expected = expectFlow.AsString(null);
            string actual = actualFlow == null || actualFlow.IsNull ? null : actualFlow.AsString(null);
            if (!string.Equals(expected, actual, StringComparison.Ordinal))
            {
                return "flow 期望 " + (expected ?? "null") + "，实际 " + (actual ?? "null");
            }
        }

        GameAgentJson expectWindows = expect["windows"];
        if (expectWindows != null && expectWindows.IsArray && state != null && state.IsObject)
        {
            GameAgentJson actualWindows = state["windows"];
            string diff = CompareStringArrays(expectWindows, actualWindows);
            if (diff != null)
            {
                return "窗口栈不一致：" + diff;
            }
        }

        GameAgentJson expectEffects = expect["effectTypes"];
        if (expectEffects != null && expectEffects.IsArray)
        {
            GameAgentJson effects = result["effects"];
            GameAgentJson actualTypes = GameAgentJson.NewArray();
            if (effects != null && effects.IsArray)
            {
                for (int i = 0; i < effects.Count; i++)
                {
                    GameAgentJson item = effects[i];
                    if (item == null || !item.IsObject || item["type"] == null)
                    {
                        continue;
                    }

                    actualTypes.Add(GameAgentJson.From(item["type"].AsString("?")));
                }
            }

            string diff = CompareStringArrays(expectEffects, actualTypes);
            if (diff != null)
            {
                return "事件类型序列不一致：" + diff;
            }
        }

        // digestAfter 只记录不断言（见头部注释）。
        return null;
    }

    /// <summary>比两个字符串数组；不一致时返回差异描述，一致返回 null。</summary>
    private static string CompareStringArrays(GameAgentJson expected, GameAgentJson actual)
    {
        int expectedCount = expected == null || !expected.IsArray ? 0 : expected.Count;
        int actualCount = actual == null || !actual.IsArray ? 0 : actual.Count;

        int min = expectedCount < actualCount ? expectedCount : actualCount;
        for (int i = 0; i < min; i++)
        {
            string e = expected[i].AsString("?");
            string a = actual[i].AsString("?");
            if (!string.Equals(e, a, StringComparison.Ordinal))
            {
                return "第 " + i + " 项期望 " + e + "，实际 " + a;
            }
        }

        if (expectedCount != actualCount)
        {
            return "期望 " + expectedCount + " 项，实际 " + actualCount + " 项";
        }

        return null;
    }

    // ------------------------------------------------------------------
    // 收尾
    // ------------------------------------------------------------------

    private static void Fail(int stepIndex, string code, string message, string hint)
    {
        failure = code + ": " + message;
        failureIndex = stepIndex;
        GameAgentLog.Error("回放失败（" + code + "）: " + message + (hint == null ? "" : "；" + hint));
        Finish();
    }

    private static void Finish()
    {
        double elapsedMs = ElapsedMs(replayStartTicks, System.Diagnostics.Stopwatch.GetTimestamp());

        GameAgentJson report = GameAgentJson.NewObject();
        report.Set("ok", failure == null);
        report.Set("steps", Steps.Count);
        report.Set("completed", StepResults.Count);
        report.Set("elapsedMs", elapsedMs);

        if (failure != null)
        {
            report.Set("failedIndex", failureIndex);
            report.Set("failure", failure);
        }

        GameAgentJson results = GameAgentJson.NewArray();
        for (int i = 0; i < StepResults.Count; i++)
        {
            results.Add(StepResults[i]);
        }

        report.Set("stepResults", results);
        report.Set("finishedAtUtc", DateTime.UtcNow.ToString("o"));

        Action<GameAgentJson> callback = onFinished;
        Cleanup();

        GameAgentLog.Info("回放结束: " + (failure == null ? "PASS" : "FAIL") +
            "（完成 " + StepResults.Count + "/" + Steps.Count + " 步）");

        if (callback != null)
        {
            callback(report);
        }
    }

    private static void Cleanup()
    {
        EditorApplication.update -= Tick;
        Steps.Clear();
        StepResults.Clear();
        context = null;
        onFinished = null;
        pendingResponse = null;
        inFlight = false;
        waitingGap = false;
        failure = null;
        failureIndex = -1;
        index = 0;
    }

    private static double ElapsedMs(long fromTimestamp, long toTimestamp)
    {
        if (fromTimestamp == 0)
        {
            return 0;
        }

        return (toTimestamp - fromTimestamp) * 1000.0 / System.Diagnostics.Stopwatch.Frequency;
    }
}
