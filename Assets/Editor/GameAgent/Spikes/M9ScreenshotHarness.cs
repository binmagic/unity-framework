/**
 * [INPUT]: 依赖 UnityEditor(EditorApplication/EditorPrefs/SessionState/EditorSceneManager)、
 *          GameAgentPump、GameAgentSession、GameAgentJson、GameAgentLua、System.IO
 * [OUTPUT]: 对外提供 M9ScreenshotHarness.RunBatch；batchmode 起桥 → 等 DemoMain 就绪 →
 *          等外部 Node 客户端用 MCP 网关跑完截图验收 → 校验结果 → 写 verdict 并退出
 * [POS]: T9.1 截图能力的端到端验收执行器。菜单 Tools/Game Agent/Spikes/Run M9 Screenshot Harness
 *        或 batchmode -executeMethod M9ScreenshotHarness.RunBatch
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 *
 * 与 M7 执行器的关系：
 *   - M7 的 gateway-smoke.mjs 里有一条 `screenshotUnsupported` 断言，T9.1 落地后它必然失效，
 *     已同步改成「截图可用」的正向断言（见该脚本）。
 *   - 本 harness 只验截图这一项，专项跑，不重复 M7 的 38 项。
 *
 * 注意：
 *   - batchmode 入口不要加 -quit；状态放 SessionState，跨域重载（进/出 Play）后仍能续跑。
 *   - 会临时改 EditorPrefs 的 GameAgent.Enabled，结束时无论成败都还原。
 *   - 产物一律落 Logs/game-agent/（Temp 会被 Unity 清空）。
 *   - 客户端与 harness 之间只用 ready / node 结果两个文件通道。
 */

using System;
using System.IO;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.SceneManagement;

public static class M9ScreenshotHarness
{
    private const string LogDirectory = "Logs/game-agent";
    private const string ReadyFileName = "m9-screenshot-ready.json";
    private const string NodeResultFileName = "m9-screenshot-node.json";
    private const string VerdictFileName = "m9-screenshot-verdict.json";

    private const string KeyActive = "GameAgent.M9.Active";
    private const string KeyStep = "GameAgent.M9.Step";
    private const string KeyStepTicks = "GameAgent.M9.StepTicks";
    private const string KeyOriginalEnabled = "GameAgent.M9.OriginalEnabled";
    private const string KeyOriginalVerbose = "GameAgent.M9.OriginalVerbose";
    private const string KeyFailures = "GameAgent.M9.Failures";

    private const int StepEnterPlay = 1;
    private const int StepWaitBridge = 2;
    private const int StepWaitDemoMain = 3;
    private const int StepWaitClient = 4;
    private const int StepExitPlay = 5;
    private const int StepWaitExited = 6;
    private const int StepDone = 7;

    private const double BridgeTimeoutSeconds = 240;
    private const double DemoMainTimeoutSeconds = 300;
    private const double ClientTimeoutSeconds = 600;
    private const double ExitPlayTimeoutSeconds = 180;

    private const string DemoMainWindow = "DemoMain";
    private const string LauncherScenePath = "Assets/launcher.unity";

    private static string lastProbeFault;

    [MenuItem("Tools/Game Agent/Spikes/Run M9 Screenshot Harness")]
    public static void RunMenu()
    {
        if (SessionState.GetBool(KeyActive, false))
        {
            GameAgentLog.Warn("M9 截图验收已在运行");
            return;
        }

        Directory.CreateDirectory(Path.Combine(GameAgentSession.ProjectRoot, LogDirectory));
        CleanupArtifacts();

        SessionState.SetBool(KeyOriginalVerbose, GameAgentLog.Verbose);
        GameAgentLog.Verbose = true;

        SessionState.SetBool(KeyOriginalEnabled, EditorPrefs.GetBool("GameAgent.Enabled", false));
        SessionState.SetString(KeyFailures, string.Empty);
        SessionState.SetBool(KeyActive, true);
        SetStep(StepEnterPlay);

        EditorApplication.update -= Tick;
        EditorApplication.update += Tick;

        GameAgentLog.Info("M9 截图验收开始");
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
        GameAgentLog.Info("M9 截图验收：域重载后重新挂载 update（step=" + SessionState.GetInt(KeyStep, 0) + "）");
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
            case StepEnterPlay:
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
                    WriteReadyMarker();
                    GameAgentLog.Info(DemoMainWindow + " 已就绪，等待 Node 客户端");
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
                    SetStep(StepExitPlay);
                }
                else if (Expired(ClientTimeoutSeconds))
                {
                    Fail("等待 Node 客户端结果超时");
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
                else if (Expired(ExitPlayTimeoutSeconds))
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

        // 全幅截图
        Check(result["fullOk"].AsBool(false), "全幅截图成功");
        Check(result["fullImageBlock"].AsBool(false), "返回 MCP image content block");
        Check(result["fullMime"].AsBool(false), "mime 为 image/jpeg");
        Check(result["fullHasBase64"].AsBool(false), "base64 非空");
        Check(result["fullBase64Valid"].AsBool(false), "base64 可解码为 JPEG（SOI 0xFFD8）");
        Check(result["fullSizePositive"].AsBool(false), "width / height 均为正数");
        Check(result["fullBytesPositive"].AsBool(false), "bytes 为正数");

        // node 裁剪
        Check(result["nodeOk"].AsBool(false), "node 裁剪截图成功");
        Check(result["nodeRect"].AsBool(false), "node 模式返回 4 元归一化 rect");
        Check(result["nodeSmallerThanFull"].AsBool(false), "裁剪结果小于全幅");
        Check(result["nodeNotFound"].AsBool(false), "不存在的 node 回 NODE_NOT_FOUND");

        // annotate
        Check(result["annotateOk"].AsBool(false), "annotate 截图成功");
        Check(result["annotateDiffers"].AsBool(false), "annotate 与不标注的画面不同");

        // maxWidth 降采样
        Check(result["maxWidthOk"].AsBool(false), "maxWidth 截图成功");
        Check(result["maxWidthRespected"].AsBool(false), "降采样后宽度不超过 maxWidth");
        Check(result["maxWidthInvalid"].AsBool(false), "非法 maxWidth 回 INVALID_ARGS");

        // 幂等
        Check(result["idempotent"].AsBool(false), "同 requestId 重试回 replayed");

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

        GameAgentLog.Info("M9 截图验收结束: " + (pass ? "PASS" : "FAIL（" + messages.Length + " 项）"));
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
        GameAgentLog.Error("M9 截图验收失败: " + message);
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

        if (!Application.isBatchMode && active.isDirty &&
            !EditorSceneManager.SaveCurrentModifiedScenesIfUserWantsTo())
        {
            Fail("当前场景有未保存改动，已取消切到 " + LauncherScenePath);
            SetStep(StepExitPlay);
            return false;
        }

        GameAgentLog.Info("切换到启动场景 " + LauncherScenePath);
        EditorSceneManager.OpenScene(LauncherScenePath, OpenSceneMode.Single);
        return false;
    }
}
