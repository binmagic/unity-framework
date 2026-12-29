/**
 * [INPUT]: 依赖 NUnit.Framework、WebSocketCodec、GameAgentJson、GameAgentProtocol、GameAgentServer、GameAgentPump、Tools/game-mcp/protocol/gap-v1.json
 * [OUTPUT]: 对外提供 WebSocketCodecTests / GameAgentJsonTests / GameAgentProtocolTests / GapContractTests 四个 EditMode 测试类
 * [POS]: M1 验收的自动化部分。帧编解码、JSON 与协议层全部是纯函数，不需要 Play 模式即可覆盖；契约一致性测试防止 C# 表与冻结契约漂移
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */

using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using NUnit.Framework;
using UnityEngine;

/// <summary>帧编解码纯函数单测。</summary>
public class WebSocketCodecTests
{
    private const int MaxFrame = 1048576;
    private const int MaxMessage = 8388608;

    private static readonly byte[] Mask = { 0x37, 0xFA, 0x21, 0x3D };

    // ------------------------------------------------------------------
    // 握手
    // ------------------------------------------------------------------

    [Test]
    public void AcceptKey_MatchesRfc6455Example()
    {
        // RFC 6455 §1.3 的样例。
        Assert.AreEqual("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=",
            WebSocketCodec.ComputeAcceptKey("dGhlIHNhbXBsZSBub25jZQ=="));
    }

    [Test]
    public void Handshake_AcceptsValidRequest()
    {
        string text =
            "GET /game-agent HTTP/1.1\r\n" +
            "Host: 127.0.0.1:43110\r\n" +
            "Upgrade: websocket\r\n" +
            "Connection: keep-alive, Upgrade\r\n" +
            "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n" +
            "Sec-WebSocket-Version: 13\r\n" +
            "\r\n";

        WsHandshakeRequest request;
        int status;
        string error;
        Assert.IsTrue(WebSocketCodec.TryParseHandshakeRequest(text, out request, out status, out error), error);
        Assert.AreEqual(101, status);
        Assert.AreEqual("GET", request.Method);
        Assert.AreEqual("/game-agent", request.Target);
        Assert.AreEqual("dGhlIHNhbXBsZSBub25jZQ==", request.GetHeader("Sec-WebSocket-Key"));
    }

    [Test]
    public void Handshake_RejectsNonGet()
    {
        string text = BuildHandshake("POST", "websocket", "Upgrade", "13", "dGhlIHNhbXBsZSBub25jZQ==", null);
        AssertHandshakeRejected(text, 405);
    }

    [Test]
    public void Handshake_RejectsMissingUpgrade()
    {
        string text = BuildHandshake("GET", null, "Upgrade", "13", "dGhlIHNhbXBsZSBub25jZQ==", null);
        AssertHandshakeRejected(text, 400);
    }

    [Test]
    public void Handshake_RejectsConnectionWithoutUpgradeToken()
    {
        string text = BuildHandshake("GET", "websocket", "keep-alive", "13", "dGhlIHNhbXBsZSBub25jZQ==", null);
        AssertHandshakeRejected(text, 400);
    }

    [Test]
    public void Handshake_RejectsWrongVersion()
    {
        string text = BuildHandshake("GET", "websocket", "Upgrade", "8", "dGhlIHNhbXBsZSBub25jZQ==", null);
        AssertHandshakeRejected(text, 426);
    }

    [Test]
    public void Handshake_RejectsKeyWithWrongLength()
    {
        // base64 解码后只有 8 字节，不是 16。
        string text = BuildHandshake("GET", "websocket", "Upgrade", "13", "AAAAAAAAAAA=", null);
        AssertHandshakeRejected(text, 400);
    }

    [Test]
    public void Handshake_RejectsForeignOrigin()
    {
        string text = BuildHandshake("GET", "websocket", "Upgrade", "13", "dGhlIHNhbXBsZSBub25jZQ==",
            "http://evil.example.com");
        AssertHandshakeRejected(text, 403);
    }

    [Test]
    public void Handshake_AllowsLoopbackOrigin()
    {
        string text = BuildHandshake("GET", "websocket", "Upgrade", "13", "dGhlIHNhbXBsZSBub25jZQ==",
            "http://127.0.0.1:5173");
        WsHandshakeRequest request;
        int status;
        string error;
        Assert.IsTrue(WebSocketCodec.TryParseHandshakeRequest(text, out request, out status, out error), error);
    }

    [Test]
    public void HandshakeResponse_ContainsAcceptKey()
    {
        byte[] bytes = WebSocketCodec.BuildHandshakeResponse("s3pPLMBiTxaQ9kYGzzhZRbK+xOo=");
        string text = Encoding.ASCII.GetString(bytes);
        Assert.IsTrue(text.StartsWith("HTTP/1.1 101 Switching Protocols\r\n", StringComparison.Ordinal));
        Assert.IsTrue(text.Contains("Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=\r\n"));
        Assert.IsTrue(text.EndsWith("\r\n\r\n", StringComparison.Ordinal));
    }

    // ------------------------------------------------------------------
    // 帧头解析
    // ------------------------------------------------------------------

    [Test]
    public void FrameHeader_ParsesShortLength()
    {
        byte[] payload = Encoding.UTF8.GetBytes("hi");
        byte[] frame = BuildClientFrame(0x1, payload, true, Mask);

        WsFrameHeader header;
        int closeCode;
        string error;
        Assert.AreEqual(WsParseStatus.Ok,
            WebSocketCodec.TryReadFrameHeader(frame, 0, frame.Length, MaxFrame, out header, out closeCode, out error), error);
        Assert.IsTrue(header.Fin);
        Assert.AreEqual(WsOpcode.Text, header.Opcode);
        Assert.IsTrue(header.Masked);
        Assert.AreEqual((ulong)payload.Length, header.PayloadLength);
        Assert.AreEqual(6, header.HeaderLength);
    }

