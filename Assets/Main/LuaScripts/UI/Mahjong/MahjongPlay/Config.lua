--[[
-- 麻将游戏内页 - 窗口配置
-- prefab 只提供窗口壳（根 + GuiMask）；Board 棋盘容器与 HUD 均由 MahjongPlayView 代码动态创建。
--]]
local MahjongPlay = {
    Name = UIWindowNames.MahjongPlay,
    Layer = UILayer.Background,
    View = require "UI.Mahjong.MahjongPlay.View.MahjongPlayView",
    Ctrl = require "UI.Mahjong.MahjongPlay.Controller.MahjongPlayCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/Mahjong/MahjongPlay.prefab",
    Priority = 1,
    isBlur = false,
}

return {
    MahjongPlay = MahjongPlay,
}
