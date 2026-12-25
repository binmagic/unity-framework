/**
 * [INPUT]: 依赖 System.Security.Cryptography(SHA1)、System.Text(严格 UTF-8 解码)、System.IO(MemoryStream)；不依赖 UnityEngine，可在任意线程调用
 * [OUTPUT]: 对外提供 WebSocketCodec（握手键计算、握手请求解析与校验、握手响应构造、帧头解析、掩码解码、帧编码、UTF-8 校验）与 WsMessageAssembler（分片重组 + 限长 + 控制帧分流）
 * [POS]: game-mcp 桥的最小 RFC6455 实现。全部为纯函数/无 IO 状态机，可单测；GameAgentServer 只做 socket IO，帧语义全部收敛在这里
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 背景：M0 实测 Unity 2022.3.62f3c1 的 Mono 4.0.30319 下 HttpListenerContext.AcceptWebSocketAsync 抛
 * NotImplementedException（IsWebSocketRequest 对合法 Upgrade 头也返回 false），故不走 HttpListener，
 * 改为 TcpListener + 本文件的手写实现。约束见 Tools/game-mcp/protocol/gap-v1.json 的 transport 段。
 */

using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Text;

/// <summary>RFC6455 操作码。</summary>
public enum WsOpcode : byte
{
    Continuation = 0x0,
    Text = 0x1,
    Binary = 0x2,
    Close = 0x8,
    Ping = 0x9,
    Pong = 0xA
}

/// <summary>帧头解析结果。</summary>
public struct WsFrameHeader
{
    public bool Fin;
    public bool Rsv1;
    public bool Rsv2;
    public bool Rsv3;
    public WsOpcode Opcode;
    public bool Masked;
    public ulong PayloadLength;

    /// <summary>帧头占用的字节数（含掩码键）。</summary>
    public int HeaderLength;

    /// <summary>客户端掩码键（4 字节），未掩码时为 null。</summary>
    public byte[] MaskKey;

    public bool IsControl
    {
        get { return ((byte)Opcode & 0x08) != 0; }
    }
}

/// <summary>帧头解析的三态结果。</summary>
public enum WsParseStatus
{
    /// <summary>解析成功。</summary>
    Ok,

    /// <summary>缓冲区字节不足，需要继续读。</summary>
    NeedMore,

    /// <summary>协议错误，closeCode 给出应回应的关闭码。</summary>
    Error
}

/// <summary>分片重组的三态结果。</summary>
public enum WsAssembleStatus
{
    /// <summary>数据帧分片未完成，继续等后续帧。</summary>
    NeedMore,

    /// <summary>一条完整消息就绪。</summary>
    Message,

    /// <summary>收到控制帧（Close / Ping / Pong），调用方自行处理。</summary>
    Control,

    /// <summary>协议错误或超限，closeCode 给出应回应的关闭码。</summary>
    Error
}

/// <summary>握手请求（已解析，未校验）。</summary>
public sealed class WsHandshakeRequest
{
    public string Method;
    public string Target;
    public string HttpVersion;

    private readonly Dictionary<string, string> headers =
        new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);

    public IDictionary<string, string> Headers
    {
        get { return headers; }
    }

    public void SetHeader(string name, string value)
    {
        headers[name] = value;
    }

    public string GetHeader(string name)
    {
        string value;
        return headers.TryGetValue(name, out value) ? value : null;
    }

    public bool HasHeader(string name)
    {
        return headers.ContainsKey(name);
    }
}

/// <summary>
/// 最小 RFC6455 编解码。全部方法无副作用、不碰 Unity API，可在任意线程调用。
/// </summary>
public static class WebSocketCodec
{
    public const string HandshakeGuid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";

    public const ushort CloseNormal = 1000;
    public const ushort CloseGoingAway = 1001;
    public const ushort CloseProtocolError = 1002;
    public const ushort CloseUnsupportedData = 1003;
    public const ushort CloseInvalidPayload = 1007;
    public const ushort ClosePolicyViolation = 1008;
    public const ushort CloseTooBig = 1009;
    public const ushort CloseInternalError = 1011;

