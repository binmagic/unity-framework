--[[
-- 麻将 挑战日历弹窗 - 控制器
-- 数据全部来自 MahjongChallenge（日期/变体/棋盘描述）与 MahjongData（mk_challenge_state 存档）。
-- 本窗口只做「看日历 → 选日期 → 开始挑战」，不修改任何主线进度或主线道具库存。
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local Challenge = require "DataCenter.Mahjong.MahjongChallenge"

local MahjongChallengeCtrl = BaseClass("MahjongChallengeCtrl", UIBaseCtrl)

local MIN_ARCHIVE_MONTHS = 12

local function Game() return MahjongGame.GetInstance() end
local function Data()
    local g = Game()
    return g and g:GetData() or nil
end

local function SplitYearMonth(dateKey)
    return tonumber(dateKey:sub(1, 4)), tonumber(dateKey:sub(5, 6))
end

local function MonthKey(year, month)
    return string.format("%04d%02d", year, month)
end

local function ShiftMonth(year, month, delta)
    local index = year * 12 + (month - 1) + delta
    return math.floor(index / 12), (index % 12) + 1
end

function MahjongChallengeCtrl:__init()
    local data = Data()
    self.today = Challenge.Today()
    self.todayYear, self.todayMonth = SplitYearMonth(self.today.dateKey)
    self.viewYear, self.viewMonth = self.todayYear, self.todayMonth
    self.selectedDateKey = self.today.dateKey
    if data then
        data:ObserveChallengeDay(Challenge.DayIndexOf(self.today.dateKey))
    end
end

--- 今日挑战日期键 "YYYYMMDD"
function MahjongChallengeCtrl:GetTodayDateKey()
    return self.today.dateKey
end

function MahjongChallengeCtrl:GetToday()
    return self.today
end

function MahjongChallengeCtrl:GetViewYear() return self.viewYear end
function MahjongChallengeCtrl:GetViewMonth() return self.viewMonth end

function MahjongChallengeCtrl:GetSelectedDateKey()
    return self.selectedDateKey
end

function MahjongChallengeCtrl:IsViewingCurrentMonth()
    return self.viewYear == self.todayYear and self.viewMonth == self.todayMonth
end

--- 某年某月 1 号是周几（周一=1 .. 周日=7），纯整数公历换算
function MahjongChallengeCtrl:GetFirstWeekday(year, month)
    local day = Challenge.EpochDayFromDateKey(string.format("%04d%02d01", year, month))
    if not day then return 1 end
    return ((day + 3) % 7) + 1
end

--- 日期是否已发生（今日及当月过去日期）
function MahjongChallengeCtrl:IsDateAvailable(dateKey)
    return dateKey ~= nil and dateKey <= self.today.dateKey
end

--- 日期是否可以发起挑战：当月已发生日期才可进入；归档月只读
function MahjongChallengeCtrl:CanStartDate(dateKey)
    if not self:IsDateAvailable(dateKey) then return false end
    return dateKey:sub(1, 6) == MonthKey(self.todayYear, self.todayMonth)
end

function MahjongChallengeCtrl:CanStartSelected()
    return self:CanStartDate(self.selectedDateKey)
end

function MahjongChallengeCtrl:CanPrevMonth()
    local minYear, minMonth = ShiftMonth(self.todayYear, self.todayMonth, -MIN_ARCHIVE_MONTHS)
    local minKey = MonthKey(minYear, minMonth)
    local earliest = Challenge.EarliestMonth()
    if earliest and earliest > minKey then minKey = earliest end
    return MonthKey(self.viewYear, self.viewMonth) > minKey
end

function MahjongChallengeCtrl:CanNextMonth()
    return not self:IsViewingCurrentMonth()
end

function MahjongChallengeCtrl:PrevMonth()
    if not self:CanPrevMonth() then return false end
    self.viewYear, self.viewMonth = ShiftMonth(self.viewYear, self.viewMonth, -1)
    self.selectedDateKey = self:IsViewingCurrentMonth() and self.today.dateKey or nil
    return true
end

function MahjongChallengeCtrl:NextMonth()
    if not self:CanNextMonth() then return false end
    self.viewYear, self.viewMonth = ShiftMonth(self.viewYear, self.viewMonth, 1)
    self.selectedDateKey = self:IsViewingCurrentMonth() and self.today.dateKey or nil
    return true
end

--- 选择日期：未来日期不可选；归档月可点击查看规则卡，但不可开始
function MahjongChallengeCtrl:SelectDay(dateKey)
    if not self:IsDateAvailable(dateKey) then return false end
    self.selectedDateKey = dateKey
    return true
end

--- 当月日历描述（供 View 直接渲染）
function MahjongChallengeCtrl:GetMonthDays()
    local data = Data()
    local provider = nil
    if data then
        provider = function(dateKey) return data:GetChallengeRecord(dateKey) end
    end
    local days = Challenge.GetMonthDays(self.viewYear, self.viewMonth, provider)
    return days
end

--- 当月进度：{ cleared, elapsed, total, badge }
function MahjongChallengeCtrl:GetMonthProgress()
    local data = Data()
    if not data then
        return { cleared = 0, elapsed = 0, total = Challenge.DaysInMonth(self.viewYear, self.viewMonth), badge = false }
    end
    return data:GetChallengeMonthProgress(self.viewYear, self.viewMonth, self.today.dateKey)
end

--- 选中日期的存档记录 { score, stars, trophy } 或 nil
function MahjongChallengeCtrl:GetSelectedRecord()
    if not self.selectedDateKey then return nil end
    local data = Data()
    return data and data:GetChallengeRecord(self.selectedDateKey) or nil
end

--- 选中日期的变体行（含当月生效版本）
function MahjongChallengeCtrl:GetSelectedVariant()
    if not self.selectedDateKey then return nil end
    local variant = Challenge.VariantForDate(self.selectedDateKey)
    return variant
end

local function DescribeSpecial(variant)
    local parts = {}
    if (variant.star_pairs or 0) > 0 then parts[#parts + 1] = "星牌 " .. variant.star_pairs .. " 对" end
    if (variant.wild_pairs or 0) > 0 then parts[#parts + 1] = "任意牌 " .. variant.wild_pairs .. " 对" end
    if (variant.category_wild_pairs or 0) > 0 then parts[#parts + 1] = "分类万能 " .. variant.category_wild_pairs .. " 对" end
    if (variant.face_down_pairs or 0) > 0 then parts[#parts + 1] = "暗牌 " .. variant.face_down_pairs .. " 对" end
    if #parts == 0 then return "无" end
    return table.concat(parts, "、")
end

local function DescribeProps(rule)
    local parts = {}
    parts[#parts + 1] = rule.allow_hint and "提示 允许" or "提示 禁用"
    if not rule.allow_shuffle then
        parts[#parts + 1] = "洗牌 禁用"
    elseif rule.shuffle_limit >= 0 then
        parts[#parts + 1] = "洗牌 ≤" .. rule.shuffle_limit .. " 次"
    else
        parts[#parts + 1] = "洗牌 允许"
    end
    if not rule.allow_undo then
        parts[#parts + 1] = "撤销 禁用"
    elseif rule.undo_limit >= 0 then
        parts[#parts + 1] = "撤销 ≤" .. rule.undo_limit .. " 次"
    else
        parts[#parts + 1] = "撤销 允许"
    end
    if rule.auto_rescue then
        parts[#parts + 1] = "自动救援 ≤" .. tostring(rule.auto_rescue_limit) .. " 次"
    else
        parts[#parts + 1] = "自动救援 关闭"
    end
    return table.concat(parts, " / ")
end

--- 选中日期的规则卡文字
function MahjongChallengeCtrl:GetRuleText()
    if not self.selectedDateKey then
        return "请选择一个已发生的日期查看当日规则"
    end
    local variant = self:GetSelectedVariant()
    if not variant then
        return "该日期没有可用的挑战规则"
    end
    local rule = Challenge.BuildRule(variant)
    local lines = {}
    lines[#lines + 1] = string.format("变体：%s", tostring(variant.display_name or variant.variant_id))
    lines[#lines + 1] = "特殊牌：" .. DescribeSpecial(variant)
    lines[#lines + 1] = "道具：" .. DescribeProps(rule)
    local quality = {}
    if rule.max_shuffle_3star > 0 then
        quality[#quality + 1] = "洗牌 ≤" .. rule.max_shuffle_3star
    else
        quality[#quality + 1] = "不主动洗牌"
    end
    quality[#quality + 1] = "撤销 ≤" .. rule.max_undo_3star
    if rule.require_no_restart_3star then quality[#quality + 1] = "无失败重开" end
    lines[#lines + 1] = string.format("星级：通关 1 星 · ≥%.2f 得 2 星 · ≥%.2f 且 %s 得 3 星",
        rule.star_2_ratio, rule.star_3_ratio, table.concat(quality, "、"))
    local rec = self:GetSelectedRecord()
    if rec and (rec.stars or 0) > 0 then
        local line = string.format("历史最佳：%d 分 · %d 星%s",
            rec.score or 0, rec.stars or 0, rec.trophy and " · 奖杯已获得" or "")
        if (rec.rankScore or 0) > 0 then
            line = line .. string.format(" · 榜单分 %d（用时 %s）",
                rec.rankScore, Challenge.FormatDuration((rec.rankTimeMs or 0) / 1000))
        end
        lines[#lines + 1] = line
    else
        lines[#lines + 1] = "历史最佳：暂无"
    end
    if not self:IsViewingCurrentMonth() then
        lines[#lines + 1] = "归档月份仅可查看，不能重新发起挑战"
    end
    return table.concat(lines, "\n")
end

--- 开始挑战：写入一次性待开局日期并切到游戏内页
function MahjongChallengeCtrl:StartSelected()
    if not self:CanStartSelected() then return false end
    Challenge.SetPendingDateKey(self.selectedDateKey)
    local ui = UIManager:GetInstance()
    ui:DestroyWindow(UIWindowNames.MahjongChallenge)
    -- 游戏内页与主界面同层：与主线 NextLevel 一致，先关闭主界面再打开游戏页
    ui:DestroyWindow(UIWindowNames.MahjongMain)
    ui:OpenWindow(UIWindowNames.MahjongPlay)
    return true
end

function MahjongChallengeCtrl:CloseSelf()
    UIManager:GetInstance():DestroyWindow(UIWindowNames.MahjongChallenge)
end

return MahjongChallengeCtrl
