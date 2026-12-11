-- Quest Tracker Pro: "Where next" - when the zone runs dry (nothing open left here and hardly anything to take),
-- the zones with the most quests to take for the player's level, each with where to start.
--
-- Read from the quest givers the map marks already know (QuestGivers.lua: every quest the player can take now, with
-- its givers' places). A zone counts the quests whose level fits (QT.tooHard and the givers' own "grey" flag; no
-- dungeon, battleground, repeatable or profession quests, none started by a dropped item). Zones on the player's
-- continent come first: a zone on another one counts for less (OTHER_CONTINENT), and a far zone a little less than a
-- near one. Where to start is the busiest spot of givers in that zone (HUB yards). The best TIMED are ranked again
-- by the real walking time there (Walk.lua, our walking graph), shown with them.
--
--   ns.Next.List(pos, level) -> { { map, name, count, hub = { map, x, y, label }, other (another continent),
--                                   quests = { { id, level } } } } (at most SHOW), and the quests to take on the
--                                   player's own zone map (a count)
-- Cost: worked out once per set of givers, level and 500-yard cell; nothing while the section is not shown.
local _, ns = ...

local N = {}
ns.Next = N

local SHOW = 3
local MIN_QUESTS = 3        -- fewer than this in a zone: not worth the trip
local HUB = 150             -- yards: givers this close are one place to start
local OTHER_CONTINENT = 0.6 -- a zone across the sea counts for this much
local FAR = 4000            -- yards: a zone this far counts for half
local TIMED = 8             -- the best this many are ranked again by real travel time (Walk.lua)
local FAR_SECONDS = 600     -- seconds: a zone this far away in travel time counts for half
local UNTIMED_KEEP = 10     -- seconds a list is kept while the travel times are not all in yet

local floor, sqrt = math.floor, math.sqrt
local cache -- { key, list, here }
local hubs, hubsKey = {}, nil -- zone map -> its busiest mark, per set of givers and level
local zonesOf                 -- the zones' quests and givers, for the same set of givers and level
-- A travel time came in (Walk.lua): the list is made again on the next draw.
local function timedIn()
    cache = nil
    if ns.QT_Refresh then ns.QT_Refresh() end
end

-- The zone map of a map (cities and caves sit under a zone; Route.lua does the same).
local zoneOf = {}
local function zoneMap(map)
    local z = zoneOf[map]
    if z ~= nil then return z end
    z = map
    local zoneType = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
    if C_Map and C_Map.GetMapInfo then
        local m, guard = map, 0
        while m and guard < 6 do
            local info = C_Map.GetMapInfo(m)
            if not info then break end
            if info.mapType == zoneType then
                z = m
                break
            end
            m, guard = info.parentMapID, guard + 1
        end
    end
    zoneOf[map] = z
    return z
end

local function mapName(map)
    local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(map)
    return info and info.name or ("#" .. map)
end

-- (a breadcrumb only sends the player somewhere else: it counts where its giver stands, not where the work is)
local function fits(q, level)
    if q.low or q.dungeon or q.pvp or q.rep or q.prof or ns.QT.tooHard(q.level, level) then return false end
    local QT = ns.QT
    return not (QT.field and QT.db and QT.field(QT.db.Quest, q.id, "breadcrumbForQuestId"))
end

-- A mark's world position, kept on it (the minimap layer and Route.lua do the same).
local function world(m)
    if m.cont == nil then
        local cont, wx, wy = ns.QT.toWorld(m.map, m.x, m.y)
        m.cont, m.wx, m.wy = cont or false, wx, wy
    end
    return m.cont, m.wx, m.wy
end

local function apart(ax, ay, bx, by)
    local dx, dy = ax - bx, ay - by
    return sqrt(dx * dx + dy * dy)
end

