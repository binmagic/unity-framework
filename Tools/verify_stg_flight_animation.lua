-- Run through Unity MCP after Tools/verify_stg_flight_controls.lua.
-- Uses real RectTransforms and UI pointer events; leaves a paused preview, saves untouched.
local v=assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local engine=CS.UnityEngine
local checks=0
local function check(ok,text) assert(ok,text);checks=checks+1 end
local function near(a,b) return math.abs(a-b)<.01 end
engine.Time:SetTimeScale(1)
v.isChoicePaused=false
local visual=v.playerFlightVisual
local events=engine.EventSystems.EventSystem.current
local threshold=events.pixelDragThreshold
local pointer=engine.EventSystems.PointerEventData(events)
pointer.delta=engine.Vector2(.5,-.5)
local px,py=v:GetPlayerPlanePos()
for _,go in ipairs({v.dragSurfaceGo,v.playerPlaneGo}) do
    local trigger=go:GetComponent(typeof(CS.UIEventTrigger))
    pointer.useDragThreshold=true
    trigger:OnPointerDown(pointer)
    check(not pointer.useDragThreshold,"real battle pointer down removes dead zone")
    trigger:OnInitializePotentialDrag(pointer)
    check(not pointer.useDragThreshold,"drag initialization keeps immediate movement")
    local x,y=v:GetPlayerPlanePos()
    check(x==px and y==py,"pointer down does not teleport the leader")
    trigger:OnPointerUp(pointer)
end
check(events.pixelDragThreshold==threshold,"global menu drag threshold is unchanged")
v.playerPlaneRt.anchoredPosition=engine.Vector2(0,500);v:_RefreshWingmanFormation()
local scale=v.inputCanvas.scaleFactor
pointer.delta=engine.Vector2(.5*scale,-.5*scale)
v.dragSurfaceGo:GetComponent(typeof(CS.UIEventTrigger)):OnDrag(pointer)
local x,y=v:GetPlayerPlanePos()
check(near(x,.5) and near(y,499.5),"real event handler accepts a half-pixel correction")
visual:Reset(0,500)
visual:Update(.1,48,.1,500)
local fastRoll=visual.roll
check(visual.roll>15 and visual.bank<0,"horizontal motion banks the real visual")
check(math.abs(visual.bank)<=4.5 and visual.roll<=24,"heading stays forward during lateral motion")
check(math.abs(visual.rt.anchoredPosition.x)<=1.25,"visual center stays close to collision center")
check(visual.rt.localRotation.eulerAngles.y>15,"actual Unity transform applies wing roll")
check(visual.tailRt.localRotation.eulerAngles.z<180,"actual tail bends opposite movement")
visual:Reset(0,500);visual:Update(.1,21.6,.1,500)
check(visual.roll<fastRoll,"Shift-speed motion has gentler attitude")
visual:Reset(0,500);visual:Update(.1,48,.1,500);visual:Update(.1,0,.2,500)
check(visual.roll<0 and visual.bank>0,"rapid reversal changes attitude within 100ms")
check(visual.tailRt.localRotation.eulerAngles.z>180,"tail follows rapid reversal")
for i=1,30 do visual:Update(1/60,0,.2+i/60,500) end
check(math.abs(visual.roll)<.01 and math.abs(visual.bank)<.01,"release returns to level flight")
local frozen=visual.rt.localRotation
visual:Update(0,200,20,900)
check(visual.rt.localRotation==frozen and visual.lastX==0,"pause freezes attitude and motion sample")
visual:Reset(0,500);visual:Update(.1,0,.1,560)
local forward=visual.tailRt.sizeDelta.y
check(visual.rt.localRotation.eulerAngles.x>350,"forward motion has subtle pitch")
visual:Reset(0,500);visual:Update(.1,0,.1,440)
check(visual.rt.localRotation.eulerAngles.x<10,"retreat pitches the opposite way")
check(forward>visual.tailRt.sizeDelta.y,"forward and retreat retain distinct thrust")
visual:Reset(0,500);visual:Update(.05,24,.05,500)
local leaderRoll=visual.roll
local hero=v.heroEscorts[1].flightVisual
local support=v.wingmen[1].flightVisual
hero:Reset(0,500);support:Reset(0,500)
hero:Update(.05,24,.05,500);support:Update(.05,24,.05,500)
check(leaderRoll>hero.roll and hero.roll>support.roll,"real escort and support poses follow at distinct rates")
for _,unit in ipairs(v.heroEscorts) do
    check(unit.flightVisual.escortStyle==true,"hero style survives formation rebuild")
end
visual:Reset(0,500);visual:PlayFire(0);visual:Update(.06,0,.06,500)
check(math.abs(visual.bodyRt.anchoredPosition.y)<=1.5,"recoil stays small enough for precision aim")
visual:Reset(0,500)
check(near(visual.roll,0) and near(visual.tailRt.localRotation.eulerAngles.z,180),"restart resets wing and trail attitude")
visual:PlayJoin(0,1);visual:Update(.15,0,.15,500)
check(visual.rt.localScale.x<1 and visual.rt.anchoredPosition.y<0,"entry animation retains control of its offset")
visual:PlayLeave(0,-1);visual:Update(.4,0,.55,500)
check(visual:IsLeaveDone() and visual.group.alpha==0,"leave animation still completes")
local nx,ny=v:GetPlayerPlanePos()
check(near(nx,x) and near(ny,y),"all flight animations leave collision root unchanged")
v.playerPlaneRt.anchoredPosition=engine.Vector2(0,500);v:_RefreshWingmanFormation()
visual:Reset(v:GetPlayerPlanePos())
for _,unit in ipairs(v.heroEscorts) do unit.flightVisual:Reset(unit:GetLocalPos()) end
for _,unit in ipairs(v.wingmen) do unit.flightVisual:Reset(unit:GetLocalPos()) end
v.isChoicePaused=true
STGFlightAnimationReport="Unity flight animation PASS "..checks.."; real pointer events, 3-axis pose, reversal, precision, pause, entry and exit"
return STGFlightAnimationReport
