-- Quest Tracker Pro, tracker: Events, slash commands and start-up.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, applyFonts, bankReminder, checkNow, createFrame, dbError = S.QDB, S.applyFonts, S.bankReminder, S.checkNow, S.createFrame, S.dbError
local field, finisherAreas, here, isTracked, itemButtons, logQuestHere = S.field, S.finisherAreas, S.here, S.isTracked, S.itemButtons, S.logQuestHere
local makeAlert, makeBig, makeToasts, nearReminder, objectiveAreas, openCleanup = S.makeAlert, S.makeBig, S.makeToasts, S.nearReminder, S.objectiveAreas, S.openCleanup
local placeBig, placeFrame, playerPos, questZone, queueProgress, readHere = S.placeBig, S.placeFrame, S.playerPos, S.questZone, S.queueProgress, S.readHere
local readLog, refreshCleanup, refreshPage, scanBank, settings, showDetails = S.readLog, S.refreshCleanup, S.refreshPage, S.scanBank, S.settings, S.showDetails
local syncItems, turnInReminder, turnedIn, updateCooldown = S.syncItems, S.turnInReminder, S.turnedIn, S.updateCooldown

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(self, event, arg1)
    if C.perfOn then return C.perfRun(event, C.onTrackerEvent, self, event, arg1) end
    return C.onTrackerEvent(self, event, arg1)
