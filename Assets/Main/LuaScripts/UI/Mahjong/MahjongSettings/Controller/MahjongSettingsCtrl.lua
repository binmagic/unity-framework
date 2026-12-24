--[[
-- 麻将 MahjongSettings - 控制器（全 Lua 化）
-- 玩家名/高亮模式从 MahjongData 读写，不再桥接 C# Holder/GameBoard。
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local MahjongSettingsCtrl = BaseClass("MahjongSettingsCtrl", UIBaseCtrl)

local function Data()
    local g = MahjongGame.GetInstance()
    return g and g:GetData() or nil
end

function MahjongSettingsCtrl:__init()
end

function MahjongSettingsCtrl:GetPlayerName()
    local d = Data()
    return d and d:GetFullName() or ""
end

--- 切换高亮模式（写 MahjongData.freeHighlight）
function MahjongSettingsCtrl:ToggleHighlight()
    local d = Data()
    if d then d:SetFreeHighlight(not d:IsFreeHighlight()) end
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
    EventManager:GetInstance():Broadcast(EventId.MahjongOpenAbout)
end

function MahjongSettingsCtrl:RestartLevel()
    local g = MahjongGame.GetInstance()
    if g then g:Restart() end
    self:CloseSelf()
end

function MahjongSettingsCtrl:ToggleMusic()
    EventManager:GetInstance():Broadcast(EventId.MahjongToggleMusic)
end

function MahjongSettingsCtrl:ToggleSound()
    EventManager:GetInstance():Broadcast(EventId.MahjongToggleSound)
end

--- 关闭自身
function MahjongSettingsCtrl:CloseSelf()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongSettings)
end

return MahjongSettingsCtrl
