/**
 * [INPUT]: 依赖 System.Globalization(不变文化)、System.Text(字符串构建)；不依赖 UnityEngine 与任何第三方 JSON 库，可在任意线程调用
 * [OUTPUT]: 对外提供 GameAgentJson（JSON 值模型 + 递归下降解析 + 序列化）与 GameAgentJsonException
 * [POS]: game-mcp 桥自带的最小 JSON 编解码。替代 LitJson 的原因见下方说明；协议层、会话文件、菜单导出全部走这里
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 为什么不用 LitJson（技术实现文档原写的是 LitJson，M1 实测后改）：
 *   1) 微信小游戏包内置了 LitJson.dll（Library/PackageCache 下 com.qq.weixin.minigame 的 Runtime/Plugins），
 *      与工程源码版 Assets/Main/Scripts/3rdParty/LitJson 下的 .cs（进 Assembly-CSharp）在
 *      Assembly-CSharp-Editor 里同时被引用，Editor 侧写 using LitJson 直接 CS0433 类型冲突；
 *      运行时程序集不引用该 DLL，所以只有 Editor 代码会踩到。
 *   2) JsonData 的取值访问器是显式接口实现，且整数可能是 Int / Long / Double，需逐个判型。
 *   3) JsonData.ToJson() 对 JsonType.None 会写出空串（非法 JSON），null 必须绕开它手写。
 * 桥只需要「对象/数组/字符串/数字/布尔/null」的解析与输出，自带实现更小、可单测、无外部依赖。
 */

using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;

/// <summary>JSON 值类型。</summary>
public enum GameAgentJsonType
{
    Null,
    Boolean,
    Number,
    String,
    Array,
    Object
}

/// <summary>JSON 解析失败。</summary>
public sealed class GameAgentJsonException : Exception
{
    public GameAgentJsonException(string message) : base(message)
    {
    }
}

/// <summary>
/// 最小 JSON 值模型。对象成员保持插入顺序（响应字段顺序稳定，便于人工比对）。
/// 数字额外保留原始字面量，回显 id 时不因 double 往返丢精度。
/// </summary>
public sealed class GameAgentJson
{
    /// <summary>解析嵌套深度上限，防止恶意深层 JSON 打爆栈。</summary>
    public const int MaxDepth = 64;

    public GameAgentJsonType Type;

    private bool boolValue;
    private double numberValue;
    private string numberText;
    private string stringValue;

    private List<GameAgentJson> items;
    private List<string> keys;
    private List<GameAgentJson> values;
    private Dictionary<string, int> keyIndex;

    // ------------------------------------------------------------------
    // 构造
    // ------------------------------------------------------------------

    public static GameAgentJson NewObject()
    {
        GameAgentJson json = new GameAgentJson { Type = GameAgentJsonType.Object };
        json.keys = new List<string>();
        json.values = new List<GameAgentJson>();
        json.keyIndex = new Dictionary<string, int>(StringComparer.Ordinal);
        return json;
    }

    public static GameAgentJson NewArray()
    {
        GameAgentJson json = new GameAgentJson { Type = GameAgentJsonType.Array };
        json.items = new List<GameAgentJson>();
        return json;
    }

    public static GameAgentJson Null()
    {
        return new GameAgentJson { Type = GameAgentJsonType.Null };
    }

    public static GameAgentJson From(bool value)
    {
        return new GameAgentJson { Type = GameAgentJsonType.Boolean, boolValue = value };
    }

    public static GameAgentJson From(string value)
    {
        if (value == null)
        {
            return Null();
        }

        return new GameAgentJson { Type = GameAgentJsonType.String, stringValue = value };
    }

    public static GameAgentJson From(long value)
    {
        return new GameAgentJson
        {
            Type = GameAgentJsonType.Number,
            numberValue = value,
            numberText = value.ToString(CultureInfo.InvariantCulture)
        };
    }

    public static GameAgentJson From(int value)
    {
        return From((long)value);
    }

    public static GameAgentJson From(double value)
    {
        return new GameAgentJson { Type = GameAgentJsonType.Number, numberValue = value };
    }

    // ------------------------------------------------------------------
    // 判定与读取
    // ------------------------------------------------------------------

    public bool IsObject
    {
        get { return Type == GameAgentJsonType.Object; }
    }

    public bool IsArray
    {
        get { return Type == GameAgentJsonType.Array; }
    }

    public bool IsString
    {
        get { return Type == GameAgentJsonType.String; }
    }

    public bool IsNumber
    {
        get { return Type == GameAgentJsonType.Number; }
    }

    public bool IsBoolean
    {
        get { return Type == GameAgentJsonType.Boolean; }
    }

