--[[
-- [INPUT]: 依赖 PangMenConfig 的 monster/job/realm/treasure/partOf 访问器与 PangMenProfile 的图鉴/职业状态；不依赖 DOM
-- [OUTPUT]: 图鉴 UI 数据源：三页签、怪物按 baseId 归组条目、职业×境界分组条目、珍宝条目及解锁/文案字段
-- [POS]: PangMen 图鉴数据层，对应 H5 ui/codex.js 的 entriesOf/jobGroups 与页签常量；图标由表现层按 id 生成
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenCodex = BaseClass("PangMenCodex")

local TABS = {
    { key = 'monster', name = '怪物' },
    { key = 'job', name = '职业' },
    { key = 'treasure', name = '珍宝' },
}

local function toNumber(v)
    if v == nil then return nil end
    if type(v) == 'number' then return v end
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

local function numText(n)
    if n == nil then return 'nil' end
    if type(n) == 'number' and n == math.floor(n) then return string.format('%.0f', n) end
    return tostring(n)
end

function PangMenCodex:__init(cfg, profile)
    self.cfg = cfg
    self.profile = profile
    self.tab = 'monster'
end

function PangMenCodex:__delete()
    self.cfg = nil
    self.profile = nil
    self.tab = nil
end

function PangMenCodex:tabs()
    local out = {}
    for i, t in ipairs(TABS) do out[i] = { key = t.key, name = t.name } end
    return out
end

function PangMenCodex:setTab(key)
    self.tab = key
end

function PangMenCodex:isSeen(seen, id)
    return id ~= nil and seen[id] == true
end

function PangMenCodex:entriesOf()
    local tab = self.tab or 'monster'
    if tab == 'monster' then
        local seen = {}
        for _, id in ipairs(self.profile:seenMonsterIds()) do seen[id] = true end
        local order = {}
        local groups = {}
        for _, m in ipairs(self.cfg.tables.monster or {}) do
            local key = m.baseId
            local g = groups[key]
            if not g then
                g = { rows = {} }
                groups[key] = g
                order[#order + 1] = key
            end
            g.rows[#g.rows + 1] = m
        end
        local out = {}
        for _, key in ipairs(order) do
            local rows = groups[key].rows
            local def = rows[1]
            for _, r in ipairs(rows) do
                if r.lv == 1 then def = r; break end
            end
            local hit = false
            local maxLv = 0
            for _, r in ipairs(rows) do
                if seen[r.id] then hit = true end
                local lv = toNumber(r.lv) or 0
                if lv > maxLv then maxLv = lv end
            end
            out[#out + 1] = {
                baseId = key,
                id = def.id,
                name = def.name,
                desc = def.desc or '暂无描述。',
                meta = '等级 1~' .. numText(maxLv) .. ' · ' .. (hit and '已收录' or '尚未遇见'),
                unlocked = hit,
                question = not hit,
            }
        end
        return out
    end
    if tab == 'job' then return {} end
    local out = {}
    for _, t in ipairs(self.cfg.tables.treasure or {}) do
        local owned = self.profile:treasureOwned(t.id) > 0
        out[#out + 1] = {
            id = t.id,
            name = t.name,
            desc = t.desc or '暂无描述。',
            meta = numText(t.lingShiPrice) .. ' 灵石 · ' .. (owned and '已购入' or '未购入'),
            unlocked = owned,
            question = not owned,
        }
    end
    return out
end

function PangMenCodex:jobGroups()
    local realms = self.cfg.tables.realm or {}
    local seqs = { 0 }
    for _, r in ipairs(realms) do seqs[#seqs + 1] = toNumber(r.seq) end
    local out = {}
    for _, j in ipairs(self.cfg.tables.job or {}) do
        local st = self.profile:jobState(j.id)
        local jobUnlocked = jsTruthy(st.unlocked)
        local level = toNumber(st.realm) or 0
        local entries = {}
        for _, seq in ipairs(seqs) do
            local def = seq == 0 and nil or self.cfg:realm(seq)
            local part = seq == 0 and nil or self.cfg:partOf(j.id, seq)
            local label = seq == 0 and '凡人' or ((def and def.name) or ('第' .. numText(seq) .. '境'))
            local unlocked = jobUnlocked and level >= seq
            local desc
            if seq == 0 then
                desc = j.name .. '的凡人之身，尚未显化异象。'
            else
                desc = (part and part.desc) or (label .. '：暂无异象描述。')
            end
            local partName = (part and part.partName) or ''
            local meta
            if not jobUnlocked then
                meta = '职业未解锁 · 需 ' .. numText(j.unlockLingShi) .. ' 灵石'
            elseif unlocked then
                meta = label .. (partName ~= '' and (' · 异象：' .. partName) or '') .. ' · 已显化'
            else
                meta = label .. ' · 需达到该境界后显化（当前 ' .. self.profile:realmName(j.id) .. '）'
            end
            entries[#entries + 1] = {
                jobId = j.id,
                seq = seq,
                name = j.name .. ' · ' .. label,
                short = label,
                desc = desc,
                meta = meta,
                unlocked = unlocked,
                question = not unlocked,
            }
        end
        out[#out + 1] = { name = j.name, entries = entries }
    end
    return out
end

return PangMenCodex
