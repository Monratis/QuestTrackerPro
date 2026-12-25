-- Quest Tracker Pro: quest givers with a quest the player can take now, as a "!" over them on the world map
-- (Blizzard's, or OpenMap's stitched one) and on the minimap.
--
-- Only quests the player can really take: the tracker's own rules (canTake in Tracker/Base.lua, through ns.QT:
-- race, class, level, prerequisites, exclusive and breadcrumb quests, not done, not in the log, not on Questie's
-- blacklist), plus Questie's (QuestieDB.IsDoable's) other ones: a quest with no level to take it is not shown
-- before its own level, reputation, learned spells, the parent quest in the log, the follow-up not done yet, a
-- breadcrumb in the log; with Questie loaded its IsDoable has the last word (professions, achievements, dailies).
-- An NPC friendly only to the other faction gives nothing. Low-level (grey) quests only when asked for.
--
-- Givers: NPCs and objects (wanted posters), and mobs that drop an item starting a quest - only when few kinds
-- drop it (DROPPERS); an item that drops from everything (a world drop) is not drawn. Dungeon and raid quests get
-- a skull, quests from a drop a sword.
--
-- The world map: our own frames on the map's canvas (as the red quest areas, setupMapAreas), placed through
-- OpenMapAPI while OpenMap's stitched map shows. Not drawn for a zone that is shown too small to read (zoomed far
-- out on OpenMap's map).
-- The minimap: HereBeDragons-Pins when a copy is loaded (TomTom, Questie and others bring one): OpenMap_MiniMap
-- keeps those right on its painted map. Without one, our own frames on the Minimap.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError then return end

local QDB, field = QT.db, QT.field
local STEP = 300            -- quests checked per frame
local SPAWNS = 30           -- places drawn for one giver on one map
local DROPPERS = 6          -- kinds of mobs / objects an item may drop from to be drawn; more: a world drop
local DROP_LINK = 10        -- map percent: a drop's spawns this close are one place
local DROP_PLACES = 3       -- places drawn for one drop on one map (where most of its mobs stand)
local TIP_LINES = 10        -- quests named in a giver's tooltip, then "and n more"

-- giver kinds: 1 NPC, 2 object, 3 an item that drops (from mobs or objects) and starts the quest
local NPC_KIND = { true, false }

local LOOK = {
    normal = { atlas = "QuestNormal", texture = "Interface\\GossipFrame\\AvailableQuestIcon" },
    rep = { atlas = "QuestDaily", texture = "Interface\\GossipFrame\\AvailableQuestIcon", tint = { 0.45, 0.75, 1 } },
    low = { atlas = "TrivialQuests", texture = "Interface\\GossipFrame\\AvailableQuestIcon", grey = true },
}
-- profession quests: the "!" in orange
LOOK.prof = { atlas = "QuestNormal", texture = "Interface\\GossipFrame\\AvailableQuestIcon", grey = true,
    tint = { 1, 0.5, 0.12 } }
-- quest categories (zoneOrSort) of professions and skills
local PROFESSION_SORT = { [-398] = true, [-377] = true, [-373] = true, [-371] = true, [-324] = true, [-304] = true,
    [-264] = true, [-201] = true, [-182] = true, [-181] = true, [-121] = true, [-101] = true, [-24] = true }
local SKULL = "Interface\\TargetingFrame\\UI-TargetingFrame-Skull"
local SWORD = "Interface\\CURSOR\\Attack"

local function settings() return QT.settings() end

local function yields()
    return ns.Conflicts and ns.Conflicts.Yields and ns.Conflicts.Yields("givers") or false
end

local function mapOn()
    return settings().questGivers and not yields()
end

local function miniOn()
    return mapOn() and settings().questGiversMinimap
end

-- An NPC's tooltip names the quests it has for the player: with the quest tooltips (Questie may do those instead).
local function tipsOn()
    return settings().questTooltips ~= false
        and not (ns.Conflicts and ns.Conflicts.Yields and ns.Conflicts.Yields("tooltips"))
end

-- At the start of an escort quest: tell the player whether its NPC is there (escorts run per layer).
local function escortOn()
    return settings().escortAlert ~= false
end

-- The tracker's "On the way" section (Route.lua) reads the givers too.
local function pickupOn()
    local s = settings()
    if s.whereNext ~= false and not (s.sectionHidden or {}).next then return true end
    return s.routePickups ~= false and s.routeOrder ~= false and not (s.sectionHidden or {}).pickup
end

-- Escort quests: the database's "party accept" flag (the game asks the group to join an escort), plus the classic
-- escorts Questie lists (its auto accept leaves them alone) in case the flag is missing.
local ESCORTS = {}
for _, id in ipairs({ 155, 219, 309, 434, 435, 648, 660, 665, 667, 731, 836, 863, 898, 938, 945, 976, 994, 995, 1144,
    1222, 1249, 1270, 1273, 1324, 1393, 1440, 1560, 2742, 2767, 2845, 2904, 3367, 3382, 3982, 4121, 4245, 4261, 4322,
    4491, 4492, 4770, 4901, 4904, 4966, 5203, 5321, 5713, 5821, 5943, 5944, 6132, 6403, 6482, 6523, 6544, 6641 }) do
    ESCORTS[id] = true
