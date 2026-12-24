--[[
-- [INPUT]: 依赖 BaseClass、PangMenMap.T；battle 提供 cfg/map/time/rng/nextUid 及战斗事件方法
-- [OUTPUT]: 怪物状态机：追击未入住角色、寻路攻门、技能、破门入室、拆建筑、攻蒲团、逃离/回血/放弃
-- [POS]: P2 战斗模拟怪物，对应 H5 src/game/monster.js；由 PangMenBattle 生成并每帧 update
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenMap = require "Game.PangMen.Simulation.PangMenMap"
local T = PangMenMap.T

local PangMenMonster = BaseClass("PangMenMonster")

local function round(n)
    return math.floor(n + 0.5)
end

local function jsOr(v, def)
    if v == nil or v == false or v == 0 or v == '' then return def end
    if type(v) == 'number' and v ~= v then return def end
    return v
end

local function dist(ax, ay, bx, by)
    return math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by))
end

--- 由移动向量得到 8 方向名（Y 向下）。
local function dirFrom(dx, dy)
    if math.abs(dx) < 1e-6 and math.abs(dy) < 1e-6 then return 'S' end
    local a = math.atan(dy, dx) * 180 / math.pi
    if a >= -22.5 and a < 22.5 then return 'E' end
    if a >= 22.5 and a < 67.5 then return 'SE' end
    if a >= 67.5 and a < 112.5 then return 'S' end
    if a >= 112.5 and a < 157.5 then return 'SW' end
    if a >= 157.5 or a < -157.5 then return 'W' end
    if a >= -157.5 and a < -112.5 then return 'NW' end
    if a >= -112.5 and a < -67.5 then return 'N' end
    return 'NE'
end

PangMenMonster.dirFrom = dirFrom

function PangMenMonster:__init(battle, def, opts)
    opts = opts or {}
    self.battle = battle
    self.cfg = battle.cfg
    self.level = math.max(1, round(jsOr(opts.level, jsOr(def.lv, 1))))
    local baseId = jsOr(def.baseId, def.id)
    local row = self.cfg.monsterAt and self.cfg:monsterAt(baseId, self.level) or nil
    if row then def = row end
    self.def = def
    self.uid = battle:nextUid()
    self.maxHp = self:calcHp()
    self.hp = self.maxHp
    self.attack = self:calcAttack()
    self.attackSpeed = def.attackSpeed
    self.moveSpeed = def.moveSpeed
    self.pos = { x = opts.x + 0.5, y = opts.y + 0.5 }
    self.spawn = { x = opts.x, y = opts.y }
    self.state = 'idle'
    self.room = nil
    self.targetPlayer = nil
    self.door = nil
    self.path = {}
    self.pathIdx = 0
    self.repathTimer = 0
    self.lastTargetCell = nil
    self.attackTimer = 0
    self.atkCooldown = 0
    self.skillCast = false
    self.afterSkill = 0
    self.stunUntil = 0
    self.immobileUntil = 0
    self.buffUntil = 0
    self.buffMul = 1
    self.dead = false
    self.fleeing = false
    self.dir = 'S'
    local rng = battle.rng
    self.anim = rng:next() * 10
    self.jitter = { x = (rng:next() - 0.5) * 0.4, y = (rng:next() - 0.5) * 0.4 }
end

function PangMenMonster:__delete()
    self.battle = nil
    self.cfg = nil
    self.level = nil
    self.def = nil
    self.uid = nil
    self.maxHp = nil
    self.hp = nil
    self.attack = nil
    self.attackSpeed = nil
    self.moveSpeed = nil
    self.pos = nil
    self.spawn = nil
    self.state = nil
    self.room = nil
    self.targetPlayer = nil
    self.door = nil
    self.path = nil
    self.pathIdx = nil
    self.repathTimer = nil
    self.lastTargetCell = nil
    self.attackTimer = nil
    self.atkCooldown = nil
    self.skillCast = nil
    self.afterSkill = nil
    self.stunUntil = nil
    self.immobileUntil = nil
    self.buffUntil = nil
    self.buffMul = nil
    self.dead = nil
    self.fleeing = nil
    self.dir = nil
    self.anim = nil
    self.jitter = nil
end

function PangMenMonster:calcHp()
    return round(self.def.hp)
end

function PangMenMonster:calcAttack()
    return self.def.attack
end

