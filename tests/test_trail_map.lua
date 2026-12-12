-- Unit tests for Trail.lua on the world map: the way on Blizzard's zone map and on OpenMap's stitched map
-- (placed through OpenMapAPI.CanvasFromWorldPos, above its art, drawn again when its view moves).
-- Run with: lua.exe tests/test_trail_map.lua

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

-- Frames: scripts and hooks kept, lines remembered with their points.
local allLines = {}
local function newFrame()
    local f = { scripts = {}, hooks = {}, level = 2, shown = true }
    function f:SetScript(k, fn) self.scripts[k] = fn end
    function f:HookScript(k, fn) self.hooks[k] = fn end
    function f:RegisterEvent() end
    function f:SetAllPoints() end
    function f:SetFrameLevel(l) self.level = l end
    function f:GetFrameLevel() return self.level end
    function f:CreateLine()
        local l = { shown = false }
        function l:SetTexture() end
        function l:SetThickness() end
        function l:SetDrawLayer() end
        function l:SetVertexColor() end
        function l:SetStartPoint(_, _, x, y) self.x1, self.y1 = x, y end
        function l:SetEndPoint(_, _, x, y) self.x2, self.y2 = x, y end
        function l:Show() self.shown = true end
        function l:Hide() self.shown = false end
        allLines[#allLines + 1] = l
        return l
    end
    function f:CreateTexture() return setmetatable({}, { __index = function() return function() end end }) end
    return setmetatable(f, { __index = function() return function() end end })
end
_G.CreateFrame = function() return newFrame() end
_G.hooksecurefunc = function() end
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
_G.IsInInstance = function() return false end
_G.UnitOnTaxi = function() return false end
_G.UIParent = { GetEffectiveScale = function() return 1 end }

local W, H = 1000, 700
local canvas = newFrame()
function canvas:GetWidth() return W end
function canvas:GetHeight() return H end
function canvas:GetEffectiveScale() return 1 end
local mapFrame = newFrame()
function mapFrame:IsShown() return true end
function mapFrame:GetMapID() return 1412 end
function mapFrame:GetCanvas() return canvas end
mapFrame.GetCanvas = function() return canvas end
_G.WorldMapFrame = mapFrame

-- World yards on map 1412 (percent): x north (down the map: less), y west (across the map: less).
local function toWorld(_, x, y) return 1, 5000 - y * 20, 3000 - x * 20 end
local player = { cont = 1, wx = 5000 - 50 * 20, wy = 3000 - 50 * 20 } -- the map's middle
local path = { { x = player.wx, y = player.wy }, { x = player.wx, y = player.wy - 400 } } -- 400 yd east
local stitched = false
local cbs = {}
_G.OpenMapAPI = {
    IsStitched = function() return stitched end,
    -- (a view of its own: the same point lands elsewhere than on Blizzard's map)
    CanvasFromWorldPos = function(cont, x, y)
        if cont ~= 1 then return nil end
        local v = _G.OpenMapAPI.view
        return 0.2 + (3000 - y) / 4000 * v, 0.3 + (5000 - x) / 4000 * v
    end,
    view = 1,
    GetView = function() return 0.5, 0.5, _G.OpenMapAPI.view end,
    ArtTopLevel = function() return 40 end,
    RegisterCallback = function(_, ev, fn) cbs[ev] = fn end,
}

local ns = {
    QT = {
        settings = function() return {} end,
        toWorld = toWorld,
        playerPos = function() return player end,
    },
    Arrow = {
        Path = function() return path, 2, { key = "k", x = path[2].x, y = path[2].y, cont = 1 }, nil, 1 end,
    },
}
-- The file's last frame made at load is its PLAYER_LOGIN events frame.
local lastMade
_G.CreateFrame = function()
    local f = newFrame()
    lastMade = f
    return f
end
assert(addonfile("Trail.lua"))("QuestTrackerPro", ns)
lastMade.scripts.OnEvent(lastMade, "PLAYER_LOGIN")

local function shownLines()
    local out = {}
    for _, l in ipairs(allLines) do if l.shown then out[#out + 1] = l end end
    return out
end

-- Blizzard's zone map: dashes from the map's middle eastward (to the right), on the canvas.
ns.Trail.Refresh()
local lines = shownLines()
check(#lines >= 2, "a line on Blizzard's map, with its underlay: " .. #lines)
local inside, east = true, true
for _, l in ipairs(lines) do
    if l.x1 < 0 or l.x1 > W or -l.y1 < 0 or -l.y1 > H then inside = false end
    if l.x2 < l.x1 - 0.01 then east = false end
end
check(inside, "all on the canvas")
check(east, "heading east (to the right)")
check(lines[1] and math.abs(lines[1].x1 - W * 0.5) < 15 and math.abs(-lines[1].y1 - H * 0.5) < 15,
    "starting at the player")

-- OpenMap's stitched map: placed by its projection, above its art.
stitched = true
cbs.OpenMap_StitchedChanged(true)
lines = shownLines()
-- (zoomed out further than the zone map: fewer, longer-spaced dashes)
check(#lines >= 2, "a line on OpenMap's map: " .. #lines)
local first = lines[1]
-- the player at (3000-y)/4000 = 0.25 -> 0.45 across, (5000-x)/4000 = 0.25 -> 0.55 down
check(first and math.abs(first.x1 - W * 0.45) < 15 and math.abs(-first.y1 - H * 0.55) < 15,
    "OpenMap: starting at the player by its projection")
check(lastMade and canvas and true, "loaded")

-- Its view zooms: drawn again in the new place.
_G.OpenMapAPI.view = 2
cbs.OpenMap_ViewChanged(0.5, 0.5, 2)
lines = shownLines()
first = lines[1]
check(first and math.abs(first.x1 - W * 0.7) < 15, "OpenMap: drawn again when its view moves: " .. tostring(first and first.x1))

-- Back to Blizzard's map: as before.
stitched = false
_G.OpenMapAPI.view = 1
cbs.OpenMap_StitchedChanged(false)
lines = shownLines()
check(lines[1] and math.abs(lines[1].x1 - W * 0.5) < 15, "back on Blizzard's map")

print(("Trail Map Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
