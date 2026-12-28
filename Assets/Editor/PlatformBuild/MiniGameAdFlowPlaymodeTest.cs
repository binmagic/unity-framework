/**
 * [INPUT]: 依赖 MiniGameServices/MockAdProvider（UNITY_EDITOR 装配）、GameEntry.Lua.Env（playmode 运行时段）、
 *          launcher 场景（Assets/launcher.unity，AppStartupLoading 简化启动链直通 LianLianMain）；
 *          不依赖 LitJson（Editor 程序集 CS0433 风险，断言全部经 Lua DoString 返回布尔）
 * [OUTPUT]: 对外提供 MiniGameAdFlowPlaymodeTest.Run()：S2 Mock 广告 UI 全流程 playmode 验收——
 *          配置表读取/caps 判定/开复活窗→WatchVideo→ended==true 发奖（revive_times+1、hp 回满、窗口销毁）/
 *          cancel 不发奖/no-fill 降级/caps=false 隐藏按钮；覆盖 S1 遗留的 Fire→DispatchCSEvent→Lua 运行时段。
 *          逐项 PASS/FAIL；批处理 exit code = FAIL 数是否为 0
 * [POS]: Assets/Editor/PlatformBuild 的统一服务层 S2 验收工具。
 *        批处理：-executeMethod MiniGameAdFlowPlaymodeTest.Run；菜单 Build/MiniGame Services/S2 Ad Flow Test (Playmode)
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md；发奖纪律与契约见 Docs/minigame_services_design.md §3/D6
 */

using System;
using System.Collections.Generic;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;

[InitializeOnLoad]
public static class MiniGameAdFlowPlaymodeTest
{
    private const string ArmedKey = "MiniGameAdFlowTest.Armed";
    private const string LauncherScene = "Assets/launcher.unity";

    private static int s_Pass;
    private static int s_Fail;
    private static int s_StepIndex;
    private static double s_StepStart;
    private static bool s_StepEntered;
    private static string s_LastLuaError = "";
    private static List<Step> s_Steps;

    private class Step
    {
        public string name;
        public Func<bool> enter;   // 返回 false 直接 FAIL
        public Func<bool> poll;    // 跨帧轮询直至 true
        public float timeout;
    }

    static MiniGameAdFlowPlaymodeTest()
    {
        // InitializeOnLoad：域重载（进 playmode）后重新挂 update；SessionState 跨域重载存活
        EditorApplication.update -= Tick;
        EditorApplication.update += Tick;
    }

    [MenuItem("Build/MiniGame Services/S2 Ad Flow Test (Playmode)")]
    public static void Run()
    {
        s_Pass = 0;
        s_Fail = 0;
        s_Steps = null; // 重入时重建步骤表
        SessionState.SetBool(ArmedKey, true);
        Debug.Log("========== MiniGameServices S2 Ad Flow Test (Playmode) ==========");

        if (!EditorApplication.isPlaying)
        {
            EditorSceneManager.OpenScene(LauncherScene, OpenSceneMode.Single);
            EditorApplication.EnterPlaymode();
        }
        // 进入 playmode 触发域重载后由 Tick 从 WaitBoot 开始驱动
    }

    private static void Tick()
    {
        if (!SessionState.GetBool(ArmedKey, false)) return;
        if (!EditorApplication.isPlaying)
        {
            // playmode 被外部退出
            SessionState.SetBool(ArmedKey, false);
            return;
        }

        if (s_Steps == null) BuildSteps();

        if (s_StepIndex >= s_Steps.Count)
        {
            Finish();
            return;
        }

        Step step = s_Steps[s_StepIndex];
        if (!s_StepEntered)
        {
            s_StepEntered = true;
            s_StepStart = EditorApplication.timeSinceStartup;
            s_LastLuaError = "";
            try
            {
                if (step.enter != null && !step.enter())
                {
                    Fail(step.name + "（enter 返回 false）");
                    NextStep();
                    return;
                }
            }
            catch (Exception e)
            {
                Fail(step.name + "（enter 异常: " + e.Message + "）");
                NextStep();
                return;
            }
        }

        bool ok = false;
        try { ok = step.poll != null && step.poll(); }
        catch (Exception e) { s_LastLuaError = e.Message; }

        if (ok)
        {
            Pass(step.name);
            NextStep();
        }
        else if (EditorApplication.timeSinceStartup - s_StepStart > step.timeout)
        {
            Fail(step.name + string.Format("（超时 {0}s，lastLuaError: {1}）", step.timeout, s_LastLuaError));
            NextStep();
        }
    }

    private static void NextStep()
    {
        s_StepIndex++;
        s_StepEntered = false;
    }

