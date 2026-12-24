--[[
-- 麻将 MahjongSettings - 控制器（全 Lua 化）
-- 玩家名/高亮模式走 MahjongData，音乐/音效走框架 Setting + SoundComponent 静音分组。
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local MahjongSettingsCtrl = BaseClass("MahjongSettingsCtrl", UIBaseCtrl)

local function Data()
    local g = MahjongGame.GetInstance()
    return g and g:GetData() or nil
end

-- SoundGround 在当前 EnumType 中已注释，分组名与 SoundComponent 保持一致
local GROUP_MUSIC = "Music"
local GROUP_EFFECT = "Effect"

function MahjongSettingsCtrl:__init()
end

function MahjongSettingsCtrl:GetPlayerName()
    local d = Data()
    return d and d:GetFullName() or ""
end

function MahjongSettingsCtrl:GetAvatarIndex()
    local d = Data()
    return d and d:GetAvatarIndex() or 0
end

--- 切换高亮模式（写 MahjongData.freeHighlight 并即时刷新棋盘）
function MahjongSettingsCtrl:ToggleHighlight()
    local d = Data()
    if d then d:SetFreeHighlight(not d:IsFreeHighlight()) end
    local g = MahjongGame.GetInstance()
    if g then g:RefreshHighlight() end
end

function MahjongSettingsCtrl:IsHighlightOn()
    local d = Data()
    return d and d:IsFreeHighlight() or false
end

function MahjongSettingsCtrl:EditProfile()
    UIManager:GetInstance():OpenWindow(UIWindowNames.MahjongProfile)
end

function MahjongSettingsCtrl:OpenTheme()
    UIManager:GetInstance():OpenWindow(UIWindowNames.MahjongTheme)
end

function MahjongSettingsCtrl:OpenAbout()
    UIUtil.ShowTips("Grand Mahjong - Match two free tiles to clear the board.")
    EventManager:GetInstance():Broadcast(EventId.MahjongOpenAbout)
end

function MahjongSettingsCtrl:RestartLevel()
    local g = MahjongGame.GetInstance()
    if g then g:RestartLevel() end
    self:CloseSelf()
end

function MahjongSettingsCtrl:IsMusicOn()
    return Setting:GetPublicBool(SettingKeys.BG_MUSIC_ON, true)
end

function MahjongSettingsCtrl:IsSoundOn()
    return Setting:GetPublicBool(SettingKeys.EFFECT_MUSIC_ON, true)
end

function MahjongSettingsCtrl:ToggleMusic()
    local on = not self:IsMusicOn()
    Setting:SetPublicBool(SettingKeys.BG_MUSIC_ON, on)
    CS.GameEntry.Sound:SetSoundGroupMute(GROUP_MUSIC, not on)
    EventManager:GetInstance():Broadcast(EventId.MahjongToggleMusic, on)
end

function MahjongSettingsCtrl:ToggleSound()
    local on = not self:IsSoundOn()
    Setting:SetPublicBool(SettingKeys.EFFECT_MUSIC_ON, on)
    CS.GameEntry.Sound:SetSoundGroupMute(GROUP_EFFECT, not on)
    EventManager:GetInstance():Broadcast(EventId.MahjongToggleSound, on)
end

--- 关闭自身
function MahjongSettingsCtrl:CloseSelf()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongSettings)
end

return MahjongSettingsCtrl
