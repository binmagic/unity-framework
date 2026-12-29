/**
 * [INPUT]: 依赖 UnityEngine/UnityEditor；字段语义对齐 Docs/platform_build_config_design.md §3 与 minigame_plan.md §1.1；
 *          4399 段字段名对齐官方 dh-mini-sdk-for-4399-2.0.1.d.ts 的 Options（docs.open.17m3.com/v2/client/4399minigame/init.html）
 * [OUTPUT]: 对外提供 BuildTargetKey / RuntimeKind / ClientForm / DistributionChannel 枚举与 BuildTargetConfig（单档位配置条目）
 *          + ToTapTapBuildInfo() / ToMiniGame4399BuildInfo()
 * [POS]: 配置驱动打包的单一档位数据模型，由 BuildTargetCatalog 持有，供 PlatformBuildRunner 与各 IBuildStep 读取；不含任何密钥
 *        档位数不写死：新增档位只追加枚举值 + 配置条目，禁止改动已有枚举数值（资产按数值序列化）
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
    // 只允许追加新值：BuildTargets.asset 按数值序列化，改已有值会让配置资产错位。
    WindowsOfficial = 8,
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
}

public enum ClientForm
{
    MiniGame = 0,
    APK = 1,
    IPA = 2,
    /// <summary>桌面可执行文件（Windows .exe + *_Data 目录）</summary>
    Executable = 3,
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
    [Tooltip("三段版本号 x.y.z")]
    public string appVersion = "0.1.0";
    public string bundleId = "";
    public string productName = "";
    [Tooltip("0 = 竖屏 / 1 = 横屏")]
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
    public string androidKeystoreName = "";
    public string androidKeyaliasName = "";
    public string iosTeamId = "";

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
