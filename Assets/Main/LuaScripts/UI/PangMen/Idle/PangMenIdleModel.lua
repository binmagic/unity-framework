--[[
-- [INPUT]: 依赖 PangMenIdle 服务与 PangMenFormat 数字格式化
-- [OUTPUT]: 挂机界面只读快照：速率/余额/进度/可领/预览/按钮文案、自定义分钟解析与提示消息
-- [POS]: P4 挂机窗口模型层，对应 H5 ui/lobby.js openIdle 的派生逻辑
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenIdle = require "Game.PangMen.Services.PangMenIdle"
local PangMenFormat = require "Game.PangMen.Util.PangMenFormat"

local PangMenIdleModel = {}

local PRESET_MINUTES = { 15, 30, 60, 120 }
local PRESET_LABELS = { '15 分钟', '30 分钟', '1 小时', '2 小时' }

local function raw(n)
    if type(n) ~= 'number' then return tostring(n) end
    if n == math.floor(n) then return string.format('%.0f', n) end
    return tostring(n)
end

function PangMenIdleModel.presets()
    local out = {}
    for i, minutes in ipairs(PRESET_MINUTES) do
        out[i] = { minutes = minutes, label = PRESET_LABELS[i] }
    end
    return out
end

function PangMenIdleModel.rateText(idle)
    local rates = idle:rates()
    return '每 5 分钟：消耗 ' .. raw(rates.lingPer5m)
        .. ' 灵石 · 产出 ' .. raw(rates.daoPer5m)
        .. ' 道行（各已解锁职业累加）'
end

function PangMenIdleModel.parseCustomMinutes(text)
    local n = tonumber(text)
    if not n or n ~= n or n < 5 then return nil end
    return n
end

function PangMenIdleModel.snapshot(idle, minutes)
    local st = idle:status()
    local rates = idle:rates()
    local affordable = idle:affordablePeriods()
    local out = {
        running = st.running,
        minutes = minutes or idle:defaultMinutes(),
        rateText = PangMenIdleModel.rateText(idle),
        balanceText = idle:balanceText(),
        affordable = affordable,
        presets = PangMenIdleModel.presets(),
    }
    if st.running then
        local pct, progress = 0, 0
        if st.planSec > 0 then
            progress = math.min(1, math.max(0, st.passedSec / st.planSec))
            pct = math.min(100, math.max(0, math.floor(progress * 100 + 0.5)))
        end
        out.progress = progress
        out.progressText = '已挂 ' .. PangMenIdle.formatDuration(st.passedSec)
            .. ' / ' .. PangMenIdle.formatDuration(st.planSec) .. ' · ' .. pct .. '%'
        out.claimText = '可领 ' .. raw(st.claimable) .. ' 轮 · 耗 '
            .. raw(st.lingCost) .. ' 灵石 · 得 '
            .. raw(st.daoGain) .. ' 道行'
        local brokeNow = st.broke or (st.claimable <= 0 and affordable <= 0)
        local stopNow = st.daoFull or brokeNow
        if st.daoFull then
            out.warnText = '道行已满，挂机已停止（不再消耗灵石）'
        elseif brokeNow then
            out.warnText = '灵石不足，挂机已中断'
        elseif st.claimable <= 0 then
            out.warnText = '尚未满 5 分钟，稍后再来'
        else
            out.warnText = ''
        end
        if st.claimable > 0 then
            out.claimLabel = '领取 ' .. raw(st.daoGain) .. ' 道行'
        elseif stopNow then
            out.claimLabel = '停止挂机'
        else
            out.claimLabel = '暂无可领'
        end
        out.claimEnabled = st.claimable > 0 or stopNow
        out.cancelVisible = true
    else
        local preview = idle:preview(out.minutes)
        out.previewText = preview.text
        out.startEnabled = not st.daoFull and affordable > 0
        out.untilEnabled = out.startEnabled
        if st.daoFull then
            out.warnText = '道行已满，先突破境界再来枯坐'
        elseif affordable <= 0 then
            out.warnText = '灵石不足：挂满一轮需 ' .. raw(rates.lingPer5m)
                .. ' 灵石，现有 ' .. PangMenFormat.num(idle.profile:lingShi()) .. '，无法开始挂机'
        else
            out.warnText = '选择挂机时长，每满 5 分钟结算一次'
        end
        out.claimEnabled = false
        out.cancelVisible = false
    end
    return out
end

function PangMenIdleModel.startMessage(res)
    if not res then return '' end
    if not res.ok then return res.reason or '' end
    if res.capped then
        return '灵石不足，时长已缩短为 ' .. raw(res.minutes)
            .. ' 分钟（' .. raw(res.periods) .. ' 轮）'
    end
    return '开始挂机 ' .. raw(res.minutes) .. ' 分钟，记得回来领取'
end

function PangMenIdleModel.untilMessage(res)
    if not res then return '' end
    if not res.ok then return res.reason or '' end
    return '开始挂机，预计 ' .. raw(res.minutes) .. ' 分钟后灵石耗尽'
end

function PangMenIdleModel.claimMessage(res)
    if not res then return '' end
    if not res.ok then return res.reason or '' end
    local msg = '结算 ' .. raw(res.periods) .. ' 轮：耗 '
        .. raw(res.lingSpent) .. ' 灵石 · 得 '
        .. raw(res.daoGained) .. ' 道行'
    if res.stopped and res.reason and res.reason ~= '' then
        msg = msg .. '（' .. res.reason .. '）'
    end
    return msg
end

return PangMenIdleModel
