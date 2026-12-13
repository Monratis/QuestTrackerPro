-- A two-step quest (Trial of the Lake): the item from the lake first, then the shrine it is used on.
local addonfile = dofile("tests/files.lua")(".")
local src = io.open("Tracker/ItemSources.lua"):read("a"):gsub("\r\n", "\n")
local from = assert(src:find("-- Two-step quests", 1, true))
local to = assert(src:find("-- An NPC the player can deal with", 1, true))

local DB = {
    Quest = { [28] = { requiredSourceItems = { 15877 }, objectives = { nil, { { 15885 } } } } },
    Item = { [15877] = { objectDrops = { 177785 } } },
}
local bags, bank, done, complete = {}, {}, false, false
local C = { none = {}, anyObjectiveDone = function() return done end, bankCounts = function() return bank end }
local S = { owned = function(id) return bags[id] end }
local env = setmetatable({
    C = C, S = S, QDB = DB, field = function(t, id, k) return t[id] and t[id][k] end,
    C_QuestLog = { IsComplete = function() return complete end },
}, { __index = _G })
local finishedName
env.objectiveDone = function(_, name) return name == finishedName end
assert(load(src:sub(from, to - 1), "sourceSteps", "t", env))()

local key, list = C.missingSteps(28)
assert(key == "15877" and list[1] == 15877, "the bauble is still to get")
assert(C.sourceSteps(28)[1].have == false)
bags[15877] = true
assert(C.missingSteps(28) == "", "got it: nothing missing")
assert(C.sourceSteps(28)[1].have == true, "shown as done")
bags[15877], bank[15877] = nil, 1
assert(C.missingSteps(28) == "", "in the bank: the bank line says it")
bank[15877], done = nil, true
assert(C.sourceSteps(28) == nil, "used already")
done, complete = false, true
assert(C.sourceSteps(28) == nil, "quest complete")
-- A part a vendor sells, and one that comes out of another item, are steps too.
complete = false
DB.Quest[9] = { requiredSourceItems = { 1, 2, 3 } }
DB.Item[1] = { vendors = { 50 } }
DB.Item[2] = { itemDrops = { 4 } }
DB.Item[4] = { objectDrops = { 60 } }
DB.Item[3] = {}
local _, missing = C.missingSteps(9)
assert(#missing == 2 and C.stepSource(2) == 4, "vendor and container parts; one with no source is left out")
-- The Lost Pages: a bound chapter's pages are done, the others stay wanted.
DB.Quest[6504] = { requiredSourceItems = { 16645, 16649 } }
DB.Item[16645], DB.Item[16649] = { npcDrops = { 1 } }, { npcDrops = { 1 } }
DB.Item[16642], DB.Item[16643] = { name = "Chapter 1" }, { name = "Chapter 2" }
done, finishedName = true, "Chapter 1"
local steps = C.sourceSteps(6504)
assert(steps[1].have == true and steps[2].have == false, "chapter 1 bound, page 5 still to find")
print("Source Step Tests finished: 1 passed, 0 failed")
