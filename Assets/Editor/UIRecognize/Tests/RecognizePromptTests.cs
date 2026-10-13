/**
 * [INPUT]: 依赖 NUnit.Framework,依赖 RecognizePromptSettings 与 RecognizeUiPromptBuilder
 * [OUTPUT]: 对外提供 prompt 规则与类型清单单源的 EditMode 测试
 * [POS]: UIRecognize 测试层,锁住类型清单只从 catalog 来,以及规则段可改可复位
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using NUnit.Framework;
using UnityEngine;

public sealed class RecognizePromptTests
{
    UIRecognizeCatalog catalog;
    string saved;

    [SetUp]
    public void SetUp()
    {
        catalog = ScriptableObject.CreateInstance<UIRecognizeCatalog>();
        catalog.entries = UIRecognizeCatalogFactory.BuildDefaultEntries();
        saved = RecognizePromptSettings.Rules;
    }

    [TearDown]
    public void TearDown()
    {
        RecognizePromptSettings.Rules = saved;
        Object.DestroyImmediate(catalog);
    }

    [Test]
    public void Build_ContainsEveryTypeId()
    {
        var prompt = RecognizeUiPromptBuilder.Build(catalog);
        foreach (var typeId in catalog.AllTypeIds())
        {
            Assert.That(prompt, Does.Contain(typeId));
        }
    }

    [Test]
    public void Build_ContainsRecognizeHint()
    {
        var prompt = RecognizeUiPromptBuilder.Build(catalog);
        Assert.That(prompt, Does.Contain(catalog.Find("ui-slider").recognizeHint));
    }

    [Test]
    public void Build_UsesEditedRules()
    {
        RecognizePromptSettings.Rules = "只输出横向排列的控件。";
        Assert.That(RecognizeUiPromptBuilder.Build(catalog), Does.Contain("只输出横向排列的控件。"));
    }

    [Test]
    public void DefaultRules_AskForSmallText_AndDoNotSuppressIt()
    {
        Assert.That(RecognizePromptSettings.DefaultRules, Does.Contain("小号文字也要输出"));
        Assert.That(RecognizePromptSettings.DefaultRules, Does.Not.Contain("不要输出面积很小的装饰点"));
    }

    [Test]
    public void DefaultRules_AskForInnerLabel_NotSuppressIt()
    {
        // 控件内文字要单独识别,再由工具并入宿主;旧版那句「不要单独输出」会把它拦掉。
        Assert.That(RecognizePromptSettings.DefaultRules, Does.Contain("控件内部的文字要单独输出"));
        Assert.That(RecognizePromptSettings.DefaultRules, Does.Not.Contain("控件内部的文字不要单独输出"));
    }

    [Test]
    public void DefaultRules_JudgeByFunction_NotAppearance()
    {
        Assert.That(RecognizePromptSettings.DefaultRules, Does.Contain("按功能意图判断类型"));
        Assert.That(RecognizePromptSettings.DefaultRules, Does.Contain("异形贴图"));
    }

    [Test]
    public void DefaultRules_RequireClickableCue_ForButton()
    {
        // 「背景可以是整张图」等于取消判据,会把普通图片也当按钮。
        Assert.That(RecognizePromptSettings.DefaultRules, Does.Contain("可点征象"));
        Assert.That(RecognizePromptSettings.DefaultRules, Does.Not.Contain("或整个按钮就是一张图"));
    }

    [Test]
    public void DefaultRules_AskModelForTextEvidence_NotTextSubtype()
    {
        // 正文/标签/标题是相对量,模型逐框判断没有全图参照,所以只让它出事实。
        Assert.That(RecognizePromptSettings.DefaultRules, Does.Contain("textScale"));
        Assert.That(RecognizePromptSettings.DefaultRules, Does.Contain("nearInput"));
        Assert.That(RecognizePromptSettings.DefaultRules, Does.Contain("不要自己判断正文、标签还是标题"));
    }

    [Test]
    public void Reset_RestoresDefaultRules()
    {
        RecognizePromptSettings.Rules = "临时规则";
        RecognizePromptSettings.Reset();
        Assert.That(RecognizePromptSettings.Rules, Is.EqualTo(RecognizePromptSettings.DefaultRules));
    }

    [Test]
    public void BuildWith_DoesNotTouchStoredRules()
    {
        RecognizePromptSettings.Rules = "存着的规则";
        var preview = RecognizeUiPromptBuilder.BuildWith("预览用规则", catalog);
        Assert.That(preview, Does.Contain("预览用规则"));
        Assert.That(RecognizePromptSettings.Rules, Is.EqualTo("存着的规则"));
    }
}
