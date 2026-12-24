--[[
-- 麻将主界面 - 视图（占位桥接层）
-- 不绑定场景 HUD 节点：麻将场景副本中的 HeaderGui/FooterGui/ScoreCounter 等
-- 由 C# 控制器（HeaderGUIController/FooterGUIController 等）在场景内直接驱动，
-- Lua 层重复接管会导致双重 UI。此 View 仅提供生命周期钩子。
--]]
local MahjongMainView = BaseClass("MahjongMainView", UIBaseView)
local base = UIBaseView

function MahjongMainView:OnCreate()
    base.OnCreate(self)
end

function MahjongMainView:OnEnable()
    base.OnEnable(self)
end

function MahjongMainView:OnAddListener()
    base.OnAddListener(self)
end

function MahjongMainView:OnRemoveListener()
    base.OnRemoveListener(self)
    self:RemoveAllUIListeners()
end

function MahjongMainView:OnDisable()
    base.OnDisable(self)
end

function MahjongMainView:OnDestroy()
    base.OnDestroy(self)
end

return MahjongMainView
