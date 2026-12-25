--[[
-- [INPUT]: 依赖 fengari (Lua 5.3) 运行环境、生成后的 PangMen_* 表、框架 BaseClass/Singleton，以及 PangMen 的 P2 纯逻辑模块
-- [OUTPUT]: 无产物；断言 Emitter/Time/Json/Bit/Rng/MarketRoll/Profile/StorageBag/Settlement/ReadyRoom/Map/Commands/Room/BuildingFunctions/Battle/AI/Monster/Market/Plot/Guide 的关键行为与 H5 对齐，失败时以非零退出
-- [POS]: P2 模拟层回归测试，不依赖 Unity Editor；运行：node node_modules/fengari-node-cli/src/lua-cli.js test-p2.lua
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
--]]

local script = arg and arg[0] or 'test-p2.lua'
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
local PangMenProfile = require "Game.PangMen.DataCenter.PangMenProfile"
local PangMenStorageBag = require "Game.PangMen.DataCenter.PangMenStorageBag"
local PangMenEmitter = require "Game.PangMen.DataCenter.PangMenEmitter"
local PangMenTime = require "Game.PangMen.Util.PangMenTime"
local PangMenJson = require "Game.PangMen.Util.PangMenJson"
local PangMenBit = require "Game.PangMen.Util.PangMenBit"
local PangMenRng = require "Game.PangMen.DataCenter.PangMenRng"
local PangMenMarketRoll = require "Game.PangMen.DataCenter.PangMenMarketRoll"
local PangMenSettlement = require "Game.PangMen.Simulation.PangMenSettlement"
local PangMenReadyRoom = require "Game.PangMen.Simulation.PangMenReadyRoom"
local PangMenMap = require "Game.PangMen.Simulation.PangMenMap"
local PangMenCommands = require "Game.PangMen.Simulation.PangMenCommands"
local PangMenRoom = require "Game.PangMen.Simulation.PangMenRoom"
local PangMenBuildingFunctions = require "Game.PangMen.Simulation.PangMenBuildingFunctions"
local PangMenBattle = require "Game.PangMen.Simulation.PangMenBattle"
local PangMenMonster = require "Game.PangMen.Simulation.PangMenMonster"
local PangMenAi = require "Game.PangMen.Simulation.PangMenAi"
local PangMenMarket = require "Game.PangMen.DataCenter.PangMenMarket"
local PangMenCodex = require "Game.PangMen.DataCenter.PangMenCodex"
local PangMenIdle = require "Game.PangMen.Services.PangMenIdle"
local PangMenPlot = require "Game.PangMen.Services.PangMenPlot"
local PangMenGuide = require "Game.PangMen.Services.PangMenGuide"
local PangMenFormat = require "Game.PangMen.Util.PangMenFormat"
local PangMenLobbyModel = require "UI.PangMen.Lobby.PangMenLobbyModel"
local PangMenStoryModel = require "UI.PangMen.Story.PangMenStoryModel"
local PangMenLevelsModel = require "UI.PangMen.Levels.PangMenLevelsModel"
local PangMenReadyModel = require "UI.PangMen.Ready.PangMenReadyModel"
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

local function show(v)
    if type(v) == 'table' then
        local ok, s = pcall(PangMenJson.encodeCompact, v)
        if ok then return s end
    end
    return tostring(v)
end

local function eq(actual, expected, name)
    check(deepEqual(actual, expected), name .. ' (actual=' .. show(actual) .. ')')
end

local function lootCounts(list)
    local out = {}
    for i, p in ipairs(list or {}) do
        out[i] = { kind = p.kind, id = p.id, count = p.count }
    end
    return out
end

local function near(actual, expected, eps, name)
    check(type(actual) == 'number' and math.abs(actual - expected) <= eps,
        name .. ' (actual=' .. tostring(actual) .. ', expected=' .. tostring(expected) .. ')')
end

