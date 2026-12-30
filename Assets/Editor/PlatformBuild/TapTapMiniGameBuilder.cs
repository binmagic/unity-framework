/**
 * [INPUT]: 依赖 TapTapBuildInfo / TapTapArtifactValidator / PackageSetValidator，以及（经反射）com.taptap.minigame 的 TapTapUtil / TapTapBuildWindowHelper / TapTapConvertCore / minihost.editor.UnityUtil
 * [OUTPUT]: 对外提供 TapTapMiniGameBuilder：菜单 Build/渠道工具/TapTap/*（校验 / 构建并导出 / 校验产物）与 Validate() / BuildAll() / ValidateArtifact() 静态入口供 -executeMethod 调用
 * [POS]: Editor 侧 TapTap 小游戏构建器（T2.2）：把 Profile 写进 Assets/TapTapMiniGame/Editor/MiniGameConfig.asset，调插件导出 webgl/+minigame/+两个 zip，再做产物校验
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
#pragma warning disable 0618 // 旧入口兼容：单一配置源已迁移至 BuildTargets.asset
using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Text;
using UnityEditor;
using UnityEngine;

public static class TapTapMiniGameBuilder
{
    public const string ConfigAssetPath = "Assets/TapTapMiniGame/Editor/MiniGameConfig.asset";
    private const string DefaultOutputRoot = "../TapTapBuild";

    // ===== 菜单 =====

    [MenuItem("Build/渠道工具/TapTap/1. 校验（集合 + 宏 + 配置）", false, 2100)]
    public static void MenuValidate()
    {
        TapTapBuildInfo info = TapTapBuildInfo.LoadOrDefault();
        List<string> problems = Validate(info);
        if (problems.Count == 0)
        {
            Debug.Log("[TapTapMiniGameBuilder] 校验通过");
            EditorUtility.DisplayDialog("校验通过", "Package 集合 / 宏 / Profile / 插件均就绪，可以执行「Build/渠道工具/TapTap/2. 构建并导出（生成 game.zip）」。", "确定");
        }
        else
        {
            Debug.LogError("[TapTapMiniGameBuilder] 校验失败:\n- " + string.Join("\n- ", problems.ToArray()));
            EditorUtility.DisplayDialog("校验失败", string.Join("\n", problems.ToArray()), "确定");
        }
    }

    [MenuItem("Build/渠道工具/TapTap/2. 构建并导出（生成 game.zip）", false, 2110)]
    public static void MenuBuild()
    {
        TapTapBuildInfo info = TapTapBuildInfo.LoadOrDefault();
        List<string> problems = Validate(info);
        if (problems.Count > 0)
        {
            Debug.LogError("[TapTapMiniGameBuilder] 校验失败:\n- " + string.Join("\n- ", problems.ToArray()));
            EditorUtility.DisplayDialog("校验失败", string.Join("\n", problems.ToArray()), "确定");
            return;
        }

        string dst = ResolveDst(info.dst);
        List<string> buildProblems;
        bool ok = Build(dst, info, out buildProblems);
        if (!ok)
        {
            Debug.LogError("[TapTapMiniGameBuilder] 构建/校验失败:\n- " + string.Join("\n- ", buildProblems.ToArray()));
            EditorUtility.DisplayDialog("构建失败", string.Join("\n", buildProblems.ToArray()), "确定");
            return;
        }

        EditorUtility.DisplayDialog("构建完成",
            "TapTap 导出完成: " + dst + "\n\n" + string.Join("\n", buildProblems.ToArray()), "确定");
    }

    [MenuItem("Build/渠道工具/TapTap/3. 校验产物...", false, 2120)]
    public static void MenuValidateArtifact()
    {
        string dir = EditorUtility.OpenFolderPanel("选择 TapTap 导出目录（含 game.zip / game.json）", DefaultOutputRoot, "");
        if (string.IsNullOrEmpty(dir)) return;

        TapTapBuildInfo info = TapTapBuildInfo.LoadOrDefault();
        TapTapArtifactReport report = TapTapArtifactValidator.Validate(dir, info.orientation, info.cdn);
        if (report.Ok)
        {
            Debug.Log("[TapTapMiniGameBuilder] 产物校验通过: " + dir + "\n" + report.Summary());
            EditorUtility.DisplayDialog("校验通过", report.Summary(), "确定");
        }
        else
        {
            Debug.LogError("[TapTapMiniGameBuilder] 产物校验失败: " + dir + "\n" + report.Summary());
            EditorUtility.DisplayDialog("校验失败", report.Summary(), "确定");
        }
    }

    // ===== 静态入口（CI / 批处理） =====

    /// <summary>构建前校验：集合 / 宏 / Profile / 插件是否就绪（环境项 + Profile 项）</summary>
    public static List<string> Validate(TapTapBuildInfo info)
    {
        List<string> problems = new List<string>();

        List<string> setProblems = PackageSetValidator.ValidateFor("taptap");
        if (setProblems.Count > 0)
        {
            problems.Add("Package 集合不匹配（当前 " + PackageSetValidator.DetectCurrent() + "）: " + string.Join("; ", setProblems.ToArray()));
        }

        string defines = PlayerSettings.GetScriptingDefineSymbolsForGroup(BuildTargetGroup.WebGL) ?? "";
        if (!HasDefine(defines, TapTapBuildInfo.TapTapDefine))
            problems.Add("WebGL 脚本宏缺少 " + TapTapBuildInfo.TapTapDefine + "（先跑 Build/渠道工具/TapTap/1 或 TapTapBuildInfo.ApplyDefineSymbols()）");

        if (info == null)
        {
            problems.Add("TapTapBuildInfo 为空");
        }
        else
        {
            foreach (string e in info.Validate()) problems.Add("Profile 缺失: " + e);
        }

        if (FindType("TapTapMiniGame.TapTapUtil") == null)
            problems.Add("找不到运行中的 TapTap 插件程序集 TapTapMiniGame（com.taptap.minigame 未安装或未完成导入）");

        return problems;
    }

    /// <summary>把 Profile 写进插件配置 Assets/TapTapMiniGame/Editor/MiniGameConfig.asset（ProjectConf / CompileOptions）</summary>
    public static List<string> ApplyBuildInfo(TapTapBuildInfo info)
    {
        List<string> problems = new List<string>();
        string err;
        object conf = GetEditorConf(out err);
        if (conf == null) { problems.Add(err); return problems; }

        try
        {
            object project = GetField(conf, "ProjectConf");
            SetField(project, "Appid", info.appId ?? "");
            SetField(project, "CDN", info.cdn ?? "");
            SetField(project, "DST", ResolveDst(info.dst));
            SetField(project, "Orientation", Enum.ToObject(GetFieldInfo(project, "Orientation").FieldType, info.orientation));
            SetField(project, "assetLoadType", info.assetLoadType);
            SetField(project, "compressDataPackage", info.compressDataPackage);
            SetField(project, "MemorySize", info.memorySize);
            SetField(project, "buildVersion", string.IsNullOrEmpty(info.appVersion) ? Application.version : info.appVersion);
            SetField(project, "buildDescription", info.buildDescription ?? "");

            object compile = GetField(conf, "CompileOptions");
            SetField(compile, "DevelopBuild", info.developBuild);
            SetField(compile, "ScriptDebugging", info.scriptDebugging);

            UnityEngine.Object asset = conf as UnityEngine.Object;
            if (asset != null)
            {
                EditorUtility.SetDirty(asset);
                AssetDatabase.SaveAssets();
            }
            Debug.Log("[TapTapMiniGameBuilder] Profile 已写入 " + ConfigAssetPath + "（Appid=" + info.appId + " DST=" + ResolveDst(info.dst) + " orientation=" + info.orientation + " memory=" + info.memorySize + "MB）");
        }
        catch (Exception e)
        {
            problems.Add("写入 MiniGameConfig.asset 失败: " + e.Message);
        }

        return problems;
    }

    /// <summary>批处理入口：校验 → 写配置 → 调插件导出 → 产物校验；失败时 batchmode 退出码非 0</summary>
    public static void BuildAll()
    {
        Debug.LogWarning("[TapTapMiniGameBuilder] BuildAll 旧入口（读 TapTapBuildInfo）已弃用，请改用 PlatformBuildRunner -buildTargetKey taptap_minigame（单一配置源 BuildTargets.asset）");
        int code = 0;
        try
        {
            TapTapBuildInfo info = TapTapBuildInfo.LoadOrDefault();
            string dstOverride = GetArgValue("-tapTapDst");
            if (!string.IsNullOrEmpty(dstOverride)) info.dst = dstOverride;

            // 仅供本地/CI 试跑：不落盘，只覆盖内存里的 Profile（避免把占位 AppID 写进资产）
            string appIdOverride = GetArgValue("-tapTapAppId");
            if (!string.IsNullOrEmpty(appIdOverride)) info.appId = appIdOverride;
            string cdnOverride = GetArgValue("-tapTapCdn");
            if (!string.IsNullOrEmpty(cdnOverride)) info.cdn = cdnOverride;

            List<string> problems = Validate(info);
            if (problems.Count > 0)
            {
                Debug.LogError("[TapTapMiniGameBuilder] 构建前校验失败:\n- " + string.Join("\n- ", problems.ToArray()));
                code = 1;
                return;
            }

            List<string> applyProblems = ApplyBuildInfo(info);
            if (applyProblems.Count > 0)
            {
                Debug.LogError("[TapTapMiniGameBuilder] 写配置失败:\n- " + string.Join("\n- ", applyProblems.ToArray()));
                code = 1;
                return;
            }

            string dst = ResolveDst(info.dst);
            List<string> buildProblems;
            if (!Build(dst, info, out buildProblems)) code = 1;
            foreach (string line in buildProblems) Debug.Log("[TapTapMiniGameBuilder] " + line);
            Debug.Log("[TapTapMiniGameBuilder] BuildAll 结束 code=" + code);
        }
        catch (Exception e)
        {
            Debug.LogError("[TapTapMiniGameBuilder] BuildAll 异常: " + e);
            code = 1;
        }
        finally
        {
            if (Application.isBatchMode) EditorApplication.Exit(code);
        }
    }

    /// <summary>批处理入口：只校验已有产物（-tapTapArtifactDir &lt;dir&gt;）。旧入口，请优先走 PlatformBuildRunner</summary>
    public static void ValidateArtifact()
    {
        Debug.LogWarning("[TapTapMiniGameBuilder] ValidateArtifact 旧入口读取 TapTapBuildInfo.LoadOrDefault()，请改用 PlatformBuildRunner -buildTargetKey taptap_minigame 按配置源校验");
        TapTapBuildInfo info = TapTapBuildInfo.LoadOrDefault();
        string dir = GetArgValue("-tapTapArtifactDir");
        ValidateArtifactBatch(dir, info.orientation, info.cdn);
    }

    /// <summary>按显式参数校验已有产物，不依赖旧 Profile 资产</summary>
    public static void ValidateArtifactBatch(string dir, int expectedOrientation, string cdn,
        string expectedAppId = null, string expectedVersion = null)
    {
        int code = 0;
        try
        {
            if (string.IsNullOrEmpty(dir)) dir = ResolveDst(DefaultOutputRoot);
            TapTapArtifactReport report = TapTapArtifactValidator.Validate(
                dir, expectedOrientation, cdn, expectedAppId, expectedVersion);
            Debug.Log("[TapTapMiniGameBuilder] ValidateArtifact " + dir + "\n" + report.Summary());
            if (!report.Ok) code = 1;
        }
        catch (Exception e)
        {
            Debug.LogError("[TapTapMiniGameBuilder] ValidateArtifact 异常: " + e);
            code = 1;
        }
        finally
        {
            if (Application.isBatchMode) EditorApplication.Exit(code);
        }
    }

    /// <summary>调插件导出并校验产物。返回 true = 产物校验通过</summary>
    public static bool Build(string dst, TapTapBuildInfo info, out List<string> messages)
    {
        messages = new List<string>();
        try
        {
            // 0. 构建 WebGL 对应的 AB 资源并复制到 StreamingAssets，
            //    插件 DoExport 会把 Assets/StreamingAssets 一并带进 webgl/ 与小游戏包
            List<string> resourceProblems = XAssetResourceBuild.Prepare(BuildTarget.WebGL);
            if (resourceProblems.Count > 0)
            {
                messages.AddRange(resourceProblems);
                return false;
            }

            string err;
            object conf = GetEditorConf(out err);
            if (conf == null) { messages.Add(err); return false; }

            // 1. 更新 WebGL2 选项（插件窗口同款前置步骤）
            Type helper = FindType("TapTapMiniGame.TapTapBuildWindowHelper");
            MethodInfo updateWebgl2 = helper != null ? helper.GetMethod("UpdateWebGL2", BindingFlags.Public | BindingFlags.Static) : null;
            if (updateWebgl2 == null) { messages.Add("插件缺少 TapTapBuildWindowHelper.UpdateWebGL2（版本不匹配？）"); return false; }
            updateWebgl2.Invoke(null, null);

            // 2. config.buildOptions = UnityUtil.GetBuildOptions(config)
            Type unityUtil = FindType("minihost.editor.UnityUtil");
            MethodInfo getBuildOptions = FindMethod(unityUtil, "GetBuildOptions", 1);
            if (getBuildOptions == null) { messages.Add("插件缺少 minihost.editor.UnityUtil.GetBuildOptions"); return false; }
            object buildOptions = getBuildOptions.Invoke(null, new object[] { conf });
            SetField(conf, "buildOptions", buildOptions);

            // 3. 与 BuildTapTapMiniGame 同口径：IL2CPP 才支持 Wasm 分包。
            //    注意必须显式查 BuildTargetGroup.WebGL——批处理下 selectedBuildTargetGroup 可能停在 Standalone，
            //    第一次实跑因此把 isSupportWasmSplit 判成了 false（game.json 写成 false）
            bool isSupportWasmSplit = PlayerSettings.GetScriptingBackend(BuildTargetGroup.WebGL) == ScriptingImplementation.IL2CPP;
            Debug.Log("[TapTapMiniGameBuilder] 开始导出 dst=" + dst + " isSupportWasmSplit=" + isSupportWasmSplit + " buildOptions=" + buildOptions);

            Type convertCore = FindType("TapTapMiniGame.TapTapConvertCore");
            MethodInfo doExport = FindMethod(convertCore, "DoExport", 2);
            if (doExport == null) { messages.Add("插件缺少 TapTapConvertCore.DoExport"); return false; }

            bool exitGui = false;
            try
            {
                doExport.Invoke(null, new object[] { conf, isSupportWasmSplit });
            }
            catch (TargetInvocationException tie)
            {
                // 无头/窗口下导出末尾可能抛 ExitGUIException，以产物是否存在为准
                if (tie.InnerException is ExitGUIException)
                {
                    exitGui = true;
                    Debug.Log("[TapTapMiniGameBuilder] 导出末尾抛出 ExitGUIException，按成功处理，转产物校验");
                }
                else
                {
                    messages.Add("导出异常: " + (tie.InnerException != null ? tie.InnerException.ToString() : tie.Message));
                    return false;
                }
            }

            if (exitGui) messages.Add("导出末尾抛出了 ExitGUIException（已视为成功，以产物校验为准）");

            // 4. 产物校验（含 appId / productVersion 与 Profile 对账，防止旧包或错渠道 ID 出包）
            TapTapArtifactReport report = TapTapArtifactValidator.Validate(
                dst, info.orientation, info.cdn, info.appId, info.appVersion);
            Debug.Log("[TapTapMiniGameBuilder] 产物校验 " + dst + "\n" + report.Summary());
            messages.Add("产物校验: " + report.Summary());
            foreach (string w in report.Warnings) Debug.LogWarning("[TapTapMiniGameBuilder] " + w);
            return report.Ok;
        }
        catch (Exception e)
        {
            messages.Add("构建异常: " + e);
            return false;
        }
    }

    // ===== 工具 =====

    public static string ResolveDst(string dst)
    {
        if (string.IsNullOrEmpty(dst)) return Path.Combine("..", "TapTapBuild");
        if (Path.IsPathRooted(dst)) return Path.GetFullPath(dst);
        string projectRoot = Directory.GetParent(Application.dataPath).FullName;
        return Path.GetFullPath(Path.Combine(projectRoot, dst));
    }

    private static string GetArgValue(string name)
    {
        string[] args = Environment.GetCommandLineArgs();
        for (int i = 0; i < args.Length - 1; i++)
        {
            if (args[i] == name) return args[i + 1];
        }
        return null;
    }

    private static bool HasDefine(string defines, string symbol)
    {
        foreach (string s in defines.Split(';'))
        {
            if (s.Trim() == symbol) return true;
        }
        return false;
    }

    private static Type FindType(string fullName)
    {
        foreach (Assembly asm in AppDomain.CurrentDomain.GetAssemblies())
        {
            Type t = asm.GetType(fullName, false);
            if (t != null) return t;
        }
        return null;
    }

    private static MethodInfo FindMethod(Type type, string name, int paramCount)
    {
        if (type == null) return null;
        foreach (MethodInfo m in type.GetMethods(BindingFlags.Public | BindingFlags.Static))
        {
            if (m.Name == name && m.GetParameters().Length == paramCount) return m;
        }
        return null;
    }

    // TapTapUtil.GetEditorConf(bool force = false)：首次调用会 Init()，把包里的 MiniGameConfig.asset 拷到 Assets/TapTapMiniGame/Editor/
    private static object GetEditorConf(out string error)
    {
        error = null;
        Type util = FindType("TapTapMiniGame.TapTapUtil");
        if (util == null)
        {
            error = "未找到 TapTapMiniGame.TapTapUtil（com.taptap.minigame 未安装）";
            return null;
        }
        MethodInfo m = FindMethod(util, "GetEditorConf", 1);
        if (m == null)
        {
            error = "TapTapUtil.GetEditorConf(bool) 签名与预期不符";
            return null;
        }
        try
        {
            object conf = m.Invoke(null, new object[] { false });
            if (conf == null) error = "TapTapUtil.GetEditorConf 返回 null";
            return conf;
        }
        catch (Exception e)
        {
            error = "TapTapUtil.GetEditorConf 异常: " + (e.InnerException != null ? e.InnerException.Message : e.Message);
            return null;
        }
    }

    private static FieldInfo GetFieldInfo(object obj, string name)
    {
        FieldInfo f = obj.GetType().GetField(name, BindingFlags.Public | BindingFlags.Instance);
        if (f == null) throw new MissingFieldException(obj.GetType().FullName, name);
        return f;
    }

    private static object GetField(object obj, string name)
    {
        FieldInfo f = GetFieldInfo(obj, name);
        object value = f.GetValue(obj);
        if (value == null) throw new MissingFieldException(obj.GetType().FullName + "." + name + " 为 null");
        return value;
    }

    private static void SetField(object obj, string name, object value)
    {
        GetFieldInfo(obj, name).SetValue(obj, value);
    }
}
#endif
