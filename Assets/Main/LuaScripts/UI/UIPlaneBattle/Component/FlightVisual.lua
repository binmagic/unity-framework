--- 飞行表现只驱动子节点，不改变主机拖动、编队或碰撞坐标。
local FlightVisual = {}
FlightVisual.__index = FlightVisual

local GameObject = CS.UnityEngine.GameObject
local RectTransform = typeof(CS.UnityEngine.RectTransform)
local Image = typeof(CS.UnityEngine.UI.Image)
local Vector2 = CS.UnityEngine.Vector2
local Color = CS.UnityEngine.Color
local Quaternion = CS.UnityEngine.Quaternion
local Vector3 = CS.UnityEngine.Vector3
local CanvasGroup = typeof(CS.UnityEngine.CanvasGroup)

function FlightVisual.New(parent, size, spritePath, phase, showArmament)
    local self = setmetatable({}, FlightVisual)
    self.phase = phase or 0
    self.spritePath = spritePath
    self.bank, self.roll = 0, 0
    self.thrust, self.slip = 0, 0
    self.weaponMode = "spread"
    self.overdrive = false
    self.lastX = nil
    local go = GameObject("FlightVisual", RectTransform)
    go.transform:SetParent(parent, false)
    self.rt = go:GetComponent(RectTransform)
    self.rt.sizeDelta = size
    self.go = go
    self.group = go:AddComponent(CanvasGroup)
    self.group.alpha = 1
    self.group.blocksRaycasts, self.group.interactable = false, false

    -- 速射光环放在机身后面，使用现有透明特效，不改变碰撞或拖动坐标。
    local hasteGo = GameObject("HasteAura", RectTransform)
    hasteGo.transform:SetParent(go.transform, false)
    self.hasteRt = hasteGo:GetComponent(RectTransform)
    self.hasteRt.sizeDelta = Vector2(size.x * 1.5, size.y * 1.3)
    self.hasteImg = hasteGo:AddComponent(Image)
    self.hasteImg.raycastTarget = false
    self.hasteImg:LoadSprite("Assets/Main/Sprites/STG/CombatFx/shield_hit.png")
    hasteGo:SetActive(false)
    self.hasteGo, self.hasteRemaining = hasteGo, 0

    -- 二级武器的持续暴走态：参考擎天战机的高等级武器会改变整架机的能量轮廓，
    -- 不只在升级瞬间闪一下。节点挂在飞机视觉层，不参与拖动、碰撞或射线输入。
    local overdriveGo = GameObject("WeaponOverdrive", RectTransform)
    overdriveGo.transform:SetParent(go.transform, false)
    overdriveGo.transform:SetAsFirstSibling()
    local overdriveRt = overdriveGo:GetComponent(RectTransform)
    overdriveRt.sizeDelta = Vector2(size.x * 1.55, size.y * 1.45)
    local overdriveImg = overdriveGo:AddComponent(Image)
    overdriveImg.raycastTarget = false
    overdriveImg:LoadSprite("Assets/Main/Sprites/STG/CombatFx/shield_hit.png")
    overdriveGo:SetActive(false)
    self.overdriveGo, self.overdriveRt, self.overdriveImg = overdriveGo, overdriveRt, overdriveImg

    -- 使用项目已有的透明火焰状子弹精灵作发动机尾焰，子节点不拦输入。
    local tailGo = GameObject("EngineTrail", RectTransform)
    tailGo.transform:SetParent(go.transform, false)
    self.tailRt = tailGo:GetComponent(RectTransform)
    self.tailRt.anchoredPosition = Vector2(0, -size.y * 0.31)
    self.tailRt.localRotation = Quaternion.Euler(0, 0, 180)
    -- 倒转后尾焰尖端向后；pivot 设在其原图底部，保持发动机接点固定。
    self.tailRt.pivot = Vector2(0.5, 0)
    self.tailWidth = size.x * 0.22
    self.tailLength = size.y * 0.42
    self.tailRt.sizeDelta = Vector2(self.tailWidth, self.tailLength)
    self.tailImg = tailGo:AddComponent(Image)
    self.tailImg.raycastTarget = false
    self.tailImg.color = Color(0.3, 0.85, 1, 0.85)
    self.tailImg:LoadSprite("Assets/Main/Sprites/PlaneBattle/PlaneBattle_bullet.png")

    local bodyGo = GameObject("Body", RectTransform)
    bodyGo.transform:SetParent(go.transform, false)
    local bodyRt = bodyGo:GetComponent(RectTransform)
    bodyRt.sizeDelta = size
    self.bodyImg = bodyGo:AddComponent(Image)
    self.bodyImg.raycastTarget = false
    self.bodyImg.preserveAspect = true
    self.bodyImg:LoadSprite(spritePath)
    self.bodyRt = bodyRt
    self.weaponLevel, self.deploy = 0, 0
    if showArmament then
        self.weaponPods = {}
        for side = -1, 1, 2 do
            local pod = GameObject("WeaponPod" .. side, RectTransform)
            pod.transform:SetParent(go.transform, false)
            local pr = pod:GetComponent(RectTransform)
            pr.sizeDelta = Vector2(size.x * 0.13, size.y * 0.38)
            local plate = pod:AddComponent(Image)
            plate.color, plate.raycastTarget = Color(0.17, 0.24, 0.3, 1), false
            local light = GameObject("EnergyRail", RectTransform)
            light.transform:SetParent(pod.transform, false)
            local lr = light:GetComponent(RectTransform)
            lr.sizeDelta = Vector2(size.x * 0.045, size.y * 0.3)
            local glow = light:AddComponent(Image)
            glow.color, glow.raycastTarget = Color(0.35, 0.85, 1, 0.95), false
            glow:LoadSprite("Assets/Main/Sprites/STG/CombatFx/energy_bolt.png")
            pod:SetActive(false)
            table.insert(self.weaponPods, { go = pod, rt = pr, glow = glow, side = side })
        end
        self.podOffset, self.podY = size.x * 0.5, size.y * 0.05
    end
    self.muzzles = {}
    for i = 1, 3 do
        local muzzleGo = GameObject("MuzzleFlash" .. i, RectTransform)
        muzzleGo.transform:SetParent(go.transform, false)
        local muzzleRt = muzzleGo:GetComponent(RectTransform)
        muzzleRt.anchoredPosition = Vector2((i - 2) * 7, size.y * 0.43)
        local muzzleImg = muzzleGo:AddComponent(Image)
        muzzleImg.raycastTarget = false
        muzzleImg:LoadSprite("Assets/Main/Sprites/STG/CombatFx/impact.png")
        muzzleGo:SetActive(false)
        self.muzzles[i] = { go = muzzleGo, rt = muzzleRt, img = muzzleImg }
    end
    self.muzzleSize = size.x * 0.45
    self.fireAge = nil
    return self
