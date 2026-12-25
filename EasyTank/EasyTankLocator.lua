-- Quest Tracker Pro: EasyTank locator - finds where you stand inside an instance without any other addon.
-- The client hides instance coordinates (UnitPosition returns only the instance id), but the game still tells the
-- distance to the super-tracked map pin (C_Navigation.GetDistance), measured in the same coordinate space the
-- instance uses. Pointing the tracker at several flight-master pins whose world coordinates are known, one after
-- another, and reading each distance gives a set of ranges; a least-squares fit of those ranges is your position.
-- The tracker is only borrowed while the EasyTank GPS is open inside an instance: the previous target (pin, quest or
-- waypoint) is restored when it stops.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end

local Loc = {}
ns.EasyTankLocator = Loc

-- { flight node id, x, y, z } in world yards: spread around, one of them high above the others so the fit has height.
local ANCHORS = {
    { 559, 5283.19, -3306.70, 1658.93 },
    { 26, 6341.38, 557.68, 16.29 },
    { 38, -1767.64, 3263.89, 4.94 },
    { 32, -3825.37, -4516.58, 10.44 },
    { 67, 2271.09, -5340.80, 87.11 },
    { 13, -0.06, -859.91, 58.83 },
    { 10, 478.86, 1536.59, 131.32 },
    { 18, -14444.29, 509.62, 26.20 },
    { 41, -4373.80, 3338.65, 12.27 },
    { 45, -11112.25, -3435.74, 79.09 },
    { 6, -4821.78, -1155.44, 502.21 },
    { 11, 1568.62, 267.97, -43.10 },
}

local SETTLE = 0.06      -- seconds the game needs before a switched pin shows its own distance
local TIMEOUT = 0.7      -- give up on one pin after this long
local KEEP = 9           -- a reading older than this is dropped from the fit
local MIN_USED = 5       -- readings needed for a fit (4 unknowns would be the bare minimum)
local MAX_MISS = 14      -- worst accepted fit residual (yards, rms)
local COMBAT_STEP = 0.2  -- slower pin cycling in combat: every switch makes the whole UI react to the tracker change
local TAU = 1.5          -- while moving, a reading's weight halves about every second (exp(-age / TAU))
local VEL_SPAN = 1.2     -- seconds of fixes the walking direction is taken from
local MAX_AHEAD = 1.5    -- never extrapolate a fix further than this (seconds)
local JUMP_SLACK = 6     -- yards a new fix may land away from where we expected you, beyond your own movement
local MAX_REJECTS = 3    -- after this many odd fixes in a row, believe them (you were teleported, fell, ...)

local driver = CreateFrame("Frame")
driver:Hide()

local running = false
local idx, switchedAt, lastD = 0, 0, nil
local readings = {}
local fix
local hint                -- { x, y, z } first guess for the fit
local kept, markerAlpha
local status = ""
local blocked = 0
local stillReads = 0      -- pins tried since the player stopped moving (answered or timed out)
local stoppedAt           -- when the player stopped moving (nil while moving)
local pausedAt            -- set while standing still with a settled fix: no pin switching then
local velX, velY = 0, 0   -- walking velocity (yards/s, world x/y), from recent fixes and the game's own speed
local history = {}        -- recent fixes { x, y, t }, for the walking direction
local rejects = 0         -- odd fixes skipped in a row

local function isSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) or false
end

-- The player's speed in yards per second (nil when the game does not say).
local function unitSpeed()
    if type(GetUnitSpeed) ~= "function" then return nil end
    local ok, speed = pcall(GetUnitSpeed, "player")
    if not ok or isSecret(speed) or type(speed) ~= "number" or speed ~= speed then return nil end
    return speed
end

local function isMoving()
    -- The game's own answer first: when the speed is not told (nil), guessing "moving" made the arrow drift on
    -- its own while you stood still.
    if type(IsPlayerMoving) == "function" then
        local ok, m = pcall(IsPlayerMoving)
        if ok and not isSecret(m) and m ~= nil then
            if m then return true end
            if type(IsFalling) == "function" then
                local okF, falling = pcall(IsFalling)
                if okF and not isSecret(falling) and falling then return true end
            end
            return false
        end
    end
    local speed = unitSpeed()
    if speed == nil or speed > 0 then return true end
    if type(IsFalling) == "function" then
        local okF, falling = pcall(IsFalling)
        if okF and not isSecret(falling) and falling then return true end
    end
    return false
end

