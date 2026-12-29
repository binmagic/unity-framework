/**
 * [INPUT]: 依赖 UnityEditor(EditorApplication/SessionState/EditorPrefs/EditorSceneManager)、GameAgentPump、
 *          GameAgentSession、GameAgentJson、GameAgentLua、GameAgentProtocol(GameAgentFault)、UnityEngine.Debug
 * [OUTPUT]: 对外提供 M4EventsHarness：batchmode 起桥 → 等 DemoMain 就绪 → 等外部 Node 客户端跑事件/等待验收 →
 *          服务客户端的测试通道（Lua 测试钩子 / 暂停 / 恢复 / 主动打一条 Unity 报错）→ 校验结果 → 写 verdict 并退出
 * [POS]: M4 整体验收的自动化执行器（计划 T4 验收）。菜单 Tools/Game Agent/Spikes/Run M4 Events Harness
 *        或 batchmode -executeMethod M4EventsHarness.RunBatch
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 注意：
 *   - batchmode 入口不要加 -quit；状态放 SessionState，跨域重载（进/出 Play）后仍能续跑。
 *   - 会临时改 EditorPrefs 的 GameAgent.Enabled，结束时无论成败都还原。
 *   - 产物一律落 Logs/game-agent/（Temp 会被 Unity 清空）。
 *   - 客户端与 harness 之间用文件通道：ready / lua 请求-应答 / pause-resume 请求-应答 / unity-error 请求。
 *     这些通道只为验收服务，不进桥协议。
 *   - unity-error 通道直接调 Debug.LogError（消息里不能带 [GameAgent]，否则会被桥当成自己的日志过滤掉）。
 *   - verdict 分两类：messages 是桥的失败，knownIssues 是环境 / 工程侧已知问题（不算失败但必须如实记下来，
 *     否则「全绿」会掩盖「本工程的提示条根本打不开」这种事实）。
 */

using System;
using System.IO;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.SceneManagement;

/// <summary>M4 事件与等待能力的端到端验收执行器。</summary>
public static class M4EventsHarness
{
    private const string LogDirectory = "Logs/game-agent";
    private const string ReadyFileName = "m4-events-ready.json";
    private const string NodeResultFileName = "m4-events-node.json";
    private const string VerdictFileName = "m4-events-verdict.json";
    private const string LuaRequestFileName = "m4-events-lua.json";
    private const string LuaAckFileName = "m4-events-lua.ack.json";
    private const string PauseRequestFileName = "m4-events-pause.request";
    private const string PauseAckFileName = "m4-events-pause.ack";
    private const string ResumeRequestFileName = "m4-events-resume.request";
    private const string ResumeAckFileName = "m4-events-resume.ack";
    private const string UnityErrorRequestFileName = "m4-events-unityerror.request";
    private const string UnityErrorAckFileName = "m4-events-unityerror.ack";

    private const string KeyActive = "GameAgent.M4.Active";
    private const string KeyStep = "GameAgent.M4.Step";
    private const string KeyStepTicks = "GameAgent.M4.StepTicks";
    private const string KeyOriginalEnabled = "GameAgent.M4.OriginalEnabled";
    private const string KeyOriginalVerbose = "GameAgent.M4.OriginalVerbose";
    private const string KeyFailures = "GameAgent.M4.Failures";
    private const string KeyKnownIssues = "GameAgent.M4.KnownIssues";
    private const string KeySceneAttempts = "GameAgent.M4.SceneAttempts";

    private const int StepEnterPlay = 1;
    private const int StepWaitBridge = 2;
    private const int StepWaitDemoMain = 3;
    private const int StepWaitClient = 4;
    private const int StepExitPlay = 5;
    private const int StepWaitExited = 6;
    private const int StepDone = 7;

    private const double BridgeTimeoutSeconds = 240;
    private const double DemoMainTimeoutSeconds = 300;
    private const double ClientTimeoutSeconds = 480;
    private const double ExitPlayTimeoutSeconds = 180;

    private const string DemoMainWindow = "DemoMain";

    /// <summary>游戏启动场景。batchmode 起 Unity 时没有打开任何场景，必须先切到它，Lua 虚拟机才会被拉起。</summary>
    private const string LauncherScenePath = "Assets/launcher.unity";

    /// <summary>上一次就绪探测失败的原因（只在变化时记日志）。</summary>
    private static string lastProbeFault;

