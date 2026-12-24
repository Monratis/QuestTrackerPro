-- Unit tests for Walk.lua (walks from our graph, Nav.lua) and the route planned over them (Route.lua): a mountain
-- between the player and a near camp sends the route the long way only when the walk says so.
-- Run with: lua.exe tests/test_walk.lua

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

local refreshed = 0
local settings = {}
local Q, cache = {}, {}
local function pts(list)
    local out = {}
    for _, c in ipairs(list) do
        out[#out + 1] = { cont = 1, wx = c[1], wy = c[2], map = 1, x = c[1] / 100, y = c[2] / 100 }
    end
    return out
end
local ns = {
    Nav = nav,
    QT_Refresh = function() refreshed = refreshed + 1 end,
    QT = {
        settings = function() return settings end,
        groups = function(id, mode)
            local k = id .. mode
            if cache[k] then return cache[k] end
            local out = {}
            local q = Q[id]
            if q and mode == "objective" then
                out[1] = { key = "k", label = "obj" .. id, pts = pts(q.obj) }
            elseif q and mode == "turnin" then
                out[1] = { label = "giver", pts = pts(q.turnin) }
            end
            cache[k] = out
            return out
        end,
        objectiveDone = function() return false end,
    },
}
assert(addonfile("Walk.lua"))("QuestTrackerPro", ns)
assert(addonfile("Route.lua"))("QuestTrackerPro", ns)
local Walk, R = ns.Walk, ns.Route

-- Walk.lua alone: walks kept, known walks not asked again, walks from the player, travel times.
do
    local a, b, c = { cont = 1, x = 1000, y = 0 }, { cont = 1, x = 2000, y = 0 }, { cont = 1, x = 3000, y = 0 }
    local got = {}
    Walk.Need(a, { a, b, c }, function(ok) got[#got + 1] = ok end)
    flush()
    check(got[1] == true and math.abs(Walk.Get(a, c) - 2000) < 1, "walk kept")
    local before = asked
    Walk.Need(a, { b, c }, function(ok) got[#got + 1] = ok end)
    check(asked == before and got[2] == true, "known walks are not asked again")
    local row
    Walk.From({ cont = 1, x = 0, y = 0 }, { a, { cont = 2, x = 5, y = 5 } }, function(r) row = r end)
    flush()
    check(row and math.abs(row[1] - 1000) < 1 and row[2] == nil, "from the player; another continent left out")
    local here = { cont = 1, x = 0, y = 0 }
    local ready = 0
    check(Walk.Seconds(here, c, function() ready = ready + 1 end) == nil, "travel time: worked out later")
    flush()
    check(ready == 1 and math.abs(Walk.Seconds(here, c) - 3000 / 7) < 1, "travel time on foot")
    check(Walk.Seconds(here, { cont = 2, x = 0, y = 0 }) == false, "another continent: no walk")
    -- A boat (from the client's transport paths): Menethil Harbor (continent 0, -3905,-586) - Theramore (continent 1,
    -- -4016,-4741), 190 s; Alliance only.
    _G.UnitFactionGroup = function() return "Alliance" end
    nav.Has = function(cont) return cont == 0 or cont == 1 end
    local quay = { cont = 0, x = -3905, y = -1000 }
    local far = { cont = 1, x = -4016, y = -5000 }
    ready = 0
    local onReady = function() ready = ready + 1 end
    check(Walk.Seconds(quay, far, onReady) == nil, "by boat: worked out later")
    Walk.Seconds(quay, far, onReady)
    check(ready == 0, "asked again while on its way: no refresh until an answer comes (no loop)")
    flush()
    Walk.Seconds(quay, far) -- (now the walk on from the far dock is asked for)
    flush()
    local want = 414 / 7 + 190 + 259 / 7
    local got2 = Walk.Seconds(quay, far)
    check(ready >= 1 and got2 and math.abs(got2 - want) < 1, "walk to the dock, the boat, walk on: " .. tostring(got2))
    local _, plans = Walk.SecondsMany(quay, { far })
    local ride = plans and plans[1] and plans[1][1]
    check(ride and #plans[1] == 1 and ride.from.area == 150 and ride.to.area == 513,
        "the way taken: one boat, Menethil Harbor to Theramore")
    _G.UnitFactionGroup = function() return "Horde" end
    local horde = Walk.Seconds(quay, far)
    check(horde == nil or horde > want + 100, "the boat is not for the Horde: " .. tostring(horde))
    -- Only as far as the target: the search is told which walks matter; a dock it says is farther is not asked again
    -- until a target farther than that comes.
    do
        _G.UnitFactionGroup = function() return "Alliance" end
        Walk.Reset()
        local plain, jobs = nav.Costs, {}
        nav.Costs = function(cont, x, y, targets, done, live, urgent, upto)
            jobs[#jobs + 1] = { n = #targets, upto = upto }
            local out, raw, most = {}, {}, upto and upto.min or 0
            for i, t in ipairs(targets) do
                if upto and upto.idx[i] then most = math.max(most, yards(x, y, t)) end
            end
            for i, t in ipairs(targets) do
                local v = yards(x, y, t)
                if upto and v > most then out[i] = false else out[i] = v end
            end
            out.reach = upto and most or nil
            pending[#pending + 1] = { x = x, y = y, targets = {}, done = function() done(out) end }
        end
        local close = { cont = 0, x = -3905, y = -900 }
        Walk.Seconds(quay, close)
        flush()
        check(jobs[1] and jobs[1].upto and next(jobs[1].upto.idx), "the target is the walk that must be known")
        local before = #jobs
        check(math.abs(Walk.Seconds(quay, close) - 100 / 7) < 1, "the near target's time")
        flush()
        check(#jobs == before, "docks farther than the target are not asked again: " .. (#jobs - before))
        Walk.Seconds(quay, { cont = 0, x = -3905, y = 3000 })
        flush()
        check(#jobs > before, "a farther target: the docks are asked again")
        nav.Costs = plain
        Walk.Reset()
        _G.UnitFactionGroup = function() return "Horde" end
    end
    do
        local plain = ns.Caves
        ns.Caves = { At = function(_, x) return x > 500 and { id = 1 } or nil end,
            Entrance = function() return { x = 600, y = 0, cave = { id = 1 } } end, PlayerIn = function() end }
        check(Walk.BothWays({ cont = 1, x = 0, y = 0 }, { cont = 1, x = 100, y = 0 }), "open ground: one walk both ways")
        check(not Walk.BothWays({ cont = 1, x = 0, y = 0 }, { cont = 1, x = 900, y = 0 }), "into a cave: asked each way")
        ns.Caves = plain
    end
    -- A city inside the mountain (Ironforge, map 87 from -5100,-1200 to -4600,-700): through its gates.
    ns.QT.zone = { areaToMap = { [1537] = 87 } }
    ns.QT.toWorld = function(map, x, y)
        if map == 87 then return 0, -5100 + x * 5, -1200 + y * 5 end
    end
    local outside = { cont = 0, x = -5079, y = 0 }
    local inn = { cont = 0, x = -4900, y = -950 }
    local yardsIn
    Walk.From(outside, { inn }, function(r) yardsIn = r and r[1] end)
    flush()
    local viaGate = 796 + math.sqrt(179 ^ 2 + 154 ^ 2) * 1.25
    check(yardsIn and math.abs(yardsIn - viaGate) < 1, "into Ironforge through its gates: " .. tostring(yardsIn))
    ns.QT.zone, ns.QT.toWorld = nil, nil
    -- The Hearthstone and teleports from where the player stands: a long-cooldown one only when asked for.
    ns.Hearth = { Options = function()
        return { { key = "hearth", place = "Inn", cont = 1, wx = 9000, wy = 0, cost = 165, long = true } }
    end }
    local from, goal = { cont = 1, x = 0, y = 0 }, { cont = 1, x = 9100, y = 0 }
    local function ask(long)
        local out, plans
        for _ = 1, 3 do
            out, plans = Walk.SecondsMany(from, { goal }, nil, long)
            flush()
        end
        return out[1], plans[1]
    end
    local secs, way = ask(false)
    check(secs and math.abs(secs - 9100 / 7) < 1 and not way[1], "the Hearthstone not used unasked: " .. tostring(secs))
    secs, way = ask(true)
    check(secs and math.abs(secs - (165 + 100 / 7)) < 1 and way[1] and way[1].teleport.place == "Inn",
        "by the Hearthstone: " .. tostring(secs))
    ns.Hearth = nil
    nav.Has = function(cont) return cont == 1 end
    settings.realPaths = false
    check(Walk.Api(1) == nil, "the option off: no walks")
    settings.realPaths = nil
    check(Walk.Api(2) == nil, "no graph for that continent")
end

-- The route: the player at 0,0. Camp A 1000 yards north looks nearest, but a mountain between the player and A
-- makes that walk 6000 yards (A is open to the east); camp B is 1500 yards east. Both hand in at 0,3000.
-- Straight: A, B, hub (4303 yards) beats B, A, hub (6465). Walked: A first costs 9303, B first 6465.
Walk._test.reset()
WALL["0,0>1000,0"] = 6000
Q[1] = { obj = { { 1000, 0 } }, turnin = { { 0, 3000 } } }
Q[2] = { obj = { { 0, 1500 } }, turnin = { { 0, 3000 } } }
local list = { { id = 1 }, { id = 2 } }
local pos = { cont = 1, wx = 0, wy = 0 }
R.Order(list, pos, 40)
check(list[1].routeStep == 1, "straight lines first: the near camp A first")
refreshed = 0
flush()
check(refreshed >= 1, "the tracker is told when the walks are in")
R.Order(list, pos, 40)
check(list[2].routeStep == 1 and list[1].routeStep == 2, "over the real walks: camp B first, A after the mountain")
local pins = R.MapPins()
check(pins[1] and #pins[1] >= 2, "the map marks have the stops")

-- The option off: straight lines as before, nothing asked.
settings.realPaths = false
R.Clear()
Walk._test.reset()
local before = asked
cache = {}
R.Order(list, pos, 40)
check(asked == before and list[1].routeStep == 1, "real routes off: the straight-line route")

-- The drawn way on the mesh (Mesh.lua): taken when it answers, the graph's way when it does not; a long way has its
-- first stretch shaped and the rest from the graph.
do
    settings.realPaths = true
    local meshAnswer, meshAsked = true, {}
    ns.Mesh = {
        Has = function(cont) return cont == 1 end,
        Path = function(_, x, y, tx, ty, done)
            meshAsked[#meshAsked + 1] = { x = x, y = y, tx = tx, ty = ty }
            done(meshAnswer and { { x = x, y = y, z = 1 }, { x = (x + tx) / 2, y = 7, z = 1 }, { x = tx, y = ty, z = 1 } }
                or nil)
        end,
    }
    local graph = 0
    nav.Path = function(_, x, y, tx, ty, done)
        graph = graph + 1
        local out = { { x = x, y = y } }
        for i = 1, 10 do out[#out + 1] = { x = x + (tx - x) * i / 10, y = y + (ty - y) * i / 10 } end
        done(out, 0)
    end
    local function way(tx)
        local got
        Walk.Path({ cont = 1, x = 0, y = 0 }, { cont = 1, x = tx, y = 0, noCave = true }, function(p) got = p end)
        return got
    end
    local near = way(500)
    check(near and #near == 3 and near[2].y == 7 and graph == 0, "a near goal: the mesh's way, the graph not asked")
    local far = way(3000)
    check(graph == 1 and meshAsked[#meshAsked].tx == 900, "a far goal: the graph's way, its first stretch on the mesh")
    check(far and far.refined == 3 and far[3].x == 900 and far[#far].x == 3000 and #far == 10,
        "the mesh's points first, the graph's after them: " .. tostring(far and #far))
    meshAnswer = false
    check(#way(500) == 11 and #way(3000) == 11 and not way(3000).refined, "no answer from the mesh: the graph's way")
    -- The graph's way is there before the mesh has answered.
    local meshDone
    ns.Mesh.Path = function(_, _, _, _, _, done) meshDone = done end
    local early, final
    Walk.Path({ cont = 1, x = 0, y = 0 }, { cont = 1, x = 500, y = 0, noCave = true }, function(p) final = p end, nil,
        function(p) early = p end)
    check(early and #early == 11 and not final, "the graph's way shown while the mesh still searches")
    meshDone({ { x = 0, y = 0 }, { x = 500, y = 0 } })
    check(final and #final == 2, "then the mesh's way")
    ns.Mesh, nav.Path = nil, nil
end

print(("Walk Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
