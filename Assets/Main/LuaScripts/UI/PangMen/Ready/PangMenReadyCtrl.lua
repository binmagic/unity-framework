--[[
-- [INPUT]: 依赖 PangMenGame、PangMenReadyRoom、PangMenRng
-- [OUTPUT]: 创建准备房间、开始/退出准备界面
-- [POS]: 准备界面控制器，对应 H5 ui/ready.js 的 room 创建与 onStart/onExit
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"
local PangMenReadyRoom = require "Game.PangMen.Simulation.PangMenReadyRoom"
local PangMenRng = require "Game.PangMen.DataCenter.PangMenRng"

local PangMenReadyCtrl = BaseClass("PangMenReadyCtrl", UIBaseCtrl)

function PangMenReadyCtrl:GetCfg()
    return PangMenGame:GetInstance().cfg
end

function PangMenReadyCtrl:GetProfile()
    return PangMenGame:GetInstance().profile
end

function PangMenReadyCtrl:CreateRoom(levelId)
    local game = PangMenGame:GetInstance()
    local lv = game.cfg:levelDef(levelId)
    if not lv then return nil end
    return PangMenReadyRoom.New({
        cfg = game.cfg,
        level = lv,
        rng = PangMenRng.New(1),
    })
end

function PangMenReadyCtrl:StartBattle(levelId)
    PangMenGame:GetInstance():StartBattle(levelId)
end

function PangMenReadyCtrl:Back()
    PangMenGame:GetInstance():BackToLobby()
end

return PangMenReadyCtrl