    [MenuItem("Tools/Game Agent/Spikes/Run M4 Events Harness")]
    public static void RunMenu()
    {
        if (SessionState.GetBool(KeyActive, false))
        {
            GameAgentLog.Warn("M4 验收已在运行");
            return;
        }

        Directory.CreateDirectory(Path.Combine(GameAgentSession.ProjectRoot, LogDirectory));
        CleanupControlFiles();

        SessionState.SetBool(KeyOriginalVerbose, GameAgentLog.Verbose);
        GameAgentLog.Verbose = true;

        SessionState.SetBool(KeyOriginalEnabled, EditorPrefs.GetBool("GameAgent.Enabled", false));
        SessionState.SetString(KeyFailures, string.Empty);
        SessionState.SetString(KeyKnownIssues, string.Empty);
        SessionState.SetInt(KeySceneAttempts, 0);
        SessionState.SetBool(KeyActive, true);
        SetStep(StepEnterPlay);

        EditorApplication.update -= Tick;
        EditorApplication.update += Tick;

        GameAgentLog.Info("M4 验收开始");
    }

    /// <summary>域重载（进/出 Play）会清掉静态字段与 update 订阅，这里按 SessionState 重新挂上。</summary>
    [InitializeOnLoadMethod]
    private static void OnDomainReload()
    {
        if (!SessionState.GetBool(KeyActive, false))
        {
            return;
        }

        EditorApplication.update -= Tick;
        EditorApplication.update += Tick;
        GameAgentLog.Info("M4 验收：域重载后重新挂载 update（step=" + SessionState.GetInt(KeyStep, 0) + "）");
    }

    /// <summary>batchmode 入口。调用方不要加 -quit。</summary>
    public static void RunBatch()
    {
        RunMenu();
    }

    private static void Tick()
    {
        if (!SessionState.GetBool(KeyActive, false))
        {
            EditorApplication.update -= Tick;
            return;
        }

        int step = SessionState.GetInt(KeyStep, 0);

        switch (step)
        {
            case StepEnterPlay:
                // batchmode 下 Unity 起的是空场景，ApplicationLaunch 不会跑，Lua 虚拟机永远起不来。
                if (!EnsureLauncherScene())
                {
                    break;
                }

                EditorPrefs.SetBool("GameAgent.Enabled", true);
                EditorApplication.EnterPlaymode();
                SetStep(StepWaitBridge);
                break;

            case StepWaitBridge:
                if (GameAgentPump.IsRunning && File.Exists(GameAgentSession.SessionPath))
                {
                    GameAgentLog.Info("桥已就绪，端口 " + GameAgentPump.Port + "，等待 DemoMain");
                    SetStep(StepWaitDemoMain);
                }
                else if (Expired(StepWaitBridge, BridgeTimeoutSeconds))
                {
                    Fail("等待桥就绪超时（Enabled=" + GameAgentPump.Enabled +
                         " playing=" + EditorApplication.isPlaying + "）");
                    SetStep(StepExitPlay);
                }

                break;

            case StepWaitDemoMain:
                if (IsWindowReady(DemoMainWindow))
                {
                    WriteReadyMarker();
                    GameAgentLog.Info("DemoMain 已就绪，等待 Node 客户端跑事件 / 等待验收");
                    SetStep(StepWaitClient);
                }
                else if (Expired(StepWaitDemoMain, DemoMainTimeoutSeconds))
                {
                    Fail("等待 DemoMain 就绪超时");
                    SetStep(StepExitPlay);
                }

                break;

            case StepWaitClient:
                ServiceControlChannel();

                if (File.Exists(NodeResultPath))
                {
                    ReadNodeResult();
                    SetStep(StepExitPlay);
                }
                else if (Expired(StepWaitClient, ClientTimeoutSeconds))
                {
                    Fail("等待 Node 客户端结果超时");
                    SetStep(StepExitPlay);
                }

                break;

            case StepExitPlay:
                if (EditorApplication.isPaused)
                {
                    EditorApplication.isPaused = false;
                }

                if (EditorApplication.isPlaying)
                {
                    EditorApplication.ExitPlaymode();
                }

                SetStep(StepWaitExited);
                break;

            case StepWaitExited:
                if (!EditorApplication.isPlaying)
                {
                    Check(!GameAgentPump.IsRunning, "退出播放态后桥已停");
                    Check(!File.Exists(GameAgentSession.SessionPath), "退出播放态后 session.json 已清理");
                    Finish();
                }
                else if (Expired(StepWaitExited, ExitPlayTimeoutSeconds))
                {
                    Fail("退出播放态超时");
                    Finish();
                }

                break;
        }
    }

