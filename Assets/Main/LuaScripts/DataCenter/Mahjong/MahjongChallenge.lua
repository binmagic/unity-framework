--[[
-- 挑战模式日期、变体轮换与棋盘描述中枢
--
-- 全部端一致：挑战日不读 os.time / os.date / 设备时区，统一用
--   CS.System.DateTimeOffset.UtcNow:ToUnixTimeSeconds() + 配表固定 UTC 偏移 + 换日时刻。
-- 日期 → 当月生效版本 → 变体轮换 → 种子 → 骨架与牌面（MahjongChallengeGen）。
-- 棋盘描述在内存按 dateKey 缓存；日常日期轮换不读写配表、不写任何运行时数据表。
--]]
local Config = require "DataCenter.Mahjong.MahjongConfig"
local Gen = require "DataCenter.Mahjong.MahjongChallengeGen"

local Challenge = {}

local specCache = {}   -- [dateKey.."|"..themeIdx] = boardSpec

--[[ ============ 1. 纯整数公历换算（Howard Hinnant civil_from_days / days_from_civil） ============ ]]

--- 1970-01-01 起的历元日 → "YYYYMMDD"
function Challenge.DateKeyFromEpochDay(z)
    z = math.floor(z) + 719468
    local era = math.floor(z / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524)
                          - math.floor(doe / 146096)) / 365)
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local d = doy - math.floor((153 * mp + 2) / 5) + 1
    local m = mp + (mp < 10 and 3 or -9)
    y = y + ((m <= 2) and 1 or 0)
    return string.format("%04d%02d%02d", y, m, d)
end

