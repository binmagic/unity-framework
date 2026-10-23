---
--- 把 aps_pve_level_old.farm_monster + lw_monster_born 转成 STG 运行时 cfg
--- 结构对齐 StgLevelConfig.Load 的返回值，可直接喂给 StgBattleLogic
---@class StgLevelFromPve
local StgLevelFromPve = {}

local Const = require "Game.STG.Const"
local StgGateParaUtil = require "Game.STG.DataCenter.StgGateParaUtil"
local MonsterBornUtil = require "DataCenter.PveMonster.MonsterBornUtil"

local MAP_CENTER_X = 36
local MAP_HALF_W = 10
local SPAWN_INTERVAL = 3
local HP_STAT_ID = 50006
local DEFAULT_HP = 100
local DEFAULT_SPEED = 200
local SPAWN_TOP_Y = 900
local SPEED_Z_TO_BASE = 150
local DEFAULT_SPEED_Z = 2
local DEFAULT_SPEED_X = 20

local function ClampOffsetX(worldX)
    local x = ((tonumber(worldX) or MAP_CENTER_X) - MAP_CENTER_X) / MAP_HALF_W
    if x < -1 then return -1 end
    if x > 1 then return 1 end
    return x
end

local function GetMonsterHp(metaId)
    local mgr = DataCenter.PveMonsterTemplateManager
    if mgr == nil then
        return DEFAULT_HP
    end
    local template = mgr:GetTemplate(metaId)
    if template == nil then
        return DEFAULT_HP
    end
    local prop = template.property
    if type(prop) == "table" then
        local hp = tonumber(prop[HP_STAT_ID])
        if hp ~= nil and hp > 0 then
            return hp
        end
    end
    local hp = tonumber(template.hp)
    if hp ~= nil and hp > 0 then
        return hp
    end
    return DEFAULT_HP
end

local function GetMonsterSpeed(metaId)
    local mgr = DataCenter.PveMonsterTemplateManager
    if mgr == nil then
        return DEFAULT_SPEED
    end
    local template = mgr:GetTemplate(metaId)
    if template == nil then
        return DEFAULT_SPEED
    end
    local speed = tonumber(template.move_speed)
    if speed ~= nil and speed > 0 then
        -- barrel 是世界单位/秒，STG 用像素/秒；第一版只取正数并给下限
        return math.max(80, speed * 40)
    end
    return DEFAULT_SPEED
end

local function GateTypeOf(bornType)
    if bornType == Const.MonsterBornType.UpgradeableGate2 then
        return Const.GateType.Counter
    end
    if bornType == Const.MonsterBornType.UpgradeableDuetGate then
        return Const.GateType.Duet
    end
    return Const.GateType.Step
end

local function SpeedZToBase(speedZ)
    speedZ = tonumber(speedZ) or 0
    if speedZ <= 0 then
        speedZ = DEFAULT_SPEED_Z
    end
    return speedZ * SPEED_Z_TO_BASE
end

local function ApplyScrollFromLevel(cfg, level, levelId)
    local speedZ = DEFAULT_SPEED_Z
    local speedX = DEFAULT_SPEED_X
    local line = LocalController:instance():getLine(TableName.PVELevelOld, levelId)
    if line ~= nil then
        speedZ = tonumber(line:getValue("speed_z")) or speedZ
        speedX = tonumber(line:getValue("speed_x")) or speedX
    end
    local base = SpeedZToBase(speedZ)
    cfg.basicScroll.baseSpeed = base
    cfg.basicScroll.speedMultiplier = 1
    cfg.basicScroll.rampUpTime = 0
    cfg.basicScroll.rampUpTargetSpeed = base
    cfg.speedZ = speedZ
    cfg.speedX = speedX
end

local function splitTimes(raw)
    local result = {}
    if raw == nil or raw == "" then
        return result
    end
    for _, token in ipairs(string.split(tostring(raw), "|")) do
        local n = tonumber(token)
        if n ~= nil then
            table.insert(result, n)
        end
    end
    return result
end

local function splitPipe(raw)
    local result = {}
    if raw == nil or raw == "" then
        return result
    end
    for _, token in ipairs(string.split(tostring(raw), "|")) do
        if token ~= nil and token ~= "" then
            table.insert(result, token)
        end
    end
    return result
end

local function looksLikeAssetPath(raw)
    if raw == nil or raw == "" then
        return false
    end
    return string.find(tostring(raw), "Assets/", 1, true) ~= nil
end

local function looksLikeScatterRules(raw)
    if raw == nil or raw == "" then
        return false
    end
    local s = tostring(raw)
    return string.find(s, ";", 1, true) ~= nil or string.find(s, "Assets/", 1, true) ~= nil
end

