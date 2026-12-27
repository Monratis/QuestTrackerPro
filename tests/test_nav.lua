-- Unit tests for Nav.lua: the walking graph's binary format, joining points through their subcell, Dijkstra over the
-- nodes, the straight-line fallbacks and the search spread over frames.
-- Run with: lua.exe tests/test_nav.lua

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

local clock = 0
_G.debugprofilestop = function() return clock end
local frames = {}
_G.InCombatLockdown = function() return false end
_G.geterrorhandler = function() return function(e) error(e) end end
_G.CreateFrame = function()
    local f = {}
    function f:SetScript(_, fn) frames[1] = fn end
    return f
end

local ns = {}
assert(addonfile("Nav.lua"))("QuestTrackerPro", ns)
local Nav = ns.Nav
local TILE = 1600 / 3

-- The blob, as tools/navgen/build.py writes it.
local function u8(v) return string.char(v) end
local function u16(v) return string.char(v % 256, math.floor(v / 256) % 256) end
local function u32(v) return u16(v % 65536) .. u16(math.floor(v / 65536)) end
-- tiles: { { ty, tx, nodes = { { r, c, comp, edges = { { to, yards } } } }, sub = function(sr, sc) -> anchor, area,
-- costs (per node of the tile, units of 8 yards), comp (the connected area of the continent, default 1) } }
-- version 3 (shaped): a tile's shapes = { { a, b, { { r, c }, ... } } } (nodes of the tile from 0, a < b).
local function blob(tiles, shaped)
    local head, tileB, nodeB, edgeB, subB = {}, {}, {}, {}, {}
    local first, nedges, subLen, shpB, shpLen = 0, 0, 0, {}, 0
    local all = {}
    for _, t in ipairs(tiles) do
        for _, n in ipairs(t.nodes) do all[#all + 1] = n end
    end
    for _, n in ipairs(all) do
        n.e0 = nedges
        for _, e in ipairs(n.edges) do
            edgeB[#edgeB + 1] = u16(e[1]) .. u16(e[2])
            nedges = nedges + 1
        end
    end
    for _, t in ipairs(tiles) do
        tileB[#tileB + 1] = u16(t.ty * 64 + t.tx) .. u16(first) .. u8(#t.nodes) .. u32(subLen)
            .. (shaped and u32(shpLen) or "")
        if shaped then
            local list = t.shapes or {}
            local sb = u16(#list)
            for _, e in ipairs(list) do
                sb = sb .. u8(e[1]) .. u8(e[2]) .. u8(#e[3])
                for _, q in ipairs(e[3]) do sb = sb .. u8(q[1]) .. u8(q[2]) end
            end
            shpB[#shpB + 1] = sb
            shpLen = shpLen + #sb
        end
        for sr = 0, 7 do
            for sc = 0, 7 do
                local a, area, costs, comp = t.sub(sr, sc)
                local s = u8(a) .. u8(area) .. u16(comp or 1)
                for k = 1, #t.nodes do s = s .. u8(costs[k]) end
                subB[#subB + 1] = s
                subLen = subLen + #s
            end
        end
        for _, n in ipairs(t.nodes) do
            nodeB[#nodeB + 1] = u8(n[1]) .. u8(n[2]) .. u16(n[3]) .. u32(n.e0) .. u8(#n.edges)
        end
        first = first + #t.nodes
    end
    head = "QTPN" .. u8(shaped and 3 or 2) .. u8(0) .. u16(#tiles) .. u16(#all) .. u32(nedges)
    return head .. table.concat(tileB) .. table.concat(nodeB) .. table.concat(edgeB) .. table.concat(subB)
        .. table.concat(shpB)
end

-- World position of a cell (row, col) of tile (ty, tx).
local function at(ty, tx, r, c)
    return (32 - (ty * 64 + r + 0.5) / 64) * TILE, (32 - (tx * 64 + c + 0.5) / 64) * TILE
end

-- Two tiles side by side (A west, B east), one crossing in the middle of their border. In A, the west half
-- (subcell columns 0-3) is area 1 and joins the crossing; the east half's top row is area 2, cut off (a plateau).
local A = { ty = 10, tx = 10, nodes = { { 32, 63, 1, edges = { { 1, 8 } } } } }
A.sub = function(sr, sc)
    if sr == 0 and sc >= 4 then return 4 * 8 + 4, 2, { 255 } end
    return 4 * 8 + 4, 1, { 40 } -- 320 yards to the crossing from anywhere (a made-up walk)
end
local B = { ty = 10, tx = 11, nodes = { { 32, 0, 1, edges = { { 0, 8 } } } } }
B.sub = function(sr, sc)
    if sr == 7 and sc == 7 then return 255, 0, { 255 } end -- no ground there
    if sr == 0 and sc == 7 then return 4 * 8 + 4, 1, { 30 }, 2 end -- an island: another connected area
    return 4 * 8 + 4, 1, { 20 }
end
Nav.Load(0, blob({ A, B }))
check(Nav.Has(0), "the continent has a graph")

local ax, ay = at(10, 10, 20, 4)   -- in A, west half (subcell 2,0: anchor at cell 20,4)
local bx, by = at(10, 11, 36, 36)  -- in B (subcell 4,4: anchor 36,36)
local out = Nav.CostsNow(0, ax, ay, { { x = bx, y = by } })
check(math.abs(out[1] - (320 + 8 + 160)) < 1, "anchor to crossing, across, crossing to anchor: " .. tostring(out[1]))

-- The same area of one tile: the straight line times SAME_AREA.
local cx, cy = at(10, 10, 60, 20)
out = Nav.CostsNow(0, ax, ay, { { x = cx, y = cy } })
local straight = math.sqrt((ax - cx) ^ 2 + (ay - cy) ^ 2)
check(math.abs(out[1] - straight * 1.15) < 0.5, "same area: straight * 1.15")

-- The plateau (area 2, no walk to the crossing): joined through the ground next to it (a subcell with a walk).
local px, py = at(10, 10, 4, 52)
out = Nav.CostsNow(0, bx, by, { { x = px, y = py } })
straight = math.sqrt((bx - px) ^ 2 + (by - py) ^ 2)
check(out[1] > straight and out[1] < straight * 1.3, "a cut-off spot joins through the ground next to it: " .. out[1])

-- A point on no ground joins through the nearest subcell around it.
local nx, ny = at(10, 11, 60, 60)
out = Nav.CostsNow(0, ax, ay, { { x = nx, y = ny } })
check(out[1] > 488 and out[1] < 600, "snapped to the next subcell: " .. tostring(out[1]))

-- A tunnel that is not straight: the hop through it becomes its points, either way round.
do
    local hop = { { x = -4282, y = -2484 }, { x = -4646, y = -2707 }, { x = -4700, y = -2800 } }
    local p = Nav.Shape(0, hop)
    check(#p == 12 and p[2].x == -4315 and p[10].x == -4635 and p[2].link == "Dun Algaz" and p[12] == hop[3],
        "the way follows the tunnel: " .. #p)
    p = Nav.Shape(0, { { x = -4646, y = -2707 }, { x = -4083, y = -2625 } })
    check(#p == 20 and p[2].x == -4635 and p[19].y == -2618, "from the road's end too, the other way round: " .. #p)
    p = Nav.Shape(1, { { x = 1550, y = -600 }, { x = 1945, y = -735 } })
    check(#p == 24 and p[2].x == 1548 and p[23].x == 1940, "Talondeep Path through its bends: " .. #p)
    p = Nav.Shape(1, { { x = 6754, y = -2111 }, { x = 6903, y = -2295 } })
    check(p[2].y == -2090 and p[#p - 1].x == 6933 and p[#p].y == -2295, "Timbermaw Hold to Winterspring")
    local plain = { { x = 0, y = 0 }, { x = 10, y = 0 } }
    check(Nav.Shape(0, plain) == plain, "any other way stands as it is")
end

-- An island (another connected area): no walk joins it, the straight-line guess.
local ix, iy = at(10, 11, 4, 60)
out = Nav.CostsNow(0, ax, ay, { { x = ix, y = iy } })
straight = math.sqrt((ax - ix) ^ 2 + (ay - iy) ^ 2)
check(math.abs(out[1] - straight * 1.3) < 0.5, "another connected area: straight * 1.3")

-- Only the first target wanted (upto): the search stops there, a farther one answers false; a wanted one with no walk
-- means the whole search.
do
    local cx, cy = at(10, 10, 5, 8)
    local full = Nav.CostsNow(0, ax, ay, { { x = cx, y = cy }, { x = bx, y = by } })
    local o = Nav.CostsNow(0, ax, ay, { { x = cx, y = cy }, { x = bx, y = by } }, { idx = { [1] = true } })
    check(o[1] == full[1] and o[2] == false, "stops at the wanted target: " .. tostring(o[1]) .. " " .. tostring(o[2]))
    check(o.reach and o.reach >= o[1] and o.reach < full[2], "says how far it got: " .. tostring(o.reach))
    o = Nav.CostsNow(0, ax, ay, { { x = cx, y = cy }, { x = bx, y = by } }, { idx = {}, min = full[2] + 1 })
    check(o[1] == full[1] and o[2] == full[2], "everything up to min yards")
    o = Nav.CostsNow(0, ax, ay, { { x = ix, y = iy }, { x = bx, y = by } }, { idx = { [1] = true } })
    check(o[2] == full[2] and not o.reach, "a wanted target with no walk: the whole search")
    local p = Nav.PathNow(0, ax, ay, ix, iy)
    check(p and not p.straight and p[#p].x == ix and p[#p].y == iy,
        "a place cut off: the walk goes as near as the graph joins, then on to it")
    p = Nav.PathNow(0, ax, ay, ax - 20000, ay)
    check(p and #p == 2 and p.straight, "a way only guessed is marked")
    p = Nav.PathNow(0, ax, ay, bx, by)
    check(p and not p.straight, "a walk found is not")
end

-- No graph for that continent or the point outside it: straight * 1.3.
out = Nav.CostsNow(0, ax, ay, { { x = ax + 5000, y = ay } })
check(math.abs(out[1] - 5000 * 1.3) < 1, "outside the graph")
check(not Nav.Has(7), "no graph for another continent")

-- Spread over frames: the answer comes from the frame script.
local got
Nav.Costs(0, ax, ay, { { x = bx, y = by } }, function(o) got = o end)
check(got == nil and frames[1], "answered later")
frames[1]()
check(got and math.abs(got[1] - 488) < 1, "answered on the next frame")
-- A search nobody waits for is dropped.
local dropped = "no"
Nav.Costs(0, ax, ay, { { x = bx, y = by } }, function(o) dropped = o end, function() return false end)
frames[1]()
check(dropped == nil, "dropped: answered nil")

-- The walk as points: from the start through the graph to the goal, its length near the cost.
local pts, yards = Nav.PathNow(0, ax, ay, bx, by)
check(pts and #pts >= 3, "a path of points: " .. tostring(pts and #pts))
check(pts and pts[1].x == ax and pts[#pts].x == bx and pts[#pts].y == by, "the path starts here and ends at the goal")
-- (the synthetic graph's edge yards are made up, not its geometry: the length is checked on real data by hand)
check(math.abs(yards - 488) < 1, "the path's yards are the walk's cost")
-- Spread over frames too.
local gotPts
Nav.Path(0, ax, ay, bx, by, function(p, y) gotPts = p end)
frames[1]()
check(gotPts and #gotPts == #pts, "a path answered on the next frame")
-- A way to be drawn does not stand behind the searches for travel times; ways keep their own order.
do
    local order = {}
    Nav.Costs(0, ax, ay, { { x = bx, y = by } }, function() order[#order + 1] = "times" end)
    Nav.Path(0, ax, ay, bx, by, function() order[#order + 1] = "way 1" end)
    Nav.Path(0, ax, ay, bx, by, function() order[#order + 1] = "way 2" end)
    frames[1]()
    check(table.concat(order, ", ") == "way 1, way 2, times", "drawn ways first: " .. table.concat(order, ", "))
    order = {}
    Nav.Costs(0, ax, ay, { { x = bx, y = by } }, function() order[#order + 1] = "times" end)
    Nav.Costs(0, ax, ay, { { x = bx, y = by } }, function() order[#order + 1] = "arrow" end, nil, true)
    Nav.Path(0, ax, ay, bx, by, function() order[#order + 1] = "way" end)
    frames[1]()
    check(table.concat(order, ", ") == "way, arrow, times", "the arrow's times next: " .. table.concat(order, ", "))
end

-- A look for a shortcut (calm) stands behind the ways waited for and the arrow's times, before the rest.
do
    local order = {}
    Nav.Costs(0, ax, ay, { { x = bx, y = by } }, function() order[#order + 1] = "times" end)
    Nav.Path(0, ax, ay, bx, by, function() order[#order + 1] = "shortcut" end, nil, true)
    Nav.Costs(0, ax, ay, { { x = bx, y = by } }, function() order[#order + 1] = "arrow" end, nil, true)
    Nav.Path(0, ax, ay, bx, by, function() order[#order + 1] = "way" end)
    frames[1]()
    check(table.concat(order, ", ") == "way, arrow, shortcut, times", "calm order: " .. table.concat(order, ", "))
end

-- Version 3: a walk inside a tile drawn along its stored shape (a road), backwards when walked the other way; a
-- step between two nodes of a tile with no walk listed is no walk (a hand link).
do
    local T = { ty = 20, tx = 20, nodes = {
        { 5, 5, 1, edges = { { 1, 100 } } },
        { 5, 58, 1, edges = { { 0, 100 }, { 2, 50 } } },
        { 58, 58, 1, edges = { { 1, 50 } } } },
        shapes = { { 0, 1, { { 20, 30 }, { 10, 45 } } } } }
    T.sub = function(sr, sc)
        if sr == 0 and sc == 0 then return 5 * 8 + 5, 1, { 1, 255, 255 } end
        if sr == 7 and sc == 7 then return 2 * 8 + 2, 1, { 255, 255, 1 } end
        return 255, 0, { 255, 255, 255 }
    end
    Nav.Load(1, blob({ T }, true))
    local sx, sy = at(20, 20, 4, 4)
    local gx, gy = at(20, 20, 59, 59)
    local p = Nav.PathNow(1, sx, sy, gx, gy)
    local function has(list, r, c, from)
        local wx, wy = at(20, 20, r, c)
        for i = from or 1, #list do
            if math.abs(list[i].x - wx) < 0.01 and math.abs(list[i].y - wy) < 0.01 then return i end
        end
    end
    local i1 = p and has(p, 20, 30)
    local i2 = i1 and has(p, 10, 45, i1)
    check(i1 and i2 and i2 == i1 + 1, "the walk's shape in order")
    local n1 = i2 and has(p, 5, 58, i2)
    check(n1 == i2 + 1 and has(p, 58, 58, n1) == n1 + 1, "no shape for the link step: straight to its end")
    local q = Nav.PathNow(1, gx, gy, sx, sy)
    local j1 = q and has(q, 10, 45)
    check(j1 and has(q, 20, 30, j1) == j1 + 1, "walked the other way: the shape backwards")
end

-- The header read over frames: a deadline stops it short (false, the graph still waiting), the next call goes on from
-- there, and the graph is the same as one read in a single call.
do
    clock = 1
    check(Nav.Load(2, blob({ A, B }), 0) == false, "the header read stops at the deadline")
    check(Nav.Has(2) and not Nav.Ready(2), "a graph being read is there, not ready")
    clock = 0
    local st = Nav.Load(2, nil, 0)
    check(st and st.tiles[10 * 64 + 10] and st.tiles[10 * 64 + 11], "the rest of the tiles are read")
    check(Nav.Ready(2) and Nav.Load(2) == st, "ready after the rest")
    local whole = Nav.Load(0)
    check(st.nodeAt == whole.nodeAt and st.edgeAt == whole.edgeAt and st.subAt == whole.subAt
        and st.shapeAt == whole.shapeAt, "the same offsets as in one call")
end

print(("Nav Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
