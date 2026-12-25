local PangMenStory = {
    Name = UIWindowNames.PangMenStory,
    Layer = UILayer.Normal,
    View = require "UI.PangMen.Story.PangMenStoryView",
    Ctrl = require "UI.PangMen.Story.PangMenStoryCtrl",
    PrefabPath = "Assets/Main/Prefabs/UI/PangMen/PangMenStory.prefab",
    Priority = 5,
    isBlur = false,
    hideCamera = false,
}

return {
    PangMenStory = PangMenStory,
}
