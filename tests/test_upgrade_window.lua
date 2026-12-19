-- The upgrade window: which quest rewards are within reach (Tracker/QuestGear.lua) and what is picked per slot
-- (Auction/Finder.lua A.Picks).
local ROOT = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]tests[/\\][^/\\]*$")) or "."
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, label)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. label) end
end

-- Quests within reach. 1: takeable; 2: after 1; 3: after 2; 4: level too high; 5: done; 6: in the log;
-- 7: other faction; 8: after a quest nobody can take.
local quests = {
    [1] = {},
    [2] = { preQuestSingle = { 1 } },
    [3] = { preQuestGroup = { 2 } },
    [4] = { requiredLevel = 40 },
    [5] = {},
    [6] = {},
    [7] = {},
    [8] = { preQuestSingle = { 9 } },
    [9] = { requiredLevel = 50 },
    [10] = { preQuestSingle = { 1 }, blocked = true }, -- after 1, but closed to this character for another reason
}
local completed, inLog = { [5] = true }, { [6] = true }
local function done(id) return completed[id] or false end
local C = { indexState = "ready", ownSide = function(id) return id ~= 7 end }
local zone = { rewardsOf = { [1] = { 100 }, [2] = { 200 }, [3] = { 300, 100 }, [4] = { 400 }, [5] = { 500 },
    [6] = { 100 }, [7] = { 700 }, [8] = { 800 }, [10] = { 1000 } } }
zone.dungeons = { [1581] = { "The Deadmines" } }
quests[2].zoneOrSort = 1581
quests[1].zoneOrSort = 40
journalData = { DB = { ["Deadmines: Wing"] = { quests = { { id = 3 }, { id = 2 } } } } }
local S = {
    C = C, QDB = { Quest = {} }, zone = zone, done = done,
    areaName = function(area) return zone.dungeons[area][1] end,
    areaByName = function(name) return name == "Deadmines" and 1581 or nil end,
    canon = function(area) return area end,
    journal = function() return journalData end,
    journalQuest = function(id)
        if id == 3 then return { dungeon = "Deadmines: Wing" } end
    end,
    buildIndex = function() end,
    field = function(_, id, key) return quests[id] and quests[id][key] end,
    onQuest = function(id) return inLog[id] or false end,
    questieHidden = function() return nil end,
    tooHard = function() return false end,
    canTake = function(id, level, _, _, _, anyPre)
        if done(id) or inLog[id] or id == 7 then return false end
        local q = quests[id]
        if (q.requiredLevel or 0) > level or q.blocked then return false end
        if anyPre then return true end
        for _, p in ipairs(q.preQuestGroup or {}) do if not done(p) then return false end end
        local single = q.preQuestSingle
        if single and not done(single[1]) then return false end
        return true
    end,
}
local ns = { TrackerShare = S }
assert(addonfile("QuestGear.lua"))("QuestTrackerPro", ns)

local got = {}
for _, g in ipairs(C.questGear(20, function() end)) do got[g.itemID] = g end
check(got[100] and got[100].questID == 6 and got[100].inLog, "a quest of the log wins for an item")
check(got[200] and got[200].steps == 1, "one quest first")
check(got[300] and got[300].steps == 2, "two quests first")
check(got[200].dungeon == "The Deadmines" and got[300].dungeon == "The Deadmines",
    "a dungeon by the quest's area or by the journal, under one name")
check(got[100].dungeon == nil, "a zone quest is no dungeon quest")
check(not got[400] and not got[500] and not got[700], "too high, done and the other side are left out")
check(not got[800], "a chain that cannot start at this level is left out")

check(not got[1000], "a chain's end closed for another reason is left out")

-- A group asks for all of its quests; battlegrounds are no dungeons.
quests[11], quests[12], quests[13] = {}, {}, { preQuestGroup = { 11, 12 } }
quests[14], quests[15] = { requiredLevel = 50 }, { preQuestGroup = { 11, 14 } }
quests[16] = { zoneOrSort = 3277 }
zone.dungeons[3277] = { "Warsong Gulch" }
C.BATTLEGROUNDS = { [3277] = true }
zone.rewardsOf[13], zone.rewardsOf[15], zone.rewardsOf[16] = { 1300 }, { 1500 }, { 1600 }
got = {}
for _, g in ipairs(C.questGear(20, function() end)) do got[g.itemID] = g end
check(got[1300] and got[1300].steps == 2, "both quests of a group are counted")
check(not got[1500], "a group with a quest out of reach is left out")
check(got[1600] and got[1600].dungeon == nil, "a battleground is not a dungeon")