    private static void Finish()
    {
        SessionState.SetBool(ArmedKey, false);
        Debug.Log(string.Format("========== S2 Ad Flow Test 结果: PASS={0} FAIL={1} ==========", s_Pass, s_Fail));
        bool batch = Application.isBatchMode;
        EditorApplication.ExitPlaymode();
        if (batch) EditorApplication.Exit(s_Fail > 0 ? 1 : 0);
    }

    private static void Pass(string name) { s_Pass++; Debug.Log("[PASS] " + name); }
    private static void Fail(string name) { s_Fail++; Debug.LogError("[FAIL] " + name); }

    // ===== Lua 驱动助手 =====

    private static bool LuaBool(string code)
    {
        if (GameEntry.Lua == null || GameEntry.Lua.Env == null) return false;
        object[] ret = GameEntry.Lua.Env.DoString(code);
        return ret != null && ret.Length > 0 && ret[0] is bool b && b;
    }

    private static bool GameBooted()
    {
        return GameEntry.Lua != null && GameEntry.Lua.HasGameStart;
    }

    private const string WatchVideoLua = @"
local w = UIManager:GetInstance():GetWindow(UIWindowNames.LianLianRevive)
if w == nil or w.View == nil or w.View.ctrl == nil then return false end
w.View.ctrl:WatchVideo()
return true";

    private const string ReviveReadyLua = @"
local w = UIManager:GetInstance():GetWindow(UIWindowNames.LianLianRevive)
return w ~= nil and w.View ~= nil and w.View.activeSelf == true";

    private const string MgrLua = @"local mgr = require('Game.LianLian.DataCenter.LianLianManager'):GetInstance() ";

