--[[
-- 麻将数据管理（全 Lua 化阶段：替代 C# 的 14 个 Holder ScriptableObject）
-- 存档走 CS.UnityEngine.PlayerPrefs，key 与原 C# 完全一致，兼容旧存档：
--   mk_fullname / mk_gamelevel / mk_score / mk_match_coins / mk_fbcoins
--   mk_mahjong_hints / mk_mahjong_shuffle / mk_theme / mk_avatar / free_highlight
--   mk_score_list / mk_mahjong_stars（星级，1-based 关卡号，逗号分隔）
-- 范式：BaseClass 单例 + 懒加载（与 DataCenter Manager 一致），用冒号方法风格
-- 初始值与得分公式来自 mahjong_config 配表（经 DataCenter.Mahjong.MahjongConfig 读取），
-- 配表缺失时回退到代码内默认值，行为与配表化之前一致。
--]]
local BaseClass = BaseClass
local PP = CS.UnityEngine.PlayerPrefs
local Config = require "DataCenter.Mahjong.MahjongConfig"

local MahjongData = BaseClass("MahjongData")

local function __init(self)
    self.loaded = false
    self:Load()
end

-- 读取全部存档
function MahjongData:Load()
    self.loaded = true
    self.fullName = PP.GetString("mk_fullname", "Good Player")
    self.topPassedLevel = PP.GetInt("mk_gamelevel", -1)
    self.currentLevel = 0
    self.coins = PP.GetInt("mk_match_coins", Config.GetNumber("init_coins", 500))
    self.fbCoins = PP.GetInt("mk_fbcoins", 0)
    self.hints = PP.GetInt("mk_mahjong_hints", Config.GetNumber("init_hints", 5))
    self.shuffles = PP.GetInt("mk_mahjong_shuffle", Config.GetNumber("init_shuffles", 5))
    self.themeIndex = PP.GetInt("mk_theme", 0)
    self.avatarIndex = PP.GetInt("mk_avatar", 0)
    self.freeHighlight = PP.GetInt("free_highlight", 0) == 1
    self.score = 0
    self.averageScore = 0
    self.combo = 0
    self.levelScores = self:LoadScores()
    self.stars = self:LoadStars()
    self.gmModeSwitch = nil   -- GM 开关的运行时临时覆盖，不落存档
end

