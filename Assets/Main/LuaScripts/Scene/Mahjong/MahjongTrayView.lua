--[[
-- 麻将顶部 4 格牌槽视图（Vita Mahjong 类玩法：点牌飞入槽，同图案成对消除，槽满失败）
-- 职责：在游戏页根节点下创建一个顶部居中的 4 格槽面板，按 MahjongGame.tray 刷新每格牌面
-- 节点：TrayGui（面板，锚点顶部居中）→ Slot_1..Slot_4 → Tile（牌面 Image）
-- 说明：纯视图，不含规则；资源走 MahjongAssets，加载走框架 UIImage:LoadSprite
--       额外负责「点牌入槽」的飞行动画（FlyFrom）与「提示」时的槽位高亮（ShowHint）
--]]
local MahjongTrayView = {}
MahjongTrayView.__index = MahjongTrayView

local Assets = require "DataCenter.Mahjong.MahjongAssets"
local Tween = require "Scene.Mahjong.MahjongTween"

local Config = require "DataCenter.Mahjong.MahjongConfig"

local GameObject = CS.UnityEngine.GameObject
local Object = CS.UnityEngine.Object
local Vector2 = CS.UnityEngine.Vector2
local Vector3 = CS.UnityEngine.Vector3
local RectTransform = typeof(CS.UnityEngine.RectTransform)
local UnityImage = typeof(CS.UnityEngine.UI.Image)

local SLOT_W, SLOT_H = 140, 174
local SLOT_GAP = 14
local PAD = 18
local PANEL_H = SLOT_H + PAD * 2
-- 槽位数来自配表 mahjong_config.tray_capacity（缺表 / 缺键回退 4），
-- 面板宽度按槽位数运行时计算，保证逻辑容量与视觉槽位始终一致
local function PanelWidth(n) return n * SLOT_W + (n - 1) * SLOT_GAP + PAD * 2 end
-- 顶部 HeaderGui 下方间距由 MahjongPlayView 按实际 Header 高度动态设置（SetTopOffset）
local PANEL_Y = -330

-- 飞行动画时长（秒）
local FLY_TIME = 0.24
-- 棋盘牌在 Board 本地单位下的尺寸（与 MahjongView 的 TILE_W / TILE_H 保持一致），
-- 用来让飞行牌起飞瞬间的视觉大小与棋盘牌完全相同，避免起飞时尺寸跳变
local SRC_TILE_W = 179 / 100 * 70
local SRC_TILE_H = 222 / 100 * 70
-- 槽位底纹默认 / 高亮颜色
local BG_COLOR = {1, 1, 1, 0.35}
local BG_HINT_COLOR = {1, 0.92, 0.6, 0.85}
local TILE_COLOR = {1, 1, 1, 1}
local TILE_HINT_COLOR = {1, 0.856, 0.504, 1}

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

local function SetColor(img, c)
    if img and c then img:SetColorRGBA(c[1], c[2], c[3], c[4]) end
end

--- 创建牌槽面板（root 为游戏页窗口根节点，uiContainer 负责托管 UIImage 组件）
function MahjongTrayView.New(root, uiContainer)
    local self = setmetatable({}, MahjongTrayView)
    self.root = root
    self.uiContainer = uiContainer
    self.slots = {}
    self.scale = 1
    self.slotCount = Config.GetNumber("tray_capacity", 4)
    self.panelW = PanelWidth(self.slotCount)
    self.flying = {}       -- [tileId] = 飞行句柄：正在飞入槽的牌，槽内正式牌面先不显示
    self.flyers = {}       -- 飞行中的临时节点，销毁时统一清理
    self.flyCount = 0      -- 正在飞行的牌数：>0 时冻结牌槽显示
    self.pendingTray = nil -- 冻结期间收到的最新牌槽数据
    self.hintIndex = nil   -- 当前高亮的槽位

    local go = NewRect("TrayGui", root, 0.5, 1, 0, PANEL_Y, self.panelW, PANEL_H)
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

    for i = 1, self.slotCount do
        local x = -self.panelW / 2 + PAD + SLOT_W / 2 + (i - 1) * (SLOT_W + SLOT_GAP)
        local slotGo = NewRect("Slot_" .. i, rt, 0.5, 0.5, x, 0, SLOT_W, SLOT_H)
        local sRaw = slotGo:AddComponent(UnityImage)
        sRaw.raycastTarget = false
        local sbg = uiContainer:AddComponent(UIImage, slotGo)
        sbg:LoadSprite(Assets.GetCellSpritePath())
        sbg:SetColorRGBA(BG_COLOR[1], BG_COLOR[2], BG_COLOR[3], BG_COLOR[4])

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
--- 有牌正在飞入时**不立刻应用**，只记录 pending，等最后一张落位后统一刷新，
--- 避免「逻辑先变、动画后到」造成的错位（牌已经在槽里 / 已被消除，飞行牌才到）
function MahjongTrayView:SetTray(tray)
    if self.flyCount > 0 then
        self.pendingTray = tray or {}
        return
    end
    self:ApplyTray(tray)
