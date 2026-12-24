--[[
-- 麻将 MahjongTheme 弹窗 - 窗口配置
-- 遵循连连看范式：Config/View/Ctrl 三件套
--]]
local MahjongTheme = {
    Name = UIWindowNames.MahjongTheme,
    Layer = UILayer.Dialog,
    View = require "UI.Mahjong.MahjongTheme.View.MahjongThemeView",
    Ctrl = require "UI.Mahjong.MahjongTheme.Controller.MahjongThemeCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/Mahjong/MahjongTheme.prefab",
    Priority = 4,
    isBlur = true,
}

return {
    MahjongTheme = MahjongTheme,
}
