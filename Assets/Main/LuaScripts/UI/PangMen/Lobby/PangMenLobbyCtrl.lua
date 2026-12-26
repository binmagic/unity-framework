--[[
-- [INPUT]: 依赖 PangMenGame 单例、UIManager、UIUtil
-- [OUTPUT]: 大厅按钮动作：开始/关卡、挂机/师父/图鉴/设置/坊市/储物袋开窗
-- [POS]: 大厅控制器，对应 H5 lobby.js 的按钮分派；P3 打通开始→选关，P4 接入挂机/师父问答/图鉴/设置/坊市/储物袋
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"

local PangMenLobbyCtrl = BaseClass("PangMenLobbyCtrl", UIBaseCtrl)

function PangMenLobbyCtrl:GetProfile()
    return PangMenGame:GetInstance().profile
end

function PangMenLobbyCtrl:GetCfg()
    return PangMenGame:GetInstance().cfg
end

function PangMenLobbyCtrl:GetIdle()
    return PangMenGame:GetInstance().idle
end

function PangMenLobbyCtrl:OpenLevels()
    PangMenGame:GetInstance():OpenLevels()
end

function PangMenLobbyCtrl:StartLevel(levelId)
    if not levelId then return end
    PangMenGame:GetInstance():OpenReady(levelId)
end

function PangMenLobbyCtrl:SetCurrentJob(jobId)
    return self:GetProfile():setCurrentJob(jobId)
end

function PangMenLobbyCtrl:UnlockJob(jobId)
    return self:GetProfile():unlockJob(jobId)
end

function PangMenLobbyCtrl:SetAvatarKey(key)
    self:GetProfile():setAvatarKey(key)
end

function PangMenLobbyCtrl:OpenMarket()
    PangMenGame:GetInstance():OpenMarket()
end

function PangMenLobbyCtrl:OpenBag()
    PangMenGame:GetInstance():OpenBag()
end

function PangMenLobbyCtrl:OpenCodex()
    PangMenGame:GetInstance():OpenCodex()
end

function PangMenLobbyCtrl:OpenIdle()
    PangMenGame:GetInstance():OpenIdle()
end

function PangMenLobbyCtrl:OpenMaster()
    PangMenGame:GetInstance():OpenMaster()
end

function PangMenLobbyCtrl:OpenSettings()
    PangMenGame:GetInstance():OpenSettings()
end

return PangMenLobbyCtrl
