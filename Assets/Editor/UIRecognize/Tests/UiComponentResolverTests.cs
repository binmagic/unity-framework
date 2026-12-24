/**
 * [INPUT]: 依赖 NUnit.Framework,依赖 UiComponentResolver 与 NewButton/NewTMPText
 * [OUTPUT]: 对外提供组件枚举解析的 EditMode 测试
 * [POS]: UIRecognize 测试层,锁住 NewButton 能被 Button 找到、NewTMPText 未被改名
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using NUnit.Framework;
using TMPro;
using UnityEngine.UI;

public sealed class UiComponentResolverTests
{
    [Test]
    public void EveryKind_ResolvesToNonNullType()
    {
        foreach (UiComponentKind kind in Enum.GetValues(typeof(UiComponentKind)))
        {
            if (kind == UiComponentKind.None)
            {
                continue;
            }

            Assert.That(UiComponentResolver.Resolve(kind), Is.Not.Null);
        }
    }

    [Test]
    public void NewButton_IsAssignableToButton()
    {
        Assert.That(typeof(Button).IsAssignableFrom(UiComponentResolver.Resolve(UiComponentKind.NewButton)));
    }

    [Test]
    public void NewTMPText_IsAssignableToTextMeshProUGUI()
    {
        Assert.That(typeof(TextMeshProUGUI).IsAssignableFrom(UiComponentResolver.Resolve(UiComponentKind.NewTMPText)));
    }
}
