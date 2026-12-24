--[[
-- 麻将 成就弹窗 - 视图
-- 节点路径对应干净副本 MahjongAchievements.prefab（由源 prefab 剔除 C# 控制器后的副本）
--]]
local MahjongAchievementsView = BaseClass("MahjongAchievementsView", UIBaseView)
local base = UIBaseView

function MahjongAchievementsView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function MahjongAchievementsView:ComponentDefine()
    self.titleText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/Panel/TextTitle")
    self.linesContainer = self:AddComponent(UIBaseContainer, "GuiMask/Panel/TasksScroll/ViewPort/LinesParent")
    self.closeBtn = self:AddComponent(UIButton, "GuiMask/Panel/ButtonClose")
    self.closeBtn:SetOnClick(BindCallback(self, self.OnCloseClick))
end

function MahjongAchievementsView:DataDefine()
end

function MahjongAchievementsView:DataDestroy()
end

function MahjongAchievementsView:OnEnable()
    base.OnEnable(self)
    self:RefreshWindow()
    SoundUtil.PlayEffect(SoundAssets.Mahjong_GetStar)
end

--- 刷新窗口数据（桥接 C# 核心层）
function MahjongAchievementsView:RefreshWindow()
    if self.titleText then
        self.titleText:SetText("ACHIEVEMENTS")
    end
end

function MahjongAchievementsView:OnCloseClick()
    self.ctrl:CloseSelf()
end
function MahjongAchievementsView:OnAddListener()
    base.OnAddListener(self)
end

function MahjongAchievementsView:OnRemoveListener()
    base.OnRemoveListener(self)
    self:RemoveAllUIListeners()
end

function MahjongAchievementsView:OnDisable()
    base.OnDisable(self)
end

function MahjongAchievementsView:OnDestroy()
    self:DataDestroy()
    base.OnDestroy(self)
end

return MahjongAchievementsView
