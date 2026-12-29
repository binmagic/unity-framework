/**
 * [INPUT]: 依赖 GameAgentInput(射线)、GameAgentProtocol(GameAgentFault/IGameAgentContext)、
 *          GameAgentJson、GameAgentLog、UnityEngine.EventSystems(PointerEventData/ExecuteEvents)、
 *          UnityEngine.UI(ScrollRect/Slider)
 * [OUTPUT]: 对外提供 GameAgentDrag（拖拽状态机：pointerDown → beginDrag → 逐帧 OnDrag → endDrag/pointerUp，
 *          中止路径，scroll/gesture 模式判定）与 GameAgentDragResult
 * [POS]: game-mcp 桥的拖拽动作实现（技术实现 §5.4）。
 *        逐帧插值由主线程泵驱动（GameAgentPump.Tick → GameAgentAct.Tick → GameAgentDrag.Tick），
 *        不自己起协程——桥不建 MonoBehaviour，也不能把请求挂死在泵外。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 与玩家同通路：派发顺序照 StandaloneInputModule 的拖拽分支走
 *   pointerDown(命中层级) → pointerDrag = GetEventHandler<IDragHandler> → beginDrag(pointerDrag)
 *   → 每帧 drag(pointerDrag) → endDrag(pointerDrag) → pointerUp(命中层级) → pointerExit
 * 注意 ScrollRect 的 OnBeginDrag/OnDrag 读的是 eventData.position 与 eventData.pressEventCamera，
 * 而 pressEventCamera 由 pointerPressRaycast.module 推导——所以起点射线结果必须挂上，不能自己造。
 *
 * 中止：Editor 暂停 → GAME_PAUSED；起点对象被销毁 / 失活 → GAME_ERROR。两者都带完成比例 progress，
 * Agent 才能判断「拖了一半」和「一点没动」的区别。
 */

using System;
using System.Collections.Generic;
using UnityEngine;
using UnityEngine.EventSystems;
using UnityEngine.UI;

/// <summary>一次拖拽的结束结果（完成或中止）。</summary>
public sealed class GameAgentDragResult
{
    public bool Completed;

    /// <summary>已完成比例 0..1。</summary>
    public float Progress;

    /// <summary>scroll（走 ScrollRect 语义）或 gesture（手势型）。</summary>
    public string Mode;

    /// <summary>拖完后的回读值（ScrollRect 的 normalizedPosition / Slider 的 value）。</summary>
    public GameAgentJson ValueAfter;

    /// <summary>中止原因（Completed 为 true 时为 null）。</summary>
    public GameAgentFault Fault;
}

/// <summary>drag 的桥侧实现。</summary>
public static class GameAgentDrag
{
    public const int DefaultDurationMs = 300;
    public const int MaxDurationMs = 3000;

    private static readonly List<ActiveDrag> Active = new List<ActiveDrag>();

    private sealed class ActiveDrag
    {
        public GameObject Hit;
        public GameObject DragHandler;
        public PointerEventData Ped;
        public Vector2 From;
        public Vector2 To;
        public Vector2 Last;
        public double DurationMs;
        public long StartTicks;
        public string Mode;
        public ScrollRect Scroll;
        public Slider Slider;
        public IGameAgentContext Context;
        public Action<GameAgentDragResult> OnDone;
    }

    /// <summary>是否还有进行中的拖拽。</summary>
    public static bool HasPending
    {
        get { return Active.Count > 0; }
    }

    /// <summary>清空拖拽队列（退出播放态 / 域重载 / 停桥）。不做收尾派发——环境已经没了。</summary>
    public static void Reset()
    {
        Active.Clear();
    }

    // ------------------------------------------------------------------
    // 开始
    // ------------------------------------------------------------------

