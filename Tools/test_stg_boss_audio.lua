package.path = "Assets/Main/LuaScripts/?.lua;" .. package.path
local now,muted,settingOn,id = 0,false,true,0
local calls,loads,stops,pauses,resumes,mutes = {},{},{},{},{},{}
local sound = {
    IsAllSoundMute=function() return muted end,
    PlaySound=function(_,path,group,params,userData,callback)
        assert(userData==nil and type(callback)=="function","explicit asynchronous callback overload")
        id=id+1; calls[id]={path=path,group=group,loop=params.Loop,volume=params.VolumeInSoundGroup}; loads[id]=callback; return id
    end,
    StopSound=function(_,serial) stops[serial]=(stops[serial] or 0)+1 end,
    PauseSound=function(_,serial) pauses[serial]=(pauses[serial] or 0)+1 end,
    ResumeSound=function(_,serial) resumes[serial]=(resumes[serial] or 0)+1 end,
    SetSoundGroupMute=function(_,group,value) mutes[group]=value end,
}
CS={GameEntry={Sound=sound},SoundComponent={PlaySoundParams=function() return {} end},UnityEngine={Time=setmetatable({},{__index=function() return now end})}}
SettingKeys={EFFECT_MUSIC_ON="effect"}
Setting={GetPublicBool=function() return settingOn end}
local Audio=require "UI.UIPlaneBattle.Component.BossAudio"
local a=Audio.New()
local checks=0
local function check(v,s) assert(v,s); checks=checks+1 end
check(a:Play("charge") and id==1,"charge accepted")
check(not calls[1].loop and calls[1].group=="STGBoss_warning","short cue uses owned non-looping channel")
check(not a:Play("charge") and id==1,"same-frame duplicate suppressed")
a:Update(true,false); loads[1](true,1)
check(pauses[1]==1,"loading completes paused when reward card is open")
check(not a:Play("volley"),"paused battle cannot emit volley")
a:Update(false,false)
check(resumes[1]==1,"unpause resumes loaded cue")
now=.4; check(a:Play("volley"),"real volley accepted")
check(stops[1] and a.channels.warning==nil,"volley cancels warning load and playback")
local volleyId=id; loads[id](true,id)
a:Update(false,true)
check(pauses[volleyId]==1,"freeze pauses fire")
check(not a:Play("charge"),"freeze cannot start charge")
now=1; check(a:Play("shield_break"),"impact remains audible when frozen")
local shieldId=id; loads[id](true,id)
check(not pauses[shieldId],"shield break is not frozen with weapons")
settingOn=false; a:Update(false,true)
check(mutes.STGBoss_impact and mutes.STGBoss_fire,"effect preference mutes all live channels")
settingOn=true; muted=true; a:Update(false,true)
check(mutes.STGBoss_impact,"global mute cannot be overridden")
muted=false; a:Update(false,false)
check(not mutes.STGBoss_impact and resumes[volleyId]==1,"unmute and thaw restore channel state")
now=2; check(a:Play("phase"),"phase cue accepted")
check(stops[volleyId] and stops[shieldId],"phase cue clears obsolete weapon and shield cues")
local phaseId=id
a:StopAll(); loads[phaseId](true,phaseId)
check(stops[phaseId]==2 and next(a.channels)==nil,"late callback cannot resurrect cancelled cue")
now=3; a:Play("charge"); local oldId=id
now=4; a:Play("charge"); local newId=id
loads[oldId](true,oldId); loads[newId](true,newId)
check(a.channels.warning.id==newId and stops[oldId]==2,"out-of-order load cannot replace newer cue")
now=5; a:Play("defeat")
check(stops[newId] and next(a.channels)=="impact","defeat owns the remaining single channel")
local defeatId=id; a:Delete(); loads[defeatId](true,defeatId)
check(next(a.channels)==nil and stops[defeatId]==2,"delete cancels pending death clip")
check(not a:Play("entry"),"deleted controller never restarts")
local b=Audio.New()
for name,cue in pairs(Audio.Cues) do
    now=now+1; check(b:Play(name),name.." has a playable cue")
    local c=calls[id]
    check(c.volume>0 and c.volume<=.5 and c.path:find("boss_"..name..".wav",1,true),name.." uses bounded volume and matching asset")
end
b:Delete()
print("Boss audio lifecycle PASS "..checks)
