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
local Tween = require "Scene.Mahjong.MahjongTween"

-- 调试开关：打开后打印棋盘创建 / 消除 / 撤销 / 层级重排日志，排查完可置 false
local DEBUG = true
local function DLog(fmt, ...)
    if DEBUG then
        Logger.Log("[MahjongView] " .. string.format(fmt, ...))
    end
end

local GameObject = CS.UnityEngine.GameObject
local Object = CS.UnityEngine.Object
local Vector2 = CS.UnityEngine.Vector2
local Vector3 = CS.UnityEngine.Vector3
local RectTransform = typeof(CS.UnityEngine.RectTransform)
local UnityImage = typeof(CS.UnityEngine.UI.Image)
local UnityButton = typeof(CS.UnityEngine.UI.Button)

-- 被压住的牌点击时的抖动反馈
local SHAKE_TIME = 0.28
local SHAKE_AMP = 14        -- 像素
local SHAKE_CYCLES = 3      -- 抖动来回次数

-- 星牌：整张显示星牌图（与暗牌整张显示牌背同理），由 MahjongAssets.LoadStarSprite 加载
-- 星牌奖励消除动画：放大 + 淡出后销毁
local STAR_BONUS_TIME = 0.32
local STAR_BONUS_SCALE = 1.35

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
    self.shaking = {}                           -- [tileId] = true：正在抖动，避免重复叠加
    return self
end

--- 棋盘内容（牌面）在 Board 本地坐标下的半高，供窗口布局避让牌槽用
-- 关卡 cells 实际占用行 2..vertSize（共 vertSize-1 行），按实际牌阵居中后，
-- 最上/最下行牌心距中心为 (vertSize-2)/2 * yStep，故半高 = (vertSize-2)/2 * yStep + TILE_H/2
function MahjongView:GetContentHalfHeight()
    local b = self.board
    local yStep = self.cellSize + self.distY
    return (b.vertSize - 2) * yStep / 2 + TILE_H / 2
end

--- 网格坐标 -> Board 容器内锚点坐标（以 Board 中心为原点，y 向上）
-- 注意：全部 100 关 cells 的实际列为 1..horSize-1、实际行为 2..vertSize，
-- 因此居中基准必须按实际占用范围（而非 1..horSize / 1..vertSize）计算，
-- 否则牌阵会整体左偏半格、下偏半格。
function MahjongView:Anchor(r, c)
    local b = self.board
    local xStep = self.cellSize + self.distX
    local yStep = self.cellSize + self.distY
    local cOffset = (2 - b.horSize) * xStep / 2
    local yStart = b.vertSize * yStep / 2
    return c * xStep + cOffset - xStep, yStart - (r - 1) * yStep
end

--- 创建格子底纹（先于牌创建，天然位于牌之下）
-- 当前调用已在 MahjongGame:LoadLevel 中注释停用（避免底部空位露出小方格），
-- 本函数实现与 cellObjects 完整保留，需要恢复时取消调用处注释即可。
function MahjongView:BuildGrid()
    local b = self.board
    local cellSprite = Assets.GetCellSpritePath()
    local count = 0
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
            count = count + 1
        end
    end
    self.gridCellCount = count
    DLog("BuildGrid grid=%dx%d cells=%d containerChildren=%d",
        b.horSize, b.vertSize, count, self.container.childCount)
end

