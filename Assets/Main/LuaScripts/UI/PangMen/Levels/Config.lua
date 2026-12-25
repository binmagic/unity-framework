local PangMenLevels = {
    Name = UIWindowNames.PangMenLevels,
    Layer = UILayer.Normal,
    View = require "UI.PangMen.Levels.PangMenLevelsView",
    Ctrl = require "UI.PangMen.Levels.PangMenLevelsCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/PangMen/PangMenLevels.prefab",
    Priority = 5,
    isBlur = false,
    hideCamera = false,
}

return {
    PangMenLevels = PangMenLevels,
}
