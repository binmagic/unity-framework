/**
 * [INPUT]: 依赖 GameAgentLua(C#→Lua DrainEvents)、GameAgentObserve(全局 seq 分配)、GameAgentJson、
 *          GameAgentProtocol(GameAgentFault)、GameAgentLog、UnityEngine(Application/Time/LogType)
 * [OUTPUT]: 对外提供 GameAgentEvents（桥侧事件环、Lua 增量拉取、Unity 日志并入、events 方法、
 *          CollectSince / CollectEffects 供 wait 与 act 回执使用、Reset）
 * [POS]: game-mcp 桥的事件能力实现（技术实现 §4.5 事件环、契约 methods.events / models.Event）。
 *        事件 seq 与快照 seq **同源**（GameAgentObserve.NextSeq），保证「快照 seq ≥ 已发生事件」。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 拉取式：Lua 侧事件缓冲由 GameAgent.DrainEvents(lastLseq) 出增量，桥每帧（以及每次 observe / events 前）
 * 拉一次并分配全局 seq 入环；C# 侧 Application.logMessageReceived 的 Error / Exception / Assert
 * 直接入环（source=unity）。所以事件最多晚一帧，wait(until=event) 基于本环游标不会漏。
 *
 * 环形缓冲：512 条 / 1MB / 单条 data ≤ 4KB，超限淘汰最旧；淘汰累计数随 events 结果回给客户端（evicted），
 * 客户端据此判断「我可能漏过事件」，而不是被静默跳过。
 */

using System;
using System.Collections.Generic;
using System.Text;
using UnityEngine;

/// <summary>桥侧事件环。</summary>
public static class GameAgentEvents
{
    /// <summary>环形缓冲容量（契约 eventTypes.buffer.bridgeRing）。</summary>
    public const int Capacity = 512;

    /// <summary>整环字节上限（契约 eventTypes.buffer.maxBytes）。</summary>
    public const int MaxTotalBytes = 1048576;

    /// <summary>单条 data 字节上限（契约 eventTypes.buffer.maxItemBytes）。</summary>
    public const int MaxItemBytes = 4096;

    /// <summary>events 未指定 limit 时的默认值。</summary>
    public const int DefaultLimit = 200;

    /// <summary>events 的 limit 上限（不能超过环容量，否则 limit 无意义）。</summary>
    public const int MaxLimit = 512;

    /// <summary>超限时保留的预览字符数。</summary>
    private const int PreviewChars = 512;

    /// <summary>Unity 报错的 stackTrace 截断字符数（一条堆栈动辄几 KB，不能整条进环）。</summary>
    private const int MaxStackTraceChars = 1024;

    /// <summary>同一条报错在这么多毫秒内重复出现时只记一条（工程里一个坏预制体就能每帧刷几百条）。</summary>
    private const int ErrorDedupeWindowMs = 1000;

    /// <summary>Unity 报错每秒最多入环条数；超出部分只累加抑制计数。</summary>
    private const int MaxErrorsPerSecond = 20;

    /// <summary>回执 effects 只收这四类（契约 Receipt.effects）。</summary>
    private static readonly string[] EffectTypes =
    {
        "window.opened", "window.closed", "toast", "error", "flow.changed"
    };

    /// <summary>桥自己的日志前缀：不能当成游戏报错再进事件环，否则会自激。</summary>
    private const string BridgePrefix = "[GameAgent]";