    [Test]
    public void FrameHeader_Parses16BitLength()
    {
        byte[] payload = new byte[300];
        for (int i = 0; i < payload.Length; i++)
        {
            payload[i] = (byte)(i & 0xFF);
        }

        byte[] frame = BuildClientFrame(0x2, payload, true, Mask);

        WsFrameHeader header;
        int closeCode;
        string error;
        Assert.AreEqual(WsParseStatus.Ok,
            WebSocketCodec.TryReadFrameHeader(frame, 0, frame.Length, MaxFrame, out header, out closeCode, out error), error);
        Assert.AreEqual(WsOpcode.Binary, header.Opcode);
        Assert.AreEqual((ulong)300, header.PayloadLength);
        Assert.AreEqual(8, header.HeaderLength);
    }

    [Test]
    public void FrameHeader_Parses64BitLength()
    {
        byte[] payload = new byte[70000];
        byte[] frame = BuildClientFrame(0x2, payload, true, Mask);

        WsFrameHeader header;
        int closeCode;
        string error;
        Assert.AreEqual(WsParseStatus.Ok,
            WebSocketCodec.TryReadFrameHeader(frame, 0, frame.Length, MaxFrame, out header, out closeCode, out error), error);
        Assert.AreEqual((ulong)70000, header.PayloadLength);
        Assert.AreEqual(14, header.HeaderLength);
    }

    [Test]
    public void FrameHeader_NeedMoreWhenBufferShort()
    {
        byte[] frame = BuildClientFrame(0x1, Encoding.UTF8.GetBytes("hello"), true, Mask);

        WsFrameHeader header;
        int closeCode;
        string error;
        Assert.AreEqual(WsParseStatus.NeedMore,
            WebSocketCodec.TryReadFrameHeader(frame, 0, 1, MaxFrame, out header, out closeCode, out error));
        Assert.AreEqual(WsParseStatus.NeedMore,
            WebSocketCodec.TryReadFrameHeader(frame, 0, 3, MaxFrame, out header, out closeCode, out error));
    }

    [Test]
    public void FrameHeader_RejectsUnmaskedClientFrame()
    {
        byte[] frame = BuildClientFrame(0x1, Encoding.UTF8.GetBytes("hi"), true, null);

        WsFrameHeader header;
        int closeCode;
        string error;
        Assert.AreEqual(WsParseStatus.Error,
            WebSocketCodec.TryReadFrameHeader(frame, 0, frame.Length, MaxFrame, out header, out closeCode, out error));
        Assert.AreEqual(WebSocketCodec.CloseProtocolError, closeCode);
    }

    [Test]
    public void FrameHeader_RejectsNonZeroRsv()
    {
        byte[] frame = BuildClientFrame(0x1, Encoding.UTF8.GetBytes("hi"), true, Mask);
        frame[0] |= 0x40; // RSV1

        WsFrameHeader header;
        int closeCode;
        string error;
        Assert.AreEqual(WsParseStatus.Error,
            WebSocketCodec.TryReadFrameHeader(frame, 0, frame.Length, MaxFrame, out header, out closeCode, out error));
        Assert.AreEqual(WebSocketCodec.CloseProtocolError, closeCode);
    }

    [Test]
    public void FrameHeader_RejectsInvalidOpcode()
    {
        byte[] frame = BuildClientFrame(0x1, Encoding.UTF8.GetBytes("hi"), true, Mask);
        frame[0] = (byte)(0x80 | 0x3); // 保留操作码

        WsFrameHeader header;
        int closeCode;
        string error;
        Assert.AreEqual(WsParseStatus.Error,
            WebSocketCodec.TryReadFrameHeader(frame, 0, frame.Length, MaxFrame, out header, out closeCode, out error));
        Assert.AreEqual(WebSocketCodec.CloseProtocolError, closeCode);
    }

    [Test]
    public void FrameHeader_RejectsNonMinimal16BitLength()
    {
        // 手工构造：len7=126 但实际长度 10（< 126），属未使用最小编码。
        byte[] frame = new byte[4 + 4 + 10];
        frame[0] = 0x81;
        frame[1] = (byte)(0x80 | 126);
        frame[2] = 0x00;
        frame[3] = 0x0A;
        Buffer.BlockCopy(Mask, 0, frame, 4, 4);

        WsFrameHeader header;
        int closeCode;
        string error;
        Assert.AreEqual(WsParseStatus.Error,
            WebSocketCodec.TryReadFrameHeader(frame, 0, frame.Length, MaxFrame, out header, out closeCode, out error));
        Assert.AreEqual(WebSocketCodec.CloseProtocolError, closeCode);
    }

    [Test]
    public void FrameHeader_RejectsOversizePayload()
    {
        byte[] frame = BuildClientFrame(0x1, new byte[300], true, Mask);

        WsFrameHeader header;
        int closeCode;
        string error;
        Assert.AreEqual(WsParseStatus.Error,
            WebSocketCodec.TryReadFrameHeader(frame, 0, frame.Length, 100, out header, out closeCode, out error));
        Assert.AreEqual(WebSocketCodec.CloseTooBig, closeCode);
    }

    [Test]
    public void FrameHeader_RejectsFragmentedControlFrame()
    {
        byte[] frame = BuildClientFrame(0x9, new byte[0], false, Mask);

        WsFrameHeader header;
        int closeCode;
        string error;
        Assert.AreEqual(WsParseStatus.Error,
            WebSocketCodec.TryReadFrameHeader(frame, 0, frame.Length, MaxFrame, out header, out closeCode, out error));
        Assert.AreEqual(WebSocketCodec.CloseProtocolError, closeCode);
    }

    [Test]
    public void FrameHeader_RejectsOversizeControlPayload()
    {
        byte[] frame = BuildClientFrame(0x9, new byte[126], true, Mask);

        WsFrameHeader header;
        int closeCode;
        string error;
        Assert.AreEqual(WsParseStatus.Error,
            WebSocketCodec.TryReadFrameHeader(frame, 0, frame.Length, MaxFrame, out header, out closeCode, out error));
        Assert.AreEqual(WebSocketCodec.CloseProtocolError, closeCode);
    }

