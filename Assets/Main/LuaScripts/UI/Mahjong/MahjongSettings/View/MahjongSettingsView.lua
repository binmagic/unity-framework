--[[
-- 麻将 设置弹窗 - 视图
-- 音乐/音效/可选牌高亮三个开关同步 Radio Button On/Off 贴图与 On/Off 文案；
-- 玩家名与头像从 MahjongData 读取。
--]]
local Assets = require "DataCenter.Mahjong.MahjongAssets"
local MahjongSettingsView = BaseClass("MahjongSettingsView", UIBaseView)
local base = UIBaseView

local SPRITE_ON  = "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Radio Button On.png"
local SPRITE_OFF = "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Radio Button Off.png"

local function SetToggle(img, txt, on)
    if img then img:LoadSprite(on and SPRITE_ON or SPRITE_OFF) end
    if txt then txt:SetText(on and "On" or "Off") end
end

function MahjongSettingsView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function MahjongSettingsView:ComponentDefine()
    self.titleText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/SettingsPanel/TextTitle")
    self.nameText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/SettingsPanel/PlayerNamePanel/TextName")
    self.avatarImg = self:AddComponent(UIImage, "GuiMask/SettingsPanel/ImageButton/MaskAvatar/ImageAvatar")
    self.highlightText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/SettingsPanel/TextHighlight")
    self.closeBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/ButtonClose")
    self.editBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/ButtonEdit")
    self.highlightBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/ButtonHighlight")
    self.restartBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/Buttons/ButtonRestart")
    self.aboutBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/Buttons/ButtonAbout")
    self.themeBtn = self:AddComponent(UIButton, "GuiMask/SettingsPanel/Buttons/ButtonTheme")
    local soundRoot = "GuiMask/SettingsPanel/SoundGUIController/"
    self.musicBtn = self:AddComponent(UIButton, soundRoot .. "ButtonMusic")
    self.soundBtn = self:AddComponent(UIButton, soundRoot .. "ButtonSound")

    self.highlightBtnImg = self:AddComponent(UIImage, "GuiMask/SettingsPanel/ButtonHighlight")
    self.highlightBtnTxt = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/SettingsPanel/ButtonHighlight/Text")
    self.musicBtnImg = self:AddComponent(UIImage, soundRoot .. "ButtonMusic")
    self.musicBtnTxt = self:AddComponent(UITextMeshProUGUIEx, soundRoot .. "ButtonMusic/Text")
    self.soundBtnImg = self:AddComponent(UIImage, soundRoot .. "ButtonSound")
    self.soundBtnTxt = self:AddComponent(UITextMeshProUGUIEx, soundRoot .. "ButtonSound/Text")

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

--- 刷新窗口数据
function MahjongSettingsView:RefreshWindow()
    if self.titleText then self.titleText:SetText("SETTINGS") end
    local name = self.ctrl:GetPlayerName()
    if self.nameText then self.nameText:SetText(name or "") end
    if self.avatarImg then
        self.avatarImg:LoadSprite(Assets.GetAvatarPath(self.ctrl:GetAvatarIndex()))
    end
    SetToggle(self.highlightBtnImg, self.highlightBtnTxt, self.ctrl:IsHighlightOn())
    SetToggle(self.musicBtnImg, self.musicBtnTxt, self.ctrl:IsMusicOn())
    SetToggle(self.soundBtnImg, self.soundBtnTxt, self.ctrl:IsSoundOn())
end

function MahjongSettingsView:OnCloseClick()
    self.ctrl:CloseSelf()
end

function MahjongSettingsView:OnEditClick()
    self.ctrl:EditProfile()
end

function MahjongSettingsView:OnHighlightClick()
    self.ctrl:ToggleHighlight()
    self:RefreshWindow()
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
    self:RefreshWindow()
end

function MahjongSettingsView:OnSoundClick()
    self.ctrl:ToggleSound()
    self:RefreshWindow()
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
