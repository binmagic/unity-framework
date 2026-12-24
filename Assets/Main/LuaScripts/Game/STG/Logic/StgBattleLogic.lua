---
--- STG 战斗主逻辑
--- 职责：Stage FSM 驱动关卡流程 + 时间轴 + 波次生成 + 数值/结算
--- 不持有 GameObject，表现由 View 回调实现
---
--- [新增] 接入 MonsterManager2D（视野驱动刷怪调度层，参考 LastZ
--- Scene/LWBattle/ParkourBattle/Monster/MonsterManager.lua 的设计：按视野纵坐标距离决定
--- 何时创建/销毁怪物，而不是像 StgWaveSpawner 那样按 timeline 预排的时刻触发）。
--- 持有方式：本类持有 MonsterManager2D 实例、每帧 Update 它，但不自己创建它需要的
--- GameObject 父节点——那违反"本类不持有 GameObject"的既有原则。父节点改由 View 在
--- OnLevelLoaded 回调里通过 SetMonsterParent 注入（复用 StgBackgroundRenderer:GetUnitRoot()，
--- 即怪物/门/子弹统一挂载的 UnitLayer 根节点，不新建节点）。
--- cfg.monsterBornIds 目前固定为空数组（见 StgLevelFromPve.BuildEmptyCfg 的说明）：
--- lw_monster_born 的出生点已经被旧 timeline 体系（StgWaveSpawner）消费，不能让同一个
--- bornId 再喂给 MonsterManager2D 重复刷怪，这里只打通调用链路，真实数据接入是后续任务。
---
--- 用法：
---   local logic = require("Game.STG.Logic.StgBattleLogic").New()
---   logic:Init(callbacks)
---   logic:StartLevel("1001")
---   logic:Update(dt)        -- 每帧
---   logic:Destroy()
---
---@class StgBattleLogic
local StgBattleLogic = {}
StgBattleLogic.__index = StgBattleLogic

local FSMachine          = require "Common.FSMachine"
local Const              = require "Game.STG.Const"
local StgTimelineRunner  = require "Game.STG.Spawner.StgTimelineRunner"
local StgWaveSpawner     = require "Game.STG.Spawner.StgWaveSpawner"
local StgTriggerEnum     = require "Game.STG.Trigger.StgTriggerEnum"

function StgBattleLogic.New()
    local self = setmetatable({}, StgBattleLogic)
    self.cfg = nil
    self.levelId = nil
    self.pendingLevelId = nil
    self.result = Const.BattleResult.None
    self.wingmanCount = 0
    self.weaponLevel = 0
    self.weaponMode = "spread"
    self.routeChoice = "balanced"
    self.gold = 0
    self.timedBuffs = {}
    self.combatUpgrades = { primary = 1, secondary = 1, heroSkillCooldown = 1 }
    self.pendingGateChoices = nil
    self.elapsed = 0
    self.activeBossCount = 0
    self.timelineFinished = false
    self.runner = nil
    self.waveSpawner = nil
    self.monsterManager = nil   -- MonsterManager2D 实例，SetMonsterParent 收到父节点后在 Load 完成时按需创建
    self.monsterParent = nil    -- 由 View 在 OnLevelLoaded 回调里注入（UnitLayer 根节点），不在这里持有 GameObject
    self.callbacks = {}
    self.fsm = nil
    return self
end

--- 注册表现层回调
--- 时间轴事件（透传）：
---   OnSpawnBoss(bossId) / OnSpawnTrap(trapId,x,y) / OnDropDigitalGate(ev)
---   OnSpawnAreaStart / OnSpawnAreaStop / OnSpawnItem
---   OnChangeScrollSpeed / OnShowBanner / OnPlayBgm / OnTriggerCutscene
---   OnPauseEnemySpawn(duration) / OnResumeEnemySpawn()
--- 波次生成：
---   OnSpawnRequests(requests)   -- StgWaveSpawner 产出的敌机生成请求列表
--- 流程：
---   OnLevelLoaded(cfg) / OnBattleStart()
---   OnPlayUpdate(elapsed, duration)
---   OnBattleWin() / OnBattleLose() / OnLoadError(levelId)
---   OnStageChanged(stage)
--- 数值：
---   OnWingmanCountChanged(count) / OnGoldChanged(total)
function StgBattleLogic:Init(callbacks)
    self.callbacks = callbacks or {}
    self.runner = StgTimelineRunner.New(self:_BuildRunnerCallbacks())
    self.waveSpawner = StgWaveSpawner.New()
    self:_InitFSM()
