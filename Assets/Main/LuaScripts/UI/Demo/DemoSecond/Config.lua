local DemoSecond = {
    Name = UIWindowNames.DemoSecond,
    Layer = UILayer.Normal,
    Ctrl = nil,
    View = require "UI.Demo.DemoSecond.DemoSecondView",
    PrefabPath = "Assets/Main/Prefabs/UI/Demo/DemoSecond.prefab",
    Priority = 4,
    isBlur = false,
    hideCamera = false,
}

return {
    DemoSecond = DemoSecond,
}