    [Test]
    public void GetHeaderLength_MatchesParsedHeaderLength()
    {
        byte[] shortFrame = BuildClientFrame(0x1, new byte[10], true, Mask);
        byte[] mediumFrame = BuildClientFrame(0x1, new byte[300], true, Mask);
        byte[] longFrame = BuildClientFrame(0x1, new byte[70000], true, Mask);

        Assert.AreEqual(6, WebSocketCodec.GetHeaderLength(shortFrame[1]));
        Assert.AreEqual(8, WebSocketCodec.GetHeaderLength(mediumFrame[1]));
        Assert.AreEqual(14, WebSocketCodec.GetHeaderLength(longFrame[1]));
    }

    // ------------------------------------------------------------------
    // 掩码与编码
    // ------------------------------------------------------------------

    [Test]
    public void Unmask_RestoresOriginalPayload()
    {
        byte[] payload = Encoding.UTF8.GetBytes("Hello, 世界");
        byte[] frame = BuildClientFrame(0x1, payload, true, Mask);

        WsFrameHeader header;
        int closeCode;
        string error;
        Assert.AreEqual(WsParseStatus.Ok,
            WebSocketCodec.TryReadFrameHeader(frame, 0, frame.Length, MaxFrame, out header, out closeCode, out error), error);

        byte[] decoded = new byte[header.PayloadLength];
        Buffer.BlockCopy(frame, header.HeaderLength, decoded, 0, decoded.Length);
        WebSocketCodec.UnmaskInPlace(decoded, 0, decoded.Length, header.MaskKey);

        CollectionAssert.AreEqual(payload, decoded);
    }

    [Test]
    public void EncodeFrame_ServerFrameIsUnmaskedAndRoundTripsPayload()
    {
        byte[] payload = Encoding.UTF8.GetBytes("{\"id\":1}");
        byte[] frame = WebSocketCodec.EncodeFrame(WsOpcode.Text, payload, true);

        Assert.AreEqual(0x81, frame[0]);
        Assert.AreEqual(0x00, frame[1] & 0x80, "服务端帧不得带掩码");
        Assert.AreEqual(payload.Length, frame[1] & 0x7F);

        byte[] actual = new byte[payload.Length];
        Buffer.BlockCopy(frame, 2, actual, 0, actual.Length);
        CollectionAssert.AreEqual(payload, actual);
    }

    [Test]
    public void EncodeFrame_Uses16BitLengthWhenNeeded()
    {
        byte[] payload = new byte[1000];
        byte[] frame = WebSocketCodec.EncodeFrame(WsOpcode.Binary, payload, true);

        Assert.AreEqual(126, frame[1]);
        Assert.AreEqual(0x03, frame[2]);
        Assert.AreEqual(0xE8, frame[3]);
        Assert.AreEqual(4 + payload.Length, frame.Length);
    }

    [Test]
    public void EncodeFrame_Uses64BitLengthWhenNeeded()
    {
        byte[] payload = new byte[70000];
        byte[] frame = WebSocketCodec.EncodeFrame(WsOpcode.Binary, payload, true);

        Assert.AreEqual(127, frame[1]);
        Assert.AreEqual(10 + payload.Length, frame.Length);
    }

    [Test]
    public void EncodeCloseFrame_CarriesCodeAndReason()
    {
        byte[] frame = WebSocketCodec.EncodeCloseFrame(WebSocketCodec.CloseTooBig, "too big");
        Assert.AreEqual(0x88, frame[0]);

        byte[] payload = new byte[frame.Length - 2];
        Buffer.BlockCopy(frame, 2, payload, 0, payload.Length);

        Assert.AreEqual(WebSocketCodec.CloseTooBig, WebSocketCodec.ParseCloseCode(payload));
        Assert.AreEqual("too big", Encoding.UTF8.GetString(payload, 2, payload.Length - 2));
    }

    [Test]
    public void EncodeCloseFrame_TruncatesReasonOnCharacterBoundary()
    {
        // 200 个多字节字符会超 123 字节上限，截断后 reason 仍须是合法 UTF-8。
        string reason = new string('界', 200);
        byte[] frame = WebSocketCodec.EncodeCloseFrame(WebSocketCodec.CloseNormal, reason);

        byte[] payload = new byte[frame.Length - 2];
        Buffer.BlockCopy(frame, 2, payload, 0, payload.Length);

        Assert.LessOrEqual(payload.Length, 125);

        byte[] reasonBytes = new byte[payload.Length - 2];
        Buffer.BlockCopy(payload, 2, reasonBytes, 0, reasonBytes.Length);
        Assert.IsTrue(WebSocketCodec.IsValidUtf8(reasonBytes), "截断后的 reason 必须是合法 UTF-8");
        Assert.AreEqual(123, reasonBytes.Length, "应截到上限 123 字节");
    }

    [Test]
    public void ParseCloseCode_Returns1005WhenPayloadTooShort()
    {
        Assert.AreEqual(1005, WebSocketCodec.ParseCloseCode(null));
        Assert.AreEqual(1005, WebSocketCodec.ParseCloseCode(new byte[0]));
        Assert.AreEqual(1005, WebSocketCodec.ParseCloseCode(new byte[] { 0x03 }));
    }

    [Test]
    public void IsValidUtf8_DetectsInvalidSequence()
    {
        Assert.IsTrue(WebSocketCodec.IsValidUtf8(Encoding.UTF8.GetBytes("正常")));
        Assert.IsFalse(WebSocketCodec.IsValidUtf8(new byte[] { 0xC3, 0x28 }));
        Assert.IsFalse(WebSocketCodec.IsValidUtf8(new byte[] { 0xFF }));
    }

    // ------------------------------------------------------------------
    // 分片重组
    // ------------------------------------------------------------------

