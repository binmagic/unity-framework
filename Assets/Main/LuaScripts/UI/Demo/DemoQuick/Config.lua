local DemoQuick = {
    Name = UIWindowNames.DemoQuick,
    Layer = UILayer.Dialog,
    Ctrl = nil,
    View = require "UI.Demo.DemoQuick.DemoQuickView",
    PrefabPath = "Assets/Main/Prefabs/UI/Demo/DemoQuick.prefab",
    Priority = 4,
    isBlur = false,
    hideCamera = false,
}

return {
    DemoQuick = DemoQuick,
}
