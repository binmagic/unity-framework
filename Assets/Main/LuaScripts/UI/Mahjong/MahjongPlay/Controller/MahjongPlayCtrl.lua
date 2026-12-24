--[[
-- 麻将游戏内页 - 控制器（全 Lua 化）
-- 数据来自 MahjongGame 单例（全 Lua 玩法权威），不再桥接 C# Holder。
-- 提示/洗牌/撤销等操作直接驱动 MahjongGame，胜负弹窗由事件驱动。
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local MahjongPlayCtrl = BaseClass("MahjongPlayCtrl", UIBaseCtrl)

local function Game() return MahjongGame.GetInstance() end

function MahjongPlayCtrl:__init()
end

--- 提示次数
function MahjongPlayCtrl:GetHintCount()
    local g = Game()
    return g and g:GetHintCount() or 0
end

--- 洗牌次数
function MahjongPlayCtrl:GetShuffleCount()
    local g = Game()
    return g and g:GetShuffleCount() or 0
end

--- 撤销次数（可撤销步数）
function MahjongPlayCtrl:GetUndoCount()
    local g = Game()
    return g and g:GetUndoCount() or 0
end

--- 金币
function MahjongPlayCtrl:GetCoins()
    local g = Game()
    return g and g:GetCoins() or 0
end

--- 当前分数
function MahjongPlayCtrl:GetScore()
    local g = Game()
    return g and g:GetScore() or 0
end

--- 当前关卡（1-based）
function MahjongPlayCtrl:GetCurrentLevel()
    local g = Game()
    return g and g:GetCurrentLevel() or 1
end

--- 当前可配对数
function MahjongPlayCtrl:GetPossibleMatches()
    local g = Game()
    return g and g:GetPossibleMatches() or 0
end

--- 使用提示（直接驱动玩法）
function MahjongPlayCtrl:UseHint()
    local g = Game()
    if g then g:UseHint() end
end

--- 使用洗牌（直接驱动玩法）
function MahjongPlayCtrl:UseShuffle()
    local g = Game()
    if g then g:UseShuffle() end
end

--- 撤销
function MahjongPlayCtrl:Undo()
    local g = Game()
    if g then g:Undo() end
end

--- 打开设置窗口
function MahjongPlayCtrl:OpenSettings()
    UIManager:GetInstance():OpenWindow(UIWindowNames.MahjongSettings)
end

--- 打开胜利弹窗
function MahjongPlayCtrl:OpenWin()
    UIManager:GetInstance():OpenWindow(UIWindowNames.MahjongWin)
end

--- 打开失败弹窗
function MahjongPlayCtrl:OpenLose()
    UIManager:GetInstance():OpenWindow(UIWindowNames.MahjongLose)
end

--- 返回地图：关闭游戏内页并打开地图/主界面
function MahjongPlayCtrl:BackToMap()
    self:CloseSelf()
    EventManager:GetInstance():Broadcast(EventId.MahjongBackToMap)
    UIManager:GetInstance():OpenWindow(UIWindowNames.MahjongMain)
end

--- 关闭自身
function MahjongPlayCtrl:CloseSelf()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongPlay)
end

return MahjongPlayCtrl
