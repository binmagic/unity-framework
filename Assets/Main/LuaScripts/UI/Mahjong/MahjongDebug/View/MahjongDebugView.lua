--[[
-- 麻将 Debug 面板 - 视图
-- 左上角开关按钮 + 模态面板。面板内当前提供七个调试按钮 + 一个「替换」组合：
--   清理  清除棋盘最高层的所有牌
--   新建  按牌板规则在最高层之上再加一层
--   刷新  重新生成最高层所有牌的图案（改牌对象，不只是换贴图）
--   暗牌  把最高层的牌全部设为暗牌（牌背朝上）
--   任意牌 把最高层的牌全部设为任意牌（可与任何牌消除）
--   翻明  把所有暗牌翻回明牌
--   替换  下拉选一种特殊牌（暗牌/星牌/任意牌/万能牌-条/筒/万/字）+ 按钮：随机替换最高层一张牌
--   关卡重制 输入框（默认 0，1-based 关卡号；≤0 按第 1 关，超过最大关卡数则取最大）+「重制」按钮：
--             设置关卡数并同步通关进度，不主动跳转游戏页；棋盘已打开时原地重载该关，
--             否则仅写入进度，进入游戏后从该关开始，后续通关进入下一关也从该关继续
-- 结果通过 StatusText 回显（同时打日志），方便在 Editor 里确认生效。
--
-- 关于下拉：SpecialDropdown 是 prefab 里的完整 TMP_Dropdown 节点树
-- （Label / Arrow / Template[ScrollRect+RectMask2D] / Content / Item），
-- 与 lianlian 分支 LianLianDebug.prefab 的 MoveTypeDropdown 同构。
-- 这里只做 AddComponent 包装 + 填充选项，外观调整直接改 prefab。
--]]
local MahjongDebugView = BaseClass("MahjongDebugView", UIBaseView)
local base = UIBaseView

--- 用 ctrl 提供的特殊牌种类填充「替换」下拉，并记录 key 顺序
function MahjongDebugView:FillDropdown()
    if not self.dropdown then return end
    local dd = self.dropdown.unity_dropdown
    if not dd then return end
    self.kindKeys = {}
    local ctrl = self.ctrl
    local kinds = ctrl and ctrl:GetSpecialKinds() or nil
    if not kinds or #kinds == 0 then
        Logger.LogError("[MahjongDebug] 特殊牌种类为空，下拉无可选项")
        return
    end
    -- 包装类 UITMPDropdown 只提供 Clear/AddWithText，ClearOptions 与 RefreshShownValue 走原生组件
    self.dropdown:Clear()
    for i, k in ipairs(kinds) do
        self.kindKeys[i] = k.key
        self.dropdown:AddWithText(tostring(k.name))
    end
    self.dropdown:SetValueWithoutNotify(0)
    dd:RefreshShownValue()
end

--- 当前下拉选中的特殊牌 key
function MahjongDebugView:GetSelectedKind()
    if not self.dropdown then return nil end
    local idx = self.dropdown:GetValue() + 1
    return self.kindKeys and self.kindKeys[idx] or nil
end

function MahjongDebugView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
end

