---
--- 探险玩法 战斗 — 战斗单位（僚机 / 敌机 / boss 共用）
--- 首期不做索敌AI，僚机固定向正上方开火（贴合截图：编队跟主机一起平移，
--- 子弹垂直打向前方），命中判定在 View 的主循环里用圆形距离做，不放在单位自身。
---
---@class PlaneUnit
local PlaneUnit = {}
PlaneUnit.__index = PlaneUnit
local FlightVisual = require "UI.UIPlaneBattle.Component.FlightVisual"
local EnemyRole = require "UI.UIPlaneBattle.Logic.EnemyRoleBehavior"
local RolePresentation = require "UI.UIPlaneBattle.Logic.EnemyRolePresentation"
local RoleVisual = require "UI.UIPlaneBattle.Component.EnemyRoleVisual"
local BossPresentation = require "UI.UIPlaneBattle.Logic.BossPresentation"

local GameObject    = CS.UnityEngine.GameObject
local RectTransform = typeof(CS.UnityEngine.RectTransform)
local Image         = typeof(CS.UnityEngine.UI.Image)
local Vector2       = CS.UnityEngine.Vector2
local StgMonsterSpriteMap = require "Game.STG.DataCenter.StgMonsterSpriteMap"
local Color         = CS.UnityEngine.Color

--- 简易内置属性表（首期不建独立怪物配置表，第二期若要扩展再拆出去）
local UNIT_META = {
    [8001] = { size = Vector2(65, 70),  sprite = "enemy_scout", hp = 30,  speed = 220, collideRadius = 35 },
    [8002] = { size = Vector2(90, 77), sprite = "enemy_interceptor", hp = 60,  speed = 260, collideRadius = 40 },
    [9001] = { size = Vector2(180, 155),sprite = "boss", hp = 500, speed = 0, collideRadius = 80 },
}

--- @param kind string "wingman" | "enemy" | "boss"
--- @param metaId number 仅 enemy/boss 需要，查 UNIT_META
function PlaneUnit.New(parentTransform, kind, metaId, aircraftPath)
    local self = setmetatable({}, PlaneUnit)
    self.kind = kind
    self.metaId = metaId
    self.isDead = false
    self.hitFlashTime = 0

    local meta = UNIT_META[metaId]

    local go = GameObject(kind == "wingman" and "Wingman" or (kind == "boss" and "Boss" or "Enemy"), RectTransform)
    go.transform:SetParent(parentTransform, false)

    local rt = go:GetComponent(RectTransform)
    rt.anchorMin = Vector2(0.5, 0)
    rt.anchorMax = Vector2(0.5, 0)
    rt.pivot     = Vector2(0.5, 0.5)

    local img = go:AddComponent(Image)
    img.raycastTarget = false

    if kind == "wingman" then
        rt.sizeDelta = Vector2(42, 51)
        -- 根节点仍是编队/射击的坐标，机身浮动和倾斜留在独立子节点。
        img.color = Color(1, 1, 1, 0)
        self.flightVisual = FlightVisual.New(go.transform, rt.sizeDelta, aircraftPath or "Assets/Main/Sprites/STG/SpaceRaid/wingman_orange.png")
        img = self.flightVisual.bodyImg
        self.hp = 1
        self.maxHp = 1
        self.collideRadius = 24
        self.speed = 0
        self.fireCd = 0
        self.fireInterval = 0.5 -- 每 0.5 秒开一次火
    else
        local sw, sh = StgMonsterSpriteMap.GetSize(metaId)
        rt.sizeDelta = meta and meta.size or Vector2(sw, sh)
        img:LoadSprite(StgMonsterSpriteMap.GetSpritePath(metaId))
        self.hp = meta and meta.hp or 30
        self.maxHp = self.hp
        self.collideRadius = meta and meta.collideRadius or 35
        self.speed = meta and meta.speed or 200 -- 向下移动速度（像素/秒）
        self.flightTime = 0
        self.spawnX = 0
        self.swayAmplitude = 0
        self.swayFrequency = 0
        self.swayPhase = 0
        self.fireTimer = 0
        self.fireInterval = 0
    end

    self.go = go
    self.rt = rt
    self.img = img

    return self
