---
--- lw_monster_born 读取与分类
---@class DataCenter.PveMonster.MonsterBornUtil
local MonsterBornUtil = {}

local Const = require "Game.STG.Const"
local BornType = Const.MonsterBornType
MonsterBornUtil.BornType = BornType

local Kind = {
    Monster     = "monster",
    Gate        = "gate",
    Bucket      = "bucket",
    Pickup      = "pickup",
    TriggerLine = "trigger_line",
    Unknown     = "unknown",
}
MonsterBornUtil.Kind = Kind

local TYPE_TO_KIND = {
    [BornType.SingleMonster]       = Kind.Monster,
    [BornType.BirthArea]           = Kind.TriggerLine,
    [BornType.BirthPoint]          = Kind.TriggerLine,
    [BornType.BirthRound]          = Kind.TriggerLine,
    [BornType.BuffTrigger]         = Kind.Pickup,
    [BornType.ResTrigger]          = Kind.Pickup,
    [BornType.Bucket]              = Kind.Bucket,
    [BornType.ArcheryTarget]       = Kind.Monster,
    [BornType.TargetBuffGate]      = Kind.Gate,
    [BornType.UpgradeableGate]     = Kind.Gate,
    [BornType.RollerGate]          = Kind.Gate,
    [BornType.BucketPercent]       = Kind.Bucket,
    [BornType.UpgradeableGate2]    = Kind.Gate,
    [BornType.ResBarrelQueue]      = Kind.Pickup,
    [BornType.UpgradeableDuetGate] = Kind.Gate,
}

local function ParseWeightList(raw)
    local list = {}
    if raw == nil or raw == "" then
        return list
    end
    for _, pair in ipairs(string.split(tostring(raw), ",")) do
        local inner = string.split(pair, "|")
        local id = tonumber(inner[1])
        local weight = tonumber(inner[2]) or 0
        if id ~= nil then
            table.insert(list, { id = id, weight = weight })
        end
    end
    return list
end

local function ParseCoord(raw)
    if raw == nil or raw == "" then
        return 0, 0
    end
    local parts = string.split(tostring(raw), ",")
    return tonumber(parts[1]) or 0, tonumber(parts[2]) or 0
end

--- 加权随机：权重按表内累计阈值（0-10000）理解，与 LastZ CreateFarmMonster 一致
function MonsterBornUtil.RollWeighted(list)
    if list == nil or #list == 0 then
        return nil
    end
    local r = math.random(0, 10000)
    for _, item in ipairs(list) do
        if item.weight >= r then
            return item.id
        end
    end
    return list[#list].id
end

function MonsterBornUtil.GetKind(bornType)
    return TYPE_TO_KIND[tonumber(bornType) or 0] or Kind.Unknown
end

---@return table|nil
function MonsterBornUtil.GetBorn(bornId)
    bornId = tonumber(bornId)
    if bornId == nil then
        return nil
    end

    local line = LocalController:instance():getLine(TableName.LW_Monster_Born, bornId)
    if line == nil then
        Logger.LogError("lw_monster_born 没有 id:" .. tostring(bornId))
        return nil
    end

    local bornType = tonumber(line:getValue("type")) or 0
    local x, y = ParseCoord(line:getValue("coord"))
    return {
        id = bornId,
        type = bornType,
        kind = MonsterBornUtil.GetKind(bornType),
        x = x,
        y = y,
        para = line:getValue("para") or "",
        para2 = line:getValue("para2") or "",
        monster = ParseWeightList(line:getValue("monster")),
        buff_item = ParseWeightList(line:getValue("buff_item")),
    }
end

return MonsterBornUtil
