/**
 * [INPUT]: 依赖 com.taptap.minigame 2.0.22 广告 API（TapBase 继承静态方法，dll 封装，签名经 TapTapAdApiDump 反射核实：
 *          Tap.CreateRewardedVideoAd(TapCreateRewardedVideoAdParam{adUnitId,multiton}) → TapRewardedVideoAd
 *          Load(Action<TapTextResponse>,Action<TapADErrorResponse>) / OnClose(Action<TapRewardedVideoAdOnCloseResponse{isEnded}>) /
 *          Show(Action<TapTextResponse>,Action<TapTextResponse>) / OnLoad / OnError / Destroy；
 *          Banner: TapCreateBannerAdParam{adUnitId,adIntervals,Style{left,top,width,height:int}}；Interstitial: OnClose(Action)）、
 *          IAdService 契约、MiniGameServices.EmitAdEvent、GameFramework.Log
 * [OUTPUT]: 对外提供 TapTapAdService：IAdService 的 TapTap 适配器。激励视频按 unitId 缓存实例（单例模式 multiton=false），
 *          PREPARE=创建+Load，SHOW=Show+OnClose.isEnded 归一 ended；Banner/插屏全量；PC 运行时 caps 关 Banner/插屏
 * [POS]: MiniGameServices 统一服务层的 TapTap 广告适配器（services_design §5），
 *        仅 UNITY_WEBGL && TAPTAP_MINIGAME 编译（与 PlatformTapTap 同守卫）。
 *        发奖纪律 D6：OnClose.isEnded==true 才 ended；中途关闭 Cancel 不发奖
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md；广告位 id 走 MiniGameAdConfig 配置表（S2），禁止硬编码
 */

#if UNITY_WEBGL && TAPTAP_MINIGAME
using System;
using System.Collections.Generic;
using System.Reflection;
using GameFramework;
using TapTapMiniGame;

/// <summary>
/// TapTap 广告适配器。回调经官方 TapSDK.jslib → TapExtManagerHandler（主线程），无需 Tick 轮询。
/// 激励视频生命周期：PREPARE（创建+Load，幂等）→ SHOW（Show，结果经 OnClose.isEnded）→ 展示后 ready 置 false 需重新 PREPARE。
/// </summary>
public class TapTapAdService : IAdService
{
    public string Platform { get { return "taptap"; } }

    private class RewardAdState
    {
        public TapRewardedVideoAd ad;
        public bool ready;
        public bool loading;
        public Action<AdResult> pendingPrepare;
        public Action<AdResult> pendingShow;
    }

    private readonly Dictionary<string, RewardAdState> m_RewardAds = new Dictionary<string, RewardAdState>();
    private readonly Dictionary<string, TapBannerAd> m_Banners = new Dictionary<string, TapBannerAd>();
    private int m_BannerSeq;
    private Action<AdResult> m_PendingInterstitial;
    private TapInterstitialAd m_Interstitial;

    private AdCaps m_Caps;

    public AdCaps Caps
    {
        get
        {
            if (m_Caps == null) m_Caps = ProbeCaps();
            return m_Caps;
        }
    }

    // ================= 激励视频 =================

