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
check(delta == 1, "a second copy of a ring can only replace the first")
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

-- Bags for everyone, ammo only for a hunter's ranged weapon
items[500] = { "Big Bag", "INVTYPE_BAG", 1, 0, 1, 0 }
items[501] = { "Sharp Arrow", "INVTYPE_NON_EQUIP_IGNORE", 6, 2, 1, 0 }
items[502] = { "Heavy Shot", "INVTYPE_NON_EQUIP_IGNORE", 6, 3, 1, 0 }
items[503] = { "Bow", "INVTYPE_RANGED", 2, 2, 1, 1 }
items[504] = { "Old Arrow", "INVTYPE_NON_EQUIP_IGNORE", 6, 2, 1, 0 }
for i = 500, 502 do db[tostring(i)] = { m = 5, h = { ["101"] = 5 } } end
local tips = { [500] = "10 Slot Bag", [501] = "Adds 7.5 damage per second", [502] = "Adds 9 damage per second",
    [504] = "Adds 5 damage per second" }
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
check(mine[500] and mine[500].delta == 10, "a bag for an empty bag slot")
check(not mine[501] and not mine[502], "no ammo for a rogue")
_G.UnitClass = function() return "Hunter", "HUNTER" end
mine = extras()
check(mine[501] and mine[501].delta == 2.5, "better arrows for a hunter with a bow")
check(not mine[502], "no bullets for a bow")
_G.UnitClass = function() return "Rogue", "ROGUE" end
worn[18], worn[0], worn[31] = nil, nil, nil
_G.C_TooltipInfo, _G.C_Container = nil, nil

print(string.format("Auction Tests finished: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
