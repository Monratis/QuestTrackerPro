-- Quest Tracker Pro, upgrades: the one search behind both the auction window's tab (Tab.lua) and the upgrade window
-- (UpgradeWindow.lua). They only show it: the job, its result and what makes it out of date are kept here.
--
-- Cost: while either of the two is switched on, a search runs in the background shortly after login and again after
-- the gear, the quests or the prices changed, a little of each frame and none in combat (Finder.lua); opening one of
-- them hurries it up.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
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
local bags -- the gear in the bags the list was made with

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

-- A scan the auction house must not be disturbed during: Auctionator's, or the server part of ours.
function S.Busy()
    return S.scanning and not (A.Scan and A.Scan.ServerDone()) and true or false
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
    -- (our weights' stamp names the level: left out, or a list made ahead for the next level never matched there)
    local stamp = engine.stamp and engine.stamp(scale.id) or ""
    if engine.id == "qtp" then stamp = stamp:gsub("@%d+,", "@,") end
    return engine.id .. "/" .. scale.id .. "/" .. stamp .. "/" .. scans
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
    bags = A.BagSignature and A.BagSignature()
    -- (the levels ahead the player asked for, up to the game's last one)
    local level = UnitLevel("player")
    if A.Ahead then level = math.max(level, math.min(level + A.Ahead(), GetMaxPlayerLevel and GetMaxPlayerLevel() or 60)) end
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
        S.job, S.rescoring = nil, nil
        if result == "done" then
            S.unread = finished.unread or 0
            -- (the server may just be slow: once more before anything is shown)
            -- (what is there is shown at once; the second try replaces it)
            local again = (finished.late or 0) > 0 and not retried
            retried = again
            S.found, S.questFound, S.worn = finished.found, finished.questFound, finished.worn
            S.later = finished.later
            S.age, S.empty = finished.age, finished.empty
            S.level = level -- (the level the list is for)
            if again then
                tell("done")
                return search()
            end
        else
            S.found, S.questFound, S.worn, S.later, S.problem, S.stale = nil, nil, nil, nil, result, true
        end
        tell("done")
    end, { level = level, reuse = true, quests = madeQuests and questGear or nil, background = not watched() })
    tell("progress")
end

-- Another way of scoring: the old list's numbers mean nothing beside it, so it goes and the new one fills in as it is
-- worked out. `name`: who scores now.
function S.Rescore(name)
    cancel()
    S.found, S.questFound, S.worn, S.later, S.problem = nil, nil, nil, nil, nil
    S.rescoring = name
    S.Invalidate(0)
    tell("done")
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

-- Prices that came without a scan of the whole house (the player searching there, on any tab): once for a burst of
-- them. A list from Auctionator only takes the new prices; comparing everything again waits for a change of gear or
-- the next scan.
local pricesQueued = false
local scanEnded -- when the last scan was completed
local function newPrices()
    if pricesQueued or S.scanning then return end
    -- (Auctionator reports a scan's prices right after its end: already handled there, and a second search would
    -- start the running one over)
    if scanEnded and GetTime() - scanEnded < 1 then return end
    pricesQueued = true
    C_Timer.After(PRICES_AFTER, function()
        pricesQueued = false
        if S.scanning then return end -- (the scan's end does it)
        if S.found and not S.empty and A.Reprice and A.HasAuctionator() then
            A.Reprice(S.found)
            if S.ahead then A.Reprice(S.ahead.found) end
            tell("done")
            return
        end
        -- (a running search is not started over, or browsing the house would keep it from ever ending: later)
        if S.job then return newPrices() end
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
            scanEnded = GetTime()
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
        ears:SetScript("OnEvent", perfed("upgrades events", function(_, event, slot)
            -- (a shirt or a tabard changes no score)
            if event == "PLAYER_EQUIPMENT_CHANGED" and (slot == 4 or slot == 19) then return end
            -- (the bags change all the time: only other gear in them matters)
            if event == "BAG_UPDATE_DELAYED" then
                local now = A.BagSignature and A.BagSignature()
                if now == bags then return end
                bags = now
            end
            if event:match("^QUEST_") then
                questList, questGen = nil, questGen + 1
                if not wantsQuests() then return end
            end
            S.Invalidate()
        end))
    end
    if listening then return end
    listening = true
    for _, event in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "QUEST_ACCEPTED", "QUEST_TURNED_IN",
        "QUEST_REMOVED", "BAG_UPDATE_DELAYED" }) do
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

---------------------------------------------------------------------------
-- Live auctions of one item (the buy dialog)
---------------------------------------------------------------------------
local ASK_EVERY = 0.25
local ASK_AGAIN = 5    -- seconds a request is given before it is sent again
local ASK_SENDS = 3    -- times each step is tried
local ASK_TIMEOUT = 30 -- seconds without any progress

-- Looks up the auctions of `item` ({ itemID, name, suffix }) the way that works on this client: a browse by name,
-- then a search for the item key that browse returned (a key made up from the item ID goes unanswered). Each request
-- waits for the server to take messages. opts: alive(ask) -> still wanted; results(key) -> true when this was the
-- whole answer; none(other) -> nothing on sale (other: auctions of other suffixes); giveUp(why). The caller passes
-- the auction events on to ask.event(event, payload).
function A.AskAuctions(item, opts)
    local AH = C_AuctionHouse
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local ask = { step = "browse", sends = 0, since = GetTime() }
    local found, seen = {}, {} -- item keys the browse returned for this item

    local function move(step)
        ask.step, ask.sends, ask.sentAt, ask.dropped, ask.since = step, 0, nil, false, GetTime()
    end

    -- The key to search: the one whose name is the wanted one (a suffix is part of it), the cheapest of those.
    local function pick()
        local best, waiting
        for _, entry in ipairs(found) do
            local info = AH.GetItemKeyInfo(entry.itemKey)
            if not info then
                waiting = true
            elseif (item.suffix and info.itemName == item.name
                or not item.suffix and (entry.itemKey.itemSuffix or 0) == 0)
                and (not best or (entry.minPrice or 0) < (best.minPrice or 0)) then
                best = entry
            end
        end
        -- (while names are still loading, the wanted one may be among them)
        if waiting and (not best or item.suffix) then return end
        if best then
            ask.key = best.itemKey
            move("search")
        else
            ask.answered = true
            opts.none(#found)
        end
    end

    local function browsed(list)
        if (ask.step ~= "browse" and ask.step ~= "more") or ask.sends == 0 then return end
        for _, entry in ipairs(list or {}) do
            local key = entry.itemKey
            if key and key.itemID == item.itemID then
                local id = (key.itemSuffix or 0) .. "/" .. (key.itemLevel or 0)
                if not seen[id] then
                    seen[id] = true
                    found[#found + 1] = entry
                end
            end
        end
        ask.since = GetTime()
        if AH.HasFullBrowseResults() then
            move("pick")
        else
            move("more")
        end
    end

    local function searched(key)
        local wanted = ask.key
        if ask.step ~= "search" or not key or key.itemID ~= wanted.itemID
            or (key.itemSuffix or 0) ~= (wanted.itemSuffix or 0) then return end
        -- (an empty answer that is not complete says nothing)
        if (AH.GetNumItemSearchResults(key) or 0) == 0
            and AH.HasFullItemSearchResults and AH.HasFullItemSearchResults(key) == false then return end
        ask.answered = true
        if not opts.results(key) then
            -- (more pages are on their way)
            ask.answered = false
            ask.since, ask.sentAt = GetTime(), GetTime()
        end
    end

    function ask.event(event, payload)
        if ask.answered or not opts.alive(ask) then return end
        if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
            browsed(AH.GetBrowseResults())
        elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
            browsed(payload)
        elseif event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
            searched(payload)
        elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" or event == "AUCTION_HOUSE_BROWSE_FAILURE" then
            ask.dropped = true
        end
    end

    local function send()
        if ask.step == "browse" then
            -- (a suffixed item is browsed by its plain name, which finds every suffix)
            local name = item.suffix and getInfo("item:" .. item.itemID) or item.name
            if not name then return end
            AH.SendBrowseQuery({ searchString = name, sorts = {}, filters = {}, itemClassFilters = {} })
        elseif ask.step == "more" then
            AH.RequestMoreBrowseResults()
        else
            local order = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Buyout) or 4
            AH.SendSearchQuery(ask.key, { { sortOrder = order, reverseSort = false } }, true)
        end
        ask.sends, ask.sentAt, ask.dropped = ask.sends + 1, GetTime(), false
    end

    local function tick()
        if ask.answered or not opts.alive(ask) then return end
        local time = GetTime()
        local ready = not AH.IsThrottledMessageSystemReady or AH.IsThrottledMessageSystemReady() and true or false
        -- (a request of ours during Auctionator's scan would cut it short: the lookup waits it out)
        -- (and starts over then: the browse it had begun is gone, and the scan's results are not its answer)
        if S.Busy() then
            ready = false
            move("browse")
            found, seen = {}, {}
        end
        if ask.step == "pick" then pick() end
        -- (results can be there without an event, when the client already had them)
        if ask.step == "search" and ask.sentAt and time - ask.sentAt >= 2 and AH.HasSearchResults
            and AH.HasSearchResults(ask.key) then
            searched(ask.key)
        end
        if ask.answered then return end
        local due = ask.dropped or not ask.sentAt or time - ask.sentAt >= ASK_AGAIN
        if time - ask.since >= ASK_TIMEOUT or (due and ask.sends >= ASK_SENDS) then
            opts.giveUp(("AH search: step %s, sent %d, found %d, server ready %s"):format(ask.step, ask.sends,
                #found, ready and "yes" or "no"))
            return
        end
        if due and ready and ask.step ~= "pick" then send() end
        C_Timer.After(ASK_EVERY, tick)
    end

    -- (the first step waits a frame: alive() may compare with the ask the caller has only got once this returns)
    C_Timer.After(0, tick)
    return ask
end

---------------------------------------------------------------------------
-- One click from our list to Auctionator's buy page
---------------------------------------------------------------------------
local OPEN_WAIT = 12 -- seconds the results of Auctionator's search are waited for
local OPEN_EVERY = 0.2
local opener, opening, source = nil, nil, {}

-- Fires what a click on a row of Auctionator's results fires (its ShoppingResultsRow.lua).
local function showBuyPage(entry, info)
    local a = _G.Auctionator
    local bus = a.EventBus
    bus:RegisterSource(source, "QuestTrackerPro")
    bus:Fire(source, a.Buying.Events.ShowItemBuy, entry, info)
    if a.Shopping.Tab.Events.BuyScreenShown then bus:Fire(source, a.Shopping.Tab.Events.BuyScreenShown) end
    bus:UnregisterSource(source)
end

-- Searches `item` in Auctionator and, when its results are in, opens the buy page of the cheapest of exactly that item
-- (suffix included), so that only Buy is left to click. False when Auctionator cannot search it. Should its buy page
-- not be reachable, the search results stay on the screen.
function A.OpenInAuctionator(item)
    local AH = C_AuctionHouse
    opening = nil
    if not opener then
        opener = CreateFrame("Frame")
        opener:SetScript("OnEvent", perfed("upgrades opener", function(_, event, payload)
            if not opening then return end
            local list = payload
            if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then list = AH.GetBrowseResults() end
            if event == "AUCTION_HOUSE_CLOSED" then
                opening = nil
                return
            end
            for _, entry in ipairs(list or {}) do
                if entry.itemKey and entry.itemKey.itemID == opening.item.itemID then
                    opening.found[#opening.found + 1] = entry
                end
            end
        end))
    end
    local this = { item = item, found = {}, since = GetTime() }
    local a = _G.Auctionator
    local can = AH and type(a) == "table" and a.EventBus and a.Buying and a.Buying.Events and a.Shopping
        and a.Shopping.Tab and a.Shopping.Tab.Events and true
    -- (listening before the search: its results may come at once)
    if can then
        opening = this
        for _, event in ipairs({ "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
            "AUCTION_HOUSE_CLOSED" }) do
            opener:RegisterEvent(event)
        end
    end
    local function stop()
        if opening == this then opening = nil end
        if opening == nil then opener:UnregisterAllEvents() end
    end
    if not A.Search(item) then
        stop()
        return false
    end
    if not can then return true end

    local function tick()
        if opening ~= this then return end
        -- (a scan started meanwhile: what comes in now are its results, not the search's)
        if S.scanning then return stop() end
        local best, info
        for _, entry in ipairs(this.found) do
            local known = AH.GetItemKeyInfo(entry.itemKey)
            if known and not known.isCommodity
                and (item.suffix and known.itemName == item.name
                    or not item.suffix and (entry.itemKey.itemSuffix or 0) == 0)
                and (not best or (entry.minPrice or 0) < (best.minPrice or 0)) then
                best, info = entry, known
            end
        end
        if best then
            stop()
            local ok, err = pcall(showBuyPage, best, info)
            if not ok and geterrorhandler then geterrorhandler()(err) end
        elseif GetTime() - this.since >= OPEN_WAIT then
            stop()
        else
            C_Timer.After(OPEN_EVERY, tick)
        end
    end
    -- (a moment later: all of one batch of results is in by then, and the cheapest is picked from it)
    C_Timer.After(OPEN_EVERY, tick)
    return true
end