end

-- Reuse existing aircraft art; size, silhouette marker and warning distinguish each role.
function PlaneUnit:ConfigureBehavior(config, canvasHeight)
    if self.kind ~= "enemy" then return end
    self.roleState = EnemyRole.New(config)
    local cfg = self.roleState.config
    self.enemyRole, self.canvasHeight = cfg.role, canvasHeight
    self.shotCount, self.spreadAngle = cfg.shotCount, cfg.spreadAngle
    self.warningDuration = cfg.warningDuration
    self.attackPattern = cfg.attackPattern
    if cfg.role == "armored" then self.fireTimer = math.max(0, self.fireInterval - cfg.warningDuration) end
    self.baseColor = Color(1,1,1,1)
    self.img.color = self.baseColor
    local profile = RolePresentation.Get(cfg.role)
    if profile then
        self.rt.sizeDelta = Vector2(profile.width,profile.height)
        self.collideRadius = profile.radius
        self.img.preserveAspect = true
        self.img:LoadSprite(profile.sprite)
        self.roleVisual = RoleVisual.New(self.go.transform,cfg.role,profile)
    end
end

-- Lines are owned by this aircraft, so concurrent heavy enemies never alter Boss warnings.
function PlaneUnit:ShowAttackWarning(count, spread, length, progress, charge, bullets)
    if not self.warningRoot then
        local root=GameObject("EnemyWarnings",RectTransform)
        root.transform:SetParent(self.go.transform.parent:Find("AttackWarnings") or self.go.transform.parent,false)
        local rt=root:GetComponent(RectTransform)
        rt.anchorMin,rt.anchorMax=Vector2(.5,0),Vector2(.5,0)
        self.warningRoot,self.warningRt=root,rt
    end
    local x,y=self:GetLocalPos()
    self.warningRt.anchoredPosition=Vector2(x,y)
    self.warningLines = self.warningLines or {}
    for i = 1, count do
        local line = self.warningLines[i]
        if not line then
            local go = GameObject("EnemyAttackWarning" .. i, RectTransform)
            go.transform:SetParent(self.warningRoot.transform, false)
            local rt = go:GetComponent(RectTransform)
            rt.pivot = Vector2(.5, 1)
            local img = go:AddComponent(Image)
            img.raycastTarget = false
            line = {go = go, rt = rt, img = img}
            self.warningLines[i] = line
        end
        local ratio = count == 1 and 0 or ((i - 1) / (count - 1) - .5)
        local angle = ratio * spread
        local b = bullets and bullets[i]
        local x, y = self:GetLocalPos()
        line.rt.anchoredPosition = Vector2(0, charge and -self.rt.sizeDelta.y * .5 or -28)
        line.rt.sizeDelta = Vector2(charge and self.collideRadius * 2 or 3, math.max(1, length) / math.cos(angle * math.pi / 180))
        if b then
            angle = b.angle
            line.rt.anchoredPosition = Vector2(b.x - x, b.y - y)
            line.rt.sizeDelta = Vector2(3, b.length)
        end
        line.rt.localRotation = CS.UnityEngine.Quaternion.Euler(0, 0, angle)
        line.img.color = charge and Color(1, .22, .12, .025 + .035 * progress) or Color(1, .65, .18, .25 + .28 * progress)
        line.go:SetActive(true)
    end
    for i = count + 1, #self.warningLines do self.warningLines[i].go:SetActive(false) end
    if charge then self:_ShowChargeLane(length,progress) end
end
function PlaneUnit:HideAttackWarning()
    for _, line in ipairs(self.warningLines or {}) do line.go:SetActive(false) end
    for _, part in ipairs(self.laneParts or {}) do part.go:SetActive(false) end
end

