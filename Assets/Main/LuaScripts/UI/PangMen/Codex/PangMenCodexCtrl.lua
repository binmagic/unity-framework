--[[
-- [INPUT]: 依赖 PangMenGame 单例
-- [OUTPUT]: 图鉴窗口关闭动作
-- [POS]: P4 图鉴控制器，对应 H5 codex.js 的返回入口
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"

local PangMenCodexCtrl = BaseClass("PangMenCodexCtrl", UIBaseCtrl)

function PangMenCodexCtrl:Close()
    PangMenGame:GetInstance():CloseCodex()
end

return PangMenCodexCtrl
