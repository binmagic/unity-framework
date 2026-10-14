/**
 * [INPUT]: 依赖 UnityEngine.Networking,依赖 IVisionProvider,不引用 LitJson
 * [OUTPUT]: 对外提供 OpenAiCompatibleProvider、GeminiProvider 与 VisionProviders.Create
 * [POS]: UIRecognize 的协议适配层,按 ModelProtocol 选实现;OpenAI 与 DeepSeek 共用 chat/completions 报文;Gemini 取文本时跳过带 thought 标记的 part
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.Text;
using UnityEngine.Networking;

/// <summary>
/// 按配置里的协议类型挑适配器。
/// </summary>
public static class VisionProviders
{
    public static IVisionProvider Create(ProviderConfig config)
    {
        if (config == null)
        {
            return new AnthropicProvider();
        }

        switch (config.Protocol)
        {
            case ModelProtocol.OpenAI:
            case ModelProtocol.DeepSeek:
                return new OpenAiCompatibleProvider(config.Protocol);
            case ModelProtocol.Gemini:
                return new GeminiProvider();
            default:
                return new AnthropicProvider();
        }
    }

    public static string DefaultEndpoint(ModelProtocol protocol)
    {
        switch (protocol)
        {
            case ModelProtocol.OpenAI:
                return "https://api.openai.com";
            case ModelProtocol.DeepSeek:
                return "https://api.deepseek.com";
            case ModelProtocol.Gemini:
                return "https://generativelanguage.googleapis.com";
            default:
                return "https://api.anthropic.com";
        }
    }

    public static string DefaultModel(ModelProtocol protocol)
    {
        switch (protocol)
        {
            case ModelProtocol.OpenAI:
                return "gpt-4o";
            case ModelProtocol.DeepSeek:
                return "deepseek-chat";
            case ModelProtocol.Gemini:
                return "gemini-2.0-flash";
            default:
                return "claude-sonnet-4-5";
        }
    }

    /// <summary>
    /// 模型列表。Gemini 官方是 /v1beta/models,但中转网关通常只提供 OpenAI 兼容的 /v1/models,
    /// 所以 Gemini 协议下先试官方路径,404 时由调用方回退到 ModelsFallbackRequest。
    /// </summary>
    public static UnityWebRequest ModelsRequest(ProviderConfig config)
    {
        var endpoint = (config.Endpoint ?? string.Empty).TrimEnd('/');
        var path = config.Protocol == ModelProtocol.Gemini ? "/v1beta/models" : "/v1/models";
        return ModelsRequest(config, endpoint + path);
    }

    /// <summary>
    /// Gemini 风格的 /v1beta/models 在部分中转网关上不存在,回退到 OpenAI 兼容的 /v1/models。
    /// </summary>
    public static UnityWebRequest ModelsFallbackRequest(ProviderConfig config)
    {
        var endpoint = (config.Endpoint ?? string.Empty).TrimEnd('/');
        return ModelsRequest(config, endpoint + "/v1/models");
    }

    static UnityWebRequest ModelsRequest(ProviderConfig config, string url)
    {
        var key = config.ApiKey ?? string.Empty;
        var web = UnityWebRequest.Get(url);
        switch (config.Protocol)
        {
            case ModelProtocol.OpenAI:
            case ModelProtocol.DeepSeek:
                web.SetRequestHeader("authorization", "Bearer " + key);
                break;
            case ModelProtocol.Gemini:
                web.SetRequestHeader("x-goog-api-key", key);
                break;
            default:
                web.SetRequestHeader("x-api-key", key);
                web.SetRequestHeader("anthropic-version", "2023-06-01");
                break;
        }

        web.timeout = 30;
        return web;
    }

    public static int CountModels(string body)
    {
        var text = body ?? string.Empty;
        var count = 0;
        var at = 0;
        while (true)
        {
            at = text.IndexOf("\"id\":", at, StringComparison.Ordinal);
            if (at < 0)
            {
                break;
            }

            count++;
            at += 5;
        }

        if (count > 0)
        {
            return count;
        }

        at = 0;
        while (true)
        {
            at = text.IndexOf("\"name\":", at, StringComparison.Ordinal);
            if (at < 0)
            {
                return count;
            }

            count++;
            at += 7;
        }
    }

    internal static string Quote(string value)
    {
        var text = value ?? string.Empty;
        return "\"" + text.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\n", "\\n").Replace("\r", "\\r") + "\"";
    }

    internal static string ReadQuoted(string body, string marker, int from)
    {
        string value;
        int next;
        if (!TryReadQuoted(body, marker, from, out value, out next))
        {
            throw new RecognizeUiException(RecognizeUiError.MalformedResponse, "响应里没有文本");
        }

        return value;
    }

    internal static bool TryReadQuoted(string body, string marker, int from, out string value, out int next)
    {
        value = string.Empty;
        next = from;
        var start = (body ?? string.Empty).IndexOf(marker, from < 0 ? 0 : from, StringComparison.Ordinal);
        if (start < 0)
        {
            return false;
        }

        start = body.IndexOf('"', start + marker.Length);
        if (start < 0)
        {
            throw new RecognizeUiException(RecognizeUiError.MalformedResponse, "响应文本格式不对");
        }

        var builder = new StringBuilder();
        for (var i = start + 1; i < body.Length; i++)
        {
            var ch = body[i];
            if (ch == '"')
            {
                value = builder.ToString();
                next = i + 1;
                return true;
            }

            if (ch != '\\' || i + 1 >= body.Length)
            {
                builder.Append(ch);
                continue;
            }

            var escaped = body[++i];
            builder.Append(escaped == 'n' ? '\n' : escaped == 'r' ? '\r' : escaped == 't' ? '\t' : escaped);
        }

        throw new RecognizeUiException(RecognizeUiError.MalformedResponse, "响应文本没有结束");
    }

    internal static RecognizeUiError Classify(UnityWebRequest request)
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
}

/// <summary>
/// OpenAI 与 DeepSeek 共用的 chat/completions。图片走 image_url 的 data URI。
/// </summary>
public sealed class OpenAiCompatibleProvider : IVisionProvider
{
    readonly ModelProtocol protocol;

    public OpenAiCompatibleProvider(ModelProtocol protocol)
    {
        this.protocol = protocol;
    }

    public string Id { get { return protocol == ModelProtocol.DeepSeek ? "deepseek" : "openai"; } }

    public UnityWebRequest BuildRequest(VisionRequest request, ProviderConfig config)
    {
        var prompt = string.IsNullOrEmpty(request.UserText) ? "识别这张界面图里的 UI 组件。" : request.UserText;
        var dataUri = "data:" + request.MediaType + ";base64," + Convert.ToBase64String(request.ImageBytes ?? new byte[0]);
        var json = new StringBuilder();
        json.Append("{\"model\":").Append(VisionProviders.Quote(config.Model));
        json.Append(",\"max_tokens\":8192,\"messages\":[");
        json.Append("{\"role\":\"system\",\"content\":").Append(VisionProviders.Quote(request.SystemPrompt)).Append("},");
        json.Append("{\"role\":\"user\",\"content\":[");
        json.Append("{\"type\":\"text\",\"text\":").Append(VisionProviders.Quote(prompt)).Append("},");
        json.Append("{\"type\":\"image_url\",\"image_url\":{\"url\":").Append(VisionProviders.Quote(dataUri)).Append("}}");
        json.Append("]}]}");

        var endpoint = (config.Endpoint ?? string.Empty).TrimEnd('/');
        var web = new UnityWebRequest(endpoint + "/v1/chat/completions", UnityWebRequest.kHttpVerbPOST);
        web.uploadHandler = new UploadHandlerRaw(Encoding.UTF8.GetBytes(json.ToString()));
        web.downloadHandler = new DownloadHandlerBuffer();
        web.SetRequestHeader("content-type", "application/json");
        web.SetRequestHeader("authorization", "Bearer " + (config.ApiKey ?? string.Empty));
        web.timeout = 120;
        return web;
    }

    public string ExtractText(string responseBody)
    {
        var body = responseBody ?? string.Empty;
        var choices = body.IndexOf("\"choices\"", StringComparison.Ordinal);
        return VisionProviders.ReadQuoted(body, "\"content\":", choices);
    }

    public RecognizeUiError ClassifyError(UnityWebRequest request)
    {
        return VisionProviders.Classify(request);
    }
}

/// <summary>
/// Gemini generateContent。图片走 inline_data,Key 放 x-goog-api-key。
/// </summary>
public sealed class GeminiProvider : IVisionProvider
{
    public string Id { get { return "gemini"; } }

    public UnityWebRequest BuildRequest(VisionRequest request, ProviderConfig config)
    {
        var prompt = string.IsNullOrEmpty(request.UserText) ? "识别这张界面图里的 UI 组件。" : request.UserText;
        var json = new StringBuilder();
        json.Append("{\"systemInstruction\":{\"parts\":[{\"text\":").Append(VisionProviders.Quote(request.SystemPrompt)).Append("}]},");
        json.Append("\"contents\":[{\"role\":\"user\",\"parts\":[");
        json.Append("{\"text\":").Append(VisionProviders.Quote(prompt)).Append("},");
        json.Append("{\"inline_data\":{\"mime_type\":").Append(VisionProviders.Quote(request.MediaType));
        json.Append(",\"data\":").Append(VisionProviders.Quote(Convert.ToBase64String(request.ImageBytes ?? new byte[0]))).Append("}}");
        json.Append("]}]}");

        var endpoint = (config.Endpoint ?? string.Empty).TrimEnd('/');
        var url = endpoint + "/v1beta/models/" + (config.Model ?? string.Empty) + ":generateContent";
        var web = new UnityWebRequest(url, UnityWebRequest.kHttpVerbPOST);
        web.uploadHandler = new UploadHandlerRaw(Encoding.UTF8.GetBytes(json.ToString()));
        web.downloadHandler = new DownloadHandlerBuffer();
        web.SetRequestHeader("content-type", "application/json");
        web.SetRequestHeader("x-goog-api-key", config.ApiKey ?? string.Empty);
        web.timeout = 120;
        return web;
    }

    public string ExtractText(string responseBody)
    {
        var body = responseBody ?? string.Empty;
        var from = body.IndexOf("\"candidates\"", StringComparison.Ordinal);
        if (from < 0)
        {
            from = 0;
        }

        // 思考段是散文,答案是 JSON。不靠 thought 标记的位置判断:
        // 标记夹在两个 "text" 之间,按位置切分总会把它算进相邻的那一段。
        string fallback = null;
        while (from < body.Length)
        {
            string text;
            int next;
            if (!VisionProviders.TryReadQuoted(body, "\"text\":", from, out text, out next))
            {
                break;
            }

            fallback = text;
            if (text.TrimStart().StartsWith("{", StringComparison.Ordinal))
            {
                return text;
            }

            from = next;
        }

        if (fallback != null)
        {
            return fallback;
        }

        throw new RecognizeUiException(RecognizeUiError.MalformedResponse, "响应里没有文本");
    }

    public RecognizeUiError ClassifyError(UnityWebRequest request)
    {
        return VisionProviders.Classify(request);
    }
}