    private static void BuildSteps()
    {
        s_Steps = new List<Step>();
        s_StepIndex = 0;
        s_StepEntered = false;

        // 0. 等启动（简化加载链直通 LianLianMain；首次 playmode 可能着色器编译，给足超时）
        s_Steps.Add(new Step {
            name = "启动完成（LianLianMain 已打开）",
            poll = () => GameBooted() && LuaBool(@"
return UIManager:GetInstance():GetWindow(UIWindowNames.LianLianMain) ~= nil"),
            timeout = 120f,
        });

        // 1. 测试钩子 + 打开对局窗口（PlayView.OnEnable 会 InitGame；LianLian_Revive 监听在 PlayView 上）
        s_Steps.Add(new Step {
            name = "测试钩子就绪 + 对局窗口打开",
            enter = () => {
                MockAdProvider.MockDelaySec = 0f;
                MockAdProvider.MockEnded = true;
                MockAdProvider.MockPrepareErr = 0;
                MockAdProvider.MockShowErr = 0;
                return LuaBool(@"
__S2 = { ready = false, revived = false, lastPayload = nil }
EventManager:GetInstance():AddListener('LianLian_Revive', function() __S2.revived = true end)
EventManager:GetInstance():AddListener('MiniGameServiceHandle', function(p) __S2.lastPayload = p end)
UIManager:GetInstance():OpenWindow(UIWindowNames.LianLianPlay)
__S2.ready = true
return true");
            },
            poll = () => LuaBool(@"
local w = UIManager:GetInstance():GetWindow(UIWindowNames.LianLianPlay)
return __S2 ~= nil and __S2.ready == true and w ~= nil and w.View ~= nil and w.View.activeSelf == true"),
            timeout = 30f,
        });

        // 2. 配置表读取 + caps 判定（mock 平台行）
        s_Steps.Add(new Step {
            name = "配置表读取：GetAdUnitId=mock_reward_001 且 IsAdEnabled=true",
            poll = () => LuaBool(@"
local mg = DataCenter.MiniGameManager
return mg:GetAdUnitId('reward') == 'mock_reward_001' and mg:IsAdEnabled('reward') == true"),
            timeout = 10f,
        });

        // 3. A：ended=true 发奖全链路（Lua→C#→Mock→队列→Fire→DispatchCSEvent→Lua→广播→revive）
        s_Steps.Add(new Step {
            name = "A 开复活窗",
            enter = () => LuaBool(MgrLua + @"
__S2.rt0 = mgr.state.revive_times
__S2.revived = false
__S2.lastPayload = nil
UIManager:GetInstance():OpenWindow(UIWindowNames.LianLianRevive, { reviveTimes = mgr.state.revive_times })
return true"),
            poll = () => LuaBool(ReviveReadyLua),
            timeout = 15f,
        });
        s_Steps.Add(new Step {
            name = "A WatchVideo→ended=true 发奖（revive_times+1、hp 回满、窗口销毁）",
            enter = () => LuaBool(WatchVideoLua),
            poll = () => LuaBool(MgrLua + @"
local Const = require('Game.LianLian.Config.LianLianConst')
return __S2.revived == true
   and mgr.state.revive_times == __S2.rt0 + 1
   and mgr.state.hp == Const.HP_NUM
   and UIManager:GetInstance():GetWindow(UIWindowNames.LianLianRevive) == nil"),
            timeout = 10f,
        });

        // 4. B：cancel（ended=false）不发奖
        s_Steps.Add(new Step {
            name = "B 开复活窗（MockEnded=false）",
            enter = () => {
                MockAdProvider.MockEnded = false;
                return LuaBool(MgrLua + @"
__S2.revived = false
__S2.lastPayload = nil
__S2.rtB = mgr.state.revive_times
UIManager:GetInstance():OpenWindow(UIWindowNames.LianLianRevive, { reviveTimes = mgr.state.revive_times })
return true");
            },
            poll = () => LuaBool(ReviveReadyLua),
            timeout = 15f,
        });
        s_Steps.Add(new Step {
            name = "B WatchVideo→cancel errCode=4",
            enter = () => LuaBool(WatchVideoLua),
            poll = () => LuaBool(@"return __S2.lastPayload ~= nil and __S2.lastPayload.errCode == 4"),
            timeout = 10f,
        });
        s_Steps.Add(new Step {
            name = "B 断言：不发奖、次数不变、窗口仍在",
            poll = () => LuaBool(MgrLua + @"
return __S2.revived == false and mgr.state.revive_times == __S2.rtB
   and UIManager:GetInstance():GetWindow(UIWindowNames.LianLianRevive) ~= nil"),
            timeout = 5f,
        });

        // 5. C：no-fill（prepare 失败）降级，复用仍开着的窗口
        s_Steps.Add(new Step {
            name = "C WatchVideo→no-fill errCode=5（MockPrepareErr=5）",
            enter = () => {
                MockAdProvider.MockPrepareErr = 5;
                MockAdProvider.MockEnded = true;
                return LuaBool(@"
__S2.lastPayload = nil
__S2.revived = false
return true") && LuaBool(WatchVideoLua);
            },
            poll = () => LuaBool(@"return __S2.lastPayload ~= nil and __S2.lastPayload.errCode == 5"),
            timeout = 10f,
        });
        s_Steps.Add(new Step {
            name = "C 断言：不发奖、窗口仍在",
            enter = () => { MockAdProvider.MockPrepareErr = 0; return true; },
            poll = () => LuaBool(MgrLua + @"
return __S2.revived == false and mgr.state.revive_times == __S2.rtB
   and UIManager:GetInstance():GetWindow(UIWindowNames.LianLianRevive) ~= nil"),
            timeout = 5f,
        });

        // 6. D：caps.ad.reward=false → VideoBtn 隐藏（UI 降级路径）
        s_Steps.Add(new Step {
            name = "D 关闭复活窗",
            enter = () => LuaBool(@"
UIManager:GetInstance():DestroyWindow(UIWindowNames.LianLianRevive)
return true"),
            poll = () => LuaBool(@"return UIManager:GetInstance():GetWindow(UIWindowNames.LianLianRevive) == nil"),
            timeout = 10f,
        });
        s_Steps.Add(new Step {
            name = "D caps.reward=false 开窗→VideoBtn 隐藏",
            enter = () => LuaBool(@"
local mg = DataCenter.MiniGameManager
__S2.capsBak = mg.caps
mg.caps = { platform = 'mock', ad = { reward = false, banner = false, interstitial = false } }
UIManager:GetInstance():OpenWindow(UIWindowNames.LianLianRevive, { reviveTimes = 0 })
return true"),
            poll = () => LuaBool(@"
local w = UIManager:GetInstance():GetWindow(UIWindowNames.LianLianRevive)
return w ~= nil and w.View ~= nil and w.View.activeSelf == true
   and w.View.videoBtn ~= nil and w.View.videoBtn.gameObject.activeSelf == false"),
            timeout = 15f,
        });
        s_Steps.Add(new Step {
            name = "D 恢复 caps 并关窗",
            enter = () => LuaBool(@"
local mg = DataCenter.MiniGameManager
if __S2.capsBak ~= nil then mg.caps = __S2.capsBak end
UIManager:GetInstance():DestroyWindow(UIWindowNames.LianLianRevive)
return true"),
            poll = () => LuaBool(@"return UIManager:GetInstance():GetWindow(UIWindowNames.LianLianRevive) == nil"),
            timeout = 10f,
        });
    }
}