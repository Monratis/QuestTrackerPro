-- Quest Tracker Pro, upgrades: auction prices from addons other than Auctionator (Auctioneer, TradeSkillMaster), put
-- into the shape of Auctionator's database for the search (Finder.lua). Auctionator, when there, is the one used.
-- Read only: nothing here scans the auction house.
--
-- Cost: nothing until a search asks; built a slice at a time inside it and kept until new prices.
local _, ns = ...
local A = ns.Auction

local MAX_ITEM_ID = 300000 -- TradeSkillMaster lists no items: every ID the client knows as gear is asked about
local IC_WEAPON, IC_ARMOR, IC_PROJECTILE, IC_QUIVER = 2, 4, 6, 11
-- Auctioneer's row of its scan image
local SEEN, NAME, COUNT, BUYOUT, BONUSES, ITEMID, SUFFIX = 8, 9, 11, 17, 22, 23, 24

local cache      -- the database built last
local gear       -- the IDs of all gear, worked out once a session
local generation = 0

local function auctioneer()
    local a = _G.AucAdvanced
    local scan = type(a) == "table" and a.Scan
    return type(scan) == "table" and scan.GetImageSize and scan.GetImageItem and scan or nil
end

local function tsm()
    local t = _G.TSM_API
    return type(t) == "table" and type(t.GetCustomPriceValue) == "function" and t or nil
end

function A.OtherSource()
    return (auctioneer() and "auctioneer") or (tsm() and "tsm") or nil
end

-- The day the prices are counted in (Auctionator has its own count, Finder.lua).
function A.Day()
    return math.floor(time() / 86400)
end

local function put(db, id, price)
    local key = tostring(id)
    local entry = db[key]
    if not entry then
        db[key] = { m = price }
    elseif price < entry.m then
        entry.m = price
    end
end

-- Every entry under one day: the image holds what was on sale when it was last scanned.
local function dated(db, day)
    local history = { [tostring(day)] = true }
    for _, entry in pairs(db) do entry.h = history end
    return db
end

-- A random suffix: Auctioneer's number, or a name other than the item's (Forever's suffixes are bonus IDs; while
-- the client has no name for the item yet, any bonus counts).
local function suffixed(row, id)
    if (row[SUFFIX] or 0) ~= 0 then return true end
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local base = getInfo and getInfo(id)
    if base and row[NAME] then return row[NAME] ~= base end
    return (row[BONUSES] or "") ~= ""
end

-- The cheapest buyout of each item in Auctioneer's scan. Items with a random suffix are left out: their price is
-- the suffix's, and the plain item says nothing about it.
local function fromAuctioneer(scan, pause)
    local db, newest = {}, 0
    local size = scan.GetImageSize() or 0
    for i = 1, size do
        local row = scan.GetImageItem(i)
        if row then
            local id, buyout = row[ITEMID], row[BUYOUT]
            if type(id) == "number" and type(buyout) == "number" and buyout > 0 and not suffixed(row, id) then
                put(db, id, math.floor(buyout / math.max(1, row[COUNT] or 1)))
                newest = math.max(newest, row[SEEN] or 0)
            end
        end
        if i % 100 == 0 then pause(i, size) end
    end
    return dated(db, newest > 0 and math.floor(newest / 86400) or A.Day())
end

local function gearIDs(pause)
    if gear then return gear end
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local list = {}
    for id = 1, MAX_ITEM_ID do
        local _, _, _, invType, _, classID = getInstant(id)
        if classID == IC_PROJECTILE or classID == IC_QUIVER
            or ((classID == IC_WEAPON or classID == IC_ARMOR) and A.SLOTS[invType or ""]) then
            list[#list + 1] = id
        end
        if id % 500 == 0 then pause(0, 0) end
    end
    gear = list
    return list
end

local function fromTSM(api, pause)
    local db = {}
    local ids = gearIDs(pause)
    for i, id in ipairs(ids) do
        -- (an error: TradeSkillMaster is not ready, or does not know the item)
        local ok, price = pcall(api.GetCustomPriceValue, "DBMinBuyout", "i:" .. id)
        if ok and type(price) == "number" and price > 0 then put(db, id, price) end
        if i % 50 == 0 then pause(i, #ids) end
    end
    return dated(db, A.Day())
end

-- The database of the other addon there is, or nil.
function A.OtherDatabase(pause)
    if cache then return cache end
    local asked = generation
    local scan, api = auctioneer(), tsm()
    local db
    if scan then db = fromAuctioneer(scan, pause) end
    -- (an Auctioneer that never scanned: TradeSkillMaster may still have prices)
    if api and (not db or not next(db)) then db = fromTSM(api, pause) end
    -- (not kept while there are no prices yet, nor when new ones came meanwhile)
    if db and next(db) and asked == generation then cache = db end
    return db
end

function A.ForgetOther()
    cache, generation = nil, generation + 1
end

-- Neither says when its prices changed: a visit to the auction house may have.
function A.WatchOther(listener)
    local ears = CreateFrame("Frame")
    ears:RegisterEvent("AUCTION_HOUSE_CLOSED")
    ears:SetScript("OnEvent", function() listener() end)
end
