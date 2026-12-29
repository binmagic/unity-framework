/**
 * [INPUT]: 依赖 UnityEditor(EditorApplication/SessionState/EditorPrefs)、GameAgentPump、GameAgentSession、GameAgentJson、System.Net.Sockets
 * [OUTPUT]: 对外提供 M1BridgeHarness：batchmode 起桥 → 等外部 Node 客户端跑 hello/ping → 校验关开关/重开/退出播放态的清理 → 写 verdict 并退出
 * [POS]: M1 整体验收的自动化执行器（计划 T1 验收）。菜单 Tools/Game Agent/Spikes/Run M1 Bridge Harness 或 batchmode -executeMethod M1BridgeHarness.RunBatch
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 注意：
 *   - batchmode 入口不要加 -quit；状态放 SessionState，跨域重载（进/出 Play）后仍能续跑。
 *   - 会临时改 EditorPrefs 的 GameAgent.Enabled，结束时无论成败都还原，避免污染用户设置。
 *   - 产物一律落 Logs/game-agent/（Temp 会被 Unity 清空）。
 */

using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using UnityEditor;
using UnityEngine;

/// <summary>M1 桥骨架的端到端验收执行器。</summary>
public static class M1BridgeHarness
{
    private const string LogDirectory = "Logs/game-agent";
    private const string ReadyFileName = "m1-bridge-ready.json";
    private const string NodeResultFileName = "m1-bridge-node.json";
    private const string VerdictFileName = "m1-bridge-verdict.json";

    private const string KeyActive = "GameAgent.M1.Active";
    private const string KeyStep = "GameAgent.M1.Step";
    private const string KeyStepTicks = "GameAgent.M1.StepTicks";
    private const string KeyOriginalEnabled = "GameAgent.M1.OriginalEnabled";
    private const string KeyFailures = "GameAgent.M1.Failures";
    private const string KeyFirstPort = "GameAgent.M1.FirstPort";

    private const int StepEnterPlay = 1;
    private const int StepWaitBridge = 2;
    private const int StepWaitNode = 3;
    private const int StepToggleOff = 4;
    private const int StepWaitStopped = 5;
    private const int StepToggleOn = 6;
    private const int StepWaitRestarted = 7;
    private const int StepExitPlay = 8;
    private const int StepWaitExited = 9;
    private const int StepDone = 10;

    private const double EnterPlayTimeoutSeconds = 180;
    private const double BridgeTimeoutSeconds = 240;
    private const double NodeTimeoutSeconds = 180;
    private const double StopTimeoutSeconds = 30;
    private const double RestartTimeoutSeconds = 60;
    private const double ExitPlayTimeoutSeconds = 180;

    [MenuItem("Tools/Game Agent/Spikes/Run M1 Bridge Harness")]
    public static void RunMenu()
    {
        if (SessionState.GetBool(KeyActive, false))
        {
            GameAgentLog.Warn("M1 验收已在运行");
            return;
        }

        Directory.CreateDirectory(Path.Combine(GameAgentSession.ProjectRoot, LogDirectory));

        SessionState.SetBool(KeyOriginalEnabled, EditorPrefs.GetBool("GameAgent.Enabled", false));
        SessionState.SetString(KeyFailures, string.Empty);
        SessionState.SetInt(KeyFirstPort, 0);
        SessionState.SetBool(KeyActive, true);
        SetStep(StepEnterPlay);

        EditorApplication.update -= Tick;
        EditorApplication.update += Tick;

        GameAgentLog.Info("M1 验收开始");
    }

