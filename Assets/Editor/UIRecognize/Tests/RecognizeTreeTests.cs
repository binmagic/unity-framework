/**
 * [INPUT]: 依赖 NUnit.Framework,依赖 RecognizeTree、RecognizeBoxDrag 与 RecognizeProjectFile
 * [OUTPUT]: 对外提供建树、拖拽、增加子节点、矩形 helper 和项目文件往返的 EditMode 测试
 * [POS]: UIRecognize 测试层,锁住包含关系、成环拒绝、TryAddChild、TrySetRect/边线命中,以及 .uirecognize 不含密钥
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.IO;
using NUnit.Framework;
using UnityEngine;

public sealed class RecognizeTreeTests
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
    public void SmallBoxInsideLargeBox_BecomesChild()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Box("Panel1", 0.1f, 0.1f, 0.8f, 0.8f),
            Box("Button1", 0.2f, 0.2f, 0.2f, 0.1f),
        }, "Shop.png", 1000, 1000);
        var button = FindByName(tree, "Button1");
        Assert.That(FindByName(tree, "Panel1").id, Is.EqualTo(button.parentId));
    }

    [Test]
    public void NearlySameBox_DoesNotNest()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Box("A", 0.1f, 0.1f, 0.8f, 0.8f),
            Box("B", 0.1f, 0.1f, 0.79f, 0.79f),
        }, "Shop.png", 1000, 1000);
        Assert.That(FindByName(tree, "B").parentId, Is.EqualTo(RecognizeTree.RootId));
    }

    [Test]
    public void ReparentOntoDescendant_IsRejected_AndRectStays()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Box("Panel1", 0.1f, 0.1f, 0.8f, 0.8f),
            Box("Button1", 0.2f, 0.2f, 0.2f, 0.1f),
        }, "Shop.png", 1000, 1000);
        var panel = FindByName(tree, "Panel1");
        var button = FindByName(tree, "Button1");
        Assert.That(tree.TryReparent(panel.id, button.id, 0), Is.False);
        Assert.That(panel.parentId, Is.EqualTo(RecognizeTree.RootId));
        Assert.That(panel.x, Is.EqualTo(0.1f));
    }

    [Test]
    public void Reparent_KeepsImageRect_AndChangesParentLocal()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Box("Panel1", 0f, 0f, 0.5f, 0.5f),
            Box("Panel2", 0.5f, 0f, 0.5f, 0.5f),
            Box("Button1", 0.1f, 0.1f, 0.2f, 0.1f),
        }, "Shop.png", 1000, 1000);
        var button = FindByName(tree, "Button1");
        var panel2 = FindByName(tree, "Panel2");
        Assert.That(tree.TryReparent(button.id, panel2.id, 0), Is.True);
        Assert.That(button.x, Is.EqualTo(0.1f));
        float x, y, w, h;
        Assert.That(tree.TryParentLocal(button, out x, out y, out w, out h), Is.True);
        Assert.That(x, Is.EqualTo(-0.8f).Within(0.001f));
    }

    [Test]
    public void Hit_OverlappingBoxes_ReturnsSmaller()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Box("Panel1", 0f, 0f, 1f, 0.8f),
            Box("Button1", 0.2f, 0.2f, 0.2f, 0.2f),
        }, "Shop.png", 1000, 1000);
        Assert.That(tree.Hit(0.25f, 0.25f).name, Is.EqualTo("Button1"));
    }

    [Test]
    public void Button_GetsTextTemplateChild()
    {
        var catalog = NewCatalog();
        var tree = RecognizeTree.FromElements(new[]
        {
            Typed("Button1", "ui-button", 0.1f, 0.1f, 0.3f, 0.1f),
        }, "Shop.png", 1000, 1000, catalog);
        var button = FindByName(tree, "Button1");
        var children = tree.Children(button.id);
        Assert.That(children.Count, Is.EqualTo(1));
        Assert.That(children[0].name, Is.EqualTo("Text"));
        Assert.That(children[0].isTemplate, Is.True);
        Object.DestroyImmediate(catalog);
    }

    [Test]
    public void Slider_FillTemplate_CarriesBindField()
    {
        var catalog = NewCatalog();
        var tree = RecognizeTree.FromElements(new[]
        {
            Typed("Slider1", "ui-slider", 0.1f, 0.4f, 0.6f, 0.06f),
        }, "Shop.png", 1000, 1000, catalog);
        var fill = FindByName(tree, "Fill");
        Assert.That(fill, Is.Not.Null);
        Assert.That(fill.bindField, Is.EqualTo("fillRect"));
        Object.DestroyImmediate(catalog);
    }

    [Test]
    public void ScrollView_ContentTemplate_CarriesBindField()
    {
        var catalog = NewCatalog();
        var tree = RecognizeTree.FromElements(new[]
        {
            Typed("Scroll1", "ui-scroll-view", 0.1f, 0.1f, 0.8f, 0.6f),
        }, "Shop.png", 1000, 1000, catalog);
        Assert.That(FindByName(tree, "Content").bindField, Is.EqualTo("content"));
        Assert.That(FindByName(tree, "Viewport").bindField, Is.EqualTo("viewport"));
        Object.DestroyImmediate(catalog);
    }

    [Test]
    public void TemplateNodes_AreNotHittableNorEditable()
    {
        var catalog = NewCatalog();
        var tree = RecognizeTree.FromElements(new[]
        {
            Typed("Button1", "ui-button", 0.1f, 0.1f, 0.3f, 0.1f),
        }, "Shop.png", 1000, 1000, catalog);
        var button = FindByName(tree, "Button1");
        var text = FindByName(tree, "Text");

        // 模板与按钮同框,命中必须落在按钮上。
        Assert.That(tree.Hit(0.2f, 0.15f).id, Is.EqualTo(button.id));
        Assert.That(tree.Remove(text.id), Is.False);
        Assert.That(tree.TryReparent(text.id, RecognizeTree.RootId, 0), Is.False);
        Assert.That(tree.TryReparent(button.id, text.id, 0), Is.False);
        Object.DestroyImmediate(catalog);
    }

    [Test]
    public void RebuildTemplates_ReplacesChildrenAfterTypeChange()
    {
        var catalog = NewCatalog();
        var tree = RecognizeTree.FromElements(new[]
        {
            Typed("Node1", "ui-button", 0.1f, 0.1f, 0.3f, 0.1f),
        }, "Shop.png", 1000, 1000, catalog);
        var node = FindByName(tree, "Node1");
        node.typeId = "ui-image";
        tree.RebuildTemplates(node, catalog);
        Assert.That(tree.Children(node.id).Count, Is.EqualTo(0));
        Object.DestroyImmediate(catalog);
    }

    static UIRecognizeCatalog NewCatalog()
    {
        var catalog = ScriptableObject.CreateInstance<UIRecognizeCatalog>();
        catalog.entries = UIRecognizeCatalogFactory.BuildDefaultEntries();
        return catalog;
    }

    static RecognizedUiElement Typed(string name, string typeId, float x, float y, float w, float h)
    {
        var element = Box(name, x, y, w, h);
        element.TypeId = typeId;
        return element;
    }

    [Test]
    public void Remove_DeletesNodeAndDescendants()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Box("Panel1", 0.1f, 0.1f, 0.8f, 0.8f),
            Box("Button1", 0.2f, 0.2f, 0.2f, 0.1f),
        }, "Shop.png", 1000, 1000);
        Assert.That(tree.Remove(FindByName(tree, "Panel1").id), Is.True);
        Assert.That(FindByName(tree, "Panel1"), Is.Null);
        Assert.That(FindByName(tree, "Button1"), Is.Null);
        Assert.That(tree.Remove(RecognizeTree.RootId), Is.False);
    }

    [Test]
    public void TryAddChild_PlacesUnknownInsideParent()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Box("Panel1", 0.1f, 0.1f, 0.8f, 0.8f),
        }, "Shop.png", 1000, 1000);
        var panel = FindByName(tree, "Panel1");
        var child = tree.TryAddChild(panel.id);
        Assert.That(child, Is.Not.Null);
        Assert.That(child.parentId, Is.EqualTo(panel.id));
        Assert.That(child.isUnknown, Is.True);
        Assert.That(child.id, Is.EqualTo("n2"));
        Assert.That(child.x, Is.EqualTo(0.26f).Within(0.0001f));
        Assert.That(child.y, Is.EqualTo(0.26f).Within(0.0001f));
        Assert.That(child.w, Is.EqualTo(0.48f).Within(0.0001f));
        Assert.That(child.h, Is.EqualTo(0.48f).Within(0.0001f));
        Assert.That(child.x + child.w, Is.LessThanOrEqualTo(panel.x + panel.w + 0.0001f));
        Assert.That(child.y + child.h, Is.LessThanOrEqualTo(panel.y + panel.h + 0.0001f));
    }

    [Test]
    public void TryAddChild_SkipsDeletedIds()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Box("Panel1", 0.1f, 0.1f, 0.8f, 0.8f),
            Box("Button1", 0.2f, 0.2f, 0.2f, 0.1f),
        }, "Shop.png", 1000, 1000);
        Assert.That(tree.Remove(FindByName(tree, "Button1").id), Is.True);
        var child = tree.TryAddChild(FindByName(tree, "Panel1").id);
        Assert.That(child.id, Is.EqualTo("n3"));
    }

    [Test]
    public void TryAddChild_OnRoot_UsesInsetOfFullImage()
    {
        var tree = RecognizeTree.FromElements(null, "Shop.png", 1000, 1000);
        var child = tree.TryAddChild(RecognizeTree.RootId);
        Assert.That(child, Is.Not.Null);
        Assert.That(child.parentId, Is.EqualTo(RecognizeTree.RootId));
        Assert.That(child.x, Is.EqualTo(0.2f).Within(0.0001f));
        Assert.That(child.w, Is.EqualTo(0.6f).Within(0.0001f));
    }

    [Test]
    public void TryAddChild_OnTemplate_IsRejected()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Typed("Button1", "ui-button", 0.1f, 0.1f, 0.4f, 0.1f, string.Empty),
        }, "Shop.png", 1000, 1000, catalog);
        var template = tree.Children(FindByType(tree, "ui-button").id)[0];
        Assert.That(template.isTemplate, Is.True);
        Assert.That(tree.TryAddChild(template.id), Is.Null);
    }

    [Test]
    public void TryAddChild_InsertsBeforeTemplates()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Typed("Button1", "ui-button", 0.1f, 0.1f, 0.4f, 0.1f, string.Empty),
        }, "Shop.png", 1000, 1000, catalog);
        var button = FindByType(tree, "ui-button");
        var child = tree.TryAddChild(button.id);
        var children = tree.Children(button.id);
        Assert.That(children[0].id, Is.EqualTo(child.id));
        Assert.That(children[1].isTemplate, Is.True);
    }

    [Test]
    public void InnerLabel_InsideButton_BecomesChild_AndFillsHostText()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Typed("Button1", "ui-button", 0.1f, 0.1f, 0.4f, 0.1f, string.Empty),
            Typed("Label1", "ui-label", 0.2f, 0.12f, 0.2f, 0.05f, "开始游戏"),
        }, "Shop.png", 1000, 1000, catalog);

        var button = FindByType(tree, "ui-button");
        var label = FindByType(tree, "ui-label");
        Assert.That(label.parentId, Is.EqualTo(button.id));
        Assert.That(label.isInnerLabel, Is.True);
        Assert.That(button.text, Is.EqualTo("开始游戏"));
    }

    [Test]
    public void InnerLabel_ReplacesTemplateText()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Typed("Button1", "ui-button", 0.1f, 0.1f, 0.4f, 0.1f, string.Empty),
            Typed("Label1", "ui-label", 0.2f, 0.12f, 0.2f, 0.05f, "确定"),
        }, "Shop.png", 1000, 1000, catalog);

        var button = FindByType(tree, "ui-button");
        var texts = 0;
        foreach (var node in tree.Children(button.id))
        {
            if (node.name == "Text")
            {
                texts++;
            }
        }

        Assert.That(texts, Is.EqualTo(1));
    }

    [Test]
    public void Label_OutsideAnyControl_StaysAtRoot()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Typed("Button1", "ui-button", 0.1f, 0.1f, 0.3f, 0.1f, string.Empty),
            Typed("Label1", "ui-label", 0.1f, 0.5f, 0.3f, 0.05f, "说明文字"),
        }, "Shop.png", 1000, 1000, catalog);

        var label = FindByType(tree, "ui-label");
        Assert.That(label.parentId, Is.EqualTo(RecognizeTree.RootId));
        Assert.That(label.isInnerLabel, Is.False);
    }

    [Test]
    public void InnerLabel_PicksSmallestHost_NotContainer()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Typed("Panel1", "ui-panel", 0f, 0f, 0.8f, 0.5f, string.Empty),
            Typed("Button1", "ui-button", 0.1f, 0.1f, 0.3f, 0.1f, string.Empty),
            Typed("Label1", "ui-label", 0.15f, 0.12f, 0.1f, 0.05f, "确定"),
        }, "Shop.png", 1000, 1000, catalog);

        var label = FindByType(tree, "ui-label");
        Assert.That(label.parentId, Is.EqualTo(FindByType(tree, "ui-button").id));
    }

    [Test]
    public void Remove_TemplateNode_IsRejected()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Typed("Button1", "ui-button", 0.1f, 0.1f, 0.4f, 0.1f, string.Empty),
        }, "Shop.png", 1000, 1000, catalog);

        var button = FindByType(tree, "ui-button");
        var template = tree.Children(button.id)[0];
        Assert.That(template.isTemplate, Is.True);
        Assert.That(tree.Remove(template.id), Is.False);
        Assert.That(tree.Find(template.id), Is.Not.Null);
    }

    [Test]
    public void Remove_Root_IsRejected()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Typed("Button1", "ui-button", 0.1f, 0.1f, 0.4f, 0.1f, string.Empty),
        }, "Shop.png", 1000, 1000, catalog);

        Assert.That(tree.Remove(RecognizeTree.RootId), Is.False);
        Assert.That(tree.Find(RecognizeTree.RootId), Is.Not.Null);
    }

    [Test]
    public void Remove_Node_AlsoRemovesDescendants()
    {
        var tree = RecognizeTree.FromElements(new[]
        {
            Typed("Panel1", "ui-panel", 0f, 0f, 0.8f, 0.5f, string.Empty),
            Typed("Button1", "ui-button", 0.1f, 0.1f, 0.3f, 0.1f, string.Empty),
        }, "Shop.png", 1000, 1000, catalog);

        var panel = FindByType(tree, "ui-panel");
        var button = FindByType(tree, "ui-button");
        Assert.That(button.parentId, Is.EqualTo(panel.id));
        Assert.That(tree.Remove(panel.id), Is.True);
        Assert.That(tree.Find(button.id), Is.Null);
    }

    [Test]
    public void IrregularShape_IsKeptOnNode()
    {
        var element = Typed("Button1", "ui-button", 0.1f, 0.1f, 0.3f, 0.1f, string.Empty);
        element.IsIrregular = true;
        var tree = RecognizeTree.FromElements(new[] { element }, "Shop.png", 1000, 1000, catalog);
        Assert.That(FindByType(tree, "ui-button").isIrregular, Is.True);
    }

    static RecognizedUiElement Typed(string name, string typeId, float x, float y, float w, float h, string text)
    {
        return new RecognizedUiElement
        {
            Kind = UiElementKind.Mapped,
            TypeId = typeId,
            NodeName = name,
            X = x,
            Y = y,
            W = w,
            H = h,
            Text = text,
            Included = true,
        };
    }

    static RecognizeNode FindByType(RecognizeTree tree, string typeId)
    {
        foreach (var node in tree.Nodes)
        {
            if (node.typeId == typeId && !node.isTemplate)
            {
                return node;
            }
        }

        return null;
    }

    static RecognizedUiElement Box(string name, float x, float y, float w, float h)
    {
        return new RecognizedUiElement
        {
            Kind = UiElementKind.Mapped,
            TypeId = "ui-image",
            NodeName = name,
            X = x,
            Y = y,
            W = w,
            H = h,
            Included = true,
        };
    }

    static RecognizeNode FindByName(RecognizeTree tree, string name)
    {
        foreach (var node in tree.Nodes)
        {
            if (node.name == name)
            {
                return node;
            }
        }

        return null;
    }
}

public sealed class RecognizeBoxDragTests
{
    [Test]
    public void TrySetRect_RejectsTooSmall_AndKeepsOld()
    {
        var node = new RecognizeNode { x = 0.2f, y = 0.3f, w = 0.4f, h = 0.5f };
        Assert.That(node.TrySetRect(0.2f, 0.3f, 0f, 0.5f), Is.False);
        Assert.That(node.TrySetRect(0.2f, 0.3f, 0.009f, 0.5f), Is.False);
        Assert.That(node.TrySetRect(0.2f, 0.3f, 0.4f, 0f), Is.False);
        Assert.That(node.x, Is.EqualTo(0.2f));
        Assert.That(node.y, Is.EqualTo(0.3f));
        Assert.That(node.w, Is.EqualTo(0.4f));
        Assert.That(node.h, Is.EqualTo(0.5f));
    }

    [Test]
    public void TrySetRect_RejectsFullyOffImage()
    {
        var node = new RecognizeNode { x = 0.2f, y = 0.2f, w = 0.2f, h = 0.2f };
        Assert.That(node.TrySetRect(1f, 0.2f, 0.01f, 0.2f), Is.False);
        Assert.That(node.TrySetRect(0.2f, 1f, 0.2f, 0.01f), Is.False);
        Assert.That(node.TrySetRect(-0.2f, 0.2f, 0.2f, 0.2f), Is.False);
        Assert.That(node.x, Is.EqualTo(0.2f));
        Assert.That(node.w, Is.EqualTo(0.2f));
    }

    [Test]
    public void TrySetRect_AcceptsPartialOverflow()
    {
        var node = new RecognizeNode();
        Assert.That(node.TrySetRect(0.9f, 0.1f, 0.2f, 0.2f), Is.True);
        Assert.That(node.x, Is.EqualTo(0.9f));
        Assert.That(node.w, Is.EqualTo(0.2f));
    }

    [Test]
    public void TrySetRect_WritesLegalRect()
    {
        var node = new RecognizeNode();
        Assert.That(node.TrySetRect(0.1f, 0.2f, 0.3f, 0.4f), Is.True);
        Assert.That(node.x, Is.EqualTo(0.1f));
        Assert.That(node.y, Is.EqualTo(0.2f));
        Assert.That(node.w, Is.EqualTo(0.3f));
        Assert.That(node.h, Is.EqualTo(0.4f));
    }

    [Test]
    public void HitHandle_EdgesBeatInterior_SidesPreferHorizontal()
    {
        var box = new Rect(100f, 100f, 200f, 100f);
        Assert.That(RecognizeBoxDrag.HitHandle(box, new Vector2(100f, 100f)), Is.EqualTo(RecognizeBoxDrag.Handle.W));
        Assert.That(RecognizeBoxDrag.HitHandle(box, new Vector2(200f, 100f)), Is.EqualTo(RecognizeBoxDrag.Handle.N));
        Assert.That(RecognizeBoxDrag.HitHandle(box, new Vector2(100f, 150f)), Is.EqualTo(RecognizeBoxDrag.Handle.W));
        Assert.That(RecognizeBoxDrag.HitHandle(box, new Vector2(200f, 150f)), Is.EqualTo(RecognizeBoxDrag.Handle.Move));
        Assert.That(RecognizeBoxDrag.HitHandle(box, new Vector2(10f, 10f)), Is.EqualTo(RecognizeBoxDrag.Handle.None));
    }

    [Test]
    public void Propose_Move_ClampsInsideImage()
    {
        float x, y, w, h;
        RecognizeBoxDrag.Propose(
            RecognizeBoxDrag.Handle.Move, 0.4f, 0.4f, 0.3f, 0.3f,
            new Vector2(0.5f, 0.5f), new Vector2(2f, -1f),
            out x, out y, out w, out h);
        Assert.That(x + w, Is.EqualTo(1f).Within(0.0001f));
        Assert.That(y, Is.EqualTo(0f).Within(0.0001f));
        Assert.That(w, Is.EqualTo(0.3f));
        Assert.That(h, Is.EqualTo(0.3f));
    }

    [Test]
    public void Propose_ResizeE_KeepsLeftEdge()
    {
        float x, y, w, h;
        RecognizeBoxDrag.Propose(
            RecognizeBoxDrag.Handle.E, 0.2f, 0.2f, 0.3f, 0.2f,
            new Vector2(0.5f, 0.3f), new Vector2(0.8f, 0.3f),
            out x, out y, out w, out h);
        Assert.That(x, Is.EqualTo(0.2f));
        Assert.That(w, Is.EqualTo(0.6f).Within(0.0001f));
        Assert.That(y, Is.EqualTo(0.2f));
        Assert.That(h, Is.EqualTo(0.2f));
    }

    [Test]
    public void Propose_ResizeW_KeepsRightEdgeAtMinSize()
    {
        float x, y, w, h;
        RecognizeBoxDrag.Propose(
            RecognizeBoxDrag.Handle.W, 0.2f, 0.2f, 0.3f, 0.2f,
            new Vector2(0.2f, 0.3f), new Vector2(0.9f, 0.3f),
            out x, out y, out w, out h);
        Assert.That(x + w, Is.EqualTo(0.5f).Within(0.0001f));
        Assert.That(w, Is.EqualTo(0.01f).Within(0.0001f));
    }

    [Test]
    public void Propose_ResizeNW_KeepsBottomRight()
    {
        float x, y, w, h;
        RecognizeBoxDrag.Propose(
            RecognizeBoxDrag.Handle.NW, 0.2f, 0.2f, 0.4f, 0.4f,
            new Vector2(0.2f, 0.2f), new Vector2(0.3f, 0.3f),
            out x, out y, out w, out h);
        Assert.That(x + w, Is.EqualTo(0.6f).Within(0.0001f));
        Assert.That(y + h, Is.EqualTo(0.6f).Within(0.0001f));
        Assert.That(x, Is.EqualTo(0.3f).Within(0.0001f));
        Assert.That(y, Is.EqualTo(0.3f).Within(0.0001f));
    }
}

public sealed class RecognizeProjectFileTests
{
    string directory;

    [SetUp]
    public void SetUp()
    {
        directory = Path.Combine(Path.GetTempPath(), "uirecognize-project-tests");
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
    public void SaveThenLoad_KeepsHierarchyAndSelection()
    {
        var path = Path.Combine(directory, "Shop.uirecognize");
        var project = new RecognizeProject
        {
            ImageGuid = "abc",
            ImageWidth = 100,
            ImageHeight = 200,
            SelectedId = "n1",
        };
        project.Nodes.Add(new RecognizeNode { id = "root", name = "Shop.png", w = 1f, h = 1f });
        project.Nodes.Add(new RecognizeNode { id = "n1", parentId = "root", name = "Button1", x = 0.2f, siblingIndex = 1 });
        RecognizeProjectFile.Save(path, project);

        RecognizeProject loaded;
        string error;
        Assert.That(RecognizeProjectFile.TryLoad(path, out loaded, out error), Is.True, error);
        Assert.That(loaded.SelectedId, Is.EqualTo("n1"));
        Assert.That(loaded.Nodes[1].parentId, Is.EqualTo("root"));
        Assert.That(loaded.Nodes[1].x, Is.EqualTo(0.2f));
        Assert.That(File.ReadAllText(path), Does.Not.Contain("apiKey").IgnoreCase);
    }

    [Test]
    public void SaveThenLoad_KeepsTemplateFlagAndBindField()
    {
        var path = Path.Combine(directory, "Tpl.uirecognize");
        var project = new RecognizeProject { ImageGuid = "abc", ImageWidth = 100, ImageHeight = 100 };
        project.Nodes.Add(new RecognizeNode { id = "root", name = "Shop.png", w = 1f, h = 1f });
        project.Nodes.Add(new RecognizeNode { id = "n1", parentId = "root", name = "Slider1", typeId = "ui-slider" });
        project.Nodes.Add(new RecognizeNode
        {
            id = "n1/t1", parentId = "n1", name = "Fill", isTemplate = true, bindField = "fillRect",
        });
        RecognizeProjectFile.Save(path, project);

        RecognizeProject loaded;
        string error;
        Assert.That(RecognizeProjectFile.TryLoad(path, out loaded, out error), Is.True, error);
        Assert.That(loaded.Nodes[2].isTemplate, Is.True);
        Assert.That(loaded.Nodes[2].bindField, Is.EqualTo("fillRect"));
    }

    [Test]
    public void Version1File_StillLoads_AsNonTemplate()
    {
        var path = Path.Combine(directory, "old.uirecognize");
        File.WriteAllText(path,
            "{\n  \"version\": 1,\n  \"imageGuid\": \"abc\",\n  \"imageWidth\": 10,\n  \"imageHeight\": 10,\n"
            + "  \"selectedId\": \"\",\n  \"nodes\": [\n    {\n      \"id\": \"root\",\n      \"parentId\": \"\",\n"
            + "      \"name\": \"Shop.png\",\n      \"x\": 0,\n      \"y\": 0,\n      \"w\": 1,\n      \"h\": 1\n    }\n  ]\n}\n");

        RecognizeProject loaded;
        string error;
        Assert.That(RecognizeProjectFile.TryLoad(path, out loaded, out error), Is.True, error);
        Assert.That(loaded.Nodes[0].isTemplate, Is.False);
        Assert.That(loaded.Nodes[0].bindField, Is.Empty);
    }

    [Test]
    public void BrokenFile_FailsWithoutThrowing()
    {
        var path = Path.Combine(directory, "broken.uirecognize");
        File.WriteAllText(path, "{");
        RecognizeProject project;
        string error;
        Assert.That(RecognizeProjectFile.TryLoad(path, out project, out error), Is.False);
        Assert.That(project, Is.Null);
        Assert.That(error, Is.Not.Empty);
    }
}
