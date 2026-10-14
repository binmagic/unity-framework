---
--- stg_level_override 配置管理
---@class StgLevelOverrideTemplateManager
local StgLevelOverrideTemplateManager = BaseClass("StgLevelOverrideTemplateManager")
local StgLevelOverrideTemplate = require "DataCenter.PveLevel.StgLevelOverrideTemplate"

local function __init(self)
    self.templateDict = createtable(0, 16)
end

local function __delete(self)
    self.templateDict = nil
end

---@return DataCenter.PveLevel.StgLevelOverrideTemplate|nil
local function GetTemplate(self, id)
    id = tonumber(id)
    if id == nil then
        return nil
    end
    if self.templateDict[id] then
        return self.templateDict[id]
    end

    local lineData = LocalController:instance():getLine(TableName.STGLevelOverride, id)
    if lineData == nil then
        return nil
    end

    local template = StgLevelOverrideTemplate.New()
    template:InitData(lineData)
    self.templateDict[id] = template
    return template
end

local function ClearCache(self, id)
    if id == nil then
        self.templateDict = createtable(0, 16)
        return
    end
    self.templateDict[tonumber(id) or 0] = nil
end

StgLevelOverrideTemplateManager.__init = __init
StgLevelOverrideTemplateManager.__delete = __delete
StgLevelOverrideTemplateManager.GetTemplate = GetTemplate
StgLevelOverrideTemplateManager.ClearCache = ClearCache

return StgLevelOverrideTemplateManager
