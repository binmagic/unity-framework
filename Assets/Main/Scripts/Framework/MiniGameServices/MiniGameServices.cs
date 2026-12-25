/**
 * [INPUT]: 依赖 IAdService 契约与各平台适配器（MockAdProvider/TapTapAdService，按编译宏装配）、
 *          LitJson（JsonMapper/JsonData）、GameEntry.Sdk.SendDataToGame 事件回传通道、Log
 * [OUTPUT]: 对外提供 MiniGameServices 静态路由器：MG_* 命令路由（SendCommand）、同步键读取（GetData）、
 *          MG_CAPS 能力表、reqId/MG_LAST_RESULT/MG_AD_REWARD_READY 缓存、错误归一化、onMiniGameService 事件回传
 * [POS]: MiniGameServices 统一服务层的路由中枢（Docs/minigame_services_design.md §2/§3）。
 *        SDKManager 只做 MG_ 前缀转发，不含业务；本类不直接调平台 SDK（分层纪律）。
 *        D11：本期只路由广告（MG_AD_*）；MG_CLOUD_* / MG_RANK_* / MG_ACHV_* 预留，调用回 UNSUPPORTED
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md；命令/键/payload 契约与 services_design §3 一致，改契约先改文档
 */

using System;
using System.Collections.Generic;
using GameFramework;
using LitJson;

/// <summary>
/// 小游戏统一服务层路由器（静态）。
/// 链路：Lua SendDataToNative("MG_*") → SDKManager 转发 → SendCommand → 适配器 →
///       Complete → SendDataToGame("onMiniGameService") → SDKManager.HandleEvent →
///       Fire(EventId.SDK_MiniGameService, json) → Lua EventManager（GameEntry.Event 为
///       AllowNoHandler|AllowMultiHandler，无 C# handler 不抛异常，且无条件 DispatchCSEvent 到 Lua）。
/// 说明：广告不强制登录（四端皆然），S1 不做登录前置拦截；NotLogin 错误码预留。
/// </summary>
public static class MiniGameServices
{
    private const string LastResultPrefix = "MG_LAST_RESULT:";
    private const string RewardReadyPrefix = "MG_AD_REWARD_READY:";

    private static IAdService s_Ad;
    private static bool s_Initialized;
    private static int s_AutoReqId;
    private static string s_CapsJson;

    private static readonly Dictionary<string, string> s_LastResults = new Dictionary<string, string>();
    private static readonly Dictionary<string, string> s_RewardReady = new Dictionary<string, string>();

    /// <summary>装配适配器（幂等）。Editor 恒 Mock（开发/验证环境）；WebGL 按平台宏择一；其余运行时暂不装配（回 UNSUPPORTED）</summary>
    public static void Initialize()
    {
        if (s_Initialized) return;
        s_Initialized = true;

#if UNITY_EDITOR
        s_Ad = new MockAdProvider();
#elif UNITY_WEBGL && TAPTAP_MINIGAME
        s_Ad = new TapTapAdService();
#endif
        // S3~S5 落 WeChatAdService/DouyinAdService/MiniGame4399AdService 后在此加 #elif 分支；
        // 未装配平台 s_Ad=null → 命令回 UNSUPPORTED（不 mock 生产环境）。

        s_CapsJson = BuildCapsJson();
        Log.Info("[MiniGameServices] Initialize, adapter = {0}, caps = {1}",
            s_Ad != null ? s_Ad.Platform : "none", s_CapsJson);
    }

    public static void Shutdown()
    {
        if (s_Ad != null)
        {
            s_Ad.Shutdown();
            s_Ad = null;
        }
        s_LastResults.Clear();
        s_RewardReady.Clear();
        s_CapsJson = null;
        s_Initialized = false;
    }

    /// <summary>SDKManager 用：是否服务层命令（MG_ 前缀）</summary>
    public static bool IsServiceCommand(string funcName)
    {
        return funcName != null && funcName.StartsWith("MG_");
    }

    /// <summary>异步命令入口。json 必带 reqId（缺失时容错自动生成并告警）；结果经 onMiniGameService 回传 + MG_LAST_RESULT 缓存</summary>
    public static void SendCommand(string cmd, string json)
    {
        if (!s_Initialized) Initialize();

        JsonData args = null;
        try
        {
            if (!string.IsNullOrEmpty(json)) args = JsonMapper.ToObject(json);
        }
        catch (Exception e)
        {
            Log.Error("[MiniGameServices] SendCommand({0}) json 解析失败: {1}", cmd, e.Message);
        }

        string reqId = GetString(args, "reqId");
        if (string.IsNullOrEmpty(reqId))
        {
            reqId = "auto_" + (++s_AutoReqId);
            Log.Warning("[MiniGameServices] {0} 缺 reqId，容错生成 {1}（Lua 侧应自增管理）", cmd, reqId);
        }

        // 预留能力（D11 暂不接）：明确回 UNSUPPORTED，不静默
        if (cmd.StartsWith("MG_CLOUD_") || cmd.StartsWith("MG_RANK_") || cmd.StartsWith("MG_ACHV_"))
        {
            Complete("reserved", cmd, reqId, AdResult.Error(MiniGameServiceError.Unsupported, null, "D11: 云存档/排行榜/成就暂不接（预留设计见 services_design §10）"));
            return;
        }

        if (cmd.StartsWith("MG_AD_"))
        {
            RouteAd(cmd, reqId, args);
            return;
        }

        Complete("unknown", cmd, reqId, AdResult.Error(MiniGameServiceError.Unsupported, null, "未知命令: " + cmd));
    }

