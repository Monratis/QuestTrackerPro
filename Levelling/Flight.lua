-- Quest Tracker Pro: the flight paths the character knows, as a way of travel. Which ones: the places saved at the
-- flight map (QuestTrackerProDB.flightNodes, FlightMasters.lua) matched to the game's flight masters (FlightData.lua);
-- how long: the yards the game's own flights take between them, through known points only.
--
--   ns.Flight.Trip(from, to, speed) -> { from = node, to = node, fly = seconds in the air, sec = the whole trip } or
--     nil. from, to: { cont, x, y }; node: { cont, x, y, k, fly = true, name }. Straight-line walks to and from the
--     flight masters: cheap enough for every leg of a route (Walk.lua measures the real walks of the one it takes).
-- Cost: the known list once per change of what was saved; flight times once per departure; a trip 3 x 2 sums.
local _, ns = ...

local F = {}
ns.Flight = F

local SPEED = 30.4   -- yards a second on a flight (from timed flights, over the length of the curve)
local TALK = 8       -- seconds: talking to the flight master and taking off
local NEAR = 150     -- yards: a saved flight point is that flight master
local WALKED = 1.3   -- a walk against the straight line

local LIVE_TTL = 15  -- seconds the game's own list of discovered flight points is kept
local MAPS = { 1414, 1415 } -- Kalimdor, Eastern Kingdoms: the maps whose flight points the game lists

local known, byCont, times, savedFor, sideFor, liveAt, liveSet, liveSeen, liveTells

-- Flight points the game itself says are discovered (nodeID -> true), without the flight map being open: saved
-- nodes only come from opening that map, a flight master talked to later would be missing until then.
local function live()
    local now = GetTime and GetTime() or 0
    if liveSet and now - liveAt < LIVE_TTL and now >= liveAt then return liveSet end
    liveAt, liveSet = now, {}
    -- (WoW Forever lists every flight point as discovered, learned or not: with none marked undiscovered the
    -- game is not saying, and only the flight map's own answer counts)
    local hidden = false
    if C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap then
        for _, map in ipairs(MAPS) do
            local ok, list = pcall(C_TaxiMap.GetTaxiNodesForMap, map)
            if ok and type(list) == "table" then
                for _, n in ipairs(list) do
                    if n.nodeID and n.isUndiscovered == false then liveSet[n.nodeID] = true end
                    if n.isUndiscovered == true then hidden = true end
                end
            end
        end
    end
    if not hidden then liveSet = {} end
    liveTells = hidden
    return liveSet
end

-- Does the game's list tell discovered flight points from undiscovered ones at all?
function F.GameTells()
    live()
    return liveTells
end

local function sqdist(x, y, x2, y2) return (x - x2) * (x - x2) + (y - y2) * (y - y2) end

local function refresh()
    local d = rawget(_G, "QuestTrackerProDB")
    local saved = type(d) == "table" and d.flightNodes or nil
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    local side = faction == "Alliance" and 1 or faction == "Horde" and 2 or nil
    local seen = live()
    if known and saved == savedFor and side == sideFor and seen == liveSeen then return end
    savedFor, sideFor, liveSeen, known, byCont, times = saved, side, seen, {}, {}, {}
    if not (side and ns.FlightNodes) then return end
    local list = {}
    for _, s in ipairs(type(saved) == "table" and saved or {}) do list[#list + 1] = s end
    for id in pairs(seen) do
        local n = ns.FlightNodes[id]
        if n then list[#list + 1] = { nodeID = id, cont = n[1], wx = n[2], wy = n[3], name = n[5], live = true } end
    end
    for _, s in ipairs(list) do
        local best
        local direct = s.nodeID and ns.FlightNodes[s.nodeID]
        if direct and direct[1] == s.cont and (direct[4] == side or direct[4] == 3) then
            best = s.nodeID
        elseif not s.live then -- (a live node of the other faction must not turn into ours next to it)
            local bestD
            for id, n in pairs(ns.FlightNodes) do
                if n[1] == s.cont and (n[4] == side or n[4] == 3) then
                    local dd = sqdist(n[2], n[3], s.wx, s.wy)
                    if dd < NEAR * NEAR and (not bestD or dd < bestD) then best, bestD = id, dd end
                end
            end
        end
        if best and not known[best] then
            local n = ns.FlightNodes[best]
            local node = { id = best, cont = n[1], x = n[2], y = n[3], fly = true, name = s.name or n[5],
                k = n[1] .. ":f" .. best }
            known[best] = node
            byCont[n[1]] = byCont[n[1]] or {}
            table.insert(byCont[n[1]], node)
        end
    end
end

-- Seconds in the air from `a` to every known point it reaches (through known points).
local function from(a)
    local t = times[a]
    if t then return t end
    local yards, done = { [a] = 0 }, {}
    while true do
        local at, best
        for id, y in pairs(yards) do
            if not done[id] and (not best or y < best) then at, best = id, y end
        end
        if not at then break end
        done[at] = true
        for to, y in pairs(ns.FlightLegs[at] or {}) do
            if known[to] and (not yards[to] or best + y < yards[to]) then yards[to] = best + y end
        end
    end
    t = {}
    for id, y in pairs(yards) do
        if id ~= a then t[id] = y / SPEED end
    end
    times[a] = t
    return t
end

-- The `count` known points of `list` nearest to (x, y), written into out.
local d = {}
-- (kept per point: a route asks for hundreds of trips between the same few dozen)
local kept = setmetatable({}, { __mode = "k" })
local function nearest(list, p, count)
    local c = kept[p]
    if not (c and c.list == list and c.x == p.x and c.y == p.y) then
        c = { list = list, x = p.x, y = p.y }
        kept[p] = c
    end
    if c[count] then return c[count] end
    local out, x, y = {}, p.x, p.y
    c[count] = out
    for i = 1, count do d[i] = nil end
    for _, n in ipairs(list) do
        local dd = sqdist(n.x, n.y, x, y)
        for i = 1, count do
            if not out[i] or dd < d[i] then
                table.insert(out, i, n)
                table.insert(d, i, dd)
                out[count + 1], d[count + 1] = nil, nil
                break
            end
        end
    end
    return out
end

function F.Trip(a, b, speed)
    if a.cont ~= b.cont then return nil end
    refresh()
    local list = byCont[a.cont]
    if not (list and #list > 1) then return nil end
    local departures, arrivals = nearest(list, a, 3), nearest(list, b, 2)
    local best
    for _, p in ipairs(departures) do
        local air = from(p.id)
        for _, q in ipairs(arrivals) do
            local fly = p ~= q and air[q.id]
            if fly then
                local sec = TALK + fly
                    + WALKED * (math.sqrt(sqdist(a.x, a.y, p.x, p.y)) + math.sqrt(sqdist(q.x, q.y, b.x, b.y))) / speed
                if not best or sec < best.sec then best = { from = p, to = q, fly = TALK + fly, sec = sec } end
            end
        end
    end
    return best
end
