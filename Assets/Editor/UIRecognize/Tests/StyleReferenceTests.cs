/**
 * [INPUT]: 依赖 NUnit.Framework,依赖 StyleSnapshot、StylePrompt、StyleImageRequest 与 StyleImageResponse
 * [OUTPUT]: 对外提供风格参考生图的 EditMode 测试
 * [POS]: UIRecognize 测试层,锁住快照过滤、像素换算、提示词、multipart 与失败不覆盖
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.Collections.Generic;
using System.Text;
using NUnit.Framework;
using UnityEngine;

public sealed class StyleReferenceTests
{
    [Test]
    public void ToPixels_RoundsAndClamps()
    {
        int x;
        int y;
        int w;
        int h;
        StyleSnapshot.ToPixels(0.5f, 0.25f, 0.1f, 0.2f, 1000, 800, out x, out y, out w, out h);
        Assert.That(x, Is.EqualTo(500));
        Assert.That(y, Is.EqualTo(200));
        Assert.That(w, Is.EqualTo(100));
        Assert.That(h, Is.EqualTo(160));
    }

    [Test]
    public void ToPixels_SizeIsAtLeastOne()
    {
        int x;
        int y;
        int w;
        int h;
        StyleSnapshot.ToPixels(0f, 0f, 0.0001f, 0.0001f, 100, 100, out x, out y, out w, out h);
        Assert.That(w, Is.EqualTo(1));
        Assert.That(h, Is.EqualTo(1));
    }

    [Test]
    public void Capture_DropsRootAndTemplate_KeepsInnerLabelAndUnknown()
    {
        var texture = new Texture2D(2, 2);
        texture.SetPixel(0, 0, Color.white);
        texture.Apply();
        string error;
        var snapshot = StyleSnapshot.Capture(texture, 100, 50, string.Empty, new List<RecognizeNode>
        {
            Node("root", false, false, false),
            Node("Fill", true, false, false),
            Node("标题", false, true, false),
            Node("未知块", false, false, true),
        }, null, out error);

        Assert.That(error, Is.Empty);
        Assert.That(snapshot.nodes.Count, Is.EqualTo(2));
        Assert.That(snapshot.nodes[0].name, Is.EqualTo("标题"));
        Assert.That(snapshot.nodes[0].isInnerLabel, Is.True);
        Assert.That(snapshot.nodes[1].isUnknown, Is.True);
        Object.DestroyImmediate(texture);
    }

    [Test]
    public void Prompt_PutsNoteLastAndSkipsEmpty()
    {
        var snapshot = Snapshot("开始");
        var text = StylePrompt.Build(snapshot, "  偏冷色  ");
        Assert.That(text, Does.Contain("不要抄它上面的文字"));
        Assert.That(text, Does.Contain("「开始」必须原样绘制"));
        Assert.That(text, Does.Contain("100×200"));
        Assert.That(text.IndexOf("补充说明：偏冷色"), Is.GreaterThan(text.IndexOf("不要抄它上面的文字")));

        var empty = StylePrompt.Build(Snapshot(string.Empty), "  ");
        Assert.That(empty, Does.Contain("（无文案）"));
        Assert.That(empty, Does.Not.Contain("补充说明"));
    }

    [Test]
    public void Multipart_CarriesBothImagesAndModel()
    {
        var snapshot = Snapshot("开始");
        snapshot.imagePng = new byte[] { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A };
        var style = new byte[] { 0x89, 0x50, 0x4E, 0x47, 0xFF, 0x01 };
        var body = StyleImageRequest.Multipart("gpt-image-1", "提示", snapshot, style);
        var text = Encoding.UTF8.GetString(body);

        Assert.That(Count(text, "name=\"image\""), Is.EqualTo(2));
        Assert.That(text, Does.Contain("name=\"model\""));
        Assert.That(text, Does.Contain("name=\"size\""));
        Assert.That(text, Does.Contain("100x200"));
        Assert.That(text, Does.Contain("gpt-image-1"));
        Assert.That(text, Does.Contain("提示"));
        Assert.That(IndexOf(body, snapshot.imagePng), Is.GreaterThanOrEqualTo(0));
        Assert.That(IndexOf(body, style), Is.GreaterThan(IndexOf(body, snapshot.imagePng)));
    }

    [Test]
    public void TryBuild_RejectsNonOpenAi()
    {
        UnityEngine.Networking.UnityWebRequest request;
        string error;
        var config = new ProviderConfig
        {
            Protocol = ModelProtocol.Gemini,
            Endpoint = "https://example.test",
            Model = "gemini",
            ApiKey = "key",
        };
        var built = StyleImageRequest.TryBuild(config, Snapshot("开始"), new byte[] { 1 }, string.Empty,
            out request, out error);
        Assert.That(built, Is.False);
        Assert.That(request, Is.Null);
        Assert.That(error, Does.Contain("OpenAI"));
    }

    [Test]
    public void TryReadPng_MissingFieldReturnsFalse()
    {
        byte[] png;
        Assert.That(StyleImageResponse.TryReadPng("{\"error\":\"nope\"}", out png), Is.False);
        Assert.That(png, Is.Null);
    }

    [Test]
    public void TryReadPng_DecodesField()
    {
        byte[] png;
        var ok = StyleImageResponse.TryReadPng("{\"data\":[{\"b64_json\":\"YWI=\"}]}", out png);
        Assert.That(ok, Is.True);
        Assert.That(png, Is.EqualTo(new byte[] { 0x61, 0x62 }));
    }

    static StyleSnapshot Snapshot(string text)
    {
        var snapshot = new StyleSnapshot();
        snapshot.imagePng = new byte[] { 1, 2, 3 };
        snapshot.imageName = "Shop";
        snapshot.imageWidth = 100;
        snapshot.imageHeight = 200;
        snapshot.nodes.Add(new StyleNode
        {
            name = "Button1",
            displayNameZh = "按钮",
            text = text,
            x = 1,
            y = 2,
            w = 3,
            h = 4,
        });
        return snapshot;
    }

    static RecognizeNode Node(string name, bool template, bool inner, bool unknown)
    {
        return new RecognizeNode
        {
            id = name == "root" ? RecognizeTree.RootId : name,
            name = name,
            typeId = "ui-button",
            isTemplate = template,
            isInnerLabel = inner,
            isUnknown = unknown,
            x = 0.1f,
            y = 0.1f,
            w = 0.2f,
            h = 0.2f,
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

    static int IndexOf(byte[] body, byte[] needle)
    {
        for (var i = 0; i <= body.Length - needle.Length; i++)
        {
            var matched = true;
            for (var j = 0; j < needle.Length; j++)
            {
                if (body[i + j] != needle[j])
                {
                    matched = false;
                    break;
                }
            }

            if (matched)
            {
                return i;
            }
        }

        return -1;
    }
}
