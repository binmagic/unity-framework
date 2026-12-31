/**
 * [INPUT]: 依赖 IPlatformNative 各平台实现(Editor/Android/iOS/WebGL/Standalone)、AnalyticsEvent/HelpManager，依赖 GameEntry 的 Event/Data/GlobalData/Setting 做回调分发
 * [OUTPUT]: 对外提供 SDKManager，统一登录/支付/打点/推送/剪贴板/设备信息等原生能力入口与原生回调事件的分发处理(HandleEvent)
 * [POS]: Framework SDK 子系统的门面(实现 IGameController)，按编译宏择一注入平台实现——屏蔽平台差异对上提供统一 SDK 接口，由 GameEntry.Sdk 持有
 *        Android 真机缺原生 SDK（com.sdkmanager.SdkListener）时装配 PlatformAndroidStub 受控降级，IsShowLogoOk 等启动门禁放行，绝不卡死主线程
 *        WebGL 下按 WEBGL_H5 / MINIGAME_4399 / TAPTAP_MINIGAME 三宏择一，纯 H5 自有服务器装配 PlatformWebGLH5 受控降级
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 */
using System;
using System.Collections.Generic;
using System.Security.Cryptography;
using System.Text;
using Balaso;
using GameFramework;
using Sfs2X.Entities.Data;
using LitJson;
using UnityEngine;
using UnityGameFramework.SDK;

public class SDKManager : IGameController
{
    private Action<string, string> payCallback_;
    public string pf_displayname = "";
    string m_buildTime = "";

    public SDKManager()
    {
    }

    public void Initialize()
    {
#if UNITY_EDITOR
        Platform = new PlatformEditor();
#elif UNITY_ANDROID
        // 受控降级（对齐 PlatformStandalone 口径）：正式包由外部构建注入原生 SDK（com.sdkmanager.SdkListener），
        // 测试包/未注入包上 AndroidJavaProxy 构造会抛 ClassNotFoundException——此前无捕获直接杀死主线程（真机必崩）。
        // 缺类时改装配 PlatformAndroidStub：游戏流程放行，登录/支付/原生数据显式失败。
        try
        {
            Platform = new PlatformAndroid("com.sdkmanager.SdkListener");
        }
        catch (Exception e)
        {
            Debug.LogWarning("[SDKManager] Android 原生 SDK 缺失（" + e.Message + "），装配 PlatformAndroidStub 受控降级；" +
                             "登录/支付/广告不可用，游戏流程正常。测试包忽略本告警；正式包需在外部构建注入 SDK");
            Platform = new PlatformAndroidStub();
        }
#elif UNITY_IOS
        Platform = new PlatformIOS();
#elif UNITY_WEBGL && WEBGL_H5
        Platform = new PlatformWebGLH5();
#elif UNITY_WEBGL && MINIGAME_4399
        Platform = new PlatformMiniGame4399();
#elif UNITY_WEBGL && TAPTAP_MINIGAME
        Platform = new PlatformTapTap();
#elif UNITY_WEBGL
        Platform = new PlatformWebGL();
#elif UNITY_STANDALONE
        Platform = new PlatformStandalone();
#endif
        Platform.InitPlatform("");

        // 小游戏统一服务层（D11：本期只接广告）；按宏装配适配器，Editor 恒 Mock
        MiniGameServices.Initialize();

        Version = Application.version;

#if UNITY_EDITOR
#if UNITY_ANDROID
            VersionCode = UnityEditor.PlayerSettings.Android.bundleVersionCode.ToString();
#elif UNITY_IOS
        VersionCode = UnityEditor.PlayerSettings.iOS.buildNumber;
#elif UNITY_STANDALONE
            VersionCode = UnityEditor.PlayerSettings.Android.bundleVersionCode.ToString();
#else
            VersionCode = "1";
#endif
#elif UNITY_ANDROID && !UNITY_WEBGL
       // 降级包（PlatformAndroidStub）无原生版本号通道，返回空；兜底 "1"（PushNoticeManager 等会把它塞进 JSON）
       VersionCode = Platform.GetDataFromNative("PM_getVersionCode", "");
       if (string.IsNullOrEmpty(VersionCode)) VersionCode = "1";
#elif UNITY_WEBGL
       VersionCode = "1";
#elif UNITY_STANDALONE
       // Windows 独立客户端没有原生版本号通道；PlatformStandalone 用 Application.version 兜底。
       // 缺这一分支时 VersionCode 保持 null，PushNoticeManager 等把它塞进 JSON 会出问题。
       VersionCode = Platform.GetDataFromNative("PM_getVersionCode", "");
#endif

#if UNITY_ANDROID && !UNITY_WEBGL
        SetAndroidScreenNotch();
#endif

#if UNITY_IOS && !UNITY_WEBGL
        RequestTrackingAuthorization();
#endif

    }

