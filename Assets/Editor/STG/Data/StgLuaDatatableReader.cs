using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using UnityEngine;

// 解析 Assets/Main/DataTable/Lua/LuaDatatable/*.lua 的 index + data。
// 不进 Play Mode、不依赖 XLua。只覆盖本编辑器用到的标量/字符串/简单 table。
public sealed class StgLuaDatatable
{
    public readonly Dictionary<string, int> Columns = new Dictionary<string, int>(StringComparer.Ordinal);
    public readonly Dictionary<int, object[]> Rows = new Dictionary<int, object[]>();

    public object Get(int id, string column)
    {
        if (!Rows.TryGetValue(id, out var row)) return null;
        if (!Columns.TryGetValue(column, out int index)) return null;
        int i = index - 1;
        if (i < 0 || i >= row.Length) return null;
        return row[i];
    }

    public string GetString(int id, string column)
    {
        object v = Get(id, column);
        return v == null ? "" : Convert.ToString(v, CultureInfo.InvariantCulture);
    }

    public float GetFloat(int id, string column, float fallback = 0)
    {
        object v = Get(id, column);
        if (v == null) return fallback;
        if (v is float f) return f;
        if (v is double d) return (float)d;
        if (v is int i) return i;
        if (v is long l) return l;
        if (float.TryParse(Convert.ToString(v, CultureInfo.InvariantCulture), NumberStyles.Float, CultureInfo.InvariantCulture, out float n))
            return n;
        return fallback;
    }

    public int GetInt(int id, string column, int fallback = 0)
    {
        object v = Get(id, column);
        if (v == null) return fallback;
        if (v is int i) return i;
        if (v is long l) return (int)l;
        if (v is double d) return (int)d;
        if (int.TryParse(Convert.ToString(v, CultureInfo.InvariantCulture), NumberStyles.Integer, CultureInfo.InvariantCulture, out int n))
            return n;
        return fallback;
    }

    public bool TryGetRow(int id, out object[] row) => Rows.TryGetValue(id, out row);

    public IEnumerable<int> Ids => Rows.Keys;
}

public static class StgLuaDatatableReader
{
    static readonly Dictionary<string, StgLuaDatatable> s_Cache = new Dictionary<string, StgLuaDatatable>(StringComparer.Ordinal);
    static readonly string[] s_SearchRoots =
    {
        "Assets/Main/DataTable/Lua/LuaDatatable",
        "Assets/Main/DataTable/LuaDatatable",
    };

    public static string DatatableDir
    {
        get
        {
            foreach (var rel in s_SearchRoots)
            {
                string abs = Path.GetFullPath(Path.Combine(Application.dataPath, "..", rel));
                if (Directory.Exists(abs)) return abs;
            }
            return Path.Combine(Application.dataPath, "Main", "DataTable", "Lua", "LuaDatatable");
        }
    }

    public static void ClearCache() => s_Cache.Clear();

    public static StgLuaDatatable Load(string tableFileName)
    {
        if (s_Cache.TryGetValue(tableFileName, out var cached)) return cached;
        string path = Path.Combine(DatatableDir, tableFileName);
        if (!File.Exists(path))
            throw new FileNotFoundException("找不到配表 " + path);
        var table = ParseFile(path);
        s_Cache[tableFileName] = table;
        return table;
    }

    public static StgLuaDatatable TryLoad(string tableFileName)
    {
        string path = Path.Combine(DatatableDir, tableFileName);
        if (!File.Exists(path)) return null;
        return Load(tableFileName);
    }

    public static StgLuaDatatable ParseFile(string path)
    {
        string text = File.ReadAllText(path, Encoding.UTF8);
        return Parse(text);
    }

    public static StgLuaDatatable Parse(string text)
    {
        var table = new StgLuaDatatable();
        int indexPos = text.IndexOf("[\"index\"]", StringComparison.Ordinal);
        if (indexPos < 0) indexPos = text.IndexOf("['index']", StringComparison.Ordinal);
        if (indexPos < 0) throw new InvalidDataException("配表缺少 index");

        int dataPos = text.IndexOf("[\"data\"]", indexPos, StringComparison.Ordinal);
        if (dataPos < 0) dataPos = text.IndexOf("['data']", indexPos, StringComparison.Ordinal);
        if (dataPos < 0) throw new InvalidDataException("配表缺少 data");

        ParseIndex(text, indexPos, dataPos, table);
        ParseData(text, dataPos, table);
        return table;
    }

