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
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, canon, dbError, field, here, loadZones = S.QDB, S.canon, S.dbError, S.field, S.here, S.loadZones
local npcIdOf, playerPos, settings, toast, toWorld, zone = S.npcIdOf, S.playerPos, S.settings, S.toast, S.toWorld, S.zone

local TICK = 2           -- seconds between looks
local NEAR = 200         -- yards: a flight master this close is "here"
local NODE_NEAR = 120    -- yards: a flight point this close to the NPC is the NPC's
local SCAN = 800         -- NPCs looked at a frame while finding the flight masters

local byArea             -- canon area -> { { npc, name, area, x, y, cont, wx, wy } }, once found
local scanning = false
local told = {}          -- npc -> true: said this session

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
            byArea, scanning = found, false
        else
            C_Timer.After(0, step)
        end
    end
    step()
end

-- The flight master's world place (worked out once).
local function placeOf(fm)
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

-- Does the character know this flight master's flight path? (the zone map's flight points, asked once a look)
local function knows(fm, nodes)
    local k = known()
    if k and k[fm.npc] then return true end
    local near = NODE_NEAR * NODE_NEAR
    for _, n in ipairs(knownNodes() or {}) do
        if n.cont == fm.cont and n.wx and (n.wx - fm.wx) ^ 2 + (n.wy - fm.wy) ^ 2 < near then return true end
    end
    if not (fm.map and C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap) then return false end
    local list = nodes[fm.map]
    if list == nil then
        local ok, got = pcall(C_TaxiMap.GetTaxiNodesForMap, fm.map)
        list = ok and type(got) == "table" and got or false
        nodes[fm.map] = list
    end
    -- (the nearest flight point of the player's side: in a shared town the other side's is a few yards away)
    local other = UnitFactionGroup("player") == "Alliance" and 1 or 2
    local best, bestD
    for _, n in ipairs(list or {}) do
        local x, y = xyOf(n.position)
        if x and y and n.faction ~= other then
            local cont, wx, wy = toWorld(fm.map, x * 100, y * 100)
            local d = cont == fm.cont and wx and (wx - fm.wx) ^ 2 + (wy - fm.wy) ^ 2
            if d and d < near and (not bestD or d < bestD) then best, bestD = n, d end
        end
    end
    if best then return not best.isUndiscovered end
    return false
end

-- Surely not learned yet, enough to send the player there: the game marks its flight point undiscovered, or the
-- flight map has been seen and nothing known is at this place. (With neither, only the reminder speaks.)
local function surelyNew(fm, nodes)
    if knows(fm, nodes) then return false end
    local seen = knownNodes()
    if seen and seen[1] then return true end
    for _, n in ipairs(fm.map and nodes[fm.map] or {}) do
        if n.isUndiscovered then return true end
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
    local nodes, best, bestExtra = {}, nil, math.huge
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

-- Learned since the way was made (the flight map opened there).
function C.flightLearned(npc)
    local k = known()
    return k and k[npc] and true or false
end

-- At the flight map: every flight point the character knows, with its place (the map lists the known ones).
local function learnNodes()
    local list = knownNodes()
    local mapID = GetTaxiMapID and GetTaxiMapID()
    if not (list and mapID and C_TaxiMap and C_TaxiMap.GetAllTaxiNodes) then return end
    local ok, all = pcall(C_TaxiMap.GetAllTaxiNodes, mapID)
    if not (ok and type(all) == "table") then return end
    local unreachable = Enum and Enum.FlightPathState and Enum.FlightPathState.Unreachable or 2
    local fresh = {}
    for _, n in ipairs(all) do
        local x, y = xyOf(n.position)
        if x and y and n.state ~= unreachable then
            local cont, wx, wy = toWorld(mapID, x * 100, y * 100)
            if cont and wx then fresh[#fresh + 1] = { cont = cont, wx = wx, wy = wy, name = n.name } end
        end
    end
    -- (the other continent's flight points stay as they were)
    local cont = fresh[1] and fresh[1].cont
    if not cont then return end
    for _, n in ipairs(list) do
        if n.cont ~= cont then fresh[#fresh + 1] = n end
    end
    QuestTrackerProDB.flightNodes = fresh
end

local function tick()
    if dbError or not settings().flightReminder then return end
    if InCombatLockdown() or C.onTaxi() then return end
    if UnitIsDeadOrGhost and UnitIsDeadOrGhost("player") then return end
    if not byArea then
        if loadZones then loadZones() end
        scan()
        return
    end
    local list = here.area and byArea[here.area]
    if not list then return end
    local pos = playerPos()
    if not (pos and pos.cont and pos.wx) then return end
    local nodes = {}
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
starter:RegisterEvent("TAXIMAP_OPENED")
starter:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        C_Timer.NewTicker(TICK, tick)
        return
    end
    local id = npcIdOf("npc")
    local k = known()
    if id and k then
        k[id] = true
        told[id] = true
    end
    pcall(learnNodes)
end)

C.flightTick = tick
