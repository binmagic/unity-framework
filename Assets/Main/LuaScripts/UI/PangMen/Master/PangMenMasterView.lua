--[[
-- [INPUT]: 依赖 PangMenGame、PangMenMasterModel、UIBaseView/UIButton/UITextMeshProUGUI
-- [OUTPUT]: 绑定 PangMenMaster 预制体，展示初始台词与 Q&A 选项，点击问题追加整条问答链
-- [POS]: P4 师父问答窗口视图层，对应 H5 ui/lobby.js openMaster 的聊天记录与问题列表
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"
local PangMenMasterModel = require "UI.PangMen.Master.PangMenMasterModel"

local PangMenMasterView = BaseClass("PangMenMasterView", UIBaseView)
local base = UIBaseView

local QUESTION_COUNT = 4

function PangMenMasterView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function PangMenMasterView:ComponentDefine()
    self.titleText = self:AddComponent(UITextMeshProUGUI, "TitleText")
    self.logText = self:AddComponent(UITextMeshProUGUI, "LogArea/LogText")
    self.closeBtn = self:AddComponent(UIButton, "CloseBtn")
    self.doneBtn = self:AddComponent(UIButton, "DoneBtn")
    self.questionBtns = {}
    self.questionLabels = {}
    for i = 1, QUESTION_COUNT do
        local idx = i
        self.questionBtns[i] = self:AddComponent(UIButton, "Question" .. i .. "Btn")
        self.questionLabels[i] = self:AddComponent(UITextMeshProUGUI, "Question" .. i .. "Btn/Text")
        self.questionBtns[i]:SetOnClick(BindCallback(self, function() self:OnQuestionClick(idx) end))
    end
    self.closeBtn:SetOnClick(BindCallback(self, self.OnCloseClick))
    self.doneBtn:SetOnClick(BindCallback(self, self.OnCloseClick))
end

function PangMenMasterView:DataDefine()
    self.plot = nil
    self.questions = {}
end

function PangMenMasterView:OnEnable()
    base.OnEnable(self)
    local game = PangMenGame:GetInstance()
    self.plot = game.plot
    local snap = PangMenMasterModel.snapshot(self.plot)
    self.titleText:SetText('师父')
    self.logText:SetText(snap.initialText or '')
    self.questions = snap.questions
    for i = 1, QUESTION_COUNT do
        local question = self.questions[i]
        self.questionBtns[i]:SetActive(question ~= nil)
        if question then
            self.questionLabels[i]:SetText(question.text)
        end
    end
end

function PangMenMasterView:OnDisable()
    self.plot = nil
    self.questions = {}
    base.OnDisable(self)
end

function PangMenMasterView:OnQuestionClick(idx)
    local question = self.questions[idx]
    if not question or not self.plot then return end
    local text = PangMenMasterModel.answer(self.plot, question.trigger)
    if text == '' then return end
    local current = self.logText:GetText() or ''
    if current ~= '' then current = current .. '\n\n' end
    self.logText:SetText(current .. text)
end

function PangMenMasterView:OnCloseClick()
    self.ctrl:Close()
end

return PangMenMasterView
