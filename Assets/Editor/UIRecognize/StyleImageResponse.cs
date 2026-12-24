/**
 * [INPUT]: 依赖生图接口返回的 JSON 正文
 * [OUTPUT]: 对外提供 StyleImageResponse.TryReadPng
 * [POS]: 风格参考生图的响应解析,只认 b64_json,解析失败不抛异常
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;

/// <summary>
/// 从 images/edits 的响应里取出 png 字节。
/// </summary>
public static class StyleImageResponse
{
    public static bool TryReadPng(string json, out byte[] png)
    {
        png = null;
        var encoded = ReadField(json);
        if (string.IsNullOrEmpty(encoded))
        {
            return false;
        }

        try
        {
            png = Convert.FromBase64String(encoded);
        }
        catch (FormatException)
        {
            png = null;
            return false;
        }

        return png.Length > 0;
    }

    static string ReadField(string json)
    {
        var marker = "\"b64_json\":";
        var text = json ?? string.Empty;
        var start = text.IndexOf(marker, StringComparison.Ordinal);
        if (start < 0)
        {
            return string.Empty;
        }

        start = text.IndexOf('"', start + marker.Length);
        var end = start < 0 ? -1 : text.IndexOf('"', start + 1);
        return start < 0 || end < 0 ? string.Empty : text.Substring(start + 1, end - start - 1);
    }
}
