--[[
-- [INPUT]: 依赖 PangMenGame、PangMenMarketModel、PangMenStorageBag、UIBaseView/UIButton/UITextMeshProUGUI/UISlider/UIBaseComponent/UIEventTrigger，以及 PangMenMarket 预制体内嵌的 IconLibrary 图标库（含 default 兜底图）
-- [OUTPUT]: 绑定 PangMenMarket 预制体，渲染坊市四页签/6 个 1+2+3 小山堆叠商品及独立标签层/三格暂存/78 格 100px 储物袋/临时袋，按道具 icon 显示图标（缺失回落 default）并按品质着色/发光，处理购买、入袋、拖拽换位/交换/合成、售卖、丢弃、升级、整理、Toast（支持指定时长）
-- [POS]: P4 坊市与储物袋共用窗口视图层，对应 H5 ui/market.js 的 market/bag 双模式；坊市隐藏临时袋后货架加高、储物袋整体下移，警示文案随袋底定位；临时袋仅储物袋模式显示，坊市视口最多 4 行并滚动，独立储物袋视口最高 850；坊市模式袋口位置从 WarnText 反推，避免窗口复用继承独立袋模式坐标；货架图标与标签分层，标签固定在 ShelfLabelLayer 上保证可点击；货架按 1+2+3 小山排布，数量不足时从底层往上填并在行内居中；储物袋直接拖拽物品换位，拖动时显示跟随图标与落点描边；刷新按钮只显示“免费”或所需灵石；Toast 运行时固定到 1258 页脚提示位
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
local CELL = 100
local BAG_VIEW_PADDING = 16
local BAG_MARKET_VIEW_MAX = 416
local BAG_STANDALONE_VIEW_MAX = 850
local TOAST_SECONDS = 3
local TOAST_Y = 1258

-- 货架 1+2+3 小山排布：行号 1=底层、2=中层、3=顶层；数量不足时从底层开始填，并在该行居中
local SHELF_CENTER_X = 245
local SHELF_GAP = 210
local SHELF_ROW_CAP = { 3, 2, 1 }
local SHELF_ROW_OFFSET = { 0, 3, 5 }
local SHELF_ROW_Y = { 170, 100, 30 }
local SHELF_ROW_LABEL_Y = { 302, 215, 132 }
local SHELF_ROW_SCALE = { 1.12, 1.0, 0.86 }
local SHELF_CARD_Y_OFFSET = { 0, -8, -2, 0, -6, 0 }
local SHELF_LABEL_Y_OFFSET = { 0, -8, -2, 0, -7, 0 }
local SHELF_ANGLE = { 5, -7, 8, -6, 7, -4 }

local C = CS.UnityEngine.Color
local ACTIVE_COLOR = C(0.95, 0.78, 0.38, 1)
local TEXT_COLOR = C(0.92, 0.94, 0.96, 1)
local MUTED_COLOR = C(0.62, 0.68, 0.74, 1)
local EMPTY_COLOR = C(0.42, 0.50, 0.58, 1)
local MOVE_COLOR = C(0.45, 0.80, 1.0, 1)
local BORDER_COLOR = C(0.29, 0.24, 0.16, 1)
local QUALITY_COLORS = {
    C(0.75, 0.77, 0.78, 1),   -- 1 灰  #c0c4c8
    C(1.00, 0.99, 0.94, 1),   -- 2 白  #fffdf0
    C(0.47, 1.00, 0.61, 1),   -- 3 绿  #78ff9b
    C(0.43, 0.78, 1.00, 1),   -- 4 蓝  #6ec8ff
    C(0.84, 0.60, 1.00, 1),   -- 5 紫  #d79aff
    C(1.00, 0.75, 0.42, 1),   -- 6 橙  #ffc06a
    C(1.00, 0.48, 0.45, 1),   -- 7 红  #ff7b74
    C(1.00, 0.90, 0.50, 1),   -- 8 金  #ffe680
    C(0.97, 0.85, 1.00, 1),   -- 9 彩  #f8d8ff
}
local QUALITY_GLOWS = {
    C(0.58, 0.61, 0.64, 1),   -- #939ba3
    C(0.96, 0.95, 0.88, 1),   -- #f5f1e0
    C(0.29, 0.91, 0.46, 1),   -- #4be876
    C(0.23, 0.65, 1.00, 1),   -- #3aa5ff
    C(0.71, 0.38, 1.00, 1),   -- #b462ff
    C(1.00, 0.58, 0.15, 1),   -- #ff9526
    C(1.00, 0.24, 0.24, 1),   -- #ff3d3d
    C(1.00, 0.81, 0.20, 1),   -- #ffcf33
    C(0.90, 0.54, 1.00, 1),   -- #e68aff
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

local function qualityGlowColor(quality, kind)
    if kind == 'currency' then return ACTIVE_COLOR end
    local q = math.floor(toNumber(quality) or 0)
    return QUALITY_GLOWS[q] or C(0.72, 0.72, 0.72, 1)
end

local function withAlpha(color, alpha)
    return C(color.r, color.g, color.b, alpha)
end

local function uiCamera(view, eventData)
    if eventData and eventData.pressEventCamera then return eventData.pressEventCamera end
    if view and view.canvas and view.canvas.worldCamera then return view.canvas.worldCamera end
    local manager = UIManager and UIManager:GetInstance()
    return manager and manager:GetUICamera() or nil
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
    self.shelfRefreshBtn = self:AddComponent(UIButton, "ShelfPanel/ShelfRefreshBtn")
    self.shelfRefreshLabel = self:AddComponent(UITextMeshProUGUI, "ShelfPanel/ShelfRefreshBtn/Text")
    self.shelfBtns = {}
    self.shelfLabelBtns = {}
    self.shelfNames = {}
    self.shelfPrices = {}
    self.shelfStocks = {}
    self.shelfIcons = {}
    self.shelfGlows = {}
    for i = 1, SHELF_COUNT do
        local idx = i
        self.shelfBtns[i] = self:AddComponent(UIButton, "ShelfPanel/Shelf" .. i .. "Btn")
        self.shelfLabelBtns[i] = self:AddComponent(UIButton, "ShelfPanel/ShelfLabelLayer/ShelfLabel" .. i .. "Btn")
        self.shelfNames[i] = self:AddComponent(UITextMeshProUGUI, "ShelfPanel/ShelfLabelLayer/ShelfLabel" .. i .. "Btn/Name")
        self.shelfPrices[i] = self:AddComponent(UITextMeshProUGUI, "ShelfPanel/ShelfLabelLayer/ShelfLabel" .. i .. "Btn/Price")
        self.shelfStocks[i] = self:AddComponent(UITextMeshProUGUI, "ShelfPanel/ShelfLabelLayer/ShelfLabel" .. i .. "Btn/Stock")
        self.shelfIcons[i] = self:AddComponent(UIImage, "ShelfPanel/Shelf" .. i .. "Btn/Icon")
        self.shelfGlows[i] = self:AddComponent(UIImage, "ShelfPanel/Shelf" .. i .. "Btn/Glow")
        self.shelfBtns[i]:SetOnClick(BindCallback(self, function() self:OnShelfClick(idx) end))
        self.shelfLabelBtns[i]:SetOnClick(BindCallback(self, function() self:OnShelfClick(idx) end))
    end

    self.stagingPanel = self:AddComponent(UIBaseComponent, "StagingPanel")
    self.stagingTitle = self:AddComponent(UITextMeshProUGUI, "StagingPanel/StagingTitle")
    self.stagingBtns = {}
    self.stagingLabels = {}
    self.stagingIcons = {}
    self.stagingGlows = {}
    self.stagingCounts = {}
    self.stagingBorders = {}
    for i = 1, STAGING_COUNT do
        local idx = i
        self.stagingBtns[i] = self:AddComponent(UIButton, "StagingPanel/Staging" .. i .. "Btn")
        self.stagingLabels[i] = self:AddComponent(UITextMeshProUGUI, "StagingPanel/Staging" .. i .. "Btn/Text")
        self.stagingIcons[i] = self:AddComponent(UIImage, "StagingPanel/Staging" .. i .. "Btn/Icon")
        self.stagingGlows[i] = self:AddComponent(UIImage, "StagingPanel/Staging" .. i .. "Btn/Glow")
        self.stagingCounts[i] = self:AddComponent(UITextMeshProUGUI, "StagingPanel/Staging" .. i .. "Btn/Count")
        self.stagingBorders[i] = self:AddComponent(UIImage, "StagingPanel/Staging" .. i .. "Btn/Border")
        self.stagingBtns[i]:SetOnClick(BindCallback(self, function() self:OnStagingClick(idx) end))
    end

    self.bagTitle = self:AddComponent(UITextMeshProUGUI, "BagTitle")
    self.bagViewport = self:AddComponent(UIBaseComponent, "BagViewport")
    self.bagContent = self:AddComponent(UIBaseComponent, "BagViewport/Viewport/Content")
    self.bagCellBtns = {}
    self.bagCellTriggers = {}
    self.bagCellLabels = {}
    self.bagCellTints = {}
    self.bagCellGlows = {}
    self.bagCellBorders = {}
    self.bagTiles = {}
    self.bagTileIcons = {}
    self.bagTileCounts = {}
    for i = 1, CELL_COUNT do
        local idx = i
        local cellPath = "BagViewport/Viewport/Content/Cell" .. i
        self.bagCellBtns[i] = self:AddComponent(UIButton, cellPath)
        self.bagCellTriggers[i] = self:AddComponent(UIEventTrigger, cellPath)
        self.bagCellLabels[i] = self:AddComponent(UITextMeshProUGUI, cellPath .. "/Label")
        self.bagCellTints[i] = self:AddComponent(UIImage, cellPath .. "/Tint")
        self.bagCellGlows[i] = self:AddComponent(UIImage, cellPath .. "/Glow")
        self.bagCellBorders[i] = self:AddComponent(UIImage, cellPath .. "/Border")
        local tilePath = "BagViewport/Viewport/Content/TileLayer/Tile" .. i
        self.bagTiles[i] = self:AddComponent(UIBaseComponent, tilePath)
        self.bagTileIcons[i] = self:AddComponent(UIImage, tilePath .. "/Icon")
        self.bagTileCounts[i] = self:AddComponent(UITextMeshProUGUI, tilePath .. "/Count")
        self.bagCellBtns[i]:SetOnClick(BindCallback(self, function() self:OnCellClick(idx) end))
        self.bagCellTriggers[i]:OnBeginDrag(BindCallback(self, function(_, eventData) self:OnBagBeginDrag(idx, eventData) end))
        self.bagCellTriggers[i]:OnDrag(BindCallback(self, function(_, eventData) self:OnBagDrag(idx, eventData) end))
        self.bagCellTriggers[i]:OnEndDrag(BindCallback(self, function(_, eventData) self:OnBagEndDrag(idx, eventData) end))
    end

    self.bagDropTarget = self:AddComponent(UIBaseComponent, "BagViewport/Viewport/Content/BagDropTarget")

    self.tempPanel = self:AddComponent(UIBaseComponent, "TempPanel")
    self.tempTitle = self:AddComponent(UITextMeshProUGUI, "TempPanel/TempTitle")
    self.tempBtns = {}
    self.tempLabels = {}
    self.tempIcons = {}
    self.tempGlows = {}
    self.tempCounts = {}
    self.tempBorders = {}
    for i = 1, TEMP_COUNT do
        local idx = i
        self.tempBtns[i] = self:AddComponent(UIButton, "TempPanel/Temp" .. i .. "Btn")
        self.tempLabels[i] = self:AddComponent(UITextMeshProUGUI, "TempPanel/Temp" .. i .. "Btn/Text")
        self.tempIcons[i] = self:AddComponent(UIImage, "TempPanel/Temp" .. i .. "Btn/Icon")
        self.tempGlows[i] = self:AddComponent(UIImage, "TempPanel/Temp" .. i .. "Btn/Glow")
        self.tempCounts[i] = self:AddComponent(UITextMeshProUGUI, "TempPanel/Temp" .. i .. "Btn/Count")
        self.tempBorders[i] = self:AddComponent(UIImage, "TempPanel/Temp" .. i .. "Btn/Border")
        self.tempBtns[i]:SetOnClick(BindCallback(self, function() self:OnTempClick(idx) end))
    end

    self.iconLibrary = self:AddComponent(UIBaseComponent, "IconLibrary")
    self.defaultIcon = self:AddComponent(UIImage, "IconLibrary/default")

    self.warnText = self:AddComponent(UITextMeshProUGUI, "WarnText")
    self.footPanel = self:AddComponent(UIBaseComponent, "FootPanel")
    self.upgradeBtn = self:AddComponent(UIButton, "FootPanel/UpgradeBtn")
    self.upgradeLabel = self:AddComponent(UITextMeshProUGUI, "FootPanel/UpgradeBtn/Text")
    self.arrangeBtn = self:AddComponent(UIButton, "FootPanel/ArrangeBtn")
    self.arrangeLabel = self:AddComponent(UITextMeshProUGUI, "FootPanel/ArrangeBtn/Text")
    self.shareBtn = self:AddComponent(UIButton, "FootPanel/ShareBtn")
    self.shareLabel = self:AddComponent(UITextMeshProUGUI, "FootPanel/ShareBtn/Text")
    self.remainText = self:AddComponent(UITextMeshProUGUI, "FootPanel/RemainText")
    self.footTip = self:AddComponent(UITextMeshProUGUI, "FootPanel/FootTip")
    self.dragGhost = self:AddComponent(UIBaseComponent, "DragGhost")
    self.dragGhostIcon = self:AddComponent(UIImage, "DragGhost/Icon")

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
    -- 旧预制体的 Toast 在 1146.65，运行时统一移到页脚提示位
    self.toastText.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(100, -TOAST_Y)

    self.closeBtn:SetOnClick(BindCallback(self, self.OnBackClick))
    self.shelfRefreshBtn:SetOnClick(BindCallback(self, self.OnRefreshClick))
    self.upgradeBtn:SetOnClick(BindCallback(self, self.OnUpgradeClick))
    self.arrangeBtn:SetOnClick(BindCallback(self, self.OnArrangeClick))
    self.shareBtn:SetOnClick(BindCallback(self, self.OnShareClick))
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
    self.bagTilesData = {}
    self.cellEntries = {}
    self.iconSprites = {}
    self.defaultIconSprite = nil
    self.selectedKey = nil
    self.moveKey = nil
    self.drag = nil
    self.dragTarget = nil
    self.lastDragTime = nil
    self.modal = nil
    self.syncingSlider = false
    self.toastTimer = 0
end

function PangMenMarketView:CacheIcons()
    self.iconSprites = {}
    self.defaultIconSprite = self.defaultIcon and self.defaultIcon:GetImage() or nil
    if not self.iconLibrary or not self.iconLibrary.transform then return end
    local root = self.iconLibrary.transform
    for i = 0, root.childCount - 1 do
        local child = root:GetChild(i)
        local name = child.name
        if name ~= 'default' then
            local image = child:GetComponent(typeof(CS.UnityEngine.UI.Image))
            if image and image.sprite then
                self.iconSprites[name] = image.sprite
            end
        end
    end
end

function PangMenMarketView:IconSprite(iconPath)
    local name = tostring(iconPath or ''):match('([^/\\]+)$') or ''
    name = name:gsub('%.png$', '')
    if name ~= '' then
        local sprite = self.iconSprites[name]
        if sprite then return sprite end
    end
    return self.defaultIconSprite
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
    self.drag = nil
    self.dragTarget = nil
    self.lastDragTime = nil
    self.modal = nil
    if self.dragGhost then self.dragGhost:SetActive(false) end
    if self.bagDropTarget then self.bagDropTarget:SetActive(false) end
    self.toastTimer = 0
    self.toastText:SetText('')
    if self.footTip then self.footTip:SetActive(true) end
    self.modalMask:SetActive(false)
    self.profile:marketTick()
    self.bag:rebuild()
    self:CacheIcons()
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
    if self.footTip then self.footTip:SetActive(true) end
    if self.dragGhost then self.dragGhost:SetActive(false) end
    if self.bagDropTarget then self.bagDropTarget:SetActive(false) end
    self.drag = nil
    self.dragTarget = nil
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
    self.bagTilesData = {}
    self.cellEntries = {}
    self.iconSprites = {}
    self.defaultIconSprite = nil
    base.OnDisable(self)
end

function PangMenMarketView:Update()
    -- 框架 UpdateManager 的回调不带参数，时间必须自己从 Unity 取，否则 toast 不会消失
    local dt = 0.016
    if CS and CS.UnityEngine and CS.UnityEngine.Time then
        dt = CS.UnityEngine.Time.deltaTime
    end
    if dt > 0.1 then dt = 0.1 end
    if self.toastTimer > 0 then
        self.toastTimer = self.toastTimer - dt
        if self.toastTimer <= 0 then
            self.toastTimer = 0
            self.toastText:SetText('')
            if self.footTip then self.footTip:SetActive(self.mode ~= 'market') end
        end
    end
end

function PangMenMarketView:ShowToast(text, duration)
    if text == nil or text == '' then return end
    self.toastText:SetText(text)
    -- 引导/提示与底部说明二选一，避免两行文字叠在一起
    if self.footTip then self.footTip:SetActive(false) end
    self.toastTimer = duration or TOAST_SECONDS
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
    -- 临时袋只在储物袋模式显示，坊市模式隐藏
    self.tempPanel:SetActive(not marketMode)
    -- 坊市隐藏临时袋后储物袋下移 134；警示文案跟着袋底走，储物袋模式仍在临时袋上方
    local tempRect = self.tempPanel.rectTransform
    local warn = self.warnText.rectTransform
    local tempTop = tempRect.anchoredPosition.y
    local tempH = tempRect.sizeDelta.y
    local warnH = warn.sizeDelta.y
    local warnY = marketMode and (tempTop - tempH + warnH) or (tempTop + warnH)
    warn.anchoredPosition = CS.UnityEngine.Vector2(warn.anchoredPosition.x, warnY)
    -- 坊市模式袋口位置从 WarnText 反推，避免窗口复用把独立袋模式的 -180 缓存成 authored 值
    local viewport = self.bagViewport.rectTransform
    local marketTop = warnY + BAG_MARKET_VIEW_MAX
    local viewportX = viewport.anchoredPosition.x
    local viewportW = viewport.sizeDelta.x
    if marketMode then
        viewport.anchoredPosition = CS.UnityEngine.Vector2(viewportX, marketTop)
    else
        -- 坊市分区隐藏后空出的顶部区域交给网格
        viewport.anchoredPosition = CS.UnityEngine.Vector2(viewportX, -180)
    end
    viewport.sizeDelta = CS.UnityEngine.Vector2(viewportW, self:BagViewportHeight())
end

-- 储物袋网格高度按当前容量行数收缩（100px 一格）；坊市最高 416，独立储物袋最高 850，超出高度由 ScrollRect 滚动
function PangMenMarketView:BagViewportHeight()
    local info = PangMenMarketModel.bagInfo(self.profile, self.bag)
    local rows = math.max(4, tonumber(info and info.rows) or 4)
    local limit = self.mode == 'market' and BAG_MARKET_VIEW_MAX or BAG_STANDALONE_VIEW_MAX
    return math.min(rows * CELL + BAG_VIEW_PADDING, limit)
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
            local active = tab == self.tab
            self.tabLabels[i]:SetColor(active and ACTIVE_COLOR or TEXT_COLOR)
            local rt = self.tabBtns[i].rectTransform
            local pos = rt.anchoredPosition
            rt.anchoredPosition = CS.UnityEngine.Vector2(pos.x, active and -4 or -8)
        end
    end
end

function PangMenMarketView:ApplyShelfLayout(count)
    count = math.max(0, math.min(SHELF_COUNT, count or 0))
    for i = 1, SHELF_COUNT do
        local row = 1
        if i > 3 then row = 2 end
        if i > 5 then row = 3 end
        local offset = SHELF_ROW_OFFSET[row]
        local rowCount = math.max(0, math.min(SHELF_ROW_CAP[row], count - offset))
        local localIndex = i - offset
        local x = SHELF_CENTER_X
        if rowCount > 0 and localIndex >= 1 and localIndex <= rowCount then
            x = SHELF_CENTER_X + (localIndex - (rowCount + 1) * 0.5) * SHELF_GAP
        end
        local scale = SHELF_ROW_SCALE[row]
        local angle = SHELF_ANGLE[i]
        local cardRt = self.shelfBtns[i].rectTransform
        cardRt.anchoredPosition = CS.UnityEngine.Vector2(x, -(SHELF_ROW_Y[row] + SHELF_CARD_Y_OFFSET[i]))
        cardRt.localRotation = CS.UnityEngine.Quaternion.Euler(0, 0, angle)
        cardRt.localScale = CS.UnityEngine.Vector3(scale, scale, 1)
        local labelRt = self.shelfLabelBtns[i].rectTransform
        labelRt.anchoredPosition = CS.UnityEngine.Vector2(x, -(SHELF_ROW_LABEL_Y[row] + SHELF_LABEL_Y_OFFSET[i]))
        labelRt.localRotation = CS.UnityEngine.Quaternion.Euler(0, 0, angle)
        labelRt.localScale = CS.UnityEngine.Vector3(scale, scale, 1)
    end
end

function PangMenMarketView:RefreshShelf()
    local items = PangMenMarketModel.shelf(self.market, self.tab)
    self.shelfItems = items
    self:ApplyShelfLayout(#items)
    self.shelfTitle:SetText(string.format('货架 · 本轮 %s 件', formatNum(#items)))
    self.shelfRefreshLabel:SetText(PangMenMarketModel.refreshButtonLabel(self.market))
    for i = 1, SHELF_COUNT do
        local item = items[i]
        self.shelfBtns[i]:SetActive(item ~= nil)
        self.shelfLabelBtns[i]:SetActive(item ~= nil)
        if item then
            local card = PangMenMarketModel.shelfCard(self.market, item)
            local core = qualityColor(card.quality, item.kind)
            local glow = qualityGlowColor(card.quality, item.kind)
            local q = math.max(1, math.min(9, math.floor(toNumber(card.quality) or 1)))
            self.shelfNames[i]:SetText(card.name)
            self.shelfNames[i]:SetColor(core)
            self.shelfPrices[i]:SetText(card.priceText)
            self.shelfStocks[i]:SetText(card.stockText)
            self.shelfIcons[i]:SetImage(self:IconSprite(card.icon))
            self.shelfGlows[i]:SetColor(withAlpha(glow, 0.4 + q * 0.045))
            self.shelfGlows[i]:SetActive(true)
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
            if row.empty then
                self.stagingLabels[i]:SetText('空')
                self.stagingLabels[i]:SetColor(MUTED_COLOR)
                self.stagingIcons[i]:SetActive(false)
                self.stagingGlows[i]:SetActive(false)
                self.stagingCounts[i]:SetText('')
                self.stagingBorders[i]:SetColor(BORDER_COLOR)
            else
                filled = filled + 1
                local core = qualityColor(row.quality, row.kind)
                local glow = qualityGlowColor(row.quality, row.kind)
                local q = math.max(1, math.min(9, math.floor(toNumber(row.quality) or 1)))
                self.stagingLabels[i]:SetText('')
                self.stagingIcons[i]:SetImage(self:IconSprite(row.icon))
                self.stagingIcons[i]:SetActive(true)
                self.stagingGlows[i]:SetColor(withAlpha(glow, 0.4 + q * 0.045))
                self.stagingGlows[i]:SetActive(true)
                self.stagingCounts[i]:SetText((toNumber(row.count) or 0) > 1
                    and ('×' .. formatNum(row.count)) or '')
                self.stagingCounts[i]:SetColor(core)
                self.stagingBorders[i]:SetColor(core)
            end
        end
    end
    self.stagingTitle:SetText(string.format('暂存区 · %d/%d', filled, self.profile:stagingSlots()))
end

function PangMenMarketView:RefreshTemp()
    local rows = PangMenMarketModel.tempRows(self.profile, self.bag, self.market)
    self.tempRows = rows
    local filled = 0
    for i = 1, TEMP_COUNT do
        local row = rows[i]
        self.tempBtns[i]:SetActive(row ~= nil)
        if row then
            if row.empty then
                self.tempLabels[i]:SetText('空')
                self.tempLabels[i]:SetColor(MUTED_COLOR)
                self.tempIcons[i]:SetActive(false)
                self.tempGlows[i]:SetActive(false)
                self.tempCounts[i]:SetText('')
                self.tempBorders[i]:SetColor(BORDER_COLOR)
            else
                filled = filled + 1
                local core = qualityColor(row.quality, row.kind)
                local glow = qualityGlowColor(row.quality, row.kind)
                local q = math.max(1, math.min(9, math.floor(toNumber(row.quality) or 1)))
                self.tempLabels[i]:SetText('')
                self.tempIcons[i]:SetImage(self:IconSprite(row.icon))
                self.tempIcons[i]:SetActive(true)
                self.tempGlows[i]:SetColor(withAlpha(glow, 0.4 + q * 0.045))
                self.tempGlows[i]:SetActive(true)
                self.tempCounts[i]:SetText((toNumber(row.count) or 0) > 1
                    and ('×' .. formatNum(row.count)) or '')
                self.tempCounts[i]:SetColor(core)
                self.tempBorders[i]:SetColor(core)
            end
        end
    end
    self.tempTitle:SetText(string.format('临时袋子 %d/%d', filled, self.profile:tempBagSlots()))
end

function PangMenMarketView:RefreshBag()
    local info = PangMenMarketModel.bagInfo(self.profile, self.bag)
    if self.mode == 'market' then
        self.bagTitle:SetText(string.format('背包 · %s格', formatNum(info.capacity)))
    else
        self.bagTitle:SetText(info.titleText)
    end
    self.bagContent.rectTransform.sizeDelta = CS.UnityEngine.Vector2(info.cols * CELL, info.rows * CELL)
    local cells = PangMenMarketModel.bagCells(self.bag, self.market)
    local tiles = PangMenMarketModel.bagTiles(self.bag, self.market)
    self.bagCells = cells
    self.bagTilesData = tiles
    self.cellEntries = {}
    local visible = info.rows * info.cols
    for i = 1, CELL_COUNT do
        local cell = cells[i]
        local shown = i <= visible
        self.bagCellBtns[i]:SetActive(shown)
        self.bagCellTriggers[i]:SetEnable(shown and cell ~= nil)
        self.cellEntries[i] = cell and cell.entry or nil
        if shown then
            self.bagCellLabels[i]:SetText('')
            if cell then
                local core = qualityColor(cell.quality, cell.kind)
                local glow = qualityGlowColor(cell.quality, cell.kind)
                local q = math.max(1, math.min(9, math.floor(toNumber(cell.quality) or 1)))
                self.bagCellTints[i]:SetColor(withAlpha(core, 0.16))
                self.bagCellTints[i]:SetActive(true)
                self.bagCellGlows[i]:SetColor(withAlpha(glow, 0.36 + q * 0.04))
                self.bagCellGlows[i]:SetActive(true)
                self.bagCellBorders[i]:SetColor(core)
            else
                self.bagCellTints[i]:SetActive(false)
                self.bagCellGlows[i]:SetActive(false)
                self.bagCellBorders[i]:SetColor(BORDER_COLOR)
            end
        else
            self.bagCellTints[i]:SetActive(false)
            self.bagCellGlows[i]:SetActive(false)
        end
    end

    for i = 1, CELL_COUNT do
        local data = tiles[i]
        local node = self.bagTiles[i]
        if not data then
            node:SetActive(false)
        else
            local w = data.w * CELL
            local h = data.h * CELL
            node:SetActive(true)
            node.rectTransform.anchorMin = CS.UnityEngine.Vector2(0, 1)
            node.rectTransform.anchorMax = CS.UnityEngine.Vector2(0, 1)
            node.rectTransform.pivot = CS.UnityEngine.Vector2(0, 1)
            node.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(data.x * CELL, -data.y * CELL)
            node.rectTransform.sizeDelta = CS.UnityEngine.Vector2(w, h)

            local icon = self.bagTileIcons[i]
            icon:SetImage(self:IconSprite(data.icon))
            if data.nonRect and data.center then
                icon.rectTransform.anchorMin = CS.UnityEngine.Vector2(0, 1)
                icon.rectTransform.anchorMax = CS.UnityEngine.Vector2(0, 1)
                icon.rectTransform.pivot = CS.UnityEngine.Vector2(0.5, 0.5)
                icon.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(
                    (data.center.x + 0.5) * CELL, -(data.center.y + 0.5) * CELL)
                icon.rectTransform.sizeDelta = CS.UnityEngine.Vector2(CELL - 12, CELL - 12)
            else
                local side = math.min(data.w, data.h) * CELL - 12
                icon.rectTransform.anchorMin = CS.UnityEngine.Vector2(0.5, 0.5)
                icon.rectTransform.anchorMax = CS.UnityEngine.Vector2(0.5, 0.5)
                icon.rectTransform.pivot = CS.UnityEngine.Vector2(0.5, 0.5)
                icon.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(0, 0)
                icon.rectTransform.sizeDelta = CS.UnityEngine.Vector2(side, side)
            end
            self.bagTileCounts[i]:SetText((toNumber(data.count) or 0) > 1
                and ('×' .. formatNum(data.count)) or '')
            self.bagTileCounts[i]:SetColor(qualityColor(data.quality, data.kind))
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
    self.shareBtn:SetActive(marketMode)
    self.remainText:SetActive(marketMode)
    self.upgradeBtn:SetActive(not marketMode)
    self.arrangeBtn:SetActive(true)
    self.footTip:SetActive(not marketMode and (self.toastTimer or 0) <= 0)
    self.upgradeLabel:SetText('升级')
    self.arrangeLabel:SetText('一键整理')
    self.remainText:SetText(PangMenMarketModel.refreshRemainLabel(self.market))
    self.footTip:SetText('拖动袋内物品换位；点物品查看详情/售卖/合成')
    local arrangeRt = self.arrangeBtn.rectTransform
    arrangeRt.anchoredPosition = CS.UnityEngine.Vector2(marketMode and 430 or 384.5, 0)
    arrangeRt.sizeDelta = CS.UnityEngine.Vector2(marketMode and 160 or 180, 44)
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
    if self.drag then return end
    if self.lastDragTime and CS.UnityEngine.Time.unscaledTime - self.lastDragTime < 0.15 then return end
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

function PangMenMarketView:FindBagTileByKey(key)
    if not key then return nil end
    for i = 1, #self.bagTilesData do
        local tile = self.bagTilesData[i]
        if tile and tile.key == key then return tile end
    end
    return nil
end

function PangMenMarketView:BagIndexAtPointer(eventData)
    if not self.bagViewport or not self.bagContent or not eventData then return nil end
    local screenPos = eventData.position
    local camera = uiCamera(self, eventData)
    if not CS.UnityEngine.RectTransformUtility.RectangleContainsScreenPoint(
            self.bagViewport.rectTransform, screenPos, camera) then
        return nil
    end
    local localPoint = PosConverse.ScreenToUIPos(self.bagContent.rectTransform, screenPos, camera)
    if not localPoint then return nil end
    local cols = self.bag and self.bag.cols or 6
    local x = math.floor(localPoint.x / CELL)
    local y = math.floor(-localPoint.y / CELL)
    if x < 0 or y < 0 or x >= cols then return nil end
    local idx = y * cols + x + 1
    if idx < 1 or idx > CELL_COUNT then return nil end
    local btn = self.bagCellBtns[idx]
    if not btn or not btn.gameObject.activeInHierarchy then return nil end
    return idx
end

function PangMenMarketView:SetDropTarget(idx)
    if self.dragTarget == idx then return end
    self.dragTarget = idx
    if not self.bagDropTarget then return end
    if idx then
        local cellRt = self.bagCellBtns[idx].rectTransform
        self.bagDropTarget.rectTransform.anchoredPosition = cellRt.anchoredPosition
        self.bagDropTarget:SetActive(true)
    else
        self.bagDropTarget:SetActive(false)
    end
end

function PangMenMarketView:UpdateDragGhost(eventData)
    if not self.dragGhost or not eventData then return end
    local camera = uiCamera(self, eventData)
    local localPoint = PosConverse.ScreenToUIPos(self.rectTransform, eventData.position, camera)
    if localPoint then
        self.dragGhost.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(localPoint.x, localPoint.y)
    end
end

function PangMenMarketView:OnBagBeginDrag(idx, eventData)
    local entry = self.cellEntries[idx]
    if not entry then return end
    local tile = self:FindBagTileByKey(entry.key)
    self.drag = { from = idx, key = entry.key, entry = entry }
    self.moveKey = nil
    self.selectedKey = entry.key
    self:SetDropTarget(nil)
    if self.dragGhost then
        self.dragGhostIcon:SetImage(self:IconSprite(tile and tile.icon))
        self.dragGhost:SetActive(true)
    end
    self:UpdateDragGhost(eventData)
end

function PangMenMarketView:OnBagDrag(idx, eventData)
    if not self.drag then return end
    self:UpdateDragGhost(eventData)
    self:SetDropTarget(self:BagIndexAtPointer(eventData))
end

function PangMenMarketView:OnBagEndDrag(idx, eventData)
    if not self.drag then return end
    local drag = self.drag
    local targetIdx = self:BagIndexAtPointer(eventData)
    self.drag = nil
    self.lastDragTime = CS.UnityEngine.Time.unscaledTime
    if self.dragGhost then self.dragGhost:SetActive(false) end
    self:SetDropTarget(nil)
    self.moveKey = nil
    self.selectedKey = drag.key
    local sel = self.bag:entryOf(drag.key)
    if not sel then
        self.selectedKey = nil
        return
    end
    local target = targetIdx and self.cellEntries[targetIdx] or nil
    if not targetIdx or targetIdx == drag.from then
        self.selectedKey = nil
        return
    end
    if target and target.key == sel.key then
        self.selectedKey = nil
        return
    end
    if target then
        if target.kind == sel.kind and target.id == sel.id then
            self.selectedKey = nil
            self:OpenMerge(sel, target)
            return
        end
        local res = self.bag:dropOn(sel.key, target.key)
        if not res.ok then
            self.selectedKey = nil
            self:ShowToast(res.reason or '交换失败')
            self:RefreshView()
            return
        end
        self.selectedKey = nil
        self:ShowToast('已交换位置')
        self:RefreshView()
        return
    end
    local moved = self:MoveSelectedTo(targetIdx)
    self.selectedKey = nil
    if moved then self:ShowToast('已移动') end
    self:RefreshView()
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

function PangMenMarketView:OnShareClick()
    self:ShowToast('分享功能即将开放', 2)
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
