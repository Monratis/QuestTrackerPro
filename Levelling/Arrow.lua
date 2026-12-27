-- Quest Tracker Pro: a waypoint arrow along real paths.
--
-- Arrow.Set(map, x, y, title) points the way to a place on a zone map: along our walking graph (Walk.Path - round
-- mountains, through tunnels, the tram, lifts), to the dock first when a ship or zeppelin is the quicker or the only
-- way (Walk.SecondsMany's plan). Under the arrow: what it points at, the yards and the minutes left.
--
-- With no waypoint of the player's, it follows the route through the quests here (Route.Next, arrowRoute): the
-- quest to take on the way, the objective, the turn-in, one after the other - the tracker's order. Each tracker
-- redraw asks again (Arrow.Follow, once per redraw, a few table reads); a new path only when the next place changes.
-- A waypoint the player sets comes first; once reached or cleared, the route again. Right-click skips the step shown
-- until the route moves on.
--
-- Cost: nothing while no waypoint is set. With one: a 0.2 s tick (the player's place, the next point of the path)
-- and, while the arrow shows, one turn of its texture a frame. A new path only when the player leaves the old one
-- (over OFF_PATH yards from it, at most once every STRAYED seconds) or changes continent; worked out over frames
-- by Nav.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end

local A = {}
ns.Arrow = A

local L = ns.L

local TICK = 0.2
local NEAR = 18        -- yards: a path point this close is passed
local TURN = 8         -- yards: a turn not yet gone past is passed this close (nearer corners are not cut)
local ARRIVE = 10      -- yards from the goal: there
local CFG = {
    offPath = 45,        -- yards from the path's leg: a new path (smaller values repath around mobs/nodes)
    probe = 12,          -- seconds between looks for a shorter way from where the player is (while walking)
    probeMove = 60,      -- yards walked since the last probe before checking for a shortcut again
    probeMinLeft = 150,  -- yards left to the goal below which probing is skipped
    onPath = 25,         -- yards from the leg being walked within which no shorter way is looked for
    better = 0.85,       -- a way from here this much shorter than what is left of the path followed: taken
    repath = 6,          -- seconds between new paths at most (the next stretch, a ride)
    strayed = 4,         -- seconds: the same once the player is off the path, so the arrow follows without spamming
    strayMove = 20,      -- yards moved since the last path before an off-path state triggers another repath
    look = 120,          -- yards of path looked ahead for a shortcut the player took (the points of a road lie close)
}
local RUN, MOUNT = 7, 11

local sqrt, atan2, floor, min, pi, abs = math.sqrt, math.atan2 or math.atan, math.floor, math.min, math.pi, math.abs
local ART_ARROW = "Interface\\AddOns\\QuestTrackerPro\\Media\\Arrow"
local ART_HERE = "Interface\\AddOns\\QuestTrackerPro\\Media\\ArrowHere"
local GOOD, MID, BAD = { 0.35, 1, 0.45 }, { 1, 0.82, 0.2 }, { 1, 0.35, 0.25 }
local WAITC = { 0.45, 0.75, 1 }
local pulse
local cur              -- the arrow's turn now (nil: set it at once)
local jumpUI           -- clickable icon for Hearthstone / teleports (built below)
local skipCurrent      -- forward declaration: right-click skips the current route step

local target           -- { map, mx, my, cont, x, y, title }
local goal             -- where the path goes now: the target, or the dock of the first ride
local ride             -- the first ride when the way starts with one: { from, to, sec }
local path, idx, rest  -- world points, the point aimed at, rest[i] = yards from point i to the end
local token = 0        -- the path asked for last (older answers are dropped)
local last = { path = -1e9, probe = -1e9 }
local lastCont
local px, py           -- the player, last tick
local liveT, livePos, fx, fy = 0, {}, nil, nil -- the arrow's own fresh look at the player (OnUpdate)
local aimX, aimY       -- where the arrow points (the way's merge point ahead, see lead), nil: the point aimed at
local moving = false   -- the player moved since the last tick
local frame, tex, line1, line2, ticker
local pos = {}
local done             -- GetTime() of arriving, the arrow goes a moment later
local pending          -- the way is still being worked out
local atDock           -- at the dock of the first ride, waiting or riding
local inFlight         -- a path is being worked out (the straight line stands meanwhile: no new path off it)
local DOCK = 50        -- yards from a dock: there (ships stop off the pier)
local THERE = 40       -- yards from a route step: there (an objective's spot is the middle of where it is done)
local inside           -- the player is among the mobs of the step's objective (Route.Inside): there, no trail
local skips = {}       -- the keys of the route steps the player skipped ({ [key] = true }), while the route has them
local chosen           -- the quest the player picked in the game (the arrow goes to it first)
local onPick           -- the arrow leads to that quest now (not to the body or the repairer, which come first)
local lastST           -- the game's chosen quest as last seen (an event that does not change it is no pick)
local stOurs = true    -- the game's chosen quest is the arrow's to set (not a pick of the player's it must keep)
local follow           -- forward declaration: the route's next step
local pinned           -- the key of a route step the player clicked in the panel (the arrow goes there first)
local attached         -- the panel the arrow sits in (ArrowPanel.lua), nil: floating
local listeners = {}   -- fn() called a moment after the arrow's state changed (A.OnState)
local notifyAsked

-- The arrow's state changed (a target set or gone, shown or hidden, a new title): the listeners hear it once, a
-- moment later (a Clear and a new step in one go are one change, never a flicker).
local function notify()
    if notifyAsked or #listeners == 0 then return end
    notifyAsked = true
    C_Timer.After(0, function()
        notifyAsked = false
        -- (an error in a listener goes to /qb errors, never lost)
        for _, fn in ipairs(listeners) do
            xpcall(fn, function(e)
                if ns.ReportError then ns.ReportError(e, debugstack and debugstack(2, 1000, 0) or nil) end
            end)
        end
    end)
end

-- Shown or hidden, telling the listeners only when that changes.
local function showFrame(on)
    if frame:IsShown() == on then return end
    if on then frame:Show() else frame:Hide() end
    if jumpUI then jumpUI.sync() end
    notify()
end

local function settings()
    return ns.QT and ns.QT.settings and ns.QT.settings() or {}
end

local function dist(ax, ay, bx, by)
    return sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

-- The player's real speed, measured from the place between ticks (a Tauren's run, a speed buff, a mount, a form:
-- whatever it is now), smoothed; the time left is left / this. Kept while standing still; forgotten when the mount
-- changes (the old speed is wrong then). Returns it, nil before the first measure (RUN / MOUNT then). (x, y: now;
-- fromX, fromY: the last tick's place)
local trackSpeed
do
    local measured, at, wasMounted
    trackSpeed = function(x, y, fromX, fromY, now, mounted)
        if mounted ~= wasMounted then measured, wasMounted = nil, mounted end
        if at and fromX and now - at > 0.05 and now - at < 2 then
            local v = dist(x, y, fromX, fromY) / (now - at)
            -- (slower: standing or turning on the spot; faster: a teleport or a loading screen, not running)
            if v >= 2 and v <= 45 then
                measured = measured and measured + (v - measured) * 0.25 or v
            end
        end
        at = now
        return measured
    end
end

-- Yards from (x, y) to the leg a-b.
local function toLeg(x, y, a, b)
    local dx, dy = b.x - a.x, b.y - a.y
    local len = dx * dx + dy * dy
    local t = len > 0 and ((x - a.x) * dx + (y - a.y) * dy) / len or 0
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    return dist(x, y, a.x + t * dx, a.y + t * dy)
end

-- How far the player is from the path near the point aimed at: the nearest of the legs around it (a road's bends lie
-- close together - the leg just passed or the next one may be the one walked along).
local function offPath(x, y)
    local best = math.huge
    for i = math.max(1, idx - 2), min(#path - 1, idx + 1) do
        -- (a tram, lift or tunnel leg is a line through rock or air: near it is not on the way)
        if not path[i].link then
            local d = toLeg(x, y, path[i], path[i + 1])
            if d < best then best = d end
        end
    end
    return best
end

-- A way that follows the player in real time. The path is a polyline; a player who runs beside it (not exactly on it)
-- used to get a line to the next corner and a kink back onto the path. Instead the line meets the path smoothly: from
-- the player to a point on the path `ahead` yards on from where the player's nearest spot on it is - the further off
-- the player, the longer the merge - and then along the path. Moves continuously with the player, never jumps.
local LEAD_MIN, LEAD_MAX, LEAD_K, LEAD_OFF, LEAD_CORNER = 10, 45, 2.5, 60, 0.5
local view, mergePt = {}, { link = false }
local leadCave = false -- the player is in the target's cave (set by the tick)
-- The merge point: returns x, y, first, from - first: the path point it is (a corner, the end, a lift's start), nil
-- when it lies inside a leg (then mergePt holds it); from: the index of the path point the way goes on with. Makes no
-- table and copies nothing.
local function leadPoint(x, y)
    if not (path and idx and x and y) or path.straight then return nil end
    local n = #path
    -- (not back over a lift or tram behind the point aimed at: its two ends lie at one spot on the map)
    local lo = math.max(1, idx - 2)
    for i = idx - 1, lo, -1 do
        if path[i].link then lo = i + 1 break end
    end
    local best, bi, bt = math.huge, nil, 0
    for i = lo, min(n - 1, idx) do
        local a, b = path[i], path[i + 1]
        -- (a cave's legs are rock from the hill above it)
        if not a.link and (leadCave or not b.cave) then
            local dx, dy = b.x - a.x, b.y - a.y
            local len2 = dx * dx + dy * dy
            local t = len2 > 0 and ((x - a.x) * dx + (y - a.y) * dy) / len2 or 0
            if t < 0 then t = 0 elseif t > 1 then t = 1 end
            local d = dist(x, y, a.x + t * dx, a.y + t * dy)
            if d <= best then best, bi, bt = d, i, t end
        end
    end
    if not bi or best > LEAD_OFF then return nil end
    -- (a way shaped by the mesh has corners close together: stairs, doorways - merge near)
    local ahead = math.min(LEAD_MAX, best * LEAD_K)
    ahead = math.max(path[bi].z and 3 or LEAD_MIN, ahead)
    local j = bi
    local at = bt * dist(path[j].x, path[j].y, path[j + 1].x, path[j + 1].y)
    while true do
        local a, b = path[j], path[j + 1]
        local len = dist(a.x, a.y, b.x, b.y)
        if ahead <= len - at and len > 0 then
            local t = (at + ahead) / len
            mergePt.x, mergePt.y = a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t
            return mergePt.x, mergePt.y, nil, j + 1
        end
        ahead = ahead - (len - at)
        at = 0
        j = j + 1
        -- (the end, a lift, a cave to enter: the merge stops there)
        if j >= n or path[j].link or (path[j + 1].cave and not leadCave) then
            return path[j].x, path[j].y, path[j], j + 1
        end
        -- (a sharp corner: never cut, the way is only merged up to it)
        local c, d = path[j - 1], path[j + 1]
        local ux, uy, vx, vy = path[j].x - c.x, path[j].y - c.y, d.x - path[j].x, d.y - path[j].y
        local l1, l2 = sqrt(ux * ux + uy * uy), sqrt(vx * vx + vy * vy)
        if l1 > 0 and l2 > 0 and (ux * vx + uy * vy) < LEAD_CORNER * l1 * l2 then
            return path[j].x, path[j].y, path[j], j + 1
        end
    end
end

-- The same as a polyline { merge point, rest of the path ... } (for Trail.lua), reused between calls.
local function lead(x, y)
    local mx, _, first, from = leadPoint(x, y)
    if not mx then return nil end
    local n = #path
    local old, cnt = #view, 1
    view[1] = first or mergePt
    for k = from, n do
        cnt = cnt + 1
        view[cnt] = path[k]
    end
    for k = cnt + 1, old do view[k] = nil end
    return view
end

-- Whether the leg from this point is a ride (a lift, the tram, a portal). A tunnel drawn along its bends (Nav.Shape)
-- keeps its name but is walked: a point of it missed must not hold the arrow there.
local function ridden(p)
    return p.link and not p.shaped
end

-- Whether point i of the path is behind the player: right at it, or near it and already on along the next leg. (Going by
-- the distance alone would aim past a corner long before it, across the wall or the drop the way goes round. A link's
-- start - a lift, a tram - is taken from NEAR yards: there is no walking along it.)
local function passed(x, y, i, inCave)
    local a, b = path[i], path[i + 1]
    if b.cave and not inCave then return false end
    local d = dist(x, y, a.x, a.y)
    if d >= NEAR then return false end
    -- (a way shaped by the mesh - its points carry a height - has corners close together: stairs, doorways. None is
    -- passed from further than half the leg after it)
    local turn = a.z and math.max(3, math.min(TURN, dist(a.x, a.y, b.x, b.y) / 2)) or TURN
    if d < turn or ridden(a) then return true end
    local bx, by = b.x - a.x, b.y - a.y
    local ux, uy = x - a.x, y - a.y
    if ux * bx + uy * by <= 0 then return false end
    local nextD = toLeg(x, y, a, b)
    local prev = path[i - 1]
    if prev and not ridden(prev) then
        local px1, py1 = a.x - prev.x, a.y - prev.y
        -- (on a road or bend up to 90 deg: once past a and closer to the next leg, move forward instead of flipping back;
        -- on a hairpin corner, wait until actually at a so the arrow does not flip through the wall)
        if px1 * bx + py1 * by >= 0 then
            if nextD < turn or (nextD <= toLeg(x, y, prev, a) and (not a.z or nextD < TURN)) then return true end
        end
        return false
    end
    return nextD < turn
end

-- Advance idx past points behind the player (used both on each tick and when an async path arrives after moving).
local function advance(x, y, inCave)
    if not (path and idx and x and y) then return end
    local n = #path
    if idx >= n then return end
    local best, bestD = idx, dist(x, y, path[idx].x, path[idx].y)
    for j = idx + 1, n do
        -- (a place in a cave is no shortcut from the hill above it)
        if path[j].cave and not inCave then break end
        if j > idx + 1 and (rest[idx] or 0) - (rest[j] or 0) > CFG.look then break end
        -- (nor the far end of a lift from below it)
        if ridden(path[j - 1]) then break end
        local d = dist(x, y, path[j].x, path[j].y)
        -- (a way shaped by the mesh can wind up over itself - a tower's ramp: a point a loop higher lies right above
        -- the player on the map, and is no shortcut. Only where the way between is about straight, it may be one.)
        if d < bestD and j > idx + 1 and path[idx].z and path[j].z
            and (rest[idx] or 0) - (rest[j] or 0) > 2 * dist(path[idx].x, path[idx].y, path[j].x, path[j].y) + 15 then
            d = bestD
        end
        if d < bestD then best, bestD = j, d end
    end
    idx = best
    while idx < n and passed(x, y, idx, inCave) do idx = idx + 1 end
end

-- A way the mesh shaped only the first stretch of (Walk.lua): whether the player is near that stretch's end, so the
-- next one is wanted. d: yards to the point aimed at.
local function pastShaped(d)
    local r = path.refined
    if not r or r >= #path then return false end
    -- (a lift or the tram right there: the next stretch is found after the ride)
    if idx <= r and path[r].link then return false end
    local shaped = rest[1] - rest[r]
    return d + rest[idx] - rest[r] < math.min(150, shaped * 0.4)
end

local function areaName(area)
    local n = area and C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(area)
    return n or "?"
end

---------------------------------------------------------------------------
-- The frame
---------------------------------------------------------------------------
-- What the arrow shows: "arrow" (turning toward the way), "here" (a mark: there, or waiting at the dock),
-- "jump" (the Hearthstone or teleport icon, clickable).
local mode
local function setMode(m, r, g, b)
    if m == mode then
        if m == "here" then tex:SetVertexColor(r, g, b)
        elseif m == "jump" and jumpUI then jumpUI.sync() end
        return
    end
    mode = m
    cur = nil
    if m == "jump" then
        pulse:Stop()
        tex:Hide()
    else
        tex:Show()
        if m == "here" then
            tex:SetTexture(ART_HERE)
            tex:SetRotation(0)
            tex:SetVertexColor(r, g, b)
            pulse:Play()
        else
            pulse:Stop()
            tex:SetTexture(ART_ARROW)
            tex:SetVertexColor(MID[1], MID[2], MID[3]) -- (until it turns: then by the heading)
            tex:SetAlpha(1)
        end
    end
    if jumpUI then jumpUI.sync() end
end

-- The mark of the two "off the tracker / back to it" buttons: a window with a smaller one stepping out of it.
function ns.DockGlyph(button)
    local parts = {}
    local function bar(point, x, y, w, h)
        local t = button:CreateTexture(nil, "ARTWORK")
        t:SetPoint(point, button, "CENTER", x, y)
        t:SetSize(w, h)
        parts[#parts + 1] = t
    end
    bar("BOTTOMLEFT", -5, -5, 8, 1)
    bar("BOTTOMLEFT", -5, -5, 1, 8)
    bar("BOTTOMLEFT", 2, -5, 1, 4)
    bar("BOTTOMLEFT", -5, 2, 4, 1)
    bar("BOTTOMLEFT", 0, 0, 5, 5)
    return function(c, alpha)
        for _, t in ipairs(parts) do t:SetColorTexture(c[1], c[2], c[3], alpha or 1) end
    end
end

-- On the floating arrow, under the mouse: puts it back beside the tracker.
local function dockButton()
    local pin = CreateFrame("Button", nil, frame)
    pin:SetSize(16, 16)
    pin:SetPoint("TOPRIGHT", 4, 2)
    local bg = pin:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0, 0, 0.7)
    local paint = ns.DockGlyph(pin)
    paint({ 0.92, 0.92, 0.92 })
    pin:SetScript("OnEnter", function(self)
        paint({ 1, 0.86, 0.35 })
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(L.ARROW_ATTACH)
        GameTooltip:Show()
    end)
    pin:SetScript("OnLeave", function(self)
        paint({ 0.92, 0.92, 0.92 })
        GameTooltip:Hide()
        if not frame:IsMouseOver() then self:Hide() end
    end)
    pin:SetScript("OnClick", function(self)
        self:Hide()
        GameTooltip:Hide()
        if ns.TrackerShare.C.settingChanged then ns.TrackerShare.C.settingChanged("arrowAttached", true) end
    end)
    pin:Hide()
    return pin
end

-- The arrow and its two lines: on screen and in the settings' picture.
local function dressArrow(f)
    local art = f:CreateTexture(nil, "ARTWORK")
    art:SetAllPoints()
    art:SetTexture(ART_ARROW)
    local font = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
    local title = f:CreateFontString(nil, "OVERLAY")
    title:SetFont(font, 13, "OUTLINE")
    title:SetTextColor(1, 0.86, 0.35)
    title:SetShadowOffset(1, -1)
    title:SetShadowColor(0, 0, 0, 0.8)
    title:SetPoint("TOP", f, "BOTTOM", 0, 2)
    local under = f:CreateFontString(nil, "OVERLAY")
    under:SetFont(font, 11, "OUTLINE")
    under:SetTextColor(0.92, 0.92, 0.92)
    under:SetPoint("TOP", title, "BOTTOM", 0, -3)
    return art, title, under
end

-- A still copy of the floating arrow for the settings. Returns it and the height it takes with its lines.
function ns.ArrowPicture(parent, title, under)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(56, 56)
    local art, line, sub = dressArrow(f)
    art:SetVertexColor(MID[1], MID[2], MID[3])
    line:SetText(title)
    sub:SetText(under)
    return f, 90
end

local build

-- The floating arrow for the Monra edit mode: built on first use, and not there while it sits in a panel.
local function register()
    local M = _G.MonraEditMode
    if not (M and M.RegisterPoint) then return end
    local function db() return _G.QuestTrackerProDB end
    M.RegisterPoint({
        key = "QuestBuddy:arrow", group = "Quest Buddy", label = "Arrow", frame = frame,
        anchor = "TOP",
        get = function() return db() and db().arrowPos end,
        put = function(saved) if db() then db().arrowPos = saved end end,
        set = function(point, x, y)
            if MonraScale then x, y = MonraScale.ToSaved(frame, x, y) end
            if db() then db().arrowPos = { point, x, y } end
        end,
        place = function()
            if attached then return end
            local at = db() and db().arrowPos
            frame:ClearAllPoints()
            if not at then
                return frame:SetPoint("TOP", UIParent, "TOP", 0, -150 / frame:GetScale())
            end
            local x, y = at[2], at[3]
            if MonraScale then x, y = MonraScale.FromSaved(frame, x, y) end
            frame:SetPoint(at[1], UIParent, at[1], x, y)
        end,
        shown = function() return not attached end,
        placed = function() return not attached end,
    })
end

function A.EditFrame()
    build()
    return frame
end

function build()
    if frame then return end
    frame = CreateFrame("Frame", "QuestTrackerProArrow", UIParent)
    if ns.PadWindow then ns.PadWindow(frame, { beside = true, withRoot = true, hint = false,
        secureButton = function() return jumpUI and jumpUI.btn() end }) end
    frame:SetSize(56, 56)
    frame:SetFrameStrata("MEDIUM")
    local db = _G.QuestTrackerProDB
    local p = type(db) == "table" and db.arrowPos
    if p then
        frame:SetPoint(p[1], UIParent, p[1], p[2], p[3])
    else
        frame:SetPoint("TOP", UIParent, "TOP", 0, -150)
    end
    if MonraScale then
        local function place()
            if attached then return end
            local at = type(_G.QuestTrackerProDB) == "table" and _G.QuestTrackerProDB.arrowPos
            frame:ClearAllPoints()
            if not at then
                local k = frame:GetScale()
                return frame:SetPoint("TOP", UIParent, "TOP", 0, -150 / k)
            end
            local x, y = MonraScale.FromSaved(frame, at[2], at[3])
            frame:SetPoint(at[1], UIParent, at[1], x, y)
        end
        MonraScale.Register(frame, { apply = function(scale)
            frame:SetScale(attached and 1 or scale)
            place()
        end })
    end
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(f)
        f:StopMovingOrSizing()
        if attached then return end
        local point, _, _, x, y = f:GetPoint()
        if MonraScale then x, y = MonraScale.ToSaved(f, x, y) end
        if type(_G.QuestTrackerProDB) == "table" then _G.QuestTrackerProDB.arrowPos = { point, x, y } end
    end)
    frame:SetScript("OnMouseUp", function(_, button)
        if button == "RightButton" then skipCurrent() end
    end)
    frame:SetScript("OnShow", function() if jumpUI then jumpUI.sync() end end)
    frame:SetScript("OnHide", function() if jumpUI then jumpUI.sync() end end)
    local pin = dockButton()
    frame:SetScript("OnEnter", function(f)
        pin:SetShown(not attached)
        local side = attached and attached.side
        GameTooltip:SetOwner(f, side == "left" and "ANCHOR_LEFT" or side == "right" and "ANCHOR_RIGHT" or "ANCHOR_BOTTOM")
        GameTooltip:AddLine(target and target.title or L.ARROW_TITLE)
        GameTooltip:AddLine(L.ARROW_HINT, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    frame:SetScript("OnLeave", function()
        GameTooltip:Hide()
        if not pin:IsMouseOver() then pin:Hide() end
    end)
    tex, line1, line2 = dressArrow(frame)
    -- (the "there" mark breathes: one alpha animation, only while it shows)
    pulse = tex:CreateAnimationGroup()
    local a = pulse:CreateAnimation("Alpha")
    a:SetFromAlpha(1)
    a:SetToAlpha(0.45)
    a:SetDuration(0.7)
    a:SetSmoothing("IN_OUT")
    pulse:SetLooping("BOUNCE")
    if jumpUI then jumpUI.initArt() end
    -- Every frame while shown: turn toward the point aimed at, eased (the place comes from the tick); the colour
    -- says how far off the heading is: green ahead, gold to the side, red behind.
    frame:SetScript("OnUpdate", perfed("arrow frame", function(_, dt)
        if mode ~= "arrow" then return end
        local aim = path and path[idx]
        local facing = GetPlayerFacing and GetPlayerFacing()
        if not (aim and px and facing) then return end
        -- (world x north, y west; the angle from north turning west, as the facing; SetRotation turns the same way)
        -- (the player's place and the merge point are read again here, ~20 times a second: the tick's 0.2 s old place
        -- made the arrow lag behind a running player and swing at every corner)
        liveT = liveT + dt
        if liveT >= 0.1 then
            liveT = 0
            local q = ns.QT and ns.QT.playerPos and ns.QT.playerPos(livePos)
            if q and q.cont == lastCont and q.wx then
                fx, fy = q.wx, q.wy
                aimX, aimY = leadPoint(fx, fy)
            end
        end
        local ox, oy = fx or px, fy or py
        local tx, ty = aimX or aim.x, aimY or aim.y
        -- (right on the aim: its direction is noise, the arrow keeps its turn)
        if (tx - ox) ^ 2 + (ty - oy) ^ 2 < 1 then return end
        local want = atan2(ty - oy, tx - ox) - facing
        local diff = cur and (want - cur + pi) % (2 * pi) - pi or 1
        if diff > 0.002 or diff < -0.002 then
            cur = cur and cur + diff * min(1, dt * 10) or want
            cur = (cur + pi) % (2 * pi) - pi
            tex:SetRotation(cur)
            local off = abs((cur + pi) % (2 * pi) - pi) / pi -- 0 ahead .. 1 behind
            local r, g, b
            if off < 0.5 then
                local t = off * 2
                r, g, b = GOOD[1] + (MID[1] - GOOD[1]) * t, GOOD[2] + (MID[2] - GOOD[2]) * t, GOOD[3] + (MID[3] - GOOD[3]) * t
            else
                local t = (off - 0.5) * 2
                r, g, b = MID[1] + (BAD[1] - MID[1]) * t, MID[2] + (BAD[2] - MID[2]) * t, MID[3] + (BAD[3] - MID[3]) * t
            end
            tex:SetVertexColor(r, g, b)
        end
    end))
    register()
end

---------------------------------------------------------------------------
-- The path
---------------------------------------------------------------------------
local playerCave -- the cave the player is in (looked up as the arrow updates)

local function usePath(pts)
    if ns.Nav and ns.Nav.Shape then pts = ns.Nav.Shape(lastCont, pts) end
    path, idx, rest = pts, 1, {}
    aimX, aimY, fx, fy = nil, nil, nil, nil
    local n = #pts
    rest[n] = 0
    for i = n - 1, 1, -1 do
        rest[i] = rest[i + 1] + (ridden(pts[i]) and 0 or dist(pts[i].x, pts[i].y, pts[i + 1].x, pts[i + 1].y))
    end
    -- (the first point is where the player stood: aim past it, and skip any points already passed while waiting)
    if n > 1 then
        idx = 2
        if px and py then advance(px, py, target and target.cave and playerCave == target.cave or false) end
    end
end

-- The cave a target is in: its point in one, and for a step done over a wide area most of the step's mobs in it too
-- (mobs round a mine's mouth, with the middle of them over the mine, are outside).
local CAVE_SHARE, CAVE_SAMPLE = 0.5, 60
local function caveOf(Caves, t)
    local c = Caves.At(t.cont, t.x, t.y)
    if not c then return false end
    local areas = t.step and t.step.areas
    if not areas then return c end
    local n, inside = 0, 0
    for _, g in ipairs(areas) do
        local pts = g.pts or {}
        local stepBy = math.max(1, floor(#pts / CAVE_SAMPLE))
        for i = 1, #pts, stepBy do
            local q = pts[i]
            if q.cont == t.cont and q.wx then
                n = n + 1
                if Caves.At(q.cont, q.wx, q.wy) == c then inside = inside + 1 end
            end
        end
    end
    if n > 0 and inside < n * CAVE_SHARE then return false end
    return c
end

-- Where Walk.Path is asked to go: the goal (over a cave, but its mobs mostly outside: no way in through the cave's
-- entrance).
local function wayTo()
    local to = goal
    if goal == target and ns.Caves then
        if target.cave == nil then target.cave = caveOf(ns.Caves, target) end
        if target.cave == false then to = { cont = goal.cont, x = goal.x, y = goal.y, noCave = true } end
    end
    return to
end

local function lengthOf(pts)
    -- (measured as usePath would draw it, to compare with what is left of the way followed)
    if ns.Nav and ns.Nav.Shape then pts = ns.Nav.Shape(lastCont, pts) end
    local n = 0
    for i = 1, #pts - 1 do
        if not ridden(pts[i]) then n = n + dist(pts[i].x, pts[i].y, pts[i + 1].x, pts[i + 1].y) end
    end
    return n
end

-- Now and then, while walking: the way from where the player is now. Taken when clearly shorter than what is left of
-- the one followed (the player took another road, a shortcut): the arrow keeps up with the player, not with where
-- the path was made.
local probing = false

-- Still on the way shown: within CFG.onPath yards of the leg being walked. A search from here would find the rest of
-- that same way again - also for a straight guess: off its line, it is looked at again.
local function onPath()
    if idx < 2 then return false end
    local a, b = path[idx - 1], path[idx]
    if a.link then return false end
    local dx, dy = b.x - a.x, b.y - a.y
    local len = dx * dx + dy * dy
    local t = len > 0 and ((px - a.x) * dx + (py - a.y) * dy) / len or 0
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    return dist(px, py, a.x + dx * t, a.y + dy * t) <= CFG.onPath
end

local function probe()
    local Walk = ns.Walk
    -- (an answer never came - a search given up: looked again after a while)
    if probing and GetTime() - last.probe < CFG.probe * 2 then return end
    if inFlight or (UnitAffectingCombat and UnitAffectingCombat("player")) then return end
    if not (Walk and Walk.Path and target and goal and path and px) or goal.cont ~= lastCont then return end
    if last.pbx and dist(px, py, last.pbx, last.pby) < CFG.probeMove then return end
    local leftNow = dist(px, py, path[idx].x, path[idx].y) + (rest[idx] or 0)
    if leftNow < CFG.probeMinLeft or onPath() then return end
    local my = token
    probing, last.probe, last.pbx, last.pby = true, GetTime(), px, py
    Walk.Path({ cont = lastCont, x = px, y = py }, wayTo(), function(pts)
        probing = false
        if my ~= token or not (pts and #pts >= 2 and path) then return end
        local left = dist(px, py, path[idx].x, path[idx].y) + (rest[idx] or 0)
        -- (a straight guess is always the shortest: never over a real way)
        if (path.straight or not pts.straight) and lengthOf(pts) < CFG.better * left then
            usePath(pts)
            last.path, last.px, last.py = GetTime(), px, py
        end
    end, function() return my == token end, nil, true) -- (nobody waits: the background's share of a frame)
end

-- The way starts with the Hearthstone or a teleport (Walk's plan): no walking path, the arrow says which. The
-- Hearthstone's hour only for a step with hand-ins worth it.
local jump -- { way, cont, x, y }: the way to use and where the player stood when told
local JUMPED = 200 -- yards: moved this far from there, the way is looked at again
local function worthLong()
    -- (another continent: a hearthstone or a gadget to there is always worth it)
    if target and lastCont and target.cont ~= lastCont then return true end
    local st = target and target.step
    -- (with a route: the stop it planned the Hearthstone for; else any step with two hand-ins)
    if st and st.quests and ns.Route then return st.hearth == true end
    return st ~= nil and st.turnins ~= nil and (st.handIns or #st.turnins) >= 2
end

local repath
local timing -- the last way asked for: { at, early, done, found, searches }, seconds (at: from the click, when picked)
local function plan()
    repath(true)
end

-- The step to the quest the player picked: the plan's stop for it, else straight to where it is (another
-- continent, a dungeon).
local function pickStep(q)
    local Route = ns.Route
    local nx = Route and Route.StopFor and Route.StopFor(q)
    if nx or not (Route and Route.PickStep) then return nx end
    local me = ns.QT and ns.QT.playerPos and ns.QT.playerPos({})
    return Route.PickStep(q, me and me.cont or lastCont)
end

-- A new way from the player: to the dock first when the way starts with a ride, else straight to the target.
-- fromPlan: more of the travel times came in; a new path only when the way now starts elsewhere.
function repath(fromPlan)
    if not (target and px) then return end
    local here = { cont = lastCont, x = px, y = py }
    local Walk = ns.Walk
    local newGoal, newRide = target, nil
    pending = false
    local newJump
    local ghost = target.key == "corpse" -- (a ghost walks: no flight, teleport or flight path to learn)
    if Walk and Walk.SecondsMany and not ghost then
        local out, plans = Walk.SecondsMany(here, { target }, plan, worthLong(), true)
        local rides = plans and plans[1]
        if rides and rides[1] and rides[1].teleport then
            newJump = { way = rides[1].teleport, cont = here.cont, x = here.x, y = here.y }
        elseif rides and rides[1] then
            newRide = rides[1]
            newGoal = newRide.from
        elseif out[1] == nil and target.cont ~= here.cont then
            pending = true -- (plan() comes back when it is known)
        end
    end
    -- A flight path still to learn close to the way: there first, then on.
    local QT = ns.QT
    if not ghost and not newJump and newGoal.cont == here.cont and QT and QT.flightDetour then
        local fm = QT.flightDetour(here.cont, px, py, newGoal.x, newGoal.y)
        if fm then newGoal, newRide = fm, nil end
    end
    local same = (newJump and newJump.way.key) == (jump and jump.way.key)
    local hadJump = jump ~= nil
    jump = newJump
    if jump then
        goal, ride, atDock, path, inFlight = target, nil, false, nil, false
        last.path, last.px, last.py = GetTime(), px, py
        token = token + 1
        if not same then notify() end
        return
    end
    if hadJump then notify() end
    local sameGoal = goal and newGoal and goal.cont == newGoal.cont
        and abs(goal.x - newGoal.x) < 1 and abs(goal.y - newGoal.y) < 1
    if fromPlan and same and sameGoal and path then return end
    local wasAtDock = sameGoal and newRide and atDock or false
    goal, ride, atDock = newGoal, newRide, wasAtDock
    inFlight = false
    last.path, last.px, last.py = GetTime(), px, py
    last.pbx, last.pby = px, py
    token = token + 1
    local my = token
    if pending or goal.cont ~= here.cont then
        path = nil
        return
    end
    -- (meanwhile the straight line, so the arrow points somewhere at once - for a new goal only: a way to the same
    -- goal is kept until the new one comes, so the arrow and the trail do not jump)
    if not (path and sameGoal) then usePath({ { x = px, y = py }, { x = goal.x, y = goal.y }, straight = true }) end
    if Walk and Walk.Path then
        inFlight = true
        -- (how long the way took, for "/qb way time")
        local took = timing
        if not (took and took.picked and GetTime() - took.at < 60 and (fromPlan or not took.done)) then
            took = { at = GetTime(), searches = 0 }
            timing = took
        end
        took.searches = took.searches + 1
        Walk.Path(here, wayTo(), function(pts)
            if my ~= token then return end
            inFlight = false
            took.done, took.found = GetTime() - took.at, pts and #pts or 0
            if pts and #pts >= 2 then usePath(pts) end
        end, function() return my == token end, function(pts)
            if my ~= token or #pts < 2 then return end
            took.early = took.early or GetTime() - took.at
            -- (over the straight placeholder only: a shaped way to the same goal stays until the new one comes)
            if not path or path.straight then usePath(pts) end
        end)
    end
end
if ns.Measured then repath = ns.Measured("arrow repath", repath) end

---------------------------------------------------------------------------
-- The tick
---------------------------------------------------------------------------
local function minutes(sec)
    if sec < 60 then return "<1 min" end
    return floor(sec / 60 + 0.5) .. " min"
end

local etaLeft, etaSec
local function tick()
    etaLeft, etaSec = nil, nil
    if not target then return end
    -- (in an instance or on a taxi: hidden, and the place is not even read)
    if (IsInInstance and IsInInstance()) or (UnitOnTaxi and UnitOnTaxi("player")) then
        showFrame(false)
        return
    end
    local QT = ns.QT
    local p = QT and QT.playerPos and QT.playerPos(pos)
    if not (p and p.cont and p.wx) then
        showFrame(false)
        return
    end
    showFrame(true)
    -- (moving: the player's own place against the last tick - GetUnitSpeed may answer a secret value, which an
    -- addon cannot compare)
    moving = px ~= nil and (p.wx - px) ^ 2 + (p.wy - py) ^ 2 > 0.25
    local measured = trackSpeed(p.wx, p.wy, px, py, GetTime(), (IsMounted and IsMounted()) and true or false)
    px, py = p.wx, p.wy
    -- A target inside a cave (Caves.lua): reached through its entrance (Walk.Path goes there first). Standing on the
    -- hill above it is not there; inside the cave the walls make the path's legs meaningless (no new path). (Before
    -- any new path: Walk.Path asks whether the player is in a cave.)
    local Caves = ns.Caves
    playerCave = nil
    if Caves and Caves.Track then
        if target.cave == nil then target.cave = caveOf(Caves, target) end
        Caves.Track(p.cont, px, py)
        playerCave = Caves.PlayerIn(p.cont, px, py)
    end
    if done then
        if GetTime() - done > 3 then
            A.Clear()
            follow()
        end
        return
    end
    if p.cont ~= lastCont then
        lastCont = p.cont
        repath()
    end
    -- (a step's objective done over a wide area: anywhere among its mobs is there, not only its middle - and walking
    -- about among them is no leaving the path)
    local Route = ns.Route
    inside = target.auto and (goal == nil or goal == target) and target.step and target.step.areas
        and target.cont == p.cont and Route and Route.Inside and Route.Inside(target.step, p.cont, px, py) or false
    local inCave = false
    if target.cave then
        inCave = playerCave == target.cave
        if not inCave then inside = false end
    end
    if goal and goal.flight and QT.flightLearned and QT.flightLearned(goal.npc) then repath() end
    if jump then
        if p.cont ~= jump.cont or dist(px, py, jump.x, jump.y) > JUMPED or GetTime() - last.path > 5 then
            -- (there, walked off, or on cooldown now: asked again)
            repath()
        end
        if jump then
            setMode("jump")
            local w = jump.way
            line1:SetText(w.spell and L.ARROW_JUMP:format(w.spell) or L.ARROW_HEARTH:format(w.place))
            line2:SetText(target.title or "")
            if jumpUI then
                jumpUI.sync()
                jumpUI.checkLayout()
            end
            return
        end
    end
    if not path then
        setMode("arrow")
        tex:SetAlpha(0.3)
        line1:SetText(target.title or L.ARROW_TITLE)
        line2:SetText(pending and "..." or L.ARROW_NO_WAY)
        if jumpUI then jumpUI.checkLayout() end
        return
    end
    if mode == "arrow" then tex:SetAlpha(1) end
    -- Passed points; a shortcut the player took (a later point nearer than the one aimed at).
    local n = #path
    advance(px, py, inCave)
    local aim = path[idx]
    local d = dist(px, py, aim.x, aim.y)
    leadCave = inCave
    fx, fy = px, py
    aimX, aimY = leadPoint(px, py)
    local back = path[idx - 1]
    if ride and not atDock and dist(px, py, ride.from.x, ride.from.y) < DOCK then atDock = true end
    if atDock and ride then
        -- (waiting at the dock or on board: a new way once off at the other end, or walking off on foot - away
        -- from the dock and off the sea lane, so walking on deck does not count)
        local there = dist(px, py, ride.to.x, ride.to.y) < 150
        local left = dist(px, py, ride.from.x, ride.from.y) > 400 and toLeg(px, py, ride.from, ride.to) > 300
            and moving
        -- (a flight's line runs over land: walking away from the flight master is not taking it)
        if ride.fly then left = moving and dist(px, py, ride.from.x, ride.from.y) > 120 end
        if (there or left) and GetTime() - last.path > CFG.repath then
            repath()
            return
        end
    elseif not inside and not playerCave and not inFlight and not ride and pastShaped(d)
        and GetTime() - last.path > CFG.repath then
        -- (near the end of the stretch the mesh shaped: the next one)
        repath()
        return
    elseif not inside and not playerCave and not inFlight and not (UnitOnTaxi and UnitOnTaxi("player")) and back and not back.link
        and (last.px == nil or dist(px, py, last.px, last.py) > CFG.strayMove)
        and offPath(px, py) > CFG.offPath and GetTime() - last.path > CFG.strayed then
        -- Off the path while moving: a new one (not while standing still in combat or too often).
        repath()
        return
    elseif not inside and not playerCave and not inFlight and not ride and back and not back.link
        and GetTime() - last.probe > CFG.probe and moving
        and not (UnitOnTaxi and UnitOnTaxi("player")) then
        probe()
    end
    local left = d + (rest[idx] or 0)
    local speed = measured or ((IsMounted and IsMounted()) and MOUNT or RUN)
    -- (a lift, tram or tunnel still ahead on the path: below a mesa, under the target, is not there)
    local linkAhead = false
    for j = math.max(1, idx - 1), n - 1 do
        if path[j].link then
            linkAhead = true
            break
        end
    end
    if target.auto and goal == target and not linkAhead
        and (inside or (dist(px, py, target.x, target.y) < THERE and (not target.cave or inCave))) then
        -- (a route step: it stays until the route moves on - the quest done, taken or handed in)
        setMode("here", GOOD[1], GOOD[2], GOOD[3])
        line1:SetText(target.title or "")
        -- (a quest giver or the one to hand in to: who to talk to - the mark over their head shows which)
        -- (among the mobs of a step that also has a turn-in: the objective first, the NPC once at their place)
        local _, _, who = A.Wanted()
        if target.step and target.step.kind == "obj" and inside and dist(px, py, target.x, target.y) >= THERE then
            who = nil
        end
        line2:SetText(who and L.ARROW_TALK:format(who) or L.ARROW_HERE)
        if jumpUI then jumpUI.checkLayout() end
        return
    end
    if goal.flight and dist(px, py, goal.x, goal.y) < ARRIVE then
        setMode("here", GOOD[1], GOOD[2], GOOD[3])
        line1:SetText(L.ARROW_FLIGHT:format(goal.flight))
        line2:SetText(L.ARROW_TALK:format(goal.flight))
        if jumpUI then jumpUI.checkLayout() end
        return
    end
    if atDock or (idx == n and d < ARRIVE and (not target.cave or inCave)) then
        if goal == target then
            done = GetTime()
            setMode("here", GOOD[1], GOOD[2], GOOD[3])
            line1:SetText(L.ARROW_ARRIVED)
            line2:SetText(target.title or "")
            if settings().arrowSound then PlaySound(SOUNDKIT and SOUNDKIT.UI_MAP_WAYPOINT_SUPER_TRACK_ON or 170270) end
            if jumpUI then jumpUI.checkLayout() end
            return
        end
        -- (at the dock: wait for the ship; a portal: step in)
        atDock = true
        setMode("here", WAITC[1], WAITC[2], WAITC[3])
        if ride and ride.fly then
            line1:SetText(L.ARROW_FLY:format(ride.fly))
            line2:SetText(L.ARROW_FLY_TALK)
            if jumpUI then jumpUI.checkLayout() end
            return
        end
        local to = areaName(ride and ride.to.area)
        line1:SetText((ride and ride.from.portal and L.ARROW_PORTAL or L.ARROW_WAIT):format(to))
        line2:SetText(target.title or "")
        if jumpUI then jumpUI.checkLayout() end
        return
    end
    setMode("arrow")
    if back and back.link then
        line1:SetText(L.ARROW_VIA:format(back.link))
    elseif target.cave and not inCave and goal == target then
        line1:SetText((target.cave.open and L.ARROW_LIFT or L.ARROW_CAVE):format(target.title or L.ARROW_TITLE))
    elseif goal.flight then
        line1:SetText(L.ARROW_FLIGHT:format(goal.flight))
    elseif ride and ride.fly then
        line1:SetText(L.ARROW_FLY:format(ride.fly))
    elseif ride then
        line1:SetText(L.ARROW_RIDE:format(areaName(ride.from.area), areaName(ride.to.area)))
    else
        line1:SetText(target.title or L.ARROW_TITLE)
    end
    etaLeft, etaSec = left, left / speed
    line2:SetText(("%d yd  \194\183  %s"):format(floor(left), minutes(etaSec)))
    if jumpUI then jumpUI.checkLayout() end
end

---------------------------------------------------------------------------
-- API
---------------------------------------------------------------------------
-- A waypoint at (x, y) percent of zone map `map`. Returns false when the arrow is off or the map has no world place.
local measuredTick = ns.Measured and ns.Measured("arrow", tick) or tick

-- The player left the arrow to GearQuest while it guides to an item, and it is guiding now.
local function gearGuiding()
    local CF = ns.Conflicts
    if not (CF and CF.Yields and CF.Yields("gearGuideArrow")) then return false end
    local gq = _G.GearQuest
    local ok, guiding = pcall(function()
        return gq.Guide:GuidedId() ~= nil and not gq.Guide:IsSuppressed()
    end)
    return ok and guiding and true or false
end

-- step: the route's step (before the first tick: whether it is done in a cave reads the step's mobs).
local function set(map, x, y, title, key, step)
    -- (the way back to the body is shown whoever guides)
    if settings().waypointArrow == false or (key ~= "corpse" and gearGuiding()) then
        A.Clear()
        return false
    end
    local QT = ns.QT
    local cont, wx, wy
    if QT and QT.toWorld then cont, wx, wy = QT.toWorld(map, x, y) end
    if not (cont and wx) then return false end
    build()
    target = { map = map, mx = x, my = y, cont = cont, x = wx, y = wy, title = title, auto = key ~= nil, key = key,
        step = step }
    path, goal, ride, done, lastCont, inside, jump = nil, nil, nil, nil, nil, false, nil
    last.px, last.py, last.pbx, last.pby = nil, nil, nil, nil
    setMode("arrow")
    tex:SetAlpha(1)
    token = token + 1
    if not ticker then ticker = C_Timer.NewTicker(TICK, measuredTick) end
    tick()
    notify()
    return true
end

-- How far quest q has got: its finished objectives (only objective oi when given; 100 once complete); nil when it is
-- not in the log; false when its objectives cannot be read now (a loading screen, data not in yet: no news).
local function progress(q, oi)
    local Q = C_QuestLog
    if not (Q and q) then return nil end
    local QT = ns.QT
    if QT and QT.onQuest and not QT.onQuest(q) then return nil end
    if Q.IsComplete and Q.IsComplete(q) then return 100 end
    local objs = Q.GetQuestObjectives and Q.GetQuestObjectives(q)
    if type(objs) ~= "table" or not objs[1] then return false end
    if oi then
        local o = objs[oi]
        if not o then return false end
        return o.finished and 1 or 0
    end
    local n = 0
    for _, o in ipairs(objs) do
        if o.finished then n = n + 1 end
    end
    return n
end

-- Whether a quest waypoint has served: the quest gone, or further on than when it was set (never on a read that
-- tells nothing, nor on a count that fell back).
local function served(t)
    local now = progress(t.forQuest, t.forObjective)
    if now == nil then return true end
    if now == false then return false end
    if t.progress == false or t.progress == nil then
        t.progress = now
        return false
    end
    return now > t.progress
end

-- forQuest: the quest the waypoint is for (a click on its objective, its mobs, its turn-in), objective: its index
-- in the log when the waypoint is for one objective. Once that moves on - the objective finished, the quest complete,
-- handed in or dropped - the waypoint has served and the route leads again.
function A.Set(map, x, y, title, forQuest, objective)
    local ok = set(map, x, y, title)
    if ok and forQuest then
        target.forQuest, target.forObjective = forQuest, objective
        target.progress = progress(forQuest, objective)
    end
    return ok
end

function A.Clear()
    target, path, goal, ride, done, lastCont, inside, jump = nil, nil, nil, nil, nil, nil, false, nil
    token = token + 1
    if ticker then ticker:Cancel() end
    ticker = nil
    if frame then
        setMode("arrow")
        frame:Hide()
    end
    if jumpUI then jumpUI.sync() end
    notify()
end

function A.Active()
    return target ~= nil
end

-- The NPCs the step is about (a giver to take a quest from, the one to hand quests in to): { [npcID] = true },
-- "take" or "turnin", and the first one's name; nil for other steps. Worked out once per step (QuestProgress.lua's
-- nameplate mark asks it for every plate).
local wantedFor, wanted, wantedKind, wantedName
function A.Wanted()
    local st = target and target.step
    if not st then return nil end
    if wantedFor == st then return wanted, wantedKind, wantedName end
    wantedFor, wanted, wantedKind, wantedName = st, nil, nil, nil
    local QT = ns.QT
    if st.kind == "repair" then
        -- (only the name, for "Talk to": the mark over heads is for quests)
        wantedName = st.label
    elseif st.kind == "take" and st.giverKind == 1 and st.giverId then
        wanted, wantedKind, wantedName = { [st.giverId] = true }, "take", st.label
    elseif (st.kind == "turnin" or st.turnins) and QT and QT.field and QT.db then
        -- (a stop of turn-ins, or objectives with quests handed in at the same place: whom to hand them in to)
        for _, q in ipairs(st.turnins or st.quests or {}) do
            -- (a quest whose objectives are still done here is not ready to hand in: no mark, no "talk to" yet)
            if st.kind == "turnin" or not (st.doing and st.doing[q]) then
                local by = QT.field(QT.db.Quest, q, "finishedBy")
                for _, id in ipairs(type(by) == "table" and by[1] or {}) do
                    wanted = wanted or {}
                    wanted[id] = true
                    wantedKind = "turnin"
                    wantedName = wantedName or QT.field(QT.db.Npc, id, "name")
                end
            end
        end
    end
    return wanted, wantedKind, wantedName
end

-- For Trail.lua: the way shown now - path (world points { x, y, link }: a new table for each new way, never changed),
-- the point aimed at, the target (with .step from the route: kind, quests, giver), the first ride ({ from, to }) and
-- the continent. All read-only.
function A.Path()
    if not (target and frame and frame:IsShown()) or inside then return nil end
    return path, idx, target, ride, lastCont
end

-- The way from (x, y) as a polyline that meets the path smoothly (see lead); { first point, ... } read from 1, or nil
-- (off the path: the path itself from idx). Reused between calls: read at once.
function A.Lead(x, y)
    return lead(x, y)
end

-- "Goal  -  340 yd  -  2 min" for the world map (Trail.lua); nil without a way being walked.
function A.Eta()
    if not (target and etaLeft) then return nil end
    return ("%s  \194\183  %d yd  \194\183  %s"):format(target.title or L.ARROW_TITLE, floor(etaLeft), minutes(etaSec))
end

-- A waypoint set by hand gone, the route leads again; false when there was none.
function A.ClearManual()
    if not (target and not target.auto) then return false end
    A.Clear()
    follow()
    return true
end

-- /qb way [x y [title]]: on the player's map; nothing: clears.
function A.Slash(rest)
    if (rest or ""):match("^%s*time%s*$") then
        local t = timing
        local function sec(v) return v and ("%.1f s"):format(v) or "not yet" end
        ns.say(t and ("Last way%s: rough line after %s, final after %s (%s points, %d searches)"):format(
            t.picked and " (from the click)" or "", sec(t.early), sec(t.done), tostring(t.found or "-"), t.searches)
            or "No way asked for yet")
        if ns.Nav and ns.Nav.Why and target and px and target.cont == lastCont then
            ns.say(ns.Nav.Why(lastCont, px, py, target.x, target.y))
        end
        return
    end
    local x, y, title = (rest or ""):match("^%s*([%d%.]+)[%s,]+([%d%.]+)%s*(.*)$")
    if not x then
        if target and target.auto then
            skips[target.key] = true
            setChosen(nil)
            if pinned == target.key then pinned = nil end
        end
        A.Clear()
        follow()
        return
    end
    local map = C_Map.GetBestMapForUnit("player")
    if not (map and A.Set(map, tonumber(x), tonumber(y), title ~= "" and title or nil)) then
        ns.say(L.ARROW_CANNOT)
    end
end

---------------------------------------------------------------------------
-- Following the route
---------------------------------------------------------------------------
local function questName(id)
    local QT = ns.QT
    return (C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id))
        or (QT and QT.field and QT.db and QT.field(QT.db.Quest, id, "name")) or ("#" .. id)
end

local function namesOf(list)
    local q = list[1]
    local name = q and questName(q) or ""
    if #list > 1 then name = L.ARROW_MORE:format(name, #list - 1) end
    return name
end

local plainTitle
-- (a step shared with the party here says with whom)
local function stepTitle(nx)
    local title = plainTitle(nx)
    return nx.with and L.ARROW_WITH:format(title, nx.with) or title
end

function plainTitle(nx)
    if nx.kind == "repair" then return L.ARROW_REPAIR:format(nx.label or "?") end
    if nx.kind == "take" then return L.ARROW_TAKE:format(namesOf(nx.quests), nx.label or "?") end
    if nx.kind == "turnin" then
        -- (several waiting here or right beside: all of them, before going on)
        local title = (nx.handIns or 0) > 1 and L.ARROW_TURNIN_ALL:format(nx.handIns, namesOf(nx.quests))
            or L.ARROW_TURNIN:format(namesOf(nx.quests))
        -- (what is taken there right after: the route goes on with it)
        if nx.takes then title = L.ARROW_ALSO:format(title, L.ARROW_THEN_TAKE:format(namesOf(nx.takes))) end
        return title
    end
    -- (objectives here, and quests handed in at the same place: both named; a quest done and handed in at the same
    -- place once, with its objective - it becomes a turn-in step of its own once complete)
    local doing, turn, isDo = {}, {}, nx.doing or {}
    for _, q in ipairs(nx.quests) do
        if isDo[q] then doing[#doing + 1] = q end
    end
    for _, q in ipairs(nx.turnins or {}) do
        if not isDo[q] then turn[#turn + 1] = q end
    end
    if #doing == 0 then doing = nx.quests end
    local name = namesOf(doing)
    local title = nx.label and L.ARROW_DO:format(nx.label, name) or name
    if #turn > 0 then title = L.ARROW_ALSO:format(title, L.ARROW_TURNIN:format(namesOf(turn))) end
    if nx.takes then title = L.ARROW_ALSO:format(title, L.ARROW_THEN_TAKE:format(namesOf(nx.takes))) end
    return title
end

-- The route's next step, now (no waypoint of the player's in the way).
local function routeOn()
    local s = settings()
    local CF = ns.Conflicts
    return ns.Route and ns.Route.Next and s.waypointArrow ~= false and s.arrowRoute ~= false and s.routeOrder ~= false
        and not (CF and CF.Yields and CF.Yields("waypointArrow"))
end

-- At the level cap there is no guide: nothing to level for, no quests to gather. The arrow only leads to the quest
-- the player picked in the game (the quest log, the map, the objective tracker), nowhere else.
local function capped()
    if GameRulesUtil and GameRulesUtil.IsPlayerAtEffectiveMaxLevel then
        local ok, atMax = pcall(GameRulesUtil.IsPlayerAtEffectiveMaxLevel)
        if ok and atMax then return true end
    end
    local cap = GetMaxPlayerLevel and GetMaxPlayerLevel() or 60
    return (UnitLevel and UnitLevel("player") or 0) >= math.min(cap, 60)
end

-- The game's chosen quest, while it is open (0 / nil: none).
local function pickedQuest()
    local ST = C_SuperTrack
    local q = ST and ST.GetSuperTrackedQuestID and ST.GetSuperTrackedQuestID()
    local QT = ns.QT
    if q and q ~= 0 and QT and QT.onQuest and QT.onQuest(q) then return q end
    return nil
end

-- A ghost's way back: where the body lies (map, x, y in percent), looked for on the player's map and the ones above
-- it (the body may be on the continent map when the graveyard is in another zone); nil when alive or not known.
local function corpseSpot()
    if not (UnitIsGhost and UnitIsGhost("player")) then return nil end
    local CM = C_Map
    local m = CM and CM.GetBestMapForUnit and CM.GetBestMapForUnit("player")
    local get = C_DeathInfo and C_DeathInfo.GetCorpseMapPosition or GetCorpseMapPosition
    if not (m and get) then return nil end
    for _ = 1, 6 do
        local ok, a, b = pcall(get, m)
        local x, y
        if ok and type(a) == "table" then
            if a.GetXY then x, y = a:GetXY() else x, y = a.x, a.y end
        elseif ok then
            x, y = a, b
        end
        if type(x) == "number" and type(y) == "number" and (x ~= 0 or y ~= 0) then return m, x * 100, y * 100 end
        local info = CM.GetMapInfo and CM.GetMapInfo(m)
        m = info and info.parentMapID
        if not m or m == 0 then return nil end
    end
    return nil
end

-- The player's pick (nil: none). The planner keeps the picked quest in, so it is told of every change.
local function setChosen(q)
    local changed = chosen ~= q
    chosen = q
    if ns.Route and ns.Route.Want then ns.Route.Want(q) end
    if changed and ns.QT_Refresh then ns.QT_Refresh() end
end

-- The quest the player picked in the game (the map, the quest log), for the tracker and the map's list: with the
-- route off, the game's own chosen quest.
function A.Picked()
    if routeOn() then return chosen end
    return pickedQuest()
end

function follow()
    local Route = ns.Route
    onPick = false
    -- (the arrow switched off: gone at once, a waypoint of the player's too)
    if settings().waypointArrow == false then
        if target then A.Clear() end
        return
    end
    -- A ghost: the body first, before any route or waypoint.
    local cm, cx, cy = corpseSpot()
    if cm then
        if not (target and target.key == "corpse") then
            if target then A.Clear() end
            set(cm, cx, cy, L.ARROW_CORPSE, "corpse")
        end
        return
    elseif target and target.key == "corpse" then
        A.Clear()
    end
    if gearGuiding() then
        if target then A.Clear() end
        return
    end
    if target and not target.auto then
        -- (a waypoint for a quest that has moved on since: gone, the route again)
        if not (target.forQuest and served(target)) then return end
        A.Clear()
    end
    -- Broken gear: the repairer, as the body for a ghost - before a waypoint, a pick or the route. (A right-click
    -- skips it.)
    local fix = ns.Repair and ns.Repair.Level() == 2 and Route and Route.Next and Route.Next(false)
    if fix and fix.urgent and not skips[fix.key] then
        if not (target and target.key == fix.key) then
            if target then A.Clear() end
            set(fix.map, fix.x, fix.y, stepTitle(fix), fix.key, fix)
        end
        return
    elseif target and target.step and target.step.urgent then
        A.Clear()
    end
    local QT = ns.QT
    local nx, byPick
    if routeOn() and capped() then
        -- (the level cap: only the quest the player picked, no route, no pickups, no pinned step)
        pinned = nil
        if chosen and not (QT and QT.onQuest and QT.onQuest(chosen)) then setChosen(nil) end
        nx = chosen and pickStep(chosen)
        onPick = nx ~= nil
        if not nx then
            if target then A.Clear() end
            return
        end
    end
    if not nx and routeOn() and pinned then
        -- A step clicked in the panel first, while the route still has it.
        nx = Route.Find(settings().routePickups ~= false, pinned)
        if not nx then pinned = nil end
    end
    if not nx and routeOn() then
        -- The quest the player picked in the game first, while it is open and the plan has a place for it; once it
        -- is done, the game's choice is the arrow's again.
        if chosen and not (QT and QT.onQuest and QT.onQuest(chosen)) then
            setChosen(nil)
            stOurs = true
        end
        if chosen then nx = pickStep(chosen) end
        byPick = nx ~= nil
        onPick = byPick
        if not nx then
            local withPicks = settings().routePickups ~= false
            nx = Route.Next(withPicks, skips)
            -- (a skipped step stays skipped while the route still has it)
            for key in pairs(skips) do
                if not Route.Find(withPicks, key) then skips[key] = nil end
            end
        end
    end
    if not nx then
        if target then A.Clear() end
        return
    end
    local title = stepTitle(nx)
    -- (said under the arrow: it leads there because the player asked)
    if byPick then title = L.ARROW_PICKED:format(title) end
    if target and target.key == nx.key then
        -- (the same place: the path stays; the step's quests may have changed)
        target.step = nx
        if target.title ~= title then
            target.title = title
            notify()
        end
        return
    end
    if not set(nx.map, nx.x, nx.y, title, nx.key, nx) then
        if target then A.Clear() end
        return
    end
    target.step = nx
    -- The step's quest becomes the game's chosen quest too (its marks, the quest log's selection), once per new
    -- step - unless the player picked one in the game: that one is left alone.
    local ST = C_SuperTrack
    -- (the player's pick done and handed in: the choice is the arrow's again)
    if not stOurs and lastST and lastST ~= 0 and QT and QT.onQuest and not QT.onQuest(lastST) then stOurs = true end
    -- (only when asked for in the settings: the game's chosen quest is the player's)
    if settings().arrowTracks and stOurs and ST and ST.SetSuperTrackedQuestID then
        for _, q in ipairs(nx.quests) do
            if QT and QT.onQuest and QT.onQuest(q) then
                local now = ST.GetSuperTrackedQuestID and ST.GetSuperTrackedQuestID()
                lastST = q
                if now ~= q then pcall(ST.SetSuperTrackedQuestID, q) end
                break
            end
        end
    end
end
if ns.Measured then follow = ns.Measured("arrow next step", follow) end

-- Asked by the tracker after each redraw (and by Route.Clear): looked at once, a moment later. now: at once.
local asked
function A.Follow(now)
    if now then
        follow()
        return
    end
    if asked then return end
    asked = true
    C_Timer.After(0, function()
        asked = false
        if ns.Perf and ns.Perf.on() then ns.Perf.run("arrow follow", follow) else follow() end
    end)
end

-- The player drops a pin on the map (the game's own waypoint: Ctrl-click on the world map): the arrow leads there along
-- real paths, as to any waypoint. Our own waypoints set the pin too (Tracker/Waypoint.lua): that echo is left alone.
function A.OnUserWaypoint()
    local M = C_Map
    if not (M and M.HasUserWaypoint and M.GetUserWaypoint and M.HasUserWaypoint()) then return end
    local CF = ns.Conflicts
    if CF and CF.Yields and CF.Yields("waypointArrow") then return end
    local ok, pt = pcall(M.GetUserWaypoint)
    local pos = ok and pt and pt.position
    if not (pos and pt.uiMapID and pos.x and pos.y) then return end
    local x, y = pos.x * 100, pos.y * 100
    if target and not target.auto and target.map == pt.uiMapID and math.abs(target.mx - x) < 0.05
        and math.abs(target.my - y) < 0.05 then
        return
    end
    A.Set(pt.uiMapID, x, y)
end

-- A guard (or any NPC) points the way to a trainer, a vendor...: the game puts a flag on the map (a gossip POI of the
-- map the player is on). The arrow leads there as to a waypoint of the player's, which comes first.
function A.OnGossipPoi()
    local G, M = C_GossipInfo, C_Map
    if not (G and G.GetPoiForUiMapID and G.GetPoiInfo and M and M.GetBestMapForUnit) then return end
    if settings().waypointArrow == false then return end
    local CF = ns.Conflicts
    if CF and CF.Yields and CF.Yields("waypointArrow") then return end
    local map = M.GetBestMapForUnit("player")
    for _ = 1, 6 do
        if not map or map == 0 then return end
        local ok, id = pcall(G.GetPoiForUiMapID, map)
        if ok and id then
            local ok2, info = pcall(G.GetPoiInfo, map, id)
            local pos = ok2 and info and info.position
            local x, y
            if pos then
                if pos.GetXY then x, y = pos:GetXY() else x, y = pos.x, pos.y end
            end
            if type(x) == "number" and type(y) == "number" then
                x, y = x * 100, y * 100
                if target and not target.auto and target.map == map and math.abs(target.mx - x) < 0.05
                    and math.abs(target.my - y) < 0.05 then
                    return
                end
                A.Set(map, x, y, info.name)
                return
            end
        end
        local mi = M.GetMapInfo and M.GetMapInfo(map)
        map = mi and mi.parentMapID
    end
end

-- The player picks a quest in the game (the quest log, the map, the objective tracker): the arrow goes to it at once;
-- once it is done, back to the route. The newest choice wins: a pick takes an older waypoint away, a waypoint set
-- later comes before the pick.
if CreateFrame then
    local ev = CreateFrame("Frame")
    ev:RegisterEvent("SUPER_TRACKING_CHANGED")
    ev:RegisterEvent("PLAYER_ENTERING_WORLD")
    ev:RegisterEvent("PLAYER_DEAD")
    ev:RegisterEvent("PLAYER_ALIVE")
    ev:RegisterEvent("PLAYER_UNGHOST")
    pcall(ev.RegisterEvent, ev, "PLAYER_REGEN_DISABLED")
    pcall(ev.RegisterEvent, ev, "PLAYER_REGEN_ENABLED")
    pcall(ev.RegisterEvent, ev, "UNIT_SPELLCAST_SUCCEEDED")
    pcall(ev.RegisterEvent, ev, "USER_WAYPOINT_UPDATED")
    pcall(ev.RegisterEvent, ev, "DYNAMIC_GOSSIP_POI_UPDATED")
    ev:RegisterEvent("PLAYER_LOGIN")
    -- (the game may choose a quest by itself right after taking it, or on a loading screen: no pick of the player's)
    pcall(ev.RegisterEvent, ev, "QUEST_ACCEPTED")
    local accepted, acceptedAt, enteredAt = nil, -10, -10
    local gearHooked, listHooked
    -- A click on a quest in the world map's list (M) only opens its description in the game: it is a pick all
    -- the same. Each row is hooked once, so only a real click counts, never the game redrawing the list.
    local function hookQuestList()
        if listHooked or not (hooksecurefunc and type(_G.QuestLogQuests_Update) == "function") then return end
        listHooked = true
        local rows = setmetatable({}, { __mode = "k" })
        local function clicked(row, button)
            if button ~= "RightButton" and not IsShiftKeyDown() then A.Choose(row.questID) end
        end
        local function hookRows()
            local pool = _G.QuestScrollFrame and _G.QuestScrollFrame.titleFramePool
            if not pool then return end
            for row in pool:EnumerateActive() do
                if not rows[row] then
                    rows[row] = true
                    row:HookScript("OnClick", clicked)
                end
            end
        end
        hooksecurefunc("QuestLogQuests_Update", hookRows)
        hookRows()
    end
    ev:SetScript("OnEvent", perfed("arrow events", function(_, event, unit, second)
        if event == "QUEST_ACCEPTED" then
            -- (classic clients give the log index first, retail the quest)
            accepted, acceptedAt = second or unit, GetTime()
            return
        end
        if event == "PLAYER_ENTERING_WORLD" then
            enteredAt = GetTime()
            -- (the level cap: the quest the game still has chosen from before is the player's pick)
            local tracked = not chosen and capped() and pickedQuest()
            if tracked then setChosen(tracked) end
        end
        if event == "PLAYER_LOGIN" then
            hookQuestList()
            -- GearQuest starting or closing its guide: our arrow steps aside, or comes back.
            local guide = type(_G.GearQuest) == "table" and _G.GearQuest.Guide
            if guide and guide.Apply and not gearHooked and hooksecurefunc then
                gearHooked = true
                hooksecurefunc(guide, "Apply", function() A.Follow() end)
            end
            return
        end
        if event == "USER_WAYPOINT_UPDATED" then
            A.OnUserWaypoint()
            return
        end
        if event == "DYNAMIC_GOSSIP_POI_UPDATED" then
            -- (the flag is there a moment after the gossip closes)
            C_Timer.After(0.3, A.OnGossipPoi)
            return
        end
        if event == "PLAYER_REGEN_DISABLED" then
            if jumpUI then jumpUI.combat() end
            return
        end
        if event == "PLAYER_REGEN_ENABLED" then
            if jumpUI and jumpUI.pending then jumpUI.sync() end
            return
        end
        if event == "UNIT_SPELLCAST_SUCCEEDED" then
            if unit == "player" and jump and C_Timer and C_Timer.After then
                C_Timer.After(0.2, function()
                    if ns.Hearth and ns.Hearth.Forget then ns.Hearth.Forget() end
                    if jump then repath() end
                end)
            end
            return
        end
        if event == "PLAYER_DEAD" or event == "PLAYER_ALIVE" or event == "PLAYER_UNGHOST" or
            (event == "PLAYER_ENTERING_WORLD" and UnitIsGhost and UnitIsGhost("player")) then
            -- (the body's place is known a moment after the release or a loading screen)
            A.Follow()
            C_Timer.After(1.5, function() A.Follow() end)
        end
        local ST = C_SuperTrack
        local q = ST and ST.GetSuperTrackedQuestID and ST.GetSuperTrackedQuestID() or 0
        -- (only a real change of the quest is a pick: a waypoint or a map pin set beside it fires the event too)
        if event ~= "SUPER_TRACKING_CHANGED" or q == lastST then
            lastST = q
            return
        end
        local before = lastST
        lastST = q
        if q == 0 then
            -- (nothing chosen now: the arrow may choose again. The pick itself deselected - not moved to a map
            -- pin - is let go)
            stOurs = true
            if chosen and before == chosen and not (ST.IsSuperTrackingAnything and ST.IsSuperTrackingAnything()) then
                A.Release(chosen)
            end
            return
        end
        -- (the game's own choice of the quest just taken, or on a loading screen, is no pick)
        if (q == accepted and GetTime() - acceptedAt <= 2) or GetTime() - enteredAt <= 2 then return end
        if not routeOn() then return end
        -- (the newest choice wins: an older waypoint goes - not one just set for this very quest)
        if target and not target.auto and target.forQuest ~= q and not (IsInInstance and IsInInstance()) then
            A.Clear()
        end
        if capped() then
            -- (the level cap: the arrow follows the player's pick alone)
            setChosen(q)
            follow()
            return
        end
        stOurs = false
        timing = { at = GetTime(), searches = 0, picked = true }
        -- (no place for it in the plan - another continent, too hard yet, the plan not made: the pick is kept, the
        -- arrow stays on the route until the plan has it)
        -- (the planner keeps a picked quest in, whatever it is worth)
        setChosen(q)
        if pickStep(q) then pinned = nil end
        follow()
    end))
end

---------------------------------------------------------------------------
-- The panel (ArrowPanel.lua)
---------------------------------------------------------------------------
-- fn() a moment after the arrow's state changes.
function A.OnState(fn)
    listeners[#listeners + 1] = fn
end

-- What the panel shows: the target ({ title, auto, key } or nil) and whether the arrow shows now (not in an
-- instance, on a taxi, nowhere known).
function A.State()
    return target, frame ~= nil and frame:IsShown()
end

-- Whether the route leads the arrow now (no waypoint of the player's, the option on).
function A.RouteOn()
    return routeOn() and not capped() and true or false
end

-- The arrow goes to the route step with this key first (a click in the panel), while the route still has it.
-- release: the click also closed the quest's window - on the step the arrow is on by that click, back to the route.
function A.Pin(key, release)
    if not routeOn() or capped() then return end
    if release and pinned == key and target and target.key == key then
        pinned = nil
        follow()
        return
    end
    pinned, stOurs = key, true
    setChosen(nil)
    if target and not target.auto then A.Clear() end
    skips[key] = nil
    follow()
end

-- The player no longer wants quest q (the pick): untracked or deselected in the game.
function A.Release(q)
    if not q or chosen ~= q then return end
    stOurs = true
    setChosen(nil)
    local ST = C_SuperTrack
    if ST and ST.GetSuperTrackedQuestID and ST.GetSuperTrackedQuestID() == q then
        lastST = 0
        pcall(ST.SetSuperTrackedQuestID, 0)
    end
    follow()
end

-- The player clicked quest q (the tracker, the world map's list): the arrow goes there at once, whatever it was
-- leading to - the newest choice wins. release: the click also closed the quest's window - on the picked quest the
-- arrow is on, the pick is let go. false when the arrow cannot lead there; nothing changes then.
function A.Choose(q, release)
    local QT, ST = ns.QT, C_SuperTrack
    if not (q and routeOn() and QT and QT.onQuest and QT.onQuest(q)) then return false end
    if IsInInstance and IsInInstance() then return false end
    if release and chosen == q and onPick and target and target.auto then
        A.Release(q)
        return true
    end
    local nx = pickStep(q)
    if not nx then
        ns.say(L.ARROW_NO_PLACE:format(questName(q)))
        return false
    end
    if target and not target.auto then A.Clear() end
    pinned, stOurs = nil, false
    skips[nx.key] = nil
    setChosen(q)
    if ST and ST.SetSuperTrackedQuestID then
        lastST = q
        pcall(ST.SetSuperTrackedQuestID, q)
    end
    follow()
    return true
end

-- The steps the player skipped ({ [key] = true }).
function A.Skipped()
    return skips
end

-- Skip the route step with this key (on: true) or take it back (false); the arrow moves on at once.
function A.Skip(key, on)
    if not key then return end
    skips[key] = on ~= false or nil
    if on ~= false and pinned == key then pinned = nil end
    if target and target.auto and target.key == key and on ~= false then
        setChosen(nil)
        A.Clear()
    end
    follow()
    notify()
end

-- The pinned step, if any.
function A.Pinned()
    return pinned
end

-- Into the panel (p: { frame, side, width }) or back to floating (nil): the same arrow, its texts laid out anew.
function A.Layout(p)
    build()
    local font = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
    attached = p
    frame:ClearAllPoints()
    if MonraScale then frame:SetScale(p and 1 or MonraScale.Get()) end
    line1:ClearAllPoints()
    line2:ClearAllPoints()
    if p then
        frame:SetParent(p.frame)
        frame:SetMovable(false)
        frame:RegisterForDrag()
        frame:SetSize(p.size or 44, p.size or 44)
        frame:SetFrameLevel(p.frame:GetFrameLevel() + 3)
        frame:SetPoint(p.point or "TOP", p.frame, p.relPoint or p.point or "TOP", p.x or 0, p.y or 0)
        -- (the panel's fonts: the tracker's own font objects, so the theme's face, size and shadow)
        if p.fontObj1 then line1:SetFontObject(p.fontObj1) else line1:SetFont(font, p.font1 or 12, "") end
        if p.fontObj2 then line2:SetFontObject(p.fontObj2) else line2:SetFont(font, p.font2 or 11, "") end
        line1:SetWidth(p.textW or 130)
        line2:SetWidth(p.textW or 130)
        line1:SetWordWrap(true)
        if line1.SetMaxLines then line1:SetMaxLines(2) end
        line2:SetWordWrap(true)
        if line2.SetMaxLines then line2:SetMaxLines(2) end
        line1:SetJustifyH(p.justify or "CENTER")
        line2:SetJustifyH(p.justify or "CENTER")
        if p.textBeside then
            line1:SetPoint("TOPLEFT", frame, "TOPRIGHT", 8, -2)
        else
            line1:SetPoint("TOP", frame, "BOTTOM", 0, -4)
        end
        line2:SetPoint("TOPLEFT", line1, "BOTTOMLEFT", 0, -3)
        if p.title then line1:SetTextColor(p.title[1], p.title[2], p.title[3]) end
        if p.dim then line2:SetTextColor(p.dim[1], p.dim[2], p.dim[3]) end
    else
        frame:SetParent(UIParent)
        frame:SetFrameStrata("MEDIUM")
        frame:SetSize(56, 56)
        frame:SetMovable(true)
        frame:RegisterForDrag("LeftButton")
        local db = _G.QuestTrackerProDB
        local ap = type(db) == "table" and db.arrowPos
        local k = MonraScale and frame:GetScale() or 1
        if ap then
            frame:SetPoint(ap[1], UIParent, ap[1], ap[2] / (MonraScale and MonraScale.Get() or 1),
                ap[3] / (MonraScale and MonraScale.Get() or 1))
        else
            frame:SetPoint("TOP", UIParent, "TOP", 0, -150 / k)
        end
        if MonraScale then MonraScale.Update(frame) end
        line1:SetFont(font, 13, "OUTLINE")
        line1:SetTextColor(1, 0.86, 0.35)
        line2:SetFont(font, 11, "OUTLINE")
        line2:SetTextColor(0.92, 0.92, 0.92)
        line1:SetWidth(0)
        line2:SetWidth(0)
        line1:SetWordWrap(false)
        line2:SetWordWrap(false)
        if line1.SetMaxLines then line1:SetMaxLines(0) end
        if line2.SetMaxLines then line2:SetMaxLines(0) end
        line1:SetJustifyH("CENTER")
        line2:SetJustifyH("CENTER")
        line1:SetPoint("TOP", frame, "BOTTOM", 0, 2)
        line2:SetPoint("TOP", line1, "BOTTOM", 0, -3)
    end
    if jumpUI then jumpUI.sync() end
    -- (hidden until a target: an attached arrow shows with its panel)
    if not target then frame:Hide() end
end

function skipCurrent()
    if target and target.auto then
        -- (a repair: skipped until the gear is mended or gets worse, whichever repairer is nearest later)
        if target.step and target.step.kind == "repair" and ns.Repair and ns.Repair.Skip then ns.Repair.Skip() end
        skips[target.key] = true
            setChosen(nil)
        if pinned == target.key then pinned = nil end
    end
    A.Clear()
    follow()
end

function A.Jump()
    return jump and jump.way or nil
end

function A.TextHeight()
    if not (line1 and line2) then return 0 end
    local h1 = line1.GetStringHeight and math.ceil(line1:GetStringHeight() or 0) or 0
    local h2 = line2.GetStringHeight and math.ceil(line2:GetStringHeight() or 0) or 0
    if h1 == 0 and h2 == 0 then return 0 end
    return h1 + 3 + h2 + (attached and attached.textBeside and 2 or 0)
end

function A.SyncJumpButton()
    if jumpUI then jumpUI.sync() end
end

-- Clickable icon for Hearthstone / teleports / gadgets (over the arrow frame, parented to UIParent so combat
-- lockdown never blocks the non-secure panel from showing, hiding or moving).
do
    local btn, lastH
    local function wayIcon(w)
        if w.itemID then
            local fn = (C_Item and C_Item.GetItemIconByID) or rawget(_G, "GetItemIcon")
            local ok, texId
            if fn then ok, texId = pcall(fn, w.itemID) end
            return (ok and texId) or 134414
        end
        if w.spellID then
            local fn = (C_Spell and C_Spell.GetSpellTexture) or rawget(_G, "GetSpellTexture")
            local ok, texId
            if fn then ok, texId = pcall(fn, w.spellID) end
            return (ok and texId) or 134400
        end
        return 134400
    end

    local function wayCooldown(w)
        if w.itemID then
            local fn = (C_Container and C_Container.GetItemCooldown) or rawget(_G, "GetItemCooldown")
            if type(fn) ~= "function" then return end
            local ok, s, d, e = pcall(fn, w.itemID)
            if ok then return s, d, e end
        elseif w.spellID then
            if rawget(_G, "GetSpellCooldown") then
                local ok, s, d, e = pcall(GetSpellCooldown, w.spellID)
                if ok then return s, d, e end
            elseif C_Spell and C_Spell.GetSpellCooldown then
                local ok, t = pcall(C_Spell.GetSpellCooldown, w.spellID)
                if ok and type(t) == "table" then return t.startTime, t.duration, t.isEnabled end
            end
        end
    end

    local function initArt()
        if not frame or frame.jumpArt then return end
        local art = CreateFrame("Frame", nil, frame)
        art:SetAllPoints()
        art.bg = art:CreateTexture(nil, "BACKGROUND")
        art.bg:SetAllPoints()
        local look = ns.QT and ns.QT.look and ns.QT.look()
        local c = look and look.itemBorder or { 0.08, 0.09, 0.12, 0.9 }
        art.bg:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
        art.icon = art:CreateTexture(nil, "ARTWORK")
        art.icon:SetPoint("TOPLEFT", 1, -1)
        art.icon:SetPoint("BOTTOMRIGHT", -1, 1)
        art.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        if CreateFrame then
            local ok, cd = pcall(CreateFrame, "Cooldown", nil, art, "CooldownFrameTemplate")
            if ok and cd then
                cd:SetAllPoints(art.icon)
                art.cd = cd
            end
        end
        art.glow = art:CreateTexture(nil, "OVERLAY")
        art.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
        art.glow:SetBlendMode("ADD")
        art.glow:SetVertexColor(WAITC[1], WAITC[2], WAITC[3])
        art.glow:SetPoint("CENTER")
        art.pulse = art.glow:CreateAnimationGroup()
        art.pulse:SetLooping("BOUNCE")
        local fade = art.pulse:CreateAnimation("Alpha")
        fade:SetFromAlpha(0.95)
        fade:SetToAlpha(0.25)
        fade:SetDuration(0.55)
        art:Hide()
        frame.jumpArt = art
    end

    local function ensureBtn()
        if btn or not CreateFrame then return btn end
        local ok, b = pcall(CreateFrame, "Button", "QuestTrackerProArrowUse", UIParent, "SecureActionButtonTemplate")
        if not ok or not b then return nil end
        b:RegisterForClicks("LeftButtonUp", "LeftButtonDown", "RightButtonUp")
        b:RegisterForDrag("LeftButton")
        b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
        b:SetClampedToScreen(true)
        b:SetScript("OnEnter", function(self)
            local w = self.way
            if not (w and GameTooltip) then return end
            local side = attached and attached.side
            GameTooltip:SetOwner(self, side == "left" and "ANCHOR_LEFT" or side == "right" and "ANCHOR_RIGHT" or "ANCHOR_BOTTOM")
            if w.itemID and GameTooltip.SetItemByID then
                pcall(GameTooltip.SetItemByID, GameTooltip, w.itemID)
            elseif w.spellID and GameTooltip.SetSpellByID then
                pcall(GameTooltip.SetSpellByID, GameTooltip, w.spellID)
            else
                GameTooltip:SetText(w.spell or L.ARROW_HEARTH:format(w.place or ""))
            end
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(L.ARROW_JUMP_CLICK, 0.4, 1, 0.4, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function()
            if GameTooltip then GameTooltip:Hide() end
        end)
        b:SetScript("OnDragStart", function()
            if not attached and not (InCombatLockdown and InCombatLockdown()) and frame then
                frame.moving = true
                frame:StartMoving()
            end
        end)
        b:SetScript("OnDragStop", function()
            if not (frame and frame.moving) then return end
            frame.moving = false
            frame:StopMovingOrSizing()
            local point, _, _, x, y = frame:GetPoint()
            if MonraScale then x, y = MonraScale.ToSaved(frame, x, y) end
            if type(_G.QuestTrackerProDB) == "table" then _G.QuestTrackerProDB.arrowPos = { point, x, y } end
            jumpUI.sync()
        end)
        b:SetScript("PostClick", function(_, button, down)
            if button == "RightButton" and not down then
                if GameTooltip then GameTooltip:Hide() end
                skipCurrent()
            end
        end)
        b:Hide()
        btn = b
        return btn
    end

    local function sync()
        local active = jump ~= nil and frame ~= nil and frame:IsVisible() and mode == "jump"
        if active then
            initArt()
            local art = frame.jumpArt
            if art then
                local w = jump.way
                local fw, fh = frame:GetSize()
                art.glow:SetSize((fw or 44) * 1.85, (fh or 44) * 1.85)
                if art.wayKey ~= w.key then
                    art.wayKey = w.key
                    art.icon:SetTexture(wayIcon(w))
                    if art.cd and art.cd.Clear then art.cd:Clear() end
                end
                local look = ns.QT and ns.QT.look and ns.QT.look()
                local c = look and look.itemBorder
                if c then art.bg:SetColorTexture(c[1], c[2], c[3], c[4] or 1) end
                if art.cd and CooldownFrame_Set then
                    local s, d, e = wayCooldown(w)
                    -- (a spell's cooldown is a secret value in a fight: CooldownFrame_Set compares it and errors)
                    local hidden = issecretvalue and (issecretvalue(s) or issecretvalue(d) or issecretvalue(e))
                    if not hidden and s then CooldownFrame_Set(art.cd, s, d, e) end
                end
                art:Show()
                if not art.pulse:IsPlaying() then art.pulse:Play() end
            end
        elseif frame and frame.jumpArt then
            frame.jumpArt.pulse:Stop()
            frame.jumpArt:Hide()
        end

        if InCombatLockdown and InCombatLockdown() then
            if btn then
                jumpUI.pending = true
                if not active then btn:SetAlpha(0) end
            end
            return
        end
        jumpUI.pending = false
        if not active then
            if btn then
                btn:Hide()
                if btn.armedKey ~= nil then
                    btn.armedKey, btn.way = nil, nil
                    btn:SetAttribute("type1", nil)
                    btn:SetAttribute("item1", nil)
                    btn:SetAttribute("spell1", nil)
                end
            end
            return
        end
        local b = ensureBtn()
        if not b then return end
        local w = jump.way
        if b.armedKey ~= w.key or b.way ~= w then
            if w.itemID then
                b:SetAttribute("type1", "item")
                b:SetAttribute("item1", "item:" .. w.itemID)
                b:SetAttribute("spell1", nil)
            else
                b:SetAttribute("type1", "spell")
                b:SetAttribute("spell1", w.spellName or w.spell or w.spellID)
                b:SetAttribute("item1", nil)
            end
            b.armedKey, b.way = w.key, w
        end
        local fw, fh = frame:GetSize()
        local l, top = frame:GetLeft(), frame:GetTop()
        if l and top and fw and fh and fw > 0 and fh > 0 then
            local ps = UIParent and UIParent.GetEffectiveScale and UIParent:GetEffectiveScale() or 1
            local fs = frame.GetEffectiveScale and frame:GetEffectiveScale() or ps
            b:SetScale(fs / ps)
            b:SetSize(fw, fh)
            local bs = b.GetEffectiveScale and b:GetEffectiveScale() or fs
            local s = fs / bs
            local px, py = l * s, top * s
            if b.px ~= px or b.py ~= py or b.pw ~= fw or b.ph ~= fh or not b:IsShown() then
                b.px, b.py, b.pw, b.ph = px, py, fw, fh
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", px, py)
                b:SetFrameStrata(frame:GetFrameStrata())
                b:SetFrameLevel(frame:GetFrameLevel() + 5)
                b:Show()
            end
            b:SetAlpha(frame.GetEffectiveAlpha and frame:GetEffectiveAlpha() or 1)
        end
    end

    local function checkLayout()
        if not attached then
            lastH = nil
            return
        end
        local h = A.TextHeight()
        if lastH ~= h then
            lastH = h
            notify()
        end
    end

    -- A fight starts (the lockdown is not on yet): the secure button cannot follow or hide during it, so it goes
    -- now rather than stay clickable where the icon no longer is.
    local function combat()
        if not btn then return end
        btn:Hide()
        jumpUI.pending = true
    end

    jumpUI = { initArt = initArt, sync = sync, combat = combat, checkLayout = checkLayout, btn = function() return btn end }
end

A._test = {
    angle = function(fx, fy, tx, ty, facing) return atan2(ty - fy, tx - fx) - facing end,
    toLeg = toLeg,
    onPath = function(x, y)
        px, py = x, y
        return onPath()
    end,
    advancePath = function(pts, x, y, inCave)
        px, py = x, y
        usePath(pts)
        advance(x, y, inCave)
        return idx
    end,
    walkOn = function(x, y) -- (one tick on the way followed: only the point aimed at moves)
        px, py = x, y
        advance(x, y, false)
        return idx
    end,
    lead = lead,
    trackSpeed = trackSpeed,
    stepTitle = stepTitle,
    served = function(t) return served(t) end,
    progress = function(q, oi) return progress(q, oi) end,
    capped = capped,
    corpseSpot = corpseSpot,
    pickedQuest = pickedQuest,
    jumpUI = jumpUI,
    setJump = function(w)
        build()
        target = target or { title = "Goal", auto = true, key = "test" }
        jump = w and { way = w, cont = 0, x = 0, y = 0 } or nil
        if jump then showFrame(true) else showFrame(false) end
        setMode(jump and "jump" or "arrow")
        return jumpUI.btn()
    end,
}
