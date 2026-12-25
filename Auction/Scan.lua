-- Quest Tracker Pro, upgrades: a scan of our own, for players without an auction addon (or whose addon has no prices).
-- The whole house comes in one answer (C_AuctionHouse.ReplicateItems, which the server throttles to about once in 15
-- minutes) with the exact link of every auction, random suffixes included. The cheapest buyout of every item is kept (the upgrade search reads the
-- gear among them; other addons ask for any price), and the level each piece of gear requires, per realm and faction,
-- account wide (QuestTrackerProNodes.ahScan).
--
--
-- When the server refuses that (or did answer one less than 15 minutes ago), the house is browsed page by page
-- instead: one row per item with its lowest price, and no links. Gear variants keep what the last whole answer told.
--
-- Cost: nothing until a scan is asked for; its answer is read a few milliseconds per frame.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local A = ns.Auction

local Scan = {}
A.Scan = Scan

-- The answer comes in parts, over a minute or so on a full house, and its first event only after some 20 seconds: the
-- rows are read once their count has stood still, at the latest MAX_RECEIVE seconds after the first one.
local NO_ANSWER = 40    -- seconds the server is given to send its first rows
local SERVER_LIMIT = 15 * 60 -- after an answer the server gives no other whole list for this long
local PAGE_TIMEOUT = 10  -- seconds a page of the browse search is waited for
local COUNT_EVERY = 0.5
local SETTLED = 4       -- looks in a row with the same count
local MAX_RECEIVE = 120
local LOAD_WAIT = 8   -- seconds without a new item before the rest is left out
local RETRY_EVERY = 0.02
local BUDGET_MS = 28   -- the player waits for the scan with the auction house open: most of a frame is ours
local ASKS_PER_FRAME = 400 -- items asked of the server per frame: tens of thousands at once stall the game
local CHECK_EVERY = 25  -- rows between two looks at the clock
local KEEP_HOUSES = 30 * 86400 -- a realm and faction not scanned for this long is dropped
local GEAR_CLASS = { [2] = true, [4] = true, [6] = true, [11] = true } -- weapon, armor, projectile, quiver

local listeners = {}
local run -- the scan in progress: { since, before, answered, first, look, count, same, n, i, p, items, pending, ... }
local driver
local built, builtFrom -- the database made last, and the saved scan it was made from
local browsing -- true while we send a browse request of our own
local hooked

function Scan.Supported()
    local AH = C_AuctionHouse
    return AH ~= nil and AH.ReplicateItems ~= nil and AH.GetNumReplicateItems ~= nil
        and AH.GetReplicateItemInfo ~= nil and AH.GetReplicateItemLink ~= nil
end

local function account(create)
    local db = rawget(_G, "QuestTrackerProNodes")
    if type(db) ~= "table" then
        if not create then return nil end
        db = {}
        QuestTrackerProNodes = db
    end
    if type(db.ahScan) ~= "table" then
        if not create then return nil end
        db.ahScan = {}
    end
    return db.ahScan
end

local function house()
    return (GetRealmName and GetRealmName() or "?") .. "-" .. (UnitFactionGroup and UnitFactionGroup("player") or "?")
end

local function saved()
    local all = account()
    local mine = all and all[house()]
    return type(mine) == "table" and type(mine.items) == "table" and type(mine.at) == "number" and mine or nil
end

