--[[
-- 麻将 UI 渲染交互层（全 Lua 化，对齐 lianlian 的窗口内棋盘范式）
-- 职责：把 MahjongBoard 的纯逻辑 tile 映射为窗口内的 UI 节点（RectTransform + UIImage + UIButton）
-- 依赖：
--   - 容器：Board（UIBaseContainer）由 MahjongPlayView 代码动态创建，挂在本窗口根节点下
--   - 资源：牌面/格子底图走 MahjongAssets 的 Assets 路径表 + 框架 UIImage:LoadSprite 桥接
--   - 点击：牌节点挂 UnityButton + 框架 UIButton:SetOnClick，不再需要相机射线与每帧轮询
-- 说明：算法层 MahjongBoard 保持纯 Lua；本层是唯一需要 CS.UnityEngine 的麻将渲染层。
--       零新增 C# 组件，所有 GameObject 与 UI 组件均由代码动态创建。
--]]
local MahjongView = {}
MahjongView.__index = MahjongView

local Assets = require "DataCenter.Mahjong.MahjongAssets"

local GameObject = CS.UnityEngine.GameObject
local Object = CS.UnityEngine.Object
local Vector2 = CS.UnityEngine.Vector2
local RectTransform = typeof(CS.UnityEngine.RectTransform)
local UnityImage = typeof(CS.UnityEngine.UI.Image)
local UnityButton = typeof(CS.UnityEngine.UI.Button)

-- 1 世界单位 ≈ 屏幕 70 像素（原正交相机 9.6 → 19.2 单位高，750×1334 参考下约 69.5）
local CELL = 70
-- 牌图 179×222 px，spritePixelsToUnits=100 → 世界 1.79×2.22 单位
local TILE_W = 179 / 100 * CELL
local TILE_H = 222 / 100 * CELL

--- 新建一个中心锚点的 RectTransform 子节点（按像素定位）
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

function MahjongView.New(board, container, opts)
    local self = setmetatable({}, MahjongView)
    self.board = board
    self.container = container                 -- Board 容器的 Transform（窗口内）
    self.uiContainer = opts.uiContainer         -- 窗口 View（UIBaseContainer），负责管理 UI 组件
    self.opts = opts or {}
    self.cellSize = self.opts.cellSize or CELL
    self.distX = (board.distX or 0) * CELL
    self.distY = (board.distY or 0) * CELL
    self.cellObjects = {}                       -- [r][c] = UIImage（格子底纹）
    self.tileObjects = {}                       -- [tileId] = GameObject
    self.tileImage = {}                         -- [tileId] = UIImage（牌面，缓存）
    self.selectedId = nil
    return self
end

-- 网格坐标 -> Board 容器内锚点坐标（以 Board 中心为原点，y 向上）
function MahjongView:Anchor(r, c)
    local b = self.board
    local xStep = self.cellSize + self.distX
    local yStep = self.cellSize + self.distY
    local cOffset = (1 - b.horSize) * xStep / 2
    local yStart = (b.vertSize - 1) * yStep / 2
    return c * xStep + cOffset - xStep, yStart - (r - 1) * yStep
end

--- 创建格子底纹（先于牌创建，天然位于牌之下）
function MahjongView:BuildGrid()
    local b = self.board
    local cellSprite = Assets.GetCellSpritePath()
    for r = 1, b.vertSize do
        self.cellObjects[r] = {}
        for c = 1, b.horSize do
            local x, y = self:Anchor(r, c)
            local go = NewRect("GridCell", self.container, x, y, TILE_W, TILE_H)
            local img = go:AddComponent(UnityImage)
            img.raycastTarget = false
            local cell = self.uiContainer:AddComponent(UIImage, go)
            if cellSprite then
                cell:LoadSprite(cellSprite)
                cell:SetColorRGBA(1, 1, 1, 0.45)
            end
            self.cellObjects[r][c] = cell
        end
    end
end

--- 实例化所有牌：底层先画、高层后画（同容器按 sibling 顺序渲染，高层自然盖住底层）
function MahjongView:BuildTiles()
    local b = self.board
    local onTileClick = self.opts.onTileClick

    -- 按 layer 升序，同层按 (row, col) 稳定排序，保证遮挡关系确定
    local order = {}
    for _, id in ipairs(b.tileOrder) do order[#order + 1] = id end
    table.sort(order, function(idA, idB)
        local a, bb = b.tiles[idA], b.tiles[idB]
        if a.layer ~= bb.layer then return a.layer < bb.layer end
        if a.row ~= bb.row then return a.row < bb.row end
        return a.col < bb.col
    end)

    for _, id in ipairs(order) do
        local tile = b.tiles[id]
        local x, y = self:Anchor(tile.row, tile.col)
        local go = NewRect("MahjongTile_" .. tostring(id), self.container, x, y, TILE_W, TILE_H)
        local unityImg = go:AddComponent(UnityImage)
        unityImg.raycastTarget = true
        go:AddComponent(UnityButton)

        local face = self.uiContainer:AddComponent(UIImage, go)
        local btn = self.uiContainer:AddComponent(UIButton, go)
        Assets.LoadTileSprite(face, tile.spriteId)
        if onTileClick then
            local tileId = id                  -- 闭包捕获当前 id
            btn:SetOnClick(function() onTileClick(tileId) end)
        end

        self.tileObjects[id] = go
        self.tileImage[id] = face
        tile.view = go
    end
end

-- 换肤/洗牌/撤销后刷新所有牌面
function MahjongView:RefreshSprites()
    local b = self.board
    for _, id in ipairs(b.tileOrder) do
        local tile = b.tiles[id]
        if self.tileImage[id] and tile then
            Assets.LoadTileSprite(self.tileImage[id], tile.spriteId)
        end
    end
end

-- 消除动画：两张牌销毁（简化版，对标 CollectAnimationC）
function MahjongView:PlayCollect(idA, idB, onDone)
    local goA, goB = self.tileObjects[idA], self.tileObjects[idB]
    if goA then Object.Destroy(goA) end
    if goB then Object.Destroy(goB) end
    self.tileObjects[idA] = nil
    self.tileObjects[idB] = nil
    self.tileImage[idA] = nil
    self.tileImage[idB] = nil
    if onDone then onDone() end
end

-- 提示高亮（对标 HighlightHint）
function MahjongView:ShowHint(pair)
    self:ClearHint()
    if not pair then return end
    for _, tile in ipairs(pair) do
        local img = tile and self.tileImage[tile.id]
        if img then
            img:SetColorRGBA(1, 0.856, 0.504, 1)
            self.selectedId = self.selectedId or {}
            self.selectedId[#self.selectedId + 1] = tile.id
        end
    end
end

function MahjongView:ClearHint()
    if not self.selectedId then return end
    for _, id in ipairs(self.selectedId) do
        local img = self.tileImage[id]
        if img then img:SetColorRGBA(1, 1, 1, 1) end
    end
    self.selectedId = nil
end

function MahjongView:Destroy()
    for _, go in pairs(self.tileObjects) do if go then Object.Destroy(go) end end
    for _, row in pairs(self.cellObjects) do
        for _, cell in pairs(row) do
            if cell and cell.gameObject then Object.Destroy(cell.gameObject) end
        end
    end
    self.tileObjects = {}
    self.tileImage = {}
    self.cellObjects = {}
end

return MahjongView
