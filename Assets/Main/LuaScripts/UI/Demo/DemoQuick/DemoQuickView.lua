--[[
-- Demo 快捷界面（模态弹窗）视图
-- 背景为共用背景 + 半透明遮罩，点击遮罩（面板外区域）关闭
--]]

local DemoQuickView = BaseClass("DemoQuickView", UIBaseView)
local base = UIBaseView

function DemoQuickView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function DemoQuickView:ComponentDefine()
    self.bgImage = self:AddComponent(UIImage, "Bg")
    self.maskBtn = self:AddComponent(UIButton, "Mask")
    self.titleText = self:AddComponent(UITextMeshProUGUIEx, "Panel/Title")
    self.descText = self:AddComponent(UITextMeshProUGUIEx, "Panel/Desc")

    self.maskBtn:SetOnClick(BindCallback(self, self.OnMaskClick))
end

function DemoQuickView:DataDefine()
end

function DemoQuickView:DataDestroy()
end

function DemoQuickView:OnEnable()
    base.OnEnable(self)
    self.bgImage:LoadSprite(UIAssets.DemoBg)
    self.titleText:SetText("快捷界面")
    self.descText:SetText("点击空白处关闭")
end

function DemoQuickView:OnMaskClick()
    self:CloseSelf()
end

function DemoQuickView:OnDisable()
    base.OnDisable(self)
end

function DemoQuickView:OnDestroy()
    self:DataDestroy()
    base.OnDestroy(self)
end

return DemoQuickView
