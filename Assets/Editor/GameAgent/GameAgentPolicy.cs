/**
 * [INPUT]: 依赖 GameAgentJson、GameAgentProtocol(GameAgentFault/IGameAgentContext)、GameAgentSession、GameAgentLog、System.IO
 * [OUTPUT]: 对外提供 GameAgentPolicy（动作风险分级、gm 闸、deny 规则、策略文件读取）
 * [POS]: game-mcp 桥侧策略闸（T8.1）。桥是策略的最终裁决方（网关侧只做提示与审计）；
 *        五级风险 safe / state_changing / irreversible / external / debug，
 *        external 与 gm.* 默认拒绝，gm 开关只走 Editor 菜单 / EditorPrefs（不从网络侧设置）。
 *        限流与主线程预算在网关 RateLimiter 与 GameAgentObserve 落地（T8.2）。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 策略文件（可选）：<工程根>/ProjectSettings/game-agent-policy.json
 *   {
 *     "denyActions": ["gm.*"],        // 动作 id，结尾 * 表示前缀匹配
 *     "denyRisk":    ["external"],    // 风险等级
 *     "denyNodes":   ["DemoMain#Content/QuickBtn"],
 *     "allowGm":     false            // 与菜单开关取与；gm 只能从菜单 / EditorPrefs 开
 *   }
 * 文件缺失或解析失败一律按"无 deny 规则"处理，但 gm 与 external/debug 的硬闸仍然生效。
 */

using System;
using System.Collections.Generic;
using System.IO;

/// <summary>桥侧策略闸。</summary>
public static class GameAgentPolicy
{
    public const string PolicyFileName = "game-agent-policy.json";

    public const string RiskSafe = "safe";
    public const string RiskStateChanging = "state_changing";
    public const string RiskIrreversible = "irreversible";
    public const string RiskExternal = "external";
    public const string RiskDebug = "debug";

    private static PolicyData cached;
    private static DateTime cachedWriteUtc;

    private sealed class PolicyData
    {
        public List<string> DenyActions = new List<string>();
        public List<string> DenyRisk = new List<string>();
        public List<string> DenyNodes = new List<string>();
        public bool AllowGm;
    }

    /// <summary>策略文件绝对路径。</summary>
    public static string PolicyPath
    {
        get
        {
            string root = GameAgentSession.ProjectRoot;
            return string.IsNullOrEmpty(root) ? null : Path.Combine(root, "ProjectSettings", PolicyFileName);
        }
    }

    /// <summary>清空缓存（退出播放态 / 域重载）。</summary>
    public static void Reset()
    {
        cached = null;
        cachedWriteUtc = DateTime.MinValue;
    }

    /// <summary>动作 id 的风险等级（缺省按 state_changing，宁可高估）。</summary>
    public static string RiskOf(string actionId)
    {
        if (string.IsNullOrEmpty(actionId))
        {
            return RiskStateChanging;
        }

        if (actionId.StartsWith("gm.", StringComparison.Ordinal))
        {
            return RiskDebug;
        }

        if (actionId.StartsWith("core.", StringComparison.Ordinal))
        {
            return RiskSafe;
        }

        return RiskStateChanging;
    }