    public void Shutdown()
    {
        payCallback_ = null;
        MiniGameServices.Shutdown();
    }

    // 设置PayManager回调
    public void SetPayMangerCallback(Action<string, string> action)
    {
        payCallback_ = action;
    }

    public IPlatformNative Platform { get; private set; }

#if UNITY_ANDROID && !UNITY_WEBGL
    public PlatformAndroid Android
    {
        get
        {
            if (Application.platform == RuntimePlatform.Android)
            {
                return Platform as PlatformAndroid;
            }

            return null;
        }
    }
#endif

    public string Version { get; private set; }

    public string VersionCode { get; private set; }

    public bool IsGoogleAvailable { get; private set; }

    public string AndroidScreenNotch { get; private set; }

    public string GetPublishRegion()
    {
        if (Application.platform == RuntimePlatform.Android)
        {
            var channel = GameEntry.Sdk.getChannel();
            return channel;
        }

        if (Application.platform == RuntimePlatform.IPhonePlayer)
        {
            return "AppStore";
        }

        return "";
    }

    // 获取到真实的包名；如果是gptest的话，获取到gp包名
    public string GetGPPackageName()
    {
        string name = GetPackageName();
        if (name.EndsWith("test"))
        {
            name = name.Substring(0, name.Length - 4);
        }

        return name;
    }

    public string GetPackageName()
    {
        //为了 编辑器下连外网测试先写死包名
#if UNITY_EDITOR
        return "com.readygo.lm.debug";
#endif
        
        return Application.identifier;
    }

    public string GetPackageSign()
    {
        string identifier = GetPackageName();
        SHA1 sha1 = new SHA1CryptoServiceProvider();
        var hash = sha1.ComputeHash(Encoding.UTF8.GetBytes(identifier));
        return BitConverter.ToString(hash).Replace("-", string.Empty).ToLower();
    }

    public string getChannel()
    {
        return Platform.GetDataFromNative("PM_getPublishChannel", "");
    }

    public string GetBuildTime()
    {
        if (string.IsNullOrEmpty(m_buildTime))
        {
            m_buildTime = Platform.GetDataFromNative("PM_getBuildTime", "");
        }

        return m_buildTime;
    }

    public void saveDataToSdcard(string data, string path)
    {
        JsonData jData = new JsonData();
        jData["data"] = data;
        jData["filename"] = path;
        Platform.SendDataToNative("PM_saveDataToSdCard", jData.ToJson());
    }

    public void RequestSdCardPermission()
    {
        Platform.GetDataFromNative("PM_requestSdPermit", "");
    }

    public string GetZoneIdFromNative()
    {
        return Platform.GetDataFromNative("PM_getZoneId", "");
    }

    public void DoInitGooglePay()
    {
        Platform.GetDataFromNative("PM_DoInitGooglePay", "");
    }

    public void CheckDownloadGoogleApk()
    {
        Platform.GetDataFromNative("PM_checkDownloadApk", "");
    }

    public string GetDeviceUDID()
    {
        return Platform.GetDataFromNative("PM_getDeviceUDID", "");
    }

    public string GetSerialID()
    {
        return Platform.GetDataFromNative("PM_getSerialID", "");
    }

    public string GetDeviceInfo()
    {
        return Platform.GetDataFromNative("PM_getDeviceInfo", "");
    }

    public void SetAndroidScreenNotch()
    {
        AndroidScreenNotch = Platform.GetDataFromNative("PM_getAndroidScreenNotch", "");
        Log.Debug("Android safe area: {0}", AndroidScreenNotch);
    }

    public string GetHandSetInfo()
    {
        return Platform.GetDataFromNative("PM_getHandSetInfo", "");
    }

    public string GenerateHighVersionUUID()
    {
        return Platform.GetDataFromNative("PM_generateHighVersionUUID", "");
    }

    public string GetSimOperator()
    {
        return Platform.GetDataFromNative("PM_getSimOperator", "");
    }

    public string GetSimOperatorName()
    {
        return Platform.GetDataFromNative("PM_getSimOperatorName", "");
    }

    /// <summary>
    /// 获取是通过点击哪个推送进来的pushtag
    /// </summary>
    /// <returns></returns>
    public string getClickPushTag()
    {
        return Platform.GetDataFromNative("PUSH_getPushTag", "");
    }

    public string getClickPushId()
    {
        return Platform.GetDataFromNative("PUSH_getPushId", "");
    }

    /// <summary>
    /// 获取是通过点击哪个推送进来的pushtime
    /// </summary>
    /// <returns></returns>
    public string getClickPushTime()
    {
        return Platform.GetDataFromNative("PUSH_getPushTime", "");
    }

