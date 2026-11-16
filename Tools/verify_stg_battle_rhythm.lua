-- Unity MCP: actual Boss state machine, pooled projectiles, weapons and lifecycle.
-- All persistence overrides are restored even on failure.
local v=assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local e=CS.UnityEngine
local Profile=require "UI.UIPlaneBattle.Logic.BattleHeroProfile"
local mgr=DataCenter.PlaneBattleDataManager
local oldTeam=Profile.BuildFormation
local oldGold,oldPass=rawget(mgr,"AddGold"),rawget(mgr,"OnLevelPass")
local checks=0
local function check(ok,msg) assert(ok,msg);checks=checks+1 end
local function near(a,b) return math.abs(a-b)<.001 end
local function fresh()
    Profile.BuildFormation=function()
        local team={members={},weaponLevel=2,hullMax=3,wingmanBonus=0}
        for slot=1,5 do
            local hero=Profile.FromConfig(DataCenter.HeroDataManager:GetHeroConfig(1000+slot))
            hero.slot,hero.level=slot,1;team.members[#team.members+1]=hero
        end
        team.leader=team.members[1];return team
    end
    v:_EnterLevel(1001);v:_HideGuide();v.isChoicePaused=true
    Profile.BuildFormation=oldTeam
    v.playerPlaneRt.anchoredPosition=e.Vector2(0,500)
    v:_SetWingmanCount(12);v:_RefreshWingmanFormation()
end
local function bossAtStation()
    v:_OnStgSpawnBoss("boss_9001")
    local boss=v.boss
    boss.entryActive=false;boss.stationEntered=true;boss:SetLocalPos(0,1050)
    return boss
end
local function spawn(id,x,y)
    local wave=assert(v.logic.cfg.waveById[id])
    v:_OnStgSpawnRequests({v.logic.waveSpawner:BuildRequest(wave,{x=x/375,y=1700},1)})
    local unit=v.enemies[#v.enemies];unit:SetLocalPos(x,y);return unit
end
mgr.AddGold,mgr.OnLevelPass=function() end,function() end
local ok,err=xpcall(function()
    e.Time:SetTimeScale(1)
    fresh()
    local boss=bossAtStation()
    check(boss.burstCount==2 and near(boss.recoveryMultiplier,1.25),"saved phase one sequence parsed")
    v:_UpdateEnemyFire(boss,5)
    local shot=assert(boss.pendingShot)
    check(shot.burstCount==2 and #v.bulletPool.active==0,"two bursts advertised before firing")
    v:_UpdateEnemyFire(boss,shot.remaining)
    check(shot.fired==1 and boss.pendingShot==shot and #v.bulletPool.active==3,"first volley preserves live sequence")
    local savedX=shot.bullets[2].vx
    v.playerPlaneRt.anchoredPosition=e.Vector2(-100,650)
    v:_UpdateEnemyFire(boss,shot.burstInterval-.01)
    check(#v.bulletPool.active==3,"no early second burst")
    v.logic:ApplyTimedBuff("freeze",1,0)
    local timer=shot.burstTimer
    v:_UpdateEnemies(.2)
    check(near(shot.burstTimer,timer),"freeze pauses pending burst timer")
    v.logic:_UpdateTimedBuffs(1)
    v:_UpdateEnemyFire(boss,.02)
    check(#v.bulletPool.active==6 and boss.pendingShot==nil,"second burst completes at configured spacing")
    check(near(v.bulletPool.active[5].vx,savedX),"second volley uses original locked aim")
    check(not v.bossAimGo.activeSelf and boss.attackPattern=="gap_shot","sequence clears warning and advances once")
    local recovery=assert(boss.attackRecovery)
    check(recovery.settle>2 and near(recovery.remaining,1.8),"output window waits for projectiles to clear")
    local hp=boss.hp
    v:_TakeBattleTargetDamage(boss,8)
    check(near(boss.hp,hp-8),"no bonus while bullets still crossing battlefield")
    local settle=recovery.settle
    v.logic:ApplyTimedBuff("freeze",1,0);v:_UpdateEnemies(.2)
    check(near(recovery.settle,settle),"freeze pauses recovery consistently")
    v.logic:_UpdateTimedBuffs(1)
    v.bulletPool:Update(settle)
    v:_UpdateEnemyFire(boss,settle+.01)
    v:_RefreshBossHud()
    check(v.hudBossStatusText.text:find("输出窗口",1,true)~=nil,"actual HUD announces actionable output window")
    hp=boss.hp;v:_TakeBattleTargetDamage(boss,8)
    check(near(boss.hp,hp-10) and near(v._lastDamageApplied,10),"window applies 25 percent bonus through real damage path")
    boss.rageShield=20;boss.rageShieldMax=20
    hp=boss.hp;v:_TakeBattleTargetDamage(boss,8)
    check(near(boss.rageShield,10) and boss.hp==hp and v._lastDamageApplied==0,"bonus respects rage shield and HP ledger")
    boss.rageShield=0
    local x,y=boss:GetLocalPos();v:_UpdateEnemies(.1)
    local nx,ny=boss:GetLocalPos()
    check(near(nx,x) and near(ny,y),"Boss holds still during output window")
    boss.hitFlashTime=.1;v:_UpdateEnemies(.2)
    check(boss.hitFlashTime==0,"stationary output window still expires hit flash")
    v:_UpdateEnemyFire(boss,10)
    check(boss.attackRecovery==nil and boss.pendingShot==nil,"recovery expires before next windup")
    hp=boss.hp;v:_TakeBattleTargetDamage(boss,8)
    check(near(boss.hp,hp-8),"bonus ends immediately after window")
    v.bulletPool:Clear();v:_UpdateEnemyFire(boss,5)
    shot=assert(boss.pendingShot)
    for _,b in ipairs(shot.bullets) do
        check(math.abs(b.x-shot.gapCenter)>shot.gapHalfWidth,"both gap bursts reserve whole hero formation")
    end
    v:_UpdateEnemyFire(boss,shot.remaining)
    boss.hp=boss.maxHp*.49;v:_RefreshBossPhase(boss,false)
    check(boss.pendingShot==nil and boss.attackRecovery==nil and not v.bossAimGo.activeSelf,"phase transition cancels in-progress sequence")
    boss.phaseTransition=nil
    v.bulletPool:Clear();v:_UpdateEnemyFire(boss,5)
    shot=assert(boss.pendingShot)
    check(shot.pattern=="sweep_shot" and shot.duration>=1.1,"phase two keeps full horizontal warning")
    v:_UpdateEnemyFire(boss,shot.remaining);v:_UpdateEnemyFire(boss,shot.burstInterval)
    check(#v.bulletPool.active==6 and boss.attackRecovery~=nil,"horizontal sweep uses two locked bursts")
    for _,b in ipairs(v.bulletPool.active) do check(b.vy==0 and b.vx==240,"sweep never retargets or reverses mid-sequence") end
    local _,_,bottom,top=v:_GetPlayerMoveBounds()
    local safeY=shot.targetY-310>=bottom and shot.targetY-310 or top
    for _,member in ipairs(v.heroCombat.state.members) do
        local offset=member.rt.anchoredPosition.y-v.playerPlaneRt.anchoredPosition.y
        for _,b in ipairs(shot.bullets) do
            check(math.abs(safeY+offset-b.y)>member.radius+8,"full hero formation has an altitude clear of every sweep lane")
        end
    end
    v:_ClearBattleObjects()
    check(boss.pendingShot==nil and boss.attackRecovery==nil,"destroy clears timers and pending volleys")

    -- Actual pooled primary shots across frame rates and upgrade levels.
    fresh()
    local summary={}
    for _,fps in ipairs({30,60,120}) do
        for level=0,2 do
            v.logic.weaponLevel=level
            for _,mode in ipairs({"spread","pierce","homing"}) do
                v.logic:SetWeaponMode(mode)
                v.primaryWeaponMode=nil
                local damage,count=0,0
                -- Disable escorts only in this timing fixture; full-team firing checked below.
                local heroes,supports=v.heroEscorts,v.wingmen
                v.heroEscorts,v.wingmen={},{}
                for frame=1,fps*4 do
                    v:_UpdateWingmanFire(1/fps)
                    for _,b in ipairs(v.bulletPool.active) do
                        check(b.primary and b.weaponMode==mode,"primary route stored in real projectile")
                        check(b.vy==(mode=="pierce" and 1200 or (mode=="homing" and 780 or 900)),"weapon modes have distinct flight speeds")
                        damage=damage+b.damage;count=count+1
                    end
                    v.bulletPool:Clear()
                end
                v.heroEscorts,v.wingmen=heroes,supports
                local key=mode..level
                if fps==30 then summary[key]={count,damage}
                else
                    check(math.abs(count-summary[key][1])<=3,"primary cadence stable across frame rates")
                    check(math.abs(damage-summary[key][2])<4,string.format("primary damage stable across frame rates: %s %dHz count=%d/%d damage=%.3f/%.3f",key,fps,count,summary[key][1],damage,summary[key][2]))
                end
            end
        end
    end
    v.logic.weaponLevel=2;v.logic:SetWeaponMode("spread")
    v.bulletPool:Clear();v:_FirePlayerVolley(0,600,2,2,nil,false,nil)
    check(#v.bulletPool.active==1 and near(v.bulletPool.active[1].damage,3),"support single shot retains old triple-volley total damage")
    v.bulletPool:Clear();v:_FirePlayerVolley(0,600,2,2,nil,false,1002)
    check(#v.bulletPool.active==3,"hero escort retains upgraded spread")
    v.bulletPool:Clear();v.logic:SetWeaponMode("homing");v.primaryWeaponMode=nil
    v:_UpdateWingmanFire(.43)
    check(v.primaryBurstShot==true,"homing first round schedules short follow-up")
    v.logic:SetWeaponMode("pierce");v:_UpdateWingmanFire(.01)
    check(v.primaryBurstShot==false and near(v.primaryFireTimer,.01),"route switch clears queued follow-up")
    v.playerFlightVisual:PlayFire(2,"pierce")
    check(v.playerFlightVisual.muzzles[2].go.activeSelf and not v.playerFlightVisual.muzzles[1].go.activeSelf,"pierce has one heavy central muzzle")
    v.playerFlightVisual:PlayFire(2,"homing")
    check(not v.playerFlightVisual.muzzles[2].go.activeSelf and v.playerFlightVisual.muzzles[1].go.activeSelf,"homing uses side muzzles")

    -- Missile target priority and bounded piercing laser with real units.
    fresh()
    local nearLight=spawn("w_intro_swarm",0,750)
    local heavy=spawn("w_intro_armored",180,1000)
    check(v.secondaryWeapon:_FindTarget(v.enemies,0,500,560)==heavy,"missile prioritizes heavy enemy over closer light enemy")
    heavy.isDead=true
    check(v.secondaryWeapon:_FindTarget(v.enemies,0,500,560)==nearLight,"dead priority target yields to live light enemy")
    fresh()
    for i=1,4 do local u=spawn("w_intro_armored",0,650+i*120);u.hp=1000;u.maxHp=1000 end
    local weapon=v.secondaryWeapon
    weapon.level=2;weapon.laserTimer=3;weapon.missileTimer=0
    local hitOrder,damage={},{}
    weapon:Update(.1,2,0,500,v.enemies,function(target,amount)
        hitOrder[#hitOrder+1]=target;damage[#damage+1]=amount
    end)
    check(#hitOrder==3 and hitOrder[1]==v.enemies[1] and hitOrder[3]==v.enemies[3],"laser pierces only first three aligned targets")
    check(near(damage[1],2.4) and near(damage[2],1.68) and near(damage[3],1.176),"laser damage falls off per target")
    local calls=0
    weapon:Reset();weapon.level=2;weapon.laserTimer=3
    weapon:Update(.1,2,0,500,v.enemies,function() calls=calls+1;weapon:Reset() end)
    check(calls==1 and not weapon.beam.go.activeSelf,"mid-hit reset stops remaining laser callbacks")
    v:_EnterLevel(1001);v:_HideGuide();v.isChoicePaused=true
    check(v.primaryWeaponMode==nil and not v.primaryBurstShot and v.boss==nil,"restart clears route cadence and Boss state")
end,debug.traceback)
Profile.BuildFormation=oldTeam
mgr.AddGold,mgr.OnLevelPass=oldGold,oldPass
v.isChoicePaused=true;e.Time:SetTimeScale(1)
assert(ok,err)
STGBattleRhythmReport="Unity battle rhythm PASS "..checks.."; Boss bursts/recovery, 30/60/120Hz weapons, missile priority, piercing laser and restart"
return STGBattleRhythmReport
