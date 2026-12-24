-- Quest Tracker Pro: real walking distances, not straight lines over mountains.
--
-- From our own walking graph (Nav.lua, built by tools/navgen from the game's terrain): no other addon needed. Points
-- are world positions { cont, x, y } (yards, the frame QT.toWorld gives). Searches answer later (Nav.lua spreads
-- them over frames); walks between two places are kept (by place, 4 yards apart), so a plan made again asks only for
-- the pairs it has not seen. Walks from the player are not kept (the player moves), except as travel times per
-- 500-yard cell (Walk.SecondsMany, which also takes zeppelins and boats).
local _, ns = ...

local Walk = {}
ns.Walk = Walk

local MAX_KEPT = 4000      -- walks kept at most (all forgotten past it)
local RUN = 7              -- yards a second on foot
local FLY_GAIN = 20        -- seconds a flight must save to be taken
local FLY_TARGETS = 40     -- targets of one call a flight is looked at for (each adds at most two flight masters)
local FLY_WINDING = 2      -- a flight is looked at when it beats the straight line this many times over (real walks wind: cliffs, rivers); the real walks then decide
local ROAD_REAL = 1.2      -- a walk's real length against the graph's yards, which count roads short (a flight does not)
local MOUNT = 11           -- yards a second mounted (60%)
local ROADS = 0.6          -- a road walk's yards in the graph against its length (tools/navgen/build.py ROAD)

local floor, sqrt = math.floor, math.sqrt

-- The engine, when the option is on and there is a graph for that continent.
function Walk.Api(cont)
    local s = ns.QT and ns.QT.settings and ns.QT.settings()
    if s and s.realPaths == false then return nil end
    local nav = ns.Nav
    if not nav then return nil end
    if cont ~= nil and not nav.Has(cont) then return nil end
    return nav
end

local function key(p)
    if p.k then return p.k end
    return p.cont .. ":" .. floor(p.x / 4 + 0.5) .. ":" .. floor(p.y / 4 + 0.5)
end
Walk.key = key

local kept, keptCount = {}, 0 -- key -> key -> yards

function Walk.Get(a, b)
    local row = kept[key(a)]
    if row then return row[key(b)] end
    return nil
end

local function remember(from, to, yards)
    if keptCount >= MAX_KEPT then
        kept, keptCount = {}, 0
    end
    local fk = key(from)
    local row = kept[fk]
    if not row then
        row = {}
        kept[fk] = row
    end
    local tk = key(to)
    if row[tk] == nil then keptCount = keptCount + 1 end
    row[tk] = yards
    -- (walks go both ways: the back walk is known too)
    local back = kept[tk]
    if not back then
        back = {}
        kept[tk] = back
    end
    if back[fk] == nil then
        back[fk] = yards
        keptCount = keptCount + 1
    end
end

-- Cities inside a mountain or under the ground (Ironforge, Undercity): the terrain above them is no way in. A point
-- inside one is reached through its entrance (Gates of Ironforge; the lifts in the Ruins of Lordaeron), then the
-- walk inside (the straight line * INSIDE, and the lift ride as yards). The city's box: the middle CITY_CORE of its
-- map's rectangle (C_Map, through QT.toWorld; the map's edges show the ground round the city), worked out once the
-- map answers.
local CITY_CORE = 0.6
local INSIDE = 1.25
local CITIES = {
    { area = 1537, entrance = { cont = 0, x = -5079, y = -796 }, extra = 0 },     -- Ironforge
    { area = 1497, entrance = { cont = 0, x = 1653, y = 240 }, extra = 140 },     -- Undercity (the lift: ~20 s)
}
local function cityOf(p)
    local QT = ns.QT
    for _, c in ipairs(CITIES) do
        if c.box == nil and QT and QT.toWorld and QT.zone and QT.zone.areaToMap then
            local map = QT.zone.areaToMap[c.area]
            local c1, x1, y1, c2, x2, y2
            if map then
                c1, x1, y1 = QT.toWorld(map, 0, 0)
                c2, x2, y2 = QT.toWorld(map, 100, 100)
            end
            if c1 and c2 and c1 == c2 and x1 and x2 and y1 and y2 then
                local mx, my = (x1 + x2) / 2, (y1 + y2) / 2
                local hx, hy = math.abs(x2 - x1) * CITY_CORE / 2, math.abs(y2 - y1) * CITY_CORE / 2
                c.box = { cont = c1, x1 = mx - hx, x2 = mx + hx, y1 = my - hy, y2 = my + hy }
            elseif not map then
                c.box = false
            end
        end
        local b = c.box
        if b and p.cont == b.cont and p.x >= b.x1 and p.x <= b.x2 and p.y >= b.y1 and p.y <= b.y2 then return c end
    end
    return nil
end

-- Caves and mines (Caves.lua) work the same way: a place inside one is reached through its entrance nearest the
-- other end (each entrance its own enclosure, so walks to it are kept like any place), then the straight line in.
-- player: `p` is where the player stands - inside only when the player really went in (not on the hill above).
local function caveEnc(e)
    local enc = e.enc
    if not enc then
        enc = { entrance = e, extra = e.cave.extra or 0, cave = e.cave, area = "c" .. e.cave.id }
        e.enc = enc
    end
    return enc