    // ------------------------------------------------------------------
    // 客户端控制通道（仅验收用）
    // ------------------------------------------------------------------

    private static void ServiceControlChannel()
    {
        // 1) Lua 测试钩子调用
        string luaRequestPath = Path.Combine(DirectoryPath, LuaRequestFileName);
        if (File.Exists(luaRequestPath))
        {
            string raw;
            try
            {
                raw = File.ReadAllText(luaRequestPath, System.Text.Encoding.UTF8);
                File.Delete(luaRequestPath);
            }
            catch (Exception e)
            {
                GameAgentLog.Warn("读 Lua 请求失败: " + e.Message);
                raw = null;
            }

            if (!string.IsNullOrEmpty(raw))
            {
                HandleLuaRequest(raw);
            }
        }

        // 2) 暂停
        if (File.Exists(Path.Combine(DirectoryPath, PauseRequestFileName)))
        {
            TryDelete(Path.Combine(DirectoryPath, PauseRequestFileName));
            EditorApplication.isPaused = true;
            WriteText(Path.Combine(DirectoryPath, PauseAckFileName), DateTime.UtcNow.ToString("o"));
            GameAgentLog.Info("验收通道：Editor 已暂停");
        }

        // 3) 恢复
        if (File.Exists(Path.Combine(DirectoryPath, ResumeRequestFileName)))
        {
            TryDelete(Path.Combine(DirectoryPath, ResumeRequestFileName));
            EditorApplication.isPaused = false;
            WriteText(Path.Combine(DirectoryPath, ResumeAckFileName), DateTime.UtcNow.ToString("o"));
            GameAgentLog.Info("验收通道：Editor 已恢复");
        }

        // 4) 主动打一条 Unity 报错（验证 Application.logMessageReceived → error 事件）
        string unityErrorPath = Path.Combine(DirectoryPath, UnityErrorRequestFileName);
        if (File.Exists(unityErrorPath))
        {
            string message = null;
            try
            {
                message = File.ReadAllText(unityErrorPath, System.Text.Encoding.UTF8);
                File.Delete(unityErrorPath);
            }
            catch (Exception e)
            {
                GameAgentLog.Warn("读 Unity 报错请求失败: " + e.Message);
            }

            if (string.IsNullOrEmpty(message))
            {
                message = "M4 验收 Unity 报错";
            }

            Debug.LogError(message);
            WriteText(Path.Combine(DirectoryPath, UnityErrorAckFileName), message);
            GameAgentLog.Info("验收通道：已打一条 Unity 报错");
        }
    }

    private static void HandleLuaRequest(string raw)
    {
        GameAgentJson request;
        string error;
        if (!GameAgentJson.TryParse(raw, out request, out error) || request == null || !request.IsObject)
        {
            WriteLuaAck("?", false, null, "Lua 请求不是合法 JSON: " + error);
            return;
        }

        string id = request["id"] != null ? request["id"].AsString("?") : "?";
        string path = request["path"] != null ? request["path"].AsString(null) : null;
        if (string.IsNullOrEmpty(path))
        {
            WriteLuaAck(id, false, null, "缺少 path");
            return;
        }

        object[] args = BuildArgs(request["args"]);
        string json;
        GameAgentFault fault;
        bool ok = GameAgentLua.TryCall(path, args, out json, out fault);

        WriteLuaAck(id, ok, json, fault == null ? null : fault.Code + ": " + fault.Message);
    }

    private static object[] BuildArgs(GameAgentJson args)
    {
        if (args == null || !args.IsArray || args.Count == 0)
        {
            return new object[0];
        }

        object[] result = new object[args.Count];
        for (int i = 0; i < args.Count; i++)
        {
            GameAgentJson value = args[i];
            if (value == null || value.IsNull)
            {
                result[i] = null;
            }
            else if (value.IsString)
            {
                result[i] = value.AsString(null);
            }
            else if (value.IsBoolean)
            {
                result[i] = value.AsBool(false);
            }
            else if (value.IsNumber)
            {
                double d = value.AsDouble(0);
                result[i] = Math.Abs(d - Math.Round(d)) < 1e-9 ? (object)(long)Math.Round(d) : d;
            }
            else
            {
                result[i] = value.ToJson();
            }
        }

        return result;
    }

