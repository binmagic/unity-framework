/**
 * [INPUT]: 依赖 UiElementDraft 与 RecognizeUiError,不引用 LitJson
 * [OUTPUT]: 对外提供 RecognizeUiResponseParser.Parse,把模型文本收成元素草稿
 * [POS]: UIRecognize 的响应清洗口,非法 JSON 与空列表分成两个错误码,避免把格式错误说成图里没 UI
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.Collections.Generic;
using System.Globalization;

/// <summary>
/// 剥掉 markdown 围栏后解析 elements。空数组合法,由调用方决定是否算 RecognitionEmpty。
/// </summary>
public static class RecognizeUiResponseParser
{
    public static List<UiElementDraft> Parse(string raw)
    {
        var text = StripFence(raw);
        Dictionary<string, object> json;
        try
        {
            json = new ResponseJson(text).ReadObject();
        }
        catch (Exception ex)
        {
            throw new RecognizeUiException(RecognizeUiError.MalformedResponse, ex.Message);
        }

        if (!json.ContainsKey("elements") || !(json["elements"] is List<object>))
        {
            throw new RecognizeUiException(
                RecognizeUiError.MalformedResponse,
                RecognizeUiErrorText.ToUserMessage(RecognizeUiError.MalformedResponse));
        }

        var drafts = new List<UiElementDraft>();
        foreach (var entry in (List<object>)json["elements"])
        {
            var item = entry as Dictionary<string, object>;
            if (item == null)
            {
                continue;
            }

            drafts.Add(new UiElementDraft
            {
                type = Text(item, "type"),
                x = Float(item, "x"),
                y = Float(item, "y"),
                w = Float(item, "w"),
                h = Float(item, "h"),
                text = Text(item, "text"),
                shape = Text(item, "shape"),
                textScale = Float(item, "textScale"),
                nearInput = Bool(item, "nearInput"),
            });
        }

        return drafts;
    }

    public static string StripFence(string raw)
    {
        var text = (raw ?? string.Empty).Trim();
        if (!text.StartsWith("```", StringComparison.Ordinal))
        {
            return text;
        }

        var firstBreak = text.IndexOf('\n');
        if (firstBreak < 0)
        {
            return text;
        }

        text = text.Substring(firstBreak + 1);
        var end = text.LastIndexOf("```", StringComparison.Ordinal);
        if (end >= 0)
        {
            text = text.Substring(0, end);
        }

        return text.Trim();
    }

    static string Text(Dictionary<string, object> item, string key)
    {
        return item.ContainsKey(key) && item[key] != null ? item[key].ToString() : string.Empty;
    }

    static bool Bool(Dictionary<string, object> item, string key)
    {
        if (!item.ContainsKey(key) || item[key] == null)
        {
            return false;
        }

        if (item[key] is bool)
        {
            return (bool)item[key];
        }

        return string.Equals(item[key].ToString(), "true", StringComparison.OrdinalIgnoreCase);
    }

    static float Float(Dictionary<string, object> item, string key)
    {
        if (!item.ContainsKey(key) || item[key] == null)
        {
            return float.NaN;
        }

        float value;
        return float.TryParse(item[key].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out value)
            ? value : float.NaN;
    }

    sealed class ResponseJson
    {
        readonly string text;
        int index;

        public ResponseJson(string text)
        {
            this.text = text ?? string.Empty;
        }

        public Dictionary<string, object> ReadObject()
        {
            Skip();
            Expect('{');
            var map = new Dictionary<string, object>();
            Skip();
            if (Peek('}'))
            {
                index++;
                return map;
            }

            while (index < text.Length)
            {
                map[ReadString()] = ReadAfterColon();
                Skip();
                if (Peek('}'))
                {
                    index++;
                    return map;
                }

                Expect(',');
            }

            throw new FormatException("对象没有结束");
        }

        object ReadAfterColon()
        {
            Skip();
            Expect(':');
            return ReadValue();
        }

        object ReadValue()
        {
            Skip();
            if (Peek('"')) return ReadString();
            if (Peek('{')) return ReadObject();
            if (Peek('[')) return ReadArray();
            if (text.IndexOf("true", index, StringComparison.Ordinal) == index) { index += 4; return true; }
            if (text.IndexOf("false", index, StringComparison.Ordinal) == index) { index += 5; return false; }
            var start = index;
            while (index < text.Length && "0123456789+-.".IndexOf(text[index]) >= 0) index++;
            return text.Substring(start, index - start);
        }

        List<object> ReadArray()
        {
            Expect('[');
            var list = new List<object>();
            Skip();
            if (Peek(']')) { index++; return list; }
            while (index < text.Length)
            {
                list.Add(ReadValue());
                Skip();
                if (Peek(']')) { index++; return list; }
                Expect(',');
            }

            throw new FormatException("数组没有结束");
        }

        string ReadString()
        {
            Expect('"');
            var value = new System.Text.StringBuilder();
            while (index < text.Length)
            {
                var ch = text[index++];
                if (ch == '"') return value.ToString();
                if (ch != '\\' || index >= text.Length) { value.Append(ch); continue; }
                var escaped = text[index++];
                value.Append(escaped == 'n' ? '\n' : escaped == 'r' ? '\r' : escaped);
            }

            throw new FormatException("字符串没有结束");
        }

        void Skip() { while (index < text.Length && char.IsWhiteSpace(text[index])) index++; }
        bool Peek(char ch) { return index < text.Length && text[index] == ch; }
        void Expect(char ch)
        {
            Skip();
            if (!Peek(ch)) throw new FormatException("期望 " + ch);
            index++;
        }
    }
}
