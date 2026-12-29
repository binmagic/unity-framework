/**
 * [INPUT]: 依赖 BuildTargetCatalog / BuildTargetConfig / BuildContext / IBuildStep / PackageSetValidator / TapTapMiniGameStep / MiniGame4399Step / WindowsBuildStep
 * [OUTPUT]: 对外提供 PlatformBuildRunner：菜单 Build/Platform/* 与批处理入口 BuildFromCommandLine(-buildTargetKey ...)
 *          + SwitchActiveTargetFromCommandLine(-buildTargetName ...)（集合↔活动目标配对切换）
 * [POS]: 配置驱动多平台打包的唯一入口：校验配置与集合 → 快照并应用宏/PlayerSettings → 分派 IBuildStep → 产物校验与 manifest → 还原设置
 *        档位数量不写死：新增平台 = 配置资产加一条 + ResolveStep 注册一个 IBuildStep；未知 buildTargetName 直接报错，不回落 WebGL
 *        同时守住「Package 集合 ↔ 活动构建目标」配对：装了小游戏 SDK 的集合只允许 WebGL 目标，否则 SDK 源码编译失败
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

    [MenuItem("Build/Platform/1. 校验全部档位配置")]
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
        EditorUtility.DisplayDialog("档位配置校验（" + catalog.targets.Count + " 档）", text, "确定");
    }

    [MenuItem("Build/Platform/2. 生成/刷新 BuildTargets.asset")]
    public static void MenuCreateCatalog()
    {
        BuildTargetCatalog.SaveDefaultCatalog();
    }

    [MenuItem("Build/Platform/3. 按配置构建 Default 档位（当前 WindowsOfficial）")]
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

    /// <summary>Windows 官方独立客户端的编辑器入口（等价于 -buildTargetKey WindowsOfficial）</summary>
    [MenuItem("Build/Platform/5. 构建 Windows 官方独立客户端（WindowsOfficial）")]
    public static void MenuBuildWindows()
    {
        BuildTargetConfig config = BuildTargetCatalog.LoadOrDefault().Find(BuildTargetKey.WindowsOfficial);
        if (config == null)
        {
            EditorUtility.DisplayDialog("构建失败", "配置里没有 WindowsOfficial 档位（请先生成/刷新 BuildTargets.asset）", "确定");
            return;
        }
        BuildContext context;
        List<string> problems = Build(config, null, null, null, false, out context);
        if (problems.Count > 0)
        {
            Debug.LogError("[PlatformBuildRunner] Windows 构建失败:\n- " + string.Join("\n- ", problems.ToArray()));
            EditorUtility.DisplayDialog("Windows 构建失败", string.Join("\n", problems.ToArray()), "确定");
            return;
        }
        EditorUtility.DisplayDialog("Windows 构建完成",
            config.targetKey + " 构建完成\n" + context.ManifestPath + "\n\n" +
            string.Join("\n", context.Messages.ToArray()), "确定");
    }

    // ===== 活动构建目标 ↔ Package 集合 配对守卫 =====

    /// <summary>
    /// 校验「当前 Package 集合」能否在指定活动构建目标下编译。
    /// 背景：com.taptap.minigame 的 TapTouchInputOverride.cs 守卫是
    ///   #if (UNITY_WEBGL || WEIXINMINIGAME || UNITY_EDITOR) &amp;&amp; !TAP_DEBUG_ENABLE
    /// 而唯一定义 Tap 类型的 Tap.cs 守卫是
    ///   #if (UNITY_WEBGL || UNITY_MINIGAME || WEIXINMINIGAME) &amp;&amp; !(UNITY_EDITOR &amp;&amp; TAP_DEBUG_ENABLE)
    /// 两者不一致：只要编辑器活动目标不是 WebGL，前者照样编译、后者被剔除，
    /// 必然报 CS0103: The name 'Tap' does not exist in the current context。
    ///
    /// 根治方式（方案 A）：把包以 embedded 形式落到 Packages/，并给包内所有 asmdef / 托管 dll 加
    /// defineConstraints=TAPTAP_MINIGAME。符号不满足时整包不编译也不被引用，于是这条配对限制自动消失。
    /// 本方法只对「还没按宏隔离」的平台 SDK 生效——已隔离的包常驻工程但由符号开关，不受活动目标影响。
    /// </summary>
    public static List<string> ValidateTargetForCurrentSet(BuildTarget target)
    {
        List<string> problems = new List<string>();
        if (target == BuildTarget.WebGL) return problems;
        if (!PackageSetValidator.HasUnisolatedPlatformSdk()) return problems;

        string set = PackageSetValidator.DetectCurrent();
        problems.Add("当前 Package 集合为 " + set + "（含未按宏隔离的小游戏平台 SDK），活动构建目标只能是 WebGL；" +
                     "切到 " + target + " 会让 SDK 源码编译失败" +
                     "（TapTouchInputOverride.cs 报 CS0103: The name 'Tap' does not exist in the current context）。" +
                     "两条出路：① 切到 base 集合（Tools/switch_platform.sh &lt;targetKey&gt;）；" +
                     "② 先把平台包按宏隔离（Tools/vendor_platform_package.sh taptap），之后活动目标可自由切换。");
        return problems;
    }

    [MenuItem("Build/Platform/6. 切换活动构建目标 → WebGL（小游戏集合必须）")]
    public static void MenuSwitchTargetWebGL()
    {
        MenuSwitchTarget(BuildTarget.WebGL, BuildTargetGroup.WebGL);
    }

    [MenuItem("Build/Platform/7. 切换活动构建目标 → Windows（需 base 集合）")]
    public static void MenuSwitchTargetWindows()
    {
        MenuSwitchTarget(BuildTarget.StandaloneWindows64, BuildTargetGroup.Standalone);
    }

    private static void MenuSwitchTarget(BuildTarget target, BuildTargetGroup group)
    {
        List<string> problems = ValidateTargetForCurrentSet(target);
        if (problems.Count > 0)
        {
            Debug.LogError("[PlatformBuildRunner] 拒绝切换活动目标:\n- " + string.Join("\n- ", problems.ToArray()));
            EditorUtility.DisplayDialog("拒绝切换活动构建目标", string.Join("\n", problems.ToArray()), "确定");
            return;
        }

        if (EditorUserBuildSettings.activeBuildTarget == target)
        {
            EditorUtility.DisplayDialog("活动构建目标", "当前已经是 " + target + "，无需切换。", "确定");
            return;
        }

        if (!EditorUserBuildSettings.SwitchActiveBuildTarget(group, target))
        {
            string msg = "切换活动构建目标到 " + target + " 失败（请确认已安装对应 Build Support 模块，且工程未被其他 Unity 实例锁定）";
            Debug.LogError("[PlatformBuildRunner] " + msg);
            EditorUtility.DisplayDialog("切换失败", msg, "确定");
            return;
        }

        Debug.Log("[PlatformBuildRunner] 活动构建目标已切换 -> " + target + "（当前集合 " +
                  PackageSetValidator.DetectCurrent() + "）");
        EditorUtility.DisplayDialog("已切换活动构建目标",
            "活动构建目标 -> " + target + "\n当前 Package 集合: " + PackageSetValidator.DetectCurrent() +
            "\n\nUnity 会重新编译脚本，请等待编译完成。", "确定");
    }

    /// <summary>
    /// 批处理入口：-executeMethod PlatformBuildRunner.SwitchActiveTargetFromCommandLine -buildTargetName &lt;WebGL|StandaloneWindows64|...&gt;
    /// 供 Tools/switch_platform.sh 在切完 Package 集合后把活动目标配对切过去（Unity 关闭时也能用）。
    /// </summary>
    public static void SwitchActiveTargetFromCommandLine()
    {
        int code = 0;
        try
        {
            string name = GetArgValue("-buildTargetName");
            if (string.IsNullOrEmpty(name))
            {
                Debug.LogError("[PlatformBuildRunner] 缺少 -buildTargetName");
                code = 1;
                return;
            }

            BuildTarget target;
            if (!TryGetBuildTarget(name, out target))
            {
                Debug.LogError("[PlatformBuildRunner] 未知 -buildTargetName: " + name);
                code = 1;
                return;
            }

            BuildTargetGroup group;
            if (!TryGetBuildTargetGroup(name, out group))
            {
                Debug.LogError("[PlatformBuildRunner] 未知目标组: " + name);
                code = 1;
                return;
            }

            List<string> problems = ValidateTargetForCurrentSet(target);
            if (problems.Count > 0)
            {
                Debug.LogError("[PlatformBuildRunner] 拒绝切换活动目标:\n- " + string.Join("\n- ", problems.ToArray()));
                code = 1;
                return;
            }

            if (EditorUserBuildSettings.activeBuildTarget == target)
            {
                Debug.Log("[PlatformBuildRunner] 活动构建目标已是 " + target + "，无需切换");
                return;
            }

            if (!EditorUserBuildSettings.SwitchActiveBuildTarget(group, target))
            {
                Debug.LogError("[PlatformBuildRunner] 切换活动构建目标到 " + target + " 失败（缺 Build Support 模块或工程被锁）");
                code = 1;
                return;
            }

            Debug.Log("[PlatformBuildRunner] 活动构建目标已切换 -> " + target + "（集合 " +
                      PackageSetValidator.DetectCurrent() + "）");
        }
        catch (Exception e)
        {
            Debug.LogError("[PlatformBuildRunner] 切换活动目标异常: " + e);
            code = 1;
        }
        finally
        {
            if (Application.isBatchMode) EditorApplication.Exit(code);
        }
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
                Debug.LogError("[PlatformBuildRunner] 缺少 -buildTargetKey，拒绝静默回落到默认档位；请显式指定档位名（" +
                               KnownKeyNames() + "）");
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

    /// <summary>
    /// 按档位名走一遍完整构建（供动态菜单 / 档位面板调用，等价于 -buildTargetKey &lt;key&gt;）。
    /// 与批处理入口共用 Build()，因此宏应用、快照还原、产物校验、manifest 口径完全一致。
    /// </summary>
    public static List<string> BuildByKey(BuildTargetKey key, out BuildContext context)
    {
        BuildTargetConfig config = BuildTargetCatalog.LoadOrDefault().Find(key);
        if (config == null)
        {
            // BuildContext.Create / config.Clone 都不接受 null，必须在这里挡住
            context = new BuildContext();
            return new List<string>
            {
                "配置里没有档位 " + key + "（请先执行 Build/Platform/2. 生成/刷新 BuildTargets.asset）"
            };
        }
        return Build(config, null, null, null, false, out context);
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

        // 构建目标必须显式可识别：历史实现把未知目标静默回落到 WebGL，
        // 会让 StandaloneWindows64 之类的新目标走错分支并打出错误平台的包。
        BuildTargetGroup targetGroup;
        if (!TryGetBuildTargetGroup(config.buildTargetName, out targetGroup))
        {
            problems.Add("未知 buildTargetName: " + config.buildTargetName +
                         "（支持 WebGL / Android / iOS / Android+iOS / StandaloneWindows64 / StandaloneWindows；不静默回落到 WebGL）");
        }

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

        // 平台包隔离硬门禁：档位关联的平台包必须已按宏隔离（embedded + defineConstraints）。
        // SDK 升级后新增的 asmdef/dll 若漏了约束，这里必须报错——否则要等到编译失败才发现。
        List<string> isolationProblems = PlatformPackageIsolation.VerifyForPackageSet(config.packageSet);
        if (isolationProblems.Count > 0)
        {
            problems.Add("平台包未按宏隔离（packageSet=" + config.packageSet + "）: " +
                         string.Join("; ", isolationProblems.ToArray()) +
                         "；请运行 Tools/vendor_platform_package.sh <key> 落地并打补丁");
        }

        if (config.targetKey == BuildTargetKey.TapTapMiniGame && FindType("TapTapMiniGame.TapTapUtil") == null)
        {
            // 隔离生效后，符号不在当前目标组时整包不编译，此时「找不到类型」是预期行为而不是缺包。
            // 只有符号已在该组、却仍找不到类型，才说明包真的没装好。
            BuildTargetGroup tapGroup;
            string tapDefines = TryGetBuildTargetGroup(config.buildTargetName, out tapGroup)
                ? (PlayerSettings.GetScriptingDefineSymbolsForGroup(tapGroup) ?? "")
                : "";
            if (HasDefineSymbol(tapDefines, "TAPTAP_MINIGAME"))
            {
                problems.Add("找不到 TapTapMiniGame.TapTapUtil：" + tapGroup + " 组已定义 TAPTAP_MINIGAME，" +
                             "但包程序集未编译（com.taptap.minigame 未安装 / 未完成导入 / 隔离补丁缺失）");
            }
            else
            {
                // 符号会在 ApplySettings 阶段补写；批处理下改宏后需要 Unity 重新编译才能加载程序集。
                Debug.LogWarning("[PlatformBuildRunner] " + tapGroup + " 组当前未定义 TAPTAP_MINIGAME，" +
                                 "平台包按隔离规则未编译（预期行为）；ApplySettings 会补写该符号。" +
                                 "若后续步骤报「找不到 TapTap 程序集」，请先用 -buildTarget WebGL 打开一次工程让宏生效。");
            }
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
            case BuildTargetKey.WindowsOfficial: return new WindowsBuildStep();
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
        public string StandaloneDefines;
        public string ProductName;
        public string BundleVersion;
        public string AndroidIdentifier;
        public string IosIdentifier;
        public string StandaloneIdentifier;
        public FileSnapshot PluginConfig;

        public static SettingsSnapshot Capture()
        {
            SettingsSnapshot s = new SettingsSnapshot();
            s.WebGLDefines = PlayerSettings.GetScriptingDefineSymbolsForGroup(BuildTargetGroup.WebGL) ?? "";
            s.AndroidDefines = PlayerSettings.GetScriptingDefineSymbolsForGroup(BuildTargetGroup.Android) ?? "";
            s.IosDefines = PlayerSettings.GetScriptingDefineSymbolsForGroup(BuildTargetGroup.iOS) ?? "";
            // Standalone 宏必须一并快照：Windows 档位会写 Standalone 组，
            // 不还原就会污染后续在编辑器/其它目标下的编译与提交（与 WebGL/Android/iOS 同口径）
            s.StandaloneDefines = PlayerSettings.GetScriptingDefineSymbolsForGroup(BuildTargetGroup.Standalone) ?? "";
            s.ProductName = PlayerSettings.productName ?? "";
            s.BundleVersion = PlayerSettings.bundleVersion ?? "";
            s.AndroidIdentifier = PlayerSettings.GetApplicationIdentifier(BuildTargetGroup.Android) ?? "";
            s.IosIdentifier = PlayerSettings.GetApplicationIdentifier(BuildTargetGroup.iOS) ?? "";
            s.StandaloneIdentifier = PlayerSettings.GetApplicationIdentifier(BuildTargetGroup.Standalone) ?? "";
            s.PluginConfig = FileSnapshot.Capture(TapTapMiniGameBuilder.ConfigAssetPath);
            return s;
        }

        public void Restore()
        {
            RestoreDefines(BuildTargetGroup.WebGL, WebGLDefines);
            RestoreDefines(BuildTargetGroup.Android, AndroidDefines);
            RestoreDefines(BuildTargetGroup.iOS, IosDefines);
            RestoreDefines(BuildTargetGroup.Standalone, StandaloneDefines);
            if (!string.IsNullOrEmpty(ProductName) && (PlayerSettings.productName ?? "") != ProductName)
                PlayerSettings.productName = ProductName;
            if (!string.IsNullOrEmpty(BundleVersion) && (PlayerSettings.bundleVersion ?? "") != BundleVersion)
                PlayerSettings.bundleVersion = BundleVersion;
            RestoreIdentifier(BuildTargetGroup.Android, AndroidIdentifier);
            RestoreIdentifier(BuildTargetGroup.iOS, IosIdentifier);
            RestoreIdentifier(BuildTargetGroup.Standalone, StandaloneIdentifier);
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

    /// <summary>
    /// 构建目标名 → BuildTargetGroup 的显式映射。
    /// 未知目标返回 false（调用方必须报错），不再静默回落到 WebGL：
    /// 旧实现默认返回 WebGL，会让 StandaloneWindows64 走到 WebGL 分支并打出错误平台的包。
    /// </summary>
    /// <summary>构建目标名 → BuildTarget 的显式映射（与 TryGetBuildTargetGroup 成对使用；未知目标返回 false）</summary>
    internal static bool TryGetBuildTarget(string buildTargetName, out BuildTarget target)
    {
        string t = (buildTargetName ?? "").Trim();
        target = BuildTarget.WebGL;
        if (t == "WebGL") { target = BuildTarget.WebGL; return true; }
        if (t == "Android" || t == "Android+iOS") { target = BuildTarget.Android; return true; }
        if (t == "iOS") { target = BuildTarget.iOS; return true; }
        if (t == "StandaloneWindows64") { target = BuildTarget.StandaloneWindows64; return true; }
        if (t == "StandaloneWindows" || t == "StandaloneWindows32") { target = BuildTarget.StandaloneWindows; return true; }
        return false;
    }

    internal static bool TryGetBuildTargetGroup(string buildTargetName, out BuildTargetGroup group)
    {
        string t = (buildTargetName ?? "").Trim();
        group = BuildTargetGroup.Unknown;
        if (t == "Android" || t == "Android+iOS") { group = BuildTargetGroup.Android; return true; }
        if (t == "iOS") { group = BuildTargetGroup.iOS; return true; }
        if (t == "WebGL") { group = BuildTargetGroup.WebGL; return true; }
        if (t == "StandaloneWindows64" || t == "StandaloneWindows" || t == "StandaloneWindows32")
        {
            group = BuildTargetGroup.Standalone;
            return true;
        }
        return false;
    }

    /// <summary>互斥的平台宏：应用某档位时必须先剔除其它档位的宏，否则会出现双平台宏共存</summary>
    private static readonly string[] ExclusivePlatformDefines =
    {
        "TAPTAP_MINIGAME", "WECHAT_MINIGAME", "DOUYIN_MINIGAME", "MINIGAME_4399", "TAPTAP_APP",
    };

    /// <summary>
    /// 互斥宏集合 = 硬编码清单 + 注册表里所有平台包的隔离符号。
    /// 注册表是平台包隔离的唯一事实源：新增平台包时不必再改这里的硬编码清单，符号也会被自动剔除。
    /// </summary>
    private static HashSet<string> BuildExclusiveDefines()
    {
        HashSet<string> exclusive = new HashSet<string>(ExclusivePlatformDefines, StringComparer.Ordinal);
        foreach (PlatformPackageIsolation.PackageEntry e in PlatformPackageIsolation.LoadRegistry())
        {
            if (!string.IsNullOrEmpty(e.symbol)) exclusive.Add(e.symbol);
        }
        return exclusive;
    }

    /// <summary>
    /// 把档位配置写进 PlayerSettings（宏 / bundleId / productName）。
    /// internal 供 PlatformSwitcher 在「切换平台」时复用——切换要的是持久生效，
    /// 构建要的是临时生效 + 快照还原，两者必须用同一份实现，否则会出现「切换后的状态」与「构建时的状态」不一致。
    /// </summary>
    internal static List<string> ApplySettings(BuildTargetConfig config)
    {
        List<string> problems = new List<string>();
        BuildTargetGroup group;
        if (!TryGetBuildTargetGroup(config.buildTargetName, out group))
        {
            problems.Add("未知 buildTargetName: " + config.buildTargetName + "（不静默回落到 WebGL）");
            return problems;
        }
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

        // 档位关联的平台包，其隔离符号必须写进本档位的目标组——
        // 否则包虽然已 embedded 且带 defineConstraints，但符号缺失会让整包不编译，构建直接找不到 SDK。
        PlatformPackageIsolation.PackageEntry platformPackage =
            PlatformPackageIsolation.FindByPackageSet(config.packageSet);
        if (platformPackage != null && !string.IsNullOrEmpty(platformPackage.symbol))
        {
            BuildTargetGroup packageGroup;
            if (TryGetBuildTargetGroup(platformPackage.buildTargetName, out packageGroup) && packageGroup == group)
            {
                if (!configured.Contains(platformPackage.symbol))
                {
                    Debug.Log("[PlatformBuildRunner] 按注册表补写平台包符号: " + platformPackage.symbol);
                    configured.Add(platformPackage.symbol);
                }
            }
            else if (configured.Contains(platformPackage.symbol))
            {
                problems.Add("档位 " + config.targetKey + " 的目标组是 " + group + "，但平台包 " +
                             platformPackage.upmName + " 只应编译在 " + platformPackage.buildTargetName +
                             "；请从 defineSymbols 里去掉 " + platformPackage.symbol);
                return problems;
            }
        }

        HashSet<string> exclusive = BuildExclusiveDefines();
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
            if (group == BuildTargetGroup.Standalone)
                PlayerSettings.SetApplicationIdentifier(BuildTargetGroup.Standalone, config.bundleId);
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
        m.buildTargetName = config.buildTargetName ?? "";
        m.clientForm = config.clientForm.ToString();

        m.artifacts = CollectArtifacts(config, m.outputDir);
        m.messages = context.Messages.ToArray();

        context.ManifestPath = Path.Combine(m.outputDir, ManifestFileName);
        Directory.CreateDirectory(m.outputDir);
        File.WriteAllText(context.ManifestPath, JsonUtility.ToJson(m, true), new UTF8Encoding(false));
        Debug.Log("[PlatformBuildRunner] manifest 已写入 " + context.ManifestPath);
    }

    /// <summary>
    /// 按目标类型扫描产物，条目格式统一为「相对名|字节数|sha256」。
    /// 目录条目（Windows 的 *_Data）只记聚合字节数，sha256 记 "-"。
    /// </summary>
    private static string[] CollectArtifacts(BuildTargetConfig config, string outputDir)
    {
        List<string> artifacts = new List<string>();
        if (!Directory.Exists(outputDir)) return artifacts.ToArray();

        if (config.clientForm == ClientForm.Executable)
        {
            // Windows 原生产物：主 .exe + UnityPlayer.dll + <name>_Data 目录（+ 外部步骤可能补打的 zip）
            foreach (string exe in Directory.GetFiles(outputDir, "*.exe", SearchOption.TopDirectoryOnly))
                artifacts.Add(ArtifactEntry(Path.GetFileName(exe), exe));

            string unityPlayer = Path.Combine(outputDir, "UnityPlayer.dll");
            if (File.Exists(unityPlayer)) artifacts.Add(ArtifactEntry("UnityPlayer.dll", unityPlayer));

            foreach (string dir in Directory.GetDirectories(outputDir))
            {
                string name = Path.GetFileName(dir);
                if (!name.EndsWith("_Data", StringComparison.OrdinalIgnoreCase)) continue;
                artifacts.Add(name + "/|" + DirectorySize(dir) + "|-");
            }

            foreach (string zip in Directory.GetFiles(outputDir, "*.zip", SearchOption.TopDirectoryOnly))
                artifacts.Add(ArtifactEntry(Path.GetFileName(zip), zip));

            return artifacts.ToArray();
        }

        // WebGL / 小游戏：保持既有口径（上传脚本按名字对账这两个 zip）
        string[] names = { "game.zip", "game_wasm_split.zip" };
        foreach (string name in names)
        {
            string path = Path.Combine(outputDir, name);
            if (File.Exists(path)) artifacts.Add(ArtifactEntry(name, path));
        }
        return artifacts.ToArray();
    }

    private static string ArtifactEntry(string name, string path)
    {
        return name + "|" + new FileInfo(path).Length + "|" + Sha256Hex(path);
    }

    /// <summary>目录聚合字节数（递归；单个子项读不到只跳过，不影响整体记录）</summary>
    private static long DirectorySize(string dir)
    {
        long total = 0;
        try
        {
            foreach (string f in Directory.GetFiles(dir, "*", SearchOption.AllDirectories))
            {
                try { total += new FileInfo(f).Length; }
                catch (Exception) { /* 单个文件读不到就跳过 */ }
            }
        }
        catch (Exception e)
        {
            Debug.LogWarning("[PlatformBuildRunner] 统计目录大小失败 " + dir + ": " + e.Message);
        }
        return total;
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

    private static string KnownKeyNames()
    {
        List<string> names = new List<string>();
        foreach (string n in Enum.GetNames(typeof(BuildTargetKey)))
        {
            if (n != "None") names.Add(n);
        }
        return string.Join(" / ", names.ToArray());
    }

    /// <summary>
    /// 档位名解析（含下划线/连字符归一与 windows/win/win64/pc 等简写）。
    /// internal 供 PlatformSwitcher 复用，避免「切换」与「构建」对档位名的解析口径漂移。
    /// </summary>
    internal static BuildTargetKey ParseKey(string arg)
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
            // Windows 官方独立客户端的简写；PC 渠道版（TapTap PC 等）请另建档位，不要复用本档位
            case "windows":
            case "win":
            case "win64":
            case "pc": return BuildTargetKey.WindowsOfficial;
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

    /// <summary>分号分隔的宏串里是否含指定符号（精确匹配，避免前缀误命中）</summary>
    private static bool HasDefineSymbol(string defines, string symbol)
    {
        foreach (string raw in (defines ?? "").Split(';'))
        {
            if (string.Equals(raw.Trim(), symbol, StringComparison.Ordinal)) return true;
        }
        return false;
    }
}
#endif
