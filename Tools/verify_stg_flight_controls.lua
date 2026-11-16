-- Run in Unity's Lua VM with UIPlaneBattle open and GameView focused.
-- Only device key state and the temporary test team are substituted; saves are suppressed.
local v=assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local engine=CS.UnityEngine
local Profile=require "UI.UIPlaneBattle.Logic.BattleHeroProfile"
local mgr=DataCenter.PlaneBattleDataManager
local originalTeam=Profile.BuildFormation
local originalInput=rawget(engine,"Input")
local oldGold,oldPass=rawget(mgr,"AddGold"),rawget(mgr,"OnLevelPass")
local held,checks={},0
local function check(ok,text) assert(ok,text);checks=checks+1 end
local function near(a,b) return math.abs(a-b)<.01 end
local function press(...)
    held={}
    for _,key in ipairs({...}) do held[tostring(key)]=true end
end
local function position(x,y)
    v.playerPlaneRt.anchoredPosition=engine.Vector2(x,y)
    v:_RefreshWingmanFormation()
end
local function sample(dt)
    local x,y=v:GetPlayerPlanePos()
    v:_UpdateKeyboardInput(dt or .1)
    local nx,ny=v:GetPlayerPlanePos()
    return nx-x,ny-y
end
mgr.AddGold,mgr.OnLevelPass=function() end,function() end
local ok,err=xpcall(function()
    engine.Time:SetTimeScale(1)
    Profile.BuildFormation=function()
        local team={members={},weaponLevel=1,hullMax=3,wingmanBonus=0}
        for slot=1,5 do
            local hero=Profile.FromConfig(assert(DataCenter.HeroDataManager:GetHeroConfig(1000+slot)))
            hero.slot,hero.level=slot,1
            team.members[#team.members+1]=hero
        end
        team.leader=team.members[1]
        return team
    end
    v:_EnterLevel(1001);v:_HideGuide()
    Profile.BuildFormation=originalTeam
    v:_SetWingmanCount(12)
    engine.EventSystems.EventSystem.current:SetSelectedGameObject(nil)
    check(engine.Application.isFocused,"GameView must have focus")
    rawset(engine,"Input",{GetKey=function(key) return held[tostring(key)] or false end})
    local key=engine.KeyCode
    local left,right,bottom,top=v:_GetPlayerMoveBounds()
    local height=v.battleContentTf.rect.height
    check(left==-300 and right==300,"full hero team retains leader horizontal range")
    check(top>height*.5-52 and top+52<=height*2/3+.01,"full formation can advance beyond old lower half")
    for _,x in ipairs({left,0,right}) do
        position(x,top)
        for i,unit in ipairs(v.heroEscorts) do
            local ux,uy=unit:GetLocalPos()
            check(math.abs(ux)+unit.rt.sizeDelta.x*.5<=375-12+.01,"hero remains inside edge")
            check(uy+unit.rt.sizeDelta.y*.5<=height-380,"hero remains below HUD")
            if i>1 then
                local first=v.heroEscorts[1]
                check(near(ux-first.rt.anchoredPosition.x,unit.formationOffset.x-first.formationOffset.x),
                    "edge regroup retains hero spacing")
            end
        end
        for _,unit in ipairs(v.wingmen) do
            local ux,uy=unit:GetLocalPos()
            check(math.abs(ux)+21<=375 and uy+25.5<=height-380,"support remains inside battlefield")
        end
    end
    position(0,500);press(key.W)
    local dx,dy=sample()
    check(near(dx,0) and near(dy,48),"regular keyboard speed")
    for _,shift in ipairs({key.LeftShift,key.RightShift}) do
        position(0,500);press(key.W,shift)
        dx,dy=sample()
        check(near(dy,21.6),"either Shift enables 45 percent speed")
        press(key.W);dx,dy=sample()
        check(near(dy,48),"release restores speed")
    end
    position(0,500);press(key.W,key.D,key.LeftShift,key.RightShift)
    dx,dy=sample()
    check(near(math.sqrt(dx*dx+dy*dy),21.6),"slow diagonal normalized without stacking")
    press();dx,dy=sample()
    check(dx==0 and dy==0,"key release stops motion")
    for _,flag in ipairs({"isBattleOver","isInLevelSelect","isChoicePaused","bossDefeat"}) do
        local previous=v[flag];v[flag]=true;press(key.W,key.LeftShift)
        dx,dy=sample();v[flag]=previous
        check(dx==0 and dy==0,"input blocked during "..flag)
    end
    engine.Time:SetTimeScale(0);dx,dy=sample()
    check(dx==0 and dy==0,"global pause blocks slow movement")
    engine.Time:SetTimeScale(1)
    position(right-1,top-1);press(key.D,key.W);sample(1)
    local x,y=v:GetPlayerPlanePos()
    check(near(x,right) and near(y,top),"keyboard clamps expanded area")
    position(0,500);press(key.W,key.LeftShift);sample()
    local scale=v.inputCanvas.scaleFactor
    v:_OnDragPlayerPlane({delta=engine.Vector2(20*scale,-10*scale)})
    x,y=v:GetPlayerPlanePos()
    check(near(x,20) and near(y,511.6),"mouse follows precise keyboard position")
    -- A right-edge hero stays at x342 while the leader keeps moving.
    position(220,500);v.bulletPool:Clear()
    local outer=v.heroCombat.state.byId[1005]
    local hp=outer.hp
    v.bulletPool:Fire(300,655,-1,1,"enemy",0)
    v:_MovePlayerPlane(60,0)
    check(outer.hp==hp and #v.bulletPool:GetActiveList()==1,"stationary edge hero avoids phantom input collision")
    v.bulletPool:Clear();position(0,500)
    v.bulletPool:Fire(276,655,-1,1,"enemy",0)
    v:_MovePlayerPlane(150,0)
    check(outer.hp==hp-1 and #v.bulletPool:GetActiveList()==0,"actual escort regroup path receives real damage")
    local savedX=v.heroEscorts[2].rt.anchoredPosition.x
    v.heroEscorts[4].isDead=true;v:_RefreshWingmanFormation()
    check(near(savedX,v.heroEscorts[2].rt.anchoredPosition.x),"casualty keeps surviving formation stable")
    v.heroEscorts[4].isDead=false
    position(-40,500)
    v:_CreateStgGateVisual(v.logic.cfg.trapById["gate_plus2_left"])
    local gate=v.gates[#v.gates]
    gate.rt.anchoredPosition=engine.Vector2(0,540);gate.previousX,gate.previousY=0,540
    press(key.W,key.LeftShift);sample(.3)
    check(gate.hasTriggered==true,"slow keyboard crosses a real digital gate")
    local count=v.logic:GetWingmanCount()
    sample(.1)
    check(v.logic:GetWingmanCount()==count,"crossed gate cannot reward twice")
end,debug.traceback)
rawset(engine,"Input",originalInput)
Profile.BuildFormation=originalTeam
mgr.AddGold,mgr.OnLevelPass=oldGold,oldPass
engine.Time:SetTimeScale(1)
if not ok then error(err) end
v:_SetWingmanCount(12)
position(300,select(4,v:_GetPlayerMoveBounds()))
v.isChoicePaused=true
STGFlightControlsReport="Unity flight controls PASS "..checks.."; five heroes and twelve support aircraft; saves restored"
return STGFlightControlsReport
