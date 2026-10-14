---
--- aps_pve_level_old 一行（STG 读表层只需的列）
---@class DataCenter.PveLevel.PveLevelOldTemplate
local PveLevelOldTemplate = BaseClass("PveLevelOldTemplate")

local function splitIds(raw)
    local result = {}
    if raw == nil or raw == "" then
        return result
    end
    for _, token in ipairs(string.split(tostring(raw), "|")) do
        local n = tonumber(token)
        if n ~= nil then
            table.insert(result, n)
        end
    end
    return result
end

local function __init(self)
end

local function __delete(self)
    self.farm_monster = nil
    self.battle_monster = nil
end

local function InitData(self, row)
    if row == nil then
        return
    end

    self.id = tonumber(row:getValue("id")) or 0
    self.name = row:getValue("name")
    self.desc = row:getValue("desc")
    self.order = tonumber(row:getValue("order")) or 0
    self.stage_icon = row:getValue("stage_icon")
    self.bgm = row:getValue("bgm")
    self.win_condition = row:getValue("win_condition")
    self.birth_point = row:getValue("birth_point")
    self.boss_line = tonumber(row:getValue("boss_line")) or 0
    self.play_type = tonumber(row:getValue("play_type")) or 0
    self.type = tonumber(row:getValue("type")) or 0
    self.farm_monster = splitIds(row:getValue("farm_monster"))
    self.battle_monster = splitIds(row:getValue("battle_monster"))
end

PveLevelOldTemplate.__init = __init
PveLevelOldTemplate.__delete = __delete
PveLevelOldTemplate.InitData = InitData

return PveLevelOldTemplate
