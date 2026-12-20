-- Core/Prices.lua: item values through Who Won That when it is there, else worked out the same way here.
local ROOT = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]tests[/\\][^/\\]*$")) or "."
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, label)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. label) end
end

local now, items, enchanter = 0, {}, false
_G.GetTime = function() return now end
_G.C_Item = { GetItemInfo = function(link)
    local d = items[tonumber(link:match("item:(%d+)"))]
    if not d then return nil end
    return "Item", link, d.quality or 1, d.level or 1, 1, "", "", 1, "", 1, d.vendor or 0, d.class or 0, 0, d.bind or 0
end }
_G.IsPlayerSpell = function() return enchanter end

local ns = { db = { quests = {} }, FormatMoney = function(c) return c .. "c" end }
assert(addonfile("Prices.lua"))("QuestTrackerPro", ns)

items[1] = { vendor = 100 }
check(ns.AuctionPrice(1) == nil, "no price addon: no auction price")
local v, src = ns.ItemValue(1)
check(v == 100 and src == "vendor", "no price addon: the vendor price")

local ah = { [1] = 500, [2] = 900, [10940] = 1000, [10938] = 2000 }
_G.Auctionator = { API = { v1 = { GetAuctionPriceByItemID = function(_, id) return ah[id] end } } }
check(ns.AuctionPrice(1) == 500, "a price addon that appears later is asked at once")
v, src = ns.ItemValue("item:1")
check(v == 500 and src == "auction", "the auction price beats the vendor's")
items[2] = { bind = 1, vendor = 10 }
v, src = ns.ItemValue(2)
check(v == 10 and src == "vendor", "a bind-on-pickup item has no auction value")

-- Green armor of item level 15: 80% 1-2 Strange Dust, 20% 1-2 Lesser Magic Essence.
items[3] = { quality = 2, level = 15, class = 4, bind = 1, vendor = 10 }
v, src = ns.ItemValue(3)
check(v == 10 and src == "vendor", "without Enchanting no disenchant value")
enchanter = true
v, src = ns.ItemValue(3)
check(v == 1800 and src == "disenchant", "disenchant value from the material prices")

local back, how = ns.SalvageValue("item:3")
check(back == 1800 and how == "disenchant", "worn gear: disenchanting beats the vendor")
back, how = ns.SalvageValue("item:1")
check(back == 100 and how == "vendor", "worn gear: never its auction price")

_G.Auctionator = nil
_G.TSM_API = { GetCustomPriceValue = function(_, s) return s == "i:4" and 777 or nil end }
now = 100
check(ns.AuctionPrice(4) == 777, "TradeSkillMaster is read")

_G.MonraAHData = { Price = function(link) return link == "item:6" and 1234 or (link == "item:4" and 1 or nil) end }
now = 200
check(ns.AuctionPrice(6) == 1234, "Monra - Libraries prices fill in")
check(ns.AuctionPrice(4) == 777, "a price addon still comes first")
_G.MonraAHData = nil

_G.WhoWonThatAPI = {
    GetItemValue = function(link)
        if link == "item:5" then return 3000, "vendor", 2500 end
    end,
    FormatMoney = function(c) return "wwt" .. c end,
}
v, src = ns.ItemValue(5)
check(v == 3000 and src == "vendor", "with Monra - Who Won That its value is used")
check(ns.AuctionPrice(5) == 2500, "and its auction price")
check(ns.ItemValue(4) == nil, "and nothing is added when it has no value")
check(ns.ValueText(5) == "wwt5", "and its money text")
ns.db.quests.wwtIntegration = false
check(ns.AuctionPrice(4) == 777 and ns.ValueText(5) == "5c", "integration off: worked out here")

print(("Price Tests finished: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
