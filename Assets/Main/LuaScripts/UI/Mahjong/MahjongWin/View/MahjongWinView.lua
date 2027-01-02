--[[
-- 麻将胜利弹窗 - 视图
-- 节点路径对应 MahjongWin.prefab（由 WinPU.prefab 剔除 C# 控制器后的干净副本）
--
-- 节点结构：
--   GuiMask/Panel/Greeting            问候语
--   GuiMask/Panel/TextScore/TextScoreCount   分数
--   GuiMask/Panel/ButtonNextLevel/TextNextLevel   下一关文字（ButtonNextLevel 子节点）
--   GuiMask/Panel/ButtonNextLevel     下一关按钮
--   GuiMask/Panel/Stars/Star1..Star3   星级图标（可选节点，按 stars 显隐）
--]]
local MahjongWinView = BaseClass("MahjongWinView", UIBaseView)
local base = UIBaseView

local GREETING_BY_STAR = {
    [1] = "GOOD!",
    [2] = "GREAT!",
    [3] = "EXCEPTIONAL!",
}

function MahjongWinView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function MahjongWinView:ComponentDefine()
    self.greetingText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/Panel/Greeting")
    self.scoreText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/Panel/TextScore/TextScoreCount")
    self.nextLevelText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/Panel/ButtonNextLevel/TextNextLevel")
    self.nextBtn = self:AddComponent(UIButton, "GuiMask/Panel/ButtonNextLevel")

    -- 星级图标为可选节点：prefab 未补节点时保持 nil，仅不显示星标，不影响结算与存档
    self.starIcons = {}
    for i = 1, 3 do
        local ok, icon = pcall(function()
            return self:AddComponent(UIImage, "GuiMask/Panel/Stars/Star" .. i)
        end)
        if ok then self.starIcons[i] = icon end
    end

    self.nextBtn:SetOnClick(BindCallback(self, self.OnNextClick))
end

function MahjongWinView:DataDefine()
end

function MahjongWinView:DataDestroy()
end

function MahjongWinView:OnEnable()
    base.OnEnable(self)
    self:RefreshWindow()
    SoundUtil.PlayEffect(SoundAssets.Mahjong_Win)
end

--- 刷新窗口数据（分数 / 星级 / 关卡或挑战奖杯）
function MahjongWinView:RefreshWindow()
    local score = self.ctrl:GetScore()
    local stars = self.ctrl:GetStars() or 0
    local isChallenge = self.ctrl:IsChallenge()
    local challengeResult = isChallenge and self.ctrl:GetChallengeResult() or nil

    if self.scoreText then
        self.scoreText:SetText(tostring(score))
    end
    if self.greetingText then
        if isChallenge and challengeResult and challengeResult.newBadge then
            self.greetingText:SetText("MONTHLY BADGE!")
        else
            self.greetingText:SetText(GREETING_BY_STAR[stars] or "EXCEPTIONAL!")
        end
    end
    for i, icon in ipairs(self.starIcons or {}) do
        if icon then icon:SetActive(i <= stars) end
    end
    if self.nextLevelText then
        if isChallenge then
            local newTrophy = challengeResult and challengeResult.newTrophy
            self.nextLevelText:SetText(newTrophy and "奖杯已获得" or "已收集")
        else
            local level = self.ctrl:GetCurrentLevel()
            self.nextLevelText:SetText("Level " .. tostring(level + 1))
        end
    end
end

function MahjongWinView:OnNextClick()
    self.ctrl:NextLevel()
end

function MahjongWinView:OnAddListener()
    base.OnAddListener(self)
end

function MahjongWinView:OnRemoveListener()
    base.OnRemoveListener(self)
    self:RemoveAllUIListeners()
end

function MahjongWinView:OnDisable()
    base.OnDisable(self)
end

function MahjongWinView:OnDestroy()
    self:DataDestroy()
    base.OnDestroy(self)
end

return MahjongWinView
