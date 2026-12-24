--[[
-- 麻将 设置弹窗 - 视图
-- 节点路径对应干净副本 MahjongSettings.prefab（由源 prefab 剔除 C# 控制器后的副本）
--]]
local MahjongSettingsView = BaseClass("MahjongSettingsView", UIBaseView)
local base = UIBaseView

function MahjongSettingsView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function MahjongSettingsView:ComponentDefine()
    self.titleText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/SettingsPanel/TextTitle")
    self.nameText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/SettingsPanel/PlayerNamePanel/TextName")
    self.highlightText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/SettingsPanel/TextHighlight")
    self.closeBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/ButtonClose")
    self.editBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/ButtonEdit")
    self.highlightBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/ButtonHighlight")
    self.restartBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/Buttons/ButtonRestart")
    self.aboutBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/Buttons/ButtonAbout")
    self.themeBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/Buttons/ButtonTheme")
    self.musicBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/SoundGUIController/ButtonMusic")
    self.soundBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/SoundGUIController/ButtonSound")
    self.closeBtn:SetOnClick(BindCallback(self, self.OnCloseClick))
    self.editBtn:SetOnClick(BindCallback(self, self.OnEditClick))
    self.highlightBtn:SetOnClick(BindCallback(self, self.OnHighlightClick))
    self.restartBtn:SetOnClick(BindCallback(self, self.OnRestartClick))
    self.aboutBtn:SetOnClick(BindCallback(self, self.OnAboutClick))
    self.themeBtn:SetOnClick(BindCallback(self, self.OnThemeClick))
    self.musicBtn:SetOnClick(BindCallback(self, self.OnMusicClick))
    self.soundBtn:SetOnClick(BindCallback(self, self.OnSoundClick))
end

function MahjongSettingsView:DataDefine()
end

function MahjongSettingsView:DataDestroy()
end

function MahjongSettingsView:OnEnable()
    base.OnEnable(self)
    self:RefreshWindow()
    SoundUtil.PlayEffect(SoundAssets.Mahjong_PopUpOpen)
end

--- 刷新窗口数据（桥接 C# 核心层）
function MahjongSettingsView:RefreshWindow()
    if self.titleText then
        self.titleText:SetText("SETTINGS")
    end
    local name = self.ctrl:GetPlayerName()
    if self.nameText then
        self.nameText:SetText(name or "")
    end
end

function MahjongSettingsView:OnCloseClick()
    self.ctrl:CloseSelf()
end

function MahjongSettingsView:OnEditClick()
    self.ctrl:EditProfile()
end

function MahjongSettingsView:OnHighlightClick()
    self.ctrl:ToggleHighlight()
end

function MahjongSettingsView:OnRestartClick()
    self.ctrl:RestartLevel()
end

function MahjongSettingsView:OnAboutClick()
    self.ctrl:OpenAbout()
end

function MahjongSettingsView:OnThemeClick()
    self.ctrl:OpenTheme()
end

function MahjongSettingsView:OnMusicClick()
    self.ctrl:ToggleMusic()
end

function MahjongSettingsView:OnSoundClick()
    self.ctrl:ToggleSound()
end
function MahjongSettingsView:OnAddListener()
    base.OnAddListener(self)
end

function MahjongSettingsView:OnRemoveListener()
    base.OnRemoveListener(self)
    self:RemoveAllUIListeners()
end

function MahjongSettingsView:OnDisable()
    base.OnDisable(self)
end

function MahjongSettingsView:OnDestroy()
    self:DataDestroy()
    base.OnDestroy(self)
end

return MahjongSettingsView
