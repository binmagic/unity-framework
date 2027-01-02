--[[
-- 麻将 成就弹窗 - 视图
-- 按原项目 AchievementsLine.prefab 的结构在 LinesParent 下动态生成成就行：
--   进度条（Load Bar Empty/Full）+ 标题 + 计数 + 领取按钮 + 完成图标 + 可选牌面图标
-- 节点路径对应 MahjongAchievements.prefab。
--]]
local MahjongAssets = require "DataCenter.Mahjong.MahjongAssets"
local MahjongAchievementsView = BaseClass("MahjongAchievementsView", UIBaseView)
local base = UIBaseView

local GameObject = CS.UnityEngine.GameObject
local Object = CS.UnityEngine.Object
local Vector2 = CS.UnityEngine.Vector2
local RectTransform = typeof(CS.UnityEngine.RectTransform)
local UnityImage = typeof(CS.UnityEngine.UI.Image)
local UnityButton = typeof(CS.UnityEngine.UI.Button)
local NewTMPText = typeof(CS.NewTMPText)
local TMPAlign = CS.TMPro.TextAlignmentOptions

local SPRITE_BAR_EMPTY = "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Load Bar Empty.png"
local SPRITE_BAR_FULL  = "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Load Bar Full.png"
local SPRITE_BTN       = "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Small Button Normal.png"
local SPRITE_DONE      = "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Done Icon.png"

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

local function NewText(self, name, parent, font, x, y, w, h, size, align)
    local go = NewRect(name, parent, x, y, w, h)
    local tmp = go:AddComponent(NewTMPText)
    tmp.font = font
    tmp.fontSize = size
    tmp.alignment = align or TMPAlign.Center
    tmp.raycastTarget = false
    tmp.text = ""
    return go, tmp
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

function MahjongAchievementsView:OnCreate()
    base.OnCreate(self)
    self:ComponentDefine()
    self:DataDefine()
end

function MahjongAchievementsView:ComponentDefine()
    self.titleText = self:AddComponent(UITextMeshProUGUIEx, "GuiMask/Panel/TextTitle")
    self.linesContainer = self:AddComponent(UIBaseContainer, "GuiMask/Panel/TasksScroll/ViewPort/LinesParent")
    self.closeBtn = self:AddComponent(UIButton, "GuiMask/Panel/ButtonClose")
    self.closeBtn:SetOnClick(BindCallback(self, self.OnCloseClick))

    local titleGo = self.transform:Find("GuiMask/Panel/TextTitle")
    if titleGo then
        local tmp = titleGo:GetComponent(NewTMPText)
        if tmp then self.font = tmp.font end
    end
end

function MahjongAchievementsView:DataDefine()
    self.lineItems = {}
end

function MahjongAchievementsView:DataDestroy()
    self.lineItems = {}
    self.font = nil
end

function MahjongAchievementsView:OnEnable()
    base.OnEnable(self)
    self:RefreshWindow()
    SoundUtil.PlayEffect(SoundAssets.Mahjong_GetStar)
end

--- 清空已生成成就行
function MahjongAchievementsView:ClearLines()
    if not self.lineItems then return end
    for _, item in ipairs(self.lineItems) do
        if item.root then Object.Destroy(item.root) end
    end
    self.lineItems = {}
end

--- 构建单条成就行
function MahjongAchievementsView:BuildLine(data, index)
    local parent = self.linesContainer.gameObject.transform
    local root = NewRect("AchievementLine_" .. tostring(index), parent, 0, 0, 682.4, 133.3)
    local item = { root = root, key = data.key }

    NewImage(self, "Slider/Background", root.transform, -25.3, -36.2, 305, 60, SPRITE_BAR_EMPTY)
    local ratio = data.target > 0 and math.min(data.current / data.target, 1) or 0
    local fillW = math.max(1, 305 * ratio)
    local fillX = -25.3 - (305 - fillW) / 2
    NewImage(self, "Slider/Fill", root.transform, fillX, -36.2, fillW, 60, SPRITE_BAR_FULL)

    local _, titleTmp = NewText(self, "TextAchievements", root.transform, self.font,
        -110, 34, 380, 40, 30, TMPAlign.Left)
    titleTmp.text = data.title .. (data.stage and data.stage > 0 and (" (" .. tostring(data.stage) .. ")") or "")

    local _, countTmp = NewText(self, "TextAchievementCount", root.transform, self.font,
        -185.6, 1.2, 230, 40, 30, TMPAlign.Left)
    countTmp.text = tostring(data.current) .. " / " .. tostring(data.target)

    if data.iconPath then
        local _, tileImg = NewImage(self, "ImageTile", root.transform, 117, 0, 45, 55, nil)
        MahjongAssets.LoadTileSprite(tileImg, data.spriteId)
    end

    local btnGo, _, btnUnityImage = NewImage(self, "ButtonGet", root.transform, 156, -10.4, 184, 128, SPRITE_BTN, true)
    local unityBtn = btnGo:AddComponent(UnityButton)
    unityBtn.targetGraphic = btnUnityImage
    local btn = self:AddComponent(UIButton, btnGo)
    local _, btnTmp = NewText(self, "TextGet", btnGo.transform, self.font, 0, 10, 170, 60, 48, TMPAlign.Center)
    btnTmp.text = data.achieved and "Get" or "Locked"
    btn:SetInteractable(data.achieved)
    btn:SetOnClick(BindCallback(self, self.OnClaimClick, data.key))

    local doneGo, doneImg = NewImage(self, "ImageComplete", root.transform, 97, -10.7, 104, 103, SPRITE_DONE)
    doneGo:SetActive((data.stage or 0) > 0)

    item.fillGo = nil
    item.countTmp = countTmp
    item.btn = btn
    item.btnTmp = btnTmp
    item.doneGo = doneGo
    return item
end

--- 刷新窗口数据
function MahjongAchievementsView:RefreshWindow()
    if self.titleText then
        self.titleText:SetText("ACHIEVEMENTS")
    end
    self:ClearLines()
    local list = self.ctrl and self.ctrl:GetAchievementList() or {}
    for i, data in ipairs(list) do
        self.lineItems[#self.lineItems + 1] = self:BuildLine(data, i)
    end
end

function MahjongAchievementsView:OnClaimClick(key)
    if not self.ctrl then return end
    if self.ctrl:ClaimReward(key) then
        SoundUtil.PlayEffect(SoundAssets.Mahjong_GetStar)
        self:RefreshWindow()
    end
end

function MahjongAchievementsView:OnCloseClick()
    self.ctrl:CloseSelf()
end
function MahjongAchievementsView:OnAddListener()
    base.OnAddListener(self)
end

function MahjongAchievementsView:OnRemoveListener()
    base.OnRemoveListener(self)
    self:RemoveAllUIListeners()
end

function MahjongAchievementsView:OnDisable()
    base.OnDisable(self)
end

function MahjongAchievementsView:OnDestroy()
    self:ClearLines()
    self:DataDestroy()
    base.OnDestroy(self)
end

return MahjongAchievementsView
