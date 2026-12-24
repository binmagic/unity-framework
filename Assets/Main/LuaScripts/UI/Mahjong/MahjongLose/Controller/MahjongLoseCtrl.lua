--[[
-- 麻将 MahjongLose - 控制器（全 Lua 化）
-- 洗牌次数从 MahjongData 读取，动作驱动 MahjongGame，不再桥接 C# Holder。
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local MahjongLoseCtrl = BaseClass("MahjongLoseCtrl", UIBaseCtrl)

local function Game() return MahjongGame.GetInstance() end

function MahjongLoseCtrl:__init()
end

function MahjongLoseCtrl:GetShuffleCount()
    local g = Game()
    return g and g:GetShuffleCount() or 0
end

--- 洗牌：消费一次洗牌机会并通知棋盘
function MahjongLoseCtrl:Shuffle()
    local g = Game()
    if g then g:UseShuffle() end
    EventManager:GetInstance():Broadcast(EventId.MahjongShuffle)
    self:CloseSelf()
end

--- 重开当前关卡
function MahjongLoseCtrl:RestartLevel()
    local g = Game()
    if g then g:RestartLevel() end
    self:CloseSelf()
end

--- 关闭自身
function MahjongLoseCtrl:CloseSelf()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongLose)
end

return MahjongLoseCtrl
