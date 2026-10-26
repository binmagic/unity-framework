using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml.Linq;
using UnityEditor;
using UnityEngine;

// 读取/写回 Assets/Resources/STG/Levels/*.xlsx（与 lua 表同名）。
// 格式：第 1 行表名，列名行 + 类型行之后是数据；id 在 A 列。
public static class StgXlsxDatatable
{
    static readonly XNamespace Ns = "http://schemas.openxmlformats.org/spreadsheetml/2006/main";
    static readonly Regex CellRef = new Regex(@"^([A-Z]+)(\d+)$", RegexOptions.Compiled);

    public static StgLuaDatatable Read(string path)
    {
        Debug.Log("#STG# xlsx Read 开始 " + DiagnoseLock(path));
        using (var zip = OpenZipShared(path))
        {
            var strings = ReadSharedStrings(zip);
            var sheetEntry = zip.GetEntry("xl/worksheets/sheet1.xml");
            if (sheetEntry == null)
                throw new InvalidDataException("xlsx 没有 sheet1：" + path);
            XDocument doc;
            using (var stream = sheetEntry.Open())
                doc = XDocument.Load(stream);

            var table = new StgLuaDatatable();
            var rows = ReadRows(doc, strings);

            int headerRow = FindHeaderRow(rows);
            if (headerRow < 0)
                throw new InvalidDataException("xlsx 找不到 id 表头行：" + path);

            var header = rows[headerRow];
            int maxCol = 0;
            foreach (int col in header.Keys)
                if (col > maxCol) maxCol = col;
            for (int col = 1; col <= maxCol; col++)
            {
                if (!header.TryGetValue(col, out string name) || string.IsNullOrEmpty(name)) continue;
                int hash = name.IndexOf('#');
                if (hash >= 0) name = name.Substring(0, hash);
                if (string.IsNullOrEmpty(name)) continue;
                table.Columns[name] = col;
            }

            int dataStart = headerRow + 1;
            if (rows.ContainsKey(headerRow + 1) && LooksLikeTypeRow(rows[headerRow + 1]))
                dataStart = headerRow + 2;

            foreach (var kv in rows)
            {
                if (kv.Key < dataStart) continue;
                if (!kv.Value.TryGetValue(1, out string idRaw) || string.IsNullOrEmpty(idRaw)) continue;
                if (!int.TryParse(idRaw, NumberStyles.Integer, CultureInfo.InvariantCulture, out int id)) continue;
                object[] fields = new object[maxCol];
                for (int col = 1; col <= maxCol; col++)
                {
                    kv.Value.TryGetValue(col, out string raw);
                    fields[col - 1] = ParseCell(raw);
                }
                table.Rows[id] = fields;
            }
            return table;
        }
    }

