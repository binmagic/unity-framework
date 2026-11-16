-- Unity MCP: use real UI/pooled objects and restore save methods on every exit.
local v = assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local Theme = require "UI.UIPlaneBattle.Logic.BossPresentation"
local e = CS.UnityEngine
local Image = typeof(e.UI.Image)
local mgr = DataCenter.PlaneBattleDataManager
local oldGold, oldPass = rawget(mgr, "AddGold"), rawget(mgr, "OnLevelPass")
mgr.AddGold, mgr.OnLevelPass = function() end, function() end
local checks = 0
local function check(ok, text) assert(ok, text); checks = checks + 1 end
local function near(a,b) return math.abs(a-b) < .001 end
local function color(actual, rgb, text)
    check(near(actual.r,rgb[1]) and near(actual.g,rgb[2]) and near(actual.b,rgb[3]),text)
end
local ok, err = xpcall(function()
    e.Time.timeScale = 1
    v:_EnterLevel(1001); v:_HideGuide(); v.isChoicePaused = true
    v:_OnStgSpawnBoss("boss_9001")
    local boss = v.boss
    local base = v.battleContentTf.anchoredPosition
    color(boss.img.color, Theme.Get(1).body, "phase one body is gold")
    check(boss.phaseId == 1 and boss.entryActive, "saved phase one enters normally")
    boss:UpdateBossWeaponVisual(.01)
    check(boss.bossParts[1].go.activeSelf and not boss.bossParts[2].go.activeSelf, "entry charge visible without a false shield")
    v:_RefreshBossHud()
    color(v.hudBossFill.color, Theme.Get(1).accent, "phase one health bar shares accent")
    check(v.bossWarningGo:GetComponent(typeof(e.RectTransform)).anchorMax.y == 1 and v.bossWarningText.enableAutoSizing,
        "notice stays under HUD and fits within its compact strip")
    check(v.hudBossStatusText.text:find("入场",1,true), "entry HUD explains charge")
    boss:SetLocalPos(0,1050); boss.stationEntered = true
    local before = #v.combatFx
    v:_UpdateBossCinematic(.01); boss:UpdateBossWeaponVisual(.01)
    check(not boss.entryActive and boss.entryImpactPlayed and boss.rt.localScale.x == 1, "entry settles at normal scale")
    check(#v.combatFx == before + 2 and v.battleShake ~= nil, "entry emits one impact and starts short shake")
    v:_UpdateBossCinematic(.01)
    check(#v.combatFx == before + 2, "entry impact cannot repeat")
    check(not boss.bossParts[1].go.activeSelf, "entry charge retires")
    v:_UpdateBattleShake(.03)
    local bx,by = boss:GetLocalPos()
    check(bx == 0 and by == 1050, "shake never moves boss collision coordinates")
    local root = v.battleContentTf.anchoredPosition
    check(math.abs(root.x-base.x)<=5 and math.abs(root.y-base.y)<=3, "entry shake remains bounded")
    check(not near(root.x,base.x), "shake moves visual battle container")
    v:_UpdateBattleShake(.3)
    root = v.battleContentTf.anchoredPosition
    check(v.battleShake == nil and root.x == base.x and root.y == base.y, "shake restores exact container offset")

    v:_UpdateEnemyFire(boss,5)
    local shot = assert(boss.pendingShot)
    color(v.bossAimLines[1].img.color, Theme.Get(1).accent, "gold warning matches phase one")
    check(shot.bossTheme == Theme.Get(1), "locked volley snapshots phase theme")
    v:_UpdateEnemyFire(boss,shot.remaining)
    local gold = assert(v.bulletPool.active[1])
    color(gold.go:GetComponent(Image).color, Theme.Get(1).accent, "real phase one projectile uses gold")
    boss:UpdateBossWeaponVisual(.01)
    check(boss.cannonParts[2].go.activeSelf, "actual phase one volley flashes muzzle")
    local oldX,oldY = boss:GetLocalPos()
    boss.hp = boss.maxHp * .49
    v:_RefreshBossPhase(boss,false)
    local transition = assert(boss.phaseTransition)
    check(transition.from == 1 and transition.to == 2, "transition retains actual source and destination")
    check(boss.pendingShot == nil and not v.bossAimGo.activeSelf and boss.cannonFireTime == 0, "transition clears old windup and muzzle")
    check(boss.movePattern == "figure_eight" and boss.attackPattern == "sweep_shot", "saved phase two movement and skills retained")
    color(boss.img.color, Theme.Get(2).body, "phase two body becomes red")
    color(gold.go:GetComponent(Image).color, Theme.Get(1).accent, "in-flight phase one bullet keeps its original color")
    v:_UpdateEnemies(.1)
    local x,y = boss:GetLocalPos()
    check(x == oldX and y == oldY and boss.fireTimer == 0, "transition holds boss position and fire timer")
    check(boss.bossParts[1].go.activeSelf and boss.bossParts[2].go.activeSelf, "transition charge and real shield are visible")
    color(boss.bossParts[2].img.color, Theme.Shield, "shield shell uses blue")
    local age = transition.age
    v:_UpdateBossCinematic(0)
    check(transition.age == age, "zero dt pauses transition")
    v.logic:ApplyTimedBuff("freeze",2,0)
    v:_UpdateEnemies(.1); v:_UpdateBossCinematic(.1)
    check(transition.age == age and boss.fireTimer == 0, "freeze pauses transition and fire")
    v.logic:_UpdateTimedBuffs(2)
    v:_UpdateEnemies(.01)
    color(boss.img.color, Theme.Get(2).body, "unfreeze restores red body")
    local px,py = v:GetPlayerPlanePos()
    v.isChoicePaused = false
    v:_OnDragPlayerPlane({delta=e.Vector2(20,20)})
    local nx,ny = v:GetPlayerPlanePos()
    check(nx ~= px and ny ~= py, "player retains both movement axes during transition")
    v.isChoicePaused = true
    v:_RefreshBossHud()
    color(v.hudBossFill.color, Theme.Get(2).accent, "phase two health bar turns red")
    check(v.hudBossStatusText.text:find("阶段转换",1,true) and v.hudBossShieldGo.activeSelf, "transition and shield status are visible")
    v:_UpdateBossCinematic(.4)
    check(transition.released and v.battleShake ~= nil, "transition releases pulse and shake after charge")
    local count = #v.combatFx
    v:_UpdateBossCinematic(.1)
    check(#v.combatFx == count, "transition release fires once")
    v:_UpdateBossCinematic(.3)
    check(boss.phaseTransition == nil and boss.rt.localScale.x == 1, "transition restores exact normal scale")
    boss:UpdateBossWeaponVisual(.01)
    check(not boss.bossParts[1].go.activeSelf, "transition energy ring retires")
    local hp,shield = boss.hp,boss.rageShield
    check(not v:_TakeBattleTargetDamage(boss,10,oldX,oldY) and boss.hp == hp and boss.rageShield == shield-10, "blue shell corresponds to real shield absorption")
    v:_TakeBattleTargetDamage(boss,boss.rageShield,oldX,oldY)
    boss:UpdateBossWeaponVisual(.01); v:_RefreshBossHud()
    check(boss.hp == hp and boss.rageShield == 0, "exact shield break does not damage hull")
    check(not boss.bossParts[2].go.activeSelf and not v.hudBossShieldGo.activeSelf, "shell and shield bar disappear on break")
    color(v.bossWarningBg.color, {Theme.Shield[1]*.34,Theme.Shield[2]*.34,Theme.Shield[3]*.34}, "shield break notice shares blue")
    v:_UpdateEnemyFire(boss,5)
    color(v.bossAimLines[1].img.color, Theme.Get(2).accent, "phase two warning is red")
    v:_UpdateEnemyFire(boss,boss.pendingShot.remaining)
    color(v.bulletPool.active[#v.bulletPool.active].go:GetComponent(Image).color,Theme.Get(2).accent,"real sweep projectile is red")

    v.bulletPool:Clear()
    local function pooled(theme,faction)
        check(v.bulletPool:Fire(0,1000,-1,1,faction or "enemy",0,nil,nil,nil,nil,nil,-260,theme), "pooled shot accepted")
        return v.bulletPool.active[1]
    end
    local b = pooled(Theme.Get(1))
    local go = b.go
    check(go.transform:Find("EnemyHalo"):GetComponent(Image).sprite.name == "pulse_ring", "halo uses neutral art so gold cannot turn green")
    v.bulletPool:Remove(b); b = pooled(Theme.Get(2))
    check(b.go == go, "same object is reused across phases")
    color(go:GetComponent(Image).color,Theme.Get(2).accent,"reused bullet body changes to red")
    color(go.transform:Find("EnemyHalo"):GetComponent(Image).color,Theme.Get(2).accent,"reused halo changes to red")
    v.bulletPool:Remove(b); b = pooled(nil)
    color(go:GetComponent(Image).color,{1,.18,.28},"ordinary enemy bullet restores default color")
    color(go.transform:Find("EnemyHalo"):GetComponent(Image).color,{1,.14,.2},"ordinary halo clears phase tint")
    v.bulletPool:Remove(b); b = pooled(nil,"player")
    check(not go.transform:Find("EnemyHalo").gameObject.activeSelf,"player reuse hides enemy halo")
    color(go:GetComponent(Image).color,{.35,.7,1},"player reuse restores support color")
    v.bulletPool:Remove(b); b = pooled(Theme.Get(1))
    color(go:GetComponent(Image).color,Theme.Get(1).accent,"pool can return to gold without tint leak")
    for _,parts in ipairs({boss.bossParts,boss.cannonParts}) do
        for _,part in ipairs(parts) do check(not part.img.raycastTarget,"Boss effects never intercept input") end
    end
    v:_StartBattleShake(7,.26); v:_UpdateBattleShake(.03)
    local shake = v.battleShake
    v:Update()
    check(v.battleShake == shake and shake.age == .03, "choice pause freezes shake timing")
    root = v.battleContentTf.anchoredPosition
    check(root.x == base.x and root.y == base.y, "choice pause removes transient visual offset")
    v:_BeginBossDefeat(0,1050)
    check(v.battleShake == nil, "defeat resets in-progress shake")
    v.bossDefeat = nil
    v:_StartBattleShake(7,.26); v:_UpdateBattleShake(.03)
    v:_ClearBattleObjects()
    root = v.battleContentTf.anchoredPosition
    check(v.battleShake == nil and root.x == base.x and root.y == base.y, "restart cleanup restores container")
    check(boss.go == nil and boss.bossParts == nil and boss.cannonParts == nil, "cleanup releases all Boss presentation references")
end,debug.traceback)
mgr.AddGold,mgr.OnLevelPass = oldGold,oldPass
v:_ResetBattleShake(); v.isChoicePaused = true
assert(ok,err)
return "Boss presentation PASS " .. checks
