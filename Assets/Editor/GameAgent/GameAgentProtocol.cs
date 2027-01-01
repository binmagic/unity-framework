/**
 * [INPUT]: 依赖 GameAgentJson（桥自带 JSON）、GameAgentLog；不依赖 UnityEngine，解析部分可在 socket 线程调用（无可变共享状态）
 * [OUTPUT]: 对外提供 GameAgentProtocol（信封编解码、GAP 错误码表与 JSON-RPC 三类码映射、method 只读标记表、全 method 分发）、GameAgentRequest、GameAgentFault、IGameAgentContext
 * [POS]: game-mcp 桥的协议层。契约来源 Tools/game-mcp/protocol/gap-v1.json（status: frozen，只增不改）；M9 起实现全部 method（含 screenshot）
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */

using System;
using System.Collections.Generic;

/// <summary>一条已解析的桥请求。</summary>
public sealed class GameAgentRequest
{
    /// <summary>原始 JSON 文本（用于日志与排障）。</summary>
    public string RawJson;

    /// <summary>请求 id（string / number / null），响应需原样回显；缺失时为 null。</summary>
    public GameAgentJson Id;

    public string Method;

    /// <summary>params 对象，可能为 null。</summary>
    public GameAgentJson Params;

    /// <summary>params.requestId，用于幂等；可能为 null。</summary>
    public string RequestId;

    /// <summary>params.deadlineMs，0 表示未指定。</summary>
    public int DeadlineMs;

    /// <summary>入队时刻（Stopwatch 刻度），用于 deadline 判定。</summary>
    public long EnqueuedTicks;

    /// <summary>非 null 表示 JSON 本身不合法，泵直接回 INVALID_ARGS。</summary>
    public string ParseError;

    public GameAgentJson GetParam(string name)
    {
        if (Params == null || !Params.IsObject)
        {
            return null;
        }

        return Params[name];
    }

    public string GetString(string name)
    {
        GameAgentJson value = GetParam(name);
        return value == null ? null : value.AsString(null);
    }

    public bool TryGetInt(string name, out int result)
    {
        result = 0;
        GameAgentJson value = GetParam(name);
        if (value == null || !value.IsNumber)
        {
            return false;
        }

        long raw = value.AsLong(long.MinValue);
        if (raw == long.MinValue)
        {
            return false;
        }

        if (raw < int.MinValue || raw > int.MaxValue)
        {
            return false;
        }

        result = (int)raw;
        return true;
    }

    public bool TryGetBool(string name, out bool result)
    {
        result = false;
        GameAgentJson value = GetParam(name);
        if (value == null || !value.IsBoolean)
        {
            return false;
        }

        result = value.AsBool(false);
        return true;
    }
}

/// <summary>GAP 错误码的静态声明（含义 / hint / 是否可重试）。</summary>
public sealed class GapErrorInfo
{
    public string Code;
    public string Meaning;
    public string Hint;
    public bool Retryable;
}

/// <summary>一次失败：GAP 错误码 + 具体消息 + 可选快照。</summary>
public sealed class GameAgentFault
{
    public string Code;
    public string Message;
    public string Hint;
    public bool Retryable;
    public GameAgentJson Snapshot;

    public static GameAgentFault Create(string code, string message, string hint)
    {
        GapErrorInfo info = GameAgentProtocol.GetErrorInfo(code);
        return new GameAgentFault
        {
            Code = code,
            Message = string.IsNullOrEmpty(message) ? (info == null ? code : info.Meaning) : message,
            Hint = string.IsNullOrEmpty(hint) ? (info == null ? null : info.Hint) : hint,
            Retryable = info != null && info.Retryable
        };
    }
}

/// <summary>泵提供给协议层的运行时上下文（只读）。</summary>
public interface IGameAgentContext
{
    string Token { get; }
    string SessionId { get; }
    bool IsPaused { get; }
    bool AllowGm { get; }
    long CurrentSeq { get; }
    long NowMs { get; }
    string GameId { get; }
    string GameTitle { get; }
    string GameVersion { get; }
}