end

--- 真正把牌槽数据应用到 4 个槽位
function MahjongTrayView:ApplyTray(tray)
    tray = tray or {}
    for i = 1, self.slotCount do
        local s = self.slots[i]
        local rec = tray[i]
        local hidden = rec ~= nil and self.flying[rec.id] ~= nil
        if rec and not hidden then
            -- key 含主题索引与特殊牌标记：切主题 / 撤销恢复后同一张牌也要重新加载牌面
            local key = tostring(rec.id) .. ":" .. tostring(rec.spriteId) .. ":" ..
                        tostring(Assets.GetThemeIndex()) .. ":" .. tostring(rec.star == true) ..
                        ":" .. tostring(rec.wild == true) .. ":" ..
                        tostring(rec.categoryWild == true) .. ":" .. tostring(rec.category)
            if s.key ~= key then
                s.key = key
                -- 特殊牌在牌槽里同样整张显示对应牌面；星牌缺图回退普通图案
                if rec.wild then
                    Assets.LoadWildSprite(s.tile)
                elseif rec.categoryWild then
                    Assets.LoadCategoryWildSprite(s.tile, rec.category)
                elseif not (rec.star and Assets.LoadStarSprite(s.tile)) then
                    Assets.LoadTileSprite(s.tile, rec.spriteId)
                end
                s.tileGo:SetActive(true)
                -- 牌面换了就复位颜色（提示高亮不应残留到别的牌上）
                if self.hintIndex ~= i then
                    SetColor(s.tile, TILE_COLOR)
                end
            end
        elseif s.key ~= nil then
            s.key = nil
            s.tileGo:SetActive(false)
        end
    end
end