    public void ClearAllPushData()
    {
        Platform.SendDataToNative("PUSH_clearAllCache", "{}");
    }

    public void CopyTextToClipboard(string _content)
    {
        try
        {
            JsonData data = new JsonData();
            data["content"] = _content;

            //string jsonData = data.ToJson();
            string jsonData = FastToJson(data);
            Platform.SendDataToNative("PM_copyTextToClipboard", jsonData);
        }
        catch (System.Exception e)
        {
            Debug.LogWarning(e);
        }
    }

    public bool GetIsNotifyOpen()
    {
        return PushNoticeManager.GetIsNotifyOpen();
    }

    // ios app是否开启了允许跟踪
    public bool IsTrackingEnabled()
    {
        return AppTrackingTransparency.TrackingAuthorizationStatus ==
               AppTrackingTransparency.AuthorizationStatus.AUTHORIZED;
    }

    // 打开ios app设置页面
    public void OpenSettings()
    {
        Platform.GetDataFromNative("PM_OpenSettings", "");
    }

    // 请求ios跟踪权限
    private void RequestTrackingAuthorization()
    {
        AppTrackingTransparency.RegisterAppForAdNetworkAttribution();
        var currentStatus = AppTrackingTransparency.TrackingAuthorizationStatus;
        if (currentStatus != AppTrackingTransparency.AuthorizationStatus.AUTHORIZED)
        {
            AppTrackingTransparency.RequestTrackingAuthorization();
        }
    }

    public void LogEvent(string eventName, params object[] datas)
    {
        //Debug 版本不用做统计
        if (CommonUtils.IsDebug())
        {
            return;
        }

        //facebook
        JsonData data = new JsonData();
        data["uid"] = GameEntry.Data.Player.Uid;
        data["key"] = eventName;
        //string jsonData = data.ToJson();
        string jsonData = FastToJson(data);

        SendDataToNative("FB_RecordEvent", jsonData);
        // Platform.SendDataToNative("FB_RecordEvent", eventName);
        RecordAppsflyer(eventName);
    }

    public void AppsFlyerPurchaseCustom(string eventName, string cost, string itemId)
    {
        //Debug 版本不用做统计
        if (CommonUtils.IsDebug())
        {
            return;
        }
        JsonData data = new JsonData();
        data["uid"] = GameEntry.Data.Player.Uid;
        data["key"] = eventName;
        data["cost"] = cost;
        data["itemId"] = itemId;
        string jsonData = data.ToJson();
        SendDataToNative("PM_SetAppsFlyerPurchaseCustom", jsonData);
    }

    public void FacebookPurchaseCustom(string eventName, string cost, string itemId)
    {
        //Debug 版本不用做统计
        if (CommonUtils.IsDebug())
        {
            return;
        }
        JsonData data = new JsonData();
        data["uid"] = GameEntry.Data.Player.Uid;
        data["key"] = eventName;
        data["cost"] = cost;
        data["itemId"] = itemId;
        string jsonData = data.ToJson();
        SendDataToNative("FB_PurchaseEventCustom", jsonData);
    }

    public void Send_FireBase_LogCustomEvent(string dataString)
    {
        //Debug 版本不用做统计
        if (CommonUtils.IsDebug())
        {
            return;
        }

        if (dataString.IsNullOrEmpty())
        {
            return;
        }

        Log.Info("FireBase_LogCustomEvent:{0}", dataString);
        SendDataToNative("FireBase_LogCustomEvent", dataString);
    }

    public void LogEventLevelUp(int lv)
    {
        if (CommonUtils.IsDebug())
        {
            return;
        }

        JsonData data = new JsonData();
        data["lv"] = lv;

        string jsonData = FastToJson(data);
        Platform.SendDataToNative("FB_LevelUp", jsonData);
    }

    public void Login(LoginPlatform loginPF, bool changeAccount = false, bool isBind = false)
    {
        JsonData data = new JsonData();
        data["platform"] = (int)loginPF;
        data["changeAccount"] = changeAccount;
        data["isBind"] = isBind;

        Platform.LoginPlatform = loginPF;

        string jsonData = FastToJson(data);

        Platform.SignIn(jsonData);
    }

    public void Logout()
    {
        Platform.SignOut();
    }

    public void Pay(string data)
    {
        Platform.Pay((int)Platform.PaymentChannel, data);
    }

    public int CheckPayEnv()
    {
        return Platform.GetDataFromNative("PAY_CheckPayEnv", "").ToInt();
    }

    public string Get_PF_DisplayName()
    {
        return Platform.GetDataFromNative("PF_DisplayName", "");
    }

    public void ConsumeProduct(string orderId, int state)
    {
        Platform.ConsumeProduct(orderId, state);
    }