    private static void WriteLuaAck(string id, bool ok, string json, string error)
    {
        GameAgentJson ack = GameAgentJson.NewObject();
        ack.Set("id", id);
        ack.Set("ok", ok);
        ack.Set("json", string.IsNullOrEmpty(json) ? GameAgentJson.Null() : GameAgentJson.From(json));
        ack.Set("error", string.IsNullOrEmpty(error) ? GameAgentJson.Null() : GameAgentJson.From(error));

        WriteText(Path.Combine(DirectoryPath, LuaAckFileName), ack.ToJson());
    }

    private static void CleanupControlFiles()
    {
        string[] names =
        {
            ReadyFileName, NodeResultFileName, VerdictFileName,
            LuaRequestFileName, LuaAckFileName,
            PauseRequestFileName, PauseAckFileName,
            ResumeRequestFileName, ResumeAckFileName,
            UnityErrorRequestFileName, UnityErrorAckFileName
        };

        for (int i = 0; i < names.Length; i++)
        {
            TryDelete(Path.Combine(DirectoryPath, names[i]));
        }
    }

    private static void TryDelete(string path)
    {
        try
        {
            if (File.Exists(path))
            {
                File.Delete(path);
            }
        }
        catch (Exception)
        {
            // 清理失败不影响验收
        }
    }

    private static void WriteText(string path, string content)
    {
        try
        {
            File.WriteAllText(path, content, new System.Text.UTF8Encoding(false));
        }
        catch (Exception e)
        {
            GameAgentLog.Warn("写文件失败 " + path + ": " + e.Message);
        }
    }

    // ------------------------------------------------------------------
    // Node 结果
    // ------------------------------------------------------------------

    private static void ReadNodeResult()
    {
        string json;
        try
        {
            json = File.ReadAllText(NodeResultPath, System.Text.Encoding.UTF8);
        }
        catch (Exception e)
        {
            Fail("读 Node 结果失败: " + e.Message);
            return;
        }

        GameAgentJson result;
        string error;
        if (!GameAgentJson.TryParse(json, out result, out error) || result == null)
        {
            Fail("Node 结果不是合法 JSON: " + error);
            return;
        }

        Check(Flag(result, "hello"), "hello 往返");
        Check(Flag(result, "eventsShape"), "events 返回 { events, lastSeq, more, evicted }");
        Check(Flag(result, "cursorNoMiss"), "since 游标连续拉取不重不漏");
        Check(Flag(result, "windowOpened"), "开窗产生 window.opened");
        Check(Flag(result, "windowClosed"), "关窗产生 window.closed");
        Check(Flag(result, "typeFilter"), "events 按 type 过滤生效");
        Check(Flag(result, "limit"), "events 按 limit 截断且 lastSeq 不越过已返回事件");
        Check(Flag(result, "toast"), "事件环能承载 toast 事件（显式推送验证）");
        Check(Flag(result, "luaError"), "Lua Logger.LogError 进 error 事件（source=lua）");
        Check(Flag(result, "unityError"), "Unity Debug.LogError 进 error 事件（source=unity）");
        Check(Flag(result, "customEvent"), "PushEvent 的 gameplay.* 自定义事件入环");
        Check(Flag(result, "seqMonotonic"), "事件 seq 单调递增");
        Check(Flag(result, "observeSeqAfterEvents"), "observe 的 seq ≥ 已发生事件的 seq");
        Check(Flag(result, "effectsInReceipt"), "act 回执 effects 含 window.opened");
        Check(Flag(result, "waitMs"), "wait(until=ms) 收敛且 waitedMs 合理");
        Check(Flag(result, "waitStable"), "wait(until=stable) 在干净环境收敛");
        Check(Flag(result, "waitStableReportsStuck"), "wait(until=stable) 超时时回执点名仍在过渡的窗口");
        Check(Flag(result, "waitNodeVisible"), "wait(until=node, state=visible) 收敛");
        Check(Flag(result, "waitNodeGone"), "wait(until=node, state=gone) 收敛");
        Check(Flag(result, "waitEvent"), "wait(until=event) 等到事件");
        Check(Flag(result, "waitTimeout"), "wait 超时回 TIMEOUT 并附快照");
        Check(Flag(result, "waitPaused"), "Editor 暂停时 wait 立即回 GAME_PAUSED（不空等）");
        Check(Flag(result, "waitInvalidArgs"), "wait 参数错回 INVALID_ARGS");
        Check(Flag(result, "eventsWhilePaused"), "暂停时只读 events 仍可用");
        Check(Flag(result, "screenshotStillUnsupported"), "未实现的 screenshot 仍回 UNSUPPORTED");

        GameAgentJson errorNode = result["error"];
        string nodeError = errorNode == null ? null : errorNode.AsString(null);
        if (!string.IsNullOrEmpty(nodeError))
        {
            Fail("Node 侧报错: " + nodeError);
        }

        GameAgentJson issues = result["knownIssues"];
        if (issues != null && issues.IsArray)
        {
            for (int i = 0; i < issues.Count; i++)
            {
                string text = issues[i].AsString(null);
                if (!string.IsNullOrEmpty(text))
                {
                    KnownIssue(text);
                }
            }
        }
    }

