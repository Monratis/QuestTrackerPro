-- Auction/Score.lua and Auction/Finder.lua: the upgrades found in Auctionator's database, scored by Pawn or
-- GearQuest against what is worn.
local ROOT = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]tests[/\\][^/\\]*$")) or "."
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, label)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. label) end
end

-- id -> { name, invType, classID, subClassID, level, score }
local items = {
    [1] = { "Old Helm", "INVTYPE_HEAD", 4, 2, 18, 10 },
    [2] = { "Good Helm", "INVTYPE_HEAD", 4, 2, 18, 20 },
    [3] = { "Cheap Helm", "INVTYPE_HEAD", 4, 1, 18, 13 },
    [4] = { "Worse Helm", "INVTYPE_HEAD", 4, 2, 18, 5 },
    [5] = { "Linen Cloth", "", 7, 0, 1, 0 },
    [6] = { "High Helm", "INVTYPE_HEAD", 4, 2, 60, 99 },
    [7] = { "Gone Helm", "INVTYPE_HEAD", 4, 2, 18, 50 },
    [8] = { "Staff", "INVTYPE_2HWEAPON", 2, 10, 18, 30 },
    [9] = { "Boar Belt", "INVTYPE_WAIST", 4, 2, 18, 7 },
    [10] = { "Sword", "INVTYPE_WEAPON", 2, 7, 18, 12 },
    [11] = { "Dagger", "INVTYPE_WEAPON", 2, 15, 18, 8 },
}
local function idOf(link) return tonumber(link) or tonumber(tostring(link):match("item:(%d+)")) end

_G.C_Item = {
    GetItemInfo = function(link)
        assert(type(link) ~= "table", "GetItemInfo takes a link or an ID")
        local d = items[idOf(link)]
        if not d then return nil end
        return d[1], "|Hitem:" .. idOf(link) .. "|h[" .. d[1] .. "]|h", 2, d[5], d[5], "", "", 1, d[2], 134, 0
    end,
    GetItemInfoInstant = function(link)
        local d = items[idOf(link)]
        if not d then return nil end
        return idOf(link), "", "", d[2], 134, d[3], d[4]
    end,
}
local now, clock = 100 * 86400, 0
_G.time = function() return now end
_G.GetTime = function() return clock end
_G.debugprofilestop = function() clock = clock + 0.001; return clock * 1000 end
_G.UnitLevel = function() return 20 end
_G.UnitClass = function() return "Rogue", "ROGUE" end
_G.CanDualWield = function() return true end
_G.GetMoney = function() return 100000 end
local worn = { [1] = "item:1", [16] = "item:10" }
_G.GetInventoryItemLink = function(_, slot) return worn[slot] end
_G.geterrorhandler = function() return function(e) print("ERROR " .. tostring(e)) end end
local driver
_G.CreateFrame = function()
    local f = { shown = false }
    function f:SetScript(_, fn) self.update = fn end
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    driver = f
    return f
end

_G.PawnGetItemData = function(link) return items[idOf(link)] and { link = link } end
_G.PawnGetSingleValueFromItem = function(item) return items[idOf(item.link)][6] + 1, items[idOf(item.link)][6] end
_G.PawnGetAllScalesEx = function()
    return { { Name = "hidden", IsVisible = false }, { Name = "combat", LocalizedName = "Combat", IsVisible = true } }
end

local seen, gone = { h = { ["100"] = 1 } }, { h = { ["90"] = 1 } }
local function row(price, day) return { m = price, h = (day or seen).h } end
_G.Auctionator = {
    API = { v1 = {} },
    Constants = { SCAN_DAY_0 = 0 },
    Utilities = { SuffixBonusIDs = { [1234] = 7 } },
    Database = { db = {
        ["2"] = row(5000), ["3"] = row(100), ["4"] = row(10), ["5"] = row(10), ["6"] = row(10),
        ["7"] = row(10, gone), ["8"] = row(900), ["9"] = row(50), ["gr:9:7"] = { m = 60, h = seen.h, l = { ["100"] = 60 } }, ["11"] = row(70),
        ["p:1"] = row(1),
    } },
}

local settings = {}
local ns = { InitDB = function() return { quests = settings } end, TrackerShare = { C = {} } }
assert(addonfile("Score.lua"))("QuestTrackerPro", ns)
assert(addonfile("Finder.lua"))("QuestTrackerPro", ns)
local A = ns.Auction

-- Keys
check(A.ParseKey("123") == 123, "a plain key")
local id, suffix = A.ParseKey("gr:9:7")
check(id == 9 and suffix == "7", "a suffix key")
check(A.ParseKey("p:1") == nil and A.ParseKey("g:5:60") == nil, "other keys are not items to wear")

