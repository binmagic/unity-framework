--[[
-- 麻将资源加载桥接（多主题 + 窗口内 UI 棋盘版）
-- 职责：集中管理麻将美术资源路径（主题牌面 sprite / 格子底纹），
--       通过框架 UIImage:LoadSprite(path) 的 VEngine 路径加载供 MahjongView 渲染层调用。
--
-- 设计要点：
-- - 牌面 sprite 路径表与原项目 ClassicTheme_Sprites / SimpleTheme_Sprites 的 simpleSprites
--   顺序一一对应（下标即 MahjongBoard 的 tile.spriteId），两套主题可无缝互换。
-- - 所有 sprite 均位于 Assets/_Art_Mahjong/，符合美术资源目录规范。
--]]
local MahjongAssets = {}

-- 格子底纹（原 GridCell.prefab 的 SpriteRenderer 所用图，改为 UI Image 直接加载）
local CELL_SPRITE = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/GridCell/Cell-2.png"

-- 玩家头像（对应原 AvatarsHolder 中的 8 个头像）
local AVATAR_SPRITES = {
    "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Avatar Princess.png",
    "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Avatar Prince.png",
    "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Avatar Geisha.png",
    "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Avatar Panda.png",
    "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Avatar Monkey.png",
    "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Avatar Pig.png",
    "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Avatar Sage.png",
    "Assets/_Art_Mahjong/Sprites/Pop Ups/PNG/Avatar Turtle.png",
}

-- 34 张经典牌面 sprite（顺序 = spriteId，与 ClassicTheme_Sprites.asset simpleSprites 一致）
local CLASSIC_SPRITES = {
    [1] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Bamboo 1.png",
    [2] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Bamboo 2.png",
    [3] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Bamboo 3.png",
    [4] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Bamboo 4.png",
    [5] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Bamboo 5.png",
    [6] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Bamboo 6.png",
    [7] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Bamboo 7.png",
    [8] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Bamboo 8.png",
    [9] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Bamboo 9.png",
    [10] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Dots 1.png",
    [11] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Dots 2.png",
    [12] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Dots 3.png",
    [13] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Dots 4.png",
    [14] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Dots 5.png",
    [15] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Dots 6.png",
    [16] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Dots 7.png",
    [17] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Dots 8.png",
    [18] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Dots 9.png",
    [19] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic East.png",
    [20] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Green.png",
    [21] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic North.png",
    [22] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Red.png",
    [23] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic South.png",
    [24] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Symbol 1.png",
    [25] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Symbol 2.png",
    [26] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Symbol 3.png",
    [27] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Symbol 4.png",
    [28] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Symbol 5.png",
    [29] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Symbol 6.png",
    [30] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Symbol 7.png",
    [31] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Symbol 8.png",
    [32] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic Symbol 9.png",
    [33] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic West.png",
    [34] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesClassic/Tile Classic White.png",
}

-- 34 张简约牌面 sprite（顺序 = spriteId，与 SimpleTheme_Sprites.asset simpleSprites 一致）
local SIMPLE_SPRITES = {
    [1] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Bamboo 1.png",
    [2] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Bamboo 2.png",
    [3] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Bamboo 3.png",
    [4] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Bamboo 4.png",
    [5] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Bamboo 5.png",
    [6] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Bamboo 6.png",
    [7] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Bamboo 7.png",
    [8] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Bamboo 8.png",
    [9] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Bamboo 9.png",
    [10] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Dots 1.png",
    [11] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Dots 2.png",
    [12] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Dots 3.png",
    [13] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Dots 4.png",
    [14] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Dots 5.png",
    [15] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Dots 6.png",
    [16] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Dots 7.png",
    [17] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Dots 8.png",
    [18] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Dots 9.png",
    [19] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple East.png",
    [20] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Green.png",
    [21] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple North.png",
    [22] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Red.png",
    [23] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple South.png",
    [24] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Symbol  1.png",
    [25] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Symbol  2.png",
    [26] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Symbol  3.png",
    [27] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Symbol  4.png",
    [28] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Symbol  5.png",
    [29] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Symbol  6.png",
    [30] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Symbol  7.png",
    [31] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Symbol  8.png",
    [32] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple Symbol  9.png",
    [33] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple West.png",
    [34] = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/MahjongTilesSimple/Tile Simple White.png",
}

local THEMES = {
    { name = "Classic", sprites = CLASSIC_SPRITES },
    { name = "Simple",  sprites = SIMPLE_SPRITES },
}

local currentThemeIndex = 0
local function CurrentSprites()
    local idx = currentThemeIndex + 1
    if idx < 1 or idx > #THEMES then idx = 1 end
    return THEMES[idx].sprites
end

function MahjongAssets.SetThemeIndex(idx)
    idx = tonumber(idx) or 0
    if idx < 0 then idx = 0 end
    if idx >= #THEMES then idx = #THEMES - 1 end
    currentThemeIndex = idx
end

function MahjongAssets.GetThemeIndex() return currentThemeIndex end
function MahjongAssets.GetThemeCount() return #THEMES end
function MahjongAssets.GetThemeName(idx)
    local t = THEMES[(idx or currentThemeIndex) + 1]
    return t and t.name or "Classic"
end
function MahjongAssets.GetThemes()
    local out = {}
    for i, t in ipairs(THEMES) do
        out[i] = { index = i - 1, name = t.name, sprite = t.sprites[1] }
    end
    return out
end

function MahjongAssets.GetSpritePath(spriteId)
    return CurrentSprites()[spriteId]
end

function MahjongAssets.GetSpriteCount()
    return #CLASSIC_SPRITES
end

-- 给 UI Image 加载牌面（走框架 VEngine，Editor 下 simulation 直接读 Assets 路径，打包走 AB）
function MahjongAssets.LoadTileSprite(uiImage, spriteId)
    local path = CurrentSprites()[spriteId]
    if not path then
        Logger.LogError("[MahjongAssets] 无效 spriteId: " .. tostring(spriteId))
        return false
    end
    if uiImage then uiImage:LoadSprite(path) end
    return true
end

function MahjongAssets.GetCellSpritePath()
    return CELL_SPRITE
end

function MahjongAssets.GetAvatarCount() return #AVATAR_SPRITES end
function MahjongAssets.GetAvatarPath(idx)
    return AVATAR_SPRITES[(idx or 0) + 1] or AVATAR_SPRITES[1]
end

return MahjongAssets
