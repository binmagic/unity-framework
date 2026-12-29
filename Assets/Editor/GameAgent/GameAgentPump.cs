/**
 * [INPUT]: 依赖 UnityEditor(EditorApplication/AssemblyReloadEvents/EditorPrefs/PlayerSettings)、GameAgentServer、GameAgentProtocol、GameAgentSession、GameAgentLua、GameAgentObserve、GameAgentAct、GameAgentEvents、GameAgentWait、GameAgentQuery、GameAgentInvoke、GameAgentCapture、GameAgentRecord、GameAgentLog
 * [OUTPUT]: 对外提供 GameAgentPump（开关、生命周期钩子、主线程泵、请求队列、deadline、幂等缓存、hello 门禁、暂停门禁）
 * [POS]: game-mcp 桥的唯一有状态组件。不建 MonoBehaviour，用 EditorApplication.update 做主线程泵；socket 线程只做 IO 与 JSON 解析
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 生命周期：进入播放态 → 起 socket → 写 session.json；退出播放态 / beforeAssemblyReload / quitting → 关 socket、删 session.json、清队列。
 * 状态必须能跨域重载恢复：钩子在 [InitializeOnLoad] 里重新安装，afterAssemblyReload 与 Initialize 都会尝试 EnsureRunning。
 *
 * 每帧泵的固定顺序（M4）：先拉事件环 → 再推进 act 延迟回执 → 再推进 wait。
 * 事件必须先拉：act 回执的 effects 要收「到下一帧泵为止」进入事件环的事件，wait(until=event) 靠游标不漏。
 */

using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Threading;
using UnityEditor;
using UnityEngine;

/// <summary>桥的主线程泵与生命周期宿主。</summary>
[InitializeOnLoad]
public static class GameAgentPump
{
    public const int FirstPort = 43110;
    public const int PortTryCount = 20;

    /// <summary>单帧处理请求的时间预算，超出则留到下一帧（避免卡 Editor）。</summary>
    public const double FrameBudgetMs = 8.0;

    public const int IdempotencyTtlMs = 30000;
    public const int IdempotencyCapacity = 256;

    private const string EnabledPref = "GameAgent.Enabled";
    private const string AllowGmPref = "GameAgent.AllowGm";

    private static readonly ConcurrentQueue<QueuedRequest> Queue = new ConcurrentQueue<QueuedRequest>();

    private static readonly Dictionary<string, IdempotencyEntry> Idempotency =
        new Dictionary<string, IdempotencyEntry>(StringComparer.Ordinal);

    private static readonly List<string> IdempotencyOrder = new List<string>();

    private static GameAgentServer server;
    private static PumpContext context;
    private static long startedTimestamp;

    private static volatile GameAgentConnection activeConnection;
    private static volatile bool helloDone;
    private static bool hooksInstalled;
    private static bool warnedNotPlaying;

    private struct QueuedRequest
    {
        public GameAgentConnection Connection;
        public GameAgentRequest Request;
    }

    private sealed class IdempotencyEntry
    {
        public string Response;
        public long Timestamp;
    }

    /// <summary>协议层看到的运行时上下文。</summary>
    private sealed class PumpContext : IGameAgentContext
    {
        public string Token { get; set; }
        public string SessionId { get; set; }

        public bool IsPaused
        {
            get { return EditorApplication.isPaused; }
        }

        public bool AllowGm
        {
            get { return GameAgentPump.AllowGm; }
        }

        public long CurrentSeq
        {
            get { return GameAgentObserve.CurrentSeq; }
        }

        public long NowMs
        {
            get
            {
                return (long)(DateTime.UtcNow - UnixEpoch).TotalMilliseconds;
            }
        }

        public string GameId
        {
            get { return GameAgentPump.GameId; }
        }

        public string GameTitle
        {
            get { return PlayerSettings.productName; }
        }

        public string GameVersion
        {
            get { return PlayerSettings.bundleVersion; }
        }
    }

