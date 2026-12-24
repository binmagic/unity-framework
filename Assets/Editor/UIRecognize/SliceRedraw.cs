/**
 * [INPUT]: 依赖切图的分组与像素尺寸
 * [OUTPUT]: 对外提供 SliceRedraw.Build 与 Prompt
 * [POS]: 切图的单张重绘请求,只构造不发送;报文里只有这一张切图,不带风格参考图
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System.IO;
using System.Text;
using UnityEngine.Networking;

/// <summary>
/// 把一张切图重绘成去掉边缘杂物的资源。报文里只有一张图。
/// </summary>
public static class SliceRedraw
{
    const string Boundary = "SliceRedrawBoundary";

    public static bool Build(
        ProviderConfig config,
        byte[] png,
        int width,
        int height,
        bool shadow,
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
            error = StyleImageRequest.UnsupportedProtocol;
            return false;
        }

        var endpoint = config.Endpoint.TrimEnd('/');
        var body = Body(config.Model, png, width, height, shadow);
        request = new UnityWebRequest(endpoint + "/v1/images/edits", UnityWebRequest.kHttpVerbPOST);
        request.uploadHandler = new UploadHandlerRaw(body);
        request.downloadHandler = new DownloadHandlerBuffer();
        request.SetRequestHeader("content-type", "multipart/form-data; boundary=" + Boundary);
        request.SetRequestHeader("authorization", "Bearer " + config.ApiKey);
        request.timeout = 120;
        return true;
    }

    public static byte[] Body(string model, byte[] png, int width, int height, bool shadow)
    {
        using (var stream = new MemoryStream())
        {
            Write(stream, Field("model", model));
            Write(stream, Field("prompt", Prompt(shadow)));
            Write(stream, Field("size", width + "x" + height));
            Write(stream, "--" + Boundary + "\r\nContent-Disposition: form-data; name=\"image\"; filename=\"slice.png\"\r\nContent-Type: image/png\r\n\r\n");
            stream.Write(png, 0, png.Length);
            Write(stream, "\r\n--" + Boundary + "--\r\n");
            return stream.ToArray();
        }
    }

    public static string Prompt(bool shadow)
    {
        if (shadow)
        {
            return "只保留一圈投影，中间保持空。去掉投影以外的内容。不新增任何文字。";
        }

        return "只保留这一个组件。去掉边缘带上的其他内容和残留投影。"
            + "形状、圆角、配色保持不变。不新增文字，也不抹掉图上原有的字。";
    }

    static string Field(string name, string value)
    {
        return "--" + Boundary + "\r\nContent-Disposition: form-data; name=\"" + name + "\"\r\n\r\n"
            + (value ?? string.Empty) + "\r\n";
    }

    static void Write(MemoryStream stream, string text)
    {
        var bytes = new UTF8Encoding(false).GetBytes(text);
        stream.Write(bytes, 0, bytes.Length);
    }
}
