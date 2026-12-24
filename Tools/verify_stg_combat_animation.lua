-- Unity MCP: real UI, accepted/rejected casts, damage timing and pooled presentation cleanup.
-- Test fixtures do not write progression or change production combat configuration.
local v=assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local engine=CS.UnityEngine
local Profile=require "UI.UIPlaneBattle.Logic.BattleHeroProfile"
local mgr=DataCenter.PlaneBattleDataManager
local originalTeam=Profile.BuildFormation
local oldGold,oldPass=rawget(mgr,"AddGold"),rawget(mgr,"OnLevelPass")
local checks=0
local function check(ok,message) assert(ok,message);checks=checks+1 end
local function near(a,b) return math.abs(a-b)<.01 end
local function fresh()
    Profile.BuildFormation=function()
        local team={members={},weaponLevel=1,hullMax=3,wingmanBonus=0}
        for slot=1,5 do
            local hero=Profile.FromConfig(DataCenter.HeroDataManager:GetHeroConfig(1000+slot))
            hero.slot,hero.level=slot,1
            team.members[#team.members+1]=hero
        end
        team.leader=team.members[1];return team
    end
    v:_EnterLevel(1001);v:_HideGuide();v.isChoicePaused=true
    Profile.BuildFormation=originalTeam
end
local function spawn(role,x,y)
    local id=({swarm="w_intro_swarm",armored="w_intro_armored",charger="w_intro_charger"})[role]
    local wave=assert(v.logic.cfg.waveById[id])
    v:_OnStgSpawnRequests({v.logic.waveSpawner:BuildRequest(wave,{x=x/375,y=1700},1)})
    local enemy=v.enemies[#v.enemies];enemy:SetLocalPos(x,y);return enemy
end
mgr.AddGold,mgr.OnLevelPass=function() end,function() end
local ok,err=xpcall(function()
    engine.Time:SetTimeScale(1);fresh()
    local c=engine.Color
    local fx=v:_SpawnCombatFx("impact.png",0,900,100,c(1,1,1,1),.2,
        {delay=.1,startScale=.2,endScale=1.4,width=.3,angle=40,fadeIn=.04})
    fx.vx,fx.vy=100,50
    check(not fx.go.activeSelf and fx.img.color.a==0,"delayed FX starts hidden")
    local age=fx.age
    v:_UpdateCombatFx(0)
    check(fx.age==age and fx.rt.anchoredPosition.x==0,"pause freezes delayed FX")
    v:_UpdateCombatFx(.08)
    check(not fx.go.activeSelf and fx.rt.anchoredPosition.x==0,"delay cannot move invisible debris")
    v:_UpdateCombatFx(.04)
    check(fx.go.activeSelf and near(fx.rt.anchoredPosition.x,2),"delay crossing advances only visible motion")
    check(fx.rt.sizeDelta.x<fx.rt.sizeDelta.y and fx.img.color.a>0,"aspect and fade-in are applied")
    v:_UpdateCombatFx(1)
    check(#v.combatFx==0,"finished delayed FX recycles")
    local reused=v:_SpawnCombatFx("impact.png",0,900,44,c(1,1,1,1),.2)
    check(reused==fx and not reused.animation and not reused.vx and not reused.vy and not reused.spin,"reuse clears complete animation and motion state")
    check(reused.go.activeSelf and reused.img.color.a==1 and reused.rt.localRotation.eulerAngles.z==0,"reuse restores visibility, opacity and rotation")
    v:_UpdateCombatFx(1)
    for _,kind in ipairs({"normal","pierce","homing","missile","laser","skill"}) do
        v:_SpawnWeaponImpact(kind,0,900)
        check(#v.combatFx>=1 and #v.combatFx<=2,"bounded local impact for "..kind)
        v:_UpdateCombatFx(.04)
        for _,part in ipairs(v.combatFx) do
            check(not part.img.raycastTarget,"impact does not block input")
            check(part.rt.sizeDelta.x>0 and part.img.color.a>0,"impact is visible "..kind)
        end
        v:_UpdateCombatFx(1)
    end
    for i=1,60 do v:_SpawnWeaponImpact("missile",0,900) end
    check(#v.combatFx==36,"dense hits respect the existing 36-node active cap")
    v:_UpdateCombatFx(1)
    check(#v.combatFxFree<=24,"free pool remains capped at 24")
    local light=spawn("swarm",-210,1050)
    local heavy=spawn("armored",0,1050)
    local charger=spawn("charger",210,1050)
    v:_SpawnEnemyDefeatFx(heavy,0,1050)
    local delayed=0
    for _,part in ipairs(v.combatFx) do if part.age<0 then delayed=delayed+1 end end
    check(delayed>=4,"armored death staggers explosion, afterglow and side bursts")
    v:_UpdateCombatFx(.1)
    check(#v.combatFx>0,"death stages survive the initial flash")
    v:_UpdateCombatFx(1)
    local combat=v.heroCombat
    for _,s in ipairs(combat.state.members) do s.cooldown=0 end
    v.isChoicePaused=false
    for _,kind in ipairs({"double","haste","shield","blast"}) do
        local s
        for _,member in ipairs(combat.state.members) do if member.hero.activeKind==kind then s=member;break end end
        local px,py=s.rt.anchoredPosition.x,s.rt.anchoredPosition.y
        local bullets=#v.bulletPool:GetActiveList()
        check(combat:Cast(s.hero.id),"ready skill accepts "..kind)
        check(s.visual.skillGo.activeSelf and s.visual.skillKind==kind,"accepted cast starts plane presentation "..kind)
        check(s.cooldown==s.hero.activeCooldown and s.casts==1,"presentation does not defer cooldown "..kind)
        s.visual:Update(.08,px,.08,py)
        check(s.visual.skillImg.color.a>0 and not s.visual.skillImg.raycastTarget,"skill ring visible and does not block movement "..kind)
        check(s.rt.anchoredPosition.x==px and s.rt.anchoredPosition.y==py,"skill preserves collision position "..kind)
        local skillAge=s.visual.skillAge
        check(not combat:Cast(s.hero.id) and s.visual.skillAge==skillAge,"cooldown rejection does not restart animation "..kind)
        if kind=="double" then
            check(#v.bulletPool:GetActiveList()==bullets+2,"double releases its two shots immediately")
        elseif kind=="haste" then check(combat.state.hasteRemaining==5,"haste applies immediately")
        elseif kind=="shield" then check(s.shield==2 and s.shieldRemaining==4,"shield applies immediately")
        elseif kind=="blast" then
            local p=assert(combat.pending[1])
            local target
            for _,e in ipairs(v.enemies) do local x,y=e:GetLocalPos();if near(x,p.x) and near(y,p.y) then target=e end end
            local hp=target.hp
            local start=p.innerRt.sizeDelta.x
            combat:Tick(.3)
            check(target.hp==hp and #combat.pending==1,"blast preserves existing windup with no early damage")
            check(p.innerRt.sizeDelta.x<start,"target energy ring converges during windup")
            local remaining=p.remaining
            combat:Tick(0)
            check(p.remaining==remaining,"pause freezes skill charge")
            combat:Tick(.24)
            check(target.hp==hp,"blast waits until original 0.55 second threshold")
            combat:Tick(.02)
            check(#combat.pending==0 and target.hp==math.max(0,hp-65),"blast applies exactly original damage once at release")
            check(s.visual.skillKind=="release","release replaces caster charge")
        end
        s.visual:Update(1,px,1,py)
        check(s.visual.skillAge==nil and not s.visual.skillGo.activeSelf,"skill presentation finishes "..kind)
    end
    combat:CancelPending()
    local blast=combat.state.byId[1002];blast.cooldown=0
    check(combat:Cast(blast.hero.id),"second blast accepted for cancellation fixture")
    combat:CancelPending()
    check(#combat.pending==0 and not blast.visual.skillGo.activeSelf,"cancel removes warning and plane energy")
    blast.cooldown=0;check(combat:Cast(blast.hero.id),"third blast accepted for caster-death fixture")
    combat:Damage(blast.hero.id,blast.hp+blast.shield)
    check(blast.dead and #combat.pending==0 and not blast.visual.skillGo.activeSelf,"caster death clears all pending presentation")
    local double=combat.state.byId[1001];double.cooldown=0
    for _,enemy in ipairs(v.enemies) do enemy:Destroy() end
    v.enemies={}
    check(not combat:Cast(double.hero.id) and double.cooldown==0 and not double.visual.skillGo.activeSelf,"missing target preserves cooldown without animation")
    fresh()
    check(#v.combatFx==0 and #v.combatFxFree==0 and #v.heroCombat.pending==0,"restart clears active, cached and pending FX")
    check(not v.playerFlightVisual.skillAge and (not v.playerFlightVisual.skillGo or not v.playerFlightVisual.skillGo.activeSelf),"restart clears leader skill pose")
end,debug.traceback)
Profile.BuildFormation=originalTeam
mgr.AddGold,mgr.OnLevelPass=oldGold,oldPass
v.isChoicePaused=true
assert(ok,err)
STGCombatAnimationReport="Unity combat animation PASS "..checks.."; save methods restored"
return STGCombatAnimationReport
