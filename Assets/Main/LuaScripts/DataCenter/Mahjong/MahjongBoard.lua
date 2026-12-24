--[[
-- 麻将棋盘算法层（全 Lua 化，对标 C# GameBoard/MatchGrid/MahjongTile/GridCell）
-- 纯逻辑：不碰 UnityEngine；tile.view 由渲染层 MahjongView 挂 GameObject
-- 核心规则（忠实还原 C#）：
--   1. 一张牌占 2x2 格（左上为 parentCell），可多层叠放
--   2. 可选牌(free to match)：上方 4 格的 layer+1 无牌；且左 2 格或右 2 格同层无牌
--   3. 可配对：两张 free 牌图案相同（或同组）
--   4. 填充需保证有解；洗牌需保证重排后有解
-- 数据结构：tiles = { [id]=tile }；每格 cell.objects[layer]/proxies[layer] 指向 tile
--]]
local MahjongBoard = {}
MahjongBoard.__index = MahjongBoard

local function newCell(row, col)
    return { row = row, col = col, objects = {}, proxies = {}, neighbors = nil }
end

--[[ 网格构造：从关卡配置建 cells + tiles ]]
function MahjongBoard.New(levelConfig)
    local self = setmetatable({}, MahjongBoard)
    self.vertSize = levelConfig.vertSize
    self.horSize = levelConfig.horSize
    self.distX = levelConfig.distX or 0
    self.distY = levelConfig.distY or 0
    self.scale = levelConfig.scale or 1
    self.backGround = levelConfig.backGround or 0
    self.fillType = levelConfig.fillType or 2
    self.cells = {}
    self.tiles = {}       -- [id] = tile
    self.tileOrder = {}   -- 稳定的 id 顺序
    self.nextId = 1
    self.possibleMatches = nil
    self.pairCursor = 0
    self.hintPair = nil

    for r = 1, self.vertSize do
        self.cells[r] = {}
        for c = 1, self.horSize do
            self.cells[r][c] = newCell(r, c)
        end
    end
    for r = 1, self.vertSize do
        for c = 1, self.horSize do
            self.cells[r][c].neighbors = self:CalcNeighbors(r, c)
        end
    end
    -- 按配置放牌（cells 里的 row/col 为 0-based）
    for _, def in ipairs(levelConfig.cells) do
        local r, c = def[1] + 1, def[2] + 1
        for _, layer in ipairs(def[3]) do
            if self:InBounds(r, c) then self:CreateTile(r, c, layer) end
        end
    end
    -- 移除奇数张最后一张（对应 C# SetObjectsData）
    local count = #self.tileOrder
    if count % 2 ~= 0 then
        local lastId = self.tileOrder[count]
        self:RemoveTile(lastId)
        table.remove(self.tileOrder)
    end
    for _, id in ipairs(self.tileOrder) do
        self:CacheRawBlockers(self.tiles[id])
    end
    return self
end

function MahjongBoard:InBounds(r, c)
    return r >= 1 and r <= self.vertSize and c >= 1 and c <= self.horSize
end

function MahjongBoard:CalcNeighbors(r, c)
    local g = self
    local function cell(rr, cc) return g:InBounds(rr, cc) and g.cells[rr][cc] or nil end
    return {
        main_1 = cell(r, c), main_2 = cell(r - 1, c),
        main_3 = cell(r - 1, c + 1), main_4 = cell(r, c + 1),
        left_1 = cell(r - 1, c - 1), left_2 = cell(r, c - 1),
        right_1 = cell(r - 1, c + 2), right_2 = cell(r, c + 2),
    }
end