end

function FlightVisual:Update(dt, x, time, y)
    if dt <= 0 then return end
    local speed = self.lastX and (x - self.lastX) / dt or 0
    local vertical = y and self.lastY and (y - self.lastY) / dt or 0
    self.lastX = x
    self.lastY = y
    -- 快速穿插时保持机头朝前：侧倾主要来自机翼翻转，平面转头只保留很小幅度。
    -- 位移直接跟输入；主机的视觉拖后限制在 1.25 像素内，低速瞄准时不漂移。
    local rate = self.supportStyle and 10 or (self.escortStyle and 12 or 18)
    local response = 1 - math.exp(-dt * rate)
    self.thrust = self.thrust + (math.max(-1, math.min(1, vertical / 500)) - self.thrust) * response
    local lagLimit = (self.supportStyle or self.escortStyle) and 2.5 or 1.25
    self.slip = self.slip + (math.max(-lagLimit, math.min(lagLimit, -speed * .006)) - self.slip) * response
    local target = math.max(-4.5, math.min(4.5, -speed * .009))
    local turnResponse = 1 - math.exp(-dt * (target * self.bank < 0 and 26 or rate))
    self.bank = self.bank + (target - self.bank) * turnResponse
    local rollTarget = math.max(-24, math.min(24, speed * .05))
    self.roll = self.roll + (rollTarget - self.roll) * turnResponse
    self.rt.localRotation = Quaternion.Euler(-self.thrust * 5, self.roll, self.bank)
    local hover = (self.supportStyle or self.escortStyle) and .7 or .35
    self.rt.anchoredPosition = Vector2(self.slip, math.sin(time * 3.2 + self.phase) * hover - self.thrust * 1.5)
    self.bodyRt.localScale = Vector3(1 - math.abs(self.thrust) * .015, 1 + self.thrust * .025, 1)
    -- 尾焰向横移的反方向偏转；只改变表现，不改变弹道或炮口的逻辑坐标。
    self.tailRt.localRotation = Quaternion.Euler(0, 0, 180 + self.bank * 2.5)
    if self.weaponPods ~= nil then
        self.deploy = math.min(1, self.deploy + dt / 0.3)
        local slide = 1 - (1 - self.deploy)^3
        for _, pod in ipairs(self.weaponPods) do
            pod.rt.anchoredPosition = Vector2(pod.side * self.podOffset * (0.65 + 0.35 * slide), self.podY)
            pod.glow.color = self.weaponLevel >= 2 and Color(1, 0.75, 0.25, 0.95)
                or Color(0.35, 0.85, 1, 0.95)
        end
    end
    if self.joinAge ~= nil then
        self.joinAge = self.joinAge + dt
        if self.joinAge < 0 then
            -- 分批入场：等待前一架完成一小段飞入，避免多架叠在同一位置。
            self.rt.anchoredPosition = Vector2(self.joinStartX or 0, -65)
            self.rt.localScale = Vector3(0.75, 0.75, 1)
        else
            local progress = math.min(1, self.joinAge / (self.joinDuration or 0.45))
            local eased = 1 - (1 - progress) * (1 - progress)
            local overshoot = progress < 1 and math.sin(progress * math.pi) * 8 or 0
            self.rt.anchoredPosition = Vector2((self.joinStartX or 0) * (1 - eased), -65 * (1 - eased) + overshoot)
            local scale = 0.75 + 0.25 * (1 - (1 - progress) * (1 - progress))
            self.rt.localScale = Vector3(scale, scale, 1)
            if progress >= 1 then self.joinAge = nil end
        end
    end
    if self.leaveAge ~= nil then
        self.leaveAge = self.leaveAge + dt
        if self.leaveAge >= 0 then
            local progress = math.min(1, self.leaveAge / (self.leaveDuration or 0.38))
            local eased = progress * progress
            local side = self.leaveSide or 1
            self.rt.anchoredPosition = Vector2(side * 105 * eased, -18 * eased - 72 * eased * eased)
            local scale = 1 - 0.52 * eased
            self.rt.localScale = Vector3(scale, scale, 1)
            self.rt.localRotation = Quaternion.Euler(0, 0, side * 34 * eased)
            self.group.alpha = 1 - progress
            if progress >= 1 then self.leaveAge, self.leaveDone = nil, true end
        end
    end
    local pulse = 1 + math.sin(time * 25 + self.phase) * 0.08
    local boost = math.min(0.18, math.abs(speed) / 1800) + self.thrust * .32
    local overdriveVisible = self.overdrive and self.weaponLevel >= 2
    if self.overdriveVisible ~= overdriveVisible then
        self.overdriveVisible = overdriveVisible
        self.overdriveGo:SetActive(overdriveVisible)
    end
    if overdriveVisible then
        local modeColor = self.weaponMode == "pierce" and Color(.78, .45, 1, 1)
            or (self.weaponMode == "homing" and Color(.3, 1, .62, 1)
            or Color(1, .68, .22, 1))
        local energyPulse = .5 + .5 * math.sin(time * 12 + self.phase)
        self.overdriveImg.color = Color(modeColor.r, modeColor.g, modeColor.b,
            .16 + energyPulse * .14)
        local auraScale = 1.0 + energyPulse * .12 + math.abs(self.thrust) * .04
        self.overdriveRt.sizeDelta = Vector2(self.bodyRt.sizeDelta.x * 1.45 * auraScale,
            self.bodyRt.sizeDelta.y * 1.36 * auraScale)
    end
    local hasted = self.hasteRemaining > 0
    local visible = hasted and (self.hasteRemaining > 1 or math.sin(time * 18) > 0)
    if self.hasteVisible ~= visible then
        self.hasteVisible = visible
        self.hasteGo:SetActive(visible)
    end
    if visible then
        local strength = self.supportStyle and 0.5 or 1
        self.hasteImg.color = Color(0.25, 1, 0.9, (0.28 + 0.1 * math.sin(time * 8 + self.phase)) * strength)
    end
    local tailColor = hasted and Color(0.3, 1, 0.75, 1) or Color(0.3, 0.85, 1, 0.85)
    if overdriveVisible then
        tailColor = self.weaponMode == "pierce" and Color(.72, .42, 1, 1)
            or (self.weaponMode == "homing" and Color(.25, 1, .58, 1)
            or Color(1, .68, .22, 1))
    end
    self.tailImg.color = tailColor
    self.tailRt.sizeDelta = Vector2(self.tailWidth * (1 + math.max(0, self.thrust) * .18) * (hasted and 1.3 or 1),
        self.tailLength * (pulse + boost) * (hasted and 1.45 or 1))
    if self.fireAge ~= nil then
        self.fireAge = self.fireAge + dt
        local remaining = math.max(0, 1 - self.fireAge / (self.fireDuration or .12))
        self.bodyRt.anchoredPosition = Vector2(0, -(self.fireRecoil or 1.5) * remaining)
        for _, muzzle in ipairs(self.muzzles) do
            muzzle.img.color = Color(self.fireColor.r, self.fireColor.g, self.fireColor.b, remaining)
            local size = self.muzzleSize * (hasted and 1.3 or 1)
            muzzle.rt.sizeDelta = Vector2(size * (0.6 + remaining * 0.4), size)
            if remaining <= 0 then muzzle.go:SetActive(false) end
        end
        if remaining <= 0 then self.fireAge = nil end
    end
    if self.skillAge ~= nil then
        self.skillAge = self.skillAge + dt
        local p = math.min(1, self.skillAge / self.skillDuration)
        local charge = self.skillKind == "blast"
        local scale = charge and (1.65 - p * .95) or (.65 + p * 1.05)
        self.skillRt.sizeDelta = Vector2(self.skillSize * scale, self.skillSize * scale)
        local c = self.skillColor
        self.skillImg.color = Color(c.r, c.g, c.b, charge and (.15 + p * .45) or ((1-p) * .7))
        for i, mote in ipairs(self.skillMotes) do
            local angle = (i-1) * math.pi * .5 + p * .7
            local radius = self.skillSize * (charge and (.75 - p * .55) or (.2 + p * .55))
            mote.rt.anchoredPosition = Vector2(math.cos(angle)*radius, math.sin(angle)*radius)
            mote.img.color = Color(c.r,c.g,c.b,charge and (.35+p*.65) or (1-p))
        end
        if p>=1 then self:CancelSkill() end
    end
