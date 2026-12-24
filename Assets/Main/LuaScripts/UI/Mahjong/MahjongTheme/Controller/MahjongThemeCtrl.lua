--[[
-- 麻将 MahjongTheme - 控制器（全 Lua 化）
-- 主题索引读写 MahjongData，选择时实时预览，确认后落库并刷新棋盘牌面。
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local Assets = require "DataCenter.Mahjong.MahjongAssets"
local MahjongThemeCtrl = BaseClass("MahjongThemeCtrl", UIBaseCtrl)

local function Game() return MahjongGame.GetInstance() end
local function Data()
    local g = Game()
    return g and g:GetData() or nil
end

function MahjongThemeCtrl:__init()
    self.selectedIndex = nil
end

function MahjongThemeCtrl:GetThemeList()
    return Assets.GetThemes()
end

function MahjongThemeCtrl:GetThemeIndex()
    if self.selectedIndex then return self.selectedIndex end
    local d = Data()
    return d and d:GetThemeIndex() or 0
end

--- 选择主题：实时预览当前棋盘，不落库
function MahjongThemeCtrl:SelectTheme(idx)
    self.selectedIndex = idx
    local g = Game()
    if g then g:ApplyTheme(idx, true) end
end

--- 确认主题：落库并广播
function MahjongThemeCtrl:Confirm()
    local idx = self:GetThemeIndex()
    local g = Game()
    if g then g:ApplyTheme(idx, false) end
    self:CloseSelf()
end

--- 关闭自身：取消预览，恢复已保存主题
function MahjongThemeCtrl:CloseSelf()
    local d = Data()
    local g = Game()
    if d and g and self.selectedIndex then
        g:ApplyTheme(d:GetThemeIndex(), true)
    end
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongTheme)
end

return MahjongThemeCtrl
