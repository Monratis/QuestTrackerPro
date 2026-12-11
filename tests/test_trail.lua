-- Unit tests for Trail.lua: the dots along the way ahead (spacing, kept in place as the player walks, links skipped).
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
local along = ns.Trail._alongWay

-- A straight way east 100 yd: player at its start, a dot every 10 yd.
local path = { { x = 0, y = 0 }, { x = 100, y = 0 } }
local pts = {}
along(path, 2, 0, 0, 10, 1e9, function(x, y) pts[#pts + 1] = { x, y } end)
check(#pts == 10, "a dot every 10 yd: " .. #pts)
check(math.abs(pts[2][1] - pts[1][1] - 10) < 1e-6, "10 yd apart")

-- Walking 3 yd on: the dots ahead stay where they were.
local moved = {}
along(path, 2, 3, 0, 10, 1e9, function(x, y) moved[#moved + 1] = { x, y } end)
local same = true
for i = 1, #moved do
    local found = false
    for _, p in ipairs(pts) do if math.abs(p[1] - moved[i][1]) < 1e-6 then found = true end end
    if not found then same = false end
end
check(same, "dots keep their place as the player walks")

-- A limit: only the yards asked for.
local n = 0
along(path, 2, 0, 0, 10, 35, function() n = n + 1 end)
check(n == 4, "only up to the limit (0, 10, 20, 30 yd): " .. n)

-- A link (a lift) from point 2 to 3: no dots on that leg.
local linked = { { x = 0, y = 0 }, { x = 20, y = 0, link = true }, { x = 20, y = 500 }, { x = 40, y = 500 } }
local onLink = false
along(linked, 2, 0, 0, 5, 1e9, function(x, y) if y > 10 and y < 490 then onLink = true end end)
check(not onLink, "no dots along a link")

print(("Trail Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
