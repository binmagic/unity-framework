/**
 * [INPUT]: 依赖 RectTransformMapper 的几何值,依赖 UiComponentKind,依赖 RecognizedUiElement
 * [OUTPUT]: 对外提供 UiNodePlan、UiBindingPlan、UiPrefabPlan 三份纯数据计划
 * [POS]: UIRecognize 计划层与执行层的交接物,prefab 构建与 Lua 绑定都只读这份计划,从而锁住路径一致
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.Collections.Generic;

/// <summary>
/// 一个将要落地的节点。不含任何场景对象。
/// </summary>
public sealed class UiNodePlan
{
    public string NodeName;
    public string TypeId = string.Empty;
    public bool IsUnknown;
    public RectTransformValues Rect;
    public UiComponentKind[] Components = new UiComponentKind[0];
    public string Text = string.Empty;
    public UiNodePlan[] Children = new UiNodePlan[0];
}

/// <summary>
/// View.ComponentDefine 要生成的一行绑定。NodePath 必须能在 prefab 里 Find 到。
/// </summary>
public sealed class UiBindingPlan
{
    public string FieldName;
    public string LuaComponent;
    public string NodePath;
    public bool EmitOnClick;
    public string Text = string.Empty;
}

/// <summary>
/// 一次生成的完整计划:根节点树 + 绑定列表。Bindings 是 prefab 与 Lua 的单一数据源。
/// </summary>
public sealed class UiPrefabPlan
{
    public string WindowName;
    public string PrefabPath;
    public string LuaDirPath;
    public UiNodePlan Root;
    public IReadOnlyList<UiBindingPlan> Bindings;
}
