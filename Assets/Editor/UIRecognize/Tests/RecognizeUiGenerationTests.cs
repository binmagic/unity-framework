/**
 * [INPUT]: 依赖 NUnit.Framework,依赖 LuaScriptEmitter、RegistryPatcher、UiPrefabPlanner
 * [OUTPUT]: 对外提供 Lua 文本、注册表注入与计划一致性的 EditMode 测试
 * [POS]: UIRecognize 测试层,锁住 LF、锚点幂等、按钮文案走子节点而不是 UIButton:SetText
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.IO;
using System.Text;
using NUnit.Framework;

public sealed class LuaScriptEmitterTests
{
    [Test]
    public void EmitView_UsesLfOnly_AndUINewTMPText()
    {
        var bindings = new[]
        {
            new UiBindingPlan
            {
                FieldName = "title1",
                LuaComponent = "UINewTMPText",
                NodePath = "Title1",
                Text = "商店",
            },
        };
        var text = LuaScriptEmitter.EmitView("ShopMain", bindings);
        Assert.That(text.Contains("\r"), Is.False);
        Assert.That(text, Does.Contain("UINewTMPText"));
        Assert.That(text, Does.Not.Contain("UITextMeshProUGUIEx"));
        Assert.That(text, Does.Contain("if self.title1 then"));
    }

    [Test]
    public void EmitView_ButtonText_UsesChildBinding()
    {
        var text = LuaScriptEmitter.EmitView("ShopMain", new[]
        {
            new UiBindingPlan { FieldName = "button1", LuaComponent = "UIButton", NodePath = "Button1", EmitOnClick = true },
            new UiBindingPlan { FieldName = "button1Text", LuaComponent = "UINewTMPText", NodePath = "Button1/Text", Text = "开始" },
        });
        Assert.That(text, Does.Contain("self.button1:SetOnClick"));
        Assert.That(text, Does.Contain("self.button1Text:SetText(\"开始\")"));
        Assert.That(text, Does.Not.Contain("self.button1:SetText"));
    }
}

public sealed class RegistryPatcherTests
{
    string directory;

    [SetUp]
    public void SetUp()
    {
        directory = Path.Combine(Path.GetTempPath(), "uirecognize-registry-tests");
        Directory.CreateDirectory(directory);
    }

    [TearDown]
    public void TearDown()
    {
        if (Directory.Exists(directory))
        {
            Directory.Delete(directory, true);
        }
    }

    [Test]
    public void Patch_WindowNames_IsIdempotent_AndRestoresBytes()
    {
        var path = Path.Combine(directory, "UIWindowNames.lua");
        var original = Encoding.UTF8.GetBytes("UIWindowNames = {\r\n    -- [识图生成] 以下由工具维护\r\n    -- [识图生成结束]\r\n}\r\n");
        File.WriteAllBytes(path, original);
        var patch = RegistryPatcher.PatchWindowNames(path, "ShopMain");
        var twice = RegistryPatcher.PatchWindowNames(path, "ShopMain");
        Assert.That(twice.WasNoOp, Is.True);
        Assert.That(File.ReadAllText(path), Does.Contain("    ShopMain = \"ShopMain\",\r\n"));
        RegistryPatcher.Restore(patch);
        Assert.That(File.ReadAllBytes(path), Is.EqualTo(original));
    }

    [Test]
    public void Patch_MissingAnchor_Throws_AndLeavesBytesUnchanged()
    {
        var path = Path.Combine(directory, "UIConfig.lua");
        var original = Encoding.UTF8.GetBytes("local UIConfig = {\r\n}\r\n");
        File.WriteAllBytes(path, original);
        Assert.Throws<RecognizeUiException>(() => RegistryPatcher.PatchUiConfig(path, "ShopMain"));
        Assert.That(File.ReadAllBytes(path), Is.EqualTo(original));
    }
}

public sealed class UiPrefabPlannerTests
{
    [Test]
    public void Plan_ButtonText_IsChildNode_AndBindingDoesNotCallParentSetText()
    {
        var catalog = UnityEngine.ScriptableObject.CreateInstance<UIRecognizeCatalog>();
        catalog.entries = UIRecognizeCatalogFactory.BuildDefaultEntries();
        var elements = new[]
        {
            new RecognizedUiElement
            {
                Kind = UiElementKind.Mapped,
                TypeId = "ui-button",
                X = 0.1f,
                Y = 0.2f,
                W = 0.3f,
                H = 0.1f,
                Text = "开始",
                NodeName = "Button1",
                Included = true,
            },
        };
        var plan = UiPrefabPlanner.BuildPlan("ShopMain", elements, catalog, 1000, 500);
        Assert.That(plan.Root.Children[0].Children[0].NodeName, Is.EqualTo("Text"));
        Assert.That(plan.Bindings[0].LuaComponent, Is.EqualTo("UIButton"));
        Assert.That(plan.Bindings[1].NodePath, Is.EqualTo("Button1/Text"));
        Assert.That(plan.Bindings[0].Text, Is.Empty);
        UnityEngine.Object.DestroyImmediate(catalog);
    }
}
