/**
 * [INPUT]: 依赖 __Internal JsLib(MiniGame4399JsLib: dh_available/dh_get_version/dh_get_system_info/dh_call/dh_poll/dh_register_lifecycle)，回调经 GameEntry.Sdk.SendDataToGame 回传
 * [OUTPUT]: 对外提供 PlatformMiniGame4399(IPlatformNative 的 4399 实现)：登录探测、角色上报、设备/版本信息、支付透传，及每帧轮询入口 Tick()
 * [POS]: Framework SDK 子系统在 UNITY_WEBGL && MINIGAME_4399 下的平台实现，经 window.__DH_SDK__(DHMiniSDK 2.0.x 单例)桥接 4399 小游戏运行时，供 SDKManager 注入
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
#if UNITY_WEBGL && MINIGAME_4399
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using GameFramework;
using LitJson;
using UnityEngine;

/// <summary>
/// 4399 小游戏 WebGL 平台实现
/// 4399 无 Unity 插件：DHMiniSDK 在 game.js 顶部注入并挂到 window.__DH_SDK__，
/// 这里只负责探测句柄 + 走 MiniGame4399JsLib 调用 sdkInstance 方法，响应由 Tick() 轮询取回。
/// 敏感字段（token / sign / userExtraInfo.code）只保存在本对象里，禁止打印日志，也不进 SendDataToGame。
/// </summary>
public class PlatformMiniGame4399 : IPlatformNative
{
    /// <summary>与 BuildProfile / dh-mini-sdk-for-4399-x.x.x.js 对齐的基线版本</summary>
    public const string ExpectedSdkVersion = "2.0.1";

    // ===== 4399 角色上报 type =====
    public const string RoleReportLoginGame = "LOGIN_GAME";
    public const string RoleReportCreateRole = "CREATE_ROLE";
    public const string RoleReportLevelUp = "LEVEL_UP";
    public const string RoleReportPaySuccess = "PAY_SUCCESS";

    [DllImport("__Internal")]
    private static extern int dh_available();

    [DllImport("__Internal")]
    private static extern string dh_get_version();

    [DllImport("__Internal")]
    private static extern string dh_get_system_info(string key);

    [DllImport("__Internal")]
    private static extern void dh_call(int seq, string method, string payloadJson);

    [DllImport("__Internal")]
    private static extern string dh_poll();

    [DllImport("__Internal")]
    private static extern int dh_register_lifecycle();

    public bool HasSignedIn { get; set; }
    public string UID { get; set; }
    public GamePlatform ID => GamePlatform.MiniGame4399;
    public PaymentChannel PaymentChannel => PaymentChannel.Default;
    public LoginPlatform LoginPlatform { get; set; }

    /// <summary>__DH_SDK__ 是否可用（false 时登录必须失败，不允许静默游客）</summary>
    public bool SdkAvailable { get; private set; }

    /// <summary>4399 账号 id（业务身份用 openId，见 OpenId）</summary>
    public string AccountId { get; private set; }
    public string OpenId { get; private set; }
    public string Region { get; private set; }
    public string DisplayName { get; private set; }
    public long ExpireTimestamp { get; private set; }

    // 敏感凭据：只供后续服务端验签使用，禁止进日志、禁止进回调 JSON
    private string _token = "";
    private string _sign = "";
    private string _payCode = "";

    private bool _initialized;
    private bool _lifecycleBound;
    private string _sdkVersion = "";
    private string _libVersion = "";

    private readonly Dictionary<int, Action<bool, JsonData, string>> _pending = new Dictionary<int, Action<bool, JsonData, string>>();
    private int _seq;

    public void InitPlatform(string proxyName)
    {
        _initialized = true;
        SdkAvailable = SafeAvailable();

        if (!SdkAvailable)
        {
            Log.Error("[PlatformMiniGame4399] window.__DH_SDK__ 不存在：game.js 顶部未注入 DHMiniSDK，或注入顺序有误（必须最先执行 new DHMiniSDK）");
            GameEntry.Sdk.SendDataToGame("onMiniGame4399SdkMissing", "{\"error\":\"MINIGAME4399_SDK_MISSING\"}");
            return;
        }

        string ver = SafeGetVersion();
        string[] parts = ver.Split('|');
        _sdkVersion = parts.Length > 0 ? parts[0] : "";
        _libVersion = parts.Length > 1 ? parts[1] : "";

        Log.Info("[PlatformMiniGame4399] SDK 就绪 sdk={0} lib={1}", _sdkVersion, _libVersion);
        if (!string.IsNullOrEmpty(_sdkVersion) && _sdkVersion != ExpectedSdkVersion)
            Log.Warning("[PlatformMiniGame4399] DHMiniSDK 版本不一致：产物为 {0}，预期 {1}，回调契约可能不匹配", _sdkVersion, ExpectedSdkVersion);

        TryBindLifecycle();

        GameEntry.Sdk.SendDataToGame("onSDKInit", "{\"1\":false}");
    }

    /// <summary>
    /// 绑定 gamebox.onShow/onHide。InitPlatform 可能早于 gamebox 就绪，jslib 侧按 onShow/onHide
    /// 分别记位、未绑上不置位，因此可以在 Tick 里安全重试（已绑的不会重复绑）。
    /// 返回当前已绑定总数（0~2），2 = 全部绑完，停止重试。
    /// </summary>
    private void TryBindLifecycle()
    {
        if (_lifecycleBound) return;
        try
        {
            int bound = dh_register_lifecycle();
            if (bound >= 2)
            {
                _lifecycleBound = true;
                Log.Info("[PlatformMiniGame4399] 生命周期已绑定（onShow + onHide）");
            }
            else if (bound > 0)
            {
                Log.Warning("[PlatformMiniGame4399] 生命周期部分绑定（{0}/2），继续重试", bound);
            }
        }
        catch (Exception e)
        {
            Log.Warning("[PlatformMiniGame4399] 生命周期绑定失败：{0}", e.Message);
        }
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

        if (!SdkAvailable && !SafeAvailable())
        {
            SdkAvailable = false;
            SendLoginError("MINIGAME4399_SDK_MISSING", isBind);
            return;
        }
        SdkAvailable = true;

        Call("login", new JsonData(), (ok, data, err) => OnLoginDone(ok, data, err, isBind));
    }

    private void OnLoginDone(bool ok, JsonData data, string err, bool isBind)
    {
        if (!ok || data == null)
        {
            SendLoginError(NormalizeError(err, data), isBind);
            return;
        }

        // 官方 login 的 success 回调返回 {code, data, message}：code 为 0 表示成功，data 为用户信息。
        // 注意 jslib 的 success/fail 是按回调名分流的，但官方 success 仍可能带非 0 code
        // （文档：「接口响应状态码，此处为 0，表示登录成功」），所以这里必须显式判 code，不能只信 ok。
        JsonData info = data;
        if (data.ContainsKey("code"))
        {
            // code 是 number，LitJson ToString 后为 "0"；用字符串比较可同时兼容 number 0 与 string "0"
            string code = Str(data, "code");
            if (code.Length > 0 && code != "0")
            {
                SendLoginError(NormalizeError(code, data), isBind);
                return;
            }
        }
        if (data.ContainsKey("data") && data["data"] != null && data["data"].IsObject)
        {
            info = data["data"];
        }
        else if (!data.ContainsKey("accountId"))
        {
            // 既没有 data 包装、顶层也不是用户信息：结构不符合官方契约，拒绝而不是当成功处理
            SendLoginError("MINIGAME4399_LOGIN_BAD_SHAPE", isBind);
            return;
        }

        string accountId = Str(info, "accountId");
        string accountName = Str(info, "accountName");
        string region = Str(info, "region");
        string openId = "";
        string payCode = "";
        if (info.ContainsKey("userExtraInfo") && info["userExtraInfo"] != null && info["userExtraInfo"].IsObject)
        {
            openId = Str(info["userExtraInfo"], "openId");
            payCode = Str(info["userExtraInfo"], "code");
        }

        string token = Str(info, "token");
        string sign = Str(info, "sign");
        long expire = 0;
        try { if (info.ContainsKey("expireTimestamp")) long.TryParse(Str(info, "expireTimestamp"), out expire); }
        catch (Exception) { }

        if (string.IsNullOrEmpty(openId) && string.IsNullOrEmpty(accountId))
        {
            SendLoginError("MINIGAME4399_LOGIN_EMPTY_IDENTITY", isBind);
            return;
        }

        // 业务身份用 openId，accountId 另存
        AccountId = accountId;
        OpenId = openId;
        Region = region;
        DisplayName = accountName;
        ExpireTimestamp = expire;
        _token = token;
        _sign = sign;
        _payCode = payCode;
        UID = string.IsNullOrEmpty(openId) ? accountId : openId;
        HasSignedIn = true;

        // 回调里只放非敏感字段：SDKManager.HandleEvent 会整体打日志，token/sign/code 不能进这里
        JsonData result = new JsonData();
        result["uid"] = UID;
        result["isBind"] = isBind;
        result["displayName"] = accountName;
        result["platform"] = "4399";
        result["accountId"] = accountId;
        result["region"] = region;
        result["expireTimestamp"] = expire;

        GameEntry.Sdk.SendDataToGame("onSignInCallback", result.ToJson());
    }

    private void SendLoginError(string errorNo, bool isBind)
    {
        JsonData result = new JsonData();
        result["errorNo"] = string.IsNullOrEmpty(errorNo) ? "MINIGAME4399_LOGIN_FAILED" : errorNo;
        result["isBind"] = isBind;
        GameEntry.Sdk.SendDataToGame("onSignInCallback", result.ToJson());
    }

    public void SignOut()
    {
        // 4399 无 logout API：只能清本地会话
        HasSignedIn = false;
        UID = "";
        AccountId = "";
        OpenId = "";
        Region = "";
        DisplayName = "";
        ExpireTimestamp = 0;
        _token = "";
        _sign = "";
        _payCode = "";

        JsonData result = new JsonData();
        result["code"] = "1";
        GameEntry.Sdk.SendDataToGame("onSignOutCallback", result.ToJson());
    }

    public void Pay(int channelId, string json)
    {
        // 发货以服务端回调验签为准，这里只透传客户端支付结果
        JsonData payload = new JsonData();
        try { if (!string.IsNullOrEmpty(json)) payload = JsonMapper.ToObject(json); }
        catch (Exception e) { Log.Warning("[PlatformMiniGame4399] Pay 参数不是合法 JSON：{0}", e.Message); }

        // 官方 PayOptions 必填项：itemId / itemName / itemPrice / rate（dh-mini-sdk-for-4399-2.0.1.d.ts）。
        // 缺项时 SDK 侧行为未定义，这里前置拦下并回失败回调，避免静默无响应。
        string missing = "";
        foreach (string key in new[] { "itemId", "itemName", "itemPrice", "rate" })
        {
            if (!payload.ContainsKey(key) || payload[key] == null || Str(payload, key).Length == 0)
                missing += (missing.Length == 0 ? "" : ",") + key;
        }
        if (missing.Length > 0)
        {
            Log.Error("[PlatformMiniGame4399] Pay 缺少官方必填字段：{0}（itemPrice 单位为分，rate 为游戏币兑换汇率）", missing);
            JsonData fail = new JsonData();
            fail["code"] = "-1";
            fail["error"] = "MINIGAME4399_PAY_MISSING_FIELDS:" + missing;
            fail["memo"] = payload.ContainsKey("memo") ? Str(payload, "memo") : "";
            fail["data"] = null;
            GameEntry.Sdk.SendDataToGame("onPurchaseCallback", fail.ToJson());
            return;
        }

        Call("pay", payload, (ok, data, err) =>
        {
            JsonData result = new JsonData();
            result["code"] = ok ? "1" : "-1";
            result["error"] = ok ? "" : (err ?? "");
            result["memo"] = payload.ContainsKey("memo") ? Str(payload, "memo") : "";
            result["data"] = data;
            GameEntry.Sdk.SendDataToGame("onPurchaseCallback", result.ToJson());
        });
    }

    public void QueryPurchaseOrder()
    {
        // 4399 无订单查询接口，补单走服务端回调
    }

    public void ConsumeProduct(string orderId, int status)
    {
        // 4399 支付为消耗型，服务端确认
    }

    // ===== 4399 角色上报（4399 必接）=====

    /// <summary>
    /// 上报角色信息。type 用 RoleReport* 常量；extra 放 PAY_SUCCESS 的 itemId/itemName/orderId/orderPrice 等。
    /// 官方 UploadRoleInfoOptions 必填：type / areaId / areaName / roleId / roleName / roleLevel；
    /// type 为 PAY_SUCCESS 时额外必填 itemId / itemName / orderId / orderPrice（单位为分）。
    /// </summary>
    public void UploadRoleInfo(string type, string roleId, string roleName, int roleLevel, JsonData extra = null)
    {
        JsonData payload = new JsonData();
        payload["type"] = type;
        payload["areaId"] = "1";
        // 官方示例 areaName 为 "1区"（大区名称），不是大区ID；两者填成同一个值会让后台报表难以区分
        payload["areaName"] = "1区";
        // roleId / roleName 官方允许在无角色概念时回退 accountId；当前无角色体系，回退顺序保持 UID → accountId
        payload["roleId"] = string.IsNullOrEmpty(roleId)
            ? (string.IsNullOrEmpty(UID) ? AccountId : UID) : roleId;
        payload["roleName"] = string.IsNullOrEmpty(roleName)
            ? (string.IsNullOrEmpty(DisplayName) ? AccountId : DisplayName) : roleName;
        payload["roleLevel"] = roleLevel;
        // 注意：官方 d.ts 的 UploadRoleInfoOptions **没有** accountId 字段，多传可能被服务端忽略或拒收；
        // 保留是为了兼容旧后台口径，需真机核对后决定是否移除。
        if (!string.IsNullOrEmpty(AccountId)) payload["accountId"] = AccountId;

        if (extra != null)
        {
            foreach (string k in extra.Keys)
                payload[k] = extra[k];
        }

        // PAY_SUCCESS 的四个字段是官方必填，缺项时前置拦下（上报失败不该影响游戏主流程）
        if (type == RoleReportPaySuccess)
        {
            string missing = "";
            foreach (string key in new[] { "itemId", "itemName", "orderId", "orderPrice" })
            {
                if (!payload.ContainsKey(key) || payload[key] == null || Str(payload, key).Length == 0)
                    missing += (missing.Length == 0 ? "" : ",") + key;
            }
            if (missing.Length > 0)
            {
                Log.Error("[PlatformMiniGame4399] uploadRoleInfo(PAY_SUCCESS) 缺少官方必填字段：{0}（orderPrice 单位为分）", missing);
                return;
            }
        }

        Call("uploadRoleInfo", payload, (ok, data, err) =>
        {
            if (!ok) Log.Warning("[PlatformMiniGame4399] uploadRoleInfo({0}) 失败：{1}", type, err ?? "");
        });
    }

    /// <summary>
    /// 数据统计上报。官方签名为位置参数 <c>trackEvent(eventId, eventParams)</c>。
    /// eventId 取值：<c>"custom"</c>（自定义事件，eventParams 必含 eventName + extendParamJson）
    /// 或 <c>"六位数字::XXX"</c>（流程日志，eventParams 必含 logLevel("d"/"e") + logContent）。
    /// 2.0.1 起官方已移除 callback，故本方法拿不到上报结果。
    /// </summary>
    public void TrackEvent(string eventId, JsonData eventParams = null)
    {
        // jslib 的 dh_call("trackEvent") 按 { eventId, eventParams } 解包后按位置参数调用 SDK；
        // 不能把 eventId 混进 eventParams，否则 SDK 会把整个对象当成 eventId。
        JsonData payload = new JsonData();
        payload["eventId"] = eventId;
        payload["eventParams"] = eventParams != null ? eventParams : new JsonData();
        Call("trackEvent", payload, null);
    }

    // ===== IPlatformNative 其余能力 =====

    public void SendDataToNative(string funcName, string data)
    {
        // 4399 无通用原生事件通道；当前仅记录，未接的能力按 unsupported 处理
        Log.Info("[PlatformMiniGame4399] SendDataToNative({0}) 未映射，已忽略", funcName);
    }

    public string GetDataFromNative(string funcName, string data)
    {
        switch (funcName)
        {
            case "PM_getVersionCode": return SafeGetSystemInfo("appVersion");
            case "PF_DisplayName": return string.IsNullOrEmpty(DisplayName) ? SafeGetSystemInfo("packageName") : DisplayName;
            case "PM_getDatFromFile": return SafeGetSystemInfo("deviceId");   // 4399 deviceId 是随机串+缓存，仅作弱标识
            case "PM_getDeviceOS": return SafeGetSystemInfo("deviceOS");
            case "PAY_CheckPayEnv": return "0";                              // 4399 不提供环境检查
            case "FireBase_GetFireBaseId": return "";
            default: return "";
        }
    }

    public string GetPermissionByType(string data)
    {
        // 4399 文档未给出隐私授权 API，本期由自有弹窗兜底
        return "1";
    }

    // ===== 每帧轮询：由 SDKManager.OnUpdate 调用 =====

    public void Tick()
    {
        if (!_initialized) return;

        // gamebox 可能晚于 InitPlatform 就绪，未绑完前每帧重试（已绑的不会重复绑）
        TryBindLifecycle();

        try
        {
            for (int i = 0; i < 8; i++)
            {
                string msg = dh_poll();
                if (string.IsNullOrEmpty(msg)) break;
                HandleMessage(msg);
            }
        }
        catch (Exception e)
        {
            Log.Error("[PlatformMiniGame4399] Tick 异常：{0}", e.Message);
        }
    }

    private void HandleMessage(string msg)
    {
        JsonData json;
        try { json = JsonMapper.ToObject(msg); }
        catch (Exception e)
        {
            Log.Warning("[PlatformMiniGame4399] 响应解析失败：{0}", e.Message);
            return;
        }
        if (json == null) return;

        int seq = 0;
        try { if (json.ContainsKey("seq")) seq = int.Parse(json["seq"].ToString()); }
        catch (Exception) { }

        if (seq == 0 && json.ContainsKey("event"))
        {
            string evt = Str(json, "event");
            Log.Info("[PlatformMiniGame4399] lifecycle: {0}", evt);
            GameEntry.Sdk.SendDataToGame("onMiniGame4399Lifecycle", msg);
            return;
        }

        Action<bool, JsonData, string> cb;
        if (!_pending.TryGetValue(seq, out cb)) return;
        _pending.Remove(seq);

        bool ok = false;
        try { ok = json.ContainsKey("ok") && (bool)json["ok"]; }
        catch (Exception) { }

        JsonData data = json.ContainsKey("data") ? json["data"] : null;
        string error = json.ContainsKey("error") ? Str(json, "error") : "";
        cb?.Invoke(ok, data, error);
    }

    private void Call(string method, JsonData payload, Action<bool, JsonData, string> cb)
    {
        int seq = ++_seq;
        if (cb != null) _pending[seq] = cb;

        string payloadJson = payload == null ? "{}" : payload.ToJson();
        try
        {
            dh_call(seq, method, payloadJson);
        }
        catch (Exception e)
        {
            _pending.Remove(seq);
            Log.Error("[PlatformMiniGame4399] dh_call({0}) 失败：{1}", method, e.Message);
            cb?.Invoke(false, null, "native_error");
        }
    }

    // ===== 底层次要辅助 =====

    private static string Str(JsonData d, string key)
    {
        if (d == null || !d.ContainsKey(key) || d[key] == null) return "";
        try { return d[key].ToString(); }
        catch (Exception) { return ""; }
    }

    private static string NormalizeError(string err, JsonData data)
    {
        if (!string.IsNullOrEmpty(err)) return err;
        if (data != null)
        {
            if (data.ContainsKey("error") && data["error"] != null)
            {
                string e = Str(data["error"], "code");
                if (!string.IsNullOrEmpty(e)) return e;
            }
            string code = Str(data, "code");
            if (!string.IsNullOrEmpty(code)) return code;
        }
        return "MINIGAME4399_LOGIN_FAILED";
    }

    private bool SafeAvailable()
    {
        try { return dh_available() == 1; }
        catch (Exception e)
        {
            Log.Warning("[PlatformMiniGame4399] dh_available 调用失败（非 WebGL 产物？）：{0}", e.Message);
            return false;
        }
    }

    private string SafeGetVersion()
    {
        try { return dh_get_version() ?? ""; }
        catch (Exception) { return ""; }
    }

    private string SafeGetSystemInfo(string key)
    {
        try { return dh_get_system_info(key) ?? ""; }
        catch (Exception) { return ""; }
    }
}
#endif
