--[[
-- 麻将 Debug 面板 - 视图
-- 左上角开关按钮 + 模态面板。面板内当前提供三个调试按钮：
--   清理  清除棋盘最高层的所有牌
--   新建  按牌板规则在最高层之上再加一层
--   刷新  重新生成最高层所有牌的图案（改牌对象，不只是换贴图）
-- 结果通过 StatusText 回显（同时打日志），方便在 Editor 里确认生效。
--]]
local MahjongDebugView = BaseClass("MahjongDebugView", UIBaseView)
local base = UIBaseView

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
    self.statusText = self:AddComponent(UITextMeshProUGUIEx, "Panel/Content/StatusText")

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
    self:SetStatus("")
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

function MahjongDebugView:OnEnable()
    base.OnEnable(self)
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
