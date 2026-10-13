/**
 * [INPUT]: 依赖 UnityEngine.Networking,依赖 IVisionProvider,不引用 LitJson
 * [OUTPUT]: 对外提供 AnthropicProvider,用 messages 接口发送 base64 图片块
 * [POS]: UIRecognize 的默认视觉模型实现,只负责 HTTP 报文,不负责泵送与重试
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.Text;
using UnityEngine.Networking;

/// <summary>
/// Anthropic Messages API。图片走 image.source.base64,响应取 content[0].text。
/// </summary>
public sealed class AnthropicProvider : IVisionProvider
{
    public string Id { get { return "anthropic"; } }

    public UnityWebRequest BuildRequest(VisionRequest request, ProviderConfig config)
    {
        var prompt = string.IsNullOrEmpty(request.UserText) ? "识别这张界面图里的 UI 组件。" : request.UserText;
        var json = new StringBuilder();
        json.Append("{\"model\":").Append(Quote(config.Model));
        json.Append(",\"max_tokens\":8192");
        json.Append(",\"system\":").Append(Quote(request.SystemPrompt));
        json.Append(",\"messages\":[{\"role\":\"user\",\"content\":[");
        json.Append("{\"type\":\"image\",\"source\":{\"type\":\"base64\",\"media_type\":").Append(Quote(request.MediaType));
        json.Append(",\"data\":").Append(Quote(Convert.ToBase64String(request.ImageBytes ?? new byte[0]))).Append("}},");
        json.Append("{\"type\":\"text\",\"text\":").Append(Quote(prompt)).Append("}]}]}");
        var body = Encoding.UTF8.GetBytes(json.ToString());
        var endpoint = (config.Endpoint ?? string.Empty).TrimEnd('/');
        var web = new UnityWebRequest(endpoint + "/v1/messages", UnityWebRequest.kHttpVerbPOST);
        web.uploadHandler = new UploadHandlerRaw(body);
        web.downloadHandler = new DownloadHandlerBuffer();
        web.SetRequestHeader("content-type", "application/json");
        web.SetRequestHeader("x-api-key", config.ApiKey ?? string.Empty);
        web.SetRequestHeader("anthropic-version", "2023-06-01");
        web.timeout = 120;
        return web;
    }

    public string ExtractText(string responseBody)
    {
        var body = responseBody ?? string.Empty;
        var content = body.IndexOf("\"content\"", StringComparison.Ordinal);
        var marker = "\"text\":";
        var start = body.IndexOf(marker, content < 0 ? 0 : content, StringComparison.Ordinal);
        if (start < 0)
        {
            throw new RecognizeUiException(RecognizeUiError.MalformedResponse, "响应里没有文本");
        }

        start = body.IndexOf('"', start + marker.Length);
        if (start < 0)
        {
            throw new RecognizeUiException(RecognizeUiError.MalformedResponse, "响应文本格式不对");
        }

        var value = new StringBuilder();
        for (var i = start + 1; i < body.Length; i++)
        {
            var ch = body[i];
            if (ch == '"')
            {
                return value.ToString();
            }

            if (ch != '\\' || i + 1 >= body.Length)
            {
                value.Append(ch);
                continue;
            }

            var escaped = body[++i];
            value.Append(escaped == 'n' ? '\n' : escaped == 'r' ? '\r' : escaped == 't' ? '\t' : escaped);
        }

        throw new RecognizeUiException(RecognizeUiError.MalformedResponse, "响应文本没有结束");
    }

    public RecognizeUiError ClassifyError(UnityWebRequest request)
    {
        var code = request.responseCode;
        var body = request.downloadHandler != null ? request.downloadHandler.text : string.Empty;
        if (code == 401 || code == 403)
        {
            return RecognizeUiError.ProviderAuthFailed;
        }

        if (code == 400 && body != null && body.IndexOf("image", StringComparison.OrdinalIgnoreCase) >= 0)
        {
            return RecognizeUiError.ModelImageUnsupported;
        }

        if (code == 400)
        {
            return RecognizeUiError.MalformedResponse;
        }

        if (code == 429 || code >= 500)
        {
            return RecognizeUiError.ProviderUnavailable;
        }

        return RecognizeUiError.NetworkFailed;
    }

    static string Quote(string value)
    {
        var text = value ?? string.Empty;
        return "\"" + text.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\n", "\\n").Replace("\r", "\\r") + "\"";
    }
}