end

function StgBattleLogic:_InitFSM()
    self.fsm = FSMachine.Create(self)
    self.fsm:Add(Const.BattleStage.Init,   require("Game.STG.Logic.Stages.StgStageInit").Create())
    self.fsm:Add(Const.BattleStage.Load,   require("Game.STG.Logic.Stages.StgStageLoad").Create())
    self.fsm:Add(Const.BattleStage.Play,   require("Game.STG.Logic.Stages.StgStagePlay").Create())
    self.fsm:Add(Const.BattleStage.Result, require("Game.STG.Logic.Stages.StgStageResult").Create())
end

function StgBattleLogic:_BuildRunnerCallbacks()
    local cb = self.callbacks
    local runnerCb = {}
    runnerCb.ShouldDispatchEvent = function(routeChoice)
        return routeChoice == nil or routeChoice == "" or routeChoice == self.routeChoice
    end

    -- 波次：交给 WaveSpawner 算编队，不再直接透传 templateId
    runnerCb.OnSpawnEnemyWave = function(templateId, offsetX)
        self.waveSpawner:SpawnWave(templateId, offsetX)
    end

    -- 暂停/恢复刷怪：同时控制 WaveSpawner
    runnerCb.OnPauseEnemySpawn = function(duration)
        self.waveSpawner:PauseSpawn(duration)
        if cb.OnPauseEnemySpawn then cb.OnPauseEnemySpawn(duration) end
    end
    runnerCb.OnResumeEnemySpawn = function()
        self.waveSpawner:ResumeSpawn()
        if cb.OnResumeEnemySpawn then cb.OnResumeEnemySpawn() end
    end

    -- 原样透传的事件
    runnerCb.OnSpawnBoss = function(bossId)
        self.activeBossCount = self.activeBossCount + 1
        if cb.OnSpawnBoss then cb.OnSpawnBoss(bossId) end
    end
    runnerCb.OnSpawnTrap        = cb.OnSpawnTrap
    runnerCb.OnSpawnAreaStart   = cb.OnSpawnAreaStart
    runnerCb.OnSpawnAreaStop    = cb.OnSpawnAreaStop
    runnerCb.OnDropDigitalGate  = cb.OnDropDigitalGate
    runnerCb.OnSpawnItem        = cb.OnSpawnItem
    runnerCb.OnChangeScrollSpeed= cb.OnChangeScrollSpeed
    runnerCb.OnShowBanner       = cb.OnShowBanner
    runnerCb.OnPlayBgm          = cb.OnPlayBgm
    runnerCb.OnTriggerCutscene  = cb.OnTriggerCutscene

    -- 结局事件由逻辑接管
    runnerCb.OnLevelComplete = function()
        self:Win()
    end
    runnerCb.OnGameOver = function()
        self:Lose()
    end
    runnerCb.OnTimelineFinished = function()
        self.timelineFinished = true
        if self.result == Const.BattleResult.None and self.activeBossCount == 0 then
            self:Win()
        end
    end

    return runnerCb
end

--- 开始一关（入口，切到 Init Stage）
--- @param levelId string|number
function StgBattleLogic:StartLevel(levelId)
    self.pendingLevelId = levelId
    self.fsm:Switch(Const.BattleStage.Init, levelId)
end

--- View 在 OnLevelLoaded 回调里注入怪物/门的 GameObject 父节点（如 StgBackgroundRenderer:GetUnitRoot()）。
--- 本类不持有 GameObject，只持有这个引用转交给 MonsterManager2D；不调用此方法则 MonsterManager2D 不会创建。
--- @param parentTransform userdata
function StgBattleLogic:SetMonsterParent(parentTransform)
    self.monsterParent = parentTransform
    self:_TryCreateMonsterManager()
end

