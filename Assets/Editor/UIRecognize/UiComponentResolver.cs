/**
 * [INPUT]: 依赖 System 的 Type,依赖 UiComponentKind,依赖无命名空间的 NewButton/NewTMPText,依赖 UnityEngine.UI 与 TMPro
 * [OUTPUT]: 对外提供 UiComponentResolver.Resolve,把组件枚举解析为可 AddComponent 的 Type
 * [POS]: UIRecognize 执行层与测试之间的唯一类型映射点,集中锁住 NewButton/NewTMPText 未改名、未加命名空间
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using TMPro;
using UnityEngine;
using UnityEngine.UI;

/// <summary>
/// UiComponentKind 到运行时 Type 的唯一出口。
/// NewButton 继承 Button、NewTMPText 继承 TextMeshProUGUI,故 Lua 侧 GetComponent 原生类型仍能命中。
/// </summary>
public static class UiComponentResolver
{
    public static Type Resolve(UiComponentKind kind)
    {
        switch (kind)
        {
            case UiComponentKind.Image:
                return typeof(Image);
            case UiComponentKind.RawImage:
                return typeof(RawImage);
            case UiComponentKind.NewTMPText:
                return typeof(NewTMPText);
            case UiComponentKind.NewButton:
                return typeof(NewButton);
            case UiComponentKind.Toggle:
                return typeof(Toggle);
            case UiComponentKind.TmpDropdown:
                return typeof(TMP_Dropdown);
            case UiComponentKind.TmpInputField:
                return typeof(TMP_InputField);
            case UiComponentKind.Slider:
                return typeof(Slider);
            case UiComponentKind.ScrollRect:
                return typeof(ScrollRect);
            case UiComponentKind.Mask:
                return typeof(Mask);
            case UiComponentKind.RectMask2D:
                return typeof(RectMask2D);
            case UiComponentKind.HorizontalLayoutGroup:
                return typeof(HorizontalLayoutGroup);
            case UiComponentKind.VerticalLayoutGroup:
                return typeof(VerticalLayoutGroup);
            case UiComponentKind.GridLayoutGroup:
                return typeof(GridLayoutGroup);
            case UiComponentKind.CanvasGroup:
                return typeof(CanvasGroup);
            default:
                throw new ArgumentOutOfRangeException(nameof(kind), kind, "未登记的组件类型");
        }
    }
}