    public void RewardPrepare(string unitId, Action<AdResult> onDone)
    {
        RewardAdState st;
        if (!m_RewardAds.TryGetValue(unitId, out st))
        {
            st = new RewardAdState();
            try
            {
                // multiton=false：单例模式（与微信一致，不暴露给 Lua）
                st.ad = Tap.CreateRewardedVideoAd(new TapCreateRewardedVideoAdParam { adUnitId = unitId, multiton = false });
            }
            catch (Exception e)
            {
                onDone(AdResult.Error(MiniGameServiceError.Unknown, "taptap", "CreateRewardedVideoAd 异常: " + e.Message));
                return;
            }
            if (st.ad == null)
            {
                onDone(AdResult.Error(MiniGameServiceError.Config, "taptap", "CreateRewardedVideoAd 返回 null（广告位未配置/未审核？）"));
                return;
            }
            m_RewardAds[unitId] = st;
            WireRewardAd(unitId, st);
        }

        if (st.ready)
        {
            var r = AdResult.Ok();
            r.ready = true;
            onDone(r);
            return;
        }
        if (st.loading || st.pendingPrepare != null)
        {
            onDone(AdResult.Error(MiniGameServiceError.Limit, "taptap", "prepare 进行中，勿重复调用"));
            return;
        }

        st.pendingPrepare = onDone;
        st.loading = true;
        try
        {
            st.ad.Load(
                res =>
                {
                    st.loading = false;
                    st.ready = true;
                    var ok = AdResult.Ok();
                    ok.ready = true;
                    ok.unitId = unitId;
                    MiniGameServices.EmitAdEvent("rewardLoad", ok);
                    CompletePrepare(st, ok);
                },
                err =>
                {
                    st.loading = false;
                    st.ready = false;
                    var fail = MapAdError(err != null ? err.errCode : 0, err != null ? err.errMsg : "load failed");
                    fail.unitId = unitId;
                    MiniGameServices.EmitAdEvent("rewardError", fail);
                    CompletePrepare(st, fail);
                });
        }
        catch (Exception e)
        {
            st.loading = false;
            CompletePrepare(st, AdResult.Error(MiniGameServiceError.Unknown, "taptap", "Load 异常: " + e.Message));
        }
    }

    public void RewardShow(string unitId, string sceneTag, Action<AdResult> onDone)
    {
        RewardAdState st;
        if (!m_RewardAds.TryGetValue(unitId, out st) || st.ad == null)
        {
            onDone(AdResult.Error(MiniGameServiceError.NoFill, "taptap", "未 prepare，请先 MG_AD_REWARD_PREPARE"));
            return;
        }
        if (!st.ready)
        {
            onDone(AdResult.Error(MiniGameServiceError.NoFill, "taptap", "未就绪（加载失败或已展示），请重新 prepare"));
            return;
        }
        if (st.pendingShow != null)
        {
            onDone(AdResult.Error(MiniGameServiceError.Limit, "taptap", "展示中，勿重复调用"));
            return;
        }

        st.pendingShow = onDone;
        try
        {
            st.ad.Show(
                res => { /* 展示调用成功；最终结果经 OnClose.isEnded（D6） */ },
                err =>
                {
                    var fail = MapAdError(err != null ? err.errCode : 0, err != null ? err.errMsg : "show failed");
                    CompleteShow(st, fail);
                });
        }
        catch (Exception e)
        {
            CompleteShow(st, AdResult.Error(MiniGameServiceError.Unknown, "taptap", "Show 异常: " + e.Message));
        }
    }

    private void WireRewardAd(string unitId, RewardAdState st)
    {
        st.ad.OnClose(res =>
        {
            // D6：isEnded==true 才发奖；中途关闭 Cancel
            var r = AdResult.Ok();
            r.ended = res != null && res.isEnded;
            if (!r.ended) r.errCode = MiniGameServiceError.Cancel;
            st.ready = false; // 展示后需重新 Load
            CompleteShow(st, r);
        });
        st.ad.OnError(err =>
        {
            // 加载后的异步错误（如播放中出错）：就绪态失效，通知 Lua
            st.ready = false;
            var fail = MapAdError(err != null ? err.errCode : 0, err != null ? err.errMsg : "ad error");
            fail.unitId = unitId;
            MiniGameServices.EmitAdEvent("rewardError", fail);
            if (st.pendingShow != null) CompleteShow(st, fail);
        });
    }

    private static void CompletePrepare(RewardAdState st, AdResult r)
    {
        var cb = st.pendingPrepare;
        st.pendingPrepare = null;
        if (cb != null) cb(r);
    }

    private static void CompleteShow(RewardAdState st, AdResult r)
    {
        var cb = st.pendingShow;
        st.pendingShow = null;
        if (cb != null) cb(r);
    }

    // ================= Banner =================

