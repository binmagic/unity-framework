local PangMenMaster = {
    Name = UIWindowNames.PangMenMaster,
    Layer = UILayer.Normal,
    View = require "UI.PangMen.Master.PangMenMasterView",
    Ctrl = require "UI.PangMen.Master.PangMenMasterCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/PangMen/PangMenMaster.prefab",
    Priority = 8,
    isBlur = false,
    hideCamera = false,
}

return {
    PangMenMaster = PangMenMaster,
}
