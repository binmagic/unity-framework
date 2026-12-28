local DemoTips = {
    Name = UIWindowNames.DemoTips,
    Layer = UILayer.Dialog,
    Ctrl = nil,
    View = require "UI.Demo.DemoTips.DemoTipsView",
    PrefabPath = "Assets/Main/Prefabs/UI/Demo/DemoTips.prefab",
    Priority = 4,
    isBlur = false,
    hideCamera = false,
}

return {
    DemoTips = DemoTips,
}