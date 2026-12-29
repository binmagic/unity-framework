/**
 * [INPUT]: 依赖 UnityEditor(EditorApplication/EditorPrefs/SessionState/EditorSceneManager)、
 *          GameAgentPump、GameAgentSession、GameAgentJson、GameAgentLua、GameAgentRecord、GameAgentReplay、System.IO
 * [OUTPUT]: 对外提供 M9ReplayHarness.RunBatch；batchmode 起桥 → 录制 Node 客户端走过的真实动作序列 →
 *          落盘脚本 → 退出 Play 清场 → 再进 Play → **断开客户端**后纯 Editor 侧回放 → 校验 → 写 verdict 并退出
 * [POS]: T9.2 录制回放的端到端验收执行器。菜单 Tools/Game Agent/Spikes/Run M9 Replay Harness
 *        或 batchmode -executeMethod M9ReplayHarness.RunBatch
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 与 T9.1 harness 的区别（这一项才是 T9.2 的验收核心）：
 *   T9.1 只需要「桥在跑 + 客户端能用」；T9.2 的验收标准是「**无 Agent 参与下可重放**」，
 *   所以必须验到「退出 Play 再进 Play、客户端已断开、回放完全由 Editor 侧驱动」这一条。
 *   只在同一个播放态里录完立刻回放，验不出脚本是否真的自包含。
 *
 * 两段播放态：
 *   第一段（录制）：起桥 → 开录 → Node 客户端经 MCP 网关走真实动作 → 停录落盘
 *   第二段（回放）：重进 Play 回到干净起点 → 确认无活动连接 → GameAgentReplay.Start → 校验报告
 *
 * 注意：
 *   - batchmode 入口不要加 -quit；状态放 SessionState，跨域重载（进/出 Play）后仍能续跑。
 *   - 会临时改 EditorPrefs 的 GameAgent.Enabled，结束时无论成败都还原。
 *   - 产物一律落 Logs/game-agent/（Temp 会被 Unity 清空）；脚本落 Tools/game-mcp/replays/。
 *   - 客户端与 harness 之间只用 ready / node 结果两个文件通道。
 */

using System;
using System.IO;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.SceneManagement;

public static class M9ReplayHarness
{
    private const string LogDirectory = "Logs/game-agent";
    private const string ReadyFileName = "m9-replay-ready.json";
    private const string NodeResultFileName = "m9-replay-node.json";
    private const string VerdictFileName = "m9-replay-verdict.json";
    private const string ScriptFileName = "m9-replay-acceptance.json";

    private const string KeyActive = "GameAgent.M9Replay.Active";
    private const string KeyStep = "GameAgent.M9Replay.Step";
    private const string KeyStepTicks = "GameAgent.M9Replay.StepTicks";
    private const string KeyOriginalEnabled = "GameAgent.M9Replay.OriginalEnabled";
    private const string KeyOriginalVerbose = "GameAgent.M9Replay.OriginalVerbose";
    private const string KeyFailures = "GameAgent.M9Replay.Failures";
    private const string KeyScriptPath = "GameAgent.M9Replay.ScriptPath";

    private const int StepEnterPlay = 1;
    private const int StepWaitBridge = 2;
    private const int StepWaitDemoMain = 3;
    private const int StepWaitClient = 4;
    private const int StepExitPlay = 5;
    private const int StepWaitExited = 6;
    private const int StepReenterPlay = 7;
    private const int StepWaitBridgeAgain = 8;
    private const int StepWaitDemoMainAgain = 9;
    private const int StepReplay = 10;
    private const int StepWaitReplay = 11;
    private const int StepExitPlayAgain = 12;
    private const int StepWaitExitedAgain = 13;
    private const int StepDone = 14;

    private const double BridgeTimeoutSeconds = 240;
    private const double DemoMainTimeoutSeconds = 300;
    private const double ClientTimeoutSeconds = 600;
    private const double ExitPlayTimeoutSeconds = 180;
    private const double ReplayTimeoutSeconds = 300;

    private const string DemoMainWindow = "DemoMain";
    private const string LauncherScenePath = "Assets/launcher.unity";

    private static string lastProbeFault;
    private static bool replayDone;
    private static GameAgentJson replayReport;

