--[[
-- Demo 主界面视图
-- 共用背景 + 三个按钮：弹出快捷模态界面 / 跳转到第二个界面 / 看视频得奖励（统一服务层广告入口）
-- 广告入口纪律：caps×配置驱动显隐（IsAdEnabled），发奖只判 errCode==0 且 ended==true（D6），
-- 降级文案走 MiniGameManager:GetAdErrorDesc；本窗口为演示根界面，奖励仅 Toast 提示，无游戏状态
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
    self.adBtn = self:AddComponent(UIButton, "Content/AdBtn")

    self.quickBtn:SetOnClick(BindCallback(self, self.OnQuickClick))
    self.nextBtn:SetOnClick(BindCallback(self, self.OnNextClick))
    self.adBtn:SetOnClick(BindCallback(self, self.OnAdClick))
end

function DemoMainView:DataDefine()
end

function DemoMainView:DataDestroy()
end

function DemoMainView:OnEnable()
    base.OnEnable(self)
    self.bgImage:LoadSprite(UIAssets.DemoBg)
    self.titleText:SetText("Demo 主界面")

    -- 广告入口：caps×配置双重判定显隐；可用则预热（prepare 幂等，未就绪先加载）
    local mg = DataCenter.MiniGameManager
    local adEnabled = mg:IsAdEnabled("reward")
    self.adBtn:SetActive(adEnabled)
    if adEnabled then
        mg:AdRewardPrepare(mg:GetAdUnitId("reward"))
    end
end

function DemoMainView:OnQuickClick()
    UIManager:GetInstance():OpenWindow(UIWindowNames.DemoQuick)
end

function DemoMainView:OnNextClick()
    UIManager:GetInstance():OpenWindow(UIWindowNames.DemoSecond)
end

--- 看视频得奖励：统一服务层一站式流程（启用检查→prepare→show→埋点），ended==true 才发奖（D6）
function DemoMainView:OnAdClick()
    local mg = DataCenter.MiniGameManager
    mg:RequestRewardAd("reward", "demo_main", function(payload)
        local errCode = payload.errCode or 9
        if errCode == 0 and payload.data and payload.data.ended == true then
            -- 演示场景无游戏状态，奖励以 DemoTips 呈现；正式业务在此发奖（参考原 LianLianRevive 的广播模式）
            UIManager:GetInstance():OpenWindow(UIWindowNames.DemoTips, { desc = "观看完成，奖励已发放（演示）" })
        else
            UIManager:GetInstance():OpenWindow(UIWindowNames.DemoTips, { desc = mg:GetAdErrorDesc(errCode) })
        end
    end)
end

function DemoMainView:OnDisable()
    base.OnDisable(self)
end

function DemoMainView:OnDestroy()
    self:DataDestroy()
    base.OnDestroy(self)
end

return DemoMainView
