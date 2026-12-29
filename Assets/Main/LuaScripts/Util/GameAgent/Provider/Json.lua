--[[
 * [INPUT]: 无外部依赖（纯 Lua）
 * [OUTPUT]: 对外提供 GameAgentJson（显式区分数组/对象的 JSON 编码器；键排序保证输出稳定）
 * [POS]: game-mcp M2 provider 的 JSON 输出层。替代 rapidjson.encode 的原因见下
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 为什么不用 rapidjson.encode：
 *   1) 空表会被编码成 `{}`（对象），而 controls / windows / hints / actions / tags
 *      在没有元素时必须是 `[]`；C# 侧解析成对象后遍历会静默取到 0 条。
 *   2) 无法表达 null（Lua 没有 nil 槽位，字段直接消失），而契约里 truncated / value / hint
 *      需要「字段存在但为 null」与「字段缺失」可区分。
 *   3) 对象键序不保证稳定，digest 与 diff 的文本比较需要确定性输出。
 *
 * 约定：数组必须用 GameAgentJson.Array{} 包一层；未包装的普通 table 一律按对象编码。
--]]

local GameAgentJson = {}

local ARRAY_MT = { __jsonkind = "array" }
local OBJECT_MT = { __jsonkind = "object" }
local NULL_MT = { __jsonkind = "null" }

local NULL = setmetatable({}, NULL_MT)

--------------------------------------------------------------------------------
-- 构造
--------------------------------------------------------------------------------

--- 标记为数组。
function GameAgentJson.Array(t)
    return setmetatable(t or {}, ARRAY_MT)
end

--- 标记为对象。
function GameAgentJson.Object(t)
    return setmetatable(t or {}, OBJECT_MT)
end

--- JSON null（区别于「字段缺失」）。
function GameAgentJson.Null()
    return NULL
end

--- 显式 null 的简写。
GameAgentJson.NULL = NULL

--------------------------------------------------------------------------------
-- 转义
--------------------------------------------------------------------------------

local ESCAPES = {
    ['"'] = '\\"',
    ['\\'] = '\\\\',
    ['\b'] = '\\b',
    ['\f'] = '\\f',
    ['\n'] = '\\n',
    ['\r'] = '\\r',
    ['\t'] = '\\t',
}

local function escapeString(s)
    return '"' .. string.gsub(s, '[%z\1-\31\\"]', function(c)
        local e = ESCAPES[c]
        if e ~= nil then
            return e
        end
        return string.format("\\u%04x", string.byte(c))
    end) .. '"'
end

--------------------------------------------------------------------------------
-- 编码
--------------------------------------------------------------------------------

local function isArray(t)
    local mt = getmetatable(t)
    return mt ~= nil and mt.__jsonkind == "array"
end

local function isNull(v)
    local mt = getmetatable(v)
    return mt ~= nil and mt.__jsonkind == "null"
end

local encodeValue

local function encodeNumber(n)
    if n ~= n then
        -- NaN 不是合法 JSON，退化成 null
        return "null"
    end
    if n == math.huge or n == -math.huge then
        return "null"
    end
    if math.type(n) == "integer" then
        return tostring(n)
    end
    -- 浮点：%.14g 保留足够精度且不产生科学计数法噪声
    local s = string.format("%.14g", n)
    return s
end