    // ------------------------------------------------------------------
    // Lua 就绪探测
    // ------------------------------------------------------------------

    /// <summary>问 Lua 该窗口是否已 Open 且 View 已绑定节点。</summary>
    private static bool IsWindowReady(string windowName)
    {
        string json;
        GameAgentFault fault;
        if (!GameAgentLua.TryCall("GameAgent.Observe",
                new object[] { "window", "{\"window\":\"" + windowName + "\"}" }, out json, out fault))
        {
            LogProbeFaultOnce(fault == null
                ? "TryCall 返回 false（无 fault）"
                : fault.Code + ": " + fault.Message + (string.IsNullOrEmpty(fault.Hint) ? "" : " | " + fault.Hint));
            return false;
        }

        GameAgentJson envelope;
        string error;
        if (!GameAgentJson.TryParse(json, out envelope, out error) || envelope == null)
        {
            LogProbeFaultOnce("provider 返回的不是合法 JSON: " + error);
            return false;
        }

        if (envelope["ok"] == null || !envelope["ok"].AsBool(false))
        {
            LogProbeFaultOnce("provider 回 ok=false: " + json);
            return false;
        }

        GameAgentJson data = envelope["data"];
        if (data == null || !data.IsObject)
        {
            LogProbeFaultOnce("provider 回 ok=true 但 data 不是对象");
            return false;
        }

        return data["_windowReady"] != null && data["_windowReady"].AsBool(false);
    }

    private static void LogProbeFaultOnce(string message)
    {
        if (message == lastProbeFault)
        {
            return;
        }

        lastProbeFault = message;
        GameAgentLog.Warn("就绪探测失败: " + message);
    }

    // ------------------------------------------------------------------
    // 收尾
    // ------------------------------------------------------------------

    private static void Finish()
    {
        SetStep(StepDone);

        string raw = SessionState.GetString(KeyFailures, string.Empty);
        string[] messages = string.IsNullOrEmpty(raw)
            ? new string[0]
            : raw.Split('\n');

        bool pass = messages.Length == 0;

        GameAgentJson verdict = GameAgentJson.NewObject();
        verdict.Set("pass", pass);
        verdict.Set("failures", messages.Length);
        GameAgentJson list = GameAgentJson.NewArray();
        for (int i = 0; i < messages.Length; i++)
        {
            list.Add(messages[i]);
        }

        verdict.Set("messages", list);

        string rawIssues = SessionState.GetString(KeyKnownIssues, string.Empty);
        string[] issueMessages = string.IsNullOrEmpty(rawIssues)
            ? new string[0]
            : rawIssues.Split('\n');
        GameAgentJson issueList = GameAgentJson.NewArray();
        for (int i = 0; i < issueMessages.Length; i++)
        {
            issueList.Add(issueMessages[i]);
        }

        verdict.Set("knownIssues", issueList);
        verdict.Set("finishedAtUtc", DateTime.UtcNow.ToString("o"));

        try
        {
            File.WriteAllText(VerdictPath, verdict.ToJson(), new System.Text.UTF8Encoding(false));
        }
        catch (Exception e)
        {
            GameAgentLog.Error("写 verdict 失败: " + e.Message);
        }

        EditorPrefs.SetBool("GameAgent.Enabled", SessionState.GetBool(KeyOriginalEnabled, false));
        GameAgentLog.Verbose = SessionState.GetBool(KeyOriginalVerbose, false);
        SessionState.SetBool(KeyActive, false);
        EditorApplication.update -= Tick;

        GameAgentLog.Info("M4 验收结束: " + (pass ? "PASS" : "FAIL（" + messages.Length + " 项）"));

        // 交互式运行时绝不退出用户的编辑器；只有 batchmode 才用退出码报告结果。
        if (Application.isBatchMode)
        {
            EditorApplication.Exit(pass ? 0 : 1);
        }
    }

    // ------------------------------------------------------------------
    // 辅助
    // ------------------------------------------------------------------