-- Scales
check(A.HasPriceSource() and #A.Engines() == 1, "Auctionator and Pawn are there")
local scale, scales = A.Scale()
check(scale.id == "combat" and #scales == 1, "only Pawn's visible scales, the first one picked")

local result
local function find()
    result = nil
    local job = A.Find(function() end, function(done, how) result = how; result = { how = how, job = done } end)
    local guard = 0
    while driver.shown and guard < 10000 do
        guard = guard + 1
        clock = clock + 0.01
        driver.update()
    end
    return job
end

find()
check(result and result.how == "done", "the search finishes")
local byID = {}
for _, item in ipairs(result.job.found) do byID[item.itemID] = item end
check(byID[2] and byID[2].delta == 10 and math.abs(byID[2].pct - 10 / 11) < 1e-9,
    "a better helm: its gain over an ordinary worn piece (the helm 10, the sword 12), not over the helm alone")
check(byID[3] and byID[3].delta == 3, "a slightly better helm")
check(not byID[4] and not byID[5] and not byID[6] and not byID[7],
    "worse, not gear, too high a level and no longer seen are left out")
check(byID[9] and byID[9].suffix == "7" and byID[9].link:find(":1:1234", 1, true) and byID[9].price == 60,
    "a suffixed item comes by its suffix key, not the plain one")
check(byID[8] and byID[8].delta == 18, "a two-hander is measured against both hands")
check(byID[11] and byID[11].delta == 8 and byID[11].pct == nil, "a dagger for the empty off hand")
check(result.job.age == 0, "scanned today")

-- Without any addon's prices the ones Monra - Libraries ships are searched, variants by their bonus IDs.
do
    local kept, prices = _G.Auctionator, { ["2"] = 4200, ["9+12754"] = 77 }
    _G.Auctionator = nil
    _G.MonraAHData = { Prices = function() return prices, now - 3600 end }
    A.Scan = { Supported = function() return false end, Database = function() end,
        Link = function(id, token) return "item:" .. id .. ":" .. token end }
    A.Day = function() return math.floor(now / 86400) end
    A.Forget()
    check(A.HasPriceSource(), "shipped prices are a price source")
    find()
    local shippedByID = {}
    for _, item in ipairs(result.job.found) do shippedByID[item.itemID] = item end
    check(result.how == "done" and shippedByID[2] and shippedByID[2].price == 4200, "found among the shipped prices")
    check(shippedByID[9] and shippedByID[9].link == "item:9:v0x12754" and shippedByID[9].price == 77,
        "a shipped variant is scored by its own link")
    -- A scan of ours that saw only some items: the rest still comes from those prices, and the newer price wins.
    local own = { ["2"] = { m = 3900, h = { [tostring(math.floor(now / 86400))] = true } } }
    local when = now - 60
    A.Scan.Database = function() return own, when end
    A.Forget()
    find()
    local joined = {}
    for _, item in ipairs(result.job.found) do joined[item.itemID] = item end
    check(joined[2] and joined[2].price == 3900, "our newer price counts")
    check(joined[9] and joined[9].price == 77, "what our scan did not see is not lost")
    own, when = { ["2"] = own["2"] }, now - 7200 -- (another scan: another table, as Scan.Database makes)
    A.Forget()
    find()
    joined = {}
    for _, item in ipairs(result.job.found) do joined[item.itemID] = item end
    check(joined[2] and joined[2].price == 4200, "prices read after our scan win over it")

    -- A scan days old adds nothing to newer prices: what only it saw may be long sold.
    own, when = { ["3"] = { m = 1, h = { [tostring(math.floor(now / 86400) - 20)] = true } } }, now - 20 * 86400
    A.Forget()
    find()
    for _, item in ipairs(result.job.found) do check(item.itemID ~= 3, "an old scan's auction is not listed") end

    _G.Auctionator, _G.MonraAHData, A.Scan, A.Day = kept, nil, nil, nil
    A.Forget()
    find()
end

-- A search a day later records a few items under the new day: the scan of the day before still counts.
check(A.ScanDay({ [100] = 500, [101] = 3 }) == 100 and A.ScanDay({ [100] = 500, [101] = 400 }) == 101,
    "a handful of items looked up later is not a new scan")
local db = _G.Auctionator.Database.db
for i = 100, 130 do db[tostring(i)] = row(5) end
db["2"] = { m = 4000, h = { ["101"] = 4000 } }
now = 101 * 86400
find()
local again = {}
for _, item in ipairs(result.job.found) do again[item.itemID] = item end
check(again[2] and again[2].price == 4000 and again[3] and result.job.age == 1, "searched today, scanned yesterday")

-- GearQuest keeps ranged attack power apart from melee.
check(A.WeighStats({ ITEM_MOD_RANGED_ATTACK_POWER_SHORT = 10 }, { classID = 4 }, { ap = 1 }) == 0,
    "ranged attack power is nothing without its own weight")

-- Pawn keeps no record of an item without stats: a worn one scores nothing and does not stop the search.
local pawnData = _G.PawnGetItemData
_G.PawnCanItemHaveStats = function(link) return idOf(link) ~= 1 end
_G.PawnGetItemData = function(link) if idOf(link) ~= 1 then return pawnData(link) end end
find()
check(result.how == "done" and result.job.worn[1].score == 0, "a worn item without stats scores nothing")
_G.PawnCanItemHaveStats = function() return true end
find()
check(result.how == "done" and result.job.worn[1].score == 0, "a worn item Pawn never reads does not stop the search")
_G.PawnGetItemData, _G.PawnCanItemHaveStats = pawnData, nil
find()

-- What the list shows
local function options(over)
    local o = { minGain = 0, topN = 0, hands = "any" }
    for k, v in pairs(over or {}) do o[k] = v end
    return o
end
local function head(groups)
    for _, g in ipairs(groups) do
        if g.group == "INVTYPE_HEAD" then return g.items end
    end
    return {}
end
local rows = head(A.Rows(result.job.found, options()))
check(#rows == 2 and rows[1].itemID == 2 and rows[1].best and rows[2].value, "best upgrade first, best value marked")
check(#head(A.Rows(result.job.found, options({ maxPrice = 500 }))) == 1, "the price limit")
check(#head(A.Rows(result.job.found, options({ minGain = 50 }))) == 1, "the least upgrade")
check(#head(A.Rows(result.job.found, options({ armorOnly = 2 }))) == 1, "cloth is left out for leather wearers")
check(#head(A.Rows(result.job.found, options({ topN = 1 }))) == 1, "top 1")
local marked = head(A.Rows(result.job.found, options({ only = "value", topN = 1 })))
check(#marked == 1 and marked[1].value, "only the best value, whatever the count per slot says")
marked = head(A.Rows(result.job.found, options({ only = "best" })))
check(#marked == 1 and marked[1].itemID == 2, "only the best upgrade")
for _, g in ipairs(A.Rows(result.job.found, options({ only = "both" }))) do
    check(#g.items == 1 and g.items[1].best and g.items[1].value, "only what is both, in " .. g.group)
end
check(#head(A.Rows(result.job.found, options({ only = "both" }))) == 0, "a slot with nothing so marked is left out")
for _, g in ipairs(A.Rows(result.job.found, options({ hands = "two" }))) do
    if g.group == "INVTYPE_WEAPON" then check(#g.items == 1 and g.items[1].itemID == 8, "two-hand only") end
end
check(A.BestArmor("WARRIOR", 20) == 3 and A.BestArmor("WARRIOR", 40) == 4 and A.BestArmor("MAGE", 40) == 1,
    "the armor kind by level")

-- Comparing
local w = { [11] = { score = 5, itemID = 20 }, [12] = { score = 8, itemID = 21 } }
local delta = A.Compare({ invType = "INVTYPE_FINGER", score = 9, itemID = 22 }, w, false)
check(delta == 4, "a ring replaces the weaker one")
delta = A.Compare({ invType = "INVTYPE_FINGER", score = 9, itemID = 21 }, w, false)
check(delta == 4, "a second copy bought at auction fills the weaker slot")
delta = A.Compare({ invType = "INVTYPE_FINGER", score = 9, itemID = 21, questID = 5 }, w, false)
check(delta == 1, "a quest pays out once: its copy only replaces the first")
local tooltips = _G.C_TooltipInfo
_G.C_TooltipInfo = { GetHyperlink = function() return { lines = { { leftText = "Ring" }, { leftText = "Unique-Equipped" } } } end }
delta = A.Compare({ invType = "INVTYPE_FINGER", score = 9, itemID = 21, link = "item:21" }, w, false)
check(delta == 1, "a unique ring is not worn twice")
_G.C_TooltipInfo = tooltips
w = { [16] = { score = 30, itemID = 30, invType = "INVTYPE_2HWEAPON" } }
check(A.Compare({ invType = "INVTYPE_SHIELD", score = 40, itemID = 31 }, w, false) == nil,
    "no off hand beside a two-hander")
local d, _, note = A.Compare({ invType = "INVTYPE_WEAPON", score = 35, itemID = 32 }, w, false)
check(d == 5 and note == "offhand", "a one-hander for a two-hander says the off hand is left empty")

-- GearQuest's sum
local weights = { agi = 2, crit = 10, sp = 1, heal = 0, sp_from_heal = 3 }
local sum = A.WeighStats({ ITEM_MOD_AGILITY_SHORT = 5, ITEM_MOD_CRIT_RATING_SHORT = 14 },
    { classID = 4, subClassID = 1, invType = "INVTYPE_HEAD" }, weights, 0, 0, { Cloth = 0.5 })
check(sum == 10, "stats times weights, a percent of crit, and the armor share")
sum = A.WeighStats({ ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 10 },
    { classID = 2, invType = "INVTYPE_WEAPON" }, weights, 3, 1)
check(sum == 30, "a weapon by its damage per second")

-- The upgrade window: quest rewards work without Auctionator, and what was on sale is kept between its searches
local function window()
    result = nil
    A.Find(function() end, function(done, how) result = { how = how, job = done } end,
        { reuse = true, quests = function() return { { itemID = 2, questID = 5, steps = 0 } } end })
    local guard = 0
    while driver.shown and guard < 10000 do
        guard = guard + 1
        clock = clock + 0.01
        driver.update()
    end
end
local auctionator = _G.Auctionator
_G.Auctionator = nil
A.Forget()
window()
check(result.how == "done" and #result.job.found == 0 and result.job.empty and #result.job.questFound == 1,
    "without Auctionator the quest rewards are still compared")
_G.Auctionator = auctionator
window()
local before = #result.job.found
check(before > 0 and #result.job.questFound == 1, "nothing empty was kept: the auctions show once Auctionator is there")
local function foundByID()
    local out = {}
    for _, item in ipairs(result.job.found) do out[item.itemID] = item end
    return out
end
local shown = foundByID()[2]
auctionator.Database.db["2"].m = 7
auctionator.Database.db["3"] = nil
window()
check(foundByID()[2].price == 7 and not foundByID()[3], "kept candidates take today's prices, sold out ones go")
check(shown.price ~= 7 and foundByID()[2] ~= shown, "a new search does not write into the list on the screen")
before = #result.job.found
worn[1] = "item:2"
window()
check(#result.job.found < before and #result.job.questFound == 0, "a change of gear compares again")
A.Forget()
window()
for _, item in ipairs(result.job.found) do check(item.itemID ~= 2, "a new scan drops what was kept") end
worn[1] = "item:1"

-- Scores kept between sessions: what is known to be no upgrade is not even asked about
local weightsNow = { Agility = 1 }
_G.PawnGetAllStatValues = function() return weightsNow end
local asked = {}
local getInfo = _G.C_Item.GetItemInfo
_G.C_Item.GetItemInfo = function(link)
    asked[idOf(link)] = true
    return getInfo(link)
end
for _, key in ipairs({ "2", "4", "6" }) do _G.Auctionator.Database.db[key] = { m = 10, h = { ["101"] = 1 } } end
A.ForgetScores()
A.Forget()
find()
local first, stored = #result.job.found, settings.upgradeScores
check(stored and stored.items["item:4"] and not stored.items["item:6"],
    "scores are kept for wearable items, unwearable items are skipped without scoring")
asked = {}
A.ForgetScores() -- (as after a relog: nothing but the saved variables)
A.Forget()
find()
check(#result.job.found == first and not asked[4] and asked[2],
    "a known item that is no upgrade is not asked about again, an upgrade is")
weightsNow = { Agility = 2 }
find()
check(settings.upgradeScores ~= stored and asked[4], "changed weights drop what was kept")
_G.C_Item.GetItemInfo, _G.PawnGetAllStatValues = getInfo, nil

-- A shield is not what a one-hand weapon replaces
w = { [16] = { score = 30, itemID = 30, invType = "INVTYPE_WEAPON" },
    [17] = { score = 5, itemID = 31, invType = "INVTYPE_SHIELD" } }
check(A.Compare({ invType = "INVTYPE_WEAPON", score = 20, itemID = 32 }, w, true) == -10,
    "a one-hander is measured against the weapon, not the shield")

-- Nothing to score with
_G.PawnGetAllScalesEx = function() return {} end
find()
check(result.how == "no_scale", "no visible scale")

-- Items the client does not have yet are asked for a few per frame, not all at once
_G.PawnGetAllScalesEx = function() return { { Name = "combat", IsVisible = true } } end
local known = _G.C_Item.GetItemInfo
local misses, worst = 0, 0
_G.C_Item.GetItemInfo = function(link)
    if idOf(link) >= 100 then misses = misses + 1; return nil end
    return known(link)
end
for i = 100, 200 do items[i] = { "Late", "INVTYPE_HEAD", 4, 2, 18, 1 } end
for i = 100, 200 do db[tostring(i)] = { m = 5, h = { ["101"] = 5 } } end
A.Forget()
do
    result = nil
    A.Find(function() end, function(done, how) result = { how = how, job = done } end)
    local guard = 0
    while driver.shown and guard < 10000 do
        guard = guard + 1
        misses = 0
        clock = clock + 0.01
        driver.update()
        worst = math.max(worst, misses)
    end
end
check(result and result.job.unread == 101 and worst > 0 and worst <= 50,
    "unknown items are asked for at most fifty a frame, got " .. worst)
_G.C_Item.GetItemInfo = known

-- An item the server never answers for is waited for twice, then left out at once
_G.C_Item.GetItemInfo = function(link)
    if idOf(link) == 701 then return nil end
    return known(link)
end
items[701] = { "Silent Helm", "INVTYPE_HEAD", 4, 2, 18, 20 }
_G.C_Item.IsItemDataCachedByID = function(id) return id ~= 701 end
do
    local saved = _G.Auctionator.Database.db
    _G.Auctionator.Database.db = { ["701"] = { m = 5, h = { ["101"] = 5 } }, ["2"] = { m = 5, h = { ["101"] = 5 } } }
    A.Forget()
    for turn = 1, 3 do
        local began = clock
        find()
        check(result.job.unread == 1, "the silent item counts as unread, search " .. turn)
        check(result.job.late == (turn < 3 and 1 or 0), "and is waited for only twice, search " .. turn)
        if turn == 3 then check(clock - began < 2, "the third search does not wait for it") end
    end
    _G.Auctionator.Database.db = saved
end
_G.C_Item.GetItemInfo, _G.C_Item.IsItemDataCachedByID = known, nil

-- Auctionator's scan, as the tab follows it
local listener, names
_G.Auctionator.EventBus = { Register = function(_, l, n) listener, names = l, n end }
_G.Auctionator.IncrementalScan = { Events = { ScanStart = "i_start", ScanProgress = "i_progress",
    ScanComplete = "i_done", ScanFailed = "i_failed" } }
_G.Auctionator.FullScan = nil
local seen = "none"
A.WatchScan(function(progress) seen = progress end)
check(#names == 4, "every scan event is followed")
listener:ReceiveEvent("i_start")
check(seen == 0, "a scan starts at nothing")
listener:ReceiveEvent("i_progress", 0.4)
check(seen == 0.4, "the progress is passed on")
listener:ReceiveEvent("i_done")
check(seen == nil, "the end of the scan")

-- Red on the tooltip: not for this character
local white, red = { r = 1, g = 1, b = 1 }, { r = 1, g = 0.125, b = 0.125 }
local tip
_G.C_TooltipInfo = { GetHyperlink = function() return { lines = tip } end }
tip = { { leftText = "Helm", leftColor = white }, { leftText = "Head", leftColor = white, rightText = "Cloth", rightColor = white } }
check(A.Wearable("item:2"), "nothing red: wearable")
tip[2].rightColor = red
check(not A.Wearable("item:2"), "a kind the character cannot wear")
tip = { { leftText = "Helm", leftColor = white }, { leftText = "Classes: Priest", leftColor = red } }
check(not A.Wearable("item:2"), "another class only")

-- Ordinary bags are ignored; quivers and ammo only for a hunter's ranged weapon
items[500] = { "Big Bag", "INVTYPE_BAG", 1, 0, 1, 0 }
items[501] = { "Sharp Arrow", "INVTYPE_NON_EQUIP_IGNORE", 6, 2, 1, 0 }
items[502] = { "Heavy Shot", "INVTYPE_NON_EQUIP_IGNORE", 6, 3, 1, 0 }
items[503] = { "Bow", "INVTYPE_RANGED", 2, 2, 1, 1 }
items[504] = { "Old Arrow", "INVTYPE_NON_EQUIP_IGNORE", 6, 2, 1, 0 }
items[506] = { "Quick Quiver", "INVTYPE_QUIVER", 11, 2, 1, 0 }
for _, id in ipairs({ 500, 501, 502, 506 }) do db[tostring(id)] = { m = 5, h = { ["101"] = 5 } } end
local tips = { [500] = "10 Slot Bag", [501] = "Adds 7.5 damage per second", [502] = "Adds 9 damage per second",
    [504] = "Adds 5 damage per second", [506] = "12 Slot Quiver" }
_G.C_TooltipInfo = { GetHyperlink = function(link)
    return { lines = { { leftText = "x", leftColor = white }, { leftText = tips[idOf(link)] or "", leftColor = white } } }
end }
worn[18], worn[0], worn[31] = "item:503", "item:504", "item:505"
items[505] = { "Small Bag", "INVTYPE_BAG", 1, 0, 1, 0 }
_G.C_Container = { ContainerIDToInventoryID = function(bag) return 30 + bag end,
    GetContainerNumSlots = function() return 6 end }
local function extras()
    A.Forget()
    find()
    local out = {}
    for _, item in ipairs(result.job.found) do out[item.itemID] = item end
    return out
end
local mine = extras()
check(not mine[500], "ordinary bags are not listed for a rogue")
check(not mine[501] and not mine[502] and not mine[506], "no ammo or quiver for a rogue")
_G.UnitClass = function() return "Hunter", "HUNTER" end
mine = extras()
check(not mine[500], "ordinary bags are not listed for a hunter either")
check(mine[501] and mine[501].delta == 2.5, "better arrows for a hunter with a bow")
check(mine[506] and mine[506].delta == 12, "quiver for a hunter with a bow")
check(not mine[502], "no bullets for a bow")
check(A.WornFor(mine[501], result.job.worn).itemID == 504, "arrows are measured against the worn ones")
check(A.WornFor(mine[506], result.job.worn) == nil, "no quiver carried: nothing worn")
-- the ammo slot gives an id but no link
local linkOf, ammoLink = _G.GetInventoryItemLink, worn[0]
worn[0] = nil
_G.GetInventoryItemID = function(_, slot) return slot == 0 and 504 or nil end
mine = extras()
check(mine[501] and mine[501].delta == 2.5 and mine[501].pct == 0.5, "ammo read by its id")
_G.GetInventoryItemID, worn[0] = nil, ammoLink
check(linkOf == _G.GetInventoryItemLink)
-- a thrown weapon is never a hunter's ranged upgrade
check(A.Compare({ invType = "INVTYPE_THROWN", score = 99, itemID = 1 }, {}, false) == nil, "no thrown for a hunter")
_G.UnitClass = function() return "Rogue", "ROGUE" end
check(A.Compare({ invType = "INVTYPE_THROWN", score = 99, itemID = 1 }, {}, false) == 99, "thrown for a rogue")
worn[18], worn[0], worn[31] = nil, nil, nil
_G.C_TooltipInfo, _G.C_Container = nil, nil

-- Input filtering & deduplication: shields/relics/offhands, unwearable items not scored, suffixes grouped per itemID
items[600] = { "Tower Shield", "INVTYPE_SHIELD", 4, 6, 18, 50 }
items[601] = { "Libram of Hope", "INVTYPE_RELIC", 4, 7, 18, 50 }
items[602] = { "Offhand Shiv", "INVTYPE_WEAPONOFFHAND", 2, 15, 18, 50 }
items[603] = { "High Suffixed", "INVTYPE_HEAD", 4, 2, 60, 99 }
local origDB = _G.Auctionator.Database.db
local origBonuses = _G.Auctionator.Utilities.SuffixBonusIDs
local origReqLoad = _G.C_Item.RequestLoadItemDataByID
local origPawnData = _G.PawnGetItemData
local origGetInfo = _G.C_Item.GetItemInfo

_G.Auctionator.Utilities.SuffixBonusIDs = { [1234] = 7, [1235] = 8, [1236] = 9, [1237] = 10, [1238] = 11 }
local scoredIDs, infoCalls, loadCalls = {}, {}, {}
_G.PawnGetItemData = function(link)
    local id = idOf(link)
    if id then scoredIDs[id] = (scoredIDs[id] or 0) + 1 end
    return origPawnData(link)
end
_G.C_Item.GetItemInfo = function(link)
    local id = idOf(link)
    if id then infoCalls[id] = (infoCalls[id] or 0) + 1 end
    return origGetInfo(link)
end
_G.C_Item.RequestLoadItemDataByID = function(id)
    loadCalls[id] = (loadCalls[id] or 0) + 1
end

_G.Auctionator.Database.db = {
    ["2"] = { m = 10, h = { ["101"] = 1 } },
    ["600"] = { m = 10, h = { ["101"] = 1 } },
    ["601"] = { m = 10, h = { ["101"] = 1 } },
    ["602"] = { m = 10, h = { ["101"] = 1 } },
    ["gr:603:7"] = { m = 10, h = { ["101"] = 1 } },
    ["gr:603:8"] = { m = 10, h = { ["101"] = 1 } },
    ["gr:603:9"] = { m = 10, h = { ["101"] = 1 } },
    ["gr:603:10"] = { m = 10, h = { ["101"] = 1 } },
    ["gr:603:11"] = { m = 10, h = { ["101"] = 1 } },
}
A.ForgetScores()
A.Forget()
find()
check(not scoredIDs[600] and not scoredIDs[601] and not scoredIDs[603],
    "shield, relic and unwearable level-60 suffixes are never scored for a level-20 rogue")
check((infoCalls[600] or 0) == 0 and (infoCalls[601] or 0) == 0,
    "shield and relic are dropped before GetItemInfo")
check((infoCalls[603] or 0) == 1, "level-60 suffixed item checks base GetItemInfo once across all suffixes")
local byFound = {}
for _, item in ipairs(result.job.found) do byFound[item.itemID] = item end
check(byFound[602] ~= nil, "offhand weapon is considered for a level-20 dual-wielding rogue")

-- Wearing a two-hander, an off hand is still read: it may be half of a set. A shield still is not, for a rogue.
worn[16] = "item:8"
scoredIDs, infoCalls = {}, {}
A.ForgetScores()
A.Forget()
find()
check(scoredIDs[602] and (infoCalls[600] or 0) == 0,
    "with a two-hander the off-hand weapon is scored for a set, the shield is not asked about")
worn[16] = "item:10"

-- Mage drops offhand weapons, shields and relics at input; Warrior keeps shields; Paladin keeps libram
_G.UnitClass = function() return "Mage", "MAGE" end
scoredIDs, infoCalls = {}, {}
A.ForgetScores()
A.Forget()
find()
check((infoCalls[600] or 0) == 0 and (infoCalls[601] or 0) == 0 and (infoCalls[602] or 0) == 0,
    "mage filters shields, relics and offhand weapons before GetItemInfo")

_G.UnitClass = function() return "Warrior", "WARRIOR" end
A.ForgetScores()
A.Forget()
find()
byFound = {}
for _, item in ipairs(result.job.found) do byFound[item.itemID] = item end
check(byFound[600] ~= nil and byFound[601] == nil, "warrior keeps shield and drops paladin libram")

_G.UnitClass = function() return "Paladin", "PALADIN" end
A.ForgetScores()
A.Forget()
find()
byFound = {}
for _, item in ipairs(result.job.found) do byFound[item.itemID] = item end
check(byFound[601] ~= nil and byFound[600] ~= nil, "paladin keeps libram and shield")

-- Uncached base item with many suffixes only asks RequestLoadItemDataByID once per itemID
_G.UnitClass = function() return "Rogue", "ROGUE" end
items[700] = { "Uncached Helm", "INVTYPE_HEAD", 4, 2, 18, 20 }
_G.Auctionator.Database.db = {
    ["gr:700:7"] = { m = 10, h = { ["101"] = 1 } },
    ["gr:700:8"] = { m = 10, h = { ["101"] = 1 } },
    ["gr:700:9"] = { m = 10, h = { ["101"] = 1 } },
    ["gr:700:10"] = { m = 10, h = { ["101"] = 1 } },
    ["gr:700:11"] = { m = 10, h = { ["101"] = 1 } },
}
loadCalls, infoCalls = {}, {}
_G.C_Item.GetItemInfo = function(link)
    local id = idOf(link)
    if id then infoCalls[id] = (infoCalls[id] or 0) + 1 end
    if id == 700 then return nil end
    return origGetInfo(link)
end
A.ForgetScores()
A.Forget()
find()
check((loadCalls[700] or 0) == 1 and result.job.unread == 5,
    "uncached item with 5 suffixes sends RequestLoadItemDataByID once, got " .. tostring(loadCalls[700]))

-- Once an uncached item arrives on the next sweep, all 5 suffixes resolve cleanly
local pass700 = 0
loadCalls = {}
_G.C_Item.GetItemInfo = function(link)
    local id = idOf(link)
    if id == 700 then
        pass700 = pass700 + 1
        if pass700 == 1 then return nil end
    end
    return origGetInfo(link)
end
A.ForgetScores()
A.Forget()
find()
check((loadCalls[700] or 0) == 1 and result.job.unread == 0 and #result.job.found == 5,
    "delayed item with 5 suffixes asks once and resolves all 5 suffixes once loaded")

_G.Auctionator.Database.db = origDB
_G.Auctionator.Utilities.SuffixBonusIDs = origBonuses
_G.C_Item.RequestLoadItemDataByID = origReqLoad
_G.PawnGetItemData = origPawnData
_G.C_Item.GetItemInfo = origGetInfo

-- The real cost: the price less what the replaced gear brings back.
ns.SalvageValue = function(link)
    if link == "main" then return 300, "vendor" end
    if link == "off" then return 500, "disenchant" end
end
local gear = { [16] = { link = "main" }, [17] = { link = "off" } }
local net, back, how = A.RealCost({ price = 1000, invType = "INVTYPE_WEAPON" }, gear[16], gear)
check(net == 700 and back == 300 and how == "vendor", "real cost: the price less the replaced item")
net, back = A.RealCost({ price = 1000, invType = "INVTYPE_2HWEAPON" }, gear[16], gear)
check(net == 200 and back == 800, "a two-hander also gets back what the off hand brings")
check(A.RealCost({ price = 1000, invType = "INVTYPE_HEAD" }, nil, gear) == nil, "an empty slot: nothing comes back")
check(A.RealCost({ price = 1000, invType = "INVTYPE_HEAD" }, { link = "none" }, gear) == nil,
    "gear with no value: no real cost line")

-- A two-hander worn: a one-hander and a shield that beat it together are listed as a set.
items[20] = { "Great Staff", "INVTYPE_2HWEAPON", 2, 10, 18, 30 }
items[21] = { "Blade", "INVTYPE_WEAPON", 2, 7, 18, 20 }
items[22] = { "Buckler", "INVTYPE_SHIELD", 4, 6, 18, 15 }
items[23] = { "Old Pole", "INVTYPE_2HWEAPON", 2, 20, 18, 0 }
items[24] = { "Carried Blade", "INVTYPE_WEAPON", 2, 7, 18, 25 }
items[25] = { "Weak Blade", "INVTYPE_WEAPON", 2, 7, 18, 9 }
ns.L = { AU_OFFHAND_EMPTY = "empty", AU_NEEDS_DAGGER = "No dagger", AU_SET = "with %s", AU_SET_TIP = "%s %s",
    AU_SET_TIP_BAG = "%s" }
ns.FormatMoney = tostring
_G.UnitClass = function() return "Warrior", "WARRIOR" end
_G.CanDualWield = function() return false end
_G.GetInventoryItemID = nil
local bag = {}
_G.C_Container = {
    GetContainerNumSlots = function(n) return n == 0 and #bag or 0 end,
    GetContainerItemLink = function(_, slot) return bag[slot] end,
}
local function search(equipped, sale)
    worn = equipped
    _G.Auctionator.Database.db = sale
    A.Forget()
    A.ForgetScores()
    find()
    local byItem = {}
    for _, item in ipairs(result.job.found) do byItem[item.itemID] = item end
    return byItem
end
local function sale(list)
    local out = {}
    for id, price in pairs(list) do out[tostring(id)] = { m = price, h = { ["101"] = price } } end
    return out
end

local got = search({ [16] = "item:20" }, sale({ [21] = 300, [22] = 200 }))
check(got[21] and got[21].partner and got[21].partner.itemID == 22 and got[21].delta == 5,
    "a blade and a buckler beat the staff together")
check(got[21] and A.Cost(got[21]) == 500 and got[21].price == 300 and not got[22],
    "the set costs both and is listed once")
check(got[21] and A.WornFor(got[21], result.job.worn).itemID == 20, "a set is measured against the two-hander")
check(#A.Rows(result.job.found, { maxPrice = 400 }) == 0, "the max price is for the whole set")

bag = { "item:24" }
got = search({ [16] = "item:20" }, sale({ [22] = 200 }))
check(got[22] and got[22].partner and got[22].partner.bag and got[22].delta == 10 and A.Cost(got[22]) == 200,
    "a shield completes the blade in the bags")

-- A fishing pole is no weapon: what is in the bags is what has to be beaten.
got = search({ [16] = "item:23" }, sale({ [25] = 10 }))
check(not got[25] and result.job.worn[16].itemID == 24, "while fishing, nothing worse than the carried blade")
bag = {}

-- One one-hander in the bags of a dual wielder is not a pair: the staff is still what there is to beat.
_G.CanDualWield = function() return true end
bag = { "item:24" }
got = search({ [16] = "item:20" }, sale({ [25] = 10 }))
check(got[25] and got[25].delta == 4, "carried blade 25 + auction blade 9 beat the staff 30")
bag, _G.CanDualWield = {}, function() return false end

-- A rogue with Backstab is told when a weapon would cost the dagger.
_G.UnitClass = function() return "Rogue", "ROGUE" end
_G.IsPlayerSpell = function(id) return id == 53 end
got = search({ [16] = "item:11" }, sale({ [21] = 100 }))
check(got[21] and got[21].note == "dagger" and A.NoteText(got[21]) == "No dagger", "a sword is marked: no dagger")
_G.IsPlayerSpell = function() return false end
got = search({ [16] = "item:11" }, sale({ [21] = 100 }))
check(got[21] and got[21].note == nil, "without Backstab it is just an upgrade")

-- Levels ahead: what needs a level the list is not for yet only says when its slot's next upgrade comes.
items[30] = { "Soon Helm", "INVTYPE_HEAD", 4, 2, 25, 50 }
items[31] = { "Dear Belt", "INVTYPE_WAIST", 4, 2, 18, 50 }
got = search({ [1] = "item:1" }, sale({ [30] = 10, [31] = 900 }))
check(not got[30] and result.job.later[1] and result.job.later[1].itemID == 30, "a level 25 helm is for later")
local hints = A.Hints(result.job.found, result.job.later, { maxPrice = 500, topN = 0 })
check(hints.INVTYPE_HEAD and hints.INVTYPE_HEAD.level == 25, "the head slot says at which level")
check(hints.INVTYPE_WAIST and hints.INVTYPE_WAIST.from == 900, "a slot over the max price says from how much")
check(A.Ahead() == 0, "nothing ahead unless asked for")

-- Only auctions within A.LEVEL_SPAN levels of the character are looked at.
items[32] = { "Outgrown Helm", "INVTYPE_HEAD", 4, 2, 14, 90 }
items[33] = { "Oldest Kept Helm", "INVTYPE_HEAD", 4, 2, 15, 40 }
items[34] = { "Free Helm", "INVTYPE_HEAD", 4, 2, 0, 30 }
items[35] = { "Old Belt", "INVTYPE_WAIST", 4, 2, 5, 50 }
items[36] = { "Far Helm", "INVTYPE_HEAD", 4, 2, 26, 99 }
local offers = sale({ [32] = 10, [33] = 10, [34] = 10, [35] = 10, [36] = 10 })
got = search({ [1] = "item:1" }, offers)
check(not got[32] and got[33] and got[34], "six levels below is too old; five below and no requirement stay")
check(got[35], "an empty slot takes an older item too")
check(#result.job.later == 0, "six levels above is not even a hint")
got = search({ [1] = "item:1", [6] = "item:31" }, offers)
check(not got[35], "a filled slot does not")
_G.UnitLevel = function() return 1 end
got = search({}, sale({ [34] = 10, [31] = 10, [30] = 10 }))
check(got[34] and not got[30] and not got[31], "level 1: nothing below to cut, far above is out")
_G.UnitLevel = function() return 60 end
items[37] = { "Cap Helm", "INVTYPE_HEAD", 4, 2, 55, 60 }
items[38] = { "Fresh Sixty Helm", "INVTYPE_HEAD", 4, 2, 50, 70 }
items[39] = { "Below Sixty Helm", "INVTYPE_HEAD", 4, 2, 49, 80 }
got = search({ [1] = "item:1" }, sale({ [37] = 10, [38] = 10, [39] = 10, [34] = 10 }))
check(got[37] and got[38] and got[34] and not got[39], "level 60: from 50, and what has no requirement")
ns.Auction.Settings().ahead = 10
check(A.Ahead() == A.LEVEL_SPAN, "an older choice of +10 counts as +5")
ns.Auction.Settings().ahead = 0
_G.UnitLevel = function() return 20 end

-- Our own weights: the scale used when neither Pawn nor GearQuest is there.
assert(addonfile("Weights.lua"))("QuestTrackerPro", ns)
check(A.Engine().id == "pawn", "Pawn stays the default when it is there")
local pawnScales = _G.PawnGetAllScalesEx
_G.PawnGetAllScalesEx = nil
_G.UnitClass = function() return "Mage", "MAGE" end
local engine = A.Engine()
local scaleNow = A.Scale()
check(engine and engine.id == "qtp" and scaleNow.id == "FROST", "without them ours, on the levelling spec")
_G.C_Item.GetItemStats = function() return { ITEM_MOD_INTELLECT_SHORT = 10, ITEM_MOD_SPELL_POWER_SHORT = 10 } end
local mageScore = A.Scorer()("item:1")
check(mageScore and math.abs(mageScore - 14.5) < 0.001, "intellect and spell power by the frost weights")
_G.GetTalentTabInfo = function(tab) return "Tree", 1, tab == 2 and 11 or 0 end
check(A.Scale().id == "FIRE", "talents pick the spec")
_G.PawnGetAllScalesEx, _G.GetTalentTabInfo, _G.C_Item.GetItemStats = pawnScales, nil, nil

-- Our weights count hit only up to what misses against Onyxia.
_G.PawnGetAllScalesEx = nil
_G.UnitClass = function() return "Mage", "MAGE" end
_G.UnitLevel = function() return 60 end
local hits = { ["item:1"] = 0, ["item:2"] = 100, ["item:3"] = 200, ["item:4"] = 100 }
_G.C_Item.GetItemStats = function(link) return { ITEM_MOD_HIT_RATING_SHORT = hits[link] or 0 } end
local frost
for _, spec in ipairs(A.Weights.MAGE) do if spec.id == "FROST" then frost = spec end end
check(A.Scale().id == "FROST" and frost.hitCap == 16 and frost.w.ranged == 7, "a frost mage: cap 16, wand 7")
local helm = { [1] = { link = "item:1", score = 0, invType = "INVTYPE_HEAD" } }
local delta = A.Compare({ link = "item:3", invType = "INVTYPE_HEAD", score = 20 * frost.w.hit }, helm)
check(math.abs(delta - 16 * frost.w.hit) < 0.001, "20% hit is worth 16%")
helm[5] = { link = "item:2", score = 10 * frost.w.hit, invType = "INVTYPE_CHEST" }
delta = A.Compare({ link = "item:4", invType = "INVTYPE_HEAD", score = 10 * frost.w.hit }, helm)
check(math.abs(delta - 6 * frost.w.hit) < 0.001, "with 10% worn only 6% more counts")
-- (a set's two halves are counted together against the two-hander's hit)
local two = { link = "item:2", score = 0, invType = "INVTYPE_2HWEAPON" }
check(math.abs(A.HitCorrection({ link = "item:4" }, { [16] = two, [5] = { link = "item:4" } }, two, nil,
    { link = "item:1" })) < 0.001, "a set keeping the hit at 20% of a 16% cap is not marked down")
_G.PawnGetAllScalesEx, _G.C_Item.GetItemStats = pawnScales, nil

-- Healers: spell power reported as spell damage heals too, unless the item says damage alone.
_G.PawnGetAllScalesEx = nil
_G.UnitClass = function() return "Priest", "PRIEST" end
_G.C_Item.GetItemStats = function() return { ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = 10 } end
A.Settings().scale.qtp = "HOLY"
local holy = A.Scale()
check(math.abs(A.Scorer()("item:1") - 1.5) < 0.001, "without the item's text the game's numbers stand")
_G.C_TooltipInfo = { GetHyperlink = function() return { lines = { { leftText = "Equip: Restores 3 mana per 5 sec." } } } end }
check(holy.id == "HOLY" and math.abs(A.Scorer()("item:1") - 11.5) < 0.001, "spell power is healing and a little damage")
_G.C_TooltipInfo = { GetHyperlink = function() return { lines = { { leftText = "Equip: Increases damage done by magical spells by up to 10." } } } end }
check(math.abs(A.Scorer()("item:1") - 1.5) < 0.001, "damage alone does not heal")
-- Healing and damage with numbers of their own, whichever is larger, and whatever the game's stats say.
local function says(text)
    _G.C_TooltipInfo = { GetHyperlink = function() return { lines = { { leftText = text } } } end }
    return A.Scorer()("item:1")
end
local more = says("Equip: Increases healing done by up to 10 and damage done by up to 4 for all magical spells.")
check(math.abs(more - 10.6) < 0.001, "10 healing and 4 damage for a healer")
local less = says("Equip: Increases damage done by up to 10 and healing done by up to 4 for all magical spells.")
check(math.abs(less - 5.5) < 0.001, "10 damage and 4 healing for a healer")
_G.C_TooltipInfo = { GetHyperlink = function() return { lines = {
    { leftText = "Equip: Increases damage done by magical spells and effects by up to 10." },
    { leftText = "Equip: Increases healing done by spells and effects by up to 20." } } } end }
check(math.abs(A.Scorer()("item:1") - 21.5) < 0.001, "damage and healing on two lines both count")
_G.UnitClass = function() return "Mage", "MAGE" end
A.Settings().scale.qtp = "FIRE"
local fire = says("Equip: Increases healing done by up to 10 and damage done by up to 4 for all magical spells.")
check(math.abs(fire - 4) < 0.001, "a caster counts the damage, not the healing")
_G.PawnGetAllScalesEx, _G.C_Item.GetItemStats, _G.C_TooltipInfo, A.Settings().scale.qtp = pawnScales, nil, nil, nil

-- A hunter casts nothing: a caster item's crit, hit and mana are not counted, its agility is.
_G.PawnGetAllScalesEx = nil
_G.UnitClass = function() return "Hunter", "HUNTER" end
local caster = { ITEM_MOD_AGILITY_SHORT = 5, ITEM_MOD_CRIT_RATING_SHORT = 14, ITEM_MOD_HIT_RATING_SHORT = 10,
    ITEM_MOD_INTELLECT_SHORT = 10, ITEM_MOD_SPELL_POWER_SHORT = 20 }
_G.C_Item.GetItemStats = function() return caster end
check(math.abs(A.Scorer()("item:1") - 5) < 0.001, "a caster item is worth its agility to a hunter")
check(A.HitCorrection({ link = "item:61" }, {}) == 0, "and its hit, never scored, is not taken off again")
caster = { ITEM_MOD_AGILITY_SHORT = 5, ITEM_MOD_CRIT_RATING_SHORT = 14 }
check(A.Scorer()("item:1") > 5, "without spell power the crit counts")
_G.PawnGetAllScalesEx, _G.C_Item.GetItemStats = pawnScales, nil

-- The player's choice of who scores.
local forgotten = 0
ns.TrackerShare.C.forgetUpgrades = function() forgotten = forgotten + 1 end
A.SetEngine("qtp")
check(A.Engine().id == "qtp" and forgotten == 1 and A.HasScoringAddon(), "picking ours over Pawn compares again")
A.SetEngine("")
check(A.Engine().id == "pawn", "automatic takes Pawn first")

-- A choice made in the auction lists is theirs alone: the general one, and what goes by it, stays.
do
    local rescored
    local shared = A.Shared
    A.Shared = { Rescore = function(name) rescored = name end }
    A.SetListEngine("qtp")
    check(A.Engine().id == "qtp" and A.AsGlobal(A.Engine).id == "pawn" and A.Settings().engine == "",
        "the lists score by ours, everything else as before")
    check(rescored == A.Engine().name, "and the list is worked out again, saying by whom")
    check(A.Marks == nil or not A.Marks.Active(), "no marks of ours because of the lists' choice")
    A.Settings().ahEngine, A.Shared = nil, shared
    check(A.Engine().id == "pawn", "without a choice of their own the lists follow the general one")
end

-- A weapon in the off hand: its damage counts for less there.
_G.UnitClass = function() return "Rogue", "ROGUE" end
_G.PawnGetAllScalesEx = nil
local oldStats, oldInstant = _G.C_Item.GetItemStats, _G.C_Item.GetItemInfoInstant
_G.C_Item.GetItemStats = function() return { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 10 } end
_G.C_Item.GetItemInfoInstant = function() return 1, "", "", "INVTYPE_WEAPON", 134, 2, 7 end
A.Settings().scale.qtp = "COMBAT"
local combat
for _, spec in ipairs(A.Weights.ROGUE) do if spec.id == "COMBAT" then combat = spec.w end end
check(math.abs(A.OffHandLoss("item:9") - 10 * (combat.offhand - combat.dps)) < 0.001, "an off hand loses its share")
local main, off = { link = "item:8", score = 100, invType = "INVTYPE_WEAPON" }, { link = "item:9", score = 80, invType = "INVTYPE_WEAPON" }
local gain = A.Compare({ link = "item:7", itemID = 7, score = 100, invType = "INVTYPE_WEAPONOFFHAND" },
    { [16] = main, [17] = off }, true)
check(math.abs(gain - 20) < 0.001, "off-hand weapons are compared alike")
A.Settings().scale.qtp = nil
_G.C_Item.GetItemStats, _G.C_Item.GetItemInfoInstant, _G.PawnGetAllScalesEx = oldStats, oldInstant, pawnScales

-- Talents: the tree with most points picks the spec, and they change what a stat is worth and the hit wanted.
_G.UnitClass = function() return "Mage", "MAGE" end
_G.PawnGetAllScalesEx = nil
assert(addonfile("TalentData.lua"))("QuestTrackerPro", ns)
assert(addonfile("Talents.lua"))("QuestTrackerPro", ns)
local nodes = { [1] = { 135308, 3 }, [2] = { 135330, 5 } } -- Precision (frost), Arcane Mind (arcane)
_G.C_ClassTalents = { GetActiveConfigID = function() return 1 end }
_G.C_Traits = {
    GetConfigInfo = function() return { treeIDs = { 1 } } end,
    GetTreeNodes = function() return { 1, 2 } end,
    GetNodeInfo = function(_, node) return { entryIDs = { node }, ranksPurchased = nodes[node][2] } end,
    GetEntryInfo = function(_, node) return { definitionID = nodes[node][1] } end,
}
A.Talents.Forget()
check(A.Talents.MainTree() == 1, "five points in arcane beat three in frost")
A.Settings().scale.qtp = nil
check(A.Scale().id == "ARCANE", "the talent tree picks the spec")
check(A.Talents.Hit("spell") == 6 and A.Talents.Hit("phys") == 0, "Precision gives spell hit")
local arcane = A.Talents.Weights({ int = 1, sp = 2 }, "MAGE.FIRE")
check(math.abs(arcane.int - 1.1) < 0.001, "Arcane Mind makes intellect worth more")
_G.C_Traits, _G.C_ClassTalents = nil, nil
A.Talents.Forget()
check(A.Talents.Weights({ int = 1 }, "MAGE.ARCANE").int == 1, "unreadable talents change nothing")
_G.PawnGetAllScalesEx = pawnScales

-- Every spec weighs more than the off hand: an empty table would score all gear at nothing.
for class, specs in pairs(A.Weights) do
    for _, spec in ipairs(specs) do
        check((spec.w.sta or 0) > 0, class .. " " .. spec.id .. " has its weights")
    end
end

-- Melee damage weights never stand in for ranged ones.
for _, class in ipairs({ "WARRIOR", "ROGUE", "HUNTER", "PRIEST", "MAGE", "WARLOCK" }) do
    for _, spec in ipairs(A.Weights[class]) do
        check(spec.w.ranged, "a ranged weight for " .. class .. " " .. spec.id)
    end
end

-- Upgrade marks: our score in tooltips and on bag items.
_G.wipe = _G.wipe or function(t) for k in pairs(t) do t[k] = nil end return t end
ns.L = { MARK_SCORE = "%.1f", MARK_UPGRADE = "+%d%%", MARK_EMPTY = "empty", MARK_LEVEL = "@%d" }
assert(addonfile("Marks.lua"))("QuestTrackerPro", ns)
local oldLevel = UnitLevel
_G.UnitLevel = function() return 20 end
local wornHead, level = "1", 20
_G.GetInventoryItemLink = function(_, slot) if slot == 1 then return wornHead end end
local realScorer = A.Scorer
A.Scorer = function() return function(link) return items[idOf(link)][6] end end
A.SetEngine("qtp")
ns.TrackerShare.C.canUse = nil
local said = A.Marks.Check("2")
local helmPct = (items[2][6] - items[1][6]) / items[1][6] -- (only the helm is worn: it is the ordinary piece)
check(said and math.abs(said.pct - helmPct) < 0.001, "a helm twice as good is +100%")
check(A.Percent(10, 5) == 2 and A.Percent(500, 1) == 3 and A.PercentText(3) == ">+300%" and A.PercentText(0.5) == "+50%"
    and A.Percent(10, 1, { { score = 9 }, { score = 11 } }) == 1 and A.Percent(10, 20, { { score = 9 } }) == 0.5,
    "of the replaced item's score, capped at +300% (shown as more than that)")
check(not A.Marks.Check("4").pct, "a worse helm is no upgrade")
check(not A.Marks.Check("1").pct, "what is worn is no upgrade on itself")
check(A.Marks.Check("6").level == 60 and level < 60, "a later level is said")
check(A.Marks.Check("5") == false, "cloth is not gear")
local lines = {}
A.Marks.AddLines({ AddLine = function(_, text) lines[#lines + 1] = text end, Show = function() end }, "2")
check(#lines == 1 and lines[1]:find(("+%d%%"):format(math.floor(helmPct * 100 + 0.5)), 1, true) ~= nil, "the tooltip says how big")
wornHead = "2"
A.Marks.Forget()
check(not A.Marks.Check("2").pct, "compared again after a gear change")
-- A bag addon's item buttons are found and get the arrow; one that draws its own is left alone.
local function button(slot, owned)
    local b = { QTPArrowOwned = owned, UpdateNewItem = function() end }
    function b:GetBagID() return 0 end
    function b:GetID() return slot end
    function b:IsVisible() return true end
    function b:CreateTexture()
        local t = {}
        function t:SetAtlas() end
        function t:SetPoint() end
        function t:SetShown(on) self.shown = on end
        function t:Hide() self.shown = false end
        b.arrow = t
        return t
    end
    return b
end
local other, up, own = { GetBagID = function() end }, button(1), button(1, true)
local chain = { other, up, own }
_G.EnumerateFrames = function(after)
    if not after then return chain[1] end
    for i, f in ipairs(chain) do if f == after then return chain[i + 1] end end
end
local container = _G.C_Container
_G.C_Container = { GetContainerItemInfo = function() return { hyperlink = "2", iconFileID = 134 } end }
wornHead = "1"
A.Marks.Forget()
for _ = 1, 3 do A.Marks.Tick() end
check(up.arrow and up.arrow.shown == true, "an upgrade in any bag gets the arrow")
check(not own.arrow, "a bag addon drawing its own is left alone")
-- the walk goes on from the last frame seen: a bag made later is found, and the old frames are not walked again
local calls, plain = 0, _G.EnumerateFrames
_G.EnumerateFrames = function(after) calls = calls + 1 return plain(after) end
for _ = 1, 30 do A.Marks.Tick() end
check(calls <= 3, "a finished walk costs next to nothing, was " .. calls)
local late = button(1)
chain[#chain + 1] = late
for _ = 1, 30 do A.Marks.Tick() end
check(late.arrow and late.arrow.shown == true, "a bag made later gets the arrow")
-- a long repeat walk (many frames) does not hold back a bag made while it goes on
for i = 1, 20000 do table.insert(chain, 2, { GetBagID = false }) end
-- (ticks until the repeat walk has begun: far more calls in one tick than before)
for _ = 1, 1400 do calls = 0 A.Marks.Tick() if calls > 100 then break end end
calls = 0
local during = button(1)
chain[#chain + 1] = during
for _ = 1, 25 do A.Marks.Tick() end
check(calls > 1000 and calls < 10000, "the repeat walk is still under way, was " .. calls)
check(during.arrow and during.arrow.shown == true, "a bag made during the repeat walk gets the arrow soon")
for _ = 1, 700 do A.Marks.Tick() end
-- the arrows are worked out again only when a button shows something else
local asked, check0 = 0, A.Marks.Check
A.Marks.Check = function(link) asked = asked + 1 return check0(link) end
for _ = 1, 30 do A.Marks.Tick() end
check(asked == 0, "unchanged bags are not scored again, was " .. asked)
_G.C_Container = { GetContainerItemInfo = function() return { hyperlink = "4", iconFileID = 134 } end }
for _ = 1, 3 do A.Marks.Tick() end
check(asked > 0 and late.arrow.shown == false, "another item in the slot is scored at once")
A.Marks.Check = check0
-- an item that cannot be read yet, then the one from before again: its arrow comes back
local function holds(link) _G.C_Container = { GetContainerItemInfo = function() return { hyperlink = link, iconFileID = 134 } end } for _ = 1, 3 do A.Marks.Tick() end end
holds("2")
A.Marks.Check = function(link) if link == "unread" then return nil end return check0(link) end
holds("unread")
holds("2")
check(late.arrow.shown == true, "the arrow returns after an unread item")
A.Marks.Check = check0
_G.C_Container = { GetContainerItemInfo = function() return { hyperlink = "2", iconFileID = 134 } end }
for _ = 1, 3 do A.Marks.Tick() end
A.SetEngine("pawn")
A.Marks.Tick()
check(up.arrow.shown == false, "the arrow goes when Pawn scores")
_G.EnumerateFrames, _G.C_Container = nil, container
check(A.Marks.Check("6") == false, "no marks of ours while Pawn scores")
A.SetEngine("")
A.Scorer, _G.UnitLevel = realScorer, oldLevel

print(string.format("Auction Tests finished: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
