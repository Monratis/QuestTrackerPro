-- "Use <item> at <zone>" for an objective made by using an item at a place (The Sacred Flame: fill the phial).
local src = io.open("Tracker/LogQuests.lua"):read("a"):gsub("\r\n", "\n")
local from = assert(src:find("-- A place where an item has to be used", 1, true))
local to = assert(src:find("function C.stepHint", 1, true))
local owned, finished = 0, false
local C = { PLACES = {} }
local env = setmetatable({
    C = C, ns = { PlacesData = { [1195] = { [1] = { 1440, "60.2,72.9", 5867 } } } },
    L = { QT_USE_AT = "Use %s at %s (%s)" }, getCount = function() return owned end,
    itemLabel = function() return "Etched Phial" end,
    C_QuestLog = { GetQuestObjectives = function() return { { finished = finished } } end },
    C_Map = { GetMapInfo = function() return { name = "Ashenvale" } end },
}, { __index = _G })
assert(load(src:sub(from, to - 1), "useHint", "t", env))()
assert(C.useHint(1195) == nil, "no phial yet: the step before says where to get it")
owned = 1
assert(C.useHint(1195) == "Use Etched Phial at Ashenvale (60.2, 72.9)", C.useHint(1195))
finished = true
assert(C.useHint(1195) == nil, "objective done")
finished = false
assert(C.useHint(5) == nil, "a quest without a place")
print("Use Hint Tests finished: 4 passed, 0 failed")
