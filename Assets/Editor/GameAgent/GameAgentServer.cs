/**
 * [INPUT]: 依赖 System.Net.Sockets(TcpListener/TcpClient)、WebSocketCodec（帧语义）、GameAgentProtocol（BRIDGE_BUSY 固定错误帧）
 * [OUTPUT]: 对外提供 GameAgentServer（端口退避、accept 线程、握手、单连接门禁、读循环、空闲超时、发送锁、关闭）与 GameAgentConnection
 * [POS]: game-mcp 桥的传输层，只做 socket IO 与帧收发，不含任何 Unity API；请求解析与分发在 GameAgentPump（主线程）
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 线程模型：accept 线程 + 每连接一个读线程；写操作统一走连接内的发送锁。
 * 事件（OnConnected / OnMessage / OnDisconnected）在连接线程上触发，订阅方必须自行保证线程安全。
 */

using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading;

/// <summary>一条已握手完成的 WebSocket 连接。</summary>
public sealed class GameAgentConnection
{
    private readonly TcpClient client;
    private readonly NetworkStream stream;
    private readonly object sendLock = new object();
    private int closed;

    internal GameAgentConnection(int id, TcpClient client)
    {
        Id = id;
        this.client = client;
        stream = client.GetStream();
    }

    public int Id { get; private set; }

    public bool IsOpen
    {
        get { return Volatile.Read(ref closed) == 0; }
    }

    /// <summary>发送一个文本帧。连接已关闭或写失败时静默丢弃。</summary>
    public void Send(string text)
    {
        SendFrame(WebSocketCodec.EncodeTextFrame(text));
    }

    /// <summary>发送已编码的帧（线程安全）。</summary>
    public void SendFrame(byte[] frame)
    {
        SendRaw(frame);
    }

    /// <summary>原样写出字节（握手阶段的 HTTP 响应也走这里）。线程安全。</summary>
    public void SendRaw(byte[] bytes)
    {
        if (bytes == null || !IsOpen)
        {
            return;
        }

        lock (sendLock)
        {
            if (!IsOpen)
            {
                return;
            }

            try
            {
                stream.Write(bytes, 0, bytes.Length);
                stream.Flush();
            }
            catch (Exception e)
            {
                GameAgentLog.VerboseLog("连接 #" + Id + " 写失败: " + e.Message);
                MarkClosed();
            }
        }
    }

    /// <summary>发关闭帧后断开。重复调用安全。</summary>
    public void Close(ushort code, string reason)
    {
        if (!IsOpen)
        {
            return;
        }

        SendFrame(WebSocketCodec.EncodeCloseFrame(code, reason));
        CloseRaw();
    }

    /// <summary>直接断开，不发关闭帧。</summary>
    public void CloseRaw()
    {
        MarkClosed();
        try
        {
            client.Close();
        }
        catch (Exception)
        {
        }
    }

    internal void MarkClosed()
    {
        Interlocked.Exchange(ref closed, 1);
    }

    internal NetworkStream Stream
    {
        get { return stream; }
    }
}

/// <summary>
/// TcpListener + 最小 RFC6455 的单连接服务端。
/// 端口从 firstPort 起逐个试探至 firstPort + tryCount - 1，被占用则退避到下一个。
/// </summary>
public sealed class GameAgentServer
{
    public const int MaxFrameBytes = 1048576;      // 1MB
    public const int MaxMessageBytes = 8388608;    // 8MB
    public const int IdleTimeoutMs = 10000;        // 契约 heartbeat.serverIdleTimeoutMs
    public const int HandshakeTimeoutMs = 10000;
    public const int SendTimeoutMs = 5000;

    private TcpListener listener;
    private Thread acceptThread;
    private int running;
    private int nextConnectionId;
    private int activeConnectionId;

    /// <summary>连接握手完成且抢到单连接名额时触发。</summary>
    public event Action<GameAgentConnection> OnConnected;