    /// <summary>握手请求头上限，防止恶意大头部。</summary>
    public const int MaxHandshakeBytes = 8192;

    private static readonly UTF8Encoding StrictUtf8 = new UTF8Encoding(false, true);

    // ------------------------------------------------------------------
    // 握手
    // ------------------------------------------------------------------

    /// <summary>
    /// Sec-WebSocket-Accept = base64(SHA1(Sec-WebSocket-Key + GUID))。
    /// </summary>
    public static string ComputeAcceptKey(string secWebSocketKey)
    {
        if (secWebSocketKey == null)
        {
            throw new ArgumentNullException("secWebSocketKey");
        }

        byte[] input = Encoding.ASCII.GetBytes(secWebSocketKey.Trim() + HandshakeGuid);
        byte[] hash;
        using (SHA1 sha1 = SHA1.Create())
        {
            hash = sha1.ComputeHash(input);
        }

        return Convert.ToBase64String(hash);
    }

    /// <summary>构造 101 Switching Protocols 响应。</summary>
    public static byte[] BuildHandshakeResponse(string acceptKey)
    {
        string text =
            "HTTP/1.1 101 Switching Protocols\r\n" +
            "Upgrade: websocket\r\n" +
            "Connection: Upgrade\r\n" +
            "Sec-WebSocket-Accept: " + acceptKey + "\r\n" +
            "\r\n";
        return Encoding.ASCII.GetBytes(text);
    }

    /// <summary>构造握手失败时的 HTTP 错误响应（不带 body，保持最小实现）。</summary>
    public static byte[] BuildHandshakeErrorResponse(int statusCode, string reason)
    {
        string text =
            "HTTP/1.1 " + statusCode.ToString() + " " + (reason ?? "Bad Request") + "\r\n" +
            "Connection: close\r\n" +
            "Content-Length: 0\r\n" +
            "\r\n";
        return Encoding.ASCII.GetBytes(text);
    }

    /// <summary>
    /// 解析并校验握手请求。校验失败时 httpStatus 给出应回应的 HTTP 状态码。
    /// 校验项：GET / HTTP/1.1+ / Upgrade: websocket / Connection 含 upgrade /
    /// Sec-WebSocket-Version=13 / Sec-WebSocket-Key 为 16 字节 base64 / Origin 只允许本机。
    /// </summary>
    public static bool TryParseHandshakeRequest(
        string text,
        out WsHandshakeRequest request,
        out int httpStatus,
        out string error)
    {
        request = null;
        httpStatus = 400;
        error = null;

        if (string.IsNullOrEmpty(text))
        {
            error = "空请求";
            return false;
        }

        string[] lines = text.Split(new[] { "\r\n" }, StringSplitOptions.None);
        if (lines.Length == 0)
        {
            error = "缺少请求行";
            return false;
        }

        string[] parts = lines[0].Split(' ');
        if (parts.Length != 3)
        {
            error = "请求行格式错误: " + lines[0];
            return false;
        }

        WsHandshakeRequest parsed = new WsHandshakeRequest();
        parsed.Method = parts[0];
        parsed.Target = parts[1];
        parsed.HttpVersion = parts[2];

        for (int i = 1; i < lines.Length; i++)
        {
            string line = lines[i];
            if (line.Length == 0)
            {
                break;
            }

            int colon = line.IndexOf(':');
            if (colon <= 0)
            {
                continue;
            }

            string name = line.Substring(0, colon).Trim();
            string value = line.Substring(colon + 1).Trim();
            parsed.SetHeader(name, value);
        }

        request = parsed;

        if (!string.Equals(parsed.Method, "GET", StringComparison.Ordinal))
        {
            httpStatus = 405;
            error = "只接受 GET，实际 " + parsed.Method;
            return false;
        }

        if (!parsed.HttpVersion.StartsWith("HTTP/1.1", StringComparison.Ordinal))
        {
            error = "需要 HTTP/1.1，实际 " + parsed.HttpVersion;
            return false;
        }

        string upgrade = parsed.GetHeader("Upgrade");
        if (upgrade == null || upgrade.IndexOf("websocket", StringComparison.OrdinalIgnoreCase) < 0)
        {
            error = "缺少 Upgrade: websocket";
            return false;
        }

        string connection = parsed.GetHeader("Connection");
        if (connection == null || !HeaderContainsToken(connection, "upgrade"))
        {
            error = "缺少 Connection: Upgrade";
            return false;
        }

        string version = parsed.GetHeader("Sec-WebSocket-Version");
        if (version == null || version.Trim() != "13")
        {
            httpStatus = 426;
            error = "只支持 Sec-WebSocket-Version 13，实际 " + (version ?? "<缺失>");
            return false;
        }

        string key = parsed.GetHeader("Sec-WebSocket-Key");
        if (string.IsNullOrEmpty(key))
        {
            error = "缺少 Sec-WebSocket-Key";
            return false;
        }

        byte[] keyBytes;
        try
        {
            keyBytes = Convert.FromBase64String(key.Trim());
        }
        catch (FormatException)
        {
            error = "Sec-WebSocket-Key 不是合法 base64";
            return false;
        }

        if (keyBytes.Length != 16)
        {
            error = "Sec-WebSocket-Key 解码后须为 16 字节，实际 " + keyBytes.Length;
            return false;
        }

        // Origin 校验：允许缺省（Node ws 客户端默认不带），带则只允许本机回环。
        string origin = parsed.GetHeader("Origin");
        if (!string.IsNullOrEmpty(origin) && !IsAllowedOrigin(origin))
        {
            httpStatus = 403;
            error = "Origin 不被允许: " + origin;
            return false;
        }

        httpStatus = 101;
        return true;
    }

