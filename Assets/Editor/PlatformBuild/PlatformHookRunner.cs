/**
 * [INPUT]: 依赖 UnityEditor / UnityEngine 与 .NET 的 System.Diagnostics.Process；不引用任何平台包类型，任意 Package 集合下都可编译
 * [OUTPUT]: 对外提供 PlatformHookRunner：ResolveHook(key, config) / Run(hook, key, config) / RunForTarget(key, config, result)
 * [POS]: 「菜单切完平台后自动执行该平台的脚本」的唯一实现。约定 Tools/platform_hooks/<TargetKey>.py，
 *        也可由档位配置的 postSwitchScript 覆盖（相对工程根）。钩子只做该平台特有的收尾
 *        （例如生成/刷新平台配置、校验平台包、清理产物），不改活动构建目标与宏 —— 那些由 PlatformSwitcher 负责。
 *        钩子失败只告警不阻断：切换本身已经完成，回滚反而会留下半切换状态。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text;
using UnityEditor;
using UnityEngine;
using Debug = UnityEngine.Debug;

public static class PlatformHookRunner
{
    public const string HookDir = "Tools/platform_hooks";

    /// <summary>钩子默认超时（秒）。钩子在编辑器主线程同步执行，超时必须短，避免编辑器假死。</summary>
    public const int DefaultTimeoutSeconds = 120;

    public sealed class HookResult
    {
        public string hookPath = "";
        public bool executed;
        public bool skipped;
        public int exitCode;
        public string output = "";
        public string error = "";
    }

    // ===== 定位钩子 =====

    /// <summary>
    /// 解析档位对应的钩子脚本：配置里的 postSwitchScript 优先，否则按约定找 Tools/platform_hooks/&lt;TargetKey&gt;.{py,sh,ps1,bat,cmd}。
    /// 找不到返回 null（不是错误：绝大多数档位不需要钩子）。
    /// </summary>
    public static string ResolveHook(BuildTargetKey key, BuildTargetConfig config)
    {
        string root = PlatformPackageIsolation.ProjectRoot;

        string configured = config != null ? (config.postSwitchScript ?? "").Trim() : "";
        if (configured.Length > 0)
        {
            string abs = Path.Combine(root, configured.Replace('/', Path.DirectorySeparatorChar));
            if (File.Exists(abs)) return abs;
            Debug.LogWarning("[PlatformHookRunner] 档位 " + key + " 配置的 postSwitchScript 不存在: " + configured);
            return null;
        }

        string dir = Path.Combine(root, HookDir.Replace('/', Path.DirectorySeparatorChar));
        if (!Directory.Exists(dir)) return null;

        // 扩展名顺序即优先级：py 跨平台最稳，sh 需要 bash，ps1/bat 仅 Windows
        string[] exts = { ".py", ".sh", ".ps1", ".bat", ".cmd" };
        foreach (string ext in exts)
        {
            string candidate = Path.Combine(dir, key.ToString() + ext);
            if (File.Exists(candidate)) return candidate;
        }
        return null;
    }

    // ===== 执行 =====

    /// <summary>
    /// 执行钩子。返回结果里 skipped=true 表示没有钩子或无法解析解释器（都不算失败）。
    /// 任何异常都被吞掉并记进 error：钩子是收尾动作，绝不能让切换本身失败。
    /// </summary>
    public static HookResult Run(string hookPath, BuildTargetKey key, BuildTargetConfig config)
    {
        HookResult r = new HookResult();
        r.hookPath = hookPath ?? "";

        if (string.IsNullOrEmpty(hookPath) || !File.Exists(hookPath))
        {
            r.skipped = true;
            return r;
        }

        try
        {
            string root = PlatformPackageIsolation.ProjectRoot;
            string ext = Path.GetExtension(hookPath).ToLowerInvariant();

            ProcessStartInfo psi = new ProcessStartInfo();
            psi.WorkingDirectory = root;
            psi.UseShellExecute = false;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            psi.CreateNoWindow = true;
            // 钩子可能打印中文，Windows 默认 ANSI 代码页会乱码
            psi.StandardOutputEncoding = Encoding.UTF8;
            psi.StandardErrorEncoding = Encoding.UTF8;

            string interpreter;
            if (!TryBuildCommand(ext, hookPath, psi, out interpreter))
            {
                r.skipped = true;
                r.error = "找不到可执行 " + ext + " 的解释器（" + interpreter + "）";
                Debug.LogWarning("[PlatformHookRunner] " + r.error + "，跳过钩子 " + hookPath);
                return r;
            }

            // 钩子用环境变量拿上下文，避免每个脚本各自解析命令行参数
            psi.EnvironmentVariables["PLATFORM_HOOK_KEY"] = key.ToString();
            psi.EnvironmentVariables["PLATFORM_HOOK_BUILD_TARGET"] = config != null ? (config.buildTargetName ?? "") : "";
            psi.EnvironmentVariables["PLATFORM_HOOK_PACKAGE_SET"] = config != null ? (config.packageSet ?? "") : "";
            psi.EnvironmentVariables["PLATFORM_HOOK_PROJECT_ROOT"] = root;
            psi.EnvironmentVariables["PLATFORM_HOOK_OUTPUT_DIR"] = config != null ? (config.outputDir ?? "") : "";
            psi.EnvironmentVariables["PLATFORM_HOOK_APP_ID"] = config != null ? (config.appId ?? "") : "";
            psi.EnvironmentVariables["PLATFORM_HOOK_UNITY_BATCH"] = Application.isBatchMode ? "1" : "0";

            using (Process p = new Process())
            {
                p.StartInfo = psi;
                p.Start();

                // 必须先异步读再 WaitForExit：管道缓冲区写满时子进程会阻塞，直接 WaitForExit 会死锁
                StringBuilder stdout = new StringBuilder();
                StringBuilder stderr = new StringBuilder();
                p.OutputDataReceived += (s, e) => { if (e.Data != null) stdout.AppendLine(e.Data); };
                p.ErrorDataReceived += (s, e) => { if (e.Data != null) stderr.AppendLine(e.Data); };
                p.BeginOutputReadLine();
                p.BeginErrorReadLine();

                bool exited = p.WaitForExit(DefaultTimeoutSeconds * 1000);
                if (!exited)
                {
                    try { p.Kill(); } catch (Exception) { /* 已经退出或无权限，忽略 */ }
                    r.executed = true;
                    r.exitCode = -1;
                    r.output = stdout.ToString();
                    r.error = "钩子超时（>" + DefaultTimeoutSeconds + "s），已终止";
                    return r;
                }

                // 等异步读取收尾（WaitForExit(0) 会 flush 异步事件）
                p.WaitForExit();

                r.executed = true;
                r.exitCode = p.ExitCode;
                r.output = stdout.ToString();
                r.error = stderr.ToString();
            }
        }
        catch (Exception e)
        {
            r.executed = true;
            r.exitCode = -1;
            r.error = "执行钩子异常: " + e.Message;
        }

        return r;
    }

    /// <summary>
    /// 按档位找钩子并执行，把结果并进 SwitchResult（钩子失败只进 warnings）。
    /// </summary>
    public static void RunForTarget(BuildTargetKey key, BuildTargetConfig config,
                                    PlatformSwitcher.SwitchResult result)
    {
        string hook = ResolveHook(key, config);
        if (string.IsNullOrEmpty(hook))
        {
            result.messages.Add("该档位没有平台钩子脚本（" + HookDir + "/" + key + ".py 不存在）");
            return;
        }

        HookResult hr = Run(hook, key, config);
        string rel = ToProjectRelative(hook);

        if (hr.skipped)
        {
            result.warnings.Add("平台钩子未执行: " + rel + (string.IsNullOrEmpty(hr.error) ? "" : "（" + hr.error + "）"));
            return;
        }

        if (hr.exitCode == 0)
        {
            result.messages.Add("已执行平台钩子 " + rel);
        }
        else
        {
            result.warnings.Add("平台钩子 " + rel + " 返回非零退出码 " + hr.exitCode +
                                "（切换本身已完成，未回滚）");
        }

        if (!string.IsNullOrEmpty(hr.output.Trim()))
        {
            Debug.Log("[PlatformHookRunner] " + rel + " 输出:\n" + hr.output.TrimEnd());
            result.messages.Add("钩子输出已打到 Console");
        }
        if (!string.IsNullOrEmpty(hr.error.Trim()))
        {
            Debug.LogWarning("[PlatformHookRunner] " + rel + " stderr:\n" + hr.error.TrimEnd());
        }
    }

    // ===== 命令构造 =====

    /// <summary>
    /// 按扩展名填 ProcessStartInfo 的 FileName / Arguments。跨平台要点：
    /// Windows 上 python3 常不存在（只有 python 或 py -3）；.sh 需要 bash；.ps1/.bat 只在 Windows 可用。
    /// 找不到解释器时返回 false，interpreter 带上尝试过的候选，便于告警。
    /// </summary>
    private static bool TryBuildCommand(string ext, string hookPath, ProcessStartInfo psi,
                                        out string interpreter)
    {
        bool isWindows = Environment.OSVersion.Platform == PlatformID.Win32NT;

        switch (ext)
        {
            case ".py":
            {
                string py = FindPython();
                if (string.IsNullOrEmpty(py))
                {
                    interpreter = "python3 / python / py -3 均不可用";
                    return false;
                }
                psi.FileName = py;
                psi.Arguments = Quote(hookPath);
                interpreter = py;
                return true;
            }
            case ".sh":
            {
                string sh = FindShell(isWindows);
                if (string.IsNullOrEmpty(sh))
                {
                    interpreter = isWindows ? "bash（Git Bash 未安装或不在 PATH）" : "/bin/sh";
                    return false;
                }
                psi.FileName = sh;
                psi.Arguments = Quote(hookPath);
                interpreter = sh;
                return true;
            }
            case ".ps1":
            {
                if (!isWindows)
                {
                    interpreter = "powershell（.ps1 仅 Windows 可用；跨平台请写 .py）";
                    return false;
                }
                psi.FileName = "powershell";
                psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File " + Quote(hookPath);
                interpreter = "powershell";
                return true;
            }
            case ".bat":
            case ".cmd":
            {
                if (!isWindows)
                {
                    interpreter = "cmd（.bat/.cmd 仅 Windows 可用；跨平台请写 .py）";
                    return false;
                }
                psi.FileName = "cmd";
                psi.Arguments = "/c " + Quote(hookPath);
                interpreter = "cmd";
                return true;
            }
            default:
                interpreter = "不支持的扩展名 " + ext;
                return false;
        }
    }

    /// <summary>找一个真正可用的 Python 3（Windows 的 `python` 可能是 Store 占位程序，必须验版本）</summary>
    private static string FindPython()
    {
        string env = Environment.GetEnvironmentVariable("PYTHON_BIN");
        if (!string.IsNullOrEmpty(env) && IsPython3(env)) return env;

        string[] candidates = { "python3", "python" };
        foreach (string c in candidates)
        {
            if (IsPython3(c)) return c;
        }
        return null;
    }

    private static bool IsPython3(string exe)
    {
        try
        {
            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = exe;
            psi.Arguments = "-c \"import sys; raise SystemExit(0 if sys.version_info[0] >= 3 else 1)\"";
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            using (Process p = Process.Start(psi))
            {
                if (p == null) return false;
                if (!p.WaitForExit(15000))
                {
                    try { p.Kill(); } catch (Exception) { /* 忽略 */ }
                    return false;
                }
                return p.ExitCode == 0;
            }
        }
        catch (Exception)
        {
            return false;
        }
    }

    private static string FindShell(bool isWindows)
    {
        if (!isWindows) return "/bin/sh";

        // Git Bash 的常见安装位置（PATH 里没有 bash 时兜底）
        string[] candidates =
        {
            "bash",
            @"C:\Program Files\Git\bin\bash.exe",
            @"C:\Program Files (x86)\Git\bin\bash.exe",
        };
        foreach (string c in candidates)
        {
            if (File.Exists(c)) return c;
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = c;
                psi.Arguments = "-c \"exit 0\"";
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.RedirectStandardOutput = true;
                psi.RedirectStandardError = true;
                using (Process p = Process.Start(psi))
                {
                    if (p == null) continue;
                    if (!p.WaitForExit(10000)) { try { p.Kill(); } catch (Exception) { } continue; }
                    if (p.ExitCode == 0) return c;
                }
            }
            catch (Exception) { /* 试下一个 */ }
        }
        return null;
    }

    private static string Quote(string s)
    {
        return "\"" + (s ?? "").Replace("\"", "\\\"") + "\"";
    }

    private static string ToProjectRelative(string abs)
    {
        try
        {
            string root = PlatformPackageIsolation.ProjectRoot;
            if (abs.StartsWith(root, StringComparison.OrdinalIgnoreCase))
            {
                return abs.Substring(root.Length).TrimStart(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)
                          .Replace(Path.DirectorySeparatorChar, '/');
            }
        }
        catch (Exception) { /* 拿不到就原样返回 */ }
        return abs;
    }
}
#endif