--- "YYYYMMDD" → 1970-01-01 起的历元日
function Challenge.EpochDayFromDateKey(dateKey)
    local y = tonumber(dateKey:sub(1, 4))
    local m = tonumber(dateKey:sub(5, 6))
    local d = tonumber(dateKey:sub(7, 8))
    if not y or not m or not d then return nil end
    y = y - ((m <= 2) and 1 or 0)
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local mp = m + ((m > 2) and -3 or 9)
    local doy = math.floor((153 * mp + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

function Challenge.DaysInMonth(year, month)
    if month == 2 then
        local leap = (year % 4 == 0 and year % 100 ~= 0) or (year % 400 == 0)
        return leap and 29 or 28
    end
    if month == 4 or month == 6 or month == 9 or month == 11 then return 30 end
    return 31
end

--- 当前 UTC 秒：运行时走 C#，离线门禁可注入 _G.ChallengeUtcNowSeconds 覆盖
function Challenge.UtcNowSeconds()
    if _G.ChallengeUtcNowSeconds then return _G.ChallengeUtcNowSeconds() end
    return CS.System.DateTimeOffset.UtcNow:ToUnixTimeSeconds()
end

--- 今日挑战信息：{ dateKey, localDay, challengeDay, utcTs }
-- localDay 用于日历展示（UTC+8 自然日）；challengeDay 用于变体轮换与单调防回拨。
function Challenge.Today()
    local utcTs = Challenge.UtcNowSeconds()
    local offset = Config.GetNumber("challenge_tz_offset_sec", 28800)
    local hour = Config.GetNumber("challenge_refresh_hour", 4)
    local localDay = math.floor((utcTs + offset) / 86400)
    local challengeDay = math.floor((utcTs + offset - hour * 3600) / 86400)
    return {
        utcTs = utcTs,
        localDay = localDay,
        challengeDay = challengeDay,
        dateKey = Challenge.DateKeyFromEpochDay(localDay),
    }
end

--- 单调运行时钟（秒）：只用于统计单局挑战用时；离线门禁可注入 _G.ChallengeNowSeconds 覆盖
function Challenge.RuntimeNow()
    if _G.ChallengeNowSeconds then return _G.ChallengeNowSeconds() end
    return CS.UnityEngine.Time.realtimeSinceStartup
end

--- 挑战榜单分：榜单分 = 积分 + 时间奖励
--- 时间奖励 = max(0, 标准用时 - 实际用时) × 每秒奖励（封顶 cap）
--- 标准用时 = 基准秒数 + 每对秒数 × 对局对数（对数由骨架决定，同一天所有玩家一致）
--- 返回 { baseScore, timeBonus, rankScore, parSec, elapsedSec }，纯函数便于离线校验
function Challenge.CalcLeaderboard(pairCount, score, elapsedSec)
    pairCount = math.max(0, math.floor(tonumber(pairCount) or 0))
    score = math.max(0, math.floor(tonumber(score) or 0))
    elapsedSec = math.max(0, tonumber(elapsedSec) or 0)
    local parBase = Config.GetNumber("challenge_time_par_base_sec", 15)
    local parPerPair = Config.GetNumber("challenge_time_par_sec_per_pair", 3)
    local bonusPerSec = Config.GetNumber("challenge_time_bonus_per_sec", 12)
    local bonusCap = Config.GetNumber("challenge_time_bonus_cap", 6000)
    local parSec = parBase + parPerPair * pairCount
    local timeBonus = (parSec - elapsedSec) * bonusPerSec
    if timeBonus < 0 then timeBonus = 0 end
    timeBonus = math.floor(timeBonus + 0.5)
    if bonusCap >= 0 and timeBonus > bonusCap then timeBonus = bonusCap end
    return {
        baseScore = score,
        timeBonus = timeBonus,
        rankScore = score + timeBonus,
        parSec = parSec,
        elapsedSec = elapsedSec,
    }
end

--- 用时格式化："MM:SS"（≥1 小时为 "H:MM:SS"）
function Challenge.FormatDuration(seconds)
    local total = math.max(0, math.floor((tonumber(seconds) or 0) + 0.5))
    local m = math.floor(total / 60)
    local s = total % 60
    if m >= 60 then
        local h = math.floor(m / 60)
        return string.format("%d:%02d:%02d", h, m % 60, s)
    end
    return string.format("%02d:%02d", m, s)
end

--- dateKey 对应的挑战日索引（= 该日 04:00 起生效的 challengeDay）
function Challenge.DayIndexOf(dateKey)
    return Challenge.EpochDayFromDateKey(dateKey)
end

--[[ ============ 2. 变体轮换（按挑战日所在月冻结） ============ ]]

--- 配置里最早存在变体轮换的月份 "YYYYMM"（日历不允许翻到更早的月份）
function Challenge.EarliestMonth()
    local variants = Config.GetChallengeVariants()
    local minKey = nil
    for _, v in ipairs(variants) do
        local k = tostring(v.effective_month or "")
        if #k == 6 and (not minKey or k < minKey) then minKey = k end
    end
    return minKey
end

--- 返回该挑战日适用的变体行与当月轮换主键列表
function Challenge.VariantForDate(dateKey)
    local day = Challenge.DayIndexOf(dateKey)
    if not day then return nil, nil end
    local monthKey = dateKey:sub(1, 6)
    local rot, effectiveMonth = Config.GetChallengeRotation(monthKey)
    if #rot == 0 then return nil, nil end
    local anchor = Config.GetNumber("challenge_anchor_epoch_day", 20819)
    local idx = ((day - anchor) % #rot) + 1
    local variant = Config.GetChallengeVariantById(rot[idx])
    if not variant then return nil, nil end
    variant.effective_month = effectiveMonth
    return variant, rot
end

--- 组装对局规则（独立道具计数、自动救援、三星质量条件）
function Challenge.BuildRule(variant)
    return {
        dateKey = variant._dateKey or "",
        variant_id = variant.variant_id,
        display_name = variant.display_name,
        effective_month = variant.effective_month,
        allow_hint = variant.allow_hint == true and variant.hint_limit ~= 0,
        allow_shuffle = variant.allow_shuffle == true and variant.shuffle_limit ~= 0,
        allow_undo = variant.allow_undo == true,
        auto_rescue = variant.auto_rescue == true,
        hint_limit = variant.hint_limit or -1,
        shuffle_limit = variant.shuffle_limit or -1,
        undo_limit = variant.undo_limit or -1,
        auto_rescue_limit = variant.auto_rescue_limit or 5,
        star_2_ratio = variant.star_2_ratio or 1.55,
        star_3_ratio = variant.star_3_ratio or 2.05,
        max_shuffle_3star = variant.max_shuffle_3star or 0,
        max_undo_3star = variant.max_undo_3star or 1,
        require_no_restart_3star = variant.require_no_restart_3star == true,
    }
end

--[[ ============ 3. 棋盘描述构建与缓存 ============ ]]

local function collectShells()
    local variants = Config.GetChallengeVariants()
    local seen, out = {}, {}
    for _, v in ipairs(variants) do
        for _, sid in ipairs(v.shell_pool) do
            if not seen[sid] then
                seen[sid] = true
                out[sid] = Config.GetChallengeShell(sid)
            end
        end
    end
    return out
end

--- 取某挑战日的唯一棋盘描述；同 dateKey + 同变体版本 + 同主题必得同一 cells/faces
--@param dateKey string "YYYYMMDD"
--@param themeIdx number|nil 主题索引（默认 0）
function Challenge.GetBoardSpec(dateKey, themeIdx)
    themeIdx = tonumber(themeIdx) or 0
    local cacheKey = tostring(dateKey) .. "|" .. tostring(themeIdx)
    if specCache[cacheKey] then return specCache[cacheKey] end

    local variant, rot = Challenge.VariantForDate(dateKey)
    if not variant then return nil end
    local shells = collectShells()
    local themeInfo = Config.GetThemeInfo(themeIdx)
    local seedVer = Config.GetNumber("challenge_seed_version", 1)
    local candCount = Config.GetNumber("challenge_candidate_count", 24)
    local spec = Gen.Build(dateKey, variant, shells, themeInfo, rot, seedVer, candCount)
    if not spec then return nil end
    spec.dateKey = dateKey
    spec.themeIdx = themeIdx
    spec.variant = variant
    spec.rule = Challenge.BuildRule(variant)
    spec.rule.dateKey = dateKey
    specCache[cacheKey] = spec
    return spec
end

--- 挑战开局参数（供 MahjongGame:LoadLevel 的 renderOpts.challenge 使用）
function Challenge.GetPlayOpts(dateKey, themeIdx)
    local spec = Challenge.GetBoardSpec(dateKey, themeIdx)
    if not spec then return nil end
    return {
        dateKey = spec.dateKey,
        variant = spec.variant,
        rule = spec.rule,
        boardSpec = spec,
        playRng = Gen.NewRng(Gen.FNV1a32(tostring(spec.seedMeta) .. "|play")),
    }
end

--- 清空内存缓存（仅配表版本变更或测试时调用）
function Challenge.ClearCache()
    specCache = {}
end

local pendingDateKey = nil
--- 日历选中日期后交给 MahjongPlayView 开局（一次性消费）
function Challenge.SetPendingDateKey(dateKey) pendingDateKey = dateKey end
function Challenge.PeekPendingDateKey() return pendingDateKey end
function Challenge.ConsumePendingDateKey()
    local k = pendingDateKey
    pendingDateKey = nil
    return k
end

--[[ ============ 4. 月历数据 ============ ]]

--- 生成某月的日历描述，供 UI 直接渲染
--@param year number
--@param month number 1..12
--@param recordProvider function(dateKey) -> {score, stars, trophy} | nil
function Challenge.GetMonthDays(year, month, recordProvider)
    local today = Challenge.Today()
    local daysInMonth = Challenge.DaysInMonth(year, month)
    local out = {}
    for d = 1, daysInMonth do
        local dateKey = string.format("%04d%02d%02d", year, month, d)
        local variant = Challenge.VariantForDate(dateKey)
        local status = "past"
        if dateKey > today.dateKey then status = "future"
        elseif dateKey == today.dateKey then status = "today" end
        local rec = recordProvider and recordProvider(dateKey) or nil
        out[d] = {
            dateKey = dateKey,
            day = d,
            status = status,
            variant = variant,
            variantName = variant and variant.display_name or "",
            score = rec and rec.score or 0,
            stars = rec and rec.stars or 0,
            trophy = rec and rec.trophy == true,
            selectable = status ~= "future",
        }
    end
    return out, daysInMonth
end

return Challenge