/// <summary>
/// GAP v1 桥协议层：信封、错误码、method 表与 M1 范围内的分发。
/// 契约冻结于 Tools/game-mcp/protocol/gap-v1.json，错误码表与之一一对应（单测会校验）。
/// </summary>
public static class GameAgentProtocol
{
    public const string GapVersion = "1.0.0";

    /// <summary>未指定 deadlineMs 时的默认值。</summary>
    public const int DefaultDeadlineMs = 5000;

    public const int JsonRpcInvalidParams = -32602;
    public const int JsonRpcBusinessFailure = -32000;
    public const int JsonRpcBridgeUnavailable = -32001;

    /// <summary>能力清单（契约 capabilities 段）。M1 只实现 hello/ping，但握手如实上报已声明能力。</summary>
    public static readonly string[] Capabilities =
    {
        "observe", "query", "events", "act", "invoke", "wait", "manifest", "describe", "intro", "screenshot"
    };

    private static readonly Dictionary<string, bool> MethodReadOnly = new Dictionary<string, bool>(StringComparer.Ordinal)
    {
        { "hello", true },
        { "ping", true },
        { "observe", true },
        { "query", true },
        { "events", true },
        { "describe", true },
        { "manifest", true },
        { "intro", true },
        { "screenshot", true },
        { "wait", true },
        { "act", false },
        { "invoke", false }
    };

    private static readonly Dictionary<string, GapErrorInfo> ErrorTable = BuildErrorTable();

    private static Dictionary<string, GapErrorInfo> BuildErrorTable()
    {
        Dictionary<string, GapErrorInfo> table = new Dictionary<string, GapErrorInfo>(StringComparer.Ordinal);
        Add(table, "NODE_NOT_FOUND", "当前界面不存在此控件", "重新 game_observe，用 filter 找", false);
        Add(table, "NODE_NOT_VISIBLE", "控件不可见", "看 hints 与 window 视图确认原因", false);
        Add(table, "NODE_DISABLED", "控件置灰或处于连点保护", "看 hints 与 window 视图确认原因", false);
        Add(table, "NODE_OCCLUDED", "被更高层元素挡住", "先处理挡住的弹窗/引导（回执附遮挡者）", false);
        Add(table, "NODE_STALE", "expectSeq 已过期", "用返回的新快照重新决策", true);
        Add(table, "INVALID_ARGS", "参数不符 schema", "看 game_describe", false);
        Add(table, "PRECONDITION_FAILED", "不在 availableIn 状态", "看 flow / hints", false);
        Add(table, "POLICY_DENIED", "被策略或风险闸拒绝", "报告用户，不绕过；需确认时带 confirm 重试（confirm 不进桥协议）", false);
        Add(table, "UNSUPPORTED", "桥未开启该能力（如 gm、截图）", "报告，不伪造结果", false);
        Add(table, "TIMEOUT", "等待超时", "附当时快照，由 Agent 决策", true);
        Add(table, "BRIDGE_UNREACHABLE", "未进入 Play / 桥未起 / 域重载中", "提示用户进入 Play 模式", true);
        Add(table, "BRIDGE_BUSY", "已有连接占用桥（单连接）", "列出候选 pid，用 GAME_AGENT_SESSION 指定", true);
        Add(table, "GAME_PAUSED", "Editor 处于播放暂停", "提示用户取消暂停；只读查询仍可用", true);
        Add(table, "GAME_ERROR", "游戏自身报错", "附 core.errors 最近一条，不带入死循环", false);
        return table;
    }

    private static void Add(Dictionary<string, GapErrorInfo> table, string code, string meaning, string hint, bool retryable)
    {
        table[code] = new GapErrorInfo { Code = code, Meaning = meaning, Hint = hint, Retryable = retryable };
    }

    public static ICollection<string> AllErrorCodes
    {
        get { return ErrorTable.Keys; }
    }

    public static ICollection<string> AllMethods
    {
        get { return MethodReadOnly.Keys; }
    }

    public static GapErrorInfo GetErrorInfo(string code)
    {
        if (string.IsNullOrEmpty(code))
        {
            return null;
        }

        GapErrorInfo info;
        return ErrorTable.TryGetValue(code, out info) ? info : null;
    }

