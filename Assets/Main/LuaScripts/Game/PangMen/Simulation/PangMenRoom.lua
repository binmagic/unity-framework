--[[
-- [INPUT]: 依赖 BaseClass、PangMenBuildingFunctions；battle 提供 cfg/map/time/initialLingZha/nextUid/shopOwned，tpl 为地图房间
-- [OUTPUT]: 洞府房间：入住、门与蒲团、建造/升级、资源收支、光环/修门技能、每帧建筑 tick
-- [POS]: 对局房间模型，对应 H5 src/game/room.js；Battle 建房、UI/指令操作房内建筑
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenBuildingFunctions = require "Game.PangMen.Simulation.PangMenBuildingFunctions"

local PangMenRoom = BaseClass("PangMenRoom")

local function toNumber(v)
    if v == nil then return nil end
    if type(v) == 'number' then return v end
    if type(v) == 'boolean' then return v and 1 or 0 end
    if type(v) == 'string' then
        local s = v:match('^%s*(.-)%s*$')
        if s == '' then return 0 end
        return tonumber(s)
    end
    return nil
end

local function round(n)
    return math.floor(n + 0.5)
end

local function fixed0(n)
    return tostring(math.floor(n + 0.5))
end

local function keyPart(v)
    if type(v) == 'number' and v == math.floor(v) then return tostring(math.floor(v)) end
    return tostring(v)
end

local function key(x, y)
    return keyPart(x) .. ',' .. keyPart(y)
end

local function sliceParams(params)
    local out = {}
    for i = 1, #(params or {}) do out[i] = params[i] end
    return out
end

function PangMenRoom:__init(battle, tpl)
    self.battle = battle
    self.cfg = battle.cfg
    self.tpl = tpl
    self.id = tpl.id
    self.owner = nil
    self.occupied = false
    self.alive = true
    self.ling = 0
    self.shen = 0
    self.buildings = {}
    self.doors = {}
    self.core = nil
    self.slotMap = {}
    self.aura = { attackDecel = 0, rangePct = 0, speedCells = {} }
    self.repair = nil
    self.repairReadyAt = 0
    self.repairActiveUntil = 0
    self.usedShop = {}
    self.income = { ling = 0, shen = 0 }
    self._entries = nil

    self.core = self:place(self.cfg:building(self.cfg:num('CoreBuildingId')), self.tpl.core)
end

function PangMenRoom:__delete()
    self.battle = nil
    self.cfg = nil
    self.tpl = nil
    self.id = nil
    self.owner = nil
    self.occupied = nil
    self.alive = nil
    self.ling = nil
    self.shen = nil
    self.buildings = nil
    self.doors = nil
    self.core = nil
    self.slotMap = nil
    self.aura = nil
    self.repair = nil
    self.repairReadyAt = nil
    self.repairActiveUntil = nil
    self.usedShop = nil
    self.income = nil
    self._entries = nil
end

function PangMenRoom:map()
    return self.battle.map
end

--- 入住：占用房间、生成门、重算光环。
function PangMenRoom:occupy(player)
    if self.occupied then return false end
    self.occupied = true
    self.owner = player
    if player.isHuman then
        self.ling = math.max(0, round(toNumber(self.battle.initialLingZha) or 0))
    end
    local doorDef = self.cfg:building(self.cfg:num('DoorBaseId'))
    for _, e in ipairs(self.tpl.entrances) do
        local b = self:place(doorDef, e.door, true)
        local door = {
            building = b,
            cell = e.door,
            entrance = e,
            hp = 0,
            maxHp = 0,
            alive = true,
            shieldUntil = 0,
        }
        b.door = door
        local hp = 1
        if b.fn and b.fn.doorHp then hp = b.fn.doorHp(b.params) end
        door.maxHp = hp
        door.hp = hp
        self.doors[#self.doors + 1] = door
    end
    self:recomputeAuras()
    return true
end

function PangMenRoom:place(def, cell, isDoor)
    local b = {
        uid = self.battle:nextUid(),
        def = def,
        cell = { x = cell.x, y = cell.y },
        room = self,
        params = sliceParams(def.params),
        fn = PangMenBuildingFunctions.getFunction(def.useType),
        cooldown = 0,
        stunUntil = 0,
        data = {},
        isDoor = isDoor and true or false,
        door = nil,
    }
    if b.fn and b.fn.init then b.fn.init(self.battle, b, b.params) end
    if not isDoor then
        self.buildings[#self.buildings + 1] = b
        self.slotMap[key(cell.x, cell.y)] = b
    end
    return b
end

function PangMenRoom:remove(b)
    local idx
    for i, v in ipairs(self.buildings) do
        if v == b then idx = i; break end
    end
    if idx then table.remove(self.buildings, idx) end
    self.slotMap[key(b.cell.x, b.cell.y)] = nil
    self:recomputeAuras()
end

-- ---------- 资源 ----------
function PangMenRoom:gain(res, amount)
    self[res] = (self[res] or 0) + amount
    self.income[res] = (self.income[res] or 0) + amount
end

function PangMenRoom:canAfford(price)
    local p = price or {}
    return self.ling + 1e-6 >= (p.ling or 0) and self.shen + 1e-6 >= (p.shen or 0)
end

function PangMenRoom:pay(price)
    local p = price or {}
    self.ling = math.max(0, self.ling - (p.ling or 0))
    self.shen = math.max(0, self.shen - (p.shen or 0))
end

-- ---------- 建造 ----------
function PangMenRoom:freeSlots()
    local out = {}
    for _, s in ipairs(self.tpl.slots) do
        if not self.slotMap[key(s.x, s.y)] then out[#out + 1] = s end
    end
    return out
end

function PangMenRoom:hasBuilding(buildingId)
    local need = self.cfg:building(buildingId)
    if not need then return false end
    for _, b in ipairs(self.buildings) do
        if b.def.baseId == need.baseId and b.def.lv >= need.lv then return true end
    end
    for _, d in ipairs(self.doors) do
        local b = d.building
        if b.def.baseId == need.baseId and b.def.lv >= need.lv then return true end
    end
    return false
end

function PangMenRoom:buildEntries()
    if self._entries then return self._entries end
    local coreId = self.cfg:num('CoreBuildingId')
    local doorId = self.cfg:num('DoorBaseId')
    local forced = {}
    for _, v in ipairs(self.cfg:list('ForceBuildableIds', '|')) do
        local n = tonumber(v)
        if n then forced[n] = true end
    end
    local entries = {}
    for _, b in ipairs(self.cfg.tables.building) do
        if b.baseId == b.id and b.baseId ~= coreId and b.baseId ~= doorId then
            local shop = self.cfg:shopOf(b.id) or nil
            if b.canBeBuiltDirectly or forced[b.id] or shop then
                entries[#entries + 1] = { def = b, shop = shop }
            end
        end
    end
    self._entries = entries
    return entries
end

function PangMenRoom:canBuild(defId)
    local def = self.cfg:building(defId)
    if not def then return { ok = false, reason = '建筑不存在' } end
    if not self.occupied then return { ok = false, reason = '尚未入住' } end
    if not self.alive then return { ok = false, reason = '洞府已失守' } end
    local entry
    for _, e in ipairs(self:buildEntries()) do
        if e.def.id == def.id then entry = e; break end
    end
    if not entry then return { ok = false, reason = '不可直接建造' } end
    if def.frontBuildingId and def.frontBuildingId ~= 0 and not self:hasBuilding(def.frontBuildingId) then
        local front = self.cfg:building(def.frontBuildingId)
        return { ok = false, reason = '需先有「' .. ((front and front.name) or '') .. '」' }
    end
    if entry.shop then
        local owned = self.battle:shopOwned(def.id)
        local left = owned - (self.usedShop[def.id] or 0)
        if left <= 0 then
            return {
                ok = false,
                reason = owned > 0 and '本局可用次数已用完' or '储物袋里没有该建筑，先回坊市买',
                needShop = true,
            }
        end
    end
    if not self:canAfford(def.priceObj) then return { ok = false, reason = '资源不足', lack = true } end
    return { ok = true, entry = entry }
end

function PangMenRoom:build(defId, cell)
    local chk = self:canBuild(defId)
    if not chk.ok then return chk end
    if not self:map():slotAt(self.tpl, cell.x, cell.y) then
        return { ok = false, reason = '此处不可建造' }
    end
    if self.slotMap[key(cell.x, cell.y)] then
        return { ok = false, reason = '该格已有建筑' }
    end
    local def = self.cfg:building(defId)
    self:pay(def.priceObj)
    if chk.entry.shop then
        self.usedShop[def.id] = (self.usedShop[def.id] or 0) + 1
    end
    local b = self:place(def, cell)
    self:recomputeAuras()
    return { ok = true, building = b }
end

-- ---------- 升级 ----------
function PangMenRoom:canUpgrade(b)
    if not b then return { ok = false, reason = '未选中建筑' } end
    local nextDef = self.cfg:nextOf(b.def)
    if not nextDef then return { ok = false, reason = '已是最高级' } end
    if not self.alive then return { ok = false, reason = '洞府已失守' } end
    if b.isDoor and not b.door.alive then return { ok = false, reason = '门已被毁' } end
    if nextDef.frontBuildingId and nextDef.frontBuildingId ~= 0 and not self:hasBuilding(nextDef.frontBuildingId) then
        local front = self.cfg:building(nextDef.frontBuildingId)
        return {
            ok = false,
            reason = '需先有「' .. ((front and front.name) or '') .. '」',
            front = front,
        }
    end
    if not self:canAfford(nextDef.priceObj) then
        return { ok = false, reason = '资源不足', lack = true, next = nextDef }
    end
    return { ok = true, next = nextDef }
end

function PangMenRoom:upgrade(b)
    local chk = self:canUpgrade(b)
    if not chk.ok then return chk end
    local nextDef = chk.next
    self:pay(nextDef.priceObj)
    local oldDef = b.def
    b.def = nextDef
    b.params = sliceParams(nextDef.params)
    b.fn = PangMenBuildingFunctions.getFunction(nextDef.useType)
    if b.fn and b.fn.init then b.fn.init(self.battle, b, b.params) end
    if b.isDoor then
        local door = b.door
        local newMax = 1
        if b.fn and b.fn.doorHp then newMax = b.fn.doorHp(b.params) end
        local delta = math.max(0, newMax - door.maxHp)
        door.maxHp = newMax
        door.hp = math.min(newMax, door.hp + delta)
    end
    self:recomputeAuras()
    return { ok = true, from = oldDef, to = nextDef }
end

-- ---------- 光环 / 技能 ----------
function PangMenRoom:recomputeAuras()
    self.aura = { attackDecel = 0, rangePct = 0, speedCells = {} }
    self.repair = nil
    for _, b in ipairs(self.buildings) do
        if b.fn and b.fn.aura then b.fn.aura(self.battle, b, b.params, self) end
    end
end

--- 某格炮塔的攻速倍率（疾风阵）。
function PangMenRoom:speedMulAt(cell)
    local radius = self.cfg:num('WindFormationRadius', 1)
    local pct = 0
    for _, s in ipairs(self.aura.speedCells) do
        if math.max(math.abs(s.x - cell.x), math.abs(s.y - cell.y)) <= radius then
            pct = math.max(pct, s.pct)
        end
    end
    return 1 + pct / 100
end

function PangMenRoom:repairSkill()
    if not self.repair then return nil end
    local now = self.battle.time
    return {
        pct = self.repair.pct,
        dur = self.repair.dur,
        cd = self.repair.cd,
        ready = now >= self.repairReadyAt,
        cdLeft = math.max(0, self.repairReadyAt - now),
        active = now < self.repairActiveUntil,
    }
end

function PangMenRoom:useRepair()
    local sk = self:repairSkill()
    if not sk then return { ok = false, reason = '未建造中枢法阵' } end
    if not sk.ready then return { ok = false, reason = '冷却中 ' .. fixed0(sk.cdLeft) .. ' 秒' } end
    self.repairActiveUntil = self.battle.time + sk.dur
    self.repairReadyAt = self.battle.time + sk.cd
    return { ok = true }
end

-- ---------- 每帧 ----------
function PangMenRoom:tick(dt)
    if not self.occupied or not self.alive then return end
    for _, b in ipairs(self.buildings) do
        if b.fn and b.fn.tick then b.fn.tick(self.battle, b, b.params, dt) end
    end
    if self.repair and self.battle.time < self.repairActiveUntil then
        for _, d in ipairs(self.doors) do
            if d.alive then
                d.hp = math.min(d.maxHp, d.hp + d.maxHp * self.repair.pct / 100 * dt)
            end
        end
    end
end

--- 蒲团被攻击：该玩家本局失败。
function PangMenRoom:coreAttacked()
    self.alive = false
end

--- 房间内所有建筑（含门），供光环/前置判断与渲染。
function PangMenRoom:allBuildings()
    local out = {}
    for _, b in ipairs(self.buildings) do out[#out + 1] = b end
    for _, d in ipairs(self.doors) do out[#out + 1] = d.building end
    return out
end

--- 按格子找建筑（含门与蒲团）；指令 upgrade 用坐标定位。
function PangMenRoom:buildingAt(x, y)
    for _, b in ipairs(self:allBuildings()) do
        if b.cell.x == x and b.cell.y == y then return b end
    end
    return nil
end

return PangMenRoom
