-- Unity MCP: actual damage path and dense-fire rendering. Fixtures never write progression.
local v=assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local e=CS.UnityEngine
local P=require "UI.UIPlaneBattle.Logic.BattleHeroProfile"
local mgr=DataCenter.PlaneBattleDataManager
local oldTeam=P.BuildFormation
local oldGold,oldPass=rawget(mgr,"AddGold"),rawget(mgr,"OnLevelPass")
local checks=0
local function check(ok,msg) assert(ok,msg);checks=checks+1 end
local function near(a,b) return math.abs(a-b)<.01 end
local function fresh()
    P.BuildFormation=function()
        local team={members={},weaponLevel=2,hullMax=3,wingmanBonus=0}
        for slot=1,5 do
            local hero=P.FromConfig(DataCenter.HeroDataManager:GetHeroConfig(1000+slot))
            hero.slot,hero.level=slot,1;team.members[#team.members+1]=hero
        end
        team.leader=team.members[1];return team
    end
    v:_EnterLevel(1001);v:_HideGuide();v.isChoicePaused=true
    P.BuildFormation=oldTeam
    v.playerPlaneRt.anchoredPosition=e.Vector2(0,500)
    v:_SetWingmanCount(12);v:_RefreshWingmanFormation()
end
local function spawn(role,x,y)
    local wave=assert(v.logic.cfg.waveById["w_intro_"..role])
    v:_OnStgSpawnRequests({v.logic.waveSpawner:BuildRequest(wave,{x=x/375,y=1700},1)})
    local unit=v.enemies[#v.enemies];unit:SetLocalPos(x,y);return unit
end
mgr.AddGold,mgr.OnLevelPass=function() end,function() end
local ok,err=xpcall(function()
    e.Time:SetTimeScale(1);fresh()
    local c=v.heroCombat
    local s=c.state.byId[v.battleHero.id]
    local id=s.hero.id
    check(#c.state.members==5 and #v.wingmen==12,"full formation fixture")
    local max=s.hp
    c.state:GrantShield(2,4)
    check(c:Damage(id,1)==0 and s.hp==max and s.shield==1,"shield-only hit keeps hull")
    check(s.feedback.kind=="shield" and s.feedback.go.activeSelf,"shield-only hit starts cyan pulse")
    check(s.body.color.g>.8 and s.body.color.b>.8,"shield hit never uses red hull flash")
    check(c.damageText.text=="护盾吸收","leader shield message uses actual result")
    local age=s.feedback.age
    check(c:Damage(id,1)==0 and s.shield==1 and s.feedback.age==age,"invincibility prevents damage and feedback restart")
    c:Tick(0)
    check(s.feedback.age==age,"pause freezes hit pulse")
    c:Tick(.71)
    check(not s.feedback.go.activeSelf and s.body.color.a==1,"pulse and invincibility fade cleanly")
    c:Damage(id,1)
    check(s.shield==0 and s.hp==max and s.feedback.kind=="shield_break","last shield hit uses separate break pulse")
    check(c.damageText.text=="护盾已耗尽","shield break gets an explicit message")
    c:Tick(.71)
    c:Damage(id,1)
    check(s.hp==max-1 and s.feedback.kind=="hull","hull feedback requires actual lost HP")
    check(s.body.color.g<.6 and c.damageText.text=="装甲受损 -1","orange-red flash and actual loss label")
    c:Tick(.71);c:Damage(id,1)
    check(s.hp==1 and s.feedback.danger.activeSelf,"one armor starts restrained danger ring")
    c:Tick(.9)
    check(c.damageGo.activeSelf and c.damageText.text=="装甲濒危 · 注意躲避","danger label persists after hit notice")
    local alpha=s.feedback.dangerImg.color.a
    c:Tick(.2)
    check(alpha~=s.feedback.dangerImg.color.a,"danger ring breathes gradually")
    check(s.body.color.a==1 and s.body.color.g==1,"danger does not hide the aircraft")
    c.state:GrantShield(2,4);c:Refresh()
    check(c.damageText.text=="装甲濒危 · 护盾保护中","low hull distinguishes temporary protection")
    c:Repair(1)
    check(s.hp==2 and not s.feedback.danger.activeSelf and not c.damageGo.activeSelf,"repair clears persistent danger presentation")
    -- Shield spill retains original accounting, with hull feedback taking precedence.
    c:Tick(.71);c:Damage(id,3)
    check(s.hp==1 and s.shield==0 and s.feedback.kind=="hull","shield spill uses hull feedback with unchanged loss")
    check(v.battleStats.taken[id]==3 and v.battleStats.absorbed[id]==4,"feedback does not change damage ledger")
    local hero=c.state.byId[1002]
    c:Damage(hero.hero.id,hero.hp+hero.shield)
    check(hero.dead and not hero.feedback.go.activeSelf and not hero.feedback.danger.activeSelf,"dead escort has no lingering feedback")
    c:ClearDamageFeedback()
    check(not c.damageGo.activeSelf and not s.feedback.go.activeSelf and not s.feedback.danger.activeSelf,"result cleanup removes all damage decoration")
    fresh();c=v.heroCombat;s=c.state.byId[v.battleHero.id]
    check(not c.damageGo.activeSelf and not s.feedback.go.activeSelf and not s.feedback.danger.activeSelf,"restart clears danger and shield/hull hit state")
    local heavy=spawn("armored",0,1060)
    local charger=spawn("charger",250,1150)
    charger:ShowAttackWarning(1,0,820,.6,true)
    check(charger.warningRoot.transform.parent==v.attackWarningRootTf,"charger rails use dedicated warning layer")
    charger:SetLocalPos(240,1140)
    check(charger.warningRt.anchoredPosition.x==240 and charger.warningRt.anchoredPosition.y==1140,"detached warning follows actual unit without moving it")
    local root=charger.warningRoot
    for i=1,10 do charger:ShowAttackWarning(1,0,820,.6,true) end
    check(charger.warningRoot==root and #charger.laneParts==14,"warning nodes remain reusable")
    v:_UpdateEnemyFire(heavy,heavy.fireInterval)
    check(heavy.warningLines[1].go.activeSelf,"heavy aim warning remains visible")
    v:_CreateStgGateVisual(v.logic.cfg.trapById.gate_plus2_left)
    local gate=v.gates[#v.gates];gate.rt.anchoredPosition=e.Vector2(-160,900)
    for i=1,120 do
        local source=i<=36 and 1002 or nil
        v.bulletPool:Fire((i%15-7)*42,550+math.floor(i/15)*65,1,1,"player",0,2,false,source,false,i%2==0 and "pierce" or "homing")
    end
    for i=1,24 do v.bulletPool:Fire((i%8-3.5)*65,700+math.floor(i/8)*150,-1,1,"enemy",0) end
    for i=1,40 do v:_SpawnWeaponImpact("missile",(i%7-3)*65,850+(i%4)*50) end
    local amount=#v.bulletPool:GetActiveList()
    local bullet=v.bulletPool:GetActiveList()[1]
    local bx,by=bullet.rt.anchoredPosition.x,bullet.rt.anchoredPosition.y
    spawn("swarm",-230,1200) -- Spawn after enemies and FX to exercise late sibling creation.
    v.secondaryWeapon:Update(.1,2,0,500,v.enemies,v.secondaryHitCallback)
    v:_RefreshBattleDrawOrder()
    local fxOrder=v.combatFxRootTf:GetSiblingIndex()
    local gateOrder=gate.go.transform:GetSiblingIndex()
    local warningOrder=v.attackWarningRootTf:GetSiblingIndex()
    local enemyOrder=v.bulletPool.enemyLayer:GetSiblingIndex()
    check(fxOrder<gateOrder and gateOrder<warningOrder and warningOrder<enemyOrder,"gate, danger warnings and enemy bullets stay above explosion layer")
    check(v.playerPlaneGo.transform:GetSiblingIndex()>fxOrder and v.playerPlaneGo.transform:GetSiblingIndex()<gateOrder,"leader stays readable above explosions and below gate information")
    for _,unit in ipairs(v.heroEscorts) do check(unit.go.transform:GetSiblingIndex()>fxOrder,"hero escorts and their damage feedback stay above explosion layer") end
    check(v.secondaryWeapon.root.transform:GetSiblingIndex()<gateOrder,"laser and missile trail cannot cover gate text")
    check(enemyOrder==v.battleContentTf.childCount-1,"enemy bullets remain topmost after new aircraft and effects")
    check(#v.bulletPool:GetActiveList()==amount and bullet.rt.anchoredPosition.x==bx and bullet.rt.anchoredPosition.y==by,"ordering does not move, remove or recolor projectile state")
    v:_RefreshBattleDrawOrder()
    check(v.combatFxRootTf:GetSiblingIndex()==fxOrder and gate.go.transform:GetSiblingIndex()==gateOrder,"stable rendering order stays stable next frame")
    for _,b in ipairs(v.bulletPool:GetActiveList()) do
        local img=b.go:GetComponent(typeof(e.UI.Image))
        check(not img.raycastTarget,"bullets do not block movement")
        if b.faction=="enemy" then check(img.color.a==1 and b.rt.sizeDelta.x==16,"enemy bullet remains full strength and same size")
        elseif not b.sourceId then check(img.color.a<=.601,"reinforcement pierce/homing rounds keep reduced opacity") end
    end
    for _,fx in ipairs(v.combatFx) do check(fx.rt.parent==v.combatFxRootTf and not fx.img.raycastTarget,"pooled FX stays inside lower noninteractive layer") end
    for _,member in ipairs(c.state.members) do
        check(not member.feedback.img.raycastTarget and not member.feedback.dangerImg.raycastTarget,"damage decoration does not block drag or clicks")
    end
    charger:Destroy()
    check(charger.warningRoot==nil,"enemy destruction clears independent warning root")
    fresh()
    -- Unity Destroy is deferred until end of frame; old warnings must hide immediately.
    local visible=0
    for i=0,v.attackWarningRootTf.childCount-1 do if v.attackWarningRootTf:GetChild(i).gameObject.activeSelf then visible=visible+1 end end
    check(visible==0,"restart immediately hides detached warnings before deferred destruction")
end,debug.traceback)
P.BuildFormation=oldTeam
mgr.AddGold,mgr.OnLevelPass=oldGold,oldPass
v.isChoicePaused=true
assert(ok,err)
STGDamageReadabilityReport="Unity damage/readability PASS "..checks.."; five heroes, 12 supports, 144 bullets, capped 36 FX; save methods restored"
return STGDamageReadabilityReport