    /// <summary>Origin 只允许本机回环，避免浏览器页面跨站连上桥。</summary>
    public static bool IsAllowedOrigin(string origin)
    {
        if (string.IsNullOrEmpty(origin))
        {
            return true;
        }

        string lower = origin.Trim().ToLowerInvariant();
        return lower.StartsWith("http://127.0.0.1", StringComparison.Ordinal)
               || lower.StartsWith("http://localhost", StringComparison.Ordinal)
               || lower.StartsWith("https://127.0.0.1", StringComparison.Ordinal)
               || lower.StartsWith("https://localhost", StringComparison.Ordinal);
    }

    /// <summary>逗号分隔的 header 值里是否含指定 token（大小写不敏感）。</summary>
    public static bool HeaderContainsToken(string headerValue, string token)
    {
        if (string.IsNullOrEmpty(headerValue))
        {
            return false;
        }

        string[] tokens = headerValue.Split(',');
        for (int i = 0; i < tokens.Length; i++)
        {
            if (string.Equals(tokens[i].Trim(), token, StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }
        }

        return false;
    }

    // ------------------------------------------------------------------
    // 帧头解析
    // ------------------------------------------------------------------

    /// <summary>
    /// 解析帧头。缓冲区不足返回 NeedMore；协议错误返回 Error 并给出关闭码。
    /// 校验项：RSV 必须为 0、操作码合法、控制帧须 FIN 且载荷 ≤ 125、
    /// 客户端帧必须带掩码、长度编码须为最小形式、载荷不得超过 maxPayloadLength。
    /// </summary>
    public static WsParseStatus TryReadFrameHeader(
        byte[] buffer,
        int offset,
        int count,
        ulong maxPayloadLength,
        out WsFrameHeader header,
        out int closeCode,
        out string error)
    {
        header = default(WsFrameHeader);
        closeCode = 0;
        error = null;

        if (buffer == null || count < 2)
        {
            return WsParseStatus.NeedMore;
        }

        byte b0 = buffer[offset];
        byte b1 = buffer[offset + 1];

        bool fin = (b0 & 0x80) != 0;
        bool rsv1 = (b0 & 0x40) != 0;
        bool rsv2 = (b0 & 0x20) != 0;
        bool rsv3 = (b0 & 0x10) != 0;
        byte opcode = (byte)(b0 & 0x0F);
        bool masked = (b1 & 0x80) != 0;
        int len7 = b1 & 0x7F;

        if (rsv1 || rsv2 || rsv3)
        {
            closeCode = CloseProtocolError;
            error = "未协商扩展，RSV 必须为 0";
            return WsParseStatus.Error;
        }

        if (!IsValidOpcode(opcode))
        {
            closeCode = CloseProtocolError;
            error = "非法操作码 0x" + opcode.ToString("X1");
            return WsParseStatus.Error;
        }

        bool isControl = (opcode & 0x08) != 0;

        int headerLength = 2;
        ulong payloadLength;

        if (len7 < 126)
        {
            payloadLength = (ulong)len7;
        }
        else if (len7 == 126)
        {
            headerLength += 2;
            if (count < headerLength)
            {
                return WsParseStatus.NeedMore;
            }

            payloadLength = (ulong)((buffer[offset + 2] << 8) | buffer[offset + 3]);
            if (payloadLength < 126)
            {
                closeCode = CloseProtocolError;
                error = "长度未使用最小编码（16 位长度但值 < 126）";
                return WsParseStatus.Error;
            }
        }
        else
        {
            headerLength += 8;
            if (count < headerLength)
            {
                return WsParseStatus.NeedMore;
            }

            ulong value = 0;
            for (int i = 0; i < 8; i++)
            {
                value = (value << 8) | buffer[offset + 2 + i];
            }

            if ((value & 0x8000000000000000UL) != 0)
            {
                closeCode = CloseProtocolError;
                error = "64 位长度最高位必须为 0";
                return WsParseStatus.Error;
            }

            if (value < 65536)
            {
                closeCode = CloseProtocolError;
                error = "长度未使用最小编码（64 位长度但值 < 65536）";
                return WsParseStatus.Error;
            }

            payloadLength = value;
        }

        if (isControl)
        {
            if (!fin)
            {
                closeCode = CloseProtocolError;
                error = "控制帧不得分片";
                return WsParseStatus.Error;
            }

            if (payloadLength > 125)
            {
                closeCode = CloseProtocolError;
                error = "控制帧载荷不得超过 125 字节，实际 " + payloadLength;
                return WsParseStatus.Error;
            }
        }

        if (!masked)
        {
            closeCode = CloseProtocolError;
            error = "客户端帧必须带掩码";
            return WsParseStatus.Error;
        }

        headerLength += 4;
        if (count < headerLength)
        {
            return WsParseStatus.NeedMore;
        }

        if (payloadLength > maxPayloadLength)
        {
            closeCode = CloseTooBig;
            error = "单帧载荷 " + payloadLength + " 超过上限 " + maxPayloadLength;
            return WsParseStatus.Error;
        }

        byte[] maskKey = new byte[4];
        Buffer.BlockCopy(buffer, offset + headerLength - 4, maskKey, 0, 4);

        header = new WsFrameHeader
        {
            Fin = fin,
            Rsv1 = rsv1,
            Rsv2 = rsv2,
            Rsv3 = rsv3,
            Opcode = (WsOpcode)opcode,
            Masked = true,
            PayloadLength = payloadLength,
            HeaderLength = headerLength,
            MaskKey = maskKey
        };

        return WsParseStatus.Ok;
    }

    /// <summary>根据 b1 的低 7 位与掩码位算出帧头总长度（含掩码键），用于按需读取。</summary>
    public static int GetHeaderLength(byte b1)
    {
        int len7 = b1 & 0x7F;
        int headerLength = 2;
        if (len7 == 126)
        {
            headerLength += 2;
        }
        else if (len7 == 127)
        {
            headerLength += 8;
        }

        if ((b1 & 0x80) != 0)
        {
            headerLength += 4;
        }

        return headerLength;
    }

    public static bool IsValidOpcode(byte opcode)
    {
        switch (opcode)
        {
            case 0x0:
            case 0x1:
            case 0x2:
            case 0x8:
            case 0x9:
            case 0xA:
                return true;
            default:
                return false;
        }
    }

    // ------------------------------------------------------------------
    // 掩码与帧编码
    // ------------------------------------------------------------------

    /// <summary>就地解掩码。maskKey 为 null 时不做任何事。</summary>
    public static void UnmaskInPlace(byte[] payload, int offset, int count, byte[] maskKey)
    {
        if (payload == null || maskKey == null || count <= 0)
        {
            return;
        }

        for (int i = 0; i < count; i++)
        {
            payload[offset + i] ^= maskKey[i & 3];
        }
    }

    /// <summary>编码服务端帧（不带掩码，RFC 要求服务端帧不得掩码）。</summary>
    public static byte[] EncodeFrame(WsOpcode opcode, byte[] payload, bool fin)
    {
        int length = payload == null ? 0 : payload.Length;

        int headerLength = 2;
        if (length >= 126 && length <= ushort.MaxValue)
        {
            headerLength += 2;
        }
        else if (length > ushort.MaxValue)
        {
            headerLength += 8;
        }

        byte[] frame = new byte[headerLength + length];
        frame[0] = (byte)((fin ? 0x80 : 0x00) | ((byte)opcode & 0x0F));

        if (length < 126)
        {
            frame[1] = (byte)length;
        }
        else if (length <= ushort.MaxValue)
        {
            frame[1] = 126;
            frame[2] = (byte)((length >> 8) & 0xFF);
            frame[3] = (byte)(length & 0xFF);
        }
        else
        {
            frame[1] = 127;
            ulong value = (ulong)length;
            for (int i = 0; i < 8; i++)
            {
                frame[2 + i] = (byte)((value >> (56 - 8 * i)) & 0xFF);
            }
        }

        if (length > 0)
        {
            Buffer.BlockCopy(payload, 0, frame, headerLength, length);
        }

        return frame;
    }

    /// <summary>编码文本帧。</summary>
    public static byte[] EncodeTextFrame(string text)
    {
        return EncodeFrame(WsOpcode.Text, text == null ? null : Encoding.UTF8.GetBytes(text), true);
    }

    /// <summary>编码关闭帧。reason 超过 123 字节时按字符边界截断，避免产生非法 UTF-8。</summary>
    public static byte[] EncodeCloseFrame(ushort code, string reason)
    {
        byte[] reasonBytes = TrimUtf8(reason, 123);
        byte[] payload = new byte[2 + reasonBytes.Length];
        payload[0] = (byte)((code >> 8) & 0xFF);
        payload[1] = (byte)(code & 0xFF);
        if (reasonBytes.Length > 0)
        {
            Buffer.BlockCopy(reasonBytes, 0, payload, 2, reasonBytes.Length);
        }

        return EncodeFrame(WsOpcode.Close, payload, true);
    }

    /// <summary>解析关闭帧载荷，载荷不足 2 字节时返回 1005（无状态码）。</summary>
    public static ushort ParseCloseCode(byte[] payload)
    {
        if (payload == null || payload.Length < 2)
        {
            return 1005;
        }

        return (ushort)((payload[0] << 8) | payload[1]);
    }

    /// <summary>把字符串编码为 UTF-8 并按字符边界截断到 maxBytes 以内。</summary>
    public static byte[] TrimUtf8(string text, int maxBytes)
    {
        if (string.IsNullOrEmpty(text) || maxBytes <= 0)
        {
            return new byte[0];
        }

        byte[] bytes = Encoding.UTF8.GetBytes(text);
        if (bytes.Length <= maxBytes)
        {
            return bytes;
        }

        int chars = text.Length;
        while (chars > 0)
        {
            chars--;
            byte[] candidate = Encoding.UTF8.GetBytes(text.Substring(0, chars));
            if (candidate.Length <= maxBytes)
            {
                return candidate;
            }
        }

        return new byte[0];
    }

    /// <summary>严格 UTF-8 校验（非法序列返回 false，对应关闭码 1007）。</summary>
    public static bool IsValidUtf8(byte[] bytes)
    {
        if (bytes == null)
        {
            return true;
        }

        try
        {
            StrictUtf8.GetString(bytes);
            return true;
        }
        catch (DecoderFallbackException)
        {
            return false;
        }
        catch (ArgumentException)
        {
            return false;
        }
    }
}

/// <summary>
/// 分片重组与限长。控制帧（Close/Ping/Pong）不参与重组，直接透传给调用方。
/// 文本消息在重组完成时做严格 UTF-8 校验。
/// </summary>
public sealed class WsMessageAssembler
{
    private readonly int maxFrameBytes;
    private readonly int maxMessageBytes;