end

--- 技能节点跟随飞机的视觉子节点，释放后仍可自由移动；不改炮口和碰撞坐标。
function FlightVisual:PlaySkill(kind)
    if self.skillGo == nil then
        local go = GameObject("SkillPulse", RectTransform)
        go.transform:SetParent(self.go.transform,false)
        go.transform:SetAsFirstSibling()
        self.skillGo,self.skillRt = go,go:GetComponent(RectTransform)
        self.skillImg = go:AddComponent(Image)
        self.skillImg.raycastTarget = false
        self.skillImg:LoadSprite("Assets/Main/Sprites/STG/CombatFx/pulse_ring.png")
        self.skillSize = self.bodyRt.sizeDelta.x * 1.3
        self.skillMotes = {}
        for i=1,4 do
            local mote = GameObject("Energy"..i,RectTransform)
            mote.transform:SetParent(go.transform,false)
            local rt = mote:GetComponent(RectTransform)
            rt.sizeDelta = Vector2(12,22)
            rt.localRotation = Quaternion.Euler(0,0,-(i-1)*90)
            local img = mote:AddComponent(Image)
            img.raycastTarget = false
            img:LoadSprite("Assets/Main/Sprites/STG/CombatFx/impact.png")
            self.skillMotes[i] = {rt=rt,img=img}
        end
    end
    self.skillKind,self.skillAge = kind,0
    self.skillDuration = kind=="blast" and .55 or .36
    self.skillColor = kind=="haste" and Color(.3,1,.7,1)
        or (kind=="double" and Color(1,.8,.35,1) or Color(.4,.85,1,1))
    self.skillGo:SetActive(true)
    self.skillRt.sizeDelta=Vector2(self.skillSize,self.skillSize)
    self.skillImg.color=Color(0,0,0,0)
    for _,mote in ipairs(self.skillMotes) do mote.img.color=Color(0,0,0,0) end
