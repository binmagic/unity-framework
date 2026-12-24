--[[
-- 麻将 MahjongTheme - 控制器（全 Lua 化）
-- 主题索引读写 MahjongData，不再桥接 C# GameThemesHolder。
-- 注：真正换肤由 MahjongAssets 主题 sprite 表切换（当前仅经典主题），
--     这里记录索引并广播事件，供后续多主题扩展。
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local MahjongThemeCtrl = BaseClass("MahjongThemeCtrl", UIBaseCtrl)

local function Data()
    local g = MahjongGame.GetInstance()
    return g and g:GetData() or nil
end

function MahjongThemeCtrl:__init()
    self.selectedIndex = nil
end

function MahjongThemeCtrl:GetThemeIndex()
    if self.selectedIndex then return self.selectedIndex end
    local d = Data()
    return d and d:GetThemeIndex() or 0
end

--- 选择主题（由 View 的按钮调用）
function MahjongThemeCtrl:SelectTheme(idx)
    self.selectedIndex = idx
end

--- 确认主题：落库并广播
function MahjongThemeCtrl:Confirm()
    local idx = self:GetThemeIndex()
    local d = Data()
    if d then d:SetThemeIndex(idx) end
    EventManager:GetInstance():Broadcast(EventId.MahjongThemeChanged, idx)
    self:CloseSelf()
end

--- 关闭自身
function MahjongThemeCtrl:CloseSelf()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongTheme)
end

return MahjongThemeCtrl
