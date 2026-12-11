-- Quest Tracker Pro, tracker: Bags and bank, shopping (items a vendor here sells for a quest) and the quest item clean-up.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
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

-- The same on a uiMap (x, y in percent).
-- C.waypointQuest: the quest a waypoint is set for (set by the caller around the call, C.forQuest): the arrow drops it
-- once that quest moves on (an objective finished, complete, gone) and goes back to the route.
-- objective: the log index of the one objective it is for (optional). An error in fn goes to the error handler
-- with its own stack (/qtp errors), and the context is put back as it was either way.
function C.forQuest(questID, fn, ...)
    local prevQ, prevO = C.waypointQuest, C.waypointObjective
    C.waypointQuest = questID
    local n, args = select("#", ...), { ... }
    xpcall(function() return fn(unpack(args, 1, n)) end, geterrorhandler())
    C.waypointQuest, C.waypointObjective = prevQ, prevO
end

function C.waypoint(mapID, x, y, title)
    if not (mapID and x and y and x >= 0 and y >= 0) then return end
    -- Our arrow along real paths (Arrow.lua), unless the player gave waypoints to TomTom ("Who does what"); TomTom
    -- too, unless they picked ours.
    local CF = ns.Conflicts
    local ours = ns.Arrow and not (CF and CF.Yields("waypointArrow")) and ns.Arrow.Set(mapID, x, y, title, C.waypointQuest,
        C.waypointQuest and C.waypointObjective)
    local tom = _G.TomTom
    if tom and tom.AddWaypoint and not (ours and CF and CF.Mine and CF.Mine("waypointArrow")) then
        tom:AddWaypoint(mapID, x / 100, y / 100, { title = title, from = L.QT_TITLE, crazy = true })
        -- Also the world map, on that zone, so the player sees where it is.
        if C_Map.OpenWorldMap and not InCombatLockdown() then pcall(C_Map.OpenWorldMap, mapID) end
        if C.mapBeacon then C.mapBeacon(mapID, x, y, title) end
        return
    end
    if C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates
        and (not C_Map.CanSetUserWaypointOnMap or C_Map.CanSetUserWaypointOnMap(mapID)) then
        C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x / 100, y / 100))
        if C_Map.OpenWorldMap and not InCombatLockdown() then pcall(C_Map.OpenWorldMap, mapID) end
        if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
        if C.mapBeacon then C.mapBeacon(mapID, x, y, title) end
        return
    end
    -- Neither TomTom nor the game's pin: open the map there and say the coordinates.
    if C_Map.OpenWorldMap and not InCombatLockdown() then pcall(C_Map.OpenWorldMap, mapID) end
    if C.mapBeacon then C.mapBeacon(mapID, x, y, title) end
    ns.say(L.QT_PIN_FALLBACK:format(title or "?", x, y))
end

-- Where a boss is: on the Dungeon Map when it knows the boss (a dungeon route), else a waypoint to the boss's spawn
-- in the open world. Used by the loot reminder (toast and chat link).
function C.showBoss(npcID, name)
    local ET = ns.EasyTank
    if ET and ET.ShowBoss and ET.ShowBoss(npcID, name) then return true end
    local spawns = npcID and field(QDB.Npc, npcID, "spawns")
    for area, coords in pairs(type(spawns) == "table" and spawns or {}) do
        local c = type(coords) == "table" and coords[1]
        if type(c) == "table" and type(c[1]) == "number" and c[1] >= 0 and type(c[2]) == "number" then
            pointTo(area, c[1], c[2], name)
            return true
        end
    end
    ns.say(L.QP_BOSS_UNKNOWN:format(name or "?"))
    return false
end
ns.QT_ShowBoss = function(npcID, name) return C.showBoss(npcID, name) end

