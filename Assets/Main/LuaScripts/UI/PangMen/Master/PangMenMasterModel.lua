--[[
-- [INPUT]: 依赖 PangMenPlot 的 rows/collect
-- [OUTPUT]: 师父问答的初始台词、问题列表与单条问答台词文本
-- [POS]: P4 师父问答窗口模型层，对应 H5 ui/lobby.js openMaster 的事件链收集与问题筛选
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenMasterModel = {}

function PangMenMasterModel.formatLines(lines)
    local parts = {}
    for _, row in ipairs(lines or {}) do
        local speaker = row.speaker or ''
        local text = row.text or ''
        if speaker ~= '' and text ~= '' then
            parts[#parts + 1] = speaker .. '：' .. text
        elseif text ~= '' then
            parts[#parts + 1] = text
        end
    end
    return table.concat(parts, '\n\n')
end

function PangMenMasterModel.questions(plot)
    local out = {}
    for _, row in ipairs((plot and plot.rows) or {}) do
        local trigger = row.trigger or ''
        if trigger:match('^Q&A_%d+_1$') then
            out[#out + 1] = { trigger = trigger, text = row.text or '' }
        end
    end
    return out
end

function PangMenMasterModel.snapshot(plot)
    local initial = plot and plot:collect('Q&A_1') or { lines = {} }
    return {
        initialText = PangMenMasterModel.formatLines(initial.lines),
        questions = PangMenMasterModel.questions(plot),
    }
end

function PangMenMasterModel.answer(plot, trigger)
    if not plot or not trigger then return '' end
    return PangMenMasterModel.formatLines(plot:collect(trigger).lines)
end

return PangMenMasterModel
