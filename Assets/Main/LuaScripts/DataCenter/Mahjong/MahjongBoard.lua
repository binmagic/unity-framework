--[[
-- 麻将棋盘算法层（全 Lua 化，对标 C# GameBoard/MatchGrid/MahjongTile/GridCell）
-- 纯逻辑：不碰 UnityEngine；tile.view 由渲染层 MahjongView 挂 GameObject
-- 核心规则（忠实还原 C#）：
--   1. 一张牌占 2x2 格（左上为 parentCell），可多层叠放
--   2. 可选牌(free to match)：上方 4 格的 layer+1 无牌；且左 2 格或右 2 格同层无牌
--   3. 可配对：两张 free 牌「同分类 + 同图案（或同组）」；
--      分类万能牌（categoryWild）只与同分类的牌配对；
--      任意牌（wild）可与任何牌配对；星牌只和星牌配对
--   4. 填充需保证有解；洗牌需保证重排后有解
-- 数据结构：tiles = { [id]=tile }；每格 cell.objects[layer]/proxies[layer] 指向 tile
--]]
local MahjongBoard = {}
MahjongBoard.__index = MahjongBoard

local function newCell(row, col)
    return { row = row, col = col, objects = {}, proxies = {}, neighbors = nil }
end

--[[ 网格构造：从关卡配置建 cells + tiles ]]
function MahjongBoard.New(levelConfig)
    local self = setmetatable({}, MahjongBoard)
    self.vertSize = levelConfig.vertSize
    self.horSize = levelConfig.horSize
    self.distX = levelConfig.distX or 0
    self.distY = levelConfig.distY or 0
    self.scale = levelConfig.scale or 1
    self.backGround = levelConfig.backGround or 0
    self.fillType = levelConfig.fillType or 2
    self.cells = {}
    self.tiles = {}       -- [id] = tile
    self.tileOrder = {}   -- 稳定的 id 顺序
    self.nextId = 1
    self.possibleMatches = nil
    self.pairCursor = 0
    self.hintPair = nil
    self.spriteCategory = {}  -- [spriteId] = category（由玩法层从配表注入；空表时退化为旧规则）
    self.rng = levelConfig.rng or nil  -- 挑战模式注入确定性 RNG；主线 nil 时沿用 math.random

    for r = 1, self.vertSize do
        self.cells[r] = {}
        for c = 1, self.horSize do
            self.cells[r][c] = newCell(r, c)
        end
    end
    for r = 1, self.vertSize do
        for c = 1, self.horSize do
            self.cells[r][c].neighbors = self:CalcNeighbors(r, c)
        end
    end
    -- 按配置放牌（cells 里的 row/col 为 0-based）
    for _, def in ipairs(levelConfig.cells) do
        local r, c = def[1] + 1, def[2] + 1
        for _, layer in ipairs(def[3]) do
            if self:InBounds(r, c) then self:CreateTile(r, c, layer) end
        end
    end
    -- 移除奇数张最后一张（对应 C# SetObjectsData）
    local count = #self.tileOrder
    if count % 2 ~= 0 then
        local lastId = self.tileOrder[count]
        self:RemoveTile(lastId)
        table.remove(self.tileOrder)
    end
    for _, id in ipairs(self.tileOrder) do
        self:CacheRawBlockers(self.tiles[id])
    end
    return self
end

function MahjongBoard:InBounds(r, c)
    return r >= 1 and r <= self.vertSize and c >= 1 and c <= self.horSize
end

function MahjongBoard:CalcNeighbors(r, c)
    local g = self
    local function cell(rr, cc) return g:InBounds(rr, cc) and g.cells[rr][cc] or nil end
    return {
        main_1 = cell(r, c), main_2 = cell(r - 1, c),
        main_3 = cell(r - 1, c + 1), main_4 = cell(r, c + 1),
        left_1 = cell(r - 1, c - 1), left_2 = cell(r, c - 1),
        right_1 = cell(r - 1, c + 2), right_2 = cell(r, c + 2),
    }
end

