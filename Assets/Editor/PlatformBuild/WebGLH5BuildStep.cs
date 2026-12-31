/**
 * [INPUT]: 依赖 BuildTargetConfig / BuildContext / IBuildStep（同目录）、XAssetResourceBuild、PackageSetValidator 与 UnityEditor.Build.Reporting
 * [OUTPUT]: 对外提供 WebGLH5BuildStep：webgl_h5 档位的执行步骤（XAssetResourceBuild.Prepare(WebGL) →
 *          BuildPipeline.BuildPlayer → 产物校验 → 生成本机测试脚本与服务器部署配置片段）
 * [POS]: 配置驱动打包中「自有服务器纯 H5 网页」的唯一构建步骤，由 PlatformBuildRunner.ResolveStep 按 targetKey 分派。
 *        产物是 index.html + Build/ + StreamingAssets/AssetBundles 的静态站点目录，不含任何小游戏容器文件
 *        （game.js / game.json），与 TapTap / 微信 / 抖音 / 4399 四类小游戏档位完全隔离。
 *        Unity WebGL 运行时必须用 HTTP(S) 加载 fetch/wasm，不能 file:// 双击 index.html 直接打开；
 *        因此出包自动附带 serve_h5.py / start-local-server.bat(.sh) / nginx.conf.snippet / DEPLOY.md，
 *        本机双击 bat 即可测试，上传整目录到静态服务器/CDN 并套用配置片段即可供客户端直接使用。
 *        隔离口径：宏 WEBGL_H5 与 ExclusivePlatformDefines 互斥；包集合必须是 base，
 *                  且小游戏平台包必须已按 defineConstraints 隔离，否则拒绝构建，防止把小游戏 SDK 编进纯浏览器包。
 *        前置守卫与产物校验失败一律返回明确错误，绝不允许空目录被归档/写 manifest 伪装成功。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.IO;
using UnityEditor;
using UnityEditor.Build.Reporting;
using UnityEngine;

public sealed class WebGLH5BuildStep : IBuildStep
{
    public const string H5Define = "WEBGL_H5";

    private static readonly string[] ForbiddenDefines = BuildForbiddenDefines();

    private static string[] BuildForbiddenDefines()
    {
        List<string> list = new List<string>();
        foreach (string s in BuildTargetConfig.WebGLPlatformDefines)
        {
            if (s != H5Define) list.Add(s);
        }
        list.Add("MINIGAME");
        list.Add("TAPTAP_APP");
        return list.ToArray();
    }

    public string Name { get { return "WebGLH5BuildStep"; } }

    public List<string> Execute(BuildTargetConfig config, BuildContext context)
    {
        List<string> problems = new List<string>();

        if (config.targetKey != BuildTargetKey.WebGLH5)
        {
            problems.Add("WebGLH5BuildStep 只接受 webgl_h5 档位（当前 " + config.targetKey + "）");
            return problems;
        }

        // 1) 输出目录守卫：空路径 Path.GetFullPath("") 会回落工程根，构建/归档都会误伤工程
        if (string.IsNullOrEmpty(context.OutputDir))
        {
            problems.Add("webgl_h5.outputDir 为空：产物目录未配置（拒绝构建以免写到工程根）");
            return problems;
        }
        string outputDir = Path.GetFullPath(context.OutputDir);
        string outputProblem = GuardOutputDir(outputDir);
        if (outputProblem != null)
        {
            problems.Add(outputProblem);
            return problems;
        }

        // 2) 目标与构建支持
        BuildTarget target;
        BuildTargetGroup group;
        if (!PlatformBuildRunner.TryGetBuildTarget(config.buildTargetName, out target) ||
            !PlatformBuildRunner.TryGetBuildTargetGroup(config.buildTargetName, out group) ||
            target != BuildTarget.WebGL || group != BuildTargetGroup.WebGL)
        {
            problems.Add("webgl_h5 只支持 WebGL 构建目标（当前 " + config.buildTargetName + "）");
            return problems;
        }
        if (EditorUserBuildSettings.activeBuildTarget != target)
        {
            problems.Add("活动构建目标是 " + EditorUserBuildSettings.activeBuildTarget +
                         "，webgl_h5 需要 WebGL；请先执行 bash Tools/switch_platform.sh webgl_h5 --open，等编译结束后再构建");
            return problems;
        }
        if (!BuildPipeline.IsBuildTargetSupported(BuildTargetGroup.WebGL, BuildTarget.WebGL))
        {
            problems.Add("当前 Unity 未安装 WebGL Build Support（PlaybackEngines/WebGLSupport），无法出 H5 包");
            return problems;
        }

        // 3) 宏隔离守卫：webgl_h5 与四类小游戏平级互斥，必须定义 WEBGL_H5（装配 PlatformWebGLH5），
        //    且不得混入任何小游戏宏。ForbiddenDefines 由 BuildTargetConfig.WebGLPlatformDefines 派生，
        //    EnsureBuildableNow 已按同一集合拦过互斥宏，这里再核对一次防止静默错包。
        string defines = PlayerSettings.GetScriptingDefineSymbolsForGroup(BuildTargetGroup.WebGL) ?? "";
        HashSet<string> present = SplitDefines(defines);
        if (!present.Contains(H5Define))
        {
            problems.Add("WebGL 组缺少 " + H5Define + " 宏：纯 H5 构建必须定义该符号以装配 PlatformWebGLH5" +
                         "（请先执行 bash Tools/switch_platform.sh webgl_h5 --open）");
            return problems;
        }
        foreach (string forbidden in ForbiddenDefines)
        {
            if (present.Contains(forbidden))
            {
                problems.Add("WebGL 组残留小游戏宏 " + forbidden + "，禁止打进纯 H5 包" +
                             "（请先执行 bash Tools/switch_platform.sh webgl_h5 --open 剔除互斥宏）");
                return problems;
            }
        }

        // 4) 平台包守卫：未隔离的小游戏 SDK 没有 defineConstraints，只要目标组是 WebGL 就会被编进包，
        //    其 jslib 会注册 wx./tap./gamebox 桥接，与纯浏览器运行时冲突。
        if (PackageSetValidator.HasUnisolatedPlatformSdk())
        {
            problems.Add("当前 Package 集合含未按宏隔离的小游戏 SDK，不能出纯 H5 包：" +
                         "请先执行 bash Tools/vendor_platform_package.sh taptap（或 Tools/ci_bootstrap.sh）完成宏隔离");
            return problems;
        }

        // 5) XLua WebGL 源码入口：WebGL 不加载 .dll/.so，缺该翻译单元会导致运行时 Lua 全部不可用
        string xluaEntry = Path.Combine(ProjectRoot, "Assets/Plugins/WebGL/xlua_webgl.cpp");
        if (!File.Exists(xluaEntry))
        {
            problems.Add("缺少 WebGL XLua 编译入口 " + xluaEntry +
                         "（详见 WebGLPlugins/README.md，缺它 Lua 运行时不可用）");
            return problems;
        }

        // 6) XAsset AB 资源：导出 Lua 源码文本（WebGL 用 CopyLuaScripts2LuaTxt，5.3.4 源码编译）→
        //    构建 WebGL 平台 bundle → 复制首包清单到 StreamingAssets。
        //    缺这一步时产物没有 gameres / datatable 清单与 LuaTxt 资产，启动时黑屏 / module not found。
        problems = XAssetResourceBuild.Prepare(BuildTarget.WebGL);
        if (problems.Count > 0) return problems;

        // 7) 场景
        string[] scenes = EnabledScenes();
        if (scenes.Length == 0)
        {
            problems.Add("EditorBuildSettings 里没有启用的场景，无法出包（请至少启用启动场景）");
            return problems;
        }

        Directory.CreateDirectory(outputDir);

        // WebGL 的 locationPathName 是输出目录：Unity 在其中生成 index.html / Build / StreamingAssets
        BuildPlayerOptions options = new BuildPlayerOptions();
        options.scenes = scenes;
        options.locationPathName = outputDir;
        options.target = BuildTarget.WebGL;
        options.targetGroup = BuildTargetGroup.WebGL;
        options.options = BuildOptions.None;

        Debug.Log("[WebGLH5BuildStep] BuildPlayer -> " + outputDir + "（场景 " + scenes.Length + " 个）");
        BuildReport report = BuildPipeline.BuildPlayer(options);
        if (report == null)
        {
            problems.Add("BuildPipeline.BuildPlayer 返回空报告（构建未启动）");
            return problems;
        }
        BuildSummary summary = report.summary;
        if (summary.result != BuildResult.Succeeded)
        {
            problems.Add("H5 网页构建失败: result=" + summary.result + "，errors=" + summary.totalErrors +
                         "，warnings=" + summary.totalWarnings);
            if (summary.result == BuildResult.Unknown && summary.totalErrors == 0)
                problems.Add("  构建报告无 error 明细，通常是编辑器存在脚本编译错误（Console 中的 CSxxxx）或构建被中止；请先修复编译错误再重试");
            AppendReportErrors(report, problems);
            return problems;
        }

        // 8) 产物校验：静态站点三件套 + 首包资源 + Lua 清单兜底
        List<string> artifactProblems = ValidateArtifacts(outputDir);
        if (artifactProblems.Count > 0)
        {
            problems.AddRange(artifactProblems);
            return problems;
        }

        // 9) 生成本机测试辅助脚本与服务器部署配置片段（与产物压缩格式严格一致）
        string encoding = DetectCompressionEncoding(outputDir);
        List<string> helperProblems = GenerateDeploymentHelpers(outputDir, encoding);
        if (helperProblems.Count > 0)
        {
            problems.AddRange(helperProblems);
            return problems;
        }

        context.Messages.Add("H5 产物目录: " + outputDir + "（直接部署此目录到静态服务器 / CDN）");
        context.Messages.Add("入口: index.html；运行时: Build/；首包资源: StreamingAssets/" + VEngine.Utility.buildPath);
        context.Messages.Add("构建目标: WebGL / " + H5Define + " / Unity " + Application.unityVersion +
                             " / 耗时 " + summary.totalTime.TotalSeconds.ToString("F1") + "s");
        context.Messages.Add("本机测试：双击 start-local-server.bat（或执行 python3 serve_h5.py），" +
                             "访问 http://127.0.0.1:8080/；Unity WebGL 不支持 file:// 直接打开 index.html");
        context.Messages.Add("部署要求：产物压缩=" + encoding + "；服务器需为 .wasm 配 application/wasm MIME、" +
                             "为 ." + (encoding == "gzip" ? "gz" : "br") + " 配 Content-Encoding: " + encoding +
                             "（详见 DEPLOY.md / nginx.conf.snippet），并允许 StreamingAssets/AssetBundles 跨域访问；WebSocket 需使用 wss://");
        context.Messages.Add("运行时口径：PlatformWebGLH5 受控降级（无平台登录/支付/广告），MiniGameServices 未装配广告适配器（回 UNSUPPORTED）");
        return problems;
    }

    // ===== 内部 =====

    /// <summary>按实际 Build/ 文件后缀判定产物压缩格式：gzip / br / none</summary>
    private static string DetectCompressionEncoding(string outputDir)
    {
        string buildDir = Path.Combine(outputDir, "Build");
        if (!Directory.Exists(buildDir)) return "none";
        foreach (string file in Directory.GetFiles(buildDir))
        {
            string name = Path.GetFileName(file).ToLowerInvariant();
            if (name.EndsWith(".gz", StringComparison.Ordinal)) return "gzip";
            if (name.EndsWith(".br", StringComparison.Ordinal)) return "br";
        }
        return "none";
    }

    private static string ProjectRoot
    {
        get { return Directory.GetParent(Application.dataPath).FullName; }
    }

    private static HashSet<string> SplitDefines(string defines)
    {
        HashSet<string> set = new HashSet<string>(StringComparer.Ordinal);
        if (string.IsNullOrEmpty(defines)) return set;
        foreach (string raw in defines.Split(';'))
        {
            string s = raw.Trim();
            if (s.Length > 0) set.Add(s);
        }
        return set;
    }

    private static string[] EnabledScenes()
    {
        List<string> scenes = new List<string>();
        foreach (EditorBuildSettingsScene s in EditorBuildSettings.scenes)
        {
            if (s != null && s.enabled && !string.IsNullOrEmpty(s.path)) scenes.Add(s.path);
        }
        return scenes.ToArray();
    }

    /// <summary>拒绝把 WebGL 产物直接输出到工程根或工程关键目录</summary>
    private static string GuardOutputDir(string outputDir)
    {
        string trimmed = outputDir.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        string root = ProjectRoot.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        if (trimmed == root) return "webgl_h5.outputDir 指向工程根目录，拒绝构建";
        if (trimmed == Path.GetPathRoot(trimmed)) return "webgl_h5.outputDir 指向文件系统根目录，拒绝构建";
        string[] protectedDirs = { "Assets", "Packages", "ProjectSettings", "Library", "Temp", "Logs" };
        foreach (string p in protectedDirs)
        {
            if (string.Equals(trimmed, Path.Combine(root, p), StringComparison.OrdinalIgnoreCase))
                return "webgl_h5.outputDir 指向工程关键目录 " + p + "，拒绝构建";
        }
        return null;
    }

    private static List<string> ValidateArtifacts(string outputDir)
    {
        List<string> problems = new List<string>();

        string indexHtml = Path.Combine(outputDir, "index.html");
        if (!File.Exists(indexHtml))
            problems.Add("构建报告成功但找不到 index.html: " + indexHtml + "（不是有效的纯 H5 网页产物）");
        else if (new FileInfo(indexHtml).Length <= 0)
            problems.Add("index.html 字节数为 0: " + indexHtml);

        // Unity WebGL 的 Build/ 含 .wasm(.br) / .data(.br) / .loader.js / .framework.js(.br)。
        // 压缩格式下文件名带 .br / .gz，因此按「含 .wasm / .wasm.br」判定，避免 Brotli 构建误报。
        string buildDir = Path.Combine(outputDir, "Build");
        if (!Directory.Exists(buildDir))
        {
            problems.Add("产物缺少 Build/ 目录: " + buildDir);
        }
        else
        {
            string[] files = Directory.GetFiles(buildDir);
            bool hasWasm = false, hasData = false, hasJs = false;
            foreach (string file in files)
            {
                string name = Path.GetFileName(file).ToLowerInvariant();
                if (name.EndsWith(".wasm", StringComparison.Ordinal) || name.EndsWith(".wasm.br", StringComparison.Ordinal) ||
                    name.EndsWith(".wasm.gz", StringComparison.Ordinal)) hasWasm = true;
                if (name.EndsWith(".data", StringComparison.Ordinal) || name.EndsWith(".data.br", StringComparison.Ordinal) ||
                    name.EndsWith(".data.gz", StringComparison.Ordinal)) hasData = true;
                if (name.EndsWith(".js", StringComparison.Ordinal) || name.EndsWith(".js.br", StringComparison.Ordinal) ||
                    name.EndsWith(".js.gz", StringComparison.Ordinal)) hasJs = true;
            }
            if (!hasWasm) problems.Add("产物 Build/ 缺少 wasm 文件（.wasm / .wasm.br）: " + buildDir);
            if (!hasData) problems.Add("产物 Build/ 缺少 data 文件（.data / .data.br）: " + buildDir);
            if (!hasJs) problems.Add("产物 Build/ 缺少 loader / framework js 文件: " + buildDir);
        }

        // 小游戏容器文件绝不能出现在纯 H5 产物中（出现即说明误走了小游戏转换链路）
        foreach (string forbidden in new[] { "game.js", "game.json" })
        {
            if (File.Exists(Path.Combine(outputDir, forbidden)))
                problems.Add("纯 H5 产物出现小游戏容器文件 " + forbidden + "（请确认未走小游戏转换插件）");
        }

        // XAsset 首包资源与 Lua 清单兜底
        string streamingBundles = Path.Combine(outputDir, "StreamingAssets", VEngine.Utility.buildPath);
        if (!Directory.Exists(streamingBundles) || Directory.GetFileSystemEntries(streamingBundles).Length == 0)
        {
            problems.Add("产物缺少首包 AB 资源目录: " + streamingBundles +
                         "（请确认出包前已执行 XAssetResourceBuild.Prepare）");
        }
        else
        {
            List<string> missingLua = XAssetResourceBuild.FindMissingLuaAssets(streamingBundles);
            if (missingLua.Count > 0)
            {
                problems.Add("产物首包清单缺少 Lua 资产: " + string.Join(", ", missingLua.ToArray()) +
                             "（请确认 Assets/Main/LuaTxt 已由 CopyLuaScripts2LuaTxt/CopyDataTable2LuaTxt 导出、" +
                             "XAsset 分组 GameRes/LuaScript 已登记导出目录，并重新执行 Prepare）");
            }
        }

        return problems;
    }

    /// <summary>
    /// 生成自包含的本机测试脚本与服务器配置片段，保证客户端打开 index.html 即可运行。
    /// Unity WebGL 依赖 fetch/wasm，file:// 下浏览器禁止加载本地资源；预压缩产物还要求
    /// Content-Encoding 与真实磁盘压缩一致，因此把服务器配置随包交付，避免上线才暴露问题。
    /// </summary>
    private static List<string> GenerateDeploymentHelpers(string outputDir, string encoding)
    {
        List<string> problems = new List<string>();
        string ext = encoding == "gzip" ? ".gz" : (encoding == "br" ? ".br" : "");
        try
        {
            WriteText(Path.Combine(outputDir, "serve_h5.py"), BuildServeScript());
            WriteText(Path.Combine(outputDir, "start-local-server.bat"), BuildWindowsLauncher());
            WriteText(Path.Combine(outputDir, "start-local-server.sh"), BuildUnixLauncher());
            WriteText(Path.Combine(outputDir, "nginx.conf.snippet"), BuildNginxSnippet(encoding, ext));
            WriteText(Path.Combine(outputDir, "DEPLOY.md"), BuildDeployReadme(encoding, ext));
        }
        catch (Exception e)
        {
            problems.Add("生成 H5 本机测试 / 部署辅助文件失败: " + e.Message);
        }
        return problems;
    }

    private static void WriteText(string path, string content)
    {
        File.WriteAllText(path, content, new System.Text.UTF8Encoding(false));
    }

    private static string BuildServeScript()
    {
        return @"#!/usr/bin/env python3
# -*- coding: utf-8 -*-
""" + "\"\"\"" + @"Unity WebGL H5Build local test server.
Double-click start-local-server.bat on Windows, or run: python3 serve_h5.py
Do NOT open index.html via file:// - browsers block fetch() of local files.
" + "\"\"\"" + @"
import argparse
import functools
import http.server
import os
import socketserver
import threading
import webbrowser

ROOT = os.path.dirname(os.path.abspath(__file__))
ENC = 'none'
build_dir = os.path.join(ROOT, 'Build')
if os.path.isdir(build_dir):
    for fn in os.listdir(build_dir):
        low = fn.lower()
        if low.endswith('.gz'):
            ENC = 'gzip'
            break
        if low.endswith('.br'):
            ENC = 'br'
            break

MIME = {
    '.wasm': 'application/wasm',
    '.js': 'application/javascript',
    '.data': 'application/octet-stream',
    '.bundle': 'application/octet-stream',
}
COMPRESSED_SUFFIX = '.gz' if ENC == 'gzip' else ('.br' if ENC == 'br' else '')


class Handler(http.server.SimpleHTTPRequestHandler):
    def guess_type(self, path):
        low = path.lower()
        if COMPRESSED_SUFFIX and low.endswith(COMPRESSED_SUFFIX):
            inner = os.path.splitext(path[:-len(COMPRESSED_SUFFIX)])[1].lower()
            return MIME.get(inner) or super().guess_type(path[:-len(COMPRESSED_SUFFIX)])
        return MIME.get(os.path.splitext(path)[1].lower()) or super().guess_type(path)

    def send_head(self):
        path = self.translate_path(self.path)
        low = path.lower()
        if COMPRESSED_SUFFIX and os.path.isfile(path) and low.endswith(COMPRESSED_SUFFIX):
            self.send_response(200)
            self.send_header('Content-Type', self.guess_type(path))
            self.send_header('Content-Encoding', ENC)
            self.send_header('Content-Length', str(os.path.getsize(path)))
            self.send_header('Last-Modified', self.date_time_string(os.path.getmtime(path)))
            cache = 'must-revalidate' if low.endswith('.data' + COMPRESSED_SUFFIX) else 'no-store'
            self.send_header('Cache-Control', cache)
            self.end_headers()
            return open(path, 'rb')
        # AssetBundle 不能返回 304：UnityWebRequestAssetBundle 在 WebGL 下会把
        # 304 空响应判为 Received no data in response。因此不带 Last-Modified，
        # 强制每次 200 返回完整内容（由 UnityCache 自行做 IndexedDB 层缓存）。
        if low.endswith('.bundle') and os.path.isfile(path):
            self.send_response(200)
            self.send_header('Content-Type', self.guess_type(path))
            self.send_header('Content-Length', str(os.path.getsize(path)))
            self.send_header('Cache-Control', 'no-store')
            self.end_headers()
            return open(path, 'rb')
        return super().send_head()

    def end_headers(self):
        self.send_header('Access-Control-Allow-Origin', '*')
        super().end_headers()


class ThreadedServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def main():
    parser = argparse.ArgumentParser(description='Unity WebGL H5Build local server')
    parser.add_argument('--port', type=int, default=8080)
    parser.add_argument('--no-browser', action='store_true')
    args = parser.parse_args()
    url = 'http://127.0.0.1:%d/' % args.port
    httpd = ThreadedServer(('127.0.0.1', args.port), functools.partial(Handler, directory=ROOT))
    print('[H5] %s  (compression=%s)' % (url, ENC), flush=True)
    if not args.no_browser:
        threading.Timer(0.6, lambda: webbrowser.open(url)).start()
    httpd.serve_forever()


if __name__ == '__main__':
    main()
";
    }

    private static string BuildWindowsLauncher()
    {
        return @"@echo off
chcp 65001 >nul
cd /d ""%~dp0""
where python >nul 2>nul
if errorlevel 1 (
  echo [H5] Python 3 not found. Install Python 3 and add it to PATH.
  echo [H5] Or start any static HTTP server in this directory and open http://127.0.0.1:8080/
  pause
  exit /b 1
)
echo [H5] Starting local server: http://127.0.0.1:8080/
echo [H5] Keep this window open while testing. Press Ctrl+C to stop.
python serve_h5.py
if errorlevel 1 pause
";
    }

    private static string BuildUnixLauncher()
    {
        return @"#!/usr/bin/env bash
cd ""$(dirname ""$0"")"" || exit 1
exec python3 serve_h5.py ""$@""
";
    }

    private static string BuildNginxSnippet(string encoding, string ext)
    {
        string header = "# H5Build Nginx snippet - paste into server { ... }, root pointing to this directory.\n" +
                        "# Disk compression: " + encoding + "\n";
        if (encoding == "none")
        {
            return header +
@"# No pre-compression: only wasm MIME and bundle caching are required.
location ~ \.wasm$ {
    default_type application/wasm;
    add_header Cache-Control ""no-store"" always;
    add_header Access-Control-Allow-Origin * always;
}
location ~ \.bundle$ {
    default_type application/octet-stream;
    add_header Cache-Control ""no-store"" always;
    add_header Access-Control-Allow-Origin * always;
}
";
        }
        string enc = encoding;
        string reExt = ext.Length > 0 ? "\\" + ext : "";
        return header +
"location ~ \\.wasm" + reExt + "$ {\n" +
"    default_type application/wasm;\n" +
"    add_header Content-Encoding " + enc + " always;\n" +
"    add_header Cache-Control \"no-store\" always;\n" +
"    add_header Access-Control-Allow-Origin * always;\n" +
"}\n" +
"location ~ \\.framework\\.js" + reExt + "$ {\n" +
"    default_type application/javascript;\n" +
"    add_header Content-Encoding " + enc + " always;\n" +
"    add_header Cache-Control \"no-store\" always;\n" +
"    add_header Access-Control-Allow-Origin * always;\n" +
"}\n" +
"location ~ \\.data" + reExt + "$ {\n" +
"    default_type application/octet-stream;\n" +
"    add_header Content-Encoding " + enc + " always;\n" +
"    add_header Cache-Control \"must-revalidate\" always;\n" +
"    add_header Access-Control-Allow-Origin * always;\n" +
"}\n" +
"location ~ \\.bundle$ {\n" +
"    default_type application/octet-stream;\n" +
"    add_header Cache-Control \"no-store\" always;\n" +
"    add_header Access-Control-Allow-Origin * always;\n" +
"}\n";
    }

    private static string BuildDeployReadme(string encoding, string ext)
    {
        string encBlock = encoding == "none"
            ? "本次产物未预压缩（.data / .framework.js / .wasm），静态服务器只需配 .wasm 的 MIME 为 application/wasm。"
            : "本次产物已预压缩为 " + encoding + "（" + ext + "）。服务器必须对这些文件返回 " +
              "Content-Encoding: " + encoding + "，且 .wasm" + ext + " 的 Content-Type 为 application/wasm，" +
              "否则浏览器会报 Unable to parse framework.js / wasm streaming compile failed。";

        return "# H5 网页版部署与本机测试说明\n\n" +
               "## 1. 为什么不能直接双击 index.html\n\n" +
               "Unity WebGL 运行时用 fetch() 异步下载 Build/ 下的 data、wasm 与 StreamingAssets/AssetBundles，" +
               "浏览器安全策略禁止 file:// 页面读取本地文件；预压缩产物还依赖 HTTP Content-Encoding 响应头。" +
               "这是浏览器与 Unity WebGL 的通用限制，所有 Unity WebGL 导出都一样，不是打包失败。" +
               "必须通过 HTTP(S) 静态服务器访问。\n\n" +
               "## 2. 本机测试\n\n" +
               "- Windows：双击 `start-local-server.bat`（需已安装 Python 3），会自动起服务并打开 http://127.0.0.1:8080/\n" +
               "- macOS / Linux：执行 `bash start-local-server.sh`\n" +
               "- 自定义端口：`python3 serve_h5.py --port 9000`\n" +
               "测试时保持服务器窗口开启，Ctrl+C 停止。\n\n" +
               "## 3. 部署到自有服务器 / CDN\n\n" +
               "把本目录**整个上传**（index.html、Build/、StreamingAssets/、TemplateData/），" +
               "入口为 index.html，无需任何小游戏容器或平台 SDK。\n\n" +
               encBlock + "\n\n" +
               "Nginx 可直接 include 同目录的 `nginx.conf.snippet`（放在 server { } 内，root 指向本目录）；" +
               "Apache / IIS 参考以下片段：\n\n" +
               "Apache (.htaccess)：\n" +
               "```apache\n" +
               "AddType application/wasm .wasm\n" +
               (encoding == "none" ? "" : "AddEncoding " + encoding + " " + ext.TrimStart('.') + "\n") +
               "Header set Access-Control-Allow-Origin \"*\"\n" +
               "```\n\n" +
               "IIS (web.config 的 <system.webServer> 内)：\n" +
               "```xml\n" +
               "<staticContent>\n" +
               "  <mimeMap fileExtension=\".wasm\" mimeType=\"application/wasm\" />\n" +
               "</staticContent>\n" +
               (encoding == "none" ? "" :
                "<httpProtocol>\n  <customHeaders>\n    <add name=\"Content-Encoding\" value=\"" + encoding + "\" />\n" +
                "    <add name=\"Access-Control-Allow-Origin\" value=\"*\" />\n  </customHeaders>\n</httpProtocol>\n") +
               "```\n\n" +
               "## 4. 其它要求\n\n" +
               "- 正式站点请使用 HTTPS；网络层 WebSocket 地址使用 wss://。\n" +
               "- StreamingAssets/AssetBundles 需允许跨域；`*.bundle` 不要返回 304 空响应（UnityWebRequestAssetBundle 在 WebGL 下会判为下载失败），" +
               "建议 `Cache-Control: no-store` 或直接 200 返回完整内容，缓存交给版本化文件名 / UnityCache。\n" +
               "- 若目标服务器完全无法配置 Content-Encoding，可在 Unity Player Settings > WebGL > Compression Format " +
               "设为 None 后重新出包（体积变大，但几乎所有静态服务器零配置即可用）。\n" +
               "- 运行时为 PlatformWebGLH5 受控降级：不提供平台登录 / 支付 / 广告，资源加载走 UnityWebRequestAssetBundle。\n";
    }

    private static void AppendReportErrors(BuildReport report, List<string> problems)
    {
        int max = 20;
        try
        {
            foreach (BuildStep step in report.steps)
            {
                foreach (BuildStepMessage msg in step.messages)
                {
                    if (msg.type != LogType.Error && msg.type != LogType.Exception) continue;
                    problems.Add("  [" + step.name + "] " + msg.content);
                    if (--max <= 0)
                    {
                        problems.Add("  ...（其余错误见 Unity 日志）");
                        return;
                    }
                }
            }
        }
        catch (Exception e)
        {
            problems.Add("  （读取构建报告明细失败: " + e.Message + "）");
        }
    }
}
#endif
