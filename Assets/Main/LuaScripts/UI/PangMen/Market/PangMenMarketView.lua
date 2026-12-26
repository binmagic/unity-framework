--[[
-- [INPUT]: 依赖 PangMenGame、PangMenMarketModel、PangMenStorageBag、UIBaseView/UIButton/UITextMeshProUGUI/UISlider/UIBaseComponent
-- [OUTPUT]: 绑定 PangMenMarket 预制体，渲染坊市四页签/六格货架/三格暂存/78 格储物袋/临时袋，处理购买、入袋、移动、交换、合成、售卖、丢弃、升级、整理
-- [POS]: P4 坊市与储物袋共用窗口视图层，对应 H5 ui/market.js 的 market/bag 双模式；拖拽暂未接入，改用点击移动与交换
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"
local PangMenMarketModel = require "UI.PangMen.Market.PangMenMarketModel"

local PangMenMarketView = BaseClass("PangMenMarketView", UIBaseView)
local base = UIBaseView

local TAB_COUNT = 4
local SHELF_COUNT = 6
local STAGING_COUNT = 3
local TEMP_COUNT = 3
local CELL_COUNT = 78
local CELL = 60
local TOAST_SECONDS = 3

local C = CS.UnityEngine.Color
local ACTIVE_COLOR = C(0.95, 0.78, 0.38, 1)
local TEXT_COLOR = C(0.92, 0.94, 0.96, 1)
local MUTED_COLOR = C(0.62, 0.68, 0.74, 1)
local EMPTY_COLOR = C(0.42, 0.50, 0.58, 1)
local MOVE_COLOR = C(0.45, 0.80, 1.0, 1)
local QUALITY_COLORS = {
    C(0.56, 0.70, 0.63, 1),
    C(0.50, 0.70, 0.90, 1),
    C(0.78, 0.61, 0.94, 1),
    C(0.91, 0.71, 0.37, 1),
    C(0.94, 0.48, 0.42, 1),
    C(1.00, 0.62, 0.26, 1),
    C(1.00, 0.42, 0.42, 1),
    C(1.00, 0.82, 0.40, 1),
    C(1.00, 0.54, 0.85, 1),
}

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

local function qualityColor(quality, kind)
    if kind == 'currency' then return ACTIVE_COLOR end
    local q = math.floor(toNumber(quality) or 0)
    return QUALITY_COLORS[q] or TEXT_COLOR
end

local function setY(comp, y)
    local pos = comp.rectTransform.anchoredPosition
    comp.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(pos.x, -y)
end

function PangMenMarketView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function PangMenMarketView:ComponentDefine()
    self.titleText = self:AddComponent(UITextMeshProUGUI, "TitleText")
    self.lingText = self:AddComponent(UITextMeshProUGUI, "LingText")
    self.bagInfoText = self:AddComponent(UITextMeshProUGUI, "BagInfoText")
    self.closeBtn = self:AddComponent(UIButton, "CloseBtn")

    self.tabsPanel = self:AddComponent(UIBaseComponent, "TabsPanel")
    self.tabBtns = {}
    self.tabLabels = {}
    for i = 1, TAB_COUNT do
        local idx = i
        self.tabBtns[i] = self:AddComponent(UIButton, "TabsPanel/Tab" .. i .. "Btn")
        self.tabLabels[i] = self:AddComponent(UITextMeshProUGUI, "TabsPanel/Tab" .. i .. "Btn/Text")
        self.tabBtns[i]:SetOnClick(BindCallback(self, function() self:OnTabClick(idx) end))
    end

    self.shelfPanel = self:AddComponent(UIBaseComponent, "ShelfPanel")
    self.shelfTitle = self:AddComponent(UITextMeshProUGUI, "ShelfPanel/ShelfTitle")
    self.shelfBtns = {}
    self.shelfNames = {}
    self.shelfPrices = {}
    self.shelfStocks = {}
    for i = 1, SHELF_COUNT do
        local idx = i
        self.shelfBtns[i] = self:AddComponent(UIButton, "ShelfPanel/Shelf" .. i .. "Btn")
        self.shelfNames[i] = self:AddComponent(UITextMeshProUGUI, "ShelfPanel/Shelf" .. i .. "Btn/Name")
        self.shelfPrices[i] = self:AddComponent(UITextMeshProUGUI, "ShelfPanel/Shelf" .. i .. "Btn/Price")
        self.shelfStocks[i] = self:AddComponent(UITextMeshProUGUI, "ShelfPanel/Shelf" .. i .. "Btn/Stock")
        self.shelfBtns[i]:SetOnClick(BindCallback(self, function() self:OnShelfClick(idx) end))
    end

    self.stagingPanel = self:AddComponent(UIBaseComponent, "StagingPanel")
    self.stagingTitle = self:AddComponent(UITextMeshProUGUI, "StagingPanel/StagingTitle")
    self.stagingBtns = {}
    self.stagingLabels = {}
    for i = 1, STAGING_COUNT do
        local idx = i
        self.stagingBtns[i] = self:AddComponent(UIButton, "StagingPanel/Staging" .. i .. "Btn")
        self.stagingLabels[i] = self:AddComponent(UITextMeshProUGUI, "StagingPanel/Staging" .. i .. "Btn/Text")
        self.stagingBtns[i]:SetOnClick(BindCallback(self, function() self:OnStagingClick(idx) end))
    end

    self.bagTitle = self:AddComponent(UITextMeshProUGUI, "BagTitle")
    self.bagViewport = self:AddComponent(UIBaseComponent, "BagViewport")
    self.bagContent = self:AddComponent(UIBaseComponent, "BagViewport/Viewport/Content")
    self.bagCellBtns = {}
    self.bagCellLabels = {}
    for i = 1, CELL_COUNT do
        local idx = i
        self.bagCellBtns[i] = self:AddComponent(UIButton, "BagViewport/Viewport/Content/Cell" .. i)
        self.bagCellLabels[i] = self:AddComponent(UITextMeshProUGUI, "BagViewport/Viewport/Content/Cell" .. i .. "/Label")
        self.bagCellBtns[i]:SetOnClick(BindCallback(self, function() self:OnCellClick(idx) end))
    end

    self.tempPanel = self:AddComponent(UIBaseComponent, "TempPanel")
    self.tempTitle = self:AddComponent(UITextMeshProUGUI, "TempPanel/TempTitle")
    self.tempBtns = {}
    self.tempLabels = {}
    for i = 1, TEMP_COUNT do
        local idx = i
        self.tempBtns[i] = self:AddComponent(UIButton, "TempPanel/Temp" .. i .. "Btn")
        self.tempLabels[i] = self:AddComponent(UITextMeshProUGUI, "TempPanel/Temp" .. i .. "Btn/Text")
        self.tempBtns[i]:SetOnClick(BindCallback(self, function() self:OnTempClick(idx) end))
    end

    self.warnText = self:AddComponent(UITextMeshProUGUI, "WarnText")
    self.footPanel = self:AddComponent(UIBaseComponent, "FootPanel")
    self.refreshBtn = self:AddComponent(UIButton, "FootPanel/RefreshBtn")
    self.refreshLabel = self:AddComponent(UITextMeshProUGUI, "FootPanel/RefreshBtn/Text")
    self.upgradeBtn = self:AddComponent(UIButton, "FootPanel/UpgradeBtn")
    self.upgradeLabel = self:AddComponent(UITextMeshProUGUI, "FootPanel/UpgradeBtn/Text")
    self.arrangeBtn = self:AddComponent(UIButton, "FootPanel/ArrangeBtn")
    self.arrangeLabel = self:AddComponent(UITextMeshProUGUI, "FootPanel/ArrangeBtn/Text")
    self.footTip = self:AddComponent(UITextMeshProUGUI, "FootPanel/FootTip")

    self.modalMask = self:AddComponent(UIBaseComponent, "ModalMask")
    self.modalMaskBtn = self:AddComponent(UIButton, "ModalMask/ModalMaskBtn")
    self.modalTitle = self:AddComponent(UITextMeshProUGUI, "ModalMask/ModalBox/ModalTitle")
    self.modalBody = self:AddComponent(UITextMeshProUGUI, "ModalMask/ModalBox/ModalBody")
    self.modalSlider = self:AddComponent(UISlider, "ModalMask/ModalBox/ModalSlider")
    self.modalSliderLabel = self:AddComponent(UITextMeshProUGUI, "ModalMask/ModalBox/ModalSliderLabel")
    self.modalBtn1 = self:AddComponent(UIButton, "ModalMask/ModalBox/ModalBtn1")
    self.modalBtn2 = self:AddComponent(UIButton, "ModalMask/ModalBox/ModalBtn2")
    self.modalBtn3 = self:AddComponent(UIButton, "ModalMask/ModalBox/ModalBtn3")
    self.modalBtnLabels = {
        self:AddComponent(UITextMeshProUGUI, "ModalMask/ModalBox/ModalBtn1/Text"),
        self:AddComponent(UITextMeshProUGUI, "ModalMask/ModalBox/ModalBtn2/Text"),
        self:AddComponent(UITextMeshProUGUI, "ModalMask/ModalBox/ModalBtn3/Text"),
    }
    self.modalCloseBtn = self:AddComponent(UIButton, "ModalMask/ModalBox/ModalCloseBtn")
    self.toastText = self:AddComponent(UITextMeshProUGUI, "ToastText")

    self.closeBtn:SetOnClick(BindCallback(self, self.OnBackClick))
    self.refreshBtn:SetOnClick(BindCallback(self, self.OnRefreshClick))
    self.upgradeBtn:SetOnClick(BindCallback(self, self.OnUpgradeClick))
    self.arrangeBtn:SetOnClick(BindCallback(self, self.OnArrangeClick))
    self.modalMaskBtn:SetOnClick(BindCallback(self, self.OnModalMaskClick))
    self.modalCloseBtn:SetOnClick(BindCallback(self, self.OnModalMaskClick))
    self.modalBtn1:SetOnClick(BindCallback(self, function() self:OnModalButtonClick(1) end))
    self.modalBtn2:SetOnClick(BindCallback(self, function() self:OnModalButtonClick(2) end))
    self.modalBtn3:SetOnClick(BindCallback(self, function() self:OnModalButtonClick(3) end))
    self.modalSlider:SetOnValueChanged(BindCallback(self, self.OnModalSliderChanged))
end

function PangMenMarketView:DataDefine()
    self.game = nil
    self.cfg = nil
    self.profile = nil
    self.market = nil
    self.bag = nil
    self.mode = 'market'
    self.tab = ''
    self.tabs = {}
    self.shelfItems = {}
    self.stagingRows = {}
    self.tempRows = {}
    self.bagCells = {}
    self.cellEntries = {}
    self.selectedKey = nil
    self.moveKey = nil
    self.modal = nil
    self.syncingSlider = false
    self.toastTimer = 0
end

function PangMenMarketView:OnEnable()
    base.OnEnable(self)
    local game = PangMenGame:GetInstance()
    self.game = game
    self.cfg = game.cfg
    self.profile = game.profile
    self.market = game.market
    self.bag = game.bag
    local param = self:GetUserData()
    self.mode = param == 'bag' and 'bag' or 'market'
    self.tab = (type(param) == 'string' and param ~= 'bag') and param or ''
    self.tabs = PangMenMarketModel.tabs(self.cfg)
    local valid = false
    for _, tab in ipairs(self.tabs) do
        if tab == self.tab then valid = true; break end
    end
    if not valid then self.tab = self.tabs[1] or '灵材' end
    self.selectedKey = nil
    self.moveKey = nil
    self.modal = nil
    self.toastTimer = 0
    self.toastText:SetText('')
    self.modalMask:SetActive(false)
    self.profile:marketTick()
    self.bag:rebuild()
    if self.mode == 'market' and self.game.guide then
        self.game.guide:say('shop_first_open')
    end
    self:RefreshView()
end

function PangMenMarketView:OnDisable()
    self.toastTimer = 0
    self.modal = nil
    self.syncingSlider = false
    if self.modalMask then self.modalMask:SetActive(false) end
    if self.toastText then self.toastText:SetText('') end
    self.game = nil
    self.cfg = nil
    self.profile = nil
    self.market = nil
    self.bag = nil
    self.tabs = {}
    self.shelfItems = {}
    self.stagingRows = {}
    self.tempRows = {}
    self.bagCells = {}
    self.cellEntries = {}
    base.OnDisable(self)
end

function PangMenMarketView:Update(dt)
    if self.toastTimer > 0 then
        self.toastTimer = self.toastTimer - dt
        if self.toastTimer <= 0 then
            self.toastTimer = 0
            self.toastText:SetText('')
        end
    end
end

function PangMenMarketView:ShowToast(text)
    if text == nil or text == '' then return end
    self.toastText:SetText(text)
    self.toastTimer = TOAST_SECONDS
end

function PangMenMarketView:RefreshView()
    if not self.profile then return end
    self.bag:rebuild()
    self:RefreshLayoutMode()
    self:RefreshHeader()
    self:RefreshTabs()
    self:RefreshShelf()
    self:RefreshStaging()
    self:RefreshTemp()
    self:RefreshBag()
    self:RefreshFooter()
end

function PangMenMarketView:RefreshLayoutMode()
    local marketMode = self.mode == 'market'
    self.tabsPanel:SetActive(marketMode)
    self.shelfPanel:SetActive(marketMode)
    self.stagingPanel:SetActive(marketMode)
    self.bagTitle:SetActive(marketMode)
    -- 布局坐标以预制体为准：首次进入时缓存坊市模式下的 authored 值，独立储物袋模式只把网格上移撑高
    if not self.authoredBagPos then
        self.authoredBagPos = self.bagViewport.rectTransform.anchoredPosition
        self.authoredBagSize = self.bagViewport.rectTransform.sizeDelta
    end
    if marketMode then
        self.bagViewport.rectTransform.anchoredPosition = self.authoredBagPos
        self.bagViewport.rectTransform.sizeDelta =
            CS.UnityEngine.Vector2(self.authoredBagSize.x, self:BagViewportHeight())
    else
        -- 坊市分区隐藏后空出的顶部区域交给网格
        self.bagViewport.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(self.authoredBagPos.x, -180)
        self.bagViewport.rectTransform.sizeDelta =
            CS.UnityEngine.Vector2(self.authoredBagSize.x, self:BagViewportHeight())
    end
end

-- 储物袋网格高度按当前容量行数收缩（60px 一格），避免底部留出大片空框
function PangMenMarketView:BagViewportHeight()
    local info = PangMenMarketModel.bagInfo(self.profile, self.bag)
    local rows = math.max(4, tonumber(info and info.rows) or 4)
    return rows * CELL + 12
end

function PangMenMarketView:RefreshHeader()
    local info = PangMenMarketModel.bagInfo(self.profile, self.bag)
    self.titleText:SetText(self.mode == 'market' and '坊市' or '储物袋')
    self.lingText:SetText('灵石 ' .. formatNum(self.profile:lingShi()))
    -- 坊市模式头部只有灵石与关闭（H5 .mk-head 无说明行），容量/估值摘要留到独立储物袋模式
    self.bagInfoText:SetText(self.mode == 'market' and '' or info.headerText)
end

function PangMenMarketView:RefreshTabs()
    for i = 1, TAB_COUNT do
        local tab = self.tabs[i]
        self.tabBtns[i]:SetActive(tab ~= nil)
        if tab then
            self.tabLabels[i]:SetText(tab)
            self.tabLabels[i]:SetColor(tab == self.tab and ACTIVE_COLOR or TEXT_COLOR)
        end
    end
end

function PangMenMarketView:RefreshShelf()
    local items = PangMenMarketModel.shelf(self.market, self.tab)
    self.shelfItems = items
    self.shelfTitle:SetText(string.format('货架 · 本轮 %s 件', formatNum(#items)))
    for i = 1, SHELF_COUNT do
        local item = items[i]
        self.shelfBtns[i]:SetActive(item ~= nil)
        if item then
            local card = PangMenMarketModel.shelfCard(self.market, item)
            self.shelfNames[i]:SetText(card.name)
            self.shelfNames[i]:SetColor(qualityColor(card.quality, item.kind))
            self.shelfPrices[i]:SetText(card.priceText)
            self.shelfStocks[i]:SetText(card.stockText)
        end
    end
end

function PangMenMarketView:RefreshStaging()
    local rows = PangMenMarketModel.stagingRows(self.profile, self.bag, self.market)
    self.stagingRows = rows
    local filled = 0
    for i = 1, STAGING_COUNT do
        local row = rows[i]
        self.stagingBtns[i]:SetActive(row ~= nil)
        if row then
            if not row.empty then filled = filled + 1 end
            self.stagingLabels[i]:SetText(row.text)
            self.stagingLabels[i]:SetColor(row.empty and MUTED_COLOR or qualityColor(row.quality, row.kind))
        end
    end
    self.stagingTitle:SetText(string.format('暂存 %d/%d · 点击入袋', filled, self.profile:stagingSlots()))
end

function PangMenMarketView:RefreshTemp()
    local rows = PangMenMarketModel.tempRows(self.profile, self.bag, self.market)
    self.tempRows = rows
    local filled = 0
    for i = 1, TEMP_COUNT do
        local row = rows[i]
        self.tempBtns[i]:SetActive(row ~= nil)
        if row then
            if not row.empty then filled = filled + 1 end
            self.tempLabels[i]:SetText(row.text)
            self.tempLabels[i]:SetColor(row.empty and MUTED_COLOR or qualityColor(row.quality, row.kind))
        end
    end
    self.tempTitle:SetText(string.format('临时袋子 %d/%d', filled, self.profile:tempBagSlots()))
end

function PangMenMarketView:RefreshBag()
    local info = PangMenMarketModel.bagInfo(self.profile, self.bag)
    self.bagTitle:SetText(info.titleText)
    self.bagContent.rectTransform.sizeDelta = CS.UnityEngine.Vector2(info.cols * CELL, info.rows * CELL)
    local cells = PangMenMarketModel.bagCells(self.bag, self.market)
    self.bagCells = cells
    self.cellEntries = {}
    local visible = info.rows * info.cols
    for i = 1, CELL_COUNT do
        local cell = cells[i]
        self.bagCellBtns[i]:SetActive(i <= visible)
        self.cellEntries[i] = cell and cell.entry or nil
        if i <= visible then
            self.bagCellLabels[i]:SetText(cell and cell.text or '')
            local color = EMPTY_COLOR
            if cell then
                color = qualityColor(cell.quality, cell.kind)
                if cell.key == self.selectedKey or cell.key == self.moveKey then
                    color = ACTIVE_COLOR
                end
                if cell.key == self.moveKey then color = MOVE_COLOR end
            end
            self.bagCellLabels[i]:SetColor(color)
        end
    end
    if info.overflow > 0 then
        self.warnText:SetText('有物品放不下（袋子变小或形状变化）：点「一键整理」')
        self.warnText:SetActive(true)
    else
        self.warnText:SetText('')
        self.warnText:SetActive(false)
    end
end

function PangMenMarketView:RefreshFooter()
    local marketMode = self.mode == 'market'
    self.refreshBtn:SetActive(marketMode)
    self.upgradeBtn:SetActive(not marketMode)
    self.refreshLabel:SetText(PangMenMarketModel.refreshLabel(self.market))
    self.upgradeLabel:SetText('升级')
    self.arrangeLabel:SetText('一键整理')
    self.footTip:SetText(marketMode
        and '点货架购买；点暂存物品入袋；点袋内物品查看详情/售卖/移动'
        or '点物品查看详情与售卖；点空格移动，移动模式可合成或交换')
end

function PangMenMarketView:OnTabClick(idx)
    local tab = self.tabs[idx]
    if not tab or tab == self.tab then return end
    self.tab = tab
    self.selectedKey = nil
    self.moveKey = nil
    self:CloseModal()
    self:RefreshView()
end

function PangMenMarketView:OnShelfClick(idx)
    local entry = self.shelfItems[idx]
    if not entry then return end
    self:OpenShelfDetail(entry)
end

function PangMenMarketView:OnStagingClick(idx)
    local row = self.stagingRows[idx]
    if not row or row.empty then return end
    local res = self.bag:placeFromStaging(row.raw)
    if not res.ok then
        self:ShowToast(res.reason or '暂存架放不下')
        return
    end
    if (res.count or 0) > 1 then
        self:ShowToast(string.format('已把「%s」×%s %s进储物袋', row.name, formatNum(res.count), res.stacked and '叠加' or '放'))
    else
        self:ShowToast('已放进储物袋')
    end
    self:RefreshView()
end

function PangMenMarketView:OnTempClick(idx)
    local row = self.tempRows[idx]
    if not row or row.empty then
        self:ShowToast(string.format('临时背包：结算时放不下的物品会先到这里，最多 %d 格', self.profile:tempBagSlots()))
        return
    end
    local moved = 0
    local reason = ''
    while moved < row.count do
        local res = self.bag:placeFromTemp({ kind = row.kind, id = row.id, count = row.count - moved })
        if not res.ok then
            reason = res.reason or '储物袋放不下'
            break
        end
        moved = moved + 1
    end
    if moved > 0 then
        self:ShowToast(string.format('已取出「%s」%s放进储物袋', row.name, moved > 1 and ('×' .. moved .. ' ') or ''))
    else
        self:ShowToast(string.format('%s ×%s：%s', row.name, formatNum(row.count), reason))
    end
    self:RefreshView()
end

function PangMenMarketView:MoveSelectedTo(index)
    local sel = self.selectedKey and self.bag:entryOf(self.selectedKey)
    if not sel then return false end
    local x = (index - 1) % self.bag.cols
    local y = math.floor((index - 1) / self.bag.cols)
    local res = self.bag:moveTo(sel.key, x, y, sel.pos and sel.pos.rot or 0)
    if not res.ok then
        local spot = self.bag:findNear(sel, x, y)
        if not spot then
            self:ShowToast(res.reason or '这里放不下')
            return false
        end
        res = self.bag:moveTo(sel.key, spot.x, spot.y, 0)
        if not res.ok then
            self:ShowToast(res.reason or '这里放不下')
            return false
        end
    end
    return true
end

function PangMenMarketView:OnCellClick(idx)
    local target = self.cellEntries[idx]
    if self.moveKey then
        local sel = self.bag:entryOf(self.moveKey)
        if not sel then
            self.moveKey = nil
            self:RefreshView()
            return
        end
        if target and target.key == sel.key then
            self.moveKey = nil
            self.selectedKey = nil
            self:ShowToast('已取消移动')
            self:RefreshView()
            return
        end
        if target then
            if target.kind == sel.kind and target.id == sel.id then
                self.moveKey = nil
                self:OpenMerge(sel, target)
                return
            end
            local res = self.bag:dropOn(sel.key, target.key)
            if not res.ok then
                self:ShowToast(res.reason or '交换失败')
                return
            end
            self.moveKey = nil
            self.selectedKey = nil
            self:ShowToast('已交换位置')
            self:RefreshView()
            return
        end
        local moved = self:MoveSelectedTo(idx)
        if moved then
            self.moveKey = nil
            self:RefreshView()
        end
        return
    end
    if not target then
        if self.selectedKey then
            if self:MoveSelectedTo(idx) then self:RefreshView() end
        end
        return
    end
    self.selectedKey = target.key
    self:OpenBagDetail(target)
end

function PangMenMarketView:OnRefreshClick()
    local res = self.profile:marketRefresh(true)
    if not res.ok then
        self:ShowToast(res.reason or '刷新失败')
        return
    end
    self.selectedKey = nil
    self.moveKey = nil
    self:ShowToast('货架已重新上货')
    self:RefreshView()
end

function PangMenMarketView:OnArrangeClick()
    local res = self.bag:autoArrange()
    if res.failed and res.failed > 0 then
        self:ShowToast(string.format('整理完成，%d 件放不下', res.failed))
    else
        self:ShowToast('整理完成')
    end
    self:RefreshView()
end

function PangMenMarketView:OnUpgradeClick()
    local up = self.profile:bagUpgradeInfo()
    if not up then
        self:ShowToast('储物袋已满级')
        return
    end
    self:OpenUpgrade(up)
end

function PangMenMarketView:OnBackClick()
    self.ctrl:Close()
end

function PangMenMarketView:ShowModal(title, body, buttons, slider)
    if not self.modal then return end
    self.modal.buttons = buttons or {}
    self.modalTitle:SetText(title or '')
    self.modalBody:SetText(body or '')
    for i = 1, 3 do
        local btn = self.modal.buttons[i]
        local comp = i == 1 and self.modalBtn1 or (i == 2 and self.modalBtn2 or self.modalBtn3)
        if btn then
            comp:SetActive(true)
            self.modalBtnLabels[i]:SetText(btn.text or '')
            comp:SetInteractable(btn.disabled ~= true)
        else
            comp:SetActive(false)
        end
    end
    self.syncingSlider = true
    if slider then
        local raw = self.modalSlider.unity_uislider
        raw.minValue = slider.min or 0
        raw.maxValue = slider.max or 0
        raw.wholeNumbers = true
        self.modalSlider:SetValue(slider.value or 0)
        self.modalSlider:SetInteractable(true)
        self.modalSlider:SetActive(true)
        self.modalSliderLabel:SetActive(true)
        self.modalSliderLabel:SetText(slider.label or '')
    else
        self.modalSlider:SetActive(false)
        self.modalSliderLabel:SetActive(false)
    end
    self.syncingSlider = false
    self.modalMask:SetActive(true)
end

function PangMenMarketView:CloseModal()
    if self.modalMask then self.modalMask:SetActive(false) end
    self.modal = nil
    self.syncingSlider = false
end

function PangMenMarketView:OnModalMaskClick()
    self:CloseModal()
end

function PangMenMarketView:OnModalButtonClick(idx)
    local btn = self.modal and self.modal.buttons[idx]
    if not btn or btn.disabled then return end
    if btn.onClick then btn.onClick() end
end

function PangMenMarketView:OnModalSliderChanged(value)
    if not self.modal or self.syncingSlider then return end
    value = math.floor((toNumber(value) or 0) + 0.5)
    if self.modal.kind == 'buy' then
        self.modal.qty = value
        self:UpdateBuyText()
    elseif self.modal.kind == 'sell' then
        self.modal.qty = value
        self:UpdateSellText()
    end
end

function PangMenMarketView:OpenShelfDetail(entry)
    self.selectedKey = nil
    self.moveKey = nil
    local body = PangMenMarketModel.shelfDetail(self.market, self.profile, entry)
    local row = entry.row or {}
    local buttons = {}
    if row.currencyType ~= 'ad' then
        local chk = self.profile:canBuyItem(entry.kind, entry.id, 'lingShi')
        if not chk.ok then body = body .. '\n\n购买：' .. (chk.reason or '不可购买') end
        local btn = {
            text = '购买',
            disabled = not chk.ok,
            onClick = function() self:OpenBuy(entry, 'lingShi') end,
        }
        buttons[#buttons + 1] = btn
    end
    if row.adAllowed then
        local chk = self.profile:canBuyItem(entry.kind, entry.id, 'ad')
        if not chk.ok then body = body .. '\n\n看广告：' .. (chk.reason or '不可购买') end
        buttons[#buttons + 1] = {
            text = '看广告',
            disabled = not chk.ok,
            onClick = function() self:OpenBuy(entry, 'ad') end,
        }
    end
    self.modal = { kind = 'shelf' }
    self:ShowModal('商品详情', body, buttons)
end

function PangMenMarketView:OpenBuy(entry, mode)
    local info = PangMenMarketModel.buyInfo(self.profile, self.market, entry, mode)
    self.modal = {
        kind = 'buy',
        entry = entry,
        mode = mode,
        info = info,
        qty = 1,
    }
    local buttons = {
        {
            text = info.ok and '确认购买 ×1' or (info.reason or '暂不可买'),
            disabled = not info.ok,
            onClick = function() self:ConfirmBuy() end,
        },
        { text = '取消', onClick = function() self:CloseModal() end },
    }
    local slider = nil
    if info.ok and info.max > 1 and mode ~= 'ad' then
        slider = { min = 1, max = info.max, value = 1, label = '×1' }
    end
    self:ShowModal('购买', info.body, buttons, slider)
    if info.ok then self:UpdateBuyText() end
end

function PangMenMarketView:UpdateBuyText()
    local m = self.modal
    if not m or not m.info then return end
    local qty = math.max(1, math.floor(m.qty or 1))
    local pay
    if m.mode == 'ad' then
        pay = '免费'
    else
        pay = formatNum((m.info.unit or 0) * qty) .. ' ' .. self.cfg:resourceName('lingShi')
    end
    self.modalBody:SetText(m.info.body .. '\n应付：' .. pay)
    self.modalBtnLabels[1]:SetText('确认购买 ×' .. qty)
    self.modalSliderLabel:SetText('×' .. qty)
end

function PangMenMarketView:ConfirmBuy()
    local m = self.modal
    if not m or m.kind ~= 'buy' or not m.info.ok then
        if m and m.info then self:ShowToast(m.info.reason or '暂不可买') end
        return
    end
    local entry = m.entry
    local qty = math.max(1, math.floor(m.qty or 1))
    local res
    if entry.shelfKey then
        res = self.profile:buyShelfItem(entry.shelfKey, entry.shelfSlot, m.mode, qty)
    else
        res = self.profile:buyItem(entry.kind, entry.id, m.mode, qty)
    end
    if not res or not res.ok then
        self:ShowToast((res and res.reason) or '购买失败')
        return
    end
    self:ShowToast(qty > 1
        and string.format('已买入「%s」×%d，先放在暂存架', entry.name, qty)
        or string.format('已买入「%s」，先放在暂存架', entry.name))
    if self.game.guide then self.game.guide:say('shop_buy_first') end
    self.selectedKey = nil
    self.moveKey = nil
    self:CloseModal()
    self.bag:rebuild()
    self:RefreshView()
end

function PangMenMarketView:OpenBagDetail(entry)
    local info = PangMenMarketModel.sellInfo(entry, self.cfg)
    local buttons = {}
    if info and info.ok then
        buttons[#buttons + 1] = {
            text = entry.sellPrice > 0 and '售卖' or '丢弃',
            onClick = function() self:OpenSell(entry) end,
        }
    else
        buttons[#buttons + 1] = { text = '无法出售', disabled = true }
    end
    local merge = PangMenMarketModel.mergeInfo(self.bag, entry)
    if merge.ok then
        buttons[#buttons + 1] = {
            text = '合成',
            onClick = function() self:OpenMerge(entry, nil) end,
        }
    end
    buttons[#buttons + 1] = {
        text = '移动',
        onClick = function() self:BeginMove(entry) end,
    }
    self.modal = { kind = 'detail' }
    self:ShowModal('物品详情', PangMenMarketModel.bagDetail(self.bag, entry, self.cfg), buttons)
end

function PangMenMarketView:BeginMove(entry)
    self.moveKey = entry.key
    self.selectedKey = entry.key
    self:CloseModal()
    self:RefreshView()
    self:ShowToast('点击空格移动；点同款合成；点其他物品交换；点自身取消')
end

function PangMenMarketView:OpenSell(entry)
    local info = PangMenMarketModel.sellInfo(entry, self.cfg)
    if not info or not info.ok then
        self:ShowToast('无法出售')
        return
    end
    self.modal = { kind = 'sell', entry = entry, info = info, qty = info.max }
    local buttons = {
        {
            text = info.confirmLabel,
            disabled = info.max <= 0,
            onClick = function() self:ConfirmSell() end,
        },
        { text = '取消', onClick = function() self:CloseModal() end },
    }
    self:ShowModal(info.title, info.hint, buttons, { min = 0, max = info.max, value = info.max, label = info.max .. ' / ' .. info.max })
    self:UpdateSellText()
end

function PangMenMarketView:UpdateSellText()
    local m = self.modal
    if not m or not m.info then return end
    local qty = math.max(0, math.floor(m.qty or 0))
    self.modalBody:SetText(m.info.hint .. '\n\n' .. PangMenMarketModel.sellTotal(m.entry, self.cfg, qty))
    self.modalSliderLabel:SetText(qty .. ' / ' .. m.info.max)
    self.modalBtn1:SetInteractable(qty > 0)
end

function PangMenMarketView:ConfirmSell()
    local m = self.modal
    if not m or m.kind ~= 'sell' then return end
    local qty = math.max(0, math.floor(m.qty or 0))
    if qty <= 0 then
        self:ShowToast('请先选择数量')
        return
    end
    local res = self.bag:sell(m.entry.key, qty)
    if not res.ok then
        self:ShowToast(res.reason or '出售失败')
        return
    end
    if res.discarded then
        self:ShowToast(string.format('已丢弃 %d 件', qty))
    else
        self:ShowToast(string.format('已卖出 %d 件，得 %s %s', qty, formatNum(res.gained), self.cfg:resourceName('lingShi')))
    end
    self.selectedKey = nil
    self.moveKey = nil
    self:CloseModal()
    self:RefreshView()
end

function PangMenMarketView:OpenMerge(entry, target)
    local preview = PangMenMarketModel.mergeInfo(self.bag, entry)
    if not preview.ok then
        self:ShowToast(preview.reason or '无法合成')
        return
    end
    self.modal = { kind = 'merge', entry = entry, target = target, preview = preview }
    local buttons = {
        {
            text = target and '确认升级' or '确认合成',
            onClick = function() self:ConfirmMerge() end,
        },
        { text = '取消', onClick = function() self:CloseModal() end },
    }
    self:ShowModal('合成', PangMenMarketModel.mergeDetail(preview, entry, target), buttons)
end

function PangMenMarketView:ConfirmMerge()
    local m = self.modal
    if not m or m.kind ~= 'merge' then return end
    local targetKey = m.target and m.target.key or nil
    local res = self.bag:doMerge(m.entry.key, targetKey)
    if not res.ok then
        self:ShowToast(res.reason or '合成失败')
        return
    end
    if m.target then
        self:ShowToast(string.format('「%s」已升级为「%s」', m.target.name or '', m.preview.targetName or ''))
    else
        self:ShowToast(string.format('合成了「%s」', m.preview.targetName or ''))
    end
    self.selectedKey = nil
    self.moveKey = nil
    self:CloseModal()
    self:RefreshView()
end

function PangMenMarketView:OpenUpgrade(up)
    self.modal = { kind = 'upgrade', up = up }
    local buttons = {
        {
            text = '确认升级',
            disabled = not up.ok,
            onClick = function() self:ConfirmUpgrade() end,
        },
        { text = '取消', onClick = function() self:CloseModal() end },
    }
    self:ShowModal('升级储物袋', PangMenMarketModel.upgradeDetail(self.profile, up), buttons)
end

function PangMenMarketView:ConfirmUpgrade()
    local m = self.modal
    if not m or m.kind ~= 'upgrade' then return end
    local res = self.bag:upgrade()
    if not res.ok then
        self:ShowToast(res.reason or '升级失败')
        return
    end
    self:ShowToast(string.format('储物袋升到 %d 级（%d 格）', res.level, res.after))
    self:CloseModal()
    self:RefreshView()
end

return PangMenMarketView
