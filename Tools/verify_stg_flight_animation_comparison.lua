-- Unity MCP only. Run the same real battle Update at 60Hz with and without visual poses.
-- Checks whether cosmetic rotation/offset changes influence movement, damage or spawning.
local harness=assert(STGFlightComparisonSource,"provide playthrough harness source")
local v=assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local Visual=require "UI.UIPlaneBattle.Component.FlightVisual"
local engine=CS.UnityEngine
local originalVisual=Visual.Update
local originalDelta=rawget(engine.Time,"deltaTime")
local originalInput=rawget(engine,"Input")
local trace,summary={},{}
local checks=0
local function check(ok,message) assert(ok,message);checks=checks+1 end
local ok,err=xpcall(function()
    engine.Time:SetTimeScale(1)
    rawset(engine.Time,"deltaTime",1/60)
    rawset(engine,"Input",{GetKey=function() return false end})
    for run=1,2 do
        Visual.Update=run==1 and originalVisual or function() end
        math.randomseed(20261113)
        assert(load(harness,"STG.FixedAnimationRun"))()
        for frame=1,10800 do
            if not STGPlaythrough.running then break end
            v:Update()
            local x,y=v:GetPlayerPlanePos()
            local boss=v.boss
            local sample={x,y,v.playerHull,v.battleTime,#v.wingmen,#v.bulletPool:GetActiveList(),
                boss and boss.hp or -1,boss and boss.phaseId or -1}
            if run==1 then trace[frame]=sample
            else
                local previous=assert(trace[frame],"visual-free run took more frames")
                for field=1,#sample do
                    check(math.abs(sample[field]-previous[field])<.0001,
                        "cosmetic pose changes battle state at frame "..frame..", field "..field)
                end
            end
        end
        check(not STGPlaythrough.running,"fixed-step battle exceeded 180 seconds")
        summary[run]=STGPlaythrough:Describe()
        if run==2 then check(STGPlaythrough.frames==#trace,"both poses use the same battle frame count") end
    end
end,debug.traceback)
if STGPlaythrough and STGPlaythrough.running then STGPlaythrough:Stop("comparison-cleanup") end
Visual.Update=originalVisual
rawset(engine.Time,"deltaTime",originalDelta)
rawset(engine,"Input",originalInput)
v.isChoicePaused=true
STGFlightComparisonSource=nil
if not ok then error(err) end
STGFlightComparisonReport="Fixed 60Hz flight animation comparison PASS "..checks
    .."; all movement, HP, projectiles, reinforcement count and Boss state identical"
return STGFlightComparisonReport,summary[1],summary[2]
