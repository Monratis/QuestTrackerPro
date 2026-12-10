-- Quest Tracker Pro: a route through the quests here, instead of "nearest first".
--
-- Stops are places, not quests: each open objective of a quest here is the densest spot of where it is done (its
-- spawn points bucketed into GRID-yard cells, the busiest 3x3 block), the same for each turn-in. Stops closer than
-- MERGE yards are one stop, so two quests done in one camp are one step. A quest's turn-in comes after all of its
-- objectives (also for quests not finished yet: "do A and B, then hand both in at the hub"), and the order of the
-- stops is the shortest walk from the player through all of them (an open path, it never comes back):
--   * up to EXACT stops: the best order there is (Held-Karp over subsets, with the turn-in rule),
--   * more (up to LIMIT): nearest first, then moving single stops to cheaper places until nothing improves.
-- Each quest gets e.routeStep: the number of the first stop where it has something to do; quests sharing a stop share
-- the number. Quests without a place on this continent, and quests too hard yet, get none (the tracker lists them
-- after, as before).
--
-- Cost: the plan is kept until the quest log, the zone or the list of quests changes (Route.Forget), so the tracker's
-- frequent redraws only read it. Walking far from where it was made (REPLAN yards, at most once per REPLAN_SECONDS)
-- plans again, and the new order is taken only when it is clearly shorter (KEEP), so the numbers do not jump.
local _, ns = ...

local Route = {}
ns.Route = Route

local GRID = 100           -- yards: the cells spawn points are counted in
local MERGE = 150          -- yards: stops this close are one
local EXACT = 9            -- stops ordered exactly
local LIMIT = 24           -- stops routed at all (the nearest ones)
local REPLAN = 300         -- yards walked from where the plan was made before planning again
local REPLAN_SECONDS = 20
local KEEP = 0.85          -- a new plan replaces the old one only when this much shorter or better

local floor, sqrt, huge = math.floor, math.sqrt, math.huge

