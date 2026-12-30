--[[
-- [INPUT]: 依赖 PangMenMarket 的商品/价格/限购/持有接口、PangMenProfile 的坊市/暂存/临时袋接口、PangMenStorageBag 的形状/袋子快照、PangMenConfig 的 itemIcon
-- [OUTPUT]: 坊市与储物袋窗口的只读视图快照：页签、货架卡片、商品详情、购买数量、袋格、暂存/临时袋、出售/合成/升级/整理文案、免费刷新剩余/已用文案、刷新按钮“免费/所需灵石”文案；卡片/暂存/临时/袋格快照带道具 icon 路径
-- [POS]: P4 坊市/储物袋窗口模型层，对应 H5 ui/market.js 的非 DOM 数据整理，供离线测试
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenStorageBag = require "Game.PangMen.DataCenter.PangMenStorageBag"
local PangMenShape = require "Game.PangMen.DataCenter.PangMenShape"

local PangMenMarketModel = {}

local CURRENCY = PangMenStorageBag.CURRENCY or 'currency'

local function toNumber(v)
    if type(v) == 'number' then return v end
    if type(v) == 'string' then
        local s = v:match('^%s*(.-)%s*$')
        if s == '' then return 0 end
        return tonumber(s)
    end
    return nil
end

local function formatNum(n)
    n = toNumber(n) or 0
    if n >= 1e8 then return string.format('%.2f', n / 1e8) .. '亿' end
    if n >= 1e4 then return string.format('%.1f', n / 1e4) .. '万' end
    return string.format('%.0f', math.floor(n))
end

-- 货币条目的 id 是 'lingShi'，真实图标挂在 90001 灵石上
local function itemIcon(market, kind, id)
    local cfg = market and market.cfg
    if not cfg then return '' end
    if kind == CURRENCY then return cfg:itemIcon(90001) end
    return cfg:itemIcon(id)
end

local function short(text, count)
    text = tostring(text or '')
    local finish = utf8.offset(text, count + 1)
    if finish then return text:sub(1, finish - 1) end
    return text
end

local function currencyName(cfg)
    local name = cfg and cfg.resourceName and cfg:resourceName('lingShi')
    return name or '灵石'
end

function PangMenMarketModel.tabs(cfg)
    local out = {}
    for _, tab in ipairs((cfg and cfg:marketTabs()) or {}) do
        out[#out + 1] = tab
    end
    return out
end

function PangMenMarketModel.shelf(market, tab)
    if not market then return {} end
    return market:shelf(tab) or {}
end

function PangMenMarketModel.shelfCard(market, entry)
    if not entry then return nil end
    local limit = market:limitTag(entry)
    local stock = toNumber(entry.stock) or 0
    local stockText = '剩 ' .. formatNum(stock)
    if limit and limit.text and limit.text ~= '' then
        stockText = limit.text .. ' · ' .. stockText
    end
    return {
        id = entry.id,
        kind = entry.kind,
        name = entry.name or '',
        priceText = market:priceText(entry),
        stockText = stockText,
        quality = market:qualityOf(entry),
        icon = itemIcon(market, entry.kind, entry.id),
    }
end

function PangMenMarketModel.shelfDetail(market, profile, entry)
    if not entry then return '' end
    local row = entry.row or {}
    local limit = market:limitTag(entry)
    local lines = { entry.name or '' }
    if entry.kind == 'shop' then
        lines[#lines + 1] = '建筑 · ' .. (entry.tab or '')
    elseif entry.tab and entry.tab ~= '' then
        lines[#lines + 1] = entry.tab
    end
    lines[#lines + 1] = '单价：' .. market:priceText(entry)
    lines[#lines + 1] = '持有：' .. formatNum(market:ownedOf(entry.kind, entry.id))
        .. ' 件 · 暂存：' .. formatNum(profile:stagingCountOf(entry.kind, entry.id)) .. ' 件'
    lines[#lines + 1] = '货架剩余：' .. formatNum(entry.stock)
    if limit and limit.text and limit.text ~= '' then
        lines[#lines + 1] = '限购：' .. limit.text
    end
    if row.currencyType == 'ad' then
        lines[#lines + 1] = '支付：看广告（不扣灵石）'
    end
    lines[#lines + 1] = ''
    lines[#lines + 1] = entry.desc or '暂无说明'
    return table.concat(lines, '\n')
end

function PangMenMarketModel.buyInfo(profile, market, entry, mode)
    mode = mode or 'lingShi'
    if not entry then return { ok = false, max = 0, reason = '商品不存在' } end
    local row = entry.row or {}
    local unit = toNumber(row.lingShiPrice) or 0
    local stock = toNumber(entry.stock)
    stock = stock or 999
    local chk = profile:canBuyItem(entry.kind, entry.id, mode)
    local ok = chk and chk.ok == true and stock > 0
    local max = 0
    if ok then
        max = math.min(profile:maxBuyCount(entry.kind, entry.id, mode), stock, 999)
    end
    local reason = stock <= 0 and '已售罄' or (chk and chk.reason) or '暂不可买'
    if ok and max <= 0 then
        ok = false
        reason = '暂不可买'
    end
    local total = 0
    if mode ~= 'ad' then
        total = unit
    end
    local payText = mode == 'ad' and '免费' or (formatNum(total) .. ' ' .. currencyName(profile.cfg) .. '/件')
    local lines = {
        entry.name or '',
        '持有：' .. formatNum(market:ownedOf(entry.kind, entry.id))
            .. ' 件 · 暂存：' .. formatNum(profile:stagingCountOf(entry.kind, entry.id)) .. ' 件',
        '货架剩余：' .. formatNum(stock),
        '单价：' .. payText,
        mode == 'ad' and '数量：×1' or ('数量上限：×' .. formatNum(max)),
    }
    return {
        ok = ok,
        max = max,
        unit = unit,
        stock = stock,
        reason = reason,
        payText = payText,
        body = table.concat(lines, '\n'),
    }
end

function PangMenMarketModel.sellInfo(entry, cfg)
    if not entry then return nil end
    local unit = math.max(0, toNumber(entry.sellPrice) or 0)
    local discard = unit <= 0
    local name = entry.name or ''
    local cur = currencyName(cfg)
    local hint
    if discard then
        hint = string.format('「%s」持有 %s 件 · 丢弃后不返还%s', name, formatNum(entry.count), cur)
    else
        hint = string.format('「%s」持有 %s 件 · 单件返还 %s %s', name, formatNum(entry.count), formatNum(unit), cur)
    end
    return {
        ok = not entry.locked,
        discard = discard,
        unit = unit,
        max = math.max(0, toNumber(entry.count) or 0),
        title = discard and '丢弃' or '售卖',
        hint = hint,
        confirmLabel = discard and '确认丢弃' or '确认售卖',
    }
end

function PangMenMarketModel.sellTotal(entry, cfg, qty)
    qty = math.max(0, math.floor(toNumber(qty) or 0))
    local unit = math.max(0, toNumber(entry and entry.sellPrice) or 0)
    if unit <= 0 then
        return '预计丢弃：' .. qty .. ' 件'
    end
    return '预计返还：' .. formatNum(qty * unit) .. ' ' .. currencyName(cfg)
end

function PangMenMarketModel.mergeInfo(bag, entry)
    if not bag or not entry then return { ok = false, reason = '物品不存在' } end
    return bag:mergePreview(entry)
end

function PangMenMarketModel.mergeDetail(preview, src, dst)
    if not preview or not preview.ok then return '' end
    local lines = {}
    if dst then
        lines[#lines + 1] = '以「' .. (dst.name or '') .. '」为落点，消耗两件同类物品，落点这件将升级。'
    else
        lines[#lines + 1] = '合成会消耗下列物品，确认后不可撤销：'
    end
    lines[#lines + 1] = '消耗：' .. (preview.name or src and src.name or '') .. ' ×' .. formatNum(preview.need)
    if (toNumber(preview.cost) or 0) > 0 then
        lines[#lines + 1] = '消耗灵石：' .. formatNum(preview.cost)
    end
    lines[#lines + 1] = '得到：' .. (preview.targetName or '') .. ' ×1'
    lines[#lines + 1] = '占地：' .. tostring(preview.fromCells or 0) .. ' 格 → ' .. tostring(preview.toCells or 0) .. ' 格'
    return table.concat(lines, '\n')
end

function PangMenMarketModel.upgradeDetail(profile, up)
    if not up then return '' end
    local lines = {
        string.format('储物袋 %s 级 → %s 级', tostring(profile:bagLevel()), tostring(up.nextLevel)),
        string.format('容量：%d 列 × %d 行（%d 格）→ %d 列 × %d 行（%d 格）',
            profile:bagCols(), profile:bagRows(), profile:bagCells(),
            profile:bagCols(), up.rows, up.cells),
        '升级消耗：',
    }
    for _, item in ipairs(up.items or {}) do
        lines[#lines + 1] = string.format('%s：袋里有 %s / 需要 %s',
            item.name or tostring(item.id), formatNum(item.have), formatNum(item.n))
    end
    if not up.ok then
        lines[#lines + 1] = ''
        lines[#lines + 1] = '升级材料不足，按钮已置灰'
    end
    return table.concat(lines, '\n')
end

function PangMenMarketModel.bagDetail(bag, entry, cfg)
    if not entry then return '' end
    local lines = { (entry.name or '') .. ' ×' .. formatNum(entry.count) }
    if entry.category and entry.category ~= '' then lines[#lines + 1] = entry.category end
    if entry.desc and entry.desc ~= '' then lines[#lines + 1] = entry.desc end
    local price = math.max(0, toNumber(entry.sellPrice) or 0)
    if entry.locked then
        lines[#lines + 1] = '不可出售，可在袋内移动'
    elseif price > 0 then
        lines[#lines + 1] = '卖价 ' .. formatNum(price) .. ' ' .. currencyName(cfg) .. '/件'
    else
        lines[#lines + 1] = '无售卖价，可丢弃'
    end
    for _, row in ipairs(entry.details or {}) do
        lines[#lines + 1] = tostring(row[1]) .. '：' .. tostring(row[2])
    end
    if bag and not entry.locked then
        local merge = bag:mergePreview(entry)
        if merge.ok then
            lines[#lines + 1] = '合成：凑满 ' .. formatNum(merge.need) .. ' 件可合成「' .. (merge.targetName or '') .. '」'
        end
    end
    return table.concat(lines, '\n')
end

function PangMenMarketModel.bagInfo(profile, bag)
    local used = 0
    local overflow = 0
    for _, e in ipairs((bag and bag.entries) or {}) do
        if e.pos then
            local shape = e.shape
            used = used + #((shape and shape.cells) or {})
        elseif e.kind ~= CURRENCY then
            overflow = overflow + 1
        end
    end
    local capacity = profile:bagCells()
    local value = bag and bag:totalValue() or 0
    return {
        rows = profile:bagRows(),
        cols = profile:bagCols(),
        capacity = capacity,
        used = used,
        overflow = overflow,
        value = value,
        headerText = string.format('储物袋 %d×%d · 已用 %d/%d 格 · 估值 %s %s',
            profile:bagCols(), profile:bagRows(), used, capacity, formatNum(value), currencyName(profile.cfg)),
        titleText = string.format('储物袋 %d×%d · %d 格',
            profile:bagCols(), profile:bagRows(), capacity),
    }
end

function PangMenMarketModel.stagingRows(profile, bag, market)
    local list = profile:stagingList() or {}
    local slots = profile:stagingSlots()
    local out = {}
    for i = 1, slots do
        local raw = list[i]
        if raw then
            local entry = bag:makeEntry(raw.kind, raw.id, raw.count)
            local name = (entry and entry.name) or ('#' .. tostring(raw.id))
            out[i] = {
                kind = raw.kind,
                id = raw.id,
                count = raw.count,
                raw = raw,
                name = name,
                quality = market and market:qualityOf(raw) or 0,
                text = name .. ' ×' .. formatNum(raw.count),
                icon = itemIcon(market, raw.kind, raw.id),
            }
        else
            out[i] = { empty = true, text = '空' }
        end
    end
    return out
end

function PangMenMarketModel.tempRows(profile, bag, market)
    local list = profile:tempBagList() or {}
    local slots = profile:tempBagSlots()
    local out = {}
    for i = 1, slots do
        local raw = list[i]
        if raw then
            local entry = bag:makeEntry(raw.kind, raw.id, raw.count)
            local name = (entry and entry.name) or ('#' .. tostring(raw.id))
            out[i] = {
                kind = raw.kind,
                id = raw.id,
                count = raw.count,
                raw = raw,
                name = name,
                quality = market and market:qualityOf(raw) or 0,
                text = name .. ' ×' .. formatNum(raw.count),
                icon = itemIcon(market, raw.kind, raw.id),
            }
        else
            out[i] = { empty = true, text = '空' }
        end
    end
    return out
end

function PangMenMarketModel.bagCells(bag, market)
    local out = {}
    if not bag then return out end
    for _, e in ipairs(bag.entries or {}) do
        if e.pos then
            local shape = PangMenStorageBag.shapeAt(e.shape, e.pos.rot)
            local count = math.max(0, toNumber(e.count) or 0)
            local label
            if e.kind == CURRENCY then
                label = (e.name or '灵石') .. '\n' .. formatNum(count)
            else
                label = short(e.name or '', 3)
                if count > 1 then label = label .. '\n×' .. formatNum(count) end
            end
            for i, cell in ipairs(shape.cells or {}) do
                local x = e.pos.x + cell.x
                local y = e.pos.y + cell.y
                local idx = y * bag.cols + x + 1
                if idx >= 1 and idx <= 78 then
                    out[idx] = {
                        entry = e,
                        key = e.key,
                        kind = e.kind,
                        quality = market and market:qualityOf(e) or 0,
                        text = i == 1 and label or '·',
                    }
                end
            end
        end
    end
    return out
end

function PangMenMarketModel.bagTiles(bag, market)
    local out = {}
    if not bag then return out end
    for _, e in ipairs(bag.entries or {}) do
        if e.pos then
            local shape = PangMenStorageBag.shapeAt(e.shape, e.pos.rot)
            local nonRect = #(shape.cells or {}) ~= (shape.w * shape.h)
            out[#out + 1] = {
                entry = e,
                key = e.key,
                kind = e.kind,
                id = e.id,
                x = e.pos.x,
                y = e.pos.y,
                w = shape.w,
                h = shape.h,
                count = math.max(0, toNumber(e.count) or 0),
                quality = market and market:qualityOf(e) or 0,
                nonRect = nonRect,
                center = nonRect and PangMenShape.centerCell(shape) or nil,
                icon = itemIcon(market, e.kind, e.id),
                name = e.name or '',
            }
        end
    end
    return out
end

function PangMenMarketModel.refreshLabel(market)
    local left = market and market:freeRefreshLeft() or 0
    return string.format('刷新（今日免费 %s 次）', formatNum(left))
end

function PangMenMarketModel.freeRefreshCap(market)
    local cap = 0
    if market and market.cfg and market.cfg.num then
        cap = toNumber(market.cfg:num('MarketFreeRefreshPerDay', 2)) or 0
    end
    return math.max(0, math.floor(cap + 0.5))
end

function PangMenMarketModel.refreshRemainLabel(market)
    local left = market and market:freeRefreshLeft() or 0
    return string.format('剩余（今日免费 %s 次）', formatNum(left))
end

function PangMenMarketModel.refreshProgressLabel(market)
    local cap = PangMenMarketModel.freeRefreshCap(market)
    local left = market and market:freeRefreshLeft() or 0
    local used = math.max(0, cap - left)
    return string.format('刷新 %s/%s · 点击刷新', formatNum(used), formatNum(cap))
end

-- 货架刷新按钮：免费时只显示“免费”；免费用完后显示单次所需灵石
function PangMenMarketModel.refreshButtonLabel(market)
    if (market and market:freeRefreshLeft() or 0) > 0 then
        return '免费'
    end
    local cost = 0
    if market and market.cfg and market.cfg.num then
        cost = toNumber(market.cfg:num('MarketRefreshLingShi', 50)) or 0
    end
    if cost <= 0 then return '免费' end
    return formatNum(cost) .. ' 灵石'
end

function PangMenMarketModel.freeRefreshLeft(market)
    return market and market:freeRefreshLeft() or 0
end

return PangMenMarketModel
