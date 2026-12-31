/**
 * [INPUT]: 依赖 UnityEngine/UnityEditor；字段语义对齐 Docs/platform_build_config_design.md §3 与 minigame_plan.md §1.1；
 *          4399 段字段名对齐官方 dh-mini-sdk-for-4399-2.0.1.d.ts 的 Options（docs.open.17m3.com/v2/client/4399minigame/init.html）
 * [OUTPUT]: 对外提供 BuildTargetKey / RuntimeKind / ClientForm / DistributionChannel 枚举与 BuildTargetConfig（单档位配置条目）
 *          + ToTapTapBuildInfo() / ToMiniGame4399BuildInfo()
 * [POS]: 配置驱动打包的单一档位数据模型，由 BuildTargetCatalog 持有，供 PlatformBuildRunner 与各 IBuildStep 读取；不含任何密钥
 *        档位数不写死：新增档位只追加枚举值 + 配置条目，禁止改动已有枚举数值（资产按数值序列化）
 *        webgl_h5 = 无第三方平台 SDK 的自有服务器纯 H5 网页（index.html + Build/ + StreamingAssets/），
 *        与各类 WebGL 小游戏档位并存：靠 WEBGL_H5 宏与互斥宏剔除隔离，互不污染
 *        桌面（Standalone）PlayerSettings 也在这里：standaloneApplyPlayerSettings 为 false 时完全不碰工程现状，
 *        为 true 时切换（持久）与构建（临时 + 快照还原）都按档位覆盖分辨率 / 全屏 / 窗口 / 后台运行 / 图标
 *        移动端同理：orientation / appVersion / iosTeamId / androidKeystoreName / androidKeyaliasName 都会落到 PlayerSettings，
 *        签名密码只从环境变量读（UNITY_ANDROID_KEYSTORE_PASS / UNITY_ANDROID_KEYALIAS_PASS），绝不写进本资产
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
#pragma warning disable 0618 // 兼容旧 TapTapBuildInfo 类型映射
using System;
using System.Collections.Generic;
using UnityEditor;
using UnityEngine;

public enum BuildTargetKey
{
    None = 0,
    AndroidOfficial = 1,
    IOSOfficial = 2,
    TapTapApp = 3,
    WeChatMiniGame = 4,
    DouyinMiniGame = 5,
    TapTapMiniGame = 6,
    MiniGame4399 = 7,
    // 第 8 档：无第三方平台 SDK 的 Windows 原生独立客户端（.exe + *_Data）。
    // 第 9 档：无第三方平台 SDK 的自有服务器纯 H5 网页（index.html + Build/ + StreamingAssets/）。
    // 只允许追加新值：BuildTargets.asset 按数值序列化，改已有值会让配置资产错位。
    WindowsOfficial = 8,
    WebGLH5 = 9,
}

public enum RuntimeKind
{
    Editor = 0,
    Android = 1,
    IOS = 2,
    WeChatMiniGame = 10,
    DouyinMiniGame = 11,
    TapTapMiniGame = 12,
    MiniGame4399 = 13,
    StandaloneWindows = 20,
    /// <summary>纯浏览器 WebGL（自有服务器 H5，非任何小游戏容器）</summary>
    WebGLH5 = 21,
}

public enum ClientForm
{
    MiniGame = 0,
    APK = 1,
    IPA = 2,
    /// <summary>桌面可执行文件（Windows .exe + *_Data 目录）</summary>
    Executable = 3,
    /// <summary>纯网页目录（index.html + Build/ + StreamingAssets/，可直接部署静态服务器）</summary>
    WebPage = 4,
}

public enum DistributionChannel
{
    Official = 0,
    WeChat = 1,
    Douyin = 2,
    TapTap = 3,
    MiniGame4399 = 4,
}

/// <summary>单个构建档位配置；字段定义见 Docs/platform_build_config_design.md §3.2</summary>
[Serializable]
public sealed class BuildTargetConfig
{
    /// <summary>
    /// WebGL 平台族（TapTap / 微信 / 抖音 / 4399 四类小游戏 + 自有服务器纯 H5）平级互斥的专属宏。
    /// 切平台（PlatformBuildRunner.ApplySettings）与打包（EnsureBuildableNow）共用这一份事实源：
    /// 任一 WebGL 档位只允许带自己的专属宏（小游戏另带通用 MINIGAME），其它平台宏一律剔除。
    /// </summary>
    public static readonly string[] WebGLPlatformDefines =
    {
        "TAPTAP_MINIGAME", "WECHAT_MINIGAME", "DOUYIN_MINIGAME", "MINIGAME_4399", "WEBGL_H5",
    };

    /// <summary>WebGL 平台族档位 → 专属宏（四类小游戏与 webgl_h5 一一对应、平级）</summary>
    public static string WebGLPlatformDefineFor(BuildTargetKey key)
    {
        switch (key)
        {
            case BuildTargetKey.TapTapMiniGame: return "TAPTAP_MINIGAME";
            case BuildTargetKey.WeChatMiniGame: return "WECHAT_MINIGAME";
            case BuildTargetKey.DouyinMiniGame: return "DOUYIN_MINIGAME";
            case BuildTargetKey.MiniGame4399: return "MINIGAME_4399";
            case BuildTargetKey.WebGLH5: return "WEBGL_H5";
            default: return null;
        }
    }

    [Header("身份")]
    public BuildTargetKey targetKey = BuildTargetKey.None;
    public RuntimeKind runtimeKind = RuntimeKind.Editor;
    public ClientForm clientForm = ClientForm.MiniGame;
    public DistributionChannel distributionChannel = DistributionChannel.Official;
    public string displayName = "";

    [Tooltip("true = 具备真实出包条件；false 时 Runner 只做预检并输出 blockers")]
    public bool ready = false;
    [Tooltip("未就绪原因（P0 / 缺 SDK / 缺签名等）")]
    public string blockers = "";

    [Header("构建")]
    [Tooltip("WebGL / Android / iOS / Android+iOS（后者表示双端渠道档位）/ StandaloneWindows64 / StandaloneWindows")]
    public string buildTargetName = "WebGL";
    [Tooltip("base / wechat / douyin / taptap / 4399 / taptap_app（Windows 官方独立客户端用 base）")]
    public string packageSet = "base";
    [Tooltip("分号分隔，追加到目标 BuildTargetGroup 现有宏（幂等）")]
    public string defineSymbols = "";
    public string appId = "";
    public string developerId = "";
    [Tooltip("三段版本号 x.y.z；会写进 PlayerSettings.bundleVersion（切换持久 / 构建临时）")]
    public string appVersion = "0.1.0";
    public string bundleId = "";
    public string productName = "";
    [Tooltip("0 = 竖屏 / 1 = 横屏；Android / iOS 档位会写进 PlayerSettings.defaultInterfaceOrientation")]
    public int orientation = 0;
    [Tooltip("输出目录（相对工程根或绝对路径）")]
    public string outputDir = "";
    [Tooltip("上传脚本路径（Runner 只记录，不自动执行真实上传）")]
    public string uploadScript = "";
    [Tooltip("切到本档位后自动执行的平台钩子脚本（相对工程根）。留空则按约定找 Tools/platform_hooks/<TargetKey>.py；" +
             "钩子只做该平台特有的收尾，失败只告警不回滚切换")]
    public string postSwitchScript = "";

    [Header("TapTap 小游戏专属（映射到 TapTapBuildInfo / MiniGameConfig.asset）")]
    [Tooltip("0 = CDN / 1 = 小游戏包内")]
    public int taptapAssetLoadType = 1;
    public string taptapCdn = "";
    [Tooltip("预分配堆 MB，必须 > 0 且 < 1024")]
    public int taptapMemorySize = 496;
    public bool taptapCompressDataPackage = false;
    public string taptapBuildDescription = "";
    public bool taptapDevelopBuild = false;
    public bool taptapScriptDebugging = false;

    [Header("原生专属")]
    [Tooltip("Android keystore 路径（相对工程根或绝对路径）。留空 = 不动工程现状；" +
             "填写后切换/构建都会写 PlayerSettings.Android.keystoreName 并打开 useCustomKeystore")]
    public string androidKeystoreName = "";
    [Tooltip("Android keyalias 名。与 androidKeystoreName 成对使用；只填 alias 不填 keystore 会被校验拒绝")]
    public string androidKeyaliasName = "";
    [Tooltip("Android 原生 SDK（com.sdkmanager.SdkListener）注入口径：true = 正式包，SDK 由外部构建注入，" +
             "出包后校验 APK dex 必须含该类（缺失报错，防漏注入）；false = 测试包，运行时自动降级（PlatformAndroidStub），" +
             "出包不做 dex 校验。调试签名构建（-allowDebugSigning）一律按 false 处理")]
    public bool androidNativeSdk = false;
    [Tooltip("iOS Team ID（Apple Developer 团队 ID）。留空 = 不动工程现状")]
    public string iosTeamId = "";
    // 签名密码（keystorePass / keyaliasPass）刻意不在本资产里：配置资产会入库，写密码等于泄密。
    // 需要签名时由环境变量提供：UNITY_ANDROID_KEYSTORE_PASS / UNITY_ANDROID_KEYALIAS_PASS，
    // 只在「构建」路径读取并临时写入 PlayerSettings，构建结束由快照还原；「切换」路径不写密码。

    // ===== 4399 小游戏专属（映射到 MiniGame4399BuildInfo，字段名与官方 d.ts 的 Options 一致） =====
    // 依据：docs.open.17m3.com/v2/client/4399minigame/init.html 与 dh-mini-sdk-for-4399-2.0.1.d.ts

    [Header("4399 小游戏专属（DHMiniSDK 注入参数）")]
    [Tooltip("与产物 dh-mini-sdk-for-4399-x.x.x.js 一致的版本号；官方最新为 2.0.1（2026-11-25）")]
    public string m4399SdkVersion = "2.0.1";
    [Tooltip("4399 官方单文件 SDK（Assets 下任意位置）；构建时拷贝到 game.js 同级")]
    public UnityEngine.Object m4399SdkFile;
    [Tooltip("游戏在 4399 侧的 AppID（4399 开放平台后台获取）")]
    public string m4399GameAppId = "";
    [Tooltip("游戏在 SDK 开放平台侧的 AppID（向 SDK 开放平台索要，与 gameAppId 是两个不同实体）")]
    public string m4399AppId = "";
    [Tooltip("游戏应用包名，如 com.example.abc")]
    public string m4399PackageName = "";
    [Tooltip("游戏渠道包ID，官方默认固定 3556")]
    public int m4399Channel = 3556;
    [Tooltip("推广主渠道ID，官方默认固定 101446")]
    public int m4399MainChannel = 101446;
    [Tooltip("推广次渠道ID，官方默认固定 101447")]
    public int m4399SecondChannel = 101447;
    [Tooltip("是否开启心跳上报（开启后 SDK 每分钟发一条心跳）")]
    public bool m4399HeartbeatEnable = true;

    [Header("4399 requests 服务接口地址（由运营/发行提供，须同时加入 4399 后台 request 合法域名）")]
    public string m4399ReqLogin = "";
    public string m4399ReqPay = "";
    public string m4399ReqLog = "";
    public string m4399ReqErrorLog = "";

    // ===== 桌面（Standalone）PlayerSettings =====
    // 背景：分辨率 / 全屏 / 图标此前沿用工程现状，切换档位不会改它们（设计文档 §9.3 曾列为待办）。
    // 现在改为「按档位可覆盖」：开关为 false 时完全不动工程现状（也就无需快照），
    // 为 true 时切换（持久）与构建（临时 + 快照还原）都按这里的值写 PlayerSettings。

    [Header("桌面（Standalone）PlayerSettings")]
    [Tooltip("true = 切到本档位 / 构建本档位时按下面字段覆盖桌面 PlayerSettings；false = 完全不动（沿用工程现状）")]
    public bool standaloneApplyPlayerSettings = false;
    [Tooltip("默认窗口宽度（像素）；<= 0 表示不改这一项")]
    public int standaloneScreenWidth = 0;
    [Tooltip("默认窗口高度（像素）；<= 0 表示不改这一项")]
    public int standaloneScreenHeight = 0;
    [Tooltip("全屏模式（ExclusiveFullScreen / FullScreenWindow / MaximizedWindow / Windowed）")]
    public FullScreenMode standaloneFullScreenMode = FullScreenMode.FullScreenWindow;
    [Tooltip("窗口是否可缩放")]
    public bool standaloneResizableWindow = false;
    [Tooltip("失去焦点后是否继续运行")]
    public bool standaloneRunInBackground = false;
    [Tooltip("是否允许运行时切换全屏")]
    public bool standaloneAllowFullscreenSwitch = true;
    [Tooltip("应用图标（IconKind.Application）；留空 = 不改图标")]
    public Texture2D[] standaloneIcons = new Texture2D[0];

    /// <summary>配置合法性校验；返回全部问题（空列表 = 通过）</summary>
    public List<string> Validate()
    {
        List<string> errors = new List<string>();
        if (targetKey == BuildTargetKey.None) errors.Add("targetKey 不能为 None");
        if (string.IsNullOrEmpty(displayName)) errors.Add("displayName 为空");
        if (string.IsNullOrEmpty(buildTargetName)) errors.Add("buildTargetName 为空");
        if (string.IsNullOrEmpty(packageSet)) errors.Add("packageSet 为空");
        if (orientation < 0 || orientation > 1) errors.Add("orientation 只能是 0（竖屏）或 1（横屏）");
        if (!string.IsNullOrEmpty(appVersion) && !IsThreePartVersion(appVersion))
            errors.Add("appVersion 必须是三段数字 x.y.z（当前 " + appVersion + "）");

        // 原生签名 / 团队 ID：成对校验，且只允许写在会用到它的目标档位上（避免静默忽略）
        bool isAndroidTarget = buildTargetName == "Android" || buildTargetName == "Android+iOS";
        bool isIosTarget = buildTargetName == "iOS" || buildTargetName == "Android+iOS";
        if (string.IsNullOrEmpty(androidKeystoreName) != string.IsNullOrEmpty(androidKeyaliasName))
            errors.Add("androidKeystoreName 与 androidKeyaliasName 必须成对填写（当前 keystore=" +
                       (string.IsNullOrEmpty(androidKeystoreName) ? "空" : "已填") + "，alias=" +
                       (string.IsNullOrEmpty(androidKeyaliasName) ? "空" : "已填") + "）");
        if (!string.IsNullOrEmpty(androidKeystoreName) && !isAndroidTarget)
            errors.Add("androidKeystoreName 只适用于 Android / Android+iOS 档位（当前 " + buildTargetName + "）");
        if (!string.IsNullOrEmpty(iosTeamId) && !isIosTarget)
            errors.Add("iosTeamId 只适用于 iOS / Android+iOS 档位（当前 " + buildTargetName + "）");
        if (androidNativeSdk && !isAndroidTarget)
            errors.Add("androidNativeSdk 只适用于 Android / Android+iOS 档位（当前 " + buildTargetName + "）");

        // WebGL 平台族平级互斥通则：四类小游戏与 webgl_h5 同层，不允许双平台宏共存。
        // 切平台时 ApplySettings 按同一份宏集合做剔除；配置层先拦住错误配置，打包时 EnsureBuildableNow 再拦住残留宏。
        HashSet<string> defined = new HashSet<string>(StringComparer.Ordinal);
        if (!string.IsNullOrEmpty(defineSymbols))
        {
            foreach (string raw in defineSymbols.Split(';'))
            {
                string s = raw.Trim();
                if (s.Length > 0) defined.Add(s);
            }
        }
        string ownDefine = WebGLPlatformDefineFor(targetKey);
        if (ownDefine != null)
        {
            if (!defined.Contains(ownDefine))
                errors.Add("档位 " + targetKey + ".defineSymbols 必须包含平台专属宏 " + ownDefine);
            foreach (string s in WebGLPlatformDefines)
            {
                if (s != ownDefine && defined.Contains(s))
                    errors.Add("档位 " + targetKey + ".defineSymbols 不得包含其它 WebGL 平台宏 " + s +
                               "（四类小游戏与 webgl_h5 平级互斥）");
            }
            if (targetKey != BuildTargetKey.WebGLH5 && !defined.Contains("MINIGAME"))
                errors.Add("小游戏档位 " + targetKey + ".defineSymbols 必须包含 MINIGAME");
            if (targetKey == BuildTargetKey.WebGLH5 && defined.Contains("MINIGAME"))
                errors.Add("webgl_h5.defineSymbols 不得包含小游戏通用宏 MINIGAME");
        }
        else
        {
            foreach (string s in WebGLPlatformDefines)
            {
                if (defined.Contains(s))
                    errors.Add("非 WebGL 档位 " + targetKey + ".defineSymbols 不得包含 WebGL 平台宏 " + s);
            }
            if (defined.Contains("MINIGAME"))
                errors.Add("非小游戏档位 " + targetKey + ".defineSymbols 不得包含 MINIGAME");
        }

        if (targetKey == BuildTargetKey.TapTapMiniGame)
        {
            if (string.IsNullOrEmpty(appId)) errors.Add("taptap_minigame.appId 为空（TapTap 小游戏 AppID）");
            if (string.IsNullOrEmpty(outputDir)) errors.Add("taptap_minigame.outputDir 为空");
            if (taptapMemorySize <= 0) errors.Add("taptapMemorySize 必须 > 0");
            if (taptapMemorySize >= 1024) errors.Add("taptapMemorySize 必须 < 1024（插件硬限制）");
            if (taptapAssetLoadType != 0 && taptapAssetLoadType != 1) errors.Add("taptapAssetLoadType 只能是 0（CDN）或 1（包内）");
            if (taptapAssetLoadType == 0 && string.IsNullOrEmpty(taptapCdn)) errors.Add("taptapAssetLoadType = 0 时 taptapCdn 不能为空");
            if (packageSet != "taptap") errors.Add("taptap_minigame.packageSet 必须是 taptap");
            if (buildTargetName != "WebGL") errors.Add("taptap_minigame.buildTargetName 必须是 WebGL");
        }

        if (targetKey == BuildTargetKey.MiniGame4399)
        {
            // 官方 d.ts 的 Options 除 heartbeatEnable 外全部必填，缺任何一项 SDK 初始化即失败
            if (string.IsNullOrEmpty(m4399SdkVersion)) errors.Add("m4399SdkVersion 为空");
            if (m4399SdkFile == null) errors.Add("m4399SdkFile 未指定（需 4399 官方单文件 SDK dh-mini-sdk-for-4399-x.x.x.js）");
            if (string.IsNullOrEmpty(m4399GameAppId)) errors.Add("m4399GameAppId 为空（4399 开放平台后台获取）");
            if (string.IsNullOrEmpty(m4399AppId)) errors.Add("m4399AppId 为空（向 SDK 开放平台索要，与 gameAppId 是两个不同实体）");
            if (string.IsNullOrEmpty(m4399PackageName)) errors.Add("m4399PackageName 为空");
            if (string.IsNullOrEmpty(m4399ReqLogin)) errors.Add("m4399ReqLogin 为空（requests.login，须由运营提供）");
            if (string.IsNullOrEmpty(m4399ReqPay)) errors.Add("m4399ReqPay 为空（requests.pay，须由运营提供）");
            if (string.IsNullOrEmpty(m4399ReqLog)) errors.Add("m4399ReqLog 为空（requests.log，须由运营提供）");
            if (string.IsNullOrEmpty(m4399ReqErrorLog)) errors.Add("m4399ReqErrorLog 为空（requests.errorLog，须由运营提供）");
            if (packageSet != "4399") errors.Add("minigame_4399.packageSet 必须是 4399");
            if (buildTargetName != "WebGL") errors.Add("minigame_4399.buildTargetName 必须是 WebGL");
            // gameAppId 与 appId 是两个不同实体（4399 侧 vs SDK 开放平台侧），填成同一个必然是配置错误
            if (!string.IsNullOrEmpty(m4399GameAppId) && m4399GameAppId == m4399AppId)
                errors.Add("m4399GameAppId 与 m4399AppId 相同（" + m4399GameAppId + "）；两者分属 4399 侧与 SDK 开放平台侧，是不同实体");
            // 4399 档位不得沿用 TapTap 小游戏 AppID（同理，属不同商店实体）
            if (!string.IsNullOrEmpty(m4399AppId) && m4399AppId == appId)
                errors.Add("m4399AppId 与档位通用 appId 相同（" + m4399AppId + "）；4399 与 TapTap 是不同商店实体，请分别填写");
        }

        if (targetKey == BuildTargetKey.WindowsOfficial)
        {
            // 首期口径：无第三方平台 SDK 的 Windows 原生独立客户端。
            // 与「TapTap PC 渠道版」「TapTap 小游戏跑在 PC 浏览器」是三种不同目标，不能混用本档位。
            if (buildTargetName != "StandaloneWindows64" && buildTargetName != "StandaloneWindows")
                errors.Add("windows_official.buildTargetName 必须是 StandaloneWindows64 或 StandaloneWindows（当前 " + buildTargetName + "）");
            if (runtimeKind != RuntimeKind.StandaloneWindows)
                errors.Add("windows_official.runtimeKind 必须是 StandaloneWindows");
            if (clientForm != ClientForm.Executable)
                errors.Add("windows_official.clientForm 必须是 Executable");
            if (distributionChannel != DistributionChannel.Official)
                errors.Add("windows_official.distributionChannel 必须是 Official（渠道版请另建档位，不要伪装成官方客户端）");
            // base 集合不含微信/抖音/TapTap 小游戏 SDK；带平台 SDK 的 PC 渠道版需要独立 packageSet
            if (packageSet != "base")
                errors.Add("windows_official.packageSet 必须是 base（当前 " + packageSet + "；带平台 SDK 的 PC 渠道版请另建档位与集合）");
            // outputDir 为空会让归档守卫拒绝、相对路径回落工程根，必须显式配置
            if (string.IsNullOrEmpty(outputDir)) errors.Add("windows_official.outputDir 为空（产物目录必须显式配置）");
        }

        if (targetKey == BuildTargetKey.WebGLH5)
        {
            // 口径：无第三方平台 SDK 的自有服务器纯 H5 网页（index.html + Build/ + StreamingAssets/）。
            // 与各类 WebGL 小游戏档位并存，靠 WEBGL_H5 宏与互斥宏剔除彻底隔离：
            // 小游戏 jslib / 平台实现一旦混入纯浏览器包，运行时调用 wx./tap./gamebox 会直接报错。
            if (buildTargetName != "WebGL")
                errors.Add("webgl_h5.buildTargetName 必须是 WebGL（当前 " + buildTargetName + "）");
            if (runtimeKind != RuntimeKind.WebGLH5)
                errors.Add("webgl_h5.runtimeKind 必须是 WebGLH5");
            if (clientForm != ClientForm.WebPage)
                errors.Add("webgl_h5.clientForm 必须是 WebPage");
            if (distributionChannel != DistributionChannel.Official)
                errors.Add("webgl_h5.distributionChannel 必须是 Official");
            if (packageSet != "base")
                errors.Add("webgl_h5.packageSet 必须是 base（当前 " + packageSet +
                           "；小游戏 SDK 请走对应小游戏档位，不要混入纯 H5 包）");
            if (string.IsNullOrEmpty(outputDir)) errors.Add("webgl_h5.outputDir 为空（产物目录必须显式配置）");
            // defineSymbols 的 WEBGL_H5 必备 / 小游戏宏禁止由上方 WebGL 平台族通则统一校验
        }

        if (targetKey == BuildTargetKey.AndroidOfficial)
        {
            // 口径：无第三方平台 SDK 的 Android 官方原生包（APK）。
            // 与「TapTap 平台游戏（tapTap_app，Android+iOS 双端 + TapSDK）」是不同目标，不能混用本档位。
            if (buildTargetName != "Android")
                errors.Add("android_official.buildTargetName 必须是 Android（当前 " + buildTargetName + "；Android+iOS 双端渠道包请用 taptap_app）");
            if (runtimeKind != RuntimeKind.Android)
                errors.Add("android_official.runtimeKind 必须是 Android");
            if (clientForm != ClientForm.APK)
                errors.Add("android_official.clientForm 必须是 APK");
            if (distributionChannel != DistributionChannel.Official)
                errors.Add("android_official.distributionChannel 必须是 Official（渠道版请另建档位，不要伪装成官方包）");
            // base 集合不含微信/抖音/TapTap 小游戏 SDK；带平台 SDK 的原生渠道包需要独立 packageSet
            if (packageSet != "base")
                errors.Add("android_official.packageSet 必须是 base（当前 " + packageSet + "；带平台 SDK 的原生渠道包请另建档位与集合）");
            // 官方包必须用正式包名：留空 / 占位包名（com.DefaultCompany.*）在出包前就会被 AndroidBuildStep 拦下，这里提前报
            if (string.IsNullOrEmpty(bundleId))
                errors.Add("android_official.bundleId 为空（Android 包名必须显式配置，如 com.company.game）");
            else if (!AndroidBuildStep.IsAndroidPackageName(bundleId))
                errors.Add("android_official.bundleId 不是合法的 Android 包名（" + bundleId +
                           "；至少两段，每段以字母开头，只含字母/数字/下划线）");
            // outputDir 为空会让归档守卫拒绝、相对路径回落工程根，必须显式配置
            if (string.IsNullOrEmpty(outputDir)) errors.Add("android_official.outputDir 为空（产物目录必须显式配置）");
        }

        if (standaloneApplyPlayerSettings)
        {
            // 桌面字段只对 Standalone 组有意义；写在 WebGL/Android 档位上会被静默忽略，这里直接报错
            bool isStandalone = buildTargetName == "StandaloneWindows64" ||
                                buildTargetName == "StandaloneWindows" ||
                                buildTargetName == "StandaloneWindows32";
            if (!isStandalone)
                errors.Add("standaloneApplyPlayerSettings=true 只适用于 Standalone 目标档位（当前 " + buildTargetName + "）");
            if (standaloneScreenWidth < 0 || standaloneScreenHeight < 0)
                errors.Add("standaloneScreenWidth / standaloneScreenHeight 不能为负（0 = 不改这一项）");
            if (standaloneIcons != null)
            {
                for (int i = 0; i < standaloneIcons.Length; i++)
                {
                    if (standaloneIcons[i] == null)
                        errors.Add("standaloneIcons[" + i + "] 是空引用（不设图标请把数组整体留空）");
                }
            }
        }
        return errors;
    }

    /// <summary>映射到 TapTap 小游戏插件 Profile（内存实例，不写 TapTapBuildInfo.asset）</summary>
    public TapTapBuildInfo ToTapTapBuildInfo()
    {
        TapTapBuildInfo info = ScriptableObject.CreateInstance<TapTapBuildInfo>();
        info.appId = appId ?? "";
        info.appVersion = string.IsNullOrEmpty(appVersion) ? Application.version : appVersion;
        info.buildDescription = taptapBuildDescription ?? "";
        info.orientation = orientation;
        info.assetLoadType = taptapAssetLoadType;
        info.cdn = taptapCdn ?? "";
        info.compressDataPackage = taptapCompressDataPackage;
        info.memorySize = taptapMemorySize;
        info.dst = outputDir ?? "";
        info.developBuild = taptapDevelopBuild;
        info.scriptDebugging = taptapScriptDebugging;
        return info;
    }

    /// <summary>
    /// 映射到 4399 构建 Profile（内存实例，不写 MiniGame4399BuildInfo.asset）。
    /// 单一事实源是本配置；MiniGame4399BuildInfo 仅作为 MiniGame4399Builder 的参数载体。
    /// </summary>
    public MiniGame4399BuildInfo ToMiniGame4399BuildInfo()
    {
        MiniGame4399BuildInfo info = ScriptableObject.CreateInstance<MiniGame4399BuildInfo>();
        info.dhMiniSdkVersion = m4399SdkVersion ?? "";
        info.dhMiniSdkFile = m4399SdkFile as DefaultAsset;
        info.gameAppId = m4399GameAppId ?? "";
        info.appId = m4399AppId ?? "";
        info.appVersion = string.IsNullOrEmpty(appVersion) ? Application.version : appVersion;
        info.packageName = m4399PackageName ?? "";
        info.channel = m4399Channel;
        info.mainChannel = m4399MainChannel;
        info.secondChannel = m4399SecondChannel;
        info.heartbeatEnable = m4399HeartbeatEnable;
        info.reqLogin = m4399ReqLogin ?? "";
        info.reqPay = m4399ReqPay ?? "";
        info.reqLog = m4399ReqLog ?? "";
        info.reqErrorLog = m4399ReqErrorLog ?? "";
        return info;
    }

    /// <summary>内存副本，供命令行覆盖参数使用（避免改动配置资产）</summary>
    public BuildTargetConfig Clone()
    {
        BuildTargetConfig c = new BuildTargetConfig();
        c.targetKey = targetKey;
        c.runtimeKind = runtimeKind;
        c.clientForm = clientForm;
        c.distributionChannel = distributionChannel;
        c.displayName = displayName;
        c.ready = ready;
        c.blockers = blockers;
        c.buildTargetName = buildTargetName;
        c.packageSet = packageSet;
        c.defineSymbols = defineSymbols;
        c.appId = appId;
        c.developerId = developerId;
        c.appVersion = appVersion;
        c.bundleId = bundleId;
        c.productName = productName;
        c.orientation = orientation;
        c.outputDir = outputDir;
        c.uploadScript = uploadScript;
        c.taptapAssetLoadType = taptapAssetLoadType;
        c.taptapCdn = taptapCdn;
        c.taptapMemorySize = taptapMemorySize;
        c.taptapCompressDataPackage = taptapCompressDataPackage;
        c.taptapBuildDescription = taptapBuildDescription;
        c.taptapDevelopBuild = taptapDevelopBuild;
        c.taptapScriptDebugging = taptapScriptDebugging;
        c.androidKeystoreName = androidKeystoreName;
        c.androidKeyaliasName = androidKeyaliasName;
        c.androidNativeSdk = androidNativeSdk;
        c.iosTeamId = iosTeamId;
        c.m4399SdkVersion = m4399SdkVersion;
        c.m4399SdkFile = m4399SdkFile;
        c.m4399GameAppId = m4399GameAppId;
        c.m4399AppId = m4399AppId;
        c.m4399PackageName = m4399PackageName;
        c.m4399Channel = m4399Channel;
        c.m4399MainChannel = m4399MainChannel;
        c.m4399SecondChannel = m4399SecondChannel;
        c.m4399HeartbeatEnable = m4399HeartbeatEnable;
        c.m4399ReqLogin = m4399ReqLogin;
        c.m4399ReqPay = m4399ReqPay;
        c.m4399ReqLog = m4399ReqLog;
        c.m4399ReqErrorLog = m4399ReqErrorLog;
        // postSwitchScript 此前漏拷：命令行覆盖走 Clone()，漏字段会让「脚本切换」与「菜单切换」的钩子口径漂移
        c.postSwitchScript = postSwitchScript;
        c.standaloneApplyPlayerSettings = standaloneApplyPlayerSettings;
        c.standaloneScreenWidth = standaloneScreenWidth;
        c.standaloneScreenHeight = standaloneScreenHeight;
        c.standaloneFullScreenMode = standaloneFullScreenMode;
        c.standaloneResizableWindow = standaloneResizableWindow;
        c.standaloneRunInBackground = standaloneRunInBackground;
        c.standaloneAllowFullscreenSwitch = standaloneAllowFullscreenSwitch;
        // 图标数组按引用拷一份即可：元素是资产引用，Clone 只用于命令行覆盖，不需要深拷贝
        c.standaloneIcons = standaloneIcons;
        return c;
    }

    private static bool IsThreePartVersion(string v)
    {
        string[] parts = v.Split('.');
        if (parts.Length != 3) return false;
        for (int i = 0; i < parts.Length; i++)
        {
            int n;
            if (!int.TryParse(parts[i], out n) || n < 0 || n > 999) return false;
            if (parts[i].Length > 1 && parts[i][0] == '0') return false;
        }
        return true;
    }
}
#endif