-- Border rails and moving chevrons make direction legible without an opaque red curtain.
function PlaneUnit:_ShowChargeLane(length,progress)
    if not self.laneParts then
        self.laneParts={}
        for i=1,14 do
            local go=GameObject("ChargeLanePart"..i,RectTransform)
            go.transform:SetParent(self.warningRoot.transform,false)
            local rt=go:GetComponent(RectTransform)
            local img=go:AddComponent(Image);img.raycastTarget=false
            self.laneParts[i]={go=go,rt=rt,img=img}
        end
    end
    local width=self.collideRadius*2
    local top=-self.rt.sizeDelta.y*.5
    for i,part in ipairs(self.laneParts) do
        local x,y,w,h,angle
        if i<=2 then
            x,y,w,h,angle=(i==1 and -1 or 1)*width*.5,top-length*.5,2,length,0
        else
            local index=math.floor((i-3)/2)
            local side=i%2==1 and -1 or 1
            x,y,w,h,angle=side*6,top-50-index*140-progress*85,3,18,-side*40
        end
        part.rt.anchoredPosition,part.rt.sizeDelta=Vector2(x,y),Vector2(w,h)
        part.rt.localRotation=CS.UnityEngine.Quaternion.Euler(0,0,angle)
        part.img.color=Color(1,.36,.18,.4+.35*progress)
        part.go:SetActive(i<=2 or y>top-length+10)
    end
end

function PlaneUnit:UpdateRoleVisual(dt)
    if not self.roleVisual then return end
    local phase=self.roleState and self.roleState.phase or "approach"
    local pending=self.pendingShot
    local progress=pending and 1-pending.remaining/pending.duration or nil
    self.roleVisual:Update(dt,phase,progress)
end

function PlaneUnit:SetBossPhase(phaseId)
    if self.kind ~= "boss" then return end
    self.bossTheme = BossPresentation.Get(phaseId)
    self.baseColor = BossPresentation.Color(self.bossTheme.body)
    if self.img and self.hitFlashTime <= 0 and not self.wasFrozen then self.img.color = self.baseColor end
end

-- Small engine lights keep the phase readable between attacks. The large rings
-- appear only during a cinematic or while the real damage-absorbing shield exists.
function PlaneUnit:_UpdateBossAura(dt)
    if not self.bossParts then
        self.bossParts = {}
        for i, name in ipairs({"EnergyRing", "ShieldShell", "LeftEngine", "RightEngine"}) do
            local go = GameObject("Boss" .. name, RectTransform)
            go.transform:SetParent(self.go.transform, false)
            local rt = go:GetComponent(RectTransform)
            local img = go:AddComponent(Image)
            img.raycastTarget = false
            img:LoadSprite("Assets/Main/Sprites/STG/CombatFx/" .. (i == 1 and "pulse_ring.png" or (i == 2 and "shield_hit.png" or "impact.png")))
            self.bossParts[i] = {go = go, rt = rt, img = img}
        end
    end
    self.bossVisualTime = (self.bossVisualTime or 0) + dt
    local theme = self.bossTheme
    local transition = self.phaseTransition
    local p = transition and math.min(1, transition.age / transition.duration) or (self.entryProgress or 0)
    local charge = transition and math.min(1, p / .55) or p
    local energy, shield = self.bossParts[1], self.bossParts[2]
    energy.go:SetActive(self.entryActive == true or transition ~= nil)
    local size = transition and p >= .55 and (180 + (p - .55) / .45 * 150) or (300 - charge * 120)
    energy.rt.sizeDelta = Vector2(size, size)
    energy.img.color = BossPresentation.Color(theme.accent, transition and p >= .55 and (1 - p) * .8 or .12 + charge * .28)
    local shieldRatio = math.max(0, math.min(1, (self.rageShield or 0) / math.max(1, self.rageShieldMax or 1)))
    shield.go:SetActive(shieldRatio > 0)
    local pulse = math.sin(self.bossVisualTime * 5)
    shield.rt.sizeDelta = Vector2(238 + pulse * 3, 218 + pulse * 3)
    shield.img.color = BossPresentation.Color(BossPresentation.Shield, .12 + shieldRatio * .12 + pulse * .025)
    for i = 3, 4 do
        local part = self.bossParts[i]
        part.rt.anchoredPosition = Vector2(i == 3 and -56 or 56, 5)
        part.rt.sizeDelta = Vector2(17 + charge * 7, 25 + charge * 7)
        part.img.color = BossPresentation.Color(theme.accent, .45 + math.sin(self.bossVisualTime * 4) * .08)
    end
end

