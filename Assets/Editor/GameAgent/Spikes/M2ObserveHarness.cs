/**
 * [INPUT]: 依赖 UnityEditor(EditorApplication/SessionState/EditorPrefs)、GameAgentPump、GameAgentSession、
 *          GameAgentJson、GameAgentLua、GameAgentObserve、System.Net.Sockets
 * [OUTPUT]: 对外提供 M2ObserveHarness：batchmode 起桥 → 等 DemoMain 就绪 → 等外部 Node 客户端跑 observe 五视图 →
 *          校验 nodeId 稳定 / 控件清单 / 遮挡 / digest / Resolve → 写 verdict 并退出
 * [POS]: M2 整体验收的自动化执行器（计划 T2 验收）。菜单 Tools/Game Agent/Spikes/Run M2 Observe Harness
 *        或 batchmode -executeMethod M2ObserveHarness.RunBatch
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 注意：
 *   - batchmode 入口不要加 -quit；状态放 SessionState，跨域重载（进/出 Play）后仍能续跑。
 *   - 会临时改 EditorPrefs 的 GameAgent.Enabled，结束时无论成败都还原。
 *   - 产物一律落 Logs/game-agent/（Temp 会被 Unity 清空）。
 *   - 窗口开关走 GameAgent.TestOpenWindow / TestCloseWindow（M2 只读，Agent 不能开窗）。
 */

using System;
using System.IO;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.SceneManagement;

/// <summary>M2 观察能力的端到端验收执行器。</summary>
public static class M2ObserveHarness
{
    private const string LogDirectory = "Logs/game-agent";
    private const string ReadyFileName = "m2-observe-ready.json";
    private const string NodeResultFileName = "m2-observe-node.json";
    private const string VerdictFileName = "m2-observe-verdict.json";

    private const string KeyActive = "GameAgent.M2.Active";
    private const string KeyStep = "GameAgent.M2.Step";
    private const string KeyStepTicks = "GameAgent.M2.StepTicks";
    private const string KeyOriginalEnabled = "GameAgent.M2.OriginalEnabled";
    private const string KeyFailures = "GameAgent.M2.Failures";
    private const string KeySceneAttempts = "GameAgent.M2.SceneAttempts";

    /// <summary>上一次就绪探测失败的原因（只在变化时记日志）。</summary>
    private static string lastProbeFault;

    private const int StepEnterPlay = 1;
    private const int StepWaitBridge = 2;
    private const int StepWaitDemoMain = 3;
    private const int StepWaitNode = 4;
    private const int StepReopenWindow = 5;
    private const int StepWaitReopened = 6;
    private const int StepWaitReopenedReady = 7;
    private const int StepWaitNode2 = 8;
    private const int StepExitPlay = 9;
    private const int StepWaitExited = 10;
    private const int StepDone = 11;

    private const double EnterPlayTimeoutSeconds = 180;
    private const double BridgeTimeoutSeconds = 240;
    private const double DemoMainTimeoutSeconds = 300;
    private const double NodeTimeoutSeconds = 240;
    private const double ReopenTimeoutSeconds = 60;
    private const double ExitPlayTimeoutSeconds = 180;

    private const string DemoMainWindow = "DemoMain";

    /// <summary>游戏启动场景。batchmode 起 Unity 时没有打开任何场景，必须先切到它，Lua 虚拟机才会被拉起。</summary>
    private const string LauncherScenePath = "Assets/launcher.unity";

    [MenuItem("Tools/Game Agent/Spikes/Run M2 Observe Harness")]
    public static void RunMenu()
    {
        if (SessionState.GetBool(KeyActive, false))
        {
            GameAgentLog.Warn("M2 验收已在运行");
            return;
        }

        Directory.CreateDirectory(Path.Combine(GameAgentSession.ProjectRoot, LogDirectory));
        CleanupArtifacts();

        SessionState.SetBool(KeyOriginalEnabled, EditorPrefs.GetBool("GameAgent.Enabled", false));
        SessionState.SetString(KeyFailures, string.Empty);
        SessionState.SetInt(KeySceneAttempts, 0);
        SessionState.SetBool(KeyActive, true);
        SetStep(StepEnterPlay);

        EditorApplication.update -= Tick;
        EditorApplication.update += Tick;

        GameAgentLog.Info("M2 验收开始");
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
        GameAgentLog.Info("M2 验收：域重载后重新挂载 update（step=" + SessionState.GetInt(KeyStep, 0) + "）");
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
                // 先切到 launcher 场景（只切场景，本帧不进 Play），下一帧再进。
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
                    GameAgentLog.Info("DemoMain 已就绪，等待 Node 客户端（第一轮）");
                    SetStep(StepWaitNode);
                }
                else if (Expired(StepWaitDemoMain, DemoMainTimeoutSeconds))
                {
                    Fail("等待 DemoMain 就绪超时");
                    SetStep(StepExitPlay);
                }