--- 点牌入槽飞行动画：从棋盘牌的世界坐标飞到目标槽位
---@param worldPos Vector3 起点（棋盘牌的世界坐标）
---@param lossyScale Vector3|nil 起点的世界缩放（用于保持起飞时的视觉大小）
---@param spriteId number 牌面
---@param tileId number 牌 id（飞行期间隐藏槽内正式牌面）
---@param slotIndex number 目标槽位（1..4）
---@param onDone fun()|nil 落位回调
---@param faceDown boolean|nil 暗牌：飞行途中显示牌背，落位后由 ApplyTray 换成正面（翻开）
---@param star boolean|nil 星牌：飞行途中即整张显示星牌图，与棋盘观感一致
---@param wild boolean|nil 任意牌：飞行途中即整张显示任意牌图，与棋盘观感一致
---@param categoryWild boolean|nil 分类万能牌：飞行途中即整张显示该分类专属牌面
---@param category string|nil 分类万能牌所属分类
function MahjongTrayView:FlyFrom(worldPos, lossyScale, spriteId, tileId, slotIndex, onDone, faceDown, star, wild, categoryWild, category)
    if not self.panel or not self.panelRT or worldPos == nil then
        if onDone then onDone() end
        return
    end
    local idx = slotIndex or 1
    if idx < 1 then idx = 1 end
    if idx > self.slotCount then idx = self.slotCount end
    local slot = self.slots[idx]

    -- 起点：棋盘牌世界坐标 → 面板本地坐标（面板本地原点 = 面板 pivot）
    local startPos = self.panelRT:InverseTransformPoint(worldPos)
    local panelLossy = self.panelRT.lossyScale
    local px = (panelLossy and panelLossy.x ~= 0) and panelLossy.x or 1
    local py = (panelLossy and panelLossy.y ~= 0) and panelLossy.y or 1
    local sx = (lossyScale and lossyScale.x or px) / px * (SRC_TILE_W / (SLOT_W - 8))
    local sy = (lossyScale and lossyScale.y or py) / py * (SRC_TILE_H / (SLOT_H - 8))

    local go = NewRect("FlyTile", self.panelRT, 0.5, 0.5, 0, 0, SLOT_W - 8, SLOT_H - 8)
    local raw = go:AddComponent(UnityImage)
    raw.raycastTarget = false
    local img = self.uiContainer:AddComponent(UIImage, go)
    -- 暗牌飞行途中保持牌背，落位后槽内才换成正面，形成「翻开」的观感；
    -- 特殊牌飞行途中整张显示对应牌面，避免「起飞是图案、落槽才变特殊牌」的跳变
    if faceDown then
        Assets.LoadBackSprite(img)
    elseif wild then
        Assets.LoadWildSprite(img)
    elseif categoryWild then
        Assets.LoadCategoryWildSprite(img, category)
    elseif not (star and Assets.LoadStarSprite(img)) then
        Assets.LoadTileSprite(img, spriteId)
    end
    go.transform:SetAsLastSibling()
    -- 关键：创建当帧就摆到起点。NewRect 默认放在面板中心（也就是牌槽位置），
    -- 若等下一帧补间回调再挪回去，就会出现「牌先出现在格子里，然后又飞一遍」。
    go.transform.localPosition = Vector3(startPos.x, startPos.y, 0)
    go.transform.localScale = Vector3(sx, sy, 1)

    local flyer = { go = go, id = tileId }
    self.flyers[#self.flyers + 1] = flyer
    self.flying[tileId] = flyer   -- 记录句柄：同一张牌重复起飞时只由最后一次负责解锁
    self.flyCount = self.flyCount + 1

    Tween.Run(FLY_TIME, function(k)
        if IsNull(go) then return end
        -- 终点每帧读取，避免飞行途中布局变化（换关 / 适配）导致落点偏移
        local endPos = slot.root.transform.localPosition
        local tr = go.transform
        tr.localPosition = Vector3(
            startPos.x + (endPos.x - startPos.x) * k,
            startPos.y + (endPos.y - startPos.y) * k,
            0)
        tr.localScale = Vector3(sx + (1 - sx) * k, sy + (1 - sy) * k, 1)
    end, function()
        if self.flying[tileId] == flyer then self.flying[tileId] = nil end
        for i = #self.flyers, 1, -1 do
            if self.flyers[i] == flyer then table.remove(self.flyers, i) break end
        end
        if not IsNull(go) then Object.Destroy(go) end
        self.flyCount = self.flyCount - 1
        if self.flyCount < 0 then self.flyCount = 0 end
        -- 最后一张落位：一次性应用冻结期间攒下的牌槽状态
        if self.flyCount == 0 and self.pendingTray ~= nil then
            local pending = self.pendingTray
            self.pendingTray = nil
            self:ApplyTray(pending)
        end
        if onDone then onDone() end
    end, Tween.EaseOutCubic)
end

--- 提示高亮：点亮指定槽位（与棋盘上被提示的牌呼应）
function MahjongTrayView:ShowHint(index)
    self:ClearHint()
    if not index then return end
    local s = self.slots[index]
    if not s then return end
    self.hintIndex = index
    SetColor(s.tile, TILE_HINT_COLOR)
    SetColor(s.bg, BG_HINT_COLOR)
    -- 轻微脉冲一次
    local rt = s.root.transform
    Tween.Run(0.5, function(k)
        if IsNull(rt) then return end
        local p = 1 + 0.08 * math.sin(k * math.pi)
        rt.localScale = Vector3(p, p, 1)
    end, function()
        if not IsNull(rt) then rt.localScale = Vector3(1, 1, 1) end
    end, Tween.Linear)
end

--- 清除槽位高亮
function MahjongTrayView:ClearHint()
    local idx = self.hintIndex
    if not idx then return end
    self.hintIndex = nil
    local s = self.slots[idx]
    if not s then return end
    SetColor(s.tile, TILE_COLOR)
    SetColor(s.bg, BG_COLOR)
    if not IsNull(s.root) then s.root.transform.localScale = Vector3(1, 1, 1) end
end

--- 随屏幕适配缩放（与 HeaderGui / FooterGui 同一比例）
function MahjongTrayView:SetScale(scale)
    if not self.panel then return end
    if not scale or scale <= 0 then scale = 1 end
    self.scale = scale
    self.panel.transform:Set_localScale(scale, scale, 1)
end

function MahjongTrayView:Destroy()
    for _, f in ipairs(self.flyers or {}) do
        if f.go and not IsNull(f.go) then Object.Destroy(f.go) end
    end
    self.flyers = {}
    self.flying = {}
    self.flyCount = 0
    self.pendingTray = nil
    self.hintIndex = nil
    if self.panel then
        Object.Destroy(self.panel)
        self.panel = nil
    end
    self.slots = {}
end

return MahjongTrayView