    /// <summary>收到一条完整文本消息时触发。</summary>
    public event Action<GameAgentConnection, string> OnMessage;

    /// <summary>连接断开（含握手失败、协议错误、主动关闭）时触发。</summary>
    public event Action<GameAgentConnection> OnDisconnected;

    public bool IsRunning
    {
        get { return Volatile.Read(ref running) == 1; }
    }

    public int Port { get; private set; }

    public bool HasActiveConnection
    {
        get { return Volatile.Read(ref activeConnectionId) != 0; }
    }

    /// <summary>起监听。全部端口被占用时抛 InvalidOperationException。</summary>
    public void Start(int firstPort, int tryCount)
    {
        if (IsRunning)
        {
            return;
        }

        SocketException lastError = null;
        for (int i = 0; i < tryCount; i++)
        {
            int port = firstPort + i;
            TcpListener candidate = new TcpListener(IPAddress.Loopback, port);
            try
            {
                candidate.Start();
                listener = candidate;
                Port = port;
                break;
            }
            catch (SocketException e)
            {
                lastError = e;
                try
                {
                    candidate.Stop();
                }
                catch (Exception)
                {
                }
            }
        }

        if (listener == null)
        {
            throw new InvalidOperationException(
                "端口 " + firstPort + "–" + (firstPort + tryCount - 1) + " 全部被占用", lastError);
        }

        Interlocked.Exchange(ref running, 1);
        acceptThread = new Thread(AcceptLoop);
        acceptThread.IsBackground = true;
        acceptThread.Name = "GameAgent.Accept";
        acceptThread.Start();

        GameAgentLog.Info("监听 127.0.0.1:" + Port);
    }

    public void Stop()
    {
        if (!IsRunning)
        {
            return;
        }

        Interlocked.Exchange(ref running, 0);

        try
        {
            if (listener != null)
            {
                listener.Stop();
            }
        }
        catch (Exception)
        {
        }

        listener = null;

        Thread thread = acceptThread;
        acceptThread = null;
        if (thread != null && thread != Thread.CurrentThread)
        {
            try
            {
                thread.Join(500);
            }
            catch (Exception)
            {
            }
        }

        Port = 0;
        GameAgentLog.Info("监听已关闭");
    }

    private void AcceptLoop()
    {
        while (IsRunning)
        {
            TcpListener current = listener;
            if (current == null)
            {
                break;
            }

            TcpClient client;
            try
            {
                client = current.AcceptTcpClient();
            }
            catch (SocketException)
            {
                break;
            }
            catch (ObjectDisposedException)
            {
                break;
            }
            catch (InvalidOperationException)
            {
                break;
            }

            int id = Interlocked.Increment(ref nextConnectionId);

            try
            {
                client.NoDelay = true;
                client.SendTimeout = SendTimeoutMs;
                client.ReceiveTimeout = HandshakeTimeoutMs;
            }
            catch (Exception)
            {
            }

            Thread thread = new Thread(delegate() { HandleConnection(id, client); });
            thread.IsBackground = true;
            thread.Name = "GameAgent.Conn" + id;
            thread.Start();
        }
    }

