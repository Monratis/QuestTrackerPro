-- Worn gear: a repairer goes into the route where it adds the least; broken: it comes first.
local addonfile = dofile("tests/files.lua")(".")
local durability, now, followed = {}, 100, 0
local npcs = {
    [1] = { npcFlags = 4, friendlyToFaction = "A", name = "Near", spawns = { [10] = { { 10, 0 } } } },
    [2] = { npcFlags = 4, friendlyToFaction = "AH", name = "Far", spawns = { [10] = { { 90, 0 } } } },
    [3] = { npcFlags = 4, friendlyToFaction = "H", name = "Enemy", spawns = { [10] = { { 1, 0 } } } },
    [4] = { npcFlags = 1, friendlyToFaction = "A", name = "No repair", spawns = { [10] = { { 2, 0 } } } },
}
_G.bit = { band = function(a, b) return a == b and b or 0 end }
_G.GetInventoryItemDurability = function(slot)
    local d = durability[slot]
    if d then return d, 100 end
end
_G.GetTime = function() return now end
_G.UnitFactionGroup = function() return "Alliance" end
_G.InCombatLockdown = function() return false end
_G.C_Timer = { After = function(_, fn) fn() end }
_G.CreateFrame = nil

local me = { cont = 1, wx = 0, wy = 0 }
local ns = { Arrow = { Follow = function() followed = followed + 1 end }, QT = {
    db = { Enum = { npcFlags = { REPAIR = 4 } }, Npc = { GetAllIds = function() return { 1, 2, 3, 4 } end } },
    field = function(_, id, key) return npcs[id][key] end,
    zone = { areaToMap = { [10] = 1411 } },
    toWorld = function(_, x, y) return 1, x * 10, y * 10 end,
    playerPos = function() return me end,
} }
assert(addonfile("Repair.lua"))("QuestTrackerPro", ns)
local R = ns.Repair

durability[5] = 40
R.Check()
assert(R.Level() == 0 and R.Step() == nil, "40%: fine")

durability[5] = 0
R.Check()
assert(R.Level() == 2 and followed == 1, "broken: the arrow hears of it")
local s = R.Step()
assert(s and s.urgent and s.label == "Near", "the nearest of the player's side that repairs")

now = now + 10
me = { cont = 1, wx = 800, wy = 0 }
assert(R.Step().label == "Far", "much closer now: the other one")

now = now + 10
me = { cont = 1, wx = 480, wy = 0 }
assert(R.Step().label == "Far", "about as far: the chosen one stays")

now = now + 10
me = { cont = 0, wx = 0, wy = 0 }
assert(R.Step() == nil, "none on this continent")

-- Worn: between the two stops that pass a repairer, not first.
durability[5] = 20
R.Check()
now = now + 10
me = { cont = 1, wx = 0, wy = 500 }
local stops = { { x = 700, y = 0 }, { x = 1100, y = 0 } }
s = R.Step(stops, 1)
assert(R.Level() == 1 and s and not s.urgent and s.label == "Far" and s.before == stops[2], "on the way")
assert(s.key ~= "repair:2:1411", "a skip while worn does not hold once broken")

-- The route: with no quest planned, the repairer is its step.
assert(addonfile("Route.lua"))("QuestTrackerPro", ns)
now = now + 10
me = { cont = 1, wx = 0, wy = 0 }
local nx = ns.Route.Next(true)
assert(nx and nx.kind == "repair" and nx.label == "Near" and not nx.urgent and #nx.quests == 0, "a step")
assert(ns.Route.Steps(true)[1].kind == "repair", "listed in the panel")
assert(ns.Route.Next(true, { [nx.key] = true }) == nil, "skipped: the route goes on")
durability[5] = 0
R.Check()
assert(ns.Route.Next(true).urgent, "broken: urgent")

local before = followed
durability[5] = 100
R.Check()
assert(R.Level() == 0 and R.Step() == nil and followed == before + 1, "repaired: gone, the arrow hears of it")
print("Repair Tests finished: 1 passed, 0 failed")
