--[[
-- 麻将 MahjongProfile 弹窗 - 窗口配置
-- 遵循连连看范式：Config/View/Ctrl 三件套
--]]
local MahjongProfile = {
    Name = UIWindowNames.MahjongProfile,
    Layer = UILayer.Dialog,
    View = require "UI.Mahjong.MahjongProfile.View.MahjongProfileView",
    Ctrl = require "UI.Mahjong.MahjongProfile.Controller.MahjongProfileCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/Mahjong/MahjongProfile.prefab",
    Priority = 4,
    isBlur = true,
}

return {
    MahjongProfile = MahjongProfile,
}
