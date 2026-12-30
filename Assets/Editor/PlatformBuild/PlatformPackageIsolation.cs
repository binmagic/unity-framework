/**
 * [INPUT]: 依赖 Assets/Editor/PlatformBuild/PlatformPackages.json（平台包注册表）、UnityEditor 的 AssetDatabase / PluginImporter /
 *          PlayerSettings；不 using 任何平台包类型，任意 Package 集合下都可编译
 * [OUTPUT]: 对外提供 PlatformPackageIsolation：LoadRegistry() / Find(key) / Apply(key) / Verify(key) / VerifyAll()
 *          + 菜单 Build/校验检查/3、Build/环境配置/3 与批处理入口 ApplyFromCommandLine / VerifyFromCommandLine
 * [POS]: 「平台包只在做该平台时生效」的唯一实现。平台包以 embedded 形式常驻 Packages/<upmName>（优先于 manifest 同名依赖），
 *        包内每个 asmdef 与托管 dll 都写 defineConstraints=<symbol>；符号不满足时 Unity 既不编译也不引用该程序集/插件，
 *        于是编辑器停在任意活动构建目标都不会报 CS0103（TapTouchInputOverride.cs 找不到 Tap 之类）。
 *        Verify 是构建前硬门禁：SDK 升级后新增的 asmdef/dll 若漏了约束，必须在这里报错而不是等到编译失败。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using UnityEditor;
using UnityEngine;

public static class PlatformPackageIsolation
{
    public const string RegistryAssetPath = "Assets/Editor/PlatformBuild/PlatformPackages.json";

    // ===== 注册表 =====

    [Serializable]
    public sealed class PackageEntry
    {
        public string key = "";
        public string upmName = "";
        public string source = "";
        public string version = "";
        public string symbol = "";
        public string buildTargetName = "";
        public string[] packageSets = new string[0];
        public string embeddedPath = "";
        public string notes = "";
    }

    [Serializable]
    private sealed class Registry
    {
        public PackageEntry[] packages = new PackageEntry[0];
    }
    public static List<PackageEntry> LoadRegistry()
    {
        List<PackageEntry> result = new List<PackageEntry>();
        string path = Path.Combine(ProjectRoot, RegistryAssetPath.Replace('/', Path.DirectorySeparatorChar));
        if (!File.Exists(path))
        {
            Debug.LogError("[PlatformPackageIsolation] 缺少注册表 " + RegistryAssetPath);
            return result;
        }
        Registry registry = JsonUtility.FromJson<Registry>(File.ReadAllText(path, Encoding.UTF8));
        if (registry == null || registry.packages == null) return result;
        foreach (PackageEntry e in registry.packages)
        {
            if (e == null || string.IsNullOrEmpty(e.key)) continue;
            result.Add(e);
        }
        return result;
    }

    public static PackageEntry Find(string key)
    {
        foreach (PackageEntry e in LoadRegistry())
        {
            if (string.Equals(e.key, key, StringComparison.OrdinalIgnoreCase)) return e;
        }
        return null;
    }

    /// <summary>按 packageSet 找注册表条目（档位用 packageSet 关联平台包，不需要新增配置字段）</summary>
    public static PackageEntry FindByPackageSet(string packageSet)
    {
        if (string.IsNullOrEmpty(packageSet)) return null;
        foreach (PackageEntry e in LoadRegistry())
        {
            if (e.packageSets == null) continue;
            foreach (string s in e.packageSets)
            {
                if (string.Equals(s, packageSet, StringComparison.OrdinalIgnoreCase)) return e;
            }
        }
        return null;
    }

    public static string ProjectRoot
    {
        get { return Directory.GetParent(Application.dataPath).FullName; }
    }

    /// <summary>包是否已以 embedded 形式落地（Packages/&lt;upmName&gt; 存在）。未落地时包在 Library/PackageCache，不可改也约束不了。</summary>
    public static bool IsEmbedded(PackageEntry entry)
    {
        return entry != null && Directory.Exists(AbsolutePath(entry.embeddedPath));
    }

    private static string AbsolutePath(string projectRelative)
    {
        return Path.Combine(ProjectRoot, (projectRelative ?? "").Replace('/', Path.DirectorySeparatorChar));
    }

    // ===== Apply =====

    /// <summary>给包内所有 asmdef 与托管 dll 写 defineConstraints；返回问题列表（空 = 成功）</summary>
    public static List<string> Apply(string key)
    {
        List<string> problems = new List<string>();
        PackageEntry entry = Find(key);
        if (entry == null)
        {
            problems.Add("注册表里没有平台包 key=" + key);
            return problems;
        }
        if (string.IsNullOrEmpty(entry.symbol))
        {
            problems.Add("平台包 " + key + " 未配置 symbol");
            return problems;
        }
        if (!IsEmbedded(entry))
        {
            problems.Add("平台包 " + entry.upmName + " 未以 embedded 形式落地（缺 " + entry.embeddedPath +
                         "）；Library/PackageCache 下的包不可改、约束不会生效。" +
                         "请先运行 Tools/vendor_platform_package.sh " + key);
            return problems;
        }

        string root = AbsolutePath(entry.embeddedPath);
        int asmdefCount = 0;
        int dllCount = 0;

        foreach (string file in Directory.GetFiles(root, "*.asmdef", SearchOption.AllDirectories))
        {
            if (IsIgnoredPath(root, file)) continue;
            string error;
            if (!ApplyAsmdef(file, entry.symbol, out error)) problems.Add(error);
            else asmdefCount++;
        }

        foreach (string file in Directory.GetFiles(root, "*.dll", SearchOption.AllDirectories))
        {
            if (IsIgnoredPath(root, file)) continue;
            string assetPath = ToAssetPath(file);
            PluginImporter importer = AssetImporter.GetAtPath(assetPath) as PluginImporter;
            if (importer == null)
            {
                problems.Add("读不到 PluginImporter: " + assetPath);
                continue;
            }
            if (importer.isNativePlugin)
            {
                // 原生插件不支持 defineConstraints（Unity 只对托管插件实现该特性）；跳过并靠平台限定兜底
                Debug.Log("[PlatformPackageIsolation] 跳过原生插件（defineConstraints 对原生插件无效）: " + assetPath);
                continue;
            }
            string[] current = importer.DefineConstraints ?? new string[0];
            if (Array.IndexOf(current, entry.symbol) >= 0) { dllCount++; continue; }
            string[] next = new string[current.Length + 1];
            Array.Copy(current, next, current.Length);
            next[current.Length] = entry.symbol;
            importer.DefineConstraints = next;
            importer.SaveAndReimport();
            dllCount++;
        }

        AssetDatabase.Refresh();
        Debug.Log("[PlatformPackageIsolation] Apply " + key + "：asmdef " + asmdefCount + " 个，托管 dll " + dllCount + " 个，符号 " + entry.symbol);
        return problems;
    }

    private static bool ApplyAsmdef(string file, string symbol, out string error)
    {
        error = null;
        string text = File.ReadAllText(file, Encoding.UTF8);
        if (text.IndexOf("\"" + symbol + "\"", StringComparison.Ordinal) >= 0 &&
            Regex.IsMatch(text, "\"defineConstraints\"\\s*:\\s*\\[[^\\]]*\"" + Regex.Escape(symbol) + "\""))
        {
            return true; // 幂等
        }

        string replaced;
        if (Regex.IsMatch(text, "\"defineConstraints\"\\s*:\\s*\\[\\s*\\]"))
        {
            replaced = Regex.Replace(text, "\"defineConstraints\"\\s*:\\s*\\[\\s*\\]",
                "\"defineConstraints\": [\n        \"" + symbol + "\"\n    ]");
        }
        else if (Regex.IsMatch(text, "\"defineConstraints\"\\s*:\\s*\\[[^\\]]*\\]"))
        {
            // 已有其它约束：追加到数组尾部，保持原有约束不丢
            replaced = Regex.Replace(text, "(\"defineConstraints\"\\s*:\\s*\\[[^\\]]*?)\\]",
                "$1,\n        \"" + symbol + "\"\n    ]");
        }
        else
        {
            error = "asmdef 缺少 defineConstraints 字段，无法安全打补丁: " + file;
            return false;
        }

        File.WriteAllText(file, replaced, new UTF8Encoding(false));
        return true;
    }

    // ===== Verify =====

    /// <summary>校验隔离是否完整；返回问题列表（空 = 通过）。构建前必须为空。</summary>
    public static List<string> Verify(string key)
    {
        List<string> problems = new List<string>();
        PackageEntry entry = Find(key);
        if (entry == null)
        {
            problems.Add("注册表里没有平台包 key=" + key);
            return problems;
        }
        if (!IsEmbedded(entry))
        {
            problems.Add("平台包 " + entry.upmName + " 未以 embedded 形式落地（缺 " + entry.embeddedPath +
                         "）；当前生效的是 Library/PackageCache 里的不可变副本，约束不会生效，" +
                         "编辑器离开 " + entry.buildTargetName + " 目标会编译失败。请运行 Tools/vendor_platform_package.sh " + key);
            return problems;
        }

        string root = AbsolutePath(entry.embeddedPath);
        int checkedAsmdef = 0;
        int checkedDll = 0;

        foreach (string file in Directory.GetFiles(root, "*.asmdef", SearchOption.AllDirectories))
        {
            if (IsIgnoredPath(root, file)) continue;
            checkedAsmdef++;
            string text = File.ReadAllText(file, Encoding.UTF8);
            if (!Regex.IsMatch(text, "\"defineConstraints\"\\s*:\\s*\\[[^\\]]*\"" + Regex.Escape(entry.symbol) + "\""))
                problems.Add("asmdef 缺 defineConstraints=" + entry.symbol + ": " + ToAssetPath(file));
        }

        foreach (string file in Directory.GetFiles(root, "*.dll", SearchOption.AllDirectories))
        {
            if (IsIgnoredPath(root, file)) continue;
            string assetPath = ToAssetPath(file);
            PluginImporter importer = AssetImporter.GetAtPath(assetPath) as PluginImporter;
            if (importer == null)
            {
                problems.Add("读不到 PluginImporter: " + assetPath);
                continue;
            }
            if (importer.isNativePlugin) continue; // 原生插件不支持 defineConstraints
            checkedDll++;
            string[] current = importer.DefineConstraints ?? new string[0];
            if (Array.IndexOf(current, entry.symbol) < 0)
                problems.Add("托管 dll 缺 defineConstraints=" + entry.symbol + ": " + assetPath);
        }

        if (checkedAsmdef == 0 && checkedDll == 0)
            problems.Add("在 " + entry.embeddedPath + " 下没找到任何 asmdef / dll，落地可能不完整");

        // 符号必须只存在于该平台的目标组：漏到别的组会让包在错误平台上被编译
        BuildTargetGroup ownGroup;
        if (TryGetGroup(entry.buildTargetName, out ownGroup))
        {
            foreach (BuildTargetGroup group in RelevantGroups())
            {
                if (group == ownGroup) continue;
                string defines = PlayerSettings.GetScriptingDefineSymbolsForGroup(group) ?? "";
                if (HasSymbol(defines, entry.symbol))
                    problems.Add("符号 " + entry.symbol + " 泄漏到 " + group + " 组（应只在 " + ownGroup +
                                 "）；该组的平台包会被重新编译，隔离失效");
            }
        }
        else
        {
            problems.Add("注册表 buildTargetName 无法识别: " + entry.buildTargetName);
        }

        if (problems.Count == 0)
            Debug.Log("[PlatformPackageIsolation] Verify " + key + " 通过：asmdef " + checkedAsmdef +
                      " / 托管 dll " + checkedDll + "，符号 " + entry.symbol + " 仅在 " + entry.buildTargetName);
        return problems;
    }

    public static List<string> VerifyAll()
    {
        List<string> problems = new List<string>();
        List<PackageEntry> all = LoadRegistry();
        if (all.Count == 0) problems.Add("注册表为空: " + RegistryAssetPath);
        foreach (PackageEntry e in all) problems.AddRange(Verify(e.key));
        return problems;
    }

    /// <summary>档位构建前门禁：按 packageSet 找平台包并校验；未注册平台包的档位直接放行</summary>
    public static List<string> VerifyForPackageSet(string packageSet)
    {
        PackageEntry entry = FindByPackageSet(packageSet);
        if (entry == null) return new List<string>();
        return Verify(entry.key);
    }

    // ===== 工具 =====

    private static IEnumerable<BuildTargetGroup> RelevantGroups()
    {
        yield return BuildTargetGroup.WebGL;
        yield return BuildTargetGroup.Standalone;
        yield return BuildTargetGroup.Android;
        yield return BuildTargetGroup.iOS;
    }

    private static bool TryGetGroup(string buildTargetName, out BuildTargetGroup group)
    {
        string t = (buildTargetName ?? "").Trim();
        if (t == "WebGL") { group = BuildTargetGroup.WebGL; return true; }
        if (t == "Android" || t == "Android+iOS") { group = BuildTargetGroup.Android; return true; }
        if (t == "iOS") { group = BuildTargetGroup.iOS; return true; }
        if (t == "StandaloneWindows64" || t == "StandaloneWindows" || t == "StandaloneWindows32")
        {
            group = BuildTargetGroup.Standalone;
            return true;
        }
        group = BuildTargetGroup.Unknown;
        return false;
    }

    private static bool HasSymbol(string defines, string symbol)
    {
        foreach (string raw in defines.Split(';'))
        {
            if (string.Equals(raw.Trim(), symbol, StringComparison.Ordinal)) return true;
        }
        return false;
    }

    /// <summary>跳过隐藏目录（.Babel / .codex / .github 之类，Unity 本来就不导入）；只判包内相对路径，避免工程根含点号时误伤</summary>
    private static bool IsIgnoredPath(string packageRoot, string absoluteFile)
    {
        if (absoluteFile.Length <= packageRoot.Length) return false;
        string relative = absoluteFile.Substring(packageRoot.Length).Replace('\\', '/');
        foreach (string segment in relative.Split('/'))
        {
            if (segment.StartsWith(".", StringComparison.Ordinal)) return true;
        }
        return false;
    }

    private static string ToAssetPath(string absoluteFile)
    {
        return absoluteFile.Substring(ProjectRoot.Length).Replace('\\', '/').TrimStart('/');
    }

    // ===== 菜单与批处理 =====

    [MenuItem("Build/校验检查/3. 全部平台包隔离", false, 3120)]
    public static void MenuVerifyAll()
    {
        List<string> problems = VerifyAll();
        if (problems.Count == 0)
        {
            EditorUtility.DisplayDialog("平台包隔离", "全部平台包隔离完整。", "确定");
            return;
        }
        string text = string.Join("\n", problems.ToArray());
        Debug.LogError("[PlatformPackageIsolation] 隔离不完整:\n- " + string.Join("\n- ", problems.ToArray()));
        EditorUtility.DisplayDialog("平台包隔离不完整", text, "确定");
    }

    [MenuItem("Build/环境配置/3. 给全部平台包打隔离补丁（按注册表）", false, 4120)]
    public static void MenuApplyAll()
    {
        List<PackageEntry> entries = LoadRegistry();
        if (entries.Count == 0)
        {
            EditorUtility.DisplayDialog("平台包隔离", "注册表 " + RegistryAssetPath + " 里没有任何平台包。", "确定");
            return;
        }

        List<string> problems = new List<string>();
        List<string> applied = new List<string>();
        foreach (PackageEntry e in entries)
        {
            List<string> p = Apply(e.key);
            if (p.Count > 0)
            {
                foreach (string s in p) problems.Add("[" + e.key + "] " + s);
            }
            else
            {
                applied.Add(e.key + "（" + e.upmName + " / " + e.symbol + "）");
            }
        }

        if (problems.Count > 0)
        {
            string text = string.Join("\n", problems.ToArray());
            Debug.LogError("[PlatformPackageIsolation] Apply 失败:\n- " + string.Join("\n- ", problems.ToArray()));
            EditorUtility.DisplayDialog("打补丁失败", text, "确定");
            return;
        }

        string ok = "已按注册表给以下平台包打上 defineConstraints 补丁：\n- " + string.Join("\n- ", applied.ToArray());
        Debug.Log("[PlatformPackageIsolation] " + ok.Replace("\n", " | "));
        EditorUtility.DisplayDialog("平台包隔离", ok, "确定");
    }

    /// <summary>批处理入口：-executeMethod PlatformPackageIsolation.ApplyFromCommandLine -platformPackageKey &lt;key&gt;</summary>
    public static void ApplyFromCommandLine()
    {
        RunFromCommandLine(true);
    }

    /// <summary>批处理入口：-executeMethod PlatformPackageIsolation.VerifyFromCommandLine [-platformPackageKey &lt;key&gt;]</summary>
    public static void VerifyFromCommandLine()
    {
        RunFromCommandLine(false);
    }

    private static void RunFromCommandLine(bool apply)
    {
        int code = 0;
        try
        {
            string key = GetArgValue("-platformPackageKey");
            List<string> problems;
            if (apply)
            {
                if (string.IsNullOrEmpty(key))
                {
                    Debug.LogError("[PlatformPackageIsolation] Apply 需要 -platformPackageKey");
                    code = 1;
                    return;
                }
                problems = Apply(key);
            }
            else
            {
                problems = string.IsNullOrEmpty(key) ? VerifyAll() : Verify(key);
            }

            if (problems.Count > 0)
            {
                Debug.LogError("[PlatformPackageIsolation] " + (apply ? "Apply" : "Verify") + " 失败:\n- " +
                               string.Join("\n- ", problems.ToArray()));
                code = 1;
            }
            else
            {
                Debug.Log("[PlatformPackageIsolation] " + (apply ? "Apply" : "Verify") + " 成功");
            }
        }
        catch (Exception e)
        {
            Debug.LogError("[PlatformPackageIsolation] 异常: " + e);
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
}
#endif
