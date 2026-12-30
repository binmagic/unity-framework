--[[
-- [INPUT]: 依赖 fengari (Lua 5.3) 运行环境、生成后的 PangMen_* 表、框架 BaseClass/Singleton，以及 PangMen P3 战斗模型/存储
-- [OUTPUT]: 无产物；断言战斗 HUD/地图格/实体串/镜头/建造升级/结算文案、存档持久化与启动/开窗编排，失败时以非零退出
-- [POS]: P3 战斗界面模型、存档与 PangMenGame 窗口编排回归测试，不依赖 Unity Editor；运行：node node_modules/fengari-node-cli/src/lua-cli.js test-p3.lua
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local script = arg and arg[0] or 'test-p3.lua'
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
local PangMenBattle = require "Game.PangMen.Simulation.PangMenBattle"
local PangMenStorage = require "Game.PangMen.Services.PangMenStorage"
local PangMenBattleModel = require "UI.PangMen.Battle.PangMenBattleModel"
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
        local parts = {}
        for k, val in pairs(v) do
            parts[#parts + 1] = tostring(k) .. '=' .. show(val)
        end
        return '{' .. table.concat(parts, ',') .. '}'
    end
    return tostring(v)
end

local function eq(actual, expected, name)
    check(deepEqual(actual, expected), name .. ' (actual=' .. show(actual) .. ')')
end

local function near(actual, expected, eps, name)
    check(type(actual) == 'number' and math.abs(actual - expected) <= eps,
        name .. ' (actual=' .. tostring(actual) .. ', expected=' .. tostring(expected) .. ')')
end

-- ---- 存档存储适配 ----
local storage = PangMenStorage.New('p3test.')
storage:setItem('a', '1')
eq(storage:getItem('a'), '1', 'storage set/get')
storage:removeItem('a')
eq(storage:getItem('a'), nil, 'storage remove')
local memory = PangMenStorage.newMemory()
memory:setItem('b', '2')
eq(memory:getItem('b'), '2', 'storage memory set/get')

local profileStorage = PangMenStorage.newMemory()
local profileA = PangMenProfile.New(cfg, profileStorage, {
    now = function() return 1000000 end,
    todayStr = function() return '2026-12-24' end,
})
eq(profileA:chooseFirstJob(100001).ok, true, 'profile choose first job')
local profileB = PangMenProfile.New(cfg, profileStorage, {
    now = function() return 1000000 end,
    todayStr = function() return '2026-12-24' end,
})
check(profileB:storyDone(), 'profile persisted storyDone')
eq(profileB.data.currentJob, profileA.data.currentJob, 'profile persisted currentJob')

-- ---- 战斗界面模型 ----
local level = cfg:levelDef(40001)
local battle = PangMenBattle.New({
    cfg = cfg, level = level, seed = 7, localPlayerId = 1,
    roster = { { id = 1, name = '测试', isHuman = 'TRUE' } },
})
local room = battle.rooms[1]
local hud0 = PangMenBattleModel.hud(battle, cfg)
eq({ hud0.phaseText, hud0.roomText, hud0.lingText, hud0.doorText },
    { '抢房', '未入住', '灵渣：0', '' }, 'battle hud before room')

local fakePrepare = { phase = 'prepare', prepareLeft = 12.3, time = 0 }
local hudPrepare = PangMenBattleModel.hud(fakePrepare, cfg)
eq(hudPrepare.phaseText, '准备', 'battle hud prepare phase')
check(hudPrepare.detailText:find('你还没入住', 1, true) ~= nil, 'battle hud prepare no room')
local fakeFight = {
    phase = 'fight', time = 0,
    level = { monsterCount = 10, monsterLv = 2, mode = '黄粱', id = 40001 },
    monstersAlive = function() return {} end,
}
local hudFight = PangMenBattleModel.hud(fakeFight, cfg)
eq(hudFight.phaseText, '战斗', 'battle hud fight phase')
check(hudFight.detailText:find('怪物在追你', 1, true) ~= nil, 'battle hud fight no room')
check(hudFight.detailText:find('剩余怪物 10', 1, true) ~= nil, 'battle hud fight count')
local fakeOver = { phase = 'over', time = 0, result = { win = false, reason = 'caught' } }
local hudOver = PangMenBattleModel.hud(fakeOver, cfg)
eq({ hudOver.phaseText, hudOver.detailText }, { '结束', '此局已败' }, 'battle hud over')

local grid, rows, cols = PangMenBattleModel.gridString(battle)
eq({ #grid, rows, cols }, { battle.map.w * battle.map.h, battle.map.h, battle.map.w }, 'battle grid shape')
eq(grid:sub(1, 1), string.char(48 + battle.map:type(0, 0)), 'battle grid first cell')

local entities0 = PangMenBattleModel.entities(battle)
check(entities0:find(',P', 1, true) ~= nil, 'battle entities local player')
check(entities0:find(',d', 1, true) == nil, 'battle entities no door before room')
local cam0x, cam0y = PangMenBattleModel.camera(battle)
near(cam0x, battle.human.avatar.x, 1e-9, 'battle camera before room x')
near(cam0y, battle.human.avatar.y, 1e-9, 'battle camera before room y')

battle:gmGrant('ling', 1000)
eq(battle:humanMoveTo(room.tpl.core).ok, true, 'battle move to room')
for _ = 1, 200 do
    battle:step()
    if battle.humanRoom then break end
end
check(battle.humanRoom == room, 'battle occupied')

local hud1 = PangMenBattleModel.hud(battle, cfg)
eq(hud1.roomText, '洞府 ' .. tostring(room.id), 'battle hud room text')
check(hud1.doorText:find('门 ', 1, true) ~= nil, 'battle hud door text')
check(PangMenBattleModel.entities(battle):find(',d', 1, true) ~= nil, 'battle entities door after room')

local block = room.tpl.block
local cam1x, cam1y = PangMenBattleModel.camera(battle)
near(cam1x, (block.x0 + block.x1 + 1) / 2, 1e-9, 'battle camera room x')
near(cam1y, (block.y0 + block.y1 + 1) / 2, 1e-9, 'battle camera room y')

local buildTabs = PangMenBattleModel.buildTabs(room, battle)
eq({ #buildTabs, buildTabs[1] and buildTabs[1].key, buildTabs[2] and buildTabs[2].key },
    { 2, '基础', '经济' }, 'battle build tabs')
local buildRows = PangMenBattleModel.buildRows(room, battle, cfg, '基础')
eq({ #buildRows, buildRows[1] and buildRows[1].id, buildRows[1] and buildRows[1].ok },
    { 3, 12001, true }, 'battle build rows')
check(buildRows[1].cost:find('建造所需资源：', 1, true) == 1, 'battle build cost prefix')
local economyRows = PangMenBattleModel.buildRows(room, battle, cfg, '经济')
eq(#economyRows, 1, 'battle build economy rows')

local slot = room:freeSlots()[1]
eq(battle:humanBuild(12001, slot).ok, true, 'battle build')
local built = room:buildingAt(slot.x, slot.y)
check(PangMenBattleModel.entities(battle):find(',b', 1, true) ~= nil, 'battle entities building')
local upgrade = PangMenBattleModel.upgradeInfo(room, built, cfg)
check(upgrade ~= nil and upgrade.name:find('初级神龛', 1, true) ~= nil, 'battle upgrade info')
check(upgrade and upgrade.canUpgrade == true, 'battle upgrade has next')
check(upgrade and upgrade.cost:find('升级所需资源：', 1, true) == 1, 'battle upgrade cost prefix')
eq(hud1.repairVisible, room:repairSkill() ~= nil, 'battle repair visibility')

local resultInfo = PangMenBattleModel.result({
    win = true,
    lingShi = 100,
    daoXing = 10,
    lootPlaced = { { name = '灵石', count = 2 } },
    lootLost = { { name = '残页', count = 1 } },
}, cfg)
eq(resultInfo.title, '黄粱梦醒', 'battle result title')
check(resultInfo.reward:find('灵石 +100', 1, true) ~= nil, 'battle result currency')
check(resultInfo.lootText:find('灵石×2', 1, true) ~= nil, 'battle result loot')
check(resultInfo.lootText:find('残页×1（丢失）', 1, true) ~= nil, 'battle result lost')
check(resultInfo.lootHint:find('背包容量不足', 1, true) ~= nil, 'battle result loot hint')
eq(PangMenBattleModel.result({ win = false, reason = 'caught' }, cfg).title, '被怪物抓住', 'battle result caught')

-- ---- P3 启动/窗口编排 ----
local opened, closed, tips = {}, {}, {}
UIWindowNames = {
    PangMenStory = 'PangMenStory',
    PangMenLobby = 'PangMenLobby',
    PangMenLevels = 'PangMenLevels',
    PangMenReady = 'PangMenReady',
    PangMenBattle = 'PangMenBattle',
}
UIUtil = {
    ShowTips = function(msg) tips[#tips + 1] = msg end,
}
UIManager = {}
function UIManager:GetInstance() return self end
function UIManager:OpenWindow(name, userData)
    opened[#opened + 1] = { name = name, userData = userData }
end
function UIManager:CloseWindow(name)
    closed[#closed + 1] = name
end
TimerManager = {}
function TimerManager:GetInstance() return self end
function TimerManager:DelayInvoke(callback, seconds)
    return { Stop = function() end }
end

local PangMenGame = require "Game.PangMen.Services.PangMenGame"
local game = PangMenGame:GetInstance()
game:Start()
eq(opened[#opened].name, 'PangMenStory', 'game start opens story')
opened, closed = {}, {}
game:OpenLobby()
eq(opened[#opened].name, 'PangMenLobby', 'game open lobby')
game:OpenReady(40001)
eq({ opened[#opened].name, opened[#opened].userData, closed[#closed] },
    { 'PangMenReady', 40001, 'PangMenLevels' }, 'game open ready')
game:StartBattle(40001)
eq({ opened[#opened].name, opened[#opened].userData, closed[#closed] },
    { 'PangMenBattle', 40001, 'PangMenReady' }, 'game start battle')
game:RestartBattle(40001)
eq({ opened[#opened].name, opened[#opened].userData, closed[#closed - 1], closed[#closed] },
    { 'PangMenBattle', 40001, 'PangMenBattle', 'PangMenReady' }, 'game restart battle')
local before = #opened
game:StartBattle(99999)
eq({ #opened, #tips > 0 }, { before, true }, 'game start missing level')
game:BackToLobby()
eq({ opened[#opened].name, closed[#closed - 2], closed[#closed - 1], closed[#closed] },
    { 'PangMenLobby', 'PangMenBattle', 'PangMenLevels', 'PangMenReady' }, 'game back to lobby')
opened, closed = {}, {}
eq(game:CompleteStory(100001).ok, true, 'game complete story')
eq({ opened[#opened].name, closed[#closed] }, { 'PangMenLobby', 'PangMenStory' }, 'game complete story opens lobby')
opened, closed = {}, {}
game:ResetProfile()
eq(opened[#opened].name, 'PangMenStory', 'game reset opens story')

print(string.format('PASS %d, FAIL %d', pass, fail))
if fail > 0 then error('PangMen P3 tests failed') end
