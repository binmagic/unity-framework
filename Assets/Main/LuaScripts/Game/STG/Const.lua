---
--- STG 运行时常量
--- 字段枚举与 Assets/Editor/STG/Data/StgLevelEditorModel.cs 保持一致
--- 编辑器改枚举时同步本文件，详见 Docs/STG/STG导出格式_运行时字段对照表.md
---@class StgConst
local Const = {}

--- 数字门类型（StgTrapConfig.gateType）
Const.GateType = {
    Step    = "gate_step",     -- 打门累计伤害升级（对齐 barrel UpgradeableGate）
    Counter = "gate_counter",  -- 计数区间门（对齐 barrel UpgradeableGate2）
    Duet    = "gate_duet",     -- 双生门（对齐 barrel UpgradeableDuetGate）
}

--- 机关类型（StgTrapConfig.type）
Const.TrapType = {
    StaticObstacle  = "static_obstacle",
    Turret          = "turret",
    LaserGate       = "laser_gate",
    Destructible    = "destructible",
    MovingObstacle  = "moving_obstacle",
    SlowField       = "slow_field",
    DigitalGate     = "digital_gate",
}

--- 时间轴事件类型（StgTimelineEvent.type）
Const.TimelineEventType = {
    SpawnEnemyWave     = "spawn_enemy_wave",
    SpawnBoss          = "spawn_boss",
    SpawnTrap          = "spawn_trap",
    SpawnAreaStart     = "spawn_area_start",
    SpawnAreaStop      = "spawn_area_stop",
    DropDigitalGate    = "drop_digital_gate",
    SpawnItem          = "spawn_item",
    ChangeScrollSpeed  = "change_scroll_speed",
    ShowBanner         = "show_banner",
    PlayBgm            = "play_bgm",
    PauseEnemySpawn    = "pause_enemy_spawn",
    ResumeEnemySpawn   = "resume_enemy_spawn",
    LevelComplete      = "level_complete",
    GameOver           = "game_over",
    TriggerCutscene    = "trigger_cutscene",
}

--- 触发效果类型（门/机关命中后执行）
--- 10/20/30/40 是 STG 本地效果表；lw_trigger_item.type 是另一套（见 LwTriggerItemType）
Const.TriggerType = {
    AddWingman     = 10,  -- para = 数量
    RemoveWingman  = 20,  -- para = 数量
    AddGold        = 30,  -- para = 数量
    MultiplyWingman= 40,  -- para = 倍率
    UpgradeWeapon  = 50,  -- para = 档数
    RepairHull     = 60,  -- para = 护盾层数
    TimedHaste      = 70,
    FreezeEnemy     = 80,
    SetWeaponMode   = 90,
    SetRouteChoice  = 100,
    UpgradePrimary  = 110, -- 本局主炮伤害/射速强化
    UpgradeSecondary= 120, -- 本局副武器伤害/穿透强化
    UpgradeHeroSkill= 130, -- 本局英雄技能冷却强化
}

--- lw_trigger_item.type，数值对齐 LastZ TriggerEnum.EventType
--- STG 只执行其中能映射到僚机/金币的子集，其余打日志跳过
Const.LwTriggerItemType = {
    AddBuff        = 10,
    AddHero        = 40,   -- STG → 加僚机
    RemoveHero     = 50,   -- STG → 减僚机
    GetGoods       = 80,   -- STG → 加金币（para 第二段）
    ThreeChoices   = 90,
}

--- lw_monster_born.type，数值对齐 LastZ/barrel MonsterBornType
Const.MonsterBornType = {
    SingleMonster       = 1,
    BirthArea           = 2,
    BirthPoint          = 3,
    BuffTrigger         = 4,
    ResTrigger          = 5,
    BirthRound          = 6,
    Bucket              = 100,
    ArcheryTarget       = 101,
    TargetBuffGate      = 102,
    UpgradeableGate     = 103,
    RollerGate          = 104,
    BucketPercent       = 105,
    UpgradeableGate2    = 106,
    ResBarrelQueue      = 107,
    UpgradeableDuetGate = 112,
}

--- lw_monster.monster_type，数值对齐 LastZ Const.MonsterType（BucketTyre 为 barrel 扩展）
--- STG 第一版只表现 Normal/Bucket/门类，其余跳过
Const.MonsterType = {
    Normal          = 0,
    Boss            = 1,
    Elite           = 2,
    Junk            = 3,
    Table           = 6,
    Bucket          = 100,
    ArcheryTarget   = 101,
    TargetBuffGate  = 102,
    UpgradeableGate = 103,
    RollerGate      = 104,
    BucketPercent   = 105,
    RescueGirl      = 106,
    ShieldZombie    = 107,
    Static          = 109,
    BucketTyre      = 120,
}

--- 战斗阶段
Const.BattleStage = {
    None    = 0,
    Init    = 1,
    Load    = 2,
    Play    = 3,   -- 主玩法（时间轴驱动）
    Result  = 4,
}

--- 战斗结果
Const.BattleResult = {
    None      = 0,
    Win       = 1,
    Lose      = 2,
    LoadError = 3,  -- 关卡配置/资源加载失败，非玩家操作导致，UI 侧不能当败局结算
}

--- 资源路径约定
Const.LEVEL_JSON_DIR = "STG/Levels/"  -- Resources 下相对路径，文件名 = levelId .. ".json"

return Const
