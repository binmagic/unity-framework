using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using UnityEditor;
using UnityEngine;
using UnityEngine.UIElements;

// 时间轴多选：Shift+点击加选/减选同类事件，右键按选中事件的类型出不同的批量菜单。
//
// 规则：
// - Shift+点击只接受与已选事件同 type 的块；点了不同类型的块，就以它为起点重新开始选
// - 框选仍可混选不同类型；混选时右键只给通用操作（删除/整体平移/对齐/等间距/只保留某类）
// - 选中全部同类时，右键额外出该类型专属的批量改字段（模板/Boss/机关/物品/X 位置/变速值等）
// - 拖动多选中的任意一块，整组一起平移；不拖动直接松手则收成单选
public partial class TimelineEditorPanel
{
    // ---------- 选择 ----------

    void SelectOnly(StgTimelineEvent e)
    {
        m_MultiSelected.Clear();
        if (e != null) m_MultiSelected.Add(e);
        m_SingleSelected = e;
        OnSelectionChanged();
    }

    void ToggleSameTypeSelection(StgTimelineEvent e)
    {
        // 单选状态下 m_SingleSelected 不一定在 m_MultiSelected 里，先并进来
        if (m_SingleSelected != null) m_MultiSelected.Add(m_SingleSelected);

        string type = SelectionType();
        if (type != null && type != e.type)
        {
            m_MultiSelected.Clear();
            m_MultiSelected.Add(e);
        }
        else if (!m_MultiSelected.Add(e))
        {
            m_MultiSelected.Remove(e);
        }
        m_SingleSelected = m_MultiSelected.Count == 1 ? m_MultiSelected.First() : null;
        OnSelectionChanged();
    }

    void SelectAllOfType(string type)
    {
        m_MultiSelected.Clear();
        foreach (var ev in m_Context.Model.timeline.events)
            if (ev.type == type) m_MultiSelected.Add(ev);
        m_SingleSelected = m_MultiSelected.Count == 1 ? m_MultiSelected.First() : null;
        OnSelectionChanged();
    }

    void KeepOnlyType(string type)
    {
        m_MultiSelected.RemoveWhere(ev => ev.type != type);
        m_SingleSelected = m_MultiSelected.Count == 1 ? m_MultiSelected.First() : null;
        OnSelectionChanged();
    }

    void OnSelectionChanged()
    {
        RefreshAllBlockSelectionVisuals();
        RebuildInspector();
    }

    /// 选中事件全部同类时返回该 type，混选或空选返回 null
    string SelectionType()
    {
        string type = null;
        foreach (var ev in m_MultiSelected)
        {
            if (type == null) type = ev.type;
            else if (type != ev.type) return null;
        }
        return type;
    }

    List<StgTimelineEvent> SelectedInTimeOrder()
    {
        return m_MultiSelected.OrderBy(ev => ev.time).ToList();
    }

    Dictionary<StgTimelineEvent, VisualElement> FindBlocks(IEnumerable<StgTimelineEvent> events)
    {
        var set = new HashSet<StgTimelineEvent>(events);
        var map = new Dictionary<StgTimelineEvent, VisualElement>();
        foreach (var block in m_BlockElements)
            if (block.userData is StgTimelineEvent ev && set.Contains(ev)) map[ev] = block;
        return map;
    }

    // ---------- 详情区汇总 ----------

    VisualElement BuildMultiSelectionSummary()
    {
        var box = new VisualElement();
        var groups = m_MultiSelected.GroupBy(ev => ev.type).OrderByDescending(g => g.Count()).ToList();
        string type = SelectionType();
        var title = new Label(type != null
            ? $"已选 {m_MultiSelected.Count} 个「{TypeLabel(type)}」事件"
            : $"已选 {m_MultiSelected.Count} 个事件（{groups.Count} 种类型）");
        title.style.unityFontStyleAndWeight = FontStyle.Bold;
        box.Add(title);

        if (type == null)
        {
            foreach (var g in groups)
                box.Add(StgUiUtil.HintLabel($"  {TypeLabel(g.Key)} × {g.Count()}"));
        }

        var ordered = SelectedInTimeOrder();
        box.Add(StgUiUtil.HintLabel($"时间范围 {ordered.First().time:0.##}s ~ {ordered.Last().time:0.##}s"));
        box.Add(StgUiUtil.HintLabel(type != null
            ? "Shift+点击同类事件继续加选/取消；右键可批量修改该类事件；拖动任一选中块整组平移。"
            : "混选只能做通用操作，右键「只保留…」可收成同类后再批量改字段。Shift+点击只加选同类事件。"));
        return box;
    }