    public void GotoMarket(string url, string urlCDN)
    {
#if UNITY_ANDROID && !UNITY_WEBGL
        Android?.Call("GotoMarket", url, urlCDN);
#endif
    }

    private readonly Dictionary<string, List<string>> m_Events = new Dictionary<string, List<string>>();

    public void SendDataToGame(string funcName, string data)
    {
        lock (m_Events)
        {
            if (m_Events.TryGetValue(funcName, out List<string> list))
            {
                list.Add(data);
            }
            else
            {
                m_Events.Add(funcName, new List<string> { data });
            }
        }
    }

    public void OnUpdate(float elapseSeconds)
    {
#if UNITY_WEBGL && MINIGAME_4399
        // 4399 的 JS→C# 响应走队列轮询（不依赖场景 GameObject）
        (Platform as PlatformMiniGame4399)?.Tick();
#endif
        // 统一服务层帧驱动（mock 延迟队列 / 未来 4399 广告 jslib 轮询）
        MiniGameServices.Tick();

        // 先在锁内快照并清空，再在锁外派发：HandleEvent 会回调 Lua（onMiniGameService /
        // onMiniGame4399Lifecycle → ApplicationLaunch → Lua OnApplicationPause），Lua 侧可能
        // 再次 SendDataToGame。若边遍历枚举器边派发，新增 key 会让 Dictionary 枚举器失效抛
        // InvalidOperationException，且该异常会连带丢掉本帧剩余事件。
        List<KeyValuePair<string, string>> pending = null;
        lock (m_Events)
        {
            if (m_Events.Count > 0)
            {
                pending = new List<KeyValuePair<string, string>>();
                foreach (KeyValuePair<string, List<string>> kv in m_Events)
                {
                    for (int i = 0; i < kv.Value.Count; ++i)
                        pending.Add(new KeyValuePair<string, string>(kv.Key, kv.Value[i]));
                }
                m_Events.Clear();
            }
        }

        if (pending == null) return;
        for (int i = 0; i < pending.Count; ++i)
        {
            HandleEvent(pending[i].Key, pending[i].Value);
        }
    }