    /// <summary>同步键入口（GetDataFromNative("MG_*")）</summary>
    public static string GetData(string key)
    {
        if (key == "MG_CAPS")
        {
            return s_CapsJson ?? BuildCapsJson();
        }
        if (key.StartsWith(LastResultPrefix))
        {
            string v;
            s_LastResults.TryGetValue(key.Substring(LastResultPrefix.Length), out v);
            return v ?? "";
        }
        if (key.StartsWith(RewardReadyPrefix))
        {
            string v;
            s_RewardReady.TryGetValue(key.Substring(RewardReadyPrefix.Length), out v);
            return v ?? "";
        }
        return "";
    }

    /// <summary>帧驱动（SDKManager.OnUpdate 调）：jslib 轮询 / mock 延迟队列</summary>
    public static void Tick()
    {
        if (s_Ad != null) s_Ad.Tick();
    }

    /// <summary>适配器主动事件入口（无 reqId，如广告 onLoad/onError 预备状态变化）</summary>
    public static void EmitAdEvent(string action, AdResult r)
    {
        Complete("ad", action, "", r);
    }

    // ================= 内部 =================

    private static void RouteAd(string cmd, string reqId, JsonData args)
    {
        if (s_Ad == null)
        {
            Complete("ad", ActionOf(cmd), reqId, AdResult.Error(MiniGameServiceError.Unsupported, null, "当前运行环境未装配广告适配器"));
            return;
        }

        string unitId = GetString(args, "unitId");
        string adId = GetString(args, "adId");
        string sceneTag = GetString(args, "sceneTag");
        AdCaps caps = s_Ad.Caps;

        switch (cmd)
        {
            case "MG_AD_REWARD_PREPARE":
                if (!caps.reward) { Complete("ad", "rewardPrepare", reqId, AdResult.Error(MiniGameServiceError.Unsupported, null, caps.pendingReason)); return; }
                if (string.IsNullOrEmpty(unitId)) { Complete("ad", "rewardPrepare", reqId, AdResult.Error(MiniGameServiceError.Config, null, "缺 unitId（走 MiniGameAdConfig 配置表）")); return; }
                s_Ad.RewardPrepare(unitId, r =>
                {
                    if (r.errCode == MiniGameServiceError.Ok) s_RewardReady[unitId] = r.ready ? "1" : "0";
                    r.unitId = unitId;
                    Complete("ad", "rewardPrepare", reqId, r);
                });
                break;

            case "MG_AD_REWARD_SHOW":
                if (!caps.reward) { Complete("ad", "rewardShow", reqId, AdResult.Error(MiniGameServiceError.Unsupported, null, caps.pendingReason)); return; }
                if (string.IsNullOrEmpty(unitId)) { Complete("ad", "rewardShow", reqId, AdResult.Error(MiniGameServiceError.Config, null, "缺 unitId")); return; }
                // 契约级生命周期守卫（services_design §4.4）：SHOW 前必须 PREPARE 就绪，各适配器行为统一
                string readyVal;
                s_RewardReady.TryGetValue(unitId, out readyVal);
                if (readyVal != "1") { Complete("ad", "rewardShow", reqId, AdResult.Error(MiniGameServiceError.NoFill, null, "未就绪，请先 MG_AD_REWARD_PREPARE")); return; }
                s_Ad.RewardShow(unitId, sceneTag, r =>
                {
                    s_RewardReady[unitId] = "0"; // 展示即消耗就绪态，下次需重新 PREPARE
                    r.unitId = unitId;
                    r.sceneTag = sceneTag;
                    Complete("ad", "rewardShow", reqId, r);
                });
                break;

            case "MG_AD_BANNER_CREATE":
                if (!caps.banner) { Complete("ad", "bannerCreate", reqId, AdResult.Error(MiniGameServiceError.Unsupported)); return; }
                float left = GetFloat(args, "style", "left");
                float top = GetFloat(args, "style", "top");
                float width = GetFloat(args, "style", "width");
                float height = GetFloat(args, "style", "height");
                s_Ad.BannerCreate(unitId, left, top, width, height, r =>
                {
                    r.unitId = unitId;
                    Complete("ad", "bannerCreate", reqId, r);
                });
                break;

            case "MG_AD_BANNER_SHOW":
                if (!caps.banner) { Complete("ad", "bannerShow", reqId, AdResult.Error(MiniGameServiceError.Unsupported)); return; }
                s_Ad.BannerShow(adId, r => Complete("ad", "bannerShow", reqId, r));
                break;

            case "MG_AD_BANNER_HIDE":
                if (!caps.banner) { Complete("ad", "bannerHide", reqId, AdResult.Error(MiniGameServiceError.Unsupported)); return; }
                s_Ad.BannerHide(adId, r => Complete("ad", "bannerHide", reqId, r));
                break;

            case "MG_AD_BANNER_DESTROY":
                if (!caps.banner) { Complete("ad", "bannerDestroy", reqId, AdResult.Error(MiniGameServiceError.Unsupported)); return; }
                s_Ad.BannerDestroy(adId, r => Complete("ad", "bannerDestroy", reqId, r));
                break;

            case "MG_AD_INTERSTITIAL_SHOW":
                if (!caps.interstitial) { Complete("ad", "interstitialShow", reqId, AdResult.Error(MiniGameServiceError.Unsupported)); return; }
                s_Ad.InterstitialShow(unitId, r =>
                {
                    r.unitId = unitId;
                    Complete("ad", "interstitialShow", reqId, r);
                });
                break;

            default:
                Complete("ad", cmd, reqId, AdResult.Error(MiniGameServiceError.Unsupported, null, "未知广告命令: " + cmd));
                break;
        }
    }

