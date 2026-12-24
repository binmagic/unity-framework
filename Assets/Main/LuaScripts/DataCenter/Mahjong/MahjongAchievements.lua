--[[
-- 麻将成就系统（全 Lua 化，对齐原项目 Achievement / AchievementsController）
-- 存档 key 沿用原 C# 命名：achievement_count_<key> / achievement_stage_<key>
-- 事件源：MahjongGame 在洗牌 / 提示 / 配对 / 通关时调用 OnEvent
-- 奖励：+1 洗牌 + +1 提示（对应原 RewardsPU_shuffle1_hint1）；领取后计数清零、阶段 +1，可重复达成
--]]
local PP = CS.UnityEngine.PlayerPrefs

local MahjongAchievements = {}
MahjongAchievements.__index = MahjongAchievements

local DEFS = {
    { key = "useshuffle", title = "Use 1 Shuffle", target = 1, event = "shuffle" },
    { key = "matchsprite_Tile Simple Bamboo 5", title = "Match 5 Bamboo 5",
      target = 5, event = "match", spriteId = 5 },
    { key = "winlevels", title = "Win 5 Levels", target = 5, event = "win" },
    { key = "usehint", title = "Use 5 Hints", target = 5, event = "hint" },
}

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
    for _, def in ipairs(DEFS) do
        self.counts[def.key] = PP.GetInt(countKey(def.key), 0)
        self.stages[def.key] = PP.GetInt(stageKey(def.key), 0)
    end
end

--- 返回成就列表（供 AchievementsView 渲染）
function MahjongAchievements:GetList()
    local out = {}
    for _, def in ipairs(DEFS) do
        local cur = self.counts[def.key] or 0
        out[#out + 1] = {
            key = def.key,
            title = def.title,
            current = cur,
            target = def.target,
            achieved = cur >= def.target,
            stage = self.stages[def.key] or 0,
            spriteId = def.spriteId,
            iconPath = def.spriteId and "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Bamboo 5.png" or nil,
        }
    end
    return out
end

--- 通知成就进度事件；payload 用于 match 事件传 spriteId
function MahjongAchievements:OnEvent(eventName, payload)
    local changed = false
    for _, def in ipairs(DEFS) do
        if def.event == eventName then
            local hit = true
            if def.spriteId then hit = (payload == def.spriteId) end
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
    for _, def in ipairs(DEFS) do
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
