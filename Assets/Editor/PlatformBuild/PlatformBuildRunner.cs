/**
 * [INPUT]: 依赖 BuildTargetCatalog / BuildTargetConfig / BuildContext / IBuildStep / PackageSetValidator / TapTapMiniGameStep
 * [OUTPUT]: 对外提供 PlatformBuildRunner：菜单 Build/Platform/* 与批处理入口 BuildFromCommandLine(-buildTargetKey ...)
 * [POS]: 配置驱动多平台打包的唯一入口：校验配置与集合 → 快照并应用宏/PlayerSettings → 分派 IBuildStep → 产物校验与 manifest → 还原设置
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
#pragma warning disable 0618 // 校验旧 TapTapBuildInfo.asset 与单一配置源的一致性
using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using UnityEditor;
using UnityEngine;

public static class PlatformBuildRunner
{
    private const string ManifestFileName = "build-manifest.json";

    [MenuItem("Build/Platform/1. 校验 7 档位配置")]
    public static void MenuValidateConfig()
    {
        BuildTargetCatalog catalog = BuildTargetCatalog.LoadOrDefault();
        StringBuilder sb = new StringBuilder();
        bool hasAsset = AssetDatabase.LoadAssetAtPath<BuildTargetCatalog>(BuildTargetCatalog.DefaultAssetPath) != null;
        sb.AppendLine("配置源: " + (hasAsset ? BuildTargetCatalog.DefaultAssetPath : "内存默认（尚未生成资产）"));
        foreach (BuildTargetConfig c in catalog.targets)
        {
            List<string> problems = ValidateConfig(c, false);
            string status = (c.ready && problems.Count == 0) ? "[READY] " : "[BLOCK] ";
            sb.AppendLine(status + c.targetKey + " | " + c.packageSet + " | " + c.displayName);
            foreach (string p in problems) sb.AppendLine("        - " + p);
            if (!c.ready && !string.IsNullOrEmpty(c.blockers)) sb.AppendLine("        - " + c.blockers);
        }
        string text = sb.ToString();
        Debug.Log("[PlatformBuildRunner] 配置校验\n" + text);
        EditorUtility.DisplayDialog("7 档位配置校验", text, "确定");
    }

    [MenuItem("Build/Platform/2. 生成/刷新 BuildTargets.asset")]
    public static void MenuCreateCatalog()
    {
        BuildTargetCatalog.SaveDefaultCatalog();
    }

    [MenuItem("Build/Platform/3. 按配置构建 Default 档位（当前 taptap_minigame）")]
    public static void MenuBuildDefault()
    {
        BuildTargetConfig config = BuildTargetCatalog.LoadOrDefault().Find(BuildTargetCatalog.DefaultKey);
        BuildContext context;
        List<string> problems = Build(config, null, null, null, false, out context);
        if (problems.Count > 0)
        {
            Debug.LogError("[PlatformBuildRunner] 构建失败:\n- " + string.Join("\n- ", problems.ToArray()));
            EditorUtility.DisplayDialog("构建失败", string.Join("\n", problems.ToArray()), "确定");
            return;
        }
        EditorUtility.DisplayDialog("构建完成",
            config.targetKey + " 构建完成\n" + context.ManifestPath + "\n\n" +
            string.Join("\n", context.Messages.ToArray()), "确定");
    }

    // ===== 批处理入口 =====

    /// <summary>
    /// 批处理入口：-buildTargetKey &lt;key&gt; [-configPath &lt;asset&gt;] [-appId &lt;id&gt;]
    /// [-outputDir &lt;dir&gt;] [-buildVersion &lt;x.y.z&gt;] [-keepArchives &lt;n&gt;] [-validateOnly]
    /// 注意：不能用 -version（Unity 内置参数，会打印版本后直接退出）
    /// </summary>
    public static void BuildFromCommandLine()
    {
        int code = 0;
        try
        {
            string keyArg = GetArgValue("-buildTargetKey");
            string configPath = GetArgValue("-configPath");
            if (string.IsNullOrEmpty(keyArg))
            {
                Debug.LogError("[PlatformBuildRunner] 缺少 -buildTargetKey，拒绝静默回落到默认档位；请显式指定 7 档之一");
                code = 1;
                return;
            }
            BuildTargetKey key = ParseKey(keyArg);
            if (key == BuildTargetKey.None)
            {
                Debug.LogError("[PlatformBuildRunner] 未知 -buildTargetKey: " + keyArg + "，拒绝静默回落到默认档位");
                code = 1;
                return;
            }

            BuildTargetCatalog catalog = LoadCatalog(configPath);
            BuildTargetConfig config = catalog.Find(key);
            if (config == null)
            {
                Debug.LogError("[PlatformBuildRunner] 配置中找不到档位: " + key);
                code = 1;
                return;
            }

            // 命令行覆盖只作用于内存副本
            config = config.Clone();
            string appIdOverride = GetArgValue("-appId");
            string versionOverride = GetArgValue("-buildVersion");
            string outputOverride = GetArgValue("-outputDir");
            bool validateOnly = HasArg("-validateOnly");
            if (!string.IsNullOrEmpty(appIdOverride)) config.appId = appIdOverride;
            if (!string.IsNullOrEmpty(versionOverride)) config.appVersion = versionOverride;
            if (!string.IsNullOrEmpty(outputOverride)) config.outputDir = outputOverride;

            BuildContext context;
            List<string> problems = Build(config, appIdOverride, versionOverride, outputOverride, validateOnly, out context);
            if (problems.Count > 0)
            {
                Debug.LogError("[PlatformBuildRunner] 失败:\n- " + string.Join("\n- ", problems.ToArray()));
                code = 1;
            }
            else
            {
                Debug.Log("[PlatformBuildRunner] 成功" + (validateOnly ? "（仅校验）" : "") +
                          " key=" + config.targetKey + " packageSet=" + config.packageSet);
            }
        }
        catch (Exception e)
        {
            Debug.LogError("[PlatformBuildRunner] 异常: " + e);
            code = 1;
        }
        finally
        {
            if (Application.isBatchMode) EditorApplication.Exit(code);
        }
    }

    /// <summary>统一构建流程；返回空列表 = 成功</summary>
    public static List<string> Build(
        BuildTargetConfig config, string appIdOverride, string versionOverride,
        string outputDirOverride, bool validateOnly, out BuildContext context)
    {
        context = BuildContext.Create(config, appIdOverride, versionOverride, outputDirOverride);

        // 命令行覆盖只作用于内存副本；校验必须针对覆盖后的最终配置
        BuildTargetConfig effective = config.Clone();
        effective.appId = context.AppId;
        effective.appVersion = context.AppVersion;
        effective.outputDir = context.OutputDir;
        List<string> problems = ValidateConfig(effective, true);
        if (problems.Count > 0) return problems;
        context.Config = effective;

        IBuildStep step = ResolveStep(effective.targetKey);
        if (step == null)
        {
            problems.Add("档位 " + effective.targetKey + " 尚无 IBuildStep 实现" +
                         (string.IsNullOrEmpty(effective.blockers) ? "" : "：" + effective.blockers));
            return problems;
        }

        SettingsSnapshot snapshot = SettingsSnapshot.Capture();
        try
        {
            problems = ApplySettings(effective);
            if (problems.Count > 0) return problems;

            if (validateOnly)
            {
                context.Messages.Add("[validateOnly] 配置 / 集合 / 宏 / 步骤均已就绪，未执行构建");
                return new List<string>();
            }

            string archiveNote = ArchivePreviousArtifacts(context);
            if (!string.IsNullOrEmpty(archiveNote)) context.Messages.Add(archiveNote);

            problems = step.Execute(effective, context);
            if (problems.Count > 0) return problems;

            WriteManifest(effective, context, step.Name);
            return new List<string>();
        }
        finally
        {
            snapshot.Restore();
        }
    }

    // ===== 产物归档（§7 第 7 条） =====

    /// <summary>保留的历史产物归档份数（可用 -keepArchives &lt;n&gt; 覆盖，0 = 不归档）</summary>
    private const int DefaultKeepArchives = 5;

    /// <summary>归档目录名格式：&lt;version&gt;-&lt;yyyyMMdd&gt;-&lt;HHmmss&gt;[-&lt;冲突序号&gt;]</summary>
    private static readonly System.Text.RegularExpressions.Regex ArchiveStampPattern =
        new System.Text.RegularExpressions.Regex(@"(\d{8})-(\d{6})(?:-\d+)?$",
            System.Text.RegularExpressions.RegexOptions.Compiled);

    /// <summary>
    /// 构建前把上一版产物目录整体挪到 &lt;outputDir&gt;-archive/&lt;version&gt;-&lt;timestamp&gt;/，
    /// 保证出问题时能取回上一个可用包（产物目录本身每次构建都会被覆盖）。
    /// 归档失败只告警，不阻断构建。
    /// </summary>
    private static string ArchivePreviousArtifacts(BuildContext context)
    {
        int keep = DefaultKeepArchives;
        string keepArg = GetArgValue("-keepArchives");
        if (!string.IsNullOrEmpty(keepArg))
        {
            int parsed;
            if (int.TryParse(keepArg, out parsed) && parsed >= 0) keep = parsed;
        }
        if (keep == 0) return "[归档] -keepArchives 0，跳过产物归档";

        // 安全守卫：outputDir 为空时 Path.GetFullPath("") 会回落当前工作目录（工程根），
        // 直接归档会把整个工程搬走。必须在 GetFullPath 之前拒绝，并显式挡住工程关键目录。
        if (string.IsNullOrEmpty(context.OutputDir))
            return "[归档] 跳过：outputDir 为空（拒绝归档，避免误搬工程目录）";

        string outputDir = Path.GetFullPath(context.OutputDir);
        string guard = GuardArchivableDir(outputDir);
        if (guard != null) return guard;

        if (!Directory.Exists(outputDir)) return null;
        // 空目录无需归档
        if (Directory.GetFileSystemEntries(outputDir).Length == 0) return null;

        string archiveRoot = outputDir.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + "-archive";
        string stamp = DateTime.Now.ToString("yyyyMMdd-HHmmss");
        string version = string.IsNullOrEmpty(context.AppVersion) ? "unknown" : context.AppVersion;
        string target = Path.Combine(archiveRoot, version + "-" + stamp);
        // 同一秒内重复归档会撞名，Directory.Move 会直接抛异常
        for (int n = 1; Directory.Exists(target); n++)
            target = Path.Combine(archiveRoot, version + "-" + stamp + "-" + n);

        try
        {
            Directory.CreateDirectory(archiveRoot);
            Directory.Move(outputDir, target);
            // 立即重建空目录：插件导出假定 dst 存在，缺失时部分版本会直接失败
            Directory.CreateDirectory(outputDir);
            string note = "[归档] 上一版产物已归档: " + target;
            PruneArchives(archiveRoot, keep);
            return note;
        }
        catch (Exception e)
        {
            Debug.LogWarning("[PlatformBuildRunner] 产物归档失败（继续构建）: " + e.Message);
            return "[归档] 失败: " + e.Message;
        }
    }

    /// <summary>归档前的目录白名单检查；返回 null = 允许归档，否则返回跳过原因</summary>
    private static string GuardArchivableDir(string outputDir)
    {
        string trimmed = outputDir.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        string root = Directory.GetParent(Application.dataPath).FullName
            .TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);

        if (trimmed == root)
            return "[归档] 跳过：outputDir 指向工程根目录";
        if (trimmed == Path.GetPathRoot(trimmed))
            return "[归档] 跳过：outputDir 指向文件系统根目录";

        string[] protectedDirs = { "Assets", "Packages", "ProjectSettings", "Library", "Temp", "Logs" };
        foreach (string p in protectedDirs)
        {
            if (string.Equals(trimmed, Path.Combine(root, p), StringComparison.OrdinalIgnoreCase))
                return "[归档] 跳过：outputDir 指向工程关键目录 " + p;
        }
        return null;
    }

    /// <summary>
    /// 只保留最近 keep 份归档，其余删除。
    /// 必须按归档时间排序：目录名是 &lt;version&gt;-&lt;yyyyMMdd&gt;-&lt;HHmmss&gt;，
    /// 按字符串 ordinal 排序会退化成按版本号排（"0.10.0" &lt; "0.2.0"），
    /// 结果是删掉较新的归档、保留旧的 —— 与「保留最近 N 份」的意图相反。
    /// </summary>
    private static void PruneArchives(string archiveRoot, int keep)
    {
        try
        {
            string[] dirs = Directory.GetDirectories(archiveRoot);
            if (dirs.Length <= keep) return;

            List<KeyValuePair<DateTime, string>> ordered = new List<KeyValuePair<DateTime, string>>();
            foreach (string d in dirs)
            {
                DateTime t;
                // 非本脚本创建的目录（解析不出时间戳）回退目录自身时间，避免误当最旧删掉
                if (!TryParseArchiveStamp(Path.GetFileName(d), out t))
                    t = Directory.GetLastWriteTimeUtc(d);
                ordered.Add(new KeyValuePair<DateTime, string>(t, d));
            }
            // 升序：最旧在前，保留尾部 keep 份
            ordered.Sort((a, b) =>
            {
                int c = a.Key.CompareTo(b.Key);
                return c != 0 ? c : string.CompareOrdinal(a.Value, b.Value);
            });

            int toDelete = ordered.Count - keep;
            for (int i = 0; i < toDelete; i++)
            {
                Directory.Delete(ordered[i].Value, true);
                Debug.Log("[PlatformBuildRunner] 已清理旧归档: " + ordered[i].Value);
            }
        }
        catch (Exception e)
        {
            Debug.LogWarning("[PlatformBuildRunner] 清理旧归档失败: " + e.Message);
        }
    }

    /// <summary>从归档目录名尾部解析时间戳；解析不出返回 false</summary>
    private static bool TryParseArchiveStamp(string dirName, out DateTime stamp)
    {
        stamp = DateTime.MinValue;
        if (string.IsNullOrEmpty(dirName)) return false;
        System.Text.RegularExpressions.Match m = ArchiveStampPattern.Match(dirName);
        if (!m.Success) return false;
        return DateTime.TryParseExact(m.Groups[1].Value + "-" + m.Groups[2].Value,
            "yyyyMMdd-HHmmss",
            System.Globalization.CultureInfo.InvariantCulture,
            System.Globalization.DateTimeStyles.None, out stamp);
    }

    // ===== 仅归档（不构建）=====

    /// <summary>
    /// 只执行产物归档，不构建：用于验证归档链路 / 手工归档上一版产物。
    /// 不校验 ready、不切 Package 集合、不应用宏、不需要 IBuildStep。
    /// </summary>
    [MenuItem("Build/Platform/4. 仅归档上一版产物（不构建）")]
    public static void MenuArchiveOnly()
    {
        BuildTargetConfig config = BuildTargetCatalog.LoadOrDefault().Find(BuildTargetCatalog.DefaultKey);
        BuildContext context = BuildContext.Create(config, null, null, null);
        string note = ArchivePreviousArtifacts(context);
        Debug.Log("[PlatformBuildRunner] " + (note ?? "[归档] 无上一版产物可归档"));
    }

    /// <summary>批处理入口：-executeMethod PlatformBuildRunner.ArchiveOnlyFromCommandLine -buildTargetKey &lt;key&gt;</summary>
    public static void ArchiveOnlyFromCommandLine()
    {
        int code = 0;
        try
        {
            string keyArg = GetArgValue("-buildTargetKey");
            if (string.IsNullOrEmpty(keyArg))
            {
                Debug.LogError("[PlatformBuildRunner] 缺少 -buildTargetKey");
                code = 1;
            }
            else
            {
                BuildTargetKey key = ParseKey(keyArg);
                BuildTargetConfig config = key == BuildTargetKey.None
                    ? null
                    : LoadCatalog(GetArgValue("-configPath")).Find(key);
                if (config == null)
                {
                    Debug.LogError("[PlatformBuildRunner] 未知或未配置的 -buildTargetKey: " + keyArg);
                    code = 1;
                }
                else
                {
                    config = config.Clone();
                    string appIdOverride = GetArgValue("-appId");
                    string versionOverride = GetArgValue("-buildVersion");
                    string outputOverride = GetArgValue("-outputDir");
                    if (!string.IsNullOrEmpty(appIdOverride)) config.appId = appIdOverride;
                    if (!string.IsNullOrEmpty(versionOverride)) config.appVersion = versionOverride;
                    if (!string.IsNullOrEmpty(outputOverride)) config.outputDir = outputOverride;

                    BuildContext context = BuildContext.Create(config, appIdOverride, versionOverride, outputOverride);
                    string note = ArchivePreviousArtifacts(context);
                    bool failed = note != null && note.StartsWith("[归档] 失败", StringComparison.Ordinal);
                    Debug.Log("[PlatformBuildRunner] " + (note ?? "[归档] 无上一版产物可归档（目录不存在或为空）"));
                    if (failed) code = 1;
                }
            }
        }
        catch (Exception e)
        {
            Debug.LogError("[PlatformBuildRunner] 异常: " + e);
            code = 1;
        }
        finally
        {
            if (Application.isBatchMode) EditorApplication.Exit(code);
        }
    }

    // ===== 校验 =====

    private static List<string> ValidateConfig(BuildTargetConfig config, bool requireReady)
    {
        List<string> problems = new List<string>();
        if (config == null) { problems.Add("配置为空"); return problems; }
        problems.AddRange(config.Validate());

        if (requireReady && !config.ready)
        {
            problems.Add("档位 " + config.targetKey + " 尚未就绪，禁止构建" +
                         (string.IsNullOrEmpty(config.blockers) ? "" : "：" + config.blockers));
        }

        string checkSet = config.packageSet == "taptap_app" ? "base" : config.packageSet;
        List<string> setProblems = PackageSetValidator.ValidateFor(checkSet);
        if (setProblems.Count > 0)
        {
            problems.Add("Package 集合不匹配（当前 " + PackageSetValidator.DetectCurrent() + "，需要 " +
                         config.packageSet + "）: " + string.Join("; ", setProblems.ToArray()));
        }

        if (config.targetKey == BuildTargetKey.TapTapMiniGame && FindType("TapTapMiniGame.TapTapUtil") == null)
        {
            problems.Add("找不到 TapTapMiniGame.TapTapUtil（com.taptap.minigame 未安装或未完成导入）");
        }

        // 单一事实源守卫：旧 TapTapBuildInfo.asset 若存在，其 appId 必须与配置源一致，否则拒绝构建
        // 注意：不能先用 File.Exists 判相对路径（依赖进程 CWD），直接用 AssetDatabase 加载
        if (config.targetKey == BuildTargetKey.TapTapMiniGame)
        {
            TapTapBuildInfo legacy = AssetDatabase.LoadAssetAtPath<TapTapBuildInfo>(TapTapBuildInfo.DefaultAssetPath);
            if (legacy != null && !string.IsNullOrEmpty(legacy.appId) && legacy.appId != config.appId)
            {
                problems.Add("旧配置源 " + TapTapBuildInfo.DefaultAssetPath + " 的 appId=" + legacy.appId +
                             " 与单一配置源 appId=" + config.appId + " 不一致（请统一，勿保留双源）");
            }
        }

        // 单一事实源守卫：旧 MiniGame4399BuildInfo.asset 若存在，其关键字段必须与配置源一致，否则拒绝构建。
        // 与 TapTap 同理——不允许双源并存，否则改配置源不生效时无从发现。
        if (config.targetKey == BuildTargetKey.MiniGame4399)
        {
            MiniGame4399BuildInfo legacy = AssetDatabase.LoadAssetAtPath<MiniGame4399BuildInfo>(
                MiniGame4399BuildInfo.DefaultAssetPath);
            if (legacy != null)
            {
                if (!string.IsNullOrEmpty(legacy.gameAppId) && legacy.gameAppId != config.m4399GameAppId)
                {
                    problems.Add("旧配置源 " + MiniGame4399BuildInfo.DefaultAssetPath + " 的 gameAppId=" + legacy.gameAppId +
                                 " 与单一配置源 m4399GameAppId=" + config.m4399GameAppId + " 不一致（请统一，勿保留双源）");
                }
                if (!string.IsNullOrEmpty(legacy.appId) && legacy.appId != config.m4399AppId)
                {
                    problems.Add("旧配置源 " + MiniGame4399BuildInfo.DefaultAssetPath + " 的 appId=" + legacy.appId +
                                 " 与单一配置源 m4399AppId=" + config.m4399AppId + " 不一致（请统一，勿保留双源）");
                }
            }
        }

        // taptap_app 渠道 AppID 尚未核实，禁止沿用小游戏 AppID（两者是不同实体）
        if (config.targetKey == BuildTargetKey.TapTapApp)
        {
            BuildTargetConfig mini = BuildTargetCatalog.LoadOrDefault().Find(BuildTargetKey.TapTapMiniGame);
            if (mini != null && !string.IsNullOrEmpty(config.appId) && config.appId == mini.appId)
            {
                problems.Add("taptap_app.appId 与小游戏 AppID 相同（" + config.appId +
                             "）；TapTap 平台游戏是独立商店实体，请用 taptap-cli identity list-games 核实后填写");
            }
        }
        return problems;
    }

    private static IBuildStep ResolveStep(BuildTargetKey key)
    {
        switch (key)
        {
            case BuildTargetKey.TapTapMiniGame: return new TapTapMiniGameStep();
            case BuildTargetKey.MiniGame4399: return new MiniGame4399Step();
            default: return null;
        }
    }

    // ===== PlayerSettings 快照与应用 =====

    /// <summary>磁盘文件快照：覆盖插件直接写盘、不受 PlayerSettings API 管辖的配置资产</summary>
    private sealed class FileSnapshot
    {
        public string Path;
        public string Text;
        public bool Existed;

        /// <summary>把工程内相对路径（Assets/...）转成绝对路径；File.* 依赖进程 CWD，不能直接用相对路径</summary>
        public static string ToAbsolute(string assetPath)
        {
            if (string.IsNullOrEmpty(assetPath)) return assetPath;
            // 注意：不能用 Path.IsPathRooted —— 同名实例字段 Path 会遮蔽 System.IO.Path
            if (System.IO.Path.IsPathRooted(assetPath)) return System.IO.Path.GetFullPath(assetPath);
            string projectRoot = Directory.GetParent(Application.dataPath).FullName;
            return System.IO.Path.GetFullPath(System.IO.Path.Combine(projectRoot, assetPath));
        }

        public static FileSnapshot Capture(string assetPath)
        {
            FileSnapshot s = new FileSnapshot();
            s.Path = ToAbsolute(assetPath);
            s.Existed = File.Exists(s.Path);
            if (s.Existed)
            {
                try { s.Text = File.ReadAllText(s.Path); }
                catch (Exception e)
                {
                    Debug.LogWarning("[PlatformBuildRunner] 文件快照读取失败 " + s.Path + ": " + e.Message);
                    return null;
                }
            }
            return s;
        }

        public void Restore()
        {
            if (string.IsNullOrEmpty(Path)) return;
            if (Existed)
            {
                string current = File.Exists(Path) ? File.ReadAllText(Path) : null;
                if (current == Text) return;
                File.WriteAllText(Path, Text, new UTF8Encoding(false));
                AssetDatabase.ImportAsset(Path, ImportAssetOptions.ForceUpdate);
                Debug.Log("[PlatformBuildRunner] 文件快照已还原: " + Path);
            }
            else if (File.Exists(Path))
            {
                File.Delete(Path);
                AssetDatabase.Refresh();
                Debug.Log("[PlatformBuildRunner] 已移除构建新生成的配置资产: " + Path);
            }
        }
    }

    private sealed class SettingsSnapshot
    {
        public string WebGLDefines;
        public string AndroidDefines;
        public string IosDefines;
        public string ProductName;
        public string BundleVersion;
        public string AndroidIdentifier;
        public string IosIdentifier;
        public FileSnapshot PluginConfig;

        public static SettingsSnapshot Capture()
        {
            SettingsSnapshot s = new SettingsSnapshot();
            s.WebGLDefines = PlayerSettings.GetScriptingDefineSymbolsForGroup(BuildTargetGroup.WebGL) ?? "";
            s.AndroidDefines = PlayerSettings.GetScriptingDefineSymbolsForGroup(BuildTargetGroup.Android) ?? "";
            s.IosDefines = PlayerSettings.GetScriptingDefineSymbolsForGroup(BuildTargetGroup.iOS) ?? "";
            s.ProductName = PlayerSettings.productName ?? "";
            s.BundleVersion = PlayerSettings.bundleVersion ?? "";
            s.AndroidIdentifier = PlayerSettings.GetApplicationIdentifier(BuildTargetGroup.Android) ?? "";
            s.IosIdentifier = PlayerSettings.GetApplicationIdentifier(BuildTargetGroup.iOS) ?? "";
            s.PluginConfig = FileSnapshot.Capture(TapTapMiniGameBuilder.ConfigAssetPath);
            return s;
        }

        public void Restore()
        {
            RestoreDefines(BuildTargetGroup.WebGL, WebGLDefines);
            RestoreDefines(BuildTargetGroup.Android, AndroidDefines);
            RestoreDefines(BuildTargetGroup.iOS, IosDefines);
            if (!string.IsNullOrEmpty(ProductName) && (PlayerSettings.productName ?? "") != ProductName)
                PlayerSettings.productName = ProductName;
            if (!string.IsNullOrEmpty(BundleVersion) && (PlayerSettings.bundleVersion ?? "") != BundleVersion)
                PlayerSettings.bundleVersion = BundleVersion;
            RestoreIdentifier(BuildTargetGroup.Android, AndroidIdentifier);
            RestoreIdentifier(BuildTargetGroup.iOS, IosIdentifier);
            AssetDatabase.SaveAssets();
            if (PluginConfig != null) PluginConfig.Restore();
            Debug.Log("[PlatformBuildRunner] PlayerSettings / 插件配置快照已还原");
        }

        private static void RestoreDefines(BuildTargetGroup group, string value)
        {
            if ((PlayerSettings.GetScriptingDefineSymbolsForGroup(group) ?? "") == value) return;
            PlayerSettings.SetScriptingDefineSymbolsForGroup(group, value);
        }

        private static void RestoreIdentifier(BuildTargetGroup group, string value)
        {
            if ((PlayerSettings.GetApplicationIdentifier(group) ?? "") == value) return;
            PlayerSettings.SetApplicationIdentifier(group, value);
        }
    }

    private static BuildTargetGroup GetBuildTargetGroup(string buildTargetName)
    {
        string t = (buildTargetName ?? "").Trim();
        if (t == "Android" || t == "Android+iOS") return BuildTargetGroup.Android;
        if (t == "iOS") return BuildTargetGroup.iOS;
        return BuildTargetGroup.WebGL;
    }

    /// <summary>互斥的平台宏：应用某档位时必须先剔除其它档位的宏，否则会出现双平台宏共存</summary>
    private static readonly string[] ExclusivePlatformDefines =
    {
        "TAPTAP_MINIGAME", "WECHAT_MINIGAME", "DOUYIN_MINIGAME", "MINIGAME_4399", "TAPTAP_APP",
    };

    private static List<string> ApplySettings(BuildTargetConfig config)
    {
        List<string> problems = new List<string>();
        BuildTargetGroup group = GetBuildTargetGroup(config.buildTargetName);
        string current = PlayerSettings.GetScriptingDefineSymbolsForGroup(group) ?? "";
        List<string> symbols = new List<string>();
        HashSet<string> configured = new HashSet<string>(StringComparer.Ordinal);
        if (!string.IsNullOrEmpty(config.defineSymbols))
        {
            foreach (string raw in config.defineSymbols.Split(';'))
            {
                string s = raw.Trim();
                if (s.Length > 0) configured.Add(s);
            }
        }
        HashSet<string> exclusive = new HashSet<string>(ExclusivePlatformDefines, StringComparer.Ordinal);
        foreach (string raw in current.Split(';'))
        {
            string s = raw.Trim();
            if (s.Length == 0 || configured.Contains(s)) continue;
            // 其它档位的平台宏必须剔除：ProjectSettings 里已提交 TAPTAP_MINIGAME;MINIGAME，
            // 若只追加不剔除，切到微信/抖音档位会出现双平台宏共存
            if (exclusive.Contains(s))
            {
                Debug.Log("[PlatformBuildRunner] 剔除其它档位宏: " + s);
                continue;
            }
            symbols.Add(s);
        }
        foreach (string s in configured) symbols.Add(s);
        PlayerSettings.SetScriptingDefineSymbolsForGroup(group, string.Join(";", symbols.ToArray()));

        if (!string.IsNullOrEmpty(config.bundleId))
        {
            if (config.buildTargetName == "Android" || config.buildTargetName == "Android+iOS")
                PlayerSettings.SetApplicationIdentifier(BuildTargetGroup.Android, config.bundleId);
            if (config.buildTargetName == "iOS" || config.buildTargetName == "Android+iOS")
                PlayerSettings.SetApplicationIdentifier(BuildTargetGroup.iOS, config.bundleId);
        }
        if (!string.IsNullOrEmpty(config.productName))
            PlayerSettings.productName = config.productName;

        AssetDatabase.SaveAssets();
        Debug.Log("[PlatformBuildRunner] 已应用 " + group + " 宏: " +
                  PlayerSettings.GetScriptingDefineSymbolsForGroup(group));
        return problems;
    }

    // ===== Manifest =====

    private static void WriteManifest(BuildTargetConfig config, BuildContext context, string stepName)
    {
        BuildManifest m = new BuildManifest();
        m.targetKey = config.targetKey.ToString();
        m.displayName = config.displayName;
        m.packageSet = config.packageSet;
        m.appId = context.AppId ?? "";
        m.developerId = config.developerId ?? "";
        m.appVersion = context.AppVersion ?? "";
        m.outputDir = Path.GetFullPath(context.OutputDir);
        m.startedAtUtc = context.StartedAtUtc;
        m.finishedAtUtc = DateTime.UtcNow.ToString("o");
        m.uploadScript = config.uploadScript ?? "";
        m.stepName = stepName;
        m.result = "SUCCESS";

        List<string> artifacts = new List<string>();
        string[] names = { "game.zip", "game_wasm_split.zip" };
        foreach (string name in names)
        {
            string path = Path.Combine(m.outputDir, name);
            if (File.Exists(path))
                artifacts.Add(name + "|" + new FileInfo(path).Length + "|" + Sha256Hex(path));
        }
        m.artifacts = artifacts.ToArray();
        m.messages = context.Messages.ToArray();

        context.ManifestPath = Path.Combine(m.outputDir, ManifestFileName);
        Directory.CreateDirectory(m.outputDir);
        File.WriteAllText(context.ManifestPath, JsonUtility.ToJson(m, true), new UTF8Encoding(false));
        Debug.Log("[PlatformBuildRunner] manifest 已写入 " + context.ManifestPath);
    }

    private static string Sha256Hex(string path)
    {
        using (FileStream fs = File.OpenRead(path))
        using (SHA256 sha = SHA256.Create())
        {
            byte[] hash = sha.ComputeHash(fs);
            StringBuilder sb = new StringBuilder(hash.Length * 2);
            foreach (byte b in hash) sb.Append(b.ToString("x2"));
            return sb.ToString();
        }
    }

    // ===== 工具 =====

    private static BuildTargetCatalog LoadCatalog(string configPath)
    {
        if (string.IsNullOrEmpty(configPath)) return BuildTargetCatalog.LoadOrDefault();
        BuildTargetCatalog asset = AssetDatabase.LoadAssetAtPath<BuildTargetCatalog>(configPath);
        if (asset == null) throw new FileNotFoundException("找不到配置资产: " + configPath);
        return asset;
    }

    private static BuildTargetKey ParseKey(string arg)
    {
        if (string.IsNullOrEmpty(arg)) return BuildTargetKey.None;

        // Enum.TryParse 会把纯数字/未定义数值当成合法值（"6" → TapTapMiniGame，"99" → 99），
        // 必须先拒绝数字并要求 IsDefined，否则传错数字仍会静默打出某个档位的包
        bool allDigits = true;
        foreach (char ch in arg)
        {
            if (ch < '0' || ch > '9') { allDigits = false; break; }
        }
        if (allDigits)
        {
            Debug.LogError("[PlatformBuildRunner] -buildTargetKey 不接受数字: " + arg + "，请用档位名");
            return BuildTargetKey.None;
        }

        BuildTargetKey key;
        if (Enum.TryParse<BuildTargetKey>(arg, true, out key) && Enum.IsDefined(typeof(BuildTargetKey), key))
            return key;

        // 规范化下划线/连字符后按枚举名匹配：wechat_minigame -> WeChatMiniGame
        string normalized = arg.Replace("_", "").Replace("-", "").ToLowerInvariant();
        foreach (string name in Enum.GetNames(typeof(BuildTargetKey)))
        {
            if (name.ToLowerInvariant() == normalized)
            {
                BuildTargetKey parsed = (BuildTargetKey)Enum.Parse(typeof(BuildTargetKey), name);
                if (parsed != BuildTargetKey.None) return parsed;
            }
        }

        switch (normalized)
        {
            case "android": return BuildTargetKey.AndroidOfficial;
            case "ios": return BuildTargetKey.IOSOfficial;
            case "wechat": return BuildTargetKey.WeChatMiniGame;
            case "douyin": return BuildTargetKey.DouyinMiniGame;
            case "4399": return BuildTargetKey.MiniGame4399;
            default: return BuildTargetKey.None;
        }
    }

    private static string GetArgValue(string name)
    {
        string[] args = Environment.GetCommandLineArgs();
        for (int i = 0; i < args.Length - 1; i++)
        {
            if (args[i] == name) return args[i + 1];
        }
        return null;
    }

    private static bool HasArg(string name)
    {
        foreach (string arg in Environment.GetCommandLineArgs())
        {
            if (arg == name) return true;
        }
        return false;
    }

    private static Type FindType(string fullName)
    {
        foreach (System.Reflection.Assembly asm in AppDomain.CurrentDomain.GetAssemblies())
        {
            Type t = asm.GetType(fullName, false);
            if (t != null) return t;
        }
        return null;
    }
}
#endif
