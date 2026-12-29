--[[
-- 麻将成就系统（全 Lua 化，对齐原项目 Achievement / AchievementsController）
-- 成就定义来自 mahjong_achievement 配表（经 DataCenter.Mahjong.MahjongConfig 读取）
-- 存档 key 沿用原 C# 命名：achievement_count_<key> / achievement_stage_<key>
-- 事件源：MahjongGame 在洗牌 / 提示 / 配对 / 通关时调用 OnEvent
-- 奖励：+1 洗牌 + +1 提示（对应原 RewardsPU_shuffle1_hint1）；领取后计数清零、阶段 +1，可重复达成
--]]
local PP = CS.UnityEngine.PlayerPrefs
local Config = require "DataCenter.Mahjong.MahjongConfig"

local MahjongAchievements = {}
MahjongAchievements.__index = MahjongAchievements

-- 配表定义列表（按表主键升序）；表缺失时为空表，成就系统降级为「无成就」
local function Defs()
    return Config.GetAchievements()
end

local function countKey(key) return "achievement_count_" .. key end
local function stageKey(key) return "achievement_stage_" .. key end

local _instance = nil
function MahjongAchievements.GetInstance()
    if not _instance then
        _instance = setmetatable({ counts = {}, stages = {} }, MahjongAchievements)
        _instance:Load()
    end
    return _instance
end

function MahjongAchievements:Load()
    self.counts = {}
    self.stages = {}
    for _, def in ipairs(Defs()) do
        self.counts[def.key] = PP.GetInt(countKey(def.key), 0)
        self.stages[def.key] = PP.GetInt(stageKey(def.key), 0)
    end
end

--- 返回成就列表（供 AchievementsView 渲染）
function MahjongAchievements:GetList()
    local out = {}
    for _, def in ipairs(Defs()) do
        local cur = self.counts[def.key] or 0
        out[#out + 1] = {
            key = def.key,
            title = def.title,
            current = cur,
            target = def.target,
            achieved = cur >= def.target,
            stage = self.stages[def.key] or 0,
            spriteId = def.spriteId,
            -- 表中空串表示无图标；转回 nil，保持 View 侧 `if data.iconPath then` 的原有语义
            iconPath = (def.iconPath ~= nil and def.iconPath ~= "") and def.iconPath or nil,
        }
    end
    return out
end

--- 通知成就进度事件；payload 用于 match 事件传 spriteId
function MahjongAchievements:OnEvent(eventName, payload)
    local changed = false
    for _, def in ipairs(Defs()) do
        if def.event == eventName then
            local hit = true
            -- 配表中 sprite_id 为 0 表示不限图案
            if def.spriteId and def.spriteId > 0 then hit = (payload == def.spriteId) end
            if hit then
                local cur = self.counts[def.key] or 0
                if cur < def.target then
                    cur = math.min(cur + 1, def.target)
                    self.counts[def.key] = cur
                    PP.SetInt(countKey(def.key), cur)
                    changed = true
                end
            end
        end
    end
    if changed then PP.Save() end
    return changed
end

--- 领取奖励：需已达成；发放 +1 洗牌 + +1 提示，重置计数并递增阶段
function MahjongAchievements:ClaimReward(key, game)
    for _, def in ipairs(Defs()) do
        if def.key == key then
            local cur = self.counts[key] or 0
            if cur < def.target then return false end
            if game and game.GetData then
                local data = game:GetData()
                if data then
                    data:AddHint(1)
                    data:AddShuffle(1)
                    game:BroadcastHud()
                end
            end
            self.counts[key] = 0
            self.stages[key] = (self.stages[key] or 0) + 1
            PP.SetInt(countKey(key), 0)
            PP.SetInt(stageKey(key), self.stages[key])
            PP.Save()
            return true
        end
    end
    return false
end

return MahjongAchievements