    private static readonly DateTime UnixEpoch = new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc);

    // ------------------------------------------------------------------
    // 开关（EditorPrefs）
    // ------------------------------------------------------------------

    /// <summary>桥总开关，默认关。关闭时立即停桥。</summary>
    public static bool Enabled
    {
        get { return EditorPrefs.GetBool(EnabledPref, false); }
        set
        {
            EditorPrefs.SetBool(EnabledPref, value);
            if (value)
            {
                EnsureRunning();
            }
            else
            {
                Stop("菜单关闭桥开关");
            }
        }
    }

    /// <summary>是否放行 gm.* 能力（只从菜单设置，不从网络侧设置）。</summary>
    public static bool AllowGm
    {
        get { return EditorPrefs.GetBool(AllowGmPref, false); }
        set
        {
            EditorPrefs.SetBool(AllowGmPref, value);
            RewriteSession();
        }
    }

    public static bool IsRunning
    {
        get { return server != null && server.IsRunning; }
    }

    public static int Port
    {
        get { return server == null ? 0 : server.Port; }
    }

    public static string SessionId
    {
        get { return context == null ? null : context.SessionId; }
    }

    public static string Token
    {
        get { return context == null ? null : context.Token; }
    }

    public static bool HasConnection
    {
        get { return activeConnection != null; }
    }

    /// <summary>
    /// 给 Editor 侧能力（录制 / 回放）用的运行时上下文。桥未运行时返回一个空 token 的等价实例
    /// ——只读快照只需要 GameId / NowMs / IsPaused，不需要 token（token 只在 hello 握手时用）。
    /// </summary>
    public static IGameAgentContext CreateContext()
    {
        return context ?? new PumpContext();
    }

    /// <summary>桥本次运行的时长（毫秒），未运行为 0。</summary>
    public static double UptimeMs
    {
        get
        {
            if (startedTimestamp == 0)
            {
                return 0;
            }

            return ElapsedMs(startedTimestamp, System.Diagnostics.Stopwatch.GetTimestamp());
        }
    }

    public static string GameId
    {
        get
        {
            string root = GameAgentSession.ProjectRoot;
            string name = string.IsNullOrEmpty(root) ? "unknown" : System.IO.Path.GetFileName(root);
            return string.IsNullOrEmpty(name) ? "unknown" : name;
        }
    }

    // ------------------------------------------------------------------
    // 生命周期
    // ------------------------------------------------------------------

    static GameAgentPump()
    {
        // 静态构造器里不做 IO；延后到 delayCall，避开域重载期间的 Unity API 限制。
        EditorApplication.delayCall += Initialize;
    }

    private static void Initialize()
    {
        // Verbose 开关的内存镜像必须先在主线程同步好，连接线程只读镜像。
        GameAgentLog.RefreshVerbose();
        InstallHooks();
        GameAgentSession.CleanupStale();
        EnsureRunning();
    }

    private static void InstallHooks()
    {
        // 关闭域重载时静态字段存活，先退订再订阅，避免重复挂钩。
        EditorApplication.update -= Tick;
        EditorApplication.playModeStateChanged -= OnPlayModeChanged;
        AssemblyReloadEvents.beforeAssemblyReload -= OnBeforeAssemblyReload;
        AssemblyReloadEvents.afterAssemblyReload -= OnAfterAssemblyReload;
        EditorApplication.quitting -= OnQuitting;

        EditorApplication.update += Tick;
        EditorApplication.playModeStateChanged += OnPlayModeChanged;
        AssemblyReloadEvents.beforeAssemblyReload += OnBeforeAssemblyReload;
        AssemblyReloadEvents.afterAssemblyReload += OnAfterAssemblyReload;
        EditorApplication.quitting += OnQuitting;

        hooksInstalled = true;
    }

    private static void OnPlayModeChanged(PlayModeStateChange change)
    {
        switch (change)
        {
            case PlayModeStateChange.EnteredPlayMode:
                EnsureRunning();
                break;
            case PlayModeStateChange.ExitingPlayMode:
                Stop("退出播放态");
                break;
        }
    }

    private static void OnBeforeAssemblyReload()
    {
        Stop("域重载前");
    }

    private static void OnAfterAssemblyReload()
    {
        InstallHooks();
        GameAgentSession.CleanupStale();
        EnsureRunning();
    }

    private static void OnQuitting()
    {
        Stop("Editor 退出");
    }

    /// <summary>开关打开且处于播放态时起桥；已起则幂等返回。</summary>
    public static void EnsureRunning()
    {
        if (!hooksInstalled)
        {
            InstallHooks();
        }

        if (IsRunning)
        {
            return;
        }

        if (!Enabled)
        {
            return;
        }

        if (!EditorApplication.isPlaying)
        {
            if (!warnedNotPlaying)
            {
                warnedNotPlaying = true;
                GameAgentLog.Info("桥已启用，但当前不在播放态；进入 Play 后自动起监听");
            }

            return;
        }

        warnedNotPlaying = false;

        GameAgentServer newServer = new GameAgentServer();
        newServer.OnConnected += OnConnected;
        newServer.OnMessage += OnMessage;
        newServer.OnDisconnected += OnDisconnected;

        try
        {
            newServer.Start(FirstPort, PortTryCount);
        }
        catch (Exception e)
        {
            GameAgentLog.Error("起监听失败: " + e.Message);
            return;
        }

        server = newServer;
        startedTimestamp = System.Diagnostics.Stopwatch.GetTimestamp();
        context = new PumpContext
        {
            Token = GameAgentSession.GenerateToken(),
            SessionId = Guid.NewGuid().ToString("N")
        };

        // Unity 日志钩子（Error/Exception/Assert → error 事件）跟着桥的开关走
        GameAgentEvents.EnsureInstalled();

        WriteSession();
        GameAgentLog.Info("桥已就绪 session=" + context.SessionId + " token=" + GameAgentLog.Mask(context.Token));
    }

    /// <summary>停桥：关 socket、删 session.json、清队列与缓存。幂等。</summary>
    public static void Stop(string reason)
    {
        GameAgentServer current = server;
        if (current == null)
        {
            // 幂等路径：桥已经停了，但事件环 / 等待队列仍可能有残留，一并清掉。
            GameAgentObserve.Reset();
            GameAgentAct.Reset();
            GameAgentEvents.Reset();
            GameAgentWait.Reset();
            GameAgentInvoke.Reset();
            GameAgentQuery.Reset();
            GameAgentCapture.Reset();
            GameAgentRecord.Reset();
            GameAgentSession.Cleanup();
            return;
        }

        server = null;

        current.OnConnected -= OnConnected;
        current.OnMessage -= OnMessage;
        current.OnDisconnected -= OnDisconnected;

        // 未完成的请求回 BRIDGE_UNREACHABLE（连接若已断，Send 会静默丢弃）。
        QueuedRequest queued;
        while (Queue.TryDequeue(out queued))
        {
            if (queued.Connection != null && queued.Connection.IsOpen)
            {
                queued.Connection.Send(GameAgentProtocol.BuildErrorResponse(
                    queued.Request == null ? null : queued.Request.Id,
                    GameAgentFault.Create("BRIDGE_UNREACHABLE", "桥正在关闭: " + reason, null)));
            }
        }

        GameAgentConnection connection = activeConnection;
        activeConnection = null;
        helloDone = false;
        if (connection != null)
        {
            connection.Close(WebSocketCodec.CloseGoingAway, reason);
        }

        current.Stop();

        // Lua 侧也要复位：事件缓冲的 Logger 透传包装必须还原，否则桥关了包装还挂着。
        // 失败无所谓（Lua VM 可能已经关了），随后 GameAgentLua.Reset() 会清函数缓存。
        string luaJson;
        GameAgentFault luaFault;
        GameAgentLua.TryCall("GameAgent.Reset", new object[0], out luaJson, out luaFault);

        GameAgentLua.Reset();
        GameAgentObserve.Reset();
        GameAgentAct.Reset();
        GameAgentEvents.Reset();
        GameAgentWait.Reset();
        GameAgentInvoke.Reset();
        GameAgentQuery.Reset();
        GameAgentCapture.Reset();
        GameAgentRecord.Reset();
        GameAgentSession.Cleanup();

        Idempotency.Clear();
        IdempotencyOrder.Clear();

        context = null;
        startedTimestamp = 0;

        GameAgentLog.Info("桥已停止（" + reason + "）");
    }

    /// <summary>端口或 allowGm 变化后重写会话文件。</summary>
    public static void RewriteSession()
    {
        if (IsRunning)
        {
            WriteSession();
        }
    }

    private static void WriteSession()
    {
        if (server == null || context == null)
        {
            return;
        }

        try
        {
            GameAgentSession.Write(new GameAgentSessionFile
            {
                Pid = GameAgentSession.GetCurrentProcessId(),
                Port = server.Port,
                Token = context.Token,
                GameId = GameId,
                ProjectPath = GameAgentSession.ProjectRoot,
                Mode = GameAgentSession.ModeEditor,
                StartedAt = DateTime.UtcNow.ToString("o"),
                GapVersion = GameAgentProtocol.GapVersion,
                AllowGm = AllowGm
            });
        }
        catch (Exception e)
        {
            GameAgentLog.Error("写 session.json 失败: " + e.Message);
        }
    }

    // ------------------------------------------------------------------
    // 连接事件（连接线程）
    // ------------------------------------------------------------------

    private static void OnConnected(GameAgentConnection connection)
    {
        activeConnection = connection;
        helloDone = false;
    }

    private static void OnDisconnected(GameAgentConnection connection)
    {
        if (ReferenceEquals(activeConnection, connection))
        {
            activeConnection = null;
            helloDone = false;
        }

        GameAgentLog.Info("连接 #" + connection.Id + " 已断开");
    }

    private static void OnMessage(GameAgentConnection connection, string text)
    {
        GameAgentRequest request = GameAgentProtocol.ParseRequest(text);
        request.EnqueuedTicks = System.Diagnostics.Stopwatch.GetTimestamp();

        Queue.Enqueue(new QueuedRequest { Connection = connection, Request = request });
    }

    // ------------------------------------------------------------------
    // 主线程泵
    // ------------------------------------------------------------------

    private static void Tick()
    {
        if (server == null)
        {
            return;
        }

        // 顺序不能改：事件先入环，act 的 effects 与 wait 的事件游标才拿得到本帧的新事件。
        // 每一段都单独兜底：一处抛异常不能带走后面两段，更不能带走请求队列（请求会挂死到超时）。
        try
        {
            GameAgentEvents.Pump(false);
        }
        catch (Exception e)
        {
            GameAgentLog.Error("事件拉取异常: " + e.Message);
        }

        // 延迟回执（act 注入后等一帧再取快照）与等待（wait 逐帧判定）必须每帧推进，
        // 与请求队列是否为空无关。
        try
        {
            GameAgentAct.Tick();
        }
        catch (Exception e)
        {
            GameAgentLog.Error("act 推进异常: " + e.Message);
        }

        try
        {
            GameAgentWait.Tick();
        }
        catch (Exception e)
        {
            GameAgentLog.Error("wait 推进异常: " + e.Message);
        }

        // invoke 放在 act / wait 之后：它的每一步都要用 act / wait 的原语，
        // 回调只记录结果，下一步由这里启动（避免在 act 的 Tick 里重入 Pending 列表）。
        try
        {
            GameAgentInvoke.Tick();
        }
        catch (Exception e)
        {
            GameAgentLog.Error("invoke 推进异常: " + e.Message);
        }

        // screenshot 放在最后：抓帧要占主线程（编码 JPEG + base64），
        // 放前面会挤掉同帧 act / wait 的推进预算。
        try
        {
            GameAgentCapture.Tick();
        }
        catch (Exception e)
        {
            GameAgentLog.Error("screenshot 推进异常: " + e.Message);
        }

        if (Queue.IsEmpty)
        {
            return;
        }

        long frameStart = System.Diagnostics.Stopwatch.GetTimestamp();

        while (!Queue.IsEmpty)
        {
            QueuedRequest queued;
            if (!Queue.TryDequeue(out queued))
            {
                break;
            }

            Process(queued);

            double elapsedMs = ElapsedMs(frameStart, System.Diagnostics.Stopwatch.GetTimestamp());
            if (elapsedMs >= FrameBudgetMs)
            {
                GameAgentLog.VerboseLog("本帧预算用尽（" + elapsedMs.ToString("F1") + "ms），剩余请求留到下一帧");
                break;
            }
        }
    }

    private static void Process(QueuedRequest queued)
    {
        GameAgentConnection connection = queued.Connection;
        GameAgentRequest request = queued.Request;

        if (connection == null || !connection.IsOpen)
        {
            return;
        }

        try
        {
            ProcessCore(connection, request);
        }
        catch (Exception e)
        {
            // 兜底：任何实现层异常都必须变成一条 GAME_ERROR 回执。
            // 不兜底的话客户端只会看到「请求超时」，完全无从判断是桥挂了还是环境坏了。
            GameAgentLog.Error("处理请求 " + (request == null ? "?" : request.Method) + " 异常: " + e);
            try
            {
                connection.Send(GameAgentProtocol.BuildErrorResponse(
                    request == null ? null : request.Id,
                    GameAgentFault.Create("GAME_ERROR",
                        "桥处理请求时抛异常: " + e.GetType().Name + ": " + e.Message,
                        "这是桥侧实现问题，附上 method 与参数排查")));
            }
            catch (Exception)
            {
                // 连接已断，Send 失败无所谓
            }
        }
    }

    private static void ProcessCore(GameAgentConnection connection, GameAgentRequest request)
    {
        // 1) deadline：过期直接回 TIMEOUT，不执行。
        //    wait / invoke 例外：它们自己的 timeoutMs 才是收敛上限，队列 deadline 只管「排队多久还没轮到」，
        //    用 5s 的默认 deadline 去砍一个 timeoutMs=60000 的等待会直接误杀。
        if (request != null && request.EnqueuedTicks != 0 && request.Method != "wait" && request.Method != "invoke")
        {
            double waitedMs = ElapsedMs(request.EnqueuedTicks, System.Diagnostics.Stopwatch.GetTimestamp());
            if (waitedMs > request.DeadlineMs)
            {
                connection.Send(GameAgentProtocol.BuildErrorResponse(request.Id, GameAgentFault.Create(
                    "TIMEOUT",
                    "请求排队 " + waitedMs.ToString("F0") + "ms 超过 deadlineMs=" + request.DeadlineMs + "，未执行",
                    null)));
                return;
            }
        }

        // 2) 首帧必须是 hello。
        if (!helloDone && (request == null || request.Method != "hello"))
        {
            connection.Send(GameAgentProtocol.BuildErrorResponse(request == null ? null : request.Id,
                GameAgentFault.Create("INVALID_ARGS", "首帧必须是 hello", "先发 hello 完成握手")));
            connection.Close(WebSocketCodec.ClosePolicyViolation, "hello required");
            return;
        }

        // 3) 幂等：同一 requestId 在 TTL 内直接重放首次响应。
        string idempotencyKey = BuildIdempotencyKey(request);
        if (idempotencyKey != null)
        {
            string cached;
            if (TryGetIdempotent(idempotencyKey, out cached))
            {
                connection.Send(GameAgentProtocol.InjectReplayed(cached, request == null ? null : request.Id));
                return;
            }
        }

        string response;
        bool closeConnection;

        // act 的回执延后到下一帧泵、wait 的响应延后到条件收敛或超时、screenshot 延后到抓帧完成：
        // 延迟响应也要进幂等缓存，否则同 requestId 重试会重复注入 / 重复等待 / 重复抓帧。
        Action<string> deferredSend = null;
        if (request != null && (request.Method == "act" || request.Method == "wait" ||
                                request.Method == "invoke" || request.Method == "screenshot"))
        {
            string key = idempotencyKey;
            GameAgentConnection target = connection;
            GameAgentRequest recorded = request;
            deferredSend = deferred =>
            {
                if (deferred == null)
                {
                    return;
                }

                if (key != null)
                {
                    StoreIdempotent(key, deferred);
                }

                // 录制必须在发出前：延迟回执是 act / wait / invoke 的唯一响应路径，
                // 只挂同步响应会漏掉全部动作。
                GameAgentRecord.Observe(recorded, deferred);

                target.Send(deferred);
            };
        }

        long dispatchStart = System.Diagnostics.Stopwatch.GetTimestamp();
        GameAgentProtocol.Dispatch(request, context, deferredSend, out response, out closeConnection);
        double dispatchMs = ElapsedMs(dispatchStart, System.Diagnostics.Stopwatch.GetTimestamp());
        if (dispatchMs > GameAgentObserve.RequestBudgetMs)
        {
            GameAgentLog.VerboseLog("请求 " + (request == null ? "?" : request.Method) +
                " 主线程耗时 " + dispatchMs.ToString("F1") + "ms 超过单请求预算 " +
                GameAgentObserve.RequestBudgetMs.ToString("F0") + "ms（observe 已降级返回 partial）");
        }

        if (request != null && request.Method == "hello" && !closeConnection)
        {
            helloDone = true;
        }

        if (idempotencyKey != null && response != null)
        {
            StoreIdempotent(idempotencyKey, response);
        }

        if (response != null)
        {
            // 同步响应路径（hello / ping / observe / events / query / manifest / describe）。
            // act / wait / invoke 走上面的 deferredSend，那才是它们的响应路径。
            GameAgentRecord.Observe(request, response);

            connection.Send(response);
        }

        if (closeConnection)
        {
            GameAgentLog.Warn("握手校验失败，关闭连接");
            connection.Close(WebSocketCodec.ClosePolicyViolation, "handshake rejected");
        }
    }

    private static string BuildIdempotencyKey(GameAgentRequest request)
    {
        if (request == null || string.IsNullOrEmpty(request.RequestId))
        {
            return null;
        }

        return request.Method + "\n" + request.RequestId;
    }

    private static bool TryGetIdempotent(string key, out string response)
    {
        response = null;

        IdempotencyEntry entry;
        if (!Idempotency.TryGetValue(key, out entry))
        {
            return false;
        }

        double ageMs = ElapsedMs(entry.Timestamp, System.Diagnostics.Stopwatch.GetTimestamp());
        if (ageMs > IdempotencyTtlMs)
        {
            Idempotency.Remove(key);
            IdempotencyOrder.Remove(key);
            return false;
        }

        response = entry.Response;
        return true;
    }

    private static void StoreIdempotent(string key, string response)
    {
        if (!Idempotency.ContainsKey(key))
        {
            IdempotencyOrder.Add(key);
        }

        Idempotency[key] = new IdempotencyEntry
        {
            Response = response,
            Timestamp = System.Diagnostics.Stopwatch.GetTimestamp()
        };

        while (IdempotencyOrder.Count > IdempotencyCapacity)
        {
            string oldest = IdempotencyOrder[0];
            IdempotencyOrder.RemoveAt(0);
            Idempotency.Remove(oldest);
        }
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
