--[[
-- [INPUT]: 无配置/存档依赖；输入为纯 JSON 语义的指令表
-- [OUTPUT]: 校验并规范化 move/steer/build/upgrade/repair 指令，非法指令返回 nil
-- [POS]: 模拟层唯一输入入口，对应 H5 src/game/commands.js；只接受 JSON 数字，避免各端解析差异
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenCommands = {}

PangMenCommands.COMMAND_TYPES = { 'move', 'steer', 'build', 'upgrade', 'repair' }

local function isFinite(v)
    return type(v) == 'number' and v == v and v ~= math.huge and v ~= -math.huge
end

local function intField(raw, name)
    local v = raw[name]
    if isFinite(v) and v == math.floor(v) then return v end
    return nil
end

local function numField(raw, name)
    local v = raw[name]
    if isFinite(v) then return v end
    return nil
end

local function round(n)
    return math.floor(n + 0.5)
end

local function isCommandType(t)
    for _, v in ipairs(PangMenCommands.COMMAND_TYPES) do
        if v == t then return true end
    end
    return false
end

function PangMenCommands.normalizeCommand(raw)
    if type(raw) ~= 'table' then return nil end
    local typeName = raw.type and tostring(raw.type) or ''
    if not isCommandType(typeName) then return nil end

    if typeName == 'repair' then return { type = 'repair' } end

    if typeName == 'steer' then
        local dx = numField(raw, 'dx')
        local dy = numField(raw, 'dy')
        if dx == nil or dy == nil then return nil end
        local len = math.sqrt(dx * dx + dy * dy)
        local k = len > 1 and 1 / len or 1
        return {
            type = 'steer',
            dx = round(dx * k * 1000) / 1000,
            dy = round(dy * k * 1000) / 1000,
        }
    end

    local x = intField(raw, 'x')
    local y = intField(raw, 'y')
    if x == nil or y == nil then return nil end

    if typeName == 'move' then return { type = 'move', x = x, y = y } end
    if typeName == 'upgrade' then return { type = 'upgrade', x = x, y = y } end

    local defId = intField(raw, 'defId')
    if defId == nil then return nil end
    return { type = 'build', defId = defId, x = x, y = y }
end

return PangMenCommands