    static string TypeLabel(string type)
    {
        foreach (var (t, label) in AddableEventTypes)
            if (t == type) return label;
        return type == StgTableConvertRules.EventSkipped ? "触发线占位" : type;
    }

    // ---------- 右键：多选菜单 ----------

    void BuildMultiSelectionContextMenu(ContextualMenuPopulateEvent evt)
    {
        int n = m_MultiSelected.Count;
        string type = SelectionType();

        if (type != null)
            BuildTypeSpecificMenu(evt, type);
        else
            foreach (var g in m_MultiSelected.GroupBy(ev => ev.type).OrderByDescending(g => g.Count()))
                evt.menu.AppendAction($"只保留「{TypeLabel(g.Key)}」({g.Count()})", _ => KeepOnlyType(g.Key));

        evt.menu.AppendSeparator();
        BuildCommonTimeMenu(evt);

        evt.menu.AppendSeparator();
        if (type != null)
            evt.menu.AppendAction($"选择全部「{TypeLabel(type)}」", _ => SelectAllOfType(type));
        evt.menu.AppendAction("取消选择", _ => SelectOnly(null));
        evt.menu.AppendAction($"删除选中的 {n} 个事件", _ => DeleteSelected());
    }

    void BuildCommonTimeMenu(ContextualMenuPopulateEvent evt)
    {
        foreach (float step in new[] { -1f, -0.5f, 0.5f, 1f })
        {
            float s = step;
            evt.menu.AppendAction($"整体平移/{(s > 0 ? "+" : "")}{s:0.#} 秒", _ => ShiftSelected(s));
        }
        evt.menu.AppendAction("整体平移/输入秒数…", _ =>
            PromptFloat("整体平移", "所有选中事件加上的秒数（可为负）", 0f, ShiftSelected));

        var ordered = SelectedInTimeOrder();
        evt.menu.AppendAction($"对齐到最早事件时间 ({ordered.First().time:0.##}s)", _ =>
        {
            float t = ordered.First().time;
            ApplyToSelected(ev => ev.time = t, true);
        });
        evt.menu.AppendAction("从最早事件起等间距排列…", _ =>
            PromptFloat("等间距排列", "相邻事件间隔秒数", SnapSeconds * 2, gap =>
            {
                var list = SelectedInTimeOrder();
                float start = list.First().time;
                for (int i = 0; i < list.Count; i++) list[i].time = Mathf.Max(0f, start + i * gap);
                CommitEdit(true);
            }));
    }

