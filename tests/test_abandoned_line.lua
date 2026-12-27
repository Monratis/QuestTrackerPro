-- A quest abandoned while the log still has its line: the tracker must not list it.
local f = assert(io.open("Tracker/LogQuests.lua", "rb"))
local src = f:read("*a"):gsub("\r\n", "\n")
f:close()
local body = assert(src:match("\n(local function readLog%(%).-\nend)\n"), "readLog not found")
local onQuest = { [1] = true, [2] = true }
local env = setmetatable({ C_QuestLog = {
    GetNumQuestLogEntries = function() return 3 end,
    GetInfo = function(i) return i == 1 and { isHeader = true, title = "Zone" } or { questID = i - 1 } end,
    IsOnQuest = function(id) return onQuest[id] end,
} }, { __index = _G })
local readLog = assert(load(body .. "\nreturn readLog", "readLog", "t", env))()
assert(#readLog() == 2, "both quests listed")
onQuest[2] = false
local list = readLog()
assert(#list == 1 and list[1].id == 1, "the abandoned quest is left out")
env.C_QuestLog.IsOnQuest = nil
assert(#readLog() == 2, "without IsOnQuest the log's lines count")
print("Abandoned Line Tests finished: 3 passed, 0 failed")