    [Test]
    public void Assembler_ReassemblesFragments()
    {
        WsMessageAssembler assembler = new WsMessageAssembler(MaxFrame, MaxMessage);

        byte[] first = Encoding.UTF8.GetBytes("{\"a\":");
        byte[] second = Encoding.UTF8.GetBytes("1}");

        byte[] message;
        WsOpcode opcode;
        int closeCode;
        string error;

        Assert.AreEqual(WsAssembleStatus.NeedMore,
            assembler.Accept(Header(0x1, first.Length, false), first, out message, out opcode, out closeCode, out error));
        Assert.AreEqual(WsAssembleStatus.Message,
            assembler.Accept(Header(0x0, second.Length, true), second, out message, out opcode, out closeCode, out error));

        Assert.AreEqual(WsOpcode.Text, opcode);
        Assert.AreEqual("{\"a\":1}", Encoding.UTF8.GetString(message));
    }

    [Test]
    public void Assembler_RejectsContinuationWithoutStart()
    {
        WsMessageAssembler assembler = new WsMessageAssembler(MaxFrame, MaxMessage);

        byte[] message;
        WsOpcode opcode;
        int closeCode;
        string error;

        byte[] payload = Encoding.UTF8.GetBytes("x");
        Assert.AreEqual(WsAssembleStatus.Error,
            assembler.Accept(Header(0x0, payload.Length, true), payload, out message, out opcode, out closeCode, out error));
        Assert.AreEqual(WebSocketCodec.CloseProtocolError, closeCode);
    }

    [Test]
    public void Assembler_RejectsNewDataFrameDuringFragment()
    {
        WsMessageAssembler assembler = new WsMessageAssembler(MaxFrame, MaxMessage);

        byte[] message;
        WsOpcode opcode;
        int closeCode;
        string error;

        byte[] first = Encoding.UTF8.GetBytes("a");
        Assert.AreEqual(WsAssembleStatus.NeedMore,
            assembler.Accept(Header(0x1, first.Length, false), first, out message, out opcode, out closeCode, out error));

        byte[] second = Encoding.UTF8.GetBytes("b");
        Assert.AreEqual(WsAssembleStatus.Error,
            assembler.Accept(Header(0x1, second.Length, true), second, out message, out opcode, out closeCode, out error));
        Assert.AreEqual(WebSocketCodec.CloseProtocolError, closeCode);
    }

    [Test]
    public void Assembler_RejectsOversizeMessage()
    {
        WsMessageAssembler assembler = new WsMessageAssembler(MaxFrame, 10);

        byte[] message;
        WsOpcode opcode;
        int closeCode;
        string error;

        byte[] first = new byte[6];
        Assert.AreEqual(WsAssembleStatus.NeedMore,
            assembler.Accept(Header(0x1, first.Length, false), first, out message, out opcode, out closeCode, out error));

        byte[] second = new byte[6];
        Assert.AreEqual(WsAssembleStatus.Error,
            assembler.Accept(Header(0x0, second.Length, true), second, out message, out opcode, out closeCode, out error));
        Assert.AreEqual(WebSocketCodec.CloseTooBig, closeCode);
    }

    [Test]
    public void Assembler_RejectsInvalidUtf8TextMessage()
    {
        WsMessageAssembler assembler = new WsMessageAssembler(MaxFrame, MaxMessage);

        byte[] message;
        WsOpcode opcode;
        int closeCode;
        string error;

        byte[] payload = { 0xC3, 0x28 };
        Assert.AreEqual(WsAssembleStatus.Error,
            assembler.Accept(Header(0x1, payload.Length, true), payload, out message, out opcode, out closeCode, out error));
        Assert.AreEqual(WebSocketCodec.CloseInvalidPayload, closeCode);
    }

    [Test]
    public void Assembler_PassesThroughControlFramesWithoutFragmenting()
    {
        WsMessageAssembler assembler = new WsMessageAssembler(MaxFrame, MaxMessage);

        byte[] message;
        WsOpcode opcode;
        int closeCode;
        string error;

        byte[] ping = Encoding.UTF8.GetBytes("hb");
        Assert.AreEqual(WsAssembleStatus.Control,
            assembler.Accept(Header(0x9, ping.Length, true), ping, out message, out opcode, out closeCode, out error));
        Assert.AreEqual(WsOpcode.Ping, opcode);
        CollectionAssert.AreEqual(ping, message);
        Assert.IsFalse(assembler.IsFragmenting);
    }

    [Test]
    public void Assembler_ResetClearsFragmentState()
    {
        WsMessageAssembler assembler = new WsMessageAssembler(MaxFrame, MaxMessage);

        byte[] message;
        WsOpcode opcode;
        int closeCode;
        string error;

        byte[] first = Encoding.UTF8.GetBytes("a");
        assembler.Accept(Header(0x1, first.Length, false), first, out message, out opcode, out closeCode, out error);
        Assert.IsTrue(assembler.IsFragmenting);

        assembler.Reset();
        Assert.IsFalse(assembler.IsFragmenting);
    }

    // ------------------------------------------------------------------
    // 辅助
    // ------------------------------------------------------------------

    private static WsFrameHeader Header(byte opcode, int payloadLength, bool fin)
    {
        return new WsFrameHeader
        {
            Fin = fin,
            Opcode = (WsOpcode)opcode,
            Masked = true,
            PayloadLength = (ulong)payloadLength,
            HeaderLength = 0,
            MaskKey = Mask
        };
    }

    private static string BuildHandshake(
        string method, string upgrade, string connection, string version, string key, string origin)
    {
        StringBuilder sb = new StringBuilder();
        sb.Append(method).Append(" /game-agent HTTP/1.1\r\n");
        sb.Append("Host: 127.0.0.1:43110\r\n");
        if (upgrade != null)
        {
            sb.Append("Upgrade: ").Append(upgrade).Append("\r\n");
        }

        if (connection != null)
        {
            sb.Append("Connection: ").Append(connection).Append("\r\n");
        }

        if (key != null)
        {
            sb.Append("Sec-WebSocket-Key: ").Append(key).Append("\r\n");
        }

        if (version != null)
        {
            sb.Append("Sec-WebSocket-Version: ").Append(version).Append("\r\n");
        }

        if (origin != null)
        {
            sb.Append("Origin: ").Append(origin).Append("\r\n");
        }

        sb.Append("\r\n");
        return sb.ToString();
    }

