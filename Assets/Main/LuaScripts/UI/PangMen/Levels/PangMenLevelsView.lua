--[[
-- [INPUT]: 依赖 UIBaseView/UIButton/UITextMeshProUGUIEx、PangMenLevelsModel、PangMenGame
-- [OUTPUT]: 展示破境/黄粱关卡行，点击进入准备界面
-- [POS]: 选关视图层，对应 H5 lobby.js 开始游戏与黄粱幻境列表
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"
local PangMenLevelsModel = require "UI.PangMen.Levels.PangMenLevelsModel"

local PangMenLevelsView = BaseClass("PangMenLevelsView", UIBaseView)
local base = UIBaseView

function PangMenLevelsView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function PangMenLevelsView:ComponentDefine()
    self.titleText = self:AddComponent(UITextMeshProUGUIEx, "TitleText")
    self.row1Btn = self:AddComponent(UIButton, "Row1Btn")
    self.row2Btn = self:AddComponent(UIButton, "Row2Btn")
    self.row3Btn = self:AddComponent(UIButton, "Row3Btn")
    self.row1Name = self:AddComponent(UITextMeshProUGUIEx, "Row1Btn/Row1Name")
    self.row1Sub = self:AddComponent(UITextMeshProUGUIEx, "Row1Btn/Row1Sub")
    self.row2Name = self:AddComponent(UITextMeshProUGUIEx, "Row2Btn/Row2Name")
    self.row2Sub = self:AddComponent(UITextMeshProUGUIEx, "Row2Btn/Row2Sub")
    self.row3Name = self:AddComponent(UITextMeshProUGUIEx, "Row3Btn/Row3Name")
    self.row3Sub = self:AddComponent(UITextMeshProUGUIEx, "Row3Btn/Row3Sub")
    self.backBtn = self:AddComponent(UIButton, "BackBtn")

    self.row1Btn:SetOnClick(BindCallback(self, self.OnRow1Click))
    self.row2Btn:SetOnClick(BindCallback(self, self.OnRow2Click))
    self.row3Btn:SetOnClick(BindCallback(self, self.OnRow3Click))
    self.backBtn:SetOnClick(BindCallback(self, self.OnBackClick))
end

function PangMenLevelsView:DataDefine()
    self.rowLevelIds = {}
end

function PangMenLevelsView:OnEnable()
    base.OnEnable(self)
    self:RefreshView()
end

function PangMenLevelsView:RefreshView()
    local game = PangMenGame:GetInstance()
    local rows = PangMenLevelsModel.rows(game.cfg, game.profile)
    self.titleText:SetText('开始游戏')
    self.rowLevelIds = {}
    self:RenderRow(1, self.row1Btn, self.row1Name, self.row1Sub, rows[1])
    self:RenderRow(2, self.row2Btn, self.row2Name, self.row2Sub, rows[2])
    self:RenderRow(3, self.row3Btn, self.row3Name, self.row3Sub, rows[3])
end

function PangMenLevelsView:RenderRow(index, btn, nameText, subText, row)
    if not row then
        if btn then btn:SetActive(false) end
        self.rowLevelIds[index] = nil
        return
    end
    if btn then
        btn:SetActive(true)
        btn:SetInteractable(row.enabled ~= false)
    end
    if nameText then nameText:SetText(row.name or '') end
    if subText then subText:SetText(row.sub or '') end
    self.rowLevelIds[index] = row.levelId
end

function PangMenLevelsView:Pick(index)
    local levelId = self.rowLevelIds[index]
    if levelId then
        self.ctrl:PickLevel(levelId)
    end
end

function PangMenLevelsView:OnRow1Click()
    self:Pick(1)
end

function PangMenLevelsView:OnRow2Click()
    self:Pick(2)
end

function PangMenLevelsView:OnRow3Click()
    self:Pick(3)
end

function PangMenLevelsView:OnBackClick()
    self.ctrl:Back()
end

return PangMenLevelsView