    [MenuItem("Tools/Game Agent/Spikes/Run M9 Replay Harness")]
    public static void RunMenu()
    {
        if (SessionState.GetBool(KeyActive, false))
        {
            GameAgentLog.Warn("M9 录制回放验收已在运行");
            return;
        }

        Directory.CreateDirectory(Path.Combine(GameAgentSession.ProjectRoot, LogDirectory));
        CleanupArtifacts();

        SessionState.SetBool(KeyOriginalVerbose, GameAgentLog.Verbose);
        GameAgentLog.Verbose = true;

        SessionState.SetBool(KeyOriginalEnabled, EditorPrefs.GetBool("GameAgent.Enabled", false));
        SessionState.SetString(KeyFailures, string.Empty);
        SessionState.SetString(KeyScriptPath, string.Empty);
        SessionState.SetBool(KeyActive, true);
        SetStep(StepEnterPlay);

        EditorApplication.update -= Tick;
        EditorApplication.update += Tick;

        GameAgentLog.Info("M9 录制回放验收开始");
    }

    /// <summary>batchmode 入口。调用方不要加 -quit。</summary>
    public static void RunBatch()
    {
        RunMenu();
    }

    [InitializeOnLoadMethod]
    private static void OnDomainReload()
    {
        if (!SessionState.GetBool(KeyActive, false))
        {
            return;
        }

        EditorApplication.update -= Tick;
        EditorApplication.update += Tick;
        GameAgentLog.Info("M9 录制回放验收：域重载后重新挂载 update（step=" + SessionState.GetInt(KeyStep, 0) + "）");
    }

    private static void Tick()
    {
        if (!SessionState.GetBool(KeyActive, false))
        {
            EditorApplication.update -= Tick;
            return;
        }

        switch (SessionState.GetInt(KeyStep, 0))
        {
            // ---------------- 第一段：录制 ----------------
            case StepEnterPlay:
                if (!EnsureLauncherScene(StepExitPlay))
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
                    GameAgentLog.Info("桥已就绪（端口 " + GameAgentPump.Port + "），等待 " + DemoMainWindow);
                    SetStep(StepWaitDemoMain);
                }
                else if (Expired(BridgeTimeoutSeconds))
                {
                    Fail("等待桥就绪超时");
                    SetStep(StepExitPlay);
                }

                break;

            case StepWaitDemoMain:
                if (IsWindowReady(DemoMainWindow))
                {
                    // 录制起点必须在 DemoMain 就绪之后取，否则起点状态是「还没进主界面」。
                    GameAgentRecord.Start();
                    WriteReadyMarker();
                    GameAgentLog.Info(DemoMainWindow + " 已就绪，录制已开启，等待 Node 客户端");
                    SetStep(StepWaitClient);
                }
                else if (Expired(DemoMainTimeoutSeconds))
                {
                    Fail("等待 " + DemoMainWindow + " 就绪超时");
                    SetStep(StepExitPlay);
                }

                break;

            case StepWaitClient:
                if (File.Exists(NodeResultPath))
                {
                    ReadNodeResult();
                    StopRecording();
                    SetStep(StepExitPlay);
                }
                else if (Expired(ClientTimeoutSeconds))
                {
                    Fail("等待 Node 客户端结果超时");
                    GameAgentRecord.Discard();
                    SetStep(StepExitPlay);
                }

                break;

            case StepExitPlay:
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
                    Check(!GameAgentRecord.IsRecording, "退出播放态后录制开关已关");
                    SetStep(StepReenterPlay);
                }
                else if (Expired(ExitPlayTimeoutSeconds))
                {
                    Fail("退出播放态超时");
                    Finish();
                }

                break;

            // ---------------- 第二段：回放 ----------------
            case StepReenterPlay:
                if (!EnsureLauncherScene(StepExitPlayAgain))
                {
                    break;
                }

                EditorPrefs.SetBool("GameAgent.Enabled", true);
                replayDone = false;
                replayReport = null;
                EditorApplication.EnterPlaymode();
                SetStep(StepWaitBridgeAgain);
                break;

