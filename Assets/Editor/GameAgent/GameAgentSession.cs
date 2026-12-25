/**
 * [INPUT]: 依赖 UnityEngine(Application.dataPath)、GameAgentJson（桥自带 JSON）、GameAgentLog、System.Security.Cryptography(随机 token)
 * [OUTPUT]: 对外提供 GameAgentSession（工程根定位、session.json 读写与 600 权限、四种清理时机、陈旧判定、token 生成）与 GameAgentSessionFile
 * [POS]: game-mcp 桥的会话发现落点。网关按 Temp/game-agent/session.json 找端口与 token；文件短命，Unity 启动/退出清 Temp 属预期
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */

using System;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using UnityEngine;

/// <summary>session.json 的内容（字段与契约 models.SessionFile 一致）。</summary>
public sealed class GameAgentSessionFile
{
    public int Pid;
    public int Port;
    public string Token;
    public string GameId;
    public string ProjectPath;
    public string Mode;
    public string StartedAt;
    public string GapVersion;
    public bool AllowGm;
}

/// <summary>
/// 会话文件的写入与清理。
///
/// 清理时机（四种，缺一不可）：
///   1) playModeStateChanged(ExitingPlayMode)
///   2) AssemblyReloadEvents.beforeAssemblyReload
///   3) EditorApplication.quitting
///   4) Editor 崩溃后下次启动按 pid + startedAt 判陈旧
/// 前三种由 GameAgentPump 的钩子调用 Cleanup；第四种由本类在域加载后调用 CleanupStale。
/// </summary>
public static class GameAgentSession
{
    public const string DirectoryName = "game-agent";
    public const string FileName = "session.json";
    public const string ModeEditor = "editor";

    /// <summary>工程根（Assets 的上一级）。</summary>
    public static string ProjectRoot
    {
        get
        {
            string dataPath = Application.dataPath;
            if (string.IsNullOrEmpty(dataPath))
            {
                return Directory.GetCurrentDirectory();
            }

            string parent = Path.GetDirectoryName(dataPath);
            return string.IsNullOrEmpty(parent) ? dataPath : parent;
        }
    }

    public static string SessionDirectory
    {
        get { return Path.Combine(Path.Combine(ProjectRoot, "Temp"), DirectoryName); }
    }

    public static string SessionPath
    {
        get { return Path.Combine(SessionDirectory, FileName); }
    }

    /// <summary>32 字节随机 token 的十六进制串。</summary>
    public static string GenerateToken()
    {
        byte[] bytes = new byte[32];
        using (RandomNumberGenerator rng = RandomNumberGenerator.Create())
        {
            rng.GetBytes(bytes);
        }

        StringBuilder sb = new StringBuilder(bytes.Length * 2);
        for (int i = 0; i < bytes.Length; i++)
        {
            sb.Append(bytes[i].ToString("x2"));
        }

        return sb.ToString();
    }

    /// <summary>写入会话文件并收紧权限到 600。</summary>
    public static void Write(GameAgentSessionFile session)
    {
        if (session == null)
        {
            throw new ArgumentNullException("session");
        }

        Directory.CreateDirectory(SessionDirectory);

        GameAgentJson json = GameAgentJson.NewObject();
        json.Set("pid", session.Pid);
        json.Set("port", session.Port);
        json.Set("token", session.Token);
        json.Set("gameId", session.GameId);
        json.Set("projectPath", session.ProjectPath);
        json.Set("mode", session.Mode ?? ModeEditor);
        json.Set("startedAt", session.StartedAt);
        json.Set("gapVersion", session.GapVersion);
        json.Set("allowGm", session.AllowGm);

        File.WriteAllText(SessionPath, json.ToJson(), new UTF8Encoding(false));
        TryRestrictPermission(SessionPath);
    }

    /// <summary>删除会话文件（幂等）。目录保留，避免与其他清理逻辑抢。</summary>
    public static void Cleanup()
    {
        try
        {
            if (File.Exists(SessionPath))
            {
                File.Delete(SessionPath);
            }
        }
        catch (IOException)
        {
            // 清理失败不应阻断关闭流程；下次启动的 CleanupStale 会兜底。
        }
        catch (UnauthorizedAccessException)
        {
        }
    }