                break;

            case StepWaitNode:
                if (File.Exists(NodeResultPath))
                {
                    ReadNodeResult(false);
                    SetStep(StepReopenWindow);
                }
                else if (Expired(StepWaitNode, NodeTimeoutSeconds))
                {
                    Fail("等待 Node 客户端第一轮结果超时");
                    SetStep(StepExitPlay);
                }

                break;

            case StepReopenWindow:
                // 关掉再重开 DemoMain，验证 nodeId 稳定性（计划 T2.4）
                CallLua("GameAgent.TestCloseWindow", DemoMainWindow);
                SetStep(StepWaitReopened);
                break;

            case StepWaitReopened:
                // 等窗口真的销毁掉再重开
                if (!IsWindowReady(DemoMainWindow))
                {
                    CallLua("GameAgent.TestOpenWindow", DemoMainWindow);
                    SetStep(StepWaitReopenedReady);
                }
                else if (Expired(StepWaitReopened, ReopenTimeoutSeconds))
                {
                    Fail("等待 DemoMain 关闭超时");
                    SetStep(StepExitPlay);
                }

                break;

            case StepWaitReopenedReady:
                if (IsWindowReady(DemoMainWindow))
                {
                    WriteReadyMarker2();
                    GameAgentLog.Info("DemoMain 已重开，等待 Node 客户端（第二轮）");
                    SetStep(StepWaitNode2);
                }
                else if (Expired(StepWaitReopenedReady, ReopenTimeoutSeconds))
                {
                    Fail("等待 DemoMain 重开超时");
                    SetStep(StepExitPlay);
                }

                break;

