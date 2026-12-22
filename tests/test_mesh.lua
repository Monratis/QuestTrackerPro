-- Unit tests for Mesh.lua: reading a tile's record, finding the polygon under a point, the search over polygons,
-- tiles side by side, hand-made links, the line pulled tight through the crossings.
-- Run with: lua.exe tests/test_mesh.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
if ROOT == "" then ROOT = "." end
local addonfile = dofile((ROOT ~= "" and ROOT or ".") .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
    end
end

local TILE = 1600 / 3
local UNIT = TILE / 1024
local clock, clockStep = 0, 0
_G.debugprofilestop = function()
    clock = clock + clockStep
    return clock
end
_G.geterrorhandler = function() return function(e) error(e) end end
_G.InCombatLockdown = function() return false end
local runner
_G.CreateFrame = function()
    local f = {}
    function f:SetScript(_, fn) runner = fn end
    return f
end

-- A record as tools/navmesh/pack.py writes it, "decoded" already: the stub gives the table back by its name.
local records = {}
_G.C_EncodingUtil = {
    DecodeBase64 = function(s) return s end,
    DecompressString = function(s) return s end,
    DeserializeCBOR = function(s) return records[s] end,
}
_G.Enum = { CompressionMethod = { Zlib = 1 } }

-- verts: { { ux, uz } } (units from the tile's corner), polys: { { vertex numbers from 1, water = true } }
local function record(name, verts, polys)
    local r = { {}, {}, {}, {}, {}, {}, {} }
    local lu, lv = 0, 0
    for i, v in ipairs(verts) do
        r[1][i], r[2][i], r[3][i] = v[1] - lu, v[2] - lv, 0
        lu, lv = v[1], v[2]
    end
    local high = 0
    for p, poly in ipairs(polys) do
        r[4][p] = #poly + (poly.water and 8 or 0)
        for k, i in ipairs(poly) do
            local at = i - 1
            r[5][#r[5] + 1] = high - at
            if at == high then high = high + 1 end
            local j = poly[k % #poly + 1]
            local other = 0
            for q, o in ipairs(polys) do
                if q ~= p then
                    for m, a in ipairs(o) do
                        if a == j and o[m % #o + 1] == i then other = q - p end
                    end
                end
            end
            r[6][#r[6] + 1] = other
        end
    end
    records[name] = r
    return name
end

-- (vertices have to be numbered in the order polygons first use them, as the packer does)
local function squares(list)
    local verts, number, polys = {}, {}, {}
    for _, s in ipairs(list) do
        local u0, v0, u1, v1 = s[1], s[2], s[3], s[4]
        local poly = { water = s.water }
        for _, c in ipairs({ { u0, v0 }, { u1, v0 }, { u1, v1 }, { u0, v1 } }) do
            local k = c[1] .. ":" .. c[2]
            if not number[k] then
                verts[#verts + 1] = c
                number[k] = #verts
            end
            poly[#poly + 1] = number[k]
        end
        polys[#polys + 1] = poly
    end
    return verts, polys
end

local ns = { Nav = { LINKS = {} } }
assert(addonfile("Mesh.lua"))("QuestTrackerPro", ns)
local Mesh = ns.Mesh

-- Tile row 31, column 31: its corner (smallest x and y) is the world's (0, 0).
local KEY = 31 * 64 + 31
local function world(uz, ux) return uz * UNIT, ux * UNIT end

local function load(set)
    Mesh._test.reset()
    _G.QuestTrackerPro_MeshData = { [0] = set }
end

local function length(pts)
    local n = 0
    for i = 2, #pts do
        if not pts[i - 1].link then
            n = n + math.sqrt((pts[i].x - pts[i - 1].x) ^ 2 + (pts[i].y - pts[i - 1].y) ^ 2)
        end
    end
    return n
end

-- An L of three squares (side 100 units): the way from one end to the other bends at the inner corner.
do
    local v, p = squares({ { 0, 0, 100, 100 }, { 100, 0, 200, 100 }, { 100, 100, 200, 200 } })
    load({ [KEY] = record("ell", v, p) })
    check(Mesh._test.keyOf(world(50, 50)) == KEY, "the tile of a point")
    local x, y = world(10, 10)
    local tx, ty = world(190, 190)
    local pts = Mesh.PathNow(0, x, y, tx, ty)
    check(pts, "a way through the L")
    -- (two crossings end at the inner corner, each kept off it a little: one or two points there)
    check(pts and (#pts == 3 or #pts == 4), "bends once: " .. tostring(pts and #pts))
    if pts and #pts > 2 then
        -- (the inner corner is (ux 100, uz 100), kept off by a little)
        local cx, cy = world(100, 100)
        check(math.abs(pts[2].x - cx) < 1.5 and math.abs(pts[2].y - cy) < 1.5, "bends at the inner corner")
    end
    -- the other way round bends at the same place
    local back = Mesh.PathNow(0, tx, ty, x, y)
    check(back and math.abs(length(back) - length(pts)) < 1.5, "as long both ways")
    -- in one polygon: straight
    local near = Mesh.PathNow(0, x, y, world(90, 90))
    check(near and #near == 2, "straight inside a polygon")
    check(Mesh.PathNow(0, x, y, world(900, 900)) == nil, "a goal off the mesh: no answer")
    local ox, oy = world(900, 900)
    check(Mesh.PathNow(0, ox, oy, tx, ty) == nil, "a start off the mesh: no answer")
end

-- Two islands: no way, and no line across the gap.
do
    local v, p = squares({ { 0, 0, 100, 100 }, { 300, 0, 400, 100 } })
    load({ [KEY] = record("islands", v, p) })
    local x, y = world(50, 50)
    check(Mesh.PathNow(0, x, y, world(50, 350)) == nil, "islands are not joined")
    -- ... unless a hand-made link joins them (a lift)
    local ax, ay = world(50, 90)
    local bx, by = world(50, 310)
    ns.Nav.LINKS = { [0] = { { "A lift", ax, ay, bx, by } } }
    load({ [KEY] = "islands" })
    local pts = Mesh.PathNow(0, x, y, world(50, 350))
    check(pts, "over the link")
    local named
    for i, q in ipairs(pts or {}) do
        if q.link == "A lift" then named = i end
    end
    check(named, "the point where one gets on carries the link's name")
    if named then
        check(math.abs(pts[named].x - ax) < 0.1 and math.abs(pts[named].y - ay) < 0.1, "one gets on at the link's end")
        check(math.abs(pts[named + 1].x - bx) < 0.1 and math.abs(pts[named + 1].y - by) < 0.1, "and off at the other")
    end
    ns.Nav.LINKS = {}
end

-- Water costs double: round it by land when that is shorter than twice the swim.
do
    local v, p = squares({ { 0, 0, 100, 100 }, { 100, 0, 200, 100, water = true }, { 200, 0, 300, 100 },
        { 0, 100, 100, 200 }, { 100, 100, 200, 200 }, { 200, 100, 300, 200 } })
    load({ [KEY] = record("water", v, p) })
    local x, y = world(90, 50)
    local pts = Mesh.PathNow(0, x, y, world(90, 250))
    check(pts and length(pts) > 200 * UNIT + 1, "goes round the water by land")
end

-- Two tiles side by side: the next column lies towards smaller world y; their open edges on the border join.
do
    local v1, p1 = squares({ { 0, 0, 100, 100 } })
    local v2, p2 = squares({ { 924, 0, 1024, 100 } })
    load({ [KEY] = record("east", v1, p1), [KEY + 1] = record("west", v2, p2) })
    local x, y = world(50, 50)
    local tx, ty = world(50, -50)
    check(Mesh._test.keyOf(tx, ty) == KEY + 1, "the next tile")
    local pts = Mesh.PathNow(0, x, y, tx, ty)
    check(pts and math.abs(length(pts) - 100 * UNIT) < 0.5, "straight across the tile border")
    local back = Mesh.PathNow(0, tx, ty, x, y)
    check(back, "and back")
end

-- Over frames: the answer comes later, the same one; a search no longer wanted answers nil.
do
    local v, p = squares({ { 0, 0, 100, 100 }, { 100, 0, 200, 100 }, { 100, 100, 200, 200 } })
    load({ [KEY] = record("ell2", v, p) })
    local x, y = world(10, 10)
    local tx, ty = world(190, 190)
    local got, answers, frames = nil, 0, 0
    clockStep = 1
    Mesh.Path(0, x, y, tx, ty, function(pts) got, answers = pts, answers + 1 end)
    check(answers == 0, "not at once")
    for _ = 1, 500 do
        if answers > 0 then break end
        runner()
        frames = frames + 1
    end
    check(answers == 1 and got and #got >= 3, "the same way, later")
    check(frames > 1, "spread over frames: " .. frames)
    Mesh.Path(0, x, y, tx, ty, function(pts) got, answers = pts, answers + 1 end, function() return false end)
    runner()
    check(answers == 2 and got == nil, "given up")
    clockStep = 0
end

-- A search that found no way is believed for a minute, not run again.
do
    local v, p = squares({ { 0, 0, 100, 100 }, { 300, 0, 400, 100 } })
    load({ [KEY] = record("islands2", v, p) })
    local x, y = world(50, 50)
    local tx, ty = world(50, 350)
    local answers = 0
    local function ask()
        Mesh.Path(0, x, y, tx, ty, function(pts)
            check(pts == nil, "no way")
            answers = answers + 1
        end)
        for _ = 1, 100 do
            if not runner then break end
            runner()
        end
    end
    ask()
    Mesh.last = nil
    ask()
    check(answers == 2 and Mesh.last == nil, "answered again without a search")
end

-- No data for the continent: nothing to say.
do
    Mesh._test.reset()
    _G.QuestTrackerPro_MeshData = nil
    _G.C_AddOns = { LoadAddOn = function() return false end }
    check(not Mesh.Has(0), "no data addon")
    check(not Mesh.Has(530), "not a continent of ours")
end

-- A tower's ramp (Orgrimmar flight master): levels stacked over one spot. A steep polygon's middle can lie further than
-- the tolerance from the player's height - the search must still start on the nearest level, never on all of them (it
-- would start on the top one and go through the wall).
do
    local t = { ch = { 10, 50, 90 } }
    local only = Mesh._test.prefer(t, { 1, 2, 3 }, 20, nil)
    check(#only == 1 and only[1] == 1, "stacked levels, none within 3 yd: the nearest one")
    local near = Mesh._test.prefer(t, { 1, 2, 3 }, 48, nil)
    check(#near == 1 and near[1] == 2, "stacked levels: the one at the height")
    check(#Mesh._test.prefer(t, { 1, 2, 3 }, nil, nil) == 3, "no height known: all levels")
    local wide = Mesh._test.prefer(t, { 1, 2, 3 }, 30, nil, 25)
    check(#wide == 2, "a wider tolerance after the player has moved: the levels it reaches")
end

-- A floor ending just short of the spot, with a roof right over it: both are offered.
do
    local verts, polys = squares({ { 0, 0, 100, 100 }, { 101, 0, 200, 100 } })
    load({ [KEY] = record("eaves", verts, polys) })
    local x, y = world(50, 101 - 0.5 / UNIT)
    local under = Mesh._locate(0, x, y, 12, function() end)
    check(under and #under == 2, "within a yard beside counts as under: " .. tostring(under and #under))
    x, y = world(50, 50)
    under = Mesh._locate(0, x, y, 12, function() end)
    check(under and #under == 1, "further off it does not")
end

print(string.format("Mesh Tests finished: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