    public static bool IsKnownMethod(string method)
    {
        return !string.IsNullOrEmpty(method) && MethodReadOnly.ContainsKey(method);
    }

    /// <summary>只读方法在 Editor 暂停时仍可执行；动作方法回 GAME_PAUSED。</summary>
    public static bool IsReadOnlyMethod(string method)
    {
        bool readOnly;
        return !string.IsNullOrEmpty(method) && MethodReadOnly.TryGetValue(method, out readOnly) && readOnly;
    }

    /// <summary>GAP 错误码 → JSON-RPC 三类码。</summary>
    public static int MapJsonRpcCode(string gapCode)
    {
        switch (gapCode)
        {
            case "INVALID_ARGS":
                return JsonRpcInvalidParams;
            case "BRIDGE_UNREACHABLE":
            case "BRIDGE_BUSY":
            case "GAME_PAUSED":
                return JsonRpcBridgeUnavailable;
            default:
                return JsonRpcBusinessFailure;
        }
    }

    // ------------------------------------------------------------------
    // 解析
    // ------------------------------------------------------------------

    /// <summary>
    /// 解析请求信封。JSON 非法时返回 request.ParseError，不抛异常（socket 线程不能因脏输入崩掉）。
    /// </summary>
    public static GameAgentRequest ParseRequest(string json)
    {
        GameAgentRequest request = new GameAgentRequest { RawJson = json };

        if (string.IsNullOrEmpty(json))
        {
            request.ParseError = "空消息";
            return request;
        }

        GameAgentJson root;
        string error;
        if (!GameAgentJson.TryParse(json, out root, out error))
        {
            request.ParseError = "JSON 解析失败: " + error;
            return request;
        }

        if (root == null || !root.IsObject)
        {
            request.ParseError = "消息必须是 JSON 对象";
            return request;
        }

        request.Id = root["id"];

        GameAgentJson method = root["method"];
        if (method == null)
        {
            request.ParseError = "缺少 method";
            return request;
        }

        if (!method.IsString)
        {
            request.ParseError = "method 必须是字符串";
            return request;
        }

        request.Method = method.AsString(null);

        GameAgentJson paramsData = root["params"];
        if (paramsData != null && paramsData.IsObject)
        {
            request.Params = paramsData;
        }

        request.RequestId = request.GetString("requestId");

        int deadline;
        if (request.TryGetInt("deadlineMs", out deadline) && deadline > 0)
        {
            request.DeadlineMs = deadline;
        }
        else
        {
            request.DeadlineMs = DefaultDeadlineMs;
        }

        return request;
    }

    // ------------------------------------------------------------------
    // 响应构造
    // ------------------------------------------------------------------

    /// <summary>构造成功响应。id 为 null 时写 JSON null。</summary>
    public static string BuildResultResponse(GameAgentJson id, GameAgentJson result)
    {
        GameAgentJson response = GameAgentJson.NewObject();
        response.Set("id", id ?? GameAgentJson.Null());
        response.Set("result", result ?? GameAgentJson.NewObject());
        return response.ToJson();
    }

    /// <summary>构造错误响应：error.code 为 JSON-RPC 三类码，error.data 携带 GAP 码 / hint / retryable / snapshot。</summary>
    public static string BuildErrorResponse(GameAgentJson id, GameAgentFault fault)
    {
        if (fault == null)
        {
            fault = GameAgentFault.Create("GAME_ERROR", "未知错误", null);
        }

        GameAgentJson data = GameAgentJson.NewObject();
        data.Set("code", fault.Code);
        data.Set("hint", fault.Hint);
        data.Set("retryable", fault.Retryable);
        if (fault.Snapshot != null)
        {
            data.Set("snapshot", fault.Snapshot);
        }

        GameAgentJson error = GameAgentJson.NewObject();
        error.Set("code", MapJsonRpcCode(fault.Code));
        error.Set("message", fault.Message ?? fault.Code);
        error.Set("data", data);

        GameAgentJson response = GameAgentJson.NewObject();
        response.Set("id", id ?? GameAgentJson.Null());
        response.Set("error", error);
        return response.ToJson();
    }

