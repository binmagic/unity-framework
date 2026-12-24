-- Three owned channels keep Boss cues cancellable without interrupting other effects.
local BossAudio = {}
BossAudio.__index = BossAudio
local ROOT = "Assets/Main/Sound/Effect/STGGate/boss_"
local cues = {
    entry = {channel="impact", volume=.42, interval=.5},
    charge = {channel="warning", volume=.28, interval=.3},
    volley = {channel="fire", volume=.32, interval=.18},
    phase = {channel="impact", volume=.42, interval=.5},
    shield_break = {channel="impact", volume=.4, interval=.3},
    defeat = {channel="impact", volume=.48, interval=.8},
}
BossAudio.Cues = cues
function BossAudio.New()
    return setmetatable({sound=CS.GameEntry.Sound, channels={}, times={}},BossAudio)
end

function BossAudio:_Muted()
    return self.sound:IsAllSoundMute() or (Setting and SettingKeys
        and not Setting:GetPublicBool(SettingKeys.EFFECT_MUSIC_ON,true)) or false
end

function BossAudio:StopChannel(name)
    local channel = self.channels[name]
    if not channel then return end
    self.channels[name] = nil
    self.sound:StopSound(channel.id) -- also cancels asynchronous loads
end

function BossAudio:StopAll()
    for _,name in ipairs({"warning","fire","impact"}) do self:StopChannel(name) end
end

function BossAudio:Update(paused,frozen)
    self.paused,self.frozen = paused == true,frozen == true
    local muted = self:_Muted()
    for name,channel in pairs(self.channels) do
        if channel.muted ~= muted then
            channel.muted = muted
            self.sound:SetSoundGroupMute(channel.group,muted)
        end
        local hold = self.paused or (self.frozen and name ~= "impact")
        if channel.loaded and channel.held ~= hold then
            channel.held = hold
            if hold then self.sound:PauseSound(channel.id) else self.sound:ResumeSound(channel.id) end
        end
    end
end

function BossAudio:Play(event)
    local cue = cues[event]
    if self.deleted or not cue or self.paused or (self.frozen and cue.channel ~= "impact") then return false end
    local now = CS.UnityEngine.Time.realtimeSinceStartup
    if now - (self.times[event] or -math.huge) < cue.interval then return false end
    self.times[event] = now
    if event == "volley" then self:StopChannel("warning") end
    if event == "entry" or event == "phase" or event == "defeat" then self:StopAll() end
    self:StopChannel(cue.channel)
    local group = "STGBoss_" .. cue.channel
    local channel = {group=group,muted=self:_Muted(),loaded=false}
    self.channels[cue.channel] = channel
    self.sound:SetSoundGroupMute(group,channel.muted)
    -- Use the explicit params/userData overload: the legacy convenience overload
    -- forwards its callback as userData, so it never reports asynchronous completion.
    local params = CS.SoundComponent.PlaySoundParams()
    params.Loop,params.VolumeInSoundGroup = false,cue.volume
    local id = self.sound:PlaySound(ROOT..event..".wav",group,params,nil,function(success,serial)
        channel.id,channel.loaded = serial,success
        if self.deleted or self.channels[cue.channel] ~= channel then
            self.sound:StopSound(serial)
        elseif success then
            channel.held = self.paused or (self.frozen and cue.channel ~= "impact")
            self.sound:SetSoundGroupMute(group,self:_Muted())
            if channel.held then self.sound:PauseSound(serial) end
        end
    end)
    channel.id = id
    return id ~= nil and id >= 0
end

function BossAudio:Delete()
    self.deleted = true
    self:StopAll()
    self.times = {}
end
return BossAudio
