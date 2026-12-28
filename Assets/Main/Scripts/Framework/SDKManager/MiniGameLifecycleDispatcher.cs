/**
 * [INPUT]: 依赖 SDKManager.HandleEvent 分发的平台生命周期原始 JSON、ApplicationLaunch 的前后台链路、
 *          GameEntry.Event/EventId、LitJson（JsonMapper/JsonData）
 * [OUTPUT]: 对外提供 MiniGameLifecycleDispatcher 静态分发器：把小游戏平台生命周期（4399 gamebox.onShow/onHide）
 *          归一化为 pause 布尔并转发到现有前后台链路（去重由 ApplicationLaunch 幂等负责），
 *          并 Fire(EventId.SDK_MiniGameLifecycle) 给 Lua；另提供 HandleSdkMissing 处理 SDK 未注入的致命事件
 * [POS]: Framework SDK 子系统的平台生命周期消费方——补齐「平台层已 SendDataToGame、SDKManager 无 case、
 *        事件被 m_Events.Clear() 静默丢弃」的缺口；平台无关，四端小游戏共用
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md；payload 契约 {platform,event,pause} 与 Lua MiniGameManager 一致
 */
using System;
using GameFramework;
using LitJson;

/// <summary>
/// 小游戏平台生命周期分发器（静态）。
/// 链路：gamebox.onShow/onHide → MiniGame4399JsLib 入队 → PlatformMiniGame4399.Tick 轮询 →
///       SendDataToGame("onMiniGame4399Lifecycle") → SDKManager.HandleEvent → 本类 →
///       ① ApplicationLaunch.OnApplicationPause（复用现有前后台链路：GlobalData.isInBackGround +
///          Lua GameMain.OnApplicationPause + APP_PAUSE/APP_RESUME 埋点）
///       ② Fire(EventId.SDK_MiniGameLifecycle, json) → Lua MiniGameManager 广播
/// 说明：去重只在 ApplicationLaunch 一处（单一状态源）。WebGL 下 Unity 自身的
///       OnApplicationPause（visibilitychange）与平台 onHide/onShow 可能对同一次切换各回调一次，
///       由 ApplicationLaunch 的 m_LastPauseState 幂等兜住；本类不做第二份状态。
/// </summary>
public static class MiniGameLifecycleDispatcher
{
    /// <summary>
    /// 处理平台层回传的原始生命周期 JSON，形如 {"seq":0,"event":"show"|"hide"}。
    /// 解析失败 / 未知事件只告警，不转发、不抛异常（平台事件不可信，不能因脏数据打断帧循环）。
    /// </summary>
    public static void Handle(string platform, string data)
    {
        string evt = ParseEvent(data);
        if (string.IsNullOrEmpty(evt))
        {
            Log.Warning("[MiniGameLifecycle] {0} 生命周期事件解析失败: {1}", platform, data);
            return;
        }

        bool pause;
        if (evt == "hide") pause = true;
        else if (evt == "show") pause = false;
        else
        {
            Log.Warning("[MiniGameLifecycle] {0} 未知生命周期事件: {1}", platform, evt);
            return;
        }

        if (ApplicationLaunch.Instance != null)
        {
            // 重复状态由 ApplicationLaunch 幂等丢弃，这里无条件转发
            ApplicationLaunch.Instance.OnApplicationPause(pause);
        }
        else
        {
            // ApplicationLaunch 未就绪（平台层初始化早于场景加载）：仅记录，不阻断
            Log.Warning("[MiniGameLifecycle] {0} {1} 到达时 ApplicationLaunch 未就绪，pause 链未转发", platform, evt);
        }

        // 事件恒发：Lua 侧按 platform/event 自行判定，不依赖 pause 链是否已转发
        GameEntry.Event.Fire(EventId.SDK_MiniGameLifecycle, BuildPayload(platform, evt, pause));
    }

    /// <summary>
    /// SDK 未注入（window.__DH_SDK__ 不存在）的致命事件。不驱动 pause 链，只发事件。
    /// 业务侧应据此阻断登录/支付/上报，不允许静默降级为游客。
    /// </summary>
    public static void HandleSdkMissing(string platform, string data)
    {
        Log.Error("[MiniGameLifecycle] {0} SDK 缺失，登录/支付/上报均不可用：{1}", platform, data);
        GameEntry.Event.Fire(EventId.SDK_MiniGameLifecycle, BuildPayload(platform, "sdkMissing", false));
    }

    private static string ParseEvent(string data)
    {
        if (string.IsNullOrEmpty(data)) return "";
        try
        {
            JsonData json = JsonMapper.ToObject(data);
            if (json == null || !json.ContainsKey("event") || json["event"] == null) return "";
            return json["event"].ToString();
        }
        catch (Exception e)
        {
            Log.Warning("[MiniGameLifecycle] 解析异常: {0}", e.Message);
            return "";
        }
    }

    private static string BuildPayload(string platform, string evt, bool pause)
    {
        JsonData payload = new JsonData();
        payload["platform"] = platform;
        payload["event"] = evt;
        payload["pause"] = pause;
        return payload.ToJson();
    }
}
