/**
 * [INPUT]: 依赖 System.IO.Compression / System.Text.RegularExpressions；读取 TapTap 导出目录（converted/game/ 下的 game.zip、game_wasm_split.zip、game.json、project.config.json、*.wasm.br）
 * [OUTPUT]: 对外提供 TapTapArtifactValidator.Validate(root, expectedOrientation, cdn) → TapTapArtifactReport（Errors / Warnings / Notes + Summary()）
 * [POS]: Editor 侧 TapTap 产物校验（T2.3，按官方文档修正版）：结构三件套、deviceOrientation、wasm.br 分包阈值做硬校验；showStatusBar/networkTimeout 缺失只记 NOTE；插件私有字段与文本扫描(引擎/兼容层自带命中)只记 WARN
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;

public sealed class TapTapArtifactReport
{
    public readonly List<string> Errors = new List<string>();
    public readonly List<string> Warnings = new List<string>();
    public readonly List<string> Notes = new List<string>();

    public bool Ok { get { return Errors.Count == 0; } }

    public string Summary()
    {
        StringBuilder sb = new StringBuilder();
        sb.Append("Errors: ").Append(Errors.Count).Append(" / Warnings: ").Append(Warnings.Count).Append('\n');
        foreach (string e in Errors) sb.Append("  [ERROR] ").Append(e).Append('\n');
        foreach (string w in Warnings) sb.Append("  [WARN]  ").Append(w).Append('\n');
        foreach (string n in Notes) sb.Append("  [NOTE]  ").Append(n).Append('\n');
        return sb.ToString();
    }
}

public static class TapTapArtifactValidator
{
    // 官方包体：整包 ≤ 60MB；wasm.br > 6MB 建议分包 / > 10MB 必须分包
    public const long MaxPackageBytes = 60L * 1024 * 1024;
    public const long WasmSplitWarnBytes = 6L * 1024 * 1024;
    public const long WasmSplitMustBytes = 10L * 1024 * 1024;
    // 发布手册（mini_app 上传）：ZIP ≤ 20MB，仅提示
    public const long UploadHandbookHintBytes = 20L * 1024 * 1024;
    private const string SymbolsFileName = "webgl.wasm.symbols.unityweb";

    private static readonly string[] RequiredZipRootFiles = { "game.js", "game.json", "project.config.json" };
    private static readonly string[] NetworkTimeoutKeys = { "request", "connectSocket", "uploadFile", "downloadFile" };

    private static readonly string[] HttpWhitelistFragments =
    {
        "w3.org", "purl.org", "json-schema.org", "schemas.android.com", "schemas.microsoft.com",
        "ns.adobe.com", "example.com"
    };

    /// <summary>校验导出目录。expectedOrientation: 0 纵向 / 1 横向 / &lt;0 跳过方向比对；cdn: 文本扫描白名单主机</summary>
    public static TapTapArtifactReport Validate(string root, int expectedOrientation = -1, string cdn = null,
        string expectedAppId = null, string expectedVersion = null)
    {
        TapTapArtifactReport report = new TapTapArtifactReport();
        if (string.IsNullOrEmpty(root) || !Directory.Exists(root))
        {
            report.Errors.Add("导出目录不存在: " + root);
            return report;
        }

        // 1. 定位产物目录：官方口径是 <导出根>/converted/game/，兼容 zip 直接在根或任意 ≤3 层子目录
        string exportDir = FindExportDir(root);
        if (exportDir == null) exportDir = root;
        report.Notes.Add("产物目录: " + exportDir);

        string gameZip = Path.Combine(exportDir, "game.zip");
        string splitZip = Path.Combine(exportDir, "game_wasm_split.zip");
        bool hasGameZip = File.Exists(gameZip);
        bool hasSplitZip = File.Exists(splitZip);
        if (!hasGameZip) report.Errors.Add("缺少 game.zip（上传用主包）");
        if (!hasSplitZip) report.Errors.Add("缺少 game_wasm_split.zip（全量 / Wasm 分包用）");

        // 2. game.json：优先磁盘，其次从 game.zip 里读
        string gameJsonText = ReadGameJson(exportDir, gameZip, report);
        bool wasmSplitSupport = false;
        if (gameJsonText != null)
        {
            bool splitValue;
            if (TryReadBool(gameJsonText, "isWasmSplitSupport", out splitValue))
                report.Notes.Add("game.json(磁盘/game.zip) isWasmSplitSupport=" + splitValue + "（PostProcess 打完全量包后会把磁盘这份改回 false，属正常）");
            string toolVer;
            if (TryReadString(gameJsonText, "convertToolVersion", out toolVer))
                report.Notes.Add("插件字段 convertToolVersion=" + toolVer);

            ValidateGameJson(gameJsonText, expectedOrientation, report);

            // 产物内身份与配置源对账（防止用旧包 / 错渠道 ID 出包后直接上传）
            if (!string.IsNullOrEmpty(expectedAppId))
            {
                string artifactAppId;
                if (!TryReadString(gameJsonText, "appId", out artifactAppId))
                    report.Errors.Add("game.json 缺少 appId，无法与配置源对账");
                else if (artifactAppId != expectedAppId)
                    report.Errors.Add("game.json appId=" + artifactAppId + " 与配置源 appId=" + expectedAppId +
                                      " 不一致（产物可能是旧包或错渠道，禁止上传）");
                else
                    report.Notes.Add("game.json appId=" + artifactAppId + "（与配置源一致）");
            }
            if (!string.IsNullOrEmpty(expectedVersion))
            {
                string artifactVersion;
                if (!TryReadString(gameJsonText, "productVersion", out artifactVersion))
                    report.Errors.Add("game.json 缺少 productVersion，无法与配置源对账");
                else if (artifactVersion != expectedVersion)
                    report.Errors.Add("game.json productVersion=" + artifactVersion + " 与配置源 appVersion=" +
                                      expectedVersion + " 不一致（产物可能是旧包，禁止上传）");
                else
                    report.Notes.Add("game.json productVersion=" + artifactVersion + "（与配置源一致）");
            }
        }

        // 真实的分包能力记录在 game_wasm_split.zip 内的 game.json（磁盘那份被 PostProcess 改回 false 了）
        if (hasSplitZip)
        {
            string splitJson = ReadEntryText(splitZip, "game.json");
            bool splitFlag;
            if (splitJson != null && TryReadBool(splitJson, "isWasmSplitSupport", out splitFlag))
            {
                wasmSplitSupport = splitFlag;
                report.Notes.Add("game_wasm_split.zip isWasmSplitSupport=" + splitFlag);
            }
        }

        // 3. zip 结构与体积
        if (hasGameZip)
        {
            long size = new FileInfo(gameZip).Length;
            report.Notes.Add("game.zip 体积 " + Mb(size) + " MB");
            if (size > MaxPackageBytes)
                report.Errors.Add("game.zip 体积 " + Mb(size) + " MB，超过官方整包上限 60MB");
            else if (size > UploadHandbookHintBytes)
                report.Warnings.Add("game.zip 体积 " + Mb(size) + " MB，超过发布手册 mini_app 上传上限（≤ 20MB），上传前确认平台当前限制");
            CheckZip(gameZip, report, false, wasmSplitSupport);
        }
        if (hasSplitZip)
        {
            report.Notes.Add("game_wasm_split.zip 体积 " + Mb(new FileInfo(splitZip).Length) + " MB");
            CheckZip(splitZip, report, true, wasmSplitSupport);
        }

        // 4. wasm.br 体积（分包阈值 6MB / 10MB）
        CheckWasmBr(exportDir, report);

        // 5. 文本扫描
        ScanDirectory(exportDir, report, cdn);

        return report;
    }

    private static string FindExportDir(string root)
    {
        string converted = Path.Combine(Path.Combine(root, "converted"), "game");
        if (File.Exists(Path.Combine(converted, "game.zip"))) return converted;
        if (File.Exists(Path.Combine(root, "game.zip"))) return root;

        // 广度优先找 3 层内带 game.zip 的目录
        string[] candidates = Directory.GetFiles(root, "game.zip", SearchOption.AllDirectories);
        if (candidates.Length > 0)
        {
            string dir = Path.GetDirectoryName(candidates[0]);
            string rel = root.EndsWith("/") ? dir.Substring(root.Length) : dir.Substring(root.Length + 1);
            int depth = rel.Length == 0 ? 0 : rel.Split('/', '\\').Length;
            if (depth <= 3) return dir;
        }
        return null;
    }

    private static string ReadGameJson(string exportDir, string gameZip, TapTapArtifactReport report)
    {
        string disk = Path.Combine(exportDir, "game.json");
        if (File.Exists(disk)) return File.ReadAllText(disk, Encoding.UTF8);

        if (File.Exists(gameZip))
        {
            try
            {
                using (FileStream fs = File.OpenRead(gameZip))
                using (ZipArchive archive = new ZipArchive(fs, ZipArchiveMode.Read))
                {
                    foreach (ZipArchiveEntry entry in archive.Entries)
                    {
                        if (string.Equals(entry.FullName.Replace('\\', '/').TrimStart('/'), "game.json", StringComparison.Ordinal))
                        {
                            using (StreamReader sr = new StreamReader(entry.Open(), Encoding.UTF8))
                                return sr.ReadToEnd();
                        }
                    }
                }
            }
            catch (Exception e)
            {
                report.Errors.Add("从 game.zip 读取 game.json 失败: " + e.Message);
            }
        }

        report.Errors.Add("找不到 game.json（导出目录磁盘与 game.zip 内都没有）");
        return null;
    }

    private static string ReadEntryText(string zipPath, string entryName)
    {
        try
        {
            using (FileStream fs = File.OpenRead(zipPath))
            using (ZipArchive archive = new ZipArchive(fs, ZipArchiveMode.Read))
            {
                foreach (ZipArchiveEntry entry in archive.Entries)
                {
                    if (string.Equals(entry.FullName.Replace('\\', '/').TrimStart('/'), entryName, StringComparison.Ordinal))
                    {
                        using (StreamReader sr = new StreamReader(entry.Open(), Encoding.UTF8))
                            return sr.ReadToEnd();
                    }
                }
            }
        }
        catch
        {
            // 读不到就按默认 false 处理，不阻断
        }
        return null;
    }

    // 官方字段校验：deviceOrientation ∈ {portrait,landscape} 是硬校验（必填、决定了屏幕方向）；
    // showStatusBar / networkTimeout 官方有默认值（true / 60000ms），插件 2.0.22 默认不写 → 缺失只记 NOTE，写了才校验
    private static void ValidateGameJson(string json, int expectedOrientation, TapTapArtifactReport report)
    {
        string orientation;
        if (!TryReadString(json, "deviceOrientation", out orientation))
        {
            report.Errors.Add("game.json 缺少 deviceOrientation（官方字段，应为 portrait / landscape）");
        }
        else if (orientation != "portrait" && orientation != "landscape")
        {
            report.Errors.Add("game.json 的 deviceOrientation 非法: \"" + orientation + "\"（只允许 portrait / landscape）");
        }
        else
        {
            report.Notes.Add("deviceOrientation=" + orientation);
            if (expectedOrientation == 0 && orientation != "portrait")
                report.Errors.Add("Profile.orientation=0（纵向）但 game.json deviceOrientation=" + orientation);
            if (expectedOrientation == 1 && orientation != "landscape")
                report.Errors.Add("Profile.orientation=1（横向）但 game.json deviceOrientation=" + orientation);
        }

        string boolRaw;
        if (!TryReadRaw(json, "showStatusBar", out boolRaw))
            report.Notes.Add("game.json 未写 showStatusBar（可选字段，平台默认 true）");
        else if (boolRaw != "true" && boolRaw != "false")
            report.Errors.Add("game.json showStatusBar 不是布尔值: " + boolRaw);

        Match timeout = Regex.Match(json, "\"networkTimeout\"\\s*:\\s*\\{([^}]*)\\}");
        if (!timeout.Success)
        {
            report.Notes.Add("game.json 未写 networkTimeout（可选字段，平台默认 60000ms）");
        }
        else
        {
            string body = timeout.Groups[1].Value;
            foreach (string key in NetworkTimeoutKeys)
            {
                Match m = Regex.Match(body, "\"" + key + "\"\\s*:\\s*(\\d+)");
                if (!m.Success)
                    report.Errors.Add("game.json networkTimeout 缺少 " + key);
                else
                {
                    long v;
                    if (!long.TryParse(m.Groups[1].Value, out v) || v <= 0)
                        report.Errors.Add("game.json networkTimeout." + key + " 不是正数: " + m.Groups[1].Value);
                }
            }
        }
    }

    private static void CheckZip(string zipPath, TapTapArtifactReport report, bool expectSymbols, bool wasmSplitSupport)
    {
        string zipName = Path.GetFileName(zipPath);
        try
        {
            using (FileStream fs = File.OpenRead(zipPath))
            using (ZipArchive archive = new ZipArchive(fs, ZipArchiveMode.Read))
            {
                var rootFiles = new HashSet<string>();
                bool hasSymbols = false;
                foreach (ZipArchiveEntry entry in archive.Entries)
                {
                    string n = entry.FullName.Replace('\\', '/').TrimStart('/');
                    if (!n.Contains("/")) rootFiles.Add(n);
                    if (n.EndsWith(SymbolsFileName, StringComparison.Ordinal)) hasSymbols = true;
                }

                foreach (string req in RequiredZipRootFiles)
                {
                    if (!rootFiles.Contains(req))
                        report.Errors.Add(zipName + " 根目录缺少 " + req + "（三件套应齐全）");
                }

                // PostProcess：game.zip 剔除 webgl.wasm.symbols.unityweb；game_wasm_split.zip 为全量、保留它
                if (!expectSymbols && hasSymbols)
                    report.Errors.Add(zipName + " 内包含 " + SymbolsFileName + "（game.zip 应剔除符号文件）");
                if (expectSymbols && !hasSymbols)
                {
                    string msg = zipName + " 内没有 " + SymbolsFileName + "（全量包应保留）";
                    if (wasmSplitSupport) report.Errors.Add(msg);
                    else report.Warnings.Add(msg + "；当前 isWasmSplitSupport=false（非 IL2CPP 构建不会产出 Wasm 分包）");
                }
            }
        }
        catch (Exception e)
        {
            report.Errors.Add("读取 " + zipName + " 失败: " + e.Message);
        }
    }

    private static void CheckWasmBr(string exportDir, TapTapArtifactReport report)
    {
        long max = 0;
        string maxFile = null;
        foreach (string f in Directory.GetFiles(exportDir, "*.wasm.br", SearchOption.AllDirectories))
        {
            long len = new FileInfo(f).Length;
            if (len > max) { max = len; maxFile = f; }
        }
        if (maxFile == null)
        {
            report.Warnings.Add("导出目录下没有 *.wasm.br（非 Brotli 压缩或不是 Unity WebGL 产物？）");
            return;
        }
        report.Notes.Add("最大 wasm.br: " + Path.GetFileName(maxFile) + " = " + Mb(max) + " MB");
        if (max > WasmSplitMustBytes)
            report.Errors.Add("*.wasm.br 体积 " + Mb(max) + " MB > 10MB，按官方要求必须开启 Wasm 分包（平台侧扫码采集流程）");
        else if (max > WasmSplitWarnBytes)
            report.Warnings.Add("*.wasm.br 体积 " + Mb(max) + " MB > 6MB，官方建议开启 Wasm 分包");
    }

    private static void ScanDirectory(string dir, TapTapArtifactReport report, string cdn)
    {
        if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir)) return;

        string cdnHost = "";
        if (!string.IsNullOrEmpty(cdn))
        {
            Uri uri;
            if (Uri.TryCreate(cdn, UriKind.Absolute, out uri)) cdnHost = uri.Host;
        }

        var httpHits = new List<string>();
        var callHits = new List<string>();
        var localhostHits = new List<string>();
        var wsHits = new List<string>();

        foreach (string file in Directory.GetFiles(dir, "*.*", SearchOption.AllDirectories))
        {
            string ext = Path.GetExtension(file).ToLowerInvariant();
            if (ext != ".js" && ext != ".json" && ext != ".html") continue;
            FileInfo fi = new FileInfo(file);
            if (fi.Length > 8 * 1024 * 1024) continue;

            string text;
            try { text = File.ReadAllText(file, Encoding.UTF8); }
            catch { continue; }
            string rel = file.Substring(dir.Length).TrimStart('/', '\\');

            if (text.IndexOf("localhost", StringComparison.OrdinalIgnoreCase) >= 0)
                AddUnique(localhostHits, rel + " @ " + LineOf(text, "localhost"));
            if (text.IndexOf("ws://", StringComparison.OrdinalIgnoreCase) >= 0)
                AddUnique(wsHits, rel + " @ " + LineOf(text, "ws://"));

            foreach (Match m in Regex.Matches(text, @"http://[A-Za-z0-9\-\._]+"))
            {
                string host = m.Value.Substring(7);
                if (host == cdnHost) continue;
                bool ok = false;
                foreach (string w in HttpWhitelistFragments)
                {
                    if (host.IndexOf(w, StringComparison.OrdinalIgnoreCase) >= 0) { ok = true; break; }
                }
                if (!ok && host.EndsWith("taptap.cn", StringComparison.OrdinalIgnoreCase)) ok = true;
                if (!ok && host.EndsWith("taptap.com", StringComparison.OrdinalIgnoreCase)) ok = true;
                if (!ok) AddUnique(httpHits, rel + " -> " + m.Value);
            }

            // TapTap 运行时是 tap.*；插件自带的 wx 兼容层会引用 wx.*，所以只提示不判死
            foreach (Match m in Regex.Matches(text, @"(?<![A-Za-z0-9_$.])(wx|tt|gamebox)\."))
                AddUnique(callHits, rel + " -> " + m.Value);
        }

        // 业务逻辑在 wasm 里，JS 文本全是 Unity 引擎 / 插件 / 微信兼容层生成的：
        // 首跑实测 webgl.loader.js 含 localhost（引擎开发服务器判断）、webgl.framework.js 含 ws:// 与 wx.
        // 因此文本扫描统一降级为 WARN，只用于人工核对（例如 CDN/业务 URL 配置写错），不阻断构建
        if (localhostHits.Count > 0) report.Warnings.Add("产物文本出现 localhost（多为 Unity loader/框架自带）: " + JoinCapped(localhostHits));
        if (wsHits.Count > 0) report.Warnings.Add("产物文本出现明文 ws://（多为 emscripten 框架自带）: " + JoinCapped(wsHits));
        if (httpHits.Count > 0) report.Warnings.Add("产物文本出现明文 http://（未在白名单/CDN 内）: " + JoinCapped(httpHits));
        if (callHits.Count > 0) report.Warnings.Add("产物文本出现 wx./tt./gamebox. 调用（确认不是业务层直调）: " + JoinCapped(callHits));
    }

    // ===== JSON 轻量读取（避免 Editor 下 LitJson 双份歧义，手工正则即可） =====

    private static bool TryReadRaw(string json, string key, out string raw)
    {
        raw = null;
        Match m = Regex.Match(json, "\"" + Regex.Escape(key) + "\"\\s*:\\s*(true|false|\"[^\"]*\"|-?\\d+)");
        if (!m.Success) return false;
        raw = m.Groups[1].Value;
        return true;
    }

    private static bool TryReadString(string json, string key, out string value)
    {
        value = null;
        Match m = Regex.Match(json, "\"" + Regex.Escape(key) + "\"\\s*:\\s*\"([^\"]*)\"");
        if (!m.Success) return false;
        value = m.Groups[1].Value;
        return true;
    }

    private static bool TryReadBool(string json, string key, out bool value)
    {
        value = false;
        string raw;
        if (!TryReadRaw(json, key, out raw)) return false;
        if (raw == "true") { value = true; return true; }
        if (raw == "false") { value = false; return true; }
        return false;
    }

    private static string LineOf(string text, string token)
    {
        int idx = text.IndexOf(token, StringComparison.OrdinalIgnoreCase);
        if (idx < 0) return "";
        int start = text.LastIndexOf('\n', idx) + 1;
        int end = text.IndexOf('\n', idx);
        if (end < 0) end = text.Length;
        string line = text.Substring(start, end - start).Trim();
        return line.Length > 120 ? line.Substring(0, 120) + "..." : line;
    }

    private static void AddUnique(List<string> list, string value)
    {
        if (!list.Contains(value)) list.Add(value);
    }

    private static string JoinCapped(List<string> items)
    {
        const int cap = 8;
        int n = Math.Min(cap, items.Count);
        string s = string.Join(" | ", items.GetRange(0, n).ToArray());
        if (items.Count > cap) s += " | ...(+" + (items.Count - cap) + ")";
        return s;
    }

    private static string Mb(long bytes)
    {
        return (bytes / (1024.0 * 1024.0)).ToString("0.00");
    }
}
#endif
