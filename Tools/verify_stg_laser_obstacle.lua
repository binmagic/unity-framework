-- Unity MCP: real RectTransforms and the production laser collision/cycle code.
-- Isolated fixtures never advance battle time or write progression.
local v = assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local Laser = require "UI.UIPlaneBattle.Component.LaserObstacle"
local engine = CS.UnityEngine
local Vector2 = engine.Vector2
local objects, checks = {}, 0
local function check(ok, message) assert(ok, message); checks = checks + 1 end
local function near(a, b) return math.abs(a - b) < .001 end
local function make(active, half, x)
    local laser = Laser.New(v.battleContentTf, {params = {
        initialState = active and "on" or "off", onDuration = .2,
        offDuration = 1.2, safeGap = 300, width = 22, damage = 1,
    }}, x or 0, 600, half or 33)
    objects[#objects + 1] = laser
    return laser
end
local go = engine.GameObject("LaserCollisionFixture", typeof(engine.RectTransform))
go.transform:SetParent(v.battleContentTf, false)
local member = {hero = {id = -1}, rt = go:GetComponent(typeof(engine.RectTransform)), radius = 24}
local hits = 0
local function damage(s, amount)
    check(s == member and amount == 1, "laser preserves damage amount and target")
    hits = hits + 1
    s.invincible = 1 -- Same per-hit immunity contract as HeroCombatState.
end
local function place(x, y)
    member.rt.anchoredPosition = Vector2(x, y)
    member.dead, member.invincible, hits = false, 0, 0
end
local ok, err = xpcall(function()
    local laser = make(true)
    check(laser.safeGap == 300 and laser.gapLeft == -150 and laser.gapRight == 150,
        "configured safety corridor is centered")
    check(laser.left.img.sprite == nil and laser.right.img.sprite == nil,
        "visible beam has no transparent sprite margins")
    check(laser.cores[1].img.color.a > 0 and not laser.cores[1].img.raycastTarget,
        "active core is visible and cannot intercept input")
    place(0, 600); laser:CheckHits({member}, damage)
    check(hits == 0, "center corridor is safe")
    place(-125, 600); laser:CheckHits({member}, damage)
    check(hits == 0, "entire hit circle fits at the safe edge")
    place(-127, 600); laser:CheckHits({member}, damage)
    check(hits == 1, "beam edge hits an overlapping aircraft circle")
    laser:CheckHits({member}, damage)
    check(hits == 1, "invincibility prevents repeated damage")
    place(300, 600); laser:CheckHits({member}, damage)
    check(hits == 1, "right beam is damaging too")
    place(-300, 636); laser:CheckHits({member}, damage)
    check(hits == 0, "vertical extent includes exactly the beam and aircraft radius")
    place(-300, 600); member.dead = true; laser:CheckHits({member}, damage)
    check(hits == 0, "dead aircraft are ignored")
    place(0, 600)
    laser:CheckHits({member}, damage, {[-1] = {x = -300, y = 600}})
    check(hits == 1, "fast drag cannot tunnel from a beam into the gap")
    place(0, 600)
    laser:CheckHits({member}, damage, {[-1] = {x = -300, y = 900}})
    check(hits == 0, "diagonal drag reaching the gap before the beam stays safe")
    place(-300, 600); laser:CheckHits({member}, damage, nil, 800, 400)
    check(hits == 1, "falling laser sweep cannot tunnel through aircraft")
    local off = make(false)
    place(-300, 600); off:CheckHits({member}, damage)
    check(hits == 0 and off.cores[1].img.color.a == 0, "off phase hides the core and causes no damage")
    local y, phase = off.rt.anchoredPosition.y, off.phaseAge
    off:Update(0, {member}, damage)
    check(off.rt.anchoredPosition.y == y and off.phaseAge == phase and hits == 0,
        "pause freezes movement, phase and damage")
    off.rt.anchoredPosition = Vector2(0, 700)
    off:Update(1.2, {member}, damage)
    check(hits == 0 and off.active and near(off.rt.anchoredPosition.y, 460),
        "crossing during off phase stays safe even when the frame ends active")
    local cycle = make(true)
    cycle.rt.anchoredPosition = Vector2(0, 700); place(-300, 600)
    cycle:Update(1.4, {member}, damage)
    check(hits == 0, "large frame does not apply an active phase to an off-phase crossing")
    local moving = make(true)
    moving.rt.anchoredPosition = Vector2(0, 650); place(-300, 600)
    moving:Update(.2, {member}, damage)
    check(hits == 1 and not moving.active, "active crossing damages before switching off")
    local wide = make(true, 255, 1000)
    check(wide.safeGap >= 2 * (255 + 24), "full hero formation gets a traversable corridor")
    check(wide.gapRight <= wide.halfWidth and wide.gapLeft >= -wide.halfWidth,
        "offset corridor stays within the battle area")
    check(near(wide.right.rt.sizeDelta.x, wide.halfWidth - wide.gapRight),
        "beam geometry and collision boundary share the same gap")
    check(not laser:Update(.01, {}, damage), "on-screen obstacle is retained")
    laser.rt.anchoredPosition = Vector2(0, -901)
    check(laser:Update(.01, {}, damage), "off-screen obstacle is recycled")
    laser:Destroy(); laser:Destroy()
    check(laser.root == nil and laser.rt == nil, "cleanup is safe to repeat")
end, debug.traceback)
for _, laser in ipairs(objects) do laser:Destroy() end
go:Destroy()
assert(ok, err)
return "Unity laser obstacle PASS " .. checks .. "; no progression writes"
