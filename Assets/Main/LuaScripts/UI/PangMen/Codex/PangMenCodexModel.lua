--[[
-- [INPUT]: 依赖 PangMenCodex 的 tabs/setTab/entriesOf/jobGroups
-- [OUTPUT]: 图鉴窗口的页签、当前页卡片（图标文本/短名/描述/元信息/解锁态；职业卡片带职业名以区分分组）快照
-- [POS]: P4 图鉴窗口模型层，对应 H5 ui/codex.js 的 entriesOf/jobGroups/makeCard
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenCodexModel = {}

local function firstChars(text, count)
    if not text or text == '' then return '' end
    local finish = utf8.offset(text, count + 1)
    if finish then return text:sub(1, finish - 1) end
    return text
end

local function iconText(entry)
    if not entry.unlocked then return '?' end
    local label = entry.short or entry.name or ''
    return firstChars(label, 2)
end

local function cardOf(entry)
    local label = entry.short or entry.name or ''
    local icon = iconText(entry)
    return {
        name = entry.name or '',
        short = entry.short,
        desc = entry.desc or '',
        meta = entry.meta or '',
        unlocked = entry.unlocked == true,
        question = entry.question == true,
        iconText = icon,
        cardText = icon .. '\n' .. label,
    }
end

function PangMenCodexModel.snapshot(codex, tab)
    if codex and codex.setTab then codex:setTab(tab) end
    local cards = {}
    if codex then
        if tab == 'job' then
            for _, group in ipairs(codex:jobGroups() or {}) do
                for _, entry in ipairs(group.entries or {}) do
                    local card = cardOf(entry)
                    local label = group.name .. ' · ' .. (entry.short or entry.name or '')
                    card.jobName = group.name
                    card.iconText = card.unlocked and firstChars(group.name, 2) or '?'
                    card.cardText = card.iconText .. '\n' .. label
                    cards[#cards + 1] = card
                end
            end
        else
            for _, entry in ipairs(codex:entriesOf() or {}) do
                cards[#cards + 1] = cardOf(entry)
            end
        end
    end
    return {
        tabs = (codex and codex:tabs()) or {},
        tab = tab,
        cards = cards,
    }
end

return PangMenCodexModel