-- Direction from the fixes of the last second or so, length from the game's own speed: the fixes are a few yards
-- noisy, the speed is exact.
local function updateVelocity(now, x, y, moving)
    if not moving then
        velX, velY = 0, 0
        wipe(history)
        history[1] = { x = x, y = y, t = now }
        return
    end
    history[#history + 1] = { x = x, y = y, t = now }
    while #history > 2 and now - history[2].t > VEL_SPAN do table.remove(history, 1) end
    local old = history[1]
    local dt = now - old.t
    if dt < 0.4 then return end
    local rx, ry = (x - old.x) / dt, (y - old.y) / dt
    local mag = math.sqrt(rx * rx + ry * ry)
    local speed = unitSpeed()
    if speed and mag > 0.5 then
        rx, ry = rx / mag * speed, ry / mag * speed
    elseif not speed and mag > 14 then
        -- Speed unknown: noisy fixes must not fling the arrow ahead faster than a mount runs.
        rx, ry = rx / mag * 14, ry / mag * 14
    end
    velX, velY = velX * 0.5 + rx * 0.5, velY * 0.5 + ry * 0.5
end

local function available()
    return type(C_SuperTrack) == "table" and type(C_SuperTrack.SetSuperTrackedMapPin) == "function"
        and type(C_Navigation) == "table" and type(C_Navigation.GetDistance) == "function"
        and Enum and Enum.SuperTrackingMapPinType and Enum.SuperTrackingMapPinType.TaxiNode ~= nil
end

local function readDistance()
    local ok, d = pcall(C_Navigation.GetDistance)
    if not ok or isSecret(d) or type(d) ~= "number" or d ~= d or d <= 0 then return nil end
    return d
end

-- Weighted least squares for (x, y, z) from ranges: points = { { px, py, pz, range, weight }, ... }.
-- Damped Gauss-Newton.
local function solve(points, x, y, z)
    local sumW = 0
    for _, p in ipairs(points) do sumW = sumW + p[5] end
    if sumW <= 0 then return nil end
    local function cost(cx, cy, cz)
        local sum = 0
        for _, p in ipairs(points) do
            local e = math.sqrt((cx - p[1]) ^ 2 + (cy - p[2]) ^ 2 + (cz - p[3]) ^ 2) - p[4]
            sum = sum + p[5] * e * e
        end
        return sum
    end
    local best = cost(x, y, z)
    local lambda = 1e-3
    for _ = 1, 60 do
        local a11, a12, a13, a22, a23, a33, b1, b2, b3 = 0, 0, 0, 0, 0, 0, 0, 0, 0
        for _, p in ipairs(points) do
            local dx, dy, dz = x - p[1], y - p[2], z - p[3]
            local len = math.sqrt(dx * dx + dy * dy + dz * dz)
            if len < 1e-3 then len = 1e-3 end
            local w = p[5]
            local gx, gy, gz = dx / len, dy / len, dz / len
            local e = len - p[4]
            a11, a12, a13 = a11 + w * gx * gx, a12 + w * gx * gy, a13 + w * gx * gz
            a22, a23, a33 = a22 + w * gy * gy, a23 + w * gy * gz, a33 + w * gz * gz
            b1, b2, b3 = b1 + w * gx * e, b2 + w * gy * e, b3 + w * gz * e
        end
        local m11, m22, m33 = a11 * (1 + lambda) + 1e-9, a22 * (1 + lambda) + 1e-9, a33 * (1 + lambda) + 1e-6
        local det = m11 * (m22 * m33 - a23 * a23) - a12 * (a12 * m33 - a23 * a13) + a13 * (a12 * a23 - m22 * a13)
        if math.abs(det) < 1e-15 then return nil end
        local sx = (b1 * (m22 * m33 - a23 * a23) - a12 * (b2 * m33 - a23 * b3) + a13 * (b2 * a23 - m22 * b3)) / det
        local sy = (m11 * (b2 * m33 - a23 * b3) - b1 * (a12 * m33 - a23 * a13) + a13 * (a12 * b3 - b2 * a13)) / det
        local sz = (m11 * (m22 * b3 - b2 * a23) - a12 * (a12 * b3 - b2 * a13) + b1 * (a12 * a23 - m22 * a13)) / det
        local nx, ny, nz = x - sx, y - sy, z - sz
        local c = cost(nx, ny, nz)
        if c < best then
            x, y, z, best = nx, ny, nz, c
            lambda = math.max(lambda / 3, 1e-7)
            if math.abs(sx) + math.abs(sy) + math.abs(sz) < 0.005 then break end
        else
            lambda = lambda * 4
            if lambda > 1e6 then break end
        end
    end
    if x ~= x or y ~= y or z ~= z then return nil end
    return x, y, z, math.sqrt(best / sumW)
end

-- Remember what the player was tracking, and hide the on-screen marker while we borrow the tracker.
local function keepTracking()
    kept = {}
    local ST = C_SuperTrack
    if ST.GetSuperTrackedMapPin then
        local ok, kind, id = pcall(ST.GetSuperTrackedMapPin)
        if ok then kept.kind, kept.id = kind, id end
    end
    if ST.GetSuperTrackedQuestID then
        local ok, quest = pcall(ST.GetSuperTrackedQuestID)
        if ok then kept.quest = quest end
    end
    if ST.IsSuperTrackingUserWaypoint then
        local ok, on = pcall(ST.IsSuperTrackingUserWaypoint)
        if ok then kept.waypoint = on end
    end
    local marker = _G.SuperTrackedFrame
    if marker and marker.GetAlpha and marker.SetAlpha then
        markerAlpha = marker:GetAlpha() or 1
        marker:SetAlpha(0)
    end
end

local function giveBack()
    local ST = C_SuperTrack
    if kept and ST then
        if ST.ClearSuperTrackedMapPin then pcall(ST.ClearSuperTrackedMapPin) end
        if kept.kind and kept.id then pcall(ST.SetSuperTrackedMapPin, kept.kind, kept.id) end
        if kept.quest and kept.quest ~= 0 and ST.SetSuperTrackedQuestID then pcall(ST.SetSuperTrackedQuestID, kept.quest) end
        if kept.waypoint and ST.SetSuperTrackedUserWaypoint then pcall(ST.SetSuperTrackedUserWaypoint, true) end
    end
    kept = nil
    local marker = _G.SuperTrackedFrame
    if markerAlpha ~= nil and marker and marker.SetAlpha then marker:SetAlpha(markerAlpha) end
    markerAlpha = nil
end

-- Another target of higher priority (a tracked quest) would answer instead of our pin.
local function trackerBlocked()
    local ST = C_SuperTrack
    if ST.GetHighestPrioritySuperTrackingType and Enum.SuperTrackingType then
        local ok, top = pcall(ST.GetHighestPrioritySuperTrackingType)
        if ok and top ~= nil and top ~= Enum.SuperTrackingType.MapPin then return true end
    end
    return false
end

local function refit(now, moving)
    local points, n = {}, 0
    for i, r in pairs(readings) do
        local age = now - r.at
        -- Standing still: only readings taken since you stopped. The ones taken while walking were measured from
        -- other places, and with no velocity left to shift them by they would drag the fix around for seconds.
        if age <= KEEP and (moving or not stoppedAt or r.at >= stoppedAt) then
            local a = ANCHORS[i]
            -- Each reading was taken where you stood `age` seconds ago, i.e. at (now - velocity * age): moving the
            -- anchor by velocity * age instead gives the same range from where you stand now. Older readings count
            -- less while walking (turns make that shift less exact).
            local w = moving and math.exp(-age / TAU) or 1
            points[#points + 1] = { a[2] + velX * age, a[3] + velY * age, a[4], r.d, w }
            n = n + 1
        end
    end
    if n < MIN_USED then
        -- Just stopped: keep the last fix (carried to where you stopped) until enough fresh readings are in.
        if fix and not moving and stoppedAt then
            fix.time = now
            return
        end
        status = ("locating... %d/%d"):format(n, MIN_USED)
        if fix and now - fix.time > KEEP then fix = nil end
        return
    end
    local sx, sy, sz = 0, 0, 50
    local ahead = fix and math.min(now - fix.time, MAX_AHEAD) or 0
    if fix then
        sx, sy, sz = fix.x + velX * ahead, fix.y + velY * ahead, fix.z
    elseif hint then
        sx, sy, sz = hint[1], hint[2], hint[3]
    end
    local x, y, z, miss = solve(points, sx, sy, sz)
    if x and miss <= MAX_MISS then
        -- A fix far from where you should be by now is most likely a bad round of readings: skip a few of those.
        if fix and now - fix.time <= KEEP then
            local dx, dy = x - sx, y - sy
            local limit = JUMP_SLACK + (unitSpeed() or 7) * (now - fix.time) * 1.5
            if dx * dx + dy * dy > limit * limit and rejects < MAX_REJECTS then
                rejects = rejects + 1
                return
            end
        end
        rejects = 0
        fix = { x = x, y = y, z = z, miss = miss, time = now, n = n }
        updateVelocity(now, x, y, moving)
        status = ""
    else
        status = x and ("poor fit (%.0f yd)"):format(miss) or "fit failed"
        if fix and now - fix.time > KEEP then fix = nil end
    end
end

driver:SetScript("OnUpdate", perfed("dungeon locator", function()
    if not running then return end
    local now = GetTime()
    -- Standing still: once a full round of readings was taken after stopping, the fix cannot change, so stop
    -- switching pins and keep the fix and readings fresh until the player moves again.
    local moving = isMoving()
    if moving then
        stillReads = 0
        stoppedAt = nil
        if pausedAt then
            pausedAt = nil
            switchedAt = now
        end
    else
        if not stoppedAt then
            stoppedAt = now
            -- Carry the fix to where you stopped before the velocity is dropped.
            if fix then
                local ahead = math.min(now - fix.time, MAX_AHEAD)
                fix.x, fix.y, fix.time = fix.x + velX * ahead, fix.y + velY * ahead, now
            end
            wipe(history)
            -- Readings from the walk were taken elsewhere: keep only the last moment's.
            for i, r in pairs(readings) do
                if now - r.at > 1 then readings[i] = nil end
            end
        end
        velX, velY = 0, 0
    end
    -- Standing still with a fix: nothing to work out - the position stays exactly where you stopped, and no pins
    -- are switched until you move again.
    if not moving and fix then
        pausedAt = pausedAt or now
        fix.time = now
        for _, r in pairs(readings) do r.at = now end
        return
    end
    local a = ANCHORS[idx]
    local waited = now - switchedAt
    if a and waited < SETTLE then return end
    if InCombatLockdown() and waited < COMBAT_STEP then return end
    local advance = false
    if a then
        if trackerBlocked() then
            blocked = blocked + 1
            status = "another tracked target is in the way"
            if waited > TIMEOUT then advance = true end
        else
            local d = readDistance()
            if d and (lastD == nil or math.abs(d - lastD) > 0.05) then
                readings[idx] = { d = d, at = now }
                lastD = d
                advance = true
            elseif waited > TIMEOUT then
                readings[idx] = nil
                advance = true
            end
        end
    else
        advance = true
    end
    if not advance then return end
    -- A pin that never answers still counts toward the full round: otherwise one silent pin keeps the fit
    -- running (and the arrow wobbling) forever while you stand still.
    if not moving then stillReads = stillReads + 1 end
    -- Standing still without a fix yet (the map was just opened): one fit after a full round, not a fit per pin.
    if moving or stillReads >= #ANCHORS then refit(now, moving) end
    idx = idx % #ANCHORS + 1
    switchedAt = now
    pcall(C_SuperTrack.SetSuperTrackedMapPin, Enum.SuperTrackingMapPinType.TaxiNode, ANCHORS[idx][1])
end))

-- hintX, hintY: a first guess (centre of the dungeon) keeps the fit on the right side of the mirror solution.
function Loc.Start(hintX, hintY)
    if running then return true end
    if not available() then
        status = "tracker API missing"
        return false
    end
    hint = hintX and hintY and { hintX, hintY, 50 } or nil
    running = true
    readings, fix, lastD, idx = {}, nil, nil, 0
    stillReads, pausedAt, stoppedAt = 0, nil, nil
    velX, velY, rejects = 0, 0, 0
    wipe(history)
    status = "locating..."
    keepTracking()
    driver:Show()
    return true
end

function Loc.Stop()
    if not running then return end
    running = false
    driver:Hide()
    giveBack()
    readings, fix = {}, nil
    stillReads, pausedAt, stoppedAt = 0, nil, nil
    velX, velY, rejects = 0, 0, 0
    wipe(history)
    status = ""
end

function Loc.IsRunning()
    return running
end

-- x, y, z (world yards, the instance's own space), fit residual; nil when there is no fresh fix.
-- While walking, the fix is carried forward along your movement up to now, so the arrow does not lag behind.
function Loc.Get()
    if not (running and fix) then return nil end
    local age = GetTime() - fix.time
    if age > KEEP then return nil end
    local ahead = math.min(age, MAX_AHEAD)
    return fix.x + velX * ahead, fix.y + velY * ahead, fix.z, fix.miss
end

-- Walking velocity in world yards per second (0, 0 when standing still or not known yet).
function Loc.Velocity()
    if not running then return 0, 0 end
    return velX, velY
end

function Loc.Status()
    return status
end

-- Never leave the player's own tracking target replaced.
local guard = CreateFrame("Frame")
guard:RegisterEvent("PLAYER_LOGOUT")
guard:RegisterEvent("PLAYER_LEAVING_WORLD")
guard:SetScript("OnEvent", function()
    if running then Loc.Stop() end
end)
