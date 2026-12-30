--[[
-- 麻将 Debug 面板 - 窗口配置
-- 仅骨架：左上角开关按钮 + 模态空面板，暂不含任何调试功能。
--]]
local MahjongDebug = {
    Name = UIWindowNames.MahjongDebug,
    Layer = UILayer.TopCanvas,
    View = require "UI.Mahjong.MahjongDebug.View.MahjongDebugView",
    Ctrl = require "UI.Mahjong.MahjongDebug.Controller.MahjongDebugCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/Mahjong/MahjongDebug.prefab",
    Priority = 4,
    isBlur = false,
    hideCamera = false,
}

return {
    MahjongDebug = MahjongDebug,
}
