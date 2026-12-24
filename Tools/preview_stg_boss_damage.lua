-- Disposable real-frame sample: 100%, 30%, then 10% hull. Progression writes suppressed.
local v=assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local e=CS.UnityEngine
assert(not STGBossDamagePreview or not STGBossDamagePreview.running,"preview already running")
local mgr=DataCenter.PlaneBattleDataManager
local r={running=true,frame=0,oldUpdate=rawget(v,"Update"),gold=rawget(mgr,"AddGold"),pass=rawget(mgr,"OnLevelPass")}
STGBossDamagePreview=r
mgr.AddGold,mgr.OnLevelPass=function() end,function() end
function r:Stop(err)
    self.error=err;self.running=false;v.Update=self.oldUpdate;v.isChoicePaused=true
    if v.bossAudio then v.bossAudio:Delete();v.bossAudio=nil end
    mgr.AddGold,mgr.OnLevelPass=self.gold,self.pass;v:_ResetBattleShake()
end
e.Time.timeScale=1
v:_EnterLevel(1001);v:_HideGuide();v.isChoicePaused=true
v.playerPlaneRt.anchoredPosition=e.Vector2(0,500);v:_RefreshWingmanFormation()
v:_OnStgSpawnBoss("boss_9001")
local boss=v.boss
boss.entryActive=false;boss.stationEntered=true;boss:SetLocalPos(0,1050)
v.Update=function(self)
    local ok,err=xpcall(function()
        r.frame=r.frame+1
        local dt=1/30
        if r.frame==40 then
            boss.hp=boss.maxHp*.3;self:_RefreshBossPhase(boss,false)
        end
        if r.frame==100 then boss.hp=boss.maxHp*.1 end
        if r.frame==130 then self:_TakeBattleTargetDamage(boss,boss.rageShield,0,1050) end
        if self.bossAudio then self.bossAudio:Update(false,false) end
        self.battleTime=self.battleTime+dt
        self:_UpdateEnemies(dt);self:_UpdateBossCinematic(dt);self:_UpdateBattleShake(dt)
        self:_UpdateCombatFx(dt);self:_UpdateBossWarning(dt)
        self.bulletPool:Update(dt,self.enemies)
        self:_UpdateFlightVisuals(dt);self:_RefreshBossHud();self:_RefreshBattleDrawOrder()
        local name=r.frame==25 and "healthy" or (r.frame==85 and "damaged" or (r.frame==115 and "critical" or (r.frame==145 and "critical_exposed")))
        if name then e.ScreenCapture.CaptureScreenshot(e.Application.dataPath.."/../Captures/stg_boss_damage_"..name..".png") end
        if r.frame>=155 then r:Stop() end
    end,debug.traceback)
    if not ok then r:Stop(err);Logger.LogError(err) end
end
return "Boss damage GameView sequence started"
