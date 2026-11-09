using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text.RegularExpressions;
using UnityEngine;

// 编辑器配表内存结构（列名 → 1-based 列号，id → 行）。
// 仅供 Editor 使用。真机仍走 LocalController require LuaDatatable.*.lua，不读 xlsx。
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

// 只读 Assets/Resources/STG/Levels/*.xlsx（与 lua 表同名）。
// 游戏运行时不走这里：Lua 用 LocalController 读 Assets/Main/DataTable/Lua/LuaDatatable/*.lua。
public static class StgLuaDatatableReader
{
    static readonly Dictionary<string, StgLuaDatatable> s_Cache = new Dictionary<string, StgLuaDatatable>(StringComparer.Ordinal);
    static readonly Regex HpLiteral = new Regex(@"\[50006\]\s*=\s*(-?\d+(?:\.\d+)?)", RegexOptions.Compiled);

    public static string DatatableDir
    {
        get { return Path.Combine(Application.dataPath, "Resources", "STG", "Levels"); }
    }

    public static string ResolveTablePath(string tableFileName)
    {
        string stem = Path.GetFileNameWithoutExtension(tableFileName ?? "");
        return Path.Combine(DatatableDir, stem + ".xlsx");
    }

    public static void ClearCache() => s_Cache.Clear();

    public static StgLuaDatatable Load(string tableFileName)
    {
        if (s_Cache.TryGetValue(tableFileName, out var cached)) return cached;
        string path = ResolveTablePath(tableFileName);
        if (!File.Exists(path))
            throw new FileNotFoundException("找不到配表 xlsx " + path);
        var table = StgXlsxDatatable.Read(path);
        s_Cache[tableFileName] = table;
        return table;
    }

    public static StgLuaDatatable TryLoad(string tableFileName)
    {
        string path = ResolveTablePath(tableFileName);
        if (!File.Exists(path)) return null;
        return Load(tableFileName);
    }

    // property 单元格：xlsx 里是 {"50006":300}，导出的 lua 里是 {[50006]=300}，两种都认
    public static float ParsePropertyStat(string literal, int statId)
    {
        if (string.IsNullOrEmpty(literal)) return 0f;
        string id = statId.ToString(CultureInfo.InvariantCulture);
        var m = Regex.Match(literal, @"(?:\[\s*" + id + @"\s*\]|""" + id + @""")\s*[:=]\s*(-?\d+(?:\.\d+)?(?:[eE]-?\d+)?)");
        if (!m.Success) return 0f;
        return float.TryParse(m.Groups[1].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out float v) ? v : 0f;
    }

    public static int ParseHpFromPropertyLiteral(string literal)
    {
        if (string.IsNullOrEmpty(literal)) return 0;
        var m = HpLiteral.Match(literal);
        if (!m.Success) return 0;
        if (int.TryParse(m.Groups[1].Value, NumberStyles.Integer, CultureInfo.InvariantCulture, out int n))
            return n;
        if (float.TryParse(m.Groups[1].Value, NumberStyles.Float, CultureInfo.InvariantCulture, out float f))
            return (int)f;
        return 0;
    }

    public static void PatchRowField(string path, int rowId, int columnIndex1Based, string value)
    {
        StgXlsxDatatable.PatchCell(path, rowId, columnIndex1Based, Unquote(value));
        s_Cache.Clear();
    }

    public static void AppendRows(string path, IList<object[]> rows)
    {
        StgXlsxDatatable.AppendRows(path, rows);
        s_Cache.Clear();
    }

    public static string QuoteLuaString(string raw)
    {
        return raw ?? "";
    }

    public static void WriteTable(string path, Dictionary<string, int> columns, Dictionary<int, object[]> rows)
    {
        string xlsx = path;
        if (!xlsx.EndsWith(".xlsx", StringComparison.OrdinalIgnoreCase))
            xlsx = Path.Combine(Path.GetDirectoryName(path) ?? DatatableDir, Path.GetFileNameWithoutExtension(path) + ".xlsx");
        StgXlsxDatatable.WriteTable(xlsx, Path.GetFileNameWithoutExtension(xlsx), columns, rows);
        s_Cache.Clear();
    }

    static string Unquote(string literal)
    {
        if (string.IsNullOrEmpty(literal)) return "";
        string s = literal.Trim();
        if (s.Length >= 2 && s[0] == '"' && s[s.Length - 1] == '"')
            return s.Substring(1, s.Length - 2).Replace("\\\"", "\"").Replace("\\\\", "\\");
        return s;
    }
}