    /// <summary>
    /// 开始一次拖拽。from / to 为屏幕点（Unity 坐标系，左下原点）。
    /// 返回 false 表示没有注入任何事件，fault 已填好。
    /// </summary>
    public static bool TryBegin(
        Vector2 from,
        Vector2 to,
        int durationMs,
        IGameAgentContext context,
        Action<GameAgentDragResult> onDone,
        out GameAgentFault fault)
    {
        fault = null;

        EventSystem es = EventSystem.current;
        if (es == null)
        {
            fault = GameAgentFault.Create("GAME_ERROR", "场景里没有 EventSystem，无法注入拖拽事件",
                "确认 UI 环境已就绪（进入 Play 且 UIManager 已起）");
            return false;
        }

        if (durationMs <= 0)
        {
            fault = GameAgentFault.Create("INVALID_ARGS", "durationMs 必须为正数",
                "默认 " + DefaultDurationMs + "，上限 " + MaxDurationMs);
            return false;
        }

        if (durationMs > MaxDurationMs)
        {
            durationMs = MaxDurationMs;
        }

        RaycastResult first;
        if (!GameAgentInput.TryRaycastFirst(from, out first))
        {
            // 射线不可信（异常 / 熔断）与「什么都没打到」在这里无法区分，也不能猜：
            // 拖拽没有 click 那样的 direct 兜底，猜错就是把事件派给空气。
            fault = GameAgentFault.Create("GAME_ERROR",
                "拖拽起点射线没有命中任何元素（或射线当前不可信）",
                "用 game_observe 确认起点控件此刻点得到，再重试");
            return false;
        }

        GameObject hit = first.gameObject;
        GameObject dragHandler = ExecuteEvents.GetEventHandler<IDragHandler>(hit);
        if (dragHandler == null)
        {
            fault = GameAgentFault.Create("INVALID_ARGS",
                "起点元素不支持拖拽（没有 IDragHandler）: " + hit.name,
                "拖拽目标需要有 IDragHandler；滚动列表 / 滑条 / 手势控件才支持");
            return false;
        }

        PointerEventData ped = new PointerEventData(es)
        {
            button = PointerEventData.InputButton.Left,
            pointerId = PointerInputModule.kMouseLeftId,
            clickCount = 1,
            clickTime = Time.unscaledTime,
            position = from,
            pressPosition = from,
            eligibleForClick = true,
            dragging = true,
            useDragThreshold = false
        };

        ped.pointerPressRaycast = first;
        ped.pointerCurrentRaycast = first;

        ExecuteEvents.ExecuteHierarchy(hit, ped, ExecuteEvents.pointerEnterHandler);
        ExecuteEvents.ExecuteHierarchy(hit, ped, ExecuteEvents.pointerDownHandler);
        ped.pointerPress = ExecuteEvents.GetEventHandler<IPointerDownHandler>(hit);
        ped.pointerDrag = dragHandler;

        ExecuteEvents.Execute(dragHandler, ped, ExecuteEvents.beginDragHandler);

        ScrollRect scroll = GameAgentInput.FindScrollRect(dragHandler);
        Slider slider = dragHandler.GetComponent<Slider>();

        ActiveDrag drag = new ActiveDrag
        {
            Hit = hit,
            DragHandler = dragHandler,
            Ped = ped,
            From = from,
            To = to,
            Last = from,
            DurationMs = durationMs,
            StartTicks = System.Diagnostics.Stopwatch.GetTimestamp(),
            Mode = scroll != null ? "scroll" : "gesture",
            Scroll = scroll,
            Slider = slider,
            Context = context,
            OnDone = onDone
        };

        Active.Add(drag);

        GameAgentLog.VerboseLog("drag 开始: " + GameAgentInput.PathOf(hit.transform) + " mode=" + drag.Mode +
                                " durationMs=" + durationMs);
        return true;
    }

    // ------------------------------------------------------------------
    // 逐帧推进
    // ------------------------------------------------------------------

    /// <summary>主线程泵每帧调用：推进所有进行中的拖拽。</summary>
    public static void Tick()
    {
        if (Active.Count == 0)
        {
            return;
        }

        long now = System.Diagnostics.Stopwatch.GetTimestamp();

        for (int i = Active.Count - 1; i >= 0; i--)
        {
            ActiveDrag drag = Active[i];
            Active.RemoveAt(i);

            if (drag.Context != null && drag.Context.IsPaused)
            {
                Abort(drag, "GAME_PAUSED", "Editor 处于播放暂停，拖拽中止",
                    "提示用户取消暂停；完成比例见 progress");
                continue;
            }

            if (drag.Hit == null || drag.DragHandler == null)
            {
                Abort(drag, "GAME_ERROR", "拖拽目标在过程中被销毁", "完成比例见 progress；重新 game_observe 再决策");
                continue;
            }

            if (!drag.Hit.activeInHierarchy || !drag.DragHandler.activeInHierarchy)
            {
                Abort(drag, "GAME_ERROR", "拖拽目标在过程中失活（窗口关闭 / 节点隐藏）",
                    "完成比例见 progress；重新 game_observe 再决策");
                continue;
            }

            double elapsedMs = ElapsedMs(drag.StartTicks, now);
            float t = drag.DurationMs <= 0 ? 1f : Mathf.Clamp01((float)(elapsedMs / drag.DurationMs));

            Vector2 position = Vector2.Lerp(drag.From, drag.To, t);
            drag.Ped.position = position;
            drag.Ped.delta = position - drag.Last;
            drag.Last = position;

            RaycastResult current;
            if (GameAgentInput.TryRaycastFirst(position, out current))
            {
                drag.Ped.pointerCurrentRaycast = current;
            }

            ExecuteEvents.Execute(drag.DragHandler, drag.Ped, ExecuteEvents.dragHandler);

            if (t < 1f)
            {
                Active.Insert(i, drag);
                continue;
            }

            Finish(drag);
        }
    }

