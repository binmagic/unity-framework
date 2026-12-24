-- Run from project root: D:\lua\lua55.exe Tools/test_stg_flight_controls.lua
package.path = "Assets/Main/LuaScripts/?.lua;" .. package.path
dofile("Assets/Main/LuaScripts/Framework/Common/BaseClass.lua")
typeof = function(value) return value end
IsNull = function(value) return value == nil end
local vectorMeta = { __mul = function(v, n) return { x = v.x * n, y = v.y * n } end }
local function vec(x, y) return setmetatable({ x = x, y = y }, vectorMeta) end
CS = { UnityEngine = { GameObject = {}, RectTransform = {}, Vector2 = vec, Vector3 = {},
    Color = function() return {} end, Quaternion = {}, Time = { timeScale = 1 },
    UI = { Image = {}, Text = {}, Outline = {}, Button = {} } },
    TMPro = { TextMeshProUGUI = {}, TextAlignmentOptions = {} }, GameEntry = {}, UIEventTrigger = {} }
package.loaded["Game.STG.Trigger.StgTriggerEnum"] = { EffectTable = {} }
local Gate = require "UI.UIPlaneBattle.Component.GateComponent"
local Weapon = require "UI.UIPlaneBattle.Component.SecondaryWeapon"
local Combat = require "UI.UIPlaneBattle.Component.HeroCombatController"
local Formation = require "UI.UIPlaneBattle.Logic.FormationLayout"
-- View dependencies unrelated to movement are replaced; tested methods come from the real View.
for _, name in ipairs({ "Logic.BattleHeroProfile", "Component.BattleFormationPanel", "Component.BattleResultPanel",
    "Logic.TriggerEventManager", "Component.BulletPool", "Component.PlaneUnit", "Logic.EnemyRolePresentation",
    "Component.FlightVisual", "Component.GateFeedback", "Component.GateChoicePanel", "Logic.GateRewardPreview",
    "Logic.GateBattleReport", "Component.BucketComponent" }) do
    package.loaded["UI.UIPlaneBattle." .. name] = {}
end
for _, name in ipairs({ "Game.STG.Logic.StgBattleLogic", "Game.STG.Entity.Gate.StgGateFactory",
    "Game.STG.Render.StgBackgroundRenderer" }) do package.loaded[name] = {} end
UIBaseView = BaseClass("UIBaseView")
local View = require "UI.UIPlaneBattle.View.UIPlaneBattleView"
local checks = 0
local function check(ok, message) assert(ok, message); checks = checks + 1 end
local function near(a, b) return math.abs(a - b) < 0.0001 end
local function unit(x, y)
    return { formationOffset = vec(x, y), rt = { sizeDelta = vec(42, 51) },
        SetLocalPos = function(self, px, py) self.rt.anchoredPosition = vec(px, py) end }
end
local function view(height, escortCount, supportCount)
    local v = setmetatable({ battleContentTf = { rect = { width = 750, height = height } },
        playerPlaneRt = { anchoredPosition = vec(0, 270) }, inputCanvas = { scaleFactor = 2 },
        wingmen = {}, heroEscorts = {}, _HideGuide = function() end,
        _CheckEnemyBulletHits = function(self, _, dx, dy) self.sweep = vec(dx, dy) end,
        _UpdateGates = function(self, _, x, y) self.previousPlayer = vec(x, y) end }, { __index = View })
    local offsets = { {-120,70}, {120,70}, {-210,155}, {210,155} }
    for i = 1, escortCount do v.heroEscorts[i] = unit(offsets[i][1], offsets[i][2]) end
    for i = 1, supportCount do v.wingmen[i] = unit(0, 0) end
    return v
end
local v = view(1625, 4, 12)
local trigger = {}
v:_BindFlightInput(trigger)
local pointer = { useDragThreshold = true, delta = vec(0, 0) }
trigger.onPointerDown(pointer)
check(not pointer.useDragThreshold, "battle press removes default UI drag dead zone")
check(v.playerPlaneRt.anchoredPosition.x==0 and v.playerPlaneRt.anchoredPosition.y==270,
    "press never snaps aircraft to pointer")