    /// <summary>
    /// 校验一次动作是否被策略放行。被拒时 fault 为 POLICY_DENIED，hint 说明命中了哪条规则。
    /// </summary>
    /// <param name="declaredRisk">
    /// Pack 声明的风险等级（invoke 用）。给定时以它为准，不再按 id 前缀推断——
    /// Pack 明确写了 safe 就该按 safe 判，否则声明 risk 就没有意义了。
    /// </param>
    public static bool Check(
        string actionId,
        string nodeId,
        IGameAgentContext context,
        out GameAgentFault fault,
        string declaredRisk = null)
    {
        fault = null;

        PolicyData policy = Load();
        string risk = string.IsNullOrEmpty(declaredRisk) ? RiskOf(actionId) : declaredRisk;

        // 1) gm.* 只能由菜单 / EditorPrefs 打开，网络侧永远无法自行放行。
        if (actionId != null && actionId.StartsWith("gm.", StringComparison.Ordinal))
        {
            bool allow = context != null && context.AllowGm && policy.AllowGm;
            if (!allow)
            {
                fault = GameAgentFault.Create("POLICY_DENIED",
                    "gm 能力未开启: " + actionId,
                    "gm 只能由用户在菜单 Tools/Game Agent 里打开；报告用户，不绕过");
                return false;
            }
        }

        // 2) external / debug 默认拒绝（契约 errors.POLICY_DENIED）。
        if ((risk == RiskExternal || risk == RiskDebug) && !(context != null && context.AllowGm))
        {
            fault = GameAgentFault.Create("POLICY_DENIED",
                "风险等级 " + risk + " 默认拒绝: " + actionId,
                "报告用户，不绕过");
            return false;
        }

        // 3) 显式 deny 规则。
        string hit;
        if (Matches(policy.DenyActions, actionId, out hit))
        {
            fault = GameAgentFault.Create("POLICY_DENIED",
                "动作被策略拒绝: " + actionId + "（规则 " + hit + "）",
                "报告用户，不绕过；策略文件 " + PolicyFileName);
            return false;
        }

        if (Matches(policy.DenyRisk, risk, out hit))
        {
            fault = GameAgentFault.Create("POLICY_DENIED",
                "风险等级被策略拒绝: " + risk + "（规则 " + hit + "）",
                "报告用户，不绕过；策略文件 " + PolicyFileName);
            return false;
        }

        if (!string.IsNullOrEmpty(nodeId) && Matches(policy.DenyNodes, nodeId, out hit))
        {
            fault = GameAgentFault.Create("POLICY_DENIED",
                "目标被策略拒绝: " + nodeId + "（规则 " + hit + "）",
                "报告用户，不绕过；策略文件 " + PolicyFileName);
            return false;
        }

        return true;
    }

    // ------------------------------------------------------------------
    // 策略文件
    // ------------------------------------------------------------------

    private static PolicyData Load()
    {
        string path = PolicyPath;
        if (string.IsNullOrEmpty(path) || !File.Exists(path))
        {
            cached = new PolicyData();
            cachedWriteUtc = DateTime.MinValue;
            return cached;
        }

        DateTime writeUtc;
        try
        {
            writeUtc = File.GetLastWriteTimeUtc(path);
        }
        catch (Exception)
        {
            return cached ?? (cached = new PolicyData());
        }

        if (cached != null && writeUtc == cachedWriteUtc)
        {
            return cached;
        }

        PolicyData data = new PolicyData();
        try
        {
            string json = File.ReadAllText(path);
            GameAgentJson root;
            string error;
            if (GameAgentJson.TryParse(json, out root, out error) && root != null && root.IsObject)
            {
                ReadStringList(root["denyActions"], data.DenyActions);
                ReadStringList(root["denyRisk"], data.DenyRisk);
                ReadStringList(root["denyNodes"], data.DenyNodes);
                data.AllowGm = root["allowGm"] != null && root["allowGm"].AsBool(false);
            }
            else
            {
                GameAgentLog.Warn("策略文件解析失败，按无 deny 规则处理: " + error);
            }
        }
        catch (Exception e)
        {
            GameAgentLog.Warn("读策略文件失败，按无 deny 规则处理: " + e.Message);
        }

        cached = data;
        cachedWriteUtc = writeUtc;
        return data;
    }

    private static void ReadStringList(GameAgentJson value, List<string> target)
    {
        if (value == null || !value.IsArray)
        {
            return;
        }

        for (int i = 0; i < value.Count; i++)
        {
            string item = value[i].AsString(null);
            if (!string.IsNullOrEmpty(item))
            {
                target.Add(item);
            }
        }
    }

    /// <summary>规则匹配：精确相等，或以 * 结尾的前缀匹配。</summary>
    private static bool Matches(List<string> rules, string value, out string hit)
    {
        hit = null;

        if (rules == null || string.IsNullOrEmpty(value))
        {
            return false;
        }

        for (int i = 0; i < rules.Count; i++)
        {
            string rule = rules[i];
            if (string.IsNullOrEmpty(rule))
            {
                continue;
            }

            if (rule.EndsWith("*", StringComparison.Ordinal))
            {
                string prefix = rule.Substring(0, rule.Length - 1);
                if (value.StartsWith(prefix, StringComparison.Ordinal))
                {
                    hit = rule;
                    return true;
                }

                continue;
            }

            if (string.Equals(rule, value, StringComparison.Ordinal))
            {
                hit = rule;
                return true;
            }
        }

        return false;
    }
}