-- Boss drops of the journal's dungeons within reach, under the same name as the dungeon's quests.
journalData.DB["Deadmines"] = { level = "18-26", quests = { { id = 2 } }, bosses = { { name = "Rhahk",
    loot = { { 9001 }, { 9002 }, { 200 } } } } }
journalData.DB["Far Away"] = { level = "50-55", bosses = { { name = "Late", loot = { { 9003 } } } } }
S.field = S.field
got = {}
for _, g in ipairs(C.questGear(20, function() end)) do got[g.itemID] = g end
check(got[9001] and got[9001].boss == "Rhahk" and not got[9001].questID and got[9001].dungeon == "The Deadmines",
    "a boss drop is listed under its dungeon")
check(got[200] and got[200].questID == 2, "a quest reward stays a quest reward")
check(not got[9003], "a dungeon far above is left out")
journalData.DB["Deadmines"], journalData.DB["Far Away"] = nil, nil

-- Picks per slot
local A = { Settings = function() end }
ns.Auction = A
ns.InitDB = function() return { quests = {} } end
assert(addonfile("Score.lua"))("QuestTrackerPro", ns)
assert(addonfile("Finder.lua"))("QuestTrackerPro", ns)
A = ns.Auction
local function item(id, invType, delta, price)
    return { itemID = id, link = "item:" .. id, invType = invType, delta = delta, price = price, pct = delta / 10,
        classID = 4, subClassID = 0 }
end
local ah = { item(1, "INVTYPE_HEAD", 20, 9000), item(2, "INVTYPE_HEAD", 10, 100), item(3, "INVTYPE_FEET", 5, 50) }
local q = { item(4, "INVTYPE_HEAD", 8, 0), item(5, "INVTYPE_HEAD", 15, 0), item(6, "INVTYPE_HAND", 3, 0) }
local picks = A.Picks(ah, q, { hands = "any" })
check(#picks == 3 and picks[1].group == "INVTYPE_HEAD" and picks[2].group == "INVTYPE_FEET"
    and picks[3].group == "INVTYPE_HAND", "slots from both sources, in slot order")
check(picks[1].best.itemID == 1 and picks[1].value.itemID == 2 and picks[1].quest.itemID == 5,
    "biggest upgrade, best value and the best quest reward")
check(picks[3].quest and not picks[3].best, "a slot only a quest can improve")
check(picks[2].best.itemID == 3 and picks[2].value == nil, "one item that is both is listed once")
picks = A.Picks(ah, q, { hands = "any", maxPrice = 500 })
check(picks[1].best.itemID == 2 and picks[1].quest.itemID == 5, "the price limit leaves quest rewards alone")

local function reward(id, invType, delta, questID, dungeon)
    local r = item(id, invType, delta, 0)
    r.questID, r.dungeon = questID, dungeon
    return r
end
q = { reward(10, "INVTYPE_HEAD", 8, 1), reward(11, "INVTYPE_HEAD", 6, 2, "A"), reward(12, "INVTYPE_HAND", 4, 2, "A"),
    reward(13, "INVTYPE_FEET", 9, 3, "B"), reward(14, "INVTYPE_HAND", 5, 4, "A") }
picks = A.Picks({}, q, { hands = "any" })
check(#picks == 1 and picks[1].quest.itemID == 10 and not picks[1].dungeon,
    "dungeon rewards are left to the dungeons' page")
local dungeons = A.Dungeons(q, { hands = "any" })
check(#dungeons == 2 and dungeons[1].name == "A" and dungeons[1].gain == 11, "the dungeon that brings the most first")
check(#dungeons[1].items == 2 and dungeons[1].items[1].itemID == 11 and dungeons[1].items[2].itemID == 14,
    "one reward per quest, the best")

local d1, d2 = item(20, "INVTYPE_HEAD", 3, 0), item(21, "INVTYPE_FEET", 2, 0)
d1.boss, d1.dungeon, d2.boss, d2.dungeon = "B1", "C", "B2", "C"
check(#A.Dungeons({ d1, d2 }, { hands = "any" })[1].items == 2, "every boss drop is listed")

print(("Upgrade Window Tests finished: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
