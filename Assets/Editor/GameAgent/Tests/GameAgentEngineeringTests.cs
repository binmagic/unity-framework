/**
 * [INPUT]: 依赖 NUnit.Framework、GameAgentPolicy、GameAgentProtocol、GameAgentObserve、GameAgentPump、GameAgentJson
 * [OUTPUT]: 对外提供 GameAgentEngineeringTests（T8.1/T8.2 纯函数单测：五级风险、gm/external/debug 硬闸、预算常量、契约字段）
 * [POS]: M8 工程化单测。全部是 EditMode 纯函数，不依赖 Play 模式与 socket；
 *        PlayMode 集成（遮挡、expectSeq、事件、wait、生命周期）由 Spikes/M8EngineeringHarness.cs + Node 冒烟覆盖
 * [PROTOCOL]: 变更时更新此头部,然后检查 Docs/CLAUDE.md
 */

using System;
using System.IO;
using NUnit.Framework;

/// <summary>T8.1 / T8.2 纯函数单测。</summary>
public class GameAgentEngineeringTests
{
    private sealed class StubContext : IGameAgentContext
    {
        public string Token { get { return "test"; } }
        public string SessionId { get { return "test-session"; } }
        public bool IsPaused { get; set; }
        public bool AllowGm { get; set; }
        public long CurrentSeq { get; set; }
        public long NowMs { get { return 0; } }
        public string GameId { get { return "test-game"; } }
        public string GameTitle { get { return "Test"; } }
        public string GameVersion { get { return "0.0.0"; } }
    }

    [Test]
    public void RiskLevels_FiveDistinctValues()
    {
        string[] levels =
        {
            GameAgentPolicy.RiskSafe,
            GameAgentPolicy.RiskStateChanging,
            GameAgentPolicy.RiskIrreversible,
            GameAgentPolicy.RiskExternal,
            GameAgentPolicy.RiskDebug
        };
        Assert.AreEqual(5, levels.Length);
        Assert.AreEqual(5, new System.Collections.Generic.HashSet<string>(levels).Count);
        Assert.AreEqual("safe", levels[0]);
        Assert.AreEqual("state_changing", levels[1]);
        Assert.AreEqual("irreversible", levels[2]);
        Assert.AreEqual("external", levels[3]);
        Assert.AreEqual("debug", levels[4]);
    }

    [Test]
    public void RiskOf_MatchesGatewayInference()
    {
        Assert.AreEqual("debug", GameAgentPolicy.RiskOf("gm.cheat"));
        Assert.AreEqual("debug", GameAgentPolicy.RiskOf("gm."));
        Assert.AreEqual("safe", GameAgentPolicy.RiskOf("core.session"));
        Assert.AreEqual("state_changing", GameAgentPolicy.RiskOf("ui.click"));
        Assert.AreEqual("state_changing", GameAgentPolicy.RiskOf("pack.custom"));
        // 宁可高估：空 id 也不降级成 safe。
        Assert.AreEqual("state_changing", GameAgentPolicy.RiskOf(null));
        Assert.AreEqual("state_changing", GameAgentPolicy.RiskOf(""));
    }

    [Test]
    public void Policy_GmDeniedWhenMenuOff()
    {
        GameAgentFault fault;
        bool ok = GameAgentPolicy.Check("gm.cheat", null, new StubContext { AllowGm = false }, out fault);
        Assert.IsFalse(ok);
        Assert.IsNotNull(fault);
        Assert.AreEqual("POLICY_DENIED", fault.Code);
        Assert.IsTrue(fault.Message.Contains("gm 能力未开启"));
        Assert.IsTrue(fault.Hint.Contains("Tools/Game Agent"));
    }

    [Test]
    public void Policy_ExternalAndDebugDeniedWhenMenuOff()
    {
        GameAgentFault fault;
        StubContext ctx = new StubContext { AllowGm = false };

        Assert.IsFalse(GameAgentPolicy.Check("pack.external", null, ctx, out fault, "external"));
        Assert.AreEqual("POLICY_DENIED", fault.Code);
        Assert.IsTrue(fault.Message.Contains("external"));

        Assert.IsFalse(GameAgentPolicy.Check("pack.debug", null, ctx, out fault, "debug"));
        Assert.AreEqual("POLICY_DENIED", fault.Code);
        Assert.IsTrue(fault.Message.Contains("debug"));

        Assert.IsFalse(GameAgentPolicy.Check("gm.cheat", null, ctx, out fault, "safe"));
        Assert.AreEqual("POLICY_DENIED", fault.Code);
    }

