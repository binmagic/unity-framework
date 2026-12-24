--[[
-- 麻将 MahjongProfile - 控制器（全 Lua 化）
-- 玩家名/头像从 MahjongGame.data（MahjongData）读写，兼容原 PlayerPrefs key。
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local MahjongProfileCtrl = BaseClass("MahjongProfileCtrl", UIBaseCtrl)

local function Data()
    local g = MahjongGame.GetInstance()
    return g and g:GetData() or nil
end

function MahjongProfileCtrl:__init()
    self.selectedAvatar = nil
end

function MahjongProfileCtrl:GetPlayerName()
    local d = Data()
    return d and d:GetFullName() or ""
end

function MahjongProfileCtrl:GetAvatarIndex()
    if self.selectedAvatar then return self.selectedAvatar end
    local d = Data()
    return d and d:GetAvatarIndex() or 0
end

--- 预览选择头像（未保存）
function MahjongProfileCtrl:SelectAvatar(idx)
    self.selectedAvatar = idx
end

--- 保存资料（名字 + 头像）
function MahjongProfileCtrl:Save(name)
    local d = Data()
    if d then
        if name and name ~= "" then d:SetFullName(name) end
        d:SetAvatarIndex(self:GetAvatarIndex())
    end
    EventManager:GetInstance():Broadcast(EventId.MahjongSaveProfile)
    self:CloseSelf()
end

--- 关闭自身
function MahjongProfileCtrl:CloseSelf()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongProfile)
end

return MahjongProfileCtrl