    public void HandleEvent(string funcName, string data)
    {
        // D1：日志脱敏——code/token/sign 等凭据不进日志；TapTap 登录回调的 uid 即一次性 code，一并打码
        Log.Info("HandleEvent, funcName = {0}, data = {1}", funcName, MaskSensitiveLogData(funcName, data));
        try
        {
            switch (funcName)
            {
                case "onSDKInit":
                    {
#if UNITY_ANDROID
                        JsonData recvData = JsonMapper.ToObject(data);
                        IsGoogleAvailable = (bool)recvData["1"];
#endif
                        GameEntry.GlobalData.SetAnalyticID();
                        //这个地方不能打点,这个地方还没有获取到玩家权限,还无法拿到之前的deviceId,这个如果要做得话,需要具体讨论下deviceid的存储规则
                        //                    PostEventLog.Record(PostEventLog.Defines.LAUNCH);

                        HelpManager.Instance.init();
                    }
                    break;
                case "onSignInCallback":
                    {
                        JsonData recvData = JsonMapper.ToObject(data);
                        OnLoginCallBack(recvData);
                    }
                    break;
                case "PostEvent":
                    {
                        PostEventLog.Record(data);
                    }
                    break;
                case "onSignOutCallback":
                    {
                        PlatformResult result = JsonUtility.FromJson<PlatformResult>(data);
                        if (int.TryParse(result.code, out int code))
                        {
                            switch (code)
                            {
                                case 1:
                                    Log.Info("登出成功~");
                                    break;
                                case -2:
                                    Log.Info("没有登陆～");
                                    break;
                                default:
                                    Log.Info("登出失败~");
                                    break;
                            }

                        }
                    }
                    break;
                // D2-b：TapTap 专属能力异步结果——结果已缓存于 PlatformTapTap，
                // 业务侧经 GetDataFromNative("TAPTAP_SESSION_VALID"/"TAPTAP_PRIVACY_NEED_AUTH") 读取；
                // 不新增 EventId（EventComponent.Fire 无订阅者会抛异常），此处仅留契约占位
                case "onTapTapCheckSession":
                case "onTapTapPrivacySetting":
                case "onTapTapPrivacyAuthorize":
                    break;
                case "onMiniGameService":
                    {
                        // 统一服务层回传 → Lua MiniGameManager（启动即订阅；GameEntry.Event 为
                        // AllowNoHandler|AllowMultiHandler，无 C# handler 不抛异常，无条件 DispatchCSEvent 到 Lua）
                        GameEntry.Event.Fire(EventId.SDK_MiniGameService, data);
                    }
                    break;
                case "onMiniGame4399Lifecycle":
                    {
                        // 4399 gamebox.onShow/onHide → 复用现有前后台链路 + Fire 给 Lua。
                        // 此前无 case，事件进 m_Events 后被 OnUpdate 末尾的 Clear() 静默丢弃。
                        MiniGameLifecycleDispatcher.Handle("4399", data);
                    }
                    break;
                case "onMiniGame4399SdkMissing":
                    {
                        // 致命错误：window.__DH_SDK__ 不存在（game.js 未注入 DHMiniSDK 或注入顺序有误）。
                        // 平台层已 Log.Error；这里必须留显式 case，否则同样被 Clear() 静默丢弃，
                        // 且后续登录会走到「静默游客」分支——按口径 4399 不允许静默降级。
                        MiniGameLifecycleDispatcher.HandleSdkMissing("4399", data);
                    }
                    break;
                case "PermissionRecv":
                    {
                        Debug.Log(">>>> PermissionRecv C#");
                        GameEntry.Event.Fire(EventId.SDK_PermissionRecv);
                    }
                    break;

                // 选择完照片路径然后传给游戏
                case "getHeadImgUrl":
                    {
                        JsonData recvData = JsonMapper.ToObject(data);
                        string urlPath = "";
                        if (recvData != null)
                        {
                            urlPath = (string)recvData["1"];
                        }

                        UploadImageManager.Instance.OnImagePathOk(urlPath);
                    }
                    break;

                case "setGaid":
                    {
                        JsonData recvData = JsonMapper.ToObject(data);
                        string gaid = (string)recvData["1"];
                        bool lat = ((string)recvData["2"]).Equals("true");

                        Log.Info("gaid {0}, gaidCache {1}", gaid, GameEntry.GlobalData.gaidCache);
                        if (GameEntry.GlobalData.gaidCache != null && GameEntry.GlobalData.gaidCache.Equals("missed"))
                        {
                            GameEntry.GlobalData.gaid = gaid;
                            UserBindGaidMessage.Instance.Send(new UserBindGaidMessage.Request() { gaid = gaid });
                        }
                        else
                        {
                            GameEntry.GlobalData.gaidCache = gaid;
                        }
                    }
                    break;

                case "registerdParseAccount":
                    {
                        JsonData recvData = JsonMapper.ToObject(data);
                        string parseId = (string)recvData["1"];
                        string platform = (string)recvData["2"];
                        GameEntry.GlobalData.parseRegisterId = parseId;
                        Log.Info($"registerdParseAccount {parseId}");
                        PushManager.Instance.registerdParseAccount(parseId, platform);
                    }
                    break;
                case "SetFireBaseId":
                    {
                        JsonData jsonData = JsonMapper.ToObject(data);
                        string firebaseId = (string)jsonData["firebaseId"];
                        PushManager.Instance.SetFireBaseId(firebaseId);
                    }
                    break;

                case "setFromCountry":
                    {
                        JsonData recvData = JsonMapper.ToObject(data);
                        string country = (string)recvData["1"];
                        Log.Info("setFromCountry fromCountry {0}", country);

                        GameEntry.GlobalData.fromCountry = country;
                    }
                    break;
                case "setVersionAndCode":
                    {
                        JsonData recvData = JsonMapper.ToObject(data);
                        Version = (string)recvData["1"];
                        VersionCode = (string)recvData["2"];
                    }
                    break;
                case "onGooglePayInitResult":
                    {
                        if (payCallback_ != null)
                        {
                            payCallback_("onGooglePayInitResult", data);
                        }

                        // GameEntry.PayManager.OnGooglePayInitResult(data);
                    }
                    break;
                case "onPurchaseQueried":
                    {
                        if (payCallback_ != null)
                        {
                            payCallback_("onPurchaseQueried", data);
                        }

                        // GameEntry.PayManager.OnPurchaseQueried(data);
                    }
                    break;
                case "onPurchaseCallback":
                    {
                        if (payCallback_ != null)
                        {
                            payCallback_("onPurchaseCallback", data);
                        }

                        // GameEntry.PayManager.onPurchaseCallback(data);
                    }
                    break;
                case "BillRecv":
                    {
                        if (payCallback_ != null)
                        {
                            payCallback_("BillRecv", data);
                        }
                    }
                    break;
                case "onRequestPermissionsResult":
                    {

                    }

                    break;
                case "FB_Login_Callback":
                    {
                        JsonData recvData = JsonMapper.ToObject(data);
                        OnLoginCallBack(recvData);
                    }
                    break;
            }
        }
        catch (Exception e)
        {
            Log.Error("HandleEvent_Exception: {0}", e.Message);
            //Console.WriteLine(e);
        }
    }

    // ===== HandleEvent 日志脱敏（D1）=====

