--[[
-- 麻将主界面/地图 - 窗口配置（占位桥接层）
-- 注：真实 HUD 由麻将场景副本中的 C# 控制器承载，本窗口不接管场景节点，
-- 仅作为 UIManager 入口占位，供后续按需扩展。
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
