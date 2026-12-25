local PangMenCodex = {
    Name = UIWindowNames.PangMenCodex,
    Layer = UILayer.Normal,
    View = require "UI.PangMen.Codex.PangMenCodexView",
    Ctrl = require "UI.PangMen.Codex.PangMenCodexCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/PangMen/PangMenCodex.prefab",
    Priority = 9,
    isBlur = false,
    hideCamera = false,
}

return {
    PangMenCodex = PangMenCodex,
}
