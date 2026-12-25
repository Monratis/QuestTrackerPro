-- Quest Tracker Pro, tracker: The settings page in the main window.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local FONT_MAX, FONT_MIN, QDB, applyFonts, areaName, checkNow = S.FONT_MAX, S.FONT_MIN, S.QDB, S.applyFonts, S.areaName, S.checkNow
local dbError, field, here, openCleanup, placeAlert, placeBig = S.dbError, S.field, S.here, S.openCleanup, S.placeAlert, S.placeBig
local placeFrame, readHere, setBlizzardMuted, settings, showAlert = S.placeFrame, S.readHere, S.setBlizzardMuted, S.settings, S.showAlert

---------------------------------------------------------------------------
-- Settings page in the main window
---------------------------------------------------------------------------

local pages = {}

local function refreshPage()
    local anyVisible = false
    for _, pg in ipairs(pages) do
        if pg:IsVisible() then anyVisible = true; break end
    end
    if not anyVisible then return end
    local s = settings()
    local statusText
    if dbError then
        statusText = "|cffff6060" .. L.QT_NO_DB:format(dbError) .. "|r"
    else
        readHere()
        local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
        local version = getMeta and getMeta("QuestieDB", "Version") or "?"
        local state = C.indexState == "ready" and "" or ("  " .. L.QT_LOADING)
        local wwtLine = ""
        if type(_G.WhoWonThatAPI) == "table" then
            local wv = getMeta and getMeta("WhoWonThat", "Version") or ""
            wwtLine = "\nMonra - Who Won That " .. (wv ~= "" and wv or "active")
        end
        statusText = ("QuestieDB %s%s\n%s%s"):format(version, wwtLine,
            L.QT_AREA:format(areaName(here.area) .. (here.area and (" (" .. here.area .. ")") or "")), state)
    end
    for _, pg in ipairs(pages) do
        if pg:IsVisible() then
            for key, cb in pairs(pg.checks) do cb:SetChecked(s[key] and true or false) end
            if pg.showSize then pg.showSize() end
            if pg.showBagLimit then pg.showBagLimit() end
            if pg.refreshTheme then pg.refreshTheme() end
            pg.status:SetText(statusText)
            pg.fit()
        end
    end
end

function C.refreshTheme()
    applyFonts()
    if C.skinTracker then C.skinTracker() end
    if C.skinAlert then C.skinAlert() end
    if C.skinToasts then C.skinToasts() end
    if C.skinLootBanner then C.skinLootBanner() end
    if C.skinItemButtons then C.skinItemButtons() end
    if C.skinDetails then C.skinDetails() end
    if C.frame then
        C.frame:SetWidth(C.WIDTH)
        C.scroll:SetWidth(C.WIDTH - 2 * C.PAD)
        C.content:SetWidth(C.WIDTH - 2 * C.PAD)
    end
    C.queueRender(true)
    refreshPage()
end

