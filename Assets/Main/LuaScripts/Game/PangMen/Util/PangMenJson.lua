--[[
-- [INPUT]: 仅依赖 Lua 5.3 标准库（string/table/math/utf8），不依赖 rapidjson/cjson
-- [OUTPUT]: 提供 encode/decode/encodeCompact，支持 H5 存档 JSON 的读写与 2 空格导出
-- [POS]: PangMen 纯逻辑层的存档 JSON 编解码器；存档/导入/测试共用，避免 WebGL 缺 C 扩展时不可用
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenJson = {}

local function isArray(t)
    if type(t) ~= 'table' then return false end
    local n = 0
    for k in pairs(t) do
        if type(k) ~= 'number' or k < 1 or k % 1 ~= 0 then return false end
        n = n + 1
    end
    if n == 0 then return false end
    for i = 1, n do
        if t[i] == nil then return false end
    end
    return true
end

local function encodeNumber(n)
    if n ~= n or n == math.huge or n == -math.huge then return 'null' end
    if n == 0 then return '0' end
    if math.type and math.type(n) == 'integer' then return tostring(n) end
    if n == math.floor(n) and math.abs(n) < 2 ^ 53 then
        return string.format('%.0f', n)
    end
    return string.format('%.14g', n)
end

local function encodeString(s)
    local out = { '"' }
    for i = 1, #s do
        local b = s:byte(i)
        if b == 34 then out[#out + 1] = '\\"'
        elseif b == 92 then out[#out + 1] = '\\\\'
        elseif b == 8 then out[#out + 1] = '\\b'
        elseif b == 12 then out[#out + 1] = '\\f'
        elseif b == 10 then out[#out + 1] = '\\n'
        elseif b == 13 then out[#out + 1] = '\\r'
        elseif b == 9 then out[#out + 1] = '\\t'
        elseif b < 32 then out[#out + 1] = string.format('\\u%04x', b)
        else out[#out + 1] = string.char(b)
        end
    end
    out[#out + 1] = '"'
    return table.concat(out)
end

local function sortedKeys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

local encodeValue

local function encodeTable(t, indent, pretty)
    if isArray(t) then
        if #t == 0 then return '[]' end
        local parts = {}
        for i = 1, #t do
            parts[#parts + 1] = encodeValue(t[i], indent .. '  ', pretty)
        end
        if pretty then
            return '[\n' .. indent .. '  ' .. table.concat(parts, ',\n' .. indent .. '  ') .. '\n' .. indent .. ']'
        end
        return '[' .. table.concat(parts, ',') .. ']'
    end
    local keys = sortedKeys(t)
    if #keys == 0 then return '{}' end
    local parts = {}
    for _, k in ipairs(keys) do
        local prefix = encodeString(tostring(k)) .. (pretty and ': ' or ':')
        parts[#parts + 1] = prefix .. encodeValue(t[k], indent .. '  ', pretty)
    end
    if pretty then
        return '{\n' .. indent .. '  ' .. table.concat(parts, ',\n' .. indent .. '  ') .. '\n' .. indent .. '}'
    end
    return '{' .. table.concat(parts, ',') .. '}'
end

encodeValue = function(v, indent, pretty)
    local t = type(v)
    if v == nil then return 'null' end
    if t == 'boolean' then return v and 'true' or 'false' end
    if t == 'number' then return encodeNumber(v) end
    if t == 'string' then return encodeString(v) end
    if t == 'table' then return encodeTable(v, indent, pretty) end
    return encodeString(tostring(v))
end

--- 编码为 JSON。pretty=true 时使用 2 空格缩进，供存档导出。
function PangMenJson.encode(value, pretty)
    return encodeValue(value, '', pretty == true)
end

--- 紧凑 JSON，供落盘使用。
function PangMenJson.encodeCompact(value)
    return encodeValue(value, '', false)
end

-- ---- 解码 ----

local function decodeString(str, pos)
    -- pos 指向起始引号后的第一个字符
    local out = {}
    local i = pos
    local len = #str
    while i <= len do
        local c = str:sub(i, i)
        if c == '"' then
            return table.concat(out), i + 1
        elseif c == '\\' then
            i = i + 1
            local e = str:sub(i, i)
            if e == '"' or e == '\\' or e == '/' then out[#out + 1] = e
            elseif e == 'b' then out[#out + 1] = '\b'
            elseif e == 'f' then out[#out + 1] = '\f'
            elseif e == 'n' then out[#out + 1] = '\n'
            elseif e == 'r' then out[#out + 1] = '\r'
            elseif e == 't' then out[#out + 1] = '\t'
            elseif e == 'u' then
                local hex = str:sub(i + 1, i + 4)
                if #hex < 4 or not hex:match('^%x%x%x%x$') then error('无效的 \\u 转义') end
                local cp = tonumber(hex, 16)
                i = i + 4
                if cp >= 0xD800 and cp <= 0xDBFF then
                    local nextEsc = str:sub(i + 1, i + 2)
                    if nextEsc == '\\u' then
                        local lowHex = str:sub(i + 3, i + 6)
                        if #lowHex == 4 and lowHex:match('^%x%x%x%x$') then
                            local low = tonumber(lowHex, 16)
                            if low >= 0xDC00 and low <= 0xDFFF then
                                cp = 0x10000 + (cp - 0xD800) * 0x400 + (low - 0xDC00)
                                i = i + 6
                            end
                        end
                    end
                end
                out[#out + 1] = utf8.char(cp)
            else
                error('无效的字符串转义')
            end
        else
            out[#out + 1] = c
        end
        i = i + 1
    end
    error('字符串未闭合')
end

local function decodeNumber(str, pos)
    local start = pos
    local i = pos
    if str:sub(i, i) == '-' then i = i + 1 end
    local c = str:sub(i, i)
    if c == '0' then
        i = i + 1
    elseif c:match('[1-9]') then
        i = i + 1
        while str:sub(i, i):match('%d') do i = i + 1 end
    else
        error('无效的数字')
    end
    if str:sub(i, i) == '.' then
        i = i + 1
        if not str:sub(i, i):match('%d') then error('无效的数字') end
        while str:sub(i, i):match('%d') do i = i + 1 end
    end
    local e = str:sub(i, i)
    if e == 'e' or e == 'E' then
        i = i + 1
        local sign = str:sub(i, i)
        if sign == '+' or sign == '-' then i = i + 1 end
        if not str:sub(i, i):match('%d') then error('无效的数字') end
        while str:sub(i, i):match('%d') do i = i + 1 end
    end
    local token = str:sub(start, i - 1)
    local n = tonumber(token)
    if not n then error('无效的数字') end
    return n, i
end

local function decodeValue(str, pos)
    local i = pos
    while true do
        local c = str:sub(i, i)
        if c == ' ' or c == '\t' or c == '\r' or c == '\n' then i = i + 1 else break end
    end
    local c = str:sub(i, i)
    if c == '"' then
        local s, nextPos = decodeString(str, i + 1)
        return s, nextPos
    elseif c == '{' then
        local obj = {}
        i = i + 1
        while true do
            while true do
                local w = str:sub(i, i)
                if w == ' ' or w == '\t' or w == '\r' or w == '\n' then i = i + 1 else break end
            end
            if str:sub(i, i) == '}' then return obj, i + 1 end
            if str:sub(i, i) ~= '"' then error('对象键必须是字符串') end
            local key
            key, i = decodeString(str, i + 1)
            while true do
                local w = str:sub(i, i)
                if w == ' ' or w == '\t' or w == '\r' or w == '\n' then i = i + 1 else break end
            end
            if str:sub(i, i) ~= ':' then error('对象缺少冒号') end
            i = i + 1
            local value
            value, i = decodeValue(str, i)
            obj[key] = value
            while true do
                local w = str:sub(i, i)
                if w == ' ' or w == '\t' or w == '\r' or w == '\n' then i = i + 1 else break end
            end
            local d = str:sub(i, i)
            if d == ',' then i = i + 1
            elseif d == '}' then return obj, i + 1
            else error('对象分隔符错误') end
        end
    elseif c == '[' then
        local arr = {}
        i = i + 1
        while true do
            while true do
                local w = str:sub(i, i)
                if w == ' ' or w == '\t' or w == '\r' or w == '\n' then i = i + 1 else break end
            end
            if str:sub(i, i) == ']' then return arr, i + 1 end
            local value
            value, i = decodeValue(str, i)
            arr[#arr + 1] = value
            while true do
                local w = str:sub(i, i)
                if w == ' ' or w == '\t' or w == '\r' or w == '\n' then i = i + 1 else break end
            end
            local d = str:sub(i, i)
            if d == ',' then i = i + 1
            elseif d == ']' then return arr, i + 1
            else error('数组分隔符错误') end
        end
    elseif str:sub(i, i + 3) == 'true' then
        return true, i + 4
    elseif str:sub(i, i + 4) == 'false' then
        return false, i + 5
    elseif str:sub(i, i + 3) == 'null' then
        return nil, i + 4
    elseif c == '-' or c:match('%d') then
        return decodeNumber(str, i)
    else
        error('无法识别的 JSON 值')
    end
end

--- 解码 JSON 文本。失败返回 nil, 错误信息。
function PangMenJson.decode(str)
    if type(str) ~= 'string' then return nil, 'JSON 内容不是字符串' end
    local ok, result, nextPos = pcall(function()
        local v, p = decodeValue(str, 1)
        local i = p
        while true do
            local c = str:sub(i, i)
            if c == ' ' or c == '\t' or c == '\r' or c == '\n' then i = i + 1 else break end
        end
        if i <= #str then error('JSON 末尾有多余内容') end
        return v, i
    end)
    if not ok then return nil, tostring(result) end
    return result, nextPos
end

return PangMenJson
