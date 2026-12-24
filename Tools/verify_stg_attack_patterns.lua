-- Real Unity objects and saved first-level data. Save calls are suppressed only during this check.
local v=assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local mgr=DataCenter.PlaneBattleDataManager
local oldGold,oldPass=rawget(mgr,"AddGold"),rawget(mgr,"OnLevelPass")
mgr.AddGold,mgr.OnLevelPass=function() end,function() end
local checks=0
local function check(ok,text) assert(ok,text);checks=checks+1 end
local function near(a,b) return math.abs(a-b)<.01 end
local ok,err=xpcall(function()
    CS.UnityEngine.Time.timeScale=1
    v:_EnterLevel(1001);v:_HideGuide()
    local function drag(x,y)
        local px,py=v:GetPlayerPlanePos()
        local scale=v.inputCanvas and v.inputCanvas.scaleFactor or 1
        v.isChoicePaused=false
        v:_OnDragPlayerPlane({delta=CS.UnityEngine.Vector2((x-px)*scale,(y-py)*scale)})
    end
    local function spawn(id,x,y)
        local wave=v.logic.cfg.waveById[id]
        v:_OnStgSpawnRequests({v.logic.waveSpawner:BuildRequest(wave,{x=x/375,y=1700},1)})
        local e=v.enemies[#v.enemies];e:SetLocalPos(x,y);return e
    end
    drag(100,500)
    local heavy=spawn("w_intro_armored",-150,1100)
    v:_UpdateEnemyFire(heavy,heavy.fireInterval)
    local locked=assert(heavy.pendingShot)
    check(locked.pattern=="aimed_shot" and #locked.bullets==3,"saved heavy uses aimed three-shot volley")
    check(heavy.warningLines[1].go.activeSelf,"actual heavy warning is visible")
    local angle=heavy.warningLines[2].rt.localRotation.eulerAngles.z
    check(near(angle,locked.bullets[2].angle),"warning line matches locked projectile direction")
    local remaining=locked.remaining
    v.logic:ApplyTimedBuff("freeze",2,0);v:_UpdateEnemies(.2)
    check(locked.remaining==remaining,"freeze pauses aimed windup")
    v.logic:_UpdateTimedBuffs(2)
    drag(-100,650)
    v:_UpdateEnemyFire(heavy,remaining)
    local bullets=v.bulletPool:GetActiveList()
    check(#bullets==3,"aimed volley fires after full windup")
    check(near(bullets[2].vx,locked.bullets[2].vx) and near(bullets[2].vy,locked.bullets[2].vy),"actual bullets retain pre-dodge aim")
    v.bulletPool:Update(.1)
    check(near(bullets[2].rt.anchoredPosition.x,locked.bullets[2].x+bullets[2].vx*.1),"pooled bullet moves along aimed X")
    check(near(bullets[2].rt.anchoredPosition.y,locked.bullets[2].y+bullets[2].vy*.1),"pooled bullet moves along aimed Y")
    v.bulletPool:Clear()

    v:_OnStgSpawnBoss("boss_9001")
    local boss=v.boss
    boss.entryActive=false;boss.stationEntered=true;boss:SetLocalPos(0,1050)
    local function finishAttack()
        local shot=assert(boss.pendingShot)
        v:_UpdateEnemyFire(boss,shot.remaining)
        while boss.pendingShot do v:_UpdateEnemyFire(boss,shot.burstInterval) end
    end
    local function finishRecovery()
        if boss.attackRecovery then
            v:_UpdateEnemyFire(boss,boss.attackRecovery.settle+boss.attackRecovery.remaining+.01)
        end
    end
    check(#boss.attackSkills==2 and boss.attackPattern=="aimed_shot","phase one starts with saved aimed attack")
    v:_UpdateEnemyFire(boss,5)
    local aimGuide=assert(v.bossAttackGuide,"Boss aimed guide was not created")
    check(aimGuide.Hint.text.text:find("横向闪避",1,true),"aimed guide names horizontal movement after lock")
    check(not aimGuide.Fill.go.activeSelf and not aimGuide.Hint.text.raycastTarget,"aimed hint has no false safe area and never blocks controls")
    finishAttack()
    check(boss.attackPattern=="gap_shot","Boss advances to gap attack")
    finishRecovery();v.bulletPool:Clear();v:_UpdateEnemyFire(boss,5)
    local gap=assert(boss.pendingShot)
    local guide=assert(v.bossAttackGuide,"Boss gap guide was not created")
    check(guide.Fill.go.activeSelf and guide.Hint.text.text:find("绿框",1,true),"gap snapshot displays a named safe corridor")
    local warningOrigin=v.bossAimGo:GetComponent(typeof(CS.UnityEngine.RectTransform)).anchoredPosition
    local leftEdge=warningOrigin.x+guide.EdgeLeft.rt.anchoredPosition.x
    local rightEdge=warningOrigin.x+guide.EdgeRight.rt.anchoredPosition.x
    for _,b in ipairs(gap.bullets) do
        check(b.x<leftEdge or b.x>rightEdge,"green corridor excludes every locked projectile lane")
    end
    for _,name in ipairs({"Fill","EdgeLeft","EdgeRight"}) do
        check(not guide[name].img.raycastTarget,"warning guide never blocks drag or keyboard controls")
    end
    local boundL,boundR=v:_GetPlayerMoveBounds()
    check(gap.gapCenter>=boundL and gap.gapCenter<=boundR,"safe gap is reachable by current formation")
    for _,b in ipairs(gap.bullets) do
        check(math.abs(b.x-gap.gapCenter)>gap.gapHalfWidth,"actual warning snapshot keeps safe gap clear")
    end
    finishAttack()
    for _,b in ipairs(v.bulletPool:GetActiveList()) do
        check(b.vx==0 and b.vy==-260,"gap projectiles preserve advertised parallel lanes")
    end
    v.bulletPool:Clear()
    boss.hp=boss.maxHp*.49;v:_RefreshBossPhase(boss,false)
    check(boss.phaseId==2 and boss.attackPattern=="sweep_shot","phase two switches to horizontal sweep")
    check(not v.bossAimGo.activeSelf and boss.pendingShot==nil,"phase change clears old windup and warning")
    boss.phaseTransition=nil
    drag(0,500)
    v:_UpdateEnemyFire(boss,5)
    local sweep=boss.pendingShot
    check(guide.Hint.text.text:find("上下闪避",1,true),"sweep guide names the available vertical dodge")
    check(near(guide.Fill.rt.anchoredPosition.y+sweep.y,sweep.targetY),"sweep danger band uses the actual locked altitude")
    check(sweep.duration>=1.1 and #sweep.bullets==3,"sweep has a full warning and three lanes")
    check(near(v.bossAimLines[2].rt.localRotation.eulerAngles.z,90),"warning is horizontal in actual RectTransform")
    v.isChoicePaused=true
    v:Update()
    check(boss.pendingShot==sweep and sweep.remaining==sweep.duration,"choice pause preserves sweep")
    v.isChoicePaused=false
    finishAttack()
    bullets=v.bulletPool:GetActiveList()
    check(#bullets==3*sweep.burstCount and bullets[2].vy==0 and bullets[2].vx==240,"actual sweep bursts use horizontal velocity")
    local member=v.heroCombat.state.members[1]
    local hp=member.hp
    drag(0,710)
    v.bulletPool:Update(3.2);v:_CheckEnemyBulletHits(.1)
    check(member.hp==hp,"moving upward evades the locked horizontal lane")
    v.bulletPool:Clear()
    drag(0,500)
    member.invincible=0
    v.bulletPool:Fire(-300,500,-1,1,"enemy",240,nil,nil,nil,nil,nil,0)
    v.bulletPool:Update(2.5);v:_CheckEnemyBulletHits(.1)
    check(member.hp==hp-1,"standing in sweep lane loses real armor through swept collision")
    check(#v.bulletPool:GetActiveList()==0,"horizontal hit recycles its projectile")

    local visual=v.playerFlightVisual
    visual:Reset(0,400);visual:Update(.1,0,0,460)
    local forward=visual.tailRt.sizeDelta.y
    visual:Reset(0,400);visual:Update(.1,0,0,340)
    check(forward>visual.tailRt.sizeDelta.y,"actual plume length distinguishes forward and retreat")
    visual:Reset(0,400);visual:Update(.1,60,0,460)
    check(visual.bank<0 and visual.rt.anchoredPosition.x<0,"actual visual banks and lags sideways")
    for i=1,60 do visual:Update(1/60,60,i/60,460) end
    check(math.abs(visual.bank)<.001 and math.abs(visual.thrust)<.001,"visual settles after release")
    check(v.playerPlaneRt.anchoredPosition.y==500,"visual feedback never moves collision root")
    -- Leave a clean live preview of the horizontal warning for visual inspection.
    v:_EnterLevel(1001);v:_HideGuide();drag(0,500)
    v:_OnStgSpawnBoss("boss_9001")
    boss=v.boss;boss.entryActive=false;boss.stationEntered=true;boss:SetLocalPos(0,1050)
    boss.hp=boss.maxHp*.49;v:_RefreshBossPhase(boss,false);boss.phaseTransition=nil
    v:_UpdateEnemyFire(boss,5)
    v.isChoicePaused=true
    CS.UnityEngine.Time.timeScale=0
end,debug.traceback)
mgr.AddGold,mgr.OnLevelPass=oldGold,oldPass
if not ok then CS.UnityEngine.Time.timeScale=1 end
assert(ok,err)
return "Unity tactical attacks PASS "..checks.."; paused horizontal warning preview"