    private static readonly string[] s_SensitiveLogKeys = { "code", "token", "sign", "session_key", "sessionKey", "payCode" };

    /// <summary>
    /// 打日志前把 JSON 里敏感字段的值替换成 ***。
    /// TapTap 的 onSignInCallback 里 uid 就是一次性 code（D1-a 口径），所以该回调额外把 uid 打码。
    /// 仅影响日志文本，不改动回调原始 data。
    /// </summary>
    private string MaskSensitiveLogData(string funcName, string data)
    {
        if (string.IsNullOrEmpty(data)) return data;

        string masked = MaskJsonStringValues(data, s_SensitiveLogKeys);
        if (Platform != null && Platform.ID == GamePlatform.TapTap && funcName == "onSignInCallback")
            masked = MaskJsonStringValues(masked, s_TapTapLoginExtraKeys);
        return masked;
    }

    private static readonly string[] s_TapTapLoginExtraKeys = { "uid" };

    /// <summary>把 "key":"value" 形态的值替换为等长打码串；值非字符串（对象/数组/数字）时原样保留</summary>
    private static string MaskJsonStringValues(string json, string[] keys)
    {
        string result = json;
        foreach (string key in keys)
        {
            string pattern = "\"" + key + "\"";
            int from = 0;
            while (true)
            {
                int k = result.IndexOf(pattern, from, StringComparison.Ordinal);
                if (k < 0) break;

                int colon = result.IndexOf(':', k + pattern.Length);
                if (colon < 0) break;

                // 冒号后必须紧跟引号才是 "key":"value" 形态
                int q1 = colon + 1;
                while (q1 < result.Length && char.IsWhiteSpace(result[q1])) q1++;
                if (q1 >= result.Length || result[q1] != '"')
                {
                    from = k + pattern.Length;
                    continue;
                }

                int q2 = q1 + 1;
                while (q2 < result.Length)
                {
                    if (result[q2] == '"' && result[q2 - 1] != '\\') break;
                    q2++;
                }
                if (q2 >= result.Length) break;

                int len = q2 - q1 - 1;
                if (len <= 0)
                {
                    from = q2 + 1;
                    continue;
                }

                string stars = new string('*', Math.Min(8, len));
                result = result.Substring(0, q1 + 1) + stars + result.Substring(q2);
                from = q1 + 1 + stars.Length;
            }
        }
        return result;
    }

    public void SendDataToNative(string funcName, string data)
    {
        // MG_ 前缀 → 统一服务层路由器（services_design §3），其余走平台层
        if (MiniGameServices.IsServiceCommand(funcName))
        {
            MiniGameServices.SendCommand(funcName, data);
            return;
        }
        Platform.SendDataToNative(funcName, data);
    }

    public string GetDataFromNative(string funcName, string data)
    {
        if (MiniGameServices.IsServiceCommand(funcName))
        {
            return MiniGameServices.GetData(funcName);
        }
        return Platform.GetDataFromNative(funcName, data);
    }

    public string GetPermissionByType(string data)
    {
        return Platform.GetPermissionByType(data);
    }

    // 处理一下ToJson
    private System.IO.StringWriter sw = null;
    private JsonWriter writer = null;
    private StringBuilder sb = null;

    private string FastToJson(JsonData data)
    {
        if (sw == null)
        {
            sb = new StringBuilder();
            sw = new System.IO.StringWriter(sb);
            writer = new JsonWriter(sw);
            writer.Validate = false;
        }

        sb.Clear();
        writer.Reset();

        data.ToJson(writer);
        return sw.ToString();
    }

