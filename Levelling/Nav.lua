-- Quest Tracker Pro: our own walking routes - how far a walk really is (round mountains, along passes), from the
-- walking graph tools/navgen builds out of the game's terrain (NavEK.lua, NavKalimdor.lua).
--
-- The graph: one cluster per map tile (533 yards). Its nodes are the places to cross into the next tile (and the
-- ends of hand-made links: bridges, tunnels, lifts); its edges the walks between them. A point joins the graph
-- through its 66-yard subcell: a straight walk to the subcell's anchor, then the anchor's walk to each node of its
-- tile. A search is Dijkstra over the nodes from where one stands, spread over frames (BUDGET ms a frame).
--
-- Data is decoded only for the continent asked about, on first use, and read in place with string.byte (no table
-- per node or edge). A walk the graph does not know (no ground there, no link) counts as the straight line times
-- UNKNOWN: never "no way", so a missing link cannot hide a quest.
local _, ns = ...

local Nav = {}
ns.Nav = Nav

local TILE = 1600 / 3
local CELLS = 64
local SUB = 8
local UNIT = 8               -- yards per unit in the subcell costs
local UNKNOWN = 1.3          -- the straight line times this when the graph has no walk
local SAME_AREA = 1.15       -- two points in one area of one tile: the straight line times this
local BUDGET = 1             -- ms of search a frame (a long search goes on over more frames: smoother play)
local PATH_BUDGET = 4        -- the same for a way to be drawn: the player waits for it (not in a fight)

local byte, floor, sqrt, huge = string.byte, math.floor, math.sqrt, math.huge

local conts = {}             -- continent -> decoded state, or false (no data / could not decode)

local function u16(s, i) local a, b = byte(s, i, i + 1) return a + b * 256 end
local function u32(s, i)
    local a, b, c, d = byte(s, i, i + 3)
    return a + b * 256 + c * 65536 + d * 16777216
end

-- The continent's graph: { s (the blob), tiles = { key -> { first, count, sub } }, nodes, nodeAt, edgeAt, subAt }.
-- Its header (one record a tile) is read over frames: a graph still being read waits in loading[cont].
local loading = {}
local function decode(text)
    local enc = C_EncodingUtil
    if not (enc and enc.DecodeBase64 and enc.DecompressString and Enum and Enum.CompressionMethod) then return nil end
    local ok, bin = pcall(enc.DecodeBase64, text)
    if not (ok and bin) then return nil end
    local ok2, s = pcall(enc.DecompressString, bin, Enum.CompressionMethod.Zlib)
    if not (ok2 and type(s) == "string") or s:sub(1, 4) ~= "QTPN" then return nil end
    return s
end

-- Reads the tile records still to read (each its own call on the blob, which is a few MB): up to deadline (a
-- debugprofilestop time) when one is given. False when it stopped short of the end.
local function readTiles(st, deadline)
    local s, shaped = st.s, st.shaped
    while st.read < st.ntiles do
        local p = st.p
        local key, first, count, sub = u16(s, p), u16(s, p + 2), byte(s, p + 4), u32(s, p + 5)
        st.tiles[key] = { first = first, count = count, sub = sub, shp = shaped and u32(s, p + 9) or nil }
        st.subs = st.subs + SUB * SUB * (4 + count)
        st.p = p + (shaped and 13 or 9)
        st.read = st.read + 1
        if deadline and st.read < st.ntiles and debugprofilestop() > deadline then return false end
    end
    return true
end

-- The continent's graph, decoded on first call. deadline (optional, a debugprofilestop time): the header is read
-- up to it and false comes back while it is not finished - the next call goes on from there.
function Nav.Load(cont, raw, deadline)
    local st = conts[cont]
    if st ~= nil then return st or nil end
    st = loading[cont]
    if not st then
        local parts = ns.NavData and ns.NavData[cont]
        local s = raw or (parts and decode(table.concat(parts)))
        -- (the text is not needed once decoded: let it go)
        if parts and ns.NavData then ns.NavData[cont] = nil end
        if not s then
            conts[cont] = false
            return nil
        end
        local version, ntiles, nnodes, nedges = byte(s, 5), u16(s, 7), u16(s, 9), u32(s, 11)
        -- (version 3 adds the shapes of the walks inside a tile: the way along a road, round a hill)
        local shaped = version >= 3
        st = { s = s, tiles = {}, nodes = nnodes, edges = nedges, ntiles = ntiles, cont = cont, shaped = shaped,
            read = 0, p = 15, subs = 0 }
        loading[cont] = st
    end
    if not readTiles(st, deadline) then return false end
    loading[cont] = nil
    st.nodeAt = st.p                       -- 9 bytes a node: r, c, connected area (u16), edge offset (u32), edge count
    st.edgeAt = st.p + st.nodes * 9        -- 4 bytes an edge: node, yards
    st.subAt = st.edgeAt + st.edges * 4    -- per tile, 64 subcells: anchor, area, connected area (u16), a cost per node
    st.shapeAt = st.subAt + st.subs        -- per tile: u16 count, each: node a, node b, point count, points (r, c)
    st.read, st.subs, st.p = nil, nil, nil
    conts[cont] = st
    return st
