/**
 * [INPUT]: 依赖 NUnit.Framework,依赖 SliceKind、SliceRect、SlicePlan 与 SliceRedraw
 * [OUTPUT]: 对外提供切图分组、收紧、文件名和重绘报文的 EditMode 测试
 * [POS]: UIRecognize 测试层,锁住九宫格分组、宿主框收紧不写回、阴影文件名和单图报文
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.Collections.Generic;
using System.Text;
using NUnit.Framework;
using UnityEngine;

public sealed class SliceTests
{
    [Test]
    public void Classify_SplitsByType()
    {
        Assert.That(SliceKind.Classify("ui-button", false, false), Is.EqualTo(SliceGroup.Sliced));
        Assert.That(SliceKind.Classify("ui-icon", false, false), Is.EqualTo(SliceGroup.Whole));
        Assert.That(SliceKind.Classify("ui-raw-image", false, false), Is.EqualTo(SliceGroup.Raw));
        Assert.That(SliceKind.Classify("ui-text", false, false), Is.EqualTo(SliceGroup.None));
    }

    [Test]
    public void Classify_InnerLabelIsSkipped()
    {
        Assert.That(SliceKind.Classify("ui-button", false, true), Is.EqualTo(SliceGroup.None));
    }

    [Test]
    public void Tighten_PullsTheProtrudingEdge()
    {
        bool ok;
        var rect = SliceRect.Tighten(new Rect(0, 10, 100, 40), new Rect(20, 0, 200, 100), out ok);
        Assert.That(ok, Is.True);
        Assert.That(rect.x, Is.EqualTo(20));
        Assert.That(rect.y, Is.EqualTo(10));
        Assert.That(rect.width, Is.EqualTo(80));
    }

    [Test]
    public void Tighten_HostInsideShadow_StaysPut()
    {
        bool ok;
        var host = new Rect(20, 20, 40, 30);
        var rect = SliceRect.Tighten(host, new Rect(10, 10, 80, 60), out ok);
        Assert.That(ok, Is.True);
        Assert.That(rect, Is.EqualTo(host));
    }

    [Test]
    public void Tighten_GivesUpWhenNothingRemains()
    {
        bool ok;
        var host = new Rect(0, 0, 10, 10);
        var rect = SliceRect.Tighten(host, new Rect(10, 0, 5, 5), out ok);
        Assert.That(ok, Is.False);
        Assert.That(rect, Is.EqualTo(host));
    }

    [Test]
    public void Plan_ShadowNameUsesLargestHost()
    {
        var items = SlicePlan.Build(new List<RecognizeNode>
        {
            Node("s", "ui-shadow", string.Empty, 0f, 0f, 1f, 1f),
            Node("small", "ui-button", "s", 0.1f, 0.1f, 0.2f, 0.2f),
            Node("big", "ui-button", "s", 0.4f, 0.4f, 0.5f, 0.5f),
        }, 100, 100, "Assets", "Shop");
        var shadow = Find(items, "_shadow.png");
        Assert.That(shadow.fileName, Does.Contain("big_shadow.png"));
    }

    [Test]
    public void Plan_ShadowWithoutHost_UsesOwnName()
    {
        var items = SlicePlan.Build(new List<RecognizeNode>
        {
            Node("glow", "ui-shadow", string.Empty, 0f, 0f, 0.5f, 0.5f),
        }, 100, 100, "Assets", "Shop");
        Assert.That(System.IO.Path.GetFileName(items[0].fileName), Is.EqualTo("glow_shadow.png"));
    }

    [Test]
    public void Plan_DoesNotChangeNodeRects()
    {
        var node = Node("b", "ui-button", "s", 0.2f, 0.2f, 0.3f, 0.3f);
        SlicePlan.Build(new List<RecognizeNode>
        {
            Node("s", "ui-shadow", string.Empty, 0f, 0f, 1f, 1f),
            node,
        }, 100, 100, "Assets", "Shop");
        Assert.That(node.x, Is.EqualTo(0.2f));
        Assert.That(node.w, Is.EqualTo(0.3f));
    }

    [Test]
    public void Redraw_SendsOnlyOneImage()
    {
        var body = SliceRedraw.Body("gpt-image-1", new byte[] { 1, 2, 3 }, 40, 20, false);
        var text = Encoding.UTF8.GetString(body);
        Assert.That(Count(text, "name=\"image\""), Is.EqualTo(1));
        Assert.That(text, Does.Contain("40x20"));
        Assert.That(text, Does.Not.Contain("style.png"));
    }

    static SliceItem Find(List<SliceItem> items, string token)
    {
        for (var i = 0; i < items.Count; i++)
        {
            if (items[i].fileName.Contains(token))
            {
                return items[i];
            }
        }

        return null;
    }

    static RecognizeNode Node(string name, string typeId, string parentId, float x, float y, float w, float h)
    {
        return new RecognizeNode
        {
            id = name,
            parentId = parentId,
            name = name,
            typeId = typeId,
            x = x,
            y = y,
            w = w,
            h = h,
        };
    }

    static int Count(string text, string token)
    {
        var count = 0;
        var at = 0;
        while ((at = text.IndexOf(token, at, System.StringComparison.Ordinal)) >= 0)
        {
            count++;
            at += token.Length;
        }

        return count;
    }
}
