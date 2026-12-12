-- Quest Tracker Pro, auction upgrades: the search itself. Prices come from Auctionator's database - we never scan
-- the auction house, at most we ask Auctionator to. The work runs in small slices and only while asked for.
local _, ns = ...
local A = ns.Auction

local CALLER_ID = "QuestTrackerPro"
local BUDGET_MS = 2 -- work per frame
-- Items the client does not have yet, looked up per frame: each look-up asks the server, and thousands at once
-- stall the game (every addon also hears about every answer).
local ASKS_PER_FRAME = 10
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

-- Follows Auctionator's scan, whoever started it: listener(progress 0..1) while it runs, listener(nil) when it ends.
function A.WatchScan(listener)
    local a = auctionator()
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

local function isRed(color)
    return color ~= nil and color.r > 0.9 and color.g < 0.2 and color.b < 0.2
end

-- The game writes in red on an item's tooltip what keeps this character from wearing it: class, armor or weapon
-- skill, profession, faction, reputation or level.
function A.Wearable(link)
    local data = C_TooltipInfo and C_TooltipInfo.GetHyperlink(link)
    local lines = data and data.lines
    if not lines then return true end
    for i = 2, #lines do
        local line = lines[i]
        if (line.leftText and line.leftText ~= "" and isRed(line.leftColor))
            or (line.rightText and line.rightText ~= "" and isRed(line.rightColor)) then
            return false
        end
    end
    return true
end

---------------------------------------------------------------------------
-- What is kept between searches
---------------------------------------------------------------------------
-- The database holds everything that was ever on sale; only a small part of it can be worn. What each key is, is
-- worked out once, and the day of the latest scan and the scores are remembered until Auctionator scans again.
local kinds, scanDay, scores, scoresFor = {}, nil, {}, nil

function A.Forget()
    kinds, scanDay = {}, nil
end

local IC_CONTAINER, IC_WEAPON, IC_ARMOR, IC_PROJECTILE, IC_QUIVER = 1, 2, 4, 6, 11
-- Ranged weapon subclass -> the ammo it shoots (projectile subclass) and the quiver or pouch for it.
local AMMO_FOR = { [2] = { 2, 2 }, [18] = { 2, 2 }, [3] = { 3, 3 } }

-- false for what can never be listed, else what the key stands for.
local function classify(key)
    local id, suffix = A.ParseKey(key)
    if not id then return false end
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local _, _, _, invType, _, classID, subClassID = getInstant(id)
    local gear = (classID == IC_WEAPON or classID == IC_ARMOR) and A.SLOTS[invType or ""]
    local extra = (classID == IC_CONTAINER and subClassID == 0 and "bag") or (classID == IC_QUIVER and "quiver")
        or (classID == IC_PROJECTILE and "ammo") or nil
    if not gear and not extra then return false end
    if extra == "ammo" then invType = "INVTYPE_AMMO" end
    if extra == "quiver" then invType = "INVTYPE_QUIVER" end
    if extra == "bag" then invType = "INVTYPE_BAG" end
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
    return true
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

-- What is carried now: the smallest ordinary bag (0 while a bag slot is empty), the quiver, and for a hunter the
-- ammo in use and what the ranged weapon shoots. nil while the client cannot tell yet.
local function carried(class)
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local out = {}
    local getSlots = C_Container and C_Container.GetContainerNumSlots
    local toSlot = C_Container and C_Container.ContainerIDToInventoryID
    if getSlots and toSlot then
        for bag = 1, 4 do
            local link = GetInventoryItemLink("player", toSlot(bag))
            local classID
            if link then classID = select(6, getInstant(link)) end
            if classID == IC_QUIVER then
                out.quiver = getSlots(bag)
            else
                local size = link and getSlots(bag) or 0
                if not out.bag or size < out.bag then out.bag = size end
            end
        end
    end
    if class ~= "HUNTER" then return out end
    local ranged = GetInventoryItemLink("player", 18)
    if ranged then
        local classID, subClassID = select(6, getInstant(ranged))
        out.shoots = classID == IC_WEAPON and AMMO_FOR[subClassID] or nil
    end
    local ammo = GetInventoryItemLink("player", 0)
    out.ammo = ammo and damageOf(ammo) or 0
    return out
end

-- How much a bag, quiver or ammo adds over what is carried, and the amount it is measured against.
local function compareExtra(item, have, class)
    local value, old
    if item.extra == "bag" then
        value, old = slotsOf(item.link), have.bag
    elseif class ~= "HUNTER" or not have.shoots then
        return nil
    elseif item.extra == "quiver" then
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
local function scoreOf(scorer, link)
    local score = scores[link]
    if score == nil then
        score = scorer(link)
        scores[link] = score
    end
    return score
end