    static void ParseIndex(string text, int indexPos, int dataPos, StgLuaDatatable table)
    {
        int brace = text.IndexOf('{', indexPos);
        if (brace < 0 || brace > dataPos) throw new InvalidDataException("index 块损坏");
        int i = brace + 1;
        while (i < dataPos)
        {
            SkipWs(text, ref i);
            if (i >= dataPos) break;
            if (text[i] == '}') break;
            if (text[i] != '[') { i++; continue; }
            i++;
            if (!TryReadQuoted(text, ref i, out string key)) { i++; continue; }
            SkipWs(text, ref i);
            if (i < text.Length && text[i] == ']') i++;
            SkipWs(text, ref i);
            if (i < text.Length && text[i] == '=') i++;
            SkipWs(text, ref i);
            if (i < text.Length && text[i] == '{') i++;
            SkipWs(text, ref i);
            if (!TryReadNumber(text, ref i, out double col)) continue;
            table.Columns[key] = (int)col;
            int semi = text.IndexOf('}', i);
            if (semi < 0 || semi > dataPos) break;
            i = semi + 1;
            SkipWs(text, ref i);
            if (i < text.Length && text[i] == ',') i++;
        }
    }

    static void ParseData(string text, int dataPos, StgLuaDatatable table)
    {
        int brace = text.IndexOf('{', dataPos);
        if (brace < 0) throw new InvalidDataException("data 块损坏");
        int i = brace + 1;
        int n = text.Length;
        while (i < n)
        {
            SkipWs(text, ref i);
            if (i >= n) break;
            if (text[i] == '}') break;
            if (text[i] != '[') { i++; continue; }
            i++;
            SkipWs(text, ref i);
            if (!TryReadNumber(text, ref i, out double idNum)) { i++; continue; }
            int id = (int)idNum;
            SkipWs(text, ref i);
            if (i < n && text[i] == ']') i++;
            SkipWs(text, ref i);
            if (i < n && text[i] == '=') i++;
            SkipWs(text, ref i);
            if (i >= n || text[i] != '{') { i++; continue; }
            i++;
            var fields = new List<object>();
            while (i < n)
            {
                SkipWs(text, ref i);
                if (i >= n) break;
                if (text[i] == '}') { i++; break; }
                if (text[i] == ',') { i++; continue; }
                fields.Add(ReadValue(text, ref i));
            }
            table.Rows[id] = fields.ToArray();
            SkipWs(text, ref i);
            if (i < n && text[i] == ',') i++;
        }
    }

    static object ReadValue(string text, ref int i)
    {
        SkipWs(text, ref i);
        if (i >= text.Length) return "";
        char c = text[i];
        if (c == '"' || c == '\'')
        {
            TryReadQuoted(text, ref i, out string s);
            return s;
        }
        if (c == '{')
        {
            return ReadTableLiteral(text, ref i);
        }
        if (TryReadNumber(text, ref i, out double n))
        {
            if (Math.Abs(n - Math.Round(n)) < 0.0000001)
                return (int)Math.Round(n);
            return n;
        }
        if (MatchIdent(text, ref i, "true")) return true;
        if (MatchIdent(text, ref i, "false")) return false;
        if (MatchIdent(text, ref i, "nil")) return null;
        if (MatchIdent(text, ref i, "et")) return "";
        int start = i;
        while (i < text.Length && text[i] != ',' && text[i] != '}') i++;
        return text.Substring(start, i - start).Trim();
    }

    static string ReadTableLiteral(string text, ref int i)
    {
        int start = i;
        int depth = 0;
        bool inStr = false;
        char quote = '\0';
        while (i < text.Length)
        {
            char c = text[i];
            if (inStr)
            {
                if (c == '\\' && i + 1 < text.Length) { i += 2; continue; }
                if (c == quote) inStr = false;
                i++;
                continue;
            }
            if (c == '"' || c == '\'') { inStr = true; quote = c; i++; continue; }
            if (c == '{') depth++;
            else if (c == '}')
            {
                depth--;
                i++;
                if (depth == 0) break;
                continue;
            }
            i++;
        }
        return text.Substring(start, i - start);
    }

    static bool TryReadQuoted(string text, ref int i, out string value)
    {
        value = "";
        SkipWs(text, ref i);
        if (i >= text.Length) return false;
        char q = text[i];
        if (q != '"' && q != '\'') return false;
        i++;
        var sb = new StringBuilder();
        while (i < text.Length)
        {
            char c = text[i++];
            if (c == '\\' && i < text.Length)
            {
                char n = text[i++];
                sb.Append(n == 'n' ? '\n' : n == 't' ? '\t' : n);
                continue;
            }
            if (c == q) break;
            sb.Append(c);
        }
        value = sb.ToString();
        return true;
    }

    static bool TryReadNumber(string text, ref int i, out double value)
    {
        value = 0;
        SkipWs(text, ref i);
        int start = i;
        if (i < text.Length && (text[i] == '-' || text[i] == '+')) i++;
        bool any = false;
        while (i < text.Length && char.IsDigit(text[i])) { any = true; i++; }
        if (i < text.Length && text[i] == '.')
        {
            i++;
            while (i < text.Length && char.IsDigit(text[i])) { any = true; i++; }
        }
        if (!any) { i = start; return false; }
        return double.TryParse(text.Substring(start, i - start), NumberStyles.Float, CultureInfo.InvariantCulture, out value);
    }