    private static string DirectoryPath
    {
        get { return Path.Combine(GameAgentSession.ProjectRoot, LogDirectory); }
    }

    private static string NodeResultPath
    {
        get { return Path.Combine(DirectoryPath, NodeResultFileName); }
    }

    private static string VerdictPath
    {
        get { return Path.Combine(DirectoryPath, VerdictFileName); }
    }

    /// <summary>
    /// 保证当前活动场景是 launcher。返回 true 表示可以直接进 Play；
    /// 返回 false 表示本帧只做了切场景（或失败已记账），调用方应下一帧再判断。
    /// </summary>
    private static bool EnsureLauncherScene()
    {
        Scene active = EditorSceneManager.GetActiveScene();
        if (active.path == LauncherScenePath)
        {
            return true;
        }

        if (!File.Exists(Path.Combine(GameAgentSession.ProjectRoot, LauncherScenePath)))
        {
            Fail("找不到启动场景 " + LauncherScenePath);
            SetStep(StepExitPlay);
            return false;
        }

        // 交互式运行时不擅自丢弃未保存改动；batchmode 没有对话框，直接切。
        if (!Application.isBatchMode && active.isDirty &&
            !EditorSceneManager.SaveCurrentModifiedScenesIfUserWantsTo())
        {
            Fail("当前场景有未保存改动，已取消切到 " + LauncherScenePath);
            SetStep(StepExitPlay);
            return false;
        }

        GameAgentLog.Info("切换到启动场景 " + LauncherScenePath + "（原场景 " +
                          (active.path == null || active.path.Length == 0 ? "<未保存>" : active.path) + "）");
        EditorSceneManager.OpenScene(LauncherScenePath, OpenSceneMode.Single);

        int attempts = SessionState.GetInt(KeySceneAttempts, 0) + 1;
        SessionState.SetInt(KeySceneAttempts, attempts);
        if (attempts > 3)
        {
            Fail("切到 " + LauncherScenePath + " 后活动场景仍是 " + active.path);
            SetStep(StepExitPlay);
        }

        return false;
    }

    private static void WriteReadyMarker()
    {
        GameAgentJson marker = GameAgentJson.NewObject();
        marker.Set("port", GameAgentPump.Port);
        marker.Set("sessionId", GameAgentPump.SessionId);
        marker.Set("sessionPath", GameAgentSession.SessionPath);
        marker.Set("readyAtUtc", DateTime.UtcNow.ToString("o"));
        marker.Set("screenWidth", Screen.width);
        marker.Set("screenHeight", Screen.height);

        WriteText(Path.Combine(DirectoryPath, ReadyFileName), marker.ToJson());
    }

    /// <summary>读客户端结果里的布尔项（键缺失时按 false，不能抛）。</summary>
    private static bool Flag(GameAgentJson result, string key)
    {
        GameAgentJson value = result[key];
        return value != null && value.AsBool(false);
    }

    private static void Check(bool condition, string label)
    {
        if (condition)
        {
            GameAgentLog.Info("PASS " + label);
            return;
        }

        Fail(label);
    }

    private static void Fail(string message)
    {
        GameAgentLog.Error("FAIL " + message);

        string raw = SessionState.GetString(KeyFailures, string.Empty);
        SessionState.SetString(KeyFailures, string.IsNullOrEmpty(raw) ? message : raw + "\n" + message);
    }

    /// <summary>环境 / 工程侧已知问题：写进 verdict 但不算失败，否则「全绿」会掩盖事实。</summary>
    private static void KnownIssue(string message)
    {
        GameAgentLog.Warn("KNOWN_ISSUE " + message);

        string raw = SessionState.GetString(KeyKnownIssues, string.Empty);
        SessionState.SetString(KeyKnownIssues, string.IsNullOrEmpty(raw) ? message : raw + "\n" + message);
    }

    private static void SetStep(int step)
    {
        SessionState.SetInt(KeyStep, step);
        SessionState.SetString(KeyStepTicks, DateTime.UtcNow.Ticks.ToString());
    }

    private static bool Expired(int step, double timeoutSeconds)
    {
        string raw = SessionState.GetString(KeyStepTicks, null);
        long ticks;
        if (string.IsNullOrEmpty(raw) || !long.TryParse(raw, out ticks))
        {
            SetStep(step);
            return false;
        }

        return (DateTime.UtcNow - new DateTime(ticks, DateTimeKind.Utc)).TotalSeconds > timeoutSeconds;
    }
}
