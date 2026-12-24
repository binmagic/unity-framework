--[[
-- 麻将 主题弹窗 - 视图
-- 节点路径对应干净副本 MahjongTheme.prefab（由源 prefab 剔除 C# 控制器后的副本）
--]]
local MahjongThemeView = BaseClass("MahjongThemeView", UIBaseView)
local base = UIBaseView

function MahjongThemeView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function MahjongThemeView:ComponentDefine()
    self.captionText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/Panel/TextCaption")
    self.themesContainer = self:AddComponent(UIBaseContainer, "GuiMask/Panel/ThemesButtons")
    self.closeBtn = self:AddComponent(UIButton, "GuiMask/Panel/ButtonClose")
    self.confirmBtn = self:AddComponent(UIButton, "GuiMask/Panel/ButtonConfirm")
    self.closeBtn:SetOnClick(BindCallback(self, self.OnCloseClick))
    self.confirmBtn:SetOnClick(BindCallback(self, self.OnConfirmClick))
end

function MahjongThemeView:DataDefine()
end

function MahjongThemeView:DataDestroy()
end

function MahjongThemeView:OnEnable()
    base.OnEnable(self)
    self:RefreshWindow()
    SoundUtil.PlayEffect(SoundAssets.Mahjong_PopUpClick)
end

--- 刷新窗口数据（桥接 C# 核心层）
function MahjongThemeView:RefreshWindow()
    if self.captionText then
        self.captionText:SetText("THEMES")
    end
end

function MahjongThemeView:OnCloseClick()
    self.ctrl:CloseSelf()
end

function MahjongThemeView:OnConfirmClick()
    self.ctrl:Confirm()
end
function MahjongThemeView:OnAddListener()
    base.OnAddListener(self)
end

function MahjongThemeView:OnRemoveListener()
    base.OnRemoveListener(self)
    self:RemoveAllUIListeners()
end

function MahjongThemeView:OnDisable()
    base.OnDisable(self)
end

function MahjongThemeView:OnDestroy()
    self:DataDestroy()
    base.OnDestroy(self)
end

return MahjongThemeView