local function parseScatterRules(raw, into)
    if raw == nil or raw == "" then
        return
    end
    for _, token in ipairs(string.split(tostring(raw), ";")) do
        if token ~= nil and token ~= "" then
            local f = string.split(token, "|")
            table.insert(into, {
                ruleName = f[1] or "",
                prefabPath = f[2] or "",
                weight = tonumber(f[3]) or 1,
                sizeRangeMin = tonumber(f[4]) or 1,
                sizeRangeMax = tonumber(f[5]) or 1,
                allowPartialOffscreen = (f[6] ~= "0"),
            })
        end
    end
end

-- 导表 index 偶发多出 background_id 列，getValue 会整表错位。
-- 先按列名读；读到的值不像该字段时，再扫整行按内容识别。
local function DecodeBackgroundLayer(row)
    local layer = {
        layerId = tostring(row:getValue("layerId") or ""),
        layerName = tostring(row:getValue("layerName") or ""),
        layerType = tostring(row:getValue("layerType") or "parallax"),
        orderInLayer = tonumber(row:getValue("orderInLayer")) or 0,
        speedCoefficient = tonumber(row:getValue("speedCoefficient")) or 1,
        useTileLoop = (tonumber(row:getValue("useTileLoop")) or 0) ~= 0,
        tileSpritePaths = splitPipe(row:getValue("tileSpritePaths")),
        enableScatterSpawn = (tonumber(row:getValue("enableScatterSpawn")) or 0) ~= 0,
        scatterIntervalMin = 1,
        scatterIntervalMax = 2,
        scatterMaxActive = tonumber(row:getValue("scatterMaxActive")) or 6,
        scatterOverlapCheckRadius = tonumber(row:getValue("scatterOverlapCheckRadius")) or 150,
        scatterSpawnYOffset = tonumber(row:getValue("scatterSpawnYOffset")) or 100,
        scatterRules = {},
    }
    parseScatterRules(row:getValue("scatterRules"), layer.scatterRules)

    local cells = row._lineData
    if type(cells) == "table" then
        if looksLikeAssetPath(layer.layerId) then
            layer.layerId = ""
        end
        if looksLikeAssetPath(layer.layerName) then
            layer.layerName = ""
        end
        if looksLikeAssetPath(layer.layerType) or tonumber(layer.layerType) ~= nil then
            layer.layerType = "parallax"
        end
        if looksLikeAssetPath(row:getValue("useTileLoop")) or looksLikeAssetPath(row:getValue("tileSpritePaths")) then
            layer.tileSpritePaths = {}
            layer.scatterRules = {}
            for i = 1, #cells do
                local cell = cells[i]
                if looksLikeAssetPath(cell) and looksLikeScatterRules(cell) then
                    parseScatterRules(cell, layer.scatterRules)
                elseif looksLikeAssetPath(cell) then
                    layer.tileSpritePaths = splitPipe(cell)
                end
            end
            layer.useTileLoop = #layer.tileSpritePaths > 0
            layer.enableScatterSpawn = #layer.scatterRules > 0
        end
    end

    if layer.layerType == "" then
        layer.layerType = "parallax"
    end
    local interval = splitPipe(row:getValue("scatterInterval"))
    if interval[1] ~= nil then
        layer.scatterIntervalMin = tonumber(interval[1]) or layer.scatterIntervalMin
    end
    if interval[2] ~= nil then
        layer.scatterIntervalMax = tonumber(interval[2]) or layer.scatterIntervalMax
    end
    if layer.useTileLoop == false and #layer.tileSpritePaths > 0 then
        layer.useTileLoop = true
    end
    if layer.enableScatterSpawn == false and #layer.scatterRules > 0 then
        layer.enableScatterSpawn = true
    end
    return layer
end

local function LoadBackgroundLayers(ids)
    local list = {}
    if ids == nil then
        return list
    end
    if TableName.STGLevelBackground == nil then
        Logger.LogError("#STG# TableName.STGLevelBackground 未注册，无法读 stg_level_backgroup")
        return list
    end
    local ctrl = LocalController:instance()
    if ctrl == nil then
        Logger.LogError("#STG# LocalController 为空，无法读背景层表")
        return list
    end
    for _, layerTableId in ipairs(ids) do
        if tonumber(layerTableId) ~= nil and tonumber(layerTableId) > 0 then
            local row = ctrl:getLine(TableName.STGLevelBackground, layerTableId)
            if row ~= nil then
                table.insert(list, DecodeBackgroundLayer(row))
            else
                Logger.LogError("#STG# stg_level_backgroup 没有 id=" .. tostring(layerTableId)
                    .. "（请确认已导表到 LuaDatatable/stg_level_backgroup.lua）")
            end
        end
    end
    return list
end

