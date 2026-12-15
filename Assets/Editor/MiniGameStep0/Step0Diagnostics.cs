/**
 * [INPUT]: 依赖 UnityEditor 的 PackageInfo/EditorBuildSettings/BuildPipeline/PlayerSettings，依赖 UnityEditor.Build.Reporting 读取构建结果，依赖 System.IO 扫描 Assets 下的 C#/Lua 源码与插件
 * [OUTPUT]: 对外提供 Step0Diagnostics 菜单与批处理入口（RunAll/GenerateReport/PrepareLauncherScene/BuildWebGLBaseline），生成 Docs/minigame_step0_report.md 与 Docs/minigame_step0_build.md
 * [POS]: Assets/Editor/MiniGameStep0 的 Step 0 基线诊断工具，只读扫描工程并产出报告；不修改运行时代码，唯一写入是构建场景列表与 Docs 报告
 * [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
 */
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using UnityEditor;
using UnityEditor.Build.Reporting;
using UnityEngine;

namespace MiniGame.Step0
{
    /// <summary>
    /// Step 0 基线诊断：记录 Unity 版本、包集合、WebGL 配置、构建场景与已知 WebGL 阻塞点。
    /// 平台插件（微信/抖音/TapTap）的实际安装与真机导出仍需人工完成，本工具只负责“把现状说清楚”。
    /// </summary>
    public static class Step0Diagnostics
    {
        private const string LauncherScenePath = "Assets/launcher.unity";
        private const string DocsDirectory = "Docs";
        private const string ReportPath = "Docs/minigame_step0_report.md";
        private const string BuildReportPath = "Docs/minigame_step0_build.md";
        private const string BuildOutputDirectory = "Temp/MiniGameStep0/webgl";

        private static readonly string[] PlatformPackagePrefixes =
        {
            "com.qq.weixin.minigame",
            "com.qq.minihost",
            "minihost",
            "taptap",
            "com.taptap",
            "ttsdk",
            "com.bytedance",
            "bgdt",
        };

        private static readonly ScanPattern[] WebGlBlockers =
        {
            new ScanPattern("new Thread", "后台线程；WebGL 不支持 System.Threading"),
            new ScanPattern("System.Threading", "托管线程命名空间；WebGL 不可用"),
            new ScanPattern("ThreadPool", "线程池；WebGL 不可用"),
            new ScanPattern("System.IO.File", "同步文件 IO；WebGL 不可依赖"),
            new ScanPattern("File.Exists", "同步文件 IO；WebGL 不可依赖"),
            new ScanPattern("File.ReadAll", "同步文件 IO；WebGL 不可依赖"),
            new ScanPattern("File.WriteAll", "同步文件 IO；WebGL 不可依赖"),
            new ScanPattern("File.Copy", "同步文件 IO；WebGL 不可依赖"),
            new ScanPattern("File.Delete", "同步文件 IO；WebGL 不可依赖"),
            new ScanPattern("System.IO.Directory", "同步目录 IO；WebGL 不可依赖"),
            new ScanPattern("Directory.Exists", "同步目录 IO；WebGL 不可依赖"),
            new ScanPattern("Directory.CreateDirectory", "同步目录 IO；WebGL 不可依赖"),
            new ScanPattern("Directory.Delete", "同步目录 IO；WebGL 不可依赖"),
            new ScanPattern("System.Net", "原生网络栈；WebGL 不可用"),
            new ScanPattern("AVProVideo", "原生视频插件；WebGL 不可用"),
            new ScanPattern("SQLite", "原生 SQLite；WebGL 不可用"),
            new ScanPattern("NiceVibrations", "原生振动插件；WebGL 不可用"),
            new ScanPattern("EmulatorDetect", "模拟器检测；WebGL 不可用"),
        };

        [MenuItem("MiniGame/Step 0/Generate Environment Report", false, 10)]
        public static void GenerateReportMenu()
        {
            GenerateReport();
            EditorUtility.RevealInFinder(ReportPath);
        }

        [MenuItem("MiniGame/Step 0/Prepare Launcher Build Scene", false, 11)]
        public static void PrepareLauncherSceneMenu()
        {
            PrepareLauncherScene();
            GenerateReport();
        }

        [MenuItem("MiniGame/Step 0/Build WebGL Baseline", false, 12)]
        public static void BuildWebGLBaselineMenu()
        {
            BuildWebGLBaseline();
            GenerateReport();
        }

