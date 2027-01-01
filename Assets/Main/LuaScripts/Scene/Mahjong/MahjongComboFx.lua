--[[
-- 麻将连击 / 倍率打击感飘字（纯 Lua 动态节点，可整块替换）
-- 职责：在「最后选中的牌」周围弹出短促的连击 / 倍率飘字，播完自动销毁。
--
-- 表现：
--   1. 从小（0.25）瞬间冲到峰值（1.22~1.48），伴随白色闪光 → 目标色，形成打击感；
--   2. 冲击后快速回弹到 1.0 并短暂留住，再上浮淡出，总时长 0.78 秒；
--   3. 连击档越高字号越大、颜色越炽热、冲击峰值越强，并带随机倾角与偏移；
--   4. 新效果若与上一次未播完的效果太近，自动从候选偏移里挑最空的位置，尽量不重叠；
--   5. 位置钳制在窗口矩形内，保证不出屏幕；活跃数量有上限，防止连续连击堆积。
--
-- 替换方式：只需替换本文件或 MahjongPlayView:RefreshComboHud() 的调用；
--           数据源（GetComboFxSeq / GetComboLevel / GetComboMultiplier / GetLastPickWorldPos）不变。
--]]
local Tween = require "Scene.Mahjong.MahjongTween"

local GameObject = CS.UnityEngine.GameObject
local Object = CS.UnityEngine.Object
local Vector2 = CS.UnityEngine.Vector2
local Vector3 = CS.UnityEngine.Vector3
local UnityColor = CS.UnityEngine.Color
local RectTransform = typeof(CS.UnityEngine.RectTransform)
local NewTMPText = typeof(CS.NewTMPText)
local TMPAlign = CS.TMPro.TextAlignmentOptions

local FX_W, FX_H = 420, 96
local LIFE = 0.78            -- 总时长（秒）：保留打击感，留出足够可读时间
local IMPACT_TIME = 0.10     -- 冲击放大阶段结束
local BOUNCE_TIME = 0.20     -- 快速回弹到 1.0 结束（保留顿挫）
local HOLD_TIME = 0.34       -- 稳定停留结束（之后开始上浮淡出）
local FLOAT_UP = 64          -- 末段上浮距离（像素）
local START_SCALE = 0.25
local MAX_ACTIVE = 6         -- 同时存在的飘字上限
local MIN_DIST = 130         -- 与已有飘字的最小中心距，低于此值触发避让
local SCREEN_PAD = 28        -- 距离窗口边缘的安全边距
local TOP_EXTRA = 96         -- 顶部额外留白，避免贴到 HeaderGui

-- 相对最后选中牌的候选偏移（优先正上方，再左右斜上/斜下）
local OFFSETS = {
    {0, 74}, {-150, 58}, {150, 58}, {0, 152},
    {-170, -38}, {170, -38}, {0, -84}, {-145, 138}, {145, 138},
}

local STYLE_2 = { size = 52, color = {1.00, 0.72, 0.20}, peak = 1.22 }
local STYLE_3 = { size = 60, color = {1.00, 0.86, 0.28}, peak = 1.30 }
local HIGH_COLORS = {
    {1.00, 0.62, 0.24},
    {1.00, 0.50, 0.22},
    {1.00, 0.38, 0.22},
    {1.00, 0.28, 0.24},
}
local HIGH_TAGS = {"NICE!", "HOT!", "FIRE!", "PERFECT!", "MEGA!"}

local function Clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function Dist(ax, ay, bx, by)
    local dx, dy = ax - bx, ay - by
    return math.sqrt(dx * dx + dy * dy)
end

