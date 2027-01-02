--[[
-- 麻将 挑战日历弹窗 - 视图
-- 节点路径对应 MahjongChallenge.prefab（静态骨架）：
--   Panel/TextTitle                       标题
--   Panel/ButtonPrevMonth / ButtonNextMonth / TextMonth   月份切换
--   Panel/WeekHeader                      星期表头（静态文本）
--   Panel/DayGrid                         6×7 日期格容器（日期格在运行时一次性创建）
--   Panel/ProgressText / BadgeText        本月进度与全勤徽章
--   Panel/RuleText                        选中日期的变体规则卡与历史最佳
--   Panel/ButtonStart / ButtonClose       开始挑战 / 关闭
-- 日期格为动态创建：每个格子 = 背景 Image + 原生 Button + 两段 TMP 文本（日期 / 星标）。
--]]
local MahjongChallengeView = BaseClass("MahjongChallengeView", UIBaseView)
local base = UIBaseView

local GameObject = CS.UnityEngine.GameObject
local Vector2 = CS.UnityEngine.Vector2
local RectTransform = typeof(CS.UnityEngine.RectTransform)
local UnityImage = typeof(CS.UnityEngine.UI.Image)
local UnityButton = typeof(CS.UnityEngine.UI.Button)
local NewTMPText = typeof(CS.NewTMPText)
local TMPAlign = CS.TMPro.TextAlignmentOptions

-- 日期格布局：DayGrid 尺寸 700×580（面板 720×1320，适配 750×1750 竖屏），7 列 × 6 行
local GRID_COLS = 7
local GRID_ROWS = 6
local GRID_WIDTH = 700
local CELL_W, CELL_H = 92, 88
local PITCH_X, PITCH_Y = 98, 94

local function NewRect(name, parent, x, y, w, h)
    local go = GameObject(name, RectTransform)
    local rt = go.transform
    rt:SetParent(parent, false)
    rt.anchorMin = Vector2(0.5, 0.5)
    rt.anchorMax = Vector2(0.5, 0.5)
    rt.pivot = Vector2(0.5, 0.5)
    rt.anchoredPosition = Vector2(x, y)
    rt.sizeDelta = Vector2(w, h)
    return go
end

function MahjongChallengeView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
    self:BuildDayGrid()
end

function MahjongChallengeView:ComponentDefine()
    self.titleText    = self:AddComponent(UITextMeshProUGUIEx, "Panel/TextTitle")
    self.monthText    = self:AddComponent(UITextMeshProUGUIEx, "Panel/TextMonth")
    self.progressText = self:AddComponent(UITextMeshProUGUIEx, "Panel/ProgressText")
    self.badgeText    = self:AddComponent(UITextMeshProUGUIEx, "Panel/BadgeText")
    self.ruleText     = self:AddComponent(UITextMeshProUGUIEx, "Panel/RuleText")
    self.dayGrid      = self:AddComponent(UIBaseContainer, "Panel/DayGrid")
    self.prevBtn      = self:AddComponent(UIButton, "Panel/ButtonPrevMonth")
    self.nextBtn      = self:AddComponent(UIButton, "Panel/ButtonNextMonth")
    self.startBtn     = self:AddComponent(UIButton, "Panel/ButtonStart")
    self.closeBtn     = self:AddComponent(UIButton, "Panel/ButtonClose")

    if self.prevBtn then self.prevBtn:SetOnClick(BindCallback(self, self.OnPrevMonthClick)) end
    if self.nextBtn then self.nextBtn:SetOnClick(BindCallback(self, self.OnNextMonthClick)) end
    if self.startBtn then self.startBtn:SetOnClick(BindCallback(self, self.OnStartClick)) end
    if self.closeBtn then self.closeBtn:SetOnClick(BindCallback(self, self.OnCloseClick)) end

    -- 复用标题 TMP 字体给动态创建的日期文本
    local titleGo = self.transform:Find("Panel/TextTitle")
    if titleGo then
        local tmp = titleGo:GetComponent(NewTMPText)
        if tmp then self.font = tmp.font end
    end
end

function MahjongChallengeView:DataDefine()
    self.cells = {}
end

function MahjongChallengeView:DataDestroy()
    self.cells = {}
    self.font = nil
end

