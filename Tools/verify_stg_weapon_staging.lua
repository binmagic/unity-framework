-- Unity MCP: presentation timing, damage integral, movement and pooled cleanup.
local v = assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local Secondary = require "UI.UIPlaneBattle.Component.SecondaryWeapon"
local Plane = require "UI.UIPlaneBattle.Component.PlaneUnit"
local weapon = Secondary.New(v.battleContentTf)
local boss = Plane.New(v.battleContentTf, "boss", 9001)
local checks, damage = 0, 0
local function check(value, message) assert(value, message); checks = checks + 1 end
local function near(a, b) return math.abs(a - b) < .001 end
local target = { rt = boss.rt, kind = "boss", collideRadius = 80,
    GetLocalPos = function() return 0, 1100 end }
local function hit(_, amount, _, _, kind)
    if kind == "laser" then damage = damage + amount end
    return false
end
local ok, err = xpcall(function()
    weapon:Update(2.49, 2, 0, 500, {target}, hit)
    check(weapon.charge.go.activeSelf and not weapon.beam.go.activeSelf, "charge precedes pulse")
    check(damage == 0, "charge causes no damage")
    local initialSize = weapon.charge.rt.sizeDelta.x
    weapon:Update(.15, 2, 0, 500, {target}, hit)
    check(weapon.charge.rt.sizeDelta.x < initialSize, "charge converges toward emitter")
    weapon:MoveEmitter(50, 530)
    check(near(weapon.charge.rt.anchoredPosition.x, 50) and near(weapon.charge.rt.anchoredPosition.y, 576), "charge follows player movement")
    local timer = weapon.laserTimer
    weapon:Update(0, 2, 50, 530, {target}, hit)
    check(weapon.laserTimer == timer and damage == 0, "pause preserves charge timing")
    weapon:Update(.16, 2, 0, 500, {target}, hit)
    check(not weapon.charge.go.activeSelf and weapon.beam.go.activeSelf and weapon.halo.go.activeSelf, "pulse replaces charge at original interval")
    check(near(damage, 24 * .16), "pulse damage starts on original fire frame")
    local peakWidth, peakAlpha = weapon.beam.rt.sizeDelta.x, weapon.beam.img.color.a
    check(weapon.contact.go.activeSelf and weapon.origin.go.activeSelf, "pulse has source and contact")
    check(weapon.core.img.color.a > weapon.beam.img.color.a and weapon.beam.img.color.a > weapon.halo.img.color.a, "bright core remains distinct from faint halo")
    weapon:MoveEmitter(30, 520)
    check(near(weapon.halo.rt.anchoredPosition.x, 30) and near(weapon.beam.rt.anchoredPosition.x, 30), "all beam layers move together")
    check(not weapon.contact.go.activeSelf, "moving emitter clears stale hit flare")
    weapon:Update(.23, 2, 0, 500, {target}, hit)
    check(weapon.beam.rt.sizeDelta.x < peakWidth and weapon.beam.img.color.a < peakAlpha, "pulse tapers and fades before ending")
    weapon:Update(.06, 2, 0, 500, {target}, hit)
    check(near(damage, 24 * .45), "presentation preserves complete pulse damage integral")
    check(not weapon.beam.go.activeSelf and not weapon.halo.go.activeSelf and not weapon.origin.go.activeSelf and not weapon.contact.go.activeSelf, "all pulse layers end together")
    weapon:Update(2.2, 2, 0, 500, {target}, hit)
    check(weapon.charge.go.activeSelf, "next charge is reusable")
    weapon:Update(.01, 2, 0, 500, {}, hit)
    check(not weapon.charge.go.activeSelf, "no-target charge cancels")
    weapon:Reset()
    check(not weapon.charge.go.activeSelf and not weapon.halo.go.activeSelf and #weapon.missiles == 0, "reset clears presentation and missiles")
    for _, part in ipairs({weapon.charge, weapon.halo, weapon.beam, weapon.core, weapon.origin, weapon.contact}) do
        check(not part.img.raycastTarget, "weapon presentation never blocks input")
    end
    boss:SetLocalPos(0, 1050)
    boss.pendingShot = { remaining = .375, duration = .75 }
    boss:UpdateBossWeaponVisual(.01)
    check(#boss.cannonParts == 4 and boss.cannonParts[1].go.activeSelf, "Boss charges during actual windup")
    local size = boss.cannonParts[1].rt.sizeDelta.x
    boss.pendingShot.remaining = .1
    boss:UpdateBossWeaponVisual(.01)
    check(boss.cannonParts[1].rt.sizeDelta.x < size, "Boss charge converges with warning")
    boss:PlayAttackFire(); boss.pendingShot = nil
    boss:UpdateBossWeaponVisual(.01)
    check(boss.cannonParts[2].go.activeSelf and boss.cannonParts[2].img.color.g > .7, "actual volley triggers hot muzzle flash")
    local remaining = boss.cannonFireTime
    boss:UpdateBossWeaponVisual(0)
    check(boss.cannonFireTime == remaining, "freeze pauses muzzle flash")
    boss:UpdateBossWeaponVisual(.2)
    for _, part in ipairs(boss.cannonParts) do
        check(not part.go.activeSelf and not part.img.raycastTarget, "Boss muzzle retires without blocking input")
    end
    local x, y = boss:GetLocalPos()
    check(x == 0 and y == 1050 and boss.hp == boss.maxHp, "Boss presentation preserves collision position and health")
end, debug.traceback)
weapon:Delete(); boss:Destroy()
assert(ok, err)
return "Weapon staging PASS " .. checks
