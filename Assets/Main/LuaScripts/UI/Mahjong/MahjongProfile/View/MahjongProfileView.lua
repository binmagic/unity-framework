--[[
-- 麻将 玩家资料弹窗 - 视图
-- 节点路径对应干净副本 MahjongProfile.prefab（由源 prefab 剔除 C# 控制器后的副本）
--]]
local MahjongProfileView = BaseClass("MahjongProfileView", UIBaseView)
local base = UIBaseView

function MahjongProfileView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function MahjongProfileView:ComponentDefine()
    self.captionText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/Panel/TextCaption")
    self.nameText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/Panel/InputPanel/TextName")
    self.avatarsContainer = self:AddComponent(UIBaseContainer, "GuiMask/Panel/AvatarsPanel")
    self.closeBtn = self:AddComponent(UIButton, "GuiMask/Panel/ButtonClose")
    self.editBtn = self:AddComponent(UIButton, "GuiMask/Panel/ButtonEdit")
    self.saveBtn = self:AddComponent(UIButton, "GuiMask/Panel/ButtonSave")
    self.closeBtn:SetOnClick(BindCallback(self, self.OnCloseClick))
    self.editBtn:SetOnClick(BindCallback(self, self.OnEditClick))
    self.saveBtn:SetOnClick(BindCallback(self, self.OnSaveClick))
end

function MahjongProfileView:DataDefine()
end

function MahjongProfileView:DataDestroy()
end

function MahjongProfileView:OnEnable()
    base.OnEnable(self)
    self:RefreshWindow()
    SoundUtil.PlayEffect(SoundAssets.Mahjong_PopUpClick)
end

--- 刷新窗口数据（桥接 C# 核心层）
function MahjongProfileView:RefreshWindow()
    if self.captionText then
        self.captionText:SetText("PROFILE")
    end
    local name = self.ctrl:GetPlayerName()
    if self.nameText then
        self.nameText:SetText(name or "")
    end
end

function MahjongProfileView:OnCloseClick()
    self.ctrl:CloseSelf()
end

function MahjongProfileView:OnEditClick()
    -- 编辑名字：原 C# InputField 交互，Lua 侧广播事件交由输入层扩展
    EventManager:GetInstance():Broadcast(EventId.MahjongEditName)
end

function MahjongProfileView:OnSaveClick()
    self.ctrl:Save()
end
function MahjongProfileView:OnAddListener()
    base.OnAddListener(self)
end

function MahjongProfileView:OnRemoveListener()
    base.OnRemoveListener(self)
    self:RemoveAllUIListeners()
end

function MahjongProfileView:OnDisable()
    base.OnDisable(self)
end

function MahjongProfileView:OnDestroy()
    self:DataDestroy()
    base.OnDestroy(self)
end

return MahjongProfileView
