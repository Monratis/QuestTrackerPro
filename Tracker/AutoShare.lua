-- Quest Tracker Pro, tracker: Auto share of dungeon quests on entering a dungeon in a party.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local areaName, dbError, finisherAreas, here, journal, journalQuest = S.areaName, S.dbError, S.finisherAreas, S.here, S.journal, S.journalQuest
local logQuestHere, readHere, readLog, settings = S.logQuestHere, S.readHere, S.readLog, S.settings

---------------------------------------------------------------------------
-- Auto share dungeon quests: on entering a dungeon in a party, shares the
-- pushable quests in the log that are to be done in this dungeon.
---------------------------------------------------------------------------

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
                if doHere and logQuestHere(e) and isPushable(id, e.index) then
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
            if guid then out[guid] = unit end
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
            if next(arriving) and not arriveTicker then arriveTicker = C_Timer.NewTicker(3, checkArrivals) end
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

    local f = CreateFrame("Frame")
    for _, name in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_REGEN_ENABLED",
        "PLAYER_UNGHOST", "PLAYER_ALIVE", "QUEST_ACCEPT_CONFIRM", "QUEST_ACCEPTED", "GROUP_ROSTER_UPDATE" }) do
        pcall(f.RegisterEvent, f, name)
    end
    f:SetScript("OnEvent", function(_, event, arg1, arg2)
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
    end)
end

