-- Real UI damage levels plus asynchronous audio playback through the actual sound system.
local v=assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local e=CS.UnityEngine
local Theme=require "UI.UIPlaneBattle.Logic.BossPresentation"
assert(not STGBossDamageAudioVerify or not STGBossDamageAudioVerify.running,"verification already running")
local mgr=DataCenter.PlaneBattleDataManager
local r={running=true,checks=0,events={},stage=0,frames=0,oldUpdate=rawget(v,"Update"),playSound=v._PlayBossSound,
    oldSound=rawget(v,"_PlayBossSound"),gold=rawget(mgr,"AddGold"),pass=rawget(mgr,"OnLevelPass")}
STGBossDamageAudioVerify=r
mgr.AddGold,mgr.OnLevelPass=function() end,function() end
function r:Check(ok,text) assert(ok,text); self.checks=self.checks+1 end
function r:Stop(err)
    self.error=err; self.running=false
    v.Update,v._PlayBossSound=self.oldUpdate,self.oldSound
    mgr.AddGold,mgr.OnLevelPass=self.gold,self.pass
    if v.bossAudio then v.bossAudio:Delete();v.bossAudio=nil end
    v:_ResetBattleShake();v.isChoicePaused=true
end
local ok,err=xpcall(function()
    e.Time.timeScale=1
    v:_EnterLevel(1001);v:_HideGuide();v.isChoicePaused=true
    v:_OnStgSpawnBoss("boss_9001")
    local boss=v.boss
    boss:SetLocalPos(0,1050);boss.stationEntered=true;boss.entryActive=false
    boss:UpdateBossWeaponVisual(.01)
    r:Check(boss.bossDamageLevel==0 and boss.bossDamageParts==nil,"healthy hull creates no damage particles")
    local hp= boss.hp
    for _,p in ipairs({{.3501,0},{.35,1},{.1501,1},{.15,2},{.01,2}}) do
        boss.hp=boss.maxHp*p[1];boss:UpdateBossWeaponVisual(.01)
        r:Check(boss.bossDamageLevel==p[2],"damage threshold "..p[1])
    end
    r:Check(#boss.bossDamageParts==10,"damage reuses ten bounded nodes")
    local parts=boss.bossDamageParts
    r:Check(parts[1].img.sprite and parts[1].img.sprite.name=="boss_smoke","smoke uses soft neutral art")
    local children=boss.go.transform.childCount
    local smoke,sparks=0,0
    for i=1,60 do
        boss:UpdateBossWeaponVisual(1/60)
        for j,part in ipairs(parts) do
            local p=part.rt.anchoredPosition
            r:Check(math.abs(p.x)<=62 and p.y>=0 and p.y<=70,"all smoke and sparks stay local to hull")
            if part.go.activeSelf and part.img.color.a>0 then
                if j<=6 then smoke=smoke+1 else sparks=sparks+1 end
            end
        end
    end
    r:Check(smoke>0 and sparks>0,"smoke and electrical flicker animate at critical HP")
    r:Check(boss.go.transform.childCount==children and boss.bossDamageParts==parts,"sustained damage creates no additional nodes")
    local age=boss.bossVisualTime
    boss:UpdateBossWeaponVisual(0)
    r:Check(boss.bossVisualTime==age,"zero dt preserves damaged engine and smoke timing")
    v.logic:ApplyTimedBuff("freeze",2,0)
    v:_UpdateEnemies(.1)
    r:Check(boss.bossVisualTime==age,"freeze preserves damage animation timing")
    v.logic:_UpdateTimedBuffs(2)
    boss.hp=hp;boss:UpdateBossWeaponVisual(.01)
    for _,part in ipairs(parts) do r:Check(not part.go.activeSelf and not part.img.raycastTarget,"restored hull hides noninteractive particles") end
    local x,y=boss:GetLocalPos()
    r:Check(x==0 and y==1050 and boss.collideRadius==80,"damage animation leaves movement root and collision radius untouched")

    local events={}
    v._PlayBossSound=function(self,event)
        events[#events+1]=event
        return r.playSound(self,event)
    end
    local stages={
        {name="entry",setup=function()
            boss.entryActive=true;boss.entryImpactPlayed=false;v:_UpdateBossCinematic(.01)
        end},
        {name="charge",setup=function() v:_UpdateEnemyFire(boss,5) end},
        {name="volley",setup=function() v:_UpdateEnemyFire(boss,boss.pendingShot.remaining) end},
        {name="phase",setup=function()
            boss.hp=boss.maxHp*.49;v:_RefreshBossPhase(boss,false);v:_UpdateBossCinematic(.4)
        end},
        {name="shield_break",setup=function() v:_TakeBattleTargetDamage(boss,boss.rageShield,0,1050) end},
        {name="defeat",setup=function() v:_BeginBossDefeat(0,1050) end},
    }
    local function source(group)
        local go=e.GameObject.Find("SoundGroup_"..group)
        return go and go:GetComponent(typeof(e.AudioSource))
    end
    v.Update=function(self)
        local frameOk,frameErr=xpcall(function()
            r.frames=r.frames+1
            if not r.current then
                r.stage=r.stage+1
                r.current=stages[r.stage]
                if not r.current then
                    self.bossDefeat=nil
                    local old= boss
                    self:_ClearBattleObjects()
                    r:Check(old.go==nil and old.bossDamageParts==nil,"cleanup releases all damage nodes")
                    r:Stop();return
                end
                if self.bossAudio then self.bossAudio:Update(false,false) end
                r.current.setup();r.stageAge=0;r.loadedAge=0
                r:Check(events[#events]==r.current.name,"actual gameplay event triggers "..r.current.name)
                r.events[#r.events+1]=r.current.name
            end
            local a=assert(self.bossAudio)
            a:Update(false,false)
            r.stageAge=r.stageAge+e.Time.unscaledDeltaTime
            local cue=a.Cues[r.current.name]
            local channel=a.channels[cue.channel]
            if channel and channel.loaded then
                r.loadedAge=r.loadedAge+e.Time.unscaledDeltaTime
                local s=assert(source(channel.group),"missing real AudioSource")
                if not r.current.checked then
                    r.current.checked=true
                    r:Check(s.clip and s.clip.name=="boss_"..r.current.name,"actual AudioSource has matching imported clip")
                    r:Check(s.isPlaying and not s.loop,"actual cue plays once")
                    r:Check(s.volume<=.5 and s.volume>0,"actual source volume is bounded")
                    local wasMute=s.mute
                    a._Muted=function() return true end;a:Update(false,false)
                    r:Check(s.mute,"runtime mute reaches actual source")
                    a._Muted=function() return false end;a:Update(false,false)
                    r:Check(not s.mute,"runtime unmute reaches actual source")
                    a._Muted=nil;a:Update(false,false)
                    a:Update(true,false)
                    r:Check(not s.isPlaying and channel.held,"choice pause holds actual AudioSource")
                    a:Update(false,false)
                    r:Check(s.isPlaying and not channel.held,"choice dismissal resumes actual AudioSource")
                    r:Check(s.mute==wasMute,"pause preserves mute preference")
                end
                if r.loadedAge>.08 then
                    a:StopAll();r:Check(not s.isPlaying,"owned channel stops without leaking playback")
                    r.current=nil
                end
            end
            if r.current then assert(r.stageAge<3,"audio asset failed to load: "..r.current.name) end
        end,debug.traceback)
        if not frameOk then r:Stop(frameErr);Logger.LogError(frameErr) end
    end
end,debug.traceback)
if not ok then r:Stop(err);error(err) end
return "Boss damage/audio verification started"