    void OnLoginCallBack(JsonData result)
    {
        Log.Info("OnLoginCallBack loginPlatform={0}", Platform.LoginPlatform);
        if (!result.Keys.Contains("errorNo"))
        {
            Platform.UID = (string)result["uid"];
            Log.Info("SDK登录成功~");
            bool isBind = (bool)result["isBind"];

            //ISFSObject signal = SFSObject.NewInstance();
            JsonData signal = new JsonData();
            switch (Platform.LoginPlatform)
            {
                case LoginPlatform.GooglePlay:
                    //googleplay
                    if (isBind)
                    {
                        //signal.PutUtfString("msgId", "login_sucess_google");
                        signal["msgId"] = "login_sucess_google";
                    }
                    else
                    {
                        pf_displayname = Get_PF_DisplayName();
                        PlayerPrefs.SetString("google_name", pf_displayname);
                        PlayerPrefs.Save();
                        //send message

                        int renameTime = GameEntry.Lua.GetValue_Int("LuaEntry.Player", "renameTime");
                        PostEventLog.Record("google_signin_c_get" + renameTime.ToString());
                        if (renameTime == 0)
                            ChangePFdisplayName.Instance.Send();
                    }

                    break;
                case LoginPlatform.FaceBook:
                    //facebook
                    if (isBind)
                    {
                        //signal.PutUtfString("msgId", "login_sucess_fb");
                        signal["msgId"] = "login_sucess_fb";
                    }
                    break;
                default:
                    break;
            }
            if (isBind)
            {
                signal["userId"] = (string)result["uid"];
                signal["userName"] = (string)result["displayName"];
                signal["email"] = result.Keys.Contains("email") ? (string)result["email"] : "";
                //
                signal["accessToken"] = result.Keys.Contains("accessToken") ? (string)result["accessToken"] : "";
                signal["picUrl"] = result.Keys.Contains("picUrl") ? (string)result["picUrl"] : "";
                signal["gender"] = result.Keys.Contains("gender") ? (string)result["gender"] : "";

                string jsonString = FastToJson(signal);
                GameEntry.Event.Fire(EventId.MSG_RESPONSED3RDPLATFORM, jsonString);
            }
        }
        else
        {
            string errorNo = result["errorNo"].ToString();
            GameFramework.Log.Info("SDK登录失败~errorNo=" + errorNo);
            bool isBind = (bool)result["isBind"];
            switch (Platform.LoginPlatform)
            {
                case LoginPlatform.GooglePlay:
                    Debug.Log(">>>google c# loginfail");
                    int _gpLoginCnt = GameEntry.Setting.GetInt("google_login_fail_cnt", 0);
                    _gpLoginCnt++;
                    GameEntry.Setting.SetInt("google_login_fail_cnt", _gpLoginCnt);
                    GameEntry.Setting.Save();
                    //googleplay
                    //google AddResult:{"errorNo":"12501"}
                    //12501 取消  12501
                    //12502 重复登录 SIGN_IN_CURRENTLY_IN_PROGRESS
                    //12500  SIGN_IN_FAILED
                    //10 没有用线上签名
                    if (isBind)
                    {
                        ISFSObject signal = SFSObject.NewInstance();
                        if (errorNo == "12501")
                        {
                            signal.PutUtfString("msgId", "login_canceled_google");
                        }
                        else
                        {
                            signal.PutUtfString("msgId", "login_failed_google");
                        }
                        signal.PutUtfString("errorNo", errorNo);
                        GameEntry.Event.Fire(EventId.MSG_RESPONSED3RDPLATFORM, signal);
                    }
                    break;
                case LoginPlatform.FaceBook:
                    //facebook
                    if (isBind)
                    {
                        ISFSObject signal = SFSObject.NewInstance();
                        if (errorNo == "0")
                        {
                            signal.PutUtfString("msgId", "login_canceled_fb");
                        }
                        else
                        {
                            signal.PutUtfString("msgId", "login_failed_fb");//-1 失败,-2没获取到token
                        }
                        signal.PutUtfString("errorNo", errorNo);
                        GameEntry.Event.Fire(EventId.MSG_RESPONSED3RDPLATFORM, signal);
                    }
                    break;
                default:
                    break;
            }

            //UIUtils.ShowTips("登录失败");
        }
    }

    public void HideSplash()
    {
#if UNITY_ANDROID && !UNITY_WEBGL
        Android?.Call("HideSplash");
#endif
    }

    public bool IsShowLogoOk()
    {
#if UNITY_ANDROID && !UNITY_EDITOR && !UNITY_WEBGL
        // 降级包（Platform 非 PlatformAndroid，如 PlatformAndroidStub）无原生 Splash 门禁，直接放行；
        // 原实现 Android?.Call<bool> 在降级时 Android 为 null → ret 变 null → ret.Value 抛 NRE 卡死启动。
        var platformAndroid = Platform as PlatformAndroid;
        if (platformAndroid == null)
        {
            return true;
        }
        bool? ret = platformAndroid.Call<bool>("IsShowLogoOk");
        return ret.GetValueOrDefault(true);
#else
        return true;
#endif
    }

    public bool IsShowEuropeanUnionPrivacy()
    {
        return true;
    }

    //lua中用到的平台判断
    public static bool IS_UNITY_ANDROID()
    {
#if UNITY_ANDROID
        return true;
#else
        return false;
#endif
    }

    public static bool IS_UNITY_IOS()
    {
#if UNITY_IOS
        return true;
#else
        return false;
#endif
    }

    public static bool IS_UNITY_IPHONE()
    {
#if UNITY_IPHONE
        return true;
#else
        return false;
#endif
    }

    public static bool IS_UNITY_EDITOR()
    {
#if UNITY_EDITOR
        return true;
#else
        return false;
#endif
    }
    public static bool IS_UNITY_PC()
    {
#if UNITY_STANDALONE
        return true;
#else
        return false;
#endif
    }

