--[[
-- [INPUT]: 依赖 UIBaseView/UIBaseComponent/UIButton/UITextMeshProUGUI/UIImage、PangMenLobbyModel、PangMenGame
-- [OUTPUT]: 绑定 PangMenLobby 预制体：顶栏/头像与立绘切换、右上灵石、职业竖标、右侧导航、底部职业栏、开始/黄粱/头像弹窗
-- [POS]: 大厅视图层，对应 H5 src/ui/lobby.js 的 DOM 刷新与弹窗交互
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"
local PangMenLobbyModel = require "UI.PangMen.Lobby.PangMenLobbyModel"

local PangMenLobbyView = BaseClass("PangMenLobbyView", UIBaseView)
local base = UIBaseView

local SLOT_BG = CS.UnityEngine.Color(28 / 255, 33 / 255, 38 / 255, 0.92)
local SLOT_BG_DIM = CS.UnityEngine.Color(28 / 255, 33 / 255, 38 / 255, 0.55)
local ACTIVE_BG = CS.UnityEngine.Color(43 / 255, 37 / 255, 26 / 255, 0.96)
local LINE = CS.UnityEngine.Color(42 / 255, 49 / 255, 56 / 255, 1)
local LINE_DIM = CS.UnityEngine.Color(42 / 255, 49 / 255, 56 / 255, 0.6)
local GOLD = CS.UnityEngine.Color(200 / 255, 169 / 255, 100 / 255, 1)
local GOLD2 = CS.UnityEngine.Color(232 / 255, 207 / 255, 150 / 255, 1)
local TEXT_COLOR = CS.UnityEngine.Color(217 / 255, 212 / 255, 200 / 255, 1)
local MUTED = CS.UnityEngine.Color(139 / 255, 143 / 255, 147 / 255, 1)
local DAO_COLOR = CS.UnityEngine.Color(179 / 255, 163 / 255, 124 / 255, 1)

local SLOT_COUNT = 5
local AVATAR_OPTION_COUNT = 21
local HUANG_ROW_COUNT = 4

function PangMenLobbyView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function PangMenLobbyView:ComponentDefine()
    self.nameText = self:AddComponent(UITextMeshProUGUI, "Header/NameText")
    self.realmText = self:AddComponent(UITextMeshProUGUI, "Header/RealmText")
    self.daoText = self:AddComponent(UITextMeshProUGUI, "Header/DaoText")
    self.lingNum = self:AddComponent(UITextMeshProUGUI, "Header/LingBtn/LingNum")
    self.jobSideText = self:AddComponent(UITextMeshProUGUI, "Main/JobSide/JobSideText")

    self.avatarBtn = self:AddComponent(UIButton, "Header/AvatarBtn")
    self.avatarBtn:SetOnClick(BindCallback(self, self.OnAvatarClick))
    self.lingBtn = self:AddComponent(UIButton, "Header/LingBtn")
    self.lingBtn:SetOnClick(BindCallback(self, self.OnBagClick))

    self.avatarImages = {}
    self.portraitImages = {}
    for i = 0, 9 do
        self.avatarImages[i] = self:AddComponent(UIImage, "Header/AvatarBtn/AvatarStack/realm_" .. i)
        self.portraitImages[i] = self:AddComponent(UIImage, "Main/Portrait/realm_" .. i)
    end
    self.avatarGu = self:AddComponent(UIBaseComponent, "Header/AvatarBtn/AvatarStack/Gu")
    self.avatarGlyph = self:AddComponent(UIBaseComponent, "Header/AvatarBtn/AvatarStack/Glyph")
    self.avatarDefault = self:AddComponent(UIBaseComponent, "Header/AvatarBtn/AvatarStack/Default")
    self.portraitGu = self:AddComponent(UIImage, "Main/Portrait/Gu")
    self.portraitDefault = self:AddComponent(UIImage, "Main/Portrait/Default")

    self.navBtns = {}
    self.navBtns.settings = self:AddComponent(UIButton, "Main/Nav/SettingsBtn")
    self.navBtns.shop = self:AddComponent(UIButton, "Main/Nav/ShopBtn")
    self.navBtns.codex = self:AddComponent(UIButton, "Main/Nav/CodexBtn")
    self.navBtns.master = self:AddComponent(UIButton, "Main/Nav/MasterBtn")
    self.navBtns.idle = self:AddComponent(UIButton, "Main/Nav/IdleBtn")
    self.navBtns.bag = self:AddComponent(UIButton, "Main/Nav/BagBtn")
    self.navBtns.settings:SetOnClick(BindCallback(self, self.OnSettingsClick))
    self.navBtns.shop:SetOnClick(BindCallback(self, self.OnMarketClick))
    self.navBtns.codex:SetOnClick(BindCallback(self, self.OnCodexClick))
    self.navBtns.master:SetOnClick(BindCallback(self, self.OnMasterClick))
    self.navBtns.idle:SetOnClick(BindCallback(self, self.OnIdleClick))
    self.navBtns.bag:SetOnClick(BindCallback(self, self.OnBagClick))

    self.startBtn = self:AddComponent(UIButton, "StartBtn")
    self.startBtn:SetOnClick(BindCallback(self, self.OnStartClick))

    self.toast = self:AddComponent(UIBaseComponent, "Toast")
    self.toastText = self:AddComponent(UITextMeshProUGUI, "Toast/ToastText")

    self.jobBtns = {}
    self.jobFills = {}
    self.jobBorders = {}
    self.jobNameTexts = {}
    self.jobLvTexts = {}
    self.jobQTexts = {}
    for i = 0, SLOT_COUNT - 1 do
        local path = "JobBar/Job" .. i
        local index = i + 1
        self.jobBtns[index] = self:AddComponent(UIButton, path)
        self.jobFills[index] = self:AddComponent(UIImage, path)
        self.jobBorders[index] = self:AddComponent(UIImage, path .. "/Border")
        self.jobNameTexts[index] = self:AddComponent(UITextMeshProUGUI, path .. "/NameText")
        self.jobLvTexts[index] = self:AddComponent(UITextMeshProUGUI, path .. "/LvText")
        self.jobQTexts[index] = self:AddComponent(UITextMeshProUGUI, path .. "/QText")
        self.jobBtns[index]:SetOnClick(BindCallback(self, function() self:OnJobClick(index) end))
    end

    self.startModal = self:AddComponent(UIBaseComponent, "StartModal")
    self.startBox = self:AddComponent(UIBaseComponent, "StartModal/Box")
    self.startTitle = self:AddComponent(UITextMeshProUGUI, "StartModal/Box/TitleText")
    self.startCloseBtn = self:AddComponent(UIButton, "StartModal/Box/CloseBtn")
    self.startScrim = self:AddComponent(UIButton, "StartModal/Scrim")
    self.breakBtn = self:AddComponent(UIButton, "StartModal/Box/BreakBtn")
    self.breakSub = self:AddComponent(UITextMeshProUGUI, "StartModal/Box/BreakBtn/ModeSub")
    self.breakHint = self:AddComponent(UITextMeshProUGUI, "StartModal/Box/BreakHint")
    self.huangBtn = self:AddComponent(UIButton, "StartModal/Box/HuangBtn")
    self.startCloseBtn:SetOnClick(BindCallback(self, self.CloseModals))
    self.startScrim:SetOnClick(BindCallback(self, self.CloseModals))
    self.breakBtn:SetOnClick(BindCallback(self, self.OnBreakClick))
    self.huangBtn:SetOnClick(BindCallback(self, self.OnHuangClick))

    self.huangModal = self:AddComponent(UIBaseComponent, "HuangModal")
    self.huangBox = self:AddComponent(UIBaseComponent, "HuangModal/Box")
    self.huangCloseBtn = self:AddComponent(UIButton, "HuangModal/Box/CloseBtn")
    self.huangScrim = self:AddComponent(UIButton, "HuangModal/Scrim")
    self.huangCloseBtn:SetOnClick(BindCallback(self, self.CloseModals))
    self.huangScrim:SetOnClick(BindCallback(self, self.CloseModals))
    self.huangRowBtns = {}
    self.huangRowNames = {}
    self.huangRowSubs = {}
    for i = 1, HUANG_ROW_COUNT do
        local path = "HuangModal/Box/Row" .. (i - 1)
        self.huangRowBtns[i] = self:AddComponent(UIButton, path)
        self.huangRowNames[i] = self:AddComponent(UITextMeshProUGUI, path .. "/NameText")
        self.huangRowSubs[i] = self:AddComponent(UITextMeshProUGUI, path .. "/SubText")
        self.huangRowBtns[i]:SetOnClick(BindCallback(self, function() self:OnHuangRowClick(i) end))
    end

    self.avatarModal = self:AddComponent(UIBaseComponent, "AvatarModal")
    self.avatarCloseBtn = self:AddComponent(UIButton, "AvatarModal/Box/CloseBtn")
    self.avatarScrim = self:AddComponent(UIButton, "AvatarModal/Scrim")
    self.avatarCloseBtn:SetOnClick(BindCallback(self, self.CloseModals))
    self.avatarScrim:SetOnClick(BindCallback(self, self.CloseModals))
    self.avatarOptBtns = {}
    self.avatarOptFills = {}
    self.avatarOptBorders = {}
    self.avatarOptNames = {}
    for i = 1, AVATAR_OPTION_COUNT do
        local path = "AvatarModal/Box/AvatarOpt" .. (i - 1)
        self.avatarOptBtns[i] = self:AddComponent(UIButton, path)
        self.avatarOptFills[i] = self:AddComponent(UIImage, path)
        self.avatarOptBorders[i] = self:AddComponent(UIImage, path .. "/Border")
        self.avatarOptNames[i] = self:AddComponent(UITextMeshProUGUI, path .. "/NameText")
        self.avatarOptBtns[i]:SetOnClick(BindCallback(self, function() self:OnAvatarOptionClick(i) end))
    end
end

function PangMenLobbyView:DataDefine()
    self.unsub = nil
    self.snap = nil
    self.toastTimer = 0
end

-- H5 .toast：底部 96px 居中，1.6s 后淡出；不走 UICommonMessageBar（其 prefab 与旧代码节点不一致）
function PangMenLobbyView:ShowToast(text)
    self.toastText:SetText(text)
    self.toast:SetActive(true)
    self.toastTimer = 1.6
end

function PangMenLobbyView:Update()
    if self.toastTimer > 0 then
        local dt = 0.016
        if CS and CS.UnityEngine and CS.UnityEngine.Time then
            dt = CS.UnityEngine.Time.deltaTime
        end
        if dt > 0.1 then dt = 0.1 end
        self.toastTimer = self.toastTimer - dt
        if self.toastTimer <= 0 then
            self.toastTimer = 0
            self.toast:SetActive(false)
        end
    end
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
    self.toastTimer = 0
    if self.toast then self.toast:SetActive(false) end
    self:CloseModals()
    base.OnDisable(self)
end

function PangMenLobbyView:SetActive(component, active)
    if component then component:SetActive(active) end
end

function PangMenLobbyView:ShowAvatar(realm, hasArt, isShifo, hasJob)
    for i = 0, 9 do
        self.avatarImages[i]:SetActive(isShifo and realm == i)
    end
    self.avatarDefault:SetActive(hasArt and not isShifo)
    self.avatarGu:SetActive(not hasArt and hasJob)
    self.avatarGlyph:SetActive(not hasArt and not hasJob)
end

function PangMenLobbyView:ShowPortrait(realm, hasArt, isShifo)
    for i = 0, 9 do
        self.portraitImages[i]:SetActive(isShifo and realm == i)
    end
    self.portraitDefault:SetActive(hasArt and not isShifo)
    self.portraitGu:SetActive(not hasArt)
end

function PangMenLobbyView:RefreshView()
    local game = PangMenGame:GetInstance()
    local snap = PangMenLobbyModel.snapshot(game.cfg, game.profile, game.idle)
    self.snap = snap

    self.nameText:SetText(snap.name)
    self.realmText:SetText(snap.realmText)
    self.daoText:SetText(snap.daoText)
    self.daoText:SetColor(snap.daoFull and GOLD2 or DAO_COLOR)
    self.lingNum:SetText(snap.lingText)
    self.jobSideText:SetText(snap.jobSide)

    self:ShowAvatar(snap.avatarRealm, snap.avatarHasArt, snap.avatarIsShifo, snap.hasJob)
    self:ShowPortrait(snap.portraitRealm, snap.portraitHasArt, snap.portraitIsShifo)

    for i = 1, SLOT_COUNT do
        local slot = snap.slots[i]
        local btn = self.jobBtns[i]
        if not slot or slot.empty then
            btn:SetInteractable(false)
            self.jobFills[i]:SetColor(SLOT_BG_DIM)
            self.jobBorders[i]:SetColor(LINE_DIM)
            self.jobNameTexts[i]:SetActive(false)
            self.jobLvTexts[i]:SetActive(false)
            self.jobQTexts[i]:SetActive(true)
            self.jobQTexts[i]:SetText('?')
            self.jobQTexts[i].rectTransform.anchoredPosition = CS.UnityEngine.Vector2(0, 0)
        elseif not slot.unlocked then
            btn:SetInteractable(true)
            self.jobFills[i]:SetColor(SLOT_BG_DIM)
            self.jobBorders[i]:SetColor(LINE_DIM)
            self.jobNameTexts[i]:SetActive(false)
            self.jobLvTexts[i]:SetActive(true)
            self.jobLvTexts[i]:SetText('未解锁')
            self.jobQTexts[i]:SetActive(true)
            self.jobQTexts[i]:SetText('?')
            -- H5：锁定态竖排「?」在上、「未解锁」在下
            self.jobQTexts[i].rectTransform.anchoredPosition = CS.UnityEngine.Vector2(0, 11.6)
        else
            btn:SetInteractable(true)
            self.jobFills[i]:SetColor(slot.active and ACTIVE_BG or SLOT_BG)
            self.jobBorders[i]:SetColor(slot.active and GOLD or LINE)
            self.jobNameTexts[i]:SetActive(true)
            self.jobNameTexts[i]:SetText(slot.name)
            self.jobNameTexts[i]:SetColor(slot.active and GOLD2 or TEXT_COLOR)
            self.jobLvTexts[i]:SetActive(true)
            self.jobLvTexts[i]:SetText(slot.lvText)
            self.jobQTexts[i]:SetActive(false)
        end
    end

    -- 开始游戏弹窗常驻刷新，打开时即最新；高度随「境界突破/道行提示」是否出现而收缩（H5 内容自适应）
    self.startTitle:SetText('开始游戏')
    self:LayoutStartModal(snap)
    self.huangBtn:SetInteractable(snap.hasJob)

    for i = 1, HUANG_ROW_COUNT do
        local row = snap.huangRows[i]
        self:SetActive(self.huangRowBtns[i], row ~= nil)
        if row then
            self.huangRowNames[i]:SetText(row.name)
            self.huangRowSubs[i]:SetText(row.sub)
        end
    end
    self:LayoutHuangModal(snap)

    for i = 1, AVATAR_OPTION_COUNT do
        local option = snap.avatarOptions[i]
        self:SetActive(self.avatarOptBtns[i], option ~= nil)
        if option then
            self.avatarOptNames[i]:SetText(option.label)
            local active = option.key == snap.avatarKey
            self.avatarOptFills[i]:SetColor(active and ACTIVE_BG or SLOT_BG)
            self.avatarOptBorders[i]:SetColor(active and GOLD or LINE)
            self.avatarOptNames[i]:SetColor(active and GOLD2 or MUTED)
        end
    end
end

-- H5 居中弹窗几何（750 设计宽）：头部 71.25 + 上内边距 18.75，按钮 133，间距 15.6，下内边距 25
local CENTER_BODY_TOP = 90
local MODE_BTN_HEIGHT = 133
local MODE_GAP = 15.6
local HINT_HEIGHT = 60
local BODY_BOTTOM = 25
local ROW_HEIGHT = 120
local CENTER_BOX_WIDTH = 500

function PangMenLobbyView:LayoutStartModal(snap)
    local top = CENTER_BODY_TOP
    local huangY
    if snap.breakMode.show then
        self:SetActive(self.breakBtn, true)
        self.breakSub:SetText(snap.breakMode.sub)
        self.breakBtn.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(0, -top)
        huangY = top + MODE_BTN_HEIGHT + MODE_GAP
        self:SetActive(self.breakHint, false)
    elseif snap.breakHint.show then
        self:SetActive(self.breakBtn, false)
        self:SetActive(self.breakHint, true)
        self.breakHint:SetText(snap.breakHint.text)
        self.breakHint.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(0, -top)
        huangY = top + HINT_HEIGHT + MODE_GAP
    else
        self:SetActive(self.breakBtn, false)
        self:SetActive(self.breakHint, false)
        huangY = top
    end
    self.huangBtn.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(0, -huangY)
    local height = huangY + MODE_BTN_HEIGHT + BODY_BOTTOM
    self.startBox.rectTransform.sizeDelta = CS.UnityEngine.Vector2(CENTER_BOX_WIDTH, height)
end

function PangMenLobbyView:LayoutHuangModal(snap)
    local count = 0
    for i = 1, HUANG_ROW_COUNT do
        if snap.huangRows[i] then count = count + 1 end
    end
    local gapCount = count > 1 and (count - 1) or 0
    local height = CENTER_BODY_TOP + count * ROW_HEIGHT + gapCount * MODE_GAP + BODY_BOTTOM
    self.huangBox.rectTransform.sizeDelta = CS.UnityEngine.Vector2(CENTER_BOX_WIDTH, height)
end

function PangMenLobbyView:OpenModal(modal)    self.startModal:SetActive(false)
    self.huangModal:SetActive(false)
    self.avatarModal:SetActive(false)
    modal:SetActive(true)
end

function PangMenLobbyView:CloseModals()
    self.startModal:SetActive(false)
    self.huangModal:SetActive(false)
    self.avatarModal:SetActive(false)
end

function PangMenLobbyView:OnStartClick()
    self:RefreshView()
    self:OpenModal(self.startModal)
end

function PangMenLobbyView:OnBreakClick()
    local snap = self.snap
    if not snap or not snap.breakMode.show then return end
    local levelId = snap.breakMode.levelId
    self:CloseModals()
    self.ctrl:StartLevel(levelId)
end

function PangMenLobbyView:OnHuangClick()
    if not self.snap or not self.snap.hasJob then return end
    self:OpenModal(self.huangModal)
end

function PangMenLobbyView:OnHuangRowClick(index)
    local snap = self.snap
    local row = snap and snap.huangRows[index]
    if not row then return end
    self:CloseModals()
    self.ctrl:StartLevel(row.levelId)
end

function PangMenLobbyView:OnJobClick(index)
    local snap = self.snap
    local slot = snap and snap.slots[index]
    if not slot then return end
    if slot.empty then
        self:ShowToast('尚未开放')
        return
    end
    if not slot.unlocked then
        self:ShowToast(slot.lockedTip or '尚未解锁该职业')
        return
    end
    if slot.active then
        self:ShowToast('当前出战职业')
        return
    end
    local res = self.ctrl:SetCurrentJob(slot.jobId)
    if res and res.ok then
        self:ShowToast('出战职业：' .. slot.name)
    else
        self:ShowToast((res and res.reason) or '切换失败')
    end
end

function PangMenLobbyView:OnAvatarClick()
    self:RefreshView()
    self:OpenModal(self.avatarModal)
end

function PangMenLobbyView:OnAvatarOptionClick(index)
    local snap = self.snap
    local option = snap and snap.avatarOptions[index]
    if not option then return end
    self.ctrl:SetAvatarKey(option.key)
    self:CloseModals()
    self:ShowToast('头像：' .. option.label)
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
