--[[
-- 麻将 主题弹窗 - 视图
-- 在 ThemesButtons 容器中动态生成主题按钮（Classic / Simple），
-- 选中时显示 Theme Plate Check.png 并实时预览棋盘牌面。
--]]
local MahjongThemeView = BaseClass("MahjongThemeView", UIBaseView)
local base = UIBaseView

local GameObject = CS.UnityEngine.GameObject
local Object = CS.UnityEngine.Object
local Vector2 = CS.UnityEngine.Vector2
local RectTransform = typeof(CS.UnityEngine.RectTransform)
local UnityImage = typeof(CS.UnityEngine.UI.Image)
local UnityButton = typeof(CS.UnityEngine.UI.Button)
local NewTMPText = typeof(CS.NewTMPText)
local TMPAlign = CS.TMPro.TextAlignmentOptions

local SPRITE_PLATE  = "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Theme Plate.png"
local SPRITE_CHECK  = "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Theme Plate Check.png"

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

local function NewImage(self, name, parent, x, y, w, h, sprite, raycast)
    local go = NewRect(name, parent, x, y, w, h)
    -- 动态创建的节点默认只有 RectTransform，必须先挂 Unity 侧 Image，UIImage 才能取到组件
    local unityImage = go:AddComponent(UnityImage)
    local img = self:AddComponent(UIImage, go)
    if sprite then img:LoadSprite(sprite) end
    img:SetRaycastTarget(raycast == true)
    return go, img, unityImage
end

function MahjongThemeView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function MahjongThemeView:ComponentDefine()
    self.captionText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/Panel/TextCaption")
    self.themesContainer = self:AddComponent(UIBaseContainer, "GuiMask/Panel/ThemesButtons")
    self.closeBtn = self:AddComponent(UIButton, "GuiMask/Panel/ButtonClose")
    self.confirmBtn = self:AddComponent(UIButton, "GuiMask/Panel/ButtonConfirm")
    self.closeBtn:SetOnClick(BindCallback(self, self.OnCloseClick))
    self.confirmBtn:SetOnClick(BindCallback(self, self.OnConfirmClick))

    local captionGo = self.transform:Find("GuiMask/Panel/TextCaption")
    if captionGo then
        local tmp = captionGo:GetComponent(NewTMPText)
        if tmp then self.font = tmp.font end
    end
end

function MahjongThemeView:DataDefine()
    self.themeButtons = {}
end

function MahjongThemeView:DataDestroy()
    self.themeButtons = {}
    self.font = nil
end

function MahjongThemeView:OnEnable()
    base.OnEnable(self)
    self:RefreshWindow()
    SoundUtil.PlayEffect(SoundAssets.Mahjong_PopUpClick)
end

function MahjongThemeView:ClearButtons()
    if not self.themeButtons then return end
    for _, item in ipairs(self.themeButtons) do
        if item.root then Object.Destroy(item.root) end
    end
    self.themeButtons = {}
end

function MahjongThemeView:BuildThemeButton(data, index, count, selected)
    -- 原 ThemeButton.prefab 尺寸 493x148；ThemesButtons 为纵向 VerticalLayoutGroup，自动排列
    local parent = self.themesContainer.gameObject.transform
    local root = NewRect("ThemeButton_" .. tostring(data.index), parent, 0, 0, 493, 148)

    local plateGo, _, plateUnityImage = NewImage(self, "Plate", root.transform, 0, 0, 493, 148, SPRITE_PLATE, true)
    local unityBtn = plateGo:AddComponent(UnityButton)
    unityBtn.targetGraphic = plateUnityImage
    local btn = self:AddComponent(UIButton, plateGo)
    btn:SetOnClick(BindCallback(self, self.OnThemeClick, data.index))

    local checkGo, _ = NewImage(self, "Check", root.transform, 0, 0, 493, 148, SPRITE_CHECK)
    checkGo:SetActive(selected)

    local tileGo, tileImg = NewImage(self, "SampleTile", root.transform, -140, 0, 64, 80, nil)
    if data.sprite then tileImg:LoadSprite(data.sprite) end

    local labelGo = NewRect("TextName", root.transform, 90, 0, 220, 50)
    local tmp = labelGo:AddComponent(NewTMPText)
    tmp.font = self.font
    tmp.fontSize = 40
    tmp.alignment = TMPAlign.Left
    tmp.raycastTarget = false
    tmp.text = data.name

    return { root = root, checkGo = checkGo }
end

function MahjongThemeView:RefreshWindow()
    if self.captionText then
        self.captionText:SetText("THEMES")
    end
    self:ClearButtons()
    local list = self.ctrl and self.ctrl:GetThemeList() or {}
    local selected = self.ctrl and self.ctrl:GetThemeIndex() or 0
    for i, data in ipairs(list) do
        self.themeButtons[#self.themeButtons + 1] =
            self:BuildThemeButton(data, i, #list, data.index == selected)
    end
end

function MahjongThemeView:OnThemeClick(idx)
    if not self.ctrl then return end
    self.ctrl:SelectTheme(idx)
    SoundUtil.PlayEffect(SoundAssets.Mahjong_PopUpClick)
    self:RefreshWindow()
end

function MahjongThemeView:OnCloseClick()
    self.ctrl:CloseSelf()
end

function MahjongThemeView:OnConfirmClick()
    self.ctrl:Confirm()
end
function MahjongThemeView:OnAddListener()
    base.OnAddListener(self)
end

function MahjongThemeView:OnRemoveListener()
    base.OnRemoveListener(self)
    self:RemoveAllUIListeners()
end

function MahjongThemeView:OnDisable()
    base.OnDisable(self)
end

function MahjongThemeView:OnDestroy()
    self:ClearButtons()
    self:DataDestroy()
    base.OnDestroy(self)
end

return MahjongThemeView
