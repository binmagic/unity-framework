/**
 * [INPUT]: 依赖 UnityEngine.Debug、UnityEditor.EditorPrefs
 * [OUTPUT]: 对外提供 GameAgentLog（统一前缀、Verbose 开关、token 掩码）
 * [POS]: game-mcp 桥的日志出口。所有桥日志走这里，便于在 Console 里按 [GameAgent] 过滤；token 只打印首尾各 4 位
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */

using UnityEditor;
using UnityEngine;

/// <summary>桥的统一日志出口。</summary>
public static class GameAgentLog
{
    private const string Prefix = "[GameAgent] ";
    private const string VerbosePref = "GameAgent.Verbose";

    /// <summary>
    /// Verbose 开关的内存镜像。
    /// EditorPrefs 只能在主线程读，而连接线程（读循环 / 写失败）也会打 VerboseLog，
    /// 直接读 EditorPrefs 会在连接线程抛 UnityException 并把连接拆掉。
    /// </summary>
    private static bool verboseCached;

    /// <summary>是否打印逐请求的详细日志（默认关，避免刷 Console）。</summary>
    public static bool Verbose
    {
        get { return verboseCached; }
        set
        {
            verboseCached = value;
            EditorPrefs.SetBool(VerbosePref, value);
        }
    }

    /// <summary>主线程调用：把 EditorPrefs 里的开关同步到内存镜像。</summary>
    public static void RefreshVerbose()
    {
        verboseCached = EditorPrefs.GetBool(VerbosePref, false);
    }

    public static void Info(string message)
    {
        Debug.Log(Prefix + message);
    }

    public static void VerboseLog(string message)
    {
        if (verboseCached)
        {
            Debug.Log(Prefix + message);
        }
    }

    public static void Warn(string message)
    {
        Debug.LogWarning(Prefix + message);
    }

    public static void Error(string message)
    {
        Debug.LogError(Prefix + message);
    }

    /// <summary>敏感串只留首尾各 4 位，避免整串进 Console 与日志文件。</summary>
    public static string Mask(string secret)
    {
        if (string.IsNullOrEmpty(secret))
        {
            return "<空>";
        }

        if (secret.Length <= 8)
        {
            return "****（长度 " + secret.Length + "）";
        }

        return secret.Substring(0, 4) + "****" + secret.Substring(secret.Length - 4)
               + "（长度 " + secret.Length + "）";
    }
}
