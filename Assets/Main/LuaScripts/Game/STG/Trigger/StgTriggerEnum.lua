---
--- STG 触发效果枚举与执行
--- 优先查 lw_trigger_item；查不到再走样例 JSON 的本地 EffectTable
---@class StgTriggerEnum
local TriggerEnum = {}

local Const = require "Game.STG.Const"

TriggerEnum.Type = Const.TriggerType

--- 效果表：effectId -> { type, para, text, icon }
--- 样例关卡 JSON（eff_plus2 / 20001）兜底，正式关走 lw_trigger_item
TriggerEnum.EffectTable = {
    ["eff_zero"]   = { type = TriggerEnum.Type.AddWingman,      para = 0,  text = "+0" },
    ["eff_plus1"]  = { type = TriggerEnum.Type.AddWingman,      para = 1,  text = "+1" },
    ["eff_plus2"]  = { type = TriggerEnum.Type.AddWingman,      para = 2,  text = "+2" },
    ["eff_plus5"]  = { type = TriggerEnum.Type.AddWingman,      para = 5,  text = "+5" },
    ["eff_double"] = { type = TriggerEnum.Type.MultiplyWingman, para = 2, text = "×2" },
    ["eff_weapon"] = { type = TriggerEnum.Type.UpgradeWeapon, para = 1, text = "武器升级" },
    ["eff_repair"] = { type = TriggerEnum.Type.RepairHull, para = 1, text = "护盾 +1" },
    ["eff_minus1"] = { type = TriggerEnum.Type.RemoveWingman,   para = 1,  text = "-1" },
    ["eff_minus2"] = { type = TriggerEnum.Type.RemoveWingman,   para = 2,  text = "-2" },
    ["eff_haste"]  = { type = TriggerEnum.Type.TimedHaste,      para = 5,  text = "速射 +60%", icon = "haste" },
    ["eff_freeze"] = { type = TriggerEnum.Type.FreezeEnemy,      para = 3,  text = "冻结敌机", icon = "freeze" },
    ["eff_pierce"] = { type = TriggerEnum.Type.SetWeaponMode, para = "pierce", text = "穿透弹" },
    ["eff_homing"] = { type = TriggerEnum.Type.SetWeaponMode, para = "homing", text = "追踪弹" },
    ["eff_primary_boost"] = { type = TriggerEnum.Type.UpgradePrimary, para = 1.2, text = "主炮强化", icon = "primary" },
    ["eff_secondary_boost"] = { type = TriggerEnum.Type.UpgradeSecondary, para = 1.25, text = "副武器强化", icon = "secondary" },
    ["eff_skill_boost"] = { type = TriggerEnum.Type.UpgradeHeroSkill, para = 0.8, text = "英雄技能强化", icon = "skill" },
    ["eff_route_mass"] = { type = TriggerEnum.Type.SetRouteChoice, para = "mass", text = "编队翻倍路线" },
    ["eff_route_pierce"] = { type = TriggerEnum.Type.SetRouteChoice, para = "pierce", text = "穿透路线" },
    ["eff_route_homing"] = { type = TriggerEnum.Type.SetRouteChoice, para = "homing", text = "追踪路线" },

    ["20001"] = { type = TriggerEnum.Type.AddWingman, para = 2, text = "+2" },
    ["20002"] = { type = TriggerEnum.Type.AddWingman, para = 1, text = "+1" },
    ["20003"] = { type = TriggerEnum.Type.RemoveWingman, para = 1, text = "-1" },
    ["20004"] = { type = TriggerEnum.Type.AddGold, para = 15, text = "+15金" },
    ["20005"] = { type = TriggerEnum.Type.AddGold, para = 25, text = "+25金" },
}

local function SplitPara(para)
    if para == nil or para == "" then
        return {}
    end
    local s = tostring(para):gsub('^"', ""):gsub('"$', "")
    return string.split(s, "|")
end