---------------------------------------------------------------------------
-- Where a group of points is done: its densest spot (cached on the group: groups() keeps its tables)
---------------------------------------------------------------------------
-- The places a group is done on continent `cont`, busiest first: the centre of each busy 3x3 block of cells, kept
-- only when SPOT_APART yards from a busier one and with at least SPOT_SHARE of the busiest one's points; at most
-- SPOTS. { { cont, x, y, label, n, map, mx, my } }, cached on the group (groups() keeps its tables).
local SPOTS, SPOT_APART, SPOT_SHARE = 3, 400, 0.25
local function clusters(g, cont)
    if not cont then return nil end
    local all = g.routeSpots
    if not all then
        all = {}
        g.routeSpots = all
    end
    local list = all[cont]
    if list ~= nil then return list or nil end
    local count, cells = {}, {}
    for _, p in ipairs(g.pts or {}) do
        if p.cont == cont and p.wx then
            local k = floor(p.wx / GRID) .. ":" .. floor(p.wy / GRID)
            if not count[k] then cells[#cells + 1] = p end
            count[k] = (count[k] or 0) + 1
        end
    end
    if #cells == 0 then
        all[cont] = false
        return nil
    end
    -- Each cell's block (the cell and its eight neighbours), its first point standing for it.
    local blocks = {}
    for _, p in ipairs(cells) do
        local cx, cy = floor(p.wx / GRID), floor(p.wy / GRID)
        local n = 0
        for dx = -1, 1 do
            for dy = -1, 1 do n = n + (count[(cx + dx) .. ":" .. (cy + dy)] or 0) end
        end
        blocks[#blocks + 1] = { p = p, n = n, cx = cx, cy = cy }
    end
    table.sort(blocks, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        if a.p.wx ~= b.p.wx then return a.p.wx < b.p.wx end
        return a.p.wy < b.p.wy
    end)
    list = {}
    for _, bk in ipairs(blocks) do
        if #list >= SPOTS or bk.n < blocks[1].n * SPOT_SHARE then break end
        -- (a block next to a place already kept is that place: skipped before its points are summed)
        local near = false
        local bx, by = (bk.cx + 0.5) * GRID, (bk.cy + 0.5) * GRID
        for _, o in ipairs(list) do
            if sqrt((o.x - bx) ^ 2 + (o.y - by) ^ 2) < SPOT_APART - GRID * 1.5 then
                near = true
                break
            end
        end
        if not near then
        -- The centre of the points in the block (and on the block's own map, in map percent: RouteMap.lua).
        local sx, sy, n, mx, my, mn = 0, 0, 0, 0, 0, 0
        for _, p in ipairs(g.pts) do
            if p.cont == cont and p.wx and math.abs(floor(p.wx / GRID) - bk.cx) <= 1
                and math.abs(floor(p.wy / GRID) - bk.cy) <= 1 then
                sx, sy, n = sx + p.wx, sy + p.wy, n + 1
                if p.map and p.map == bk.p.map and p.x then mx, my, mn = mx + p.x, my + p.y, mn + 1 end
            end
        end
        local c = { cont = cont, x = sx / n, y = sy / n, label = g.label, n = bk.n }
        if mn > 0 then c.map, c.mx, c.my = bk.p.map, mx / mn, my / mn end
        local far = true
        for _, o in ipairs(list) do
            if sqrt((o.x - c.x) ^ 2 + (o.y - c.y) ^ 2) < SPOT_APART then
                far = false
                break
            end
        end
        if far then list[#list + 1] = c end
        end
    end
    all[cont] = list
    return list
end

-- The busiest place of a group on `cont` (the first of clusters); cached on the group as before.
local function cluster(g, cont)
    if not cont then return nil end
    local spots = g.routeSpot
    if not spots then
        spots = {}
        g.routeSpot = spots
    end
    local c = spots[cont]
    if c ~= nil then return c or nil end
    local list = clusters(g, cont)
    c = list and list[1]
    spots[cont] = c or false
    return c
end

local function apart(a, b)
    local dx, dy = a.x - b.x, a.y - b.y
    return sqrt(dx * dx + dy * dy)
end

-- The stops stop i needs before it: the other stops with an objective of a quest handed in at i.
local function needs(stops, i)
    local out = {}
    for _, m in ipairs(stops[i].members) do
        if m.kind == "turnin" then
            for j, t in ipairs(stops) do
                if j ~= i then
                    for _, o in ipairs(t.members) do
                        if o.q == m.q and o.kind ~= "turnin" then
                            out[#out + 1] = j
                            break
                        end
                    end
                end
            end
        end
    end
    return out
end

local function mixed(s)
    local t, o = false, false
    for _, m in ipairs(s.members) do
        if m.kind == "turnin" then t = true else o = true end
    end
    return t and o
end

-- Whether the stops can be put in an order that keeps every turn-in after its objectives (no loop of needs).
local function ordered(stops)
    local n = #stops
    local indeg, after = {}, {}
    for i = 1, n do indeg[i], after[i] = 0, {} end
    for i = 1, n do
        local seen = {}
        for _, j in ipairs(needs(stops, i)) do
            if not seen[j] then
                seen[j] = true
                indeg[i] = indeg[i] + 1
                after[j][#after[j] + 1] = i
            end
        end
    end
    local queue, done = {}, 0
    for i = 1, n do
        if indeg[i] == 0 then queue[#queue + 1] = i end
    end
    local k = 1
    while queue[k] do
        local i = queue[k]
        k = k + 1
        done = done + 1
        for _, j in ipairs(after[i]) do
            indeg[j] = indeg[j] - 1
            if indeg[j] == 0 then queue[#queue + 1] = j end
        end
    end
    return done == n
end

---------------------------------------------------------------------------
-- The stops: { x, y, label, members = { { q, kind = "obj" | "turnin" } }, pre = { stop indices before it } }
---------------------------------------------------------------------------
local STAY = 0.7
local chosenSpot, chosenCount = {}, 0 -- quest:objective -> the place chosen last (kept unless clearly beaten)
local function buildStops(list, pos)
    local QT = ns.QT
    local raw = {}
    local function add(spot, q, kind)
        raw[#raw + 1] = { x = spot.x, y = spot.y, label = spot.label, q = q, kind = kind, map = spot.map, mx = spot.mx,
            my = spot.my }
    end
    -- Objectives done in more than one place: each takes the place that fits best - near the player and the other
    -- quests' places, and busy (a thin camp counts as farther). Chosen against the player first, then once again
    -- against everything else chosen.
    local objOf, entries = {}, {}
    for _, e in ipairs(list) do
        if not e.later and not e.complete then
            local mine = {}
            for _, g in ipairs(QT.groups(e.id, "objective")) do
                -- (a place to use an item: not before the player has it - made or bought first)
                if not (g.key and QT.objectiveDone(e.id, g.key)) and not (g.item and QT.owned and not QT.owned(g.item)) then
                    local cands = clusters(g, pos.cont)
                    if cands and cands[1] then
                        local en = { cands = cands, spot = cands[1], ck = e.id .. ":" .. tostring(g.key or g.label) }
                        mine[#mine + 1] = en
                        entries[#entries + 1] = en
                    end
                end
            end
            objOf[e.id] = mine
        end
    end
    -- The score: how far (from the player, or from another place of the route - never much more than from the
    -- player) times how thin the camp is. The place chosen last time stays unless another is clearly better
    -- (STAY): a kill or a few steps never move the route to the other camp.
    local player = { x = pos.x or pos.wx or 0, y = pos.y or pos.wy or 0 }
    local function choose(en, anchors)
        local cands = en.cands
        if #cands < 2 then return end
        local top = cands[1].n
        local prev = chosenSpot[en.ck]
        local best, bestS
        for _, c in ipairs(cands) do
            local dp = apart(c, player)
            local d = dp
            for _, a in ipairs(anchors) do
                if a ~= en then
                    local dd = apart(c, a.spot or a) + 0.25 * dp
                    if dd < d then d = dd end
                end
            end
            local score = d * sqrt(top / c.n)
            -- (by place, not by table: the quest's data may have been read anew)
            if prev and apart(c, prev) < 1 then score = score * STAY end
            if not bestS or score < bestS then best, bestS = c, score end
        end
        en.spot = best
    end
    -- (the turn-ins pull too: a camp beside the quest giver saves the walk back)
    local anchors = {}
    for _, e in ipairs(list) do
        if not e.later then
            for _, g in ipairs(QT.groups(e.id, "turnin")) do
                local spot = cluster(g, pos.cont)
                if spot then anchors[#anchors + 1] = spot end
            end
        end
    end
    for _, en in ipairs(entries) do choose(en, anchors) end
    if #entries > 1 then
        for _, en in ipairs(entries) do anchors[#anchors + 1] = en end
        for _ = 1, 2 do
            for _, en in ipairs(entries) do choose(en, anchors) end
        end
    end
    if chosenCount > 400 then chosenSpot, chosenCount = {}, 0 end
    for _, en in ipairs(entries) do
        if chosenSpot[en.ck] == nil then chosenCount = chosenCount + 1 end
        chosenSpot[en.ck] = en.spot
    end
    for _, e in ipairs(list) do
        if not e.later then
            local id = e.id
            local objs = 0
            for _, en in ipairs(objOf[id] or {}) do
                add(en.spot, id, "obj")
                objs = objs + 1
            end
            if e.complete or objs > 0 then
                -- The turn-in: the nearest of its spots (one NPC as a rule).
                local best, bestD
                for _, g in ipairs(QT.groups(id, "turnin")) do
                    local spot = cluster(g, pos.cont)
                    if spot then
                        local d = apart(spot, pos)
                        if not bestD or d < bestD then best, bestD = spot, d end
                    end
                end
                if best then
                    add(best, id, "turnin")
                end
            end
        end
    end
    -- Only the quests nearest the player, whole (all of a quest's spots or none), up to LIMIT spots: a quest kept
    -- in part would be handed in with objectives left out, or done with its turn-in cut.
    if #raw > LIMIT then
        local byQ, quests = {}, {}
        -- (a quest is as near as its nearest objective: at a hub every turn-in is next to the player; a quest done
        -- already, or with no objective spot here, as near as its turn-in)
        for _, r in ipairs(raw) do
            local d = apart(r, pos)
            local e = byQ[r.q]
            if not e then
                e = { q = r.q, n = 0 }
                byQ[r.q] = e
                quests[#quests + 1] = e
            end
            e.n = e.n + 1
            if r.kind == "turnin" then
                if not e.dt or d < e.dt then e.dt = d end
            elseif not e.d or d < e.d then
                e.d = d
            end
        end
        for _, e in ipairs(quests) do e.d = e.d or e.dt end
        table.sort(quests, function(a, b)
            if a.d ~= b.d then return a.d < b.d end
            return a.q < b.q
        end)
        local keep, budget = {}, LIMIT
        for _, e in ipairs(quests) do
            if e.n <= budget then
                keep[e.q] = true
                budget = budget - e.n
            end
        end
        local left = {}
        for _, r in ipairs(raw) do
            if keep[r.q] then left[#left + 1] = r end
        end
        raw = left
    end
    -- Merge: each spot joins the first stop within MERGE yards whose order it keeps possible (a stop holding A's
    -- objective and B's turn-in, another B's objective and A's turn-in, could never both come first: then it is a
    -- stop of its own).
    local stops = {}
    for _, r in ipairs(raw) do
        local into
        for _, s in ipairs(stops) do
            if apart(s, r) <= MERGE then
                s.members[#s.members + 1] = { q = r.q, kind = r.kind }
                -- (a loop needs a stop with both a turn-in and an objective: only then is it looked at)
                if not mixed(s) or ordered(stops) then
                    into = s
                    break
                end
                s.members[#s.members] = nil
            end
        end
        if not into then
            into = { x = r.x, y = r.y, label = r.label, members = { { q = r.q, kind = r.kind } }, pre = {}, map = r.map,
                mx = r.mx, my = r.my }
            stops[#stops + 1] = into
        end
    end
    -- A turn-in comes after every other stop with an objective of its quest.
    for i, s in ipairs(stops) do
        local seen = {}
        for _, j in ipairs(needs(stops, i)) do
            if not seen[j] then
                seen[j] = true
                s.pre[#s.pre + 1] = j
            end
        end
    end
    for i, st in ipairs(stops) do
        st.i = i
        -- (where Walk.lua measures walks to and from it)
        st.place = { cont = pos.cont, x = st.x, y = st.y }
    end
    return stops
end

---------------------------------------------------------------------------
-- Ordering
---------------------------------------------------------------------------
local POW = {}
for i = 1, 31 do POW[i] = 2 ^ (i - 1) end

-- The cost of going from a to b (stops, or the player's position: a without i): the real walk when Walk.lua has it
-- (W, the plan's table of walks: W[i][j] from stop i, W[0][j] from where the player was), else the straight line. A
-- place with no walk to it (an island, the far side of a chasm) costs NOWALK times the straight line.
local NOWALK = 4
local UNKNOWN = 1.3
local W
local function dist(a, b)
    local row = W and W[a.i or 0]
    local v = row and b.i and row[b.i]
    if v then return v end
    if v == false then return NOWALK * apart(a, b) end
    -- (a walk not known yet among known ones: about what a walk costs over the straight line, so the planner does
    -- not lean towards the legs it knows least)
    return W and W.walked and UNKNOWN * apart(a, b) or apart(a, b)
end
local function has(mask, i) return floor(mask / POW[i]) % 2 == 1 end

local function pathCost(order, stops, pos)
    local cost, at = 0, pos
    for _, i in ipairs(order) do
        cost = cost + dist(at, stops[i])
        at = stops[i]
    end
    return cost
end

local function feasible(order, stops)
    local placed = {}
    for _, i in ipairs(order) do
        for _, j in ipairs(stops[i].pre) do
            if not placed[j] then return false end
        end
        placed[i] = true
    end
    return true
end

-- Held-Karp over subsets (open path from the player); honours `pre` unless free. nil when no order meets it.
local function exact(stops, pos, free)
    local n = #stops
    local full = POW[n + 1] - 1
    local cost, prev = {}, {}
    local function idx(mask, j) return mask * n + j end
    local function ready(mask, k)
        if free then return true end
        for _, j in ipairs(stops[k].pre) do
            if not has(mask, j) then return false end
        end
        return true
    end
    for k = 1, n do
        if ready(0, k) then cost[idx(POW[k], k)] = dist(pos, stops[k]) end
    end
    for mask = 1, full do
        for j = 1, n do
            local c = cost[idx(mask, j)]
            if c then
                for k = 1, n do
                    if not has(mask, k) and ready(mask, k) then
                        local m2 = mask + POW[k]
                        local c2 = c + dist(stops[j], stops[k])
                        local key = idx(m2, k)
                        if not cost[key] or c2 < cost[key] then
                            cost[key], prev[key] = c2, j
                        end
                    end
                end
            end
        end
    end
    local bestJ, bestC
    for j = 1, n do
        local c = cost[idx(full, j)]
        if c and (not bestC or c < bestC) then bestJ, bestC = j, c end
    end
    if not bestJ then return nil end
    local order, mask, j = {}, full, bestJ
    while j do
        table.insert(order, 1, j)
        local p = prev[idx(mask, j)]
        mask = mask - POW[j]
        j = p
    end
    return order
end

-- Nearest ready stop first, then single stops moved to cheaper places while the order stays valid.
local function heuristic(stops, pos)
    local n = #stops
    local order, used, at = {}, {}, pos
    for _ = 1, n do
        local best, bestD
        for k = 1, n do
            if not used[k] then
                local ok = true
                for _, j in ipairs(stops[k].pre) do
                    if not used[j] then
                        ok = false
                        break
                    end
                end
                local d = dist(at, stops[k]) + (ok and 0 or 1e7) -- a stop not ready yet only when nothing is
                if not bestD or d < bestD then best, bestD = k, d end
            end
        end
        used[best] = true
        order[#order + 1] = best
        at = stops[best]
    end
    -- Or-opt: take one stop out and put it back where it costs least. Costs are worked out from the neighbours only.
    local checkPre = feasible(order, stops)
    local function at(k) return k == 0 and pos or stops[order[k]] end
    local function link(a, b) return b and dist(a, b) or 0 end
    for _ = 1, 4 do
        local improved = false
        for i = 1, n do
            local s = stops[order[i]]
            local nxt = i < n and at(i + 1) or nil
            local gain = dist(at(i - 1), s) + link(s, nxt) - link(at(i - 1), nxt)
            local idx = table.remove(order, i)
            local bestPos, bestAdd = i, gain
            for p = 1, n do
                -- Between at(p - 1) and at(p) of the order without the stop.
                local before, after = at(p - 1), p <= n - 1 and at(p) or nil
                local add = dist(before, s) + link(s, after) - link(before, after)
                if add < bestAdd - 0.01 then
                    table.insert(order, p, idx)
                    local ok = not checkPre or feasible(order, stops)
                    table.remove(order, p)
                    if ok then bestPos, bestAdd = p, add end
                end
            end
            table.insert(order, bestPos, idx)
            if bestPos ~= i then improved = true end
        end
        if not improved then break end
    end
    return order
end

local function plan(stops, pos)
    if #stops == 0 then return {} end
    if #stops <= EXACT then
        return exact(stops, pos) or exact(stops, pos, true)
    end
    return heuristic(stops, pos)
end

---------------------------------------------------------------------------
-- The kept plan
---------------------------------------------------------------------------
local kept -- { key, sig, stops, order, origin = { x, y }, at = GetTime(), dirty }
local planId = 0 -- goes up whenever the kept plan or its order changes ("On the way" is kept per plan)

-- The quest log, the level or the zone changed. The stops are looked at again on the next call; a kill that finished
-- no objective changes none, and the order stays.
function Route.Forget()
    if kept then kept.dirty = true end
end

-- The stops as text, the same for the same places and quests in any order.
local function stopsSig(stops)
    local t = {}
    for _, s in ipairs(stops) do
        local m = {}
        for _, x in ipairs(s.members) do m[#m + 1] = x.q .. x.kind end
        table.sort(m)
        t[#t + 1] = floor(s.x) .. "," .. floor(s.y) .. ":" .. table.concat(m, "+")
    end
    table.sort(t)
    return table.concat(t, ";")
end

-- New stops in the order the old plan had them (stops it did not have go last, nearest first), so a plan made
-- again keeps the steps the player was following unless the new order is clearly shorter.
local function carryOrder(old, stops, pos)
    local rank = {}
    for r, i in ipairs(old.order) do
        for _, m in ipairs(old.stops[i].members) do
            local k = m.q .. m.kind
            if not rank[k] then rank[k] = r end
        end
    end
    local order, key = {}, {}
    for i, s in ipairs(stops) do
        local best = huge
        for _, m in ipairs(s.members) do best = math.min(best, rank[m.q .. m.kind] or huge) end
        key[i] = best == huge and 1e6 + apart(pos, s) or best
        order[#order + 1] = i
    end
    table.sort(order, function(a, b) return key[a] < key[b] end)
    return feasible(order, stops) and order or nil
end

---------------------------------------------------------------------------
-- Real walks (Walk.lua): asked for once a plan is made, then the plan is made again over them
---------------------------------------------------------------------------
-- The plan's table of walks: what Walk.lua knows between its stops, and the row from where the player was.
local function matrix(stops, originRow)
    local M = { [0] = originRow or {} }
    local Wk = ns.Walk
    local walked = next(M[0]) ~= nil
    for i, a in ipairs(stops) do
        local row = {}
        if Wk and a.place then
            for j, b in ipairs(stops) do
                if j ~= i and b.place then
                    local v = Wk.Get(a.place, b.place)
                    row[j] = v
                    if v then walked = true end
                end
            end
        end
        M[i] = row
    end
    M.walked = walked
    return M
end

local function places(p)
    local list, idx = {}, {}
    for i, st in ipairs(p.stops) do
        if st.place then
            list[#list + 1] = st.place
            idx[#idx + 1] = i
        end
    end
    return list, idx
end

-- The walks from where the player stands to the plan's stops; then(ok) when answered.
local function askOrigin(p, here, andThen)
    local Wk = ns.Walk
    local list, idx = places(p)
    if #list == 0 or p.originPending then
        if andThen then andThen() end
        return
    end
    p.originPending = true
    Wk.From(here, list, function(row)
        p.originPending = nil
        if row and kept == p then
            local r = {}
            for k, i in ipairs(idx) do r[i] = row[k] end
            p.originRow, p.origin, p.at = r, here, GetTime()
        end
        if andThen then
            andThen()
        elseif row and kept == p then
            p.rewalk = true
            if ns.QT_Refresh then ns.QT_Refresh() end
        end
    end, not andThen and function() return kept == p end or nil)
end

-- Every walk between the plan's stops and from the player; the plan is made again when all are in.
local function walkPlan(p, here)
    local Wk = ns.Walk
    if not (Wk and Wk.Api(here.cont)) then return end
    local list = places(p)
    if #list == 0 then return end
    -- (made over straight lines where a walk between two stops was not known yet: replaced outright once it is;
    -- else only a clearly shorter order replaces it, so the numbers do not jump)
    for _, a in ipairs(list) do
        for _, b in ipairs(list) do
            if a ~= b and Wk.Get(a, b) == nil then p.straight = true end
        end
    end
    -- (the first stop is picked by the walk from here: not known yet, the plan is not kept to)
    for _, st in ipairs(p.stops) do
        if st.place and p.W and p.W[0][st.i] == nil then p.straight = true end
    end
    local pending = #list + 1
    local function one()
        pending = pending - 1
        if pending == 0 and kept == p then
            p.rewalk = true
            if ns.QT_Refresh then ns.QT_Refresh() end
        end
    end
    for _, pl in ipairs(list) do Wk.Need(pl, list, one) end
    askOrigin(p, here, one)
end

local function sameOrder(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do
        if a[i] ~= b[i] then return false end
    end
    return true
end

local function listKey(list, pos, area)
    local t = {}
    for _, e in ipairs(list) do
        t[#t + 1] = e.id .. (e.complete and "c" or "") .. (e.later and "l" or "")
    end
    table.sort(t) -- (the list comes sorted by the last plan's steps)
    return tostring(area) .. "/" .. tostring(pos.cont) .. "/" .. table.concat(t, ",")
end

-- The step of each quest: the first stop (in route order) where it has something to do.
local function assign(list, stops, order)
    local byQuest, step = {}, 0
    for _, i in ipairs(order) do
        local s, counted = stops[i], false
        for _, m in ipairs(s.members) do
            if not byQuest[m.q] then
                if not counted then
                    step = step + 1
                    counted = true
                end
                byQuest[m.q] = step
            end
        end
        -- (the step the player is on when reaching this stop: "On the way" names it; a stop whose quests all came
        -- earlier belongs to the step after the last one)
        s.step = counted and step or step + 1
    end
    for _, e in ipairs(list) do e.routeStep = byQuest[e.id] end
    -- (what the map marks show: they are drawn again only when it changes)
    local sig = {}
    for _, i in ipairs(order) do sig[#sig + 1] = i .. "=" .. tostring(stops[i].step) end
    local stepSig = table.concat(sig, ",")
    if kept and kept.stops == stops and kept.stepSig ~= stepSig then
        kept.stepSig = stepSig
        if Route.onChange then pcall(Route.onChange) end
    end
end

-- list: the quests here ({ id, complete, later }), pos: the player's position (cont, wx, wy).
-- Sets e.routeStep on each; returns the stops in route order (or nil when no route could be made).
local function planRoute(list, pos, area)
    for _, e in ipairs(list) do e.routeStep = nil end
    -- Profession quests stay out of the route and the arrow (the player does them when they like).
    local isProf = ns.QG_IsProfession
    if isProf then
        local any = false
        for _, e in ipairs(list) do
            if isProf(e.id) then
                any = true
                break
            end
        end
        if any then
            local kept2 = {}
            for _, e in ipairs(list) do
                if not isProf(e.id) then kept2[#kept2 + 1] = e end
            end
            list = kept2
        end
    end
    if not (pos and pos.cont and pos.wx and ns.QT and ns.QT.groups) then return nil end
    local here = { x = pos.wx, y = pos.wy, cont = pos.cont }
    local key = listKey(list, pos, area)
    local now = GetTime()
    if kept and kept.key == key and not kept.dirty then
        if kept.rewalk then
            -- The real walks are in: plan again over them (the first time the straight-line plan simply goes).
            kept.rewalk = nil
            W = matrix(kept.stops, kept.originRow)
            kept.W = W
            local order = plan(kept.stops, here)
            if order and not sameOrder(order, kept.order) and (kept.straight
                or pathCost(order, kept.stops, here) < KEEP * pathCost(kept.order, kept.stops, here)) then
                kept.order = order
                planId = planId + 1
            end
            kept.straight = nil
            assign(list, kept.stops, kept.order)
            return kept.stops, kept.order
        end
        local moved = apart(here, kept.origin)
        if moved < REPLAN or now - kept.at < REPLAN_SECONDS then
            assign(list, kept.stops, kept.order)
            return kept.stops, kept.order
        end
        -- Walked far since: plan again, but keep the old order unless the new one is clearly shorter. With real
        -- walks, the walks from here are asked for first (the plan is made again when they are in).
        if ns.Walk and ns.Walk.Api(here.cont) then
            kept.at = now
            askOrigin(kept, here)
            assign(list, kept.stops, kept.order)
            return kept.stops, kept.order
        end
        W = kept.W
        local order = plan(kept.stops, here)
        if order and pathCost(order, kept.stops, here) < KEEP * pathCost(kept.order, kept.stops, here) then
            kept.order = order
            planId = planId + 1
        end
        kept.origin, kept.at = here, now
        assign(list, kept.stops, kept.order)
        return kept.stops, kept.order
    end
    local ok, stops = pcall(buildStops, list, here)
    if not ok then
        geterrorhandler()(stops)
        return nil
    end
    local sig = stopsSig(stops)
    if kept and kept.key == key and kept.sig == sig then
        -- The log changed, the places did not (a kill that finished no objective): the same plan.
        kept.dirty = nil
        assign(list, kept.stops, kept.order)
        return kept.stops, kept.order
    end
    -- (the walks already known between these places; from here, the last plan's walks from the player when it was
    -- made close by, for the places both have)
    local originRow
    if kept and kept.originRow and apart(here, kept.origin) < REPLAN and ns.Walk then
        local byKey = {}
        for i, v in pairs(kept.originRow) do
            local st = kept.stops[i]
            if st and st.place then byKey[ns.Walk.key(st.place)] = v end
        end
        originRow = {}
        for i, st in ipairs(stops) do
            if st.place then originRow[i] = byKey[ns.Walk.key(st.place)] end
        end
    end
    W = matrix(stops, originRow)
    local order = plan(stops, here)
    if not order then return nil end
    -- The same quests, a stop came or went (an objective finished): keep to the old order unless clearly worse.
    -- Other quests (one taken, finished or handed in): the best order for them.
    if kept and kept.key == key then
        local carried = carryOrder(kept, stops, here)
        if carried and pathCost(order, stops, here) >= KEEP * pathCost(carried, stops, here) then order = carried end
    end
    kept = { key = key, sig = sig, stops = stops, order = order, origin = here, at = now, W = W, originRow = originRow }
    planId = planId + 1
    walkPlan(kept, here)
    assign(list, stops, order)
    return stops, order
end

Route.Order = ns.Measured and ns.Measured("route", planRoute) or planRoute

---------------------------------------------------------------------------
-- On the way: quests to take whose giver is close to the route
---------------------------------------------------------------------------
-- A giver is worth the walk when the detour to it (the extra yards to fit it into the route where it costs least) is
-- small: PICK_NEAR yards for any quest, PICK_FITS for one whose objectives are near the route or the player (FIT
-- yards), so it is done on the same trip. Grey, dungeon, battleground, repeatable and profession quests, quests too
-- hard yet and quests started by a dropped item are left out. At most PICK_MAX, smallest detour first.
local PICK_NEAR, PICK_FITS, FIT, PICK_MAX = 80, 250, 400, 4
-- A quest whose objectives are where a routed quest's are (the same mobs, the same camp: SHARED yards): worth a
-- longer detour (PICK_SHARED), listed first, and taken before that camp, so both are done in one go.
local SHARED, PICK_SHARED = 220, 600
local picked -- { key, list }

-- The givers are kept per zone map: a city, cave or subzone map the player stands on is read as its zone.
local zoneOf = {}
local function zoneMap(map)
    local z = zoneOf[map]
    if z ~= nil then return z end
    z = map
    local zoneType = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
    if C_Map and C_Map.GetMapInfo then
        local m, guard = map, 0
        while m and guard < 6 do
            local info = C_Map.GetMapInfo(m)
            if not info then break end
            if info.mapType == zoneType then
                z = m
                break
            end
            m, guard = info.parentMapID, guard + 1
        end
    end
    zoneOf[map] = z
    return z
end

-- The marks of map (and of the player's zone), without the ones already looked at.
local function marksAround(map)
    local own, gen = ns.QG_OnMap(map)
    local z = zoneMap(map)
    if z == map then return own, gen end
    local zone = ns.QG_OnMap(z)
    if not own then return zone, gen end
    if not zone then return own, gen end
    local both = {}
    for _, m in ipairs(own) do both[#both + 1] = m end
    for _, m in ipairs(zone) do both[#both + 1] = m end
    return both, gen
end

-- Taken since the givers were last worked out (they are worked out again a moment after each quest event).
local function stillOpen(list)
    local QT = ns.QT
    for i = #list, 1, -1 do
        local id = list[i].id
        if (QT.onQuest and QT.onQuest(id)) or (QT.done and QT.done(id)) then table.remove(list, i) end
    end
    return list
end

-- The cheapest place to fit point g into the path (the player, then the stops in route order): extra yards, and
-- the stop it comes before (nil: after the last).
local function detour(path, g)
    local best, before = apart(path[#path], g), nil
    for k = 1, #path - 1 do
        local a, b = path[k], path[k + 1]
        local d = apart(a, g) + apart(g, b) - apart(a, b)
        if d < best then best, before = d, b end
    end
    return best, before
end

-- The cheapest place to fit point g into the path before its k-th point: extra yards.
local function detourBefore(path, k, g)
    local best
    for j = 1, k - 1 do
        local a, b = path[j], path[j + 1]
        local d = apart(a, g) + apart(g, b) - apart(a, b)
        if not best or d < best then best = d end
    end
    return best
end

-- Whether quest id's objectives are done near the path.
local function fitsPath(id, path, cont)
    local QT = ns.QT
    for _, g in ipairs(QT.groups(id, "objective")) do
        for _, spot in ipairs(clusters(g, cont) or {}) do
            for _, p in ipairs(path) do
                if apart(spot, p) <= FIT then return true end
            end
        end
    end
    return false
end

-- The first routed stop with an objective where quest id's objectives are done: that stop and its quest, or nil.
local function sharedStopNow(id, cont)
    local QT = ns.QT
    local spots = {}
    for _, g in ipairs(QT.groups(id, "objective")) do
        for _, c in ipairs(clusters(g, cont) or {}) do spots[#spots + 1] = c end
    end
    if #spots == 0 then return nil end
    for _, i in ipairs(kept.order) do
        local s = kept.stops[i]
        for _, m in ipairs(s.members) do
            if m.kind ~= "turnin" and m.q ~= id then
                for _, c in ipairs(spots) do
                    if apart(c, s) <= SHARED then return s, m.q end
                end
            end
        end
    end
    return nil
end

-- The same, kept per plan (it does not depend on where the player stands).
local sharedFor = { plan = -1 } -- questID -> { stop, quest } or false
local function sharedStop(id, cont)
    if not (kept and kept.order) then return nil end
    if sharedFor.plan ~= planId then sharedFor = { plan = planId } end
    local hit = sharedFor[id]
    if hit ~= nil then
        if hit then return hit[1], hit[2] end
        return nil
    end
    local s, q = sharedStopNow(id, cont)
    sharedFor[id] = s and { s, q } or false
    return s, q
end

-- pos: the player's position (map, cont, wx, wy); level: the player's level. Uses the plan Route.Order made last.
-- -> { { id, name, level, giver (name), giverKind, giverId, x, y, map, detour (yards), step (or nil), fits } }
local function pickups(pos, level)
    if not (pos and pos.cont and pos.wx and pos.map and ns.QG_OnMap and ns.QT and ns.QT.toWorld) then return {} end
    local marks, gen = marksAround(pos.map)
    if not marks then return {} end
    local key = tostring(gen) .. "/" .. (kept and planId or 0) .. "/" .. level .. "/" .. pos.map .. "/"
        .. floor(pos.wx / 60) .. ":" .. floor(pos.wy / 60)
    if picked and picked.key == key then return stillOpen(picked.list) end
    local QT = ns.QT
    local here = { x = pos.wx, y = pos.wy }
    local path = { here }
    if kept and kept.order and kept.stops then
        for _, i in ipairs(kept.order) do path[#path + 1] = kept.stops[i] end
    end
    local best = {}
    for _, m in ipairs(marks) do
        local g = m.giver
        if g and g.kind ~= 3 then
            -- (the world position is kept on the mark: the minimap layer does the same)
            if m.cont == nil then
                local cont, wx, wy = QT.toWorld(m.map, m.x, m.y)
                m.cont, m.wx, m.wy = cont or false, wx, wy
            end
            if m.cont == pos.cont and m.wx then
                local spot = { x = m.wx, y = m.wy }
                local extra, before
                for _, q in ipairs(g.quests) do
                    if not (q.low or q.dungeon or q.pvp or q.rep or q.prof or QT.tooHard(q.level, level)) then
                        local b = best[q.id]
                        if not extra then extra, before = detour(path, spot) end
                        if extra <= PICK_SHARED and (not b or extra < b.detour) then
                            best[q.id] = { id = q.id, level = q.level, giverKind = g.kind, giverId = g.id, map = m.map,
                                x = m.x, y = m.y, detour = extra, step = before and before.step or nil, pickup = true,
                                wx = m.wx, wy = m.wy }
                        end
                    end
                end
            end
        end
    end
    local list = {}
    for id, r in pairs(best) do
        local s, with = sharedStop(id, pos.cont)
        if s then
            r.shared, r.with = true, with
            -- Taken before that camp: when the cheapest place for the giver is after it, the detour is worked out
            -- again among the legs before it (and with too long a way there, it is no shared quest after all).
            if s.step and (not r.step or s.step < r.step) then
                local k
                for j = 2, #path do
                    if path[j] == s then
                        k = j
                        break
                    end
                end
                local extra = k and detourBefore(path, k, { x = r.wx, y = r.wy })
                if extra and extra <= PICK_SHARED then
                    r.detour, r.step = extra, s.step
                else
                    r.shared, r.with = nil, nil
                end
            end
        end
        r.fits = r.shared or fitsPath(id, path, pos.cont)
        if r.detour <= (r.shared and PICK_SHARED or r.fits and PICK_FITS or PICK_NEAR) then
            r.name = QT.field(QT.db.Quest, id, "name") or ("#" .. id)
            r.giver = QT.field(r.giverKind == 2 and QT.db.Object or QT.db.Npc, r.giverId, "name") or "?"
            list[#list + 1] = r
        end
    end
    -- First a shared quest close by, then the ones done on the route (a shared one further off among them), then
    -- the rest; nearest first in each.
    local function tier(r)
        if r.shared and r.detour <= PICK_FITS then return 0 end
        if r.fits then return 1 end
        return 2
    end
    table.sort(list, function(a, b)
        local ta, tb = tier(a), tier(b)
        if ta ~= tb then return ta < tb end
        if a.detour ~= b.detour then return a.detour < b.detour end
        return a.id < b.id
    end)
    for i = #list, PICK_MAX + 1, -1 do list[i] = nil end
    picked = { key = key, list = list, plan = kept and planId }
    return stillOpen(list)
end

Route.Pickups = ns.Measured and ns.Measured("route pickups", pickups) or pickups

---------------------------------------------------------------------------
-- The route on the maps (RouteMap.lua): the next MAP_STEPS stops as numbered marks
---------------------------------------------------------------------------
local MAP_STEPS = 6
local pinsFor, pinsByMap, pinsGen = nil, {}, 0
local pinsKey

-- mapID -> { { map, x, y (percent), step, label, quests = { questID } } }, and a generation that goes up with
-- every new set. Empty without a plan (or once it is forgotten for good).
function Route.MapPins()
    local key = kept and (planId .. ":" .. tostring(kept.stepSig)) or "none"
    if key == pinsKey then return pinsByMap, pinsGen end
    pinsKey = key
    pinsByMap, pinsGen = {}, pinsGen + 1
    if kept then
        local shown = 0
        for _, i in ipairs(kept.order) do
            local s = kept.stops[i]
            if s.map and s.mx and s.step and shown < MAP_STEPS then
                shown = shown + 1
                local quests = {}
                for _, m in ipairs(s.members) do quests[#quests + 1] = m.q end
                local list = pinsByMap[s.map]
                if not list then
                    list = {}
                    pinsByMap[s.map] = list
                end
                list[#list + 1] = { map = s.map, x = s.mx, y = s.my, step = s.step, label = s.label, quests = quests,
                    members = s.members, first = shown == 1, raise = shown == 1 and 2 or nil }
            end
        end
    end
    return pinsByMap, pinsGen
end

-- Set by RouteMap.lua: called when the numbered stops may have changed.
Route.onChange = nil

-- The next thing to do, for the arrow (Arrow.Follow): a quest to take on the way that fits before the first stop
-- (the smallest detour), else the stops of the route in order. skip: a step's key the player skipped (the next one
-- comes instead). -> { key, map, x, y (percent), kind = "take" | "obj" | "turnin", label, quests = { questID } } or
-- nil, and whether skip was still among them. Cheap: read from the kept plan and its last pickups.
local function stopStep(s)
    -- (a stop of turn-ins only: "hand in"; any objective there: "do")
    local quests, seen, kind = {}, {}, "turnin"
    for _, m in ipairs(s.members) do
        if not seen[m.q] then
            seen[m.q] = true
            quests[#quests + 1] = m.q
        end
        if m.kind ~= "turnin" then kind = "obj" end
    end
    -- (the key is the place: a new plan with the same stop keeps the arrow's path)
    return { key = s.map .. ":" .. floor(s.mx * 10) .. ":" .. floor(s.my * 10), map = s.map, x = s.mx, y = s.my,
        kind = kind, label = s.label, quests = quests }
end

-- Every step ahead in order, to fn(step) until it returns true: the pickups that fit before the first stop, then
-- the stops. (Route.Next and Route.Steps both walk it: one rule for both.)
local function walkSteps(withPickups, fn)
    if not (kept and kept.order) then return end
    local first
    for _, i in ipairs(kept.order) do
        local s = kept.stops[i]
        if s.map and s.mx then
            first = s
            break
        end
    end
    -- (only the pickups worked out over this very plan)
    if withPickups and picked and picked.plan == planId then
        for _, r in ipairs(stillOpen(picked.list)) do
            if r.map and (not first or r.step == first.step) then
                if fn({ key = "take:" .. r.id, map = r.map, x = r.x, y = r.y, kind = "take", label = r.giver,
                    quests = { r.id }, giverId = r.giverId, giverKind = r.giverKind }) then return end
            end
        end
    end
    for _, i in ipairs(kept.order) do
        local s = kept.stops[i]
        if s.map and s.mx and fn(stopStep(s)) then return end
    end
end

function Route.Next(withPickups, skip)
    local nx, skipSeen = nil, false
    walkSteps(withPickups, function(step)
        if step.key == skip then
            skipSeen = true
            return false
        end
        nx = step
        return true
    end)
    return nx, skipSeen
end

-- The steps ahead, for the arrow's panel, as Route.Next gives them (the skipped one marked skipped = true), at
-- most `limit` (default 8).
function Route.Steps(withPickups, skip, limit)
    local out = {}
    limit = limit or 8
    walkSteps(withPickups, function(step)
        if step.key == skip then step.skipped = true end
        out[#out + 1] = step
        return #out >= limit
    end)
    return out
end

-- The step with this key, nil when the route no longer has it (stops at the match: no list built).
function Route.Find(withPickups, key)
    local found
    walkSteps(withPickups, function(step)
        if step.key == key then
            found = step
            return true
        end
        return false
    end)
    return found
end

-- Changes whenever the steps may have: a new plan, new pickups.
function Route.StepsGen()
    return planId .. ":" .. tostring(kept and kept.stepSig) .. ":" .. tostring(picked)
end

-- The first stop of the plan where quest q has something to do (the quest the player picked in the game), as
-- Route.Next gives steps; nil when the plan has none for it.
function Route.StopFor(q)
    if not (kept and kept.order) then return nil end
    for _, i in ipairs(kept.order) do
        local s = kept.stops[i]
        if s.map and s.mx then
            for _, m in ipairs(s.members) do
                if m.q == q then
                    local nx = stopStep(s)
                    -- (its own quest first in the title)
                    for k, id in ipairs(nx.quests) do
                        if id == q then
                            table.remove(nx.quests, k)
                            table.insert(nx.quests, 1, q)
                            break
                        end
                    end
                    return nx
                end
            end
        end
    end
    return nil
end

-- No route now (the option off, inside an instance): the plan goes, and so do its marks.
function Route.Clear()
    if not kept then return end
    kept, picked = nil, nil
    planId = planId + 1
    if Route.onChange then pcall(Route.onChange) end
    if ns.Arrow then ns.Arrow.Follow() end
end

-- Tests reach the internals.
Route._test = { cluster = cluster, clusters = clusters, exact = exact, heuristic = heuristic, buildStops = buildStops,
    pathCost = pathCost, feasible = feasible, detour = detour, reset = function() kept, picked = nil, nil end }