function PangMenMonster:levelUp()
    local oldMax = self.maxHp
    self.level = self.level + 1
    local row = self.cfg.monsterAt and self.cfg:monsterAt(self.def.baseId, self.level) or nil
    if row then self.def = row end
    self.maxHp = self:calcHp()
    self.hp = math.min(self.maxHp, self.hp + (self.maxHp - oldMax))
    self.attack = self:calcAttack()
end

function PangMenMonster:cell()
    return { x = math.floor(self.pos.x), y = math.floor(self.pos.y) }
end

function PangMenMonster:hpRatio()
    if self.maxHp > 0 then return self.hp / self.maxHp end
    return 0
end

-- ---------- 目标与路径 ----------
function PangMenMonster:passableFloor(x, y)
    return self.battle.map:type(x, y) == T.FLOOR
end

function PangMenMonster:passableOwnRoom(x, y)
    local t = self.battle.map:type(x, y)
    if t == T.FLOOR then return true end
    local tpl = self.battle.map:roomAt(x, y)
    if not tpl or not self.room or tpl ~= self.room.tpl then return false end
    return t == T.ENTRANCE or t == T.INTERIOR or t == T.CORE
end

function PangMenMonster:setRoom(room)
    self.room = room
    self.targetPlayer = nil
    self.door = nil
    self.path = {}
    self.pathIdx = 0
end

function PangMenMonster:chaseSpeed()
    return math.max(self.moveSpeed, self.cfg:num('ChaseSpeed', 6))
end

function PangMenMonster:chasePassable(target)
    local map = self.battle.map
    local c = self:cell()
    local standingIn = map:roomAt(c.x, c.y)
    local tc = target and { x = math.floor(target.avatar.x), y = math.floor(target.avatar.y) } or nil
    local targetIn = tc and map:roomAt(tc.x, tc.y) or nil
    return function(x, y)
        local t = map:type(x, y)
        if t == T.FLOOR then return true end
        local tpl = map:roomAt(x, y)
        if not tpl then return false end
        local walkable = t == T.ENTRANCE or t == T.INTERIOR or t == T.CORE
        if not walkable then return false end
        if standingIn and tpl == standingIn then return true end
        if targetIn and tpl == targetIn then return not self.battle:roomByTpl(tpl).occupied end
        return false
    end
end

function PangMenMonster:chasePlayer(player)
    if not player or player.out or player.room then return false end
    self.room = nil
    self.door = nil
    self.targetPlayer = player
    return self:planChase()
end

function PangMenMonster:touches(player)
    local r = self.cfg:num('CatchRadius', 0.6)
    return dist(player.avatar.x, player.avatar.y, self.pos.x, self.pos.y) <= r
end

function PangMenMonster:planChase()
    local p = self.targetPlayer
    if not p or p.out or p.room then return false end
    local cell = { x = math.floor(p.avatar.x), y = math.floor(p.avatar.y) }
    local path = self.battle.map:findPath(self:cell(), cell, self:chasePassable(p))
    if not path then return false end
    self:setPath(path)
    self.lastTargetCell = cell
    self.repathTimer = self.cfg:num('ChaseRepath', 0.35)
    self.state = 'chase'
    return true
end

