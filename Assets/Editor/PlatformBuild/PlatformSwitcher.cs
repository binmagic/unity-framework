/**
 * [INPUT]: 依赖 BuildTargetCatalog / BuildTargetConfig / PlatformBuildRunner（internal 的目标映射与 ApplySettings）/
 *          PackageSetValidator / PlatformPackageIsolation / TapTapMiniGameBuilder；UnityEditor 的 EditorUserBuildSettings / PlayerSettings
 * [OUTPUT]: 对外提供 PlatformSwitcher：SwitchTo(key) 统一切换平台、CurrentKey()、CaptureBaselineIfNeeded() / RestoreBaseline()、
 *          动态菜单注册（Build/切换平台/*、Build/构建出包/*、Build/打包配置/*）与菜单 Build/环境配置/1. 还原 ProjectSettings 基线、
 *          Build/环境配置/4. 调试签名（仅测试，Android 官方包；开关即 PlatformBuildRunner.DebugSigningEnabled）
 * [POS]: 「切平台」的唯一实现。切换 = 切 Package 集合 + 切活动构建目标 + 持久应用该档位的宏 / bundleId / productName /
 *        bundleVersion + 落地平台专属配置资产 + 执行该档位的平台钩子脚本（PlatformHookRunner），切完工程就停在该平台状态；
 *        这与构建路径的「临时应用 + 快照还原」是两套语义，但共用 PlatformBuildRunner.ApplySettings
 *        同一份实现，避免「切换后的状态」与「构建时的状态」漂移。
 *        桌面 PlayerSettings（分辨率 / 全屏 / 窗口 / 后台运行 / 图标）与原生 PlayerSettings（横竖屏 / Team ID / keystore + alias）
 *        同样纳入基线，可用菜单 9 还原；签名密码只在构建路径从环境变量读，切换路径不写、baseline.json 也不存。
 *        Package 集合**菜单与脚本都切**（同一份 PackageSetValidator.SwitchTo / switch_package_set.sh 语义）：
 *        平台包已按宏隔离时，切集合只决定包由 manifest 还是 embedded 目录提供，不影响编译；
 *        真的切过集合时置 needsRestart，由用户决定何时重启让包重新解析。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
#pragma warning disable 0618 // 兼容旧 TapTapBuildInfo 内存 Profile
using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Text;
using UnityEditor;
using UnityEngine;

public static class PlatformSwitcher
{
    // ===== 结果模型 =====

    public sealed class SwitchResult
    {
        public BuildTargetKey key;
        /// <summary>阻断性问题：切换未完成</summary>
        public List<string> errors = new List<string>();
        /// <summary>不阻断但需要知道的问题（配置未就绪 / 平台包未隔离 / 档位 ready=false）</summary>
        public List<string> warnings = new List<string>();
        public List<string> messages = new List<string>();
        /// <summary>本次切换改过 Packages/manifest.json（切了 Package 集合），需要重启 Unity 让包重新解析</summary>
        public bool needsRestart;

        public bool Ok { get { return errors.Count == 0; } }

        public string ToText()
        {
            StringBuilder sb = new StringBuilder();
            if (errors.Count > 0) sb.AppendLine("【错误】\n- " + string.Join("\n- ", errors.ToArray()));
            if (warnings.Count > 0) sb.AppendLine("【警告】\n- " + string.Join("\n- ", warnings.ToArray()));
            if (messages.Count > 0) sb.AppendLine("【已执行】\n- " + string.Join("\n- ", messages.ToArray()));
            if (needsRestart) sb.AppendLine("\n需要重启：Package 集合已切换（manifest.json / packages-lock.json 已改），" +
                                             "请关闭并重新打开 Unity 让包重新解析；其余设置（活动目标 / 宏 / PlayerSettings / " +
                                             "平台专属配置 / 钩子）都是持久写，重启后依然生效。");
            return sb.ToString();
        }
    }

    // ===== 状态文件（Library 不入库）=====

    private const string StateDir = "Library/PlatformSwitch";
    private const string BaselineFile = StateDir + "/baseline.json";
    private const string CurrentFile = StateDir + "/current.json";
    private const string MenuFile = StateDir + "/menus.txt";

    [Serializable]
    private sealed class Baseline
    {
        public string capturedAt;
        public string webglDefines;
        public string androidDefines;
        public string iosDefines;
        public string standaloneDefines;
        public string productName;
        public string bundleVersion;
        public string androidIdentifier;
        public string iosIdentifier;
        public string standaloneIdentifier;
        public string pluginConfigPath;
        public string pluginConfigText;
        public bool pluginConfigExisted;

        /// <summary>
        /// 桌面 PlayerSettings 基线。standaloneCaptured 是哨兵：
        /// 旧版本写下的 baseline.json 没有这些字段，JsonUtility 会给 0/false，
        /// 若不判哨兵就会把分辨率写成 0、把全屏模式写成枚举 0（ExclusiveFullScreen）。
        /// </summary>
        public bool standaloneCaptured;
        public int standaloneScreenWidth;
        public int standaloneScreenHeight;
        public int standaloneFullScreenMode;
        public bool standaloneResizableWindow;
        public bool standaloneRunInBackground;
        public bool standaloneAllowFullscreenSwitch;
        public string[] standaloneIconPaths;

        /// <summary>
        /// 原生（Android / iOS）PlayerSettings 基线，nativeCaptured 同样是哨兵。
        /// 刻意**不含** keystorePass / keyaliasPass：baseline.json 会落盘，密码不能进去；
        /// 切换路径也不写密码，所以基线里没有密码可还原（构建路径的密码由内存快照负责还原）。
        /// </summary>
        public bool nativeCaptured;
        public int nativeInterfaceOrientation;
        public string nativeIosTeamId;
        public string nativeAndroidKeystoreName;
        public string nativeAndroidKeyaliasName;
        public bool nativeAndroidUseCustomKeystore;
    }

    [Serializable]
    private sealed class CurrentState
    {
        public string targetKey;
        public string switchedAt;
    }

    private static string ProjectRoot
    {
        get { return Directory.GetParent(Application.dataPath).FullName; }
    }

    private static string Absolute(string projectRelative)
    {
        return Path.Combine(ProjectRoot, projectRelative.Replace('/', Path.DirectorySeparatorChar));
    }

    // ===== 切换 =====

    public static SwitchResult SwitchTo(string keyName)
    {
        // 与构建入口共用同一份解析，避免「切换」与「构建」对档位名（含 windows/win/pc 等简写）口径漂移
        BuildTargetKey key = PlatformBuildRunner.ParseKey(keyName);
        if (key == BuildTargetKey.None)
        {
            SwitchResult bad = new SwitchResult();
            bad.errors.Add("未知档位: " + keyName + "（可用: " + string.Join(", ", KnownKeyNames().ToArray()) + "）");
            return bad;
        }
        return SwitchTo(key);
    }

    /// <summary>
    /// 切到指定档位：活动构建目标 + 档位宏 / bundleId / productName（持久）+ 平台专属配置资产。
    /// 返回的 errors 非空表示切换未完成（此时工程状态未被改动）。
    /// </summary>
    public static SwitchResult SwitchTo(BuildTargetKey key)
    {
        SwitchResult r = new SwitchResult();
        r.key = key;

        BuildTargetConfig config = BuildTargetCatalog.LoadOrDefault().Find(key);
        if (config == null)
        {
            r.errors.Add("配置里没有档位 " + key + "（请先执行 Build/环境配置/2. 生成/刷新 BuildTargets.asset）");
            return r;
        }

        BuildTarget target;
        BuildTargetGroup group;
        if (!PlatformBuildRunner.TryGetBuildTarget(config.buildTargetName, out target) ||
            !PlatformBuildRunner.TryGetBuildTargetGroup(config.buildTargetName, out group))
        {
            r.errors.Add("未知 buildTargetName: " + config.buildTargetName +
                         "（支持 WebGL / Android / iOS / Android+iOS / StandaloneWindows64 / StandaloneWindows）");
            return r;
        }

        // 1) 配置完整性与就绪状态：切换是「切过去看平台」，不该被 ready 挡住，只警告
        foreach (string e in config.Validate()) r.warnings.Add("配置未就绪: " + e);
        if (!config.ready)
            r.warnings.Add("档位尚未就绪" + (string.IsNullOrEmpty(config.blockers) ? "" : "：" + config.blockers));

        // 2) Package 集合预检：**菜单与脚本都切**（真正的切集合放在 8.5，避免域重载打断后续步骤）。
        //    切集合 = 用 Packages/minigame/manifest.<set>.json 覆盖 Packages/manifest.json 并删除 packages-lock.json
        //    （PackageSetValidator.SwitchTo，与菜单 Build/环境配置/Package 集合/* 同一实现）。
        //    平台包已按宏隔离时，集合只决定「包由 manifest 提供还是由 embedded 目录提供」，
        //    包本身常驻 Packages/、由 defineConstraints 符号开关 —— 切集合不会让它重新编译失败。
        //    Unity 运行中改 manifest 会被 Package Manager 重新解析、甚至写回，
        //    所以只要真的切了集合就置 needsRestart，要求重启后再确认包解析结果；
        //    其余步骤（活动目标 / 宏 / PlayerSettings / 平台资产 / 钩子）照常执行——
        //    它们都是持久写，重启后依然生效，不会因为重启而丢失。
        string checkSet = config.packageSet == "taptap_app" ? "base" : config.packageSet;

        // 2a) 配对守卫必须在切集合**之前**跑：切过去之后才发现活动目标不配对，工程就停在半切换状态了。
        //     含未按宏隔离的小游戏 SDK 的集合只能配 WebGL 活动目标，否则
        //     TapTouchInputOverride.cs 报 CS0103: The name 'Tap' does not exist in the current context。
        List<string> unisolatedInSet = PackageSetValidator.UnisolatedSdksInSet(checkSet);
        if (unisolatedInSet.Count > 0 && target != BuildTarget.WebGL)
        {
            r.errors.Add("集合 " + checkSet + " 含未按宏隔离的平台 SDK（" +
                         string.Join(", ", unisolatedInSet.ToArray()) + "），只能配 WebGL 活动目标，" +
                         "而档位 " + key + " 要求 " + target + "；切过去会编译失败。");
            r.errors.Add("根治：bash Tools/vendor_platform_package.sh <key>（或 Tools/ci_bootstrap.sh）" +
                         "把平台包以 embedded 形式落地并加 defineConstraints，之后集合与活动目标都能自由切换。");
            return r;
        }

        // 3) 隔离完整性：不阻断（未隔离时靠切集合工作），但必须让用户知道该平台包在编辑器里不会编译
        foreach (string p in PlatformPackageIsolation.VerifyForPackageSet(config.packageSet))
            r.warnings.Add("平台包未按宏隔离: " + p);

        // 4) 首次切换前记录基线，供「还原 ProjectSettings 基线」使用
        CaptureBaselineIfNeeded();

        // 5) 切活动构建目标
        if (EditorUserBuildSettings.activeBuildTarget != target)
        {
            if (!EditorUserBuildSettings.SwitchActiveBuildTarget(group, target))
            {
                r.errors.Add("切换活动构建目标到 " + target + " 失败（缺对应 Build Support 模块，或工程被其它 Unity 实例锁定）");
                return r;
            }
            r.messages.Add("活动构建目标 -> " + target + "（" + group + " 组）");
        }
        else
        {
            r.messages.Add("活动构建目标已是 " + target);
        }

        // 6) 持久应用档位设置（与构建路径共用同一份实现）
        List<string> applyProblems = PlatformBuildRunner.ApplySettings(config);
        if (applyProblems.Count > 0)
        {
            foreach (string p in applyProblems) r.errors.Add(p);
            return r;
        }
        r.messages.Add("已应用 " + group + " 组宏 / bundleId / productName / bundleVersion（持久生效，不随构建还原）");
        if (PlatformBuildRunner.NativePlayerSettings.IsMobileTarget(config.buildTargetName))
            r.messages.Add("已覆盖原生 PlayerSettings（横竖屏" +
                           (string.IsNullOrEmpty(config.iosTeamId) ? "" : " / Team ID") +
                           (string.IsNullOrEmpty(config.androidKeystoreName) ? "" : " / keystore + alias") +
                           "；签名密码不写入，切换路径不落密码）；可用 Build/环境配置/1 还原基线");
        if (group == BuildTargetGroup.Standalone && config.standaloneApplyPlayerSettings)
            r.messages.Add("已覆盖桌面 PlayerSettings（分辨率 / 全屏 / 窗口 / 后台运行" +
                           (config.standaloneIcons != null && config.standaloneIcons.Length > 0 ? " / 图标" : "") +
                           "）；可用 Build/环境配置/1 还原基线");

        // 7) 平台专属配置资产
        ApplyPlatformSpecificAssets(config, r);

        // 8) 平台钩子脚本（Tools/platform_hooks/<TargetKey>.py 或配置里的 postSwitchScript）
        //    钩子失败只进 warnings：切换到这里已经完成，回滚反而会留下半切换状态。
        PlatformHookRunner.RunForTarget(key, config, r);

        // 8.5) 最后才切 Package 集合（**无条件**，菜单与脚本同口径）：
        //      放在最后的理由是稳定性 —— 改 Packages/manifest.json 会让 Package Manager 重新解析包、删 packages-lock.json，
        //      并可能触发域重载；若在切活动构建目标之前做，域重载可能打断后续的 ApplySettings / 平台资产 / 钩子。
        //      配对守卫（2a）已经在前置阶段通过，所以这里不会把工程切到「集合含未隔离 SDK 但目标不是 WebGL」的状态。
        if (PackageSetValidator.IsCurrentSet(checkSet))
        {
            r.messages.Add("Package 集合已是 " + checkSet + "，无需切换");
        }
        else
        {
            string setError = PackageSetValidator.SwitchTo(checkSet);
            if (!string.IsNullOrEmpty(setError))
            {
                r.errors.Add("切 Package 集合到 " + checkSet + " 失败（当前 " + PackageSetValidator.DetectCurrent() +
                             "，档位需要 " + config.packageSet + "）: " + setError);
                return r;
            }

            r.needsRestart = true;
            r.messages.Add("Package 集合 -> " + checkSet +
                           "（已用 manifest." + checkSet + ".json 覆盖 Packages/manifest.json，并删除 packages-lock.json）");
        }

        // 9) 记录当前档位（面板与脚本都读它）
        WriteCurrent(key);
        r.messages.Add("当前档位 -> " + key + "（" + config.displayName + "）");
        r.messages.Add("Unity 会重新编译脚本，请等待编译结束再操作。");
        return r;
    }

    private static void ApplyPlatformSpecificAssets(BuildTargetConfig config, SwitchResult r)
    {
        switch (config.targetKey)
        {
            case BuildTargetKey.TapTapMiniGame:
                ApplyTapTapAssets(config, r);
                return;

            case BuildTargetKey.MiniGame4399:
                Apply4399Assets(config, r);
                return;

            case BuildTargetKey.WeChatMiniGame:
                r.messages.Add("微信档位没有需要落地的工程内配置资产：平台参数由官方转换工具在出包阶段处理，" +
                               "本档位只落地宏（" + config.defineSymbols + "）与平台包符号；" +
                               "Package 集合按 packageSet 切到 " + config.packageSet);
                return;

            case BuildTargetKey.DouyinMiniGame:
                r.messages.Add("抖音档位没有需要落地的工程内配置资产：TTSDK/BGDT 是 .unitypackage（装进 Assets/），" +
                               "不适用 embedded + defineConstraints 隔离，需另立机制；当前仅落地宏（" +
                               config.defineSymbols + "）");
                return;

            case BuildTargetKey.AndroidOfficial:
            case BuildTargetKey.IOSOfficial:
            case BuildTargetKey.TapTapApp:
                r.messages.Add("原生档位没有需要落地的工程内配置资产：横竖屏 / bundleId / 版本号 / Team ID / keystore " +
                               "已由 ApplySettings 写进 PlayerSettings");
                return;

            default:
                r.messages.Add("该档位没有需要落地的平台专属配置资产");
                return;
        }
    }

    private static void ApplyTapTapAssets(BuildTargetConfig config, SwitchResult r)
    {
        try
        {
            TapTapBuildInfo info = config.ToTapTapBuildInfo();
            List<string> problems = TapTapMiniGameBuilder.ApplyBuildInfo(info);
            if (problems.Count > 0)
            {
                foreach (string p in problems) r.warnings.Add("TapTap 插件配置: " + p);
            }
            else
            {
                r.messages.Add("已写入 " + TapTapMiniGameBuilder.ConfigAssetPath +
                               "（AppID=" + info.appId + "，version=" + info.appVersion + "）");
            }
        }
        catch (Exception e)
        {
            // 平台包未编译（隔离生效 / 未安装）时 ApplyBuildInfo 内部反射会失败；这是预期降级，不阻断切换
            r.warnings.Add("写 TapTap 插件配置失败（平台包可能未编译）: " + e.Message);
        }
    }

    /// <summary>
    /// 4399 的平台参数（DHMiniSDK 选项）最终是注入到产物 game.js 的，工程内没有「必须存在」的配置资产；
    /// 但 Assets/Editor/PlatformBuild/MiniGame4399BuildInfo.asset 若存在，ValidateConfig 会拿它与配置源比对，
    /// 不一致就拒绝构建。因此切换时把已存在的资产同步成配置源的值（保持单一事实源）。
    /// 刻意**不主动创建**该资产：它含 requests 域名与 AppID，属于「凭据与域名不入库」的范畴，
    /// 凭空建一个会把它带进版本库。
    /// </summary>
    private static void Apply4399Assets(BuildTargetConfig config, SwitchResult r)
    {
        string assetPath = MiniGame4399BuildInfo.DefaultAssetPath;
        MiniGame4399BuildInfo asset = AssetDatabase.LoadAssetAtPath<MiniGame4399BuildInfo>(assetPath);
        MiniGame4399BuildInfo src = config.ToMiniGame4399BuildInfo();
        if (asset == null)
        {
            r.messages.Add("4399 平台参数在构建/注入阶段落地（DHMiniSDK 注入 game.js）；工程内没有 " + assetPath +
                           "，无需同步（该资产含域名与 AppID，不主动创建以免入库）");
        }
        else
        {
            asset.dhMiniSdkVersion = src.dhMiniSdkVersion;
            asset.dhMiniSdkFile = src.dhMiniSdkFile;
            asset.gameAppId = src.gameAppId;
            asset.appId = src.appId;
            asset.appVersion = src.appVersion;
            asset.packageName = src.packageName;
            asset.channel = src.channel;
            asset.mainChannel = src.mainChannel;
            asset.secondChannel = src.secondChannel;
            asset.heartbeatEnable = src.heartbeatEnable;
            asset.reqLogin = src.reqLogin;
            asset.reqPay = src.reqPay;
            asset.reqLog = src.reqLog;
            asset.reqErrorLog = src.reqErrorLog;
            EditorUtility.SetDirty(asset);
            AssetDatabase.SaveAssets();
            r.messages.Add("已把配置源同步进 " + assetPath + "（避免与单一事实源不一致导致构建被拒）");
        }

        // 切换不该被 ready 挡住，但 4399 的必填项缺太多时必须说清楚，否则出包阶段才炸
        foreach (string p in src.Validate())
            r.warnings.Add("4399 配置未就绪: " + p);
    }

    // ===== 当前档位 =====

    public static BuildTargetKey CurrentKey()
    {
        string path = Absolute(CurrentFile);
        if (!File.Exists(path)) return BuildTargetKey.None;
        try
        {
            CurrentState s = JsonUtility.FromJson<CurrentState>(File.ReadAllText(path, Encoding.UTF8));
            if (s == null) return BuildTargetKey.None;
            BuildTargetKey key;
            return TryParseKey(s.targetKey, out key) ? key : BuildTargetKey.None;
        }
        catch (Exception)
        {
            return BuildTargetKey.None;
        }
    }

    private static void WriteCurrent(BuildTargetKey key)
    {
        CurrentState s = new CurrentState();
        s.targetKey = key.ToString();
        s.switchedAt = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss");
        WriteJson(CurrentFile, JsonUtility.ToJson(s, true));
    }

    // ===== 基线：切换会持久改 ProjectSettings，必须能还原 =====

    public static bool HasBaseline()
    {
        return File.Exists(Absolute(BaselineFile));
    }

    /// <summary>只在第一次切换前记录，之后不覆盖（否则第二次切换会把「已切过的状态」当基线）</summary>
    public static void CaptureBaselineIfNeeded()
    {
        if (HasBaseline()) return;

        Baseline b = new Baseline();
        b.capturedAt = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss");
        b.webglDefines = PlayerSettings.GetScriptingDefineSymbolsForGroup(BuildTargetGroup.WebGL) ?? "";
        b.androidDefines = PlayerSettings.GetScriptingDefineSymbolsForGroup(BuildTargetGroup.Android) ?? "";
        b.iosDefines = PlayerSettings.GetScriptingDefineSymbolsForGroup(BuildTargetGroup.iOS) ?? "";
        b.standaloneDefines = PlayerSettings.GetScriptingDefineSymbolsForGroup(BuildTargetGroup.Standalone) ?? "";
        b.productName = PlayerSettings.productName ?? "";
        b.bundleVersion = PlayerSettings.bundleVersion ?? "";
        b.androidIdentifier = PlayerSettings.GetApplicationIdentifier(BuildTargetGroup.Android) ?? "";
        b.iosIdentifier = PlayerSettings.GetApplicationIdentifier(BuildTargetGroup.iOS) ?? "";
        b.standaloneIdentifier = PlayerSettings.GetApplicationIdentifier(BuildTargetGroup.Standalone) ?? "";

        b.pluginConfigPath = TapTapMiniGameBuilder.ConfigAssetPath;
        string pluginAbs = Absolute(b.pluginConfigPath);
        b.pluginConfigExisted = File.Exists(pluginAbs);
        b.pluginConfigText = b.pluginConfigExisted ? File.ReadAllText(pluginAbs, Encoding.UTF8) : "";

        // 桌面 PlayerSettings：切换是持久写，必须能还原（与宏 / bundleId 同一口径）
        PlatformBuildRunner.StandalonePlayerSettings sp = PlatformBuildRunner.StandalonePlayerSettings.Capture();
        b.standaloneCaptured = true;
        b.standaloneScreenWidth = sp.screenWidth;
        b.standaloneScreenHeight = sp.screenHeight;
        b.standaloneFullScreenMode = (int)sp.fullScreenMode;
        b.standaloneResizableWindow = sp.resizableWindow;
        b.standaloneRunInBackground = sp.runInBackground;
        b.standaloneAllowFullscreenSwitch = sp.allowFullscreenSwitch;
        b.standaloneIconPaths = sp.iconPaths;

        // 原生（Android / iOS）PlayerSettings：同样持久写，必须能还原；密码不进 baseline.json
        PlatformBuildRunner.NativePlayerSettings np = PlatformBuildRunner.NativePlayerSettings.Capture();
        b.nativeCaptured = true;
        b.nativeInterfaceOrientation = (int)np.interfaceOrientation;
        b.nativeIosTeamId = np.iosTeamId ?? "";
        b.nativeAndroidKeystoreName = np.androidKeystoreName ?? "";
        b.nativeAndroidKeyaliasName = np.androidKeyaliasName ?? "";
        b.nativeAndroidUseCustomKeystore = np.androidUseCustomKeystore;

        WriteJson(BaselineFile, JsonUtility.ToJson(b, true));
        Debug.Log("[PlatformSwitcher] 已记录 ProjectSettings 基线（" + b.capturedAt + "），可用 Build/环境配置/1 还原");
    }

    /// <summary>还原到第一次切换前的状态；返回问题列表（空 = 成功）</summary>
    public static List<string> RestoreBaseline()
    {
        List<string> problems = new List<string>();
        string path = Absolute(BaselineFile);
        if (!File.Exists(path))
        {
            problems.Add("没有基线可还原（" + BaselineFile + " 不存在；只有切换过平台才会记录基线）");
            return problems;
        }

        Baseline b;
        try
        {
            b = JsonUtility.FromJson<Baseline>(File.ReadAllText(path, Encoding.UTF8));
        }
        catch (Exception e)
        {
            problems.Add("基线文件解析失败: " + e.Message);
            return problems;
        }
        if (b == null)
        {
            problems.Add("基线文件为空: " + BaselineFile);
            return problems;
        }

        PlayerSettings.SetScriptingDefineSymbolsForGroup(BuildTargetGroup.WebGL, b.webglDefines ?? "");
        PlayerSettings.SetScriptingDefineSymbolsForGroup(BuildTargetGroup.Android, b.androidDefines ?? "");
        PlayerSettings.SetScriptingDefineSymbolsForGroup(BuildTargetGroup.iOS, b.iosDefines ?? "");
        PlayerSettings.SetScriptingDefineSymbolsForGroup(BuildTargetGroup.Standalone, b.standaloneDefines ?? "");
        if (!string.IsNullOrEmpty(b.productName)) PlayerSettings.productName = b.productName;
        if (!string.IsNullOrEmpty(b.bundleVersion)) PlayerSettings.bundleVersion = b.bundleVersion;
        // 空 identifier 会让 SetApplicationIdentifier 抛异常；基线里为空说明原本就没设，保持不动
        if (!string.IsNullOrEmpty(b.androidIdentifier))
            PlayerSettings.SetApplicationIdentifier(BuildTargetGroup.Android, b.androidIdentifier);
        if (!string.IsNullOrEmpty(b.iosIdentifier))
            PlayerSettings.SetApplicationIdentifier(BuildTargetGroup.iOS, b.iosIdentifier);
        if (!string.IsNullOrEmpty(b.standaloneIdentifier))
            PlayerSettings.SetApplicationIdentifier(BuildTargetGroup.Standalone, b.standaloneIdentifier);

        if (b.standaloneCaptured)
        {
            PlayerSettings.defaultScreenWidth = b.standaloneScreenWidth;
            PlayerSettings.defaultScreenHeight = b.standaloneScreenHeight;
            PlayerSettings.fullScreenMode = (FullScreenMode)b.standaloneFullScreenMode;
            PlayerSettings.resizableWindow = b.standaloneResizableWindow;
            PlayerSettings.runInBackground = b.standaloneRunInBackground;
            PlayerSettings.allowFullscreenSwitch = b.standaloneAllowFullscreenSwitch;

            // 图标只有「基线里是工程资产」才能按路径还原；Unity 默认图标没有资产路径，
            // 若切换时用档位图标覆盖过它，这里还原不了，必须如实报出来而不是假装还原成功
            if (b.standaloneIconPaths != null && b.standaloneIconPaths.Length > 0)
            {
                Texture2D[] icons = new Texture2D[b.standaloneIconPaths.Length];
                bool allFound = true;
                for (int i = 0; i < icons.Length; i++)
                {
                    icons[i] = AssetDatabase.LoadAssetAtPath<Texture2D>(b.standaloneIconPaths[i]);
                    if (icons[i] == null) { allFound = false; break; }
                }
                if (allFound)
                {
                    PlayerSettings.SetIcons(UnityEditor.Build.NamedBuildTarget.Standalone, icons, IconKind.Application);
                }
                else
                {
                    problems.Add("基线里的桌面图标资产已不存在，未还原图标: " +
                                 string.Join(", ", b.standaloneIconPaths));
                }
            }
            else
            {
                Texture2D[] currentIcons =
                    PlayerSettings.GetIcons(UnityEditor.Build.NamedBuildTarget.Standalone, IconKind.Application);
                string[] currentPaths = PlatformBuildRunner.StandalonePlayerSettings.ToAssetPaths(currentIcons);
                bool hasAssetIcon = false;
                foreach (string p in currentPaths)
                {
                    if (!string.IsNullOrEmpty(p)) { hasAssetIcon = true; break; }
                }
                if (hasAssetIcon)
                {
                    problems.Add("基线里的桌面图标是 Unity 默认图标（无资产路径），无法从 baseline.json 还原；" +
                                 "请在 Player Settings 里手动恢复默认图标");
                }
            }
        }

        AssetDatabase.SaveAssets();

        if (b.nativeCaptured)
        {
            // 与桌面同一口径：逐项「值不同才写」。密码不在基线里，因此这里也不碰密码——
            // 切换路径本来就不写密码，构建路径的密码由内存快照还原。
            if ((int)PlayerSettings.defaultInterfaceOrientation != b.nativeInterfaceOrientation)
                PlayerSettings.defaultInterfaceOrientation = (UIOrientation)b.nativeInterfaceOrientation;
            if ((PlayerSettings.iOS.appleDeveloperTeamID ?? "") != (b.nativeIosTeamId ?? ""))
                PlayerSettings.iOS.appleDeveloperTeamID = b.nativeIosTeamId ?? "";
            if ((PlayerSettings.Android.keystoreName ?? "") != (b.nativeAndroidKeystoreName ?? ""))
                PlayerSettings.Android.keystoreName = b.nativeAndroidKeystoreName ?? "";
            if ((PlayerSettings.Android.keyaliasName ?? "") != (b.nativeAndroidKeyaliasName ?? ""))
                PlayerSettings.Android.keyaliasName = b.nativeAndroidKeyaliasName ?? "";
            if (PlayerSettings.Android.useCustomKeystore != b.nativeAndroidUseCustomKeystore)
                PlayerSettings.Android.useCustomKeystore = b.nativeAndroidUseCustomKeystore;
            AssetDatabase.SaveAssets();
        }

        if (!string.IsNullOrEmpty(b.pluginConfigPath))
        {
            string pluginAbs = Absolute(b.pluginConfigPath);
            try
            {
                if (b.pluginConfigExisted) File.WriteAllText(pluginAbs, b.pluginConfigText ?? "", new UTF8Encoding(false));
                else if (File.Exists(pluginAbs)) File.Delete(pluginAbs);
                AssetDatabase.Refresh();
            }
            catch (Exception e)
            {
                problems.Add("还原 " + b.pluginConfigPath + " 失败: " + e.Message);
            }
        }

        // 基线用完即弃：下次切换会重新记录，避免「还原后又被旧基线覆盖」
        try { File.Delete(path); } catch (Exception) { /* 删不掉只影响下一次基线记录，不阻断 */ }

        if (problems.Count == 0)
            Debug.Log("[PlatformSwitcher] 已还原 ProjectSettings 基线（" + b.capturedAt + "）");
        return problems;
    }

    // ===== 动态菜单 =====

    /// <summary>菜单项回调宿主：反射注册需要「实例方法 + 委托」，不能直接用静态闭包</summary>
    private sealed class MenuEntry
    {
        public BuildTargetKey key;

        // execute 委托：Action / MenuFunction 都是 void()
        public void OnSwitch()
        {
            Report(SwitchTo(key), "切换平台");
        }

        public void OnBuild()
        {
            BuildContext context;
            List<string> problems = PlatformBuildRunner.BuildByKey(key, out context);
            ReportBuild(key, problems, context);
        }

        /// <summary>编辑该档位在 BuildTargets.asset 里的配置（打开打包配置编辑器并定位到本档位）</summary>
        public void OnEditConfig()
        {
            BuildTargetConfigWindow.Open(key);
        }

        // validate 委托：实测 2022.3 是 Func<bool>（无参）；旧版本是 MenuFunction2 = bool(MenuCommand)。
        // 两个重载都留，FindMatchingMethod 按委托的 Invoke 签名挑能绑定的那个。
        public bool OnValidateSwitch()
        {
            return true;
        }

        public bool OnValidateSwitch(MenuCommand cmd)
        {
            return true;
        }

        public bool OnValidateEditConfig()
        {
            return true;
        }

        public bool OnValidateEditConfig(MenuCommand cmd)
        {
            return true;
        }

        public bool OnValidateBuild()
        {
            BuildTargetConfig c = BuildTargetCatalog.LoadOrDefault().Find(key);
            return c != null && c.ready;
        }

        public bool OnValidateBuild(MenuCommand cmd)
        {
            BuildTargetConfig c = BuildTargetCatalog.LoadOrDefault().Find(key);
            return c != null && c.ready;
        }
    }

    private static bool s_menuApiWarned;
    private static string s_menuAddSignature = "(未解析)";
    private static bool s_reloadHooksBound;
    private static bool s_registerScheduled;
    /// <summary>当前域注册过的动态菜单路径。静态字段在域重载后清零，所以「卸载前清理」只能靠它。</summary>
    private static readonly List<string> s_registeredPaths = new List<string>();

    /// <summary>批处理探针：-executeMethod PlatformSwitcher.ProbeMenusFromCommandLine
    /// 只解析并打印 Menu API 的实际签名与注册结果，不做任何切换/构建（用于验证反射注册是否可用）</summary>
    public static void ProbeMenusFromCommandLine()
    {
        int code = 0;
        try
        {
            Type menuType = FindEditorType("UnityEditor.Menu");
            Debug.Log("[PlatformSwitcher] Menu=" + (menuType != null ? menuType.Assembly.GetName().Name : "null"));

            // 列出所有 AddMenuItem 重载，便于版本差异时定位（探针只在需要时跑）
            if (menuType != null)
            {
                foreach (MethodInfo m in menuType.GetMethods(BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic))
                {
                    if (m.Name == "AddMenuItem" || m.Name == "RemoveMenuItem")
                        Debug.Log("[PlatformSwitcher]   " + m.Name + " " + DescribeSignature(m));
                }
            }

            RefreshMenus();
            List<string> registered = ReadRegisteredMenus();
            Debug.Log("[PlatformSwitcher] 动态菜单注册成功 " + registered.Count + " 项，签名 " + s_menuAddSignature);
            foreach (string p in registered) Debug.Log("[PlatformSwitcher]   " + p);
        }
        catch (Exception e)
        {
            Debug.LogError("[PlatformSwitcher] 动态菜单注册失败: " + e);
            code = 1;
        }
        finally
        {
            if (Application.isBatchMode) EditorApplication.Exit(code);
        }
    }

    [InitializeOnLoadMethod]
    private static void RegisterMenus()
    {
        BindReloadHooks();
        // Unity 自身也在初始化菜单（[MenuItem] 扫描 / RebuildAllMenus），在 InitializeOnLoadMethod 里同步
        // AddMenuItem 有被原生菜单填充覆盖的风险；延后一帧，等原生菜单填充完成后再注册（Unity 自己的
        // WindowLayout 也是走延迟注册）。
        if (s_registerScheduled) return;
        s_registerScheduled = true;
        EditorApplication.delayCall += RegisterMenusDeferred;
    }

    private static void RegisterMenusDeferred()
    {
        s_registerScheduled = false;
        // 反射的是 internal API，签名随 Unity 版本可能变；任何失败都降级到面板，绝不让编辑器域重载报错
        try
        {
            RefreshMenus();
            s_menuApiWarned = false; // 之前失败过、这次成功了就复位，让下次失败仍能告警
            Debug.Log("[PlatformSwitcher] 动态菜单已注册，AddMenuItem 签名: " + s_menuAddSignature);
        }
        catch (Exception e)
        {
            if (!s_menuApiWarned)
            {
                s_menuApiWarned = true;
                Debug.LogWarning("[PlatformSwitcher] 动态菜单注册失败，已降级为档位面板（Build/切换平台/9. 平台档位面板…）: " + e.Message);
            }
        }
    }

    /// <summary>
    /// 绑定域卸载前的菜单清理。原生 MenuController 会一直持有注册时传进去的委托（GCHandle），
    /// 若拖到下一个域再 RemoveMenuItem，Unity 释放旧域句柄时会报
    /// "Release of invalid GC handle. The handle is from a previous domain. The release operation is skipped."。
    /// 所以必须在当前域卸载前自己把注册过的菜单摘掉。
    /// </summary>
    private static void BindReloadHooks()
    {
        if (s_reloadHooksBound) return;
        s_reloadHooksBound = true;
        AssemblyReloadEvents.beforeAssemblyReload += OnBeforeAssemblyReload;
    }

    private static void OnBeforeAssemblyReload()
    {
        // 只在确实注册过时清理并改写 menus.txt：避免每次重载都无谓写盘
        if (s_registeredPaths.Count == 0) return;
        RemoveMenus(s_registeredPaths);
        s_registeredPaths.Clear();
        // menus.txt 清空：表示上一个域已自行清理干净，下一个域启动时无需再补删（补删会触发跨域句柄告警）
        WriteRegisteredMenus(new List<string>());
    }

    /// <summary>按路径逐条 RemoveMenuItem；删不掉只影响菜单去重，不阻断</summary>
    private static void RemoveMenus(List<string> paths)
    {
        if (paths == null || paths.Count == 0) return;
        Type menuType = FindEditorType("UnityEditor.Menu");
        if (menuType == null) return;
        MethodInfo remove = FindRemoveMenuItem(menuType);
        if (remove == null) return;
        foreach (string p in paths)
        {
            if (string.IsNullOrEmpty(p)) continue;
            try { remove.Invoke(null, new object[] { p }); } catch (Exception) { /* 删不掉只影响菜单去重 */ }
        }
    }

    /// <summary>
    /// 按当前 BuildTargets.asset 重新生成「Build/切换平台/&lt;档位&gt;」「Build/构建出包/&lt;档位&gt;」
    /// 与「Build/打包配置/&lt;档位&gt;」子菜单；可重复调用。菜单按「操作分类」组织：
    /// 切换平台 / 构建出包 / 渠道工具 / 校验检查 / 环境配置 / 产物归档 / 打包配置。
    /// 优先级分段：切换平台 100~999、构建出包 1000~1999、渠道工具 2000~2999、
    /// 校验检查 3000~3999、环境配置 4000~4999、产物归档 5000~5999、打包配置 6000~6999。
    /// </summary>
    public static void RefreshMenus()
    {
        // Unity 2021+ 把 UnityEditor 拆成多个模块程序集，Menu 未必与 EditorWindow 同程序集，
        // 所以跨所有已加载程序集找，而不是只查 typeof(EditorWindow).Assembly。
        Type menuType = FindEditorType("UnityEditor.Menu");
        if (menuType == null) throw new Exception("找不到 UnityEditor.Menu");

        // 不按全名找 MenuFunction / MenuFunction2（实测 2022.3 的 AddMenuItem 用的就是 Action / Func<bool>），
        // 而是挑出「含 1 个 string + 1 个 int + 2 个委托」的 AddMenuItem 重载，参数按类型逐个填。
        MethodInfo add = FindAddMenuItem(menuType);
        if (add == null) throw new Exception("找不到可用的 Menu.AddMenuItem 重载（含 string + int + 2 个委托）");
        s_menuAddSignature = DescribeSignature(add);

        // RemoveMenuItem 的重载在各版本间不一致，按参数个数宽松匹配，找不到就放弃去重
        MethodInfo remove = FindRemoveMenuItem(menuType);

        // 同一域内重复刷新（面板「刷新动态菜单」按钮）：先摘掉本域上一次注册的路径再重注册，避免重复项。
        // 本域委托句柄有效，RemoveMenuItem 不会触发跨域 GC handle 告警。
        if (s_registeredPaths.Count > 0)
        {
            RemoveMenus(s_registeredPaths);
            s_registeredPaths.Clear();
            WriteRegisteredMenus(new List<string>());
        }

        // 正常情况下上一个域已在 beforeAssemblyReload 里自行清理干净（menus.txt 为空）。
        // 只有编辑器异常退出/域卸载没走到钩子时，menus.txt 里才会残留旧路径；
        // 此时清理会释放上一个域的委托句柄并打一条 Unity 的 "Release of invalid GC handle ... previous domain"，
        // 属一次性历史残留：清完后 menus.txt 写空，下次域重载不再出现。
        if (remove != null)
        {
            List<string> stale = ReadRegisteredMenus();
            if (stale.Count > 0) RemoveMenus(stale);
        }

        List<string> registered = s_registeredPaths;
        List<BuildTargetConfig> targets = BuildTargetCatalog.LoadOrDefault().targets;
        if (targets != null)
        {
            int index = 0;
            foreach (BuildTargetConfig c in targets)
            {
                if (c == null || c.targetKey == BuildTargetKey.None) continue;
                index++;
                string label = index + ". " + (string.IsNullOrEmpty(c.displayName) ? c.targetKey.ToString() : c.displayName);

                MenuEntry entry = new MenuEntry();
                entry.key = c.targetKey;
                AddMenuItem(add, entry, "OnSwitch", "OnValidateSwitch",
                            "Build/切换平台/" + label, 200 + index, registered);
                AddMenuItem(add, entry, "OnBuild", "OnValidateBuild",
                            "Build/构建出包/" + label, 1200 + index, registered);
                AddMenuItem(add, entry, "OnEditConfig", "OnValidateEditConfig",
                            "Build/打包配置/" + label, 6100 + index, registered);
            }
        }

        WriteRegisteredMenus(registered);
    }

    /// <summary>按参数类型逐个填 AddMenuItem 的实参，兼容 4 参与 6 参重载</summary>
    private static void AddMenuItem(MethodInfo add, MenuEntry entry,
                                    string callbackName, string validateName, string path, int priority,
                                    List<string> registered)
    {
        ParameterInfo[] ps = add.GetParameters();
        object[] args = new object[ps.Length];
        bool pathFilled = false;
        int delegateIndex = 0;

        for (int i = 0; i < ps.Length; i++)
        {
            Type t = ps[i].ParameterType;
            if (t == typeof(string))
            {
                // 第一个 string 是菜单路径，其余（shortcut 之类）留空
                args[i] = pathFilled ? null : path;
                pathFilled = true;
            }
            else if (t == typeof(bool))
            {
                args[i] = false;
            }
            else if (t == typeof(int))
            {
                args[i] = priority;
            }
            else if (typeof(Delegate).IsAssignableFrom(t))
            {
                // 约定：先出现的委托是 execute，后出现的是 validate
                string methodName = delegateIndex == 0 ? callbackName : validateName;
                delegateIndex++;
                MethodInfo target = FindMatchingMethod(typeof(MenuEntry), methodName, t);
                args[i] = target != null ? Delegate.CreateDelegate(t, entry, target) : null;
            }
            else
            {
                args[i] = t.IsValueType ? Activator.CreateInstance(t) : null;
            }
        }

        if (delegateIndex == 0) throw new Exception("AddMenuItem 没有委托参数，无法绑定回调: " + DescribeSignature(add));
        add.Invoke(null, args);
        registered.Add(path);
    }

    /// <summary>按委托的 Invoke 签名（参数个数与类型 + 返回类型）在 type 上找同名的可绑定方法</summary>
    private static MethodInfo FindMatchingMethod(Type type, string name, Type delegateType)
    {
        MethodInfo invoke = delegateType.GetMethod("Invoke");
        if (invoke == null) return null;
        ParameterInfo[] wantParams = invoke.GetParameters();

        foreach (MethodInfo m in type.GetMethods(BindingFlags.Instance | BindingFlags.Public))
        {
            if (m.Name != name) continue;
            if (m.ReturnType != invoke.ReturnType) continue;
            ParameterInfo[] ps = m.GetParameters();
            if (ps.Length != wantParams.Length) continue;
            bool match = true;
            for (int i = 0; i < ps.Length; i++)
            {
                if (ps[i].ParameterType != wantParams[i].ParameterType) { match = false; break; }
            }
            if (match) return m;
        }
        return null;
    }

    private static string DescribeSignature(MethodInfo m)
    {
        ParameterInfo[] ps = m.GetParameters();
        string[] parts = new string[ps.Length];
        for (int i = 0; i < ps.Length; i++) parts[i] = ps[i].ParameterType.Name + " " + ps[i].Name;
        return m.Name + "(" + string.Join(", ", parts) + ")";
    }

    private static Type FindEditorType(string fullName)
    {
        foreach (Assembly asm in AppDomain.CurrentDomain.GetAssemblies())
        {
            try
            {
                Type t = asm.GetType(fullName, false);
                if (t != null) return t;
            }
            catch (Exception) { /* 动态程序集可能抛，忽略继续找 */ }
        }
        return null;
    }

    private static MethodInfo FindAddMenuItem(Type menuType)
    {
        foreach (MethodInfo m in menuType.GetMethods(BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic))
        {
            if (m.Name != "AddMenuItem") continue;
            ParameterInfo[] ps = m.GetParameters();
            int strings = 0, ints = 0, delegates = 0;
            foreach (ParameterInfo p in ps)
            {
                Type t = p.ParameterType;
                if (t == typeof(string)) strings++;
                else if (t == typeof(int)) ints++;
                else if (typeof(Delegate).IsAssignableFrom(t)) delegates++;
            }
            // 实测 2022.3：AddMenuItem(string name, string shortcut, bool @checked, int priority, Action, Func<bool>)
            // 旧版本：AddMenuItem(string, MenuFunction, MenuFunction2, int)
            if (strings >= 1 && ints == 1 && delegates == 2) return m;
        }
        return null;
    }

    private static MethodInfo FindRemoveMenuItem(Type menuType)
    {
        foreach (MethodInfo m in menuType.GetMethods(BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic))
        {
            if (m.Name != "RemoveMenuItem") continue;
            ParameterInfo[] ps = m.GetParameters();
            if (ps.Length == 1 && ps[0].ParameterType == typeof(string)) return m;
        }
        return null;
    }

    private static List<string> ReadRegisteredMenus()
    {
        List<string> result = new List<string>();
        string path = Absolute(MenuFile);
        if (!File.Exists(path)) return result;
        try
        {
            foreach (string line in File.ReadAllLines(path, Encoding.UTF8))
            {
                if (!string.IsNullOrEmpty(line)) result.Add(line);
            }
        }
        catch (Exception) { /* 读不到就当没有旧菜单 */ }
        return result;
    }

    private static void WriteRegisteredMenus(List<string> paths)
    {
        try
        {
            Directory.CreateDirectory(Absolute(StateDir));
            File.WriteAllLines(Absolute(MenuFile), paths.ToArray(), new UTF8Encoding(false));
        }
        catch (Exception) { /* 记不下来只影响下一次清理旧菜单 */ }
    }

    // ===== 批处理入口 =====

    /// <summary>
    /// 批处理入口：-executeMethod PlatformSwitcher.SwitchFromCommandLine -buildTargetKey &lt;key&gt;
    /// 与菜单/面板调用的是同一个 SwitchTo，因此「脚本切换」与「菜单切换」效果完全一致。
    /// 批处理下不弹窗（EditorUtility.DisplayDialog 在 batchmode 会卡住），结果全部打到日志并用退出码表达。
    /// </summary>
    public static void SwitchFromCommandLine()
    {
        int code = 0;
        try
        {
            string keyArg = GetArgValue("-buildTargetKey");
            if (string.IsNullOrEmpty(keyArg))
            {
                Debug.LogError("[PlatformSwitcher] 缺少 -buildTargetKey（可用: " +
                               string.Join(", ", KnownKeyNames().ToArray()) + "）");
                code = 1;
                return;
            }

            SwitchResult r = SwitchTo(keyArg);
            string text = r.ToText();
            if (r.Ok)
            {
                Debug.Log("[PlatformSwitcher] 切换成功:\n" + text);
            }
            else
            {
                Debug.LogError("[PlatformSwitcher] 切换失败:\n" + text);
                code = 1;
            }
        }
        catch (Exception e)
        {
            Debug.LogError("[PlatformSwitcher] 切换异常: " + e);
            code = 1;
        }
        finally
        {
            if (Application.isBatchMode) EditorApplication.Exit(code);
        }
    }

    private static string GetArgValue(string name)
    {
        string[] args = Environment.GetCommandLineArgs();
        for (int i = 0; i < args.Length - 1; i++)
        {
            if (string.Equals(args[i], name, StringComparison.Ordinal)) return args[i + 1];
        }
        return null;
    }

    // ===== 菜单入口 =====

    /// <summary>切回默认档位（Windows 官方独立客户端）。与动态菜单里的「切换平台」走同一个 SwitchTo。</summary>
    [MenuItem("Build/切换平台/0. 切回默认档位（Windows）", false, 100)]
    public static void MenuSwitchDefault()
    {
        Report(SwitchTo(BuildTargetCatalog.DefaultKey), "切回默认档位");
    }

    [MenuItem("Build/切换平台/9. 平台档位面板…", false, 900)]
    public static void MenuOpenPanel()
    {
        PlatformSwitchWindow.Open();
    }

    // ===== 调试签名开关（显式 opt-in，默认关闭；仅 android_official 生效） =====
    // 仅测试用：打开后构建 Android 官方包走 Unity 调试 keystore，不要求发布 keystore / 密码环境变量。
    // 菜单勾选状态即 PlatformBuildRunner.DebugSigningEnabled（SessionState，跨域重载存活，关闭/重启编辑器后回到关闭）。
    private const string DebugSigningMenuPath = "Build/环境配置/4. 调试签名（仅测试，Android 官方包）";

    [MenuItem(DebugSigningMenuPath, false, 4130)]
    public static void MenuToggleDebugSigning()
    {
        PlatformBuildRunner.DebugSigningEnabled = !PlatformBuildRunner.DebugSigningEnabled;
        Menu.SetChecked(DebugSigningMenuPath, PlatformBuildRunner.DebugSigningEnabled);
        if (PlatformBuildRunner.DebugSigningEnabled)
        {
            Debug.LogWarning("[PlatformSwitcher] 已开启调试签名：仅 android_official 构建生效，产物用 Unity 调试 keystore 签名（仅测试，不可上架）");
        }
        else
        {
            Debug.Log("[PlatformSwitcher] 已关闭调试签名：Android 官方包恢复要求发布 keystore + 环境变量密码");
        }
        EditorUtility.DisplayDialog("调试签名",
            PlatformBuildRunner.DebugSigningEnabled
                ? "已开启调试签名。\n\n仅对 Android 官方包（android_official）生效：构建时使用 Unity 调试 keystore 签名，" +
                  "不读取发布 keystore / 密码环境变量；产物名带 -debug 后缀，build-manifest.json 记 signingMode=debug。\n\n" +
                  "仅测试用，不可上架、不可覆盖安装发布包。"
                : "已关闭调试签名。\n\nAndroid 官方包恢复默认口径：必须配置发布 keystore + 环境变量密码。",
            "确定");
    }

    [MenuItem(DebugSigningMenuPath, true)]
    public static bool MenuValidateToggleDebugSigning()
    {
        Menu.SetChecked(DebugSigningMenuPath, PlatformBuildRunner.DebugSigningEnabled);
        return true;
    }

    [MenuItem("Build/环境配置/1. 还原 ProjectSettings 基线", false, 4100)]
    public static void MenuRestoreBaseline()
    {
        List<string> problems = RestoreBaseline();
        if (problems.Count > 0)
        {
            Debug.LogError("[PlatformSwitcher] 还原基线失败:\n- " + string.Join("\n- ", problems.ToArray()));
            EditorUtility.DisplayDialog("还原失败", string.Join("\n", problems.ToArray()), "确定");
            return;
        }
        EditorUtility.DisplayDialog("已还原",
            "ProjectSettings 与平台插件配置已还原到第一次切换前的状态。\n\n" +
            "注意：活动构建目标没有还原（切目标需要 Build Support 模块，且与宏是两件事）。", "确定");
    }

    /// <summary>把切换结果打到 Console 并弹窗；供动态菜单与面板共用</summary>
    public static void Report(SwitchResult r, string title)
    {
        string text = r.ToText();
        if (r.Ok)
        {
            Debug.Log("[PlatformSwitcher] " + title + " 成功: " + text.Replace("\n", " | "));
            EditorUtility.DisplayDialog(title + "完成", text, "确定");
        }
        else
        {
            Debug.LogError("[PlatformSwitcher] " + title + " 失败:\n" + text);
            EditorUtility.DisplayDialog(title + "失败", text, "确定");
        }
    }

    public static void ReportBuild(BuildTargetKey key, List<string> problems, BuildContext context)
    {
        if (problems.Count > 0)
        {
            Debug.LogError("[PlatformSwitcher] 构建 " + key + " 失败:\n- " + string.Join("\n- ", problems.ToArray()));
            EditorUtility.DisplayDialog("构建失败", string.Join("\n", problems.ToArray()), "确定");
            return;
        }
        string manifest = context != null ? context.ManifestPath : "";
        string messages = context != null && context.Messages.Count > 0
            ? "\n\n" + string.Join("\n", context.Messages.ToArray())
            : "";
        Debug.Log("[PlatformSwitcher] 构建 " + key + " 完成: " + manifest);
        EditorUtility.DisplayDialog("构建完成", key + " 构建完成\n" + manifest + messages, "确定");
    }

    // ===== 工具 =====

    private static void WriteJson(string projectRelative, string json)
    {
        try
        {
            string abs = Absolute(projectRelative);
            Directory.CreateDirectory(Path.GetDirectoryName(abs));
            File.WriteAllText(abs, json, new UTF8Encoding(false));
        }
        catch (Exception e)
        {
            Debug.LogWarning("[PlatformSwitcher] 写状态文件失败 " + projectRelative + ": " + e.Message);
        }
    }

    private static bool TryParseKey(string arg, out BuildTargetKey key)
    {
        key = BuildTargetKey.None;
        if (string.IsNullOrEmpty(arg)) return false;
        string want = Normalize(arg);
        foreach (BuildTargetKey k in Enum.GetValues(typeof(BuildTargetKey)))
        {
            if (k == BuildTargetKey.None) continue;
            if (Normalize(k.ToString()) == want) { key = k; return true; }
        }
        return false;
    }

    private static List<string> KnownKeyNames()
    {
        List<string> names = new List<string>();
        foreach (BuildTargetKey k in Enum.GetValues(typeof(BuildTargetKey)))
        {
            if (k != BuildTargetKey.None) names.Add(k.ToString());
        }
        return names;
    }

    /// <summary>与 Runner / 查询器同口径：taptap_minigame / TapTapMiniGame / tap-tap-minigame 视为同一个</summary>
    private static string Normalize(string s)
    {
        StringBuilder sb = new StringBuilder();
        foreach (char c in (s ?? "").ToLowerInvariant())
        {
            if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) sb.Append(c);
        }
        return sb.ToString();
    }
}
#endif
