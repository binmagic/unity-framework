--[[
-- [INPUT]: 依赖 PangMenFormat、PangMenIdle（仅静态 formatDuration）；接收 cfg/profile/idle 实例
-- [OUTPUT]: snapshot() 返回大厅名字/境界/道行/灵石/职业/挂机摘要与开始按钮状态
-- [POS]: 大厅 UI 的纯数据模型，对应 H5 ui/lobby.js refresh 中与 DOM 无关的字段计算
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenFormat = require "Game.PangMen.Util.PangMenFormat"
local PangMenIdle = require "Game.PangMen.Services.PangMenIdle"

local PangMenLobbyModel = {}

function PangMenLobbyModel.snapshot(cfg, profile, idle)
    local jobId = profile.data.currentJob
    local job = jobId and cfg:job(jobId) or nil
    local need = jobId and profile:daoXingNeed(jobId) or 0
    local exp = need > 0 and math.min(profile:daoXing(), need) or profile:daoXing()

    local daoText
    if need > 0 then
        daoText = string.format('道行：%s/%s', PangMenFormat.num(exp), PangMenFormat.num(need))
    else
        daoText = '道行：已至最高境'
    end

    local realmText
    if job then
        realmText = string.format('%s · %d 级', profile:realmName(jobId), profile:levelOf(jobId))
    else
        realmText = '尚未选择职业'
    end

    local idleText
    local st = profile:idleStatus()
    if st.running then
        idleText = string.format('挂机中：%s / %s · 可领 %s 轮',
            PangMenIdle.formatDuration(st.passedSec),
            PangMenIdle.formatDuration(st.planSec),
            PangMenFormat.numText(st.claimable))
    elseif st.daoFull then
        idleText = '道行已满，先突破境界再来枯坐'
    else
        local rates = profile:idleRates()
        idleText = string.format('枯坐修行：每 5 分钟消耗 %s 灵石 · 产出 %s 道行',
            PangMenFormat.numText(rates.lingPer5m), PangMenFormat.numText(rates.daoPer5m))
    end

    return {
        name = PangMenFormat.playerName(cfg),
        realmText = realmText,
        daoText = daoText,
        daoFull = need > 0 and exp >= need,
        lingShiText = '灵石：' .. PangMenFormat.num(profile:lingShi()),
        jobText = job and ('职业：' .. job.name) or '职业：—',
        idleText = idleText,
        idleRunning = st.running,
        idleDaoFull = st.daoFull,
        canStart = job ~= nil,
        startTip = job and '点击开始游戏，进入黄粱一梦' or '请先完成序章并选择职业',
    }
end

return PangMenLobbyModel
