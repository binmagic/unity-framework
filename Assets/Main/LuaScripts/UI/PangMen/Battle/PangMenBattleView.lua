--[[
-- [INPUT]: 依赖 UIBaseView/UIButton/UITextMeshProUGUI/UIEventTrigger/UIBaseComponent、PangMenBattleModel、PangMenGame
-- [OUTPUT]: 驱动 PangMenBattle 固定步长更新，渲染地图/实体/HUD，处理摇杆、建造升级、修门、倍速、镜头与结算、Toast（支持指定时长）
-- [POS]: P3 战斗视图层，对应 H5 ui/battleView.js 的 Canvas 表现、输入与弹窗
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"
local PangMenBattleModel = require "UI.PangMen.Battle.PangMenBattleModel"

local PangMenBattleView = BaseClass("PangMenBattleView", UIBaseView)
local base = UIBaseView

local SPEEDS = { 1, 2, 4 }
local DEFAULT_VIEW_TILES = 8
local MIN_VIEW_TILES = 4
local MAX_VIEW_TILES = 24
local VIEW_STEP = 1.25
local JOY_RADIUS = 110
local JOY_DEADZONE = 0.18
local TOAST_SECONDS = 1.8

local BUILD_TABS_H = 56.25
local BUILD_ROW_H = 176
local BUILD_ROW_GAP = 12.5
local BUILD_BASE_H = 193.6
local BUILD_TAB_GAP = 9.375
local BUILD_TAB_TOTAL_W = 706.25
local RESULT_BOX_W = 656
local RESULT_PAD = 28.125
local RESULT_TOP = 34.375
local RESULT_GAP = 18.75
local RESULT_INNER_W = RESULT_BOX_W - RESULT_PAD * 2

local function colorOf(hex)
    local r = math.floor(hex / 65536) % 256
    local g = math.floor(hex / 256) % 256
    local b = hex % 256
    return CS.UnityEngine.Color(r / 255, g / 255, b / 255, 1)
end

--- 估算文本换行后的行数（CJK 按 1 字宽；英文略保守）。
local function textLines(text, width, fontSize)
    local perLine = math.max(1, math.floor(width / (fontSize * 1.05)))
    local total = 0
    local s = tostring(text or '')
    for line in (s .. '\n'):gmatch('(.-)\n') do
        local n = utf8.len(line) or #line
        total = total + math.max(1, math.ceil(n / perLine))
    end
    return math.max(1, total)
end

function PangMenBattleView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function PangMenBattleView:ComponentDefine()
    self.boardNode = self.transform:Find("Board")
    if self.boardNode then
        local renderer = self.boardNode:GetComponent(typeof(CS.PangMenBattleBoard))
        if renderer and not IsNull(renderer) then
            self.boardRenderer = renderer
        end
    end
    self.boardTrigger = self:AddComponent(UIEventTrigger, "Board")
    self.joyTrigger = self:AddComponent(UIEventTrigger, "JoystickArea")
    self.joyHandle = self:AddComponent(UIBaseComponent, "JoystickArea/JoystickHandle")

    self.timerText = self:AddComponent(UITextMeshProUGUI, "Hud/TimerText")
    self.phaseText = self:AddComponent(UITextMeshProUGUI, "Hud/PhaseText")
    self.lingText = self:AddComponent(UITextMeshProUGUI, "Hud/LingText")
    self.shenText = self:AddComponent(UITextMeshProUGUI, "Hud/ShenText")
    self.roomText = self:AddComponent(UITextMeshProUGUI, "Hud/RoomText")
    self.detailText = self:AddComponent(UITextMeshProUGUI, "Hud/DetailText")
    self.toastText = self:AddComponent(UITextMeshProUGUI, "Hud/ToastText")

    self.quitBtn = self:AddComponent(UIButton, "Hud/QuitBtn")
    self.speedBtn = self:AddComponent(UIButton, "Hud/SpeedBtn")
    self.speedLabel = self:AddComponent(UITextMeshProUGUI, "Hud/SpeedBtn/Text")
    self.repairBtn = self:AddComponent(UIButton, "RepairBtn")
    self.repairLabel = self:AddComponent(UITextMeshProUGUI, "RepairBtn/Text")
    self.zoomInBtn = self:AddComponent(UIButton, "ZoomInBtn")
    self.zoomOutBtn = self:AddComponent(UIButton, "ZoomOutBtn")
    self.centerBtn = self:AddComponent(UIButton, "CenterBtn")

    self.buildPanel = self:AddComponent(UIBaseComponent, "BuildPanel")
    self.buildSheet = self:AddComponent(UIBaseComponent, "BuildPanel/Sheet")
    self.buildCloseBtn = self:AddComponent(UIButton, "BuildPanel/Sheet/BuildCloseBtn")
    self.buildTabBtns = {}
    self.buildTabLabels = {}
    self.buildRowNodes = {}
    self.buildBtns = {}
    self.buildNames = {}
    self.buildDescs = {}
    self.buildCosts = {}
    self.buildReasons = {}
    for i = 1, 4 do
        local tabPrefix = string.format("BuildPanel/Sheet/Tab%dBtn", i)
        self.buildTabBtns[i] = self:AddComponent(UIButton, tabPrefix)
        self.buildTabLabels[i] = self:AddComponent(UITextMeshProUGUI, tabPrefix .. "/Text")
        local rowPrefix = string.format("BuildPanel/Sheet/Row%d", i)
        local rowText = string.format("/Row%d", i)
        self.buildRowNodes[i] = self:AddComponent(UIBaseComponent, rowPrefix)
        self.buildNames[i] = self:AddComponent(UITextMeshProUGUI, rowPrefix .. rowText .. "Name")
        self.buildDescs[i] = self:AddComponent(UITextMeshProUGUI, rowPrefix .. rowText .. "Desc")
        self.buildCosts[i] = self:AddComponent(UITextMeshProUGUI, rowPrefix .. rowText .. "Cost")
        self.buildReasons[i] = self:AddComponent(UITextMeshProUGUI, rowPrefix .. rowText .. "Reason")
        self.buildBtns[i] = self:AddComponent(UIButton, rowPrefix .. rowText .. "BuildBtn")
    end

    self.upgradePanel = self:AddComponent(UIBaseComponent, "UpgradePanel")
    self.upgradeName = self:AddComponent(UITextMeshProUGUI, "UpgradePanel/Sheet/UpgradeName")
    self.upgradeCurrent = self:AddComponent(UITextMeshProUGUI, "UpgradePanel/Sheet/UpgradeCurrent")
    self.upgradeNext = self:AddComponent(UITextMeshProUGUI, "UpgradePanel/Sheet/UpgradeNext")
    self.upgradeCost = self:AddComponent(UITextMeshProUGUI, "UpgradePanel/Sheet/UpgradeCost")
    self.upgradeReason = self:AddComponent(UITextMeshProUGUI, "UpgradePanel/Sheet/UpgradeReason")
    self.upgradeBtn = self:AddComponent(UIButton, "UpgradePanel/Sheet/UpgradeBtn")
    self.upgradeLabel = self:AddComponent(UITextMeshProUGUI, "UpgradePanel/Sheet/UpgradeBtn/Text")
    self.upgradeCloseBtn = self:AddComponent(UIButton, "UpgradePanel/Sheet/UpgradeCloseBtn")

    self.resultPanel = self:AddComponent(UIBaseComponent, "ResultPanel")
    self.resultBox = self:AddComponent(UIBaseComponent, "ResultPanel/Box")
    self.resultTitle = self:AddComponent(UITextMeshProUGUI, "ResultPanel/Box/ResultTitle")
    self.resultReward = self:AddComponent(UITextMeshProUGUI, "ResultPanel/Box/ResultReward")
    self.resultNotes = self:AddComponent(UITextMeshProUGUI, "ResultPanel/Box/ResultNotes")
    self.resultLootTitle = self:AddComponent(UITextMeshProUGUI, "ResultPanel/Box/ResultLootTitle")
    self.resultLootHint = self:AddComponent(UITextMeshProUGUI, "ResultPanel/Box/ResultLootHint")
    self.resultLootText = self:AddComponent(UITextMeshProUGUI, "ResultPanel/Box/ResultLootText")
    self.lobbyBtn = self:AddComponent(UIButton, "ResultPanel/Box/LobbyBtn")
    self.lobbyLabel = self:AddComponent(UITextMeshProUGUI, "ResultPanel/Box/LobbyBtn/Text")

    self.quitBtn:SetOnClick(BindCallback(self, self.OnQuitClick))
    self.speedBtn:SetOnClick(BindCallback(self, self.OnSpeedClick))
    self.repairBtn:SetOnClick(BindCallback(self, self.OnRepairClick))
    self.zoomInBtn:SetOnClick(BindCallback(self, self.OnZoomInClick))
    self.zoomOutBtn:SetOnClick(BindCallback(self, self.OnZoomOutClick))
    self.centerBtn:SetOnClick(BindCallback(self, self.OnCenterClick))
    self.buildCloseBtn:SetOnClick(BindCallback(self, self.OnBuildCloseClick))
    self.upgradeBtn:SetOnClick(BindCallback(self, self.OnUpgradeClick))
    self.upgradeCloseBtn:SetOnClick(BindCallback(self, self.OnUpgradeCloseClick))
    self.lobbyBtn:SetOnClick(BindCallback(self, self.OnLobbyClick))
    for i = 1, 4 do
        self.buildBtns[i]:SetOnClick(BindCallback(self, self.OnBuildClick, i))
        self.buildTabBtns[i]:SetOnClick(BindCallback(self, self.OnBuildTabClick, i))
    end

    self.boardTrigger:OnPointerClick(BindCallback(self, self.OnBoardClick))
    self.joyTrigger:OnPointerDown(BindCallback(self, self.OnJoyDown))
    self.joyTrigger:OnDrag(BindCallback(self, self.OnJoyDrag))
    self.joyTrigger:OnPointerUp(BindCallback(self, self.OnJoyUp))
    self.joyTrigger:OnEndDrag(BindCallback(self, self.OnJoyUp))
end

function PangMenBattleView:DataDefine()
    self.battle = nil
    self.levelId = nil
    self.settled = false
    self.speedIndex = 1
    self.speed = SPEEDS[1]
    self.viewTiles = DEFAULT_VIEW_TILES
    self.joyActive = false
    self.joyStartX = nil
    self.joyStartY = nil
    self.steerX = 0
    self.steerY = 0
    self.hudTimer = 0
    self.toastLeft = 0
    self.buildRows = {}
    self.buildCell = nil
    self.selectedBuilding = nil
    self.buildTabs = nil
    self.buildTab = nil
    self.resultCountdown = nil
    self.battleUnsubs = {}
    self.colorTabBg = colorOf(0x1c2126)
    self.colorTabActiveBg = colorOf(0x2b251a)
    self.colorLine = colorOf(0x2a3138)
    self.colorGold = colorOf(0xc8a964)
    self.colorGold2 = colorOf(0xe8cf96)
    self.colorText = colorOf(0xd9d4c8)
    self.colorLack = colorOf(0xe08a80)
    self.colorRed = colorOf(0xc0554d)
end

function PangMenBattleView:OnEnable()
    base.OnEnable(self)
    self.levelId = self:GetUserData()
    self:UnsubscribeBattle()
    self.battle = self.ctrl:CreateBattle(self.levelId)
    self.settled = false
    self.speedIndex = 1
    self.speed = SPEEDS[1]
    self.viewTiles = DEFAULT_VIEW_TILES
    self.joyActive = false
    self.joyStartX = nil
    self.joyStartY = nil
    self.steerX = 0
    self.steerY = 0
    self.hudTimer = 0
    self.toastLeft = 0
    self.resultCountdown = nil
    self:ClosePanels()
    self.resultPanel:SetActive(false)
    self.toastText:SetText('')
    self:MoveJoyHandle(0, 0)
    self.speedLabel:SetText('×' .. tostring(self.speed))

    if not self.battle then
        self:Toast('关卡不存在')
        return
    end

    local grid, rows, cols = PangMenBattleModel.gridString(self.battle)
    if self.boardRenderer then
        self.boardRenderer:SetGrid(grid, rows, cols)
    end
    self:RefreshHud()
    self:RefreshBoard()

    local game = PangMenGame:GetInstance()
    if game.guide then
        game.guide:newSession()
        game.guide:sayPlot('Second_1')
    end
    self:SubscribeBattle()
end

function PangMenBattleView:Update()
    if not self.battle then return end
    local dt = 0.016
    if CS and CS.UnityEngine and CS.UnityEngine.Time then
        dt = CS.UnityEngine.Time.deltaTime
    end
    if dt > 0.1 then dt = 0.1 end

    if self.battle.phase ~= 'over' then
        self.battle:advance(dt * (self.speed or 1))
    end

    self.hudTimer = self.hudTimer - dt
    if self.hudTimer <= 0 then
        self.hudTimer = 0.1
        self:RefreshHud()
    end

    self:RefreshBoard()

    if self.battle.phase == 'over' and not self.settled then
        self.settled = true
        self:ResetJoystick()
        local result = self.ctrl:Settle(self.battle)
        self:ShowResult(result)
    end

    if self.toastLeft > 0 then
        self.toastLeft = math.max(0, self.toastLeft - dt)
        if self.toastLeft <= 0 then
            self.toastText:SetText('')
        end
    end

    if self.resultCountdown then
        self.resultCountdown = self.resultCountdown - dt
        local left = math.max(0, math.ceil(self.resultCountdown))
        self.lobbyLabel:SetText(left > 0 and ('返回大厅（' .. left .. '）') or '返回大厅')
        if left <= 0 then
            self.resultCountdown = nil
            self.ctrl:Exit()
        end
    end
end

function PangMenBattleView:OnDisable()
    self:UnsubscribeBattle()
    self:ResetJoystick()
    base.OnDisable(self)
end

function PangMenBattleView:OnDestroy()
    self:UnsubscribeBattle()
    if self.battle then
        -- 走 BaseClass 共享的 Delete（类的 __delete 是 raw 字段，实例上取不到）
        self.battle:Delete()
        self.battle = nil
    end
    base.OnDestroy(self)
end

function PangMenBattleView:RefreshHud()
    if not self.battle then return end
    local game = PangMenGame:GetInstance()
    local snap = PangMenBattleModel.hud(self.battle, game.cfg)
    self.timerText:SetText(snap.timerText)
    self.phaseText:SetText(snap.phaseText or '')
    self.lingText:SetText(snap.lingText)
    self.shenText:SetText(snap.shenText)
    self.roomText:SetText(snap.roomText)
    self.detailText:SetText(snap.detailText or '')
    self.repairBtn:SetActive(snap.repairVisible)
    if snap.repairVisible then
        self.repairBtn:SetInteractable(snap.repairReady)
        self.repairLabel:SetText(snap.repairText)
    end
    if self.buildPanel.activeSelf then self:RefreshBuildPanel() end
    if self.upgradePanel.activeSelf then self:RefreshUpgradePanel() end
end

function PangMenBattleView:RefreshBoard()
    if not self.battle or not self.boardRenderer then return end
    self.boardRenderer:SetEntities(PangMenBattleModel.entities(self.battle))
    local cx, cy = PangMenBattleModel.camera(self.battle)
    self.boardRenderer:SetView(cx, cy, self.viewTiles)
end

function PangMenBattleView:Toast(message, duration)
    self.toastText:SetText(message or '')
    self.toastLeft = duration or TOAST_SECONDS
end

function PangMenBattleView:ClosePanels()
    self.buildPanel:SetActive(false)
    self.upgradePanel:SetActive(false)
    self.buildCell = nil
    self.selectedBuilding = nil
    self.buildRows = {}
    self.buildTabs = nil
    self.buildTab = nil
    if self.boardRenderer then
        self.boardRenderer:SetSelected(-1, -1)
    end
end

function PangMenBattleView:OpenBuild(cell)
    self.buildCell = { x = cell.x, y = cell.y }
    self.selectedBuilding = nil
    self.buildTabs = nil
    self.buildTab = nil
    self.upgradePanel:SetActive(false)
    self.buildPanel:SetActive(true)
    if self.boardRenderer then
        self.boardRenderer:SetSelected(cell.x, cell.y)
    end
    self:RefreshBuildPanel()
end

function PangMenBattleView:HasBuildTab(key)
    for _, tab in ipairs(self.buildTabs or {}) do
        if tab.key == key then return true end
    end
    return false
end

function PangMenBattleView:SetBuildTabStyle(index, active)
    local btn = self.buildTabBtns[index]
    local image = btn.gameObject:GetComponent(typeof(CS.UnityEngine.UI.Image))
    if image then
        image.color = active and self.colorTabActiveBg or self.colorTabBg
    end
    local border = btn.transform:Find("Border")
    if border then
        local borderImage = border:GetComponent(typeof(CS.UnityEngine.UI.Image))
        if borderImage then
            borderImage.color = active and self.colorGold or self.colorLine
        end
    end
    self.buildTabLabels[index]:SetColor(active and self.colorGold2 or self.colorText)
end

function PangMenBattleView:RefreshBuildPanel()
    local game = PangMenGame:GetInstance()
    local room = self.battle and self.battle.humanRoom
    if not room then
        self:ClosePanels()
        return
    end
    if not self.buildTabs then
        self.buildTabs = PangMenBattleModel.buildTabs(room, self.battle)
    end
    if not self.buildTab or not self:HasBuildTab(self.buildTab) then
        self.buildTab = self.buildTabs[1] and self.buildTabs[1].key or '基础'
    end

    local count = #self.buildTabs
    local tabW = count > 0 and (BUILD_TAB_TOTAL_W - BUILD_TAB_GAP * (count - 1)) / count or 0
    for i = 1, 4 do
        local tab = self.buildTabs[i]
        if tab then
            self.buildTabBtns[i]:SetActive(true)
            self.buildTabLabels[i]:SetText(tab.label)
            local rt = self.buildTabBtns[i].rectTransform
            rt.anchoredPosition = CS.UnityEngine.Vector2(21.875 + (i - 1) * (tabW + BUILD_TAB_GAP), -(78 + 18.75))
            rt.sizeDelta = CS.UnityEngine.Vector2(tabW, BUILD_TABS_H)
            self:SetBuildTabStyle(i, tab.key == self.buildTab)
        else
            self.buildTabBtns[i]:SetActive(false)
        end
    end

    local rows = PangMenBattleModel.buildRows(room, self.battle, game.cfg, self.buildTab)
    self.buildRows = rows
    for i = 1, 4 do
        local row = rows[i]
        self.buildRowNodes[i]:SetActive(row ~= nil)
        if row then
            self.buildNames[i]:SetText(row.name)
            self.buildDescs[i]:SetText(row.desc)
            self.buildCosts[i]:SetText(row.cost)
            self.buildReasons[i]:SetText(row.reason)
            self.buildBtns[i]:SetInteractable(row.ok)
        end
    end

    local n = math.min(#rows, 4)
    local height = BUILD_BASE_H + n * BUILD_ROW_H + math.max(0, n - 1) * BUILD_ROW_GAP
    self.buildSheet.rectTransform.sizeDelta = CS.UnityEngine.Vector2(0, height)
end

function PangMenBattleView:OpenUpgrade(building)
    self.selectedBuilding = building
    self.buildCell = nil
    self.buildPanel:SetActive(false)
    self.upgradePanel:SetActive(true)
    if self.boardRenderer and building and building.cell then
        self.boardRenderer:SetSelected(building.cell.x, building.cell.y)
    end
    self:RefreshUpgradePanel()
end

function PangMenBattleView:RefreshUpgradePanel()
    local game = PangMenGame:GetInstance()
    local room = self.battle and self.battle.humanRoom
    local info = PangMenBattleModel.upgradeInfo(room, self.selectedBuilding, game.cfg)
    if not info then
        self:ClosePanels()
        return
    end
    self.upgradeName:SetText(info.name)
    self.upgradeCurrent:SetText(info.current)
    self.upgradeNext:SetText(info.nextText)
    self.upgradeCost:SetText(info.cost)
    self.upgradeCost:SetColor(info.lack and self.colorLack or self.colorGold2)
    self.upgradeReason:SetText(info.reason)
    self.upgradeBtn:SetInteractable(info.ok)
    self.upgradeLabel:SetText(info.buttonText or '升级')
end

function PangMenBattleView:OnBoardClick(eventData)
    if not self.battle or self.battle.phase == 'over' then return end
    if not self.boardRenderer then return end
    local cell = self.boardRenderer:PickCell(eventData.position, eventData.pressEventCamera)
    if not cell or cell.x < 0 then return end
    local room = self.battle.humanRoom
    if not room then return end

    local hit = room:buildingAt(cell.x, cell.y)
    if hit then
        self:OpenUpgrade(hit)
        return
    end
    if self.battle.map:slotAt(room.tpl, cell.x, cell.y) then
        self:OpenBuild(cell)
        return
    end
    self:ClosePanels()
end

function PangMenBattleView:OnBuildTabClick(index)
    local tab = self.buildTabs and self.buildTabs[index]
    if not tab or tab.key == self.buildTab then return end
    self.buildTab = tab.key
    self:RefreshBuildPanel()
end

function PangMenBattleView:OnBuildClick(index)
    if not self.battle or not self.buildCell then return end
    local row = self.buildRows[index]
    if not row then return end
    local res = self.battle:humanBuild(row.id, self.buildCell)
    if res and res.ok then
        self:Toast('已建造「' .. row.name .. '」')
        self:ClosePanels()
    else
        self:Toast(res and res.reason or '建造失败')
        self:RefreshBuildPanel()
    end
end

function PangMenBattleView:OnUpgradeClick()
    if not self.battle or not self.selectedBuilding then return end
    local res = self.battle:humanUpgrade(self.selectedBuilding)
    if res and res.ok then
        self:Toast('已升级')
        self:RefreshUpgradePanel()
    else
        self:Toast(res and res.reason or '升级失败')
        self:RefreshUpgradePanel()
    end
end

function PangMenBattleView:OnRepairClick()
    if not self.battle then return end
    local res = self.battle:humanRepair()
    self:Toast(res and res.ok and '修门技能已发动' or (res and res.reason) or '修复失败')
end

function PangMenBattleView:OnBuildCloseClick()
    self:ClosePanels()
end

function PangMenBattleView:OnUpgradeCloseClick()
    self:ClosePanels()
end

function PangMenBattleView:OnSpeedClick()
    self.speedIndex = self.speedIndex % #SPEEDS + 1
    self.speed = SPEEDS[self.speedIndex]
    self.speedLabel:SetText('×' .. tostring(self.speed))
    self:Toast('倍速 ×' .. tostring(self.speed))
end

function PangMenBattleView:OnZoomInClick()
    self.viewTiles = math.min(MAX_VIEW_TILES, self.viewTiles + VIEW_STEP)
end

function PangMenBattleView:OnZoomOutClick()
    self.viewTiles = math.max(MIN_VIEW_TILES, self.viewTiles - VIEW_STEP)
end

function PangMenBattleView:OnCenterClick()
    self.viewTiles = DEFAULT_VIEW_TILES
    self:Toast('镜头已回中')
end

function PangMenBattleView:OnQuitClick()
    self:ResetJoystick()
    self.ctrl:Exit()
end

function PangMenBattleView:OnAgainClick()
    self.ctrl:Restart(self.levelId)
end

function PangMenBattleView:OnLobbyClick()
    self.ctrl:Exit()
end

function PangMenBattleView:OnJoyDown(eventData)
    if not self.battle or self.battle.phase == 'over' then return end
    self.joyActive = true
    self.joyStartX = eventData.position.x
    self.joyStartY = eventData.position.y
    self:MoveJoyHandle(0, 0)
end

function PangMenBattleView:OnJoyDrag(eventData)
    if not self.joyActive or not self.battle then return end
    if self.battle.humanRoom then
        self:SendSteer(0, 0)
        self:MoveJoyHandle(0, 0)
        return
    end

    local dx = eventData.position.x - (self.joyStartX or 0)
    local dy = eventData.position.y - (self.joyStartY or 0)
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.001 then
        self:SendSteer(0, 0)
        self:MoveJoyHandle(0, 0)
        return
    end

    local mag = math.min(1, len / JOY_RADIUS)
    local sx, sy = 0, 0
    if mag >= JOY_DEADZONE then
        sx = dx / len * mag
        sy = -dy / len * mag
    end
    self:SendSteer(sx, sy)

    local k = math.min(len, JOY_RADIUS)
    self:MoveJoyHandle(dx / len * k, dy / len * k)
end

function PangMenBattleView:OnJoyUp()
    self:ResetJoystick()
end

function PangMenBattleView:ResetJoystick()
    self.joyActive = false
    self.joyStartX = nil
    self.joyStartY = nil
    self:SendSteer(0, 0)
    self:MoveJoyHandle(0, 0)
end

function PangMenBattleView:SendSteer(x, y)
    if self.battle and self.battle.humanRoom then
        x, y = 0, 0
    end
    if math.abs(x - self.steerX) < 0.01 and math.abs(y - self.steerY) < 0.01 then
        return
    end
    self.steerX = x
    self.steerY = y
    if self.battle and self.battle.phase ~= 'over' and not self.battle.humanRoom then
        self.battle:humanSteer(x, y)
    end
end

function PangMenBattleView:MoveJoyHandle(x, y)
    if self.joyHandle and self.joyHandle.rectTransform then
        self.joyHandle.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(x, y)
    end
end

function PangMenBattleView:ShowResult(result)
    local game = PangMenGame:GetInstance()
    local info = PangMenBattleModel.result(result, game.cfg, self.battle)
    self.resultTitle:SetText(info.title)
    self.resultTitle:SetColor(info.win and self.colorGold2 or self.colorRed)
    self.resultReward:SetText(info.reward)
    self.resultNotes:SetText(info.notes)
    self.resultLootHint:SetText(info.lootHint)
    self.resultLootText:SetText(info.lootEmpty and '本局无物品掉落' or info.lootText)
    self:LayoutResult(info)
    self.resultPanel:SetActive(true)
    self:ClosePanels()
    if info.autoExit then
        self.resultCountdown = 3
        self.lobbyLabel:SetText('返回大厅（3）')
    else
        self.resultCountdown = nil
        self.lobbyLabel:SetText('返回大厅')
    end
    if game.guide then
        game.guide:say(info.win and 'win' or 'lose')
        for _, seq in ipairs(result.newParts or {}) do
            game.guide:say('part_new_' .. tostring(seq))
        end
    end
end

--- 按内容行数撑高结算框（H5 .result-box 高度由内容决定）。
function PangMenBattleView:LayoutResult(info)
    local pad, top, gap, innerW = RESULT_PAD, RESULT_TOP, RESULT_GAP, RESULT_INNER_W
    local y = top
    local function place(node, topY, height)
        node.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(pad, -topY)
        node.rectTransform.sizeDelta = CS.UnityEngine.Vector2(innerW, height)
    end
    place(self.resultTitle, y, 49)
    y = y + 49 + gap
    place(self.resultReward, y, 26)
    y = y + 26 + gap

    local notesH = textLines(info.notes, innerW, 17.2) * 24.94
    place(self.resultNotes, y, notesH)
    y = y + notesH + gap

    local hintLines = info.lootHint ~= '' and textLines(info.lootHint, 128, 15.6) or 0
    local labelH = 24 + (hintLines > 0 and (8 + hintLines * 22.62) or 0)
    local lootText = info.lootEmpty and '本局无物品掉落' or info.lootText
    local lootLines = textLines(lootText, innerW - 140.5, 17.2)
    local lootH = math.max(labelH, lootLines * 24.94, 24)

    self.resultLootTitle.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(pad, -y)
    self.resultLootTitle.rectTransform.sizeDelta = CS.UnityEngine.Vector2(128, 24)
    self.resultLootHint.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(pad, -(y + 32))
    self.resultLootHint.rectTransform.sizeDelta = CS.UnityEngine.Vector2(128, hintLines > 0 and (hintLines * 22.62) or 0)
    self.resultLootText.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(pad + 140.5, -y)
    self.resultLootText.rectTransform.sizeDelta = CS.UnityEngine.Vector2(innerW - 140.5, lootH)
    y = y + lootH + gap

    self.resultBox.rectTransform.sizeDelta = CS.UnityEngine.Vector2(RESULT_BOX_W, y + 68 + top)
end

function PangMenBattleView:SubscribeBattle()
    self:UnsubscribeBattle()
    if not self.battle then return end
    local battle = self.battle
    local function on(name, handler)
        self.battleUnsubs[#self.battleUnsubs + 1] = battle:on(name, handler)
    end
    on('phase', BindCallback(self, self.OnBattlePhase))
    on('roomOccupied', BindCallback(self, self.OnRoomOccupied))
    on('roomTaken', BindCallback(self, self.OnRoomTaken))
    on('built', BindCallback(self, self.OnBuilt))
    on('upgraded', BindCallback(self, self.OnUpgraded))
    on('monsterSpawn', BindCallback(self, self.OnMonsterSpawn))
    on('monsterChase', BindCallback(self, self.OnMonsterChase))
    on('playerCaught', BindCallback(self, self.OnPlayerCaught))
    on('doorLow', BindCallback(self, self.OnDoorLow))
    on('doorBroken', BindCallback(self, self.OnDoorBroken))
    on('playerOut', BindCallback(self, self.OnPlayerOut))
    on('buildingConsumed', BindCallback(self, self.OnBuildingConsumed))
end

function PangMenBattleView:UnsubscribeBattle()
    for _, unsub in ipairs(self.battleUnsubs or {}) do
        if type(unsub) == 'function' then unsub() end
    end
    self.battleUnsubs = {}
end

function PangMenBattleView:IsOwnBuilding(building)
    return building ~= nil and building.room ~= nil and self.battle ~= nil
        and building.room == self.battle.humanRoom
end

function PangMenBattleView:OnBattlePhase(phase)
    local game = PangMenGame:GetInstance()
    if game.guide then
        if phase == 'rush' then game.guide:say('rush_start') end
        if phase == 'prepare' then game.guide:say('prepare_start') end
    end
    self:RefreshHud()
end

function PangMenBattleView:OnRoomOccupied(payload)
    local player = payload and payload.player
    local room = payload and payload.room
    if not player or not room then return end
    if player.isHuman then
        local game = PangMenGame:GetInstance()
        if game.guide then game.guide:say('room_entered') end
        self:ResetJoystick()
    end
    self:Toast(string.format('%s 入住洞府 %s', tostring(player.name or ''), tostring(room.id)))
end

function PangMenBattleView:OnRoomTaken(payload)
    local room = payload and payload.room
    if room then
        self:Toast(string.format('洞府 %s 已经被别人抢先了，换一间', tostring(room.id)))
    end
end

function PangMenBattleView:OnBuilt(building)
    if not self:IsOwnBuilding(building) then return end
    local game = PangMenGame:GetInstance()
    local def = building.def
    if game.guide then
        if def and tostring(def.id):sub(1, 5) == '12001' then
            game.guide:sayPlot('Second_4')
        else
            game.guide:say('first_build_done')
        end
    end
    self:Toast('已建造「' .. tostring(def and def.name or '') .. '」')
end

function PangMenBattleView:OnUpgraded(payload)
    local building = payload and payload.building
    if not self:IsOwnBuilding(building) then return end
    local to = payload and payload.to
    self:Toast('已升级为「' .. tostring(to and to.name or '') .. '」')
end

function PangMenBattleView:OnMonsterSpawn(monster)
    if not monster or not monster.def then return end
    local game = PangMenGame:GetInstance()
    if game.profile then
        game.profile:seeMonster(monster.def.id, self.battle.level.id)
    end
    if game.guide then game.guide:sayPlot('Second_2') end
    self:Toast(tostring(monster.def.name or '') .. ' 出现在洞外')
end

function PangMenBattleView:OnMonsterChase(payload)
    local player = payload and payload.player
    if player and player.isHuman then
        self:Toast('怪物盯上了你！快抢一间洞府入住')
    end
end

function PangMenBattleView:OnPlayerCaught(payload)
    local player = payload and payload.player
    if player then
        self:Toast(string.format('%s 在洞外被怪物抓住了', tostring(player.name or '')))
    end
end

function PangMenBattleView:OnDoorLow(payload)
    local room = payload and payload.room
    if room and self.battle and room == self.battle.humanRoom then
        local game = PangMenGame:GetInstance()
        if game.guide then game.guide:say('door_low') end
    end
end

function PangMenBattleView:OnDoorBroken(payload)
    local room = payload and payload.room
    if room then
        self:Toast(string.format('洞府 %s 的门被攻破', tostring(room.id)))
    end
end

function PangMenBattleView:OnPlayerOut(payload)
    local player = payload and payload.player
    local game = PangMenGame:GetInstance()
    if game.guide and player and not player.isHuman then
        game.guide:say('ai_out')
    end
    if self.battle and #self.battle:aliveRooms() == 1 and game.guide then
        game.guide:say('all_others_out')
    end
end

function PangMenBattleView:OnBuildingConsumed(payload)
    local building = payload and payload.building
    if not self:IsOwnBuilding(building) then return end
    local def = building.def
    self:Toast('「' .. tostring(def and def.name or '') .. '」已触发')
    self:ClosePanels()
end

return PangMenBattleView
