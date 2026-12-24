/**
 * [INPUT]: 依赖 NUnit.Framework,依赖 GeminiProvider 的响应取文本
 * [OUTPUT]: 对外提供 Gemini 思考段与答案段的 EditMode 测试
 * [POS]: UIRecognize 测试层,锁住思考模型把推理过程放在第一个 part 时仍能取到 JSON
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using NUnit.Framework;

public sealed class GeminiResponseTests
{
    readonly GeminiProvider provider = new GeminiProvider();

    [Test]
    public void ExtractText_SkipsThoughtPart()
    {
        var body = "{\"candidates\":[{\"content\":{\"parts\":["
            + "{\"text\":\"**Analysis** 先分析\",\"thought\": true},"
            + "{\"text\":\"{\\\"elements\\\":[]}\"}]}}]}";
        Assert.That(provider.ExtractText(body), Is.EqualTo("{\"elements\":[]}"));
    }

    [Test]
    public void ExtractText_SkipsThoughtMarkedBeforeText()
    {
        var body = "{\"candidates\":[{\"content\":{\"parts\":["
            + "{\"thought\": true,\"text\":\"**Analysis** 先分析},"
            + "{\"text\":\"{\\\"elements\\\":[]}\"}]}}]}";
        Assert.That(provider.ExtractText(body), Is.EqualTo("{\"elements\":[]}"));
    }

    [Test]
    public void ExtractText_WithoutThought_KeepsFirstPart()
    {
        var body = "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"{\\\"elements\\\":[]}\"}]}}]}";
        Assert.That(provider.ExtractText(body), Is.EqualTo("{\"elements\":[]}"));
    }
}
