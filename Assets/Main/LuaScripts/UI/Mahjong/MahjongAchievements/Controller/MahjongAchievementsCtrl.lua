--[[
-- 麻将 MahjongAchievements - 控制器（全 Lua 化）
-- 成就数据由 MahjongAchievements 单例管理，进度由 MahjongGame 事件驱动，存档沿用原 key。
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local MahjongAchievementsCtrl = BaseClass("MahjongAchievementsCtrl", UIBaseCtrl)

function MahjongAchievementsCtrl:__init()
end

function MahjongAchievementsCtrl:GetAchievementCount()
    return #self:GetAchievementList()
end

function MahjongAchievementsCtrl:GetAchievementList()
    local g = MahjongGame.GetInstance()
    if not g then return {} end
    return g:GetAchievements():GetList()
end

--- 领取奖励：+1 提示 + +1 洗牌，计数清零并递增阶段
function MahjongAchievementsCtrl:ClaimReward(key)
    local g = MahjongGame.GetInstance()
    if not g then return false end
    return g:GetAchievements():ClaimReward(key, g)
end

--- 关闭自身
function MahjongAchievementsCtrl:CloseSelf()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongAchievements)
end

return MahjongAchievementsCtrl