    public void BannerCreate(string unitId, float left, float top, float width, float height, Action<AdResult> onDone)
    {
        try
        {
            var ad = Tap.CreateBannerAd(new TapCreateBannerAdParam
            {
                adUnitId = unitId,
                adIntervals = 30, // 自动刷新间隔（秒），官方最小 30
                style = new Style
                {
                    left = (int)left,
                    top = (int)top,
                    width = (int)width,
                    height = (int)height,
                },
            });
            if (ad == null)
            {
                onDone(AdResult.Error(MiniGameServiceError.Config, "taptap", "CreateBannerAd 返回 null"));
                return;
            }
            string adId = "tap_banner_" + (++m_BannerSeq);
            m_Banners[adId] = ad;
            ad.OnError(err => Log.Warning("[TapTapAdService] Banner {0} onError: {1} {2}", adId, err != null ? err.errCode : 0, err != null ? err.errMsg : ""));
            var r = AdResult.Ok();
            r.adId = adId;
            onDone(r);
        }
        catch (Exception e)
        {
            onDone(AdResult.Error(MiniGameServiceError.Unknown, "taptap", "CreateBannerAd 异常: " + e.Message));
        }
    }

    public void BannerShow(string adId, Action<AdResult> onDone)
    {
        TapBannerAd ad;
        if (!m_Banners.TryGetValue(adId, out ad))
        {
            onDone(AdResult.Error(MiniGameServiceError.Config, "taptap", "未知 adId: " + adId));
            return;
        }
        try
        {
            ad.Show(
                res => { var r = AdResult.Ok(); r.ok = true; onDone(r); },
                err => onDone(MapAdError(err != null ? err.errCode : 0, err != null ? err.errMsg : "banner show failed")));
        }
        catch (Exception e)
        {
            onDone(AdResult.Error(MiniGameServiceError.Unknown, "taptap", "BannerShow 异常: " + e.Message));
        }
    }

    public void BannerHide(string adId, Action<AdResult> onDone)
    {
        TapBannerAd ad;
        if (!m_Banners.TryGetValue(adId, out ad))
        {
            onDone(AdResult.Error(MiniGameServiceError.Config, "taptap", "未知 adId: " + adId));
            return;
        }
        try
        {
            ad.Hide(); // 同步无回调
            var r = AdResult.Ok();
            r.ok = true;
            onDone(r);
        }
        catch (Exception e)
        {
            onDone(AdResult.Error(MiniGameServiceError.Unknown, "taptap", "BannerHide 异常: " + e.Message));
        }
    }

    public void BannerDestroy(string adId, Action<AdResult> onDone)
    {
        TapBannerAd ad;
        if (!m_Banners.TryGetValue(adId, out ad))
        {
            onDone(AdResult.Error(MiniGameServiceError.Config, "taptap", "未知 adId: " + adId));
            return;
        }
        m_Banners.Remove(adId);
        try { ad.Destroy(); } catch (Exception e) { Log.Warning("[TapTapAdService] BannerDestroy 异常: {0}", e.Message); }
        var r = AdResult.Ok();
        r.ok = true;
        onDone(r);
    }

    // ================= 插屏 =================

    public void InterstitialShow(string unitId, Action<AdResult> onDone)
    {
        if (m_PendingInterstitial != null)
        {
            onDone(AdResult.Error(MiniGameServiceError.Limit, "taptap", "插屏展示中，勿重复调用"));
            return;
        }
        try
        {
            m_Interstitial = Tap.CreateInterstitialAd(new TapCreateInterstitialAdParam { adUnitId = unitId });
            if (m_Interstitial == null)
            {
                onDone(AdResult.Error(MiniGameServiceError.Config, "taptap", "CreateInterstitialAd 返回 null"));
                return;
            }
            m_PendingInterstitial = onDone;
            m_Interstitial.OnClose(() =>
            {
                var r = AdResult.Ok();
                r.closed = true;
                DestroyInterstitial();
                CompleteInterstitial(r);
            });
            m_Interstitial.Load(
                res =>
                {
                    try
                    {
                        m_Interstitial.Show(
                            s => { /* 展示调用成功；关闭经 OnClose */ },
                            err =>
                            {
                                var fail = MapAdError(err != null ? err.errCode : 0, err != null ? err.errMsg : "interstitial show failed");
                                DestroyInterstitial();
                                CompleteInterstitial(fail);
                            });
                    }
                    catch (Exception e)
                    {
                        DestroyInterstitial();
                        CompleteInterstitial(AdResult.Error(MiniGameServiceError.Unknown, "taptap", "InterstitialShow 异常: " + e.Message));
                    }
                },
                err =>
                {
                    var fail = MapAdError(err != null ? err.errCode : 0, err != null ? err.errMsg : "interstitial load failed");
                    DestroyInterstitial();
                    CompleteInterstitial(fail);
                });
        }
        catch (Exception e)
        {
            DestroyInterstitial();
            CompleteInterstitial(AdResult.Error(MiniGameServiceError.Unknown, "taptap", "CreateInterstitialAd 异常: " + e.Message));
        }
    }

