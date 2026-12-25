/**
 * [INPUT]: 依赖 GameEntry.Lua.Env(XLua LuaEnv)、XLua(LuaFunction)、GameAgentProtocol(GameAgentFault)
 * [OUTPUT]: 对外提供 GameAgentLua（就绪判定、函数缓存、Call<string> 统一包装、异常转 GAME_ERROR 且 traceback 截断 ≤ 1KB）
 * [POS]: game-mcp 桥的 C#→Lua 单向调用封装。M1 只提供基础设施，M2 的 provider 落地后才有实际调用方
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * M0 S2 实测语义：LuaFunction.Call<T> 单返回值；无返回值给 default；多返回值只取第一个；
 * Lua error() 抛 XLua.LuaException（带 traceback）；Call<string> 遇 Lua number 会转成字符串。
 * 因此约定：Lua 侧每个入口恰好返回一个 JSON 字符串。
 */

using System;
using System.Collections.Generic;
using System.Text;
using XLua;

/// <summary>C#→Lua 单向调用封装（字符串进、字符串出）。</summary>
public static class GameAgentLua
{
    /// <summary>traceback 截断上限。</summary>
    public const int MaxTracebackBytes = 1024;

    private static readonly Dictionary<string, LuaFunction> FunctionCache =
        new Dictionary<string, LuaFunction>(StringComparer.Ordinal);

    /// <summary>Lua provider 入口模块（契约 luaProvider.module）。</summary>
    private const string ProviderModule = "Util.GameAgent.GameAgentMain";

    /// <summary>provider 是否已尝试过懒加载（失败也不重试，避免每帧刷错误日志）。</summary>
    private static bool providerLoadAttempted;

    private static LuaEnv cachedEnv;

    /// <summary>Lua 虚拟机是否已就绪（未进 Play / 未起 Lua 时为 false）。</summary>
    public static bool IsReady
    {
        get { return GetEnv() != null; }
    }

    /// <summary>取当前 LuaEnv；未就绪返回 null，绝不抛异常。</summary>
    public static LuaEnv GetEnv()
    {
        try
        {
            if (GameEntry.Lua == null)
            {
                return null;
            }

            return GameEntry.Lua.Env;
        }
        catch (Exception)
        {
            // GameEntry 尚未初始化时不应让桥崩掉。
            return null;
        }
    }

    /// <summary>清空函数缓存（退出播放态 / 域重载 / Lua 重启时调用）。</summary>
    public static void Reset()
    {
        foreach (KeyValuePair<string, LuaFunction> pair in FunctionCache)
        {
            try
            {
                if (pair.Value != null)
                {
                    pair.Value.Dispose();
                }
            }
            catch (Exception)
            {
                // 虚拟机已关闭时 Dispose 可能抛，忽略。
            }
        }

        FunctionCache.Clear();
        cachedEnv = null;
        providerLoadAttempted = false;
    }

    /// <summary>
    /// 调用 Lua 全局路径上的函数并取一个字符串返回值。
    /// Lua 未就绪回 BRIDGE_UNREACHABLE；函数不存在或执行报错回 GAME_ERROR（traceback 截断）。
    /// </summary>
    public static bool TryCall(string path, object[] args, out string json, out GameAgentFault fault)
    {
        json = null;
        fault = null;

        LuaEnv env = GetEnv();
        if (env == null)
        {
            fault = GameAgentFault.Create("BRIDGE_UNREACHABLE", "Lua 虚拟机未就绪", null);
            return false;
        }

        if (!ReferenceEquals(env, cachedEnv))
        {
            // LuaEnv 换了（重启过 Lua），旧缓存全部失效。
            Reset();
            cachedEnv = env;
        }

        LuaFunction fn;
        if (!FunctionCache.TryGetValue(path, out fn) || fn == null)
        {
            string resolveError;
            if (!TryResolve(env, path, out fn, out resolveError))
            {
                fault = GameAgentFault.Create("GAME_ERROR", resolveError,
                    "确认 Lua provider 已加载（" + ProviderModule + "）");
                return false;
            }

            FunctionCache[path] = fn;
        }

        try
        {
            json = fn.Call<string>(args ?? new object[0]);
            return true;
        }
        catch (Exception e)
        {
            Exception baseEx = e is AggregateException ? ((AggregateException)e).GetBaseException() : e;
            fault = GameAgentFault.Create("GAME_ERROR",
                "Lua 调用失败: " + path + " — " + baseEx.GetType().Name + ": " + baseEx.Message,
                "附 core.errors 最近一条，不带入死循环");
            fault.Hint = Truncate(baseEx.ToString(), MaxTracebackBytes);
            return false;
        }
    }

    /// <summary>
    /// 取全局路径上的 Lua 函数。GameAgent.* 首次取不到时懒加载 provider 模块再试一次。
    /// 之所以不改 Global.lua：provider 只在 Editor 里被桥用到，运行时必须零影响。
    /// </summary>
    private static bool TryResolve(LuaEnv env, string path, out LuaFunction fn, out string error)
    {
        fn = null;
        error = null;

        try
        {
            fn = env.Global.GetInPath<LuaFunction>(path);
        }
        catch (Exception e)
        {
            error = "取 Lua 函数失败: " + path + " — " + e.Message;
            return false;
        }

        if (fn != null)
        {
            return true;
        }

        if (!path.StartsWith("GameAgent.", StringComparison.Ordinal) || providerLoadAttempted)
        {
            error = "Lua 函数不存在: " + path;
            return false;
        }

        providerLoadAttempted = true;

        string requireError;
        if (!TryRequireProvider(env, out requireError))
        {
            error = "加载 Lua provider 失败: " + ProviderModule + " — " + requireError;
            return false;
        }

        try
        {
            fn = env.Global.GetInPath<LuaFunction>(path);
        }
        catch (Exception e)
        {
            error = "取 Lua 函数失败: " + path + " — " + e.Message;
            return false;
        }

        if (fn == null)
        {
            error = "Lua 函数不存在: " + path + "（provider 已加载但未暴露该函数）";
            return false;
        }

        return true;
    }

    /// <summary>require provider 模块并确认它把 GameAgent 注入了全局表。</summary>
    private static bool TryRequireProvider(LuaEnv env, out string error)
    {
        error = null;

        try
        {
            object[] ret = env.DoString(
                "local ok, err = pcall(require, '" + ProviderModule + "')\n" +
                "if not ok then return tostring(err) end\n" +
                "if _G.GameAgent == nil then return 'provider 未注入全局表 GameAgent' end\n" +
                "return ''",
                "GameAgentRequire");

            string message = ret != null && ret.Length > 0 ? ret[0] as string : null;
            if (!string.IsNullOrEmpty(message))
            {
                error = Truncate(message, MaxTracebackBytes);
                return false;
            }

            return true;
        }
        catch (Exception e)
        {
            Exception baseEx = e is AggregateException ? ((AggregateException)e).GetBaseException() : e;
            error = Truncate(baseEx.GetType().Name + ": " + baseEx.Message, MaxTracebackBytes);
            return false;
        }
    }

    /// <summary>按字节上限截断（超出部分用省略号标注被截掉的字节数）。</summary>
    public static string Truncate(string text, int maxBytes)
    {
        if (string.IsNullOrEmpty(text))
        {
            return text;
        }

        if (text.Length <= maxBytes)
        {
            return text;
        }

        return text.Substring(0, maxBytes) + " …[已截断 " + (text.Length - maxBytes) + " 字符]";
    }
}
