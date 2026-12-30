/**
 * [INPUT]: 依赖 BuildTargetConfig / BuildContext / IBuildStep（同目录）与 UnityEditor.Build.Reporting
 * [OUTPUT]: 对外提供 WindowsBuildStep：windows_official 档位的执行步骤（BuildPipeline.BuildPlayer → .exe + *_Data）
 * [POS]: 配置驱动打包中 Windows 原生独立客户端的唯一构建步骤，由 PlatformBuildRunner.ResolveStep 按 targetKey 分派。
 *        只做「无第三方平台 SDK 的官方独立客户端」；TapTap PC 渠道版、TapTap 小游戏跑在 PC 浏览器都不是本步骤的目标。
 *        构建失败或产物缺失必须返回错误列表，绝不允许生成空目录后继续归档/写 manifest。
 *        前置守卫：Package 集合里的平台 SDK 若**未按宏隔离**，直接拒绝（切 Standalone 会让 SDK 报 CS0103）；
 *                  已隔离（embedded + defineConstraints）的包常驻但由符号开关，可直接出包。
 *        收尾：构建结束把活动构建目标复位（隔离生效后不再是必需，保留作双保险，避免编辑器停在 Standalone）。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.IO;
using UnityEditor;
using UnityEditor.Build.Reporting;
using UnityEngine;

public sealed class WindowsBuildStep : IBuildStep
{
    public string Name { get { return "WindowsBuildStep"; } }

    /// <summary>
    /// 执行入口：包一层「活动构建目标复位」。
    /// 批处理出包后 EditorUserBuildSettings 会持久化 Standalone 目标；外部脚本随后常把 Package 集合回滚成 taptap，
    /// 若活动目标停在 Standalone，下次打开编辑器会立刻报 CS0103（TapTouchInputOverride.cs 找不到 Tap）。
    /// 因此构建结束（无论成功失败）都把活动目标切回原目标；复位失败只告警，不把成功构建变成失败。
    /// </summary>
    public List<string> Execute(BuildTargetConfig config, BuildContext context)
    {
        BuildTarget originalTarget = EditorUserBuildSettings.activeBuildTarget;
        BuildTargetGroup originalGroup = EditorUserBuildSettings.selectedBuildTargetGroup;
        List<string> problems;
        try
        {
            problems = ExecuteCore(config, context);
        }
        finally
        {
            RestoreActiveTarget(originalTarget, originalGroup);
        }
        return problems;
    }

    private static void RestoreActiveTarget(BuildTarget originalTarget, BuildTargetGroup originalGroup)
    {
        try
        {
            if (EditorUserBuildSettings.activeBuildTarget == originalTarget) return;
            Debug.Log("[WindowsBuildStep] 复位活动构建目标 -> " + originalTarget);
            if (!EditorUserBuildSettings.SwitchActiveBuildTarget(originalGroup, originalTarget))
            {
                Debug.LogWarning("[WindowsBuildStep] 复位活动构建目标到 " + originalTarget + " 失败；" +
                                 "下次打开 Unity 前请用 Tools/switch_platform.sh 把 Package 集合与活动目标配对切换");
            }
        }
        catch (Exception e)
        {
            Debug.LogWarning("[WindowsBuildStep] 复位活动构建目标异常: " + e.Message);
        }
    }

    private List<string> ExecuteCore(BuildTargetConfig config, BuildContext context)
    {
        List<string> problems = new List<string>();

        if (config.targetKey != BuildTargetKey.WindowsOfficial)
        {
            problems.Add("WindowsBuildStep 只接受 windows_official 档位（当前 " + config.targetKey + "）");
            return problems;
        }

        // 0) Package 集合守卫：仅当平台 SDK **未按宏隔离**时才拦。
        //    未隔离时活动目标一旦离开 WebGL，SDK 源码就编译不过
        //    （TapTouchInputOverride.cs 需要 UNITY_EDITOR 分支下的 Tap，而 Tap.cs 只在 UNITY_WEBGL 等下存在）。
        //    已隔离（embedded + defineConstraints）的包常驻工程但由符号开关，Standalone 组没有该符号 → 整包不编译，可直接出包。
        if (PackageSetValidator.HasUnisolatedPlatformSdk())
        {
            string currentSet = PackageSetValidator.DetectCurrent();
            problems.Add("当前 Package 集合为 " + currentSet + "（含未按宏隔离的小游戏平台 SDK），不能出 Windows 包：" +
                         "切到 Standalone 目标后 SDK 会报 CS0103（Tap 不存在）。" +
                         "两条出路：① 切到 base 集合：bash Packages/minigame/switch_package_set.sh base（需关闭 Unity）；" +
                         "② 把平台包按宏隔离：bash Tools/vendor_platform_package.sh taptap");
            return problems;
        }

        // outputDir 为空时 Path.GetFullPath("") 会回落工程根，归档守卫也会拒绝；必须显式配置
        if (string.IsNullOrEmpty(context.OutputDir))
        {
            problems.Add("windows_official.outputDir 为空：产物目录未配置（归档守卫会拒绝空目录，请显式填写）");
            return problems;
        }

        BuildTarget target;
        if (!TryResolveBuildTarget(config.buildTargetName, out target))
        {
            problems.Add("windows_official.buildTargetName 不支持: " + config.buildTargetName +
                         "（只支持 StandaloneWindows64 / StandaloneWindows）");
            return problems;
        }

        // 1) 构建支持：未装 Windows Build Support 时 BuildPlayer 会给出含糊失败，这里提前拦下并说清原因
        if (!BuildPipeline.IsBuildTargetSupported(BuildTargetGroup.Standalone, target))
        {
            problems.Add("当前 Unity 未安装 " + target + " 的构建支持（Windows Build Support / Windows Mono 或 IL2CPP 模块），无法出包");
            return problems;
        }

        // 2) XLua 原生插件：Standalone 走 Mono + xlua.dll；缺插件能出包但一进 Lua 就崩，必须前置失败
        string pluginPath = target == BuildTarget.StandaloneWindows64
            ? "Assets/Plugins/x86_64/xlua.dll"
            : "Assets/Plugins/x86/xlua.dll";
        string pluginAbs = Path.Combine(ProjectRoot, pluginPath);
        if (!File.Exists(pluginAbs))
        {
            problems.Add("缺少 XLua 原生插件 " + pluginPath + "（" + target + " 必需；缺它能出包但运行时 Lua 直接崩）");
            return problems;
        }

        // 2b) XAsset AB 资源：出包前构建当前平台 bundle 并复制到 Assets/StreamingAssets/AssetBundles。
        //     缺这一步时包内没有 gameres / datatable 清单，运行时找不到 GameFramework*.prefab 直接黑屏。
        problems = XAssetResourceBuild.Prepare(target);
        if (problems.Count > 0) return problems;

        // 3) 场景：没有启用场景时 BuildPlayer 会产出不可运行的空壳
        string[] scenes = EnabledScenes();
        if (scenes.Length == 0)
        {
            problems.Add("EditorBuildSettings 里没有启用的场景，无法出包（请至少启用启动场景）");
            return problems;
        }

        string outputDir = Path.GetFullPath(context.OutputDir);
        Directory.CreateDirectory(outputDir);

        string exeName = ResolveExeName(config);
        string exePath = Path.Combine(outputDir, exeName);

        // 批处理下活动目标可能停在 WebGL/Android；显式切换，避免用错目标组的宏与插件设置
        if (EditorUserBuildSettings.activeBuildTarget != target)
        {
            Debug.Log("[WindowsBuildStep] 切换活动构建目标 -> " + target);
            if (!EditorUserBuildSettings.SwitchActiveBuildTarget(BuildTargetGroup.Standalone, target))
            {
                problems.Add("切换活动构建目标到 " + target + " 失败（请确认已安装对应构建支持且工程未被锁定）");
                return problems;
            }
        }

        BuildPlayerOptions options = new BuildPlayerOptions();
        options.scenes = scenes;
        options.locationPathName = exePath;
        options.target = target;
        options.targetGroup = BuildTargetGroup.Standalone;
        options.options = BuildOptions.None;

        Debug.Log("[WindowsBuildStep] BuildPlayer -> " + exePath + "（场景 " + scenes.Length + " 个）");
        BuildReport report = BuildPipeline.BuildPlayer(options);
        if (report == null)
        {
            problems.Add("BuildPipeline.BuildPlayer 返回空报告（构建未启动）");
            return problems;
        }

        BuildSummary summary = report.summary;
        if (summary.result != BuildResult.Succeeded)
        {
            problems.Add("Windows 构建失败: result=" + summary.result + "，errors=" + summary.totalErrors +
                         "，warnings=" + summary.totalWarnings);
            if (summary.result == BuildResult.Unknown && summary.totalErrors == 0)
                problems.Add("  构建报告无 error 明细，通常是编辑器存在脚本编译错误（Console 中的 CSxxxx）或构建被中止；请先修复编译错误再重试");
            AppendReportErrors(report, problems);
            return problems;
        }

        // 4) 产物校验：失败必须报错，不能留一个空目录让后续归档/manifest 伪装成功
        List<string> artifactProblems = ValidateArtifacts(outputDir, exeName, target);
        if (artifactProblems.Count > 0)
        {
            problems.AddRange(artifactProblems);
            return problems;
        }

        string dataDir = Path.Combine(outputDir, Path.GetFileNameWithoutExtension(exeName) + "_Data");
        context.Messages.Add("Windows 产物目录: " + outputDir);
        context.Messages.Add("主程序: " + exeName + "（" + new FileInfo(exePath).Length + " 字节）");
        context.Messages.Add("数据目录: " + Path.GetFileName(dataDir) + "（" + DirectorySize(dataDir) + " 字节）");
        context.Messages.Add("构建目标: " + target + " / 脚本后端: " +
                             PlayerSettings.GetScriptingBackend(BuildTargetGroup.Standalone) +
                             " / Unity " + Application.unityVersion +
                             " / 耗时 " + summary.totalTime.TotalSeconds.ToString("F1") + "s");
        context.Messages.Add("注意：Windows 官方独立客户端不含第三方平台 SDK，登录/支付/广告等能力按 PlatformStandalone 的受控降级处理");
        return problems;
    }

    // ===== 内部 =====

    private static string ProjectRoot
    {
        get { return Directory.GetParent(Application.dataPath).FullName; }
    }

    private static bool TryResolveBuildTarget(string buildTargetName, out BuildTarget target)
    {
        string t = (buildTargetName ?? "").Trim();
        target = BuildTarget.StandaloneWindows64;
        if (t == "StandaloneWindows64") { target = BuildTarget.StandaloneWindows64; return true; }
        if (t == "StandaloneWindows" || t == "StandaloneWindows32") { target = BuildTarget.StandaloneWindows; return true; }
        return false;
    }

    private static string[] EnabledScenes()
    {
        List<string> scenes = new List<string>();
        foreach (EditorBuildSettingsScene s in EditorBuildSettings.scenes)
        {
            if (s != null && s.enabled && !string.IsNullOrEmpty(s.path)) scenes.Add(s.path);
        }
        return scenes.ToArray();
    }

    /// <summary>exe 名：优先档位 productName，其次 PlayerSettings.productName；非法文件名字符替换为下划线</summary>
    private static string ResolveExeName(BuildTargetConfig config)
    {
        string name = string.IsNullOrEmpty(config.productName) ? PlayerSettings.productName : config.productName;
        if (string.IsNullOrEmpty(name)) name = "Game";
        foreach (char c in Path.GetInvalidFileNameChars()) name = name.Replace(c, '_');
        name = name.Trim();
        if (name.Length == 0) name = "Game";
        if (!name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) name += ".exe";
        return name;
    }

    private static List<string> ValidateArtifacts(string outputDir, string exeName, BuildTarget target)
    {
        List<string> problems = new List<string>();

        string exePath = Path.Combine(outputDir, exeName);
        if (!File.Exists(exePath))
        {
            problems.Add("构建报告成功但找不到主程序: " + exePath);
            return problems;
        }
        if (new FileInfo(exePath).Length <= 0) problems.Add("主程序字节数为 0: " + exePath);

        string unityPlayer = Path.Combine(outputDir, "UnityPlayer.dll");
        if (!File.Exists(unityPlayer)) problems.Add("缺少 UnityPlayer.dll: " + unityPlayer);

        // XLua 原生插件：源文件存在 ≠ 被复制进包，必须核对产物（曾因 meta CPU=None 漏拷导致 DllNotFoundException）
        string archFolder = target == BuildTarget.StandaloneWindows64 ? "x86_64" : "x86";
        string builtXlua = Path.Combine(outputDir, Path.GetFileNameWithoutExtension(exeName) + "_Data",
            "Plugins", archFolder, "xlua.dll");
        if (!File.Exists(builtXlua) || new FileInfo(builtXlua).Length <= 0)
            problems.Add("产物缺少 XLua 原生插件: " + builtXlua +
                         "（请检查源 Assets/Plugins/" + archFolder +
                         "/xlua.dll.meta 的 Standalone Win64/Win 平台 CPU 是否为 AnyCPU 并 Reimport）");

        string dataDir = Path.Combine(outputDir, Path.GetFileNameWithoutExtension(exeName) + "_Data");
        if (!Directory.Exists(dataDir))
        {
            problems.Add("缺少数据目录: " + dataDir);
        }
        else if (Directory.GetFileSystemEntries(dataDir).Length == 0)
        {
            problems.Add("数据目录为空: " + dataDir);
        }

        // XAsset 首包资源：必须随 exe 一起打进 StreamingAssets/AssetBundles，否则运行时资源表为空
        string streamingBundles = Path.Combine(dataDir, "StreamingAssets", VEngine.Utility.buildPath);
        if (!Directory.Exists(streamingBundles) || Directory.GetFileSystemEntries(streamingBundles).Length == 0)
        {
            problems.Add("产物缺少首包 AB 资源目录: " + streamingBundles +
                         "（请确认出包前已执行 XAssetResourceBuild.Prepare）");
        }
        else
        {
            // Lua 进包兜底：AB 目录存在 ≠ 清单里有 LuaTxt 资产。缺 Lua 时能出包、能进场景，
            // 但运行到 XLuaManager.LoadScript 就 module 'Common.Main' not found 直接退出（表现为黑屏/蓝屏）。
            List<string> missingLua = XAssetResourceBuild.FindMissingLuaAssets(streamingBundles);
            if (missingLua.Count > 0)
            {
                problems.Add("产物首包清单缺少 Lua 资产: " + string.Join(", ", missingLua.ToArray()) +
                             "（请确认 Assets/Main/LuaTxt 已由 XLuaMenu.LuaScripts2LuaTxt/DataTable2LuaTxt 导出" +
                             "（WebGL/Win32 为 CopyLuaScripts2LuaTxt/CopyDataTable2LuaTxt）、" +
                             "XAsset 分组 GameRes/LuaScript 已登记导出目录（PackTogether + label 分包），并重新执行 Prepare）");
            }
        }

        return problems;
    }

    /// <summary>把报告里的 error/exception 摘要进错误列表（只取前若干条，避免日志爆炸）</summary>
    private static void AppendReportErrors(BuildReport report, List<string> problems)
    {
        int max = 20;
        try
        {
            foreach (BuildStep step in report.steps)
            {
                foreach (BuildStepMessage msg in step.messages)
                {
                    if (msg.type != LogType.Error && msg.type != LogType.Exception) continue;
                    problems.Add("  [" + step.name + "] " + msg.content);
                    if (--max <= 0)
                    {
                        problems.Add("  ...（其余错误见 Unity 日志）");
                        return;
                    }
                }
            }
        }
        catch (Exception e)
        {
            problems.Add("  （读取构建报告明细失败: " + e.Message + "）");
        }
    }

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
            Debug.LogWarning("[WindowsBuildStep] 统计目录大小失败 " + dir + ": " + e.Message);
        }
        return total;
    }
}
#endif