    /// <summary>归一化结果 → payload JSON → 缓存 + 事件回传（双通道，D9）</summary>
    private static void Complete(string service, string action, string reqId, AdResult r)
    {
        try
        {
            JsonData payload = new JsonData();
            payload["service"] = service;
            payload["action"] = action;
            payload["reqId"] = reqId ?? "";
            payload["errCode"] = r.errCode;

            JsonData data = new JsonData();
            switch (action)
            {
                case "rewardPrepare":
                    data["ready"] = r.ready;
                    data["unitId"] = r.unitId ?? "";
                    break;
                case "rewardShow":
                    data["ended"] = r.ended;
                    data["unitId"] = r.unitId ?? "";
                    data["sceneTag"] = r.sceneTag ?? "";
                    break;
                case "bannerCreate":
                    data["adId"] = r.adId ?? "";
                    data["unitId"] = r.unitId ?? "";
                    break;
                case "bannerShow":
                case "bannerHide":
                case "bannerDestroy":
                    data["ok"] = r.ok;
                    break;
                case "interstitialShow":
                    data["closed"] = r.closed;
                    data["unitId"] = r.unitId ?? "";
                    break;
                case "rewardLoad":
                case "rewardError":
                    data["unitId"] = r.unitId ?? "";
                    data["ready"] = r.ready;
                    break;
                default:
                    data["ok"] = r.errCode == MiniGameServiceError.Ok;
                    break;
            }
            payload["data"] = data;

            if (!string.IsNullOrEmpty(r.platformCode)) payload["platformCode"] = r.platformCode;
            if (!string.IsNullOrEmpty(r.platformMsg)) payload["platformMsg"] = r.platformMsg;

            string json = payload.ToJson();
            if (!string.IsNullOrEmpty(reqId)) s_LastResults[reqId] = json;

            // 回传走现有链路：SendDataToGame → OnUpdate 队列 → HandleEvent → Fire(SDK_MiniGameService)
            // 防御：GameEntry 未初始化（如 Editor 冒烟测试）时只缓存不回传
            if (GameEntry.Sdk != null)
            {
                GameEntry.Sdk.SendDataToGame("onMiniGameService", json);
            }
            else
            {
                Log.Warning("[MiniGameServices] GameEntry.Sdk 未初始化，结果仅缓存（{0}/{1}）", service, action);
            }
        }
        catch (Exception e)
        {
            Log.Error("[MiniGameServices] Complete({0}/{1}) 异常: {2}", service, action, e);
        }
    }

    private static string BuildCapsJson()
    {
        JsonData caps = new JsonData();
        caps["platform"] = s_Ad != null ? s_Ad.Platform : "none";
        JsonData ad = new JsonData();
        if (s_Ad != null)
        {
            AdCaps c = s_Ad.Caps;
            ad["reward"] = c.reward;
            ad["banner"] = c.banner;
            ad["interstitial"] = c.interstitial;
            ad["rewardSingleton"] = c.rewardSingleton;
            if (!string.IsNullOrEmpty(c.pendingReason)) ad["pendingReason"] = c.pendingReason;
        }
        else
        {
            ad["reward"] = false;
            ad["banner"] = false;
            ad["interstitial"] = false;
            ad["rewardSingleton"] = false;
        }
        caps["ad"] = ad;
        return caps.ToJson();
    }

    private static string ActionOf(string cmd)
    {
        // 兜底映射（正常路径各 case 已显式传 action）
        return cmd.StartsWith("MG_AD_") ? cmd.Substring("MG_AD_".Length) : cmd;
    }

    private static string GetString(JsonData args, string key)
    {
        try
        {
            if (args != null && args.ContainsKey(key) && args[key] != null) return args[key].ToString();
        }
        catch { }
        return "";
    }

    private static float GetFloat(JsonData args, string objKey, string key)
    {
        try
        {
            if (args != null && args.ContainsKey(objKey) && args[objKey].ContainsKey(key))
                return Convert.ToSingle(args[objKey][key].ToString());
        }
        catch { }
        return 0f;
    }
}