--[[
-- [INPUT]: 依赖 PangMenGame 单例
-- [OUTPUT]: 坊市与储物袋窗口关闭动作
-- [POS]: P4 坊市/储物袋窗口控制器，对应 H5 market.js 的 close 入口
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"

local PangMenMarketCtrl = BaseClass("PangMenMarketCtrl", UIBaseCtrl)

function PangMenMarketCtrl:Close()
    PangMenGame:GetInstance():CloseMarket()
end

return PangMenMarketCtrl