function MahjongData:LoadScores()
    local raw = PP.GetString("mk_score_list", "")
    if raw == "" then return {} end
    local list = {}
    for v in string.gmatch(raw, "([^,]+)") do
        local n = tonumber(v)
        if n then list[#list + 1] = n end
    end
    return list
end

function MahjongData:SaveScores()
    local parts = {}
    for i = 1, #self.levelScores do
        parts[i] = tostring(self.levelScores[i])
    end
    PP.SetString("mk_score_list", table.concat(parts, ","))
    PP.Save()
end

-- 星级存档（独立于 mk_score_list，索引 = 1-based 关卡号，取历史最高值）
function MahjongData:LoadStars()
    local raw = PP.GetString("mk_mahjong_stars", "")
    if raw == "" then return {} end
    local list = {}
    for v in string.gmatch(raw, "([^,]+)") do
        local n = tonumber(v)
        if n then list[#list + 1] = math.floor(n) end
    end
    return list
end

function MahjongData:SaveStars()
    local parts = {}
    for i = 1, #self.stars do
        parts[i] = tostring(self.stars[i])
    end
    PP.SetString("mk_mahjong_stars", table.concat(parts, ","))
    PP.Save()
end

--- 读取某关历史最高星级（level 为 1-based，未记录返回 0）
function MahjongData:GetStars(level)
    local n = tonumber(level)
    if not n or n < 1 then return 0 end
    return self.stars[n] or 0
end

--- 记录某关星级（取历史最高值，0..3；仅通关时由 MahjongGame:OnWin 调用）
function MahjongData:SaveStar(level, stars)
    local n = tonumber(level)
    if not n or n < 1 then return 0 end
    stars = math.floor(tonumber(stars) or 0)
    if stars < 0 then stars = 0 elseif stars > 3 then stars = 3 end
    local old = self.stars[n] or 0
    if stars > old then
        self.stars[n] = stars
        self:SaveStars()
    end
    return self.stars[n]
end

-- 玩家名
function MahjongData:SetFullName(name)
    if not name or name == "" then name = self.fullName end
    if self.fullName ~= name then
        self.fullName = name
        PP.SetString("mk_fullname", name)
        PP.Save()
    end
end
function MahjongData:GetFullName() return self.fullName end

-- 关卡
function MahjongData:GetTopPassedLevel() return self.topPassedLevel end
function MahjongData:SetCurrentLevel(level) self.currentLevel = level end
function MahjongData:GetCurrentLevel() return self.currentLevel end
function MahjongData:PassLevel()
    if self.currentLevel > self.topPassedLevel then
        self.topPassedLevel = self.currentLevel
    end
    PP.SetInt("mk_gamelevel", self.topPassedLevel)
    PP.Save()
end

--- Debug 重制关卡进度：直接写入 0-based 已通关索引并同步存档
--- 传入 level - 2 可使 GetStartLevel() 返回 level（通关该关后自动进入 level + 1）
function MahjongData:SetTopPassedLevel(level)
    self.topPassedLevel = level
    PP.SetInt("mk_gamelevel", self.topPassedLevel)
    PP.Save()
end

-- 分数：ROUND_HALF_UP(base × multiplier(combo_level) + flat_bonus(combo_level))，单对上限 max
-- combo 为 0-based 内部计数，combo_level = combo + 1（1-based，用于倍率查档）
-- 倍率档：1 连 ×1.0 / 2 连 ×match_combo_mult_2（1.5）/ 3 连起 ×match_combo_mult_cap（2.0，封顶）
-- 固定加分：从 match_combo_flat_from（4）连起，每多一连 +match_score_combo_step（40）
local MAX_MULTIPLIER = 2.0

local function GetComboMultiplier(level)
    local cap = Config.GetNumber("match_combo_mult_cap", MAX_MULTIPLIER)
    assert(cap <= MAX_MULTIPLIER, "[MahjongData] match_combo_mult_cap 不得超过 2.0")
    local mult = 1.0
    if level >= 3 then
        mult = cap
    elseif level == 2 then
        mult = Config.GetNumber("match_combo_mult_2", 1.5)
    end
    assert(mult <= cap, "[MahjongData] combo multiplier 不得超过 match_combo_mult_cap")
    return mult
end

local function CalcMatchScore(combo)
    local level = combo + 1
    local base = Config.GetNumber("match_score_base", 240)
    local step = Config.GetNumber("match_score_combo_step", 40)
    local max = Config.GetNumber("match_score_max", 600)
    local flatFrom = Config.GetNumber("match_combo_flat_from", 4)
    local flat = 0
    if level >= flatFrom then
        flat = step * (level - flatFrom + 1)
    end
    local s = math.floor(base * GetComboMultiplier(level) + flat + 0.5)
    if s > max then s = max end
    return s
end

function MahjongData:SetScore(v) self.score = v end
function MahjongData:GetScore() return self.score end
function MahjongData:AddScore(v) self.score = self.score + v end
function MahjongData:SetAverageScore(v) self.averageScore = v end
function MahjongData:GetAverageScore() return self.averageScore end
function MahjongData:SaveLevelScore(level, score)
    self.levelScores[level] = score
    self:SaveScores()
end
function MahjongData:GetMatchScore()
    return CalcMatchScore(self.combo)
end
function MahjongData:OnMatch() self.combo = self.combo + 1 end
function MahjongData:OnFailedMatch() self.combo = 0 end
function MahjongData:SetCombo(v) self.combo = v or 0 end
function MahjongData:GetCombo() return self.combo end
--- 1-based 连击档（用于倍率查档；内部 combo 维持 0-based 以兼容快照与撤销）
function MahjongData:GetComboLevel() return self.combo + 1 end
function MahjongData:GetComboMultiplier() return GetComboMultiplier(self:GetComboLevel()) end
function MahjongData:GetMaxLevelScore(matchesCount)
    local total = 0
    for c = 0, matchesCount - 1 do
        total = total + CalcMatchScore(c)
    end
    return total
end

--[[ ============ GM 预留开关（模式 / 有相有无，默认 0 = 没有） ============ ]]
-- 仅 GM 可切换；非 GM 恒返回 0，不参与连击 / 倍率 / 星级任何公式，不写存档
local function IsGm()
    if LuaEntry and LuaEntry.Player and LuaEntry.Player.GetGMFlag then
        if (LuaEntry.Player:GetGMFlag() or 0) > 0 then return true end
    end
    if _G.GameAgent and _G.GameAgent.IsAllowGm then
        return _G.GameAgent.IsAllowGm() == true
    end
    return false
end

function MahjongData:GetGmModeSwitch()
    if not IsGm() then return 0 end
    if self.gmModeSwitch ~= nil then return self.gmModeSwitch end
    return Config.GetNumber("gm_mode_switch", 0)
end

function MahjongData:SetGmModeSwitch(v)
    if not IsGm() then return 0 end
    self.gmModeSwitch = (tonumber(v) or 0) ~= 0 and 1 or 0
    return self.gmModeSwitch
end

-- 金币 / 提示 / 洗牌（增量与存档）
local function counter(self, key, field)
    return function(delta)
        self[field] = self[field] + delta
        PP.SetInt(key, self[field])
        PP.Save()
    end
end
function MahjongData:AddCoins(v)  counter(self, "mk_match_coins", "coins")(v) end
function MahjongData:GetCoins() return self.coins end
function MahjongData:AddHint(v)   counter(self, "mk_mahjong_hints", "hints")(v) end
function MahjongData:GetHints() return self.hints end
function MahjongData:AddShuffle(v) counter(self, "mk_mahjong_shuffle", "shuffles")(v) end
function MahjongData:GetShuffles() return self.shuffles end

-- 主题 / 头像 / 高亮模式
function MahjongData:SetThemeIndex(v)
    self.themeIndex = v
    PP.SetInt("mk_theme", v); PP.Save()
end
function MahjongData:GetThemeIndex() return self.themeIndex end
function MahjongData:SetAvatarIndex(v)
    self.avatarIndex = v
    PP.SetInt("mk_avatar", v); PP.Save()
end
function MahjongData:GetAvatarIndex() return self.avatarIndex end
function MahjongData:SetFreeHighlight(v)
    self.freeHighlight = v
    PP.SetInt("free_highlight", v and 1 or 0); PP.Save()
end
function MahjongData:IsFreeHighlight() return self.freeHighlight end

--[[ ============ 挑战模式独立存档（mk_challenge_state） ============ ]]
-- 串格式：v1|maxDay|YYYYMM,YYYYMM|YYYYMMDD:score:stars:trophy:rankScore:rankTimeMs,...
-- 只读此键、只写此键；mk_gamelevel / mk_score_list / mk_mahjong_stars /
-- mk_mahjong_hints / mk_mahjong_shuffle 在挑战全链路中严格不动。
-- 兼容旧格式记录（仅 4 段 dateKey:score:stars:trophy）：缺省 rankScore=0 / rankTimeMs=0
local CHALLENGE_PP_KEY = "mk_challenge_state"

function MahjongData:LoadChallengeState()
    local st = { version = 1, maxDay = -1, badges = {}, records = {} }
    local raw = PP.GetString(CHALLENGE_PP_KEY, "")
    if raw == nil or raw == "" then
        self.challengeState = st
        return st
    end
    local parts = string.split(raw, "|")
    if not parts or #parts < 4 or parts[1] ~= "v1" then
        self.challengeState = st
        return st
    end
    st.maxDay = tonumber(parts[2]) or -1
    for monthKey in string.gmatch(parts[3] or "", "[^,]+") do
        st.badges[monthKey] = true
    end
    for rec in string.gmatch(parts[4] or "", "[^,]+") do
        local f = {}
        for seg in string.gmatch(rec, "[^:]+") do f[#f + 1] = seg end
        if #f >= 4 and #f[1] == 8 then
            st.records[f[1]] = {
                score = tonumber(f[2]) or 0,
                stars = tonumber(f[3]) or 0,
                trophy = tonumber(f[4]) == 1,
                rankScore = tonumber(f[5]) or 0,
                rankTimeMs = tonumber(f[6]) or 0,
            }
        end
    end
    self.challengeState = st
    return st
end

function MahjongData:SaveChallengeState()
    local st = self.challengeState or self:LoadChallengeState()
    local badges = {}
    for k in pairs(st.badges) do if st.badges[k] then badges[#badges + 1] = k end end
    table.sort(badges)
    local keys = {}
    for k in pairs(st.records) do keys[#keys + 1] = k end
    table.sort(keys)
    local recs = {}
    for i, k in ipairs(keys) do
        local r = st.records[k]
        recs[i] = string.format("%s:%d:%d:%d:%d:%d", k, r.score or 0, r.stars or 0, r.trophy and 1 or 0,
            r.rankScore or 0, r.rankTimeMs or 0)
    end
    PP.SetString(CHALLENGE_PP_KEY, string.format("v1|%d|%s|%s",
        st.maxDay or -1, table.concat(badges, ","), table.concat(recs, ",")))
    PP.Save()
end

function MahjongData:GetChallengeState()
    if not self.challengeState then return self:LoadChallengeState() end
    return self.challengeState
end

function MahjongData:GetChallengeRecord(dateKey)
    local st = self:GetChallengeState()
    local r = st.records[tostring(dateKey)]
    if not r then return nil end
    return {
        score = r.score, stars = r.stars, trophy = r.trophy,
        rankScore = r.rankScore or 0, rankTimeMs = r.rankTimeMs or 0,
    }
end

function MahjongData:GetChallengeMaxDay()
    return self:GetChallengeState().maxDay or -1
end

--- 单调防回拨：记录已见最大挑战日，回拨系统时间不重置进度
function MahjongData:ObserveChallengeDay(day)
    local st = self:GetChallengeState()
    day = tonumber(day) or -1
    if day > (st.maxDay or -1) then
        st.maxDay = day
        self:SaveChallengeState()
    end
    return st.maxDay
end

--- 统计某月进度：cleared / elapsed（已发生天数）/ total / badge
function MahjongData:GetChallengeMonthProgress(year, month, todayDateKey)
    local st = self:GetChallengeState()
    local Challenge = require "DataCenter.Mahjong.MahjongChallenge"
    local total = Challenge.DaysInMonth(year, month)
    local monthKey = string.format("%04d%02d", year, month)
    local elapsed = total
    if todayDateKey and todayDateKey:sub(1, 6) == monthKey then
        elapsed = tonumber(todayDateKey:sub(7, 8)) or total
    elseif todayDateKey and todayDateKey < monthKey .. "01" then
        elapsed = 0
    end
    local cleared = 0
    for d = 1, elapsed do
        local key = string.format("%s%02d", monthKey, d)
        local r = st.records[key]
        if r and (r.stars or 0) > 0 then cleared = cleared + 1 end
    end
    return {
        monthKey = monthKey,
        cleared = cleared,
        elapsed = elapsed,
        total = total,
        badge = st.badges[monthKey] == true,
    }
end

function MahjongData:HasChallengeBadge(monthKey)
    return self:GetChallengeState().badges[tostring(monthKey)] == true
end

--- 记录一次挑战通关；每日奖杯只发一次，月度徽章按「当月已发生天数全通」一次性发放
--- run 可选：本次通关的榜单分信息 { elapsedSec, timeBonus, rankScore, parSec }
--- 每日记录同时保存「积分最佳」与「榜单分最佳（及对应最快用时）」，榜单分只在更优时覆盖
-- 返回 { newTrophy, newBadge, bestScore, bestStars, progress,
--        score, stars, rankScore, timeBonus, elapsedSec, timeMs, parSec,
--        newRecord, bestRankScore, bestRankTimeMs }
function MahjongData:SaveChallengeResult(dateKey, score, stars, challengeDay, todayDateKey, run)
    dateKey = tostring(dateKey)
    score = math.max(0, math.floor(tonumber(score) or 0))
    stars = math.max(0, math.min(3, math.floor(tonumber(stars) or 0)))
    local st = self:GetChallengeState()
    local old = st.records[dateKey] or { score = 0, stars = 0, trophy = false, rankScore = 0, rankTimeMs = 0 }
    local trophyOnce = Config.GetNumber("challenge_trophy_once", 1) ~= 0
    local newTrophy = stars > 0 and (not trophyOnce or not old.trophy)

    local runRank = run and math.max(0, math.floor(tonumber(run.rankScore) or 0)) or 0
    local runElapsedSec = run and math.max(0, tonumber(run.elapsedSec) or 0) or 0
    local runTimeMs = math.floor(runElapsedSec * 1000 + 0.5)
    local oldRank = old.rankScore or 0
    local oldRankTimeMs = old.rankTimeMs or 0
    local newRecord = false
    local bestRank = oldRank
    local bestRankTimeMs = oldRankTimeMs
    if stars > 0 and run then
        if runRank > oldRank
            or (runRank == oldRank and runRank > 0 and (oldRankTimeMs <= 0 or runTimeMs < oldRankTimeMs)) then
            newRecord = true
            bestRank = runRank
            bestRankTimeMs = runTimeMs
        end
    end

    st.records[dateKey] = {
        score = math.max(old.score or 0, score),
        stars = math.max(old.stars or 0, stars),
        trophy = (old.trophy == true) or newTrophy,
        rankScore = bestRank,
        rankTimeMs = bestRankTimeMs,
    }
    if challengeDay then
        st.maxDay = math.max(st.maxDay or -1, tonumber(challengeDay) or -1)
    end
    local year = tonumber(dateKey:sub(1, 4))
    local month = tonumber(dateKey:sub(5, 6))
    local progress = self:GetChallengeMonthProgress(year, month, todayDateKey or dateKey)
    local newBadge = false
    if progress.elapsed > 0 and progress.cleared >= progress.elapsed and not st.badges[progress.monthKey] then
        st.badges[progress.monthKey] = true
        progress.badge = true
        newBadge = true
    end
    self:SaveChallengeState()
    return {
        newTrophy = newTrophy == true,
        newBadge = newBadge,
        bestScore = st.records[dateKey].score,
        bestStars = st.records[dateKey].stars,
        progress = progress,
        score = score,
        stars = stars,
        rankScore = runRank,
        timeBonus = run and math.max(0, math.floor(tonumber(run.timeBonus) or 0)) or 0,
        elapsedSec = runElapsedSec,
        timeMs = runTimeMs,
        parSec = run and math.max(0, tonumber(run.parSec) or 0) or 0,
        newRecord = newRecord,
        bestRankScore = bestRank,
        bestRankTimeMs = bestRankTimeMs,
    }
end

MahjongData.__init = __init
return MahjongData
