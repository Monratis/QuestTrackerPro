-- Quest Tracker Pro: its settings, pages of Monra Addons (Esc menu), laid out like Who Won That's: a main page (general, look, tools) and one page per topic, each option a short name with its full
-- description in the tooltip. Values are saved straight into QuestTrackerProDB.quests (per character); every change
-- goes through the tracker's own settingChanged (ns.QT_SettingChanged), the same way as the setup guide.
-- The look editor and the tracker sections are pages the addon draws itself (canvas pages of the hub).
local _, ns = ...
local L = ns.L

local function S()
    return ns.InitDB().quests
end

-- The defaults of InitDB (Core.lua), for the panel's "Defaults" button.
local DEFAULTS = {
    enabled = true, locked = false, padShow = true, combatCollapse = false, combatHide = false,
    instanceCollapse = false, instanceHide = false, taskRewards = false, findGroup = true, easyTankShare = true, fontSize = 13, theme = "auto",
    turnInAdvice = true, paceFooter = true, routeOrder = true, routePickups = true, hearthHint = true, flightReminder = true, whereNext = true, realPaths = true, routeMap = true, routeMapMinimap = true, waypointArrow = true, arrowRoute = true, arrowSound = false, arrowTracks = false, arrowAttached = true, arrowPanelOpen = false, routeTrail = true, reminders = true, bagsFullReminder = true, bagsFullThreshold = 6, mapAreas = true, mapInfo = true, dungeonEntrances = true, objectiveMap = true, objectiveMapMinimap = true,
    gatherNodes = true, gatherMinimap = true, gatherWorldMap = true, gatherOnlyCan = false,
    gatherMastercraft = true, gatherGatherMate = true,
    itemButton = true, itemAlert = true, lootToast = true, hideBlizzMsgs = true, dropRates = true,
    hintsEverywhere = false, shopHighlight = true, shopAutoBuy = false,
    autoRepair = true, autoSellJunk = true,
    questGivers = true, questGiversMinimap = true, questGiversLow = false, questGiversRepeat = true,
    questGiversProf = true, escortAlert = true, rareAlert = true,
    autoAccept = true, autoTurnIn = true, autoAbandonGrey = false, autoShareDungeon = true, autoShareZone = true,
    partyProgress = true, partyTogether = true, partyMap = true, partyMapMinimap = true, announceProgress = false, questTooltips = true, questLinks = true,
    linkWindow = true, wwtIntegration = true, plater = true, plateIcons = true, questMarker = "square", lootReminder = true,
    lootReminderParty = true, weeklyHideDone = true, ahUpgrades = true, upgradeWindow = true, scoreMarks = true, ahScanOwn = true, trainerList = true, trainerAnnounce = true, spellBookPanel = true, talentPlan = true, talentAutoLearn = true, levelUpScreen = true, easyTank = false, easyTankGPS = true, easyTankOpenMap = true,
}

-- A toggle changed in the panel: what depends on it follows (conflicts with Questie, the tracker, the maps). The
-- changes of one moment go together: "Defaults" changes them all at once, and the tracker is drawn again once.
local queued
local function flush()
    local changes = queued
    queued = nil
    local key, value = next(changes)
    if next(changes, key) == nil then
        if ns.QT_SettingChanged then ns.QT_SettingChanged(key, value) end
    elseif ns.QT_SettingsBatch then
        ns.QT_SettingsBatch(changes)
    end
end
local function changed(key)
    return function(_, value)
        if not queued then
            queued = {}
            C_Timer.After(0, flush)
        end
        queued[key] = value and true or false
    end
end

---------------------------------------------------------------------------
-- Tracker sections: which show and in what order (sectionHidden, sectionOrder), and the dungeon groups
-- (groupDungeons). A page we draw ourselves: the settings list cannot reorder rows.
---------------------------------------------------------------------------

local SEC_ROW = 26

local function sectionsChanged()
    if ns.QT_Sections then ns.QT_Sections.changed() end
end

