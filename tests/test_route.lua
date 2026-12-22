-- Unit tests for Route.lua: spawn clusters, stop merging, turn-ins after objectives, the shortest order, kept plans.
-- Run with: lua.exe tests/test_route.lua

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
assert(addonfile("Route.lua"))("QuestTrackerPro", ns)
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

-- Quests ready to hand in come before a camp nearer the other way, five at one stop or one (the XP and the next
-- quests come sooner).
do
    local function run(n)
        R._test.reset() -- (a scene of its own: no target held from the one before)
        local l = { { id = 60 } }
        quest(60, { { "Kobold", { { 600, 0 } } } }, { { 600, 10 } })
        for k = 1, n do
            quest(60 + k, nil, { { -800, 0 } })
            l[#l + 1] = { id = 60 + k, complete = true }
        end
        R.Order(l, pos, 40)
        return l
    end
    local l = run(5)
    check(l[2].routeStep == 1 and l[1].routeStep == 2, "five hand-ins at one stop: handed in first")
    l = run(1)
    check(l[2].routeStep == 1 and l[1].routeStep == 2, "one hand-in the other way: still handed in first")
end

-- A quest ready to hand in nearby comes before any objective, even a much closer one; one far off does not.
do
    local function run(id, x)
        R._test.reset()
        quest(80, { { "Kobold", { { 200, 0 } } } }, { { 200, 10 } })
        quest(id, nil, { { -x, 0 } })
        local l = { { id = 80 }, { id = id, complete = true } }
        R.Order(l, pos, 40)
        return l
    end
    local l = run(81, 1500)
    check(l[2].routeStep == 1 and l[1].routeStep == 2, "ready hand-in nearby: first, before the near camp")
    l = run(82, 4000)
    check(l[1].routeStep == 1 and l[2].routeStep == 2, "ready hand-in far off: the near camp first")
end

--- The target: a new quest makes another stop a little cheaper - the arrow stays; one on the way is taken.
do
    R._test.reset()
    quest(70, { { "Gnoll", { { 500, 0 } } } }, { { 500, 2000 } })
    quest(71, { { "Murloc", { { -300, 0 } } } }, { { -300, 2000 } })
    local function first(l, p)
        local st, o = R.Order(l, p, 40)
        return st[o[1]].members[1].q
    end
    check(first({ { id = 70 } }, pos) == 70, "one quest: its camp is the target")
    check(first({ { id = 70 }, { id = 71 } }, pos) == 70, "a nearer camp taken on: the target stays")
    -- One right on the way there: done first.
    quest(73, { { "Imp", { { 250, 0 } } } }, { { 250, 2000 } })
    check(first({ { id = 70 }, { id = 71 }, { id = 73 } }, { cont = 1, wx = 100, wy = 0 }) == 73, "on the way: taken")
    R._test.reset()
    check(first({ { id = 70 } }, pos) == 70, "the target again")
    -- Walked away from it: the nearer one now.
    quest(72, { { "Ogre", { { 500, 3000 } } } }, { { 500, 3500 } })
    check(first({ { id = 70 }, { id = 71 }, { id = 72 } }, { cont = 1, wx = -250, wy = 0 }) == 71, "walked away: given up")
    -- The target done: the next one.
    check(first({ { id = 70 } }, pos) == 70, "done: the next stop")
    R._test.reset()
end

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

-- Done in two camps: the near one (a bit thinner) beats the busiest far away; with another quest's camp beside
-- the far one, the far one wins (both done on one trip).
do
    local camp = function(x, n)
        local out = {}
        for k = 1, n do out[#out + 1] = { x + k * 10, 0 } end
        return out
    end
    local g = { pts = pts((function()
        local t = camp(4000, 8)
        for _, p in ipairs(camp(300, 5)) do t[#t + 1] = p end
        return t
    end)()) }
    local list2 = T.clusters(g, 1)
    check(#list2 == 2 and list2[1].x > 3000 and list2[2].x < 1000, "two camps, busiest first")
    R.Forget()
    cache = {}
    Q[61] = { objectives = { { "Kobold", (function()
        local t = camp(4000, 8)
        for _, p in ipairs(camp(300, 5)) do t[#t + 1] = p end
        return t
    end)() } }, turnin = { { 0, 0 } } }
    local st = R.Order({ { id = 61 } }, pos, 40)
    local nearCamp = false
    for _, s in ipairs(st) do if s.x > 200 and s.x < 1000 then nearCamp = true end end
    check(nearCamp, "the near camp is taken over the busiest far one")
    -- A few steps towards the far camp do not move the route there (the chosen camp stays unless clearly beaten);
    -- standing at the far camp does.
    local function campOf(px)
        R.Forget()
        local stops = R.Order({ { id = 61 } }, { cont = 1, wx = px, wy = 0 }, 40)
        for _, st in ipairs(stops) do
            for _, m in ipairs(st.members) do if m.kind == "obj" then return st.x end end
        end
    end
    check(campOf(2000) < 1000, "the chosen camp stays after walking a bit")
    check(campOf(3600) > 3000, "standing by the other camp, the route goes there")
    R.Forget()
    cache = {}
    Q[62] = { objectives = { { "Gnoll", camp(4100, 6) } }, turnin = { { 4000, 100 } } }
    local st2 = R.Order({ { id = 61 }, { id = 62 } }, { cont = 1, wx = 1500, wy = 0 }, 40)
    local farCamp = 0
    for _, s in ipairs(st2) do
        for _, m in ipairs(s.members) do if m.q == 61 and m.kind == "obj" and s.x > 3000 then farCamp = farCamp + 1 end end
    end
    check(farCamp == 1, "the camp beside another quest's wins: one trip for both")
    Q[61], Q[62] = nil, nil
    cache = {}
end

-- A place to use an item (made or bought first): no stop before the player has the item.
do
    R.Forget()
    cache = {}
    Q[71] = { objectives = { { "Spread incense", { { 900, 0 } } } }, turnin = { { 0, 0 } } }
    local orig = ns.QT.groups
    ns.QT.groups = function(id, mode)
        local list = orig(id, mode)
        if id == 71 and mode == "objective" then list[1].item = 555 end
        return list
    end
    local have = false
    ns.QT.owned = function() return have end
    local st = R.Order({ { id = 71 } }, pos, 40)
    local far = false
    for _, s in ipairs(st or {}) do if s.x > 800 then far = true end end
    check(not far, "no stop to use an item the player does not have yet")
    R.Forget()
    have = true
    st = R.Order({ { id = 71 } }, pos, 40)
    far = false
    for _, s in ipairs(st or {}) do if s.x > 800 then far = true end end
    check(far, "with the item: the place to use it is a stop")
    ns.QT.groups, ns.QT.owned, Q[71] = orig, nil, nil
    cache = {}
end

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
    -- A quest done in the very camp of a routed quest: a longer detour is fine, it comes first, before that camp.
    T.reset()
    quest(37, { { "Wolf pelt", { { 1050, 20 } } } }, nil)
    local marks2 = {
        { map = 1, x = 5, y = 4.5, giver = giver(906, { { id = 37, level = 10 } }) },    -- ~400 yd detour
        { map = 1, x = 5, y = 3, giver = giver(900, { { id = 30, level = 10 } }) },
    }
    ns.QG_OnMap = function() return marks2, 3 end
    R.Order({ { id = 20 } }, pp, 40)
    local picks2 = R.Pickups(pp, 10)
    local p37
    for _, r in ipairs(picks2) do if r.id == 37 then p37 = r end end
    check(p37 and p37.shared and p37.with == 20, "same camp as a routed quest: listed, with that quest")
    check(p37 and p37.detour > 250 and p37.step == 1, "a longer detour is fine, taken before that camp")
    check(picks2[1].id == 30, "a shared quest far off does not push a near one on the route down")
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
    -- Route.Steps: the same steps in order, the skipped one marked; the limit holds.
    local steps = R.Steps(false, a.key)
    check(#steps == 2 and steps[1].key == a.key and steps[1].skipped and steps[2].kind == "turnin"
        and not steps[2].skipped, "the steps ahead, the skipped one marked")
    check(#R.Steps(false, nil, 1) == 1, "at most limit steps")
    check(R.Steps(false)[1].key == R.Next(false).key, "Next is the first of Steps")
    check(R.Find(false, steps[2].key).kind == "turnin" and R.Find(false, "nowhere") == nil, "a step found by its key")
    -- A set of skipped steps (the panel's menu): each one passed over, each marked.
    local both = R.Steps(false, { [a.key] = true, [steps[2].key] = true })
    check(both[1].skipped and both[2].skipped, "a set of skipped steps: all marked")
    check(R.Next(false, { [a.key] = true }).kind == "turnin", "a set: the first skipped one passed over")
    check(R.Next(false, { [a.key] = true, [steps[2].key] = true }) == nil, "all skipped: no next step")
    check(R.StepsGen() == R.StepsGen(), "the steps' generation is stable while nothing changes")
    R.Clear()
    check(#R.Steps() == 0, "cleared: no steps")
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

-- A wide area: the mobs spread over 1000 yards, the busiest part at the far end. The player standing among them at
-- the near end is there already: the step's spot is where they stand, and Route.Inside says so.
do
    T.reset()
    local spread = {}
    for x = 0, 1000, 60 do spread[#spread + 1] = { x, 0 } end
    for i = 1, 12 do spread[#spread + 1] = { 950 + i, 5 } end -- (the busy camp at 950)
    local g = { label = "Wolves", pts = pts(spread) }
    for _, p in ipairs(g.pts) do p.map, p.x, p.y = 1, p.wx / 10000, p.wy / 10000 end
    check(T.inArea(g, 1, 130, 20), "among the mobs at the near end: inside")
    check(not T.inArea(g, 1, 130, 400), "300 yards off the line of mobs: outside")
    check(not T.inArea(g, 2, 130, 20), "another continent: outside")
    local few = { pts = pts({ { 0, 0 }, { 10, 0 } }) }
    check(not T.inArea(few, 1, 0, 0), "two points are no area (their own spot)")
    local spot = T.localSpot(g, 1, { x = 130, y = 20 })
    check(spot and spot.x < 300 and spot.here and spot.map == 1, "local spot where the player stands")
    check(T.localSpot(g, 1, { x = 130, y = 600 }) == nil, "no local spot outside")
    ns.QT.groups = function(id, mode)
        if id ~= 901 then return {} end
        if mode == "objective" then return { g } end
        return { { label = "giver", pts = pts({ { -2000, 0 } }) } }
    end
    local stops, order = R.Order({ { id = 901 } }, { cont = 1, wx = 130, wy = 20 }, 42)
    local first = stops and stops[order[1]]
    check(first and first.x < 300, "the route's objective stop is where the player stands, not the busy camp: "
        .. tostring(first and first.x))
    -- Away from the mobs: the busy camp again.
    T.reset()
    stops, order = R.Order({ { id = 901 } }, { cont = 1, wx = 2500, wy = 0 }, 43)
    first = stops and stops[order[1]]
    check(first and first.x > 900, "from afar: the busiest camp")
    -- The step knows its area.
    local st = T.stopStep({ map = 1, mx = 0.1, my = 0.1, label = "Wolves", members = { { q = 901, kind = "obj", g = g },
        { q = 902, kind = "turnin" } } })
    check(st.kind == "obj" and st.quests[1] == 901 and st.turnins and st.turnins[1] == 902, "mixed stop: objective first, turn-in kept")
    check(st.doing[901] and not st.doing[902], "doing set")
    check(R.Inside(st, 1, 400, 10) and not R.Inside(st, 1, 400, 500), "Route.Inside by the step's areas")
end

-- Near first: from the hub, a quest 300 yards behind and one 2000 yards ahead, both handed in at the hub. Both
-- orders walk 4600 yards; the near quest comes first (not a trip to the far end and back for it).
do
    T.reset()
    local QQ = {
        [911] = { obj = { { -300, 0 } }, turnin = { { 0, 0 } } },
        [912] = { obj = { { 2000, 0 } }, turnin = { { 0, 10 } } },
    }
    ns.QT.groups = function(id, mode)
        local q = QQ[id]
        if not q then return {} end
        if mode == "objective" then return { { key = "k" .. id, label = "o" .. id, pts = pts(q.obj) } } end
        return { { label = "t" .. id, pts = pts(q.turnin) } }
    end
    local list = { { id = 911 }, { id = 912 } }
    local stops, order = R.Order(list, { cont = 1, wx = 0, wy = 0 }, 44)
    local first = stops and stops[order[1]]
    check(first and first.x < 0, "the quest close by first: " .. tostring(first and first.x))
    check(list[1].routeStep == 1, "the near quest is step 1")
end

-- A quest with a thin camp near the player and a busy one at the far end beside its quest giver: the near camp.
do
    T.reset()
    local far = {}
    for i = 1, 20 do far[#far + 1] = { 2000 + i * 3, 0 } end
    local near = { { 250, 0 }, { 255, 5 }, { 260, 0 }, { 250, 8 } }
    local all = {}
    for _, p in ipairs(far) do all[#all + 1] = p end
    for _, p in ipairs(near) do all[#all + 1] = p end
    ns.QT.groups = function(id, mode)
        if id ~= 921 then return {} end
        if mode == "objective" then return { { key = "k921", label = "Boars", pts = pts(all) } } end
        return { { label = "giver", pts = pts({ { 2050, 0 } }) } }
    end
    local stops, order = R.Order({ { id = 921 } }, { cont = 1, wx = 0, wy = 300 }, 45)
    local first = stops and stops[order[1]]
    check(first and first.x < 600, "the thin camp near the player, not the busy one by the far hub: "
        .. tostring(first and first.x))
end

-- A quest done in two zones: 120 mobs in the other zone (map 2, 2500 yards off) and 6 in the player's zone (map 1,
-- under 10% of the busiest): the camp in the player's zone is still a place, and it is chosen.
do
    T.reset()
    local all = {}
    for i = 1, 120 do all[#all + 1] = { cont = 1, wx = 2500 + (i % 10) * 20, wy = math.floor(i / 10) * 20, map = 2 } end
    for i = 1, 6 do all[#all + 1] = { cont = 1, wx = 200 + i * 4, wy = 0, map = 1 } end
    ns.QT.groups = function(id, mode)
        if id ~= 925 then return {} end
        if mode == "objective" then return { { key = "k925", label = "Wolves", pts = all } } end
        return { { label = "giver", pts = pts({ { 2600, 0 } }) } }
    end
    local stops, order = R.Order({ { id = 925 } }, { cont = 1, wx = -300, wy = 0 }, 44)
    local first = stops and stops[order[1]]
    check(first and first.x < 600, "two zones: the camp in the player's zone, not the busy one in the other: "
        .. tostring(first and first.x))
end

-- Follow-up quests: 951 (complete) is handed in at (800, 0); that NPC then gives 952, done at a camp (900, 300) and
-- handed in at (800, 0) again. 952 is planned: its camp after 951's turn-in, never before it; the turn-in step says
-- what is taken there. A follow-up whose camp is far off (953, 5000 yards) is not planned.
do
    T.reset()
    local QQ = {
        [951] = { turnin = { { 800, 0 } } },
        [952] = { obj = { { 900, 300 }, { 905, 305 } }, turnin = { { 800, 0 } } },
        [953] = { obj = { { 5800, 0 } }, turnin = { { 800, 0 } } },
    }
    -- (with map percent: steps are made of stops that have them)
    local function mpts(list)
        local out = pts(list)
        for _, p in ipairs(out) do p.map, p.x, p.y = 1, p.wx / 100, p.wy / 100 + 10 end
        return out
    end
    ns.QT.groups = function(id, mode)
        local q = QQ[id]
        if not q then return {} end
        if mode == "objective" then
            return q.obj and { { key = "k" .. id, label = "o" .. id, pts = mpts(q.obj) } } or {}
        end
        return { { label = "t" .. id, pts = mpts(q.turnin) } }
    end
    _G.UnitLevel = function() return 20 end
    ns.QG_FollowUps = function(a) return a == 951 and { 952, 953 } or {} end
    local list = { { id = 951, complete = true } }
    local stops, order = R.Order(list, { cont = 1, wx = 0, wy = 0 }, 49)
    local seq, turnAt, campAt = {}, nil, nil
    for k, i in ipairs(order or {}) do
        for _, m in ipairs(stops[i].members) do
            seq[#seq + 1] = m.q .. m.kind
            if m.q == 951 and m.kind == "turnin" then turnAt = turnAt or k end
            if m.q == 952 and m.kind == "obj" then campAt = k end
            check(m.q ~= 953, "the far follow-up is not planned")
        end
    end
    check(turnAt and campAt and campAt > turnAt, "the follow-up's camp after the turn-in that gives it: "
        .. table.concat(seq, " "))
    local first = R.Next(false)
    check(first and first.kind == "turnin" and first.takes and first.takes[1] == 952,
        "the turn-in step names the quest taken there")
    check(first and first.key ~= (R.Steps(false)[2] or {}).key, "the follow-up's steps have keys of their own")
    -- The turn-in skipped: the follow-up taken there is skipped with it (never its camp for a quest not taken).
    local after = R.Next(false, { [first.key] = true })
    check(after == nil, "the turn-in skipped: its follow-up's steps skipped too: " .. tostring(after and after.key))
    local all = R.Steps(false, { [first.key] = true })
    local allSkipped = true
    for _, st in ipairs(all) do
        if not st.skipped then allSkipped = false end
    end
    check(allSkipped, "the panel marks the follow-up's steps skipped too")
    -- Taken (in the log now): planned as an ordinary quest, no follow-up any more.
    T.reset()
    ns.QG_FollowUps = function() return {} end
    stops, order = R.Order({ { id = 952 } }, { cont = 1, wx = 0, wy = 0 }, 50)
    check(stops and #stops >= 1, "the quest once taken: an ordinary stop")
    ns.QG_FollowUps = nil
end

-- Every hand-in of the log is in the route, near or far (quest A 3000 yards east, C handed in halfway there,
-- D handed in 1500 yards off to the side), and /qb route says why a quest is left out.
do
    T.reset()
    local QQ = {
        [931] = { obj = { { 3000, 0 } }, turnin = { { 3050, 0 } } },
        [932] = { turnin = { { 1500, 40 } } },
        [933] = { turnin = { { 0, 1500 } } },
    }
    ns.QT.groups = function(id, mode)
        local q = QQ[id]
        if not q then return {} end
        if mode == "objective" then
            return q.obj and { { key = "k" .. id, label = "o" .. id, pts = pts(q.obj) } } or {}
        end
        return { { label = "t" .. id, pts = pts(q.turnin) } }
    end
    local list = { { id = 931 }, { id = 932, complete = true }, { id = 933, complete = true }, { id = 999 } }
    local stops = R.Order(list, { cont = 1, wx = 0, wy = 0 }, 46)
    check(stops and list[1].routeStep and list[2].routeStep and list[3].routeStep, "every hand-in is planned")
    check(list[2].routeStep < list[1].routeStep, "the one on the way before the far quest")
    local planned, why, listed = R.Explain()
    check(#planned == #stops, "Explain: the planned stops")
    check(listed[999] and why[999] and why[999]:find("no known place"), "Explain: why a quest is left out")
end

-- Quests to take on the way, along the whole route: each just before the stop it is fitted in front of (not only
-- before the first one).
do
    T.reset()
    cache = {}
    local function mapPts(list)
        local out = pts(list)
        for _, p in ipairs(out) do p.map, p.x, p.y = 1429, p.wx / 100, p.wy / 100 end
        return out
    end
    ns.QT.groups = function(id, mode)
        if id ~= 941 then return {} end
        if mode == "objective" then return { { key = "Wolf", label = "Wolf", pts = mapPts({ { 1000, 0 } }) } } end
        return { { label = "Marshal", pts = mapPts({ { 1000, 1000 } }) } }
    end
    local giver = function(id, qs) return { kind = 1, id = id, quests = qs } end
    local marks = {
        { map = 1429, x = 5, y = 0.2, giver = giver(951, { { id = 961, level = 10 } }) },   -- on the way to the wolves
        { map = 1429, x = 10.3, y = 5, giver = giver(952, { { id = 962, level = 10 } }) },  -- on the way to the marshal
    }
    ns.QG_OnMap = function() return marks, 7 end
    local pp = { cont = 1, wx = 0, wy = 0, map = 1429 }
    R.Order({ { id = 941 } }, pp, 49)
    local picks = R.Pickups(pp, 10)
    check(#picks == 2, "both givers on the way: " .. #picks)
    local steps = R.Steps(true)
    local kinds = {}
    for _, st in ipairs(steps) do kinds[#kinds + 1] = st.kind .. (st.kind == "take" and st.quests[1] or "") end
    check(table.concat(kinds, ",") == "take961,obj,take962,turnin", "each taken before its stop: " .. table.concat(kinds, ","))
end

-- Hand-ins side by side are made one after another, before going on.
do
    local function st(x, kind, pre) return { x = x, y = 0, members = { { q = x, kind = kind } }, pre = pre or {} } end
    local stops = { st(0, "turnin"), st(3000, "obj"), st(200, "turnin"), st(150, "turnin", { 2 }) }
    local out = T.together({ 1, 2, 3, 4 }, stops)
    check(out[1] == 1 and out[2] == 3 and out[3] == 2 and out[4] == 4,
        "the hand-in beside is made at once, one not ready yet is not: " .. table.concat(out, ","))
end

-- The Hearthstone: cheaper to one stop only (the most hand-ins near the inn), from any stop - never twice.
do
    local function stop(x, hand)
        local members = {}
        for n = 1, hand do members[n] = { q = n, kind = "turnin" } end
        return { x = x, y = 0, members = members }
    end
    local stops = { stop(100, 0), stop(5000, 2), stop(5100, 3) }
    local M = { [0] = {}, {}, {}, {} }
    local old = ns.Hearth
    ns.Hearth = { Options = function() return { { cont = 1, wx = 5000, wy = 0, cost = 100, long = true, radius = 250 } } end }
    R._test.addJumps(M, stops, { cont = 1, x = 0, y = 0 })
    check(M[0][3] and M[1][3] and M[2][3] == nil, "to the stop with most hand-ins, from here and from far stops")
    check(M[0][2] == nil and M[1][2] == nil, "no other stop by hearth")
    ns.Hearth = old
end

-- A picked quest the plan has no stop for (the other continent): a step straight to it, the near continent first.
do
    local function group(list)
        local out = {}
        for _, c in ipairs(list) do out[#out + 1] = { cont = c[3], wx = c[1], wy = c[2], map = 100 + c[3], x = 50, y = 40 } end
        return { { label = "there", pts = out } }
    end
    local groups = ns.QT.groups
    local far = group({ { 300, 300, 0 } })
    local both = group({ { 300, 300, 0 }, { 700, 700, 1 } })
    ns.QT.groups = function(id) return id == 901 and far or both end
    local nx = R.PickStep(901, 1)
    check(nx and nx.map == 100 and nx.quests[1] == 901 and nx.kind == "obj", "only on the other continent: led there")
    nx = R.PickStep(902, 1)
    check(nx and nx.map == 101, "also on this continent: this one")
    ns.QT.groups = function() return {} end
    check(R.PickStep(903, 1) == nil, "nowhere known: no step")
    ns.QT.groups = groups
end

print(("Route Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