end

function FlightVisual:CancelSkill()
    self.skillAge,self.skillKind=nil,nil
    if self.skillGo then self.skillGo:SetActive(false) end
end

--- 普通增援机减少尾焰和炮口面积，主机与英雄护航机保留完整反馈。
function FlightVisual:SetSupportStyle()
    if self.supportStyle then return end
    self.supportStyle = true
    self.muzzleSize = self.muzzleSize * 0.55
    self.tailWidth, self.tailLength = self.tailWidth * 0.75, self.tailLength * 0.75
end

function FlightVisual:SetEscortStyle()
    self.escortStyle = true
end

function FlightVisual:SetHaste(remaining)
    self.hasteRemaining = math.max(0, remaining or 0)
end

function FlightVisual:SetAircraft(spritePath)
    if spritePath == nil or spritePath == self.spritePath then return end
    self.spritePath = spritePath
    self.bodyImg:LoadSprite(spritePath)
end

function FlightVisual:SetWeaponLevel(level)
    if self.weaponLevel == level then return end
    self.weaponLevel, self.deploy = level, 0
    self.overdrive = level >= 2
    for _, pod in ipairs(self.weaponPods or {}) do pod.go:SetActive(level >= 1) end
end

function FlightVisual:SetWeaponMode(mode)
    if mode ~= "spread" and mode ~= "pierce" and mode ~= "homing" then mode = "spread" end
    self.weaponMode = mode