            case StepWaitBridgeAgain:
                if (GameAgentPump.IsRunning && File.Exists(GameAgentSession.SessionPath))
                {
                    GameAgentLog.Info("第二段桥已就绪，等待 " + DemoMainWindow);
                    SetStep(StepWaitDemoMainAgain);
                }
                else if (Expired(BridgeTimeoutSeconds))
                {
                    Fail("第二段等待桥就绪超时");
                    SetStep(StepExitPlayAgain);
                }

                break;

            case StepWaitDemoMainAgain:
                if (IsWindowReady(DemoMainWindow))
                {
                    // 「无 Agent 参与」的关键证据：回放时桥上没有任何客户端连接。
                    Check(!GameAgentPump.HasConnection, "回放开始前桥上没有活动连接（无 Agent 参与）");
                    SetStep(StepReplay);
                }
                else if (Expired(DemoMainTimeoutSeconds))
                {
                    Fail("第二段等待 " + DemoMainWindow + " 就绪超时");
                    SetStep(StepExitPlayAgain);
                }

                break;

            case StepReplay:
                string scriptPath = SessionState.GetString(KeyScriptPath, string.Empty);
                if (string.IsNullOrEmpty(scriptPath) || !File.Exists(scriptPath))
                {
                    Fail("回放脚本不存在: " + (string.IsNullOrEmpty(scriptPath) ? "<未落盘>" : scriptPath));
                    SetStep(StepExitPlayAgain);
                    break;
                }

                GameAgentFault fault;
                bool started = GameAgentReplay.Start(scriptPath, report =>
                {
                    replayReport = report;
                    replayDone = true;
                }, out fault);

                if (!started)
                {
                    Fail("回放未能启动: " + (fault == null ? "未知原因" : fault.Code + " " + fault.Message));
                    SetStep(StepExitPlayAgain);
                    break;
                }

                GameAgentLog.Info("回放已启动（无客户端连接），等待完成");
                SetStep(StepWaitReplay);
                break;

            case StepWaitReplay:
                if (replayDone)
                {
                    ReadReplayReport();
                    SetStep(StepExitPlayAgain);
                }
                else if (Expired(ReplayTimeoutSeconds))
                {
                    Fail("回放超时");
                    GameAgentReplay.Abort();
                    SetStep(StepExitPlayAgain);
                }

                break;

            case StepExitPlayAgain:
                if (EditorApplication.isPlaying)
                {
                    EditorApplication.ExitPlaymode();
                }

                SetStep(StepWaitExitedAgain);
                break;

            case StepWaitExitedAgain:
                if (!EditorApplication.isPlaying)
                {
                    Check(!GameAgentPump.IsRunning, "第二段退出播放态后桥已停");
                    Finish();
                }
                else if (Expired(ExitPlayTimeoutSeconds))
                {
                    Fail("第二段退出播放态超时");
                    Finish();
                }

