-- Auction/Scan.lua: our own scan for players without an auction addon, and the search reading it.
local ROOT = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]tests[/\\][^/\\]*$")) or "."
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, label)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. label) end
end

-- id -> { name, invType, classID, subClassID, score }
local items = {
    [1] = { "Old Helm", "INVTYPE_HEAD", 4, 2, 10 },
    [2] = { "Good Helm", "INVTYPE_HEAD", 4, 2, 20 },
    [5] = { "Linen Cloth", "", 7, 0, 0 },
    [9] = { "Belt", "INVTYPE_WAIST", 4, 2, 7 },
}
local function idOf(link) return tonumber(link) or tonumber(tostring(link):match("item:(%d+)")) end
_G.C_Item = {
    GetItemInfo = function(link)
        local d = items[idOf(link)]
        if not d then return nil end
        return d[1], "|H" .. tostring(link) .. "|h[" .. d[1] .. "]|h", 2, 18, 18, "", "", 1, d[2], 134, 0
    end,
    GetItemInfoInstant = function(link)
        local d = items[idOf(link)]
        if not d then return nil end
        return idOf(link), "", "", d[2], 134, d[3], d[4]
    end,
    RequestLoadItemDataByID = function() end,
}
local now, clock = 100 * 86400, 0
_G.time = function() return now end
_G.GetTime = function() return clock end
_G.debugprofilestop = function() clock = clock + 0.001; return clock * 1000 end
_G.UnitLevel = function() return 20 end
_G.UnitClass = function() return "Rogue", "ROGUE" end
_G.UnitFactionGroup = function() return "Horde" end
_G.GetRealmName = function() return "Realm" end
_G.GetInventoryItemLink = function(_, slot) return slot == 1 and "item:1" or nil end
_G.geterrorhandler = function() return function(e) print("ERROR " .. tostring(e)) end end
local frames = {}
_G.CreateFrame = function()
    local f = { shown = false, scripts = {} }
    function f:SetScript(name, fn) self.scripts[name] = fn end
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:RegisterEvent() end
    function f:UnregisterAllEvents() end
    frames[#frames + 1] = f
    return f
end
_G.PawnGetItemData = function(link) return items[idOf(link)] and { link = link } end
_G.PawnGetSingleValueFromItem = function(item) return 0, items[idOf(item.link)][5] end
_G.PawnGetAllScalesEx = function() return { { Name = "combat", IsVisible = true } } end

local belt = "|cff|Hitem:9::::::::14:1485::1:1:12753:1:28:5239:::::|h[Belt of the Champion]|h|r"
_G.UnitName = function() return "Me" end
-- { itemID, count, buyout, link, complete, owner }
local auctions = {
    { 2, 1, 5000, "|Hitem:2::::::::14:::::|h[Good Helm]|h", true },
    { 2, 1, 4000, "|Hitem:2::::::::14:::::|h[Good Helm]|h", true },
    { 5, 20, 100, "|Hitem:5|h[Linen Cloth]|h", true },
    { 9, 1, 600, belt, false },
    { 2, 1, 0, "|Hitem:2|h[Good Helm]|h", true },
    { 2, 1, 10, "|Hitem:2::::::::14:::::|h[Good Helm]|h", true, "Me" },
}
local held = 0 -- rows the client holds: the answer comes in parts
local asked = 0
_G.C_AuctionHouse = {
    ReplicateItems = function() asked = asked + 1 end,
    GetNumReplicateItems = function() return held end,
    GetReplicateItemInfo = function(i)
        local a = auctions[i + 1]
        return "name", 0, a[2], 2, true, 18, "REQ_LEVEL_ABBR", 0, 0, a[3], 0, nil, nil, a[6], nil, 0, a[1], a[5]
    end,
    GetReplicateItemLink = function(i) return auctions[i + 1][4] end,
}

local settings = {}
local ns = { InitDB = function() return { quests = settings } end, TrackerShare = { C = {} } }
for _, name in ipairs({ "Score.lua", "Finder.lua", "Sources.lua", "Scan.lua" }) do
    assert(addonfile(name))("QuestTrackerPro", ns)
end
local A = ns.Auction
local Scan = A.Scan

-- Keys and links
check(Scan.Key("item:2::::::::14:::::", 2) == "2", "a plain item's key is its ID")
local key = Scan.Key(belt, 9)
check(key == "gr:9:v0x12753" and A.ParseKey(key) == 9, "a bonus ID makes a variant key")
check(Scan.Link(9, "v0x12753") == "item:9::::::::::::1:12753", "and the link is rebuilt from it")
local old = Scan.Key("item:9::::::-41:1234:14", 9)
check(old == "gr:9:nv41" or old == "gr:9:n41", "an old negative suffix is kept")
check(Scan.Link(9, (old:match("([^:]+)$"))) == "item:9::::::-41::::::0", "and goes back into the link")

local shared = Scan.SharedPrices({ ["2"] = 4000, ["gr:9:v0x12753x100"] = 600, ["gr:9:v41x1"] = 7, ["gr:9:n41"] = 8 })
check(shared["2"] == 4000 and shared["9+100+12753"] == 600, "the library gets plain keys and sorted bonus IDs")
check(shared["gr:9:v41x1"] == nil and next(shared, next(shared, next(shared))) == nil, "random suffixes are left out")

check(A.HasPriceSource() and A.CanScan(), "our own scan is a price source")

local submitted
MonraAHData = { Submit = function(prices, at) submitted = { prices = prices, at = at } end }
local ends, beat = {}, {}
Scan.Watch(function(progress, completed) if progress then beat[#beat + 1] = progress else ends[#ends + 1] = completed end end)
check(Scan.Start() and asked == 1, "the scan asks for the whole house once")
check(not Scan.Start(), "not while one runs")
local driver = frames[#frames]
local function spin(steps)
    for _ = 1, steps do
        if not driver.shown then break end
        clock = clock + 0.05
        driver.scripts.OnUpdate()
    end
end
-- the first rows only after 20 seconds, the rest a few seconds later
clock = clock + 20
driver.scripts.OnUpdate()
check(driver.shown, "a slow answer is waited for")
held = 1
driver.scripts.OnEvent(driver, "REPLICATE_ITEM_LIST_UPDATE")
spin(40)
held = #auctions
spin(2000)
check(ends[1] == true, "the scan completes")
check(submitted and submitted.at and submitted.prices["2"] == 4000, "the finished scan goes to the library")
local db = Scan.Database()
check(db["2"] and db["2"].m == 4000, "the cheapest buyout, bids without one ignored")
check(db["5"] and db["5"].m == 5, "anything else is kept too, per piece")
check(Scan.Levels()[2] == 18 and Scan.Levels()[5] == nil, "the level each piece of gear requires is kept")
check(Scan.Price("|Hitem:2::::::::14:::::|h[Good Helm]|h") == 4000 and Scan.Price("item:5") == 5, "any item's price")
check(Scan.Price(belt) == 600 and Scan.Price("item:9") == nil, "a variant is only answered by itself")
check(db["gr:9:v0x12753"] and db["gr:9:v0x12753"].l == "item:9::::::::::::1:12753",
    "an item whose data never completes is still taken in the end")
check(Scan.Status() == nil, "nothing to say after the scan")

-- The search reads it
local result
local finder
A.Find(function() end, function(job, how) result = { job = job, how = how } end)
finder = frames[#frames]
for _ = 1, 2000 do
    if not finder.shown then break end
    clock = clock + 0.05
    finder.scripts.OnUpdate()
end
check(result and result.how == "done" and not result.job.empty, "the search finishes on our prices")
local byID = {}
for _, item in ipairs(result and result.job.found or {}) do byID[item.itemID] = item end
check(byID[2] and byID[2].price == 4000 and byID[9] and byID[9].link == "item:9::::::::::::1:12753",
    "upgrades from our own scan, the variant with its own link")

-- Two suffixes of one name are told apart by their bonus IDs.
local wanted = "item:9::::::::::::1:12729"
check(Scan.SameVariant(wanted, "|Hitem:9::::::::14:1485::1:2:12729:999:1:28:5|h[x]|h"), "the scored variant")
check(not Scan.SameVariant(wanted, "|Hitem:9::::::::14:1485::1:1:12688|h[x]|h"), "another of the same name")

-- A request the server ignores is given up and starts no cooldown (the rows of the last scan the
-- client still holds are no answer).
now = now + 1000
check(Scan.Start(), "scanning once more")
clock = clock + 45
driver.scripts.OnUpdate()
check(ends[#ends] == false, "no answer: dropped")

-- An error while reading ends the scan.
local info = C_AuctionHouse.GetReplicateItemInfo
C_AuctionHouse.GetReplicateItemInfo = function() error("boom") end
local handler = _G.geterrorhandler
_G.geterrorhandler = function() return function() end end
Scan.Start()
driver.scripts.OnEvent(driver, "REPLICATE_ITEM_LIST_UPDATE")
spin(200)
check(ends[#ends] == false and not driver.shown, "a broken answer does not leave it scanning")
C_AuctionHouse.GetReplicateItemInfo, _G.geterrorhandler = info, handler

-- The server refuses the whole list: the house is browsed page by page instead.
do
    local AH, sent, more, full = C_AuctionHouse, 0, 0, false
    local told = {}
    ns.say = function(text) told[#told + 1] = text end
    local hadL = ns.L
    ns.L = setmetatable({}, { __index = function(_, k) return k end })
    local rows = { { itemKey = { itemID = 5, itemSuffix = 0 }, minPrice = 3, totalQuantity = 10 },
        { itemKey = { itemID = 9, itemSuffix = 0 }, minPrice = 700, totalQuantity = 1 } }
    AH.SendBrowseQuery = function() sent = sent + 1 end
    AH.RequestMoreBrowseResults = function() more = more + 1 end
    AH.GetBrowseResults = function() return { rows[1] } end
    AH.HasFullBrowseResults = function() return full end
    now = now + 1000
    local before = asked
    check(Scan.Start(), "asking for the whole list first")
    clock = clock + 45
    driver.scripts.OnUpdate()
    spin(1)
    check(asked == before + 1 and sent == 1, "no answer: browsing starts")
    driver.scripts.OnEvent(driver, "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
    spin(1)
    check(Scan.Status() == "AU_SCAN_PAGES", "it says which page it is on")
    local beats = #beat
    spin(60)
    check(#beat > beats, "and tells every second while it waits")
    check(more == 1, "the next page is asked for")
    full = true
    driver.scripts.OnEvent(driver, "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", { rows[2] })
    local db = Scan.Database()
    check(ends[#ends] == true and db["5"].m == 3 and db["9"].m == 700, "the pages become the scan")
    check(db["gr:9:v0x12753"] and db["gr:9:v0x12753"].m >= 700, "a known variant of a listed item is kept")
    check(Scan.Levels()[2] == 18 and told[#told] == "AU_SCAN_BROWSED", "levels kept, said")

    account = QuestTrackerProNodes.ahScan
    account.tried = now - 200
    full, before = false, asked
    check(Scan.Start(), "again, soon after an answer")
    spin(1)
    check(asked == before and sent == 2, "browsing at once")
    spin(400)
    check(ends[#ends] == false and told[#told] == "AU_SCAN_NO_ANSWER" and Scan.Database()["5"].m == 3,
        "a page that never comes: dropped, the prices stay")
    AH.SendBrowseQuery, AH.RequestMoreBrowseResults, AH.GetBrowseResults, AH.HasFullBrowseResults = nil, nil, nil, nil
    account.tried, ns.say, ns.L = nil, nil, hadL
end

-- Closing the auction house drops the scan, the old prices stay.
now = now + 1000
check(Scan.Start(), "scanning again after the wait")
driver.scripts.OnEvent(driver, "AUCTION_HOUSE_CLOSED")
check(ends[#ends] == false and Scan.Database()["5"].m == 3, "a dropped scan keeps the old prices")

-- Picked as the scanner over Auctionator: our scan and our prices, though Auctionator is there.
local mine, started = false, 0
ns.Conflicts = { Mine = function(feature) return mine and feature == "ahScan" end }
check(not A.OwnScanner() and not A.AutoScan(), "not picked: no scan by itself")
mine = true
now = now + 4000
local realStart = Scan.Start
Scan.Start = function() started = started + 1 return true end
check(A.OwnScanner() and A.AutoScan() and started == 1, "picked: an old scan is made again at the auction house")
Scan.Start, mine, ns.Conflicts = realStart, false, nil
now = now - 4000

-- Opening the tab reads the house, unless a scan did so lately; prices that come with an addon do not count.
do
    local started = 0
    local realStart, realOpen = Scan.Start, A.HouseOpen
    Scan.Start = function() started = started + 1 return true end
    A.HouseOpen = function() return true end
    _G.MonraAHData = { Prices = function() return { ["5"] = 1 }, now end }
    local _, at = Scan.Database()
    local real = now
    now = at + 60
    check(not A.ScanOnOpen() and started == 0, "scanned a minute ago: not again")
    now = at + 4000
    check(A.ScanOnOpen() and started == 1, "an old scan is made again, whatever an addon ships")
    A.HouseOpen = function() return false end
    check(not A.ScanOnOpen() and started == 1, "not with the auction house closed")
    Scan.Start, A.HouseOpen, _G.MonraAHData, now = realStart, realOpen, nil, real
end

-- Gear in the bags is the gear to beat.
_G.C_Container = {
    GetContainerNumSlots = function(bag) return bag == 0 and 2 or 0 end,
    GetContainerItemLink = function(_, slot) return slot == 1 and "item:2" or slot == 2 and "item:5" or nil end,
}
check(A.BagSignature() == "item:2", "only gear is read from the bags")
result = nil
A.Forget()
A.Find(function() end, function(job, how) result = { job = job, how = how } end)
for _ = 1, 2000 do
    if not finder.shown then break end
    clock = clock + 0.05
    finder.scripts.OnUpdate()
end
local listed = {}
for _, item in ipairs(result and result.job.found or {}) do listed[item.itemID] = true end
check(result and result.how == "done" and not listed[2] and listed[9], "no auction of what the bags already hold")
local head = result and result.job.worn[1]
check(head and head.bag and head.link == "item:2", "and the list says it is in the bags")

print(("Auction Scan Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
