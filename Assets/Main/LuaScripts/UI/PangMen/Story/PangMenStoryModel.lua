--[[
-- [INPUT]: 依赖 PangMenPlot/PangMenConfig；无 DOM/UI 依赖
-- [OUTPUT]: 序章台词、Prologue_5 提示行、职业选择卡片数据
-- [POS]: 序章 UI 数据模型，对应 H5 ui/story.js 的 lines/showChoose 数据来源
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenFormat = require "Game.PangMen.Util.PangMenFormat"

local PangMenStoryModel = {}

function PangMenStoryModel.lines(plot)
    local out = plot and plot:collect('Prologue_1') or nil
    return out and out.lines or {}
end

function PangMenStoryModel.choiceTip(plot)
    local row = plot and plot:row('Prologue_5') or nil
    if not row then return '', '' end
    return row.speaker or '', row.text or ''
end

function PangMenStoryModel.jobCards(cfg)
    local cards = {}
    for _, job in ipairs(cfg.tables.job or {}) do
        local note
        if (job.unlockLingShi or 0) > 0 then
            note = '首个职业免费；之后解锁需 ' .. PangMenFormat.numText(job.unlockLingShi) .. ' 灵石'
        else
            note = '首个职业免费'
        end
        local realmCount = #(cfg.tables.realm or {})
        local part1 = cfg:partOf(job.id, 1)
        local partN = realmCount > 0 and cfg:partOf(job.id, realmCount) or nil
        local meta = ''
        if part1 then
            meta = string.format('入门后：%s——%s', part1.partName or '', part1.desc or '')
        end
        if partN then
            meta = meta .. (meta ~= '' and '\n' or '') .. string.format('终相：%s', partN.partName or '')
        end
        cards[#cards + 1] = {
            id = job.id,
            name = job.name or '',
            desc = job.desc or '',
            meta = meta,
            note = note,
            isDefault = job.isDefault and true or false,
        }
    end
    return cards
end

return PangMenStoryModel