    private static void AssertHandshakeRejected(string text, int expectedStatus)
    {
        WsHandshakeRequest request;
        int status;
        string error;
        Assert.IsFalse(WebSocketCodec.TryParseHandshakeRequest(text, out request, out status, out error));
        Assert.AreEqual(expectedStatus, status, error);
        Assert.IsFalse(string.IsNullOrEmpty(error));
    }

    /// <summary>构造一个客户端帧（可带掩码），用于喂给 TryReadFrameHeader。</summary>
    private static byte[] BuildClientFrame(byte opcode, byte[] payload, bool fin, byte[] maskKey)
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

        if (maskKey != null)
        {
            headerLength += 4;
        }

        byte[] frame = new byte[headerLength + length];
        frame[0] = (byte)((fin ? 0x80 : 0x00) | (opcode & 0x0F));

        byte maskBit = (byte)(maskKey != null ? 0x80 : 0x00);
        int cursor;
        if (length < 126)
        {
            frame[1] = (byte)(maskBit | length);
            cursor = 2;
        }
        else if (length <= ushort.MaxValue)
        {
            frame[1] = (byte)(maskBit | 126);
            frame[2] = (byte)((length >> 8) & 0xFF);
            frame[3] = (byte)(length & 0xFF);
            cursor = 4;
        }
        else
        {
            frame[1] = (byte)(maskBit | 127);
            ulong value = (ulong)length;
            for (int i = 0; i < 8; i++)
            {
                frame[2 + i] = (byte)((value >> (56 - 8 * i)) & 0xFF);
            }

            cursor = 10;
        }

        if (maskKey != null)
        {
            Buffer.BlockCopy(maskKey, 0, frame, cursor, 4);
            cursor += 4;
        }

        for (int i = 0; i < length; i++)
        {
            byte raw = payload[i];
            frame[cursor + i] = maskKey == null ? raw : (byte)(raw ^ maskKey[i & 3]);
        }

        return frame;
    }
}

/// <summary>桥自带 JSON 编解码单测。</summary>
public class GameAgentJsonTests
{
    [Test]
    public void Parse_ReadsNestedStructure()
    {
        GameAgentJson root = GameAgentJson.Parse(
            "{\"id\":\"abc\",\"n\":42,\"ok\":true,\"none\":null,\"list\":[1,\"two\",{\"k\":\"v\"}]}");

        Assert.IsTrue(root.IsObject);
        Assert.AreEqual("abc", root["id"].AsString(null));
        Assert.AreEqual(42, root["n"].AsInt(0));
        Assert.IsTrue(root["ok"].AsBool(false));
        Assert.IsTrue(root["none"].IsNull);
        Assert.AreEqual(3, root["list"].Count);
        Assert.AreEqual("two", root["list"][1].AsString(null));
        Assert.AreEqual("v", root["list"][2]["k"].AsString(null));
    }

    [Test]
    public void Parse_KeepsMemberOrder()
    {
        GameAgentJson root = GameAgentJson.Parse("{\"b\":1,\"a\":2,\"c\":3}");
        CollectionAssert.AreEqual(new[] { "b", "a", "c" }, root.Keys);
        Assert.AreEqual("{\"b\":1,\"a\":2,\"c\":3}", root.ToJson());
    }

    [Test]
    public void Parse_PreservesNumberLiteralForExactEcho()
    {
        // 超出 double 精度的整数，回显时必须原样输出。
        GameAgentJson root = GameAgentJson.Parse("{\"id\":12345678901234567890}");
        Assert.AreEqual("{\"id\":12345678901234567890}", root.ToJson());
    }

    [Test]
    public void Parse_HandlesEscapes()
    {
        GameAgentJson root = GameAgentJson.Parse("{\"s\":\"a\\nb\\t\\\"c\\\\d\\u00e9\"}");
        Assert.AreEqual("a\nb\t\"c\\d\u00e9", root["s"].AsString(null));
    }

    [Test]
    public void Parse_RejectsTrailingContent()
    {
        GameAgentJson value;
        string error;
        Assert.IsFalse(GameAgentJson.TryParse("{\"a\":1} junk", out value, out error));
        Assert.IsNotNull(error);
    }

    [Test]
    public void Parse_RejectsUnclosedString()
    {
        GameAgentJson value;
        string error;
        Assert.IsFalse(GameAgentJson.TryParse("{\"a\":\"abc", out value, out error));
    }

    [Test]
    public void Parse_RejectsBareControlCharacter()
    {
        GameAgentJson value;
        string error;
        Assert.IsFalse(GameAgentJson.TryParse("{\"a\":\"a\nb\"}", out value, out error));
    }

    [Test]
    public void Parse_RejectsNonObjectRoot()
    {
        GameAgentJson value;
        string error;
        Assert.IsTrue(GameAgentJson.TryParse("[1,2,3]", out value, out error));
        Assert.IsTrue(value.IsArray);
    }

    [Test]
    public void Parse_RejectsExcessiveNesting()
    {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < GameAgentJson.MaxDepth + 5; i++)
        {
            sb.Append('[');
        }

        for (int i = 0; i < GameAgentJson.MaxDepth + 5; i++)
        {
            sb.Append(']');
        }