function N.List(pos, level)
    if not (pos and pos.cont and pos.wx and pos.map and ns.QG_All and ns.QT and ns.QT.toWorld) then return {}, 0 end
    local byMap, gen = ns.QG_All()
    local key = tostring(gen) .. "/" .. level .. "/" .. pos.cont .. "/" .. floor(pos.wx / 500) .. ":"
        .. floor(pos.wy / 500) .. "/" .. pos.map
    if cache and cache.key == key and not (cache.untilT and GetTime() > cache.untilT) then
        return cache.list, cache.here
    end
    local hereZone = zoneMap(pos.map)
    -- Per zone: its fitting quests (once each) and one mark per giver (kept per set of givers and level; only the
    -- scores below depend on where the player is).
    local hk = tostring(gen) .. "/" .. level
    if hubsKey ~= hk then
        hubs, hubsKey, zonesOf = {}, hk, nil
    end
    local zones = zonesOf or {}
    if not zonesOf then
        zonesOf = zones
        for map, marks in pairs(byMap or {}) do
            local z = zoneMap(map)
            for _, m in ipairs(marks) do
                local g = m.giver
                if g and g.kind ~= 3 then
                    local zone
                    for _, q in ipairs(g.quests) do
                        if fits(q, level) then
                            if not zone then
                                zone = zones[z]
                                if not zone then
                                    zone = { map = z, seen = {}, quests = {}, marks = {}, givers = {} }
                                    zones[z] = zone
                                end
                                -- (a giver who walks about has many marks: one is enough to find the busy spot)
                                if not zone.givers[g] then
                                    zone.givers[g] = true
                                    zone.marks[#zone.marks + 1] = m
                                end
                            end
                            if not zone.seen[q.id] then
                                zone.seen[q.id] = true
                                zone.quests[#zone.quests + 1] = { id = q.id, level = q.level }
                            end
                        end
                    end
                end
            end
        end
    end
    local hereCount = zones[hereZone] and #zones[hereZone].quests or 0
    local list = {}
    for z, zone in pairs(zones) do
        if z ~= hereZone and #zone.quests >= MIN_QUESTS then
            -- Where to start: the mark with the most fitting givers within HUB yards (kept per set of givers).
            local best = hubs[z]
            if best == nil then
                local bestN
                for _, m in ipairs(zone.marks) do
                    local c, wx, wy = world(m)
                    if c then
                        local n = 0
                        for _, o in ipairs(zone.marks) do
                            local oc, ox, oy = world(o)
                            if oc == c and apart(wx, wy, ox, oy) <= HUB then n = n + 1 end
                        end
                        if not bestN or n > bestN then best, bestN = m, n end
                    end
                end
                hubs[z] = best or false
            end
            if best then
                local other = best.cont ~= pos.cont
                local score = #zone.quests
                if other then
                    -- (as far as a zone FAR away on this continent, and the sea on top)
                    score = score * OTHER_CONTINENT / 2
                else
                    score = score / (1 + apart(pos.wx, pos.wy, best.wx, best.wy) / FAR)
                end
                local g = best.giver
                local QT = ns.QT
                local label = QT.field(g.kind == 2 and QT.db.Object or QT.db.Npc, g.id, "name") or "?"
                table.sort(zone.quests, function(a, b) return (a.level or 0) < (b.level or 0) end)
                list[#list + 1] = { map = z, name = mapName(z), count = #zone.quests, score = score, other = other,
                    quests = zone.quests, hub = { map = best.map, x = best.x, y = best.y, label = label, cont = best.cont,
                        wx = best.wx, wy = best.wy } }
            end
        end
    end
    local function byScore(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.map < b.map
    end
    table.sort(list, byScore)
    -- The best few again by the real travel time there (Walk.lua: our walking graph, round mountains), not the
    -- straight line, with zeppelins and boats where they are quicker or the only way. Walk.SecondsMany answers from
    -- its cache or works the walks out over the next frames, then the list is made again (onReady). No way there at
    -- all (false): counted as very far.
    local untimed = false
    local here = { cont = pos.cont, x = pos.wx, y = pos.wy }
    if ns.Walk and ns.Walk.Api(pos.cont) then
        local timed = false
        local goals = {}
        for i = 1, math.min(#list, TIMED) do
            local h = list[i].hub
            goals[i] = { cont = h.cont, x = h.wx, y = h.wy }
        end
        local secs = ns.Walk.SecondsMany(here, goals, timedIn)
        for i = 1, #goals do
            local z = list[i]
            local sec = secs[i]
            if sec then
                z.seconds = sec
                z.score = z.count / (1 + sec / FAR_SECONDS)
                timed = true
            elseif sec == false then
                z.score = z.count / (1 + 4)
                timed = true
            else
                untimed = true
            end
        end
        -- (only once every one of them has its time: times and straight-line scores do not compare)
        if timed and not untimed then
            for i = TIMED + 1, #list do list[i] = nil end
            table.sort(list, byScore)
        end
    end
    for i = #list, SHOW + 1, -1 do list[i] = nil end
    cache = { key = key, list = list, here = hereCount, untilT = untimed and GetTime() + UNTIMED_KEEP or nil }
    return list, hereCount
end

-- Whether there is still work without a new zone (checked before List, which is the costly part): a quest here
-- open or waiting to be turned in, or BUSY_LOG quests open elsewhere in the log for this level.
local BUSY_LOG = 3
function N.Busy(mine, all, level)
    if #mine > 0 then return true end
    local open, QT = 0, ns.QT
    for _, e in ipairs(all or {}) do
        local ql = e.info and (e.info.level or e.info.difficultyLevel)
        if not e.complete and not (QT and QT.tooHard and QT.tooHard(ql, level)) then
            open = open + 1
            if open >= BUSY_LOG then return true end
        end
    end
    return false
end

-- Whether the zone runs dry: nothing open here (quests too hard yet do not count) and fewer than 2 to take.
function N.Dry(mine, hereCount)
    for _, e in ipairs(mine) do
        if not e.complete and not e.later then return false end
    end
    return (hereCount or 0) < 2
end

-- /qtp where: the list now, in chat, and shown in the tracker for a while even if the zone is not dry yet.
function N.Print(pos, level)
    local list = N.List(pos, level)
    local L = ns.L
    if #list == 0 then
        ns.say(L.QT_NEXT_NONE)
        return
    end
    N.forcedUntil = GetTime() + 300
    if C_Timer and C_Timer.After then
        C_Timer.After(301, function() if ns.QT_Refresh then ns.QT_Refresh() end end)
    end
    for i, z in ipairs(list) do
        ns.say(L.QT_NEXT_LINE:format(i, z.name, z.count, z.hub.label))
    end
end

-- The option for real routes changed: the list is made again.
function N.Forget() cache = nil end

N._test = { reset = function()
    cache, hubsKey, zonesOf = nil, nil, nil
    for k in pairs(zoneOf) do zoneOf[k] = nil end
end }