    private static void Finish(ActiveDrag drag)
    {
        ExecuteEvents.Execute(drag.DragHandler, drag.Ped, ExecuteEvents.endDragHandler);
        drag.Ped.dragging = false;

        ExecuteEvents.ExecuteHierarchy(drag.Hit, drag.Ped, ExecuteEvents.pointerUpHandler);
        ExecuteEvents.ExecuteHierarchy(drag.Hit, drag.Ped, ExecuteEvents.pointerExitHandler);

        drag.Ped.pointerPress = null;
        drag.Ped.pointerDrag = null;
        drag.Ped.eligibleForClick = false;

        GameAgentDragResult result = new GameAgentDragResult
        {
            Completed = true,
            Progress = 1f,
            Mode = drag.Mode,
            ValueAfter = ReadValue(drag)
        };

        GameAgentLog.VerboseLog("drag 完成: mode=" + drag.Mode);
        Invoke(drag, result);
    }

    private static void Abort(ActiveDrag drag, string code, string message, string hint)
    {
        double elapsedMs = ElapsedMs(drag.StartTicks, System.Diagnostics.Stopwatch.GetTimestamp());
        float progress = drag.DurationMs <= 0 ? 0f : Mathf.Clamp01((float)(elapsedMs / drag.DurationMs));

        // 尽力收尾：目标还在就把 endDrag / pointerUp 派完，避免业务停在「拖拽中」状态。
        try
        {
            if (drag.DragHandler != null)
            {
                ExecuteEvents.Execute(drag.DragHandler, drag.Ped, ExecuteEvents.endDragHandler);
            }

            if (drag.Hit != null)
            {
                ExecuteEvents.ExecuteHierarchy(drag.Hit, drag.Ped, ExecuteEvents.pointerUpHandler);
            }
        }
        catch (Exception e)
        {
            GameAgentLog.VerboseLog("drag 中止收尾失败（忽略）: " + e.Message);
        }

        GameAgentDragResult result = new GameAgentDragResult
        {
            Completed = false,
            Progress = progress,
            Mode = drag.Mode,
            ValueAfter = ReadValue(drag),
            Fault = GameAgentFault.Create(code, message + "（已完成 " + progress.ToString("F2") + "）", hint)
        };

        GameAgentLog.Warn("drag 中止: " + code + " progress=" + progress.ToString("F2"));
        Invoke(drag, result);
    }

    private static void Invoke(ActiveDrag drag, GameAgentDragResult result)
    {
        if (drag.OnDone == null)
        {
            return;
        }

        try
        {
            drag.OnDone(result);
        }
        catch (Exception e)
        {
            GameAgentLog.Error("drag 回调异常: " + e.Message);
        }
    }

    /// <summary>拖完后的回读值：滚动列表给 normalizedPosition，手势型给 Slider 值，其余为空。</summary>
    private static GameAgentJson ReadValue(ActiveDrag drag)
    {
        try
        {
            if (drag.Scroll != null)
            {
                Vector2 normalized = drag.Scroll.normalizedPosition;
                GameAgentJson value = GameAgentJson.NewObject();
                value.Set("x", (double)normalized.x);
                value.Set("y", (double)normalized.y);
                return value;
            }

            if (drag.Slider != null)
            {
                return GameAgentJson.From((double)drag.Slider.value);
            }
        }
        catch (Exception e)
        {
            GameAgentLog.VerboseLog("drag 回读失败（忽略）: " + e.Message);
        }

        return null;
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