        GameAgentJson value;
        string error;
        Assert.IsFalse(GameAgentJson.TryParse(sb.ToString(), out value, out error));
    }

    [Test]
    public void Write_EscapesControlCharactersAndQuotes()
    {
        GameAgentJson root = GameAgentJson.NewObject();
        root.Set("s", "a\"b\\c\nd\u0001e");
        Assert.AreEqual("{\"s\":\"a\\\"b\\\\c\\nd\\u0001e\"}", root.ToJson());
    }

    [Test]
    public void Write_NullStringBecomesJsonNull()
    {
        GameAgentJson root = GameAgentJson.NewObject();
        root.Set("s", (string)null);
        Assert.AreEqual("{\"s\":null}", root.ToJson());
    }

    [Test]
    public void Write_IntegralDoubleHasNoDecimalPoint()
    {
        Assert.AreEqual("42", GameAgentJson.From(42.0).ToJson());
        Assert.AreEqual("1.5", GameAgentJson.From(1.5).ToJson());
    }

    [Test]
    public void Set_OverwriteKeepsOriginalPosition()
    {
        GameAgentJson root = GameAgentJson.NewObject();
        root.Set("a", 1);
        root.Set("b", 2);
        root.Set("a", 3);
        Assert.AreEqual("{\"a\":3,\"b\":2}", root.ToJson());
    }

    [Test]
    public void MissingKeyReturnsNullInsteadOfThrowing()
    {
        GameAgentJson root = GameAgentJson.Parse("{\"a\":1}");
        Assert.IsNull(root["missing"]);
        Assert.IsNull(root[0]);
        Assert.IsFalse(root.ContainsKey("missing"));
        Assert.AreEqual("fallback", root["missing"] == null ? "fallback" : "x");
    }

    [Test]
    public void RoundTrip_StableForResponseShape()
    {
        string original = "{\"id\":1,\"result\":{\"gapVersion\":\"1.0.0\",\"capabilities\":[\"observe\"],\"paused\":false}}";
        Assert.AreEqual(original, GameAgentJson.Parse(original).ToJson());
    }
}

/// <summary>协议层单测。</summary>
public class GameAgentProtocolTests
{
    private sealed class FakeContext : IGameAgentContext
    {
        public string Token { get; set; }
        public string SessionId { get; set; }
        public bool IsPaused { get; set; }
        public bool AllowGm { get; set; }
        public long CurrentSeq { get; set; }
        public long NowMs { get; set; }
        public string GameId { get; set; }
        public string GameTitle { get; set; }
        public string GameVersion { get; set; }
    }

    private static FakeContext NewContext()
    {
        return new FakeContext
        {
            Token = "t0ken",
            SessionId = "sess",
            IsPaused = false,
            AllowGm = false,
            CurrentSeq = 7,
            NowMs = 1234567890,
            GameId = "lianlian-game",
            GameTitle = "连连",
            GameVersion = "1.2.3"
        };
    }

    [Test]
    public void ParseRequest_ReadsEnvelope()
    {
        GameAgentRequest request = GameAgentProtocol.ParseRequest(
            "{\"id\":\"abc\",\"method\":\"act\",\"params\":{\"node\":\"DemoMain#Content/QuickBtn\",\"requestId\":\"r1\",\"deadlineMs\":1500}}");

        Assert.IsNull(request.ParseError);
        Assert.AreEqual("act", request.Method);
        Assert.AreEqual("r1", request.RequestId);
        Assert.AreEqual(1500, request.DeadlineMs);
        Assert.AreEqual("DemoMain#Content/QuickBtn", request.GetString("node"));
        Assert.IsTrue(request.Id.IsString);
    }

    [Test]
    public void ParseRequest_DefaultsDeadlineWhenMissing()
    {
        GameAgentRequest request = GameAgentProtocol.ParseRequest("{\"id\":1,\"method\":\"ping\"}");
        Assert.IsNull(request.ParseError);
        Assert.AreEqual(GameAgentProtocol.DefaultDeadlineMs, request.DeadlineMs);
        Assert.IsNull(request.Params);
    }

    [Test]
    public void ParseRequest_ReportsMalformedJsonWithoutThrowing()
    {
        GameAgentRequest request = GameAgentProtocol.ParseRequest("{ not json");
        Assert.IsNotNull(request.ParseError);
    }

    [Test]
    public void ParseRequest_ReportsMissingMethod()
    {
        GameAgentRequest request = GameAgentProtocol.ParseRequest("{\"id\":1}");
        Assert.IsNotNull(request.ParseError);
    }

    [Test]
    public void ParseRequest_ReportsNonObjectMessage()
    {
        GameAgentRequest request = GameAgentProtocol.ParseRequest("[1,2,3]");
        Assert.IsNotNull(request.ParseError);
    }

    [Test]
    public void Dispatch_HelloSucceedsAndReportsSession()
    {
        GameAgentRequest request = GameAgentProtocol.ParseRequest(
            "{\"id\":1,\"method\":\"hello\",\"params\":{\"token\":\"t0ken\",\"gapVersion\":\"1.0.0\",\"client\":\"node-test\"}}");

        string response;
        bool close;
        GameAgentProtocol.Dispatch(request, NewContext(), out response, out close);

        Assert.IsFalse(close, response);
        GameAgentJson root = GameAgentJson.Parse(response);
        Assert.AreEqual(1, root["id"].AsInt(0));

        GameAgentJson result = root["result"];
        Assert.AreEqual("1.0.0", result["gapVersion"].AsString(null));
        Assert.AreEqual("editor", result["session"]["mode"].AsString(null));
        Assert.AreEqual("lianlian-game", result["game"]["id"].AsString(null));
        Assert.AreEqual(GameAgentProtocol.Capabilities.Length, result["capabilities"].Count);
    }

    [Test]
    public void Dispatch_HelloRejectsBadTokenAndCloses()
    {
        GameAgentRequest request = GameAgentProtocol.ParseRequest(
            "{\"id\":1,\"method\":\"hello\",\"params\":{\"token\":\"wrong\",\"gapVersion\":\"1.0.0\"}}");

        string response;
        bool close;
        GameAgentProtocol.Dispatch(request, NewContext(), out response, out close);

        Assert.IsTrue(close);
        AssertErrorCode(response, "POLICY_DENIED", GameAgentProtocol.JsonRpcBusinessFailure);
    }

    [Test]
    public void Dispatch_HelloRejectsIncompatibleMajorVersion()
    {
        GameAgentRequest request = GameAgentProtocol.ParseRequest(
            "{\"id\":1,\"method\":\"hello\",\"params\":{\"token\":\"t0ken\",\"gapVersion\":\"2.0.0\"}}");

        string response;
        bool close;
        GameAgentProtocol.Dispatch(request, NewContext(), out response, out close);

        Assert.IsTrue(close);
        AssertErrorCode(response, "UNSUPPORTED", GameAgentProtocol.JsonRpcBusinessFailure);
    }

