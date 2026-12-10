-- Unit tests for Route.lua: spawn clusters, stop merging, turn-ins after objectives, the shortest order, kept plans.
-- Run with: lua.exe tests/test_route.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
if ROOT == "" then ROOT = "." end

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

-- Quest data: questID -> { objective = { {key, pts} }, turnin = { pts } }, done[questID][key] = true
local Q, done = {}, {}
local cache = {}
local function pts(list)
    local out = {}
    for _, c in ipairs(list) do out[#out + 1] = { cont = c[3] or 1, wx = c[1], wy = c[2] } end
    return out
end
local function quest(id, objectives, turnin)
    Q[id] = { objectives = objectives, turnin = turnin }
end
local ns = {
    QT = {
        groups = function(id, mode)
            local k = id .. mode
            if cache[k] then return cache[k] end
            local out = {}
            local q = Q[id]
            if q and mode == "objective" then
                for _, o in ipairs(q.objectives or {}) do out[#out + 1] = { key = o[1], label = o[1], pts = pts(o[2]) } end
            elseif q and mode == "turnin" and q.turnin then
                out[1] = { label = "giver", pts = pts(q.turnin) }
            end
            cache[k] = out
            return out
        end,
        objectiveDone = function(id, key) return done[id] and done[id][key] or false end,
    },
}
assert(loadfile(ROOT .. "/Route.lua"))("QuestTrackerPro", ns)
local R, T = ns.Route, ns.Route._test

-- Cluster: the busy camp wins over a lone spawn far away.
do
    local g = { pts = pts({ { 0, 0 }, { 20, 10 }, { 40, 30 }, { 60, 50 }, { 2000, 2000 } }) }
    local c = T.cluster(g, 1)
    check(c and c.x < 100 and c.y < 100, "cluster picks the busy camp")
    check(g.routeSpot[1] == c, "cluster cached on the group")
    check(T.cluster({ pts = { { area = 1, x = 0.5, y = 0.5 } } }, 1) == nil, "no world positions: no spot")
    -- Mostly on another continent: still a spot on this one.
    local g2 = { pts = pts({ { 0, 0, 2 }, { 10, 10, 2 }, { 20, 20, 2 }, { 500, 500, 1 } }) }
    local c1 = T.cluster(g2, 1)
    check(c1 and c1.x == 500 and c1.cont == 1, "a spot per continent")
end

-- A line of places: 0 -- 1000 -- 2000. Quest 1 at 2000 with its turn-in at 0 (the hub where the player stands),
-- quest 2 at 1000 with its turn-in at 0 too. Best: 1000, 2000 (in either order of need), then back to 0.
quest(1, { { "Raptor", { { 2000, 0 } } } }, { { 0, 0 } })
quest(2, { { "Boar", { { 1000, 0 } } } }, { { 0, 10 } })
local pos = { cont = 1, wx = 0, wy = 0 }
local list = { { id = 1 }, { id = 2 } }
local stops, order = R.Order(list, pos, 40)
check(stops and #stops == 3, "two objective stops and one merged turn-in hub: " .. tostring(stops and #stops))
check(list[2].routeStep == 1 and list[1].routeStep == 2, "nearest objective first, then the far one")
local last = stops[order[#order]]
check(#last.members == 2 and last.members[1].kind == "turnin", "the route ends at the turn-in hub")
check(T.feasible(order, stops), "turn-ins come after their objectives")

-- A complete quest whose turn-in is on the way gets a step before the far objective.
R.Forget()
quest(3, nil, { { 500, 0 } })
list = { { id = 1 }, { id = 3, complete = true } }
R.Order(list, pos, 40)
check(list[2].routeStep == 1 and list[1].routeStep == 2, "turn-in on the way comes first")

-- Quests too hard yet and quests elsewhere get no step.
R.Forget()
quest(4, { { "Ogre", { { 100, 100, 2 } } } }, { { 100, 100, 2 } })
list = { { id = 2 }, { id = 4 }, { id = 3, complete = true, later = true } }
R.Order(list, pos, 40)
check(list[1].routeStep == 1 and list[2].routeStep == nil and list[3].routeStep == nil,
    "other continent and too-hard quests are not routed")

-- Objectives already finished are no stops.
R.Forget()
quest(5, { { "Wolf", { { 3000, 0 } } }, { "Bear", { { 300, 0 } } } }, { { 0, 0 } })
done[5] = { Wolf = true }
list = { { id = 5 } }
stops = R.Order(list, pos, 40)
local far = false
for _, s in ipairs(stops) do if s.x > 2500 then far = true end end
check(not far, "finished objective is no stop")
done[5] = nil

-- Kept plan: the same list near the same place reads the plan without making it again.
R.Forget()
list = { { id = 1 }, { id = 2 } }
local s1 = R.Order(list, pos, 40)
local s2 = R.Order(list, { cont = 1, wx = 50, wy = 0 }, 40)
check(s1 == s2, "plan kept while the list does not change")
now = now + 60
local s3 = R.Order(list, { cont = 1, wx = 5000, wy = 0 }, 40)
check(s3 == s1, "far away: the same stops, ordered again")
check(list[1].routeStep == 1, "from the far side the raptors come first")
list = { { id = 1, complete = true }, { id = 2 } }
local s4 = R.Order(list, pos, 40)
check(s4 ~= s1, "a quest that changed makes a new plan")

-- A kill that finishes no objective keeps the plan; a finished objective keeps the old order when it is still fine.
quest(6, { { "Kobold", { { 400, 0 } } }, { "Candle", { { 800, 0 } } } }, { { 0, 0 } })
quest(7, { { "Spider", { { 600, 50 } } } }, { { 0, 0 } })
list = { { id = 6 }, { id = 7 } }
local p6 = R.Order(list, pos, 40)
local step7 = list[2].routeStep
R.Forget()
local p6b = R.Order(list, pos, 40)
check(p6b == p6 and list[2].routeStep == step7, "log change without a new place: same plan, same steps")
done[6] = { Kobold = true }
R.Forget()
local p6c, o6c = R.Order(list, pos, 40)
check(p6c ~= p6 and T.feasible(o6c, p6c), "a finished objective makes the stops again")
done[6] = nil

-- Exact vs heuristic on random places: the heuristic is valid and never far worse than the exact order.
math.randomseed(7)
for trial = 1, 20 do
    local st = {}
    for i = 1, 9 do st[i] = { x = math.random(0, 3000), y = math.random(0, 3000), pre = {}, members = {} } end
    st[9].pre = { 1, 2 }
    st[5].pre = { 3 }
    local p = { x = 1500, y = 1500 }
    local ex = T.exact(st, p)
    local he = T.heuristic(st, p)
    check(ex and T.feasible(ex, st), "exact order valid #" .. trial)
    check(T.feasible(he, st), "heuristic order valid #" .. trial)
    check(T.pathCost(he, st, p) <= T.pathCost(ex, st, p) * 1.35 + 1, "heuristic close to exact #" .. trial)
    check(T.pathCost(ex, st, p) <= T.pathCost(he, st, p) + 0.01, "exact is the shortest #" .. trial)
end

-- Many stops: heuristic path, everything routed, in time.
R.Forget()
list = {}
for i = 1, 30 do
    quest(100 + i, { { "M" .. i, { { (i * 397) % 4000, (i * 911) % 4000 } } } }, { { 0, 0 } })
    list[#list + 1] = { id = 100 + i }
end
local t0 = os.clock()
stops, order = R.Order(list, pos, 40)
local ms = (os.clock() - t0) * 1000
check(stops and #order == #stops and #stops <= 24, "capped at 24 stops: " .. tostring(stops and #stops))
check(T.feasible(order, stops), "big route keeps turn-ins last")
local hasObj = {}
for _, st in ipairs(stops) do
    for _, m in ipairs(st.members) do if m.kind == "obj" then hasObj[m.q] = true end end
end
local orphan = false
for _, e in ipairs(list) do if e.routeStep and not hasObj[e.id] then orphan = true end end
check(not orphan, "a quest whose objectives were cut gets no turn-in step")
check(ms < 200, ("big route in %.1f ms"):format(ms))

-- On the way: givers close to the route; objectives near the route allow a longer detour.
do
    T.reset()
    ns.QT.toWorld = function(_, x, y) return 1, x * 100, y * 100 end -- percent * 100 = yards here
    ns.QT.tooHard = function(ql, lv) return type(ql) == "number" and ql - lv >= 3 end
    ns.QT.field = function(_, id, key) return key == "name" and ("N" .. id) or nil end
    ns.QT.db = { Quest = {}, Npc = {}, Object = {} }
    quest(20, { { "Wolf", { { 1000, 0 } } } }, { { 0, 0 } })
    quest(30, { { "Bear", { { 1100, 300 } } } }, nil)   -- objectives near the route
    quest(31, { { "Crab", { { 5000, 5000 } } } }, nil)  -- objectives far away
    local giver = function(id, qs) return { kind = 1, id = id, quests = qs } end
    local marks = {
        { map = 1, x = 5, y = 3, giver = giver(900, { { id = 30, level = 10 } }) },         -- 300 yd off: ~166 yd detour
        { map = 1, x = 5, y = 3, giver = giver(901, { { id = 31, level = 10 } }) },         -- same spot, far objectives
        { map = 1, x = 0.3, y = 0.3, giver = giver(902, { { id = 32, level = 10 } }) },     -- at the hub
        { map = 1, x = 2, y = 0, giver = giver(903, { { id = 33, level = 10, low = true } }) },
        { map = 1, x = 2, y = 0, giver = giver(904, { { id = 34, level = 20 } }) },         -- too hard
        { map = 1, x = 2, y = 0, giver = { kind = 3, id = 5, quests = { { id = 35, level = 10 } } } }, -- a drop
        { map = 1, x = 60, y = 60, giver = giver(905, { { id = 36, level = 10 } }) },       -- far away
    }
    ns.QG_OnMap = function() return marks, 1 end
    local pp = { cont = 1, wx = 0, wy = 0, map = 1 }
    R.Order({ { id = 20 } }, pp, 40)
    local picks = R.Pickups(pp, 10)
    local by = {}
    for _, r in ipairs(picks) do by[r.id] = r end
    check(by[30] and by[30].fits, "giver near the route with objectives on it is listed")
    check(by[32] and by[32].detour < 80, "giver at the hub is listed")
    check(not by[31], "a detour for a quest done far away is not")
    check(not (by[33] or by[34] or by[35] or by[36]), "grey, too hard, drop-started and far givers are not")
    check(picks[1].id == 30, "quests done on the route first")
    check(by[30].step ~= nil, "says before which step")
    check(R.Pickups(pp, 10) == picks, "kept while nothing changed")
    ns.QT.onQuest = function(id) return id == 32 end
    local again = R.Pickups(pp, 10)
    local has32 = false
    for _, r in ipairs(again) do if r.id == 32 then has32 = true end end
    check(not has32, "a quest just taken leaves the list before the givers are worked out again")
    ns.QT.onQuest = nil
    ns.QG_OnMap = function() return nil, 2 end
    check(#R.Pickups(pp, 10) == 0, "no givers on this map: nothing")
end

-- Route.Next: the arrow's next step is the route's first stop with a map place; a turn-in stop says so.
do
    T.reset()
    cache = {}
    local function mapPts(list)
        local out = pts(list)
        for _, p in ipairs(out) do p.map, p.x, p.y = 1429, p.wx / 100, p.wy / 100 end
        return out
    end
    Q[901] = nil
    ns.QT.groups = function(id, mode)
        if id ~= 901 then return {} end
        if mode == "objective" then return { { key = "Wolf", label = "Wolf", pts = mapPts({ { 1000, 0 } }) } } end
        return { { label = "Marshal", pts = mapPts({ { 0, 0 } }) } }
    end
    check(R.Next() == nil, "no plan: no next step")
    local l = { { id = 901 } }
    R.Order(l, { cont = 1, wx = 0, wy = 0 }, 40)
    local nx = R.Next()
    check(nx and nx.kind == "obj" and nx.label == "Wolf" and nx.quests[1] == 901, "the objective first")
    check(nx and nx.map == 1429 and math.abs(nx.x - 10) < 0.01, "in map percent")
    T.reset()
    l = { { id = 901, complete = true } }
    R.Order(l, { cont = 1, wx = 0, wy = 0 }, 40)
    nx = R.Next()
    check(nx and nx.kind == "turnin" and nx.label == "Marshal", "complete: the turn-in")
    -- Not complete: objective then turn-in; skipping the objective gives the turn-in, and says it was there.
    T.reset()
    l = { { id = 901 } }
    R.Order(l, { cont = 1, wx = 0, wy = 0 }, 40)
    local a = R.Next()
    local b, seen = R.Next(false, a.key)
    check(b and b.kind == "turnin" and seen, "a skipped step gives the next one")
    local _, seen2 = R.Next(false, "nowhere")
    check(not seen2, "an unknown skip is not seen")
    R.Clear()
    check(R.Next() == nil, "cleared: no next step")
end

-- Two camps, each with one quest's objective and the other's turn-in: merged as before they could never both come
-- first; the stops stay apart so every turn-in can come after its objective.
do
    T.reset()
    cache = {}
    local P1, P2 = { 0, 0 }, { 1000, 0 }
    local QQ = {
        [801] = { obj = { P1 }, turnin = { { 1000, 10 } } },
        [802] = { obj = { P2 }, turnin = { { 0, 10 } } },
    }
    ns.QT.groups = function(id, mode)
        local q = QQ[id]
        if not q then return {} end
        if mode == "objective" then return { { key = "k" .. id, label = "o" .. id, pts = pts(q.obj) } } end
        return { { label = "t" .. id, pts = pts(q.turnin) } }
    end
    local stops, order = R.Order({ { id = 801 }, { id = 802 } }, { cont = 1, wx = 0, wy = 0 }, 41)
    check(stops and T.feasible(order, stops), "no loop of needs after merging: a real order")
    local seenObj, okAll = {}, true
    for _, i in ipairs(order or {}) do
        for _, m in ipairs(stops[i].members) do
            if m.kind == "obj" then seenObj[m.q] = true end
            if m.kind == "turnin" and not seenObj[m.q] then okAll = false end
        end
    end
    check(okAll, "every turn-in after its objective")
end

print(("Route Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
