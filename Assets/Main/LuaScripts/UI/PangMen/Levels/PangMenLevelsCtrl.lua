--[[
-- [INPUT]: 依赖 PangMenGame 单例
-- [OUTPUT]: 选关界面的关卡选择与返回大厅
-- [POS]: 选关控制器，对应 H5 lobby.js 点击关卡后进入准备界面
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"

local PangMenLevelsCtrl = BaseClass("PangMenLevelsCtrl", UIBaseCtrl)

function PangMenLevelsCtrl:GetProfile()
    return PangMenGame:GetInstance().profile
end

function PangMenLevelsCtrl:GetCfg()
    return PangMenGame:GetInstance().cfg
end

function PangMenLevelsCtrl:PickLevel(levelId)
    PangMenGame:GetInstance():OpenReady(levelId)
end

function PangMenLevelsCtrl:Back()
    PangMenGame:GetInstance():BackToLobby()
end

return PangMenLevelsCtrl
