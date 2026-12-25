local PangMenBattle = {
    Name = UIWindowNames.PangMenBattle,
    Layer = UILayer.Normal,
    View = require "UI.PangMen.Battle.PangMenBattleView",
    Ctrl = require "UI.PangMen.Battle.PangMenBattleCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/PangMen/PangMenBattle.prefab",
    Priority = 6,
    isBlur = false,
    hideCamera = false,
}

return {
    PangMenBattle = PangMenBattle,
}
