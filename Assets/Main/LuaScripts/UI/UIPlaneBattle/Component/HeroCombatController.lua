--- 战机英雄独立受击、装甲条与手动技能表现；全部伤害继续通过 View 的命中/死亡路径。
local HeroCombatController = BaseClass("HeroCombatController")
local HeroCombatState = require "UI.UIPlaneBattle.Logic.HeroCombatState"
local GameObject=CS.UnityEngine.GameObject
local RectTransform=typeof(CS.UnityEngine.RectTransform)
local Image=typeof(CS.UnityEngine.UI.Image)
local Button=typeof(CS.UnityEngine.UI.Button)
local TMPText=typeof(CS.TMPro.TextMeshProUGUI)
local Vector2=CS.UnityEngine.Vector2
local Color=CS.UnityEngine.Color

function HeroCombatController:__init(view,requestFont)
    self.view,self.requestFont=view,requestFont
    self.state=HeroCombatState.New(view.battleTeam)
    self.pending,self.cards,self.badges={},{},{}
    self.lastRefresh=0
    self.feedbackTime=0
    self.go,self.rt=self:Node(view.hudContentTf,"HeroSkills",0,0,750,0)
    self.rt.anchorMin,self.rt.anchorMax=Vector2(0,0),Vector2(1,0)
    self.rt.sizeDelta=Vector2(0,0)
    -- 只保留实际出战英雄的技能卡，星空继续铺到底部，不再绘制全宽实心底板。
    local statusGo,statusRt=self:Node(view.hudContentTf,"HeroSkillNotice",0,-315,660,96)
    statusRt.anchorMin,statusRt.anchorMax=Vector2(.5,1),Vector2(.5,1)
    self.statusGo=statusGo
    self:Image(statusGo,Color(.06,.17,.27,.94))
    self.status=self:Text(statusGo.transform,"Status","",0,0,636,88,26)
    self.status.enableWordWrapping=true
    statusGo:SetActive(false)
    local damageGo,damageRt=self:Node(view.hudContentTf,"LeaderDamageStatus",0,-174,560,30)
    damageRt.anchorMin,damageRt.anchorMax=Vector2(.5,1),Vector2(.5,1)
    self.damageGo=damageGo
    self.damageText=self:Text(damageGo.transform,"Label","",0,0,560,30,22)
    damageGo:SetActive(false)
    local count=#self.state.members
    local width=math.min(208,708/math.max(1,count)-8)
    for i,s in ipairs(self.state.members) do
        local id=s.hero.id
        if s.hero.slot==1 then
            s.rt,s.body,s.parent=view.playerPlaneRt,view.playerPlaneImg,view.playerPlaneGo
        else
            for _,unit in ipairs(view.heroEscorts) do
                if unit.hero.id==id then
                    s.unit,s.rt,s.body,s.parent=unit,unit.rt,unit.img,unit.go
                    unit.combatState=s
                end
            end
        end
        s.visual=s.hero.slot==1 and view.playerFlightVisual or (s.unit and s.unit.flightVisual)
        s.radius=s.hero.slot==1 and 33 or 24
        local bubble=self:Node(s.parent.transform,"TemporaryShield",0,0,125,125)
        self:Image(bubble,Color(.3,.75,1,.5)):LoadSprite("Assets/Main/Sprites/STG/CombatFx/shield_hit.png")
        bubble.transform:SetAsFirstSibling()
        bubble:SetActive(false)
        s.bubble=bubble
        -- 受击和濒危使用独立的随动细环，不与密集交火的公共特效争抢池容量。
        local danger,dangerRt=self:Node(s.parent.transform,"LowArmorRing",0,0,s.radius*2+28,s.radius*2+28)
        danger.transform:SetAsFirstSibling()
        local dangerImg=self:Image(danger,Color(1,.35,.15,0))
        dangerImg:LoadSprite("Assets/Main/Sprites/STG/CombatFx/pulse_ring.png")
        danger:SetActive(false)
        local hit,hitRt=self:Node(s.parent.transform,"DamagePulse",0,0,90,90)
        local hitImg=self:Image(hit,Color(1,1,1,0))
        hitImg:LoadSprite("Assets/Main/Sprites/STG/CombatFx/pulse_ring.png")
        hit:SetActive(false)
        s.feedback={danger=danger,dangerRt=dangerRt,dangerImg=dangerImg,go=hit,rt=hitRt,img=hitImg,motes={}}
        for n=1,3 do
            local mote,moteRt=self:Node(hit.transform,"Fragment"..n,0,0,8,18)
            local img=self:Image(mote,Color(1,1,1,0))
            img:LoadSprite("Assets/Main/Sprites/STG/CombatFx/impact.png")
            s.feedback.motes[n]={rt=moteRt,img=img}
        end
        local card=self:Node(self.go.transform,"Skill_"..id,(i-(count+1)/2)*(width+8),73,width,126)
        local bg=self:Image(card,Color(.12,.33,.49,1),true)
        bg:LoadSprite("Assets/Main/Sprites/HeroUI/HeroUI_card_round.png")
        local avatar=self:Node(card.transform,"Avatar",-width/2+33,32,50,50)
        avatar:AddComponent(typeof(CS.UnityEngine.UI.RectMask2D))
        local art=self:Node(avatar.transform,"Art",0,-6.25,50,62.5)
        local cfg=DataCenter.HeroDataManager:GetHeroConfig(id)
        local portrait=tonumber(id)==1002 and "Assets/Main/Sprites/HeroUI/HeroUI_formation_nurse.png"
            or (cfg and cfg.card or s.hero.avatar)
        self:Image(art,Color(1,1,1,1)):LoadSprite(portrait)
        self:Text(card.transform,"Name",s.hero.name,0,-9,width-12,26,22)
        local hp=self:Text(card.transform,"HP","",27,32,width-66,44,20)
        local cd=self:Text(card.transform,"Cooldown","",0,-42,width-8,34,22)
        local hpTrack=self:Node(card.transform,"ArmorTrack",0,-25,width-14,5)
        self:Image(hpTrack,Color(.03,.09,.15,1))
        local hpGo,hpRt=self:Node(hpTrack.transform,"Fill",0,0,width-14,5)
        hpRt.anchorMin,hpRt.anchorMax,hpRt.pivot=Vector2(0,.5),Vector2(0,.5),Vector2(0,.5)
        hpRt.anchoredPosition=Vector2(0,0)
        self:Image(hpGo,Color(.35,1,.65,1))
        local track=self:Node(card.transform,"Track",0,-60,width-8,3)
        self:Image(track,Color(.03,.09,.15,1))
        local fill,fr=self:Node(track.transform,"Fill",0,0,width-8,3)
        fr.anchorMin,fr.anchorMax,fr.pivot=Vector2(0,.5),Vector2(0,.5),Vector2(0,.5)
        fr.anchoredPosition=Vector2(0,0)
        self:Image(fill,Color(.35,.9,1,1))
        local btn=card:AddComponent(Button);btn.onClick:AddListener(function() self:Cast(id) end)
        self.cards[id]={go=card,bg=bg,hp=hp,cd=cd,fill=fr,width=width-8,btn=btn,hpFill=hpRt}

        -- 飞机旁只保留血条；人物和数值统一在底部技能卡查看。
        local badge=self:Node(s.parent.transform,"HeroStatus",0,-48,76,7)
        local bar=self:Node(badge.transform,"ArmorTrack",0,0,76,7)
        self:Image(bar,Color(.1,.14,.18,1))
        local barFill,barRt=self:Node(bar.transform,"Fill",0,0,76,7)
        barRt.anchorMin,barRt.anchorMax,barRt.pivot=Vector2(0,.5),Vector2(0,.5),Vector2(0,.5)
        barRt.anchoredPosition=Vector2(0,0)
        local barImg=self:Image(barFill,Color(.3,1,.55,1))
        self.badges[id]={go=badge,fill=barRt,img=barImg}
    end
    self:Refresh()
