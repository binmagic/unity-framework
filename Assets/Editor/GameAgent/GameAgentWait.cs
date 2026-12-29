/**
 * [INPUT]: 依赖 GameAgentObserve(快照)、GameAgentEvents(事件环)、GameAgentProtocol(GameAgentFault)、
 *          GameAgentJson、GameAgentLog
 * [OUTPUT]: 对外提供 GameAgentWait（wait 分发、四种条件的逐帧判定、延迟响应、超时附快照、Reset）
 * [POS]: game-mcp 桥的等待能力实现（技术实现 §5.6、契约 methods.wait / models.WaitResult）。
 *        wait 是只读方法但天然异步：请求进 Pending，由主线程泵每帧推进，响应经 deferredSend 发出。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 四种条件：
 *   stable —— 连续 StableWindowMs(150ms) digest 未变且 flags.busy == false（轮询 50ms 一次）
 *   node   —— 目标达到 visible / enabled / gone（NODE_NOT_FOUND 视为 gone）
 *   event  —— 桥事件环里出现 seq > 游标、类型匹配（可选 where 字段等值）的事件；逐帧查，不漏
 *   ms     —— 纯延时（硬上限 5000ms）
 * Editor 暂停时不可能收敛 → 立即回 GAME_PAUSED，不空等（请求时与等待中都判）。
 * 超时回 TIMEOUT 并附当时 screen 快照，由 Agent 决策。
 */

using System;
using System.Collections.Generic;

/// <summary>wait 的桥侧实现。</summary>
public static class GameAgentWait
{
    public const int DefaultTimeoutMs = 5000;
    public const int MaxTimeoutMs = 60000;

    /// <summary>until=ms 的硬上限（契约 wait.params.ms）。</summary>
    public const int MaxSleepMs = 5000;

    /// <summary>until=stable 需要 digest 连续稳定多久。</summary>
    public const int StableWindowMs = 150;

    /// <summary>stable / node 的轮询间隔：全量快照不便宜，不能每帧取。</summary>
    private const int PollIntervalMs = 50;

    private static readonly List<PendingWait> Pending = new List<PendingWait>();

    private sealed class PendingWait
    {
        public GameAgentJson Id;
        public Action<string> Send;
        public IGameAgentContext Context;
        public string Until;
        public int TimeoutMs;
        public string Node;
        public string State;
        public string EventType;
        public GameAgentJson Where;
        public int SleepMs;
        public long StartTicks;
        public long CursorSeq;
        public long NextPollTicks;
        public string LastDigest;
        public long StableSinceTicks;
    }

    /// <summary>是否还有等待中的请求。</summary>
    public static bool HasPending
    {
        get { return Pending.Count > 0; }
    }

    /// <summary>清空等待队列（退出播放态 / 域重载 / 停桥）。</summary>
    public static void Reset()
    {
        Pending.Clear();
    }

    // ------------------------------------------------------------------
    // 分发
    // ------------------------------------------------------------------

