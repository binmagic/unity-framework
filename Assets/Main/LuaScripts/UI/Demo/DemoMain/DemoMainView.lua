--[[
-- Demo 主界面视图
-- 共用背景 + 两个按钮：弹出快捷模态界面 / 跳转到第二个界面
--]]

local DemoMainView = BaseClass("DemoMainView", UIBaseView)
local base = UIBaseView

function DemoMainView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function DemoMainView:ComponentDefine()
    self.bgImage = self:AddComponent(UIImage, "Bg")
    self.titleText = self:AddComponent(UITextMeshProUGUIEx, "Content/Title")
    self.quickBtn = self:AddComponent(UIButton, "Content/QuickBtn")
    self.nextBtn = self:AddComponent(UIButton, "Content/NextBtn")

    self.quickBtn:SetOnClick(BindCallback(self, self.OnQuickClick))
    self.nextBtn:SetOnClick(BindCallback(self, self.OnNextClick))
end

function DemoMainView:DataDefine()
end

function DemoMainView:DataDestroy()
end

function DemoMainView:OnEnable()
    base.OnEnable(self)
    self.bgImage:LoadSprite(UIAssets.DemoBg)
    self.titleText:SetText("Demo 主界面")
end

function DemoMainView:OnQuickClick()
    UIManager:GetInstance():OpenWindow(UIWindowNames.DemoQuick)
end

function DemoMainView:OnNextClick()
    UIManager:GetInstance():OpenWindow(UIWindowNames.DemoSecond)
end

function DemoMainView:OnDisable()
    base.OnDisable(self)
end

function DemoMainView:OnDestroy()
    self:DataDestroy()
    base.OnDestroy(self)
end

return DemoMainView
