---
--- stg_level_override 一行（STG 关卡表现覆盖：duration / 滚屏 / 秒数 / 背景）
---@class DataCenter.PveLevel.StgLevelOverrideTemplate
local StgLevelOverrideTemplate = BaseClass("StgLevelOverrideTemplate")

local function splitTimes(raw)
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
    self.event_times = nil
end

local function InitData(self, row)
    if row == nil then
        return
    end

    self.id = tonumber(row:getValue("id")) or 0
    self.duration = tonumber(row:getValue("duration")) or 0
    self.speed_z = tonumber(row:getValue("speed_z")) or 0
    self.speed_x = tonumber(row:getValue("speed_x")) or 0
    self.event_times = splitTimes(row:getValue("event_times"))
    self.background_json = row:getValue("background_json") or ""
end

StgLevelOverrideTemplate.__init = __init
StgLevelOverrideTemplate.__delete = __delete
StgLevelOverrideTemplate.InitData = InitData

return StgLevelOverrideTemplate