    public bool IsNull
    {
        get { return Type == GameAgentJsonType.Null; }
    }

    public int Count
    {
        get
        {
            if (Type == GameAgentJsonType.Array)
            {
                return items.Count;
            }

            if (Type == GameAgentJsonType.Object)
            {
                return keys.Count;
            }

            return 0;
        }
    }

    public IList<string> Keys
    {
        get { return Type == GameAgentJsonType.Object ? (IList<string>)keys : new List<string>(); }
    }

    public bool ContainsKey(string key)
    {
        return Type == GameAgentJsonType.Object && key != null && keyIndex.ContainsKey(key);
    }

    /// <summary>取成员；不存在或不是对象时返回 null。</summary>
    public GameAgentJson this[string key]
    {
        get
        {
            if (Type != GameAgentJsonType.Object || key == null)
            {
                return null;
            }

            int index;
            return keyIndex.TryGetValue(key, out index) ? values[index] : null;
        }
    }

    /// <summary>取数组元素；越界或不是数组时返回 null。</summary>
    public GameAgentJson this[int index]
    {
        get
        {
            if (Type != GameAgentJsonType.Array || index < 0 || index >= items.Count)
            {
                return null;
            }

            return items[index];
        }
    }

    public string AsString(string fallback)
    {
        return Type == GameAgentJsonType.String ? stringValue : fallback;
    }

    public bool AsBool(bool fallback)
    {
        return Type == GameAgentJsonType.Boolean ? boolValue : fallback;
    }

    public double AsDouble(double fallback)
    {
        return Type == GameAgentJsonType.Number ? numberValue : fallback;
    }

    public long AsLong(long fallback)
    {
        if (Type != GameAgentJsonType.Number)
        {
            return fallback;
        }

        if (numberValue >= long.MinValue && numberValue <= long.MaxValue)
        {
            return (long)numberValue;
        }

        return fallback;
    }

    public int AsInt(int fallback)
    {
        long value = AsLong(fallback);
        if (value < int.MinValue || value > int.MaxValue)
        {
            return fallback;
        }

        return (int)value;
    }

    // ------------------------------------------------------------------
    // 写入
    // ------------------------------------------------------------------

    public GameAgentJson Set(string key, GameAgentJson value)
    {
        if (Type != GameAgentJsonType.Object)
        {
            throw new InvalidOperationException("只有对象可以 Set 成员");
        }

        GameAgentJson actual = value ?? Null();

        int index;
        if (keyIndex.TryGetValue(key, out index))
        {
            values[index] = actual;
        }
        else
        {
            keyIndex[key] = keys.Count;
            keys.Add(key);
            values.Add(actual);
        }

        return this;
    }

    public GameAgentJson Set(string key, string value)
    {
        return Set(key, From(value));
    }

    public GameAgentJson Set(string key, bool value)
    {
        return Set(key, From(value));
    }

    public GameAgentJson Set(string key, long value)
    {
        return Set(key, From(value));
    }

    public GameAgentJson Set(string key, int value)
    {
        return Set(key, From(value));
    }

    public GameAgentJson Set(string key, double value)
    {
        return Set(key, From(value));
    }

    public GameAgentJson Add(GameAgentJson value)
    {
        if (Type != GameAgentJsonType.Array)
        {
            throw new InvalidOperationException("只有数组可以 Add 元素");
        }

        items.Add(value ?? Null());
        return this;
    }

    public GameAgentJson Add(string value)
    {
        return Add(From(value));
    }

    // ------------------------------------------------------------------
    // 序列化
    // ------------------------------------------------------------------

    public string ToJson()
    {
        StringBuilder sb = new StringBuilder();
        Write(sb);
        return sb.ToString();
    }

    public override string ToString()
    {
        return ToJson();
    }

    private void Write(StringBuilder sb)
    {
        switch (Type)
        {
            case GameAgentJsonType.Null:
                sb.Append("null");
                break;

            case GameAgentJsonType.Boolean:
                sb.Append(boolValue ? "true" : "false");
                break;

            case GameAgentJsonType.Number:
                if (numberText != null)
                {
                    sb.Append(numberText);
                }
                else
                {
                    sb.Append(FormatNumber(numberValue));
                }

                break;

            case GameAgentJsonType.String:
                WriteString(sb, stringValue);
                break;

            case GameAgentJsonType.Array:
                sb.Append('[');
                for (int i = 0; i < items.Count; i++)
                {
                    if (i > 0)
                    {
                        sb.Append(',');
                    }

                    items[i].Write(sb);
                }

                sb.Append(']');
                break;

            case GameAgentJsonType.Object:
                sb.Append('{');
                for (int i = 0; i < keys.Count; i++)
                {
                    if (i > 0)
                    {
                        sb.Append(',');
                    }

                    WriteString(sb, keys[i]);
                    sb.Append(':');
                    values[i].Write(sb);
                }

                sb.Append('}');
                break;
        }
    }