    /// <summary>
    /// 执行 wait。response 为 null 表示响应已延后，由 <see cref="Tick"/> 逐帧推进后经 deferredSend 发出。
    /// </summary>
    public static void TryWait(
        GameAgentRequest request,
        IGameAgentContext context,
        Action<string> deferredSend,
        out string response)
    {
        response = null;

        string until = request.GetString("until");
        if (string.IsNullOrEmpty(until))
        {
            response = Fail(request, GameAgentFault.Create("INVALID_ARGS", "缺少 until",
                "until 取 stable | node | event | ms"));
            return;
        }

        if (until != "stable" && until != "node" && until != "event" && until != "ms")
        {
            response = Fail(request, GameAgentFault.Create("INVALID_ARGS", "未知 until: " + until,
                "until 取 stable | node | event | ms"));
            return;
        }

        int timeoutMs = DefaultTimeoutMs;
        int rawTimeout;
        if (request.TryGetInt("timeoutMs", out rawTimeout))
        {
            if (rawTimeout <= 0)
            {
                response = Fail(request, GameAgentFault.Create("INVALID_ARGS", "timeoutMs 必须为正数",
                    "默认 5000，上限 60000"));
                return;
            }

            timeoutMs = rawTimeout > MaxTimeoutMs ? MaxTimeoutMs : rawTimeout;
        }

        string node = null;
        string state = "visible";
        if (until == "node")
        {
            node = request.GetString("node");
            if (string.IsNullOrEmpty(node))
            {
                response = Fail(request, GameAgentFault.Create("INVALID_ARGS", "until=node 必须给 node",
                    "用 game_observe 拿 nodeId"));
                return;
            }

            string rawState = request.GetString("state");
            if (!string.IsNullOrEmpty(rawState))
            {
                state = rawState;
            }

            if (state != "visible" && state != "enabled" && state != "gone")
            {
                response = Fail(request, GameAgentFault.Create("INVALID_ARGS", "未知 state: " + state,
                    "state 取 visible | enabled | gone"));
                return;
            }
        }

        string eventType = null;
        GameAgentJson where = null;
        if (until == "event")
        {
            eventType = request.GetString("type");
            if (eventType != null && eventType.Length == 0)
            {
                eventType = null;
            }

            where = request.GetParam("where");
            if (where != null && !where.IsObject)
            {
                response = Fail(request, GameAgentFault.Create("INVALID_ARGS", "where 必须是对象",
                    "where 按 data 的字段做等值过滤，如 { \"window\": \"DemoQuick\" }"));
                return;
            }
        }

        int sleepMs = 0;
        if (until == "ms")
        {
            int rawMs;
            if (!request.TryGetInt("ms", out rawMs) || rawMs <= 0)
            {
                response = Fail(request, GameAgentFault.Create("INVALID_ARGS", "until=ms 必须给正数 ms",
                    "硬上限 5000"));
                return;
            }

            if (rawMs > MaxSleepMs)
            {
                response = Fail(request, GameAgentFault.Create("INVALID_ARGS",
                    "ms 超过硬上限: " + rawMs + " > " + MaxSleepMs, "until=ms 最多等 5000ms；更久请用 stable / event"));
                return;
            }

            if (rawMs > timeoutMs)
            {
                // 两个上限打架时明确报错，而不是让 timeout 悄悄赢掉
                response = Fail(request, GameAgentFault.Create("INVALID_ARGS",
                    "ms(" + rawMs + ") 大于 timeoutMs(" + timeoutMs + ")，永远不会收敛",
                    "调大 timeoutMs 或调小 ms"));
                return;
            }

            sleepMs = rawMs;
        }

        // Editor 暂停时不可能收敛：立即回 GAME_PAUSED，不空等（契约 wait.notes）。
        if (context.IsPaused)
        {
            response = Fail(request, GameAgentFault.Create("GAME_PAUSED",
                "Editor 处于播放暂停，wait 不可能收敛", "提示用户取消暂停"));
            return;
        }

        // 先拉一次事件：until=event 的游标必须从「此刻之后」起算，同时不漏已入环的事件
        GameAgentEvents.Pump(true);

        PendingWait pending = new PendingWait
        {
            Id = request.Id,
            Send = deferredSend,
            Context = context,
            Until = until,
            TimeoutMs = timeoutMs,
            Node = node,
            State = state,
            EventType = eventType,
            Where = where,
            SleepMs = sleepMs,
            StartTicks = System.Diagnostics.Stopwatch.GetTimestamp(),
            CursorSeq = GameAgentEvents.LastSeq,
            NextPollTicks = 0,
            LastDigest = null,
            StableSinceTicks = 0
        };

        Pending.Add(pending);
    }

    // ------------------------------------------------------------------
    // 逐帧推进
    // ------------------------------------------------------------------

    /// <summary>主线程泵每帧调用。</summary>
    public static void Tick()
    {
        if (Pending.Count == 0)
        {
            return;
        }

        long now = System.Diagnostics.Stopwatch.GetTimestamp();

        for (int i = Pending.Count - 1; i >= 0; i--)
        {
            PendingWait pending = Pending[i];
            double elapsedMs = ElapsedMs(pending.StartTicks, now);

            if (pending.Context.IsPaused)
            {
                Pending.RemoveAt(i);
                Respond(pending, GameAgentProtocol.BuildErrorResponse(pending.Id,
                    GameAgentFault.Create("GAME_PAUSED", "Editor 处于播放暂停，wait 中止",
                        "提示用户取消暂停")));
                continue;
            }

            if (elapsedMs >= pending.TimeoutMs)
            {
                Pending.RemoveAt(i);
                RespondTimeout(pending, elapsedMs);
                continue;
            }

            string error;
            bool converged;
            if (!Evaluate(pending, now, out converged, out error))
            {
                Pending.RemoveAt(i);
                Respond(pending, GameAgentProtocol.BuildErrorResponse(pending.Id,
                    GameAgentFault.Create("GAME_ERROR", error, "附 core.errors 最近一条，不带入死循环")));
                continue;
            }

            if (converged)
            {
                Pending.RemoveAt(i);
                RespondConverged(pending, elapsedMs);
            }
        }
    }

