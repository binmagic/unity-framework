local PangMenIdle = {
    Name = UIWindowNames.PangMenIdle,
    Layer = UILayer.Normal,
    View = require "UI.PangMen.Idle.PangMenIdleView",
    Ctrl = require "UI.PangMen.Idle.PangMenIdleCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/PangMen/PangMenIdle.prefab",
    Priority = 7,
    isBlur = false,
    hideCamera = false,
}

return {
    PangMenIdle = PangMenIdle,
}
