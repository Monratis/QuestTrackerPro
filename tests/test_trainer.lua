-- The trainer page's data (Trainer/TrainerSpells.lua): the groups, what is known, prices read at the trainer,
-- ignored spells and the lines of the page (Trainer/TrainerPage.lua).
local ROOT = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]tests[/\\][^/\\]*$")) or "."
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, label)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. label) end
end

local level, known, timers, handler, services, filters = 4, {}, {}, nil, {}, {}
CreateFrame = function()
    return { RegisterEvent = function() end, SetScript = function(_, _, fn) handler = fn end }
end
C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
local function run()
    while #timers > 0 do table.remove(timers, 1)() end
end
UnitClass = function() return "Warrior", "WARRIOR" end
UnitRace = function() return "Orc", "Orc", 2 end
UnitFactionGroup = function() return "Horde" end
UnitLevel = function() return level end
IsPlayerSpell = function(id) return known[id] or false end
GetMoney = function() return 0 end
C_Spell = {
    GetSpellName = function(id) return "Spell" .. id end,
    GetSpellSubtext = function() return "" end,
    GetSpellTexture = function() return 1 end,
}
GetTrainerServiceInfo = function(i) local s = services[i] return s.name, "", s.kind end
GetNumTrainerServices = function() return #services end
GetTrainerServiceLevelReq = function(i) return services[i].level end
GetTrainerServiceCost = function(i) return services[i].cost end
GetTrainerServiceIcon = function() return 1 end
GetTrainerServiceTypeFilter = function(f) return filters[f] ~= false end
SetTrainerServiceTypeFilter = function(f, v) filters[f] = v == 1 end
IsTradeskillTrainer = function() return false end

