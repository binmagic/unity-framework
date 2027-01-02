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
local T_CHALLENGE_SHELL = "mahjong_challenge_shell"
local T_CHALLENGE_VARIANT = "mahjong_challenge_variant"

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

--- 解析复合牌位串（| 组 / ; 字段 / , 层）；严格走 StringUtil，复制结果避免共享缓存
local function ParseCellsRaw(raw)
    if raw == nil or raw == "" then return {} end
    local out = {}
    local cellList = string.split(raw, SEP_CELL)
    if cellList == nil then return {} end
    for _, cellStr in ipairs(cellList) do
        if cellStr ~= nil and cellStr ~= "" then
            local fields = string.split(cellStr, SEP_FIELD)
            if fields ~= nil and #fields >= 3 then
                local row = tonumber(fields[1])
                local col = tonumber(fields[2])
                local layerStr = fields[3]
                if row ~= nil and col ~= nil then
                    local layers = {}
                    if layerStr ~= nil and layerStr ~= "" then
                        local parsed = string.string2array_i(layerStr, SEP_LAYER)
                        if parsed ~= nil then
                            for i = 1, #parsed do layers[i] = parsed[i] end
                        end
                    end
                    if #layers > 0 then out[#out + 1] = { row, col, layers } end
                end
            end
        end
    end
    return out
end

--- 读取关卡牌位；返回 Board 可直接消费的 { {row, col, {layer...}}, ... }
--- row / col / layer 均为 0-based（Board 内部统一 +1）；关卡不存在返回 nil
function MahjongConfig.GetLevelCells(levelId)
    local id = tonumber(levelId)
    if id == nil then return nil end
    if not rowExists(getTableSafe(T_LEVEL_CELL), id) then return nil end
    local raw = LC():getStrValue(T_LEVEL_CELL, id, "cells", "")
    return ParseCellsRaw(raw)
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

--[[ ============ 挑战模式：骨架与变体表 ============ ]]
-- 只读访问表数据：按 index[field][1] 定位列，保留 bool / array / 小数原始类型；
-- 主键先收集排序，避免 visitTable 的 pairs 遍历顺序引入不确定性。
local function readField(tbl, id, field, default)
    local idx = tbl and tbl.index and tbl.index[field]
    local row = tbl and tbl.data and tbl.data[id]
    if not idx or not row then return default end
    local v = row[idx[1]]
    if v == nil then return default end
    return v
end

local challengeCache = nil
local function ensureChallenge()
    if challengeCache then return challengeCache end
    challengeCache = { shells = {}, variants = {}, variantById = {} }
    local ok = pcall(function()
        local shellT = getTableSafe(T_CHALLENGE_SHELL)
        if shellT and type(shellT.data) == "table" then
            local ids = {}
            for id in pairs(shellT.data) do ids[#ids + 1] = id end
            table.sort(ids)
            for _, id in ipairs(ids) do
                challengeCache.shells[id] = {
                    id = id,
                    name = readField(shellT, id, "name", ""),
                    vert_size = readField(shellT, id, "vert_size", 16),
                    hor_size = readField(shellT, id, "hor_size", 16),
                    scale = readField(shellT, id, "scale", 0.7),
                    cells = ParseCellsRaw(readField(shellT, id, "cells", "")),
                }
            end
        end
        local varT = getTableSafe(T_CHALLENGE_VARIANT)
        if varT and type(varT.data) == "table" then
            local ids = {}
            for id in pairs(varT.data) do ids[#ids + 1] = id end
            table.sort(ids)
            local function rf(id, f, d) return readField(varT, id, f, d) end
            for _, id in ipairs(ids) do
                local pool = rf(id, "shell_pool", {})
                if type(pool) ~= "table" then pool = {} end
                local v = {
                    id = id,
                    effective_month = tostring(rf(id, "effective_month", "")),
                    rotate_index = rf(id, "rotate_index", 0),
                    variant_id = rf(id, "variant_id", ""),
                    display_name = rf(id, "display_name", ""),
                    shell_pool = pool,
                    order_bias = rf(id, "order_bias", "spread"),
                    opening_pairs_min = rf(id, "opening_pairs_min", 4),
                    opening_pairs_max = rf(id, "opening_pairs_max", 6),
                    pm_density_min = rf(id, "pm_density_min", 0.06),
                    pm_density_max = rf(id, "pm_density_max", 0.10),
                    max_zero_match = rf(id, "max_zero_match", 3),
                    star_pairs = rf(id, "star_pairs", 1),
                    wild_pairs = rf(id, "wild_pairs", 0),
                    category_wild_pairs = rf(id, "category_wild_pairs", 0),
                    face_down_pairs = rf(id, "face_down_pairs", 0),
                    allow_hint = rf(id, "allow_hint", true) == true,
                    allow_shuffle = rf(id, "allow_shuffle", true) == true,
                    allow_undo = rf(id, "allow_undo", true) == true,
                    auto_rescue = rf(id, "auto_rescue", true) == true,
                    shuffle_limit = rf(id, "shuffle_limit", -1),
                    undo_limit = rf(id, "undo_limit", -1),
                    hint_limit = rf(id, "hint_limit", -1),
                    auto_rescue_limit = rf(id, "auto_rescue_limit", 5),
                    star_2_ratio = rf(id, "star_2_ratio", 1.55),
                    star_3_ratio = rf(id, "star_3_ratio", 2.05),
                    max_shuffle_3star = rf(id, "max_shuffle_3star", 0),
                    max_undo_3star = rf(id, "max_undo_3star", 1),
                    require_no_restart_3star = rf(id, "require_no_restart_3star", false) == true,
                }
                challengeCache.variants[#challengeCache.variants + 1] = v
                challengeCache.variantById[id] = v
            end
        end
    end)
    if not ok then
        Logger.LogError("[MahjongConfig] 读取挑战模式配表失败")
    end
    table.sort(challengeCache.variants, function(a, b)
        if a.effective_month ~= b.effective_month then return a.effective_month < b.effective_month end
        return a.rotate_index < b.rotate_index
    end)
    return challengeCache
end

--- 读取骨架（含已解析的 cells）；不存在返回 nil
function MahjongConfig.GetChallengeShell(id)
    return ensureChallenge().shells[tonumber(id)]
end

--- 全部变体行（按 effective_month、rotate_index 升序）
function MahjongConfig.GetChallengeVariants()
    return ensureChallenge().variants
end

function MahjongConfig.GetChallengeVariantById(id)
    return ensureChallenge().variantById[tonumber(id)]
end

--- 取 <= monthKey("YYYYMM") 的最大生效版本的变体轮换主键列表（有序）
function MahjongConfig.GetChallengeRotation(monthKey)
    local variants = ensureChallenge().variants
    local bestMonth, list = "", {}
    for _, v in ipairs(variants) do
        if v.effective_month ~= "" and v.effective_month <= tostring(monthKey) then
            if v.effective_month > bestMonth then bestMonth = v.effective_month; list = {} end
            if v.effective_month == bestMonth then list[#list + 1] = v.id end
        end
    end
    return list, bestMonth
end

--- 生成器所需的主题信息：图案数、[spriteId]=category、分类键数组
function MahjongConfig.GetThemeInfo(themeIdx)
    local t = themeAt(themeIdx)
    return {
        spriteCount = t and t.count or 0,
        categoryMap = (t and t.categories) or {},
        categories = MahjongConfig.GetCategories(),
    }
end

return MahjongConfig
