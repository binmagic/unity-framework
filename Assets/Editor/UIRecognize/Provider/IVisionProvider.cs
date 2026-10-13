/**
 * [INPUT]: 依赖 UnityEngine.Networking 的 UnityWebRequest
 * [OUTPUT]: 对外提供 VisionRequest、ProviderConfig、IVisionProvider
 * [POS]: UIRecognize 的模型适配缝,Anthropic 是默认实现,换 OpenAI 兼容格式只加一个实现类
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using UnityEngine.Networking;

/// <summary>
/// 一次识图请求。图片以字节传入,适配器自己做 base64。
/// </summary>
public sealed class VisionRequest
{
    public string SystemPrompt;
    public string UserText;
    public byte[] ImageBytes;
    public string MediaType;
}

/// <summary>
/// 模型接口协议。决定请求路径、鉴权头与报文结构。
/// </summary>
public enum ModelProtocol
{
    OpenAI = 0,
    DeepSeek = 1,
    Gemini = 2,
    Anthropic = 3,
}

/// <summary>
/// 存在本机 EditorPrefs 的模型设置。ApiKey 不进仓库、不进生成文件。
/// </summary>
public sealed class ProviderConfig
{
    public ModelProtocol Protocol = ModelProtocol.Anthropic;
    public string Endpoint;
    public string Model;
    public string ApiKey;
}

/// <summary>
/// 视觉模型适配器。请求组装、正文提取、错误分类都收在实现类里。
/// </summary>
public interface IVisionProvider
{
    string Id { get; }
    UnityWebRequest BuildRequest(VisionRequest request, ProviderConfig config);
    string ExtractText(string responseBody);
    RecognizeUiError ClassifyError(UnityWebRequest request);
}
