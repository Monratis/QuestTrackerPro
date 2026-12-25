-- Quest Tracker Pro: quest links in chat, and quest progress announced to the party (on by default).
--
-- Links: chat shows every quest link with its level, coloured by difficulty: "[[12] Name]". Understood formats:
--   * the game's own links:   |Hquest:<id>:<level>|h[Name]|h
--   * Questie's plain text:   [Name (<id>)] and [[<level>] Name (<id>)] (what Questie sends when no native link works)
-- Both become a game quest link, so a click opens the quest in the link tooltip; we add the quest's details there
-- (level, status, our and the party's progress, who starts and ends it). Shift-click in the tracker sends the
-- game's link when there is one, else Questie's text format, so Questie users get a link either way.
-- Links in chat and our link tooltip details are one side of Conflicts "chatLinks" (Questie's chat filter the other).
-- A click on a quest link opens our quest window (the tracker's details window) unless the player left that to
-- Questie (Conflicts "linkWindow").
--
-- Announce: each finished objective (not every kill) is told to the party chat, the quest first:
-- "[QTP] [Kobold Camp Cleanup] Kobold Vermin slain: 8/8".
local ADDON, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L

local function settings()
    return ns.InitDB().quests
end

local function questieLoaded()
    local loaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
    return loaded and loaded("Questie") and true or false
end

local function dbField(entity, id, key)
    local QDB = ns.LibQuestieDB
    if not (QDB and QDB[entity] and id) then return nil end
    local ok, v = pcall(QDB[entity].Get, id, key)
    if entity == "Quest" then return ns.FixQuestField(id, key, ok and v or nil) end
    if entity == "Item" then return ns.FixItemField(id, key, ok and v or nil) end
    if not ok then return nil end
    return v or nil
end

-- The level the quest is done at (scaling quests, level -1, at the player's level).
local function questLevel(questID, given)
    local level = tonumber(given)
    if not level or level <= 0 then level = tonumber(dbField("Quest", questID, "questLevel")) end
    if not level or level <= 0 then level = UnitLevel("player") end
    return level
end

local function colorHex(level)
    local c = GetQuestDifficultyColor and GetQuestDifficultyColor(level)
    if not c then return "ffffd100" end
    return ("ff%02x%02x%02x"):format(math.floor(c.r * 255), math.floor(c.g * 255), math.floor(c.b * 255))
end

-- Our chat form of a quest: the game's link with the level in front of the name.
local function chatLink(questID, level, name)
    level = questLevel(questID, level)
    return ("|c%s|Hquest:%d:%d|h[[%d] %s]|h|r"):format(colorHex(level), questID, level, level, name)
end
-- The tracker's alerts put clickable quests in the chat the same way.
ns.QL_ChatLink = chatLink

local function title(questID)
    return (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID))
        or dbField("Quest", questID, "name")
end

-- What to put into chat for a quest: the game's link (everyone sees it), else Questie's text format.
function ns.QuestChatLink(questID, name)
    local link = (C_QuestLog.GetQuestLink and C_QuestLog.GetQuestLink(questID))
        or (GetQuestLink and GetQuestLink(questID))
    if link then return link end
    name = name or title(questID) or tostring(questID)
    return ("[[%d] %s (%d)]"):format(questLevel(questID), name, questID)
end

---------------------------------------------------------------------------
-- Incoming chat
---------------------------------------------------------------------------

-- Chat links and link tooltips left to Questie (Conflicts "chatLinks").
local function linksYield()
    return ns.Conflicts.Yields("chatLinks")
end

local function known(questID)
    return questID and dbField("Quest", questID, "name") ~= nil
end

local function rewrite(msg)
    -- The game's links: add the level (skip ones already showing it).
    msg = msg:gsub("|c%x+|Hquest:(%d+):(%-?%d+)|h%[(.-)%]|h|r", function(id, level, name)
        id = tonumber(id)
        if name:match("^%[%d+%] ") then return nil end
        return chatLink(id, level, name)
    end)
    -- Questie's text format, with and without the level.
    msg = msg:gsub("%[%[(%d+)%] ([^%[%]|]-) %((%d+)%)%]", function(level, name, id)
        id = tonumber(id)
        if not known(id) then return nil end
        return chatLink(id, level, name)
    end)
    msg = msg:gsub("%[([^%[%]|]-) %((%d+)%)%]", function(name, id)
        id = tonumber(id)
        if not known(id) then return nil end
        return chatLink(id, nil, name)
    end)
    return msg
end

local function filter(_, _, msg, ...)
    if type(msg) ~= "string" or (issecretvalue and issecretvalue(msg)) then return false end
    local out = msg
    -- Announcements of older versions started with a raid star: shown without it, as the current ones are sent.
    if out:find(" QTP:", 1, true) then
        out = out:gsub("^{rt1} QTP:", "QTP:"):gsub("^{звезда} QTP:", "QTP:")
    end
    -- (every chat message of every chat window comes here: the cheap look for a quest link goes first)
    if (out:find("|Hquest:", 1, true) or out:find("%(%d+%)%]"))
        and not (settings().questLinks == false or linksYield()) then
        out = rewrite(out)
    end
    if out == msg then return false end
    return false, out, ...
end

---------------------------------------------------------------------------
-- The link tooltip: the quest's details
---------------------------------------------------------------------------

local function npcText(id)
    local name = dbField("Npc", id, "name")
    if not name then return nil end
    local zone = dbField("Npc", id, "zoneID")
    local zoneName = zone and C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(zone)
    return zoneName and (name .. " (" .. zoneName .. ")") or name
end

local function whoText(pair)
    if type(pair) ~= "table" then return nil end
    for _, id in ipairs(pair[1] or {}) do
        local t = npcText(id)
        if t then return t end
    end
    for _, id in ipairs(pair[2] or {}) do
        local name = dbField("Object", id, "name")
        if name then return name end
    end
end

local function addDetails(tip, questID, level)
    local name = title(questID)
    if not name then return end
    if tip:NumLines() == 0 then tip:AddLine(name, 1, 0.82, 0) end
    level = questLevel(questID, level)
    local req = tonumber(dbField("Quest", questID, "requiredLevel"))
    local line = L.QL_LEVEL:format(level)
    if req and req > 0 then line = line .. "  " .. L.QL_REQUIRES:format(req) end
    tip:AddLine(" ")
    tip:AddLine(line, 1, 1, 1)
    -- Our status, and the objectives while it is in the log.
    local onQuest = C_QuestLog.IsOnQuest and C_QuestLog.IsOnQuest(questID)
    local done = C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(questID)
    if done then
        tip:AddLine(L.QL_DONE, 0.42, 0.88, 0.5)
    elseif onQuest then
        tip:AddLine(L.QL_IN_LOG, 0.55, 0.76, 1)
        if C_QuestLog.IsFailed and C_QuestLog.IsFailed(questID) then
            tip:AddLine(FAILED or "Failed", 1, 0.55, 0.25)
        elseif C_QuestLog.GetQuestTimers then
            for _, t in ipairs(C_QuestLog.GetQuestTimers() or {}) do
                if type(t) == "table" and t.questID == questID and type(t.questTimer) == "number" and t.questTimer > 0 then
                    local sec = math.max(0, math.floor(t.questTimer))
                    local clock = SecondsToClock and SecondsToClock(sec) or ("%02d:%02d"):format(math.floor(sec / 60), sec % 60)
                    tip:AddLine(((TIME_REMAINING and TIME_REMAINING ~= "") and TIME_REMAINING or L.QT_TIME_LEFT) .. " " .. clock, 0.55, 0.76, 1)
                    break
                end
            end
        end
        for _, o in ipairs(C_QuestLog.GetQuestObjectives(questID) or {}) do
            if o.text and o.text ~= "" then
                if o.finished then
                    tip:AddLine("   " .. o.text, 0.42, 0.88, 0.5)
                else
                    tip:AddLine("   " .. o.text, 1, 1, 1)
                end
            end
        end
    else
        tip:AddLine(L.QL_NOT_TAKEN, 0.56, 0.58, 0.64)
    end
    -- The party's progress (from QuestProgress.lua).
    for _, p in ipairs(ns.PartyProgress and ns.PartyProgress.Get(questID) or {}) do
        local parts = {}
        for i, o in pairs(p.objectives) do
            parts[#parts + 1] = { i, ("%d/%d"):format(o.ful, o.req) }
        end
        table.sort(parts, function(a, b) return a[1] < b[1] end)
        local text = {}
        for _, v in ipairs(parts) do text[#text + 1] = v[2] end
        tip:AddLine(("%s: %s"):format(p.name:match("^[^%-]+") or p.name, table.concat(text, ", ")), 0.55, 0.76, 1)
    end
    local starts, ends = whoText(dbField("Quest", questID, "startedBy")), whoText(dbField("Quest", questID, "finishedBy"))
    if starts or ends then tip:AddLine(" ") end
    if starts then tip:AddDoubleLine(L.QL_STARTS, starts, 0.56, 0.58, 0.64, 1, 1, 1) end
    if ends then tip:AddDoubleLine(L.QL_ENDS, ends, 0.56, 0.58, 0.64, 1, 1, 1) end
    tip:Show()
end

local function onSetHyperlink(tip, link)
    if linksYield() or settings().questLinks == false or type(link) ~= "string" then return end
    local id, level = link:match("^quest:(%d+):?(%-?%d*)")
    id = tonumber(id)
    if id and known(id) then addDetails(tip, id, level) end
end

---------------------------------------------------------------------------
-- A clicked quest link: our quest window (the tracker's details window), or Questie's tooltip when the player left
-- it to Questie (Conflicts "linkWindow"). The game's link handler API (LinkUtil) keeps one handler per link type:
-- when the player chose us, ours takes the slot (after Questie registered) and hands other clicks on to the
-- handler it replaced; when they chose Questie, Questie's handler stays untouched.
---------------------------------------------------------------------------

local LINK_TYPES = { "quest", "questie" }
local mine, others = {}, {}
local claiming = false

local function linkQuestID(link)
    return tonumber(link:match("^quest:(%d+)") or link:match("^questie:(%d+)"))
end

-- The handler we replaced; Questie's when it registered before us.
local function previousHandler(linkType)
    if others[linkType] then return others[linkType] end
    if not questieLoaded() then return nil end
    local loader = _G.QuestieLoader
    local ok, mod = pcall(function() return loader:ImportModule("HandleSetHyperlink") end)
    if ok and type(mod) == "table" and type(mod.ProcessLink) == "function" then return mod.ProcessLink end
    return nil
end

local function ourWindow()
    return settings().linkWindow ~= false and ns.QT_ShowDetails ~= nil and not ns.Conflicts.Yields("linkWindow")
end

local function linkHandler(linkType)
    return function(link, ...)
        -- Modified clicks (shift: into chat) go on to the game.
        if type(link) == "string" and not IsModifiedClick() and ourWindow() then
            local id = linkQuestID(link)
            if id and known(id) and ns.QT_ShowDetails(id) then return LinkProcessorResponse.Handled end
        end
        local other = previousHandler(linkType)
        if other then return other(link, ...) end
        return LinkProcessorResponse.Unhandled
    end
end

local function isRegistered(linkType)
    local f = LinkUtil.IsLinkHandlerRegistered
    if type(f) ~= "function" then return nil end
    local ok, r = pcall(f, linkType)
    return ok and r and true or false
end

-- The slot follows the player's choice (Conflicts "linkWindow"): ours only when the quest window is left to us.
local function wantSlot()
    return settings().linkWindow ~= false and not ns.Conflicts.Yields("linkWindow")
end

local holding = {} -- link types whose slot holds our handler
local ready = false -- free slots may be taken (Questie had its turn to register)

local function register(linkType, fn)
    claiming = true
    pcall(LinkUtil.RegisterLinkHandler, linkType, fn)
    claiming = false
end

-- Registering a type that already has a handler raises "duplicate link handler" (reported even through pcall):
-- free the slot first, and give up when the game cannot unregister.
local function claim(linkType)
    if isRegistered(linkType) ~= false then
        if type(LinkUtil.UnregisterLinkHandler) ~= "function" then return end
        pcall(LinkUtil.UnregisterLinkHandler, linkType)
        if isRegistered(linkType) then return end
    end
    register(linkType, mine[linkType])
    holding[linkType] = true
end

-- Left to Questie: give the slot back to the handler we replaced.
local function release(linkType)
    if not holding[linkType] or type(LinkUtil.UnregisterLinkHandler) ~= "function" then return end
    holding[linkType] = nil
    pcall(LinkUtil.UnregisterLinkHandler, linkType)
    local other = previousHandler(linkType)
    if other then register(linkType, other) end
end

local function syncLinkHandlers()
    local want = wantSlot()
    for _, t in ipairs(LINK_TYPES) do
        if want then
            if not holding[t] and (ready or isRegistered(t)) then claim(t) end
        else
            release(t)
        end
    end
end

local function installLinkHandlers()
    if not (LinkUtil and LinkUtil.RegisterLinkHandler and LinkProcessorResponse) then return end
    for _, t in ipairs(LINK_TYPES) do mine[t] = linkHandler(t) end
    hooksecurefunc(LinkUtil, "RegisterLinkHandler", function(linkType, fn)
        if claiming or not mine[linkType] or fn == mine[linkType] then return end
        others[linkType] = fn
        holding[linkType] = nil
        if wantSlot() then claim(linkType) end
    end)
    -- Questie registers the same types later in its start-up: registering first would make its own call hit the
    -- duplicate check. Let it go first (the hook above takes over after it when the player chose us), and take
    -- still-free slots after a while.
    if questieLoaded() and C_Timer and C_Timer.After then
        C_Timer.After(60, function()
            ready = true
            syncLinkHandlers()
        end)
    else
        ready = true
    end
    syncLinkHandlers()
    -- A changed choice or checkbox moves the slot right away.
    for _, f in ipairs({ "QT_SettingsChanged", "QT_SettingChanged", "QT_SettingsBatch" }) do
        if ns[f] then hooksecurefunc(ns, f, syncLinkHandlers) end
    end
end

---------------------------------------------------------------------------
-- Announce to the party (on by default)
---------------------------------------------------------------------------

-- SendChatMessage refuses the |4singular:plural; grammar escape some localized objective texts carry: resolve it.
local function grammar(text, count)
    return (text:gsub("|4([^;]*);", function(forms)
        local list = {}
        for f in (forms .. ":"):gmatch("([^:]*):") do list[#list + 1] = f end
        local pick = 1
        if #list == 2 then
            pick = count == 1 and 1 or 2
        elseif #list == 3 then
            local d, dd = count % 10, count % 100
            if d == 1 and dd ~= 11 then
                pick = 1
            elseif d >= 2 and d <= 4 and (dd < 12 or dd > 14) then
                pick = 2
            else
                pick = 3
            end
        end
        return list[pick] or list[1] or ""
    end))
end

local said = {}

-- Called by QuestProgress.lua for each objective that got finished (text: the game's objective text, count: how
-- many are needed). Said once per objective, the quest first: "[QTP] [Quest] <objective>".
function ns.AnnounceProgress(questID, text, count)
    if not settings().announceProgress or not IsInGroup() or IsInRaid() or ns.Conflicts.Yields("announce") then return end
    if UnitInBattleground and UnitInBattleground("player") then return end
    local msg = ("[QTP] %s %s"):format(ns.QuestChatLink(questID), grammar(text or "", count or 0))
    local qSaid = said[questID]
    if qSaid and qSaid[msg] then return end
    -- (the game may hold addon chat back, and a failed line must not break the party update that called us)
    local C = C_ChatInfo
    if C and C.InChatMessagingLockdown and C.InChatMessagingLockdown() then return end
    local send = (C and C.SendChatMessage) or SendChatMessage
    if not (send and pcall(send, msg, IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and not IsInGroup(LE_PARTY_CATEGORY_HOME)
        and "INSTANCE_CHAT" or "PARTY")) then
        return
    end
    qSaid = qSaid or {}
    said[questID] = qSaid
    qSaid[msg] = true
end

---------------------------------------------------------------------------

local CHAT_EVENTS = {
    "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER", "CHAT_MSG_RAID_WARNING",
    "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_INSTANCE_CHAT_LEADER",
    "CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM", "CHAT_MSG_BN_WHISPER", "CHAT_MSG_BN_WHISPER_INFORM",
    "CHAT_MSG_CHANNEL", "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_EMOTE",
}

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("QUEST_REMOVED")
events:RegisterEvent("QUEST_TURNED_IN")
events:SetScript("OnEvent", perfed("quest links events", function(_, event, arg1)
    if event == "QUEST_REMOVED" or event == "QUEST_TURNED_IN" then
        if arg1 then said[arg1] = nil end
        return
    end
    local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
    if add then
        for _, e in ipairs(CHAT_EVENTS) do add(e, filter) end
    end
    if ItemRefTooltip then hooksecurefunc(ItemRefTooltip, "SetHyperlink", onSetHyperlink) end
    installLinkHandlers()
end))
