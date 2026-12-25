--[[
-- [INPUT]: 依赖 Framework.Common.BaseClass、全局 EventManager/EventId（Global.lua 加载）、rapidjson、
--          CS.GameEntry.Sdk 的 SendDataToNative/GetDataFromNative（MG_* 命令串，services_design §3）
-- [OUTPUT]: 对外提供 MiniGameManager 类：统一服务层唯一 Lua 入口。Init 订阅 SDK_MiniGameService 并广播
--          "MiniGameServiceHandle"；广告薄封装（AdRewardPrepare/AdRewardShow/AdBanner*/AdInterstitialShow，
--          reqId 自增 + pending 回调表）；同步读 GetCaps/IsAdRewardReady/GetLastResult
-- [POS]: DataCenter 模块的小游戏统一服务层管理器（D11：本期只接广告；云存档/排行榜/成就预留），
--        注册于 DataCenter.Managers（懒加载单例）；GameMain.Start 点火 Init（启动即订阅，先于任何服务调用）
-- [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md；命令/键/payload 契约与 Docs/minigame_services_design.md §3 一致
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
    self.serviceHandler = nil
end

local function __delete(self)
    if self.isInit and self.serviceHandler then
        EventManager:GetInstance():RemoveListener(EventId.SDK_MiniGameService, self.serviceHandler)
    end
    self.isInit = nil
    self.reqIdSeq = nil
    self.pending = nil
    self.caps = nil
    self.serviceHandler = nil
end

--- 启动即订阅（GameMain.Start 调，先于任何服务调用；幂等）
local function Init(self)
    if self.isInit then return end
    self.isInit = true

    self.serviceHandler = function(payloadJson)
        self:OnServiceEvent(payloadJson)
    end
    EventManager:GetInstance():AddListener(EventId.SDK_MiniGameService, self.serviceHandler)

    self:RefreshCaps()
    Logger.Log("[MiniGameManager] Init, caps = " .. tostring(Sdk:GetDataFromNative("MG_CAPS", "")))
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
MiniGameManager.RefreshCaps = RefreshCaps
MiniGameManager.GetCaps = GetCaps
MiniGameManager.IsAdRewardReady = IsAdRewardReady
MiniGameManager.GetLastResult = GetLastResult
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