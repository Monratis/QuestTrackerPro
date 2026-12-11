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
-- take money, never when the reward needs a choice (the player picks it). Accept: never grey or escort quests.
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

    local function onGossip()
        if not (C_GossipInfo and C_GossipInfo.GetActiveQuests) then return end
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
        if not takeable(id) then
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
        for _, name in ipairs({ "GossipFrame", "QuestFrame", "ImmersionFrame" }) do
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