end
local function enclosureOf(p, ref, player)
    local c = cityOf(p)
    if c then return c end
    local Caves = ns.Caves
    if not (Caves and p.x and p.y) or p.noCave then return nil end
    local cave
    if player then cave = Caves.PlayerIn(p.cont, p.x, p.y) else cave = Caves.At(p.cont, p.x, p.y) end
    if not cave then return nil end
    ref = ref or p
    local e = Caves.Entrance(cave, ref.x, ref.y)
    return e and caveEnc(e) or nil
end
local function same(a, b)
    return a ~= nil and b ~= nil and (a == b or (a.cave ~= nil and a.cave == b.cave))
end
Walk._enclosureOf = enclosureOf

-- Whether one walk answers both ways between a and b. Not with a cave at an end: it is entered by the entrance
-- nearest where one starts in one direction, nearest the other end in the other.
function Walk.BothWays(a, b)
    local ea, eb = enclosureOf(a, b), enclosureOf(b, a)
    return not (ea and ea.cave or eb and eb.cave)
end

-- Nav.Costs with the cities and caves inside: done(yards) for (x, y) on `cont` to each of `targets`.
-- player: (x, y) is where the player stands.
-- upto = { idx = { [i] = true }, min = yards }: only those targets (and every walk up to min) are wanted for sure;
-- another target farther than that may answer false. done(yards, reach, raw): every walk up to reach yards is known;
-- raw[i] is the walk as far as the search took it (without the way inside a city or a cave at the target).
local function costs(nav, cont, x, y, targets, done, live, player, urgent, upto)
    local here = { cont = cont, x = x, y = y }
    local hc = enclosureOf(here, nil, player)
    local function inside(c, p)
        -- (a lift: the walk on top starts where the ride ends)
        local e = c.entrance.top or c.entrance
        return c.extra + sqrt((p.x - e.x) ^ 2 + (p.y - e.y) ^ 2) * INSIDE
    end
    local list, plan, at = {}, {}, {}
    for i, t in ipairs(targets) do
        local tc = enclosureOf(t, here)
        if same(hc, tc) then
            plan[i] = { yards = sqrt((t.x - x) ^ 2 + (t.y - y) ^ 2) * INSIDE }
        else
            local k
            if tc then
                k = at[tc]
                if not k then
                    list[#list + 1] = tc.entrance
                    k = #list
                    at[tc] = k
                end
            else
                list[#list + 1] = t
                k = #list
            end
            plan[i] = { k = k, add = (tc and inside(tc, t) or 0) + (hc and inside(hc, here) or 0) }
        end
    end
    -- (the way out of the player's own city or cave is added to every searched walk)
    local out0 = hc and inside(hc, here) or 0
    local function finish(res)
        if not res and #list > 0 then return done(nil) end
        local out, raw = {}, {}
        for i, pl in ipairs(plan) do
            if pl.yards then
                out[i] = pl.yards
            elseif res[pl.k] == false then
                out[i] = false
            else
                out[i], raw[i] = res[pl.k] + pl.add, res[pl.k] + out0
            end
        end
        done(out, res and res.reach and res.reach + out0, raw)
    end
    if #list == 0 then return finish(nil) end
    local wanted
    if upto then
        wanted = { idx = {}, min = upto.min and upto.min - out0 }
        for i in pairs(upto.idx) do
            local pl = plan[i]
            if pl.k then
                wanted.idx[pl.k] = true
            else
                wanted.min = math.max(wanted.min or 0, pl.yards - out0)
            end
        end
        if not next(wanted.idx) and not wanted.min then wanted = nil end
    end
    local fx, fy = x, y
    if hc then fx, fy = hc.entrance.x, hc.entrance.y end
    nav.Costs(cont, fx, fy, list, finish, live, urgent, wanted)
end

local MESH_REACH = 1200  -- yards straight up to which the mesh finds the whole drawn way
local MESH_AHEAD = 800   -- yards of a longer way it shapes

local function distance(a, b)
    return sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- The point of the graph's way about `yards` along it (never past a lift or the tram), or nil.
local function ahead(pts, yards)
    local gone = 0
    for i = 2, #pts do
        if pts[i - 1].link then return i > 2 and i - 1 or nil end
        gone = gone + distance(pts[i - 1], pts[i])
        if gone >= yards then return i end
    end
    return #pts
end

-- A walk on a mesa's top (Thunder Bluff: over its bridges), on the mesh: fn(points), nil when it has none.
local function onTop(from, x, y, tx, ty, fn, live, calm)
    local Mesh = ns.Mesh
    if not (Mesh and Mesh.Has(from.cont)) then return fn(nil) end
    Mesh.Path(from.cont, x, y, tx, ty, fn, live, calm)
end

-- The walk from `from` to `to` (same continent) as world points, for the arrow: done(points, yards), nil when
-- given up. Through a city's entrance when either end is inside one; the straight line with no graph - such a guess
-- is marked points.straight (no way to draw on the maps, Trail.lua). early(points): the graph's way at once, when
-- the mesh is still to shape it (done follows with the final one). calm: nobody waits for it (Nav.Path).
function Walk.Path(from, to, done, live, early, calm)
    local nav = Walk.Api(from.cont)
    local fc, tc = enclosureOf(from, to, true), enclosureOf(to, from)
    local a = fc and fc.entrance or from
    local b = tc and tc.entrance or to
    -- (a mesa's lift: the ride is a leg of its own, named like the graph's links - "Via Thunder Bluff lift")
    local fTop = fc and fc.entrance.top
    local tTop = tc and tc.entrance.top
    local function finish(pts, yards, refined)
        if not pts then return done(nil) end
        local out = {}
        if fc then out[1] = { x = from.x, y = from.y } end
        if fTop then out[#out + 1] = { x = fTop.x, y = fTop.y, link = fc.cave.lift } end
        for _, p in ipairs(pts) do out[#out + 1] = p end
        if tTop and #out > 0 then
            local last = out[#out]
            out[#out] = { x = last.x, y = last.y, link = tc.cave.lift }
            out[#out + 1] = { x = tTop.x, y = tTop.y }
        end
        if tc then out[#out + 1] = { x = to.x, y = to.y, cave = tc.cave and true or nil } end
        -- (how far into the points the mesh shaped the way; the rest is the graph's)
        if refined then out.refined = refined + (fc and 1 or 0) + (fTop and 1 or 0) end
        out.straight = pts.straight
        -- (the stretches on a mesa's top, between a lift and the player or the place: the mesh's way there)
        local function down()
            if not tTop then return done(out, yards) end
            onTop(from, tTop.x, tTop.y, to.x, to.y, function(m)
                if m then
                    local last = out[#out]
                    out[#out] = nil -- (the place and the lift's top: the mesh's now)
                    out[#out] = nil
                    for _, p in ipairs(m) do out[#out + 1] = p end
                    out[#out].cave = last.cave
                end
                done(out, yards)
            end, live, calm)
        end
        if not fTop then return down() end
        onTop(from, from.x, from.y, fTop.x, fTop.y, function(m)
            if m then
                local shaped = {}
                for i, p in ipairs(m) do shaped[i] = p end
                local last = shaped[#shaped]
                shaped[#shaped] = { x = last.x, y = last.y, z = last.z, link = fc.cave.lift }
                for i = 3, #out do shaped[#shaped + 1] = out[i] end
                shaped.straight = out.straight
                if out.refined then shaped.refined = out.refined + #m - 2 end
                out = shaped
            end
            down()
        end, live, calm)
    end
    local function known()
        if same(fc, tc) then
            return done({ { x = from.x, y = from.y }, { x = to.x, y = to.y, cave = tc.cave and true or nil },
                straight = true })
        end
        if not (nav and nav.Path) then
            return finish({ { x = a.x, y = a.y }, { x = b.x, y = b.y }, straight = true })
        end
        nav.Path(from.cont, a.x, a.y, b.x, b.y, finish, live, calm)
    end
    local Mesh = ns.Mesh
    if not (nav and nav.Path and Mesh and Mesh.Has(from.cont)) then return known() end
    -- A city inside a mountain is all in the mesh (its gate, its streets): the whole way on it when it is near. A
    -- cave keeps its entrance (the arrow must know it goes in).
    -- (both on one mesa's top: the mesh has its bridges)
    local mesa = same(fc, tc) and fc.cave and fc.cave.open
    if (mesa or (fc or tc) and not (fc and fc.cave) and not (tc and tc.cave)) and distance(from, to) <= MESH_REACH then
        return Mesh.Path(from.cont, from.x, from.y, to.x, to.y, function(pts)
            if pts then done(pts) else known() end
        end, live, calm)
    end
    if same(fc, tc) then return known() end
    -- (the graph answers in moments, the mesh may take long, longest when it finds nothing: the graph's way is shown
    -- meanwhile. Not with a cave or a lift at an end: those legs are put together at the end.)
    local function shape()
        -- A long way: the graph finds it, the mesh shapes its first stretch (the arrow asks again near that stretch's
        -- end, see Arrow.lua).
        local function long(skipMesh)
            nav.Path(from.cont, a.x, a.y, b.x, b.y, function(coarse, yards)
                if not coarse then return finish(nil) end
                if skipMesh then return finish(coarse, yards) end
                local cut = ahead(coarse, MESH_AHEAD)
                if not cut then return finish(coarse, yards) end
                local c = coarse[cut]
                Mesh.Path(from.cont, a.x, a.y, c.x, c.y, function(fine)
                    if not fine then return finish(coarse, yards) end
                    local joined = {}
                    for i, p in ipairs(fine) do joined[i] = p end
                    local refined = #joined
                -- (cut where one gets on a lift or the tram: the ride goes on from there)
                if c.link then
                    local p = joined[refined]
                    joined[refined] = { x = p.x, y = p.y, z = p.z, link = c.link }
                end
                    for i = cut + 1, #coarse do joined[#joined + 1] = coarse[i] end
                    finish(joined, yards, refined)
                end, live, calm)
            end, live, calm)
        end
        if distance(a, b) > MESH_REACH then return long() end
        -- (near as the crow flies can still be far round a canyon: then the graph's way, without running the mesh again)
        Mesh.Path(from.cont, a.x, a.y, b.x, b.y, function(pts)
            if pts then return finish(pts) end
            long(true)
        end, live, calm)
    end
    if not early or fc or tc then return shape() end
    nav.Path(from.cont, a.x, a.y, b.x, b.y, function(coarse)
        -- (two points are a guess or a hop across one spot: not worth showing before the mesh)
        if coarse and #coarse > 2 and (not live or live()) then early(coarse) end
        shape()
    end, live, calm)
end

-- The walks from place `from` to each of `targets` that are not known yet; done(ok) once they are. live(): still
-- wanted when its turn comes. Walks already asked for (another request on its way) are not asked again.
local asking = {} -- key(from) .. ">" .. key(to) -> true while on its way
function Walk.Need(from, targets, done, live, urgent)
    local nav = Walk.Api(from.cont)
    local missing, fk = {}, key(from)
    for _, t in ipairs(targets) do
        if t ~= from and t.cont == from.cont and Walk.Get(from, t) == nil and not asking[fk .. ">" .. key(t)] then
            missing[#missing + 1] = t
        end
    end
    if not nav or #missing == 0 then
        -- (fresh: false - nothing new was asked for, the answers come with the requests already on their way)
        done(nav ~= nil, false)
        return
    end
    for _, t in ipairs(missing) do asking[fk .. ">" .. key(t)] = true end
    costs(nav, from.cont, from.x, from.y, missing, function(out)
        for _, t in ipairs(missing) do asking[fk .. ">" .. key(t)] = nil end
        if out then
            for i, t in ipairs(missing) do remember(from, t, out[i]) end
        end
        done(out ~= nil)
    end, live, nil, urgent)
end

-- The walks from `here` (where the player stands) to each of `targets`: done(row) with row[i] yards, or nil.
function Walk.From(here, targets, done, live)
    local nav = Walk.Api(here.cont)
    if not nav then
        done(nil)
        return
    end
    local list, idx = {}, {}
    for i, t in ipairs(targets) do
        if t.cont == here.cont then
            list[#list + 1] = t
            idx[#idx + 1] = i
        end
    end
    costs(nav, here.cont, here.x, here.y, list, function(out)
        if not out then return done(nil) end
        local row = {}
        for k, i in ipairs(idx) do row[i] = out[k] end
        done(row)
    end, live, true)
end

-- Zeppelins, boats and the like, from the client's own transport paths (TaxiPathNode: where each ship stops, on
-- which continent; tools/navgen notes how): docks as world places, and per leg the time a trip takes - the ride (its
-- path at about 40 yards a second, its teleport jumps left out, plus 60 s for a crossing to the other continent: the
-- loading screen) and the average wait for the ship (from its whole round trip and its stops). side: who rides it
-- (nil: everyone).
local function dock(cont, x, y, area)
    return { cont = cont, x = x, y = y, area = area, k = cont .. ":" .. floor(x / 4 + 0.5) .. ":" .. floor(y / 4 + 0.5) }
end
local D = {
    ratchet = dock(1, -1006, -3842, 392), bootyBay = dock(0, -14278, 583, 35),
    gromgolOrg = dock(0, -12464, 232, 117), orgGromgol = dock(1, 1361, -4631, 1637),
    gromgolUC = dock(0, -12407, 212, 117), ucGromgol = dock(0, 2063, 235, 1497),
    orgUC = dock(1, 1318, -4658, 1637), ucOrg = dock(0, 2062, 293, 1497),
    menethilTheramore = dock(0, -3905, -586, 150), theramore = dock(1, -4016, -4741, 513),
    menethilAuberdine = dock(0, -3709, -575, 150), auberdineMenethil = dock(1, 6406, 823, 442),
    auberdineRuttheran = dock(1, 6594, 760, 442), ruttheran = dock(1, 8532, 1024, 702),
    southshore = dock(0, -1103, -555, 271),
    feathermoon = dock(1, -4197, 3287, 1116), feralasCoast = dock(1, -4348, 2444, 357),
    auberdineStormwind = dock(1, 6548, 942, 442), stormwindHarbor = dock(0, -8654, 1344, 1519),
    tanarisCoast = dock(1, -6933, -4951, 977), easternShore = dock(0, -8232, -5801, 16727),
    -- Zephras Isle (its own map, no walking graph: walks there are the straight-line guess): the skycutter from
    -- Dalaran (Alterac Mountains), the zeppelin from Skywatcher Plateau (Mulgore)
    dalaran = dock(0, 545, 424, 279), zephrasSky = dock(2991, 1848, 569, 16628),
    skywatcher = dock(1, -802, 367, 17045), zephrasZep = dock(2991, 1952, 1017, 16628),
}
local TRANSPORTS = {
    -- (from, to, seconds, side)
    { D.ratchet, D.bootyBay, 210 }, { D.bootyBay, D.ratchet, 215 },
    { D.gromgolOrg, D.orgGromgol, 180, "Horde" }, { D.orgGromgol, D.gromgolOrg, 160, "Horde" },
    { D.gromgolUC, D.ucGromgol, 135, "Horde" }, { D.ucGromgol, D.gromgolUC, 120, "Horde" },
    { D.orgUC, D.ucOrg, 220, "Horde" }, { D.ucOrg, D.orgUC, 200, "Horde" },
    { D.menethilTheramore, D.theramore, 190, "Alliance" }, { D.theramore, D.menethilTheramore, 190, "Alliance" },
    { D.menethilAuberdine, D.auberdineMenethil, 170, "Alliance" },
    { D.auberdineMenethil, D.menethilAuberdine, 160, "Alliance" },
    { D.auberdineRuttheran, D.ruttheran, 120, "Alliance" }, { D.ruttheran, D.auberdineRuttheran, 120, "Alliance" },
    -- (the boat Menethil - Southshore - Auberdine: one ship, three stops)
    { D.menethilAuberdine, D.southshore, 205, "Alliance" }, { D.southshore, D.auberdineMenethil, 230, "Alliance" },
    { D.auberdineMenethil, D.menethilAuberdine, 225, "Alliance" },
    -- (the Feathermoon ferry's path repeats its first nodes at the end: one stop at the island, times by hand)
    { D.feralasCoast, D.feathermoon, 130, "Alliance" }, { D.feathermoon, D.feralasCoast, 80, "Alliance" },
    { D.auberdineStormwind, D.stormwindHarbor, 145, "Alliance" }, { D.stormwindHarbor, D.auberdineStormwind, 135, "Alliance" },
    { D.tanarisCoast, D.easternShore, 150 }, { D.easternShore, D.tanarisCoast, 150 },
    { D.dalaran, D.zephrasSky, 210 }, { D.zephrasSky, D.dalaran, 225 },
    { D.skywatcher, D.zephrasZep, 205 }, { D.zephrasZep, D.skywatcher, 255 },
    -- The portal in Stormwind (its mage quarter's south end, map 1453 at 50, 87) to Dalaran: a few seconds; one way.
    { { map = 1453, x = 50, y = 87, area = 1519 }, D.dalaran, 15, "Alliance" },
}

-- A dock given as a place on a city's map (no path data): its world place, worked out once the map answers.
local function placed(d)
    if d.cont then return d end
    if d.pos ~= nil then return d.pos or nil end
    local QT = ns.QT
    if not (QT and QT.toWorld) then return nil end
    local cont, x, y = QT.toWorld(d.map, d.x, d.y)
    if cont and x then
        d.pos = dock(cont, x, y, d.area)
        d.pos.portal = true
    end
    return d.pos
end

-- The docks (world places; those on a city map once it answered): for the ship probe (Ships.lua).
function Walk.Docks()
    local out = {}
    for _, d in pairs(D) do out[#out + 1] = d end
    return out
end

-- The trips the player may take now: { from, to, sec }, their docks and the continents with a dock (per faction).
local tripsFor, tripsList, tripsDocks, tripsConts = nil, nil, nil, nil
local function trips()
    local side = UnitFactionGroup and UnitFactionGroup("player") or "?"
    if tripsFor ~= side or not tripsList then
        tripsFor, tripsList, tripsDocks, tripsConts = side, {}, {}, {}
        local seen = {}
        local whole = true
        for _, t in ipairs(TRANSPORTS) do
            local a, b = placed(t[1]), placed(t[2])
            if not (a and b) then whole = false end
            if a and b and (not t[4] or t[4] == side) then
                tripsList[#tripsList + 1] = { from = a, to = b, sec = t[3] }
                for _, d in ipairs({ a, b }) do
                    if not seen[d] then
                        seen[d] = true
                        tripsDocks[#tripsDocks + 1] = d
                        tripsConts[d.cont] = true
                    end
                end
            end
        end
        -- (a dock whose map did not answer yet: asked again next time)
        if not whole then tripsFor = nil end
    end
    return tripsList, tripsDocks, tripsConts
end

-- Travel times in seconds from `here` to each of `targets` (all { cont, x, y }), on foot or mounted along the walk,
-- with a zeppelin or a boat (one or more) where that is quicker or the only way: out[i] seconds, false when there
-- is no way (another continent, no trip there), nil while being worked out - onReady() once more is known. Walks
-- from `here` are kept per 500-yard cell of it; walks from the docks are kept like any other (Walk.Get).
-- The Hearthstone and teleports (Hearth.lua) are taken too, from where the player stands, each counted as its
-- `cost` seconds; useLong: the ones with a long cooldown as well. A plan then starts with { teleport = way }.
local times, timesCell, timesAsking, timesFar, timesReach = {}, nil, {}, {}, {}
local readySoon = {}
-- Decode continent `cont` a moment later, out of combat, then call cb (once per continent at a time).
local preloading = {}
local function preloadLater(cont, cb)
    if preloading[cont] then return end
    preloading[cont] = true
    local function try()
        if InCombatLockdown and InCombatLockdown() then
            C_Timer.After(5, try)
            return
        end
        if ns.Nav.Preload then ns.Nav.Preload(cont) end
        preloading[cont] = nil
        cb()
    end
    if C_Timer and C_Timer.After then C_Timer.After(1, try) else try() end
end
local UNKNOWN = 1.3        -- no graph: the straight line times this
-- (a character who has been seen riding is timed mounted: getting off to talk or loot must not flip a close call
-- between riding and flying)
-- Riding learned (Apprentice, Journeyman, Expert, Artisan Riding): a character that has never been seen on a mount yet
-- is still timed riding. Looked at once a few seconds (the spell book does not change often).
local RIDING = { 33388, 33391, 34090, 34091 }
local ridingAt, ridingYes = -100, false
local function canRide()
    local now = GetTime and GetTime() or 0
    if now - ridingAt < 10 and now >= ridingAt then return ridingYes end
    ridingAt, ridingYes = now, false
    for _, name in ipairs({ "IsSpellKnown", "IsPlayerSpell" }) do
        local fn = rawget(_G, name)
        for _, id in ipairs(RIDING) do
            if fn then
                local ok, known = pcall(fn, id)
                if ok and known then ridingYes = true end
            end
        end
    end
    if ridingYes then
        local db = rawget(_G, "QuestTrackerProDB")
        if type(db) == "table" then db.rider = true end
    end
    return ridingYes
end
local function speed()
    local db = rawget(_G, "QuestTrackerProDB")
    local mounted = IsMounted and IsMounted()
    if mounted and type(db) == "table" then db.rider = true end
    return (mounted or type(db) == "table" and db.rider or canRide()) and MOUNT or RUN
end
local landings = {} -- the way's key .. place -> its dock (kept: walks from it are kept by place)
local function jumps(useLong)
    local H = ns.Hearth
    local out = {}
    for _, o in ipairs(H and H.Options and H.Options() or {}) do
        if useLong or not o.long then
            local k = tostring(o.key) .. ":" .. floor(o.wx) .. ":" .. floor(o.wy)
            local d = landings[k]
            if not d then
                d = dock(o.cont, o.wx, o.wy)
                landings[k] = d
            end
            out[#out + 1] = { to = d, way = o }
        end
    end
    return out
end

Walk.Speed = speed

-- The cost of a leg for ordering a route, in the walking graph's yards: the walk's (yards; nil not known yet, false
-- no way), or the flight's where a known flight path makes it clearly quicker (straight lines, no searches).
local FLY_FROM = 800 -- yards: a shorter leg is never flown (the graph counts roads short: 800 is up to ~1300 walked)
function Walk.WithFlight(a, b, yards)
    if not (ns.Flight and a.cont == b.cont) then return yards end
    local straight = sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
    local walk = yards or straight * (yards == false and 4 or UNKNOWN)
    if walk < FLY_FROM then return yards end
    local sp = speed()
    local f = ns.Flight.Trip(a, b, sp)
    if f and f.sec + FLY_GAIN < walk * ROAD_REAL / sp then return f.sec * sp / ROAD_REAL end
    return yards
end

function Walk.SecondsMany(here, targets, onReady, useLong, urgent)
    local out = {}
    if not (here and here.cont) then return out end
    if #targets == 0 then return out, {} end -- (nothing asked: no search from any dock)
    local nav = Walk.Api(here.cont)
    if not nav then
        for i, t in ipairs(targets) do
            if t.cont ~= here.cont then out[i] = false end
        end
        return out
    end
    local inCity = enclosureOf(here, nil, true)
    local cell = here.cont .. ":" .. floor(here.x / 500) .. ":" .. floor(here.y / 500) .. (inCity and inCity.area or "")
    if timesCell ~= cell then
        times, timesCell, timesAsking, timesFar, timesReach = {}, cell, {}, {}, {}
    end
    local tab, asking, far, reach = times, timesAsking, timesFar, timesReach
    local legs, docks, dockConts = trips()
    local ways = jumps(useLong)
    local sp = speed()
    -- A known flight path where it looks clearly quicker (Flight.lua, straight lines): its two flight masters join
    -- the docks, the flight a trip between them. The walks to and from them are measured like any dock's.
    if ns.Flight then
        local copied = false
        for i = 1, math.min(#targets, FLY_TARGETS) do
            local t = targets[i]
            local f = ns.Flight.Trip(here, t, sp)
            if f and f.sec < FLY_WINDING * sqrt((t.x - here.x) ^ 2 + (t.y - here.y) ^ 2) / sp - FLY_GAIN then
                if not copied then
                    copied = true
                    local l2, d2, c2 = {}, {}, {}
                    for k, v in ipairs(legs) do l2[k] = v end
                    for k, v in ipairs(docks) do d2[k] = v end
                    for c in pairs(dockConts) do c2[c] = true end
                    legs, docks, dockConts = l2, d2, c2
                end
                local have = {}
                for _, d in ipairs(docks) do have[d] = true end
                if not have[f.from] then docks[#docks + 1] = f.from end
                if not have[f.to] then docks[#docks + 1] = f.to end
                dockConts[here.cont] = true
                legs[#legs + 1] = { from = f.from, to = f.to, sec = f.fly, fly = f.to.name }
            end
        end
    end
    if ways[1] then
        local all, conts = {}, {}
        for i, d in ipairs(docks) do all[i] = d end
        for c in pairs(dockConts) do conts[c] = true end
        for _, j in ipairs(ways) do
            all[#all + 1] = j.to
            conts[j.to.cont] = true
            conts[here.cont] = true
        end
        docks, dockConts = all, conts
    end
    local waiting = false
    -- (several answers in a row: one call a moment later)
    local function ready()
        if not onReady or readySoon[onReady] then return end
        readySoon[onReady] = true
        local cb = onReady
        local function fire()
            readySoon[cb] = nil
            cb()
        end
        if C_Timer and C_Timer.After then C_Timer.After(0.3, fire) else fire() end
    end
    -- From here: to the targets and the docks on this continent (one search). A dock farther on foot than every
    -- target cannot give a quicker trip, so the search stops at the targets (far[k]: the dock is farther than that
    -- many yards). Only when all targets are on this continent: else any dock may be the way.
    local isTarget, allHere, known = {}, true, 0 -- known: the farthest target walk known; nil when one is not
    for _, t in ipairs(targets) do
        if t.cont ~= here.cont then
            allHere = false
        else
            local k = key(t)
            isTarget[k] = true
            if not tab[k] then
                known = nil
            elseif known then
                known = math.max(known, reach[k] or tab[k])
            end
        end
    end
    local missing = {}
    local function fromHere(p)
        local k = key(p)
        local v = tab[k]
        if v == nil and not (allHere and known and not isTarget[k] and far[k] and far[k] >= known - 1) then
            waiting = true
            if not asking[k] then
                asking[k] = true
                missing[#missing + 1] = p
            end
        end
        return v
    end
    -- Between places (docks): kept walks, asked for when missing.
    local need, needSeen = {}, {} -- from -> { targets }, from -> target -> true
    local function walk(a, b)
        if a == b then return 0 end
        -- (no graph, or another continent's not decoded yet - it is decoded a moment later out of combat, never in
        -- the middle of drawing: the straight-line guess meanwhile)
        if not Walk.Api(a.cont) then return sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) * UNKNOWN end
        if a.cont ~= here.cont and ns.Nav.Ready and not ns.Nav.Ready(a.cont) then
            preloadLater(a.cont, ready)
            return sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) * UNKNOWN
        end
        local v = Walk.Get(a, b)
        if v == nil then
            waiting = true
            local list = need[a]
            if not list then
                list, needSeen[a] = {}, {}
                need[a] = list
            end
            -- (not when the way back is asked for already: one search answers both)
            if not needSeen[a][b] and not (needSeen[b] and needSeen[b][a] and Walk.BothWays(a, b)) then
                needSeen[a][b] = true
                list[#list + 1] = b
            end
        end
        return v
    end
    -- The docks: the quickest time to each (Bellman-Ford over the few docks: walk there, ride, walk between docks).
    local at, pred = {}, {} -- dock -> seconds; dock -> { leg } (by ship) or { from } (a walk from another dock)
    for _, d in ipairs(docks) do
        if d.cont == here.cont then
            local y = fromHere(d)
            if y then at[d] = y / sp end
        end
    end
    for _, j in ipairs(ways) do
        if not at[j.to] or j.way.cost < at[j.to] then
            at[j.to] = j.way.cost
            pred[j.to] = { leg = { to = j.to, sec = j.way.cost, teleport = j.way } }
        end
    end
    for _ = 1, #docks do
        local changed = false
        for _, l in ipairs(legs) do
            local t0 = at[l.from]
            if t0 and (not at[l.to] or t0 + l.sec < at[l.to]) then
                at[l.to] = t0 + l.sec
                pred[l.to] = { leg = l }
                changed = true
            end
        end
        for _, a in ipairs(docks) do
            if at[a] then
                for _, b in ipairs(docks) do
                    if b ~= a and b.cont == a.cont then
                        local y
                        if a.fly or b.fly then
                            -- (no searches between flight masters and docks: only two side by side, as in a town)
                            local near = sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
                            if not (a.fly and b.fly) and near <= 400 then y = near * UNKNOWN end
                        else
                            y = walk(a, b)
                        end
                        if y and (not at[b] or at[a] + y / sp < at[b]) then
                            at[b] = at[a] + y / sp
                            pred[b] = { from = a }
                            changed = true
                        end
                    end
                end
            end
        end
        if not changed then break end
    end
    local via = {}
    for i, t in ipairs(targets) do
        local best, unknown, onFoot
        if t.cont == here.cont then
            local y = fromHere(t)
            if y then best = y / sp end
            unknown, onFoot = y == nil, best
        end
        for _, d in ipairs(docks) do
            -- (the straight line is the shortest a walk can be - along a road the graph counts a walk at ROADS of its
            -- yards: a dock that cannot beat the best so far is not asked)
            -- (a flight master only as where a flight lands, and only when clearly quicker than walking there)
            local landing = not d.fly or (pred[d] and pred[d].leg and pred[d].leg.fly)
            -- (not before the walk there is known: it would be offered and taken back a moment later)
            -- (and while it is not, no dock is asked about: each would be a search of its own)
            if unknown then landing = false end
            if at[d] and d.cont == t.cont and landing
                and not (not d.fly and best and at[d] + ROADS * sqrt((d.x - t.x) ^ 2 + (d.y - t.y) ^ 2) / sp >= best)
            then
                local y = walk(d, t)
                local total = y and at[d] + y / sp
                -- (a flight: the walks to and from the flight masters at their real length too, against the walk's)
                if total and d.fly then
                    local board = pred[d].leg.from
                    total = (total + (ROAD_REAL - 1) * ((at[board] or 0) + y / sp)) / ROAD_REAL
                    if onFoot and best == onFoot then total = total + FLY_GAIN / ROAD_REAL end
                end
                if total and (not best or total < best) then
                    best = total
                    via[i] = d
                end
            end
        end
        if best then
            out[i] = best
        elseif t.cont ~= here.cont then
            out[i] = false
        end
    end
    -- (a time found while other walks are still on their way can only get shorter: it stands meanwhile, and
    -- onReady says when more is known)
    if #missing > 0 then
        local upto
        if allHere then
            upto = { idx = {}, min = nil }
            for i, p in ipairs(missing) do
                if isTarget[key(p)] then upto.idx[i] = true end
            end
            for k in pairs(isTarget) do
                if tab[k] then upto.min = math.max(upto.min or 0, reach[k] or tab[k]) end
            end
        end
        costs(nav, here.cont, here.x, here.y, missing, function(res, bound, raw)
            if times ~= tab then return end
            for i, p in ipairs(missing) do
                local k = key(p)
                asking[k] = nil
                if res and res[i] == false then
                    far[k] = math.max(far[k] or 0, bound)
                elseif res then
                    tab[k], reach[k] = res[i], raw and raw[i]
                end
            end
            if res then ready() end
        end, function() return times == tab end, true, urgent, upto)
    end
    for from, list in pairs(need) do
        Walk.Need(from, list, function(ok, fresh)
            if ok and fresh ~= false then ready() end
        end, nil, urgent)
    end
    if waiting then
        for i, t in ipairs(targets) do
            -- (no ship goes to that continent at all: no way, whatever is still on its way)
            if out[i] == false and dockConts[t.cont] and dockConts[here.cont] then out[i] = nil end
        end
    end
    -- The way taken, per target: { { from = dock, to = dock, sec } ... } the rides in order (none: on foot).
    local plans = {}
    for i in ipairs(targets) do
        local rides, d, guard = {}, via[i], 0
        while d and pred[d] and guard < 50 do
            guard = guard + 1
            local p = pred[d]
            if p.leg then
                table.insert(rides, 1, p.leg)
                d = p.leg.from
            else
                d = p.from
            end
        end
        plans[i] = rides
    end
    return out, plans
end

function Walk.Seconds(here, to, onReady)
    return Walk.SecondsMany(here, { to }, onReady)[1]
end

-- The option changed: nothing kept stays.
function Walk.Reset()
    kept, keptCount, times, timesCell, timesAsking, timesFar, timesReach, asking = {}, 0, {}, nil, {}, {}, {}, {}
    for _, c in ipairs(CITIES) do c.box = nil end
end

-- The player's continent is decoded ahead (out of combat, a while after loading in), not on the first search.
do
    local f = CreateFrame and CreateFrame("Frame")
    if f then
        f:RegisterEvent("PLAYER_ENTERING_WORLD")
        f:RegisterEvent("PLAYER_REGEN_ENABLED")
        f:SetScript("OnEvent", function(_, event)
            -- (the mesh data is a few MB of Lua: loaded while the loading screen is still up)
            local at = UnitPosition and select(4, UnitPosition("player"))
            if at and ns.Mesh and Walk.Api(at) then ns.Mesh.Load(at) end
            -- (the end of a fight: only the data one that started in it could not load)
            if event == "PLAYER_REGEN_ENABLED" then return end
            C_Timer.After(8, function()
                local cont = UnitPosition and select(4, UnitPosition("player"))
                if cont and Walk.Api(cont) and ns.Nav.Preload then ns.Nav.Preload(cont) end
            end)
        end)
    end
end

Walk._test = {
    reset = function() Walk.Reset() end,
}
