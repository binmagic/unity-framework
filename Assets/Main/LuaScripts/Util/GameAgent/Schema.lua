--[[
 * [INPUT]: 无外部依赖（纯 Lua）
 * [OUTPUT]: 对外提供 GameAgentSchema（受限子集的参数校验、默认值填充、describe 输出）
 * [POS]: game-mcp M6 的参数校验层。Pack 注册 query / action 时声明 params schema，
 *        调用时由本模块校验；describe 用同一份声明回显，避免「文档与校验各说各话」
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 受限子集（技术实现 §6）：string / int / number / bool / enum / array / object。
 * 字段属性：required / default / min / max / values / desc。
 *
 * 为什么不用「校验失败就静默忽略」：Agent 传错参数时如果拿到一份「按默认值跑出来的结果」，
 * 它会以为操作成功了。宁可回 INVALID_ARGS 并在 hint 里点名是哪个字段、期望什么、实际收到什么。
 *
 * 未声明的字段一律忽略（不报错）：Agent 多传一个字段不是「参数不符 schema」，
 * 报错只会逼它去猜哪些字段能传。
--]]

local GameAgentSchema = {}

--- 允许的字段类型。
local TYPES = {
    string = true,
    int = true,
    number = true,
    bool = true,
    enum = true,
    array = true,
    object = true,
}

--------------------------------------------------------------------------------
-- 内部工具
--------------------------------------------------------------------------------

--- 构造一个校验失败描述。
local function fail(field, message, hint)
    return nil, {
        field = field,
        message = message,
        hint = hint,
    }
end

--- 把字段路径拼出来（嵌套时形如 items[].count）。
local function pathOf(prefix, name)
    if prefix == nil or prefix == "" then
        return name
    end
    return prefix .. "." .. name
end

--- 字符串长度（按 UTF-8 字符计，不按字节，避免中文被算成 3 倍）。
local function strLen(text)
    if utf8 ~= nil and utf8.len ~= nil then
        local len = utf8.len(text)
        if len ~= nil then
            return len
        end
    end
    return #text
end

--- 是否为 JSON null（Provider/Json 的 NULL 哨兵）。
local function isNull(v)
    if v == nil then
        return true
    end
    local mt = getmetatable(v)
    return mt ~= nil and mt.__jsonkind == "null"
end

--------------------------------------------------------------------------------
-- 单值校验
--------------------------------------------------------------------------------