end

function Nav.Has(cont)
    if conts[cont] ~= nil then return conts[cont] ~= false end
    return loading[cont] ~= nil or (ns.NavData and ns.NavData[cont]) ~= nil
end

-- A world point's cell: tile key, row and column in the tile (fractional).
local function cellOf(x, y)
    local row = (32 - x / TILE) * CELLS
    local col = (32 - y / TILE) * CELLS
    local ty, tx = floor(row / CELLS), floor(col / CELLS)
    return ty * 64 + tx, row - ty * CELLS, col - tx * CELLS, ty, tx
end

local function worldOf(ty, tx, r, c)
    return (32 - (ty * CELLS + r + 0.5) / CELLS) * TILE, (32 - (tx * CELLS + c + 0.5) / CELLS) * TILE
end

-- How a point joins the graph: { key, area, ax, ay (anchor), walk (to the anchor), costs = { node -> yards } } or
-- nil (no ground near). Its own subcell's anchor, else the nearest one around it in the tile.
local function attach(st, x, y)
    local key, r, c, ty, tx = cellOf(x, y)
    local t = st.tiles[key]
    if not t then return nil end
    local s = st.s
    local sr, sc = floor(r / SUB), floor(c / SUB)
    local best, bestD
    for ring = 0, 2 do
        for dr = -ring, ring do
            for dc = -ring, ring do
                if math.max(math.abs(dr), math.abs(dc)) == ring then
                    local rr, cc = sr + dr, sc + dc
                    if rr >= 0 and rr < SUB and cc >= 0 and cc < SUB then
                        local at = st.subAt + t.sub + (rr * SUB + cc) * (4 + t.count)
                        local a = byte(s, at)
                        -- (an anchor with a walk to at least one node of the tile: a cut-off bit of ground is no
                        -- way in)
                        local joined = false
                        if a ~= 255 then
                            for k = 0, t.count - 1 do
                                if byte(s, at + 4 + k) ~= 255 then
                                    joined = true
                                    break
                                end
                            end
                        end
                        if joined then
                            local ar, ac = rr * SUB + floor(a / SUB), cc * SUB + a % SUB
                            local d = (ar + 0.5 - r) ^ 2 + (ac + 0.5 - c) ^ 2
                            if not bestD or d < bestD then best, bestD = { at, ar, ac, rr, cc }, d end
                        end
                    end
                end
            end
        end
        if best then break end
    end
    if not best then return nil end
    local at, ar, ac = best[1], best[2], best[3]
    local ax, ay = worldOf(ty, tx, ar, ac)
    local p = { key = key, area = byte(s, at + 1), comp = u16(s, at + 2), ax = ax, ay = ay, costs = {},
        tile = t, ty = ty, tx = tx, sr = best[4], sc = best[5] }
    p.walk = sqrt((x - ax) ^ 2 + (y - ay) ^ 2) * SAME_AREA
    for k = 0, t.count - 1 do
        local v = byte(s, at + 4 + k)
        if v ~= 255 then p.costs[t.first + k] = v * UNIT end
    end
    return p
end

-- The nearest place to (x, y) that joins the graph in connected area `comp`, looked for in wider and wider circles:
-- its attach, or nil. For a way to be drawn whose end stands on a bit of ground joined to nothing (a hut, a rock in
-- the water): the walk then goes as close as the graph knows.
local NEAR_STEP, NEAR_RINGS = 40, 20 -- yards a circle, circles (800 yards)
local function nearby(st, x, y, comp)
    for ring = 1, NEAR_RINGS do
        for k = 0, 15 do
            local a = k * math.pi / 8
            local p = attach(st, x + math.cos(a) * ring * NEAR_STEP, y + math.sin(a) * ring * NEAR_STEP)
            if p and p.comp == comp then
                p.walk = sqrt((x - p.ax) ^ 2 + (y - p.ay) ^ 2) * SAME_AREA
                return p
            end
        end
    end
    return nil
