local PangMenReady = {
    Name = UIWindowNames.PangMenReady,
    Layer = UILayer.Normal,
    View = require "UI.PangMen.Ready.PangMenReadyView",
    Ctrl = require "UI.PangMen.Ready.PangMenReadyCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/PangMen/PangMenReady.prefab",
    Priority = 5,
    isBlur = false,
    hideCamera = false,
}

return {
    PangMenReady = PangMenReady,
}
