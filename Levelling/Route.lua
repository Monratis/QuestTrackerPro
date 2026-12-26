-- Quest Tracker Pro: a route through the quests here (used by the waypoint arrow).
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
-- after).
-- Since 1.0.0.146 only the waypoint arrow follows this order; the tracker list stays nearest first.
--
-- Cost: the plan is kept until the quest log, the zone or the list of quests changes (Route.Forget), so the tracker's
-- frequent redraws only read it. Walking far from where it was made (REPLAN yards, at most once per REPLAN_SECONDS)
-- plans again, and the new order is taken only when it is clearly shorter (KEEP), so the numbers do not jump.
-- The first stop - where the arrow leads - is kept too when quests are taken or handed in, unless the other one is
-- on the way or clearly better (keepHead).
local _, ns = ...

local Route = {}
ns.Route = Route

local GRID = 100           -- yards: the cells spawn points are counted in
local MERGE = 150          -- yards: stops this close are one
local EXACT = 9            -- stops ordered exactly
local TURNIN_W = 0.5       -- a stop's weight in the order: 1, and this much more for each quest handed in there...
local TURNIN_MAX = 3       -- ...up to this much more
local TURNIN_NEAR = 2000   -- yards: quests ready to hand in this near are handed in before any other stop
local LIMIT = 24           -- stops routed at all (the nearest ones)
local REPLAN = 400         -- yards walked from where the plan was made before planning again
local ORIGIN_REUSE = 150   -- yards: closer than this, the last plan's origin walking distances are reused
local REPLAN_SECONDS = 45
local KEEP = 0.80          -- a new plan replaces the old one only when this much shorter or better

local floor, sqrt, huge = math.floor, math.sqrt, math.huge

