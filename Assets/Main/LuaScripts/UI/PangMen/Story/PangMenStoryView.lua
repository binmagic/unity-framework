--[[
-- [INPUT]: 依赖 UIBaseView/UIButton/UITextMeshProUGUI、PangMenStoryModel、PangMenGame
-- [OUTPUT]: 序章台词逐句展示、任意点击推进、跳过、职业卡片选择与确认
-- [POS]: 序章视图层，对应 H5 ui/story.js 的台词日志/职业选择弹窗
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"
local PangMenStoryModel = require "UI.PangMen.Story.PangMenStoryModel"

local ROW_COUNT = 12
local PER_LINE = 22
local LINE_HEIGHT = 48
local ROW_GAP = 15.6
local OLD_ALPHA = 0.42

local function textLen(s)
    if not s or s == '' then return 0 end
    local _, cnt = s:gsub('[^\128-\193]', '')
    return cnt
end

local PangMenStoryView = BaseClass("PangMenStoryView", UIBaseView)
local base = UIBaseView

local CARD_BG = CS.UnityEngine.Color(18 / 255, 21 / 255, 24 / 255, 0.9)
local CARD_BG_PICKED = CS.UnityEngine.Color(38 / 255, 34 / 255, 26 / 255, 1)
local LINE = CS.UnityEngine.Color(42 / 255, 49 / 255, 56 / 255, 1)
local GOLD2 = CS.UnityEngine.Color(232 / 255, 207 / 255, 150 / 255, 1)

function PangMenStoryView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function PangMenStoryView:ComponentDefine()
    self.rootBtn = self:AddComponent(UIButton, self.gameObject)
    self.stageText = self:AddComponent(UITextMeshProUGUI, "StageText")
    self.rows = {}
    for i = 1, ROW_COUNT do
        local path = "LineArea/Row" .. i
        self.rows[i] = {
            root = self:AddComponent(UIBaseComponent, path),
            who = self:AddComponent(UITextMeshProUGUI, path .. "/Who"),
            txt = self:AddComponent(UITextMeshProUGUI, path .. "/Txt"),
        }
    end
    self.hintText = self:AddComponent(UITextMeshProUGUI, "HintText")
    self.nextBtn = self:AddComponent(UIButton, "NextBtn")
    self.nextLabel = self:AddComponent(UITextMeshProUGUI, "NextBtn/Text")
    self.skipBtn = self:AddComponent(UIButton, "SkipBtn")

    self.choosePanel = self:AddComponent(UIBaseComponent, "ChoosePanel")
    self.chooseTitle = self:AddComponent(UITextMeshProUGUI, "ChoosePanel/Box/ChooseTitle")
    self.chooseTip = self:AddComponent(UITextMeshProUGUI, "ChoosePanel/Box/ChooseTip")
    self.job1Btn = self:AddComponent(UIButton, "ChoosePanel/Box/Job1Btn")
    self.job2Btn = self:AddComponent(UIButton, "ChoosePanel/Box/Job2Btn")
    self.job1Fill = self:AddComponent(UIImage, "ChoosePanel/Box/Job1Btn")
    self.job2Fill = self:AddComponent(UIImage, "ChoosePanel/Box/Job2Btn")
    self.job1Border = self:AddComponent(UIImage, "ChoosePanel/Box/Job1Btn/Border")
    self.job2Border = self:AddComponent(UIImage, "ChoosePanel/Box/Job2Btn/Border")
    self.job1Name = self:AddComponent(UITextMeshProUGUI, "ChoosePanel/Box/Job1Btn/Job1Name")
    self.job1Desc = self:AddComponent(UITextMeshProUGUI, "ChoosePanel/Box/Job1Btn/Job1Desc")
    self.job2Name = self:AddComponent(UITextMeshProUGUI, "ChoosePanel/Box/Job2Btn/Job2Name")
    self.job2Desc = self:AddComponent(UITextMeshProUGUI, "ChoosePanel/Box/Job2Btn/Job2Desc")
    self.confirmBtn = self:AddComponent(UIButton, "ChoosePanel/Box/ConfirmBtn")
    self.confirmLabel = self:AddComponent(UITextMeshProUGUI, "ChoosePanel/Box/ConfirmBtn/Text")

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
    self.index = 0
    self.log = {}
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
    self.log[#self.log + 1] = { speaker = row.speaker or '', text = row.text or '' }
    self:RenderLog()
    self.stageText:SetText(row.stage or '序章')
    local last = self.index >= #self.lines
    self.nextLabel:SetText(last and '选职业' or '继续')
    self.hintText:SetText(last and '轻点画面任意处，选择传承' or '轻点画面任意处继续')
end

function PangMenStoryView:RenderLog()
    local total = #self.log
    local first = math.max(1, total - ROW_COUNT + 1)
    local y = 0
    for i = 1, ROW_COUNT do
        local view = self.rows[i]
        local data = self.log[first + i - 1]
        if not data then
            view.root:SetActive(false)
        else
            view.root:SetActive(true)
            view.who:SetText(data.speaker)
            view.txt:SetText(data.text)
            local lines = math.max(1, math.ceil(textLen(data.text) / PER_LINE))
            local h = lines * LINE_HEIGHT
            view.root.rectTransform.sizeDelta = CS.UnityEngine.Vector2(700, h)
            view.txt.rectTransform.sizeDelta = CS.UnityEngine.Vector2(624.4, h)
            view.root.rectTransform.anchoredPosition = CS.UnityEngine.Vector2(0, -y)
            local isLast = (first + i - 1) == total
            local alpha = isLast and 1 or OLD_ALPHA
            view.who:SetColor(CS.UnityEngine.Color(GOLD2.r, GOLD2.g, GOLD2.b, alpha))
            view.txt:SetColor(CS.UnityEngine.Color(228 / 255, 223 / 255, 210 / 255, alpha))
            y = y + h + ROW_GAP
        end
    end
end

function PangMenStoryView:ShowChoose()
    self.choosing = true
    self.choosePanel:SetActive(true)
    self.nextBtn:SetActive(false)
    self.skipBtn:SetActive(false)
    self.hintText:SetActive(false)
    for i = 1, ROW_COUNT do
        local view = self.rows[i]
        view.who:SetColor(CS.UnityEngine.Color(GOLD2.r, GOLD2.g, GOLD2.b, OLD_ALPHA))
        view.txt:SetColor(CS.UnityEngine.Color(228 / 255, 223 / 255, 210 / 255, OLD_ALPHA))
    end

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
    if descText then
        descText:SetText(table.concat({ card.desc or '', card.meta or '', card.note or '' }, '\n'))
    end
end

function PangMenStoryView:StyleCard(index, picked)
    local fill = index == 1 and self.job1Fill or self.job2Fill
    local border = index == 1 and self.job1Border or self.job2Border
    if fill then fill:SetColor(picked and CARD_BG_PICKED or CARD_BG) end
    if border then border:SetColor(picked and GOLD2 or LINE) end
end

function PangMenStoryView:Pick(index)
    local card = self.cards[index]
    if not card then return end
    self.pickedIndex = index
    self.picked = card
    self:RenderJob(1, self.cards[1])
    self:RenderJob(2, self.cards[2])
    self:StyleCard(1, index == 1)
    self:StyleCard(2, index == 2)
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