--- 校验一个标量/复合值。
-- @param spec table  字段声明
-- @param value any  实际值（nil 表示未传）
-- @param path string  字段路径，用于报错
-- @return any normalized, table|nil fault
local function checkValue(spec, value, path)
    local declared = spec.type

    if declared == nil or not TYPES[declared] then
        return fail(path, "schema 声明的 type 非法: " .. tostring(declared),
            "type 取 string / int / number / bool / enum / array / object")
    end

    if declared == "string" then
        if type(value) ~= "string" then
            return fail(path, "字段 " .. path .. " 必须是字符串，实际收到 " .. type(value),
                "看 game_describe 的 params")
        end
        local len = strLen(value)
        if spec.min ~= nil and len < spec.min then
            return fail(path, "字段 " .. path .. " 长度 " .. len .. " 小于 min=" .. tostring(spec.min),
                "至少 " .. tostring(spec.min) .. " 个字符")
        end
        if spec.max ~= nil and len > spec.max then
            return fail(path, "字段 " .. path .. " 长度 " .. len .. " 大于 max=" .. tostring(spec.max),
                "最多 " .. tostring(spec.max) .. " 个字符")
        end
        return value, nil
    end

    if declared == "int" or declared == "number" then
        if type(value) ~= "number" then
            return fail(path, "字段 " .. path .. " 必须是数字，实际收到 " .. type(value),
                "看 game_describe 的 params")
        end
        if declared == "int" and math.type ~= nil and math.type(value) ~= "integer" then
            -- JSON 解码出来的整数在 Lua 5.3 里是 integer；但 1.0 也可能是客户端传的，
            -- 只要没有小数部分就放行，避免「传 3.0 被拒」这种无谓失败。
            if value ~= math.floor(value) then
                return fail(path, "字段 " .. path .. " 必须是整数，实际收到 " .. tostring(value),
                    "去掉小数部分")
            end
        end
        if spec.min ~= nil and value < spec.min then
            return fail(path, "字段 " .. path .. " 值 " .. tostring(value) .. " 小于 min=" .. tostring(spec.min),
                "不小于 " .. tostring(spec.min))
        end
        if spec.max ~= nil and value > spec.max then
            return fail(path, "字段 " .. path .. " 值 " .. tostring(value) .. " 大于 max=" .. tostring(spec.max),
                "不大于 " .. tostring(spec.max))
        end
        return value, nil
    end

    if declared == "bool" then
        if type(value) ~= "boolean" then
            return fail(path, "字段 " .. path .. " 必须是布尔值，实际收到 " .. type(value),
                "传 true 或 false（不要传字符串 \"true\"）")
        end
        return value, nil
    end

    if declared == "enum" then
        local values = spec.values
        if type(values) ~= "table" or #values == 0 then
            return fail(path, "schema 的 enum 缺少 values 列表", "注册时补 values")
        end
        for i = 1, #values do
            if values[i] == value then
                return value, nil
            end
        end
        return fail(path, "字段 " .. path .. " 的值不在枚举内: " .. tostring(value),
            "可选值: " .. table.concat(values, " | "))
    end

    if declared == "array" then
        if type(value) ~= "table" then
            return fail(path, "字段 " .. path .. " 必须是数组，实际收到 " .. type(value),
                "看 game_describe 的 params")
        end
        local n = #value
        if spec.min ~= nil and n < spec.min then
            return fail(path, "字段 " .. path .. " 元素数 " .. n .. " 小于 min=" .. tostring(spec.min),
                "至少 " .. tostring(spec.min) .. " 个")
        end
        if spec.max ~= nil and n > spec.max then
            return fail(path, "字段 " .. path .. " 元素数 " .. n .. " 大于 max=" .. tostring(spec.max),
                "最多 " .. tostring(spec.max) .. " 个")
        end

        local out = {}
        local itemSpec = spec.items
        for i = 1, n do
            if itemSpec == nil then
                out[i] = value[i]
            else
                local item, fault = checkValue(itemSpec, value[i], path .. "[]")
                if fault ~= nil then
                    return nil, fault
                end
                out[i] = item
            end
        end
        return out, nil
    end

    if declared == "object" then
        if type(value) ~= "table" then
            return fail(path, "字段 " .. path .. " 必须是对象，实际收到 " .. type(value),
                "看 game_describe 的 params")
        end
        local fields = spec.fields
        if fields == nil then
            -- 未声明子字段：原样放行（不做深校验）
            return value, nil
        end
        local sub, fault = GameAgentSchema.Validate(fields, value, path)
        if fault ~= nil then
            return nil, fault
        end
        return sub, nil
    end

    return fail(path, "未处理的 type: " .. tostring(declared), nil)
end

--------------------------------------------------------------------------------
-- 对外：校验
--------------------------------------------------------------------------------

