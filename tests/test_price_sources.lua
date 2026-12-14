-- Auction/Sources.lua: prices from Auctioneer and TradeSkillMaster in the shape of Auctionator's database.
local ROOT = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]tests[/\\][^/\\]*$")) or "."
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, label)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. label) end
end

_G.time = function() return 86400 * 100 end
_G.C_Item = { GetItemInfoInstant = function(id)
    if id == 10 or id == 11 then return id, "", "", "INVTYPE_CHEST", 0, 4 end
    if id == 12 then return id, "", "", "", 0, 7 end
end }

local ns = { Auction = { SLOTS = { INVTYPE_CHEST = { 5 } } } }
assert(addonfile("Sources.lua"))("QuestTrackerPro", ns)
local A = ns.Auction
local function pause() end

check(A.OtherSource() == nil and A.OtherDatabase(pause) == nil, "nothing there")

local asked = {}
_G.TSM_API = { GetCustomPriceValue = function(source, item)
    asked[#asked + 1] = item
    assert(source == "DBMinBuyout")
    if item == "i:10" then return 500 end
    if item == "i:11" then error("not ready") end
end }
check(A.OtherSource() == "tsm", "TradeSkillMaster is a source")
local db = A.OtherDatabase(pause)
check(db["10"] and db["10"].m == 500 and db["10"].h["100"], "its price, dated today")
check(db["11"] == nil and #asked == 2, "only gear is asked about, an error skips the item")
check(A.OtherDatabase(pause) == db, "kept")
A.ForgetOther()
check(A.OtherDatabase(pause) ~= db, "built again after new prices")

local function row(id, buyout, count, suffix)
    return { [8] = 86400 * 99, [11] = count, [17] = buyout, [23] = id, [24] = suffix or 0 }
end
local rows = { row(10, 900, 1), row(10, 1400, 2), row(11, 0, 1), row(11, 50, 1, -7) }
_G.AucAdvanced = { Scan = {
    GetImageSize = function() return #rows end,
    GetImageItem = function(i) return rows[i] end,
} }
A.ForgetOther()
check(A.OtherSource() == "auctioneer", "Auctioneer comes before TradeSkillMaster")
db = A.OtherDatabase(pause)
check(db["10"].m == 700 and db["10"].h["99"], "the cheapest per item, dated by the scan")
check(db["11"] == nil, "no buyout and random suffixes are left out")
-- Forever's suffixes are bonus IDs: known by the name, or by the bonus while there is no name.
local named = row(10, 100, 1)
named[9] = "Vest of the Bear"
local bonus = row(11, 100, 1)
bonus[22] = "1:2"
rows = { row(10, 900, 1), named, bonus }
_G.C_Item.GetItemInfo = function(id) if id == 10 then return "Vest" end end
A.ForgetOther()
db = A.OtherDatabase(pause)
check(db["10"].m == 900 and db["11"] == nil, "suffixed listings do not price the plain item")
rows = {}
A.ForgetOther()
check(A.OtherDatabase(pause)["10"].m == 500, "an empty Auctioneer scan falls back to TradeSkillMaster")

print(("Price Source Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
