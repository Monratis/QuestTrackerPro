-- Unit tests for the QuestieDB quest data corrections for WoW Forever (ns.FixQuestField).
-- Run with: lua.exe tests/test_quest_fixes.lua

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

local function frame()
    return setmetatable({}, { __index = function() return function() end end })
end
_G.CreateFrame = function() return frame() end
_G.GetLocale = function() return "enUS" end
_G.UIParent = frame()

local ns = {}
for _, file in ipairs({ "Locales.lua", "Core.lua" }) do
    assert(addonfile(file))("QuestTrackerPro", ns)
end

-- Three Kings of Flame: QuestieDB still lists the Cinder of Cynders (21989); Forever asks for the Ash of Asharell.
local db = { { { 9999 } }, nil, { { 21987 }, { 21988 }, { 21989, "x" }, { 22014 } } }
local fixed = ns.FixQuestField(8961, "objectives", db)
check(fixed[3][3][1] == 279415, "Cinder of Cynders swapped for the Ash of Asharell")
check(fixed[3][3][2] == "x", "rest of the item entry kept")
check(fixed[3][1][1] == 21987 and fixed[3][2][1] == 21988 and fixed[3][4][1] == 22014, "other items kept")
check(fixed[1] == db[1], "creature objectives kept")
check(db[3][3][1] == 21989, "QuestieDB's own table not changed")
check(ns.FixQuestField(8961, "objectives", db) == fixed, "fixed table reused")
check(ns.FixQuestField(8961, "name", "Three Kings of Flame") == "Three Kings of Flame", "other fields untouched")
check(ns.FixQuestField(1, "objectives", db) == db, "other quests untouched")
check(ns.FixQuestField(8961, "objectives", nil) == nil, "missing data stays missing")
local text = ns.FixQuestField(8961, "objectivesText", { "Gather the Ember of Emberseer and the Cinder of Cynders." })
check(text[1] == "Gather the Ember of Emberseer and the Ash of Asharell.", "objective text names the Ash of Asharell")

-- Anthion's Parting Words, Alliance warlock (84185): missing from QuestieDB, filled from the Alliance mage (84181)
-- and the Horde warlock (84193) quests.
local QUESTS = {
    [84181] = { name = "Anthion's Parting Words", finishedBy = { { 230319 } }, requiredClasses = 128,
        objectives = { [3] = { { 16682 }, { 16687 }, { 16689 } } } },
    [84193] = { name = "Anthion's Parting Words", finishedBy = { { 230317 } }, requiredClasses = 256,
        objectives = { [3] = { { 16704 }, { 16699 }, { 16701 } } } },
}
ns.LibQuestieDB = { Quest = { Get = function(id, key)
    if not QUESTS[id] then error("unknown quest " .. id) end
    return QUESTS[id][key]
end } }
check(ns.FixQuestField(84185, "name", nil) == "Anthion's Parting Words", "84185 has a name")
check(ns.FixQuestField(84185, "finishedBy", nil)[1][1] == 230319, "84185 is turned in to Deliana")
check(ns.FixQuestField(84185, "requiredClasses", nil) == 256, "84185 is the warlock quest")
check(ns.FixQuestField(84185, "objectives", nil)[3][1][1] == 16704, "84185 asks for the Dreadmist pieces")
check(ns.FixQuestField(84185, "objectivesText", nil)[1]:find("Dreadmist", 1, true), "84185 text names Dreadmist")
check(ns.FixQuestField(84185, "preQuestSingle", nil) == nil, "84185 missing fields stay missing")
local listed = false
for _, id in ipairs(ns.ExtraQuestIDs) do listed = listed or id == 84185 end
check(listed, "84185 is in the quest list")

-- Magister's Mantle: QuestieDB has no drop for it; Ras Frostwhisper drops it.
check(ns.FixItemField(16689, "npcDrops", nil)[1] == 10508, "Magister's Mantle drops from Ras Frostwhisper")
check(ns.FixItemField(16689, "npcDrops", {})[1] == 10508, "an empty drop list is filled too")
local own = { 1234 }
check(ns.FixItemField(16689, "npcDrops", own) == own, "QuestieDB data, when there, is kept")
check(ns.FixItemField(16689, "name", "Magister's Mantle") == "Magister's Mantle", "other item fields untouched")
check(ns.FixItemField(1, "npcDrops", nil) == nil, "other items untouched")

-- Trial of the Sea Lion: each faction only its own lockbox (the database lists both factions' on the item).
local realFaction = _G.UnitFactionGroup
_G.UnitFactionGroup = function() return "Alliance" end
check(ns.FixItemField(15882, "objectDrops", { 177790, 177844 })[1] == 177790, "Alliance: the Westfall lockbox")
check(#ns.FixItemField(15883, "objectDrops", { 177792, 177794 }) == 1, "Alliance: one lockbox, not both")
_G.UnitFactionGroup = function() return "Horde" end
check(ns.FixItemField(15883, "objectDrops", { 177792, 177794 })[1] == 177794, "Horde: the Barrens lockbox")
_G.UnitFactionGroup = realFaction

-- Dungeon Map (EasyTank) is off by default for a new character.
_G.QuestTrackerProDB = nil
ns.db = nil
check(ns.InitDB().quests.easyTank == false, "Dungeon Map is off by default")
_G.QuestTrackerProDB = { quests = { easyTank = true, easyTankDefaultOn = true } }
ns.db = nil
check(ns.InitDB().quests.easyTank == false, "Dungeon Map is switched off once for an existing character")
_G.QuestTrackerProDB.quests.easyTank = true
ns.db = nil
check(ns.InitDB().quests.easyTank == true, "Dungeon Map switched on again stays on")

-- Quest givers Wowhead lists and the database lacks: used only while the database names nobody.
check(ns.FixQuestField(98913, "startedBy", nil)[1][1] == 263569, "giver filled in when missing")
check(ns.FixQuestField(98913, "finishedBy", {})[1][1] == 263569, "turn-in filled in for an empty table")
check(ns.FixQuestField(96351, "finishedBy", nil)[1][1] == 264797, "other NPC for the turn-in")
local own = { { 123 } }
check(ns.FixQuestField(98913, "startedBy", own) == own, "the database's own giver stays")
check(ns.FixQuestField(5, "startedBy", nil) == nil, "other quests untouched")
print(("Quest Fix Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
