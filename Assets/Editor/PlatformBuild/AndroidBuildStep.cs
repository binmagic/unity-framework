/**
 * [INPUT]: 依赖 BuildTargetConfig / BuildContext / IBuildStep（同目录）、XAssetResourceBuild 与 UnityEditor.Build.Reporting
 * [OUTPUT]: 对外提供 AndroidBuildStep：android_official 档位的执行步骤（BuildPipeline.BuildPlayer → 发布签名 APK）
 * [POS]: 配置驱动打包中 Android 官方原生包（无第三方平台 SDK）的唯一构建步骤，由 PlatformBuildRunner.ResolveStep 按 targetKey 分派。
 *        只做「官方 APK」；TapTap 渠道原生包（taptap_app，Android+iOS 双端 + TapSDK）不是本步骤的目标。
 *        构建失败或产物缺失必须返回错误列表，绝不允许生成空目录后继续归档/写 manifest。
 *        前置守卫：Package 集合里的平台 SDK 若**未按宏隔离**，直接拒绝（切 Android 目标会让 SDK 报 CS0103）；
 *                  已隔离（embedded + defineConstraints）的包常驻但由符号开关，可直接出包。
 *        签名口径：官方包默认必须用发布 keystore 签名（androidKeystoreName / androidKeyaliasName 非空 + 文件存在 +
 *                  环境变量 UNITY_ANDROID_KEYSTORE_PASS / UNITY_ANDROID_KEYALIAS_PASS），拒绝静默回落到调试签名。
 *                  唯一例外：显式 opt-in 的调试签名（context.AllowDebugSigning，批处理 -allowDebugSigning / 编辑器调试签名开关），
 *                  跳过发布签名守卫、强制 useCustomKeystore=false 用 Unity 调试 keystore 出包，产物名加 -debug 后缀，
 *                  manifest 记 signingMode=debug——仅测试，不可上架。
 *        原生 SDK 口径（对齐 LastZ：正式包由外部构建注入 SDK，测试包运行时受控降级）：
 *                  androidNativeSdk=true 且非调试签名 = 正式包，产物校验要求 dex 含 com.sdkmanager.SdkListener（缺失报错）；
 *                  否则 = 测试包，跳过 dex 校验，运行时 SDKManager 缺类自动装配 PlatformAndroidStub 受控降级（登录/支付/广告不可用）。
 *        收尾：构建结束（无论成败）把活动构建目标与 buildAppBundle 开关复位。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Text;
using UnityEditor;
using UnityEditor.Build.Reporting;
using UnityEngine;

public sealed class AndroidBuildStep : IBuildStep
{
    public string Name { get { return "AndroidBuildStep"; } }

    private const string KeystorePassEnv = "UNITY_ANDROID_KEYSTORE_PASS";
    private const string KeyaliasPassEnv = "UNITY_ANDROID_KEYALIAS_PASS";

    /// <summary>
    /// 执行入口：包一层「活动构建目标 + buildAppBundle 开关复位」。
    /// 批处理出包后 EditorUserBuildSettings 会持久化 Android 目标；外部脚本随后常把 Package 集合回滚成 taptap/wechat，
    /// 若活动目标停在 Android，下次打开编辑器会立刻报 CS0103（TapTouchInputOverride.cs 找不到 Tap）。
    /// 因此构建结束（无论成功失败）都把活动目标切回原目标；复位失败只告警，不把成功构建变成失败。
    /// </summary>
    public List<string> Execute(BuildTargetConfig config, BuildContext context)
    {
        BuildTarget originalTarget = EditorUserBuildSettings.activeBuildTarget;
        BuildTargetGroup originalGroup = EditorUserBuildSettings.selectedBuildTargetGroup;
        bool originalBuildAppBundle = EditorUserBuildSettings.buildAppBundle;
        List<string> problems;
        try
        {
            problems = ExecuteCore(config, context);
        }
        finally
        {
            RestoreBuildAppBundle(originalBuildAppBundle);
            RestoreActiveTarget(originalTarget, originalGroup);
        }
        return problems;
    }

    private static void RestoreBuildAppBundle(bool original)
    {
        try
        {
            if (EditorUserBuildSettings.buildAppBundle != original)
                EditorUserBuildSettings.buildAppBundle = original;
        }
        catch (Exception e)
        {
            Debug.LogWarning("[AndroidBuildStep] 复位 buildAppBundle 异常: " + e.Message);
        }
    }

    private static void RestoreActiveTarget(BuildTarget originalTarget, BuildTargetGroup originalGroup)
    {
        try
        {
            if (EditorUserBuildSettings.activeBuildTarget == originalTarget) return;
            Debug.Log("[AndroidBuildStep] 复位活动构建目标 -> " + originalTarget);
            if (!EditorUserBuildSettings.SwitchActiveBuildTarget(originalGroup, originalTarget))
            {
                Debug.LogWarning("[AndroidBuildStep] 复位活动构建目标到 " + originalTarget + " 失败；" +
                                 "下次打开 Unity 前请用 Tools/switch_platform.sh 把 Package 集合与活动目标配对切换");
            }
        }
        catch (Exception e)
        {
            Debug.LogWarning("[AndroidBuildStep] 复位活动构建目标异常: " + e.Message);
        }
    }

    private List<string> ExecuteCore(BuildTargetConfig config, BuildContext context)
    {
        List<string> problems = new List<string>();

        if (config.targetKey != BuildTargetKey.AndroidOfficial)
        {
            problems.Add("AndroidBuildStep 只接受 android_official 档位（当前 " + config.targetKey + "）");
            return problems;
        }

        // 0) Package 集合守卫：仅当平台 SDK **未按宏隔离**时才拦。
        //    未隔离时活动目标一旦离开 WebGL，SDK 源码就编译不过
        //    （TapTouchInputOverride.cs 需要 UNITY_EDITOR 分支下的 Tap，而 Tap.cs 只在 UNITY_WEBGL 等下存在）。
        //    已隔离（embedded + defineConstraints）的包常驻工程但由符号开关，Android 组没有该符号 → 整包不编译，可直接出包。
        if (PackageSetValidator.HasUnisolatedPlatformSdk())
        {
            string currentSet = PackageSetValidator.DetectCurrent();
            problems.Add("当前 Package 集合为 " + currentSet + "（含未按宏隔离的小游戏平台 SDK），不能出 Android 包：" +
                         "切到 Android 目标后 SDK 会报 CS0103（Tap 不存在）。" +
                         "两条出路：① 切到 base 集合：bash Packages/minigame/switch_package_set.sh base（需关闭 Unity）；" +
                         "② 把平台包按宏隔离：bash Tools/vendor_platform_package.sh taptap");
            return problems;
        }

        // outputDir 为空时 Path.GetFullPath("") 会回落工程根，归档守卫也会拒绝；必须显式配置
        if (string.IsNullOrEmpty(context.OutputDir))
        {
            problems.Add("android_official.outputDir 为空：产物目录未配置（归档守卫会拒绝空目录，请显式填写）");
            return problems;
        }

        BuildTarget target;
        if (!TryResolveBuildTarget(config.buildTargetName, out target))
        {
            problems.Add("android_official.buildTargetName 不支持: " + config.buildTargetName +
                         "（只支持 Android；Android+iOS 双端渠道包请用 taptap_app 档位）");
            return problems;
        }

        // 1) 构建支持：未装 Android Build Support（含 Android SDK/NDK/OpenJDK）时 BuildPlayer 会给出含糊失败，这里提前拦下并说清原因
        if (!BuildPipeline.IsBuildTargetSupported(BuildTargetGroup.Android, target))
        {
            problems.Add("当前 Unity 未安装 Android Build Support 模块（含 Android SDK / NDK / OpenJDK），无法出包；" +
                         "请在 Unity Hub 给 " + Application.unityVersion + " 安装该模块后重试");
            return problems;
        }

        // 2) 包名：官方包必须用正式包名（占位包名上架会被拒），且 PlayerSettings 里实际生效的 identifier 必须与配置一致
        string bundleId = (config.bundleId ?? "").Trim();
        if (bundleId.Length == 0)
        {
            problems.Add("android_official.bundleId 为空：Android 包名未配置（如 com.company.game）");
            return problems;
        }
        if (!IsAndroidPackageName(bundleId))
        {
            problems.Add("android_official.bundleId 不是合法的 Android 包名: " + bundleId +
                         "（至少两段，每段以字母开头，只含字母/数字/下划线）");
            return problems;
        }
        if (bundleId.StartsWith("com.DefaultCompany.", StringComparison.Ordinal))
        {
            problems.Add("android_official.bundleId 仍是 Unity 默认占位包名: " + bundleId + "；请改成正式包名后再出包");
            return problems;
        }
        string currentId = PlayerSettings.GetApplicationIdentifier(BuildTargetGroup.Android) ?? "";
        if (currentId != bundleId)
        {
            problems.Add("PlayerSettings 里 Android 的 applicationIdentifier 是 " +
                         (string.IsNullOrEmpty(currentId) ? "（空）" : currentId) +
                         "，与档位配置 bundleId=" + bundleId + " 不一致（ApplySettings 未生效？请先切到该档位并等编译结束）");
            return problems;
        }

        // 3) 签名：默认必须走发布 keystore，绝不静默回落调试签名（调试签名的包不可上架）。
        //    唯一例外：显式 opt-in 的调试签名（context.AllowDebugSigning），仅测试用，跳过发布签名守卫。
        if (context.AllowDebugSigning)
        {
            // 调试签名：必须确保 useCustomKeystore=false（ApplySettings 已关闭；这里再守一道，防止配置被改回）
            if (PlayerSettings.Android.useCustomKeystore)
            {
                Debug.LogWarning("[AndroidBuildStep] 调试签名模式：useCustomKeystore 仍为 true，强制关闭以使用 Unity 调试 keystore");
                PlayerSettings.Android.useCustomKeystore = false;
            }
            Debug.LogWarning("[AndroidBuildStep] 调试签名模式（-allowDebugSigning）：跳过发布签名守卫，使用 Unity 调试 keystore 出包；" +
                             "产物仅测试，不可上架、不可覆盖安装发布包");
        }
        else
        {
            string keystoreName = (config.androidKeystoreName ?? "").Trim();
            string alias = (config.androidKeyaliasName ?? "").Trim();
            if (keystoreName.Length == 0 || alias.Length == 0)
            {
                problems.Add("android_official 未配置发布签名：androidKeystoreName / androidKeyaliasName 必须成对填写" +
                             "（keystore 不入库，由构建机提供路径；密码走环境变量 " + KeystorePassEnv + " / " + KeyaliasPassEnv + "）" +
                             "；仅测试不发布可显式加 -allowDebugSigning（编辑器：勾选调试签名）用 Unity 调试 keystore 出包");
                return problems;
            }
            string keystoreAbs = Path.IsPathRooted(keystoreName)
                ? keystoreName
                : Path.Combine(ProjectRoot, keystoreName.Replace('/', Path.DirectorySeparatorChar));
            if (!File.Exists(keystoreAbs) || new FileInfo(keystoreAbs).Length <= 0)
            {
                problems.Add("找不到发布 keystore: " + keystoreAbs + "（androidKeystoreName=" + keystoreName +
                             "；keystore 不入库，请由构建机提供或修正路径）");
                return problems;
            }
            if (!PlayerSettings.Android.useCustomKeystore)
            {
                problems.Add("PlayerSettings.Android.useCustomKeystore 未打开（ApplySettings 应已打开）；" +
                             "否则 Unity 仍会用调试 keystore 出包");
                return problems;
            }
            string keystorePass = Environment.GetEnvironmentVariable(KeystorePassEnv) ?? "";
            string keyaliasPass = Environment.GetEnvironmentVariable(KeyaliasPassEnv) ?? "";
            if (keystorePass.Length == 0 || keyaliasPass.Length == 0)
            {
                problems.Add("环境变量 " +
                             (keystorePass.Length == 0 ? KeystorePassEnv + " " : "") +
                             (keyaliasPass.Length == 0 ? KeyaliasPassEnv + " " : "") +
                             "未设置，无法为发布包签名（密码刻意不进配置资产，避免入库泄密）。" +
                             "仅测试不发布可显式加 -allowDebugSigning（编辑器：勾选调试签名）用 Unity 调试 keystore 出包");
                return problems;
            }
            // 相对路径统一成绝对路径再交给 Unity：PlayerSettings.Android.keystoreName 传相对路径时
            // 解析基准随调用方而变（批处理下可能解析到 Unity 安装目录），绝对路径最稳。
            // 该写入由 PlatformBuildRunner 的快照在构建结束后还原。
            if ((PlayerSettings.Android.keystoreName ?? "") != keystoreAbs)
                PlayerSettings.Android.keystoreName = keystoreAbs;
        }

        // 4) 脚本后端 × 目标架构 × XLua 原生插件：
        //    Unity 2022.3 的 Mono 只支持 Android ARMv7（ARM64 必须 IL2CPP + NDK），
        //    且每个勾选的架构都必须有对应 ABI 目录的 libxlua.so，缺它能出包但运行时 Lua 直接崩。
        ScriptingImplementation backend = PlayerSettings.GetScriptingBackend(BuildTargetGroup.Android);
        AndroidArchitecture arch = PlayerSettings.Android.targetArchitectures;
        List<string> abis = EnabledAbis(arch);
        if (abis.Count == 0)
        {
            problems.Add("PlayerSettings.Android.targetArchitectures 未勾选任何架构（至少勾选 ARMv7）");
            return problems;
        }
        if (backend == ScriptingImplementation.Mono2x && (abis.Contains("arm64-v8a") || abis.Contains("x86")))
        {
            problems.Add("Android 脚本后端为 Mono，但目标架构包含 " + string.Join(" / ", abis.ToArray()) +
                         "：Unity 2022.3 的 Mono 只支持 ARMv7，ARM64 / x86 需切 IL2CPP（并安装 NDK）；" +
                         "请改 IL2CPP 或只勾选 ARMv7");
            return problems;
        }
        foreach (string abi in abis)
        {
            string soPath = "Assets/Plugins/Android/libs/" + abi + "/libxlua.so";
            string soAbs = Path.Combine(ProjectRoot, soPath.Replace('/', Path.DirectorySeparatorChar));
            if (!File.Exists(soAbs) || new FileInfo(soAbs).Length <= 0)
            {
                problems.Add("缺少 XLua 原生插件 " + soPath + "（目标架构 " + abi + " 必需；缺它能出包但运行时 Lua 直接崩）");
                return problems;
            }
        }

        // 5) 切活动构建目标（批处理下活动目标可能停在 WebGL/Standalone；XAssetResourceBuild.Prepare 也要求活动目标 == 出包目标）
        if (EditorUserBuildSettings.activeBuildTarget != target)
        {
            Debug.Log("[AndroidBuildStep] 切换活动构建目标 -> " + target);
            if (!EditorUserBuildSettings.SwitchActiveBuildTarget(BuildTargetGroup.Android, target))
            {
                problems.Add("切换活动构建目标到 " + target + " 失败（请确认已安装 Android Build Support 且工程未被锁定）");
                return problems;
            }
        }

        // 6) XAsset AB 资源：出包前构建 Android 平台 bundle 并复制到 Assets/StreamingAssets/AssetBundles。
        //    Android 运行时 xlua 原生库已统一为 Lua 5.3.4，Prepare 会走 LuaScripts2LuaTxt/DataTable2LuaTxt
        //    编译字节码（XLuaMenu 按活动目标选 Tools/LuaC/luac534.exe，版本必须与运行时一致）。
        //    缺这一步时包内没有 gameres / datatable 清单，运行时找不到 GameFramework*.prefab 直接黑屏。
        problems = XAssetResourceBuild.Prepare(target);
        if (problems.Count > 0) return problems;

        // 7) 场景：没有启用场景时 BuildPlayer 会产出不可运行的空壳
        string[] scenes = EnabledScenes();
        if (scenes.Length == 0)
        {
            problems.Add("EditorBuildSettings 里没有启用的场景，无法出包（请至少启用启动场景）");
            return problems;
        }

        string outputDir = Path.GetFullPath(context.OutputDir);
        Directory.CreateDirectory(outputDir);

        string apkName = ResolveApkName(config, context.AllowDebugSigning);
        string apkPath = Path.Combine(outputDir, apkName);

        // 本步骤只产 APK：工程若打开了 Build App Bundle，locationPathName 的 .apk 会被忽略而产出 .aab，
        // 必须显式关掉（构建结束由 Execute 复位）
        if (EditorUserBuildSettings.buildAppBundle)
        {
            Debug.Log("[AndroidBuildStep] 临时关闭 buildAppBundle（本档位只出 APK）");
            EditorUserBuildSettings.buildAppBundle = false;
        }

        BuildPlayerOptions options = new BuildPlayerOptions();
        options.scenes = scenes;
        options.locationPathName = apkPath;
        options.target = target;
        options.targetGroup = BuildTargetGroup.Android;
        options.options = BuildOptions.None;

        Debug.Log("[AndroidBuildStep] BuildPlayer -> " + apkPath + "（场景 " + scenes.Length + " 个，架构 " +
                  string.Join("/", abis.ToArray()) + "，后端 " + backend + "）");
        BuildReport report = BuildPipeline.BuildPlayer(options);
        if (report == null)
        {
            problems.Add("BuildPipeline.BuildPlayer 返回空报告（构建未启动）");
            return problems;
        }

        BuildSummary summary = report.summary;
        if (summary.result != BuildResult.Succeeded)
        {
            problems.Add("Android 构建失败: result=" + summary.result + "，errors=" + summary.totalErrors +
                         "，warnings=" + summary.totalWarnings);
            if (summary.result == BuildResult.Unknown && summary.totalErrors == 0)
                problems.Add("  构建报告无 error 明细，通常是编辑器存在脚本编译错误（Console 中的 CSxxxx）或构建被中止；请先修复编译错误再重试");
            AppendReportErrors(report, problems);
            return problems;
        }

        // 8) 产物校验：失败必须报错，不能留一个空目录让后续归档/manifest 伪装成功
        List<string> artifactProblems = ValidateArtifacts(apkPath, abis, config, context.AllowDebugSigning);
        if (artifactProblems.Count > 0)
        {
            problems.AddRange(artifactProblems);
            return problems;
        }

        context.Messages.Add("Android 产物目录: " + outputDir);
        context.Messages.Add("安装包: " + apkName + "（" + new FileInfo(apkPath).Length + " 字节）");
        context.Messages.Add("包名: " + bundleId + " / 版本: " + PlayerSettings.bundleVersion +
                             " / versionCode: " + PlayerSettings.Android.bundleVersionCode);
        context.Messages.Add("构建目标: " + target + " / 架构: " + string.Join(", ", abis.ToArray()) +
                             " / 脚本后端: " + backend +
                             " / 签名: " + (context.AllowDebugSigning
                                 ? "调试 keystore（-allowDebugSigning，仅测试不可上架）"
                                 : "发布 keystore（" + (config.androidKeyaliasName ?? "").Trim() + "）") +
                             " / Unity " + Application.unityVersion +
                             " / 耗时 " + summary.totalTime.TotalSeconds.ToString("F1") + "s");
        if (context.AllowDebugSigning)
        {
            context.Messages.Add("警告：本包使用 Unity 调试 keystore 签名（仅测试用），不可上架、不可覆盖安装发布包；" +
                                 "发布请去掉 -allowDebugSigning 并设置 " + KeystorePassEnv + " / " + KeyaliasPassEnv);
        }
        // Android 原生 SDK 口径（对齐 LastZ：正式包由外部构建注入 SDK，测试包运行时受控降级）：
        // full = 正式包（androidNativeSdk=true 且非调试签名），dex 已校验含 SdkListener；
        // stub = 测试包，运行时 SDKManager 装配 PlatformAndroidStub 受控降级，游戏流程可用、登录/支付/广告显式失败。
        bool nativeSdkFull = config.androidNativeSdk && !context.AllowDebugSigning;
        context.Messages.Add("Android 原生 SDK 口径: " + (nativeSdkFull
            ? "full（正式包，dex 已含 com.sdkmanager.SdkListener）"
            : "stub（测试包/未注入，运行时 PlatformAndroidStub 受控降级：登录/支付/广告不可用）"));
        context.Messages.Add("注意：Android 官方包不含第三方平台 SDK；运行时 SDKManager 仍走 PlatformAndroid" +
                             "（依赖原生监听类 com.sdkmanager.SdkListener，本仓库未包含），登录/支付/广告不可用，" +
                             "需补受控降级或自有账号体系（见 BuildPakcage.md Android 章节）");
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
        target = BuildTarget.Android;
        return t == "Android";
    }

    /// <summary>Android 包名：至少两段，每段以字母开头，只含字母/数字/下划线</summary>
    internal static bool IsAndroidPackageName(string name)
    {
        if (string.IsNullOrEmpty(name)) return false;
        string[] segs = name.Split('.');
        if (segs.Length < 2) return false;
        for (int i = 0; i < segs.Length; i++)
        {
            string s = segs[i];
            if (s.Length == 0) return false;
            char first = s[0];
            if (!((first >= 'a' && first <= 'z') || (first >= 'A' && first <= 'Z'))) return false;
            for (int j = 1; j < s.Length; j++)
            {
                char c = s[j];
                if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_'))
                    return false;
            }
        }
        return true;
    }

    /// <summary>把 PlayerSettings.Android.targetArchitectures 位标志映射成 ABI 目录名（armeabi-v7a / arm64-v8a / x86）</summary>
    private static List<string> EnabledAbis(AndroidArchitecture arch)
    {
        List<string> abis = new List<string>();
        if ((arch & AndroidArchitecture.ARMv7) != 0) abis.Add("armeabi-v7a");
        if ((arch & AndroidArchitecture.ARM64) != 0) abis.Add("arm64-v8a");
        if ((arch & AndroidArchitecture.X86) != 0) abis.Add("x86");
        return abis;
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

    /// <summary>apk 名：优先档位 productName，其次 PlayerSettings.productName；非法文件名字符替换为下划线。
    /// 调试签名模式追加 -debug 后缀，避免覆盖同目录的发布 APK。</summary>
    private static string ResolveApkName(BuildTargetConfig config, bool debugSigning)
    {
        string name = string.IsNullOrEmpty(config.productName) ? PlayerSettings.productName : config.productName;
        if (string.IsNullOrEmpty(name)) name = "Game";
        foreach (char c in Path.GetInvalidFileNameChars()) name = name.Replace(c, '_');
        name = name.Trim();
        if (name.Length == 0) name = "Game";
        if (name.EndsWith(".apk", StringComparison.OrdinalIgnoreCase)) name = name.Substring(0, name.Length - 4);
        if (debugSigning) name += "-debug";
        return name + ".apk";
    }

    /// <summary>
    /// 产物校验（APK 内结构）：APK 存在且非 0 → 能按 zip 读出 → 每个目标架构都有 lib/&lt;abi&gt;/libxlua.so
    /// → assets/AssetBundles 非空 → 首包清单里登记了 Lua 入口脚本（Common/Main.bytes、GameMain.bytes）。
    /// → Android 原生 SDK 门禁：正式包（androidNativeSdk=true 且非调试签名）要求 dex 含 com.sdkmanager.SdkListener，
    ///   缺失即报错（防外部构建漏注入；运行时缺类会装配 PlatformAndroidStub 降级，但正式包必须拦在出包阶段）；
    ///   测试包（调试签名或 androidNativeSdk=false）跳过该校验。
    /// APK 里 StreamingAssets 的路径是 assets/...（Unity 打包规则），所以按 zip 条目核对即可。
    /// </summary>
    private static List<string> ValidateArtifacts(string apkPath, List<string> abis, BuildTargetConfig config, bool allowDebugSigning)
    {
        List<string> problems = new List<string>();

        if (!File.Exists(apkPath))
        {
            problems.Add("构建报告成功但找不到安装包: " + apkPath);
            return problems;
        }
        if (new FileInfo(apkPath).Length <= 0)
        {
            problems.Add("安装包字节数为 0: " + apkPath);
            return problems;
        }

        try
        {
            using (FileStream fs = File.OpenRead(apkPath))
            using (ZipArchive zip = new ZipArchive(fs, ZipArchiveMode.Read))
            {
                Dictionary<string, long> entries = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
                foreach (ZipArchiveEntry entry in zip.Entries)
                {
                    string full = entry.FullName.Replace('\\', '/');
                    entries[full] = entry.Length;
                }

                // XLua 原生插件：源文件存在 ≠ 被复制进包（曾因 meta CPU 不匹配漏拷导致 DllNotFoundException）
                foreach (string abi in abis)
                {
                    string lib = "lib/" + abi + "/libxlua.so";
                    long size;
                    if (!entries.TryGetValue(lib, out size) || size <= 0)
                    {
                        problems.Add("产物 APK 缺少 XLua 原生插件: " + lib +
                                     "（请检查源 Assets/Plugins/Android/libs/" + abi +
                                     "/libxlua.so.meta 的 Android 平台 CPU 是否为 " + AbiCpuName(abi) + " 并 Reimport）");
                    }
                }

                // Android 原生 SDK 门禁：正式包要求 dex 含 com.sdkmanager.SdkListener（外部构建注入），
                // 缺失报错而不是等真机启动时崩/黑屏；测试包（调试签名或 androidNativeSdk=false）运行时降级，跳过
                if (config.androidNativeSdk && !allowDebugSigning)
                {
                    bool sdkListenerPresent = false;
                    foreach (ZipArchiveEntry entry in zip.Entries)
                    {
                        string dexName = entry.FullName.Replace('\\', '/');
                        if (!dexName.EndsWith(".dex", StringComparison.OrdinalIgnoreCase)) continue;
                        using (Stream s = entry.Open())
                        using (MemoryStream ms = new MemoryStream())
                        {
                            s.CopyTo(ms);
                            if (IndexOfBytes(ms.ToArray(), Encoding.ASCII.GetBytes("Lcom/sdkmanager/SdkListener;")) >= 0)
                            {
                                sdkListenerPresent = true;
                                break;
                            }
                        }
                    }
                    if (!sdkListenerPresent)
                    {
                        problems.Add("正式包 dex 缺少 Android 原生 SDK 监听类 com.sdkmanager.SdkListener" +
                                     "（androidNativeSdk=true，SDK 应由外部构建注入；请检查发布流水线的 gradle 模块/libs 后重新出包。" +
                                     "仅做本机测试可勾选调试签名或把档位 androidNativeSdk 关掉，运行时会自动降级）");
                    }
                }

                // XAsset 首包资源：必须随 APK 打进 assets/AssetBundles，否则运行时资源表为空
                const string bundlePrefix = "assets/" + "AssetBundles/";
                List<string> manifestTexts = new List<string>();
                int bundleEntryCount = 0;
                foreach (ZipArchiveEntry entry in zip.Entries)
                {
                    string full = entry.FullName.Replace('\\', '/');
                    if (full.Length == 0 || full[full.Length - 1] == '/') continue; // 目录条目
                    if (!full.StartsWith(bundlePrefix, StringComparison.OrdinalIgnoreCase)) continue;
                    bundleEntryCount++;
                    string name = full.Substring(bundlePrefix.Length);
                    if (name.IndexOf('/') >= 0) continue;
                    // 只看清单文本：版本文件（*.version）与 bundle（*.bundle）跳过
                    if (name.EndsWith(".version", StringComparison.OrdinalIgnoreCase) ||
                        name.EndsWith(".bundle", StringComparison.OrdinalIgnoreCase)) continue;
                    try
                    {
                        using (Stream s = entry.Open())
                        using (StreamReader sr = new StreamReader(s, Encoding.UTF8))
                        {
                            manifestTexts.Add(sr.ReadToEnd());
                        }
                    }
                    catch (Exception)
                    {
                        // 单个条目读不到就跳过，由「清单缺 Lua 资产」兜底报错
                    }
                }

                if (bundleEntryCount == 0)
                {
                    problems.Add("产物 APK 缺少首包 AB 资源目录 assets/AssetBundles" +
                                 "（请确认出包前已执行 XAssetResourceBuild.Prepare）");
                }
                else
                {
                    // Lua 进包兜底：AB 目录存在 ≠ 清单里有 LuaTxt 资产。缺 Lua 时能出包、能进场景，
                    // 但运行到 XLuaManager.LoadScript 就 module 'Common.Main' not found 直接退出（表现为黑屏/蓝屏）。
                    List<string> missingLua = XAssetResourceBuild.FindMissingLuaAssetsInManifests(manifestTexts);
                    if (missingLua.Count > 0)
                    {
                        problems.Add("产物首包清单缺少 Lua 资产: " + string.Join(", ", missingLua.ToArray()) +
                                     "（请确认 Assets/Main/LuaTxt 已由 XLuaMenu.LuaScripts2LuaTxt/DataTable2LuaTxt 导出，" +
                                     "XAsset 分组 GameRes/LuaScript 已登记导出目录（PackTogether + label 分包），并重新执行 Prepare）");
                    }
                }
            }
        }
        catch (Exception e)
        {
            problems.Add("读取 APK 校验产物失败: " + apkPath + "（" + e.Message + "）；安装包可能不是合法 zip");
        }

        return problems;
    }

    private static string AbiCpuName(string abi)
    {
        if (abi == "arm64-v8a") return "ARM64";
        if (abi == "armeabi-v7a") return "ARMv7";
        if (abi == "x86") return "x86";
        return abi;
    }

    /// <summary>朴素字节序列查找（dex 门禁用；needle 很短且 dex 只有几 MB，无需 KMP/Boyer-Moore）</summary>
    private static int IndexOfBytes(byte[] haystack, byte[] needle)
    {
        if (haystack == null || needle == null || needle.Length == 0 || haystack.Length < needle.Length) return -1;
        int last = haystack.Length - needle.Length;
        byte first = needle[0];
        for (int i = 0; i <= last; i++)
        {
            if (haystack[i] != first) continue;
            int j = 1;
            for (; j < needle.Length; j++)
            {
                if (haystack[i + j] != needle[j]) break;
            }
            if (j == needle.Length) return i;
        }
        return -1;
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
}
#endif
