--[[
-- [INPUT]: 依赖 PangMenEmitter/Rng/Bit/Commands/Map/Room/Monster/Ai；cfg/profile/level/roster/loadout 为开局输入
-- [OUTPUT]: 对局主控：抢房入住→准备倒计时→战斗→结算，统一指令入口与确定性固定步长
-- [POS]: P2 战斗模拟入口，对应 H5 src/game/battle.js；P3 表现层与结算只读其事件/result
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenEmitter = require "Game.PangMen.DataCenter.PangMenEmitter"
local PangMenRng = require "Game.PangMen.DataCenter.PangMenRng"
local PangMenBit = require "Game.PangMen.Util.PangMenBit"
local PangMenCommands = require "Game.PangMen.Simulation.PangMenCommands"
local PangMenMap = require "Game.PangMen.Simulation.PangMenMap"
local PangMenRoom = require "Game.PangMen.Simulation.PangMenRoom"
local PangMenMonster = require "Game.PangMen.Simulation.PangMenMonster"
local PangMenAi = require "Game.PangMen.Simulation.PangMenAi"

local T = PangMenMap.T

local PangMenBattle = BaseClass("PangMenBattle", PangMenEmitter)

local function toNumber(v)
    if type(v) == 'number' then return v end
    if type(v) ~= 'string' then return nil end
    local s = v:gsub('^%s+', ''):gsub('%s+$', '')
    if s == '' then return nil end
    local n = tonumber(s)
    if n == nil then return nil end
    return n
end

local function round(n)
    return math.floor(n + 0.5)
end

local function truthy(v)
    if v == true then return true end
    return string.upper(tostring(v)) == 'TRUE'
end

local function jsOr(v, def)
    if v == nil or v == false or v == 0 or v == '' then return def end
    if type(v) == 'number' and v ~= v then return def end
    return v
end

local function dist(ax, ay, bx, by)
    return math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by))
end

local function dir8(dx, dy)
    if math.sqrt(dx * dx + dy * dy) <= 1e-9 then return nil end
    local order = { 'E', 'SE', 'S', 'SW', 'W', 'NW', 'N', 'NE' }
    local idx = math.floor(math.atan(dy, dx) / (math.pi / 4) + 0.5)
    idx = ((idx % 8) + 8) % 8
    return order[idx + 1]
end

local function copyTable(t)
    local out = {}
    if t then
        for k, v in pairs(t) do out[k] = v end
    end
    return out
end

