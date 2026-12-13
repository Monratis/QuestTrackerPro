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
    [1] = { "Old Helm", "INVTYPE_HEAD", 4, 2, 10, 10 },
    [2] = { "Good Helm", "INVTYPE_HEAD", 4, 2, 10, 20 },
    [3] = { "Cheap Helm", "INVTYPE_HEAD", 4, 1, 10, 13 },
    [4] = { "Worse Helm", "INVTYPE_HEAD", 4, 2, 10, 5 },
    [5] = { "Linen Cloth", "", 7, 0, 1, 0 },
    [6] = { "High Helm", "INVTYPE_HEAD", 4, 2, 60, 99 },
    [7] = { "Gone Helm", "INVTYPE_HEAD", 4, 2, 10, 50 },
    [8] = { "Staff", "INVTYPE_2HWEAPON", 2, 10, 10, 30 },
    [9] = { "Boar Belt", "INVTYPE_WAIST", 4, 2, 10, 7 },
    [10] = { "Sword", "INVTYPE_WEAPON", 2, 7, 10, 12 },
    [11] = { "Dagger", "INVTYPE_WEAPON", 2, 15, 10, 8 },
}
local function idOf(link) return tonumber(link) or tonumber(tostring(link):match("item:(%d+)")) end

_G.C_Item = {
    GetItemInfo = function(link)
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
        ["7"] = row(10, gone), ["8"] = row(900), ["9"] = row(50), ["gr:9:7"] = row(60), ["11"] = row(70),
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
check(byID[2] and byID[2].delta == 10 and byID[2].pct == 1, "a better helm: +100%")
check(byID[3] and byID[3].delta == 3, "a slightly better helm")
check(not byID[4] and not byID[5] and not byID[6] and not byID[7],
    "worse, not gear, too high a level and no longer seen are left out")
check(byID[9] and byID[9].suffix == "7" and byID[9].link:find(":1:1234", 1, true) and byID[9].price == 60,
    "a suffixed item comes by its suffix key, not the plain one")
check(byID[8] and byID[8].delta == 18, "a two-hander is measured against both hands")
check(byID[11] and byID[11].delta == 8 and byID[11].pct == nil, "a dagger for the empty off hand")
check(result.job.age == 0, "scanned today")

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
for i = 100, 200 do items[i] = { "Late", "INVTYPE_HEAD", 4, 2, 10, 1 } end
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
check(result and result.job.unread == 101 and worst > 0 and worst <= 10,
    "unknown items are asked for at most ten a frame, got " .. worst)
_G.C_Item.GetItemInfo = known

-- An item the server never answers for is waited for twice, then left out at once
_G.C_Item.GetItemInfo = function(link)
    if idOf(link) == 701 then return nil end
    return known(link)
end
items[701] = { "Silent Helm", "INVTYPE_HEAD", 4, 2, 10, 20 }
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
_G.UnitClass = function() return "Rogue", "ROGUE" end
worn[18], worn[0], worn[31] = nil, nil, nil
_G.C_TooltipInfo, _G.C_Container = nil, nil

-- Input filtering & deduplication: shields/relics/offhands, unwearable items not scored, suffixes grouped per itemID
items[600] = { "Tower Shield", "INVTYPE_SHIELD", 4, 6, 10, 50 }
items[601] = { "Libram of Hope", "INVTYPE_RELIC", 4, 7, 10, 50 }
items[602] = { "Offhand Shiv", "INVTYPE_WEAPONOFFHAND", 2, 15, 10, 50 }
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

-- Wearing a two-hander skips offhand/shield/holdable before GetItemInfo or scoring
worn[16] = "item:8"
scoredIDs, infoCalls = {}, {}
A.ForgetScores()
A.Forget()
find()
check((infoCalls[602] or 0) == 0 and not scoredIDs[602],
    "offhand weapon skipped before GetItemInfo when wearing a two-hander")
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
items[700] = { "Uncached Helm", "INVTYPE_HEAD", 4, 2, 10, 20 }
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

print(string.format("Auction Tests finished: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