    /// <summary>
    /// 域重载（进/出 Play）会清掉静态字段与 update 订阅，这里按 SessionState 重新挂上。
    /// </summary>
    [InitializeOnLoadMethod]
    private static void OnDomainReload()
    {
        if (!SessionState.GetBool(KeyActive, false))
        {
            return;
        }

        EditorApplication.update -= Tick;
        EditorApplication.update += Tick;
        GameAgentLog.Info("M1 验收：域重载后重新挂载 update（step=" + SessionState.GetInt(KeyStep, 0) + "）");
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
                EditorPrefs.SetBool("GameAgent.Enabled", true);
                EditorApplication.EnterPlaymode();
                SetStep(StepWaitBridge);
                break;

            case StepWaitBridge:
                if (GameAgentPump.IsRunning && File.Exists(GameAgentSession.SessionPath))
                {
                    SessionState.SetInt(KeyFirstPort, GameAgentPump.Port);
                    WriteReadyMarker();
                    GameAgentLog.Info("桥已就绪，端口 " + GameAgentPump.Port + "，等待 Node 客户端");
                    SetStep(StepWaitNode);
                }
                else if (Expired(StepWaitBridge, BridgeTimeoutSeconds))
                {
                    Fail("等待桥就绪超时（Enabled=" + GameAgentPump.Enabled + " playing=" +
                         EditorApplication.isPlaying + "）");
                    SetStep(StepExitPlay);
                }

                break;

            case StepWaitNode:
                if (File.Exists(NodeResultPath))
                {
                    string json = File.ReadAllText(NodeResultPath, System.Text.Encoding.UTF8);
                    GameAgentJson result;
                    string error;
                    if (!GameAgentJson.TryParse(json, out result, out error) || result == null)
                    {
                        Fail("Node 结果不是合法 JSON: " + error);
                    }
                    else
                    {
                        Check(result["hello"].AsBool(false), "hello 往返");
                        Check(result["ping"].AsBool(false), "ping 往返");
                        Check(result["unknownMethod"].AsBool(false), "未知方法回 INVALID_ARGS");
                        Check(result["unimplemented"].AsBool(false), "未实现 method 回 UNSUPPORTED");
                        Check(result["secondConnectionBusy"].AsBool(false), "第二个连接回 BRIDGE_BUSY");
                        Check(result["reconnect"].AsBool(false), "断开后重连成功");
                        Check(result["nonHelloFirstFrame"].AsBool(false), "首帧非 hello 被拒并断开");
                        string nodeError = result["error"].AsString(null);
                        if (!string.IsNullOrEmpty(nodeError))
                        {
                            Fail("Node 侧报错: " + nodeError);
                        }
                    }

                    SetStep(StepToggleOff);
                }
                else if (Expired(StepWaitNode, NodeTimeoutSeconds))
                {
                    Fail("等待 Node 客户端结果超时");
                    SetStep(StepExitPlay);
                }

                break;

            case StepToggleOff:
                GameAgentPump.Enabled = false;
                SetStep(StepWaitStopped);
                break;

            case StepWaitStopped:
                if (!GameAgentPump.IsRunning && !File.Exists(GameAgentSession.SessionPath))
                {
                    Check(!IsPortOpen(SessionState.GetInt(KeyFirstPort, 0)),
                        "关闭开关后端口 " + SessionState.GetInt(KeyFirstPort, 0) + " 已释放");
                    SetStep(StepToggleOn);
                }
                else if (Expired(StepWaitStopped, StopTimeoutSeconds))
                {
                    Fail("关闭开关后桥未停止（running=" + GameAgentPump.IsRunning +
                         " session.json 存在=" + File.Exists(GameAgentSession.SessionPath) + "）");
                    SetStep(StepToggleOn);
                }

                break;

            case StepToggleOn:
                GameAgentPump.Enabled = true;
                SetStep(StepWaitRestarted);
                break;

            case StepWaitRestarted:
                if (GameAgentPump.IsRunning && File.Exists(GameAgentSession.SessionPath))
                {
                    Check(true, "重新打开开关后桥再次就绪（端口 " + GameAgentPump.Port + "）");
                    SetStep(StepExitPlay);
                }
                else if (Expired(StepWaitRestarted, RestartTimeoutSeconds))
                {
                    Fail("重新打开开关后桥未就绪");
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

    private static void Finish()
    {
        SetStep(StepDone);

        // 失败清单放 SessionState：退出播放态会触发域重载，静态字段不可靠。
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

        // 还原用户的 EditorPrefs，避免验收污染设置。
        EditorPrefs.SetBool("GameAgent.Enabled", SessionState.GetBool(KeyOriginalEnabled, false));
        SessionState.SetBool(KeyActive, false);
        EditorApplication.update -= Tick;

        GameAgentLog.Info("M1 验收结束: " + (pass ? "PASS" : "FAIL（" + messages.Length + " 项）"));
        EditorApplication.Exit(pass ? 0 : 1);
    }

    // ------------------------------------------------------------------
    // 辅助
    // ------------------------------------------------------------------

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

    private static void WriteReadyMarker()
    {
        GameAgentJson marker = GameAgentJson.NewObject();
        marker.Set("port", GameAgentPump.Port);
        marker.Set("sessionId", GameAgentPump.SessionId);
        marker.Set("sessionPath", GameAgentSession.SessionPath);
        marker.Set("readyAtUtc", DateTime.UtcNow.ToString("o"));

        File.WriteAllText(ReadyPath, marker.ToJson(), new System.Text.UTF8Encoding(false));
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

    private static bool IsPortOpen(int port)
    {
        if (port <= 0)
        {
            return false;
        }

        try
        {
            using (TcpClient client = new TcpClient())
            {
                IAsyncResult async = client.BeginConnect(IPAddress.Loopback, port, null, null);
                if (!async.AsyncWaitHandle.WaitOne(500))
                {
                    return false;
                }

                client.EndConnect(async);
                return true;
            }
        }
        catch (Exception)
        {
            return false;
        }
    }
}