function MahjongDebugView:ComponentDefine()
    self.toggleBtn = self:AddComponent(UIButton, "ToggleBtn")
    self.panel = self:AddComponent(UIBaseComponent, "Panel")
    self.closeBtn = self:AddComponent(UIButton, "Panel/Content/CloseBtn")
    self.clearBtn = self:AddComponent(UIButton, "Panel/Content/ClearBtn")
    self.newBtn = self:AddComponent(UIButton, "Panel/Content/NewBtn")
    self.refreshBtn = self:AddComponent(UIButton, "Panel/Content/RefreshBtn")
    self.darkBtn = self:AddComponent(UIButton, "Panel/Content/DarkBtn")
    self.wildBtn = self:AddComponent(UIButton, "Panel/Content/WildBtn")
    self.revealBtn = self:AddComponent(UIButton, "Panel/Content/RevealBtn")
    self.statusText = self:AddComponent(UITextMeshProUGUIEx, "Panel/Content/StatusText")

    -- 替换：下拉 + 按钮（TMP_Dropdown 组件已在 prefab 里，UITMPDropdown 包装即可）
    self.replaceBtn = self:AddComponent(UIButton, "Panel/Content/ReplaceBtn")
    self.dropdown = self:AddComponent(UITMPDropdown, "Panel/Content/SpecialDropdown")
    if not self.dropdown then
        Logger.LogError("[MahjongDebug] Panel/Content/SpecialDropdown 缺少 TMP_Dropdown 组件")
    end

    -- 布局调参：Board 缩放 X / 缩放 Y / 位置 Y（默认回显当前实际生效值，X 位置恒为 0）
    -- prefab 中的输入框是 UnityEngine.UI.InputField，须用 UIInput 包装（UITMPInput 对应 TMP_InputField）
    self.scaleXInput = self:AddComponent(UIInput, "Panel/Content/BoardScaleXInput")
    self.scaleYInput = self:AddComponent(UIInput, "Panel/Content/BoardScaleYInput")
    self.posYInput = self:AddComponent(UIInput, "Panel/Content/BoardPosYInput")
    self.applyLayoutBtn = self:AddComponent(UIButton, "Panel/Content/ApplyLayoutBtn")
    self.resetLayoutBtn = self:AddComponent(UIButton, "Panel/Content/ResetLayoutBtn")

    -- 关卡重制：输入框（默认 0）+ 重制按钮
    self.levelInput = self:AddComponent(UIInput, "Panel/Content/LevelInput")
    self.resetLevelBtn = self:AddComponent(UIButton, "Panel/Content/ResetLevelBtn")
    if self.levelInput then self.levelInput:SetText("0") end

    -- 默认收起面板，只留左上角开关按钮
    self._open = false
    if self.panel then self.panel:SetActive(false) end

    if self.toggleBtn then
        self.toggleBtn:SetOnClick(BindCallback(self, self.OnToggleClick))
    end
    if self.closeBtn then
        self.closeBtn:SetOnClick(BindCallback(self, self.OnCloseClick))
    end
    if self.clearBtn then
        self.clearBtn:SetOnClick(BindCallback(self, self.OnClearClick))
    end
    if self.newBtn then
        self.newBtn:SetOnClick(BindCallback(self, self.OnNewClick))
    end
    if self.refreshBtn then
        self.refreshBtn:SetOnClick(BindCallback(self, self.OnRefreshClick))
    end
    if self.darkBtn then
        self.darkBtn:SetOnClick(BindCallback(self, self.OnDarkClick))
    end
    if self.wildBtn then
        self.wildBtn:SetOnClick(BindCallback(self, self.OnWildClick))
    end
    if self.revealBtn then
        self.revealBtn:SetOnClick(BindCallback(self, self.OnRevealClick))
    end
    if self.replaceBtn then
        self.replaceBtn:SetOnClick(BindCallback(self, self.OnReplaceClick))
    end
    if self.applyLayoutBtn then
        self.applyLayoutBtn:SetOnClick(BindCallback(self, self.OnApplyLayoutClick))
    end
    if self.resetLayoutBtn then
        self.resetLayoutBtn:SetOnClick(BindCallback(self, self.OnResetLayoutClick))
    end
    if self.resetLevelBtn then
        self.resetLevelBtn:SetOnClick(BindCallback(self, self.OnResetLevelClick))
    end
    -- 输入框回车 / 失焦即生效，也可以点「应用布局」一次性应用
    local onLayoutEndEdit = BindCallback(self, self.OnApplyLayoutClick)
    if self.scaleXInput then self.scaleXInput:SetOnEndEdit(onLayoutEndEdit) end
    if self.scaleYInput then self.scaleYInput:SetOnEndEdit(onLayoutEndEdit) end
    if self.posYInput then self.posYInput:SetOnEndEdit(onLayoutEndEdit) end
    self:FillDropdown()
    self:RefreshLayoutInputs()
    self:SetStatus("")
end