    private static string FormatNumber(double value)
    {
        if (double.IsNaN(value) || double.IsInfinity(value))
        {
            return "null";
        }

        if (value == Math.Floor(value) && value >= long.MinValue && value <= long.MaxValue)
        {
            return ((long)value).ToString(CultureInfo.InvariantCulture);
        }

        return value.ToString("R", CultureInfo.InvariantCulture);
    }

    private static void WriteString(StringBuilder sb, string value)
    {
        if (value == null)
        {
            sb.Append("null");
            return;
        }

        sb.Append('"');
        for (int i = 0; i < value.Length; i++)
        {
            char c = value[i];
            switch (c)
            {
                case '"':
                    sb.Append("\\\"");
                    break;
                case '\\':
                    sb.Append("\\\\");
                    break;
                case '\b':
                    sb.Append("\\b");
                    break;
                case '\f':
                    sb.Append("\\f");
                    break;
                case '\n':
                    sb.Append("\\n");
                    break;
                case '\r':
                    sb.Append("\\r");
                    break;
                case '\t':
                    sb.Append("\\t");
                    break;
                default:
                    if (c < 0x20)
                    {
                        sb.Append("\\u").Append(((int)c).ToString("x4", CultureInfo.InvariantCulture));
                    }
                    else
                    {
                        sb.Append(c);
                    }

                    break;
            }
        }

        sb.Append('"');
    }

    // ------------------------------------------------------------------
    // 解析
    // ------------------------------------------------------------------

    public static bool TryParse(string text, out GameAgentJson value, out string error)
    {
        value = null;
        error = null;

        if (text == null)
        {
            error = "空文本";
            return false;
        }

        try
        {
            int cursor = 0;
            GameAgentJson parsed = ParseValue(text, ref cursor, 0);
            SkipWhitespace(text, ref cursor);
            if (cursor != text.Length)
            {
                error = "JSON 之后还有多余内容（位置 " + cursor + "）";
                return false;
            }

            value = parsed;
            return true;
        }
        catch (GameAgentJsonException e)
        {
            error = e.Message;
            return false;
        }
    }

    public static GameAgentJson Parse(string text)
    {
        GameAgentJson value;
        string error;
        if (!TryParse(text, out value, out error))
        {
            throw new GameAgentJsonException(error);
        }

        return value;
    }

    private static GameAgentJson ParseValue(string text, ref int cursor, int depth)
    {
        if (depth > MaxDepth)
        {
            throw new GameAgentJsonException("JSON 嵌套超过上限 " + MaxDepth);
        }

        SkipWhitespace(text, ref cursor);
        if (cursor >= text.Length)
        {
            throw new GameAgentJsonException("JSON 意外结束");
        }

        char c = text[cursor];
        switch (c)
        {
            case '{':
                return ParseObject(text, ref cursor, depth);
            case '[':
                return ParseArray(text, ref cursor, depth);
            case '"':
                return From(ParseString(text, ref cursor));
            case 't':
                Expect(text, ref cursor, "true");
                return From(true);
            case 'f':
                Expect(text, ref cursor, "false");
                return From(false);
            case 'n':
                Expect(text, ref cursor, "null");
                return Null();
            default:
                return ParseNumber(text, ref cursor);
        }
    }

    private static GameAgentJson ParseObject(string text, ref int cursor, int depth)
    {
        GameAgentJson result = NewObject();
        cursor++; // '{'
        SkipWhitespace(text, ref cursor);

        if (cursor < text.Length && text[cursor] == '}')
        {
            cursor++;
            return result;
        }

        while (true)
        {
            SkipWhitespace(text, ref cursor);
            if (cursor >= text.Length || text[cursor] != '"')
            {
                throw new GameAgentJsonException("对象成员名必须是字符串（位置 " + cursor + "）");
            }

            string key = ParseString(text, ref cursor);
            SkipWhitespace(text, ref cursor);

            if (cursor >= text.Length || text[cursor] != ':')
            {
                throw new GameAgentJsonException("成员名后缺少冒号（位置 " + cursor + "）");
            }

            cursor++;
            GameAgentJson value = ParseValue(text, ref cursor, depth + 1);
            result.Set(key, value);

            SkipWhitespace(text, ref cursor);
            if (cursor >= text.Length)
            {
                throw new GameAgentJsonException("对象未闭合");
            }

            if (text[cursor] == ',')
            {
                cursor++;
                continue;
            }

            if (text[cursor] == '}')
            {
                cursor++;
                return result;
            }

            throw new GameAgentJsonException("对象成员之间缺少逗号（位置 " + cursor + "）");
        }
    }

