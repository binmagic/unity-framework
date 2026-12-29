/**
 * [INPUT]: 依赖 BuildTargetCatalog / BuildTargetConfig / PlatformBuildRunner（internal 的目标映射与 ApplySettings）/
 *          PackageSetValidator / PlatformPackageIsolation / TapTapMiniGameBuilder；UnityEditor 的 EditorUserBuildSettings / PlayerSettings
 * [OUTPUT]: 对外提供 PlatformSwitcher：SwitchTo(key) 统一切换平台、CurrentKey()、CaptureBaselineIfNeeded() / RestoreBaseline()、
 *          动态菜单注册（Build/Platform/切换到/*、Build/Platform/构建/*）与菜单 Build/Platform/9. 还原 ProjectSettings 基线
 * [POS]: 「切平台」的唯一实现。切换 = 切活动构建目标 + 持久应用该档位的宏 / bundleId / productName + 落地平台专属配置资产
 *        + 执行该档位的平台钩子脚本（PlatformHookRunner），切完工程就停在该平台状态；
 *        这与构建路径的「临时应用 + 快照还原」是两套语义，但共用 PlatformBuildRunner.ApplySettings
 *        同一份实现，避免「切换后的状态」与「构建时的状态」漂移。
 *        Package 集合不在 Unity 运行中改（manifest 会被 Package Manager 写回 / Library 被锁）：平台包已按宏隔离时免切集合；
 *        未隔离且集合不匹配时直接报错并给出 Tools/switch_platform.sh 命令，由用户决定是否重启。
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
        /// <summary>需要关闭 Unity 走脚本切 Package 集合才能完成</summary>
        public bool needsRestart;

        public bool Ok { get { return errors.Count == 0; } }

        public string ToText()
        {
            StringBuilder sb = new StringBuilder();
            if (errors.Count > 0) sb.AppendLine("【错误】\n- " + string.Join("\n- ", errors.ToArray()));
            if (warnings.Count > 0) sb.AppendLine("【警告】\n- " + string.Join("\n- ", warnings.ToArray()));
            if (messages.Count > 0) sb.AppendLine("【已执行】\n- " + string.Join("\n- ", messages.ToArray()));
            if (needsRestart) sb.AppendLine("\n需要重启：关闭 Unity 后执行 Tools/switch_platform.sh <targetKey> 切 Package 集合。");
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
            r.errors.Add("配置里没有档位 " + key + "（请先执行 Build/Platform/2. 生成/刷新 BuildTargets.asset）");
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

        // 2) Package 集合：已按宏隔离的平台包常驻工程，不需要切集合；
        //    未隔离且集合不匹配时，Unity 运行中不能安全改 Packages/manifest.json —— 报错并给出脚本命令
        string checkSet = config.packageSet == "taptap_app" ? "base" : config.packageSet;
        List<string> setProblems = PackageSetValidator.ValidateFor(checkSet);
        if (setProblems.Count > 0)
        {
            r.errors.Add("Package 集合不匹配（当前 " + PackageSetValidator.DetectCurrent() + "，需要 " +
                         config.packageSet + "）: " + string.Join("; ", setProblems.ToArray()));
            r.errors.Add("Unity 运行中改 Packages/manifest.json 会被 Package Manager 写回；请关闭 Unity 后执行：" +
                         "bash Tools/switch_platform.sh " + key);
            r.needsRestart = true;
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
        r.messages.Add("已应用 " + group + " 组宏 / bundleId / productName（持久生效，不随构建还原）");

        // 7) 平台专属配置资产
        ApplyPlatformSpecificAssets(config, r);

        // 8) 平台钩子脚本（Tools/platform_hooks/<TargetKey>.py 或配置里的 postSwitchScript）
        //    钩子失败只进 warnings：切换到这里已经完成，回滚反而会留下半切换状态。
        PlatformHookRunner.RunForTarget(key, config, r);

        // 9) 记录当前档位（面板与脚本都读它）
        WriteCurrent(key);
        r.messages.Add("当前档位 -> " + key + "（" + config.displayName + "）");
        r.messages.Add("Unity 会重新编译脚本，请等待编译结束再操作。");
        return r;
    }

    private static void ApplyPlatformSpecificAssets(BuildTargetConfig config, SwitchResult r)
    {
        if (config.targetKey == BuildTargetKey.TapTapMiniGame)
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
            return;
        }

        r.messages.Add("该档位没有需要落地的平台专属配置资产");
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

        WriteJson(BaselineFile, JsonUtility.ToJson(b, true));
        Debug.Log("[PlatformSwitcher] 已记录 ProjectSettings 基线（" + b.capturedAt + "），可用 Build/Platform/9 还原");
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
        AssetDatabase.SaveAssets();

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
                Debug.LogWarning("[PlatformSwitcher] 动态菜单注册失败，已降级为档位面板（Build/Platform/8）: " + e.Message);
            }
        }
    }

    /// <summary>按当前 BuildTargets.asset 重新生成「切换到 / 构建」子菜单；可重复调用</summary>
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
        MethodInfo remove = null;
        foreach (MethodInfo m in menuType.GetMethods(BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic))
        {
            if (m.Name != "RemoveMenuItem") continue;
            ParameterInfo[] ps = m.GetParameters();
            if (ps.Length == 1 && ps[0].ParameterType == typeof(string)) { remove = m; break; }
        }

        // 先清掉上一次注册的路径（跨域重载后静态列表已丢，所以记在文件里），避免档位改名后留下死菜单
        foreach (string old in ReadRegisteredMenus())
        {
            if (remove == null) break;
            try { remove.Invoke(null, new object[] { old }); } catch (Exception) { /* 删不掉只影响菜单去重 */ }
        }

        List<string> registered = new List<string>();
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
                            "Build/Platform/切换到/" + label, 200 + index, registered);
                AddMenuItem(add, entry, "OnBuild", "OnValidateBuild",
                            "Build/Platform/构建/" + label, 300 + index, registered);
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

    /// <summary>切回默认档位（Windows 官方独立客户端）。与动态菜单里的「切换到」走同一个 SwitchTo。</summary>
    [MenuItem("Build/Platform/0. 切回默认档位（Windows）")]
    public static void MenuSwitchDefault()
    {
        Report(SwitchTo(BuildTargetCatalog.DefaultKey), "切回默认档位");
    }

    [MenuItem("Build/Platform/8. 平台档位面板…")]
    public static void MenuOpenPanel()
    {
        PlatformSwitchWindow.Open();
    }

    [MenuItem("Build/Platform/9. 还原 ProjectSettings 基线")]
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
