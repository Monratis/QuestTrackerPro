-- Item objectives with no drop, object or vendor: the quest that rewards the item, else "a profession makes it".
local src = io.open("Tracker/ItemSources.lua"):read("a"):gsub("\r\n", "\n")
local from = assert(src:find("-- Item objectives the database gives no drop", 1, true))
local to = assert(src:find("-- Moves a window that would cover another addon's open window", 1, true))

local DB = {
    Quest = {
        [338] = { name = "Green Hills", objectives = { nil, nil, { { 2756 } } } },
        [716] = { name = "Stone Is Better", objectives = { nil, nil, { { 2868 }, { 5 } } } },
    },
    Item = {
        [2756] = { name = "Chapter I", questRewards = { 338, 340, 341, 342 } },
        [2868] = { name = "Bracers" },
        [5] = { name = "Sold", vendors = { 9 } },
    },
}
DB.Quest[340], DB.Quest[341], DB.Quest[342] = { name = "Reward A" }, { name = "Reward B" }, { name = "Reward C" }
local ah, finished = false, nil
local C = { none = {}, stepSource = function() return nil end, auctionable = function() return ah end,
    itemSpot = function(id) return id == 5 and { spot = {} } or false end }
local L = { QT_FROM_QUEST = "%s: reward of %s", QT_CRAFTED = "%s: crafted" }
local env = setmetatable({
    C = C, L = L, QDB = DB, ns = {}, field = function(t, id, k) return t[id] and t[id][k] end,
    itemLabel = function(id) return DB.Item[id].name end,
    objectiveDone = function(_, name) return name == finished end,
}, { __index = _G })
assert(load(src:sub(from, to - 1), "otherSpots", "t", env))()

local out = C.otherSpots(338)
assert(#out == 1 and out[1].text == "Chapter I: reward of Reward A, Reward B", "other quests that reward it, at most two, not itself")
out = C.otherSpots(716)
assert(#out == 1 and out[1].itemID == 2868 and out[1].text == "Bracers: crafted", "crafted; the vendor's item is left to its own line")
ah = true
assert(C.otherSpots(716) == nil, "the Auction House line covers a tradeable item")
ah = false
assert(C.otherSpots(716, nil, nil, { { itemID = 2868 } }) == nil, "an item an earlier line covers is not said twice")
finished = "Bracers"
assert(C.otherSpots(716) == nil, "done objective")
-- An item the quest needs first (requiredSourceItems) with no source is said too, not the one the quest hands over.
finished = nil
DB.Quest[1079] = { name = "Covert Ops", requiredSourceItems = { 2868, 5692 }, sourceItemId = 5692 }
out = C.otherSpots(1079)
assert(#out == 1 and out[1].itemID == 2868, "required item with no source")
print("Other Spots Tests finished: 6 passed, 0 failed")
