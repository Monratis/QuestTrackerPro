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
local scanListener, prices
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
    WatchPrices = function(listener) prices = listener end,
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

-- Prices from single searches (the player browsing another tab): the list takes them, nothing is compared again
scanListener(nil, false)
advance(10)
if S.job then finish() end
S.Invalidate(0)
advance(0)
finish()
local repriced = 0
A.Reprice = function() repriced = repriced + 1 end
A.HasAuctionator = function() return true end
local before = searches
prices()
advance(10)
check(searches == before and repriced == 1, "new prices reprice the list without a new search")
S.Open()
check(searches == before, "and coming back to the list searches nothing")

-- A completed scan reports its prices too, right after its end: one search, not a second one over it
scanListener(0)
before = searches
scanListener(nil, true)
A.Reprice, A.HasAuctionator = nil, function() return false end
prices()
advance(5)
check(searches == before + 1, "the scan's end is followed by one search")
before = searches
advance(5)
check(searches == before, "the price report of a finished scan starts no second search")
finish()

-- Browsing the house while the first search runs does not start it over
S.found, S.job = nil, nil
S.Invalidate(0)
advance(0)
before = searches
prices()
advance(5)
prices()
advance(5)
check(searches == before, "new prices wait for the running search")
finish()
S.found = nil
advance(5)
advance(5)
check(searches == before + 1, "and are taken after it")
finish()

