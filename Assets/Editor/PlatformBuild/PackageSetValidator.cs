/**
 * [INPUT]: 读取 Packages/minigame/manifest.*.json 与当前 Packages/manifest.json，依赖 UnityEditor 菜单；
 *          平台包隔离状态读 Assets/Editor/PlatformBuild/PlatformPackages.json（PlatformPackageIsolation）
 * [OUTPUT]: 对外提供 PackageSetValidator：ValidateFor(target) / DetectCurrent() / SwitchTo(set)，
 *          菜单 Build/校验检查/2、Build/环境配置/Package 集合/*
 * [POS]: 小游戏四平台构建隔离的入口守卫：校验当前 Package 集合与目标平台匹配，并提供编辑器内切换（切换后需重启 Unity）
 *        已按宏隔离的平台包（embedded + defineConstraints）常驻工程但只在符号满足时编译，
 *        「manifest 里有没有它」不再决定会不会被编译，因此不参与集合互斥校验——由 PlatformPackageIsolation.Verify 把关。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using UnityEditor;
using UnityEngine;

public static class PackageSetValidator
{
    public const string WeChatPackage = "com.qq.weixin.minigame";
    public const string TapTapPackage = "com.taptap.minigame";

    // 与微信/TapTap 官方不兼容的 minihost（TapTap 文档要求卸载），按包名片段匹配
    private const string MinihostFragment = "minihost";

    public static string ManifestDir
    {
        get { return Path.Combine(Directory.GetParent(Application.dataPath).FullName, "Packages"); }
    }

    public static string CurrentManifestPath
    {
        get { return Path.Combine(ManifestDir, "manifest.json"); }
    }

    public static string SetManifestPath(string set)
    {
        return Path.Combine(Path.Combine(ManifestDir, "minigame"), "manifest." + set + ".json");
    }

    /// <summary>根据 Packages/manifest.json 推断当前集合名称（base 与 4399 同形，归为 base）</summary>
    public static string DetectCurrent()
    {
        string manifest;
        if (!TryRead(CurrentManifestPath, out manifest)) return "unknown";

        bool wx = HasPackage(manifest, WeChatPackage);
        bool tap = HasPackage(manifest, TapTapPackage);
        if (wx && tap) return "mixed";
        if (HasMinihost(manifest)) return "mixed";

        if (wx) return "wechat";
        if (tap) return "taptap";
        return "base";
    }

    /// <summary>校验当前 Package 集合能否用于目标平台构建；返回问题列表（空=通过）</summary>
    public static List<string> ValidateFor(string target)
    {
        List<string> problems = new List<string>();
        string manifest;
        if (!TryRead(CurrentManifestPath, out manifest))
        {
            problems.Add("读不到 Packages/manifest.json");
            return problems;
        }

        bool hasWx = HasPackage(manifest, WeChatPackage);
        bool hasTap = HasPackage(manifest, TapTapPackage);
        bool hasMinihost = HasMinihost(manifest);

        // 已按宏隔离的平台包（embedded + defineConstraints）：常驻工程，只在符号满足时编译。
        // manifest 里有没有它不再决定会不会被编译，所以：
        //   - 互斥判定要忽略它（否则「常驻」会被误判成冲突）
        //   - 「目标需要该包」要认它（否则切到 base 集合后反而报缺包）
        // 真正的门禁在 PlatformPackageIsolation.Verify（构建前硬校验）。
        bool wxIsolated = IsIsolated(WeChatPackage);
        bool tapIsolated = IsIsolated(TapTapPackage);
        bool wxAvailable = hasWx || wxIsolated;
        bool tapAvailable = hasTap || tapIsolated;
        if (wxIsolated) hasWx = false;
        if (tapIsolated) hasTap = false;

        // 任何平台都不允许 wx 与 taptap 共存（仅对未隔离的包生效）
        if (hasWx && hasTap)
            problems.Add("manifest.json 同时包含 " + WeChatPackage + " 与 " + TapTapPackage + "（官方明确不兼容）");

        switch ((target ?? "").ToLowerInvariant())
        {
            case "wechat":
                if (!wxAvailable) problems.Add("目标 wechat 需要 " + WeChatPackage + "，当前 manifest.json 中没有（请切到 manifest.wechat.json）");
                if (hasTap) problems.Add("目标 wechat 不允许存在 " + TapTapPackage);
                if (hasMinihost) problems.Add("目标 wechat 不允许存在 minihost SDK");
                break;

            case "taptap":
                if (!tapAvailable) problems.Add("目标 taptap 需要 " + TapTapPackage + "，当前 manifest.json 中没有（请切到 manifest.taptap.json）");
                if (hasWx) problems.Add("目标 taptap 不允许存在 " + WeChatPackage + "（需先卸载 wx SDK）");
                if (hasMinihost) problems.Add("目标 taptap 不允许存在 minihost SDK");
                break;

            case "douyin":
                if (hasWx) problems.Add("目标 douyin 不允许存在 " + WeChatPackage);
                if (hasTap) problems.Add("目标 douyin 不允许存在 " + TapTapPackage);
                if (hasMinihost) problems.Add("目标 douyin 不允许存在 minihost SDK");
                break;

            case "4399":
            case "base":
                if (hasWx) problems.Add("目标 " + target + " 不允许存在 " + WeChatPackage);
                if (hasTap) problems.Add("目标 " + target + " 不允许存在 " + TapTapPackage);
                if (hasMinihost) problems.Add("目标 " + target + " 不允许存在 minihost SDK");
                break;

            default:
                problems.Add("未知目标集合: " + target);
                break;
        }

        return problems;
    }

    [MenuItem("Build/校验检查/2. 当前 Package 集合", false, 3110)]
    public static void MenuValidateCurrent()
    {
        string current = DetectCurrent();
        StringBuilder sb = new StringBuilder();
        sb.AppendLine("当前集合: " + current);

        string[] sets = { "wechat", "douyin", "taptap", "4399", "base" };
        foreach (string s in sets)
        {
            List<string> ps = ValidateFor(s);
            sb.AppendLine((ps.Count == 0 ? "[OK]   " : "[FAIL] ") + s +
                          (ps.Count == 0 ? "" : " — " + string.Join("; ", ps.ToArray())));
        }

        string text = sb.ToString();
        Debug.Log("[PackageSetValidator] " + text.Replace("\n", " | "));
        EditorUtility.DisplayDialog("Package Set 校验", text, "确定");
    }

    [MenuItem("Build/环境配置/Package 集合/Base (no platform SDK)", false, 4200)]
    public static void MenuSwitchBase() { MenuSwitch("base"); }

    [MenuItem("Build/环境配置/Package 集合/WeChat", false, 4210)]
    public static void MenuSwitchWeChat() { MenuSwitch("wechat"); }

    [MenuItem("Build/环境配置/Package 集合/Douyin", false, 4220)]
    public static void MenuSwitchDouyin() { MenuSwitch("douyin"); }

    [MenuItem("Build/环境配置/Package 集合/TapTap", false, 4230)]
    public static void MenuSwitchTapTap() { MenuSwitch("taptap"); }

    [MenuItem("Build/环境配置/Package 集合/4399", false, 4240)]
    public static void MenuSwitch4399() { MenuSwitch("4399"); }

    private static void MenuSwitch(string set)
    {
        string error = SwitchTo(set);
        if (!string.IsNullOrEmpty(error))
        {
            EditorUtility.DisplayDialog("切换失败", error, "确定");
            return;
        }

        EditorUtility.DisplayDialog("已切换 Package 集合",
            "Packages/manifest.json 已切换为 " + set + " 集合。\n\n请关闭并重新打开 Unity 让包重新解析（换插件时建议删除 Library/）。", "确定");
    }

    /// <summary>编辑器内切换（只改 manifest + 删 packages-lock；需重启 Unity 生效）。返回 null=成功，否则错误说明</summary>
    public static string SwitchTo(string set)
    {
        string src = SetManifestPath(set);
        if (!File.Exists(src)) return "缺少 " + src;

        string target = CurrentManifestPath;
        if (File.Exists(target) && SameFileContent(src, target)) return null;

        List<string> problems = ValidateManifestForSet(src, set);
        if (problems.Count > 0) return "目标 manifest 自身不合法:\n- " + string.Join("\n- ", problems.ToArray());

        File.Copy(src, target, true);

        string lockFile = Path.Combine(ManifestDir, "packages-lock.json");
        if (File.Exists(lockFile)) File.Delete(lockFile);

        AssetDatabase.Refresh();
        Debug.Log("[PackageSetValidator] 已切换 Package 集合 -> " + set);
        return null;
    }

    /// <summary>
    /// 当前 Packages/manifest.json 与 manifest.&lt;set&gt;.json 内容是否已经一致（一致就不必再切）。
    /// 菜单与脚本都按 packageSet **无条件切集合**，这里只用来判断「要不要真的写文件 + 提示重启」。
    /// </summary>
    public static bool IsCurrentSet(string set)
    {
        return SameFileContent(SetManifestPath(set), CurrentManifestPath);
    }

    private static List<string> ValidateManifestForSet(string manifestPath, string set)
    {
        List<string> problems = new List<string>();
        string manifest;
        if (!TryRead(manifestPath, out manifest))
        {
            problems.Add("读不到 " + manifestPath);
            return problems;
        }

        bool hasWx = HasPackage(manifest, WeChatPackage);
        bool hasTap = HasPackage(manifest, TapTapPackage);
        if (hasWx && hasTap) problems.Add("同时包含 " + WeChatPackage + " 与 " + TapTapPackage);

        if (set == "taptap" && HasMinihost(manifest)) problems.Add("manifest." + set + ".json 不允许包含 minihost SDK");
        if (set == "taptap" && !hasTap) problems.Add("manifest." + set + ".json 缺少 " + TapTapPackage);
        if (set == "wechat" && !hasWx) problems.Add("manifest." + set + ".json 缺少 " + WeChatPackage);
        if ((set == "4399" || set == "base" || set == "douyin") && (hasWx || hasTap))
            problems.Add("manifest." + set + ".json 不应包含平台 SDK 包");

        return problems;
    }

    /// <summary>
    /// 指定集合的 manifest 里会包含哪些「未按宏隔离」的平台 SDK。
    /// 切集合**之前**预判用：切过去之后再发现活动目标不配对，工程就已经处于半切换状态了。
    /// </summary>
    public static List<string> UnisolatedSdksInSet(string set)
    {
        List<string> result = new List<string>();
        string manifest;
        if (!TryRead(SetManifestPath(set), out manifest)) return result;
        if (HasPackage(manifest, WeChatPackage) && !IsIsolated(WeChatPackage)) result.Add(WeChatPackage);
        if (HasPackage(manifest, TapTapPackage) && !IsIsolated(TapTapPackage)) result.Add(TapTapPackage);
        if (HasMinihost(manifest)) result.Add("minihost");
        return result;
    }

    private static bool TryRead(string path, out string content)
    {
        content = null;
        if (!File.Exists(path)) return false;
        content = File.ReadAllText(path, Encoding.UTF8);
        return true;
    }

    private static bool HasPackage(string manifest, string packageName)
    {
        // 按 JSON key 精确匹配，避免 "com.taptap.minigame" 误命中更长的包名
        return manifest.Contains("\"" + packageName + "\"");
    }

    private static bool HasMinihost(string manifest)
    {
        return manifest.IndexOf("\"" + MinihostFragment, StringComparison.OrdinalIgnoreCase) >= 0
            || manifest.IndexOf("." + MinihostFragment + "\"", StringComparison.OrdinalIgnoreCase) >= 0;
    }

    /// <summary>
    /// 该包是否已按宏隔离（注册表里有它，且已以 embedded 形式落地）。
    /// 已隔离的包常驻工程但只在符号满足时编译，不再参与集合互斥判定。
    /// </summary>
    public static bool IsIsolated(string packageName)
    {
        foreach (PlatformPackageIsolation.PackageEntry e in PlatformPackageIsolation.LoadRegistry())
        {
            if (!string.Equals(e.upmName, packageName, StringComparison.OrdinalIgnoreCase)) continue;
            return PlatformPackageIsolation.IsEmbedded(e);
        }
        return false;
    }

    /// <summary>
    /// 当前 manifest 里是否存在「未按宏隔离」的平台 SDK 包。
    /// 只有这类包才会因活动构建目标离开 WebGL 而编译失败；已隔离的包常驻但按符号开关，不受活动目标影响。
    /// </summary>
    public static bool HasUnisolatedPlatformSdk()
    {
        string manifest;
        if (!TryRead(CurrentManifestPath, out manifest)) return false;
        if (HasMinihost(manifest)) return true;
        if (HasPackage(manifest, WeChatPackage) && !IsIsolated(WeChatPackage)) return true;
        if (HasPackage(manifest, TapTapPackage) && !IsIsolated(TapTapPackage)) return true;
        return false;
    }

    private static bool SameFileContent(string a, string b)
    {
        string ca, cb;
        if (!TryRead(a, out ca) || !TryRead(b, out cb)) return false;
        return string.Equals(ca.Trim(), cb.Trim(), StringComparison.Ordinal);
    }
}
#endif
