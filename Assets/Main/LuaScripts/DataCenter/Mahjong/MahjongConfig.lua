--[[
-- 麻将配表读取层（对齐项目 DataTable 规范）
-- 数据链路：Assets/Resources/DataTables/mahjong_*.xlsx
--          → Tools/xlsx2json 导出
--          → Assets/Main/DataTable/Lua/LuaDatatable/mahjong_*.lua
--          → 本层通过 LocalController 读取
--
-- 约定：
--   1. 运行时只走 LocalController，不自行 require 表文件、不拼路径。
--   2. 所有取值都设计缺表 / 缺行 / 缺字段兜底默认值，配表缺失不会崩溃。
--   3. 表数据按只读处理；需要可变结构或高频读取时，在本层一次性复制成业务自己的索引缓存。
--   4. 关卡牌位数据（cells）来自 mahjong_level_cell 的复合 #string 字段，运行时用 StringUtil 解析。
--]]
local MahjongConfig = {}

local T_LEVEL = "mahjong_level"
local T_LEVEL_CELL = "mahjong_level_cell"
local T_SPRITE = "mahjong_sprite"
local T_ACHIEVEMENT = "mahjong_achievement"
local T_CONFIG = "mahjong_config"

local function LC()
    return LocalController:instance()
end

--[[ 安全取表：LocalController:getLine 在缺表时会直接报错，故统一先探测 ]]
local function getTableSafe(name)
    local lc = LC()
    local ok, t = pcall(function() return lc:getTable(name) end)
    if not ok or type(t) ~= "table" then return nil end
    return t
end

local function rowExists(t, id)
    if not t or type(t.data) ~= "table" then return false end
    if t.data[id] ~= nil then return true end
    local n = tonumber(id)
    return n ~= nil and t.data[n] ~= nil
end

local function getNum(name, id, field, default)
    return LC():getIntValue(name, id, field, default)
end

--[[ ============ 数值常量（mahjong_config） ============ ]]
local configCache = nil
local function ensureConfig()
    if configCache then return configCache end
    configCache = {}
    local lc = LC()
    local ok = pcall(function()
        lc:visitTable(T_CONFIG, function(_, line)
            local key = line:getStrValue("key")
            if key and key ~= "" then
                configCache[key] = line:getIntValue("value")
            end
        end)
    end)
    if not ok then
        Logger.LogError("[MahjongConfig] 读取 mahjong_config 失败，数值常量回退到代码默认值")
    end
    return configCache
end

--- 读取数值常量；表或键缺失时返回 default
function MahjongConfig.GetNumber(key, default)
    local v = ensureConfig()[key]
    if v == nil then return default end
    return v
end

--[[ ============ 关卡主表（mahjong_level） ============ ]]
--- 读取关卡主表字段；关卡不存在返回 nil
function MahjongConfig.GetLevel(levelId)
    local id = tonumber(levelId)
    if id == nil then return nil end
    if not rowExists(getTableSafe(T_LEVEL), id) then return nil end
    return {
        vertSize = getNum(T_LEVEL, id, "vert_size", 0),
        horSize = getNum(T_LEVEL, id, "hor_size", 0),
        distX = getNum(T_LEVEL, id, "dist_x", 0),
        distY = getNum(T_LEVEL, id, "dist_y", 0),
        scale = getNum(T_LEVEL, id, "scale", 1),
        backGround = getNum(T_LEVEL, id, "back_ground", 0),
        fillType = getNum(T_LEVEL, id, "fill_type", 2),
    }
end

--- 关卡主表条目数
function MahjongConfig.GetLevelCount()
    local t = getTableSafe(T_LEVEL)
    if not t or type(t.data) ~= "table" then return 0 end
    local n = 0
    for _ in pairs(t.data) do n = n + 1 end
    return n
end

--[[ ============ 关卡牌位表（mahjong_level_cell） ============ ]]
-- cells 是复合 #string 字段，分隔符层级固定（规范 3.6.1）：
--   第 1 级（最外）|  ：组分隔，切成若干 cell
--   第 2 级（中间）;  ：把一个 cell 切成 row;col;layers
--   第 3 级（最内）,  ：把 layers 切成多个层号
-- 解析必须走 StringUtil，禁止手写 gsub / find 切分（规范 3.6.3）。
local SEP_CELL = "|"
local SEP_FIELD = ";"
local SEP_LAYER = ","

