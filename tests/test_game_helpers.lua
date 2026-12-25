-- GameHelpers.lua: Find Group, reward preview, and the game's tutorial arrows moved onto our tracker.
local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
_G.C_LFGList = { CanCreateQuestGroup = function(id) return id == 5 end }
_G.LFGListUtil_FindQuestGroup = function() end
_G.C_QuestLog = { GetQuestRewardCurrencies = function() return { { name = "Honor", totalRewardAmount = 3 } } end }
_G.GetQuestLogRewardXP = function() return 120 end
_G.GetQuestLogRewardMoney = function() return 10203 end
_G.GetNumQuestLogRewards = function() return 1 end
_G.GetQuestLogRewardInfo = function() return "Linen Cloth", nil, 4 end

local function frame(parent)
    local f = { parent = parent, points = {} }
    function f:GetParent() return self.parent end
    function f:ClearAllPoints() self.points = {} end
    function f:SetPoint(...) self.points[#self.points + 1] = { ... } end
    function f:SetAllPoints(to) self.all = to end
    function f:SetSize() end
    function f:GetNumPoints() return #self.points end
    function f:GetPoint(i) return (table.unpack or unpack)(self.points[i], 1, 5) end
    function f:IsShown() return true end
    return f
end
_G.UIParent = frame()
_G.ObjectiveTrackerFrame = frame(UIParent)
local lines = {}
local C = { used = 1, frame = frame(UIParent), renderBody = function() end }
local S = { C = C, lines = lines, settings = function() return { enabled = true } end }
_G.CreateFrame = nil
assert(dofile("tests/files.lua")(".")("GameHelpers.lua"))("QuestTrackerPro", { TrackerShare = S })
_G.CreateFrame = function(_, _, parent) return frame(parent) end

check(C.canGroup(5) and not C.canGroup(6), "Find Group only where the game has it")
check(table.concat(C.rewardLines(1), "|") == "120 XP|1g 2s 3c|Linen Cloth x4|Honor x3",
    "rewards: " .. table.concat(C.rewardLines(1), "|"))

lines[1] = frame(C.frame)
lines[1].head, lines[1].questID = true, 5
local block = frame(ObjectiveTrackerFrame)
block.id = 5
local tip = frame(UIParent)
tip:SetPoint("LEFT", block, "LEFT", -40, 5)
check(C.moveTip(tip, block), "an arrow at the game's tracker is moved")
local target = tip.points[1][2]
check(target ~= block and target.all == lines[1] and tip.points[1][4] == 0, "onto our line of that quest")
lines[1].questID = 9
C.renderBody()
check(target.all == C.frame, "the line gone: at our tracker")
check(not C.moveTip(tip, frame(UIParent)), "other arrows are left alone")

local shown = 0
_G.GameTooltip = { SetOwner = function() shown = shown + 1 end, AddLine = function() end, Show = function() end }
C.taskTooltip(nil, 1, "x")
check(shown == 0, "rewards are an option, off")
S.settings = function() return { enabled = true, taskRewards = true } end
C.taskTooltip(nil, 1, "x")
check(shown == 1, "on: shown")

S.settings = function() return { enabled = true, findGroup = false } end
check(not C.canGroup(5), "Find Group switched off: no button")

print(("Game Helpers Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