end

---------------------------------------------------------------------------
-- The search: from one point to many, over frames
---------------------------------------------------------------------------
-- The search's big tables, kept for the next one: made anew each time they were a few hundred KB of garbage a search.
local spare
local function empty(t) for k in pairs(t) do t[k] = nil end end
local wipe = _G.wipe or empty

-- yards[i] from (x, y) to targets[i] = { x, y } on continent cont. step(): runs until done or over budget; returns
-- true when finished. Synchronous callers loop step() themselves.
-- upto = { idx = { [i] = true }, min = yards }: only the targets in idx (and every walk up to min yards) are wanted
-- for sure. The search then stops there: another target farther than that answers false, and out.reach says how far
-- it got. (All targets otherwise, and when a wanted one has no walk to find.)
local function search(cont, x, y, targets, wantPath, upto)
    local st = Nav.Load(cont)
    local out = {}
    local function straight(t) return sqrt((x - t.x) ^ 2 + (y - t.y) ^ 2) end
    local src = st and attach(st, x, y)
    local goals = {}
    -- (a way to be drawn has one target: an end off the graph, or cut off from the other, is moved to the nearest
    -- place that does join)
    local snapped
    if wantPath and st and targets[1] then
        local t = targets[1]
        local g = attach(st, t.x, t.y)
        if src and (not g or g.comp ~= src.comp) then
            snapped = nearby(st, t.x, t.y, src.comp)
        end
        if not snapped and g and (not src or g.comp ~= src.comp) then
            src = nearby(st, x, y, g.comp) or src
        end
    end
    for i, t in ipairs(targets) do
        out[i] = straight(t) * UNKNOWN
        local g = st and src and (i == 1 and snapped or attach(st, t.x, t.y))
        -- (another connected area of the continent: no walk joins them - an island, a cut-off cliff top - and no
        -- search can find one)
        if g and g.comp ~= src.comp then g = nil end
        if g then
            -- (the same area of the same tile: no need to leave it)
            if g.key == src.key and g.area == src.area then
                out[i] = straight(t) * SAME_AREA
                g.sameArea = true
            end
            g.i = i
            goals[#goals + 1] = g
        end
    end
    if #goals == 0 then
        if wantPath and targets[1] then
            out.path = { { x = x, y = y }, { x = targets[1].x, y = targets[1].y }, straight = true }
        end
        return function() return true end, out
    end
    local s = st.s
    -- (taken from the spare set while this search runs: one given up half way just drops its set)
    local set = spare or { {}, {}, {}, {}, {} }
    spare = nil
    local dist, nodeOf, nextOf, head = set[1], set[2], set[3], set[5]
    local prev = wantPath and set[4] or nil -- node -> the node before it on its walk
    -- The queue: walks are whole yards, so a list per yard (head[d] -> entry -> nextOf[entry]) takes them shortest
    -- first with no sorting. A node found again by a shorter walk is a new entry; the old one is skipped when taken.
    -- (dist counts from the source's anchor: base yards, the walk to it, are added where a real length is needed)
    local base, cur, made, taken = src.walk, huge, 0, 0
    for n, c in pairs(src.costs) do
        dist[n] = c
        made = made + 1
        nodeOf[made], nextOf[made] = n, head[c] or 0
        head[c] = made
        if c < cur then cur = c end
    end
    -- Which goals each node can finish: node -> { goal, yards from the node }.
    local at = {}
    for _, g in ipairs(goals) do
        g.best = huge
        for n, c in pairs(g.costs) do
            local l = at[n]
            if not l then
                l = {}
                at[n] = l
            end
            l[#l + 1] = { g, c + g.walk }
        end
    end
    local open = #goals
    local bound = huge
    -- The goals the search must finish (upto): nil when all of them.
    local first, firstOpen, least = nil, 0, 0
    if upto then
        local byTarget = {}
        for _, g in ipairs(goals) do byTarget[g.i] = g end
        first, least = {}, upto.min or 0
        for i in pairs(upto.idx) do
            local g = byTarget[i]
            if not g then
                first = nil
                break
            end
            first[g] = true
            firstOpen = firstOpen + 1
        end
        if first and firstOpen == 0 then
            if upto.min then bound = least else first = nil end
        end
    end
    local nodeAt, edgeAt = st.nodeAt, st.edgeAt
    local function step(deadline)
        local count = 0
        while taken < made do
            local entry = head[cur]
            while not entry do
                cur = cur + 1
                entry = head[cur]
            end
            local n, d = nodeOf[entry], cur
            local after = nextOf[entry]
            head[cur] = after > 0 and after or nil
            taken = taken + 1
            if d <= dist[n] then
                if d + base > bound then break end
                local l = at[n]
                if l then
                    for _, e in ipairs(l) do
                        local g = e[1]
                        local v = d + base + e[2]
                        if v < g.best then
                            if g.best == huge then
                                open = open - 1
                                if first and first[g] then firstOpen = firstOpen - 1 end
                            end
                            g.best = v
                            g.via = n
                        end
                    end
                    if (first and firstOpen == 0) or (not first and open == 0) then
                        -- (every goal that matters has a walk: nothing longer than the longest of them can improve one)
                        local far = first and least or 0
                        for _, g in ipairs(goals) do
                            -- (one in the same area of a tile answers its straight hop when that is shorter)
                            if not first or first[g] then
                                far = math.max(far, g.sameArea and math.min(g.best, out[g.i]) or g.best)
                            end
                        end
                        bound = math.min(bound, far)
                    end
                end
                -- (the node's edges and each edge read with one call: this is the loop the whole search is)
                local q = nodeAt + n * 9
                local a, b, c, e, ec = byte(s, q + 4, q + 8)
                local p = edgeAt + (a + b * 256 + c * 65536 + e * 16777216) * 4
                for _ = 1, ec do
                    local m1, m2, y1, y2 = byte(s, p, p + 3)
                    local m = m1 + m2 * 256
                    local nd = d + y1 + y2 * 256
                    local old = dist[m]
                    if old == nil or nd < old then
                        dist[m] = nd
                        if prev then prev[m] = n end
                        made = made + 1
                        nodeOf[made], nextOf[made] = m, head[nd] or 0
                        head[nd] = made
                    end
                    p = p + 4
                end
            end
            count = count + 1
            if deadline and count % 4 == 0 and debugprofilestop() > deadline then return false end
        end
        -- (a walk the graph found counts, however long; the straight-line guess only stands in for none)
        for _, g in ipairs(goals) do
            if first and not first[g] and not g.sameArea and g.best > bound then
                out[g.i] = false -- (farther than out.reach: not worked out)
            elseif g.best < huge then
                local same = out[g.i]
                out[g.i] = g.best
                if g.sameArea and same < g.best then
                    out[g.i] = same
                    g.via = nil
                end
            end
        end
        if first and bound < huge then out.reach = bound end
        if wantPath then out.path = Nav._pathOf(st, x, y, src, goals[1], targets[1], prev) end
        wipe(dist); wipe(nodeOf); wipe(nextOf); wipe(set[4]); wipe(head)
        spare = set
        return true
    end
    return step, out
end
Nav._search = search

---------------------------------------------------------------------------
-- Paths: the world points of a walk (for the arrow and the map)
---------------------------------------------------------------------------
-- Hand-made links (tools/navgen/links.py: keep the two the same): name, the two ends (world x, y).
Nav.LINKS = {
    [0] = {
        { "South Gate tunnel", -5615, -2208, -5651, -2546 },
        { "Dun Algaz", -4646, -2707, -4083, -2625 },
        { "Thandol Span", -2560, -2450, -2190, -2470 },
        { "Deeprun Tram", -8380, 580, -5079, -796 },
        { "Blackrock Mountain", -7734, -1098, -7318, -1121 },
    },
    [1] = {
        { "The Great Lift", -4562, -1875, -4662, -1833 },
        { "Talondeep Path", 1945, -735, 1550, -600 },
        { "Thunder Bluff lift", -1054, -38, -1104, -38 },
        { "Thunder Bluff lift", -1279, 179, -1246, 154 },
        { "Thunder Bluff bridge north", -1083, 217, -1142, 208 },
        { "Thunder Bluff bridge south", -1083, -200, -1142, -158 },
        { "Thunder Bluff bridge west", -1362, -104, -1308, -100 },
        { "Freewind Post lift", -5388, -2504, -5412, -2462 },
        { "Freewind Post bridge", -5421, -2404, -5421, -2288 },
        { "Timbermaw to Moonglade", 6754, -2111, 7075, -2108 },
        { "Timbermaw to Winterspring", 6754, -2111, 6903, -2295 },
        { "Rut'theran portal", 8653, 970, 9952, 2419 },
    },
}

-- Ways through a link that are not straight (read off the mesh's ground): its name and points from end to end. The
-- graph's hop through Dun Algaz comes from the Wetlands road; the mesh's own starts at the tunnels' north mouth.
local SOUTH = { -4646, -2707, -4635, -2699, -4575, -2694, -4495, -2692, -4460, -2692, -4449, -2665, -4437, -2575,
    -4424, -2485, -4410, -2466 }
local function joined(tail)
    local out = {}
    for i, v in ipairs(SOUTH) do out[i] = v end
    for _, v in ipairs(tail) do out[#out + 1] = v end
    return out
end
Nav.SHAPES = {
    [0] = {
        { "Dun Algaz", joined({ -4092, -2463, -4081, -2458, -4046, -2430, -4012, -2387, -4016, -2382, -4026, -2383,
            -4071, -2404, -4084, -2416, -4092, -2434, -4086, -2618, -4083, -2625 }) },
        { "Dun Algaz", joined({ -4315, -2465, -4282, -2484 }) },
    },
}

-- Kalimdor: Talondeep Path (north mouth to south) and Timbermaw Hold (from Felwood to its two other mouths).
local TALON = { 1940, -735, 1895, -719, 1860, -733, 1835, -717, 1829, -693, 1815, -681, 1786, -670, 1751, -676,
    1722, -664, 1700, -641, 1672, -627, 1657, -607, 1646, -604, 1616, -602, 1597, -578, 1589, -575, 1568, -581,
    1523, -578, 1521, -582, 1524, -592, 1532, -597, 1548, -597 }
local HALL = { 6755, -2090, 6779, -2087, 6800, -2095, 6815, -2099, 6862, -2116, 6877, -2113, 6904, -2094,
    6933, -2085, 6946, -2082, 7003, -2072, 7014, -2082, 7020, -2108 }
local function through(ax, ay, inner, more, bx, by)
    local out = { ax, ay }
    for _, v in ipairs(inner) do out[#out + 1] = v end
    for _, v in ipairs(more) do out[#out + 1] = v end
    out[#out + 1], out[#out + 2] = bx, by
    return out
end
Nav.SHAPES[1] = {
    { "Talondeep Path", through(1945, -735, TALON, {}, 1550, -600) },
    { "Talondeep Path", through(1899, -746, TALON, {}, 1575, -683) }, -- (the mesh's own hop)
    { "Timbermaw to Moonglade", through(6754, -2111, HALL, { 7045, -2108 }, 7075, -2108) },
    { "Timbermaw to Winterspring", through(6754, -2111, HALL, { 7023, -2130, 7020, -2170, 7004, -2196, 6969, -2253,
        6961, -2260, 6933, -2266 }, 6903, -2295) },
}

-- The way with each shaped link's straight hop (the graph's or the mesh's) replaced by its points; `pts` itself
-- when there is none. The points are marked `shaped`: unlike a lift or the tram, their legs are walked.
function Nav.Shape(cont, pts)
    local out
    for i, p in ipairs(pts) do
        if out then out[#out + 1] = p end
        local q = pts[i + 1]
        for _, L in ipairs(q and not pts.straight and Nav.SHAPES[cont] or {}) do
            local shape = L[2]
            local n = #shape
            local function at(a, j) return (a.x - shape[j]) ^ 2 + (a.y - shape[j + 1]) ^ 2 < 70 * 70 end
            local forth = at(p, 1) and at(q, n - 1)
            if forth or at(p, n - 1) and at(q, 1) then
                if not out then
                    out = { straight = pts.straight, refined = pts.refined }
                    for j = 1, i do out[j] = pts[j] end
                end
                out[#out] = { x = p.x, y = p.y, z = p.z, link = L[1], shaped = true }
                local from, to, step = 3, n - 3, 2
                if not forth then from, to, step = n - 3, 3, -2 end
                for j = from, to, step do out[#out + 1] = { x = shape[j], y = shape[j + 1], link = L[1], shaped = true } end
                -- (the mesh's shaped stretch grows by the points put into it)
                if out.refined and i < out.refined then out.refined = out.refined + (n - 4) / 2 end
                break
            end
        end
    end
    return out or pts
end

-- The link from (ax, ay) to (bx, by), if these are the two ends of one (the graph's ends are snapped to ground within
-- some yards of these): its name.
local function linkName(cont, ax, ay, bx, by)
    local near = 70 * 70
    for _, L in ipairs(Nav.LINKS[cont] or {}) do
        local d1 = (ax - L[2]) ^ 2 + (ay - L[3]) ^ 2
        local d2 = (bx - L[4]) ^ 2 + (by - L[5]) ^ 2
        local d3 = (ax - L[4]) ^ 2 + (ay - L[5]) ^ 2
        local d4 = (bx - L[2]) ^ 2 + (by - L[3]) ^ 2
        if (d1 < near and d2 < near) or (d3 < near and d4 < near) then return L[1] end
    end
    return nil
end

-- A node's tile (a binary search over the tiles by their first node, the list made once).
local function tileOfNode(st, n)
    local list = st.tileList
    if not list then
        list = {}
        -- (a tile with no nodes shares its first with the next one: left out)
        for key, t in pairs(st.tiles) do
            if t.count > 0 then list[#list + 1] = { key = key, t = t } end
        end
        table.sort(list, function(a, b) return a.t.first < b.t.first end)
        st.tileList = list
    end
    local lo, hi = 1, #list
    while lo < hi do
        local mid = floor((lo + hi + 1) / 2)
        if list[mid].t.first <= n then lo = mid else hi = mid - 1 end
    end
    local e = list[lo]
    return e.key, e.t
end

-- Node n: its tile (key, record, ty, tx), its cell in the tile and its world place.
local function nodeInfo(st, n)
    local key, t = tileOfNode(st, n)
    local q = st.nodeAt + n * 9
    local r, c = byte(st.s, q), byte(st.s, q + 1)
    local ty, tx = floor(key / 64), key % 64
    local wx, wy = worldOf(ty, tx, r, c)
    return { key = key, t = t, ty = ty, tx = tx, r = r, c = c, x = wx, y = wy, k = n - t.first }
end

-- The way inside a tile from subcell (sr, sc) to node k of it: down the subcells' walks to that node (each stores
-- its walk to every node of its tile), one neighbouring subcell at a time: their anchors' world places, at most 24.
local function descend(st, t, ty, tx, sr, sc, k, pts)
    local s, row = st.s, 4 + t.count
    local function cost(rr, cc)
        if rr < 0 or rr >= SUB or cc < 0 or cc >= SUB then return 255 end
        local at = st.subAt + t.sub + (rr * SUB + cc) * row
        if byte(s, at) == 255 then return 255 end
        return byte(s, at + 4 + k)
    end
    local cur = cost(sr, sc)
    for _ = 1, 24 do
        if cur == 255 or cur <= 1 then break end
        local br, bc, bv
        for dr = -1, 1 do
            for dc = -1, 1 do
                if dr ~= 0 or dc ~= 0 then
                    local v = cost(sr + dr, sc + dc)
                    if v < cur and (not bv or v < bv) then br, bc, bv = sr + dr, sc + dc, v end
                end
            end
        end
        if not br then break end
        sr, sc, cur = br, bc, bv
        local a = byte(s, st.subAt + t.sub + (sr * SUB + sc) * row)
        local wx, wy = worldOf(ty, tx, sr * SUB + floor(a / SUB), sc * SUB + a % SUB)
        pts[#pts + 1] = { x = wx, y = wy }
    end
    return cur ~= 255 and cur <= 1
end

-- The walk between nodes a and b of tile t (version 3): its inner points appended to pts, from a towards b; false
-- when the tile has no walk between them (a hand link). The tile's list is indexed on first use.
local function shapeOf(st, t, ty, tx, a, b, pts)
    local idx = t.shapes
    if not idx then
        idx = {}
        local s, p = st.s, st.shapeAt + t.shp
        for _ = 1, u16(s, p) do
            local na, nb, np = byte(s, p + 2, p + 4)
            idx[na * 256 + nb] = p + 2
            p = p + 3 + np * 2
        end
        t.shapes = idx
    end
    local lo, hi = a, b
    if lo > hi then lo, hi = b, a end
    local at = idx[lo * 256 + hi]
    if not at then return false end
    local s, np = st.s, byte(st.s, at + 2)
    local from, to, dir = 0, np - 1, 1
    if a > b then from, to, dir = np - 1, 0, -1 end
    for i = from, to, dir do
        local r, c = byte(s, at + 3 + i * 2, at + 4 + i * 2)
        local wx, wy = worldOf(ty, tx, r, c)
        pts[#pts + 1] = { x = wx, y = wy }
    end
    return true
end

-- The points of the walk the search found: from (x, y) through its subcell's anchor, the nodes (each stretch inside
-- a tile followed down the subcells), the goal's anchor, the goal. A straight walk (same area, nothing found): the
-- two ends. Each point { x, y, link = true when it starts a hand-made link (tram, lift, tunnel) }.
local GUESS_LEG = 150 -- yards: a longer first or last leg is no walk the graph knows
function Nav._pathOf(st, x, y, src, g, target, prev)
    local pts = { { x = x, y = y } }
    if not (g and g.via) then
        pts[2] = { x = target.x, y = target.y }
        -- (no walk found: a guess, not to be drawn or taken over a real way; the same area of a tile is a real hop)
        if not (g and g.sameArea) then pts.straight = true end
        return pts
    end
    local back, n = {}, g.via
    while n do
        back[#back + 1] = n
        n = prev[n]
    end
    local chain = {}
    for i = #back, 1, -1 do chain[#chain + 1] = back[i] end
    pts[#pts + 1] = { x = src.ax, y = src.ay }
    local first = nodeInfo(st, chain[1])
    if first.key == src.key then descend(st, src.tile, src.ty, src.tx, src.sr, src.sc, first.k, pts) end
    local last = nil
    for _, m in ipairs(chain) do
        local info = nodeInfo(st, m)
        if last then
            -- (inside a tile: down the subcells from the last node towards this one. A step the subcells do not
            -- walk - far into the next tile, or no walk in the tile - is a hand-made link when its ends are a link's:
            -- tram, lift, tunnel; its name on the point it starts from)
            local walked
            if info.key ~= last.key then
                walked = false
            elseif st.shaped then
                -- (the walk's own shape: along the road it takes, not a straight line across the fields)
                walked = shapeOf(st, info.t, info.ty, info.tx, last.k, info.k, pts)
            else
                walked = descend(st, info.t, info.ty, info.tx, floor(last.r / SUB), floor(last.c / SUB), info.k, pts)
            end
            if not walked then
                local name = linkName(st.cont, last.x, last.y, info.x, info.y)
                if name then pts[#pts].link = name end
            end
        end
        pts[#pts + 1] = { x = info.x, y = info.y }
        last = info
    end
    if last and last.key == g.key then
        -- (to the goal's anchor: the goal's subcells' way to the last node, walked backwards)
        local back = {}
        descend(st, g.tile, g.ty, g.tx, g.sr, g.sc, last.k, back)
        for i = #back, 1, -1 do pts[#pts + 1] = back[i] end
    end
    pts[#pts + 1] = { x = g.ax, y = g.ay }
    pts[#pts + 1] = { x = target.x, y = target.y }
    -- (an end on cut-off ground was snapped to the walk from far off: that leg is a guess, drawn as one)
    for _, i in ipairs({ 2, #pts }) do
        local a, b = pts[i - 1], pts[i]
        if (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 > GUESS_LEG * GUESS_LEG then b.guess = true end
    end
    return pts
end

-- Why there is no walk from (x, y) to (tx, ty), for "/qb way time".
function Nav.Why(cont, x, y, tx, ty)
    local st = conts[cont]
    if not st then return "no walking graph loaded" end
    local a, b = attach(st, x, y), attach(st, tx, ty)
    return ("from %.0f %.0f (%s) to %.0f %.0f (%s), continent %d"):format(x, y, a and ("area " .. a.comp) or "off the graph",
        tx, ty, b and ("area " .. b.comp) or "off the graph", cont)
end

-- Synchronous (tests, small searches): yards to each target.
function Nav.CostsNow(cont, x, y, targets, upto)
    local step, out = search(cont, x, y, targets, nil, upto)
    step(nil)
    return out
end

-- The queue of searches, one after the other, BUDGET ms a frame (PATH_BUDGET for a way to be drawn). The first search on a continent decodes its graph
-- (a few dozen ms): never in combat.
local queue, runner = {}, nil
local measuredTick
local function finish(job, out)
    table.remove(queue, 1)
    xpcall(function() job.done(out) end, geterrorhandler())
end
local function tick()
    local start = debugprofilestop()
    while true do
        local job = queue[1]
        if not job then
            runner:SetScript("OnUpdate", nil)
            return
        end
        -- (a search on a continent not decoded yet waits out combat; the searches behind it go first)
        if not job.step and conts[job.cont] == nil and InCombatLockdown and InCombatLockdown() then
            local k = 2
            while queue[k] and not queue[k].step and conts[queue[k].cont] == nil do k = k + 1 end
            if not queue[k] then return end
            job = table.remove(queue, k)
            table.insert(queue, 1, job)
        end
        local waited = (job.path or job.urgent) and not job.calm and not (InCombatLockdown and InCombatLockdown())
        local deadline = start + (waited and PATH_BUDGET or BUDGET)
        if job.load then
            -- (a graph decoded ahead: its header read over the frames, the decode itself in the first one)
            if conts[job.cont] == nil then
                local ok, st = pcall(Nav.Load, job.cont, nil, deadline)
                if not ok then
                    finish(job, nil)
                    geterrorhandler()(st)
                    return
                end
                if st == false then return end
            end
            finish(job, nil)
        elseif job.live and not job.live() then
            finish(job, nil)
        elseif not job.step and conts[job.cont] == nil then
            -- the graph is decoded in frames of its own, the header over several: with the first search on top, one
            -- call runs too long
            local ok, st = pcall(Nav.Load, job.cont, nil, deadline)
            if not ok then
                finish(job, nil)
                geterrorhandler()(st)
            end
            return
        else
            if not job.step then
                local ok, step, out = pcall(search, job.cont, job.x, job.y, job.targets, job.path, job.upto)
                if not ok then
                    finish(job, nil)
                    geterrorhandler()(step)
                    return
                end
                job.step, job.out = step, out
            end
            local ok, fin = pcall(job.step, deadline)
            if not ok then
                finish(job, nil)
                geterrorhandler()(fin)
                return
            end
            if not fin then return end
            finish(job, job.out)
        end
        if debugprofilestop() > deadline then return end
    end
end

measuredTick = ns.Measured and ns.Measured("nav search", tick) or tick

-- Whether the continent's graph is decoded already (a search there does not pay for it).
function Nav.Ready(cont)
    return conts[cont] ~= nil
end

-- Decode the player's continent ahead, out of combat, so the first search does not pay for it.
function Nav.Preload(cont)
    if cont ~= nil and conts[cont] == nil and not (InCombatLockdown and InCombatLockdown()) then
        table.insert(queue, { cont = cont, load = true, done = function() end })
        if not runner then runner = CreateFrame("Frame") end
        runner:SetScript("OnUpdate", measuredTick)
    end
end

-- done(yards) later (nil when given up); live(): still wanted.
function Nav.PathNow(cont, x, y, tx, ty)
    local step, out = search(cont, x, y, { { x = tx, y = ty } }, true)
    step(nil)
    return out.path, out[1]
end

-- done(points, yards) later: the walk from (x, y) to (tx, ty) as world points (nil when given up). The player is
-- waiting to see it: it goes before the searches for travel times (many, and long), after the ways asked for before
-- it. A search it cuts in front of goes on from where it was. calm: nobody waits (a look for a shortcut): after the
-- waited ways and the arrow's times, at the background's share of a frame.
function Nav.Path(cont, x, y, tx, ty, done, live, calm)
    local at = 1
    while queue[at] and (queue[at].path or (calm and queue[at].urgent)) and (calm or not queue[at].calm) do
        at = at + 1
    end
    table.insert(queue, at, { cont = cont, x = x, y = y, targets = { { x = tx, y = ty } }, path = true, calm = calm,
        live = live, done = function(out) if out then done(out.path, out[1]) else done(nil) end end })
    if not runner then runner = CreateFrame("Frame") end
    runner:SetScript("OnUpdate", measuredTick)
end

-- urgent: the player's arrow is waiting for it (walk or fly): after the ways to be drawn, before the rest.
-- upto: as search takes it (done's yards then hold false for targets farther than yards.reach).
function Nav.Costs(cont, x, y, targets, done, live, urgent, upto)
    local at = #queue + 1
    if urgent then
        at = 1
        while queue[at] and ((queue[at].path and not queue[at].calm) or queue[at].urgent) do at = at + 1 end
    end
    table.insert(queue, at, { cont = cont, x = x, y = y, targets = targets, done = done, live = live, urgent = urgent,
        upto = upto })
    if not runner then runner = CreateFrame("Frame") end
    runner:SetScript("OnUpdate", measuredTick)
end

Nav._test = {
    reset = function() conts, loading, queue = {}, {}, {} end,
    cellOf = cellOf,
    worldOf = worldOf,
}
