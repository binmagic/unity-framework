--[[
-- 麻将 挑战胜利弹窗 - 控制器
-- 展示本次挑战的榜单分构成（积分 + 时间奖励）、用时/标准用时、星级、奖杯/徽章与历史最佳。
-- 数据全部来自 MahjongGame 的挑战结算结果（challengeResult），不触碰主线存档。
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local Challenge = require "DataCenter.Mahjong.MahjongChallenge"

local MahjongChallengeWinCtrl = BaseClass("MahjongChallengeWinCtrl", UIBaseCtrl)

local function Game() return MahjongGame.GetInstance() end

function MahjongChallengeWinCtrl:__init()
    self.result = nil
end

--- 本次挑战结算结果（MahjongData:SaveChallengeResult 的返回表）
function MahjongChallengeWinCtrl:GetResult()
    if not self.result then
        local g = Game()
        self.result = (g and g:GetChallengeResult()) or {}
    end
    return self.result
end

--- 副标题：日期 · 变体名
function MahjongChallengeWinCtrl:GetSubtitle()
    local g = Game()
    if g and g:IsChallenge() then return g:GetLevelTitle() end
    return ""
end

function MahjongChallengeWinCtrl:GetRankScore()
    return self:GetResult().rankScore or 0
end

function MahjongChallengeWinCtrl:GetScore()
    return self:GetResult().score or 0
end

function MahjongChallengeWinCtrl:GetTimeBonus()
    return self:GetResult().timeBonus or 0
end

function MahjongChallengeWinCtrl:GetElapsedSec()
    return self:GetResult().elapsedSec or 0
end

function MahjongChallengeWinCtrl:GetParSec()
    return self:GetResult().parSec or 0
end

function MahjongChallengeWinCtrl:IsNewRecord()
    return self:GetResult().newRecord == true
end

function MahjongChallengeWinCtrl:GetRankScoreText()
    return tostring(self:GetRankScore())
end

--- 榜单分构成：积分 + 时间奖励
function MahjongChallengeWinCtrl:GetBreakdownText()
    return string.format("积分 %d  +  时间奖励 %d", self:GetScore(), self:GetTimeBonus())
end

--- 用时 / 标准用时
function MahjongChallengeWinCtrl:GetTimeText()
    return string.format("用时 %s  ·  标准用时 %s",
        Challenge.FormatDuration(self:GetElapsedSec()),
        Challenge.FormatDuration(self:GetParSec()))
end

--- 通关评价星级
function MahjongChallengeWinCtrl:GetStarsText()
    local stars = self:GetResult().stars or 0
    return string.format("通关评价  %d 星", stars)
end

--- 奖杯 / 月度全勤徽章 / 本月进度
function MahjongChallengeWinCtrl:GetTrophyText()
    local r = self:GetResult()
    local parts = {}
    if r.newTrophy then
        parts[#parts + 1] = "今日奖杯获得"
    elseif (r.bestStars or 0) > 0 or (r.stars or 0) > 0 then
        parts[#parts + 1] = "今日奖杯已拥有"
    end
    if r.newBadge then
        parts[#parts + 1] = "月度全勤徽章达成"
    end
    if r.progress then
        parts[#parts + 1] = string.format("本月进度 %d / %d",
            r.progress.cleared or 0, r.progress.elapsed or 0)
    end
    return table.concat(parts, "  ·  ")
end

--- 历史最佳榜单分与对应用时
function MahjongChallengeWinCtrl:GetBestText()
    local r = self:GetResult()
    local bestRank = r.bestRankScore or 0
    if bestRank <= 0 then
        return "历史最佳  暂无"
    end
    return string.format("历史最佳  榜单分 %d  ·  用时 %s",
        bestRank, Challenge.FormatDuration((r.bestRankTimeMs or 0) / 1000))
end

--- 规则说明（固定文案）
function MahjongChallengeWinCtrl:GetFormulaText()
    return "榜单分 = 积分 + 时间奖励（早于标准用时完成，越快奖励越高）"
end

--- 再挑战一次：同一挑战日重新开局（重新计时、重置积分与道具次数）
function MahjongChallengeWinCtrl:Retry()
    local g = Game()
    if not (g and g:IsChallenge()) then
        return self:BackToCalendar()
    end
    self:CloseSelf()
    return g:RetryChallenge()
end

--- 返回挑战日历（关闭牌局页，恢复主界面 + 日历）
function MahjongChallengeWinCtrl:BackToCalendar()
    self:CloseSelf()
    local ui = UIManager:GetInstance()
    ui:DestroyWindow(UIWindowNames.MahjongPlay)
    ui:OpenWindow(UIWindowNames.MahjongMain)
    ui:OpenWindow(UIWindowNames.MahjongChallenge)
end

--- 关闭自身
function MahjongChallengeWinCtrl:CloseSelf()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongChallengeWin)
end

return MahjongChallengeWinCtrl
