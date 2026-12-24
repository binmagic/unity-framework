--[[
-- [INPUT]: 仅依赖 Lua 5.3 基础算术；小整数 0..255 的 XOR 查表在加载时构建
-- [OUTPUT]: 提供 u32/xor32/imul32/or32/shr32/add32，兼容 32 位与 64 位 Lua 整数实现
-- [POS]: PangMen 确定性算法（RNG/坊市种子）的 32 位无符号运算底座，避免 Fengari 等 32 位整数环境直接位运算溢出
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenBit = {}

local MOD32 = 4294967296

local XOR_BYTE = {}
for x = 0, 255 do
    local row = {}
    for y = 0, 255 do row[y] = x ~ y end
    XOR_BYTE[x] = row
end

function PangMenBit.u32(n)
    local m = n % MOD32
    if m < 0 then m = m + MOD32 end
    return m + 0.0
end

function PangMenBit.xor32(a, b)
    a = PangMenBit.u32(a)
    b = PangMenBit.u32(b)
    local a0 = a % 256
    local a1 = math.floor(a / 256) % 256
    local a2 = math.floor(a / 65536) % 256
    local a3 = math.floor(a / 16777216) % 256
    local b0 = b % 256
    local b1 = math.floor(b / 256) % 256
    local b2 = math.floor(b / 65536) % 256
    local b3 = math.floor(b / 16777216) % 256
    return XOR_BYTE[a0][b0]
        + XOR_BYTE[a1][b1] * 256.0
        + XOR_BYTE[a2][b2] * 65536.0
        + XOR_BYTE[a3][b3] * 16777216.0
end

function PangMenBit.imul32(a, b)
    a = PangMenBit.u32(a)
    b = PangMenBit.u32(b)
    local a0 = a % 65536
    local a1 = math.floor(a / 65536)
    local b0 = b % 65536
    local b1 = math.floor(b / 65536)
    local low = a0 * b0
    local mid = (a0 * b1 + a1 * b0) % 65536
    return (low + mid * 65536.0) % MOD32
end

function PangMenBit.or32(a, b)
    a = PangMenBit.u32(a)
    b = PangMenBit.u32(b)
    return math.floor((a + b + PangMenBit.xor32(a, b)) / 2)
end

function PangMenBit.shr32(a, n)
    return math.floor(PangMenBit.u32(a) / (2 ^ n))
end

function PangMenBit.add32(a, b)
    return PangMenBit.u32(PangMenBit.u32(a) + PangMenBit.u32(b))
end

return PangMenBit
