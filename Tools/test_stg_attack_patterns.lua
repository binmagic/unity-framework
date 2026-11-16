package.path = "Assets/Main/LuaScripts/?.lua;" .. package.path
local Attack = require "UI.UIPlaneBattle.Logic.EnemyAttackPattern"
local checks = 0
local function check(ok, text) assert(ok, text); checks = checks + 1 end
local function near(a,b) return math.abs(a-b)<.001 end
local aimed = Attack.Build("aimed_shot", {x=-180,y=1000,playerX=80,playerY=500,count=3,spread=14})
local middle = aimed.bullets[2]
local time = (1000-500)/-middle.vy
check(near(middle.x+middle.vx*time,80),"aimed center bullet reaches captured player position")
check(near(middle.y+middle.vy*time,500),"aim includes vertical player position")
for _,b in ipairs(aimed.bullets) do
    check(near(b.vx*b.vx+b.vy*b.vy,310*310),"aimed speed independent of angle")
    check(near(math.sin(b.angle*math.pi/180)*310,b.vx),"warning angle matches aimed velocity")
end
local low = Attack.Build("aimed_shot", {x=-180,y=1000,playerX=80,playerY=270,count=1})
check(low.bullets[1].vx < middle.vx,"vertical movement changes subsequent aim")
for _,i in ipairs({1,2}) do
    local sweep = Attack.Build("sweep_shot",{playerY=500,index=i})
    check(#sweep.bullets==3,"sweep uses a limited three-bullet lane")
    for _,b in ipairs(sweep.bullets) do
        check(b.vy==0 and math.abs(b.vx)==240,"sweep moves horizontally")
        check((i==1 and b.x<0 and b.vx>0) or (i==2 and b.x>0 and b.vx<0),"alternating edge starts inside recycle bounds")
        check(math.abs(b.y-500)<=48,"sweep targets locked altitude")
    end
end
for _,half in ipairs({50,145,255}) do
    for _,index in ipairs({1,2}) do
        local gap=Attack.Build("gap_shot",{y=1050,formationHalfWidth=half,left=-110,right=110,index=index})
        check(#gap.bullets>0,"gap retains an attacking side even with full hero team")
        check(math.abs(gap.gapCenter)<=110,"safe center stays reachable by the full formation")
        for _,b in ipairs(gap.bullets) do
            check(math.abs(b.x-gap.gapCenter)>half+26,"every living hero fits within safe passage")
            check(b.vy<0 and b.vx==0,"gap wall does not drift into safe passage")
        end
    end
end
local old=Attack.Build("spread_shot",{x=0,y=1000,count=3,spread=32})
check(near(old.bullets[1].vx,math.tan(-16*math.pi/180)*310) and old.bullets[2].vx==0,"legacy spread velocity preserved")

-- Real View integration with only engine/decorative dependencies stubbed.
dofile("Tools/test_stg_flight_controls.lua")
local View=require "UI.UIPlaneBattle.View.UIPlaneBattleView"
local fired={}
local v=setmetatable({battleContentTf={rect={width=750,height=1625}},heroEscorts={},bossAimLines={},
    GetPlayerPlanePos=function() return 100,500 end,
    _GetPlayerMoveBounds=function() return -250,250,250,760 end,
    _ShowBossAim=function(self,shot) self.warning=shot end,_HideBossAim=function() end,
    _PlayBossSound=function() end,
    bulletPool={Fire=function(_,...) fired[#fired+1]={...} end}}, {__index=View})
local enemy={kind="boss",stationEntered=true,phaseId=1,fireInterval=2.8,shotCount=3,spreadAngle=14,
    PlayAttackFire=function() end,
    attackPattern="aimed_shot",GetLocalPos=function() return -100,1050 end,
    attackSkills={{skillId="aimed_shot",interval=2.8,bulletCount=3,spreadAngle=14},
        {skillId="sweep_shot",interval=2.6,bulletCount=3}}}
v:_UpdateEnemyFire(enemy,3)
check(enemy.pendingShot==v.warning and #fired==0,"windup snapshot is displayed before any bullet fires")
local shot=enemy.pendingShot
v.GetPlayerPlanePos=function() return -100,270 end
v:_UpdateEnemyFire(enemy,0)
check(enemy.pendingShot==shot and #fired==0,"zero dt pauses windup")
v:_UpdateEnemyFire(enemy,shot.remaining)
check(#fired==3 and near(fired[2][6],shot.bullets[2].vx) and near(fired[2][12],shot.bullets[2].vy),"fire uses locked trajectory after player moved")
check(enemy.attackPattern=="sweep_shot" and enemy.fireInterval==2.6,"Boss rotates to next configured skill")
v:_UpdateEnemyFire(enemy,3)
check(enemy.pendingShot.duration>=1.1,"horizontal sweep always gives full warning")
v:_UpdateEnemyFire(enemy,enemy.pendingShot.remaining)
check(enemy.attackPattern=="aimed_shot","Boss skill sequence wraps")

-- The real FlightVisual update, using value-type substitutes for Unity vectors.
CS.UnityEngine.Quaternion.Euler=function(x,y,z) return {x=x,y=y,z=z} end
local function vector3(x,y,z) return {x=x,y=y,z=z} end
CS.UnityEngine.Vector3=setmetatable({one=vector3(1,1,1)},{__call=function(_,...) return vector3(...) end})
package.loaded["UI.UIPlaneBattle.Component.FlightVisual"]=nil
local Visual=require "UI.UIPlaneBattle.Component.FlightVisual"
local function visual()
    return setmetatable({bank=0,roll=0,thrust=0,slip=0,lastX=0,lastY=400,phase=0,rt={},bodyRt={},
        tailRt={},tailImg={},tailWidth=20,tailLength=40,muzzleSize=20,hasteRemaining=0,hasteVisible=false,
        hasteGo={SetActive=function() end}}, {__index=Visual})
end
local forward,back=visual(),visual()
forward:Update(.1,40,0,460);back:Update(.1,40,0,340)
check(forward.tailRt.sizeDelta.y>back.tailRt.sizeDelta.y,"forward thrust extends plume; retreat contracts it")
check(forward.bodyRt.localScale.y>1 and back.bodyRt.localScale.y<1,"forward and reverse have distinct body feedback")
check(forward.bank<0 and forward.slip<0,"horizontal movement banks and trails visually")
local initialBank=forward.bank
for i=1,60 do forward:Update(1/60,40,i/60,460) end
check(math.abs(forward.bank)<math.abs(initialBank)*.01 and math.abs(forward.thrust)<.001,"release smoothly returns to neutral")
local thrust=back.thrust;back:Update(0,0,0,0)
check(back.thrust==thrust,"pause leaves flight feedback unchanged")
local fast,slow=visual(),visual()
fast:Update(.1,48,0,400);slow:Update(.1,21.6,0,400)
check(fast.roll>slow.roll and slow.roll>0,"precision movement has a gentler wing roll")
check(math.abs(fast.bank)<=4.5 and fast.roll<=24,"forward-facing turn stays bounded")
check(math.abs(fast.slip)<=1.25,"leader art remains close to actual collision point")
check(fast.tailRt.localRotation.z<180,"plume bends opposite to rightward motion")
fast:Update(.1,0,.1,400)
check(fast.bank>0 and fast.roll<0,"opposite input reverses pose within 100ms")
check(fast.tailRt.localRotation.z>180,"plume follows the reversed turn")
for _,fps in ipairs({30,60,120}) do
    local a=visual()
    for i=1,fps do a:Update(1/fps,480*i/fps,i/fps,400) end
    check(near(a.roll,24) and near(a.bank,-4.32),"sustained turn is consistent across frame rates")
    for i=1,math.floor(fps*.5) do a:Update(1/fps,480,1+i/fps,400) end
    check(math.abs(a.roll)<.01 and math.abs(a.slip)<.001,"release settles without root drift")
end
local leader,escort,support=visual(),visual(),visual()
escort:SetEscortStyle();support:SetSupportStyle()
leader:Update(.05,24,0,400);escort:Update(.05,24,0,400);support:Update(.05,24,0,400)
check(leader.roll>escort.roll and escort.roll>support.roll,"three aircraft types settle at distinct rates")
local parked=visual()
for i=1,60 do
    parked:Update(1/60,0,i/60,400)
    check(math.abs(parked.rt.anchoredPosition.y)<=.35,"idle leader hover stays below half a pixel")
end
print("STG attack patterns PASS "..checks)
