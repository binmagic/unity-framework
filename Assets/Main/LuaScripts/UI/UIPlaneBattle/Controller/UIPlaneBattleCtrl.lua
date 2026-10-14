---
--- 探险玩法 战斗 — Controller
--- 关卡数据读取、进度判定、结算
---@class UIPlaneBattleCtrl : UIBaseCtrl
local UIPlaneBattleCtrl = BaseClass("UIPlaneBattleCtrl", UIBaseCtrl)

local function DefaultLevelId()
    local mgr = DataCenter.PveLevelOldTemplateManager
    if mgr ~= nil then
        return mgr:GetDefaultLevelId()
    end
    return 1001
end

local function LocalizeName(nameId, fallbackId)
    local fallback = "第" .. tostring(fallbackId) .. "关"
    if nameId == nil or nameId == "" then
        return fallback
    end
    local ok, text = pcall(function()
        return Localization:GetString(tostring(nameId))
    end)
    if not ok or text == nil or text == "" or text == tostring(nameId) then
        return fallback
    end
    return text
end

--- 读取关卡元数据（aps_pve_level_old）
--- duration / base_wingman 在 old 表不存在，分别留空和 0（僚机数走英雄/存档）
function UIPlaneBattleCtrl:GetLevelMeta(levelId)
    levelId = tonumber(levelId) or DefaultLevelId()
    local template = DataCenter.PveLevelOldTemplateManager:GetTemplate(levelId)
    if template == nil then
        Logger.LogError('#PlaneBattle# 策划配置错误！关卡不存在！levelId:' .. tostring(levelId))
        return nil
    end

    return {
        id            = template.id,
        name          = LocalizeName(template.name, template.id),
        duration      = nil,
        boss_id       = nil,
        win_condition = template.win_condition,
        bg_asset      = nil,
        base_wingman  = 0,
        stage_icon    = template.stage_icon,
        bgm           = template.bgm,
        order         = template.order,
    }
end

--- 读取该关卡的出生点时间轴（PlaneSpawn_Config），按 time 升序排列
--- 返回 { { id, time, type, x, para, trigger_id }, ... }
function UIPlaneBattleCtrl:GetSpawnTimeline(levelId)
    levelId = tonumber(levelId) or DefaultLevelId()
    local result = {}

    LocalController:instance():visitTable(TableName.PlaneSpawn_Config, function(id, lineData)
        if tonumber(lineData:getValue("level_id")) == levelId then
            table.insert(result, {
                id         = lineData:getValue("id"),
                time       = lineData:getValue("time"),
                type       = lineData:getValue("type"),
                x          = lineData:getValue("x"),
                para       = lineData:getValue("para"),
                trigger_id = lineData:getValue("trigger_id"),
            })
        end
    end)

    table.sort(result, function(a, b) return a.time < b.time end)
    return result
end

--- 读取触发效果配置（PlaneTrigger_Config）
--- 返回 { id, type, para, icon } 或 nil
function UIPlaneBattleCtrl:GetTriggerMeta(triggerId)
    if triggerId == nil or triggerId == 0 then
        return nil
    end

    local line = LocalController:instance():getLine(TableName.PlaneTrigger_Config, triggerId)
    if line == nil then
        Logger.LogError('#PlaneBattle# 策划配置错误！触发效果不存在！triggerId:' .. tostring(triggerId))
        return nil
    end

    return {
        id   = line:getValue("id"),
        type = line:getValue("type"),
        para = line:getValue("para"),
        icon = line:getValue("icon"),
    }
end

--- 主线关卡列表（play_type=1000），按 id 升序
function UIPlaneBattleCtrl:GetAllLevels()
    local result = {}
    local list = DataCenter.PveLevelOldTemplateManager:GetMainLevels()
    for _, template in ipairs(list) do
        table.insert(result, {
            id           = template.id,
            name         = LocalizeName(template.name, template.id),
            base_wingman = 0,
            duration     = nil,
            order        = template.order,
        })
    end
    return result
end

--- 某关是否已解锁：id <= 当前进度关卡
function UIPlaneBattleCtrl:IsLevelUnlocked(levelId)
    levelId = tonumber(levelId) or 0
    local mgr = DataCenter.PlaneBattleDataManager
    if mgr == nil then
        return levelId == DefaultLevelId()
    end
    return levelId <= mgr:GetCurLevelId()
end

--- 当前应该进入的关卡ID。存档关卡不在 old 表时退回默认关。
function UIPlaneBattleCtrl:GetCurLevelId()
    local defaultId = DefaultLevelId()
    local mgr = DataCenter.PlaneBattleDataManager
    if mgr == nil then
        return defaultId
    end

    local levelId = tonumber(mgr:GetCurLevelId()) or defaultId
    if DataCenter.PveLevelOldTemplateManager:GetTemplate(levelId) == nil then
        Logger.Log('#PlaneBattle# 存档关卡levelId=' .. tostring(levelId) .. '在配置表里不存在，退回默认关卡' .. tostring(defaultId))
        return defaultId
    end

    return levelId
end

--- 通关结算：记录进度、发结算事件
function UIPlaneBattleCtrl:OnBattleWin(levelId, rewardGold)
    local mgr = DataCenter.PlaneBattleDataManager
    if mgr ~= nil then
        mgr:OnLevelPass(levelId, rewardGold)
    end
    EventManager:GetInstance():Broadcast(EventId.PlaneBattleWin, { levelId = levelId, rewardGold = rewardGold })
end

function UIPlaneBattleCtrl:OnBattleLose(levelId)
    EventManager:GetInstance():Broadcast(EventId.PlaneBattleLose, { levelId = levelId })
end

return UIPlaneBattleCtrl
