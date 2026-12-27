-- Quest Tracker Pro, tracker: the ns.QT / ns.QT_* functions the other folders (Quests, Levelling, EasyTank, Core) call.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the last tracker file, so every C.* it wraps exists.
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local S = ns.TrackerShare
local C = S.C
local FONT_HEAD, FONT_TEXT, FONT_TITLE, QDB, canTake, canon = S.FONT_HEAD, S.FONT_TEXT, S.FONT_TITLE, S.QDB, S.canTake, S.canon
local dbError, difficultyRGB, done, field, loadZones = S.dbError, S.difficultyRGB, S.done, S.field, S.loadZones
local nearbyNpcs, objectiveDone, onQuest, owned, playerPos, questieHidden = S.nearbyNpcs, S.objectiveDone, S.onQuest, S.owned, S.playerPos, S.questieHidden
local refreshPage, settings, showAlert, showDetails, toWorld, tooHard = S.refreshPage, S.settings, S.showAlert, S.showDetails, S.toWorld, S.tooHard
local zone = S.zone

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
    -- A waypoint made for a quest (it ends once that quest's objective moves on) and the game's priority pick of it.
    waypointFor = function(questID, ...)
        C.forQuest(questID, C.waypoint, ...)
        local ST = C_SuperTrack
        if ST and ST.SetSuperTrackedQuestID and C_QuestLog and C_QuestLog.IsOnQuest and C_QuestLog.IsOnQuest(questID) then
            pcall(ST.SetSuperTrackedQuestID, questID)
        end
    end,
    -- Where a quest is done (mode "objective" or "turnin"): groups { label, match, pts = { map, x, y } }.
    groups = function(...) return C.questGroups(...) end,
    -- Is the quest's objective of this name (a mob, an item) finished in the quest log?
    objectiveDone = objectiveDone, owned = function(id) return owned(id) end,
    -- "id,id" of the items still to get before the quest's objective, "" when none.
    -- An unlearned flight master on the way (FlightMasters.lua).
    flightDetour = function(...) return C.flightDetour and C.flightDetour(...) end,
    flightLearned = function(npc) return C.flightLearned and C.flightLearned(npc) end,
    missingSteps = function(id) return C.missingSteps and (C.missingSteps(id)) or "" end,
    weeklyResetSeconds = function(...) return C.weeklyResetSeconds(...) end,
    weeklyShortTime = function(...) return C.weeklyShortTime(...) end,
    parseWeeklyRoutes = function(...) return C.parseWeeklyRoutes(...) end,
    weeklyAssign = function(...) return C.weeklyAssign(...) end,
    lookTargets = function(...) return C.lookTargets(...) end,
    itemSources = function(...) return C.itemSources(...) end,
    npcWing = function(...) return C.npcWing(...) end,
    droppersWing = function(...) return C.droppersWing(...) end,
    auctionSpots = function(...) return C.auctionSpots(...) end,
    -- Abandon a quest of the log through the game's own confirmation.
    abandon = function(id) return C.abandonQuest(id) end,
    nextOf = function(id) return C.nextOf and C.nextOf(id) or {} end,
    isImportant = function(...) return C.isImportant(...) end,
    -- A multiplier for what a quest is worth (a big upgrade as its reward, or further on in its chain): 1 or more.
    questValue = function(id) return C.questValue and C.questValue(id) or 1 end,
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
            if C.placeHeadBand then C.placeHeadBand(h) end
            C.paintHead(h)
            h.line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], C.headerArt and 0 or (C.headerLineAlpha or 0.45))
        end
        -- The painted look has no window: ink under the panel, a stroke of gold behind its title.
        if C.painted and not f.ink then
            f.ink = f:CreateTexture(nil, "BACKGROUND", nil, -7)
            f.ink:SetPoint("TOPLEFT", -12, 6)
            f.ink:SetPoint("BOTTOMRIGHT", 12, -6)
        end
        if f.ink then
            if C.painted then C.paintInk(f.ink, 0.96) end
            f.ink:SetShown(C.painted)
        end
        if h then
            if C.painted and not h.gold then
                h.gold = h:CreateTexture(nil, "BACKGROUND", nil, -5)
                h.gold:SetPoint("TOPLEFT", 0, 3)
                h.gold:SetPoint("BOTTOMRIGHT", -40, -3)
            end
            if h.gold then
                if C.painted then C.paintGold(h.gold, 0.55) end
                h.gold:SetShown(C.painted)
            end
        end
    end,
}
-- The setup guide changes the same settings the same way the settings page does.
ns.QT_SettingChanged = function(...) return C.settingChanged(...) end
ns.QT_SettingsBatch = function(changes) C.settingsChanged(changes) end
ns.QT_ChangeFontSize = function(...) return C.setSize(...) end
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

