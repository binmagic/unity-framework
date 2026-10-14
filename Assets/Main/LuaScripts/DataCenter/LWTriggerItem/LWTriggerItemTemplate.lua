---
--- lw_trigger_item 一行
--- 从 LastZ 精简：不依赖 3D TriggerEnum / 跑酷效果实现
---@class DataCenter.LWTriggerItem.LWTriggerItemTemplate
local LWTriggerItemTemplate = BaseClass("LWTriggerItemTemplate")

local Const = require "Game.STG.Const"
local TYPE_THREE_CHOICES = Const.LwTriggerItemType.ThreeChoices

local function __init(self)
end

local function __delete(self)
    self.contact_sound = nil
    self.paraArray = nil
end

local function InitData(self, row)
    if row == nil then
        return
    end

    self.id = tonumber(row:getValue("id")) or 0
    self.type = tonumber(row:getValue("type")) or 0
    self.para = row:getValue("para")
    self.desc = row:getValue("desc")
    self.text = row:getValue("text")
    self.icon = row:getValue("icon")
    self.effect = row:getValue("effect")
    self.dead_effect = row:getValue("dead_effect")
    self.prefab_path = row:getValue("prefab_path")
    self.size = tonumber(row:getValue("size")) or 1
    self.rotationY = tonumber(row:getValue("rotation")) or 0
    self.isWeapon = (tonumber(row:getValue("is_weapon")) or 0) == 1

    local loc = row:getValue("location") or ""
    local locParts = string.split(loc, "|")
    self.offsetX = tonumber(locParts[1]) or 0
    self.offsetY = tonumber(locParts[2]) or 0

    if self.type == TYPE_THREE_CHOICES and self.para ~= nil and self.para ~= "" then
        local arr = {}
        for _, token in ipairs(string.split(self.para, "|")) do
            local n = tonumber(token)
            if n ~= nil then
                table.insert(arr, n)
            end
        end
        self.paraArray = arr
    end
end

LWTriggerItemTemplate.__init = __init
LWTriggerItemTemplate.__delete = __delete
LWTriggerItemTemplate.InitData = InitData

return LWTriggerItemTemplate
