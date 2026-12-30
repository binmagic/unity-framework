/**
 * [INPUT]: 依赖 MiniGameServices/MockAdProvider（UNITY_EDITOR 装配）、GameEntry.Lua.Env（playmode 运行时段）、
 *          launcher 场景（Assets/launcher.unity，AppStartupLoading 简化启动链→DemoLoading→DemoMain）；
 *          不依赖 LitJson（Editor 程序集 CS0433 风险，断言全部经 Lua DoString 返回布尔）
 * [OUTPUT]: 对外提供 MiniGameAdFlowPlaymodeTest.Run()：Mock 广告 UI 全流程 playmode 验收（Demo 入口版）——
 *          配置表读取/caps 判定/GetAdErrorDesc/DemoMain.OnAdClick→ended==true 发奖（DemoTips+ad_reward_grant 埋点）/
 *          cancel 不发奖/no-fill 降级/caps=false 隐藏 AdBtn；覆盖 Fire→DispatchCSEvent→Lua 运行时段。
 *          逐项 PASS/FAIL；批处理 exit code = FAIL 数是否为 0
 * [POS]: Assets/Editor/PlatformBuild 的统一服务层验收工具（S2 落地于 LianLianRevive，master 合并后迁 DemoMain）。
 *        批处理：-executeMethod MiniGameAdFlowPlaymodeTest.Run；菜单 Build/校验检查/MiniGame Services/2. S2 Ad Flow Test (Playmode)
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

    [MenuItem("Build/校验检查/MiniGame Services/2. S2 Ad Flow Test (Playmode)", false, 3210)]
    public static void Run()
    {
        s_Pass = 0;
        s_Fail = 0;
        s_Steps = null; // 重入时重建步骤表
        SessionState.SetBool(ArmedKey, true);
        Debug.Log("========== MiniGameServices Ad Flow Test (Playmode, Demo) ==========");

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
        Debug.Log(string.Format("========== Ad Flow Test 结果: PASS={0} FAIL={1} ==========", s_Pass, s_Fail));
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

    private const string AdClickLua = @"
local w = UIManager:GetInstance():GetWindow(UIWindowNames.DemoMain)
if w == nil or w.View == nil then return false end
w.View:OnAdClick()
return true";

    private const string DemoMainReadyLua = @"
local w = UIManager:GetInstance():GetWindow(UIWindowNames.DemoMain)
return w ~= nil and w.View ~= nil and w.View.activeSelf == true";

    private static void BuildSteps()
    {
        s_Steps = new List<Step>();
        s_StepIndex = 0;
        s_StepEntered = false;

        // 0. 等启动（简化加载链→DemoLoading 1.5s→DemoMain；首次 playmode 可能着色器编译，给足超时）
        s_Steps.Add(new Step {
            name = "启动完成（DemoMain 已打开）",
            poll = () => GameBooted() && LuaBool(DemoMainReadyLua),
            timeout = 120f,
        });

        // 1. 测试钩子：捕获 DemoTips 文案/埋点/服务事件；Mock 旋钮归零
        s_Steps.Add(new Step {
            name = "测试钩子就绪（Tips/Record/事件捕获）+ AdBtn 可见",
            enter = () => {
                MockAdProvider.MockDelaySec = 0f;
                MockAdProvider.MockEnded = true;
                MockAdProvider.MockPrepareErr = 0;
                MockAdProvider.MockShowErr = 0;
                return LuaBool(@"
__S2 = { lastPayload = nil, lastTips = nil, lastTrack = nil }
local ui = UIManager:GetInstance()
local origOpen = ui.OpenWindow
ui.OpenWindow = function(self, name, data, ...)
    if name == UIWindowNames.DemoTips then
        __S2.lastTips = data and data.desc or nil
    end
    return origOpen(self, name, data, ...)
end
local origRecord = PostEventLog.Record
PostEventLog.Record = function(name, ...)
    __S2.lastTrack = name
    return origRecord(name, ...)
end
EventManager:GetInstance():AddListener('MiniGameServiceHandle', function(p) __S2.lastPayload = p end)
return true");
            },
            poll = () => LuaBool(@"
local w = UIManager:GetInstance():GetWindow(UIWindowNames.DemoMain)
return __S2 ~= nil and w ~= nil and w.View ~= nil
   and w.View.adBtn ~= nil and w.View.adBtn.gameObject.activeSelf == true"),
            timeout = 30f,
        });

        // 2. 配置表读取 + caps 判定 + GetAdErrorDesc（mock 平台行）
        s_Steps.Add(new Step {
            name = "配置表读取 + GetAdErrorDesc 映射",
            poll = () => LuaBool(@"
local mg = DataCenter.MiniGameManager
return mg:GetAdUnitId('reward') == 'mock_reward_001'
   and mg:IsAdEnabled('reward') == true
   and mg:GetAdErrorDesc(0) == nil
   and mg:GetAdErrorDesc(4) == '需要看完视频才能获得奖励'
   and mg:GetAdErrorDesc(99) == '广告播放失败，请稍后再试'"),
            timeout = 10f,
        });

        // 3. A：ended=true 发奖全链路（Lua→C#→Mock→队列→Fire→DispatchCSEvent→Lua→DemoTips+埋点）
        s_Steps.Add(new Step {
            name = "A OnAdClick→ended=true 发奖（DemoTips 奖励文案 + ad_reward_grant 埋点）",
            enter = () => LuaBool(@"
__S2.lastPayload = nil
__S2.lastTips = nil
__S2.lastTrack = nil
return true") && LuaBool(AdClickLua),
            poll = () => LuaBool(@"
return __S2.lastPayload ~= nil
   and __S2.lastPayload.errCode == 0
   and __S2.lastPayload.data ~= nil and __S2.lastPayload.data.ended == true
   and __S2.lastTips == '观看完成，奖励已发放（演示）'
   and __S2.lastTrack == 'ad_reward_grant'
   and UIManager:GetInstance():GetWindow(UIWindowNames.DemoTips) ~= nil"),
            timeout = 10f,
        });

        // 4. B：cancel（ended=false）不发奖
        s_Steps.Add(new Step {
            name = "B OnAdClick→cancel errCode=4（MockEnded=false）",
            enter = () => {
                MockAdProvider.MockEnded = false;
                return LuaBool(@"
__S2.lastPayload = nil
__S2.lastTips = nil
__S2.lastTrack = nil
return true") && LuaBool(AdClickLua);
            },
            poll = () => LuaBool(@"
return __S2.lastPayload ~= nil and __S2.lastPayload.errCode == 4
   and __S2.lastTips == '需要看完视频才能获得奖励'
   and __S2.lastTrack == nil
   and UIManager:GetInstance():GetWindow(UIWindowNames.DemoTips) ~= nil"),
            timeout = 10f,
        });

        // 5. C：no-fill（prepare 失败）降级
        s_Steps.Add(new Step {
            name = "C OnAdClick→no-fill errCode=5（MockPrepareErr=5）",
            enter = () => {
                MockAdProvider.MockPrepareErr = 5;
                MockAdProvider.MockEnded = true;
                return LuaBool(@"
__S2.lastPayload = nil
__S2.lastTips = nil
__S2.lastTrack = nil
return true") && LuaBool(AdClickLua);
            },
            poll = () => LuaBool(@"
return __S2.lastPayload ~= nil and __S2.lastPayload.errCode == 5
   and __S2.lastTips == '暂无广告库存，请稍后再试'
   and __S2.lastTrack == nil
   and UIManager:GetInstance():GetWindow(UIWindowNames.DemoTips) ~= nil"),
            timeout = 10f,
        });
        s_Steps.Add(new Step {
            name = "C 恢复 MockPrepareErr=0",
            enter = () => { MockAdProvider.MockPrepareErr = 0; return true; },
            poll = () => true,
            timeout = 5f,
        });

        // 6. D：caps.ad.reward=false → 重开 DemoMain → AdBtn 隐藏（UI 降级路径）
        s_Steps.Add(new Step {
            name = "D caps.reward=false 重开 DemoMain→AdBtn 隐藏",
            enter = () => LuaBool(@"
local mg = DataCenter.MiniGameManager
__S2.capsBak = mg.caps
mg.caps = { platform = 'mock', ad = { reward = false, banner = false, interstitial = false } }
UIManager:GetInstance():DestroyWindow(UIWindowNames.DemoMain)
UIManager:GetInstance():OpenWindow(UIWindowNames.DemoMain)
return true"),
            poll = () => LuaBool(@"
local w = UIManager:GetInstance():GetWindow(UIWindowNames.DemoMain)
return w ~= nil and w.View ~= nil and w.View.activeSelf == true
   and w.View.adBtn ~= nil and w.View.adBtn.gameObject.activeSelf == false"),
            timeout = 15f,
        });
        s_Steps.Add(new Step {
            name = "D 恢复 caps 重开 DemoMain→AdBtn 恢复可见",
            enter = () => LuaBool(@"
local mg = DataCenter.MiniGameManager
if __S2.capsBak ~= nil then mg.caps = __S2.capsBak end
UIManager:GetInstance():DestroyWindow(UIWindowNames.DemoMain)
UIManager:GetInstance():OpenWindow(UIWindowNames.DemoMain)
return true"),
            poll = () => LuaBool(@"
local w = UIManager:GetInstance():GetWindow(UIWindowNames.DemoMain)
return w ~= nil and w.View ~= nil and w.View.activeSelf == true
   and w.View.adBtn ~= nil and w.View.adBtn.gameObject.activeSelf == true"),
            timeout = 15f,
        });
    }
}