end
local PARTY_ACCEPT = 2      -- questFlags bit
local function isEscort(id)
    if ESCORTS[id] then return true end
    local flags = field(QDB.Quest, id, "questFlags")
    return type(flags) == "number" and math.floor(flags / PARTY_ACCEPT) % 2 == 1
end

---------------------------------------------------------------------------
-- Can the player take it: the rules canTake leaves out
---------------------------------------------------------------------------

-- Questie's own answer (QuestieDB.IsDoable), when Questie is loaded; nil without it.
local function questieDoable()
    local loader = _G.QuestieLoader
    if type(loader) ~= "table" or type(loader.ImportModule) ~= "function" then return nil end
    local ok, db = pcall(loader.ImportModule, loader, "QuestieDB")
    if ok and type(db) == "table" and type(db.IsDoable) == "function" then return db.IsDoable end
    return nil
end

-- A reputation (neutral 0), 0 for one not met yet.
local function repValue(factionID)
    if C_Reputation and C_Reputation.GetFactionDataByID then
        local ok, d = pcall(C_Reputation.GetFactionDataByID, factionID)
        if ok and type(d) == "table" and type(d.currentStanding) == "number" then return d.currentStanding end
    end
    if GetFactionInfoByID then
        local ok, name, _, _, _, _, bar = pcall(GetFactionInfoByID, factionID)
        if ok and name and type(bar) == "number" then return bar end
    end
    return 0
end

local function spellKnown(id)
    if C_SpellBook and C_SpellBook.IsSpellKnown then
        local ok, known = pcall(C_SpellBook.IsSpellKnown, id)
        if ok then return known and true or false end
    end
    if IsSpellKnown then
        local ok, known = pcall(IsSpellKnown, id)
        if ok then return known and true or false end
    end
    return nil
end

-- Holidays and world events (zoneOrSort): their quests only while the event is on.
local EVENT_SORT = { [-404] = true, [-402] = true, [-378] = true, [-376] = true, [-375] = true, [-374] = true,
    [-370] = true, [-369] = true, [-366] = true, [-364] = true, [-41] = true, [-22] = true, [-21] = true,
    [-368] = true, [-365] = true }

-- The quests of the events on now, from Questie (QuestieEvent.activeQuests); nil without Questie: then no event
-- quest is shown (the game does not tell which holiday is on without the calendar).
local function activeEventQuests()
    local loader = _G.QuestieLoader
    if type(loader) ~= "table" or type(loader.ImportModule) ~= "function" then return nil end
    local ok, ev = pcall(loader.ImportModule, loader, "QuestieEvent")
    if ok and type(ev) == "table" and type(ev.activeQuests) == "table" then return ev.activeQuests end
    return nil
end

-- Forever's Legacy Reward quests: only for those who unlocked the legacy rewards (the game does not say who has).
-- Questie hides them on its map too.
local HIDDEN_PREFIX = { "Legacy Reward:" }

