-- OpenMap's controller view draws a canvas of its own over the world map (Blizzard's is see-through under it): the
-- marks have to go on that one, and back on the map's when it closes.
local ns = { QT = { settings = function() return {} end } }
assert(loadfile("Core/Helpers.lua"))("QuestTrackerPro", ns)

local function frame(level)
    local f = { level = level, shown = true, scripts = {} }
    local noop = function() end
    f.GetWidth = function() return 1000 end
    f.GetHeight = function() return 800 end
    f.GetEffectiveScale = function() return 1 end
    f.GetFrameLevel = function(self) return self.level end
    f.SetFrameLevel = function(self, v) self.level = v end
    f.SetParent = function(self, p) self.parent = p end
    f.IsShown = function(self) return self.shown end
    f.Show = function(self) self.shown = true end
    f.Hide = function(self) self.shown = false end
    f.SetScript = function(self, name, fn) self.scripts[name] = fn end
    f.GetLeft, f.GetTop = noop, noop
    f.GetCenter = function() return 100, 100 end
    f.IsVisible = f.IsShown
    f.GetScript = function(self, name) return self.scripts[name] end
    f.ClearAllPoints, f.SetPoint, f.SetSize, f.HookScript, f.RegisterEvent = noop, noop, noop, noop, noop
    return f
end

local canvas, pad = frame(3), frame(20)
local artTop = 86
local showing, stitched = false, false
local callbacks = {}
_G.WorldMapFrame = frame(1)
WorldMapFrame.GetCanvas = function() return canvas end
WorldMapFrame.GetMapID = function() return 1411 end
_G.OpenMapAPI = {
    IsStitched = function() return stitched end,
    GetPadMap = function() if showing then return pad, 947, 0.5, 0.5, 4 end end,
    WorldFromMap = function(_, x, y) return x / 2, y / 2 end,
    MapFromWorld = function(_, u, v) return u, v end,
    ArtTopLevel = function() return artTop end,
    RegisterCallback = function(_, event, fn) callbacks[event] = fn end,
}
local keeper, hover
_G.CreateFrame = function(_, _, parent)
    local f = frame(0)
    -- (the first frame on the map watches the pad's cursor, the next one the view and the marks' size)
    if parent == WorldMapFrame then
        if hover then keeper = f else hover = f end
    end
    return f
end
_G.UIParent = frame(0)
_G.C_Timer = { After = function(_, fn) fn() end }
_G.InCombatLockdown = function() return false end
ns.MapGround = function() return 2000 end

assert(loadfile("Quests/MapLayer.lua"))("QuestTrackerPro", ns)

local failed = 0
local function check(ok, what)
    if not ok then failed = failed + 1; print("FAIL: " .. what) end
end

local mark
local entered = 0
local cursorAt = 100
_G.SoftCursor = {
    IsShown = function() return true end,
    GetRect = function() return cursorAt - 5, cursorAt - 5, 10, 10 end,
    GetEffectiveScale = function() return 1 end,
}
local redraw = ns.MapLayer.world({
    on = function() return true end,
    gen = function() return 1 end,
    byMap = function() return { [1411] = { { map = 1411, x = 50, y = 50 } } } end,
    make = function(parent)
        mark = frame(0)
        mark.parent = parent
        mark.scripts.OnEnter = function() entered = entered + 1 end
        mark.scripts.OnLeave = function() entered = entered - 1 end
        return mark
    end,
    set = function() end,
})

redraw()
check(mark and mark.parent == canvas and mark.shown, "usual map: the mark is on the map's canvas")
showing = true
keeper.scripts.OnUpdate(keeper, 0.1)
check(mark.parent == pad and mark.shown, "controller view: the mark moves to OpenMap's canvas")
check(mark.level > 86 and mark.level < 200, "controller view: just over its art, under its cursor")
hover.scripts.OnUpdate(hover, 0.1)
check(entered == 1, "pad cursor on the mark: it is entered")
cursorAt = 500
hover.scripts.OnUpdate(hover, 0.1)
check(entered == 0, "pad cursor gone from it: it is left")
showing = false
keeper.scripts.OnUpdate(keeper, 0.1)
check(mark.parent == canvas and mark.level > 2000, "view closed: back on the map's canvas")

-- OpenMap_Showing callback is registered
check(type(callbacks.OpenMap_Showing) == "function", "OpenMap_Showing callback is registered")

-- Solo turn-in "?" mark shows even in a small zone (city) on OpenMap stitched map
stitched = true
local soloMark
local soloCount = 0
_G.OpenMapAPI.WorldFromMap = function(from, x, y)
    if from == 1453 then return 0.5 + x * 0.05, 0.5 + y * 0.05 end -- tiny city zone (< MIN_ZONE)
    return x, y
end
local redrawSolo = ns.MapLayer.world({
    on = function() return true end,
    gen = function() return 2 end,
    byMap = function() return { [1453] = { { map = 1453, x = 50, y = 50, solo = true } } } end,
    make = function(parent)
        soloCount = soloCount + 1
        soloMark = frame(0)
        soloMark.parent = parent
        return soloMark
    end,
    set = function() end,
})
redrawSolo()
check(soloMark and soloMark.shown and soloMark.level > 86, "solo turn-in '?' shows in tiny city zone on OpenMap")

-- Retry runs when ArtTopLevel() was nil on first open and then becomes ready
artTop = nil
local retryCount = 0
local origAfter = C_Timer.After
_G.C_Timer.After = function(delay, fn)
    if retryCount < 1 then
        retryCount = retryCount + 1
        artTop = 120
        fn()
    end
end
redrawSolo()
_G.C_Timer.After = origAfter
check(soloMark.level > 120, "mark lifts above OpenMap art once ArtTopLevel becomes ready")

print(("Pad Map Tests finished: %d failed"):format(failed))
if failed > 0 then os.exit(1) end
