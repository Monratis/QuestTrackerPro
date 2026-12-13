-- Quest Tracker Pro, tracker: Where objectives come from: drop sources, rates, places and hints.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, addNpc, areaByName, areaName, canon, field = S.QDB, S.addNpc, S.areaByName, S.areaName, S.canon, S.field
local here, loadZones, settings = S.here, S.loadZones, S.settings

---------------------------------------------------------------------------
-- Where objectives come from (shown in dungeons, optionally everywhere)
---------------------------------------------------------------------------

-- C.isBoss: defined with the journal (Tracker/Journal.lua)
local objectiveSources, objectiveRates
do
local npcAreaCache, sourceCache, sourceEmptyAt = {}, {}, {}
local rateCache, rateEmptyAt, RATE_RETRY = {}, {}, 30

function C.npcAreas(id)
    local set = npcAreaCache[id]
    if not set then
        set = {}
        addNpc(set, id)
        npcAreaCache[id] = set
    end
    return set
end

function C.dropRatesOn()
    return settings().dropRates ~= false
end

-- Up to three names, the ones in the current area first (inside a dungeon: its own mobs), bosses first, then the
-- best drop chance, each with its chance to drop the item.
local function dropNames(npcs, item)
    local inArea, other, seen = {}, {}, {}
    local rates = item and C.dropRatesOn()
    for i = 1, math.min(#npcs, 40) do
        local npc = npcs[i]
        local n = field(QDB.Npc, npc, "name")
        if n and not seen[n] then
            seen[n] = true
            local boss = C.isBoss(npc)
            local tags = {}
            if boss then tags[#tags + 1] = L.QT_BOSS end
            local raw = item and ns.DropRate(item, npc)
            local rate = rates and ns.FormatDropRate(raw)
            if rate then tags[#tags + 1] = rate end
            local entry = { name = #tags > 0 and (n .. " (" .. table.concat(tags, ", ") .. ")") or n, boss = boss,
                rate = raw or -1 }
            if here.area and C.npcAreas(npc)[here.area] then
                inArea[#inArea + 1] = entry
            else
                other[#other + 1] = entry
            end
        end
    end
    local list = #inArea > 0 and inArea or other
    table.sort(list, function(a, b)
        if a.boss ~= b.boss then return a.boss end
        if a.rate ~= b.rate then return a.rate > b.rate end -- the best chance first: where to farm
        return a.name < b.name
    end)
    local out = {}
    for i = 1, math.min(3, #list) do out[i] = list[i].name end
    if #out == 0 then return nil end
    local text = table.concat(out, ", ")
    if #list > 3 then text = text .. " +" .. (#list - 3) end
    return text
end

local function objectNames(objects)
    local out, seen = {}, {}
    for i = 1, math.min(#objects, 20) do
        local n = field(QDB.Object, objects[i], "name")
        if n and not seen[n] then
            seen[n] = true
            out[#out + 1] = n
            if #out == 3 then break end
        end
    end
    return #out > 0 and table.concat(out, ", ") or nil
end

-- { key = lowercased name found in the objective text, text = hint } per objective with a source worth naming.
function objectiveSources(questID)
    local key = questID .. ":" .. tostring(here.area) .. (C.dropRatesOn() and ":r" or "")
    local cached = sourceCache[key]
    if cached and (#cached > 0 or GetTime() - (sourceEmptyAt[key] or 0) < RATE_RETRY) then return cached end
    local list = {}
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) == "table" then
        for _, e in ipairs(o[3] or {}) do
            local name = field(QDB.Item, e[1], "name")
            if name then
                local parts = {}
                local drops = dropNames(field(QDB.Item, e[1], "npcDrops") or {}, e[1])
                if drops then parts[#parts + 1] = L.QT_DROP:format(drops) end
                local objects = objectNames(field(QDB.Item, e[1], "objectDrops") or {})
                if objects then parts[#parts + 1] = L.QT_FROM_OBJECT:format(objects) end
                -- A boss drop: in which dungeon (that is where the item has to drop).
                local bosses = C.itemBossSources(e[1])
                local inDungeon = bosses and bosses[1].dungeonName
                if inDungeon and bosses[1].dungeon ~= here.area then
                    parts[#parts + 1] = L.QT_SRC_IN_DUNGEON:format(inDungeon)
                elseif not bosses then
                    -- Trash of one dungeon (Blackrock Bracer: Upper Blackrock Spire): name it, wing included.
                    local wing = C.droppersWing(e[1])
                    if wing then parts[#parts + 1] = L.QT_SRC_IN_DUNGEON:format(wing) end
                end
                if #parts > 0 then
                    list[#list + 1] = { key = name:lower(), text = table.concat(parts, "; "), itemID = e[1],
                        boss = bosses and true or nil }
                end
            end
        end
        for _, e in ipairs(o[2] or {}) do
            local name = field(QDB.Object, e[1], "name")
            if name then list[#list + 1] = { key = name:lower(), text = L.QT_FROM_OBJECT:format(name) } end
        end
        for _, e in ipairs(o[1] or {}) do
            local name = field(QDB.Npc, e[1], "name")
            if name and C.isBoss(e[1]) then
                list[#list + 1] = { key = name:lower(), text = L.QT_BOSS_HINT }
            end
        end
    end
    sourceCache[key] = list
    sourceEmptyAt[key] = #list == 0 and GetTime() or nil
    return list
end

-- { key = lowercased item name, text = "34%" or "12-45%" } per item objective whose drop chance is known: the
-- mobs in the current area count when some drop it here, else all of them.
function objectiveRates(questID)
    if not C.dropRatesOn() then return nil end
    local key = questID .. ":" .. tostring(here.area)
    local cached = rateCache[key]
    -- (an empty result is asked again after a while: the drop tables may not have been ready yet)
    if cached and (#cached > 0 or GetTime() - (rateEmptyAt[key] or 0) < RATE_RETRY) then return cached end
    local list = {}
    local o = field(QDB.Quest, questID, "objectives")
    for _, e in ipairs(type(o) == "table" and o[3] or {}) do
        local name = field(QDB.Item, e[1], "name")
        local npcs = field(QDB.Item, e[1], "npcDrops")
        if name and type(npcs) == "table" then
            local lo, hi, loHere, hiHere
            for i = 1, math.min(#npcs, 40) do
                local r = ns.DropRate(e[1], npcs[i])
                if r then
                    lo, hi = math.min(lo or r, r), math.max(hi or r, r)
                    if here.area and C.npcAreas(npcs[i])[here.area] then
                        loHere, hiHere = math.min(loHere or r, r), math.max(hiHere or r, r)
                    end
                end
            end
            if loHere then lo, hi = loHere, hiHere end
            if lo then
                local a, b = ns.FormatDropRate(lo), ns.FormatDropRate(hi)
                list[#list + 1] = { key = name:lower(), text = a == b and a or (a:gsub("%%$", "") .. "-" .. b) }
            end
        end
    end
    rateCache[key] = list
    rateEmptyAt[key] = #list == 0 and GetTime() or nil
    return list
end

-- A mob worth an alert and a hint: a rare, or one with only a few spawn points (easy to miss).
-- An NPC friendly to the player's own faction (a quest giver, a guard): not something to kill. One friendly only
-- to the other faction is a fair target.
-- (both read static database fields: kept per NPC, the faction once known)
do
local friendlyCache, notableCache, myFactionKey = {}, {}, nil
function C.friendlyOnly(npc)
    if not npc then return false end
    local hit = friendlyCache[npc]
    if hit ~= nil then return hit end
    local f = field(QDB.Npc, npc, "friendlyToFaction")
    if f == "AH" then
        hit = true
    else
        if not myFactionKey then
            local faction = UnitFactionGroup("player")
            if faction == "Alliance" then myFactionKey = "A" elseif faction == "Horde" then myFactionKey = "H" end
        end
        hit = f ~= nil and f == (myFactionKey or (UnitFactionGroup("player") == "Alliance" and "A" or "H"))
    end
    friendlyCache[npc] = hit
    return hit
end

function C.isNotable(npc)
    if not npc then return false end
    local hit = notableCache[npc]
    if hit ~= nil then return hit end
    local rank = field(QDB.Npc, npc, "rank")
    if rank == 2 or rank == 4 then
        hit = true
    else
        local spawns = field(QDB.Npc, npc, "spawns")
        local n = 0
        if type(spawns) == "table" then
            for _, coords in pairs(spawns) do n = n + (type(coords) == "table" and #coords or 0) end
        end
        hit = n > 0 and n <= 3
    end
    notableCache[npc] = hit
    return hit
end
end

-- What the details window shows under "What to look for": the quest's monster and object objectives, the sole
-- sources (at most 3) of its item objectives, and the places of "go to" objectives (trigger / extra objectives).
-- { kind = "npc" / "obj" / "spot", ent, id, name, spawns (spots), keys (objective names), items, drops }. At most 4.
function C.npcScore(npc)
    local score = 0
    local spawns = field(QDB.Npc, npc, "spawns")
    if type(spawns) == "table" and next(spawns) ~= nil then score = score + 4 end
    local lo = field(QDB.Npc, npc, "minLevel")
    if type(lo) == "number" and lo > 0 and lo < 999 then score = score + 2 end
    local z = field(QDB.Npc, npc, "zoneID")
    if type(z) == "number" and z > 0 then score = score + 1 end
    return score
end
-- Dungeon trash the Dungeon Journal's wing list misses (Blackrock Spire: one instance, two wings on Forever).
local WING_FIX = {}
for _, id in ipairs({ 9096, 9817, 9818, 9819, 10316, 10317, 10318, 10319, 10429, 10509, 10742, 10899 }) do
    WING_FIX[id] = "Upper Blackrock Spire"
end
for _, id in ipairs({ 9043, 9044, 9045, 9097, 9098, 9257, 9258, 9259, 9260, 9261, 9262, 9263, 9264, 9583, 9596,
    9692, 9693, 9716, 9717, 9718, 9736 }) do
    WING_FIX[id] = "Lower Blackrock Spire"
end

-- The dungeon (its wing, when the Dungeon Journal or our list knows it) a mob is in; nil outside dungeons.
function C.npcWing(npc)
    if not npc then return nil end
    local fdj = _G.ForeverDungeonJournal_NS
    local trash = type(fdj) == "table" and fdj.RunLogWingTrash
    for wing, ids in pairs(type(trash) == "table" and trash or C.none) do
        if type(ids) == "table" and ids[npc] then return wing end
    end
    if WING_FIX[npc] then return WING_FIX[npc] end
    local area = C.npcDungeon(npc)
    return area and areaName(area) or nil
end

-- The one dungeon (wing) an item's best droppers are all in, or nil (open world, or spread over several).
function C.droppersWing(itemID)
    local npcs = field(QDB.Item, itemID, "npcDrops")
    if type(npcs) ~= "table" or #npcs == 0 then return nil end
    local best = #npcs > 3 and C.bestDroppers(itemID, npcs, 3) or npcs
    local wing
    for _, npc in ipairs(best) do
        local w = C.npcWing(npc)
        if not w or (wing and w ~= wing) then return nil end
        wing = w
    end
    return wing
end

-- Up to `max` of an item's droppers with the best known Forever drop chance, best first: hostile mobs with a place
-- on the map, one per name. Empty when no chance is known (then no pick would be better than a guess).
function C.bestDroppers(itemID, npcs, max)
    local ranked, seen = {}, {}
    for i = 1, math.min(#npcs, 80) do
        local npc = npcs[i]
        local r = ns.DropRate and ns.DropRate(itemID, npc)
        local n = r and field(QDB.Npc, npc, "name")
        local spawns = n and field(QDB.Npc, npc, "spawns")
        if n and not seen[n] and type(spawns) == "table" and next(spawns) and not C.friendlyOnly(npc) then
            seen[n] = true
            ranked[#ranked + 1] = { npc = npc, rate = r }
        end
    end
    table.sort(ranked, function(a, b)
        if a.rate ~= b.rate then return a.rate > b.rate end
        return a.npc < b.npc
    end)
    local out = {}
    for i = 1, math.min(max, #ranked) do out[i] = ranked[i].npc end
    return out
end

-- The vendor to buy from among an item's vendors: one of the player's side, in this zone first; nil if none.
function C.vendorFor(vendors)
    local first
    for i = 1, math.min(#vendors, 60) do
        local npc = vendors[i]
        local spawns = C.friendlyNpc and C.friendlyNpc(npc) and field(QDB.Npc, npc, "spawns")
        if type(spawns) == "table" and next(spawns) then
            if here.area then
                for area in pairs(spawns) do
                    if canon(area) == here.area then return npc end
                end
            end
            first = first or npc
        end
    end
    return first
end

local lookCache = {}
function C.lookTargets(questID)
    -- (an item still to get before the objective: looked for too, until the player has it)
    local missingKey, missing = "", nil
    if C.missingSteps then missingKey, missing = C.missingSteps(questID) end
    local ck = questID .. ":" .. missingKey
    local cached = lookCache[ck]
    if cached then return cached end
    local list, byKey = {}, {}
    local function add(kind, ent, id, key, isItem, drop, itemID)
        if not id then return end
        local name = field(ent, id, "name")
        if not name then return end
        local k = kind == "npc" and ("npc:" .. name:lower()) or (kind .. id)
        local t = byKey[k]
        if not t then
            if #list >= 4 then return end
            t = { kind = kind, ent = ent, id = id, name = name, keys = {}, items = {}, drops = {}, seenKeys = {} }
            byKey[k] = t
            list[#list + 1] = t
        elseif kind == "npc" and id ~= t.id then
            if C.npcScore(id) > C.npcScore(t.id) then
                t.id = id
                if drop and itemID and ns.DropRate and C.dropRatesOn() and not C.friendlyOnly(id) then
                    local r = ns.DropRate(itemID, id)
                    drop = r and ("%s (%s)"):format(key, ns.FormatDropRate(r)) or key
                end
            else
                return
            end
        end
        if key then
            if not t.seenKeys[key] then
                t.seenKeys[key] = true
                t.keys[#t.keys + 1] = key
                if isItem then t.items[#t.items + 1] = key end
                if drop then t.drops[#t.drops + 1] = drop end
            elseif kind == "npc" and drop then
                for idx, d in ipairs(t.drops) do
                    if d == key or d:sub(1, #key + 2) == key .. " (" then
                        t.drops[idx] = drop
                        break
                    end
                end
            end
        end
        return t
    end
    local function spot(name, spawns)
        if type(spawns) ~= "table" or not next(spawns) or #list >= 4 then return end
        list[#list + 1] = { kind = "spot", name = type(name) == "string" and name ~= "" and name or L.QT_D_SPOT_NAME,
            spawns = spawns, keys = {}, items = {}, drops = {} }
    end
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) == "table" then
        for _, e in ipairs(o[1] or {}) do add("npc", QDB.Npc, e[1], field(QDB.Npc, e[1], "name")) end
        for _, e in ipairs(o[2] or {}) do add("obj", QDB.Object, e[1], field(QDB.Object, e[1], "name")) end
        local items = {}
        for _, e in ipairs(o[3] or {}) do items[#items + 1] = e end
        for _, id in ipairs(missing or C.none) do items[#items + 1] = { C.stepSource(id) or id } end
        for _, e in ipairs(items) do
            local iname = field(QDB.Item, e[1], "name")
            local npcs = field(QDB.Item, e[1], "npcDrops")
            if iname and type(npcs) == "table" and #npcs > 0 and #npcs <= 3 then
                for _, npc in ipairs(npcs) do
                    local r = ns.DropRate and C.dropRatesOn() and not C.friendlyOnly(npc) and ns.DropRate(e[1], npc)
                    add("npc", QDB.Npc, npc, iname, true, r and ("%s (%s)"):format(iname, ns.FormatDropRate(r)) or iname, e[1])
                end
            elseif iname and type(npcs) == "table" and #npcs > 3 then
                -- Many droppers (Blackrock Bracer: ~35 mobs): the three with the best known Forever chance that
                -- have a place on the map, so the player knows where to farm. Without known chances: none.
                for _, npc in ipairs(C.bestDroppers(e[1], npcs, 3)) do
                    local r = C.dropRatesOn() and ns.DropRate(e[1], npc)
                    add("npc", QDB.Npc, npc, iname, true, r and ("%s (%s)"):format(iname, ns.FormatDropRate(r)) or iname, e[1])
                end
            end
            local objects = field(QDB.Item, e[1], "objectDrops")
            if iname and type(objects) == "table" and #objects > 0 and #objects <= 3 then
                for _, ob in ipairs(objects) do add("obj", QDB.Object, ob, iname, true, iname) end
            end
            -- Bought: the vendor of the player's side (in this zone first), with what it sells and the price.
            local vendors = iname and not (C.fromContainer and C.fromContainer(e[1])) and field(QDB.Item, e[1], "vendors")
            local vendor = type(vendors) == "table" and C.vendorFor(vendors)
            if vendor then
                local t = add("npc", QDB.Npc, vendor, iname, true, nil, e[1])
                if t then
                    t.vendor = true
                    t.sells = t.sells or {}
                    t.sells[#t.sells + 1] = e[1]
                end
            end
        end
    end
    local trigger = field(QDB.Quest, questID, "triggerEnd")
    if type(trigger) == "table" then spot(trigger[1], trigger[2]) end
    for _, e in ipairs(field(QDB.Quest, questID, "extraObjectives") or {}) do
        if type(e) == "table" then spot(e[3], e[1]) end
    end
    lookCache[ck] = list
    return list
end

-- Where the game itself marks a quest on the map (its own objective / turn-in marker): { map, x, y (percent) } or
-- nil. Preferred over anything guessed from the database, which is wrong for some quests (an NPC an item is handed
-- to, not killed). Tries the quest's next waypoint, then its marker on the player's map and the maps above it.
function C.blizzPoint(questID)
    if not (questID and C_QuestLog and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(questID)) then
        return nil
    end
    if C_QuestLog.GetNextWaypoint then
        local ok, map, x, y = pcall(C_QuestLog.GetNextWaypoint, questID)
        if ok and type(map) == "number" and type(x) == "number" and type(y) == "number" then
            return { map = map, x = x * 100, y = y * 100 }
        end
    end
    if C_QuestLog.GetQuestsOnMap and C_Map and C_Map.GetBestMapForUnit then
        local map = C_Map.GetBestMapForUnit("player")
        for _ = 1, 4 do
            if not map or map == 0 then break end
            local ok, list = pcall(C_QuestLog.GetQuestsOnMap, map)
            for _, q in ipairs(ok and type(list) == "table" and list or C.none) do
                if q.questID == questID and type(q.x) == "number" and type(q.y) == "number" then
                    return { map = map, x = q.x * 100, y = q.y * 100 }
                end
            end
            local info = C_Map.GetMapInfo and C_Map.GetMapInfo(map)
            map = info and info.parentMapID
        end
    end
    return nil
end

-- A place the objective text names ("... for Pixel in Splintertree Post"): a sub-zone has no coordinates of its own,
-- so the spot is where the quest's turn-in (or giver) stands inside that zone, preferring the NPC the text names.
-- Returns the text with the place in blue and { name, map, x, y (percent) }, or the text unchanged.
local PLACE_BLUE = "|cff4db8ff"
local placeCache = {}
function C.placeLink(questID, s)
    if type(s) ~= "string" or s == "" or not (C_Map and C_Map.GetAreaInfo) then return s end
    local key = questID .. ":" .. s
    local hit = placeCache[key]
    if hit == nil then
        hit = false
        loadZones()
        local words = {}
        for w in s:gmatch("%S+") do words[#words + 1] = w end
        local lower = s:lower()
        for n = math.min(4, #words), 1, -1 do
            for i = 1, #words - n + 1 do
                local name = table.concat(words, " ", i, i + n - 1):gsub("[%.,;:!%?%)%(\"]+$", ""):gsub("^[%(\"]+", "")
                if name:match("^%u") then
                    local area = areaByName(name)
                    local zoneArea = area and canon(area)
                    if area and zoneArea ~= area then
                        local best
                        for _, mode in ipairs({ "turnin", "giver" }) do
                            for _, g in ipairs(C.questGroups and C.questGroups(questID, mode) or C.none) do
                                for _, p in ipairs(g.pts) do
                                    if p.map and canon(p.area) == zoneArea then
                                        local named = g.label and lower:find(g.label:lower(), 1, true) and true or false
                                        if not best or (named and not best.named) then
                                            best = { name = name, map = p.map, x = p.x, y = p.y, named = named }
                                        end
                                    end
                                end
                            end
                        end
                        if best then hit = best break end
                    end
                end
            end
            if hit then break end
        end
        placeCache[key] = hit
    end
    if not hit then return s end
    local a, b = s:find(hit.name, 1, true)
    if not a then return s end
    local game = C.blizzPoint(questID)
    if game then hit.map, hit.x, hit.y = game.map, game.x, game.y end
    return s:sub(1, a - 1) .. PLACE_BLUE .. hit.name .. "|r" .. s:sub(b + 1), hit
end

-- Whether a target is still worth looking for: false once every objective it serves is finished (an objective
-- the log does not show - not taken yet, or a "go to" place - counts as open).
function C.lookOpen(questID, t)
    if #t.keys == 0 then return true end
    local objectives = C_QuestLog.GetQuestObjectives(questID) or C.none
    for _, key in ipairs(t.keys) do
        local lower, found = C.lower(key), false
        for _, obj in ipairs(objectives) do
            if obj.text and C.lower(obj.text):find(lower, 1, true) then
                found = true
                if not obj.finished then return true end
            end
        end
        if not found then return true end
    end
    return false
end

-- { key = lowercased item name, text } for the item objectives whose only source is a notable (rare) mob, so the
-- tracker can say who drops it even outside dungeons.
local hintCache = {}

-- Quest items a friendly NPC does not just hand over but trades for another item (the database has no such link).
-- Keyed by the lowercased item name: what the player must bring, and where to get it.
C.TRADES = {
    ["warsong saw blades"] = { bring = "Deadly Blunderbuss", how = "made by an engineer" },
}

function C.tradeText(itemName, npcName)
    local t = itemName and C.TRADES[itemName:lower()]
    if not t then return nil end
    return L.QT_HINT_TRADE:format(t.bring, t.how, npcName or "?")
end

function C.rareHints(questID)
    local cached = hintCache[questID]
    if cached then return cached end
    local list = {}
    for _, t in ipairs(C.lookTargets(questID)) do
        if t.kind == "npc" and #t.items > 0 and C.isNotable(t.id) and not t.vendor then
            local rank = field(QDB.Npc, t.id, "rank")
            local fmt = (rank == 2 or rank == 4) and L.QT_HINT_DROPPED_RARE or L.QT_HINT_DROPPED
            if C.friendlyOnly(t.id) then fmt = L.QT_HINT_GIVEN end
            for _, item in ipairs(t.items) do
                local text = C.friendlyOnly(t.id) and C.tradeText(item, t.name) or fmt:format(t.name)
                list[#list + 1] = { key = item:lower(), text = text }
            end
        end
    end
    hintCache[questID] = list
    return list
end
end -- objective sources

-- For the Tracker/ files after this one.
S.objectiveRates, S.objectiveSources = objectiveRates, objectiveSources
