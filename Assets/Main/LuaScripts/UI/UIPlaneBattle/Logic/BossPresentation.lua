-- Phase colors are shared by aircraft, muzzle, warning, projectiles and HUD.
-- Blue is reserved for the separate rage shield; old volleys retain their theme.
local BossPresentation = {}
local phases = {
    { label = "阶段 1", body = {1, .88, .58}, accent = {1, .68, .12}, core = {1, .96, .76} },
    { label = "狂暴阶段", body = {1, .55, .48}, accent = {1, .2, .16}, core = {1, .84, .7} },
}
BossPresentation.Shield = {.25, .78, 1}

function BossPresentation.DamageLevel(hp, maxHp)
    local ratio = math.max(0, hp or 0) / math.max(1, maxHp or 1)
    return ratio <= .15 and 2 or (ratio <= .35 and 1 or 0)
end

function BossPresentation.Get(phaseId)
    return phases[(tonumber(phaseId) or 1) >= 2 and 2 or 1]
end

function BossPresentation.Color(rgb, alpha)
    return CS.UnityEngine.Color(rgb[1], rgb[2], rgb[3], alpha or 1)
end

return BossPresentation
