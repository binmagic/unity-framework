/**
 * [INPUT]: 依赖 MiniGameServices 路由器 + MockAdProvider（UNITY_EDITOR 装配）、UnityEditor 菜单；
 *          不依赖 LitJson（Editor 程序集存在内嵌与 dll 两份 LitJson 的 CS0433 风险，断言用字符串匹配）
 * [OUTPUT]: 对外提供 MiniGameServicesSmokeTest.Run()：S1 Mock 全链路冒烟——caps/prepare/show(ended 与 cancel)/
 *          banner 生命周期/插屏/预留命令 UNSUPPORTED/错误旋钮/同步缓存键，逐项 PASS/FAIL，任一 FAIL 抛异常（批处理 exit≠0）
 * [POS]: Assets/Editor/PlatformBuild 的统一服务层 S1 验收工具。批处理：-executeMethod MiniGameServicesSmokeTest.Run
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md；契约断言与 services_design §3 一致
 */

using System;
using UnityEditor;
using UnityEngine;

public static class MiniGameServicesSmokeTest
{
    private static int s_Pass;
    private static int s_Fail;

    [MenuItem("Build/校验检查/MiniGame Services/1. S1 Smoke Test (Mock)", false, 3200)]
    public static void Run()
    {
        s_Pass = 0;
        s_Fail = 0;
        Debug.Log("========== MiniGameServices S1 Smoke Test ==========");

        // 同步执行（去掉 mock 延迟，无需 Tick）
        MockAdProvider.MockDelaySec = 0f;
        MockAdProvider.MockEnded = true;
        MockAdProvider.MockPrepareErr = 0;
        MockAdProvider.MockShowErr = 0;

        MiniGameServices.Shutdown(); // 幂等重置
        MiniGameServices.Initialize();

        // 1. caps
        string caps = MiniGameServices.GetData("MG_CAPS");
        Check("caps.platform=mock", caps.Contains("\"platform\":\"mock\""));
        Check("caps.ad.reward=true", caps.Contains("\"reward\":true"));

        // 2. 激励视频 prepare → ready
        MiniGameServices.SendCommand("MG_AD_REWARD_PREPARE", "{\"reqId\":\"t1\",\"unitId\":\"u1\"}");
        string r1 = MiniGameServices.GetData("MG_LAST_RESULT:t1");
        Check("prepare errCode=0", r1.Contains("\"errCode\":0"));
        Check("prepare ready=true", r1.Contains("\"ready\":true"));
        Check("ready 缓存=1", MiniGameServices.GetData("MG_AD_REWARD_READY:u1") == "1");

        // 3. show → ended=true（发奖依据 D6）
        MiniGameServices.SendCommand("MG_AD_REWARD_SHOW", "{\"reqId\":\"t2\",\"unitId\":\"u1\",\"sceneTag\":\"revive\"}");
        string r2 = MiniGameServices.GetData("MG_LAST_RESULT:t2");
        Check("show errCode=0", r2.Contains("\"errCode\":0"));
        Check("show ended=true", r2.Contains("\"ended\":true"));
        Check("show sceneTag 透传", r2.Contains("\"sceneTag\":\"revive\""));
        Check("show 后 ready 消耗=0", MiniGameServices.GetData("MG_AD_REWARD_READY:u1") == "0");

        // 4. 未 prepare 直接 show → NoFill(5)
        MiniGameServices.SendCommand("MG_AD_REWARD_SHOW", "{\"reqId\":\"t3\",\"unitId\":\"u_never\"}");
        Check("未 prepare show errCode=5", MiniGameServices.GetData("MG_LAST_RESULT:t3").Contains("\"errCode\":5"));

        // 5. 中途关闭 → Cancel(4) + ended=false（不发奖）
        MockAdProvider.MockEnded = false;
        MiniGameServices.SendCommand("MG_AD_REWARD_PREPARE", "{\"reqId\":\"t4\",\"unitId\":\"u1\"}");
        MiniGameServices.SendCommand("MG_AD_REWARD_SHOW", "{\"reqId\":\"t5\",\"unitId\":\"u1\"}");
        string r5 = MiniGameServices.GetData("MG_LAST_RESULT:t5");
        Check("中途关闭 errCode=4", r5.Contains("\"errCode\":4"));
        Check("中途关闭 ended=false", r5.Contains("\"ended\":false"));
        MockAdProvider.MockEnded = true;

        // 6. prepare 错误旋钮 → NO_FILL(5)
        MockAdProvider.MockPrepareErr = 5;
        MiniGameServices.SendCommand("MG_AD_REWARD_PREPARE", "{\"reqId\":\"t6\",\"unitId\":\"u2\"}");
        Check("prepare 无库存 errCode=5", MiniGameServices.GetData("MG_LAST_RESULT:t6").Contains("\"errCode\":5"));
        Check("无库存 ready 缓存≠1", MiniGameServices.GetData("MG_AD_REWARD_READY:u2") != "1");
        MockAdProvider.MockPrepareErr = 0;

        // 7. banner 生命周期
        MiniGameServices.SendCommand("MG_AD_BANNER_CREATE", "{\"reqId\":\"t7\",\"unitId\":\"b1\",\"style\":{\"left\":0,\"top\":100,\"width\":300,\"height\":80}}");
        string r7 = MiniGameServices.GetData("MG_LAST_RESULT:t7");
        Check("bannerCreate errCode=0", r7.Contains("\"errCode\":0"));
        Check("bannerCreate 分配 adId", r7.Contains("\"adId\":\"mock_banner_"));
        string adId = ExtractString(r7, "adId");
        MiniGameServices.SendCommand("MG_AD_BANNER_SHOW", "{\"reqId\":\"t8\",\"adId\":\"" + adId + "\"}");
        Check("bannerShow ok", MiniGameServices.GetData("MG_LAST_RESULT:t8").Contains("\"ok\":true"));
        MiniGameServices.SendCommand("MG_AD_BANNER_HIDE", "{\"reqId\":\"t9\",\"adId\":\"" + adId + "\"}");
        Check("bannerHide ok", MiniGameServices.GetData("MG_LAST_RESULT:t9").Contains("\"ok\":true"));
        MiniGameServices.SendCommand("MG_AD_BANNER_DESTROY", "{\"reqId\":\"t10\",\"adId\":\"" + adId + "\"}");
        Check("bannerDestroy ok", MiniGameServices.GetData("MG_LAST_RESULT:t10").Contains("\"ok\":true"));
        MiniGameServices.SendCommand("MG_AD_BANNER_SHOW", "{\"reqId\":\"t11\",\"adId\":\"" + adId + "\"}");
        Check("销毁后 show errCode=7", MiniGameServices.GetData("MG_LAST_RESULT:t11").Contains("\"errCode\":7"));

        // 8. 插屏
        MiniGameServices.SendCommand("MG_AD_INTERSTITIAL_SHOW", "{\"reqId\":\"t12\",\"unitId\":\"i1\"}");
        Check("interstitial closed=true", MiniGameServices.GetData("MG_LAST_RESULT:t12").Contains("\"closed\":true"));

        // 9. 预留命令（D11）→ UNSUPPORTED(1)
        MiniGameServices.SendCommand("MG_CLOUD_LIST", "{\"reqId\":\"t13\"}");
        Check("预留 MG_CLOUD_LIST errCode=1", MiniGameServices.GetData("MG_LAST_RESULT:t13").Contains("\"errCode\":1"));
        MiniGameServices.SendCommand("MG_RANK_SUBMIT", "{\"reqId\":\"t14\"}");
        Check("预留 MG_RANK_SUBMIT errCode=1", MiniGameServices.GetData("MG_LAST_RESULT:t14").Contains("\"errCode\":1"));

        // 10. 缺 reqId 容错 + 未知键
        MiniGameServices.SendCommand("MG_AD_REWARD_PREPARE", "{\"unitId\":\"u3\"}");
        Check("缺 reqId 不崩（auto 生成）", true);
        Check("未知同步键返回空", MiniGameServices.GetData("MG_NOT_EXIST") == "");

        MiniGameServices.Shutdown();

        Debug.Log(string.Format("========== Smoke Test 结果: PASS={0} FAIL={1} ==========", s_Pass, s_Fail));
        if (s_Fail > 0)
        {
            throw new Exception("MiniGameServices S1 冒烟测试存在 FAIL，见上方日志");
        }
    }

    private static void Check(string name, bool ok)
    {
        if (ok) { s_Pass++; Debug.Log("[PASS] " + name); }
        else { s_Fail++; Debug.LogError("[FAIL] " + name); }
    }

    private static string ExtractString(string json, string key)
    {
        string marker = "\"" + key + "\":\"";
        int i = json.IndexOf(marker, StringComparison.Ordinal);
        if (i < 0) return "";
        int start = i + marker.Length;
        int end = json.IndexOf('"', start);
        return end > start ? json.Substring(start, end - start) : "";
    }
}