end)
function C.onTrackerEvent(self, event, arg1)
    if event == "PLAYER_LOGIN" then
        if dbError then
            ns.say(L.QT_NO_DB:format(dbError))
            return
        end
        local raceID = select(3, UnitRace("player"))
        C.raceFlag = QDB.Enum and QDB.Enum.raceMaskById and QDB.Enum.raceMaskById[raceID]
        -- Without the database's table an empty flag would let every quest through (the other faction's too): the
        -- race mask is one bit per race ID.
        if not C.raceFlag and type(raceID) == "number" and raceID > 0 then C.raceFlag = 2 ^ (raceID - 1) end
        local classID = select(3, UnitClass("player"))
        C.classFlag = classID and 2 ^ (classID - 1)
        C.playerFaction = UnitFactionGroup("player")
        C.playerClass = select(2, UnitClass("player"))
        applyFonts()
        if ns.Theme and ns.Theme.OnChange then
            ns.Theme.OnChange(C.refreshTheme)
        end
        C.setupMapAreas()
        C.setupAutoShare()
        createFrame()
        makeBig()
        makeAlert()
        makeToasts()
        C.setupMerchant()
        C.hookWWT()
        C_Timer.After(0, function()
            C.hookWWT()
            C.warmThenRefresh()
        end)
        C.progressQuiet = GetTime() + 5
        for _, name in ipairs({ "PLAYER_ENTERING_WORLD", "LOADING_SCREEN_DISABLED", "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED",
            "ZONE_CHANGED_INDOORS", "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN",
            "QUEST_WATCH_UPDATE", "QUEST_WATCH_LIST_CHANGED", "QUEST_TIMERS_UPDATE", "PLAYER_LEVEL_UP", "BAG_UPDATE_DELAYED", "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED",
            "PLAYER_TARGET_CHANGED", "BAG_UPDATE_COOLDOWN", "UPDATE_MOUSEOVER_UNIT", "NAME_PLATE_UNIT_ADDED",
            "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED", "BANK_TABS_CHANGED", "QUEST_PROGRESS",
            "GET_ITEM_INFO_RECEIVED", "PLAYER_EQUIPMENT_CHANGED", "SKILL_LINES_CHANGED", "SPELLS_CHANGED",
            "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED", "PLAYER_CONTROL_GAINED", "GROUP_ROSTER_UPDATE",
            "UNIT_QUEST_LOG_CHANGED", "SUPER_TRACKING_CHANGED" }) do
            pcall(self.RegisterEvent, self, name)
        end
        C_Timer.NewTicker(0.25, checkNow)
        -- Walked 30+ yards since the last sort: sort again by distance.
        C_Timer.NewTicker(3, perfed("distance resort", function()
            if C.onTaxi() then return end
            -- Landed (in case PLAYER_CONTROL_GAINED did not come): the refresh put off during the flight.
            if C.renderAfterTaxi then
                C.renderAfterTaxi = nil
                C.queueRender()
                return
            end
            local s = settings()
            if not s.enabled or s.collapsed then return end
            local p, last = playerPos(), C.sortPos
            if not (p and p.cont) then return end
            if not (last and last.cont == p.cont) or (p.wx - last.wx) ^ 2 + (p.wy - last.wy) ^ 2 > 900 then
                C.queueRender()
            end
        end))
        return
    end
    if event == "PLAYER_REGEN_ENABLED" then
        if C.syncPending then
            if C.big then placeBig() end
            syncItems()
        end
        if C.flushBlizzardMute then C.flushBlizzardMute() end
        C.inCombat = false
        local s = settings()
        if s.combatCollapse or s.combatHide then C.queueRender(true) end
        return
    end
    if event == "PLAYER_REGEN_DISABLED" then
        -- (at once: the lockdown has not started yet, so the item buttons can still be put away)
        C.inCombat = true
        local s = settings()
        if s.combatCollapse or s.combatHide then C.queueRender(true) end
        return
    end
    if event == "SUPER_TRACKING_CHANGED" then
        -- (a map pin or waypoint moves nothing here: only another quest followed does)
        local quest = C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID and C_SuperTrack.GetSuperTrackedQuestID() or 0
        if quest == C.lastSuper then return end
        C.lastSuper = quest
    end
    if event == "PLAYER_CONTROL_GAINED" then
        -- Off the flight path: the tracker refresh put off during the flight.
        if C.renderAfterTaxi then
            C_Timer.After(0.5, function()
                if C.onTaxi() or not C.renderAfterTaxi then return end
                C.renderAfterTaxi = nil
                C.queueRender()
            end)
        end
        return
    end
    if event == "PLAYER_TARGET_CHANGED" then
        checkNow()
        nearReminder("target")
        return
    end
    if event == "UPDATE_MOUSEOVER_UNIT" then
        nearReminder("mouseover")
        return
    end
    if event == "NAME_PLATE_UNIT_ADDED" then
        nearReminder(arg1)
        return
    end
    if event == "BANKFRAME_OPENED" then
        C.bankOpen = true
        -- The bank's slots fill in right after the event.
        C_Timer.After(0.3, function()
            if not C.bankOpen then return end
            scanBank()
            bankReminder()
            C.queueRender()
        end)
        return
    end
    if event == "BANKFRAME_CLOSED" then
        if C.bankOpen then scanBank() end
        C.bankOpen = false
        C.liveBank, C.mbsBankCache = nil, nil -- Monra - EasyBags's snapshot of this visit is read when next needed
        C.queueRender()
        return
    end
    -- The party badges on dungeon quests: who is in the party and who has which quest.
    if event == "GROUP_ROSTER_UPDATE" or event == "UNIT_QUEST_LOG_CHANGED" then
        if event == "GROUP_ROSTER_UPDATE" or (type(arg1) == "string" and arg1:find("^party")) then
            C.queueRender()
        end
        return
    end
    if event == "PLAYERBANKSLOTS_CHANGED" or event == "BANK_TABS_CHANGED" then
        if C.bankOpen then
            scanBank()
            C.queueRender()
        end
        return
    end
    if event == "GET_ITEM_INFO_RECEIVED" then
        if C.invalidateWishlist then C.invalidateWishlist() end
        if C.auctionArrived(arg1) then C.queueRender() end
        if C.itemArrived(arg1) then
            C.forgetChains()
            C.queueRender()
            showDetails(nil)
        end
        return
    end
    if event == "PLAYER_EQUIPMENT_CHANGED" then
        C.forgetUpgrades()
        C.queueRender()
        showDetails(nil)
        return
    end
    if event == "SKILL_LINES_CHANGED" or event == "SPELLS_CHANGED" then
        if C.checkSkillChange() then
            C.forgetUpgrades()
            C.queueRender()
            showDetails(nil)
        end
        return
    end
    if event == "QUEST_PROGRESS" then
        turnInReminder()
        return
    end
    if event == "BAG_UPDATE_DELAYED" then
        C.forgetObsoleteState()
        -- Bank bags count as bags: taking an item out or putting one in changes the kept contents.
        if C.bankOpen then scanBank() end
        if C.cleanFrame and C.cleanFrame:IsShown() then refreshCleanup() end
        -- Nothing in the bags came, went or changed its count (a lock, a cooldown...): nothing to redraw.
        if not C.bagsMoved() and not C.bankOpen then return end
    end
    if event == "BAG_UPDATE_COOLDOWN" then
        for _, b in ipairs(itemButtons) do
            if b:IsShown() then updateCooldown(b) end
        end
        if C.big and C.big:IsShown() then updateCooldown(C.big) end
        -- The Hearthstone came off cooldown (or went on): the "Hearth to" line may come or go.
        if ns.Hearth and settings().hearthHint ~= false then
            local r = ns.Hearth.Ready()
            if r ~= C.hearthReady then
                C.hearthReady = r
                C.queueRender()
            end
        end
        return
    end
    if event == "ADDON_LOADED" then
        -- Blizzard's tracker can load after us: mute it as soon as it exists.
        if arg1 == "Blizzard_ObjectiveTracker" and C.frame then C.queueRender() end
        return
    end
    if event == "PLAYER_ENTERING_WORLD" or event == "LOADING_SCREEN_DISABLED"
        or event == "ZONE_CHANGED_NEW_AREA" or event == "ZONE_CHANGED" or event == "ZONE_CHANGED_INDOORS" then
        if not dbError then
            local wasArea, wasZone, wasInst, wasResting = here.area, here.zoneText, here.inInstance, C.wasResting
            readHere()
            C.wasResting = IsResting and IsResting() and true or false
            checkNow()
            C.bagsFullReminder()
            -- A new sub-zone (walking through a zone fires these often): the tracker shows the zone, so it is drawn
            -- again only when the zone, the instance or resting (an inn, a city) changed. (Inside a dungeon always: the
            -- Dungeon Journal tells the wing by where you stand.)
            if (event == "ZONE_CHANGED" or event == "ZONE_CHANGED_INDOORS") and wasZone ~= nil
                and not here.inInstance and here.area == wasArea and here.zoneText == wasZone and here.inInstance == wasInst
                and C.wasResting == wasResting then
                return
            end
        end
    end
    if event == "PLAYER_ENTERING_WORLD" or event == "LOADING_SCREEN_DISABLED"
        or event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        if event == "PLAYER_ENTERING_WORLD" then
            C.progressQuiet = GetTime() + 3
            C.checkSkillChange()
            C.forgetUpgrades()
            if C.forgetPlan then C.forgetPlan() end
        end
        -- Re-apply our own position and rendered height after loading screens or scale changes settle.
        C_Timer.After(0, function()
            if C.frame and not C.frame.moving and not C.frame.sizing then
                placeFrame()
                C.queueRender(true)
                -- Older versions could save a middle anchor (e.g. RIGHT): folding then pulled the bar down to the
                -- middle. Pinned by its top edge from now on, where it stands now.
                local pos = settings().pos
                if pos and pos[1] ~= "TOPLEFT" and pos[1] ~= "TOPRIGHT" and C.savePos then
                    local cx = C.frame:GetCenter()
                    local uiW = (UIParent:GetWidth() or 0) / (C.frame.GetScale and C.frame:GetScale() or 1)
                    C.savePos(cx and uiW > 0 and cx > uiW / 2)
                end
            end
        end)
        if event ~= "PLAYER_ENTERING_WORLD" then
            C.queueRender()
            return
        end
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        if C.forgetPlan then C.forgetPlan(true) end
    end
    if event == "QUEST_LOG_UPDATE" or event == "QUEST_WATCH_UPDATE" or event == "QUEST_ACCEPTED"
        or event == "PLAYER_ENTERING_WORLD" then
        queueProgress()
    end
    if event == "QUEST_TURNED_IN" and arg1 then
        -- (a repeatable one is not done with: its items stay, and it stays on offer)
        local flags = field(QDB.Quest, arg1, "specialFlags")
        if not (type(flags) == "number" and flags % 2 == 1) then turnedIn[arg1] = true end
    end
    -- (a quest gone: what was once untracked no longer counts, should it be taken again)
    if event == "QUEST_REMOVED" and arg1 and C.untracked then
        C.untracked()[arg1] = nil
        if C.forgetQuestChoices then C.forgetQuestChoices(arg1) end
    end
    if event == "QUEST_ACCEPTED" or event == "QUEST_REMOVED" or event == "QUEST_TURNED_IN"
        or event == "PLAYER_LEVEL_UP" then
        C.spotDirty = true
        C.forgetChains()
        C.forgetObsoleteState()
        if C.forgetPlan then C.forgetPlan() end
        if event == "PLAYER_LEVEL_UP" then C.forgetUpgrades(arg1) end
        if C.notifyQuestLogListeners then C.notifyQuestLogListeners() end
    elseif event == "QUEST_LOG_UPDATE" then
        -- The event also comes when nothing in the log changed (party members' logs, loot, zone changes...): then
        -- no cache is dropped and the tracker is not redrawn.
        if not C.questLogMoved() then return end
        C.spotDirty = true
        C.forgetObsoleteState()
        if C.forgetPlan then C.forgetPlan() end
        C.notifyQuestLogListeners()
        if C.refreshCleanupIfOpen then C.refreshCleanupIfOpen() end
    end
    C.queueRender()
    refreshPage()
end

-- Controller Forever can accept and turn in quests by itself and knows only EllesmereUI as another addon doing
-- that: while ours is on for either, tell it the job is taken.
do
    local claim = CreateFrame("Frame")
    claim:RegisterEvent("PLAYER_LOGIN")
    claim:SetScript("OnEvent", function()
        local compat = _G.ControllerForever and _G.ControllerForever.Compat
        if not (compat and compat.takenBy) then return end
        local theirs = compat.takenBy
        compat.takenBy = function(part)
            local q = ns.db and ns.db.quests
            if part == "quests" and q and (q.autoAccept or q.autoTurnIn) then return "Quest Tracker Pro" end
            return theirs(part)
        end
    end)
end

-- Key binding (Bindings.xml): clicks the big quest item button.
BINDING_HEADER_QUESTTRACKERPRO = L.TITLE
_G["BINDING_NAME_CLICK QuestTrackerProItemNow:LeftButton"] = L.QT_BIND_USE
_G["BINDING_NAME_CLICK QuestTrackerProUseTabButton:LeftButton"] = L.QT_BIND_USE_OFFER
_G["BINDING_NAME_CLICK QuestTrackerProUpgradeToggle:LeftButton"] = L.UP_BUTTON

local function toggleTracker()
    local s = settings()
    s.enabled = not s.enabled
    ns.say(L.QT_TITLE .. " - " .. (s.enabled and L.MSG_ON or L.MSG_OFF))
    C.queueRender(true)
    refreshPage()
end
ns.ToggleTracker = toggleTracker

SLASH_QUESTTRACKERPRO1 = "/qb"
SLASH_QUESTTRACKERPRO2 = "/questbuddy"
SlashCmdList.QUESTTRACKERPRO = function(msg)
    local word = (msg or ""):lower():match("^%s*(%S*)") or ""
    if word == "clean" then
        if not dbError then openCleanup() end
    elseif word == "toggle" then
        toggleTracker()
    elseif word == "shared" or word == "conflicts" then
        -- "/qb conflicts list": the list in chat; else the shared "who does what" window.
        if (msg or ""):lower():match("^%s*%S+%s+list") then ns.Conflicts.PrintList() else ns.Conflicts.Open() end
    elseif word == "up" or word == "upgrades" then
        if ns.UpgradeWindow then ns.UpgradeWindow.Command() end
    elseif word == "levelup" then
        if ns.LevelUp then ns.LevelUp.Preview() end
    elseif word == "spells" or word == "trainer" then
        if ns.UpgradeWindow then ns.UpgradeWindow.ShowTrainer() end
    elseif word == "setup" or word == "welcome" then
        if ns.ShowSetup then ns.ShowSetup() end
    elseif word == "test" or word == "demo" then
        if not dbError then C.toggleDemo() end
    elseif word == "notify" or word == "toasts" then
        if not dbError and C.testNotifications then C.testNotifications() end
    elseif word == "loot" then
        if not dbError and C.previewLootReminder then C.previewLootReminder(true, 10) end
    elseif word == "errors" or word == "error" or word == "err" then
        if ns.ShowErrors then ns.ShowErrors() end
    elseif word == "why" then
        C.explainHere()
    elseif word == "route" then
        C.explainRoute()
    elseif word == "party" then
        if not dbError and ns.Together then
            local log = readLog()
            for _, e in ipairs(log) do e.complete = C_QuestLog.IsComplete(e.id) and true or false end
            ns.Together.Explain(log, function(line) print("|cff66ccffQTP party|r " .. line) end)
        end
    elseif word == "perf" then
        C.perfToggle()
    elseif word == "xp" then
        if ns.Pace then ns.Pace.Print() end
    elseif word == "way" then
        if ns.Arrow then ns.Arrow.Slash((msg or ""):match("^%s*%S+%s*(.*)$")) end
    elseif word == "maps" then
        if ns.Mesh then ns.Mesh.Slash((msg or ""):lower():match("^%s*%S+%s+(%S+)")) end
    elseif word == "shiplog" then
        if ns.Ships then ns.Ships.Toggle() end
    elseif word == "where" or word == "next" then
        if not dbError and ns.Next then
            ns.Next.Print(playerPos(), UnitLevel("player") or 1)
            C.queueRender(true)
        end
    else
        if ns.OpenWindow then ns.OpenWindow() end
    end
end

-- /qb why: for each quest in the log, why the tracker lists it here or leaves it out (in a window, to copy).
function C.explainHere()
    if dbError then
        print("|cff66ccffQTP|r " .. dbError)
        return
    end
    readHere()
    local function setText(set)
        local t = {}
        for a in pairs(set or {}) do t[#t + 1] = tostring(a) end
        table.sort(t)
        return #t > 0 and table.concat(t, ",") or "-"
    end
    local watches = (C_QuestLog.GetNumQuestWatches and C_QuestLog.GetNumQuestWatches()) or (GetNumQuestWatches and GetNumQuestWatches()) or 0
    local super = C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID and C_SuperTrack.GetSuperTrackedQuestID() or 0
    local log = readLog()
    local _, numQuests = C_QuestLog.GetNumQuestLogEntries()
    local out = { ("here: area=%s instance=%s (%s) zone=%s watches=%d super=%s log=%d/%s collapsed=%s"):format(
        tostring(here.area), tostring(here.inInstance), tostring(here.instanceName), tostring(here.zoneText), watches,
        tostring(super), #log, tostring(numQuests), tostring(settings().collapsed)), "" }
    for _, e in ipairs(log) do
        e.complete = C_QuestLog.IsComplete(e.id) and true or false
        local raw = field(QDB.Quest, e.id, "zoneOrSort")
        out[#out + 1] = ("%s %d %s trk=%s hdr=%s sort=%s->%s obj=%s fin=%s"):format(
            logQuestHere(e) and "SHOW" or "hide", e.id, tostring(e.info.title),
            tostring(isTracked(e)), tostring(e.header), tostring(raw), tostring(questZone(e.id)), setText(objectiveAreas(e.id)),
            setText(finisherAreas(e.id)))
    end
    -- (the log's lines the tracker leaves out: a quest the game says is not taken, a hidden one)
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID then
            local on = C_QuestLog.IsOnQuest and C_QuestLog.IsOnQuest(info.questID)
            if on == false or info.isHidden or info.isTask then
                out[#out + 1] = ("skip %d %s onQuest=%s hidden=%s task=%s"):format(info.questID, tostring(info.title),
                    tostring(on), tostring(info.isHidden), tostring(info.isTask))
            end
        end
    end
    local text = table.concat(out, "\n")
    if ns.ShowText then ns.ShowText("Monra - Quest Buddy - why", text) else print(text) end
end

-- /qb route: the route as planned now, step by step, and why each other quest of the log is not in it.
function C.explainRoute()
    if dbError or not ns.Route then
        print("|cff66ccffQTP|r " .. tostring(dbError or "no route"))
        return
    end
    readHere()
    local pos = playerPos()
    local stops, why, listed = ns.Route.Explain()
    local log, byID, planned = readLog(), {}, {}
    for _, e in ipairs(log) do
        byID[e.id] = e
        e.complete = C_QuestLog.IsComplete(e.id) and true or false
    end
    local function name(id)
        local e = byID[id]
        return ("%d %s"):format(id, tostring(e and e.info.title or "(follow-up, not taken yet)"))
    end
    local t = { ("zone=%s area=%s at=%s,%s quests=%d"):format(tostring(here.zoneText), tostring(here.area),
        tostring(pos and pos.wx and math.floor(pos.wx)), tostring(pos and pos.wy and math.floor(pos.wy)), #log),
        "", "PLAN" }
    for n, s in ipairs(stops) do
        local d = pos and pos.wx and math.sqrt((s.x - pos.wx) ^ 2 + (s.y - pos.wy) ^ 2) or 0
        t[#t + 1] = ("%d. %s (%d yd straight, at %d,%d)"):format(n, tostring(s.label), d, s.x, s.y)
        for _, m in ipairs(s.members) do
            planned[m.q] = true
            t[#t + 1] = ("     %s  %s"):format(m.kind == "turnin" and "hand in" or "do", name(m.q))
        end
    end
    if #stops == 0 then t[#t + 1] = "(no route: the option is off, in a dungeon, or nothing to do here)" end
    t[#t + 1] = ""
    t[#t + 1] = "NOT IN THE PLAN"
    for _, e in ipairs(log) do
        if not planned[e.id] then
            local reason = why[e.id]
            if not reason then
                if not listed[e.id] then
                    reason = "unfinished dungeon quest, or the route has not been planned with it yet"
                elseif ns.QG_IsProfession and ns.QG_IsProfession(e.id) then
                    reason = "profession quest"
                else
                    reason = "no place found"
                end
            end
            t[#t + 1] = ("%s%s  [log header: %s] - %s"):format(name(e.id), e.complete and " (ready)" or "",
                tostring(e.header), reason)
        end
    end
    local text = table.concat(t, "\n")
    if ns.ShowText then ns.ShowText("Monra - Quest Buddy - route", text) else print(text) end
end
