-- Unit tests for Next.lua: zones ranked by quests to take for the level, where to start, when the zone runs dry.
-- Run with: lua.exe tests/test_next.lua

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
_G.C_Timer = { After = function() end }
-- Maps: 1 = the player's zone, 2 = a zone next door, 3 = a far zone, 4 = another continent, 11 = a city in zone 1.
local MAPS = {
    [1] = { name = "Here", mapType = 3, cont = 1, ox = 0 },
    [2] = { name = "Next Door", mapType = 3, cont = 1, ox = 4000 },
    [3] = { name = "Far Away", mapType = 3, cont = 1, ox = 30000 },
    [4] = { name = "Overseas", mapType = 3, cont = 2, ox = 0 },
    [11] = { name = "Town", mapType = 5, parentMapID = 1, cont = 1, ox = 0 },
}
_G.Enum = { UIMapType = { Zone = 3 } }
_G.C_Map = { GetMapInfo = function(m) return MAPS[m] end }

local said = {}
local ns = {
    L = { QT_NEXT_NONE = "none", QT_NEXT_LINE = "%d. %s - %d quests, start: %s" },
    say = function(s) said[#said + 1] = s end,
    QT = {
        toWorld = function(map, x, y) local m = MAPS[map]; return m.cont, m.ox + x * 10, y * 10 end,
        tooHard = function(ql, lv) return type(ql) == "number" and ql - lv >= 3 end,
        field = function(_, id, key) return key == "name" and ("Giver" .. id) or nil end,
        db = { Npc = {}, Object = {} },
    },
}
local byMap, gen = {}, 1
ns.QG_All = function() return byMap, gen end
assert(addonfile("Route.lua"))("QuestTrackerPro", ns)
assert(addonfile("Next.lua"))("QuestTrackerPro", ns)
local N = ns.Next

local qid = 0
local function giver(id, n, opts)
    local qs = {}
    for _ = 1, n do
        qid = qid + 1
        local q = { id = qid, level = 20 }
        for k, v in pairs(opts or {}) do q[k] = v end
        qs[#qs + 1] = q
    end
    return { kind = 1, id = id, quests = qs }
end
local function mark(map, x, y, g) return { map = map, x = x, y = y, giver = g } end

byMap[1] = { mark(1, 50, 50, giver(1, 1)) }
byMap[11] = { mark(11, 10, 10, giver(2, 1)) }                         -- the town counts as zone 1
byMap[2] = { mark(2, 40, 40, giver(3, 3)), mark(2, 41, 41, giver(4, 2)), mark(2, 90, 90, giver(5, 1)) }
byMap[3] = { mark(3, 50, 50, giver(6, 6)) }
byMap[4] = { mark(4, 50, 50, giver(7, 9)) }
byMap[5] = nil
local pos = { cont = 1, wx = 500, wy = 500, map = 1 }

local list, here = N.List(pos, 20)
check(here == 2, "quests to take here include the town's: " .. tostring(here))
check(#list == 3, "three zones listed")
check(list[1].name == "Next Door", "the near zone first: " .. tostring(list[1] and list[1].name))
check(list[1].count == 6 and list[1].hub.label == "Giver3", "count and the busiest spot to start")
local names = {}
for _, z in ipairs(list) do names[z.name] = z end
check(names.Overseas and names.Overseas.other, "another continent is marked")
check(not names.Here, "the player's own zone is not listed")
check(N.List(pos, 20) == list, "kept while nothing changed")

-- Grey, dungeon, too hard quests and drop-started quests do not count.
N._test.reset()
byMap = { [2] = {
    mark(2, 10, 10, giver(8, 2, { low = true })), mark(2, 10, 10, giver(9, 2, { dungeon = 1 })),
    mark(2, 10, 10, giver(10, 2, { level = 30 })), mark(2, 10, 10, { kind = 3, id = 5, quests = { { id = 999, level = 20 } } }),
    mark(2, 10, 10, giver(11, 2)) } }
gen = 2
list = N.List(pos, 20)
check(#list == 0, "a zone with fewer than three fitting quests is not worth the trip")

-- Dry: nothing open here and fewer than two to take.
check(N.Dry({ { complete = true }, { later = true } }, 1), "only finished and too hard quests: dry")
check(not N.Dry({ { complete = false, later = false } }, 0), "a quest still open: not dry")
check(not N.Dry({}, 5), "plenty to take here: not dry")

-- Busy: quests here (open or to turn in) or three open quests elsewhere for this level.
check(N.Busy({ { complete = true } }, {}, 20), "a quest to turn in here: busy")
local log3 = { { info = { level = 20 } }, { info = { level = 21 } }, { info = { level = 19 } } }
check(N.Busy({}, log3, 20), "three open quests in the log: busy")
check(not N.Busy({}, { { info = { level = 20 } }, { info = { level = 30 } }, { complete = true, info = {} } }, 20),
    "one open quest and one too hard: not busy")

-- A giver who walks about (many marks) does not outweigh a town of givers; breadcrumbs do not count.
N._test.reset()
gen = 5
local walker = giver(50, 1)
local town = {}
for i = 1, 4 do town[#town + 1] = mark(2, 20 + i * 0.1, 20, giver(60 + i, 1)) end
for i = 1, 10 do town[#town + 1] = mark(2, 80 + i * 0.05, 80, walker) end
byMap = { [2] = town }
list = N.List(pos, 20)
check(list[1] and list[1].hub.x < 50, "the town is where to start, not the walker")
N._test.reset()
gen = 6
ns.QT.field = function(_, id, key)
    if key == "breadcrumbForQuestId" then return id <= 1000 and 1 or nil end
    return key == "name" and ("Giver" .. id) or nil
end
byMap = { [2] = { mark(2, 40, 40, giver(3, 5)) } }
check(#N.List(pos, 20) == 0, "breadcrumbs do not count")
ns.QT.field = function(_, id, key) return key == "name" and ("Giver" .. id) or nil end

-- /qtp where
N._test.reset()
gen = 3
byMap = { [2] = { mark(2, 40, 40, giver(3, 4)) } }
said = {}
N.Print(pos, 20)
check(#said == 1 and said[1]:find("Next Door", 1, true), "printed: " .. tostring(said[1]))
check(N.forcedUntil and N.forcedUntil > now, "shown for a while")
byMap = {}
gen = 4
said = {}
N.Print(pos, 20)
check(said[1] == "none", "nothing found")

print(("Next Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