end

function HeroCombatController:Node(parent,name,x,y,w,h)
    local go=GameObject(name,RectTransform);go.transform:SetParent(parent,false)
    local rt=go:GetComponent(RectTransform);rt.anchoredPosition,rt.sizeDelta=Vector2(x,y),Vector2(w,h)
    return go,rt
end

function HeroCombatController:Image(go,color,raycast)
    local img=go:AddComponent(Image);img.color,img.raycastTarget=color,raycast==true
    return img
end

function HeroCombatController:Text(parent,name,value,x,y,w,h,size)
    local go=self:Node(parent,name,x,y,w,h)
    local text=go:AddComponent(TMPText)
    text.text,text.fontSize,text.alignment=value,size,CS.TMPro.TextAlignmentOptions.Center
    text.color,text.raycastTarget=Color(.88,.95,1,1),false;self.requestFont(text)
    text.fontStyle=CS.TMPro.FontStyles.Normal
    text.enableWordWrapping=false
    return text
end

function HeroCombatController:Refresh()
    for _,s in ipairs(self.state.members) do
        local card,badge=self.cards[s.hero.id],self.badges[s.hero.id]
        card.hp.text=string.format("%s\n%d/%d",s.shield>0 and ("盾 "..s.shield) or (not s.dead and s.hp<=1 and "濒危" or "装甲"),s.hp,s.maxHp)
        card.cd.text=s.dead and "已阵亡" or (s.cooldown>0 and string.format("%d秒",math.ceil(s.cooldown)) or "释放技能")
        card.cd.color=s.dead and Color(.65,.69,.75,1) or (s.cooldown>0 and Color(.8,.88,.96,1) or Color(.6,1,.8,1))
        card.bg.color=s.dead and Color(.12,.15,.2,1) or (s.cooldown>0 and Color(.1,.22,.35,1) or Color(.12,.36,.49,1))
        card.hpFill.sizeDelta=Vector2((card.width-6)*s.hp/s.maxHp,5)
        card.fill.sizeDelta=Vector2(card.width*(1-s.cooldown/self.state:GetActiveCooldown(s)),3)
        -- 冷却时仍接收点击，可展示技能说明；阵亡状态禁用。
        card.btn.interactable=not s.dead
        badge.fill.sizeDelta=Vector2(76*s.hp/s.maxHp,7)
        badge.img.color=s.hp==1 and Color(1,.35,.22,1) or Color(.3,1,.55,1)
        s.bubble:SetActive(not s.dead and s.shield>0)
    end
    self:UpdateDamageFeedback(0)