local function buildSections(parent)
    local api = ns.QT_Sections
    local n = #api.defaults
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(320, 118 + n * SEC_ROW)
    f:SetPoint("TOPLEFT")

    local hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    hint:SetPoint("TOPLEFT", 14, -8)
    hint:SetPoint("TOPRIGHT", -14, -8)
    hint:SetJustifyH("LEFT")
    hint:SetText(L.SEC_HINT)

    local function move(key, delta)
        local order = api.order()
        for i, k in ipairs(order) do
            if k == key then
                local j = i + delta
                if j >= 1 and j <= #order then
                    order[i], order[j] = order[j], order[i]
                    S().sectionOrder = order
                    sectionsChanged()
                    f:Refresh()
                end
                return
            end
        end
    end

    f.rows = {}
    local checks = {}
    for i = 1, n do
        local row = CreateFrame("Frame", nil, f)
        row:SetSize(292, SEC_ROW)
        row:SetPoint("TOPLEFT", 14, -48 - (i - 1) * SEC_ROW)
        row.check = ns.MakeCheck(row, 0, -1, "", function(self)
            local hidden = S().sectionHidden
            hidden[row.key] = not self:GetChecked() or nil
            sectionsChanged()
        end)
        checks[#checks + 1] = row.check
        local function arrow(rot, delta, x)
            local b = CreateFrame("Button", nil, row)
            b:SetSize(20, 20)
            b:SetPoint("RIGHT", x, 0)
            local t = b:CreateTexture(nil, "ARTWORK")
            t:SetAllPoints()
            t:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
            if t.SetRotation then t:SetRotation(rot) end
            b.tex = t
            local hl = b:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetTexture("Interface\\Buttons\\UI-Common-MouseHilight")
            hl:SetBlendMode("ADD")
            b.hl = hl
            b:SetScript("OnClick", function() move(row.key, delta) end)
            return b
        end
        row.up = arrow(math.pi / 2, -1, -24)
        row.down = arrow(-math.pi / 2, 1, 0)
        row.check.label:SetPoint("RIGHT", row.up, "LEFT", -6, 0)
        row.check.label:SetJustifyH("LEFT")
        row.check.label:SetWordWrap(false)
        f.rows[i] = row
    end

    local y = -48 - n * SEC_ROW - 6
    f.group = ns.MakeCheck(f, 14, y, L.SEC_GROUP, function(self)
        S().groupDungeons = self:GetChecked() and true or false
        sectionsChanged()
    end)
    checks[#checks + 1] = f.group
    -- the label wraps inside the window
    f.group.label:SetPoint("RIGHT", f, "RIGHT", -10, 0)
    f.group.label:SetJustifyH("LEFT")
    f.group.label:SetWordWrap(true)
    f.group:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(L.SEC_GROUP, 1, 1, 1)
        GameTooltip:AddLine(L.SEC_GROUP_TIP, nil, nil, nil, true)
        GameTooltip:Show()
    end)
    f.group:SetScript("OnLeave", ns.HideTooltip)

    local reset = ns.MakeButton(f, L.SEC_RESET, 100)
    reset:SetPoint("BOTTOMRIGHT", -12, 10)
    reset:SetScript("OnClick", function()
        local s = S()
        s.sectionOrder = nil
        wipe(s.sectionHidden)
        s.groupDungeons = true
        sectionsChanged()
        f:Refresh()
    end)

    function f:Refresh()
        local s = S()
        local order = api.order()
        for i, key in ipairs(order) do
            local row = self.rows[i]
            if row then
                row.key = key
                row.check:SetChecked(not s.sectionHidden[key])
                row.check.label:SetText(api.label(key))
                row.up:SetEnabled(i > 1)
                row.up.tex:SetAlpha(i > 1 and 1 or 0.25)
                if row.up.hl then row.up.hl:SetAlpha(i > 1 and 1 or 0) end
                row.down:SetEnabled(i < #order)
                row.down.tex:SetAlpha(i < #order and 1 or 0.25)
                if row.down.hl then row.down.hl:SetAlpha(i < #order and 1 or 0) end
            end
        end
        self.group:SetChecked(s.groupDungeons ~= false)
    end
    f:SetScript("OnShow", f.Refresh)
    f:Refresh()
    return f
end

-- A page of the hub drawn by us: a host of the hub's kind with our frame in it.
local function Canvas(api, parent, title, width, build)
    local host = CreateFrame("Frame", nil, UIParent)
    host:Hide()
    local board = build(host)
    host:SetSize(width, board:GetHeight())
    api.Settings.RegisterCanvasLayoutSubcategory(parent, host, title)
end

-- Turns the hub to our page with this title.
local function ShowHubPage(title)
    local model = MonraHub and MonraHub.Model and MonraHub:Model("QuestTrackerPro")
    for i, page in ipairs(model and model.pages or {}) do
        if page.title == title then return MonraHub:ShowPage(i) end
    end
end

function ns.OpenSectionsPage()
    if ns.OpenPanel() then ShowHubPage(L.OPT_SECTIONS) end
end

-- Opens Esc > Options > AddOns > Quest Tracker Pro. Returns false if the panel is unavailable.
function ns.OpenPanel()
    if MonraHub and MonraHub.OpenAt then return MonraHub:OpenAt("QuestTrackerPro") end
    if ns.settingsCategory and Settings and Settings.OpenToCategory then
        if InCombatLockdown and InCombatLockdown() then return false end
        local ok = pcall(Settings.OpenToCategory, ns.settingsCategory:GetID())
        return ok
    end
    return false
end

-- The panel is split into pages (the addon's entry in the options list, with one sub-page per topic), so each page
-- stays short. A game without sub-pages gets everything on one page, each page's name as a section header.
-- Returns true when the panel was registered.
function ns.RegisterPanel(api) -- api: fill the Monra Addons hub instead of the game's panel
    if ns.settingsCategory and not api then return true end
    -- With the Monra Addons hub there is no panel of our own: only the missing settings get their defaults, which
    -- the game's panel would otherwise give them.
    if not api and MonraHub and MonraHub.OpenAt then
        local db = S()
        for key, value in pairs(DEFAULTS) do
            if db[key] == nil then db[key] = value end
        end
        ns.settingsCategory = MonraHub.category or true -- the switches live there, not in the look editor
        return true
    end
    local Settings = api and api.Settings or _G.Settings
    local SettingsPanel = api and api.SettingsPanel or _G.SettingsPanel
    local CreateSettingsListSectionHeaderInitializer = api and api.CreateSettingsListSectionHeaderInitializer
        or _G.CreateSettingsListSectionHeaderInitializer
    local CreateSettingsButtonInitializer = api and api.CreateSettingsButtonInitializer
        or _G.CreateSettingsButtonInitializer
    if not (Settings and Settings.RegisterVerticalLayoutCategory and Settings.RegisterAddOnSetting
        and Settings.CreateCheckbox and Settings.CreateDropdown and Settings.CreateControlTextContainer
        and Settings.RegisterAddOnCategory) then
        return false
    end
    local ok, err = pcall(function()
        local db = S()
        for key, value in pairs(DEFAULTS) do
            if db[key] == nil then db[key] = value end
        end
        local hasSlider = Settings.CreateSlider and Settings.CreateSliderOptions

        local main = Settings.RegisterVerticalLayoutCategory(L.TITLE)

        local function Layout(category)
            local panel = SettingsPanel
            local layout = panel and panel.GetLayout and panel:GetLayout(category)
            return layout and layout.AddInitializer and layout or nil
        end

        -- Section header (skipped quietly if this game version has no such widget)
        local function Header(category, text)
            local layout = Layout(category)
            if layout and CreateSettingsListSectionHeaderInitializer then
                layout:AddInitializer(CreateSettingsListSectionHeaderInitializer(text))
            end
        end

        local function AddButton(category, name, text, onClick, tooltip)
            local layout = Layout(category)
            if layout and CreateSettingsButtonInitializer then
                local row = CreateSettingsButtonInitializer(name, text, onClick, tooltip, true)
                layout:AddInitializer(row)
                return row
            end
        end

        local function Page(name)
            if Settings.RegisterVerticalLayoutSubcategory then
                local okSub, sub = pcall(Settings.RegisterVerticalLayoutSubcategory, main, name)
                if okSub and sub then return sub end
            end
            Header(main, name)
            return main
        end

        -- With the hub the settings are modules on one page, folded until clicked. Without it (the game's panel, or
        -- an older library) each keeps its own page: `page` puts it on one that is already there.
        local modular = api and api.CreateModuleInitializer
        local modules
        local function Module(name, key, page, plain)
            if not modular then
                if not page then return Page(name) end
                if page ~= main then Header(page, name) end
                return page
            end
            modules = modules or Page(L.OPT_PAGE_MODULES)
            Layout(modules):AddInitializer(api.CreateModuleInitializer(name, nil, "qtp." .. key, plain))
            return modules
        end

        local function register(category, key, varType, label)
            return Settings.RegisterAddOnSetting(category, "QTP_" .. key:upper(), key, db, varType, label,
                DEFAULTS[key])
        end

        -- A setting picked from pictures (PanelPictures.lua): only the hub draws them, and only from Monra -
        -- Libraries 1.3 on. Returns the row, or nil where the plain control is wanted.
        local function AddPicture(category, setting, cards, tooltip)
            local layout = api and api.CreatePictureChoiceInitializer and ns.PanelPictures and Layout(category)
            if not layout then return nil end
            local row = api.CreatePictureChoiceInitializer(setting, cards(), tooltip)
            layout:AddInitializer(row)
            return row
        end

        -- A checkbox shown as two pictures, on and off.
        local function AddShown(category, key, kind, label, tooltip)
            local setting = register(category, key, Settings.VarType.Boolean, label)
            setting:SetValueChangedCallback(changed(key))
            local row = AddPicture(category, setting, function() return ns.PanelPictures.OnOff(kind) end, tooltip)
            if not row then return Settings.CreateCheckbox(category, setting, tooltip) end
            row.offValue = false -- the module's switch turns it off too
            return row
        end

        local function AddBool(category, key, label, tooltip, onChange)
            local setting = register(category, key, Settings.VarType.Boolean, label)
            setting:SetValueChangedCallback(onChange or changed(key))
            return Settings.CreateCheckbox(category, setting, tooltip)
        end

        -- A switch that only means something while its parent is on: shown under it, greyed out with it off.
        local function AddSub(category, parentInit, parentKey, key, label, tooltip, onChange)
            local init = AddBool(category, key, label, tooltip, onChange)
            if init and init.SetParentInitializer and parentInit then
                init:SetParentInitializer(parentInit, function() return S()[parentKey] and true or false end)
            end
            return init
        end

        -- ===== Main page: general, look, tools =====
        Header(main, L.OPT_GENERAL)
        AddBool(main, "enabled", L.OPT_ENABLE, L.QT_ENABLE)
        AddBool(main, "locked", L.OPT_LOCK, L.QT_LOCK)
        AddBool(main, "padShow", L.OPT_PAD_SHOW, L.QT_PAD_SHOW)
        if hasSlider then
            local size = register(main, "fontSize", Settings.VarType.Number, L.OPT_FONT_SIZE)
            size:SetValueChangedCallback(function()
                if ns.QT_RefreshTheme then ns.QT_RefreshTheme() end
            end)
            local options = Settings.CreateSliderOptions(10, 18, 1)
            local mixin = _G.MinimalSliderWithSteppersMixin
            if mixin and mixin.Label and options.SetLabelFormatter then
                options:SetLabelFormatter(mixin.Label.Right, function(v) return tostring(v) end)
            end
            Settings.CreateSlider(main, size, options, L.OPT_FONT_SIZE_TIP)
        end

        Header(main, L.OPT_LOOK)
        local T = ns.Theme
        if T and T.LIST then
            local theme = register(main, "theme", Settings.VarType.String, L.OPT_THEME)
            theme:SetValueChangedCallback(function()
                if T.NotifyChange then T.NotifyChange() elseif ns.QT_RefreshTheme then ns.QT_RefreshTheme() end
            end)
            local function Options()
                local container = Settings.CreateControlTextContainer()
                for _, entry in ipairs(T.List()) do
                    if entry.id == "auto" or not T.IsThemeAvailable or T.IsThemeAvailable(entry.id) then
                        local label = (T.ThemeLabel and T.ThemeLabel(entry.id)) or ((entry.own or entry.shared) and entry.label or L[entry.labelKey]) or entry.id
                        container:Add(entry.id, label)
                    end
                end
                return container:GetData()
            end
            local themes = function() return ns.PanelPictures.Themes(db.theme) end
            if not AddPicture(main, theme, themes, L.OPT_THEME_TIP) then
                Settings.CreateDropdown(main, theme, Options, L.OPT_THEME_TIP)
            end
        end
        if api then
            AddButton(main, L.OPT_LOOK_EDITOR, L.OPT_OPEN, function() ShowHubPage(L.OPT_LOOK_EDITOR) end,
                L.OPT_LOOK_EDITOR_TIP)
        end

        Header(main, L.OPT_TOOLS)
        AddButton(main, L.OPT_POSITIONS, L.QT_RESET, function()
            if ns.QT_ResetPositions then ns.QT_ResetPositions() end
        end, L.OPT_POSITIONS_TIP)
        AddButton(main, L.OPT_ALERT, L.QT_ALERT_MOVE, function()
            if ns.QT_MoveAlert then ns.QT_MoveAlert() end
        end, L.OPT_ALERT_TIP)
        AddButton(main, L.OPT_CLEAN, L.OPT_CLEAN_BTN, function()
            if ns.QT_OpenCleanup then ns.QT_OpenCleanup() end
        end, L.QC_OPEN)
        AddButton(main, L.SU_TITLE, L.OPT_OPEN, function()
            if ns.ShowSetup then ns.ShowSetup() end
        end, L.OPT_SETUP_TIP)

        -- ===== The tracker =====
        local tracker = Module(L.SU_TRACKER_TITLE, "tracker")
        -- (how the tracker behaves, not a part of it: the module's switch leaves these alone)
        for _, o in ipairs({ { "combatCollapse", "OPT_COMBAT_COLLAPSE" }, { "combatHide", "OPT_COMBAT_HIDE" },
            { "instanceCollapse", "OPT_INST_COLLAPSE" }, { "instanceHide", "OPT_INST_HIDE" },
            { "taskRewards", "OPT_TASK_REWARDS" }, { "findGroup", "OPT_FIND_GROUP" } }) do
            local row = AddBool(tracker, o[1], L[o[2]], L[o[2]])
            if row then row.noSwitch = true end
        end
        AddBool(tracker, "turnInAdvice", L.OPT_TURNIN, L.QT_TURNIN_OPT)
        AddBool(tracker, "paceFooter", L.OPT_PACE, L.QT_PACE_OPT)
        AddBool(tracker, "hearthHint", L.OPT_HEARTH, L.QT_HEARTH_OPT)
        AddBool(tracker, "flightReminder", L.OPT_FLIGHT, L.QT_FLIGHT_OPT)
        AddBool(tracker, "whereNext", L.OPT_NEXT, L.QT_NEXT_OPT)
        AddBool(tracker, "reminders", L.OPT_REMINDERS, L.QT_REMINDERS)
        local bagsFull = AddBool(tracker, "bagsFullReminder", L.OPT_BAGS_FULL, L.QT_BAGS_FULL_OPT)
        if hasSlider then
            local limit = register(tracker, "bagsFullThreshold", Settings.VarType.Number, L.OPT_BAGS_FULL_LIMIT)
            local options = Settings.CreateSliderOptions(1, 30, 1)
            local mixin = _G.MinimalSliderWithSteppersMixin
            if mixin and mixin.Label and options.SetLabelFormatter then
                options:SetLabelFormatter(mixin.Label.Right, function(v) return tostring(v) end)
            end
            local init = Settings.CreateSlider(tracker, limit, options, L.OPT_BAGS_FULL_LIMIT_TIP)
            if init and init.SetParentInitializer and bagsFull then
                init:SetParentInitializer(bagsFull, function() return S().bagsFullReminder and true or false end)
            end
        end
        AddBool(tracker, "wwtIntegration", L.OPT_WWT, L.QT_WWT_OPT)
        if api then
            AddButton(tracker, L.OPT_SECTIONS, L.OPT_OPEN, function() ShowHubPage(L.OPT_SECTIONS) end, L.OPT_SECTIONS_TIP)
        end

        -- ===== Quest items =====
                local way = Module(L.MOD_ARROW, "arrow", tracker)
        local route = AddBool(way, "routeOrder", L.OPT_ROUTE, L.QT_ROUTE_OPT)
        AddSub(way, route, "routeOrder", "routePickups", L.OPT_PICKUP, L.QT_PICKUP_OPT)
        AddSub(way, route, "routeOrder", "routeMap", L.OPT_ROUTE_MAP, L.QT_ROUTE_MAP)
        AddBool(way, "realPaths", L.OPT_REAL_PATHS, L.QT_REAL_PATHS)
        local arrow = AddShown(way, "waypointArrow", "arrow", L.OPT_ARROW, L.QT_ARROW)
        AddSub(way, arrow, "waypointArrow", "routeTrail", L.OPT_ROUTE_TRAIL, L.QT_ROUTE_TRAIL)
        AddSub(way, arrow, "waypointArrow", "arrowSound", L.OPT_ARROW_SOUND, L.QT_ARROW_SOUND)
        AddSub(way, arrow, "waypointArrow", "arrowTracks", L.OPT_ARROW_TRACKS, L.QT_ARROW_TRACKS)

        local items = Module(L.SU_ITEMS_TITLE, "items")
        AddShown(items, "itemButton", "itemButton", L.OPT_ITEM_BIG, L.QT_ITEM_BIG)
        AddBool(items, "itemAlert", L.OPT_ITEM_ALERT, L.QT_ITEM_ALERT)
        local toast = AddShown(items, "lootToast", "lootToast", L.OPT_LOOT_TOAST, L.QT_LOOT_TOAST)
        AddSub(items, toast, "lootToast", "hideBlizzMsgs", L.OPT_HIDE_BLIZZ, L.QT_HIDE_BLIZZ)
        AddBool(items, "dropRates", L.OPT_DROP_RATES, L.QT_DROP_RATES)
        AddBool(items, "hintsEverywhere", L.OPT_HINTS, L.QT_HINTS)

        -- ===== At the vendor =====
        local vendor = Module(L.MOD_VENDOR, "vendor", items)
        AddBool(vendor, "shopHighlight", L.OPT_SHOP_HIGHLIGHT, L.QT_SHOP_HIGHLIGHT)
        AddBool(vendor, "shopAutoBuy", L.OPT_SHOP_AUTOBUY, L.QT_SHOP_AUTOBUY)
        -- Monra Bag System repairs and sells while its own options are on: theirs are the only switches then.
        local bags = _G.MonraBagSystemAPI
        local function BagsDo(name)
            local fn = type(bags) == "table" and bags[name]
            if type(fn) ~= "function" then return false end
            local ok, on = pcall(fn)
            return ok and on and true or false
        end
        if not BagsDo("Repairs") then
            AddBool(vendor, "autoRepair", L.OPT_AUTO_REPAIR, ns.VendorNote(L.QT_AUTO_REPAIR))
        end
        if not BagsDo("SellsJunk") then
            AddBool(vendor, "autoSellJunk", L.OPT_AUTO_SELL_JUNK, ns.VendorNote(L.QT_AUTO_SELL_JUNK))
        end

        -- ===== Map and minimap: quests to take =====
        local map = Module(L.OPT_PAGE_MAP, "map")
        local objectives = AddBool(map, "objectiveMap", L.OPT_OBJ_MAP, L.QT_OBJ_MAP)
        AddBool(map, "mapAreas", L.OPT_MAP_AREAS, L.QT_MAP_AREAS)
        AddBool(map, "mapInfo", L.OPT_MAP_LIST, L.QT_MAP_LIST)
        local givers = AddBool(map, "questGivers", L.OPT_GIVERS, L.QT_GIVERS .. "\n\n" .. L.OPT_GIVERS_LEGEND)
        AddSub(map, givers, "questGivers", "questGiversMinimap", L.OPT_GIVERS_MINIMAP, L.QT_GIVERS_MINIMAP)
        AddSub(map, givers, "questGivers", "questGiversRepeat", L.OPT_GIVERS_REPEAT, L.QT_GIVERS_REPEAT)
        AddSub(map, givers, "questGivers", "questGiversProf", L.OPT_GIVERS_PROF, L.QT_GIVERS_PROF)
        AddSub(map, givers, "questGivers", "questGiversLow", L.OPT_GIVERS_LOW, L.QT_GIVERS_LOW)
        AddBool(map, "dungeonEntrances", L.OPT_DUNGEONS_MAP, L.QT_DUNGEONS_MAP)
        -- ===== Gathering =====
        AddBool(map, "gatherNodes", L.OPT_GATHER, L.QT_GATHER)

        -- ===== Alerts and nameplates =====
        local alerts = Module(L.MOD_ALERTS, "alerts", map)
        AddBool(alerts, "escortAlert", L.OPT_ESCORT, L.QT_ESCORT_OPT)
        AddBool(alerts, "rareAlert", L.OPT_RARE, L.QT_RARE_OPT)
        AddBool(alerts, "plateIcons", L.OPT_PLATE_ICONS, L.QT_PLATE_ICONS_OPT)
        do
            local marker = register(alerts, "questMarker", Settings.VarType.String, L.OPT_QUEST_MARKER)
            marker:SetValueChangedCallback(function()
                if ns.PlateIcons_Refresh then ns.PlateIcons_Refresh() end
            end)
            local row = AddPicture(alerts, marker, function() return ns.PanelPictures.Marker() end, L.QT_QUEST_MARKER_OPT)
                or Settings.CreateDropdown(alerts, marker, function()
                local container = Settings.CreateControlTextContainer()
                container:Add("square", "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_6:0|t " .. L.OPT_MARKER_SQUARE)
                container:Add("star", "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:0|t " .. L.OPT_MARKER_STAR)
                container:Add("off", L.OPT_MARKER_OFF)
                return container:GetData()
            end, L.QT_QUEST_MARKER_OPT)
            if modular then row.offValue = "off" end -- the module's switch turns it off too
        end
        AddBool(alerts, "lootReminder", L.OPT_LOOT_REMIND, L.QT_LOOT_REMIND_OPT)
        if _G.Plater then AddBool(alerts, "plater", L.OPT_PLATER, L.QT_PLATER_OPT) end

        -- ===== Quests on autopilot =====
        local auto = Module(L.SU_AUTO_TITLE, "auto")
        AddBool(auto, "autoAccept", L.OPT_AUTO_ACCEPT, L.QT_AUTO_ACCEPT)
        AddBool(auto, "autoTurnIn", L.OPT_AUTO_TURNIN, L.QT_AUTO_TURNIN)
        AddBool(auto, "autoAbandonGrey", L.OPT_AUTO_ABANDON, L.QT_AUTO_ABANDON)
        AddBool(auto, "autoShareDungeon", L.OPT_AUTO_SHARE, L.QT_AUTO_SHARE_DUNGEON)
        AddBool(auto, "autoShareZone", L.OPT_AUTO_SHARE_ZONE, L.QT_AUTO_SHARE_ZONE)

        -- ===== Party and chat =====
        local group = Module(L.SU_GROUP_TITLE, "group")
        local party = AddBool(group, "partyProgress", L.OPT_PARTY, L.QT_PARTY_OPT)
        AddSub(group, party, "partyProgress", "partyTogether", L.OPT_PARTY_TOGETHER, L.QT_TOGETHER_OPT)
        AddSub(group, party, "partyProgress", "partyMap", L.OPT_PARTY_MAP, L.QT_PARTY_MAP)
        AddBool(group, "announceProgress", L.OPT_ANNOUNCE, L.QT_ANNOUNCE_OPT)
        AddSub(group, party, "partyProgress", "lootReminderParty", L.OPT_LOOT_PARTY, L.QT_LOOT_PARTY_OPT)
        AddBool(group, "questTooltips", L.OPT_TOOLTIPS, L.QT_TOOLTIPS_OPT)
        AddBool(group, "questLinks", L.OPT_LINKS, L.QT_LINKS_OPT)
        AddBool(group, "linkWindow", L.OPT_LINK_WINDOW, L.QT_LINK_WINDOW)

        -- ===== Trainer and talents =====
        local trainer_page = Module(L.MOD_TRAINER, "trainer", main)
        do
            local list = AddBool(trainer_page, "trainerList", L.OPT_TRAINER, L.QT_TRAINER, function()
                if ns.Conflicts then ns.Conflicts.Apply() end
                if ns.UpgradeWindow then ns.UpgradeWindow.Update() end
            end)
            AddSub(trainer_page, list, "trainerList", "trainerAnnounce", L.OPT_TRAINER_ANNOUNCE, L.QT_TRAINER_ANNOUNCE)
            AddSub(trainer_page, list, "trainerList", "spellBookPanel", L.OPT_SPELLBOOK_PANEL, L.QT_SPELLBOOK_PANEL, function()
                if ns.SpellBookPanel then ns.SpellBookPanel.Update() end
            end)
        end
        do
            local plan = AddBool(trainer_page, "talentPlan", L.OPT_TALENT_PLAN, L.QT_TALENT_PLAN, function()
                if ns.TalentPlan then ns.TalentPlan.Update() end
            end)
            AddSub(trainer_page, plan, "talentPlan", "talentAutoLearn", L.OPT_TALENT_AUTO, L.QT_TALENT_AUTO, function()
                if ns.TalentPlan then ns.TalentPlan.Update() end
            end)
        end
        AddBool(trainer_page, "levelUpScreen", L.OPT_LEVELUP, L.QT_LEVELUP, function()
            if not ns.Conflicts then return end
            -- (ticked: ours again if it was left to the other addon)
            if ns.InitDB().quests.levelUpScreen then ns.Conflicts.OurSettingOn("levelUpScreen") end
            ns.Conflicts.Apply()
            if ns.Auction and ns.Auction.Shared then ns.Auction.Shared.Update() end
            if ns.LevelUp then ns.LevelUp.LookAhead(2) end
        end)
        -- ===== Gear upgrades =====
        local upgrades_page = Module(L.MOD_UPGRADES, "upgrades", main)
        do
            AddBool(upgrades_page, "ahUpgrades", L.OPT_AH_UPGRADES, L.QT_AH_UPGRADES, function()
                if ns.Auction then ns.Auction.Update() end
            end)
        end
        do
            AddBool(upgrades_page, "upgradeWindow", L.OPT_UPGRADE_WINDOW, L.QT_UPGRADE_WINDOW, function()
                if ns.UpgradeWindow then ns.UpgradeWindow.Update() end
            end)
        end
        -- Who scores gear: only a question when a scoring addon is there beside our own weights.
        local A = ns.Auction
        if A and A.Engines and #A.Engines() > 1 then
            local scoring = Settings.RegisterAddOnSetting(upgrades_page, "QTP_SCORING", "engine", A.Settings(),
                Settings.VarType.String, L.OPT_SCORING, "")
            scoring:SetValueChangedCallback(function() A.EngineChanged() end)
            Settings.CreateDropdown(upgrades_page, scoring, function()
                local container = Settings.CreateControlTextContainer()
                container:Add("", L.OPT_SCORING_AUTO)
                for _, engine in ipairs(A.Engines()) do container:Add(engine.id, engine.name) end
                return container:GetData()
            end, L.OPT_SCORING_TIP)
        end
        AddBool(upgrades_page, "scoreMarks", L.OPT_SCORE_MARKS, L.QT_SCORE_MARKS, function()
            if ns.Auction and ns.Auction.Marks then ns.Auction.Marks.Forget() end
        end)

        -- ===== EasyTank =====
        local et = Module(L.OPT_PAGE_EASYTANK, "easytank", nil, true) -- its own switch is the first line
        local etOn = AddBool(et, "easyTank", L.OPT_ET_ENABLE, L.OPT_ET_ENABLE_TIP)
        AddSub(et, etOn, "easyTank", "easyTankGPS", L.OPT_ET_GPS, L.OPT_ET_GPS_TIP)
        AddSub(et, etOn, "easyTank", "easyTankOpenMap", L.OPT_ET_OPENMAP, L.OPT_ET_OPENMAP_TIP)
        AddSub(et, etOn, "easyTank", "easyTankShare", L.OPT_ET_SHARE, L.OPT_ET_SHARE_TIP)
        -- only where there is a window to show: elsewhere the same call would switch Dungeon Map off
        local toggle = AddButton(et, L.OPT_ET_TOGGLE, L.OPT_ET_TOGGLE_BTN, function()
            if ns.EasyTank and ns.EasyTank.ToggleGPS then ns.EasyTank.ToggleGPS() end
        end, L.OPT_ET_TOGGLE_TIP)
        if toggle and modular then
            toggle:SetParentInitializer(etOn, function()
                return ns.EasyTank and ns.EasyTank.HasWindow and ns.EasyTank.HasWindow() or false
            end)
        end
        AddButton(et, L.OPT_ET_RESET_POS, L.QT_RESET, function()
            if ns.EasyTank and ns.EasyTank.ResetPosition then ns.EasyTank.ResetPosition() end
        end, L.OPT_ET_RESET_POS_TIP)

        if api and T and ns.BuildLookEditor then
            Canvas(api, main, L.OPT_LOOK_EDITOR, ns.LOOK_WIDTH, ns.BuildLookEditor)
        end
        if api and ns.QT_Sections then Canvas(api, main, L.OPT_SECTIONS, 320, buildSections) end
        if ns.RegisterIntegrations then ns.RegisterIntegrations(main, Settings) end
        Settings.RegisterAddOnCategory(main)
        if not api then ns.settingsCategory = main end
    end)
    if not ok then
        if not api then ns.settingsCategory = nil end
        geterrorhandler()(err)
        return false
    end
    return true
end

if MonraHub then MonraHub:Register("QuestTrackerPro", ns.RegisterPanel) end
