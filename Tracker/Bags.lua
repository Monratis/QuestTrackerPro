-- Quest Tracker Pro, tracker: Bags and bank, shopping (items a vendor here sells for a quest) and the quest item clean-up.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, areaName, canon, dbError, done, field = S.QDB, S.areaName, S.canon, S.dbError, S.done, S.field
local getCount, getIcon, here, journalQuest, loadZones, objectiveSources = S.getCount, S.getIcon, S.here, S.journalQuest, S.loadZones, S.objectiveSources
local onQuest, owned, questZone, settings, showAlert, toast = S.onQuest, S.owned, S.questZone, S.settings, S.showAlert, S.toast
local zone = S.zone

---------------------------------------------------------------------------
-- Bags and bank: a quest item left in the bank (the quest cannot be finished with it there), and the clean-up of
-- quest items nothing needs any more.
---------------------------------------------------------------------------

-- The bag and bank helpers stay in this scope (Lua allows 200 locals alive at once in a file); these names are
-- used further down.
local itemInfoInstant, itemInfo, itemLabel, scanBank, objectiveDone, bankNeeds, bankText
local buysHere, pointTo, buyText, shopReminders, bankReminder, turnInReminder, refreshCleanup, openCleanup
do
local getNumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
local pickupItem = (C_Container and C_Container.PickupContainerItem) or PickupContainerItem
itemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
itemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local QUEST_CLASS = (Enum and Enum.ItemClass and Enum.ItemClass.Questitem) or 12