    private MemoryStream buffer;
    private bool fragmenting;
    private WsOpcode messageOpcode;

    public WsMessageAssembler(int maxFrameBytes, int maxMessageBytes)
    {
        this.maxFrameBytes = maxFrameBytes;
        this.maxMessageBytes = maxMessageBytes;
    }

    public bool IsFragmenting
    {
        get { return fragmenting; }
    }

    public void Reset()
    {
        fragmenting = false;
        messageOpcode = WsOpcode.Text;
        if (buffer != null)
        {
            buffer.SetLength(0);
        }
    }

    /// <summary>
    /// 送入一帧。返回 Message 时 message 为完整消息；返回 Control 时 message 为控制帧载荷。
    /// </summary>
    public WsAssembleStatus Accept(
        WsFrameHeader header,
        byte[] payload,
        out byte[] message,
        out WsOpcode opcode,
        out int closeCode,
        out string error)
    {
        message = null;
        opcode = header.Opcode;
        closeCode = 0;
        error = null;

        int payloadLength = payload == null ? 0 : payload.Length;

        if (header.IsControl)
        {
            message = payload ?? new byte[0];
            return WsAssembleStatus.Control;
        }

        if (payloadLength > maxFrameBytes)
        {
            closeCode = WebSocketCodec.CloseTooBig;
            error = "单帧载荷 " + payloadLength + " 超过上限 " + maxFrameBytes;
            return WsAssembleStatus.Error;
        }

        bool isContinuation = header.Opcode == WsOpcode.Continuation;

        if (!isContinuation)
        {
            if (fragmenting)
            {
                closeCode = WebSocketCodec.CloseProtocolError;
                error = "分片未完成时收到新的数据帧";
                return WsAssembleStatus.Error;
            }

            if (header.Opcode != WsOpcode.Text && header.Opcode != WsOpcode.Binary)
            {
                closeCode = WebSocketCodec.CloseProtocolError;
                error = "非法数据帧操作码 " + header.Opcode;
                return WsAssembleStatus.Error;
            }

            messageOpcode = header.Opcode;
            if (buffer == null)
            {
                buffer = new MemoryStream();
            }
            else
            {
                buffer.SetLength(0);
            }

            fragmenting = !header.Fin;
        }
        else
        {
            if (!fragmenting)
            {
                closeCode = WebSocketCodec.CloseProtocolError;
                error = "未开始分片却收到 continuation 帧";
                return WsAssembleStatus.Error;
            }

            if (header.Fin)
            {
                fragmenting = false;
            }
        }

        long total = (buffer == null ? 0 : buffer.Length) + payloadLength;
        if (total > maxMessageBytes)
        {
            closeCode = WebSocketCodec.CloseTooBig;
            error = "消息累计 " + total + " 超过上限 " + maxMessageBytes;
            return WsAssembleStatus.Error;
        }

        if (payloadLength > 0)
        {
            buffer.Write(payload, 0, payloadLength);
        }

        if (header.Fin)
        {
            fragmenting = false;
            byte[] full = buffer.ToArray();
            buffer.SetLength(0);

            if (messageOpcode == WsOpcode.Text && !WebSocketCodec.IsValidUtf8(full))
            {
                closeCode = WebSocketCodec.CloseInvalidPayload;
                error = "文本消息不是合法 UTF-8";
                return WsAssembleStatus.Error;
            }

            opcode = messageOpcode;
            message = full;
            return WsAssembleStatus.Message;
        }

        return WsAssembleStatus.NeedMore;
    }
}