end

function FlightVisual:PlayFire(level, mode)
    self.fireAge = 0
    self.fireDuration = mode == "pierce" and .18 or (mode == "homing" and .08 or .12)
    self.fireRecoil = mode == "pierce" and 2.8 or (mode == "homing" and 1 or 1.5)
    self.fireColor = self.hasteRemaining > 0 and Color(0.45, 1, 0.75, 1)
        or (mode == "pierce" and Color(.75, .45, 1, 1))
        or (mode == "homing" and Color(.3, 1, .6, 1))
        or (level >= 2 and Color(1, 0.75, 0.25, 1) or Color(0.5, 0.9, 1, 1))
    self.bodyRt.anchoredPosition = Vector2(0, -self.fireRecoil)
    for i, muzzle in ipairs(self.muzzles) do
        local visible = level == 0 and i == 2 or level == 1 and i ~= 2 or level >= 2
        if mode == "pierce" then visible = i == 2 end
        if mode == "homing" then visible = i ~= 2 end
        muzzle.go:SetActive(visible)
        muzzle.img.color = self.fireColor
        muzzle.rt.sizeDelta = Vector2(self.muzzleSize, self.muzzleSize)
    end
end

function FlightVisual:Reset(x, y)
    self:CancelSkill()
    self:SetWeaponLevel(0)
    self:SetWeaponMode("spread")
    self.overdrive = false
    self.overdriveVisible = false
    self.bank, self.roll = 0, 0
    self.thrust, self.slip = 0, 0
    self.lastX = x
    self.lastY = y
    self.joinAge = nil
    self.leaveAge, self.leaveDone = nil, false
    self.group.alpha = 1
    self.fireAge = nil
    self.hasteRemaining, self.hasteVisible = 0, false
    self.hasteGo:SetActive(false)
    self.overdriveGo:SetActive(false)
    self.tailImg.color = Color(0.3, 0.85, 1, 0.85)
    self.bodyRt.anchoredPosition = Vector2(0, 0)
    self.bodyRt.localScale = Vector3.one
    for _, muzzle in ipairs(self.muzzles) do muzzle.go:SetActive(false) end
    self.rt.localScale = Vector3.one
    self.rt.localRotation = Quaternion.identity
    self.rt.anchoredPosition = Vector2(0, 0)
    self.tailRt.sizeDelta = Vector2(self.tailWidth, self.tailLength)
    self.tailRt.localRotation = Quaternion.Euler(0, 0, 180)
end

function FlightVisual:PlayJoin(delay, side)
    self.leaveAge, self.leaveDone = nil, false
    self.group.alpha = 1
    self.joinAge = -(math.max(0, tonumber(delay) or 0))
    self.joinDuration = 0.45
    self.joinStartX = (tonumber(side) or 0) * 58
    self.rt.anchoredPosition = Vector2(self.joinStartX, -65)
    self.rt.localScale = Vector3(0.75, 0.75, 1)
end

function FlightVisual:PlayLeave(delay, side)
    self.joinAge = nil
    self.leaveDone = false
    self.leaveAge = -(math.max(0, tonumber(delay) or 0))
    self.leaveDuration = 0.38
    self.leaveSide = (tonumber(side) or 1) < 0 and -1 or 1
    self.group.alpha = 1
end

function FlightVisual:IsLeaveDone()
    return self.leaveDone == true
end

return FlightVisual