-- The job runs as a coroutine: `pause` hands the frame back once the slice is used up.
local function run(job, pause)
    local db = database()
    if not db then return "no_source" end
    local scorer = A.Scorer()
    if not scorer then return "no_scale" end
    local scale, _, engine = A.Scale()
    local level = currentLevel()
    local wanted = engine.id .. "/" .. scale.id .. "/" .. level
    if wanted ~= scoresFor then scores, scoresFor = {}, wanted end

    -- The keys first, in one go: Auctionator may add to the table between two frames.
    local keys = {}
    for key in pairs(db) do keys[#keys + 1] = key end
    local mine = {}
    for i, key in ipairs(keys) do
        local kind = kinds[key]
        if kind == nil then
            kind = classify(key)
            kinds[key] = kind
        end
        if kind then mine[#mine + 1] = key end
        if i % 100 == 0 then pause(i, #keys) end
    end
    local last = {}
    for i, key in ipairs(mine) do
        last[i] = lastSeen(db[key])
        if i % 100 == 0 then pause(i, #mine) end
    end
    if not scanDay then
        local counts = {}
        for _, day in ipairs(last) do
            if day > 0 then counts[day] = (counts[day] or 0) + 1 end
        end
        local day = A.ScanDay(counts)
        scanDay = day > 0 and day or nil
    end
    local since, now = scanDay or 0, today()
    job.age = now and since > 0 and math.max(0, now - since) or nil
    job.empty = since == 0
    local suffixed = {}
    for i, key in ipairs(mine) do
        if kinds[key].suffix and last[i] >= since then suffixed[kinds[key].itemID] = true end
    end

    local class = select(2, UnitClass("player"))
    local heaviest = A.BestArmor(class, level)
    local bonus = bonusBySuffix()
    local candidates = {}
    for i, key in ipairs(mine) do
        local entry, kind = db[key], kinds[key]
        local id, suffix = kind.itemID, kind.suffix
        local hunterOnly = kind.extra == "ammo" or kind.extra == "quiver"
        -- Armor too heavy for the class is dropped here, before the server is asked about it.
        local tooHeavy = kind.classID == IC_ARMOR and kind.invType ~= "INVTYPE_CLOAK"
            and (kind.subClassID or 0) >= 1 and kind.subClassID <= 4 and kind.subClassID > heaviest
        if last[i] > 0 and last[i] >= since and entry and (entry.m or 0) > 0 and (suffix or not suffixed[id])
            and not tooHeavy and (class == "HUNTER" or not hunterOnly) then
            local link = "item:" .. id
            if suffix then
                link = bonus[suffix] and (link .. "::::::::::::1:" .. bonus[suffix]) or nil
            end
            if link then
                candidates[#candidates + 1] = { itemID = id, suffix = suffix, link = link, price = entry.m,
                    invType = kind.invType, classID = kind.classID, subClassID = kind.subClassID, extra = kind.extra }
            end
        end
        if i % 100 == 0 then pause(i, #mine) end
    end

    local worn = scoreWorn(scorer)
    local started = GetTime()
    while not worn do
        pause(0, #candidates, true)
        worn = scoreWorn(scorer, GetTime() - started > WAIT_FOR_ITEM)
    end
    job.worn = worn
    local have = carried(class)

    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local dual = dualWield()
    local canUse = ns.TrackerShare and ns.TrackerShare.C.canUse
    job.scoring = true -- from here done and total say how far the search is
    local todo, total, done = candidates, #candidates, 0
    local deadline -- counted from the last time an item arrived
    local misses = 0
    while #todo > 0 do
        local waiting = {}
        for _, item in ipairs(todo) do
            local name, link, quality, _, required, _, _, _, _, icon = getInfo(item.link)
            local delta, base, note
            local read = name ~= nil
            if read then
                local usable, training = true, nil
                if canUse and not item.extra then usable, training = canUse(item.itemID) end
                if (required or 0) > level or not usable or training then
                    delta = nil
                elseif item.extra then
                    delta, base = compareExtra(item, have, class)
                else
                    item.score = scoreOf(scorer, item.link)
                    if item.score then
                        delta, base, note = A.Compare(item, worn, dual)
                    else
                        read = false
                    end
                end
            elseif not item.asked and C_Item and C_Item.RequestLoadItemDataByID then
                item.asked = true
                C_Item.RequestLoadItemDataByID(item.itemID)
            end
            if not read then
                waiting[#waiting + 1] = item
            else
                done = done + 1
                if delta and delta > 0.001 and A.Wearable(item.link) then
                    item.delta, item.note = delta, note
                    item.pct = base > 0 and delta / base or nil
                    item.name, item.quality, item.icon, item.required = name, quality, icon, required
                    item.shownLink = item.suffix and item.link or link
                    job.found[#job.found + 1] = item
                end
            end
            misses = name and misses or misses + 1
            local full = misses >= ASKS_PER_FRAME
            if full then misses = 0 end
            pause(done, total, full)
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
