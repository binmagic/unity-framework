// 4399 小游戏 JsLib —— 操作 game.js 顶部注入的 window.__DH_SDK__(DHMiniSDK 2.0.x 单例)
// 约定：只暴露 dh_* 入口；响应走「队列 + 轮询」(dh_poll)，不依赖场景里的 GameObject，也不与 WeChatJsLib 的 wx_* 共用一个文件。
// 注意：本文件禁止出现 wx.* / tt.* / tap.*，4399 运行时只有 gamebox.* 与 DHMiniSDK。
var MiniGame4399JsLib = {

    $DH4399: {
        queue: [],
        resultPtr: 0,
        resultCap: 0,
        showBound: false,
        hideBound: false,

        sdk: function () {
            try {
                if (typeof window !== 'undefined' && window.__DH_SDK__) {
                    return window.__DH_SDK__;
                }
            } catch (e) { }
            return null;
        },

        push: function (obj) {
            DH4399.queue.push(JSON.stringify(obj));
        },

        // 复用同一块 HEAP 内存（只增不缩），避免每帧轮询 malloc 泄漏
        returnString: function (str) {
            var s = str || "";
            var len = lengthBytesUTF8(s) + 1;
            if (len > DH4399.resultCap) {
                DH4399.resultPtr = _malloc(len);
                DH4399.resultCap = len;
            }
            stringToUTF8(s, DH4399.resultPtr, len);
            return DH4399.resultPtr;
        }
    },

    // ===== 探测 =====

    // 返回 1 表示 game.js 顶部已注入 DHMiniSDK 且挂到了 window.__DH_SDK__
    dh_available: function () {
        return DH4399.sdk() ? 1 : 0;
    },

    // 返回 "sdk版本|基础库版本"
    dh_get_version: function () {
        var out = "";
        try {
            var sdk = DH4399.sdk();
            if (sdk) {
                out = (sdk.version || "") + "|" + (sdk.libVersion || "");
            }
        } catch (e) { out = ""; }
        return DH4399.returnString(out);
    },

    // 读 4399 实例属性 / system 快照；key 支持 deviceOS/deviceId/appVersion/appId/gameAppId/packageName/version/libVersion/system
    dh_get_system_info: function (key) {
        var k = UTF8ToString(key);
        var out = "";
        try {
            var sdk = DH4399.sdk();
            if (sdk) {
                if (k === 'deviceOS') { out = sdk.deviceOS || ''; }
                else if (k === 'deviceId') { out = sdk.deviceId || ''; }
                else if (k === 'appVersion') { out = sdk.appVersion || ''; }
                else if (k === 'appId') { out = sdk.appId || ''; }
                else if (k === 'gameAppId') { out = sdk.gameAppId || ''; }
                else if (k === 'packageName') { out = sdk.packageName || ''; }
                else if (k === 'version') { out = sdk.version || ''; }
                else if (k === 'libVersion') { out = sdk.libVersion || ''; }
                else if (k === 'platform') {
                    out = (sdk.system && sdk.system.platform) ? String(sdk.system.platform) : '';
                } else if (k === 'system') {
                    out = sdk.system ? JSON.stringify(sdk.system) : '';
                }
            }
        } catch (e) { out = ""; }
        return DH4399.returnString(out);
    },

    // ===== 方法调用（异步响应进队列）=====
    // method: login / pay / share / getUserInfo / uploadRoleInfo / trackEvent ...
    // payloadJson: 方法参数对象；success/fail 由本层接管，不要传
    //
    // 签名依据官方 dh-mini-sdk-for-4399-2.0.1.d.ts，四类形态必须分开处理，不能一律按 options 对象调用：
    //   1) login / pay / share / getUserInfo  -> sdk[m](options)，options 内含 success/fail/complete
    //   2) uploadRoleInfo                     -> sdk.uploadRoleInfo(params, callback?)，回调无 success/fail 包装
    //   3) trackEvent                         -> sdk.trackEvent(eventId, eventParams)，**位置参数**；
    //                                             2.0.1 起已移除第三参 callback（2.0.0 有）
    //   4) createRewardedVideoAd              -> 返回广告实例对象（非回调式），本层不支持
    dh_call: function (seq, method, payloadJson) {
        var m = UTF8ToString(method);
        var payload = {};
        try {
            var raw = payloadJson ? UTF8ToString(payloadJson) : "";
            if (raw) { payload = JSON.parse(raw); }
        } catch (e) { payload = {}; }

        var sdk = DH4399.sdk();
        if (!sdk || typeof sdk[m] !== 'function') {
            DH4399.push({ seq: seq, method: m, ok: false, error: 'unsupported' });
            return;
        }

        var done = false;
        var finish = function (ok, data, err) {
            if (done) { return; }        // 4399 的 success 与 complete 可能同时回来，只认第一个
            done = true;
            DH4399.push({
                seq: seq,
                method: m,
                ok: ok,
                data: (data === undefined) ? null : data,
                error: err || ''
            });
        };

        try {
            if (m === 'trackEvent') {
                // 位置参数：payload = { eventId, eventParams }
                // 官方约束：eventId 为 "custom" 或 "六位数字::XXX"；eventParams 必填字段随 eventId 类型变化
                // （custom → eventName + extendParamJson；日志型 → logLevel("d"/"e") + logContent）
                // 2.0.1 已移除 callback，故本层无法得知上报结果，直接回一条"已提交"。
                var eventId = (payload && payload.eventId !== undefined && payload.eventId !== null)
                    ? payload.eventId : '';
                var eventParams = (payload && payload.eventParams) ? payload.eventParams : {};
                sdk.trackEvent(eventId, eventParams);
                finish(true, null, '');
                return;
            }

            if (m === 'uploadRoleInfo') {
                // 官方签名: uploadRoleInfo(params, callback?)，回调无 success/fail 包装。
                // 注意：回调返回格式官方文档与 d.ts 均未定义（d.ts 为 (result: any) => void），
                // 这里按 "code 存在且非 0 视为失败" 处理属推测，需真机核对。
                sdk.uploadRoleInfo(payload, function (res) {
                    if (res && res.code !== undefined && res.code !== 0) {
                        finish(false, res, 'upload_fail');
                    } else {
                        finish(true, res, '');
                    }
                });
                return;
            }

            if (m === 'createRewardedVideoAd') {
                // 返回广告实例对象（基础库过低时返回 undefined），不是回调式接口；
                // 通用分支会把 success/fail 塞进 payload 并丢弃返回值，语义完全错位。
                // 本期未接广告，显式回 unsupported，避免误用后静默失败。
                DH4399.push({ seq: seq, method: m, ok: false, error: 'unsupported:returns_instance' });
                return;
            }

            payload.success = function (res) { finish(true, res, ''); };
            payload.fail = function (err) { finish(false, err, 'fail'); };
            sdk[m](payload);
        } catch (e) {
            DH4399.push({
                seq: seq,
                method: m,
                ok: false,
                error: 'exception:' + (e && e.message ? e.message : String(e))
            });
        }
    },

    // 取一条响应（JSON 字符串），空队列返回 ""
    dh_poll: function () {
        if (DH4399.queue.length === 0) {
            return DH4399.returnString("");
        }
        return DH4399.returnString(DH4399.queue.shift());
    },

    // ===== 生命周期 =====
    // gamebox.onShow / onHide 存在时绑定，事件以 seq=0 + event 字段入队。
    // 注意：InitPlatform 可能在 gamebox 就绪之前执行，必须允许重试——只有真正绑上才置位，
    // 否则标志位一旦置真就永不重绑，生命周期会静默失效（消费方 C# MiniGameLifecycleDispatcher 收不到事件）。
    // 返回当前已绑定总数（0~2），C# 侧据此判断是否还需要在 Tick 里继续重试。
    dh_register_lifecycle: function () {
        try {
            if (typeof gamebox !== 'undefined' && gamebox) {
                if (!DH4399.showBound && typeof gamebox.onShow === 'function') {
                    gamebox.onShow(function () { DH4399.push({ seq: 0, event: 'show' }); });
                    DH4399.showBound = true;
                }
                if (!DH4399.hideBound && typeof gamebox.onHide === 'function') {
                    gamebox.onHide(function () { DH4399.push({ seq: 0, event: 'hide' }); });
                    DH4399.hideBound = true;
                }
            }
        } catch (e) { }
        return (DH4399.showBound ? 1 : 0) + (DH4399.hideBound ? 1 : 0);
    }
};

mergeInto(LibraryManager.library, MiniGame4399JsLib);