-- A fixed set of small child particles follows the actual hull. No pooled world
-- explosions, real-time timers, or per-frame allocations are needed.
function PlaneUnit:_UpdateBossDamageVisual()
    local level = BossPresentation.DamageLevel(self.hp,self.maxHp)
    if self.entryActive then level = 0 end
    self.bossDamageLevel = level
    if level > 0 and not self.bossDamageParts then
        self.bossDamageParts = {}
        for i = 1,10 do
            local go = GameObject("BossDamage"..i,RectTransform)
            go.transform:SetParent(self.go.transform,false)
            local rt = go:GetComponent(RectTransform)
            local img = go:AddComponent(Image)
            img.raycastTarget = false
            img:LoadSprite("Assets/Main/Sprites/STG/CombatFx/"..(i <= 6 and "boss_smoke.png" or "energy_bolt.png"))
            self.bossDamageParts[i] = {go=go,rt=rt,img=img}
        end
    end
    if not self.bossDamageParts then return end
    local time = self.bossVisualTime or 0
    for i,part in ipairs(self.bossDamageParts) do
        if i <= 6 then
            local side = i <= 3 and -1 or 1
            local p = (time / (level == 2 and .72 or 1.1) + (i-1)%3/3) % 1
            local size = (level == 2 and 14 or 10) + p * (level == 2 and 32 or 23)
            part.rt.anchoredPosition = Vector2(side*55 + math.sin(p*4+i)*4,18+p*(level == 2 and 48 or 34))
            part.rt.sizeDelta = Vector2(size,size*.9)
            part.rt.localRotation = CS.UnityEngine.Quaternion.Euler(0,0,side*p*70)
            part.img.color = Color(.52,.56,.62,math.sin(p*math.pi)*(level == 2 and .42 or .28))
            part.go:SetActive(level > 0)
        else
            local side = i <= 8 and -1 or 1
            local segment = (i-7)%2
            local pulse = (time*(level == 2 and 4.5 or 2.6) + (side == 1 and .43 or 0)) % 1
            local on = level > 0 and pulse < (level == 2 and .32 or .17)
            part.go:SetActive(on)
            part.rt.anchoredPosition = Vector2(side*(49+segment*7),13+segment*9)
            part.rt.sizeDelta = Vector2(3,level == 2 and 17 or 12)
            part.rt.localRotation = CS.UnityEngine.Quaternion.Euler(0,0,side*(segment == 0 and 28 or -32))
            part.img.color = segment == 0 and Color(.65,.9,1,.85) or Color(1,.75,.34,.8)
        end
    end
    if level > 0 then
        for i = 3,4 do
            local engine = self.bossParts[i]
            local flicker = .5+.5*math.sin(time*(level == 2 and 34 or 19)+i*2)
            local intensity = level == 2 and (.12+.75*flicker) or (.45+.5*flicker)
            engine.img.color = BossPresentation.Color(self.bossTheme.accent,intensity*.6)
            engine.rt.sizeDelta = Vector2(14+intensity*6,18+intensity*10)
        end
    end
end

--- 炮口与锁定弹道同在机身中心下方；蓄能和齐射只改变表现节点。
function PlaneUnit:UpdateBossWeaponVisual(dt)
    if self.kind ~= "boss" or self.isDead or dt <= 0 then return end
    if not self.bossTheme then self:SetBossPhase(self.phaseId) end
    self:_UpdateBossAura(dt)
    self:_UpdateBossDamageVisual()
    if not self.cannonParts then
        self.cannonParts = {}
        for i = 1, 4 do
            local go = GameObject("BossCannon" .. i, RectTransform)
            go.transform:SetParent(self.go.transform, false)
            local rt = go:GetComponent(RectTransform)
            rt.anchoredPosition = Vector2(i >= 3 and (i == 3 and -26 or 26) or 0, -28)
            local img = go:AddComponent(Image)
            img.raycastTarget = false
            img:LoadSprite("Assets/Main/Sprites/STG/CombatFx/" .. (i == 1 and "pulse_ring.png" or "impact.png"))
            go:SetActive(false)
            self.cannonParts[i] = { go = go, rt = rt, img = img }
        end
    end
    self.cannonFireTime = math.max(0, (self.cannonFireTime or 0) - dt)
    local shot = self.pendingShot
    local charging = shot ~= nil and shot.remaining > 0 and not self.entryActive and not self.phaseTransition
    local p = charging and math.max(0, math.min(1, 1 - shot.remaining / shot.duration)) or 0
    local flash = self.cannonFireTime / .18
    for i, part in ipairs(self.cannonParts) do
        part.go:SetActive(charging or flash > 0)
        if charging or flash > 0 then
            local size = i == 1 and (58 - p * 28 + flash * 24) or (12 + p * 12 + flash * 30)
            if i >= 3 then size = size * .55 end
            part.rt.sizeDelta = Vector2(size, size)
            local accent, core = self.bossTheme.accent, self.bossTheme.core
            part.img.color = Color(accent[1] + (core[1] - accent[1]) * flash,
                accent[2] + (core[2] - accent[2]) * flash, accent[3] + (core[3] - accent[3]) * flash,
                math.min(.9, (i == 1 and .16 or .25) + p * .45 + flash * .55))
        end
    end
