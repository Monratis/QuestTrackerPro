-- The quest marker goes on every mob the rare spotter alerts about: a rare, and also a mob with only a few spawns.
local ROOT = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]tests[/\\][^/\\]*$")) or "."
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, label)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. label) end
end

local ticker, login, alerts = nil, nil, 0
local options = {}
_G.GetTime = function() return 1000 end
_G.CreateFrame = function()
    return { RegisterEvent = function() end, UnregisterAllEvents = function() end,
        SetScript = function(_, _, fn) login = fn end }
end
_G.C_Timer = { NewTicker = function(_, fn) ticker = fn end }
_G.C_QuestLog = {
    GetNumQuestLogEntries = function() return 1 end,
    GetInfo = function() return { questID = 10, level = 20, title = "Hunt" } end,
    IsComplete = function() return false end,
}
_G.UnitIsDead = function() return false end
_G.UnitCanAttack = function() return true end
_G.UnitGUID = function(unit) return "Creature-0-0-0-0-100-" .. unit end
_G.DEFAULT_CHAT_FRAME = { AddMessage = function() end }

-- NPC 100: a mob with one spawn (not a rare); 200: a rare the quest needs; 300: an ordinary mob.
local C = {
    onTaxi = function() return false end,
    lookTargets = function() return { { kind = "npc", id = 100 }, { kind = "npc", id = 200 }, { kind = "npc", id = 300 } } end,
    isNotable = function(id) return id ~= 300 end,
    lookOpen = function() return true end,
    friendlyOnly = function() return false end,
    spotGlow = function() end,
}
local ns = {
    L = setmetatable({}, { __index = function(_, k) return k end }),
    TrackerShare = {
        C = C, QDB = { Npc = {} },
        field = function(_, id, name) if name == "rank" then return id == 200 and 4 or 1 end end,
        known = function(v) return v end,
        nearbyNpcs = function() return { { id = 100, name = "Scarce", unit = "target" } } end,
        difficultyRGB = function() return 1, 1, 1 end,
        settings = function() return options end,
        showAlert = function() alerts = alerts + 1 end,
        showDetails = function() end,
    },
}
assert(addonfile("RareSpotter.lua"))("QuestTrackerPro", ns)
login({ UnregisterAllEvents = function() end })
ticker()

check(alerts == 1, "a mob with few spawns is alerted about")
check(ns.QT_RareWanted(100), "and it gets the quest marker")
check(ns.QT_RareWanted(200), "a rare a quest needs gets the marker")
check(not ns.QT_RareWanted(300), "an ordinary mob gets none")
options.rareAlert = false
check(not ns.QT_RareWanted(100), "no marker with the rare alert off")

print(("Rare Marker Tests finished: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