        [MenuItem("MiniGame/Step 0/Run All", false, 13)]
        public static void RunAll()
        {
            Debug.Log("[MiniGame.Step0] RunAll begin");
            PrepareLauncherScene();
            GenerateReport();
            BuildWebGLBaseline();
            GenerateReport();
            Debug.Log("[MiniGame.Step0] RunAll end");
        }

        /// <summary>
        /// 生成环境报告。只读扫描 Assets，不修改工程。
        /// </summary>
        public static void GenerateReport()
        {
            EnsureDirectory(DocsDirectory);

            var packages = UnityEditor.PackageManager.PackageInfo.GetAllRegisteredPackages();
            var packageNames = packages.Select(package => package.name).ToList();
            var buildScenes = EditorBuildSettings.scenes;
            var defineSymbols = PlayerSettings.GetScriptingDefineSymbolsForGroup(BuildTargetGroup.WebGL);
            var webGlTemplate = ReadProjectSetting("webGLTemplate");
            var webGlMemory = ReadProjectSetting("webGLMemorySize");
            var webGlCompression = ReadProjectSetting("webGLCompressionFormat");

            var report = new StringBuilder(16 * 1024);
            report.AppendLine("# Minigame Step 0 环境诊断报告");
            report.AppendLine();
            report.AppendLine($"> 生成时间：{DateTime.Now:yyyy-MM-dd HH:mm:ss}");
            report.AppendLine($"> 工程：`{Directory.GetCurrentDirectory()}`");
            report.AppendLine();
            report.AppendLine("## 1. 结论摘要");
            report.AppendLine();
            report.AppendLine("| 项目 | 结果 |");
            report.AppendLine("|---|---|");
            report.AppendLine($"| Unity 版本 | {Application.unityVersion} |");
            report.AppendLine($"| 当前构建目标 | {EditorUserBuildSettings.activeBuildTarget} |");
            report.AppendLine($"| WebGL 模板 | `{webGlTemplate}` |");
            report.AppendLine($"| WebGL 内存 | `{webGlMemory}` MB |");
            report.AppendLine($"| WebGL 压缩格式 | `{webGlCompression}` |");
            report.AppendLine($"| WebGL define | `{defineSymbols}` |");
            report.AppendLine($"| 构建场景数 | {buildScenes.Length} |");
            report.AppendLine($"| 微信 SDK | {PackageStatus(packageNames, "com.qq.weixin.minigame")} |");
            report.AppendLine($"| 抖音 TTSDK/BGDT | {PackageStatusAny(packageNames, "ttsdk", "bgdt", "com.bytedance")} |");
            report.AppendLine($"| TapTap 插件 | {PackageStatusAny(packageNames, "taptap", "com.taptap")} |");
            report.AppendLine();

            report.AppendLine("## 2. 平台 SDK 与包集合");
            report.AppendLine();
            report.AppendLine("| 包名 | 版本 | 来源 |");
            report.AppendLine("|---|---|---|");
            foreach (var package in packages
                         .Where(package => PlatformPackagePrefixes.Any(prefix =>
                             package.name.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)))
                         .OrderBy(package => package.name))
            {
                report.AppendLine($"| `{package.name}` | `{package.version}` | `{package.source}` |");
            }

            if (!packages.Any(package => PlatformPackagePrefixes.Any(prefix =>
                    package.name.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))))
            {
                report.AppendLine("| （无平台 SDK） | - | - |");
            }
            report.AppendLine();

            report.AppendLine("## 3. 包集合冲突检查");
            report.AppendLine();
            var hasWeChat = packageNames.Any(name =>
                name.Equals("com.qq.weixin.minigame", StringComparison.OrdinalIgnoreCase));
            var hasMiniHost = packageNames.Any(name =>
                name.StartsWith("com.qq.minihost", StringComparison.OrdinalIgnoreCase) ||
                name.StartsWith("minihost", StringComparison.OrdinalIgnoreCase));
            var hasTapTap = packageNames.Any(name =>
                name.StartsWith("taptap", StringComparison.OrdinalIgnoreCase) ||
                name.StartsWith("com.taptap", StringComparison.OrdinalIgnoreCase));
            var hasDouyin = packageNames.Any(name =>
                name.StartsWith("ttsdk", StringComparison.OrdinalIgnoreCase) ||
                name.StartsWith("com.bytedance", StringComparison.OrdinalIgnoreCase) ||
                name.StartsWith("bgdt", StringComparison.OrdinalIgnoreCase));

