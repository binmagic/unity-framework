--[[
-- 麻将 MahjongLose 弹窗 - 窗口配置
-- 遵循连连看范式：Config/View/Ctrl 三件套
--]]
local MahjongLose = {
    Name = UIWindowNames.MahjongLose,
    Layer = UILayer.Dialog,
    View = require "UI.Mahjong.MahjongLose.View.MahjongLoseView",
    Ctrl = require "UI.Mahjong.MahjongLose.Controller.MahjongLoseCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/Mahjong/MahjongLose.prefab",
    Priority = 4,
    isBlur = true,
}

return {
    MahjongLose = MahjongLose,
}