end

function HeroCombatController:PlayDamageFeedback(s,lost,absorbed)
    local f=s.feedback
    f.age=0
    f.kind=lost>0 and "hull" or (s.shield<=0 and "shield_break" or "shield")
    f.duration=f.kind=="shield_break" and .34 or .26
    f.go:SetActive(true)
    if s.hero.slot==1 then
        self.damageNotice=lost>0 and ("装甲受损 -"..lost) or (s.shield<=0 and "护盾已耗尽" or "护盾吸收")
        self.damageNoticeRemaining=.85
        self.damageNoticeColor=lost>0 and Color(1,.55,.25,1) or Color(.45,.9,1,1)
    end
    self:UpdateDamageFeedback(0)
end

--- 无敌期只轻微明暗交替，装甲短闪只由实际扣血触发；护盾命中保持青色。
function HeroCombatController:UpdateDamageFeedback(dt)
    self.feedbackTime=self.feedbackTime+dt
    self.damageNoticeRemaining=math.max(0,(self.damageNoticeRemaining or 0)-dt)
    for _,s in ipairs(self.state.members) do
        local f=s.feedback
        local danger=not s.dead and s.hp>0 and s.hp<=1 and not self.view.isBattleOver
        f.danger:SetActive(danger)
        if danger then
            local pulse=.5-.5*math.cos(self.feedbackTime*math.pi*2*1.2)
            f.dangerImg.color=Color(1,.35,.15,(s.shield>0 and .13 or .22)+pulse*.12)
        end
        if f.age~=nil then
            f.age=f.age+dt
            local p=math.min(1,f.age/f.duration)
            local hull=f.kind=="hull"
            local color=hull and Color(1,.55,.22,1) or Color(.4,.85,1,1)
            local size=(s.radius*2+22)*(.8+p*(f.kind=="shield_break" and .95 or .45))
            f.rt.sizeDelta=Vector2(size,size)
            f.img.color=Color(color.r,color.g,color.b,(1-p)*.9)
            for i,mote in ipairs(f.motes) do
                local angle=(i-1)*math.pi*2/3+.3
                local radius=24+p*(hull and 32 or 42)
                mote.rt.anchoredPosition=Vector2(math.cos(angle)*radius,math.sin(angle)*radius)
                mote.rt.localRotation=CS.UnityEngine.Quaternion.Euler(0,0,angle*180/math.pi-90)
                mote.img.color=Color(color.r,color.g,color.b,(f.kind=="shield" and 0 or (1-p)*.85))
            end
            if p>=1 or s.dead then f.age=nil;f.go:SetActive(false) end
        end
        if not s.dead then
            local alpha=s.invincible>0 and (.72+.28*(.5+.5*math.cos(self.feedbackTime*math.pi*10))) or 1
            local hit=f.age~=nil and f.age<.14
            s.body.color=hit and (f.kind=="hull" and Color(1,.5,.3,alpha) or Color(.65,.9,1,alpha)) or Color(1,1,1,alpha)
        end
    end
    local leader=self.state.byId[self.view.battleHero.id]
    local active=leader and not leader.dead and not self.view.isBattleOver and not self.view.isInLevelSelect
    if active and self.damageNoticeRemaining>0 then
        self.damageText.text,self.damageText.color=self.damageNotice,self.damageNoticeColor
    elseif active and leader.hp<=1 then
        self.damageText.text=leader.shield>0 and "装甲濒危 · 护盾保护中" or "装甲濒危 · 注意躲避"
        self.damageText.color=Color(1,.55,.3,1)
    else active=false end
    self.damageGo:SetActive(active)