-- assume: a quest of the log counted as handed in (QG_FollowUps: it no longer blocks what it leads to).
local function doable(id, level, isDoable, hidden, events, assume)
    local Q = QDB.Quest
    if EVENT_SORT[field(Q, id, "zoneOrSort") or 0] and not (events and events[id]) then return false end
    local name = field(Q, id, "name")
    if type(name) == "string" then
        for _, prefix in ipairs(HIDDEN_PREFIX) do
            if name:sub(1, #prefix) == prefix then return false end
        end
    end
    -- No level to take it in the data: not before its own level (Questie's rule).
    local req = field(Q, id, "requiredLevel")
    if not req or req == 0 then
        local qLevel = field(Q, id, "questLevel")
        if type(qLevel) == "number" and qLevel > level then return false end
    end
    local parent = field(Q, id, "parentQuest")
    if parent and parent ~= 0 and not QT.onQuest(parent) then return false end
    local nextQ = field(Q, id, "nextQuestInChain")
    if nextQ and nextQ ~= 0 and (QT.done(nextQ) or QT.onQuest(nextQ)) then return false end
    local crumbs = field(Q, id, "breadcrumbs")
    if type(crumbs) == "table" then
        for _, b in ipairs(crumbs) do
            if b ~= assume and QT.onQuest(b) then return false end
        end
    end
    local startingWith = field(Q, id, "availableStartingWith")
    if startingWith and startingWith ~= 0 and not (QT.done(startingWith) or QT.onQuest(startingWith)) then
        return false
    end
    local minRep = field(Q, id, "requiredMinRep")
    if type(minRep) == "table" and minRep[1] and repValue(minRep[1]) < (minRep[2] or 0) then return false end
    local maxRep = field(Q, id, "requiredMaxRep")
    if type(maxRep) == "table" and maxRep[1] and repValue(maxRep[1]) >= (maxRep[2] or 0) then return false end
    local spell = field(Q, id, "requiredSpell")
    if type(spell) == "number" and spell ~= 0 then
        local known = spellKnown(math.abs(spell))
        if known ~= nil and (spell > 0) ~= known then return false end
    end
    if isDoable then
        local ok, yes = pcall(isDoable, id)
        if ok then return yes and true or false end
    end
    -- Without Questie: profession quests are not guessed.
    local spec = field(Q, id, "requiredSpecialization")
    return not (field(Q, id, "requiredSkill") or field(Q, id, "requiredRanks") or (type(spec) == "number" and spec > 0))
end

-- An NPC that is friendly only to the other faction hands out nothing.
local function friendly(npc)
    local f = field(QDB.Npc, npc, "friendlyToFaction")
    if type(f) ~= "string" or f == "" or f == "AH" then return true end
    local mine = UnitFactionGroup("player")
    return f == (mine == "Alliance" and "A" or "H")
end

---------------------------------------------------------------------------
-- Who has a quest to give: byMap[uiMapID] = { { map, x, y (percent), giver }, ... }; a giver is
-- { kind, id, name, quests = { { id, level, low, rep, dungeon, item }, ... } }
---------------------------------------------------------------------------

local byMap = {}
local giverIndex = {}       -- "kind:ID" -> giver (the NPC tooltips)
local candidates            -- quest IDs with a giver (read once)
local places = {}           -- "npc" / "obj" -> ID -> { { map, x, y }, ... }
local generation = 0        -- goes up with every new set of givers
local waitHidden            -- Questie's hidden quests were not there yet: look again
local repChecks = {}        -- "faction:standing" -> { faction, standing }: the reputations some quest asks for
local onChange              -- (the maps: draw again)

local function placesOf(isNpc, id)
    local key = isNpc and "npc" or "obj"
    local cache = places[key]
    if not cache then
        cache = {}
        places[key] = cache
    end
    local list = cache[id]
    if list then return list end
    list = {}
    local zone = QT.zone
    local spawns = field(isNpc and QDB.Npc or QDB.Object, id, "spawns")
    if type(spawns) == "table" then
        for area, coords in pairs(spawns) do
            local mapID = zone.areaToMap[area] or zone.areaToMap[QT.canon(area)]
            if mapID and mapID ~= 0 and type(coords) == "table" then
                local n = 0
                for _, c in ipairs(coords) do
                    if n >= SPAWNS then break end
                    if type(c) == "table" and type(c[1]) == "number" and c[1] >= 0 and type(c[2]) == "number" then
                        n = n + 1
                        list[#list + 1] = { map = mapID, x = c[1], y = c[2] }
                    end
                end
            end
        end
    end
    cache[id] = list
    return list
end

-- Where an item drops: all its droppers' spawns, in groups of nearby ones, the DROP_PLACES biggest per map (their
-- middles). One mark per group, not one per mob.
local dropCache = {}
local function dropPlaces(item, npcs, objs)
    local cached = dropCache[item]
    if cached then return cached end
    local byMapPts = {}
    local function addAll(isNpc, ids)
        for _, id in ipairs(ids or {}) do
            for _, p in ipairs(placesOf(isNpc, id)) do
                local groups = byMapPts[p.map]
                if not groups then
                    groups = {}
                    byMapPts[p.map] = groups
                end
                local into
                for _, c in ipairs(groups) do
                    local dx, dy = p.x - c.sx / c.n, p.y - c.sy / c.n
                    if dx * dx + dy * dy <= DROP_LINK * DROP_LINK then
                        into = c
                        break
                    end
                end
                if not into then
                    into = { sx = 0, sy = 0, n = 0 }
                    groups[#groups + 1] = into
                end
                into.sx, into.sy, into.n = into.sx + p.x, into.sy + p.y, into.n + 1
            end
        end
    end
    addAll(true, npcs)
    addAll(false, objs)
    local out = {}
    for mapID, groups in pairs(byMapPts) do
        table.sort(groups, function(a, b) return a.n > b.n end)
        for i = 1, math.min(#groups, DROP_PLACES) do
            local c = groups[i]
            out[#out + 1] = { map = mapID, x = c.sx / c.n, y = c.sy / c.n }
        end
    end
    dropCache[item] = out
    return out
end

-- Grey for the player: levels below this give no experience worth the walk (Questie's rule).
local function greenRange()
    return ns.QuestTrivialRange()
end

local function list(t)
    return type(t) == "table" and next(t) and t or nil
end

-- Who starts a quest: { { kind, id, item, npcs, objects }, ... } or nil (an item: its droppers). A quest-starting item counts only when few kinds of mobs or
-- objects drop it.
local function starters(id)
    local by = field(QDB.Quest, id, "startedBy")
    if type(by) ~= "table" then return nil end
    local out = {}
    for _, npc in ipairs(list(by[1]) or {}) do out[#out + 1] = { 1, npc } end
    for _, obj in ipairs(list(by[2]) or {}) do out[#out + 1] = { 2, obj } end
    for _, item in ipairs(list(by[3]) or {}) do
        local npcs = list(field(QDB.Item, item, "npcDrops"))
        local objs = list(field(QDB.Item, item, "objectDrops"))
        local n = (npcs and #npcs or 0) + (objs and #objs or 0)
        if n > 0 and n <= DROPPERS then out[#out + 1] = { 3, item, item, npcs, objs } end
    end
    return out[1] and out or nil
end

-- A profession quest: it needs a profession, is filed under one, or only takes items in that the player makes or
-- gathers: a repeatable one whose items no mob, object or vendor gives; any quest whose items the database does not
-- know at all (Forever's sealed crates: "A Sealed Crate", "Crate Return").
local function professionQuest(id, rep)
    local Q = QDB.Quest
    if field(Q, id, "requiredSkill") or field(Q, id, "requiredRanks") then return true end
    if PROFESSION_SORT[field(Q, id, "zoneOrSort") or 0] then return true end
    local o = field(Q, id, "objectives")
    if type(o) ~= "table" or list(o[1]) or list(o[2]) or list(o[5]) or not list(o[3]) then return false end
    for _, e in ipairs(o[3]) do
        local item = type(e) == "table" and e[1]
        if not item then return false end
        if rep then
            if list(field(QDB.Item, item, "npcDrops")) or list(field(QDB.Item, item, "objectDrops"))
                or list(field(QDB.Item, item, "vendors")) then
                return false
            end
        elseif field(QDB.Item, item, "name") then
            return false
        end
    end
    return true
end

-- For the route and the arrow (Route.lua): a profession quest is left to the player. Cached per quest.
do
    local profCache = {}
    function ns.QG_IsProfession(id)
        local v = profCache[id]
        if v == nil then
            local ok, r = pcall(professionQuest, id, false)
            v = ok and r and true or false
            profCache[id] = v
        end
        return v
    end
end

-- Battlegrounds: in the database's list of dungeons too, but PvP (no skull).
local BATTLEGROUNDS = { [2597] = true, [3277] = true, [3358] = true, [3820] = true, [4384] = true, [4710] = true }

-- The dungeon or raid a quest is done in (its name), or nil; second: true for a battleground.
local function dungeonOf(id)
    local z = field(QDB.Quest, id, "zoneOrSort")
    if type(z) ~= "number" or z <= 0 then return nil end
    local area = QT.canon(z)
    local d = area and QT.zone.dungeons[area]
    if not d then return nil end
    local name = (C_Map.GetAreaInfo and C_Map.GetAreaInfo(area)) or (type(d) == "table" and d[1]) or "?"
    return name, BATTLEGROUNDS[area] or false
end

-- For the route (Route.lua): the quests the player can take once quest `a` is handed in, from the one it is handed
-- in to (its next quest in the chain and the quests it unlocks, given out by the same NPC or object): planned with
-- the rest, so the trip back to the camp is made once. Grey, dungeon, battleground, repeatable and profession quests
-- are left out (as for the quest givers on the map). -> { questID, ... } (a new table; the caller keeps it).
function ns.QG_FollowUps(a, level)
    local nextOf = QT.nextOf
    if not nextOf then return {} end
    local by = field(QDB.Quest, a, "finishedBy")
    local enders = {}
    if type(by) == "table" then
        for _, id in ipairs(by[1] or {}) do enders["1:" .. id] = true end
        for _, id in ipairs(by[2] or {}) do enders["2:" .. id] = true end
    end
    if not next(enders) then return {} end
    local out = {}
    local hidden = QT.hidden()
    local green = greenRange()
    local events
    for _, b in ipairs(nextOf(a) or {}) do
        local st = field(QDB.Quest, b, "startedBy")
        local same = false
        if type(st) == "table" then
            for _, id in ipairs(st[1] or {}) do
                if enders["1:" .. id] then same = true end
            end
            for _, id in ipairs(st[2] or {}) do
                if enders["2:" .. id] then same = true end
            end
        end
        if same and QT.canTake(b, level, hidden, false, a) then
            events = events or activeEventQuests()
        else
            same = false
        end
        if same and doable(b, level, nil, hidden, events, a) then
            local qLevel = field(QDB.Quest, b, "questLevel")
            local low = type(qLevel) == "number" and qLevel > 0 and level - qLevel > green
            local flags = field(QDB.Quest, b, "specialFlags")
            local rep = type(flags) == "number" and flags % 2 == 1
            if not low and not rep and not dungeonOf(b) and not professionQuest(b, rep)
                and not QT.tooHard(qLevel, level) then
                out[#out + 1] = b
            end
        end
    end
    return out
end

-- The dungeon quest a chain leads to (following nextQuestInChain), or false: a grey quest opening the way to a
-- dungeon quest is shown while that one is not grey (Rear Guard Patrol, level 11 -> The Wrath of Rath'mael, 22).
local CHAIN_DEPTH = 15
local dungeonAhead = {}
local function chainDungeonQuest(id)
    local cached = dungeonAhead[id]
    if cached ~= nil then return cached end
    local found, cur, seen = false, id, { [id] = true }
    for _ = 1, CHAIN_DEPTH do
        local nextQ = field(QDB.Quest, cur, "nextQuestInChain")
        if type(nextQ) ~= "number" or nextQ <= 0 or seen[nextQ] then break end
        seen[nextQ] = true
        local name, pvp = dungeonOf(nextQ)
        if name and not pvp then
            found = nextQ
            break
        end
        cur = nextQ
    end
    dungeonAhead[id] = found
    return found
end

-- The work is spread over frames: a few milliseconds each (a fixed number of quests without a clock).
local BUDGET = 4            -- ms per frame
local clock = debugprofilestop
local sliceStart = 0
local function pause(i)
    if i % 25 ~= 0 then return end
    if clock then
        if clock() - sliceStart > BUDGET then coroutine.yield() end
    elseif i % STEP == 0 then
        coroutine.yield()
    end
end

local repState, lastRep -- (below)
local function work()
    QT.loadZones()
    local Q = QDB.Quest
    if not candidates then
        repChecks = {}
        local found = {}
        local ids = Q.GetAllIds()
        for i = 1, #ids do
            if QT.fits(ids[i]) then
                local s = starters(ids[i])
                if s then
                    found[#found + 1] = { id = ids[i], starters = s }
                    -- (the reputations that open or close a quest: a change of reputation matters only across these)
                    for _, key in ipairs({ "requiredMinRep", "requiredMaxRep" }) do
                        local r = field(Q, ids[i], key)
                        if type(r) == "table" and type(r[1]) == "number" then
                            repChecks[r[1] .. ":" .. (r[2] or 0)] = { r[1], r[2] or 0 }
                        end
                    end
                end
            end
            pause(i)
        end
        candidates = found
        if lastRep == nil then lastRep = repState() end
    end
    local level = UnitLevel("player") or 1
    local hidden, live = QT.hidden()
    -- Questie builds its list of hidden quests (removed, event, "not on the map") a while after login: until then,
    -- look again every few seconds.
    local isLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
    local hasQuestie = _G.QuestieLoader ~= nil and (not isLoaded or isLoaded("Questie"))
    waitHidden = not live and hasQuestie
    local green = greenRange()
    local showLow = settings().questGiversLow
    local showRepeat = settings().questGiversRepeat ~= false
    local showProf = settings().questGiversProf ~= false
    local isDoable = questieDoable()
    local events = activeEventQuests()
    local givers, result = {}, {}
    local friendlyNpc = {}
    for i, c in ipairs(candidates) do
        local id = c.id
        if QT.canTake(id, level, hidden, true) and doable(id, level, isDoable, hidden, events) then
            local qLevel = field(Q, id, "questLevel")
            local low = type(qLevel) == "number" and qLevel > 0 and level - qLevel > green
            if low then
                local dq = chainDungeonQuest(id)
                local dLevel = dq and field(Q, dq, "questLevel")
                if type(dLevel) == "number" and level - dLevel <= green then low = false end
            end
            local dungeon, pvp = dungeonOf(id)
            if showLow or not low then
                local flags = field(Q, id, "specialFlags")
                local rep = type(flags) == "number" and flags % 2 == 1
                local battleground = pvp and dungeon or nil
                if pvp then dungeon = nil end
                local prof = professionQuest(id, rep)
                local skip = (rep and not showRepeat) or (prof and not showProf)
                for _, s in ipairs(skip and {} or c.starters) do
                    local kind, gid, item = s[1], s[2], s[3]
                    local ok = true
                    if kind == 1 then
                        if friendlyNpc[gid] == nil then friendlyNpc[gid] = friendly(gid) end
                        ok = friendlyNpc[gid]
                    end
                    if ok then
                        local key = kind .. ":" .. gid
                        local g = givers[key]
                        if not g then
                            g = { kind = kind, id = gid, quests = {}, npcs = s[4], objs = s[5] }
                            givers[key] = g
                            -- (an NPC's tooltip finds the drops it carries)
                            for _, npc in ipairs(s[4] or {}) do
                                local d = "d:" .. npc
                                local list = givers[d]
                                if not list then
                                    list = {}
                                    givers[d] = list
                                end
                                list[#list + 1] = g
                            end
                            local at = kind == 3 and dropPlaces(gid, s[4], s[5]) or placesOf(NPC_KIND[kind], gid)
                            for _, p in ipairs(at) do
                                local onMap = result[p.map]
                                if not onMap then
                                    onMap = {}
                                    result[p.map] = onMap
                                end
                                onMap[#onMap + 1] = { map = p.map, x = p.x, y = p.y, giver = g }
                            end
                        end
                        local seen = false
                        for _, q in ipairs(g.quests) do
                            if q.id == id then
                                seen = true
                                break
                            end
                        end
                        if not seen then
                            local escort = kind == 1 and not dungeon and isEscort(id) or nil
                            g.quests[#g.quests + 1] = { id = id, level = qLevel, low = low, rep = rep,
                                prof = prof, dungeon = dungeon, pvp = battleground, item = item, escort = escort }
                            if dungeon then g.dungeon = true end
                            if escort then g.escort = true end
                        end
                    end
                end
            end
        end
        pause(i)
    end
    byMap = result
    giverIndex = givers
    generation = generation + 1
end

local worker = CreateFrame("Frame")
worker:Hide()
local co, again
local hiddenTries = 0
local computeSoon -- (below)

local function compute()
    if co then
        again = true
        return
    end
    if not (mapOn() or tipsOn() or escortOn() or pickupOn()) then
        if next(byMap) then
            byMap = {}
            giverIndex = {}
            generation = generation + 1
            if onChange then onChange() end
        end
        return
    end
    co = coroutine.create(work)
    worker:Show()
end

worker:SetScript("OnUpdate", perfed("quest givers worker", function(self)
    if clock then sliceStart = clock() end
    local ok, err = coroutine.resume(co)
    if not ok then
        co = nil
        self:Hide()
        geterrorhandler()(err)
    elseif coroutine.status(co) == "dead" then
        co = nil
        self:Hide()
        if again then
            again = false
            compute()
        elseif onChange then
            onChange()
        end
        if waitHidden and hiddenTries < 24 then
            hiddenTries = hiddenTries + 1
            computeSoon(5)
        end
    end
end))

-- Many quest events come at once (a turn-in, the next quest, the log): look again a moment later. A shorter wait
-- asked for while a longer one runs wins (a turn-in right after a reputation change is not held back).
local soonAt, soonToken = nil, 0
function computeSoon(delay)
    delay = delay or 0.5
    local at = GetTime() + delay
    if soonAt and soonAt <= at then return end
    soonAt = at
    soonToken = soonToken + 1
    local token = soonToken
    C_Timer.After(delay, function()
        if token ~= soonToken then return end
        soonAt = nil
        compute()
    end)
end

-- Which of the reputations quests ask for the player has reached: a change of reputation matters only when this
-- changes (UPDATE_FACTION comes with nearly every kill).
function repState()
    local parts = {}
    for key, r in pairs(repChecks) do
        if repValue(r[1]) >= r[2] then parts[#parts + 1] = key end
    end
    table.sort(parts)
    return table.concat(parts, ",")
end

---------------------------------------------------------------------------
-- A mark: its look and its tooltip (one for both maps)
---------------------------------------------------------------------------

local function itemName(id)
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
    return name or field(QDB.Item, id, "name") or ("#" .. id)
end

-- (a drop: the item's name)
local function giverName(g)
    if g.kind == 3 then return itemName(g.id) end
    if not g.name then
        g.name = field(NPC_KIND[g.kind] and QDB.Npc or QDB.Object, g.id, "name") or ("#" .. g.id)
    end
    return g.name
end

-- Who drops it: "Kolkar Bloodcharger, Kolkar Stormer, ..." (the first few).
local function droppers(g)
    local names = {}
    for _, id in ipairs(g.npcs or {}) do names[#names + 1] = field(QDB.Npc, id, "name") end
    for _, id in ipairs(g.objs or {}) do names[#names + 1] = field(QDB.Object, id, "name") end
    if #names > 4 then
        local more = #names - 4
        for i = #names, 5, -1 do names[i] = nil end
        names[#names + 1] = L.QG_MORE:format(more)
    end
    return table.concat(names, ", ")
end

-- normal over profession over repeatable over grey: the best a giver has
local RANK = { low = 1, rep = 2, prof = 3 }
local function lookOf(g)
    local best = "low"
    for _, q in ipairs(g.quests) do
        local k = (q.low and "low") or (q.prof and "prof") or (q.rep and "rep") or "normal"
        if k == "normal" then return LOOK.normal end
        if RANK[k] > RANK[best] then best = k end
    end
    return LOOK[best]
end

local function paint(tex, look)
    local ok = look.atlas and tex.SetAtlas and C_Texture and C_Texture.GetAtlasInfo
        and C_Texture.GetAtlasInfo(look.atlas) and pcall(tex.SetAtlas, tex, look.atlas)
    if not ok then
        tex:SetTexture(look.texture)
        tex:SetTexCoord(0, 1, 0, 1)
    end
    -- (the atlases have their own colours: only the orange one is greyed and tinted over its atlas)
    tex:SetDesaturated(look.grey and (not ok or look == LOOK.prof) and true or false)
    if ok and look ~= LOOK.prof then
        tex:SetVertexColor(1, 1, 1)
        return
    end
    local t = look.tint
    if t then tex:SetVertexColor(t[1], t[2], t[3]) else tex:SetVertexColor(1, 1, 1) end
end

local function questName(id)
    return (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)) or field(QDB.Quest, id, "name")
        or ("#" .. id)
end

-- A giver's quests, one line each (level coloured; a dungeon or raid quest with a skull and its place in purple).
local SKULL_ICON = "|T" .. SKULL .. ":0|t "
local function addQuestLines(tip, g)
    table.sort(g.quests, function(a, b)
        if (a.dungeon ~= nil) ~= (b.dungeon ~= nil) then return a.dungeon == nil end
        if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) > (b.level or 0) end
        return a.id < b.id
    end)
    for i, q in ipairs(g.quests) do
        if i > TIP_LINES then
            tip:AddLine(L.QG_MORE:format(#g.quests - TIP_LINES), 0.6, 0.6, 0.6)
            break
        end
        local r, gr, b = QT.difficultyRGB(q.level)
        local text = (type(q.level) == "number" and q.level > 0 and ("[%d] "):format(q.level) or "") .. questName(q.id)
        if q.dungeon then text = SKULL_ICON .. text end
        if q.prof then text = text .. " |cffff8020(" .. L.QG_PROF .. ")|r" end
        if q.rep then text = text .. " |cff73bfff(" .. L.QG_REPEAT .. ")|r" end
        if q.escort then text = text .. " |cffffb040(" .. L.QG_ESCORT .. ")|r" end
        tip:AddLine(text, r, gr, b)
        if q.dungeon then tip:AddLine("    " .. L.QG_DUNGEON:format(q.dungeon), 0.72, 0.6, 1) end
        if q.pvp then tip:AddLine("    " .. L.QG_PVP:format(q.pvp), 1, 0.45, 0.4) end
        if q.item and g.kind ~= 3 then tip:AddLine("    " .. L.QG_DROP:format(itemName(q.item)), 0.8, 0.8, 0.8) end
    end
end

local function showTip(self)
    local g = self.pin and self.pin.giver
    if not g then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(giverName(g), 1, 1, 1)
    if g.kind == 3 then GameTooltip:AddLine(L.QG_DROP_FROM:format(droppers(g)), 0.7, 0.7, 0.7, true) end
    addQuestLines(GameTooltip, g)
    GameTooltip:AddLine(L.QG_CLICK, 0.5, 0.5, 0.5)
    GameTooltip:Show()
end

local function hideTip(self)
    if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
end

local function click(self)
    local p = self.pin
    if p then QT.waypoint(p.map, p.x, p.y, giverName(p.giver)) end
end

local function makeMark(parent)
    local f = CreateFrame("Button", nil, parent)
    f.tex = f:CreateTexture(nil, "OVERLAY")
    f.tex:SetAllPoints()
    -- Small signs in the corners: a skull for a dungeon or raid quest, a sword for a quest from a drop.
    f.skull = f:CreateTexture(nil, "OVERLAY", nil, 2)
    f.skull:SetTexture(SKULL)
    f.skull:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0)
    f.sword = f:CreateTexture(nil, "OVERLAY", nil, 2)
    f.sword:SetTexture(SWORD)
    f.sword:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0)
    f:RegisterForClicks("LeftButtonUp")
    f:SetScript("OnEnter", showTip)
    f:SetScript("OnLeave", hideTip)
    f:SetScript("OnClick", click)
    return f
end

local function setMark(f, pin)
    f.pin = pin
    local g = pin.giver
    local look = lookOf(g)
    if f.look ~= look then
        f.look = look
        paint(f.tex, look)
    end
    -- The signs: a third of the mark, whatever its size (set after the mark's own size).
    local s = (f:GetWidth() or 0) / 3
    if s <= 0 then s = 4 end
    f.skull:SetSize(s, s)
    f.sword:SetSize(s, s)
    f.skull:SetShown(g.dungeon and true or false)
    f.sword:SetShown(g.kind >= 3)
end


local drawMap, drawMini -- (set up at login)
local giversLayer = {
    on = mapOn, miniOn = miniOn, ref = "QuestTrackerProGivers", make = makeMark, set = setMark,
    byMap = function() return byMap end, gen = function() return generation end,
    menu = {
        id = "questGivers",
        label = L.QG_TITLE,
        icon = "Interface\\GossipFrame\\AvailableQuestIcon",
        get = function() return settings().questGivers and true or false end,
        set = function(v)
            if ns.QT_SettingChanged then
                ns.QT_SettingChanged("questGivers", v and true or false)
            else
                settings().questGivers = v and true or false
                ns.QG_Refresh()
            end
        end,
    },
}

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local shownGeneration = 0
onChange = function()
    if drawMap then drawMap() end
    if drawMini then drawMini(true) end
    -- A new set of givers: the tracker's "On the way" section looks again.
    if pickupOn() and generation ~= shownGeneration and ns.QT_Refresh then
        shownGeneration = generation
        ns.QT_Refresh()
    end
end

-- The givers with a quest the player can take now, marked on map mapID: { { map, x, y (percent), giver = { kind
-- (1 NPC, 2 object, 3 item drop), id, quests = { { id, level, low, rep, prof, dungeon, pvp, escort } } } } }
-- (nil when none), and the generation of that set (it goes up with every new one).
function ns.QG_OnMap(mapID)
    return byMap[mapID], generation
end

-- Every map's givers (mapID -> the list above), and the generation ("Where next" in Next.lua).
function ns.QG_All()
    return byMap, generation
end

-- The quest marker on nameplates (QuestProgress.lua): an escort quest (by its ID), and an NPC with an escort quest
-- the player can take. One table read each.
function ns.QG_IsEscortQuest(questID)
    return isEscort(questID)
end
function ns.QG_EscortGiver(npcID)
    local g = giverIndex["1:" .. npcID]
    return g ~= nil and g.escort and true or false
end

-- A setting changed (our page, the setup guide, the Questie choice, OpenMap's menu).
function ns.QG_Refresh()
    computeSoon(0.1)
    onChange()
end

-- The mouse on an NPC (or a mob whose drop starts a quest): the quests it has for the player.
local function setupTooltips()
    local done = {}
    local function secret(v)
        return issecretvalue and issecretvalue(v) or false
    end
    local function onUnit(tip)
        if done[tip] or not tipsOn() or not next(giverIndex) then return end
        local _, unit = tip:GetUnit()
        if not unit or secret(unit) then return end
        local guid = UnitGUID(unit)
        if not guid or secret(guid) then return end
        local kind, _, _, _, _, npc = strsplit("-", guid)
        if kind ~= "Creature" and kind ~= "Vehicle" then return end
        local id = tonumber(npc)
        if not id then return end
        local gives, drops = giverIndex["1:" .. id], giverIndex["d:" .. id]
        if not (gives or drops) then return end
        done[tip] = true
        if gives then
            tip:AddLine(L.QG_TIP_GIVES, 1, 0.82, 0)
            addQuestLines(tip, gives)
        end
        if drops then
            for _, dg in ipairs(drops) do
                tip:AddLine(L.QG_TIP_DROPS:format(itemName(dg.id)), 1, 0.82, 0)
                addQuestLines(tip, dg)
            end
        end
        tip:Show()
    end
    GameTooltip:HookScript("OnTooltipCleared", function(self) done[self] = nil end)
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tip)
            if tip == GameTooltip then onUnit(tip) end
        end)
    else
        GameTooltip:HookScript("OnTooltipSetUnit", onUnit)
    end
end

---------------------------------------------------------------------------
-- Escort quests: their NPC walks off with whoever takes the quest and comes back minutes later, separately on
-- every layer. Standing at the start of one the player can take: say whether the NPC is in sight (take it now) or
-- not (someone on this layer may be on the escort: wait or change layer). "In sight" is the target, focus,
-- mouseover or a nameplate: with friendly nameplates off the NPC may stand there unseen, so the "not in sight"
-- alert only says to look. Once per visit: walking ESCORT_AWAY yards off lets it be said again.
---------------------------------------------------------------------------

local ESCORT_NEAR = 80      -- yards from one of the NPC's spawns: the player is at the start
local ESCORT_AWAY = 250     -- yards: the visit is over
local ESCORT_TICK = 1       -- seconds between checks
local ESCORT_WAIT = 6       -- seconds at the start without seeing the NPC before saying so
local ESCORT_ICON = "Interface\\GossipFrame\\AvailableQuestIcon"

local escortList, escortGen -- { { giver, pts = { { cont, wx, wy } } } } for the givers of this generation
local escortVisit = {}      -- NPC ID -> { at = arrival time, said = "here" / "away" }

local function escortGivers()
    if escortGen == generation then return escortList end
    escortGen, escortList = generation, {}
    for key, g in pairs(giverIndex) do
        if g.escort and g.kind == 1 and key == "1:" .. g.id then
            local pts = {}
            for _, p in ipairs(placesOf(true, g.id)) do
                local cont, wx, wy = QT.toWorld(p.map, p.x, p.y)
                if cont then pts[#pts + 1] = { cont = cont, wx = wx, wy = wy } end
            end
            if pts[1] then escortList[#escortList + 1] = { giver = g, pts = pts } end
        end
    end
    return escortList
end

local function sayEscort(g, here)
    local names = {}
    for _, q in ipairs(g.quests) do
        if q.escort then names[#names + 1] = questName(q.id) end
    end
    local quests, npc = table.concat(names, ", "), giverName(g)
    local msg = (here and L.QG_ESCORT_HERE or L.QG_ESCORT_AWAY):format(npc)
    local sub = (here and L.QG_ESCORT_HERE_SUB or L.QG_ESCORT_AWAY_SUB):format(quests)
    if QT.showAlert then QT.showAlert(msg, g.id and { npc = g.id } or ESCORT_ICON, false, sub) end
    DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99Monra - Quest Buddy|r: " .. msg .. " " .. sub)
end

local escortPosBuf = {}
local function escortTick()
    if not escortOn() or not next(giverIndex) or IsInInstance() then return end
    local list = escortGivers()
    if #list == 0 then return end
    local p = QT.playerPos(escortPosBuf)
    if not (p and p.cont and p.wx) then return end
    local now, seen = GetTime(), nil
    for _, e in ipairs(list) do
        local best
        for _, q in ipairs(e.pts) do
            if q.cont == p.cont then
                local dx, dy = q.wx - p.wx, q.wy - p.wy
                local d = dx * dx + dy * dy
                if not best or d < best then best = d end
            end
        end
        local id = e.giver.id
        local visit = escortVisit[id]
        if best and best <= ESCORT_NEAR * ESCORT_NEAR then
            if not visit then
                visit = { at = now }
                escortVisit[id] = visit
            end
            if not seen then
                seen = {}
                for _, n in ipairs(QT.nearbyNpcs and QT.nearbyNpcs() or {}) do seen[n.id] = true end
            end
            if seen[id] then
                if visit.said ~= "here" then
                    visit.said = "here"
                    sayEscort(e.giver, true)
                end
            elseif not visit.said and now - visit.at >= ESCORT_WAIT then
                visit.said = "away"
                sayEscort(e.giver, false)
            end
        elseif visit and (not best or best > ESCORT_AWAY * ESCORT_AWAY) then
            escortVisit[id] = nil
        end
    end
end

local repPending = false
local turnInToken = 0
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", perfed("quest givers events", function(self, event)
    if event == "PLAYER_LOGIN" then
        drawMap = ns.MapLayer.world(giversLayer)
        drawMini = ns.MapLayer.mini(giversLayer)
        setupTooltips()
        C_Timer.NewTicker(ESCORT_TICK, perfed("escort check", escortTick))
        for _, name in ipairs({ "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "PLAYER_LEVEL_UP",
            "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "UPDATE_FACTION", "SKILL_LINES_CHANGED",
            "LEARNED_SPELL_IN_TAB" }) do
            pcall(self.RegisterEvent, self, name)
        end
        -- After the tracker's own start (its race and class flags) and the login rush.
        computeSoon(3)
        return
    end
    if event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
        if drawMini then drawMini(true) end
        return
    end
    if event == "QUEST_TURNED_IN" then
        computeSoon(0.5)
        local isLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
        if _G.QuestieLoader ~= nil and (not isLoaded or isLoaded("Questie")) then
            turnInToken = turnInToken + 1
            local token = turnInToken
            C_Timer.After(4, function()
                if token == turnInToken then computeSoon(0.1) end
            end)
        end
        return
    end
    if event == "UPDATE_FACTION" then
        -- (with nearly every kill: only a reputation some quest asks for, reached or lost, counts)
        if repPending or not candidates then return end
        repPending = true
        C_Timer.After(1, function()
            repPending = false
            local state = repState()
            if state ~= lastRep then
                lastRep = state
                computeSoon(1)
            end
        end)
        return
    end
    if event == "SKILL_LINES_CHANGED" then
        -- Weapon and defense skills go up in fights and open no quest: professions go up out of combat.
        if UnitAffectingCombat("player") then return end
        computeSoon(5)
        return
    end
    if event == "LEARNED_SPELL_IN_TAB" then
        computeSoon(5)
        return
    end
    computeSoon(0.5)
end))