    /// <summary>单连接被占用时回给第二个连接的固定错误（id 为 null）。</summary>
    public static string BuildBridgeBusyResponse()
    {
        return BuildErrorResponse(null, GameAgentFault.Create("BRIDGE_BUSY", null, null));
    }

    /// <summary>
    /// 幂等重放：给已缓存的成功响应补上 replayed: true。错误响应与不可注入的 result 原样返回。
    /// </summary>
    public static string InjectReplayed(string responseJson)
    {
        return InjectReplayed(responseJson, null);
    }

    /// <summary>
    /// 幂等重放（带当次请求 id）。
    /// 缓存里存的是首次响应，信封 id 属于首次请求；重放必须换成当次 id，
    /// 否则客户端等不到自己那个 id（表现为请求卡死直到超时）。错误响应同样按当次 id 重包。
    /// </summary>
    public static string InjectReplayed(string responseJson, GameAgentJson id)
    {
        if (string.IsNullOrEmpty(responseJson))
        {
            return responseJson;
        }

        GameAgentJson root;
        string error;
        if (!GameAgentJson.TryParse(responseJson, out root, out error) || root == null || !root.IsObject)
        {
            return responseJson;
        }

        GameAgentJson result = root["result"];
        if (result != null && result.IsObject)
        {
            result.Set("replayed", true);
            return BuildResultResponse(id ?? root["id"], result);
        }

        GameAgentJson errorNode = root["error"];
        if (id != null && errorNode != null && errorNode.IsObject)
        {
            GameAgentJson response = GameAgentJson.NewObject();
            response.Set("id", id);
            response.Set("error", errorNode);
            return response.ToJson();
        }

        return responseJson;
    }

    // ------------------------------------------------------------------
    // 分发（M1 范围）
    // ------------------------------------------------------------------

    /// <summary>
    /// 分发一条请求（无延迟回执通道）。
    /// closeConnection 为 true 表示校验失败，泵应回完错误后关闭连接（契约 handshake.onFailure）。
    /// </summary>
    public static void Dispatch(
        GameAgentRequest request,
        IGameAgentContext context,
        out string response,
        out bool closeConnection)
    {
        Dispatch(request, context, null, out response, out closeConnection);
    }

    /// <summary>
    /// 分发一条请求。
    /// deferredSend 供 act / wait 使用：响应延后到后续帧泵，由该回调发出（此时 response 为 null）。
    /// </summary>
    public static void Dispatch(
        GameAgentRequest request,
        IGameAgentContext context,
        Action<string> deferredSend,
        out string response,
        out bool closeConnection)
    {
        closeConnection = false;

        if (request == null || request.ParseError != null)
        {
            response = BuildErrorResponse(request == null ? null : request.Id,
                GameAgentFault.Create("INVALID_ARGS", request == null ? "空请求" : request.ParseError, null));
            return;
        }

        if (!IsKnownMethod(request.Method))
        {
            response = BuildErrorResponse(request.Id,
                GameAgentFault.Create("INVALID_ARGS", "未知方法: " + request.Method, "先 game_help 查看可用工具"));
            return;
        }

        if (request.Method == "hello")
        {
            response = DispatchHello(request, context, out closeConnection);
            return;
        }

        // 动作方法在暂停时一律不可执行；act 例外——它按契约 preconditions 自行在管线第 6 步回 GAME_PAUSED，
        // 这样暂停时 Agent 仍能拿到「目标存不存在 / 是否可见 / 是否置灰」的诊断。
        if (!IsReadOnlyMethod(request.Method) && request.Method != "act" && context.IsPaused)
        {
            response = BuildErrorResponse(request.Id,
                GameAgentFault.Create("GAME_PAUSED", "Editor 处于播放暂停，动作方法不可执行", null));
            return;
        }

        if (request.Method == "ping")
        {
            GameAgentJson result = GameAgentJson.NewObject();
            result.Set("timeMs", context.NowMs);
            result.Set("seq", context.CurrentSeq);
            result.Set("paused", context.IsPaused);
            response = BuildResultResponse(request.Id, result);
            return;
        }

        if (request.Method == "observe")
        {
            bool cached;
            GameAgentObserve.TryObserve(request, context, out response, out cached);
            return;
        }

        if (request.Method == "events")
        {
            GameAgentEvents.TryEvents(request, context, out response);
            return;
        }

        if (request.Method == "wait")
        {
            GameAgentWait.TryWait(request, context, deferredSend, out response);
            return;
        }

        if (request.Method == "act")
        {
            GameAgentAct.TryAct(request, context, deferredSend, out response);
            return;
        }

        if (request.Method == "invoke")
        {
            GameAgentInvoke.TryInvoke(request, context, deferredSend, out response);
            return;
        }

        if (request.Method == "query")
        {
            GameAgentQuery.TryQuery(request, context, out response);
            return;
        }

        if (request.Method == "manifest")
        {
            GameAgentQuery.TryManifest(request, context, out response);
            return;
        }

        if (request.Method == "describe")
        {
            GameAgentQuery.TryDescribe(request, context, out response);
            return;
        }

        if (request.Method == "intro")
        {
            GameAgentQuery.TryIntro(request, context, out response);
            return;
        }

        if (request.Method == "screenshot")
        {
            GameAgentCapture.TryScreenshot(request, context, deferredSend, out response);
            return;
        }

        // 已实现 hello / ping / observe / events / wait / act(click/input/set/drag) /
        // query / manifest / describe / intro / invoke / screenshot。
        response = BuildErrorResponse(request.Id, GameAgentFault.Create(
            "UNSUPPORTED",
            "桥尚未实现 method: " + request.Method,
            "当前提供 hello / ping / observe / events / wait / act(click/input/set/drag) / query / manifest / describe / intro / invoke / screenshot"));
    }