local function encodeTable(t, out, depth)
    if depth > 32 then
        out[#out + 1] = "null"
        return
    end

    if isArray(t) then
        out[#out + 1] = "["
        local n = #t
        for i = 1, n do
            if i > 1 then
                out[#out + 1] = ","
            end
            encodeValue(t[i], out, depth + 1)
        end
        out[#out + 1] = "]"
        return
    end

    -- 兜底：普通 table 若只有整数键（1..n），按数组编码。
    -- 否则数字键会在下面的对象分支里被静默丢掉，字段变成 {}，问题极难定位。
    -- 空表仍然按对象（{}），要表达空数组必须显式 Json.Array{}。
    local hasStringKey = false
    local maxIndex = 0
    local intCount = 0
    for k in pairs(t) do
        if type(k) == "string" then
            hasStringKey = true
            break
        elseif type(k) == "number" then
            intCount = intCount + 1
            if k > maxIndex then
                maxIndex = k
            end
        end
    end

    if not hasStringKey and intCount > 0 and intCount == maxIndex then
        out[#out + 1] = "["
        for i = 1, maxIndex do
            if i > 1 then
                out[#out + 1] = ","
            end
            encodeValue(t[i], out, depth + 1)
        end
        out[#out + 1] = "]"
        return
    end

    -- 对象：键排序保证输出稳定
    local keys = {}
    for k in pairs(t) do
        if type(k) == "string" then
            keys[#keys + 1] = k
        end
    end
    table.sort(keys)

    out[#out + 1] = "{"
    local first = true
    for i = 1, #keys do
        local k = keys[i]
        local v = t[k]
        -- nil 值直接跳过（字段缺失）；要表达 null 必须用 GameAgentJson.Null()
        if v ~= nil then
            if not first then
                out[#out + 1] = ","
            end
            first = false
            out[#out + 1] = escapeString(k)
            out[#out + 1] = ":"
            encodeValue(v, out, depth + 1)
        end
    end
    out[#out + 1] = "}"
end

encodeValue = function(v, out, depth)
    local t = type(v)
    if v == nil then
        out[#out + 1] = "null"
        return
    end
    if isNull(v) then
        out[#out + 1] = "null"
        return
    end
    if t == "boolean" then
        out[#out + 1] = v and "true" or "false"
        return
    end
    if t == "number" then
        out[#out + 1] = encodeNumber(v)
        return
    end
    if t == "string" then
        out[#out + 1] = escapeString(v)
        return
    end
    if t == "table" then
        encodeTable(v, out, depth)
        return
    end
    -- userdata / function 等不支持的类型
    out[#out + 1] = "null"
end

--- 编码为 JSON 文本。
function GameAgentJson.Encode(value)
    local out = {}
    encodeValue(value, out, 0)
    return table.concat(out)
end

--------------------------------------------------------------------------------
-- 解码（仅解析桥侧下发的 argsJson；受限子集，够用即可）
--------------------------------------------------------------------------------

local function skipSpace(s, i)
    local _, j = string.find(s, "^[ \t\r\n]*", i)
    return (j or i - 1) + 1
end

local parseValue

local function parseString(s, i)
    -- s[i] == '"'
    local out = {}
    local j = i + 1
    local n = #s
    while j <= n do
        local c = string.sub(s, j, j)
        if c == '"' then
            return table.concat(out), j + 1
        end
        if c == "\\" then
            local e = string.sub(s, j + 1, j + 1)
            if e == "n" then
                out[#out + 1] = "\n"
            elseif e == "t" then
                out[#out + 1] = "\t"
            elseif e == "r" then
                out[#out + 1] = "\r"
            elseif e == "b" then
                out[#out + 1] = "\b"
            elseif e == "f" then
                out[#out + 1] = "\f"
            elseif e == "u" then
                local hex = string.sub(s, j + 2, j + 5)
                local code = tonumber(hex, 16)
                if code ~= nil and utf8 ~= nil and utf8.char ~= nil then
                    out[#out + 1] = utf8.char(code)
                end
                j = j + 4
            else
                out[#out + 1] = e
            end
            j = j + 2
        else
            out[#out + 1] = c
            j = j + 1
        end
    end
    return nil, nil, "unterminated-string"
end

local function parseNumber(s, i)
    local _, j = string.find(s, "^-?%d+%.?%d*[eE]?[+-]?%d*", i)
    if j == nil then
        return nil, nil, "bad-number"
    end
    local text = string.sub(s, i, j)
    local n = tonumber(text)
    if n == nil then
        return nil, nil, "bad-number"
    end
    return n, j + 1, nil
end

parseValue = function(s, i, depth)
    if depth > 32 then
        return nil, nil, "too-deep"
    end

    i = skipSpace(s, i)
    local c = string.sub(s, i, i)

    if c == "" then
        return nil, nil, "unexpected-end"
    end

    if c == "{" then
        local obj = {}
        local j = skipSpace(s, i + 1)
        if string.sub(s, j, j) == "}" then
            return obj, j + 1, nil
        end
        while true do
            j = skipSpace(s, j)
            if string.sub(s, j, j) ~= '"' then
                return nil, nil, "expected-key"
            end
            local key, nextJ, err = parseString(s, j)
            if key == nil then
                return nil, nil, err
            end
            j = skipSpace(s, nextJ)
            if string.sub(s, j, j) ~= ":" then
                return nil, nil, "expected-colon"
            end
            local value, afterValue, verr = parseValue(s, j + 1, depth + 1)
            if verr ~= nil then
                return nil, nil, verr
            end
            obj[key] = value
            j = skipSpace(s, afterValue)
            local sep = string.sub(s, j, j)
            if sep == "," then
                j = j + 1
            elseif sep == "}" then
                return obj, j + 1, nil
            else
                return nil, nil, "expected-comma-or-brace"
            end
        end
    end

    if c == "[" then
        local arr = setmetatable({}, ARRAY_MT)
        local j = skipSpace(s, i + 1)
        if string.sub(s, j, j) == "]" then
            return arr, j + 1, nil
        end
        local idx = 1
        while true do
            local value, afterValue, err = parseValue(s, j, depth + 1)
            if err ~= nil then
                return nil, nil, err
            end
            arr[idx] = value
            idx = idx + 1
            j = skipSpace(s, afterValue)
            local sep = string.sub(s, j, j)
            if sep == "," then
                j = j + 1
            elseif sep == "]" then
                return arr, j + 1, nil
            else
                return nil, nil, "expected-comma-or-bracket"
            end
        end
    end

    if c == '"' then
        local str, nextJ, err = parseString(s, i)
        if str == nil then
            return nil, nil, err
        end
        return str, nextJ, nil
    end

    if string.sub(s, i, i + 3) == "true" then
        return true, i + 4, nil
    end
    if string.sub(s, i, i + 4) == "false" then
        return false, i + 5, nil
    end
    if string.sub(s, i, i + 3) == "null" then
        return NULL, i + 4, nil
    end

    if string.find(c, "[%-%d]") ~= nil then
        local n, nextJ, err = parseNumber(s, i)
        if n == nil then
            return nil, nil, err
        end
        return n, nextJ, nil
    end

    return nil, nil, "unexpected-token"
end

--- 解码 JSON 文本。失败返回 nil + 错误串。
function GameAgentJson.Decode(text)
    if type(text) ~= "string" or text == "" then
        return nil, "empty"
    end
    local value, _, err = parseValue(text, 1, 0)
    if err ~= nil then
        return nil, err
    end
    return value, nil
end

--- 值是否为 JSON null。
function GameAgentJson.IsNull(v)
    return v == nil or isNull(v)
end

--- 值是否为数组。
function GameAgentJson.IsArray(v)
    return type(v) == "table" and isArray(v)
end

return GameAgentJson
