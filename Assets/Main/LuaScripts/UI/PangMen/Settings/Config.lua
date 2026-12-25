local PangMenSettings = {
    Name = UIWindowNames.PangMenSettings,
    Layer = UILayer.Normal,
    View = require "UI.PangMen.Settings.PangMenSettingsView",
    Ctrl = require "UI.PangMen.Settings.PangMenSettingsCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/PangMen/PangMenSettings.prefab",
    Priority = 10,
    isBlur = false,
    hideCamera = false,
}

return {
    PangMenSettings = PangMenSettings,
}