end

function HeroCombatController:ClearDamageFeedback()
    self.damageNoticeRemaining=0
    self.damageGo:SetActive(false)
    for _,s in ipairs(self.state.members) do
        s.feedback.age=nil;s.feedback.go:SetActive(false);s.feedback.danger:SetActive(false)
        if not s.dead then s.body.color=Color(1,1,1,1) end
    end
end

function HeroCombatController:Tick(dt)
    if dt<=0 then return end
    self.state:Tick(dt)
    self:UpdateDamageFeedback(dt)
    for i=#self.pending,1,-1 do
        local p=self.pending[i]
        p.remaining=p.remaining-dt
        self:UpdateStrikeWarning(p)
        if p.remaining<=0 then
            table.remove(self.pending,i)
            if p.go then p.go:Destroy() end
            local caster=self.state.byId[p.sourceId]
            if caster and not caster.dead then
                if caster.visual then caster.visual:PlaySkill("release") end
                self.view:_SpawnCombatFx("pulse_ring.png",p.x,p.y,280,Color(.4,.85,1,.75),.4,
                    {startScale=.2,endScale=1.2,fadePower=2})
                self.view:_SpawnCombatFx("explosion.png",p.x,p.y,210,Color(1,.9,.7,1),.35,
                    {startScale=.3,endScale=1.15})
                self.view:_SpawnCombatFx("impact.png",p.x,p.y,140,Color(.65,.9,1,1),.16,
                    {width=1.5,height=.6,startScale=.7,endScale=1.2})
                local targets={}
                for _,enemy in ipairs(self.view.enemies) do table.insert(targets,enemy) end
                for _,enemy in ipairs(targets) do
                    if not enemy.isDead then
                        local x,y=enemy:GetLocalPos()
                        if (x-p.x)^2+(y-p.y)^2<=(130+(enemy.collideRadius or 0))^2 then
                            local damage = 65 * (self.view.logic and self.view.logic:GetPrimaryDamageMultiplier() or 1)
                            self.view:_DamageFromHeroSkill(enemy,damage,p.sourceId,x,y)
                            if self.view.bossDefeat~=nil or self.view.isBattleOver then self:CancelPending();return end
                        end
                    end
                end
            end
        end
    end
    if self.state.hasteRemaining>0 then
        self.status.text=string.format("战术指挥 · 射速 +60%%  %d秒",math.ceil(self.state.hasteRemaining))
        self.statusGo:SetActive(true)
    elseif self.noticeRemaining and self.noticeRemaining>0 then
        self.noticeRemaining=math.max(0,self.noticeRemaining-dt)
    else
        self.status.text=""
        self.statusGo:SetActive(false)
    end
    self.lastRefresh=self.lastRefresh+dt
    if self.lastRefresh>=.1 then self.lastRefresh=0;self:Refresh() end
