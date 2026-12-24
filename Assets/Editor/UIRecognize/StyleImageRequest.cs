/**
 * [INPUT]: 依赖 ProviderConfig 的生图配置,依赖 StyleSnapshot 与 StylePrompt
 * [OUTPUT]: 对外提供 StyleImageRequest.TryBuild 与 Multipart
 * [POS]: 风格参考生图的请求组装,只构造不发送;协议只作闸,不换路径与鉴权
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.IO;
using System.Text;
using UnityEngine.Networking;

/// <summary>
/// 组装 OpenAI 兼容的 /v1/images/edits 请求。两个 image part 分别是布局原图和风格参考图。
/// </summary>
public static class StyleImageRequest
{
    const string Boundary = "StyleImageBoundary";

    public const string UnsupportedProtocol =
        "生图配置的协议不会改变这条请求的路径和鉴权，风格参考生图只支持 OpenAI 兼容协议。中转网关请把协议留在 OpenAI，只改 Endpoint。";

    public static bool TryBuild(
        ProviderConfig config,
        StyleSnapshot snapshot,
        byte[] stylePng,
        string note,
        out UnityWebRequest request,
        out string error)
    {
        request = null;
        error = string.Empty;
        if (config == null
            || string.IsNullOrEmpty(config.Endpoint)
            || string.IsNullOrEmpty(config.Model)
            || string.IsNullOrEmpty(config.ApiKey))
        {
            error = "请先在「生图配置」里保存";
            return false;
        }

        if (config.Protocol != ModelProtocol.OpenAI)
        {
            error = UnsupportedProtocol;
            return false;
        }

        if (stylePng == null || stylePng.Length == 0)
        {
            error = "请先选择风格参考图";
            return false;
        }

        if (snapshot == null || snapshot.imagePng == null || snapshot.imagePng.Length == 0)
        {
            error = "找不到布局原图";
            return false;
        }

        var endpoint = config.Endpoint.TrimEnd('/');
        var prompt = StylePrompt.Build(snapshot, note);
        var body = Multipart(config.Model, prompt, snapshot, stylePng);
        request = new UnityWebRequest(endpoint + "/v1/images/edits", UnityWebRequest.kHttpVerbPOST);
        request.uploadHandler = new UploadHandlerRaw(body);
        request.downloadHandler = new DownloadHandlerBuffer();
        request.SetRequestHeader("content-type", "multipart/form-data; boundary=" + Boundary);
        request.SetRequestHeader("authorization", "Bearer " + config.ApiKey);
        request.timeout = 120;
        return true;
    }

    /// <summary>
    /// png 按原始字节写入。不能先拼成字符串,否则像素里的非 UTF-8 字节会被改写。
    /// </summary>
    public static byte[] Multipart(string model, string prompt, StyleSnapshot snapshot, byte[] stylePng)
    {
        var name = string.IsNullOrEmpty(snapshot.imageName) ? "image" : snapshot.imageName;
        using (var stream = new MemoryStream())
        {
            WriteField(stream, "model", model);
            WriteField(stream, "prompt", prompt);
            if (snapshot.imageWidth > 0 && snapshot.imageHeight > 0)
            {
                WriteField(stream, "size", snapshot.imageWidth + "x" + snapshot.imageHeight);
            }

            WriteFile(stream, name + ".png", snapshot.imagePng);
            WriteFile(stream, "style.png", stylePng);
            Write(stream, "--" + Boundary + "--\r\n");
            return stream.ToArray();
        }
    }

    static void WriteField(MemoryStream stream, string name, string value)
    {
        Write(stream, "--" + Boundary + "\r\nContent-Disposition: form-data; name=\"" + name + "\"\r\n\r\n");
        Write(stream, value ?? string.Empty);
        Write(stream, "\r\n");
    }

    static void WriteFile(MemoryStream stream, string fileName, byte[] png)
    {
        Write(stream, "--" + Boundary + "\r\nContent-Disposition: form-data; name=\"image\"; filename=\""
            + fileName + "\"\r\nContent-Type: image/png\r\n\r\n");
        stream.Write(png, 0, png.Length);
        Write(stream, "\r\n");
    }

    static void Write(MemoryStream stream, string text)
    {
        var bytes = new UTF8Encoding(false).GetBytes(text);
        stream.Write(bytes, 0, bytes.Length);
    }
}
