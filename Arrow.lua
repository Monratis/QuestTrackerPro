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
-- (over OFF_PATH yards from it, at most once every REPATH seconds) or changes continent; worked out over frames
-- by Nav.
local _, ns = ...

local A = {}
ns.Arrow = A

local L = ns.L

local TICK = 0.2
local NEAR = 18        -- yards: a path point this close is passed
local ARRIVE = 10      -- yards from the goal: there
local OFF_PATH = 70    -- yards from the path's leg: a new path
local REPATH = 4       -- seconds between new paths at most
local LOOK = 8         -- path points looked ahead for a shortcut the player took
local RUN, MOUNT = 7, 11

local sqrt, atan2, floor, min, pi, abs = math.sqrt, math.atan2 or math.atan, math.floor, math.min, math.pi, math.abs
local ART_ARROW = "Interface\\AddOns\\QuestTrackerPro\\Media\\Arrow"
local ART_HERE = "Interface\\AddOns\\QuestTrackerPro\\Media\\ArrowHere"
local GOOD, MID, BAD = { 0.35, 1, 0.45 }, { 1, 0.82, 0.2 }, { 1, 0.35, 0.25 }
local WAITC = { 0.45, 0.75, 1 }
local pulse
local cur              -- the arrow's turn now (nil: set it at once)

local target           -- { map, mx, my, cont, x, y, title }
local goal             -- where the path goes now: the target, or the dock of the first ride
local ride             -- the first ride when the way starts with one: { from, to, sec }
local path, idx, rest  -- world points, the point aimed at, rest[i] = yards from point i to the end
local token = 0        -- the path asked for last (older answers are dropped)
local lastPath = -1e9
local lastCont
local px, py           -- the player, last tick
local frame, tex, line1, line2, ticker
local pos = {}
local done             -- GetTime() of arriving, the arrow goes a moment later
local pending          -- the way is still being worked out
local atDock           -- at the dock of the first ride, waiting or riding
local inFlight         -- a path is being worked out (the straight line stands meanwhile: no new path off it)
local DOCK = 50        -- yards from a dock: there (ships stop off the pier)
local THERE = 40       -- yards from a route step: there (an objective's spot is the middle of where it is done)
local skipped          -- the key of the route step the player right-clicked away
local chosen           -- the quest the player picked in the game (the arrow goes to it first)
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
        -- (an error in a listener goes to /qtp errors, never lost)
        for _, fn in ipairs(listeners) do
            xpcall(fn, function(e)
                if ns.ReportError then ns.ReportError(e, debugstack and debugstack(2, 20, 0) or nil) end
            end)
        end
    end)
end

-- Shown or hidden, telling the listeners only when that changes.
local function showFrame(on)
    if frame:IsShown() == on then return end
    if on then frame:Show() else frame:Hide() end
    notify()
end

local function settings()
    return ns.QT and ns.QT.settings and ns.QT.settings() or {}
end

local function dist(ax, ay, bx, by)
    return sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

-- Yards from (x, y) to the leg a-b.
local function toLeg(x, y, a, b)
    local dx, dy = b.x - a.x, b.y - a.y
    local len = dx * dx + dy * dy
    local t = len > 0 and ((x - a.x) * dx + (y - a.y) * dy) / len or 0
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    return dist(x, y, a.x + t * dx, a.y + t * dy)
end

local function areaName(area)
    local n = area and C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(area)
    return n or "?"
end

---------------------------------------------------------------------------
-- The frame
---------------------------------------------------------------------------
-- What the arrow shows: "arrow" (turning toward the way), "here" (a mark: there, or waiting at the dock).
local mode
local function setMode(m, r, g, b)
    if m == mode then
        if m == "here" then tex:SetVertexColor(r, g, b) end
        return
    end
    mode = m
    cur = nil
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

