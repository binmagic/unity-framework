/**
 * [INPUT]: 依赖 UnityEditor(MenuItem/EditorUtility/EditorApplication)、GameAgentSession、GameAgentJson、GameAgentLog、
 *          GameAgentPump、System.Diagnostics/System.IO/Environment
 * [OUTPUT]: 对外提供 Tools/Game Agent/安装 MCP（WorkBuddy）菜单：自动完成网关前置构建，并幂等写入客户端 mcp.json 的 GAP 条目
 * [POS]: 客户端接入的人工入口（与 GameAgentMenu 同属 Tools/Game Agent 根，减少一级菜单）。
 *        条目形状与 Tools/game-mcp/src/cli/agents.ts 的适配器对齐；通过探测 node/npm 并注入 PATH 启动子进程，
 *        解决 macOS 从 Dock 启动 Unity 时 PATH 缺 node；只增改 GAP 条目，不动其他配置与 CLAUDE.md
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 */

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text;
using UnityEditor;

/// <summary>把本工程的 game-mcp 网关安装到各 AI 客户端的编辑器菜单。</summary>
public static class GameAgentMcpInstall
{
    private const string MenuRoot = "Tools/Game Agent/";
    private const string InstallPath = MenuRoot + "安装 MCP（WorkBuddy）";
    private const string ServerKey = "GAP";
    private const string LegacyServerKey = "game-mcp";
    private const int CommandTimeoutMs = 10 * 60 * 1000;