--- 把当前 Board 实际生效的布局值回填到 3 个输入框（留空 / 非法值表示恢复自动计算）
function MahjongDebugView:RefreshLayoutInputs()
    local ctrl = self.ctrl
    if not ctrl then return end
    local v = ctrl:GetBoardLayout() or {}
    if self.scaleXInput then self.scaleXInput:SetText(string.format("%.3f", v.scaleX or 0)) end
    if self.scaleYInput then self.scaleYInput:SetText(string.format("%.3f", v.scaleY or 0)) end
    if self.posYInput then self.posYInput:SetText(string.format("%.1f", v.posY or 0)) end
end

--- 解析输入框数值；空串或非数字返回 nil（由 AdaptLayout 自动计算）
local function ParseLayoutValue(input)
    if not input then return nil end
    local s = tostring(input:GetText() or "")
    s = string.match(s, "^%s*(.-)%s*$")
    if s == "" then return nil end
    return tonumber(s)
end

--- 应用 3 个布局输入值并立即重算 AdaptLayout
function MahjongDebugView:OnApplyLayoutClick()
    local ctrl = self.ctrl
    if not ctrl then return end
    local sx = ParseLayoutValue(self.scaleXInput)
    local sy = ParseLayoutValue(self.scaleYInput)
    local py = ParseLayoutValue(self.posYInput)
    local ok = ctrl:SetBoardLayout(sx, sy, py)
    self:RefreshLayoutInputs()
    local function fmt(v, f) return v ~= nil and string.format(f, v) or "自动" end
    local msg = ok
        and string.format("布局已应用：scaleX=%s scaleY=%s posY=%s（空值沿用自动计算）",
            fmt(sx, "%.3f"), fmt(sy, "%.3f"), fmt(py, "%.1f"))
        or "请先打开 MahjongPlay 窗口再调布局"
    Logger.Log("[MahjongDebug] " .. msg)
    self:SetStatus(msg)
end

--- 复位为 AdaptLayout 默认行为，并回填当前自动计算值
function MahjongDebugView:OnResetLayoutClick()
    local ctrl = self.ctrl
    if not ctrl then return end
    ctrl:ResetBoardLayout()
    self:RefreshLayoutInputs()
    local msg = "已复位 Board 布局为 AdaptLayout 默认值"
    Logger.Log("[MahjongDebug] " .. msg)
    self:SetStatus(msg)
end

--- 关卡重制：读取输入框关卡数，设置关卡并同步通关进度（不主动跳转游戏页）
function MahjongDebugView:OnResetLevelClick()
    local ctrl = self.ctrl
    if not ctrl then return end
    local text = self.levelInput and self.levelInput:GetText() or "0"
    local _, level, clamped, err, state = ctrl:ResetLevel(text)
    local msg
    if err == "invalid" then
        msg = "请输入整数关卡数（1 ~ " .. tostring(ctrl:GetMaxLevel()) .. "）"
    elseif err == "no_level" then
        msg = "关卡配置不存在：第 " .. tostring(level) .. " 关"
    elseif err then
        msg = "关卡重制失败，请查看日志"
    elseif state == "saved" then
        msg = string.format("已设置关卡数：第 %d 关（进入游戏后按该关开始）", level)
        if clamped then msg = msg .. "（已按可用关卡范围修正）" end
    else
        msg = string.format("关卡已重制：第 %d 关", level)
        if clamped then msg = msg .. "（已按可用关卡范围修正）" end
    end
    Logger.Log("[MahjongDebug] " .. msg)
    self:SetStatus(msg)
end

--- 面板内结果回显
function MahjongDebugView:SetStatus(text)
    if self.statusText then
        self.statusText:SetText(tostring(text or ""))
    end
end

function MahjongDebugView:OnToggleClick()
    self._open = not self._open
    if self.panel then self.panel:SetActive(self._open) end
end

function MahjongDebugView:OnCloseClick()
    self._open = false
    if self.panel then self.panel:SetActive(false) end
end

--- 清理：清除最高层的所有牌
function MahjongDebugView:OnClearClick()
    local ctrl = self.ctrl
    if not ctrl then return end
    local n = ctrl:ClearTopLayer()
    local msg = n > 0 and string.format("已清理最上层 %d 张牌", n) or "没有可清理的牌"
    Logger.Log("[MahjongDebug] " .. msg)
    self:SetStatus(msg)
