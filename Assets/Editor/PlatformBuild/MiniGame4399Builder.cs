/**
 * [INPUT]: 依赖 MiniGame4399BuildInfo(BuildProfile)、Templates/minigame4399.game.js.template、LitJson，以及 4399 官方单文件 SDK
 * [OUTPUT]: 对外提供 MiniGame4399Builder：菜单 Build/渠道工具/4399/*（构建 WebGL / 注入 SDK 到已转换产物 / 校验产物）与 Inject/Validate 静态入口供 CI 调用
 * [POS]: Editor 侧 4399 构建后处理器：把 DHMiniSDK 注入 game.js 顶部、拷贝单文件 SDK、写 dh-sdk-version.txt 并做产物校验
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using UnityEditor;
using UnityEngine;

public static class MiniGame4399Builder
{
    public const string TemplatePath = "Assets/Editor/PlatformBuild/Templates/minigame4399.game.js.template";
    public const string SdkVersionFileName = "dh-sdk-version.txt";
    private const string MarkerBegin = "// ===== BEGIN DH MiniSDK";
    private const string PlaceholderOptions = "__DH_SDK_OPTIONS__";
    private const string PlaceholderSdkFile = "__DH_SDK_JS_FILE__";
    private const string DefaultOutputRoot = "../4399_build";

    [MenuItem("Build/渠道工具/4399/1. Build WebGL (4399 define)", false, 2200)]
    public static void MenuBuildWebGL()
    {
        string outputPath = EditorUtility.SaveFolderPanel("选择 4399 WebGL 输出目录", DefaultOutputRoot, "4399_webgl");
        if (string.IsNullOrEmpty(outputPath)) return;

        string error = BuildWebGL(outputPath);
        if (!string.IsNullOrEmpty(error))
        {
            EditorUtility.DisplayDialog("构建失败", error, "确定");
            return;
        }

        EditorUtility.DisplayDialog("构建完成",
            "WebGL 产物: " + outputPath + "\n\n下一步：用 4399 转换工具产出含 game.js 的工程，再执行「Build/渠道工具/4399/2. 注入 SDK 到已转换产物…」。", "确定");
    }

    [MenuItem("Build/渠道工具/4399/2. 注入 SDK 到已转换产物...", false, 2210)]
    public static void MenuInject()
    {
        string dir = EditorUtility.OpenFolderPanel("选择 4399 转换工具产出的目录（含 game.js）", DefaultOutputRoot, "");
        if (string.IsNullOrEmpty(dir)) return;

        MiniGame4399BuildInfo info = MiniGame4399BuildInfo.LoadOrDefault();
        List<string> errors = info.Validate();
        if (errors.Count > 0)
        {
            EditorUtility.DisplayDialog("配置不完整",
                "请先创建 Profile（Assets/Editor/PlatformBuild/MiniGame4399BuildInfo.asset，菜单 Create > MiniGame > 4399 Build Info）并补齐：\n\n- " + string.Join("\n- ", errors), "确定");
            return;
        }

        List<string> problems = Inject(dir, info);
        if (problems.Count > 0)
        {
            Debug.LogError("[MiniGame4399Builder] 注入/校验发现问题:\n- " + string.Join("\n- ", problems));
            EditorUtility.DisplayDialog("注入完成但校验未通过", string.Join("\n", problems), "确定");
            return;
        }

        EditorUtility.DisplayDialog("注入完成", "DHMiniSDK 已注入 game.js，产物校验通过。\n\n" + dir, "确定");
    }

    [MenuItem("Build/渠道工具/4399/3. 校验产物...", false, 2220)]
    public static void MenuValidate()
    {
        string dir = EditorUtility.OpenFolderPanel("选择待校验的 4399 产物目录", DefaultOutputRoot, "");
        if (string.IsNullOrEmpty(dir)) return;

        MiniGame4399BuildInfo info = MiniGame4399BuildInfo.LoadOrDefault();
        List<string> problems = Validate(dir, info);
        if (problems.Count == 0)
        {
            Debug.Log("[MiniGame4399Builder] 产物校验通过: " + dir);
            EditorUtility.DisplayDialog("校验通过", dir, "确定");
        }
        else
        {
            Debug.LogError("[MiniGame4399Builder] 产物校验失败:\n- " + string.Join("\n- ", problems));
            EditorUtility.DisplayDialog("校验失败", string.Join("\n", problems), "确定");
        }
    }

    // ===== 静态入口（CI / 批处理） =====

    /// <summary>构建 4399 用 WebGL 产物；返回 null 表示成功，否则返回错误说明</summary>
    public static string BuildWebGL(string outputPath)
    {
        List<string> setProblems = PackageSetValidator.ValidateFor("4399");
        if (setProblems.Count > 0)
        {
            return "Package 集合不匹配（当前 " + PackageSetValidator.DetectCurrent() + "）: " +
                   string.Join("; ", setProblems.ToArray());
        }

        if (Directory.Exists(outputPath)) Directory.Delete(outputPath, true);
        Directory.CreateDirectory(outputPath);

        List<string> scenes = new List<string>();
        foreach (EditorBuildSettingsScene s in EditorBuildSettings.scenes)
        {
            if (s.enabled) scenes.Add(s.path);
        }

        BuildPlayerOptions options = new BuildPlayerOptions
        {
            scenes = scenes.ToArray(),
            locationPathName = outputPath,
            target = BuildTarget.WebGL,
            options = BuildOptions.None
        };

        UnityEditor.Build.Reporting.BuildReport report = BuildPipeline.BuildPlayer(options);
        if (report.summary.result != UnityEditor.Build.Reporting.BuildResult.Succeeded)
            return "WebGL 构建失败: " + report.summary.result;

        Debug.Log("[MiniGame4399Builder] WebGL 构建成功: " + outputPath);
        return null;
    }

    /// <summary>把 SDK 注入已转换产物的 game.js，返回剩余问题列表（空=通过）</summary>
    public static List<string> Inject(string dir, MiniGame4399BuildInfo info)
    {
        List<string> problems = new List<string>();
        string gameJsPath = Path.Combine(dir, "game.js");
        if (!File.Exists(gameJsPath))
        {
            problems.Add("目录下没有 game.js（先用 4399 转换工具转换得到）");
            return problems;
        }

        string sdkSrc = info.dhMiniSdkFile != null ? AssetDatabase.GetAssetPath(info.dhMiniSdkFile) : "";
        if (string.IsNullOrEmpty(sdkSrc) || !File.Exists(sdkSrc))
        {
            problems.Add("dhMiniSdkFile 指向的 4399 SDK 文件不存在");
            return problems;
        }

        string sdkFileName = Path.GetFileName(sdkSrc);
        string sdkDst = Path.Combine(dir, sdkFileName);
        if (!string.Equals(Path.GetFullPath(sdkSrc), Path.GetFullPath(sdkDst), StringComparison.OrdinalIgnoreCase))
            File.Copy(sdkSrc, sdkDst, true);

        string gameJs = File.ReadAllText(gameJsPath, Encoding.UTF8);

        // 幂等：已注入过则刷新注入段之前的内容保持不变，直接跳到校验
        if (!gameJs.Contains(MarkerBegin))
        {
            string template = File.ReadAllText(TemplatePath, Encoding.UTF8);
            string rendered = template
                .Replace(PlaceholderSdkFile, sdkFileName)
                .Replace(PlaceholderOptions, BuildOptionsJson(info));

            StringBuilder sb = new StringBuilder();
            sb.Append(rendered);
            sb.Append('\n');
            sb.Append(gameJs);
            File.WriteAllText(gameJsPath, sb.ToString(), new UTF8Encoding(false));
            Debug.Log("[MiniGame4399Builder] DHMiniSDK 已注入 game.js 顶部: " + sdkFileName);
        }
        else
        {
            Debug.Log("[MiniGame4399Builder] game.js 已包含注入段，跳过注入");
        }

        WriteSdkVersionFile(dir, sdkFileName, sdkDst, info);
        problems.AddRange(Validate(dir, info));
        return problems;
    }

    /// <summary>产物校验：注入段/占位符/句柄/禁用 API/SDK 版本与校验和</summary>
    public static List<string> Validate(string dir, MiniGame4399BuildInfo info)
    {
        List<string> problems = new List<string>();
        string gameJsPath = Path.Combine(dir, "game.js");
        if (!File.Exists(gameJsPath))
        {
            problems.Add("缺少 game.js");
            return problems;
        }

        string gameJs = File.ReadAllText(gameJsPath, Encoding.UTF8);

        if (!gameJs.Contains(MarkerBegin))
            problems.Add("game.js 顶部缺少 DHMiniSDK 注入段（未执行注入？）");
        if (!gameJs.Contains("__DH_SDK__"))
            problems.Add("game.js 未赋值 globalThis.__DH_SDK__（C# 侧 jslib 的 DH4399.sdk() 读不到句柄）");
        if (!gameJs.Contains("_dhSdk"))
            problems.Add("game.js 未赋值 globalThis._dhSdk（官方静态检测器的 SDK 别名，缺失会降级为待人工复核）");
        if (!gameJs.Contains("DHMiniSDK ="))
            problems.Add("game.js 未挂载 globalThis.DHMiniSDK 类（官方 Unity 适配模式要求）");
        if (!gameJs.Contains("new DHMiniSDK("))
            problems.Add("game.js 未执行 new DHMiniSDK(...)（必须最先初始化，否则心跳与埋点晚于 Unity 初始化）");
        if (gameJs.Contains(PlaceholderOptions) || gameJs.Contains(PlaceholderSdkFile))
            problems.Add("game.js 仍有未替换的占位符（__DH_SDK_OPTIONS__ / __DH_SDK_JS_FILE__）");

        // 注入段必须在最前（除注释/空行），否则 4399 心跳与埋点会晚于 Unity 初始化
        int markerIndex = gameJs.IndexOf(MarkerBegin, StringComparison.Ordinal);
        if (markerIndex > 0)
        {
            string before = gameJs.Substring(0, markerIndex);
            if (Regex.IsMatch(before, @"[^\s]"))
                problems.Add("DHMiniSDK 注入段不在 game.js 最前，前面已有可执行/声明代码");
        }

        // 4399 包不允许 wx./tt./tap.（要求前缀不是标识符的一部分，避免误报）
        MatchCollection forbidden = Regex.Matches(gameJs, @"(?<![A-Za-z0-9_$])(wx|tt|tap)\.");
        if (forbidden.Count > 0)
        {
            List<string> hits = new List<string>();
            foreach (Match m in forbidden)
            {
                string token = m.Value;
                if (!hits.Contains(token)) hits.Add(token);
            }
            problems.Add("game.js 出现禁用运行时调用「" + string.Join("/", hits.ToArray()) + "」（4399 运行时为 gamebox.* / __DH_SDK__）");
        }

        // SDK 文件与版本记录
        string sdkPath = null;
        string[] candidates = Directory.GetFiles(dir, "dh-mini-sdk-for-4399-*.js", SearchOption.TopDirectoryOnly);
        if (candidates.Length > 0) sdkPath = candidates[0];
        if (sdkPath == null)
        {
            problems.Add("目录下缺少 dh-mini-sdk-for-4399-x.x.x.js");
        }
        else
        {
            string versionFile = Path.Combine(dir, SdkVersionFileName);
            if (!File.Exists(versionFile))
            {
                problems.Add("缺少 " + SdkVersionFileName);
            }
            else
            {
                string recorded = File.ReadAllText(versionFile, Encoding.UTF8);
                string actualHash = Sha256Hex(sdkPath);
                if (!recorded.Contains(actualHash))
                    problems.Add(SdkVersionFileName + " 的 sha256 与实际 SDK 文件不一致（被手工替换过？）");
                if (info != null && !string.IsNullOrEmpty(info.dhMiniSdkVersion) && !recorded.Contains("version=" + info.dhMiniSdkVersion))
                    problems.Add(SdkVersionFileName + " 记录的版本与 Profile(" + info.dhMiniSdkVersion + ") 不一致");
            }
        }

        if (info != null)
        {
            List<string> infoErrors = info.Validate();
            foreach (string e in infoErrors)
                problems.Add("Profile 缺失: " + e);
        }

        return problems;
    }

    // 编辑器程序集里同时存在内嵌与 dll 两份 LitJson，JsonData 会歧义，这里手工拼 JSON
    private static string BuildOptionsJson(MiniGame4399BuildInfo info)
    {
        string appVersion = string.IsNullOrEmpty(info.appVersion) ? Application.version : info.appVersion;

        StringBuilder sb = new StringBuilder();
        sb.Append('{');
        sb.Append("\"requests\":{");
        sb.Append("\"login\":\"").Append(JsonEscape(info.reqLogin)).Append("\",");
        sb.Append("\"pay\":\"").Append(JsonEscape(info.reqPay)).Append("\",");
        sb.Append("\"log\":\"").Append(JsonEscape(info.reqLog)).Append("\",");
        sb.Append("\"errorLog\":\"").Append(JsonEscape(info.reqErrorLog)).Append("\"");
        sb.Append("},");
        sb.Append("\"gameAppId\":\"").Append(JsonEscape(info.gameAppId)).Append("\",");
        sb.Append("\"appId\":\"").Append(JsonEscape(info.appId)).Append("\",");
        sb.Append("\"appVersion\":\"").Append(JsonEscape(appVersion)).Append("\",");
        sb.Append("\"packageName\":\"").Append(JsonEscape(info.packageName)).Append("\",");
        sb.Append("\"channel\":").Append(info.channel).Append(',');
        sb.Append("\"mainChannel\":").Append(info.mainChannel).Append(',');
        sb.Append("\"secondChannel\":").Append(info.secondChannel).Append(',');
        sb.Append("\"heartbeatEnable\":").Append(info.heartbeatEnable ? "true" : "false");
        sb.Append('}');
        return sb.ToString();
    }

    private static string JsonEscape(string s)
    {
        if (string.IsNullOrEmpty(s)) return "";
        StringBuilder sb = new StringBuilder(s.Length);
        foreach (char c in s)
        {
            switch (c)
            {
                case '\\': sb.Append("\\\\"); break;
                case '"': sb.Append("\\\""); break;
                case '\n': sb.Append("\\n"); break;
                case '\r': sb.Append("\\r"); break;
                case '\t': sb.Append("\\t"); break;
                default: sb.Append(c); break;
            }
        }
        return sb.ToString();
    }

    private static void WriteSdkVersionFile(string dir, string sdkFileName, string sdkPath, MiniGame4399BuildInfo info)
    {
        StringBuilder sb = new StringBuilder();
        sb.AppendLine("dh-mini-sdk-for-4399");
        sb.AppendLine("version=" + info.dhMiniSdkVersion);
        sb.AppendLine("file=" + sdkFileName);
        sb.AppendLine("sha256=" + Sha256Hex(sdkPath));
        sb.AppendLine("builtAtUtc=" + DateTime.UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ"));
        File.WriteAllText(Path.Combine(dir, SdkVersionFileName), sb.ToString(), new UTF8Encoding(false));
    }

    private static string Sha256Hex(string filePath)
    {
        using (SHA256 sha = SHA256.Create())
        using (FileStream fs = File.OpenRead(filePath))
        {
            byte[] hash = sha.ComputeHash(fs);
            StringBuilder sb = new StringBuilder(hash.Length * 2);
            foreach (byte b in hash) sb.Append(b.ToString("x2"));
            return sb.ToString();
        }
    }
}
#endif
