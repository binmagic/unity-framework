local PangMenLobby = {
    Name = UIWindowNames.PangMenLobby,
    Layer = UILayer.Normal,
    View = require "UI.PangMen.Lobby.PangMenLobbyView",
    Ctrl = require "UI.PangMen.Lobby.PangMenLobbyCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/PangMen/PangMenLobby.prefab",
    Priority = 4,
    isBlur = false,
    hideCamera = false,
}

return {
    PangMenLobby = PangMenLobby,
}
