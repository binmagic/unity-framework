--[[
-- 麻将主界面/地图 - 视图
-- UI 布局按原项目 1_Map_Simple.unity 的 CanvasScene 重建在 MahjongMain.prefab 中：
--   Start Screen BKG 背景 + Game Title Logo + BottomMapGui 三个按钮。
--
-- 节点路径：
--   BottomMapGui/ButtonNextLevel/TextLevel   下一关按钮上的关卡文字
--   BottomMapGui/ButtonNextLevel             开始/下一关
--   BottomMapGui/ButtonAchievements          成就
--   BottomMapGui/ButtonSettings              设置
--]]
local MahjongGame = require "DataCenter.Mahjong.MahjongGame"
local MahjongMainView = BaseClass("MahjongMainView", UIBaseView)
local base = UIBaseView

function MahjongMainView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
end

function MahjongMainView:ComponentDefine()
    self.levelText = self:AddComponent(UITextMeshProUGUIEx, "BottomMapGui/ButtonNextLevel/TextLevel")
    self.startBtn = self:AddComponent(UIButton, "BottomMapGui/ButtonNextLevel")
    self.achievementsBtn = self:AddComponent(UIButton, "BottomMapGui/ButtonAchievements")
    self.settingsBtn = self:AddComponent(UIButton, "BottomMapGui/ButtonSettings")

    if self.startBtn then
        self.startBtn:SetOnClick(BindCallback(self, self.OnStartClick))
    end
    if self.achievementsBtn then
        self.achievementsBtn:SetOnClick(BindCallback(self, self.OnAchievementsClick))
    end
    if self.settingsBtn then
        self.settingsBtn:SetOnClick(BindCallback(self, self.OnSettingsClick))
    end
end

function MahjongMainView:OnEnable()
    base.OnEnable(self)
    self:RefreshWindow()
end

function MahjongMainView:RefreshWindow()
    local game = MahjongGame.GetInstance()
    local level = game and game:GetStartLevel() or 1
    if self.levelText then
        self.levelText:SetText("Level " .. tostring(level))
    end
end

function MahjongMainView:OnStartClick()
    self.ctrl:NextLevel()
end

function MahjongMainView:OnAchievementsClick()
    self.ctrl:OpenAchievements()
end

function MahjongMainView:OnSettingsClick()
    self.ctrl:OpenSettings()
end

function MahjongMainView:OnAddListener()
    base.OnAddListener(self)
end

function MahjongMainView:OnRemoveListener()
    base.OnRemoveListener(self)
    self:RemoveAllUIListeners()
end

function MahjongMainView:OnDisable()
    base.OnDisable(self)
end

function MahjongMainView:OnDestroy()
    base.OnDestroy(self)
end

return MahjongMainView
