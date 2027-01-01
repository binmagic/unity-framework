/**
 * [INPUT]: 依赖 GameAgentProtocol(GameAgentRequest/GameAgentFault)、GameAgentLua(C#→Lua)、
 *          GameAgentObserve(seq)、GameAgentEvents(取快照前拉事件)、GameAgentJson、GameAgentLog
 * [OUTPUT]: 对外提供 GameAgentQuery（query / manifest / describe / intro 四个只读 method 的桥侧实现）
 * [POS]: game-mcp M6 的只读能力面。Lua 侧真源在 Util/GameAgent/{Registry,Schema,CoreQueries}.lua，
 *        本类只负责参数转发、gm 闸同步、atSeq 补齐与数组分页
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 四个方法都是纯读：不动事件游标、不注入、不改 UI。
 * 唯一由桥侧补的字段是 query 的 atSeq —— Lua 不知道桥的全局 seq（契约 query.result.atSeq）。
 */

using System;
using System.Collections.Generic;

/// <summary>query / manifest / describe / intro 的桥侧实现。</summary>
public static class GameAgentQuery
{
    /// <summary>数组分页的默认条数上限（契约 query.params.limit）。</summary>
    private const int DefaultLimit = 200;

    /// <summary>数组分页的硬上限。</summary>
    private const int MaxLimit = 1000;

    // ------------------------------------------------------------------
    // gm 闸同步
    // ------------------------------------------------------------------

    private static bool lastSyncedAllowGm;
    private static bool hasSyncedAllowGm;

    /// <summary>
    /// 把桥的 allowGm 状态同步给 Lua（只影响 gm.* 的注册与可见性）。
    /// 只在变化时真正调一次 Lua，避免每个只读请求都多一次跨语言调用。
    /// </summary>
    public static void SyncAllowGm(IGameAgentContext context)
    {
        bool allow = context != null && context.AllowGm;
        if (hasSyncedAllowGm && allow == lastSyncedAllowGm)
        {
            return;
        }

        string json;
        GameAgentFault fault;
        if (GameAgentLua.TryCall("GameAgent.SetAllowGm", new object[] { allow }, out json, out fault))
        {
            hasSyncedAllowGm = true;
            lastSyncedAllowGm = allow;
        }
        else
        {
            // 同步失败不阻塞本次请求：Lua 侧默认关，桥侧策略闸还会再拦一次。
            GameAgentLog.VerboseLog("同步 allowGm 失败: " + (fault == null ? "?" : fault.Message));
        }
    }

    /// <summary>清空同步状态（退出播放态 / 域重载）。</summary>
    public static void Reset()
    {
        hasSyncedAllowGm = false;
        lastSyncedAllowGm = false;
    }

    // ------------------------------------------------------------------
    // 公共：调 Lua 并拆信封
    // ------------------------------------------------------------------

    /// <summary>调一个 Lua 入口并把 { ok, data } / { ok:false, code, message, hint } 拆开。</summary>
    private static bool CallLua(
        string path,
        object[] args,
        out GameAgentJson data,
        out GameAgentFault fault)
    {
        data = null;
        fault = null;

        string luaJson;
        if (!GameAgentLua.TryCall(path, args, out luaJson, out fault))
        {
            return false;
        }

        GameAgentJson envelope;
        string parseError;
        if (!GameAgentJson.TryParse(luaJson, out envelope, out parseError) || envelope == null)
        {
            fault = GameAgentFault.Create("GAME_ERROR", path + " 返回的 JSON 无法解析: " + parseError, null);
            return false;
        }

        if (envelope["ok"] == null || !envelope["ok"].AsBool(false))
        {
            fault = GameAgentFault.Create(
                envelope["code"] != null ? envelope["code"].AsString("GAME_ERROR") : "GAME_ERROR",
                envelope["message"] != null ? envelope["message"].AsString(null) : path + " 失败",
                envelope["hint"] != null ? envelope["hint"].AsString(null) : null);
            return false;
        }

        data = envelope["data"];
        if (data == null)
        {
            fault = GameAgentFault.Create("GAME_ERROR", path + " 未返回 data", null);
            return false;
        }

        return true;
    }

    // ------------------------------------------------------------------
    // query
    // ------------------------------------------------------------------