trigger.onDrag({delta=vec(1, -1)})
check(near(v.playerPlaneRt.anchoredPosition.x,.5) and near(v.playerPlaneRt.anchoredPosition.y,269.5),
    "subpixel input remains usable for fine aim")
v.playerPlaneRt.anchoredPosition=vec(0,270)
v.isChoicePaused=true; pointer.useDragThreshold=true
trigger.onPointerDown(pointer)
check(pointer.useDragThreshold, "paused battle cannot activate immediate dragging")
v.isChoicePaused=false
v:_OnDragPlayerPlane({ delta = vec(120, 240) })
check(near(v.playerPlaneRt.anchoredPosition.x,60) and near(v.playerPlaneRt.anchoredPosition.y,390),
    "relative diagonal drag scales both axes without jumping to the pointer")
check(v.previousPlayer.x==0 and v.previousPlayer.y==270 and v.sweep.x==60 and v.sweep.y==120,
    "gate and enemy-bullet sweeps receive the complete input segment")
check(v.heroEscorts[1].rt.anchoredPosition.x==-60 and v.heroEscorts[1].rt.anchoredPosition.y==460,
    "hero escorts follow both axes during the same input")
check(v.wingmen[1].rt.anchoredPosition.y>v.playerPlaneRt.anchoredPosition.y+165,
    "ordinary support formation keeps its forward offset")
for _, height in ipairs({1280,1625,2000}) do
    v = view(height, 4, 12)
    local left, right, bottom, top = v:_GetPlayerMoveBounds()
    v:_OnDragPlayerPlane({ delta = vec(10000,10000) })
    check(v.playerPlaneRt.anchoredPosition.x==right and v.playerPlaneRt.anchoredPosition.y==top,
        "upper/right bounds clamp on portrait height "..height)
    check(top+52<=height*2/3+.001, "main aircraft stays within lower two thirds")
    for _, u in ipairs(v.heroEscorts) do
        check(math.abs(u.rt.anchoredPosition.x)+21<=375-12, "hero stays inside horizontal edge")
    end
    for _, u in ipairs(v.wingmen) do
        check(u.rt.anchoredPosition.y+25.5<=height-380, "support stays clear of top HUD")
    end
    v:_OnDragPlayerPlane({ delta = vec(-10000,-10000) })
    check(v.playerPlaneRt.anchoredPosition.x==left and v.playerPlaneRt.anchoredPosition.y==bottom,
        "lower/left bounds clamp above skill cards")
end
local plain,packed=view(1625,0,12),view(1625,4,12)
local plainL,plainR,_,plainTop=plain:_GetPlayerMoveBounds()
local packedL,packedR,_,packedTop=packed:_GetPlayerMoveBounds()
check(plainL==packedL and plainR==packedR,"hero formation no longer narrows leader horizontal movement")
check(packedTop>1625*.5-52 and plainTop>1625*.6,"expanded area allows forward movement beyond old lower half")
for _,x in ipairs({-300,-220,0,220,300}) do
    packed.playerPlaneRt.anchoredPosition=vec(x,500)
    packed:_RefreshWingmanFormation()
    for i,u in ipairs(packed.heroEscorts) do
        local p=u.rt.anchoredPosition
        check(math.abs(p.x)+21<=375-12,"edge regroup keeps every hero inside battlefield")
        if i>1 then
            local first=packed.heroEscorts[1]
            check(near(p.x-first.rt.anchoredPosition.x,u.formationOffset.x-first.formationOffset.x),
                "edge regroup preserves hero spacing")
        end
    end
