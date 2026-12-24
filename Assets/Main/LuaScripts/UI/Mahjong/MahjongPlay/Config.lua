--[[
-- 麻将游戏内页 - 窗口配置
-- prefab 按原项目 2_Game_Constructor.unity 的 CanvasMain/SceneGui 重建：
-- Bkg Green 背景、HeaderGui、FooterGui、Board 容器；Lua 只绑定节点并动态生成牌。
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
