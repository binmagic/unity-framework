--[[
-- [INPUT]: 依赖 fengari (Lua 5.3) 运行环境、生成后的 PangMen_* 表、框架 BaseClass/Singleton 与 PangMenConfig/PangMenShape
-- [OUTPUT]: 无产物；断言配置表数量、派生数据、解析函数与形状算法，失败时以非零退出
-- [POS]: P1 配置层回归测试，不依赖 Unity Editor；运行：node node_modules/fengari-node-cli/src/lua-cli.js test-config.lua
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local script = arg and arg[0] or 'test-config.lua'
local dir = script:match('^(.*)[/\\]') or '.'
dir = dir:gsub('\\', '/')
local root = dir .. '/../..'
package.path = root .. '/Assets/Main/LuaScripts/?.lua;' .. root .. '/Assets/Main/DataTable/Lua/?.lua;' .. package.path

require "Framework.Common.BaseClass"
Singleton = require "Framework.Common.Singleton"
Logger = { LogWarning = function(msg) print('WARN ' .. msg) end }

TableName = {
    PangMen_Item = "PangMen_item",
    PangMen_Building = "PangMen_building",
    PangMen_Monster = "PangMen_monster",
    PangMen_Skill = "PangMen_skill",
    PangMen_Player = "PangMen_player",
    PangMen_Const = "PangMen_const",
    PangMen_Level = "PangMen_level",
    PangMen_Realm = "PangMen_realm",
    PangMen_Job = "PangMen_job",
    PangMen_Shop = "PangMen_shop",
    PangMen_Merge = "PangMen_merge",
    PangMen_Bag = "PangMen_bag",
    PangMen_Plot = "PangMen_plot",
    PangMen_Dungeon = "PangMen_dungeon",
    PangMen_Resource = "PangMen_resource",
}

local stub = {}
function stub:getTable(name) return require("LuaDatatable." .. name) end
LocalController = {}
function LocalController:instance() return stub end

local PangMenConfig = require "Game.PangMen.Config.PangMenConfig"
local PangMenShape = require "Game.PangMen.DataCenter.PangMenShape"
local cfg = PangMenConfig:GetInstance()

local pass, fail = 0, 0
local function check(cond, name)
    if cond then
        pass = pass + 1
    else
        fail = fail + 1
        print('FAIL ' .. name)
    end
end

local function deepEqual(a, b)
    if a == b then return true end
    if type(a) ~= type(b) or type(a) ~= 'table' then return false end
    for k, v in pairs(a) do
        if not deepEqual(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

local function eq(actual, expected, name)
    check(deepEqual(actual, expected), name .. ' (actual=' .. tostring(actual) .. ')')
end

-- 表数量与校验
eq(#cfg.resourceList, 141, 'resources count')
eq(#cfg.itemList, 109, 'items count')
eq(#cfg.buildingList, 88, 'buildings count')
eq(#cfg.levelList, 11, 'levels count')
eq(#cfg.monsterList, 110, 'monsters count')
eq(#cfg.skillList, 2, 'skills count')
eq(#cfg.jobList, 2, 'jobs count')
eq(#cfg.shopList, 53, 'shops count')
eq(#cfg.orphanShopRows, 0, 'orphan shops count')
eq(#cfg.treasureList, 9, 'treasures count')
eq(#cfg.materialList, 9, 'materials count')
eq(#cfg.mergeList, 36, 'merges count')
eq(#cfg.dungeonList, 9, 'dungeons count')
eq(#cfg.plotList, 59, 'plots count')
eq(#cfg.partList, 18, 'parts count')
eq(#cfg.portraitList, 20, 'portraits count')
eq(#cfg.avatarList, 2, 'avatars count')
eq(#cfg.standbyList, 2, 'standby count')
eq(#cfg.warnings, 0, 'config validation warnings')

-- 常量与访问器
eq(cfg:const('PlayerCount'), '6', 'const PlayerCount')
eq(cfg:num('PlayerCount'), 6, 'num PlayerCount')
eq(cfg:num('BagCols'), 6, 'num BagCols')
eq(cfg:const('NoSuch', 'x'), 'x', 'const default')
eq(cfg:num('NoSuch', 7), 7, 'num default')
eq(cfg:list('NoSuch'), {}, 'list default')
eq(cfg:bagCols(), 6, 'bagCols')
eq(cfg:maxBagLevel(), 10, 'maxBagLevel')

-- 资源
local res1 = cfg:resource(1)
eq(res1.icon, 'default.png', 'resource icon')
eq(res1.height, 1.8, 'resource height')
eq(res1.offsetY, 0, 'resource offsetY')
eq(res1.dirs.standby.image, 'Players/player_move_4dir8f.png', 'resource standby image')
eq(#res1.heights, 6, 'resource heights count')
eq(res1.heightRaw, '1.8,1.8,1.8,1.8,1.8,1.8', 'resource heightRaw')

-- 道具
local item = cfg:item(10001)
eq(item.name, '草蒲团', 'item name')
eq(item.category, '建筑', 'item category')
eq(item.shape.key, '1', 'item shape key')
eq(item.stackCap, 1, 'item stackCap')
eq(item.stack, false, 'item stack')
eq(item.effectKey, 'HuiFuLingLi', 'item effectKey')
eq(item.icon, 'Cushion/10001-草蒲团.png', 'item icon')
eq(item.tier, 0, 'item tier')
local material = cfg:item(60001)
eq(material.category, '灵材', 'material category')
eq(material.tier, 1, 'material tier')
eq(material.stack, true, 'material stack')
eq(material.sellLingShi, 8, 'material sellLingShi')
eq(cfg:itemIcon(10001), 'Cushion/10001-草蒲团.png', 'itemIcon')
eq(cfg:stackableOf('item', 60001), true, 'stackableOf true')
eq(cfg:stackableOf('item', 10001), false, 'stackableOf false')
eq(cfg:sellPriceOf('item', 60001), 8, 'sellPriceOf')

-- 建筑与等级链
local b = cfg:building(10001)
eq(b.name, '草蒲团', 'building name')
eq(b.baseId, 10001, 'building baseId')
eq(b.lv, 1, 'building lv')
eq(b.useType, 'HuiFuLingLi', 'building useType')
eq(b.params, { 1 }, 'building params')
eq(b.canBeBuiltDirectly, true, 'building canBeBuiltDirectly')
eq(b.priceObj, { ling = 0, shen = 0 }, 'building priceObj')
eq(b.resourcePath, 'Cushion/10001-草蒲团.png', 'building resourcePath')
local door = cfg:building(11001)
eq(door.name, '木门1', 'door name')
eq(door.useType, 'BaseHP', 'door useType')
eq(door.params, { 35 }, 'door params')
eq(door.baseId, 11001, 'door baseId')
check(#cfg:chainOf(door) > 1, 'door chain has levels')
eq(cfg:nextOf(b).id, 10002, 'nextOf')

-- 境界
eq(cfg:realm(0).name, '凡人境', 'realm 0 name')
eq(cfg:realm(1).name, '皮境', 'realm 1 name')
eq(cfg:realm(1).breakLevelId, 30001, 'realm 1 breakLevelId')
eq(cfg:realm(1).monsterId, 1001, 'realm 1 monsterId')
eq(#cfg.realmList, 9, 'realm list excludes realm 0')

-- 关卡
local level = cfg:levelDef(30001)
eq(level.level, '皮境', 'level 30001 name')
eq(level.levelId, 1, 'level 30001 levelId')
eq(level.monsterIds, { 1001 }, 'level 30001 monsterIds')
eq(level.monsters, { { id = 0, x = 0, y = 0 } }, 'level 30001 monster points')
eq(level.houses, { { id = 101, x = 4, y = 4 } }, 'level 30001 house points')
eq(level.winRewardLingShi, 100, 'level winRewardLingShi')
eq(level.loseRewardLingShi, 10, 'level loseRewardLingShi')
eq(level.winRewardItems, '', 'level winRewardItems')
eq(cfg:levelDef(40001).mode, '黄粱幻境', 'level 40001 mode')
eq(cfg:levelTitle(cfg:levelDef(40001)), '黄粱-1', 'levelTitle 黄粱')
eq(cfg:levelTitle(level), '皮境', 'levelTitle 破境')
eq(cfg:breakLevelFor(0).id, 30001, 'breakLevelFor 0')
eq(cfg:breakLevelFor(1).id, 30002, 'breakLevelFor 1')
eq(cfg:breakLevelFor(9), nil, 'breakLevelFor 9')

-- 怪物
local m = cfg:monster(1001)
eq(m.name, '心魔·褪皮', 'monster name')
eq(m.resourcePath, 'Monsters/30005_nether_wraith-8dir.png', 'monster resourcePath')
eq(m.frameCount, 8, 'monster frameCount')
eq(m.skillIds, { 101 }, 'monster skillIds')
eq(m.dirRows, { 'S', 'SW', 'W', 'NW', 'N', 'NE', 'E', 'SE' }, 'monster dirRows')
eq(cfg:monsterAt(1001, 1).id, 1001, 'monsterAt exact')
eq(cfg:monsterAt(1001, 99).id, 1010, 'monsterAt fallback highest level')

-- 技能
local skill = cfg:skill(101)
eq(skill.name, '狂暴', 'skill name')
eq(skill.skillType, 'IncreaseMonsterAttackSpeed', 'skill type')
eq(skill.params, { 2, 5 }, 'skill params')

-- 背包
local bag1 = cfg:bagLevelDef(1)
eq(bag1.rows, 4, 'bag1 rows')
eq(bag1.count, 24, 'bag1 count')
eq(bag1.upgradeTier, 1, 'bag1 upgradeTier')
eq(bag1.upgradeCount, 4, 'bag1 upgradeCount')
local up = cfg:bagUpgrade(1)
eq(up.nextLevel, 2, 'bagUpgrade nextLevel')
eq(up.tier, 1, 'bagUpgrade tier')
eq(up.count, 4, 'bagUpgrade count')
eq(#up.items, 2, 'bagUpgrade items')
eq(cfg:bagUpgrade(10), nil, 'bagUpgrade max')
eq(cfg:bagLevelDef(10).rows, 13, 'bag10 rows')

-- 职业 / 异象 / 精灵
local job1 = cfg:job(100001)
eq(job1.name, '石佛道', 'job1 name')
eq(job1.isDefault, true, 'job1 isDefault')
eq(job1.unlockLingShi, 100, 'job1 unlockLingShi')
eq(job1.idleLingShiPer5m, 1, 'job1 idleLingShiPer5m')
eq(job1.idleDaoXingPer5m, 2, 'job1 idleDaoXingPer5m')
eq(#job1.rows, 10, 'job1 rows')
eq(job1.rows[1].lvid, 0, 'job1 first row lvid')
local job2 = cfg:job(200001)
eq(job2.name, '蛊道', 'job2 name')
eq(job2.isDefault, false, 'job2 isDefault')
eq(cfg:partOf(100001, 1).partName, '皮境', 'partOf')
eq(cfg:portraitOf(100001, 0), 'Portraits/Shifo/realm_0.png', 'portraitOf')
local avatar = cfg:avatarFor(100001, 1)
eq(avatar.image, 'Players/player_move_4dir8f.png', 'avatar image')
eq(avatar.cols, 8, 'avatar cols')
eq(avatar.rows, 4, 'avatar rows')
eq(avatar.dirRowOrder, { 'S', 'N', 'W', 'E' }, 'avatar dirRowOrder')
eq(avatar.fps, 8, 'avatar fps')
eq(avatar.height, 1.8, 'avatar height')
eq(avatar.frameRows[1], { 0, 1, 2, 3, 4, 5, 6, 7 }, 'avatar frameRows')
eq(cfg:standbyFor(100001).image, 'Players/player_move_4dir8f.png', 'standbyFor')

-- 商店 / 珍宝 / 灵材
local shop = cfg:shopOf(60001)
eq(shop.name, '灵土-灰', 'shop name')
eq(shop.tab, '灵材', 'shop tab')
eq(shop.currencyType, 'both', 'shop currencyType')
eq(shop.lingShiPrice, 8, 'shop lingShiPrice')
eq(shop.adAllowed, true, 'shop adAllowed')
eq(shop.weight, 100, 'shop weight')
eq(shop.discountMin, 1, 'shop discountMin')
eq(shop.discountMax, 1, 'shop discountMax')
eq(cfg:shopOf(10001), nil, 'building is not a shop row')
local treasure = cfg:treasure(50001)
eq(treasure.name, '聚灵珠-灰', 'treasure name')
eq(treasure.effectKey, 'initialLingZhaBonus', 'treasure effectKey')
eq(treasure.effectParams, '5', 'treasure effectParams')
eq(treasure.tier, 0, 'treasure tier')
eq(#cfg:materialsOfTier(1), 1, 'materials tier 1 count')
eq(cfg:materialsOfTier(1)[1].id, 60001, 'materials tier 1 id')
eq(cfg:marketTabs(), { '灵材', '符箓', '阵法', '珍宝' }, 'marketTabs')
local profile = { treasureOwned = function(self, id) return id == 50001 and 1 or 0 end }
eq(cfg:treasureBonusOf(profile, 'initialLingZhaBonus'), 5, 'treasureBonusOf')

-- 合成 / 洞府 / 剧情
local merge = cfg:mergeRecipeOf(50001)
eq(merge.toId, 50002, 'merge toId')
eq(merge.fromCount, 2, 'merge fromCount')
eq(merge.costLingShi, 0, 'merge costLingShi')
eq(merge.costItemList, {}, 'merge costItemList')
local dungeon = cfg:dungeon(101)
eq(dungeon.name, '孤灯小洞', 'dungeon name')
eq(dungeon.rows, 5, 'dungeon rows')
eq(dungeon.cols, 6, 'dungeon cols')
eq(dungeon.grid[1], '111111', 'dungeon grid first row')
eq(#cfg.plotList, 59, 'plot list')

-- 价格与资源名
eq(cfg:resourceName('ling'), '灵渣', 'resourceName ling')
eq(cfg:resourceName('shen'), '灵香灰', 'resourceName shen')
eq(cfg:resourceName('lingShi'), '灵石', 'resourceName lingShi')
eq(cfg:resourceName('other'), '道行', 'resourceName default')
eq(cfg:priceText({ ling = 10, shen = 2 }), '灵渣 10 + 灵香灰 2', 'priceText both')
eq(cfg:priceText({}), '免费', 'priceText free')

-- 解析函数
local cost = PangMenConfig.parseCostList('90001-100|90002-2')
eq(cost.items, { { id = 90001, n = 100 }, { id = 90002, n = 2 } }, 'parseCostList string')
eq(cost.ad, false, 'parseCostList ad false')
eq(PangMenConfig.costAmount(cost, 90001), 100, 'costAmount')
eq(PangMenConfig.parseCostList('ad|90001-8').ad, true, 'parseCostList ad')
eq(PangMenConfig.parseCostList({ items = { '90001-100', '90002-2' } }).items, cost.items, 'parseCostList object items')
eq(PangMenConfig.parseCostList({ ad = 1, ['90001'] = 8 }).ad, true, 'parseCostList object ad')
eq(PangMenConfig.parsePrice('ling_10|shen_2'), { ling = 10, shen = 2 }, 'parsePrice string')
eq(PangMenConfig.parsePrice('90002-100|90003-5'), { ling = 100, shen = 5 }, 'parsePrice ids')
eq(PangMenConfig.parsePrice({ ['90002'] = 100, ['90003'] = 5 }), { ling = 100, shen = 5 }, 'parsePrice object')
eq(PangMenConfig.parsePrice('90001-100'), { ling = 0, shen = 0, [90001] = 100 }, 'parsePrice custom id')
eq(PangMenConfig.parseParams('1,4,4'), { 1, 4, 4 }, 'parseParams comma')
eq(PangMenConfig.parseParams('1|4|4'), { 1, 4, 4 }, 'parseParams pipe')
eq(PangMenConfig.parseParams({ items = { 1, 4, 4 } }), { 1, 4, 4 }, 'parseParams object')
eq(PangMenConfig.parseSpeed(''), 1, 'parseSpeed empty')
eq(PangMenConfig.parseSpeed('0'), 0, 'parseSpeed zero')
eq(PangMenConfig.parseSpeed('2.5'), 2.5, 'parseSpeed value')
eq(PangMenConfig.parseSpeed('abc'), 1, 'parseSpeed invalid')
eq(PangMenConfig.parseFrameList('0-3,5'), { 0, 1, 2, 3, 5 }, 'parseFrameList')
eq(PangMenConfig.parseFrameRows('0-3|4-7', 2), { { 0, 1, 2, 3 }, { 4, 5, 6, 7 } }, 'parseFrameRows')
eq(PangMenConfig.parseFrameRows('', 2), { false, false }, 'parseFrameRows empty')
eq(PangMenConfig.listValues('1,2|3'), { '1', '2', '3' }, 'listValues string')
eq(PangMenConfig.listValues({ items = { 1, 2 } }), { '1', '2' }, 'listValues object')
eq(PangMenConfig.numList('1.8,1.8'), { 1.8, 1.8 }, 'numList')
eq(PangMenConfig.numList('1.8|1.9'), {}, 'numList pipe is not split')
eq(PangMenConfig.toNumber(''), 0, 'toNumber empty')
eq(PangMenConfig.toNumber(nil, 5), 5, 'toNumber default')
eq(PangMenConfig.toBool('TRUE'), true, 'toBool TRUE')
eq(PangMenConfig.toBool('0'), false, 'toBool 0')
eq(PangMenConfig.normCurrency('AD'), 'ad', 'normCurrency ad')
eq(PangMenConfig.normCurrency('x'), 'spirit_stone', 'normCurrency default')
eq(PangMenConfig.dirOrderOf({ down = 0, up = 1, left = 2, right = 3 }, 4), { 'S', 'N', 'W', 'E' }, 'dirOrderOf')

-- 坐标解析
eq(cfg:parsePoints('0-0'), { { id = 0, x = 0, y = 0 } }, 'parsePoints xy')
eq(cfg:parsePoints('101-2-2', true), { { id = 101, x = 2, y = 2 } }, 'parsePoints idxy')
eq(cfg:parsePoints({ ['0'] = { 1, 2 } }), { { id = 0, x = 1, y = 2 } }, 'parsePoints object')
eq(cfg:parsePoints({ foo = { 1, 2 } }, true), {}, 'parsePoints invalid key skipped')
eq(cfg:parsePoints({ ['101#2'] = { 4, 5 } }, true), { { id = 101, x = 4, y = 5 } }, 'parsePoints duplicate house key')

-- 形状算法
eq(PangMenShape.parse('').key, '1', 'shape empty')
eq(PangMenShape.parse('11/01').key, '11/.1', 'shape parse')
eq(PangMenShape.rotate(PangMenShape.parse('11/01')).key, '.1/11', 'shape rotate')
eq(#PangMenShape.outline(PangMenShape.parse('11/11')), 5, 'shape outline')
eq(PangMenShape.centerCell(PangMenShape.parse('11/01')), { x = 1, y = 0 }, 'shape centerCell')
eq(PangMenShape.parse('###/###').key, '111/111', 'shape chars')

print(string.format('PASS %d, FAIL %d', pass, fail))
if fail > 0 then error('PangMenConfig tests failed') end
