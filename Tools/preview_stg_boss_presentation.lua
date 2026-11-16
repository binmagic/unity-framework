-- Disposable real GameView sequence, with save calls suppressed while sampling.
local v = assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local e = CS.UnityEngine
assert(not STGBossPresentationPreview or not STGBossPresentationPreview.running, "preview already running")
local mgr = DataCenter.PlaneBattleDataManager
local r = {frame=0,running=true,original=rawget(v,"Update"),gold=rawget(mgr,"AddGold"),pass=rawget(mgr,"OnLevelPass")}
STGBossPresentationPreview = r
mgr.AddGold,mgr.OnLevelPass = function() end,function() end
function r:Stop()
    v.Update=self.original; self.running=false; v.isChoicePaused=true
    v:_ResetBattleShake()
    mgr.AddGold,mgr.OnLevelPass=self.gold,self.pass
end
e.Time.timeScale=1
v:_EnterLevel(1001); v:_HideGuide(); v.isChoicePaused=true
v.playerPlaneRt.anchoredPosition=e.Vector2(0,500)
v:_RefreshWingmanFormation()
v:_OnStgSpawnBoss("boss_9001")
local boss=v.boss
local captures={[40]="entry",[80]="gold_warning",[100]="gold_fire",[120]="phase_charge",
    [130]="phase_release",[148]="red_warning",[180]="red_fire",[205]="shield_broken"}
v.Update=function(self)
    local ok,err=xpcall(function()
        r.frame=r.frame+1
        local dt=1/30
        if r.frame==68 then self:_UpdateEnemyFire(boss,2) end
        if r.frame==112 then boss.hp=boss.maxHp*.49; self:_RefreshBossPhase(boss,false) end
        if r.frame==136 then self:_UpdateEnemyFire(boss,2) end
        if r.frame==192 then self:_TakeBattleTargetDamage(boss,boss.rageShield,0,1050) end
        self.battleTime=self.battleTime+dt
        self:_UpdateEnemies(dt); self:_UpdateBossCinematic(dt); self:_UpdateBattleShake(dt)
        self:_UpdateCombatFx(dt); self:_UpdateBossWarning(dt)
        self:_UpdateFlightVisuals(dt); self:_RefreshBossHud(); self:_RefreshBattleDrawOrder()
        self.bulletPool:Update(dt,self.enemies)
        if captures[r.frame] then
            e.ScreenCapture.CaptureScreenshot(e.Application.dataPath.."/../Captures/stg_boss_presentation_"..captures[r.frame]..".png")
        end
        if r.frame>=210 then r:Stop() end
    end,debug.traceback)
    if not ok then r.error=err; r:Stop(); Logger.LogError(err) end
end
return "Boss presentation GameView sequence started"
