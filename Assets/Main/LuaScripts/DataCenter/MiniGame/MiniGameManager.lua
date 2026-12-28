--[[
-- [INPUT]: 依赖 Framework.Common.BaseClass、全局 EventManager/EventId/PostEventLog/LocalController/TableName
--          （Global.lua 加载）、rapidjson、CS.GameEntry.Sdk 的 SendDataToNative/GetDataFromNative
--          （MG_* 命令串，services_design §3）、配置表 minigame_ad_config（services_design §6）
-- [OUTPUT]: 对外提供 MiniGameManager 类：统一服务层唯一 Lua 入口。Init 订阅 SDK_MiniGameService 并广播
--          "MiniGameServiceHandle"；同时订阅 SDK_MiniGameLifecycle（平台 gamebox.onShow/onHide / sdkMissing）
--          并广播 "MiniGameLifecycleHandle"、缓存 IsInBackground；广告薄封装（AdRewardPrepare/AdRewardShow/
--          AdBanner*/AdInterstitialShow，reqId 自增 + pending 回调表）；同步读 GetCaps/IsAdRewardReady/GetLastResult；
--          配置读取 GetAdConfig/GetAdUnitId/IsAdEnabled（caps × minigame_ad_config 双重判定）;
--          RequestRewardAd 一站式编排（启用检查→未就绪先 prepare→show→ended==true 埋点 ad_reward_grant→回调）；
--          GetAdErrorDesc 错误码→通用降级文案（业务侧不再各自维护映射）
-- [POS]: DataCenter 模块的小游戏统一服务层管理器（D11：本期只接广告；云存档/排行榜/成就预留），
--        注册于 DataCenter.Managers（懒加载单例）；GameMain.Start 点火 Init（启动即订阅，先于任何服务调用）
-- [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md；命令/键/payload 契约与 Docs/minigame_services_design.md §3 一致；
--        生命周期 payload 契约 {platform, event, pause} 与 C# MiniGameLifecycleDispatcher 一致（改契约两边同改）
--]]

---@class MiniGameManager
local MiniGameManager = BaseClass("MiniGameManager")

local Sdk = CS.GameEntry.Sdk
local rapidjson = require "rapidjson"

local function __init(self)
    self.isInit = false
    self.reqIdSeq = 0
    self.pending = {}       -- reqId → callback(payload)（可选，事件广播恒发）
    self.caps = nil         -- MG_CAPS 解析缓存
    self.adConfigCache = {} -- adType → {unitId, enabled} | false（查无此行）
    self.serviceHandler = nil
    self.lifecycleHandler = nil
    self.isInBackground = false -- 最近一次平台生命周期状态（hide=true）
end

local function __delete(self)
    if self.isInit and self.serviceHandler then
        EventManager:GetInstance():RemoveListener(EventId.SDK_MiniGameService, self.serviceHandler)
    end
    if self.isInit and self.lifecycleHandler then
        EventManager:GetInstance():RemoveListener(EventId.SDK_MiniGameLifecycle, self.lifecycleHandler)
    end
    self.isInit = nil
    self.reqIdSeq = nil
    self.pending = nil
    self.caps = nil
    self.adConfigCache = nil
    self.serviceHandler = nil
    self.lifecycleHandler = nil
    self.isInBackground = nil
end

--- 启动即订阅（GameMain.Start 调，先于任何服务调用；幂等）
local function Init(self)
    if self.isInit then return end
    self.isInit = true

    self.serviceHandler = function(payloadJson)
        self:OnServiceEvent(payloadJson)
    end
    EventManager:GetInstance():AddListener(EventId.SDK_MiniGameService, self.serviceHandler)

    -- 平台生命周期（gamebox.onShow/onHide / sdkMissing），C# 侧 MiniGameLifecycleDispatcher 已
    -- 转发到 ApplicationLaunch 的前后台链路，这里只做业务广播，不再重复驱动 pause
    self.lifecycleHandler = function(payloadJson)
        self:OnLifecycleEvent(payloadJson)
    end
    EventManager:GetInstance():AddListener(EventId.SDK_MiniGameLifecycle, self.lifecycleHandler)

    self:RefreshCaps()
    Logger.Log("[MiniGameManager] Init, caps = " .. tostring(Sdk:GetDataFromNative("MG_CAPS", "")))
end

--- 平台生命周期回传入口：payload {platform, event, pause} → 缓存状态 + 广播 "MiniGameLifecycleHandle"
--- event 取值：show / hide / sdkMissing（sdkMissing 时 pause 恒为 false，仅表示 SDK 未注入）
local function OnLifecycleEvent(self, payloadJson)
    if type(payloadJson) ~= "string" or payloadJson == "" then return end
    local ok, payload = pcall(rapidjson.decode, payloadJson)
    if not ok or type(payload) ~= "table" then
        Logger.LogError("[MiniGameManager] OnLifecycleEvent 解析失败: " .. tostring(payloadJson))
        return
    end

    local evt = payload.event
    if evt ~= "show" and evt ~= "hide" and evt ~= "sdkMissing" then
        Logger.LogError("[MiniGameManager] 未知生命周期事件: " .. tostring(evt))
        return
    end

    if evt == "sdkMissing" then
        -- 致命：SDK 未注入，登录/支付/上报均不可用。业务侧应据此阻断而非静默降级
        Logger.LogError("[MiniGameManager] 平台 SDK 缺失: " .. tostring(payload.platform))
    else
        self.isInBackground = (evt == "hide")
    end

    EventManager:GetInstance():Broadcast("MiniGameLifecycleHandle", payload)
end

--- 最近一次平台生命周期是否为后台（hide）；未收到过事件时为 false
local function IsInBackground(self)
    return self.isInBackground == true
end

--- C# 回传事件入口：payload JSON → pending 回调 + 广播 "MiniGameServiceHandle"（UI 订阅此消息）
local function OnServiceEvent(self, payloadJson)
    if type(payloadJson) ~= "string" or payloadJson == "" then return end
    local ok, payload = pcall(rapidjson.decode, payloadJson)
    if not ok or type(payload) ~= "table" then
        Logger.LogError("[MiniGameManager] OnServiceEvent 解析失败: " .. tostring(payloadJson))
        return
    end

    local reqId = payload.reqId
    if reqId and reqId ~= "" and self.pending[reqId] then
        local cb = self.pending[reqId]
        self.pending[reqId] = nil
        local cbOk, cbErr = pcall(cb, payload)
        if not cbOk then
            Logger.LogError("[MiniGameManager] pending 回调异常: " .. tostring(cbErr))
        end
    end

    -- 主动事件（reqId=""，如 rewardLoad/rewardError）也走广播，UI 按 service+action 分发
    EventManager:GetInstance():Broadcast("MiniGameServiceHandle", payload)
end

-- ================= 同步读 =================

local function RefreshCaps(self)
    local json = Sdk:GetDataFromNative("MG_CAPS", "")
    if json and json ~= "" then
        local ok, t = pcall(rapidjson.decode, json)
        if ok and type(t) == "table" then
            self.caps = t
        end
    end
    return self.caps
end

--- 能力表（启动缓存；UI 按 caps 显隐，绝不按平台名分支）
local function GetCaps(self)
    return self.caps or self:RefreshCaps()
end

--- 激励视频是否就绪（"1"/"0"/""=未 prepare）
local function IsAdRewardReady(self, unitId)
    return Sdk:GetDataFromNative("MG_AD_REWARD_READY:" .. tostring(unitId), "") == "1"
end

--- 读某请求最近一次结果（双通道兜底，D9）；无结果返回 nil
local function GetLastResult(self, reqId)
    local json = Sdk:GetDataFromNative("MG_LAST_RESULT:" .. tostring(reqId), "")
    if json and json ~= "" then
        local ok, t = pcall(rapidjson.decode, json)
        if ok then return t end
    end
    return nil
end

-- ================= 广告配置读取（minigame_ad_config × caps 双重判定） =================

--- 当前平台的某类广告配置行：{unitId, enabled}；查无返回 nil（结果缓存，false=查无）
local function GetAdConfig(self, adType)
    local cached = self.adConfigCache[adType]
    if cached ~= nil then
        if cached == false then return nil end
        return cached
    end
    local caps = self:GetCaps()
    local platform = caps and caps.platform or ""
    local found = nil
    LocalController:instance():visitTable(TableName.MiniGameAdConfig, function(id, line)
        if line.platform == platform and line.ad_type == adType then
            found = { unitId = line.unit_id or "", enabled = (line.enabled == 1) }
            return true -- 命中即停
        end
    end)
    self.adConfigCache[adType] = found or false
    return found
end

--- 当前平台某类广告的 unitId（未配置返回 ""；禁止业务硬编码广告位 id）
local function GetAdUnitId(self, adType)
    local cfg = self:GetAdConfig(adType)
    return cfg and cfg.unitId or ""
end

--- 广告是否可用：caps 能力开 && 配置行 enabled && unitId 非空（UI 显隐与降级提示的唯一依据）
local function IsAdEnabled(self, adType)
    local caps = self:GetCaps()
    if not caps or not caps.ad or caps.ad[adType] ~= true then return false end
    local cfg = self:GetAdConfig(adType)
    return cfg ~= nil and cfg.enabled and cfg.unitId ~= ""
end

--- 错误码 → 通用降级文案（IAdService 错误码 0~9；0=成功返回 nil，业务只判 errCode==0 且 ended==true 发奖）
local AD_ERROR_DESC = {
    [1] = "广告未开通",
    [2] = "请先登录",
    [3] = "网络异常，请稍后再试",
    [4] = "需要看完视频才能获得奖励",
    [5] = "暂无广告库存，请稍后再试",
    [6] = "操作过于频繁，请稍后再试",
    [7] = "广告位未配置，请稍后再试",
    [8] = "服务异常，请稍后再试",
}
local function GetAdErrorDesc(self, errCode)
    if errCode == 0 then return nil end
    return AD_ERROR_DESC[errCode] or "广告播放失败，请稍后再试"
end

--- 一站式激励视频：启用检查 → 未就绪先 prepare → show → ended==true 埋点 → callback(payload)
--- callback 收统一 payload {errCode, data:{ended,...}}；未启用时合成 errCode=1(UNSUPPORTED)/7(CONFIG)，
--- 业务只判 errCode==0 且 data.ended==true 才发奖（D6）。sceneTag 透传回，用于「哪个场景发的奖」。
local function RequestRewardAd(self, adType, sceneTag, callback)
    local caps = self:GetCaps()
    if not caps or not caps.ad or caps.ad[adType] ~= true then
        if callback then
            callback({ service = "ad", action = "rewardShow", reqId = "", errCode = 1, data = {} })
        end
        return nil
    end
    local cfg = self:GetAdConfig(adType)
    if not cfg or not cfg.enabled or cfg.unitId == "" then
        if callback then
            callback({ service = "ad", action = "rewardShow", reqId = "", errCode = 7, data = {} })
        end
        return nil
    end

    local unitId = cfg.unitId
    local function doShow()
        return self:AdRewardShow(unitId, sceneTag, function(payload)
            if payload.errCode == 0 and payload.data and payload.data.ended == true then
                -- 发奖埋点（一期客户端发奖+埋点；T5 切服务端权威发奖 /mg/ad/grant）
                PostEventLog.Record("ad_reward_grant", unitId, sceneTag or "")
            end
            if callback then callback(payload) end
        end)
    end

    if self:IsAdRewardReady(unitId) then
        return doShow()
    end
    return self:AdRewardPrepare(unitId, function(payload)
        if payload.errCode == 0 and payload.data and payload.data.ready == true then
            doShow()
        elseif callback then
            callback(payload) -- prepare 失败（NO_FILL/NETWORK/...）原样上抛，不自动重试（官方纪律）
        end
    end)
end

-- ================= 广告薄封装（异步命令，结果经事件回传） =================

local function NextReqId(self)
    self.reqIdSeq = self.reqIdSeq + 1
    return "mg_" .. self.reqIdSeq
end

local function SendAdCommand(self, cmd, args, callback)
    args = args or {}
    local reqId = self:NextReqId()
    args.reqId = reqId
    if callback then
        self.pending[reqId] = callback
    end
    Sdk:SendDataToNative(cmd, rapidjson.encode(args))
    return reqId
end

--- 激励视频：创建+加载（幂等）。callback(payload)：payload.data.ready
local function AdRewardPrepare(self, unitId, callback)
    return self:SendAdCommand("MG_AD_REWARD_PREPARE", { unitId = unitId }, callback)
end

--- 激励视频：展示。callback(payload)：payload.data.ended==true 才发奖（D6）；sceneTag 透传回
local function AdRewardShow(self, unitId, sceneTag, callback)
    return self:SendAdCommand("MG_AD_REWARD_SHOW", { unitId = unitId, sceneTag = sceneTag or "" }, callback)
end

--- Banner：创建（style 屏幕坐标）。callback(payload)：payload.data.adId
local function AdBannerCreate(self, unitId, style, callback)
    return self:SendAdCommand("MG_AD_BANNER_CREATE", { unitId = unitId, style = style }, callback)
end

local function AdBannerShow(self, adId, callback)
    return self:SendAdCommand("MG_AD_BANNER_SHOW", { adId = adId }, callback)
end

local function AdBannerHide(self, adId, callback)
    return self:SendAdCommand("MG_AD_BANNER_HIDE", { adId = adId }, callback)
end

local function AdBannerDestroy(self, adId, callback)
    return self:SendAdCommand("MG_AD_BANNER_DESTROY", { adId = adId }, callback)
end

--- 插屏：一次性展示。callback(payload)：payload.data.closed
local function AdInterstitialShow(self, unitId, callback)
    return self:SendAdCommand("MG_AD_INTERSTITIAL_SHOW", { unitId = unitId }, callback)
end

MiniGameManager.__init = __init
MiniGameManager.__delete = __delete
MiniGameManager.Init = Init
MiniGameManager.OnServiceEvent = OnServiceEvent
MiniGameManager.OnLifecycleEvent = OnLifecycleEvent
MiniGameManager.IsInBackground = IsInBackground
MiniGameManager.RefreshCaps = RefreshCaps
MiniGameManager.GetCaps = GetCaps
MiniGameManager.IsAdRewardReady = IsAdRewardReady
MiniGameManager.GetLastResult = GetLastResult
MiniGameManager.GetAdConfig = GetAdConfig
MiniGameManager.GetAdUnitId = GetAdUnitId
MiniGameManager.IsAdEnabled = IsAdEnabled
MiniGameManager.GetAdErrorDesc = GetAdErrorDesc
MiniGameManager.RequestRewardAd = RequestRewardAd
MiniGameManager.NextReqId = NextReqId
MiniGameManager.SendAdCommand = SendAdCommand
MiniGameManager.AdRewardPrepare = AdRewardPrepare
MiniGameManager.AdRewardShow = AdRewardShow
MiniGameManager.AdBannerCreate = AdBannerCreate
MiniGameManager.AdBannerShow = AdBannerShow
MiniGameManager.AdBannerHide = AdBannerHide
MiniGameManager.AdBannerDestroy = AdBannerDestroy
MiniGameManager.AdInterstitialShow = AdInterstitialShow

return MiniGameManager