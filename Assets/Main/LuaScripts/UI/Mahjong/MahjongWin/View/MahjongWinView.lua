--[[
-- 麻将胜利弹窗 - 视图
-- 节点路径对应 MahjongWin.prefab（由 WinPU.prefab 剔除 C# 控制器后的干净副本）
--
-- 节点结构：
--   GuiMask/Panel/Greeting            问候语
--   GuiMask/Panel/TextScore/TextScoreCount   分数
--   GuiMask/Panel/ButtonNextLevel/TextNextLevel   下一关文字（ButtonNextLevel 子节点）
--   GuiMask/Panel/ButtonNextLevel     下一关按钮
--]]
local MahjongWinView = BaseClass("MahjongWinView", UIBaseView)
local base = UIBaseView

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

--- 刷新窗口数据（桥接 C# 层读取分数/关卡）
function MahjongWinView:RefreshWindow()
    local score = self.ctrl:GetScore()
    local level = self.ctrl:GetCurrentLevel()

    if self.scoreText then
        self.scoreText:SetText(tostring(score))
    end
    if self.greetingText then
        self.greetingText:SetText("EXCEPTIONAL!")
    end
    if self.nextLevelText then
        self.nextLevelText:SetText("Level " .. tostring(level + 1))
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
