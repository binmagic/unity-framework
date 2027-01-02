--[[
-- 麻将 MahjongChallengeWin 挑战胜利弹窗 - 窗口配置
-- 遵循现有窗口范式：Config/View/Ctrl 三件套
--]]
local MahjongChallengeWin = {
    Name = UIWindowNames.MahjongChallengeWin,
    Layer = UILayer.Dialog,
    View = require "UI.Mahjong.MahjongChallengeWin.View.MahjongChallengeWinView",
    Ctrl = require "UI.Mahjong.MahjongChallengeWin.Controller.MahjongChallengeWinCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/Mahjong/MahjongChallengeWin.prefab",
    Priority = 4,
    isBlur = true,
}

return {
    MahjongChallengeWin = MahjongChallengeWin,
}
