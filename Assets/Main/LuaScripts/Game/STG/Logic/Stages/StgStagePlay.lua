---
--- STG Stage：Play
--- 主玩法：推进时间轴 + 推进波次生成器
--- 结果由时间轴 level_complete / game_over / 时间轴跑完 触发
---@class StgStagePlay
local StgStagePlay = {}
StgStagePlay.__index = StgStagePlay

local FSMachine = require "Common.FSMachine"
local Const = require "Game.STG.Const"
setmetatable(StgStagePlay, FSMachine.State)

function StgStagePlay.Create()
    local copy = {}
    setmetatable(copy, StgStagePlay)
    copy:Init()
    return copy
end

function StgStagePlay:OnEnter()
    Logger.Log('#STG# Stage Play')
    local owner = self.owner
    if owner.callbacks.OnBattleStart then
        owner.callbacks.OnBattleStart()
    end
end

function StgStagePlay:OnUpdate(dt)
    local owner = self.owner
    if owner.cfg == nil then
        return
    end

    owner.elapsed = owner.elapsed + dt

    -- 1. 时间轴：触发到点事件（刷怪/门/Boss/结局）
    owner.runner:Update(dt)

    -- 2. 波次生成器：推进延时入场的编队，到点的请求吐给表现层
    owner.waveSpawner:Update(dt, function(requests)
        if owner.callbacks.OnSpawnRequests then
            owner.callbacks.OnSpawnRequests(requests)
        end
    end)

    -- 2.5 [新增] 视野驱动的刷怪调度层（MonsterManager2D，若已创建）。设计参考 LastZ
    -- MonsterManager:Update(viewY) 的驱动方式——不像 StgTimelineRunner 按预排的绝对时刻触发，
    -- 而是每帧给一个"当前视野/卷轴纵坐标"，由 MonsterManager2D 自己比较距离决定创建/销毁。
    -- space 目前没有真实的卷轴位置变量，这里用 viewY 按固定滚动速度估算，公式对齐
    -- StgBackgroundLayer:Update 的 delta=baseSpeed*dt 逐帧累加，两边没有 change_scroll_speed
    -- 动态调速时数值一致；owner.cfg.monsterBornIds 为空数组时管理器存在但不会产出任何刷怪
    if owner.monsterManager ~= nil then
        local scroll = owner.cfg.basicScroll or {}
        local baseSpeed = (tonumber(scroll.baseSpeed) or 0) * (tonumber(scroll.speedMultiplier) or 1)
        owner.monsterManager:Update(dt, owner.elapsed * baseSpeed)
    end

    -- 3. 通知表现层刷新（进度条等）
    if owner.callbacks.OnPlayUpdate then
        owner.callbacks.OnPlayUpdate(owner.elapsed, owner.runner:GetDuration())
    end
end

function StgStagePlay:OnExit()
end

function StgStagePlay:Dispose()
end

return StgStagePlay
