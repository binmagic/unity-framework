--[[
 * [INPUT]: 无外部依赖（纯 Lua 5.3 整数运算）
 * [OUTPUT]: 对外提供 GameAgentDigest（规范化串构造 + FNV-1a 32 位哈希）
 * [POS]: game-mcp M2 provider 的 digest 计算。契约 Snapshot.digest：flow + 窗口栈 + 控件状态位/值摘要 + flags
 * [PROTOCOL]: 变更时更新此头部,然后检查 CLAUDE.md
 *
 * 用途：game_wait.until=stable 与 diff 的廉价比较。digest 只覆盖关键状态，
 * 不保证逐帧一致（技术实现 §4.4）。
--]]

local GameAgentDigest = {}

-- 为什么用 32 位而不是 64 位：Lua 5.3 的十六进制整数字面量超过 2^63 会退化成 float
-- （0xcbf29ce484222325 与 0xFFFFFFFFFFFFFFFF 都会溢出），与 `&` 一起用会直接报错。
-- 32 位常量全部落在安全范围内；digest 只用于「状态是否变化」的廉价比较，32 位足够。
local OFFSET_BASIS = 0x811c9dc5   -- 2166136261
local PRIME = 0x01000193          -- 16777619
local MASK32 = 0xFFFFFFFF         -- 4294967295

--------------------------------------------------------------------------------
-- FNV-1a 32
--------------------------------------------------------------------------------

--- 对字符串做 FNV-1a 32 位哈希，返回 8 位十六进制串。
function GameAgentDigest.Fnv1a32(text)
    if type(text) ~= "string" then
        text = tostring(text)
    end

    local hash = OFFSET_BASIS
    local n = #text
    for i = 1, n do
        hash = ((hash ~ string.byte(text, i)) * PRIME) & MASK32
    end

    return string.format("%08x", hash)
end

--------------------------------------------------------------------------------
-- 规范化串
--------------------------------------------------------------------------------

local function appendPart(parts, text)
    parts[#parts + 1] = text
end

--- 值的摘要串：nil → "∅"；字符串截断 64 字符；表按 key 排序后拼。
local function valueDigest(value, depth)
    local t = type(value)
    if value == nil then
        return "∅"
    end
    if t == "string" then
        if #value > 64 then
            return string.sub(value, 1, 64) .. "…"
        end
        return value
    end
    if t == "number" or t == "boolean" then
        return tostring(value)
    end
    if t == "table" then
        if (depth or 0) > 2 then
            return "{…}"
        end
        local keys = {}
        for k in pairs(value) do
            keys[#keys + 1] = k
        end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        local segs = {}
        for i = 1, #keys do
            local k = keys[i]
            segs[#segs + 1] = tostring(k) .. "=" .. valueDigest(value[k], (depth or 0) + 1)
        end
        return "{" .. table.concat(segs, ",") .. "}"
    end
    return "?"
end

GameAgentDigest.ValueDigest = valueDigest

--- 构造规范化串。
-- @param input table { flow, windows, controls, flags }
--   flow     = { state, machine }
--   windows  = { { id, state, layer, modal, focus } }
--   controls = { { id, visible, enabled, selected, checked, editable, focus, value } }
--   flags    = { busy, inTransition, needsLogin, offline, paused }
-- @return string
function GameAgentDigest.Canonical(input)
    local parts = {}

    local flow = input.flow
    appendPart(parts, "flow=" .. tostring(flow and flow.state or "∅") ..
        "/" .. tostring(flow and flow.machine or "∅"))

    local flags = input.flags or {}
    local flagKeys = { "busy", "inTransition", "needsLogin", "offline", "paused" }
    local flagSegs = {}
    for i = 1, #flagKeys do
        local k = flagKeys[i]
        flagSegs[#flagSegs + 1] = k .. "=" .. (flags[k] == true and "1" or "0")
    end
    appendPart(parts, "flags=" .. table.concat(flagSegs, ","))

    -- 窗口：按 id 排序（与栈序解耦，避免纯层级重排导致 digest 抖动）
    local windows = {}
    for i = 1, #(input.windows or {}) do
        windows[#windows + 1] = input.windows[i]
    end
    table.sort(windows, function(a, b) return tostring(a.id) < tostring(b.id) end)

    appendPart(parts, "windows=" .. tostring(#windows))
    for i = 1, #windows do
        local w = windows[i]
        appendPart(parts, "w[" .. tostring(w.id) .. "]" ..
            tostring(w.state or "") .. "/" .. tostring(w.layer or "") ..
            (w.modal == true and "/m" or "") ..
            (w.focus == true and "/f" or ""))
    end

    -- 控件：按 id 排序，只取状态位与值摘要
    local controls = {}
    for i = 1, #(input.controls or {}) do
        controls[#controls + 1] = input.controls[i]
    end
    table.sort(controls, function(a, b) return tostring(a.id) < tostring(b.id) end)

    appendPart(parts, "controls=" .. tostring(#controls))
    for i = 1, #controls do
        local c = controls[i]
        appendPart(parts, "c[" .. tostring(c.id) .. "]" ..
            (c.visible == true and "v" or "-") ..
            (c.enabled == true and "e" or "-") ..
            (c.selected == true and "s" or "-") ..
            (c.checked == true and "c" or "-") ..
            (c.editable == true and "d" or "-") ..
            (c.focus == true and "f" or "-") ..
            "=" .. valueDigest(c.value, 0))
    end

    return table.concat(parts, "\n")
end

--- 一步算 digest。
function GameAgentDigest.Of(input)
    return GameAgentDigest.Fnv1a32(GameAgentDigest.Canonical(input))
end

return GameAgentDigest