            case StepWaitNode2:
                if (File.Exists(NodeResultPath + ".2"))
                {
                    ReadNodeResult(true);
                    SetStep(StepExitPlay);
                }
                else if (Expired(StepWaitNode2, NodeTimeoutSeconds))
                {
                    Fail("等待 Node 客户端第二轮结果超时");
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
    // Node 结果
    // ------------------------------------------------------------------

    private static void ReadNodeResult(bool secondRound)
    {
        string path = secondRound ? NodeResultPath + ".2" : NodeResultPath;

        string json;
        try
        {
            json = File.ReadAllText(path, System.Text.Encoding.UTF8);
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

        string prefix = secondRound ? "[第二轮] " : "[第一轮] ";

        // 第一轮：全量能力校验
        if (!secondRound)
        {
            Check(result["hello"].AsBool(false), prefix + "hello 往返");
            Check(result["screen"].AsBool(false), prefix + "observe(screen) 成功");
            Check(result["screenWindows"].AsBool(false), prefix + "screen 含 DemoMain 窗口");
            Check(result["screenControls"].AsBool(false), prefix + "screen 含可操作控件");
            Check(result["controlIds"].AsBool(false), prefix + "控件 id 均为 <窗口名>#<路径> 形");
            Check(result["controlRects"].AsBool(false), prefix + "控件 rect 均为 4 元归一化数组");
            Check(result["controlKinds"].AsBool(false), prefix + "控件 kind 均在契约枚举内");
            Check(result["windowView"].AsBool(false), prefix + "observe(window=DemoMain) 成功");
            Check(result["windowLabels"].AsBool(false), prefix + "window 视图含 label");
            Check(result["nodeView"].AsBool(false), prefix + "observe(node=<id>) 成功");
            Check(result["nodeChain"].AsBool(false), prefix + "node 视图含父子链");
            Check(result["treeView"].AsBool(false), prefix + "observe(tree=DemoMain) 成功");
            Check(result["diffView"].AsBool(false), prefix + "observe(diff) 成功");
            Check(result["digestStable"].AsBool(false), prefix + "状态不变则 digest 不变");
            Check(result["throttleCached"].AsBool(false), prefix + "100ms 内重复请求回 cached");
            Check(result["resolve"].AsBool(false), prefix + "Resolve(nodeId) 成功");
            Check(result["resolveNotFound"].AsBool(false), prefix + "Resolve 失效 nodeId 回 NODE_NOT_FOUND");
            Check(result["unknownView"].AsBool(false), prefix + "未知 view 回 INVALID_ARGS");
            Check(result["missingWindow"].AsBool(false), prefix + "不存在的窗口回 NODE_NOT_FOUND");
            Check(result["unimplemented"].AsBool(false), prefix + "未实现 method 仍回 UNSUPPORTED");
            Check(result["supplemental"].AsBool(false), prefix + "补扫统计已回传");
        }
        else
        {
            // 第二轮：重开窗口后 nodeId 稳定性
            Check(result["screen"].AsBool(false), prefix + "observe(screen) 成功");
            Check(result["nodeIdsStable"].AsBool(false), prefix + "重开窗口后 nodeId 不变");
        }

        string nodeError = result["error"].AsString(null);
        if (!string.IsNullOrEmpty(nodeError))
        {
            Fail(prefix + "Node 侧报错: " + nodeError);
        }
    }

    // ------------------------------------------------------------------
    // Lua 调用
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
            GameAgentJson err = envelope["data"];
            LogProbeFaultOnce("provider 回 ok=false: " + (err == null ? json : err.ToJson()));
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

    /// <summary>就绪探测的失败原因只在变化时记一次，避免每帧刷日志。</summary>
    private static void LogProbeFaultOnce(string message)
    {
        if (message == lastProbeFault)
        {
            return;
        }

        lastProbeFault = message;
        GameAgentLog.Warn("就绪探测失败: " + message);
    }

    private static void CallLua(string path, string windowName)
    {
        string json;
        GameAgentFault fault;
        if (!GameAgentLua.TryCall(path, new object[] { windowName }, out json, out fault))
        {
            Fail("调用 " + path + " 失败: " + (fault == null ? "?" : fault.Message));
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
        SessionState.SetBool(KeyActive, false);
        EditorApplication.update -= Tick;

        GameAgentLog.Info("M2 验收结束: " + (pass ? "PASS" : "FAIL（" + messages.Length + " 项）"));
        EditorApplication.Exit(pass ? 0 : 1);
    }

    // ------------------------------------------------------------------
    // 辅助
    // ------------------------------------------------------------------

    private static string DirectoryPath
    {
        get { return Path.Combine(GameAgentSession.ProjectRoot, LogDirectory); }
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
                          (string.IsNullOrEmpty(active.path) ? "<未保存>" : active.path) + "）");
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

    /// <summary>
    /// 开跑前清掉上一轮的产物。
    /// 不清的话 Tick 一看到 NodeResultPath 存在就直接读——上一轮留下的旧结果会被当成本轮结果，
    /// 跑出「什么都没测却 PASS」的假绿（实测踩过：清理前 M2 直接报了 pass=true）。
    /// </summary>
    private static void CleanupArtifacts()
    {
        string[] names =
        {
            ReadyFileName, NodeResultFileName, NodeResultFileName + ".2", VerdictFileName
        };

        for (int i = 0; i < names.Length; i++)
        {
            try
            {
                File.Delete(Path.Combine(DirectoryPath, names[i]));
            }
            catch (Exception)
            {
                // 删不掉就让它留着；宁可结果存疑也不能让执行器崩在半路
            }
        }
    }

    private static void WriteReadyMarker()
    {
        WriteMarker(ReadyPath, 1);
    }

    private static void WriteReadyMarker2()
    {
        WriteMarker(ReadyPath, 2);
    }

    private static void WriteMarker(string path, int round)
    {
        GameAgentJson marker = GameAgentJson.NewObject();
        marker.Set("round", round);
        marker.Set("port", GameAgentPump.Port);
        marker.Set("sessionId", GameAgentPump.SessionId);
        marker.Set("sessionPath", GameAgentSession.SessionPath);
        marker.Set("readyAtUtc", DateTime.UtcNow.ToString("o"));

        File.WriteAllText(path, marker.ToJson(), new System.Text.UTF8Encoding(false));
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