---------------------------------------------------------------------------
-- Where a group of points is done: its densest spot (cached on the group: groups() keeps its tables)
---------------------------------------------------------------------------
-- The places a group is done on continent `cont`, busiest first: the centre of each busy 3x3 block of cells, kept
-- only when SPOT_APART yards from a busier one and with at least SPOT_SHARE of the busiest one's points; at most
-- SPOTS. { { cont, x, y, label, n, map, mx, my } }, cached on the group (groups() keeps its tables).
-- Per zone: a quest done in two zones (its mobs in both) keeps the places of each zone, so the zone the player is in
-- is never left out because the other one has more mobs (SPOTS and SPOT_SHARE count within a zone; at most SPOTS_ALL).
local SPOTS, SPOT_APART, SPOT_SHARE = 4, 400, 0.1 -- (a small camp near the player is a real place too)
local SPOTS_ALL = 12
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
    local zoneTop, zoneCount = {}, {}
    for _, bk in ipairs(blocks) do
        if #list >= SPOTS_ALL then break end
        local z = bk.p.map or 0
        -- (blocks come busiest first: the first of a zone is its busiest)
        local top = zoneTop[z]
        if not top then
            top = bk.n
            zoneTop[z] = top
        end
        if (zoneCount[z] or 0) < SPOTS and bk.n >= top * SPOT_SHARE then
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
        if far then
            list[#list + 1] = c
            zoneCount[z] = (zoneCount[z] or 0) + 1
        end
        end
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

---------------------------------------------------------------------------
-- The whole area a group is done in (a quest's mobs can be spread over half a zone): the player standing anywhere
-- among them is there already, not only at the busiest spot's middle.
---------------------------------------------------------------------------
local AREA_GRID = 50   -- yards: the cells of an area; the player's cell or one next to it with a point: inside
local AREA_MIN = 3     -- points at least (a single spawn or a place to use an item: its own spot, not an area)
local LOCAL = 150      -- yards: the points around the player that make the spot of the area part they are in

local function cellKey(x, y)
    return (floor(x / AREA_GRID) + 4096) * 8192 + floor(y / AREA_GRID) + 4096
end

-- The cells with points of group g on cont (a set), cached on the group; nil for a group that is no area.
local function areaCells(g, cont)
    local all = g.routeCells
    if not all then
        all = {}
        g.routeCells = all
    end
    local set = all[cont]
    if set ~= nil then return set or nil end
    set = false
    if not g.manual then
        local n, s = 0, {}
        for _, p in ipairs(g.pts or {}) do
            if p.cont == cont and p.wx and not p.entrance then
                s[cellKey(p.wx, p.wy)] = true
                n = n + 1
            end
        end
        if n >= AREA_MIN then set = s end
    end
    all[cont] = set
    return set or nil
end

-- Whether (x, y) on cont is among group g's points (within one cell of one: about 50-140 yards).
local function inArea(g, cont, x, y)
    local set = cont and areaCells(g, cont)
    if not set then return false end
    local k = cellKey(x, y)
    for dx = -8192, 8192, 8192 do
        for dy = -1, 1 do
            if set[k + dx + dy] then return true end
        end
    end
    return false
end

-- The spot of the part of group g's area the player stands in: the middle of its points within LOCAL yards
-- (and on the nearest point's map, in map percent). nil when the player is not inside.
local function localSpot(g, cont, player)
    if not inArea(g, cont, player.x, player.y) then return nil end
    local sx, sy, n, near, nearD = 0, 0, 0, nil, nil
    for _, p in ipairs(g.pts) do
        if p.cont == cont and p.wx and not p.entrance then
            local d = sqrt((p.wx - player.x) ^ 2 + (p.wy - player.y) ^ 2)
            if d <= LOCAL then sx, sy, n = sx + p.wx, sy + p.wy, n + 1 end
            if not nearD or d < nearD then near, nearD = p, d end
        end
    end
    if n == 0 or not near then return nil end
    local c = { cont = cont, x = sx / n, y = sy / n, label = g.label, n = n, here = true }
    if near.map then
        local mx, my, mn = 0, 0, 0
        for _, p in ipairs(g.pts) do
            if p.cont == cont and p.wx and p.map == near.map and p.x and not p.entrance
                and sqrt((p.wx - player.x) ^ 2 + (p.wy - player.y) ^ 2) <= LOCAL then
                mx, my, mn = mx + p.x, my + p.y, mn + 1
            end
        end
        if mn > 0 then c.map, c.mx, c.my = near.map, mx / mn, my / mn end
    end
    return c
end

-- The stops stop i needs before it: the other stops with an objective of a quest handed in at i.
local function needs(stops, i)
    local out = {}
    for _, m in ipairs(stops[i].members) do
        -- (a follow-up quest: taken where the quest before it is handed in, so done after that stop)
        if m.after then
            for j, t in ipairs(stops) do
                if j ~= i then
                    for _, o in ipairs(t.members) do
                        if o.q == m.after and o.kind == "turnin" then
                            out[#out + 1] = j
                            break
                        end
                    end
                end
            end
        end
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
        if m.after then return true end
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
-- Ready hand-ins come first: every other stop waits for the stops within TURNIN_NEAR where a quest can be handed in
-- right now. Farther ones are only weighted (buildStops), so a delivery zones away does not pull the player off.
local function handInsFirst(stops, list, pos)
    local first, isFirst, done = {}, {}, {}
    for _, e in ipairs(list) do
        if e.complete then done[e.id] = true end
    end
    for i, s in ipairs(stops) do
        if #s.pre == 0 and apart(pos, s) <= TURNIN_NEAR then
            for _, m in ipairs(s.members) do
                if m.kind == "turnin" and done[m.q] then
                    first[#first + 1] = i
                    isFirst[i] = true
                    break
                end
            end
        end
    end
    for i, s in ipairs(stops) do
        if not isFirst[i] then
            for _, j in ipairs(first) do s.pre[#s.pre + 1] = j end
        end
    end
end

-- The stops: { x, y, label, members = { { q, kind = "obj" | "turnin" } }, pre = { stop indices before it } }
---------------------------------------------------------------------------
local STAY = 0.7
local TOGETHER_W = 1 -- a stop with a quest the party here shares counts this much more (done sooner)
local FOLLOW_MAX, FOLLOW_SPOTS, FOLLOW_FAR = 2, 4, 1200
local ANCHOR_SHARE = 0.6 -- of the walk from the player a place beside another place of the route still costs
local THIN_MAX = 1.6     -- a thin camp counts as at most this much farther than a busy one
local chosenSpot, chosenCount = {}, 0 -- quest:objective -> the place chosen last (kept unless clearly beaten)
local why = {} -- questID -> why the last stops made leave the quest out (/qb route)

-- Worth the walk: a quest that costs far more walking than its experience is worth is left alone - not routed, not
-- offered. What a quest is worth is its share of a level (the log's own reward, else a guess from its level: about
-- EQUAL_SHARE of a level at the player's level, less for a green one) times WORTH_LEVEL yards, plus WORTH_FREE yards
-- anything is worth. What it costs: the extra yards to its giver and objectives. A verdict is sticky, so the guide
-- does not change its mind with every step: a quest left out comes back only when it costs REJOIN of what it is
-- worth, a quest taken goes only past DROP of it, and a quest the player is already doing (progress, or standing
-- among its mobs), a party's quest, a hand-in or an important quest is never left out. The verdicts go at a new level.
local WORTH_FREE, WORTH_LEVEL, EQUAL_SHARE = 300, 20000, 0.12
local DROP, REJOIN = 1.3, 0.7
local notWorth = {}          -- questID -> true: left out by the last stops made
local verdictLog, verdictPick = {}, {} -- questID -> true (left out) | false (kept), for the log's quests / the ones to take

-- The time a bad drop rate costs, in yards (a kill about KILL_YARDS of walking): an objective item that drops from
-- mobs takes need / chance kills instead of need, and only the kills beyond those the quest asks for count (what a
-- quest normally takes is in its worth already). The best chance among the item's mobs counts (the player picks the
-- mob); an item with no known chance, from an object or bought, costs nothing extra. objs: the log's objectives
-- (how many are still needed), or nil for a quest not taken yet (GUESS_NEED).
local KILL_YARDS, GUESS_NEED = 150, 6
local function dropWork(g, objs)
    local item = g.match and tonumber(g.match:match("^i:(%d+)$"))
    if not (item and ns.DropRate and g.npcs) then return 0 end
    local best
    for npc in pairs(g.npcs) do
        local r = ns.DropRate(item, npc)
        if type(r) == "number" and r > 0 and (not best or r > best) then best = r end
    end
    if not best then return 0 end
    local need = GUESS_NEED
    for _, o in ipairs(objs or {}) do
        if o.type == "item" and g.key and o.text and o.text:find(g.key, 1, true) and tonumber(o.numRequired) then
            need = math.max(0, o.numRequired - (tonumber(o.numFulfilled) or 0))
            break
        end
    end
    local kills = need / (math.min(best, 100) / 100)
    return math.max(0, kills - need) * KILL_YARDS
end

local function worthYards(ql, level, xp)
    local max = UnitXPMax and UnitXPMax("player")
    local share
    if type(xp) == "number" and xp > 0 and type(max) == "number" and max > 0 then
        share = xp / max
    elseif type(ql) == "number" and ql > 0 then
        share = EQUAL_SHARE * math.max(0.1, 1 - 0.18 * math.max(0, level - ql))
    else
        return huge -- (nothing known about it: never judged)
    end
    return WORTH_FREE + WORTH_LEVEL * share
end

-- Whether a quest costing `cost` yards is left out, by the sticky verdict table `memo`.
local function leftOut(memo, id, cost, worth, QT)
    local t = memo[id] and REJOIN or (memo[id] == false and DROP or 1)
    local out = cost > worth * t
    -- A quest that rewards a big upgrade (or leads to one in its chain) is worth more: asked only when it would go.
    if out and QT and QT.questValue then
        local ok, boost = pcall(QT.questValue, id)
        if ok and type(boost) == "number" and boost > 1 then out = cost > worth * boost * t end
    end
    memo[id] = out
    return out
end
local wanted -- the quest the player picked in the game: planned whatever it is worth or how hard it is

local function buildStops(list, pos)
    local QT = ns.QT
    local raw = {}
    why, notWorth = {}, {}
    local function add(spot, q, kind, g, after)
        raw[#raw + 1] = { x = spot.x, y = spot.y, label = spot.label, q = q, kind = kind, map = spot.map, mx = spot.mx,
            my = spot.my, g = g, after = after }
    end
    local player = { x = pos.x or pos.wx or 0, y = pos.y or pos.wy or 0 }
    -- Objectives done in more than one place: each takes the place that fits best - near the player and the other
    -- quests' places, and busy (a thin camp counts as farther). Chosen against the player first, then once again
    -- against everything else chosen.
    local objOf, entries = {}, {}
    for _, e in ipairs(list) do
        -- (objectives a party member here still needs are gone to as well, the player's own done or not)
        local helps = e.together and e.together.helps
        if (not e.later or e.id == wanted) and (not e.complete or helps) then
            local mine = {}
            for _, g in ipairs(QT.groups(e.id, "objective")) do
                -- (a place to use an item: not before the player has it - made or bought first)
                local open = not e.complete and not (g.key and QT.objectiveDone(e.id, g.key))
                if (open or (helps and g.match and helps[g.match])) and not (g.item and QT.owned and not QT.owned(g.item)) then
                    local cands = clusters(g, pos.cont)
                    if cands and cands[1] then
                        local en = { cands = cands, spot = cands[1], ck = e.id .. ":" .. tostring(g.key or g.label), g = g }
                        -- Standing among its mobs already (anywhere in a wide area, not only near its busiest spot):
                        -- done here, where the player is. The spot chosen last stays while it is still close, so
                        -- each kill does not move the step.
                        local here = localSpot(g, pos.cont, player)
                        if here then
                            local prev = chosenSpot[en.ck]
                            -- (a spot of this continent; a middle point made here before is kept even without a
                            -- map, else every kill would make a new one and plan again)
                            en.spot = (prev and prev.cont == pos.cont and (prev.map or prev.here)
                                and (apart(prev, player) <= LOCAL or (prev.here and inArea(g, pos.cont, prev.x, prev.y))))
                                and prev or here
                            en.fixed = true
                        end
                        mine[#mine + 1] = en
                    end
                end
            end
            -- Worth the walk? (a quest being done, a party's, a hand-in or an important one is always kept)
            local level = UnitLevel and UnitLevel("player")
            if #mine > 0 and not e.complete and not e.together and level then
                local started, cost, work = false, 0, 0
                for _, g in ipairs(QT.groups(e.id, "objective")) do
                    if g.key and QT.objectiveDone(e.id, g.key) then started = true end
                end
                local objs
                if C_QuestLog and C_QuestLog.GetQuestObjectives then
                    local ok, v = pcall(C_QuestLog.GetQuestObjectives, e.id)
                    objs = ok and type(v) == "table" and v or nil
                end
                for _, o in ipairs(objs or {}) do
                    if tonumber(o.numFulfilled) and o.numFulfilled > 0 then started = true end
                end
                for _, en in ipairs(mine) do
                    if en.fixed then started = true end
                    work = work + dropWork(en.g, objs)
                    local near
                    for _, c in ipairs(en.cands) do
                        local d = apart(c, player)
                        if not near or d < near then near = d end
                    end
                    if near and near > cost then cost = near end
                end
                cost = cost + work
                local ql = e.info and (e.info.level or e.info.difficultyLevel) or QT.field and QT.db
                    and QT.field(QT.db.Quest, e.id, "questLevel")
                local xp
                if GetQuestLogRewardXP then
                    local ok, v = pcall(GetQuestLogRewardXP, e.id)
                    xp = ok and v or nil
                end
                if started or e.id == wanted or (QT.isImportant and QT.isImportant(e.id)) then
                    verdictLog[e.id] = false
                elseif leftOut(verdictLog, e.id, cost, worthYards(ql, level, xp), QT) then
                    notWorth[e.id] = true
                    why[e.id] = "not worth it: about " .. floor(cost) .. " yards of walking and killing for what it gives"
                    mine = {}
                end
            end
            for _, en in ipairs(mine) do entries[#entries + 1] = en end
            objOf[e.id] = mine
        end
    end
    -- The score: how far (from the player, or from another place of the route - never much more than from the
    -- player) times how thin the camp is. The place chosen last time stays unless another is clearly better
    -- (STAY): a kill or a few steps never move the route to the other camp.
    local function choose(en, anchors)
        local cands = en.cands
        if en.fixed or #cands < 2 then return end
        local top = cands[1].n
        local prev = chosenSpot[en.ck]
        local best, bestS
        for _, c in ipairs(cands) do
            local dp = apart(c, player)
            local d = dp
            for _, a in ipairs(anchors) do
                if a ~= en then
                    -- (a camp beside a quest giver saves part of the walk, never most of it: a camp at the far
                    -- end of the zone by the hub must not beat the mobs next to the player)
                    local dd = apart(c, a.spot or a) + ANCHOR_SHARE * dp
                    if dd < d then d = dd end
                end
            end
            local score = d * math.min(THIN_MAX, sqrt(top / c.n))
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
        if not e.later or e.id == wanted then
            local id = e.id
            local objs = 0
            for _, en in ipairs(objOf[id] or {}) do
                add(en.spot, id, "obj", en.g)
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
                elseif objs == 0 then
                    why[id] = "no known turn-in place on this continent"
                end
            elseif not e.complete and objs == 0 and not notWorth[id] then
                why[id] = "no known place on this continent for what is left to do (or the item to use there is not had yet)"
            end
        else
            why[e.id] = "too hard for your level yet"
        end
    end
    -- Follow-up quests: what a quest handed in on this route opens, taken from the same NPC there (QG_FollowUps), is
    -- planned too - its camp done on the same trip, not found out after walking back. Each comes after the stop where
    -- the quest before it is handed in; at most FOLLOW_MAX quests and FOLLOW_SPOTS places, near the turn-in
    -- (FOLLOW_FAR yards), and only while the quest before it is in the log (handed in: it is a quest to take, "On the
    -- way" shows it).
    local followUps = ns.QG_FollowUps
    local level = UnitLevel and UnitLevel("player")
    if followUps and level then
        local inList, seenA, vq, vs = {}, {}, 0, 0
        for _, e in ipairs(list) do inList[e.id] = true end
        local turns = {}
        for _, r in ipairs(raw) do
            if r.kind == "turnin" and not seenA[r.q] then
                seenA[r.q] = true
                turns[#turns + 1] = r
            end
        end
        table.sort(turns, function(a, b) return apart(a, player) < apart(b, player) end)
        for _, t in ipairs(turns) do
            if vq >= FOLLOW_MAX then break end
            for _, b in ipairs(followUps(t.q, level)) do
                if vq < FOLLOW_MAX and not inList[b] then
                    local spots, ok = {}, true
                    for _, g in ipairs(QT.groups(b, "objective")) do
                        -- (the camp nearest where it is taken)
                        local best, bd
                        for _, c in ipairs(clusters(g, pos.cont) or {}) do
                            local d = apart(c, t)
                            if not bd or d < bd then best, bd = c, d end
                        end
                        if best and bd <= FOLLOW_FAR then
                            spots[#spots + 1] = { best, "obj", g }
                        elseif best or g.pts and #g.pts > 0 then
                            ok = false -- (done elsewhere: not planned in part)
                        end
                    end
                    local tb
                    for _, g in ipairs(QT.groups(b, "turnin")) do
                        local c = cluster(g, pos.cont)
                        if c and apart(c, t) <= FOLLOW_FAR and (not tb or apart(c, t) < apart(tb, t)) then tb = c end
                    end
                    if ok and #spots > 0 and tb and vs + #spots + 1 <= FOLLOW_SPOTS then
                        inList[b] = true
                        for _, sp in ipairs(spots) do add(sp[1], b, sp[2], sp[3], t.q) end
                        add(tb, b, "turnin", nil, t.q)
                        vq, vs = vq + 1, vs + #spots + 1
                    end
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
        local virtual = {}
        for _, r in ipairs(raw) do
            if r.after then virtual[r.q] = true end
        end
        table.sort(quests, function(a, b)
            -- (the log's quests first: a follow-up only fills what is left)
            local va, vb = virtual[a.q] or false, virtual[b.q] or false
            if va ~= vb then return vb end
            if (a.q == wanted) ~= (b.q == wanted) then return a.q == wanted end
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
            -- (a follow-up only with the turn-in that gives it)
            if keep[r.q] and not (r.after and not keep[r.after]) then left[#left + 1] = r end
        end
        for _, e in ipairs(quests) do
            if not keep[e.q] then why[e.q] = "more than " .. LIMIT .. " places: a farther quest" end
        end
        raw = left
    end
    -- Merge: each spot joins the first stop within MERGE yards whose order it keeps possible (a stop holding A's
    -- objective and B's turn-in, another B's objective and A's turn-in, could never both come first: then it is a
    -- stop of its own).
    -- (a follow-up's places never share a stop with the log's quests: the camp is visited twice - before the turn-in
    -- and after it - and one stop for both could never come in order)
    local function merge(raw)
    local stops = {}
    for _, r in ipairs(raw) do
        local into
        for _, s in ipairs(stops) do
            if apart(s, r) <= MERGE and (s.virtual or false) == (r.after ~= nil) then
                s.members[#s.members + 1] = { q = r.q, kind = r.kind, g = r.g, after = r.after }
                -- (a loop needs a stop with both a turn-in and an objective: only then is it looked at)
                if not mixed(s) or ordered(stops) then
                    into = s
                    break
                end
                s.members[#s.members] = nil
            end
        end
        if not into then
            into = { x = r.x, y = r.y, label = r.label, members = { { q = r.q, kind = r.kind, g = r.g, after = r.after } },
                pre = {}, map = r.map, mx = r.mx, my = r.my, virtual = r.after ~= nil or nil }
            stops[#stops + 1] = into
        end
    end
    return stops
    end
    local stops = merge(raw)
    if not ordered(stops) then
        local mine = {}
        for _, r in ipairs(raw) do
            if not r.after then mine[#mine + 1] = r end
        end
        stops = merge(mine)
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
    local together = {}
    for _, e in ipairs(list) do
        if e.together then together[e.id] = e.together end
    end
    for i, st in ipairs(stops) do
        st.i = i
        -- (how much the stop waits: a hand-in of several quests counts more - their XP, the level and the next
        -- quests come when they are handed in)
        local tin, shared = 0, 0
        local who, seen = {}, {}
        for _, m in ipairs(st.members) do
            if m.kind == "turnin" then tin = tin + 1 end
            if together[m.q] then
                shared = TOGETHER_W
                for _, name in ipairs(together[m.q].who or {}) do
                    if not seen[name] then
                        seen[name] = true
                        who[#who + 1] = name
                    end
                end
            end
        end
        -- (whom it is done with: the arrow and its panel say so)
        st.with = who[1] and table.concat(who, ", ") or nil
        st.wt = 1 + math.min(TURNIN_MAX, TURNIN_W * tin) + shared
        -- (where Walk.lua measures walks to and from it)
        st.place = { cont = pos.cont, x = st.x, y = st.y }
    end
    handInsFirst(stops, list, pos)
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

-- The cost of an order: the walk, plus LATE of the walk counted again for every stop still waiting at its end (the
-- time each stop is reached, summed): of two orders about as long, the one doing what is close first wins - the
-- quests near the player are done now, not after a trip to the far end of the zone and back.
-- (each stop counts its weight `wt`: a hand-in of several quests waits more than a camp - see buildStops)
local LATE = 0.2
local function legWeight(waiting) return 1 + LATE * waiting end
local function wtOf(s) return s.wt or 1 end

local function pathCost(order, stops, pos)
    local cost, at, waiting = 0, pos, 0
    for _, i in ipairs(order) do waiting = waiting + wtOf(stops[i]) end
    for _, i in ipairs(order) do
        cost = cost + dist(at, stops[i]) * legWeight(waiting)
        waiting = waiting - wtOf(stops[i])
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
    local total = 0
    for k = 1, n do total = total + wtOf(stops[k]) end
    for k = 1, n do
        if ready(0, k) then cost[idx(POW[k], k)] = dist(pos, stops[k]) * legWeight(total) end
    end
    local wsum = { [0] = 0 } -- the weight of the stops in each mask
    for mask = 1, full do
        -- (the mask less its lowest stop)
        local k = 1
        while floor(mask / POW[k]) % 2 == 0 do k = k + 1 end
        wsum[mask] = wsum[mask - POW[k]] + wtOf(stops[k])
        local w = legWeight(total - wsum[mask])
        for j = 1, n do
            local c = cost[idx(mask, j)]
            if c then
                for k = 1, n do
                    if not has(mask, k) and ready(mask, k) then
                        local m2 = mask + POW[k]
                        local c2 = c + dist(stops[j], stops[k]) * w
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

-- Nearest ready stop first (by its weight), then single stops moved to cheaper places while the order stays valid.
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
                -- (a stop not ready yet only when nothing is; a heavier stop - several hand-ins - counts as nearer)
                local d = dist(at, stops[k]) / wtOf(stops[k]) + (ok and 0 or 1e7)
                if not bestD or d < bestD then best, bestD = k, d end
            end
        end
        used[best] = true
        order[#order + 1] = best
        at = stops[best]
    end
    -- Or-opt: take one stop out and put it back where it costs least. Costs are worked out from the neighbours only.
    local checkPre = feasible(order, stops)
    local function stopAt(k) return k == 0 and pos or stops[order[k]] end
    local function link(a, b) return b and dist(a, b) or 0 end
    for _ = 1, 4 do
        local improved = false
        for i = 1, n do
            local s = stops[order[i]]
            local nxt = i < n and stopAt(i + 1) or nil
            local gain = dist(stopAt(i - 1), s) + link(s, nxt) - link(stopAt(i - 1), nxt)
            local before0 = pathCost(order, stops, pos)
            local idx = table.remove(order, i)
            local bestPos, bestAdd = i, gain
            for p = 1, n do
                -- Between stopAt(p - 1) and stopAt(p) of the order without the stop.
                local before, after = stopAt(p - 1), p <= n - 1 and stopAt(p) or nil
                local add = dist(before, s) + link(s, after) - link(before, after)
                if add < bestAdd - 0.01 then
                    table.insert(order, p, idx)
                    local ok = not checkPre or feasible(order, stops)
                    table.remove(order, p)
                    if ok then bestPos, bestAdd = p, add end
                end
            end
            table.insert(order, bestPos, idx)
            -- (shorter by the walk, but kept only when better by the whole cost too: near stops first counts)
            if bestPos ~= i and pathCost(order, stops, pos) >= before0 then
                table.remove(order, bestPos)
                table.insert(order, i, idx)
                bestPos = i
            end
            if bestPos ~= i then improved = true end
        end
        if not improved then break end
    end
    return order
end

-- Hand-ins side by side are all made before going on: stops of turn-ins only within BESIDE yards of one reached
-- follow it at once (when what they need is done by then).
local BESIDE = 250
local function handInsOnly(s)
    for _, m in ipairs(s.members) do
        if m.kind ~= "turnin" then return false end
    end
    return true
end

local function together(order, stops)
    if not order then return nil end
    local out, placed = {}, {}
    local function ready(s)
        for _, j in ipairs(s.pre) do
            if not placed[j] then return false end
        end
        return true
    end
    local function put(i)
        out[#out + 1] = i
        placed[i] = true
    end
    for _, i in ipairs(order) do
        if not placed[i] then
            put(i)
            if handInsOnly(stops[i]) then
                for _, k in ipairs(order) do
                    if not placed[k] and handInsOnly(stops[k]) and apart(stops[i], stops[k]) <= BESIDE
                        and ready(stops[k]) then
                        put(k)
                    end
                end
            end
        end
    end
    return out
end

local function plan(stops, pos)
    if #stops == 0 then return {} end
    if #stops <= EXACT then
        return together(exact(stops, pos) or exact(stops, pos, true), stops)
    end
    return together(heuristic(stops, pos), stops)
end

---------------------------------------------------------------------------
-- The kept plan
---------------------------------------------------------------------------
local kept -- { key, sig, stops, order, origin = { x, y }, at = GetTime(), dirty }
local planId = 0 -- goes up whenever the kept plan or its order changes ("On the way" is kept per plan)

-- The first stop is the player's target, and a new order does not switch it for every small gain (in a town quests
-- are taken and handed in every few steps). The other order's first stop is taken:
--   * when it is on the way (at most ON_WAY yards more to go there first),
--   * once the player walked HOLD_AWAY yards back from the closest they got to the target,
--   * else when it is shorter by enough: more asked once the player is on the way there (HEADING yards closer
--     than where they set off) than before they set off.
-- A target done (no stop with its quests left there) holds nothing.
local ON_WAY, HOLD_AWAY, HOLD_SAME, HEADING = 80, 150, 300, 30
local SOFT, SOFT_GAIN = 0.85, 100 -- not set off yet: the share of the cost, and the yards, the other order must save
local HARD, HARD_GAIN = 0.7, 250  -- heading there
local head -- { cont, x, y, marks = { [questID .. kind] = true }, from, near: the distance at the start, the least }

local function noteHead(s, here)
    if not s then return end
    local d = apart(here, s)
    local same = head and head.cont == here.cont and apart(head, s) <= HOLD_SAME
    if same then
        same = false
        for _, m in ipairs(s.members) do
            if head.marks[m.q .. m.kind] then
                same = true
                break
            end
        end
    end
    local marks = {}
    for _, m in ipairs(s.members) do marks[m.q .. m.kind] = true end
    head = { cont = here.cont, x = s.x, y = s.y, marks = marks, from = same and head.from or d,
        near = same and math.min(head.near, d) or d }
end

-- `order`, or the same with the target put first when switching from it is not worth it.
local function keepHead(stops, order, here)
    if not (head and head.cont == here.cont) then return order end
    local at, atD
    for _, i in ipairs(order) do
        local st = stops[i]
        local d = apart(head, st)
        if d <= HOLD_SAME and (not atD or d < atD) then
            for _, m in ipairs(st.members) do
                if head.marks[m.q .. m.kind] then
                    at, atD = i, d
                    break
                end
            end
        end
    end
    if not at or order[1] == at then return order end
    local target, other = stops[at], stops[order[1]]
    local d = apart(here, target)
    if d > head.near + HOLD_AWAY or apart(here, other) + apart(other, target) - d <= ON_WAY then return order end
    local mine = { at }
    for _, i in ipairs(order) do
        if i ~= at then mine[#mine + 1] = i end
    end
    if not feasible(mine, stops) then return order end
    local new, old = pathCost(order, stops, here), pathCost(mine, stops, here)
    local heading = head.from - head.near >= HEADING
    if new < (heading and HARD or SOFT) * old and old - new > (heading and HARD_GAIN or SOFT_GAIN) then return order end
    return mine
end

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
-- The Hearthstone and teleports (Hearth.lua) in the table of walks: their cost as yards on foot plus the straight line
-- on from where they land. A teleport: the first leg, from where the player is. The Hearthstone (once an hour): at any
-- point of the route, but to one stop only - the one with the most hand-ins near the inn (two at least) - so no order
-- can count on it twice.
local function turnins(st)
    local n = 0
    for _, m in ipairs(st.members) do
        if m.kind == "turnin" then n = n + 1 end
    end
    return n
end
local RUN = 7
local function addJumps(M, stops, here)
    local ways = ns.Hearth and ns.Hearth.Options and ns.Hearth.Options()
    if not (here and ways and ways[1]) then return end
    local sp = ns.Walk and ns.Walk.Speed and ns.Walk.Speed() or RUN
    local function take(i, j, from, v)
        local cur = M[i][j]
        if cur == false or v < (cur or UNKNOWN * apart(from, stops[j])) then M[i][j] = v end
    end
    for _, st in ipairs(stops) do st.hearth = nil end
    for _, o in ipairs(ways) do
        if o.cont == here.cont then
            local land = { x = o.wx, y = o.wy }
            local function cost(st) return o.cost * sp + UNKNOWN * apart(land, st) end
            if o.long then
                local best, most, near
                for j, st in ipairs(stops) do
                    local n, d = turnins(st), apart(land, st)
                    if n >= 2 and d <= (o.radius or 1200) and (not best or n > most or n == most and d < near) then
                        best, most, near = j, n, d
                    end
                end
                if best then
                    stops[best].hearth = true -- (the arrow offers the Hearthstone for this stop only)
                    local v = cost(stops[best])
                    take(0, best, here, v)
                    for i, a in ipairs(stops) do
                        if i ~= best then take(i, best, a, v) end
                    end
                end
            else
                for j, st in ipairs(stops) do take(0, j, here, cost(st)) end
            end
        end
    end
end

local function matrix(stops, originRow, here)
    local first = {}
    for i, v in pairs(originRow or {}) do first[i] = v end
    local M = { [0] = first }
    local Wk = ns.Walk
    local walked = next(first) ~= nil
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
    -- (flights and jumps over the walks)
    if Wk and Wk.WithFlight and here then
        for j, b in ipairs(stops) do
            if b.place then
                first[j] = Wk.WithFlight(here, b.place, first[j])
                for i, a in ipairs(stops) do
                    if i ~= j and a.place then M[i][j] = Wk.WithFlight(a.place, b.place, M[i][j]) end
                end
            end
        end
    end
    addJumps(M, stops, here)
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
    -- (a walk is mostly the same both ways and kept as both: such a pair of stops is asked about once)
    for i, pl in ipairs(list) do
        local rest = {}
        for j = 1, #list do
            if j > i or (j < i and Wk.BothWays and not Wk.BothWays(pl, list[j])) then rest[#rest + 1] = list[j] end
        end
        Wk.Need(pl, rest, one)
    end
    askOrigin(p, here, one)
end

local function sameOrder(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do
        if a[i] ~= b[i] then return false end
    end
    return true
end

local function listKey(list, pos)
    local t = {}
    for _, e in ipairs(list) do
        local party = ""
        if e.together then
            local helps = {}
            for match in pairs(e.together.helps or {}) do helps[#helps + 1] = match end
            table.sort(helps)
            party = "p" .. table.concat(e.together.who or {}, "+") .. ":" .. table.concat(helps, "+")
        end
        t[#t + 1] = e.id .. (e.complete and "c" or "") .. (e.later and "l" or "") .. party
    end
    -- (the Hearthstone used or ready again: the route is priced anew)
    local ways = ns.Hearth and ns.Hearth.Options and ns.Hearth.Options()
    for _, o in ipairs(ways or {}) do
        if o.long then t[#t + 1] = "h" .. tostring(o.key) end
    end
    table.sort(t) -- (the list comes sorted by the last plan's steps)
    -- (continent, not zone/subzone: crossing a zone border keeps the plan and its order)
    return tostring(pos.cont) .. "/" .. table.concat(t, ",")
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
    for _, e in ipairs(list) do
        e.routeStep = byQuest[e.id]
        e.notWorth = notWorth[e.id] or nil
    end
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
    local listed = {} -- what the route was asked about, before anything is left out (/qb route)
    for _, e in ipairs(list) do listed[e.id] = true end
    Route.listed = listed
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
                if not isProf(e.id) or e.id == wanted then kept2[#kept2 + 1] = e end
            end
            list = kept2
        end
    end
    if not (pos and pos.cont and pos.wx and ns.QT and ns.QT.groups) then return nil end
    local here = { x = pos.wx, y = pos.wy, cont = pos.cont }
    local key = listKey(list, pos)
    local now = GetTime()
    if kept and kept.key == key and not kept.dirty then
        if kept.rewalk then
            -- The real walks are in: plan again over them (the first time the straight-line plan simply goes).
            kept.rewalk = nil
            W = matrix(kept.stops, kept.originRow, here)
            kept.W = W
            local order = plan(kept.stops, here)
            if order then order = keepHead(kept.stops, order, here) end
            if order and not sameOrder(order, kept.order) and (kept.straight
                or pathCost(order, kept.stops, here) < KEEP * pathCost(kept.order, kept.stops, here)) then
                kept.order = order
                planId = planId + 1
            end
            kept.straight = nil
            assign(list, kept.stops, kept.order)
            noteHead(kept.stops[kept.order[1]], here)
            return kept.stops, kept.order
        end
        local moved = apart(here, kept.origin)
        if moved < REPLAN or now - kept.at < REPLAN_SECONDS then
            if not kept.straight then noteHead(kept.stops[kept.order[1]], here) end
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
            kept.order = keepHead(kept.stops, order, here)
            planId = planId + 1
        end
        noteHead(kept.stops[kept.order[1]], here)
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
    if kept and kept.originRow and apart(here, kept.origin) < ORIGIN_REUSE and ns.Walk then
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
    W = matrix(stops, originRow, here)
    local order = plan(stops, here)
    if not order then return nil end
    -- The same quests, a stop came or went (an objective finished): keep to the old order unless clearly worse.
    -- Other quests (one taken, finished or handed in): the best order for them.
    if kept and kept.key == key then
        local carried = carryOrder(kept, stops, here)
        if carried and pathCost(order, stops, here) >= KEEP * pathCost(carried, stops, here) then
            order = together(carried, stops)
        end
    end
    order = keepHead(stops, order, here)
    kept = { key = key, sig = sig, stops = stops, order = order, origin = here, at = now, W = W, originRow = originRow }
    planId = planId + 1
    walkPlan(kept, here)
    -- (an order made over straight lines is a guess: the target is taken from it once the walks are in)
    if not kept.straight then noteHead(stops[order[1]], here) end
    assign(list, stops, order)
    return stops, order
end

Route.Order = ns.Measured and ns.Measured("route", planRoute) or planRoute

-- A new level opens follow-ups and quests that were too hard: the stops are looked at again.
if CreateFrame then
    local lv = CreateFrame("Frame")
    if lv and lv.RegisterEvent then
        lv:RegisterEvent("PLAYER_LEVEL_UP")
        lv:SetScript("OnEvent", function()
            -- (a new level: what quests are worth changes, so the verdicts are made again)
            for k in pairs(verdictLog) do verdictLog[k] = nil end
            for k in pairs(verdictPick) do verdictPick[k] = nil end
            Route.Forget()
        end)
    end
end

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
function ns.ZoneMap(map)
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
local zoneMap = ns.ZoneMap
-- (for the tests: the zone maps are looked up again)
function ns.ZoneMapForget() for k in pairs(zoneOf) do zoneOf[k] = nil end end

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
        local take = r.detour <= (r.shared and PICK_SHARED or r.fits and PICK_FITS or PICK_NEAR)
        if take then
            -- Worth it? The giver's detour plus the extra walk to each of its objectives (a quest whose mobs are
            -- far off is not worth taking for the giver standing close). A verdict sticks (see worthYards).
            local cost = r.detour
            for _, g in ipairs(QT.groups(id, "objective")) do
                local least
                for _, spot in ipairs(clusters(g, pos.cont) or {}) do
                    local extra = detour(path, spot)
                    if not least or extra < least then least = extra end
                end
                if least then cost = cost + least end
                cost = cost + dropWork(g, nil)
            end
            if leftOut(verdictPick, id, cost, worthYards(r.level, level), QT) then take = false end
        end
        if take then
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
local pinsByMap, pinsGen = {}, 0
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
    -- (a stop of turn-ins only: "hand in"; any objective there: "do", its quests first, and the quests handed in
    -- there too as turnins - the title and the NPC mark name them, never lost behind the objective)
    local quests, seen, kind = {}, {}, "turnin"
    local turnins, areas
    for _, m in ipairs(s.members) do
        if m.kind ~= "turnin" then
            kind = "obj"
            if not seen[m.q] then
                seen[m.q] = true
                quests[#quests + 1] = m.q
            end
            if m.g then
                areas = areas or {}
                areas[#areas + 1] = m.g
            end
        end
    end
    local seenObj = {}
    for q in pairs(seen) do seenObj[q] = true end
    local after, seenAfter
    for _, m in ipairs(s.members) do
        if m.after and not (seenAfter and seenAfter[m.after]) then
            seenAfter = seenAfter or {}
            seenAfter[m.after] = true
            after = after or {}
            after[#after + 1] = m.after
        end
    end
    for _, m in ipairs(s.members) do
        if m.kind == "turnin" then
            turnins = turnins or {}
            turnins[#turnins + 1] = m.q
            if not seen[m.q] then
                seen[m.q] = true
                quests[#quests + 1] = m.q
            end
        end
    end
    -- (the follow-up quests taken at this stop's turn-ins: "then take" in the title)
    local takes
    if turnins and kept and kept.stops then
        local here, got = {}, {}
        for _, q in ipairs(turnins) do here[q] = true end
        for _, st in ipairs(kept.stops) do
            for _, m in ipairs(st.members) do
                if m.after and here[m.after] and not got[m.q] then
                    got[m.q] = true
                    takes = takes or {}
                    takes[#takes + 1] = m.q
                end
            end
        end
    end
    -- (hand-ins waiting here and in the stops of turn-ins right after and beside it: "hand in all")
    local handIns = turnins and #turnins or 0
    if handIns > 0 and kind == "turnin" and kept and kept.order then
        local from
        for _, i in ipairs(kept.order) do
            local st = kept.stops[i]
            if st == s then
                from = true
            elseif from then
                if not (handInsOnly(st) and apart(s, st) <= BESIDE) then break end
                handIns = handIns + #st.members
            end
        end
    end
    -- (the key is the place: a new plan with the same stop keeps the arrow's path; a follow-up's stop at the same
    -- camp is another visit, another key)
    return { key = s.map .. ":" .. floor(s.mx * 10) .. ":" .. floor(s.my * 10) .. (s.virtual and ":f" or ""),
        map = s.map, x = s.mx, y = s.my, kind = kind, label = s.label, quests = quests, turnins = turnins,
        handIns = handIns, hearth = s.hearth,
        areas = areas, doing = seenObj, takes = takes, followUp = s.virtual, after = after, with = s.with }
end

-- A step to a picked quest the plan has no stop for - on another continent above all, or in a dungeon (its
-- entrance): where it is handed in once complete, else where the first thing left to do is; on `cont` when it is
-- there too. The arrow takes the player to it by hearthstone, teleport, ship, zeppelin or tram, whatever is
-- quickest (Walk.lua). nil when nothing says where it is.
local CONTS = { 0, 1 }
function Route.PickStep(q, cont)
    local QT = ns.QT
    if not (QT and QT.groups) then return nil end
    local complete = C_QuestLog and C_QuestLog.IsComplete and C_QuestLog.IsComplete(q)
    local kind = complete and "turnin" or "objective"
    local order = { cont }
    for _, c in ipairs(CONTS) do
        if c ~= cont then order[#order + 1] = c end
    end
    for _, c in ipairs(order) do
        for _, g in ipairs(QT.groups(q, kind)) do
            if complete or not (g.key and QT.objectiveDone and QT.objectiveDone(q, g.key)) then
                local spot = cluster(g, c)
                if spot and spot.map and spot.mx then
                    return stopStep({ x = spot.x, y = spot.y, map = spot.map, mx = spot.mx, my = spot.my,
                        label = spot.label, members = { { q = q, kind = complete and "turnin" or "obj", g = g } } })
                end
            end
        end
    end
    return nil
end

-- Whether (x, y) on cont is inside the area of one of the step's objectives (Arrow.lua: there already, wherever
-- among the mobs the player stands).
function Route.Inside(step, cont, x, y)
    if not (step and step.areas and cont and x) then return false end
    for _, g in ipairs(step.areas) do
        if inArea(g, cont, x, y) then return true end
    end
    return false
end

-- Every step ahead in order, to fn(step) until it returns true: the stops, each quest to take on the way just before
-- the stop it is fitted in front of (its giver is passed on the way there), the ones fitted after the last stop at
-- the end. (Route.Next, Route.Steps and Route.Find all walk it: one rule for all.)
local function takeStep(r)
    return { key = "take:" .. r.id, map = r.map, x = r.x, y = r.y, kind = "take", label = r.giver, quests = { r.id },
        giverId = r.giverId, giverKind = r.giverKind }
end

local function walkSteps(withPickups, fn)
    -- The stops shown, and worn or broken gear (Repair.lua) among them, with a route or without one.
    local stops = {}
    for _, i in ipairs(kept and kept.order or {}) do
        local s = kept.stops[i]
        if s.map and s.mx then stops[#stops + 1] = s end
    end
    local repair = ns.Repair and ns.Repair.Step(stops, planId)
    local function mend()
        local r = repair
        repair = nil
        -- (a copy: the panel marks the step it is given as skipped)
        return fn({ key = r.key, map = r.map, x = r.x, y = r.y, kind = r.kind, label = r.label, npc = r.npc,
            urgent = r.urgent, quests = {} })
    end
    if repair and repair.urgent and mend() then return end
    -- (the quests to take on the way are worked out here when the tracker has not: folded, or that section hidden)
    if withPickups and kept and not (picked and picked.plan == planId) then
        local me = ns.QT and ns.QT.playerPos and ns.QT.playerPos({})
        if me then Route.Pickups(me, UnitLevel and UnitLevel("player") or 1) end
    end
    if not (kept and kept.order) then
        if repair then mend() end
        return
    end
    -- (only the pickups worked out over this very plan)
    local takes = withPickups and picked and picked.plan == planId and stillOpen(picked.list) or nil
    local given = {}
    local function takesBefore(step)
        if not takes then return false end
        for _, r in ipairs(takes) do
            if r.map and not given[r.id] and (step == nil or r.step == step) then
                given[r.id] = true
                if fn(takeStep(r)) then return true end
            end
        end
        return false
    end
    for _, s in ipairs(stops) do
        if takesBefore(s.step or -1) then return end
        if repair and repair.before == s and mend() then return end
        if fn(stopStep(s)) then return end
    end
    -- (after the last stop, or no stop at all)
    if takesBefore(nil) then return end
    if repair then mend() end
end

-- skip: a step's key, or a set of them ({ [key] = true }).
local function isSkip(skip, key)
    if type(skip) == "table" then return skip[key] == true end
    return skip ~= nil and key == skip
end

-- (a skipped step's turn-ins are not made: the follow-ups taken there are skipped with it)
local function skipped(skip, step, gone)
    if isSkip(skip, step.key) then
        for _, q in ipairs(step.turnins or {}) do gone[q] = true end
        return true
    end
    for _, a in ipairs(step.after or {}) do
        if gone[a] then
            -- (and what is handed in there: a follow-up of a follow-up goes too)
            for _, q in ipairs(step.turnins or {}) do gone[q] = true end
            return true
        end
    end
    return false
end

function Route.Next(withPickups, skip)
    local nx, skipSeen, gone = nil, false, {}
    walkSteps(withPickups, function(step)
        if skipped(skip, step, gone) then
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
    local gone = {}
    walkSteps(withPickups, function(step)
        if skipped(skip, step, gone) then step.skipped = true end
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
        .. ":" .. (ns.Repair and ns.Repair.Gen() or "")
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

-- The quest the player picked (nil: none).
function Route.Wanted() return wanted end

-- The player picked quest q: the plan is made again with it in (when it was left out).
function Route.Want(q)
    if q == wanted then return end
    wanted = q
    if Route.StopFor(q) then return end
    if kept then kept.dirty, kept.sig = true, nil end
    if ns.QT_Refresh then ns.QT_Refresh() end
end

-- No route now (the option off, inside an instance): the plan goes, and so do its marks.
function Route.Clear()
    if not kept then return end
    kept, picked, head = nil, nil, nil
    planId = planId + 1
    if Route.onChange then pcall(Route.onChange) end
    if ns.Arrow then ns.Arrow.Follow() end
end

-- For "/qb route": the kept plan's stops in order, why quests were left out, and the quests it was asked about.
function Route.Explain()
    local out = {}
    if kept and kept.order then
        for _, i in ipairs(kept.order) do out[#out + 1] = kept.stops[i] end
    end
    return out, why, Route.listed or {}
end

-- Tests reach the internals.
Route._test = { addJumps = addJumps, cluster = cluster, clusters = clusters, exact = exact, heuristic = heuristic, buildStops = buildStops,
    pathCost = pathCost, feasible = feasible, detour = detour, inArea = inArea, localSpot = localSpot,
    stopStep = stopStep, together = together, keepHead = keepHead, noteHead = noteHead,
    reset = function() kept, picked, head, wanted = nil, nil, nil, nil end }
