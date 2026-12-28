--[[
-- Demo 第二个界面视图
-- 共用背景 + 返回按钮，点击关闭自身回到上一个界面（主界面）
--]]

local DemoSecondView = BaseClass("DemoSecondView", UIBaseView)
local base = UIBaseView

function DemoSecondView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function DemoSecondView:ComponentDefine()
    self.bgImage = self:AddComponent(UIImage, "Bg")
    self.titleText = self:AddComponent(UITextMeshProUGUIEx, "Content/Title")
    self.backBtn = self:AddComponent(UIButton, "Content/BackBtn")

    self.backBtn:SetOnClick(BindCallback(self, self.OnBackClick))
end

function DemoSecondView:DataDefine()
end

function DemoSecondView:DataDestroy()
end

function DemoSecondView:OnEnable()
    base.OnEnable(self)
    self.bgImage:LoadSprite(UIAssets.DemoBg)
    self.titleText:SetText("第二个界面")
end

function DemoSecondView:OnBackClick()
    -- 关闭当前窗口即回到栈中的上一个界面（DemoMain）
    self:CloseSelf()
end

function DemoSecondView:OnDisable()
    base.OnDisable(self)
end

function DemoSecondView:OnDestroy()
    self:DataDestroy()
    base.OnDestroy(self)
end

return DemoSecondView
