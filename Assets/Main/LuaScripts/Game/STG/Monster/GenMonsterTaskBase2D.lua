---
--- STG 怪物子系统 — 2D 刷怪任务
--- 迁移自 ParkourBattle/Monster/GenMonsterTaskBase.lua，取代 SpawnScheduler2D.lua。
--- 相比 SpawnScheduler2D 当时的简化版本，这版补回了原版被丢掉的部分：
---   - 直接吃 lw_monster_born 的 born 数据（MonsterBornUtil.GetBorn 的返回值），自己解析
---     para 里三种出生类型专属的参数段，不要求调用方手搭 cfg table
---   - 按权重从 born.monster 里随机选怪（委托 MonsterBornUtil.RollWeighted，不重复实现）
---   - 保留 LoadAtOnce/GetLimit 等任务生命周期方法，任务本身知道自己什么时候该被移除
--- 三种模式沿用原版语义（para 字段顺序对齐 LastZ lw_monster_born 配表）：
---   FixPoint（type=BirthPoint）para = "位标|limit|intervalMin|intervalMax"，固定点随机间隔刷怪
---   Range   （type=BirthArea） para = "位标|limit|interval|r1|r2|zOffset"，大圈内均匀分布，圆心跟随外部坐标
---   Round   （type=BirthRound）para = "位标|limit|interval|r1"，固定圆周均匀分布
--- 内切圆均匀采样算法（大圆切 7 个内切圆再逐个采样）原样保留，3D Vector3(x,0,z) 换成 2D {x,y}。
---
--- 用法：
---   local born = MonsterBornUtil.GetBorn(bornId)   -- type 必须是 BirthPoint/BirthArea/BirthRound
---   local task = GenMonsterTaskBase2D.New(mgr, born)
---   task:Update(dt, followX, followY)    -- 每帧调用，followX/Y 仅 Range 模式使用
---   task:LoadAtOnce()                    -- 需要立即刷满 limit 只时调用（对齐原版用法）
---
--- mgr 需要实现：
---   mgr:CreateMonster(x, y, metaId, bornId)   -- 生成一只怪，返回值目前不使用
---   mgr:RemoveTask(task)                       -- 达到 limit 后任务请求自我移除
---
---@class GenMonsterTaskBase2D
local GenMonsterTaskBase2D = BaseClass("GenMonsterTaskBase2D")

local Const = require "Game.STG.Const"
local MonsterBornUtil = require "DataCenter.PveMonster.MonsterBornUtil"
local BornType = Const.MonsterBornType

local GenType = {
    FixPoint = 1,
    Range    = 2,
    Round    = 3,
}
GenMonsterTaskBase2D.GenType = GenType

--- @param mgr table 刷怪管理者，需要实现 CreateMonster(x,y,metaId,bornId) / RemoveTask(task)
--- @param born table MonsterBornUtil.GetBorn 的返回值，born.type 必须是 BirthPoint/BirthArea/BirthRound
function GenMonsterTaskBase2D:__init(mgr, born)
    self.mgr = mgr
    self.born = born
    self.lastTickTime = 0
    self.elapsed = 0
    self.genNum = 0

    self.inscribedCircleList = nil
    self.inscribedRadius = nil
    self.inscribedCircleIndex = 0

    local spl = string.split(born.para or "", "|")
    -- spl[1] 是位标（对齐原版 GenMonsterTaskBase，本类不使用，仅跳过）
    self.limit = tonumber(spl[2]) or 0

    if born.type == BornType.BirthPoint then
        self.type = GenType.FixPoint
        self.intervalMin = tonumber(spl[3]) or 1000
        self.intervalMax = tonumber(spl[4]) or self.intervalMin
    elseif born.type == BornType.BirthArea then
        self.type = GenType.Range
        self.interval = (tonumber(spl[3]) or 1000) / 1000
        self.r1 = tonumber(spl[4]) or 200       -- 大圈半径
        self.r2 = tonumber(spl[5]) or 0         -- 内圈半径（对齐原版字段，采样算法本身不使用）
        self.followOffset = tonumber(spl[6]) or 70
    elseif born.type == BornType.BirthRound then
        self.type = GenType.Round
        self.interval = (tonumber(spl[3]) or 1000) / 1000
        self.r1 = tonumber(spl[4]) or 200        -- 圆周半径
    else
        Logger.LogError("#STG# GenMonsterTaskBase2D 不支持的 born.type=" .. tostring(born.type))
    end