    public static bool TryRead(out GameAgentSessionFile session)
    {
        session = null;
        try
        {
            if (!File.Exists(SessionPath))
            {
                return false;
            }

            string text = File.ReadAllText(SessionPath, Encoding.UTF8);

            GameAgentJson root;
            string error;
            if (!GameAgentJson.TryParse(text, out root, out error) || root == null || !root.IsObject)
            {
                return false;
            }

            session = new GameAgentSessionFile
            {
                Pid = ReadInt(root, "pid"),
                Port = ReadInt(root, "port"),
                Token = ReadString(root, "token"),
                GameId = ReadString(root, "gameId"),
                ProjectPath = ReadString(root, "projectPath"),
                Mode = ReadString(root, "mode"),
                StartedAt = ReadString(root, "startedAt"),
                GapVersion = ReadString(root, "gapVersion"),
                AllowGm = ReadBool(root, "allowGm")
            };
            return true;
        }
        catch (Exception)
        {
            session = null;
            return false;
        }
    }

    /// <summary>
    /// 上次崩溃遗留的会话文件：pid 不在了，或 pid 虽在但不是 Unity 进程，即判陈旧并删除。
    /// </summary>
    public static void CleanupStale()
    {
        GameAgentSessionFile session;
        if (!TryRead(out session))
        {
            return;
        }

        if (IsStale(session))
        {
            Cleanup();
        }
    }

    public static bool IsStale(GameAgentSessionFile session)
    {
        if (session == null)
        {
            return true;
        }

        int currentPid = GetCurrentProcessId();
        if (session.Pid == currentPid)
        {
            // 同一进程（域重载后）——不算陈旧，交给泵决定是否重写。
            return false;
        }

        if (session.Pid <= 0)
        {
            return true;
        }

        try
        {
            System.Diagnostics.Process process = System.Diagnostics.Process.GetProcessById(session.Pid);
            if (process.HasExited)
            {
                return true;
            }

            // 进程还在但不是 Unity（例如 pid 被别的进程复用），同样视为陈旧。
            string name = process.ProcessName ?? string.Empty;
            return name.IndexOf("Unity", StringComparison.OrdinalIgnoreCase) < 0;
        }
        catch (ArgumentException)
        {
            // 进程不存在。
            return true;
        }
        catch (InvalidOperationException)
        {
            return true;
        }
        catch (System.ComponentModel.Win32Exception)
        {
            return true;
        }
    }

    public static int GetCurrentProcessId()
    {
        try
        {
            return System.Diagnostics.Process.GetCurrentProcess().Id;
        }
        catch (Exception)
        {
            return -1;
        }
    }

    /// <summary>非 Windows 上用 chmod 600 收紧权限；失败只记日志不抛。</summary>
    private static void TryRestrictPermission(string path)
    {
        if (Application.platform == RuntimePlatform.WindowsEditor)
        {
            return;
        }

        try
        {
            System.Diagnostics.ProcessStartInfo info = new System.Diagnostics.ProcessStartInfo();
            info.FileName = "/bin/chmod";
            info.Arguments = "600 \"" + path + "\"";
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            info.RedirectStandardOutput = true;
            info.RedirectStandardError = true;

            using (System.Diagnostics.Process process = System.Diagnostics.Process.Start(info))
            {
                if (process == null)
                {
                    return;
                }

                process.WaitForExit(3000);
            }
        }
        catch (Exception e)
        {
            GameAgentLog.Warn("收紧 session.json 权限失败（忽略）: " + e.Message);
        }
    }

    private static string ReadString(GameAgentJson root, string key)
    {
        GameAgentJson value = root[key];
        return value == null ? null : value.AsString(null);
    }

    private static int ReadInt(GameAgentJson root, string key)
    {
        GameAgentJson value = root[key];
        return value == null ? 0 : value.AsInt(0);
    }

    private static bool ReadBool(GameAgentJson root, string key)
    {
        GameAgentJson value = root[key];
        return value != null && value.AsBool(false);
    }
}
