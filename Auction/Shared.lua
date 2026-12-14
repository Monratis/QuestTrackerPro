-- Quest Tracker Pro, upgrades: the one search behind both the auction window's tab (Tab.lua) and the upgrade window
-- (UpgradeWindow.lua). They only show it: the job, its result and what makes it out of date are kept here.
--
-- Cost: while either of the two is switched on, a search runs in the background shortly after login and again after
-- the gear, the quests or the prices changed, a little of each frame and none in combat (Finder.lua); opening one of
-- them hurries it up.
local _, ns = ...
local A = ns.Auction

local RESCAN_DELAY = 1.5
local BACKGROUND_DELAY = 5 -- the same while nothing shows the list
local WARM_AFTER = 10 -- seconds after login before the first search
local PRICES_AFTER = 5 -- seconds new prices are gathered before the lists are made again

-- found, questFound, worn: the last finished search; job: the running one; problem: why there is no list; unread:
-- items the client could not give; empty: Auctionator had no prices; scanning, scanned: Auctionator's own scan.
local S = { stale = true }
A.Shared = S

local views = {} -- { shown = function() -> bool, changed = function("progress"|"done"|"scanning") }
local madeWith, madeQuests -- the scale and level the list was made with, and whether it looked at quest rewards
local listening, watching, weighing, retried = false, false, false, false
local ears
local questList, questLevel, questGen = nil, nil, 0 -- what the quests within reach reward

local function windowOn()
    local w = ns.UpgradeWindow
    return w ~= nil and w.GearEnabled()
end

-- The level-up screen shows upgrades too: while its panel is up it wants the same search, quest rewards included
-- (not otherwise: nothing runs between level ups for it).
local function wantsQuests()
    local screen = ns.LevelUp
    return windowOn() or (screen ~= nil and screen.Shown() and A.CanScore() and true or false)
end

function S.Enabled()
    return wantsQuests() or (A.Enabled ~= nil and A.Enabled())
end

-- Is anyone looking at it?
local function watched()
    for _, view in ipairs(views) do
        if view.shown() then return true end
    end
    return false
end

local function tell(what)
    for _, view in ipairs(views) do view.changed(what) end
end

