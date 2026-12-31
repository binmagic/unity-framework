/**
 * [INPUT]: 依赖 VEngine.Editor.Settings / BuildScript / EditorUtility（XAssetPro）、XLuaMenu（Lua 导出）与 Unity 当前活动构建目标
 * [OUTPUT]: 对外提供 XAssetResourceBuild.Prepare：导出 Lua 脚本 → 构建 AB 资源并复制到 StreamingAssets → 校验首包清单含 Lua 资产，返回错误列表（空 = 成功）；并提供清单资产查询工具
 * [POS]: 连接 XAsset 资源链路与配置驱动出包链路的唯一桥接；动态菜单、渠道工具与命令行脚本共用同一入口
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.IO;
using UnityEditor;
using UnityEngine;

public static class XAssetResourceBuild
{
    public const string Tag = "[XAssetResourceBuild]";

    /// <summary>XLua 运行时启动链路必需的两个入口脚本（与 XLuaManager 的 CommonMainScriptName / GameMain 对应）</summary>
    public static readonly string[] RequiredLuaAssets =
    {
        "Assets/Main/LuaTxt/Common/Main.bytes",
        "Assets/Main/LuaTxt/GameMain.bytes",
    };

    /// <summary>
    /// 出包前准备首包资源：导出 Lua → 构建当前活动目标对应的 AB（AssetBundles/&lt;Platform&gt;）→
    /// 复制到 Assets/StreamingAssets/AssetBundles 并写入 PlayerSettings.asset 首包清单。
    /// 缺少 AB 时产物内没有 gameres / datatable 清单与 bundle，运行时加载 GameFramework*.prefab 失败直接黑屏；
    /// 缺少 Lua 导出时清单里没有 LuaTxt 下的 .bytes，运行时 module 'Common.Main' not found 直接退出。
    /// </summary>
    public static List<string> Prepare(BuildTarget expectedTarget)
    {
        List<string> problems = new List<string>();

        // VEngine.Editor.EditorUtility.PlatformBuildPath 按 activeBuildTarget 选目录，
        // 目标错位会把别的平台的 bundle 复制进包，必须前置拦下
        if (EditorUserBuildSettings.activeBuildTarget != expectedTarget)
        {
            problems.Add(Tag + " 活动构建目标是 " + EditorUserBuildSettings.activeBuildTarget +
                         "，与本次出包目标 " + expectedTarget + " 不一致；" +
                         "AB 按活动目标构建，拒绝继续以免打错平台的资源包");
            return problems;
        }

        string platformName = VEngine.Editor.EditorUtility.GetPlatformName();

        // 0) Lua 脚本导出：XLua 运行时不读 Assets/Main/LuaScripts 下的 .lua，而是通过 GameEntry.Resource
        //    加载 Assets/Main/LuaTxt 下的 .bytes（清单里必须有对应条目）。
        //    未导出时 GameRes/LuaScript 分组采不到任何文件，清单无 Lua 资产 → 启动即 module not found。
        //    顺序与接口对齐参考项目 LastZ 的 PublishTool.BuildAB：
        //      GameRes 清单 → XLuaMenu.LuaScripts2LuaTxt()（luac 编译字节码）
        //      DataTable 清单 → XLuaMenu.DataTable2LuaTxt()（luac 编译字节码；LastZ 在非 FINAL_RELEASE 下用 CopyDataTable2LuaTxt 拷贝源码）
        //    字节码与运行时 xlua 的 Lua 版本必须一致：Android / Win64 / WSA 原生库已统一 Lua 5.3.4，
        //    XLuaMenu 按活动构建目标自动选 luac534.exe（5.3.4）；iOS / macOS / Linux 仍为 5.4.6，走 luac.exe（5.4）。
        //    WebGL（源码编译 5.3.4）与 Win32 走 CopyLuaScripts2LuaTxt / CopyDataTable2LuaTxt 导出源码文本，与 luac 版本无关。
        bool useBytecode = expectedTarget != BuildTarget.WebGL && expectedTarget != BuildTarget.StandaloneWindows;
        try
        {
            Debug.Log(Tag + " 导出 Lua 脚本（目标 " + expectedTarget + "，compileBytecode=" + useBytecode + "）");
            if (useBytecode)
            {
                XLuaMenu.LuaScripts2LuaTxt();
                XLuaMenu.DataTable2LuaTxt();
            }
            else
            {
                XLuaMenu.CopyLuaScripts2LuaTxt();
                XLuaMenu.CopyDataTable2LuaTxt();
            }
        }
        catch (Exception e)
        {
            problems.Add(Tag + " 导出 Lua 脚本失败（目标 " + expectedTarget + "）: " + e.Message +
                         "；需要 Tools/LuaC/luac534.exe（Lua 5.3.4，Android/Win64/WSA）或 luac.exe（Lua 5.4，iOS/macOS/Linux），WebGL/Win32 不需要");
            return problems;
        }

        List<string> missingLuaExport = new List<string>();
        foreach (string assetPath in RequiredLuaAssets)
        {
            string abs = Path.Combine(Application.dataPath, assetPath.Substring("Assets/".Length));
            if (!File.Exists(abs) || new FileInfo(abs).Length == 0)
                missingLuaExport.Add(assetPath);
        }
        if (missingLuaExport.Count > 0)
        {
            problems.Add(Tag + " Lua 导出后缺少入口脚本: " + string.Join(", ", missingLuaExport.ToArray()) +
                         "（源目录 Assets/Main/LuaScripts 是否存在？导出目录 " +
                         Path.Combine(Application.dataPath, "Main/LuaTxt") + "）");
            return problems;
        }

        VEngine.Editor.Settings settings;
        try
        {
            settings = VEngine.Editor.Settings.GetDefaultSettings();
        }
        catch (Exception e)
        {
            problems.Add(Tag + " 读取 XAsset 默认配置失败: " + e.Message);
            return problems;
        }

        if (settings == null || settings.manifests == null || settings.manifests.Count == 0)
        {
            problems.Add(Tag + " XAsset 默认配置没有 manifests（" +
                         VEngine.Editor.Settings.GetDataPath("DefaultSettings.asset") + "）");
            return problems;
        }
        foreach (VEngine.Editor.Manifest manifest in settings.manifests)
        {
            if (manifest == null)
            {
                problems.Add(Tag + " XAsset manifests 含空引用，请先在 XASSET/Groups 修复");
                return problems;
            }
        }

        try
        {
            Debug.Log(Tag + " 开始构建 AB 资源（目标 " + expectedTarget + " / 平台目录 " + platformName + "）");
            VEngine.Editor.BuildScript.BuildBundles();
            Debug.Log(Tag + " 开始复制首包资源到 StreamingAssets");
            VEngine.Editor.BuildScript.CopyToStreamingAssets();
        }
        catch (Exception e)
        {
            problems.Add(Tag + " 构建/复制 AB 资源异常: " + e);
            return problems;
        }

        // CopyToStreamingAssets 内部会 AssetDatabase.Refresh，ScriptableObject 可能被销毁重建，
        // 后续校验一律重新读取当前实例，避免旧 Manifest 引用触发 MissingReferenceException
        settings = VEngine.Editor.Settings.GetDefaultSettings();
        if (settings == null || settings.manifests == null || settings.manifests.Count == 0)
        {
            problems.Add(Tag + " Refresh 后重新读取 XAsset 默认配置失败或 manifests 为空");
            return problems;
        }
        foreach (VEngine.Editor.Manifest manifest in settings.manifests)
        {
            if (manifest == null)
            {
                problems.Add(Tag + " Refresh 后 XAsset manifests 含已销毁的 Manifest 引用，请关闭 XASSET/Groups 窗口后重试");
                return problems;
            }
        }

        // BuildBundles_Internal 内部 catch 了 BuildAssetBundles 异常并只打日志，
        // 因此这里用实际产物兜底校验，避免「构建报告 Success 但资源为空」
        string buildPath = VEngine.Editor.EditorUtility.PlatformBuildPath;
        if (!Directory.Exists(buildPath) ||
            Directory.GetFiles(buildPath, "*" + settings.bundleExtension).Length == 0)
        {
            problems.Add(Tag + " AB 构建后目录没有 bundle: " + buildPath);
            return problems;
        }

        string streamingDir = Path.Combine(Application.streamingAssetsPath, VEngine.Utility.buildPath);
        List<string> missing = new List<string>();
        foreach (VEngine.Editor.Manifest manifest in settings.manifests)
        {
            string manifestName = manifest.name.ToLower();
            string versionName = VEngine.Manifest.GetVersionFile(manifestName);
            if (!File.Exists(Path.Combine(streamingDir, manifestName)))
                missing.Add(manifestName);
            if (!File.Exists(Path.Combine(streamingDir, versionName)))
                missing.Add(versionName);
        }
        if (missing.Count > 0)
        {
            problems.Add(Tag + " StreamingAssets 缺少清单或版本文件: " +
                         string.Join(", ", missing.ToArray()) + "（目录 " + streamingDir + "）");
            return problems;
        }

        // 清单里必须真的出现 Lua 资产：LuaScript 分组（Assets/Editor/VEngine/Data/Groups/GameRes/LuaScript.asset）
        // 的 assets 若为空或路径写错，CollectAssets 会静默采不到文件，bundle 照常构建成功但运行时 Lua 全部 not found
        List<string> missingLuaAssets = FindMissingLuaAssets(streamingDir);
        if (missingLuaAssets.Count > 0)
        {
            problems.Add(Tag + " 首包清单缺少 Lua 资产: " + string.Join(", ", missingLuaAssets.ToArray()) +
                         "；请确认 XAsset 分组 GameRes/LuaScript 的 assets 已登记文件夹 Assets/Main/LuaTxt" +
                         "（bundleMode=PackByEntry）且已重新执行 Prepare");
            return problems;
        }

        // CopyToStreamingAssets 会把首包清单写入 PlayerSettings.asset；
        // 若 AssetDatabase.Refresh 期间 Manifest 引用失效导致写入不全，运行时仍会黑屏，这里兜底核对
        VEngine.PlayerSettings playerSettings = settings.GetPlayerSettings();
        if (playerSettings == null || playerSettings.manifests == null)
        {
            problems.Add(Tag + " 首包配置 " + settings.playerSettingsResources + " 缺少 manifests 字段");
            return problems;
        }
        foreach (VEngine.Editor.Manifest manifest in settings.manifests)
        {
            string manifestName = manifest.name.ToLower();
            if (!playerSettings.manifests.Exists(m => string.Equals(m, manifestName, StringComparison.OrdinalIgnoreCase)))
                missing.Add("PlayerSettings.manifests:" + manifestName);
        }
        if (missing.Count > 0)
        {
            problems.Add(Tag + " 首包配置未登记清单: " + string.Join(", ", missing.ToArray()));
            return problems;
        }

        Debug.Log(Tag + " 就绪：bundle 目录 " + buildPath + "，首包目录 " + streamingDir);
        return problems;
    }

    /// <summary>
    /// 核对首包清单文本（StreamingAssets/AssetBundles/&lt;manifest&gt;）里是否登记了必需 Lua 资产。
    /// 清单格式：[Directories] 行 "idx=相对路径"（去掉了 Assets/ 前缀）；[Assets] 行 "id,dirIdx/文件名,bundleIdx"。
    /// 返回缺失的资产路径列表（空 = 全部存在）。
    /// </summary>
    public static List<string> FindMissingLuaAssets(string streamingDir)
    {
        List<string> texts = new List<string>();
        try
        {
            if (Directory.Exists(streamingDir))
            {
                foreach (string file in Directory.GetFiles(streamingDir))
                {
                    string name = Path.GetFileName(file);
                    // 只看清单文本：版本文件（*.version）与 bundle（*.bundle）跳过
                    if (name.EndsWith(".version", StringComparison.OrdinalIgnoreCase) ||
                        name.EndsWith(".bundle", StringComparison.OrdinalIgnoreCase)) continue;
                    try { texts.Add(File.ReadAllText(file)); }
                    catch (Exception) { continue; }
                }
            }
        }
        catch (Exception)
        {
            // 读不到就当缺失，由调用方给出明确报错
        }
        return FindMissingLuaAssetsInManifests(texts);
    }

    /// <summary>
    /// 从「清单文本集合」里核对必需 Lua 资产是否登记。
    /// 供目录版（FindMissingLuaAssets）与产物内版（Android APK 的 assets/AssetBundles 清单）共用同一份解析口径。
    /// </summary>
    public static List<string> FindMissingLuaAssetsInManifests(IEnumerable<string> manifestTexts)
    {
        List<string> missing = new List<string>();
        Dictionary<int, string> dirs = new Dictionary<int, string>();
        HashSet<string> assets = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        try
        {
            if (manifestTexts == null) return new List<string>(RequiredLuaAssets);
            foreach (string text in manifestTexts)
            {
                if (string.IsNullOrEmpty(text)) continue;
                if (text.IndexOf("[Assets]", StringComparison.Ordinal) < 0) continue;

                string section = string.Empty;
                using (StringReader reader = new StringReader(text))
                {
                    string line;
                    while ((line = reader.ReadLine()) != null)
                    {
                        if (line.Length == 0) continue;
                        if (line[0] == '[')
                        {
                            section = line.Trim();
                            continue;
                        }
                        if (line[0] == '#' || line.StartsWith("//")) continue;
                        if (section == "[Directories]")
                        {
                            int eq = line.IndexOf('=');
                            int idx;
                            if (eq > 0 && int.TryParse(line.Substring(0, eq), out idx))
                                dirs[idx] = line.Substring(eq + 1);
                        }
                        else if (section == "[Assets]")
                        {
                            // id,dirIdx/文件名,bundleIdx
                            string[] parts = line.Split(',');
                            if (parts.Length < 3) continue;
                            string[] seg = parts[1].Split('/');
                            if (seg.Length < 2) continue;
                            int dirIdx;
                            if (!int.TryParse(seg[0], out dirIdx)) continue;
                            string dirPath;
                            if (!dirs.TryGetValue(dirIdx, out dirPath)) continue;
                            // 清单里目录可能是 "Assets/..." 也可能是去掉前缀的 "Main/..."（ManifestSave 只在
                            // 小写 assets/ 前缀时裁剪），统一补齐成完整资产路径再比较
                            if (!dirPath.StartsWith("Assets/", StringComparison.OrdinalIgnoreCase))
                                dirPath = "Assets/" + dirPath;
                            assets.Add(dirPath + "/" + seg[1]);
                        }
                    }
                }
            }
        }
        catch (Exception)
        {
            // 读不到就当缺失，由调用方给出明确报错
        }

        foreach (string assetPath in RequiredLuaAssets)
        {
            if (!assets.Contains(assetPath)) missing.Add(assetPath);
        }
        return missing;
    }
}
#endif
