-- Quest Tracker Pro, tracker: what a changed setting does, and the look editor page of Monra Addons.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local FONT_MAX, FONT_MIN, QDB, applyFonts, checkNow = S.FONT_MAX, S.FONT_MIN, S.QDB, S.applyFonts, S.checkNow
local dbError, field, openCleanup, placeAlert, placeBig = S.dbError, S.field, S.openCleanup, S.placeAlert, S.placeBig
local placeFrame, setBlizzardMuted, settings, showAlert = S.placeFrame, S.setBlizzardMuted, S.settings, S.showAlert

---------------------------------------------------------------------------
-- The open look editor
---------------------------------------------------------------------------

local pages = {}

local function refreshPage()
    for _, pg in ipairs(pages) do
        if pg:IsVisible() then pg.refreshTheme() end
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

-- A true / false setting changed (Monra Addons or the setup guide): everything that depends on it follows.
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

-- The look editor (theme cards, sample and settings side by side), drawn into `parent`: a page of Monra Addons.
ns.LOOK_WIDTH = 886
function ns.BuildLookEditor(parent)
    local pg = CreateFrame("Frame", nil, parent)
    pg:SetPoint("TOPLEFT")
    pg:SetSize(ns.LOOK_WIDTH, 1)
    local y = ns.Theme.BuildOptions(pg, -6, ns.LOOK_WIDTH, ns.Theme.NotifyChange or C.refreshTheme, true)
    pg:SetHeight(8 - y)
    pages[#pages + 1] = pg
    pg:SetScript("OnShow", pg.refreshTheme)
    return pg
end

-- For the Tracker/ files after this one.
S.refreshPage = refreshPage
