--[[
-- 麻将资源加载桥接（多主题 + 窗口内 UI 棋盘版）
-- 职责：集中管理麻将美术资源路径（主题牌面 sprite / 格子底纹 / 头像），
--       通过框架 UIImage:LoadSprite(path) 的 VEngine 路径加载供 MahjongView 渲染层调用。
--
-- 数据来源：DataCenter.Mahjong.MahjongConfig（读 mahjong_sprite 配表）。
-- 表中 kind=tile 的记录按 theme 分组，theme 顺序以表主键升序为准（classic=0, simple=1），
-- 每组内 sprite_id 即运行时 tile.spriteId，两套主题可无缝互换。
-- 所有 sprite 均位于 Assets/_Art_Mahjong/，符合美术资源目录规范。
--]]
local Config = require "DataCenter.Mahjong.MahjongConfig"

local MahjongAssets = {}

local currentThemeIndex = 0

function MahjongAssets.SetThemeIndex(idx)
    idx = tonumber(idx) or 0
    if idx < 0 then idx = 0 end
    local count = Config.GetThemeCount()
    if count > 0 and idx >= count then idx = count - 1 end
    currentThemeIndex = idx
end

function MahjongAssets.GetThemeIndex() return currentThemeIndex end
function MahjongAssets.GetThemeCount() return Config.GetThemeCount() end
function MahjongAssets.GetThemeName(idx)
    return Config.GetThemeName(idx == nil and currentThemeIndex or idx)
end
function MahjongAssets.GetThemes() return Config.GetThemes() end

function MahjongAssets.GetSpritePath(spriteId)
    return Config.GetSpritePath(currentThemeIndex, spriteId)
end

function MahjongAssets.GetSpriteCount()
    return Config.GetSpriteCount(currentThemeIndex)
end

-- 给 UI Image 加载牌面（走框架 VEngine，Editor 下 simulation 直接读 Assets 路径，打包走 AB）
function MahjongAssets.LoadTileSprite(uiImage, spriteId)
    local path = Config.GetSpritePath(currentThemeIndex, spriteId)
    if not path or path == "" then
        Logger.LogError("[MahjongAssets] 无效 spriteId: " .. tostring(spriteId))
        return false
    end
    if uiImage then uiImage:LoadSprite(path) end
    return true
end

function MahjongAssets.GetCellSpritePath()
    return Config.GetCellSpritePath()
end

--- 暗牌牌背路径（缺表时回退到 Empty 占位图）
function MahjongAssets.GetBackSpritePath()
    return Config.GetBackSpritePath(currentThemeIndex)
end

--- 给 UI Image 加载暗牌牌背
function MahjongAssets.LoadBackSprite(uiImage)
    local path = Config.GetBackSpritePath(currentThemeIndex)
    if not path or path == "" then
        Logger.LogError("[MahjongAssets] 牌背资源缺失")
        return false
    end
    if uiImage then uiImage:LoadSprite(path) end
    return true
end

--- 星牌牌面路径（无资源时返回 nil，渲染层回退普通牌图案）
function MahjongAssets.GetStarSpritePath()
    return Config.GetStarSpritePath()
end

--- 给 UI Image 加载星牌牌面；无资源时返回 false（调用方据此回退普通牌图案）
function MahjongAssets.LoadStarSprite(uiImage)
    local path = Config.GetStarSpritePath()
    if not path or path == "" then return false end
    if uiImage then uiImage:LoadSprite(path) end
    return true
end

--- 任意牌牌面路径（无配表行时回退内置任意牌图）
function MahjongAssets.GetWildSpritePath()
    return Config.GetWildSpritePath()
end

--- 给 UI Image 加载任意牌牌面
function MahjongAssets.LoadWildSprite(uiImage)
    local path = Config.GetWildSpritePath()
    if not path or path == "" then return false end
    if uiImage then uiImage:LoadSprite(path) end
    return true
end

--- 分类列表（供 Debug 下拉等使用）：{ {key, name}, ... }
function MahjongAssets.GetCategories()
    return Config.GetCategories()
end

function MahjongAssets.GetCategoryName(key)
    return Config.GetCategoryName(key)
end

--- 分类万能牌牌面路径（按分类取专属图，缺图回退通用任意牌图）
function MahjongAssets.GetCategoryWildSpritePath(category)
    return Config.GetCategoryWildSpritePath(category)
end

--- 给 UI Image 加载分类万能牌牌面
function MahjongAssets.LoadCategoryWildSprite(uiImage, category)
    local path = Config.GetCategoryWildSpritePath(category)
    if not path or path == "" then return false end
    if uiImage then uiImage:LoadSprite(path) end
    return true
end

function MahjongAssets.GetAvatarCount() return Config.GetAvatarCount() end
function MahjongAssets.GetAvatarPath(idx) return Config.GetAvatarPath(idx) end

return MahjongAssets