    public static bool IS_UNITY_WEBGL()
    {
#if UNITY_WEBGL
        return true;
#else
        return false;
#endif
    }

    public static bool IS_IPhonePlayer()
    {
        return Application.platform == RuntimePlatform.IPhonePlayer;
    }

    public static bool IS_Android()
    {
        return Application.platform == RuntimePlatform.Android;
    }

    public void requestFCMToken()
    {
        SendDataToNative("FireBase_getFCMToken", "");
    }

    public void CrashlyticsSetCustomValue(string key, string value)
    {
        JsonData data = new JsonData();
        data["key"] = key;
        data["value"] = value;
        //string jsonData = data.ToJson();
        string jsonData = FastToJson(data);

        SendDataToNative("FireBase_CrashlyticsSetCustomValue", jsonData);
    }

    public void CrashlyticsAddLog(string log)
    {
        SendDataToNative("FireBase_CrashlyticsAddCustomLog", log);
    }

    public void CrashlyticsSetUserId(string userId)
    {
        SendDataToNative("FireBase_CrashlyticsSetUserId", userId);
    }

    public void initAppsFlyer(string gameUid)
    {
        try
        {
            JsonData data = new JsonData();
            data["uid"] = gameUid;

            string jsonData = FastToJson(data);
            SendDataToNative("PM_InitAppFlyer", jsonData);
        }
        catch (System.Exception e)
        {
            Log.Error("initAppsFlyerException");
        }
    }

    public void RecordAppsflyer(string key)
    {
        try
        {
            JsonData data = new JsonData();
            data["uid"] = GameEntry.Data.Player.Uid;
            data["key"] = key;
            //string jsonData = data.ToJson();
            string jsonData = FastToJson(data);
            SendDataToNative("PM_RecordAppsflyer", jsonData);
        }
        catch (System.Exception e)
        {
            Log.Error("RecordAppsflyerException");
        }
    }

    public void SetAppsFlyerPurchase(string cost, string itemId)
    {
        try
        {
            JsonData data = new JsonData();
            data["cost"] = cost;
            data["itemId"] = itemId;
            //string jsonData = data.ToJson();
            string jsonData = FastToJson(data);
            SendDataToNative("PM_SetAppsFlyerPurchase", jsonData);
            SetFacebookPurchaseEvent(cost, itemId);
        }
        catch (System.Exception e)
        {
            Log.Error("SetAppsFlyerPurchaseException");
        }
    }

    public void SetFacebookPurchaseEvent(string cost, string itemId)
    {
        //测试包不打点
        if (CommonUtils.IsDebug())
            return;
        try
        {
            JsonData data = new JsonData();
            data["cost"] = cost;
            data["itemId"] = itemId;
            //string jsonData = data.ToJson();
            string jsonData = FastToJson(data);

            SendDataToNative("FB_SetPurchaseEvent", jsonData);
        }
        catch (Exception e)
        {
            Log.Error("SetFacebookPurchaseEventException");
        }
    }

    public void OpenUrl(string url)
    {
#if UNITY_IOS
        try
        {
            JsonData data = new JsonData();
            data["url"] = url;
            string jsonData = data.ToJson();
            SendDataToNative("PM_OpenUrl", jsonData);
        }
        catch (System.Exception e)
        {
            GameFramework.Log.Error(e.Message);
        }
#else
        Application.OpenURL(url);
#endif
    }

    public void OpenAppReview(string url)
    {
#if UNITY_IOS
        try
        {
            JsonData data = new JsonData();
            data["url"] = url;
            string jsonData = data.ToJson();
            SendDataToNative("PM_OpenReview", jsonData);
        }
        catch (System.Exception e)
        {
            GameFramework.Log.Error(e.Message);
        }
#else
        Application.OpenURL(url);
#endif
    }

    public string GetAppsFlyerUid()
    {
        return GetDataFromNative("AF_getAppsFlyerUid", "");
    }


    /**********************************/
    //打开相机、相册
    public void OnUploadPhoto(string uid, int code, int idx)
    {
        try
        {
            JsonData data = new JsonData();
            data["uid"] = uid;
            data["code"] = code;
            data["idx"] = idx;

            string jsonData = FastToJson(data);
            SendDataToNative("PM_OnUploadPhoto", jsonData);
        }
        catch (System.Exception e)
        {
            Log.Error("OnUploadPhoto Exception!");
        }
    }

    public void SetGameUidToNative(string uid)
    {
        try
        {
            JsonData data = new JsonData();
            data["uid"] = uid;

            string jsonData = FastToJson(data);
            SendDataToNative("PM_OnUploadPhoto", jsonData);
        }
        catch (System.Exception e)
        {
            Log.Error("OnUploadPhoto Exception!");
        }
    }

}





