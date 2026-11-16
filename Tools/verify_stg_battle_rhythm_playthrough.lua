-- Full first-level regression at fixed 60Hz through the actual View.Update.
local routeSide=tonumber(STGRhythmRouteSide) or 0
local v=assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local engine=CS.UnityEngine
local originalDelta,originalInput=rawget(engine.Time,"deltaTime"),rawget(engine,"Input")
local result
local ok,err=xpcall(function()
    engine.Time:SetTimeScale(1)
    rawset(engine.Time,"deltaTime",1/60)
    rawset(engine,"Input",{GetKey=function() return false end})
    math.randomseed(20261113)
    assert(load(assert(STGRhythmPlaythroughSource),"STG.RhythmFullRun"))(1001,nil,nil,1,routeSide)
    if STGRhythmWeaponMode then
        v.logic:SetWeaponMode(STGRhythmWeaponMode)
        v.logic:UpgradeWeapon(2)
    end
    for frame=1,14400 do
        if not STGPlaythrough.running then break end
        v:Update()
    end
    assert(not STGPlaythrough.running,"battle exceeded 240 simulated seconds")
    result=STGPlaythrough:Describe()
    assert(#STGPlaythrough.failures==0,result)
    assert(STGPlaythrough.result==1,result)
end,debug.traceback)
if STGPlaythrough and STGPlaythrough.running then STGPlaythrough:Stop("cleanup") end
rawset(engine.Time,"deltaTime",originalDelta)
rawset(engine,"Input",originalInput)
v.isChoicePaused=true
STGRhythmPlaythroughSource=nil
STGRhythmWeaponMode=nil
assert(ok,err)
return result