-- 牌：占 2x2（左上 parentCell）；id 可选，撤销恢复时复用原 id
-- faceDown：暗牌（牌背朝上）。暗牌仍参与遮挡、仍可点入牌槽，但牌面在棋盘上不可见，
--           因此不进入「可配对 / 提示」统计（避免泄露图案）；入槽后翻面才参与配对。
-- star：星牌（特殊奖励牌）。只和星牌配对，被消除时额外触发一次「再消一对」。
-- wild：任意牌（万能牌）。可与任何牌配对（含星牌、另一张任意牌、翻面后的暗牌）；与星牌互斥。
-- categoryWild：分类万能牌。带 category 属性，只与同分类的牌配对（普通牌 / 同分类分类万能牌）；
--              与 star / wild 互斥；暗牌可叠加覆盖。
-- category：普通牌的分类由 spriteId 从配表同步；分类万能牌的 category 是自身所属分类。
function MahjongBoard:CreateTile(r, c, layer, id)
    local tileId = id or self.nextId
    local tile = {
        id = tileId, row = r, col = c, layer = layer,
        spriteId = 0, groupId = 0, excluded = false,
        faceDown = false,
        star = false,
        wild = false,
        categoryWild = false,
        category = nil,
        occupied = {}, rawOver = {}, rawLeft = {}, rawRight = {},
        view = nil,
    }
    for rr = r, r - 1, -1 do
        for cc = c, c + 1 do
            if self:InBounds(rr, cc) then
                tile.occupied[#tile.occupied + 1] = {rr, cc}
            end
        end
    end
    if #tile.occupied < 4 then return nil end
    for _, p in ipairs(tile.occupied) do
        local cell = self.cells[p[1]][p[2]]
        cell.objects[layer] = tile
        cell.proxies[layer] = tile
    end
    tile.neighbors = self:CalcNeighbors(r, c)
    self.tiles[tileId] = tile
    self.tileOrder[#self.tileOrder + 1] = tileId
    if id then
        if tileId >= self.nextId then self.nextId = tileId + 1 end
    else
        self.nextId = self.nextId + 1
    end
    return tile
end

function MahjongBoard:GetTile(id) return self.tiles[id] end

--- 注入确定性随机源（挑战模式必传；主线不传保持原行为）
function MahjongBoard:SetRng(rng) self.rng = rng end

--- 棋盘内统一随机整数 [1,n]：有 rng 走跨平台确定性流，否则沿用主线 math.random
function MahjongBoard:NextRand(n)
    if self.rng and self.rng.NextInt then return self.rng:NextInt(n) end
    return math.random(n)
end

--[[ ============ 牌面分类映射 ============ ]]
-- 玩法层从 mahjong_sprite 配表注入 [spriteId] = category（如 1..9=bamboo）。
-- 普通牌每次改写 spriteId 后调用 SyncCategory 保持 category 与图案一致，
-- 保证 FillSprites / 洗牌 / 重排不会破坏「同分类 + 同图案」的可解性。
function MahjongBoard:SetCategoryMap(map)
    self.spriteCategory = {}
    if type(map) == "table" then
        for sid, cat in pairs(map) do self.spriteCategory[sid] = cat end
    end
    for _, id in ipairs(self.tileOrder) do self:SyncCategory(self.tiles[id]) end
end

function MahjongBoard:GetCategoryForSprite(sid)
    return self.spriteCategory and self.spriteCategory[sid] or nil
end

function MahjongBoard:SyncCategory(t)
    if not t or t.categoryWild then return end
    t.category = self:GetCategoryForSprite(t.spriteId)
end

--- 是否「不消耗图案」的特殊牌（星牌 / 任意牌 / 分类万能牌）
function MahjongBoard.IsSpecialTile(t)
    return t ~= nil and (t.star == true or t.wild == true or t.categoryWild == true)
end

function MahjongBoard:RemoveTile(id)
    local tile = self.tiles[id]
    if not tile then return end
    for _, p in ipairs(tile.occupied) do
        local cell = self.cells[p[1]][p[2]]
        if cell.objects[tile.layer] == tile then cell.objects[tile.layer] = nil end
        if cell.proxies[tile.layer] == tile then cell.proxies[tile.layer] = nil end
    end
    self.tiles[id] = nil
    for i, v in ipairs(self.tileOrder) do
        if v == id then table.remove(self.tileOrder, i); break end
    end
end

-- GetLayerObject：andProxy=true 用 proxies（含覆盖），否则仅 objects（parentCell==本格）
function MahjongBoard:GetLayerObject(cell, layer, andProxy)
    if not cell then return nil end
    if andProxy then return cell.proxies[layer] or cell.objects[layer] or nil end
    return cell.objects[layer] or nil
end

function MahjongBoard:CacheRawBlockers(t)
    if not t then return end
    local nb = t.neighbors
    t.rawOver, t.rawLeft, t.rawRight = {}, {}, {}
    for _, key in ipairs({"main_1", "main_2", "main_3", "main_4"}) do
        local c = nb[key]
        if self:GetLayerObject(c, t.layer + 1, true) then t.rawOver[#t.rawOver + 1] = c end
    end
    for _, key in ipairs({"left_1", "left_2"}) do
        local c = nb[key]
        if self:GetLayerObject(c, t.layer, true) then t.rawLeft[#t.rawLeft + 1] = c end
    end
    for _, key in ipairs({"right_1", "right_2"}) do
        local c = nb[key]
        if self:GetLayerObject(c, t.layer, true) then t.rawRight[#t.rawRight + 1] = c end
    end
end

-- 是否可选（忠实还原 C# IsFreeToMatch）
function MahjongBoard:IsFreeToMatch(t)
    if not t or t.excluded then return false end
    for _, c in ipairs(t.rawOver) do
        if self:GetLayerObject(c, t.layer + 1, false) then return false end
    end
    local leftBlocked = false
    for _, c in ipairs(t.rawLeft) do
        if self:GetLayerObject(c, t.layer, false) then leftBlocked = true; break end
    end
    if not leftBlocked then return true end
    local rightBlocked = false
    for _, c in ipairs(t.rawRight) do
        if self:GetLayerObject(c, t.layer, false) then rightBlocked = true; break end
    end
    return not rightBlocked
end

function MahjongBoard:GetFreeTiles()
    local out = {}
    for _, id in ipairs(self.tileOrder) do
        local tile = self.tiles[id]
        if tile and self:IsFreeToMatch(tile) then out[#out + 1] = tile end
    end
    return out
end

--[[ ============ 特殊牌种类表 ============ ]]
-- Debug 面板「替换」下拉列表的选项来源，同时是替换动作的分发依据。
-- 约定：key 用英文常量，name 是下拉里显示给开发者看的中文名。
-- 新增一种特殊牌时：
--   1. 在 SPECIAL_KINDS 里加一条
--   2. 在 ApplySpecialKind 里加对应分支（改牌对象，不是只换贴图）
--   3. 若该牌有外观差异，在 MahjongView:CreateTileView / RefreshSprites 里按牌字段判断
-- 分类万能牌按分类展开成独立选项，直接出现在「替换」下拉里（无需额外分类下拉）
MahjongBoard.SPECIAL_KINDS = {
    { key = "dark", name = "暗牌" },
    { key = "star", name = "星牌" },
    { key = "wild", name = "任意牌" },
    { key = "category_wild:bamboo", name = "万能牌-条", category = "bamboo" },
    { key = "category_wild:dots",   name = "万能牌-筒", category = "dots" },
    { key = "category_wild:symbol", name = "万能牌-万", category = "symbol" },
    { key = "category_wild:honor",  name = "万能牌-字", category = "honor" },
}
--- 分类万能牌未显式指定分类时的兜底分类
MahjongBoard.DEFAULT_CATEGORY = "bamboo"

--- 解析特殊牌 key：支持 "category_wild:<分类>" 复合形式，
-- 同时兼容旧调用方式（kind = "category_wild" + 单独 category 参数）
--@return string 基础 kind
--@return string|nil 从 key 中解析出的分类
function MahjongBoard.ParseSpecialKind(kind)
    if type(kind) ~= "string" then return kind, nil end
    local base, cat = string.match(kind, "^(category_wild):(.+)$")
    if base then return base, cat end
    return kind, nil
end

--- 特殊牌种类列表（按声明顺序），供 Debug 面板填充下拉
function MahjongBoard:GetSpecialKinds()
    return MahjongBoard.SPECIAL_KINDS
end

--- 牌是否**已经**具备某种特殊属性（ReplaceRandomTopTile 用它筛候选）
-- 未知 kind 一律返回 false：候选全放行，最终由 ApplySpecialKind 决定是否真的改动
function MahjongBoard:HasSpecialKind(t, kind)
    if not t then return false end
    local base, cat = MahjongBoard.ParseSpecialKind(kind)
    if base == "dark" then return t.faceDown == true end
    if base == "star" then return t.star == true end
    if base == "wild" then return t.wild == true end
    if base == "category_wild" then
        return t.categoryWild == true and (cat == nil or t.category == cat)
    end
    return false
end

--- 把指定牌替换成某种特殊牌；返回是否真的发生了改动
-- 已具备该特殊属性的牌不算改动（避免「点了没反应」却提示成功）
-- 星牌、任意牌、分类万能牌三者互斥：替换为其中一种时清掉另两种，保证牌面与规则唯一
-- kind 支持 "category_wild:<分类>" 复合形式；category 参数可覆盖/补充分类
function MahjongBoard:ApplySpecialKind(id, kind, category)
    local t = self.tiles[id]
    if not t then return false end
    local base, keyCat = MahjongBoard.ParseSpecialKind(kind)
    kind = base
    category = category or keyCat
    if kind == "dark" then
        if t.faceDown then return false end
        t.faceDown = true
        return true
    end
    if kind == "star" then
        if t.star then return false end
        t.star = true
        t.wild = false
        t.categoryWild = false
        self:SyncCategory(t)
        return true
    end
    if kind == "wild" then
        if t.wild then return false end
        t.wild = true
        t.star = false
        t.categoryWild = false
        self:SyncCategory(t)
        return true
    end
    if kind == "category_wild" then
        local cat = category or t.category or MahjongBoard.DEFAULT_CATEGORY
        if t.categoryWild and t.category == cat then return false end
        t.categoryWild = true
        t.category = cat
        t.star = false
        t.wild = false
        return true
    end
    return false
end

--[[ ============ 星牌（特殊奖励牌） ============ ]]
--   1. 星牌自成一类：棋盘上整张显示星牌图（与暗牌整张显示牌背同理），
--      **只和星牌配对**，不与普通牌配对；任意牌可与星牌配对（见 CanMatch）
--   2. 两张星牌配对消除时，额外触发「自动再消一对」奖励
--   3. 额外消除的一对直接从棋盘上拿掉，不经过牌槽 —— 这是「节奏加速」的来源
--   4. 额外消除只认「规则上可配对」的对（走 CanMatch），不写死图案配对
--   5. 额外消除的一对**必须满足规则上的可消除条件**：两张都已翻面（明牌）、都物理可选、
--      且能配对（CanMatch）。被遮挡的牌 / 暗牌不会被奖励拿走；找不到这样的对时奖励落空
--   6. 星牌不消耗图案：FillSprites / ShuffleRemaining / RefreshTopLayerSprites 只重排普通牌的 spriteId

--- 是否星牌
function MahjongBoard:IsStar(t)
    return t ~= nil and t.star == true
end

--- 设置单张牌的星牌状态；返回是否成功
function MahjongBoard:SetStar(id, flag)
    local t = self.tiles[id]
    if not t then return false end
    t.star = flag == true
    if t.star then
        t.wild = false
        t.categoryWild = false
        self:SyncCategory(t)
    end
    return true
end

--- 当前星牌张数
function MahjongBoard:GetStarCount()
    local n = 0
    for _, id in ipairs(self.tileOrder) do
        if self.tiles[id].star then n = n + 1 end
    end
    return n
end

--- 把指定层的所有牌设为星牌 / 普通牌；返回被改动的张数
function MahjongBoard:SetLayerStar(layer, flag)
    local n = 0
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if t.layer == layer and t.star ~= (flag == true) then
            t.star = flag == true
            if t.star then
                t.wild = false
                t.categoryWild = false
                self:SyncCategory(t)
            end
            n = n + 1
        end
    end
    return n
end

--- 星牌奖励：找一对「按规则当前可消除」的牌
-- 口径与玩家手动配对完全一致，奖励不额外放宽：
--   1. 两张都仍在棋盘上（未移出 excluded）
--   2. 两张都物理可选（IsFreeToMatch：上方无遮挡且左右至少一侧畅通）
--   3. 两张都已翻面（暗牌必须先翻开才能参与配对，奖励同样不例外，也不帮玩家翻牌）
--   4. 两张能配对，但**不替玩家消耗万能牌**：只取「自身成对」的对
--      （同分类同图案普通牌 / 星牌 + 星牌 / 任意牌 + 任意牌 / 同分类分类万能牌对），
--      避免自动奖励拿走救手资源或制造落单普通牌，破坏「可消类成对」的不变量
-- 同一池内随机取一对，避免每次都消同一对。
-- 找不到合法对时返回 nil —— 奖励落空，静默结束；**不会**降级成「无视遮挡硬消」。
-- 返回 {a = idA, b = idB, spriteId = 普通牌图案，含特殊牌为 0}；找不到返回 nil
function MahjongBoard:FindBonusPair()
    local free = {}
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if t and not t.excluded and not t.faceDown and self:IsFreeToMatch(t) then
            free[#free + 1] = t
        end
    end
    local cands = {}
    for i = 1, #free do
        for j = i + 1, #free do
            local a, b = free[i], free[j]
            local pairable = (a.wild and b.wild) or
                             (a.categoryWild and b.categoryWild and a.category == b.category) or
                             (not a.wild and not b.wild and not a.categoryWild and not b.categoryWild
                              and self:CanMatch(a, b))
            if pairable then
                local spriteId = (MahjongBoard.IsSpecialTile(a) or MahjongBoard.IsSpecialTile(b))
                                 and 0 or a.spriteId
                cands[#cands + 1] = {a = a.id, b = b.id, spriteId = spriteId}
            end
        end
    end
    if #cands > 0 then return cands[self:NextRand(#cands)] end
    return nil
end

--[[ ============ 暗牌（牌背朝上） ============ ]]
-- 暗牌规则：
--   1. 暗牌仍占格、仍参与遮挡，可选性沿用 IsFreeToMatch（与明牌完全一致）
--   2. 暗牌在棋盘上牌面不可见，因此**不进入**可配对统计与提示（否则等于泄露图案）
--   3. 暗牌被点入牌槽后才翻面，翻面后按牌槽相邻规则正常配对
--   4. 暗牌的真实图案与明牌一样由 FillSprites 分配，因此不破坏构造性可解

--- 是否暗牌
function MahjongBoard:IsFaceDown(t)
    return t ~= nil and t.faceDown == true
end

--- 设置单张牌的暗牌状态；返回是否成功
function MahjongBoard:SetFaceDown(id, flag)
    local t = self.tiles[id]
    if not t then return false end
    t.faceDown = flag == true
    return true
end

--- 当前暗牌张数
function MahjongBoard:GetFaceDownCount()
    local n = 0
    for _, id in ipairs(self.tileOrder) do
        if self.tiles[id].faceDown then n = n + 1 end
    end
    return n
end

--- 把指定层的所有牌设为暗牌 / 明牌；返回被改动的张数
function MahjongBoard:SetLayerFaceDown(layer, flag)
    local n = 0
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if t.layer == layer and t.faceDown ~= (flag == true) then
            t.faceDown = flag == true
            n = n + 1
        end
    end
    return n
end

--- 已翻面（明牌）且物理可选的牌：提示与「可配对数」只能用这一批，避免泄露暗牌图案
function MahjongBoard:GetRevealedFreeTiles()
    local out = {}
    for _, id in ipairs(self.tileOrder) do
        local tile = self.tiles[id]
        if tile and not tile.faceDown and self:IsFreeToMatch(tile) then
            out[#out + 1] = tile
        end
    end
    return out
end

--[[ ============ 任意牌（万能牌） ============ ]]
-- 任意牌规则：
--   1. 整张显示任意牌图（与暗牌 / 星牌同理），可与任何牌配对：普通牌、星牌、另一张任意牌、
--      以及翻面后的暗牌 —— 配对判定统一走 CanMatch，MatchKey 只用于普通分组与显示
--   2. 任意牌与星牌互斥（ApplySpecialKind 保证）；暗牌可叠加覆盖在任意牌之上，
--      棋盘上仍显示牌背、不进入可配对统计与提示，点入牌槽翻面后即按任意牌生效
--   3. 任意牌不消耗图案：FillSprites / ShuffleRemaining / ShuffleSprites /
--      RefreshTopLayerSprites 只重排普通牌的 spriteId；与星牌共用「特殊牌须成对」的约束
--   4. 任意牌 + 星牌配对消除时，星牌奖励照常触发（按被消的星牌张数计）

--- 是否任意牌
function MahjongBoard:IsWild(t)
    return t ~= nil and t.wild == true
end

--- 设置单张牌的任意牌状态；返回是否成功
function MahjongBoard:SetWild(id, flag)
    local t = self.tiles[id]
    if not t then return false end
    t.wild = flag == true
    if t.wild then
        t.star = false
        t.categoryWild = false
        self:SyncCategory(t)
    end
    return true
end

--- 当前任意牌张数
function MahjongBoard:GetWildCount()
    local n = 0
    for _, id in ipairs(self.tileOrder) do
        if self.tiles[id].wild then n = n + 1 end
    end
    return n
end

--- 把指定层的所有牌设为任意牌 / 普通牌；返回被改动的张数
function MahjongBoard:SetLayerWild(layer, flag)
    local n = 0
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if t.layer == layer and t.wild ~= (flag == true) then
            t.wild = flag == true
            if t.wild then
                t.star = false
                t.categoryWild = false
                self:SyncCategory(t)
            end
            n = n + 1
        end
    end
    return n
end

--[[ ============ 分类万能牌（只与同分类消除） ============ ]]
-- 分类万能牌规则：
--   1. 自带 category（如 bamboo 条 / dots 筒 / symbol 万 / honor 字），整张显示该分类专属牌面
--   2. 不关心具体图案，只与**同分类**的牌配对：同分类普通牌、同分类的另一张分类万能牌；
--      不同分类的分类万能牌 / 普通牌不能消；星牌无分类，也不与分类万能牌消
--   3. 全万能牌（wild）可与任何牌消除，包括分类万能牌（见 CanMatch）
--   4. 与 star / wild 互斥；暗牌可叠加覆盖
--   5. 不消耗图案：与星牌 / 任意牌共用「特殊牌不参与图案重排」的口径

--- 是否分类万能牌
function MahjongBoard:IsCategoryWild(t)
    return t ~= nil and t.categoryWild == true
end

--- 设置单张牌的分类万能牌状态；category 指定所属分类
function MahjongBoard:SetCategoryWild(id, flag, category)
    local t = self.tiles[id]
    if not t then return false end
    if flag == true then
        t.categoryWild = true
        t.category = category or t.category or MahjongBoard.DEFAULT_CATEGORY
        t.star = false
        t.wild = false
    else
        t.categoryWild = false
        self:SyncCategory(t)
    end
    return true
end

--- 当前分类万能牌张数
function MahjongBoard:GetCategoryWildCount()
    local n = 0
    for _, id in ipairs(self.tileOrder) do
        if self.tiles[id].categoryWild then n = n + 1 end
    end
    return n
end

--- 把指定层的所有牌设为分类万能牌 / 普通牌；返回被改动的张数
-- flag=true 时 category 不同也算改动，便于 Debug 直接切换最高层的分类
function MahjongBoard:SetLayerCategoryWild(layer, flag, category)
    local cat = category or MahjongBoard.DEFAULT_CATEGORY
    local n = 0
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if t.layer == layer then
            if flag == true then
                if not t.categoryWild or t.category ~= cat then
                    self:SetCategoryWild(id, true, cat)
                    n = n + 1
                end
            elseif t.categoryWild then
                self:SetCategoryWild(id, false)
                n = n + 1
            end
        end
    end
    return n
end

--- 配对键：任意牌 / 星牌 / 分类万能牌各自成一类（仅供分组与显示用）；
--- 普通牌按「分类:图案」分组；真正的配对判定必须用 CanMatch
function MahjongBoard.MatchKey(t)
    if not t then return 0 end
    if t.wild then return "wild" end
    if t.categoryWild then return "cw:" .. tostring(t.category or "") end
    if t.star then return "star" end
    return tostring(t.category or "") .. ":" .. tostring(t.spriteId)
end

--- 能否配对（统一口径）：
---   1. 全万能牌（wild）可与任何牌配对
---   2. 分类万能牌只与同分类的牌配对（普通牌 / 同分类分类万能牌）
---   3. 星牌只和星牌配对
---   4. 普通牌必须「同分类 + 同图案」；两侧都无分类时退化为仅同图案
-- 注意：普通牌只认 spriteId，不再有 groupId 兜底 —— 牌槽记录不带 groupId，
-- Lua 里 nil ~= 0 and nil == nil 会让不同图案的同分类牌误判为可消。
function MahjongBoard:CanMatch(t1, t2)
    if not t1 or not t2 or t1 == t2 then return false end
    if t1.id ~= nil and t2.id ~= nil and t1.id == t2.id then return false end
    if t1.wild or t2.wild then return true end
    if t1.categoryWild or t2.categoryWild then
        if not t1.category or not t2.category then return false end
        return t1.category == t2.category
    end
    if t1.star or t2.star then return t1.star == true and t2.star == true end
    if t1.category ~= t2.category then return false end
    return t1.spriteId == t2.spriteId
end

-- 所有可行配对（忠实还原 PossibleMatches）
-- 只统计**已翻面**的可选牌：暗牌在棋盘上牌面不可见，计入等于泄露图案
function MahjongBoard:CalcPossibleMatches()
    local free = self:GetRevealedFreeTiles()
    local pairs = {}
    for i = 1, #free do
        for j = i + 1, #free do
            if self:CanMatch(free[i], free[j]) then
                pairs[#pairs + 1] = {a = free[i].id, b = free[j].id}
            end
        end
    end
    self.possibleMatches = pairs
    self.pairCursor = 0
    return pairs
end

function MahjongBoard:GetPossibleMatchCount()
    return self.possibleMatches and #self.possibleMatches or 0
end

function MahjongBoard:NextHint()
    local pairs = self.possibleMatches
    if not pairs or #pairs == 0 then return nil end
    if self.pairCursor >= #pairs then self.pairCursor = 0 end
    self.pairCursor = self.pairCursor + 1
    local p = pairs[self.pairCursor]
    return {self.tiles[p.a], self.tiles[p.b]}
end

-- 消除一对；返回是否胜利
function MahjongBoard:Collect(idA, idB)
    self:RemoveTile(idA)
    self:RemoveTile(idB)
    for _, id in ipairs(self.tileOrder) do self:CacheRawBlockers(self.tiles[id]) end
    self:CalcPossibleMatches()
    return #self.tileOrder == 0
end

-- IsFreeToFill（对应 MahjongTile.IsFreeToFill）
function MahjongBoard:IsFreeToFill(t)
    local nb = t.neighbors
    for _, key in ipairs({"main_1", "main_2", "main_3", "main_4"}) do
        local bl = self:GetLayerObject(nb[key], t.layer + 1, true)
        if bl and not bl.excluded then return false end
    end
    local leftBlocked = false
    for _, key in ipairs({"left_1", "left_2"}) do
        local bl = self:GetLayerObject(nb[key], t.layer, true)
        if bl and not bl.excluded then leftBlocked = true; break end
    end
    if not leftBlocked then return true end
    local rightBlocked = false
    for _, key in ipairs({"right_1", "right_2"}) do
        local bl = self:GetLayerObject(nb[key], t.layer, true)
        if bl and not bl.excluded then rightBlocked = true; break end
    end
    return not rightBlocked
end

function MahjongBoard:GetFreeToFill()
    local out = {}
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if not t.excluded and self:IsFreeToFill(t) then out[#out + 1] = t end
    end
    table.sort(out, function(a, b) return a.layer > b.layer end)
    return out
end

function MahjongBoard:ShuffleTable(t)
    for i = #t, 2, -1 do
        local j = self:NextRand(i)
        t[i], t[j] = t[j], t[i]
    end
end

-- 填充图案：按上层优先两两张分配，保证可解（对标 SetMahjongSprites）
-- 特殊牌（星牌 / 任意牌 / 分类万能牌）不消耗图案：只为普通牌分配图案；
-- 星牌 / 任意牌须总数为偶数，分类万能牌须**每个分类内**为偶数（同分类才能自身成对），
-- 落单者退回普通牌，保持「普通牌数为偶数、特殊牌成对」的构造性可解前提
function MahjongBoard:FillSprites(themeSpriteCount)
    local specials, cwByCat = {}, {}
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if MahjongBoard.IsSpecialTile(t) then
            if t.categoryWild and t.category then
                local list = cwByCat[t.category] or {}
                list[#list + 1] = id
                cwByCat[t.category] = list
            else
                specials[#specials + 1] = id
            end
        end
    end
    for _, ids in pairs(cwByCat) do
        if #ids % 2 ~= 0 then
            self:SetCategoryWild(ids[#ids], false)
            ids[#ids] = nil
        end
        for _, id in ipairs(ids) do specials[#specials + 1] = id end
    end
    if #specials % 2 ~= 0 then
        local t = self.tiles[specials[#specials]]
        t.star = false
        t.wild = false
        t.categoryWild = false
        self:SyncCategory(t)
        specials[#specials] = nil
    end
    local half = (#self.tileOrder - #specials) / 2
    local pool = {}
    for i = 1, half do
        local sid = ((i - 1) % themeSpriteCount) + 1
        pool[#pool + 1] = {sid, sid}
    end
    self:ShuffleTable(pool)
    for _, id in ipairs(self.tileOrder) do self.tiles[id].excluded = false end
    -- 特殊牌不参与图案分配：先标 excluded 让 GetFreeToFill 跳过
    for _, id in ipairs(specials) do self.tiles[id].excluded = true end
    for i = 1, half do
        local free = self:GetFreeToFill()
        if #free < 2 then
            for _, id in ipairs(self.tileOrder) do self.tiles[id].excluded = false end
            return false
        end
        local t1, t2 = free[1], free[2]
        t1.excluded = true; t2.excluded = true
        t1.spriteId, t2.spriteId = pool[i][1], pool[i][2]
        t1.groupId, t2.groupId = 0, 0
        self:SyncCategory(t1)
        self:SyncCategory(t2)
    end
    for _, id in ipairs(self.tileOrder) do self.tiles[id].excluded = false end
    self:CalcPossibleMatches()
    return true
end

-- 能否洗牌（对应 CanShuffle）
function MahjongBoard:CanShuffle()
    for _, id in ipairs(self.tileOrder) do self.tiles[id].excluded = false end
    for i = 1, #self.tileOrder, 2 do
        local free = self:GetFreeToFill()
        if #free < 2 then
            for _, id in ipairs(self.tileOrder) do self.tiles[id].excluded = false end
            return false
        end
        free[1].excluded = true; free[2].excluded = true
    end
    for _, id in ipairs(self.tileOrder) do self.tiles[id].excluded = false end
    return true
end

-- 重排图案（对应 ShuffleGridSprites / HardShuffle）
-- 特殊牌不消耗图案：只重排普通牌的图案，特殊牌位置与标记都不动
function MahjongBoard:ShuffleSprites()
    -- 收集现有图案对（特殊牌不参与）
    local pairsList = {}
    local used = {}
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if MahjongBoard.IsSpecialTile(t) then used[id] = true end
    end
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if not used[id] then
            for _, oid in ipairs(self.tileOrder) do
                local o = self.tiles[oid]
                if oid ~= id and not used[oid] and not MahjongBoard.IsSpecialTile(o)
                   and self:CanMatch(t, o) then
                    pairsList[#pairsList + 1] = {t.spriteId, o.spriteId}
                    used[id] = true; used[oid] = true
                    break
                end
            end
        end
    end
    self:ShuffleTable(pairsList)
    for _, id in ipairs(self.tileOrder) do self.tiles[id].excluded = false end
    -- 特殊牌标 excluded：不接收图案，也不被消耗图案
    for _, id in ipairs(self.tileOrder) do
        if MahjongBoard.IsSpecialTile(self.tiles[id]) then self.tiles[id].excluded = true end
    end
    local ok = true
    for _, pr in ipairs(pairsList) do
        local free = self:GetFreeToFill()
        if #free < 2 then ok = false; break end
        local t1, t2 = free[1], free[2]
        t1.excluded = true; t2.excluded = true
        t1.spriteId, t2.spriteId = pr[1], pr[2]
        t1.groupId, t2.groupId = 0, 0
        self:SyncCategory(t1)
        self:SyncCategory(t2)
    end
    for _, id in ipairs(self.tileOrder) do self.tiles[id].excluded = false end
    self:CalcPossibleMatches()
    return ok
end

function MahjongBoard:HardShuffle() self:ShuffleSprites() end

-- 撤销快照 / 恢复（完整重建格占用、tiles、tileOrder 与遮挡缓存）
function MahjongBoard:Snapshot(score, combo)
    local tiles = {}
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        tiles[#tiles + 1] = {id = id, row = t.row, col = t.col, layer = t.layer,
                             spriteId = t.spriteId, groupId = t.groupId,
                             faceDown = t.faceDown == true, star = t.star == true,
                             wild = t.wild == true, categoryWild = t.categoryWild == true,
                             category = t.category}
    end
    return {score = score, combo = combo or 0, tiles = tiles}
end

function MahjongBoard:Restore(snapshot)
    if not snapshot or not snapshot.tiles then return end
    for r = 1, self.vertSize do
        for c = 1, self.horSize do
            self.cells[r][c].objects = {}
            self.cells[r][c].proxies = {}
        end
    end
    self.tiles = {}
    self.tileOrder = {}
    self.nextId = 1
    for _, rec in ipairs(snapshot.tiles) do
        local t = self:CreateTile(rec.row, rec.col, rec.layer, rec.id)
        if t then
            t.spriteId = rec.spriteId
            t.groupId = rec.groupId
            t.excluded = false
            t.faceDown = rec.faceDown == true
            t.star = rec.star == true
            t.wild = rec.wild == true
            t.categoryWild = rec.categoryWild == true
            t.category = rec.categoryWild and rec.category or self:GetCategoryForSprite(rec.spriteId)
        end
    end
    for _, id in ipairs(self.tileOrder) do self:CacheRawBlockers(self.tiles[id]) end
    self:CalcPossibleMatches()
end

--[[ ============ Debug：层操作（仅调试面板调用） ============ ]]

--- 当前最高层号（layer 越大越靠上）；棋盘无牌时返回 nil
function MahjongBoard:GetTopLayer()
    local top = nil
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if t and (top == nil or t.layer > top) then top = t.layer end
    end
    return top
end

--- 清除最高层的所有牌，返回被清除的张数（棋盘为空返回 0）
function MahjongBoard:ClearTopLayer()
    local top = self:GetTopLayer()
    if top == nil then return 0 end
    -- 先收集再删：RemoveTile 会改动 tileOrder，不能边遍历边删
    local ids = {}
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if t and t.layer == top then ids[#ids + 1] = id end
    end
    for _, id in ipairs(ids) do self:RemoveTile(id) end
    self:RecalcAfterRemoval()
    return #ids
end

--- 在最高层之上按牌板规则新增一层，返回新增的张数（0 表示无处可放）
-- 规则（由真实配表 100 关、4722 张上层牌反推，非凭空设定）：
--   1. 一张牌占 2x2 格（左上为 parentCell），4 格必须全部在棋盘内
--   2. 4 格在当前最高层都必须有牌支撑（含 proxies 覆盖）——不允许悬空
--      （真实配表 4722 张上层牌 100% 是 4 格全支撑）
--   3. 同层两张牌不得重叠（真实配表 0 例重叠）
--   4. 必须「错位骑缝」：4 格至少由 2 张不同的下层牌支撑。
--      真实配表 96% 如此；只有 1 张支撑（即正上方完全重合堆叠）视为不合规，
--      仅当完全没有骑缝候选时才退化允许。
--   5. 新层张数必须严格小于下层张数（真实配表 260/263 为严格递减，0 例递增）
--   6. 新增后棋盘总数必须为偶数（FillSprites 两两配对的前提）
-- 注意：新增层会压住下层牌，调用方必须重新 FillSprites 以保证有解
function MahjongBoard:AddLayerOnTop()
    local top = self:GetTopLayer()
    if top == nil then return 0 end
    local newLayer = top + 1

    -- 下层张数：规则 5 要求新层严格更少
    local belowCount = 0
    for _, id in ipairs(self.tileOrder) do
        if self.tiles[id].layer == top then belowCount = belowCount + 1 end
    end
    if belowCount < 2 then return 0 end

    -- 枚举候选，按「错位骑缝（>=2 张支撑）」与「正上方重合（1 张支撑）」分桶
    local seam, stacked = {}, {}
    for r = 1, self.vertSize do
        for c = 1, self.horSize do
            local cells = {{r, c}, {r - 1, c}, {r, c + 1}, {r - 1, c + 1}}
            local ok, supporters = true, {}
            for _, p in ipairs(cells) do
                if not self:InBounds(p[1], p[2]) then ok = false; break end
                local s = self:GetLayerObject(self.cells[p[1]][p[2]], top, true)
                if not s then ok = false; break end
                supporters[s.id] = true
            end
            if ok then
                local n = 0
                for _ in pairs(supporters) do n = n + 1 end
                if n >= 2 then seam[#seam + 1] = {r, c} else stacked[#stacked + 1] = {r, c} end
            end
        end
    end

    -- 规则 4：优先错位骑缝；完全没有骑缝候选时才退化到正上方重合
    local cands = #seam > 0 and seam or stacked
    if #cands == 0 then return 0 end

    -- 中心优先排序：让新层向下层中心收拢，形成真实关卡那种逐层内缩的塔形
    local cr, cc = (self.vertSize + 1) / 2, (self.horSize + 1) / 2
    local function dist2(p)
        local dr, dc = p[1] - cr, p[2] - cc
        return dr * dr + dc * dc
    end
    table.sort(cands, function(a, b)
        local da, db = dist2(a), dist2(b)
        if da ~= db then return da < db end
        if a[1] ~= b[1] then return a[1] < b[1] end
        return a[2] < b[2]
    end)

    -- 规则 3：贪心选取，同层不重叠
    local taken, picked = {}, {}
    for _, p in ipairs(cands) do
        local r, c = p[1], p[2]
        local cells = {{r, c}, {r - 1, c}, {r, c + 1}, {r - 1, c + 1}}
        local ok = true
        for _, q in ipairs(cells) do
            if taken[q[1]] and taken[q[1]][q[2]] then ok = false; break end
        end
        if ok then
            for _, q in ipairs(cells) do
                taken[q[1]] = taken[q[1]] or {}
                taken[q[1]][q[2]] = true
            end
            picked[#picked + 1] = {r, c}
        end
    end
    if #picked == 0 then return 0 end

    -- 规则 5：新层必须严格小于下层（中心优先排序后，尾部即最外围，优先丢弃）
    while #picked >= belowCount do table.remove(picked) end
    if #picked == 0 then return 0 end

    -- 规则 6：新增后总数必须为偶数
    while (#self.tileOrder + #picked) % 2 ~= 0 do
        table.remove(picked)
        if #picked == 0 then return 0 end
    end

    local created = 0
    for _, p in ipairs(picked) do
        if self:CreateTile(p[1], p[2], newLayer) then created = created + 1 end
    end
    for _, id in ipairs(self.tileOrder) do self:CacheRawBlockers(self.tiles[id]) end
    return created
end

--- 重新生成最高层所有牌的图案（直接改 tile.spriteId 牌对象，不是只换 UI 贴图）
-- 保持全局「每个图案总数为偶数」的不变量，因此重排后棋盘仍然有解：
--   1. 统计除最高层外的棋盘牌 + externalSprites（牌槽中已有牌）的图案余量
--   2. 余量为奇数的图案，新层必须再放奇数张（先各补 1 张）
--   3. 剩余名额成对补齐（每种图案放 2 张）
--   4. 洗匀后逐张写回最高层牌的 spriteId
-- 返回被改写的张数（0 表示最高层无牌）
function MahjongBoard:RefreshTopLayerSprites(themeSpriteCount, externalSprites)
    local top = self:GetTopLayer()
    if top == nil then return 0 end
    themeSpriteCount = tonumber(themeSpriteCount) or 0
    if themeSpriteCount < 1 then return 0 end

    -- 星牌 / 任意牌不消耗图案：只重排普通牌，特殊牌面保持不动
    local ids = {}
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if t.layer == top and not MahjongBoard.IsSpecialTile(t) then ids[#ids + 1] = id end
    end
    local slots = #ids
    if slots == 0 then return 0 end

    -- 除最高层外的普通牌 + 牌槽普通牌：决定每个图案需要补的奇偶性
    local rest = {}
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if t.layer ~= top and not MahjongBoard.IsSpecialTile(t) then
            local s = t.spriteId
            rest[s] = (rest[s] or 0) + 1
        end
    end
    if externalSprites then
        for _, s in ipairs(externalSprites) do
            rest[s] = (rest[s] or 0) + 1
        end
    end

    local assign = {}
    -- 余量为奇数的图案：必须补奇数张，先各补 1 张
    for s, n in pairs(rest) do
        if n % 2 ~= 0 and #assign < slots then assign[#assign + 1] = s end
    end
    -- 剩余名额成对补齐（保证该图案全局总数仍为偶数）
    while #assign + 2 <= slots do
        local s = self:NextRand(themeSpriteCount)
        assign[#assign + 1] = s
        assign[#assign + 1] = s
    end
    -- 兜底：余量奇偶性无法满足时（例如余量里奇数图案比新层张数还多），随机补满
    while #assign < slots do assign[#assign + 1] = self:NextRand(themeSpriteCount) end

    self:ShuffleTable(assign)
    for i, id in ipairs(ids) do
        local t = self.tiles[id]
        t.spriteId = assign[i]
        t.groupId = 0
        self:SyncCategory(t)
    end
    self:RecalcAfterRemoval()
    return slots
end

function MahjongBoard:GetTileCount() return #self.tileOrder end

--- 随机把最高层的一张牌替换成指定种类的特殊牌
-- 只在「还没具备该特殊属性」的牌里随机挑，这样每次点击都必然产生可见变化；
-- 若最高层已全部是该属性，则返回 nil（调用方据此提示「已无可替换的牌」）
-- 注意：暗牌只改牌背显示，不影响可解性；星牌自成一类且只和星牌配对，
--       单张替换会让星牌成单、原图案缺一张（Debug 工具不保证可解，正式生成需成对给星牌）；
--       任意牌可与任何牌配对，单张替换不会造成配对缺口
-- kind 支持 "category_wild:<分类>" 复合形式，也可传 "category_wild" + category 参数
-- 返回被替换的牌 id；无候选返回 nil
function MahjongBoard:ReplaceRandomTopTile(kind, category)
    local top = self:GetTopLayer()
    if top == nil then return nil end
    local ids = {}
    for _, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        -- 只有「还没具备该特殊属性」的牌才算候选（已具备的替换了也看不出变化）
        if t and t.layer == top and not self:HasSpecialKind(t, kind) then
            ids[#ids + 1] = id
        end
    end
    if #ids == 0 then return nil end
    local pick = ids[self:NextRand(#ids)]
    if not self:ApplySpecialKind(pick, kind, category) then return nil end
    self:RecalcAfterRemoval()
    return pick
end

-- 单张牌被点入牌槽后：重算遮挡缓存与可行配对
function MahjongBoard:RecalcAfterRemoval()
    for _, id in ipairs(self.tileOrder) do self:CacheRawBlockers(self.tiles[id]) end
    self:CalcPossibleMatches()
end

-- 仅重排剩余普通牌的图案（保留每张图案数量；牌槽中的部分牌不受影响）
-- 特殊牌不消耗图案：特殊牌的位置与标记都不动，只重排普通牌的 spriteId
-- prioritySprites：牌槽中已有图案，优先放到当前可选牌位置，保证可继续配到
function MahjongBoard:ShuffleRemaining(prioritySprites)
    local count = #self.tileOrder
    if count == 0 then return end
    -- 普通牌在 tileOrder 中的下标（特殊牌不参与重排）
    local normalIdx = {}
    for i, id in ipairs(self.tileOrder) do
        local t = self.tiles[id]
        if not MahjongBoard.IsSpecialTile(t) then normalIdx[#normalIdx + 1] = i end
    end
    local n = #normalIdx
    if n == 0 then return end
    local sprites = {}
    for i = 1, n do
        sprites[i] = self.tiles[self.tileOrder[normalIdx[i]]].spriteId
    end
    self:ShuffleTable(sprites)

    -- 把牌槽里已有图案优先换到当前可选牌上
    -- 暗牌排在明牌之后：玩家看不见暗牌图案，优先把可配的牌放到看得见的位置
    -- 特殊牌不能靠重排 spriteId 改善（牌面与图案无关），直接跳过
    if prioritySprites and #prioritySprites > 0 then
        local idxOf = {}
        for i = 1, n do idxOf[self.tileOrder[normalIdx[i]]] = i end
        local free = {}
        for _, t in ipairs(self:GetRevealedFreeTiles()) do
            if not MahjongBoard.IsSpecialTile(t) then free[#free + 1] = t end
        end
        for _, t in ipairs(self:GetFreeTiles()) do
            if t.faceDown and not MahjongBoard.IsSpecialTile(t) then free[#free + 1] = t end
        end
        local usedPos = {}
        for _, rec in ipairs(prioritySprites) do
            if not MahjongBoard.IsSpecialTile(rec) then
                local fi = nil
                for i, sid in ipairs(sprites) do
                    if sid == rec.spriteId then fi = i; break end
                end
                if fi then
                    for _, ft in ipairs(free) do
                        local pos = idxOf[ft.id]
                        if pos and not usedPos[pos] then
                            if pos ~= fi then
                                sprites[fi], sprites[pos] = sprites[pos], sprites[fi]
                            end
                            usedPos[pos] = true
                            break
                        end
                    end
                end
            end
        end
    end

    for i = 1, n do
        local t = self.tiles[self.tileOrder[normalIdx[i]]]
        t.spriteId = sprites[i]
        self:SyncCategory(t)
    end
    self:RecalcAfterRemoval()
end

return MahjongBoard
