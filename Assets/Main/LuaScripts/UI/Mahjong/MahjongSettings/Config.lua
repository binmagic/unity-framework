--[[
-- 麻将 MahjongSettings 弹窗 - 窗口配置
-- 遵循连连看范式：Config/View/Ctrl 三件套
--]]
local MahjongSettings = {
    Name = UIWindowNames.MahjongSettings,
    Layer = UILayer.Dialog,
    View = require "UI.Mahjong.MahjongSettings.View.MahjongSettingsView",
    Ctrl = require "UI.Mahjong.MahjongSettings.Controller.MahjongSettingsCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/Mahjong/MahjongSettings.prefab",
    Priority = 4,
    isBlur = true,
}

return {
    MahjongSettings = MahjongSettings,
}
