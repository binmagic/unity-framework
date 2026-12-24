--[[
-- 麻将 MahjongProfile - 控制器（全 Lua 化）
-- 玩家资料从 MahjongGame.data（MahjongData）读取，不再桥接 C# Holder。
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local MahjongProfileCtrl = BaseClass("MahjongProfileCtrl", UIBaseCtrl)

local function Data()
    local g = MahjongGame.GetInstance()
    return g and g:GetData() or nil
end

function MahjongProfileCtrl:__init()
end

function MahjongProfileCtrl:GetPlayerName()
    local d = Data()
    return d and d:GetFullName() or ""
end

function MahjongProfileCtrl:GetAvatarIndex()
    local d = Data()
    return d and d:GetAvatarIndex() or 0
end

--- 保存资料（头像/名字）
function MahjongProfileCtrl:Save()
    local d = Data()
    if d then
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