    static bool MatchIdent(string text, ref int i, string ident)
    {
        SkipWs(text, ref i);
        if (i + ident.Length > text.Length) return false;
        if (string.Compare(text, i, ident, 0, ident.Length, StringComparison.Ordinal) != 0) return false;
        int end = i + ident.Length;
        if (end < text.Length && (char.IsLetterOrDigit(text[end]) || text[end] == '_')) return false;
        i = end;
        return true;
    }

    static void SkipWs(string text, ref int i)
    {
        int n = text.Length;
        while (i < n)
        {
            char c = text[i];
            if (c == ' ' || c == '\t' || c == '\r' || c == '\n') { i++; continue; }
            if (c == '-' && i + 1 < n && text[i + 1] == '-')
            {
                i += 2;
                while (i < n && text[i] != '\n') i++;
                continue;
            }
            break;
        }
    }

    public static int ParseHpFromPropertyLiteral(string literal)
    {
        if (string.IsNullOrEmpty(literal)) return 0;
        string key = "[" + StgTableConvertRules.HpStatId + "]";
        int pos = literal.IndexOf(key, StringComparison.Ordinal);
        if (pos < 0) return 0;
        int eq = literal.IndexOf('=', pos + key.Length);
        if (eq < 0) return 0;
        int i = eq + 1;
        if (!TryReadNumber(literal, ref i, out double n)) return 0;
        return (int)n;
    }

    public static void PatchRowField(string path, int rowId, int columnIndex1Based, string newLuaLiteral)
    {
        string text = File.ReadAllText(path, Encoding.UTF8);
        string patched = PatchRowFieldInText(text, rowId, columnIndex1Based, newLuaLiteral);
        if (patched == null)
            throw new InvalidDataException("写回失败：找不到行 " + rowId + " 的第 " + columnIndex1Based + " 列，文件=" + path);
        File.WriteAllText(path, patched, new UTF8Encoding(false));
        s_Cache.Clear();
    }

    public static string PatchRowFieldInText(string text, int rowId, int columnIndex1Based, string newLuaLiteral)
    {
        string needle = "[" + rowId + "]={";
        int rowPos = text.IndexOf(needle, StringComparison.Ordinal);
        if (rowPos < 0) return null;
        int brace = text.IndexOf('{', rowPos);
        if (brace < 0) return null;
        int i = brace + 1;
        int col = 1;
        int n = text.Length;
        while (i < n && col < columnIndex1Based)
        {
            SkipWs(text, ref i);
            if (i >= n) return null;
            if (text[i] == '}') return null;
            ReadValue(text, ref i);
            SkipWs(text, ref i);
            if (i < n && text[i] == ',') i++;
            col++;
        }
        SkipWs(text, ref i);
        int valueStart = i;
        ReadValue(text, ref i);
        int valueEnd = i;
        return text.Substring(0, valueStart) + newLuaLiteral + text.Substring(valueEnd);
    }

    public static string QuoteLuaString(string raw)
    {
        if (raw == null) raw = "";
        return "\"" + raw.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\"";
    }

    public static string QuoteLuaNumber(float v)
    {
        return StgTableConvertRules.FormatNum(v);
    }

    // 整表重写 data 段（覆盖表行数少，适合 upsert）
    public static void WriteTable(string path, Dictionary<string, int> columns, Dictionary<int, object[]> rows)
    {
        var sb = new StringBuilder();
        sb.Append("local et = {}\nlocal data_table =\n {\n [\"index\"] = {\n");
        var colList = new List<KeyValuePair<string, int>>(columns);
        colList.Sort((a, b) => a.Value.CompareTo(b.Value));
        foreach (var kv in colList)
        {
            string luaType = "string";
            if (kv.Key == "id" || kv.Key == "duration" || kv.Key == "speed_z" || kv.Key == "speed_x")
                luaType = "number";
            sb.Append("[\"").Append(kv.Key).Append("\"] = {").Append(kv.Value).Append(",\"").Append(luaType).Append("\"},\n");
        }
        sb.Append("},\n[\"data\"] = {\n");
        var ids = new List<int>(rows.Keys);
        ids.Sort();
        foreach (int id in ids)
        {
            object[] row = rows[id];
            sb.Append("\t[").Append(id).Append("]={");
            for (int i = 0; i < row.Length; i++)
            {
                if (i > 0) sb.Append(',');
                sb.Append(FormatLuaLiteral(row[i]));
            }
            sb.Append("},\n");
        }
        sb.Append("},\n\n}\nreturn data_table\n");
        File.WriteAllText(path, sb.ToString(), new UTF8Encoding(false));
        s_Cache.Clear();
    }

    static string FormatLuaLiteral(object v)
    {
        if (v == null) return "\"\"";
        if (v is int i) return i.ToString(CultureInfo.InvariantCulture);
        if (v is long l) return l.ToString(CultureInfo.InvariantCulture);
        if (v is float f) return StgTableConvertRules.FormatNum(f);
        if (v is double d) return StgTableConvertRules.FormatNum((float)d);
        return QuoteLuaString(Convert.ToString(v, CultureInfo.InvariantCulture));
    }
}
