--[[
-- [INPUT]: 建筑配置 useType/params 与模拟层 battle/room/事件对象；battle 提供 monstersInRange/fire/talismanReach/floatText/rng/time
-- [OUTPUT]: 可用建筑功能注册表与 getFunction/cellDist；每个功能可选实现 init/tick/aura/onEvent/doorHp
-- [POS]: 房间建筑行为表，对应 H5 src/game/functions.js；PangMenRoom 通过 useType 查表委托
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenBuildingFunctions = {}

local function dist(ax, ay, bx, by)
    return math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by))
end

local functions = {}

functions.HuiFuLingLi = {
    tick = function(battle, b, params, dt)
        b.room:gain('ling', (params[1] or 0) * dt)
    end,
}

functions.HuiFuShenLi = {
    tick = function(battle, b, params, dt)
        b.room:gain('shen', (params[1] or 0) * dt)
    end,
}

functions.BaseHP = {
    doorHp = function(params)
        return params[1] or 1
    end,
}

functions.FireBullets = {
    init = function(battle, b)
        b.cooldown = 0
    end,
    tick = function(battle, b, params, dt)
        local count = params[1] or 1
        local atk = params[2] or 0
        local range = params[3] or 0
        local room = b.room
        if battle.time < (b.stunUntil or 0) then return end
        b.cooldown = (b.cooldown or 0) - dt
        if b.cooldown > 0 then return end
        local r = range * (1 + room.aura.rangePct / 100)
        local targets = battle:monstersInRange(b.cell, r)
        if #targets == 0 then return end
        b.cooldown = 1 / room:speedMulAt(b.cell)
        for i = 0, count - 1 do
            battle:fire(b, targets[i % #targets + 1], atk)
        end
    end,
}

functions.RepairTheDoor = {
    aura = function(battle, b, params, room)
        local pct = params[1] or 0
        local dur = params[2] or 0
        local cd = params[3] or 0
        if not room.repair or pct > room.repair.pct then
            room.repair = { pct = pct, dur = dur, cd = cd }
        end
    end,
}

functions.AttackDecelerate = {
    aura = function(battle, b, params, room)
        room.aura.attackDecel = math.max(room.aura.attackDecel, params[1] or 0)
    end,
}

functions.AddAttackRange = {
    aura = function(battle, b, params, room)
        room.aura.rangePct = math.max(room.aura.rangePct, params[1] or 0)
    end,
}

functions.AddAttackSpeed = {
    aura = function(battle, b, params, room)
        room.aura.speedCells[#room.aura.speedCells + 1] = {
            x = b.cell.x,
            y = b.cell.y,
            pct = params[1] or 0,
        }
    end,
}

functions.ChanceToStunDuringAttack = {
    onEvent = function(battle, b, params, ev)
        if ev.type ~= 'monsterSkillCast' then return false end
        if not battle:talismanReach(b, ev.monster) then return false end
        local chance = params[1] or 0
        local sec = params[2] or 0
        if not battle.rng:chance(chance) then return false end
        ev.monster:stun(sec)
        battle:floatText(ev.monster, '眩晕', '#9fd8ff')
        return true
    end,
}

functions.ProtectiveCover = {
    onEvent = function(battle, b, params, ev)
        if ev.type ~= 'doorHpChanged' then return false end
        local threshold = params[1] or 0
        local sec = params[2] or 0
        local door = ev.door
        if not door.alive or door.maxHp <= 0 then return false end
        if door.hp / door.maxHp * 100 >= threshold then return false end
        if not battle:talismanReach(b, { x = door.cell.x, y = door.cell.y }) then return false end
        door.shieldUntil = battle.time + sec
        battle:floatText({ x = door.cell.x, y = door.cell.y }, '护罩', '#ffe08a')
        return true
    end,
}

functions.EscapeImmobilization = {
    onEvent = function(battle, b, params, ev)
        if ev.type ~= 'monsterFlee' then return false end
        if not battle:talismanReach(b, ev.monster) then return false end
        ev.monster:immobilize(params[1] or 0)
        battle:floatText(ev.monster, '定身', '#c9a2ff')
        return true
    end,
}

functions.DirectDamage = {
    onEvent = function(battle, b, params, ev)
        if ev.type ~= 'monsterHpChanged' then return false end
        local threshold = params[1] or 0
        local pct = params[2] or 0
        local m = ev.monster
        if m.dead or m.maxHp <= 0 then return false end
        if m.hp / m.maxHp * 100 >= threshold then return false end
        if not battle:talismanReach(b, m) then return false end
        if b.data.fired then return false end
        b.data.fired = true
        battle:floatText(m, '飞刀', '#ff8f8f')
        m:damage(m.maxHp * pct / 100, battle)
        return true
    end,
}

PangMenBuildingFunctions.functions = functions

function PangMenBuildingFunctions.getFunction(useType)
    return functions[useType] or nil
end

--- 射程判断用：建筑格到目标位置的距离（格）。
function PangMenBuildingFunctions.cellDist(a, b)
    return dist(a.x + 0.5, a.y + 0.5, b.x, b.y)
end

return PangMenBuildingFunctions
