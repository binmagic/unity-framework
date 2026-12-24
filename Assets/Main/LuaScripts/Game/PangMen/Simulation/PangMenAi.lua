--[[
-- [INPUT]: 依赖 BaseClass；battle 提供 rooms/ai/rng/time/submit/cfg，player 为对局座位
-- [OUTPUT]: AI 本地指令源：抢房选点、门告急修门、自动建造/升级，所有动作走 battle:submit
-- [POS]: P2 战斗 AI，对应 H5 src/game/ai.js；由 PangMenBattle 座位创建并每帧 update
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenAi = BaseClass("PangMenAi")

local PROFILE = {
    ['稳健'] = { interval = 0.9, skip = 0, jitter = 0.15 },
    ['普通'] = { interval = 1.8, skip = 0.15, jitter = 0.35 },
    ['摆烂'] = { interval = 3.6, skip = 0.5, jitter = 0.8 },
}

local function dist(ax, ay, bx, by)
    return math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by))
end

function PangMenAi:__init(battle, player)
    self.battle = battle
    self.player = player
    self.cfg = battle.cfg
    self.rng = battle.rng
    self.tune = PROFILE[player.profile] or PROFILE['普通']
    self.decideTimer = 1 + self.rng:next()
    self.picked = false
    self.target = nil
end

function PangMenAi:__delete()
    self.battle = nil
    self.player = nil
    self.cfg = nil
    self.rng = nil
    self.tune = nil
    self.decideTimer = nil
    self.picked = nil
    self.target = nil
end

function PangMenAi:send(cmd)
    return self.battle:submit(self.player.id, cmd)
end

-- ---------- 抢房 ----------
function PangMenAi:pickRoom()
    local free = {}
    for _, r in ipairs(self.battle.rooms) do
        if not r.occupied then free[#free + 1] = r end
    end
    if #free == 0 then return nil end
    local taken = {}
    for _, a in ipairs(self.battle.ai) do
        if a ~= self and a.target then taken[a.target] = true end
    end
    local pool = {}
    for _, r in ipairs(free) do
        if not taken[r] then pool[#pool + 1] = r end
    end
    local list = #pool > 0 and pool or free
    if self.player.profile == '稳健' then
        local best = nil
        for _, r in ipairs(list) do
            if not best or #r.tpl.slots > #best.tpl.slots then best = r end
        end
        return best
    end
    return list[self.rng:int(#list) + 1]
end

function PangMenAi:updateRush()
    local p = self.player
    if p.room or p.out then return end
    local a = p.avatar
    local arrived = a.pathIdx >= #a.path
    if not self.picked and self.battle.time >= self.cfg:num('AiPickDelay', 1) then
        self.picked = true
        self.target = self:pickRoom()
        if self.target then
            self:send({ type = 'move', x = self.target.tpl.core.x, y = self.target.tpl.core.y })
        end
        return
    end
    if not self.picked then return end
    local blocked = not self.target or self.target.occupied
    if blocked or (arrived and not p.room) then
        local room = self:pickRoom()
        if room then
            self.target = room
            self:send({ type = 'move', x = room.tpl.core.x, y = room.tpl.core.y })
        end
    end
end

-- ---------- 建造 / 防守 ----------
function PangMenAi:update(dt)
    local p = self.player
    if not p.room then
        self:updateRush()
        return
    end
    local room = p.room
    if not room.alive then return end
    self.decideTimer = self.decideTimer - dt
    if self.decideTimer > 0 then return end
    self.decideTimer = self.tune.interval * (0.7 + self.rng:next() * 0.6)

    local sk = room:repairSkill()
    if sk and sk.ready then
        for _, d in ipairs(room.doors) do
            if d.alive and d.maxHp > 0 and d.hp / d.maxHp < 0.6 then
                self:send({ type = 'repair' })
                break
            end
        end
    end
    if self.rng:chance(self.tune.skip * 100) then return end

    local raw = self:options(room)
    local options = {}
    for _, o in ipairs(raw) do
        local ok
        if o.kind == 'build' then
            ok = room:canBuild(o.defId).ok
        else
            ok = room:canUpgrade(room:buildingAt(o.x, o.y)).ok
        end
        if ok then options[#options + 1] = o end
    end
    if #options == 0 then return end
    for i, o in ipairs(options) do o._order = i end
    table.sort(options, function(a, b)
        if b.weight ~= a.weight then return b.weight < a.weight end
        if a.cost ~= b.cost then return a.cost < b.cost end
        return a._order < b._order
    end)
    for _, o in ipairs(options) do o._order = nil end
    local pickIdx = 0
    if self.rng:chance(self.tune.jitter * 100) and #options > 1 then
        pickIdx = self.rng:int(#options)
    end
    local cmd = options[pickIdx + 1].makeCmd()
    if cmd then self:send(cmd) end
end

--- 可选动作列表（全部来自配置表，不写死具体建筑）；每项是一条待提交的指令
function PangMenAi:options(room)
    local cfg = self.cfg
    local list = {}
    local entries = room:buildEntries()
    local hasType = function(useType)
        for _, b in ipairs(room.buildings) do
            if b.def.useType == useType then return true end
        end
        return false
    end
    local costOf = function(price)
        local p = price or {}
        return (p.ling or 0) + (p.shen or 0) * 4
    end
    local pickSlot = function()
        local best = nil
        local bestD = math.huge
        for _, s in ipairs(room:freeSlots()) do
            local d = math.huge
            for _, e in ipairs(room.tpl.entrances) do
                local dd = dist(s.x, s.y, e.door.x, e.door.y)
                if dd < d then d = dd end
            end
            if d < bestD then bestD = d; best = s end
        end
        return best
    end

    for _, e in ipairs(entries) do
        if not e.shop then
            local def = e.def
            local weight = 0.6
            if def.useType == 'FireBullets' then
                weight = hasType('FireBullets') and 0.9 or 1.6
            elseif def.useType == 'HuiFuShenLi' then
                weight = hasType('HuiFuShenLi') and 0.8 or 1.8
            elseif def.useType == 'RepairTheDoor' then
                weight = hasType('RepairTheDoor') and 0.5 or 1.5
            elseif def.useType == 'HuiFuLingLi' then
                weight = 1.2
            end
            local slot = pickSlot()
            if slot then
                list[#list + 1] = {
                    kind = 'build',
                    defId = def.id,
                    cost = costOf(def.priceObj),
                    weight = weight,
                    makeCmd = function()
                        local s = pickSlot()
                        if s then return { type = 'build', defId = def.id, x = s.x, y = s.y } end
                        return nil
                    end,
                }
            end
        end
    end

    for _, b in ipairs(room:allBuildings()) do
        local nextDef = cfg:nextOf(b.def)
        if nextDef then
            local weight = 1.1
            if b.isDoor then weight = 1.4
            elseif b == room.core then weight = 1.25
            elseif b.def.useType == 'FireBullets' then weight = 1.2 end
            list[#list + 1] = {
                kind = 'upgrade',
                x = b.cell.x,
                y = b.cell.y,
                cost = costOf(nextDef.priceObj),
                weight = weight,
                makeCmd = function()
                    return { type = 'upgrade', x = b.cell.x, y = b.cell.y }
                end,
            }
        end
    end
    return list
end

return PangMenAi