    private static string DispatchHello(GameAgentRequest request, IGameAgentContext context, out bool closeConnection)
    {
        closeConnection = false;

        string token = request.GetString("token");
        if (string.IsNullOrEmpty(token) || !string.Equals(token, context.Token, StringComparison.Ordinal))
        {
            closeConnection = true;
            return BuildErrorResponse(request.Id, GameAgentFault.Create(
                "POLICY_DENIED", "token 校验失败", "从 Temp/game-agent/session.json 读取 token 后重试"));
        }

        string clientVersion = request.GetString("gapVersion");
        if (string.IsNullOrEmpty(clientVersion) || !IsCompatibleVersion(clientVersion))
        {
            closeConnection = true;
            return BuildErrorResponse(request.Id, GameAgentFault.Create(
                "UNSUPPORTED",
                "gapVersion 不匹配：客户端 " + (clientVersion ?? "<缺失>") + "，桥 " + GapVersion,
                "网关与桥需同为 gap/1 主版本"));
        }

        GameAgentJson capabilities = GameAgentJson.NewArray();
        for (int i = 0; i < Capabilities.Length; i++)
        {
            capabilities.Add(Capabilities[i]);
        }

        GameAgentJson game = GameAgentJson.NewObject();
        game.Set("id", context.GameId);
        game.Set("title", context.GameTitle);
        game.Set("version", context.GameVersion);

        GameAgentJson session = GameAgentJson.NewObject();
        session.Set("id", context.SessionId);
        session.Set("mode", "editor");
        session.Set("paused", context.IsPaused);
        session.Set("readOnly", false);

        GameAgentJson result = GameAgentJson.NewObject();
        result.Set("gapVersion", GapVersion);
        result.Set("capabilities", capabilities);
        result.Set("game", game);
        result.Set("session", session);

        return BuildResultResponse(request.Id, result);
    }

    /// <summary>只增不改：主版本一致即可互通（1.x ↔ 1.y）。</summary>
    public static bool IsCompatibleVersion(string clientVersion)
    {
        if (string.IsNullOrEmpty(clientVersion))
        {
            return false;
        }

        string[] parts = clientVersion.Split('.');
        string[] mine = GapVersion.Split('.');
        if (parts.Length == 0 || mine.Length == 0)
        {
            return false;
        }

        return string.Equals(parts[0], mine[0], StringComparison.Ordinal);
    }
}
