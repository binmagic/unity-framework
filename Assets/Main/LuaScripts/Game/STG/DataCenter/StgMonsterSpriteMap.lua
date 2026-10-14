---
--- barrel monsterId → 2D 贴图
--- 不使用 barrel_monster_base.asset（3D prefab 路径）
---@class Game.STG.DataCenter.StgMonsterSpriteMap
local StgMonsterSpriteMap = {}

local Const = require "Game.STG.Const"

local RES_DIR = "Assets/Main/Sprites/PlaneBattle/"

local SPRITE = {
    enemy1 = "PlaneBattle_enemy1",
    enemy2 = "PlaneBattle_enemy2",
    boss   = "PlaneBattle_boss",
}

local SIZE = {
    enemy1 = { w = 85,  h = 29 },
    enemy2 = { w = 60,  h = 121 },
    boss   = { w = 180, h = 134 },
}

--- @return string key  enemy1 | enemy2 | boss
local function PickKey(metaId)
    local mgr = DataCenter.PveMonsterTemplateManager
    if mgr == nil then
        return "enemy1"
    end
    local template = mgr:GetTemplate(metaId)
    if template == nil then
        return "enemy1"
    end
    if (tonumber(template.is_boss) or 0) == 1
        or tonumber(template.monster_type) == Const.MonsterType.Boss then
        return "boss"
    end
    if tonumber(template.monster_type) == Const.MonsterType.Elite then
        return "enemy2"
    end
    return "enemy1"
end

--- @return string spriteName 不含目录和后缀
function StgMonsterSpriteMap.GetSpriteName(metaId)
    if metaId == 8001 then return SPRITE.enemy1 end
    if metaId == 8002 then return SPRITE.enemy2 end
    if metaId == 9001 then return SPRITE.boss end
    return SPRITE[PickKey(metaId)]
end

function StgMonsterSpriteMap.GetSpritePath(metaId)
    return RES_DIR .. StgMonsterSpriteMap.GetSpriteName(metaId) .. ".png"
end

function StgMonsterSpriteMap.GetSize(metaId)
    local key
    if metaId == 8001 then key = "enemy1"
    elseif metaId == 8002 then key = "enemy2"
    elseif metaId == 9001 then key = "boss"
    else key = PickKey(metaId) end
    local s = SIZE[key]
    return s.w, s.h
end

return StgMonsterSpriteMap
