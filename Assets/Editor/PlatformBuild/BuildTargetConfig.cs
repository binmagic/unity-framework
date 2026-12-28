/**
 * [INPUT]: 依赖 UnityEngine/UnityEditor；字段语义对齐 Docs/platform_build_config_design.md §3 与 minigame_plan.md §1.1
 * [OUTPUT]: 对外提供 BuildTargetKey / RuntimeKind / ClientForm / DistributionChannel 枚举与 BuildTargetConfig（单档位配置条目）+ ToTapTapBuildInfo()
 * [POS]: 配置驱动打包的单一档位数据模型，由 BuildTargetCatalog 持有，供 PlatformBuildRunner 与各 IBuildStep 读取；不含任何密钥
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
#pragma warning disable 0618 // 兼容旧 TapTapBuildInfo 类型映射
using System;
using System.Collections.Generic;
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
}

public enum ClientForm
{
    MiniGame = 0,
    APK = 1,
    IPA = 2,
}

public enum DistributionChannel
{
    Official = 0,
    WeChat = 1,
    Douyin = 2,
    TapTap = 3,
    MiniGame4399 = 4,
}

/// <summary>单个构建档位配置（7 档位之一）；字段定义见 Docs/platform_build_config_design.md §3.2</summary>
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
    [Tooltip("WebGL / Android / iOS / Android+iOS（后者表示双端渠道档位）")]
    public string buildTargetName = "WebGL";
    [Tooltip("base / wechat / douyin / taptap / 4399 / taptap_app")]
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