    /// <summary>
    /// 判一次条件。返回 false 表示判定过程本身失败（error 里有原因）。
    /// </summary>
    private static bool Evaluate(PendingWait pending, long now, out bool converged, out string error)
    {
        converged = false;
        error = null;

        switch (pending.Until)
        {
            case "ms":
                converged = ElapsedMs(pending.StartTicks, now) >= pending.SleepMs;
                return true;

            case "event":
                // 事件逐帧查（只是读环，不取快照），保证不漏
                List<GameAgentJson> events = GameAgentEvents.CollectSince(pending.CursorSeq, pending.EventType, 0);
                for (int i = 0; i < events.Count; i++)
                {
                    if (MatchesWhere(events[i], pending.Where))
                    {
                        converged = true;
                        return true;
                    }
                }

                return true;

            case "stable":
                if (now < pending.NextPollTicks)
                {
                    return true;
                }

                pending.NextPollTicks = now + MsToTicks(PollIntervalMs);
                return EvaluateStable(pending, now, out converged, out error);

            case "node":
                if (now < pending.NextPollTicks)
                {
                    return true;
                }

                pending.NextPollTicks = now + MsToTicks(PollIntervalMs);
                return EvaluateNode(pending, out converged, out error);

            default:
                error = "未知 until: " + pending.Until;
                return false;
        }
    }

    private static bool EvaluateStable(PendingWait pending, long now, out bool converged, out string error)
    {
        converged = false;
        error = null;

        GameAgentJson snapshot;
        GameAgentFault fault;
        bool cached;
        if (!GameAgentObserve.TrySnapshot("screen", null, null, false, pending.Context, true,
                out snapshot, out fault, out cached))
        {
            error = fault == null ? "取快照失败" : fault.Code + ": " + fault.Message;
            return false;
        }

        string digest = snapshot["digest"] != null ? snapshot["digest"].AsString(null) : null;
        GameAgentJson flags = snapshot["flags"];
        bool busy = flags != null && flags["busy"] != null && flags["busy"].AsBool(false);

        if (!string.Equals(digest, pending.LastDigest, StringComparison.Ordinal))
        {
            pending.LastDigest = digest;
            pending.StableSinceTicks = now;
            return true;
        }

        if (busy)
        {
            // 界面还在转场：digest 可能没变但仍不算稳定
            pending.StableSinceTicks = now;
            return true;
        }

        converged = ElapsedMs(pending.StableSinceTicks, now) >= StableWindowMs;
        return true;
    }

    private static bool EvaluateNode(PendingWait pending, out bool converged, out string error)
    {
        converged = false;
        error = null;

        GameAgentJson snapshot;
        GameAgentFault fault;
        bool cached;
        bool ok = GameAgentObserve.TrySnapshot("node", null, pending.Node, false, pending.Context, true,
            out snapshot, out fault, out cached);

        if (!ok)
        {
            if (fault != null && fault.Code == "NODE_NOT_FOUND")
            {
                converged = pending.State == "gone";
                return true;
            }

            error = fault == null ? "取快照失败" : fault.Code + ": " + fault.Message;
            return false;
        }

        if (pending.State == "gone")
        {
            // 节点仍在：gone 永远不成立
            return true;
        }

        GameAgentJson controls = snapshot["controls"];
        GameAgentJson control = controls != null && controls.IsArray && controls.Count > 0 ? controls[0] : null;
        if (control == null || !control.IsObject)
        {
            converged = pending.State == "gone";
            return true;
        }

        GameAgentJson state = control["state"];
        bool visible = state != null && state["visible"] != null && state["visible"].AsBool(false);
        bool enabled = state != null && state["enabled"] != null && state["enabled"].AsBool(false);

        if (pending.State == "visible")
        {
            converged = visible;
        }
        else
        {
            converged = visible && enabled;
        }

        return true;
    }

