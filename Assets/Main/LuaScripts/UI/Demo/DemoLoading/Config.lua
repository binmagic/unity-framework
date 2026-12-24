local DemoLoading = {
    Name = UIWindowNames.DemoLoading,
    Layer = UILayer.Normal,
    Ctrl = nil,
    View = require "UI.Demo.DemoLoading.DemoLoadingView",
    PrefabPath = "Assets/Main/Prefabs/UI/Demo/DemoLoading.prefab",
    Priority = 4,
    isBlur = false,
    hideCamera = false,
}

return {
    DemoLoading = DemoLoading,
}
