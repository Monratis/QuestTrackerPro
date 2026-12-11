-- Quest Tracker Pro, tracker: The Forever Dungeon Journal's quest guide (optional addon).
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, field = S.QDB, S.field

---------------------------------------------------------------------------
-- Dungeon Journal (ForeverDungeonJournal, optional): its hand-written quest guide - what exactly to do, notes,
-- warnings, where to pick the quest up and turn it in. Checked by its author against Wowhead, Icy Veins and the
-- game, so it is preferred over anything derived here. Read straight from its data tables.
---------------------------------------------------------------------------

local function journal()
    local fdj = _G.ForeverDungeonJournal_NS
    if type(fdj) == "table" and type(fdj.DB) == "table" then return fdj end
    return nil
end

local journalQuest
do
local journalIndex -- questID -> { dungeon = journal dungeon key or nil, q = entry }
function journalQuest(questID)
    local fdj = journal()
    if not fdj then return nil end
    if not journalIndex then
        journalIndex = {}
        for dungeon, d in pairs(fdj.DB) do
            if type(d) == "table" and type(d.quests) == "table" then
                for _, q in ipairs(d.quests) do
                    if type(q) == "table" and q.id and not journalIndex[q.id] then
                        journalIndex[q.id] = { dungeon = dungeon, q = q }
                    end
                end
            end
        end
        -- Steps of the chains leading to dungeon quests (often done outside the dungeon).
        if type(fdj.QUEST_PREREQ_DETAILS) == "table" then
            for id, q in pairs(fdj.QUEST_PREREQ_DETAILS) do
                if type(q) == "table" and not journalIndex[id] then journalIndex[id] = { q = q } end
            end
        end
    end
    return journalIndex[questID]
end
end
C.journalQuest = journalQuest

-- A boss: the journal's boss list, else QuestieDB's rank 3. The database alone is not enough: it comes from the
-- classic data, where most dungeon bosses are plain elites (rank 1).
do
local journalBosses
function C.isNativeBoss(npc)
    if not npc then return false end
    if not journalBosses then
        journalBosses = {}
        local fdj = journal()
        for _, d in pairs(fdj and fdj.DB or {}) do
            for _, b in ipairs(type(d) == "table" and type(d.bosses) == "table" and d.bosses or {}) do
                if type(b) == "table" and b.npcID then journalBosses[b.npcID] = true end
            end
        end
    end
    return journalBosses[npc] == true or field(QDB.Npc, npc, "rank") == 3
end
end

C.isBoss = function(npc)
    if C.isNativeBoss(npc) then return true end
    local wwt = _G.WhoWonThatAPI
    if type(wwt) == "table" and type(wwt.IsBossNPC) == "function" then
        local ok, boss = pcall(wwt.IsBossNPC, npc)
        if ok and boss then return true end
    end
    return false
end

-- One text field of a journal quest, in the client's language when the journal has it translated.
local function journalText(questID, entry, key)
    local fdj = journal()
    local loc = fdj and type(fdj.ContentLocales) == "table" and fdj.ContentLocales[GetLocale()]
    local quests = type(loc) == "table" and loc.quests
    local t = type(quests) == "table" and quests[questID]
    local text = (type(t) == "table" and t[key]) or entry.q[key]
    if type(text) == "string" and text ~= "" then return text end
    return nil
end

-- An item reference in the journal: { itemID, name, count, how to get it }.
local function journalItem(ref)
    if type(ref) ~= "table" or not ref[2] then return nil end
    return ref[4] and (ref[2] .. " - " .. ref[4]) or ref[2]
end

local function openJournal(questID)
    local entry = journalQuest(questID)
    local fdj = journal()
    if not (entry and entry.dungeon and fdj and type(fdj.OpenQuestPage) == "function") then return false end
    if InCombatLockdown() then return false end
    pcall(fdj.OpenQuestPage, entry.dungeon, questID)
    return true
end

-- A journal map point { mapID, x, y (0-1), label } as a TomTom waypoint.
local function journalWaypoint(point, title)
    local tom = _G.TomTom
    if not (tom and tom.AddWaypoint and type(point) == "table" and point.mapID and point.x) then return false end
    tom:AddWaypoint(point.mapID, point.x, point.y, { title = point.label or title, from = L.QT_TITLE, crazy = true })
    return true
end

local function journalStartPoint(questID)
    local fdj = journal()
    local maps = fdj and fdj.QUEST_START_MAPS
    local point = type(maps) == "table" and maps[questID]
    if point then return point end
    local entry = journalQuest(questID)
    return entry and (entry.q.startMap or entry.q.map)
end

-- A dungeon quest still to be taken (a row of C.dungeonPlan): a waypoint where to get it - the giver (the journal's
-- point, else the database's), or the dungeon's entrance for one picked up inside.
-- C.goThere: defined in Tracker/GoThere.lua (Waypoints)
function C.goTake(r)
    -- On the way (Route.lua): the giver the detour was measured to.
    if r.pickup and r.map and r.x then
        C.waypoint(r.map, r.x, r.y, (r.giver or "?") .. " - " .. (r.name or ""))
        ns.say(L.QT_GO_POINT:format(r.giver or r.name or "?"))
        return
    end
    local fdj = journal()
    local d = r.dungeon and fdj and fdj.DB[r.dungeon]
    local toEntrance = r.inside and not r.here and type(d) == "table" and type(d.entrance) == "table"
    local point = toEntrance and d.entrance or journalStartPoint(r.id)
    if point and journalWaypoint(point, r.name) then
        ns.say(L.QT_GO_POINT:format(point.label or r.name))
        return
    end
    if point and point.mapID and point.x and C_Map and C_Map.SetUserWaypoint and UiMapPoint then
        local ok = pcall(C_Map.SetUserWaypoint, UiMapPoint.CreateFromCoordinates(point.mapID, point.x, point.y))
        if ok then
            if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
                pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true)
            end
            ns.say(L.QT_GO_POINT:format(point.label or r.name))
            return
        end
    end
    C.goThere(r.id, "giver", r.name)
end

-- For the Tracker/ files after this one.
S.journal, S.journalItem, S.journalQuest, S.journalStartPoint, S.journalText, S.journalWaypoint = journal, journalItem, journalQuest, journalStartPoint, journalText, journalWaypoint
S.openJournal = openJournal
