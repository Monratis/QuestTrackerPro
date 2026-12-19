-- Unit tests for the open-world auto share (Tracker/AutoShare.lua).
-- Run with: lua.exe tests/test_zone_share.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
if ROOT == "" then ROOT = "." end
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
    end
end

local now, combat, visible = 100, false, { party1 = true, party2 = true }
local units = {
    player = { guid = "p0", name = "Me", level = 20 },
    party1 = { guid = "p1", name = "Ann", level = 20 },
    party2 = { guid = "p2", name = "Low", level = 5 },
}
local onQuest = { party1 = {}, party2 = {} }
local pushed, said, frames, tick = {}, {}, {}, nil

_G.GetTime = function() return now end
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
_G.IsInGroup = function() return true end
_G.IsInRaid = function() return false end
local size, inside = 3, false
_G.GetNumGroupMembers = function() return size end
_G.IsInInstance = function() return inside, inside and "party" or "none" end
_G.GetInstanceInfo = function() return "Dungeon", "party", 1, "", 5, 0, false, 33 end
_G.InCombatLockdown = function() return combat end
_G.UnitExists = function(u) return units[u] ~= nil end
_G.UnitGUID = function(u) return units[u] and units[u].guid end
_G.UnitName = function(u) return units[u] and units[u].name end
_G.UnitLevel = function(u) return units[u] and units[u].level end
_G.UnitRace = function() return "Human", "Human", 1 end
_G.UnitClass = function() return "Mage", "MAGE", 8 end
_G.UnitIsVisible = function(u) return visible[u] end
_G.UnitIsConnected = function() return true end
_G.UnitIsDeadOrGhost = function() return false end
_G.UnitIsPlayer = function() return true end
_G.GetQuestID = function() return 3 end
_G.QuestLogPushQuest = function(index) pushed[#pushed + 1] = index end
_G.C_QuestLog = {
    IsUnitOnQuest = function(u, id) return onQuest[u][id] == true end,
    IsPushableQuest = function() return true end,
    GetLogIndexForQuestID = function(id) return id end,
    IsComplete = function() return false end,
    SetSelectedQuest = function() end,
    GetSelectedQuest = function() return 0 end,
}
local timers = {}
_G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end, NewTicker = function(_, fn) tick = fn end }
_G.CreateFrame = function()
    local f = { RegisterEvent = function() end }
    function f:SetScript(_, fn) self.handler = fn end
    frames[#frames + 1] = f
    return f
end
local function fire(event, ...)
    for _, f in ipairs(frames) do
        if f.handler then f.handler(f, event, ...) end
    end
end

local settings = { autoShareZone = true }
local log = { { id = 1, info = { title = "One" } }, { id = 2, info = { title = "Two" } } }
local S = {
    C = { onTaxi = function() return false end },
    logQuestHere = function() return true end,
    readHere = function() end,
    readLog = function() return log end,
    settings = function() return settings end,
    QDB = { Quest = {}, Enum = {} },
    field = function(_, id, key) if key == "requiredLevel" then return 10 end end,
    here = {},
    journal = function() end,
    areaName = function() return "Dungeon" end,
    finisherAreas = function() return {} end,
}
local ns = {
    L = { QT_SHARED_WITH = "%s|%s", QT_SHARED_DUNGEON = "%s|%s" },
    TrackerShare = S,
    say = function(line) said[#said + 1] = line end,
}
assert(addonfile("AutoShare.lua"))("QuestTrackerPro", ns)
S.C.setupAutoShare()

tick()
check(#pushed == 1 and pushed[1] == 1, "the first quest is shared")
check(said[1] == "Ann|One", "only the member whose level allows it is named")
now = now + 4
tick()
check(#pushed == 1, "the next one waits for an answer")
onQuest.party1[1] = true
now = now + 4
tick()
check(#pushed == 1, "no second pop-up within the gap")
now = now + 90
tick()
check(#pushed == 2 and pushed[2] == 2, "taken: the next quest follows")
now = now + 90
tick()
check(#pushed == 2, "never offered twice (declined)")

-- Just taken from an NPC: waits a moment.
_G.UnitIsPlayer = function() return false end
log[#log + 1] = { id = 4, info = { title = "Four" } }
fire("QUEST_ACCEPTED", 4)
tick()
check(#pushed == 2, "a fresh quest waits")
now = now + 100
tick()
check(#pushed == 2, "a member who let one pass is left alone")
now = now + 600
combat = true
tick()
check(#pushed == 2, "nothing in combat")
combat = false
visible.party1 = false
tick()
check(#pushed == 2, "nobody next to us: nothing")
visible.party1 = true
now = now + 90
tick()
check(#pushed == 3 and pushed[3] == 4, "then it is shared")

-- Received from the party: not passed back to those standing here.
_G.UnitIsPlayer = function() return true end
log[#log + 1] = { id = 3, info = { title = "Three" } }
fire("QUEST_DETAIL")
fire("QUEST_ACCEPTED", 3)
now = now + 30
tick()
check(#pushed == 3, "a shared quest is not shared back")

settings.autoShareZone = false
log[#log + 1] = { id = 5, info = { title = "Five" } }
tick()
check(#pushed == 3, "off: nothing")

-- A big party: the zone's quests are not handed out.
settings.autoShareZone = true
size = 4
now = now + 30
tick()
check(#pushed == 3, "4 players: no zone share")

-- Dungeon: a small party gets the whole log on entering; a big one only what is picked up inside.
local function run()
    while timers[1] do table.remove(timers, 1)() end
end
settings.autoShareZone, settings.autoShareDungeon = false, true
inside = true
pushed = {}
fire("PLAYER_ENTERING_WORLD", false, false)
run()
check(#pushed == 0, "4 players: the log is not dumped on entering")
log[#log + 1] = { id = 6, info = { title = "Six" } }
fire("QUEST_ACCEPTED", 6)
run()
check(#pushed == 1 and pushed[1] == 6, "4 players: a quest picked up inside is shared")
size, pushed = 3, {}
fire("PLAYER_ENTERING_WORLD", false, false)
run()
check(#pushed == #log - 1, "3 players: the rest of the log is shared on entering")
for _, e in ipairs(log) do onQuest.party1[e.id], onQuest.party2[e.id] = true, true end
pushed, inside = {}, false
fire("PLAYER_ENTERING_WORLD", false, false)
inside = true
fire("PLAYER_ENTERING_WORLD", false, false)
run()
check(#pushed == 0, "quests everyone already has are not offered")

print(("Zone Share Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
