--- 周期激光航道：预警与伤害共用区域，绿色缺口始终可容纳当前英雄编队。
local LaserObstacle = {}
LaserObstacle.__index = LaserObstacle
local GameObject = CS.UnityEngine.GameObject
local RectTransform = typeof(CS.UnityEngine.RectTransform)
local Image = typeof(CS.UnityEngine.UI.Image)
local Vector2 = CS.UnityEngine.Vector2
local Color = CS.UnityEngine.Color
local FALL_SPEED = 200
local function clamp(value, lo, hi) return math.max(lo, math.min(hi, value)) end
local function node(parent, name)
    local go = GameObject(name, RectTransform)
    go.transform:SetParent(parent, false)
    local rt = go:GetComponent(RectTransform)
    rt.anchorMin, rt.anchorMax = Vector2(.5, .5), Vector2(.5, .5)
    local img = go:AddComponent(Image); img.raycastTarget = false
    return { go = go, rt = rt, img = img }
end

function LaserObstacle.New(parent, config, x, y, formationHalfWidth)
    local self = setmetatable({}, LaserObstacle)
    self.config, self.params = config or {}, (config and config.params) or {}
    self.halfWidth = math.min(375, parent.rect.width * .5)
    self.width = clamp(tonumber(self.params.width) or 22, 8, 60)
    self.safeGap = clamp(math.max(tonumber(self.params.safeGap) or 220,
        2 * ((formationHalfWidth or 33) + 24)), 120, self.halfWidth * 2 - 40)
    self.spawnX = clamp(tonumber(x) or 0, -self.halfWidth + self.safeGap * .5,
        self.halfWidth - self.safeGap * .5)
    self.damage = math.max(0, tonumber(self.params.damage) or 1)
    self.onDuration = math.max(.2, tonumber(self.params.onDuration) or 1.2)
    self.offDuration = math.max(.2, tonumber(self.params.offDuration) or 1.2)
    self.active = tostring(self.params.initialState or "off") == "on"
    self.phaseAge = 0
    self.root = GameObject("LaserObstacle", RectTransform)
    self.root.transform:SetParent(parent, false)
    self.rt = self.root:GetComponent(RectTransform)
    self.rt.anchorMin, self.rt.anchorMax = Vector2(.5, 0), Vector2(.5, 0)
    self.rt.anchoredPosition = Vector2(self.spawnX, tonumber(y) or 1250)
    self.rt.sizeDelta = Vector2(self.halfWidth * 2, self.width)
    self.left, self.right, self.gapMarker = node(self.root.transform, "LaserLeft"), node(self.root.transform, "LaserRight"), node(self.root.transform, "LaserSafeGap")
    -- 实色光带覆盖整段伤害区；细亮芯加强激光识别，避免拉伸弹丸贴图留下透明边缘。
    self.cores = {}
    for _, beam in ipairs({self.left, self.right}) do
        local core = node(beam.go.transform, "LaserCore")
        core.rt.anchorMin, core.rt.anchorMax = Vector2(0, .5), Vector2(1, .5)
        core.rt.sizeDelta = Vector2(0, math.max(2, self.width * .25))
        self.cores[#self.cores + 1] = core
    end
    self.gapMarker.img:LoadSprite("Assets/Main/Sprites/STG/CombatFx/pulse_ring.png")
    self:_Layout(); self:_RefreshColor()
    return self
end

function LaserObstacle:_Layout()
    self.gapLeft, self.gapRight = self.spawnX - self.safeGap * .5, self.spawnX + self.safeGap * .5
    local function layout(part, left, right)
        local length = math.max(0, right - left)
        part.rt.anchoredPosition = Vector2((left + right) * .5 - self.spawnX, 0)
        part.rt.sizeDelta = Vector2(length, self.width)
        part.go:SetActive(length > 0)
    end
    layout(self.left, -self.halfWidth, self.gapLeft); layout(self.right, self.gapRight, self.halfWidth)
    self.gapMarker.rt.sizeDelta = Vector2(self.safeGap - 12, 70)
end

function LaserObstacle:_RefreshColor()
    local pulse = .5 + .5 * math.sin(self.phaseAge * 12)
    local beam = self.active and Color(1, .13, .2, .5 + .22 * pulse) or Color(1, .55, .2, .08 + .08 * pulse)
    self.left.img.color, self.right.img.color = beam, beam
    for _, core in ipairs(self.cores) do
        core.img.color = Color(1, .82, .86, self.active and (.7 + .25 * pulse) or 0)
    end
    self.gapMarker.img.color = Color(.3, 1, .72, .25 + .1 * pulse)
end

local function intersects(x0, y0, x1, y1, left, right, halfHeight, radius)
    if right <= left then return false end
    local lo, hi = 0, 1
    local function axis(origin, delta, minimum, maximum)
        if math.abs(delta) < 1e-7 then return origin >= minimum and origin <= maximum end
        local a, b = (minimum - origin) / delta, (maximum - origin) / delta
        if a > b then a, b = b, a end
        lo, hi = math.max(lo, a), math.min(hi, b)
        return lo <= hi
    end
    return axis(x0, x1 - x0, left - radius, right + radius)
        and axis(y0, y1 - y0, -halfHeight - radius, halfHeight + radius)
end

function LaserObstacle:CheckHits(members, onDamage, previousPositions, oldY, newY)
    if not self.active or self.damage <= 0 then return end
    local obstacleY = self.rt.anchoredPosition.y
    oldY, newY = oldY or obstacleY, newY or obstacleY
    for _, member in ipairs(members or {}) do
        if not member.dead and member.rt and not IsNull(member.rt) and (member.invincible or 0) <= 0 then
            local p = member.rt.anchoredPosition
            local before = previousPositions and previousPositions[member.hero.id] or p
            local radius = member.radius or 24
            local y0, y1 = before.y - oldY, p.y - newY
            if intersects(before.x, y0, p.x, y1, -self.halfWidth, self.gapLeft, self.width * .5, radius)
                or intersects(before.x, y0, p.x, y1, self.gapRight, self.halfWidth, self.width * .5, radius) then
                onDamage(member, self.damage, p.x, p.y)
            end
        end
    end
end

function LaserObstacle:Update(dt, members, onDamage)
    if self.rt == nil or IsNull(self.rt) or dt <= 0 then return false end
    local remaining = dt
    while remaining > 1e-7 do
        local duration = self.active and self.onDuration or self.offDuration
        local step = math.min(remaining, math.max(0, duration - self.phaseAge))
        local oldY = self.rt.anchoredPosition.y
        local newY = oldY - FALL_SPEED * step
        self.rt.anchoredPosition = Vector2(self.spawnX, newY)
        self:CheckHits(members, onDamage, nil, oldY, newY)
        self.phaseAge, remaining = self.phaseAge + step, remaining - step
        if self.phaseAge >= duration - 1e-7 then self.phaseAge, self.active = 0, not self.active end
    end
    self:_RefreshColor()
    return self.rt.anchoredPosition.y < -900
end

function LaserObstacle:GetLocalPos()
    if self.rt == nil or IsNull(self.rt) then return self.spawnX, 0 end
    local p = self.rt.anchoredPosition; return p.x, p.y
end
function LaserObstacle:Destroy()
    if self.root ~= nil and not IsNull(self.root) then self.root:Destroy() end
    self.root, self.rt = nil, nil
end
return LaserObstacle
