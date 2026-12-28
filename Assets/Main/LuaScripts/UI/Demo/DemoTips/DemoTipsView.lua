--[[
-- Demo 通用提示弹窗视图（轻量 Toast 替代）
-- 共用背景 + 遮罩 + Panel(Title/Desc)；打开时读 userdata.desc，1.5s 自动关闭，点遮罩提前关闭。
-- 背景：UICommonMessageBar 的嵌套 prefab 早已缺失（SLG 组件删除后遗留），Demo 流程不可用，
--       故在 Demo 模块内自建提示窗口；正式业务接广告降级提示时可按需换回修复后的通用消息条。
--]]

local TIPS_DURATION = 1.5

local DemoTipsView = BaseClass("DemoTipsView", UIBaseView)
local base = UIBaseView

function DemoTipsView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function DemoTipsView:ComponentDefine()
    self.bgImage = self:AddComponent(UIImage, "Bg")
    self.maskBtn = self:AddComponent(UIButton, "Mask")
    self.titleText = self:AddComponent(UITextMeshProUGUIEx, "Panel/Title")
    self.descText = self:AddComponent(UITextMeshProUGUIEx, "Panel/Desc")

    self.maskBtn:SetOnClick(BindCallback(self, self.OnMaskClick))
end

function DemoTipsView:DataDefine()
    self.closeTimer = nil
end

function DemoTipsView:DataDestroy()
    if self.closeTimer then
        self.closeTimer:Stop()
        self.closeTimer = nil
    end
end

function DemoTipsView:OnEnable()
    base.OnEnable(self)
    self.bgImage:LoadSprite(UIAssets.DemoBg)
    self.titleText:SetText("提示")
    local data = self:GetUserData() or {}
    self.descText:SetText(data.desc or "")

    if self.closeTimer then
        self.closeTimer:Stop()
    end
    self.closeTimer = TimerManager:GetInstance():DelayInvoke(BindCallback(self, self.OnTimeout), TIPS_DURATION)
end

function DemoTipsView:OnTimeout()
    self.closeTimer = nil
    self:CloseSelf()
end

function DemoTipsView:OnMaskClick()
    self:CloseSelf()
end

function DemoTipsView:OnDisable()
    base.OnDisable(self)
    if self.closeTimer then
        self.closeTimer:Stop()
        self.closeTimer = nil
    end
end

function DemoTipsView:OnDestroy()
    self:DataDestroy()
    base.OnDestroy(self)
end

return DemoTipsView