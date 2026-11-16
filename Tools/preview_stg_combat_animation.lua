-- Editor-only presentation recording fixture; after verify_stg_combat_animation.lua.
-- Combat timeline is paused. Advance only presentation and skill timers at 30Hz.
local v=assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local e=CS.UnityEngine
assert(not STGCombatCapture or not STGCombatCapture.running,"capture already running")
e.Time:SetTimeScale(1)
v.heroCombat:CancelPending()
for _,enemy in ipairs(v.enemies) do enemy:Destroy() end
v.enemies={}
v:_UpdateCombatFx(2)
v.playerPlaneRt.anchoredPosition=e.Vector2(0,500)
v:_RefreshWingmanFormation()
local wave=assert(v.logic.cfg.waveById.w_intro_armored)
v:_OnStgSpawnRequests({v.logic.waveSpawner:BuildRequest(wave,{x=0,y=1700},1)})
local armored=v.enemies[#v.enemies];armored:SetLocalPos(0,1050)
local combat=v.heroCombat
for _,s in ipairs(combat.state.members) do s.cooldown=0 end
v:_RefreshHudEnemyCount()
v.isChoicePaused=true
local r={frame=0,running=true,original=rawget(v,"Update")}
STGCombatCapture=r
function r:Stop()
    v.Update=self.original;self.running=false;v.isChoicePaused=true
end
v.Update=function(self)
    local ok,err=xpcall(function()
        r.frame=r.frame+1
        local f,dt=r.frame,1/30
        if f==1 then
            self.isChoicePaused=false;assert(combat:Cast(1002));self.isChoicePaused=true
        end
        if f==28 then
            self:_SpawnEnemyDefeatFx(armored,0,1050)
            armored.go:SetActive(false)
        end
        if f>=54 and f<=90 and f%12==6 then
            self:_SpawnWeaponImpact("normal",-220,1050)
            self:_SpawnWeaponImpact("pierce",0,1050)
            self:_SpawnWeaponImpact("missile",220,1050)
        end
        if f==94 then
            self.isChoicePaused=false;assert(combat:Cast(1004));assert(combat:Cast(1005));self.isChoicePaused=true
        end
        combat:Tick(dt)
        self:_UpdateFlightVisuals(dt)
        self:_UpdateCombatFx(dt)
        if self.bgRenderer then self.bgRenderer:Update(dt*.25) end
        if f%2==0 and f<=122 then
            e.ScreenCapture.CaptureScreenshot(e.Application.dataPath.."/../Captures/combat_frames_final/frame_"..string.format("%03d",f)..".png")
        end
        if f>=124 then r:Stop() end
    end,debug.traceback)
    if not ok then r:Stop();Logger.LogError(err) end
end
return "Started 30Hz presentation capture; no persistent writes"
