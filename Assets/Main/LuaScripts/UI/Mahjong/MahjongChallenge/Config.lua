--[[
-- 麻将 MahjongChallenge 挑战日历弹窗 - 窗口配置
-- 遵循现有窗口范式：Config/View/Ctrl 三件套
--]]
local MahjongChallenge = {
    Name = UIWindowNames.MahjongChallenge,
    Layer = UILayer.Dialog,
    View = require "UI.Mahjong.MahjongChallenge.View.MahjongChallengeView",
    Ctrl = require "UI.Mahjong.MahjongChallenge.Controller.MahjongChallengeCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/Mahjong/MahjongChallenge.prefab",
    Priority = 4,
    isBlur = true,
}

return {
    MahjongChallenge = MahjongChallenge,
}
