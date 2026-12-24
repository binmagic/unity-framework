--[[
-- 麻将胜利弹窗 - 窗口配置
-- 对应连连看范式：Config/View/Ctrl 三件套
--]]
local MahjongWin = {
    Name = UIWindowNames.MahjongWin,
    Layer = UILayer.Dialog,
    View = require "UI.Mahjong.MahjongWin.View.MahjongWinView",
    Ctrl = require "UI.Mahjong.MahjongWin.Controller.MahjongWinCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/Mahjong/MahjongWin.prefab",
    Priority = 4,
    isBlur = true,
}

return {
    MahjongWin = MahjongWin,
}