end

--- 外圈固定标明原有 130 范围，内圈与四个能量点在既有的 0.55 秒内收束。
function HeroCombatController:UpdateStrikeWarning(p)
    local progress=math.max(0,math.min(1,1-p.remaining/.55))
    local size=230*(1-progress)+34
    p.innerRt.sizeDelta=Vector2(size,size)
    p.innerImg.color=Color(.45,.85,1,.25+progress*.6)
    for i,mote in ipairs(p.motes) do
        local angle=(i-1)*math.pi*.5
        local radius=120*(1-progress)+12
        mote.rt.anchoredPosition=Vector2(math.cos(angle)*radius,math.sin(angle)*radius)
        mote.img.color=Color(.65,.9,1,.4+progress*.6)
    end
end

function HeroCombatController:FindTarget(s)
    local px,py=s.rt.anchoredPosition.x,s.rt.anchoredPosition.y
    local best,distance=nil,math.huge
    local top=self.view.battleContentTf.rect.height-240
    for _,enemy in ipairs(self.view.enemies) do
        local x,y=enemy:GetLocalPos()
        if not enemy.isDead and y>py+35 and y<top then
            local d=(x-px)^2+(y-py)^2
            if d<distance then best,distance=enemy,d end
        end
    end
    return best
end

function HeroCombatController:Notice(text)
    self.status.text=text;self.noticeRemaining=3
    self.statusGo:SetActive(true)
end

function HeroCombatController:Cast(heroId)
    local v=self.view
    if v.isBattleOver or v.isInLevelSelect or v.isChoicePaused or v.bossDefeat~=nil or CS.UnityEngine.Time.timeScale<=0 then return false end
    local s=self.state.byId[heroId]
    if s==nil or s.dead then return false end
    self:Notice(s.hero.activeDescription.." · 冷却"..string.format("%.1f", self.state:GetActiveCooldown(s)).."秒")
    if not self.state:CanCast(heroId) then return false end
    local kind=s.hero.activeKind
    local target=(kind=="double" or kind=="blast") and self:FindTarget(s) or nil
    if (kind=="double" or kind=="blast") and target==nil then self:Notice("前方没有目标，保留技能");return false end
    if kind=="double" and #v.bulletPool:GetActiveList()>190 then
        self:Notice("弹幕密集，稍后释放拦截技能");return false
    end
    if not self.state:CommitCast(heroId) then return false end
    if s.visual then s.visual:PlaySkill(kind) end
    local px,py=s.rt.anchoredPosition.x,s.rt.anchoredPosition.y
    if kind=="haste" then
        self.state.hasteRemaining=5
        for _,member in ipairs(self.state.members) do
            if not member.dead then
                local p=member.rt.anchoredPosition
                v:_SpawnCombatFx("shield_hit.png",p.x,p.y,110,Color(.3,1,.7,.85),.6)
            end
        end
    elseif kind=="shield" then
        self.state:GrantShield(2,4)
        for _,member in ipairs(self.state.members) do
            if not member.dead then
                local p=member.rt.anchoredPosition
                v:_SpawnCombatFx("shield_hit.png",p.x,p.y,145,Color(.3,.8,1,.9),.7)
            end
        end
    elseif kind=="blast" then
        local x,y=target:GetLocalPos()
        local go,rt=self:Node(v.battleContentTf,"HeroStrikeWarning",x,y,260,260)
        rt.anchorMin,rt.anchorMax=Vector2(.5,0),Vector2(.5,0);rt.anchoredPosition=Vector2(x,y)
        self:Image(go,Color(.35,.65,1,.55)):LoadSprite("Assets/Main/Sprites/STG/CombatFx/pulse_ring.png")
        local inner,innerRt=self:Node(go.transform,"Converge",0,0,260,260)
        local innerImg=self:Image(inner,Color(.45,.85,1,.25))
        innerImg:LoadSprite("Assets/Main/Sprites/STG/CombatFx/pulse_ring.png")
        local p={remaining=.55,sourceId=heroId,x=x,y=y,go=go,innerRt=innerRt,innerImg=innerImg,motes={}}
        for i=1,4 do
            local mote,moteRt=self:Node(go.transform,"Energy"..i,0,0,14,26)
            moteRt.localRotation=CS.UnityEngine.Quaternion.Euler(0,0,-(i-1)*90)
            local img=self:Image(mote,Color(.65,.9,1,.4))
            img:LoadSprite("Assets/Main/Sprites/STG/CombatFx/impact.png")
            p.motes[i]={rt=moteRt,img=img}
        end
        self:UpdateStrikeWarning(p)
        table.insert(self.pending,p)
    else
        local x,y=target:GetLocalPos()
        for _,offset in ipairs({-10,10}) do
            local vx=math.max(-650,math.min(650,(x-px-offset)/math.max(40,y-py-40)*900))
            local damage = 30 * (v.logic and v.logic:GetPrimaryDamageMultiplier() or 1)
            v.bulletPool:Fire(px+offset,py+40,1,damage,"player",vx,2,true,heroId,true)
        end
        v:_SpawnCombatFx("impact.png",px,py+40,100,Color(1,.8,.3,1),.3)
    end
    self:Refresh()
    return true