local said = {}
local db = { quests = { trainerList = true, trainerAnnounce = true } }
local ns = { L = setmetatable({}, { __index = function(_, k)
    if k == "TR_LEVEL_UP" then return "%d:%d:%s" end
    return k
end }), InitDB = function() return db end, say = function(m) said[#said + 1] = m end,
    FormatMoney = function(c) return c .. "c" end }
assert(addonfile("TrainerData.lua"))("QuestTrackerPro", ns)
assert(addonfile("TrainerSpells.lua"))("QuestTrackerPro", ns)
assert(addonfile("TrainerPage.lua"))("QuestTrackerPro", ns)
local T, P = ns.Trainer, ns.TrainerPage

for class, data in pairs(ns.TrainerData) do
    local t = data()
    check(#t.spells > 50 and t.chains and t.quests, class .. " has its data")
end

local function find(id, filter)
    for _, group in ipairs(T.Groups(filter or "")) do
        for _, entry in ipairs(group.entries) do
            if entry.id == id then return entry, group.key end
        end
    end
end

-- Battle Shout 6673 (level 1), Charge 100 and Rend 772 (4), Thunder Clap 6343 (6), Hamstring 1715 (8),
-- Heroic Strike 284 (8, after 78), Rend rank 2 6546 (10, after 772), Shield Bash 72 (12).
known[6673], known[78] = true, true
handler(nil, "SPELLS_CHANGED")
check(select(2, find(6673)) == "known", "a learned spell is known")
check(select(2, find(100)) == "available", "a spell of the player's level is available")
check(select(2, find(6343)) == "soon", "two levels ahead is soon")
check(select(2, find(1715)) == "later", "further is later")
level = 10
handler(nil, "SPELLS_CHANGED")
check(select(2, find(6546)) == "missing", "a previous rank not learned yet")
check(find(6546).price == 700 and find(6546).source == "data", "the data's price before a trainer visit")
check(select(2, find(71)) == "other", "a class quest's spell is not the trainer's")
check(find(71).source == "quest", "and says so")

-- A higher rank of a chain covers the lower ones.
known[6546] = true
handler(nil, "SPELLS_CHANGED")
check(select(2, find(772)) == "known", "rank 1 counts as known with rank 2 learned")
known[6546] = nil
handler(nil, "SPELLS_CHANGED")

-- Ignoring
T.ToggleIgnore(find(100))
check(select(2, find(100)) == "ignored", "an ignored spell has its own group")
T.ToggleIgnore(find(100))
check(select(2, find(100)) == "available", "and comes back")

-- Lines: a heading per group, the known ones folded, a search opens everything it finds.
local lines = P.Lines("", {})
local heads, shut = 0, nil
for _, line in ipairs(lines) do
    if line.head then heads = heads + 1 if line.key == "trainer:known" then shut = line.folded end end
end
check(heads >= 3 and shut == true, "headings, known folded to begin with")
check(P.Lines("", { ["trainer:known"] = false })[1] ~= nil, "unfolding is kept")
local found = P.Lines("spell6673", {})
check(#found == 2 and found[2].spell.id == 6673, "a search shows its matches even in a folded group")
check(#P.Lines("nothing at all", {}) == 0, "no matches, no lines")

-- The trainer: its prices win, the filters are put back, a second visit adds to the first.
filters.used = false
services = {
    { name = "Spell100", cost = 90, level = 4, kind = "available" },
    { name = "Spell772", cost = 90, level = 4, kind = "used" },
    { name = "Spell6343", cost = 95, level = 6, kind = "available" },
    { name = "New Thing", cost = 50, level = 6, kind = "available" },
}
handler(nil, "TRAINER_SHOW")
run()
check(filters.used == false, "a filter that was off is off again")
check(find(100).price == 90 and find(100).source == "trainer", "the trainer's price wins")
check(select(2, find(772)) == "known", "used at the trainer is known")
local added
for _, group in ipairs(T.Groups("new thing")) do added = group.entries[1] end
check(added and added.price == 50, "a spell the data lacks is added")
handler(nil, "TRAINER_CLOSED")
services = { { name = "Spell1715", cost = 180, level = 8, kind = "available" },
    { name = "Spell100", cost = 80, level = 4, kind = "available" },
    { name = "Spell6343", cost = 95, level = 6, kind = "available" } }
handler(nil, "TRAINER_SHOW")
run()
check(find(100).price == 80 and find(1715).price == 180, "newer prices replace, the others stay")
check(find(772).price == 90, "what an earlier visit listed is kept")

-- A trainer of something else is left alone.
handler(nil, "TRAINER_CLOSED")
services = { { name = "Cooking", cost = 1, level = 1, kind = "available" } }
handler(nil, "TRAINER_SHOW")
run()
check(find(100).price == 80, "another trainer changes nothing")

-- Level up
said = {}
level = 11
handler(nil, "PLAYER_LEVEL_UP", 12)
run()
check(#said == 2 and said[1]:match("^12:"), "the new level's spells are listed")
said = {}
db.quests.trainerAnnounce = false
handler(nil, "PLAYER_LEVEL_UP", 14)
run()
check(#said == 0, "unless switched off")

-- Shift click: the link goes into a chat line the player opened; the addon never opens one (the game then blocks
-- the player's own messages: ADDON_ACTION_BLOCKED, SendChatMessage)
local lineOpen, linkedText, opened = false, nil, 0
local shiftBefore, spellLinkBefore = _G.IsShiftKeyDown, _G.C_Spell.GetSpellLink
_G.IsShiftKeyDown = function() return true end
_G.C_Spell.GetSpellLink = function(id) return "link" .. id end
local function open() opened = opened + 1 end
_G.ChatFrame_OpenChat = open
_G.ChatFrameUtil = { OpenChat = open, InsertLink = function(link)
    if lineOpen then linkedText = link end
    return lineOpen
end }
check(P.Click(find(100), "LeftButton") == false and linkedText == nil and opened == 0, "no chat line open: nothing is opened")
lineOpen = true
P.Click(find(100), "LeftButton")
check(linkedText == "link100" and opened == 0, "the link goes into the open chat line")
_G.IsShiftKeyDown, _G.C_Spell.GetSpellLink, _G.ChatFrameUtil, _G.ChatFrame_OpenChat = shiftBefore, spellLinkBefore, nil, nil

print(("Trainer Tests finished: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
