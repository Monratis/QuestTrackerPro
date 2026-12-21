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
local questLevels = {}
local S = {
    C = { onTaxi = function() return false end },
    logQuestHere = function() return not _G.QTP_NOT_HERE end,
    readHere = function() end,
    readLog = function() return log end,
    settings = function() return settings end,
    QDB = { Quest = {}, Enum = {} },
    field = function(_, id, key)
        if key == "requiredLevel" then return 10 end
        if key == "questLevel" then return questLevels[id] end
    end,
    here = {},
    playerPos = function() return {} end,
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
local far = {}
S.C.questDistance = function(id) return far[id] or 50 end
local doingId
S.C.doing = function() return doingId end
S.C.setupAutoShare()
far[1], far[2] = 900, 900
tick()
check(#pushed == 0, "nothing to do nearby: nothing is shared")
far[1], far[2] = 150, 150
tick()
check(#pushed == 0, "nothing counted up and nothing within 100 yd: no quest is being done")
far[1], far[2] = 60, 80
local squared = 31 * 31
_G.UnitDistanceSquared = function() return squared, true end
tick()
check(#pushed == 0, "a member 31 yd away is too far")
squared = 30 * 30

tick()
check(#pushed == 1 and pushed[1] == 1, "the closest quest, the one being done, is shared at once")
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
check(#pushed == 1, "and only that one")
doingId = 2
tick()
check(#pushed == 2 and pushed[2] == 2, "working on another now: that one is shared")
now = now + 90
tick()
check(#pushed == 2, "never offered twice (declined)")

-- Just taken from an NPC: waits a moment.
_G.UnitIsPlayer = function() return false end
log[#log + 1] = { id = 4, info = { title = "Four" } }
doingId = 4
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

doingId, _G.UnitDistanceSquared = nil, nil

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

-- Dungeon: the party size does not matter there.
local function run()
    while timers[1] do table.remove(timers, 1)() end
end
settings.autoShareZone, settings.autoShareDungeon = false, true
inside, size, pushed = true, 5, {}
fire("PLAYER_ENTERING_WORLD", false, false)
run()
check(#pushed == #log, "5 players: the dungeon quests are shared on entering")

-- Grey quest check: never auto-shared in open world or dungeon when grey for a party member who lacks it.
_G.UnitQuestTrivialLevelRange = function(u)
    if u == "party1" then return 7 end
    if u == "party2" then return 5 end
    return 10
end
-- Open world: party1 is lvl 20 (range 7 -> <= 12 grey), quest 6 is lvl 12.
settings.autoShareZone, settings.autoShareDungeon = true, false
inside, size, pushed = false, 3, {}
log = { { id = 6, info = { title = "GreySix" } } }
questLevels[6] = 12
onQuest.party1[6], onQuest.party2[6] = false, false
now = now + 700
tick()
check(#pushed == 0, "open world: grey quest for party1 is never shared")
-- Open world: quest 7 is lvl 14 (not grey for party1 lvl 20), but party2 is lvl 30 (range 5 -> grey).
units.party2.level = 30
log = { { id = 7, info = { title = "MixedSeven" } } }
questLevels[7] = 14
onQuest.party1[7], onQuest.party2[7] = false, false
now = now + 700
tick()
check(#pushed == 0, "open world: grey quest for party2 is never shared even if party1 could use it")
-- Dungeon: skips quest grey for a party member who lacks it.
settings.autoShareZone, settings.autoShareDungeon = false, true
inside, size, pushed = true, 3, {}
log = { { id = 8, info = { title = "DungeonGrey" } }, { id = 9, info = { title = "DungeonGood" } } }
questLevels[8], questLevels[9] = 12, 20
onQuest.party1[8], onQuest.party1[9] = false, false
onQuest.party2[8], onQuest.party2[9] = true, false
units.party2.level = 20
fire("PLAYER_ENTERING_WORLD", false, false)
run()
check(#pushed == 1 and pushed[1] == 9, "dungeon: skips grey quest, shares appropriate one")

-- Regression #1: anyGrey must NOT mark a member who already has the quest as finished in ns.Together.
do
    local calls = {}
    ns.Together = { Finished = function(id, name, on) calls[#calls + 1] = { id = id, name = name, on = on } return false end }
    settings.autoShareZone, settings.autoShareDungeon = true, false
    inside, size, pushed = false, 3, {}
    log = { { id = 10, info = { title = "HeldTen", level = 12 } } }
    questLevels[10] = nil -- also tests info.level fallback
    units.party1.level, units.party2.level = 20, 20
    onQuest.party1[10], onQuest.party2[10] = true, false
    now = now + 700
    tick()
    local badCall = false
    for _, c in ipairs(calls) do
        if c.name == "Ann" and c.on == false then badCall = true end
    end
    check(not badCall, "anyGrey never calls Together.Finished(false) for a member who already has the quest")
    check(#pushed == 0, "info.level fallback recognizes grey quest for party2")
    ns.Together = nil
end

-- Regression #2: secret values from UnitQuestTrivialLevelRange / UnitLevel never error.
do
    local secret = setmetatable({}, { __name = "secret" })
    _G.issecretvalue = function(v) return v == secret end
    _G.UnitQuestTrivialLevelRange = function() return secret end
    settings.autoShareZone, settings.autoShareDungeon = true, false
    inside, size, pushed = false, 3, {}
    log = { { id = 11, info = { title = "SecretEleven" } } }
    questLevels[11] = 11 -- 20 - 11 = 9 > fallback 8
    onQuest.party1[11], onQuest.party2[11] = false, false
    now = now + 700
    local ok, err = pcall(tick)
    check(ok, "secret trivial range does not error: " .. tostring(err))
    check(#pushed == 0, "secret range falls back cleanly and blocks grey quest")
    _G.issecretvalue = nil
    _G.UnitQuestTrivialLevelRange = function(u)
        if u == "party1" then return 7 end
        if u == "party2" then return 5 end
        return 10
    end
end

-- Regression #8: dungeon greyForParty ignores a non-visible high-level member outside the dungeon.
do
    settings.autoShareZone, settings.autoShareDungeon = false, true
    inside, size, pushed = true, 3, {}
    log = { { id = 12, info = { title = "DungeonVis" } } }
    questLevels[12] = 12
    units.party1.level, units.party2.level = 20, 30
    onQuest.party1[12], onQuest.party2[12] = false, false
    visible.party1, visible.party2 = true, false
    units.party1.level = 18 -- 18 - 12 = 6 <= 7 (not grey for party1)
    fire("PLAYER_ENTERING_WORLD", false, false)
    run()
    check(#pushed == 1 and pushed[1] == 12, "dungeon: non-visible high-level member does not block share")
    visible.party2 = true
end

-- Zone rule: the quest must belong to the zone we stand in, and the member must be in that zone too.
do
    settings.autoShareZone, settings.autoShareDungeon = true, false
    units.party1.level, units.party2.level = 20, 20
    visible.party1, visible.party2 = true, false
    _G.UnitDistanceSquared = function() return 100, true end
    log = { { id = 20, info = { title = "Twenty" } } }
    questLevels[20] = 20
    onQuest.party1[20] = false
    doingId = 20
    local maps = { player = 1, party1 = 1 }
    _G.C_Map = { GetBestMapForUnit = function(u) return maps[u] end }
    inside, size, pushed = false, 3, {}
    _G.QTP_NOT_HERE = true
    now = now + 700
    tick()
    check(#pushed == 0, "a quest of another zone is not shared")
    _G.QTP_NOT_HERE = nil
    maps.party1 = 2
    now = now + 700
    tick()
    check(#pushed == 0, "a member in another zone gets nothing")
    maps.party1 = 1
    now = now + 700
    tick()
    check(#pushed == 1 and pushed[1] == 20, "same zone, quest of this zone: shared")
    -- Counted up lately, but its objectives are now far away: not being done any more.
    pushed = {}
    far[20] = 400
    now = now + 700
    tick()
    check(#pushed == 0, "the active quest is not shared once we have left its objectives far behind")
    far[20] = nil
    -- The game cannot measure the distance: not treated as close.
    pushed = {}
    _G.UnitDistanceSquared = function() return 0, false end
    _G.UnitInRange = function() return false, false end
    now = now + 700
    tick()
    check(#pushed == 0, "distance unknown: nothing is shared")
    _G.UnitInRange = nil
    _G.C_Map, _G.UnitDistanceSquared, doingId = nil, nil, nil
end

print(("Zone Share Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