    static ZipArchive OpenZipShared(string path)
    {
        Exception last = null;
        for (int i = 0; i < 6; i++)
        {
            try
            {
                var ms = new MemoryStream();
                using (var src = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                    src.CopyTo(ms);
                ms.Position = 0;
                return new ZipArchive(ms, ZipArchiveMode.Read, false);
            }
            catch (IOException e)
            {
                last = e;
                Debug.LogWarning("#STG# xlsx 读取占用 try=" + (i + 1) + "/6 " + DiagnoseLock(path) + " ex=" + e.Message);
                System.Threading.Thread.Sleep(80 * (i + 1));
            }
        }
        string diag = DiagnoseLock(path);
        Debug.LogError("#STG# xlsx 读取失败 " + diag);
        throw new IOException("读取失败（文件被占用）。请关闭 Excel 里打开的该表后重试。\n" + diag, last);
    }

    public static void PatchCell(string path, int rowId, int columnIndex1Based, string value)
    {
        using (var tmp = new MemoryStream())
        {
            using (var src = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                src.CopyTo(tmp);
            tmp.Position = 0;
            using (var zip = new ZipArchive(tmp, ZipArchiveMode.Update, true))
            {
                var sheetEntry = zip.GetEntry("xl/worksheets/sheet1.xml");
                if (sheetEntry == null)
                    throw new InvalidDataException("xlsx 没有 sheet1：" + path);
                XDocument doc;
                using (var stream = sheetEntry.Open())
                    doc = XDocument.Load(stream);

                var strings = ReadSharedStrings(zip);
                int excelRow = FindExcelRowById(doc, strings, rowId);
                if (excelRow <= 0)
                    throw new InvalidDataException("xlsx 找不到 id=" + rowId + " 文件=" + path);
                SetCellValue(doc, excelRow, columnIndex1Based, value);

                sheetEntry.Delete();
                var next = zip.CreateEntry("xl/worksheets/sheet1.xml", System.IO.Compression.CompressionLevel.Fastest);
                var settings = new System.Xml.XmlWriterSettings
                {
                    Encoding = new UTF8Encoding(false),
                    OmitXmlDeclaration = false,
                };
                using (var stream = next.Open())
                using (var writer = System.Xml.XmlWriter.Create(stream, settings))
                    doc.Save(writer);
            }
            tmp.Position = 0;
            string tmpFile = path + ".tmp";
            using (var dst = new FileStream(tmpFile, FileMode.Create, FileAccess.Write, FileShare.None))
                tmp.CopyTo(dst);
            ReplaceFile(tmpFile, path);
        }
    }

    // 表头行末尾追加列名和类型。已有同名列时不重复加，返回 1-based 列号。
    public static int EnsureColumn(string path, string columnName, string typeName)
    {
        using (var tmp = new MemoryStream())
        {
            using (var src = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                src.CopyTo(tmp);
            tmp.Position = 0;
            int colIndex;
            using (var zip = new ZipArchive(tmp, ZipArchiveMode.Update, true))
            {
                var sheetEntry = zip.GetEntry("xl/worksheets/sheet1.xml");
                if (sheetEntry == null)
                    throw new InvalidDataException("xlsx 没有 sheet1：" + path);
                XDocument doc;
                using (var stream = sheetEntry.Open())
                    doc = XDocument.Load(stream);
                var strings = ReadSharedStrings(zip);
                var rows = ReadRows(doc, strings);
                int headerRow = FindHeaderRow(rows);
                if (headerRow < 0)
                    throw new InvalidDataException("xlsx 找不到 id 表头行：" + path);

                var header = rows[headerRow];
                foreach (var kv in header)
                {
                    string name = kv.Value ?? "";
                    int hash = name.IndexOf('#');
                    if (hash >= 0) name = name.Substring(0, hash);
                    if (string.Equals(name, columnName, StringComparison.OrdinalIgnoreCase))
                        return kv.Key;
                }
                int maxCol = 0;
                foreach (int col in header.Keys)
                    if (col > maxCol) maxCol = col;
                colIndex = maxCol + 1;
                SetCellValue(doc, headerRow, colIndex, columnName);
                if (rows.ContainsKey(headerRow + 1) && LooksLikeTypeRow(rows[headerRow + 1]))
                    SetCellValue(doc, headerRow + 1, colIndex, typeName);

                sheetEntry.Delete();
                var next = zip.CreateEntry("xl/worksheets/sheet1.xml", System.IO.Compression.CompressionLevel.Fastest);
                var settings = new System.Xml.XmlWriterSettings
                {
                    Encoding = new UTF8Encoding(false),
                    OmitXmlDeclaration = false,
                };
                using (var stream = next.Open())
                using (var writer = System.Xml.XmlWriter.Create(stream, settings))
                    doc.Save(writer);
            }
            tmp.Position = 0;
            string tmpFile = path + ".tmp";
            using (var dst = new FileStream(tmpFile, FileMode.Create, FileAccess.Write, FileShare.None))
                tmp.CopyTo(dst);
            ReplaceFile(tmpFile, path);
            return colIndex;
        }
    }

    public static void AppendRows(string path, IList<object[]> rows)
    {
        if (rows == null || rows.Count == 0) return;
        using (var tmp = new MemoryStream())
        {
            using (var src = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                src.CopyTo(tmp);
            tmp.Position = 0;
            using (var zip = new ZipArchive(tmp, ZipArchiveMode.Update, true))
            {
                var sheetEntry = zip.GetEntry("xl/worksheets/sheet1.xml");
                if (sheetEntry == null)
                    throw new InvalidDataException("xlsx 没有 sheet1：" + path);
                XDocument doc;
                using (var stream = sheetEntry.Open())
                    doc = XDocument.Load(stream);

                int excelRow = MaxExcelRow(doc);
                foreach (var fields in rows)
                {
                    if (fields == null || fields.Length == 0) continue;
                    excelRow++;
                    for (int i = 0; i < fields.Length; i++)
                        SetCellValue(doc, excelRow, i + 1, CellLiteral(fields[i]));
                }

                sheetEntry.Delete();
                var next = zip.CreateEntry("xl/worksheets/sheet1.xml", System.IO.Compression.CompressionLevel.Fastest);
                var settings = new System.Xml.XmlWriterSettings
                {
                    Encoding = new UTF8Encoding(false),
                    OmitXmlDeclaration = false,
                };
                using (var stream = next.Open())
                using (var writer = System.Xml.XmlWriter.Create(stream, settings))
                    doc.Save(writer);
            }
            tmp.Position = 0;
            string tmpFile = path + ".tmp";
            using (var dst = new FileStream(tmpFile, FileMode.Create, FileAccess.Write, FileShare.None))
                tmp.CopyTo(dst);
            ReplaceFile(tmpFile, path);
        }
    }

    public static void WriteTable(string path, string tableName, Dictionary<string, int> columns, Dictionary<int, object[]> rows)
    {
        if (File.Exists(path) && HeaderMatchesColumns(path, columns))
        {
            UpsertTableRows(path, columns, rows);
            return;
        }

        var colList = new List<KeyValuePair<string, int>>(columns);
        colList.Sort((a, b) => a.Value.CompareTo(b.Value));
        int maxCol = 0;
        foreach (var kv in colList)
            if (kv.Value > maxCol) maxCol = kv.Value;

        var ids = new List<int>(rows.Keys);
        ids.Sort();

        var sb = new StringBuilder();
        sb.Append("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>");
        sb.Append("<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">");
        sb.Append("<sheetData>");
        sb.Append("<row r=\"1\"><c r=\"A1\" t=\"str\"><v>").Append(Escape(tableName)).Append("</v></c></row>");
        sb.Append("<row r=\"3\">");
        foreach (var kv in colList)
        {
            string addr = ColName(kv.Value) + "3";
            sb.Append("<c r=\"").Append(addr).Append("\" t=\"str\"><v>").Append(Escape(kv.Key)).Append("</v></c>");
        }
        sb.Append("</row>");
        sb.Append("<row r=\"4\">");
        foreach (var kv in colList)
        {
            string addr = ColName(kv.Value) + "4";
            string typeName = kv.Key == "id" ? "id" : "string";
            sb.Append("<c r=\"").Append(addr).Append("\" t=\"str\"><v>")
                .Append(Escape(kv.Key)).Append("#").Append(typeName).Append("</v></c>");
        }
        sb.Append("</row>");
        int excelRow = 5;
        foreach (int id in ids)
        {
            object[] row = rows[id];
            sb.Append("<row r=\"").Append(excelRow).Append("\">");
            for (int col = 1; col <= maxCol; col++)
            {
                object v = col - 1 < row.Length ? row[col - 1] : "";
                AppendCell(sb, ColName(col) + excelRow, v);
            }
            sb.Append("</row>");
            excelRow++;
        }
        sb.Append("</sheetData></worksheet>");

        Directory.CreateDirectory(Path.GetDirectoryName(path) ?? ".");
        string tmp = path + ".tmp";
        using (var fs = new FileStream(tmp, FileMode.Create, FileAccess.Write, FileShare.None))
        using (var zip = new ZipArchive(fs, ZipArchiveMode.Create))
        {
            WriteEntry(zip, "[Content_Types].xml",
                "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
                "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
                "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
                "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
                "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>" +
                "<Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" +
                "</Types>");
            WriteEntry(zip, "_rels/.rels",
                "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
                "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
                "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/>" +
                "</Relationships>");
            WriteEntry(zip, "xl/workbook.xml",
                "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
                "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">" +
                "<sheets><sheet name=\"" + Escape(tableName) + "\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>");
            WriteEntry(zip, "xl/_rels/workbook.xml.rels",
                "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
                "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
                "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/>" +
                "</Relationships>");
            WriteEntry(zip, "xl/worksheets/sheet1.xml", sb.ToString());
        }
        ReplaceFile(tmp, path);
    }

    // Upsert 只按列号写单元格，不会重建表头/类型行。如果磁盘上的表头是旧结构
    // （列数或列名跟当前代码的 columns 定义不一致，例如历史遗留的 background_id 列），
    // 继续 Upsert 会导致表头文字和实际写入的数据错位一整列，读的时候全部取错字段。
    // 这里先校验表头是否匹配，不匹配就让调用方走全量重建（WriteTable 的 else 分支）。
    static bool HeaderMatchesColumns(string path, Dictionary<string, int> columns)
    {
        try
        {
            using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
            using (var zip = new ZipArchive(fs, ZipArchiveMode.Read))
            {
                var sheetEntry = zip.GetEntry("xl/worksheets/sheet1.xml");
                if (sheetEntry == null) return false;
                XDocument doc;
                using (var stream = sheetEntry.Open())
                    doc = XDocument.Load(stream);
                var strings = ReadSharedStrings(zip);
                var sheetRows = ReadRows(doc, strings);
                int headerRow = FindHeaderRow(sheetRows);
                if (headerRow < 0 || !sheetRows.TryGetValue(headerRow, out var header))
                    return false;

                if (header.Count != columns.Count) return false;

                foreach (var kv in columns)
                {
                    if (!header.TryGetValue(kv.Value, out string name)) return false;
                    if (!string.Equals(name, kv.Key, StringComparison.OrdinalIgnoreCase)) return false;
                }
                return true;
            }
        }
        catch
        {
            // 读不出表头（文件被占用/格式异常等）时，宁可走一次全量重建，也不要用 Upsert 继续污染错位的表头。
            return false;
        }
    }

    // 保留第 1–4 行表结构，只按 A 列 id 更新已有数据行，没有的 id 追加到表尾。
    static void UpsertTableRows(string path, Dictionary<string, int> columns, Dictionary<int, object[]> rows)
    {
        using (var tmp = new MemoryStream())
        {
            using (var src = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                src.CopyTo(tmp);
            tmp.Position = 0;
            using (var zip = new ZipArchive(tmp, ZipArchiveMode.Update, true))
            {
                var sheetEntry = zip.GetEntry("xl/worksheets/sheet1.xml");
                if (sheetEntry == null)
                    throw new InvalidDataException("xlsx 没有 sheet1：" + path);
                XDocument doc;
                using (var stream = sheetEntry.Open())
                    doc = XDocument.Load(stream);

                var strings = ReadSharedStrings(zip);
                int maxCol = 0;
                foreach (var kv in columns)
                    if (kv.Value > maxCol) maxCol = kv.Value;

                var pending = new Dictionary<int, object[]>();
                foreach (var kv in rows)
                    pending[kv.Key] = kv.Value;

                var sheetRows = ReadRows(doc, strings);
                int headerRow = FindHeaderRow(sheetRows);
                int dataStart = headerRow >= 0 ? headerRow + 1 : 5;
                if (headerRow >= 0 && sheetRows.ContainsKey(headerRow + 1) && LooksLikeTypeRow(sheetRows[headerRow + 1]))
                    dataStart = headerRow + 2;
                if (dataStart < 5) dataStart = 5;

                foreach (var kv in sheetRows)
                {
                    if (kv.Key < dataStart) continue;
                    if (!kv.Value.TryGetValue(1, out string idRaw) || string.IsNullOrEmpty(idRaw)) continue;
                    if (!int.TryParse(idRaw, NumberStyles.Integer, CultureInfo.InvariantCulture, out int id)) continue;
                    if (!pending.TryGetValue(id, out var fields)) continue;
                    for (int col = 1; col <= maxCol; col++)
                    {
                        object v = col - 1 < fields.Length ? fields[col - 1] : "";
                        SetCellValue(doc, kv.Key, col, CellLiteral(v));
                    }
                    pending.Remove(id);
                }

                int excelRow = Math.Max(MaxExcelRow(doc), dataStart - 1);
                var newIds = new List<int>(pending.Keys);
                newIds.Sort();
                foreach (int id in newIds)
                {
                    excelRow++;
                    var fields = pending[id];
                    for (int col = 1; col <= maxCol; col++)
                    {
                        object v = col - 1 < fields.Length ? fields[col - 1] : "";
                        SetCellValue(doc, excelRow, col, CellLiteral(v));
                    }
                }

                sheetEntry.Delete();
                var next = zip.CreateEntry("xl/worksheets/sheet1.xml", System.IO.Compression.CompressionLevel.Fastest);
                var settings = new System.Xml.XmlWriterSettings
                {
                    Encoding = new UTF8Encoding(false),
                    OmitXmlDeclaration = false,
                };
                using (var stream = next.Open())
                using (var writer = System.Xml.XmlWriter.Create(stream, settings))
                    doc.Save(writer);
            }
            tmp.Position = 0;
            string tmpFile = path + ".tmp";
            using (var dst = new FileStream(tmpFile, FileMode.Create, FileAccess.Write, FileShare.None))
                tmp.CopyTo(dst);
            ReplaceFile(tmpFile, path);
        }
    }

    public static string DiagnoseLock(string path)
    {
        var sb = new StringBuilder();
        sb.Append("path=").Append(path);
        sb.Append(" exists=").Append(File.Exists(path));
        if (File.Exists(path))
        {
            var info = new FileInfo(path);
            sb.Append(" size=").Append(info.Length);
            sb.Append(" lastWrite=").Append(info.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture));
            sb.Append(" attrs=").Append(info.Attributes);
        }
        string dir = Path.GetDirectoryName(path) ?? "";
        string stem = Path.GetFileNameWithoutExtension(path);
        string excelLock = Path.Combine(dir, "~$" + stem + Path.GetExtension(path));
        sb.Append(" excelLock=").Append(File.Exists(excelLock) ? excelLock : "none");
        sb.Append(" unityUpdating=").Append(UnityEditor.EditorApplication.isUpdating);
        sb.Append(" compiling=").Append(UnityEditor.EditorApplication.isCompiling);
        try
        {
            using (new FileStream(path, FileMode.Open, FileAccess.ReadWrite, FileShare.None)) { }
            sb.Append(" exclusive=ok");
        }
        catch (Exception e)
        {
            sb.Append(" exclusive=").Append(e.GetType().Name).Append(":").Append(e.Message);
        }
        return sb.ToString();
    }

    static void ReplaceFile(string tmpPath, string destPath)
    {
        const int tries = 8;
        Exception last = null;
        for (int i = 0; i < tries; i++)
        {
            try
            {
                if (File.Exists(destPath))
                {
                    File.Copy(tmpPath, destPath, true);
                    File.Delete(tmpPath);
                }
                else
                {
                    File.Move(tmpPath, destPath);
                }
                Debug.Log("#STG# xlsx 写回成功 " + destPath + " try=" + (i + 1));
                return;
            }
            catch (IOException e)
            {
                last = e;
                Debug.LogWarning("#STG# xlsx 写回占用 try=" + (i + 1) + "/" + tries + " " + DiagnoseLock(destPath) + " ex=" + e.Message);
                System.Threading.Thread.Sleep(120 * (i + 1));
            }
        }
        string diag = DiagnoseLock(destPath);
        Debug.LogError("#STG# xlsx 写回失败 " + diag);
        try { if (File.Exists(tmpPath)) File.Delete(tmpPath); } catch { }
        throw new IOException("写回失败（文件被占用）。请关闭 Excel 里打开的该表后重试。\n" + diag, last);
    }

    static void WriteEntry(ZipArchive zip, string name, string xml)
    {
        var entry = zip.CreateEntry(name, System.IO.Compression.CompressionLevel.Fastest);
        using (var stream = entry.Open())
        {
            var bytes = Encoding.UTF8.GetBytes(xml);
            stream.Write(bytes, 0, bytes.Length);
        }
    }

    static SortedDictionary<int, Dictionary<int, string>> ReadRows(XDocument doc, List<string> strings)
    {
        var rows = new SortedDictionary<int, Dictionary<int, string>>();
        var sheetData = doc.Root.Element(Ns + "sheetData");
        if (sheetData == null) return rows;
        foreach (var rowEl in sheetData.Elements(Ns + "row"))
        {
            if (!int.TryParse((string)rowEl.Attribute("r"), out int rowNum)) continue;
            var cells = new Dictionary<int, string>();
            foreach (var c in rowEl.Elements(Ns + "c"))
            {
                string r = (string)c.Attribute("r");
                if (string.IsNullOrEmpty(r)) continue;
                int col = ColumnIndex(r);
                cells[col] = CellText(c, strings);
            }
            if (cells.Count > 0)
                rows[rowNum] = cells;
        }
        return rows;
    }

    static int FindHeaderRow(SortedDictionary<int, Dictionary<int, string>> rows)
    {
        foreach (var kv in rows)
        {
            if (kv.Value.TryGetValue(1, out string a) && string.Equals(a, "id", StringComparison.OrdinalIgnoreCase))
                return kv.Key;
        }
        return -1;
    }

    static List<string> ReadSharedStrings(ZipArchive zip)
    {
        var list = new List<string>();
        var entry = zip.GetEntry("xl/sharedStrings.xml");
        if (entry == null) return list;
        XDocument doc;
        using (var stream = entry.Open())
            doc = XDocument.Load(stream);
        foreach (var si in doc.Root.Elements(Ns + "si"))
        {
            var sb = new StringBuilder();
            foreach (var t in si.Descendants(Ns + "t"))
                sb.Append(t.Value);
            list.Add(sb.ToString());
        }
        return list;
    }

    static string CellText(XElement c, List<string> strings)
    {
        string t = (string)c.Attribute("t");
        var isEl = c.Element(Ns + "is");
        if (isEl != null)
        {
            var sb = new StringBuilder();
            foreach (var n in isEl.Descendants(Ns + "t"))
                sb.Append(n.Value);
            return sb.ToString();
        }
        var v = c.Element(Ns + "v");
        if (v == null) return "";
        if (t == "s")
        {
            if (int.TryParse(v.Value, out int idx) && idx >= 0 && idx < strings.Count)
                return strings[idx];
            return "";
        }
        if (t == "inlineStr" || t == "str") return v.Value;
        return v.Value ?? "";
    }

    static bool LooksLikeTypeRow(Dictionary<int, string> cells)
    {
        int hits = 0;
        foreach (var v in cells.Values)
        {
            if (v != null && v.Contains("#")) hits++;
        }
        return hits >= 2;
    }

    static object ParseCell(string raw)
    {
        if (string.IsNullOrEmpty(raw)) return "";
        if (int.TryParse(raw, NumberStyles.Integer, CultureInfo.InvariantCulture, out int i)) return i;
        if (double.TryParse(raw, NumberStyles.Float, CultureInfo.InvariantCulture, out double d))
        {
            if (Math.Abs(d - Math.Round(d)) < 0.0000001) return (int)Math.Round(d);
            return d;
        }
        return raw;
    }

    static int ColumnIndex(string cellRef)
    {
        var m = CellRef.Match(cellRef);
        if (!m.Success) return 0;
        int n = 0;
        foreach (char ch in m.Groups[1].Value)
            n = n * 26 + (ch - 'A' + 1);
        return n;
    }

    static string ColName(int index1)
    {
        var sb = new StringBuilder();
        int n = index1;
        while (n > 0)
        {
            n--;
            sb.Insert(0, (char)('A' + n % 26));
            n /= 26;
        }
        return sb.ToString();
    }

    static int MaxExcelRow(XDocument doc)
    {
        var sheetData = doc.Root.Element(Ns + "sheetData");
        if (sheetData == null) return 0;
        int max = 0;
        foreach (var rowEl in sheetData.Elements(Ns + "row"))
        {
            if (!int.TryParse((string)rowEl.Attribute("r"), out int rowNum)) continue;
            if (rowNum > max) max = rowNum;
        }
        return max;
    }

    static string CellLiteral(object v)
    {
        if (v == null) return "";
        if (v is string s) return s;
        return Convert.ToString(v, CultureInfo.InvariantCulture) ?? "";
    }

    static int FindExcelRowById(XDocument doc, List<string> strings, int rowId)
    {
        var sheetData = doc.Root.Element(Ns + "sheetData");
        if (sheetData == null) return -1;
        string want = rowId.ToString(CultureInfo.InvariantCulture);
        foreach (var rowEl in sheetData.Elements(Ns + "row"))
        {
            if (!int.TryParse((string)rowEl.Attribute("r"), out int rowNum)) continue;
            foreach (var c in rowEl.Elements(Ns + "c"))
            {
                if (ColumnIndex((string)c.Attribute("r") ?? "") != 1) continue;
                if (CellText(c, strings) == want) return rowNum;
            }
        }
        return -1;
    }

    static void SetCellValue(XDocument doc, int excelRow, int columnIndex1Based, string value)
    {
        var sheetData = doc.Root.Element(Ns + "sheetData");
        XElement rowEl = null;
        foreach (var r in sheetData.Elements(Ns + "row"))
        {
            if ((string)r.Attribute("r") == excelRow.ToString(CultureInfo.InvariantCulture))
            {
                rowEl = r;
                break;
            }
        }
        if (rowEl == null)
        {
            rowEl = new XElement(Ns + "row", new XAttribute("r", excelRow.ToString(CultureInfo.InvariantCulture)));
            sheetData.Add(rowEl);
        }

        string addr = ColName(columnIndex1Based) + excelRow;
        XElement cell = null;
        foreach (var c in rowEl.Elements(Ns + "c"))
        {
            if ((string)c.Attribute("r") == addr)
            {
                cell = c;
                break;
            }
        }
        if (cell == null)
        {
            cell = new XElement(Ns + "c", new XAttribute("r", addr));
            rowEl.Add(cell);
        }
        cell.Elements().Remove();
        var t = cell.Attribute("t");
        if (t != null) t.Remove();
        if (double.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture, out _))
        {
            cell.Add(new XElement(Ns + "v", value ?? ""));
        }
        else
        {
            cell.SetAttributeValue("t", "str");
            cell.Add(new XElement(Ns + "v", value ?? ""));
        }
    }

    static void AppendCell(StringBuilder sb, string addr, object v)
    {
        if (v == null || (v is string s && s.Length == 0))
        {
            sb.Append("<c r=\"").Append(addr).Append("\" t=\"str\"><v></v></c>");
            return;
        }
        if (v is int || v is long || v is float || v is double)
        {
            sb.Append("<c r=\"").Append(addr).Append("\"><v>")
                .Append(Convert.ToString(v, CultureInfo.InvariantCulture))
                .Append("</v></c>");
            return;
        }
        sb.Append("<c r=\"").Append(addr).Append("\" t=\"str\"><v>")
            .Append(Escape(Convert.ToString(v, CultureInfo.InvariantCulture)))
            .Append("</v></c>");
    }

    static string Escape(string s)
    {
        if (string.IsNullOrEmpty(s)) return "";
        return s.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace("\"", "&quot;");
    }
}