-- The live auctions of one item (the buy dialog): browse by name, then search the key the browse returned
local ready, sent, has, count, full, more = true, {}, false, 0, true, false
local names = {}
_G.C_Item = { GetItemInfo = function() return "Boar Belt" end }
_G.C_AuctionHouse = {
    IsThrottledMessageSystemReady = function() return ready end,
    GetItemKeyInfo = function(key) return names[key.itemSuffix] and { itemName = names[key.itemSuffix] } end,
    SendBrowseQuery = function(q) sent[#sent + 1] = "browse " .. q.searchString end,
    RequestMoreBrowseResults = function() sent[#sent + 1] = "more" end,
    HasFullBrowseResults = function() return not more end,
    GetBrowseResults = function() return {} end,
    SendSearchQuery = function(key) sent[#sent + 1] = "search " .. key.itemSuffix end,
    HasSearchResults = function() return has end,
    HasFullItemSearchResults = function() return full end,
    GetNumItemSearchResults = function() return count end,
}
local function run(seconds)
    for _ = 1, seconds * 4 do advance(0.25) end
end
local boar = { itemKey = { itemID = 7, itemSuffix = 2 }, minPrice = 5 }
local owl = { itemKey = { itemID = 7, itemSuffix = 3 }, minPrice = 1 }
local got, gave, none, whole = 0, nil, nil, true
local function ask(item)
    got, gave, none, sent = 0, nil, nil, {}
    -- (alive as the buy dialog has it: only the ask it was handed back is still wanted)
    local mine
    mine = A.AskAuctions(item, {
        alive = function(a) return mine == a end,
        results = function() got = got + 1; return whole end,
        none = function(other) none = other end,
        giveUp = function(why) gave = why end,
    })
    advance(0)
    return mine
end
local suffixed = { itemID = 7, suffix = "5", name = "Boar Belt of the Boar" }

local a = ask(suffixed)
check(sent[1] == "browse Boar Belt" and #sent == 1, "a suffixed item is browsed by its plain name")
more = true
a.event("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", { owl, { itemKey = { itemID = 8 } } })
run(1)
check(sent[2] == "more", "the other pages of the browse are asked for")
more = false
a.event("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", { boar })
names[3] = "Boar Belt of the Owl"
run(1)
check(#sent == 2, "waits for the names of the keys")
names[2] = "Boar Belt of the Boar"
run(1)
check(sent[3] == "search 2", "then searches the key with the wanted name")
a.event("ITEM_SEARCH_RESULTS_UPDATED", owl.itemKey)
check(got == 0, "another suffix's results are not these")
count = 2
a.event("ITEM_SEARCH_RESULTS_UPDATED", boar.itemKey)
check(got == 1 and a.answered, "the item's results are read")
run(40)
check(not gave and #sent == 3, "and nothing more happens")

a = ask(suffixed)
a.event("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", { owl })
run(1)
check(none == 1 and not gave, "only other suffixes on sale")

a = ask({ itemID = 7, name = "Boar Belt" })
a.event("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", {})
run(1)
check(none == 0, "nothing on sale")

-- (a plain item never takes a suffixed listing, even a cheaper one)
a = ask({ itemID = 7, name = "Boar Belt" })
a.event("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", { owl })
run(1)
check(none == 1 and #sent == 1, "a plain item skips another suffix's listing")

local plain = { itemKey = { itemID = 7, itemSuffix = 0 }, minPrice = 5 }
names[0] = "Boar Belt"
a = ask({ itemID = 7, name = "Boar Belt" })
a.event("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", { owl, plain })
run(1)
check(sent[#sent] == "search 0", "and searches its own plain key")
a.answered = true

-- Nothing is asked of the server while Auctionator scans
S.scanning = true
local waiting = ask(suffixed)
run(40)
check(#sent == 0 and not gave, "the lookup waits for the scan")
S.scanning = false
run(1)
check(sent[1] == "browse Boar Belt", "and goes on after it")
waiting.answered = true

-- A scan that starts in the middle of a lookup: it begins again afterwards
more = true
local cut = ask(suffixed)
cut.event("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", { owl })
run(1)
S.scanning = true
run(1)
local asked = #sent
cut.event("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", { boar })
run(1)
check(#sent == asked, "the scan's results are not taken for the answer")
S.scanning, more = false, false
run(1)
check(sent[#sent] == "browse Boar Belt" and not gave, "and the lookup starts over")
cut.answered = true

ready = false
a = ask(suffixed)
run(10)
check(#sent == 0 and not gave, "a throttled server is waited for")
ready = true
run(1)
check(#sent == 1, "and asked when ready")
a.event("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
run(1)
check(#sent == 2, "a dropped request is sent again")
run(30)
check(gave and #sent == 3, "no answer at all: given up")

has, whole, count = true, false, 3
a = ask(suffixed)
a.event("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", { boar })
run(4)
check(got > 0 and not a.answered, "results without an event are read; a partial list waits for more")
whole = true
run(3)
check(a.answered and not gave, "until it is complete")

-- One click to Auctionator's buy page
local onEvent
_G.CreateFrame = function()
    local f = {}
    function f:SetScript(_, fn) onEvent = fn end
    function f:RegisterEvent() end
    function f:UnregisterAllEvents() end
    return f
end
local fired, searched = {}, 0
_G.Auctionator = {
    EventBus = {
        RegisterSource = function() end, UnregisterSource = function() end,
        Fire = function(_, _, name, row) fired[#fired + 1] = { name = name, row = row } end,
    },
    Buying = { Events = { ShowItemBuy = "buy" } },
    Shopping = { Tab = { Events = { BuyScreenShown = "shown" } } },
}
A.Search = function() searched = searched + 1; return true end
names = { [2] = "Boar Belt of the Boar", [3] = "Boar Belt of the Owl" }
check(A.OpenInAuctionator(suffixed) and searched == 1, "Auctionator searches the item")
onEvent(nil, "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", { owl, boar, { itemKey = { itemID = 8, itemSuffix = 0 } } })
run(1)
check(#fired == 2 and fired[1].name == "buy" and fired[1].row == boar and fired[2].name == "shown",
    "then the buy page of exactly that suffix opens, once")
fired = {}
A.OpenInAuctionator(suffixed)
onEvent(nil, "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", { owl })
run(20)
check(#fired == 0, "not on sale: the search results stay")
A.Search = function() return false end
check(not A.OpenInAuctionator(suffixed), "says when Auctionator cannot search")

print(string.format("Shared Upgrade Search Tests finished: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
