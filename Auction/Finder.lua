-- Quest Tracker Pro, auction upgrades: the search itself. Prices come from Auctionator's database - we never scan
-- the auction house, at most we ask Auctionator to. The work runs in small slices and only while asked for.
local _, ns = ...
local A = ns.Auction

local CALLER_ID = "QuestTrackerPro"
local BUDGET_MS = 4 -- work per frame
local WAIT_FOR_ITEM = 8 -- seconds an item is waited for before it is left out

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

function A.HasPriceSource()
    local a = auctionator()
    return a ~= nil and type(a.API) == "table" and type(a.API.v1) == "table"
end

-- Auctionator counts its scan days from a fixed date.
local function today()
    local a = auctionator()
    local zero = a and a.Constants and a.Constants.SCAN_DAY_0
    if not zero then return nil end
    return math.floor((time() - zero) / 86400)
end

-- Asks Auctionator for a new scan, as its own scan button does. False when it cannot right now.
function A.Refresh()
    local a = auctionator()
    if not a or type(a.State) ~= "table" then return false end
    local ok, started = pcall(function()
        local replicate = a.Config and a.Config.Get(a.Config.Options.REPLICATE_SCAN)
        local frame = replicate and a.State.FullScanFrameRef or a.State.IncrementalScanFrameRef
        if not frame then return false end
        frame:InitiateScan()
        return true
    end)
    return ok and started or false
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

-- What is worn, scored by the same scorer as the auctions. Returns nil while something cannot be read yet.
local function scoreWorn(scorer)
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local worn = {}
    for slot = 1, 18 do
        local link = GetInventoryItemLink("player", slot)
        if link then
            local itemID, _, _, invType = getInstant(link)
            local score = scorer(link)
            if not score then return nil end
            worn[slot] = { score = score, itemID = itemID, invType = invType, link = link }
        end
    end
    return worn
end

