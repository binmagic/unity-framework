---
--- lw_trigger_item 配置管理
---@class LWTriggerItemTemplateManager
local LWTriggerItemTemplateManager = BaseClass("LWTriggerItemTemplateManager")
local LWTriggerItemTemplate = require "DataCenter.LWTriggerItem.LWTriggerItemTemplate"

local function __init(self)
    self.templateDict = createtable(0, 100)
end

local function __delete(self)
    self.templateDict = nil
end

---@return DataCenter.LWTriggerItem.LWTriggerItemTemplate
local function GetTemplate(self, id)
    id = tonumber(id)
    if id == nil then
        return nil
    end
    if self.templateDict[id] then
        return self.templateDict[id]
    end

    local lineData = LocalController:instance():getLine(TableName.LW_Trigger_Item, id)
    if lineData == nil then
        Logger.LogError("lw_trigger_item GetTemplate lineData is nil id:" .. tostring(id))
        return nil
    end

    local template = LWTriggerItemTemplate.New()
    template:InitData(lineData)
    self.templateDict[id] = template
    return template
end

LWTriggerItemTemplateManager.__init = __init
LWTriggerItemTemplateManager.__delete = __delete
LWTriggerItemTemplateManager.GetTemplate = GetTemplate

return LWTriggerItemTemplateManager
