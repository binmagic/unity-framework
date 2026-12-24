--[[
-- [INPUT]: 仅依赖 Lua 原生 table/string/math，无框架与业务依赖
-- [OUTPUT]: 对外提供 PangMenShape.parse/rotate/outline/centerCell，返回规范化形状 { rows, w, h, cells, key }
-- [POS]: 旁门仙路储物袋按形状占格的基础算法（迁移自 H5 src/core/shape.js）
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenShape = {}

local function makeShape(rows)
    local list = {}
    for i = 1, #rows do
        local src = rows[i]
        local copy = {}
        for x = 1, #src do
            copy[x] = src[x] == true
        end
        list[i] = copy
    end

    local function rowEmpty(row)
        for i = 1, #row do
            if row[i] then return false end
        end
        return true
    end

    while #list > 0 and rowEmpty(list[#list]) do
        list[#list] = nil
    end
    local top = 1
    while top <= #list and rowEmpty(list[top]) do
        top = top + 1
    end
    if top > 1 then
        local trimmed = {}
        for i = top, #list do trimmed[#trimmed + 1] = list[i] end
        list = trimmed
    end
    if #list == 0 then
        list = { { true } }
    end

    local minX, maxX = math.huge, -1
    for y = 1, #list do
        for x = 1, #list[y] do
            if list[y][x] then
                if x < minX then minX = x end
                if x > maxX then maxX = x end
            end
        end
    end
    if maxX < 0 then
        list = { { true } }
        minX, maxX = 1, 1
    end

    local normalized = {}
    for y = 1, #list do
        local row = {}
        for x = minX, maxX do row[#row + 1] = list[y][x] == true end
        normalized[y] = row
    end

    local cells = {}
    local keyRows = {}
    for y = 1, #normalized do
        local keyRow = {}
        for x = 1, #normalized[y] do
            local v = normalized[y][x]
            if v then cells[#cells + 1] = { x = x - 1, y = y - 1 } end
            keyRow[x] = v and '1' or '.'
        end
        keyRows[y] = table.concat(keyRow)
    end

    return {
        rows = normalized,
        w = maxX - minX + 1,
        h = #normalized,
        cells = cells,
        key = table.concat(keyRows, '/'),
    }
end

function PangMenShape.parse(str)
    local raw = str == nil and '' or tostring(str)
    raw = raw:match('^%s*(.-)%s*$')
    if raw == '' then return makeShape({ { true } }) end
    local rows = {}
    for part in raw:gmatch('[^/]+') do
        local t = part:match('^%s*(.-)%s*$')
        if t ~= '' then
            local row = {}
            local i = 0
            for ch in t:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
                i = i + 1
                row[i] = (ch == '1' or ch == '#' or ch == 'X')
            end
            rows[#rows + 1] = row
        end
    end
    if #rows == 0 then return makeShape({ { true } }) end
    return makeShape(rows)
end

function PangMenShape.rotate(shape)
    local h = #shape.rows
    local w = #shape.rows[1]
    local out = {}
    for x = 1, w do
        local row = {}
        for y = 1, h do row[y] = false end
        out[x] = row
    end
    for y = 1, h do
        local row = shape.rows[y]
        for x = 1, w do
            if row[x] then out[x][h - y + 1] = true end
        end
    end
    return makeShape(out)
end

function PangMenShape.outline(shape)
    local cells = shape.cells or {}
    if #cells == 0 then return {} end
    local has = {}
    for i = 1, #cells do
        local c = cells[i]
        has[c.x .. ',' .. c.y] = true
    end
    local nextMap = {}
    local order = {}
    local function edge(x1, y1, x2, y2)
        local k = x1 .. ',' .. y1
        if nextMap[k] == nil then order[#order + 1] = k end
        nextMap[k] = x2 .. ',' .. y2
    end
    for i = 1, #cells do
        local x, y = cells[i].x, cells[i].y
        if not has[x .. ',' .. (y - 1)] then edge(x, y, x + 1, y) end
        if not has[(x + 1) .. ',' .. y] then edge(x + 1, y, x + 1, y + 1) end
        if not has[x .. ',' .. (y + 1)] then edge(x + 1, y + 1, x, y + 1) end
        if not has[(x - 1) .. ',' .. y] then edge(x, y + 1, x, y) end
    end

    local start = order[1]
    local pts = {}
    local key = start
    for _ = 1, (#cells * 8 + 8) do
        local x, y = key:match('^(-?%d+),(-?%d+)$')
        pts[#pts + 1] = { tonumber(x), tonumber(y) }
        local n = nextMap[key]
        if not n or n == start then break end
        key = n
    end

    local out = {}
    local function sameLine(a, b, c)
        return (a[1] == b[1] and b[1] == c[1]) or (a[2] == b[2] and b[2] == c[2])
    end
    for i = 1, #pts do
        local p = pts[i]
        while #out >= 2 and sameLine(out[#out - 1], out[#out], p) do
            out[#out] = nil
        end
        out[#out + 1] = p
    end
    while #out >= 3 and sameLine(out[#out], out[1], out[2]) do
        table.remove(out, 1)
    end
    return out
end

function PangMenShape.centerCell(shape)
    local cells = shape.cells or {}
    if #cells == 0 then return { x = 0, y = 0 } end
    local has = {}
    local sx, sy = 0, 0
    for i = 1, #cells do
        local c = cells[i]
        has[c.x .. ',' .. c.y] = true
        sx = sx + c.x
        sy = sy + c.y
    end
    local cx = sx / #cells
    local cy = sy / #cells
    local best = cells[1]
    local bestDeg = -1
    local bestDist = math.huge
    for i = 1, #cells do
        local c = cells[i]
        local deg = 0
        if has[(c.x - 1) .. ',' .. c.y] then deg = deg + 1 end
        if has[(c.x + 1) .. ',' .. c.y] then deg = deg + 1 end
        if has[c.x .. ',' .. (c.y - 1)] then deg = deg + 1 end
        if has[c.x .. ',' .. (c.y + 1)] then deg = deg + 1 end
        local dx, dy = c.x - cx, c.y - cy
        local dist = math.sqrt(dx * dx + dy * dy)
        if deg > bestDeg or (deg == bestDeg and dist < bestDist) then
            best = c
            bestDeg = deg
            bestDist = dist
        end
    end
    return best
end

return PangMenShape