-- ---- Emitter ----
local emitter = PangMenEmitter.New()
local calls = {}
local unsubscribe = emitter:on('x', function(v) calls[#calls + 1] = v end)
emitter:emit('x', 1)
emitter:emit('x', 2)
unsubscribe()
emitter:emit('x', 3)
eq(calls, { 1, 2 }, 'emitter on/emit/unsubscribe')

-- ---- Time ----
check(type(PangMenTime.nowMs()) == 'number' and PangMenTime.nowMs() > 0, 'time nowMs')
local time0 = os.date('*t', 0)
eq(PangMenTime.dateStr(0), string.format('%d-%d-%d', time0.year, time0.month, time0.day), 'time dateStr epoch')
local fixedTime = os.time({ year = 2026, month = 12, day = 24, hour = 12, min = 0, sec = 0 }) * 1000.0
eq(PangMenTime.dateStr(fixedTime), '2026-12-24', 'time dateStr fixed')
check(type(PangMenTime.todayStr()) == 'string' and PangMenTime.todayStr():match('^%d+%-%d+%-%d+$') ~= nil, 'time todayStr')

-- ---- Json ----
local jsonObj = { b = 2, a = { 1, 'x', true, false }, s = 'he said "hi"\n', n = -1.5, e = {} }
local jsonText = PangMenJson.encodeCompact(jsonObj)
eq(jsonText, '{"a":[1,"x",true,false],"b":2,"e":{},"n":-1.5,"s":"he said \\"hi\\"\\n"}', 'json compact/sorted keys')
eq(PangMenJson.decode(jsonText), jsonObj, 'json roundtrip')
eq(PangMenJson.encodeCompact({}), '{}', 'json empty table')
eq(PangMenJson.encodeCompact({ 1, 2, 3 }), '[1,2,3]', 'json array')
eq(PangMenJson.decode('1e3'), 1000, 'json exponent number')
local badJson, jsonErr = PangMenJson.decode('{bad}')
check(badJson == nil and jsonErr ~= nil, 'json invalid input')
check(PangMenJson.encode({ a = 1 }, true):find('\n', 1, true) ~= nil, 'json pretty')

-- ---- Bit ----
eq(PangMenBit.u32(-1), 4294967295, 'bit u32 negative')
eq(PangMenBit.u32(4294967296), 0, 'bit u32 wrap')
eq(PangMenBit.xor32(0x12345678, 0x9ABCDEF0), 2290649224, 'bit xor')
eq(PangMenBit.imul32(0xFFFFFFFF, 2), 4294967294, 'bit imul')
eq(PangMenBit.or32(0x0F0F0F0F, 0xF0F0F0F0), 4294967295, 'bit or')
eq(PangMenBit.shr32(0x80000000, 1), 0x40000000, 'bit shr')
eq(PangMenBit.add32(0xFFFFFFFF, 1), 0, 'bit add')

-- ---- Rng ----
local next1 = {
    0.62707394058816135, 0.0027357211802154779, 0.52744703995995224,
    0.98105096747167408, 0.96837789821438491,
}
local rngNext = PangMenRng.New(1)
for i = 1, 5 do
    near(rngNext:next(), next1[i], 1e-15, 'rng next seed 1 #' .. i)
end
local rngInt = PangMenRng.New(1)
eq({ rngInt:int(10), rngInt:int(10), rngInt:int(10) }, { 6, 0, 5 }, 'rng int')
local rngRange = PangMenRng.New(1)
eq({ rngRange:range(5, 10), rngRange:range(5, 10) }, { 8, 5 }, 'rng range')
local rngChance = PangMenRng.New(1)
eq({ rngChance:chance(50), rngChance:chance(50), rngChance:chance(50) }, { false, true, false }, 'rng chance')
eq(PangMenRng.New(1):shuffle({ 1, 2, 3, 4, 5 }), { 5, 3, 2, 1, 4 }, 'rng shuffle')
eq(PangMenRng.New(1):pick({ 'a', 'b', 'c' }), 'b', 'rng pick')
local rngState = PangMenRng.New(1)
rngState:next()
local savedState = rngState:state()
local rngState2 = PangMenRng.New(2)
rngState2:setState(savedState)
near(rngState2:next(), rngState:next(), 1e-15, 'rng state/setState')
local randomSeed = PangMenRng.randomSeed()
check(type(randomSeed) == 'number' and randomSeed >= 1 and randomSeed <= 4294967295, 'rng randomSeed')

-- ---- MarketRoll ----
eq(PangMenMarketRoll.seedOf('灵材', 3), 2644138815, 'marketroll seedOf 灵材 3')
eq(PangMenMarketRoll.seedOf('珍宝', 1), 3940932884, 'marketroll seedOf 珍宝 1')
eq(PangMenMarketRoll.seedOf('a', 'b'), 474195370, 'marketroll seedOf a b')
eq(PangMenMarketRoll.seedOf('灵材', 0), 1033340296, 'marketroll seedOf 灵材 0')
local rollPool = {
    { value = 'a', weight = 1 },
    { value = 'b', weight = 2 },
    { value = 'c', weight = 3 },
    { value = 'd' },
}
eq(PangMenMarketRoll.rollWeighted(rollPool, 12, PangMenRng.New(1)),
    { 'c', 'a', 'c', 'd', 'd', 'b', 'c', 'c', 'b', 'd', 'c', 'c' }, 'marketroll weighted')

-- ---- Profile / StorageBag ----
local clock = { now = 1000000 }
local storage = PangMenProfile.newMemoryStorage()
local profile = PangMenProfile.New(cfg, storage, {
    now = function() return clock.now end,
    todayStr = function() return '2026-12-24' end,
})
eq(profile.data.version, 7, 'profile default version')
eq(profile.data.settings.quality, 'high', 'profile default quality')
eq(profile:guideOn(), true, 'profile default guideOn')

profile:chooseFirstJob('100001')
eq(profile.data.storyDone, true, 'profile chooseFirstJob storyDone')
eq(profile.data.currentJob, '100001', 'profile chooseFirstJob currentJob')
eq(profile.data.jobs['100001'].unlocked, true, 'profile chooseFirstJob unlocked')
eq(profile:unlockJob('200001').ok, false, 'profile unlockJob lacks lingShi')
profile:addLingShi(1000)
eq(profile:lingShi(), 1000, 'profile addLingShi')
eq(profile:unlockJob('200001').ok, true, 'profile unlockJob ok')
eq(profile:lingShi(), 800, 'profile unlockJob cost')
eq(profile:setCurrentJob('200001').ok, true, 'profile setCurrentJob ok')
eq(profile.data.currentJob, '200001', 'profile setCurrentJob current')

eq(profile:gmAddItem(90001, 50).ok, true, 'profile gmAddItem lingShi')
eq(profile:lingShi(), 850, 'profile gmAddItem lingShi count')
eq(profile:gmAddItem('daoxing', 5).ok, true, 'profile gmAddItem daoxing')
eq(profile:daoXing(), 5, 'profile gmAddItem daoxing count')
eq(profile:gmAddItem(90002, 1).ok, false, 'profile gmAddItem in-game resource rejected')
profile:setCurrentJob('100001')

eq(profile:updateSettings({ musicOn = false, musicVolume = 0.2, quality = 'low' }).musicOn, false, 'profile updateSettings musicOn')
eq(profile:quality(), 'low', 'profile updateSettings quality')
eq(profile:lowQuality(), true, 'profile updateSettings lowQuality')
eq(PangMenProfile.normalizeSettings({ musicVolume = 2, sfxVolume = -1, quality = 'weird' }),
    { musicOn = true, musicVolume = 1, sfxOn = true, sfxVolume = 0, vibrateOn = true, quality = 'high' }, 'profile normalizeSettings')
profile:markTutorial('first')
eq(profile:tutorialDone('first'), true, 'profile markTutorial')
profile:setGuideOn(false)
eq(profile:guideOn(), false, 'profile setGuideOn')

profile:addLingShi(1000 - profile:lingShi())
profile:addToBag('shop', 11001, 3)
profile:addToBag('shop', 11002, 2)
profile:addToBag('material', 60001, 5)
profile:addToBag('material', 60002, 4)
profile:addToBag('treasure', 50001, 3)

local bag = PangMenStorageBag.New(cfg, profile)
eq(#bag.entries, 11, 'bag initial entry count')
eq(bag.cols, 6, 'bag cols')
eq(bag.rows, 4, 'bag rows level 1')
eq(bag.capacity, 24, 'bag capacity level 1')
eq(bag.lingCount, 1000, 'bag lingCount')
eq(bag:entryOf('shop:11001').key, 'shop:11001#0', 'bag entryOf without slot')
eq(bag:entryOf('currency:lingShi').locked, true, 'bag currency locked')
eq(bag:entryOf('currency:lingShi').lockedWhy, 'sell', 'bag currency lockedWhy')
eq(bag:entryOf('currency:lingShi').pos, { x = 0, y = 0, rot = 0 }, 'bag currency pos')
eq(bag:entryOf('shop:11001#0').pos, { x = 1, y = 0, rot = 0 }, 'bag shop pos')
eq(bag:entryOf('treasure:50001#0').pos, { x = 0, y = 1, rot = 0 }, 'bag treasure pos')
eq(bag:entryOf('material:60001#0').pos, { x = 3, y = 1, rot = 0 }, 'bag material 60001 pos')
eq(bag:entryOf('material:60002#0').pos, { x = 4, y = 1, rot = 0 }, 'bag material 60002 pos')

local function gridSummary(target)
    local grid = target:gridCells()
    local out = {}
    for y = 1, target.rows do
        local parts = {}
        for x = 1, target.cols do
            local cell = grid[y] and grid[y][x]
            if cell then
                parts[#parts + 1] = cell.entry.key .. (cell.anchor and '*' or '')
            else
                parts[#parts + 1] = '.'
            end
        end
        out[#out + 1] = table.concat(parts, '|')
    end
    return out
end
eq(gridSummary(bag), {
    'currency:lingShi*|shop:11001#0*|shop:11001#1*|shop:11001#2*|shop:11002#0*|shop:11002#1*',
    'treasure:50001#0*|treasure:50001#1*|treasure:50001#2*|material:60001#0*|material:60002#0*|.',
    '.|.|.|.|.|.',
    '.|.|.|.|.|.',
}, 'bag initial grid')

local arrange0 = bag:autoArrange()
eq(arrange0, { ok = true, moved = 10, failed = 0 }, 'bag autoArrange initial')
local firstEntry = nil
for _, e in ipairs(bag.entries) do
    if e.kind ~= 'currency' then firstEntry = e; break end
end
local firstSpot = bag:findSpot(firstEntry, firstEntry.key)
check(firstSpot ~= nil, 'bag findSpot self ignore')
local moved = bag:moveTo(firstEntry.key, firstSpot.x, firstSpot.y, 0)
eq(moved, { ok = true, pos = { x = 1, y = 0, rot = 0 } }, 'bag moveTo')
eq(bag:dropOn('shop:11001#0', 'material:60001#0'), { ok = true, action = 'swap' }, 'bag dropOn swap')
local previewEntry = bag:entryOf('treasure:50001#0')
local preview = bag:mergePreview(previewEntry)
eq({
    ok = preview.ok, name = preview.name, targetName = preview.targetName,
    fromCells = preview.fromCells, toCells = preview.toCells, need = preview.need,
    target = preview.target, cost = preview.cost,
}, {
    ok = true, name = '聚灵珠-灰', targetName = '聚灵珠-白',
    fromCells = 1, toCells = 1, need = 2, target = 50002, cost = 0,
}, 'bag mergePreview')
eq(bag:doMerge('treasure:50001#0', 'treasure:50001#1'),
    { ok = true, target = 50002, need = 2, anchor = { x = 3, y = 1, rot = 0 } }, 'bag doMerge')
eq(bag:sell('treasure:50001#0', 1), { ok = true, gained = 100, left = 0, discarded = false }, 'bag sell 50001')
eq(bag:sell('treasure:50002#0', 1), { ok = true, gained = 200, left = 0, discarded = false }, 'bag sell 50002')

profile:stagingAdd('shop', 11001, 2)
eq(bag:placeFromStaging({ kind = 'shop', id = 11001, count = 2 }), { ok = true, stacked = false, count = 1 }, 'bag placeFromStaging 1')
eq(bag:placeFromStaging({ kind = 'shop', id = 11001, count = 1 }), { ok = true, stacked = false, count = 1 }, 'bag placeFromStaging 2')
profile:tempBagAdd('material', 60001, 2)
eq(bag:placeFromTemp({ kind = 'material', id = 60001, count = 2 }), { ok = true, stacked = true }, 'bag placeFromTemp')

local upgrade1 = bag:upgrade()
eq({ ok = upgrade1.ok, level = upgrade1.level, before = upgrade1.before, after = upgrade1.after },
    { ok = true, level = 2, before = 24, after = 30 }, 'bag upgrade 1')
local upgrade2 = bag:upgrade()
eq({ ok = upgrade2.ok, reason = upgrade2.reason, lack = upgrade2.lack },
    { ok = false, reason = '升级材料不足：灵土-白 差 2', lack = 2 }, 'bag upgrade 2 fails')
eq(bag:autoArrange(), { ok = true, moved = 9, failed = 0 }, 'bag autoArrange final')
eq({ cols = bag.cols, rows = bag.rows, capacity = bag.capacity, lingCount = bag.lingCount, totalValue = bag:totalValue() },
    { cols = 6, rows = 5, capacity = 30, lingCount = 1300, totalValue = 64 }, 'bag final values')
eq(bag:totalValue(), 64, 'bag totalValue')
eq(PangMenStorageBag.parseItemKey('material:60001'), { kind = 'material', id = 60001 }, 'bag parseItemKey')
eq(PangMenStorageBag.itemKey('shop', 11001), 'shop:11001', 'bag itemKey')

eq(profile:bagLevel(), 2, 'profile bagLevel after upgrade')
eq(profile:bagCells(), 30, 'profile bagCells after upgrade')
eq(profile:bagCountOf('shop', 11001), 5, 'profile bagCountOf shop 11001')
eq(profile:bagCountOf('material', 60001), 4, 'profile bagCountOf material 60001')
eq(profile:bagCountOf('material', 60002), 2, 'profile bagCountOf material 60002')
eq(profile:bagCountOf('treasure', 50001), 0, 'profile bagCountOf treasure 50001')
eq(profile:bagCountOf('treasure', 50002), 0, 'profile bagCountOf treasure 50002')
eq(profile:tempBagCountOf('material', 60001), 1, 'profile tempBagCountOf')
eq(#profile:stagingList(), 0, 'profile stagingList empty')
eq(#profile:bagSlotsOf('shop', 11001), 5, 'profile bagSlotsOf shop 11001')
local persistedPos = profile:bagPosOf('shop', 11001)
check(persistedPos ~= nil, 'profile bagPosOf persisted')
eq(persistedPos, bag:entryOf('shop:11001#0').pos, 'profile bagPosOf matches bag')

check(bag:moveTo('nope', 0, 0, 0).ok == false, 'bag moveTo invalid key')
check(bag:dropOn('nope', 'shop:11001#0').ok == false, 'bag dropOn invalid key')
check(bag:sell('currency:lingShi', 1).ok == false, 'bag sell currency rejected')
check(bag:sell('nope', 1).ok == false, 'bag sell invalid key')
check(bag:mergePreview({}).ok == false, 'bag mergePreview empty entry')
check(bag:doMerge('nope', 'shop:11001#0').ok == false, 'bag doMerge invalid key')
check(bag:placeFromStaging({ kind = 'shop', id = 99999, count = 1 }).ok == false, 'bag placeFromStaging invalid item')
check(bag:placeFromTemp({ kind = 'material', id = 99999, count = 1 }).ok == false, 'bag placeFromTemp invalid item')

-- ---- 溢出与满袋 ----
local overflowProfile = PangMenProfile.New(cfg, PangMenProfile.newMemoryStorage(), {
    now = function() return clock.now end,
    todayStr = function() return '2026-12-24' end,
})
overflowProfile:chooseFirstJob('100001')
overflowProfile:addToBag('shop', 11001, 30)
local overflowBag = PangMenStorageBag.New(cfg, overflowProfile)
eq(#overflowBag.entries, 31, 'overflow bag entry count')
local overflowCount = 0
for _, e in ipairs(overflowBag.entries) do
    if e.overflow then overflowCount = overflowCount + 1 end
end
eq(overflowCount, 7, 'overflow bag overflow count')
local overflowArrange = overflowBag:autoArrange()
check(overflowArrange.ok == true and overflowArrange.failed == 7, 'overflow bag autoArrange failed count')
check(overflowBag:placeFromStaging({ kind = 'shop', id = 11001, count = 1 }).ok == false, 'overflow bag full rejects staging')

-- ---- 存档导出/导入/重置 ----
local exported = profile:exportSave()
local profile2 = PangMenProfile.New(cfg, PangMenProfile.newMemoryStorage(), {
    now = function() return clock.now end,
    todayStr = function() return '2026-12-24' end,
})
local importResult = profile2:importSave(exported)
eq(importResult.ok, true, 'profile importSave ok')
eq(importResult.lingShi, 1300, 'profile importSave lingShi')
eq(profile2:bagLevel(), 2, 'profile importSave bagLevel')
eq(profile2:bagCountOf('shop', 11001), 5, 'profile importSave bag count')
eq(profile2.data, profile.data, 'profile export/import data')
check(profile2:importSave('not json').ok == false, 'profile importSave invalid json')
check(profile2:importSave('{}').ok == false, 'profile importSave empty object')
check(profile2:importSave('[]').ok == false, 'profile importSave empty array')
profile2:reset()
eq(profile2:lingShi(), 0, 'profile reset lingShi')
eq(profile2:bagLevel(), 1, 'profile reset bagLevel')
eq(profile2.data.version, 7, 'profile reset version')
eq(profile2.data.currentJob, '', 'profile reset currentJob')
eq(#profile2.data.bagStaging, 0, 'profile reset staging')

-- ---- 破境与异象 ----
local realmProfile = PangMenProfile.New(cfg, PangMenProfile.newMemoryStorage(), {
    now = function() return clock.now end,
    todayStr = function() return '2026-12-24' end,
})
realmProfile:chooseFirstJob('100001')
local breakLevel = cfg:levelDef(30001)
eq(breakLevel.mode, '破境幻境', 'realm break level mode')
check(realmProfile:canEnter(breakLevel).ok == false, 'realm canEnter needs daoXing')
realmProfile:addDaoXing(999)
eq(realmProfile:canEnter(breakLevel).ok, true, 'realm canEnter after full daoXing')
local breakthrough = realmProfile:doBreakthrough()
eq({ ok = breakthrough.ok, realm = breakthrough.realm }, { ok = true, realm = 1 }, 'realm doBreakthrough')
eq(realmProfile:realmOf('100001'), 1, 'realm realmOf')
eq(#realmProfile:partsOf('100001'), 1, 'realm partsOf')
eq(realmProfile:canEnter(breakLevel).ok, false, 'realm canEnter after breakthrough')
eq(realmProfile:gmAddItem('daoxing', 5).ok, true, 'realm gmAddItem daoxing')
eq(realmProfile:daoXing(), 5, 'realm daoXing after breakthrough')

-- ---- 挂机 ----
local idleProfile = PangMenProfile.New(cfg, PangMenProfile.newMemoryStorage(), {
    now = function() return clock.now end,
    todayStr = function() return '2026-12-24' end,
})
idleProfile:chooseFirstJob('100001')
idleProfile:addLingShi(1000)
eq(idleProfile:idleRates(), { lingPer5m = 1, daoPer5m = 2 }, 'idle rates')
local idleStart = idleProfile:startIdle('fixed', 15)
eq({ ok = idleStart.ok, periods = idleStart.periods, minutes = idleStart.minutes, cost = idleStart.cost, daoGain = idleStart.daoGain, capped = idleStart.capped },
    { ok = true, periods = 3, minutes = 15, cost = 3, daoGain = 6, capped = false }, 'idle start fixed')
local idleStatus0 = idleProfile:idleStatus()
eq({ running = idleStatus0.running, planPeriods = idleStatus0.planPeriods, claimable = idleStatus0.claimable }, { running = true, planPeriods = 3, claimable = 0 }, 'idle status before time')
clock.now = clock.now + 15 * 60 * 1000
local idleStatus1 = idleProfile:idleStatus()
eq({ passedPeriods = idleStatus1.passedPeriods, claimable = idleStatus1.claimable, lingCost = idleStatus1.lingCost, daoGain = idleStatus1.daoGain },
    { passedPeriods = 3, claimable = 3, lingCost = 3, daoGain = 6 }, 'idle status after time')
local claimed = idleProfile:claimIdle()
eq({ ok = claimed.ok, periods = claimed.periods, lingSpent = claimed.lingSpent, daoGained = claimed.daoGained, done = claimed.done, stopped = claimed.stopped },
    { ok = true, periods = 3, lingSpent = 3, daoGained = 6, done = true, stopped = false }, 'idle claim')
eq(idleProfile:lingShi(), 997, 'idle lingShi after claim')
eq(idleProfile:daoXing(), 6, 'idle daoXing after claim')
local idleStart2 = idleProfile:startIdle('fixed', 5)
eq(idleStart2.ok, true, 'idle start again')
eq(idleProfile:cancelIdle().ok, true, 'idle cancel')

-- ---- 结算 ----
local winProfile = PangMenProfile.New(cfg, PangMenProfile.newMemoryStorage(), {
    now = function() return clock.now end,
    todayStr = function() return '2026-12-24' end,
})
winProfile:chooseFirstJob('100001')
local winResult = winProfile:applyWin(cfg:levelDef(30001), '100001')
eq({ jobId = winResult.jobId, realmBefore = winResult.realmBefore, realmAfter = winResult.realmAfter, lingShi = winResult.lingShi },
    { jobId = '100001', realmBefore = 0, realmAfter = 1, lingShi = 100 }, 'profile applyWin')
eq(winProfile:lingShi(), 100, 'profile applyWin lingShi balance')
eq(winProfile.data.stats.wins, 1, 'profile applyWin stats')
local loseResult = winProfile:applyLose(cfg:levelDef(30001))
eq(loseResult.loot, {}, 'profile applyLose loot')
eq(winProfile.data.stats.losses, 1, 'profile applyLose stats')

-- ---- GM 加道具 ----
local gmProfile = PangMenProfile.New(cfg, PangMenProfile.newMemoryStorage(), {
    now = function() return clock.now end,
    todayStr = function() return '2026-12-24' end,
})
gmProfile:chooseFirstJob('100001')
eq(gmProfile:gmAddItem(60001, 3).ok, true, 'gm profile gmAddItem material')
eq(gmProfile:bagCountOf('material', 60001), 3, 'gm profile gmAddItem material count')

-- ---- 结算掉落 ----
local settleProfile = PangMenProfile.New(cfg, PangMenProfile.newMemoryStorage(), {
    now = function() return clock.now end,
    todayStr = function() return '2026-12-24' end,
})
settleProfile:chooseFirstJob('100001')
settleProfile:addToBag('shop', 11001, 23)
local loot1 = {
    { kind = 'shop', id = 11001, count = 4, sellPrice = 100 },
    { kind = 'material', id = 60001, count = 5, sellPrice = 50 },
    { kind = 'material', id = 60002, count = 9, sellPrice = 1 },
}
local lootResult1 = PangMenSettlement.placeLoot(settleProfile, loot1)
eq(lootCounts(lootResult1.placed), {}, 'settlement scenario1 placed')
eq(lootCounts(lootResult1.temp), { { kind = 'shop', id = 11001, count = 3 } }, 'settlement scenario1 temp')
eq(lootCounts(lootResult1.lost), {
    { kind = 'shop', id = 11001, count = 1 },
    { kind = 'material', id = 60001, count = 5 },
    { kind = 'material', id = 60002, count = 9 },
}, 'settlement scenario1 lost')
eq(settleProfile:bagCountOf('shop', 11001), 23, 'settlement scenario1 bag count')
eq(settleProfile:tempBagCountOf('shop', 11001), 3, 'settlement scenario1 temp count')
eq(lootCounts(settleProfile:tempBagList()), {
    { kind = 'shop', id = 11001, count = 1 },
    { kind = 'shop', id = 11001, count = 1 },
    { kind = 'shop', id = 11001, count = 1 },
}, 'settlement scenario1 temp slots')

settleProfile:reset()
settleProfile:chooseFirstJob('100001')
settleProfile:addToBag('shop', 11001, 24)
local loot2 = {
    { kind = 'material', id = 60001, count = 5, sellPrice = 10 },
    { kind = 'shop', id = 11001, count = 4, sellPrice = 5 },
    { kind = 'material', id = 60002, count = 9, sellPrice = 1 },
}
local lootResult2 = PangMenSettlement.placeLoot(settleProfile, loot2)
eq(lootCounts(lootResult2.placed), {}, 'settlement scenario2 placed')
eq(lootCounts(lootResult2.temp), {
    { kind = 'material', id = 60001, count = 5 },
    { kind = 'shop', id = 11001, count = 2 },
}, 'settlement scenario2 temp')
eq(lootCounts(lootResult2.lost), {
    { kind = 'shop', id = 11001, count = 2 },
    { kind = 'material', id = 60002, count = 9 },
}, 'settlement scenario2 lost')
eq(settleProfile:tempBagCountOf('material', 60001), 5, 'settlement scenario2 stackable temp count')
eq(settleProfile:tempBagCountOf('shop', 11001), 2, 'settlement scenario2 non-stackable temp count')
eq(#settleProfile:tempBagList(), 3, 'settlement scenario2 temp slot count')

-- ---- settleBattle ----
settleProfile:reset()
settleProfile:chooseFirstJob('100001')
local winBattle = {
    level = cfg:levelDef(40001),
    jobId = '100001',
    result = { win = true, turns = 7, seed = 1234 },
}
local winOut = PangMenSettlement.settleBattle(settleProfile, winBattle)
eq(winOut.win, true, 'settleBattle win flag')
eq(winOut.turns, 7, 'settleBattle win turns')
eq(winOut.seed, 1234, 'settleBattle win seed')
eq(winOut.jobId, '100001', 'settleBattle win jobId')
eq(winOut.realmBefore, 0, 'settleBattle win realmBefore')
eq(winOut.realmAfter, 0, 'settleBattle win realmAfter')
eq(winOut.newParts, {}, 'settleBattle win newParts')
eq(winOut.lingShi, 40, 'settleBattle win lingShi reward')
eq(winOut.daoXing, 40, 'settleBattle win daoXing reward')
eq(winOut.daoXingWanted, 40, 'settleBattle win daoXingWanted')
eq(winOut.items, '寒冰阵-白×4、灵土-灰×5', 'settleBattle win items text')
eq(lootCounts(winOut.loot), {
    { kind = 'shop', id = 20001, count = 4 },
    { kind = 'material', id = 60001, count = 5 },
}, 'settleBattle win loot')
eq(lootCounts(winOut.lootPlaced), {
    { kind = 'shop', id = 20001, count = 4 },
    { kind = 'material', id = 60001, count = 5 },
}, 'settleBattle win lootPlaced')
eq(lootCounts(winOut.lootTemp), {}, 'settleBattle win lootTemp')
eq(lootCounts(winOut.lootLost), {}, 'settleBattle win lootLost')
eq(settleProfile:lingShi(), 40, 'settleBattle win lingShi balance')
eq(settleProfile:daoXing(), 40, 'settleBattle win daoXing balance')

settleProfile:reset()
settleProfile:chooseFirstJob('100001')
local loseBattle = {
    level = cfg:levelDef(40001),
    jobId = '100001',
    result = { win = false, turns = 3 },
}
local loseOut = PangMenSettlement.settleBattle(settleProfile, loseBattle)
eq(loseOut.win, false, 'settleBattle lose flag')
eq(loseOut.turns, 3, 'settleBattle lose turns')
eq(loseOut.lingShi, 5, 'settleBattle lose lingShi reward')
eq(loseOut.daoXing, 10, 'settleBattle lose daoXing reward')
eq(loseOut.daoXingWanted, 10, 'settleBattle lose daoXingWanted')
eq(loseOut.items, '', 'settleBattle lose items text')
eq(lootCounts(loseOut.loot), {}, 'settleBattle lose loot')
eq(lootCounts(loseOut.lootPlaced), {}, 'settleBattle lose lootPlaced')
eq(lootCounts(loseOut.lootTemp), {}, 'settleBattle lose lootTemp')
eq(lootCounts(loseOut.lootLost), {}, 'settleBattle lose lootLost')
eq(settleProfile:lingShi(), 5, 'settleBattle lose lingShi balance')
eq(settleProfile:daoXing(), 10, 'settleBattle lose daoXing balance')

-- ---- 准备房间 ----
local readyRoom = PangMenReadyRoom.New({
    cfg = cfg,
    level = cfg:levelDef(40001),
    rng = PangMenRng.New(12345),
})
eq(#readyRoom.seats, 6, 'ready room seat count')
eq(readyRoom.localPlayerId, 1, 'ready room local player id')
eq({ readyRoom.window, readyRoom.idleWindow }, { 2, 8 }, 'ready room windows')
eq(readyRoom:readyCount(), 0, 'ready room initial ready count')
eq(readyRoom:isAllReady(), false, 'ready room initial all ready')
eq(readyRoom:shouldStart(), false, 'ready room initial should start')
eq(readyRoom:startDelay(), 0.4, 'ready room start delay')
eq(readyRoom:localSeat().playerId, 1, 'ready room local seat')
eq(readyRoom:seatOf('2').playerId, 2, 'ready room seatOf string id')
near(readyRoom.seats[2].planDelay, 0.33647612311566866, 1e-12, 'ready room bot2 planDelay')
near(readyRoom.seats[2].startDelay, 0.8150853909552098, 1e-12, 'ready room bot2 startDelay')
near(readyRoom.seats[2].dueAt, 0.8150853909552098, 1e-12, 'ready room bot2 dueAt')
near(readyRoom.seats[3].planDelay, 1.4221321557803699, 1e-12, 'ready room bot3 planDelay')

local readyEvents = {}
readyRoom:on('ready', function(p)
    readyEvents[#readyEvents + 1] = { type = 'ready', playerId = p.seat.playerId, ready = p.ready, time = readyRoom.time }
end)
readyRoom:on('allReady', function(p)
    readyEvents[#readyEvents + 1] = { type = 'allReady', time = p.time }
end)
eq(readyRoom:setReady(1, true), true, 'ready room setReady local')
eq(readyRoom:readyCount(), 1, 'ready room ready count after local')
eq(readyRoom:setReady(1, true), false, 'ready room setReady duplicate')
near(readyRoom.seats[2].dueAt, 0.36727678433218447, 1e-12, 'ready room bot2 dueAt after local ready')
near(readyRoom.seats[6].dueAt, 2, 1e-12, 'ready room bot6 dueAt after local ready')
readyRoom:update(0.1)
eq(readyRoom.time, 0.1, 'ready room time after 0.1')
eq(readyRoom:readyCount(), 1, 'ready room count after 0.1')
readyRoom:update(2.5)
eq(readyRoom.time, 2.6, 'ready room time after 2.6')
eq(readyRoom:isAllReady(), true, 'ready room all ready at 2.6')
eq(readyRoom:readyCount(), 6, 'ready room count at 2.6')
eq(readyRoom.allReadyAt, 2.6, 'ready room allReadyAt')
eq(readyRoom:shouldStart(), false, 'ready room shouldStart at 2.6')
readyRoom:update(0.5)
eq(readyRoom.time, 3.1, 'ready room time after 3.1')
eq(readyRoom:shouldStart(), true, 'ready room shouldStart at 3.1')
readyRoom:update(0.1)
eq(readyRoom.time, 3.1, 'ready room time locked after start')
eq(#readyEvents, 7, 'ready room event count')
eq(readyEvents[1], { type = 'ready', playerId = 1, ready = true, time = 0 }, 'ready room first event')
eq(readyEvents[7], { type = 'allReady', time = 2.6 }, 'ready room last event')
eq(readyRoom.seats[2].readyAt, 2.6, 'ready room bot readyAt')

-- ---- 地图 ----
local map40001 = PangMenMap.New(cfg, cfg:levelDef(40001))
eq(map40001.mapId, 40001, 'map 40001 id')
eq({ map40001.w, map40001.h }, { 43, 37 }, 'map 40001 size')
eq(#map40001.rooms, 9, 'map 40001 room count')
eq(#map40001.spawns, 4, 'map 40001 spawn count')
eq(map40001.warnings, {}, 'map 40001 warnings')
local mapRoom1 = map40001.rooms[1]
eq(mapRoom1.id, 101, 'map 40001 first room id')
eq(mapRoom1.name, '孤灯小洞', 'map 40001 first room name')
eq(map40001:type(mapRoom1.core.x, mapRoom1.core.y), PangMenMap.T.CORE, 'map 40001 core tile')
eq(map40001:type(mapRoom1.entrances[1].door.x, mapRoom1.entrances[1].door.y), PangMenMap.T.ENTRANCE, 'map 40001 door tile')
eq(map40001:type(mapRoom1.entrances[1].inner.x, mapRoom1.entrances[1].inner.y), PangMenMap.T.INTERIOR, 'map 40001 inner tile')
eq(map40001:type(map40001.spawns[1].x, map40001.spawns[1].y), PangMenMap.T.FLOOR, 'map 40001 spawn tile')
check(map40001:roomAt(mapRoom1.x, mapRoom1.y) == mapRoom1, 'map 40001 roomAt identity')
local function mapInside(r)
    return function(x, y)
        local t = map40001:type(x, y)
        return (t == PangMenMap.T.INTERIOR or t == PangMenMap.T.CORE or t == PangMenMap.T.ENTRANCE)
            and map40001:roomAt(x, y) == r
    end
end
local mapPath = map40001:findPath(mapRoom1.entrances[1].inner, mapRoom1.core, mapInside(mapRoom1))
eq(#mapPath, 3, 'map 40001 first room path length')
eq(map40001:findPath(mapRoom1.core, mapRoom1.core, mapInside(mapRoom1)), {}, 'map 40001 same-cell path')
eq(#map40001:floorCellsNear(mapRoom1.entrances[1].outer.x, mapRoom1.entrances[1].outer.y, 5), 5, 'map 40001 near floor cells')
local emptyMap = PangMenMap.New(cfg, { id = 7, column = 1, row = 1, monsters = {}, houses = {}, playerNum = 1 })
eq(emptyMap.warnings, { '关卡 7 没有摆放任何洞府', '关卡 7 没有可用的怪物出生点' }, 'map empty warnings')

-- ---- 指令 ----
eq(PangMenCommands.normalizeCommand(nil), nil, 'command nil')
eq(PangMenCommands.normalizeCommand({ type = 'bad' }), nil, 'command bad type')
eq(PangMenCommands.normalizeCommand({ type = 'repair' }), { type = 'repair' }, 'command repair')
eq(PangMenCommands.normalizeCommand({ type = 'move', x = 1, y = 2 }), { type = 'move', x = 1, y = 2 }, 'command move')
eq(PangMenCommands.normalizeCommand({ type = 'move', x = 1.5, y = 2 }), nil, 'command move float x')
eq(PangMenCommands.normalizeCommand({ type = 'move', x = '1', y = 2 }), nil, 'command move string x')
eq(PangMenCommands.normalizeCommand({ type = 'move', x = 1, y = 2, extra = true }), { type = 'move', x = 1, y = 2 }, 'command move strips extra')
eq(PangMenCommands.normalizeCommand({ type = 'upgrade', x = 1, y = 2 }), { type = 'upgrade', x = 1, y = 2 }, 'command upgrade')
eq(PangMenCommands.normalizeCommand({ type = 'build', defId = 1001, x = 1, y = 2 }), { type = 'build', defId = 1001, x = 1, y = 2 }, 'command build')
eq(PangMenCommands.normalizeCommand({ type = 'build', defId = 1.5, x = 1, y = 2 }), nil, 'command build float defId')
eq(PangMenCommands.normalizeCommand({ type = 'build', x = 1, y = 2 }), nil, 'command build missing defId')
eq(PangMenCommands.normalizeCommand({ type = 'steer', dx = 2, dy = 0 }), { type = 'steer', dx = 1, dy = 0 }, 'command steer clamp')
eq(PangMenCommands.normalizeCommand({ type = 'steer', dx = 0, dy = 0 }), { type = 'steer', dx = 0, dy = 0 }, 'command steer zero')
eq(PangMenCommands.normalizeCommand({ type = 'steer', dy = 1 }), nil, 'command steer missing dx')
local steerDiagonal = PangMenCommands.normalizeCommand({ type = 'steer', dx = 0.5, dy = 0.5 })
near(steerDiagonal.dx, 0.5, 1e-12, 'command steer diagonal dx')
near(steerDiagonal.dy, 0.5, 1e-12, 'command steer diagonal dy')
eq(PangMenCommands.normalizeCommand({ type = 'MOVE', x = 1, y = 2 }), nil, 'command type case sensitive')

-- ---- 房间与建筑功能 ----
local roomMap = PangMenMap.New(cfg, cfg:levelDef(40001))
local roomTpl = roomMap.rooms[1]
local roomFired = {}
local roomUid = 100
local roomBattle = {
    cfg = cfg,
    map = roomMap,
    time = 0,
    initialLingZha = 100,
    rng = { chance = function() return true end },
}
function roomBattle:shopOwned() return 10 end
function roomBattle:nextUid() roomUid = roomUid + 1; return roomUid end
function roomBattle:talismanReach() return true end
function roomBattle:floatText() end
function roomBattle:monstersInRange() return { { x = 7, y = 4 }, { x = 8, y = 4 } } end
function roomBattle:fire(b, target, atk)
    roomFired[#roomFired + 1] = { defId = b.def.id, x = target.x, y = target.y, atk = atk }
end
local room = PangMenRoom.New(roomBattle, roomTpl)
eq(room.id, 101, 'room id')
eq(room.core.def.id, 10001, 'room core building id')
eq(#room.buildings, 1, 'room initial building count')
eq(#room.doors, 0, 'room initial door count')
eq(#room:freeSlots(), 11, 'room initial free slots')
check(room:buildingAt(3, 4) == room.core, 'room buildingAt core')
local function roomHasEntry(id)
    for _, e in ipairs(room:buildEntries()) do
        if e.def.id == id then return true end
    end
    return false
end
check(roomHasEntry(12001), 'room build entry 12001')
check(roomHasEntry(16001), 'room build entry shop 16001')
check(not roomHasEntry(10001), 'room build entry excludes core')
check(not roomHasEntry(11001), 'room build entry excludes door')
eq(room:occupy({ isHuman = true }), true, 'room occupy')
eq(room.ling, 100, 'room occupy initial ling')
eq(#room.doors, 1, 'room occupy door count')
eq(room.doors[1].building.def.id, 11001, 'room door def id')
eq(room.doors[1].maxHp, 35, 'room door max hp')
check(room:buildingAt(7, 4) == room.doors[1].building, 'room buildingAt door')
local roomLack = room:build(12001, roomTpl.slots[1])
eq({ roomLack.ok, roomLack.reason }, { false, '资源不足' }, 'room build resource lack')
room.ling = 100000
room.shen = 100000
local roomBuild1 = room:build(12001, roomTpl.slots[1])
eq(roomBuild1.ok, true, 'room build 12001 ok')
eq(roomBuild1.building.def.id, 12001, 'room build 12001 def')
eq({ room.ling, room.shen }, { 99800, 100000 }, 'room build 12001 cost')
local roomBuildDup = room:build(12001, roomTpl.slots[1])
eq({ roomBuildDup.ok, roomBuildDup.reason }, { false, '该格已有建筑' }, 'room build duplicate slot')
for _, spec in ipairs({
    { 14001, 2 }, { 20001, 3 }, { 21001, 4 }, { 22001, 5 },
    { 13001, 6 }, { 16001, 7 }, { 19001, 8 },
}) do
    local r = room:build(spec[1], roomTpl.slots[spec[2]])
    eq(r.ok, true, 'room build ' .. spec[1])
end
eq(#room.buildings, 9, 'room built count')
eq(room.aura.attackDecel, 15, 'room aura attackDecel')
eq(room.aura.rangePct, 15, 'room aura rangePct')
eq(#room.aura.speedCells, 1, 'room aura speedCells count')
eq(room.aura.speedCells[1].x, 4, 'room aura speed cell x')
eq(room.repair.pct, 2, 'room repair pct')
near(room:speedMulAt({ x = 4, y = 4 }), 1.2, 1e-12, 'room speedMul inside')
near(room:speedMulAt({ x = 6, y = 6 }), 1, 1e-12, 'room speedMul outside')
eq(room:repairSkill().ready, true, 'room repair ready initially')
eq(room:useRepair().ok, true, 'room use repair')
eq(room:repairSkill().ready, false, 'room repair cooldown')
eq(room:repairSkill().active, true, 'room repair active')
local repairSecond = room:useRepair()
eq({ repairSecond.ok, repairSecond.reason }, { false, '冷却中 20 秒' }, 'room repair cooldown message')
room.doors[1].hp = 20
roomBattle.time = 1
room:tick(1)
near(room.doors[1].hp, 20.7, 1e-12, 'room tick repair heals door')
eq({ room.ling, room.shen }, { 99793, 96286.5 }, 'room tick income')
eq(#roomFired, 1, 'room tick fire count')
eq(roomFired[1], { defId = 13001, x = 7, y = 4, atk = 4 }, 'room tick fire target')
local b16001 = room:buildingAt(6, 4)
local stunSecs = {}
local stunMonster = {
    stun = function(_, sec) stunSecs[#stunSecs + 1] = sec end,
}
eq(b16001.fn.onEvent(roomBattle, b16001, b16001.params, {
    type = 'monsterSkillCast',
    monster = stunMonster,
}), true, 'room stun talisman event')
eq(stunSecs, { 2 }, 'room stun talisman duration')
local b19001 = room:buildingAt(3, 5)
local damageAmount = 0
local damageBattle = nil
local damageMonster = {
    dead = false,
    hp = 10,
    maxHp = 100,
    damage = function(_, amount, btl) damageAmount = amount; damageBattle = btl end,
}
local directEvent = { type = 'monsterHpChanged', monster = damageMonster }
eq(b19001.fn.onEvent(roomBattle, b19001, b19001.params, directEvent), true, 'room direct damage event')
near(damageAmount, 5, 1e-12, 'room direct damage amount')
check(damageBattle == roomBattle, 'room direct damage battle ref')
eq(b19001.data.fired, true, 'room direct damage fired flag')
eq(b19001.fn.onEvent(roomBattle, b19001, b19001.params, directEvent), false, 'room direct damage no recursion')
near(PangMenBuildingFunctions.cellDist({ x = 3, y = 4 }, { x = 5, y = 5 }), 1.58113883008419, 1e-12, 'room cellDist')
check(PangMenBuildingFunctions.getFunction('HuiFuLingLi') ~= nil, 'room getFunction known')
eq(PangMenBuildingFunctions.getFunction('Nope'), nil, 'room getFunction unknown')
room:coreAttacked()
roomBattle.time = 2
local lingBeforeDead = room.ling
room:tick(1)
eq(room.alive, false, 'room core attacked alive false')
eq(room.ling, lingBeforeDead, 'room dead tick no income')
eq(#roomFired, 1, 'room dead tick no fire')

-- ---- 战斗 / AI / 怪物 ----
check(PangMenMonster ~= nil, 'monster module loaded')
check(PangMenAi ~= nil, 'ai module loaded')
local battleLevel = cfg:levelDef(40001)
local battle = PangMenBattle.New({ cfg = cfg, level = battleLevel, seed = 12345, localPlayerId = 1 })
eq({ battle.seed, #battle.players, #battle.ai, #battle.rooms, battle.phase, battle.localPlayerId },
    { 12345, 6, 5, 9, 'rush', 1 }, 'battle init')
eq({ battle.human.id, battle.human.isHuman, battle.humanRoom }, { 1, true, nil }, 'battle human')
local battlePhaseEvents, battleOver, battleBuilt = {}, nil, 0
battle:on('phase', function(p) battlePhaseEvents[#battlePhaseEvents + 1] = p end)
battle:on('over', function(r) battleOver = r end)
battle:on('built', function() battleBuilt = battleBuilt + 1 end)
for _ = 1, 20 do battle:step() end
eq({ battle.tick, battle.phase, battle.seq }, { 20, 'rush', 5 }, 'battle AI move commands')
for _ = 21, 400 do battle:step() end
eq({ battle.phase, battle.seq }, { 'prepare', 11 }, 'battle rush timeout prepare')
near(battle.prepareLeft, 10, 1e-9, 'battle rush timeout prepareLeft')
for _ = 401, 600 do battle:step() end
eq({ battle.phase, battle.seq }, { 'fight', 17 }, 'battle prepare to fight')
near(battle.prepareLeft, 0, 1e-9, 'battle prepareLeft cleared')
for _ = 601, 1600 do
    battle:step()
    if battle.phase == 'over' then break end
end
eq({ battle.tick, battle.phase, battle.spawned, battle.seq }, { 689, 'over', 1, 20 }, 'battle default end')
eq({ battleOver and battleOver.win, battleOver and battleOver.reason, battleOver and battleOver.alive,
    battleOver and battleOver.jobId, battleOver and battleOver.levelId },
    { false, 'caught', 5, '', 40001 }, 'battle result')
near(battleOver and battleOver.time or 0, 34.45, 1e-9, 'battle result time')
eq(#battle.monsters, 1, 'battle monster retained for death animation')
eq(battle.monsters[1].state, 'move', 'battle monster final state')
eq(battleBuilt, 15, 'battle AI built count')
eq(battlePhaseEvents, { 'prepare', 'fight' }, 'battle phase events')
check(battle:fingerprint():find('^689|over|34%.45|0|1|') ~= nil, 'battle fingerprint')

-- 单真人：GM 预支、入住、建造、指令拒绝
local solo = PangMenBattle.New({
    cfg = cfg, level = battleLevel, seed = 7, localPlayerId = 1,
    roster = { { id = 1, name = '测试', isHuman = 'TRUE' } },
})
eq({ #solo.players, #solo.ai, solo.phase }, { 1, 0, 'rush' }, 'battle solo roster')
local soloRoom = solo.rooms[1]
local soloGm = solo:gmGrant('ling', 1000)
eq({ soloGm.ok, soloGm.pending }, { true, true }, 'battle gm pending')
eq(solo:submit(1, { type = 'move', x = -1, y = 0 }).reason, '越界', 'battle move out of bounds')
eq(solo:humanMoveTo(soloRoom.tpl.core).ok, true, 'battle human move')
for _ = 1, 200 do
    solo:step()
    if solo.humanRoom then break end
end
check(solo.humanRoom == soloRoom, 'battle human room')
check(soloRoom.owner == solo.human, 'battle occupy owner')
eq(soloRoom.shen, 0, 'battle occupy shen')
near(soloRoom.ling, 1000.05, 1e-9, 'battle occupy flush gm')
eq(solo:humanMoveTo(soloRoom.tpl.core).reason, '已入住，不能再换房', 'battle move after occupy')
local soloSlot = soloRoom:freeSlots()[1]
local soloBuild = solo:humanBuild(12001, soloSlot)
eq(soloBuild.ok, true, 'battle human build')
eq(soloRoom:buildingAt(soloSlot.x, soloSlot.y).def.id, 12001, 'battle human build placed')
eq(solo:humanBuild(12001, soloSlot).ok, false, 'battle human duplicate build')
eq(solo:submit(999, { type = 'move', x = 0, y = 0 }).reason, '玩家不存在', 'battle unknown player')
eq(solo:submit(1, { type = 'bad' }).reason, '未知指令', 'battle unknown command')

-- 单真人占房后让怪物完成攻门→入室→攻蒲团
local coreBattle = PangMenBattle.New({
    cfg = cfg, level = battleLevel, seed = 9, localPlayerId = 1,
    roster = { { id = 1, name = '测试', isHuman = 'TRUE' } },
})
local coreRoom = coreBattle.rooms[1]
eq(coreBattle:humanMoveTo(coreRoom.tpl.core).ok, true, 'battle core move')
for _ = 1, 200 do
    coreBattle:step()
    if coreBattle.humanRoom then break end
end
local coreDoor = coreRoom.doors[1]
for _ = 1, 4000 do
    coreBattle:step()
    if coreBattle.phase == 'over' then break end
end
eq({ coreBattle.phase, coreBattle.result and coreBattle.result.win, coreBattle.result and coreBattle.result.reason },
    { 'over', false, 'core' }, 'battle monster core result')
check(coreBattle.spawned >= 1, 'battle monster spawned')
check(coreRoom.alive == false, 'battle core room dead')
check(coreDoor.alive == false, 'battle core door broken')
eq(coreBattle.human.out, true, 'battle core player out')

-- ---- 坊市数据源 ----
local marketProfile = PangMenProfile.New(cfg, PangMenProfile.newMemoryStorage(), {
    now = function() return 1000000 end,
    todayStr = function() return '2026-12-24' end,
})
local market = PangMenMarket.New(cfg, marketProfile)
eq(market:tabs(), { '灵材', '符箓', '阵法', '珍宝' }, 'market tabs')
eq({ #market:itemsOfTab('灵材'), #market:itemsOfTab('符箓'), #market:itemsOfTab('阵法'), #market:itemsOfTab('珍宝') },
    { 9, 20, 15, 9 }, 'market tab item counts')
eq({ market:itemsOfTab('灵材')[1].kind, market:itemsOfTab('灵材')[1].id },
    { 'material', 60001 }, 'market material item')
eq({ market:itemsOfTab('符箓')[1].kind, market:itemsOfTab('符箓')[1].id, market:itemsOfTab('符箓')[1].def.id },
    { 'shop', 16001, 16001 }, 'market shop item')
eq({ market:itemsOfTab('珍宝')[1].kind, market:itemsOfTab('珍宝')[1].id },
    { 'treasure', 50001 }, 'market treasure item')
local shelfMaterial = market:shelfItems('灵材')
eq({ #shelfMaterial, shelfMaterial[1].id, shelfMaterial[2].id, shelfMaterial[3].id,
    shelfMaterial[4].id, shelfMaterial[5].id, shelfMaterial[6].id },
    { 6, 60001, 60001, 60001, 60003, 60003, 60003 }, 'market material shelf')
eq({ market:shelfItems('符箓')[1].id, market:shelfItems('符箓')[2].id, market:shelfItems('符箓')[3].id,
    market:shelfItems('符箓')[4].id, market:shelfItems('符箓')[5].id, market:shelfItems('符箓')[6].id },
    { 16001, 18001, 16001, 18001, 18002, 18001 }, 'market shop shelf')
eq({ market:shelfItems('阵法')[1].id, market:shelfItems('阵法')[2].id, market:shelfItems('阵法')[3].id,
    market:shelfItems('阵法')[4].id, market:shelfItems('阵法')[5].id, market:shelfItems('阵法')[6].id },
    { 22001, 21001, 22001, 22002, 20001, 22001 }, 'market array shelf')
eq({ market:shelfItems('珍宝')[1].id, market:shelfItems('珍宝')[2].id, market:shelfItems('珍宝')[3].id,
    market:shelfItems('珍宝')[4].id, market:shelfItems('珍宝')[5].id, market:shelfItems('珍宝')[6].id },
    { 50002, 50003, 50003, 50004, 50001, 50003 }, 'market treasure shelf')
local shelf = market:shelf('灵材')
eq({ #shelf, shelf[1].shelfKey, shelf[1].shelfSlot, shelf[1].stock }, { 6, '灵材:0', 0, 99 }, 'market shelf stock')
eq(marketProfile:shelfStockOf('灵材:0', 0), 99, 'market shelf stock lookup')
eq(market:priceText({ row = { currencyType = 'ad' } }), '看广告', 'market price ad')
eq(market:priceText({ row = { lingShiPrice = 0 } }), '免费', 'market price free')
eq(market:priceText({ row = { lingShiPrice = 12 } }), '12 灵石', 'market price lingShi')
eq(market:priceText({ row = { lingShiPrice = 12345 } }), '1.2万 灵石', 'market price wan')
eq(market:priceText({ row = { lingShiPrice = 100000000 } }), '1.00亿 灵石', 'market price yi')
eq(market:limitTag({ kind = 'material', id = 60001, row = {} }), nil, 'market limit none')
local limitedItem = { kind = 'material', id = 60001, row = { limitTotal = 5 } }
eq(market:limitTag(limitedItem), { cls = 'limit', text = '0/5' }, 'market limit total')
eq(market:limitTag({ kind = 'material', id = 60002, row = { limitTotal = 12345 } }),
    { cls = 'limit', text = '0/12345' }, 'market limit raw number')
marketProfile.data.market.totals['material:60001'] = 5
eq(market:limitTag(limitedItem), { cls = 'sold', text = '已达总限购' }, 'market limit reached')
marketProfile.data.market.totals['material:60001'] = 0
marketProfile:addToBag('material', 60001, 2)
eq(market:ownedOf('material', 60001), 2, 'market owned material')
eq(market:ownedOf('shop', 16001), 0, 'market owned shop')
eq(market:qualityOf({ kind = 'currency' }), 0, 'market quality currency')
eq(market:qualityOf({ kind = 'material', row = { quality = 5 } }), 5, 'market quality row')
eq(market:qualityOf({ kind = 'material', row = { quality = 99 } }), 9, 'market quality clamp')
eq(market:qualityOf({ kind = 'material', row = { quality = 0 } }), 1, 'market quality default')
eq(market:freeRefreshLeft(), 3, 'market free refresh')
marketProfile.data.market.freeUsed = 1
eq(market:freeRefreshLeft(), 2, 'market free refresh used')
marketProfile.data.market.freeUsed = 0
eq({ market:nameOf('material', 60001), market:nameOf('shop', 16001), market:nameOf('shop', 999999) },
    { '灵土-灰', '眩晕符-白', '#999999' }, 'market names')

-- ---- 图鉴数据源 ----
local codexProfile = PangMenProfile.New(cfg, PangMenProfile.newMemoryStorage(), {
    now = function() return 1000000 end,
    todayStr = function() return '2026-12-24' end,
})
local codex = PangMenCodex.New(cfg, codexProfile)
local codexTabs = codex:tabs()
eq({ #codexTabs, codexTabs[1].key, codexTabs[1].name, codexTabs[2].key, codexTabs[3].key },
    { 3, 'monster', '怪物', 'job', 'treasure' }, 'codex tabs')
local codexMonsters = codex:entriesOf()
eq({ #codexMonsters, codexMonsters[1].name, codexMonsters[1].meta, codexMonsters[1].unlocked, codexMonsters[1].question },
    { 11, '心魔·褪皮', '等级 1~10 · 尚未遇见', false, true }, 'codex monsters locked')
codexProfile:seeMonster(codexMonsters[1].id, 1)
codexMonsters = codex:entriesOf()
eq({ codexMonsters[1].unlocked, codexMonsters[1].question, codexMonsters[1].meta },
    { true, false, '等级 1~10 · 已收录' }, 'codex monsters seen')
codex:setTab('job')
eq(#codex:entriesOf(), 0, 'codex job flat empty')
local codexGroups = codex:jobGroups()
eq({ #codexGroups, codexGroups[1].name, #codexGroups[1].entries,
    codexGroups[1].entries[1].name, codexGroups[1].entries[1].short, codexGroups[1].entries[1].meta,
    codexGroups[1].entries[1].unlocked, codexGroups[1].entries[1].question },
    { 2, '石佛道', 10, '石佛道 · 凡人', '凡人', '职业未解锁 · 需 100 灵石', false, true }, 'codex job groups locked')
eq(codexGroups[1].entries[2].desc, '脸上，手背出现石质化', 'codex job part desc')
codexProfile:chooseFirstJob('100001')
codexGroups = codex:jobGroups()
eq({ codexGroups[1].entries[1].unlocked, codexGroups[1].entries[1].question, codexGroups[1].entries[1].meta },
    { true, false, '凡人 · 已显化' }, 'codex job mortal unlocked')
eq({ codexGroups[1].entries[2].unlocked, codexGroups[1].entries[2].question, codexGroups[1].entries[2].meta },
    { false, true, '皮境 · 需达到该境界后显化（当前 凡人）' }, 'codex job next realm locked')
codex:setTab('treasure')
local codexTreasures = codex:entriesOf()
eq({ #codexTreasures, codexTreasures[1].name, codexTreasures[1].meta, codexTreasures[1].unlocked, codexTreasures[1].question },
    { 9, '聚灵珠-灰', '100 灵石 · 未购入', false, true }, 'codex treasures locked')
codexProfile:addToBag('treasure', codexTreasures[1].id, 1)
codexTreasures = codex:entriesOf()
eq({ codexTreasures[1].meta, codexTreasures[1].unlocked, codexTreasures[1].question },
    { '100 灵石 · 已购入', true, false }, 'codex treasures owned')

-- ---- 挂机数据源 ----
local idleClock = { now = 1000000 }
local idleProfile = PangMenProfile.New(cfg, PangMenProfile.newMemoryStorage(), {
    now = function() return idleClock.now end,
    todayStr = function() return '2026-12-24' end,
})
idleProfile:chooseFirstJob('100001')
idleProfile:addLingShi(1000)
local idle = PangMenIdle.New(cfg, idleProfile)
eq(idle:presets(), { 15, 30, 60, 120 }, 'idle presets')
eq(idle:defaultMinutes(), 30, 'idle default minutes')
local idleRates = idle:rates()
eq({ idleRates.lingPer5m, idleRates.daoPer5m }, { 1, 2 }, 'idle rates')
eq(idle:affordablePeriods(), 1000, 'idle affordable')
eq(idle:balanceText(), '现有灵石 1000 · 够挂 1000 轮（5000 分钟）', 'idle balance text')
local idle15 = idle:preview(15)
eq({ idle15.rounds, idle15.warn, idle15.text }, { 3, false, '预计消耗 3 灵石 · 获得 6 道行（3 轮）' }, 'idle preview 15')
local idle30 = idle:preview(30)
eq({ idle30.rounds, idle30.warn, idle30.text }, { 6, false, '预计消耗 6 灵石 · 获得 12 道行（6 轮）' }, 'idle preview 30')
local idle150 = idle:preview(150)
eq({ idle150.rounds, idle150.warn, idle150.text }, { 30, false, '预计消耗 30 灵石 · 获得 60 道行（30 轮）' }, 'idle preview cap')
local idle155 = idle:preview(155)
eq({ idle155.rounds, idle155.warn, idle155.text },
    { 31, true, '道行将满：还差 60 点，最多 30 轮（150 分钟）' }, 'idle preview cap warn')
idleProfile.data.daoXing = idleProfile:daoXingCap()
eq(idle:preview(15).text, '道行已满（60/60），无法继续挂机', 'idle preview full')
idleProfile.data.daoXing = 0
local idlePoorProfile = PangMenProfile.New(cfg, PangMenProfile.newMemoryStorage(), {
    now = function() return idleClock.now end,
    todayStr = function() return '2026-12-24' end,
})
idlePoorProfile:chooseFirstJob('100001')
idlePoorProfile:addLingShi(3)
local idlePoor = PangMenIdle.New(cfg, idlePoorProfile)
eq(idlePoor:affordablePeriods(), 3, 'idle poor affordable')
local idlePoor30 = idlePoor:preview(30)
eq({ idlePoor30.warn, idlePoor30.text },
    { true, '灵石不足：6 轮需 6 灵石，最多只能挂 3 轮（15 分钟）' }, 'idle preview afford warn')
local idleZeroProfile = PangMenProfile.New(cfg, PangMenProfile.newMemoryStorage(), {
    now = function() return idleClock.now end,
    todayStr = function() return '2026-12-24' end,
})
idleZeroProfile:chooseFirstJob('100001')
local idleZero = PangMenIdle.New(cfg, idleZeroProfile)
eq(idleZero:preview(15).text, '灵石不足：3 轮需 3 灵石，暂时无法挂机', 'idle preview broke')
eq(idlePoor:startUntilEmpty().minutes, 15, 'idle start untilEmpty')
eq(idlePoor:cancel().ok, true, 'idle cancel')
local idleStart = idle:startFixed(30)
eq({ idleStart.ok, idleStart.periods, idleStart.minutes }, { true, 6, 30 }, 'idle start fixed')
eq(idle:status().running, true, 'idle running')
eq(idle:tickAutoStop(), nil, 'idle tick continues')
idleClock.now = idleClock.now + 300000
local idleClaim = idle:claim()
eq({ idleClaim.ok, idleClaim.periods, idleClaim.lingSpent, idleClaim.daoGained },
    { true, 1, 1, 2 }, 'idle claim')
eq(idle:status().running, true, 'idle running after claim')
idleProfile.data.daoXing = idleProfile:daoXingCap()
eq(idle:tickAutoStop(), '道行已满，挂机已停止', 'idle auto stop full')
eq(idle:status().running, false, 'idle stopped after full')
eq(PangMenIdle.formatDuration(65), '1分5秒', 'idle format 65')
eq(PangMenIdle.formatDuration(3600), '1时0分', 'idle format 3600')
eq(PangMenIdle.formatDuration(0), '0秒', 'idle format 0')

-- ---- 剧情 ----
local plotProfile = PangMenProfile.New(cfg, PangMenProfile.newMemoryStorage(), {
    now = function() return 1000000 end,
    todayStr = function() return '2026-12-24' end,
})
local plot = PangMenPlot.New(cfg, plotProfile)
eq(plot:row('Prologue_1').trigger, 'Prologue_1', 'plot row')
eq(plot:row('Nope'), nil, 'plot missing row')
eq({ plot:isAction('PopUpCareerSelection'), plot:isAction('PopUpAnything'), plot:isAction('Nope') },
    { true, true, false }, 'plot actions')
eq({ plot:hl('职业选择弹窗'), plot:hl('挂机按钮'), plot:hl('未知'), plot:hl('') },
    { '职业选择', '挂机', '未知', '' }, 'plot highlight alias')
local plotLines = plot:collect('Prologue_1')
eq({ #plotLines.lines, plotLines.lines[1].trigger, plotLines.lines[5].trigger, plotLines.action },
    { 5, 'Prologue_1', 'Prologue_5', 'PopUpCareerSelection' }, 'plot collect')
eq(#plot:collect('Prologue_1', { limit = 2 }).lines, 2, 'plot collect limit')
eq(plot:collect('Prologue_1', { limit = 2 }).action, nil, 'plot collect limit action')
eq(#plot:collect('Prologue_1', { limit = 0 }).lines, 0, 'plot collect zero')
eq(plot:collect('Nope'), { lines = {}, action = nil }, 'plot collect missing')
eq(plot:done('Prologue_1'), false, 'plot not done')
local plotFired = plot:fireOnce('Prologue_1')
eq({ #plotFired.lines, plotFired.action, plotFired.fired }, { 5, 'PopUpCareerSelection', true }, 'plot fireOnce')
eq(plot:done('Prologue_1'), true, 'plot done after fireOnce')
eq(plot:fireOnce('Prologue_1').fired, false, 'plot fireOnce only once')

-- ---- 师父引导 ----
local guideProfile = PangMenProfile.New(cfg, PangMenProfile.newMemoryStorage(), {
    now = function() return 1000000 end,
    todayStr = function() return '2026-12-24' end,
})
local guidePlot = PangMenPlot.New(cfg, guideProfile)
local guide = PangMenGuide.New(cfg, guideProfile, guidePlot)
local guideShown, guideHidden, guideHighlights, guideActions = {}, 0, {}, {}
local guideTimer = nil
local guideCancelled = {}
guide.onShow = function(row) guideShown[#guideShown + 1] = row.trigger end
guide.onHide = function() guideHidden = guideHidden + 1 end
guide.onHighlight = function(key) guideHighlights[#guideHighlights + 1] = key end
guide.onPlotAction = function(action) guideActions[#guideActions + 1] = action end
guide.onTimer = function(seconds, fn) guideTimer = { seconds = seconds, fn = fn }; return 'timer-1' end
guide.onCancelTimer = function(token) guideCancelled[#guideCancelled + 1] = token end
eq(guide:sayPlot('Prologue_1'), false, 'guide needs host')
guide:mount({})
eq(guide:sayPlot('Prologue_1'), true, 'guide sayPlot')
eq({ guide.current.trigger, #guide.queue, guideShown[1], guideActions[1] },
    { 'Prologue_1', 4, 'Prologue_1', 'PopUpCareerSelection' }, 'guide sayPlot state')
eq({ guideTimer.seconds, guideTimer.fn ~= nil }, { 9, true }, 'guide auto timer')
eq(guideHighlights[#guideHighlights], '', 'guide initial highlight')
guide:next()
eq({ guide.current.trigger, #guide.queue, guideShown[2] }, { 'Prologue_2', 3, 'Prologue_2' }, 'guide next')
eq(guideCancelled[1], 'timer-1', 'guide cancels timer')
guide:setHighlight('挂机按钮')
eq({ guide.highlight, guideHighlights[#guideHighlights] }, { '挂机', '挂机' }, 'guide highlight alias')
guide:skipAll()
eq({ guide.current, #guide.queue, guide.highlight }, { nil, 0, '' }, 'guide skipAll')
eq(guideHidden >= 1, true, 'guide hide callback')
guide:newSession()
eq(guide:say('First_1'), true, 'guide say first')
eq({ guide.current.trigger, #guide.queue }, { 'First_1', 0 }, 'guide say first state')
eq(guide:say('First_1'), false, 'guide say session dedup')
guide:skipAll()
eq(guide:say('break_enter_first'), true, 'guide say persistent first')
eq(guideProfile:tutorialDone('break_enter_first'), true, 'guide persistent first marked')
guide:skipAll()
guide:newSession()
eq(guide:say('break_enter_first'), false, 'guide persistent first dedup')
eq(guide:say('break_risk_1'), true, 'guide say risk')
guide:skipAll()
guide:newSession()
eq(guide:say('break_risk_1'), true, 'guide new session resets dedup')
eq(guide:say('Nope'), false, 'guide missing row')
guide:skipAll()
guideProfile:setGuideOn(false)
eq(guide:say('First_1'), false, 'guide disabled by profile')
eq(guide:sayPlot('Prologue_1'), false, 'guide plot disabled by profile')
guideProfile:setGuideOn(true)
guide.enabled = false
eq(guide:say('First_1'), false, 'guide disabled by flag')
guide.enabled = true

-- ---- P3 UI 模型 ----
eq(PangMenFormat.playerName(cfg), '你', 'format player name')
eq({ PangMenFormat.num(999), PangMenFormat.num(12345), PangMenFormat.num(123456789) },
    { '999', '1.2万', '1.23亿' }, 'format num')
local uiProfile = PangMenProfile.New(cfg, PangMenProfile.newMemoryStorage(), {
    now = function() return 1000000 end,
    todayStr = function() return '2026-12-24' end,
})
local uiPlot = PangMenPlot.New(cfg, uiProfile)
local uiIdle = PangMenIdle.New(cfg, uiProfile)
local lobby0 = PangMenLobbyModel.snapshot(cfg, uiProfile, uiIdle)
eq({ lobby0.name, lobby0.realmText, lobby0.daoText, lobby0.canStart, lobby0.jobText },
    { '你', '尚未选择职业', '道行：0/60', false, '职业：—' }, 'lobby snapshot before job')
local storyCards = PangMenStoryModel.jobCards(cfg)
eq({ #storyCards, storyCards[1].name, storyCards[1].isDefault, storyCards[2].name },
    { 2, '石佛道', true, '蛊道' }, 'story job cards')
eq(#PangMenStoryModel.lines(uiPlot), 5, 'story lines')
local choiceSpeaker, choiceText = PangMenStoryModel.choiceTip(uiPlot)
eq({ choiceSpeaker, choiceText ~= '' }, { '？？', true }, 'story choice tip')
eq(uiProfile:chooseFirstJob(100001).ok, true, 'story choose first job')
local lobby1 = PangMenLobbyModel.snapshot(cfg, uiProfile, uiIdle)
eq({ lobby1.realmText, lobby1.jobText, lobby1.canStart },
    { '凡人 · 0 级', '职业：石佛道', true }, 'lobby snapshot after job')
eq({ lobby1.idleText:find('1 灵石', 1, true) ~= nil, lobby1.idleText:find('2 道行', 1, true) ~= nil },
    { true, true }, 'lobby idle summary')
local levelRows = PangMenLevelsModel.rows(cfg, uiProfile)
eq({ levelRows[1].kind, levelRows[2].levelId, levelRows[2].name, levelRows[3].levelId, levelRows[3].name },
    { 'info', 40001, '黄粱-1', 40002, '黄粱-2' }, 'levels rows')
uiProfile:addDaoXing(60)
local breakRows = PangMenLevelsModel.rows(cfg, uiProfile)
eq({ breakRows[1].kind, breakRows[1].levelId, breakRows[1].name },
    { 'break', 30001, '境界突破' }, 'levels breakthrough row')
local ready0 = PangMenReadyModel.snapshot(cfg, 40001)
eq({ ready0.found, ready0.levelText, ready0.modeText },
    { true, '黄粱-1', '黄粱幻境 · 黄粱-1' }, 'ready snapshot')
eq(PangMenReadyModel.snapshot(cfg, 99999).found, false, 'ready missing level')

print(string.format('PASS %d, FAIL %d', pass, fail))
if fail > 0 then error('PangMen P2 tests failed') end
