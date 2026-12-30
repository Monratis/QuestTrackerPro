-- Quest Tracker Pro, auction upgrades: the search itself. Prices come from Auctionator's database, or without it from
-- Auctioneer or TradeSkillMaster (Sources.lua), or from our own scan (Scan.lua) when none of them has any. The work runs
-- in small slices and only while asked for.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local A = ns.Auction

local CALLER_ID = "QuestTrackerPro"
-- Work per frame: full while the player waits for it (the auction tab, the open upgrade window), little for a search
-- nobody is looking at (opts.background), least in combat - where a background search does not run at all.
local BUDGET_MS = { full = 26, background = 1, combat = 1 }
-- Items the client does not have yet, looked up per frame: each look-up asks the server, and thousands at once
-- stall the game (every addon also hears about every answer).
local ASKS_PER_FRAME = 300
local ASKS_BACKGROUND = 3
local WAIT_FOR_ITEM = 5 -- seconds an item is waited for before it is left out
local RETRY_WAIT = 0.05 -- seconds between sweeps over items still waiting for the server
local SILENT_AFTER = 2 -- searches an item may be waited for in vain before later ones leave it out at once

---------------------------------------------------------------------------
-- Auctionator
---------------------------------------------------------------------------
local function auctionator()
    local a = _G.Auctionator
    return type(a) == "table" and a or nil
end

local function database()
    local a = auctionator()
    local db = a and type(a.Database) == "table" and a.Database.db
    return type(db) == "table" and db or nil
end

function A.HasAuctionator()
    local a = auctionator()
    return a ~= nil and type(a.API) == "table" and type(a.API.v1) == "table"
end

-- The prices Monra - Libraries ships (MonraAHData), for when nothing fresher is at hand.
local shipped, shippedFrom -- the database made last, and the prices it was made from

local function shippedDatabase()
    local data = _G.MonraAHData
    if type(data) ~= "table" or type(data.Prices) ~= "function" then return nil end
    local prices, at = data.Prices()
    if not prices then return nil end
    if shippedFrom ~= prices then
        local db, history = {}, { [tostring(math.floor(at / 86400))] = true }
        for key, price in pairs(prices) do
            local id = tonumber(key)
            if id then
                db[key] = { m = price, h = history }
            else -- "123+12754": a variant, named by its bonus IDs
                local item, bonuses = key:match("^(%d+)%+([%d%+]+)$")
                if item then
                    local token = "v0x" .. bonuses:gsub("%+", "x")
                    db["gr:" .. item .. ":" .. token] = { m = price, h = history, l = A.Scan.Link(tonumber(item), token) }
                end
            end
        end
        shipped, shippedFrom = db, prices
    end
    return shipped, at
end

function A.HasPriceSource()
    return A.HasAuctionator() or (A.OtherSource ~= nil and A.OtherSource() ~= nil)
        or (A.Scan ~= nil and A.Scan.Supported()) or shippedDatabase() ~= nil
end

-- A new scan can be asked for: Auctionator's, or our own without it.
function A.CanScan()
    return A.HasAuctionator() or (A.Scan ~= nil and A.Scan.Supported())
end

-- The player picked us to scan the auction house instead of Auctionator ("who does what").
function A.OwnScanner()
    local conflicts = ns.Conflicts
    return A.Scan ~= nil and A.Scan.Supported() and conflicts ~= nil and conflicts.Mine ~= nil
        and conflicts.Mine("ahScan")
end

local lastSource -- whose prices the kept scan day and keys are from

-- Auctionator counts its scan days from a fixed date.
local function today()
    if (lastSource == "own" or lastSource == "shipped") and A.Day then return A.Day() end
    local a = auctionator()
    local zero = a and a.Constants and a.Constants.SCAN_DAY_0
    if not zero then
        if not database() and A.Day then return A.Day() end
        return nil
    end
    return math.floor((time() - zero) / 86400)
end

function A.HouseOpen()
    local house = _G.AuctionHouseFrame or _G.AuctionFrame
    return house ~= nil and house:IsShown() and true or false
end

-- Asks Auctionator for a new scan, as its own scan button does; without it, scans ourselves. False when it cannot
-- right now.
function A.Refresh()
    local a = auctionator()
    if not a or A.OwnScanner() then return A.Scan ~= nil and A.HouseOpen() and A.Scan.Start() or false end
    if type(a.State) ~= "table" then return false end
    -- (with the auction house closed Auctionator would start a scan that never ends)
    if not A.HouseOpen() then return false end
    local ok, started = pcall(function()
        local replicate = a.Config and a.Config.Get(a.Config.Options.REPLICATE_SCAN)
        local frame = replicate and a.State.FullScanFrameRef or a.State.IncrementalScanFrameRef
        if not frame then return false end
        -- A full scan is allowed once in 15 minutes: Auctionator would only say so in the chat.
        if replicate and frame.CanInitiate and not frame:CanInitiate() then return false end
        frame:InitiateScan()
        return true
    end)
    return ok and started or false
end

-- What to say when Refresh said no with the auction house open.
function A.RefreshProblem()
    return ns.L.AU_REFRESH_FAILED
end

