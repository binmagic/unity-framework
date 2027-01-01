/**
 * [INPUT]: 依赖 UnityEditor(MenuItem/EditorUtility/EditorApplication)、GameAgentPump、GameAgentProtocol、GameAgentSession、GameAgentRecord、GameAgentReplay、GameAgentJson、GameAgentMcpInstall
 * [OUTPUT]: 对外提供 Tools/Game Agent 菜单：启用开关、查看端口与会话（含网关产物与 MCP 配置诊断）、允许 gm.*、导出 manifest 快照、重启桥、详细日志开关、录制动作序列 / 丢弃录制 / 回放脚本；MCP 安装入口见 GameAgentMcpInstall
 * [POS]: game-mcp 桥的人工入口。开关与 allowGm 走 EditorPrefs（不从网络侧设置）；录制与回放同样只走菜单（T9.2）；
 *        导出物落 Logs/game-agent/（Temp 会被 Unity 清空），回放脚本落 Tools/game-mcp/replays/
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */

using System;
using System.IO;
using System.Text;
using UnityEditor;

/// <summary>桥的编辑器菜单。</summary>
public static class GameAgentMenu
{
    private const string MenuRoot = "Tools/Game Agent/";
    private const string EnabledPath = MenuRoot + "启用";
    private const string AllowGmPath = MenuRoot + "允许 gm.*";
    private const string VerbosePath = MenuRoot + "详细日志";
    private const string RecordingPath = MenuRoot + "录制动作序列";

    private const string ManifestDirectory = "Logs/game-agent";
    private const string ManifestFileName = "manifest-snapshot.json";

    [MenuItem(EnabledPath, false, 100)]
    private static void ToggleEnabled()
    {
        bool next = !GameAgentPump.Enabled;
        GameAgentPump.Enabled = next;
        GameAgentLog.Info(next ? "桥已启用（进入 Play 后自动起监听）" : "桥已关闭");
    }

    [MenuItem(EnabledPath, true)]
    private static bool ToggleEnabledValidate()
    {
        Menu.SetChecked(EnabledPath, GameAgentPump.Enabled);
        return true;
    }

    [MenuItem(AllowGmPath, false, 101)]
    private static void ToggleAllowGm()
    {
        bool next = !GameAgentPump.AllowGm;
        GameAgentPump.AllowGm = next;
        GameAgentLog.Info(next ? "已允许 gm.* 能力" : "已禁止 gm.* 能力");
    }

    [MenuItem(AllowGmPath, true)]
    private static bool ToggleAllowGmValidate()
    {
        Menu.SetChecked(AllowGmPath, GameAgentPump.AllowGm);
        return true;
    }

    [MenuItem(VerbosePath, false, 102)]
    private static void ToggleVerbose()
    {
        GameAgentLog.Verbose = !GameAgentLog.Verbose;
    }

    [MenuItem(VerbosePath, true)]
    private static bool ToggleVerboseValidate()
    {
        Menu.SetChecked(VerbosePath, GameAgentLog.Verbose);
        return true;
    }

    [MenuItem(MenuRoot + "查看端口与会话", false, 120)]
    private static void ShowSession()
    {
        StringBuilder sb = new StringBuilder();
        sb.Append("桥开关：").Append(GameAgentPump.Enabled ? "开" : "关").Append('\n');
        sb.Append("运行中：").Append(GameAgentPump.IsRunning ? "是" : "否").Append('\n');
        sb.Append("播放态：").Append(EditorApplication.isPlaying ? "是" : "否").Append('\n');
        sb.Append("暂停：").Append(EditorApplication.isPaused ? "是" : "否").Append('\n');
        sb.Append("端口：").Append(GameAgentPump.Port > 0 ? GameAgentPump.Port.ToString() : "—").Append('\n');
        sb.Append("会话 id：").Append(GameAgentPump.SessionId ?? "—").Append('\n');
        sb.Append("token：").Append(GameAgentPump.Token == null ? "—" : GameAgentLog.Mask(GameAgentPump.Token)).Append('\n');
        sb.Append("allowGm：").Append(GameAgentPump.AllowGm ? "开" : "关").Append('\n');
        sb.Append("活动连接：").Append(GameAgentPump.HasConnection ? "有" : "无").Append('\n');
        sb.Append("运行时长(ms)：").Append(GameAgentPump.UptimeMs.ToString("F0")).Append('\n');
        sb.Append("session.json：").Append(GameAgentSession.SessionPath).Append('\n');
        sb.Append("文件存在：").Append(File.Exists(GameAgentSession.SessionPath) ? "是" : "否").Append('\n');

        string distEntry = GameAgentMcpInstall.DistEntry(GameAgentSession.ProjectRoot);
        sb.Append("网关产物：").Append(File.Exists(distEntry)
            ? "存在"
            : "缺失（点「安装 MCP（WorkBuddy）」自动构建）").Append('\n');
        sb.Append("WorkBuddy 配置：").Append(DescribeWorkBuddyMcp(distEntry));

        EditorUtility.DisplayDialog("Game Agent 桥状态", sb.ToString(), "好");
    }

