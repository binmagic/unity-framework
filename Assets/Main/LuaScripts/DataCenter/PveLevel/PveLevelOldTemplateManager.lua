---
--- aps_pve_level_old 配置管理
---@class PveLevelOldTemplateManager
local PveLevelOldTemplateManager = BaseClass("PveLevelOldTemplateManager")
local PveLevelOldTemplate = require "DataCenter.PveLevel.PveLevelOldTemplate"

local function __init(self)
    self.templateDict = createtable(0, 64)
    self.allList = nil
    self.mainList = nil
end

local function __delete(self)
    self.templateDict = nil
    self.allList = nil
    self.mainList = nil
end

---@return DataCenter.PveLevel.PveLevelOldTemplate
local function GetTemplate(self, id)
    id = tonumber(id)
    if id == nil then
        return nil
    end
    if self.templateDict[id] then
        return self.templateDict[id]
    end

    local lineData = LocalController:instance():getLine(TableName.PVELevelOld, id)
    if lineData == nil then
        Logger.LogError("aps_pve_level_old GetTemplate lineData is nil id:" .. tostring(id))
        return nil
    end

    local template = PveLevelOldTemplate.New()
    template:InitData(lineData)
    self.templateDict[id] = template
    return template
end

--- 全部关卡，按 order 升序，order 相同再按 id
local function GetAllLevels(self)
    if self.allList ~= nil then
        return self.allList
    end

    local list = {}
    LocalController:instance():visitTable(TableName.PVELevelOld, function(id, lineData)
        local template = self.templateDict[id]
        if template == nil then
            template = PveLevelOldTemplate.New()
            template:InitData(lineData)
            self.templateDict[id] = template
        end
        table.insert(list, template)
    end)

    table.sort(list, function(a, b)
        if a.order == b.order then
            return a.id < b.id
        end
        return a.order < b.order
    end)

    self.allList = list
    return list
end

--- 跑酷主线（play_type=1000），按 id 升序。选关用这个，不要 GetAllLevels（全表 4000+ 行）
local MAIN_PLAY_TYPE = 1000

local function GetMainLevels(self)
    if self.mainList ~= nil then
        return self.mainList
    end
    local list = {}
    LocalController:instance():visitTable(TableName.PVELevelOld, function(id, lineData)
        local playType = tonumber(lineData:getValue("play_type")) or 0
        if playType ~= MAIN_PLAY_TYPE then
            return
        end
        local template = self.templateDict[id]
        if template == nil then
            template = PveLevelOldTemplate.New()
            template:InitData(lineData)
            self.templateDict[id] = template
        end
        table.insert(list, template)
    end)
    table.sort(list, function(a, b) return a.id < b.id end)
    self.mainList = list
    return list
end

local function GetDefaultLevelId(self)
    local list = self:GetMainLevels()
    if #list > 0 then
        return list[1].id
    end
    return 1001
end

PveLevelOldTemplateManager.__init = __init
PveLevelOldTemplateManager.__delete = __delete
PveLevelOldTemplateManager.GetTemplate = GetTemplate
PveLevelOldTemplateManager.GetAllLevels = GetAllLevels
PveLevelOldTemplateManager.GetMainLevels = GetMainLevels
PveLevelOldTemplateManager.GetDefaultLevelId = GetDefaultLevelId

return PveLevelOldTemplateManager
