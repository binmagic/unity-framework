--[[
-- [INPUT]: 依赖 fengari (Lua 5.3) 运行环境、生成后的 PangMen_* 表、框架 BaseClass/Singleton，以及 PangMen P4 挂机/师父/图鉴/设置/坊市储物袋模型
-- [OUTPUT]: 无产物；断言挂机速率/余额/预览/进度/领取/取消/消息/自定义时长解析、师父问答台词/问题筛选、图鉴页签/卡片/解锁图标、设置模型、坊市/储物袋模型与窗口编排，失败时以非零退出
-- [POS]: P4 挂机/师父/图鉴/设置/坊市储物袋界面模型及 PangMenGame 窗口编排回归测试，不依赖 Unity Editor；运行：node node_modules/fengari-node-cli/src/lua-cli.js test-p4.lua
-- [PROTOCOL]: 变更时更新此头部，然后检查 CLAUDE.md
-- ]]

local script = arg and arg[0] or 'test-p4.lua'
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
local PangMenIdle = require "Game.PangMen.Services.PangMenIdle"
local PangMenStorage = require "Game.PangMen.Services.PangMenStorage"
local PangMenIdleModel = require "UI.PangMen.Idle.PangMenIdleModel"
local PangMenPlot = require "Game.PangMen.Services.PangMenPlot"
local PangMenMasterModel = require "UI.PangMen.Master.PangMenMasterModel"
local PangMenCodex = require "Game.PangMen.DataCenter.PangMenCodex"
local PangMenCodexModel = require "UI.PangMen.Codex.PangMenCodexModel"
local PangMenSettingsModel = require "UI.PangMen.Settings.PangMenSettingsModel"
local PangMenMarket = require "Game.PangMen.DataCenter.PangMenMarket"
local PangMenStorageBag = require "Game.PangMen.DataCenter.PangMenStorageBag"
local PangMenMarketModel = require "UI.PangMen.Market.PangMenMarketModel"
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

local function contains(text, needle)
    return type(text) == 'string' and text:find(needle, 1, true) ~= nil
end

-- ---- 挂机模型 ----
local now = 1000000
local profile = PangMenProfile.New(cfg, PangMenStorage.newMemory(), {
    now = function() return now end,
    todayStr = function() return '2026-12-24' end,
})
eq(profile:chooseFirstJob(100001).ok, true, 'idle profile choose first job')
profile:addLingShi(100000)
local idle = PangMenIdle.New(cfg, profile)

local rates = idle:rates()
check(rates.lingPer5m > 0 and rates.daoPer5m > 0, 'idle rates positive')

