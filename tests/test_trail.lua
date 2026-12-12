-- Unit tests for Trail.lua: the legs of the way ahead and their clipping to the minimap.
-- Run with: lua.exe tests/test_trail.lua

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

-- Just enough of the game for the file to load.
local function stub()
    return setmetatable({}, { __index = function() return function() return stub() end end })
end
_G.CreateFrame = function() return stub() end
_G.hooksecurefunc = function() end
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
local ns = { QT = { settings = function() return {} end } }
assert(addonfile("Trail.lua"))("QuestTrackerPro", ns)
local legs, inCircle, inSquare = ns.Trail._legs, ns.Trail._inCircle, ns.Trail._inSquare

-- From the player to the point aimed at, then on to the end.
local path = { { x = 0, y = 0 }, { x = 50, y = 0 }, { x = 100, y = 0 } }
local got = {}
legs(path, 2, 10, 5, 1e9, function(ax, ay, bx, by) got[#got + 1] = { ax, ay, bx, by } end)
check(#got == 2, "two legs ahead: " .. #got)
check(got[1] and got[1][1] == 10 and got[1][2] == 5 and got[1][3] == 50, "the first from the player")
check(got[2] and got[2][1] == 50 and got[2][3] == 100, "then on")

-- A limit: no further than asked.
local n = 0
legs(path, 2, 0, 0, 20, function() n = n + 1 end)
check(n == 1, "stops after the limit: " .. n)

-- A link (a lift) from point 2 to 3: told as such.
local linked = { { x = 0, y = 0 }, { x = 20, y = 0, link = true }, { x = 20, y = 500 }, { x = 40, y = 500 } }
local links = {}
legs(linked, 2, 0, 0, 1e9, function(_, _, _, _, link) links[#links + 1] = link end)
check(links[1] == false and links[2] == true and links[3] == false, "the lift's leg is a link")

-- Clipping to the minimap: a segment crossing a circle / square of radius 10.
local t0, t1 = inCircle(-20, 0, 20, 0, 10)
check(t0 and math.abs(t0 - 0.25) < 1e-6 and math.abs(t1 - 0.75) < 1e-6, "circle: the middle half")
check(inCircle(-20, 30, 20, 30, 10) == nil, "circle: passes by")
t0, t1 = inSquare(0, 0, 40, 0, 10)
check(t0 == 0 and math.abs(t1 - 0.25) < 1e-6, "square: from inside out")
check(inSquare(-20, 15, 20, 15, 10) == nil, "square: passes by")

print(("Trail Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