function S.Watch(view)
    views[#views + 1] = view
end

-- Full speed while the list is on the screen, out of the way while it is not.
function S.Pace()
    if S.job then S.job.background = not watched() end
end

-- What the quests within reach reward: worked out again only after the quest log or the level changed.
local function questGear(level, pause)
    if questList and questLevel == level then return questList end
    local gen = questGen
    local list = ns.TrackerShare.C.questGear(level, pause)
    -- (not kept when the quest log moved meanwhile, or while the index was not there yet)
    if gen == questGen and ns.TrackerShare.C.indexState == "ready" then questList, questLevel = list, level end
    return list
end

local function cancel()
    if not S.job then return end
    A.Cancel()
    S.job, S.stale, retried = nil, true, false
end

-- The upgrades of the next level, found beforehand for the level-up screen (so that it has them at once): one quiet
-- search per level, in the background and not in combat. S.ahead = { level, found, questFound, worn }.
local aheadRunning, aheadQueued = false, false
local scans = 0       -- Auctionator scans finished this session
local watchScans      -- (defined below)
local failed = {}     -- level -> searches ahead that broke

-- What a list made ahead depends on besides the level: the scale, its weights and the prices.
local function aheadStamp()
    local scale, _, engine = A.Scale()
    if not scale then return "" end
    return engine.id .. "/" .. scale.id .. "/" .. (engine.stamp and engine.stamp(scale.id) or "") .. "/" .. scans
end

local function cancelAhead()
    if not aheadRunning then return end
    aheadRunning = false
    A.Cancel()
end

-- The list made ahead for `level`, while it still holds.
function S.AheadFor(level)
    local ahead = S.ahead
    if ahead and ahead.level == level and ahead.stamp == aheadStamp() then return ahead end
    return nil
end

-- The list made ahead for `level` on the same scale, though the weights or the prices moved since.
function S.AheadStale(level)
    local ahead = S.ahead
    if not ahead or ahead.level ~= level then return nil end
    local scale, _, engine = A.Scale()
    if not scale then return nil end
    local same = engine.id .. "/" .. scale.id .. "/"
    return ahead.stamp:sub(1, #same) == same and ahead or nil
end

local function aheadSoon(delay)
    if aheadQueued then return end
    aheadQueued = true
    C_Timer.After(delay, function()
        aheadQueued = false
        S.Ahead()
    end)
end

function S.Ahead()
    local screen = ns.LevelUp
    if not (screen and screen.Enabled() and A.CanScore()) then return end
    local level = (UnitLevel("player") or 0) + 1
    local cap = GetMaxPlayerLevel and GetMaxPlayerLevel() or 60
    if level > cap or aheadRunning or S.AheadFor(level) then return end
    -- (a search that keeps breaking is not run over and over)
    if (failed[level] or 0) >= 3 then return end
    watchScans()
    -- (there is only ever one search: the others go first)
    if S.job or S.scanning then return aheadSoon(30) end
    aheadRunning = true
    local stamp = aheadStamp()
    A.Find(function() end, function(finished, result)
        aheadRunning = false
        if result == "error" then failed[level] = (failed[level] or 0) + 1 end
        if result ~= "done" then return end
        S.ahead = { level = level, stamp = stamp, found = finished.found, questFound = finished.questFound, worn = finished.worn }
        tell("done")
    end, { level = level, quests = function(at, pause) return ns.TrackerShare.C.questGear(at, pause) end,
        background = true })
end

local function search()
    -- (a search follows the scan's end)
    if S.scanning or not S.Enabled() then return end
    S.stale, S.problem = false, nil
    madeWith, madeQuests = A.Key(), wantsQuests()
    local level = UnitLevel("player")
    -- The list of the last search stays while the next one runs.
    -- (this search takes the place of one running ahead: that one is made again later)
    if aheadRunning then
        aheadRunning = false
        aheadSoon(60)
    end
    S.job = A.Find(function(current)
        S.job = current
        tell("progress")
    end, function(finished, result)
        S.job = nil
        if result == "done" then
            S.unread = finished.unread or 0
            -- (the server may just be slow: once more before anything is shown)
            if (finished.late or 0) > 0 and not retried then
                retried = true
                return search()
            end
            retried = false
            S.found, S.questFound, S.worn = finished.found, finished.questFound, finished.worn
            S.age, S.empty = finished.age, finished.empty
            S.level = level -- (the level the list is for)
        else
            S.found, S.questFound, S.worn, S.problem, S.stale = nil, nil, nil, result, true
        end
        tell("done")
    end, { reuse = true, quests = madeQuests and questGear or nil, background = not watched() })
    tell("progress")
end

-- The prices, the gear, the quests or the choice of scale changed.
function S.Invalidate(delay)
    S.stale = true
    if S.scanning or not listening then return end
    delay = delay or (watched() and RESCAN_DELAY or BACKGROUND_DELAY)
    -- (one search is queued at a time; only one asked for sooner takes its place)
    local due = GetTime() + delay
    if S.queued and S.queued <= due then return end
    S.queued = due
    C_Timer.After(delay, function()
        if S.queued ~= due then return end
        S.queued = nil
        if S.stale and listening then search() end
    end)
end

-- Prices that came without a scan of the whole house (the player searching there): the lists are made again, once
-- for a burst of them.
local pricesQueued = false
local function newPrices()
    if pricesQueued or S.scanning then return end
    pricesQueued = true
    C_Timer.After(PRICES_AFTER, function()
        pricesQueued = false
        if S.scanning then return end -- (the scan's end does it)
        scans = scans + 1
        aheadSoon(10)
        A.Forget()
        S.Invalidate()
    end)
end

function watchScans()
    if watching or not A.HasPriceSource() then return end
    watching = true
    if A.WatchPrices then A.WatchPrices(newPrices) end
    A.WatchScan(function(progress, completed)
        local was = S.scanning
        S.scanning, S.scanned = progress ~= nil, progress or 0
        if S.scanning then
            -- (nothing of ours runs while Auctionator scans)
            cancel()
            if aheadRunning then
                cancelAhead()
                aheadSoon(30) -- (it waits out the scan)
            end
            -- (the start changes what the views show, each step after it only how far it is)
            tell(was and "progress" or "scanning")
            return
        end
        if completed then
            scans = scans + 1
            aheadSoon(30) -- (new prices: the list made ahead is made again)
            A.Forget()
            S.stale = true
        end
        if S.stale then S.Invalidate(watched() and 0 or nil) end
        if was then tell("scanning") end
    end)
end

local function listen()
    if not ears then
        ears = CreateFrame("Frame")
        ears:SetScript("OnEvent", function(_, event, slot)
            -- (a shirt or a tabard changes no score)
            if event == "PLAYER_EQUIPMENT_CHANGED" and (slot == 4 or slot == 19) then return end
            if event:match("^QUEST_") then
                questList, questGen = nil, questGen + 1
                if not wantsQuests() then return end
            end
            S.Invalidate()
        end)
    end
    if listening then return end
    listening = true
    for _, event in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "QUEST_ACCEPTED", "QUEST_TURNED_IN",
        "QUEST_REMOVED" }) do
        ears:RegisterEvent(event)
    end
    if not weighing then
        weighing = true
        A.OnWeights(function() S.Invalidate() end)
    end
    watchScans()
end

-- A view was opened: the list is brought up to date, or the running search is hurried up.
function S.Open()
    listen()
    if madeWith ~= A.Key() or (S.stale and not S.job) or (wantsQuests() and not madeQuests) then search() end
    S.Pace()
end

-- A search before anyone asks, so that the list is there when it is opened.
local function warm()
    if not S.Enabled() then return end
    listen()
    if S.stale and not S.job then search() end
end

-- At login and when a switch changes: what is searched for may have changed, or nobody wants it any more.
function S.Update()
    -- (the level-up screen or the scoring switched off: the search ahead stops too)
    local screen = ns.LevelUp
    if not (screen and screen.Enabled() and A.CanScore()) then cancelAhead() end
    if S.Enabled() then
        if not listening then return C_Timer.After(WARM_AFTER, warm) end
        -- (one of the two switched over: a new search only when the last one does not answer for both)
        if S.stale or madeWith ~= A.Key() or (wantsQuests() and not madeQuests) then search() end
        return
    end
    listening = false
    if ears then ears:UnregisterAllEvents() end
    cancel()
    S.found, S.questFound, S.worn, S.problem, S.stale, questList = nil, nil, nil, nil, true, nil
end