            AppendCheck(report, "微信 SDK 与 TapTap 插件同时存在", !(hasWeChat && hasTapTap),
                "TapTap 官方明确不能与 wx SDK 共存；构建必须做 Package 集合隔离。");
            AppendCheck(report, "微信 SDK 与 minihost 同时存在", !(hasWeChat && hasMiniHost),
                "TapTap 官方明确不能与 minihost 共存；构建必须卸载。");
            AppendCheck(report, "抖音 TTSDK/BGDT 与微信 SDK 同时存在", !(hasDouyin && hasWeChat),
                "三端 WebGL 后处理器不应同时启用；需要按目标切换 Package 集合。");
            report.AppendLine();

            report.AppendLine("## 4. 构建场景");
            report.AppendLine();
            if (buildScenes.Length == 0)
            {
                report.AppendLine("- **WARN**：`EditorBuildSettings.scenes` 为空，WebGL 无法构建。运行 `MiniGame/Step 0/Prepare Launcher Build Scene` 或调用 `Step0Diagnostics.PrepareLauncherScene()`。");
            }
            else
            {
                foreach (var scene in buildScenes)
                {
                    report.AppendLine($"- `{scene.path}` enabled={scene.enabled}");
                }
            }
            report.AppendLine();

            report.AppendLine("## 5. WebGL 阻塞点扫描");
            report.AppendLine();
            report.AppendLine("扫描范围：`Assets/` 下 `.cs` 与 `.lua` 文件；命中只代表“需要 audit”，不代表一定阻断。");
            report.AppendLine();
            report.AppendLine("| 模式 | 命中文件数 | 命中次数 | 说明 | 示例文件 |");
            report.AppendLine("|---|---:|---:|---|---|");
            foreach (var pattern in WebGlBlockers)
            {
                var hits = ScanAssets(pattern.Pattern);
                var sample = hits.Count == 0
                    ? "-"
                    : string.Join("<br>", hits.Take(5).Select(hit => $"`{hit.Path}`"));
                report.AppendLine($"| `{pattern.Pattern}` | {hits.Count} | {hits.Sum(hit => hit.Count)} | {pattern.Description} | {sample} |");
            }
            report.AppendLine();

            report.AppendLine("## 6. 原生插件清单");
            report.AppendLine();
            var nativePlugins = FindFiles("Assets/Plugins", new[]
            {
                "*.dll", "*.so", "*.a", "*.bundle", "*.jslib", "*.aar", "*.jar",
            });
            if (nativePlugins.Count == 0)
            {
                report.AppendLine("- 未发现 `Assets/Plugins` 下的原生插件。");
            }
            else
            {
                foreach (var plugin in nativePlugins.Take(80))
                {
                    report.AppendLine($"- `{plugin}`");
                }

                if (nativePlugins.Count > 80)
                {
                    report.AppendLine($"- ……共 {nativePlugins.Count} 个，仅列前 80 个。");
                }
            }
            report.AppendLine();

            report.AppendLine("## 7. Step 0 待人工验证");
            report.AppendLine();
            report.AppendLine("- [ ] 微信：切换 `manifest.wechat` 包集合，导出 `minigame/`，微信开发者工具真机预览。");
            report.AppendLine("- [ ] 抖音：安装 BGDT + TTSDK 6.6.3+，取消旧格式，生成新格式目录，35.0.0+ 客户端验证。");
            report.AppendLine("- [ ] TapTap：卸载 wx/minihost，安装 TapTap 插件，导出 `game.zip`，Dev Test Tools 验证。");
            report.AppendLine("- [ ] 三端各调一次平台登录，记录 code 长度（禁止记录 code 内容）。");
            report.AppendLine("- [ ] 记录三端实际产物结构、包体大小、SDK 初始化 API。");
            report.AppendLine();
            report.AppendLine("[PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md");