local function GetStyle(level)
    if level <= 2 then return STYLE_2 end
    if level == 3 then return STYLE_3 end
    local extra = math.min(level - 4, 4)
    return {
        size = math.min(66 + extra * 3, 78),
        color = HIGH_COLORS[extra + 1] or HIGH_COLORS[#HIGH_COLORS],
        peak = math.min(1.38 + extra * 0.03, 1.48),
    }
end

local MahjongComboFx = {}
MahjongComboFx.__index = MahjongComboFx

---@param root UnityEngine.RectTransform 窗口根 RectTransform（飘字挂在其下，保证在牌槽/棋盘之上）
---@param font TMP_FontAsset 字体资源（由窗口已有 TMP 文本取得）
function MahjongComboFx.New(root, font)
    local self = setmetatable({}, MahjongComboFx)
    self.root = root
    self.font = font
    self.active = {}
    self.seq = 0
    return self
end

--- 弹一条连击 / 倍率飘字
---@param worldPos UnityEngine.Vector3|nil 最后选中的牌的世界坐标
---@param level number 连击档（1-based，>=2 才有倍率效果）
---@param mult number 连击倍率
function MahjongComboFx:Play(worldPos, level, mult)
    if not self.root or not self.font or not worldPos then return end
    level = tonumber(level) or 1
    if level < 2 then return end
    mult = tonumber(mult) or 1.0

    local style = GetStyle(level)
    local text = string.format("COMBO %d  ×%.1f", level, mult)
    if level >= 4 then
        text = text .. string.format("  +%d", 40 * (level - 3))
    elseif level >= 3 then
        text = text .. "  " .. HIGH_TAGS[math.random(#HIGH_TAGS)]
    end

    -- 世界坐标 → 窗口根本地坐标（anchoredPosition 等价，root anchor/pivot 均为 0.5）
    local localPos = self.root:InverseTransformPoint(worldPos)
    local bx, by = localPos.x or 0, localPos.y or 0

    local rect = self.root.rect
    local halfW = (rect and rect.width or 0) * 0.5
    local halfH = (rect and rect.height or 0) * 0.5
    local limX = math.max(0, halfW - FX_W * 0.5 - SCREEN_PAD)
    local limY = math.max(0, halfH - FX_H * 0.5 - SCREEN_PAD - TOP_EXTRA)
    local jitterX = (math.random() - 0.5) * 24
    local jitterY = (math.random() - 0.5) * 16

    -- 选一个与现存飘字尽量不重叠、且不出屏幕的位置
    local cx, cy = Clamp(bx + OFFSETS[1][1] + jitterX, -limX, limX),
                   Clamp(by + OFFSETS[1][2] + jitterY, -limY, limY)
    local best, bestScore = nil, -math.huge
    for i, off in ipairs(OFFSETS) do
        local x = Clamp(bx + off[1] + jitterX, -limX, limX)
        local y = Clamp(by + off[2] + jitterY, -limY, limY)
        local minD = math.huge
        for _, fx in ipairs(self.active) do
            local d = Dist(x, y, fx.x, fx.y)
            if d < minD then minD = d end
        end
        if minD == math.huge then
            best = {x = x, y = y}
            break
        end
        local score = minD - i * 4   -- 距离优先，同等条件下偏好靠前的候选
        if score > bestScore then
            bestScore, best = score, {x = x, y = y}
        end
        if minD >= MIN_DIST then break end
    end
    cx, cy = best.x, best.y

    -- 超出上限时先收掉最老的一条，避免连续连击堆叠
    while #self.active >= MAX_ACTIVE do
        self:Remove(self.active[1])
    end

    self.seq = self.seq + 1
    local go = GameObject("ComboFx_" .. tostring(self.seq), RectTransform)
    local rt = go.transform
    rt:SetParent(self.root, false)
    rt.anchorMin = Vector2(0.5, 0.5)
    rt.anchorMax = Vector2(0.5, 0.5)
    rt.pivot = Vector2(0.5, 0.5)
    rt.sizeDelta = Vector2(FX_W, FX_H)
    rt.localPosition = Vector3(cx, cy, 0)
    local tilt = (math.random() - 0.5) * 18
    rt.localEulerAngles = Vector3(0, 0, tilt)
    rt.localScale = Vector3(START_SCALE, START_SCALE, 1)
    rt:SetAsLastSibling()

    local tmp = go:AddComponent(NewTMPText)
    tmp.font = self.font
    tmp.fontSize = style.size
    tmp.alignment = TMPAlign.Center
    tmp.raycastTarget = false
    tmp.enableWordWrapping = false
    tmp.text = text
    pcall(function() tmp.fontStyle = CS.TMPro.FontStyles.Bold end)

    local fx = {
        go = go, rt = rt, tmp = tmp, x = cx, y = cy,
        color = style.color, peak = style.peak, tween = nil,
    }
    self.active[#self.active + 1] = fx

    fx.tween = Tween.Run(LIFE, function(eased, k)
        if IsNull(go) then return end
        local scale, alpha, dy, flash
        if k < IMPACT_TIME / LIFE then
            -- 冲击：0.25 → 峰值，极短白闪，轻微下压
            local u = k / (IMPACT_TIME / LIFE)
            local inv = 1 - u
            scale = START_SCALE + (style.peak - START_SCALE) * (1 - inv * inv * inv)
            alpha = math.min(1, u * 2.5)
            dy = -8 * inv
            flash = 1 - u
        elseif k < BOUNCE_TIME / LIFE then
            -- 回弹：峰值 → 1.0，保持「砸下去」的顿挫
            local u = (k - IMPACT_TIME / LIFE) / ((BOUNCE_TIME - IMPACT_TIME) / LIFE)
            local inv = 1 - u
            scale = style.peak + (1 - style.peak) * (1 - inv * inv)
            alpha = 1
            dy = 0
            flash = 0
        elseif k < HOLD_TIME / LIFE then
            -- 稳定停留：数值完整可读后再开始消散
            scale = 1
            alpha = 1
            dy = 0
            flash = 0
        else
            -- 上浮淡出：前段稳住、后段柔和消散
            local u = (k - HOLD_TIME / LIFE) / (1 - HOLD_TIME / LIFE)
            scale = 1 - 0.08 * u
            alpha = 1 - u ^ 1.4
            dy = FLOAT_UP * u
            flash = 0
        end
        rt.localScale = Vector3(scale, scale, 1)
        rt.localPosition = Vector3(cx, cy + dy, 0)
        local c = style.color
        tmp.color = UnityColor(
            c[1] + (1 - c[1]) * flash,
            c[2] + (1 - c[2]) * flash,
            c[3] + (1 - c[3]) * flash,
            alpha)
    end, function()
        self:Remove(fx)
    end, Tween.Linear)
    return fx
end

--- 收掉单条飘字
function MahjongComboFx:Remove(fx)
    if not fx then return end
    if fx.tween then Tween.Stop(fx.tween); fx.tween = nil end
    for i, item in ipairs(self.active) do
        if item == fx then
            table.remove(self.active, i)
            break
        end
    end
    if fx.go and not IsNull(fx.go) then Object.Destroy(fx.go) end
end

--- 断连 / 重开时清空所有仍在播的飘字
function MahjongComboFx:Clear()
    local list = {}
    for i = 1, #self.active do list[i] = self.active[i] end
    for _, fx in ipairs(list) do self:Remove(fx) end
end

--- 窗口销毁时调用
function MahjongComboFx:Destroy()
    self:Clear()
    self.root = nil
    self.font = nil
end

return MahjongComboFx
