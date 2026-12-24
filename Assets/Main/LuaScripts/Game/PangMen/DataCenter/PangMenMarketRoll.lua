--[[
-- [INPUT]: 依赖 PangMenBit 的 32 位算术与调用方传入的 RNG；不依赖 Math.random
-- [OUTPUT]: 提供 seedOf(FNV-1a) 与 rollWeighted(放回加权抽样)，同 roll+tab 货单可复现
-- [POS]: PangMen 坊市货单算法，对应 H5 game/marketRoll.js；UI 与测试共用
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenBit = require "Game.PangMen.Util.PangMenBit"
local u32 = PangMenBit.u32
local imul32 = PangMenBit.imul32
local xor32 = PangMenBit.xor32

local PangMenMarketRoll = {}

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

local function forEachCharCode(s, fn)
    if utf8 and utf8.codes then
        for _, cp in utf8.codes(s) do
            if cp <= 0xFFFF then
                fn(cp)
            else
                local v = cp - 0x10000
                fn(0xD800 + (v >> 10))
                fn(0xDC00 + (v & 0x3FF))
            end
        end
    else
        for i = 1, #s do fn(s:byte(i)) end
    end
end

--- FNV-1a：把任意标签混合成 32 位种子；与 H5 一样按 UTF-16 码元迭代。
function PangMenMarketRoll.seedOf(...)
    local h = 2166136261
    local n = select('#', ...)
    for partIndex = 1, n do
        local part = select(partIndex, ...)
        local s = tostring(part)
        forEachCharCode(s, function(code)
            h = imul32(xor32(h, code), 16777619)
            h = u32(h)
        end)
        h = imul32(xor32(h, 0x2f), 16777619)
        h = u32(h)
    end
    return h ~= 0 and h or 1
end

--- 放回抽样：每次按 weight / total 抽取，允许重复；权重非法/<=0 按 1。
function PangMenMarketRoll.rollWeighted(pool, count, rng)
    local list = isArray(pool) and pool or {}
    local n = math.max(0, round(toNumber(count) or 0))
    if #list == 0 or n <= 0 then return {} end
    local weights = {}
    local total = 0
    for i = 1, #list do
        local w = toNumber(list[i] and list[i].weight)
        if w == nil or w ~= w or w <= 0 then w = 1 end
        weights[i] = w
        total = total + w
    end
    local out = {}
    for k = 1, n do
        local r = rng:next() * total
        local idx = #list
        for j = 1, #list do
            r = r - weights[j]
            if r <= 0 then
                idx = j
                break
            end
        end
        out[k] = list[idx].value
    end
    return out
end

return PangMenMarketRoll