    /// <summary>执行 query。result = { atSeq, data, truncated? }。</summary>
    public static void TryQuery(
        GameAgentRequest request,
        IGameAgentContext context,
        out string response)
    {
        string id = request.GetString("id");
        if (string.IsNullOrEmpty(id))
        {
            response = GameAgentProtocol.BuildErrorResponse(request.Id,
                GameAgentFault.Create("INVALID_ARGS", "缺少 id", "id 形如 core.session / <pack>.<name>"));
            return;
        }

        SyncAllowGm(context);

        // 契约要求 atSeq 不落后于已发生事件：取数前先把 Lua 事件缓冲拉进桥事件环。
        GameAgentEvents.Pump(false);

        // 契约 query.params 分三层：id / params（查询自己的参数）/ cursor + limit（桥侧分页）。
        // 只有 params 下发给 Lua：cursor / limit 由本类做数组分页，
        // 一起塞下去会让 core.logs 这种自己声明了 limit 的查询把分页参数当成自己的参数。
        GameAgentJson args = GameAgentJson.NewObject();
        GameAgentJson queryParams = request.GetParam("params");
        if (queryParams != null && queryParams.IsObject)
        {
            args.Set("params", queryParams);
        }

        string cursor = request.GetString("cursor");
        int limit;
        bool hasLimit = request.TryGetInt("limit", out limit);

        GameAgentJson data;
        GameAgentFault fault;
        if (!CallLua("GameAgent.Query", new object[] { id, args.ToJson() }, out data, out fault))
        {
            response = GameAgentProtocol.BuildErrorResponse(request.Id, fault);
            return;
        }

        GameAgentJson payload = data["data"];
        GameAgentJson truncated = data["truncated"];

        // 数组分页：只在「请求给了 limit / cursor」且 data 确实是数组时才切，
        // 否则会把 Pack 返回的对象结构误当数组切掉。
        if (payload != null && payload.IsArray && (hasLimit || !string.IsNullOrEmpty(cursor)))
        {
            int offset = ParseCursor(cursor);
            int take = hasLimit ? ClampLimit(limit) : DefaultLimit;

            int total = payload.Count;
            int from = offset < 0 ? 0 : (offset > total ? total : offset);
            int to = from + take;
            if (to > total)
            {
                to = total;
            }

            GameAgentJson sliced = GameAgentJson.NewArray();
            for (int i = from; i < to; i++)
            {
                sliced.Add(payload[i]);
            }

            payload = sliced;

            if (to < total)
            {
                truncated = GameAgentJson.NewObject();
                truncated.Set("more", "cursor=" + to);
                truncated.Set("shown", to - from);
                truncated.Set("total", total);
            }
        }

        GameAgentJson result = GameAgentJson.NewObject();
        result.Set("atSeq", GameAgentObserve.CurrentSeq);
        result.Set("data", payload ?? GameAgentJson.Null());
        result.Set("truncated", truncated ?? GameAgentJson.Null());

        response = GameAgentProtocol.BuildResultResponse(request.Id, result);
    }

    private static int ClampLimit(int limit)
    {
        if (limit <= 0)
        {
            return DefaultLimit;
        }
        return limit > MaxLimit ? MaxLimit : limit;
    }

    /// <summary>cursor 解析：只认十进制非负整数偏移；非法一律当 0（从头开始）。</summary>
    private static int ParseCursor(string cursor)
    {
        if (string.IsNullOrEmpty(cursor))
        {
            return 0;
        }

        int offset;
        if (int.TryParse(cursor, out offset) && offset >= 0)
        {
            return offset;
        }

        // 契约说 cursor 是不透明字符串，但桥侧分页需要它可解析。
        // 解析不了就从头开始并在 truncated 里给下一个可用 cursor，不静默丢数据。
        return 0;
    }

    // ------------------------------------------------------------------
    // manifest
    // ------------------------------------------------------------------

    /// <summary>执行 manifest。默认只回 id + 一句话，detail=true 才带 schema。</summary>
    public static void TryManifest(
        GameAgentRequest request,
        IGameAgentContext context,
        out string response)
    {
        string section = request.GetString("section");
        if (string.IsNullOrEmpty(section))
        {
            section = "all";
        }

        bool detail;
        if (!request.TryGetBool("detail", out detail))
        {
            detail = false;
        }

        SyncAllowGm(context);

        GameAgentJson data;
        GameAgentFault fault;
        if (!CallLua("GameAgent.Manifest", new object[] { section, detail }, out data, out fault))
        {
            response = GameAgentProtocol.BuildErrorResponse(request.Id, fault);
            return;
        }

        response = GameAgentProtocol.BuildResultResponse(request.Id, data);
    }

    // ------------------------------------------------------------------
    // describe
    // ------------------------------------------------------------------

    /// <summary>执行 describe。</summary>
    public static void TryDescribe(
        GameAgentRequest request,
        IGameAgentContext context,
        out string response)
    {
        string kind = request.GetString("kind");
        if (string.IsNullOrEmpty(kind))
        {
            response = GameAgentProtocol.BuildErrorResponse(request.Id,
                GameAgentFault.Create("INVALID_ARGS", "缺少 kind",
                    "kind 取 query | action | alias | playbook | state | event"));
            return;
        }

        string id = request.GetString("id");
        if (string.IsNullOrEmpty(id))
        {
            response = GameAgentProtocol.BuildErrorResponse(request.Id,
                GameAgentFault.Create("INVALID_ARGS", "缺少 id", "用 game_manifest 枚举可用 id"));
            return;
        }

        SyncAllowGm(context);

        GameAgentJson data;
        GameAgentFault fault;
        if (!CallLua("GameAgent.Describe", new object[] { kind, id }, out data, out fault))
        {
            response = GameAgentProtocol.BuildErrorResponse(request.Id, fault);
            return;
        }

        response = GameAgentProtocol.BuildResultResponse(request.Id, data);
    }

    // ------------------------------------------------------------------
    // intro
    // ------------------------------------------------------------------

    /// <summary>执行 intro：只读玩法介绍。Pack 未提供 IntroProvider 时由 Lua 框架降级生成通用说明。</summary>
    public static void TryIntro(
        GameAgentRequest request,
        IGameAgentContext context,
        out string response)
    {
        bool detail;
        if (!request.TryGetBool("detail", out detail))
        {
            detail = false;
        }

        SyncAllowGm(context);

        GameAgentJson data;
        GameAgentFault fault;
        if (!CallLua("GameAgent.Intro", new object[] { detail }, out data, out fault))
        {
            response = GameAgentProtocol.BuildErrorResponse(request.Id, fault);
            return;
        }

        response = GameAgentProtocol.BuildResultResponse(request.Id, data);
    }
}