    /// 选中事件全部同类时的专属菜单
    void BuildTypeSpecificMenu(ContextualMenuPopulateEvent evt, string type)
    {
        switch (type)
        {
            case "spawn_enemy_wave":
                AppendIdMenu(evt, "统一波次模板", m_Context.GetWaveTemplateIds(), ev => ev.templateId, (ev, v) => ev.templateId = v,
                    disabledReason: m_Context.IsTableSource ? "配表关模板随出生点生成，不能换" : null);
                AppendXMenu(evt, "统一横向偏移 offsetX", ev => ev.offsetX, SetEnemyOffsetX);
                AppendSpreadXMenu(evt, SetEnemyOffsetX);
                break;
            case "spawn_boss":
                AppendIdMenu(evt, "统一 Boss", m_Context.GetBossIds(), ev => ev.bossId, (ev, v) => ev.bossId = v);
                break;
            case "spawn_trap":
                AppendIdMenu(evt, "统一机关", m_Context.GetTrapIds(), ev => ev.trapId, (ev, v) => ev.trapId = v,
                    disabledReason: m_Context.IsTableSource ? "配表关机关随出生点生成，不能换" : null);
                AppendXMenu(evt, "统一位置X", ev => ev.positionX, SetTrapPositionX);
                AppendSpreadXMenu(evt, SetTrapPositionX);
                evt.menu.AppendAction("统一位置Y…", _ =>
                    PromptFloat("统一位置Y", "位置Y", m_MultiSelected.First().positionY, v => ApplyToSelected(ev => ev.positionY = v, false)));
                break;
            case "drop_digital_gate":
                AppendIdMenu(evt, "统一数字门模板", m_Context.GetReusableGateTrapIds(), ev => ev.gateType, (ev, v) => ev.gateType = v);
                evt.menu.AppendAction("统一抛撒数量…", _ =>
                    PromptFloat("统一抛撒数量", "数量", m_MultiSelected.First().count, v => ApplyToSelected(ev => ev.count = Mathf.Max(1, Mathf.RoundToInt(v)), false)));
                evt.menu.AppendAction("统一抛撒间隔…", _ =>
                    PromptFloat("统一抛撒间隔", "间隔(秒)", m_MultiSelected.First().dropIntervalSec, v => ApplyToSelected(ev => ev.dropIntervalSec = Mathf.Max(0f, v), false)));
                break;
            case "spawn_area_start":
            case "spawn_area_stop":
                AppendIdMenu(evt, "统一刷怪区域", m_Context.GetSpawnAreaIds(), ev => ev.spawnAreaId, (ev, v) => ev.spawnAreaId = v);
                break;
            case "spawn_item":
                AppendIdMenu(evt, "统一物品", m_Context.GetItemIds(), ev => ev.itemId, (ev, v) => ev.itemId = v);
                foreach (var p in new[] { "single", "line_horizontal", "line_vertical", "circle", "v_shape", "random" })
                {
                    string pattern = p;
                    evt.menu.AppendAction($"统一投放形状/{pattern}", _ => ApplyToSelected(ev => ev.pattern = pattern, false),
                        _ => m_MultiSelected.All(ev => ev.pattern == pattern) ? DropdownMenuAction.Status.Checked : DropdownMenuAction.Status.Normal);
                }
                evt.menu.AppendAction("统一数量…", _ =>
                    PromptFloat("统一数量", "数量", m_MultiSelected.First().count, v => ApplyToSelected(ev => ev.count = Mathf.Max(1, Mathf.RoundToInt(v)), false)));
                break;
            case "change_scroll_speed":
                evt.menu.AppendAction("统一目标速度…", _ =>
                    PromptFloat("统一目标速度", "速度", m_MultiSelected.First().speed, v => ApplyToSelected(ev => ev.speed = v, true)));
                evt.menu.AppendAction("速度按倍率缩放…", _ =>
                    PromptFloat("速度缩放", "倍率", 1f, k => ApplyToSelected(ev => ev.speed *= k, true)));
                break;
            case "show_banner":
            case "pause_enemy_spawn":
                evt.menu.AppendAction("统一持续时长…", _ =>
                    PromptFloat("统一持续时长", "秒", m_MultiSelected.First().duration, v => ApplyToSelected(ev => ev.duration = Mathf.Max(0f, v), true)));
                break;
            case "play_bgm":
                evt.menu.AppendAction("统一淡入时长…", _ =>
                    PromptFloat("统一淡入时长", "秒", m_MultiSelected.First().fadeDuration, v => ApplyToSelected(ev => ev.fadeDuration = Mathf.Max(0f, v), false)));
                break;
            case StgTableConvertRules.EventSkipped:
                evt.menu.AppendAction("触发线占位不可批量修改", _ => { }, DropdownMenuAction.Status.Disabled);
                break;
            default:
                evt.menu.AppendAction("该类型没有可批量修改的字段", _ => { }, DropdownMenuAction.Status.Disabled);
                break;
        }
    }

    // ---------- 菜单构造辅助 ----------

    void AppendIdMenu(ContextualMenuPopulateEvent evt, string title, List<string> ids,
        Func<StgTimelineEvent, string> getter, Action<StgTimelineEvent, string> setter, string disabledReason = null)
    {
        if (disabledReason != null)
        {
            evt.menu.AppendAction($"{title}（{disabledReason}）", _ => { }, DropdownMenuAction.Status.Disabled);
            return;
        }
        if (ids == null || ids.Count == 0)
        {
            evt.menu.AppendAction($"{title}（没有可选项）", _ => { }, DropdownMenuAction.Status.Disabled);
            return;
        }
        foreach (var id in ids)
        {
            string v = id;
            // 菜单路径里的 / 会被当成子菜单分隔
            string itemLabel = v.Replace("/", "∕");
            evt.menu.AppendAction($"{title}/{itemLabel}", _ => ApplyToSelected(ev => setter(ev, v), true),
                _ => m_MultiSelected.All(ev => getter(ev) == v) ? DropdownMenuAction.Status.Checked : DropdownMenuAction.Status.Normal);
        }
    }

    void AppendXMenu(ContextualMenuPopulateEvent evt, string title, Func<StgTimelineEvent, float> getter, Action<StgTimelineEvent, float> setter)
    {
        evt.menu.AppendAction($"{title}…", _ =>
            PromptFloat(title, "X", getter(m_MultiSelected.First()), v => ApplyToSelected(ev => setter(ev, v), false)));
    }

