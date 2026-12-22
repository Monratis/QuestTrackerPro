-- Arrow.lua: the player's newest click decides where the arrow goes - over an older waypoint, and from the world
-- map's quest list too (the game itself only opens the description there).
local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
_G.math.atan2 = math.atan2 or math.atan

-- A frame that takes any call: getters give numbers, the rest another such object.
local frames = {}
local function mock()
    local o = { scripts = {}, shown = false }
    function o:SetScript(name, fn) self.scripts[name] = fn end
    function o:HookScript(name, fn) self.scripts["hook" .. name] = fn end
    function o:Show() self.shown = true end
    function o:Hide() self.shown = false end
    function o:IsShown() return self.shown end
    for _, name in ipairs({ "GetWidth", "GetHeight", "GetStringHeight", "GetStringWidth", "GetAlpha", "GetScale",
        "GetEffectiveScale", "GetFrameLevel", "GetLeft", "GetTop", "GetRight", "GetBottom" }) do
        o[name] = function() return 1 end
    end
    for _, name in ipairs({ "IsPlaying", "IsMouseOver" }) do o[name] = function() return false end end
    return setmetatable(o, { __index = function(_, k)
        if type(k) == "string" and k:match("^%u") then return function() return mock() end end
    end })
end
_G.UIParent = mock()
_G.CreateFrame = function()
    local f = mock()
    frames[#frames + 1] = f
    return f
end
_G.C_Timer = { After = function() end, NewTicker = function() return { Cancel = function() end } end }
local now = 100
_G.GetTime = function() return now end
local shift = false
_G.IsShiftKeyDown = function() return shift end
local hooks = {}
_G.hooksecurefunc = function(name, fn) hooks[name] = fn end
_G.QuestLogQuests_Update = function() end
local row = mock()
row.questID = 7
_G.QuestScrollFrame = { titleFramePool = { EnumerateActive = function()
    local given
    return function()
        if not given then given = true return row end
    end
end } }
local tracked, inLog = 0, { [5] = true, [7] = true }
_G.C_SuperTrack = {
    GetSuperTrackedQuestID = function() return tracked end,
    SetSuperTrackedQuestID = function(q) tracked = q end,
}
_G.C_QuestLog = { GetTitleForQuestID = function(id) return "Q" .. id end, IsComplete = function() return false end }

local said = {}
local db = { quests = {} }
local ns = { L = setmetatable({}, { __index = function(_, k) return k end }), InitDB = function() return db end,
    say = function(msg) said[#said + 1] = msg end }
ns.L.ARROW_PICKED, ns.L.ARROW_NO_PLACE = "%s (your pick)", "no place for %s"
_G.QuestTrackerProDB = db
ns.QT = { onQuest = function(q) return inLog[q] end, toWorld = function(_, x, y) return 0, x, y end,
    playerPos = function() return { cont = 0, x = 0, y = 0 } end, settings = function() return db.quests end }
local places = { [5] = true, [7] = true }
local wanted
local function stop(q, key) return { key = key, map = 1, x = q, y = q, kind = "obj", quests = { q }, label = "L" } end
ns.Route = {
    Next = function() return stop(5, "route") end,
    Find = function() return nil end,
    StopFor = function(q) return places[q] and stop(q, "stop" .. q) or nil end,
    Want = function(q) wanted = q end,
}
assert(dofile("tests/files.lua")(".")("Arrow.lua"))("QuestTrackerPro", ns)
local A = ns.Arrow
local events
for _, f in ipairs(frames) do
    if f.scripts.OnEvent then events = f.scripts.OnEvent end
end
assert(events, "the arrow's event frame")
events(nil, "PLAYER_LOGIN")

local function title()
    local t = A.State()
    return t and t.title or "nothing"
end

A.Set(1, 50, 50, "Trainer")
check(title() == "Trainer", "a waypoint leads: " .. title())
A.Choose(7)
check(title():find("your pick", 1, true) and A.State().key == "stop7", "a click replaces the older waypoint: " .. title())
check(tracked == 7 and wanted == 7, "the game's chosen quest and the planner follow the click")

A.Set(1, 50, 50, "Trainer")
check(title() == "Trainer", "a waypoint set after the pick comes first: " .. title())
A.Choose(7)
check(A.State().key == "stop7", "the same quest clicked again counts, though the game already had it chosen")

-- The world map's list: only a real left click on a row.
A.Set(1, 50, 50, "Trainer")
shift = true
row.scripts.hookOnClick(row, "LeftButton")
check(title() == "Trainer", "shift-click on the map's list is not a pick")
shift = false
row.scripts.hookOnClick(row, "RightButton")
check(title() == "Trainer", "right-click on the map's list is not a pick")
row.scripts.hookOnClick(row, "LeftButton")
check(A.State().key == "stop7", "a click on the map's list leads there: " .. title())
A.Set(1, 50, 50, "Trainer")
hooks.QuestLogQuests_Update()
check(title() == "Trainer", "the list drawn again is no click")

-- A pick made in the game (a map mark) takes an older waypoint away; the game's own choice does not.
now = 200
tracked = 5
events(nil, "SUPER_TRACKING_CHANGED")
check(A.State().key == "stop5", "a new pick in the game beats the waypoint: " .. title())
A.Set(1, 50, 50, "Trainer")
events(nil, "QUEST_ACCEPTED", 7)
tracked = 7
events(nil, "SUPER_TRACKING_CHANGED")
check(title() == "Trainer", "chosen by the game on accepting a quest: the waypoint stays")

places[5] = false
A.Set(1, 50, 50, "Trainer")
check(not A.Choose(5) and said[#said] == "no place for Q5", "nowhere to lead: said, not silent")
check(title() == "Trainer", "and the waypoint stays: " .. title())
check(not A.Choose(99), "a quest not in the log is no pick")

-- Clicking the picked quest again lets it go: back to the route.
places[5] = true
now = 300
A.Choose(7)
A.Choose(7)
check(A.State().key == "stop7", "clicked again to read it: the pick stays: " .. title())
A.Choose(7, true)
check(A.State().key == "route" and tracked == 0 and wanted == nil, "a second click on the pick: the route again: " .. title())
-- The same for a step clicked in the panel.
ns.Route.Find = function(_, key) return key == "stop7" and stop(7, "stop7") or nil end
A.Pin("stop7")
check(A.State().key == "stop7", "a panel step leads: " .. title())
A.Pin("stop7")
check(A.State().key == "stop7", "clicked again to read it: stays: " .. title())
A.Pin("stop7", true)
check(A.State().key == "route", "clicked again: the route: " .. title())
-- The game's chosen quest is left alone by the arrow's own steps, unless the setting asks for it.
tracked = 0
A.Skip("route")
now = 350
ns.Route.Next = function() return stop(7, "next") end
A.Follow(true)
check(A.State().key == "next" and tracked == 0, "a new step sets no tracked quest")
db.quests.arrowTracks = true
ns.Route.Next = function() return stop(5, "next5") end
A.Follow(true)
check(tracked == 5, "with the setting on it does")
db.quests.arrowTracks = false
-- The game's own choice on a new quest is no pick: the arrow stays on its way.
now = 400
events(nil, "QUEST_ACCEPTED", 7)
tracked = 7
events(nil, "SUPER_TRACKING_CHANGED")
check(A.State().key == "next5", "a quest the game chose by itself is not jumped to: " .. title())

-- The pick deselected or untracked in the game is let go.
now = 500
A.Choose(7)
check(A.State().key == "stop7", "picked again: " .. title())
tracked = 0
events(nil, "SUPER_TRACKING_CHANGED")
check(A.State().key == "next5" and wanted == nil, "deselected in the game: the route again: " .. title())
A.Choose(7)
A.Release(7)
check(A.State().key == "next5" and wanted == nil and tracked == 0, "untracked: let go: " .. title())
-- Another step clicked in the panel: the old pick is no longer kept by the planner.
A.Choose(7)
A.Pin("stop7")
check(wanted == nil, "a panel step clears what the planner was told to keep")
-- A real pick right after a quest was taken is not swallowed, only the taken quest's own.
now = 600
events(nil, "QUEST_ACCEPTED", 5)
tracked = 7
events(nil, "SUPER_TRACKING_CHANGED")
check(A.State().key == "stop7", "a click right after accepting another quest counts: " .. title())
-- At the level cap the pick is the player's, and it can be let go.
_G.UnitLevel = function() return 60 end
A.Choose(7)
A.Choose(7, true)
check(A.State() == nil, "level cap: let go, nothing to guide to: " .. title())

print(("Arrow Pick Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
