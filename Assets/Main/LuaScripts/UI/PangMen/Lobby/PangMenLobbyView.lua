--[[
-- [INPUT]: 依赖 UIBaseView/UIButton/UITextMeshProUGUIEx、PangMenLobbyModel、PangMenGame
-- [OUTPUT]: 绑定 PangMenLobby 预制体节点并刷新大厅文本/按钮状态
-- [POS]: 大厅视图层，对应 H5 lobby.js 的 refresh 展示部分
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"
local PangMenLobbyModel = require "UI.PangMen.Lobby.PangMenLobbyModel"

local PangMenLobbyView = BaseClass("PangMenLobbyView", UIBaseView)
local base = UIBaseView

function PangMenLobbyView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function PangMenLobbyView:ComponentDefine()
    self.nameText = self:AddComponent(UITextMeshProUGUIEx, "Header/NameText")
    self.realmText = self:AddComponent(UITextMeshProUGUIEx, "Header/RealmText")
    self.daoText = self:AddComponent(UITextMeshProUGUIEx, "Header/DaoText")
    self.lingShiText = self:AddComponent(UITextMeshProUGUIEx, "Header/LingShiText")
    self.jobText = self:AddComponent(UITextMeshProUGUIEx, "Header/JobText")
    self.titleText = self:AddComponent(UITextMeshProUGUIEx, "TitleText")
    self.subTitleText = self:AddComponent(UITextMeshProUGUIEx, "SubTitleText")
    self.avatarText = self:AddComponent(UITextMeshProUGUIEx, "Avatar/AvatarText")
    self.idleStatusText = self:AddComponent(UITextMeshProUGUIEx, "IdleStatusText")
    self.tipText = self:AddComponent(UITextMeshProUGUIEx, "TipText")

    self.startBtn = self:AddComponent(UIButton, "StartBtn")
    self.marketBtn = self:AddComponent(UIButton, "MarketBtn")
    self.bagBtn = self:AddComponent(UIButton, "BagBtn")
    self.codexBtn = self:AddComponent(UIButton, "CodexBtn")
    self.idleBtn = self:AddComponent(UIButton, "IdleBtn")
    self.masterBtn = self:AddComponent(UIButton, "MasterBtn")
    self.settingsBtn = self:AddComponent(UIButton, "SettingsBtn")

    self.startBtn:SetOnClick(BindCallback(self, self.OnStartClick))
    self.marketBtn:SetOnClick(BindCallback(self, self.OnMarketClick))
    self.bagBtn:SetOnClick(BindCallback(self, self.OnBagClick))
    self.codexBtn:SetOnClick(BindCallback(self, self.OnCodexClick))
    self.idleBtn:SetOnClick(BindCallback(self, self.OnIdleClick))
    self.masterBtn:SetOnClick(BindCallback(self, self.OnMasterClick))
    self.settingsBtn:SetOnClick(BindCallback(self, self.OnSettingsClick))
end

function PangMenLobbyView:DataDefine()
    self.unsub = nil
end

function PangMenLobbyView:OnEnable()
    base.OnEnable(self)
    if not self.unsub then
        local profile = self.ctrl:GetProfile()
        if profile then
            self.unsub = profile:on('change', BindCallback(self, self.RefreshView))
        end
    end
    self:RefreshView()
end

function PangMenLobbyView:OnDisable()
    if self.unsub then
        self.unsub()
        self.unsub = nil
    end
    base.OnDisable(self)
end

function PangMenLobbyView:RefreshView()
    local game = PangMenGame:GetInstance()
    local snap = PangMenLobbyModel.snapshot(game.cfg, game.profile, game.idle)
    if self.nameText then self.nameText:SetText(snap.name) end
    if self.realmText then self.realmText:SetText(snap.realmText) end
    if self.daoText then self.daoText:SetText(snap.daoText) end
    if self.lingShiText then self.lingShiText:SetText(snap.lingShiText) end
    if self.jobText then self.jobText:SetText(snap.jobText) end
    if self.subTitleText then self.subTitleText:SetText("大道三千，旁门亦可登仙") end
    if self.avatarText then self.avatarText:SetText("道") end
    if self.idleStatusText then self.idleStatusText:SetText(snap.idleText) end
    if self.tipText then self.tipText:SetText(snap.startTip) end
    if self.startBtn then self.startBtn:SetInteractable(snap.canStart) end
end

function PangMenLobbyView:OnStartClick()
    self.ctrl:OpenLevels()
end

function PangMenLobbyView:OnMarketClick()
    self.ctrl:OpenMarket()
end

function PangMenLobbyView:OnBagClick()
    self.ctrl:OpenBag()
end

function PangMenLobbyView:OnCodexClick()
    self.ctrl:OpenCodex()
end

function PangMenLobbyView:OnIdleClick()
    self.ctrl:OpenIdle()
end

function PangMenLobbyView:OnMasterClick()
    self.ctrl:OpenMaster()
end

function PangMenLobbyView:OnSettingsClick()
    self.ctrl:OpenSettings()
end

function PangMenLobbyView:OnDestroy()
    if self.unsub then
        self.unsub()
        self.unsub = nil
    end
    base.OnDestroy(self)
end

return PangMenLobbyView
