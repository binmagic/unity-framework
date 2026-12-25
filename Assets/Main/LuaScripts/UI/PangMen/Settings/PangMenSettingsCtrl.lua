--[[
-- [INPUT]: 依赖 PangMenGame 单例
-- [OUTPUT]: 设置窗口关闭动作
-- [POS]: P4 设置窗口控制器，对应 H5 openSettings 的关闭入口
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"

local PangMenSettingsCtrl = BaseClass("PangMenSettingsCtrl", UIBaseCtrl)

function PangMenSettingsCtrl:Close()
    PangMenGame:GetInstance():CloseSettings()
end

return PangMenSettingsCtrl
