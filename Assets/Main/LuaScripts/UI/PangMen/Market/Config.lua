local PangMenMarket = {
    Name = UIWindowNames.PangMenMarket,
    Layer = UILayer.Normal,
    View = require "UI.PangMen.Market.PangMenMarketView",
    Ctrl = require "UI.PangMen.Market.PangMenMarketCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/PangMen/PangMenMarket.prefab",
    Priority = 10,
    isBlur = false,
    hideCamera = false,
}

return {
    PangMenMarket = PangMenMarket,
}
