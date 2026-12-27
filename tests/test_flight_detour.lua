-- An unlearned flight master on the way: the walk goes past it, a far or a learned one is left alone.
local src = io.open("Tracker/FlightMasters.lua"):read("a"):gsub("\r\n", "\n")
src = src:sub(1, src:find("local function tick()", 1, true) - 1)
local npcs = { [1] = { npcFlags = 1, name = "Near", spawns = { [10] = { { 100, 50 } } } },
    [2] = { npcFlags = 1, name = "Far", spawns = { [10] = { { 100, 900 } } } } }
local db = { flightNodes = { { cont = 1, wx = -5000, wy = -5000 } } }
local C = { friendlyNpc = function() return true end }
local S = { C = C, QDB = { Enum = { npcFlags = { FLIGHT_MASTER = 1 } }, Npc = { GetAllIds = function() return { 1, 2 } end } },
    canon = function(a) return a end, field = function(t, id, k) return npcs[id][k] end, here = {},
    loadZones = function() end, settings = function() return { flightReminder = true } end,
    toWorld = function(_, x, y) return 1, x, y end, zone = { areaToMap = { [10] = 10 } } }
local env = setmetatable({ QuestTrackerProDB = db, bit = { band = function(a, b) return a == b and b or 0 end },
    InCombatLockdown = function() return false end, UnitFactionGroup = function() return "Alliance" end }, { __index = _G })
env._G = env
assert(load(src, "flight", "t", env))("x", { TrackerShare = S, L = {} })
local fm = C.flightDetour(1, 0, 0, 200, 0)
assert(fm and fm.flight == "Near", "the one beside the way")
assert(C.flightDetour(1, 0, 0, 200, 0) == fm, "the same point table each time")
assert(C.flightDetour(1, -3000, 0, -2800, 0) == nil, "nothing near that walk")
local back = C.flightDetour(1, 2000, 50, 600, 50)
assert(back and back.flight == "Near", "off the way but near the goal: fetched, to fly back")
assert(C.flightDetour(1, 150, 50, 200, 50) == nil, "at the goal already: not sent away")
db.flightKnown = { [1] = true }
assert(C.flightDetour(1, 0, 0, 200, 0) == nil and C.flightLearned(1), "learned")
db.flightKnown, db.flightNodes = {}, {}
assert(C.flightDetour(1, 0, 0, 200, 0) == nil, "the flight map never seen: only the reminder")
db.flightNodes = { { cont = 2, wx = 0, wy = 0 } }
assert(C.flightDetour(1, 0, 0, 200, 0) == nil, "flight map seen only on another continent: no false detour")
db.flightNodes = { { cont = 1, wx = 100, wy = 50, nodeID = 77 } }
assert(C.flightLearned(1), "flightLearned recognizes flight master via saved flightNodes")
-- Flight masters whose map was opened are saved as flight points (and do not stand for the whole continent).
src = io.open("Tracker/FlightMasters.lua"):read("a"):gsub("\r\n", "\n")
src = src:sub(1, src:find("local function tick()", 1, true) - 1)
db.flightKnown, db.flightNodes = { [2] = true }, {}
C = { friendlyNpc = function() return true end }
S.C = C
assert(load(src, "flight", "t", env))("x", { TrackerShare = S, L = {} })
assert(C.flightDetour(1, 0, 0, 200, 0) == nil, "a seeded point is not the flight map seen")
assert(#db.flightNodes == 1 and db.flightNodes[1].seeded and db.flightNodes[1].wx == 100 and db.flightNodes[1].wy == 900,
    "the flight master of an opened map is a saved flight point")
print("Flight Detour Tests finished: 1 passed, 0 failed")