-- The suffix and the bonus IDs a link carries, or nil without a link.
local function variant(link)
    local body = type(link) == "string" and link:match("item:([%-%d:]*)")
    if not body then return nil end
    local fields = {}
    for field in (body .. ":"):gmatch("([^:]*):") do fields[#fields + 1] = field end
    -- (1: the item, 7: the suffix, 13: how many bonus IDs, then the IDs)
    local bonuses = {}
    for i = 1, tonumber(fields[13]) or 0 do
        local bonus = tonumber(fields[13 + i])
        if bonus then bonuses[#bonuses + 1] = bonus end
    end
    return tonumber(fields[7]) or 0, bonuses
end

-- False when `live` (an auction's link) is another variant than `wanted` (the link that was scored): two suffixes can
-- share a name ("of Intellect"). Every bonus of the wanted link has to be on the live one.
function Scan.SameVariant(wanted, live)
    local suffix, bonuses = variant(wanted)
    local liveSuffix, liveBonuses = variant(live)
    if not suffix or not liveSuffix then return true end
    if suffix ~= liveSuffix then return false end
    local has = {}
    for _, bonus in ipairs(liveBonuses) do has[bonus] = true end
    for _, bonus in ipairs(bonuses) do
        if not has[bonus] then return false end
    end
    return true
end

-- The key an auction is kept under and the link it is scored by. "123" for a plain item, else
-- "gr:123:v<suffixID>x<bonus>x<bonus>".
function Scan.Key(link, itemID)
    local suffix, bonuses = variant(link)
    if not suffix then return tostring(itemID) end
    local parts = { tostring(math.abs(suffix)) }
    for i, bonus in ipairs(bonuses) do parts[i + 1] = tostring(bonus) end
    if suffix == 0 and #parts == 1 then return tostring(itemID) end
    -- (old suffixes are negative numbers: "n" marks one, a key holds letters and digits only)
    return "gr:" .. itemID .. ":" .. (suffix < 0 and "n" or "v") .. table.concat(parts, "x")
end

function Scan.Link(itemID, token)
    local sign, rest = token:match("^([nv])([%dx]+)$")
    if not sign then return nil end
    local numbers = {}
    for n in rest:gmatch("%d+") do numbers[#numbers + 1] = n end
    local fields = { tostring(itemID), "", "", "", "", "", "", "", "", "", "", "", "" }
    if numbers[1] ~= "0" then fields[7] = (sign == "n" and "-" or "") .. numbers[1] end
    fields[13] = tostring(#numbers - 1)
    for i = 2, #numbers do fields[#fields + 1] = numbers[i] end
    return "item:" .. table.concat(fields, ":")
end

-- The last scan in the shape of Auctionator's database (each entry also carries its link, .l), and its time.
function Scan.Database()
    local mine = saved()
    if not mine then return nil end
    if builtFrom ~= mine.items then
        local db, history = {}, { [tostring(math.floor(mine.at / 86400))] = true }
        for key, price in pairs(mine.items) do
            local id, token = key:match("^gr:(%d+):(%w+)$")
            db[key] = { m = price, h = history, l = id and Scan.Link(tonumber(id), token) or nil }
        end
        built, builtFrom = db, mine.items
    end
    return built, mine.at
end

-- itemID -> required level, as far as the last scan told.
function Scan.Levels()
    local mine = saved()
    return mine and mine.levels or {}
end

-- The cheapest buyout of one item of `link` at the last scan and that scan's day (days since 1970), or nil. A link
-- with a suffix or bonuses is only answered by exactly that variant.
function Scan.Price(link)
    if type(link) ~= "string" or (issecretvalue and issecretvalue(link)) then return nil end
    local mine, itemID = saved(), tonumber(link:match("item:(%d+)"))
    if not mine or not itemID then return nil end
    local price = mine.items[Scan.Key(link, itemID)]
    if not price then return nil end
    return price, math.floor(mine.at / 86400)
end

-- What the running scan is doing and for how long, in words, or nil.
function Scan.Status()
    if not run then return nil end
    local seconds = math.floor(GetTime() - run.started)
    if run.left then return ns.L.AU_SCAN_LOADING:format(#run.pending, run.total or #run.pending, seconds) end
    if run.browse then return ns.L.AU_SCAN_PAGES:format(run.browse.pages, #run.browse.rows, seconds) end
    if run.n then return ns.L.AU_SCAN_READING:format(math.floor(run.i / math.max(1, run.n) * 100), seconds) end
    return ns.L.AU_SCAN_ASKING:format(seconds)
end

-- The server's answer has been read; only item data is still loading, which a search or a buy does not disturb.
function Scan.ServerDone()
    return run ~= nil and run.left ~= nil
end

-- listener(progress 0..1) while a scan runs, listener(nil, completed) when it ends.
function Scan.Watch(listener)
    listeners[#listeners + 1] = listener
end

local function tell(progress, completed)
    if run then
        run.progress = progress
        -- (about ten times a second is plenty for a bar; the end of a scan is always told)
        if progress and run.toldAt and GetTime() - run.toldAt < 0.1 then return end
        run.toldAt = GetTime()
    end
    for _, listener in ipairs(listeners) do
        local ok, err = pcall(listener, progress, completed)
        if not ok and geterrorhandler then geterrorhandler()(err) end
    end
end

-- Our keys in the shape of Monra - Libraries' ("123", "123+12754" with the bonus IDs sorted); pieces with a random
-- suffix have no such key and are left out.
local function sharedPrices(items)
    local out = {}
    for key, price in pairs(items) do
        local id, token = key:match("^gr:(%d+):(%w+)$")
        if not id then
            out[key] = price
        else
            local numbers = {}
            for n in token:gsub("^[nv]", ""):gmatch("%d+") do numbers[#numbers + 1] = tonumber(n) end
            if numbers[1] == 0 and token:sub(1, 1) == "v" then
                table.remove(numbers, 1)
                table.sort(numbers)
                out[id .. (#numbers > 0 and "+" .. table.concat(numbers, "+") or "")] = price
            end
        end
    end
    return out
end
Scan.SharedPrices = sharedPrices

local function finish(completed)
    local this = run
    if not this then return end
    run = nil
    driver:UnregisterAllEvents()
    driver:Hide()
    -- (an empty answer says nothing: the prices there were are kept)
    completed = completed and this.found > 0
    if completed then
        local all, now = account(true), time()
        for name, old in pairs(all) do
            if type(old) == "table" and now - (old.at or 0) > KEEP_HOUSES then all[name] = nil end
        end
        all[house()] = { at = now, items = this.items, levels = this.levels }
        built, builtFrom = nil, nil
        -- (the library keeps it for other addons and hands it to Auctionator's database)
        local lib = rawget(_G, "MonraAHData")
        if type(lib) == "table" and type(lib.Submit) == "function" then pcall(lib.Submit, sharedPrices(this.items), now) end
    end
    tell(nil, completed)
end

local function keyOf(this, link, itemID)
    local k = this.keys[link]
    if not k then
        k = Scan.Key(link, itemID)
        this.keys[link] = k
    end
    return k
end

local function cheapest(this, key, buyout, count)
    local each = math.floor(buyout / math.max(1, count or 1))
    local have = this.items[key]
    if not have or each < have then this.items[key] = each end
    this.found = this.found + 1
end

local function keep(this, index, itemID, final)
    local AH = C_AuctionHouse
    local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, _, complete = AH.GetReplicateItemInfo(index)
    local link = AH.GetReplicateItemLink(index)
    -- (the list can change under us, when another addon asks for it again)
    if not link or not buyout or buyout <= 0 or (not complete and not final) then return false end
    cheapest(this, keyOf(this, link, itemID), buyout, count)
    return true
end

local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
local function read(this, index)
    local AH = C_AuctionHouse
    local _, _, count, _, _, level, levelType, _, _, buyout, _, _, _, owner, _, _, itemID, complete = AH.GetReplicateItemInfo(index)
    if not itemID or not buyout or buyout <= 0 then return end
    -- (the player's own auctions are not something to buy)
    if owner and owner == this.me then return end
    local classID = this.classes[itemID]
    if classID == nil then
        classID = select(6, getInstant(itemID)) or false
        this.classes[itemID] = classID
    end
    -- (anything else has one kind per ID: its price needs no link, so nothing is loaded for it)
    if not GEAR_CLASS[classID or -1] then
        local id = this.ids[itemID]
        if not id then
            id = tostring(itemID)
            this.ids[itemID] = id
        end
        return cheapest(this, id, buyout, count)
    end
    -- (only what the client names as the required level: the column can hold other numbers)
    if levelType == "REQ_LEVEL_ABBR" and type(level) == "number" then this.levels[itemID] = level end
    if complete then
        local link = AH.GetReplicateItemLink(index)
        if link then return cheapest(this, keyOf(this, link, itemID), buyout, count) end
    end
    this.pending[#this.pending + 1] = { index, itemID }
    -- (the data is asked for while the rows are still read: the client loads it meanwhile, not after the reading)
    if not this.asked[itemID] and this.readAsks < ASKS_PER_FRAME and C_Item and C_Item.RequestLoadItemDataByID then
        this.asked[itemID] = true
        this.readAsks = this.readAsks + 1
        C_Item.RequestLoadItemDataByID(itemID)
    end
end

-- One frame's share of the items the client did not have yet: each is asked for once, and swept until it is there.
local function load(this, started)
    if not this.left then this.left, this.p = {}, 1 end
    if this.p == 1 then
        if this.retry and GetTime() < this.retry then return end
        this.late = GetTime() - this.since >= LOAD_WAIT
    end
    local asks = 0
    local isCached = C_Item and C_Item.IsItemDataCachedByID
    local total = #this.pending
    while this.p <= total do
        local wanted = this.pending[this.p]
        local itemID = wanted[2]
        -- (an item the client does not hold yet is not looked at: the auction rows are costly to read)
        local notYet = not this.late and isCached and this.asked[itemID] and not isCached(itemID)
        if not notYet and keep(this, wanted[1], itemID, this.late) then
            if not this.late then this.since = GetTime() end
        elseif not this.late then
            this.left[#this.left + 1] = wanted
            if not this.asked[itemID] and asks < ASKS_PER_FRAME and C_Item and C_Item.RequestLoadItemDataByID then
                this.asked[itemID] = true
                asks = asks + 1
                C_Item.RequestLoadItemDataByID(itemID)
                this.since = GetTime()
            end
        end
        this.p = this.p + 1
        if this.p % CHECK_EVERY == 0 and debugprofilestop() - started >= BUDGET_MS then return end
    end
    this.pending, this.left, this.p = this.left, {}, 1
    -- (the share of the gear whose data has come: the bar moves while the client loads it)
    tell(0.7 + 0.3 * (1 - #this.pending / math.max(1, this.total)))
    this.retry = GetTime() + RETRY_EVERY
    if #this.pending == 0 then finish(true) end
end

local function canBrowse()
    local AH = C_AuctionHouse
    return AH.SendBrowseQuery ~= nil and AH.GetBrowseResults ~= nil and AH.HasFullBrowseResults ~= nil
        and AH.RequestMoreBrowseResults ~= nil
end

local function browseFailed()
    finish(false)
    if ns.say then ns.say(ns.L.AU_SCAN_NO_ANSWER) end
end

-- The player's search (or another addon's) replaces the list being paged through.
local function foreignSearch()
    if run and run.browse and not browsing then browseFailed() end
end

local function startBrowse(this)
    this.browse = { pages = 0, rows = {} }
    for _, event in ipairs({ "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
        "AUCTION_HOUSE_BROWSE_FAILURE", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" }) do
        driver:RegisterEvent(event)
    end
    if not hooked and hooksecurefunc then
        hooked = true
        for _, name in ipairs({ "SendBrowseQuery", "SearchForFavorites", "SearchForItemKeys" }) do
            if C_AuctionHouse[name] then hooksecurefunc(C_AuctionHouse, name, foreignSearch) end
        end
    end
end

-- Asks for the next page once the server takes requests, and gives up on one that never comes.
local function browse(this)
    local b = this.browse
    if b.asked then
        if GetTime() - b.asked >= PAGE_TIMEOUT then browseFailed() end
        return
    end
    local AH = C_AuctionHouse
    if AH.IsThrottledMessageSystemReady and not AH.IsThrottledMessageSystemReady() then
        b.since = b.since or GetTime()
        if GetTime() - b.since >= NO_ANSWER then browseFailed() end
        return
    end
    b.since, b.asked, b.pages = nil, GetTime(), b.pages + 1
    browsing = true
    local ok, err = pcall(function()
        if b.pages == 1 then
            AH.SendBrowseQuery({ searchString = "", sorts = {}, filters = {}, itemClassFilters = {} })
        else
            AH.RequestMoreBrowseResults()
        end
    end)
    browsing = false
    if not ok then error(err, 0) end
end

-- The whole list is here: it becomes the scan.
local function browsed(this)
    local lowest = {} -- itemID -> lowest price of its row without a suffix
    for _, row in ipairs(this.browse.rows) do
        local key, price = row.itemKey, row.minPrice
        if key and price and price > 0 and (row.totalQuantity or 1) > 0 then
            local id, suffix = key.itemID, key.itemSuffix or 0
            if suffix == 0 then
                cheapest(this, tostring(id), price, 1)
                lowest[id] = this.items[tostring(id)]
            else
                cheapest(this, "gr:" .. id .. ":" .. (suffix < 0 and "n" or "v") .. math.abs(suffix), price, 1)
            end
        end
    end
    local mine = saved()
    if mine then
        for key, price in pairs(mine.items) do
            local id = tonumber(key:match("^gr:(%d+):"))
            if id and lowest[id] and not this.items[key] then this.items[key] = math.max(price, lowest[id]) end
        end
        for id, level in pairs(mine.levels or {}) do this.levels[id] = level end
    end
    local found = this.found > 0
    finish(true)
    if found and ns.say then ns.say(ns.L.AU_SCAN_BROWSED) end
end

local function page(this, event, added)
    local b = this.browse
    if not b or not b.asked then return end
    if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
        b.rows = {}
        added = C_AuctionHouse.GetBrowseResults()
    end
    for _, row in ipairs(added or {}) do b.rows[#b.rows + 1] = row end
    b.asked = nil
    if C_AuctionHouse.HasFullBrowseResults() then
        browsed(this)
    else
        tell(math.min(0.95, b.pages / (b.pages + 20)))
    end
end

-- Waits for the whole answer: the rows count up while it comes.
local function receive(this)
    local now = GetTime()
    if this.look and now < this.look then return end
    this.look = now + COUNT_EVERY
    local count = C_AuctionHouse.GetNumReplicateItems() or 0
    -- (rows of an earlier scan the client still holds are no answer)
    if count > 0 and (this.answered or count ~= this.before) then
        if not this.first then
            this.first = now
            -- (only an answered request starts the cooldown: an ignored one may be tried again)
            account(true).tried = time()
        end
        this.same = count == this.count and this.same + 1 or 0
        this.count = count
        if this.same >= SETTLED or now - this.first >= MAX_RECEIVE then
            this.n, this.i = count, 0
        else
            tell(math.min(0.1, (now - this.first) / 600))
        end
    elseif not this.first and now - this.since >= NO_ANSWER then
        if canBrowse() then return startBrowse(this) end
        finish(false)
        if ns.say then ns.say(ns.L.AU_SCAN_NO_ANSWER) end
    end
end

local function advance(this)
    if this.browse then return browse(this) end
    if not this.n then return receive(this) end
    local started = debugprofilestop()
    if this.i < this.n then
        this.readAsks = 0
        -- (more rows can still come in: they are read too)
        local live = C_AuctionHouse.GetNumReplicateItems() or 0
        if live > this.n then this.n = live end
        while this.i < this.n do
            read(this, this.i)
            this.i = this.i + 1
            if this.i % CHECK_EVERY == 0 and debugprofilestop() - started >= BUDGET_MS then break end
        end
        this.since = GetTime()
        tell(0.1 + 0.6 * this.i / this.n)
        return
    end
    this.total = this.total or #this.pending
    load(this, started)
end

local function step()
    local this = run
    if not this then return end
    local ok, err = pcall(advance, this)
    -- (never left "scanning" for good, nor failing every frame)
    if not ok then
        finish(false)
        if geterrorhandler then geterrorhandler()(err) end
    end
    -- (told every second even while nothing moves, so that the windows show the scan is alive)
    if run == this and GetTime() >= this.tick then
        this.tick = GetTime() + 1
        tell(this.progress or 0)
    end
end

local function onEvent(_, event, payload)
    local this = run
    if not this then return end
    if event == "AUCTION_HOUSE_CLOSED" then
        finish(false)
    elseif event == "REPLICATE_ITEM_LIST_UPDATE" then
        this.answered = true
    elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" or event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then
        if this.browse and this.browse.asked then browseFailed() end
    else
        local ok, err = pcall(page, this, event, payload)
        if not ok then
            finish(false)
            if geterrorhandler then geterrorhandler()(err) end
        end
    end
end

-- Starts a scan. False when it cannot now: no such API, or one is running. The auction house
-- has to be open (the caller checks).
function Scan.Start()
    if run or not Scan.Supported() then return false end
    if not driver then
        driver = CreateFrame("Frame")
        driver:SetScript("OnUpdate", perfed("auction scan", step))
        driver:SetScript("OnEvent", perfed("auction scan events", onEvent))
    end
    run = { since = GetTime(), started = GetTime(), tick = GetTime() + 1, before = C_AuctionHouse.GetNumReplicateItems() or 0, same = 0, items = {},
        levels = {}, pending = {}, asked = {}, found = 0, readAsks = 0, keys = {}, ids = {}, classes = {}, me = UnitName and UnitName("player") or nil }
    driver:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
    driver:RegisterEvent("AUCTION_HOUSE_CLOSED")
    driver:Show()
    tell(0)
    local all = account()
    -- (within the server's 15 minutes the whole list is not asked for: straight to the pages)
    if canBrowse() and all and all.tried and time() - all.tried < SERVER_LIMIT then
        startBrowse(run)
        return true
    end
    C_AuctionHouse.ReplicateItems()
    return true
end
