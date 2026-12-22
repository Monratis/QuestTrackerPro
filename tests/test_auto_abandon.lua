-- Auto abandon grey quests: which grey quests go, which are kept, and the abandon call itself.
-- Run with: lua.exe tests/test_auto_abandon.lua
local src = io.open("Tracker/AutoQuests.lua"):read("a"):gsub("\r\n", "\n")
local from = assert(src:find("local ABANDON_GAP", 1, true))
local to = assert(src:find("function C.setupAutoAbandon", 1, true))

local passed, failed = 0, 0
local function check(cond, msg)
    if cond then passed = passed + 1 else failed = failed + 1; io.stderr:write("FAIL: " .. msg .. "\n") end
end

local progress, calls, combat = {}, {}, false
local candidates = {
    { id = 1, title = "Plain grey", sure = true },
    { id = 2, title = "Half done", sure = true },
    { id = 3, title = "Daily", sure = false },
    { id = 4, title = "Attunement", sure = true },
    { id = 5, title = "Weekly", sure = true },
    { id = 6, title = "Chain to a big upgrade", sure = true },
    { id = 7, title = "Taken by hand", sure = true },
}
local C = {
    lowLevelQuestCandidates = function() return candidates end,
    isImportant = function(id) return id == 4 end,
    isWeekly = function(id) return id == 5 end,
    questValue = function(id) return id == 6 and 3 or 1 end,
}
local selected = 0
local env = setmetatable({
    C = C, ns = { L = {} }, QDB = {}, field = function() end,
    InCombatLockdown = function() return combat end,
    C_QuestLog = {
        GetLogIndexForQuestID = function(id) return id < 100 and id or 0 end,
        GetQuestObjectives = function(id)
            return progress[id] and { { finished = false, numFulfilled = progress[id] } } or { { finished = false, numFulfilled = 0 } }
        end,
        SetSelectedQuest = function(id) selected = id end,
        GetSelectedQuest = function() return 99 end,
        SetAbandonQuest = function() calls[#calls + 1] = "set:" .. selected end,
        AbandonQuest = function() calls[#calls + 1] = "abandon:" .. selected end,
    },
}, { __index = _G })
assert(load(src:sub(from, to - 1), "autoAbandon", "t", env))()

progress[2] = 3
local out = C.greyToAbandon({ [7] = true })
check(#out == 1 and out[1].id == 1, "only the plain grey quest goes (got " .. #out .. ")")
do
    local read = env.C_QuestLog.GetQuestObjectives
    env.C_QuestLog.GetQuestObjectives = function() return {} end
    check(#C.greyToAbandon({}) == 0, "no objectives to read (a delivery, or not loaded): kept")
    env.C_QuestLog.GetQuestObjectives = read
    C.keptKind = function(id) return id == 1 end
    check(#C.greyToAbandon({ [7] = true }) == 0, "a repeatable or dungeon quest: kept")
    C.keptKind = nil
end
check(C.greyToAbandon(nil)[2] and C.greyToAbandon(nil)[2].id == 7, "a quest not taken by hand this session goes too")

check(C.abandonQuestNow(1) == true and calls[#calls] == "abandon:1", "abandons through the game's own call: " .. tostring(calls[#calls]))
check(selected == 99, "the quest log's selection is given back")
combat = true
check(C.abandonQuestNow(1) == false, "never in combat")
combat = false
check(C.abandonQuestNow(500) == false, "a quest not in the log is not touched")

-- What counts as grey: the game's own range, not a fixed 9 levels (at level 55 it is 12).
do
    local bags = io.open("Tracker/Bags.lua"):read("a"):gsub("\r\n", "\n")
    local a = assert(bags:find("local function isGrayQuest", 1, true))
    local b = assert(bags:find("local function lowLevelQuestCandidates", 1, true))
    local isGray = assert(load(bags:sub(a, b - 1) .. "return isGrayQuest", "gray", "t",
        setmetatable({ ns = { QuestTrivialRange = function() return 12 end } }, { __index = _G })))()
    check(not isGray(46, 55) and not isGray(43, 55), "within the game's range: still green, kept")
    check(isGray(42, 55), "past the range: grey")
    check(not isGray(0, 55) and not isGray(nil, 55), "no level known: never grey")
end

print(("Auto Abandon Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
