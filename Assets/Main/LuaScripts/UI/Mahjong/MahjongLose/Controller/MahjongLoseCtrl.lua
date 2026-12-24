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

--- 失败原因："tray"（牌槽满）/ "nomoves"（无安全可点牌）
function MahjongLoseCtrl:GetLoseReason()
    local g = Game()
    return g and g:GetLoseReason() or nil
end

--- 洗牌：消费一次洗牌机会并通知棋盘；成功才关窗（否则局面无法继续）
function MahjongLoseCtrl:Shuffle()
    local g = Game()
    local ok = g and g:UseShuffle() or false
    if ok then
        EventManager:GetInstance():Broadcast(EventId.MahjongShuffle)
        self:CloseSelf()
    end
    return ok
end

--- 重开当前关卡
function MahjongLoseCtrl:RestartLevel()
    local g = Game()
    if g then g:RestartLevel() end
    self:CloseSelf()
end

--- 关闭失败窗：自动回退最后一次点牌，让牌槽腾出空位、局面可以继续
--- 返回是否成功恢复（无快照可退时保持暂停，需要重开本关）
function MahjongLoseCtrl:CloseSelf()
    local g = Game()
    local resumed = true
    if g and g:IsPaused() then
        resumed = g:ResumeAfterLose() or false
    end
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongLose)
    if not resumed then
        UIUtil.ShowTips("No moves left, please restart the level")
    end
    return resumed
end

return MahjongLoseCtrl