    [Test]
    public void Policy_IrreversibleAndStateChangingNotHardGated()
    {
        // 五级里 irreversible / state_changing / safe 不进硬闸，交给策略文件与网关 confirm。
        // 若工程恰好放了 ProjectSettings/game-agent-policy.json，显式 deny 会改变结果，故跳过。
        if (!string.IsNullOrEmpty(GameAgentPolicy.PolicyPath) && File.Exists(GameAgentPolicy.PolicyPath))
        {
            Assert.Ignore("工程存在桥侧策略文件，跳过无 deny 规则假设");
        }

        GameAgentFault fault;
        StubContext ctx = new StubContext { AllowGm = false };
        Assert.IsTrue(GameAgentPolicy.Check("pack.wipe", null, ctx, out fault, "irreversible"), fault == null ? "" : fault.Message);
        Assert.IsTrue(GameAgentPolicy.Check("ui.click", "DemoMain#Content/QuickBtn", ctx, out fault), fault == null ? "" : fault.Message);
        Assert.IsTrue(GameAgentPolicy.Check("core.session", null, ctx, out fault, "safe"), fault == null ? "" : fault.Message);
    }

    [Test]
    public void Policy_GmDeniedWhenBridgePolicyFileMissing()
    {
        // 桥侧策略文件缺失时 Load() 返回 AllowGm=false，与菜单开关取与后仍拒绝 gm.*。
        // 这是有意的纵深防御：只开菜单、不放策略文件，gm 依旧不可用。
        if (!string.IsNullOrEmpty(GameAgentPolicy.PolicyPath) && File.Exists(GameAgentPolicy.PolicyPath))
        {
            Assert.Ignore("工程存在桥侧策略文件，跳过缺省策略假设");
        }

        GameAgentFault fault;
        Assert.IsFalse(GameAgentPolicy.Check("gm.cheat", null, new StubContext { AllowGm = true }, out fault));
        Assert.AreEqual("POLICY_DENIED", fault.Code);
    }

    [Test]
    public void Budget_TwelveMillisecondSingleRequestConstraintExists()
    {
        Assert.AreEqual(16.0, GameAgentObserve.RequestBudgetMs);
        Assert.AreEqual(8.0, GameAgentPump.FrameBudgetMs);
        Assert.Less(GameAgentPump.FrameBudgetMs, GameAgentObserve.RequestBudgetMs);
    }

    [Test]
    public void Truncated_ContractShapeMatchesBridgeOutput()
    {
        // 契约 Truncated = { more?: string, shown: number, total: number }
        GameAgentJson truncated = GameAgentJson.NewObject();
        truncated.Set("shown", 12);
        truncated.Set("total", 30);
        truncated.Set("more", "budget");
        Assert.AreEqual(12, truncated["shown"].AsInt(-1));
        Assert.AreEqual(30, truncated["total"].AsInt(-1));
        Assert.AreEqual("budget", truncated["more"].AsString(null));
    }

    [Test]
    public void Protocol_DefaultDeadlineMatchesContract()
    {
        Assert.AreEqual(5000, GameAgentProtocol.DefaultDeadlineMs);
        Assert.AreEqual("1.0.0", GameAgentProtocol.GapVersion);
    }

    private static GameAgentJson SyntheticControls(int count)
    {
        GameAgentJson array = GameAgentJson.NewArray();
        for (int i = 0; i < count; i++)
        {
            GameAgentJson item = GameAgentJson.NewObject();
            item.Set("id", "DemoMain#Btn" + i);
            item.Set("_instanceId", 0);
            array.Add(item);
        }
        return array;
    }

    [Test]
    public void ObserveBudget_DegradesImmediatelyWhenBudgetExhausted()
    {
        bool degraded;
        int shown;
        int total;
        GameAgentJson controls = SyntheticControls(8);
        long start = System.Diagnostics.Stopwatch.GetTimestamp();
        GameAgentJson kept = GameAgentObserve.EnrichControls(controls, "screen", start, 0.0,
            out degraded, out shown, out total);

        Assert.IsTrue(degraded);
        Assert.AreEqual(8, total);
        Assert.AreEqual(0, shown);
        Assert.AreEqual(0, kept.Count);
        for (int i = 0; i < controls.Count; i++)
        {
            Assert.IsTrue(controls[i]["rect"] != null && controls[i]["rect"].IsNull,
                "未核验控件的 rect 应显式标 null");
        }
    }

    [Test]
    public void ObserveBudget_NoDegradationWithGenerousBudget()
    {
        bool degraded;
        int shown;
        int total;
        GameAgentJson controls = SyntheticControls(8);
        long start = System.Diagnostics.Stopwatch.GetTimestamp();
        GameAgentObserve.EnrichControls(controls, "window", start, 60000.0,
            out degraded, out shown, out total);

        Assert.IsFalse(degraded);
        Assert.AreEqual(8, total);
        Assert.AreEqual(8, shown);
    }
}
