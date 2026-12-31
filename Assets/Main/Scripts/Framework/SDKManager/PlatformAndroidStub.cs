/**
 * [INPUT]: 依赖 IPlatformNative 契约(仅 Unity 基础类型)与 GameEntry.Sdk 事件回传通道、GameFramework.Log
 * [OUTPUT]: 对外提供 PlatformAndroidStub：Android 原生 SDK（com.sdkmanager.SdkListener）缺失时的受控降级实现
 * [POS]: Framework SDK 子系统在 UNITY_ANDROID（真机）下的兜底平台实现，由 SDKManager.Initialize 在
 *        PlatformAndroid 构造抛 ClassNotFoundException（APK 未注入原生 SDK）时装配。
 *        口径对齐 PlatformStandalone：不支持的登录/支付/原生数据能力一律「显式失败 + 回失败回调」，
 *        绝不让 SDKManager 卡在「等一个永不到来的回调」；启动门禁接口（IsShowLogoOk 由 SDKManager 按
 *        「Platform 非 PlatformAndroid 即视为降级」处理）必须放行，否则测试包永远黑屏。
 *        正式包由外部构建注入原生 SDK（对齐 LastZ 打包流水线），本类仅在测试包/降级场景被装配。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_ANDROID && !UNITY_EDITOR
using System;
using System.Collections.Generic;
using GameFramework;
using UnityEngine;

public class PlatformAndroidStub : IPlatformNative
{
    /// <summary>不支持能力的统一错误码前缀（进回调 JSON，便于上层按码降级）</summary>
    public const string UnsupportedCode = "ANDROID_STUB_UNSUPPORTED";

    /// <summary>
    /// 能力矩阵（GetDataFromNative("ANDROID_CAPS") 可读）：1 = 可用，0 = 不支持。
    /// 接入真实渠道 SDK 后不应改本类：正式包由外部构建注入 com.sdkmanager.SdkListener，
    /// SDKManager 会装配 PlatformAndroid，本类只服务「无原生 SDK 的测试包」。
    /// </summary>
    private const string CapsJson =
        "{\"platform\":\"android_stub\",\"login\":0,\"pay\":0,\"account\":0," +
        "\"nativeData\":0,\"permission\":1,\"ad\":0}";

    public bool HasSignedIn { get; set; }
    public string UID { get; set; }

    public GamePlatform ID => GamePlatform.Default;

    public PaymentChannel PaymentChannel => PaymentChannel.Default;

    public LoginPlatform LoginPlatform { get; set; }

    public void InitPlatform(string proxyName)
    {
        Log.Warning("[PlatformAndroidStub] Android 原生 SDK（com.sdkmanager.SdkListener）缺失，进入受控降级：" +
                    "游戏流程可用；登录/支付/推送/原生数据通道一律显式失败，不静默成功。" +
                    "测试包请忽略本告警；正式包请在外部构建注入 SDK 后出包");
    }

    public void SignIn(string json)
    {
        // 无平台账号体系：回带 errorNo 的失败回调，SDKManager.OnLoginCallBack 走既有失败分支。
        Log.Warning("[PlatformAndroidStub] SignIn 不可用（原生 SDK 缺失），回失败回调 " + UnsupportedCode + "_LOGIN");
        SendToGame("onSignInCallback",
            "{\"errorNo\":\"" + UnsupportedCode + "_LOGIN\",\"isBind\":false}");
    }

    public void SignOut()
    {
        HasSignedIn = false;
        UID = "";
        Log.Warning("[PlatformAndroidStub] SignOut 无平台会话可清，仅清理本地状态并回 onSignOutCallback(code=-2)");
        SendToGame("onSignOutCallback", "{\"code\":\"-2\"}");
    }

    public void Pay(int channelId, string json)
    {
        Log.Warning("[PlatformAndroidStub] Pay 不可用（原生 SDK 缺失），回失败回调 " + UnsupportedCode + "_PAY");
        SendToGame("onPurchaseCallback",
            "{\"code\":\"-1\",\"error\":\"" + UnsupportedCode + "_PAY\",\"memo\":\"\",\"data\":null}");
    }

    public void QueryPurchaseOrder()
    {
        Log.Warning("[PlatformAndroidStub] QueryPurchaseOrder 不可用（原生 SDK 缺失），不产生回调");
    }

    public void ConsumeProduct(string orderId, int status)
    {
        Log.Warning("[PlatformAndroidStub] ConsumeProduct 不可用（原生 SDK 缺失），orderId=" + orderId);
    }

    public void SendDataToNative(string funcName, string data)
    {
        // 打点/推送/剪贴板等都会走这里；同一个命令只告警一次，避免刷屏。
        if (s_WarnedFuncs.Add(funcName))
            Log.Warning("[PlatformAndroidStub] SendDataToNative 未实现（无原生通道），已丢弃: " + funcName);
    }

    public string GetDataFromNative(string funcName, string data)
    {
        switch (funcName)
        {
            // SDKManager.CheckPayEnv 会做 .ToInt()，必须给数字串
            case "PAY_CheckPayEnv": return "0";
            // 降级包没有原生版本号通道；给 "1" 兜底（PushNoticeManager 等会把它塞进 JSON）
            case "PM_getVersionCode": return "1";
            case "ANDROID_CAPS": return CapsJson;
            // 其余键（PM_getDeviceUDID / PF_DisplayName / PM_getBuildTime 等）无原生来源，保持空串
            default: return "";
        }
    }

    public string GetPermissionByType(string data)
    {
        // 测试包直接视为已授权，避免业务卡在权限申请流程（1=已授权）
        return "1";
    }

    private static readonly HashSet<string> s_WarnedFuncs = new HashSet<string>();

    private static void SendToGame(string funcName, string data)
    {
        try
        {
            if (GameEntry.Sdk == null)
            {
                Debug.LogWarning("[PlatformAndroidStub] GameEntry.Sdk 未就绪，丢弃回调: " + funcName);
                return;
            }
            GameEntry.Sdk.SendDataToGame(funcName, data);
        }
        catch (Exception e)
        {
            Debug.LogError("[PlatformAndroidStub] 回传 " + funcName + " 失败: " + e.Message);
        }
    }
}
#endif
