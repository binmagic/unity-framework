-- Unity GameView capture fixture after verify_stg_damage_readability.lua.
-- Actual damage/weapon presentation, paused level timeline, no saved progression writes.
local v=assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local e=CS.UnityEngine
local c=v.heroCombat
local s=c.state.byId[v.battleHero.id]
assert(#c.state.members==5 and #v.wingmen==12,"run full-formation verifier first")
assert(not STGDamageCapture or not STGDamageCapture.running,"capture already running")
e.Time:SetTimeScale(1)
v.isChoicePaused=true
local function spawn(role,x,y)
    local wave=assert(v.logic.cfg.waveById["w_intro_"..role])
    v:_OnStgSpawnRequests({v.logic.waveSpawner:BuildRequest(wave,{x=x/375,y=1700},1)})
    local enemy=v.enemies[#v.enemies];enemy:SetLocalPos(x,y);return enemy
end
local heavy=spawn("armored",-100,1150)
local charger=spawn("charger",245,1175)
v:_CreateStgGateVisual(v.logic.cfg.trapById.gate_plus2_left)
local gate=v.gates[#v.gates];gate.rt.anchoredPosition=e.Vector2(-165,875)
v:_RefreshHudEnemyCount()
local r={frame=0,running=true,original=rawget(v,"Update")}
STGDamageCapture=r
function r:Stop()
    v.Update=self.original;self.running=false;v.isChoicePaused=true
end
v.Update=function(self)
    local ok,err=xpcall(function()
        r.frame=r.frame+1
        local f,dt=r.frame,1/30
        if f==1 then c.state:GrantShield(2,8);c:Refresh();c:Damage(s.hero.id,1) end
        if f==31 then c:Damage(s.hero.id,1) end
        if f==61 then c:Damage(s.hero.id,1) end
        if f==91 then c:Damage(s.hero.id,1) end
        if f==145 then c:Repair(1) end
        c:Tick(dt)
        self:_UpdateFlightVisuals(dt)
        self.bulletPool:Update(dt,self.enemies)
        self:_UpdateCombatFx(dt)
        if f%9==1 then
            self:_FirePlayerVolley(0,546,1,2,self.playerFlightVisual,true,s.hero.id)
            for _,unit in ipairs(self.heroEscorts) do
                local x,y=unit:GetLocalPos()
                self:_FirePlayerVolley(x,y+30,1,2,unit.flightVisual,false,unit.hero.id)
            end
            for _,unit in ipairs(self.wingmen) do
                local x,y=unit:GetLocalPos()
                self:_FirePlayerVolley(x,y+30,1,2,unit.flightVisual,false,nil)
            end
        end
        if f%24==1 then
            for i=1,7 do self.bulletPool:Fire(-280+i*75,1075,-1,1,"enemy",(i-4)*35) end
        end
        if f%12==1 then
            self:_SpawnWeaponImpact("missile",-100,1125)
            self:_SpawnWeaponImpact("pierce",160,980)
            self:_SpawnEnemyDefeatFx({kind="enemy",enemyRole="swarm"},50,900)
        end
        charger:ShowAttackWarning(1,0,880,(f%30)/30,true)
        heavy:ShowAttackWarning(3,25,850,(f%24)/24,false)
        self.secondaryWeapon:Update(dt,2,0,500,self.enemies,function() return false end)
        self:_RefreshBattleDrawOrder()
        if self.bgRenderer then self.bgRenderer:Update(dt*.25) end
        if f%2==0 and f<=156 then
            e.ScreenCapture.CaptureScreenshot(e.Application.dataPath.."/../Captures/damage_readability_frames/frame_"..string.format("%03d",f)..".png")
        end
        if f>=158 then r:Stop() end
    end,debug.traceback)
    if not ok then r:Stop();Logger.LogError(err) end
end
return "Started damage/readability GameView capture; timeline paused"
