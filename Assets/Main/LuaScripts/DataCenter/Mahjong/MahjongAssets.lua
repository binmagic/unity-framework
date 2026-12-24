--[[
-- 麻将资源加载桥接（窗口内 UI 棋盘版）
-- 职责：集中管理麻将美术资源路径（牌面 sprite / 格子底纹），
--       通过框架 UIImage:LoadSprite(path) 的 VEngine 路径加载供 MahjongView 渲染层调用。
--
-- 设计要点：
-- - 棋盘改为窗口内 UI 节点后不再实例化 2D 场景 prefab；牌与格子均由代码动态创建，
--   sprite 走框架 UIImage:LoadSprite(_ToID(path))，与 lianlian 的 LianLianTileItem 同一范式。
-- - 零新增 C# 桥接组件：UnityEngine.UI.Image:LoadSprite 已在框架侧扩展并暴露。
-- - 牌面 sprite 路径表与 ClassicTheme_Sprites.asset 的 simpleSprites 顺序一一对应
--   （下标即 MahjongBoard 的 tile.spriteId），换肤/换主题只需替换此表。
-- - 所有 sprite 均位于 Assets/_Art_Mahjong/，符合美术资源目录规范。
--]]
local MahjongAssets = {}

-- 格子底纹（原 GridCell.prefab 的 SpriteRenderer 所用图，改为 UI Image 直接加载）
local CELL_SPRITE = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/GridCell/Cell-2.png"

-- 34 张经典牌面 sprite（顺序 = spriteId，与 ClassicTheme_Sprites.asset simpleSprites 一致）
local THEME_SPRITES = {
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

-- spriteId -> 资源路径（themeSpriteCount 驱动的取模在 MahjongBoard:FillSprites 里完成）
function MahjongAssets.GetSpritePath(spriteId)
    return THEME_SPRITES[spriteId]
end

function MahjongAssets.GetSpriteCount()
    return #THEME_SPRITES
end

-- 给 UI Image 加载牌面（走框架 VEngine，Editor 下 simulation 直接读 Assets 路径，打包走 AB）
function MahjongAssets.LoadTileSprite(uiImage, spriteId)
    local path = THEME_SPRITES[spriteId]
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

return MahjongAssets
