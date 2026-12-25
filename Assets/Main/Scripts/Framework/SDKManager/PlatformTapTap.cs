/**
 * [INPUT]: 依赖 TapTapMiniGame.Tap(com.taptap.minigame 2.0.22 官方 C# 封装，插件自带 TapSDK.jslib + TapExtManagerHandler 回调宿主)，回调经 GameEntry.Sdk.SendDataToGame 回传
 * [OUTPUT]: 对外提供 PlatformTapTap(IPlatformNative 的 TapTap 实现)：Tap.Login 登录凭证探测、退出清理、设备/版本查询、隐私授权兜底
 * [POS]: Framework SDK 子系统在 UNITY_WEBGL && TAPTAP_MINIGAME 下的平台实现，经官方 Tap.* 桥接 TapTap 小游戏运行时(tap.*)，供 SDKManager 注入
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_WEBGL && TAPTAP_MINIGAME
using System;
using GameFramework;
using LitJson;
using TapTapMiniGame;
using UnityEngine;

/// <summary>
/// TapTap 小游戏 WebGL 平台实现
/// TapTap 有官方 Unity 插件(com.taptap.minigame)：Tap.Login 等 C# API 直接可用，回调由插件 jslib → TapExtManagerHandler 回传，
/// 本类不自建 jslib、不需要每帧 Tick（区别于 4399 的队列轮询）。
/// D1 口径：Tap.Login 只返回一次性 code（5 分钟有效）没有 openid —— uid 取 code，code 另存私有字段 _lastCode 供后续服务端
/// jscode2session 使用；回调 JSON 的 uid 即 code，SDKManager.HandleEvent 打日志前会对 uid/code 打码。
/// </summary>
public class PlatformTapTap : IPlatformNative
{
    public bool HasSignedIn { get; set; }
    public string UID { get; set; }
    public GamePlatform ID => GamePlatform.TapTap;
    public PaymentChannel PaymentChannel => PaymentChannel.Default;
    public LoginPlatform LoginPlatform { get; set; }

    /// <summary>Tap.* 是否可用（InitPlatform 探测；false 时登录会尝试一次并走异常失败分支）</summary>
    public bool SdkAvailable { get; private set; }

    // 敏感凭据：一次性登录 code（5 分钟有效），只供后续服务端换 openid/session_key，禁止打印日志
    private string _lastCode = "";

    public void InitPlatform(string proxyName)
    {
        SdkAvailable = ProbeTap();
        if (SdkAvailable)
            Log.Info("[PlatformTapTap] SDK 就绪");
        else
            Log.Error("[PlatformTapTap] Tap.* 不可用：需在 taptap 集合产物的 tap 运行时下运行");

        // 与 4399 一致：{"1":false} 触发 SDKManager.HandleEvent(onSDKInit) → HelpManager.init()
        GameEntry.Sdk.SendDataToGame("onSDKInit", "{\"1\":false}");
    }

    public void SignIn(string json)
    {
        bool isBind = false;
        try
        {
            JsonData req = JsonMapper.ToObject(json);
            if (req != null && req.ContainsKey("isBind")) isBind = (bool)req["isBind"];
        }
        catch (Exception) { }

        try
        {
            LoginOption option = new LoginOption();
            option.success = (res) => OnLoginDone(res, isBind);
            option.fail = (err) => SendLoginError(NormalizeError(err), isBind);
            option.complete = (res) => { };
            Tap.Login(option);
        }
        catch (Exception e)
        {
            Log.Error("[PlatformTapTap] Tap.Login 调用失败：{0}", e.Message);
            SendLoginError("TAPTAP_LOGIN_EXCEPTION", isBind);
        }
    }

    private void OnLoginDone(LoginSuccessCallbackResult res, bool isBind)
    {
        string code = res == null ? "" : res.code;
        if (string.IsNullOrEmpty(code))
        {
            SendLoginError("TAPTAP_LOGIN_EMPTY_CODE", isBind);
            return;
        }

        _lastCode = code;
        UID = code;              // D1-a：uid = code（服务端 jscode2session 换 openid 前的临时身份）
        HasSignedIn = true;

        // D1-a 口径：uid=code + 非敏感字段，字段风格对齐 4399；HandleEvent 日志会对 uid 打码
        JsonData result = new JsonData();
        result["uid"] = UID;
        result["isBind"] = isBind;
        result["platform"] = "taptap";
        result["loginType"] = "code";

        GameEntry.Sdk.SendDataToGame("onSignInCallback", result.ToJson());
    }

    private void SendLoginError(string errorNo, bool isBind)
    {
        JsonData result = new JsonData();
        result["errorNo"] = string.IsNullOrEmpty(errorNo) ? "TAPTAP_LOGIN_FAILED" : errorNo;
        result["isBind"] = isBind;
        GameEntry.Sdk.SendDataToGame("onSignInCallback", result.ToJson());
    }

    public void SignOut()
    {
        // TapTap 无 logout API：只能清本地会话
        HasSignedIn = false;
        UID = "";
        _lastCode = "";

        JsonData result = new JsonData();
        result["code"] = "1";
        GameEntry.Sdk.SendDataToGame("onSignOutCallback", result.ToJson());
    }

    public void Pay(int channelId, string json)
    {
        // 本期不接支付：Tap.RequestPaymentGameItem 等 T5/支付专项再接
        Log.Info("[PlatformTapTap] Pay 未接入，已忽略");
    }

    public void QueryPurchaseOrder()
    {
        // TapTap 无订单查询接口，补单走服务端
    }

    public void ConsumeProduct(string orderId, int status)
    {
        // 支付为消耗型，服务端确认
    }

    // ===== IPlatformNative 其余能力（D2：TAPTAP_* 专属能力等 T2 完成后统一约定，本期不扩） =====

    public void SendDataToNative(string funcName, string data)
    {
        Log.Info("[PlatformTapTap] SendDataToNative({0}) 未映射，已忽略", funcName);
    }

    public string GetDataFromNative(string funcName, string data)
    {
        switch (funcName)
        {
            case "PM_getVersionCode": return Application.version;
            case "PF_DisplayName": return "";   // Tap.Login 不返回昵称，待服务端换 openid 后回填
            case "PM_getDatFromFile": return ""; // TapTap 无同步设备号接口（D2 待定）
            case "PAY_CheckPayEnv": return "0";  // TapTap 不提供环境检查
            case "FireBase_GetFireBaseId": return "";
            default: return "";
        }
    }

    public string GetPermissionByType(string data)
    {
        // Tap.GetPrivacySetting 是异步回调，同步接口拿不到；先兜底返回已授权，D2 再统一隐私接口
        return "1";
    }

    // ===== 底层次要辅助 =====

    private static string NormalizeError(RequestFailCallbackErr err)
    {
        string msg = "";
        try { msg = err == null ? "" : (err.errMsg ?? ""); }
        catch (Exception) { }
        if (msg.IndexOf("cancel", StringComparison.OrdinalIgnoreCase) >= 0) return "TAPTAP_LOGIN_CANCEL";
        return "TAPTAP_LOGIN_FAILED";
    }

    private bool ProbeTap()
    {
        try
        {
            return Tap.GetSystemInfoSync() != null;
        }
        catch (Exception e)
        {
            Log.Warning("[PlatformTapTap] Tap.GetSystemInfoSync 失败：{0}", e.Message);
            return false;
        }
    }
}
#endif