end

--- 战斗帧扫掠敌弹；拖动输入扫掠英雄路径，快速移动也不能跳过敌弹。
function HeroCombatController:CheckEnemyBullets(moveX, moveY, previousHeroes)
    local bullets=self.view.bulletPool:GetActiveList()
    local i=1
    while i<=#bullets do
        local b=bullets[i]
        local hit,first=nil,math.huge
        if b.faction=="enemy" then
            local p=b.rt.anchoredPosition
            for _,s in ipairs(self.state.members) do
                if not s.dead then
                    local h=s.rt.anchoredPosition
                    local ax,ay,dx,dy
                    if moveX ~= nil then
                        -- 收拢编队时护航机未必与主机同速，用各自真实起点扫掠。
                        local previous=previousHeroes and previousHeroes[s.hero.id]
                        local oldX,oldY=previous and previous.x or h.x-moveX,previous and previous.y or h.y-moveY
                        ax,ay=p.x-oldX,p.y-oldY
                        dx,dy=oldX-h.x,oldY-h.y
                    else
                        ax,ay=(b.previousX or p.x)-h.x,(b.previousY or p.y)-h.y
                        dx,dy=p.x-h.x-ax,p.y-h.y-ay
                    end
                    local len=dx*dx+dy*dy
                    local radius=s.radius+5
                    local c=ax*ax+ay*ay-radius*radius
                    local t=nil
                    if c<=0 then t=0
                    elseif len>0.0001 then
                        local dot=ax*dx+ay*dy
                        local discriminant=dot*dot-len*c
                        if discriminant>=0 then
                            local entry=(-dot-math.sqrt(discriminant))/len
                            if entry>=0 and entry<=1 then t=entry end
                        end
                    end
                    if t~=nil and t<first then hit,first=s,t end
                end
            end
        end
        if hit then
            self.view.bulletPool:Remove(b)
            self:Damage(hit.hero.id,1)
            if self.view.isBattleOver then return end
        else i=i+1 end
    end
end

