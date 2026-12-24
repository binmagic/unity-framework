--[[
-- [INPUT]: 依赖 BaseClass、PangMenEmitter、PangMenShape、PangMenConfig；profile 需提供 data、bagCols/bagRows、bagSlotsOf/setBagSlots、bagPosOf、canMergeItem/mergeItem、applySale、staging/temp 等接口
-- [OUTPUT]: 储物袋纯逻辑：按形状占格的网格布局、拖拽/交换、合成、售卖、暂存架/临时背包入袋、升级、一键整理、估值
-- [POS]: 局外唯一容器的摆放与操作层，对应 H5 src/game/inventory.js；数量真相在 PangMenProfile，此处只管理「摆在哪、能不能摆、怎么合」
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenEmitter = require "Game.PangMen.DataCenter.PangMenEmitter"
local PangMenShape = require "Game.PangMen.DataCenter.PangMenShape"
local PangMenConfig = require "Game.PangMen.Config.PangMenConfig"

local SHOP = 'shop'
local TREASURE = 'treasure'
local MATERIAL = 'material'
local CURRENCY = 'currency'

local LING_KEY = 'currency:lingShi'

local KIND_ORDER = { shop = 0, material = 1, treasure = 2, currency = -1 }

local UNIT_SHAPE = {
    rows = { { true } },
    w = 1,
    h = 1,
    cells = { { x = 0, y = 0 } },
    key = '1',
}

local PangMenStorageBag = BaseClass("PangMenStorageBag", PangMenEmitter)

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

local function jsTruthy(v)
    if v == nil or v == false then return false end
    if type(v) == 'number' then return v ~= 0 and v == v end
    if type(v) == 'string' then return #v > 0 end
    return true
end

local function jsOr(a, b)
    if jsTruthy(a) then return a end
    return b
end

local function round(n)
    return math.floor(n + 0.5)
end

local function idKey(id)
    local n = toNumber(id)
    if n ~= nil and n == n and n == math.floor(n) then
        return string.format('%.0f', n)
    end
    return tostring(id)
end

local function itemKey(kind, id)
    return kind .. ':' .. idKey(id)
end

local function parseItemKey(key)
    local s
    if key == nil or key == false then s = '' else s = tostring(key) end
    local kind, idStr = s:match('^(%a+):(%d+)$')
    if (kind == 'shop' or kind == 'treasure' or kind == 'material') and idStr then
        return { kind = kind, id = tonumber(idStr) }
    end
    return nil
end

local function normRot(r)
    return ((round(jsOr(toNumber(r), 0)) % 4) + 4) % 4
end

local function shapeAt(shape, rot)
    local s = shape or UNIT_SHAPE
    for _ = 1, normRot(rot) do s = PangMenShape.rotate(s) end
    return s
end

local function copyTable(t)
    local out = {}
    if type(t) == 'table' then
        for k, v in pairs(t) do out[k] = v end
    end
    return out
end

local function sortedNumericKeys(map)
    local nums = {}
    local others = {}
    for k in pairs(map or {}) do
        local n = toNumber(k)
        if n ~= nil and n == n then nums[#nums + 1] = { key = k, n = n }
        else others[#others + 1] = tostring(k) end
    end
    table.sort(nums, function(a, b)
        if a.n == b.n then return tostring(a.key) < tostring(b.key) end
        return a.n < b.n
    end)
    table.sort(others)
    local out = {}
    for _, x in ipairs(nums) do out[#out + 1] = x.key end
    for _, k in ipairs(others) do out[#out + 1] = k end
    return out
end

function PangMenStorageBag:__init(cfg, profile)
    if type(cfg) == 'table' and profile == nil and cfg.cfg and cfg.profile then
        profile = cfg.profile
        cfg = cfg.cfg
    end
    self.cfg = cfg or PangMenConfig:GetInstance()
    self.profile = profile
    self.entries = {}
    self.rows = 0
    self.cols = 0
    self.capacity = 0
    self.lingCount = 0
    self:rebuild()
end

function PangMenStorageBag:__delete()
    self.cfg = nil
    self.profile = nil
    self.entries = nil
    self.rows = nil
    self.cols = nil
    self.capacity = nil
    self.lingCount = nil
end

function PangMenStorageBag:stackableOf(kind, id)
    return jsTruthy(self.cfg:stackableOf(kind, toNumber(id)))
end

function PangMenStorageBag:currencyEntry()
    local row = { shape = UNIT_SHAPE, lingShiPrice = 0, sellLingShi = 0, currencyType = 'spirit_stone' }
    local saved = self.profile:bagPosOf(CURRENCY, 'lingShi')
    return {
        key = LING_KEY,
        kind = CURRENCY,
        id = 'lingShi',
        row = row,
        def = nil,
        name = self.cfg:resourceName('lingShi'),
        category = '货币',
        desc = '坊市购物、解锁职业、挂机燃料都要用它；能在袋子里拖到任意空位，但不能卖、不能合成。',
        count = self.profile:lingShi(),
        buyPrice = 0,
        sellPrice = 0,
        shape = UNIT_SHAPE,
        pos = saved and { x = saved.x, y = saved.y, rot = normRot(saved.rot) } or { x = 0, y = 0, rot = 0 },
        locked = true,
        lockedWhy = 'sell',
        details = {
            { '类别', '货币' },
            { '用途', '坊市 / 解锁职业 / 挂机燃料 / 局内建造' },
            { '售卖', '不可出售' },
        },
    }
end

function PangMenStorageBag:makeEntry(kind, id, count)
    local cfg = self.cfg
    local row = nil
    local def = nil
    local name = ''
    local category = ''
    local desc = ''
    local shape = UNIT_SHAPE
    if kind == SHOP then
        row = cfg:shopOf(id)
        def = cfg:building(id)
        if not def then return nil end
        if not row then
            local it = cfg:item(id)
            if not it then return nil end
            row = {
                id = id,
                itemId = id,
                name = it.name,
                tab = jsOr(it.itemType2, jsOr(it.category, '建筑')),
                category = it.category,
                desc = it.desc,
                shape = it.shape,
                stack = it.stack,
                lingShiPrice = 0,
                sellLingShi = it.sellLingShi,
                tier = it.tier,
                effectKey = it.effectKey,
                effectParams = it.effectParams,
                quality = it.quality,
                icon = it.icon,
                resourceCfgId = it.resourceCfgId,
            }
        end
        name = def.name
        category = jsOr(row.tab, jsOr(row.category, '建筑'))
        desc = def.desc or ''
        shape = row.shape or UNIT_SHAPE
    elseif kind == TREASURE then
        row = cfg:treasure(id)
        if not row then return nil end
        name = row.name
        category = jsOr(row.category, '珍宝')
        desc = row.desc or ''
        shape = row.shape or UNIT_SHAPE
    elseif kind == MATERIAL then
        row = cfg:material(id)
        if not row then return nil end
        name = row.name
        category = jsOr(row.category, '灵材')
        desc = row.desc or ''
        shape = row.shape or UNIT_SHAPE
    end
    local buyPrice = 0
    if row then
        local p = toNumber(row.lingShiPrice) or 0
        if p > 0 then buyPrice = p end
    end
    return {
        key = itemKey(kind, id),
        kind = kind,
        id = id,
        row = row,
        def = def,
        name = name,
        category = category,
        desc = desc,
        shape = shape,
        count = math.max(0, math.floor(toNumber(count) or 0)),
        buyPrice = buyPrice,
        sellPrice = self.cfg:sellPriceOf(kind, id),
        pos = nil,
        details = self:detailsOf(kind, id, row, def),
    }
end

function PangMenStorageBag:detailsOf(kind, id, row, def)
    local cfg = self.cfg
    local out = { { '类别', kind == SHOP and (jsOr(row and row.tab, '建筑')) or (kind == TREASURE and '珍宝' or '灵材') } }
    if kind == SHOP then
        out[#out + 1] = { '局内建造', cfg:priceText(def and def.priceObj) }
    end
    if kind == MATERIAL then
        out[#out + 1] = { '档位', tostring(row and row.tier) .. ' 档（凡 1 → 天 5）' }
        out[#out + 1] = { '用途', '储物袋升级燃料' }
    end
    if kind == TREASURE then
        out[#out + 1] = { '效果键', jsOr(row and row.effectKey, '—') }
    end
    local sh = shapeAt(row and row.shape or UNIT_SHAPE, 0)
    out[#out + 1] = { '占地', sh.w .. ' × ' .. sh.h }
    out[#out + 1] = { '袋内堆叠', self:stackableOf(kind, id) and '可堆叠' or '不可堆叠（每件单独占格）' }
    return out
end

function PangMenStorageBag:rebuild()
    self.cols = self.profile:bagCols()
    self.rows = self.profile:bagRows()
    self.capacity = self.cols * self.rows
    self.lingCount = self.profile:lingShi()
    local entries = {}
    local cur = self:currencyEntry()
    if cur then entries[#entries + 1] = cur end
    for _, kind in ipairs({ SHOP, TREASURE, MATERIAL }) do
        local map
        if kind == SHOP then map = self.profile.data.shop
        elseif kind == TREASURE then map = self.profile.data.treasures
        else map = self.profile.data.materials end
        local keys = sortedNumericKeys(map)
        for _, idRaw in ipairs(keys) do
            local id = toNumber(idRaw)
            local count = math.max(0, round(toNumber(map[idRaw]) or 0))
            if count > 0 then
                local probe = self:makeEntry(kind, id, 1)
                if probe then
                    local stackable = self:stackableOf(kind, id)
                    local saved = self.profile:bagSlotsOf(kind, id)
                    local want
                    if stackable then
                        want = { count }
                    else
                        want = {}
                        for i = 1, count do want[i] = 1 end
                    end
                    for i, n in ipairs(want) do
                        local e
                        if i == 1 then e = probe else e = self:makeEntry(kind, id, n) end
                        if e then
                            local s = saved[i]
                            e.key = itemKey(kind, id) .. '#' .. tostring(i - 1)
                            e.count = n
                            e.stackable = stackable
                            e.slotIndex = i - 1
                            if s and s.x ~= nil and s.y ~= nil then
                                e.pos = { x = s.x, y = s.y, rot = normRot(s.rot) }
                            else
                                e.pos = nil
                            end
                            entries[#entries + 1] = e
                        end
                    end
                end
            end
        end
    end
    self.entries = entries
    self:layout()
    return self.entries
end

function PangMenStorageBag:refresh()
    return self:rebuild()
end

function PangMenStorageBag:occupancy(ignoreKey)
    local grid = {}
    for y = 1, self.rows do grid[y] = {} end
    for _, e in ipairs(self.entries) do
        if e.key ~= ignoreKey and e.pos then
            local s = shapeAt(e.shape, e.pos.rot)
            for _, c in ipairs(s.cells) do
                local x = e.pos.x + c.x
                local y = e.pos.y + c.y
                if y >= 0 and y < self.rows and x >= 0 and x < self.cols then
                    grid[y + 1][x + 1] = e.key
                end
            end
        end
    end
    return grid
end

function PangMenStorageBag:canPlace(entry, x, y, rot, ignoreKey)
    if rot == nil then rot = 0 end
    if ignoreKey == nil then ignoreKey = entry.key end
    local s = shapeAt(entry.shape, rot)
    if x < 0 or y < 0 or x + s.w > self.cols or y + s.h > self.rows then return false end
    local grid = self:occupancy(ignoreKey)
    for _, c in ipairs(s.cells) do
        if grid[y + c.y + 1][x + c.x + 1] then return false end
    end
    return true
end

function PangMenStorageBag:findSpot(entry, ignoreKey)
    if ignoreKey == nil then ignoreKey = entry.key end
    for y = 0, self.rows - 1 do
        for x = 0, self.cols - 1 do
            if self:canPlace(entry, x, y, 0, ignoreKey) then return { x = x, y = y, rot = 0 } end
        end
    end
    return nil
end

function PangMenStorageBag:findNear(entry, x, y, ignoreKey)
    if ignoreKey == nil then ignoreKey = entry.key end
    local cur = entry.pos
    local max = math.max(self.cols, self.rows)
    for r = 0, max do
        for dy = -r, r do
            for dx = -r, r do
                if math.max(math.abs(dx), math.abs(dy)) == r then
                    local nx = x + dx
                    local ny = y + dy
                    if not (cur and cur.x == nx and cur.y == ny) then
                        if self:canPlace(entry, nx, ny, 0, ignoreKey) then
                            return { x = nx, y = ny, rot = 0 }
                        end
                    end
                end
            end
        end
    end
    return nil
end

function PangMenStorageBag:layout()
    for _, e in ipairs(self.entries) do e.overflow = false end
    local cur = nil
    for _, e in ipairs(self.entries) do
        if e.kind == CURRENCY then cur = e; break end
    end
    if cur then
        local kept = cur.pos and self:canPlace(cur, cur.pos.x, cur.pos.y, cur.pos.rot, cur.key)
        if not kept then
            if self:canPlace(cur, 0, 0, 0, cur.key) then
                cur.pos = { x = 0, y = 0, rot = 0 }
            else
                cur.pos = self:findSpot(cur, cur.key)
            end
        end
        if not cur.pos then cur.pos = { x = 0, y = 0, rot = 0 } end
    end
    for _, e in ipairs(self.entries) do
        if e ~= cur then
            if e.pos and self:canPlace(e, e.pos.x, e.pos.y, e.pos.rot, e.key) then
                -- 保留现有位置
            else
                e.pos = nil
            end
        end
    end
    for _, e in ipairs(self.entries) do
        if e.kind ~= CURRENCY and not e.pos then
            e.pos = self:findSpot(e, false)
        end
    end
    for _, e in ipairs(self.entries) do
        if e.kind ~= CURRENCY and not e.pos then e.overflow = true end
    end
    self:persistPositions()
end

function PangMenStorageBag:persistPositions()
    local groups = {}
    local groupOrder = {}
    for _, e in ipairs(self.entries) do
        local gk = itemKey(e.kind, e.id)
        local g = groups[gk]
        if not g then
            g = { kind = e.kind, id = e.id, list = {} }
            groups[gk] = g
            groupOrder[#groupOrder + 1] = gk
        end
        g.list[#g.list + 1] = e
    end
    local live = {}
    for _, gk in ipairs(groupOrder) do
        local g = groups[gk]
        live[gk] = true
        local slots = {}
        for _, e in ipairs(g.list) do
            if e.pos then
                slots[#slots + 1] = { x = e.pos.x, y = e.pos.y, rot = e.pos.rot, n = e.count }
            else
                slots[#slots + 1] = { n = e.count }
            end
        end
        self.profile:setBagSlots(g.kind, g.id, slots)
    end
    local layout = self.profile.data.bagLayout
    if type(layout) == 'table' then
        local keys = {}
        for key in pairs(layout) do keys[#keys + 1] = key end
        for _, key in ipairs(keys) do
            if not live[key] then
                local kind, id = tostring(key):match('^([^:]*):(.*)$')
                if kind then self.profile:setBagSlots(kind, id, {}) end
            end
        end
    end
    self.profile:save(true)
end

function PangMenStorageBag:entryOf(key)
    if key == nil then return nil end
    for _, e in ipairs(self.entries) do
        if e.key == key then return e end
    end
    local parsed = parseItemKey(key)
    if parsed then
        for _, e in ipairs(self.entries) do
            if e.kind == parsed.kind and e.id == parsed.id then return e end
        end
    end
    return nil
end

function PangMenStorageBag:gridCells()
    local grid = {}
    for y = 1, self.rows do grid[y] = {} end
    for _, e in ipairs(self.entries) do
        if e.pos then
            local s = shapeAt(e.shape, e.pos.rot)
            for _, c in ipairs(s.cells) do
                local x = e.pos.x + c.x
                local y = e.pos.y + c.y
                if y >= 0 and y < self.rows and x >= 0 and x < self.cols
                    and grid[y + 1][x + 1] == nil then
                    grid[y + 1][x + 1] = { entry = e, anchor = (c.x == 0 and c.y == 0) }
                end
            end
        end
    end
    return grid
end

function PangMenStorageBag:moveTo(key, x, y, rot)
    if rot == nil then rot = 0 end
    local e = self:entryOf(key)
    if not e then return { ok = false, reason = '物品不在储物袋里' } end
    if not self:canPlace(e, x, y, rot) then return { ok = false, reason = '这里放不下' } end
    e.pos = { x = x, y = y, rot = normRot(rot) }
    self:persistPositions()
    self:emit('change')
    return { ok = true, pos = e.pos }
end

local function cellsOfEntry(e, p)
    local set = {}
    for _, c in ipairs(shapeAt(e.shape, p.rot).cells) do
        set[(p.x + c.x) .. ',' .. (p.y + c.y)] = true
    end
    return set
end

function PangMenStorageBag:dropOn(key, targetKey)
    local a = self:entryOf(key)
    local b = self:entryOf(targetKey)
    if not a or not b or a == b then return { ok = false, reason = '无效的落点' } end
    if a.kind == b.kind and a.id == b.id then
        local preview = self:mergePreview(a)
        if preview.ok then return { ok = true, action = 'merge', preview = preview } end
        return { ok = false, reason = preview.reason }
    end
    local pa = a.pos and { x = a.pos.x, y = a.pos.y, rot = a.pos.rot } or nil
    local pb = b.pos and { x = b.pos.x, y = b.pos.y, rot = b.pos.rot } or nil
    if not pa or not pb then return { ok = false, reason = '物品尚未摆放' } end
    local cellA = cellsOfEntry(a, pb)
    local cellB = cellsOfEntry(b, pa)
    local clash = false
    for k in pairs(cellA) do
        if cellB[k] then clash = true; break end
    end
    a.pos = nil
    b.pos = nil
    local fitA = self:canPlace(a, pb.x, pb.y, 0, false) or self:canPlace(a, pb.x, pb.y, pb.rot, false)
    local fitB = self:canPlace(b, pa.x, pa.y, 0, false) or self:canPlace(b, pa.x, pa.y, pa.rot, false)
    if clash or not fitA or not fitB then
        a.pos = pa
        b.pos = pb
        return { ok = false, reason = '两件物品形状不一致，换不了位置' }
    end
    a.pos = { x = pb.x, y = pb.y, rot = 0 }
    b.pos = { x = pa.x, y = pa.y, rot = 0 }
    self:persistPositions()
    self:emit('change')
    return { ok = true, action = 'swap' }
end

function PangMenStorageBag:mergePreview(entry)
    local chk = self.profile:canMergeItem(entry.kind, entry.id)
    if not chk.ok then return chk end
    local target = self.profile:marketRow(entry.kind, chk.target)
    local targetName = target and target.name
    if not jsTruthy(targetName) then
        local b = self.cfg:building(chk.target)
        targetName = b and b.name
    end
    if not jsTruthy(targetName) then targetName = '#' .. tostring(chk.target) end
    local out = copyTable(chk)
    out.name = entry.name
    out.targetName = targetName
    out.fromCells = #(entry.shape.cells or {})
    local tshape = (target and target.shape) or UNIT_SHAPE
    out.toCells = #(tshape.cells or {})
    return out
end

function PangMenStorageBag:doMerge(key, targetKey)
    local e = self:entryOf(key)
    if not e then return { ok = false, reason = '物品不在储物袋里' } end
    local hasTarget = jsTruthy(targetKey)
    local t = hasTarget and self:entryOf(targetKey) or nil
    if hasTarget and (not t or t == e or t.kind ~= e.kind or t.id ~= e.id) then
        return { ok = false, reason = '无效的合成目标' }
    end
    local preview = self:mergePreview(e)
    if not preview.ok then return preview end
    local anchor
    if t and t.pos then
        anchor = { x = t.pos.x, y = t.pos.y, rot = t.pos.rot }
    elseif e.pos then
        anchor = { x = e.pos.x, y = e.pos.y, rot = e.pos.rot }
    end
    local order = { e }
    if t then order[#order + 1] = t end
    for _, x in ipairs(self.entries) do
        if x ~= e and x ~= t and x.kind == e.kind and x.id == e.id then
            order[#order + 1] = x
        end
    end
    local remain = preview.need
    local kept = {}
    local keptOrder = {}
    for _, x in ipairs(self.entries) do
        kept[x.key] = x
        keptOrder[#keptOrder + 1] = x.key
    end
    for _, x in ipairs(order) do
        if remain <= 0 then break end
        local take = math.min(x.count, remain)
        if take >= x.count then
            kept[x.key] = nil
        else
            local copy = copyTable(x)
            copy.count = x.count - take
            kept[x.key] = copy
        end
        remain = remain - take
    end
    local res = self.profile:mergeItem(e.kind, e.id)
    if not res.ok then return res end
    self.entries = {}
    for _, k in ipairs(keptOrder) do
        local v = kept[k]
        if v then self.entries[#self.entries + 1] = v end
    end
    self:persistPositions()
    self:rebuild()
    local producedList = {}
    for _, x in ipairs(self.entries) do
        if x.kind == e.kind and x.id == res.target then producedList[#producedList + 1] = x end
    end
    local produced = producedList[#producedList]
    if produced and anchor then
        local rot = anchor.rot or 0
        local spot
        if self:canPlace(produced, anchor.x, anchor.y, rot, produced.key) then
            spot = { x = anchor.x, y = anchor.y, rot = rot }
        else
            spot = self:findNear(produced, anchor.x, anchor.y, produced.key) or self:findSpot(produced)
        end
        if spot then
            produced.pos = { x = spot.x, y = spot.y, rot = spot.rot or 0 }
            self:persistPositions()
        end
    end
    self:rebuild()
    self:emit('change')
    return { ok = true, target = res.target, need = res.need, anchor = anchor }
end

function PangMenStorageBag:sell(key, qty)
    if key == LING_KEY then return { ok = false, reason = '灵石是货币，不能出售' } end
    local e = self:entryOf(key)
    if not e then return { ok = false, reason = '物品不在储物袋里' } end
    local sellPrice = toNumber(e.sellPrice) or 0
    local price = sellPrice > 0 and sellPrice or 0
    local res = self.profile:applySale(e.kind, e.id, qty, price)
    if not res.ok then return res end
    self:rebuild()
    self:emit('change', {
        key = key,
        qty = math.floor(toNumber(qty) or 0),
        gained = res.gained,
        discarded = res.discarded,
    })
    return res
end

function PangMenStorageBag:placeFromStaging(stagingEntry)
    local kind = stagingEntry.kind
    local id = toNumber(stagingEntry.id)
    local tmp = self:makeEntry(kind, id, 1)
    if not tmp then return { ok = false, reason = '暂存架上的物品没有配置' } end
    local stackable = self:stackableOf(kind, id)
    local have = self.profile:stagingCountOf(kind, id)
    if have <= 0 then return { ok = false, reason = '暂存架里没有这件东西' } end
    local count = stackable and have or 1
    local hasTile = false
    for _, e in ipairs(self.entries) do
        if e.kind == kind and e.id == id then hasTile = true; break end
    end
    local spot = nil
    if not (stackable and hasTile) then
        spot = self:findSpot(tmp)
        if not spot then return { ok = false, reason = '储物袋已满：整理 / 升级 / 先卖出', full = true } end
    end
    local take = self.profile:stagingTake(kind, id, count)
    if not take.ok then return take end
    self.profile:addToBag(kind, id, count)
    if not stackable then
        local slots = self.profile:bagSlotsOf(kind, id)
        slots[#slots + 1] = { x = spot.x, y = spot.y, rot = 0, n = 1 }
        self.profile:setBagSlots(kind, id, slots)
    end
    self:rebuild()
    self:emit('change')
    return { ok = true, stacked = stackable, count = count }
end

function PangMenStorageBag:placeFromTemp(tempEntry)
    local kind = tempEntry.kind
    local id = toNumber(tempEntry.id)
    local tmp = self:makeEntry(kind, id, 1)
    if not tmp then return { ok = false, reason = '临时背包里的物品没有配置' } end
    local stackable = self:stackableOf(kind, id)
    local hasTile = false
    for _, e in ipairs(self.entries) do
        if e.kind == kind and e.id == id then hasTile = true; break end
    end
    local spot = nil
    if not (stackable and hasTile) then
        spot = self:findSpot(tmp)
        if not spot then return { ok = false, reason = '储物袋已满：整理 / 升级 / 先卖出', full = true } end
    end
    local take = self.profile:tempBagTake(kind, id, 1)
    if not take.ok then return take end
    self.profile:addToBag(kind, id, 1)
    if not stackable then
        local slots = self.profile:bagSlotsOf(kind, id)
        slots[#slots + 1] = { x = spot.x, y = spot.y, rot = 0, n = 1 }
        self.profile:setBagSlots(kind, id, slots)
    end
    self:rebuild()
    self:emit('change')
    return { ok = true, stacked = stackable }
end

function PangMenStorageBag:upgrade()
    local before = self.profile:bagCells()
    local res = self.profile:upgradeBag()
    if not res.ok then return res end
    self:rebuild()
    self:emit('change')
    local out = copyTable(res)
    out.before = before
    out.after = self.profile:bagCells()
    return out
end

function PangMenStorageBag:autoArrange()
    local items = {}
    local overflow = {}
    for _, e in ipairs(self.entries) do
        if e.kind ~= CURRENCY then
            if e.pos then items[#items + 1] = e else overflow[#overflow + 1] = e end
        end
    end
    local function rank(e)
        local r = KIND_ORDER[e.kind]
        if r == nil then return 9 end
        return r
    end
    local sorted = {}
    for _, e in ipairs(items) do sorted[#sorted + 1] = e end
    for _, e in ipairs(overflow) do sorted[#sorted + 1] = e end
    table.sort(sorted, function(a, b)
        local d = rank(a) - rank(b)
        if d ~= 0 then return d < 0 end
        d = #(b.shape.cells or {}) - #(a.shape.cells or {})
        if d ~= 0 then return d < 0 end
        d = (toNumber(b.row and b.row.tier) or 0) - (toNumber(a.row and a.row.tier) or 0)
        if d ~= 0 then return d < 0 end
        d = (toNumber(a.id) or 0) - (toNumber(b.id) or 0)
        if d ~= 0 then return d < 0 end
        d = (toNumber(a.slotIndex) or 0) - (toNumber(b.slotIndex) or 0)
        return d < 0
    end)
    for _, e in ipairs(self.entries) do
        if e.kind ~= CURRENCY then e.pos = nil end
    end
    local failed = 0
    for _, e in ipairs(sorted) do
        local spot = self:findSpot(e, false)
        if spot then
            e.pos = spot
        else
            failed = failed + 1
            e.overflow = true
        end
    end
    self:persistPositions()
    self:rebuild()
    self:emit('change')
    return { ok = true, moved = #sorted - failed, failed = failed }
end

function PangMenStorageBag:totalValue()
    local sum = 0
    for _, e in ipairs(self.entries) do
        local price = toNumber(e.sellPrice) or 0
        local count = toNumber(e.count) or 0
        sum = sum + price * count
    end
    return sum
end

PangMenStorageBag.SHOP = SHOP
PangMenStorageBag.TREASURE = TREASURE
PangMenStorageBag.MATERIAL = MATERIAL
PangMenStorageBag.CURRENCY = CURRENCY
PangMenStorageBag.LING_KEY = LING_KEY
PangMenStorageBag.itemKey = itemKey
PangMenStorageBag.parseItemKey = parseItemKey
PangMenStorageBag.shapeAt = shapeAt
PangMenStorageBag.UNIT_SHAPE = UNIT_SHAPE
PangMenStorageBag.Inventory = PangMenStorageBag

return PangMenStorageBag
