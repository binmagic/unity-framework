--[[
-- 麻将 挑战胜利弹窗 - 视图
-- 节点路径对应 MahjongChallengeWin.prefab（由 build-win-prefab.mjs 生成的静态骨架）：
--   Panel/TextTitle            标题 CHALLENGE CLEAR
--   Panel/TextDate             日期 · 变体名
--   Panel/TextRankLabel        「榜单分数」标签
--   Panel/TextRankScore        榜单分数大字
--   Panel/TextRecord           NEW RECORD 新纪录提示（非新纪录时隐藏）
--   Panel/TextBreakdown        积分 + 时间奖励 构成
--   Panel/TextTime             用时 / 标准用时
--   Panel/TextStars            通关评价星级
--   Panel/TextTrophy           奖杯 / 月度徽章 / 本月进度
--   Panel/TextBest             历史最佳榜单分与用时
--   Panel/TextFormula          榜单分计算公式说明
--   Panel/ButtonRetry          再挑战一次
--   Panel/ButtonBack           返回日历
--]]
local MahjongChallengeWinView = BaseClass("MahjongChallengeWinView", UIBaseView)
local base = UIBaseView

function MahjongChallengeWinView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function MahjongChallengeWinView:ComponentDefine()
    self.titleText     = self:AddComponent(UITextMeshProUGUIEx, "Panel/TextTitle")
    self.dateText      = self:AddComponent(UITextMeshProUGUIEx, "Panel/TextDate")
    self.rankLabelText = self:AddComponent(UITextMeshProUGUIEx, "Panel/TextRankLabel")
    self.rankScoreText = self:AddComponent(UITextMeshProUGUIEx, "Panel/TextRankScore")
    self.recordText    = self:AddComponent(UITextMeshProUGUIEx, "Panel/TextRecord")
    self.breakdownText = self:AddComponent(UITextMeshProUGUIEx, "Panel/TextBreakdown")
    self.timeText      = self:AddComponent(UITextMeshProUGUIEx, "Panel/TextTime")
    self.starsText     = self:AddComponent(UITextMeshProUGUIEx, "Panel/TextStars")
    self.trophyText    = self:AddComponent(UITextMeshProUGUIEx, "Panel/TextTrophy")
    self.bestText      = self:AddComponent(UITextMeshProUGUIEx, "Panel/TextBest")
    self.formulaText   = self:AddComponent(UITextMeshProUGUIEx, "Panel/TextFormula")
    self.retryBtn      = self:AddComponent(UIButton, "Panel/ButtonRetry")
    self.backBtn       = self:AddComponent(UIButton, "Panel/ButtonBack")

    if self.retryBtn then self.retryBtn:SetOnClick(BindCallback(self, self.OnRetryClick)) end
    if self.backBtn then self.backBtn:SetOnClick(BindCallback(self, self.OnBackClick)) end
end

function MahjongChallengeWinView:DataDefine()
end

function MahjongChallengeWinView:DataDestroy()
end

function MahjongChallengeWinView:OnEnable()
    base.OnEnable(self)
    self:RefreshWindow()
    SoundUtil.PlayEffect(SoundAssets.Mahjong_Win)
end

--- 刷新窗口：榜单分 / 构成 / 用时 / 星级 / 奖杯 / 历史最佳
function MahjongChallengeWinView:RefreshWindow()
    local ctrl = self.ctrl
    if not ctrl then return end
    if self.titleText then self.titleText:SetText("CHALLENGE CLEAR") end
    if self.dateText then self.dateText:SetText(ctrl:GetSubtitle()) end
    if self.rankLabelText then self.rankLabelText:SetText("榜单分数") end
    if self.rankScoreText then self.rankScoreText:SetText(ctrl:GetRankScoreText()) end
    if self.recordText then
        self.recordText:SetActive(ctrl:IsNewRecord())
        self.recordText:SetText("NEW RECORD  新纪录")
    end
    if self.breakdownText then self.breakdownText:SetText(ctrl:GetBreakdownText()) end
    if self.timeText then self.timeText:SetText(ctrl:GetTimeText()) end
    if self.starsText then self.starsText:SetText(ctrl:GetStarsText()) end
    if self.trophyText then self.trophyText:SetText(ctrl:GetTrophyText()) end
    if self.bestText then self.bestText:SetText(ctrl:GetBestText()) end
    if self.formulaText then self.formulaText:SetText(ctrl:GetFormulaText()) end
end

function MahjongChallengeWinView:OnRetryClick()
    if self.ctrl then self.ctrl:Retry() end
end

function MahjongChallengeWinView:OnBackClick()
    if self.ctrl then self.ctrl:BackToCalendar() end
end

function MahjongChallengeWinView:OnAddListener()
    base.OnAddListener(self)
end

function MahjongChallengeWinView:OnRemoveListener()
    base.OnRemoveListener(self)
    self:RemoveAllUIListeners()
end

function MahjongChallengeWinView:OnDisable()
    base.OnDisable(self)
end

function MahjongChallengeWinView:OnDestroy()
    self:DataDestroy()
    base.OnDestroy(self)
end

return MahjongChallengeWinView