-- 牌：占 2x2（左上 parentCell）；id 可选，撤销恢复时复用原 id
function MahjongBoard:CreateTile(r, c, layer, id)
    local tileId = id or self.nextId
    local tile = {
        id = tileId, row = r, col = c, layer = layer,
        spriteId = 0, groupId = 0, excluded = false,
        occupied = {}, rawOver = {}, rawLeft = {}, rawRight = {},
        view = nil,
    }
    for rr = r, r - 1, -1 do
        for cc = c, c + 1 do
            if self:InBounds(rr, cc) then
                tile.occupied[#tile.occupied + 1] = {rr, cc}
            end
        end
    end
    if #tile.occupied < 4 then return nil end
    for _, p in ipairs(tile.occupied) do
        local cell = self.cells[p[1]][p[2]]
        cell.objects[layer] = tile
        cell.proxies[layer] = tile
    end
    tile.neighbors = self:CalcNeighbors(r, c)
    self.tiles[tileId] = tile
    self.tileOrder[#self.tileOrder + 1] = tileId
    if id then
        if tileId >= self.nextId then self.nextId = tileId + 1 end
    else
        self.nextId = self.nextId + 1
    end
    return tile
end

function MahjongBoard:GetTile(id) return self.tiles[id] end

function MahjongBoard:RemoveTile(id)
    local tile = self.tiles[id]
    if not tile then return end
    for _, p in ipairs(tile.occupied) do
        local cell = self.cells[p[1]][p[2]]
        if cell.objects[tile.layer] == tile then cell.objects[tile.layer] = nil end
        if cell.proxies[tile.layer] == tile then cell.proxies[tile.layer] = nil end
    end
    self.tiles[id] = nil
    for i, v in ipairs(self.tileOrder) do
        if v == id then table.remove(self.tileOrder, i); break end
    end
end

-- GetLayerObject：andProxy=true 用 proxies（含覆盖），否则仅 objects（parentCell==本格）
function MahjongBoard:GetLayerObject(cell, layer, andProxy)
    if not cell then return nil end
    if andProxy then return cell.proxies[layer] or cell.objects[layer] or nil end
    return cell.objects[layer] or nil
end

function MahjongBoard:CacheRawBlockers(t)
    if not t then return end
    local nb = t.neighbors
    t.rawOver, t.rawLeft, t.rawRight = {}, {}, {}
    for _, key in ipairs({"main_1", "main_2", "main_3", "main_4"}) do
        local c = nb[key]
        if self:GetLayerObject(c, t.layer + 1, true) then t.rawOver[#t.rawOver + 1] = c end
    end
    for _, key in ipairs({"left_1", "left_2"}) do
        local c = nb[key]
        if self:GetLayerObject(c, t.layer, true) then t.rawLeft[#t.rawLeft + 1] = c end
    end
    for _, key in ipairs({"right_1", "right_2"}) do
        local c = nb[key]
        if self:GetLayerObject(c, t.layer, true) then t.rawRight[#t.rawRight + 1] = c end
    end
end

-- 是否可选（忠实还原 C# IsFreeToMatch）
function MahjongBoard:IsFreeToMatch(t)
    if not t or t.excluded then return false end
    for _, c in ipairs(t.rawOver) do
        if self:GetLayerObject(c, t.layer + 1, false) then return false end
    end
    local leftBlocked = false
    for _, c in ipairs(t.rawLeft) do
        if self:GetLayerObject(c, t.layer, false) then leftBlocked = true; break end
    end
    if not leftBlocked then return true end
    local rightBlocked = false
    for _, c in ipairs(t.rawRight) do
        if self:GetLayerObject(c, t.layer, false) then rightBlocked = true; break end
    end
    return not rightBlocked
end

function MahjongBoard:GetFreeTiles()
    local out = {}
    for _, id in ipairs(self.tileOrder) do
        local tile = self.tiles[id]
        if tile and self:IsFreeToMatch(tile) then out[#out + 1] = tile end
    end
    return out
end

function MahjongBoard:CanMatch(t1, t2)
    if not t1 or not t2 or t1 == t2 then return false end
    return t1.spriteId == t2.spriteId or (t1.groupId ~= 0 and t1.groupId == t2.groupId)
end

-- 所有可行配对（忠实还原 PossibleMatches）
function MahjongBoard:CalcPossibleMatches()
    local free = self:GetFreeTiles()
    local pairs = {}
    for i = 1, #free do
        for j = i + 1, #free do
            if self:CanMatch(free[i], free[j]) then
                pairs[#pairs + 1] = {a = free[i].id, b = free[j].id}
            end
        end
    end
    self.possibleMatches = pairs
    self.pairCursor = 0
    return pairs
end

function MahjongBoard:GetPossibleMatchCount()
    return self.possibleMatches and #self.possibleMatches or 0
end

function MahjongBoard:NextHint()
    local pairs = self.possibleMatches
    if not pairs or #pairs == 0 then return nil end
    if self.pairCursor >= #pairs then self.pairCursor = 0 end
    self.pairCursor = self.pairCursor + 1
    local p = pairs[self.pairCursor]
    return {self.tiles[p.a], self.tiles[p.b]}
end

-- 消除一对；返回是否胜利
function MahjongBoard:Collect(idA, idB)
    self:RemoveTile(idA)
    self:RemoveTile(idB)
    for _, id in ipairs(self.tileOrder) do self:CacheRawBlockers(self.tiles[id]) end
    self:CalcPossibleMatches()
    return #self.tileOrder == 0
end

-- IsFreeToFill（对应 MahjongTile.IsFreeToFill）
function MahjongBoard:IsFreeToFill(t)
    local nb = t.neighbors
    for _, key in ipairs({"main_1", "main_2", "main_3", "main_4"}) do
        local bl = self:GetLayerObject(nb[key], t.layer + 1, true)
        if bl and not bl.excluded then return false end
    end
    local leftBlocked = false
    for _, key in ipairs({"left_1", "left_2"}) do
        local bl = self:GetLayerObject(nb[key], t.layer, true)
        if bl and not bl.excluded then leftBlocked = true; break end
    end
    if not leftBlocked then return true end
    local rightBlocked = false
    for _, key in ipairs({"right_1", "right_2"}) do
        local bl = self:GetLayerObject(nb[key], t.layer, true)
        if bl and not bl.excluded then rightBlocked = true; break end
    end
    return not rightBlocked
end

function MahjongBoard:GetFreeToFill()
    local out = {}
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if not t.excluded and self:IsFreeToFill(t) then out[#out + 1] = t end
    end
    table.sort(out, function(a, b) return a.layer > b.layer end)
    return out
end

function MahjongBoard:ShuffleTable(t)
    for i = #t, 2, -1 do
        local j = math.random(i)
        t[i], t[j] = t[j], t[i]
    end
end

-- 填充图案：按上层优先两两张分配，保证可解（对标 SetMahjongSprites）
function MahjongBoard:FillSprites(themeSpriteCount)
    local half = #self.tileOrder / 2
    local pool = {}
    for i = 1, half do
        local sid = ((i - 1) % themeSpriteCount) + 1
        pool[#pool + 1] = {sid, sid}
    end
    self:ShuffleTable(pool)
    for _, id in ipairs(self.tileOrder) do self.tiles[id].excluded = false end
    for i = 1, half do
        local free = self:GetFreeToFill()
        if #free < 2 then return false end
        local t1, t2 = free[1], free[2]
        t1.excluded = true; t2.excluded = true
        t1.spriteId, t2.spriteId = pool[i][1], pool[i][2]
        t1.groupId, t2.groupId = 0, 0
    end
    for _, id in ipairs(self.tileOrder) do self.tiles[id].excluded = false end
    self:CalcPossibleMatches()
    return true
end

-- 能否洗牌（对应 CanShuffle）
function MahjongBoard:CanShuffle()
    for _, id in ipairs(self.tileOrder) do self.tiles[id].excluded = false end
    for i = 1, #self.tileOrder, 2 do
        local free = self:GetFreeToFill()
        if #free < 2 then
            for _, id in ipairs(self.tileOrder) do self.tiles[id].excluded = false end
            return false
        end
        free[1].excluded = true; free[2].excluded = true
    end
    for _, id in ipairs(self.tileOrder) do self.tiles[id].excluded = false end
    return true
end

-- 重排图案（对应 ShuffleGridSprites / HardShuffle）
function MahjongBoard:ShuffleSprites()
    -- 收集现有图案对
    local pairsList = {}
    local used = {}
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if not used[id] then
            for _, oid in ipairs(self.tileOrder) do
                local o = self.tiles[oid]
                if oid ~= id and not used[oid] and self:CanMatch(t, o) then
                    pairsList[#pairsList + 1] = {t.spriteId, o.spriteId}
                    used[id] = true; used[oid] = true
                    break
                end
            end
        end
    end
    self:ShuffleTable(pairsList)
    for _, id in ipairs(self.tileOrder) do self.tiles[id].excluded = false end
    local ok = true
    for _, pr in ipairs(pairsList) do
        local free = self:GetFreeToFill()
        if #free < 2 then ok = false; break end
        local t1, t2 = free[1], free[2]
        t1.excluded = true; t2.excluded = true
        t1.spriteId, t2.spriteId = pr[1], pr[2]
        t1.groupId, t2.groupId = 0, 0
    end
    for _, id in ipairs(self.tileOrder) do self.tiles[id].excluded = false end
    self:CalcPossibleMatches()
    return ok
end

function MahjongBoard:HardShuffle() self:ShuffleSprites() end

-- 撤销快照 / 恢复（完整重建格占用、tiles、tileOrder 与遮挡缓存）
function MahjongBoard:Snapshot(score, combo)
    local tiles = {}
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        tiles[#tiles + 1] = {id = id, row = t.row, col = t.col, layer = t.layer,
                             spriteId = t.spriteId, groupId = t.groupId}
    end
    return {score = score, combo = combo or 0, tiles = tiles}
end

function MahjongBoard:Restore(snapshot)
    if not snapshot or not snapshot.tiles then return end
    for r = 1, self.vertSize do
        for c = 1, self.horSize do
            self.cells[r][c].objects = {}
            self.cells[r][c].proxies = {}
        end
    end
    self.tiles = {}
    self.tileOrder = {}
    self.nextId = 1
    for _, rec in ipairs(snapshot.tiles) do
        local t = self:CreateTile(rec.row, rec.col, rec.layer, rec.id)
        if t then
            t.spriteId = rec.spriteId
            t.groupId = rec.groupId
            t.excluded = false
        end
    end
    for _, id in ipairs(self.tileOrder) do self:CacheRawBlockers(self.tiles[id]) end
    self:CalcPossibleMatches()
end

function MahjongBoard:GetTileCount() return #self.tileOrder end

-- 单张牌被点入牌槽后：重算遮挡缓存与可行配对
function MahjongBoard:RecalcAfterRemoval()
    for _, id in ipairs(self.tileOrder) do self:CacheRawBlockers(self.tiles[id]) end
    self:CalcPossibleMatches()
end

-- 仅重排剩余牌的图案（保留每张图案数量；牌槽中的部分牌不受影响）
-- prioritySprites：牌槽中已有图案，优先放到当前可选牌位置，保证可继续配到
function MahjongBoard:ShuffleRemaining(prioritySprites)
    local count = #self.tileOrder
    if count == 0 then return end
    local sprites = {}
    for i, id in ipairs(self.tileOrder) do
        sprites[i] = self.tiles[id].spriteId
    end
    self:ShuffleTable(sprites)

    -- 把牌槽里已有图案优先换到当前可选牌上
    if prioritySprites and #prioritySprites > 0 then
        local idxOf = {}
        for i, id in ipairs(self.tileOrder) do idxOf[id] = i end
        local free = self:GetFreeTiles()
        local usedPos = {}
        for _, rec in ipairs(prioritySprites) do
            local fi = nil
            for i, sid in ipairs(sprites) do
                if sid == rec.spriteId then fi = i; break end
            end
            if fi then
                for _, ft in ipairs(free) do
                    local pos = idxOf[ft.id]
                    if pos and not usedPos[pos] then
                        if pos ~= fi then
                            sprites[fi], sprites[pos] = sprites[pos], sprites[fi]
                        end
                        usedPos[pos] = true
                        break
                    end
                end
            end
        end
    end

    for i, id in ipairs(self.tileOrder) do
        self.tiles[id].spriteId = sprites[i]
    end
    self:RecalcAfterRemoval()
end

return MahjongBoard
