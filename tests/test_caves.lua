-- Unit tests for Caves.lua (caves and mines from Data/CavesData.lua) and how Walk.lua reaches a place inside one:
-- through its entrance, never over the hill above it.
-- Run with: lua.exe tests/test_caves.lua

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

local indoors = false
_G.IsIndoors = function() return indoors end
_G.GetTime = function() return 100 end
_G.IsMounted = function() return false end

-- A mine on continent 1: two rooms - one along x (1000..1100, 0..40), one turned 90 degrees (a corridor 1100 long
-- x 20 wide, centred at (1150, 100), running along y) - and two entrances: (990, 20) and (1150, 160).
local ns = {
    CavesData = {
        [1] = {
            { 990, -10, 1170, 170, 42, rects = { 1050, 20, 50, 20, 0, 1150, 100, 60, 10, math.pi / 2 },
                e = { 990, 20, 1150, 160 } },
        },
    },
    QT = {},
}

-- The fake walking graph: Costs and Path answer at once, as straight lines.
local paths = {}
ns.Nav = {
    Has = function(cont) return cont == 1 end,
    Costs = function(cont, x, y, targets, done)
        local out = {}
        for i, t in ipairs(targets) do out[i] = math.sqrt((t.x - x) ^ 2 + (t.y - y) ^ 2) end
        done(out)
    end,
    Path = function(cont, ax, ay, bx, by, done)
        paths[#paths + 1] = { ax = ax, ay = ay, bx = bx, by = by }
        done({ { x = ax, y = ay }, { x = bx, y = by } }, math.sqrt((bx - ax) ^ 2 + (by - ay) ^ 2))
    end,
}

assert(addonfile("Levelling/Caves.lua"))("QuestTrackerPro", ns)
assert(addonfile("Walk.lua"))("QuestTrackerPro", ns)
local Caves, Walk = ns.Caves, ns.Walk

-- Where places are.
check(Caves.At(1, 1050, 20) ~= nil, "a place in the first room is in the cave")
check(Caves.At(1, 1150, 140) ~= nil, "a place in the turned corridor is in the cave")
check(Caves.At(1, 1050, 140) == nil, "beside the corridor (inside the box, outside the rooms): not in the cave")
check(Caves.At(1, 1210, 100) == nil, "past the corridor's narrow side: not in the cave")
check(Caves.At(2, 1050, 20) == nil, "another continent: not in the cave")
check(Caves.At(1, 5000, 5000) == nil, "far away: nothing")
local cave = Caves.At(1, 1050, 20)
check(Caves.Entrance(cave, 900, 0).x == 990, "the entrance nearest the west")
check(Caves.Entrance(cave, 1150, 400).y == 160, "the entrance nearest the north end")

-- The player: on the hill above (outdoors, never went in) is not inside; through an entrance and on is.
Caves._reset()
cave = Caves.At(1, 1050, 20)
Caves.Track(1, 1050, 20)
check(Caves.PlayerIn(1, 1050, 20) == nil, "on the hill above the mine: not inside")
indoors = true
check(Caves.PlayerIn(1, 1050, 20) == cave, "the game says indoors: inside")
indoors = false
Caves.Track(1, 992, 20)    -- over the entrance, on the slope above it
Caves.Track(1, 1030, 20)   -- on the hill above the rooms
check(Caves.PlayerIn(1, 1030, 20) == nil, "passing over the mouth onto the hill: not inside")
indoors = true
Caves.Track(1, 1030, 20)   -- in the mine
indoors = false
Caves.Track(1, 1060, 20)   -- a hall flagged outdoors
check(Caves.PlayerIn(1, 1060, 20) == cave, "went in: inside, even where not flagged indoors")
Caves.Track(1, 900, 20)    -- out again
check(Caves.PlayerIn(1, 1050, 20) == nil, "left the mine: no longer inside")
-- Climbed out of the mine onto the hill above it (still over its rooms, flagged outdoors): inside only for a grace.
local clock = 100
_G.GetTime = function() return clock end
Caves._reset()
cave = Caves.At(1, 1050, 20)
indoors = true
Caves.Track(1, 1030, 20)
indoors = false
for _ = 1, 4 do clock = clock + 1; Caves.Track(1, 1060, 20) end
check(Caves.PlayerIn(1, 1060, 20) == cave, "outdoors for a few seconds (a hall): still inside")
for _ = 1, 8 do clock = clock + 1; Caves.Track(1, 1060, 20) end
check(Caves.PlayerIn(1, 1060, 20) == nil, "outdoors for a long while over the rooms: on the hill, not inside")
indoors = true
clock = clock + 1
Caves.Track(1, 1060, 20)
check(Caves.PlayerIn(1, 1060, 20) == cave, "indoors again: inside")
indoors = false
_G.GetTime = function() return 100 end
Caves._reset()
-- Forgotten once not ticked (the arrow off) for a while.
indoors = true
Caves.Track(1, 1030, 20)
indoors = false
_G.GetTime = function() return 200 end
check(Caves.PlayerIn(1, 1030, 20) == nil, "not ticked for a while: forgotten")
_G.GetTime = function() return 100 end

-- Walk.Path: to a place in the mine from outside - to the entrance, then in (the last point marked as in a cave).
Caves._reset()
local got
Walk.Path({ cont = 1, x = 500, y = 20 }, { cont = 1, x = 1060, y = 20 }, function(pts) got = pts end)
check(got and #got == 3, "outside to inside: the path, then the leg in: " .. tostring(got and #got))
check(got and got[2].x == 990 and got[2].y == 20, "the path ends at the entrance")
check(got and got[3].cave and got[3].x == 1060, "then the place inside, marked as in a cave")
check(paths[#paths].bx == 990, "the graph is asked for the walk to the entrance, not the hill above")
-- From the hill above the mine (not inside): the same way in, not a straight line down through the rock.
got = nil
Walk.Path({ cont = 1, x = 1100, y = 30 }, { cont = 1, x = 1060, y = 20 }, function(pts) got = pts end)
check(got and #got == 3 and got[2].x == 990, "from the hill above: down to the entrance, then in")
-- Inside, to another place in the same mine: the straight line.
indoors = true
got = nil
Walk.Path({ cont = 1, x = 1040, y = 20 }, { cont = 1, x = 1150, y = 130 }, function(pts) got = pts end)
check(got and #got == 2 and got.straight, "inside to inside: the straight line, marked as a guess")
-- Inside, to a place outside: out through the nearest entrance first.
got = nil
Walk.Path({ cont = 1, x = 1040, y = 20 }, { cont = 1, x = 400, y = 20 }, function(pts) got = pts end)
check(got and #got == 3 and got[1].x == 1040 and paths[#paths].ax == 990, "inside to outside: out through the entrance")
indoors = false

-- Travel costs: to a place in the mine = to its entrance + the walk in (times 1.25).
local row
Walk.From({ cont = 1, x = 500, y = 20 }, { { cont = 1, x = 1060, y = 20 } }, function(r) row = r end)
check(row and math.abs(row[1] - (490 + 70 * 1.25)) < 0.01, "the time into the mine: via its entrance " .. tostring(row and row[1]))

-- A mesa's top reached by lift (Thunder Bluff): open - the place alone says the player is on it; a cave under it
-- (the Pools of Vision) comes first; a place on top is reached through the nearest lift's bottom, plus the ride.
ns.CavesData[1][2] = { 3000, 0, 3200, 200, 1638, rects = { 3100, 100, 100, 100, 0 }, e = { 2980, 100, 3220, 100 },
    open = true, extra = 150, tops = { 3010, 100, 3190, 100 }, lift = "The lift" }
ns.CavesData[1][3] = { 3080, 80, 3120, 120, 1640, rects = { 3100, 100, 20, 20, 0 }, e = { 3150, 150 } }
Caves._reset()
indoors = false
local top = Caves.At(1, 3050, 50)
check(top and top.open, "a place on the mesa: its top")
check(Caves.At(1, 3100, 100) == top, "a place over the cave under the mesa: the mesa's top (no heights)")
indoors = true
Caves.Track(1, 3100, 100)
check(Caves.PlayerIn(1, 3100, 100) and not Caves.PlayerIn(1, 3100, 100).open, "the player indoors there: in the cave")
indoors = false
Caves._reset()
top = Caves.At(1, 3050, 50) -- (the data read anew: new tables)
check(Caves.PlayerIn(1, 3100, 100) == top, "the player outdoors there: on the mesa")
check(Caves.PlayerIn(1, 3050, 50) == top, "on the mesa (outdoors): on its top")
check(Caves.PlayerIn(1, 2900, 50) == nil, "beside it, below: not on it")
got = nil
Walk.Path({ cont = 1, x = 2800, y = 100 }, { cont = 1, x = 3050, y = 100 }, function(pts) got = pts end)
check(got and #got == 4 and got[2].x == 2980 and got[2].link == "The lift", "up the mesa: to the nearest lift's bottom, the ride a leg named for the lift")
check(got and got[3].x == 3010 and got[4].x == 3050, "then from the lift's top to the place")
check(Caves.At(1, 3005, 100) == nil, "at the foot of the lift: below, not on the mesa")
got = nil
Walk.Path({ cont = 1, x = 3050, y = 100 }, { cont = 1, x = 2800, y = 100 }, function(pts) got = pts end)
check(got and got[2].x == 3010 and got[2].link == "The lift" and got[3].x == 2980, "down: to the lift's top, the ride, then on")
row = nil
Walk.From({ cont = 1, x = 2800, y = 100 }, { { cont = 1, x = 3050, y = 100 } }, function(r) row = r end)
check(row and math.abs(row[1] - (180 + 150 + 40 * 1.25)) < 0.01, "the time up: the walk to the lift, the ride, the walk on top "
    .. tostring(row and row[1]))

-- On the mesa the mesh shapes the way (the bridges): between two places on top, and to and from a lift's top.
ns.Mesh = {
    Has = function() return true end,
    Path = function(_, x, y, tx, ty, done)
        done({ { x = x, y = y }, { x = (x + tx) / 2, y = y + 7 }, { x = tx, y = ty } })
    end,
}
got = nil
Walk.Path({ cont = 1, x = 3050, y = 50 }, { cont = 1, x = 3150, y = 150 }, function(pts) got = pts end)
check(got and #got == 3 and got[2].y == 57 and not got.straight, "across the mesa: the mesh's way, not a straight line")
got = nil
Walk.Path({ cont = 1, x = 2800, y = 100 }, { cont = 1, x = 3050, y = 100 }, function(pts) got = pts end)
-- (the walk to the lift's bottom is the mesh's too)
check(got and #got == 6 and got[3].link == "The lift" and got[4].x == 3010 and got[5].y == 107 and got[6].x == 3050
    and got[6].cave, "up the lift, then the mesh's way on top: " .. tostring(got and #got))
got = nil
Walk.Path({ cont = 1, x = 3050, y = 100 }, { cont = 1, x = 2800, y = 100 }, function(pts) got = pts end)
check(got and #got == 6 and got[2].y == 107 and got[3].x == 3010 and got[3].link == "The lift" and got[4].x == 2980,
    "the mesh's way to the lift's top, the ride, then on: " .. tostring(got and #got))
ns.Mesh = nil

-- Mesh picks the player's level when a place has several (no height from the client): outdoors the top, in a cave the
-- lowest.
ns.Mesh = nil
assert(addonfile("Mesh.lua"))("QuestTrackerPro", ns)
local t = { ch = { 10, 40, 41 } }
local up = ns.Mesh._test.prefer(t, { 1, 2, 3 }, nil, "up")
local down = ns.Mesh._test.prefer(t, { 1, 2, 3 }, nil, "down")
check(#up == 2 and up[1] == 2, "outdoors: the polygons on the top level")
check(#down == 1 and down[1] == 1, "in a cave: the lowest level")
check(#ns.Mesh._test.prefer(t, { 1, 2, 3 }, nil, nil) == 3, "no level known: all kept")
ns.Mesh = nil

print(("Cave Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