--- 按 layer 升序、同层按 (row, col) 稳定排序，保证 sibling 遮挡关系确定
local function SortedTileIds(b)
    local order = {}
    for _, id in ipairs(b.tileOrder) do order[#order + 1] = id end
    table.sort(order, function(idA, idB)
        local a, bb = b.tiles[idA], b.tiles[idB]
        if a.layer ~= bb.layer then return a.layer < bb.layer end
        if a.row ~= bb.row then return a.row < bb.row end
        return a.col < bb.col
    end)
    return order
end

--- 按牌状态加载牌面：暗牌 → 牌背；任意牌 → 整张任意牌图；
--- 分类万能牌 → 整张该分类专属图；星牌 → 整张星牌图；普通牌 → 图案
-- 配表缺星牌图（kind=star）时回退普通图案，保证仍能看出牌面
function MahjongView:ApplyTileFace(img, tile)
    if not img or not tile then return end
    if tile.faceDown then
        Assets.LoadBackSprite(img)
    elseif tile.wild then
        Assets.LoadWildSprite(img)
    elseif tile.categoryWild then
        Assets.LoadCategoryWildSprite(img, tile.category)
    elseif not (tile.star and Assets.LoadStarSprite(img)) then
        Assets.LoadTileSprite(img, tile.spriteId)
    end
end

--- 创建单张牌的 UI 节点
function MahjongView:CreateTileView(tile)
    local x, y = self:Anchor(tile.row, tile.col)
    local go = NewRect("MahjongTile_" .. tostring(tile.id), self.container, x, y, TILE_W, TILE_H)
    local unityImg = go:AddComponent(UnityImage)
    unityImg.raycastTarget = true
    go:AddComponent(UnityButton)

    local face = self.uiContainer:AddComponent(UIImage, go)
    local btn = self.uiContainer:AddComponent(UIButton, go)
    -- 暗牌显示牌背（落槽后才翻开），任意牌 / 星牌整张显示对应特殊牌面
    self:ApplyTileFace(face, tile)
    local onTileClick = self.opts.onTileClick
    if onTileClick then
        local tileId = tile.id                 -- 闭包捕获当前 id
        btn:SetOnClick(function() onTileClick(tileId) end)
    end

    self.tileObjects[tile.id] = go
    self.tileImage[tile.id] = face
    tile.view = go
    DLog("CreateTileView id=%d row=%d col=%d layer=%d sprite=%d faceDown=%s star=%s wild=%s categoryWild=%s category=%s sibling=%d",
        tile.id, tile.row, tile.col, tile.layer, tile.spriteId or 0,
        tostring(tile.faceDown == true), tostring(tile.star == true), tostring(tile.wild == true),
        tostring(tile.categoryWild == true), tostring(tile.category),
        go.transform:GetSiblingIndex())
    return go
end

--- 实例化所有牌：底层先画、高层后画（同容器按 sibling 顺序渲染，高层自然盖住底层）
function MahjongView:BuildTiles()
    local b = self.board
    local order = SortedTileIds(b)
    for _, id in ipairs(order) do
        self:CreateTileView(b.tiles[id])
    end
    self:ApplyTileTint()
    DLog("BuildTiles tiles=%d containerChildren=%d", #order, self.container.childCount)
end

-- 换肤/洗牌/撤销后刷新所有牌面；撤销时补建被消除的牌并恢复 sibling 顺序
function MahjongView:RefreshSprites()
    local b = self.board
    local order = SortedTileIds(b)
    local alive = {}
    local created, updated, destroyed = 0, 0, 0
    for _, id in ipairs(order) do
        alive[id] = true
        local tile = b.tiles[id]
        if not self.tileObjects[id] then
            self:CreateTileView(tile)
            created = created + 1
        elseif self.tileImage[id] then
            -- 牌面可能变化（暗牌翻面 / 星牌或任意牌替换 / 撤销恢复），一律按当前牌状态重载
            self:ApplyTileFace(self.tileImage[id], tile)
            updated = updated + 1
        end
    end
    -- 清理已不存在的牌节点（防御性；消除时 PlayCollect 已先行销毁）
    for id, go in pairs(self.tileObjects) do
        if not alive[id] then
            if go then Object.Destroy(go) end
            self.tileObjects[id] = nil
            self.tileImage[id] = nil
            destroyed = destroyed + 1
        end
    end
    -- 按遮挡顺序重排 sibling：必须把所有牌放到 GridCell 底图之后（列表末尾），
    -- 不能按绝对 index 0 起插，否则牌跑到 GridCell 前面会被底图盖住。
    for i, id in ipairs(order) do
        local go = self.tileObjects[id]
        if go then
            local before = go.transform:GetSiblingIndex()
            go.transform:SetAsLastSibling()
            if i <= 3 then
                DLog("  sibling id=%d %d -> %d (last=%d)",
                    id, before, go.transform:GetSiblingIndex(), self.container.childCount - 1)
            end
        end
    end
    DLog("RefreshSprites tiles=%d created=%d updated=%d destroyed=%d containerChildren=%d",
        #order, created, updated, destroyed, self.container.childCount)
    self:ApplyTileTint()
end

--- 可选牌高亮开关：开启时给当前 free 牌加暖色，提示高亮优先
function MahjongView:ApplyTileTint()
    local b = self.board
    local highlight = self.opts.highlightFree
    local hinted = {}
    if self.selectedId then
        for _, id in ipairs(self.selectedId) do hinted[id] = true end
    end
    for _, id in ipairs(b.tileOrder) do
        local img = self.tileImage[id]
        if img and not hinted[id] then
            local tile = b.tiles[id]
            if highlight and tile and b:IsFreeToMatch(tile) then
                img:SetColorRGBA(1, 0.92, 0.72, 1)
            else
                img:SetColorRGBA(1, 1, 1, 1)
            end
        end
    end
end

-- 单张牌被点入牌槽：从棋盘摘下节点并返回它的世界坐标 / 世界缩放（供牌槽飞行动画用），
-- 随后立即隐藏并销毁棋盘上的牌节点（牌槽内由 MahjongTrayView 显示）
function MahjongView:DetachTile(tileId)
    local go = self.tileObjects[tileId]
    self.tileObjects[tileId] = nil
    self.tileImage[tileId] = nil
    self.shaking[tileId] = nil
    if not go then return nil, nil end
    local worldPos, lossy = nil, nil
    if not IsNull(go) then
        worldPos = go.transform.position
        lossy = go.transform.lossyScale
        go:SetActive(false)
        Object.Destroy(go)
    end
    return worldPos, lossy
end

-- 兼容旧调用：点入槽即移除棋盘牌节点
function MahjongView:RemoveTile(tileId)
    self:DetachTile(tileId)
end

-- 点击被压住的牌：左右抖动一下作为「不可选」反馈
function MahjongView:ShakeTile(tileId)
    local go = self.tileObjects[tileId]
    if not go or IsNull(go) then return end
    if self.shaking[tileId] then return end
    local rt = go.transform
    local base = rt.anchoredPosition
    self.shaking[tileId] = true
    DLog("ShakeTile id=%d base=(%.1f,%.1f)", tileId, base.x, base.y)
    Tween.Run(SHAKE_TIME, function(_, k)
        -- 牌可能已被摘走 / 销毁：直接放弃
        if IsNull(go) or self.tileObjects[tileId] ~= go then return end
        local amp = SHAKE_AMP * (1 - k)
        local dx = math.sin(k * math.pi * 2 * SHAKE_CYCLES) * amp
        rt.anchoredPosition = Vector2(base.x + dx, base.y)
    end, function()
        self.shaking[tileId] = nil
        if not IsNull(go) and self.tileObjects[tileId] == go then
            rt.anchoredPosition = base
        end
    end, Tween.Linear)
end

-- 消除动画：两张牌销毁（保留兼容旧调用；Vita 玩法由 RemoveTile + 牌槽刷新驱动）
function MahjongView:PlayCollect(idA, idB, onDone)
    local goA, goB = self.tileObjects[idA], self.tileObjects[idB]
    DLog("PlayCollect idA=%d(go=%s,sib=%s) idB=%d(go=%s,sib=%s)",
        idA, tostring(goA ~= nil), goA and tostring(goA.transform:GetSiblingIndex()) or "-",
        idB, tostring(goB ~= nil), goB and tostring(goB.transform:GetSiblingIndex()) or "-")
    -- 先隐藏再 Destroy：Destroy 是帧末生效，避免这一帧残影干扰层级判断
    if goA then goA:SetActive(false); Object.Destroy(goA) end
    if goB then goB:SetActive(false); Object.Destroy(goB) end
    self.tileObjects[idA] = nil
    self.tileObjects[idB] = nil
    self.tileImage[idA] = nil
    self.tileImage[idB] = nil
    if onDone then onDone() end
end

--- 星牌奖励消除动画：两张牌放大 + 淡出后销毁（不经过牌槽）
-- 先把节点从索引里摘掉，后续 RefreshSprites 不会再处理它们；
-- 动画期间若撤销重建了同 id 的牌（tileObjects[id] 已换成新节点），立即放弃动画并清理旧节点。
function MahjongView:PlayStarBonus(idA, idB)
    local items = {}
    for _, id in ipairs({idA, idB}) do
        local go = self.tileObjects[id]
        local img = self.tileImage[id]
        self.tileObjects[id] = nil
        self.tileImage[id] = nil
        self.shaking[id] = nil
        if go and not IsNull(go) then
            go.transform:SetAsLastSibling()
            items[#items + 1] = {id = id, go = go, img = img}
        end
    end
    if #items == 0 then return end
    DLog("PlayStarBonus idA=%d idB=%d animated=%d", idA, idB, #items)
    Tween.Run(STAR_BONUS_TIME, function(eased, raw)
        for _, it in ipairs(items) do
            if not IsNull(it.go) then
                local s = 1 + (STAR_BONUS_SCALE - 1) * eased
                it.go.transform.localScale = Vector3(s, s, 1)
                if it.img then it.img:SetColorRGBA(1, 1, 1, 1 - raw) end
            end
        end
    end, function()
        for _, it in ipairs(items) do
            if not IsNull(it.go) then Object.Destroy(it.go) end
        end
    end, Tween.EaseOutCubic)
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
    self.shaking = {}
end

return MahjongView
