--[[
-- [INPUT]: 依赖 BaseClass、PangMenRng；cfg 提供 dungeon(id) 与 parsePoints，level 提供尺寸/怪物出生点/洞府摆放/玩家数
-- [OUTPUT]: 关卡地图：按洞府 gridArray 盖墙/内部/蒲团/门，生成房间、出生点、格子类型、BFS 寻路与校验告警
-- [POS]: 对局地图模型，对应 H5 src/game/map.js；后续 Room/Battle/AI 共用
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenRng = require "Game.PangMen.DataCenter.PangMenRng"

local PangMenMap = BaseClass("PangMenMap")

local T = {
    FLOOR = 0,
    WALL = 1,
    INTERIOR = 2,
    CORE = 4,
    ENTRANCE = 5,
}

PangMenMap.T = T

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

local function isArray(t)
    if type(t) ~= 'table' then return false end
    local n = #t
    for k in pairs(t) do
        if type(k) ~= 'number' or k ~= math.floor(k) or k < 1 or k > n then return false end
    end
    return true
end

function PangMenMap:__init(cfg, level, rng)
    self.cfg = cfg
    self.level = level
    self.rng = rng or PangMenRng.New(1)
    self.rooms = {}
    self.warnings = {}
    self:build()
end

function PangMenMap:__delete()
    self.cfg = nil
    self.level = nil
    self.rng = nil
    self.rooms = nil
    self.warnings = nil
    self.mapId = nil
    self.w = nil
    self.h = nil
    self.tiles = nil
    self.spawns = nil
end

function PangMenMap:build()
    local lv = self.level or {}
    self.mapId = toNumber(lv.id) or 0
    self.w = math.max(1, round(toNumber(lv.column) or 1))
    self.h = math.max(1, round(toNumber(lv.row) or 1))
    self.tiles = {}
    for i = 1, self.w * self.h do self.tiles[i] = T.FLOOR end

    self.spawns = {}
    local spawns = lv.monsters
    if not isArray(spawns) then spawns = self.cfg:parsePoints(lv.monsterPoint) end
    for _, s in ipairs(spawns or {}) do
        self.spawns[#self.spawns + 1] = { x = toNumber(s.x) or 0, y = toNumber(s.y) or 0 }
    end

    local houses = lv.houses
    if not isArray(houses) then houses = self.cfg:parsePoints(lv.housePoint, true) end
    for _, h in ipairs(houses or {}) do
        local id = toNumber(h.id) or 0
        local def = self.cfg:dungeon(id)
        if not def or not def.rows or def.rows == 0 then
            self.warnings[#self.warnings + 1] = '洞府 ' .. tostring(id) .. ' 在洞府表中不存在或 gridArray 为空'
        else
            self:stampDungeon(def, toNumber(h.x) or 0, toNumber(h.y) or 0)
        end
    end

    for _, s in ipairs(self.spawns) do
        if not self:inBounds(s.x, s.y) or self:type(s.x, s.y) ~= T.FLOOR then
            self.warnings[#self.warnings + 1] = '出生点 (' .. tostring(s.x) .. ',' .. tostring(s.y) .. ') 不在洞外地面上'
        end
    end
    self:validate()
end

--- 把洞府 gridArray 盖到地图 (ox, oy)，并建出房间对象。
function PangMenMap:stampDungeon(def, ox, oy)
    local grid = def.grid
    local gh = #grid
    local gw = grid[1] and #grid[1] or 0
    local room = {
        id = def.id,
        name = def.name,
        def = def,
        x = ox + 1,
        y = oy + 1,
        w = math.max(1, gw - 2),
        h = math.max(1, gh - 2),
        block = { x0 = ox, y0 = oy, x1 = ox + gw - 1, y1 = oy + gh - 1 },
        core = nil,
        entrances = {},
        slots = {},
    }
    for gy = 0, gh - 1 do
        local row = grid[gy + 1] or ''
        for gx = 0, gw - 1 do
            local x = ox + gx
            local y = oy + gy
            if not self:inBounds(x, y) then
                self.warnings[#self.warnings + 1] = '洞府 ' .. tostring(def.id) .. ' 的格 (' .. gx .. ',' .. gy .. ') 超出地图'
            else
                local ch = row:sub(gx + 1, gx + 1)
                if ch == '1' then
                    self:set(x, y, T.WALL)
                elseif ch == '2' then
                    self:set(x, y, T.INTERIOR)
                    room.slots[#room.slots + 1] = { x = x, y = y }
                elseif ch == '3' then
                    self:set(x, y, T.CORE)
                    room.core = { x = x, y = y }
                elseif ch == '4' then
                    self:set(x, y, T.ENTRANCE)
                    room.entrances[#room.entrances + 1] = self:doorInfo(gx, gy, gw, gh, x, y)
                end
            end
        end
    end
    if not room.core then
        self.warnings[#self.warnings + 1] = '洞府 ' .. tostring(def.id) .. ' 没有蒲团格'
    end
    self.rooms[#self.rooms + 1] = room
    return room
end

--- 门在 gridArray 的哪条边：side/off/门格/内格/外格。
function PangMenMap:doorInfo(gx, gy, gw, gh, x, y)
    local side = gx == 0 and 'L' or (gx == gw - 1 and 'R' or (gy == 0 and 'T' or 'B'))
    local off = (side == 'T' or side == 'B') and gx or gy
    local inner
    if side == 'L' then
        inner = { x = x + 1, y = y }
    elseif side == 'R' then
        inner = { x = x - 1, y = y }
    elseif side == 'T' then
        inner = { x = x, y = y + 1 }
    else
        inner = { x = x, y = y - 1 }
    end
    local outer
    if side == 'L' then
        outer = { x = x - 1, y = y }
    elseif side == 'R' then
        outer = { x = x + 1, y = y }
    elseif side == 'T' then
        outer = { x = x, y = y - 1 }
    else
        outer = { x = x, y = y + 1 }
    end
    return { side = side, off = off, door = { x = x, y = y }, inner = inner, outer = outer }
end

function PangMenMap:inBounds(x, y)
    return x >= 0 and y >= 0 and x < self.w and y < self.h
end

function PangMenMap:index(x, y)
    return y * self.w + x + 1
end

function PangMenMap:type(x, y)
    if not self:inBounds(x, y) then return T.WALL end
    local v = self.tiles[self:index(x, y)]
    if v == nil then return T.FLOOR end
    return v
end

function PangMenMap:set(x, y, t)
    if self:inBounds(x, y) then self.tiles[self:index(x, y)] = t end
end

--- 该格属于哪个房间（含洞壁外框）。
function PangMenMap:roomAt(x, y)
    for _, r in ipairs(self.rooms) do
        if x >= r.block.x0 and x <= r.block.x1 and y >= r.block.y0 and y <= r.block.y1 then
            return r
        end
    end
    return nil
end

function PangMenMap:slotAt(room, x, y)
    for _, s in ipairs(room.slots) do
        if s.x == x and s.y == y then return s end
    end
    return nil
end

--- 以 (cx,cy) 为中心由近及远找 n 个洞外地面格，用于开局站位。
function PangMenMap:floorCellsNear(cx, cy, n)
    local out = {}
    local maxR = math.max(self.w, self.h)
    local r = 0
    while r <= maxR and #out < n do
        local ring = {}
        for dy = -r, r do
            for dx = -r, r do
                if math.max(math.abs(dx), math.abs(dy)) == r then
                    local x = cx + dx
                    local y = cy + dy
                    if self:inBounds(x, y) and self:type(x, y) == T.FLOOR then
                        ring[#ring + 1] = {
                            x = x,
                            y = y,
                            d = math.sqrt(dx * dx + dy * dy),
                            order = #ring + 1,
                        }
                    end
                end
            end
        end
        table.sort(ring, function(a, b)
            if a.d == b.d then return a.order < b.order end
            return a.d < b.d
        end)
        for _, c in ipairs(ring) do
            if #out >= n then break end
            out[#out + 1] = { x = c.x, y = c.y }
        end
        r = r + 1
    end
    return out
end

--- BFS 寻路：passable(x,y) 决定哪些格可走；返回不含起点、含终点的格子数组，不可达返回 nil。
function PangMenMap:findPath(from, to, passable)
    if from.x == to.x and from.y == to.y then return {} end
    local w = self.w
    local start = self:index(from.x, from.y)
    local goal = self:index(to.x, to.y)
    local prev = {}
    local queue = { start }
    prev[start] = start
    local dirs = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
    local qi = 1
    while qi <= #queue do
        local cur = queue[qi]
        qi = qi + 1
        if cur == goal then break end
        local zero = cur - 1
        local cx = zero % w
        local cy = math.floor(zero / w)
        for _, d in ipairs(dirs) do
            local nx = cx + d[1]
            local ny = cy + d[2]
            if self:inBounds(nx, ny) then
                local ni = self:index(nx, ny)
                if prev[ni] == nil then
                    if passable(nx, ny) then
                        prev[ni] = cur
                        queue[#queue + 1] = ni
                    end
                end
            end
        end
    end
    if prev[goal] == nil then return nil end
    local path = {}
    local cur = goal
    while cur ~= start do
        local zero = cur - 1
        path[#path + 1] = { x = zero % w, y = math.floor(zero / w) }
        cur = prev[cur]
    end
    local i, j = 1, #path
    while i < j do
        path[i], path[j] = path[j], path[i]
        i = i + 1
        j = j - 1
    end
    return path
end

function PangMenMap:validate()
    local function warn(m) self.warnings[#self.warnings + 1] = m end
    if #self.rooms == 0 then
        warn('关卡 ' .. tostring(self.mapId) .. ' 没有摆放任何洞府')
    else
        local n = toNumber(self.level and self.level.playerNum)
        if n == nil or n == 0 or n ~= n then n = 6 end
        local playerNum = math.max(1, round(n))
        if #self.rooms < playerNum then
            warn('房间数 ' .. #self.rooms .. ' 少于 ' .. playerNum)
        end
    end
    if #self.spawns == 0 then
        warn('关卡 ' .. tostring(self.mapId) .. ' 没有可用的怪物出生点')
    end
    for _, r in ipairs(self.rooms) do
        if not r.core then
            warn('房间 ' .. tostring(r.id) .. ' 缺少蒲团格')
        else
            if self:type(r.core.x, r.core.y) ~= T.CORE then
                warn('房间 ' .. tostring(r.id) .. ' 蒲团格越界')
            end
            if #r.entrances == 0 then
                warn('房间 ' .. tostring(r.id) .. ' 没有门')
            end
            local function inside(x, y)
                local t = self:type(x, y)
                return (t == T.INTERIOR or t == T.CORE or t == T.ENTRANCE) and self:roomAt(x, y) == r
            end
            for _, e in ipairs(r.entrances) do
                if self:type(e.door.x, e.door.y) ~= T.ENTRANCE then
                    warn('房间 ' .. tostring(r.id) .. ' 门格 (' .. tostring(e.door.x) .. ',' .. tostring(e.door.y) .. ') 不在洞壁上')
                end
                if self:type(e.inner.x, e.inner.y) ~= T.INTERIOR then
                    warn('房间 ' .. tostring(r.id) .. ' 门内格越界')
                end
                if not self:findPath(e.inner, r.core, inside) then
                    warn('房间 ' .. tostring(r.id) .. ' 的门 ' .. tostring(e.side) .. ':' .. tostring(e.off) .. ' 无法通往蒲团')
                end
                if self:type(e.outer.x, e.outer.y) ~= T.FLOOR then
                    warn('房间 ' .. tostring(r.id) .. ' 门外格 (' .. tostring(e.outer.x) .. ',' .. tostring(e.outer.y) .. ') 不是洞外地面')
                else
                    for _, s in ipairs(self.spawns) do
                        if not self:findPath(s, e.outer, function(x, y) return self:type(x, y) == T.FLOOR end) then
                            warn('房间 ' .. tostring(r.id) .. ' 门 ' .. tostring(e.side) .. ':' .. tostring(e.off) .. ' 从出生点 (' .. tostring(s.x) .. ',' .. tostring(s.y) .. ') 不可达')
                        end
                    end
                end
            end
            for _, s in ipairs(r.slots) do
                if self:type(s.x, s.y) ~= T.INTERIOR then
                    warn('房间 ' .. tostring(r.id) .. ' 建造格 (' .. tostring(s.x) .. ',' .. tostring(s.y) .. ') 与门/蒲团重叠')
                end
            end
            if #r.slots == 0 then
                warn('房间 ' .. tostring(r.id) .. ' 没有可用建造格')
            end
        end
    end
end

return PangMenMap
