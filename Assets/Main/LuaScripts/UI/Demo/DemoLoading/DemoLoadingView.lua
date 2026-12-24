--[[
-- Demo 加载界面视图
-- 显示共用背景与 Loading 文案，短暂停留后打开主界面并关闭自身
--]]

local LOAD_DURATION = 1.5

local DemoLoadingView = BaseClass("DemoLoadingView", UIBaseView)
local base = UIBaseView

function DemoLoadingView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function DemoLoadingView:ComponentDefine()
    self.bgImage = self:AddComponent(UIImage, "Bg")
    self.titleText = self:AddComponent(UITextMeshProUGUIEx, "Content/Title")
    self.loadingText = self:AddComponent(UITextMeshProUGUIEx, "Content/LoadingText")
end

function DemoLoadingView:DataDefine()
    self.loadTimer = nil
end

function DemoLoadingView:DataDestroy()
    if self.loadTimer then
        self.loadTimer:Stop()
        self.loadTimer = nil
    end
end

function DemoLoadingView:OnEnable()
    base.OnEnable(self)
    self.bgImage:LoadSprite(UIAssets.DemoBg)
    self.titleText:SetText("Demo")
    self.loadingText:SetText("Loading...")

    if self.loadTimer then
        self.loadTimer:Stop()
    end
    self.loadTimer = TimerManager:GetInstance():DelayInvoke(BindCallback(self, self.OnLoadDone), LOAD_DURATION)
end

function DemoLoadingView:OnLoadDone()
    self.loadTimer = nil
    UIManager:GetInstance():OpenWindow(UIWindowNames.DemoMain)
    self:CloseSelf()
end

function DemoLoadingView:OnDisable()
    base.OnDisable(self)
    if self.loadTimer then
        self.loadTimer:Stop()
        self.loadTimer = nil
    end
end

function DemoLoadingView:OnDestroy()
    self:DataDestroy()
    base.OnDestroy(self)
end

return DemoLoadingView