end

--- 新建：按牌板规则在最高层之上再加一层
function MahjongDebugView:OnNewClick()
    local ctrl = self.ctrl
    if not ctrl then return end
    local n = ctrl:AddLayer()
    local msg = n > 0 and string.format("已新建一层 %d 张牌", n) or "没有可堆叠的位置"
    Logger.Log("[MahjongDebug] " .. msg)
    self:SetStatus(msg)
end

--- 刷新：重新生成最高层所有牌的图案
function MahjongDebugView:OnRefreshClick()
    local ctrl = self.ctrl
    if not ctrl then return end
    local n = ctrl:RefreshTopLayer()
    local msg = n > 0 and string.format("已刷新最上层 %d 张牌面", n) or "最上层没有牌"
    Logger.Log("[MahjongDebug] " .. msg)
    self:SetStatus(msg)
end

--- 暗牌：把最高层的牌全部设为暗牌（牌背朝上）
function MahjongDebugView:OnDarkClick()
    local ctrl = self.ctrl
    if not ctrl then return end
    local n = ctrl:DarkenTopLayer()
    local msg = n > 0 and string.format("已把最上层 %d 张牌设为暗牌", n) or "最上层没有可设的牌"
    Logger.Log("[MahjongDebug] " .. msg)
    self:SetStatus(msg)
end

--- 任意牌：把最高层的牌全部设为任意牌（可与任何牌消除）
function MahjongDebugView:OnWildClick()
    local ctrl = self.ctrl
    if not ctrl then return end
    local n = ctrl:WildTopLayer()
    local msg = n > 0 and string.format("已把最上层 %d 张牌设为任意牌", n) or "最上层没有可设的牌"
    Logger.Log("[MahjongDebug] " .. msg)
    self:SetStatus(msg)
end

--- 翻明：把所有暗牌翻回明牌
function MahjongDebugView:OnRevealClick()
    local ctrl = self.ctrl
    if not ctrl then return end
    local n = ctrl:RevealAll()
    local msg = n > 0 and string.format("已翻开 %d 张暗牌", n) or "当前没有暗牌"
    Logger.Log("[MahjongDebug] " .. msg)
    self:SetStatus(msg)
end

--- 替换：随机把最高层一张牌替换成下拉选中的特殊牌
function MahjongDebugView:OnReplaceClick()
    local ctrl = self.ctrl
    if not ctrl then return end
    local kind = self:GetSelectedKind()
    if not kind then
        local msg = "请先在下拉里选择一种特殊牌"
        Logger.Log("[MahjongDebug] " .. msg)
        self:SetStatus(msg)
        return
    end
    local name = self:GetKindName(kind)
    local id = ctrl:ReplaceRandomTopTile(kind)
    local msg
    if id then
        msg = string.format("已把最上层 1 张牌替换为「%s」", name)
    else
        msg = string.format("最上层没有可替换成「%s」的牌", name)
    end
    Logger.Log("[MahjongDebug] " .. msg)
    self:SetStatus(msg)
end

--- 取特殊牌 key 对应的显示名
function MahjongDebugView:GetKindName(key)
    local ctrl = self.ctrl
    local kinds = ctrl and ctrl:GetSpecialKinds() or nil
    if kinds then
        for _, k in ipairs(kinds) do
            if k.key == key then return tostring(k.name) end
        end
    end
    return tostring(key)
end

function MahjongDebugView:OnEnable()
    base.OnEnable(self)
    -- 换关 / 屏幕变化后重新打开面板时，回填当前生效值
    self:RefreshLayoutInputs()
end

function MahjongDebugView:OnDisable()
    base.OnDisable(self)
end

function MahjongDebugView:OnDestroy()
    base.OnDestroy(self)
end

function MahjongDebugView:OnAddListener()
    base.OnAddListener(self)
end

function MahjongDebugView:OnRemoveListener()
    base.OnRemoveListener(self)
end

return MahjongDebugView