function HeroCombatController:Damage(heroId,amount)
    if self.view.isBattleOver or self.view.isInLevelSelect then return 0 end
    local lost,absorbed,dead=self.state:Damage(heroId,amount)
    if lost+absorbed==0 then return 0 end
    local s=self.state.byId[heroId]
    local v=self.view
    v.battleStats.taken[heroId]=(v.battleStats.taken[heroId] or 0)+lost
    v.battleStats.absorbed[heroId]=(v.battleStats.absorbed[heroId] or 0)+absorbed
    local p=s.rt.anchoredPosition
    if dead then
        v:_SpawnCombatFx("explosion.png",p.x,p.y,150,Color(1,.65,.3,1),.4)
    else self:PlayDamageFeedback(s,lost,absorbed) end
    if s.hero.slot==1 then v.playerHull=s.hp;v:_RefreshHudHull() end
    if dead then
        s.feedback.age=nil;s.feedback.go:SetActive(false);s.feedback.danger:SetActive(false)
        if s.visual then s.visual:CancelSkill() end
        s.parent:SetActive(false)
        if s.unit then s.unit.isDead=true end
        for i=#self.pending,1,-1 do
            if self.pending[i].sourceId==heroId then
                if self.pending[i].go then self.pending[i].go:Destroy() end
                table.remove(self.pending,i)
            end
        end
        self:Notice(s.hero.name.."战机被击毁")
        self.view:_RefreshBattleHeroHud()
        if s.hero.slot==1 then
            if v.logic then v.logic:Lose() else v:_OnBattleLose() end
        end
    end
    self:Refresh()
    return lost
end

function HeroCombatController:Repair(amount)
    for _,s in ipairs(self.state.members) do self.state:Repair(s.hero.id,amount) end
    self.view.playerHull=self.state.byId[self.view.battleHero.id].hp
    self.view:_RefreshHudHull();self:Refresh()
end

function HeroCombatController:ChargeSlot(slot, percent)
    local seconds, count = self.state:ChargeSlot(slot, percent)
    if count > 0 then
        for _, s in ipairs(self.state.members) do
            if not s.dead and (slot == 0 or s.hero.slot == slot) then
                local p = s.rt.anchoredPosition
                self.view:_SpawnCombatFx("shield_hit.png", p.x, p.y, 125, Color(.65, .55, 1, .9), .5)
            end
        end
        self:Notice(string.format("%d位英雄技能充能 · 共缩短 %.1f 秒", count, seconds))
        self:Refresh()
    else
        self:Notice("技能充能 · 当前无可充能英雄（空位、已就绪或已阵亡）")
    end
    return count > 0
end

function HeroCombatController:ApplySkillUpgrade(multiplier)
    local changed = self.state:SetCooldownMultiplier(multiplier)
    self:Refresh()
    if changed then self:Notice("英雄技能强化 · 冷却缩短") end
    return changed
end

function HeroCombatController:CancelPending()
    for _,p in ipairs(self.pending) do if p.go then p.go:Destroy() end end
    self.pending={}
    for _,s in ipairs(self.state.members) do if s.visual then s.visual:CancelSkill() end end
end

function HeroCombatController:__delete()
    self:CancelPending()
    for _,badge in pairs(self.badges) do if not IsNull(badge.go) then badge.go:Destroy() end end
    for _,s in ipairs(self.state.members) do
        if not IsNull(s.bubble) then s.bubble:Destroy() end
        s.body.color=Color(1,1,1,1)
        s.feedback.go:SetActive(false);s.feedback.danger:SetActive(false)
        s.feedback.go:Destroy();s.feedback.danger:Destroy();s.feedback=nil
    end
    if self.damageGo and not IsNull(self.damageGo) then self.damageGo:SetActive(false);self.damageGo:Destroy() end
    self.damageGo,self.damageText=nil,nil
    if self.go and not IsNull(self.go) then self.go:SetActive(false);self.go:Destroy() end
    if self.statusGo and not IsNull(self.statusGo) then self.statusGo:Destroy() end
    self.statusGo=nil
    self.state:Delete()
    self.go,self.rt,self.view,self.requestFont,self.state=nil,nil,nil,nil,nil
    self.pending,self.cards,self.badges,self.status,self.noticeRemaining,self.lastRefresh=nil,nil,nil,nil,nil,nil
end

return HeroCombatController
