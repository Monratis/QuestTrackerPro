-- Quest Tracker Pro: the drawn route on our navigation mesh (tools/navmesh) - round walls, fences and trees, over
-- bridges, through doors. The walking graph (Nav.lua) still measures distances and finds long ways; this only shapes
-- the line that is shown, and gives nothing when it has no answer (the caller then draws the graph's way).
--
-- Data: one record per map tile (533 yards), in the two LoadOnDemand addons QuestTrackerPro_Nav_EK and _Kalimdor
-- (the format: tools/navmesh/pack.py). A tile is decoded only when a search reaches it, the last few are kept.
-- A search is A* over the polygons, then the string pulled tight through the edges it crossed. It runs in a
-- coroutine, BUDGET ms a frame.
local _, ns = ...

local Mesh = {}
ns.Mesh = Mesh

local TILE = 1600 / 3
local UNIT = TILE / 1024        -- yards per unit of a record's x and z
local HEIGHT = 0.4              -- yards per unit of its heights
local BUDGET = 3                -- ms of search a frame: the player waits to see the way (the walking graph may take
local COMBAT_BUDGET = 1         -- its own in the same one); in a fight
local KEEP = 9                  -- decoded tiles kept
local MAX_EXPANDED = 30000      -- polygons one search looks at, at most
local AROUND = 1                -- tiles past the rectangle of start and goal a search may go
local WATER_COST = 2            -- a yard swum against a yard walked
local ROAD_COST = 0.6           -- a yard on a road against a yard across country (tools/navgen/build.py ROAD)
local AIM = 0.75                -- the search's guess of what is left: below 1, so a longer way by road is found
local STEP = 1.2                -- yards of height two edges at a tile border may differ at one of their ends
local SNAP, SNAP_GOAL = 8, 15   -- yards a point may lie off the mesh (the goal: an NPC behind a counter)
local KEEP_CLEAR = 0.6          -- yards the line stays off the ends of the edges it crosses

local ADDONS = { [0] = "QuestTrackerPro_Nav_EK", [1] = "QuestTrackerPro_Nav_Kalimdor" }

local floor, sqrt, abs, min, max, huge = math.floor, math.sqrt, math.abs, math.min, math.max, math.huge
local yield = coroutine.yield

local tiles = {}                -- continent * 4096 + key -> decoded tile, or false (no record, or a broken one)
local order = {}                -- the same ids, the least lately used first
local asked = {}                -- continent -> the data addon was asked for
local decoding                  -- the id of the tile being decoded (a broken record is not tried again)
local EMPTY = {}

---------------------------------------------------------------------------
-- The data
---------------------------------------------------------------------------
local function records(cont)
    local all = _G.QuestTrackerPro_MeshData
    return all and all[cont]
end

local function canDecode()
    local e = C_EncodingUtil
    return e and e.DecompressString and e.DeserializeCBOR and Enum and Enum.CompressionMethod
        and true or false
end

-- The continent's data addon, loaded once (out of combat: it is a few MB of Lua).
function Mesh.Load(cont)
    if records(cont) then return true end
    local name = ADDONS[cont]
    if not name or asked[cont] or not canDecode() then return false end
    if InCombatLockdown and InCombatLockdown() then return false end
    local load = C_AddOns and C_AddOns.LoadAddOn or LoadAddOn
    if not load then return false end
    asked[cont] = true
    pcall(load, name)
    return records(cont) ~= nil
end

function Mesh.Has(cont)
    return not Mesh.off and ADDONS[cont] ~= nil and canDecode() and records(cont) ~= nil
end

---------------------------------------------------------------------------
-- A tile
---------------------------------------------------------------------------
-- The four sides: the record's coordinate and its value on that side, and the neighbour's key step. (col grows with
-- smaller world y, row with smaller world x)
local SIDES = {
    { along = "uz", across = "ux", at = 0, step = 1 },       -- towards col + 1
    { along = "uz", across = "ux", at = 1024, step = -1 },   -- towards col - 1
    { along = "ux", across = "uz", at = 0, step = 64 },      -- towards row + 1
    { along = "ux", across = "uz", at = 1024, step = -64 },  -- towards row - 1
}

-- The middle of a polygon (worked out when asked: few are).
local function centre(t, p)
    if t.ch then return nil, nil, t.ch[p] end -- (the tests' tiles)
    local f, n = t.first[p], t.count[p]
    local sx, sy, sh = 0, 0, 0
    for k = f + 1, f + n do
        local i = t.idx[k]
        sx, sy, sh = sx + t.x[i], sy + t.y[i], sh + t.h[i]
    end
    return sx / n, sy / n, sh / n
end

-- (world: x grows north, y west. A record's x runs along world y, its z along world x, from the tile's corner with
-- the smallest of both)
local function unpackTile(cont, key, pause)
    local set = records(cont)
    local text = set and set[key]
    if not text then return false end
    local enc = C_EncodingUtil
    local plain = enc.DecompressString(text, Enum.CompressionMethod.Zlib)
    local r = plain and enc.DeserializeCBOR(plain)
    if type(r) ~= "table" then return false end
    pause()
    local row, col = floor(key / 64), key % 64
    local x0, y0 = (31 - row) * TILE, (31 - col) * TILE
    local X, Y, H, rim, UX, UZ = {}, {}, {}, {}, {}, {}
    local sides = { {}, {}, {}, {} }
    local t = { key = key, x0 = x0, y0 = y0, ux = UX, uz = UZ, x = X, y = Y, h = H, extra = {}, stitched = {},
        sides = sides, border = {} }
    local dx, dz, dy = r[1], r[2], r[3]
    local u, v, w = 0, 0, 0
    for i = 1, #dx do
        u, v, w = u + dx[i], v + dz[i], w + dy[i]
        Y[i], X[i], H[i] = y0 + u * UNIT, x0 + v * UNIT, w * HEIGHT
        if u <= 1 or u >= 1023 or v <= 1 or v >= 1023 then rim[i], UX[i], UZ[i] = true, u, v end
        if i % 2000 == 0 then pause() end
    end
    pause()
    local sizes, codes, near = r[4], r[5], r[6]
    local first, count, water, road = {}, {}, {}, {}
    local idx = {}
    local border = t.border
    local at, high = 0, 0
    for p = 1, #sizes do
        local n = sizes[p]
        if n >= 16 then road[p], n = true, n - 16 end
        if n >= 8 then water[p], n = true, n - 8 end
        first[p], count[p] = at, n
        local out
        for k = at + 1, at + n do
            local i = high - codes[k]
            if i == high then high = high + 1 end
            i = i + 1
            idx[k] = i
            if rim[i] and near[k] == 0 then out = true end
        end
        if out then
            for k = 0, n - 1 do
                if near[at + k + 1] == 0 then
                    local a, b = idx[at + k + 1], idx[at + (k + 1) % n + 1]
                    if rim[a] and rim[b] then
                        for side = 1, 4 do
                            local S = SIDES[side]
                            local across, along = t[S.across], t[S.along]
                            if abs(across[a] - S.at) <= 1 and abs(across[b] - S.at) <= 1 then
                                local l = sides[side]
                                if along[a] > along[b] then l[#l + 1] = { p, b, a } else l[#l + 1] = { p, a, b } end
                                local bp = border[p]
                                if bp then bp[#bp + 1] = side else border[p] = { side } end
                            end
                        end
                    end
                end
            end
        end
        at = at + n
        if p % 800 == 0 then pause() end
    end
    t.first, t.count, t.water, t.idx, t.near = first, count, water, idx, near
    t.road = road
    t.polys = #sizes
    -- (edges that only partly lie on each other: links of their own, with the stretch they share)
    local seams = r[7]
    for s = 1, #seams, 4 do
        local p, k, q, m = seams[s] + 1, seams[s + 1], seams[s + 2] + 1, seams[s + 3]
        local a = idx[first[p] + k + 1]
        local b = idx[first[p] + (k + 1) % count[p] + 1]
        local c = idx[first[q] + m + 1]
        local d = idx[first[q] + (m + 1) % count[q] + 1]
        local ex, ey = t.x[b] - t.x[a], t.y[b] - t.y[a]
        local len = ex * ex + ey * ey
        if len > 0 then
            local tc = ((t.x[c] - t.x[a]) * ex + (t.y[c] - t.y[a]) * ey) / len
            local td = ((t.x[d] - t.x[a]) * ex + (t.y[d] - t.y[a]) * ey) / len
            local lo, hi = max(0, min(tc, td)), min(1, max(tc, td))
            if hi > lo then
                local ax, ay = t.x[a] + ex * lo, t.y[a] + ey * lo
                local bx, by = t.x[a] + ex * hi, t.y[a] + ey * hi
                local e = t.extra[p]
                if not e then e = {} t.extra[p] = e end
                e[#e + 1] = { key, q, ax, ay, bx, by }
                e = t.extra[q]
                if not e then e = {} t.extra[q] = e end
                e[#e + 1] = { key, p, ax, ay, bx, by }
            end
        end
    end
    return t
end

local function tileAt(cont, key, pause)
    local id = cont * 4096 + key
    local t = tiles[id]
    if t == nil then
        -- (no pcall: the decode yields, which Lua 5.1 cannot do across one; an error ends the search, see tick)
        decoding = id
        t = unpackTile(cont, key, pause) or false
        decoding = nil
        tiles[id] = t
        pause(true) -- (one tile a frame at most)
    end
    if t then
        for i = #order, 1, -1 do
            if order[i] == id then
                if i == #order then return t end
                table.remove(order, i)
                break
            end
        end
        order[#order + 1] = id
    end
    return t
end

-- Between searches: the tiles not used lately are let go.
local function trim()
    while #order > KEEP do
        tiles[table.remove(order, 1)] = nil
    end
end

local function keyOf(x, y)
    return floor(32 - x / TILE) * 64 + floor(32 - y / TILE)
end

---------------------------------------------------------------------------
-- A point on the mesh
---------------------------------------------------------------------------
local BUCKETS = 16

local function buckets(t, pause)
    local b = t.buckets
    if b then return b end
    b = {}
    local size = TILE / BUCKETS
    local X, Y, idx, first, count, x0, y0 = t.x, t.y, t.idx, t.first, t.count, t.x0, t.y0
    for p = 1, t.polys do
        local f = first[p]
        local i = idx[f + 1]
        local ax, ay = X[i], Y[i]
        local bx, by = ax, ay
        for k = f + 2, f + count[p] do
            i = idx[k]
            local x, y = X[i], Y[i]
            if x < ax then ax = x elseif x > bx then bx = x end
            if y < ay then ay = y elseif y > by then by = y end
        end
        ax, bx, ay, by = (ax - x0) / size, (bx - x0) / size, (ay - y0) / size, (by - y0) / size
        ax, bx, ay, by = ax - ax % 1, bx - bx % 1, ay - ay % 1, by - by % 1
        if ax < 0 then ax = 0 end
        if ay < 0 then ay = 0 end
        if bx > BUCKETS - 1 then bx = BUCKETS - 1 end
        if by > BUCKETS - 1 then by = BUCKETS - 1 end
        for c = ax, bx do
            for j = ay, by do
                local l = b[c * BUCKETS + j]
                if l then l[#l + 1] = p else b[c * BUCKETS + j] = { p } end
            end
        end
        if p % 800 == 0 then pause() end
    end
    t.buckets = b
    return b
end

-- How far (x, y) is from polygon p (0 inside it).
local function gap(t, p, x, y)
    local f, n = t.first[p], t.count[p]
    local sign, inside, best = 0, true, huge
    local i = t.idx[f + n]
    local ax, ay = t.x[i], t.y[i]
    for k = 1, n do
        local j = t.idx[f + k]
        local bx, by = t.x[j], t.y[j]
        local ex, ey = bx - ax, by - ay
        local c = ex * (y - ay) - ey * (x - ax)
        if c ~= 0 then
            if sign == 0 then
                sign = c > 0 and 1 or -1
            elseif (c > 0) ~= (sign > 0) then
                inside = false
            end
        end
        local len = ex * ex + ey * ey
        local s = len > 0 and max(0, min(1, ((x - ax) * ex + (y - ay) * ey) / len)) or 0
        local d = (x - ax - ex * s) ^ 2 + (y - ay - ey * s) ^ 2
        if d < best then best = d end
        ax, ay = bx, by
    end
    if inside then return 0 end
    return sqrt(best)
end

-- How far beside the point a polygon still counts as under it: the simplified edge of a floor can end just short of a
-- spot by the wall, and a roof above would then be the only thing "under" it.
local BESIDE = 1

-- The polygons under (x, y) - one per level there is - or the nearest one within `snap` yards.
local function locate(cont, x, y, snap, pause)
    local key = keyOf(x, y)
    local t = tileAt(cont, key, pause)
    if not t then return nil end
    local b = buckets(t, pause)
    local size = TILE / BUCKETS
    local bi, bj = floor((x - t.x0) / size), floor((y - t.y0) / size)
    local under, nearest, nearD = {}, nil, snap
    local ring = math.ceil(snap / size)
    local seen = {}
    for di = -ring, ring do
        for dj = -ring, ring do
            local i, j = bi + di, bj + dj
            if i >= 0 and i < BUCKETS and j >= 0 and j < BUCKETS then
                for _, p in ipairs(b[i * BUCKETS + j] or EMPTY) do
                    if not seen[p] then
                        seen[p] = true
                        local d = gap(t, p, x, y)
                        if d <= BESIDE then
                            under[#under + 1] = p
                        elseif d < nearD then
                            nearest, nearD = p, d
                        end
                    end
                end
                pause()
            end
        end
    end
    if #under == 0 and nearest then under[1] = nearest end
    if #under == 0 then return nil end
    return under, t
end
Mesh._locate = locate

---------------------------------------------------------------------------
-- Tiles side by side
---------------------------------------------------------------------------
local OPPOSITE = { 2, 1, 4, 3 }

-- The ways from tile t over one of its sides into the next tile, added to t's polygons.
local function stitch(cont, t, side, pause)
    if t.stitched[side] then return end
    local S = SIDES[side]
    local col = t.key % 64
    local other = not (S.step == 1 and col == 63) and not (S.step == -1 and col == 0)
        and tileAt(cont, t.key + S.step, pause)
    if not other then
        t.stitched[side] = true
        return
    end
    local mine, theirs = t.sides[side], other.sides[OPPOSITE[side]]
    pause()
    local a1, a2 = t[S.along], other[S.along]
    local found = {} -- added at the end: a search given up half way leaves the tile as it was
    for i, e in ipairs(mine) do
        local p, a, b = e[1], e[2], e[3]
        for _, f in ipairs(theirs) do
            local q, c, d = f[1], f[2], f[3]
            local lo, hi = max(a1[a], a2[c]), min(a1[b], a2[d])
            if hi - lo >= 1 then
                local function apart(s)
                    return t.h[a] + (t.h[b] - t.h[a]) * (s - a1[a]) / max(1, a1[b] - a1[a])
                        - other.h[c] - (other.h[d] - other.h[c]) * (s - a2[c]) / max(1, a2[d] - a2[c])
                end
                -- (two straightened edges over one slope: close at either end, or crossing on the way)
                local d1, d2 = apart(lo), apart(hi)
                if d1 * d2 < 0 or abs(d1) <= STEP or abs(d2) <= STEP then
                    local s0 = (lo - a1[a]) / max(1, a1[b] - a1[a])
                    local s1 = (hi - a1[a]) / max(1, a1[b] - a1[a])
                    found[#found + 1] = { p, other.key, q,
                        t.x[a] + (t.x[b] - t.x[a]) * s0, t.y[a] + (t.y[b] - t.y[a]) * s0,
                        t.x[a] + (t.x[b] - t.x[a]) * s1, t.y[a] + (t.y[b] - t.y[a]) * s1 }
                end
            end
        end
        if i % 16 == 0 then pause() end
    end
    for _, f in ipairs(found) do
        local l = t.extra[f[1]]
        if not l then l = {} t.extra[f[1]] = l end
        l[#l + 1] = { f[2], f[3], f[4], f[5], f[6], f[7] }
    end
    t.stitched[side] = true
end

---------------------------------------------------------------------------
-- The search
---------------------------------------------------------------------------
local function push(heap, keys, n, k)
    local i = #heap + 1
    while i > 1 do
        local p = (i - i % 2) / 2
        if keys[p] <= k then break end
        heap[i], keys[i] = heap[p], keys[p]
        i = p
    end
    heap[i], keys[i] = n, k
end

local function pop(heap, keys)
    local top = heap[1]
    local n = #heap
    local last, k = heap[n], keys[n]
    heap[n], keys[n] = nil, nil
    n = n - 1
    if n > 0 then
        local i = 1
        while true do
            local c = i * 2
            if c > n then break end
            if c < n and keys[c + 1] < keys[c] then c = c + 1 end
            if keys[c] >= k then break end
            heap[i], keys[i] = heap[c], keys[c]
            i = c
        end
        heap[i], keys[i] = last, k
    end
    return top
end

-- The hand-made links (Nav.LINKS: lifts, the tram, tunnels the mesh does not hold) that start in tile t:
-- polygon -> { { x, y (the other end), name } }. A link whose ground the mesh already walks does no harm.
local function linksOf(cont, t, pause)
    if t.links then return t.links end
    local found = {}
    for _, link in ipairs(ns.Nav and ns.Nav.LINKS and ns.Nav.LINKS[cont] or {}) do
        for _, e in ipairs({ { link[2], link[3], link[4], link[5] }, { link[4], link[5], link[2], link[3] } }) do
            if keyOf(e[1], e[2]) == t.key then
                local at = locate(cont, e[1], e[2], 40, pause)
                for _, p in ipairs(at or {}) do
                    found[p] = found[p] or {}
                    found[p][#found[p] + 1] = { x = e[3], y = e[4], fx = e[1], fy = e[2], name = link[1] }
                end
            end
        end
    end
    t.links = found
    return found
end

-- The levels to start from: the one at the height of the way last followed here, else all of them.
local function prefer(t, polys, height, level, tol)
    if #polys == 1 then return polys end
    if not height and level then
        -- (no height known - the client hides it: outdoors the player stands on the top level, in a cave on the lowest)
        local top, low = -huge, huge
        for _, p in ipairs(polys) do
            top, low = max(top, select(3, centre(t, p))), min(low, select(3, centre(t, p)))
        end
        local want, near = level == "up" and top or low, {}
        for _, p in ipairs(polys) do
            if abs(select(3, centre(t, p)) - want) < 3 then near[#near + 1] = p end
        end
        return #near > 0 and near or polys
    end
    if not height then return polys end
    local near, low, lowD = {}, nil, huge
    for _, p in ipairs(polys) do
        local d = abs(select(3, centre(t, p)) - height)
        if d < (tol or 3) then near[#near + 1] = p end
        if d < lowD then low, lowD = p, d end
    end
    -- (a steep ramp's polygon can have its middle higher than the player: then the nearest level, never all of them)
    return #near > 0 and near or { low }
end

local ID = 65536 -- node = tile key * ID + polygon

-- A* from (x, y) to (tx, ty): the crossings from start to goal, or nil.
local function astar(cont, x, y, tx, ty, height, pause, level, tol)
    local goals, goalTile = locate(cont, tx, ty, SNAP_GOAL, pause)
    if not goals then return nil end
    local starts, startTile = locate(cont, x, y, SNAP, pause)
    if not starts then return nil end
    local goal = {}
    for _, p in ipairs(goals) do goal[goalTile.key * ID + p] = true end
    local g, atX, atY, from, done = {}, {}, {}, {}, {}
    local via = {} -- the crossing into a node: the edge of the polygon it came from, or { a, b, c, d, name }
    local heap, keys = {}, {}
    for _, p in ipairs(prefer(startTile, starts, height, level, tol)) do
        local n = startTile.key * ID + p
        g[n], atX[n], atY[n] = 0, x, y
        push(heap, keys, n, sqrt((tx - x) ^ 2 + (ty - y) ^ 2) * AIM)
    end
    local expanded = 0
    local k1, k2 = keyOf(x, y), keyOf(tx, ty)
    local row1, row2 = min(floor(k1 / 64), floor(k2 / 64)) - AROUND, max(floor(k1 / 64), floor(k2 / 64)) + AROUND
    local col1, col2 = min(k1 % 64, k2 % 64) - AROUND, max(k1 % 64, k2 % 64) + AROUND
    local function reach(n, m, x2, y2, step, cross, name)
        if done[m] then return end
        -- (a link may lead far; the walk itself keeps to the tiles round start and goal)
        if not name then
            local key = floor(m / ID)
            local row, col = floor(key / 64), key % 64
            if row < row1 or row > row2 or col < col1 or col > col2 then return end
        end
        local cost = g[n] + step
        if g[m] and g[m] <= cost then return end
        g[m], atX[m], atY[m], from[m], via[m] = cost, x2, y2, n, cross
        push(heap, keys, m, cost + sqrt((tx - x2) ^ 2 + (ty - y2) ^ 2) * AIM)
    end
    local lastKey, t, base, near, idx, X, Y, first, counts, water, road, border, extra, links
    while heap[1] do
        local n = pop(heap, keys)
        if not done[n] then
            done[n] = true
            if goal[n] then
                local key, p = floor(n / ID), n % ID
                local way, last = {}, n
                while from[n] do
                    local pk, pp = floor(from[n] / ID), from[n] % ID
                    local pt = tiles[cont * 4096 + pk]
                    local e = via[n]
                    local cx, cy, ch = centre(pt, pp)
                    if type(e) == "number" then
                        local f = pt.first[pp]
                        local a, b = pt.idx[f + e + 1], pt.idx[f + (e + 1) % pt.count[pp] + 1]
                        way[#way + 1] = { pt.x[a], pt.y[a], pt.x[b], pt.y[b], nil, cx, cy, ch }
                    else
                        way[#way + 1] = { e[3], e[4], e[5], e[6], e.name, cx, cy, ch }
                    end
                    n = from[n]
                end
                for i = 1, floor(#way / 2) do way[i], way[#way - i + 1] = way[#way - i + 1], way[i] end
                return way, select(3, centre(tiles[cont * 4096 + floor(n / ID)], n % ID)), select(3, centre(tiles[cont * 4096 + key], p)), last
            end
            expanded = expanded + 1
            if expanded > MAX_EXPANDED then return nil end
            local p = n % ID
            local key = (n - p) / ID
            if key ~= lastKey then
                lastKey = key
                t = tiles[cont * 4096 + key] or tileAt(cont, key, pause)
                base, near, idx, X, Y, first, counts = key * ID, t.near, t.idx, t.x, t.y, t.first, t.count
                water, road, border, extra = t.water, t.road, t.border, t.extra
                links = linksOf(cont, t, pause)
            end
            local f, count = first[p], counts[p]
            local weight = water[p] and WATER_COST or road[p] and ROAD_COST or 1
            local hx, hy, gn = atX[n], atY[n], g[n]
            for k = 0, count - 1 do
                local m = near[f + k + 1]
                if m ~= 0 then
                    m = n + m
                    if not done[m] then
                        local a, b = idx[f + k + 1], idx[k + 1 == count and f + 1 or f + k + 2]
                        local mx, my = (X[a] + X[b]) / 2, (Y[a] + Y[b]) / 2
                        local cost = gn + ((mx - hx) ^ 2 + (my - hy) ^ 2) ^ 0.5 * weight
                        local old = g[m]
                        if not old or cost < old then
                            g[m], atX[m], atY[m], from[m], via[m] = cost, mx, my, n, k
                            push(heap, keys, m, cost + ((tx - mx) ^ 2 + (ty - my) ^ 2) ^ 0.5 * AIM)
                        end
                    end
                end
            end
            -- (an open edge on the tile's border: the next tile may go on there)
            if border[p] then
                for _, side in ipairs(border[p]) do
                    if not t.stitched[side] then stitch(cont, t, side, pause) end
                end
            end
            local more = extra[p]
            if more then
                for i = 1, #more do
                    local e = more[i]
                    local mx, my = (e[3] + e[5]) / 2, (e[4] + e[6]) / 2
                    if tiles[cont * 4096 + e[1]] or tileAt(cont, e[1], pause) then
                        reach(n, e[1] * ID + e[2], mx, my, sqrt((mx - hx) ^ 2 + (my - hy) ^ 2) * weight, e)
                    end
                end
            end
            if links[p] then
                for _, l in ipairs(links[p]) do
                    local at, other = locate(cont, l.x, l.y, 40, pause)
                    for _, q in ipairs(at or EMPTY) do
                        reach(n, other.key * ID + q, l.x, l.y, sqrt((l.x - hx) ^ 2 + (l.y - hy) ^ 2),
                            { 0, 0, l.x, l.y, l.fx, l.fy, name = l.name }, l.name)
                    end
                end
            end
            pause()
        end
    end
    return nil
end

---------------------------------------------------------------------------
-- The line through the crossings
---------------------------------------------------------------------------
-- (u, v) = (world y, world x): the handedness the sides below are chosen in.
local function cross(au, av, bu, bv, pu, pv)
    return (bu - au) * (pv - av) - (bv - av) * (pu - au)
end

-- The funnel: the shortest line from (su, sv) to (eu, ev) through gates { lu, lv, ru, rv, h }; appends its corners.
local function funnel(out, su, sv, gates, eu, ev, eh, pause)
    gates[#gates + 1] = { eu, ev, eu, ev, eh }
    local au, av = su, sv
    local lu, lv, ru, rv = su, sv, su, sv
    local li, ri, lh, rh = 0, 0, eh, eh
    local function same(u1, v1, u2, v2) return abs(u1 - u2) < 0.01 and abs(v1 - v2) < 0.01 end
    local function corner(u, v, h)
        out[#out + 1] = { x = v, y = u, z = h }
        au, av, lu, lv, ru, rv = u, v, u, v, u, v
    end
    local i, steps = 1, 0
    while i <= #gates do
        local c = gates[i]
        local nlu, nlv, nru, nrv, h = c[1], c[2], c[3], c[4], c[5]
        local turned = false
        if cross(au, av, ru, rv, nru, nrv) >= 0 then
            if same(au, av, ru, rv) or cross(au, av, lu, lv, nru, nrv) < 0 then
                ru, rv, ri, rh = nru, nrv, i, h
            else
                corner(lu, lv, lh)
                i, ri, li = li, li, li
                turned = true
            end
        end
        if not turned and cross(au, av, lu, lv, nlu, nlv) <= 0 then
            if same(au, av, lu, lv) or cross(au, av, ru, rv, nlu, nlv) > 0 then
                lu, lv, li, lh = nlu, nlv, i, h
            else
                corner(ru, rv, rh)
                i, li, ri = ri, ri, ri
            end
        end
        i = i + 1
        steps = steps + 1
        if steps % 64 == 0 then pause() end
        if steps > 20000 then break end
    end
    out[#out + 1] = { x = ev, y = eu, z = eh }
end

local function line(x, y, tx, ty, way, startH, goalH, pause)
    local out = { { x = x, y = y, z = startH } }
    local gates, su, sv = {}, y, x
    for i, w in ipairs(way) do
        local ax, ay, bx, by, name, cx, cy, h = w[1], w[2], w[3], w[4], w[5], w[6], w[7], w[8]
        if name then
            -- (a lift or the tram: the line ends where one gets on (bx, by) and starts again where one gets off)
            funnel(out, su, sv, gates, by, bx, h, pause)
            out[#out].link = name
            out[#out + 1] = { x = ax, y = ay, z = way[i + 1] and way[i + 1][8] or goalH }
            gates, su, sv = {}, ay, ax
        else
            -- (kept off the corners a little)
            local len = sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
            local s = len > 0 and min(KEEP_CLEAR / len, 0.3) or 0
            ax, ay, bx, by = ax + (bx - ax) * s, ay + (by - ay) * s, bx - (bx - ax) * s, by - (by - ay) * s
            local au, av, bu, bv = ay, ax, by, bx
            if cross(cy, cx, (au + bu) / 2, (av + bv) / 2, au, av) > 0 then
                gates[#gates + 1] = { au, av, bu, bv, h }
            else
                gates[#gates + 1] = { bu, bv, au, av, h }
            end
        end
    end
    funnel(out, su, sv, gates, ty, tx, goalH, pause)
    return out
end

---------------------------------------------------------------------------
-- Searches, one after the other, over frames
---------------------------------------------------------------------------
local followed -- the way last given: where its points are high tells the level the player is on

-- Where the player was last known to stand: { cont, x, y, h }. A tower's ramp winds over the ground at its foot: the
-- way last followed passes above the player there, and with no height known a search would start on any level - the
-- one nearest the goal, through the tower's wall. A player moves smoothly: the level is the one nearest the last.
local known
local CONTINUITY = 80 -- yards a player may have moved since for the last height to be believed

local function heightAt(cont, x, y)
    local last = known and known.cont == cont and known.h
        and sqrt((x - known.x) ^ 2 + (y - known.y) ^ 2) <= CONTINUITY and known
    local moved = last and sqrt((x - last.x) ^ 2 + (y - last.y) ^ 2)
    if followed and followed.cont == cont then
        local best, h = 15 * 15, nil
        local pts = followed.pts
        for i = 1, #pts - 1 do
            local a, b = pts[i], pts[i + 1]
            if not a.link and a.z and b.z then
                local ex, ey = b.x - a.x, b.y - a.y
                local len = ex * ex + ey * ey
                local s = len > 0 and max(0, min(1, ((x - a.x) * ex + (y - a.y) * ey) / len)) or 0
                local d = (x - a.x - ex * s) ^ 2 + (y - a.y - ey * s) ^ 2
                local at = a.z + (b.z - a.z) * s
                if last then
                    -- (near the way, on the level the player was on; the nearest only when none is)
                    if d < 15 * 15 and abs(at - last.h) <= moved + 3 and (not h or abs(at - last.h) < abs(h - last.h)) then
                        best, h = d, at
                    end
                elseif d < best then
                    best, h = d, at
                end
            end
        end
        if h then return h end
    end
    if last then return last.h, 3 + moved end
    return nil
end

-- The way as points { x, y, z, link } or nil. pause(): called often, may yield.
local function find(cont, x, y, tx, ty, pause, level)
    trim()
    local height, tol = heightAt(cont, x, y)
    local way, startH, goalH = astar(cont, x, y, tx, ty, height, pause, level, tol)
    if way then known = { cont = cont, x = x, y = y, h = startH } end
    if not way then
        trim()
        return nil
    end
    pause()
    local pts = line(x, y, tx, ty, way, startH, goalH, pause)
    followed = { cont = cont, pts = pts }
    trim()
    return pts
end

local function nothing() end

-- Synchronous (tests).
function Mesh.PathNow(cont, x, y, tx, ty)
    return find(cont, x, y, tx, ty, nothing)
end

local queue, runner = {}, nil
local failed = {} -- "continent:from>to" -> when a search there found no way
local FAILED_FOR = 60 -- seconds it is believed
local function place(job)
    return ("%d:%d,%d>%d,%d"):format(job.cont, floor(job.x / 100), floor(job.y / 100), floor(job.tx / 10),
        floor(job.ty / 10))
end
local function seconds() return GetTime and GetTime() or 0 end
local deadline = 0
local function pause(now)
    if now or debugprofilestop() > deadline then yield() end
end

local function finish(job, pts)
    table.remove(queue, 1)
    decoding = nil
    xpcall(function() job.done(pts) end, geterrorhandler())
end

local function tick()
    local start, fight = debugprofilestop(), InCombatLockdown and InCombatLockdown()
    while true do
        local job = queue[1]
        if not job then
            runner:SetScript("OnUpdate", nil)
            return
        end
        deadline = start + ((fight or job.calm) and COMBAT_BUDGET or BUDGET)
        local before = not job.co and failed[place(job)]
        if job.live and not job.live() or before and seconds() - before < FAILED_FOR then
            trim()
            finish(job, nil)
        else
            job.co = job.co or coroutine.create(find)
            local began = debugprofilestop()
            local ok, result = coroutine.resume(job.co, job.cont, job.x, job.y, job.tx, job.ty, pause, job.level)
            job.ms, job.frames = (job.ms or 0) + debugprofilestop() - began, (job.frames or 0) + 1
            if not ok then
                if decoding then tiles[decoding], decoding = false, nil end
                finish(job, nil)
                geterrorhandler()(result)
                return
            end
            if coroutine.status(job.co) ~= "dead" then return end
            Mesh.last = { points = result and #result, ms = job.ms, frames = job.frames }
            failed[place(job)] = not result and seconds() or nil
            finish(job, result)
        end
        if debugprofilestop() > deadline then return end
    end
end

-- "/qb maps": whether the line on the screen comes from the mesh. "off"/"on" turns it off and on for this session, to
-- compare with the walking graph's line.
function Mesh.Slash(arg)
    if arg == "off" or arg == "on" then Mesh.off = arg == "off" or nil end
    local say = ns.say or print
    local cont = UnitPosition and select(4, UnitPosition("player"))
    say("Route maps: " .. (Mesh.off and "off (walking graph only)" or (cont and Mesh.Has(cont))
        and "on, data loaded" or "on, no data for this place"))
    local l = Mesh.last
    if l then
        say(("Last search: %s, %.0f ms of work over %d frames"):format(
            l.points and ("a way of " .. l.points .. " points") or "no way (walking graph used)", l.ms, l.frames))
    end
end

local measured
-- done(points) later: the way from (x, y) to (tx, ty) on continent cont, nil when the mesh has none.
function Mesh.Path(cont, x, y, tx, ty, done, live, calm)
    -- (which level the player stands on, when the place has several: the game's indoors flag and the caves say)
    local level
    if IsIndoors and ns.Caves and ns.Caves.IsPlayerAt and ns.Caves.IsPlayerAt(x, y) then
        local ok, cave = pcall(ns.Caves.PlayerIn, cont, x, y)
        if ok then level = cave and "down" or (not IsIndoors() and "up" or nil) end
    end
    -- (calm: nobody waits for it - behind the waited ones, at the fight's share of a frame)
    local at = #queue + 1
    -- (never before one already started: a search stopped half way through reading a tile must finish first)
    while not calm and queue[at - 1] and queue[at - 1].calm and not queue[at - 1].co do at = at - 1 end
    table.insert(queue, at, { cont = cont, x = x, y = y, tx = tx, ty = ty, done = done, live = live, level = level,
        calm = calm })
    measured = measured or (ns.Measured and ns.Measured("mesh search", tick) or tick)
    if not runner then runner = CreateFrame("Frame") end
    runner:SetScript("OnUpdate", measured)
end

Mesh._test = {
    prefer = prefer,
    reset = function() tiles, order, asked, queue, followed, decoding, failed, known = {}, {}, {}, {}, nil, nil, {}, nil end,
    tiles = function() return tiles end,
    keyOf = keyOf,
}