-- itemID, count, link, icon, locked of one bag slot (the modern API returns a table, the old one values).
local function slotInfo(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local t = C_Container.GetContainerItemInfo(bag, slot)
        if type(t) == "table" then return t.itemID, t.stackCount, t.hyperlink, t.iconFileID, t.isLocked end
        return nil
    end
    if not GetContainerItemInfo then return nil end
    local icon, count, locked, _, _, _, link, _, _, id = GetContainerItemInfo(bag, slot)
    return id, count, link, icon, locked
end

-- The quest an item in the bags starts, and whether the player is on it.
local function slotQuest(bag, slot)
    if C_Container and C_Container.GetContainerItemQuestInfo then
        local t = C_Container.GetContainerItemQuestInfo(bag, slot)
        if type(t) == "table" then return t.questID, t.isActive end
    elseif GetContainerItemQuestInfo then
        local _, questID, active = GetContainerItemQuestInfo(bag, slot)
        return questID, active
    end
    return nil
end

function itemLabel(id)
    return (itemInfo and itemInfo(id)) or field(QDB.Item, id, "name") or ("#" .. id)
end

local function playerBags()
    local list = {}
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do list[#list + 1] = bag end
    return list
end

-- Items in the bags that start a quest the player can take now (not on it, not done): { { questID, itemID, name, icon } }.
function C.bagStarters()
    local out, seen = {}, {}
    local level = UnitLevel("player") or 1
    for _, bag in ipairs(playerBags()) do
        for slot = 1, getNumSlots and getNumSlots(bag) or 0 do
            local id, _, _, icon = slotInfo(bag, slot)
            if id then
                local q, active = slotQuest(bag, slot)
                if not (q and q > 0) then q = field(QDB.Item, id, "startQuest") end
                if type(q) == "number" and q > 0 and not active and not seen[q] and not onQuest(q) and not done(q)
                    and C.fitsPlayer(q) and (field(QDB.Quest, q, "requiredLevel") or 0) <= level then
                    seen[q] = true
                    out[#out + 1] = { questID = q, itemID = id, icon = icon,
                        name = field(QDB.Quest, q, "name") or ("#" .. q) }
                end
            end
        end
    end
    return out
end

-- Whether the bags' contents moved since the last call: each slot's item and count (an empty slot too, for the "bags
-- full" reminder). BAG_UPDATE_DELAYED also comes for a lock, a cooldown or a durability change, and every looted
-- grey item redrew the whole tracker. The same table is written over each time.
do
    local sig, sigLen = {}, nil
    function C.bagsMoved()
        local n, moved = 0, sigLen == nil
        for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
            local slots = getNumSlots and getNumSlots(bag) or 0
            n = n + 1
            if sig[n] ~= slots then sig[n], moved = slots, true end
            for slot = 1, slots do
                local id, count = slotInfo(bag, slot)
                n = n + 1
                id = id or 0
                if sig[n] ~= id then sig[n], moved = id, true end
                n = n + 1
                count = count or 0
                if sig[n] ~= count then sig[n], moved = count, true end
            end
        end
        if sigLen ~= n then moved = true end
        for k = n + 1, sigLen or 0 do sig[k] = nil end
        sigLen = n
        return moved
    end
end

-- Character bank containers only: on modern clients with Character Bank Tabs, read only purchased character tabs
-- (excluding Account/Warband bank tabs and deprecated BANK_CONTAINER); otherwise fall back to classic bank bags.
local function bankBags()
    if C_Bank and Enum and Enum.BankType and Enum.BankType.Character
        and (C_Bank.FetchPurchasedBankTabIDs or C_Bank.FetchPurchasedBankTabData) then
        local list = {}
        if C_Bank.FetchPurchasedBankTabIDs then
            for _, id in ipairs(C_Bank.FetchPurchasedBankTabIDs(Enum.BankType.Character) or {}) do
                if type(id) == "number" then list[#list + 1] = id end
            end
        else
            for _, tab in ipairs(C_Bank.FetchPurchasedBankTabData(Enum.BankType.Character) or {}) do
                if type(tab) == "table" and type(tab.ID) == "number" then list[#list + 1] = tab.ID end
            end
        end
        if #list > 0 or (Enum.BagIndex and Enum.BagIndex.CharacterBankTab_1 and (getNumSlots(BANK_CONTAINER or -1) or 0) == 0) then
            return list
        end
    end
    local list, seen = {}, {}
    local function add(bag)
        if type(bag) == "number" and not seen[bag] then
            seen[bag] = true
            list[#list + 1] = bag
        end
    end
    add(BANK_CONTAINER or -1)
    local numBankBags = NUM_BANKBAGSLOTS
    if type(numBankBags) == "number" and numBankBags > 0 then
        local first = (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) + 1
        for bag = first, first + numBankBags - 1 do add(bag) end
    end
    if Enum and type(Enum.BagIndex) == "table" then
        for name, bag in pairs(Enum.BagIndex) do
            if type(name) == "string" and name:find("Bank")
                and not name:find("^Account") and not name:find("^CharacterBankTab") then
                add(bag)
            end
        end
    end
    return list
end

-- The bank can only be read while it is open: its contents are kept per character until the next visit.
C.bankOpen = false
-- Monra Bag System's API while it keeps a bank snapshot (GetBankCounts gives nil with its snapshot off).
function C.mbsBankAPI()
    local mbs = _G.MonraBagSystemAPI
    if type(mbs) ~= "table" or type(mbs.GetBankCounts) ~= "function" then return nil end
    local ok, counts = pcall(mbs.GetBankCounts)
    if ok and type(counts) == "table" then return mbs end
end

-- With Monra Bag System loaded it owns the saved bank record (contract "bank.snapshot"): our scan then only
-- serves the open bank, and nothing is saved twice.
function scanBank()
    local items = {}
    for _, bag in ipairs(bankBags()) do
        for slot = 1, getNumSlots(bag) or 0 do
            local id, count = slotInfo(bag, slot)
            if id then items[id] = (items[id] or 0) + (count or 1) end
        end
    end
    C.mbsBankCache = nil
    if C.mbsBankAPI() then
        C.liveBank = items
        ns.InitDB().bank = nil
    else
        C.liveBank = nil
        ns.InitDB().bank = items
    end
end

-- What the bank holds: the open bank as scanned, else Monra Bag System's snapshot (read once per bank visit),
-- else our own record from the last visit.
function C.bankCounts()
    if C.bankOpen and C.liveBank then return C.liveBank end
    if C.mbsBankCache == nil then
        local mbs = _G.MonraBagSystemAPI
        local ok, counts = false, nil
        if type(mbs) == "table" and type(mbs.GetBankCounts) == "function" then ok, counts = pcall(mbs.GetBankCounts) end
        C.mbsBankCache = ok and type(counts) == "table" and counts or false
    end
    if C.mbsBankCache then return C.mbsBankCache end
    return ns.InitDB().bank
end

-- Log objective matching this item name: done (bool), required (number or nil), fulfilled (number or nil).
-- Lower-cased text, kept: objective texts and names are matched many times per tracker pass, and each :lower() was
-- a new string. (Emptied now and then: objective texts carry their counts, so new ones keep coming.)
do
    local lowerMemo, lowerCount = {}, 0
    function C.lower(s)
        local l = lowerMemo[s]
        if l then return l end
        if lowerCount >= 2000 then
            wipe(lowerMemo)
            lowerCount = 0
        end
        l = s:lower()
        lowerMemo[s] = l
        lowerCount = lowerCount + 1
        return l
    end
end

function objectiveDone(questID, name)
    if not name then return false end
    local lower = C.lower(name)
    for _, obj in ipairs(C_QuestLog.GetQuestObjectives(questID) or C.none) do
        if obj.text and C.lower(obj.text):find(lower, 1, true) then
            return obj.finished == true, obj.numRequired, obj.numFulfilled
        end
    end
    return false
end

-- Items an unfinished quest still needs that sit in the bank:
-- { { id, name, count (in bank), take (how many to withdraw), required (or nil), inBags } } or nil.
function bankNeeds(questID)
    local bank = C.bankCounts()
    if type(bank) ~= "table" or not next(bank) then return nil end
    local out, seen
    local function check(id, isObjective)
        if type(id) ~= "number" or (bank[id] or 0) == 0 or (seen and seen[id]) then return end
        local name = itemLabel(id)
        local inBank = bank[id]
        local inBags = getCount(id) or 0
        local req, missing
        if isObjective then
            local done, numReq, numFul = objectiveDone(questID, name)
            if done then return end
            if type(numReq) == "number" and numReq > 0 then
                req = numReq
                local have = math.max(inBags, numFul or 0)
                missing = math.max(0, req - have)
                if missing == 0 then return end
            end
        else
            -- Only when the bags lack it: a spare copy in the bank is fine.
            if inBags > 0 then return end
            req, missing = 1, 1
        end
        out, seen = out or {}, seen or {}
        seen[id] = true
        out[#out + 1] = {
            id = id,
            name = name,
            count = inBank,
            take = missing and math.min(inBank, missing) or inBank,
            required = req,
            inBags = inBags,
        }
    end
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) == "table" then
        for _, e in ipairs(o[3] or {}) do check(e[1], true) end
        for _, e in ipairs(o[6] or {}) do check(e[3], false) end
    end
    check(field(QDB.Quest, questID, "sourceItemId"), false)
    for _, id in ipairs(field(QDB.Quest, questID, "requiredSourceItems") or {}) do check(id, false) end
    local entry = journalQuest(questID)
    if entry and type(entry.q.requiredItem) == "table" then check(entry.q.requiredItem[1], false) end
    return out
end

function bankText(needs, showNeed)
    local parts = {}
    for _, n in ipairs(needs) do
        local qty = n.take or n.count
        local s = n.name .. (qty > 1 and (" x" .. qty) or "")
        if showNeed and n.required and (n.inBags or 0) + n.count < n.required then
            s = s .. " (" .. ((n.inBags or 0) + n.count) .. "/" .. n.required .. ")"
        end
        parts[#parts + 1] = s
    end
    return table.concat(parts, ", ")
end

---------------------------------------------------------------------------
-- Shopping: items a quest in the log still needs that a vendor in the current area sells (a quest of another
-- zone can need something bought in a city). Cached per item and area; whether it is still needed is read live.
---------------------------------------------------------------------------

do
local vendorCache, buyItems = {}, {}

function C.fromContainer(itemID)
    local c = field(QDB.Item, itemID, "itemDrops")
    if type(c) == "table" and #c > 0 then return true end
    -- Handed out by a quest (the reports of a quest chain): the database lists a vendor, but it is a reward.
    local r = field(QDB.Item, itemID, "questRewards")
    return type(r) == "table" and #r > 0
end

-- A vendor in the current area selling the item: { npc, name, area, x, y } or nil.
local function vendorHere(itemID)
    if not here.area then return nil end
    local key = itemID .. ":" .. here.area
    local v = vendorCache[key]
    if v ~= nil then return v or nil end
    v = false
    -- An item that comes out of a container (a bundle) is opened, not bought: the vendor sells the bundle.
    local vendors = not C.fromContainer(itemID) and field(QDB.Item, itemID, "vendors")
    if type(vendors) == "table" then
        for i = 1, math.min(#vendors, 60) do
            local npc = vendors[i]
            local spawns = C.friendlyNpc(npc) and field(QDB.Npc, npc, "spawns")
            if type(spawns) == "table" then
                for area, coords in pairs(spawns) do
                    if canon(area) == here.area then
                        local c = type(coords) == "table" and coords[1]
                        v = { npc = npc, name = field(QDB.Npc, npc, "name") or "?", area = area,
                            x = c and c[1], y = c and c[2] }
                        break
                    end
                end
            end
            if v then break end
        end
    end
    vendorCache[key] = v
    return v or nil
end

-- The items a quest may need bought: { id, objective = true for an item objective }.
local function buyCandidates(questID)
    local list = buyItems[questID]
    if list then return list end
    list = {}
    local seen = {}
    local function add(id, objective)
        if type(id) == "number" and not seen[id] then
            seen[id] = true
            list[#list + 1] = { id = id, objective = objective }
        end
    end
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) == "table" then
        for _, e in ipairs(o[3] or {}) do add(e[1], true) end
    end
    add(field(QDB.Quest, questID, "sourceItemId"), false)
    for _, id in ipairs(field(QDB.Quest, questID, "requiredSourceItems") or {}) do add(id, false) end
    buyItems[questID] = list
    return list
end

-- Whether any of the quest's objectives is finished (the parts bought for its first step were used then).
function C.anyObjectiveDone(questID)
    for _, o in ipairs(C_QuestLog.GetQuestObjectives(questID) or C.none) do
        if o.finished then return true end
    end
    return false
end

-- What to buy here for an unfinished quest: { { itemID, name, vendor } } or nil.
function buysHere(questID)
    if not here.area then return nil end
    local out
    for _, c in ipairs(buyCandidates(questID)) do
        local v = vendorHere(c.id)
        if v then
            local name = itemLabel(c.id)
            local needed
            -- (a part to make something of: not again once the quest has moved on - the parts are used up then)
            if c.objective then needed = not objectiveDone(questID, name)
            else needed = not owned(c.id) and not C.anyObjectiveDone(questID) end
            if needed then
                out = out or {}
                out[#out + 1] = { itemID = c.id, name = name, vendor = v }
            end
        end
    end
    return out
end

-- A waypoint: TomTom when installed, else the game's own map pin.
function pointTo(area, x, y, title)
    if not (area and x and x >= 0) then return end
    local mapID = zone.areaToMap[area] or zone.areaToMap[canon(area)]
    if not mapID or mapID == 0 then return end
    C.waypoint(mapID, x, y, title)
end


function buyText(b)
    local v = b.vendor
    local where = (v.x and v.y and v.x >= 0) and (" (%.0f, %.0f)"):format(v.x, v.y) or ""
    local other = v.area and canon(v.area) ~= here.area
    if b.pick then
        -- An object usually carries the item's own name: then the place says it all.
        local place = areaName(canon(v.area)) .. where
        if v.name ~= b.name then place = v.name .. ", " .. place end
        return L.QT_PICK:format(b.name, place)
    end
    if other then where = ", " .. areaName(canon(v.area)) .. where end
    return L.QT_BUY:format(b.name, v.name .. where) .. (b.itemID and C.buyPriceText(b.itemID) or "")
end


-- Entering an area (or taking a quest in it): a toast per thing to buy here, once per visit.
local shopArea, shopTold = nil, {}
function shopReminders(all, buys)
    if shopArea ~= here.area then
        shopArea = here.area
        wipe(shopTold)
    end
    if not settings().reminders then return end
    local sound = false
    for _, e in ipairs(all) do
        for _, b in ipairs(buys[e.id] or {}) do
            local key = e.id .. ":" .. b.itemID
            if not shopTold[key] then
                shopTold[key] = true
                toast("b:" .. key, { title = L.QT_TOAST_BUY:format(b.name),
                    sub = b.vendor.name .. "  -  " .. (e.info.title or ("#" .. e.id)),
                    icon = getIcon and getIcon(b.itemID), color = C.shop })
                sound = true
            end
        end
    end
    if sound then PlaySound((SOUNDKIT and SOUNDKIT.MAP_PING) or 3175, "Master") end
end

-- At a vendor: the items quests in the log still need glow in the merchant window (the tooltip says how many and
-- for what) and a button buys them (shopHighlight); with shopAutoBuy they are bought as the window opens. Only what
-- is missing, only for money (never for tokens), never more than the vendor has. Set up once
-- (C.setupMerchant(), called from Tracker/Events.lua).
function C.setupMerchant()
    if not MerchantFrame or C.shopRefresh then return end
    local perPage = MERCHANT_ITEMS_PER_PAGE or 10
    local glows, needs = {}, {}
    local button
    local busyUntil, autoDone = 0, false

    local function itemIDAt(index)
        local id = GetMerchantItemID and GetMerchantItemID(index)
        if id then return id end
        local link = GetMerchantItemLink and GetMerchantItemLink(index)
        return link and tonumber(link:match("item:(%d+)"))
    end

    -- price (per lot), lot size, lots in stock (-1: no limit), extended cost (tokens).
    local function infoAt(index)
        if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
            local i = C_MerchantFrame.GetItemInfo(index)
            if i then return i.price, i.stackCount, i.numAvailable, i.hasExtendedCost end
        end
        if not GetMerchantItemInfo then return end
        local _, _, price, quantity, numAvailable, _, _, extendedCost = GetMerchantItemInfo(index)
        return price, quantity, numAvailable, extendedCost
    end

    -- What this vendor asks for each item (per piece, money only): remembered for the price hints.
    local function recordPrices()
        local prices = settings().vendorPrices
        if type(prices) ~= "table" or not GetMerchantNumItems then return end
        for index = 1, GetMerchantNumItems() or 0 do
            local id = itemIDAt(index)
            local price, lot, _, extended = infoAt(index)
            if id and not extended and type(price) == "number" and price > 0 then
                prices[id] = math.floor(price / math.max(1, lot or 1) + 0.5)
            end
        end
    end

    -- An objective text without its counter ("Linen Cloth: 0/10" or "0/10 Linen Cloth"), lower-cased and trimmed.
    local function objectiveName(text)
        local s = C.lower(text)
        local name = s:match("^(.-):%s*%d+%s*/%s*%d+%s*$") or s:match("^%s*%d+%s*/%s*%d+%s+(.+)$")
        if not name then name = s end
        return name:match("^%s*(.-)%s*$")
    end

    -- How many more of the item the quest needs: an item objective by its log progress, any other item 1 if not
    -- in the bags. An objective the log does not name (not loaded yet) needs nothing: never buy on a guess.
    local function missing(questID, c)
        local name = itemLabel(c.id)
        if c.objective then
            local lower = C.lower(name)
            for _, obj in ipairs(C_QuestLog.GetQuestObjectives(questID) or C.none) do
                if obj.text and objectiveName(obj.text) == lower then
                    if obj.finished then return 0 end
                    return math.max(0, (obj.numRequired or 1) - (obj.numFulfilled or 0))
                end
            end
            return 0
        end
        -- (a part already used up moved the quest on: not bought again)
        return (owned(c.id) or C.anyObjectiveDone(questID)) and 0 or 1
    end

    -- itemID -> { count = still missing, quests = { title, ... } } over every unfinished quest of the log.
    local function scanNeeds()
        wipe(needs)
        if dbError then return end
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            local id = info and not info.isHeader and not info.isHidden and info.questID
            if id and not (C_QuestLog.IsComplete and C_QuestLog.IsComplete(id)) then
                for _, c in ipairs(buyCandidates(id)) do
                    local n = missing(id, c)
                    if n > 0 then
                        local need = needs[c.id] or { count = 0, quests = {} }
                        needs[c.id] = need
                        need.count = c.objective and (need.count + n) or math.max(need.count, n)
                        need.quests[#need.quests + 1] = info.title or ("#" .. id)
                    end
                end
            end
        end
    end

    local function onBuyTab()
        return MerchantFrame:IsShown() and (MerchantFrame.selectedTab or 1) == 1
    end

    -- What this vendor can sell of it: { { index, id, lots, lot, count, cost } }, total cost.
    local function buyList()
        local list, total = {}, 0
        for index = 1, GetMerchantNumItems() do
            local id = itemIDAt(index)
            local need = id and needs[id]
            if need and need.count > 0 then
                local price, lot, stock, ext = infoAt(index)
                lot = (lot and lot > 0) and lot or 1
                if price and not ext and stock ~= 0 then
                    local lots = math.ceil(need.count / lot)
                    if stock and stock > 0 then lots = math.min(lots, stock) end
                    list[#list + 1] = { index = index, id = id, lots = lots, lot = lot, count = lots * lot,
                        cost = lots * price }
                    total = total + lots * price
                end
            end
        end
        return list, total
    end

    local refresh

    local function buy(list)
        if GetTime() < busyUntil or #list == 0 then return end
        local money, spent, parts = GetMoney(), 0, {}
        for _, b in ipairs(list) do
            if b.cost > money then
                ns.say(L.QT_SHOP_NO_MONEY:format(itemLabel(b.id)))
            else
                if b.lot > 1 then
                    -- Sold in lots: one call buys one lot.
                    for _ = 1, b.lots do BuyMerchantItem(b.index) end
                else
                    local max = GetMerchantItemMaxStack and GetMerchantItemMaxStack(b.index) or 0
                    if max < 1 then max = b.count end
                    local left = b.count
                    while left > 0 do
                        local n = math.min(left, max)
                        BuyMerchantItem(b.index, n)
                        left = left - n
                    end
                end
                money, spent = money - b.cost, spent + b.cost
                parts[#parts + 1] = itemLabel(b.id) .. (b.count > 1 and (" x" .. b.count) or "")
            end
        end
        if #parts > 0 then
            ns.say(L.QT_SHOP_BOUGHT:format(table.concat(parts, ", "), ns.FormatMoney(spent)))
        end
        -- The bags fill in a moment later: no second purchase of the same thing before that.
        busyUntil = GetTime() + 2
        C_Timer.After(2.1, function() refresh() end)
        refresh()
    end

    local function glowFor(n)
        local g = glows[n]
        if g then return g end
        local b = _G["MerchantItem" .. n .. "ItemButton"]
        if not b then return nil end
        g = b:CreateTexture(nil, "OVERLAY")
        g:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
        g:SetBlendMode("ADD")
        g:SetPoint("CENTER")
        g:SetSize((b:GetWidth() or 37) * 1.9, (b:GetHeight() or 37) * 1.9)
        g:SetVertexColor(C.shop[1], C.shop[2], C.shop[3])
        g:Hide()
        glows[n] = g
        return g
    end

    local function makeButton()
        if button then return button end
        button = CreateFrame("Button", nil, MerchantFrame, "UIPanelButtonTemplate")
        button:SetSize(150, 20)
        local anchor = _G.MerchantItem2 or MerchantFrame
        button:SetPoint("BOTTOMRIGHT", anchor, "TOPRIGHT", 0, 4)
        button:SetScript("OnClick", function()
            scanNeeds()
            buy(buyList())
        end)
        button:SetScript("OnEnter", function(self)
            local list, total = buyList()
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(L.QT_TITLE, 1, 0.82, 0)
            for _, b in ipairs(list) do
                GameTooltip:AddDoubleLine(itemLabel(b.id) .. (b.count > 1 and (" x" .. b.count) or ""),
                    ns.FormatMoney(b.cost), 1, 1, 1, 1, 1, 1)
            end
            GameTooltip:AddLine(L.QT_SHOP_TOTAL:format(ns.FormatMoney(total)), C.shop[1], C.shop[2], C.shop[3])
            GameTooltip:Show()
        end)
        button:SetScript("OnLeave", function() GameTooltip:Hide() end)
        return button
    end

    function refresh()
        local s = settings()
        local open = MerchantFrame:IsShown() and not dbError
        local active = open and (s.shopHighlight or s.shopAutoBuy)
        if active then scanNeeds() else wipe(needs) end
        local tab = open and onBuyTab()
        local page = MerchantFrame.page or 1
        for n = 1, perPage do
            local g = glowFor(n)
            if g then
                local id = tab and s.shopHighlight and itemIDAt((page - 1) * perPage + n)
                local need = id and needs[id]
                g:SetShown(need and need.count > 0 or false)
            end
        end
        local list = {}
        if tab and active then list = buyList() end
        if #list > 0 then
            local b = makeButton()
            b:SetText(L.QT_SHOP_BUY_BTN:format(#list))
            b:SetEnabled(GetTime() >= busyUntil)
            b:Show()
        elseif button then
            button:Hide()
        end
    end
    C.shopRefresh = function()
        if MerchantFrame:IsShown() then refresh() end
    end

    if MerchantFrame_Update then hooksecurefunc("MerchantFrame_Update", C.shopRefresh) end
    hooksecurefunc(GameTooltip, "SetMerchantItem", function(tt, index)
        if not settings().shopHighlight then return end
        local id = itemIDAt(index)
        local need = id and needs[id]
        if need and need.count > 0 then
            tt:AddLine(L.QT_SHOP_NEEDED:format(need.count, table.concat(need.quests, ", ")),
                C.shop[1], C.shop[2], C.shop[3], true)
            tt:Show()
        end
    end)

    -- Monra Bag System's answer to one of its MonraBagSystemAPI questions (false without it, or on an error).
    local function mbsAsks(name, ...)
        local mbs = _G.MonraBagSystemAPI
        if type(mbs) ~= "table" or type(mbs[name]) ~= "function" then return false end
        local ok, yes = pcall(mbs[name], ...)
        return ok and yes == true
    end

    -- Auto repair: everything, from the player's own money, when the vendor repairs and it can be paid.
    -- Left to Monra Bag System while its own auto repair is on (it can also use guild money).
    local function repair()
        if not (settings().autoRepair and CanMerchantRepair and CanMerchantRepair()) then return end
        if mbsAsks("Repairs") or ns.Conflicts.Yields("autoRepair") then return end
        local cost, can = GetRepairAllCost()
        if not (can and cost and cost > 0) then return end
        if GetMoney() < cost then
            ns.say(L.QT_REPAIR_NO_MONEY:format(ns.FormatMoney(cost)))
            return
        end
        RepairAllItems()
        ns.say(L.QT_REPAIRED:format(ns.FormatMoney(cost)))
    end

    -- Auto sell junk: grey items with a vendor price, one every moment (the server drops sales sent too fast).
    local Cn = C_Container
    local function slotData(bag, slot)
        if Cn and Cn.GetContainerItemInfo then
            local i = Cn.GetContainerItemInfo(bag, slot)
            if i then return i.quality, i.hasNoValue, i.isLocked, i.stackCount, i.itemID, i.hyperlink end
            return nil
        end
        if GetContainerItemInfo then
            local _, count, locked, quality, _, _, link, _, noValue, id = GetContainerItemInfo(bag, slot)
            return quality, noValue, locked, count, id, link
        end
    end
    local function junkSlots()
        local list = {}
        local numSlots = (Cn and Cn.GetContainerNumSlots) or GetContainerNumSlots
        for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
            for slot = 1, numSlots(bag) or 0 do
                local quality, noValue, locked, count, id, link = slotData(bag, slot)
                if quality == 0 and not noValue and not locked and id and not mbsAsks("IsItemPinned", link or id) then
                    local price = (itemInfo and select(11, itemInfo(id))) or 0
                    if price > 0 then list[#list + 1] = { bag = bag, slot = slot, id = id, value = price * (count or 1) } end
                end
            end
        end
        return list
    end
    local selling, sellSold, sellEarned, showToken = nil, 0, 0, 0
    local function tryAutoBuy()
        if settings().shopAutoBuy and not autoDone and onBuyTab() and MerchantFrame:IsShown() then
            autoDone = true
            refresh()
            buy(buyList())
        end
    end
    local function stopSelling(runAutoBuy)
        if selling then
            selling:Cancel()
            selling = nil
            if sellSold > 0 then ns.say(L.QT_SOLD_JUNK:format(sellSold, ns.FormatMoney(sellEarned))) end
            sellSold, sellEarned = 0, 0
            if runAutoBuy then C_Timer.After(0.2, tryAutoBuy) end
        end
    end
    -- Left to Monra Bag System while its own auto sell is on: it also sells what the player marked as junk and
    -- keeps pinned items. Otherwise ours still never sells an item pinned there. Another junk seller the player
    -- left it to (Conflicts.lua) does it instead too.
    local function sellJunk()
        if selling or not settings().autoSellJunk or mbsAsks("SellsJunk") or ns.Conflicts.Yields("autoSell") then return false end
        local list = junkSlots()
        if #list == 0 then return false end
        local use = (Cn and Cn.UseContainerItem) or UseContainerItem
        local i = 0
        sellEarned, sellSold = 0, 0
        selling = C_Timer.NewTicker(0.15, function()
            i = i + 1
            local s = list[i]
            if not s or not MerchantFrame:IsShown() then
                stopSelling(MerchantFrame:IsShown())
                return
            end
            -- Still the same grey item there (nothing moved in the meantime).
            local quality, noValue, locked, _, id = slotData(s.bag, s.slot)
            if id == s.id and quality == 0 and not noValue and not locked then
                use(s.bag, s.slot)
                sellEarned, sellSold = sellEarned + s.value, sellSold + 1
            end
        end)
        return true
    end

    local ev = CreateFrame("Frame")
    for _, name in ipairs({ "MERCHANT_SHOW", "MERCHANT_CLOSED", "MERCHANT_UPDATE", "BAG_UPDATE_DELAYED",
        "QUEST_LOG_UPDATE" }) do
        pcall(ev.RegisterEvent, ev, name)
    end
    ev:SetScript("OnEvent", perfed("merchant events", function(_, event)
        if event == "MERCHANT_CLOSED" then
            showToken = showToken + 1
            stopSelling(false)
            autoDone = false
            if button then button:Hide() end
            return
        end
        if event == "MERCHANT_SHOW" then
            autoDone = false
            showToken = showToken + 1
            local tok = showToken
            -- The window and its items are there a moment after the event.
            C_Timer.After(0.3, function()
                if tok ~= showToken or not MerchantFrame:IsShown() then return end
                recordPrices()
                local isSelling = sellJunk()
                repair()
                refresh()
                if not isSelling then tryAutoBuy() end
            end)
            return
        end
        if event == "MERCHANT_UPDATE" and MerchantFrame:IsShown() then recordPrices() end
        C.shopRefresh()
    end))
end

end -- shopping

do
-- At the bank: everything the quests in the log still need from it.
bankReminder = function()
    if not settings().reminders then return end
    local all, byId, titles, seenTitle = {}, {}, {}, {}
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID and not C_QuestLog.IsComplete(info.questID) then
            local needs = bankNeeds(info.questID)
            if needs then
                local title = info.title or ("#" .. info.questID)
                if not seenTitle[title] then
                    seenTitle[title] = true
                    titles[#titles + 1] = title
                end
                for _, n in ipairs(needs) do
                    local prev = byId[n.id]
                    if prev then
                        prev.take = math.min(prev.count, prev.take + n.take)
                        if n.required then prev.required = (prev.required or 0) + n.required end
                    else
                        local copy = {
                            id = n.id,
                            name = n.name,
                            count = n.count,
                            take = n.take,
                            required = n.required,
                            inBags = n.inBags,
                        }
                        byId[n.id] = copy
                        all[#all + 1] = copy
                    end
                end
                ns.say(L.QB_IN_BANK:format(bankText(needs, true)) .. " - " .. title)
            end
        end
    end
    if #all > 0 then
        showAlert(L.QB_TAKE:format(bankText(all, true)), getIcon and getIcon(all[1].id), false,
            table.concat(titles, ", "))
    end
end

-- Items the currently shown quest turn-in requires, when the player lacks them in bags but holds enough in the bank
-- to finish the turn-in right away. Returns nil if anything is still short even with the bank.
local function turnInBankNeeds(questID)
    local bank = C.bankCounts()
    if type(bank) ~= "table" or not next(bank) then return nil end
    if GetNumQuestItems and GetQuestItemInfo then
        local n = GetNumQuestItems() or 0
        if n == 0 then return nil end
        local out, seen = {}, {}
        for i = 1, n do
            local name, _, numItems, _, _, itemID = GetQuestItemInfo("required", i)
            if type(itemID) ~= "number" and GetQuestItemLink then
                local link = GetQuestItemLink("required", i)
                itemID = link and tonumber(link:match("item:(%d+)")) or nil
            end
            if type(itemID) ~= "number" then return nil end
            local req = (type(numItems) == "number" and numItems > 0) and numItems or 1
            local inBags = getCount(itemID) or 0
            if inBags < req then
                local inBank = bank[itemID] or 0
                if inBags + inBank < req then return nil end
                if not seen[itemID] then
                    seen[itemID] = true
                    out[#out + 1] = {
                        id = itemID,
                        name = name or itemLabel(itemID),
                        count = inBank,
                        take = req - inBags,
                        required = req,
                        inBags = inBags,
                    }
                end
            end
        end
        return #out > 0 and out or nil
    end
    local needs = bankNeeds(questID)
    if not needs then return nil end
    for _, item in ipairs(needs) do
        if not item.required or (item.inBags or 0) + item.count < item.required then return nil end
    end
    return needs
end

-- At the quest giver, turning in a quest that lacks an item the bank holds enough of to finish it.
turnInReminder = function()
    if not settings().reminders then return end
    if IsQuestCompletable and IsQuestCompletable() then return end
    local questID = GetQuestID and GetQuestID()
    if not (questID and questID > 0) then return end
    local needs = turnInBankNeeds(questID)
    if not needs then return end
    local title = GetTitleText and GetTitleText()
    if not title or title == "" then
        title = (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID))
            or field(QDB.Quest, questID, "name") or ("#" .. questID)
    end
    showAlert(L.QB_TURNIN:format(bankText(needs)), getIcon and getIcon(needs[1].id), false, title)
end
end

-- Free slots in the general bags (backpack and bags 1-4, plain bags only: a profession or special bag does not
-- take loot of every kind): Monra Bag System's count when it gives one, else our own. free, total or nil.
function C.freeBagSlots()
    local mbs = _G.MonraBagSystemAPI
    if type(mbs) == "table" and type(mbs.GetFreeSlots) == "function" then
        local ok, free, total = pcall(mbs.GetFreeSlots)
        if ok and type(free) == "number" then return free, total end
    end
    local numFree = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
    if not numFree then return nil end
    local free, total = 0, 0
    for bag = 0, 4 do
        local n, family = numFree(bag)
        if type(n) == "number" and (family == nil or family == 0) then
            free = free + n
            total = total + (getNumSlots(bag) or 0)
        end
    end
    if total == 0 then return nil end
    return free, total
end

-- Entering a dungeon or raid with the bags almost full: one alert per entry (the loot would not fit).
function C.bagsFullReminder()
    local s = settings()
    local kind = here.instanceType
    if not (here.inInstance and (kind == "party" or kind == "raid")) then
        C.bagsFullTold = nil
        return
    end
    if C.bagsFullTold or s.bagsFullReminder == false then return end
    local free = C.freeBagSlots()
    if not free then return end
    C.bagsFullTold = true
    local limit = tonumber(s.bagsFullThreshold) or 6
    if free >= limit then return end
    local name = here.instanceName or (here.area and areaName(here.area)) or ""
    local msg = L.QT_BAGS_FULL:format(free)
    ns.say(msg .. (name ~= "" and (" - " .. name) or ""))
    showAlert(msg, "Interface/Icons/INV_Misc_Bag_08", false, L.QT_BAGS_FULL_SUB)
end

-- Quest items in the bags worth deleting: no sell value, and no quest of this character needs them.
-- sure = every quest the database ties the item to is done (or not for this character); otherwise the use is
-- unknown and the player decides.
do (function()
-- Dungeon/raid keys, attunements, boss-summoning items, and permanent quest tools that must never be deleted.
local PROTECTED_KEY_ITEMS = {
    [5396] = true,  -- Key to Searing Gorge
    [6893] = true,  -- Workshop Key (Gnomeregan)
    [7146] = true,  -- The Scarlet Key
    [9240] = true,  -- Mallet of Zul'Farrak
    [11000] = true, -- Shadowforge Key
    [12219] = true, -- Unadorned Seal of Ascension (UBRS pre-quest)
    [12344] = true, -- Seal of Ascension (UBRS)
    [12382] = true, -- Key to the City (Stratholme)
    [12846] = true, -- Argent Dawn Commission
    [13544] = true, -- Spectral Essence (Scholomance)
    [13704] = true, -- Skeleton Key (Scholomance)
    [16309] = true, -- Drakefire Amulet (Onyxia)
    [17191] = true, -- Scepter of Celebras (Maraudon)
    [17203] = true, -- Sulfuron Ingot
    [17333] = true, -- Aqual Quintessence (Molten Core)
    [18249] = true, -- Crescent Key (Dire Maul)
    [18250] = true, -- Gordok Shackle Key
    [18266] = true, -- Gordok Courtyard Key
    [18268] = true, -- Gordok Inner Door Key
    [18562] = true, -- Elementium Ore
    [18563] = true, -- Bindings of the Windseeker (Left)
    [18564] = true, -- Bindings of the Windseeker (Right)
    [18987] = true, -- Blackhand's Command (BWL attunement)
    [19974] = true, -- Mudskunk Lure (ZG)
    [20402] = true, -- Agent of Nozdormu
    [21176] = true, -- Black Qiraji Resonating Crystal
    [21229] = true, -- Qiraji Lord's Insignia
    [21986] = true, -- Banner of Provocation (T0.5)
    [22057] = true, -- Brazier of Invocation (T0.5)
    [22520] = true, -- Phylactery of Kel'Thuzad
    [22754] = true, -- Eternal Quintessence (Molten Core)
    [24140] = true, -- Blackened Urn (Nightbane, Karazhan)
    [24490] = true, -- The Master's Key (Karazhan)
    [27991] = true, -- Shadow Labyrinth Key
    [28395] = true, -- Shattered Halls Key
    [29905] = true, -- Kael's Vial Remnant (Hyjal attunement)
    [29906] = true, -- Vashj's Vial Remnant (Hyjal attunement)
    [30622] = true, -- Flamewrought Key (Alliance)
    [30623] = true, -- Reservoir Key
    [30633] = true, -- Auchenai Key
    [30634] = true, -- Warpforged Key
    [30635] = true, -- Key of Time
    [30637] = true, -- Flamewrought Key (Horde)
    [31084] = true, -- Key to the Arcatraz
    [31241] = true, -- Primed Key Mold (Shattered Halls)
    [31704] = true, -- The Tempest Key
    [32405] = true, -- Verdant Sphere
    [32449] = true, -- Essence-Infused Moonstone (Anzu)
    [32649] = true, -- Medallion of Karabor (Black Temple)
    [32757] = true, -- Blessed Medallion of Karabor
    [44581] = true, -- Heroic Key to the Focusing Iris
    [44582] = true, -- Key to the Focusing Iris
    [45796] = true, -- Celestial Planetarium Key
    [45798] = true, -- Heroic Celestial Planetarium Key
}

local function isKeyOrAttunementName(name)
    if type(name) ~= "string" or name == "" then return false end
    local lo = name:lower()
    for _, pat in ipairs({
        "attun", "medallion", "quintessence", "scepter", "mallet", "brazier",
        "seal of ", "amulet", "moonstone", "vial remnant", "blackened urn", "key",
    }) do
        if lo:find(pat, 1, true) then return true end
    end
    return false
end

local function formatMoney(copper)
    copper = tonumber(copper) or 0
    if copper <= 0 then return nil end
    if GetCoinTextureString then return GetCoinTextureString(copper) end
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. "g" end
    if s > 0 then parts[#parts + 1] = s .. "s" end
    if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
    return table.concat(parts, " ")
end

local function fitsPlayer(questID)
    return C.ownSide(questID)
end
C.fitsPlayer = fitsPlayer
local function questUsesItem(questID, itemID)
    if field(QDB.Quest, questID, "sourceItemId") == itemID then return true end
    for _, id in ipairs(field(QDB.Quest, questID, "requiredSourceItems") or {}) do
        if id == itemID then return true end
    end
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) == "table" then
        for _, e in ipairs(o[3] or {}) do if e[1] == itemID then return true end end
        for _, e in ipairs(o[6] or {}) do if e[3] == itemID then return true end end
    end
    local entry = journalQuest(questID)
    if entry then
        for _, key in ipairs({ "requiredItem", "startItem", "noteItem" }) do
            if type(entry.q[key]) == "table" and entry.q[key][1] == itemID then return true end
        end
    end
    return false
end

local function neededItems()
    local need = {}
    local function add(id)
        if type(id) == "number" then need[id] = true end
    end
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID then
            local q = info.questID
            add(field(QDB.Quest, q, "sourceItemId"))
            for _, id in ipairs(field(QDB.Quest, q, "requiredSourceItems") or {}) do add(id) end
            local o = field(QDB.Quest, q, "objectives")
            if type(o) == "table" then
                for _, e in ipairs(o[3] or {}) do add(e[1]) end
                for _, e in ipairs(o[6] or {}) do add(e[3]) end
            end
            if GetQuestLogSpecialItemInfo then
                local link = GetQuestLogSpecialItemInfo(i)
                add(link and tonumber(link:match("item:(%d+)")))
            end
            local entry = journalQuest(q)
            if entry then
                for _, key in ipairs({ "requiredItem", "startItem", "noteItem" }) do
                    if type(entry.q[key]) == "table" then add(entry.q[key][1]) end
                end
            end
        end
    end
    return need
end

-- A quest this character can never take any more: its alternative is done, the quest it leads to is done, it closed
-- with another quest, or the player is past its top level (levels only go up).
local function closedForGood(q, level)
    local Q = QDB.Quest
    local exclusive = field(Q, q, "exclusiveTo")
    if type(exclusive) == "table" then
        for _, other in ipairs(exclusive) do
            if done(other) then return true end
        end
    end
    local untilDone = field(Q, q, "availableUntilCompleted")
    if untilDone and done(untilDone) then return true end
    local leadsTo = field(Q, q, "breadcrumbForQuestId")
    if leadsTo and leadsTo > 0 and done(leadsTo) then return true end
    local maxLevel = field(Q, q, "requiredMaxLevel")
    if maxLevel and maxLevel > 0 and level > maxLevel then return true end
    return false
end

local function isProtectedItem(id, equipLoc, bindType)
    if PROTECTED_KEY_ITEMS[id] then return true end
    -- (the game says "INVTYPE_NON_EQUIP..." for what cannot be worn)
    if type(equipLoc) == "string" and equipLoc ~= "" and not equipLoc:find("^INVTYPE_NON_EQUIP") then return true end
    if type(bindType) == "number" and bindType >= 7 then return true end
    return false
end

local function chainNeedsItem(questID, itemID, level)
    local seen = { [questID] = true }
    local cur = field(QDB.Quest, questID, "nextQuestInChain")
    for _ = 1, 5 do
        if type(cur) ~= "number" or cur <= 0 or seen[cur] then break end
        seen[cur] = true
        if (onQuest(cur) or (not done(cur) and fitsPlayer(cur) and not closedForGood(cur, level)))
            and questUsesItem(cur, itemID) then
            return true
        end
        cur = field(QDB.Quest, cur, "nextQuestInChain")
    end
    return false
end

local function entityNames(entity, ids)
    local out, seen = {}, {}
    for _, eid in ipairs(ids or {}) do
        local n = field(entity, eid, "name")
        if n and not seen[n] then
            seen[n] = true
            out[#out + 1] = n
            if #out == 3 then break end
        end
    end
    return #out > 0 and table.concat(out, ", ") or nil
end

local function describeItemSources(id, related, rewardQuests)
    local sources = {}
    local npcs = field(QDB.Item, id, "npcDrops")
    if type(npcs) == "table" and #npcs > 0 then
        local s = entityNames(QDB.Npc, npcs)
        if s then sources[#sources + 1] = L.QC_SRC_NPC:format(s) end
    end
    local objs = field(QDB.Item, id, "objectDrops")
    if type(objs) == "table" and #objs > 0 then
        local s = entityNames(QDB.Object, objs)
        if s then sources[#sources + 1] = L.QC_SRC_OBJ:format(s) end
    end
    local items = field(QDB.Item, id, "itemDrops")
    if type(items) == "table" and #items > 0 then
        local s = entityNames(QDB.Item, items)
        if s then sources[#sources + 1] = L.QC_SRC_ITEM:format(s) end
    end
    local vendors = field(QDB.Item, id, "vendors")
    if type(vendors) == "table" and #vendors > 0 then
        local s = entityNames(QDB.Npc, vendors)
        if s then sources[#sources + 1] = L.QC_SRC_VENDOR:format(s) end
    end
    if type(rewardQuests) == "table" and #rewardQuests > 0 then
        local s = entityNames(QDB.Quest, rewardQuests)
        if s then sources[#sources + 1] = L.QC_SRC_REWARD:format(s) end
    end
    if #sources == 0 then
        for _, q in ipairs(related) do
            if field(QDB.Quest, q, "sourceItemId") == id then
                sources[#sources + 1] = L.QC_SRC_QUEST
                break
            end
        end
    end
    return sources, sources[1] or L.QC_SRC_UNKNOWN
end

local function describeQuests(related, rewardQuests, startId, slotStartId, level)
    loadZones() -- the areas are read by the first render, which may not have run yet
    local quests, seen, rewardSet = {}, {}, {}
    for _, q in ipairs(rewardQuests or {}) do rewardSet[q] = true end
    local function addQ(q)
        if type(q) ~= "number" or q <= 0 or seen[q] then return end
        seen[q] = true
        local qName = field(QDB.Quest, q, "name") or ("#" .. q)
        local z = questZone(q)
        local zName = z and areaName(z)
        local tag
        if rewardSet[q] then
            tag = L.QC_QUEST_REWARD
        elseif q == startId or q == slotStartId then
            tag = L.QC_QUEST_STARTS
        elseif done(q) then
            tag = L.QC_QUEST_DONE
        elseif not fitsPlayer(q) then
            tag = L.QC_QUEST_WRONG
        elseif closedForGood(q, level) then
            tag = L.QC_QUEST_CLOSED
        else
            tag = L.QC_QUEST_DONE
        end
        quests[#quests + 1] = { id = q, name = qName, zone = zName, tag = tag }
    end
    for _, q in ipairs(related) do addQ(q) end
    for _, q in ipairs(rewardQuests or {}) do addQ(q) end
    local summary
    if #quests > 0 then
        local first = quests[1]
        summary = first.name .. " (" .. first.tag .. ")" .. (first.zone and (" - " .. first.zone) or "")
        if #quests > 1 then summary = summary .. " +" .. (#quests - 1) end
    else
        summary = L.QC_QUEST_UNKNOWN
    end
    return quests, summary
end

-- The clean-up verdict on one quest item: nil when the window does not list it (not a quest item, item info not
-- cached yet, a quest still needs it, a protected key or tool), else a table whose sure is true for the "safe to
-- delete" (ticked) rows. need: neededItems(); startsID, active: the bag slot's quest (slotQuest), if known.
-- The window (cleanupCandidates) and QuestTrackerProAPI.IsObsoleteQuestItem both judge through this one function.
local function judgeQuestItem(id, need, level, startsID, active)
    if not id then return nil end
    local classID = itemInfoInstant and select(6, itemInfoInstant(id))
    local equipLoc, sellPrice, bindType
    if itemInfo then
        local _, _, _, _, _, _, _, _, eq, _, sp, _, _, bt = itemInfo(id)
        equipLoc, sellPrice, bindType = eq, sp, bt
    end
    -- Quest items with cached itemInfo only; protected keys/equippables/needed items are never listed.
    if classID ~= QUEST_CLASS or sellPrice == nil or need[id] or isProtectedItem(id, equipLoc, bindType) then
        return nil
    end
    local related = {}
    for _, q in ipairs(field(QDB.Item, id, "relatedQuests") or {}) do related[#related + 1] = q end
    local starts = field(QDB.Item, id, "startQuest")
    if type(starts) == "number" and starts > 0 then related[#related + 1] = starts end
    if startsID and startsID > 0 then related[#related + 1] = startsID end
    local rewardQuests = field(QDB.Item, id, "questRewards") or {}
    local itemName = itemLabel(id)
    local keyLike = isKeyOrAttunementName(itemName)
    local itemSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
    local hasOnUse = (itemSpell and itemSpell(id) ~= nil) or false
    if keyLike and (#rewardQuests > 0 or hasOnUse) then return nil end
    if active then return nil end
    for _, q in ipairs(related) do
        -- On it, still to do, or needed by a follow-up quest in the chain: keep.
        if onQuest(q) or (not done(q) and fitsPlayer(q) and not closedForGood(q, level))
            or chainNeedsItem(q, id, level) then
            return nil
        end
    end
    local hasReward = (#rewardQuests > 0)
    local hasValue = (sellPrice > 0)
    local isUnbound = (bindType == 0)
    local sure, reason = false, nil
    if #related > 0 and not hasValue and not hasReward and not isUnbound and not keyLike and not hasOnUse then
        sure, reason = true, L.QC_DONE
    elseif keyLike then
        reason = L.QC_REASON_KEY
    elseif hasValue then
        reason = L.QC_REASON_SELL
    elseif hasReward then
        reason = L.QC_REASON_REWARD
    elseif #related == 0 then
        reason = L.QC_UNKNOWN
    elseif isUnbound then
        reason = L.QC_REASON_UNBOUND
    else
        reason = L.QC_UNKNOWN
    end
    return {
        sure = sure, reason = reason, sellPrice = sellPrice, name = itemName,
        related = related, rewardQuests = rewardQuests, starts = starts,
    }
end

local function cleanupCandidates()
    local need = neededItems()
    local level = UnitLevel("player") or 1
    local out = {}
    for _, bag in ipairs(playerBags()) do
        for slot = 1, getNumSlots(bag) or 0 do
            local id, count, link, icon, locked = slotInfo(bag, slot)
            local startsID, active
            if id and not locked then startsID, active = slotQuest(bag, slot) end
            local v = id and not locked and judgeQuestItem(id, need, level, startsID, active)
            if v then
                local sellPrice = v.sellPrice
                local qty = count or 1
                local totalPrice = sellPrice * qty
                local valueText = totalPrice > 0 and formatMoney(totalPrice) or L.QC_VAL_NONE
                local valueTip
                if totalPrice > 0 then
                    valueTip = qty > 1
                        and L.QC_VAL_EACH:format(formatMoney(totalPrice), formatMoney(sellPrice))
                        or L.QC_VAL_SELL:format(formatMoney(totalPrice))
                else
                    valueTip = L.QC_VAL_NONE
                end
                local sources, shortSource = describeItemSources(id, v.related, v.rewardQuests)
                local quests, questSummary = describeQuests(v.related, v.rewardQuests, v.starts, startsID, level)
                out[#out + 1] = {
                    bag = bag, slot = slot, id = id, count = qty, link = link, icon = icon,
                    name = v.name, sure = v.sure, reason = v.reason, checked = v.sure,
                    sellPrice = sellPrice, totalPrice = totalPrice, valueText = valueText, valueTip = valueTip,
                    sources = sources, shortSource = shortSource,
                    quests = quests, questSummary = questSummary,
                }
            end
        end
    end
    table.sort(out, function(a, b)
        if a.sure ~= b.sure then return a.sure end
        return a.name < b.name
    end)
    return out
end
C.cleanupCandidates = cleanupCandidates

-- Monra Bag System asks isObsoleteQuestItem for every bag and bank slot it draws. What the quest log needs and
-- where each item first sits in the bags are read once per frame (GetTime changes every frame) and again after a
-- quest log or bag change, not once per call: { [itemID] = bag * 1000 + slot }.
local obsNeed, obsSlots, obsAt
function C.forgetObsoleteState()
    obsNeed, obsSlots, obsAt = nil, nil, nil
end

-- Would the clean-up window offer this item as safe to delete (a ticked row)? The bag slot's own quest info is used
-- when the item is in the bags; locked slots do not matter here.
function C.isObsoleteQuestItem(itemID)
    if type(itemID) ~= "number" or itemID <= 0 then return false end
    -- Only quest items can be judged obsolete (judgeQuestItem's first test): the rest needs no scan at all.
    if not (itemInfoInstant and select(6, itemInfoInstant(itemID)) == QUEST_CLASS) then return false end
    local now = GetTime()
    if obsAt ~= now or not obsNeed then
        obsNeed, obsSlots, obsAt = neededItems(), nil, now
    end
    if not obsSlots then
        obsSlots = {}
        for _, bag in ipairs(playerBags()) do
            for slot = 1, getNumSlots(bag) or 0 do
                local id = slotInfo(bag, slot)
                if id and not obsSlots[id] then obsSlots[id] = bag * 1000 + slot end
            end
        end
    end
    local startsID, active
    local pos = obsSlots[itemID]
    if pos then startsID, active = slotQuest(math.floor(pos / 1000), pos % 1000) end
    local v = judgeQuestItem(itemID, obsNeed, UnitLevel("player") or 1, startsID, active)
    return (v and v.sure) and true or false
end

local cleanRows, cleanList, questList = {}, {}, {}
-- The player's own ticks, by item / quest: a new scan (after each delete/abandon) keeps them.
local cleanTicks, questTicks = {}, {}
local cleanTab = "items"

-- Grey by the game's own trivial range (as auto accept counts it): quests of it are dropped by themselves, so never a
-- guess of our own (from level 45 on a quest 9 levels below can still be green).
local function isGrayQuest(qLevel, playerLevel)
    if type(qLevel) ~= "number" or qLevel <= 0 then return false end
    return playerLevel - qLevel > ns.QuestTrivialRange()
end

local function lowLevelQuestCandidates()
    local playerLevel = UnitLevel("player") or 1
    local bagItems = {}
    for _, bag in ipairs(playerBags()) do
        for slot = 1, getNumSlots(bag) or 0 do
            local id, count = slotInfo(bag, slot)
            if id then bagItems[#bagItems + 1] = { id = id, count = count or 1, name = itemLabel(id) } end
        end
    end
    local out = {}
    local n = C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetNumQuestLogEntries() or 0
    for i = 1, n do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID then
            local qID = info.questID
            local complete = (C_QuestLog.IsComplete and C_QuestLog.IsComplete(qID)) or info.isComplete
            local qLevel = info.level or field(QDB.Quest, qID, "questLevel") or 0
            if not complete and isGrayQuest(qLevel, playerLevel) then
                local title = info.title or field(QDB.Quest, qID, "name") or ("#" .. qID)
                local z = questZone(qID)
                local zName = z and areaName(z) or L.QC_QUEST_UNKNOWN
                local objs = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(qID) or {}
                local doneCount, totalCount = 0, #objs
                for _, o in ipairs(objs) do
                    if o.finished then doneCount = doneCount + 1 end
                end
                local progText = totalCount > 0 and L.QC_OBJ_PROG:format(doneCount, totalCount) or L.QC_OBJ_NONE
                local qBags, qBagCount = {}, 0
                for _, bi in ipairs(bagItems) do
                    if questUsesItem(qID, bi.id) then
                        qBagCount = qBagCount + 1
                        qBags[#qBags + 1] = bi.name .. (bi.count > 1 and (" x" .. bi.count) or "")
                    end
                end
                local special = (info.frequency and info.frequency > 0) or (info.suggestedGroup and info.suggestedGroup > 0)
                local sure = not special
                local reason = sure and L.QC_GRAY_SAFE or L.QC_KEEP_SPECIAL
                local diff = math.max(1, playerLevel - qLevel)
                out[#out + 1] = {
                    id = qID,
                    level = qLevel,
                    title = title,
                    zone = zName,
                    diff = diff,
                    progText = progText,
                    bagCount = qBagCount,
                    bagNames = qBags,
                    sure = sure,
                    checked = sure,
                    reason = reason,
                }
            end
        end
    end
    table.sort(out, function(a, b)
        if a.level ~= b.level then return a.level < b.level end
        return a.title < b.title
    end)
    return out
end
C.lowLevelQuestCandidates = lowLevelQuestCandidates

local function activeList()
    return cleanTab == "quests" and questList or cleanList
end

local function cleanChecked()
    local n = 0
    for _, r in ipairs(activeList()) do
        if r.checked then n = n + 1 end
    end
    return n
end

-- The next entry the action button takes: the first ticked one (highlighted in the list).
local function cleanNext()
    for _, r in ipairs(activeList()) do
        if r.checked then return r end
    end
end

local function abandonNext()
    if InCombatLockdown() then
        ns.say(L.QC_COMBAT)
        return
    end
    local r = cleanNext()
    if not r then return end
    C.abandonQuest(r.id)
    C_Timer.After(0.5, function() refreshCleanup() end)
end

-- The game deletes an item only inside the player's own click (a hardware event), one per click: not from a timer,
-- and not from a confirmation popup's button either. So each click on Delete destroys the next ticked item, the one
-- the button and the highlight name. Never in combat or over something already on the cursor.
local function deleteNext()
    if InCombatLockdown() then
        ns.say(L.QC_COMBAT)
        return
    end
    if GetCursorInfo() then return end
    local r = cleanNext()
    if not r then return end
    -- Still the same item in the same slot (the bags may have changed since the list was made) and still not protected/needed.
    local id, _, _, _, locked = slotInfo(r.bag, r.slot)
    if id == r.id and not locked and not isProtectedItem(id) and not neededItems()[id] then
        pickupItem(r.bag, r.slot)
        local kind, cursorID = GetCursorInfo()
        if kind == "item" and cursorID == r.id then
            DeleteCursorItem()
            ns.say(L.QC_DELETED:format(r.link or r.name))
        elseif CursorHasItem() then
            ClearCursor()
        end
    end
    -- Off the list at once, so the next click takes the next item; a scan follows once the bags update.
    for i, e in ipairs(cleanList) do
        if e == r then
            table.remove(cleanList, i)
            break
        end
    end
    refreshCleanup(true)
    C_Timer.After(0.5, function() refreshCleanup() end)
end

local CLEAN_ROW_H = 48

local function cleanRow(i)
    local r = cleanRows[i]
    if r then return r end
    r = CreateFrame("Button", nil, C.cleanFrame.content)
    r:SetSize(380, CLEAN_ROW_H)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * CLEAN_ROW_H)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r.hl = r:CreateTexture(nil, "HIGHLIGHT")
    r.hl:SetAllPoints()
    r.hl:SetColorTexture(1, 1, 1, 0.06)
    r.check = CreateFrame("CheckButton", nil, r, "UICheckButtonTemplate")
    r.check:SetSize(22, 22)
    r.check:SetPoint("LEFT", 2, 0)
    if ns.Theme and ns.Theme.SkinCheck then ns.Theme.SkinCheck(r.check) end
    r.check:SetScript("OnClick", function(self)
        if r.entry then
            r.entry.checked = self:GetChecked() and true or false
            if cleanTab == "quests" then
                questTicks[r.entry.id] = r.entry.checked
            else
                cleanTicks[r.entry.id] = r.entry.checked
            end
        end
        refreshCleanup(true)
    end)
    r.next = r:CreateTexture(nil, "BACKGROUND")
    r.next:SetAllPoints()
    r.next:SetColorTexture(1, 0.25, 0.2, 0.16)
    r.next:Hide()
    r.nextBar = r:CreateTexture(nil, "BORDER")
    r.nextBar:SetPoint("TOPLEFT", 0, 0)
    r.nextBar:SetPoint("BOTTOMLEFT", 0, 0)
    r.nextBar:SetWidth(2)
    r.nextBar:SetColorTexture(1, 0.35, 0.30, 0.90)
    r.nextBar:Hide()
    r.iconBrd = r:CreateTexture(nil, "BORDER")
    r.iconBrd:SetSize(26, 26)
    r.iconBrd:SetPoint("LEFT", r.check, "RIGHT", 4, 0)
    r.iconBrd:SetColorTexture(0, 0, 0, 0.75)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(24, 24)
    r.icon:SetPoint("CENTER", r.iconBrd, "CENTER")
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.value = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.value:SetPoint("TOPRIGHT", -6, -3)
    r.value:SetJustifyH("RIGHT")
    r.value:SetWordWrap(false)
    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.name:SetPoint("TOPLEFT", r.iconBrd, "TOPRIGHT", 7, 5)
    r.name:SetPoint("RIGHT", r.value, "LEFT", -6, 0)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)
    r.quest = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    r.quest:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2)
    r.quest:SetPoint("RIGHT", -6, 0)
    r.quest:SetJustifyH("LEFT")
    r.quest:SetWordWrap(false)
    r.reason = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    r.reason:SetPoint("TOPLEFT", r.quest, "BOTTOMLEFT", 0, -2)
    r.reason:SetPoint("RIGHT", -6, 0)
    r.reason:SetJustifyH("LEFT")
    r.reason:SetWordWrap(false)
    r:SetScript("OnClick", function(self, btn)
        if btn == "RightButton" and cleanTab == "quests" and self.entry then
            C.abandonQuest(self.entry.id)
            C_Timer.After(0.5, function() refreshCleanup() end)
            return
        end
        if not self.check then return end
        self.check:SetChecked(not self.check:GetChecked())
        local fn = self.check:GetScript("OnClick")
        if fn then fn(self.check) end
    end)
    r:SetScript("OnEnter", function(self)
        if not self.entry then return end
        local e = self.entry
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if cleanTab == "quests" then
            GameTooltip:SetText(("[%d] %s"):format(e.level, e.title), 0.7, 0.7, 0.7)
            GameTooltip:AddLine(L.QC_BELOW_LVL:format(e.diff) .. " - " .. e.zone, 0.9, 0.9, 0.9)
            GameTooltip:AddLine(e.progText, 0.9, 0.9, 0.9)
            if e.bagCount and e.bagCount > 0 then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine(L.QC_BAG_ITEMS:format(e.bagCount) .. ": " .. table.concat(e.bagNames, ", "), 1, 0.82, 0, true)
            end
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(e.reason, 0.85, 0.75, 0.45, true)
            GameTooltip:Show()
            return
        end
        GameTooltip:SetBagItem(e.bag, e.slot)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.QC_TIP_QUESTS, 1, 0.82, 0)
        if e.quests and #e.quests > 0 then
            for _, q in ipairs(e.quests) do
                local z = q.zone and (" (" .. q.zone .. ")") or ""
                GameTooltip:AddLine(("  %s (#%d) - %s%s"):format(q.name, q.id, q.tag, z), 0.9, 0.9, 0.9, true)
            end
        else
            GameTooltip:AddLine("  " .. L.QC_QUEST_UNKNOWN, 0.7, 0.7, 0.7)
        end
        GameTooltip:AddLine(L.QC_TIP_SOURCE, 1, 0.82, 0)
        if e.sources and #e.sources > 0 then
            for _, src in ipairs(e.sources) do
                GameTooltip:AddLine("  " .. src, 0.9, 0.9, 0.9, true)
            end
        else
            GameTooltip:AddLine("  " .. L.QC_SRC_UNKNOWN, 0.7, 0.7, 0.7)
        end
        GameTooltip:AddLine(L.QC_TIP_VALUE .. " " .. (e.valueTip or L.QC_VAL_NONE), 1, 0.82, 0)
        if e.reason and e.reason ~= "" then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(e.reason, 0.85, 0.75, 0.45, true)
        end
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", ns.HideTooltip)
    cleanRows[i] = r
    return r
end

-- keep: only repaint (a tick changed), do not scan the bags/log again.
function refreshCleanup(keep, autoPick)
    if not (C.cleanFrame and C.cleanFrame:IsShown()) then return end
    if not keep then
        cleanList = cleanupCandidates()
        for _, e in ipairs(cleanList) do
            if cleanTicks[e.id] ~= nil then e.checked = cleanTicks[e.id] end
        end
        questList = lowLevelQuestCandidates()
        for _, e in ipairs(questList) do
            if questTicks[e.id] ~= nil then e.checked = questTicks[e.id] end
        end
        if autoPick and #cleanList == 0 and #questList > 0 then
            cleanTab = "quests"
        end
    end
    local isQuests = (cleanTab == "quests")
    local list = activeList()
    local nextEntry = cleanNext()
    for i, e in ipairs(list) do
        local r = cleanRow(i)
        r.entry = e
        r.check:SetChecked(e.checked)
        if isQuests then
            r.icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
            r.name:SetText(("|cff9d9d9d[%d]|r %s"):format(e.level, e.title))
            r.value:SetText("|cff8f949e" .. e.zone .. "|r")
            local bagTag = (e.bagCount and e.bagCount > 0) and (" - |cffffd100" .. L.QC_BAG_ITEMS:format(e.bagCount) .. "|r") or ""
            r.quest:SetText(L.QC_BELOW_LVL:format(e.diff) .. " - " .. e.progText .. bagTag)
            r.reason:SetText(e.reason or "")
        else
            r.icon:SetTexture(e.icon or (getIcon and getIcon(e.id)) or 134400)
            r.name:SetText((e.link or e.name) .. (e.count > 1 and (" x" .. e.count) or ""))
            r.value:SetText((e.totalPrice and e.totalPrice > 0) and e.valueText or "|cff8f949e0c|r")
            r.quest:SetText(e.questSummary or L.QC_QUEST_UNKNOWN)
            r.reason:SetText((e.shortSource or L.QC_SRC_UNKNOWN) .. " - " .. (e.reason or ""))
        end
        local isNext = (e == nextEntry)
        r.next:SetShown(isNext)
        r.nextBar:SetShown(isNext)
        r:Show()
    end
    for i = #list + 1, #cleanRows do
        cleanRows[i]:Hide()
        cleanRows[i].entry = nil
    end
    C.cleanFrame.content:SetHeight(math.max(1, #list * CLEAN_ROW_H))
    C.cleanFrame.hint:SetText(isQuests and L.QC_QUEST_HINT or L.QC_HINT)
    C.cleanFrame.empty:SetText(isQuests and L.QC_QUEST_EMPTY or L.QC_EMPTY)
    C.cleanFrame.empty:SetShown(#list == 0)
    C.cleanFrame.tabItems:SetText(("%s (%d)"):format(L.QC_TAB_ITEMS, #cleanList))
    C.cleanFrame.tabQuests:SetText(("%s (%d)"):format(L.QC_TAB_QUESTS, #questList))
    C.cleanFrame.tabItems:SetEnabled(isQuests)
    C.cleanFrame.tabQuests:SetEnabled(not isQuests)
    local n = cleanChecked()
    C.cleanFrame.toggleAll:SetText((#list > 0 and n == #list) and L.QC_NONE or L.QC_ALL)
    C.cleanFrame.toggleAll:SetEnabled(#list > 0)
    C.cleanFrame.delete:SetText((isQuests and L.QC_ABANDON_NEXT or L.QC_DELETE_NEXT):format(n))
    C.cleanFrame.delete:SetEnabled(n > 0)
end
C.refreshCleanupIfOpen = function()
    if C.cleanFrame and C.cleanFrame:IsShown() then refreshCleanup() end
end

function openCleanup()
    if not C.cleanFrame then
        local f = CreateFrame("Frame", "QuestTrackerProCleanupFrame", UIParent, "BasicFrameTemplateWithInset")
        f:SetSize(430, 490)
        f:SetFrameStrata("HIGH")
        f:SetClampedToScreen(true)
        f:SetMovable(true)
        f:EnableMouse(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", function(self)
            self:StopMovingOrSizing()
            local point, _, relativePoint, x, y = self:GetPoint()
            if MonraScale then x, y = MonraScale.ToSaved(self, x, y) end
            settings().cleanPos = { point, relativePoint, x, y }
        end)
        local function place()
            local pos = settings().cleanPos
            f:ClearAllPoints()
            if not pos then return f:SetPoint("CENTER") end
            local x, y = pos[3], pos[4]
            if MonraScale then x, y = MonraScale.FromSaved(f, x, y) end
            f:SetPoint(pos[1], UIParent, pos[2], x, y)
        end
        place()
        if MonraScale then MonraScale.Register(f, { fit = true, place = place }) end
        tinsert(UISpecialFrames, "QuestTrackerProCleanupFrame")
        if ns.PadWindow then
            ns.PadWindow(f, { onTab = function()
                local tab = f.tabItems:IsEnabled() and f.tabItems or f.tabQuests
                tab:Click()
            end })
        end
        local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        title:SetPoint("TOP", 0, -5)
        title:SetText(L.QC_TITLE)
        f.tabItems = ns.MakeButton(f, L.QC_TAB_ITEMS, 130)
        f.tabItems:SetPoint("TOPLEFT", 14, -30)
        f.tabItems:SetScript("OnClick", function()
            cleanTab = "items"
            refreshCleanup()
        end)
        f.tabQuests = ns.MakeButton(f, L.QC_TAB_QUESTS, 130)
        f.tabQuests:SetPoint("LEFT", f.tabItems, "RIGHT", 6, 0)
        f.tabQuests:SetScript("OnClick", function()
            cleanTab = "quests"
            refreshCleanup()
        end)
        local hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        hint:SetPoint("TOPLEFT", 14, -58)
        hint:SetPoint("RIGHT", -14, 0)
        hint:SetJustifyH("LEFT")
        hint:SetText(L.QC_HINT)
        f.hint = hint
        local scrollFrame = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
        scrollFrame:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", -2, -10)
        scrollFrame:SetPoint("BOTTOMRIGHT", -32, 46)
        f.content = CreateFrame("Frame", nil, scrollFrame)
        f.content:SetSize(380, 1)
        scrollFrame:SetScrollChild(f.content)
        f.empty = f:CreateFontString(nil, "OVERLAY", "GameFontDisable")
        f.empty:SetPoint("CENTER", scrollFrame, "CENTER")
        f.empty:SetText(L.QC_EMPTY)
        f.delete = ns.MakeButton(f, "", 185)
        f.delete:SetPoint("BOTTOMRIGHT", -12, 12)
        f.delete:SetScript("OnClick", function()
            if cleanTab == "quests" then abandonNext() else deleteNext() end
        end)
        -- The button names the item/quest its next click acts on.
        f.delete:SetScript("OnEnter", function(self)
            local r = cleanNext()
            if not r then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            local tip = cleanTab == "quests"
                and L.QC_ABANDON_TIP:format(r.title)
                or L.QC_NEXT_TIP:format(r.link or r.name)
            GameTooltip:SetText(tip, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        f.delete:SetScript("OnLeave", ns.HideTooltip)
        local again = ns.MakeButton(f, L.QC_REFRESH, 84)
        again:SetPoint("BOTTOMLEFT", 12, 12)
        again:SetScript("OnClick", function() refreshCleanup() end)
        f.toggleAll = ns.MakeButton(f, L.QC_ALL, 64)
        f.toggleAll:SetPoint("LEFT", again, "RIGHT", 6, 0)
        f.toggleAll:SetScript("OnClick", function()
            local list = activeList()
            local target = (cleanChecked() < #list)
            local ticks = (cleanTab == "quests") and questTicks or cleanTicks
            for _, e in ipairs(list) do
                e.checked = target
                ticks[e.id] = target
            end
            refreshCleanup(true)
        end)
        f:SetScript("OnShow", function() refreshCleanup(false, true) end)
        f:Hide()
        if ns.Theme and ns.Theme.RegisterDialog then
            ns.Theme.RegisterDialog(f, {
                close = f.CloseButton,
                inset = f.Inset,
                scrollBars = { scrollFrame.ScrollBar },
                buttons = { f.tabItems, f.tabQuests, f.delete, again, f.toggleAll },
            })
        end
        C.cleanFrame = f
    end
    C.cleanFrame:Show()
end

end)() end -- clean-up
end -- (bags, bank and clean-up scope)

local function hintFor(sources, text)
    local lower = text:lower()
    for _, s in ipairs(sources) do
        if lower:find(s.key, 1, true) then return s.text, s end
    end
    return nil
end

-- Outside a dungeon (hints everywhere off): only the item objectives a dungeon boss has to drop.
function C.bossDropSources(questID)
    local out
    for _, s in ipairs(objectiveSources(questID) or C.none) do
        if s.boss then
            out = out or {}
            out[#out + 1] = s
        end
    end
    return out
end

local function difficultyRGB(level)
    if GetQuestDifficultyColor and level and level > 0 then
        local c = GetQuestDifficultyColor(level)
        if c then return c.r, c.g, c.b end
    end
    return 1, 0.82, 0
end

local function names(entity, ids)
    local out = {}
    for _, id in ipairs(ids or {}) do
        local n = field(entity, id, "name")
        if n then out[#out + 1] = n end
        if #out == 3 then break end
    end
    return table.concat(out, ", ")
end

-- For the Tracker/ files after this one.
S.bankNeeds, S.bankReminder, S.bankText, S.buyText, S.buysHere, S.difficultyRGB = bankNeeds, bankReminder, bankText, buyText, buysHere, difficultyRGB
S.hintFor, S.itemInfo, S.itemInfoInstant, S.itemLabel, S.names, S.objectiveDone = hintFor, itemInfo, itemInfoInstant, itemLabel, names, objectiveDone
S.openCleanup, S.pointTo, S.refreshCleanup, S.scanBank, S.shopReminders, S.turnInReminder = openCleanup, pointTo, refreshCleanup, scanBank, shopReminders, turnInReminder
