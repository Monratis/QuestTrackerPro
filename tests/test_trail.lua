-- Unit tests for Trail.lua: the dots of the way ahead and their clipping to the minimap.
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
local inCircle, inSquare = ns.Trail._inCircle, ns.Trail._inSquare

-- Dots every 30 yd, counted back from the way's end to the player.
local beads = ns.Trail._beads
local path = { { x = 0, y = 0 }, { x = 50, y = 0 }, { x = 100, y = 0 } }
local function at(px, p)
    local got = {}
    beads(p or path, 2, px, 0, 30, function(x) got[#got + 1] = ("%.1f"):format(x) end) -- same text on every Lua
    return table.concat(got, ",")
end
check(at(0) == "100.0,70.0,40.0,10.0", "from the end, across the corner: " .. at(0))
check(at(20) == "100.0,70.0,40.0", "the player walks on: the dots stay where they were: " .. at(20))

-- A link (a lift) from point 2 to 3: no dots along it.
local linked = { { x = 0, y = 0 }, { x = 20, y = 0, link = true }, { x = 520, y = 0 }, { x = 540, y = 0 } }
local n = 0
beads(linked, 2, 0, 0, 10, function(x) if x > 20 and x < 520 then n = n + 1 end end)
check(n == 0, "no dots along the lift: " .. n)

-- Clipping to the minimap: a segment crossing a circle / square of radius 10.
local t0, t1 = inCircle(-20, 0, 20, 0, 10)
check(t0 and math.abs(t0 - 0.25) < 1e-6 and math.abs(t1 - 0.75) < 1e-6, "circle: the middle half")
check(inCircle(-20, 30, 20, 30, 10) == nil, "circle: passes by")
t0, t1 = inSquare(0, 0, 40, 0, 10)
check(t0 == 0 and math.abs(t1 - 0.25) < 1e-6, "square: from inside out")
check(inSquare(-20, 15, 20, 15, 10) == nil, "square: passes by")

print(("Trail Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
