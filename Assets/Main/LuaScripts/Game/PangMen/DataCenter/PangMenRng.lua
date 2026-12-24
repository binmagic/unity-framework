--[[
-- [INPUT]: 依赖全局 BaseClass 与 PangMenBit 的 32 位算术
-- [OUTPUT]: 提供 mulberry32 确定性随机数：next/int/range/pick/chance/shuffle/state
-- [POS]: PangMen 模拟层随机源，替代 Math.random；同种子同序列，供战斗/坊市/回放比对
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenBit = require "Game.PangMen.Util.PangMenBit"
local u32 = PangMenBit.u32
local xor32 = PangMenBit.xor32
local imul32 = PangMenBit.imul32
local or32 = PangMenBit.or32
local shr32 = PangMenBit.shr32

local PangMenRng = BaseClass("PangMenRng")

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

function PangMenRng:__init(seed)
    local n = toNumber(seed)
    if n == nil or n ~= n then n = 0 end
    self.seed = u32(math.floor(n))
    self.s = self.seed ~= 0 and self.seed or 1
end

function PangMenRng:__delete()
    self.seed = nil
    self.s = nil
end

function PangMenRng:next()
    self.s = u32(self.s + 0x6D2B79F5)
    local t = self.s
    t = imul32(xor32(t, shr32(t, 15)), or32(t, 1))
    local t2 = u32(t + imul32(xor32(t, shr32(t, 7)), or32(t, 61)))
    t = xor32(t, t2)
    return u32(xor32(t, shr32(t, 14))) / 4294967296
end

function PangMenRng:int(n)
    return math.floor(self:next() * (toNumber(n) or 0))
end

function PangMenRng:range(a, b)
    return a + self:int(b - a + 1)
end

function PangMenRng:pick(arr)
    return arr[self:int(#arr) + 1]
end

function PangMenRng:chance(pct)
    return self:next() * 100 < (toNumber(pct) or 0)
end

function PangMenRng:shuffle(arr)
    local a = {}
    for i = 1, #arr do a[i] = arr[i] end
    for i = #a, 2, -1 do
        local j = self:int(i) + 1
        a[i], a[j] = a[j], a[i]
    end
    return a
end

function PangMenRng:state()
    return self.s
end

function PangMenRng:setState(v)
    local n = toNumber(v)
    if n == nil or n ~= n then n = 0 end
    self.s = u32(math.floor(n))
    if self.s == 0 then self.s = 1 end
end

function PangMenRng.randomSeed()
    local n = math.random(0, 65535) + math.random(0, 65535) * 65536
    n = u32(n)
    if n == 0 then n = 1 end
    return n
end

return PangMenRng