end
packed.playerPlaneRt.anchoredPosition=vec(300,500);packed:_RefreshWingmanFormation()
local before=packed.heroEscorts[2].rt.anchoredPosition.x
packed.heroEscorts[4].isDead=true;packed:_RefreshWingmanFormation()
check(near(before,packed.heroEscorts[2].rt.anchoredPosition.x),"casualty does not snap surviving formation to a new position")
packed.playerPlaneRt.anchoredPosition=vec(0,500);packed:_RefreshWingmanFormation()
check(packed.heroEscorts[1].rt.anchoredPosition.x==-120,"returning to center restores original formation")
v = view(1280,4,0)
local _,_,_,emptyTop = v:_GetPlayerMoveBounds()
for i=1,12 do v.wingmen[i]=unit(0,0) end
local _,_,_,fullTop = v:_GetPlayerMoveBounds()
check(emptyTop==fullTop,"collecting reinforcements does not suddenly shrink movement space")
for _, flag in ipairs({"isBattleOver","isInLevelSelect","isChoicePaused","bossDefeat"}) do
    v = view(1625,0,0); v[flag]=true
    v:_OnDragPlayerPlane({delta=vec(200,200)})
    check(v.playerPlaneRt.anchoredPosition.y==270 and v.sweep==nil,"input blocked during "..flag)
end
v=view(1625,0,0); CS.UnityEngine.Time.timeScale=0
v:_OnDragPlayerPlane({delta=vec(200,200)})
check(v.playerPlaneRt.anchoredPosition.y==270,"global pause blocks movement")
CS.UnityEngine.Time.timeScale=1

-- Keyboard intent is read from the real View; only the hardware state is stubbed.
local keys={}
CS.UnityEngine.Input={GetKey=function(key) return keys[key] or false end}
CS.UnityEngine.KeyCode={A="a",D="d",W="w",S="s",LeftArrow="left",RightArrow="right",UpArrow="up",DownArrow="down",
    LeftShift="shiftL",RightShift="shiftR"}
CS.UnityEngine.Application={isFocused=true}
CS.UnityEngine.EventSystems={EventSystem={}}
CS.UnityEngine.UI.InputField="input"
CS.TMPro.TMP_InputField="tmpInput"
local function keyboard(pressed,dt,scale)
    keys=pressed
    local aircraft=view(1625,0,0)
    aircraft.playerPlaneRt.anchoredPosition=vec(0,500)
    aircraft.inputCanvas.scaleFactor=scale or 2
    aircraft:_UpdateKeyboardInput(dt or .1)
    return aircraft,aircraft.playerPlaneRt.anchoredPosition
end
for _,case in ipairs({{"w",0,48},{"up",0,48},{"s",0,-48},{"down",0,-48},
    {"a",-48,0},{"left",-48,0},{"d",48,0},{"right",48,0}}) do
    local _,pos=keyboard({[case[1]]=true})
    check(near(pos.x,case[2]) and near(pos.y,500+case[3]),"keyboard moves along "..case[1])
end
local _,diagonal=keyboard({w=true,d=true})
check(near(math.sqrt(diagonal.x^2+(diagonal.y-500)^2),48),"diagonal speed equals cardinal speed")
for _,shift in ipairs({"shiftL","shiftR"}) do
    local slow,pos=keyboard({w=true,[shift]=true})
    check(near(pos.y-500,48*.45),"either Shift key enables precise movement: "..shift)
    keys={w=true};slow:_UpdateKeyboardInput(.1)
    check(near(slow.playerPlaneRt.anchoredPosition.y-pos.y,48),"releasing Shift immediately restores regular speed")
end
local _,slowDiagonal=keyboard({w=true,d=true,shiftL=true,shiftR=true})
check(near(math.sqrt(slowDiagonal.x^2+(slowDiagonal.y-500)^2),48*.45),
    "precise diagonal is normalized and holding both Shifts does not stack slowdown")