--- 创建 42 个日期格（一次性，刷新时只改文本/颜色/可用态）
function MahjongChallengeView:BuildDayGrid()
    local parent = self.dayGrid and self.dayGrid.transform or self.transform:Find("Panel/DayGrid")
    if not parent then
        Logger.LogError("[MahjongChallengeView] DayGrid not found")
        return
    end
    local offsetX = (GRID_WIDTH - GRID_COLS * PITCH_X) * 0.5
    for i = 1, GRID_COLS * GRID_ROWS do
        local col = (i - 1) % GRID_COLS
        local row = math.floor((i - 1) / GRID_COLS)
        local go = GameObject("DayCell_" .. i, RectTransform)
        local rt = go.transform
        rt:SetParent(parent, false)
        rt.anchorMin = Vector2(0, 1)
        rt.anchorMax = Vector2(0, 1)
        rt.pivot = Vector2(0.5, 0.5)
        rt.anchoredPosition = Vector2(offsetX + (col + 0.5) * PITCH_X, -(row + 0.5) * PITCH_Y)
        rt.sizeDelta = Vector2(CELL_W, CELL_H)

        local unityImage = go:AddComponent(UnityImage)
        unityImage.raycastTarget = true
        local unityButton = go:AddComponent(UnityButton)
        unityButton.targetGraphic = unityImage
        local image = self:AddComponent(UIImage, go)
        local button = self:AddComponent(UIButton, go)
        button:SetOnClick(BindCallback(self, self.OnDayClick, i))

        local label = self:NewCellText("DayLabel", rt, 0, 12, 88, 42, 32)
        local sub   = self:NewCellText("DaySub",   rt, 0, -24, 88, 28, 19)

        self.cells[i] = {
            root = go,
            image = image,
            button = button,
            label = label,
            sub = sub,
            dateKey = nil,
        }
    end
end

function MahjongChallengeView:NewCellText(name, parent, x, y, w, h, size)
    local go = NewRect(name, parent, x, y, w, h)
    local tmp = go:AddComponent(NewTMPText)
    tmp.font = self.font
    tmp.fontSize = size
    tmp.alignment = TMPAlign.Center
    tmp.raycastTarget = false
    tmp.text = ""
    return tmp
end

function MahjongChallengeView:OnEnable()
    base.OnEnable(self)
    self:RefreshWindow()
    SoundUtil.PlayEffect(SoundAssets.Mahjong_PopUpClick)
end

--- 按日期状态给格子着色
function MahjongChallengeView:ApplyCellStyle(cell, info, selected, isToday, isCurrentMonth)
    local stars = info.stars or 0
    local cleared = stars > 0
    local bg
    if info.status == "future" then
        bg = { 0.15, 0.16, 0.18, 0.85 }
    elseif selected then
        bg = { 0.80, 0.60, 0.22, 1.0 }
    elseif info.trophy then
        bg = { 0.42, 0.32, 0.10, 0.95 }
    elseif cleared then
        bg = { 0.16, 0.32, 0.25, 0.95 }
    elseif isToday then
        bg = { 0.16, 0.28, 0.46, 0.95 }
    else
        bg = { 0.20, 0.23, 0.28, 0.95 }
    end
    if not isCurrentMonth and not selected then
        -- 归档月份整体压暗，表示只读
        bg = { bg[1] * 0.55, bg[2] * 0.55, bg[3] * 0.55, bg[4] }
    end
    cell.image:SetColorRGBA(bg[1], bg[2], bg[3], bg[4])

    local labelColor, subColor
    if info.status == "future" then
        labelColor = { 0.45, 0.45, 0.48, 1.0 }
        subColor = labelColor
    elseif selected then
        labelColor = { 0.10, 0.08, 0.05, 1.0 }
        subColor = labelColor
    elseif not isCurrentMonth then
        labelColor = { 0.68, 0.68, 0.70, 1.0 }
        subColor = { 0.78, 0.70, 0.40, 1.0 }
    else
        labelColor = { 0.96, 0.93, 0.86, 1.0 }
        subColor = cleared and { 1.0, 0.86, 0.42, 1.0 } or { 0.80, 0.84, 0.92, 1.0 }
    end
    cell.label:Set_color(labelColor[1], labelColor[2], labelColor[3], labelColor[4])
    cell.sub:Set_color(subColor[1], subColor[2], subColor[3], subColor[4])

    -- 字体 msyh SDF 缺 ★ 字形（会变方块并刷警告），星级统一用「N星」文字
    local subText = ""
    if cleared then
        subText = string.format("%d星", math.min(3, stars))
        if info.trophy then subText = subText .. " 杯" end
    elseif isToday then
        subText = "今日"
    end
    cell.label.text = tostring(info.day)
    cell.sub.text = subText
    cell.button:SetInteractable(info.status ~= "future")
    cell.root:SetActive(true)
