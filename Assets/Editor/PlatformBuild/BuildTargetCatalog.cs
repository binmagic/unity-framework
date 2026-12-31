/**
 * [INPUT]: 依赖 BuildTargetConfig（单档位数据模型）与 UnityEditor/UnityEngine
 * [OUTPUT]: 对外提供 BuildTargetCatalog(ScriptableObject)：LoadOrDefault() / Find(key) / CreateDefaultCatalog() / SaveDefaultCatalog()
 * [POS]: 配置驱动打包的单一配置源资产（Assets/Editor/PlatformBuild/BuildTargets.asset），由 PlatformBuildRunner 读取
 *        档位数量不写死：新增平台只在这里加一条默认配置 + 在 BuildTargets.asset 加一条记录
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System.Collections.Generic;
using UnityEditor;
using UnityEngine;

[CreateAssetMenu(menuName = "MiniGame/Build Targets", fileName = "BuildTargets")]
public sealed class BuildTargetCatalog : ScriptableObject
{
    public const string DefaultAssetPath = "Assets/Editor/PlatformBuild/BuildTargets.asset";

    /// <summary>
    /// 默认档位 = Windows 官方独立客户端：工程默认停在 Windows 平台（无第三方平台 SDK 的原生包），
    /// 小游戏 / 移动端档位都要显式切换。菜单 3 / 4 与批处理缺省都走这一档。
    /// </summary>
    public const BuildTargetKey DefaultKey = BuildTargetKey.WindowsOfficial;

    public List<BuildTargetConfig> targets = new List<BuildTargetConfig>();

    public BuildTargetConfig Find(BuildTargetKey key)
    {
        if (targets == null) return null;
        foreach (BuildTargetConfig c in targets)
        {
            if (c != null && c.targetKey == key) return c;
        }
        return null;
    }

    /// <summary>优先读工程内配置资产；不存在时返回内存默认档位（不写盘）</summary>
    public static BuildTargetCatalog LoadOrDefault()
    {
        BuildTargetCatalog asset = AssetDatabase.LoadAssetAtPath<BuildTargetCatalog>(DefaultAssetPath);
        return asset != null ? asset : CreateDefaultCatalog();
    }

    /// <summary>按 Docs/platform_build_config_design.md §3.3 构造初始档位配置</summary>
    public static BuildTargetCatalog CreateDefaultCatalog()
    {
        BuildTargetCatalog catalog = CreateInstance<BuildTargetCatalog>();
        catalog.targets = new List<BuildTargetConfig>();

        // 1. Android 官方包（无第三方平台 SDK 的原生 APK）
        // 边界：TapTap 平台游戏（taptap_app，Android+iOS 双端 + TapSDK）不是本档位，需另建档位与集合。
        // 已就绪：正式包名 com.readygo.lm、发布 keystore（复用 D:/Unity Projects/LastZ/readygo_lm.keystore，alias survival，
        // 密码走环境变量 UNITY_ANDROID_KEYSTORE_PASS / UNITY_ANDROID_KEYALIAS_PASS，不进配置资产）；
        // 本机 Unity 2022.3.62f3c1 已安装 Android Build Support（Android SDK / NDK 23.1.7779620 / OpenJDK / il2cpp 变体）。
        // 后端 / 架构：IL2CPP + ARM64（ProjectSettings.asset 的 scriptingBackend.Android=1、AndroidTargetArchitectures=2）。
        BuildTargetConfig android = NewConfig(
            BuildTargetKey.AndroidOfficial, RuntimeKind.Android, ClientForm.APK, DistributionChannel.Official,
            "Android 官方包", "Android", "base", "", true, "");
        android.appVersion = "0.1.0";
        android.outputDir = "../AndroidBuild";
        android.bundleId = "com.readygo.lm";
        android.androidKeystoreName = "D:/Unity Projects/LastZ/readygo_lm.keystore";
        android.androidKeyaliasName = "survival";
        catalog.targets.Add(android);

        // 2. iOS 官方包
        BuildTargetConfig ios = NewConfig(
            BuildTargetKey.IOSOfficial, RuntimeKind.IOS, ClientForm.IPA, DistributionChannel.Official,
            "iOS 官方包", "iOS", "base", "", false,
            "缺 Bundle ID / Apple 签名 / 原生构建器");
        ios.appVersion = "0.1.0";
        catalog.targets.Add(ios);

        // 3. TapTap 平台游戏（原生 APK/IPA 上架 TapTap 渠道）
        BuildTargetConfig tapTapApp = NewConfig(
            BuildTargetKey.TapTapApp, RuntimeKind.Android, ClientForm.APK, DistributionChannel.TapTap,
            "TapTap 平台游戏（原生包）", "Android+iOS", "taptap_app", "TAPTAP_APP", false,
            "需另接 TapSDK Unity 插件、核实渠道 AppID、原生签名与渠道参数");
        // appId 留空：TapTap 平台游戏是独立商店实体，不能沿用小游戏 AppID；
        // Runner 会拦截与小游戏相同的 appId。核实后用 taptap-cli identity list-games 填入
        tapTapApp.appId = "";
        tapTapApp.appVersion = "0.1.0";
        catalog.targets.Add(tapTapApp);

        // 4. 微信小游戏
        BuildTargetConfig wechat = NewConfig(
            BuildTargetKey.WeChatMiniGame, RuntimeKind.WeChatMiniGame, ClientForm.MiniGame, DistributionChannel.WeChat,
            "微信小游戏", "WebGL", "wechat", "WECHAT_MINIGAME;MINIGAME", false,
            "P0: WebGL 基线缺自定义 XLua C 扩展源码；WeChatMiniGameBuilder 需改走官方转换工具");
        catalog.targets.Add(wechat);

        // 5. 抖音小游戏
        BuildTargetConfig douyin = NewConfig(
            BuildTargetKey.DouyinMiniGame, RuntimeKind.DouyinMiniGame, ClientForm.MiniGame, DistributionChannel.Douyin,
            "抖音小游戏", "WebGL", "douyin", "DOUYIN_MINIGAME;MINIGAME", false,
            "TTSDK/BGDT (.unitypackage) 未安装；P0: WebGL 基线链接失败");
        catalog.targets.Add(douyin);

        // 6. TapTap 小游戏（第一档，已打通）
        BuildTargetConfig tapTapMini = NewConfig(
            BuildTargetKey.TapTapMiniGame, RuntimeKind.TapTapMiniGame, ClientForm.MiniGame, DistributionChannel.TapTap,
            "TapTap 小游戏", "WebGL", "taptap", "TAPTAP_MINIGAME;MINIGAME", true, "");
        tapTapMini.appId = "1224861";
        tapTapMini.developerId = "583342";
        tapTapMini.appVersion = "0.1.0";
        tapTapMini.orientation = 0;
        tapTapMini.outputDir = "../TapTapBuild";
        tapTapMini.uploadScript = "Tools/taptap_upload.sh";
        tapTapMini.taptapAssetLoadType = 1;
        tapTapMini.taptapMemorySize = 496;
        tapTapMini.taptapCompressDataPackage = false;
        tapTapMini.taptapDevelopBuild = false;
        tapTapMini.taptapScriptDebugging = false;
        catalog.targets.Add(tapTapMini);

        // 7. 4399 小游戏（只做架构）
        BuildTargetConfig mini4399 = NewConfig(
            BuildTargetKey.MiniGame4399, RuntimeKind.MiniGame4399, ClientForm.MiniGame, DistributionChannel.MiniGame4399,
            "4399 小游戏", "WebGL", "4399", "MINIGAME_4399;MINIGAME", false,
            "按当前口径只做架构，不拿 DHMiniSDK 文件；P0: WebGL 基线链接失败");
        catalog.targets.Add(mini4399);

        // 8. Windows 官方独立客户端（无第三方平台 SDK 的原生 .exe + *_Data）
        // 边界：TapTap PC 渠道版、TapTap 小游戏跑在 PC 浏览器，都不是本档位，需另建档位与集合。
        // 首期不注入 Windows 专属宏：Standalone 组沿用工程现有宏，避免与 WebGL/移动端宏互相污染。
        BuildTargetConfig windows = NewConfig(
            BuildTargetKey.WindowsOfficial, RuntimeKind.StandaloneWindows, ClientForm.Executable, DistributionChannel.Official,
            "Windows 官方独立客户端", "StandaloneWindows64", "base", "", true, "");
        windows.appVersion = "0.1.0";
        windows.outputDir = "../WindowsBuild";
        // 桌面 PlayerSettings 纳入档位配置：取值与工程现状一致（1920x1080 / FullScreenWindow /
        // 不可缩放 / 不后台运行 / 允许切全屏），所以「纳入管理」不改变现有出包行为。
        // 图标留空 = 不改图标（沿用工程现状 / Unity 默认图标）。
        windows.standaloneApplyPlayerSettings = true;
        windows.standaloneScreenWidth = 1920;
        windows.standaloneScreenHeight = 1080;
        windows.standaloneFullScreenMode = FullScreenMode.FullScreenWindow;
        windows.standaloneResizableWindow = false;
        windows.standaloneRunInBackground = false;
        windows.standaloneAllowFullscreenSwitch = true;
        catalog.targets.Add(windows);

        // 9. 自有服务器纯 H5 网页（无第三方平台 SDK 的 WebGL 独立网页包）
        // 与 4~7 的小游戏档位并存：defineSymbols 只写 WEBGL_H5，切到本档位时
        // ApplySettings 会剔除所有小游戏互斥宏（含 MINIGAME），运行时装配 PlatformWebGLH5 受控降级。
        // 产物是 index.html + Build/ + StreamingAssets/AssetBundles，可直接部署静态服务器 / CDN。
        BuildTargetConfig h5 = NewConfig(
            BuildTargetKey.WebGLH5, RuntimeKind.WebGLH5, ClientForm.WebPage, DistributionChannel.Official,
            "H5 网页版（自有服务器）", "WebGL", "base", "WEBGL_H5", true, "");
        h5.appVersion = "0.1.0";
        h5.outputDir = "../H5Build";
        catalog.targets.Add(h5);

        return catalog;
    }

    /// <summary>生成并保存 BuildTargets.asset（已存在则只校验不覆盖）</summary>
    public static BuildTargetCatalog SaveDefaultCatalog()
    {
        BuildTargetCatalog existing = AssetDatabase.LoadAssetAtPath<BuildTargetCatalog>(DefaultAssetPath);
        if (existing != null)
        {
            Debug.Log("[BuildTargetCatalog] 资产已存在，跳过生成: " + DefaultAssetPath);
            return existing;
        }

        BuildTargetCatalog catalog = CreateDefaultCatalog();
        AssetDatabase.CreateAsset(catalog, DefaultAssetPath);
        AssetDatabase.SaveAssets();
        AssetDatabase.Refresh();
        Debug.Log("[BuildTargetCatalog] 已生成 " + catalog.targets.Count + " 档位配置资产: " + DefaultAssetPath);
        return catalog;
    }

    private static BuildTargetConfig NewConfig(
        BuildTargetKey key, RuntimeKind runtime, ClientForm form, DistributionChannel channel,
        string displayName, string buildTargetName, string packageSet, string defines,
        bool ready, string blockers)
    {
        BuildTargetConfig c = new BuildTargetConfig();
        c.targetKey = key;
        c.runtimeKind = runtime;
        c.clientForm = form;
        c.distributionChannel = channel;
        c.displayName = displayName;
        c.ready = ready;
        c.blockers = blockers ?? "";
        c.buildTargetName = buildTargetName;
        c.packageSet = packageSet;
        c.defineSymbols = defines ?? "";
        c.appVersion = "0.1.0";
        c.orientation = 0;
        return c;
    }
}
#endif