local _,onlyShift=keyboard({shiftL=true})
check(onlyShift.x==0 and onlyShift.y==500,"Shift alone does not move aircraft")
local _,sameDirection=keyboard({w=true,up=true})
check(near(sameDirection.y,548),"matching WASD and arrow keys do not double speed")
local _,opposed=keyboard({w=true,down=true,a=true,right=true})
check(opposed.x==0 and opposed.y==500,"opposite keys cancel")
local stepped=view(1625,0,0);stepped.playerPlaneRt.anchoredPosition=vec(0,500);keys={d=true}
for i=1,6 do stepped:_UpdateKeyboardInput(.1/6) end
local _,single=keyboard({d=true},.1,1)
check(near(stepped.playerPlaneRt.anchoredPosition.x,single.x),"movement independent of frame rate and canvas scale")
keys={};stepped:_UpdateKeyboardInput(.1)
check(near(stepped.playerPlaneRt.anchoredPosition.x,single.x),"key release stops immediately")
local moved=keyboard({w=true,d=true})
check(near(moved.sweep.x,diagonal.x) and near(moved.previousPlayer.y,500),"keyboard uses gate and bullet sweeps")
for _,flag in ipairs({"isBattleOver","isInLevelSelect","isChoicePaused","bossDefeat"}) do
    local blocked=view(1625,0,0);blocked[flag]=true;keys={w=true}
    blocked:_UpdateKeyboardInput(.1)
    check(blocked.playerPlaneRt.anchoredPosition.y==270,"keyboard blocked during "..flag)
end
CS.UnityEngine.Time.timeScale=0
local _,paused=keyboard({w=true})
check(paused.y==500,"keyboard blocked by global pause")
CS.UnityEngine.Time.timeScale=1
CS.UnityEngine.Application.isFocused=false
local _,unfocused=keyboard({w=true})
check(unfocused.y==500,"unfocused application ignores keyboard")
CS.UnityEngine.Application.isFocused=true
for _,kind in ipairs({"input","tmpInput"}) do
    CS.UnityEngine.EventSystems.EventSystem.current={currentSelectedGameObject={
        GetComponent=function(_,type) if type==kind then return {isFocused=true} end end}}
    local _,editing=keyboard({w=true})
    check(editing.y==500,"typing in "..kind.." does not move aircraft")
end
CS.UnityEngine.EventSystems.EventSystem.current=nil
local _,zero=keyboard({w=true},0)
check(zero.y==500,"zero delta time does not move aircraft")
local mixed=keyboard({w=true})
mixed:_OnDragPlayerPlane({delta=vec(40,-20)})
check(near(mixed.playerPlaneRt.anchoredPosition.x,20) and near(mixed.playerPlaneRt.anchoredPosition.y,538),
    "mouse movement continues from current keyboard position without jumping")
local edge=keyboard({w=true,d=true},10)
local _,right,_,top=edge:_GetPlayerMoveBounds()
check(edge.playerPlaneRt.anchoredPosition.x==right and edge.playerPlaneRt.anchoredPosition.y==top,
    "keyboard cannot move aircraft outside formation bounds")
keys={}

local function gate(x,y,oldX,oldY,kind,width)
    return setmetatable({rt={anchoredPosition=vec(x,y)},previousX=oldX,previousY=oldY,
        kind=kind or "add",sizeX=width or 520},{__index=Gate})
end
local g=gate(0,500,0,500)
local hit,passX=g:CheckTrigger(200,850,-200,250)
check(hit and passX<0,"diagonal pass chooses entry side even when drag ends on other side")
check(not g:CheckTrigger(0,500),"resolved gate cannot reward twice")
check(gate(0,500,0,500):CheckTrigger(0,200,0,800),"retreating across gate is detected")
check(gate(0,200,0,800):CheckTrigger(0,500),"falling gate crosses stationary aircraft")
check(not gate(0,500,0,500):CheckTrigger(400,800,400,200),"crossing outside gate width misses")
check(not gate(0,500,0,500,"add",140):CheckTrigger(0,900,600,200),
    "ending in gate lane cannot claim a gate crossed outside its width")
