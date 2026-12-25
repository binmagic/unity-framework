--[[
-- [INPUT]: 依赖 PangMenGame 单例
-- [OUTPUT]: 师父问答窗口关闭动作
-- [POS]: P4 师父问答控制器，对应 H5 lobby.js openMaster 的关闭入口
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"

local PangMenMasterCtrl = BaseClass("PangMenMasterCtrl", UIBaseCtrl)

function PangMenMasterCtrl:Close()
    PangMenGame:GetInstance():CloseMaster()
end

return PangMenMasterCtrl