end

function PlaneUnit:PlayAttackFire()
    if self.kind == "boss" then self.cannonFireTime = .18 end
    if self.roleVisual then self.roleVisual:PlayFire() end
end

function PlaneUnit:SetLocalPos(x, y)
    if self.rt == nil or IsNull(self.rt) then
        return
    end
    self.rt.anchoredPosition = Vector2(x, y)
    if self.warningRt then self.warningRt.anchoredPosition=Vector2(x,y) end
end

function PlaneUnit:GetLocalPos()
    if self.rt == nil or IsNull(self.rt) then
        return 0, 0
    end
    local pos = self.rt.anchoredPosition
    return pos.x, pos.y
end

--- 敌机/boss 每帧向下推进（僚机的位置由编队逻辑在 View 里统一驱动，这里不管）
function PlaneUnit:Update(dt, holdPosition)
    if self.kind == "wingman" or self.isDead then
        return
    end
    self.hitFlashTime = math.max(0, self.hitFlashTime - dt)
    self.img.color = self.hitFlashTime > 0 and Color(1, 0.4, 0.25, 1) or self.baseColor or Color(1, 1, 1, 1)
    if self.healthBarGo ~= nil then
        self.healthBarTime = math.max(0, self.healthBarTime - dt)
        self.healthBarGo:SetActive(self.healthBarTime > 0)
    end
    if holdPosition then return end
    self.flightTime = (self.flightTime or 0) + dt
    local x, y = self:GetLocalPos()
    if self.stationY ~= nil and (self.stationEntered or y <= self.stationY) then
        self.stationEntered = true
        local phase = self.flightTime * (self.swayFrequency or 1)
        local stationX = (self.spawnX or 0) + math.sin(phase) * self.swayAmplitude
        local stationY = self.stationY
        -- Boss 二阶段的 figure_eight：横纵两条正弦曲线组合，形成可辨识的 8 字巡航。
        if self.movePattern == "figure_eight" then
            stationY = stationY + math.sin(phase * 2) * (self.verticalSwayAmplitude or 58)
        end
        self:SetLocalPos(stationX, stationY)
    elseif self.speed and self.speed ~= 0 then
        if self.swayAmplitude and self.swayAmplitude > 0 and (not self.roleState or self.roleState.phase == "approach") then
            x = (self.spawnX or x) + math.sin(self.flightTime * (self.swayFrequency or 1.5) + (self.swayPhase or 0)) * self.swayAmplitude
        end
        local distance = self.speed * dt
        if self.roleState then
            distance = EnemyRole.Step(self.roleState, y, self.canvasHeight, self.speed, dt)
            if self.roleState.phase == "warning" then
                self:ShowAttackWarning(1, 0, y - self.rt.sizeDelta.y * .5, 1 - self.roleState.remaining / self.warningDuration, true)
            elseif self.enemyRole == "charger" then
                self:HideAttackWarning()
            end
        end
        self:SetLocalPos(x, y - distance)
    end
end