end

function GenMonsterTaskBase2D:GetLimit()
    return self.limit
end

--- 立即刷满 limit 只（对齐原版用法：某些场景需要一次性把这批怪全部生成）
function GenMonsterTaskBase2D:LoadAtOnce()
    for _ = 1, self.limit do
        self:DoLogic()
    end
end

--- 在大圈内生成 7 个均分的小圈，结果是相对大圈圆心的偏移（原样保留自
--- GenMonsterTaskBase:GenInscribedCircleList，仅把 Vector3(x,0,z) 换成 2D 的 {x,y}）
function GenMonsterTaskBase2D:_GenInscribedCircleList()
    local radius = self.r1
    local inscribedRadius = radius / 3

    local list = { { x = 0, y = 0 } }
    for i = 1, 6 do
        local radians = math.rad(60 * i)
        local x = inscribedRadius * 2 * math.cos(radians)
        local y = inscribedRadius * 2 * math.sin(radians)
        table.insert(list, { x = x, y = y })
    end

    self.inscribedCircleList = list
    self.inscribedRadius = inscribedRadius
end

--- 依次在均分的小圈内随机找点，尽可能均匀分布（原样保留自
--- GenMonsterTaskBase:GenRandomPosByInscribedCircle）
--- @return number, number 相对大圈圆心的偏移 x, y
function GenMonsterTaskBase2D:_GenRandomPosByInscribedCircle()
    if self.inscribedCircleList == nil then
        self:_GenInscribedCircleList()
    end

    self.inscribedCircleIndex = Mathf.RepeatValue(1, 7, self.inscribedCircleIndex + 1)
    local center = self.inscribedCircleList[self.inscribedCircleIndex]

    local angle = math.random() * 2 * math.pi
    local r = math.sqrt(math.random()) * self.inscribedRadius
    local x = center.x + r * math.cos(angle)
    local y = center.y + r * math.sin(angle)
    return x, y
end

--- 每帧推进，到间隔即刷怪。FixPoint 用 [intervalMin, intervalMax] 随机间隔，
--- Range/Round 用固定 interval（对齐原版 Update 的分支逻辑）。
--- @param dt number
--- @param followX number|nil Range 模式需要的跟随坐标（如卷轴当前位置），其他模式忽略
--- @param followY number|nil
function GenMonsterTaskBase2D:Update(dt, followX, followY)
    self.elapsed = self.elapsed + dt

    local interval
    if self.type == GenType.FixPoint then
        interval = math.random(self.intervalMin, self.intervalMax) / 1000
    else
        interval = self.interval
    end

    if self.elapsed - self.lastTickTime > interval then
        self.lastTickTime = self.elapsed
        self:DoLogic(followX, followY)
    end
end

function GenMonsterTaskBase2D:DoLogic(followX, followY)
    self.genNum = self.genNum + 1
    if self.genNum > self.limit then
        if self.mgr ~= nil then
            self.mgr:RemoveTask(self)
        end
        return
    end

    if self.type == GenType.FixPoint then
        self:_FixPointsGen()
    elseif self.type == GenType.Range then
        self:_RangeGen(followX, followY)
    elseif self.type == GenType.Round then
        self:_RoundGen()
    end
end

function GenMonsterTaskBase2D:_FixPointsGen()
    local metaId = MonsterBornUtil.RollWeighted(self.born.monster)
    if metaId ~= nil then
        self.mgr:CreateMonster(self.born.x, self.born.y, metaId, self.born.id)
    end
end

--- @param followX number|nil 跟随坐标（如卷轴当前位置），nil 时按 0 处理
--- @param followY number|nil
function GenMonsterTaskBase2D:_RangeGen(followX, followY)
    local centerX = (followX or 0)
    local centerY = (followY or 0) + self.followOffset
    local ox, oy = self:_GenRandomPosByInscribedCircle()

    local metaId = MonsterBornUtil.RollWeighted(self.born.monster)
    if metaId ~= nil then
        self.mgr:CreateMonster(centerX + ox, centerY + oy, metaId, self.born.id)
    end
end

function GenMonsterTaskBase2D:_RoundGen()
    local metaId = MonsterBornUtil.RollWeighted(self.born.monster)
    if metaId ~= nil then
        local ox, oy = self:_GenRandomPosByInscribedCircle()
        self.mgr:CreateMonster(self.born.x + ox, self.born.y + oy, metaId, self.born.id)
    end
end

return GenMonsterTaskBase2D
