-- Auto quests leave an NPC that asks a question alone: the answers are the player's to pick.
-- Run with: lua.exe tests/test_auto_dialogue.lua
local src = io.open("Tracker/AutoQuests.lua"):read("a"):gsub("\r\n", "\n")
local from = assert(src:find("function C.setupAutoQuests", 1, true))
local to = assert(src:find("C.setupAutoQuests()\n\n", from + 30, true))

local passed, failed = 0, 0
local function check(cond, msg)
    if cond then passed = passed + 1 else failed = failed + 1; io.stderr:write("FAIL: " .. msg .. "\n") end
end

local options, picked, handler = {}, {}, nil
local choices = 0
local C = {}
local env = setmetatable({
    C = C, ns = { Conflicts = { Yields = function() return false end }, QuestTrivialRange = function() return 5 end },
    QDB = {}, field = function() end, dbError = false,
    settings = function() return { autoAccept = true, autoTurnIn = true } end,
    IsShiftKeyDown = function() return false end, IsInInstance = function() return false end,
    UnitLevel = function() return 10 end, wipe = function(t) for k in pairs(t) do t[k] = nil end end,
    C_Timer = { After = function(_, f) f() end },
    CreateFrame = function()
        return { RegisterEvent = function() end, SetScript = function(_, _, f) handler = f end }
    end,
    C_GossipInfo = {
        GetOptions = function() return options end,
        GetActiveQuests = function() return { { questID = 5, isComplete = true } } end,
        GetAvailableQuests = function() return {} end,
        SelectActiveQuest = function(id) picked[#picked + 1] = id end,
    },
    AcceptQuest = function() picked[#picked + 1] = "accept" end,
    GetQuestID = function() return 9 end,
    GetNumQuestChoices = function() return choices end,
}, { __index = _G })
assert(load(src:sub(from, to - 1), "autoQuests", "t", env))()
C.setupAutoQuests()
local function fire(event) handler(nil, event) end

options = { { icon = 132053 }, { icon = 132053 } }
fire("GOSSIP_SHOW")
check(#picked == 0, "two answers to choose from: nothing is clicked")
options = {}
fire("GOSSIP_SHOW")
fire("QUEST_DETAIL")
check(#picked == 0, "the same conversation stays the player's after an answer")

fire("GOSSIP_CLOSED")
options = { { icon = 132060 }, { icon = 132052 }, { icon = 132053 } } -- shop, inn, one talk line
fire("GOSSIP_SHOW")
check(picked[1] == 5, "services and a single line do not stop the turn-in")

fire("GOSSIP_CLOSED")
picked, choices = {}, 2
fire("QUEST_DETAIL")
check(#picked == 0, "a quest with a reward to choose is left for the player to accept")
fire("GOSSIP_CLOSED")
choices = 1
fire("QUEST_DETAIL")
check(picked[1] == "accept", "a single reward is no choice: accepted")

print(("Auto Dialogue Tests finished: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