-- Follows Auctionator's scan (or our own), whoever started it: listener(progress 0..1) while it runs, listener(nil) when it ends.
function A.WatchScan(listener)
    local a = auctionator()
    if A.Scan then A.Scan.Watch(listener) end
    local bus = a and a.EventBus
    if not bus then return end
    local events, names = {}, {}
    for _, scan in pairs({ a.IncrementalScan, a.FullScan }) do
        for _, kind in ipairs({ "ScanStart", "ScanProgress", "ScanComplete", "ScanFailed" }) do
            local name = scan.Events and scan.Events[kind]
            if name then
                events[name] = kind
                names[#names + 1] = name
            end
        end
    end
    pcall(bus.Register, bus, {
        ReceiveEvent = function(_, name, value)
            if events[name] == "ScanStart" then
                listener(0)
            elseif events[name] == "ScanProgress" then
                listener(math.max(0, math.min(1, tonumber(value) or 0)))
            else
                listener(nil, events[name] == "ScanComplete")
            end
        end,
    }, names)
end

local FRESH = 3600 -- prices read at the auction house this recently are not read again by themselves

-- Picked as the scanner: a visit to the auction house scans, when the last scan is an hour old.
function A.AutoScan()
    if not A.OwnScanner() then return false end
    local _, at = A.Scan.Database()
    if at and time() - at < FRESH then return false end
    return A.Scan.Start()
end

-- Opening our tab reads the auction house, unless a scan (ours, or Auctionator's) did so lately. Prices that come with
-- an addon are no such thing, however new.
function A.ScanOnOpen()
    if not A.HouseOpen() or not A.CanScan() then return false end
    local at
    if A.Scan then at = select(2, A.Scan.Database()) end
    local a = auctionator()
    if a and not A.OwnScanner() then
        local state = type(a.SavedState) == "table" and a.SavedState or {}
        at = math.max(at or 0, state.TimeOfLastReplicateScan or 0, state.TimeOfLastBrowseScan or 0)
    end
    if at and time() - at < FRESH then return false end
    return A.Refresh()
end

-- Any new prices in Auctionator's database (a scan, or an ordinary search at the auction house): listener().
function A.WatchPrices(listener)
    local a = auctionator()
    local api = a and type(a.API) == "table" and a.API.v1
    if api and api.RegisterForDBUpdate then
        pcall(api.RegisterForDBUpdate, CALLER_ID, listener)
    elseif not api and A.OtherSource and A.OtherSource() then
        A.WatchOther(listener)
    end
end

-- Shows the item in Auctionator, where it is bought. A suffixed item is searched by its plain name, which finds
-- every variant.
function A.Search(entry)
    local a = auctionator()
    local api = a and type(a.API) == "table" and a.API.v1
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not api then return false end
    local name = getInfo(entry.suffix and ("item:" .. entry.itemID) or entry.link)
    local search = entry.suffix and api.MultiSearch or api.MultiSearchExact
    if not name or not search then return false end
    return (pcall(search, CALLER_ID, { name }))
end

---------------------------------------------------------------------------
-- What Auctionator saw in its latest scan and since
---------------------------------------------------------------------------
-- Auctionator's suffix number -> the bonus ID a link of that suffix carries.
local function bonusBySuffix()
    local a = auctionator()
    local out = {}
    for bonus, index in pairs(a and a.Utilities and a.Utilities.SuffixBonusIDs or {}) do
        out[tostring(index)] = bonus
    end
    return out
end

-- A database key -> itemID and suffix number ("123", "gr:123:7").
function A.ParseKey(key)
    if type(key) ~= "string" then return nil end
    local id, suffix = key:match("^gr:(%d+):(%w+)$")
    if id then return tonumber(id), suffix end
    return tonumber(key:match("^%d+$"))
end

-- The last day Auctionator saw the item, or 0.
local function lastSeen(entry)
    local last = 0
    if type(entry) == "table" and type(entry.h) == "table" then
        for day in pairs(entry.h) do
            local n = tonumber(day)
            if n and n > last then last = n end
        end
    end
    return last
end

-- The day of the latest full scan, from how many items each day was the last one for: a search looks up a handful
-- of items and records them under its own day, which must not hide everything else.
local SCAN_SHARE = 0.1 -- of the busiest day's items
function A.ScanDay(counts)
    local most, scan = 0, 0
    for _, count in pairs(counts) do
        if count > most then most = count end
    end
    for day, count in pairs(counts) do
        if count >= most * SCAN_SHARE and day > scan then scan = day end
    end
    return scan
end

---------------------------------------------------------------------------
-- The job
---------------------------------------------------------------------------
local function currentLevel()
    return UnitLevel("player")
end

local function dualWield()
    return CanDualWield and CanDualWield() and true or false
end

-- What is worn, scored by the same scorer as the auctions. Returns nil while something cannot be read yet; with
-- `final` what still cannot be read scores nothing, so that one odd item never stops the whole search.
local function scoreWorn(scorer, final)
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local worn = {}
    for slot = 1, 18 do
        local link = slot ~= 4 and GetInventoryItemLink("player", slot) -- (4: the shirt)
        if link then
            local itemID, _, _, invType = getInstant(link)
            local score = scorer(link)
            if not score then
                if not final then return nil end
                score = 0
            end
            worn[slot] = { score = score, itemID = itemID, invType = invType, link = link }
        end
    end
    return worn
end

---------------------------------------------------------------------------
-- What is already carried
---------------------------------------------------------------------------
-- The links of the gear in the bags.
local function bagLinks()
    local out = {}
    local container = C_Container
    if not (container and container.GetContainerNumSlots and container.GetContainerItemLink) then return out end
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    for bag = 0, 4 do
        for slot = 1, container.GetContainerNumSlots(bag) or 0 do
            local link = container.GetContainerItemLink(bag, slot)
            if link then
                local _, _, _, invType = getInstant(link)
                local slots = A.SLOTS[invType or ""]
                if slots and slots[1] <= 18 then out[#out + 1] = link end
            end
        end
    end
    return out
end

-- Another value: gear came into or left the bags.
function A.BagSignature()
    local links = bagLinks()
    table.sort(links) -- (only moved around is no change)
    return table.concat(links, ",")
end

-- Puts a better item from the bags where it would be worn. A two-hander only takes the place of a two-hander, and a
-- one-hander or off hand none while one is worn: the bags never change what kind of weapons the list is made for.
local function place(best, item, worn, dual)
    local slots = A.SLOTS[item.invType]
    local twoHanded = worn[16] and worn[16].invType == "INVTYPE_2HWEAPON"
    if slots[1] == 16 or slots[1] == 17 then
        if (item.invType == "INVTYPE_2HWEAPON") ~= (twoHanded and true or false) then return end
        if item.invType == "INVTYPE_WEAPONOFFHAND" and not dual then return end
    end
    local target, gain
    for i, slot in ipairs(slots) do
        local have = best[slot]
        if i == 1 or item.invType ~= "INVTYPE_WEAPON" or (dual and not (have and A.HeldOnly(have))) then
            -- (a unique item in the bags only ever replaces itself)
            if have and have.itemID == item.itemID and A.OneOnly(item.link) then
                target, gain = slot, item.score - have.score
                break
            end
            local score, new = have and have.score or 0, item.score
            if slot == 17 then
                new = new + A.OffHandLoss(item.link)
                if have then score = score + A.OffHandLoss(have.link) end
            end
            if not gain or new - score > gain then target, gain = slot, new - score end
        end
    end
    if target and gain > 0 then best[target] = item end
end

-- What is worn, raised by the gear in the bags that could be worn at `level`: nothing worse than what is already
-- carried is listed. An item from the bags has `.bag`.
local function carriedGear(worn, scorer, level, pole)
    local best, twoHander = {}, nil
    for slot, have in pairs(worn) do best[slot] = have end
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local canUse = ns.TrackerShare and ns.TrackerShare.C.canUse
    local dual = dualWield()
    for _, link in ipairs(bagLinks()) do
        local itemID, _, _, invType = getInstant(link)
        local name, _, _, _, required = getInfo(link)
        if name and (required or 0) <= level and not A.NeverRanged(invType) then
            local usable, training = true, nil
            if canUse then usable, training = canUse(itemID, level) end
            -- (searched ahead: the tooltip is red for the level alone)
            if usable and not training and ((required or 0) > currentLevel() or A.Wearable(link)) then
                local score = scorer(link)
                if score and score > 0 then
                    local item = { score = score, itemID = itemID, invType = invType, link = link, bag = true }
                    -- (without the pole the hands are free: the carried two-hander is weighed against the pair below)
                    if pole and invType == "INVTYPE_2HWEAPON" then
                        if not twoHander or score > twoHander.score then twoHander = item end
                    else
                        place(best, item, worn, dual)
                    end
                end
            end
        end
    end
    if twoHander and twoHander.score > (best[16] and best[16].score or 0) + (best[17] and best[17].score or 0) then
        best[16], best[17] = twoHander, nil
    end
    return best
end

local POLE_SUBCLASS, DAGGER_SUBCLASS = 20, 15

local function weaponSubclass(link)
    if not link then return nil end
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local _, _, _, _, _, classID, subClassID = getInstant(link)
    return classID == 2 and subClassID or nil
end

---------------------------------------------------------------------------
-- A main hand and an off hand in place of a two-hander: neither may be worth it alone
---------------------------------------------------------------------------
local MAIN_HAND = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true }
local OFF_HAND = { INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true, INVTYPE_WEAPONOFFHAND = true }
local SHORTLIST = 12 -- of each hand, the strongest on sale (each one's tooltip is read)

local function isMainHalf(invType) return MAIN_HAND[invType] == true end
local function isOffHalf(invType, dual)
    if invType == "INVTYPE_WEAPONOFFHAND" or invType == "INVTYPE_WEAPON" then return dual end
    return OFF_HAND[invType] == true
end

-- What an item costs together with the other half of its set.
function A.Cost(item)
    return (item.price or 0) + (item.partner and item.partner.price or 0)
end

-- The sets that beat the two-hander (and any pair already in the bags): each is listed as the auction item that
-- completes it, with `.partner`. halves = the one-hand and off-hand auctions that are no upgrade alone.
local function addSets(job, halves, worn, scorer, level, dual, wearsIt)
    local main = worn[16]
    if not main or main.invType ~= "INVTYPE_2HWEAPON" then return end
    local mains, offs = {}, {}
    table.sort(halves, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        if a.price ~= b.price then return a.price < b.price end
        return a.link < b.link
    end)
    local function take(list, item)
        if #list < SHORTLIST and wearsIt(item) then list[#list + 1] = item end
    end
    for _, item in ipairs(halves) do
        if isMainHalf(item.invType) then take(mains, item) end
        if isOffHalf(item.invType, dual) then take(offs, item) end
    end

    -- (a weapon's score as it counts in the off hand)
    local offScores = {}
    local function asOff(half)
        local score = offScores[half]
        if not score then
            score = half.score + A.OffHandLoss(half.link)
            offScores[half] = score
        end
        return score
    end

    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local canUse = ns.TrackerShare and ns.TrackerShare.C.canUse
    local bagMains, bagOffs = {}, {}
    for _, link in ipairs(bagLinks()) do
        local itemID, _, _, invType = getInstant(link)
        local name, _, quality, _, required, _, _, _, _, icon = getInfo(link)
        if name and (required or 0) <= level and (isMainHalf(invType) or isOffHalf(invType, dual)) then
            local usable, training = true, nil
            if canUse then usable, training = canUse(itemID, level) end
            local score = usable and not training and ((required or 0) > currentLevel() or A.Wearable(link))
                and scorer(link)
            if score and score > 0 then
                local own = { itemID = itemID, invType = invType, link = link, shownLink = link, name = name,
                    quality = quality, icon = icon, score = score, price = 0, bag = true, required = required }
                if isMainHalf(invType) then
                    bagMains[#bagMains + 1] = own
                end
                if isOffHalf(invType, dual) then
                    bagOffs[#bagOffs + 1] = own
                end
            end
        end
    end
    -- what there is to beat: the two-hander, or a pair that is already carried
    local base = main.score
    -- (two different things from the bags: one one-hander is not a pair)
    for _, m in ipairs(bagMains) do
        for _, o in ipairs(bagOffs) do
            if m ~= o and not (m.link == o.link and m.itemID == o.itemID and A.OneOnly(m.link)) then
                base = math.max(base, m.score + asOff(o))
            end
        end
    end

    local function fits(m, o)
        if m.bag and o.bag then return false end
        -- (one auction is one item, and a unique item is worn once)
        if m.key and m.key == o.key then return false end
        if m.itemID == o.itemID and A.OneOnly(m.link) then return false end
        return m.score + asOff(o) - base > 0.001
    end
    local function record(item, other, off)
        local set = {}
        for k, v in pairs(item) do set[k] = v end
        set.partner, set.note = other, "set"
        set.delta = item.score + other.score - base + A.OffHandLoss(off.link)
            + A.HitCorrection(item, worn, main, nil, other)
        if set.delta <= 0.001 then return end
        set.pct = A.Percent(set.delta, base, worn)
        job.found[#job.found + 1] = set
    end
    -- For each auction item: the partner that gains the most, and the cheapest one that still gains something.
    local used = {}
    local function pairUp(list, others, bagOthers, isMain)
        for _, item in ipairs(list) do
            local strongest, cheapest
            local function consider(other)
                local m, o = isMain and item or other, isMain and other or item
                if not fits(m, o) then return end
                local function worth(half) return isMain and asOff(half) or half.score end
                if not strongest or worth(other) > worth(strongest)
                    or (worth(other) == worth(strongest) and other.price < strongest.price) then strongest = other end
                if not cheapest or other.price < cheapest.price
                    or (other.price == cheapest.price and worth(other) > worth(cheapest)) then cheapest = other end
            end
            for _, other in ipairs(bagOthers) do consider(other) end
            -- (a set of two auctions is listed once, under its main hand)
            if isMain then for _, other in ipairs(others) do consider(other) end end
            if strongest then
                record(item, strongest, isMain and strongest or item)
                used[item] = true
                if cheapest ~= strongest then record(item, cheapest, isMain and cheapest or item) end
            end
        end
    end
    pairUp(mains, offs, bagOffs, true)
    -- an off hand that completes a main hand already carried
    local alone = {}
    for _, item in ipairs(offs) do
        if not used[item] then alone[#alone + 1] = item end
    end
    pairUp(alone, {}, bagMains, false)
end

---------------------------------------------------------------------------
-- A rogue's strikes from behind need a dagger
---------------------------------------------------------------------------
local MUTILATE = { 399956, 1241582, 1241584 }
local BACKSTAB_AMBUSH = { 53, 2589, 2590, 2591, 8721, 11279, 11280, 11281, 25300,
    8676, 8724, 8725, 11267, 11268, 11269 }

local function knowsAny(ids)
    local known = (C_SpellBook and C_SpellBook.IsSpellKnown) or IsPlayerSpell
    if not known then return false end
    for _, id in ipairs(ids) do
        local ok, yes = pcall(known, id)
        if ok and yes == true then return true end
    end
    return false
end

-- Marks a weapon that would take a dagger out of a hand where an ability needs it. It stays listed.
local function markDaggers(found, class, worn, dual)
    if class ~= "ROGUE" or not worn[16] or weaponSubclass(worn[16].link) ~= DAGGER_SUBCLASS then return end
    local mutilate = knowsAny(MUTILATE)
    if not mutilate and not knowsAny(BACKSTAB_AMBUSH) then return end
    for _, item in ipairs(found) do
        local kind = weaponSubclass(item.link)
        if kind and kind ~= DAGGER_SUBCLASS and (MAIN_HAND[item.invType] or item.invType == "INVTYPE_2HWEAPON"
            or (mutilate and item.invType == "INVTYPE_WEAPONOFFHAND")) then
            local off = item.invType == "INVTYPE_WEAPON" and dual and not mutilate
                and A.WornFor(item, worn) ~= worn[16]
            if not off and item.note ~= "set" then item.note = "dagger" end
        end
    end
end

-- What a row's warning or remark says, or nil.
function A.NoteText(item)
    if item.note == "offhand" then return ns.L.AU_OFFHAND_EMPTY end
    if item.note == "dagger" then return ns.L.AU_NEEDS_DAGGER end
    if item.note == "set" and item.partner then return ns.L.AU_SET:format(item.partner.name) end
    return nil
end

-- The tooltip's line about the other half of a set.
function A.SetText(item)
    local other = item.partner
    if not other then return nil end
    if other.bag then return ns.L.AU_SET_TIP_BAG:format(other.name) end
    return ns.L.AU_SET_TIP:format(other.name, ns.FormatMoney(math.floor(other.price + 0.5)))
end

---------------------------------------------------------------------------
-- What is kept between searches
---------------------------------------------------------------------------
-- The database holds everything that was ever on sale; only a small part of it can be worn. What each key is, is
-- worked out once, and the day of the latest scan and the scores are remembered until Auctionator scans again.
local kinds, scanDay, scores, scoresFor = {}, nil, {}, nil
-- What was on sale that a character of `level` could wear, for searches that ask to reuse it (the upgrade window:
-- a change of gear or quests then only compares again). forgotten counts the scans since login.
local pool, forgotten = nil, 0
-- Both hold for the whole session: the tooltips already found wearable (by link; a skill is only ever gained), and
-- the items the server has not answered for (itemID -> searches that gave up on it).
local wearable, silent = {}, {}

function A.Forget()
    pool, forgotten = nil, forgotten + 1
    kinds, scanDay = {}, nil
    scores, scoresFor = {}, nil
    if A.ForgetOther then A.ForgetOther() end
end

-- Single searches added prices: the list on the screen takes them over, and what was kept for the next search is
-- dropped, so that new auctions are in it. The classification of keys and the scores stay.
function A.Reprice(list)
    pool, forgotten = nil, forgotten + 1
    local db = database()
    -- (a list from our own scan keeps our prices)
    if not db or lastSource == "own" or lastSource == "shipped" then return end
    for _, item in ipairs(list or {}) do
        for _, half in ipairs({ item, item.partner }) do
            local entry = half.key and db[half.key]
            if entry and (entry.m or 0) > 0 then half.price = entry.m end
        end
    end
end

-- itemID -> required level, kept between sessions: an item too high for the character is not asked for again (it
-- never changes within one game build).
local function requiredLevels()
    local q = ns.InitDB and ns.InitDB().quests
    if not q then return {} end
    local build = GetBuildInfo and select(2, GetBuildInfo()) or "?"
    local store = q.upgradeLevels
    if type(store) ~= "table" or store.build ~= build or type(store.items) ~= "table" then
        store = { build = build, items = {} }
        q.upgradeLevels = store
    end
    return store.items
end

-- The weights of a scale changed: what was scored by them is scored again.
function A.ForgetScores()
    scores, scoresFor = {}, nil
end

-- Pawn keeps no stamp of its weights: its own setters are hooked, once, when a list first wants to know.
local weightListeners, hooked = {}, false

function A.OnWeights(listener)
    weightListeners[#weightListeners + 1] = listener
    if hooked then return end
    hooked = true
    local function changed()
        A.ForgetScores()
        -- (this runs inside Pawn's own calls: an error of ours must not reach it)
        for _, fn in ipairs(weightListeners) do
            local ok, err = pcall(fn)
            if not ok and geterrorhandler then geterrorhandler()(err) end
        end
    end
    for _, name in ipairs({ "PawnSetStatValue", "PawnSetScaleNormalizationFactor", "PawnImportScale",
        "PawnResetScalesCore" }) do
        if type(_G[name]) == "function" and hooksecurefunc then hooksecurefunc(name, changed) end
    end
end

-- What a search is made with: another answer later means the list is out of date.
function A.Key()
    local scale, _, engine = A.Scale()
    if not scale then return "" end
    local weights = engine.stamp and engine.stamp(scale.id) or ""
    return engine.id .. "/" .. scale.id .. "/" .. UnitLevel("player") .. "/" .. A.Ahead() .. "/" .. weights
end

-- Auctions are looked at only when they require a level this close to the character's, below or above.
A.LEVEL_SPAN = 5

-- How many levels ahead the player wants the lists for (0..LEVEL_SPAN).
function A.Ahead()
    local n = math.floor(tonumber(A.Settings().ahead) or 0)
    return math.max(0, math.min(A.LEVEL_SPAN, n))
end

-- True when an auction requiring `required` is too old to bother with. No requirement (0) says nothing about the
-- item's worth, and an empty slot takes anything: both stay. (With a two-hander worn the off hand is not empty.)
-- Near the last level the window stops moving: a fresh 60 still wears levelling gear, so it reaches down to 50.
local function outgrown(item, required, level, worn, twoHanded)
    if item.questID or item.boss or item.extra then return false end
    local cap = GetMaxPlayerLevel and GetMaxPlayerLevel() or 60
    local lowest = math.min(level, cap - A.LEVEL_SPAN) - A.LEVEL_SPAN
    if not required or required <= 0 or required >= lowest then return false end
    for _, slot in ipairs(A.SLOTS[item.invType] or {}) do
        if not worn[slot] and not (slot == 17 and twoHanded) then return false end
    end
    return true
end

local IC_WEAPON, IC_ARMOR, IC_PROJECTILE, IC_QUIVER = 2, 4, 6, 11
-- Ranged weapon subclass -> the ammo it shoots (projectile subclass) and the quiver or pouch for it.
local AMMO_FOR = { [2] = { 2, 2 }, [18] = { 2, 2 }, [3] = { 3, 3 } }
local SHIELD_CLASSES = { WARRIOR = true, PALADIN = true, SHAMAN = true }
local RELIC_CLASSES = { [7] = "PALADIN", [8] = "DRUID", [9] = "SHAMAN" }
local DUAL_WIELD_LEVEL = { ROGUE = 10, WARRIOR = 20, HUNTER = 20 }

-- false for what can never be listed, else what the key stands for.
local function classify(key)
    local id, suffix = A.ParseKey(key)
    if not id then return false end
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local _, _, _, invType, _, classID, subClassID = getInstant(id)
    local gear = (classID == IC_WEAPON or classID == IC_ARMOR) and A.SLOTS[invType or ""]
    local extra = (classID == IC_QUIVER and "quiver") or (classID == IC_PROJECTILE and "ammo") or nil
    if not gear and not extra then return false end
    if extra == "ammo" then invType = "INVTYPE_AMMO" end
    if extra == "quiver" then invType = "INVTYPE_QUIVER" end
    return { itemID = id, suffix = suffix, invType = invType, classID = classID, subClassID = subClassID, extra = extra }
end

---------------------------------------------------------------------------
-- Bags, quivers and ammo
---------------------------------------------------------------------------
local function isRed(color)
    return color ~= nil and color.r > 0.9 and color.g < 0.2 and color.b < 0.2
end

local function tooltipLines(link)
    local data = C_TooltipInfo and C_TooltipInfo.GetHyperlink(link)
    return data and data.lines
end

-- The game writes in red on an item's tooltip what keeps this character from wearing it: class, armor or weapon
-- skill, profession, faction, reputation or level.
function A.Wearable(link)
    local lines = tooltipLines(link)
    if not lines then return true end
    for i = 2, #lines do
        local line = lines[i]
        if (line.leftText and line.leftText ~= "" and isRed(line.leftColor))
            or (line.rightText and line.rightText ~= "" and isRed(line.rightColor)) then
            return false
        end
    end
    return true, true
end

-- The same for the search, which asks again for every upgrade it lists: a yes that was read off a tooltip is kept.
local function wears(link)
    if wearable[link] then return true end
    local yes, read = A.Wearable(link)
    if yes and read then wearable[link] = true end
    return yes
end

-- The number a tooltip line of the game's `template` carries ("%d Slot %s"), or nil.
local function tooltipNumber(link, template, fallback)
    local pattern = (template or fallback):gsub("%%%d?%$?[ds]", "\1", 1):gsub("%%%d?%$?[ds]", "\2")
    pattern = pattern:gsub("%p", "%%%0"):gsub("\1", "([%%d%%.,]+)"):gsub("\2", ".-")
    for _, line in ipairs(tooltipLines(link) or {}) do
        local found = line.leftText and line.leftText:match(pattern)
        if found then return tonumber((found:gsub(",", "."))) end
    end
    return nil
end

local function slotsOf(link)
    return tooltipNumber(link, CONTAINER_SLOTS, "%d Slot %s")
end

local function damageOf(link)
    return tooltipNumber(link, AMMO_DAMAGE_TEMPLATE, "Adds %s damage per second")
end

-- The ammo in the ammo slot. The client may give only the item's id for that slot, not its link.
local function equippedAmmo()
    local slot = INVSLOT_AMMO or 0
    local link = GetInventoryItemLink("player", slot)
    if link then return link end
    local id = GetInventoryItemID and GetInventoryItemID("player", slot)
    if not id then return nil end
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local _, full = getInfo(id)
    return full or ("item:" .. id)
end

-- With nothing to read in the ammo slot: the strongest ammo of the right kind in the bags that can be shot now.
local function bagAmmo(subClass)
    local container = C_Container
    if not (container and container.GetContainerNumSlots and container.GetContainerItemLink) then return nil end
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local best, most, seen = nil, 0, {}
    for bag = 0, 4 do
        for slot = 1, container.GetContainerNumSlots(bag) or 0 do
            local link = container.GetContainerItemLink(bag, slot)
            if link and not seen[link] then
                seen[link] = true
                local classID, subClassID = select(6, getInstant(link))
                if classID == IC_PROJECTILE and subClassID == subClass and A.Wearable(link) then
                    local damage = damageOf(link)
                    if damage and damage > most then best, most = link, damage end
                end
            end
        end
    end
    return best
end

-- What is carried now: for a hunter, the quiver, the ammo in use and what the ranged weapon shoots.
-- A.carriedExtra keeps the quiver and ammo themselves, for the lists to show what is worn.
local function carried(class)
    local out = {}
    A.carriedExtra = {}
    if class ~= "HUNTER" then return out end
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local getSlots = C_Container and C_Container.GetContainerNumSlots
    local toSlot = C_Container and C_Container.ContainerIDToInventoryID
    if getSlots and toSlot then
        for bag = 1, 4 do
            local link = GetInventoryItemLink("player", toSlot(bag))
            local classID
            if link then classID = select(6, getInstant(link)) end
            if classID == IC_QUIVER then
                out.quiver = getSlots(bag)
                A.carriedExtra.quiver = { link = link, itemID = getInstant(link), invType = "INVTYPE_QUIVER", score = 0 }
            end
        end
    end
    local ranged = GetInventoryItemLink("player", 18)
    if ranged then
        local classID, subClassID = select(6, getInstant(ranged))
        out.shoots = classID == IC_WEAPON and AMMO_FOR[subClassID] or nil
    end
    local ammo = equippedAmmo() or (out.shoots and bagAmmo(out.shoots[1]))
    out.ammo = ammo and damageOf(ammo) or 0
    if ammo then
        A.carriedExtra.ammo = { link = ammo, itemID = getInstant(ammo), invType = "INVTYPE_AMMO", score = 0 }
    end
    return out
end

-- How much a quiver or ammo adds over what is carried, and the amount it is measured against.
local function compareExtra(item, have, class)
    if class ~= "HUNTER" or not have.shoots then return nil end
    local value, old
    if item.extra == "quiver" then
        if item.subClassID ~= have.shoots[2] then return nil end
        value, old = slotsOf(item.link), have.quiver or 0
    else
        if item.subClassID ~= have.shoots[1] then return nil end
        value, old = damageOf(item.link), have.ammo
    end
    if not value or not old then return nil end
    return value - old, old
end

---------------------------------------------------------------------------
-- The search
---------------------------------------------------------------------------
-- The score of an item on the scale in use, remembered: Pawn reads a tooltip for each.
local function scoreOf(cache, scorer, link)
    local score = cache[link]
    if score == nil then
        local unsure
        score, unsure = scorer(link)
        if not unsure then cache[link] = score end
    end
    return score
end

-- True when this class can never wear `kind` at `level`, known before asking the server about the item.
local function neverWearable(kind, class, level, heaviest, wields)
    if kind.classID == IC_ARMOR then
        if kind.invType == "INVTYPE_RELIC" or RELIC_CLASSES[kind.subClassID] then
            return RELIC_CLASSES[kind.subClassID] ~= class
        end
        if kind.subClassID == 6 then return not SHIELD_CLASSES[class] end
        return kind.invType ~= "INVTYPE_CLOAK" and (kind.subClassID or 0) >= 1 and kind.subClassID <= 4
            and kind.subClassID > heaviest
    end
    if kind.classID == IC_WEAPON then
        -- (a hunter shoots: a thrown weapon is never offered in place of a bow, gun or crossbow)
        if class == "HUNTER" and kind.invType == "INVTYPE_THROWN" then return true end
        local dwLevel = DUAL_WIELD_LEVEL[class]
        if kind.invType == "INVTYPE_WEAPONOFFHAND" and (not dwLevel or level < dwLevel) then
            return true
        end
        return wields ~= nil and not wields(kind.subClassID, level)
    end
    return false
end

-- True when current gear or ammo type already rules out `item` without reading or scoring it.
local function cannotEquipNow(item, class, have, dual)
    if item.extra then
        if item.extra == "quiver" then
            return class ~= "HUNTER" or not have.shoots or item.subClassID ~= have.shoots[2]
        elseif item.extra == "ammo" then
            return class ~= "HUNTER" or not have.shoots or item.subClassID ~= have.shoots[1]
        end
        return false
    end
    if item.invType == "INVTYPE_WEAPONOFFHAND" and not dual then return true end
    return false
end

local combined, combinedOwn, combinedBase -- the two sets of prices below, joined once per pair

-- A scan of ours together with the prices Monra - Libraries has: of two prices of an item the one read later wins,
-- and what only one of them saw is kept, so a scan that missed an item does not take it out of the search.
local function withShipped(own, at)
    local base, fetched = shippedDatabase()
    if not base then return own end
    if combinedOwn ~= own or combinedBase ~= base then
        local older, newer = base, own
        if fetched > at then older, newer = own, base end
        combined, combinedOwn, combinedBase = {}, own, base
        -- (all under the day of the later reading: by its own day an older price would count as no longer on sale)
        local history = { [tostring(math.floor(math.max(at, fetched) / 86400))] = true }
        local function take(prices)
            for key, entry in pairs(prices) do combined[key] = { m = entry.m, h = history, l = entry.l } end
        end
        take(older)
        take(newer)
    end
    return combined
end

-- Auctionator's database; without it our own scan of the last day, else what another addon has, else our older scan.
-- Our scan is always filled up with Monra - Libraries' prices (withShipped).
local function choose(pause)
    if A.OwnScanner() then
        local mine, when = A.Scan.Database()
        if mine and time() - when < 86400 then return withShipped(mine, when), "own" end
    end
    local db = database()
    local base, fetched = shippedDatabase()
    -- (an Auctionator that has seen nothing yet must not hide the shipped prices)
    if db and (not base or next(db)) then return db, "auctionator" end
    local own, at
    if A.Scan then own, at = A.Scan.Database() end
    if own and time() - at < 86400 then return withShipped(own, at), "own" end
    local other = A.OtherDatabase and A.OtherDatabase(pause)
    if other and next(other) then return other, "other" end
    if base and (not own or fetched > at) then return base, "shipped" end
    if own then return withShipped(own, at), "own" end
    -- (an empty table: no prices yet, which a scan of ours can change)
    return other or (A.Scan and A.Scan.Supported() and {}) or nil, "none"
end

local function prices(pause)
    local db, source = choose(pause)
    if lastSource and lastSource ~= source then A.Forget() end
    lastSource = source
    return db
end

-- The job runs as a coroutine: `pause` hands the frame back once the slice is used up.
local function run(job, pause)
    local db = prices(pause)
    if not db and not job.quests then return "no_source" end
    db = db or {}
    local scorer = A.Scorer()
    if not scorer then return "no_scale" end
    local level = job.level or currentLevel()
    local wanted = A.Key()
    local saved = A.ScoreStore and A.ScoreStore()
    if not saved and wanted ~= scoresFor then scores, scoresFor = {}, wanted end
    -- (this job's own hold on the caches: a new scan or another job's scale replaces them between two slices)
    local kinds, scored = kinds, saved or scores

    local class = select(2, UnitClass("player"))
    local heaviest = A.BestArmor(class, level)

    -- Too heavy an armor, shields/relics/off-hands or weapons the class cannot hold: dropped before asking the server.
    local wields = ns.TrackerShare and ns.TrackerShare.C.classWields
    local function never(kind)
        return neverWearable(kind, class, level, heaviest, wields)
    end

    local function onSale()
        -- The keys first, in one go: Auctionator may add to the table between two frames.
        local keys = {}
        for key in pairs(db) do keys[#keys + 1] = key end
        local mine, last, counts = {}, {}, not scanDay and {} or nil
        for i, key in ipairs(keys) do
            local kind = kinds[key]
            if kind == nil then
                kind = classify(key)
                kinds[key] = kind
            end
            if kind then
                local day = lastSeen(db[key])
                local idx = #mine + 1
                mine[idx] = key
                last[idx] = day
                if counts and day > 0 then counts[day] = (counts[day] or 0) + 1 end
            end
            if i % 200 == 0 then pause(i, #keys) end
        end
        if not scanDay and counts then
            local day = A.ScanDay(counts)
            scanDay = day > 0 and day or nil
        end
        local since, now = scanDay or 0, today()
        job.age = now and since > 0 and math.max(0, now - since) or nil
        job.empty = since == 0
        local suffixed = {}
        for i, key in ipairs(mine) do
            local kind = kinds[key]
            if kind.suffix and last[i] >= since then suffixed[kind.itemID] = true end
        end

        local bonus = bonusBySuffix()
        local candidates = {}
        for i, key in ipairs(mine) do
            local entry, kind = db[key], kinds[key]
            local id, suffix = kind.itemID, kind.suffix
            local hunterOnly = kind.extra == "ammo" or kind.extra == "quiver"
            if last[i] > 0 and last[i] >= since and entry and (entry.m or 0) > 0 and (suffix or not suffixed[id])
                and not never(kind) and (class == "HUNTER" or not hunterOnly) then
                local link = "item:" .. id
                if suffix then
                    -- (our own scan keeps the link in .l; in Auctionator's database .l is a table of day lows)
                    link = type(entry.l) == "string" and entry.l
                        or bonus[suffix] and (link .. "::::::::::::1:" .. bonus[suffix]) or nil
                end
                if link then
                    candidates[#candidates + 1] = { key = key, itemID = id, suffix = suffix, link = link, price = entry.m,
                        invType = kind.invType, classID = kind.classID, subClassID = kind.subClassID, extra = kind.extra }
                end
            end
            if i % 200 == 0 then pause(i, #mine) end
        end

        return candidates, since
    end

    local candidates = {}
    if job.reuse and pool and pool.level == level then
        -- Fresh tables for this search (the last list may still be on the screen), with the prices of now.
        for i, kept in ipairs(pool.items) do
            local entry = db[kept.key]
            if entry and (entry.m or 0) > 0 then
                candidates[#candidates + 1] = { key = kept.key, itemID = kept.itemID, suffix = kept.suffix,
                    link = kept.link, price = entry.m, invType = kept.invType, classID = kept.classID,
                    subClassID = kept.subClassID, extra = kept.extra }
            end
            if i % 200 == 0 then pause(i, #pool.items) end
        end
        local now = today()
        job.age = now and math.max(0, now - pool.day) or nil
    else
        local since = forgotten
        local day
        candidates, day = onSale()
        -- (not kept when a scan finished meanwhile, or while there are no prices yet)
        if job.reuse and since == forgotten and not job.empty then
            local keep = {}
            for i, item in ipairs(candidates) do
                keep[i] = { key = item.key, itemID = item.itemID, suffix = item.suffix, link = item.link,
                    invType = item.invType, classID = item.classID, subClassID = item.subClassID, extra = item.extra }
            end
            pool = { level = level, items = keep, day = day }
        end
    end

    -- Quest rewards are scored in the same pass, by the same scale, against the same gear.
    if job.quests then
        for i, q in ipairs(job.quests(level, pause)) do
            if i % 100 == 0 then pause(0, 0) end
            local kind = classify(tostring(q.itemID))
            if kind and not kind.extra and not never(kind) then
                candidates[#candidates + 1] = { itemID = q.itemID, link = "item:" .. q.itemID, price = 0,
                    invType = kind.invType, classID = kind.classID, subClassID = kind.subClassID,
                    questID = q.questID, steps = q.steps, dungeon = q.dungeon, boss = q.boss }
            end
        end
    end

    local worn = scoreWorn(scorer)
    local started = GetTime()
    while not worn do
        pause(0, #candidates, true)
        if job.held then job.held, started = nil, GetTime() end
        worn = scoreWorn(scorer, GetTime() - started > WAIT_FOR_ITEM)
    end
    -- (a fishing pole is no weapon to beat: the carried weapons are)
    local pole = worn[16] and weaponSubclass(worn[16].link) == POLE_SUBCLASS
    if pole then worn[16] = nil end
    worn = carriedGear(worn, scorer, level, pole)
    job.worn = worn
    local have = carried(class)

    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local isCached = C_Item and C_Item.IsItemDataCachedByID
    local requestLoad = C_Item and C_Item.RequestLoadItemDataByID
    local dual = dualWield()
    local twoHanded = worn[16] and worn[16].invType == "INVTYPE_2HWEAPON"
    local canUse = ns.TrackerShare and ns.TrackerShare.C.canUse
    job.scoring = true -- from here done and total say how far the search is
    -- (above the list's level, up to this one, an item only says when the slot's next upgrade comes)
    local horizon = math.min(currentLevel() + A.LEVEL_SPAN, 60)
    local todo, total, done = candidates, #candidates, 0
    local halves = {} -- while a two-hander is worn: what could be half of a set in its place
    local function isHalf(item)
        return twoHanded and not (item.questID or item.boss or item.extra)
            and (isMainHalf(item.invType) or isOffHalf(item.invType, dual))
    end
    local deadline -- counted from the last time an item arrived
    local misses = 0
    local baseState = {} -- itemID -> true (wearable at level) | false (unwearable) | "silent"
    local lost = 0 -- candidates left out because their item never answers
    local levels = requiredLevels()
    -- (what our own scan was told of required levels: those items need not be asked for)
    local scanned = A.Scan and A.Scan.Levels and A.Scan.Levels() or {}
    local function requires(id) return levels[id] or scanned[id] end
    local askedID = {} -- itemID -> true once RequestLoadItemDataByID has been sent
    local nextRetry = 0
    local function maybePause(forceWait)
        local slice = job.slice
        pause(done, total, forceWait)
        if job.slice ~= slice then misses = 0 end
        -- (held through a fight: that was no time the server had to answer in)
        if job.held then job.held, deadline = nil, deadline and GetTime() + WAIT_FOR_ITEM end
    end
    while #todo > 0 do
        if nextRetry > 0 then
            while GetTime() < nextRetry do
                if GetTime() > deadline then break end
                maybePause(true)
            end
            if GetTime() > deadline then break end
        end
        local waiting, unready, steps = {}, {}, 0
        for _, item in ipairs(todo) do
            steps = steps + 1
            if cannotEquipNow(item, class, have, dual) then
                done = done + 1
                if steps % 32 == 0 then maybePause() end
            else
                -- An item scored before that is no upgrade is done with: the server is not asked about it at all.
                local known = not item.extra and scored[item.link]
                item.score = known or nil
                local gain = known and A.Compare(item, worn, dual)
                if (known and (not gain or gain <= 0.001) and not isHalf(item))
                    or outgrown(item, requires(item.itemID), currentLevel(), worn, twoHanded) then
                    done = done + 1
                    if steps % 32 == 0 then maybePause() end
                else
                    local id = item.itemID
                    local base = baseState[id]
                    if base == nil and (requires(id) or 0) > math.max(level, horizon) then
                        base = false
                        baseState[id] = base
                    end
                    if base == nil and (silent[id] or 0) >= SILENT_AFTER and isCached and not isCached(id) then
                        base = "silent"
                        baseState[id] = base
                    end
                    if base == "silent" then
                        done, lost = done + 1, lost + 1
                        if steps % 32 == 0 then maybePause() end
                    elseif base == false then
                        done = done + 1
                        if steps % 32 == 0 then maybePause() end
                    elseif unready[id] then
                        waiting[#waiting + 1] = item
                        if steps % 32 == 0 then maybePause() end
                    else
                        local name, link, quality, required, icon
                        if base == nil then
                            local checkLink = item.suffix and ("item:" .. id) or item.link
                            if not (askedID[id] and isCached and not isCached(id)) then
                                local _, _, _, _, req
                                name, link, quality, _, req, _, _, _, _, icon = getInfo(checkLink)
                                required = req
                            end
                            if name == nil then
                                unready[id] = true
                                if not askedID[id] then
                                    askedID[id] = true
                                    if requestLoad then requestLoad(id) end
                                    misses = misses + 1
                                end
                            else
                                levels[id] = required
                                local usable, training = true, nil
                                if canUse and not item.extra then
                                    usable, training = canUse(id, math.max(level, required or 0))
                                end
                                base = (required or 0) <= math.max(level, horizon) and usable and not training
                                baseState[id] = base
                            end
                        end

                        -- (the required level may only have been learnt just now)
                        if base == false or outgrown(item, requires(id), currentLevel(), worn, twoHanded) then
                            done = done + 1
                            if steps % 32 == 0 then maybePause() end
                        elseif base == nil then
                            waiting[#waiting + 1] = item
                            maybePause(misses >= (job.background and ASKS_BACKGROUND or ASKS_PER_FRAME))
                        else
                            if item.suffix or not name then
                                local _, _, _, _, req
                                name, link, quality, _, req, _, _, _, _, icon = getInfo(item.link)
                                required = req
                            end
                            local read = name ~= nil
                            local delta, baseScore, note
                            if read then
                                if item.extra then
                                    delta, baseScore = compareExtra(item, have, class)
                                else
                                    if not item.score then item.score = scoreOf(scored, scorer, item.link) end
                                    if item.score then
                                        delta, baseScore, note = A.Compare(item, worn, dual)
                                    else
                                        read = false
                                    end
                                end
                            else
                                unready[id] = true
                            end
                            if not read then
                                waiting[#waiting + 1] = item
                                maybePause(misses >= (job.background and ASKS_BACKGROUND or ASKS_PER_FRAME))
                            else
                                done = done + 1
                                -- (searched ahead: the tooltip is red for the level alone; looked at when the level is there)
                                if delta and delta > 0.001
                                    and ((required or 0) > currentLevel() or wears(item.link)) then
                                    item.delta, item.note = delta, note
                                    if item.extra then
                                        item.pct = baseScore > 0 and delta / baseScore or nil
                                    else
                                        item.pct = A.Percent(delta, baseScore, worn)
                                    end
                                    item.name, item.quality, item.icon, item.required = name, quality, icon, required
                                    item.shownLink = item.suffix and item.link or link
                                    local into = (item.questID or item.boss) and job.questFound or job.found
                                    -- (not yet wearable at the list's level: only says when the slot's next one comes)
                                    if (required or 0) > level then into = job.later end
                                    into[#into + 1] = item
                                elseif item.score and item.score > 0 and isHalf(item) and (required or 0) <= level then
                                    item.name, item.quality, item.icon, item.required = name, quality, icon, required
                                    item.shownLink = item.suffix and item.link or link
                                    halves[#halves + 1] = item
                                end
                                maybePause()
                            end
                        end
                    end
                end
            end
        end
        if not deadline or #waiting < #todo then deadline = GetTime() + WAIT_FOR_ITEM end
        todo = waiting
        if #todo > 0 then
            if GetTime() > deadline then break end
            nextRetry = GetTime() + RETRY_WAIT
            maybePause(true)
        end
    end
    local missed = {}
    for _, item in ipairs(todo) do missed[item.itemID] = true end
    for id in pairs(missed) do silent[id] = (silent[id] or 0) + 1 end
    -- (late: still worth waiting for; unread: everything that could not be looked at)
    job.late, job.unread = #todo, #todo + lost
    if twoHanded then
        addSets(job, halves, worn, scorer, level, dual, function(item)
            return (item.required or 0) > currentLevel() or wears(item.link)
        end)
    end
    markDaggers(job.found, class, worn, dual)
    return "done"
end

local driver
local running -- the search: there is only ever one

local function step()
    local job = running
    if not job then
        driver:Hide()
        return
    end
    if job.background and InCombatLockdown and InCombatLockdown() then
        job.held = true
        return
    end
    job.slice = debugprofilestop()
    local ok, result = coroutine.resume(job.thread)
    if running ~= job then return end -- cancelled or replaced from inside
    if not ok then
        running = nil
        -- (with where it broke inside the job)
        geterrorhandler()(tostring(result) .. (debugstack and "\n" .. debugstack(job.thread) or ""))
        job.onDone(job, "error")
    elseif coroutine.status(job.thread) == "dead" then
        running = nil
        job.onDone(job, result)
    else
        job.onProgress(job)
    end
    if not running then driver:Hide() end
end

function A.Cancel()
    running = nil
    if driver then driver:Hide() end
end

-- Looks for upgrades, instead of any search still running. onProgress(job) after each slice;
-- onDone(job, "done"|"no_source"|"no_scale"|"no_gear"|"error"). job.found = the upgrades, job.age = days since
-- Auctionator's scan. opts = { reuse, quests, background }: with `reuse` the auction's candidates of the last such
-- search are taken while no new scan came; quests(level, pause) lists quest rewards ({ itemID, questID, steps }) to
-- score too; the upgrades among them are job.questFound. With `background` it takes little of each frame and nothing in
-- combat; job.background = false hurries it up.
function A.Find(onProgress, onDone, opts)
    A.Cancel()
    local this = { found = {}, questFound = {}, later = {}, level = opts and opts.level, quests = opts and opts.quests, reuse = opts and opts.reuse, done = 0, total = 0,
        onProgress = onProgress, onDone = onDone, slice = 0, background = opts and opts.background or nil }
    local function pause(done, total, wait)
        this.done, this.total = done, total
        local budget = BUDGET_MS[InCombatLockdown and InCombatLockdown() and "combat"
            or this.background and "background" or "full"]
        if wait or debugprofilestop() - this.slice >= budget then coroutine.yield() end
    end
    this.thread = coroutine.create(function() return run(this, pause) end)
    running = this
    if not driver then
        driver = CreateFrame("Frame")
        driver:SetScript("OnUpdate", perfed("auction search", step))
    end
    driver:Show()
    return this
end

---------------------------------------------------------------------------
-- What the list shows
---------------------------------------------------------------------------
local ARMOR_BEST = { WARRIOR = 4, PALADIN = 4, HUNTER = 3, SHAMAN = 3, ROGUE = 2, DRUID = 2, PRIEST = 1, MAGE = 1,
    WARLOCK = 1 }

-- The heaviest armor kind the class wears at this level: mail and plate come at 40.
function A.BestArmor(class, level)
    local kind = ARMOR_BEST[class] or 1
    if level < 40 and (kind == 4 or kind == 3) then kind = kind - 1 end
    return kind
end

local HANDS_TWO = { INVTYPE_2HWEAPON = true }
local HANDS_ONE = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true,
    INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true }
local VALUE_MIN_SHARE = 0.25 -- "best value" must bring at least this share of the slot's biggest upgrade

local function passes(item, opts)
    if opts.maxPrice and A.Cost(item) > opts.maxPrice then return false end
    -- An empty slot has no percentage and always counts.
    if opts.minGain and opts.minGain > 0 and item.pct and item.pct * 100 < opts.minGain then return false end
    if opts.armorOnly and item.classID == 4 and item.invType ~= "INVTYPE_CLOAK" and item.subClassID
        and item.subClassID >= 1 and item.subClassID <= 4 and item.subClassID < opts.armorOnly then
        return false
    end
    if opts.hands == "two" and HANDS_ONE[item.invType] then return false end
    if opts.hands == "one" and HANDS_TWO[item.invType] then return false end
    return true
end

local function better(a, b)
    if a.delta ~= b.delta then return a.delta > b.delta end
    if A.Cost(a) ~= A.Cost(b) then return A.Cost(a) < A.Cost(b) end
    return a.link < b.link
end

-- The found upgrades as groups by slot: { { group, items = { ... } }, ... } in the order of the slots, each
-- group's biggest upgrade first; items are marked .best and .value. opts = { maxPrice, minGain, armorOnly (lowest
-- armor kind), hands, topN (0: all), hideWorse, only ("both"|"best"|"value": just the items so marked) }.
function A.Rows(found, opts)
    local bySlot, groups = {}, {}
    for _, item in ipairs(found) do
        item.best, item.value = nil, nil
        if passes(item, opts) then
            local group = A.Group(item.invType)
            local g = bySlot[group]
            if not g then
                g = { group = group, order = A.SLOTS[group][1], items = {} }
                bySlot[group] = g
                groups[#groups + 1] = g
            end
            g.items[#g.items + 1] = item
        end
    end
    table.sort(groups, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.group < b.group
    end)
    for _, g in ipairs(groups) do
        table.sort(g.items, better)
        if opts.hideWorse then
            -- Sorted by gain: an item stays only if it is cheaper than everything that gains more.
            local kept, cheapest = {}, math.huge
            for _, item in ipairs(g.items) do
                if A.Cost(item) < cheapest then
                    kept[#kept + 1] = item
                    cheapest = A.Cost(item)
                end
            end
            g.items = kept
        end
        local best = g.items[1]
        best.best = true
        local value
        for _, item in ipairs(g.items) do
            if item.delta >= best.delta * VALUE_MIN_SHARE
                and (not value or A.Cost(item) / item.delta < A.Cost(value) / value.delta) then
                value = item
            end
        end
        value.value = true
        -- (a list of the marked items has no use for the count per slot, which could cut the best value off)
        local n = not opts.only and opts.topN
        if opts.only then
            local marked = {}
            for _, item in ipairs(g.items) do
                local best, value = item.best, item.value
                if (opts.only == "both" and best and value) or (opts.only == "best" and best)
                    or (opts.only == "value" and value) then
                    marked[#marked + 1] = item
                end
            end
            g.items = marked
        elseif n and n > 0 and #g.items > n then
            local top, hasValue = {}, false
            for i = 1, n do
                top[i] = g.items[i]
                hasValue = hasValue or g.items[i] == value
            end
            if not hasValue and n > 1 then top[n] = value end
            g.items = top
        end
    end
    for i = #groups, 1, -1 do
        if #groups[i].items == 0 then table.remove(groups, i) end
    end
    return groups
end

-- What is worn where `item` would go: the weaker of two rings or trinkets. Nil for an empty slot.
function A.WornFor(item, worn)
    if not item then return nil end
    if item.extra then return A.carriedExtra and A.carriedExtra[item.extra] end
    local slots = A.SLOTS[item.invType]
    -- (a two-hander is what a one-hand weapon is measured against: the empty off hand is not "nothing worn")
    local main = worn and worn[16]
    if slots and (slots[1] == 16 or slots[1] == 17) and main and main.invType == "INVTYPE_2HWEAPON" then
        return main
    end
    local low
    for i, slot in ipairs(slots or {}) do
        if i == 1 or item.invType ~= "INVTYPE_WEAPON" or (CanDualWield and CanDualWield()) then
            local have = worn and worn[slot]
            if not (i > 1 and have and A.HeldOnly(have)) then
                if not have then return nil end
                if not low or have.score < low.score then low = have end
            end
        end
    end
    return low
end

-- What an auction item really costs once the gear it replaces (`have`, and the off hand a two-hander takes off) is
-- sold or disenchanted: that price, what comes back and how ("vendor" or "disenchant"). Nil when nothing comes back.
function A.RealCost(item, have, worn)
    -- (an item from the bags is not the one a purchase would take off)
    if item.questID or item.boss or item.extra or not item.price or not have or have.bag then return nil end
    local back, source = ns.SalvageValue(have.link)
    local off = item.invType == "INVTYPE_2HWEAPON" and worn and worn[17]
    if off and off ~= have then
        local more, how = ns.SalvageValue(off.link)
        if more then back, source = (back or 0) + more, source or how end
    end
    if not back then return nil end
    return A.Cost(item) - back, back, source
end

-- The line a tooltip says it with.
function A.RealCostText(item, have, worn)
    local net, back, source = A.RealCost(item, have, worn)
    if not net then return nil end
    local text = source == "disenchant" and ns.L.AU_NET_TIP_DE or ns.L.AU_NET_TIP_VENDOR
    return text:format(ns.FormatMoney(math.floor(back)), ns.FormatMoney(math.floor(math.max(0, net) + 0.5)))
end

-- For the slots with nothing to list: group -> { from = the cheapest price over the limit } or
-- { level = the level the next upgrade needs }.
function A.Hints(found, later, opts)
    local listed, hints = {}, {}
    for _, g in ipairs(A.Rows(found, opts)) do listed[g.group] = true end
    for _, item in ipairs(found) do
        local group = A.Group(item.invType)
        if not listed[group] and opts.maxPrice and A.Cost(item) > opts.maxPrice then
            local hint = hints[group] or {}
            hints[group] = hint
            if not hint.from or A.Cost(item) < hint.from then hint.from = A.Cost(item) end
        end
    end
    for _, item in ipairs(later or {}) do
        local group = A.Group(item.invType)
        if not listed[group] and not (hints[group] and hints[group].from) and item.required then
            local hint = hints[group] or {}
            hints[group] = hint
            if not hint.level or item.required < hint.level then hint.level = item.required end
        end
    end
    return hints
end

-- The upgrade window's picture: per slot the auction's biggest upgrade, its best value (nil when the same item), the
-- best reward of a quest and of a dungeon quest. opts as A.Rows (the price limit leaves quest rewards alone).
function A.Picks(found, questFound, opts)
    local out, byGroup = {}, {}
    local function slot(g)
        local s = byGroup[g.group]
        if not s then
            s = { group = g.group, order = g.order }
            byGroup[g.group] = s
            out[#out + 1] = s
        end
        return s
    end
    local base = { minGain = 0, topN = 0, hands = opts.hands, armorOnly = opts.armorOnly }
    -- (dungeon rewards have their own page: A.Dungeons)
    local world = {}
    for _, item in ipairs(questFound) do
        if not item.dungeon then world[#world + 1] = item end
    end
    for _, g in ipairs(A.Rows(world, base)) do slot(g).quest = g.items[1] end
    base.maxPrice = opts.maxPrice
    for _, g in ipairs(A.Rows(found, base)) do
        local s = slot(g)
        s.best = g.items[1]
        for _, item in ipairs(g.items) do
            if item.value and item ~= s.best then s.value = item end
        end
    end
    table.sort(out, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.group < b.group
    end)
    return out
end

-- The dungeon quests with an upgrade, by dungeon: { { name, gain, items } }, the dungeon that brings the most first.
-- One item per quest (the best of its rewards: only one can be taken), strongest first.
function A.Dungeons(questFound, opts)
    local byQuest, byName, out = {}, {}, {}
    for _, item in ipairs(questFound) do
        if item.dungeon and passes(item, { minGain = 0, hands = opts.hands, armorOnly = opts.armorOnly }) then
            -- (one reward per quest; every boss drop counts)
            local key = item.questID or ("drop" .. item.itemID)
            local have = byQuest[key]
            if not have or better(item, have) then byQuest[key] = item end
        end
    end
    for _, item in pairs(byQuest) do
        local d = byName[item.dungeon]
        if not d then
            d = { name = item.dungeon, gain = 0, items = {} }
            byName[item.dungeon] = d
            out[#out + 1] = d
        end
        d.items[#d.items + 1] = item
        d.gain = d.gain + item.delta
    end
    for _, d in ipairs(out) do table.sort(d.items, better) end
    table.sort(out, function(a, b)
        if #a.items ~= #b.items then return #a.items > #b.items end
        if a.gain ~= b.gain then return a.gain > b.gain end
        return a.name < b.name
    end)
    return out
end

