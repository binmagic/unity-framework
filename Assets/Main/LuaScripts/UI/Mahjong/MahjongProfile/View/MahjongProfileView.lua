--[[
-- 麻将 玩家资料弹窗 - 视图
-- 玩家名走 prefab 内的 TMP_InputField，头像在 AvatarsPanel（GridLayoutGroup）中动态生成。
--]]
local Assets = require "DataCenter.Mahjong.MahjongAssets"
local MahjongProfileView = BaseClass("MahjongProfileView", UIBaseView)
local base = UIBaseView

local GameObject = CS.UnityEngine.GameObject
local Object = CS.UnityEngine.Object
local Vector2 = CS.UnityEngine.Vector2
local RectTransform = typeof(CS.UnityEngine.RectTransform)
local UnityImage = typeof(CS.UnityEngine.UI.Image)
local UnityButton = typeof(CS.UnityEngine.UI.Button)
local TMPInputField = typeof(CS.TMPro.TMP_InputField)

local SPRITE_BTN      = "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Avatar Button.png"
local SPRITE_CHECK    = "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Avatar Button Check.png"

local function NewRect(name, parent, w, h)
    local go = GameObject(name, RectTransform)
    local rt = go.transform
    rt:SetParent(parent, false)
    rt.anchorMin = Vector2(0.5, 0.5)
    rt.anchorMax = Vector2(0.5, 0.5)
    rt.pivot = Vector2(0.5, 0.5)
    rt.anchoredPosition = Vector2(0, 0)
    rt.sizeDelta = Vector2(w, h)
    return go
end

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

    local inputGo = self.transform:Find("GuiMask/Panel/InputPanel/InputField")
    if inputGo then self.inputField = inputGo:GetComponent(TMPInputField) end
    local avatarGo = self.transform:Find("GuiMask/Panel/AvatarGroup/AvatarMask/Avatar")
    if avatarGo then self.avatarImg = self:AddComponent(UIImage, avatarGo.gameObject) end
end

function MahjongProfileView:DataDefine()
    self.avatarButtons = {}
end

function MahjongProfileView:DataDestroy()
    self.avatarButtons = {}
    self.inputField = nil
    self.avatarImg = nil
end

function MahjongProfileView:OnEnable()
    base.OnEnable(self)
    self:RefreshWindow()
    SoundUtil.PlayEffect(SoundAssets.Mahjong_PopUpClick)
end

function MahjongProfileView:ClearAvatars()
    if not self.avatarButtons then return end
    for _, item in ipairs(self.avatarButtons) do
        if item.root then Object.Destroy(item.root) end
    end
    self.avatarButtons = {}
end

function MahjongProfileView:BuildAvatarButton(idx, selected)
    local parent = self.avatarsContainer.gameObject.transform
    local root = NewRect("AvatarButton_" .. tostring(idx), parent, 150, 150)
    -- 动态创建的节点默认只有 RectTransform，必须先挂 Unity 侧 Image，UIImage/Button 才能取到组件
    local rootUnityImage = root:AddComponent(UnityImage)
    local btnImg = self:AddComponent(UIImage, root)
    btnImg:LoadSprite(selected and SPRITE_CHECK or SPRITE_BTN)
    btnImg:SetRaycastTarget(true)
    local unityBtn = root:AddComponent(UnityButton)
    unityBtn.targetGraphic = rootUnityImage
    local btn = self:AddComponent(UIButton, root)
    btn:SetOnClick(BindCallback(self, self.OnAvatarClick, idx))

    local faceGo = NewRect("AvatarFace", root.transform, 120, 120)
    faceGo:AddComponent(UnityImage)
    local faceImg = self:AddComponent(UIImage, faceGo)
    faceImg:LoadSprite(Assets.GetAvatarPath(idx))
    faceImg:SetRaycastTarget(false)

    return { root = root, btnImg = btnImg }
end

function MahjongProfileView:RefreshWindow()
    if self.captionText then
        self.captionText:SetText("PROFILE")
    end
    local name = self.ctrl and self.ctrl:GetPlayerName() or ""
    if self.inputField then
        self.inputField.text = name
        if self.nameText then self.nameText.gameObject:SetActive(false) end
    elseif self.nameText then
        self.nameText:SetText(name)
    end

    local selected = self.ctrl and self.ctrl:GetAvatarIndex() or 0
    if self.avatarImg then self.avatarImg:LoadSprite(Assets.GetAvatarPath(selected)) end

    self:ClearAvatars()
    for i = 0, Assets.GetAvatarCount() - 1 do
        self.avatarButtons[#self.avatarButtons + 1] = self:BuildAvatarButton(i, i == selected)
    end
end

function MahjongProfileView:OnAvatarClick(idx)
    if not self.ctrl then return end
    self.ctrl:SelectAvatar(idx)
    SoundUtil.PlayEffect(SoundAssets.Mahjong_PopUpClick)
    self:RefreshWindow()
end

function MahjongProfileView:OnCloseClick()
    self.ctrl:CloseSelf()
end

function MahjongProfileView:OnEditClick()
    if self.inputField then
        self.inputField.interactable = true
        self.inputField:ActivateInputField()
    end
    EventManager:GetInstance():Broadcast(EventId.MahjongEditName)
end

function MahjongProfileView:OnSaveClick()
    local name = self.inputField and self.inputField.text or nil
    if self.ctrl then self.ctrl:Save(name) end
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
    self:ClearAvatars()
    self:DataDestroy()
    base.OnDestroy(self)
end

return MahjongProfileView
