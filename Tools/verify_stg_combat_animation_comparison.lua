-- Unity MCP: fixed 60Hz real View.Update, same seed, combat presentation enabled/disabled.
local harness=assert(STGCombatComparisonSource,"provide playthrough harness source")
local v=assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local Visual=require "UI.UIPlaneBattle.Component.FlightVisual"
local Combat=require "UI.UIPlaneBattle.Component.HeroCombatController"
local engine=CS.UnityEngine
local originalSkill,originalStrike=Visual.PlaySkill,Combat.UpdateStrikeWarning
local damageMethods={"PlayDamageFeedback","UpdateDamageFeedback","ClearDamageFeedback"}
local originalDamage={}
for _,name in ipairs(damageMethods) do originalDamage[name]=Combat[name] end
local originalDelta,originalInput=rawget(engine.Time,"deltaTime"),rawget(engine,"Input")
local methods={"_AcquireCombatFx","_SpawnCombatFx","_SpawnEnemyDefeatFx","_SpawnWeaponImpact","_RefreshBattleDrawOrder"}
local originals={}
for _,name in ipairs(methods) do originals[name]={method=v[name],own=rawget(v,name)} end
local trace,summary={},{}
local checks=0
local function check(ok,message) assert(ok,message);checks=checks+1 end
local ok,err=xpcall(function()
    engine.Time:SetTimeScale(1)
    rawset(engine.Time,"deltaTime",1/60)
    rawset(engine,"Input",{GetKey=function() return false end})
    for run=1,2 do
        for _,name in ipairs(methods) do v[name]=run==1 and originals[name].method or function() end end
        Visual.PlaySkill=run==1 and originalSkill or function() end
        Combat.UpdateStrikeWarning=run==1 and originalStrike or function() end
        for _,name in ipairs(damageMethods) do Combat[name]=run==1 and originalDamage[name] or function() end end
        math.randomseed(20261113)
        assert(load(harness,"STG.FixedCombatAnimationRun"))()
        for frame=1,10800 do
            if not STGPlaythrough.running then break end
            v:Update()
            local x,y=v:GetPlayerPlanePos()
            local boss=v.boss
            local damage,taken,casts=0,0,0
            for _,value in pairs(v.battleStats.damage) do damage=damage+value end
            for _,value in pairs(v.battleStats.taken) do taken=taken+value end
            for _,s in ipairs(v.heroCombat.state.members) do casts=casts+s.casts end
            local sample={x,y,v.playerHull,v.battleTime,#v.wingmen,#v.bulletPool:GetActiveList(),
                boss and boss.hp or -1,boss and boss.phaseId or -1,damage,taken,casts,#v.heroCombat.pending}
            if run==1 then trace[frame]=sample
            else
                local previous=assert(trace[frame],"presentation-free run took more frames")
                for field=1,#sample do
                    check(math.abs(sample[field]-previous[field])<.0001,
                        "presentation changed battle state at frame "..frame..", field "..field)
                end
            end
        end
        check(not STGPlaythrough.running,"battle exceeded 180 simulated seconds")
        check(STGPlaythrough.result==1 and #STGPlaythrough.failures==0,"full level regression failed: "..STGPlaythrough:Describe())
        summary[run]=STGPlaythrough:Describe()
        if run==2 then check(STGPlaythrough.frames==#trace,"both runs have identical frame count") end
    end
end,debug.traceback)
if STGPlaythrough and STGPlaythrough.running then STGPlaythrough:Stop("comparison-cleanup") end
for _,name in ipairs(methods) do v[name]=originals[name].own end
Visual.PlaySkill,Combat.UpdateStrikeWarning=originalSkill,originalStrike
for _,name in ipairs(damageMethods) do Combat[name]=originalDamage[name] end
rawset(engine.Time,"deltaTime",originalDelta)
rawset(engine,"Input",originalInput)
v.isChoicePaused=true
STGCombatComparisonSource=nil
assert(ok,err)
STGCombatComparisonReport="Fixed 60Hz combat animation comparison PASS "..checks
    .."; positions, HP, projectiles, reinforcements, Boss, damage ledger, casts and pending timing identical"
return STGCombatComparisonReport,summary[1],summary[2]
