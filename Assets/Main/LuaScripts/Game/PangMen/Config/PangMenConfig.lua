--[[
-- [INPUT]: 依赖 LocalController 懒加载 PangMen_* 配置表、PangMenShape.parse、框架 BaseClass/Singleton
-- [OUTPUT]: PangMenConfig 单例，提供 H5 src/core/config.js 等价的表索引、派生数据、解析函数与校验
-- [POS]: 旁门仙路配置访问层，只做数据归一与查询，不含 UI/存档/网络；对应迁移方案 Game/Config
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenShape = require "Game.PangMen.DataCenter.PangMenShape"
local PangMenConfig = BaseClass("PangMenConfig", Singleton)

-- ============================================================
-- 基础工具（保持与 H5 core/config.js 的 Number / trim / 对象语义一致）
-- ============================================================

local function trim(value)
    if value == nil then return '' end
    local s = tostring(value)
    return s:match('^%s*(.-)%s*$') or ''
end

local function round(n)
    return math.floor(n + 0.5)
end

-- JS Number(v)：undefined/nil -> NaN(本函数返回 nil)，空串 -> 0，布尔 -> 0/1
local function jsNumber(value)
    if value == nil then return nil end
    if type(value) == 'boolean' then return value and 1 or 0 end
    if type(value) == 'table' then return nil end
    local s = trim(value)
    if s == '' then return 0 end
    local n = tonumber(s)
    if n == nil or n ~= n or n == math.huge or n == -math.huge then return nil end
    return n
end

-- 源码 num(v, def)：Number() 后不是有限数才回落 def
local function num(value, def)
    local n = jsNumber(value)
    if n == nil then return def ~= nil and def or 0 end
    return n
end

local function toBool(value)
    if value == nil then value = '' end
    local s = trim(value):upper()
    return s == 'TRUE' or s == '1'
end

local function split(str, sepPattern)
    local s = tostring(str)
    local out = {}
    local start = 1
    while true do
        local i = s:find(sepPattern, start)
        if not i then
            out[#out + 1] = s:sub(start)
            break
        end
        out[#out + 1] = s:sub(start, i - 1)
        start = i + 1
    end
    return out
end

local function splitLiteral(str, sep)
    local s = tostring(str)
    local out = {}
    local start = 1
    while true do
        local i = s:find(sep, start, true)
        if not i then
            out[#out + 1] = s:sub(start)
            break
        end
        out[#out + 1] = s:sub(start, i - 1)
        start = i + #sep
    end
    return out
end

local function isArray(t)
    if type(t) ~= 'table' then return false end
    local count = 0
    for k in pairs(t) do
        if type(k) ~= 'number' then return false end
        count = count + 1
    end
    return count > 0 and count == #t
end

-- H5 的 #{} 列在构建期已转成 Lua 表；这里兼容旧字符串解析出的表
local function toObject(value)
    if type(value) == 'table' and not isArray(value) then return value end
    return nil
end

local function sortedKeys(tbl)
    local keys = {}
    for k in pairs(tbl) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
        local na, nb = tonumber(a), tonumber(b)
        if na and nb then return na < nb end
        if na then return true end
        if nb then return false end
        return tostring(a) < tostring(b)
    end)
    return keys
end

local function objectItems(obj)
    if type(obj) ~= 'table' then return nil end
    if type(obj.items) == 'table' then return obj.items end
    local out = {}
    for _, k in ipairs(sortedKeys(obj)) do out[#out + 1] = obj[k] end
    return out
end

local function listValues(value)
    local obj = toObject(value)
    if obj then
        local items = objectItems(obj)
        local out = {}
        if items then
            for i = 1, #items do
                local s = trim(items[i])
                if s ~= '' then out[#out + 1] = s end
            end
        end
        return out
    end
    local out = {}
    for _, part in ipairs(split(value or '', '[|,]')) do
        local s = trim(part)
        if s ~= '' then out[#out + 1] = s end
    end
    return out
end

local function numList(value)
    local obj = toObject(value)
    local parts
    if obj then
        parts = objectItems(obj) or {}
    else
        parts = split(value or '', ',')
    end
    local out = {}
    for i = 1, #parts do
        local s = trim(parts[i])
        if s ~= '' then
            local n = jsNumber(s)
            if n ~= nil then out[#out + 1] = n end
        end
    end
    return out
end

local function normCurrency(value)
    local s = trim(value or ''):lower()
    if s == 'ad' or s == 'both' then return s end
    return 'spirit_stone'
end

local function firstNonEmpty(...)
    local n = select('#', ...)
    for i = 1, n do
        local v = select(i, ...)
        if v ~= nil and v ~= '' then return v end
    end
    return ''
end

local function maxList(list)
    local m = nil
    for i = 1, #list do
        if m == nil or list[i] > m then m = list[i] end
    end
    return m
end

local function clamp(n, lo, hi)
    if n < lo then return lo end
    if n > hi then return hi end
    return n
end

local function strId(value)
    if type(value) == 'number' then
        local i = math.tointeger and math.tointeger(value)
        if i then return tostring(i) end
    end
    return tostring(value)
end

local function endsWith(s, suffix)
    return #s >= #suffix and s:sub(-#suffix) == suffix
end

-- ============================================================
-- 解析函数（对应 config.js 的 export function）
-- ============================================================

local function parseCostList(value)
    local items = {}
    local ad = false
    local function add(id, n)
        if id ~= nil and n ~= nil then items[#items + 1] = { id = id, n = n } end
    end
    local obj = toObject(value)
    if obj then
        if type(obj.items) == 'table' then
            local parts = obj.items
            for i = 1, #parts do
                local part = parts[i]
                if type(part) == 'table' then
                    local n = part.n
                    if n == nil then n = part.count end
                    add(jsNumber(part.id), jsNumber(n))
                else
                    local sub = parseCostList(part)
                    for j = 1, #sub.items do items[#items + 1] = sub.items[j] end
                    ad = ad or sub.ad
                end
            end
        else
            for _, k in ipairs(sortedKeys(obj)) do
                local v = obj[k]
                local sk = tostring(k)
                if sk:lower() == 'ad' or sk == '0' then
                    ad = ad or ((jsNumber(v) or 0) ~= 0)
                else
                    add(jsNumber(k), jsNumber(v))
                end
            end
        end
        return { items = items, ad = ad }
    end
    for _, part in ipairs(split(value or '', '[|,]')) do
        local t = trim(part)
        if t ~= '' then
            if t:lower() == 'ad' then
                ad = true
            else
                local id, n = t:match('^(%d+)%s*%-%s*(%d+%.?%d*)$')
                if id then add(tonumber(id), tonumber(n)) end
            end
        end
    end
    return { items = items, ad = ad }
end

local function costAmount(list, id)
    local n = 0
    local want = jsNumber(id)
    if want == nil then return n end
    for i = 1, #list.items do
        local p = list.items[i]
        if p.id == want then n = n + p.n end
    end
    return n
end

local function parsePrice(value)
    local out = { ling = 0, shen = 0 }
    local function add(id, val)
        if id == nil or val == nil then return end
        if id == 90002 then
            out.ling = out.ling + val
        elseif id == 90003 then
            out.shen = out.shen + val
        else
            out[id] = (out[id] or 0) + val
        end
    end
    if not value then return out end
    local obj = toObject(value)
    if obj then
        if type(obj.items) == 'table' then
            local parts = obj.items
            for i = 1, #parts do
                local part = parts[i]
                local sub = parsePrice(type(part) == 'table' and part or tostring(part))
                out.ling = out.ling + sub.ling
                out.shen = out.shen + sub.shen
                for k, v in pairs(sub) do
                    if k ~= 'ling' and k ~= 'shen' then
                        out[k] = (out[k] or 0) + (jsNumber(v) or 0)
                    end
                end
            end
        else
            for _, k in ipairs(sortedKeys(obj)) do
                local sk = tostring(k)
                if sk:lower() ~= 'ad' then
                    add(jsNumber(k), jsNumber(obj[k]))
                end
            end
        end
        return out
    end
    for _, part in ipairs(split(value, '[|,]')) do
        local t = trim(part)
        if t ~= '' and t ~= '0' and t:lower() ~= 'ad' then
            local key, val = t:match('^([A-Za-z]+)_([%d%.]+)$')
            if key then
                key = key:lower()
                local n = tonumber(val)
                if key == 'ling' then
                    out.ling = out.ling + n
                elseif key == 'shen' then
                    out.shen = out.shen + n
                else
                    out[key] = (out[key] or 0) + n
                end
            else
                local id, n = t:match('^(%d+)%-([%d%.]+)$')
                if id then add(tonumber(id), tonumber(n)) end
            end
        end
    end
    return out
end

local function parseParams(value)
    if value == nil or value == '' then return {} end
    local obj = toObject(value)
    local parts
    if obj then
        parts = objectItems(obj) or {}
    else
        parts = split(value, '[|,]')
    end
    local out = {}
    for i = 1, #parts do
        local part = parts[i]
        if type(part) == 'number' then
            if part == part and part ~= math.huge and part ~= -math.huge then out[#out + 1] = part end
        else
            for _, token in ipairs(split(part or '', '[|,]')) do
                local t = trim(token)
                local n
                if t == '' then n = 0 else n = jsNumber(t) end
                if n ~= nil then out[#out + 1] = n end
            end
        end
    end
    return out
end

local function parseSpeed(value)
    local raw = trim(value or '')
    if raw == '' then return 1 end
    local n = jsNumber(raw)
    if n ~= nil and n >= 0 then return n end
    return 1
end

local function parseFrameList(value)
    local out = {}
    local set = {}
    for _, part in ipairs(split(value or '', ',')) do
        local t = trim(part)
        if t ~= '' then
            local a, b = t:match('^(%d+)%s*%-%s*(%d+)$')
            if a then
                a, b = tonumber(a), tonumber(b)
                if a > b then a, b = b, a end
                for i = a, b do
                    if not set[i] then set[i] = true; out[#out + 1] = i end
                end
            elseif t:match('^%d+$') then
                local n = tonumber(t)
                if not set[n] then set[n] = true; out[#out + 1] = n end
            end
        end
    end
    table.sort(out)
    return out
end

local function parseFrameRows(value, rows)
    local raw = trim(value or '')
    local groups = {}
    if raw ~= '' then
        for i, part in ipairs(split(raw, '|')) do groups[i] = parseFrameList(part) end
    end
    local out = {}
    for r = 1, rows do
        local g = groups[r]
        out[r] = g and #g > 0 and g or false
    end
    return out
end

local DIRS8 = { 'S', 'SW', 'W', 'NW', 'N', 'NE', 'E', 'SE' }

local function dirOrderOf(idx, rows)
    local order = {}
    for i = 1, math.min(#DIRS8, rows) do order[i] = DIRS8[i] end
    local function set(row, dir)
        if row ~= nil and row >= 0 and row < rows then order[row + 1] = dir end
    end
    set(idx.down, 'S')
    set(idx.up, 'N')
    set(idx.left, 'W')
    set(idx.right, 'E')
    return order
end

local function isDir(d)
    return d == 'S' or d == 'SW' or d == 'W' or d == 'NW' or d == 'N' or d == 'NE' or d == 'E' or d == 'SE'
end

-- ============================================================
-- 读取 LocalController 表
-- ============================================================

local function readTableRows(tableName)
    local tbl = LocalController:instance():getTable(tableName)
    if not tbl or not tbl.index or not tbl.data then return {} end
    local headers = {}
    for col, info in pairs(tbl.index) do
        headers[info[1]] = col
    end
    local function build(raw)
        local row = {}
        for i, col in pairs(headers) do row[col] = raw[i] end
        return row
    end
    local rows = {}
    local seen = {}
    if type(tbl.order) == 'table' then
        for _, key in ipairs(tbl.order) do
            local raw = tbl.data[key]
            if raw then
                rows[#rows + 1] = build(raw)
                seen[key] = true
            end
        end
    end
    for key, raw in pairs(tbl.data) do
        if not seen[key] then rows[#rows + 1] = build(raw) end
    end
    return rows
end

-- ============================================================
-- 单例生命周期
-- ============================================================

function PangMenConfig:__init()
    self.consts = {}
    self.resourceById = {}
    self.resourceList = {}
    self.itemById = {}
    self.itemList = {}
    self.buildingById = {}
    self.buildingList = {}
    self.realmBySeq = {}
    self.realmAll = {}
    self.realmList = {}
    self.levelById = {}
    self.levelList = {}
    self.monsterById = {}
    self.monsterList = {}
    self.monsterByBaseLevel = {}
    self.skillById = {}
    self.skillList = {}
    self.bagByLevel = {}
    self.bagList = {}
    self.jobById = {}
    self.jobList = {}
    self.partList = {}
    self.portraitByKey = {}
    self.portraitList = {}
    self.avatarByKey = {}
    self.avatarList = {}
    self.standbyByKey = {}
    self.standbyList = {}
    self.shopByBuilding = {}
    self.shopList = {}
    self.orphanShopRows = {}
    self.treasureById = {}
    self.treasureList = {}
    self.materialById = {}
    self.materialList = {}
    self.mergeByFromId = {}
    self.mergeList = {}
    self.dungeonById = {}
    self.dungeonList = {}
    self.playerList = {}
    self.plotList = {}
    self.tables = {}
    self.warnings = {}
    self:index()
end

function PangMenConfig:__delete()
    self.consts = nil
    self.resourceById = nil
    self.resourceList = nil
    self.itemById = nil
    self.itemList = nil
    self.buildingById = nil
    self.buildingList = nil
    self.realmBySeq = nil
    self.realmAll = nil
    self.realmList = nil
    self.levelById = nil
    self.levelList = nil
    self.monsterById = nil
    self.monsterList = nil
    self.monsterByBaseLevel = nil
    self.skillById = nil
    self.skillList = nil
    self.bagByLevel = nil
    self.bagList = nil
    self.jobById = nil
    self.jobList = nil
    self.partList = nil
    self.portraitByKey = nil
    self.portraitList = nil
    self.avatarByKey = nil
    self.avatarList = nil
    self.standbyByKey = nil
    self.standbyList = nil
    self.shopByBuilding = nil
    self.shopList = nil
    self.orphanShopRows = nil
    self.treasureById = nil
    self.treasureList = nil
    self.materialById = nil
    self.materialList = nil
    self.mergeByFromId = nil
    self.mergeList = nil
    self.dungeonById = nil
    self.dungeonList = nil
    self.playerList = nil
    self.plotList = nil
    self.tables = nil
    self.warnings = nil
end

function PangMenConfig:index()
    -- 常量表
    for _, c in ipairs(readTableRows(TableName.PangMen_Const)) do
        self.consts[trim(c.name)] = c.value
    end

    -- 资源配置表
    for _, r in ipairs(readTableRows(TableName.PangMen_Resource)) do
        r.id = num(r.id)
        r.icon = trim(r.icon)
        local function dir(prefix)
            return {
                image = trim(r[prefix .. 'Image']),
                index = num(r[prefix .. 'Index'], -1),
                frameRate = math.max(0, round(num(r[prefix .. 'FrameRate'], 0))),
                fps = math.max(1, round(num(r[prefix .. 'Fps'], 8))),
            }
        end
        r.dirs = {
            standby = dir('standby'),
            up = dir('up'),
            down = dir('down'),
            left = dir('left'),
            right = dir('right'),
        }
        r.heights = numList(r.height)
        r.heightRaw = r.height
        r.height = #r.heights > 0 and maxList(r.heights) or 1
        r.offsetY = num(r.offsetY)
        self.resourceById[r.id] = r
        self.resourceList[#self.resourceList + 1] = r
    end

    -- 道具表
    for _, it in ipairs(readTableRows(TableName.PangMen_Item)) do
        it.id = num(it.id)
        it.name = trim(it.name)
        it.category = trim(it.itemType1)
        if it.category == '' then it.category = '建筑' end
        it.itemType1 = it.category
        it.itemType2 = trim(it.itemType2)
        it.quality = clamp(round(num(it.quality, 1)), 1, 9)
        it.desc = tostring(it.desc or '')
        local shapeText = tostring(it.shape or ''):gsub(',', '/')
        it.shape = PangMenShape.parse(shapeText)
        it.stackCap = math.max(1, round(num(it.stack, 1)))
        it.stack = it.stackCap > 1
        local sell = parseCostList(it.sellPrice)
        it.sellLingShi = math.max(0, round(costAmount(sell, 90001)))
        it.effectType = trim(it.effectType)
        if it.effectParams == nil then it.effectParams = '' end
        it.effectKey = it.effectType:gsub('^gs_build_', ''):gsub('^bs_build_', ''):gsub('^gs_', ''):gsub('^bs_', '')
        it.resourceCfgId = num(it.resourceCfgId)
        local res = self.resourceById[it.resourceCfgId]
        it.icon = res and res.icon or ''
        it.tier = it.category == '灵材' and clamp(round((it.quality + 1) / 2), 1, 5) or 0
        self.itemById[it.id] = it
        self.itemList[#self.itemList + 1] = it
    end

    -- 建筑表
    for _, b in ipairs(readTableRows(TableName.PangMen_Building)) do
        b.id = num(b.id)
        local it = self.itemById[b.id]
        local res = it and self.resourceById[num(it.resourceCfgId)]
        b.name = it and it.name or ''
        b.desc = it and it.desc or ''
        b.category = it and it.category or '建筑'
        b.itemType2 = it and it.itemType2 or ''
        b.shape = it and it.shape or PangMenShape.parse('')
        b.sellLingShi = it and it.sellLingShi or 0
        b.stack = it and it.stack or false
        b.quality = it and it.quality or 1
        b.effectType = it and it.effectType or ''
        b.useType = b.effectType:gsub('^bs_build_', ''):gsub('^bs_', '')
        b.params = parseParams(it and it.effectParams)
        b.priceObj = parsePrice(b.price)
        b.canBeBuiltDirectly = toBool(b.CanBeBuiltDirectly)
        b.nextLvId = num(b.nextLvId)
        b.frontBuildingId = num(b.frontBuildingId)
        b.resourceCfgId = num(it and it.resourceCfgId)
        b.resourcePath = res and firstNonEmpty(res.icon, res.dirs.standby.image) or ''
        b.lv = 1
        b.baseId = b.id
        self.buildingById[b.id] = b
        self.buildingList[#self.buildingList + 1] = b
    end
    -- 等级链（按 H5 的顺序与算法移植）
    for _, b in ipairs(self.buildingList) do
        local seen = { [b.id] = true }
        local cur = b.nextLvId ~= 0 and self.buildingById[b.nextLvId] or nil
        local lv = 1
        while cur and not seen[cur.id] do
            seen[cur.id] = true
            cur.lv = lv + 1
            cur = cur.nextLvId ~= 0 and self.buildingById[cur.nextLvId] or nil
            lv = lv + 1
        end
    end
    for _, b in ipairs(self.buildingList) do
        local root = b
        for _, other in ipairs(self.buildingList) do
            local cur = other
            local seen = {}
            while cur and cur.nextLvId ~= 0 and not seen[cur.id] do
                seen[cur.id] = true
                cur = self.buildingById[cur.nextLvId]
                if cur and cur.id == b.id then root = other; break end
            end
            if root.id ~= b.id then break end
        end
        b.baseId = root.id
        local chain = self:chainOf(b)
        local idx = 0
        for i = 1, #chain do if chain[i] == b then idx = i; break end end
        b.lv = math.max(1, idx)
    end

    -- 境界表
    for _, r in ipairs(readTableRows(TableName.PangMen_Realm)) do
        r.id = num(r.id)
        r.seq = r.id
        r.name = trim(r.name)
        r.breakDaoXing = num(r.breakDaoXing)
        r.breakLevelId = num(r.breakLevelId)
        r.monsterId = 0
        self.realmBySeq[r.id] = r
    end
    for _, r in pairs(self.realmBySeq) do
        self.realmAll[#self.realmAll + 1] = r
    end
    table.sort(self.realmAll, function(a, b) return a.seq < b.seq end)
    for _, r in ipairs(self.realmAll) do
        if r.id > 0 then self.realmList[#self.realmList + 1] = r end
    end

    -- 关卡表
    for _, l in ipairs(readTableRows(TableName.PangMen_Level)) do
        l.id = num(l.id)
        l.mode = trim(l.mode)
        l.levelId = num(l.level)
        local realm = self.realmBySeq[l.levelId]
        l.level = realm and realm.name or ''
        l.row = math.max(1, round(num(l.row, 1)))
        l.column = math.max(1, round(num(l.column, 1)))
        l.playerNum = math.max(1, round(num(l.playerNum, 6)))
        if l.monsterPoint == nil then l.monsterPoint = '' end
        if l.housePoint == nil then l.housePoint = '' end
        l.monsters = self:parsePoints(l.monsterPoint)
        l.houses = self:parsePoints(l.housePoint, true)
        l.monsterIdsRaw = l.monsterIds
        l.monsterIds = {}
        for _, s in ipairs(listValues(l.monsterIdsRaw)) do
            local n = num(s)
            if n > 0 then l.monsterIds[#l.monsterIds + 1] = n end
        end
        l.monsterCount = math.max(1, round(num(l.monsterCount, 1)))
        l.spawnInterval = math.max(0, num(l.spawnInterval))
        l.monsterLv = math.max(1, round(num(l.monsterLv, 1)))
        l.lvUpInterval = math.max(0, num(l.lvUpInterval))
        l.lastPlayerRushTime = math.max(1, num(l.lastPlayerRushTime, 60))
        l.entranceCount = 1
        l.mapId = 0
        l.winRewardLevel = 0
        local wr = parseCostList(l.winReward)
        l.winRewardLingShi = round(costAmount(wr, 90001))
        l.winRewardDaoXing = round(num(l.winDaoXing))
        l.winRewardItemList = {}
        for i = 1, #wr.items do
            local p = wr.items[i]
            if p.id ~= 90001 then l.winRewardItemList[#l.winRewardItemList + 1] = p end
        end
        local winText = {}
        for i = 1, #l.winRewardItemList do
            local p = l.winRewardItemList[i]
            local item = self.itemById[p.id]
            winText[i] = tostring(item and item.name or p.id) .. '×' .. tostring(p.n)
        end
        l.winRewardItems = table.concat(winText, '、')
        local fr = parseCostList(l.failReward)
        l.loseRewardLingShi = round(costAmount(fr, 90001))
        l.loseRewardDaoXing = round(num(l.failDaoXing))
        l.loseRewardItemList = {}
        for i = 1, #fr.items do
            local p = fr.items[i]
            if p.id ~= 90001 then l.loseRewardItemList[#l.loseRewardItemList + 1] = p end
        end
        local loseText = {}
        for i = 1, #l.loseRewardItemList do
            local p = l.loseRewardItemList[i]
            local item = self.itemById[p.id]
            loseText[i] = tostring(item and item.name or p.id) .. '×' .. tostring(p.n)
        end
        l.loseRewardItems = table.concat(loseText, '、')
        self.levelById[l.id] = l
        self.levelList[#self.levelList + 1] = l
    end
    for _, l in ipairs(self.levelList) do
        if l.mode == '破境幻境' and l.levelId ~= 0 then
            local r = self.realmBySeq[l.levelId]
            if r and #l.monsterIds > 0 then r.monsterId = l.monsterIds[1] end
        end
    end

    -- 怪物表
    for _, m in ipairs(readTableRows(TableName.PangMen_Monster)) do
        m.id = num(m.id)
        m.lv = math.max(1, round(num(m.lv, 1)))
        m.baseId = num(m.baseId, m.id)
        m.name = trim(m.name)
        m.desc = tostring(m.desc or '')
        m.hp = num(m.hp)
        m.attack = num(m.attack)
        m.attackSpeed = math.max(0.01, num(m.attackSpeed, 1))
        m.moveSpeed = math.max(0.01, num(m.moveSpeed, 1))
        m.idskillRaw = m.idskill
        m.skillIds = {}
        for _, s in ipairs(listValues(m.idskill)) do
            local n = num(s)
            if n > 0 then m.skillIds[#m.skillIds + 1] = n end
        end
        m.resourceCfgId = num(m.resourceCfgId)
        local res = self.resourceById[m.resourceCfgId]
        m.resourcePath = res and firstNonEmpty(res.dirs.standby.image, res.dirs.down.image, res.icon) or ''
        local frameRate = res and res.dirs.standby.frameRate or 0
        if frameRate == 0 then frameRate = 8 end
        m.frameCount = math.max(1, frameRate)
        local idx = res and {
            down = res.dirs.down.index,
            up = res.dirs.up.index,
            left = res.dirs.left.index,
            right = res.dirs.right.index,
        } or { down = 0, up = 4, left = 2, right = 6 }
        m.dirRows = dirOrderOf(idx, 8)
        self.monsterById[m.id] = m
        self.monsterByBaseLevel[m.baseId .. ':' .. m.lv] = m
        self.monsterList[#self.monsterList + 1] = m
    end

    -- 技能表
    for _, s in ipairs(readTableRows(TableName.PangMen_Skill)) do
        s.id = num(s.id)
        s.name = trim(s.name)
        s.desc = tostring(s.desc or '')
        local skillType = s.skillType
        if skillType == nil or skillType == '' then skillType = s.skillTpye end
        if skillType == nil or skillType == '' then skillType = '' end
        s.skillType = trim(skillType)
        s.params = parseParams(s.skillParams)
        self.skillById[s.id] = s
        self.skillList[#self.skillList + 1] = s
    end

    -- 背包表
    local cols = self:bagCols()
    for _, b in ipairs(readTableRows(TableName.PangMen_Bag)) do
        b.lv = math.max(1, round(num(b.lv, 1)))
        b.count = math.max(1, round(num(b.count, cols)))
        b.rows = math.max(1, round(b.count / cols))
        b.upgradeList = parseCostList(b.upgradeItems)
        b.upgradeTier = 0
        if b.upgradeList.items[1] then
            local item = self.itemById[b.upgradeList.items[1].id]
            b.upgradeTier = item and item.tier or 0
        end
        b.upgradeCount = 0
        for i = 1, #b.upgradeList.items do b.upgradeCount = b.upgradeCount + b.upgradeList.items[i].n end
        self.bagByLevel[b.lv] = b
        self.bagList[#self.bagList + 1] = b
    end

    -- 职业表
    local jobGroups = {}
    local jobGroupOrder = {}
    local jobGroupByBase = {}
    for _, r in ipairs(readTableRows(TableName.PangMen_Job)) do
        r.id = num(r.id)
        r.lvid = num(r.lvid)
        r.baseId = num(r.baseId, r.id)
        r.name = trim(r.name)
        r.desc = tostring(r.desc or '')
        r.gsresourceCfgId = num(r.gsresourceCfgId)
        r.bsresourceCfgId = num(r.bsresourceCfgId)
        if not jobGroupByBase[r.baseId] then
            jobGroupByBase[r.baseId] = {}
            jobGroupOrder[#jobGroupOrder + 1] = r.baseId
        end
        jobGroups[r.baseId] = jobGroups[r.baseId] or {}
        jobGroups[r.baseId][#jobGroups[r.baseId] + 1] = r
    end
    for i, baseId in ipairs(jobGroupOrder) do
        local rows = jobGroups[baseId]
        table.sort(rows, function(a, b) return a.lvid < b.lvid end)
        local base = rows[1]
        local job = {
            id = strId(base.baseId),
            baseId = base.baseId,
            name = base.name,
            desc = base.desc,
            rows = rows,
            unlockLingShi = round(costAmount(parseCostList(base.unlockCost), 90001)),
            isDefault = i == 1,
            idleLingShiPer5m = round(costAmount(parseCostList(base.idleCostPer5m), 90001)),
            idleDaoXingPer5m = num(base.idleDaoXingPer5m),
        }
        self.jobById[job.id] = job
        self.jobList[#self.jobList + 1] = job
    end

    -- 异象 / 立绘 / 精灵
    for _, job in ipairs(self.jobList) do
        for _, row in ipairs(job.rows) do
            local res = self.resourceById[row.gsresourceCfgId]
            if row.lvid >= 1 then
                local realm = self.realmBySeq[row.lvid]
                local part = {
                    jobId = job.id,
                    realmSeq = row.lvid,
                    partName = realm and realm.name or ('第' .. tostring(row.lvid) .. '境'),
                    desc = row.desc,
                }
                self.partList[#self.partList + 1] = part
            end
            if res and res.icon ~= '' then
                local portrait = { jobId = job.id, realmSeq = row.lvid, image = res.icon, height = res.height }
                self.portraitList[#self.portraitList + 1] = portrait
                self.portraitByKey[job.id .. ':' .. row.lvid] = res.icon
            end
        end
        local sprite = self.resourceById[job.rows[1].bsresourceCfgId]
        local spec = sprite and self:sheetSpecOf(sprite, job.id, '*') or nil
        if spec then
            self.avatarByKey[job.id .. ':*'] = spec
            self.avatarList[#self.avatarList + 1] = spec
        end
        local idle = sprite and self:idleSpecOf(sprite, spec) or nil
        if idle then
            self.standbyByKey[job.id .. ':*'] = idle
            self.standbyList[#self.standbyList + 1] = idle
        end
    end

    -- 商店表
    for _, s in ipairs(readTableRows(TableName.PangMen_Shop)) do
        local it = self.itemById[num(s.itemId)]
        if not it then
            self.orphanShopRows[#self.orphanShopRows + 1] = s
        else
            s.itemId = it.id
            s.id = it.id
            s.name = it.name
            s.category = it.category
            s.desc = it.desc
            s.shape = it.shape
            s.stack = it.stack
            s.tier = it.tier
            s.effectKey = it.effectKey
            local cost = parseCostList(s.salePrice)
            s.shopTab = trim(s.shopTab)
            if s.shopTab == '' then s.shopTab = it.category end
            s.tab = s.shopTab
            local ling = round(costAmount(cost, 90001))
            s.lingShiPrice = ling
            s.adAllowed = cost.ad
            s.currencyType = cost.ad and (ling > 0 and 'both' or 'ad') or 'spirit_stone'
            s.adLimitPerRefresh = 0
            s.adLimitPerDay = 0
            s.unlockRealm = 0
            s.limitPerRefresh = 0
            s.limitPerDay = 0
            s.limitWeek = 0
            s.limitMonth = 0
            s.limitTotal = 0
            for _, part in ipairs(split(s.saleLimit or '', ',')) do
                local kind, amount = trim(part):match('^([zdwmrZdwmr])%s*%-%s*(%d+)$')
                if kind then
                    local n = num(amount)
                    kind = kind:lower()
                    if kind == 'z' then s.limitTotal = n
                    elseif kind == 'd' then s.limitPerDay = n
                    elseif kind == 'w' then s.limitWeek = n
                    elseif kind == 'm' then s.limitMonth = n
                    else s.limitPerRefresh = n end
                end
            end
            s.weight = math.max(1, num(s.weight, 1))
            s.discountMin = 1
            s.discountMax = 1
            self.shopList[#self.shopList + 1] = s
            self.shopByBuilding[s.id] = s
        end
    end

    -- 珍宝 / 灵材
    for _, it in ipairs(self.itemList) do
        if it.category == '珍宝' or it.category == '灵材' then
            local row = self.shopByBuilding[it.id]
            if not row then
                row = {
                    itemId = it.id,
                    id = it.id,
                    tab = it.category,
                    currencyType = 'spirit_stone',
                    lingShiPrice = 0,
                    adAllowed = false,
                    adLimitPerRefresh = 0,
                    adLimitPerDay = 0,
                    unlockRealm = 0,
                    limitPerRefresh = 0,
                    limitPerDay = 0,
                    limitTotal = 0,
                    weight = 1,
                    discountMin = 1,
                    discountMax = 1,
                }
            end
            row.icon = it.icon
            row.resourceCfgId = it.resourceCfgId
            row.name = it.name
            row.desc = it.desc
            row.category = it.category
            row.shape = it.shape
            row.stack = it.stack
            row.tier = it.tier
            row.quality = it.quality
            row.sellLingShi = it.sellLingShi
            row.effectKey = it.effectKey
            row.effectParams = it.effectParams
            if it.category == '珍宝' then
                self.treasureById[it.id] = row
                self.treasureList[#self.treasureList + 1] = row
            else
                self.materialById[it.id] = row
                self.materialList[#self.materialList + 1] = row
            end
        end
    end

    -- 合成表
    for _, m in ipairs(readTableRows(TableName.PangMen_Merge)) do
        m.fromId = num(m.fromId)
        m.toId = num(m.toId)
        m.fromCount = math.max(2, round(num(m.fromCount, 2)))
        local cost = parseCostList(m.costItems)
        m.costItemList = cost.items
        m.costLingShi = round(costAmount(cost, 90001))
        self.mergeList[#self.mergeList + 1] = m
        if m.fromId ~= 0 and m.toId ~= 0 then
            self.mergeByFromId[m.fromId] = m
        end
    end

    -- 洞府表
    for _, d in ipairs(readTableRows(TableName.PangMen_Dungeon)) do
        d.id = num(d.id)
        d.name = trim(d.name)
        d.grid = listValues(d.gridArray)
        d.rows = #d.grid
        d.cols = d.rows > 0 and #d.grid[1] or 0
        self.dungeonById[d.id] = d
        self.dungeonList[#self.dungeonList + 1] = d
    end

    -- 玩家表
    for _, p in ipairs(readTableRows(TableName.PangMen_Player)) do
        p.id = num(p.id)
        self.playerList[#self.playerList + 1] = p
    end

    -- 剧情表
    for _, r in ipairs(readTableRows(TableName.PangMen_Plot)) do
        if not r.trigger or r.trigger == '' then r.trigger = '' end
        self.plotList[#self.plotList + 1] = r
    end

    -- 旧接口兜底
    self.tables.mapDef = {}
    self.tables.map = {}
    self.tables.levelMap = {}
    self.tables.idle = {}
    if self.consts['PlayerCount'] == nil then
        local maxPlayers = 1
        for _, l in ipairs(self.levelList) do
            local n = l.playerNum ~= 0 and l.playerNum or 1
            if n > maxPlayers then maxPlayers = n end
        end
        self.consts['PlayerCount'] = tostring(maxPlayers)
    end

    self.tables.resource = self.resourceList
    self.tables.item = self.itemList
    self.tables.building = self.buildingList
    self.tables.realmAll = self.realmAll
    self.tables.realm = self.realmList
    self.tables.level = self.levelList
    self.tables.monster = self.monsterList
    self.tables.skill = self.skillList
    self.tables.bag = self.bagList
    self.tables.job = self.jobList
    self.tables.portrait = self.portraitList
    self.tables.avatar = self.avatarList
    self.tables.shop = self.shopList
    self.tables.treasure = self.treasureList
    self.tables.material = self.materialList
    self.tables.merge = self.mergeList
    self.tables.dungeon = self.dungeonList
    self.tables.player = self.playerList
    self.tables.plot = self.plotList
    self.tables.part = self.partList

    self:validate()
end

-- ============================================================
-- 解析/构造方法
-- ============================================================

function PangMenConfig:parsePoints(value, keyIsId)
    local out = {}
    local obj = toObject(value)
    if obj and not isArray(obj.items) then
        for _, key in ipairs(sortedKeys(obj)) do
            local val = obj[key]
            if type(val) == 'table' and #val >= 2 then
                local x = jsNumber(val[1])
                local y = jsNumber(val[2])
                if x ~= nil and y ~= nil then
                    local id = 0
                    local ok = true
                    if keyIsId then
                        local sk = tostring(key)
                        local m = sk:match('^(%d+)#%d+$') or sk:match('^(%d+)$')
                        if m then id = tonumber(m) else ok = false end
                    end
                    if ok then out[#out + 1] = { id = id, x = x, y = y } end
                end
            end
        end
        return out
    end
    local parts
    if obj then
        parts = objectItems(obj) or {}
    else
        parts = split(value or '', ',')
    end
    for _, part in ipairs(parts) do
        local t = trim(part)
        if t ~= '' then
            local id, x, y = t:match('^(%-?%d+)%s*%-%s*(%-?%d+)%s*%-%s*(%-?%d+)$')
            if id then
                out[#out + 1] = { id = tonumber(id), x = tonumber(x), y = tonumber(y) }
            else
                local px, py = t:match('^(%-?%d+)%s*%-%s*(%-?%d+)$')
                if px then out[#out + 1] = { id = 0, x = tonumber(px), y = tonumber(py) } end
            end
        end
    end
    return out
end

function PangMenConfig:sheetSpecOf(res, jobId, realmSeq)
    if not res then return nil end
    local d = res.dirs
    local image = firstNonEmpty(d.down.image, d.up.image, d.left.image, d.right.image, d.standby.image)
    if image == '' then return nil end
    local idx = { down = d.down.index, up = d.up.index, left = d.left.index, right = d.right.index }
    local rowsNeeded = math.max(idx.down, idx.up, idx.left, idx.right, d.standby.index, 0) + 1
    local rows = 1
    while rows < rowsNeeded do rows = rows * 2 end
    local frameRate = math.max(1, d.standby.frameRate, d.down.frameRate, d.up.frameRate, d.left.frameRate, d.right.frameRate)
    local dirRowOrder = dirOrderOf(idx, rows)
    local parts = {}
    for i = 1, rows do parts[i] = '0-' .. tostring(frameRate - 1) end
    local frames = table.concat(parts, '|')
    return {
        jobId = jobId,
        realmSeq = realmSeq,
        image = image,
        cols = frameRate,
        rows = rows,
        dirRowOrder = dirRowOrder,
        fps = d.standby.fps ~= 0 and d.standby.fps or 8,
        speedRaw = '',
        speed = 1,
        height = res.height ~= 0 and res.height or 1.8,
        offsetY = res.offsetY ~= 0 and res.offsetY or 0,
        frames = frames,
        frameRows = parseFrameRows(frames, rows),
        standbyRow = d.standby.index >= 0 and d.standby.index or 0,
        icon = res.icon,
    }
end

function PangMenConfig:idleSpecOf(res, moveSpec)
    local d = res.dirs
    local image = d.standby.image
    if image == '' then return nil end
    if moveSpec and moveSpec.image == image then return moveSpec end
    local n = math.max(1, d.standby.frameRate)
    local frames = '0-' .. tostring(n - 1)
    return {
        jobId = moveSpec and moveSpec.jobId or '',
        realmSeq = '*',
        image = image,
        cols = n,
        rows = 1,
        dirRowOrder = { 'S' },
        fps = d.standby.fps ~= 0 and d.standby.fps or 8,
        speedRaw = '',
        speed = 1,
        height = res.height ~= 0 and res.height or 1.8,
        offsetY = res.offsetY ~= 0 and res.offsetY or 0,
        frames = frames,
        frameRows = parseFrameRows(frames, 1),
        standbyRow = 0,
        icon = res.icon,
    }
end

-- ============================================================
-- 查询接口
-- ============================================================

function PangMenConfig:const(name, def)
    local v = self.consts[name]
    if v == nil then return def ~= nil and def or '' end
    return v
end

function PangMenConfig:num(name, def)
    return num(self:const(name, def), def)
end

function PangMenConfig:list(name, sep)
    local v = tostring(self:const(name, ''))
    local out = {}
    for _, part in ipairs(splitLiteral(v, sep or ',')) do
        local s = trim(part)
        if s ~= '' then out[#out + 1] = s end
    end
    return out
end

function PangMenConfig:building(id)
    local n = jsNumber(id)
    return n and self.buildingById[n] or nil
end

function PangMenConfig:monster(id)
    local n = jsNumber(id)
    if not n then return nil end
    return self.monsterById[n] or self.monsterById[n + 1] or nil
end

function PangMenConfig:monsterAt(baseId, lv)
    local b = jsNumber(baseId)
    if not b then return nil end
    local n = jsNumber(lv)
    if n == nil or n == 0 then n = 1 end
    n = math.max(1, round(n))
    local hit = self.monsterByBaseLevel[b .. ':' .. n]
    if hit then return hit end
    local best = nil
    for i = 1, #self.monsterList do
        local m = self.monsterList[i]
        if m.baseId == b and (not best or m.lv > best.lv) then best = m end
    end
    return best
end

function PangMenConfig:skill(id)
    local n = jsNumber(id)
    return n and self.skillById[n] or nil
end

function PangMenConfig:levelDef(id)
    local n = jsNumber(id)
    return n and self.levelById[n] or nil
end

function PangMenConfig:realm(seq)
    local n = jsNumber(seq)
    return n and self.realmBySeq[n] or nil
end

function PangMenConfig:resource(id)
    local n = jsNumber(id)
    return n and self.resourceById[n] or nil
end

function PangMenConfig:dungeon(id)
    local n = jsNumber(id)
    return n and self.dungeonById[n] or nil
end

function PangMenConfig:bagCols()
    return math.max(1, round(self:num('BagCols', 6)))
end

function PangMenConfig:maxBagLevel()
    local n = 1
    for lv in pairs(self.bagByLevel) do
        if lv > n then n = lv end
    end
    return n
end

function PangMenConfig:bagLevelDef(level)
    local lv = jsNumber(level)
    if lv == nil or lv == 0 then lv = 1 end
    local n = math.min(self:maxBagLevel(), math.max(1, round(lv)))
    return self.bagByLevel[n] or self.bagByLevel[1] or nil
end

function PangMenConfig:bagRows(level)
    local d = self:bagLevelDef(level)
    if d then return d.rows end
    return math.max(1, round(self:bagCols()))
end

function PangMenConfig:bagCells(level)
    return self:bagCols() * self:bagRows(level)
end

function PangMenConfig:bagUpgrade(level)
    local lv = jsNumber(level)
    if lv == nil or lv == 0 then lv = 1 end
    lv = math.max(1, round(lv))
    local d = self:bagLevelDef(lv)
    if not d or #d.upgradeList.items == 0 then return nil end
    if not self.bagByLevel[lv + 1] then return nil end
    return {
        tier = d.upgradeTier,
        count = d.upgradeCount,
        items = d.upgradeList.items,
        nextLevel = lv + 1,
    }
end

function PangMenConfig:material(id)
    local n = jsNumber(id)
    return n and self.materialById[n] or nil
end

function PangMenConfig:item(id)
    local n = jsNumber(id)
    return n and self.itemById[n] or nil
end

function PangMenConfig:itemIcon(id)
    local it = self:item(id)
    return it and it.icon or ''
end

function PangMenConfig:materialsOfTier(tier)
    local t = jsNumber(tier)
    local out = {}
    if t == nil then return out end
    for i = 1, #self.materialList do
        local m = self.materialList[i]
        if m.tier == t then out[#out + 1] = m end
    end
    return out
end

function PangMenConfig:marketTabs()
    local out = { '灵材' }
    local seen = { ['灵材'] = true }
    for _, s in ipairs(self.shopList) do
        if s.tab and s.tab ~= '' and not seen[s.tab] then
            out[#out + 1] = s.tab
            seen[s.tab] = true
        end
    end
    if not seen['珍宝'] then out[#out + 1] = '珍宝' end
    return out
end

function PangMenConfig:job(id)
    return self.jobById[strId(id)]
end

function PangMenConfig:shopOf(buildingId)
    local n = jsNumber(buildingId)
    return n and self.shopByBuilding[n] or nil
end

function PangMenConfig:treasure(id)
    local n = jsNumber(id)
    return n and self.treasureById[n] or nil
end

function PangMenConfig:treasureBonusOf(profile, effectKey)
    local best = 0
    if not profile then return best end
    for _, t in ipairs(self.treasureList) do
        if t.effectKey == effectKey and profile:treasureOwned(t.id) > 0 then
            local value = parseParams(t.effectParams)[1] or 0
            if value > best then best = value end
        end
    end
    return best
end

function PangMenConfig:mergeRecipeOf(id)
    local n = jsNumber(id)
    return n and self.mergeByFromId[n] or nil
end

function PangMenConfig:stackableOf(kind, id)
    local it = self:item(id)
    return it and it.stack or false
end

function PangMenConfig:sellPriceOf(kind, id)
    local row = self:item(id)
    if not row then return 0 end
    return row.sellLingShi > 0 and row.sellLingShi or 0
end

function PangMenConfig:firstMapId()
    return 1
end

function PangMenConfig:mapDef()
    return nil
end

function PangMenConfig:mapTemplates()
    return {}
end

function PangMenConfig:customMapForLevel()
    return nil
end

function PangMenConfig:setCustomMap()
end

function PangMenConfig:clearCustomMap()
end

function PangMenConfig:levelTitle(level)
    if not level then return '' end
    if level.mode == '黄粱幻境' then
        local index = -1
        local n = 0
        for _, l in ipairs(self.levelList) do
            if l.mode == '黄粱幻境' then
                n = n + 1
                if l.id == level.id then index = n - 1; break end
            end
        end
        return '黄粱-' .. (index >= 0 and tostring(index + 1) or '?')
    end
    return level.level
end

function PangMenConfig:breakLevelFor(realmSeq)
    local n = jsNumber(realmSeq)
    if n == nil then return nil end
    for _, l in ipairs(self.levelList) do
        if l.mode == '破境幻境' and l.levelId == n + 1 then return l end
    end
    return nil
end

function PangMenConfig:partOf(jobId, realmSeq)
    local wantJob = strId(jobId)
    local wantRealm = jsNumber(realmSeq)
    if wantRealm == nil then return nil end
    for _, p in ipairs(self.tables.part) do
        if p.jobId == wantJob and p.realmSeq == wantRealm then return p end
    end
    return nil
end

function PangMenConfig:portraitOf(jobId, realmSeq)
    local n = jsNumber(realmSeq)
    if n == nil then n = 0 end
    return self.portraitByKey[tostring(jobId) .. ':' .. n] or nil
end

function PangMenConfig:avatarFor(jobId, realmSeq)
    local job = trim(jobId)
    if job == '' then job = '*' end
    local realmKey = '*'
    if realmSeq ~= nil and realmSeq ~= '' then
        local n = jsNumber(realmSeq)
        if n ~= nil then realmKey = n end
    end
    local key1 = job .. ':' .. realmKey
    return self.avatarByKey[key1]
        or self.avatarByKey[job .. ':*']
        or self.avatarByKey['*:' .. realmKey]
        or self.avatarByKey['*:*']
        or nil
end

function PangMenConfig:standbyFor(jobId)
    local job = trim(jobId)
    if job == '' then job = '*' end
    return self.standbyByKey[job .. ':*'] or self.standbyByKey['*:*'] or nil
end

function PangMenConfig:chainOf(def)
    local out = {}
    for _, b in ipairs(self.buildingList) do
        if b.baseId == def.baseId then out[#out + 1] = b end
    end
    table.sort(out, function(a, b) return a.lv < b.lv end)
    return out
end

function PangMenConfig:nextOf(def)
    if def and def.nextLvId ~= 0 then return self:building(def.nextLvId) end
    return nil
end

function PangMenConfig:resourceName(key)
    if key == 'ling' then return self:const('LingName', '灵渣') end
    if key == 'shen' then return self:const('ShenName', '灵香灰') end
    if key == 'lingShi' then return self:const('LingShiName', '灵石') end
    return self:const('DaoXingName', '道行')
end

function PangMenConfig:priceText(price)
    local p = price
    if type(price) == 'string' then p = parsePrice(price) end
    if not p then return '免费' end
    local parts = {}
    if p.ling and p.ling ~= 0 then parts[#parts + 1] = self:resourceName('ling') .. ' ' .. tostring(p.ling) end
    if p.shen and p.shen ~= 0 then parts[#parts + 1] = self:resourceName('shen') .. ' ' .. tostring(p.shen) end
    if #parts > 0 then return table.concat(parts, ' + ') end
    return '免费'
end

-- ============================================================
-- 校验：把配置里的矛盾暴露出来（迁移自 config.js validate）
-- ============================================================

function PangMenConfig:validate()
    self.warnings = {}
    local function warn(msg) self.warnings[#self.warnings + 1] = msg end
    local coreId = self:num('CoreBuildingId', 10001)
    local doorId = self:num('DoorBaseId', 11001)
    if not self:building(coreId) then warn('常量 CoreBuildingId=' .. tostring(coreId) .. ' 在建筑表中不存在') end
    if not self:building(doorId) then warn('常量 DoorBaseId=' .. tostring(doorId) .. ' 在建筑表中不存在') end
    for _, b in ipairs(self.buildingList) do
        if b.nextLvId ~= 0 and not self:building(b.nextLvId) then
            warn('建筑 ' .. b.id .. ' 的 nextLvId=' .. b.nextLvId .. ' 不存在')
        end
        if b.frontBuildingId ~= 0 and not self:building(b.frontBuildingId) then
            warn('建筑 ' .. b.id .. ' 的 frontBuildingId=' .. b.frontBuildingId .. ' 不存在')
        end
        if not self:item(b.id) then warn('建筑 ' .. b.id .. ' 在道具表中不存在') end
    end
    local itemIds = {}
    for _, it in ipairs(self.itemList) do
        if not (math.tointeger and math.tointeger(it.id)) or it.id <= 0 then warn('道具 ' .. tostring(it.id) .. ' 的 id 非法') end
        if itemIds[it.id] then warn('道具表 id 重复：' .. tostring(it.id)) end
        itemIds[it.id] = true
        if it.name == '' then warn('道具 ' .. it.id .. ' 缺少名称') end
        if #it.shape.cells == 0 then warn('道具 ' .. it.id .. ' 的占格形状为空') end
        if not it.resourceCfgId or it.resourceCfgId == 0 or not self:resource(it.resourceCfgId) then
            warn('道具 ' .. it.id .. ' 的 resourceCfgId=' .. tostring(it.resourceCfgId) .. ' 在资源配置表中不存在')
        elseif it.icon == '' then
            warn('道具 ' .. it.id .. ' 指向的资源 ' .. tostring(it.resourceCfgId) .. ' 没有配 icon')
        end
    end
    for _, m in ipairs(self.monsterList) do
        for _, sid in ipairs(m.skillIds) do
            if not self:skill(sid) then warn('怪物 ' .. m.id .. ' 的技能 ' .. sid .. ' 在怪物技能表中不存在') end
        end
        if m.resourcePath ~= '' and not endsWith(m.resourcePath, '.png') then
            warn('怪物 ' .. m.id .. ' 的 resourcePath 不是 png')
        end
        if m.id ~= m.baseId + m.lv - 1 then
            warn('怪物 ' .. m.id .. ' 的 id 应等于 baseId(' .. m.baseId .. ') + lv(' .. m.lv .. ') - 1')
        end
    end
    for _, l in ipairs(self.levelList) do
        if #l.monsterIds == 0 then warn('关卡 ' .. l.id .. ' 未配置 monsterIds') end
        for _, mid in ipairs(l.monsterIds) do
            if not self:monsterAt(mid, l.monsterLv) then warn('关卡 ' .. l.id .. ' 的怪物 ' .. mid .. ' 在怪物表中不存在') end
        end
        if l.mode == '破境幻境' then
            if #l.monsterIds ~= 1 then warn('关卡 ' .. l.id .. ' 是破境幻境，monsterIds 只能填 1 种心魔') end
            if l.levelId ~= 0 and self:realm(l.levelId) and self:realm(l.levelId).monsterId ~= l.monsterIds[1] then
                warn('关卡 ' .. l.id .. '（' .. tostring(l.level) .. '）的怪物与境界表 breakLevelId 不对称')
            end
            if l.levelId == 0 then warn('关卡 ' .. l.id .. ' 是破境幻境但 level 为空（应填玩家境界表 id）') end
        end
        if l.row < 1 or l.column < 1 then warn('关卡 ' .. l.id .. ' 的 row/column 非法') end
        for _, s in ipairs(l.monsters) do
            if s.x < 0 or s.y < 0 or s.x >= l.column or s.y >= l.row then
                warn('关卡 ' .. l.id .. ' 的怪物出生点 (' .. s.x .. ',' .. s.y .. ') 越界')
            end
        end
        for _, h in ipairs(l.houses) do
            local d = self:dungeon(h.id)
            if not d then
                warn('关卡 ' .. l.id .. ' 引用的洞府 ' .. h.id .. ' 不存在')
            elseif h.x < 0 or h.y < 0 or h.x + d.cols > l.column or h.y + d.rows > l.row then
                warn('关卡 ' .. l.id .. ' 的洞府 ' .. h.id .. ' 摆放越界')
            end
        end
    end
    for _, d in ipairs(self.dungeonList) do
        if d.rows == 0 or d.cols == 0 then
            warn('洞府 ' .. d.id .. ' 的 gridArray 为空')
        else
            local w = #d.grid[1]
            for i = 1, #d.grid do
                if #d.grid[i] ~= w then warn('洞府 ' .. d.id .. ' 的 gridArray 行宽不一致') end
            end
            local joined = table.concat(d.grid)
            local core = 0
            for _ in joined:gmatch('3') do core = core + 1 end
            if core ~= 1 then warn('洞府 ' .. d.id .. ' 的蒲团格数量为 ' .. core .. '（应为 1）') end
            if not joined:find('4', 1, true) then warn('洞府 ' .. d.id .. ' 没有门') end
        end
    end
    for _, s in ipairs(self.shopList) do
        if not self:item(s.id) then warn('商店商品 ' .. s.id .. ' 在道具表中不存在') end
    end
    for _, s in ipairs(self.orphanShopRows) do
        warn('商店表 itemId=' .. tostring(s.itemId) .. ' 在道具表中不存在（该行已跳过）')
    end
    for _, m in pairs(self.mergeByFromId) do
        if not self:item(m.fromId) then warn('合成表 fromId=' .. m.fromId .. ' 在道具表中不存在') end
        if not self:item(m.toId) then warn('合成表 toId=' .. m.toId .. ' 在道具表中不存在') end
        if m.fromId == m.toId then warn('合成表 fromId 与 toId 相同（' .. m.fromId .. '）') end
    end
    for _, r in ipairs(self.realmAll) do
        if r.id > 0 and not (r.breakDaoXing > 0) then warn('境界 ' .. r.id .. '「' .. r.name .. '」的 breakDaoXing 非法') end
        if r.id > 0 and not self:levelDef(r.breakLevelId) and r.breakLevelId ~= 0 then
            warn('境界 ' .. r.id .. ' 的 breakLevelId=' .. r.breakLevelId .. ' 不在关卡表')
        end
    end
    if not (self:bagCols() >= 1) then warn('常量 BagCols 非法') end
    local maxBagLv = self:maxBagLevel()
    for lv = 1, maxBagLv do
        local d = self.bagByLevel[lv]
        if not d then
            warn('背包表缺少等级 ' .. lv)
        else
            if not (d.rows >= 1) then warn('背包等级 ' .. lv .. ' 的行数非法') end
            local prev = self.bagByLevel[lv - 1]
            if prev and d.rows <= prev.rows then warn('背包等级 ' .. lv .. ' 的行数没有比上一级多') end
            if lv < maxBagLv and not self:bagUpgrade(lv) then warn('背包等级 ' .. lv .. ' 缺少升级材料') end
        end
    end
    if #self.jobList < 2 then warn('职业表至少需要 2 个职业') end
    for _, j in ipairs(self.jobList) do
        local hasZero = false
        for _, r in ipairs(j.rows) do
            if r.lvid == 0 then hasZero = true end
            if r.lvid > 0 and not self:realm(r.lvid) then warn('职业 ' .. j.id .. ' 的 lvid=' .. r.lvid .. ' 在玩家境界表中不存在') end
        end
        if not hasZero then warn('职业 ' .. j.id .. ' 缺少凡人境行（lvid=0）') end
        if not (j.idleLingShiPer5m >= 0) then warn('职业 ' .. j.id .. ' 的 idleCostPer5m 非法') end
    end
    local triggers = {}
    for _, r in ipairs(self.plotList) do
        if r.trigger == '' then
            warn('剧情表存在没有 trigger 的行')
        else
            if triggers[r.trigger] then warn('剧情表 trigger 重复：' .. r.trigger) end
            triggers[r.trigger] = true
        end
    end
    for _, r in ipairs(self.plotList) do
        local n = r.nextTrigger
        if n and n ~= 'null' and not triggers[n] and not n:find('^PopUp') then
            warn('剧情表 ' .. r.trigger .. ' 的 nextTrigger=' .. n .. ' 既没有对应台词，也不是 PopUp* 动作事件')
        end
    end
    if not triggers['Prologue_1'] then warn('剧情表缺少 Prologue_1') end
    for _, p in ipairs(self.portraitList) do
        if not self:job(p.jobId) then warn('立绘 ' .. p.jobId .. ':' .. p.realmSeq .. ' 的职业不存在') end
        if p.image == '' or not endsWith(p.image, '.png') then warn('立绘 ' .. p.jobId .. ':' .. p.realmSeq .. ' 的 image 不是 png') end
    end
    for _, a in ipairs(self.avatarList) do
        if #a.dirRowOrder ~= a.rows then warn('精灵 ' .. a.jobId .. ' 的 dirRowOrder 与 rows 不一致') end
        for _, d in ipairs(a.dirRowOrder) do
            if not isDir(d) then warn('精灵 ' .. a.jobId .. ' 的方向代号 ' .. tostring(d) .. ' 非法') end
        end
    end
    if #self.warnings > 0 and Logger and Logger.LogWarning then
        Logger.LogWarning('[旁门配置校验]\n' .. table.concat(self.warnings, '\n'))
    end
end

-- 供其它模块与测试直接使用的纯函数
PangMenConfig.parseCostList = parseCostList
PangMenConfig.costAmount = costAmount
PangMenConfig.parsePrice = parsePrice
PangMenConfig.parseParams = parseParams
PangMenConfig.parseSpeed = parseSpeed
PangMenConfig.parseFrameList = parseFrameList
PangMenConfig.parseFrameRows = parseFrameRows
PangMenConfig.listValues = listValues
PangMenConfig.numList = numList
PangMenConfig.normCurrency = normCurrency
PangMenConfig.dirOrderOf = dirOrderOf
PangMenConfig.toBool = toBool
PangMenConfig.toNumber = num

return PangMenConfig