--- cfg 就绪且 monsterParent 已注入才创建；cfg.monsterBornIds 为空数组时创建出一个空管理器
--- （不报错，只是没有任何固定点/触发任务，Update 空转），调用顺序（Load 先于 View 注入）不敏感
function StgBattleLogic:_TryCreateMonsterManager()
    if self.monsterManager ~= nil or self.cfg == nil or self.monsterParent == nil then
        return
    end
    local MonsterManager2D = require "Game.STG.Monster.MonsterManager2D"
    self.monsterManager = MonsterManager2D.New(self.monsterParent, self.cfg.monsterBornIds or {})
end

function StgBattleLogic:ChargeHeroSkill(slot, percent)
    local callback = self.callbacks.OnHeroSkillCharge
    return callback ~= nil and callback(slot, percent) == true
end

function StgBattleLogic:Update(dt)
    if self.fsm == nil or self.pendingGateChoices ~= nil then
        return
    end
    self:_UpdateTimedBuffs(dt)
    -- Play Stage 内部驱动 runner / waveSpawner，这里只推 FSM
    self.fsm:Update(dt)
end

--- 只有本次补给列出的三种效果可领取；先消耗请求，再执行奖励以防重入。
function StgBattleLogic:BeginGateChoice(effectIds)
    if self.pendingGateChoices ~= nil or self.result ~= Const.BattleResult.None
        or type(effectIds) ~= "table" or #effectIds ~= 3 then return false end
    local seen, choices = {}, {}
    for _, id in ipairs(effectIds) do
        if StgTriggerEnum.EffectTable[id] == nil or seen[id] then return false end
        seen[id] = true
        choices[#choices + 1] = id
    end
    self.pendingGateChoices = choices
    return true
end

function StgBattleLogic:ResolveGateChoice(effectId)
    for _, id in ipairs(self.pendingGateChoices or {}) do
        if id == effectId then
            self.pendingGateChoices = nil
            return self:ExecuteEffect(id, "choice")
        end
    end
    return false
end

-- UI permits this only when every offered reward has no effect on the current team.
function StgBattleLogic:SkipGateChoice()
    if self.pendingGateChoices == nil then return false end
    self.pendingGateChoices = nil
    return true
end

function StgBattleLogic:GetFireRateMultiplier()
    local buff = self.timedBuffs.haste
    return buff and buff.remaining > 0 and buff.value or 1
end

function StgBattleLogic:ApplyTimedBuff(buffId, duration, value)
    buffId = tostring(buffId or "")
    duration = math.max(0, tonumber(duration) or 0)
    if (buffId ~= "haste" and buffId ~= "freeze") or duration ~= duration
        or duration == math.huge or duration <= 0 then return false end
    local buff = self.timedBuffs[buffId] or { remaining = 0, value = value }
    buff.remaining = math.max(buff.remaining or 0, duration)
    buff.value = value
    self.timedBuffs[buffId] = buff
    if self.callbacks.OnTimedBuffChanged then self.callbacks.OnTimedBuffChanged(buffId, buff.remaining, value) end
    return true
end

function StgBattleLogic:_UpdateTimedBuffs(dt)
    dt = math.max(0, tonumber(dt) or 0)
    if dt <= 0 then return end
    for buffId, buff in pairs(self.timedBuffs) do
        buff.remaining = math.max(0, (buff.remaining or 0) - dt)
        if self.callbacks.OnTimedBuffChanged then self.callbacks.OnTimedBuffChanged(buffId, buff.remaining, buff.value) end
        if buff.remaining <= 0 then self.timedBuffs[buffId] = nil end
    end
end

function StgBattleLogic:GetBuffRemaining(buffId)
    local buff = self.timedBuffs[tostring(buffId or "")]
    return buff and math.max(0, buff.remaining or 0) or 0
end

function StgBattleLogic:IsEnemyFrozen()
    return self:GetBuffRemaining("freeze") > 0
end

--- ---------- 战斗数值（供门/机关触发） ----------

function StgBattleLogic:AddWingman(count)
    self.wingmanCount = math.max(0, self.wingmanCount + (tonumber(count) or 0))
    if self.callbacks.OnWingmanCountChanged then
        self.callbacks.OnWingmanCountChanged(self.wingmanCount)
    end
end

function StgBattleLogic:RemoveWingman(count)
    self:AddWingman(-(tonumber(count) or 0))
end

function StgBattleLogic:MultiplyWingman(factor)
    self.wingmanCount = math.floor(self.wingmanCount * (tonumber(factor) or 1))
    if self.callbacks.OnWingmanCountChanged then
        self.callbacks.OnWingmanCountChanged(self.wingmanCount)
    end
end

function StgBattleLogic:UpgradeWeapon(count)
    local before = self.weaponLevel
    self.weaponLevel = math.max(0, math.min(2, before + math.floor(tonumber(count) or 0)))
    if self.callbacks.OnWeaponChanged then self.callbacks.OnWeaponChanged(self.weaponLevel, before) end
end

function StgBattleLogic:UpgradePrimary(multiplier)
    local before = self.combatUpgrades.primary or 1
    self.combatUpgrades.primary = math.min(2, before * math.max(1, tonumber(multiplier) or 1))
    if self.callbacks.OnCombatUpgradeChanged then self.callbacks.OnCombatUpgradeChanged("primary", self.combatUpgrades.primary, before) end
end

function StgBattleLogic:UpgradeSecondary(multiplier)
    local before = self.combatUpgrades.secondary or 1
    self.combatUpgrades.secondary = math.min(2, before * math.max(1, tonumber(multiplier) or 1))
    if self.callbacks.OnCombatUpgradeChanged then self.callbacks.OnCombatUpgradeChanged("secondary", self.combatUpgrades.secondary, before) end
end

function StgBattleLogic:UpgradeHeroSkill(multiplier)
    local before = self.combatUpgrades.heroSkillCooldown or 1
    self.combatUpgrades.heroSkillCooldown = math.max(0.45, before * math.min(1, tonumber(multiplier) or 1))
    if self.callbacks.OnCombatUpgradeChanged then self.callbacks.OnCombatUpgradeChanged("heroSkillCooldown", self.combatUpgrades.heroSkillCooldown, before) end
end

function StgBattleLogic:SetWeaponMode(mode)
    if mode ~= "spread" and mode ~= "pierce" and mode ~= "homing" then return false end
    local before = self.weaponMode
    self.weaponMode = mode
    if self.callbacks.OnWeaponModeChanged then self.callbacks.OnWeaponModeChanged(mode, before) end
    return true
end

function StgBattleLogic:SetRouteChoice(route)
    if route ~= "mass" and route ~= "pierce" and route ~= "homing" then return false end
    local before = self.routeChoice
    self.routeChoice = route
    if route == "mass" then
        self:MultiplyWingman(2)
    elseif route == "pierce" then
        self:SetWeaponMode("pierce")
    else
        self:SetWeaponMode("homing")
    end
    if self.callbacks.OnRouteChoiceChanged then self.callbacks.OnRouteChoiceChanged(route, before) end
    return true
end

function StgBattleLogic:AddGold(count)
    self.gold = self.gold + (tonumber(count) or 0)
    if self.callbacks.OnGoldChanged then
        self.callbacks.OnGoldChanged(self.gold)
    end
end

--- 门/机关命中时按 effectId 执行效果
function StgBattleLogic:ExecuteEffect(effectId, source)
    local before = self.callbacks.OnEffectStarted and self.callbacks.OnEffectStarted()
    local ok = StgTriggerEnum.Execute(effectId, {
        AddWingman      = function(n) self:AddWingman(n) end,
        RemoveWingman   = function(n) self:RemoveWingman(n) end,
        AddGold         = function(n) self:AddGold(n) end,
        MultiplyWingman = function(k) self:MultiplyWingman(k) end,
        UpgradeWeapon  = function(n) self:UpgradeWeapon(n) end,
        SetWeaponMode  = function(mode) self:SetWeaponMode(mode) end,
        SetRouteChoice = function(route) self:SetRouteChoice(route) end,
        UpgradePrimary  = function(multiplier) self:UpgradePrimary(multiplier) end,
        UpgradeSecondary= function(multiplier) self:UpgradeSecondary(multiplier) end,
        UpgradeHeroSkill= function(multiplier) self:UpgradeHeroSkill(multiplier) end,
        RepairHull     = function(n)
            if self.callbacks.OnRepairHull then self.callbacks.OnRepairHull(n) end
        end,
        TimedHaste     = function(n) self:ApplyTimedBuff("haste", n, 1.6) end,
        FreezeEnemy    = function(n) self:ApplyTimedBuff("freeze", n, 0) end,
    })
    if ok and self.callbacks.OnEffectExecuted then self.callbacks.OnEffectExecuted(effectId, before, source or "gate") end
    return ok
end

--- ---------- 结算 ----------

--- 时间轴耗尽只结束刷怪；仍有首领时等待真实击毁回调。
function StgBattleLogic:OnBossDefeated()
    self.activeBossCount = math.max(0, self.activeBossCount - 1)
    if self.timelineFinished and self.activeBossCount == 0 then
        self:Win()
    end
end

function StgBattleLogic:Win()
    self:_Finish(Const.BattleResult.Win, self.callbacks.OnBattleWin)
end

function StgBattleLogic:Lose()
    self:_Finish(Const.BattleResult.Lose, self.callbacks.OnBattleLose)
end

function StgBattleLogic:Fail(result)
    result = result or Const.BattleResult.Lose
    if result == Const.BattleResult.LoadError then
        self:_Finish(result, function()
            if self.callbacks.OnLoadError then
                self.callbacks.OnLoadError(self.levelId or self.pendingLevelId)
            end
        end)
        return
    end
    self:_Finish(result, self.callbacks.OnBattleLose)
end

function StgBattleLogic:_Finish(result, cb)
    if self.result ~= Const.BattleResult.None then
        return
    end
    self.result = result
    self.pendingGateChoices = nil
    self.fsm:Switch(Const.BattleStage.Result, result)
    Logger.Log('#STG# 战斗结束 result=' .. tostring(result) .. ' levelId=' .. tostring(self.levelId))
    if cb then
        cb()
    end
end

--- ---------- 查询 ----------

function StgBattleLogic:GetWingmanCount() return self.wingmanCount end
function StgBattleLogic:GetWeaponLevel() return self.weaponLevel end
function StgBattleLogic:GetWeaponMode() return self.weaponMode or "spread" end
function StgBattleLogic:GetRouteChoice() return self.routeChoice or "balanced" end
function StgBattleLogic:GetPrimaryDamageMultiplier() return (self.combatUpgrades and self.combatUpgrades.primary) or 1 end
function StgBattleLogic:GetPrimaryFireRateMultiplier() return (self.combatUpgrades and self.combatUpgrades.primary) or 1 end
function StgBattleLogic:GetSecondaryDamageMultiplier() return (self.combatUpgrades and self.combatUpgrades.secondary) or 1 end
function StgBattleLogic:GetHeroSkillCooldownMultiplier() return (self.combatUpgrades and self.combatUpgrades.heroSkillCooldown) or 1 end
function StgBattleLogic:GetGold() return self.gold end
function StgBattleLogic:GetConfig() return self.cfg end
function StgBattleLogic:GetLevelId() return self.levelId end
function StgBattleLogic:GetResult() return self.result end
function StgBattleLogic:GetStage()
    if self.fsm == nil then return Const.BattleStage.None end
    return self.fsm.currStateName or Const.BattleStage.None
end
function StgBattleLogic:GetProgress()
    if self.runner == nil then return 0 end
    local d = self.runner:GetDuration()
    if d <= 0 then return 0 end
    return math.min(1, self.runner:GetTime() / d)
end

function StgBattleLogic:Destroy()
    if self.fsm ~= nil then
        self.fsm:Dispose()
        self.fsm = nil
    end
    self.cfg = nil
    self.runner = nil
    self.waveSpawner = nil
    if self.monsterManager ~= nil then
        self.monsterManager:Destroy()
        self.monsterManager = nil
    end
    self.monsterParent = nil
    self.callbacks = {}
    self.result = Const.BattleResult.None
    self.activeBossCount = nil
    self.timelineFinished = nil
    self.weaponLevel = nil
    self.weaponMode = nil
    self.routeChoice = nil
    self.timedBuffs = nil
    self.combatUpgrades = nil
    self.pendingGateChoices = nil
end

return StgBattleLogic
