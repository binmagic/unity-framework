--[[
-- [INPUT]: 依赖 UIBaseView/UIButton/UITextMeshProUGUIEx、PangMenReadyModel、PangMenGame
-- [OUTPUT]: 展示关卡/六个座位/准备状态，驱动 ReadyRoom 更新并在全员就绪后进入战斗
-- [POS]: 准备视图层，对应 H5 ui/ready.js 的座位渲染、准备按钮与自动开局
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"
local PangMenReadyModel = require "UI.PangMen.Ready.PangMenReadyModel"

local PangMenReadyView = BaseClass("PangMenReadyView", UIBaseView)
local base = UIBaseView

function PangMenReadyView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function PangMenReadyView:ComponentDefine()
    self.titleText = self:AddComponent(UITextMeshProUGUIEx, "TitleText")
    self.levelText = self:AddComponent(UITextMeshProUGUIEx, "LevelText")
    self.modeText = self:AddComponent(UITextMeshProUGUIEx, "ModeText")
    self.monsterText = self:AddComponent(UITextMeshProUGUIEx, "MonsterText")
    self.rewardText = self:AddComponent(UITextMeshProUGUIEx, "RewardText")
    self.tipText = self:AddComponent(UITextMeshProUGUIEx, "TipText")
    self.startBtn = self:AddComponent(UIButton, "StartBtn")
    self.startLabel = self:AddComponent(UITextMeshProUGUIEx, "StartBtn/Text")
    self.backBtn = self:AddComponent(UIButton, "BackBtn")

    self.seatNames = {}
    self.seatStates = {}
    for i = 1, 6 do
        self.seatNames[i] = self:AddComponent(UITextMeshProUGUIEx,
            string.format("Seat%d/Seat%dName", i, i))
        self.seatStates[i] = self:AddComponent(UITextMeshProUGUIEx,
            string.format("Seat%d/Seat%dState", i, i))
    end

    self.startBtn:SetOnClick(BindCallback(self, self.OnReadyClick))
    self.backBtn:SetOnClick(BindCallback(self, self.OnBackClick))
end

function PangMenReadyView:DataDefine()
    self.room = nil
    self.levelId = nil
    self.started = false
    self.roomUnsubs = {}
end

function PangMenReadyView:OnEnable()
    base.OnEnable(self)
    self.levelId = self:GetUserData()
    self.room = self.ctrl:CreateRoom(self.levelId)
    self.started = false
    self.roomUnsubs = {}
    if self.room then
        self.roomUnsubs[#self.roomUnsubs + 1] = self.room:on('ready', BindCallback(self, self.RefreshView))
        self.roomUnsubs[#self.roomUnsubs + 1] = self.room:on('allReady', BindCallback(self, self.RefreshView))
    end
    self:RefreshView()
end

function PangMenReadyView:RefreshView()
    local game = PangMenGame:GetInstance()
    local snap = PangMenReadyModel.snapshot(game.cfg, self.levelId)
    self.titleText:SetText(snap.title)
    self.levelText:SetText(snap.levelText)
    self.modeText:SetText(snap.modeText)
    self.monsterText:SetText(snap.monsterText)
    self.rewardText:SetText(snap.rewardText)

    local seats = self.room and self.room.seats or {}
    for i = 1, 6 do
        local seat = seats[i]
        if seat then
            self.seatNames[i]:SetText(seat.name or '')
            if seat.ready then
                self.seatStates[i]:SetText('已准备')
            elseif seat.bot then
                self.seatStates[i]:SetText('等待就绪')
            else
                self.seatStates[i]:SetText('未准备')
            end
        else
            self.seatNames[i]:SetText('空位')
            self.seatStates[i]:SetText('')
        end
    end

    if not self.room then
        self.tipText:SetText('关卡不存在')
        self.startBtn:SetInteractable(false)
        self.startLabel:SetText('准备')
        return
    end

    local me = self.room:localSeat()
    local allReady = self.room:isAllReady()
    if allReady then
        self.tipText:SetText('全员就绪，入幻境')
        self.startBtn:SetInteractable(false)
        self.startLabel:SetText('已准备')
    elseif me and me.ready then
        self.tipText:SetText(string.format('其他修士正在就绪……（%d/%d）',
            self.room:readyCount(), #self.room.seats))
        self.startBtn:SetInteractable(false)
        self.startLabel:SetText('已准备')
    else
        self.tipText:SetText('点击准备，其他修士会在短时间内就绪')
        self.startBtn:SetInteractable(true)
        self.startLabel:SetText('准备')
    end
end

function PangMenReadyView:Update()
    if not self.room or self.started then return end
    local dt = 0.016
    if CS and CS.UnityEngine and CS.UnityEngine.Time then
        dt = CS.UnityEngine.Time.deltaTime
    end
    self.room:update(dt)
    self:RefreshView()
    if self.room:shouldStart() then
        self.started = true
        self.ctrl:StartBattle(self.levelId)
    end
end

function PangMenReadyView:OnReadyClick()
    if not self.room then return end
    local me = self.room:localSeat()
    if not me or me.ready then return end
    self.room:setReady(me.playerId, true)
    self:RefreshView()
end

function PangMenReadyView:OnBackClick()
    self.ctrl:Back()
end

function PangMenReadyView:OnDestroy()
    for _, unsub in ipairs(self.roomUnsubs or {}) do
        unsub()
    end
    self.roomUnsubs = {}
    self.room = nil
    base.OnDestroy(self)
end

return PangMenReadyView