end

function MahjongChallengeView:RefreshWindow()
    local ctrl = self.ctrl
    if not ctrl then return end
    local year, month = ctrl:GetViewYear(), ctrl:GetViewMonth()
    local isCurrentMonth = ctrl:IsViewingCurrentMonth()

    if self.titleText then self.titleText:SetText("CHALLENGE") end
    if self.monthText then self.monthText:SetText(string.format("%04d-%02d", year, month)) end

    -- 日期格
    local days = ctrl:GetMonthDays() or {}
    local firstWeekday = ctrl:GetFirstWeekday(year, month)
    local selectedKey = ctrl:GetSelectedDateKey()
    local todayKey = ctrl:GetTodayDateKey()
    for i, cell in ipairs(self.cells) do
        local day = i - firstWeekday + 1
        local info = days[day]
        if info then
            cell.dateKey = info.dateKey
            self:ApplyCellStyle(cell, info, selectedKey == info.dateKey, todayKey == info.dateKey, isCurrentMonth)
        else
            cell.dateKey = nil
            cell.root:SetActive(false)
        end
    end

    if self.prevBtn then self.prevBtn:SetInteractable(ctrl:CanPrevMonth()) end
    if self.nextBtn then self.nextBtn:SetInteractable(ctrl:CanNextMonth()) end

    -- 月度进度与徽章
    local progress = ctrl:GetMonthProgress() or { cleared = 0, elapsed = 0, total = 0, badge = false }
    local trophies = 0
    for _, d in ipairs(days) do
        if d.trophy then trophies = trophies + 1 end
    end
    if self.progressText then
        self.progressText:SetText(string.format("本月进度：%d / %d 天已通关", progress.cleared or 0, progress.elapsed or 0))
    end
    if self.badgeText then
        local badgeText
        if progress.badge then
            badgeText = string.format("全勤徽章：已获得 · 本月奖杯 %d 座", trophies)
        elseif not isCurrentMonth then
            badgeText = string.format("全勤徽章：未获得 · 本月奖杯 %d 座", trophies)
        else
            badgeText = string.format("全勤徽章：%d / %d · 本月奖杯 %d 座",
                progress.cleared or 0, progress.elapsed or 0, trophies)
        end
        self.badgeText:SetText(badgeText)
    end

    if self.ruleText then
        self.ruleText:SetText(ctrl:GetRuleText() or "")
    end

    if self.startBtn then
        self.startBtn:SetInteractable(ctrl:CanStartSelected())
    end
end

function MahjongChallengeView:OnPrevMonthClick()
    if self.ctrl and self.ctrl:PrevMonth() then
        SoundUtil.PlayEffect(SoundAssets.Mahjong_PopUpClick)
        self:RefreshWindow()
    end
end

function MahjongChallengeView:OnNextMonthClick()
    if self.ctrl and self.ctrl:NextMonth() then
        SoundUtil.PlayEffect(SoundAssets.Mahjong_PopUpClick)
        self:RefreshWindow()
    end
end

function MahjongChallengeView:OnDayClick(index)
    local cell = self.cells and self.cells[index]
    if not cell or not cell.dateKey then return end
    if self.ctrl and self.ctrl:SelectDay(cell.dateKey) then
        SoundUtil.PlayEffect(SoundAssets.Mahjong_PopUpClick)
        self:RefreshWindow()
    end
end

function MahjongChallengeView:OnStartClick()
    if self.ctrl then self.ctrl:StartSelected() end
end

function MahjongChallengeView:OnCloseClick()
    if self.ctrl then self.ctrl:CloseSelf() end
end

function MahjongChallengeView:OnAddListener()
    base.OnAddListener(self)
end

function MahjongChallengeView:OnRemoveListener()
    base.OnRemoveListener(self)
    self:RemoveAllUIListeners()
end

function MahjongChallengeView:OnDisable()
    base.OnDisable(self)
end

function MahjongChallengeView:OnDestroy()
    self:DataDestroy()
    base.OnDestroy(self)
end

return MahjongChallengeView