    /// <summary>where 的字段等值匹配（按 JSON 文本比，避免数值/字符串类型差异）。</summary>
    private static bool MatchesWhere(GameAgentJson eventItem, GameAgentJson where)
    {
        if (where == null || !where.IsObject || where.Count == 0)
        {
            return true;
        }

        GameAgentJson data = eventItem["data"];
        if (data == null || !data.IsObject)
        {
            return false;
        }

        foreach (string key in where.Keys)
        {
            GameAgentJson expected = where[key];
            GameAgentJson actual = data[key];
            if (actual == null)
            {
                return false;
            }

            string expectedText = expected == null ? "null" : expected.ToJson();
            string actualText = actual.ToJson();
            if (!string.Equals(expectedText, actualText, StringComparison.Ordinal))
            {
                return false;
            }
        }

        return true;
    }

    // ------------------------------------------------------------------
    // 响应
    // ------------------------------------------------------------------

    private static void RespondConverged(PendingWait pending, double elapsedMs)
    {
        GameAgentJson snapshot;
        GameAgentFault fault;
        bool cached;
        GameAgentObserve.TrySnapshot("screen", null, null, false, pending.Context, true,
            out snapshot, out fault, out cached);

        GameAgentJson result = GameAgentJson.NewObject();
        result.Set("converged", true);
        result.Set("waitedMs", elapsedMs);
        result.Set("until", pending.Until);
        result.Set("state", GameAgentObserve.BuildStateSummary(snapshot));
        result.Set("atSeq", GameAgentEvents.LastSeq);

        Respond(pending, GameAgentProtocol.BuildResultResponse(pending.Id, result));
    }

    private static void RespondTimeout(PendingWait pending, double elapsedMs)
    {
        GameAgentJson snapshot;
        GameAgentFault fault;
        bool cached;
        GameAgentObserve.TrySnapshot("screen", null, null, false, pending.Context, true,
            out snapshot, out fault, out cached);

        // 超时最常见的原因是「某个窗口永远打不开」——光回 TIMEOUT + 快照，Agent 只能自己翻。
        // 把还在过渡的窗口直接写进 message，一眼就能看出是谁卡住了。
        GameAgentJson state = GameAgentObserve.BuildStateSummary(snapshot);
        string stuck = DescribeTransitioning(state);

        GameAgentFault timeout = GameAgentFault.Create("TIMEOUT",
            "等待超时（until=" + pending.Until + "，timeoutMs=" + pending.TimeoutMs + "，已等 " +
            elapsedMs.ToString("F0") + "ms）" + (stuck == null ? "" : "；仍在过渡的窗口: " + stuck),
            stuck == null
                ? "附当时快照，由 Agent 决策"
                : "这些窗口没稳定下来（Loading / Destroying / 播动画中）；窗口长期卡在 Loading 通常是预制体与 Lua 组件路径对不上");
        timeout.Snapshot = snapshot;

        Respond(pending, GameAgentProtocol.BuildErrorResponse(pending.Id, timeout));
    }

    /// <summary>把 state.transitioning 拼成一句人话；没有过渡窗口时返回 null。</summary>
    private static string DescribeTransitioning(GameAgentJson state)
    {
        if (state == null)
        {
            return null;
        }

        GameAgentJson list = state["transitioning"];
        if (list == null || !list.IsArray || list.Count == 0)
        {
            return null;
        }

        List<string> names = new List<string>();
        for (int i = 0; i < list.Count; i++)
        {
            names.Add(list[i].AsString("?"));
        }

        return string.Join(", ", names.ToArray());
    }

    private static void Respond(PendingWait pending, string response)
    {
        if (pending.Send == null || response == null)
        {
            return;
        }

        pending.Send(response);
    }

    // ------------------------------------------------------------------
    // 辅助
    // ------------------------------------------------------------------

    private static string Fail(GameAgentRequest request, GameAgentFault fault)
    {
        return GameAgentProtocol.BuildErrorResponse(request.Id, fault);
    }

    private static long MsToTicks(int ms)
    {
        return (long)(ms * (System.Diagnostics.Stopwatch.Frequency / 1000.0));
    }

    private static double ElapsedMs(long from, long to)
    {
        if (from == 0)
        {
            return 0;
        }

        return (to - from) * 1000.0 / System.Diagnostics.Stopwatch.Frequency;
    }
}
