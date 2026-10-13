/**
 * [INPUT]: 依赖 RecognizeNode,不引用 LitJson(编辑器程序集里有两份 JsonData,会 CS0433)
 * [OUTPUT]: 对外提供 RecognizeProject 与 RecognizeProjectFile 的读、写
 * [POS]: UIRecognize 标注项目文件的唯一出入口,坏文件返回失败而不抛出
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;

/// <summary>
/// 从磁盘读回的一份标注。原图缺失时节点仍保留。
/// </summary>
public sealed class RecognizeProject
{
    public string Path = string.Empty;
    public string ImageGuid = string.Empty;
    public int ImageWidth;
    public int ImageHeight;
    public string SelectedId = string.Empty;
    public readonly List<RecognizeNode> Nodes = new List<RecognizeNode>();
}

/// <summary>
/// .uirecognize 的 JSON 读写。写当前版本,读时兼容更早版本,不依赖第三方 JSON 库。
/// </summary>
public static class RecognizeProjectFile
{
    /// <summary>当前写出的版本。2 起带模板节点的 isTemplate 与 bindField。</summary>
    public const int Version = 2;

    /// <summary>仍可读的最早版本。</summary>
    public const int MinReadableVersion = 1;
    static readonly Encoding Utf8 = new UTF8Encoding(false);

    public static bool TryLoad(string path, out RecognizeProject project, out string error)
    {
        project = null;
        error = string.Empty;
        try
        {
            var parser = new JsonReader(File.ReadAllText(path, Utf8));
            var root = parser.ReadObject();
            var fileVersion = root.ContainsKey("version") ? parser.AsInt(root["version"]) : 0;
            if (fileVersion < MinReadableVersion || fileVersion > Version)
            {
                error = "标注文件版本无法识别";
                return false;
            }

            if (!root.ContainsKey("nodes"))
            {
                error = "标注文件缺少节点";
                return false;
            }

            project = new RecognizeProject
            {
                Path = path,
                ImageGuid = parser.AsString(root, "imageGuid"),
                ImageWidth = parser.AsInt(root, "imageWidth"),
                ImageHeight = parser.AsInt(root, "imageHeight"),
                SelectedId = parser.AsString(root, "selectedId"),
            };
            foreach (var item in (List<object>)root["nodes"])
            {
                project.Nodes.Add(ReadNode((Dictionary<string, object>)item));
            }

            return true;
        }
        catch (Exception ex)
        {
            error = "标注文件已损坏: " + ex.Message;
            project = null;
            return false;
        }
    }

    public static void Save(string path, RecognizeProject project)
    {
        var json = new StringBuilder();
        json.Append("{\n");
        Field(json, "version", Version.ToString(), 1, false);
        Field(json, "imageGuid", Quote(project.ImageGuid), 1, false);
        Field(json, "imageWidth", project.ImageWidth.ToString(), 1, false);
        Field(json, "imageHeight", project.ImageHeight.ToString(), 1, false);
        Field(json, "selectedId", Quote(project.SelectedId), 1, false);
        json.Append("  \"nodes\": [\n");
        for (var i = 0; i < project.Nodes.Count; i++)
        {
            WriteNode(json, project.Nodes[i]);
            json.Append(i == project.Nodes.Count - 1 ? "\n" : ",\n");
        }

        json.Append("  ]\n}\n");
        var temporary = path + ".tmp";
        File.WriteAllText(temporary, json.ToString(), Utf8);
        if (File.Exists(path))
        {
            File.Delete(path);
        }

        File.Move(temporary, path);
    }

    static void WriteNode(StringBuilder json, RecognizeNode node)
    {
        json.Append("    {\n");
        Field(json, "id", Quote(node.id), 3, false);
        Field(json, "parentId", Quote(node.parentId), 3, false);
        Field(json, "name", Quote(node.name), 3, false);
        Field(json, "typeId", Quote(node.typeId), 3, false);
        Field(json, "guessedName", Quote(node.guessedName), 3, false);
        Field(json, "isUnknown", node.isUnknown ? "true" : "false", 3, false);
        Field(json, "x", Num(node.x), 3, false);
        Field(json, "y", Num(node.y), 3, false);
        Field(json, "w", Num(node.w), 3, false);
        Field(json, "h", Num(node.h), 3, false);
        Field(json, "text", Quote(node.text), 3, false);
        Field(json, "expanded", node.expanded ? "true" : "false", 3, false);
        Field(json, "isTemplate", node.isTemplate ? "true" : "false", 3, false);
        Field(json, "isInnerLabel", node.isInnerLabel ? "true" : "false", 3, false);
        Field(json, "isIrregular", node.isIrregular ? "true" : "false", 3, false);
        Field(json, "bindField", Quote(node.bindField), 3, false);
        Field(json, "siblingIndex", node.siblingIndex.ToString(), 3, true);
        json.Append("    }");
    }

    static RecognizeNode ReadNode(Dictionary<string, object> data)
    {
        return new RecognizeNode
        {
            id = Text(data, "id"),
            parentId = Text(data, "parentId"),
            name = Text(data, "name"),
            typeId = Text(data, "typeId"),
            guessedName = Text(data, "guessedName"),
            isUnknown = data.ContainsKey("isUnknown") && data["isUnknown"] is bool && (bool)data["isUnknown"],
            x = Float(data, "x"),
            y = Float(data, "y"),
            w = Float(data, "w"),
            h = Float(data, "h"),
            text = Text(data, "text"),
            expanded = !data.ContainsKey("expanded") || (data["expanded"] is bool && (bool)data["expanded"]),
            // version 1 没有这两个字段,缺省即非模板节点,旧文件照原样载入。
            isTemplate = data.ContainsKey("isTemplate") && data["isTemplate"] is bool && (bool)data["isTemplate"],
            isInnerLabel = data.ContainsKey("isInnerLabel") && data["isInnerLabel"] is bool && (bool)data["isInnerLabel"],
            isIrregular = data.ContainsKey("isIrregular") && data["isIrregular"] is bool && (bool)data["isIrregular"],
            bindField = Text(data, "bindField"),
            siblingIndex = data.ContainsKey("siblingIndex") ? Int(data["siblingIndex"]) : 0,
        };
    }

    static void Field(StringBuilder json, string name, string value, int indent, bool last)
    {
        json.Append(' ', indent * 2).Append('"').Append(name).Append("\": ").Append(value);
        json.Append(last ? "\n" : ",\n");
    }

    static string Quote(string value)
    {
        var text = value ?? string.Empty;
        return "\"" + text.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\n", "\\n").Replace("\r", "\\r") + "\"";
    }

    static string Num(float value)
    {
        return value.ToString("0.######", CultureInfo.InvariantCulture);
    }

    static string Text(Dictionary<string, object> data, string key)
    {
        return data.ContainsKey(key) && data[key] != null ? data[key].ToString() : string.Empty;
    }

    static float Float(Dictionary<string, object> data, string key)
    {
        float value;
        return data.ContainsKey(key) && float.TryParse(data[key].ToString(), NumberStyles.Float, CultureInfo.InvariantCulture, out value)
            ? value : 0f;
    }

    static int Int(object value)
    {
        int parsed;
        return int.TryParse(value.ToString(), out parsed) ? parsed : 0;
    }

    sealed class JsonReader
    {
        readonly string text;
        int index;

        public JsonReader(string text)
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
                var key = ReadString();
                Skip();
                Expect(':');
                map[key] = ReadValue();
                Skip();
                if (Peek('}'))
                {
                    index++;
                    return map;
                }

                Expect(',');
                Skip();
            }

            throw new InvalidDataException("对象没有结束");
        }

        public string AsString(Dictionary<string, object> map, string key)
        {
            return map.ContainsKey(key) && map[key] != null ? map[key].ToString() : string.Empty;
        }

        public int AsInt(Dictionary<string, object> map, string key)
        {
            return map.ContainsKey(key) ? AsInt(map[key]) : 0;
        }

        public int AsInt(object value)
        {
            int parsed;
            return int.TryParse(value.ToString(), out parsed) ? parsed : 0;
        }

        object ReadValue()
        {
            Skip();
            if (index >= text.Length)
            {
                throw new InvalidDataException("值缺失");
            }

            var ch = text[index];
            if (ch == '"')
            {
                return ReadString();
            }

            if (ch == '{')
            {
                return ReadObject();
            }

            if (ch == '[')
            {
                return ReadArray();
            }

            if (text.IndexOf("true", index, StringComparison.Ordinal) == index)
            {
                index += 4;
                return true;
            }

            if (text.IndexOf("false", index, StringComparison.Ordinal) == index)
            {
                index += 5;
                return false;
            }

            return ReadNumber();
        }

        List<object> ReadArray()
        {
            Expect('[');
            var list = new List<object>();
            Skip();
            if (Peek(']'))
            {
                index++;
                return list;
            }

            while (index < text.Length)
            {
                list.Add(ReadValue());
                Skip();
                if (Peek(']'))
                {
                    index++;
                    return list;
                }

                Expect(',');
                Skip();
            }

            throw new InvalidDataException("数组没有结束");
        }

        string ReadString()
        {
            Expect('"');
            var value = new StringBuilder();
            while (index < text.Length)
            {
                var ch = text[index++];
                if (ch == '"')
                {
                    return value.ToString();
                }

                if (ch != '\\' || index >= text.Length)
                {
                    value.Append(ch);
                    continue;
                }

                var escaped = text[index++];
                value.Append(escaped == 'n' ? '\n' : escaped == 'r' ? '\r' : escaped);
            }

            throw new InvalidDataException("字符串没有结束");
        }

        string ReadNumber()
        {
            var start = index;
            while (index < text.Length && "0123456789+-.".IndexOf(text[index]) >= 0)
            {
                index++;
            }

            return text.Substring(start, index - start);
        }

        void Skip()
        {
            while (index < text.Length && char.IsWhiteSpace(text[index]))
            {
                index++;
            }
        }

        bool Peek(char ch)
        {
            return index < text.Length && text[index] == ch;
        }

        void Expect(char ch)
        {
            Skip();
            if (!Peek(ch))
            {
                throw new InvalidDataException("期望 " + ch);
            }

            index++;
        }
    }
}
