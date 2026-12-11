-- Quest Tracker Pro, tracker: Rare spotter: a needed rare or scarce quest mob in sight.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local FONT_HEAD, FONT_TEXT, FONT_TITLE, QDB, canTake, canon = S.FONT_HEAD, S.FONT_TEXT, S.FONT_TITLE, S.QDB, S.canTake, S.canon
local dbError, difficultyRGB, done, field, known, loadZones = S.dbError, S.difficultyRGB, S.done, S.field, S.known, S.loadZones
local nearbyNpcs, objectiveDone, onQuest, owned, playerPos, questieHidden = S.nearbyNpcs, S.objectiveDone, S.onQuest, S.owned, S.playerPos, S.questieHidden
local refreshPage, settings, showAlert, showDetails, toWorld, tooHard = S.refreshPage, S.settings, S.showAlert, S.showDetails, S.toWorld, S.tooHard
local zone = S.zone

---------------------------------------------------------------------------
-- Rare spotter: a mob the player needs for a quest in the log - a rare, or one with only a few spawn points -
-- shows up in the target, mouseover, focus or on a nameplate: an alert says so (once per mob, so it can be
-- targeted before it is lost). Seen the same way the escort alert sees its NPC: with enemy nameplates off the
-- mob is only noticed when it is targeted or under the mouse.
---------------------------------------------------------------------------
function C.rareSpotter()
    local SPOT_TICK = 1       -- seconds between checks
    local WANTED_TTL = 60     -- seconds the list of wanted mobs is kept when the quest log did not move
    local SPOT_ICON = "Interface/Icons/INV_Misc_Map_01"
    local wanted, wantedAt = {}, -100 -- npc ID -> { { id, name, level } } (each quest once)
    local alerted = {}        -- GUID -> time
    local buf = {}

    local function rebuild()
        wanted, wantedAt = {}, GetTime()
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            local id = info and not info.isHeader and info.questID
            if id and not info.isHidden and not C_QuestLog.IsComplete(id) then
                for _, t in ipairs(C.lookTargets(id)) do
                    if t.kind == "npc" and C.isNotable(t.id) and C.lookOpen(id, t) and not C.friendlyOnly(t.id) then
                        local list = wanted[t.id] or {}
                        local have = false
                        for _, q in ipairs(list) do
                            if q.id == id then have = true break end
                        end
                        if not have then
                            list[#list + 1] = { id = id, level = info.level or info.difficultyLevel,
                                name = info.title or field(QDB.Quest, id, "name") or ("#" .. id) }
                        end
                        wanted[t.id] = list
                    end
                end
            end
        end
    end

    -- The quests in the alert: in the quest's colour, in brackets like a link; in the chat: real links.
    local function questText(quests, chat)
        local out, seen = {}, {}
        for _, q in ipairs(quests) do
            if not seen[q.name] then
                seen[q.name] = true
                if chat and ns.QL_ChatLink then
                    out[#out + 1] = ns.QL_ChatLink(q.id, q.level, q.name)
                else
                    local r, g, b = difficultyRGB(q.level)
                    out[#out + 1] = ("|cff%02x%02x%02x[%s]|r"):format(math.floor(r * 255), math.floor(g * 255),
                        math.floor(b * 255), q.name)
                end
            end
        end
        return table.concat(out, ", ")
    end

    local function spotTick()
        if settings().rareAlert == false or not next(QDB) or C.onTaxi() then return end
        -- Built again when the quest log moved (C.spotDirty, set by the tracker's events), else once a minute.
        if C.spotDirty or GetTime() - wantedAt > WANTED_TTL then
            C.spotDirty = nil
            rebuild()
            -- (the quest marker on nameplates follows the new list)
            if ns.PlateIcons_Refresh then ns.PlateIcons_Refresh() end
        end
        if not next(wanted) then return end
        for _, n in ipairs(nearbyNpcs(buf)) do
            local quests = wanted[n.id]
            -- A friendly NPC (a quest giver the quest also lists as an objective) is not a mob to go for.
            -- Do not call SetRaidTarget automatically: it is a protected action on modern/Forever clients and
            -- raises ADDON_ACTION_BLOCKED ("action only available to the Blizzard UI").
            local dead = known(UnitIsDead(n.unit))
            local canAttack = not UnitCanAttack or known(UnitCanAttack("player", n.unit))
            if quests and not dead and canAttack ~= false then
                local guid = known(UnitGUID(n.unit))
                local now = GetTime()
                if guid and (not alerted[guid] or now - alerted[guid] > 300) then
                    alerted[guid] = now
                    local msg = L.QT_RARE_FOUND:format(n.name)
                    local sub = L.QT_RARE_FOUND_SUB:format(questText(quests))
                        .. "\n|cff808080" .. L.QT_RARE_CLICK .. "|r"
                    local first = quests[1].id
                    showAlert(msg, SPOT_ICON, false, sub, nil, nil, function() showDetails(first) end)
                    DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99Quest Tracker Pro|r: " .. msg .. " "
                        .. L.QT_RARE_FOUND_SUB:format(questText(quests, true)))
                    local ids = {}
                    for _, q in ipairs(quests) do ids[#ids + 1] = q.id end
                    C.spotGlow(ids)
                    if PlaySound then pcall(PlaySound, 8959) end
                end
            end
        end
    end

    -- The quest marker on nameplates (QuestProgress.lua): is this NPC a real rare (rare or rare elite, not just a
    -- mob with few spawns) a quest in the log needs and we would alert about?
    ns.QT_RareWanted = function(npcID)
        if settings().rareAlert == false or wanted[npcID] == nil then return false end
        local rank = field(QDB.Npc, npcID, "rank")
        return rank == 2 or rank == 4
    end

    local starter = CreateFrame("Frame")
    starter:RegisterEvent("PLAYER_LOGIN")
    starter:SetScript("OnEvent", function(self)
        self:UnregisterAllEvents()
        C_Timer.NewTicker(SPOT_TICK, spotTick)
    end)
end
C.rareSpotter()

-- Other files (party progress) ask the tracker to redraw.
ns.QT_Refresh = function() C.queueRender() end
-- The theme's accent colour (the route's map marks, RouteMap.lua).
ns.QT_Accent = function() return C.accent end
-- QuestGivers.lua (quest givers on the maps) reads quests through the tracker's own rules.
ns.QT = {
    dbError = dbError, db = QDB, field = field, settings = settings, loadZones = loadZones, zone = zone,
    canon = canon, canTake = canTake, hidden = questieHidden, done = done, onQuest = onQuest, fits = function(...) return C.fitsPlayer(...) end, playerPos = playerPos, difficultyRGB = difficultyRGB,
    toWorld = toWorld, nearbyNpcs = nearbyNpcs, showAlert = showAlert, tooHard = tooHard,
    distance = function(...) return C.questDistance(...) end,
    waypoint = function(...) return C.waypoint(...) end,
    -- Where a quest is done (mode "objective" or "turnin"): groups { label, match, pts = { map, x, y } }.
    groups = function(...) return C.questGroups(...) end,
    -- Is the quest's objective of this name (a mob, an item) finished in the quest log?
    objectiveDone = objectiveDone, owned = function(id) return owned(id) end,
    weeklyResetSeconds = C.weeklyResetSeconds,
    weeklyShortTime = C.weeklyShortTime,
    parseWeeklyRoutes = C.parseWeeklyRoutes,
    weeklyAssign = C.weeklyAssign,
    lookTargets = C.lookTargets,
    itemSources = C.itemSources,
    npcWing = function(...) return C.npcWing(...) end,
    droppersWing = function(...) return C.droppersWing(...) end,
    auctionSpots = function(...) return C.auctionSpots(...) end,
    -- Abandon a quest of the log through the game's own confirmation.
    abandon = function(id) return C.abandonQuest(id) end,
    nextOf = function(id) return C.nextOf and C.nextOf(id) or {} end,
    isImportant = function(...) return C.isImportant(...) end,
    buyPrice = function(...) return C.buyPrice(...) end,
    -- The side of the tracker with more room (the item tab, tooltips and the arrow's panel all take it).
    sideFor = function() return C.tipSideFor(nil, C.frame) end,
    -- The item tab by the tracker's top (the arrow's panel goes under it): its height, or nil when not shown.
    useTabHeight = function() return C.useTab and C.useTab:IsShown() and C.USE_TAB_H or nil end,
    -- The tracker's own look for a panel beside it (the arrow's): its colours (C), its font objects, its header
    -- height, and skin(f, head) - the window and the header bar exactly as the tracker draws them.
    look = function() return C end,
    fonts = { text = FONT_TEXT, title = FONT_TITLE, head = FONT_HEAD },
    headerHeight = function() return C.HEADER_H end,
    skin = function(f, h)
        C.setBackdrop(f, C.trackerBgAlpha)
        if C.trackerEdge == false and f.SetBackdropBorderColor then f:SetBackdropBorderColor(0, 0, 0, 0) end
        if h then
            h.band:SetTexCoord(0, 1, 0, 1)
            h.band:SetColorTexture(C.band[1], C.band[2], C.band[3], C.band[4])
            if C.headerArt then ns.Theme.SetAtlasSafe(h.band, C.headerArt) end
            h.line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], C.headerArt and 0 or (C.headerLineAlpha or 0.45))
        end
    end,
}
-- The setup guide changes the same settings the same way the settings page does.
ns.QT_SettingChanged = C.settingChanged
ns.QT_SettingsBatch = function(changes) C.settingsChanged(changes) end
ns.QT_ChangeFontSize = C.setSize
-- The game's settings panel (Panel.lua).
ns.QT_RefreshTheme = function() C.refreshTheme() end
ns.QT_ResetPositions = function() C.resetPositions() end
-- The sections window (Panel.lua): keys in the current order, their names, and a redraw after a change.
ns.QT_Sections = {
    order = function() return C.sectionOrder() end,
    defaults = C.SECTIONS,
    label = function(key) return C.sectionLabel(key) end,
    changed = function()
        C.queueRender(true)
        -- (hiding "On the way" stops the quest givers' background work it needs, showing it starts it)
        if ns.QG_Refresh then ns.QG_Refresh() end
    end,
}
ns.QT_MoveAlert = function() C.moveAlert() end
ns.QT_OpenCleanup = function() C.openCleanup() end
ns.QT_CleanupCandidates = function()
    if dbError then return {} end
    return C.cleanupCandidates()
end
ns.QT_GrayQuests = function()
    if dbError then return {} end
    return C.lowLevelQuestCandidates()
end
-- QuestLinks.lua: a clicked quest link opens the quest window (the same quest again closes it).
ns.QT_ShowDetails = function(questID)
    if dbError or type(questID) ~= "number" then return false end
    showDetails(questID)
    return true
end
-- Conflicts.lua changed our settings.
ns.QT_SettingsChanged = function()
    if ns.QG_Refresh then ns.QG_Refresh() end
    if ns.ObjectiveMap_Refresh then ns.ObjectiveMap_Refresh() end
    if ns.Gather_Refresh then ns.Gather_Refresh() end
    C.queueRender(true)
    refreshPage()
end