    private void DestroyInterstitial()
    {
        if (m_Interstitial != null)
        {
            try { m_Interstitial.Destroy(); } catch { }
            m_Interstitial = null;
        }
    }

    private void CompleteInterstitial(AdResult r)
    {
        var cb = m_PendingInterstitial;
        m_PendingInterstitial = null;
        if (cb != null) cb(r);
    }

    // ================= 生命周期 =================

    public void Tick()
    {
        // 官方 C# 回调走 TapExtManagerHandler（主线程），无需轮询
    }

    public void Shutdown()
    {
        foreach (var kv in m_RewardAds)
        {
            try { if (kv.Value.ad != null) kv.Value.ad.Destroy(); } catch { }
        }
        m_RewardAds.Clear();
        foreach (var kv in m_Banners)
        {
            try { kv.Value.Destroy(); } catch { }
        }
        m_Banners.Clear();
        DestroyInterstitial();
        m_PendingInterstitial = null;
        m_Caps = null;
    }

    // ================= 工具 =================

    /// <summary>平台广告错误 → 统一错误码。errCode 原样进 platformCode 供诊断；无库存语义归 NoFill，其余 Unknown</summary>
    private static AdResult MapAdError(int errCode, string errMsg)
    {
        int code = MiniGameServiceError.Unknown;
        string msg = errMsg ?? "";
        if (msg.IndexOf("no fill", StringComparison.OrdinalIgnoreCase) >= 0
            || msg.IndexOf("无广告", StringComparison.Ordinal) >= 0
            || msg.IndexOf("库存", StringComparison.Ordinal) >= 0)
        {
            code = MiniGameServiceError.NoFill;
        }
        else if (msg.IndexOf("network", StringComparison.OrdinalIgnoreCase) >= 0
            || msg.IndexOf("网络", StringComparison.Ordinal) >= 0)
        {
            code = MiniGameServiceError.Network;
        }
        return AdResult.Error(code, errCode.ToString(), msg);
    }

    /// <summary>能力探测：广告方法在 TapBase（dll），Tap 继承之；静态成员反射需 FlattenHierarchy。PC 关 Banner/插屏</summary>
    private static AdCaps ProbeCaps()
    {
        var caps = new AdCaps();
        Type tap = FindTapType();
        if (tap != null)
        {
            const BindingFlags flags = BindingFlags.Public | BindingFlags.Static | BindingFlags.FlattenHierarchy;
            caps.reward = tap.GetMethod("CreateRewardedVideoAd", flags) != null;
            caps.banner = tap.GetMethod("CreateBannerAd", flags) != null;
            caps.interstitial = tap.GetMethod("CreateInterstitialAd", flags) != null;
        }
        try
        {
            string platform = (Tap.GetSystemInfoSync().platform ?? "").ToLowerInvariant();
            if (platform == "pc" || platform == "windows" || platform == "mac")
            {
                caps.banner = false;
                caps.interstitial = false;
            }
        }
        catch (Exception e)
        {
            Log.Warning("[TapTapAdService] GetSystemInfoSync 失败（caps 按移动端默认）: {0}", e.Message);
        }
        return caps;
    }

    private static Type FindTapType()
    {
        try
        {
            foreach (var asm in AppDomain.CurrentDomain.GetAssemblies())
            {
                Type t = asm.GetType("TapTapMiniGame.Tap");
                if (t != null) return t;
            }
        }
        catch (Exception e)
        {
            Log.Error("[TapTapAdService] FindTapType 异常: {0}", e.Message);
        }
        return null;
    }
}
#endif