-- The place C.waypoint was asked for is kept in memory (the "focus"): every time the world map shows, it draws a
-- gold beacon with the name there (pulsing for a few seconds after the map opens, then a steady dot), on Blizzard's
-- map and OpenMap's stitched one alike. The first time the map shows after the click it also zooms in on the place
-- (once: opening the map again later keeps the player's own view). Nothing waits on timers for the map: its own
-- OnShow and map changes draw it. The focus goes when the player gets there, after a while, or with a new click.
do
    local MEDIA = "Interface\\AddOns\\QuestTrackerPro\\Media\\"
    local PULSE = 8         -- seconds the rings pulse after the map opens
    local PERIOD = 1.3      -- seconds of one ring's growth
    local RINGS = 3
    local REACHED = 25      -- yards: this close, the place is reached and forgotten
    local KEEP = 15 * 60    -- seconds a focus is kept at most
    local GOLD = { 1, 0.82, 0.2 }
    local focus             -- { map, x, y (percent), title, at, zoom (still to do), u, v, where }
    local beacon, pulseFrom, hooked, ticker

    local function make(canvas)
        local f = CreateFrame("Frame", nil, canvas)
        f:SetSize(1, 1)
        if f.EnableMouse then f:EnableMouse(false) end
        f.rings = {}
        for i = 1, RINGS do
            local t = f:CreateTexture(nil, "OVERLAY")
            t:SetTexture(MEDIA .. "Area")
            t:SetPoint("CENTER")
            t:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 1)
            t:SetBlendMode("ADD")
            f.rings[i] = t
        end
        f.edge = f:CreateTexture(nil, "OVERLAY", nil, 1)
        f.edge:SetTexture(MEDIA .. "DotRing")
        f.edge:SetPoint("CENTER")
        f.edge:SetVertexColor(0, 0, 0, 0.9)
        f.dot = f:CreateTexture(nil, "OVERLAY", nil, 2)
        f.dot:SetTexture(MEDIA .. "Dot")
        f.dot:SetPoint("CENTER")
        f.dot:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 1)
        f.label = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        f.label:SetPoint("BOTTOM", f, "CENTER", 0, 14)
        f.label:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
        f.label:SetShadowColor(0, 0, 0, 1)
        f.label:SetShadowOffset(1, -1)
        return f
    end

    local function openMapStitched()
        local api = _G.OpenMapAPI
        if not (api and api.IsStitched) then return end
        local ok, on = pcall(api.IsStitched)
        if ok and on then return api end
    end

    -- Where the focus is on the map shown now (0..1 of its canvas), or nil. Kept per shown map (and stitched or
    -- not): a still map, or one only panned, costs no API call per frame.
    local function placeOnShown(map)
        local here = map:GetMapID()
        if not (focus and here) then return end
        local api = openMapStitched()
        local key = here .. (api and ":s" or "")
        local w = focus.where
        if w and w.key == key then return w.x, w.y end
        local fx, fy = focus.x / 100, focus.y / 100
        local px, py
        if api then
            if not focus.u and api.WorldFromMap then
                local ok, u, v = pcall(api.WorldFromMap, focus.map, fx, fy)
                if ok and u then focus.u, focus.v = u, v end
            end
            if focus.u and api.MapFromWorld then
                local ok, mx, my = pcall(api.MapFromWorld, here, focus.u, focus.v)
                if ok and mx then px, py = mx, my end
            end
        elseif here == focus.map then
            px, py = fx, fy
        elseif C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos and CreateVector2D then
            local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, focus.map, CreateVector2D(fx, fy))
            if ok and cont and world then
                local ok2, _, pos = pcall(C_Map.GetMapPosFromWorldPos, cont, world, here)
                if ok2 and pos then
                    local mx, my = pos:GetXY()
                    if mx >= 0 and mx <= 1 and my >= 0 and my <= 1 then px, py = mx, my end
                end
            end
        end
        -- (an answer of none is kept too: OpenMap not ready yet is asked again when the map shows next)
        focus.where = { key = key, x = px, y = py }
        return px, py
    end

    local function hideBeacon()
        if beacon then
            beacon:SetScript("OnUpdate", nil)
            beacon:Hide()
        end
    end

    local function clear()
        focus = nil
        hideBeacon()
        if ticker then
            ticker:Cancel()
            ticker = nil
        end
    end

    local function update(self)
        local map = _G.WorldMapFrame
        if not (focus and map and map:IsShown()) then return hideBeacon() end
        local canvas = map:GetCanvas()
        local w, h = canvas:GetWidth(), canvas:GetHeight()
        local cs = canvas:GetEffectiveScale()
        local nx, ny = placeOnShown(map)
        if not (nx and w > 0 and cs > 0) then
            self:SetAlpha(0)
            return
        end
        self:SetAlpha(1)
        -- (sized in UI units: the same on screen at any zoom)
        local ui = UIParent:GetEffectiveScale() / cs
        self:ClearAllPoints()
        self:SetPoint("CENTER", canvas, "TOPLEFT", nx * w, -ny * h)
        local t = GetTime() - (pulseFrom or 0)
        for i, r in ipairs(self.rings) do
            if t < PULSE then
                local p = ((t / PERIOD) + (i - 1) / RINGS) % 1
                local s = (14 + 70 * p) * ui
                r:SetSize(s, s)
                -- (the last second fades the rings out)
                r:SetAlpha((1 - p) * 0.9 * math.min(1, PULSE - t))
                r:Show()
            else
                r:Hide()
            end
        end
        local d = 14 * ui
        self.dot:SetSize(d, d)
        self.edge:SetSize(d + 3 * ui, d + 3 * ui)
        self.label:SetPoint("BOTTOM", self, "CENTER", 0, 12 * ui)
        -- (the font keeps its size on screen too)
        local fs = math.max(1, math.min(200, math.floor(15 * ui + 0.5)))
        if self.fontSize ~= fs then
            self.fontSize = fs
            local font, _, flags = GameFontNormalLarge:GetFont()
            self.label:SetFont(font, fs, (flags and flags ~= "") and flags or "OUTLINE")
        end
    end

    -- Zooms the map in on the focus: OpenMap's stitched map glides there (about a third of the zone across, never
    -- out from a closer view), Blizzard's own pans and zooms in.
    local function zoomIn(map)
        local fx, fy = focus.x / 100, focus.y / 100
        local api = openMapStitched()
        if api then
            if not (api.ShowWorld and api.WorldFromMap) then return end
            local ok1, u, v = pcall(api.WorldFromMap, focus.map, fx, fy)
            if not (ok1 and u) then return end
            local zoom
            local ok2, au, av = pcall(api.WorldFromMap, focus.map, 0, 0)
            local ok3, bu, bv = pcall(api.WorldFromMap, focus.map, 1, 1)
            if ok2 and ok3 and au and bu then
                local span = math.max(math.abs(bu - au), math.abs(bv - av))
                if span > 0 then zoom = 3 / span end
            end
            if api.GetView then
                local ok4, _, _, now = pcall(api.GetView)
                if ok4 and now and zoom and now > zoom then zoom = now end
            end
            pcall(api.ShowWorld, u, v, zoom)
            return
        end
        if map:GetMapID() ~= focus.map then return end
        if map.PanAndZoomTo then
            pcall(map.PanAndZoomTo, map, fx, fy)
        elseif map.ScrollContainer and map.ScrollContainer.SetPanTarget then
            local sc = map.ScrollContainer
            pcall(sc.SetPanTarget, sc, fx, fy)
            if sc.SetZoomTarget and sc.GetScaleForMaxZoom then
                local ok, z = pcall(sc.GetScaleForMaxZoom, sc)
                if ok and z then pcall(sc.SetZoomTarget, sc, z) end
            end
        end
    end

    -- Draws the focus on the map shown now. opened: the map has just come up (the rings pulse again).
    local function show(opened)
        local map = _G.WorldMapFrame
        if not (focus and map and map:IsShown()) then return end
        if GetTime() - focus.at > KEEP then return clear() end
        if not beacon then beacon = make(map:GetCanvas()) end
        local level = map:GetCanvas():GetFrameLevel() + 50
        local api = _G.OpenMapAPI
        if api and api.ArtTopLevel then
            local ok, top = pcall(api.ArtTopLevel)
            if ok and type(top) == "number" then level = math.max(level, top + 50) end
        end
        if not InCombatLockdown() then beacon:SetFrameLevel(math.min(level, 9000)) end
        beacon.label:SetText(focus.title or "")
        if opened or not pulseFrom then pulseFrom = GetTime() end
        if opened then focus.where = nil end
        beacon:Show()
        beacon:SetScript("OnUpdate", update)
        if focus.zoom then
            -- (the map's own move to the zone it opened on comes in the next moments: the zoom follows it, then
            -- it is done for this focus)
            local mine = focus
            zoomIn(map)
            C_Timer.After(0.3, function()
                if focus == mine and map:IsShown() then zoomIn(map) end
            end)
            C_Timer.After(0.8, function()
                if focus == mine and map:IsShown() then
                    zoomIn(map)
                    mine.zoom = false
                end
            end)
        end
    end

    -- Reached: the player stands by the place (world positions, yards).
    local function check()
        if not focus then return clear() end
        if GetTime() - focus.at > KEEP then return clear() end
        if not (C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition and C_Map.GetWorldPosFromMapPos
            and CreateVector2D) then return end
        if not focus.world then
            local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, focus.map,
                CreateVector2D(focus.x / 100, focus.y / 100))
            if not (ok and cont and world) then return end
            focus.cont, focus.world = cont, world
        end
        local pm = C_Map.GetBestMapForUnit("player")
        local pos = pm and C_Map.GetPlayerMapPosition(pm, "player")
        if not pos then return end
        local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, pm, pos)
        if not (ok and cont == focus.cont and world) then return end
        local ax, ay = world:GetXY()
        local bx, by = focus.world:GetXY()
        if (ax - bx) ^ 2 + (ay - by) ^ 2 <= REACHED * REACHED then clear() end
    end

    local function hook(map)
        if hooked then return end
        hooked = true
        map:HookScript("OnShow", function() show(true) end)
        map:HookScript("OnHide", hideBeacon)
        if map.OnMapChanged then hooksecurefunc(map, "OnMapChanged", function() show(false) end) end
    end

    function C.mapBeacon(mapID, x, y, title)
        local map = _G.WorldMapFrame
        if not (map and map.GetCanvas and mapID and x and y) then return end
        hook(map)
        focus = { map = mapID, x = x, y = y, title = title, at = GetTime(), zoom = true }
        pulseFrom = nil
        if not ticker and C_Timer.NewTicker then ticker = C_Timer.NewTicker(1, check) end
        -- (already open: drawn now; otherwise the map's OnShow does it)
        show(true)
    end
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

-- An NPC the player can deal with: not one friendly only to the other faction.
function C.friendlyNpc(npc)
    local f = field(QDB.Npc, npc, "friendlyToFaction")
    if type(f) ~= "string" or f == "" or f == "AH" then return true end
    return f == (UnitFactionGroup("player") == "Alliance" and "A" or "H")
end

-- Where to get an item objective that nothing else points at, cached per item and area: { spot = { name, area,
-- x, y }, pick = true for an object } or false. Bought: the nearest vendor of the player's side (here first, then
-- anywhere). Picked: an object standing in a few spots only (a plant in a town). Mob drops and objects spread
-- over a zone are what the map areas and objective waypoints show already.
C.itemSpots = {}
function C.itemSpot(itemID)
    local key = itemID .. ":" .. tostring(here.area)
    local s = C.itemSpots[key]
    if s ~= nil then return s end
    s = false
    local npcs = field(QDB.Item, itemID, "npcDrops")
    if not (type(npcs) == "table" and #npcs > 0) then
        local function best(ent, ids, limit, npc)
            local first, count = nil, 0
            for i = 1, math.min(#ids, limit) do
                local id = ids[i]
                local spawns = (not npc or C.friendlyNpc(id)) and field(ent, id, "spawns")
                if type(spawns) == "table" then
                    local name
                    for area, coords in pairs(spawns) do
                        local hereMatch = here.area and canon(area) == here.area
                        for _, c in ipairs(type(coords) == "table" and coords or C.none) do
                            if c[1] and c[2] and c[1] >= 0 then
                                count = count + 1
                                if (hereMatch and not (first and first.here)) or not first then
                                    name = name or field(ent, id, "name") or "?"
                                    local spot = { name = name, area = area, x = c[1], y = c[2], here = hereMatch or nil }
                                    first = spot
                                end
                            end
                        end
                    end
                end
            end
            return first, count
        end
        local objects = field(QDB.Item, itemID, "objectDrops")
        if type(objects) == "table" and #objects > 0 then
            local spot, count = best(QDB.Object, objects, 6)
            if spot and count <= 5 then s = { spot = spot, pick = true } end
        else
            local vendors = not C.fromContainer(itemID) and field(QDB.Item, itemID, "vendors")
            local spot = type(vendors) == "table" and best(QDB.Npc, vendors, 60, true)
            if spot then s = { spot = spot } end
        end
    end
    C.itemSpots[key] = s
    return s
end

-- The item objectives of a quest still to get that way, besides what buysHere lists already:
-- { { itemID, name, vendor = spot, pick } } or nil.
function C.fetchSpots(questID, buys)
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) ~= "table" then return nil end
    local out
    for _, e in ipairs(o[3] or {}) do
        local id = e[1]
        local covered = false
        for _, b in ipairs(buys or C.none) do
            if b.itemID == id then
                covered = true
                break
            end
        end
        local s = not covered and type(id) == "number" and C.itemSpot(id)
        if s then
            local name = itemLabel(id)
            if not objectiveDone(questID, name) then
                out = out or {}
                out[#out + 1] = { itemID = id, name = name, vendor = s.spot, pick = s.pick }
            end
        end
    end
    return out
end

-- Items the Auction House can sell: not bound when picked up, not quest-bound (bind 0 none, 2 on equip, 3 on use).
-- nil while the client has not loaded the item yet (asked for; GET_ITEM_INFO_RECEIVED renders again).
do
    local ahCache, ahWaiting = {}, {}
    function C.auctionable(itemID)
        local v = ahCache[itemID]
        if v ~= nil then return v end
        if not itemInfo then return false end
        local name, _, _, _, _, _, _, _, _, _, _, _, _, bind = itemInfo(itemID)
        if not name then
            ahWaiting[itemID] = true
            if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
            return nil
        end
        v = bind == 0 or bind == 2 or bind == 3
        ahCache[itemID] = v
        return v
    end
    function C.auctionArrived(itemID)
        if itemID and ahWaiting[itemID] then
            ahWaiting[itemID] = nil
            return true
        end
        return false
    end
end

-- Vendor prices on WoW Forever (Wowhead Forever "buyprice", before reputation discounts), in copper: itemID -> price.
C.KNOWN_PRICES = {
    [12810] = 2000,    -- Enchanted Leather (Lhara, Darkmoon Faire): 20 silver
    [21939] = 400000,  -- Fel Elemental Rod (Vi'el, Winterspring): 40 gold
    [22014] = 1333333, -- Hallowed Brazier (Argent Dawn quartermasters, Honored): 133g 33s 33c
}

-- What a vendor asks for one of the item, in copper: the price this character saw at a vendor, else a known Forever
-- price, or nil. Never a guess.
function C.buyPrice(itemID)
    local seen = settings().vendorPrices
    seen = type(seen) == "table" and seen[itemID]
    if type(seen) == "number" and seen > 0 then return seen end
    return C.KNOWN_PRICES[itemID]
end

-- " - 40g" when the price is known, else "".
function C.buyPriceText(itemID)
    local price = C.buyPrice(itemID)
    return price and (" - " .. ns.FormatMoney(price)) or ""
end

-- The Auction House price of an item from Auctionator, in copper, or nil.
function C.auctionPrice(itemID)
    local api = _G.Auctionator and _G.Auctionator.API and _G.Auctionator.API.v1
    if not (api and api.GetAuctionPriceByItemID) then return nil end
    local ok, price = pcall(api.GetAuctionPriceByItemID, "QuestTrackerPro", itemID)
    return ok and type(price) == "number" and price > 0 and price or nil
end

-- The gold the Tier 0.5 chain still takes from this character (Tier05Cost.lua), or nil for a quest outside it.
-- Prices: a vendor's, else the Auction House's (Auctionator); items already in the bags or bank cost nothing.
function C.t05Summary(questID)
    local m = ns.T05Cost
    if not (m and questID and m.isStep(questID)) then return nil end
    local _, class = UnitClass("player")
    return m.summary({
        faction = UnitFactionGroup("player"), class = class, done = done, onQuest = onQuest,
        count = function(id) return getCount(id, true) or 0 end,
        price = function(id) return C.buyPrice(id) or C.auctionPrice(id) end,
        itemName = function(id, fallback)
            return (itemInfo and itemInfo(id)) or field(QDB.Item, id, "name") or fallback
        end,
    })
end

-- The tooltip of the Tier 0.5 cost tag: per gear upgrade, what is still to pay and buy.
function C.t05Tooltip(tip, s)
    tip:AddLine(L.QT_T05_COST_TITLE, 1, 0.82, 0)
    for _, g in ipairs(s.groups) do
        tip:AddLine(" ")
        local pieces = table.concat(g.pieces or {}, ", ")
        if g.done then
            tip:AddDoubleLine(pieces, L.QT_T05_COST_DONE, 0.6, 0.6, 0.6, C.done[1], C.done[2], C.done[3])
        else
            tip:AddDoubleLine(pieces, #g.lines > 0 and (ns.FormatMoney(g.cost) .. (g.unknown and " +" or ""))
                or L.QT_T05_COST_FREE, 1, 1, 1, 1, 1, 1)
            for _, line in ipairs(g.lines) do
                local left = line.kind == "money" and L.QT_T05_COST_FEE
                    or (line.count > 1 and ("%s x%d"):format(line.name, line.count) or line.name)
                tip:AddDoubleLine("   " .. left, line.cost and ns.FormatMoney(line.cost) or L.QT_T05_COST_NO_PRICE,
                    0.8, 0.8, 0.8, 0.9, 0.9, 0.9)
            end
        end
    end
    if s.unknown then
        tip:AddLine(" ")
        tip:AddLine(L.QT_T05_COST_UNKNOWN, 0.6, 0.6, 0.6, true)
    end
end

-- The cost tag of the quest details window: shown for a Tier 0.5 step in the log while gold is still to spend.
function C.setT05CostPill(p, questID)
    if not p then return end
    local s = questID and C.t05Summary(questID)
    p.summary = s
    if not s or (s.total <= 0 and not s.unknown) then
        p:Hide()
        return
    end
    local col = C.shop
    p.label:SetFontObject(C.dfont.small)
    p.label:SetText(L.QT_T05_COST_LEFT:format(ns.FormatMoney(s.total) .. (s.unknown and " +" or "")))
    p.label:SetTextColor(col[1], col[2], col[3])
    p:SetSize(math.max(34, math.ceil(p.label:GetStringWidth() or 40)) + 16, 20)
    if p.SetBackdrop then
        p:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
        p:SetBackdropColor(col[1], col[2], col[3], 0.14)
        p:SetBackdropBorderColor(col[1], col[2], col[3], 0.45)
    end
    p:Show()
end

-- Item objectives still to get that the Auction House sells and no vendor does (a vendor line says it already):
-- { { itemID, text } } or nil.
function C.auctionSpots(questID, buys, fetched)
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) ~= "table" then return nil end
    local out
    for _, e in ipairs(o[3] or {}) do
        local id = e[1]
        local covered = type(id) ~= "number"
        for _, list in ipairs({ buys or C.none, fetched or C.none }) do
            for _, b in ipairs(list) do
                if b.itemID == id and not b.pick then covered = true end
            end
        end
        if not covered and C.auctionable(id) then
            local name = itemLabel(id)
            if not objectiveDone(questID, name) then
                local price = C.auctionPrice(id)
                out = out or {}
                out[#out + 1] = { itemID = id, text = price and L.QT_BUY_AH_PRICE:format(name, ns.FormatMoney(price))
                    or L.QT_BUY_AH:format(name) }
            end
        end
    end
    return out
end

-- Moves a window that would cover another addon's open window (Who Won That's Loot Book) beside it: on the side
-- with more room. Only for this opening; a position the player dragged it to stays saved.
function C.besideOtherWindow(win, other)
    if not (win and other and other.IsShown and other:IsShown() and other.GetLeft) then return end
    local ws, os = win:GetEffectiveScale(), other:GetEffectiveScale()
    local wl, wr = win:GetLeft(), win:GetRight()
    local wb, wt = win:GetBottom(), win:GetTop()
    local ol, orr, ob, ot = other:GetLeft(), other:GetRight(), other:GetBottom(), other:GetTop()
    if not (wl and wr and wb and wt and ol and orr and ob and ot) then return end
    wl, wr, wb, wt = wl * ws, wr * ws, wb * ws, wt * ws
    ol, orr, ob, ot = ol * os, orr * os, ob * os, ot * os
    if wr <= ol or wl >= orr or wt <= ob or wb >= ot then return end
    local screenW = UIParent:GetWidth() * UIParent:GetEffectiveScale()
    win:ClearAllPoints()
    if screenW - orr >= ol then
        win:SetPoint("TOPLEFT", other, "TOPRIGHT", 8, 0)
    else
        win:SetPoint("TOPRIGHT", other, "TOPLEFT", -8, 0)
    end
end

-- The dungeon (its area ID) an NPC lives in, or nil.
function C.npcDungeon(npc)
    loadZones()
    local z = field(QDB.Npc, npc, "zoneID")
    local area = type(z) == "number" and z > 0 and canon(z) or nil
    if area and zone.dungeons[area] then return area end
    local spawns = field(QDB.Npc, npc, "spawns")
    for a in pairs(type(spawns) == "table" and spawns or C.none) do
        local c = canon(a)
        if zone.dungeons[c] then return c end
    end
    return nil
end

-- Where a quest item comes from: { npcs = { { id, name, rate, boss, dungeon, dungeonName } }, objects = { { id,
-- name } } }, bosses first, then the best drop chance. Cached per item (the drop rate option is read each time).
local SOURCE_SCAN, SOURCE_KEEP = 40, 8
local itemSourceCache = {}
function C.itemSources(itemID)
    if type(itemID) ~= "number" then return nil end
    local s = itemSourceCache[itemID]
    if not s then
        s = { npcs = {}, objects = {} }
        local npcs = field(QDB.Item, itemID, "npcDrops")
        local seenNpc = {}
        for i = 1, math.min(type(npcs) == "table" and #npcs or 0, SOURCE_SCAN) do
            local npc = npcs[i]
            local name = field(QDB.Npc, npc, "name")
            if name and not C.friendlyOnly(npc) then
                local key = name:lower()
                local idx = seenNpc[key]
                if not idx or C.npcScore(npc) > C.npcScore(s.npcs[idx].id) then
                    local dungeon = C.npcDungeon(npc)
                    local entry = { id = npc, name = name, boss = C.isBoss(npc) or nil, dungeon = dungeon,
                        dungeonName = dungeon and areaName(dungeon) or nil }
                    if idx then
                        s.npcs[idx] = entry
                    else
                        s.npcs[#s.npcs + 1] = entry
                        seenNpc[key] = #s.npcs
                    end
                end
            end
        end
        local objects = field(QDB.Item, itemID, "objectDrops")
        for i = 1, math.min(type(objects) == "table" and #objects or 0, SOURCE_KEEP) do
            local name = field(QDB.Object, objects[i], "name")
            if name then s.objects[#s.objects + 1] = { id = objects[i], name = name } end
        end
        itemSourceCache[itemID] = s
    end
    local rates = C.dropRatesOn() and ns.DropRate
    for _, n in ipairs(s.npcs) do n.rate = rates and ns.DropRate(itemID, n.id) or nil end
    table.sort(s.npcs, function(a, b)
        if (a.boss or false) ~= (b.boss or false) then return a.boss == true end
        if (a.rate or 0) ~= (b.rate or 0) then return (a.rate or 0) > (b.rate or 0) end
        return a.name < b.name
    end)
    return s
end

-- The bosses (with their dungeon) among an item's sources: the ones the Who Won That Loot Book can open.
function C.itemBossSources(itemID)
    local out
    for _, n in ipairs((C.itemSources(itemID) or C.none).npcs or C.none) do
        if n.boss and n.dungeon then
            out = out or {}
            out[#out + 1] = n
        end
    end
    return out
end

-- Whether Who Won That is there to open its Loot Book.
function C.wwtCanOpen()
    local wwt = _G.WhoWonThatAPI
    return settings().wwtIntegration ~= false and type(wwt) == "table"
        and (type(wwt.OpenBoss) == "function" or type(wwt.OpenDungeon) == "function")
end

-- Who Won That's Loot Book on the page of a boss (or its dungeon, for an older WWT). True when it was asked.
function C.openBossInWWT(src)
    local wwt = _G.WhoWonThatAPI
    if not (src and src.dungeonName and type(wwt) == "table") or settings().wwtIntegration == false then return false end
    if type(wwt.OpenBoss) == "function" then
        return (pcall(wwt.OpenBoss, src.dungeonName, src.name, src.id))
    elseif type(wwt.OpenDungeon) == "function" then
        return (pcall(wwt.OpenDungeon, src.dungeonName))
    end
    return false
end

-- A waypoint to where an item drops: the given source, else the nearest one (a dungeon: its entrance).
function C.goItemSource(itemID, npcID)
    local label = itemLabel(itemID)
    if npcID then return C.goEntity(QDB.Npc, npcID, label) end
    local s = C.itemSources(itemID)
    local n = s and s.npcs[1]
    -- One in the player's area first (the boss of this dungeon, the mobs around).
    for _, c in ipairs(s and s.npcs or C.none) do
        if c.dungeon == here.area or (here.area and C.npcAreas(c.id)[here.area]) then
            n = c
            break
        end
    end
    if n then return C.goEntity(QDB.Npc, n.id, label) end
    local o = s and s.objects[1]
    if o then return C.goEntity(QDB.Object, o.id, label) end
    ns.say(L.QT_GO_NONE)
end

-- The tooltip of a "drops from" line: the item, then each source with where it is and its chance.
function C.addItemSourceTooltip(tip, itemID)
    local s = C.itemSources(itemID)
    if not s then return end
    local shown = 0
    if #s.npcs > 0 then
        tip:AddLine(" ")
        tip:AddLine(L.QT_SRC_DROPS, C.info[1], C.info[2], C.info[3])
        for _, n in ipairs(s.npcs) do
            if shown >= SOURCE_KEEP then break end
            shown = shown + 1
            local where = n.dungeonName or (function()
                local z = field(QDB.Npc, n.id, "zoneID")
                return type(z) == "number" and z > 0 and areaName(canon(z)) or nil
            end)()
            local left = (n.boss and ("|cffff8040" .. L.QT_SRC_BOSS .. "|r ") or "") .. n.name
                .. (where and ("  |cff8f949e" .. where .. "|r") or "")
            local right = n.rate and ns.FormatDropRate(n.rate) or ""
            tip:AddDoubleLine(left, right, 1, 1, 1, 0.9, 0.9, 0.9)
        end
        if #s.npcs > shown then tip:AddLine(("+%d"):format(#s.npcs - shown), 0.6, 0.6, 0.6) end
    end
    if #s.objects > 0 then
        tip:AddLine(" ")
        local names = {}
        for i = 1, math.min(#s.objects, 4) do names[i] = s.objects[i].name end
        tip:AddLine(L.QT_FROM_OBJECT:format(table.concat(names, ", ")), C.info[1], C.info[2], C.info[3], true)
    end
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

    -- How many more of the item the quest needs: an item objective by its log progress, any other item 1 if not
    -- in the bags. An objective the log does not name (not loaded yet) needs nothing: never buy on a guess.
    local function missing(questID, c)
        local name = itemLabel(c.id)
        if c.objective then
            local lower = C.lower(name)
            for _, obj in ipairs(C_QuestLog.GetQuestObjectives(questID) or C.none) do
                if obj.text and C.lower(obj.text):find(lower, 1, true) then
                    if obj.finished then return 0 end
                    return math.max(0, (obj.numRequired or 1) - (obj.numFulfilled or 0))
                end
            end
            return 0
        end
        return owned(c.id) and 0 or 1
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
                    if price > 0 then list[#list + 1] = { bag = bag, slot = slot, value = price * (count or 1) } end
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
            local quality, _, locked = slotData(s.bag, s.slot)
            if quality == 0 and not locked then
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
    ev:SetScript("OnEvent", function(_, event)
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
    end)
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
    local free, total = C.freeBagSlots()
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
    if type(equipLoc) == "string" and equipLoc ~= "" then return true end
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
    local hasOnUse = (GetItemSpell and GetItemSpell(id) ~= nil) or false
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

local function isGrayQuest(qLevel, playerLevel)
    if type(qLevel) ~= "number" or qLevel <= 0 then return false end
    if GetQuestDifficultyColor then
        local c = GetQuestDifficultyColor(qLevel)
        if c then
            if c.font == "QuestDifficulty_Trivial" then return true end
            if c.r and c.g and c.b and c.r <= 0.55 and c.g <= 0.55 and c.b <= 0.55 and math.abs(c.r - c.g) < 0.05 then
                return true
            end
        end
    end
    return (playerLevel - qLevel) >= 9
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
            settings().cleanPos = { point, relativePoint, x, y }
        end)
        local pos = settings().cleanPos
        if pos then f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else f:SetPoint("CENTER") end
        tinsert(UISpecialFrames, "QuestTrackerProCleanupFrame")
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
