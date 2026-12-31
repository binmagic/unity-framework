/**
 * [INPUT]: 依赖 IPlatformNative 契约(仅 Unity 基础类型)与 GameEntry.Sdk 事件回传通道、GameFramework.Log
 * [OUTPUT]: 对外提供 PlatformWebGLH5，自有服务器纯 H5 网页（WEBGL_H5）的受控降级实现
 * [POS]: Framework SDK 子系统在 UNITY_WEBGL && WEBGL_H5 下的平台实现，供 SDKManager 注入。
 *        口径对齐 PlatformStandalone / PlatformAndroidStub：不接任何第三方小游戏 SDK（wx / tap / gamebox），
 *        所有平台能力显式失败并回失败回调，不静默成功、不伪装渠道能力，也不因缺 JS 桥接抛异常。
 *        与 PlatformWebGL（微信小游戏半成品）通过 WEBGL_H5 及 ExclusivePlatformDefines 互斥，
 *        切换档位时由 ApplySettings 统一剔除小游戏宏，四类小游戏实现一行不改。
 *        广告能力不在本类：MiniGameServices 在无小游戏宏时不装配适配器，MG_AD_* 统一回 UNSUPPORTED。
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_WEBGL && WEBGL_H5
using System;
using System.Collections.Generic;
using GameFramework;
using UnityEngine;

public class PlatformWebGLH5 : IPlatformNative
{
    /// <summary>不支持能力的统一错误码前缀（进回调 JSON，便于上层按码降级）</summary>
    public const string UnsupportedCode = "WEBGL_H5_UNSUPPORTED";

    /// <summary>
    /// 能力矩阵（GetDataFromNative("WEBGL_H5_CAPS") 可读）：1 = 可用，0 = 不支持。
    /// 后续若要在自有 H5 上接账号/支付/广告，应新增独立实现与档位，不要在本类里偷偷补渠道能力。
    /// </summary>
    private const string CapsJson =
        "{\"platform\":\"webgl_h5\",\"login\":0,\"pay\":0,\"account\":0," +
        "\"nativeData\":0,\"permission\":1,\"ad\":0}";

    public bool HasSignedIn { get; set; }
    public string UID { get; set; }

    public GamePlatform ID => GamePlatform.Default;

    public PaymentChannel PaymentChannel => PaymentChannel.Default;

    public LoginPlatform LoginPlatform { get; set; }

    public void InitPlatform(string proxyName)
    {
        Log.Info("[PlatformWebGLH5] 初始化：自有服务器纯 H5 网页（无第三方小游戏 SDK）。" +
                 "能力矩阵：登录=不支持 / 支付=不支持 / 账号=不支持 / 原生数据通道=不支持 / 权限=无需授权 / 广告=UNSUPPORTED。" +
                 "不支持的能力一律回失败回调，不静默成功。");
    }

    public void SignIn(string json)
    {
        Log.Warning("[PlatformWebGLH5] SignIn 不支持（自有 H5 无平台账号体系），回失败回调 " +
                    UnsupportedCode + "_LOGIN");
        SendToGame("onSignInCallback",
            "{\"errorNo\":\"" + UnsupportedCode + "_LOGIN\",\"isBind\":false}");
    }

    public void SignOut()
    {
        HasSignedIn = false;
        UID = "";
        Log.Warning("[PlatformWebGLH5] SignOut 无平台会话可清，仅清理本地状态并回 onSignOutCallback(code=-2)");
        SendToGame("onSignOutCallback", "{\"code\":\"-2\"}");
    }

    public void Pay(int channelId, string json)
    {
        Log.Warning("[PlatformWebGLH5] Pay 不支持（自有 H5 无支付渠道），回失败回调 " +
                    UnsupportedCode + "_PAY");
        SendToGame("onPurchaseCallback",
            "{\"code\":\"-1\",\"error\":\"" + UnsupportedCode + "_PAY\",\"memo\":\"\",\"data\":null}");
    }

    public void QueryPurchaseOrder()
    {
        Log.Warning("[PlatformWebGLH5] QueryPurchaseOrder 不支持（无支付渠道），不产生回调");
    }

    public void ConsumeProduct(string orderId, int status)
    {
        Log.Warning("[PlatformWebGLH5] ConsumeProduct 不支持（无支付渠道），orderId=" + orderId);
    }

    public void SendDataToNative(string funcName, string data)
    {
        // 打点/推送/剪贴板等都会走这里；同一个命令只告警一次，避免刷屏（LogEvent 每帧都可能调）
        if (s_WarnedFuncs.Add(funcName))
            Log.Warning("[PlatformWebGLH5] SendDataToNative 未实现（无原生/小游戏通道），已丢弃: " + funcName);
    }

    public string GetDataFromNative(string funcName, string data)
    {
        switch (funcName)
        {
            // SDKManager.CheckPayEnv 会做 .ToInt()，必须给数字串
            case "PAY_CheckPayEnv": return "0";
            case "PM_getVersionCode": return Application.version;
            case "WEBGL_H5_CAPS": return CapsJson;
            // 其余键（PM_getDeviceUDID / PF_DisplayName / PM_getBuildTime 等）无来源，保持空串
            default: return "";
        }
    }

    public string GetPermissionByType(string data)
    {
        // 纯浏览器没有运行时权限模型：沿用「1 = 已授权」语义，避免业务卡在权限申请流程
        return "1";//1授权  2拒绝   3永久拒绝
    }

    private static readonly HashSet<string> s_WarnedFuncs = new HashSet<string>();

    private static void SendToGame(string funcName, string data)
    {
        try
        {
            if (GameEntry.Sdk == null)
            {
                Debug.LogWarning("[PlatformWebGLH5] GameEntry.Sdk 未就绪，丢弃回调: " + funcName);
                return;
            }
            GameEntry.Sdk.SendDataToGame(funcName, data);
        }
        catch (Exception e)
        {
            Debug.LogError("[PlatformWebGLH5] 回传 " + funcName + " 失败: " + e.Message);
        }
    }
}
#endif
