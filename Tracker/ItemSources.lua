-- Quest Tracker Pro, tracker: where quest items come from, their prices and the Tier 0.5 cost tooltip.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, areaName, buysHere, canon, done = S.QDB, S.areaName, S.buysHere, S.canon, S.done
local field, getCount, here, itemInfo, itemLabel, loadZones = S.field, S.getCount, S.here, S.itemInfo, S.itemLabel, S.loadZones
local objectiveDone, onQuest, settings, zone = S.objectiveDone, S.onQuest, S.settings, S.zone

-- Two-step quests: items the quest needs that the player has to get first (requiredSourceItems - the log never
-- counts them), then use: the Shrine Bauble of a lake container, a key a mob carries, a part a vendor sells. Only
-- items the database has a source for (an object, a mob, a vendor, or another item with one of those), and not the
-- one the quest itself hands over or an objective.
do
    local cache = {} -- questID -> { itemID, ... }
    local function some(id, key)
        local v = field(QDB.Item, id, key)
        return type(v) == "table" and #v > 0 and v or nil
    end
    local function direct(id)
        return some(id, "objectDrops") or some(id, "npcDrops") or some(id, "vendors")
    end

    -- Where a step's item is found: the item itself, or the one it comes out of (a bag, a bundle, a chest item).
    function C.stepSource(id)
        if direct(id) then return id end
        for _, box in ipairs(some(id, "itemDrops") or C.none) do
            if direct(box) then return box end
        end
        return nil
    end
    local function candidates(questID)
        local list = cache[questID]
        if list then return list end
        list = {}
        local skip = {}
        skip[field(QDB.Quest, questID, "sourceItemId") or 0] = true
        local o = field(QDB.Quest, questID, "objectives")
        for _, e in ipairs(type(o) == "table" and o[3] or {}) do skip[e[1]] = true end
        for _, id in ipairs(field(QDB.Quest, questID, "requiredSourceItems") or {}) do
            if not skip[id] and C.stepSource(id) then
                list[#list + 1] = id
            end
        end
        cache[questID] = list
        return list
    end

    -- Parts bound into an objective item: a finished chapter's pages are done, the other chapters' still wanted.
    local PART_OF = {}
    for i, chapter in ipairs({ 16642, 16643, 16644 }) do -- Shredder Operating Manual: four pages each
        for page = 16645 + (i - 1) * 4, 16648 + (i - 1) * 4 do PART_OF[page] = chapter end
    end
    local function bound(questID, id)
        local chapter = PART_OF[id]
        if not chapter then return false end
        local name = field(QDB.Item, chapter, "name")
        return name and objectiveDone(questID, name) and true or false
    end

    -- { { itemID, have } } for the quest in the log, or nil: no such step, the quest is complete, or it has moved
    -- on (an objective done: the item was used).
    function C.sourceSteps(questID)
        local ids = candidates(questID)
        if #ids == 0 then return nil end
        if C_QuestLog.IsComplete and C_QuestLog.IsComplete(questID) then return nil end
        if not PART_OF[ids[1]] and C.anyObjectiveDone(questID) then return nil end
        local out = {}
        local bank = C.bankCounts and C.bankCounts()
        for i, id in ipairs(ids) do
            out[i] = { itemID = id, have = (S.owned(id) or bound(questID, id)) and true or false,
                banked = type(bank) == "table" and (bank[id] or 0) > 0 or nil }
        end
        return out
    end

    -- The items still to get, as "id,id" ("" when none): what the map marks and routes depend on besides the log.
    function C.missingSteps(questID)
        local out
        for _, s in ipairs(C.sourceSteps(questID) or C.none) do
            if not (s.have or s.banked) then
                out = out or {}
                out[#out + 1] = s.itemID
            end
        end
        return out and table.concat(out, ",") or "", out
    end
end

-- The hint under a step's item: the objects (with their zone), else the mobs, else the vendors it comes from.
function C.stepText(itemID)
    local src = C.itemSources(itemID)
    local from = {}
    local function add(label)
        if label and #from < 3 and from[#from] ~= label then from[#from + 1] = label end
    end
    for _, o in ipairs(src and src.objects or C.none) do
        local spawns = field(QDB.Object, o.id, "spawns")
        local area = type(spawns) == "table" and next(spawns)
        local zoneName = area and next(spawns, area) == nil and areaName(area)
        add(zoneName and (o.name .. " (" .. zoneName .. ")") or o.name)
    end
    if #from > 0 then return L.QT_FROM_OBJECT:format(table.concat(from, ", ")) end
    for _, n in ipairs(src and src.npcs or C.none) do add(n.name) end
    if #from > 0 then return L.QT_DROP:format(table.concat(from, ", ")) end
    local vendors = field(QDB.Item, itemID, "vendors")
    for _, npc in ipairs(type(vendors) == "table" and vendors or C.none) do
        if C.friendlyNpc(npc) then add(field(QDB.Npc, npc, "name")) end
    end
    if #from > 0 then return L.QT_STEP_BUY:format(table.concat(from, ", ")) end
    return nil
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

-- The gold the Tier 0.5 chain still takes from this character (Tier05Cost.lua), or nil for a quest outside it.
-- Prices: a vendor's, else the Auction House's (ns.AuctionPrice); items already in the bags or bank cost nothing.
function C.t05Summary(questID)
    local m = ns.T05Cost
    if not (m and questID and m.isStep(questID)) then return nil end
    local _, class = UnitClass("player")
    return m.summary({
        faction = UnitFactionGroup("player"), class = class, done = done, onQuest = onQuest,
        count = function(id) return getCount(id, true) or 0 end,
        price = function(id) return C.buyPrice(id) or ns.AuctionPrice(id) end,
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
                local price = ns.AuctionPrice(id)
                out = out or {}
                out[#out + 1] = { itemID = id, text = price and L.QT_BUY_AH_PRICE:format(name, ns.FormatMoney(price))
                    or L.QT_BUY_AH:format(name) }
            end
        end
    end
    return out
end

-- Item objectives the database gives no drop, object or vendor for (crafted gear and potions, a manuscript page, a
-- reward of an earlier quest): the quest that hands the item out, else "made by a profession". Not what the
-- Auction House line (given in `auctions`) already covers.
-- { { itemID, text } } or nil.
function C.otherSpots(questID, buys, fetched, auctions)
    -- An objective made by using an item at a place (PlacesData: fill the phial at the flame) is not crafted.
    local places = (C.PLACES and C.PLACES[questID]) or (ns.PlacesData and ns.PlacesData[questID])
    for _, pl in pairs(places or C.none) do
        if pl[3] then return nil end
    end
    local o = field(QDB.Quest, questID, "objectives")
    local wanted = {}
    for _, e in ipairs(type(o) == "table" and o[3] or C.none) do wanted[#wanted + 1] = { e[1] } end
    -- Items the quest needs first (requiredSourceItems) that nothing is known to give.
    local given = field(QDB.Quest, questID, "sourceItemId")
    for _, id in ipairs(field(QDB.Quest, questID, "requiredSourceItems") or C.none) do
        if id ~= given then wanted[#wanted + 1] = { id } end
    end
    local out
    for _, e in ipairs(wanted) do
        local id = e[1]
        local covered = type(id) ~= "number"
        for _, list in ipairs({ buys or C.none, fetched or C.none, auctions or C.none }) do
            for _, b in ipairs(list) do
                if b.itemID == id then covered = true end
            end
        end
        if not covered and not C.stepSource(id) and not C.itemSpot(id) then
            local name = itemLabel(id)
            if not objectiveDone(questID, name) then
                local quests = {}
                for _, q in ipairs(field(QDB.Item, id, "questRewards") or C.none) do
                    local qn = q ~= questID and not (ns.HiddenQuests and ns.HiddenQuests[q]) and field(QDB.Quest, q, "name")
                    if qn and #quests < 2 then quests[#quests + 1] = qn end
                end
                local text
                if #quests > 0 then
                    text = L.QT_FROM_QUEST:format(name, table.concat(quests, ", "))
                elseif not C.auctionable(id) then
                    text = L.QT_CRAFTED:format(name)
                end
                if text then
                    out = out or {}
                    out[#out + 1] = { itemID = id, text = text }
                end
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