local function ApplyLevelPresentation(cfg, levelId, fallbackDuration)
    cfg.timeline.duration = fallbackDuration
    local line = LocalController:instance():getLine(TableName.PVELevelOld, levelId)
    if line == nil then
        return
    end
    local duration = tonumber(line:getValue("duration")) or 0
    if duration > 0 then
        cfg.timeline.duration = duration
    end
    local times = splitTimes(line:getValue("event_times"))
    local n = math.min(#times, #cfg.timeline.events)
    for i = 1, n do
        cfg.timeline.events[i].time = times[i]
    end
    local backgroundIds = splitTimes(line:getValue("background_id"))
    if #backgroundIds > 0 then
        cfg.backgroundLayers = LoadBackgroundLayers(backgroundIds)
        Logger.Log("#STG# 背景层 levelId=" .. tostring(levelId)
            .. " ids=" .. tostring(line:getValue("background_id"))
            .. " loaded=" .. #cfg.backgroundLayers)
        return
    end
    local raw = line:getValue("background_json")
    if raw ~= nil and raw ~= "" then
        local ok, decoded = pcall(CommonUtil.JsonDecode, raw)
        if ok and type(decoded) == "table" then
            local StgLevelConfig = require "Game.STG.DataCenter.StgLevelConfig"
            local arr = decoded
            if decoded[1] == nil and decoded.layerId ~= nil then
                arr = { decoded }
            end
            cfg.backgroundLayers = StgLevelConfig.ParseBackgroundLayers(arr)
        else
            Logger.Log("#STG# background_json 解析失败 levelId=" .. tostring(levelId))
        end
    end
end

local function BuildEmptyCfg(levelId, levelName)
    return {
        version = "1.0",
        levelId = tostring(levelId),
        levelName = levelName or "",
        description = "",
        seed = 0,
        basicScroll = {
            baseSpeed = 300,
            speedMultiplier = 1,
            rampUpTime = 0,
            rampUpTargetSpeed = 300,
        },
        backgroundLayers = {},
        objectPool = {
            backgroundLayerPoolSize = 20,
            enemyPoolSize = 30,
            bossPoolSize = 2,
            bulletPoolSize = 100,
            itemPoolSize = 50,
            trapPoolSize = 15,
            preloadOnStart = true,
        },
        itemList = {},
        itemById = {},
        dropTables = {},
        spawnAreas = {},
        spawnAreaById = {},
        waveTemplates = {},
        waveById = {},
        bossConfigs = {},
        bossById = {},
        trapConfigs = {},
        trapById = {},
        gateTemplates = {},
        timeline = { duration = 60, events = {} },
    }
end

local function AddWave(cfg, templateId, metaId, hp, speed)
    local wave = {
        templateId = templateId,
        templateName = templateId,
        enemyType = tostring(metaId),
        count = 1,
        formation = { type = "single", spacing = 0, rowDelay = 0 },
        entryPath = { type = "from_top_straight", speed = speed, amplitude = 0 },
        behavior = { type = "straight_down", fireInterval = 2, bulletType = "" },
        hp = hp,
        score = 100,
        dropTableId = "",
    }
    table.insert(cfg.waveTemplates, wave)
    cfg.waveById[templateId] = wave
end

local function FinishDigitalGate(trap, params)
    trap.gateType = params.gateType
    trap.initialValue = params.initialValue or 0
    trap.effectTableRef = params.effectTableRef or ""
    trap.isReusableGateTemplate = false
    if trap.gateType == Const.GateType.Step then
        trap.paraEntries = StgGateParaUtil.DecodeStep(params.paraTable or "")
    else
        trap.paraEntries = StgGateParaUtil.DecodeCounter(params.paraTable or "")
        if trap.gateType == Const.GateType.Duet then
            trap.paraEntriesRight = StgGateParaUtil.DecodeCounter(params.paraTableRight or "")
        end
    end
end

--- @return table|nil cfg
function StgLevelFromPve.Build(levelId)
    levelId = tonumber(levelId)
    if levelId == nil then
        return nil
    end

    local level = DataCenter.PveLevelOldTemplateManager:GetTemplate(levelId)
    if level == nil or level.farm_monster == nil or #level.farm_monster == 0 then
        return nil
    end

    local cfg = BuildEmptyCfg(levelId, tostring(level.name or levelId))
    ApplyScrollFromLevel(cfg, level, levelId)

    local time = 1
    local spawned = 0
    local farmIndex = 0

    for _, bornId in ipairs(level.farm_monster) do
        farmIndex = farmIndex + 1
        local eventTime = time
        local born = MonsterBornUtil.GetBorn(bornId)
        if born == nil then
            goto continue
        end

        local offsetX = ClampOffsetX(born.x)
        local kind = born.kind
        local bornType = born.type

        -- 主线大量 type=3（BirthPoint）若整类跳过会空关；第一版按单点刷怪处理
        local asMonster = (kind == MonsterBornUtil.Kind.Monster)
            or bornType == Const.MonsterBornType.BirthPoint
            or bornType == Const.MonsterBornType.SingleMonster

        if asMonster then
            local metaId = MonsterBornUtil.RollWeighted(born.monster)
            if metaId == nil then
                Logger.Log('#STG# born 无 monster 池 bornId=' .. tostring(bornId))
                goto continue
            end
            local templateId = "w_" .. tostring(bornId)
            AddWave(cfg, templateId, metaId, GetMonsterHp(metaId), GetMonsterSpeed(metaId))
            table.insert(cfg.timeline.events, {
                time = eventTime,
                type = Const.TimelineEventType.SpawnEnemyWave,
                templateId = templateId,
                offsetX = offsetX,
            })
            spawned = spawned + 1
            time = time + SPAWN_INTERVAL

        elseif kind == MonsterBornUtil.Kind.Bucket then
            local hp = DEFAULT_HP
            local paraHp = tonumber((string.split(born.para, "|"))[1])
            if paraHp ~= nil and paraHp > 0 then
                hp = paraHp
            else
                local metaId = MonsterBornUtil.RollWeighted(born.monster)
                if metaId ~= nil then
                    hp = GetMonsterHp(metaId)
                end
            end
            local trapId = "bucket_" .. tostring(bornId)
            local trap = {
                trapId = trapId,
                trapName = trapId,
                type = Const.TrapType.Destructible,
                prefabPath = "",
                positionX = offsetX,
                positionY = SPAWN_TOP_Y,
                hp = hp,
                destroyable = true,
                dropTableId = "",
                params = {},
            }
            table.insert(cfg.trapConfigs, trap)
            cfg.trapById[trapId] = trap
            table.insert(cfg.timeline.events, {
                time = eventTime,
                type = Const.TimelineEventType.SpawnTrap,
                trapId = trapId,
                positionX = offsetX,
                positionY = SPAWN_TOP_Y,
            })
            spawned = spawned + 1
            time = time + SPAWN_INTERVAL

        elseif kind == MonsterBornUtil.Kind.Gate then
            local trapId = "gate_" .. tostring(bornId)
            local gateType = GateTypeOf(bornType)
            local effectId = ""
            local rolled = MonsterBornUtil.RollWeighted(born.buff_item)
            if rolled ~= nil then
                effectId = tostring(rolled)
            end
            local paraTable = born.para
            if (paraTable == nil or paraTable == "") and effectId ~= "" then
                if gateType == Const.GateType.Step then
                    paraTable = "0|" .. effectId
                else
                    paraTable = "-100|100|" .. effectId
                end
            end
            local params = {
                gateType = gateType,
                paraTable = paraTable or "",
                paraTableRight = born.para2 or "",
                initialValue = 0,
                effectTableRef = effectId,
            }
            local trap = {
                trapId = trapId,
                trapName = trapId,
                type = Const.TrapType.DigitalGate,
                prefabPath = "",
                positionX = offsetX,
                positionY = SPAWN_TOP_Y,
                hp = 9999,
                destroyable = false,
                dropTableId = "",
                params = params,
            }
            FinishDigitalGate(trap, params)
            table.insert(cfg.trapConfigs, trap)
            cfg.trapById[trapId] = trap
            table.insert(cfg.timeline.events, {
                time = eventTime,
                type = Const.TimelineEventType.SpawnTrap,
                trapId = trapId,
                positionX = offsetX,
                positionY = SPAWN_TOP_Y,
            })
            spawned = spawned + 1
            time = time + SPAWN_INTERVAL

        else
            Logger.Log('#STG# 未适配的 born type=' .. tostring(bornType)
                .. ' kind=' .. tostring(kind) .. ' bornId=' .. tostring(bornId))
        end

        ::continue::
    end

    if spawned == 0 then
        Logger.LogError('#STG# PVE 适配后没有任何可刷内容 levelId=' .. tostring(levelId))
        return nil
    end

    table.sort(cfg.timeline.events, function(a, b) return a.time < b.time end)
    ApplyLevelPresentation(cfg, levelId, time + 5)
    Logger.Log('#STG# PVE适配 levelId=' .. tostring(levelId)
        .. ' waves=' .. #cfg.waveTemplates
        .. ' traps=' .. #cfg.trapConfigs
        .. ' events=' .. #cfg.timeline.events
        .. ' duration=' .. tostring(cfg.timeline.duration)
        .. ' bgLayers=' .. tostring(#(cfg.backgroundLayers or {})))
    return cfg
end

return StgLevelFromPve
