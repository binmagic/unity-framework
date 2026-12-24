--[[
-- 麻将顶部 4 格牌槽视图（Vita Mahjong 类玩法：点牌飞入槽，同图案成对消除，槽满失败）
-- 职责：在游戏页根节点下创建一个顶部居中的 4 格槽面板，按 MahjongGame.tray 刷新每格牌面
-- 节点：TrayGui（面板，锚点顶部居中）→ Slot_1..Slot_4 → Tile（牌面 Image）
-- 说明：纯视图，不含规则；资源走 MahjongAssets，加载走框架 UIImage:LoadSprite
--]]
local MahjongTrayView = {}
MahjongTrayView.__index = MahjongTrayView

local Assets = require "DataCenter.Mahjong.MahjongAssets"

local GameObject = CS.UnityEngine.GameObject
local Object = CS.UnityEngine.Object
local Vector2 = CS.UnityEngine.Vector2
local RectTransform = typeof(CS.UnityEngine.RectTransform)
local UnityImage = typeof(CS.UnityEngine.UI.Image)

local SLOT_COUNT = 4
local SLOT_W, SLOT_H = 140, 174
local SLOT_GAP = 14
local PAD = 18
local PANEL_W = SLOT_COUNT * SLOT_W + (SLOT_COUNT - 1) * SLOT_GAP + PAD * 2
local PANEL_H = SLOT_H + PAD * 2
-- 顶部 HeaderGui 下方间距由 MahjongPlayView 按实际 Header 高度动态设置（SetTopOffset）
local PANEL_Y = -330

local function NewRect(name, parent, anchorX, anchorY, x, y, w, h)
    local go = GameObject(name, RectTransform)
    local rt = go.transform
    rt:SetParent(parent, false)
    rt.anchorMin = Vector2(anchorX, anchorY)
    rt.anchorMax = Vector2(anchorX, anchorY)
    rt.pivot = Vector2(0.5, 0.5)
    rt.anchoredPosition = Vector2(x, y)
    rt.sizeDelta = Vector2(w, h)
    return go
end

--- 创建牌槽面板（root 为游戏页窗口根节点，uiContainer 负责托管 UIImage 组件）
function MahjongTrayView.New(root, uiContainer)
    local self = setmetatable({}, MahjongTrayView)
    self.root = root
    self.uiContainer = uiContainer
    self.slots = {}
    self.scale = 1

    local go = NewRect("TrayGui", root, 0.5, 1, 0, PANEL_Y, PANEL_W, PANEL_H)
    local rt = go.transform
    rt.anchorMin = Vector2(0.5, 1)
    rt.anchorMax = Vector2(0.5, 1)
    rt.pivot = Vector2(0.5, 1)
    rt.anchoredPosition = Vector2(0, PANEL_Y)
    -- 面板底色（深色半透明底，突出牌槽）
    local bgRaw = go:AddComponent(UnityImage)
    bgRaw.raycastTarget = false
    local bgWrap = uiContainer:AddComponent(UIImage, go)
    bgWrap:SetColorRGBA(0, 0, 0, 0.28)
    self.panel = go
    self.panelRT = rt

    for i = 1, SLOT_COUNT do
        local x = -PANEL_W / 2 + PAD + SLOT_W / 2 + (i - 1) * (SLOT_W + SLOT_GAP)
        local slotGo = NewRect("Slot_" .. i, rt, 0.5, 0.5, x, 0, SLOT_W, SLOT_H)
        local sRaw = slotGo:AddComponent(UnityImage)
        sRaw.raycastTarget = false
        local sbg = uiContainer:AddComponent(UIImage, slotGo)
        sbg:LoadSprite(Assets.GetCellSpritePath())
        sbg:SetColorRGBA(1, 1, 1, 0.35)

        local tileGo = NewRect("Tile", slotGo.transform, 0.5, 0.5, 0, 0, SLOT_W - 8, SLOT_H - 8)
        local tRaw = tileGo:AddComponent(UnityImage)
        tRaw.raycastTarget = false
        local tileImg = uiContainer:AddComponent(UIImage, tileGo)
        tileGo:SetActive(false)
        self.slots[i] = { root = slotGo, bg = sbg, tileGo = tileGo, tile = tileImg, key = nil }
    end

    go.transform:SetAsLastSibling()
    self.topOffset = -PANEL_Y
    return self
end

--- 牌槽顶边距窗口顶部的距离（根节点坐标，y 向下为正）；由 MahjongPlayView 按 Header 实际高度设置
function MahjongTrayView:SetTopOffset(y)
    if not self.panelRT then return end
    self.topOffset = y
    self.panelRT.anchoredPosition = Vector2(0, -y)
end

function MahjongTrayView:GetTopOffset() return self.topOffset or -PANEL_Y end

--- 牌槽面板在根节点坐标系下的实际高度（已含自身缩放）
function MahjongTrayView:GetPanelHeight() return PANEL_H * (self.scale or 1) end

--- 按 tray 数组刷新 4 个槽位（tray[i] = {id, spriteId}，可能不足 4 个）
function MahjongTrayView:SetTray(tray)
    tray = tray or {}
    for i = 1, SLOT_COUNT do
        local s = self.slots[i]
        local rec = tray[i]
        if rec then
            -- key 含主题索引：切换主题后同一张牌也要重新加载牌面
            local key = tostring(rec.id) .. ":" .. tostring(rec.spriteId) .. ":" .. tostring(Assets.GetThemeIndex())
            if s.key ~= key then
                s.key = key
                Assets.LoadTileSprite(s.tile, rec.spriteId)
                s.tileGo:SetActive(true)
            end
        elseif s.key ~= nil then
            s.key = nil
            s.tileGo:SetActive(false)
        end
    end
end

--- 随屏幕适配缩放（与 HeaderGui / FooterGui 同一比例）
function MahjongTrayView:SetScale(scale)
    if not self.panel then return end
    if not scale or scale <= 0 then scale = 1 end
    self.scale = scale
    self.panel.transform:Set_localScale(scale, scale, 1)
end

function MahjongTrayView:Destroy()
    if self.panel then
        Object.Destroy(self.panel)
        self.panel = nil
    end
    self.slots = {}
end

return MahjongTrayView
