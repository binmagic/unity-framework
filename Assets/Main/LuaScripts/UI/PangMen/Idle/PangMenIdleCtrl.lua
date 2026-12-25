--[[
-- [INPUT]: 依赖 PangMenGame 单例
-- [OUTPUT]: 挂机窗口关闭动作
-- [POS]: P4 挂机窗口控制器，对应 H5 openIdle 的关闭入口
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"

local PangMenIdleCtrl = BaseClass("PangMenIdleCtrl", UIBaseCtrl)

function PangMenIdleCtrl:Close()
    PangMenGame:GetInstance():CloseIdle()
end

return PangMenIdleCtrl
