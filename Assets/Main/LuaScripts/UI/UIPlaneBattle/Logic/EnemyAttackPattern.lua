-- Capture trajectories once at windup. Warnings and bullets consume the same snapshot.
local Attack = {}
local function clamp(n, lo, hi) return math.max(lo, math.min(hi, n)) end
function Attack.Build(pattern, o)
    o = o or {}
    local x, y = o.x or 0, o.y or 1000
    local count = clamp(math.floor(tonumber(o.count) or 1), 1, 15)
    local spread = clamp(tonumber(o.spread) or 0, 0, 140)
    local width = o.halfWidth or 375
    local speed = 310
    local shot = { pattern = pattern, x = x, y = y, count = count, spread = spread, bullets = {} }
    local function bullet(bx, by, vx, vy)
        local travel = 6
        if vx > 0 then travel = math.min(travel, (width + 25 - bx) / vx)
        elseif vx < 0 then travel = math.min(travel, (-width - 25 - bx) / vx) end
        if vy < 0 then travel = math.min(travel, (180 - by) / vy) end
        shot.bullets[#shot.bullets + 1] = { x = bx, y = by, vx = vx, vy = vy,
            angle = math.atan(vx, -vy) * 180 / math.pi,
            length = math.max(1, travel * math.sqrt(vx * vx + vy * vy)) }
    end
    if pattern == "sweep_shot" then
        -- One locked horizontal lane: moving forward/backward evades it.
        local direction = (o.index or 1) % 2 == 1 and 1 or -1
        local lane = clamp(o.playerY or 350, o.bottom or 250, o.top or 760)
        shot.targetY = lane
        for i = -1, 1 do bullet(-direction * (width + 15), lane + i * 48, direction * 240, 0) end
    elseif pattern == "gap_shot" then
        -- Reserve the entire living hero formation, including collision radii and margin.
        local gap = math.max(150, o.formationHalfWidth or 60) + 26
        local center = clamp((o.index or 1) % 2 == 1 and -85 or 85, o.left or -250, o.right or 250)
        shot.gapCenter, shot.gapHalfWidth = center, gap
        for bx = -width + 15, width - 15, 40 do
            if math.abs(bx - center) > gap then bullet(bx, y, 0, -260) end
        end
    else
        local aim = 0
        if pattern == "aimed_shot" then
            aim = clamp(math.atan((o.playerX or 0) - x, math.max(100, y - (o.playerY or 270))) * 180 / math.pi, -55, 55)
            spread = math.min(18, spread)
        end
        for i = 1, count do
            local ratio = count == 1 and 0 or (i - 1) / (count - 1) - .5
            local angle = clamp(aim + ratio * spread, -70, 70) * math.pi / 180
            -- Keep legacy spread trajectories exactly; aimed bullets use constant speed.
            if pattern == "aimed_shot" then bullet(x, y, math.sin(angle) * speed, -math.cos(angle) * speed)
            else bullet(x, y, math.tan(angle) * speed, -speed) end
        end
    end
    return shot
end
return Attack