--- 把 lw_trigger_item 一行映射成 STG 可执行的 { type, para, text }
--- 未映射返回 nil（调用方打日志，不当败局）
local function MapLwItem(item)
    if item == nil then
        return nil
    end
    local Lw = Const.LwTriggerItemType
    local parts = SplitPara(item.para)
    local text = item.text
    if text == nil or text == "" then
        text = item.desc
    end

    if item.type == Lw.AddHero then
        local count = math.max(1, #parts)
        if count == 1 and (tonumber(parts[1]) == nil or parts[1] == "") then
            count = 1
        end
        return {
            type = TriggerEnum.Type.AddWingman,
            para = count,
            text = (text ~= nil and text ~= "") and text or ("+" .. tostring(count)),
        }
    end

    if item.type == Lw.RemoveHero then
        local n = tonumber(parts[1]) or 1
        return {
            type = TriggerEnum.Type.RemoveWingman,
            para = n,
            text = (text ~= nil and text ~= "") and text or ("-" .. tostring(n)),
        }
    end

    if item.type == Lw.GetGoods then
        local gold = tonumber(parts[2]) or tonumber(parts[1]) or 0
        return {
            type = TriggerEnum.Type.AddGold,
            para = gold,
            text = (text ~= nil and text ~= "") and text or ("+" .. tostring(gold) .. "金"),
        }
    end

    return nil
end

function TriggerEnum.Resolve(effectId)
    if effectId == nil or effectId == "" then
        return nil, "empty"
    end

    local localMeta = TriggerEnum.EffectTable[tostring(effectId)]
    if localMeta ~= nil then
        return localMeta, "local"
    end

    local numericId = tonumber(effectId)
    if numericId == nil then
        return nil, "missing"
    end

    local mgr = DataCenter.LWTriggerItemTemplateManager
    if mgr == nil then
        return nil, "missing"
    end
    local item = mgr:GetTemplate(numericId)
    if item == nil then
        return nil, "missing"
    end

    local mapped = MapLwItem(item)
    if mapped == nil then
        return nil, "unmapped", item
    end
    return mapped, "lw", item
end

--- 按 effectId 执行效果
--- @param effectId string|number
--- @param callbacks table { AddWingman=fn(n), RemoveWingman=fn(n), AddGold=fn(n), MultiplyWingman=fn(k) }
--- @return boolean 是否执行成功
function TriggerEnum.Execute(effectId, callbacks)
    callbacks = callbacks or {}
    local meta, reason, item = TriggerEnum.Resolve(effectId)
    if meta == nil then
        if reason == "unmapped" then
            Logger.Log('#STG# 触发效果未映射到 STG，已跳过 effectId=' .. tostring(effectId)
                .. ' lwType=' .. tostring(item and item.type))
            return false
        end
        Logger.Log('#STG# 触发效果不存在 effectId=' .. tostring(effectId))
        return false
    end

    local t = meta.type
    local p = meta.para or 0

    if t == TriggerEnum.Type.AddWingman and callbacks.AddWingman then
        callbacks.AddWingman(p)
    elseif t == TriggerEnum.Type.RemoveWingman and callbacks.RemoveWingman then
        callbacks.RemoveWingman(p)
    elseif t == TriggerEnum.Type.AddGold and callbacks.AddGold then
        callbacks.AddGold(p)
    elseif t == TriggerEnum.Type.MultiplyWingman and callbacks.MultiplyWingman then
        callbacks.MultiplyWingman(p)
    elseif t == TriggerEnum.Type.UpgradeWeapon and callbacks.UpgradeWeapon then
        callbacks.UpgradeWeapon(p)
    elseif t == TriggerEnum.Type.RepairHull and callbacks.RepairHull then
        callbacks.RepairHull(p)
    elseif t == TriggerEnum.Type.TimedHaste and callbacks.TimedHaste then
        callbacks.TimedHaste(p)
    elseif t == TriggerEnum.Type.FreezeEnemy and callbacks.FreezeEnemy then
        callbacks.FreezeEnemy(p)
    elseif t == TriggerEnum.Type.SetWeaponMode and callbacks.SetWeaponMode then
        callbacks.SetWeaponMode(p)
    elseif t == TriggerEnum.Type.SetRouteChoice and callbacks.SetRouteChoice then
        callbacks.SetRouteChoice(p)
    elseif t == TriggerEnum.Type.UpgradePrimary and callbacks.UpgradePrimary then
        callbacks.UpgradePrimary(p)
    elseif t == TriggerEnum.Type.UpgradeSecondary and callbacks.UpgradeSecondary then
        callbacks.UpgradeSecondary(p)
    elseif t == TriggerEnum.Type.UpgradeHeroSkill and callbacks.UpgradeHeroSkill then
        callbacks.UpgradeHeroSkill(p)
    else
        Logger.Log('#STG# 触发效果未处理 type=' .. tostring(t) .. ' effectId=' .. tostring(effectId))
        return false
    end

    Logger.Log('#STG# 执行触发效果 effectId=' .. tostring(effectId) .. ' type=' .. tostring(t) .. ' para=' .. tostring(p))
    return true
end

return TriggerEnum
