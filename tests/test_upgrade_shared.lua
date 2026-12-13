-- Auction/Shared.lua: the one search behind the auction tab and the upgrade window starts no work it does not need.
local ROOT = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]tests[/\\][^/\\]*$")) or "."
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, label)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. label) end
end

local clock, timers = 0, {}
_G.GetTime = function() return clock end
_G.C_Timer = { After = function(delay, fn) timers[#timers + 1] = { at = clock + delay, fn = fn } end }
local function advance(seconds)
    clock = clock + seconds
    local i = 1
    while i <= #timers do
        if timers[i].at <= clock then table.remove(timers, i).fn() else i = i + 1 end
    end
end

local ears
_G.CreateFrame = function()
    ears = {}
    function ears:SetScript(_, fn) self.on = fn end
    function ears:RegisterEvent() end
    function ears:UnregisterAllEvents() end
    return ears
end

local searches, last = 0, nil
local scanListener
local tabOn, windowOn = true, false
UnitLevel = function() return 10 end
local A = {
    Key = function() return "key" end,
    Find = function(progress, done, opts)
        searches = searches + 1
        last = { progress = progress, done = done, opts = opts }
        return { found = {}, questFound = {} }
    end,
    Cancel = function() end,
    Forget = function() end,
    OnWeights = function() end,
    HasPriceSource = function() return true end,
    WatchScan = function(listener) scanListener = listener end,
    Enabled = function() return tabOn end,
}
local ns = { Auction = A, TrackerShare = { C = {} }, UpgradeWindow = { GearEnabled = function() return windowOn end } }
assert(addonfile("Shared.lua"))("QuestTrackerPro", ns)
local S = A.Shared

local shown, told = false, {}
S.Watch({ shown = function() return shown end, changed = function(what) told[#told + 1] = what end })

local function finish(late)
    last.done({ found = {}, questFound = {}, late = late or 0, unread = late or 0 }, "done")
end

S.Update()
check(searches == 0, "nothing is searched at login itself")
advance(10)
check(searches == 1 and last.opts.background and not last.opts.quests, "the warm-up runs in the background")
finish()

S.Update()
check(searches == 1, "a switch that changes nothing starts no search")
windowOn = true
S.Update()
check(searches == 2 and last.opts.quests, "the window switched on: the quest rewards are wanted too")
finish()
windowOn = false
S.Update()
check(searches == 2, "the window switched off: the list still answers for the tab")

S.Open()
check(searches == 2, "opening a view with a fresh list searches nothing")

ears.on(ears, "PLAYER_EQUIPMENT_CHANGED", 19)
advance(10)
check(searches == 2, "a tabard changes no score")

ears.on(ears, "PLAYER_EQUIPMENT_CHANGED", 1)
ears.on(ears, "PLAYER_EQUIPMENT_CHANGED", 2)
advance(5)
check(searches == 3, "several changes are one search")
finish()

ears.on(ears, "PLAYER_EQUIPMENT_CHANGED", 1)
S.Invalidate(0)
advance(0)
check(searches == 4, "a choice of scale does not wait behind a queued search")
finish()
advance(10)
check(searches == 4, "and the search it overtook does not run as well")

S.Invalidate(0)
advance(0)
finish(3)
check(searches == 6, "items still on their way: one more try")
finish(3)
check(searches == 6, "and no more than one")
S.Invalidate(0)
advance(0)
finish(0)
check(searches == 7, "items given up on are not tried again")

told = {}
scanListener(0)
scanListener(0.5)
scanListener(0.9)
check(told[1] == "scanning" and told[2] == "progress" and told[3] == "progress" and #told == 3,
    "a scan redraws the views once, then only moves their progress")

print(string.format("Shared Upgrade Search Tests finished: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