    [MenuItem(InstallPath, false, 130)]
    private static void InstallWorkBuddy()
    {
        string configPath = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
            ".workbuddy", "mcp.json");
        Install("WorkBuddy", configPath, false);
    }

    private static void Install(string label, string configPath, bool includeTypeStdio)
    {
        List<string> steps = new List<string>();
        string projectRoot = GameAgentSession.ProjectRoot;
        string gatewayDir = Path.Combine(projectRoot, "Tools", "game-mcp");
        string distEntry = DistEntry(projectRoot);

        try
        {
            string prepareError;
            if (!PrepareGateway(gatewayDir, distEntry, steps, out prepareError))
            {
                GameAgentLog.Error("安装 " + label + " 失败（前置流程）: " + prepareError);
                Report(label, "前置流程未完成：\n\n" + prepareError + "\n\n已执行的步骤：\n" + FormatSteps(steps));
                return;
            }

            string configError;
            string configResult = WriteConfig(label, configPath, includeTypeStdio, projectRoot, distEntry, out configError);
            if (configResult == null)
            {
                Report(label, configError + "\n\n已执行的步骤：\n" + FormatSteps(steps));
                return;
            }

            GameAgentPump.Enabled = true;
            steps.Add("桥开关已启用（EditorPrefs）");
            bool wasPlaying = EditorApplication.isPlaying;
            steps.Add(wasPlaying ? "Unity 已在 Play 模式" : "将自动进入 Play 模式以启动桥监听");

            string nextStep =
                "1. 在 WorkBuddy「连接器管理 → 自定义连接器」对 " + ServerKey + " 点「信任」；\n" +
                "2. 若未连上，用 Tools/Game Agent/查看端口与会话 确认桥状态。";
            Report(label, configResult + "\n\n" + configPath + "\n\n" +
                          "已完成的流程：\n" + FormatSteps(steps) + "\n\n下一步：\n" + nextStep);

            if (!wasPlaying)
            {
                EditorApplication.isPlaying = true;
            }
        }
        catch (Exception e)
        {
            GameAgentLog.Error("安装 " + label + " 失败: " + e.Message);
            Report(label, "安装失败: " + e.Message + "\n\n已执行的步骤：\n" + FormatSteps(steps));
        }
    }

    private static string FormatSteps(List<string> steps)
    {
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < steps.Count; i++)
        {
            sb.Append("- ").Append(steps[i]).Append('\n');
        }
        return sb.ToString();
    }

    // ------------------------------------------------------------------
    // 前置流程：定位 node/npm、安装依赖、构建网关产物（幂等）
    // ------------------------------------------------------------------

    private static bool PrepareGateway(string gatewayDir, string distEntry, List<string> steps, out string error)
    {
        error = null;
        if (!Directory.Exists(gatewayDir) || !File.Exists(Path.Combine(gatewayDir, "package.json")))
        {
            error = "未找到网关工程:\n" + gatewayDir + "\n\n请将 Tools/game-mcp 目录从框架工程一并拷贝到本工程根目录下。";
            return false;
        }

        string nodeBin = FindNodeBin();
        if (nodeBin == null)
        {
            error = "未找到 Node.js（需要 >= 18）。请安装 Node.js 后重试：\n" +
                    "  macOS: brew install node\n" +
                    "  或访问 https://nodejs.org/\n" +
                    "若已安装，请确认 node/npm 位于 PATH 或 /opt/homebrew/bin、/usr/local/bin。";
            return false;
        }

        string path = WithNodePath(nodeBin);
        // 必须使用绝对路径：UseShellExecute=false 时进程查找 fileName 用的是当前进程 PATH，
        // 而不是 psi.EnvironmentVariables["PATH"]（Dock 启动 Unity 时 PATH 缺 node）。
        string npmFileName = Path.Combine(nodeBin, IsWindows ? "npm.cmd" : "npm");
        string npmArgsPrefix = IsWindows ? "/c \"" + npmFileName + "\" " : "";
        if (IsWindows)
        {
            npmFileName = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "cmd.exe");
        }
        string nodeVersionOutput;
        if (!RunCommand(gatewayDir, path, Path.Combine(nodeBin, NodeExe), "--version", out nodeVersionOutput))
        {
            error = "无法执行 node --version（" + Path.Combine(nodeBin, NodeExe) + "）。";
            return false;
        }
        int majorVersion;
        if (!TryParseNodeMajor(nodeVersionOutput, out majorVersion))
        {
            error = "无法解析 Node 版本: " + nodeVersionOutput.Trim();
            return false;
        }
        if (majorVersion < 18)
        {
            error = "Node 版本过低（" + nodeVersionOutput.Trim() + "），网关需要 Node >= 18。请升级 Node.js 后重试。";
            return false;
        }
        steps.Add("已找到 Node " + nodeVersionOutput.Trim());

        string nodeModules = Path.Combine(gatewayDir, "node_modules");
        string lockFile = Path.Combine(gatewayDir, "package-lock.json");
        string packageJson = Path.Combine(gatewayDir, "package.json");
        bool needInstall = !Directory.Exists(nodeModules) || Directory.GetFileSystemEntries(nodeModules).Length == 0;
        if (!needInstall && File.Exists(lockFile))
        {
            needInstall = File.GetLastWriteTimeUtc(lockFile) > File.GetLastWriteTimeUtc(nodeModules);
        }

        if (needInstall)
        {
            string output;
            if (!RunCommand(gatewayDir, path, npmFileName, npmArgsPrefix + "install --no-audit --no-fund", out output))
            {
                error = "npm install 失败：\n" + Tail(output, 1200);
                return false;
            }
            steps.Add("已执行 npm install（安装网关依赖）");
        }
        else
        {
            steps.Add("网关依赖已就绪，跳过 npm install");
        }

        bool distMissing = !File.Exists(distEntry);
        bool stale = !distMissing && IsBuildStale(gatewayDir, distEntry);
        if (distMissing || stale)
        {
            string output;
            if (!RunCommand(gatewayDir, path, npmFileName, npmArgsPrefix + "run build", out output))
            {
                error = "npm run build 失败：\n" + Tail(output, 1200);
                return false;
            }
            steps.Add(distMissing ? "已执行 npm run build（生成 dist/game-mcp.js）" : "源码较新，已重新执行 npm run build");
        }
        else
        {
            steps.Add("网关产物已是最新，跳过 npm run build");
        }

        if (!File.Exists(distEntry))
        {
            error = "构建结束仍未找到网关产物:\n" + distEntry;
            return false;
        }

        return true;
    }

    private static bool IsWindows
    {
        get
        {
            PlatformID platform = Environment.OSVersion.Platform;
            return platform == PlatformID.Win32NT || platform == PlatformID.Win32Windows;
        }
    }

    private static string NodeExe
    {
        get { return IsWindows ? "node.exe" : "node"; }
    }

    private static string NpmExe
    {
        get { return IsWindows ? "npm.cmd" : "npm"; }
    }

    /// <summary>先查当前 PATH，再查常见安装位置（含 nvm），解决 Dock 启动 Unity 时 PATH 缺 node。</summary>
    private static string FindNodeBin()
    {
        string path = Environment.GetEnvironmentVariable("PATH") ?? "";
        string[] parts = path.Split(Path.PathSeparator);
        for (int i = 0; i < parts.Length; i++)
        {
            string dir = parts[i];
            if (!string.IsNullOrEmpty(dir) && File.Exists(Path.Combine(dir, NpmExe)) && File.Exists(Path.Combine(dir, NodeExe)))
            {
                return dir.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            }
        }

        List<string> candidates = new List<string>();
        string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        if (IsWindows)
        {
            candidates.Add(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "nodejs"));
        }
        else
        {
            candidates.Add("/opt/homebrew/bin");
            candidates.Add("/usr/local/bin");
            candidates.Add("/usr/bin");
            candidates.Add("/opt/local/bin");
            candidates.Add(Path.Combine(home, ".volta", "bin"));
            candidates.Add(Path.Combine(home, ".local", "bin"));

            string nvmRoot = Path.Combine(home, ".nvm", "versions", "node");
            if (Directory.Exists(nvmRoot))
            {
                string[] versions = Directory.GetDirectories(nvmRoot);
                Array.Sort(versions, StringComparer.OrdinalIgnoreCase);
                for (int i = versions.Length - 1; i >= 0; i--)
                {
                    candidates.Add(Path.Combine(versions[i], "bin"));
                }
            }
        }

        for (int i = 0; i < candidates.Count; i++)
        {
            if (File.Exists(Path.Combine(candidates[i], NpmExe)) && File.Exists(Path.Combine(candidates[i], NodeExe)))
            {
                return candidates[i];
            }
        }
        return null;
    }

    private static string WithNodePath(string nodeBin)
    {
        string current = Environment.GetEnvironmentVariable("PATH") ?? "";
        return string.IsNullOrEmpty(current) ? nodeBin : nodeBin + Path.PathSeparator + current;
    }

    private static bool IsBuildStale(string gatewayDir, string distEntry)
    {
        DateTime distTime = File.GetLastWriteTimeUtc(distEntry);
        string[] files = { "package.json", "build.mjs", "tsconfig.json" };
        for (int i = 0; i < files.Length; i++)
        {
            string path = Path.Combine(gatewayDir, files[i]);
            if (File.Exists(path) && File.GetLastWriteTimeUtc(path) > distTime)
            {
                return true;
            }
        }
        return IsDirNewer(Path.Combine(gatewayDir, "src"), distTime) ||
               IsDirNewer(Path.Combine(gatewayDir, "protocol"), distTime);
    }

    private static bool IsDirNewer(string dir, DateTime baseline)
    {
        if (!Directory.Exists(dir))
        {
            return false;
        }
        string[] files = Directory.GetFiles(dir, "*", SearchOption.AllDirectories);
        for (int i = 0; i < files.Length; i++)
        {
            if (File.GetLastWriteTimeUtc(files[i]) > baseline)
            {
                return true;
            }
        }
        return false;
    }

    private static bool RunCommand(string workingDir, string path, string fileName, string arguments, out string output)
    {
        ProcessStartInfo psi = new ProcessStartInfo();
        psi.FileName = fileName;
        psi.Arguments = arguments;
        psi.WorkingDirectory = workingDir;
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = true;
        psi.EnvironmentVariables["PATH"] = path;

        StringBuilder sb = new StringBuilder();
        try
        {
            using (Process process = Process.Start(psi))
            {
                if (process == null)
                {
                    output = "无法启动进程: " + fileName;
                    return false;
                }

                process.OutputDataReceived += delegate(object sender, DataReceivedEventArgs e)
                {
                    if (e.Data != null) { lock (sb) { sb.AppendLine(e.Data); } }
                };
                process.ErrorDataReceived += delegate(object sender, DataReceivedEventArgs e)
                {
                    if (e.Data != null) { lock (sb) { sb.AppendLine(e.Data); } }
                };
                process.BeginOutputReadLine();
                process.BeginErrorReadLine();

                if (!process.WaitForExit(CommandTimeoutMs))
                {
                    try { process.Kill(); } catch (Exception) { }
                    output = Tail(sb.ToString(), 1200) + "\n（命令超时 " + (CommandTimeoutMs / 1000) + " 秒）";
                    return false;
                }
                process.WaitForExit();
                output = sb.ToString();
                return process.ExitCode == 0;
            }
        }
        catch (Exception e)
        {
            output = Tail(sb.ToString(), 1200) + "\n" + e.Message;
            return false;
        }
    }

    private static bool TryParseNodeMajor(string output, out int major)
    {
        major = 0;
        if (string.IsNullOrEmpty(output))
        {
            return false;
        }
        string text = output.Trim().TrimStart('v', 'V');
        int dot = text.IndexOf('.');
        string number = dot > 0 ? text.Substring(0, dot) : text;
        return int.TryParse(number, out major);
    }

    private static string Tail(string text, int maxChars)
    {
        if (string.IsNullOrEmpty(text))
        {
            return "（无输出）";
        }
        return text.Length <= maxChars ? text.TrimEnd() : text.Substring(text.Length - maxChars).TrimEnd();
    }

    // ------------------------------------------------------------------
    // 客户端配置：幂等写入 GAP 条目，并迁移指向本工程网关的旧 game-mcp 条目
    // ------------------------------------------------------------------

    private static string WriteConfig(string label, string configPath, bool includeTypeStdio, string projectRoot, string distEntry, out string error)
    {
        error = null;
        try
        {
            GameAgentJson root;
            if (File.Exists(configPath))
            {
                string existing = File.ReadAllText(configPath, Encoding.UTF8);
                if (string.IsNullOrWhiteSpace(existing))
                {
                    root = GameAgentJson.NewObject();
                }
                else
                {
                    string parseError;
                    if (!GameAgentJson.TryParse(existing, out root, out parseError) || root == null || !root.IsObject)
                    {
                        string detail = parseError ?? "格式错误";
                        GameAgentLog.Error("安装 " + label + " 失败: 配置不是 JSON 对象 " + configPath);
                        error = "配置文件不是合法的 JSON 对象，已中止以免覆盖:\n" + configPath + "\n\n" + detail;
                        return null;
                    }
                }
            }
            else
            {
                root = GameAgentJson.NewObject();
            }

            GameAgentJson servers = root.ContainsKey("mcpServers") ? root["mcpServers"] : null;
            if (servers == null)
            {
                servers = GameAgentJson.NewObject();
                root.Set("mcpServers", servers);
            }
            else if (!servers.IsObject)
            {
                GameAgentLog.Error("安装 " + label + " 失败: mcpServers 不是对象 " + configPath);
                error = "mcpServers 不是对象，已中止以免覆盖:\n" + configPath;
                return null;
            }

            GameAgentJson entry = GameAgentJson.NewObject();
            if (includeTypeStdio)
            {
                entry.Set("type", "stdio");
            }
            entry.Set("command", "node");
            GameAgentJson args = GameAgentJson.NewArray();
            args.Add(distEntry);
            args.Add("--project");
            args.Add(projectRoot);
            entry.Set("args", args);

            bool migrated = false;
            if (servers.ContainsKey(LegacyServerKey) && IsOwnedLegacyEntry(servers[LegacyServerKey], distEntry))
            {
                GameAgentJson kept = GameAgentJson.NewObject();
                foreach (string key in servers.Keys)
                {
                    if (key != LegacyServerKey)
                    {
                        kept.Set(key, servers[key]);
                    }
                }
                servers = kept;
                root.Set("mcpServers", servers);
                migrated = true;
            }

            GameAgentJson previous = servers.ContainsKey(ServerKey) ? servers[ServerKey] : null;
            bool unchanged = !migrated && previous != null && previous.ToJson() == entry.ToJson();

            string result;
            if (unchanged)
            {
                result = ServerKey + " 已是最新，无需改动。";
                GameAgentLog.Info(label + " 的 " + ServerKey + " 条目已是最新: " + configPath);
            }
            else
            {
                servers.Set(ServerKey, entry);
                string directory = Path.GetDirectoryName(configPath);
                if (!string.IsNullOrEmpty(directory))
                {
                    Directory.CreateDirectory(directory);
                }

                File.WriteAllText(configPath, PrettyPrint(root) + "\n", new UTF8Encoding(false));
                result = migrated
                    ? "已将旧 " + LegacyServerKey + " 迁移为 " + ServerKey + "。"
                    : previous == null
                        ? "已写入 " + ServerKey + " 条目。"
                        : "已更新 " + ServerKey + " 条目（其他条目保持不变）。";
                GameAgentLog.Info(label + " MCP 配置已写入: " + configPath);
            }

            return result;
        }
        catch (Exception e)
        {
            GameAgentLog.Error("安装 " + label + " 失败: " + e.Message);
            error = "安装失败: " + e.Message;
            return null;
        }
    }

    private static void Report(string label, string message)
    {
        EditorUtility.DisplayDialog("MCP Install · " + label, message, "好");
    }

    internal static string DistEntry(string projectRoot)
    {
        return Path.Combine(projectRoot, "Tools", "game-mcp", "dist", "game-mcp.js");
    }

    /// <summary>只迁移明确指向本工程网关的旧 game-mcp 条目，避免误删用户其他配置。</summary>
    private static bool IsOwnedLegacyEntry(GameAgentJson entry, string distEntry)
    {
        if (entry == null || !entry.IsObject)
        {
            return false;
        }

        GameAgentJson command = entry.ContainsKey("command") ? entry["command"] : null;
        if (command == null || command.AsString("") != "node")
        {
            return false;
        }

        GameAgentJson args = entry.ContainsKey("args") ? entry["args"] : null;
        if (args == null || !args.IsArray)
        {
            return false;
        }

        string normalizedDist = distEntry.Replace('\\', '/');
        for (int i = 0; i < args.Count; i++)
        {
            string arg = args[i].AsString("");
            if (!string.IsNullOrEmpty(arg) && arg.Replace('\\', '/') == normalizedDist)
            {
                return true;
            }
        }

        return false;
    }

    private static string PrettyPrint(GameAgentJson value)
    {
        StringBuilder sb = new StringBuilder();
        WritePretty(value, sb, 0);
        return sb.ToString();
    }

    private static void WritePretty(GameAgentJson value, StringBuilder sb, int indent)
    {
        if (value.IsObject)
        {
            if (value.Count == 0)
            {
                sb.Append("{}");
                return;
            }

            sb.Append("{\n");
            IList<string> keys = value.Keys;
            for (int i = 0; i < keys.Count; i++)
            {
                AppendIndent(sb, indent + 1);
                sb.Append(GameAgentJson.From(keys[i]).ToJson()).Append(": ");
                WritePretty(value[keys[i]], sb, indent + 1);
                if (i + 1 < keys.Count)
                {
                    sb.Append(',');
                }
                sb.Append('\n');
            }
            AppendIndent(sb, indent);
            sb.Append('}');
            return;
        }

        if (value.IsArray)
        {
            if (value.Count == 0)
            {
                sb.Append("[]");
                return;
            }

            sb.Append("[\n");
            for (int i = 0; i < value.Count; i++)
            {
                AppendIndent(sb, indent + 1);
                WritePretty(value[i], sb, indent + 1);
                if (i + 1 < value.Count)
                {
                    sb.Append(',');
                }
                sb.Append('\n');
            }
            AppendIndent(sb, indent);
            sb.Append(']');
            return;
        }

        sb.Append(value.ToJson());
    }

    private static void AppendIndent(StringBuilder sb, int level)
    {
        sb.Append(' ', level * 2);
    }
}