check(gate(0,500,0,500,"lock"):CheckTrigger(400,800,400,200),"threshold gate checks entire lane")
g=gate(100,400,0,600)
hit,passX=g:CheckTrigger(0,500)
check(hit and passX<100,"moving gate selects side in its current local coordinate system")
check(not gate(0,500,0,500):CheckTrigger(0,300,0,200),"nearby unpassed gate does not trigger")

local w=setmetatable({beam={go={activeSelf=true},rt={anchoredPosition=vec(0,700),sizeDelta=vec(18,800)}},
    core={rt={}},origin={rt={anchoredPosition=vec(0,300)}},charge={rt={}},halo={rt={sizeDelta=vec(30,800)}},
    contact={go={SetActive=function(self,b) self.activeSelf=b end}}},{__index=Weapon})
w:MoveEmitter(60,600)
check(w.origin.rt.anchoredPosition.x==60 and w.origin.rt.anchoredPosition.y==646,
    "laser origin follows aircraft in both axes")
check(near(w.beam.rt.anchoredPosition.y-w.beam.rt.sizeDelta.y*.5,646),"laser beam starts at emitter")
check(w.core.rt.sizeDelta.y==w.beam.rt.sizeDelta.y and not w.contact.go.activeSelf,
    "laser core resizes and old contact disappears immediately")
w:MoveEmitter(0,1300)
check(w.beam.rt.sizeDelta.y==1,"moving above old laser target never produces negative beam length")

local function member(id,x,y,radius)
    return {hero={id=id},rt={anchoredPosition=vec(x,y)},radius=radius or 10}
end
local function collision(members,px,py,oldX,oldY,moveX,moveY,previousHeroes)
    local bullets={{faction="enemy",rt={anchoredPosition=vec(px,py)},previousX=oldX,previousY=oldY}}
    local damage={}
    local c=setmetatable({state={members=members},view={bulletPool={
        GetActiveList=function() return bullets end,Remove=function(_,b) table.remove(bullets,1) end}},
        Damage=function(_,id) damage[#damage+1]=id end},{__index=Combat})
    c:CheckEnemyBullets(moveX,moveY,previousHeroes)
    return damage,bullets
end
local damage,bullets=collision({member(1,0,800)},0,500,0,500,0,600)
check(damage[1]==1 and #bullets==0,"fast vertical drag cannot tunnel through stationary enemy bullet")
damage=collision({member(1,0,800)},100,500,100,500,0,600)
check(#damage==0,"safe parallel movement remains a dodge")

damage=collision({member(1,342,500)},300,500,300,500,100,0,{[1]={x=342,y=500}})
check(#damage==0,"stationary edge escort does not receive a phantom hit from leader movement")
damage=collision({member(1,200,500)},150,500,150,500,0,0,{[1]={x=100,y=500}})
check(damage[1]==1,"independent escort path is swept while formation changes")
local recorded
local moving=view(1625,4,0);moving:_RefreshWingmanFormation()
moving.heroCombat={state={members={{hero={id=1},rt=moving.playerPlaneRt},
    {hero={id=2},rt=moving.heroEscorts[2].rt}}}}
moving._CheckEnemyBulletHits=function(_,_,_,_,previous) recorded=previous end
moving:_MovePlayerPlane(300,0)
check(recorded[1].x==0 and recorded[2].x==120 and recorded[2].y==340,
    "View records actual hero positions before inward regroup")
damage=collision({member(1,0,500)},0,200,0,800)
check(damage[1]==1,"ordinary falling bullet still hits stationary hero")
damage=collision({member(1,200,0,10),member(2,210,0,80)},400,0,0,0)
check(#damage==1 and damage[1]==2,"one bullet hits first hull boundary rather than nearest center")
local dead=member(1,0,500); dead.dead=true
damage=collision({dead},0,200,0,800)
check(#damage==0,"destroyed escorts cannot intercept bullets")
print("STG flight controls PASS "..checks)
