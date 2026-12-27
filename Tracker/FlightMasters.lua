-- Quest Tracker Pro, tracker: new flight master reminder.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
--
-- Near a flight master of the player's side whose flight path the character does not know yet, a toast says so
-- (once per flight master a session), so the flight path is not walked past.
--
-- Flight masters: QuestieDB's NPCs with the flight master flag, found once (spread over frames, out of combat)
-- and kept by zone. Known: a flight point the character knew when it last opened the flight map (all of them are
-- saved then, with their places), a flight master it opened the flight map at, or the game's own flight point of
-- the zone map near the NPC (C_TaxiMap.GetTaxiNodesForMap, the nearest of the player's side) not marked undiscovered.
-- With none of these near, it is new (until the flight map is opened once: then every known one is saved).
-- Cost: one look every TICK seconds at the few flight masters of the zone the player is in.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, canon, dbError, field, here, loadZones = S.QDB, S.canon, S.dbError, S.field, S.here, S.loadZones
local npcIdOf, playerPos, settings, toast, toWorld, zone = S.npcIdOf, S.playerPos, S.settings, S.toast, S.toWorld, S.zone

local TICK = 2           -- seconds between looks
local NEAR = 200         -- yards: a flight master this close is "here"
local NODE_NEAR = 120    -- yards: a flight point this close to the NPC is the NPC's
local SCAN = 800         -- NPCs looked at a frame while finding the flight masters
local NODES_V = 2        -- the saved flight points' format
local NODES_TTL = 10     -- seconds to cache C_TaxiMap.GetTaxiNodesForMap results

local byArea             -- canon area -> { { npc, name, area, x, y, cont, wx, wy } }, once found
local byNpc              -- npc -> fm entry, once found
local scanning = false
local told = {}          -- npc -> true: said this session
local nodesCache, nodesCacheAt = nil, 0
local savedRef, savedIDs, savedConts = nil, {}, {}

local function refreshSaved()
    local d = rawget(_G, "QuestTrackerProDB")
    local saved = type(d) == "table" and d.flightNodes or nil
    if saved == savedRef then return saved end
    savedRef, savedIDs, savedConts = saved, {}, {}
    if type(saved) == "table" then
        for _, n in ipairs(saved) do
            if n.nodeID then savedIDs[n.nodeID] = true end
            if n.cont ~= nil and not n.seeded then savedConts[n.cont] = true end
        end
    end
    return saved
end

local function hasSavedForCont(cont)
    refreshSaved()
    return cont ~= nil and savedConts[cont] == true
end

local function getNodesCache()
    local now = GetTime and GetTime() or 0
    if not nodesCache or now - nodesCacheAt >= NODES_TTL or now < nodesCacheAt then
        nodesCache, nodesCacheAt = {}, now
    end
    return nodesCache
end

local function known()
    local d = rawget(_G, "QuestTrackerProDB")
    if type(d) ~= "table" then return nil end
    d.flightKnown = type(d.flightKnown) == "table" and d.flightKnown or {}
    return d.flightKnown
end

-- The known flight points' places: { { cont, wx, wy } }, saved at the flight map.
local function knownNodes()
    local d = rawget(_G, "QuestTrackerProDB")
    if type(d) ~= "table" then return nil end
    d.flightNodes = type(d.flightNodes) == "table" and d.flightNodes or {}
    return d.flightNodes
end

local function xyOf(p)
    if not p then return nil end
    if p.GetXY then return p:GetXY() end
    return p.x, p.y
end

local placeOf

-- The flight masters whose map was opened (flightKnown) are flight paths for sure: added to the saved list, so the
-- way can fly from them before the flight map is opened again. Marked seeded: they are not the whole list of a
-- continent.
local function seedKnown()
    local k, list = known(), knownNodes()
    if not (k and list and byNpc) then return end
    local fresh, added = {}, false
    for i, n in ipairs(list) do fresh[i] = n end
    for npc in pairs(k) do
        local fm = byNpc[npc]
        if fm and placeOf(fm) then
            local have = false
            for _, n in ipairs(fresh) do
                if n.cont == fm.cont and n.wx and (n.wx - fm.wx) ^ 2 + (n.wy - fm.wy) ^ 2 < NODE_NEAR * NODE_NEAR then
                    have = true
                    break
                end
            end
            if not have then
                fresh[#fresh + 1], added = { cont = fm.cont, wx = fm.wx, wy = fm.wy, seeded = true }, true
            end
        end
    end
    -- (a new table: Flight.lua reads the list again only then)
    if added then QuestTrackerProDB.flightNodes = fresh end
end

-- Every flight master of QuestieDB, by zone (over frames: thousands of NPCs).
local function scan()
    if scanning or byArea then return end
    local flag = QDB and QDB.Enum and QDB.Enum.npcFlags and QDB.Enum.npcFlags.FLIGHT_MASTER
    local all = flag and QDB.Npc and QDB.Npc.GetAllIds and select(2, pcall(QDB.Npc.GetAllIds))
    if type(all) ~= "table" then
        byArea = {}
        return
    end
    -- (a set instead of a list: its keys are the ids)
    local ids = all
    if #all == 0 and next(all) then
        ids = {}
        for id in pairs(all) do ids[#ids + 1] = id end
    end
    scanning = true
    local found, i = {}, 1
    local function step()
        if InCombatLockdown() then
            C_Timer.After(1, step)
            return
        end
        local last = math.min(#ids, i + SCAN - 1)
        for k = i, last do
            local id = ids[k]
            local f = field(QDB.Npc, id, "npcFlags")
            if type(f) == "number" and bit.band(f, flag) ~= 0 and C.friendlyNpc(id) then
                local spawns = field(QDB.Npc, id, "spawns")
                if type(spawns) == "table" then
                    local name = field(QDB.Npc, id, "name") or "?"
                    for area, coords in pairs(spawns) do
                        local c = type(coords) == "table" and coords[1]
                        if type(c) == "table" and c[1] and c[1] >= 0 and c[2] then
                            local a = canon(area)
                            found[a] = found[a] or {}
                            table.insert(found[a], { npc = id, name = name, area = area, x = c[1], y = c[2] })
                        end
                    end
                end
            end
        end
        i = last + 1
        if i > #ids then
            local npcMap = {}
            for _, list in pairs(found) do
                for _, fm in ipairs(list) do
                    if not npcMap[fm.npc] then npcMap[fm.npc] = fm end
                end
            end
            byArea, byNpc, scanning = found, npcMap, false
            seedKnown()
        else
            C_Timer.After(0, step)
        end
    end
    step()
end

-- The flight master's world place (worked out once).
function placeOf(fm)
    if fm.cont == nil then
        local map = zone.areaToMap and (zone.areaToMap[fm.area] or zone.areaToMap[canon(fm.area)])
        fm.map = map
        fm.cont, fm.wx, fm.wy = false, nil, nil
        if map then
            local cont, wx, wy = toWorld(map, fm.x, fm.y)
            if cont then fm.cont, fm.wx, fm.wy = cont, wx, wy end
        end
    end
    return fm.cont and fm or nil
end

-- Flight points on a map with pre-converted world coords (cached briefly).
local function mapNodes(map, nodes)
    if not (map and C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap) then return nil end
    local list = nodes[map]
    if list == nil then
        local ok, got = pcall(C_TaxiMap.GetTaxiNodesForMap, map)
        if ok and type(got) == "table" then
            list = {}
            for _, n in ipairs(got) do
                local x, y = xyOf(n.position)
                if x and y then
                    local cont, wx, wy = toWorld(map, x * 100, y * 100)
                    if cont and wx then
                        list[#list + 1] = { node = n, cont = cont, wx = wx, wy = wy }
                    end
                end
            end
        else
            list = false
        end
        nodes[map] = list
    end
    return list or nil
end

-- Does the character know this flight master's flight path? (the zone map's flight points, cached briefly)
local function knows(fm, nodes)
    local k = known()
    if k and k[fm.npc] then return true end
    local saved = refreshSaved()
    local near = NODE_NEAR * NODE_NEAR
    for _, n in ipairs(saved or {}) do
        if n.cont == fm.cont and n.wx and (n.wx - fm.wx) ^ 2 + (n.wy - fm.wy) ^ 2 < near then return true end
    end
    if not (fm.map and C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap) then return false end
    local list = mapNodes(fm.map, nodes)
    if (not list or not list[1]) and ns.ZoneMap then
        local parent = ns.ZoneMap(fm.map)
        if parent and parent ~= fm.map then list = mapNodes(parent, nodes) end
    end
    -- (the nearest flight point of the player's side: in a shared town the other side's is a few yards away)
    local fp = Enum and Enum.FlightPathFaction
    local hordeVal = fp and fp.Horde or 1
    local allianceVal = fp and fp.Alliance or 2
    local other = UnitFactionGroup("player") == "Alliance" and hordeVal or allianceVal
    local best, bestD
    for _, e in ipairs(list or {}) do
        local n = e.node
        if n.faction ~= other and e.cont == fm.cont then
            local d = (e.wx - fm.wx) ^ 2 + (e.wy - fm.wy) ^ 2
            if d < near and (not bestD or d < bestD) then best, bestD = n, d end
        end
    end
    if best then
        if best.nodeID and savedIDs[best.nodeID] then return true end
        -- ("discovered" means something only where the game marks others undiscovered: Flight.lua)
        if best.isUndiscovered == false then return ns.Flight ~= nil and ns.Flight.GameTells() end
    end
    return false
end

-- Surely not learned yet, enough to send the player there: the game marks its flight point undiscovered, or the
-- flight map has been seen on this continent and nothing known is at this place. (With neither, only the reminder speaks.)
local function surelyNew(fm, nodes)
    if knows(fm, nodes) then return false end
    if hasSavedForCont(fm.cont) then return true end
    local list = fm.map and nodes[fm.map]
    if (not list or not list[1]) and fm.map and ns.ZoneMap then
        local parent = ns.ZoneMap(fm.map)
        if parent and parent ~= fm.map then list = nodes[parent] end
    end
    for _, e in ipairs(list or {}) do
        if e.node and e.node.isUndiscovered then return true end
    end
    return false
end

local DETOUR = 350    -- yards: a flight path this cheap to pass is on the way
local NEAR_GOAL = 900 -- yards from the goal: worth fetching though off the way (the next zone too) - fly back later
local ALREADY = 150   -- yards from the goal: there already, not sent away again

-- An unlearned flight master worth visiting on the walk from (x, y) to (tx, ty) - on the way, or near where it ends:
-- { cont, x, y, npc, flight = name } (the one that adds the least), or nil.
function C.flightDetour(cont, x, y, tx, ty)
    if dbError or not settings().flightReminder then return nil end
    if not byArea then
        if loadZones then loadZones() end
        scan()
        if not byArea then return nil end
    end
    local direct = math.sqrt((tx - x) ^ 2 + (ty - y) ^ 2)
    if direct < ALREADY then return nil end
    local nodes, best, bestExtra = getNodesCache(), nil, math.huge
    for _, list in pairs(byArea) do
        for _, fm in ipairs(list) do
            if placeOf(fm) and fm.cont == cont then
                local toGoal = math.sqrt((tx - fm.wx) ^ 2 + (ty - fm.wy) ^ 2)
                local extra = math.sqrt((fm.wx - x) ^ 2 + (fm.wy - y) ^ 2) + toGoal - direct
                if (extra <= DETOUR or toGoal <= NEAR_GOAL) and extra < bestExtra and surelyNew(fm, nodes) then
                    best, bestExtra = fm, extra
                end
            end
        end
    end
    if not best then return nil end
    best.point = best.point or { cont = best.cont, x = best.wx, y = best.wy, npc = best.npc, flight = best.name }
    return best.point
end

-- Learned since the way was made (the flight map opened there, or matched from saved flight nodes).
function C.flightLearned(npc)
    local k = known()
    if k and k[npc] then return true end
    local fm = byNpc and byNpc[npc]
    if fm and placeOf(fm) then return knows(fm, getNodesCache()) end
    return false
end

-- Lists saved before NODES_V counted unlearned points as known: dropped, the next flight map fills them again.
local function dropOldNodes()
    local d = rawget(_G, "QuestTrackerProDB")
    if type(d) ~= "table" or d.flightNodesV == NODES_V then return end
    d.flightNodes, d.flightNodesV = nil, NODES_V
    savedRef = nil
end

-- At the flight map: every flight point the character knows, with its place and nodeID.
local function learnNodes()
    local list = knownNodes()
    local mapID = GetTaxiMapID and GetTaxiMapID()
    if not (list and mapID and C_TaxiMap and C_TaxiMap.GetAllTaxiNodes) then return end
    local ok, all = pcall(C_TaxiMap.GetAllTaxiNodes, mapID)
    if not (ok and type(all) == "table") then return end
    local unreachable = Enum and Enum.FlightPathState and Enum.FlightPathState.Unreachable or 2
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    local side = faction == "Alliance" and 1 or faction == "Horde" and 2 or nil
    local fresh, seenIds, notYet = {}, {}, {}
    local function isKnownNode(n)
        if n.slotIndex and TaxiNodeGetType then
            local okT, kind = pcall(TaxiNodeGetType, n.slotIndex)
            if okT and type(kind) == "string" and kind ~= "" then
                -- (DISTANT: a point a flight only passes through, not learned)
                if kind == "DISTANT" and n.nodeID then notYet[n.nodeID] = true end
                return kind == "CURRENT" or kind == "REACHABLE"
            end
        end
        return n.state ~= nil and n.state ~= unreachable
    end
    for _, n in ipairs(all) do
        if isKnownNode(n) then
            local x, y = xyOf(n.position)
            local pCont, pWx, pWy
            if x and y then pCont, pWx, pWy = toWorld(mapID, x * 100, y * 100) end
            local dbNode = n.nodeID and ns.FlightNodes and ns.FlightNodes[n.nodeID]
            local cont, wx, wy
            if dbNode and (not side or dbNode[4] == side or dbNode[4] == 3)
                and (pCont == nil or pCont == dbNode[1]) then
                cont, wx, wy = dbNode[1], dbNode[2], dbNode[3]
            else
                cont, wx, wy = pCont, pWx, pWy
            end
            if cont and wx then
                fresh[#fresh + 1] = { nodeID = n.nodeID, cont = cont, wx = wx, wy = wy, name = n.name or (dbNode and dbNode[5]) }
                if n.nodeID then seenIds[n.nodeID] = true end
            end
        end
    end
    if not fresh[1] then return end
    -- Merge previously saved nodes so a partial flight map never wipes known flight points.
    for _, old in ipairs(list) do
        local dup = old.nodeID and (seenIds[old.nodeID] or notYet[old.nodeID])
        if not dup and old.cont ~= nil and old.wx and old.wy then
            for _, cur in ipairs(fresh) do
                if cur.cont == old.cont and cur.wx and cur.wy
                    and (cur.wx - old.wx) ^ 2 + (cur.wy - old.wy) ^ 2 < 50 * 50 then
                    dup = true
                    break
                end
            end
        end
        if not dup then fresh[#fresh + 1] = old end
    end
    QuestTrackerProDB.flightNodes, QuestTrackerProDB.flightNodesV = fresh, NODES_V
    savedRef = nil
end

local function tick()
    if dbError then return end
    if InCombatLockdown() or C.onTaxi() then return end
    if UnitIsDeadOrGhost and UnitIsDeadOrGhost("player") then return end
    if not byArea then
        if loadZones then loadZones() end
        scan()
        return
    end
    if not settings().flightReminder then return end
    local list = here.area and byArea[here.area]
    if not list then return end
    local pos = playerPos()
    if not (pos and pos.cont and pos.wx) then return end
    local nodes = getNodesCache()
    for _, fm in ipairs(list) do
        if not told[fm.npc] and placeOf(fm) and fm.cont == pos.cont
            and (fm.wx - pos.wx) ^ 2 + (fm.wy - pos.wy) ^ 2 < NEAR * NEAR then
            told[fm.npc] = true
            if not knows(fm, nodes) then
                toast("fm:" .. fm.npc, { title = L.QT_TOAST_FLIGHT:format(fm.name), sub = L.QT_FLIGHT_SUB,
                    color = C.accent, npc = fm.npc })
                PlaySound((SOUNDKIT and SOUNDKIT.MAP_PING) or 3175, "Master")
            end
        end
    end
end

-- The flight map opened at a flight master: its flight path is known from now on.
local starter = CreateFrame("Frame")
starter:RegisterEvent("PLAYER_LOGIN")
starter:RegisterEvent("PLAYER_ENTERING_WORLD")
starter:RegisterEvent("TAXIMAP_OPENED")
starter:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        dropOldNodes()
        C_Timer.NewTicker(TICK, perfed("flight masters", tick))
        return
    end
    nodesCache = nil
    if event == "PLAYER_ENTERING_WORLD" then return end
    local id = npcIdOf("npc")
    local k = known()
    if id and k then
        k[id] = true
        told[id] = true
    end
    pcall(learnNodes)
end)

C.flightTick = tick
