/**
 * [INPUT]: 依赖 NUnit.Framework,依赖 RectTransformMapper 与 UiElementNormalizer
 * [OUTPUT]: 对外提供坐标换算与识别过滤的 EditMode 测试
 * [POS]: UIRecognize 测试层,锁住贴原图换算、噪声丢弃、80 条截断和未知命名
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.Collections.Generic;
using NUnit.Framework;
using UnityEngine;

public sealed class RectTransformMapperTests
{
    [Test]
    public void MapChild_ExactExample()
    {
        var rect = RectTransformMapper.MapChild(0.1f, 0.2f, 0.3f, 0.1f, 1000, 500);
        Assert.That(rect.SizeDelta, Is.EqualTo(new Vector2(300f, 50f)));
        Assert.That(rect.AnchoredPosition, Is.EqualTo(new Vector2(100f, -100f)));
    }

    [Test]
    public void MapChild_UsesTopLeftAnchor()
    {
        var rect = RectTransformMapper.MapChild(0f, 0f, 1f, 1f, 100, 100);
        Assert.That(rect.AnchorMin, Is.EqualTo(new Vector2(0f, 1f)));
        Assert.That(rect.Pivot, Is.EqualTo(new Vector2(0f, 1f)));
    }

    [Test]
    public void ComputeRootSize_PreservesAspectRatio()
    {
        int w;
        int h;
        RectTransformMapper.ComputeRootSize(1080, 1920, out w, out h);
        Assert.That(Mathf.Abs((w / (float)h) - (1080f / 1920f)), Is.LessThan(0.01f));
        Assert.That(w, Is.LessThanOrEqualTo(750));
        Assert.That(h, Is.LessThanOrEqualTo(1350));
    }
}

public sealed class UiElementNormalizerTests
{
    UIRecognizeCatalog catalog;

    [SetUp]
    public void SetUp()
    {
        catalog = ScriptableObject.CreateInstance<UIRecognizeCatalog>();
        catalog.entries = UIRecognizeCatalogFactory.BuildDefaultEntries();
    }

    [TearDown]
    public void TearDown()
    {
        Object.DestroyImmediate(catalog);
    }

    [Test]
    public void Alias_Unrecognized_BecomesUnknown()
    {
        var result = Normalize(Draft("分段控制器", 0.1f, 0.1f, 0.4f, 0.2f, string.Empty));
        Assert.That(result.Elements[0].Kind, Is.EqualTo(UiElementKind.Unknown));
        Assert.That(result.Elements[0].NodeName, Is.EqualTo("Unknown1"));
    }

    [Test]
    public void Drop_WhenNormalizedAreaBelowThreshold()
    {
        // 0.004 × 0.004 = 0.000016,低于 0.0002 下限。
        var result = Normalize(Draft("ui-button", 0f, 0f, 0.004f, 0.004f, "a"));
        Assert.That(result.Elements.Count, Is.EqualTo(0));
    }

    [Test]
    public void Keep_SmallLabel_AfterThresholdRelaxed()
    {
        // 字段名这类小文字:面积 0.0024,高度在 750×1350 参考框里约 11px,必须保留。
        var result = Normalize(Draft("ui-label", 0.1f, 0.2f, 0.3f, 0.008f, "用户名"));
        Assert.That(result.Elements.Count, Is.EqualTo(1));
        Assert.That(result.Elements[0].TypeId, Is.EqualTo("ui-label"));
    }

    [Test]
    public void TextScale_AboveMedian_BecomesTitle()
    {
        var big = Draft("ui-text", 0f, 0f, 0.6f, 0.08f, "商店");
        big.textScale = 0.06f;
        var a = Draft("ui-text", 0f, 0.2f, 0.4f, 0.03f, "说明一");
        a.textScale = 0.02f;
        var b = Draft("ui-text", 0f, 0.3f, 0.4f, 0.03f, "说明二");
        b.textScale = 0.02f;

        var result = UiElementNormalizer.Normalize(new List<UiElementDraft> { big, a, b }, catalog, 750, 1350);
        Assert.That(FindByText(result, "商店").TypeId, Is.EqualTo("ui-title"));
        Assert.That(FindByText(result, "说明一").TypeId, Is.EqualTo("ui-text"));
    }

    [Test]
    public void NearInput_BecomesLabel()
    {
        var name = Draft("ui-text", 0f, 0.1f, 0.2f, 0.03f, "用户名");
        name.textScale = 0.02f;
        name.nearInput = true;
        var other = Draft("ui-text", 0f, 0.3f, 0.4f, 0.03f, "说明");
        other.textScale = 0.02f;

        var result = UiElementNormalizer.Normalize(new List<UiElementDraft> { name, other }, catalog, 750, 1350);
        Assert.That(FindByText(result, "用户名").TypeId, Is.EqualTo("ui-label"));
        Assert.That(FindByText(result, "说明").TypeId, Is.EqualTo("ui-text"));
    }

    [Test]
    public void TextScale_Missing_StaysPlainText()
    {
        // 模型没给 textScale 时不猜,全部保持正文。
        var result = UiElementNormalizer.Normalize(new List<UiElementDraft>
        {
            Draft("ui-text", 0f, 0f, 0.6f, 0.08f, "标题样"),
            Draft("ui-text", 0f, 0.2f, 0.4f, 0.03f, "说明"),
        }, catalog, 750, 1350);

        foreach (var element in result.Elements)
        {
            Assert.That(element.TypeId, Is.EqualTo("ui-text"));
        }
    }

    [Test]
    public void SingleText_NotRewritten()
    {
        // 只有一条文本时没有对比基准,不改写。
        var only = Draft("ui-text", 0f, 0f, 0.6f, 0.08f, "孤立文字");
        only.textScale = 0.09f;
        var result = UiElementNormalizer.Normalize(new List<UiElementDraft> { only }, catalog, 750, 1350);
        Assert.That(result.Elements[0].TypeId, Is.EqualTo("ui-text"));
    }

    static RecognizedUiElement FindByText(NormalizeResult result, string text)
    {
        foreach (var element in result.Elements)
        {
            if (element.Text == text)
            {
                return element;
            }
        }

        return null;
    }

    [Test]
    public void Truncate_201Elements_To200_AndSetsTruncatedFlag()
    {
        var drafts = new List<UiElementDraft>();
        for (var i = 0; i < 201; i++)
        {
            drafts.Add(Draft("ui-button", 0f, 0f, 0.2f, 0.2f, "按钮"));
        }

        var result = UiElementNormalizer.Normalize(drafts, catalog, 750, 1350);
        Assert.That(result.Elements.Count, Is.EqualTo(200));
        Assert.That(result.Truncated, Is.True);
    }

    [Test]
    public void Drop_FullScreenContainer()
    {
        var result = Normalize(Draft("ui-panel", 0f, 0f, 1f, 1f, string.Empty));
        Assert.That(result.Elements.Count, Is.EqualTo(0));
    }

    [Test]
    public void NodeNames_IncrementPerType_IndependentAcrossTypes()
    {
        var result = UiElementNormalizer.Normalize(new[]
        {
            Draft("ui-button", 0f, 0f, 0.2f, 0.2f, "a"),
            Draft("ui-text", 0.3f, 0.3f, 0.2f, 0.2f, "b"),
            Draft("按钮", 0.6f, 0f, 0.2f, 0.2f, "c"),
        }, catalog, 750, 1350);
        Assert.That(result.Elements[0].NodeName, Does.EndWith("1").Or.EndWith("2"));
        Assert.That(CountNamed(result, "Button"), Is.EqualTo(2));
        Assert.That(CountNamed(result, "Text"), Is.EqualTo(1));
    }

    static int CountNamed(NormalizeResult result, string stem)
    {
        var count = 0;
        foreach (var element in result.Elements)
        {
            if (element.NodeName.StartsWith(stem))
            {
                count++;
            }
        }

        return count;
    }

    NormalizeResult Normalize(UiElementDraft draft)
    {
        return UiElementNormalizer.Normalize(new[] { draft }, catalog, 750, 1350);
    }

    static UiElementDraft Draft(string type, float x, float y, float w, float h, string text)
    {
        return new UiElementDraft { type = type, x = x, y = y, w = w, h = h, text = text };
    }
}
