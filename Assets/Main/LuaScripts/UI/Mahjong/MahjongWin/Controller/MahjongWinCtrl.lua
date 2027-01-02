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

--- 平均每步配对得分（总分 / 实际配对次数）
function MahjongWinCtrl:GetAverageScore()
    local g = Game()
    if not g then return 0 end
    local count = g:GetMatchCount()
    if count <= 0 then return 0 end
    return math.floor(g:GetScore() / count)
end

--- 本关结算星级（0..3，来自 MahjongGame:OnWin 的结果）
function MahjongWinCtrl:GetStars()
    local g = Game()
    return g and g:GetStars() or 0
end

--- 当前关卡（对外 1-based）
function MahjongWinCtrl:GetCurrentLevel()
    local g = Game()
    return g and g:GetCurrentLevel() or 1
end

--- 是否挑战态
function MahjongWinCtrl:IsChallenge()
    local g = Game()
    return g and g:IsChallenge() or false
end

--- 挑战结算结果 { newTrophy, newBadge, bestScore, bestStars, progress }
function MahjongWinCtrl:GetChallengeResult()
    local g = Game()
    return g and g:GetChallengeResult() or nil
end

--- 下一关：玩法层重载下一关；挑战态改为返回挑战日历（背后恢复主界面）
function MahjongWinCtrl:NextLevel()
    local g = Game()
    if g and g:IsChallenge() then
        self:CloseSelf()
        local ui = UIManager:GetInstance()
        ui:DestroyWindow(UIWindowNames.MahjongPlay)
        ui:OpenWindow(UIWindowNames.MahjongMain)
        ui:OpenWindow(UIWindowNames.MahjongChallenge)
        return
    end
    if g then g:Restart() end
    EventManager:GetInstance():Broadcast(EventId.MahjongNextLevel)
    self:CloseSelf()
end

--- 返回地图：关闭胜利窗与游戏页，打开地图/主界面
function MahjongWinCtrl:BackToMap()
    self:CloseSelf()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongPlay)
    EventManager:GetInstance():Broadcast(EventId.MahjongBackToMap)
    UIManager:GetInstance():OpenWindow(UIWindowNames.MahjongMain)
end

--- 关闭自身
function MahjongWinCtrl:CloseSelf()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongWin)
end

return MahjongWinCtrl