    private void HandleConnection(int id, TcpClient client)
    {
        GameAgentConnection connection = new GameAgentConnection(id, client);
        bool becameActive = false;

        try
        {
            string requestText;
            if (!ReadHandshake(connection, out requestText))
            {
                GameAgentLog.Warn("连接 #" + id + " 握手读取失败（超时或对端关闭）");
                connection.CloseRaw();
                return;
            }

            WsHandshakeRequest request;
            int httpStatus;
            string error;
            if (!WebSocketCodec.TryParseHandshakeRequest(requestText, out request, out httpStatus, out error))
            {
                GameAgentLog.Warn("连接 #" + id + " 握手被拒（" + httpStatus + "）: " + error);
                WriteRaw(connection, WebSocketCodec.BuildHandshakeErrorResponse(httpStatus, ReasonForStatus(httpStatus)));
                connection.CloseRaw();
                return;
            }

            string acceptKey = WebSocketCodec.ComputeAcceptKey(request.GetHeader("Sec-WebSocket-Key"));
            WriteRaw(connection, WebSocketCodec.BuildHandshakeResponse(acceptKey));

            // 单连接门禁：抢不到名额就回 BRIDGE_BUSY 并断开。
            if (Interlocked.CompareExchange(ref activeConnectionId, id, 0) != 0)
            {
                GameAgentLog.Warn("连接 #" + id + " 被拒：桥已被占用");
                connection.Send(GameAgentProtocol.BuildBridgeBusyResponse());
                connection.Close(WebSocketCodec.ClosePolicyViolation, "bridge busy");
                return;
            }

            becameActive = true;
            try
            {
                client.ReceiveTimeout = IdleTimeoutMs;
            }
            catch (Exception)
            {
            }

            GameAgentLog.Info("连接 #" + id + " 已建立");
            RaiseConnected(connection);

            ReadLoop(connection);
        }
        catch (Exception e)
        {
            GameAgentLog.Warn("连接 #" + id + " 异常: " + e.GetType().Name + ": " + e.Message);
        }
        finally
        {
            if (becameActive)
            {
                Interlocked.CompareExchange(ref activeConnectionId, 0, id);
            }

            connection.CloseRaw();
            RaiseDisconnected(connection);
        }
    }

    private void ReadLoop(GameAgentConnection connection)
    {
        WsMessageAssembler assembler = new WsMessageAssembler(MaxFrameBytes, MaxMessageBytes);
        byte[] headerBuffer = new byte[14];

        while (IsRunning && connection.IsOpen)
        {
            if (!ReadExact(connection, headerBuffer, 0, 2))
            {
                GameAgentLog.VerboseLog("连接 #" + connection.Id + " 读帧头失败（空闲超时或对端关闭）");
                break;
            }

            int headerLength = WebSocketCodec.GetHeaderLength(headerBuffer[1]);
            if (headerLength > 2 && !ReadExact(connection, headerBuffer, 2, headerLength - 2))
            {
                break;
            }

            WsFrameHeader header;
            int closeCode;
            string error;
            WsParseStatus status = WebSocketCodec.TryReadFrameHeader(
                headerBuffer, 0, headerLength, MaxFrameBytes, out header, out closeCode, out error);

            if (status == WsParseStatus.NeedMore)
            {
                closeCode = WebSocketCodec.CloseProtocolError;
                error = "帧头长度计算不一致";
                status = WsParseStatus.Error;
            }

            if (status == WsParseStatus.Error)
            {
                GameAgentLog.Warn("连接 #" + connection.Id + " 协议错误（" + closeCode + "）: " + error);
                connection.Close((ushort)closeCode, error);
                break;
            }

            int payloadLength = (int)header.PayloadLength;
            byte[] payload = new byte[payloadLength];
            if (payloadLength > 0 && !ReadExact(connection, payload, 0, payloadLength))
            {
                break;
            }

            WebSocketCodec.UnmaskInPlace(payload, 0, payloadLength, header.MaskKey);

            byte[] message;
            WsOpcode opcode;
            int assembleCloseCode;
            string assembleError;
            WsAssembleStatus assembleStatus = assembler.Accept(
                header, payload, out message, out opcode, out assembleCloseCode, out assembleError);

            if (assembleStatus == WsAssembleStatus.Error)
            {
                GameAgentLog.Warn("连接 #" + connection.Id + " 重组错误（" + assembleCloseCode + "）: " + assembleError);
                connection.Close((ushort)assembleCloseCode, assembleError);
                break;
            }

            if (assembleStatus == WsAssembleStatus.Control)
            {
                if (opcode == WsOpcode.Ping)
                {
                    connection.SendFrame(WebSocketCodec.EncodeFrame(WsOpcode.Pong, message, true));
                }
                else if (opcode == WsOpcode.Close)
                {
                    ushort peerCode = WebSocketCodec.ParseCloseCode(message);
                    GameAgentLog.VerboseLog("连接 #" + connection.Id + " 对端关闭，code=" + peerCode);
                    connection.Close(WebSocketCodec.CloseNormal, null);
                    break;
                }

                continue;
            }

            if (assembleStatus != WsAssembleStatus.Message)
            {
                continue;
            }

            if (opcode != WsOpcode.Text)
            {
                GameAgentLog.Warn("连接 #" + connection.Id + " 只接受文本帧");
                connection.Close(WebSocketCodec.CloseUnsupportedData, "text frames only");
                break;
            }

            string text = Encoding.UTF8.GetString(message);
            RaiseMessage(connection, text);
        }
    }

