/**
 * [INPUT]: 依赖 IPlatformNative 契约(仅 Unity 基础类型)与 GameEntry.Sdk 事件回传通道、GameFramework.Log
 * [OUTPUT]: 对外提供 PlatformStandalone，Windows/PC 单机平台的受控降级实现(无登录/支付/账号/原生数据通道)
 * [POS]: Framework SDK 子系统在 UNITY_STANDALONE 下的平台实现，供 SDKManager 注入。
 *        口径：首期 Windows 官方独立客户端不接任何第三方平台 SDK，所有不支持的能力一律「显式失败 + 回失败回调」，
 *        绝不能静默成功（原实现 Pay/SignOut 直接抛 NotImplementedException，Windows 包上一点就崩），
 *        也不能伪装成有渠道能力（否则业务会按有登录/有支付分支走）。
 *        广告能力不在本类：MiniGameServices 在非 WebGL 平台不装配适配器，MG_AD_* 统一回 UNSUPPORTED。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_STANDALONE
using System;
using System.Collections.Generic;
using GameFramework;
using UnityEngine;

public class PlatformStandalone : IPlatformNative
{
    /// <summary>不支持能力的统一错误码前缀（进回调 JSON，便于上层按码降级）</summary>
    public const string UnsupportedCode = "STANDALONE_UNSUPPORTED";

    /// <summary>
    /// 能力矩阵（GetDataFromNative("STANDALONE_CAPS") 可读）：1 = 可用，0 = 不支持。
    /// 接入 Steam / TapTap PC 等渠道 SDK 时应新增独立平台实现与独立档位，不要在本类里偷偷补能力。
    /// </summary>
    private const string CapsJson =
        "{\"platform\":\"standalone_windows\",\"login\":0,\"pay\":0,\"account\":0," +
        "\"nativeData\":0,\"permission\":1,\"ad\":0}";

    public bool HasSignedIn { get; set; }
    public string UID { get; set; }

    public GamePlatform ID => GamePlatform.Default;

    public PaymentChannel PaymentChannel => PaymentChannel.Default;

    public LoginPlatform LoginPlatform { get; set; }

    public void InitPlatform(string proxyName)
    {
        Log.Info("[PlatformStandalone] 初始化：Windows 官方独立客户端（无第三方平台 SDK）。" +
                 "能力矩阵：登录=不支持 / 支付=不支持 / 账号=不支持 / 原生数据通道=不支持 / 权限=无需授权 / 广告=UNSUPPORTED。" +
                 "不支持的能力一律回失败回调，不静默成功。");
    }

    public void SignIn(string json)
    {
        // 无平台账号体系：回带 errorNo 的失败回调，SDKManager.OnLoginCallBack 走既有失败分支，
        // 而不是让调用方一直等一个永不到来的成功回调。
        Log.Warning("[PlatformStandalone] SignIn 不支持（无平台账号体系），回失败回调 " + UnsupportedCode + "_LOGIN");
        SendToGame("onSignInCallback",
            "{\"errorNo\":\"" + UnsupportedCode + "_LOGIN\",\"isBind\":false}");
    }

    public void SignOut()
    {
        // 原实现直接抛 NotImplementedException：Windows 包上只要触发登出就崩。
        // 改为清本地登录态 + 回「未登录」回调（code=-2 对应 SDKManager 的「没有登陆～」分支）。
        HasSignedIn = false;
        UID = "";
        Log.Warning("[PlatformStandalone] SignOut 无平台会话可清，仅清理本地状态并回 onSignOutCallback(code=-2)");
        SendToGame("onSignOutCallback", "{\"code\":\"-2\"}");
    }

    public void Pay(int channelId, string json)
    {
        // 原实现直接抛 NotImplementedException；改为回失败回调，让支付流程按「支付失败」收口。
        Log.Warning("[PlatformStandalone] Pay 不支持（无支付渠道），回失败回调 " + UnsupportedCode + "_PAY");
        SendToGame("onPurchaseCallback",
            "{\"code\":\"-1\",\"error\":\"" + UnsupportedCode + "_PAY\",\"memo\":\"\",\"data\":null}");
    }

    public void QueryPurchaseOrder()
    {
        Log.Warning("[PlatformStandalone] QueryPurchaseOrder 不支持（无支付渠道），不产生回调");
    }

    public void ConsumeProduct(string orderId, int status)
    {
        Log.Warning("[PlatformStandalone] ConsumeProduct 不支持（无支付渠道），orderId=" + orderId);
    }

    public void SendDataToNative(string funcName, string data)
    {
        // 打点/推送/剪贴板等都会走这里；同一个命令只告警一次，避免刷屏（LogEvent 每帧都可能调）。
        if (s_WarnedFuncs.Add(funcName))
            Log.Warning("[PlatformStandalone] SendDataToNative 未实现（无原生通道），已丢弃: " + funcName);
    }

    public string GetDataFromNative(string funcName, string data)
    {
        switch (funcName)
        {
            // SDKManager.CheckPayEnv 会做 .ToInt()，必须给数字串
            case "PAY_CheckPayEnv": return "0";
            case "PM_getVersionCode": return Application.version;
            case "STANDALONE_CAPS": return CapsJson;
            // 其余键（PM_getDeviceUDID / PF_DisplayName / PM_getBuildTime 等）无原生来源，保持空串
            default: return "";
        }
    }

    public string GetPermissionByType(string data)
    {
        // Windows 桌面没有运行时权限模型：沿用「1 = 已授权」语义，避免业务卡在权限申请流程
        return "1";//1授权  2拒绝   3永久拒绝
    }

    private static readonly HashSet<string> s_WarnedFuncs = new HashSet<string>();

    private static void SendToGame(string funcName, string data)
    {
        try
        {
            if (GameEntry.Sdk == null)
            {
                Debug.LogWarning("[PlatformStandalone] GameEntry.Sdk 未就绪，丢弃回调: " + funcName);
                return;
            }
            GameEntry.Sdk.SendDataToGame(funcName, data);
        }
        catch (Exception e)
        {
            Debug.LogError("[PlatformStandalone] 回传 " + funcName + " 失败: " + e.Message);
        }
    }
}
#endif
