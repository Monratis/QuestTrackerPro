-- Tests for Tracker/PanelAPI.lua: FocusQuest, GetFocusedQuest, GetQuestDetails, GetRouteSteps distance, and LeadStep focus.
local passed, failed = 0, 0
local function check(ok, msg)
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        print("FAIL: " .. msg)
    end
end

local selectedQuest, superTracked = nil, 0
local redraws, pinnedKey = 0, nil

_G.C_QuestLog = {
    GetTitleForQuestID = function(id) return id == 100 and "Defias Threat" or nil end,
    GetLogIndexForQuestID = function(id) return id == 100 and 1 or nil end,
    GetInfo = function(i) if i == 1 then return { questID = 100, title = "Defias Threat", level = 12 } end end,
    GetNumQuestLogEntries = function() return 1 end,
    IsComplete = function(id) return false end,
    IsFailed = function() return false end,
    GetQuestObjectives = function(id)
        if id == 100 then return { { text = "Defias Trapper slain: 2/8", finished = false } } end
        return {}
    end,
    SetSelectedQuest = function(id) selectedQuest = id end,
    GetQuestWatchType = function(id) return id == 100 and 1 or nil end,
}
_G.C_SuperTrack = {
    GetSuperTrackedQuestID = function() return superTracked end,
    SetSuperTrackedQuestID = function(id) superTracked = id end,
}
_G.GetQuestLogQuestText = function() return "Help defend Westfall.", "Slay 8 Defias Trappers." end
_G.GetQuestLogRewardXP = function() return 450 end
_G.GetQuestLogRewardMoney = function() return 1200 end
_G.GetQuestUiMapID = function(id) return id == 100 and 1436 or 0 end
_G.InCombatLockdown = function() return false end
_G.IsInGroup = function() return true end

local api = { IsReady = function() return true end }
_G.QuestTrackerProAPI = api

local S
S = {
    C = {
        info = { 0.3, 0.7, 1 }, done = { 0.4, 0.9, 0.5 }, warn = { 1, 0.3, 0.3 }, shop = { 1, 0.8, 0.2 },
        redrawMapAreas = function() redraws = redraws + 1 end,
        questDistance = function(id, mode) return id == 100 and 245 or nil end,
        nextStep = function(id) return id == 100 and { map = 1436, x = 50, y = 50 } or nil end,
        worth = function() return { { "Upgrade +12%", { 0.4, 0.9, 0.5 } } } end,
        tag = function() return "+12%", { 0.4, 0.9, 0.5 } end,
        rewards = function() return { { itemID = 10, name = "Militia Blade", quality = 2, count = 1, choice = true } } end,
        chainTree = function() return { { id = 99, depth = 0 }, { id = 100, depth = 1, current = true } } end,
        lookTargets = function() return {} end,
        getMapFocus = function() return S.C.mapFocus end,
        goThere = function() end,
    },
    QDB = {
        Quest = {
            [99] = { name = "First Step", questLevel = 10 },
            [100] = { name = "Defias Threat", questLevel = 12, finishedBy = { { 123 } } },
        },
        Npc = { [123] = { name = "Gryan Stoutmantle", spawns = { [40] = { { 56, 47 } } } } },
        Object = {}, Item = {},
    },
    settings = function() return { routePickups = true } end,
    onQuest = function(id) return id == 100 end,
    done = function(id) return id == 99 end,
    field = function(t, id, k) return t[id] and t[id][k] end,
    difficultyRGB = function() return 1, 0.82, 0 end,
    questZone = function() return 40 end,
    areaName = function() return "Westfall" end,
    canon = function(a) return a end,
    loadZones = function() end,
    playerPos = function() return { map = 1436, x = 40, y = 40 } end,
    names = function() return "" end,
    itemLabel = function() return "Militia Blade" end,
    here = { area = 40 },
}

local ns = {
    L = setmetatable({}, { __index = function(_, k) return k end }),
    TrackerShare = S,
    Arrow = {
        RouteOn = function() return true end,
        Pin = function(k) pinnedKey = k end,
        State = function() return { key = "s1" } end,
        Skipped = function() return {} end,
    },
    Route = {
        Steps = function()
            return { { key = "s1", kind = "obj", quests = { 100 }, label = "Defias Trapper" } }
        end,
        Find = function(_, key)
            if key == "s1" then return { key = "s1", kind = "obj", quests = { 100 } } end
        end,
    },
    FormatMoney = function(c) return c .. "c" end,
}

assert(loadfile("Tracker/PanelAPI.lua"))("QuestTrackerPro", ns)

local steps = api.GetRouteSteps(5)
check(#steps == 1 and steps[1].distance == 245, "GetRouteSteps returns quest distance")

api.LeadStep("s1")
check(pinnedKey == "s1" and S.C.mapFocus == 100 and selectedQuest == 100 and redraws >= 1, "LeadStep pins and focuses quest")

local mid = api.FocusQuest(100)
check(mid == 1436 and superTracked == 100 and api.GetFocusedQuest() == 100, "FocusQuest selects, super-tracks and returns mapID")

local d = api.GetQuestDetails(100)
check(d and d.title == "Defias Threat" and d.description == "Help defend Westfall.", "GetQuestDetails returns title and description")
check(d.objectives and #d.objectives == 1 and d.objectives[1].text == "Defias Trapper slain: 2/8", "GetQuestDetails returns live objectives")
check(d.rewards and d.rewards.xp == 450 and #d.rewards.items == 1, "GetQuestDetails returns rewards and XP")
check(d.chain and d.chain.done == 1 and d.chain.total == 2, "GetQuestDetails returns chain progress")
check(d.whereLinks and #d.whereLinks == 1 and d.whereLinks[1].name == "Gryan Stoutmantle", "GetQuestDetails returns turn-in link")
check(d.worthTag == "+12%", "GetQuestDetails returns worth tag")
check(d.canShare == true and d.canAbandon == true and d.tracked == true, "GetQuestDetails returns action flags")

api.FocusQuest(nil)
check(S.C.mapFocus == nil, "FocusQuest(nil) clears focus")

print(("Map Panel API Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
