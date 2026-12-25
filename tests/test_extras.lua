-- Extras.lua: the rest of the game's tracker in ours, its fold switch and pad shortcut, and room for its blocks.
local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
_G.InCombatLockdown = function() return false end
_G.C_QuestLog = { GetTitleForQuestID = function(id) return "Quest " .. id end }
_G.GetNumAutoQuestPopUps = function() return 1 end
_G.GetAutoQuestPopUp = function() return 7, "COMPLETE" end
local done, removed
_G.ShowQuestComplete = function(id) done = id end
_G.RemoveAutoQuestPopUp = function(id) removed = id end
_G.Enum = { ContentTrackingType = { Achievement = 2 }, ContentTrackingStopType = { Manual = 2 } }
_G.C_ContentTracking = { GetTrackedIDs = function(t) return t == 2 and { 6 } or {} end }
_G.GetAchievementInfo = function() return 6, "Level 10", 10, false, nil, nil, nil, "Reach level 10." end
_G.GetAchievementNumCriteria = function() return 8 end
_G.GetAchievementCriteriaInfo = function(_, i) return "step " .. i, 0, i == 1, 0, 0, "", 0, 0, "", i, true end

local drawn = {}
local lines = {}
local C = { used = 0, lay = { questGap = 2, sectionGap = 4 }, markW = 5, OBJ_INDENT = 10,
    queueRender = function() end, renderBody = function() end, openMenu = function() end,
    autoHidden = function() return false end }
local S = { C = C, lines = lines, keptTrackers = { "UIWidgetObjectiveTracker" }, FONT_TEXT = "t", FONT_TITLE = "T",
    settings = function() return { enabled = true } end }
function S.addLine(y, _, text)
    local l = { text = text, Hide = function() end }
    C.used = C.used + 1
    lines[C.used] = l
    drawn[#drawn + 1] = l
    return y + 10, l
end
function S.addSection(y, key) return S.addLine(y, 0, key), false end
local ns = { TrackerShare = S }
assert(dofile("tests/files.lua")(".")("Extras.lua"))("QuestTrackerPro", ns)

local function texts()
    local t = {}
    for _, l in ipairs(drawn) do t[#t + 1] = l.text end
    return table.concat(t, "|")
end

C.drawPopups(0)
check(texts():find("Quest 7|Click to complete quest", 1, true), "pop-up listed: " .. texts())
drawn[1].extra.click(drawn[1], "LeftButton")
check(done == 7 and removed == 7, "a click completes it and takes it off")

drawn = {}
C.drawExtras(0)
check(texts() == "x_ach|Level 10|- step 2|- step 3|- step 4|- step 5|- step 6|- ...",
    "open criteria, five and dots: " .. texts())
-- a group that fails leaves nothing behind
local used = C.used
_G.GetAchievementCriteriaInfo = function() error("secret") end
C.drawExtras(0)
check(C.used == used, "no rows of a failed group")

-- clicks as in the game's tracker
_G.GetAchievementCriteriaInfo = function() return "step", 0, false end
local untracked, viewed, chat, shift
_G.C_ContentTracking.StopTracking = function(_, id) untracked = id end
_G.ShowAchievementFrameForAchievement = function(id) viewed = id end
_G.IsModifiedClick = function() return shift end
_G.ChatEdit_GetActiveWindow = function() return chat end
_G.ChatEdit_InsertLink = function(l) chat = l end
_G.GetAchievementLink = function() return "[link]" end
drawn = {}
C.drawExtras(0)
local click = drawn[2].extra.click
click(drawn[2], "LeftButton")
check(viewed == 6 and not untracked, "a click opens it")
shift = true
click(drawn[2], "LeftButton")
check(untracked == 6, "shift with no chat line stops tracking")
untracked, chat = nil, {}
click(drawn[2], "LeftButton")
check(chat == "[link]" and not untracked, "shift with a chat line links")

local menu
C.openMenu = function(_, items) menu = items end
shift = false
click(drawn[2], "RightButton")
check(menu and #menu == 3, "right-click: the entry's menu")

-- a scenario's bonus steps
_G.C_Scenario = { GetBonusSteps = function() return { 2 } end,
    GetStepInfo = function() return "Save the cows", "", 1, false, true, false, true end }
_G.C_ScenarioInfo = { GetCriteriaInfoByStep = function() return { description = "Cows", quantity = 1, totalQuantity = 3 } end }
drawn = {}
C.drawExtras(0)
check(texts():find("x_bonus|Save the cows|- 1/3 Cows", 1, true), "bonus steps listed: " .. texts())
_G.C_Scenario = nil

-- threat quests, the expiry warning and a timed achievement without criteria
local now = 100
_G.GetTime = function() return now end
_G.GetAchievementNumCriteria = function() return 0 end
C.achievementClock(6, 10, 70)
drawn = {}
C.drawExtras(0)
check(texts():find("- Reach level 10. (1:00)", 1, true), "achievement clock: " .. texts())
_G.GetTaskInfo = function() return true, true, 0, "Danger" end
_G.GetTasksTable = function() return { 44 } end
_G.C_QuestLog.IsThreatQuest = function() return true end
_G.C_QuestLog.IsWorldQuest = function() return true end
_G.C_QuestLog.IsComplete = function() return true end
_G.QuestUtils_ShouldDisplayExpirationWarning = function() return true end
_G.C_TaskQuest = { GetQuestTimeLeftMinutes = function() return 5 end }
drawn = {}
C.drawExtras(0)
check(texts():find("Danger|- Ready to turn in|- Time left: 5 min", 1, true), "threat and time left: " .. texts())
_G.GetTaskInfo, _G.GetTasksTable = nil, nil

-- Edit Mode's text size, only when moved there
local by
C.setSize = function(d) by = d end
local editing = false
_G.EditModeManagerFrame = { IsShown = function() return editing end }
C.editTextSize(14)
C.editTextSize(16)
check(not by, "a layout loading leaves ours alone")
editing = true
S.settings = function() return { enabled = true, fontSize = 13 } end
C.editTextSize(15)
check(by == 2, "the slider sizes ours")

-- the game's fold switch folds ours
C.padToggle(true)
check(C.padHidden, "folded with the game's")
C.padToggle(false)
check(not C.padHidden, "back with it")

-- the pad shortcut: ours takes the pad
local given
_G.MonraGamepad = { GivePad = function(f) given = f; return true end }
C.frame = {}
check(C.padTake() and given == C.frame, "the pad is handed to our tracker")

-- room for the game's widgets: ours goes below, and back to its place after
local at, placed = nil, 0
C.frame = { IsShown = function() return true end, GetEffectiveScale = function() return 1 end,
    GetLeft = function() return 1000 end, GetRight = function() return 1300 end,
    GetTop = function() return 600 end, GetBottom = function() return 400 end,
    ClearAllPoints = function() end, SetPoint = function(_, _, _, _, x, y) at = { x, y } end }
S.placeFrame = function() placed = placed + 1; at = nil end
_G.UIParent = {}
local tall = 90
_G.UIWidgetObjectiveTracker = { IsVisible = function() return true end, GetHeight = function() return tall end,
    GetEffectiveScale = function() return 1 end, GetLeft = function() return 1100 end,
    GetRight = function() return 1360 end, GetTop = function() return 640 end, GetBottom = function() return 550 end }
C.dodgeKept()
check(at and at[1] == 1000 and at[2] == 546, "moved below the widgets")
tall = 0
C.dodgeKept()
check(placed == 1 and not at and not C.dodged, "back once they are gone")

print(("Extras Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
