-- Quest Tracker Pro, tracker: Auto share of quests with the party: dungeon quests on entering a dungeon, and in the
-- open world the zone's quests a party member standing with us does not have.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local areaName, dbError, finisherAreas, here, journal, journalQuest = S.areaName, S.dbError, S.finisherAreas, S.here, S.journal, S.journalQuest
local logQuestHere, readHere, readLog, settings = S.logQuestHere, S.readHere, S.readLog, S.settings
local QDB, field, playerPos = S.QDB, S.field, S.playerPos

---------------------------------------------------------------------------
-- Auto share dungeon quests: on entering a dungeon in a party, shares the
-- pushable quests in the log that are to be done in this dungeon.
---------------------------------------------------------------------------

-- From this many players the zone's quests are not handed out (a pop-up per quest and member).
local BIG_PARTY = 4
-- Yards: a member this close gets the quest being done.
local RANGE = 30
-- Yards: with no objective counted up lately, the quest being done is the one with something left to do this close.
local NEARBY = 100
-- Yards: the quest that counted up lately is no longer "being done" once its objectives are this far away.
local DOING_AWAY = 150

function C.setupAutoShare()
    local currentDungeonKey
    local shared = {}
    local offeredByParty = {}
    local runToken = 0
    local waitingCombat = false
    -- What the next run shares: everything (on entering the dungeon) or only the quests just picked up.
    local pendingAll = false
    local pendingIds = {}
    -- Party members by GUID: someone new joins inside the dungeon -> everything is shared again once they are near
    -- (a quest is only shared with those close by).
    local members = {}          -- GUID -> true: in the party at the last look
    local arriving = {}         -- GUID -> unit token: new, not near yet
    local arriveTicker

    local function inDungeonParty()
        if not IsInGroup() or IsInRaid() then return false end
        local inInstance, instanceType = IsInInstance()
        return inInstance and instanceType == "party"
    end

    local function dungeonKey()
        local instanceID = select(8, GetInstanceInfo())
        return (instanceID and instanceID ~= 0 and instanceID) or here.area or here.instanceName or here.zoneText
    end

    local function questLogIndex(questID)
        return (C_QuestLog and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(questID))
            or (GetQuestLogIndexByID and GetQuestLogIndexByID(questID))
    end

    local function withSelectedQuest(questID, logIndex, fn)
        local prev = C_QuestLog and C_QuestLog.GetSelectedQuest and C_QuestLog.GetSelectedQuest()
        local prevIdx = GetQuestLogSelection and GetQuestLogSelection()
        if C_QuestLog and C_QuestLog.SetSelectedQuest then
            C_QuestLog.SetSelectedQuest(questID)
        elseif SelectQuestLogEntry and logIndex and logIndex > 0 then
            SelectQuestLogEntry(logIndex)
        end
        local ok, res = pcall(fn, logIndex)
        if prev and prev ~= 0 and C_QuestLog and C_QuestLog.SetSelectedQuest then
            C_QuestLog.SetSelectedQuest(prev)
        elseif prevIdx and prevIdx > 0 and SelectQuestLogEntry then
            SelectQuestLogEntry(prevIdx)
        end
        return ok, res
    end

    local function isPushable(questID, logIndex)
        if C_QuestLog and C_QuestLog.IsPushableQuest then
            local ok, pushable = pcall(C_QuestLog.IsPushableQuest, questID)
            if ok then return pushable == true end
        end
        if GetQuestLogPushable and logIndex and logIndex > 0 then
            local ok, pushable = withSelectedQuest(questID, logIndex, GetQuestLogPushable)
            if ok then return pushable and true or false end
        end
        return false
    end

    local function pushQuest(questID, logIndex)
        if not QuestLogPushQuest or InCombatLockdown() then return false end
        if not logIndex or logIndex == 0 then return false end
        return withSelectedQuest(questID, logIndex, function(idx)
            QuestLogPushQuest(idx)
        end)
    end

    local function greenRange(unit, level)
        if UnitQuestTrivialLevelRange then
            local ok, r = pcall(UnitQuestTrivialLevelRange, unit)
            if ok and type(r) == "number" and not (issecretvalue and issecretvalue(r)) then return r end
        end
        local pl = UnitLevel and UnitLevel("player")
        if issecretvalue and issecretvalue(pl) then pl = nil end
        if type(pl) == "number" and pl > 0 and math.abs(pl - level) <= 2 then
            return (ns.QuestTrivialRange and ns.QuestTrivialRange())
                or (GetQuestGreenRange and GetQuestGreenRange()) or 8
        end
        if level <= 5 then return 5 end
        if level <= 39 then return 5 + math.floor(level / 10) end
        return math.min(12, 1 + math.floor(level / 5))
    end

    -- A quest too low for the member to be worth anything (grey for them): never auto-shared to them.
    local function trivial(unit, id, info)
        local ql = field(QDB.Quest, id, "questLevel")
        if type(ql) ~= "number" or ql <= 0 then
            ql = info and (info.level or info.difficultyLevel)
        end
        local level = UnitLevel(unit)
        if issecretvalue and (issecretvalue(level) or issecretvalue(ql)) then return false end
        if type(ql) ~= "number" or ql <= 0 or type(level) ~= "number" or level <= 0 then return false end
        return level - ql > greenRange(unit, level)
    end

    local function allows(mask, n)
        if type(mask) ~= "number" or mask == 0 or not n then return true end
        return mask % (2 * n) >= n
    end

    -- Level, race and class as the database has them (what else they still need, the game tells).
    local function canTake(unit, id)
        local minLevel, level = field(QDB.Quest, id, "requiredLevel"), UnitLevel(unit)
        if issecretvalue and (issecretvalue(level) or issecretvalue(minLevel)) then return false end
        if type(minLevel) == "number" and type(level) == "number" and level > 0 and level < minLevel then return false end
        local raceID = UnitRace and select(3, UnitRace(unit))
        local classID = select(3, UnitClass(unit))
        if issecretvalue and (issecretvalue(raceID) or issecretvalue(classID)) then return false end
        local raceMask = raceID and ((QDB.Enum and QDB.Enum.raceMaskById and QDB.Enum.raceMaskById[raceID])
            or 2 ^ (raceID - 1))
        return allows(field(QDB.Quest, id, "requiredRaces"), raceMask)
            and allows(field(QDB.Quest, id, "requiredClasses"), classID and 2 ^ (classID - 1))
    end

    -- The member is on (or has the log entry of) a quest that excludes this one (a rival quest or its other
    -- half of an exclusive pair): taking this would be refused or cost them the other.
    local function excluded(unit, id)
        local list = field(QDB.Quest, id, "exclusiveTo")
        if type(list) ~= "table" then return false end
        for _, other in ipairs(list) do
            local ok, on = pcall(C_QuestLog.IsUnitOnQuest, unit, other)
            if ok and on == true then return true end
        end
        return false
    end

    -- True when any visible connected party member who lacks the quest and could take it would see it as grey.
    local function greyForParty(id, info)
        local canCheck = C_QuestLog and C_QuestLog.IsUnitOnQuest
        for i = 1, 4 do
            local unit = "party" .. i
            if UnitExists(unit) and UnitIsConnected(unit) and UnitIsVisible(unit) then
                local on
                if canCheck then
                    local ok, v = pcall(C_QuestLog.IsUnitOnQuest, unit, id)
                    if ok then on = v end
                end
                if on ~= true then
                    local finished = ns.Together and ns.Together.Finished(id, UnitName(unit), on)
                    if not finished and canTake(unit, id) and not excluded(unit, id) and trivial(unit, id, info) then
                        return true
                    end
                end
            end
        end
        return false
    end

    local function collectQuests()
        readHere()
        local a = here.area
        local fdj = journal()
        local cur = C.currentJournalDungeon and C.currentJournalDungeon()
        local list = {}
        for _, e in ipairs(readLog()) do
            local id = e.id
            if id and not shared[id] and (pendingAll or pendingIds[id]) then
                e.complete = C_QuestLog.IsComplete and C_QuestLog.IsComplete(id) and true or false
                local entry = cur and journalQuest(id)
                local turnInInside = entry and entry.dungeon == cur and fdj and fdj.TurnInInsideDungeon
                    and fdj.TurnInInsideDungeon(entry.q.turnin, entry.dungeon)
                -- Only quests with work left in this dungeon (open objectives, or turn-in inside).
                local doHere = not e.complete or (a and finisherAreas(id)[a]) or turnInInside
                if doHere and logQuestHere(e) and isPushable(id, e.index) and not greyForParty(id, e.info) then
                    list[#list + 1] = { id = id, title = e.info and e.info.title or ("#" .. id) }
                end
            end
        end
        return list
    end

    local function runShare()
        if dbError or not settings().autoShareDungeon or not QuestLogPushQuest then return end
        if not inDungeonParty() then return end
        if InCombatLockdown() then
            waitingCombat = true
            return
        end
        waitingCombat = false
        local list = collectQuests()
        if #list == 0 then
            pendingAll = false
            wipe(pendingIds)
            return
        end
        local token = runToken
        local dungeonName = here.area and areaName(here.area) or here.instanceName or areaName(nil)
        local pushed = {}
        local function finishSay()
            if #pushed > 0 then
                ns.say(L.QT_SHARED_DUNGEON:format(dungeonName, table.concat(pushed, ", ")))
            end
        end
        local function step(i)
            if token ~= runToken then
                finishSay()
                return
            end
            if dbError or not settings().autoShareDungeon or not inDungeonParty() then
                finishSay()
                return
            end
            if InCombatLockdown() then
                waitingCombat = true
                finishSay()
                return
            end
            local q = list[i]
            if not q then
                finishSay()
                return
            end
            if not shared[q.id] then
                local idx = questLogIndex(q.id)
                if idx and idx > 0 and isPushable(q.id, idx) and pushQuest(q.id, idx) then
                    shared[q.id] = true
                    pushed[#pushed + 1] = q.title
                end
            end
            pendingIds[q.id] = nil
            if i < #list then
                C_Timer.After(0.8, function() step(i + 1) end)
            else
                pendingAll = false
                wipe(pendingIds)
                finishSay()
            end
        end
        step(1)
    end

    -- questID: share only that one (just picked up); nil: everything not shared yet (entering the dungeon). A run
    -- cut short (a newer one, combat) leaves the rest pending for the next.
    local function scheduleShare(delay, questID)
        if dbError or not settings().autoShareDungeon then return end
        if not inDungeonParty() then return end
        if questID then pendingIds[questID] = true else pendingAll = true end
        runToken = runToken + 1
        local token = runToken
        C_Timer.After(delay or 2.5, function()
            if token ~= runToken then return end
            runShare()
        end)
    end

    local function partyGuids()
        local out = {}
        for i = 1, 4 do
            local unit = "party" .. i
            local guid = UnitExists(unit) and UnitGUID(unit)
            if not (issecretvalue and issecretvalue(guid)) and guid then out[guid] = unit end
        end
        return out
    end

    local function checkArrivals()
        if not inDungeonParty() or not next(arriving) then
            wipe(arriving)
            if arriveTicker then
                arriveTicker:Cancel()
                arriveTicker = nil
            end
            return
        end
        local now = partyGuids()
        local came = false
        for guid in pairs(arriving) do
            local unit = now[guid]
            if not unit then
                arriving[guid] = nil
            elseif UnitIsVisible(unit) and UnitIsConnected(unit) and not UnitIsDeadOrGhost(unit) then
                arriving[guid] = nil
                came = true
            end
        end
        if came then
            -- They have none of our quests yet: share all again (the others get "already on it").
            wipe(shared)
            scheduleShare(1.5)
        end
        if not next(arriving) and arriveTicker then
            arriveTicker:Cancel()
            arriveTicker = nil
        end
    end

    -- The party changed: remember who is in it; a new member while we are in the dungeon is waited for.
    local function onRoster()
        local inside = inDungeonParty() and settings().autoShareDungeon and not dbError
        if not inside and not next(members) and not next(arriving) then return end
        local now = partyGuids()
        for guid, unit in pairs(now) do
            if not members[guid] and inside then arriving[guid] = unit end
        end
        wipe(members)
        for guid in pairs(now) do members[guid] = true end
        if next(arriving) then
            checkArrivals()
            if next(arriving) and not arriveTicker then arriveTicker = C_Timer.NewTicker(3, perfed("auto share arrivals", checkArrivals)) end
        end
    end

    local function onAreaEvent(isInitialLogin, isReloadingUi)
        readHere()
        local inInstance, instanceType = IsInInstance()
        if not (inInstance and instanceType == "party") then
            runToken = runToken + 1
            waitingCombat = false
            pendingAll = false
            wipe(pendingIds)
            -- Preserve shared state across corpse runs until the player is back outside alive.
            if not UnitIsDeadOrGhost("player") then
                currentDungeonKey = nil
                wipe(shared)
                wipe(offeredByParty)
            end
            return
        end
        local key = dungeonKey()
        if key ~= currentDungeonKey then
            currentDungeonKey = key
            wipe(shared)
        end
        -- Those already in the party when we come in are not new.
        wipe(members)
        for guid in pairs(partyGuids()) do members[guid] = true end
        if isInitialLogin or isReloadingUi then return end
        scheduleShare(2.5)
    end

    ---------------------------------------------------------------------------
    -- Open world: a member who comes within RANGE and lacks the quest being done gets it, and only that one. Once per
    -- quest and member, never one they cannot take, and not the very moment we took it (they are likely talking to
    -- the same NPC).
    ---------------------------------------------------------------------------
    do
        local TICK = 2     -- seconds between two looks
        local ANSWER = 20  -- seconds the member gets to take a shared quest before the next one
        local FRESH = 12   -- seconds a quest just taken from an NPC waits
        local offered = {}   -- questID -> { [GUID] = true }: offered already (or they were there when we got it)
        local fresh = {}     -- questID -> GetTime() from which it may be shared
        local fromParty = {} -- questID -> true: its window was opened by a player's share
        local waiting        -- { id, units, guids, till }: the last share, not answered yet
        local GAP = 10       -- seconds between two shares, whoever they go to (no pop-up after pop-up)
        local MUTE = 600     -- seconds a member who let a share pass is left alone
        local lastShare = 0
        local mutedTill = {} -- GUID -> GetTime() until which they get none

        local function active()
            return not dbError and settings().autoShareZone and QuestLogPushQuest and IsInGroup() and not IsInRaid()
                and GetNumGroupMembers() < BIG_PARTY and not IsInInstance()
        end

        -- A member close enough to get a share: in sight and within RANGE (as well as the game can tell).
        -- Same zone map as we are in (unknown on either side: not held against them).
        local function sameZone(unit)
            if not (C_Map and C_Map.GetBestMapForUnit) then return true end
            local ok1, mine = pcall(C_Map.GetBestMapForUnit, "player")
            local ok2, theirs = pcall(C_Map.GetBestMapForUnit, unit)
            if not (ok1 and ok2) or type(mine) ~= "number" or type(theirs) ~= "number" then return true end
            if issecretvalue and (issecretvalue(mine) or issecretvalue(theirs)) then return true end
            return mine == theirs
        end

        local function close(unit)
            if not (UnitIsVisible(unit) and UnitIsConnected(unit)) or UnitIsDeadOrGhost(unit) then return false end
            if not sameZone(unit) then return false end
            if UnitDistanceSquared then
                local squared, checked = UnitDistanceSquared(unit)
                if not (issecretvalue and (issecretvalue(squared) or issecretvalue(checked))) and checked then
                    return squared <= RANGE * RANGE
                end
            end
            if UnitInRange then
                local inRange, checked = UnitInRange(unit)
                if issecretvalue and (issecretvalue(inRange) or issecretvalue(checked)) then return false end
                if checked then return inRange and true or false end
            end
            -- The game cannot tell: from the map positions (same zone map, in yards), else not close.
            if C_Map and C_Map.GetPlayerMapPosition and C_Map.GetWorldPosFromMapPos then
                local ok, d = pcall(function()
                    local map = C_Map.GetBestMapForUnit("player")
                    local a, b = C_Map.GetPlayerMapPosition(map, "player"), C_Map.GetPlayerMapPosition(map, unit)
                    if not (map and a and b) then return nil end
                    local _, wa = C_Map.GetWorldPosFromMapPos(map, a)
                    local _, wb = C_Map.GetWorldPosFromMapPos(map, b)
                    if not (wa and wb) then return nil end
                    return (wa.x - wb.x) ^ 2 + (wa.y - wb.y) ^ 2
                end)
                if ok and type(d) == "number" then return d <= RANGE * RANGE end
            end
            return not (UnitDistanceSquared or UnitInRange)
        end

        local function lacks(unit, id)
            if not (C_QuestLog and C_QuestLog.IsUnitOnQuest) then return false end
            local ok, on = pcall(C_QuestLog.IsUnitOnQuest, unit, id)
            return ok and on == false
        end

        -- The quest being done: the one that counted up last, else the closest one with something left to do.
        local function current(pos)
            local list = readLog()
            local open = {}
            for _, e in ipairs(list) do
                if C.noteProgress then C.noteProgress(e.id) end
                if not (C_QuestLog.IsComplete and C_QuestLog.IsComplete(e.id)) then open[#open + 1] = e end
            end
            local doing = C.doing and C.doing()
            for _, e in ipairs(open) do
                if e.id == doing then
                    -- It counted up lately, but not if we have moved far from its objectives since.
                    local d = pos and C.questDistance and C.questDistance(e.id, "objective", pos)
                    if not (d and d > DOING_AWAY) then return e end
                end
            end
            local best, least
            for _, e in ipairs(open) do
                local d = pos and C.questDistance and C.questDistance(e.id, "objective", pos)
                if d and d <= NEARBY and (not least or d < least) then best, least = e, d end
            end
            return best
        end

        local function tick()
            if not active() or InCombatLockdown() or UnitIsDeadOrGhost("player") or C.onTaxi() then return end
            local members = {}
            for guid, unit in pairs(partyGuids()) do
                if close(unit) and GetTime() >= (mutedTill[guid] or 0) then
                    members[#members + 1] = { guid = guid, unit = unit }
                end
            end
            local now = GetTime()
            if waiting then
                local open
                for _, unit in ipairs(waiting.units) do
                    if lacks(unit, waiting.id) then open = true end
                end
                if open and now < waiting.till then return end
                -- Whoever still lacks it let it pass (declined or ignored): they are left alone for a while.
                for i, unit in ipairs(waiting.units) do
                    local guid = waiting.guids[i]
                    if partyGuids()[guid] == unit and lacks(unit, waiting.id) then
                        mutedTill[guid] = now + MUTE
                    end
                end
                waiting = nil
            end
            if not members[1] or now - lastShare < GAP then return end
            table.sort(members, function(x, y) return x.unit < y.unit end)
            readHere()
            local e = current(playerPos())
            local id = e and e.id
            if not id or now < (fresh[id] or 0) then return end
            -- Only a quest of the zone we stand in (its objectives or turn-in here), not one carried from elsewhere.
            if not logQuestHere(e) then return end
            -- QuestLogPushQuest pushes to every nearby member: not at all when it is grey for one who lacks it.
            for _, unit in pairs(partyGuids()) do
                -- Only call Together.Finished after lacks() confirms IsUnitOnQuest == false.
                if UnitIsVisible(unit) and lacks(unit, id) and canTake(unit, id) and not excluded(unit, id)
                    and trivial(unit, id, e.info) and not (ns.Together and ns.Together.Finished(id, UnitName(unit), false)) then
                    return
                end
            end
            local to = {}
            for _, m in ipairs(members) do
                -- A member seen on the quest earlier who is not on it now has done it: not offered again.
                local ok, on = pcall(C_QuestLog.IsUnitOnQuest, m.unit, id)
                if not ok then on = nil end
                local finished = ns.Together and ns.Together.Finished(id, UnitName(m.unit), on)
                if not finished and not (offered[id] and offered[id][m.guid]) and lacks(m.unit, id)
                    and canTake(m.unit, id) and not trivial(m.unit, id, e.info) and not excluded(m.unit, id) then
                    to[#to + 1] = m
                end
            end
            if not to[1] then return end
            local idx = questLogIndex(id)
            if not (idx and idx > 0 and isPushable(id, idx) and pushQuest(id, idx)) then return end
            offered[id] = offered[id] or {}
            local names, units, guids = {}, {}, {}
            for _, m in ipairs(to) do
                offered[id][m.guid] = true
                local name = UnitName(m.unit)
                if issecretvalue and issecretvalue(name) then name = nil end
                names[#names + 1] = name or "?"
                units[#units + 1] = m.unit
                guids[#guids + 1] = m.guid
            end
            lastShare = now
            waiting = { id = id, units = units, guids = guids, till = now + ANSWER }
            if ns.Together then ns.Together.Pushed(id) end
            ns.say(L.QT_SHARED_WITH:format(table.concat(names, ", "), e.info and e.info.title or ("#" .. id)))
        end

        local z = CreateFrame("Frame")
        for _, name in ipairs({ "QUEST_DETAIL", "QUEST_ACCEPTED", "GROUP_ROSTER_UPDATE" }) do
            pcall(z.RegisterEvent, z, name)
        end
        z:SetScript("OnEvent", perfed("auto share zone", function(_, event, arg1, arg2)
            if event == "QUEST_DETAIL" then
                local id = GetQuestID and GetQuestID()
                if id and id ~= 0 then fromParty[id] = UnitIsPlayer and UnitIsPlayer("questnpc") or nil end
            elseif event == "QUEST_ACCEPTED" then
                local id = type(arg2) == "number" and arg2 or (type(arg1) == "number" and arg1 or nil)
                if not id then return end
                if fromParty[id] then
                    -- Shared to us: those here got the same offer. Whoever joins later still gets it from us.
                    fromParty[id] = nil
                    offered[id] = offered[id] or {}
                    for guid, unit in pairs(partyGuids()) do
                        if close(unit) then offered[id][guid] = true end
                    end
                else
                    fresh[id] = GetTime() + FRESH
                end
            else
                -- (someone may have just joined next to us: looked at right away)
                if C_Timer and C_Timer.After then C_Timer.After(1, tick) end
                -- Who left is offered everything again when back.
                local here = partyGuids()
                for _, guids in pairs(offered) do
                    for guid in pairs(guids) do
                        if not here[guid] then guids[guid] = nil end
                    end
                end
            end
        end))
        if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(TICK, perfed("auto share tick", tick)) end
    end

    local f = CreateFrame("Frame")
    for _, name in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_REGEN_ENABLED",
        "PLAYER_UNGHOST", "PLAYER_ALIVE", "QUEST_ACCEPT_CONFIRM", "QUEST_ACCEPTED", "GROUP_ROSTER_UPDATE" }) do
        pcall(f.RegisterEvent, f, name)
    end
    f:SetScript("OnEvent", perfed("auto share events", function(_, event, arg1, arg2)
        if event == "PLAYER_ENTERING_WORLD" then
            onAreaEvent(arg1, arg2)
        elseif event == "ZONE_CHANGED_NEW_AREA" then
            local inInstance, instanceType = IsInInstance()
            if not (inInstance and instanceType == "party") then
                onAreaEvent(false, false)
            else
                readHere()
                if dungeonKey() ~= currentDungeonKey then
                    onAreaEvent(false, false)
                end
            end
        elseif event == "GROUP_ROSTER_UPDATE" then
            onRoster()
        elseif event == "QUEST_ACCEPT_CONFIRM" then
            if type(arg2) == "string" and arg2 ~= "" then
                offeredByParty[arg2] = GetTime() + 30
            end
        elseif event == "QUEST_ACCEPTED" then
            local questID = type(arg2) == "number" and arg2 or (type(arg1) == "number" and arg1 or nil)
            if not questID or not inDungeonParty() or not settings().autoShareDungeon then return end
            local title = C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID)
            if title and offeredByParty[title] and offeredByParty[title] >= GetTime() then
                offeredByParty[title] = nil
                shared[questID] = true
                return
            end
            if not shared[questID] then
                scheduleShare(0.8, questID)
            end
        elseif event == "PLAYER_REGEN_ENABLED" then
            if waitingCombat then
                waitingCombat = false
                runShare()
            end
        elseif event == "PLAYER_UNGHOST" or event == "PLAYER_ALIVE" then
            if not IsInInstance() and not UnitIsDeadOrGhost("player") then
                currentDungeonKey = nil
                wipe(shared)
                wipe(offeredByParty)
            end
        end
    end))
end

