local DemoAgentFixture = {
    Name = UIWindowNames.DemoAgentFixture,
    Layer = UILayer.Normal,
    Ctrl = nil,
    View = require "UI.Demo.DemoAgentFixture.DemoAgentFixtureView",
    PrefabPath = "Assets/Main/Prefabs/UI/Demo/DemoAgentFixture.prefab",
    Priority = 4,
    isBlur = false,
    hideCamera = false,
}

return {
    DemoAgentFixture = DemoAgentFixture,
}
