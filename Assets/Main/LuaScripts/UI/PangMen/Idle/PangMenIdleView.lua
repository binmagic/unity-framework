--[[
-- [INPUT]: 依赖 PangMenGame、PangMenIdleModel、UIBaseView/UIButton/UIImage/UITextMeshProUGUI/UITMPInput
-- [OUTPUT]: 绑定 PangMenIdle 预制体，刷新挂机状态与预览，处理预设/自定义时长、开始/领取/取消/关闭、Toast（支持指定时长）
-- [POS]: P4 挂机窗口视图层，对应 H5 ui/lobby.js openIdle 的 DOM 状态切换
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local PangMenGame = require "Game.PangMen.Services.PangMenGame"
local PangMenIdleModel = require "UI.PangMen.Idle.PangMenIdleModel"

local PangMenIdleView = BaseClass("PangMenIdleView", UIBaseView)
local base = UIBaseView

local TOAST_SECONDS = 1.8
local REFRESH_SECONDS = 1.0

function PangMenIdleView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function PangMenIdleView:ComponentDefine()
    self.titleText = self:AddComponent(UITextMeshProUGUI, "TitleText")
    self.rateText = self:AddComponent(UITextMeshProUGUI, "RateText")
    self.balanceText = self:AddComponent(UITextMeshProUGUI, "BalanceText")

    self.runningPanel = self:AddComponent(UIBaseComponent, "Panel/RunningPanel")
    self.startPanel = self:AddComponent(UIBaseComponent, "Panel/StartPanel")
    self.progressFill = self:AddComponent(UIImage, "Panel/RunningPanel/ProgressBg/ProgressFill")
    self.progressText = self:AddComponent(UITextMeshProUGUI, "Panel/RunningPanel/ProgressText")
    self.claimText = self:AddComponent(UITextMeshProUGUI, "Panel/RunningPanel/ClaimText")
    self.runningWarnText = self:AddComponent(UITextMeshProUGUI, "Panel/RunningPanel/RunningWarnText")
    self.claimBtn = self:AddComponent(UIButton, "Panel/RunningPanel/ClaimBtn")
    self.claimLabel = self:AddComponent(UITextMeshProUGUI, "Panel/RunningPanel/ClaimBtn/Text")
    self.cancelBtn = self:AddComponent(UIButton, "Panel/RunningPanel/CancelBtn")

    self.startWarnText = self:AddComponent(UITextMeshProUGUI, "Panel/StartPanel/StartWarnText")
    self.previewText = self:AddComponent(UITextMeshProUGUI, "Panel/StartPanel/PreviewText")
    self.startBtn = self:AddComponent(UIButton, "Panel/StartPanel/StartBtn")
    self.untilBtn = self:AddComponent(UIButton, "Panel/StartPanel/UntilBtn")
    self.presetBtns = {}
    self.presetLabels = {}
    for i = 1, 4 do
        local idx = i
        local btn = self:AddComponent(UIButton, "Panel/StartPanel/Preset" .. i .. "Btn")
        self.presetBtns[i] = btn
        self.presetLabels[i] = self:AddComponent(UITextMeshProUGUI, "Panel/StartPanel/Preset" .. i .. "Btn/Text")
        btn:SetOnClick(BindCallback(self, function() self:OnPresetClick(idx) end))
    end

    self.customInput = self:AddComponent(UITMPInput, "Panel/StartPanel/CustomInput")

    self.closeBtn = self:AddComponent(UIButton, "CloseBtn")
    self.toastText = self:AddComponent(UITextMeshProUGUI, "ToastText")

    self.claimBtn:SetOnClick(BindCallback(self, self.OnClaimClick))
    self.cancelBtn:SetOnClick(BindCallback(self, self.OnCancelClick))
    self.startBtn:SetOnClick(BindCallback(self, self.OnStartClick))
    self.untilBtn:SetOnClick(BindCallback(self, self.OnUntilClick))
    self.customInput:SetOnValueChange(BindCallback(self, self.OnCustomValueChange))
    self.closeBtn:SetOnClick(BindCallback(self, self.OnCloseClick))
end

function PangMenIdleView:DataDefine()
    self.idle = nil
    self.minutes = nil
    self.presetMinutes = {}
    for _, preset in ipairs(PangMenIdleModel.presets()) do
        self.presetMinutes[#self.presetMinutes + 1] = preset.minutes
    end
    self.toastTimer = 0
    self.tickTimer = 0
end

function PangMenIdleView:OnEnable()
    base.OnEnable(self)
    local game = PangMenGame:GetInstance()
    self.idle = game.idle
    self.minutes = self.idle:defaultMinutes()
    self.customInput:SetText('')
    self.toastTimer = 0
    self.tickTimer = 0
    self:RefreshView()
    game.guide:say('idle_first')
end

function PangMenIdleView:OnDisable()
    self.idle = nil
    base.OnDisable(self)
end

function PangMenIdleView:RefreshView()
    if not self.idle then return end
    local snap = PangMenIdleModel.snapshot(self.idle, self.minutes)
    self.titleText:SetText('枯坐修行')
    self.rateText:SetText(snap.rateText)
    self.balanceText:SetText(snap.balanceText)
    self.runningPanel:SetActive(snap.running)
    self.startPanel:SetActive(not snap.running)
    if snap.running then
        self.progressFill:SetFillAmount(snap.progress or 0)
        self.progressText:SetText(snap.progressText)
        self.claimText:SetText(snap.claimText)
        self.runningWarnText:SetText(snap.warnText or '')
        self.claimLabel:SetText(snap.claimLabel)
        self.claimBtn:SetInteractable(snap.claimEnabled)
    else
        self.startWarnText:SetText(snap.warnText or '')
        self.previewText:SetText(snap.previewText or '')
        self.startBtn:SetInteractable(snap.startEnabled)
        self.untilBtn:SetInteractable(snap.untilEnabled)
        for i, preset in ipairs(snap.presets) do
            local label = preset.label
            if preset.minutes == self.minutes then
                -- U+2713 不在 NotoSansSC 字库里会渲染成方块，用字库内的 √
                label = '√ ' .. label
            end
            self.presetLabels[i]:SetText(label)
        end
    end
end

function PangMenIdleView:Update()
    -- 框架 UpdateManager 的回调不带参数（见 UIBaseContainer），时间必须自己从 Unity 取，
    -- 否则 dt 为 nil：toast 不会消失、挂机进度也不会刷新
    local dt = 0.016
    if CS and CS.UnityEngine and CS.UnityEngine.Time then
        dt = CS.UnityEngine.Time.deltaTime
    end
    if dt > 0.1 then dt = 0.1 end
    if self.toastTimer > 0 then
        self.toastTimer = self.toastTimer - dt
        if self.toastTimer <= 0 then
            self.toastTimer = 0
            self.toastText:SetText('')
        end
    end
    if not self.idle then return end
    self.tickTimer = self.tickTimer + dt
    if self.tickTimer >= REFRESH_SECONDS then
        self.tickTimer = self.tickTimer - math.floor(self.tickTimer)
        local msg = self.idle:tickAutoStop()
        if msg then
            self:ShowToast(msg)
        end
        self:RefreshView()
    end
end

function PangMenIdleView:ShowToast(text, duration)
    if text == nil or text == '' then return end
    self.toastText:SetText(text)
    self.toastTimer = duration or TOAST_SECONDS
end

function PangMenIdleView:OnPresetClick(idx)
    if not self.idle or self.idle:status().running then return end
    self.minutes = self.presetMinutes[idx]
    self.customInput:SetText('')
    self:RefreshView()
end

function PangMenIdleView:OnCustomValueChange(text)
    if not self.idle or self.idle:status().running then return end
    local minutes = PangMenIdleModel.parseCustomMinutes(text)
    if not minutes then return end
    self.minutes = minutes
    self:RefreshView()
end

function PangMenIdleView:OnStartClick()
    if not self.idle then return end
    local res = self.idle:startFixed(self.minutes)
    self:ShowToast(PangMenIdleModel.startMessage(res))
    self:RefreshView()
end

function PangMenIdleView:OnUntilClick()
    if not self.idle then return end
    local res = self.idle:startUntilEmpty()
    self:ShowToast(PangMenIdleModel.untilMessage(res))
    self:RefreshView()
end

function PangMenIdleView:OnClaimClick()
    if not self.idle then return end
    local st = self.idle:status()
    if st.claimable <= 0 then
        self.idle:cancel()
        if st.daoFull then
            self:ShowToast('道行已满，挂机已停止')
        elseif self.idle:affordablePeriods() <= 0 then
            self:ShowToast('灵石不足，挂机已停止')
        else
            self:ShowToast('尚未满 5 分钟，稍后再来')
        end
        self:RefreshView()
        return
    end
    local res = self.idle:claim()
    self:ShowToast(PangMenIdleModel.claimMessage(res))
    self:RefreshView()
end

function PangMenIdleView:OnCancelClick()
    if not self.idle then return end
    local res = self.idle:cancel()
    if res and res.ok then
        self:ShowToast('已取消挂机，灵石未扣除')
    end
    self:RefreshView()
end

function PangMenIdleView:OnCloseClick()
    self.ctrl:Close()
end

return PangMenIdleView
