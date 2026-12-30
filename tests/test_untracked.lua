-- Body.lua: a quest the player stopped tracking is left off the route, until tracked again or picked.
local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
local hooks = {}
_G.hooksecurefunc = function(_, name, fn) hooks[name] = fn end
_G.C_QuestLog = { RemoveQuestWatch = function() end, AddQuestWatch = function() end }
_G.UnitLevel = function() return 10 end
local db, forgot, wanted = {}, 0, nil
local C = {}
local ns = { L = setmetatable({}, { __index = function(_, k) return k end }), InitDB = function() return db end,
    TrackerShare = { C = C, zone = { dungeons = {} }, questZone = function() return 1 end,
        isTracked = function(e) return e.watched end,
        tooHard = function() return false end },
    Route = { Forget = function() forgot = forgot + 1 end, Wanted = function() return wanted end } }
assert(dofile("tests/files.lua")(".")("Body.lua"))("QuestTrackerPro", ns)

local all = { { id = 1, info = {} }, { id = 2, info = {}, complete = true } }
local function ids()
    local t = {}
    for _, e in ipairs(C.routeQuests(all)) do t[#t + 1] = e.id end
    return table.concat(t, ",")
end
check(ids() == "1,2", "never tracked is not untracked: " .. ids())
hooks.RemoveQuestWatch(1)
hooks.RemoveQuestWatch(2)
check(ids() == "" and forgot == 2, "untracked quests leave the route, which is planned again")
wanted = 2
check(ids() == "2", "a picked one is kept: " .. ids())
wanted = nil
hooks.AddQuestWatch(1)
check(ids() == "1", "tracked again: back on the route: " .. ids())

-- Body.lua: an unfinished dungeon quest is not listed outside the dungeon.
local S = ns.TrackerShare
S.zone.dungeons[718] = {}
local zoneOf, areasOf = {}, {}
S.questZone = function(id) return zoneOf[id] end
S.objectiveAreas = function(id) return areasOf[id] or {} end
S.here = { area = 17 }
C = {}
S.C = C
assert(dofile("tests/files.lua")(".")("Body.lua"))("QuestTrackerPro", ns)
zoneOf[1], zoneOf[2], areasOf[3], areasOf[4] = 718, 718, { [718] = true }, { [718] = true, [17] = true }
zoneOf[4] = 718
check(C.awayInDungeon({ id = 1 }), "a dungeon's quest is away outside it")
check(not C.awayInDungeon({ id = 2, complete = true }), "a finished one stays for its turn-in")
check(C.awayInDungeon({ id = 3 }), "objectives only in a dungeon: away")
check(not C.awayInDungeon({ id = 4 }), "something to do in this zone: stays")
check(not C.awayInDungeon({ id = 5 }), "no known place: stays")

print(("Untracked Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
