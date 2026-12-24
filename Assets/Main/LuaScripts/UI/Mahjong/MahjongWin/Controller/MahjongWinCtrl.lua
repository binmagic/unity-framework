--[[
-- 麻将胜利弹窗 - 控制器（全 Lua 化）
-- 数据来自 MahjongGame 单例（全 Lua 玩法权威），不再桥接 C# Holder。
--]]

local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local MahjongWinCtrl = BaseClass("MahjongWinCtrl", UIBaseCtrl)

local function Game() return MahjongGame.GetInstance() end

function MahjongWinCtrl:__init()
end

--- 当前分数
function MahjongWinCtrl:GetScore()
    local g = Game()
    return g and g:GetScore() or 0
end

--- 平均分（按已消除配对数估算，取数据层 MaxLevelScore/匹配数的均分）
function MahjongWinCtrl:GetAverageScore()
    local g = Game()
    if not g then return 0 end
    local lv = g:GetCurrentLevel()
    local max = g.data:GetMaxLevelScore(20)
    if max <= 0 then return 0 end
    return math.floor(g:GetScore() / max * 100) / 100
end

--- 当前关卡（对外 1-based）
function MahjongWinCtrl:GetCurrentLevel()
    local g = Game()
    return g and g:GetCurrentLevel() or 1
end

--- 下一关：玩法层重载下一关
function MahjongWinCtrl:NextLevel()
    local g = Game()
    if g then g:Restart() end
    EventManager:GetInstance():Broadcast(EventId.MahjongNextLevel)
    self:CloseSelf()
end

--- 返回地图：通知游戏页切回地图场景
function MahjongWinCtrl:BackToMap()
    EventManager:GetInstance():Broadcast(EventId.MahjongBackToMap)
    self:CloseSelf()
end

--- 关闭自身
function MahjongWinCtrl:CloseSelf()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongWin)
end

return MahjongWinCtrl