-- The first render after login read the QuestieDB data of every quest in the log in one frame (its first read of a quest
-- is the slow one) and hit the game's "script ran too long". Read it a few ms per frame first, then draw.
function C.warmThenRefresh()
    local keys = { "name", "objectives", "sourceItemId", "requiredSourceItems", "startedBy", "finishedBy", "zoneOrSort",
        "preQuestSingle", "preQuestGroup" }
    local ids = {}
    if QDB and C_QuestLog and C_QuestLog.GetNumQuestLogEntries then
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            if info and not info.isHeader and info.questID then ids[#ids + 1] = info.questID end
        end
    end
    local clock = debugprofilestop
    if #ids == 0 or not clock then
        C.refreshTheme()
        return
    end
    local n = -1
    local deadline = GetTime() + 15 -- never leave the tracker undrawn, whatever goes wrong below
    C.warming = true
    -- Blizzard's tracker is muted by the render, which waits: mute it now so it never shows meanwhile.
    if settings().enabled and not dbError then setBlizzardMuted(true) end
    -- Skins, fonts and the settings page do not need the data: apply them now (the render itself waits).
    C.refreshTheme()
    local waiter = CreateFrame("Frame")
    waiter:SetScript("OnUpdate", function(self)
        local ok, done = pcall(function()
            -- The first read of a field a quest lacks makes QuestieDB list every quest ID: a frame of its own.
            if n < 0 then
                n = 0
                pcall(QDB.Quest.GetAllIds)
                return false
            end
            local start = clock()
            while n < #ids and clock() - start < 5 do
                n = n + 1
                for _, key in ipairs(keys) do field(QDB.Quest, ids[n], key) end
            end
            return n >= #ids
        end)
        if done or not ok or GetTime() > deadline then
            self:SetScript("OnUpdate", nil)
            self:Hide()
            C.warming = nil
            C.refreshTheme()
        end
    end)
end

-- A true / false setting changed (the settings page or the setup guide): everything that depends on it follows.
function C.settingChanged(key, value)
    settings()[key] = value
    if value then ns.Conflicts.OurSettingOn(key) end
    C.settingsChanged({ [key] = value })
end

-- Several settings at once (the settings panel's "Defaults"): everything follows once, not once per setting, and
-- nothing is taken back from Questie (only a switch turned on by hand does that).
function C.settingsChanged(changes)
    local s = settings()
    for key, value in pairs(changes) do s[key] = value end
    if changes.itemAlert == false and C.alertFrame and C.alertFrame.questID then C.alertFrame:Hide() end
    if changes.lootReminder == false and ns.LootReminder and ns.LootReminder.Reset then
        ns.LootReminder.Reset()
    end
    if changes.itemAlert ~= nil or changes.itemButton ~= nil then checkNow() end
    if changes.plater ~= nil and ns.Plater_Refresh then ns.Plater_Refresh() end
    if (changes.plateIcons ~= nil or changes.plater ~= nil) and ns.PlateIcons_Refresh then
        ns.PlateIcons_Refresh()
    end
    if ns.EasyTank and ns.EasyTank.RefreshAll and (changes.easyTank ~= nil or changes.easyTankGPS ~= nil
        or changes.easyTankOpenMap ~= nil) then
        ns.EasyTank.RefreshAll()
    end
    if C.redrawMapAreas then C.redrawMapAreas() end
    if ns.QG_Refresh then ns.QG_Refresh() end
    if ns.PartyMap_Refresh then ns.PartyMap_Refresh() end
    if ns.ObjectiveMap_Refresh then ns.ObjectiveMap_Refresh() end
    if ns.Gather_Refresh then ns.Gather_Refresh() end
    if ns.RouteMap_Refresh then ns.RouteMap_Refresh() end
    if ns.DungeonDoors_Refresh then ns.DungeonDoors_Refresh() end
    -- (the route is planned again over the other kind of distance)
    if (changes.realPaths ~= nil or changes.routeOrder ~= nil) and ns.Route then ns.Route.Clear() end
    if ns.Arrow and (changes.arrowRoute ~= nil or changes.waypointArrow ~= nil or changes.routePickups ~= nil) then ns.Arrow.Follow(true) end
    if ns.Trail and (changes.routeTrail ~= nil or changes.waypointArrow ~= nil) then ns.Trail.Refresh() end
    if ns.ArrowPanel and (changes.arrowAttached ~= nil or changes.enabled ~= nil or changes.arrowPanelOpen ~= nil) then
        ns.ArrowPanel.Refresh(true)
    end
    if changes.realPaths ~= nil then
        if ns.Walk then ns.Walk.Reset() end
        if ns.Next then ns.Next.Forget() end
    end
    if C.shopRefresh then C.shopRefresh() end
    C.queueRender(true)
    refreshPage()
end

-- The tracker's text size, one step up or down.
function C.setSize(delta)
    local s = settings()
    s.fontSize = math.max(FONT_MIN, math.min(FONT_MAX, (s.fontSize or 13) + delta))
    applyFonts()
    if C.frame then
        C.frame:SetWidth(C.WIDTH)
        C.scroll:SetWidth(C.WIDTH - 2 * C.PAD)
        C.content:SetWidth(C.WIDTH - 2 * C.PAD)
    end
    C.queueRender(true)
    refreshPage()
    if ns.UpgradeWindow then ns.UpgradeWindow.Restyle() end
end

-- The bags-full dungeon alert's limit (free slots), one step up or down.
function C.setBagsFullThreshold(delta)
    local s = settings()
    s.bagsFullThreshold = math.max(1, math.min(30, (tonumber(s.bagsFullThreshold) or 6) + delta))
    refreshPage()
end

-- Every window of the tracker back where it starts.
function C.resetPositions()
    settings().pos = nil
    settings().width = nil
    settings().maxHeight = nil
    settings().collapsed = false
    settings().autoFolded = nil
    settings().itemPos = nil
    settings().alertPos = nil
    settings().toastPos = nil
    settings().lootReminderPos = nil
    if ns.UpgradeWindow then ns.UpgradeWindow.ResetPosition() end
    C.applySize()
    C.placeToasts(true)
    if C.placeLootBanner then C.placeLootBanner(true) end
    if C.frame then
        C.frame:SetWidth(C.WIDTH)
        C.scroll:SetWidth(C.WIDTH - 2 * C.PAD)
        C.content:SetWidth(C.WIDTH - 2 * C.PAD)
        placeFrame()
    end
    if C.big then
        if InCombatLockdown() then C.syncPending = true else placeBig() end
    end
    if C.alertFrame then placeAlert() end
    if ns.EasyTank and ns.EasyTank.ResetPosition then ns.EasyTank.ResetPosition() end
    C.queueRender(true)
end

-- Shows the alert until right-clicked, to drag it where it should appear.
function C.moveAlert()
    showAlert(L.QT_ALERT_DEMO, nil, true)
    C.placeToasts()
end

function C.openCleanup()
    if not dbError then openCleanup() end
end

-- The page scrolls: the options do not fit the window's height, and long labels wrap to its width.
local PAGE_W = 386          -- default scroll child width (the 420 window, less the scroll bar)

local function build(p, width)
    local pageW = width or PAGE_W
    local labelW = pageW - 14 - 26 - 8
    local sf = CreateFrame("ScrollFrame", nil, p, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 4, -2)
    sf:SetPoint("BOTTOMRIGHT", -30, 8)
    if ns.Theme and ns.Theme.SkinScrollBar and sf.ScrollBar then
        ns.Theme.SkinScrollBar(sf.ScrollBar)
    end
    local pg = CreateFrame("Frame", nil, sf)
    pg:SetSize(pageW, 1)
    sf:SetScrollChild(pg)
    pg.checks = {}
    pg.fit = function()
        if not pg.status then return end
        local _, _, _, _, top = pg.status:GetPoint(1)
        pg:SetHeight(math.max(1, -top + pg.status:GetStringHeight() + 12))
    end
    local y = -6
    local function check(key, text)
        local cb = ns.MakeCheck(pg, 10, y, text, function(self)
            C.settingChanged(key, self:GetChecked() and true or false)
        end)
        -- A long label wraps under itself, next to the box.
        cb.label:ClearAllPoints()
        cb.label:SetPoint("TOPLEFT", cb, "TOPRIGHT", 2, -5)
        cb.label:SetWidth(labelW)
        cb.label:SetJustifyH("LEFT")
        cb.label:SetWordWrap(true)
        pg.checks[key] = cb
        y = y - math.max(24, cb.label:GetStringHeight() + 10)
    end
    -- With the game's settings panel (Panel.lua) the switches live there: this window is the look editor.
    local native = ns.settingsCategory ~= nil
    if not native then
    check("enabled", L.QT_ENABLE)
    check("locked", L.QT_LOCK)
    check("padShow", L.QT_PAD_SHOW)
    check("combatCollapse", L.OPT_COMBAT_COLLAPSE)
    check("combatHide", L.OPT_COMBAT_HIDE)
    check("instanceCollapse", L.OPT_INST_COLLAPSE)
    check("instanceHide", L.OPT_INST_HIDE)
    check("taskRewards", L.OPT_TASK_REWARDS)
    check("findGroup", L.OPT_FIND_GROUP)
    check("itemButton", L.QT_ITEM_BIG)
    check("itemAlert", L.QT_ITEM_ALERT)
    check("hintsEverywhere", L.QT_HINTS)
    check("dropRates", L.QT_DROP_RATES)
    check("reminders", L.QT_REMINDERS)
    check("bagsFullReminder", L.QT_BAGS_FULL_OPT)
    check("shopHighlight", L.QT_SHOP_HIGHLIGHT)
    check("shopAutoBuy", L.QT_SHOP_AUTOBUY)
    check("autoRepair", ns.VendorNote(L.QT_AUTO_REPAIR))
    check("autoSellJunk", ns.VendorNote(L.QT_AUTO_SELL_JUNK))
    check("lootToast", L.QT_LOOT_TOAST)
    check("hideBlizzMsgs", L.QT_HIDE_BLIZZ)
    check("turnInAdvice", L.QT_TURNIN_OPT)
    check("paceFooter", L.QT_PACE_OPT)
    check("routeOrder", L.QT_ROUTE_OPT)
    check("routePickups", L.QT_PICKUP_OPT)
    check("hearthHint", L.QT_HEARTH_OPT)
    check("whereNext", L.QT_NEXT_OPT)
    check("realPaths", L.QT_REAL_PATHS)
    check("autoTurnIn", L.QT_AUTO_TURNIN)
    check("autoAccept", L.QT_AUTO_ACCEPT)
    check("autoAbandonGrey", L.QT_AUTO_ABANDON)
    check("autoShareDungeon", L.QT_AUTO_SHARE_DUNGEON)
    check("autoShareZone", L.QT_AUTO_SHARE_ZONE)
    check("wwtIntegration", L.QT_WWT_OPT)
    check("partyProgress", L.QT_PARTY_OPT)
    check("partyTogether", L.QT_TOGETHER_OPT)
    check("partyMap", L.QT_PARTY_MAP)
    check("partyMapMinimap", L.QT_GIVERS_MINIMAP)
    check("plater", L.QT_PLATER_OPT)
    check("questTooltips", L.QT_TOOLTIPS_OPT)
    check("questLinks", L.QT_LINKS_OPT)
    check("linkWindow", L.QT_LINK_WINDOW)
    check("announceProgress", L.QT_ANNOUNCE_OPT)
    check("mapAreas", L.QT_MAP_AREAS)
    check("objectiveMap", L.QT_OBJ_MAP)
    check("objectiveMapMinimap", L.QT_GIVERS_MINIMAP)
    check("routeMap", L.QT_ROUTE_MAP)
    check("gatherNodes", L.QT_GATHER)
    check("gatherMinimap", L.QT_GATHER_MINIMAP)
    check("questGivers", L.QT_GIVERS)
    check("questGiversMinimap", L.QT_GIVERS_MINIMAP)
    check("questGiversLow", L.QT_GIVERS_LOW)
    check("questGiversRepeat", L.QT_GIVERS_REPEAT)
    check("questGiversProf", L.QT_GIVERS_PROF)
    check("escortAlert", L.QT_ESCORT_OPT)
    check("rareAlert", L.QT_RARE_OPT)
    check("lootReminder", L.QT_LOOT_REMIND_OPT)
    check("lootReminderParty", L.QT_LOOT_PARTY_OPT)
    check("easyTank", L.OPT_ET_ENABLE)
    check("easyTankGPS", L.OPT_ET_GPS)
    check("easyTankOpenMap", L.OPT_ET_OPENMAP)
    -- The bags-full dungeon alert's limit: - / + buttons.
    local bagLabel = pg:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    bagLabel:SetPoint("TOPLEFT", 14, y - 6)
    pg.showBagLimit = function()
        bagLabel:SetText(L.OPT_BAGS_FULL_LIMIT .. ": " .. tostring(settings().bagsFullThreshold or 6))
    end
    local fewer = ns.MakeButton(pg, "-", 28)
    fewer:SetPoint("LEFT", bagLabel, "RIGHT", 10, 0)
    fewer:SetScript("OnClick", function() C.setBagsFullThreshold(-1) end)
    local more = ns.MakeButton(pg, "+", 28)
    more:SetPoint("LEFT", fewer, "RIGHT", 4, 0)
    more:SetScript("OnClick", function() C.setBagsFullThreshold(1) end)
    pg.showBagLimit()
    y = y - 30
    end

    -- Text size of the tracker: - / + buttons. The wide look editor has it in its Layout part instead.
    local inEditor = native and pageW >= 700
    if not inEditor then
    local sizeLabel = pg:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    sizeLabel:SetPoint("TOPLEFT", 14, y - 6)
    pg.showSize = function()
        sizeLabel:SetText(L.QT_FONT_SIZE:format(settings().fontSize or 13))
    end
    local smaller = ns.MakeButton(pg, "-", 28)
    smaller:SetPoint("LEFT", sizeLabel, "RIGHT", 10, 0)
    smaller:SetScript("OnClick", function() C.setSize(-1) end)
    local bigger = ns.MakeButton(pg, "+", 28)
    bigger:SetPoint("LEFT", smaller, "RIGHT", 4, 0)
    bigger:SetScript("OnClick", function() C.setSize(1) end)
    pg.showSize()
    y = y - 30
    end

    if ns.Theme and ns.Theme.BuildOptions then
        y = ns.Theme.BuildOptions(pg, y, pageW, ns.Theme.NotifyChange or C.refreshTheme,
            inEditor)
    end

    if not native then
    local reset = ns.MakeButton(pg, L.QT_RESET, 170)
    reset:SetPoint("TOPLEFT", 12, y - 4)
    reset:SetScript("OnClick", C.resetPositions)
    -- Shows the alert until right-clicked, to drag it where it should appear.
    local moveAlert = ns.MakeButton(pg, L.QT_ALERT_MOVE, 170)
    moveAlert:SetPoint("LEFT", reset, "RIGHT", 8, 0)
    moveAlert:SetScript("OnClick", C.moveAlert)
    local clean = ns.MakeButton(pg, L.QC_OPEN, 348)
    clean:SetPoint("TOPLEFT", reset, "BOTTOMLEFT", 0, -6)
    clean:SetScript("OnClick", C.openCleanup)
    -- Who does the features another addon (Questie, Monra Bag System...) does too: the shared window.
    local shared = ns.MakeButton(pg, L.CF_OPEN, 348)
    shared:SetPoint("TOPLEFT", clean, "BOTTOMLEFT", 0, -6)
    shared:SetScript("OnClick", function() ns.Conflicts.Open() end)
    -- The setup guide again (Setup.lua).
    local guide = ns.MakeButton(pg, L.SU_OPEN, 348)
    guide:SetPoint("TOPLEFT", shared, "BOTTOMLEFT", 0, -6)
    guide:SetScript("OnClick", function()
        if ns.ShowSetup then ns.ShowSetup() end
    end)
    y = y - 114
    end

    pg.status = pg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    pg.status:SetPoint("TOPLEFT", 12, y - 6)
    pg.status:SetWidth(pageW - 24)
    pg.status:SetJustifyH("LEFT")
    -- (the wide look editor fills the window exactly: no status line under it, nothing to scroll)
    if inEditor then
        pg.status:Hide()
        pg.fit = function() pg:SetHeight(math.max(1, -y)) end
        if sf.ScrollBar then
            sf.ScrollBar:SetAlpha(0)
            sf.ScrollBar:EnableMouse(false)
            sf.ScrollBar:Hide()
        end
    end

    pages[#pages + 1] = pg
    p:HookScript("OnShow", refreshPage)
    refreshPage()
end

ns.AddPage({ key = "quests", label = L.TAB_QUESTS, build = build, refresh = refreshPage })

-- For the Tracker/ files after this one.
S.refreshPage = refreshPage