local function build()
    if frame then return end
    frame = CreateFrame("Frame", "QuestTrackerProArrow", UIParent)
    frame:SetSize(56, 56)
    frame:SetFrameStrata("MEDIUM")
    local db = _G.QuestTrackerProDB
    local p = type(db) == "table" and db.arrowPos
    if p then
        frame:SetPoint(p[1], UIParent, p[1], p[2], p[3])
    else
        frame:SetPoint("TOP", UIParent, "TOP", 0, -150)
    end
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(f)
        f:StopMovingOrSizing()
        if attached then return end
        local point, _, _, x, y = f:GetPoint()
        if type(_G.QuestTrackerProDB) == "table" then _G.QuestTrackerProDB.arrowPos = { point, x, y } end
    end)
    frame:SetScript("OnMouseUp", function(_, button)
        if button == "RightButton" then
            if target and target.auto then
                skipped, chosen = target.key, nil
                if pinned == target.key then pinned = nil end
            end
            A.Clear()
            follow()
        end
    end)
    frame:SetScript("OnEnter", function(f)
        local side = attached and attached.side
        GameTooltip:SetOwner(f, side == "left" and "ANCHOR_LEFT" or side == "right" and "ANCHOR_RIGHT" or "ANCHOR_BOTTOM")
        GameTooltip:AddLine(target and target.title or L.ARROW_TITLE)
        GameTooltip:AddLine(L.ARROW_HINT, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    frame:SetScript("OnLeave", function() GameTooltip:Hide() end)
    tex = frame:CreateTexture(nil, "ARTWORK")
    tex:SetAllPoints()
    tex:SetTexture(ART_ARROW)
    -- (the "there" mark breathes: one alpha animation, only while it shows)
    pulse = tex:CreateAnimationGroup()
    local a = pulse:CreateAnimation("Alpha")
    a:SetFromAlpha(1)
    a:SetToAlpha(0.45)
    a:SetDuration(0.7)
    a:SetSmoothing("IN_OUT")
    pulse:SetLooping("BOUNCE")
    local font = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
    line1 = frame:CreateFontString(nil, "OVERLAY")
    line1:SetFont(font, 13, "OUTLINE")
    line1:SetTextColor(1, 0.86, 0.35)
    line1:SetShadowOffset(1, -1)
    line1:SetShadowColor(0, 0, 0, 0.8)
    line1:SetPoint("TOP", frame, "BOTTOM", 0, 2)
    line2 = frame:CreateFontString(nil, "OVERLAY")
    line2:SetFont(font, 11, "OUTLINE")
    line2:SetTextColor(0.92, 0.92, 0.92)
    line2:SetPoint("TOP", line1, "BOTTOM", 0, -3)
    -- Every frame while shown: turn toward the point aimed at, eased (the place comes from the tick); the colour
    -- says how far off the heading is: green ahead, gold to the side, red behind.
    frame:SetScript("OnUpdate", function(_, dt)
        if mode ~= "arrow" then return end
        local aim = path and path[idx]
        local facing = GetPlayerFacing and GetPlayerFacing()
        if not (aim and px and facing) then return end
        -- (world x north, y west; the angle from north turning west, as the facing; SetRotation turns the same way)
        local want = atan2(aim.y - py, aim.x - px) - facing
        local diff = cur and (want - cur + pi) % (2 * pi) - pi or 1
        if diff > 0.002 or diff < -0.002 then
            cur = cur and cur + diff * min(1, dt * 10) or want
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
    end)
end

---------------------------------------------------------------------------
-- The path
---------------------------------------------------------------------------
local function usePath(pts)
    path, idx, rest = pts, 1, {}
    local n = #pts
    rest[n] = 0
    for i = n - 1, 1, -1 do
        rest[i] = rest[i + 1] + (pts[i].link and 0 or dist(pts[i].x, pts[i].y, pts[i + 1].x, pts[i + 1].y))
    end
    -- (the first point is where the player stood: aim past it)
    if n > 1 then idx = 2 end
end

local repath
local function plan()
    repath(true)
end

-- A new way from the player: to the dock first when the way starts with a ride, else straight to the target.
-- fromPlan: more of the travel times came in; a new path only when the way now starts elsewhere.
function repath(fromPlan)
    if not (target and px) then return end
    local here = { cont = lastCont, x = px, y = py }
    local Walk = ns.Walk
    local newGoal, newRide = target, nil
    pending = false
    if Walk and Walk.SecondsMany then
        local out, plans = Walk.SecondsMany(here, { target }, plan)
        local rides = plans and plans[1]
        if rides and rides[1] then
            newRide = rides[1]
            newGoal = newRide.from
        elseif out[1] == nil and target.cont ~= here.cont then
            pending = true -- (plan() comes back when it is known)
        end
    end
    if fromPlan and newGoal == goal and path then return end
    goal, ride, atDock = newGoal, newRide, false
    inFlight = false
    lastPath = GetTime()
    token = token + 1
    local my = token
    if pending or goal.cont ~= here.cont then
        path = nil
        return
    end
    -- (meanwhile the straight line, so the arrow points somewhere at once)
    usePath({ { x = px, y = py }, { x = goal.x, y = goal.y } })
    if Walk and Walk.Path then
        inFlight = true
        Walk.Path(here, goal, function(pts)
            if my ~= token then return end
            inFlight = false
            if pts and #pts >= 2 then usePath(pts) end
        end, function() return my == token end)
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

local function tick()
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
    px, py = p.wx, p.wy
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
    if not path then
        setMode("arrow")
        tex:SetAlpha(0.3)
        line1:SetText(target.title or L.ARROW_TITLE)
        line2:SetText(pending and "..." or L.ARROW_NO_WAY)
        return
    end
    if mode == "arrow" then tex:SetAlpha(1) end
    -- Passed points; a shortcut the player took (a later point nearer than the one aimed at).
    local n = #path
    local best, bestD = idx, dist(px, py, path[idx].x, path[idx].y)
    for j = idx + 1, min(n, idx + LOOK) do
        local d = dist(px, py, path[j].x, path[j].y)
        if d < bestD then best, bestD = j, d end
    end
    idx = best
    while idx < n and dist(px, py, path[idx].x, path[idx].y) < NEAR do idx = idx + 1 end
    local aim = path[idx]
    local d = dist(px, py, aim.x, aim.y)
    local back = path[idx - 1]
    if ride and not atDock and dist(px, py, ride.from.x, ride.from.y) < DOCK then atDock = true end
    if atDock and ride then
        -- (waiting at the dock or on board: a new way once off at the other end, or walking off on foot - away
        -- from the dock and off the sea lane, so walking on deck does not count)
        local there = dist(px, py, ride.to.x, ride.to.y) < 150
        local left = dist(px, py, ride.from.x, ride.from.y) > 400 and toLeg(px, py, ride.from, ride.to) > 300
            and GetUnitSpeed and GetUnitSpeed("player") > 0
        if (there or left) and GetTime() - lastPath > REPATH then
            repath()
            return
        end
    elseif not inFlight and back and not back.link and toLeg(px, py, back, aim) > OFF_PATH and GetTime() - lastPath > REPATH then
        -- Off the path: a new one (not too often).
        repath()
        return
    end
    local left = d + (rest[idx] or 0)
    local speed = (IsMounted and IsMounted()) and MOUNT or RUN
    if target.auto and goal == target and dist(px, py, target.x, target.y) < THERE then
        -- (a route step: it stays until the route moves on - the quest done, taken or handed in)
        setMode("here", GOOD[1], GOOD[2], GOOD[3])
        line1:SetText(target.title or "")
        -- (a quest giver or the one to hand in to: who to talk to - the mark over their head shows which)
        local _, _, who = A.Wanted()
        line2:SetText(who and L.ARROW_TALK:format(who) or L.ARROW_HERE)
        return
    end
    if atDock or (idx == n and d < ARRIVE) then
        if goal == target then
            done = GetTime()
            setMode("here", GOOD[1], GOOD[2], GOOD[3])
            line1:SetText(L.ARROW_ARRIVED)
            line2:SetText(target.title or "")
            if settings().arrowSound then PlaySound(SOUNDKIT and SOUNDKIT.UI_MAP_WAYPOINT_SUPER_TRACK_ON or 170270) end
            return
        end
        -- (at the dock: wait for the ship; a portal: step in)
        atDock = true
        setMode("here", WAITC[1], WAITC[2], WAITC[3])
        local to = areaName(ride and ride.to.area)
        line1:SetText((ride and ride.from.portal and L.ARROW_PORTAL or L.ARROW_WAIT):format(to))
        line2:SetText(target.title or "")
        return
    end
    setMode("arrow")
    if back and back.link then
        line1:SetText(L.ARROW_VIA:format(back.link))
    elseif ride then
        line1:SetText(L.ARROW_RIDE:format(areaName(ride.from.area), areaName(ride.to.area)))
    else
        line1:SetText(target.title or L.ARROW_TITLE)
    end
    line2:SetText(("%d yd  \194\183  %s"):format(floor(left), minutes(left / speed)))
end

---------------------------------------------------------------------------
-- API
---------------------------------------------------------------------------
-- A waypoint at (x, y) percent of zone map `map`. Returns false when the arrow is off or the map has no world place.
local measuredTick = ns.Measured and ns.Measured("arrow", tick) or tick

local function set(map, x, y, title, key)
    if settings().waypointArrow == false then
        A.Clear()
        return false
    end
    local QT = ns.QT
    local cont, wx, wy
    if QT and QT.toWorld then cont, wx, wy = QT.toWorld(map, x, y) end
    if not (cont and wx) then return false end
    build()
    target = { map = map, mx = x, my = y, cont = cont, x = wx, y = wy, title = title, auto = key ~= nil, key = key }
    path, goal, ride, done, lastCont = nil, nil, nil, nil, nil
    setMode("arrow")
    tex:SetAlpha(1)
    token = token + 1
    if not ticker then ticker = C_Timer.NewTicker(TICK, measuredTick) end
    tick()
    notify()
    return true
end

function A.Set(map, x, y, title)
    return set(map, x, y, title)
end

function A.Clear()
    target, path, goal, ride, done, lastCont = nil, nil, nil, nil, nil, nil
    token = token + 1
    if ticker then ticker:Cancel() end
    ticker = nil
    if frame then frame:Hide() end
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
    if st.kind == "take" and st.giverKind == 1 and st.giverId then
        wanted, wantedKind, wantedName = { [st.giverId] = true }, "take", st.label
    elseif st.kind == "turnin" and QT and QT.field and QT.db then
        for _, q in ipairs(st.quests or {}) do
            local by = QT.field(QT.db.Quest, q, "finishedBy")
            for _, id in ipairs(type(by) == "table" and by[1] or {}) do
                wanted = wanted or {}
                wanted[id] = true
                wantedKind = "turnin"
                wantedName = wantedName or QT.field(QT.db.Npc, id, "name")
            end
        end
    end
    return wanted, wantedKind, wantedName
end

-- For Trail.lua: the way shown now - path (world points { x, y, link }: a new table for each new way, never changed),
-- the point aimed at, the target (with .step from the route: kind, quests, giver), the first ride ({ from, to }) and
-- the continent. All read-only.
function A.Path()
    if not (target and frame and frame:IsShown()) then return nil end
    return path, idx, target, ride, lastCont
end

-- /qtp way [x y [title]]: on the player's map; nothing: clears.
function A.Slash(rest)
    local x, y, title = (rest or ""):match("^%s*([%d%.]+)[%s,]+([%d%.]+)%s*(.*)$")
    if not x then
        if target and target.auto then
            skipped, chosen = target.key, nil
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

local function stepTitle(nx)
    local q = nx.quests[1]
    local name = q and questName(q) or ""
    if #nx.quests > 1 then name = L.ARROW_MORE:format(name, #nx.quests - 1) end
    if nx.kind == "take" then return L.ARROW_TAKE:format(name, nx.label or "?") end
    if nx.kind == "turnin" then return L.ARROW_TURNIN:format(name) end
    return nx.label and L.ARROW_DO:format(nx.label, name) or name
end

-- The route's next step, now (no waypoint of the player's in the way).
local function routeOn()
    local s = settings()
    local CF = ns.Conflicts
    return ns.Route and ns.Route.Next and s.waypointArrow ~= false and s.arrowRoute ~= false and s.routeOrder ~= false
        and not (CF and CF.Yields and CF.Yields("waypointArrow"))
end

function follow()
    local Route = ns.Route
    -- (the arrow switched off: gone at once, a waypoint of the player's too)
    if settings().waypointArrow == false then
        if target then A.Clear() end
        return
    end
    if target and not target.auto then return end
    local QT = ns.QT
    local nx
    if routeOn() and pinned then
        -- A step clicked in the panel first, while the route still has it.
        nx = Route.Find(settings().routePickups ~= false, pinned)
        if not nx then pinned = nil end
    end
    if not nx and routeOn() then
        -- The quest the player picked in the game first, while it is open and the plan has a place for it; once it
        -- is done, the game's choice is the arrow's again.
        if chosen and not (QT and QT.onQuest and QT.onQuest(chosen)) then
            chosen = nil
            stOurs = true
        end
        if chosen and Route.StopFor then nx = Route.StopFor(chosen) end
        if not nx then
            local seen
            nx, seen = Route.Next(settings().routePickups ~= false, skipped)
            -- (a skipped step stays skipped while the route still has it)
            if not seen then skipped = nil end
        end
    end
    if not nx then
        if target then A.Clear() end
        return
    end
    local title = stepTitle(nx)
    if target and target.key == nx.key then
        -- (the same place: the path stays; the step's quests may have changed)
        target.step = nx
        if target.title ~= title then
            target.title = title
            notify()
        end
        return
    end
    if not set(nx.map, nx.x, nx.y, title, nx.key) then
        if target then A.Clear() end
        return
    end
    target.step = nx
    -- The step's quest becomes the game's chosen quest too (its marks, the quest log's selection), once per new
    -- step - unless the player picked one in the game: that one is left alone.
    local ST = C_SuperTrack
    -- (the player's pick done and handed in: the choice is the arrow's again)
    if not stOurs and lastST and lastST ~= 0 and QT and QT.onQuest and not QT.onQuest(lastST) then stOurs = true end
    if stOurs and ST and ST.SetSuperTrackedQuestID then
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

-- The player picks a quest in the game (the quest log, the map, the objective tracker): the arrow goes to it at once;
-- once it is done, back to the route. A waypoint of the player's gives way to the newer pick.
if CreateFrame then
    local ev = CreateFrame("Frame")
    ev:RegisterEvent("SUPER_TRACKING_CHANGED")
    ev:RegisterEvent("PLAYER_ENTERING_WORLD")
    ev:SetScript("OnEvent", function(_, event)
        local ST = C_SuperTrack
        local q = ST and ST.GetSuperTrackedQuestID and ST.GetSuperTrackedQuestID() or 0
        -- (only a real change of the quest is a pick: a waypoint or a map pin set beside it fires the event too)
        if event ~= "SUPER_TRACKING_CHANGED" or q == lastST then
            lastST = q
            return
        end
        lastST = q
        if q == 0 then
            -- (nothing chosen now: the arrow may choose again; a pick of the player's still open stays)
            stOurs = true
            return
        end
        if not routeOn() then return end
        stOurs = false
        local nx = ns.Route.StopFor and ns.Route.StopFor(q)
        if not nx then
            -- (no place for it in the plan - another continent, too hard yet: the game keeps it, the arrow the route)
            chosen = nil
            return
        end
        chosen, pinned = q, nil -- (the newer pick wins)
        if target and not target.auto then A.Clear() end
        follow()
    end)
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
    return routeOn() and true or false
end

-- The arrow goes to the route step with this key first (a click in the panel), while the route still has it.
function A.Pin(key)
    if not routeOn() then return end
    pinned, chosen = key, nil
    if target and not target.auto then A.Clear() end
    if skipped == key then skipped = nil end
    follow()
end

-- The step the player right-clicked away, if any.
function A.Skipped()
    return skipped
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
        if ap then
            frame:SetPoint(ap[1], UIParent, ap[1], ap[2], ap[3])
        else
            frame:SetPoint("TOP", UIParent, "TOP", 0, -150)
        end
        line1:SetFont(font, 13, "OUTLINE")
        line1:SetTextColor(1, 0.86, 0.35)
        line2:SetFont(font, 11, "OUTLINE")
        line2:SetTextColor(0.92, 0.92, 0.92)
        line1:SetWidth(0)
        line2:SetWidth(0)
        if line1.SetMaxLines then line1:SetMaxLines(0) end
        line1:SetJustifyH("CENTER")
        line2:SetJustifyH("CENTER")
        line1:SetPoint("TOP", frame, "BOTTOM", 0, 2)
        line2:SetPoint("TOP", line1, "BOTTOM", 0, -3)
    end
    -- (hidden until a target: an attached arrow shows with its panel)
    if not target then frame:Hide() end
end

A._test = {
    angle = function(fx, fy, tx, ty, facing) return atan2(ty - fy, tx - fx) - facing end,
    toLeg = toLeg,
}
