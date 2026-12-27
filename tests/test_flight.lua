-- Unit tests for Flight.lua: the known flight paths as a way of travel, alone and inside Walk.lua's travel times.
-- Run with: lua.exe tests/test_flight.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
if ROOT == "" then ROOT = "." end
local addonfile = dofile((ROOT ~= "" and ROOT or ".") .. "/tests/files.lua")(ROOT) -- addon files by name, through the .toc

local passed, failed = 0, 0
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
    end
end

local now = 100
_G.GetTime = function() return now end
_G.geterrorhandler = function() return function(e) error(e) end end
_G.UnitLevel = function() return 20 end
_G.IsMounted = function() return false end

-- A fake engine: searches answer when flush() says so. Walk yards: WALL["x,y>x,y"] or the straight line.
local WALL = {}
local pending, asked = {}, 0
local function yards(ax, ay, b)
    local w = WALL[("%g,%g>%g,%g"):format(ax, ay, b.x, b.y)]
    if w then return w end
    return math.sqrt((ax - b.x) ^ 2 + (ay - b.y) ^ 2)
end
local nav = {
    Has = function(cont) return cont == 1 end,
    Costs = function(cont, x, y, targets, done, live)
        asked = asked + 1
        pending[#pending + 1] = { x = x, y = y, targets = targets, done = done, live = live }
    end,
}
local function flush()
    local guard = 0
    while #pending > 0 and guard < 500 do
        guard = guard + 1
        local job = table.remove(pending, 1)
        if job.live and not job.live() then
            job.done(nil)
        else
            local out = {}
            for i, t in ipairs(job.targets) do out[i] = yards(job.x, job.y, t) end
            job.done(out)
        end
    end
end

local ns = { Nav = nav, QT_Refresh = function() end, QT = { settings = function() return {} end } }
_G.UnitFactionGroup = function() return "Horde" end
ns.FlightNodes = {
    [1] = { 1, 0, 100, 2, "Start" }, [2] = { 1, 0, 3000, 2, "Middle" }, [3] = { 1, 0, 6000, 3, "End" },
    [4] = { 1, 0, 6010, 1, "Alliance end" },
}
ns.FlightLegs = { [1] = { [2] = 3000 }, [2] = { [3] = 3200 } }
_G.QuestTrackerProDB = { flightNodes = { { cont = 1, wx = 5, wy = 100 }, { cont = 1, wx = 0, wy = 3000 },
    { cont = 1, wx = 0, wy = 6000, name = "Koniec" } } }
assert(addonfile("Flight.lua"))("QuestTrackerPro", ns)
assert(addonfile("Walk.lua"))("QuestTrackerPro", ns)

local here, goal = { cont = 1, x = 0, y = 0 }, { cont = 1, x = 0, y = 6100 }
local trip = ns.Flight.Trip(here, goal, 7)
check(trip and trip.from.name == "Start" and trip.to.name == "Koniec", "the flight from here to by the goal")
check(trip and math.abs(trip.fly - (8 + 6200 / 30.4)) < 0.01, "timed through the middle point: " .. tostring(trip and trip.fly))
local back = ns.Flight.Trip(goal, here, 7)
check(not back or back.sec > 6100 / 7, "no flight back: nothing quicker than walking")

local function ask(target)
    for _ = 1, 3 do
        ns.Walk.SecondsMany(here, { target }, function() end)
        flush()
    end
    return ns.Walk.SecondsMany(here, { target }, function() end)
end
local out, plans = ask(goal)
check(out[1] and out[1] < 6100 / 7 / 2, "the flight is much quicker: " .. tostring(out[1]))
local ride = plans[1] and plans[1][1]
check(ride and ride.fly == "Koniec" and ride.from.y == 100, "the way starts at the flight master")
out, plans = ask({ cont = 1, x = 0, y = 150 })
check(plans[1] and #plans[1] == 0, "a near place: on foot")

check(ns.Walk.WithFlight(here, goal, 6100) < 6100 / 2, "route: a long leg costs what the flight does")
check(ns.Walk.WithFlight(here, { cont = 1, x = 0, y = 900 }, 900) == 900, "route: a short leg stays a walk")

QuestTrackerProDB.flightNodes = {}
out, plans = ask(goal)
check(plans[1] and #plans[1] == 0, "no flight point known: on foot")

-- Direct nodeID match works even when saved coordinates are far from FlightNodes.
QuestTrackerProDB.flightNodes = {
    { nodeID = 1, cont = 1, wx = 9999, wy = 9999 },
    { nodeID = 2, cont = 1, wx = -9999, wy = -9999 },
    { nodeID = 3, cont = 1, wx = -9999, wy = -9999 },
}
local directTrip = ns.Flight.Trip(here, goal, 7)
check(directTrip and directTrip.from.id == 1 and directTrip.to.id == 3, "direct nodeID matching ignores stale coords")

-- Nothing saved at the flight map, but the game says the points are discovered: they count.
QuestTrackerProDB.flightNodes = {}
_G.C_TaxiMap = { GetTaxiNodesForMap = function(map)
    if map ~= 1414 then return {} end
    return { { nodeID = 1, isUndiscovered = false }, { nodeID = 3, isUndiscovered = false }, { nodeID = 2, isUndiscovered = false }, { nodeID = 4, isUndiscovered = true } }
end }
now = now + 100 -- (past the kept answer)
local liveTrip = ns.Flight.Trip(here, goal, 7)
check(liveTrip and liveTrip.from.id == 1 and liveTrip.to.id == 3, "points the game lists as discovered are known without the saved list")
-- A point of the other faction next to one of ours is not ours.
_G.C_TaxiMap = { GetTaxiNodesForMap = function(map)
    if map ~= 1414 then return {} end
    return { { nodeID = 1, isUndiscovered = false }, { nodeID = 2, isUndiscovered = false },
        { nodeID = 4, isUndiscovered = false }, { nodeID = 9, isUndiscovered = true } }
end }
now = now + 100
local foreign = ns.Flight.Trip(here, goal, 7)
check(not (foreign and foreign.to.id == 3), "a live point of the other faction does not count as ours beside it")
-- WoW Forever lists every point as discovered: then the game is not saying, none counts.
_G.C_TaxiMap = { GetTaxiNodesForMap = function(map)
    if map ~= 1414 then return {} end
    return { { nodeID = 1, isUndiscovered = false }, { nodeID = 2, isUndiscovered = false },
        { nodeID = 3, isUndiscovered = false } }
end }
now = now + 100
check(ns.Flight.Trip(here, goal, 7) == nil and not ns.Flight.GameTells(), "all listed as discovered: no flight")
_G.C_TaxiMap = nil

-- Riding learned: timed mounted before ever being seen on a mount.
QuestTrackerProDB.rider = nil
check(ns.Walk.Speed() == 7, "no riding skill: on foot")
_G.IsPlayerSpell = function(id) return id == 33388 end
now = now + 100
check(ns.Walk.Speed() == 11, "riding skill learned: mounted speed")
_G.IsPlayerSpell = nil

print(("Flight Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
