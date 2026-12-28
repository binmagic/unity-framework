/**
 * [INPUT]: 依赖 UnityEditor/UnityEngine
 * [OUTPUT]: 对外提供 TapTapBuildInfo(ScriptableObject)：TapTap 小游戏导出配置（AppID/CDN/导出目录/方向/内存/调试项）与 ApplyDefineSymbols()/ClearDefineSymbols()
 * [POS]: 已弃用的旧 TapTap 构建 Profile；单一配置源已迁移至 BuildTargets.asset / PlatformBuildRunner，本类仅保留旧菜单兼容
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
#pragma warning disable 0618 // 旧入口兼容：本文件内保留 TapTapBuildInfo 引用
using System;
using System.Collections.Generic;
using UnityEditor;
using UnityEngine;

/// <summary>TapTap 小游戏旧构建 Profile（对应 taptap_implementation_plan.md T2.1；已弃用，勿新建资产）</summary>
[Obsolete("单一配置源已迁移到 BuildTargets.asset / PlatformBuildRunner；此类仅保留旧菜单兼容", false)]
[CreateAssetMenu(menuName = "MiniGame/TapTap Build Info (Deprecated)", fileName = "TapTapBuildInfo")]
public sealed class TapTapBuildInfo : ScriptableObject
{
    public const string DefaultAssetPath = "Assets/Editor/PlatformBuild/TapTapBuildInfo.asset";
    public const string TapTapDefine = "TAPTAP_MINIGAME";
    public const string MiniGameDefine = "MINIGAME";

    [Header("TapTap 小游戏（写入 MiniGameConfig.asset → ProjectConf）")]
    [Tooltip("TapTap 开放平台小游戏 AppID（TapProjectConf.Appid），构建必填")]
    public string appId = "";

    [Tooltip("版本号；写入 ProjectConf.buildVersion，同时作为产物版本记录")]
    public string appVersion = "1.0.0";

    [Tooltip("构建描述，写入 ProjectConf.buildDescription（可空）")]
    public string buildDescription = "";

    [Tooltip("0 = 纵向（竖屏） / 1 = 横向（横屏），对应插件 TJScreenOritation")]
    public int orientation = 0;

    [Tooltip("首包资源加载方式：0 = CDN / 1 = 小游戏包内")]
    public int assetLoadType = 1;

    [Tooltip("CDN 地址（assetLoadType = 0 时必填）")]
    public string cdn = "";

    public bool compressDataPackage = false;

    [Tooltip("预分配堆大小（MB）：超休闲 256 / 中轻度 496 / 重度 768，必须 > 0 且 < 1024")]
    public int memorySize = 496;

    [Tooltip("导出目录（相对工程根目录或绝对路径）；插件会把 webgl/ 与 minigame/ 放在这里，zip 也在这")]
    public string dst = "../TapTapBuild";

    [Header("调试编译选项（写入 CompileOptions）")]
    public bool developBuild = false;
    public bool scriptDebugging = false;

    /// <summary>优先读工程内 Profile 资产；没有则返回一份内存默认值（不写盘）。已弃用：请走 BuildTargets.asset</summary>
    public static TapTapBuildInfo LoadOrDefault()
    {
        Debug.LogWarning("[TapTapBuildInfo] 旧配置源 LoadOrDefault() 已弃用，请以 BuildTargets.asset / PlatformBuildRunner 为单一事实源");
        TapTapBuildInfo info = AssetDatabase.LoadAssetAtPath<TapTapBuildInfo>(DefaultAssetPath);
        if (info == null)
        {
            info = CreateInstance<TapTapBuildInfo>();
            info.appVersion = Application.version;
        }
        return info;
    }

    /// <summary>构建前校验，返回全部缺失项（空列表 = 可构建）</summary>
    public List<string> Validate()
    {
        var errors = new List<string>();
        if (string.IsNullOrEmpty(appId)) errors.Add("appId 为空（TapTap 小游戏 AppID）");
        if (string.IsNullOrEmpty(dst)) errors.Add("dst 为空（导出目录）");
        if (memorySize <= 0) errors.Add("memorySize 必须 > 0");
        if (memorySize >= 1024) errors.Add("memorySize 必须 < 1024（插件硬限制：UnityHeap 必须小于 1024MB）");
        if (assetLoadType == 0 && string.IsNullOrEmpty(cdn)) errors.Add("assetLoadType = 0（CDN）时 cdn 不能为空");
        if (orientation < 0 || orientation > 3) errors.Add("orientation 只能是 0~3（TJScreenOritation）");
        if (assetLoadType != 0 && assetLoadType != 1) errors.Add("assetLoadType 只能是 0（CDN）或 1（包内）");
        return errors;
    }

    /// <summary>把 WebGL 构建目标组的脚本宏补上 TAPTAP_MINIGAME;MINIGAME（保留已有宏，幂等）</summary>
    public static void ApplyDefineSymbols()
    {
        SetWebGLDefines(true);
    }

    /// <summary>把 WebGL 构建目标组的 TAPTAP_MINIGAME;MINIGAME 去掉（切回非 TapTap 集合时用）</summary>
    public static void ClearDefineSymbols()
    {
        SetWebGLDefines(false);
    }

    private static void SetWebGLDefines(bool enable)
    {
        Debug.LogWarning("[TapTapBuildInfo] 旧宏入口 ApplyDefineSymbols/ClearDefineSymbols 已弃用，请走 PlatformBuildRunner 的宏快照与应用");
        string current = PlayerSettings.GetScriptingDefineSymbolsForGroup(BuildTargetGroup.WebGL);
        List<string> list = new List<string>();
        if (!string.IsNullOrEmpty(current))
        {
            foreach (string s in current.Split(';'))
            {
                string t = s.Trim();
                if (t.Length == 0) continue;
                if (t == TapTapDefine || t == MiniGameDefine) continue;
                list.Add(t);
            }
        }
        if (enable)
        {
            list.Add(TapTapDefine);
            list.Add(MiniGameDefine);
        }
        PlayerSettings.SetScriptingDefineSymbolsForGroup(BuildTargetGroup.WebGL, string.Join(";", list.ToArray()));
        AssetDatabase.SaveAssets();
        Debug.Log("[TapTapBuildInfo] WebGL 脚本宏已" + (enable ? "写入" : "清除") + " " + TapTapDefine + ";" + MiniGameDefine);
    }
}
#endif
