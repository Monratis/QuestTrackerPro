-- Unit tests for Route.lua's "worth the walk": quests that cost far more walking than they give are left out of the
-- route, and the verdicts stick. Run with: lua.exe tests/test_worth.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
if ROOT == "" then ROOT = "." end
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, msg)
    if cond then passed = passed + 1 else failed = failed + 1; io.stderr:write("FAIL: " .. tostring(msg) .. "\n") end
end

_G.GetTime = function() return 100 end
_G.geterrorhandler = function() return function(e) error(e) end end
_G.UnitLevel = function() return 10 end
_G.UnitXPMax = function() return 1000 end

local Q, done = {}, {}
local function pts(list)
    local out = {}
    for _, c in ipairs(list) do out[#out + 1] = { cont = 1, wx = c[1], wy = c[2] } end
    return out
end
local ns = { QT = {
    groups = function(id, mode)
        local out, q = {}, Q[id]
        if q and mode == "objective" then
            for _, o in ipairs(q.obj) do out[#out + 1] = { key = o[1], label = o[1], pts = pts(o[2]), match = o[3], npcs = o[4] } end
        elseif q and mode == "turnin" then
            out[1] = { label = "giver", pts = pts(q.turnin) }
        end
        return out
    end,
    objectiveDone = function(id, key) return done[id] and done[id][key] or false end,
} }
assert(addonfile("Route.lua"))("QuestTrackerPro", ns)
local rate = 5
ns.DropRate = function(item, npc) return item == 500 and npc == 77 and rate or nil end
local R, T = ns.Route, ns.Route._test

local function add(id, x, y) Q[id] = { obj = { { "mob", { { x, y }, { x + 10, y }, { x, y + 10 }, { x + 10, y + 10 } } } }, turnin = { { 0, 0 } } } end
add(1, 500, 0)       -- near
add(2, 20000, 0)     -- far: not worth it at its level
add(3, 20000, 5000)  -- far, but already started
done[3] = { other = true }
Q[3].obj[2] = { "other", { { 20000, 5000 } } }
local pos = { cont = 1, wx = 0, wy = 0 }
local function listOf() return { { id = 1, info = { level = 10 } }, { id = 2, info = { level = 10 } }, { id = 3, info = { level = 10 } } } end

local list = listOf()
R.Order(list, pos, 40)
check(list[1].routeStep, "a near quest is routed")
check(not list[2].routeStep and list[2].notWorth, "a far quest is left out as not worth the walk")
check(list[3].routeStep, "a quest with progress is never left out")
local _, why = R.Explain()
check(why[2] and why[2]:find("not worth"), "/qb route says why")

-- A grey-ish quest (much lower than the player) is worth less: even a middling walk is not worth it.
add(4, 2000, 0)
T.reset()
local l2 = { { id = 4, info = { level = 10 } } }
R.Order(l2, pos, 40)
check(l2[1].routeStep, "a level-fit quest 2000 yards off: " .. tostring(l2[1].notWorth))
_G.UnitLevel = function() return 18 end
T.reset()
local l3 = { { id = 4, info = { level = 10 } }, { id = 1, info = { level = 10 } } }
-- (verdict for 4 was "kept" at level 10: it goes only past DROP of its worth)
R.Order(l3, pos, 40)
check(l3[1].notWorth, "the same quest is not worth it once it is green")

-- Sticky: a quest left out stays out until it costs clearly less.
_G.UnitLevel = function() return 10 end
Q[5] = nil
add(5, 3000, 0) -- worth 2700, costs 3000: out
T.reset()
local l4 = { { id = 5, info = { level = 10 } } }
R.Order(l4, pos, 40)
check(l4[1].notWorth, "3000 yards for 2700 worth: left out")
add(5, 2500, 0) -- under worth but over REJOIN (1890): stays out
T.reset()
local l5 = { { id = 5, info = { level = 10 } } }
R.Order(l5, pos, 40)
check(l5[1].notWorth, "a verdict sticks while the cost is in between")
add(5, 1000, 0)
T.reset()
local l6 = { { id = 5, info = { level = 10 } } }
R.Order(l6, pos, 40)
check(not l6[1].notWorth and l6[1].routeStep, "clearly cheaper: back in")

-- A bad drop rate is time: the same quest 300 yards away, but its item drops 5% of the time.
Q[6] = { obj = { { "Pelt", { { 300, 0 }, { 310, 0 }, { 300, 10 }, { 310, 10 } }, "i:500", { [77] = true } } }, turnin = { { 0, 0 } } }
T.reset()
local l7 = { { id = 6, info = { level = 10 } } }
R.Order(l7, pos, 40)
check(l7[1].notWorth, "5% drop, six pelts: about 120 kills, not worth it")
rate = 40
Q[6].obj[1][1] = "Pelt"
T.reset()
local l8 = { { id = 6, info = { level = 10 } } }
R.Order(l8, pos, 40)
check(l8[1].routeStep and not l8[1].notWorth, "40% drop: worth it")
rate = 5
T.reset()
local l9 = { { id = 6, info = { level = 10 } } }
R.Order(l9, pos, 40) -- (sticky: 40% kept it, 5% is far past DROP of its worth)
check(l9[1].notWorth, "back to 5%: left out")

-- A quest that rewards a big upgrade, or leads to one in its chain, is worth more (ns.QT.questValue).
Q[7] = { obj = { { "Pelt", { { 300, 0 }, { 310, 0 }, { 300, 10 }, { 310, 10 } }, "i:500", { [77] = true } } }, turnin = { { 0, 0 } } }
local value = 1
rate = 20 -- six pelts: 30 kills, 24 beyond the six: about 3900 yards in all, for a worth of 2700
ns.QT.questValue = function(id) return id == 7 and value or 1 end
T.reset()
local m1 = { { id = 7, info = { level = 10 } } }
R.Order(m1, pos, 40)
check(m1[1].notWorth, "a plain bad-drop quest: left out")
value = 4
T.reset()
local m2 = { { id = 7, info = { level = 10 } } }
R.Order(m2, pos, 40)
check(m2[1].routeStep and not m2[1].notWorth, "the same quest rewarding a big upgrade (x4): kept")
value = 1
T.reset()
local m3 = { { id = 7, info = { level = 10 } } }
R.Order(m3, pos, 40)
check(m3[1].notWorth, "no longer rewarding an upgrade (it is worn now): left out again")

print(("Worth Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