--- 读取关卡牌位；返回 Board 可直接消费的 { {row, col, {layer...}}, ... }
--- row / col / layer 均为 0-based（Board 内部统一 +1）；关卡不存在返回 nil
function MahjongConfig.GetLevelCells(levelId)
    local id = tonumber(levelId)
    if id == nil then return nil end
    if not rowExists(getTableSafe(T_LEVEL_CELL), id) then return nil end

    local raw = LC():getStrValue(T_LEVEL_CELL, id, "cells", "")
    -- 先判空再解析：string.split 对 nil 会断言失败，空串返回空表
    if raw == nil or raw == "" then return {} end

    local out = {}
    -- 第 1 级：按 | 切成若干 cell
    local cellList = string.split(raw, SEP_CELL)
    if cellList == nil then return {} end

    for _, cellStr in ipairs(cellList) do
        if cellStr ~= nil and cellStr ~= "" then
            -- 第 2 级：按 ; 切成 row;col;layers
            local fields = string.split(cellStr, SEP_FIELD)
            -- 判长度再取下标，避免越界取到 nil
            if fields ~= nil and #fields >= 3 then
                local row = tonumber(fields[1])
                local col = tonumber(fields[2])
                local layerStr = fields[3]
                if row ~= nil and col ~= nil then
                    local layers = {}
                    -- 第 3 级：按 , 切成层号
                    if layerStr ~= nil and layerStr ~= "" then
                        local parsed = string.string2array_i(layerStr, SEP_LAYER)
                        if parsed ~= nil then
                            -- StringUtil 返回值可能被共享或缓存，复制成业务自己的数据
                            for i = 1, #parsed do
                                layers[i] = parsed[i]
                            end
                        end
                    end
                    if #layers > 0 then
                        out[#out + 1] = { row, col, layers }
                    end
                end
            end
        end
    end
    return out
end

--- 牌位表是否存在该关卡（用于 HasLevel 判断）
function MahjongConfig.HasLevelCells(levelId)
    return rowExists(getTableSafe(T_LEVEL_CELL), tonumber(levelId))
end

--[[ ============ 美术资源表（mahjong_sprite） ============ ]]
-- 分类显示名（麻将默认四类；换「动物」主题时可在配表填家禽/鸟/鱼，未登记分类原样显示）
local CATEGORY_NAMES = {
    bamboo = "条",
    dots = "筒",
    symbol = "万",
    honor = "字",
}
local CATEGORY_ORDER = { "bamboo", "dots", "symbol", "honor" }

local spriteCache = nil
local function ensureSprites()
    if spriteCache then return spriteCache end
    spriteCache = {
        themes = {},        -- 主题列表，按表主键升序（classic=0, simple=1）
        themeByName = {},
        avatars = {},       -- [spriteId] = path
        avatarCount = 0,
        cell = nil,
        back = nil,         -- 暗牌牌背（kind=back），缺表时回退到 Empty 占位图
        star = nil,         -- 星牌牌面（kind=star，整张替换牌面），缺表时返回 nil，渲染层回退普通图案
        wild = nil,         -- 任意牌牌面（kind=wild，整张替换牌面），缺表时走内置回退图
        categoryWild = {},  -- [category] = 分类万能牌牌面路径（kind=category_wild）
        categorySet = {},   -- [category] = true
    }
    local lc = LC()
    local ok = pcall(function()
        lc:visitTable(T_SPRITE, function(id, line)
            local kind = line:getStrValue("kind")
            local theme = line:getStrValue("theme")
            local sid = line:getIntValue("sprite_id")
            local path = line:getStrValue("path")
            local category = line:getStrValue("category")
            if kind == "tile" then
                local e = spriteCache.themeByName[theme]
                if not e then
                    e = { name = theme, minId = id, sprites = {}, categories = {}, count = 0 }
                    spriteCache.themeByName[theme] = e
                    spriteCache.themes[#spriteCache.themes + 1] = e
                end
                if id < e.minId then e.minId = id end
                e.sprites[sid] = path
                e.categories[sid] = category
                if category and category ~= "" then spriteCache.categorySet[category] = true end
                e.count = e.count + 1
            elseif kind == "avatar" then
                spriteCache.avatars[sid] = path
                if sid > spriteCache.avatarCount then spriteCache.avatarCount = sid end
            elseif kind == "cell" then
                spriteCache.cell = path
            elseif kind == "back" then
                spriteCache.back = path
            elseif kind == "star" then
                spriteCache.star = path
            elseif kind == "wild" then
                spriteCache.wild = path
            elseif kind == "category_wild" and category and category ~= "" then
                spriteCache.categoryWild[category] = path
                spriteCache.categorySet[category] = true
            end
        end)
    end)
    if not ok then
        Logger.LogError("[MahjongConfig] 读取 mahjong_sprite 失败，牌面资源不可用")
    end
    -- 主题顺序以表主键为准，保证 classic(10000+) 排在 simple(20000+) 之前
    table.sort(spriteCache.themes, function(a, b) return a.minId < b.minId end)
    return spriteCache
end

local function themeAt(idx)
    local c = ensureSprites()
    local i = (tonumber(idx) or 0) + 1
    if i < 1 or i > #c.themes then i = 1 end
    return c.themes[i]
end

function MahjongConfig.GetThemeCount()
    return #ensureSprites().themes
end

function MahjongConfig.GetThemeName(idx)
    local t = themeAt(idx)
    return t and t.name or ""
end

--- 主题列表：{ {index=, name=, sprite=} }，index 为 0-based
function MahjongConfig.GetThemes()
    local out = {}
    local c = ensureSprites()
    for i, t in ipairs(c.themes) do
        out[i] = { index = i - 1, name = t.name, sprite = t.sprites[1] }
    end
    return out
end

function MahjongConfig.GetSpriteCount(themeIdx)
    local t = themeAt(themeIdx)
    return t and t.count or 0
end

function MahjongConfig.GetSpritePath(themeIdx, spriteId)
    local t = themeAt(themeIdx)
    if not t then return nil end
    return t.sprites[spriteId]
end

--[[ ============ 牌面分类（配表 category 列） ============ ]]

--- 当前主题的 [spriteId] = category 映射，供 MahjongBoard:SetCategoryMap 注入
function MahjongConfig.GetCategoryMap(themeIdx)
    local t = themeAt(themeIdx)
    if not t then return {} end
    return t.categories or {}
end

--- 当前主题某图案的分类；无配表时返回 nil
function MahjongConfig.GetTileCategory(themeIdx, spriteId)
    local t = themeAt(themeIdx)
    if not t then return nil end
    return t.categories and t.categories[spriteId] or nil
end

--- 全部分类列表：{ {key="bamboo", name="条"}, ... }，顺序稳定
function MahjongConfig.GetCategories()
    local c = ensureSprites()
    local out, seen = {}, {}
    for _, key in ipairs(CATEGORY_ORDER) do
        if c.categorySet[key] then
            out[#out + 1] = { key = key, name = MahjongConfig.GetCategoryName(key) }
            seen[key] = true
        end
    end
    local extra = {}
    for key in pairs(c.categorySet) do
        if not seen[key] then extra[#extra + 1] = key end
    end
    table.sort(extra)
    for _, key in ipairs(extra) do
        out[#out + 1] = { key = key, name = MahjongConfig.GetCategoryName(key) }
    end
    return out
end

--- 分类的中文显示名；未登记分类原样返回
function MahjongConfig.GetCategoryName(key)
    return CATEGORY_NAMES[key] or tostring(key)
end

function MahjongConfig.GetAvatarCount()
    return ensureSprites().avatarCount
end

function MahjongConfig.GetAvatarPath(idx)
    local c = ensureSprites()
    return c.avatars[(tonumber(idx) or 0) + 1] or c.avatars[1]
end

function MahjongConfig.GetCellSpritePath()
    return ensureSprites().cell
end

--[[ ============ 暗牌牌背 ============ ]]
-- 牌背图：优先读 mahjong_sprite 中 kind=back 的记录；
-- 缺表 / 缺行时回退到工程内已有的 Empty 占位图（美术补图后只需在表里加一行 kind=back）。
local BACK_FALLBACK = {
    classic = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/TileEmpty/Tile Classic Empty.png",
    simple  = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/TileEmpty/Tile Simple Empty.png",
}
local BACK_FALLBACK_DEFAULT = BACK_FALLBACK.classic

--- 牌背资源路径；永远返回非空路径（缺表时回退占位图）
function MahjongConfig.GetBackSpritePath(themeIdx)
    local c = ensureSprites()
    if c.back and c.back ~= "" then return c.back end
    local t = themeAt(themeIdx)
    local name = t and t.name or nil
    return BACK_FALLBACK[name] or BACK_FALLBACK_DEFAULT
end

--[[ ============ 星牌牌面 ============ ]]
-- 星牌图：读 mahjong_sprite 中 kind=star 的记录（整张星牌面，与暗牌牌背同理）。
-- 缺表 / 缺行时返回 nil —— 渲染层回退到普通牌图案，不会报错。
function MahjongConfig.GetStarSpritePath()
    local c = ensureSprites()
    if c.star and c.star ~= "" then return c.star end
    return nil
end

--[[ ============ 任意牌牌面 ============ ]]
-- 任意牌图：优先读 mahjong_sprite 中 kind=wild 的记录；
-- 缺表 / 缺行时回退到工程内已有的 WildBadge.png（美术换图时只需在表里加一行 kind=wild）。
local WILD_FALLBACK = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/Special/WildBadge.png"

--- 任意牌资源路径；永远返回非空路径（缺表时回退内置图）
function MahjongConfig.GetWildSpritePath()
    local c = ensureSprites()
    if c.wild and c.wild ~= "" then return c.wild end
    return WILD_FALLBACK
end

--[[ ============ 分类万能牌牌面 ============ ]]
-- 按分类读 mahjong_sprite 中 kind=category_wild 且 category 匹配的行；
-- 缺表时回退到工程内已有的四类专属牌面，再兜底到通用任意牌图。
local CATEGORY_WILD_FALLBACK = {
    bamboo = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/Special/CategoryWildBamboo.png",
    dots   = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/Special/CategoryWildDots.png",
    symbol = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/Special/CategoryWildSymbol.png",
    honor  = "Assets/_Art_Mahjong/Sprites/Game Screen/PNG/Special/CategoryWildHonor.png",
}

--- 分类万能牌资源路径；永远返回非空路径
function MahjongConfig.GetCategoryWildSpritePath(category)
    local c = ensureSprites()
    local path = category and c.categoryWild[category] or nil
    if path and path ~= "" then return path end
    local fb = category and CATEGORY_WILD_FALLBACK[category] or nil
    if fb and fb ~= "" then return fb end
    return MahjongConfig.GetWildSpritePath()
end

--[[ ============ 成就定义表（mahjong_achievement） ============ ]]
local achievementCache = nil
--- 成就定义列表，按表主键升序；每项 {id, key, title, target, event, spriteId, iconPath}
function MahjongConfig.GetAchievements()
    if achievementCache then return achievementCache end
    local list = {}
    local lc = LC()
    local ok = pcall(function()
        lc:visitTable(T_ACHIEVEMENT, function(id, line)
            local key = line:getStrValue("key")
            if key and key ~= "" then
                list[#list + 1] = {
                    id = id,
                    key = key,
                    title = line:getStrValue("title"),
                    target = line:getIntValue("target"),
                    event = line:getStrValue("event"),
                    spriteId = line:getIntValue("sprite_id"),
                    iconPath = line:getStrValue("icon_path"),
                }
            end
        end)
    end)
    if not ok then
        Logger.LogError("[MahjongConfig] 读取 mahjong_achievement 失败")
    end
    -- visitTable 用 pairs，遍历顺序不稳定；需要稳定顺序时先收集主键再排序
    table.sort(list, function(a, b) return a.id < b.id end)
    achievementCache = list
    return achievementCache
end

return MahjongConfig