function PangMenMonster:planMoveToDoor(passable)
    local room = self.room
    if not room then return false end
    if not passable then
        passable = function(x, y) return self:passableFloor(x, y) end
    end
    local anyAlive = false
    for _, d in ipairs(room.doors) do
        if d.alive then anyAlive = true; break end
    end
    local best = nil
    local bestPath = nil
    for _, d in ipairs(room.doors) do
        if not d.alive and anyAlive then
            -- 优先找还活着的门
        else
            local path = self.battle.map:findPath(self:cell(), d.entrance.outer, passable)
            if path and (not bestPath or #path < #bestPath) then
                best = d
                bestPath = path
            end
        end
    end
    if not best then
        return self:planEnter()
    end
    self.door = best
    self:setPath(bestPath)
    self.state = 'move'
    return true
end

function PangMenMonster:planEnter()
    local room = self.room
    if not room then return false end
    local path = self.battle.map:findPath(self:cell(), room.tpl.core, function(x, y)
        return self:passableOwnRoom(x, y)
    end)
    if not path then return false end
    self.door = nil
    self:setPath(path)
    self.state = 'enter'
    return true
end

function PangMenMonster:planFlee()
    local c = self:cell()
    local standingIn = self.battle.map:roomAt(c.x, c.y)
    local passable
    if standingIn then
        passable = function(x, y)
            local t = self.battle.map:type(x, y)
            if t == T.FLOOR then return true end
            return self.battle.map:roomAt(x, y) == standingIn
                and (t == T.ENTRANCE or t == T.INTERIOR or t == T.CORE)
        end
    else
        passable = function(x, y) return self:passableFloor(x, y) end
    end
    local path = self.battle.map:findPath(c, self.spawn, passable)
    if not path then
        self.state = 'heal'
        return
    end
    self:setPath(path)
    self.state = 'flee'
end

function PangMenMonster:setPath(cells)
    local path = {}
    for i, c in ipairs(cells) do path[i] = { x = c.x + 0.5, y = c.y + 0.5 } end
    self.path = path
    self.pathIdx = 0
end

function PangMenMonster:crushAtCurrentCell()
    if self.state ~= 'enter' then return end
    local room = self.room
    if not room or not room.alive then return end
    local c = self:cell()
    local target = nil
    for _, b in ipairs(room.buildings) do
        if b.cell.x == c.x and b.cell.y == c.y and b ~= room.core then target = b; break end
    end
    if not target then return end
    room:remove(target)
    self.battle:burst(c.x + 0.5, c.y + 0.5, '#ff9b6b')
    self.battle:emit('buildingCrushed', { room = room, building = target, monster = self, cell = c })
end

-- ---------- 受击 / 状态 ----------
function PangMenMonster:damage(amount)
    if self.dead or amount <= 0 then return end
    self.hp = self.hp - amount
    self.battle:dispatchToRoom(self.room, { type = 'monsterHpChanged', monster = self, room = self.room })
    if self.hp <= 0 then
        self.hp = 0
        self.dead = true
        self.state = 'dead'
        self.battle:onMonsterDead(self)
        return
    end
    self:checkFlee()
end

function PangMenMonster:checkFlee()
    if self.fleeing or self.dead then return end
    local threshold = self.cfg:num('EscapeHpRatio', 30)
    if self:hpRatio() * 100 >= threshold then return end
    if self.state == 'heal' or self.state == 'flee' then return end
    self.fleeing = true
    self.battle:dispatchToRoom(self.room, { type = 'monsterFlee', monster = self, room = self.room })
    self.battle:emit('monsterFlee', self)
    self:planFlee()
end

function PangMenMonster:stun(sec)
    self.stunUntil = math.max(self.stunUntil, self.battle.time + sec)
end

function PangMenMonster:immobilize(sec)
    self.immobileUntil = math.max(self.immobileUntil, self.battle.time + sec)
end

function PangMenMonster:castSkill()
    local ids = self.def.skillIds
    self.battle:emit('monsterSkill', self)
    if not ids or #ids == 0 then return end
    local skill = self.cfg:skill(self.battle.rng:pick(ids))
    if not skill then return end
    local p = skill.params
    if skill.skillType == 'IncreaseMonsterAttackSpeed' then
        self.buffMul = jsOr(p[1], 1)
        self.buffUntil = self.battle.time + jsOr(p[2], 0)
        self.battle:floatText(self, skill.name, '#ff9b6b')
    elseif skill.skillType == 'VertigoTurret' then
        local size = jsOr(p[1], 5)
        local sec = jsOr(p[2], 0)
        local half = math.floor(size / 2)
        local center = self.door and self.door.cell or self:cell()
        local room = self.room
        if room then
            local n = 0
            for _, b in ipairs(room.buildings) do
                if math.abs(b.cell.x - center.x) <= half and math.abs(b.cell.y - center.y) <= half then
                    b.stunUntil = self.battle.time + sec
                    n = n + 1
                end
            end
            self.battle:floatText({ x = center.x + 0.5, y = center.y + 0.5 }, skill.name, '#b8b8ff')
            self.battle:emit('turretStunned', { monster = self, count = n })
        end
    else
        if Logger and Logger.LogWarning then
            Logger.LogWarning('未实现的技能类型：' .. tostring(skill.skillType))
        end
    end
    self.battle:dispatchToRoom(self.room, { type = 'monsterSkillCast', monster = self, room = self.room })
end

-- ---------- 每帧 ----------
function PangMenMonster:update(dt)
    if self.dead then return end
    local now = self.battle.time
    self.anim = self.anim + dt
    if now < self.stunUntil then return end
    local frozen = now < self.immobileUntil

    if self.state == 'chase' then
        if frozen then return end
        local target = self.targetPlayer
        if not target or target.out or target.room then
            self.battle:assignMonsterTarget(self)
            return
        end
        if self:touches(target) then
            self.battle:onPlayerCaught(target, self)
            return
        end
        self.repathTimer = self.repathTimer - dt
        local cell = { x = math.floor(target.avatar.x), y = math.floor(target.avatar.y) }
        local moved = not self.lastTargetCell
            or cell.x ~= self.lastTargetCell.x or cell.y ~= self.lastTargetCell.y
        if moved or self.repathTimer <= 0 then
            if not self:planChase() then
                self.battle:assignMonsterTarget(self)
                return
            end
        end
        self:walk(dt, self:chaseSpeed())
        if self:touches(target) then self.battle:onPlayerCaught(target, self) end
    elseif self.state == 'move' then
        if frozen then return end
        if self:walk(dt) then
            if self.door and self.door.alive then
                self.state = 'attack'
                self.attackTimer = 0
                self.atkCooldown = 0
                self.skillCast = false
                self.afterSkill = 0
            else
                self:planEnter()
            end
        end
    elseif self.state == 'attack' then
        local door = self.door
        if not door or not door.alive then self:planEnter(); return end
        if frozen then return end
        self.attackTimer = self.attackTimer + dt
        local room = self.room
        local decel = room and (1 - room.aura.attackDecel / 100) or 1
        local speed = self.attackSpeed
            * (now < self.buffUntil and self.buffMul or 1)
            * math.max(0.1, decel)
        self.atkCooldown = self.atkCooldown - dt * speed
        if self.atkCooldown <= 0 then
            self.atkCooldown = self.atkCooldown + 1
            self.battle:damageDoor(door, self.attack, self)
        end
        local skillTime = self.cfg:num('AttackSkillTime', 20)
        if not self.skillCast and self.attackTimer >= skillTime then
            self.skillCast = true
            self.afterSkill = 0
            self:castSkill()
        end
        if self.skillCast then
            self.afterSkill = self.afterSkill + dt
            if self.afterSkill >= self.cfg:num('GiveUpAfterSkill', 5) and door.alive then
                self:giveUp()
            end
        end
    elseif self.state == 'enter' then
        if frozen then return end
        self:crushAtCurrentCell()
        if self:walk(dt) then
            self.state = 'attackCore'
        end
    elseif self.state == 'attackCore' then
        local room = self.room
        if room and room.alive then self.battle:onCoreAttacked(room, self) end
        if self.state == 'attackCore' and (not room or self.room == room) then
            self.battle:assignMonsterTarget(self)
        end
    elseif self.state == 'flee' then
        if frozen then return end
        if self:walk(dt) then
            self.state = 'heal'
        end
    elseif self.state == 'heal' then
        local pct = self.cfg:num('EscapeHealPerSec', 50) / 100
        self.hp = math.min(self.maxHp, self.hp + self.maxHp * pct * dt)
        if self.hp >= self.maxHp then
            self.fleeing = false
            self.battle:assignMonsterTarget(self)
        end
    end
end

function PangMenMonster:giveUp()
    local battle = self.battle
    local alive = battle:aliveRooms()
    if #alive <= 1 and battle.time > battle.level.lastPlayerRushTime then
        return false
    end
    local others = {}
    for _, r in ipairs(alive) do
        if r ~= self.room then others[#others + 1] = r end
    end
    if #others > 0 then
        battle:emit('monsterGiveUp', self)
        self:setRoom(battle.rng:pick(others))
        if not self:planMoveToDoor() then self.state = 'idle' end
        return true
    end
    battle:emit('monsterGiveUp', self)
    self.fleeing = true
    self:planFlee()
    return true
end

function PangMenMonster:walk(dt, speed)
    if speed == nil then speed = self.moveSpeed end
    local remain = speed * dt
    while remain > 1e-6 and self.pathIdx < #self.path do
        local p = self.path[self.pathIdx + 1]
        local dx = p.x - self.pos.x
        local dy = p.y - self.pos.y
        local d = math.sqrt(dx * dx + dy * dy)
        if d > 1e-6 then self.dir = dirFrom(dx, dy) end
        if d <= remain then
            self.pos.x = p.x
            self.pos.y = p.y
            self.pathIdx = self.pathIdx + 1
            remain = remain - d
        else
            self.pos.x = self.pos.x + (dx / d) * remain
            self.pos.y = self.pos.y + (dy / d) * remain
            remain = 0
        end
        self:crushAtCurrentCell()
    end
    return self.pathIdx >= #self.path
end

return PangMenMonster
