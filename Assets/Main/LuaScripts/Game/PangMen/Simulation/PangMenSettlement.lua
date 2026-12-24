--[[
-- [INPUT]: 依赖 PangMenStorageBag 与调用方传入的 PangMenProfile/战斗结果；不直接读写界面
-- [OUTPUT]: 提供 placeLoot(profile, loot) 与 settleBattle(profile, battle)，把结算掉落依次放入储物袋/临时背包/丢失清单
-- [POS]: 战斗结果到存档的结算桥，对应 H5 src/game/settlement.js；模拟层不直接落盘，由 Profile 统一保存
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenStorageBag = require "Game.PangMen.DataCenter.PangMenStorageBag"

local PangMenSettlement = {}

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

local function jsTruthy(v)
    if v == nil or v == false then return false end
    if type(v) == 'number' then return v ~= 0 and v == v end
    if type(v) == 'string' then return #v > 0 end
    return true
end

local function round(n)
    return math.floor(n + 0.5)
end

local function copyTable(t)
    local out = {}
    if type(t) == 'table' then
        for k, v in pairs(t) do out[k] = v end
    end
    return out
end

local function copyWithCount(item, count)
    local out = copyTable(item)
    out.count = count
    return out
end

--- 按单价从高到低把掉落塞进储物袋；塞不下的进临时背包，仍放不下的记入丢失。
--- 返回三段清单 { placed, temp, lost }，每段都是 { kind, id, count, ... } 的副本。
function PangMenSettlement.placeLoot(profile, loot)
    local placed, temp, lost = {}, {}, {}
    local list = {}
    for _, p in ipairs(loot or {}) do
        if type(p) == 'table' and jsTruthy(p.kind) then list[#list + 1] = p end
    end
    if #list == 0 then return { placed = placed, temp = temp, lost = lost } end

    local bag = PangMenStorageBag.New(profile.cfg, profile)
    local sorted = {}
    for i, p in ipairs(list) do sorted[i] = { item = p, order = i } end
    table.sort(sorted, function(a, b)
        local d = (toNumber(b.item.sellPrice) or 0) - (toNumber(a.item.sellPrice) or 0)
        if d ~= 0 then return d < 0 end
        d = (toNumber(b.item.count) or 0) - (toNumber(a.item.count) or 0)
        if d ~= 0 then return d < 0 end
        return a.order < b.order
    end)

    for _, wrapped in ipairs(sorted) do
        local item = wrapped.item
        local left = math.max(0, round(toNumber(item.count) or 0))
        if left > 0 then
            if bag:stackableOf(item.kind, item.id) then
                local probe = bag:makeEntry(item.kind, item.id, 1)
                local hasTile = false
                for _, e in ipairs(bag.entries) do
                    if e.kind == item.kind and e.id == item.id then hasTile = true; break end
                end
                if probe and (hasTile or bag:findSpot(probe)) then
                    profile:addToBag(item.kind, item.id, left)
                    bag:rebuild()
                    placed[#placed + 1] = copyWithCount(item, left)
                    left = 0
                end
            else
                local n = 0
                while left > 0 do
                    local probe = bag:makeEntry(item.kind, item.id, 1)
                    local spot = probe and bag:findSpot(probe)
                    if not spot then break end
                    profile:addToBag(item.kind, item.id, 1)
                    local slots = profile:bagSlotsOf(item.kind, item.id)
                    slots[#slots + 1] = { x = spot.x, y = spot.y, rot = 0, n = 1 }
                    profile:setBagSlots(item.kind, item.id, slots)
                    bag:rebuild()
                    n = n + 1
                    left = left - 1
                end
                if n > 0 then placed[#placed + 1] = copyWithCount(item, n) end
            end

            if left > 0 then
                local put = profile:tempBagAdd(item.kind, item.id, left)
                local added = math.max(0, math.min(left, toNumber(put and put.added) or 0))
                if added > 0 then temp[#temp + 1] = copyWithCount(item, added) end
                if added < left then lost[#lost + 1] = copyWithCount(item, left - added) end
            end
        end
    end
    return { placed = placed, temp = temp, lost = lost }
end

--- 结算整场战斗：胜/负写入 Profile，再把奖励掉落分发到袋子/临时背包/丢失。
function PangMenSettlement.settleBattle(profile, battle)
    local res = battle and battle.result
    if not res or not profile then return res end
    local reward
    if jsTruthy(res.win) then
        reward = profile:applyWin(battle.level, battle.jobId)
    else
        reward = profile:applyLose(battle.level)
    end
    local loot = PangMenSettlement.placeLoot(profile, reward.loot)
    local out = copyTable(res)
    for k, v in pairs(reward) do out[k] = v end
    out.lootPlaced = loot.placed
    out.lootTemp = loot.temp
    out.lootLost = loot.lost
    return out
end

return PangMenSettlement
