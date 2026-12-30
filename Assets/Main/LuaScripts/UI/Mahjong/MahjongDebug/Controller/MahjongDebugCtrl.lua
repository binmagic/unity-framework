--[[
-- 麻将 Debug 面板 - 控制器
-- 调试功能入口：直接驱动 MahjongGame（玩法权威），保持 View → Ctrl → Manager 的 MVC 流程。
-- 当前提供：
--   ClearTopLayer    清理：清除棋盘最高层的所有牌
--   AddLayer         新建：按牌板规则在最高层之上再加一层
--   RefreshTopLayer  刷新：重新生成最高层所有牌的图案（改牌对象，不是只换 UI 贴图）
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local MahjongDebugCtrl = BaseClass("MahjongDebugCtrl", UIBaseCtrl)

local function Game() return MahjongGame.GetInstance() end

function MahjongDebugCtrl:__init()
end

--- 清理：清除最高层的所有牌；返回被清除的张数
function MahjongDebugCtrl:ClearTopLayer()
    local g = Game()
    if not g then return 0 end
    return g:DebugClearTopLayer() or 0
end

--- 新建：按牌板规则在最高层之上新增一层；返回新增的张数
function MahjongDebugCtrl:AddLayer()
    local g = Game()
    if not g then return 0 end
    return g:DebugAddLayer() or 0
end

--- 刷新：重新生成最高层所有牌的图案；返回被改写的张数
function MahjongDebugCtrl:RefreshTopLayer()
    local g = Game()
    if not g then return 0 end
    return g:DebugRefreshTopLayer() or 0
end

return MahjongDebugCtrl
