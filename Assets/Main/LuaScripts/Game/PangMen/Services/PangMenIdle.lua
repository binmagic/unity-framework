--[[
-- [INPUT]: 依赖 PangMenConfig 的数值与 PangMenProfile 的 idleRates/idleStatus/idleAffordablePeriods/startIdle/claimIdle/cancelIdle/daoXingCap/daoXing/lingShi
-- [OUTPUT]: 挂机 UI 数据源：速率/状态/可负担轮数、预设时长、时长预览文案、开始/领取/取消与自动停止判定
-- [POS]: PangMen 挂机服务，对应 H5 ui/lobby.js openIdle 的非 DOM 派生逻辑；渲染与输入由 P3 UI 层接管
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local PangMenIdle = BaseClass("PangMenIdle")

local PRESETS = { 15, 30, 60, 120 }
local DEFAULT_MINUTES = 30

local function toNumber(v)
    if v == nil then return nil end
    if type(v) == 'number' then return v end
    if type(v) == 'string' then
        local s = v:match('^%s*(.-)%s*$')
        if s == '' then return 0 end
        return tonumber(s)
    end
    return nil
end

local function numText(n)
    if n == nil then return 'nil' end
    if type(n) == 'number' and n == math.floor(n) then return string.format('%.0f', n) end
    return tostring(n)
end

local function formatNum(n)
    if n == nil then return 'nil' end
    if type(n) ~= 'number' or n ~= n then return tostring(n) end
    if n >= 1e8 then return string.format('%.2f', n / 1e8) .. '亿' end
    if n >= 1e4 then return string.format('%.1f', n / 1e4) .. '万' end
    return string.format('%.0f', math.floor(n))
end

function PangMenIdle:__init(cfg, profile)
    self.cfg = cfg
    self.profile = profile
end

function PangMenIdle:__delete()
    self.cfg = nil
    self.profile = nil
end

function PangMenIdle:rates()
    return self.profile:idleRates()
end

function PangMenIdle:status()
    return self.profile:idleStatus()
end

function PangMenIdle:affordablePeriods()
    return self.profile:idleAffordablePeriods()
end

function PangMenIdle:presets()
    local out = {}
    for i, m in ipairs(PRESETS) do out[i] = m end
    return out
end

function PangMenIdle:defaultMinutes()
    return DEFAULT_MINUTES
end

function PangMenIdle:balanceText()
    local affordable = self.profile:idleAffordablePeriods()
    return '现有灵石 ' .. formatNum(self.profile:lingShi())
        .. ' · 够挂 ' .. numText(affordable) .. ' 轮（' .. numText(affordable * 5) .. ' 分钟）'
end

function PangMenIdle:preview(minutes)
    local rates = self.profile:idleRates()
    local st = self.profile:idleStatus()
    local rounds = math.max(1, math.floor((toNumber(minutes) or 0) / 5))
    local affordNow = self.profile:idleAffordablePeriods()
    local can = math.min(rounds, affordNow)
    local capNow = self.profile:daoXingCap()
    local expLeft = math.max(0, capNow - self.profile:daoXing())
    local expRounds = rates.daoPer5m > 0 and math.ceil(expLeft / rates.daoPer5m) or 0
    local text
    local warn = false
    if st.daoFull then
        warn = true
        text = '道行已满（' .. numText(self.profile:daoXing()) .. '/' .. numText(capNow) .. '），无法继续挂机'
    elseif rounds > expRounds then
        warn = true
        text = '道行将满：还差 ' .. numText(expLeft) .. ' 点，最多 ' .. numText(expRounds)
            .. ' 轮（' .. numText(expRounds * 5) .. ' 分钟）'
    elseif rounds > affordNow then
        warn = true
        if affordNow <= 0 then
            text = '灵石不足：' .. numText(rounds) .. ' 轮需 ' .. numText(rounds * rates.lingPer5m)
                .. ' 灵石，暂时无法挂机'
        else
            text = '灵石不足：' .. numText(rounds) .. ' 轮需 ' .. numText(rounds * rates.lingPer5m)
                .. ' 灵石，最多只能挂 ' .. numText(can) .. ' 轮（' .. numText(can * 5) .. ' 分钟）'
        end
    else
        text = '预计消耗 ' .. numText(rounds * rates.lingPer5m) .. ' 灵石 · 获得 '
            .. numText(rounds * rates.daoPer5m) .. ' 道行（' .. numText(rounds) .. ' 轮）'
    end
    return {
        minutes = toNumber(minutes) or 0,
        rounds = rounds,
        affordNow = affordNow,
        can = can,
        capNow = capNow,
        expLeft = expLeft,
        expRounds = expRounds,
        warn = warn,
        text = text,
    }
end

function PangMenIdle:startFixed(minutes)
    return self.profile:startIdle('fixed', minutes)
end

function PangMenIdle:startUntilEmpty()
    return self.profile:startIdle('untilEmpty')
end

function PangMenIdle:claim()
    return self.profile:claimIdle()
end

function PangMenIdle:cancel()
    return self.profile:cancelIdle()
end

function PangMenIdle:tickAutoStop()
    local st = self.profile:idleStatus()
    if not st.running then return nil end
    if st.daoFull then
        self.profile:cancelIdle()
        return '道行已满，挂机已停止'
    end
    if st.claimable <= 0 and self.profile:idleAffordablePeriods() <= 0 then
        self.profile:cancelIdle()
        return '灵石已耗尽，挂机已停止'
    end
    return nil
end

function PangMenIdle.formatDuration(sec)
    sec = math.max(0, math.floor(toNumber(sec) or 0))
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60)
    local s = sec % 60
    if h > 0 then return numText(h) .. '时' .. numText(m) .. '分' end
    if m > 0 then return numText(m) .. '分' .. numText(s) .. '秒' end
    return numText(s) .. '秒'
end

return PangMenIdle