                break;
        }
    }

    // ------------------------------------------------------------------
    // 录制 / 回放结果
    // ------------------------------------------------------------------

    private static void StopRecording()
    {
        string path = GameAgentRecord.Stop(ScriptFileName);
        if (string.IsNullOrEmpty(path))
        {
            Fail("录制期间没有录到任何动作");
            return;
        }

        SessionState.SetString(KeyScriptPath, path);
        GameAgentLog.Info("脚本已落盘: " + path);

        // 脚本结构自检：回放要靠这些字段，缺一个就是录制器的 bug。
        GameAgentJson script;
        GameAgentFault fault;
        if (!GameAgentRecord.TryRead(path, out script, out fault))
        {
            Fail("脚本读不回来: " + (fault == null ? "?" : fault.Code + " " + fault.Message));
            return;
        }

        GameAgentJson steps = script["steps"];
        Check(steps != null && steps.IsArray && steps.Count > 0, "脚本含至少一步");
        Check(script["schema"].AsString(null) == GameAgentRecord.ScriptSchema, "脚本 schema 正确");
        Check(script["start"] != null && script["start"].IsObject, "脚本记录了起点状态");

        // requestId / expectSeq 必须已被剥掉，否则回放会命中幂等缓存假成功 / 必然 NODE_STALE。
        int actSteps = 0;
        for (int i = 0; i < steps.Count; i++)
        {
            GameAgentJson step = steps[i];
            GameAgentJson stepParams = step["params"];
            if (stepParams != null && stepParams.IsObject)
            {
                Check(stepParams["requestId"] == null, "第 " + i + " 步已剥掉 requestId");
                Check(stepParams["expectSeq"] == null, "第 " + i + " 步已剥掉 expectSeq");

                // 客户端故意发过一条 dryRun：它没有真正执行，录进脚本回放时会真的执行。
                bool isDryRun = stepParams["dryRun"] != null && stepParams["dryRun"].AsBool(false);
                Check(!isDryRun, "第 " + i + " 步不是 dryRun");
            }

            string method = step["method"].AsString(null);
            Check(method == "act" || method == "invoke" || method == "wait",
                "第 " + i + " 步的 method 可回放（" + method + "）");
            Check(step["expect"] != null && step["expect"].IsObject, "第 " + i + " 步带断言材料");

            if (method == "act")
            {
                actSteps++;
            }
        }

        // 客户端发过 observe / query / events：只读探测不该进脚本。
        // 上面的 method 白名单已经拦住了，这里再确认录到的确实是真实动作。
        Check(actSteps >= 2, "脚本含至少两个真实动作（实际 " + actSteps + "）");
    }

    private static void ReadReplayReport()
    {
        if (replayReport == null)
        {
            Fail("回放没有产出报告");
            return;
        }

        Check(replayReport["ok"].AsBool(false), "回放成功");
        Check(replayReport["failedIndex"] == null, "回放没有失败步");

        long steps = replayReport["steps"].AsLong(0);
        long completed = replayReport["completed"].AsLong(0);
        Check(steps > 0, "脚本步数为正（" + steps + "）");
        Check(completed == steps, "全部步骤完成（" + completed + "/" + steps + "）");

        if (!replayReport["ok"].AsBool(false))
        {
            Fail("回放失败: " + replayReport["failure"].AsString("?"));
        }
    }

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

        Check(result["clickNextOk"].AsBool(false), "客户端点击 NextBtn 成功");
        Check(result["secondOpened"].AsBool(false), "DemoSecond 已打开");
        Check(result["clickBackOk"].AsBool(false), "客户端点击 BackBtn 成功");
        Check(result["backToMain"].AsBool(false), "已回到 DemoMain");

        string nodeError = result["error"].AsString(null);
        if (!string.IsNullOrEmpty(nodeError))
        {
            Fail("Node 侧报错: " + nodeError);
        }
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
        verdict.Set("scriptPath", SessionState.GetString(KeyScriptPath, string.Empty));
        if (replayReport != null)
        {
            verdict.Set("replay", replayReport);
        }

        verdict.Set("finishedAtUtc", DateTime.UtcNow.ToString("o"));

        try
        {
            File.WriteAllText(VerdictPath, verdict.ToJson(), new System.Text.UTF8Encoding(false));
        }
        catch (Exception e)
        {
            GameAgentLog.Error("写 verdict 失败: " + e.Message);
        }

        // 录制开关必须还原，否则下次进 Play 会意外开始录。
        EditorPrefs.SetBool("GameAgent.Recording", false);
        EditorPrefs.SetBool("GameAgent.Enabled", SessionState.GetBool(KeyOriginalEnabled, false));
        GameAgentLog.Verbose = SessionState.GetBool(KeyOriginalVerbose, false);
        SessionState.SetBool(KeyActive, false);
        EditorApplication.update -= Tick;

        GameAgentLog.Info("M9 录制回放验收结束: " + (pass ? "PASS" : "FAIL（" + messages.Length + " 项）"));
        EditorApplication.Exit(pass ? 0 : 1);
    }

    // ------------------------------------------------------------------
    // 辅助
    // ------------------------------------------------------------------

    private static void WriteReadyMarker()
    {
        GameAgentJson marker = GameAgentJson.NewObject();
        marker.Set("ready", true);
        marker.Set("port", GameAgentPump.Port);
        marker.Set("window", DemoMainWindow);
        marker.Set("recording", GameAgentRecord.IsRecording);
        marker.Set("atUtc", DateTime.UtcNow.ToString("o"));

        try
        {
            File.WriteAllText(ReadyPath, marker.ToJson(), new System.Text.UTF8Encoding(false));
        }
        catch (Exception e)
        {
            Fail("写 ready 标记失败: " + e.Message);
        }
    }

    private static string DirectoryPath
    {
        get { return Path.Combine(GameAgentSession.ProjectRoot, LogDirectory); }
    }

    private static string ReadyPath
    {
        get { return Path.Combine(DirectoryPath, ReadyFileName); }
    }

    private static string NodeResultPath
    {
        get { return Path.Combine(DirectoryPath, NodeResultFileName); }
    }

    private static string VerdictPath
    {
        get { return Path.Combine(DirectoryPath, VerdictFileName); }
    }

    private static void CleanupArtifacts()
    {
        string[] paths = { ReadyPath, NodeResultPath, VerdictPath };
        for (int i = 0; i < paths.Length; i++)
        {
            try
            {
                if (File.Exists(paths[i]))
                {
                    File.Delete(paths[i]);
                }
            }
            catch (IOException)
            {
            }
        }

        // 上一轮留下的脚本也要清，否则「脚本读不回来」会读到旧文件。
        string oldScript = Path.Combine(GameAgentRecord.ScriptDirectory ?? string.Empty, ScriptFileName);
        try
        {
            if (!string.IsNullOrEmpty(GameAgentRecord.ScriptDirectory) && File.Exists(oldScript))
            {
                File.Delete(oldScript);
            }
        }
        catch (IOException)
        {
        }
    }

    private static void Check(bool condition, string what)
    {
        if (!condition)
        {
            Fail(what);
        }
    }

    private static void Fail(string message)
    {
        string raw = SessionState.GetString(KeyFailures, string.Empty);
        SessionState.SetString(KeyFailures, string.IsNullOrEmpty(raw) ? message : raw + "\n" + message);
        GameAgentLog.Error("M9 录制回放验收失败: " + message);
    }

    private static void SetStep(int step)
    {
        SessionState.SetInt(KeyStep, step);
        SessionState.SetString(KeyStepTicks, TicksNow().ToString());
    }

    private static bool Expired(double timeoutSec)
    {
        string raw = SessionState.GetString(KeyStepTicks, "0");
        long start;
        if (!long.TryParse(raw, out start) || start == 0)
        {
            return false;
        }

        double elapsed = (TicksNow() - start) * 1000.0 / System.Diagnostics.Stopwatch.Frequency;
        return elapsed >= timeoutSec * 1000.0;
    }

    private static long TicksNow()
    {
        return System.Diagnostics.Stopwatch.GetTimestamp();
    }

    private static bool IsWindowReady(string windowName)
    {
        string json;
        GameAgentFault fault;
        if (!GameAgentLua.TryCall("GameAgent.Observe",
                new object[] { "window", "{\"window\":\"" + windowName + "\"}" }, out json, out fault))
        {
            LogProbeFaultOnce(fault == null
                ? "TryCall 返回 false（无 fault）"
                : fault.Code + ": " + fault.Message);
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
        if (lastProbeFault == message)
        {
            return;
        }

        lastProbeFault = message;
        GameAgentLog.Warn("就绪探测失败: " + message);
    }

    /// <summary>
    /// 确保停在启动场景。失败时跳到 onFailure 指定的收尾步——两段播放态的收尾步不同，
    /// 固定跳第一段的会让第二段卡在已退出的播放态里。
    /// </summary>
    private static bool EnsureLauncherScene(int onFailure)
    {
        Scene active = EditorSceneManager.GetActiveScene();
        if (active.path == LauncherScenePath)
        {
            return true;
        }

        if (!File.Exists(Path.Combine(GameAgentSession.ProjectRoot, LauncherScenePath)))
        {
            Fail("找不到启动场景 " + LauncherScenePath);
            SetStep(onFailure);
            return false;
        }

        if (!Application.isBatchMode && active.isDirty &&
            !EditorSceneManager.SaveCurrentModifiedScenesIfUserWantsTo())
        {
            Fail("当前场景有未保存改动，已取消切到 " + LauncherScenePath);
            SetStep(onFailure);
            return false;
        }

        GameAgentLog.Info("切换到启动场景 " + LauncherScenePath);
        EditorSceneManager.OpenScene(LauncherScenePath, OpenSceneMode.Single);
        return false;
    }
}