    private static readonly DateTime UnixEpoch = new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc);

    private static readonly List<Entry> Ring = new List<Entry>(Capacity);

    /// <summary>累计入环条数（含已淘汰）。observe 用它判断节流缓存是否已被新事件污染。</summary>
    private static long appendedCount;

    /// <summary>已消费到的 Lua 本地序号（lseq）。</summary>
    private static long lastLseq;

    /// <summary>Lua 侧累计淘汰数（只增不减，用于让客户端发现潜在漏事件）。</summary>
    private static long luaEvicted;

    /// <summary>桥侧累计淘汰数。</summary>
    private static long evicted;

    private static long totalBytes;

    private static bool logHookInstalled;
    private static int lastPumpFrame = -1;

    /// <summary>报错去重表：键（logType + message）→ 上次入环的毫秒时间戳。</summary>
    private static readonly Dictionary<string, long> ErrorLastSeen = new Dictionary<string, long>(StringComparer.Ordinal);

    /// <summary>去重表上限；超出后整体清空（报错种类不会太多，满了说明该重来）。</summary>
    private const int ErrorDedupeCapacity = 64;

    /// <summary>当前 1 秒窗口的起点与已入环条数。</summary>
    private static long errorWindowStartTicks;

    private static int errorWindowCount;

    /// <summary>自上一条 error 事件以来被抑制的条数（随下一条事件带出）。</summary>
    private static long suppressedErrors;

    private static string lastPumpError;
    private static int pumpErrorCount;

    private sealed class Entry
    {
        public long Seq;
        public long T;
        public string Type;
        public GameAgentJson Data;
        public int Bytes;
    }

    /// <summary>当前全局 seq（与快照同源）。</summary>
    public static long LastSeq
    {
        get { return GameAgentObserve.CurrentSeq; }
    }

    /// <summary>环内事件条数。</summary>
    public static int Count
    {
        get { return Ring.Count; }
    }

    /// <summary>累计淘汰条数（桥侧 + Lua 侧）。</summary>
    public static long Evicted
    {
        get { return evicted + luaEvicted; }
    }

    /// <summary>累计入环条数。observe 的节流缓存在它变化后必须作废（否则会给出落后于事件的 seq）。</summary>
    public static long AppendedCount
    {
        get { return appendedCount; }
    }

    /// <summary>累计被限流抑制的 Unity 报错条数（诊断用）。</summary>
    public static long SuppressedErrors
    {
        get { return suppressedErrors; }
    }

    public static long NowMs()
    {
        return (long)(DateTime.UtcNow - UnixEpoch).TotalMilliseconds;
    }

    // ------------------------------------------------------------------
    // 生命周期
    // ------------------------------------------------------------------

    /// <summary>装上 Unity 日志钩子（桥起监听时调用，幂等）。</summary>
    public static void EnsureInstalled()
    {
        if (logHookInstalled)
        {
            return;
        }

        Application.logMessageReceived -= OnLogMessage;
        Application.logMessageReceived += OnLogMessage;
        logHookInstalled = true;
    }

    /// <summary>清空事件环与游标，并摘掉日志钩子（退出播放态 / 域重载 / 停桥）。</summary>
    public static void Reset()
    {
        if (logHookInstalled)
        {
            Application.logMessageReceived -= OnLogMessage;
            logHookInstalled = false;
        }

        Ring.Clear();
        totalBytes = 0;
        appendedCount = 0;
        lastLseq = 0;
        luaEvicted = 0;
        evicted = 0;
        lastPumpFrame = -1;
        lastPumpError = null;
        pumpErrorCount = 0;

        ErrorLastSeen.Clear();
        errorWindowStartTicks = 0;
        errorWindowCount = 0;
        suppressedErrors = 0;
    }

    // ------------------------------------------------------------------
    // 拉取
    // ------------------------------------------------------------------

    /// <summary>
    /// 拉一次 Lua 事件增量并入环。
    /// 默认按帧去重（同一帧里 observe / events / Tick 可能都调，避免重复开销）；
    /// force=true 时忽略去重（events / wait 需要「绝不漏」的强保证）。
    /// </summary>
    public static void Pump(bool force)
    {
        if (!force)
        {
            int frame = Time.frameCount;
            if (frame == lastPumpFrame)
            {
                return;
            }

            lastPumpFrame = frame;
        }

        if (!GameAgentLua.IsReady)
        {
            return;
        }

        string json;
        GameAgentFault fault;
        if (!GameAgentLua.TryCall("GameAgent.DrainEvents", new object[] { lastLseq }, out json, out fault))
        {
            // 每帧都可能失败（Lua VM 正在重启等），只记一次并限流，不能刷 Console。
            string message = fault == null ? "未知错误" : fault.Code + ": " + fault.Message;
            if (message != lastPumpError)
            {
                lastPumpError = message;
                pumpErrorCount++;
                GameAgentLog.VerboseLog("拉取 Lua 事件失败: " + message);
            }

            return;
        }

        lastPumpError = null;

        GameAgentJson envelope;
        string parseError;
        if (!GameAgentJson.TryParse(json, out envelope, out parseError) || envelope == null)
        {
            RecordPumpError("DrainEvents 返回的 JSON 无法解析: " + parseError);
            return;
        }

        if (envelope["ok"] == null || !envelope["ok"].AsBool(false))
        {
            string code = envelope["code"] != null ? envelope["code"].AsString("GAME_ERROR") : "GAME_ERROR";
            string message = envelope["message"] != null ? envelope["message"].AsString("?") : "?";
            RecordPumpError("DrainEvents 回 ok=false: " + code + " " + message);
            return;
        }

        GameAgentJson data = envelope["data"];
        if (data == null || !data.IsObject)
        {
            RecordPumpError("DrainEvents 未返回 data");
            return;
        }

        GameAgentJson events = data["events"];
        if (events != null && events.IsArray)
        {
            for (int i = 0; i < events.Count; i++)
            {
                GameAgentJson item = events[i];
                if (item == null || !item.IsObject)
                {
                    continue;
                }

                long lseq = item["lseq"] != null ? item["lseq"].AsLong(0) : 0;
                if (lseq <= lastLseq)
                {
                    // 防御：Lua 侧已按游标过滤，这里再挡一次，保证不重复入环
                    continue;
                }

                string type = item["type"] != null ? item["type"].AsString(null) : null;
                if (string.IsNullOrEmpty(type))
                {
                    continue;
                }

                Append(type, item["data"], NowMs());
            }
        }

        if (data["lastLseq"] != null)
        {
            long next = data["lastLseq"].AsLong(lastLseq);
            if (next > lastLseq)
            {
                lastLseq = next;
            }
        }

        if (data["evicted"] != null)
        {
            luaEvicted = data["evicted"].AsLong(luaEvicted);
        }

        if (data["dropped"] != null)
        {
            long dropped = data["dropped"].AsLong(0);
            if (dropped > 0)
            {
                GameAgentLog.Warn("Lua 事件缓冲有 " + dropped + " 条在桥拉取前已被淘汰（lseq 游标 " +
                                  lastLseq + "）");
            }
        }
    }

    private static void RecordPumpError(string message)
    {
        if (message == lastPumpError)
        {
            return;
        }

        lastPumpError = message;
        pumpErrorCount++;
        GameAgentLog.Warn("事件环: " + message);
    }

    /// <summary>拉取失败次数（诊断用）。</summary>
    public static int PumpErrorCount
    {
        get { return pumpErrorCount; }
    }

    // ------------------------------------------------------------------
    // 入环
    // ------------------------------------------------------------------

    private static void Append(string type, GameAgentJson data, long t)
    {
        GameAgentJson payload = data == null || data.IsNull ? GameAgentJson.NewObject() : data;

        string encoded = payload.ToJson();
        int bytes = Encoding.UTF8.GetByteCount(encoded);
        if (bytes > MaxItemBytes)
        {
            payload = GameAgentJson.NewObject();
            payload.Set("truncated", true);
            payload.Set("originalBytes", bytes);
            payload.Set("preview", encoded.Length > PreviewChars ? encoded.Substring(0, PreviewChars) : encoded);
            encoded = payload.ToJson();
            bytes = Encoding.UTF8.GetByteCount(encoded);
        }

        Entry entry = new Entry
        {
            Seq = GameAgentObserve.NextSeq(),
            T = t,
            Type = type,
            Data = payload,
            Bytes = bytes
        };

        Ring.Add(entry);
        totalBytes += bytes;
        appendedCount++;

        while (Ring.Count > Capacity || (totalBytes > MaxTotalBytes && Ring.Count > 1))
        {
            Entry oldest = Ring[0];
            Ring.RemoveAt(0);
            totalBytes -= oldest.Bytes;
            evicted++;
        }
    }

    /// <summary>
    /// Unity 日志 → error 事件。
    ///
    /// 必须限流：工程里一个坏预制体（本工程 UICommonMessageBar 的「Placeholder for referenced
    /// MonoBehaviour」缺 CanvasRenderer）就能让 GraphicRaycaster 每帧抛一次异常，
    /// 实测一次验收刷了 12000+ 条。整条进环会把 window.opened / toast 全部挤掉，
    /// Agent 看到的是「满屏报错」而不是「发生了什么」。
    ///
    /// 策略：同键（logType + message）1 秒内只记一条 + 全局每秒 20 条上限；
    /// 被抑制的条数累加，随下一条真正入环的 error 事件以 suppressed 字段带出，
    /// 客户端据此知道「中间还有 N 条同类报错」，而不是被静默丢弃。
    /// </summary>
    private static void OnLogMessage(string condition, string stackTrace, LogType type)
    {
        if (type != LogType.Error && type != LogType.Exception && type != LogType.Assert)
        {
            return;
        }

        if (!string.IsNullOrEmpty(condition) && condition.Contains(BridgePrefix))
        {
            // 桥自己的日志不能再进事件环，否则「拉取失败 → 记日志 → 又成一条 error」自激
            return;
        }

        try
        {
            long now = NowMs();
            string key = type + "\n" + (condition ?? string.Empty);

            // 1) 同键去重：同一个坏预制体每帧抛的异常，1 秒内只留一条。
            long seenAt;
            if (ErrorLastSeen.TryGetValue(key, out seenAt) && now - seenAt < ErrorDedupeWindowMs)
            {
                suppressedErrors++;
                return;
            }

            // 2) 全局限流：多种报错交替刷时也不能把环打满。
            if (now - errorWindowStartTicks >= 1000)
            {
                errorWindowStartTicks = now;
                errorWindowCount = 0;
            }

            if (errorWindowCount >= MaxErrorsPerSecond)
            {
                suppressedErrors++;
                return;
            }

            if (ErrorLastSeen.Count >= ErrorDedupeCapacity)
            {
                ErrorLastSeen.Clear();
            }

            ErrorLastSeen[key] = now;
            errorWindowCount++;

            GameAgentJson data = GameAgentJson.NewObject();
            data.Set("source", "unity");
            data.Set("logType", type.ToString());
            data.Set("message", condition ?? string.Empty);

            // 堆栈一条动辄几 KB，整条进环会顶掉几十条正常事件。
            string trace = stackTrace ?? string.Empty;
            if (trace.Length > MaxStackTraceChars)
            {
                data.Set("stackTrace", trace.Substring(0, MaxStackTraceChars));
                data.Set("stackTruncated", true);
            }
            else
            {
                data.Set("stackTrace", trace);
            }

            if (suppressedErrors > 0)
            {
                data.Set("suppressed", suppressedErrors);
                suppressedErrors = 0;
            }

            Append("error", data, now);
        }
        catch (Exception)
        {
            // 日志回调里绝不能抛：会打断 Unity 自己的日志管线
        }
    }

    // ------------------------------------------------------------------
    // events 方法
    // ------------------------------------------------------------------

    /// <summary>
    /// 契约 methods.events：{ events: Event[], lastSeq }。
    /// 返回前强制拉一次 Lua 缓冲，保证 since 游标不漏事件。
    /// </summary>
    public static void TryEvents(GameAgentRequest request, IGameAgentContext context, out string response)
    {
        Pump(true);

        long since = 0;
        GameAgentJson sinceNode = request.GetParam("since");
        if (sinceNode != null && sinceNode.IsNumber)
        {
            long rawSince = sinceNode.AsLong(0);
            if (rawSince > 0)
            {
                since = rawSince;
            }
        }

        string typeFilter = request.GetString("type");
        if (typeFilter != null && typeFilter.Length == 0)
        {
            typeFilter = null;
        }

        int limit = DefaultLimit;
        int rawLimit;
        if (request.TryGetInt("limit", out rawLimit) && rawLimit > 0)
        {
            limit = rawLimit > MaxLimit ? MaxLimit : rawLimit;
        }

        List<Entry> matched = new List<Entry>();
        for (int i = 0; i < Ring.Count; i++)
        {
            Entry entry = Ring[i];
            if (entry.Seq <= since)
            {
                continue;
            }

            if (!string.IsNullOrEmpty(typeFilter) && !string.Equals(entry.Type, typeFilter, StringComparison.Ordinal))
            {
                continue;
            }

            matched.Add(entry);
        }

        bool more = matched.Count > limit;
        int take = more ? limit : matched.Count;

        GameAgentJson list = GameAgentJson.NewArray();
        long lastReturned = since;
        for (int i = 0; i < take; i++)
        {
            list.Add(ToJson(matched[i]));
            lastReturned = matched[i].Seq;
        }

        GameAgentJson result = GameAgentJson.NewObject();
        result.Set("events", list);
        // 截断时游标只能推进到「已返回的最后一条」，否则客户端会漏掉剩余事件；
        // 未截断时可以推进到全局 seq（区间内已无未交付事件）。
        result.Set("lastSeq", more ? lastReturned : GameAgentObserve.CurrentSeq);
        result.Set("more", more);
        result.Set("evicted", Evicted);

        response = GameAgentProtocol.BuildResultResponse(request.Id, result);
    }

    private static GameAgentJson ToJson(Entry entry)
    {
        GameAgentJson item = GameAgentJson.NewObject();
        item.Set("seq", entry.Seq);
        item.Set("t", entry.T);
        item.Set("type", entry.Type);
        item.Set("data", entry.Data);
        return item;
    }

    // ------------------------------------------------------------------
    // 供 wait / act 使用
    // ------------------------------------------------------------------

    /// <summary>
    /// 取 seq &gt; sinceSeq 的事件（按 seq 升序），可选类型过滤。
    /// 供 wait(until=event) 与回执 effects 使用。
    /// </summary>
    public static List<GameAgentJson> CollectSince(long sinceSeq, string type, int max)
    {
        List<GameAgentJson> result = new List<GameAgentJson>();
        for (int i = 0; i < Ring.Count; i++)
        {
            Entry entry = Ring[i];
            if (entry.Seq <= sinceSeq)
            {
                continue;
            }

            if (!string.IsNullOrEmpty(type) && !string.Equals(entry.Type, type, StringComparison.Ordinal))
            {
                continue;
            }

            result.Add(ToJson(entry));
            if (max > 0 && result.Count >= max)
            {
                break;
            }
        }

        return result;
    }

    /// <summary>契约 Receipt.effects：窗口内的可感知副作用，去重后截断。</summary>
    public static GameAgentJson CollectEffects(long sinceSeq, int max)
    {
        GameAgentJson list = GameAgentJson.NewArray();
        HashSet<string> seen = new HashSet<string>(StringComparer.Ordinal);

        for (int i = 0; i < Ring.Count; i++)
        {
            Entry entry = Ring[i];
            if (entry.Seq <= sinceSeq || !IsEffectType(entry.Type))
            {
                continue;
            }

            string key = entry.Type + "\n" + entry.Data.ToJson();
            if (!seen.Add(key))
            {
                continue;
            }

            GameAgentJson item = GameAgentJson.NewObject();
            item.Set("seq", entry.Seq);
            item.Set("type", entry.Type);
            item.Set("data", entry.Data);
            list.Add(item);

            if (list.Count >= max)
            {
                break;
            }
        }

        return list;
    }

    private static bool IsEffectType(string type)
    {
        for (int i = 0; i < EffectTypes.Length; i++)
        {
            if (string.Equals(EffectTypes[i], type, StringComparison.Ordinal))
            {
                return true;
            }
        }

        return false;
    }
}
