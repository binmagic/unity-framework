-- Disposable runtime preview. Uses actual GameView rendering, no progression writes.
local v = assert(UIManager:GetInstance():GetWindow(UIWindowNames.UIPlaneBattle)).View
local e = CS.UnityEngine
assert(not STGWeaponStagingPreview or not STGWeaponStagingPreview.running, "preview is already running")
e.Time:SetTimeScale(1)
v:_EnterLevel(1001); v:_HideGuide(); v.isChoicePaused = true
v.playerPlaneRt.anchoredPosition = e.Vector2(0, 500)
v:_OnStgSpawnBoss("boss_9001")
local boss = v.boss
boss.entryActive = false; boss.stationEntered = true; boss:SetLocalPos(0, 1100)
v:_UpdateEnemyFire(boss, boss.fireInterval)
v.secondaryWeapon:Reset(); v.secondaryWeapon.level = 2; v.secondaryWeapon.laserTimer = 2.5
v.playerFlightVisual:SetWeaponLevel(2)
local r = { frame = 0, running = true, original = rawget(v, "Update") }
STGWeaponStagingPreview = r
function r:Stop()
    v.Update = self.original; self.running = false; v.isChoicePaused = true
end
v.Update = function(self)
    local ok, err = xpcall(function()
        r.frame = r.frame + 1
        local dt = 1 / 30
        self:_UpdateEnemyFire(boss, dt)
        boss:UpdateBossWeaponVisual(dt)
        self.secondaryWeapon:Update(dt, 2, 0, 500, self.enemies, function() return false end)
        self.bulletPool:Update(dt, self.enemies)
        self:_UpdateFlightVisuals(dt)
        self:_UpdateCombatFx(dt)
        self:_RefreshBossHud(); self:_RefreshBattleDrawOrder()
        if r.frame == 5 or r.frame == 11 or r.frame == 19 or r.frame == 24 or r.frame == 30 then
            e.ScreenCapture.CaptureScreenshot(e.Application.dataPath .. "/../Captures/stg_weapon_staging_" .. r.frame .. ".png")
        end
        if r.frame >= 34 then r:Stop() end
    end, debug.traceback)
    if not ok then r:Stop(); Logger.LogError(err) end
end
return "Weapon staging preview started"