-- The job runs as a coroutine: `pause` hands the frame back once the slice is used up.
local function run(job, pause)
    local db = database()
    if not db then return "no_source" end
    local scorer = A.Scorer()
    if not scorer then return "no_scale" end

    -- The keys first, in one go: Auctionator may add to the table between two frames.
    local keys = {}
    for key in pairs(db) do keys[#keys + 1] = key end
    local last, counts = {}, {}
    for i, key in ipairs(keys) do
        local day = lastSeen(db[key])
        last[i] = day
        if day > 0 then counts[day] = (counts[day] or 0) + 1 end
        if i % 200 == 0 then pause(i, #keys) end
    end
    local since, now = A.ScanDay(counts), today()
    job.age = now and since > 0 and math.max(0, now - since) or nil
    local suffixed = {}
    for i, key in ipairs(keys) do
        local id, suffix = A.ParseKey(key)
        if suffix and last[i] >= since then suffixed[id] = true end
        if i % 200 == 0 then pause(i, #keys) end
    end

    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local bonus = bonusBySuffix()
    local candidates = {}
    for i, key in ipairs(keys) do
        local entry = db[key]
        local id, suffix = A.ParseKey(key)
        if id and last[i] > 0 and last[i] >= since and (entry.m or 0) > 0 and (suffix or not suffixed[id]) then
            local _, _, _, invType, _, classID, subClassID = getInstant(id)
            if A.SLOTS[invType or ""] and (classID == 2 or classID == 4) then
                local link = "item:" .. id
                if suffix then
                    link = bonus[suffix] and (link .. "::::::::::::1:" .. bonus[suffix]) or nil
                end
                if link then
                    candidates[#candidates + 1] = { itemID = id, suffix = suffix, link = link, price = entry.m,
                        invType = invType, classID = classID, subClassID = subClassID }
                end
            end
        end
        if i % 100 == 0 then pause(i, #keys) end
    end

    local worn = scoreWorn(scorer)
    local started = GetTime()
    while not worn do
        if GetTime() - started > WAIT_FOR_ITEM then return "no_gear" end
        pause(0, #candidates, true)
        worn = scoreWorn(scorer)
    end
    job.worn = worn

    local dual = dualWield()
    local canUse = ns.TrackerShare and ns.TrackerShare.C.canUse
    local level = currentLevel()
    local todo, total, done = candidates, #candidates, 0
    local deadline -- counted from the last time an item arrived
    while #todo > 0 do
        local waiting = {}
        for _, item in ipairs(todo) do
            local name, link, quality, _, required, _, _, _, _, icon = getInfo(item.link)
            local score
            if name then
                local usable, training = true, nil
                if canUse then usable, training = canUse(item.itemID) end
                if (required or 0) > level or not usable or training then
                    score = false
                else
                    score = scorer(item.link)
                end
            elseif not item.asked and C_Item and C_Item.RequestLoadItemDataByID then
                item.asked = true
                C_Item.RequestLoadItemDataByID(item.itemID)
            end
            if score == nil then
                waiting[#waiting + 1] = item
            else
                done = done + 1
                if score then
                    item.score = score
                    local delta, base, note = A.Compare(item, worn, dual)
                    if delta and delta > 0.001 then
                        item.delta, item.note = delta, note
                        item.pct = base > 0 and delta / base or nil
                        item.name, item.quality, item.icon, item.required = name, quality, icon, required
                        item.shownLink = item.suffix and item.link or link
                        job.found[#job.found + 1] = item
                    end
                end
            end
            pause(done, total)
        end
        if not deadline or #waiting < #todo then deadline = GetTime() + WAIT_FOR_ITEM end
        todo = waiting
        if #todo > 0 then
            if GetTime() > deadline then break end
            pause(done, total, true)
        end
    end
    job.unread = #todo
    return "done"
end

local driver, job

local function step()
    if not job then
        driver:Hide()
        return
    end
    job.slice = debugprofilestop()
    local ok, result = coroutine.resume(job.thread)
    local current = job
    if not ok then
        job = nil
        driver:Hide()
        geterrorhandler()(result)
        current.onDone(current, "error")
    elseif coroutine.status(current.thread) == "dead" then
        job = nil
        driver:Hide()
        current.onDone(current, result)
    else
        current.onProgress(current)
    end
end

function A.Cancel()
    job = nil
    if driver then driver:Hide() end
end

function A.Busy()
    return job ~= nil
end

-- Looks for upgrades. onProgress(job) after each slice; onDone(job, "done"|"no_source"|"no_scale"|"no_gear"|"error").
-- job.found = the upgrades, job.age = days since Auctionator's scan.
function A.Find(onProgress, onDone)
    A.Cancel()
    local this = { found = {}, done = 0, total = 0, onProgress = onProgress, onDone = onDone, slice = 0 }
    local function pause(done, total, wait)
        this.done, this.total = done, total
        if wait or debugprofilestop() - this.slice >= BUDGET_MS then coroutine.yield() end
    end
    this.thread = coroutine.create(function() return run(this, pause) end)
    job = this
    if not driver then
        driver = CreateFrame("Frame")
        driver:SetScript("OnUpdate", step)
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
    if opts.maxPrice and item.price > opts.maxPrice then return false end
    -- An empty slot has no percentage and always counts.
    if opts.minGain > 0 and item.pct and item.pct * 100 < opts.minGain then return false end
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
    if a.price ~= b.price then return a.price < b.price end
    return a.link < b.link
end

-- The found upgrades as groups by slot: { { group, items = { ... } }, ... } in the order of the slots, each
-- group's biggest upgrade first; items are marked .best and .value. opts = { maxPrice, minGain, armorOnly (lowest
-- armor kind), hands, topN (0: all), hideWorse }.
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
                if item.price < cheapest then
                    kept[#kept + 1] = item
                    cheapest = item.price
                end
            end
            g.items = kept
        end
        local best = g.items[1]
        best.best = true
        local value
        for _, item in ipairs(g.items) do
            if item.delta >= best.delta * VALUE_MIN_SHARE
                and (not value or item.price / item.delta < value.price / value.delta) then
                value = item
            end
        end
        value.value = true
        local n = opts.topN
        if n and n > 0 and #g.items > n then
            local top, hasValue = {}, false
            for i = 1, n do
                top[i] = g.items[i]
                hasValue = hasValue or g.items[i] == value
            end
            if not hasValue and n > 1 then top[n] = value end
            g.items = top
        end
    end
    return groups
end
