-- Quest Tracker Pro, tracker: Auto quests: clicks through the NPC dialogs (turn in, accept).
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, dbError, field, settings = S.QDB, S.dbError, S.field, S.settings

---------------------------------------------------------------------------
-- Auto quests (both on by default): clicks through the NPC dialogs.
--   * turn in: pick the finished quest, "Continue", "Complete Quest";
--   * accept: pick the offered quest, "Accept" (turn-ins first).
-- Never inside instances, never while Shift is held, never for repeatable quests. Turn in: never for quests that
-- take money, never when the reward needs a choice (the player picks it). Accept: never grey or escort quests, nor
-- quests with a reward to choose (the player sees what is offered).
-- Never at an NPC that asks a question (two or more dialogue lines to answer with).
-- When Questie automates the same step, the player's choice decides who does it (Conflicts.lua).
---------------------------------------------------------------------------

-- Set up once at load (C.setupAutoQuests(), below).
function C.setupAutoQuests()
    local stopped = false -- the player took over this conversation (Shift held, or a quest we leave alone)
    local tried = {}      -- quests already picked in this conversation: never picked twice (no loops)
    local ESCORT = 84     -- the game's quest tag ID of escort quests

    -- kind: "turnIn" or "accept".
    local function allowed(kind)
        if stopped or dbError then return false end
        local s = settings()
        if not (kind == "accept" and s.autoAccept or kind == "turnIn" and s.autoTurnIn) then return false end
        if IsShiftKeyDown() then
            stopped = true
            return false
        end
        if IsInInstance() then return false end
        return not ns.Conflicts.Yields(kind == "accept" and "autoAccept" or "autoTurnIn")
    end

    local function repeatable(id)
        if not id or id == 0 then return false end
        local flags = field(QDB.Quest, id, "specialFlags")
        return type(flags) == "number" and flags % 2 == 1
    end

    local function escort(id)
        if not id or id == 0 then return false end
        local tag
        if C_QuestLog and C_QuestLog.GetQuestTagInfo then
            local ok, info = pcall(C_QuestLog.GetQuestTagInfo, id)
            tag = ok and type(info) == "table" and info.tagID or nil
        end
        if not tag and GetQuestTagInfo then
            local ok, t = pcall(GetQuestTagInfo, id)
            tag = ok and t or nil
        end
        return tag == ESCORT
    end

    -- Grey for the player: no experience worth the click (the game's own flag when there is one).
    local function trivial(id, isTrivial)
        if isTrivial then return true end
        local level = id and id > 0 and field(QDB.Quest, id, "questLevel")
        if type(level) ~= "number" or level <= 0 then return false end
        return level < UnitLevel("player") - ns.QuestTrivialRange()
    end

    local function takeable(id, isTrivial)
        return not (repeatable(id) or escort(id) or trivial(id, isTrivial))
    end

    local function finished(id, isComplete)
        if isComplete then return true end
        return id and C_QuestLog.IsComplete and C_QuestLog.IsComplete(id) or false
    end

    -- The NPC asks something: two or more plain dialogue lines (the icon of talk, not of a shop, trainer or inn)
    -- are answers the player has to read and pick from, so the whole conversation is theirs.
    local TALK_ICON = 132053 -- Interface/GossipFrame/GossipGossipIcon
    local function asksQuestion()
        local lines = 0
        for _, o in ipairs(C_GossipInfo.GetOptions and C_GossipInfo.GetOptions() or {}) do
            if o.icon == nil or o.icon == TALK_ICON then lines = lines + 1 end
        end
        return lines >= 2
    end

    local function onGossip()
        if not (C_GossipInfo and C_GossipInfo.GetActiveQuests) then return end
        if asksQuestion() then
            stopped = true
            return
        end
        if allowed("turnIn") then
            for _, q in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
                local id = q.questID
                if id and not tried[id] and finished(id, q.isComplete) and not repeatable(id) then
                    tried[id] = true
                    C_GossipInfo.SelectActiveQuest(id)
                    return
                end
            end
        end
        if allowed("accept") and C_GossipInfo.GetAvailableQuests then
            for _, q in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
                local id = q.questID
                if id and not tried[id] and not q.repeatable and takeable(id, q.isTrivial) then
                    tried[id] = true
                    C_GossipInfo.SelectAvailableQuest(id)
                    return
                end
            end
        end
    end

    local function onGreeting()
        if allowed("turnIn") then
            for i = 1, GetNumActiveQuests() do
                local title, isComplete = GetActiveTitle(i)
                local id = GetActiveQuestID and GetActiveQuestID(i) or nil
                local key = id or title
                if key and not tried[key] and isComplete and not repeatable(id) then
                    tried[key] = true
                    SelectActiveQuest(i)
                    return
                end
            end
        end
        if allowed("accept") then
            for i = 1, GetNumAvailableQuests() do
                local isTrivial, _, isRepeatable, _, id
                if GetAvailableQuestInfo then
                    isTrivial, _, isRepeatable, _, id = GetAvailableQuestInfo(i)
                end
                if type(id) ~= "number" then id = nil end
                local key = id or GetAvailableTitle(i)
                if key and not tried[key] and not isRepeatable and takeable(id, isTrivial) then
                    tried[key] = true
                    SelectAvailableQuest(i)
                    return
                end
            end
        end
    end

    local function onDetail()
        if not allowed("accept") then return end
        local id = GetQuestID()
        if not id or id == 0 then return end
        if not takeable(id) or GetNumQuestChoices() > 1 then
            stopped = true
            return
        end
        AcceptQuest()
    end

    local function onProgress()
        if not allowed("turnIn") or not IsQuestCompletable() then return end
        local id = GetQuestID()
        if repeatable(id) or (GetQuestMoneyToGet and GetQuestMoneyToGet() > 0) then
            stopped = true
            return
        end
        CompleteQuest()
    end

    local function onComplete()
        if not allowed("turnIn") then return end
        if repeatable(GetQuestID()) or GetNumQuestChoices() > 1 then
            stopped = true -- a reward to choose: the player picks it
            return
        end
        GetQuestReward(1)
    end

    local function anyOpen()
        for _, name in ipairs({ "GossipFrame", "QuestFrame", "ImmersionFrame", "MonraNpcFrame" }) do
            local f = _G[name]
            if f and f:IsVisible() then return true end
        end
        return false
    end

    -- Between two dialogs of one NPC every window is closed for a moment: wait before calling it the end.
    local function closed()
        C_Timer.After(0.5, function()
            if not anyOpen() then
                stopped = false
                wipe(tried)
            end
        end)
    end

    local handlers = {
        GOSSIP_SHOW = onGossip, QUEST_GREETING = onGreeting, QUEST_DETAIL = onDetail, QUEST_PROGRESS = onProgress,
        QUEST_COMPLETE = onComplete, GOSSIP_CLOSED = closed, QUEST_FINISHED = closed,
    }
    local auto = CreateFrame("Frame")
    for e in pairs(handlers) do pcall(auto.RegisterEvent, auto, e) end
    auto:SetScript("OnEvent", function(_, event) handlers[event]() end)
end
C.setupAutoQuests()

---------------------------------------------------------------------------
-- Auto abandon grey quests (on by default): a quest of the log that has gone grey is dropped once, after a level-up
-- or on entering the world, unless it matters. Kept: finished quests (hand them in), ones with progress, repeatable
-- and group quests, weeklies, important quests (attunements, key chains), and quests that reward a big upgrade or
-- lead to one (C.questValue). Never in combat or inside instances, and never a quest the player took this session
-- by hand. One quest every ABANDON_GAP seconds (the server drops what comes too fast); it is said in chat.
---------------------------------------------------------------------------
local ABANDON_GAP, ABANDON_DELAY = 1.5, 3

-- Abandon a quest of the log at once (C.abandonQuest asks first). true when it was sent.
function C.abandonQuestNow(questID)
    if not questID or InCombatLockdown() then return false end
    local Q = C_QuestLog
    local index = Q.GetLogIndexForQuestID and Q.GetLogIndexForQuestID(questID)
        or GetQuestLogIndexByID and GetQuestLogIndexByID(questID)
    if not index or index == 0 then return false end
    local run = Q.AbandonQuest or AbandonQuest
    if not (run and (SetAbandonQuest or Q.SetAbandonQuest)) then return false end
    local prev, prevIdx = Q.GetSelectedQuest and Q.GetSelectedQuest(), GetQuestLogSelection and GetQuestLogSelection()
    if SelectQuestLogEntry then SelectQuestLogEntry(index) end
    if Q.SetSelectedQuest then Q.SetSelectedQuest(questID) end
    if Q.SetAbandonQuest then Q.SetAbandonQuest() end
    if SetAbandonQuest and SetAbandonQuest ~= Q.SetAbandonQuest then SetAbandonQuest() end
    -- (only ever the quest meant: the game says which one it would drop)
    local aimed = Q.GetAbandonQuest and Q.GetAbandonQuest()
    local ok = false
    if not aimed or aimed == 0 or aimed == questID then ok = pcall(run) end
    if prevIdx and prevIdx > 0 and SelectQuestLogEntry then SelectQuestLogEntry(prevIdx) end
    if prev and prev ~= 0 and Q.SetSelectedQuest then Q.SetSelectedQuest(prev) end
    return ok
end

-- Whether the player has done part of a quest (a finished objective, or some of the items or kills).
function C.hasProgress(id)
    local objs = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(id)
    for _, o in ipairs(type(objs) == "table" and objs or {}) do
        if o.finished or (tonumber(o.numFulfilled) or 0) > 0 then return true end
    end
    return false
end

-- The grey quests to drop now: { { id, title } }. mine: quests the player took by hand this session (kept).
function C.greyToAbandon(mine)
    local out = {}
    local list = C.lowLevelQuestCandidates and C.lowLevelQuestCandidates() or {}
    for _, r in ipairs(list) do
        local id = r.id
        -- (no objectives to read - a delivery, or the log not loaded yet: nothing says it is untouched, so it stays)
        local objs = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(id)
        local keep = not r.sure -- (group quests and dailies)
            or type(objs) ~= "table" or #objs == 0
            or (C.keptKind and C.keptKind(id)) -- (repeatable and dungeon quests)
            or (mine and mine[id])
            or C.hasProgress(id)
            or C.isImportant(id) or (C.isWeekly and C.isWeekly(id))
            or (C.questValue and C.questValue(id) or 1) > 1
        if not keep then out[#out + 1] = { id = id, title = r.title } end
    end
    return out
end

function C.keptKind(id)
    local flags = field(QDB.Quest, id, "specialFlags")
    if type(flags) == "number" and flags % 2 == 1 then return true end
    return C.questDungeon ~= nil and C.questDungeon(id) ~= nil
end

function C.setupAutoAbandon()
    -- Quests taken (by hand or by auto accept): the player wanted them. Saved, so a reload does not forget.
    local function taken()
        local db = ns.InitDB()
        db.takenQuests = db.takenQuests or {}
        return db.takenQuests
    end
    local running = false
    local function step(queue, i)
        local q = queue[i]
        if not q then
            running = false
            return
        end
        if InCombatLockdown() or IsInInstance() then
            running = false
            return
        end
        -- (looked at again now: progress since the list was made, rewards that have loaded meanwhile)
        local ok, now = pcall(C.greyToAbandon, taken())
        local still = false
        for _, r in ipairs(ok and type(now) == "table" and now or {}) do
            if r.id == q.id then still = true end
        end
        if still and C.abandonQuestNow(q.id) then
            local title = q.title or ("#" .. q.id)
            -- (a quest link: the dropped quest can be looked up again)
            ns.say(L.QT_ABANDONED_GREY:format(ns.QL_ChatLink and ns.QL_ChatLink(q.id, nil, title) or title))
        end
        C_Timer.After(ABANDON_GAP, function() step(queue, i + 1) end)
    end
    local function sweep()
        if running or dbError or not settings().autoAbandonGrey then return end
        if InCombatLockdown() or IsInInstance() then return end
        local ok, queue = pcall(C.greyToAbandon, taken()) -- (a quest log read that fails must not be an error screen)
        if not (ok and type(queue) == "table") then return end
        if #queue == 0 then return end
        running = true
        C_Timer.After(ABANDON_DELAY, function() step(queue, 1) end)
    end
    local f = CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_LEVEL_UP", "PLAYER_ENTERING_WORLD", "QUEST_ACCEPTED" }) do pcall(f.RegisterEvent, f, e) end
    f:SetScript("OnEvent", function(_, event, a, b)
        if event == "QUEST_ACCEPTED" then
            -- (classic clients pass the log index first, retail the quest ID)
            local id = b or a
            if type(id) == "number" then taken()[id] = true end
        else
            C_Timer.After(ABANDON_DELAY, sweep)
        end
    end)
end
C.setupAutoAbandon()
