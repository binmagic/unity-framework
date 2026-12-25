/**
 * [INPUT]: 依赖 IAdService 契约、MiniGameServices.EmitAdEvent（主动事件）、UnityEngine.Time（延迟队列帧驱动）、Log
 * [OUTPUT]: 对外提供 MockAdProvider：Editor / 开发环境的全能力广告模拟（可配 ended/错误码/延迟），
 *          静态旋钮 MockEnded/MockPrepareErr/MockShowErr/MockDelaySec 供测试与 UI 联调
 * [POS]: MiniGameServices 统一服务层的 Mock 适配器（services_design §5）。仅 UNITY_EDITOR 装配
 *        （MOCK_BACKEND 宏当前未定义，Editor 即开发环境，恒 Mock；生产 WebGL 未装配平台时回 UNSUPPORTED，不 mock）
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md；行为契约与 services_design §3/§4 一致
 */

using System;
using System.Collections.Generic;
using GameFramework;
using UnityEngine;

/// <summary>
/// 广告 Mock：全能力 true，延迟队列由 Tick 帧驱动（WebGL 无线程，不用 Timer/Thread）。
/// 测试用法：MockAdProvider.MockEnded = false 模拟中途关闭；MockPrepareErr = 5 模拟无库存。
/// </summary>
public class MockAdProvider : IAdService
{
    // ===== 测试旋钮 =====
    public static bool MockEnded = true;        // rewardShow 是否看完（false → Cancel，不发奖）
    public static int MockPrepareErr = 0;       // rewardPrepare 错误码（0=成功；5=NO_FILL 等）
    public static int MockShowErr = 0;          // rewardShow 错误码（0=成功）
    public static float MockDelaySec = 0.3f;    // 模拟异步延迟

    public string Platform { get { return "mock"; } }

    public AdCaps Caps
    {
        get
        {
            return new AdCaps { reward = true, banner = true, interstitial = true, rewardSingleton = false };
        }
    }

    private class PendingItem
    {
        public float deadline;
        public Action action;
    }

    private readonly List<PendingItem> m_Pending = new List<PendingItem>();
    private readonly Dictionary<string, bool> m_Banners = new Dictionary<string, bool>(); // adId → visible
    private int m_BannerSeq;

    public void RewardPrepare(string unitId, Action<AdResult> onDone)
    {
        Enqueue(() =>
        {
            if (MockPrepareErr != MiniGameServiceError.Ok)
            {
                var err = AdResult.Error(MockPrepareErr, "mock", "MockPrepareErr=" + MockPrepareErr);
                err.unitId = unitId;
                MiniGameServices.EmitAdEvent("rewardError", err);
                onDone(err);
                return;
            }
            var r = AdResult.Ok();
            r.ready = true;
            r.unitId = unitId;
            MiniGameServices.EmitAdEvent("rewardLoad", r); // 主动事件：预备状态变化
            onDone(r);
        });
    }

    public void RewardShow(string unitId, string sceneTag, Action<AdResult> onDone)
    {
        Enqueue(() =>
        {
            if (MockShowErr != MiniGameServiceError.Ok)
            {
                onDone(AdResult.Error(MockShowErr, "mock", "MockShowErr=" + MockShowErr));
                return;
            }
            var r = AdResult.Ok();
            r.ended = MockEnded;
            if (!MockEnded) r.errCode = MiniGameServiceError.Cancel; // 中途关闭不发奖（D6）
            onDone(r);
        });
    }

    public void BannerCreate(string unitId, float left, float top, float width, float height, Action<AdResult> onDone)
    {
        string adId = "mock_banner_" + (++m_BannerSeq);
        m_Banners[adId] = false;
        var r = AdResult.Ok();
        r.adId = adId;
        Log.Info("[MockAdProvider] BannerCreate {0} style=({1},{2},{3},{4})", adId, left, top, width, height);
        onDone(r);
    }

    public void BannerShow(string adId, Action<AdResult> onDone)
    {
        BannerOp(adId, true, onDone);
    }

    public void BannerHide(string adId, Action<AdResult> onDone)
    {
        BannerOp(adId, false, onDone);
    }

    public void BannerDestroy(string adId, Action<AdResult> onDone)
    {
        if (!m_Banners.ContainsKey(adId))
        {
            onDone(AdResult.Error(MiniGameServiceError.Config, "mock", "未知 adId: " + adId));
            return;
        }
        m_Banners.Remove(adId);
        var r = AdResult.Ok();
        r.ok = true;
        onDone(r);
    }

    public void InterstitialShow(string unitId, Action<AdResult> onDone)
    {
        Enqueue(() =>
        {
            var r = AdResult.Ok();
            r.closed = true;
            onDone(r);
        });
    }

    public void Tick()
    {
        if (m_Pending.Count == 0) return;
        float now = Time.realtimeSinceStartup;
        // 倒序遍历，允许回调里再 Enqueue
        for (int i = m_Pending.Count - 1; i >= 0; i--)
        {
            if (now >= m_Pending[i].deadline)
            {
                var item = m_Pending[i];
                m_Pending.RemoveAt(i);
                try { item.action(); }
                catch (Exception e) { Log.Error("[MockAdProvider] Tick 回调异常: {0}", e); }
            }
        }
    }

    public void Shutdown()
    {
        m_Pending.Clear();
        m_Banners.Clear();
    }

    private void BannerOp(string adId, bool visible, Action<AdResult> onDone)
    {
        if (!m_Banners.ContainsKey(adId))
        {
            onDone(AdResult.Error(MiniGameServiceError.Config, "mock", "未知 adId: " + adId));
            return;
        }
        m_Banners[adId] = visible;
        var r = AdResult.Ok();
        r.ok = true;
        onDone(r);
    }

    private void Enqueue(Action action)
    {
        if (MockDelaySec <= 0f)
        {
            try { action(); }
            catch (Exception e) { Log.Error("[MockAdProvider] 回调异常: {0}", e); }
            return;
        }
        m_Pending.Add(new PendingItem { deadline = Time.realtimeSinceStartup + MockDelaySec, action = action });
    }
}