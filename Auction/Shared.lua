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
    return w ~= nil and w.Enabled()
end

function S.Enabled()
    return windowOn() or (A.Enabled ~= nil and A.Enabled())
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

local function search()
    -- (a search follows the scan's end)
    if S.scanning or not S.Enabled() then return end
    S.stale, S.problem = false, nil
    madeWith, madeQuests = A.Key(), windowOn()
    -- The list of the last search stays while the next one runs.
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

local function watchScans()
    if watching or not A.HasPriceSource() then return end
    watching = true
    A.WatchScan(function(progress, completed)
        local was = S.scanning
        S.scanning, S.scanned = progress ~= nil, progress or 0
        if S.scanning then
            -- (nothing of ours runs while Auctionator scans)
            cancel()
            -- (the start changes what the views show, each step after it only how far it is)
            tell(was and "progress" or "scanning")
            return
        end
        if completed then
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
                if not windowOn() then return end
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
    if madeWith ~= A.Key() or (S.stale and not S.job) then search() end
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
    if S.Enabled() then
        if not listening then return C_Timer.After(WARM_AFTER, warm) end
        -- (one of the two switched over: a new search only when the last one does not answer for both)
        if S.stale or madeWith ~= A.Key() or (windowOn() and not madeQuests) then search() end
        return
    end
    listening = false
    if ears then ears:UnregisterAllEvents() end
    cancel()
    S.found, S.questFound, S.worn, S.problem, S.stale, questList = nil, nil, nil, nil, true, nil
end
