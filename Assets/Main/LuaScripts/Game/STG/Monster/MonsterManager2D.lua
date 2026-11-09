---
--- STG 怪物子系统 — 2D 刷怪调度层
--- 迁移自 ParkourBattle/Monster/MonsterManager.lua 的核心职责：把 Monster2DBase 这批零件
--- （Impl/*2D 具体怪物、Gate/*2D 门、GenMonsterTaskBase2D 刷怪任务）串起来——按配表读出生点，
--- 按视野距离决定何时创建/销毁，分帧创建避免卡顿，按类型分发到具体类，维护 task 列表，
--- 处理箭塔击碎/百分比木桶伤害驱动门解锁等跨对象协作。
---
--- 不接入 StgBattleLogic：现有 timeline+波次刷怪体系（StgWaveSpawner）保持不变，两套刷怪
--- 范式如何共存是后续架构决策，不在本次迁移范围内。驱动坐标（视野/卷轴纵坐标）由外部
--- 每帧传入 Update(dt, viewY)，不内置坐标来源依赖，保持模块独立可测试。
---
--- 不迁移塔防模式（原版 UpdateDefense*）：space 当前没有对应的逆向关卡玩法概念。
---
--- 用法：
---   local mgr = MonsterManager2D.New(parentTransform, bornIdList)
---   mgr:Update(dt, viewY)   -- 每帧调用
---   mgr:Destroy()
---
---@class MonsterManager2D
local MonsterManager2D = BaseClass("MonsterManager2D")

local Const = require "Game.STG.Const"
local MonsterBornUtil = require "DataCenter.PveMonster.MonsterBornUtil"
local StgGateParaUtil = require "Game.STG.DataCenter.StgGateParaUtil"
local GenMonsterTaskBase2D = require "Game.STG.Monster.GenMonsterTaskBase2D"

local BornType = Const.MonsterBornType
local MonsterType = Const.MonsterType

local ViewDisForward = 60
local ViewDisBack = 30
local ViewDisBackForGate = 5
local CreateCountPerFrame = 10

local HP_STAT_ID = 50006       -- HeroEffectDefine.HealthPoint
local HP_ADD_RATE_STAT_ID = 75050 -- HeroEffectDefine.HpAddRate
local DEFAULT_HP = 100
local DEFAULT_SPEED = 200
local SPEED_TO_PIXEL = 40      -- lw_monster.move_speed 是 3D 世界单位/秒，换算成 UnitLayer 像素/秒

--- @param parentTransform userdata UI 父节点，所有怪物/门的 GameObject 都挂在它下面
--- @param bornIdList number[] lw_monster_born 的 id 列表（对齐 aps_pve_level_old.farm_monster 解析结果）
function MonsterManager2D:__init(parentTransform, bornIdList)
    self.parentTransform = parentTransform
    self.allMonster = {}    -- guid -> monster，全部存活对象（含门/拾取件）
    self.showList = {}      -- guid -> monster，当前在场上显示的（等同 allMonster，对齐原版两个表并存的习惯）
    self.farmMonster = {}   -- 固定点位，等视野接近才创建
    self.waitCreate = {}    -- 已到触发距离、等分帧创建
    self.triggerEvent = {}  -- { line=number, born=table }，视野越过 line 才生成刷怪任务
    self.tasks = {}         -- taskId -> GenMonsterTaskBase2D
    self.taskGuid = 0
    self.monsterGuid = 0

    self.unActiveBuffGateList = {}  -- 等待箭塔击碎计数解锁的 TargetBuffGate2D 队列
    self.rollerGateList = {}        -- 等待百分比木桶伤害解锁的 TriggerRollerGate2D 队列
    self.archeryTargetCounter = 0
    self.percentBucketDamageRecord = {}

    for _, bornId in ipairs(bornIdList or {}) do
        local born = MonsterBornUtil.GetBorn(bornId)
        if born == nil then
            goto continue
        end

        if born.kind == MonsterBornUtil.Kind.TriggerLine then
            local spl = string.split(born.para or "", "|")
            table.insert(self.triggerEvent, { line = tonumber(spl[1]) or 0, born = born })
        else
            table.insert(self.farmMonster, born)
        end

        ::continue::
    end
end

function MonsterManager2D:_NextGuid()
    self.monsterGuid = self.monsterGuid + 1
    return self.monsterGuid
end

--- 每帧推进：固定点刷新 + 视野触发任务生成 + task 推进 + 全部怪物 Update
--- @param dt number
--- @param viewY number 当前视野/卷轴纵坐标，决定固定点怪物何时创建/销毁、触发任务何时生成
function MonsterManager2D:Update(dt, viewY)
    self:_UpdateFixPointMonster(viewY)
    self:_UpdateTrigger(viewY)
    self:_UpdateTask(dt, viewY)
    self:_UpdateAllMonster(dt)
end

--- 按视野距离决定固定点怪物何时进入待创建队列、何时销毁；分帧创建避免同帧创建过多卡顿
--- 门和拾取件共用更短的回收距离（对齐 LastZ TriggerBase:__init 里 isTriggerGate=true 的语义，
--- 原版拾取件 TriggerGoods 也继承 TriggerBase，和门用同一个回收距离，不是只有门才算）
function MonsterManager2D:_IsGateBorn(born)
    return born.kind == MonsterBornUtil.Kind.Gate or born.kind == MonsterBornUtil.Kind.Pickup
end

--- 原样对齐 MonsterManager:UpdateFixPointMonster 的三段式逻辑
function MonsterManager2D:_UpdateFixPointMonster(viewY)
    for k, born in pairs(self.farmMonster) do
        if born.y - viewY < ViewDisForward then
            table.insert(self.waitCreate, born)
            self.farmMonster[k] = nil
        end
    end

    for guid, monster in pairs(self.showList) do
        local dis = monster.isGate and ViewDisBackForGate or ViewDisBack
        if viewY - monster.bornY > dis then
            self:RemoveMonster(guid)
        end
    end

    for k, born in pairs(self.waitCreate) do
        local dis = self:_IsGateBorn(born) and ViewDisBackForGate or ViewDisBack
        if viewY - born.y > dis then
            self.waitCreate[k] = nil
        end
    end

    local count = 0
    for k, born in pairs(self.waitCreate) do
        self.waitCreate[k] = nil
        local monster = self:_CreateFarmMonster(born)
        if monster ~= nil then
            monster.bornY = born.y
            self.allMonster[monster.guid] = monster
            self.showList[monster.guid] = monster
            count = count + 1
        end

        if count > CreateCountPerFrame then
            break
        end
    end
end

--- 视野越过触发线即生成一个 GenMonsterTaskBase2D 刷怪任务（原样对齐 MonsterManager:UpdateTrigger）
function MonsterManager2D:_UpdateTrigger(viewY)
    for k, trigger in pairs(self.triggerEvent) do
        if viewY >= trigger.line then
            local task = GenMonsterTaskBase2D.New(self, trigger.born)
            self:AddTask(task)
            self.triggerEvent[k] = nil
        end
    end
end

function MonsterManager2D:_UpdateTask(dt, viewY)
    for _, task in pairs(self.tasks) do
        task:Update(dt, 0, viewY)
    end
end

function MonsterManager2D:_UpdateAllMonster(dt)
    for _, monster in pairs(self.allMonster) do
        if monster.Update ~= nil then
            monster:Update(dt)
        end
    end
end

--- ---------- 创建分发：born.type → 具体怪物/门/拾取件 ----------
--- 原样对齐 MonsterManager:CreateFarmMonster 的分支结构

function MonsterManager2D:_CreateFarmMonster(born)
    local bornType = born.type

    if bornType == BornType.SingleMonster
        or bornType == BornType.Bucket
        or bornType == BornType.BucketPercent
        or bornType == BornType.ArcheryTarget then
        local metaId = MonsterBornUtil.RollWeighted(born.monster)
        if metaId == nil then
            return nil
        end
        return self:CreateMonster(born.x, born.y, metaId, born.id, born)

    elseif bornType == BornType.BuffTrigger or bornType == BornType.ResTrigger then
        return self:_CreatePickup(born)

    elseif bornType == BornType.TargetBuffGate then
        return self:_CreateTargetBuffGate(born)

    elseif bornType == BornType.RollerGate then
        return self:_CreateRollerGate(born)

    elseif bornType == BornType.UpgradeableGate
        or bornType == BornType.UpgradeableGate2
        or bornType == BornType.UpgradeableDuetGate then
        return self:_CreateUpgradeableGate(born)
    end

    Logger.LogError("#STG# MonsterManager2D 不支持的 born.type=" .. tostring(bornType) .. " bornId=" .. tostring(born.id))
    return nil
end

--- 对齐 LastZ MonsterObj：curBlood = property[50006] * (1 + property[75050])
local function GetMonsterHp(meta)
    local prop = meta.property
    if type(prop) ~= "table" then
        return DEFAULT_HP
    end
    local base = tonumber(prop[HP_STAT_ID]) or 0
    local hp = base * (1 + (tonumber(prop[HP_ADD_RATE_STAT_ID]) or 0))
    return hp > 0 and hp or DEFAULT_HP
end

--- 对齐 LastZ CommonAIMonster:GetMoveSpeed：move_speed * born.para2（para2 为空按 1）
local function GetMonsterSpeed(meta, born)
    local speed = (tonumber(meta.move_speed) or 0) * ((born and tonumber(born.para2)) or 1)
    if speed <= 0.1 then
        return DEFAULT_SPEED
    end
    return speed * SPEED_TO_PIXEL
end

--- 按 monster_type 分发到具体 Impl/*2D 类（原样对齐 MonsterManager:CreateMonster）
--- @param x number
--- @param y number
--- @param metaId number lw_monster id
--- @param bornId number 出生点 id，供上层按需回查
--- @param born table|nil MonsterBornUtil.GetBorn 的结果，移速倍率读 born.para2
--- @return table|nil monster
function MonsterManager2D:CreateMonster(x, y, metaId, bornId, born)
    local meta = DataCenter.PveMonsterTemplateManager:GetTemplate(metaId)
    if meta == nil then
        Logger.LogError("#STG# MonsterManager2D CreateMonster 找不到 metaId=" .. tostring(metaId))
        return nil
    end

    local hp = GetMonsterHp(meta)
    local speed = GetMonsterSpeed(meta, born)
    local monster = nil

    -- Junk→ColliderMonster(2D)、Static→DecorateMonster(2D)，对齐 LastZ MonsterManager:CreateMonster
    -- 原版两种类型分别映射到不同的具体类（Junk 有血量/距离触发动画，Static 是纯展示空壳），
    -- 不能都映射到同一个类
    if meta.monster_type == MonsterType.Junk then
        local ColliderMonster2D = require "Game.STG.Monster.Impl.ColliderMonster2D"
        monster = ColliderMonster2D.New(self.parentTransform, x, y, { hp = hp, spritePath = meta.icon })

    elseif meta.monster_type == MonsterType.Static then
        local DecorateMonster2D = require "Game.STG.Monster.Impl.DecorateMonster2D"
        monster = DecorateMonster2D.New(self.parentTransform, x, y, { spritePath = meta.icon })

    elseif meta.monster_type == MonsterType.Table then
        local TableMonster2D = require "Game.STG.Monster.Impl.TableMonster2D"
        monster = TableMonster2D.New(self.parentTransform, x, y, { hp = hp, deathEventId = meta.death_trigger_item })

    elseif meta.monster_type == MonsterType.Bucket then
        local Bucket2D = require "Game.STG.Monster.Impl.Bucket2D"
        monster = Bucket2D.New(self.parentTransform, x, y, { hpMin = hp, hpMax = hp, dropId = meta.gold })

    elseif meta.monster_type == MonsterType.BucketTyre then
        local BucketTyre2D = require "Game.STG.Monster.Impl.BucketTyre2D"
        monster = BucketTyre2D.New(self.parentTransform, x, y, { hpMin = hp, hpMax = hp, dropId = meta.gold })

    elseif meta.monster_type == MonsterType.BucketPercent then
        local BucketPercent2D = require "Game.STG.Monster.Impl.BucketPercent2D"
        monster = BucketPercent2D.New(self.parentTransform, x, y, {
            hpMin = hp, hpMax = hp, dropId = meta.gold,
            onPercentAttacked = function(hurt, bucket) self:OnAttackPercentBucket(bucket.guid, hurt) end,
        })

    elseif meta.monster_type == MonsterType.ArcheryTarget then
        local ArcheryTarget2D = require "Game.STG.Monster.Impl.ArcheryTarget2D"
        monster = ArcheryTarget2D.New(self.parentTransform, x, y, {
            onSubDestroyed = function() self:OnDestroyArcheryTarget() end,
        })

    elseif meta.monster_type == MonsterType.RescueGirl then
        local RescueNpc2D = require "Game.STG.Monster.Impl.RescueNpc2D"
        monster = RescueNpc2D.New(self.parentTransform, x, y, { targetY = y, speed = speed })

    elseif meta.monster_type == MonsterType.ShieldZombie then
        -- 对齐 LastZ ShieldZombie：护盾值 = lw_monster.param
        local ShieldZombie2D = require "Game.STG.Monster.Impl.ShieldZombie2D"
        monster = ShieldZombie2D.New(self.parentTransform, x, y, { hp = hp, speed = speed, shieldValue = tonumber(meta.param) or 0 })

    elseif meta.monster_type == MonsterType.Normal
        or meta.monster_type == MonsterType.Boss
        or meta.monster_type == MonsterType.Elite then
        monster = self:_CreateZombie(x, y, hp, speed, meta)

    else
        Logger.LogError("#STG# MonsterManager2D 尚未支持的 monster_type=" .. tostring(meta.monster_type))
        return nil
    end

    if monster ~= nil then
        monster.guid = self:_NextGuid()
        monster.bornId = bornId
        monster.monsterMeta = meta
    end
    return monster
end

--- 按 monster_ai 分发到具体僵尸类，数值对齐 LastZ/barrel Const.MonsterAIType：
--- 0 默认、1 顶雷、2 电锯（LastZ 原有），3 推车、4 生化（barrel 扩展，lw_monster 里 space 独有的怪在用）。
--- 默认 AI 对应 LastZ CommonAIMonster，这里用 Zombie2DBase 承接。
--- PoliceOfficeBigBoss 在 LastZ 不是 AI 类型，而是 barrel_police_boss_run.k4 指定的怪物 id。
local MonsterAIType = {
    Default       = 0,
    BombTopZombie = 1,
    SawZombie     = 2,
    PushCarZombie = 3,
    BioZombie     = 4,
}
MonsterManager2D.MonsterAIType = MonsterAIType

local function GetPoliceBigBossId()
    if LuaEntry == nil or LuaEntry.DataConfig == nil then
        return nil
    end
    return LuaEntry.DataConfig:TryGetNum("barrel_police_boss_run", "k4")
end

function MonsterManager2D:_CreateZombie(x, y, hp, speed, meta)
    local cfg = { hp = hp, speed = speed, attackRange = meta.alert_range or 40, attackCooldownSec = 1, spritePath = meta.icon }

    if self.policeBigBossId == nil then
        self.policeBigBossId = GetPoliceBigBossId() or false
    end
    if self.policeBigBossId and meta.id == self.policeBigBossId then
        local PoliceOfficeBigBoss2D = require "Game.STG.Monster.Impl.PoliceOfficeBigBoss2D"
        return PoliceOfficeBigBoss2D.New(self.parentTransform, x, y, cfg)
    end

    local ai = tonumber(meta.monster_ai) or MonsterAIType.Default
    if ai == MonsterAIType.Default then
        local Zombie2DBase = require "Game.STG.Monster.Zombie2DBase"
        return Zombie2DBase.New(self.parentTransform, x, y, cfg)
    elseif ai == MonsterAIType.SawZombie then
        local SawZombie2D = require "Game.STG.Monster.Impl.SawZombie2D"
        return SawZombie2D.New(self.parentTransform, x, y, cfg)
    elseif ai == MonsterAIType.BombTopZombie then
        local BombTopZombie2D = require "Game.STG.Monster.Impl.BombTopZombie2D"
        return BombTopZombie2D.New(self.parentTransform, x, y, cfg)
    elseif ai == MonsterAIType.PushCarZombie then
        local PushCarZombie2D = require "Game.STG.Monster.Impl.PushCarZombie2D"
        return PushCarZombie2D.New(self.parentTransform, x, y, cfg)
    elseif ai == MonsterAIType.BioZombie then
        local BioZombie2D = require "Game.STG.Monster.Impl.BioZombie2D"
        return BioZombie2D.New(self.parentTransform, x, y, cfg)
    end

    Logger.LogError("#STG# MonsterManager2D 尚未支持的 monster_ai=" .. tostring(meta.monster_ai))
    return nil
end

--- ---------- 门 / 拾取件创建 ----------

function MonsterManager2D:_CreatePickup(born)
    local rewardId = MonsterBornUtil.RollWeighted(born.buff_item)
    if rewardId == nil then
        return nil
    end
    local PickupTrigger2D = require "Game.STG.Monster.Gate.PickupTrigger2D"
    local monster = PickupTrigger2D.New(self.parentTransform, born.x, born.y, { rewardId = rewardId })
    monster.guid = self:_NextGuid()
    monster.isGate = true
    return monster
end

--- 需要击碎目标靶解锁的 buff 门：born.para 第二段是解锁所需靶块计数（对齐原版 activeCondition 语义）
function MonsterManager2D:_CreateTargetBuffGate(born)
    local effectId = MonsterBornUtil.RollWeighted(born.buff_item)
    if effectId == nil then
        return nil
    end
    local spl = string.split(born.para or "", "|")
    local activeCondition = tonumber(spl[2]) or 0

    local TargetBuffGate2D = require "Game.STG.Monster.Gate.TargetBuffGate2D"
    local monster = TargetBuffGate2D.New(self.parentTransform, born.x, born.y, {
        activeCondition = activeCondition,
        effectId = effectId,
    })
    monster.guid = self:_NextGuid()
    monster.isGate = true

    if not monster:IsAlreadyActive() then
        table.insert(self.unActiveBuffGateList, monster)
    end
    return monster
end

--- 需要指定百分比木桶累计受击伤害达标解锁的门：born.para2 是 "bucketBornId|damage"
function MonsterManager2D:_CreateRollerGate(born)
    local effectId = MonsterBornUtil.RollWeighted(born.buff_item)
    if effectId == nil then
        return nil
    end
    local spl = string.split(born.para2 or "", "|")
    local targetBucketId = tonumber(spl[1])
    local requiredDamage = tonumber(spl[2]) or 0

    local TriggerRollerGate2D = require "Game.STG.Monster.Gate.TriggerRollerGate2D"
    local monster = TriggerRollerGate2D.New(self.parentTransform, born.x, born.y, {
        targetBucketId = targetBucketId,
        requiredDamage = requiredDamage,
        effectId = effectId,
    })
    monster.guid = self:_NextGuid()
    monster.isGate = true

    if not monster:IsAlreadyActive() then
        table.insert(self.rollerGateList, monster)
    end
    return monster
end

--- 阶梯/区间/双生三种升级门，按 born.type 二次分流（对齐 StgLevelFromPve.GateTypeOf 的映射关系）
---
--- 注意 UpgradeableGate（阶梯门）不能复用 StgGateParaUtil.DecodeStep：那是 Entity/Gate/StgGateStep
--- （已接入的旧数字门系统）的语义，"threshold" 是累计伤害阈值。而 LastZ 原版
--- UpgradeableGate:__init 里 `self.para[self.index][1]` 是"每一档独立的血量"（打完这一档的血量
--- 才 TryUpgrade 切下一档，不是累计伤害达到某个阈值），UpgradeableGate2D.tiers 的 hp 字段就是
--- 对齐这个"每档独立血量"语义。两者格式字符串长得一样（"数字|效果id;..."）但数值含义不同，
--- 借用 DecodeStep 会把"每档血量"误读成"累计阈值"，门会变得异常耐打。所以阶梯门单独按
--- "数字|效果id;..." 逐项拆，不经过 StgGateParaUtil。
--- CounterGate2D/DuetGate2D 走 UpgradeableGate2/UpgradeableDuetGate 分支，语义是"累计计数落在
--- 哪个区间"，和 Entity/Gate/StgGateCounter 的 DecodeCounter 语义一致，可以放心复用。
function MonsterManager2D:_CreateUpgradeableGate(born)
    if born.type == BornType.UpgradeableGate then
        local tiers = {}
        for entry in string.gmatch(born.para or "", "[^;]+") do
            local hp, effectId = string.match(entry, "^([^|]+)|(.+)$")
            if hp ~= nil then
                table.insert(tiers, { hp = tonumber(hp) or 1, effectId = effectId })
            end
        end
        local UpgradeableGate2D = require "Game.STG.Monster.Gate.UpgradeableGate2D"
        local monster = UpgradeableGate2D.New(self.parentTransform, born.x, born.y, { tiers = tiers })
        monster.guid = self:_NextGuid()
        monster.isGate = true
        return monster

    elseif born.type == BornType.UpgradeableGate2 then
        local ranges = StgGateParaUtil.DecodeCounter(born.para)
        local CounterGate2D = require "Game.STG.Monster.Gate.CounterGate2D"
        local monster = CounterGate2D.New(self.parentTransform, born.x, born.y, { ranges = ranges })
        monster.guid = self:_NextGuid()
        monster.isGate = true
        return monster

    elseif born.type == BornType.UpgradeableDuetGate then
        local leftRanges = StgGateParaUtil.DecodeCounter(born.para)
        local rightRanges = StgGateParaUtil.DecodeCounter(born.para2)
        local DuetGate2D = require "Game.STG.Monster.Gate.DuetGate2D"
        local monster = DuetGate2D.New(self.parentTransform, born.x, born.y, {
            leftRanges = leftRanges, rightRanges = rightRanges,
        })
        monster.guid = self:_NextGuid()
        monster.isGate = true
        return monster
    end

    return nil
end

--- ---------- 跨对象协作：箭塔击碎 / 百分比木桶伤害 驱动门解锁 ----------
--- 原样对齐 MonsterManager:OnDestroyArcheryTarget / OnAttackPercentBucket

function MonsterManager2D:OnDestroyArcheryTarget()
    self.archeryTargetCounter = self.archeryTargetCounter + 1
    local firstGate = self.unActiveBuffGateList[1]
    if firstGate == nil then
        return
    end

    if firstGate:TryUnlock(self.archeryTargetCounter) then
        table.remove(self.unActiveBuffGateList, 1)
        self.archeryTargetCounter = 0
    end
end

function MonsterManager2D:OnAttackPercentBucket(bucketGuid, hurt)
    local origin = self.percentBucketDamageRecord[bucketGuid] or 0
    local total = origin + hurt
    self.percentBucketDamageRecord[bucketGuid] = total

    local gate = self.rollerGateList[1]
    if gate == nil then
        return
    end

    if gate:OnTargetBucketAttacked(bucketGuid, total) then
        table.remove(self.rollerGateList, 1)
    end
end

--- ---------- task 列表管理（原样对齐 MonsterManager:AddTask/RemoveTask） ----------

function MonsterManager2D:AddTask(task)
    self.taskGuid = self.taskGuid + 1
    task.id = self.taskGuid
    self.tasks[self.taskGuid] = task
end

function MonsterManager2D:RemoveTask(task)
    if self.tasks[task.id] == nil then
        return
    end
    self.tasks[task.id] = nil
end

--- ---------- 查询 / 移除 / 冻结 ----------

function MonsterManager2D:GetMonsterCount()
    local cnt = 0
    for _, monster in pairs(self.allMonster) do
        if monster ~= nil and not monster:IsDead() then
            cnt = cnt + 1
        end
    end
    return cnt
end

function MonsterManager2D:GetMonster(guid)
    return self.showList[guid]
end

function MonsterManager2D:RemoveMonster(guid)
    local monster = self.showList[guid]
    if monster ~= nil then
        monster:Destroy()
    end
    self.showList[guid] = nil
    self.allMonster[guid] = nil
end

function MonsterManager2D:FreezeAllMonsters()
    for _, monster in pairs(self.allMonster) do
        if monster.Freeze ~= nil then
            monster:Freeze()
        end
    end
end

function MonsterManager2D:UnFreezeAllMonsters()
    for _, monster in pairs(self.allMonster) do
        if monster.UnFreeze ~= nil then
            monster:UnFreeze()
        end
    end
end

function MonsterManager2D:Destroy()
    for _, monster in pairs(self.allMonster) do
        monster:Destroy()
    end
    self.allMonster = nil
    self.showList = nil
    self.farmMonster = nil
    self.waitCreate = nil
    self.triggerEvent = nil
    self.tasks = nil
    self.unActiveBuffGateList = nil
    self.rollerGateList = nil
    self.percentBucketDamageRecord = nil
end

return MonsterManager2D
