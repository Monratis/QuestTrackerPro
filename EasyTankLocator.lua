-- Quest Tracker Pro: EasyTank locator - finds where you stand inside an instance without any other addon.
-- The client hides instance coordinates (UnitPosition returns only the instance id), but the game still tells the
-- distance to the super-tracked map pin (C_Navigation.GetDistance), measured in the same coordinate space the
-- instance uses. Pointing the tracker at several flight-master pins whose world coordinates are known, one after
-- another, and reading each distance gives a set of ranges; a least-squares fit of those ranges is your position.
-- The tracker is only borrowed while the EasyTank GPS is open inside an instance: the previous target (pin, quest or
-- waypoint) is restored when it stops.
local _, ns = ...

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
local stillReads = 0      -- readings taken since the player stopped moving
local pausedAt            -- set while standing still with a settled fix: no pin switching then

local function isSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) or false
end

local function isMoving()
    if type(GetUnitSpeed) ~= "function" then return true end
    local ok, speed = pcall(GetUnitSpeed, "player")
    if not ok or isSecret(speed) or type(speed) ~= "number" then return true end
    if speed > 0 then return true end
    if type(IsFalling) == "function" then
        local okF, falling = pcall(IsFalling)
        if okF and not isSecret(falling) and falling then return true end
    end
    return false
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

-- Least squares for (x, y, z) from ranges: points = { { px, py, pz, range }, ... }. Damped Gauss-Newton.
local function solve(points, x, y, z)
    local function cost(cx, cy, cz)
        local sum = 0
        for _, p in ipairs(points) do
            local e = math.sqrt((cx - p[1]) ^ 2 + (cy - p[2]) ^ 2 + (cz - p[3]) ^ 2) - p[4]
            sum = sum + e * e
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
            local gx, gy, gz = dx / len, dy / len, dz / len
            local e = len - p[4]
            a11, a12, a13 = a11 + gx * gx, a12 + gx * gy, a13 + gx * gz
            a22, a23, a33 = a22 + gy * gy, a23 + gy * gz, a33 + gz * gz
            b1, b2, b3 = b1 + gx * e, b2 + gy * e, b3 + gz * e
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
    return x, y, z, math.sqrt(best / #points)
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

local function refit(now)
    local points, n = {}, 0
    for i, r in pairs(readings) do
        if now - r.at <= KEEP then
            local a = ANCHORS[i]
            points[#points + 1] = { a[2], a[3], a[4], r.d }
            n = n + 1
        end
    end
    if n < MIN_USED then
        status = ("locating... %d/%d"):format(n, MIN_USED)
        if fix and now - fix.time > KEEP then fix = nil end
        return
    end
    local sx, sy, sz = 0, 0, 50
    if fix then
        sx, sy, sz = fix.x, fix.y, fix.z
    elseif hint then
        sx, sy, sz = hint[1], hint[2], hint[3]
    end
    local x, y, z, miss = solve(points, sx, sy, sz)
    if x and miss <= MAX_MISS then
        fix = { x = x, y = y, z = z, miss = miss, time = now, n = n }
        status = ""
    else
        status = x and ("poor fit (%.0f yd)"):format(miss) or "fit failed"
        if fix and now - fix.time > KEEP then fix = nil end
    end
end

driver:SetScript("OnUpdate", function()
    if not running then return end
    local now = GetTime()
    -- Standing still: once a full round of readings was taken after stopping, the fix cannot change, so stop
    -- switching pins and keep the fix and readings fresh until the player moves again.
    if isMoving() then
        stillReads = 0
        if pausedAt then
            pausedAt = nil
            switchedAt = now
        end
    elseif fix and stillReads >= #ANCHORS then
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
                stillReads = stillReads + 1
            elseif waited > TIMEOUT then
                readings[idx] = nil
                advance = true
            end
        end
    else
        advance = true
    end
    if not advance then return end
    refit(now)
    idx = idx % #ANCHORS + 1
    switchedAt = now
    pcall(C_SuperTrack.SetSuperTrackedMapPin, Enum.SuperTrackingMapPinType.TaxiNode, ANCHORS[idx][1])
end)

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
    stillReads, pausedAt = 0, nil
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
    stillReads, pausedAt = 0, nil
    status = ""
end

function Loc.IsRunning()
    return running
end

-- x, y, z (world yards, the instance's own space), fit residual; nil when there is no fresh fix.
function Loc.Get()
    if not (running and fix) then return nil end
    if GetTime() - fix.time > KEEP then return nil end
    return fix.x, fix.y, fix.z, fix.miss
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
