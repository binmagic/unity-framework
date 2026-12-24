/**
 * [INPUT]: 依赖 UnityEngine/UnityEditor 与 4399 官方单文件 SDK(DefaultAsset)
 * [OUTPUT]: 对外提供 MiniGame4399BuildInfo(BuildProfile)：DHMiniSDK 版本与文件、4399 AppID、渠道号、4 个 requests 域名
 * [POS]: Editor 侧 4399 构建配置，被 MiniGame4399Builder 读取并渲染进 game.js 注入段——凭据与域名不入库，按环境切换
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System;
using UnityEditor;
using UnityEngine;

/// <summary>4399 小游戏构建 Profile（对应 minigame_technical_design.md 12.5）</summary>
[CreateAssetMenu(menuName = "MiniGame/4399 Build Info", fileName = "MiniGame4399BuildInfo")]
public sealed class MiniGame4399BuildInfo : ScriptableObject
{
    public const string DefaultAssetPath = "Assets/Editor/PlatformBuild/MiniGame4399BuildInfo.asset";

    [Header("DHMiniSDK")]
    [Tooltip("与产物 dh-mini-sdk-for-4399-x.x.x.js 一致的版本号，运行时做一致性校验")]
    public string dhMiniSdkVersion = "2.0.1";

    [Tooltip("4399 官方提供的单文件 SDK（Assets 下任意位置）；构建时拷贝到 game.js 同级")]
    public DefaultAsset dhMiniSdkFile;

    [Header("4399 应用信息")]
    public string gameAppId = "";
    public string appId = "";
    public string appVersion = "1.0.0";
    public string packageName = "";
    public int channel = 3556;
    public int mainChannel = 101446;
    public int secondChannel = 101447;
    public bool heartbeatEnable = true;

    [Header("requests 域名（由运营/发行提供，须同时加入 4399 后台 request 合法域名）")]
    public string reqLogin = "";
    public string reqPay = "";
    public string reqLog = "";
    public string reqErrorLog = "";

    /// <summary>优先读工程内 Profile 资产；没有则返回一份内存默认值（不写盘）</summary>
    public static MiniGame4399BuildInfo LoadOrDefault()
    {
        MiniGame4399BuildInfo info = AssetDatabase.LoadAssetAtPath<MiniGame4399BuildInfo>(DefaultAssetPath);
        if (info == null)
        {
            info = CreateInstance<MiniGame4399BuildInfo>();
            info.appVersion = Application.version;
        }
        return info;
    }

    /// <summary>构建前校验，返回全部缺失项（空列表=可构建）</summary>
    public System.Collections.Generic.List<string> Validate()
    {
        var errors = new System.Collections.Generic.List<string>();
        if (string.IsNullOrEmpty(dhMiniSdkVersion)) errors.Add("dhMiniSdkVersion 为空");
        if (dhMiniSdkFile == null) errors.Add("dhMiniSdkFile 未指定（需 4399 官方单文件 SDK）");
        if (string.IsNullOrEmpty(gameAppId)) errors.Add("gameAppId 为空");
        if (string.IsNullOrEmpty(appId)) errors.Add("appId 为空");
        if (string.IsNullOrEmpty(packageName)) errors.Add("packageName 为空");
        if (string.IsNullOrEmpty(reqLogin)) errors.Add("requests.login 为空");
        if (string.IsNullOrEmpty(reqPay)) errors.Add("requests.pay 为空");
        if (string.IsNullOrEmpty(reqLog)) errors.Add("requests.log 为空");
        if (string.IsNullOrEmpty(reqErrorLog)) errors.Add("requests.errorLog 为空");
        return errors;
    }
}
#endif
