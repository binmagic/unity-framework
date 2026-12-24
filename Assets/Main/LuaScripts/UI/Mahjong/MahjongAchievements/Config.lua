--[[
-- 麻将 MahjongAchievements 弹窗 - 窗口配置
-- 遵循连连看范式：Config/View/Ctrl 三件套
--]]
local MahjongAchievements = {
    Name = UIWindowNames.MahjongAchievements,
    Layer = UILayer.Dialog,
    View = require "UI.Mahjong.MahjongAchievements.View.MahjongAchievementsView",
    Ctrl = require "UI.Mahjong.MahjongAchievements.Controller.MahjongAchievementsCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/Mahjong/MahjongAchievements.prefab",
    Priority = 4,
    isBlur = true,
}

return {
    MahjongAchievements = MahjongAchievements,
}