    private static string DescribeWorkBuddyMcp(string distEntry)
    {
        try
        {
            string configPath = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
                ".workbuddy", "mcp.json");
            if (!File.Exists(configPath))
            {
                return "未写入（点「安装 MCP（WorkBuddy）」）";
            }

            string text = File.ReadAllText(configPath, Encoding.UTF8);
            GameAgentJson root;
            string error;
            if (!GameAgentJson.TryParse(text, out root, out error) || root == null || !root.IsObject ||
                !root.ContainsKey("mcpServers") || !root["mcpServers"].IsObject ||
                !root["mcpServers"].ContainsKey("GAP"))
            {
                return "未配置 GAP 条目（点「安装 MCP（WorkBuddy）」）";
            }

            GameAgentJson args = root["mcpServers"]["GAP"].ContainsKey("args")
                ? root["mcpServers"]["GAP"]["args"] : null;
            string normalized = distEntry.Replace('\\', '/');
            if (args != null && args.IsArray)
            {
                for (int i = 0; i < args.Count; i++)
                {
                    string arg = args[i].AsString("");
                    if (!string.IsNullOrEmpty(arg) && arg.Replace('\\', '/') == normalized)
                    {
                        return "已指向本工程";
                    }
                }
            }
            return "GAP 指向其他工程（点「安装 MCP（WorkBuddy）」修正）";
        }
        catch (Exception e)
        {
            return "读取失败：" + e.Message;
        }
    }

    [MenuItem(MenuRoot + "重启桥", false, 121)]
    private static void RestartBridge()
    {
        GameAgentPump.Stop("菜单重启");
        GameAgentPump.EnsureRunning();
    }

    [MenuItem(MenuRoot + "重启桥", true)]
    private static bool RestartBridgeValidate()
    {
        return GameAgentPump.Enabled;
    }

    [MenuItem(MenuRoot + "导出 manifest 快照", false, 140)]
    private static void ExportManifestSnapshot()    {
        string directory = Path.Combine(GameAgentSession.ProjectRoot, ManifestDirectory);
        string path = Path.Combine(directory, ManifestFileName);

        try
        {
            Directory.CreateDirectory(directory);

            GameAgentJson bridge = GameAgentJson.NewObject();
            bridge.Set("enabled", GameAgentPump.Enabled);
            bridge.Set("running", GameAgentPump.IsRunning);
            bridge.Set("port", GameAgentPump.Port);
            bridge.Set("sessionId", GameAgentPump.SessionId);
            bridge.Set("allowGm", GameAgentPump.AllowGm);
            bridge.Set("playing", EditorApplication.isPlaying);
            bridge.Set("paused", EditorApplication.isPaused);

            GameAgentJson capabilities = GameAgentJson.NewArray();
            for (int i = 0; i < GameAgentProtocol.Capabilities.Length; i++)
            {
                capabilities.Add(GameAgentProtocol.Capabilities[i]);
            }

            GameAgentJson methods = GameAgentJson.NewArray();
            foreach (string method in GameAgentProtocol.AllMethods)
            {
                GameAgentJson entry = GameAgentJson.NewObject();
                entry.Set("name", method);
                entry.Set("readonly", GameAgentProtocol.IsReadOnlyMethod(method));
                entry.Set("implementedInM1", method == "hello" || method == "ping");
                methods.Add(entry);
            }

            GameAgentJson errors = GameAgentJson.NewArray();
            foreach (string code in GameAgentProtocol.AllErrorCodes)
            {
                GapErrorInfo info = GameAgentProtocol.GetErrorInfo(code);
                GameAgentJson entry = GameAgentJson.NewObject();
                entry.Set("code", code);
                entry.Set("meaning", info == null ? null : info.Meaning);
                entry.Set("hint", info == null ? null : info.Hint);
                entry.Set("retryable", info != null && info.Retryable);
                entry.Set("jsonRpcCode", GameAgentProtocol.MapJsonRpcCode(code));
                errors.Add(entry);
            }

            GameAgentJson root = GameAgentJson.NewObject();
            root.Set("exportedAt", DateTime.UtcNow.ToString("o"));
            root.Set("gapVersion", GameAgentProtocol.GapVersion);
            root.Set("bridge", bridge);
            root.Set("capabilities", capabilities);
            root.Set("methods", methods);
            root.Set("errors", errors);

            File.WriteAllText(path, root.ToJson(), new UTF8Encoding(false));
            GameAgentLog.Info("manifest 快照已导出: " + path);
            EditorUtility.RevealInFinder(path);
        }
        catch (Exception e)
        {
            GameAgentLog.Error("导出 manifest 快照失败: " + e.Message);
        }
    }

    // ------------------------------------------------------------------
    // 录制 / 回放（M9 T9.2）
    // ------------------------------------------------------------------

    [MenuItem(RecordingPath, false, 160)]
    private static void ToggleRecording()
    {
        if (GameAgentRecord.IsRecording)
        {
            string name = EditorUtility.SaveFilePanel(
                "保存回放脚本", GameAgentRecord.ScriptDirectory ?? "", "replay", "json");
            if (string.IsNullOrEmpty(name))
            {
                // 用户取消保存：保持录制，不静默丢数据。
                GameAgentLog.Info("已取消保存，录制仍在进行");
                return;
            }

            // SaveFilePanel 给的是绝对路径，落盘只取文件名（脚本目录固定）。
            string fileName = Path.GetFileName(name);
            string path = GameAgentRecord.Stop(fileName);
            if (path == null)
            {
                EditorUtility.DisplayDialog("录制", "没有录到任何动作，未写脚本。", "好");
                return;
            }

            EditorUtility.DisplayDialog("录制", "已录制 " + fileName + "\n\n" + path, "好");
            EditorUtility.RevealInFinder(path);
            return;
        }

        if (!EditorApplication.isPlaying)
        {
            EditorUtility.DisplayDialog("录制", "录制需要在播放态进行（桥要能取到界面快照）。", "好");
            return;
        }

        GameAgentRecord.Start();
    }

    [MenuItem(RecordingPath, true)]
    private static bool ToggleRecordingValidate()
    {
        Menu.SetChecked(RecordingPath, GameAgentRecord.IsRecording);
        return true;
    }

    [MenuItem(MenuRoot + "丢弃录制", false, 161)]
    private static void DiscardRecording()
    {
        GameAgentRecord.Discard();
    }

    [MenuItem(MenuRoot + "丢弃录制", true)]
    private static bool DiscardRecordingValidate()
    {
        return GameAgentRecord.IsRecording;
    }

    [MenuItem(MenuRoot + "回放脚本…", false, 162)]
    private static void ReplayScript()
    {
        if (!EditorApplication.isPlaying)
        {
            EditorUtility.DisplayDialog("回放", "回放需要在播放态进行。", "好");
            return;
        }

        string path = EditorUtility.OpenFilePanel(
            "选择回放脚本", GameAgentRecord.ScriptDirectory ?? "", "json");
        if (string.IsNullOrEmpty(path))
        {
            return;
        }

        GameAgentFault fault;
        bool started = GameAgentReplay.Start(path, report =>
        {
            bool ok = report["ok"].AsBool(false);
            string summary = (ok ? "PASS" : "FAIL") +
                "\n完成 " + report["completed"].AsLong(0) + "/" + report["steps"].AsLong(0) + " 步";
            if (!ok)
            {
                summary += "\n\n" + report["failure"].AsString("?");
            }

            EditorUtility.DisplayDialog("回放结果", summary, "好");
        }, out fault);

        if (!started)
        {
            EditorUtility.DisplayDialog("回放",
                "无法开始回放：\n\n" + (fault == null ? "未知原因" : fault.Code + "\n" + fault.Message) +
                (fault != null && !string.IsNullOrEmpty(fault.Hint) ? "\n\n" + fault.Hint : ""), "好");
        }
    }

    [MenuItem(MenuRoot + "回放脚本…", true)]
    private static bool ReplayScriptValidate()
    {
        return EditorApplication.isPlaying && !GameAgentReplay.IsRunning;
    }
}
