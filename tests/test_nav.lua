-- Unit tests for Nav.lua: the walking graph's binary format, joining points through their subcell, Dijkstra over the
-- nodes, the straight-line fallbacks and the search spread over frames.
-- Run with: lua.exe tests/test_nav.lua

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
assert(loadfile(ROOT .. "/Nav.lua"))("QuestTrackerPro", ns)
local Nav = ns.Nav
local TILE = 1600 / 3

-- The blob, as tools/navgen/build.py writes it.
local function u8(v) return string.char(v) end
local function u16(v) return string.char(v % 256, math.floor(v / 256) % 256) end
local function u32(v) return u16(v % 65536) .. u16(math.floor(v / 65536)) end
-- tiles: { { ty, tx, nodes = { { r, c, comp, edges = { { to, yards } } } }, sub = function(sr, sc) -> anchor, area,
-- costs (per node of the tile, units of 8 yards), comp (the connected area of the continent, default 1) } }
local function blob(tiles)
    local head, tileB, nodeB, edgeB, subB = {}, {}, {}, {}, {}
    local first, nedges, subLen = 0, 0, 0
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
    head = "QTPN" .. u8(2) .. u8(0) .. u16(#tiles) .. u16(#all) .. u32(nedges)
    return head .. table.concat(tileB) .. table.concat(nodeB) .. table.concat(edgeB) .. table.concat(subB)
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

-- An island (another connected area): no walk joins it, the straight-line guess.
local ix, iy = at(10, 11, 4, 60)
out = Nav.CostsNow(0, ax, ay, { { x = ix, y = iy } })
straight = math.sqrt((ax - ix) ^ 2 + (ay - iy) ^ 2)
check(math.abs(out[1] - straight * 1.3) < 0.5, "another connected area: straight * 1.3")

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

print(("Nav Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
