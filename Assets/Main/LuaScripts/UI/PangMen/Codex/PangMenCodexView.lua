--[[
-- [INPUT]: 依赖 PangMenGame、PangMenCodexModel、UIBaseView/UIButton/UITextMeshProUGUI/UIBaseComponent
-- [OUTPUT]: 绑定 PangMenCodex 预制体，切换怪物/职业/珍宝页签，20 格卡片显示与已解锁条目详情弹窗
-- [POS]: P4 图鉴窗口视图层，对应 H5 ui/codex.js 的页签/4 列网格/详情弹窗
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"
local PangMenCodexModel = require "UI.PangMen.Codex.PangMenCodexModel"

local PangMenCodexView = BaseClass("PangMenCodexView", UIBaseView)
local base = UIBaseView

local CARD_COUNT = 20
local ACTIVE_COLOR = CS.UnityEngine.Color(0.95, 0.78, 0.38, 1)
local TEXT_COLOR = CS.UnityEngine.Color(0.92, 0.94, 0.96, 1)
local MUTED_COLOR = CS.UnityEngine.Color(0.62, 0.68, 0.74, 1)

function PangMenCodexView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function PangMenCodexView:ComponentDefine()
    self.titleText = self:AddComponent(UITextMeshProUGUI, "TitleText")
    self.backBtn = self:AddComponent(UIButton, "BackBtn")
    self.emptyText = self:AddComponent(UITextMeshProUGUI, "EmptyText")

    self.tabBtns = {}
    self.tabLabels = {}
    for i = 1, 3 do
        local idx = i
        self.tabBtns[i] = self:AddComponent(UIButton, "Tab" .. i .. "Btn")
        self.tabLabels[i] = self:AddComponent(UITextMeshProUGUI, "Tab" .. i .. "Btn/Text")
        self.tabBtns[i]:SetOnClick(BindCallback(self, function() self:OnTabClick(idx) end))
    end

    self.cardBtns = {}
    self.cardLabels = {}
    for i = 1, CARD_COUNT do
        local idx = i
        self.cardBtns[i] = self:AddComponent(UIButton, "Card" .. i .. "Btn")
        self.cardLabels[i] = self:AddComponent(UITextMeshProUGUI, "Card" .. i .. "Btn/Text")
        self.cardBtns[i]:SetOnClick(BindCallback(self, function() self:OnCardClick(idx) end))
    end

    self.detailMask = self:AddComponent(UIBaseComponent, "DetailMask")
    self.detailMaskBtn = self:AddComponent(UIButton, "DetailMask/DetailMaskBtn")
    self.detailTitle = self:AddComponent(UITextMeshProUGUI, "DetailMask/DetailBox/DetailTitle")
    self.detailIcon = self:AddComponent(UITextMeshProUGUI, "DetailMask/DetailBox/DetailIcon")
    self.detailDesc = self:AddComponent(UITextMeshProUGUI, "DetailMask/DetailBox/DetailDesc")
    self.detailMeta = self:AddComponent(UITextMeshProUGUI, "DetailMask/DetailBox/DetailMeta")
    self.detailCloseBtn = self:AddComponent(UIButton, "DetailMask/DetailBox/DetailCloseBtn")

    self.backBtn:SetOnClick(BindCallback(self, self.OnBackClick))
    self.detailMaskBtn:SetOnClick(BindCallback(self, self.OnDetailMaskClick))
    self.detailCloseBtn:SetOnClick(BindCallback(self, self.OnDetailMaskClick))
end

function PangMenCodexView:DataDefine()
    self.codex = nil
    self.tabs = {}
    self.cards = {}
    self.tab = 'monster'
end

function PangMenCodexView:OnEnable()
    base.OnEnable(self)
    local game = PangMenGame:GetInstance()
    self.codex = game.codex
    self.tab = 'monster'
    self.titleText:SetText('图鉴')
    self:RefreshView()
    game.guide:say('codex_first')
end

function PangMenCodexView:OnDisable()
    self.codex = nil
    self.tabs = {}
    self.cards = {}
    self.detailMask:SetActive(false)
    base.OnDisable(self)
end

function PangMenCodexView:RefreshView()
    local snap = PangMenCodexModel.snapshot(self.codex, self.tab)
    self.tabs = snap.tabs
    self.cards = snap.cards
    for i = 1, 3 do
        local tab = self.tabs[i]
        self.tabBtns[i]:SetActive(tab ~= nil)
        if tab then
            self.tabLabels[i]:SetText(tab.name)
            self.tabLabels[i]:SetColor(tab.key == self.tab and ACTIVE_COLOR or TEXT_COLOR)
        end
    end
    for i = 1, CARD_COUNT do
        local entry = self.cards[i]
        self.cardBtns[i]:SetActive(entry ~= nil)
        if entry then
            self.cardLabels[i]:SetText(entry.cardText)
            self.cardLabels[i]:SetColor(entry.unlocked and TEXT_COLOR or MUTED_COLOR)
        end
    end
    self.emptyText:SetActive(#self.cards == 0)
    if #self.cards == 0 then
        self.emptyText:SetText('这一类还没有可展示的条目。')
    end
    self.detailMask:SetActive(false)
end

function PangMenCodexView:OnTabClick(idx)
    local tab = self.tabs[idx]
    if not tab or tab.key == self.tab then return end
    self.tab = tab.key
    PangMenGame:GetInstance().guide:skipAll()
    self:RefreshView()
end

function PangMenCodexView:OnCardClick(idx)
    local entry = self.cards[idx]
    if not entry or not entry.unlocked then return end
    self.detailTitle:SetText(entry.name)
    self.detailIcon:SetText(entry.iconText)
    self.detailDesc:SetText(entry.desc)
    self.detailMeta:SetText(entry.meta)
    self.detailMask:SetActive(true)
end

function PangMenCodexView:OnDetailMaskClick()
    self.detailMask:SetActive(false)
end

function PangMenCodexView:OnBackClick()
    self.ctrl:Close()
end

return PangMenCodexView
