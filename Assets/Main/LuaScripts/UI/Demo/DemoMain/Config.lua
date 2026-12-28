local DemoMain = {
    Name = UIWindowNames.DemoMain,
    Layer = UILayer.Normal,
    Ctrl = nil,
    View = require "UI.Demo.DemoMain.DemoMainView",
    PrefabPath = "Assets/Main/Prefabs/UI/Demo/DemoMain.prefab",
    Priority = 4,
    isBlur = false,
    hideCamera = false,
}

return {
    DemoMain = DemoMain,
}