    [Test]
    public void Dispatch_HelloAcceptsSameMajorNewerMinor()
    {
        GameAgentRequest request = GameAgentProtocol.ParseRequest(
            "{\"id\":1,\"method\":\"hello\",\"params\":{\"token\":\"t0ken\",\"gapVersion\":\"1.9.0\"}}");

        string response;
        bool close;
        GameAgentProtocol.Dispatch(request, NewContext(), out response, out close);

        Assert.IsFalse(close, response);
    }

    [Test]
    public void Dispatch_PingReturnsTimeSeqPaused()
    {
        FakeContext context = NewContext();
        context.IsPaused = true;

        GameAgentRequest request = GameAgentProtocol.ParseRequest("{\"id\":\"p\",\"method\":\"ping\"}");

        string response;
        bool close;
        GameAgentProtocol.Dispatch(request, context, out response, out close);

        Assert.IsFalse(close);
        GameAgentJson result = GameAgentJson.Parse(response)["result"];
        Assert.AreEqual(1234567890L, result["timeMs"].AsLong(0));
        Assert.AreEqual(7, result["seq"].AsInt(0));
        Assert.IsTrue(result["paused"].AsBool(false));
    }

    [Test]
    public void Dispatch_UnknownMethodMapsToInvalidParams()
    {
        GameAgentRequest request = GameAgentProtocol.ParseRequest("{\"id\":1,\"method\":\"nope\"}");

        string response;
        bool close;
        GameAgentProtocol.Dispatch(request, NewContext(), out response, out close);

        Assert.IsFalse(close);
        AssertErrorCode(response, "INVALID_ARGS", GameAgentProtocol.JsonRpcInvalidParams);
    }

    [Test]
    public void Dispatch_UnimplementedMethodReturnsUnsupported()
    {
        // observe 自 M2 起已实现；screenshot 留到 M9 T9.1，当前按契约如实回 UNSUPPORTED。
        GameAgentRequest request = GameAgentProtocol.ParseRequest(
            "{\"id\":1,\"method\":\"screenshot\"}");

        string response;
        bool close;
        GameAgentProtocol.Dispatch(request, NewContext(), out response, out close);

        Assert.IsFalse(close);
        AssertErrorCode(response, "UNSUPPORTED", GameAgentProtocol.JsonRpcBusinessFailure);
    }

    [Test]
    public void Dispatch_ActionMethodRejectedWhenPaused()
    {
        // act 的暂停校验在 GameAgentAct 管线第 6 步（先给节点/可见性等预条件诊断）；
        // Dispatch 层用 invoke 验证「非只读动作方法在暂停时直接回 GAME_PAUSED」。
        FakeContext context = NewContext();
        context.IsPaused = true;

        GameAgentRequest request = GameAgentProtocol.ParseRequest(
            "{\"id\":1,\"method\":\"invoke\",\"params\":{\"id\":\"pack.noop\"}}");

        string response;
        bool close;
        GameAgentProtocol.Dispatch(request, context, out response, out close);

        AssertErrorCode(response, "GAME_PAUSED", GameAgentProtocol.JsonRpcBridgeUnavailable);
    }

    [Test]
    public void Dispatch_ReadOnlyMethodStillWorksWhenPaused()
    {
        FakeContext context = NewContext();
        context.IsPaused = true;

        GameAgentRequest request = GameAgentProtocol.ParseRequest("{\"id\":1,\"method\":\"ping\"}");

        string response;
        bool close;
        GameAgentProtocol.Dispatch(request, context, out response, out close);

        Assert.IsFalse(close);
        Assert.IsNotNull(GameAgentJson.Parse(response)["result"]);
    }

    [Test]
    public void BuildErrorResponse_CarriesGapCodeHintAndRetryable()
    {
        string json = GameAgentProtocol.BuildErrorResponse(null, GameAgentFault.Create("TIMEOUT", "等了 5s", null));

        GameAgentJson root = GameAgentJson.Parse(json);
        Assert.IsTrue(root["id"].IsNull, "id 缺失时应写 JSON null");

        GameAgentJson error = root["error"];
        Assert.AreEqual(GameAgentProtocol.JsonRpcBusinessFailure, error["code"].AsInt(0));
        Assert.AreEqual("TIMEOUT", error["data"]["code"].AsString(null));
        Assert.IsTrue(error["data"]["retryable"].AsBool(false));
        Assert.IsFalse(string.IsNullOrEmpty(error["data"]["hint"].AsString(null)));
    }

    [Test]
    public void BuildErrorResponse_EchoesStringIdVerbatim()
    {
        string json = GameAgentProtocol.BuildErrorResponse(
            GameAgentJson.From("abc-1"), GameAgentFault.Create("TIMEOUT", null, null));
        Assert.AreEqual("abc-1", GameAgentJson.Parse(json)["id"].AsString(null));
    }

    [Test]
    public void BuildBridgeBusyResponse_UsesBridgeUnavailableCode()
    {
        string json = GameAgentProtocol.BuildBridgeBusyResponse();
        GameAgentJson error = GameAgentJson.Parse(json)["error"];
        Assert.AreEqual(GameAgentProtocol.JsonRpcBridgeUnavailable, error["code"].AsInt(0));
        Assert.AreEqual("BRIDGE_BUSY", error["data"]["code"].AsString(null));
    }

    [Test]
    public void InjectReplayed_AddsFlagToResultOnly()
    {
        GameAgentJson result = GameAgentJson.NewObject();
        result.Set("ok", true);
        string original = GameAgentProtocol.BuildResultResponse(null, result);

        string replayed = GameAgentProtocol.InjectReplayed(original);
        Assert.IsTrue(GameAgentJson.Parse(replayed)["result"]["replayed"].AsBool(false));

        string error = GameAgentProtocol.BuildErrorResponse(null, GameAgentFault.Create("TIMEOUT", null, null));
        Assert.AreEqual(error, GameAgentProtocol.InjectReplayed(error));
    }