    // 按时间顺序在 [-半宽, +半宽] 之间均匀铺开 X。offsetX/positionX 是归一化值（-1 左边界 ~ 1 右边界，
    // 配表关写回时 ×MapHalfW + MapCenterX），默认半宽 1 即铺满整个场地
    void AppendSpreadXMenu(ContextualMenuPopulateEvent evt, Action<StgTimelineEvent, float> setter)
    {
        evt.menu.AppendAction("X 按时间顺序均匀铺开…", _ =>
            PromptFloat("X 均匀铺开", "半宽（1 = 场地左右边界）", 1f, half =>
            {
                var list = SelectedInTimeOrder();
                for (int i = 0; i < list.Count; i++)
                {
                    float t = list.Count == 1 ? 0.5f : (float)i / (list.Count - 1);
                    setter(list[i], Mathf.Lerp(-half, half, t));
                }
                CommitEdit(false);
            }));
    }

    // 配表关的 X 同时写回出生点坐标（与单选详情里的写法一致）
    void SetEnemyOffsetX(StgTimelineEvent ev, float x)
    {
        ev.offsetX = x;
        if (!m_Context.IsTableSource) return;
        ev.positionX = x;
        foreach (var trap in m_Context.Model.trapConfigs)
            if (trap.bornId == ev.bornId) trap.positionX = x;
    }

    void SetTrapPositionX(StgTimelineEvent ev, float x)
    {
        ev.positionX = x;
        if (!m_Context.IsTableSource) return;
        ev.offsetX = x;
        foreach (var trap in m_Context.Model.trapConfigs)
            if (trap.bornId == ev.bornId) trap.positionX = x;
    }

    void ShiftSelected(float delta)
    {
        float minStart = m_MultiSelected.Min(ev => ev.time);
        delta = Mathf.Max(-minStart, delta);
        ApplyToSelected(ev => ev.time = Mathf.Max(0f, ev.time + delta), true);
    }

    void ApplyToSelected(Action<StgTimelineEvent> apply, bool rebuildTimeline)
    {
        foreach (var ev in m_MultiSelected) apply(ev);
        CommitEdit(rebuildTimeline);
    }

    void CommitEdit(bool rebuildTimeline)
    {
        m_Context.MarkDirty();
        if (rebuildTimeline)
        {
            SortEventsByTime();
            RebuildTimeline(); // 会重建块并按当前选择重新上色
        }
        else
        {
            RebuildInspector();
        }
    }

    static void PromptFloat(string title, string label, float initial, Action<float> onOk)
    {
        StgFloatPromptWindow.Show(title, label, initial, onOk);
    }
}

// 右键菜单里的数值输入框（GenericMenu/DropdownMenu 不能嵌输入控件）
class StgFloatPromptWindow : EditorWindow
{
    string m_Label;
    string m_Text;
    Action<float> m_OnOk;
    bool m_Focused;

    public static void Show(string title, string label, float initial, Action<float> onOk)
    {
        var w = CreateInstance<StgFloatPromptWindow>();
        w.titleContent = new GUIContent(title);
        w.m_Label = label;
        w.m_Text = initial.ToString("0.###", CultureInfo.InvariantCulture);
        w.m_OnOk = onOk;
        var mouse = GUIUtility.GUIToScreenPoint(Event.current != null ? Event.current.mousePosition : Vector2.zero);
        w.position = new Rect(mouse.x, mouse.y, 280, 80);
        w.ShowUtility();
    }

    void OnGUI()
    {
        bool submit = Event.current.type == EventType.KeyDown &&
                      (Event.current.keyCode == KeyCode.Return || Event.current.keyCode == KeyCode.KeypadEnter);
        bool cancel = Event.current.type == EventType.KeyDown && Event.current.keyCode == KeyCode.Escape;

        GUI.SetNextControlName("value");
        m_Text = EditorGUILayout.TextField(m_Label, m_Text);
        if (!m_Focused)
        {
            EditorGUI.FocusTextInControl("value");
            m_Focused = true;
        }

        bool valid = float.TryParse(m_Text, NumberStyles.Float, CultureInfo.InvariantCulture, out float value);
        if (!valid) EditorGUILayout.HelpBox("请输入数字", MessageType.Warning);

        EditorGUILayout.BeginHorizontal();
        GUILayout.FlexibleSpace();
        if (GUILayout.Button("取消", GUILayout.Width(70)) || cancel)
        {
            Close();
            GUIUtility.ExitGUI();
        }
        using (new EditorGUI.DisabledScope(!valid))
        {
            if ((GUILayout.Button("确定", GUILayout.Width(70)) || submit) && valid)
            {
                var cb = m_OnOk;
                Close();
                cb?.Invoke(value);
                GUIUtility.ExitGUI();
            }
        }
        EditorGUILayout.EndHorizontal();
    }
}