    private static GameAgentJson ParseArray(string text, ref int cursor, int depth)
    {
        GameAgentJson result = NewArray();
        cursor++; // '['
        SkipWhitespace(text, ref cursor);

        if (cursor < text.Length && text[cursor] == ']')
        {
            cursor++;
            return result;
        }

        while (true)
        {
            GameAgentJson value = ParseValue(text, ref cursor, depth + 1);
            result.Add(value);

            SkipWhitespace(text, ref cursor);
            if (cursor >= text.Length)
            {
                throw new GameAgentJsonException("数组未闭合");
            }

            if (text[cursor] == ',')
            {
                cursor++;
                continue;
            }

            if (text[cursor] == ']')
            {
                cursor++;
                return result;
            }

            throw new GameAgentJsonException("数组元素之间缺少逗号（位置 " + cursor + "）");
        }
    }

    private static string ParseString(string text, ref int cursor)
    {
        cursor++; // 开头的引号
        StringBuilder sb = new StringBuilder();

        while (true)
        {
            if (cursor >= text.Length)
            {
                throw new GameAgentJsonException("字符串未闭合");
            }

            char c = text[cursor];
            if (c == '"')
            {
                cursor++;
                return sb.ToString();
            }

            if (c == '\\')
            {
                cursor++;
                if (cursor >= text.Length)
                {
                    throw new GameAgentJsonException("转义序列不完整");
                }

                char escape = text[cursor];
                switch (escape)
                {
                    case '"':
                        sb.Append('"');
                        break;
                    case '\\':
                        sb.Append('\\');
                        break;
                    case '/':
                        sb.Append('/');
                        break;
                    case 'b':
                        sb.Append('\b');
                        break;
                    case 'f':
                        sb.Append('\f');
                        break;
                    case 'n':
                        sb.Append('\n');
                        break;
                    case 'r':
                        sb.Append('\r');
                        break;
                    case 't':
                        sb.Append('\t');
                        break;
                    case 'u':
                        if (cursor + 4 >= text.Length)
                        {
                            throw new GameAgentJsonException("\\u 转义不完整");
                        }

                        string hex = text.Substring(cursor + 1, 4);
                        int code;
                        if (!int.TryParse(hex, NumberStyles.HexNumber, CultureInfo.InvariantCulture, out code))
                        {
                            throw new GameAgentJsonException("非法 \\u 转义: " + hex);
                        }

                        sb.Append((char)code);
                        cursor += 4;
                        break;
                    default:
                        throw new GameAgentJsonException("非法转义字符: \\" + escape);
                }

                cursor++;
                continue;
            }

            if (c < 0x20)
            {
                throw new GameAgentJsonException("字符串中不得出现裸控制字符（位置 " + cursor + "）");
            }

            sb.Append(c);
            cursor++;
        }
    }

    private static GameAgentJson ParseNumber(string text, ref int cursor)
    {
        int start = cursor;

        if (cursor < text.Length && (text[cursor] == '-' || text[cursor] == '+'))
        {
            cursor++;
        }

        while (cursor < text.Length)
        {
            char c = text[cursor];
            if ((c >= '0' && c <= '9') || c == '.' || c == 'e' || c == 'E' || c == '+' || c == '-')
            {
                cursor++;
                continue;
            }

            break;
        }

        string raw = text.Substring(start, cursor - start);
        if (raw.Length == 0)
        {
            throw new GameAgentJsonException("非法 JSON 值（位置 " + start + "）");
        }

        double parsed;
        if (!double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out parsed))
        {
            throw new GameAgentJsonException("非法数字: " + raw);
        }

        return new GameAgentJson
        {
            Type = GameAgentJsonType.Number,
            numberValue = parsed,
            numberText = raw
        };
    }

    private static void Expect(string text, ref int cursor, string literal)
    {
        if (cursor + literal.Length > text.Length ||
            string.CompareOrdinal(text, cursor, literal, 0, literal.Length) != 0)
        {
            throw new GameAgentJsonException("期望 " + literal + "（位置 " + cursor + "）");
        }

        cursor += literal.Length;
    }

    private static void SkipWhitespace(string text, ref int cursor)
    {
        while (cursor < text.Length)
        {
            char c = text[cursor];
            if (c == ' ' || c == '\t' || c == '\n' || c == '\r')
            {
                cursor++;
                continue;
            }

            break;
        }
    }
}
