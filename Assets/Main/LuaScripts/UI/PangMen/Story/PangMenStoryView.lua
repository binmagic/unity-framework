--[[
-- [INPUT]: 依赖 UIBaseView/UIButton/UITextMeshProUGUIEx、PangMenStoryModel、PangMenGame
-- [OUTPUT]: 序章台词逐句展示、任意点击推进、跳过、职业卡片选择与确认
-- [POS]: 序章视图层，对应 H5 ui/story.js 的台词日志/职业选择弹窗
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"
local PangMenStoryModel = require "UI.PangMen.Story.PangMenStoryModel"

local PangMenStoryView = BaseClass("PangMenStoryView", UIBaseView)
local base = UIBaseView

function PangMenStoryView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function PangMenStoryView:ComponentDefine()
    self.rootBtn = self:AddComponent(UIButton, self.gameObject)
    self.stageText = self:AddComponent(UITextMeshProUGUIEx, "StageText")
    self.lineText = self:AddComponent(UITextMeshProUGUIEx, "LineText")
    self.hintText = self:AddComponent(UITextMeshProUGUIEx, "HintText")
    self.nextBtn = self:AddComponent(UIButton, "NextBtn")
    self.nextLabel = self:AddComponent(UITextMeshProUGUIEx, "NextBtn/Text")
    self.skipBtn = self:AddComponent(UIButton, "SkipBtn")

    self.choosePanel = self:AddComponent(UIBaseComponent, "ChoosePanel")
    self.chooseTitle = self:AddComponent(UITextMeshProUGUIEx, "ChoosePanel/ChooseTitle")
    self.chooseTip = self:AddComponent(UITextMeshProUGUIEx, "ChoosePanel/ChooseTip")
    self.job1Btn = self:AddComponent(UIButton, "ChoosePanel/Job1Btn")
    self.job2Btn = self:AddComponent(UIButton, "ChoosePanel/Job2Btn")
    self.job1Name = self:AddComponent(UITextMeshProUGUIEx, "ChoosePanel/Job1Btn/Job1Name")
    self.job1Desc = self:AddComponent(UITextMeshProUGUIEx, "ChoosePanel/Job1Btn/Job1Desc")
    self.job2Name = self:AddComponent(UITextMeshProUGUIEx, "ChoosePanel/Job2Btn/Job2Name")
    self.job2Desc = self:AddComponent(UITextMeshProUGUIEx, "ChoosePanel/Job2Btn/Job2Desc")
    self.confirmBtn = self:AddComponent(UIButton, "ChoosePanel/ConfirmBtn")
    self.confirmLabel = self:AddComponent(UITextMeshProUGUIEx, "ChoosePanel/ConfirmBtn/Text")

    self.rootBtn:SetOnClick(BindCallback(self, self.OnRootClick))
    self.nextBtn:SetOnClick(BindCallback(self, self.OnNextClick))
    self.skipBtn:SetOnClick(BindCallback(self, self.OnSkipClick))
    self.job1Btn:SetOnClick(BindCallback(self, self.OnJob1Click))
    self.job2Btn:SetOnClick(BindCallback(self, self.OnJob2Click))
    self.confirmBtn:SetOnClick(BindCallback(self, self.OnConfirmClick))
end

function PangMenStoryView:DataDefine()
    self.started = false
    self.choosing = false
    self.lines = {}
    self.index = -1
    self.log = ''
    self.cards = {}
    self.pickedIndex = nil
    self.picked = nil
end

function PangMenStoryView:OnEnable()
    base.OnEnable(self)
    if not self.started then
        self.started = true
        self:StartStory()
    end
end

function PangMenStoryView:StartStory()
    local game = PangMenGame:GetInstance()
    self.lines = PangMenStoryModel.lines(game.plot)
    self.cards = PangMenStoryModel.jobCards(game.cfg)
    if #self.lines == 0 then
        self:ShowChoose()
    else
        self:NextLine()
    end
end

function PangMenStoryView:NextLine()
    if self.choosing then return end
    self.index = self.index + 1
    local row = self.lines[self.index]
    if not row then
        self:ShowChoose()
        return
    end
    self.log = self.log .. (row.speaker or '') .. '：' .. (row.text or '') .. '\n'
    self.lineText:SetText(self.log)
    self.stageText:SetText(row.stage or '序章')
    local last = self.index >= #self.lines
    self.nextLabel:SetText(last and '选职业' or '继续')
    self.hintText:SetText(last and '轻点画面任意处，选择传承' or '轻点画面任意处继续')
end

function PangMenStoryView:ShowChoose()
    self.choosing = true
    self.choosePanel:SetActive(true)
    self.nextBtn:SetActive(false)
    self.skipBtn:SetActive(false)
    self.hintText:SetActive(false)

    local game = PangMenGame:GetInstance()
    local speaker, text = PangMenStoryModel.choiceTip(game.plot)
    local chooseRow = game.plot:row('Prologue_5')
    if chooseRow and chooseRow.stage then
        self.stageText:SetText(chooseRow.stage)
    end
    self.chooseTip:SetText((speaker ~= '' and (speaker .. '：') or '') .. text)
    self.chooseTitle:SetText('择一道传承')

    self.job1Btn:SetActive(#self.cards >= 1)
    self.job2Btn:SetActive(#self.cards >= 2)
    self:RenderJob(1, self.cards[1])
    self:RenderJob(2, self.cards[2])
    self.confirmBtn:SetInteractable(false)
    self.confirmLabel:SetText('就选这条路')

    local defaultIndex = 1
    for i, card in ipairs(self.cards) do
        if card.isDefault then defaultIndex = i; break end
    end
    if self.cards[defaultIndex] then
        self:Pick(defaultIndex)
    end
end

function PangMenStoryView:RenderJob(index, card)
    local nameText = index == 1 and self.job1Name or self.job2Name
    local descText = index == 1 and self.job1Desc or self.job2Desc
    if not card then
        if nameText then nameText:SetText('') end
        if descText then descText:SetText('') end
        return
    end
    if nameText then nameText:SetText(card.name) end
    if descText then descText:SetText(card.desc .. '\n' .. card.note) end
end

function PangMenStoryView:Pick(index)
    local card = self.cards[index]
    if not card then return end
    self.pickedIndex = index
    self.picked = card
    self:RenderJob(1, self.cards[1])
    self:RenderJob(2, self.cards[2])
    if index == 1 and self.job1Name then self.job1Name:SetText('★ ' .. (card.name or '')) end
    if index == 2 and self.job2Name then self.job2Name:SetText('★ ' .. (card.name or '')) end
    self.confirmBtn:SetInteractable(true)
    self.confirmLabel:SetText('就选「' .. (card.name or '') .. '」')
end

function PangMenStoryView:OnRootClick()
    self:NextLine()
end

function PangMenStoryView:OnNextClick()
    self:NextLine()
end

function PangMenStoryView:OnSkipClick()
    self:ShowChoose()
end

function PangMenStoryView:OnJob1Click()
    self:Pick(1)
end

function PangMenStoryView:OnJob2Click()
    self:Pick(2)
end

function PangMenStoryView:OnConfirmClick()
    if not self.picked then return end
    self.ctrl:ConfirmJob(self.picked.id)
end

return PangMenStoryView
