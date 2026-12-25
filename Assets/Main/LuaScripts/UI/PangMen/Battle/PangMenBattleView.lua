--[[
-- [INPUT]: 依赖 UIBaseView/UIButton/UITextMeshProUGUIEx/UIEventTrigger/UIBaseComponent、PangMenBattleModel、PangMenGame
-- [OUTPUT]: 驱动 PangMenBattle 固定步长更新，渲染地图/实体/HUD，处理摇杆、建造升级、修门、倍速、镜头与结算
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

    self.timerText = self:AddComponent(UITextMeshProUGUIEx, "Hud/TimerText")
    self.phaseText = self:AddComponent(UITextMeshProUGUIEx, "Hud/PhaseText")
    self.lingText = self:AddComponent(UITextMeshProUGUIEx, "Hud/LingText")
    self.shenText = self:AddComponent(UITextMeshProUGUIEx, "Hud/ShenText")
    self.roomText = self:AddComponent(UITextMeshProUGUIEx, "Hud/RoomText")
    self.detailText = self:AddComponent(UITextMeshProUGUIEx, "Hud/DetailText")
    self.toastText = self:AddComponent(UITextMeshProUGUIEx, "Hud/ToastText")

    self.quitBtn = self:AddComponent(UIButton, "Hud/QuitBtn")
    self.speedBtn = self:AddComponent(UIButton, "Hud/SpeedBtn")
    self.speedLabel = self:AddComponent(UITextMeshProUGUIEx, "Hud/SpeedBtn/Text")
    self.repairBtn = self:AddComponent(UIButton, "RepairBtn")
    self.repairLabel = self:AddComponent(UITextMeshProUGUIEx, "RepairBtn/Text")
    self.zoomInBtn = self:AddComponent(UIButton, "ZoomInBtn")
    self.zoomOutBtn = self:AddComponent(UIButton, "ZoomOutBtn")
    self.centerBtn = self:AddComponent(UIButton, "CenterBtn")

    self.buildPanel = self:AddComponent(UIBaseComponent, "BuildPanel")
    self.buildCloseBtn = self:AddComponent(UIButton, "BuildPanel/BuildCloseBtn")
    self.buildBtns = {}
    self.buildNames = {}
    self.buildCosts = {}
    for i = 1, 3 do
        local prefix = string.format("BuildPanel/Build%dBtn", i)
        self.buildBtns[i] = self:AddComponent(UIButton, prefix)
        self.buildNames[i] = self:AddComponent(UITextMeshProUGUIEx,
            string.format("%s/Build%dName", prefix, i))
        self.buildCosts[i] = self:AddComponent(UITextMeshProUGUIEx,
            string.format("%s/Build%dCost", prefix, i))
    end

    self.upgradePanel = self:AddComponent(UIBaseComponent, "UpgradePanel")
    self.upgradeName = self:AddComponent(UITextMeshProUGUIEx, "UpgradePanel/UpgradeName")
    self.upgradeCurrent = self:AddComponent(UITextMeshProUGUIEx, "UpgradePanel/UpgradeCurrent")
    self.upgradeNext = self:AddComponent(UITextMeshProUGUIEx, "UpgradePanel/UpgradeNext")
    self.upgradeCost = self:AddComponent(UITextMeshProUGUIEx, "UpgradePanel/UpgradeCost")
    self.upgradeReason = self:AddComponent(UITextMeshProUGUIEx, "UpgradePanel/UpgradeReason")
    self.upgradeBtn = self:AddComponent(UIButton, "UpgradePanel/UpgradeBtn")
    self.upgradeLabel = self:AddComponent(UITextMeshProUGUIEx, "UpgradePanel/UpgradeBtn/Text")
    self.upgradeCloseBtn = self:AddComponent(UIButton, "UpgradePanel/UpgradeCloseBtn")

    self.resultPanel = self:AddComponent(UIBaseComponent, "ResultPanel")
    self.resultTitle = self:AddComponent(UITextMeshProUGUIEx, "ResultPanel/ResultTitle")
    self.resultText = self:AddComponent(UITextMeshProUGUIEx, "ResultPanel/ResultText")
    self.resultReward = self:AddComponent(UITextMeshProUGUIEx, "ResultPanel/ResultReward")
    self.againBtn = self:AddComponent(UIButton, "ResultPanel/AgainBtn")
    self.lobbyBtn = self:AddComponent(UIButton, "ResultPanel/LobbyBtn")

    self.quitBtn:SetOnClick(BindCallback(self, self.OnQuitClick))
    self.speedBtn:SetOnClick(BindCallback(self, self.OnSpeedClick))
    self.repairBtn:SetOnClick(BindCallback(self, self.OnRepairClick))
    self.zoomInBtn:SetOnClick(BindCallback(self, self.OnZoomInClick))
    self.zoomOutBtn:SetOnClick(BindCallback(self, self.OnZoomOutClick))
    self.centerBtn:SetOnClick(BindCallback(self, self.OnCenterClick))
    self.buildCloseBtn:SetOnClick(BindCallback(self, self.OnBuildCloseClick))
    self.upgradeBtn:SetOnClick(BindCallback(self, self.OnUpgradeClick))
    self.upgradeCloseBtn:SetOnClick(BindCallback(self, self.OnUpgradeCloseClick))
    self.againBtn:SetOnClick(BindCallback(self, self.OnAgainClick))
    self.lobbyBtn:SetOnClick(BindCallback(self, self.OnLobbyClick))
    for i = 1, 3 do
        self.buildBtns[i]:SetOnClick(BindCallback(self, self.OnBuildClick, i))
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
end

function PangMenBattleView:OnEnable()
    base.OnEnable(self)
    self.levelId = self:GetUserData()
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
end

function PangMenBattleView:OnDisable()
    self:ResetJoystick()
    base.OnDisable(self)
end

function PangMenBattleView:OnDestroy()
    if self.battle then
        self.battle:__delete()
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
end

function PangMenBattleView:RefreshBoard()
    if not self.battle or not self.boardRenderer then return end
    self.boardRenderer:SetEntities(PangMenBattleModel.entities(self.battle))
    local cx, cy = PangMenBattleModel.camera(self.battle)
    self.boardRenderer:SetView(cx, cy, self.viewTiles)
end

function PangMenBattleView:Toast(message)
    self.toastText:SetText(message or '')
    self.toastLeft = TOAST_SECONDS
end

function PangMenBattleView:ClosePanels()
    self.buildPanel:SetActive(false)
    self.upgradePanel:SetActive(false)
    self.buildCell = nil
    self.selectedBuilding = nil
    self.buildRows = {}
    if self.boardRenderer then
        self.boardRenderer:SetSelected(-1, -1)
    end
end

function PangMenBattleView:OpenBuild(cell)
    self.buildCell = { x = cell.x, y = cell.y }
    self.selectedBuilding = nil
    self.buildPanel:SetActive(true)
    self.upgradePanel:SetActive(false)
    if self.boardRenderer then
        self.boardRenderer:SetSelected(cell.x, cell.y)
    end
    self:RefreshBuildPanel()
end

function PangMenBattleView:RefreshBuildPanel()
    local game = PangMenGame:GetInstance()
    local room = self.battle and self.battle.humanRoom
    local rows = PangMenBattleModel.buildRows(room, self.battle, game.cfg, 3)
    self.buildRows = rows
    for i = 1, 3 do
        local row = rows[i]
        if row then
            self.buildBtns[i]:SetActive(true)
            self.buildNames[i]:SetText(row.name)
            local cost = row.cost
            if row.reason ~= '' then
                cost = cost .. ' · ' .. row.reason
            end
            self.buildCosts[i]:SetText(cost)
            self.buildBtns[i]:SetInteractable(row.ok)
        else
            self.buildBtns[i]:SetActive(false)
        end
    end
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
    self.upgradeReason:SetText(info.reason)
    self.upgradeBtn:SetInteractable(info.ok)
    self.upgradeLabel:SetText(info.canUpgrade and '升级' or '已满级')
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
    local title, text, reward = PangMenBattleModel.result(result, game.cfg)
    self.resultTitle:SetText(title)
    self.resultText:SetText(text)
    self.resultReward:SetText(reward)
    self.resultPanel:SetActive(true)
    self:ClosePanels()
end

return PangMenBattleView
