--[[
-- [INPUT]: 依赖 PangMenGame 单例
-- [OUTPUT]: 序章剧情数据访问与首个职业确认
-- [POS]: 序章控制器；对应 H5 ui/story.js 的 confirm 逻辑
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"

local PangMenStoryCtrl = BaseClass("PangMenStoryCtrl", UIBaseCtrl)

function PangMenStoryCtrl:GetProfile()
    return PangMenGame:GetInstance().profile
end

function PangMenStoryCtrl:GetCfg()
    return PangMenGame:GetInstance().cfg
end

function PangMenStoryCtrl:GetPlot()
    return PangMenGame:GetInstance().plot
end

function PangMenStoryCtrl:ConfirmJob(jobId)
    return PangMenGame:GetInstance():CompleteStory(jobId)
end

return PangMenStoryCtrl
