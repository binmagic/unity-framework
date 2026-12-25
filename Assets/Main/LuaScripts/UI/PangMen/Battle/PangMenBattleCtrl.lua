--[[
-- [INPUT]: 依赖 PangMenGame、PangMenBattle、PangMenSettlement
-- [OUTPUT]: 创建对局、结算对局、重开/退出战斗窗口
-- [POS]: P3 战斗控制器，对应 H5 ui/battleView.js 的 mount/exit 生命周期
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"
local PangMenBattle = require "Game.PangMen.Simulation.PangMenBattle"
local PangMenSettlement = require "Game.PangMen.Simulation.PangMenSettlement"

local PangMenBattleCtrl = BaseClass("PangMenBattleCtrl", UIBaseCtrl)

function PangMenBattleCtrl:CreateBattle(levelId)
    local game = PangMenGame:GetInstance()
    local lv = game.cfg:levelDef(levelId)
    if not lv then return nil end
    return PangMenBattle.New({
        cfg = game.cfg,
        level = lv,
        profile = game.profile,
        seed = 1,
        jobId = game.profile.data.currentJob,
    })
end

function PangMenBattleCtrl:Settle(battle)
    local game = PangMenGame:GetInstance()
    return PangMenSettlement.settleBattle(game.profile, battle)
end

function PangMenBattleCtrl:Restart(levelId)
    PangMenGame:GetInstance():RestartBattle(levelId)
end

function PangMenBattleCtrl:Exit()
    PangMenGame:GetInstance():BackToLobby()
end

return PangMenBattleCtrl
