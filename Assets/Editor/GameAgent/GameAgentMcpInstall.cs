/**
 * [INPUT]: 依赖 UnityEditor(MenuItem/EditorUtility)、GameAgentSession、GameAgentJson、GameAgentLog、System.IO/Environment
 * [OUTPUT]: 对外提供 MCP/Install/<IDE> 菜单：幂等写入该客户端的 mcp.json 的 GAP 条目（当前仅 WorkBuddy）
 * [POS]: 客户端接入的人工入口。条目形状与 Tools/game-mcp/src/cli/agents.ts 的适配器对齐；不调用 node 子进程，
 *        避免 macOS 从 Dock 启动 Unity 时 PATH 缺 node；只增改 game-mcp 条目，不动其他配置与 CLAUDE.md
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 */

using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using UnityEditor;

/// <summary>把本工程的 game-mcp 网关安装到各 AI 客户端的编辑器菜单。</summary>
public static class GameAgentMcpInstall
{
    private const string MenuRoot = "MCP/Install/";
    private const string ServerKey = "GAP";
    private const string LegacyServerKey = "game-mcp";

    [MenuItem(MenuRoot + "WorkBuddy", false, 100)]
    private static void InstallWorkBuddy()
    {
        string configPath = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
            ".workbuddy", "mcp.json");
        Install("WorkBuddy", configPath, false,
            "在 WorkBuddy「连接器管理 → 自定义连接器」对 " + ServerKey + " 点「信任」，并让 Unity 进入 Play 模式。");
    }

    private static void Install(string label, string configPath, bool includeTypeStdio, string nextStep)
    {
        try
        {
            string projectRoot = GameAgentSession.ProjectRoot;
            string distEntry = DistEntry(projectRoot);
            if (!File.Exists(distEntry))
            {
                Report(label, "未找到网关产物:\n" + distEntry + "\n\n请先在 Tools/game-mcp 执行 npm install && npm run build。");
                GameAgentLog.Error("安装 " + label + " 失败: 网关产物不存在 " + distEntry);
                return;
            }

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
                    string error;
                    if (!GameAgentJson.TryParse(existing, out root, out error) || root == null || !root.IsObject)
                    {
                        Report(label, "配置文件不是合法的 JSON 对象，已中止以免覆盖:\n" + configPath +
                                      "\n\n" + (error ?? "格式错误"));
                        GameAgentLog.Error("安装 " + label + " 失败: 配置不是 JSON 对象 " + configPath);
                        return;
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
                Report(label, "mcpServers 不是对象，已中止以免覆盖:\n" + configPath);
                GameAgentLog.Error("安装 " + label + " 失败: mcpServers 不是对象 " + configPath);
                return;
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

            Report(label, result + "\n\n" + configPath + "\n\n下一步：" + nextStep);
        }
        catch (Exception e)
        {
            GameAgentLog.Error("安装 " + label + " 失败: " + e.Message);
            Report(label, "安装失败: " + e.Message);
        }
    }

    private static void Report(string label, string message)
    {
        EditorUtility.DisplayDialog("MCP Install · " + label, message, "好");
    }

    private static string DistEntry(string projectRoot)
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
