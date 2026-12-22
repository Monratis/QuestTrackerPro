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

-- Frames: scripts and hooks kept, dots and dashes remembered with their points.
local allDots, allLines = {}, {}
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
        function l:SetVertexColor(_, _, _, a) self.alpha = a end
        function l:SetStartPoint(_, _, x, y) self.x1, self.y1 = x, y end
        function l:SetEndPoint(_, _, x, y) self.x2, self.y2 = x, y end
        function l:Show() self.shown = true end
        function l:Hide() self.shown = false end
        allLines[#allLines + 1] = l
        return l
    end
    function f:CreateTexture()
        local d = { shown = false }
        function d:SetPoint(_, _, _, x, y) self.x1, self.y1 = x, y end
        function d:Show() self.shown = true end
        function d:Hide() self.shown = false end
        allDots[#allDots + 1] = d
        return setmetatable(d, { __index = function() return function() end end })
    end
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
    MapGround = function() return 0 end,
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

-- The walk's dots as placed (the ring is at the goal, among them), west first.
local function shown()
    local out = {}
    for _, d in ipairs(allDots) do if d.shown and d.x1 then out[#out + 1] = d end end
    table.sort(out, function(p, q) return p.x1 < q.x1 end)
    return out
end
local function near(d, x, y)
    return d ~= nil and math.abs(d.x1 - x) < 15 and math.abs(-d.y1 - y) < 15
end

-- Blizzard's zone map: dots from the map's middle eastward (to the right), on the canvas.
ns.Trail.Refresh()
local dots = shown()
check(#dots > 6, "dots on Blizzard's map: " .. #dots)
local inside = true
for _, d in ipairs(dots) do
    if d.x1 < 0 or d.x1 > W or -d.y1 < 0 or -d.y1 > H then inside = false end
end
check(inside, "all on the canvas")
check(near(dots[1], W * 0.5, H * 0.5), "starting at the player")
check(near(dots[#dots], W * 0.7, H * 0.5), "ending at the goal, to the east")
local line
for _, l in ipairs(allLines) do if l.shown then line = l break end end
check(line and line.alpha == 0.5 and math.abs(line.x1 - W * 0.5) < 15 and math.abs(line.x2 - W * 0.7) < 15,
    "a half-see-through line under the dots, from the player to the goal")

-- A way only guessed (a straight line): the goal's ring, no dots.
path.straight = true
ns.Trail.Refresh()
check(#shown() == 1, "a guessed way is not drawn: " .. #shown())
path.straight = nil

-- OpenMap's stitched map: placed by its projection, above its art.
stitched = true
cbs.OpenMap_StitchedChanged(true)
-- the player at (3000-y)/4000 = 0.25 -> 0.45 across, (5000-x)/4000 = 0.25 -> 0.55 down
check(near(shown()[1], W * 0.45, H * 0.55), "OpenMap: starting at the player by its projection")

-- Its view zooms: drawn again in the new place.
_G.OpenMapAPI.view = 2
cbs.OpenMap_ViewChanged(0.5, 0.5, 2)
check(near(shown()[1], W * 0.7, H * 0.8), "OpenMap: drawn again when its view moves: " .. tostring(shown()[1].x1))

-- Back to Blizzard's map: as before.
stitched = false
_G.OpenMapAPI.view = 1
cbs.OpenMap_StitchedChanged(false)
check(near(shown()[1], W * 0.5, H * 0.5), "back on Blizzard's map")

-- The minimap takes the scale the probe found: "outdoors" stands even when IsIndoors() says otherwise.
local mini = newFrame()
function mini:IsVisible() return true end
function mini:GetZoom() return 0 end
function mini:GetWidth() return 140 end
_G.Minimap = mini
_G.GetCVar = function() return "0" end
_G.IsIndoors = function() return true end
local probed = false
ns.MapLayer = { minimapIndoors = function() return probed end }
path[2].y = player.wy - 100 -- 100 yd east: the goal's ring is on the minimap
local function ringAt(x)
    for _, d in ipairs(allDots) do
        if d.shown and d.x1 and math.abs(d.x1 - x) < 0.5 and math.abs(d.y1) < 0.5 then return true end
    end
    return false
end
ns.Trail.Refresh()
check(ringAt(100 * 70 / 233), "minimap: outdoor scale as probed")
probed = true
ns.Trail.Refresh()
check(ringAt(100 * 70 / 150), "minimap: indoor scale as probed")

print(("Trail Map Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
