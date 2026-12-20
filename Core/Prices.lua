-- Item values: with Who Won That (and its integration on) its answer is used; without it the same is worked out
-- here the way it does it - the auction price from a price addon (Auctionator, TradeSkillMaster, AuctionDB, Naowh,
-- Forever Ledger or Booty Bay Broker, else the prices Monra - Libraries ships), the vendor price, and with Enchanting the disenchant materials.
local _, ns = ...

local CALLER_ID = "QuestTrackerPro" -- Auctionator wants every caller of its API to name itself
local KEEP, MAX = 60, 400 -- seconds an auction price is remembered, and how many before the memory starts over

local function secret(v)
    return issecretvalue ~= nil and issecretvalue(v) == true
end

local function positive(v)
    if secret(v) then return nil end
    return type(v) == "number" and v > 0 and v < math.huge and v or nil
end

local memory, count = {}, 0 -- auction answers by item link: { at, price }
local dbKeys, dbKeyCount = {}, 0 -- Auctionator database keys by item link

local function forget()
    memory, count = {}, 0
end

-- Tried in this order; the first one that knows the item wins. Each is looked up when asked, not at load, because
-- the price addons may load after this one.
local PROVIDERS = {
    { -- Auctionator: the last seen listing
        present = function()
            local a = _G.Auctionator
            local api = type(a) == "table" and type(a.API) == "table" and a.API.v1
            return type(api) == "table" and api or nil
        end,
        price = function(api, link, id)
            -- Its own database keys first (gear can be stored under a key with the item level), as its tooltip does.
            local a = _G.Auctionator
            local keyFor = type(a.Utilities) == "table" and a.Utilities.DBKeyFromLink
            local db = a.Database
            if type(keyFor) == "function" and type(db) == "table" and type(db.GetFirstPrice) == "function" then
                if not dbKeys[link] then
                    if dbKeyCount > 300 then dbKeys, dbKeyCount = {}, 0 end
                    keyFor(link, function(keys)
                        if type(keys) == "table" and #keys > 0 then
                            dbKeys[link] = keys
                            dbKeyCount = dbKeyCount + 1
                            memory[link] = nil -- an answer remembered before the keys came may lack the price
                        end
                    end)
                end
                local found = dbKeys[link] and positive(db:GetFirstPrice(dbKeys[link]))
                if found then return found end
            end
            if type(api.GetAuctionPriceByItemLink) == "function" then
                local ok, price = pcall(api.GetAuctionPriceByItemLink, CALLER_ID, link)
                if ok and positive(price) then return price end
            end
            return type(api.GetAuctionPriceByItemID) == "function" and api.GetAuctionPriceByItemID(CALLER_ID, id)
        end,
    },
    { -- TradeSkillMaster: the latest AuctionDB snapshot
        present = function()
            local tsm = _G.TSM_API
            return type(tsm) == "table" and type(tsm.GetCustomPriceValue) == "function" and tsm or nil
        end,
        price = function(tsm, link, id)
            local source = "first(DBRecent, DBMinBuyout, DBMarket)"
            local itemString = type(tsm.ToItemString) == "function" and tsm.ToItemString(link) or nil
            local value = itemString and tsm.GetCustomPriceValue(source, itemString)
            if not positive(value) then value = tsm.GetCustomPriceValue(source, "i:" .. id) end
            return value
        end,
    },
    { -- Auctioneer: the cheapest buyout in its scan, else its market value
        present = function()
            local a = _G.AucAdvanced
            local api = type(a) == "table" and a.API
            return type(api) == "table" and type(api.QueryImage) == "function"
                and type(api.GetMarketValue) == "function" and api or nil
        end,
        price = function(api, link, id)
            local best
            -- (a link's name tells a random suffix apart: "of the Bear" is not priced as "of the Owl")
            local name = link:match("|h%[(.-)%]|h")
            for _, row in ipairs(api.QueryImage({ itemId = id }) or {}) do
                -- (9: the name, 11: the stack's size, 17: its buyout)
                local buyout = (not name or not row[9] or row[9] == name) and positive(row[17])
                local each = buyout and math.floor(buyout / math.max(1, row[11] or 1))
                if each and (not best or each < best) then best = each end
            end
            return best or api.GetMarketValue(link)
        end,
    },
    { -- AuctionDB
        present = function()
            local db = _G.AuctionDB
            return type(db) == "table" and type(db.LastPrice) == "function" and type(db.ViewHouse) == "function"
                and db or nil
        end,
        price = function(db, _, id)
            local point = db:LastPrice(id, db:ViewHouse())
            return type(point) == "table" and point[2] or nil
        end,
    },
    { -- Naowh Forever
        present = function()
            local naowh = _G.NaowhForever
            return type(naowh) == "table" and type(naowh.AuctionPrice) == "function" and naowh or nil
        end,
        price = function(naowh, _, id) return naowh.AuctionPrice(id) end,
    },
    { -- Forever Ledger
        present = function()
            local ledger = _G.ForeverLedgerAPI
            return type(ledger) == "table" and ledger.version == 1 and type(ledger.GetPrice) == "function"
                and ledger or nil
        end,
        price = function(ledger, _, id) return (ledger.GetPrice(id)) end,
    },
    { -- Booty Bay Broker
        present = function()
            local api = _G.BootyBayBrokerAPI
            return type(api) == "table" and type(api.GetItemPrice) == "function" and api or nil
        end,
        price = function(api, link, id)
            local copper = api.GetItemPrice(link)
            if not positive(copper) then copper = api.GetItemPrice(id) end
            return copper
        end,
    },
    { -- the prices Monra - Libraries ships: older than any scan, so last
        present = function()
            local data = _G.MonraAHData
            return type(data) == "table" and type(data.Price) == "function" and data or nil
        end,
        price = function(data, link) return (data.Price(link)) end,
    },
}

-- Auctionator says when its prices change (a search or a scan): the remembered ones are dropped then.
local watching = false
local function watchAuctionator()
    if watching then return end
    local a = _G.Auctionator
    local api = type(a) == "table" and type(a.API) == "table" and a.API.v1
    if type(api) ~= "table" or type(api.RegisterForDBUpdate) ~= "function" then return end
    watching = true
    pcall(api.RegisterForDBUpdate, CALLER_ID, forget)
end

local function ownAuctionPrice(link)
    local now = GetTime and GetTime() or 0
    local m = memory[link]
    if m and now - m.at < KEEP then return m.price end
    watchAuctionator()
    local id, price = tonumber(link:match("item:(%d+)")), nil
    if not id then return nil end
    local asked = false
    for _, provider in ipairs(PROVIDERS) do
        local ok, source = pcall(provider.present)
        if ok and source then
            asked = true
            local done, value = pcall(provider.price, source, link, id)
            price = done and positive(value) or nil
            if price then break end
        end
    end
    if not asked then return nil end -- no price addon (yet): nothing to remember
    if count >= MAX then forget() end
    count = count + 1
    memory[link] = { at = now, price = price }
    return price
end

-- The classic disenchant table for items up to level 60 (the same as Who Won That's): by quality, weapon or armor
-- and item level, each result with its chance and its usual amount.
local STRANGE, SOUL, VISION, DREAM, ILLUSION = 10940, 11083, 11137, 11176, 16204
local LESSER_MAGIC, GREATER_MAGIC, LESSER_ASTRAL, GREATER_ASTRAL = 10938, 10939, 10998, 11082
local LESSER_MYSTIC, GREATER_MYSTIC, LESSER_NETHER, GREATER_NETHER = 11134, 11135, 11174, 11175
local LESSER_ETERNAL, GREATER_ETERNAL = 16202, 16203
local SMALL_GLIMMERING, LARGE_GLIMMERING, SMALL_GLOWING, LARGE_GLOWING = 10978, 11084, 11138, 11139
local SMALL_RADIANT, LARGE_RADIANT, SMALL_BRILLIANT, LARGE_BRILLIANT = 11177, 11178, 14343, 14344
local NEXUS = 20725
local DISENCHANT_SPELL, WEAPON, ARMOR = 13262, 2, 4

-- { highest item level of the bracket, { material, chance %, fewest, most }, ... }; the last bracket also covers
-- anything above it
local UNCOMMON_ARMOR = {
    { 15, { STRANGE, 80, 1, 2 }, { LESSER_MAGIC, 20, 1, 2 } },
    { 20, { STRANGE, 75, 2, 3 }, { GREATER_MAGIC, 20, 1, 2 }, { SMALL_GLIMMERING, 5, 1, 1 } },
    { 25, { STRANGE, 75, 4, 6 }, { LESSER_ASTRAL, 15, 1, 2 }, { SMALL_GLIMMERING, 10, 1, 1 } },
    { 30, { SOUL, 75, 1, 2 }, { GREATER_ASTRAL, 20, 1, 2 }, { LARGE_GLIMMERING, 5, 1, 1 } },
    { 35, { SOUL, 75, 2, 5 }, { LESSER_MYSTIC, 20, 1, 2 }, { SMALL_GLOWING, 5, 1, 1 } },
    { 40, { VISION, 75, 1, 2 }, { GREATER_MYSTIC, 20, 1, 2 }, { LARGE_GLOWING, 5, 1, 1 } },
    { 45, { VISION, 75, 2, 5 }, { LESSER_NETHER, 20, 1, 2 }, { SMALL_RADIANT, 5, 1, 1 } },
    { 50, { DREAM, 75, 1, 2 }, { GREATER_NETHER, 20, 1, 2 }, { LARGE_RADIANT, 5, 1, 1 } },
    { 55, { DREAM, 75, 2, 6 }, { LESSER_ETERNAL, 20, 1, 2 }, { SMALL_BRILLIANT, 5, 1, 1 } },
    { 60, { ILLUSION, 75, 1, 2 }, { GREATER_ETERNAL, 20, 1, 2 }, { LARGE_BRILLIANT, 5, 1, 1 } },
    { 65, { ILLUSION, 75, 2, 5 }, { GREATER_ETERNAL, 20, 2, 3 }, { LARGE_BRILLIANT, 5, 1, 1 } },
}
local UNCOMMON_WEAPON = {
    { 15, { LESSER_MAGIC, 80, 1, 2 }, { STRANGE, 20, 1, 2 } },
    { 20, { GREATER_MAGIC, 75, 1, 2 }, { STRANGE, 20, 2, 3 }, { SMALL_GLIMMERING, 5, 1, 1 } },
    { 25, { GREATER_MAGIC, 75, 1, 2 }, { STRANGE, 15, 4, 6 }, { SMALL_GLIMMERING, 10, 1, 1 } },
    { 30, { GREATER_MAGIC, 75, 1, 2 }, { SOUL, 20, 1, 2 }, { LARGE_GLIMMERING, 5, 1, 1 } },
    { 35, { LESSER_MYSTIC, 75, 1, 2 }, { SOUL, 20, 2, 5 }, { SMALL_GLOWING, 5, 1, 1 } },
    { 40, { GREATER_MYSTIC, 75, 1, 2 }, { VISION, 20, 1, 2 }, { LARGE_GLOWING, 5, 1, 1 } },
    { 45, { LESSER_NETHER, 75, 1, 2 }, { VISION, 20, 2, 5 }, { SMALL_RADIANT, 5, 1, 1 } },
    { 50, { GREATER_NETHER, 75, 1, 2 }, { DREAM, 20, 1, 2 }, { LARGE_RADIANT, 5, 1, 1 } },
    { 55, { LESSER_ETERNAL, 75, 1, 2 }, { DREAM, 20, 2, 5 }, { SMALL_BRILLIANT, 5, 1, 1 } },
    { 60, { GREATER_ETERNAL, 75, 1, 2 }, { ILLUSION, 20, 1, 2 }, { LARGE_BRILLIANT, 5, 1, 1 } },
    { 65, { GREATER_ETERNAL, 75, 2, 3 }, { ILLUSION, 20, 2, 5 }, { LARGE_BRILLIANT, 5, 1, 1 } },
}
local RARE = {
    { 25, { SMALL_GLIMMERING, 100, 1, 1 } },
    { 30, { LARGE_GLIMMERING, 100, 1, 1 } },
    { 35, { SMALL_GLOWING, 100, 1, 1 } },
    { 40, { LARGE_GLOWING, 100, 1, 1 } },
    { 45, { SMALL_RADIANT, 100, 1, 1 } },
    { 50, { LARGE_RADIANT, 100, 1, 1 } },
    { 55, { SMALL_BRILLIANT, 100, 1, 1 } },
    { 92, { LARGE_BRILLIANT, 99.5, 1, 1 }, { NEXUS, 0.5, 1, 1 } },
}
local EPIC = {
    { 45, { SMALL_RADIANT, 100, 2, 4 } },
    { 50, { LARGE_RADIANT, 100, 2, 4 } },
    { 55, { SMALL_BRILLIANT, 100, 2, 4 } },
    { 60, { NEXUS, 100, 1, 1 } },
    { 92, { NEXUS, 33, 1, 1 }, { NEXUS, 67, 2, 2 } },
}

-- Only a plain "yes" counts: an odd answer from another addon's replacement of these calls must not give every
-- character a disenchant value.
local function knows(fn)
    if type(fn) ~= "function" then return false end
    local ok, yes = pcall(fn, DISENCHANT_SPELL)
    return ok and not secret(yes) and (yes == true or yes == 1)
end

local function canDisenchant()
    return knows(C_SpellBook and C_SpellBook.IsSpellKnown) or knows(_G.IsPlayerSpell) or knows(_G.IsSpellKnown)
end

-- What the materials of disenchanting a green, blue or purple weapon or armor sell for, or nil.
local function disenchantValue(quality, itemLevel, classID)
    if type(quality) ~= "number" or type(itemLevel) ~= "number" or (classID ~= WEAPON and classID ~= ARMOR)
        or not canDisenchant() then
        return nil
    end
    local brackets = quality == 2 and (classID == WEAPON and UNCOMMON_WEAPON or UNCOMMON_ARMOR)
        or (quality == 3 and RARE) or (quality == 4 and EPIC) or nil
    if not brackets then return nil end
    local chosen = brackets[#brackets]
    for _, bracket in ipairs(brackets) do
        if itemLevel <= bracket[1] then
            chosen = bracket
            break
        end
    end
    local total = 0
    for i = 2, #chosen do
        local r = chosen[i]
        local price = ownAuctionPrice("item:" .. r[1])
        if price then total = total + price * r[2] / 100 * (r[3] + r[4]) / 2 end
    end
    return positive(math.floor(total))
end

-- The most an item can bring and where that comes from ("auction", "vendor" or "disenchant"). A bind-on-pickup
-- item has no auction price.
local function ownValue(link)
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not getInfo then return nil end
    local ok, name, _, quality, itemLevel, _, _, _, _, _, _, vendor, classID, _, bind = pcall(getInfo, link)
    local loaded = ok and type(name) == "string"
    local best = not (loaded and bind == 1) and ownAuctionPrice(link) or nil
    local source = best and "auction" or nil
    if loaded then
        vendor = positive(vendor)
        if vendor and (not best or vendor > best) then best, source = vendor, "vendor" end
        local de = disenchantValue(quality, itemLevel, classID)
        if de and (not best or de > best) then best, source = de, "disenchant" end
    end
    return best, source
end

local function wwtAPI()
    local q = ns.db and ns.db.quests
    if q and q.wwtIntegration == false then return nil end
    local wwt = _G.WhoWonThatAPI
    return type(wwt) == "table" and type(wwt.GetItemValue) == "function" and wwt or nil
end

-- What a worn item can still bring: a vendor's price or, with Enchanting, its materials (it is bound, so no
-- auction). The amount and "vendor" or "disenchant", or nil.
function ns.SalvageValue(link)
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if secret(link) or type(link) ~= "string" or not getInfo then return nil end
    local ok, name, _, quality, itemLevel, _, _, _, _, _, _, vendor, classID = pcall(getInfo, link)
    if not ok or type(name) ~= "string" then return nil end
    local best = positive(vendor)
    local source = best and "vendor" or nil
    local de = disenchantValue(quality, itemLevel, classID)
    if de and (not best or de > best) then best, source = de, "disenchant" end
    return best, source
end

-- Value of an item (link or ID) in copper and where it comes from, or nil.
function ns.ItemValue(item)
    local link = type(item) == "number" and ("item:" .. item) or item
    if secret(link) or type(link) ~= "string" then return nil end
    local wwt = wwtAPI()
    if wwt then
        local ok, value, source = pcall(wwt.GetItemValue, link)
        if ok and positive(value) then return value, source end
        return nil
    end
    return ownValue(link)
end

-- The Auction House price of an item in copper, or nil. Who Won That gives it as the third answer.
function ns.AuctionPrice(itemID)
    if type(itemID) ~= "number" then return nil end
    local link = "item:" .. itemID
    local wwt = wwtAPI()
    if wwt then
        local ok, value, source, auction = pcall(wwt.GetItemValue, link)
        if not ok then return nil end
        return positive(auction) or (source == "auction" and positive(value)) or nil
    end
    return ownAuctionPrice(link)
end

-- An amount of money, written by Who Won That when its values are used.
function ns.ValueText(copper)
    local wwt = wwtAPI()
    if wwt and type(wwt.FormatMoney) == "function" then
        local ok, text = pcall(wwt.FormatMoney, copper)
        if ok and type(text) == "string" then return text end
    end
    return ns.FormatMoney(copper)
end
