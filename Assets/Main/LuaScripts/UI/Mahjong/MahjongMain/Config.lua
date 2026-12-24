--[[
-- 麻将主界面/地图 - 窗口配置
-- prefab 按原项目 1_Map_Simple.unity 的 CanvasScene 重建：
-- Start Screen BKG 背景、Game Title Logo、BottomMapGui（成就/开始/设置）。
--]]
local MahjongMain = {
    Name = UIWindowNames.MahjongMain,
    Layer = UILayer.Background,
    View = require "UI.Mahjong.MahjongMain.View.MahjongMainView",
    Ctrl = require "UI.Mahjong.MahjongMain.Controller.MahjongMainCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/Mahjong/MahjongMain.prefab",
    Priority = 1,
    isBlur = false,
}

return {
    MahjongMain = MahjongMain,
}
