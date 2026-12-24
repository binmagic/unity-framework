--[[
-- 麻将轻量补间（纯 Lua，逐帧驱动）
-- 用途：点牌入槽飞行动画 / 被压住的牌抖动 / 牌槽提示脉冲
-- 说明：不依赖 DOTween 的扩展方法（XLua 侧扩展方法覆盖不完整），统一注册到
--       UpdateManager 的每帧回调，用 CS.UnityEngine.Time.deltaTime 推进；
--       Run 返回句柄，可随时 Stop；回调内请自行用 IsNull 判空（节点可能已销毁）。
--]]
local MahjongTween = {}

local UpdateManager = require "Framework.Updater.UpdateManager"
local UnityTime = CS.UnityEngine.Time

local active = {}
local registered = false

--- 缓动曲线
function MahjongTween.Linear(k) return k end
function MahjongTween.EaseOutCubic(k)
    local inv = 1 - k
    return 1 - inv * inv * inv
end
function MahjongTween.EaseInOutQuad(k)
    if k < 0.5 then return 2 * k * k end
    local inv = 1 - k
    return 1 - 2 * inv * inv
end

local function Tick()
    local dt = UnityTime.deltaTime
    if not dt or dt < 0 then dt = 0 end
    -- 倒序遍历：回调里新增的补间排到队尾，本帧不会被访问
    for i = #active, 1, -1 do
        local t = active[i]
        if t.stopped then
            table.remove(active, i)
        else
            t.elapsed = t.elapsed + dt
            local k = t.elapsed / t.duration
            if k >= 1 then k = 1 end
            if t.onUpdate then t.onUpdate(t.ease(k), k) end
            if k >= 1 then
                table.remove(active, i)
                t.running = false
                local done = t.onDone
                t.onDone = nil
                if done then done() end
            end
        end
    end
end

--- 启动一个补间
---@param duration number 时长（秒）
---@param onUpdate fun(eased:number, raw:number) 每帧回调
---@param onDone fun()|nil 结束回调（Stop 后不再触发）
---@param ease fun(k:number)|nil 缓动曲线，默认 EaseOutCubic
function MahjongTween.Run(duration, onUpdate, onDone, ease)
    local t = {
        duration = (duration and duration > 0) and duration or 0.0001,
        elapsed = 0,
        onUpdate = onUpdate,
        onDone = onDone,
        ease = ease or MahjongTween.EaseOutCubic,
        running = true,
        stopped = false,
    }
    active[#active + 1] = t
    if not registered then
        registered = true
        UpdateManager:GetInstance():AddUpdate(Tick)
    end
    return t
end

--- 停止一个补间（onDone 不再触发）
function MahjongTween.Stop(t)
    if not t then return end
    t.stopped = true
    t.running = false
    t.onDone = nil
    for i = #active, 1, -1 do
        if active[i] == t then
            table.remove(active, i)
            break
        end
    end
end

--- 停止全部补间（窗口销毁时调用）
function MahjongTween.StopAll()
    for i = #active, 1, -1 do
        local t = active[i]
        t.stopped = true
        t.running = false
        t.onDone = nil
        t.onUpdate = nil
    end
    active = {}
end

function MahjongTween.IsRunning(t)
    return t ~= nil and t.running == true
end

return MahjongTween