--- 冻结表现单独更新，冻结期间不推进飞行和射击计时；最后一秒闪烁预告解冻。
function PlaneUnit:UpdateFreezeVisual(remaining, time)
    local frozen = remaining > 0
    if frozen and self.freezeGo == nil then
        local go = GameObject("FreezeShell", RectTransform)
        go.transform:SetParent(self.go.transform, false)
        local rt = go:GetComponent(RectTransform)
        rt.sizeDelta = self.rt.sizeDelta * 1.3
        self.freezeImg = go:AddComponent(Image)
        self.freezeImg.raycastTarget = false
        self.freezeImg:LoadSprite("Assets/Main/Sprites/STG/CombatFx/shield_hit.png")
        self.freezeGo = go
    end
    local visible = frozen and (remaining > 1 or math.sin(time * 18) > 0)
    if self.freezeGo ~= nil and visible ~= self.freezeVisible then
        self.freezeGo:SetActive(visible)
    end
    self.freezeVisible = visible
    if frozen then
        self.img.color = visible and Color(0.4, 0.82, 1, 1) or Color(0.8, 0.94, 1, 1)
        self.freezeImg.color = Color(0.3, 0.78, 1, 0.45)
    elseif self.wasFrozen then
        self.img.color = self.hitFlashTime > 0 and Color(1, 0.4, 0.25, 1) or self.baseColor or Color(1, 1, 1, 1)
    end
    self.wasFrozen = frozen
end

--- 扣血，返回是否死亡
function PlaneUnit:TakeDamage(damage)
    if self.isDead then
        return true
    end
    self.hp = self.hp - (damage or 0)
    self.hitFlashTime = 0.1
    if self.hp <= 0 then
        self.hp = 0
        self.isDead = true
        return true
    end
    -- 普通敌机仅受损时短暂显示血条，首领继续使用顶部独立血条。
    if self.kind == "enemy" then
        self:_ShowHealthBar()
    end
    return false
end

function PlaneUnit:_ShowHealthBar()
    if self.healthBarGo == nil then
        local go = GameObject("DamageHealthBar", RectTransform)
        go.transform:SetParent(self.go.transform, false)
        local rt = go:GetComponent(RectTransform)
        rt.sizeDelta = Vector2(48, 6)
        rt.anchoredPosition = Vector2(0, -self.rt.sizeDelta.y * 0.5 - 10)
        local bg = go:AddComponent(Image)
        bg.color = Color(0.03, 0.06, 0.09, 0.9)
        bg.raycastTarget = false
        local fillGo = GameObject("Fill", RectTransform)
        fillGo.transform:SetParent(go.transform, false)
        local fillRt = fillGo:GetComponent(RectTransform)
        fillRt.anchorMin = Vector2(0, 0.5)
        fillRt.anchorMax = Vector2(0, 0.5)
        fillRt.pivot = Vector2(0, 0.5)
        fillRt.anchoredPosition = Vector2(1, 0)
        local fill = fillGo:AddComponent(Image)
        fill.color = Color(1, 0.68, 0.2, 1)
        fill.raycastTarget = false
        self.healthBarGo = go
        self.healthBarFillRt = fillRt
    end
    self.healthBarTime = 1.2
    self.healthBarFillRt.sizeDelta = Vector2(46 * math.max(0, math.min(1, self.hp / self.maxHp)), 4)
    self.healthBarGo:SetActive(true)
end

function PlaneUnit:Destroy()
    self.pendingShot, self.attackRecovery = nil, nil
    self.cannonParts, self.cannonFireTime = nil, nil
    self.bossParts, self.bossTheme, self.bossVisualTime = nil, nil, nil
    self.bossDamageParts, self.bossDamageLevel = nil, nil
    if self.warningRoot and not IsNull(self.warningRoot) then self.warningRoot:SetActive(false);self.warningRoot:Destroy() end
    self.warningRoot,self.warningRt=nil,nil
    if self.go ~= nil and not IsNull(self.go) then
        self.go:Destroy()
    end
    self.go = nil
    self.rt = nil
    self.img = nil
    self.flightVisual = nil
    self.healthBarGo = nil
    self.healthBarFillRt = nil
    self.healthBarTime = nil
    self.freezeGo, self.freezeImg = nil, nil
    self.roleState, self.warningLines, self.roleVisual, self.laneParts = nil, nil, nil, nil
end

return PlaneUnit