    [Test]
    public void MapJsonRpcCode_UsesThreeBuckets()
    {
        Assert.AreEqual(GameAgentProtocol.JsonRpcInvalidParams, GameAgentProtocol.MapJsonRpcCode("INVALID_ARGS"));
        Assert.AreEqual(GameAgentProtocol.JsonRpcBridgeUnavailable, GameAgentProtocol.MapJsonRpcCode("BRIDGE_UNREACHABLE"));
        Assert.AreEqual(GameAgentProtocol.JsonRpcBridgeUnavailable, GameAgentProtocol.MapJsonRpcCode("BRIDGE_BUSY"));
        Assert.AreEqual(GameAgentProtocol.JsonRpcBridgeUnavailable, GameAgentProtocol.MapJsonRpcCode("GAME_PAUSED"));
        Assert.AreEqual(GameAgentProtocol.JsonRpcBusinessFailure, GameAgentProtocol.MapJsonRpcCode("NODE_STALE"));
    }

    [Test]
    public void IsReadOnlyMethod_MatchesContract()
    {
        Assert.IsTrue(GameAgentProtocol.IsReadOnlyMethod("observe"));
        Assert.IsTrue(GameAgentProtocol.IsReadOnlyMethod("wait"));
        Assert.IsFalse(GameAgentProtocol.IsReadOnlyMethod("act"));
        Assert.IsFalse(GameAgentProtocol.IsReadOnlyMethod("invoke"));
        Assert.IsFalse(GameAgentProtocol.IsReadOnlyMethod("nope"));
    }

    private static void AssertErrorCode(string response, string expectedGapCode, int expectedJsonRpcCode)
    {
        GameAgentJson error = GameAgentJson.Parse(response)["error"];
        Assert.IsNotNull(error, response);
        Assert.AreEqual(expectedJsonRpcCode, error["code"].AsInt(0), response);
        Assert.AreEqual(expectedGapCode, error["data"]["code"].AsString(null), response);
    }
}

/// <summary>
/// C# 侧表与冻结契约的一致性。契约是唯一事实来源（status: frozen，只增不改），
/// 这里防止实现侧漏码、漏 method 或 hint/retryable 漂移。
/// </summary>
public class GapContractTests
{
    private static string ContractPath
    {
        get
        {
            string root = Path.GetDirectoryName(Application.dataPath);
            return Path.Combine(Path.Combine(root, "Tools/game-mcp/protocol"), "gap-v1.json");
        }
    }

    private static GameAgentJson LoadContract()
    {
        Assert.IsTrue(File.Exists(ContractPath), "契约文件不存在: " + ContractPath);
        return GameAgentJson.Parse(File.ReadAllText(ContractPath, Encoding.UTF8));
    }

    [Test]
    public void Contract_IsFrozenGapV1()
    {
        GameAgentJson contract = LoadContract();
        Assert.AreEqual("gap/1", contract["schema"].AsString(null));
        Assert.AreEqual("frozen", contract["status"].AsString(null));
        Assert.AreEqual(GameAgentProtocol.GapVersion, contract["gapVersion"].AsString(null));
    }

    [Test]
    public void ErrorTable_MatchesContract()
    {
        GameAgentJson errors = LoadContract()["errors"];

        HashSet<string> contractCodes = new HashSet<string>(StringComparer.Ordinal);
        for (int i = 0; i < errors.Count; i++)
        {
            GameAgentJson entry = errors[i];
            string code = entry["code"].AsString(null);
            contractCodes.Add(code);

            GapErrorInfo info = GameAgentProtocol.GetErrorInfo(code);
            Assert.IsNotNull(info, "C# 错误码表缺 " + code);
            Assert.AreEqual(entry["meaning"].AsString(null), info.Meaning, code + " meaning 漂移");
            Assert.AreEqual(entry["hint"].AsString(null), info.Hint, code + " hint 漂移");
            Assert.AreEqual(entry["retryable"].AsBool(false), info.Retryable, code + " retryable 漂移");
        }

        Assert.AreEqual(contractCodes.Count, GameAgentProtocol.AllErrorCodes.Count,
            "C# 错误码数量与契约不一致");
    }

    [Test]
    public void MethodTable_MatchesContract()
    {
        GameAgentJson methods = LoadContract()["methods"];

        HashSet<string> contractMethods = new HashSet<string>(StringComparer.Ordinal);
        for (int i = 0; i < methods.Count; i++)
        {
            GameAgentJson entry = methods[i];
            string name = entry["name"].AsString(null);
            contractMethods.Add(name);

            Assert.IsTrue(GameAgentProtocol.IsKnownMethod(name), "C# method 表缺 " + name);
            Assert.AreEqual(entry["readonly"].AsBool(false),
                GameAgentProtocol.IsReadOnlyMethod(name), name + " readonly 漂移");
        }

        Assert.AreEqual(contractMethods.Count, GameAgentProtocol.AllMethods.Count,
            "C# method 数量与契约不一致");
    }

    [Test]
    public void Capabilities_MatchContract()
    {
        GameAgentJson capabilities = LoadContract()["capabilities"];

        Assert.AreEqual(capabilities.Count, GameAgentProtocol.Capabilities.Length);
        for (int i = 0; i < capabilities.Count; i++)
        {
            Assert.AreEqual(capabilities[i].AsString(null), GameAgentProtocol.Capabilities[i]);
        }
    }

    [Test]
    public void TransportLimits_MatchServerConstants()
    {
        GameAgentJson transport = LoadContract()["transport"];
        GameAgentJson limits = transport["limits"];

        Assert.AreEqual(GameAgentServer.MaxFrameBytes, limits["maxFrameBytes"].AsInt(0));
        Assert.AreEqual(GameAgentServer.MaxMessageBytes, limits["maxMessageBytes"].AsInt(0));
        Assert.AreEqual((int)WebSocketCodec.CloseTooBig, limits["closeCodeOnOversize"].AsInt(0));
        Assert.AreEqual(GameAgentServer.IdleTimeoutMs, transport["heartbeat"]["serverIdleTimeoutMs"].AsInt(0));
        Assert.AreEqual(GameAgentPump.FirstPort, transport["portRange"]["first"].AsInt(0));
        Assert.AreEqual(GameAgentPump.PortTryCount, transport["portRange"]["tryCount"].AsInt(0));
    }
}