function PangMenBattle:__init(o)
    self.cfg = o.cfg
    self.assets = o.assets
    self.level = o.level
    self.jobId = jsOr(o.jobId, (o.profile and o.profile.data and o.profile.data.currentJob) or '')
    if self.jobId == nil then self.jobId = '' end
    local shop = o.profile and o.profile.data and o.profile.data.shop or {}
    self.loadout = o.loadout or { shop = copyTable(shop) }
    self.initialLingZha = self.cfg:treasureBonusOf(o.profile, 'initialLingZhaBonus')

    local rawSeed = toNumber(o.seed)
    if rawSeed == nil or rawSeed ~= rawSeed then rawSeed = 0 end
    local s = PangMenBit.u32(math.floor(rawSeed))
    self.seed = (s ~= 0) and s or PangMenRng.randomSeed()
    self.rng = PangMenRng.New(self.seed)
    self.simDt = self.cfg:num('SimTick', 0.05)
    self.tick = 0
    self.acc = 0
    self.seq = 0
    self.commandLog = {}
    self._uid = 0

    self.map = PangMenMap.New(self.cfg, self.level, self.rng)
    self.rooms = {}
    for i, tpl in ipairs(self.map.rooms) do
        self.rooms[i] = PangMenRoom.New(self, tpl)
    end
    self.time = 0
    self.phase = 'rush'
    self.prepareLeft = self.cfg:num('PrepareSeconds', 30)
    self.spawned = 0
    self.spawnTimer = 0
    self.lvTimer = 0
    self.monsters = {}
    self.projectiles = {}
    self.effects = {}
    self.result = nil
    self.doorLowNotified = {}
    self._gmPending = nil
    self._warnedRoom = nil

    local playerMax = math.max(1, #self.cfg.tables.player)
    local lvPlayerNum = self.level and self.level.playerNum or nil
    local playerNum = math.max(1, math.min(playerMax,
        round(jsOr(toNumber(lvPlayerNum), self.cfg:num('PlayerCount', 6)))))
    local rows
    if o.roster ~= nil then
        rows = o.roster
    else
        rows = {}
        for i = 1, playerNum do rows[i] = self.cfg.tables.player[i] end
    end

    self.players = {}
    for i, r in ipairs(rows) do
        local isHuman = truthy(r.isHuman)
        local idVal = r.playerId
        if idVal == nil then idVal = r.id end
        if idVal == nil then idVal = i + 1 end
        local id = toNumber(idVal)
        if id == nil then id = 0 end
        local isBot
        if r.bot == nil then isBot = not isHuman else isBot = truthy(r.bot) end
        local jobId = r.jobId
        if jsOr(jobId, '') == '' then jobId = isHuman and self.jobId or '' end
        local realmVal = r.realm
        if realmVal == nil then
            if isHuman and o.profile and o.profile.levelOf then
                realmVal = o.profile:levelOf(self.jobId)
            else
                realmVal = 0
            end
        end
        local realm = toNumber(realmVal) or 0
        self.players[i] = {
            id = id,
            name = r.name,
            color = r.color,
            isHuman = isHuman,
            isBot = isBot,
            profile = r.profile,
            jobId = jobId,
            realm = realm,
            room = nil,
            out = false,
            avatar = { x = 0, y = 0, path = {}, pathIdx = 0, dir = 'S', anim = 0,
                steer = { x = 0, y = 0 } },
        }
    end

    local localId = o.localPlayerId
    if localId == nil then
        localId = nil
        for _, p in ipairs(self.players) do
            if p.isHuman then localId = p.id; break end
        end
        if localId == nil and #self.players > 0 then localId = self.players[1].id end
        if localId == nil then localId = 0 end
    end
    self.localPlayerId = toNumber(localId) or 0

    self.human = self:playerById(self.localPlayerId) or self.players[1]
    self.humanRoom = nil

    self.ai = {}
    for _, p in ipairs(self.players) do
        if p.isBot then self.ai[#self.ai + 1] = PangMenAi.New(self, p) end
    end
    self:placeAvatars()
    self.speed = 1
end

function PangMenBattle:__delete()
    self.cfg = nil
    self.assets = nil
    self.level = nil
    self.jobId = nil
    self.loadout = nil
    self.initialLingZha = nil
    self.seed = nil
    self.rng = nil
    self.simDt = nil
    self.tick = nil
    self.acc = nil
    self.seq = nil
    self.commandLog = nil
    self._uid = nil
    self.map = nil
    self.rooms = nil
    self.time = nil
    self.phase = nil
    self.prepareLeft = nil
    self.spawned = nil
    self.spawnTimer = nil
    self.lvTimer = nil
    self.monsters = nil
    self.projectiles = nil
    self.effects = nil
    self.result = nil
    self.doorLowNotified = nil
    self._gmPending = nil
    self._warnedRoom = nil
    self.players = nil
    self.localPlayerId = nil
    self.human = nil
    self.humanRoom = nil
    self.ai = nil
    self.speed = nil
end

function PangMenBattle:playerById(id)
    local n = toNumber(id)
    if n == nil then return nil end
    for _, p in ipairs(self.players) do
        if p.id == n then return p end
    end
    return nil
end

function PangMenBattle:roomByTpl(tpl)
    for _, r in ipairs(self.rooms) do
        if r.tpl == tpl then return r end
    end
    return nil
end

function PangMenBattle:aliveRooms()
    local out = {}
    for _, r in ipairs(self.rooms) do
        if r.occupied and r.alive then out[#out + 1] = r end
    end
    return out
end

function PangMenBattle:alivePlayers()
    local out = {}
    for _, p in ipairs(self.players) do
        if p.room and p.room.alive then out[#out + 1] = p end
    end
    return out
end

function PangMenBattle:monstersAlive()
    local out = {}
    for _, m in ipairs(self.monsters) do
        if not m.dead then out[#out + 1] = m end
    end
    return out
end

function PangMenBattle:nextUid()
    self._uid = self._uid + 1
    return self._uid
end

function PangMenBattle:shopOwned(defId)
    local shop = self.loadout and self.loadout.shop or {}
    local v = shop[tostring(defId)]
    if v == nil then v = shop[defId] end
    if v == nil or v == false or v == 0 then return 0 end
    return toNumber(v) or 0
end

-- ---------- 本地 GM 调试 ----------
function PangMenBattle:gmGrant(res, amount)
    if res ~= 'ling' and res ~= 'shen' then return { ok = false, reason = '未知资源' } end
    local n = math.max(0, round(toNumber(amount) or 0))
    if not self._gmPending then self._gmPending = { ling = 0, shen = 0 } end
    local room = self.humanRoom
    if not room or not room.alive then
        self._gmPending[res] = self._gmPending[res] + n
        return { ok = true, pending = true }
    end
    room:gain(res, n)
    self:flushGm(room)
    self:emit('gmGrant', { res = res, amount = n })
    return { ok = true }
end

function PangMenBattle:flushGm(room)
    if not self._gmPending then return end
    for _, res in ipairs({ 'ling', 'shen' }) do
        local n = self._gmPending[res]
        if n > 0 then
            room:gain(res, n)
            self._gmPending[res] = 0
            self:emit('gmGrant', { res = res, amount = n })
        end
    end
end

-- ---------- 开局站位 ----------
function PangMenBattle:placeAvatars()
    local map = self.map
    local cx = math.floor(map.w / 2)
    local cy = math.floor(map.h / 2)
    local cells = map:floorCellsNear(cx, cy, #self.players)
    for i, p in ipairs(self.players) do
        local c = cells[i] or cells[#cells] or { x = cx, y = cy }
        p.avatar.x = c.x + 0.5
        p.avatar.y = c.y + 0.5
    end
end

-- ---------- 角色移动（抢房） ----------
function PangMenBattle:avatarPassable(x, y)
    local t = self.map:type(x, y)
    if t == T.FLOOR then return true end
    local tpl = self.map:roomAt(x, y)
    if not tpl then return false end
    local room = self:roomByTpl(tpl)
    if room.occupied then return false end
    return t == T.ENTRANCE or t == T.INTERIOR or t == T.CORE
end

function PangMenBattle:passableFrom(player)
    local from = { x = math.floor(player.avatar.x), y = math.floor(player.avatar.y) }
    local startTpl = self.map:roomAt(from.x, from.y)
    local startOccupied = startTpl and self:roomByTpl(startTpl).occupied or false
    return function(x, y)
        local t = self.map:type(x, y)
        if t == T.FLOOR then return true end
        local tpl = self.map:roomAt(x, y)
        if not tpl then return false end
        local room = self:roomByTpl(tpl)
        local walkable = t == T.ENTRANCE or t == T.INTERIOR or t == T.CORE
        if not room.occupied then return walkable end
        return startOccupied and tpl == startTpl and walkable
    end
end

function PangMenBattle:moveAvatar(player, cell)
    local from = { x = math.floor(player.avatar.x), y = math.floor(player.avatar.y) }
    local path = self.map:findPath(from, cell, self:passableFrom(player))
    if not path then return false end
    local out = {}
    for i, c in ipairs(path) do out[i] = { x = c.x + 0.5, y = c.y + 0.5 } end
    player.avatar.path = out
    player.avatar.pathIdx = 0
    return true
end

function PangMenBattle:steerAvatar(p, dt)
    local a = p.avatar
    local st = a.steer
    local len = math.sqrt(st.x * st.x + st.y * st.y)
    if len < 1e-6 then return end
    local speed = self.cfg:num('AvatarSpeed', 5) * dt
    local k = math.min(1, len) / len
    local stepX = st.x * k * speed
    local stepY = st.y * k * speed
    local can = self:passableFrom(p)
    local at = function(x, y) return can(math.floor(x), math.floor(y)) end
    local okX = stepX ~= 0 and at(a.x + stepX, a.y)
    local okY = stepY ~= 0 and at(a.x, a.y + stepY)
    if okX and okY and at(a.x + stepX, a.y + stepY) then
        a.x = a.x + stepX
        a.y = a.y + stepY
    elseif okX then
        a.x = a.x + stepX
    elseif okY then
        a.y = a.y + stepY
    end
end

function PangMenBattle:updateAvatar(p, dt)
    local a = p.avatar
    local fromX = a.x
    local fromY = a.y
    local steering = (a.steer.x ~= nil and a.steer.x ~= 0)
        or (a.steer.y ~= nil and a.steer.y ~= 0)
    if not p.room and not p.out and steering then
        a.path = {}
        a.pathIdx = 0
        self:steerAvatar(p, dt)
    elseif a.pathIdx < #a.path then
        local remain = self.cfg:num('AvatarSpeed', 5) * dt
        while remain > 1e-6 and a.pathIdx < #a.path do
            local t = a.path[a.pathIdx + 1]
            local dx = t.x - a.x
            local dy = t.y - a.y
            local d = math.sqrt(dx * dx + dy * dy)
            if d <= remain then
                a.x = t.x
                a.y = t.y
                a.pathIdx = a.pathIdx + 1
                remain = remain - d
            else
                a.x = a.x + (dx / d) * remain
                a.y = a.y + (dy / d) * remain
                remain = 0
            end
        end
    end
    local movedX = a.x - fromX
    local movedY = a.y - fromY
    if math.abs(movedX) + math.abs(movedY) > 1e-9 then
        local d = dir8(movedX, movedY)
        if d then a.dir = d end
        a.anim = a.anim + dt
    else
        a.anim = 0
    end
    if not p.room and not p.out then
        self:tryOccupy(p)
        if not p.room and p.isHuman then
            local tpl = self.map:roomAt(math.floor(a.x), math.floor(a.y))
            local room = tpl and self:roomByTpl(tpl) or nil
            if room and room.occupied and self._warnedRoom ~= room then
                self._warnedRoom = room
                self:emit('roomTaken', { player = p, room = room })
            end
        end
    end
end

function PangMenBattle:tryOccupy(p)
    local a = p.avatar
    local tpl = self.map:roomAt(math.floor(a.x), math.floor(a.y))
    if not tpl then return end
    local room = self:roomByTpl(tpl)
    if room.occupied then return end
    if dist(a.x, a.y, tpl.core.x + 0.5, tpl.core.y + 0.5) > 1.15 then return end
    if not room:occupy(p) then return end
    p.room = room
    if self.human == p then self.humanRoom = room end
    a.path = {}
    a.pathIdx = 0
    a.steer = { x = 0, y = 0 }
    a.x = tpl.core.x + 0.5
    a.y = tpl.core.y + 0.5
    self:emit('roomOccupied', { player = p, room = room })
    if p.isHuman then self:flushGm(room) end
    self:redirectChasers(p, room)
end

function PangMenBattle:redirectChasers(player, room)
    for _, m in ipairs(self.monsters) do
        if not m.dead and m.targetPlayer == player then
            self:retargetMonster(m, room)
        end
    end
end

function PangMenBattle:houselessPlayers()
    local out = {}
    for _, p in ipairs(self.players) do
        if not p.room and not p.out then out[#out + 1] = p end
    end
    return out
end

function PangMenBattle:pickChaseTarget(monster)
    local best = nil
    local bestD = math.huge
    for _, p in ipairs(self:houselessPlayers()) do
        local d = dist(monster.pos.x, monster.pos.y, p.avatar.x, p.avatar.y)
        if d < bestD then bestD = d; best = p end
    end
    return best
end

function PangMenBattle:assignMonsterTarget(monster)
    if not monster or monster.dead then return false end
    local p = self:pickChaseTarget(monster)
    if p and monster:chasePlayer(p) then
        self:emit('monsterChase', { monster = monster, player = p })
        return true
    end
    return self:retargetMonster(monster, self:pickTargetRoom(monster))
end

function PangMenBattle:onPlayerCaught(player, monster)
    if not player or player.out or player.room then return false end
    player.out = true
    if player.avatar then
        player.avatar.path = {}
        player.avatar.pathIdx = 0
        player.avatar.steer = { x = 0, y = 0 }
    end
    self:emit('playerCaught', { player = player, monster = monster })
    self:emit('playerOut', { player = player, room = nil, monster = monster })
    for _, m in ipairs(self.monsters) do
        if not m.dead and m.targetPlayer == player then
            self:assignMonsterTarget(m)
        end
    end
    if player.id == self.localPlayerId then self:finish(false, 'caught') end
    return true
end

-- ---------- 指令入口 ----------
function PangMenBattle:submit(playerId, raw)
    local p = self:playerById(playerId)
    if not p then return { ok = false, reason = '玩家不存在' } end
    local cmd = PangMenCommands.normalizeCommand(raw)
    if not cmd then return { ok = false, reason = '未知指令' } end
    local res = self:applyCommand(p, cmd)
    if res.ok then
        self.seq = self.seq + 1
        local rec = { seq = self.seq, tick = self.tick, time = self.time, playerId = p.id, cmd = cmd }
        self.commandLog[#self.commandLog + 1] = rec
        self:emit('command', rec)
    end
    return res
end

function PangMenBattle:applyCommand(p, cmd)
    if cmd.type == 'move' then
        if self.phase == 'over' then return { ok = false, reason = '对局已结束' } end
        if p.room then return { ok = false, reason = '已入住，不能再换房' } end
        if p.out then return { ok = false, reason = '已出局' } end
        if not self.map:inBounds(cmd.x, cmd.y) then return { ok = false, reason = '越界' } end
        local tpl = self.map:roomAt(cmd.x, cmd.y)
        if tpl and self:roomByTpl(tpl).occupied then
            return { ok = false, reason = '这间洞府已经有人住了' }
        end
        return { ok = self:moveAvatar(p, { x = cmd.x, y = cmd.y }), reason = '走不到那里' }
    elseif cmd.type == 'steer' then
        if self.phase == 'over' then return { ok = false, reason = '对局已结束' } end
        if p.room then return { ok = false, reason = '已入住，不能再换房' } end
        if p.out then return { ok = false, reason = '已出局' } end
        p.avatar.steer = { x = cmd.dx, y = cmd.dy }
        return { ok = true }
    elseif cmd.type == 'build' then
        local room = p.room
        if not room then return { ok = false, reason = '尚未入住' } end
        local res = room:build(cmd.defId, { x = cmd.x, y = cmd.y })
        if res.ok then self:emit('built', res.building) end
        return res
    elseif cmd.type == 'upgrade' then
        local room = p.room
        if not room then return { ok = false, reason = '尚未入住' } end
        local b = room:buildingAt(cmd.x, cmd.y)
        if not b then return { ok = false, reason = '该格没有建筑' } end
        local res = room:upgrade(b)
        if res.ok then
            local payload = { building = b }
            for k, v in pairs(res) do payload[k] = v end
            self:emit('upgraded', payload)
        end
        return res
    elseif cmd.type == 'repair' then
        local room = p.room
        if not room then return { ok = false, reason = '尚未入住' } end
        return room:useRepair()
    end
    return { ok = false, reason = '未知指令' }
end

function PangMenBattle:humanMoveTo(cell)
    return self:submit(self.localPlayerId, { type = 'move', x = cell.x, y = cell.y })
end

function PangMenBattle:humanSteer(dx, dy)
    return self:submit(self.localPlayerId, { type = 'steer', dx = dx, dy = dy })
end

function PangMenBattle:humanBuild(defId, cell)
    return self:submit(self.localPlayerId, { type = 'build', defId = defId, x = cell.x, y = cell.y })
end

function PangMenBattle:humanUpgrade(building)
    if not building then return { ok = false, reason = '未选中建筑' } end
    return self:submit(self.localPlayerId, { type = 'upgrade', x = building.cell.x, y = building.cell.y })
end

function PangMenBattle:humanRepair()
    return self:submit(self.localPlayerId, { type = 'repair' })
end

-- ---------- 战斗事件 ----------
function PangMenBattle:damageDoor(door, amount, monster)
    if not door.alive then return end
    local room = door.building.room
    if self.time < door.shieldUntil then
        self:floatText({ x = door.cell.x, y = door.cell.y }, '无敌', '#ffe08a')
        return
    end
    door.hp = door.hp - amount
    self:dispatchToRoom(room, { type = 'doorHpChanged', door = door, room = room })
    if door.maxHp > 0 and door.hp / door.maxHp < 0.5 and not self.doorLowNotified[door] then
        self.doorLowNotified[door] = true
        self:emit('doorLow', { door = door, room = room })
    end
    if door.hp <= 0 then
        door.hp = 0
        door.alive = false
        self:emit('doorBroken', { door = door, room = room, monster = monster })
    end
end

function PangMenBattle:dispatchToRoom(room, ev)
    if not room then return end
    local list = {}
    for i, b in ipairs(room.buildings) do list[i] = b end
    for _, b in ipairs(list) do
        if b.fn and b.fn.onEvent then
            local ok, consumed = pcall(b.fn.onEvent, self, b, b.params, ev)
            if not ok then
                if Logger and Logger.LogWarning then
                    Logger.LogWarning('建筑功能 ' .. tostring(b.def and b.def.useType) .. ' 处理事件出错')
                end
                consumed = false
            end
            if consumed == true then
                room:remove(b)
                self:emit('buildingConsumed', { room = room, building = b })
            end
        end
    end
end

function PangMenBattle:onCoreAttacked(room, monster)
    if not room.alive then return end
    room:coreAttacked()
    local player = room.owner
    if player then player.out = true end
    self:emit('playerOut', { player = player, room = room, monster = monster })
    for _, m in ipairs(self.monsters) do
        if not m.dead and m.room == room then
            self:assignMonsterTarget(m)
        end
    end
    if player and player.id == self.localPlayerId then self:finish(false, 'core') end
end

function PangMenBattle:onMonsterDead(m)
    m.deadAt = self.time
    self:emit('monsterDead', m)
end

function PangMenBattle:pickTargetRoom(monster)
    local alive = self:aliveRooms()
    if #alive == 0 then return nil end
    local others = {}
    for _, r in ipairs(alive) do
        if r ~= monster.room then others[#others + 1] = r end
    end
    return self.rng:pick(#others > 0 and others or alive)
end

function PangMenBattle:retargetMonster(monster, next)
    if not next then
        monster.targetPlayer = nil
        monster.state = 'idle'
        monster.path = {}
        return false
    end
    local standingIn = self.map:roomAt(monster:cell().x, monster:cell().y)
    monster:setRoom(next)
    local passable = nil
    if standingIn then
        passable = function(x, y)
            local t = self.map:type(x, y)
            if t == T.FLOOR then return true end
            return self.map:roomAt(x, y) == standingIn
                and (t == T.ENTRANCE or t == T.INTERIOR or t == T.CORE)
        end
    end
    if not monster:planMoveToDoor(passable) then monster.state = 'idle' end
    return monster.state ~= 'idle'
end

function PangMenBattle:monstersInRange(cell, r)
    local cx = cell.x + 0.5
    local cy = cell.y + 0.5
    local out = {}
    for i, m in ipairs(self.monsters) do
        if not m.dead then
            local d = dist(cx, cy, m.pos.x, m.pos.y)
            if d <= r then out[#out + 1] = { m = m, d = d, order = i } end
        end
    end
    table.sort(out, function(a, b)
        if a.d ~= b.d then return a.d < b.d end
        return a.order < b.order
    end)
    local result = {}
    for i, o in ipairs(out) do result[i] = o.m end
    return result
end

function PangMenBattle:fire(b, monster, atk)
    self.projectiles[#self.projectiles + 1] = {
        x = b.cell.x + 0.5,
        y = b.cell.y + 0.5,
        target = monster,
        atk = atk,
        from = b,
        done = false,
    }
end

function PangMenBattle:talismanReach(b, target)
    local r = self.cfg:num('TalismanRange', 12)
    local tx, ty
    if target.pos then
        tx = target.pos.x
        ty = target.pos.y
    else
        tx = target.x + 0.5
        ty = target.y + 0.5
    end
    return dist(b.cell.x + 0.5, b.cell.y + 0.5, tx, ty) <= r
end

function PangMenBattle:floatText(target, text, color)
    local x, y
    if target.pos then
        x = target.pos.x
        y = target.pos.y
    else
        x = target.x + 0.5
        y = target.y + 0.5
    end
    self.effects[#self.effects + 1] = {
        type = 'text', x = x, y = y, text = text,
        color = color or '#fff', t0 = self.time, life = 1.4,
    }
end

function PangMenBattle:burst(x, y, color)
    self.effects[#self.effects + 1] = {
        type = 'burst', x = x, y = y,
        color = color or '#ff9b6b', t0 = self.time, life = 0.5,
    }
end

-- ---------- 流程 ----------
function PangMenBattle:setPhase(p)
    if self.phase == p then return end
    self.phase = p
    if p == 'prepare' then
        self.prepareLeft = math.max(0.05, self.cfg:num('PrepareSeconds', 30) - self.time)
    end
    self:emit('phase', p)
end

function PangMenBattle:spawnMonster()
    local ids = self.level.monsterIds
    if not ids or #ids == 0 then return nil end
    local def = self.cfg:monster(self.rng:pick(ids))
    if not def then return nil end
    local sp = self.rng:pick(self.map.spawns)
    local m = PangMenMonster.New(self, def, { x = sp.x, y = sp.y, level = self.level.monsterLv })
    local prey = self:pickChaseTarget(m)
    if prey and m:chasePlayer(prey) then
        self:emit('monsterChase', { monster = m, player = prey })
    else
        local room = self:pickTargetRoom(m)
        if room then
            m:setRoom(room)
            if not m:planMoveToDoor() then m.state = 'idle' end
        end
    end
    self.monsters[#self.monsters + 1] = m
    self.spawned = self.spawned + 1
    self:emit('monsterSpawn', m)
    return m
end

function PangMenBattle:step()
    self:update(self.simDt)
end

function PangMenBattle:advance(realDt)
    self.acc = self.acc + realDt
    local n = 0
    local maxSteps = 40
    while self.acc >= self.simDt and n < maxSteps do
        self:step()
        self.acc = self.acc - self.simDt
        n = n + 1
    end
    if n >= maxSteps then self.acc = 0 end
    return n
end

function PangMenBattle:update(dt)
    if self.phase == 'over' then return end
    self.tick = self.tick + 1
    self.time = self.time + dt

    for _, p in ipairs(self.players) do self:updateAvatar(p, dt) end
    for _, ai in ipairs(self.ai) do ai:update(dt) end
    for _, r in ipairs(self.rooms) do r:tick(dt) end
    for _, m in ipairs(self.monsters) do m:update(dt) end

    local speed = self.cfg:num('ProjectileSpeed', 18)
    for _, p in ipairs(self.projectiles) do
        local t = p.target
        local dx = t.pos.x - p.x
        local dy = t.pos.y - p.y
        local d = math.sqrt(dx * dx + dy * dy)
        local step = speed * dt
        if d <= step + 0.2 then
            if not t.dead then t:damage(p.atk) end
            p.done = true
        else
            p.x = p.x + (dx / d) * step
            p.y = p.y + (dy / d) * step
        end
    end
    local projectiles = {}
    for _, p in ipairs(self.projectiles) do
        if not p.done then projectiles[#projectiles + 1] = p end
    end
    self.projectiles = projectiles

    local effects = {}
    for _, e in ipairs(self.effects) do
        if self.time - e.t0 < e.life then effects[#effects + 1] = e end
    end
    self.effects = effects

    local monsters = {}
    for _, m in ipairs(self.monsters) do
        if not m.dead or self.time - (m.deadAt or 0) < 2.5 then
            monsters[#monsters + 1] = m
        end
    end
    self.monsters = monsters

    if self.phase == 'rush' then
        local all = true
        for _, p in ipairs(self.players) do
            if not p.room and not p.out then all = false; break end
        end
        if all then
            self:setPhase('prepare')
        elseif self.time >= self.cfg:num('RushTimeout', 20) then
            self:setPhase('prepare')
        end
    elseif self.phase == 'prepare' then
        self.prepareLeft = self.prepareLeft - dt
        if self.prepareLeft <= 0 then
            self.prepareLeft = 0
            self:setPhase('fight')
        end
    elseif self.phase == 'fight' then
        if self.spawned < self.level.monsterCount then
            self.spawnTimer = self.spawnTimer - dt
            if self.spawnTimer <= 0 then
                self:spawnMonster()
                self.spawnTimer = self.level.spawnInterval
            end
        end
        if self.level.lvUpInterval > 0 then
            self.lvTimer = self.lvTimer + dt
            if self.lvTimer >= self.level.lvUpInterval then
                self.lvTimer = 0
                for _, m in ipairs(self.monsters) do
                    if not m.dead then m:levelUp() end
                end
                self:emit('monsterLevelUp')
            end
        end
        local allDead = true
        for _, m in ipairs(self.monsters) do
            if not m.dead then allDead = false; break end
        end
        if self.spawned >= self.level.monsterCount and allDead then
            self:finish(true)
        end
    end
end

function PangMenBattle:finish(win, reason)
    if self.phase == 'over' then return end
    self.phase = 'over'
    self.result = {
        win = win,
        reason = reason or '',
        jobId = self.jobId,
        levelId = self.level.id,
        time = self.time,
        alive = #self:alivePlayers(),
    }
    self:emit('over', self.result)
end

function PangMenBattle:fingerprint()
    local function r(n)
        return round(n * 1000) / 1000
    end
    local function fmt(v)
        if type(v) == 'number' then
            local s = tostring(v)
            if s:sub(-2) == '.0' then s = s:sub(1, -3) end
            return s
        end
        return tostring(v)
    end
    local parts = {}
    local function add(v) parts[#parts + 1] = fmt(v) end
    add(self.tick)
    add(self.phase)
    add(r(self.time))
    add(r(self.prepareLeft))
    add(self.spawned)
    add(self.rng:state())
    for _, p in ipairs(self.players) do
        add(p.id)
        add(p.out and 1 or 0)
        add(p.room and p.room.id or 0)
        add(r(p.avatar.x))
        add(r(p.avatar.y))
    end
    for _, rm in ipairs(self.rooms) do
        add(rm.id)
        add(rm.occupied and 1 or 0)
        add(rm.alive and 1 or 0)
        add(r(rm.ling))
        add(r(rm.shen))
        add(#rm.buildings)
        for _, d in ipairs(rm.doors) do
            add(d.alive and 1 or 0)
            add(r(d.hp))
        end
    end
    for _, m in ipairs(self.monsters) do
        add(m.uid)
        add(m.state)
        add(r(m.pos.x))
        add(r(m.pos.y))
        add(r(m.hp))
        add(m.dead and 1 or 0)
        add(m.targetPlayer and m.targetPlayer.id or 0)
    end
    add(#self.projectiles)
    return table.concat(parts, '|')
end

return PangMenBattle