local presets = PangMenIdleModel.presets()
eq({ #presets, presets[1].minutes, presets[1].label, presets[4].label },
    { 4, 15, '15 分钟', '2 小时' }, 'idle preset labels')
eq(PangMenIdleModel.parseCustomMinutes('45'), 45, 'idle custom minutes 45')
eq(PangMenIdleModel.parseCustomMinutes('5'), 5, 'idle custom minutes min')
eq(PangMenIdleModel.parseCustomMinutes('4'), nil, 'idle custom minutes below min')
eq(PangMenIdleModel.parseCustomMinutes(''), nil, 'idle custom minutes empty')

local snap0 = PangMenIdleModel.snapshot(idle, 30)
eq({ snap0.running, snap0.startEnabled, snap0.untilEnabled, snap0.claimEnabled },
    { false, true, true, false }, 'idle snapshot before start')
check(contains(snap0.rateText, '每 5 分钟'), 'idle rate text')
check(contains(snap0.balanceText, '现有灵石'), 'idle balance text')
check(contains(snap0.previewText, '预计消耗'), 'idle preview text')
check(contains(PangMenIdleModel.snapshot(idle, 45).previewText, '9 轮'), 'idle custom preview 45')
check(contains(snap0.warnText, '选择挂机时长'), 'idle idle hint')

local startRes = idle:startFixed(30)
eq({ startRes.ok, startRes.minutes, startRes.periods }, { true, 30, 6 }, 'idle start fixed 30')
eq(PangMenIdleModel.startMessage(startRes), '开始挂机 30 分钟，记得回来领取', 'idle start message')

local snap1 = PangMenIdleModel.snapshot(idle, 30)
eq({ snap1.running, snap1.progress, snap1.claimEnabled, snap1.claimLabel },
    { true, 0, false, '暂无可领' }, 'idle snapshot just started')
eq(snap1.progressText, '已挂 0秒 / 30分0秒 · 0%', 'idle progress text at start')
check(contains(snap1.warnText, '尚未满 5 分钟'), 'idle wait hint')

now = now + 300000
local snap2 = PangMenIdleModel.snapshot(idle, 30)
eq({ snap2.claimEnabled, snap2.claimLabel }, { true, '领取 2 道行' }, 'idle snapshot after 5m')
eq(snap2.progressText, '已挂 5分0秒 / 30分0秒 · 17%', 'idle progress text after 5m')

now = now + 1500000
local snap3 = PangMenIdleModel.snapshot(idle, 30)
eq({ snap3.claimEnabled, snap3.claimLabel }, { true, '领取 12 道行' }, 'idle snapshot after 30m')

local claimRes = idle:claim()
eq({ claimRes.ok, claimRes.periods, claimRes.lingSpent, claimRes.daoGained },
    { true, 6, 6, 12 }, 'idle claim 6 periods')
eq(PangMenIdleModel.claimMessage(claimRes), '结算 6 轮：耗 6 灵石 · 得 12 道行', 'idle claim message')
eq(PangMenIdleModel.claimMessage({
    ok = true, periods = 1, lingSpent = 1, daoGained = 2,
    stopped = true, reason = '道行已满，挂机已停止',
}), '结算 1 轮：耗 1 灵石 · 得 2 道行（道行已满，挂机已停止）', 'idle claim stopped message')

local snap4 = PangMenIdleModel.snapshot(idle, 30)
eq({ snap4.running, snap4.startEnabled }, { false, true }, 'idle snapshot after claim')

local start15 = idle:startFixed(15)
eq(start15.ok, true, 'idle start fixed 15')
local cancelRes = idle:cancel()
eq(cancelRes.ok, true, 'idle cancel')
check(not PangMenIdleModel.snapshot(idle, 30).running, 'idle cancelled snapshot')

local untilRes = idle:startUntilEmpty()
check(untilRes.ok, 'idle start until empty')
eq(PangMenIdleModel.untilMessage(untilRes),
    '开始挂机，预计 ' .. string.format('%.0f', untilRes.minutes) .. ' 分钟后灵石耗尽', 'idle until message')
check(PangMenIdleModel.snapshot(idle, 30).running, 'idle until running')
idle:cancel()

local emptyProfile = PangMenProfile.New(cfg, PangMenStorage.newMemory(), {
    now = function() return now end,
    todayStr = function() return '2026-12-24' end,
})
emptyProfile:chooseFirstJob(100001)
emptyProfile:addLingShi(-emptyProfile:lingShi())
local idleEmpty = PangMenIdle.New(cfg, emptyProfile)
local snapEmpty = PangMenIdleModel.snapshot(idleEmpty, 30)
eq({ snapEmpty.startEnabled, snapEmpty.untilEnabled }, { false, false }, 'idle empty profile buttons')
check(contains(snapEmpty.warnText, '灵石不足'), 'idle empty profile warning')

-- ---- 师父问答模型 ----
local plot = PangMenPlot.New(cfg, profile)
local masterSnap = PangMenMasterModel.snapshot(plot)
check(contains(masterSnap.initialText, '怎么了徒儿有什么问题吗？'), 'master initial line')
eq(#masterSnap.questions, 3, 'master question count')
eq({ masterSnap.questions[1].text, masterSnap.questions[2].text, masterSnap.questions[3].text },
    { '灵石和道行怎么获得', '怎么提升境界', '挂机奖励怎么获得' }, 'master question texts')
local masterAnswer = PangMenMasterModel.answer(plot, masterSnap.questions[1].trigger)
check(contains(masterAnswer, '灵石和道行怎么获得'), 'master answer echoes question')
check(contains(masterAnswer, '每场幻境醒来都有灵石和道行'), 'master answer body')
check(contains(masterAnswer, '还有问题吗？'), 'master answer ends with follow-up')
check(contains(PangMenMasterModel.answer(plot, masterSnap.questions[2].trigger), '道行攒满后'),
    'master realm answer')
check(contains(PangMenMasterModel.answer(plot, masterSnap.questions[3].trigger), '你修几个职业'),
    'master idle answer')

-- ---- 图鉴模型 ----
local codexProfile = PangMenProfile.New(cfg, PangMenStorage.New())
local codex = PangMenCodex.New(cfg, codexProfile)
local codexMonster = PangMenCodexModel.snapshot(codex, 'monster')
eq(#codexMonster.tabs, 3, 'codex tab count')
eq(#codexMonster.cards, 11, 'codex monster count')
eq(codexMonster.tab, 'monster', 'codex active tab')
check(codexMonster.cards[1].iconText == '?', 'codex locked icon')
check(contains(codexMonster.cards[1].cardText, '?'), 'codex locked card text')
local codexJob = PangMenCodexModel.snapshot(codex, 'job')
eq(#codexJob.cards, 20, 'codex job count')
check(codexJob.cards[1].short ~= nil, 'codex job short label')
check(codexJob.cards[1].jobName ~= nil, 'codex job name')
check(codexJob.cards[1].cardText == '?', 'codex locked job card hides name')
check(codexJob.cards[1].cardText:sub(1, 1) == '?', 'codex locked job icon')
local codexTreasure = PangMenCodexModel.snapshot(codex, 'treasure')
eq(#codexTreasure.cards, 9, 'codex treasure count')
local stubCodex = {
    tabs = function() return { { key = 'monster', name = '怪物' } } end,
    setTab = function(self, key) self.tab = key end,
    entriesOf = function()
        return {
            { name = '青毛兽', short = '青毛', desc = '描述', meta = '等级 1~3 · 已收录', unlocked = true, question = false },
            { name = '未遇', desc = '描述', meta = '尚未遇见', unlocked = false, question = true },
        }
    end,
    jobGroups = function() return {} end,
}
local codexStub = PangMenCodexModel.snapshot(stubCodex, 'monster')
eq(codexStub.cards[1].iconText, '青毛', 'codex unlocked icon')
check(contains(codexStub.cards[1].cardText, '青毛'), 'codex unlocked card text')
eq(codexStub.cards[2].iconText, '?', 'codex stub locked icon')
eq(codexStub.cards[2].unlocked, false, 'codex stub locked flag')
local stubJobCodex = {
    tabs = function() return { { key = 'job', name = '职业' } } end,
    setTab = function(self, key) self.tab = key end,
    entriesOf = function() return {} end,
    jobGroups = function()
        return {
            {
                name = '石佛道',
                entries = {
                    { name = '石佛道 · 筑基', short = '筑基', desc = '描述', meta = '已显化', unlocked = true, question = false },
                },
            },
        }
    end,
}
local codexJobStub = PangMenCodexModel.snapshot(stubJobCodex, 'job')
eq(codexJobStub.cards[1].iconText, '石佛', 'codex job icon uses job name')
check(contains(codexJobStub.cards[1].cardText, '石佛道'), 'codex job card keeps group name')

-- ---- 设置模型 ----
local settingsHome = PangMenSettingsModel.home(profile, '1.2.3')
eq({ settingsHome.cards[1].key, settingsHome.cards[2].key, settingsHome.cards[3].key, settingsHome.cards[4].key },
    { 'sound', 'feel', 'save', 'about' }, 'settings card order')
eq(settingsHome.cards[1].value, '音乐 35% · 音效 70%', 'settings sound summary')
eq(settingsHome.cards[2].value, '精细 · 震动开', 'settings feel summary')
eq(settingsHome.cards[3].value, '导出 / 导入 / 重置', 'settings save summary')
eq(settingsHome.cards[4].value, 'v1.2.3', 'settings about summary')
check(contains(settingsHome.statsText, '已通关'), 'settings stats text')
eq(settingsHome.versionText, 'v1.2.3', 'settings version text')
eq({ #PangMenSettingsModel.pages(), PangMenSettingsModel.pages()[2].title }, { 4, '体验' }, 'settings page order')
eq(PangMenSettingsModel.qualityLabel('high', 'high'), '√ 精细', 'settings high quality label')
eq(PangMenSettingsModel.qualityLabel('low', 'high'), '精细', 'settings high quality label inactive')

local settingsSound = PangMenSettingsModel.sound(profile)
eq({ settingsSound.musicOn, settingsSound.sfxOn, settingsSound.musicPct, settingsSound.sfxPct },
    { true, true, '35%', '70%' }, 'settings sound snapshot')
profile:updateSettings({ musicOn = false, sfxOn = false, quality = 'low', vibrateOn = false })
local settingsHome2 = PangMenSettingsModel.home(profile, '1.2.3')
eq(settingsHome2.cards[1].value, '音乐 关 · 音效 关', 'settings muted summary')
eq(settingsHome2.cards[2].value, '流畅 · 震动关', 'settings low quality summary')
local settingsFeel = PangMenSettingsModel.feel(profile)
eq({ settingsFeel.quality, settingsFeel.vibrateOn, settingsFeel.highLabel, settingsFeel.lowLabel },
    { 'low', false, '精细', '√ 流畅' }, 'settings feel snapshot')
eq(PangMenSettingsModel.switchText(false), '已关闭', 'settings switch off text')
profile:updateSettings({ musicVolume = 0.5 })
eq(PangMenSettingsModel.sound(profile).musicPct, '50%', 'settings volume percent')

local termsDoc = PangMenSettingsModel.doc('terms')
check(termsDoc ~= nil, 'settings terms doc exists')
eq({ termsDoc.title, termsDoc.showCopy }, { '用户协议', false }, 'settings terms title')
check(contains(termsDoc.body, '本机存储'), 'settings terms body')
check(PangMenSettingsModel.doc('missing') == nil, 'settings missing doc')
local feedbackDoc = PangMenSettingsModel.doc('feedback', profile, '1.2.3', '750×1625')
eq({ feedbackDoc.title, feedbackDoc.showCopy }, { '问题反馈', true }, 'settings feedback title')
check(contains(feedbackDoc.copyText, '版本：v1.2.3'), 'settings feedback version')
check(contains(feedbackDoc.copyText, '环境：750×1625'), 'settings feedback environment')
check(contains(feedbackDoc.copyText, '存档：灵石'), 'settings feedback save')
check(contains(feedbackDoc.body, '没有在线客服'), 'settings feedback intro')
check(contains(PangMenSettingsModel.importConfirmText(), '覆盖当前存档'), 'settings import confirm')
check(contains(PangMenSettingsModel.resetConfirmText(), '清空存档'), 'settings reset confirm')
eq(PangMenSettingsModel.importSuccessMessage({ jobName = '石佛', realmName = '炼气' }),
    '存档已导入：石佛 · 炼气', 'settings import success fallback')
local importMsg = PangMenSettingsModel.importSuccessMessageFor({ job = 100001, realm = 1 }, cfg)
check(contains(importMsg, '存档已导入：'), 'settings import success message')
check(contains(PangMenSettingsModel.exportMessage(), '剪贴板'), 'settings export message')

-- ---- 坊市/储物袋模型 ----
local marketProfile = PangMenProfile.New(cfg, PangMenStorage.newMemory(), {
    now = function() return now end,
    todayStr = function() return '2026-12-24' end,
})
marketProfile:chooseFirstJob(100001)
marketProfile:addLingShi(1000000)
local market = PangMenMarket.New(cfg, marketProfile)
local bag = PangMenStorageBag.New(cfg, marketProfile)

local marketTabs = PangMenMarketModel.tabs(cfg)
eq(#marketTabs, 4, 'market tab count')
eq(marketTabs[1], '灵材', 'market first tab')
local shelf = PangMenMarketModel.shelf(market, '灵材')
check(#shelf > 0, 'market shelf has items')
local shelfCard = PangMenMarketModel.shelfCard(market, shelf[1])
check(contains(shelfCard.name, ''), 'market shelf card name')
check(contains(shelfCard.priceText, '灵石') or contains(shelfCard.priceText, '免费') or contains(shelfCard.priceText, '广告'),
    'market shelf card price')
check(contains(shelfCard.stockText, '剩'), 'market shelf card stock')
local shelfDetail = PangMenMarketModel.shelfDetail(market, marketProfile, shelf[1])
check(contains(shelfDetail, '单价：'), 'market shelf detail price')
check(contains(shelfDetail, '持有：'), 'market shelf detail owned')
check(contains(shelfDetail, '货架剩余：'), 'market shelf detail stock')

local purchasable = false
for _, item in ipairs(shelf) do
    local info = PangMenMarketModel.buyInfo(marketProfile, market, item, 'lingShi')
    if info.ok then
        purchasable = true
        check(info.max >= 1, 'market buy max')
        check(contains(info.body, '数量上限：'), 'market buy body max')
        check(contains(info.body, '单价：'), 'market buy body price')
        break
    end
end
check(purchasable, 'market has purchasable shelf item')

local firstItem = shelf[1]
local addRes = marketProfile:addToBag(firstItem.kind, firstItem.id, 2)
check(addRes.ok, 'market test add to bag')
bag:rebuild()
local bagInfo = PangMenMarketModel.bagInfo(marketProfile, bag)
check(bagInfo.capacity > 0, 'bag info capacity')
check(contains(bagInfo.headerText, '储物袋'), 'bag info header')
check(bagInfo.used >= 1, 'bag info used')
local cells = PangMenMarketModel.bagCells(bag, market)
local cellEntry = nil
for i = 1, 78 do
    if cells[i] and cells[i].entry then
        cellEntry = cells[i].entry
        check(cells[i].text ~= '', 'bag cell label')
        break
    end
end
check(cellEntry ~= nil, 'bag cell has entry')
check(contains(PangMenMarketModel.bagDetail(bag, cellEntry, cfg), '卖价')
    or contains(PangMenMarketModel.bagDetail(bag, cellEntry, cfg), '无售卖价')
    or contains(PangMenMarketModel.bagDetail(bag, cellEntry, cfg), '不可出售'), 'bag detail price')

marketProfile:stagingAdd(firstItem.kind, firstItem.id, 2)
local stagingRows = PangMenMarketModel.stagingRows(marketProfile, bag, market)
check(not stagingRows[1].empty, 'staging row has item')
check(contains(stagingRows[1].text, '×'), 'staging row count')
marketProfile:tempBagAdd(firstItem.kind, firstItem.id, 1)
local tempRows = PangMenMarketModel.tempRows(marketProfile, bag, market)
check(not tempRows[1].empty, 'temp row has item')
check(contains(tempRows[1].text, '×'), 'temp row count')

local sellInfo = PangMenMarketModel.sellInfo(cellEntry, cfg)
eq(sellInfo.max, cellEntry.count, 'sell info max')
check(contains(PangMenMarketModel.sellTotal(cellEntry, cfg, 1), '预计'), 'sell total text')
check(contains(PangMenMarketModel.refreshLabel(market), '今日免费'), 'market refresh label')
check(contains(PangMenMarketModel.refreshRemainLabel(market), '今日免费'), 'market refresh remain label')
local refreshProgress = PangMenMarketModel.refreshProgressLabel(market)
check(contains(refreshProgress, '刷新') and contains(refreshProgress, '点击刷新'), 'market refresh progress label')
check(PangMenMarketModel.refreshButtonLabel(market) == '免费', 'market refresh free button label')
local oldFreeUsed = marketProfile.data.market.freeUsed
marketProfile.data.market.freeUsed = 999
check(contains(PangMenMarketModel.refreshButtonLabel(market), '灵石'), 'market refresh paid button label')
marketProfile.data.market.freeUsed = oldFreeUsed
local upgrade = marketProfile:bagUpgradeInfo()
check(upgrade ~= nil, 'bag upgrade info exists')
check(contains(PangMenMarketModel.upgradeDetail(marketProfile, upgrade), '容量：'), 'bag upgrade detail')

-- ---- 窗口编排 ----
local opened, closed = {}, {}
UIWindowNames = {
    PangMenStory = 'PangMenStory',
    PangMenLobby = 'PangMenLobby',
    PangMenLevels = 'PangMenLevels',
    PangMenReady = 'PangMenReady',
    PangMenBattle = 'PangMenBattle',
    PangMenIdle = 'PangMenIdle',
    PangMenMaster = 'PangMenMaster',
    PangMenCodex = 'PangMenCodex',
    PangMenSettings = 'PangMenSettings',
    PangMenMarket = 'PangMenMarket',
}
UIUtil = { ShowTips = function() end }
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
game:OpenIdle()
eq(opened[#opened].name, 'PangMenIdle', 'game open idle')
game:CloseIdle()
eq(closed[#closed], 'PangMenIdle', 'game close idle')
game:OpenMaster()
eq(opened[#opened].name, 'PangMenMaster', 'game open master')
game:CloseMaster()
eq(closed[#closed], 'PangMenMaster', 'game close master')
game:OpenCodex()
eq(opened[#opened].name, 'PangMenCodex', 'game open codex')
game:CloseCodex()
eq(closed[#closed], 'PangMenCodex', 'game close codex')
game:OpenSettings()
eq(opened[#opened].name, 'PangMenSettings', 'game open settings')
game:CloseSettings()
eq(closed[#closed], 'PangMenSettings', 'game close settings')
check(game.bag ~= nil, 'game bag service exists')
game:OpenMarket('灵材')
eq(opened[#opened].name, 'PangMenMarket', 'game open market')
eq(opened[#opened].userData, '灵材', 'game open market tab')
game:CloseMarket()
eq(closed[#closed], 'PangMenMarket', 'game close market')
game:OpenBag()
eq(opened[#opened].name, 'PangMenMarket', 'game open bag')
eq(opened[#opened].userData, 'bag', 'game open bag mode')
game:CloseMarket()
eq(closed[#closed], 'PangMenMarket', 'game close bag')

print(string.format('PASS %d, FAIL %d', pass, fail))
if fail > 0 then error('PangMen P4 tests failed') end
