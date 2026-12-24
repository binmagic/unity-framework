-- Paused gameplay fixture for clear Unity GameView screenshots, no save writes.
local v=assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
CS.UnityEngine.Time:SetTimeScale(1)
v:_EnterLevel(1001);v:_HideGuide();v.isChoicePaused=true
v.playerPlaneRt.anchoredPosition=CS.UnityEngine.Vector2(0,400)
v.logic:UpgradeWeapon(2)
v:_SetWingmanCount(6);v:_RefreshWingmanFormation()
v.gateFeedback:Reset();v:_UpdateCombatFx(5)
v:_UpdateFlightVisuals(1)
v:_OnStgSpawnBoss("boss_9001")
local boss=v.boss
boss.entryActive=false;boss.stationEntered=true;boss:SetLocalPos(0,1050)
v.bossWarningGo:SetActive(false)
function STGRhythmPreview(mode,window)
    v.bulletPool:Clear()
    v.logic:SetWeaponMode(mode)
    v.gateFeedback:Reset();v:_UpdateCombatFx(5)
    if window then
        boss.pendingShot=nil
        boss.attackRecovery={settle=0,remaining=1.8,duration=1.8,multiplier=1.25}
        v:_HideBossAim();v:_UpdateBossCinematic(.01)
    else
        boss.attackRecovery=nil;boss.pendingShot=nil
        boss.fireTimer=0;v:_UpdateEnemyFire(boss,5)
    end
    v.primaryWeaponMode=nil
    for frame=1,30 do
        v:_UpdateWingmanFire(1/60)
        v.bulletPool:Update(1/60,v.enemies)
        v:_UpdateFlightVisuals(1/60)
    end
    v:_RefreshBossHud();v:_RefreshHudEnemyCount();v:_RefreshBattleDrawOrder()
end
STGRhythmPreview("spread",true)
return "Paused Boss/weapon screenshot fixture"
