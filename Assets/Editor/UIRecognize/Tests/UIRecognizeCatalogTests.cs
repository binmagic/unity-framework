/**
 * [INPUT]: 依赖 NUnit.Framework,依赖 UIRecognizeCatalogFactory 与 UIRecognizeCatalog
 * [OUTPUT]: 对外提供默认 catalog 的 EditMode 测试
 * [POS]: UIRecognize 测试层,锁住组件语义白名单、Lua 组件仍在 Global.lua、界面区域语义已归并为别名
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.IO;
using NUnit.Framework;

public sealed class UIRecognizeCatalogTests
{
    UIRecognizeCatalog catalog;

    [SetUp]
    public void SetUp()
    {
        catalog = UnityEngine.ScriptableObject.CreateInstance<UIRecognizeCatalog>();
        catalog.entries = UIRecognizeCatalogFactory.BuildDefaultEntries();
    }

    [TearDown]
    public void TearDown()
    {
        UnityEngine.Object.DestroyImmediate(catalog);
    }

    [Test]
    public void TypeIds_AreUniqueAndKebabCase()
    {
        string[] errors;
        Assert.That(catalog.Validate(out errors), Is.True, string.Join("\n", errors ?? new string[0]));
        Assert.That(catalog.AllTypeIds().Count, Is.EqualTo(18));
    }

    [Test]
    public void CatalogExcludes_CrashProneTypes()
    {
        // 界面区域语义归并成别名,不再是独立 typeId。
        Assert.That(catalog.Find("ui-navbar"), Is.Null);
        Assert.That(catalog.Find("ui-tabbar"), Is.Null);
        Assert.That(catalog.Find("ui-badge"), Is.Null);

        string typeId;
        Assert.That(catalog.TryResolveTypeId("顶部导航", out typeId), Is.True);
        Assert.That(typeId, Is.EqualTo("ui-panel"));

        // 文本与图像按语义细分,各自有独立 typeId。
        Assert.That(catalog.TryResolveTypeId("图标", out typeId), Is.True);
        Assert.That(typeId, Is.EqualTo("ui-icon"));
        Assert.That(catalog.TryResolveTypeId("头像", out typeId), Is.True);
        Assert.That(typeId, Is.EqualTo("ui-avatar"));
        Assert.That(catalog.TryResolveTypeId("标题", out typeId), Is.True);
        Assert.That(typeId, Is.EqualTo("ui-title"));
        Assert.That(catalog.TryResolveTypeId("字段名", out typeId), Is.True);
        Assert.That(typeId, Is.EqualTo("ui-label"));
    }

    [Test]
    public void Button_AllowsIrregularSprite_AndHintAvoidsAppearance()
    {
        var button = catalog.Find("ui-button");
        Assert.That(button.allowIrregularSprite, Is.True);

        // 要点要讲功能,但必须给出可点征象;「背景可以是整张图」那种写法等于没有判据。
        Assert.That(button.recognizeHint, Does.Contain("可点击触发操作"));
        Assert.That(button.recognizeHint, Does.Contain("可点征象"));
        Assert.That(button.recognizeHint, Does.Not.Contain("或整张图"));
    }

    [Test]
    public void MainComponents_ResolveToUnityTypeNames()
    {
        // 树行显示的就是这些名字,要与 Inspector 对得上。
        Assert.That(MainComponentName("ui-button"), Is.EqualTo("NewButton"));
        Assert.That(MainComponentName("ui-input"), Is.EqualTo("TMP_InputField"));
        Assert.That(MainComponentName("ui-scroll-view"), Is.EqualTo("ScrollRect"));
        foreach (var id in new[] { "ui-text", "ui-label", "ui-title" })
        {
            Assert.That(MainComponentName(id), Is.EqualTo("NewTMPText"), id);
        }

        foreach (var id in new[] { "ui-image", "ui-icon", "ui-avatar" })
        {
            Assert.That(MainComponentName(id), Is.EqualTo("Image"), id);
        }
    }

    string MainComponentName(string typeId)
    {
        var entry = catalog.Find(typeId);
        return UiComponentResolver.Resolve(entry.components[0]).Name;
    }

    [Test]
    public void TextVariants_AllMapToSameComponent()
    {
        foreach (var id in new[] { "ui-text", "ui-label", "ui-title" })
        {
            Assert.That(catalog.Find(id), Is.Not.Null, id);
            Assert.That(catalog.Find(id).luaComponent, Is.EqualTo("UINewTMPText"), id);
        }
    }

    [Test]
    public void ImageVariants_AllMapToSameComponent()
    {
        foreach (var id in new[] { "ui-image", "ui-icon", "ui-avatar" })
        {
            Assert.That(catalog.Find(id), Is.Not.Null, id);
            Assert.That(catalog.Find(id).luaComponent, Is.EqualTo("UIImage"), id);
        }
    }

    [Test]
    public void InputEntries_UseTmpInput()
    {
        Assert.That(catalog.Find("ui-input").luaComponent, Is.EqualTo("UITMPInput"));

        // 滚动区必须绑原生 ScrollRect:项目自定义的 ScrollView 在 Awake 解引用 content,裸建会崩。
        Assert.That(catalog.Find("ui-scroll-view").luaComponent, Is.EqualTo("UIScrollRect"));
    }

    [Test]
    public void LuaComponents_AllExistInGlobalLuaWhitelist()
    {
        var global = File.ReadAllText("Assets/Main/LuaScripts/Global/Global.lua");
        foreach (var entry in catalog.entries)
        {
            Assert.That(global.Contains(entry.luaComponent + " = require"), entry.luaComponent);
        }
    }

    [Test]
    public void Alias_ChineseButton_MapsToUiButton()
    {
        string typeId;
        Assert.That(catalog.TryResolveTypeId("按钮", out typeId), Is.True);
        Assert.That(typeId, Is.EqualTo("ui-button"));
    }
}
