/**
 * [INPUT]: 依赖 UnityEditor(EditorApplication/SessionState/EditorSceneManager)、System.Net.HttpListener 与 System.Net.WebSockets、XLua(LuaEnv/LuaFunction)、GameEntry
 * [OUTPUT]: 对外提供 GameAgentSpikeRunner：M0 探针 S1(WS 服务端)、S2(Call<T> 语义)、S3(require 懒加载)、S4(组件回溯 nodeId 路径)，结果写 Logs/game-agent/spike-report.json（不放 Temp，Unity 退出时会清空 Temp）
 * [POS]: game-mcp 实施计划 M0 的探针执行器；菜单 Tools/Game Agent/Spikes 与 batchmode 入口 GameAgentSpikeRunner.RunBatch；仅 Editor 程序集，不进运行时
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Text;
using System.Threading;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using XLua;
using Debug = UnityEngine.Debug;

// 注意：工程里有全局 public class Task（Common/Other/TaskManager.cs），会遮蔽 System.Threading.Tasks.Task，
// 因此涉及 Task 的地方一律写全限定名。

/// <summary>
/// M0 探针执行器。
/// S1 在编辑态跑（不需要 Play）；S2/S3/S4 需要 Play 模式，由 EditorApplication.update 驱动状态机。
/// 状态放 SessionState，报告落文件，因此跨域重载（进入/退出 Play）后仍能续跑。
/// </summary>
public static class GameAgentSpikeRunner
{
    private const string ReportFileName = "spike-report.json";
    private const string LaunchScenePath = "Assets/launcher.unity";
    private const string SpikeModulePath = "Util.GameAgent.GameAgentSpike";
    private const string TargetWindow = "DemoMain";
    private const string ExpectedPath = "Content/QuickBtn";

    private const int FirstPort = 43110;
    private const int RawTcpPort = 43120;
    private const int PlainHttpPort = 43121;
    private const int DirectWsPort = 43130;
    private const int PortTryCount = 5;

    private const string KeyActive = "GameAgent.Spike.Active";
    private const string KeyStep = "GameAgent.Spike.Step";
    private const string KeyBatch = "GameAgent.Spike.Batch";
    private const string KeyStartTicks = "GameAgent.Spike.StartTicks";
    private const string KeyStepTicks = "GameAgent.Spike.StepTicks";

    private const int StepWaitLua = 1;
    private const int StepWaitWindow = 2;
    private const int StepExitPlay = 3;
    private const int StepDone = 4;

    private const double EnterPlayTimeoutSeconds = 180;
    private const double LuaTimeoutSeconds = 240;
    private const double WindowTimeoutSeconds = 240;
    private const double OverallTimeoutSeconds = 900;
    private const double PollIntervalSeconds = 0.5;

    private static double m_LastPollTime;

    // ------------------------------------------------------------------
    // 入口
    // ------------------------------------------------------------------

    [InitializeOnLoadMethod]
    private static void OnEditorLoad()
    {
        EditorApplication.update -= OnUpdate;
        EditorApplication.update += OnUpdate;
        EditorApplication.playModeStateChanged -= OnPlayModeChanged;
        EditorApplication.playModeStateChanged += OnPlayModeChanged;
    }

    [MenuItem("Tools/Game Agent/Spikes/Run M0 Spikes")]
    private static void RunFromMenu()
    {
        Start(false);
    }

    /// <summary>
    /// batchmode 入口：Unity -batchmode -projectPath &lt;工程&gt; -executeMethod GameAgentSpikeRunner.RunBatch
    /// 不要加 -quit，探针需要进 Play 模式。
    /// </summary>
    public static void RunBatch()
    {
        Start(true);
    }

    private static void Start(bool batch)
    {
        SpikeReport report = NewReport();
        SaveReport(report);

        SpikeResult s1 = RunS1WebSocket();
        StoreResult(1, s1);

        SessionState.SetBool(KeyActive, true);
        SessionState.SetBool(KeyBatch, batch);
        SessionState.SetString(KeyStartTicks, DateTime.UtcNow.Ticks.ToString());
        SetStep(StepWaitLua);

        string sceneFullPath = Path.Combine(ProjectRoot, LaunchScenePath);
        if (EditorSceneManager.GetActiveScene().path != LaunchScenePath && File.Exists(sceneFullPath))
        {
            EditorSceneManager.OpenScene(LaunchScenePath, OpenSceneMode.Single);
        }

        Debug.Log("[GameAgentSpike] 进入 Play 模式…");
        EditorApplication.EnterPlaymode();
    }

    // ------------------------------------------------------------------
    // 播放态状态机
    // ------------------------------------------------------------------

    private static void OnUpdate()
    {
        if (!SessionState.GetBool(KeyActive, false))
        {
            return;
        }

        if (OverallElapsedSeconds() > OverallTimeoutSeconds)
        {
            FailAll("overall timeout");
            return;
        }

        int step = SessionState.GetInt(KeyStep, 0);

        if (!EditorApplication.isPlaying)
        {
            if (step >= StepExitPlay)
            {
                Finish();
                return;
            }
            if (OverallElapsedSeconds() > EnterPlayTimeoutSeconds)
            {
                FailAll("未能进入 Play 模式");
            }
            return;
        }

        switch (step)
        {
            case StepWaitLua:
                if (GameEntry.Lua == null || GameEntry.Lua.Env == null)
                {
                    if (StepElapsedSeconds() > LuaTimeoutSeconds)
                    {
                        FailAll("等待 Lua 环境超时");
                    }
                    return;
                }
                RunS3();
                RunS2();
                SetStep(StepWaitWindow);
                break;

            case StepWaitWindow:
                if (EditorApplication.timeSinceStartup - m_LastPollTime < PollIntervalSeconds)
                {
                    return;
                }
                m_LastPollTime = EditorApplication.timeSinceStartup;

                if (!IsWindowOpen(TargetWindow))
                {
                    if (StepElapsedSeconds() > WindowTimeoutSeconds)
                    {
                        FailAll("等待窗口 " + TargetWindow + " 超时");
                    }
                    return;
                }

                RunS4();
                SetStep(StepExitPlay);
                EditorApplication.ExitPlaymode();
                break;
        }
    }

    private static void OnPlayModeChanged(PlayModeStateChange state)
    {
        if (!SessionState.GetBool(KeyActive, false))
        {
            return;
        }

        if (state == PlayModeStateChange.ExitingPlayMode && SessionState.GetInt(KeyStep, 0) < StepExitPlay)
        {
            FailAll("播放态提前退出（step=" + SessionState.GetInt(KeyStep, 0) + "）");
        }
    }

    private static void Finish()
    {
        SpikeReport report = LoadReport();
        report.finishedAtUtc = DateTime.UtcNow.ToString("o");

        bool pass = report.s1_websocket != null && report.s1_websocket.pass
                    && report.s2_luaCall != null && report.s2_luaCall.pass
                    && report.s3_luaRequire != null && report.s3_luaRequire.pass
                    && report.s4_nodePath != null && report.s4_nodePath.pass;

        report.verdict = pass ? "PASS" : "FAIL";
        SaveReport(report);

        Debug.Log("[GameAgentSpike] verdict=" + report.verdict + " report=" + ReportPath);

        bool batch = SessionState.GetBool(KeyBatch, false);
        SessionState.SetBool(KeyActive, false);
        SessionState.SetInt(KeyStep, StepDone);

        if (batch)
        {
            EditorApplication.Exit(pass ? 0 : 1);
        }
    }

    private static void FailAll(string reason)
    {
        SpikeReport report = LoadReport();
        report.error = reason;
        report.verdict = "FAIL";
        report.finishedAtUtc = DateTime.UtcNow.ToString("o");
        SaveReport(report);

        Debug.LogError("[GameAgentSpike] FAIL: " + reason + " report=" + ReportPath);

        bool batch = SessionState.GetBool(KeyBatch, false);
        SessionState.SetBool(KeyActive, false);
        SessionState.SetInt(KeyStep, StepDone);

        if (batch)
        {
            EditorApplication.Exit(1);
            return;
        }

        if (EditorApplication.isPlaying)
        {
            EditorApplication.ExitPlaymode();
        }
    }

    // ------------------------------------------------------------------
    // S1：HttpListener + WebSocket 服务端
    // ------------------------------------------------------------------

    private static SpikeResult RunS1WebSocket()
    {
        SpikeResult result = new SpikeResult();
        result.name = "S1 传输：TcpListener / HttpListener / WebSocket 三段探针";
        List<string> notes = new List<string>();
        Stopwatch sw = Stopwatch.StartNew();

        notes.Add("HttpListener.IsSupported=" + HttpListener.IsSupported + " OS=" + Environment.OSVersion);

        bool tcpOk = ProbeRawTcp(RawTcpPort, notes);
        bool httpOk = ProbePlainHttp(PlainHttpPort, notes);
        bool wsOk = ProbeWebSocket(FirstPort, notes);
        bool wsDirectOk = ProbeWebSocketDirect(DirectWsPort, notes);

        result.pass = wsOk || wsDirectOk;
        result.elapsedMs = sw.Elapsed.TotalMilliseconds;
        result.notes = notes.ToArray();
        result.detail = "tcp=" + tcpOk + " http=" + httpOk + " ws=" + wsOk + " wsDirect=" + wsDirectOk
                        + (wsOk || wsDirectOk
                            ? "（HttpListener + AcceptWebSocketAsync 可用）"
                            : "（WS 不可用，按计划退回 TcpListener + 手写 RFC6455）");
        return result;
    }

    /// <summary>
    /// S1a：原始 TCP 回环，用来区分「本机回环网络本身不通」与「HttpListener/WS 不可用」。
    /// </summary>
    private static bool ProbeRawTcp(int port, List<string> notes)
    {
        TcpListener server = null;
        try
        {
            server = new TcpListener(IPAddress.Loopback, port);
            server.Start();
            TcpListener captured = server;

            System.Threading.Tasks.Task<string> serverTask = System.Threading.Tasks.Task.Run(() =>
            {
                using (TcpClient c = captured.AcceptTcpClient())
                using (NetworkStream ns = c.GetStream())
                {
                    byte[] buf = new byte[64];
                    int n = ns.Read(buf, 0, buf.Length);
                    byte[] outBuf = Encoding.UTF8.GetBytes("echo:" + Encoding.UTF8.GetString(buf, 0, n));
                    ns.Write(outBuf, 0, outBuf.Length);
                    ns.Flush();
                    return "ok";
                }
            });

            using (TcpClient client = new TcpClient())
            {
                client.Connect(IPAddress.Loopback, port);
                using (NetworkStream stream = client.GetStream())
                {
                    byte[] outBuf = Encoding.UTF8.GetBytes("ping");
                    stream.Write(outBuf, 0, outBuf.Length);
                    stream.Flush();

                    byte[] buf = new byte[64];
                    int read = stream.Read(buf, 0, buf.Length);
                    string echo = Encoding.UTF8.GetString(buf, 0, read);
                    bool ok = echo == "echo:ping";
                    notes.Add((ok ? "PASS" : "FAIL") + " S1a TcpListener 原始回环 => " + echo);
                    serverTask.Wait(5000);
                    return ok;
                }
            }
        }
        catch (Exception e)
        {
            notes.Add("FAIL S1a TcpListener 原始回环 => " + e.GetType().FullName + ": " + e.Message);
            return false;
        }
        finally
        {
            try
            {
                if (server != null)
                {
                    server.Stop();
                }
            }
            catch (Exception)
            {
            }
        }
    }

    /// <summary>
    /// S1b：HttpListener 普通 HTTP 请求，用来区分「HttpListener 整体不可用」与「只有 WS 升级不可用」。
    /// </summary>
    private static bool ProbePlainHttp(int port, List<string> notes)
    {
        HttpListener listener = null;
        try
        {
            listener = new HttpListener();
            listener.Prefixes.Add("http://127.0.0.1:" + port + "/game-agent/");
            listener.Start();
            HttpListener captured = listener;

            System.Threading.Tasks.Task<string> serverTask = System.Threading.Tasks.Task.Run(() =>
            {
                HttpListenerContext ctx = captured.GetContext();
                ctx.Response.StatusCode = 400;
                ctx.Response.Close();
                return "served";
            });

            HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:" + port + "/game-agent/");
            req.Proxy = null;
            req.Timeout = 10000;

            try
            {
                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                {
                    notes.Add("PASS S1b HttpListener 普通 HTTP => status=" + (int)resp.StatusCode);
                    serverTask.Wait(5000);
                    return true;
                }
            }
            catch (WebException we)
            {
                HttpWebResponse resp = we.Response as HttpWebResponse;
                if (resp != null)
                {
                    notes.Add("PASS S1b HttpListener 普通 HTTP => status=" + (int)resp.StatusCode + "（预期 400）");
                    serverTask.Wait(5000);
                    return true;
                }
                notes.Add("FAIL S1b HttpListener 普通 HTTP => " + we.GetType().FullName + ": " + we.Message);
                return false;
            }
        }
        catch (Exception e)
        {
            notes.Add("FAIL S1b HttpListener 普通 HTTP => " + e.GetType().FullName + ": " + e.Message);
            return false;
        }
        finally
        {
            try
            {
                if (listener != null)
                {
                    listener.Stop();
                    listener.Close();
                }
            }
            catch (Exception)
            {
            }
        }
    }

    /// <summary>
    /// S1c：HttpListener + AcceptWebSocketAsync 升级 + 文本帧 / 512KB 帧往返。
    /// </summary>
    private static bool ProbeWebSocket(int firstPort, List<string> notes)
    {
        HttpListener listener = null;
        System.Threading.Tasks.Task<string> serverTask = null;
        bool ok = false;

        try
        {
            int port;
            listener = TryStartListener(out port, notes);
            if (listener == null)
            {
                throw new Exception(firstPort + " 起连续 " + PortTryCount + " 个端口都不可用");
            }
            notes.Add("S1c HttpListener.Start ok, prefix=http://127.0.0.1:" + port + "/game-agent/");

            HttpListener captured = listener;
            serverTask = System.Threading.Tasks.Task.Run(() => ServeOnce(captured, true));

            using (ClientWebSocket client = new ClientWebSocket())
            {
                client.Options.Proxy = null;
                CancellationTokenSource cts = new CancellationTokenSource(30000);
                client.ConnectAsync(new Uri("ws://127.0.0.1:" + port + "/game-agent/"), cts.Token).Wait(30000);
                notes.Add("S1c ClientWebSocket.ConnectAsync ok, state=" + client.State);

                string echo = SendAndReceive(client, "hello", cts.Token);
                bool textOk = echo == "echo:hello";
                notes.Add((textOk ? "PASS" : "FAIL") + " S1c 文本帧往返 => " + echo);

                string big = new string('x', 512 * 1024);
                string bigEcho = SendAndReceive(client, big, cts.Token);
                bool bigOk = bigEcho != null && bigEcho.Length == big.Length + 5;
                notes.Add((bigOk ? "PASS" : "FAIL") + " S1c 512KB 帧往返 => length=" + (bigEcho == null ? -1 : bigEcho.Length));

                client.CloseAsync(WebSocketCloseStatus.NormalClosure, "bye", cts.Token).Wait(10000);
                notes.Add("S1c close 握手后 client.state=" + client.State);

                ok = textOk && bigOk;
            }

            LogServerTask(serverTask, notes);
        }
        catch (AggregateException ae)
        {
            Exception inner = ae.GetBaseException();
            notes.Add("FAIL S1c => " + inner.GetType().FullName + ": " + inner.Message);
            LogServerTask(serverTask, notes);
            ok = false;
        }
        catch (Exception e)
        {
            notes.Add("FAIL S1c => " + e.GetType().FullName + ": " + e.Message);
            LogServerTask(serverTask, notes);
            ok = false;
        }
        finally
        {
            try
            {
                if (listener != null)
                {
                    listener.Stop();
                    listener.Close();
                }
            }
            catch (Exception)
            {
            }
        }

        return ok;
    }

    /// <summary>
    /// S1d：不看 IsWebSocketRequest，直接调 AcceptWebSocketAsync，判断 Mono 的升级实现是否只是判定属性不可用。
    /// </summary>
    private static bool ProbeWebSocketDirect(int port, List<string> notes)
    {
        HttpListener listener = null;
        System.Threading.Tasks.Task<string> serverTask = null;
        bool ok = false;

        try
        {
            listener = new HttpListener();
            listener.Prefixes.Add("http://127.0.0.1:" + port + "/game-agent/");
            listener.Start();
            HttpListener captured = listener;
            serverTask = System.Threading.Tasks.Task.Run(() => ServeOnce(captured, false));

            using (ClientWebSocket client = new ClientWebSocket())
            {
                client.Options.Proxy = null;
                CancellationTokenSource cts = new CancellationTokenSource(20000);
                client.ConnectAsync(new Uri("ws://127.0.0.1:" + port + "/game-agent/"), cts.Token).Wait(20000);
                notes.Add("S1d ConnectAsync ok, state=" + client.State);

                string echo = SendAndReceive(client, "hello", cts.Token);
                bool textOk = echo == "echo:hello";
                notes.Add((textOk ? "PASS" : "FAIL") + " S1d 跳过 IsWebSocketRequest 直接升级 => " + echo);

                client.CloseAsync(WebSocketCloseStatus.NormalClosure, "bye", cts.Token).Wait(10000);
                ok = textOk;
            }

            LogServerTask(serverTask, notes);
        }
        catch (AggregateException ae)
        {
            Exception inner = ae.GetBaseException();
            notes.Add("FAIL S1d => " + inner.GetType().FullName + ": " + inner.Message);
            LogServerTask(serverTask, notes);
            ok = false;
        }
        catch (Exception e)
        {
            notes.Add("FAIL S1d => " + e.GetType().FullName + ": " + e.Message);
            LogServerTask(serverTask, notes);
            ok = false;
        }
        finally
        {
            try
            {
                if (listener != null)
                {
                    listener.Stop();
                    listener.Close();
                }
            }
            catch (Exception)
            {
            }
        }

        return ok;
    }

    private static void LogServerTask(System.Threading.Tasks.Task<string> serverTask, List<string> notes)
    {
        if (serverTask == null)
        {
            return;
        }
        try
        {
            bool finished = serverTask.Wait(10000);
            notes.Add("S1c server 任务 finished=" + finished
                      + (finished ? " result=" + serverTask.Result : string.Empty));
        }
        catch (Exception e)
        {
            notes.Add("S1c server 任务异常 => " + e.GetType().FullName + ": " + e.Message);
        }
    }

    private static HttpListener TryStartListener(out int port, List<string> notes)
    {
        for (int i = 0; i < PortTryCount; i++)
        {
            int candidate = FirstPort + i;
            HttpListener l = new HttpListener();
            try
            {
                l.Prefixes.Add("http://127.0.0.1:" + candidate + "/game-agent/");
                l.Start();
                port = candidate;
                return l;
            }
            catch (Exception e)
            {
                notes.Add("端口 " + candidate + " 不可用：" + e.GetType().Name + " " + e.Message);
                try
                {
                    l.Close();
                }
                catch (Exception)
                {
                }
            }
        }

        port = 0;
        return null;
    }

    private static async System.Threading.Tasks.Task<string> ServeOnce(HttpListener listener, bool checkIsWebSocketRequest)
    {
        try
        {
            return await ServeOnceCore(listener, checkIsWebSocketRequest);
        }
        catch (Exception e)
        {
            return "server-error: " + e.GetType().FullName + ": " + e.Message;
        }
    }

    private static async System.Threading.Tasks.Task<string> ServeOnceCore(HttpListener listener, bool checkIsWebSocketRequest)
    {
        HttpListenerContext ctx = await listener.GetContextAsync();
        if (checkIsWebSocketRequest && !ctx.Request.IsWebSocketRequest)
        {
            ctx.Response.StatusCode = 400;
            ctx.Response.Close();
            return "not-websocket (method=" + ctx.Request.HttpMethod
                   + " upgrade=" + ctx.Request.Headers["Upgrade"]
                   + " connection=" + ctx.Request.Headers["Connection"] + ")";
        }

        // .NET Framework 的 HttpListenerContext 只有 (subProtocol) / (subProtocol, keepAliveInterval) 重载
        HttpListenerWebSocketContext wsCtx = await ctx.AcceptWebSocketAsync(null, TimeSpan.FromSeconds(30));
        WebSocket ws = wsCtx.WebSocket;
        byte[] buffer = new byte[64 * 1024];
        StringBuilder sb = new StringBuilder();

        while (ws.State == WebSocketState.Open)
        {
            sb.Length = 0;
            WebSocketReceiveResult r;
            do
            {
                r = await ws.ReceiveAsync(new ArraySegment<byte>(buffer), CancellationToken.None);
                if (r.MessageType == WebSocketMessageType.Close)
                {
                    await ws.CloseAsync(WebSocketCloseStatus.NormalClosure, "bye", CancellationToken.None);
                    return "closed";
                }
                sb.Append(Encoding.UTF8.GetString(buffer, 0, r.Count));
            }
            while (!r.EndOfMessage);

            byte[] outBuf = Encoding.UTF8.GetBytes("echo:" + sb.ToString());
            await ws.SendAsync(new ArraySegment<byte>(outBuf), WebSocketMessageType.Text, true, CancellationToken.None);
        }

        return "done";
    }

    private static string SendAndReceive(ClientWebSocket client, string message, CancellationToken token)
    {
        byte[] outBuf = Encoding.UTF8.GetBytes(message);
        client.SendAsync(new ArraySegment<byte>(outBuf), WebSocketMessageType.Text, true, token).Wait(30000);

        byte[] buffer = new byte[64 * 1024];
        StringBuilder sb = new StringBuilder();
        WebSocketReceiveResult r;
        do
        {
            r = client.ReceiveAsync(new ArraySegment<byte>(buffer), token).Result;
            sb.Append(Encoding.UTF8.GetString(buffer, 0, r.Count));
        }
        while (!r.EndOfMessage);

        return sb.ToString();
    }

    // ------------------------------------------------------------------
    // S2：LuaFunction.Call<T> 语义
    // ------------------------------------------------------------------

    private static void RunS2()
    {
        SpikeResult result = new SpikeResult();
        result.name = "S2 LuaFunction.Call<T> 语义";
        List<string> notes = new List<string>();
        Stopwatch sw = Stopwatch.StartNew();
        bool gate = true;

        try
        {
            LuaEnv env = GameEntry.Lua.Env;

            gate &= Probe(notes, "Echo(string) 期望 hi",
                () => Call<string>(env, "GameAgentSpike.Echo", "hi"),
                v => (string)v == "hi", true);

            gate &= Probe(notes, "UnicodeEcho() 期望 中文·测试✓",
                () => Call<string>(env, "GameAgentSpike.UnicodeEcho"),
                v => (string)v == "中文·测试✓", true);

            gate &= Probe(notes, "NoReturn() 期望 null（default）",
                () => Call<string>(env, "GameAgentSpike.NoReturn", "x"),
                v => v == null, true);

            gate &= Probe(notes, "TwoReturns() 期望只取 first",
                () => Call<string>(env, "GameAgentSpike.TwoReturns"),
                v => (string)v == "first", true);

            gate &= Probe(notes, "RaiseError() 期望抛异常",
                () => Call<string>(env, "GameAgentSpike.RaiseError"),
                v => false, true, true);

            // 以下仅记录行为，不参与判定
            Probe(notes, "[info] NumberReturn() as string",
                () => Call<string>(env, "GameAgentSpike.NumberReturn"), v => true, false);
            Probe(notes, "[info] NumberReturn() as double",
                () => Call<double>(env, "GameAgentSpike.NumberReturn"), v => true, false);
            Probe(notes, "[info] BoolReturn() as bool",
                () => Call<bool>(env, "GameAgentSpike.BoolReturn"), v => true, false);
        }
        catch (Exception e)
        {
            result.error = e.GetType().FullName + ": " + e.Message;
            gate = false;
            notes.Add("EXCEPTION " + result.error);
        }

        result.pass = gate;
        result.elapsedMs = sw.Elapsed.TotalMilliseconds;
        result.notes = notes.ToArray();
        result.detail = gate
            ? "Call<T> 符合预期：单返回值、无返回给 default、多返回取首个、Lua 报错抛异常"
            : "Call<T> 行为与预期不符（见 notes）";
        StoreResult(2, result);
    }

    // ------------------------------------------------------------------
    // S3：require 懒加载
    // ------------------------------------------------------------------

    private static void RunS3()
    {
        SpikeResult result = new SpikeResult();
        result.name = "S3 Lua require 懒加载";
        List<string> notes = new List<string>();
        Stopwatch sw = Stopwatch.StartNew();
        bool gate = false;

        try
        {
            LuaEnv env = GameEntry.Lua.Env;
            env.DoString("GameAgentSpike = require '" + SpikeModulePath + "'", "game-agent-spike");
            notes.Add("DoString require ok（未改 Global.lua、未做任何登记）");

            LuaFunction infoFn = env.Global.GetInPath<LuaFunction>("GameAgentSpike.Info");
            if (infoFn != null)
            {
                notes.Add("Info => " + Truncate(infoFn.Call<string>(), 300));
            }

            string json = Call<string>(env, "GameAgentSpike.RequireCheck");
            result.rawJson = Truncate(json, 2000);
            notes.Add("RequireCheck => " + Truncate(json, 600));

            string normalized = json == null ? string.Empty : json.Replace(" ", string.Empty);
            gate = normalized.Contains("\"sameTable\":true") && normalized.Contains("\"loadedKey\":true");
        }
        catch (Exception e)
        {
            result.error = e.GetType().FullName + ": " + e.Message;
            gate = false;
            notes.Add("EXCEPTION " + result.error);
        }

        result.pass = gate;
        result.elapsedMs = sw.Elapsed.TotalMilliseconds;
        result.notes = notes.ToArray();
        result.detail = gate
            ? "require \"Util.GameAgent.*\" 免登记命中，重复 require 复用 package.loaded"
            : "懒加载方案不成立（见 notes）";
        StoreResult(3, result);
    }

    // ------------------------------------------------------------------
    // S4：组件 transform 回溯 nodeId 路径
    // ------------------------------------------------------------------

    private static void RunS4()
    {
        SpikeResult result = new SpikeResult();
        result.name = "S4 组件 transform 回溯 nodeId 路径";
        List<string> notes = new List<string>();
        Stopwatch sw = Stopwatch.StartNew();
        bool gate = false;

        try
        {
            LuaEnv env = GameEntry.Lua.Env;
            string json = Call<string>(env, "GameAgentSpike.DumpWindow", TargetWindow);
            result.rawJson = Truncate(json, 8000);

            SpikeWindowDump dump = JsonUtility.FromJson<SpikeWindowDump>(json);
            if (dump == null)
            {
                throw new Exception("DumpWindow JSON 解析失败");
            }

            notes.Add("found=" + dump.found + " ready=" + dump.ready + " windowNameField=" + dump.windowNameField
                      + " rootName=" + dump.rootName + " layer=" + dump.layer
                      + " state=" + dump.state + "(" + dump.stateName + ")");
            notes.Add("componentCount=" + dump.componentCount + " notDescendant=" + dump.notDescendant
                      + " findMismatch=" + dump.findMismatch + " duplicateSiblingNames=" + dump.duplicateSiblingNames);

            bool hasExpectedPath = false;
            if (dump.components != null)
            {
                foreach (SpikeComponentDump c in dump.components)
                {
                    notes.Add("  " + c.cls + " | path=" + c.path + " | descendant=" + c.descendant
                              + " findMatches=" + c.findMatches + " active=" + c.activeSelf
                              + " sameNameSiblings=" + c.sameNameSiblings + " cmp=" + c.compareMethod);
                    if (c.path == ExpectedPath)
                    {
                        hasExpectedPath = true;
                    }
                }
            }

            gate = dump.found && dump.ready && dump.componentCount >= 4 && dump.notDescendant == 0
                   && dump.findMismatch == 0 && hasExpectedPath;

            result.detail = gate
                ? "组件 transform 均为窗口根后代，回溯路径与 AddComponent 入参一致，字符串 Find 可反查"
                : "回溯路径方案需调整（见 notes）";
        }
        catch (Exception e)
        {
            result.error = e.GetType().FullName + ": " + e.Message;
            gate = false;
            notes.Add("EXCEPTION " + result.error);
            result.detail = "探针执行异常";
        }

        result.pass = gate;
        result.elapsedMs = sw.Elapsed.TotalMilliseconds;
        result.notes = notes.ToArray();
        StoreResult(4, result);
    }

    // ------------------------------------------------------------------
    // 工具
    // ------------------------------------------------------------------

    private static T Call<T>(LuaEnv env, string path, params object[] args)
    {
        LuaFunction fn = env.Global.GetInPath<LuaFunction>(path);
        if (fn == null)
        {
            throw new Exception("Lua 函数不存在: " + path);
        }
        return fn.Call<T>(args);
    }

    private static bool Probe(List<string> notes, string label, Func<object> call, Func<object, bool> check, bool gate, bool expectException = false)
    {
        try
        {
            object value = call();
            string text = value == null ? "<null>" : value.ToString();
            bool ok = check(value);
            if (expectException)
            {
                notes.Add("FAIL " + label + " => 未抛异常，返回 " + Truncate(text, 200));
                return false;
            }
            notes.Add((ok ? "PASS " : "FAIL ") + label + " => " + Truncate(text, 200));
            return gate && ok;
        }
        catch (Exception e)
        {
            Exception baseEx = e is AggregateException ? ((AggregateException)e).GetBaseException() : e;
            string msg = baseEx.GetType().FullName + ": " + Truncate(baseEx.Message, 300);
            if (expectException)
            {
                notes.Add("PASS " + label + " => 抛出 " + msg);
                return gate;
            }
            notes.Add("FAIL " + label + " => 抛出 " + msg);
            return false;
        }
    }

    private static bool IsWindowOpen(string windowName)
    {
        try
        {
            LuaEnv env = GameEntry.Lua.Env;
            if (env == null)
            {
                return false;
            }
            return Call<bool>(env, "GameAgentSpike.IsWindowOpen", windowName);
        }
        catch (Exception e)
        {
            Debug.LogWarning("[GameAgentSpike] IsWindowOpen 异常: " + e.Message);
            return false;
        }
    }

    private static void SetStep(int step)
    {
        SessionState.SetInt(KeyStep, step);
        SessionState.SetString(KeyStepTicks, DateTime.UtcNow.Ticks.ToString());
    }

    private static double OverallElapsedSeconds()
    {
        return ElapsedFromKey(KeyStartTicks);
    }

    private static double StepElapsedSeconds()
    {
        return ElapsedFromKey(KeyStepTicks);
    }

    private static double ElapsedFromKey(string key)
    {
        string s = SessionState.GetString(key, string.Empty);
        long ticks;
        if (!long.TryParse(s, out ticks))
        {
            return 0;
        }
        return (DateTime.UtcNow - new DateTime(ticks, DateTimeKind.Utc)).TotalSeconds;
    }

    private static string ProjectRoot
    {
        get { return Path.GetDirectoryName(Application.dataPath); }
    }

    private static string ReportPath
    {
        // 不放 Temp：Unity 退出时会清空 Temp，报告会被一起删掉
        get { return Path.Combine(ProjectRoot, "Logs", "game-agent", ReportFileName); }
    }

    private static SpikeReport NewReport()
    {
        SpikeReport report = new SpikeReport();
        report.unityVersion = Application.unityVersion;
        report.runtimeVersion = Environment.Version.ToString();
        report.startedAtUtc = DateTime.UtcNow.ToString("o");
        report.verdict = "PENDING";
        return report;
    }

    private static SpikeReport LoadReport()
    {
        try
        {
            if (File.Exists(ReportPath))
            {
                SpikeReport report = JsonUtility.FromJson<SpikeReport>(File.ReadAllText(ReportPath));
                if (report != null)
                {
                    return report;
                }
            }
        }
        catch (Exception)
        {
        }
        return NewReport();
    }

    private static void SaveReport(SpikeReport report)
    {
        try
        {
            string dir = Path.GetDirectoryName(ReportPath);
            if (!Directory.Exists(dir))
            {
                Directory.CreateDirectory(dir);
            }
            File.WriteAllText(ReportPath, JsonUtility.ToJson(report, true));
        }
        catch (Exception e)
        {
            Debug.LogError("[GameAgentSpike] 写报告失败: " + e.Message);
        }
    }

    private static void StoreResult(int index, SpikeResult result)
    {
        SpikeReport report = LoadReport();
        switch (index)
        {
            case 1:
                report.s1_websocket = result;
                break;
            case 2:
                report.s2_luaCall = result;
                break;
            case 3:
                report.s3_luaRequire = result;
                break;
            case 4:
                report.s4_nodePath = result;
                break;
        }
        SaveReport(report);

        // 明细同时打进 Console，batchmode 下可从 -logFile 直接看
        Debug.Log("[GameAgentSpike] " + result.name + " pass=" + result.pass
                  + (string.IsNullOrEmpty(result.error) ? string.Empty : " error=" + result.error));
        if (result.notes != null)
        {
            foreach (string note in result.notes)
            {
                Debug.Log("[GameAgentSpike]   " + note);
            }
        }
        if (!string.IsNullOrEmpty(result.rawJson))
        {
            Debug.Log("[GameAgentSpike]   raw=" + Truncate(result.rawJson, 3000));
        }
    }

    private static string Truncate(string s, int max)
    {
        if (string.IsNullOrEmpty(s))
        {
            return s;
        }
        return s.Length <= max ? s : s.Substring(0, max) + "…(truncated)";
    }
}
