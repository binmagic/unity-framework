--[[
-- [INPUT]: 依赖 PangMenConfig 的商品/建筑/页签访问器、PangMenProfile 的坊市/货架/持有接口、PangMenRng 与 PangMenMarketRoll
-- [OUTPUT]: 坊市 UI 数据源：页签商品、按轮次货单、价格/限购/持有/品质/免费刷新等只读视图数据
-- [POS]: PangMen 坊市数据层，对应 H5 ui/market.js 的 itemsOfTab/shelfItems/priceText/limitTag/ownedOf/freeRefreshLeft 等非 DOM 部分
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenRng = require "Game.PangMen.DataCenter.PangMenRng"
local PangMenMarketRoll = require "Game.PangMen.DataCenter.PangMenMarketRoll"

local PangMenMarket = BaseClass("PangMenMarket")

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

local function jsOr(a, b)
    if jsTruthy(a) then return a end
    return b
end

local function round(n)
    return math.floor(n + 0.5)
end

local function formatNum(n)
    if n == nil then return 'nil' end
    if type(n) ~= 'number' or n ~= n then return tostring(n) end
    if n >= 1e8 then return string.format('%.2f', n / 1e8) .. '亿' end
    if n >= 1e4 then return string.format('%.1f', n / 1e4) .. '万' end
    return string.format('%.0f', math.floor(n))
end

local function numText(n)
    if n == nil then return 'nil' end
    if type(n) == 'number' and n == math.floor(n) then return string.format('%.0f', n) end
    return tostring(n)
end

function PangMenMarket:__init(cfg, profile)
    self.cfg = cfg
    self.profile = profile
end

function PangMenMarket:__delete()
    self.cfg = nil
    self.profile = nil
end

function PangMenMarket:tabs()
    return self.cfg:marketTabs()
end

function PangMenMarket:itemsOfTab(tab)
    if tab == '灵材' then
        local out = {}
        for _, m in ipairs(self.cfg.tables.material or {}) do
            out[#out + 1] = {
                kind = 'material', id = m.id, row = m, def = nil,
                name = m.name, desc = m.desc, tab = tab,
            }
        end
        return out
    end
    if tab == '珍宝' then
        local out = {}
        for _, t in ipairs(self.cfg.tables.treasure or {}) do
            out[#out + 1] = {
                kind = 'treasure', id = t.id, row = t, def = nil,
                name = t.name, desc = t.desc, tab = tab,
            }
        end
        return out
    end
    local out = {}
    for _, s in ipairs(self.cfg.tables.shop or {}) do
        if (s.tab or '建筑') == tab then
            local def = self.cfg:building(s.itemId)
            if def then
                out[#out + 1] = {
                    kind = 'shop', id = s.itemId, row = s, def = def,
                    name = def.name or ('#' .. tostring(s.itemId)),
                    desc = def.desc or '', tab = tab,
                }
            end
        end
    end
    return out
end

function PangMenMarket:shelfItems(tab)
    local all = self:itemsOfTab(tab)
    if #all == 0 then return {} end
    local count = math.max(1, round(jsOr(toNumber(self.cfg:num('MarketRefreshItemCount', 6)), 6)))
    local roll = jsOr(toNumber(self.profile.data.market and self.profile.data.market.roll), 0)
    local rng = PangMenRng.New(PangMenMarketRoll.seedOf('shelf', tab, roll))
    local pool = {}
    for i, it in ipairs(all) do
        pool[i] = { value = it, weight = it.row and it.row.weight }
    end
    return PangMenMarketRoll.rollWeighted(pool, count, rng)
end

function PangMenMarket:shelf(tab)
    return self.profile:shelfEnsure(tab, self:shelfItems(tab))
end

function PangMenMarket:priceText(it)
    local row = (it and it.row) or {}
    if row.currencyType == 'ad' then return '看广告' end
    local p = toNumber(row.lingShiPrice) or 0
    if p > 0 then return formatNum(p) .. ' 灵石' end
    return '免费'
end

function PangMenMarket:limitTag(it)
    local row = (it and it.row) or {}
    local st = self.profile:limitState(it.kind, it.id, row)
    if st and st.reach then
        return { cls = 'sold', text = st.reason }
    end
    if jsTruthy(row.limitTotal) and (toNumber(row.limitTotal) or 0) > 0 then
        local used = toNumber(self.profile.data.market.totals[it.kind .. ':' .. tostring(it.id)]) or 0
        return { cls = 'limit', text = numText(used) .. '/' .. numText(row.limitTotal) }
    end
    return nil
end

function PangMenMarket:ownedOf(kind, id)
    if kind == 'treasure' then return self.profile:treasureOwned(id) end
    if kind == 'material' then return self.profile:materialOwned(id) end
    return self.profile:shopOwned(id)
end

function PangMenMarket:qualityOf(entry)
    if not entry or entry.kind == 'currency' then return 0 end
    local id = toNumber(entry.id or entry.itemId)
    local def = (id and id ~= 0 and self.cfg:item(id)) or entry.row or entry.def
    local q = jsOr(toNumber(def and def.quality), 1)
    q = toNumber(q) or 1
    return math.max(1, math.min(9, round(q)))
end

function PangMenMarket:freeRefreshLeft()
    local cap = math.max(0, round(jsOr(toNumber(self.cfg:num('MarketFreeRefreshPerDay', 2)), 2)))
    local used = toNumber(self.profile.data.market.freeUsed) or 0
    return math.max(0, cap - used)
end

function PangMenMarket:nameOf(kind, id)
    local row = self.profile:marketRow(kind, id)
    if row and row.name then return row.name end
    local b = self.cfg:building(id)
    return (b and b.name) or ('#' .. tostring(id))
end

return PangMenMarket
