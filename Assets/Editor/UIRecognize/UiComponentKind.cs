/**
 * [INPUT]: 无外部依赖,本枚举是 catalog 与 prefab 计划层共用的组件类型表达
 * [OUTPUT]: 对外提供 UiComponentKind 枚举,覆盖裸构建安全的 UGUI 组件
 * [POS]: UIRecognize 的类型白名单内核,被 UIRecognizeCatalog 序列化、被 UiPrefabPlanner 写入节点计划、被 UiComponentResolver 解析为 System.Type
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */

/// <summary>
/// prefab 节点可挂载的 Unity 组件。
/// 用枚举而非字符串(拼错只能运行时发现)或 System.Type(ScriptableObject 无法序列化)。
/// 只收录 OnCreate 裸构建安全的类型;Slider / 自定义 ScrollView 因无保护解引用 fillRect/content 被排除。
/// </summary>
public enum UiComponentKind
{
    None = 0,
    Image = 1,
    RawImage = 2,
    NewTMPText = 3,
    NewButton = 4,
    Toggle = 5,
    TmpDropdown = 6,
    TmpInputField = 7,
    Slider = 8,
    ScrollRect = 9,
    Mask = 10,
    RectMask2D = 11,
    HorizontalLayoutGroup = 12,
    VerticalLayoutGroup = 13,
    GridLayoutGroup = 14,
    CanvasGroup = 15,
}