            File.WriteAllText(ReportPath, report.ToString(), Encoding.UTF8);
            AssetDatabase.Refresh();
            Debug.Log($"[MiniGame.Step0] report written: {ReportPath}");
        }

        /// <summary>
        /// 把 launcher.unity 加入构建列表（若不存在），并启用。
        /// </summary>
        public static void PrepareLauncherScene()
        {
            var sceneAsset = AssetDatabase.LoadAssetAtPath<SceneAsset>(LauncherScenePath);
            if (sceneAsset == null)
            {
                Debug.LogError($"[MiniGame.Step0] launcher scene not found: {LauncherScenePath}");
                return;
            }

            var scenes = EditorBuildSettings.scenes.ToList();
            var index = scenes.FindIndex(scene => scene.path == LauncherScenePath);
            if (index >= 0)
            {
                scenes[index] = new EditorBuildSettingsScene(LauncherScenePath, true);
            }
            else
            {
                scenes.Insert(0, new EditorBuildSettingsScene(LauncherScenePath, true));
            }

            EditorBuildSettings.scenes = scenes.ToArray();
            Debug.Log($"[MiniGame.Step0] build scenes prepared: {LauncherScenePath}");
        }

        /// <summary>
        /// 构建未转换的 Unity WebGL 基线包，用于发现编译/裁剪/插件阻塞。
        /// 这不是微信/抖音/TapTap 的最终产物，只是 Step 0 的基线。
        /// </summary>
        public static void BuildWebGLBaseline()
        {
            PrepareLauncherScene();

            var scenes = EditorBuildSettings.scenes
                .Where(scene => scene.enabled)
                .Select(scene => scene.path)
                .ToArray();

            if (scenes.Length == 0)
            {
                Debug.LogError("[MiniGame.Step0] no enabled build scenes; WebGL build aborted.");
                WriteBuildReport(null, "no enabled build scenes");
                return;
            }

            if (Directory.Exists(BuildOutputDirectory))
            {
                Directory.Delete(BuildOutputDirectory, true);
            }

            Directory.CreateDirectory(BuildOutputDirectory);

            var options = new BuildPlayerOptions
            {
                scenes = scenes,
                locationPathName = BuildOutputDirectory,
                target = BuildTarget.WebGL,
                options = BuildOptions.None,
            };

            Debug.Log($"[MiniGame.Step0] WebGL build begin -> {BuildOutputDirectory}");
            var report = BuildPipeline.BuildPlayer(options);
            var summary = report.summary;

            var message = new StringBuilder(4096);
            message.AppendLine("# Minigame Step 0 WebGL 基线构建报告");
            message.AppendLine();
            message.AppendLine($"> 生成时间：{DateTime.Now:yyyy-MM-dd HH:mm:ss}");
            message.AppendLine();
            message.AppendLine("| 项目 | 结果 |");
            message.AppendLine("|---|---|");
            message.AppendLine($"| 包集合 | {(HasWeChatPackage() ? "含微信 SDK" : "base（无平台 SDK）")} |");
            message.AppendLine($"| 结果 | `{summary.result}` |");
            message.AppendLine($"| 总大小 | {summary.totalSize} bytes ({FormatBytes((long)summary.totalSize)}) |");
            message.AppendLine($"| 耗时 | {summary.totalTime} |");
            message.AppendLine($"| 输出目录 | `{BuildOutputDirectory}` |");
            message.AppendLine($"| 场景 | {string.Join("<br>", scenes.Select(scene => $"`{scene}`"))} |");
            message.AppendLine();

            if (summary.result != BuildResult.Succeeded)
            {
                message.AppendLine("## 错误");
                message.AppendLine();
                message.AppendLine("```text");
                foreach (var step in report.steps)
                {
                    foreach (var stepMessage in step.messages)
                    {
                        if (stepMessage.type == LogType.Error || stepMessage.type == LogType.Exception)
                        {
                            message.AppendLine(stepMessage.content);
                        }
                    }
                }
                message.AppendLine("```");
                Debug.LogError($"[MiniGame.Step0] WebGL build failed: {summary.result}");
            }
            else
            {
                message.AppendLine("## 产物");
                message.AppendLine();
                foreach (var file in Directory.GetFiles(BuildOutputDirectory, "*", SearchOption.AllDirectories)
                             .OrderByDescending(path => new FileInfo(path).Length)
                             .Take(30))
                {
                    var info = new FileInfo(file);
                    message.AppendLine($"- `{file}` — {FormatBytes(info.Length)}");
                }
            }

            File.WriteAllText(BuildReportPath, message.ToString(), Encoding.UTF8);
            AssetDatabase.Refresh();
            Debug.Log($"[MiniGame.Step0] build report written: {BuildReportPath}");

            if (summary.result != BuildResult.Succeeded && Application.isBatchMode)
            {
                EditorApplication.Exit(1);
            }
        }

        private static void WriteBuildReport(BuildReport report, string error)
        {
            EnsureDirectory(DocsDirectory);
            var text = new StringBuilder(1024);
            text.AppendLine("# Minigame Step 0 WebGL 基线构建报告");
            text.AppendLine();
            text.AppendLine($"> 生成时间：{DateTime.Now:yyyy-MM-dd HH:mm:ss}");
            text.AppendLine();
            text.AppendLine($"- 结果：`FAILED`");
            text.AppendLine($"- 原因：{error}");
            File.WriteAllText(BuildReportPath, text.ToString(), Encoding.UTF8);
            AssetDatabase.Refresh();
        }

        private static string PackageStatus(IEnumerable<string> packageNames, string packageName)
        {
            return packageNames.Any(name => name.Equals(packageName, StringComparison.OrdinalIgnoreCase))
                ? "已安装"
                : "未安装";
        }

        private static bool HasWeChatPackage()
        {
            return UnityEditor.PackageManager.PackageInfo.GetAllRegisteredPackages()
                .Any(package => package.name.Equals("com.qq.weixin.minigame", StringComparison.OrdinalIgnoreCase));
        }

        private static string PackageStatusAny(IEnumerable<string> packageNames, params string[] prefixes)
        {
            var found = packageNames
                .Where(name => prefixes.Any(prefix =>
                    name.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)))
                .ToList();
            return found.Count == 0 ? "未安装" : string.Join(", ", found);
        }

        private static void AppendCheck(StringBuilder report, string title, bool passed, string detail)
        {
            report.AppendLine($"- **{(passed ? "PASS" : "FAIL")}**：{title}");
            report.AppendLine($"  - {detail}");
        }

        private static string ReadProjectSetting(string key)
        {
            const string projectSettingsPath = "ProjectSettings/ProjectSettings.asset";
            if (!File.Exists(projectSettingsPath))
            {
                return "N/A";
            }

            foreach (var line in File.ReadLines(projectSettingsPath))
            {
                var trimmed = line.Trim();
                if (trimmed.StartsWith(key + ":", StringComparison.Ordinal))
                {
                    return trimmed.Substring(key.Length + 1).Trim();
                }
            }

            return "N/A";
        }

        private static List<ScanHit> ScanAssets(string pattern)
        {
            var hits = new List<ScanHit>();
            var files = Directory.GetFiles("Assets", "*.*", SearchOption.AllDirectories)
                .Where(path => path.EndsWith(".cs", StringComparison.OrdinalIgnoreCase) ||
                               path.EndsWith(".lua", StringComparison.OrdinalIgnoreCase));

            foreach (var file in files)
            {
                // 诊断工具自身的模式字符串不算阻塞点。
                if (file.EndsWith("Step0Diagnostics.cs", StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }

                // Editor-only 代码不会进入 WebGL 运行时；排除，避免噪声。
                if (file.StartsWith("Assets/Editor/", StringComparison.OrdinalIgnoreCase) ||
                    file.Contains("/Editor/", StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }

                if (file.Contains("/3rdParty/") || file.Contains("/Plugins/"))
                {
                    // 第三方与插件目录仍然统计，但报告里通过路径可区分。
                }

                var text = File.ReadAllText(file);
                var count = CountOccurrences(text, pattern);
                if (count > 0)
                {
                    hits.Add(new ScanHit(file.Replace('\\', '/'), count));
                }
            }

            return hits;
        }

        private static int CountOccurrences(string text, string pattern)
        {
            var count = 0;
            var index = 0;
            while ((index = text.IndexOf(pattern, index, StringComparison.Ordinal)) >= 0)
            {
                count++;
                index += pattern.Length;
            }

            return count;
        }

        private static List<string> FindFiles(string root, IEnumerable<string> patterns)
        {
            var result = new List<string>();
            if (!Directory.Exists(root))
            {
                return result;
            }

            foreach (var file in Directory.GetFiles(root, "*", SearchOption.AllDirectories))
            {
                var extension = Path.GetExtension(file);
                if (patterns.Any(pattern =>
                        pattern.Equals("*" + extension, StringComparison.OrdinalIgnoreCase)))
                {
                    result.Add(file.Replace('\\', '/'));
                }
            }

            return result.OrderBy(path => path).ToList();
        }

        private static void EnsureDirectory(string path)
        {
            if (!Directory.Exists(path))
            {
                Directory.CreateDirectory(path);
            }
        }

        private static string FormatBytes(long bytes)
        {
            if (bytes < 1024)
            {
                return $"{bytes} B";
            }

            if (bytes < 1024 * 1024)
            {
                return $"{bytes / 1024f:F1} KB";
            }

            return $"{bytes / (1024f * 1024f):F2} MB";
        }

        private readonly struct ScanPattern
        {
            public ScanPattern(string pattern, string description)
            {
                Pattern = pattern;
                Description = description;
            }

            public string Pattern { get; }
            public string Description { get; }
        }

        private readonly struct ScanHit
        {
            public ScanHit(string path, int count)
            {
                Path = path;
                Count = count;
            }

            public string Path { get; }
            public int Count { get; }
        }
    }
}