    private static bool ReadHandshake(GameAgentConnection connection, out string text)
    {
        text = null;
        NetworkStream stream = connection.Stream;
        byte[] buffer = new byte[WebSocketCodec.MaxHandshakeBytes];
        int total = 0;

        while (total < buffer.Length)
        {
            int read;
            try
            {
                read = stream.Read(buffer, total, buffer.Length - total);
            }
            catch (IOException)
            {
                return false;
            }
            catch (ObjectDisposedException)
            {
                return false;
            }

            if (read <= 0)
            {
                return false;
            }

            total += read;

            int end = IndexOfHeaderEnd(buffer, total);
            if (end >= 0)
            {
                text = Encoding.ASCII.GetString(buffer, 0, end);
                return true;
            }
        }

        return false;
    }

    private static int IndexOfHeaderEnd(byte[] buffer, int count)
    {
        for (int i = 0; i + 3 < count; i++)
        {
            if (buffer[i] == 13 && buffer[i + 1] == 10 && buffer[i + 2] == 13 && buffer[i + 3] == 10)
            {
                return i + 4;
            }
        }

        return -1;
    }

    private static bool ReadExact(GameAgentConnection connection, byte[] buffer, int offset, int count)
    {
        NetworkStream stream = connection.Stream;
        int done = 0;
        while (done < count)
        {
            int read;
            try
            {
                read = stream.Read(buffer, offset + done, count - done);
            }
            catch (IOException)
            {
                return false;
            }
            catch (ObjectDisposedException)
            {
                return false;
            }

            if (read <= 0)
            {
                return false;
            }

            done += read;
        }

        return true;
    }

    private static void WriteRaw(GameAgentConnection connection, byte[] bytes)
    {
        connection.SendRaw(bytes);
    }

    private static string ReasonForStatus(int status)
    {
        switch (status)
        {
            case 403:
                return "Forbidden";
            case 405:
                return "Method Not Allowed";
            case 426:
                return "Upgrade Required";
            default:
                return "Bad Request";
        }
    }

    private void RaiseConnected(GameAgentConnection connection)
    {
        Action<GameAgentConnection> handler = OnConnected;
        if (handler == null)
        {
            return;
        }

        try
        {
            handler(connection);
        }
        catch (Exception e)
        {
            GameAgentLog.Error("OnConnected 处理异常: " + e);
        }
    }

    private void RaiseMessage(GameAgentConnection connection, string text)
    {
        Action<GameAgentConnection, string> handler = OnMessage;
        if (handler == null)
        {
            return;
        }

        try
        {
            handler(connection, text);
        }
        catch (Exception e)
        {
            GameAgentLog.Error("OnMessage 处理异常: " + e);
        }
    }

    private void RaiseDisconnected(GameAgentConnection connection)
    {
        Action<GameAgentConnection> handler = OnDisconnected;
        if (handler == null)
        {
            return;
        }

        try
        {
            handler(connection);
        }
        catch (Exception e)
        {
            GameAgentLog.Error("OnDisconnected 处理异常: " + e);
        }
    }
}