--- 校验一份参数。
-- @param schema table|nil  { 字段名 = { type, required, default, min, max, values, desc } }
-- @param args table|nil  实际参数
-- @param prefix string|nil  字段路径前缀（嵌套 object 用）
-- @return table normalized, table|nil fault  fault = { field, message, hint }
function GameAgentSchema.Validate(schema, args, prefix)
    local out = {}
    local input = args
    if input == nil or isNull(input) then
        input = {}
    end
    if type(input) ~= "table" then
        return nil, {
            field = prefix or "",
            message = "参数必须是对象，实际收到 " .. type(input),
            hint = "params 传 JSON 对象",
        }
    end

    if schema == nil then
        -- 未声明 schema：不做校验，原样回传
        return input, nil
    end
    if type(schema) ~= "table" then
        return nil, {
            field = prefix or "",
            message = "schema 必须是表，实际收到 " .. type(schema),
            hint = "注册时 params 传 { 字段名 = { type = ... } }",
        }
    end

    -- 字段名排序：保证「同时缺两个必填字段」时报错稳定，不会每次随机点名不同的字段。
    local names = {}
    for name in pairs(schema) do
        if type(name) == "string" then
            names[#names + 1] = name
        end
    end
    table.sort(names)

    for i = 1, #names do
        local name = names[i]
        local spec = schema[name]
        local path = pathOf(prefix, name)

        if type(spec) ~= "table" then
            return nil, {
                field = path,
                message = "schema 字段 " .. path .. " 的声明不是表",
                hint = "每个字段声明形如 { type = \"string\", required = true }",
            }
        end

        local raw = input[name]
        local missing = raw == nil or isNull(raw)

        if missing then
            if spec.required == true then
                return nil, {
                    field = path,
                    message = "缺少必填字段 " .. path,
                    hint = spec.desc ~= nil
                        and (path .. "：" .. tostring(spec.desc))
                        or ("补上 " .. path .. "（" .. tostring(spec.type) .. "）"),
                }
            end

            if spec.default ~= nil then
                out[name] = spec.default
            end
            -- 既非必填也无默认值：字段不出现在 normalized 里，由调用方自己判空
        else
            local value, fault = checkValue(spec, raw, path)
            if fault ~= nil then
                return nil, fault
            end
            out[name] = value
        end
    end

    return out, nil
end

--------------------------------------------------------------------------------
-- 对外：describe 输出
--------------------------------------------------------------------------------

--- 把 schema 转成 describe 用的可读结构（字段数组，顺序稳定）。
-- @return table  { { name, type, required, default, min, max, values, desc } }
function GameAgentSchema.Describe(schema)
    local fields = {}
    if type(schema) ~= "table" then
        return fields
    end

    local names = {}
    for name in pairs(schema) do
        if type(name) == "string" then
            names[#names + 1] = name
        end
    end
    table.sort(names)

    for i = 1, #names do
        local name = names[i]
        local spec = schema[name]
        local item = {
            name = name,
            type = type(spec) == "table" and spec.type or nil,
            required = type(spec) == "table" and spec.required == true or false,
        }
        if type(spec) == "table" then
            if spec.default ~= nil then
                item.default = spec.default
            end
            if spec.min ~= nil then
                item.min = spec.min
            end
            if spec.max ~= nil then
                item.max = spec.max
            end
            if spec.values ~= nil then
                item.values = spec.values
            end
            if spec.desc ~= nil then
                item.desc = spec.desc
            end
            if spec.items ~= nil then
                item.items = GameAgentSchema.Describe({ __item = spec.items })[1]
            end
            if spec.fields ~= nil then
                item.fields = GameAgentSchema.Describe(spec.fields)
            end
        end
        fields[i] = item
    end

    return fields
end

--- 声明本身是否合法（注册期用：非法声明要在注册时就报错，不等到调用）。
-- @return boolean ok, string|nil reason
function GameAgentSchema.CheckDeclaration(schema)
    if schema == nil then
        return true, nil
    end
    if type(schema) ~= "table" then
        return false, "params schema 必须是表"
    end

    local names = {}
    for name in pairs(schema) do
        if type(name) ~= "string" then
            return false, "params 的字段名必须是字符串"
        end
        names[#names + 1] = name
    end
    table.sort(names)

    for i = 1, #names do
        local name = names[i]
        local spec = schema[name]
        if type(spec) ~= "table" then
            return false, "字段 " .. name .. " 的声明不是表"
        end
        if spec.type == nil or not TYPES[spec.type] then
            return false, "字段 " .. name .. " 的 type 非法: " .. tostring(spec.type) ..
                "（取 string / int / number / bool / enum / array / object）"
        end
        if spec.type == "enum" then
            if type(spec.values) ~= "table" or #spec.values == 0 then
                return false, "字段 " .. name .. " 是 enum 但没有 values 列表"
            end
        end
        if spec.type == "array" and spec.items ~= nil then
            local ok, reason = GameAgentSchema.CheckDeclaration({ __item = spec.items })
            if not ok then
                return false, "字段 " .. name .. " 的 items 声明非法: " .. tostring(reason)
            end
        end
        if spec.type == "object" and spec.fields ~= nil then
            local ok, reason = GameAgentSchema.CheckDeclaration(spec.fields)
            if not ok then
                return false, "字段 " .. name .. " 的 fields 声明非法: " .. tostring(reason)
            end
        end
        if spec.min ~= nil and spec.max ~= nil and spec.min > spec.max then
            return false, "字段 " .. name .. " 的 min 大于 max"
        end
    end

    return true, nil
end

return GameAgentSchema
