-- Quest Tracker Pro: settings panel in Esc > Options > AddOns (Blizzard's Settings API), laid out like Who Won
-- That's: a main page (general, look, tools) and one page per topic, each option a short name with its full
-- description in the tooltip. Values are saved straight into QuestTrackerProDB.quests (per character); every change
-- goes through the tracker's own settingChanged (ns.QT_SettingChanged), the same way as the setup guide.
-- The look editor (theme cards with a preview) stays our own window: ns.OpenLookWindow (Core.lua).
local _, ns = ...
local L = ns.L

local function S()
    return ns.InitDB().quests
end

-- The defaults of InitDB (Core.lua), for the panel's "Defaults" button.
local DEFAULTS = {
    enabled = true, locked = false, fontSize = 13, theme = "auto",
    turnInAdvice = true, reminders = true, mapAreas = true,
    itemButton = true, itemAlert = true, lootToast = true, hideBlizzMsgs = true, dropRates = true,
    hintsEverywhere = false,
    questGivers = true, questGiversMinimap = true, questGiversLow = false, questGiversRepeat = true,
    questGiversProf = true, questGiversHigh = false,
    autoAccept = false, autoTurnIn = false, autoShareDungeon = true,
    partyProgress = true, announceProgress = false, questTooltips = true, questLinks = true,
    wwtIntegration = true, plater = true,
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

-- Opens Esc > Options > AddOns > Quest Tracker Pro. Returns false if the panel is unavailable.
function ns.OpenPanel()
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
function ns.RegisterPanel()
    if ns.settingsCategory then return true end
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
            local panel = _G.SettingsPanel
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
                layout:AddInitializer(CreateSettingsButtonInitializer(name, text, onClick, tooltip, true))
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

        local function register(category, key, varType, label)
            return Settings.RegisterAddOnSetting(category, "QTP_" .. key:upper(), key, db, varType, label,
                DEFAULTS[key])
        end

        local function AddBool(category, key, label, tooltip, onChange)
            local setting = register(category, key, Settings.VarType.Boolean, label)
            setting:SetValueChangedCallback(onChange or changed(key))
            return Settings.CreateCheckbox(category, setting, tooltip)
        end

        -- A switch that only means something while its parent is on: shown under it, greyed out with it off.
        local function AddSub(category, parentInit, parentKey, key, label, tooltip)
            local init = AddBool(category, key, label, tooltip)
            if init and init.SetParentInitializer and parentInit then
                init:SetParentInitializer(parentInit, function() return S()[parentKey] and true or false end)
            end
            return init
        end

        -- ===== Main page: general, look, tools =====
        Header(main, L.OPT_GENERAL)
        AddBool(main, "enabled", L.OPT_ENABLE, L.QT_ENABLE)
        AddBool(main, "locked", L.OPT_LOCK, L.QT_LOCK)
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
                for _, entry in ipairs(T.LIST) do
                    if entry.id == "auto" or not T.IsThemeAvailable or T.IsThemeAvailable(entry.id) then
                        local label = (T.ThemeLabel and T.ThemeLabel(entry.id)) or L[entry.labelKey] or entry.id
                        container:Add(entry.id, label)
                    end
                end
                return container:GetData()
            end
            Settings.CreateDropdown(main, theme, Options, L.OPT_THEME_TIP)
        end
        AddButton(main, L.OPT_LOOK_EDITOR, L.OPT_OPEN, function()
            if ns.OpenLookWindow then ns.OpenLookWindow() end
        end, L.OPT_LOOK_EDITOR_TIP)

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
        if ns.Conflicts and ns.Conflicts.Any and ns.Conflicts.Any() then
            AddButton(main, L.OPT_SHARED, L.OPT_SHARED_BTN, function() ns.Conflicts.Open() end, L.CF_OPEN)
        end
        AddButton(main, L.SU_TITLE, L.OPT_OPEN, function()
            if ns.ShowSetup then ns.ShowSetup() end
        end, L.OPT_SETUP_TIP)

        -- ===== The tracker =====
        local tracker = Page(L.SU_TRACKER_TITLE)
        AddBool(tracker, "turnInAdvice", L.OPT_TURNIN, L.QT_TURNIN_OPT)
        AddBool(tracker, "reminders", L.OPT_REMINDERS, L.QT_REMINDERS)
        AddBool(tracker, "mapAreas", L.OPT_MAP_AREAS, L.QT_MAP_AREAS)

        -- ===== Quest items =====
        local items = Page(L.SU_ITEMS_TITLE)
        AddBool(items, "itemButton", L.OPT_ITEM_BIG, L.QT_ITEM_BIG)
        AddBool(items, "itemAlert", L.OPT_ITEM_ALERT, L.QT_ITEM_ALERT)
        local toast = AddBool(items, "lootToast", L.OPT_LOOT_TOAST, L.QT_LOOT_TOAST)
        AddSub(items, toast, "lootToast", "hideBlizzMsgs", L.OPT_HIDE_BLIZZ, L.QT_HIDE_BLIZZ)
        AddBool(items, "dropRates", L.OPT_DROP_RATES, L.QT_DROP_RATES)
        AddBool(items, "hintsEverywhere", L.OPT_HINTS, L.QT_HINTS)

        -- ===== Map and minimap: quests to take =====
        local map = Page(L.OPT_PAGE_MAP)
        local givers = AddBool(map, "questGivers", L.OPT_GIVERS, L.QT_GIVERS .. "\n\n" .. L.OPT_GIVERS_LEGEND)
        AddSub(map, givers, "questGivers", "questGiversMinimap", L.OPT_GIVERS_MINIMAP, L.QT_GIVERS_MINIMAP)
        AddSub(map, givers, "questGivers", "questGiversRepeat", L.OPT_GIVERS_REPEAT, L.QT_GIVERS_REPEAT)
        AddSub(map, givers, "questGivers", "questGiversProf", L.OPT_GIVERS_PROF, L.QT_GIVERS_PROF)
        AddSub(map, givers, "questGivers", "questGiversLow", L.OPT_GIVERS_LOW, L.QT_GIVERS_LOW)
        AddSub(map, givers, "questGivers", "questGiversHigh", L.OPT_GIVERS_HIGH, L.QT_GIVERS_HIGH)

        -- ===== Quests on autopilot =====
        local auto = Page(L.SU_AUTO_TITLE)
        AddBool(auto, "autoAccept", L.OPT_AUTO_ACCEPT, L.QT_AUTO_ACCEPT)
        AddBool(auto, "autoTurnIn", L.OPT_AUTO_TURNIN, L.QT_AUTO_TURNIN)
        AddBool(auto, "autoShareDungeon", L.OPT_AUTO_SHARE, L.QT_AUTO_SHARE_DUNGEON)

        -- ===== Party and chat =====
        local group = Page(L.SU_GROUP_TITLE)
        AddBool(group, "partyProgress", L.OPT_PARTY, L.QT_PARTY_OPT)
        AddBool(group, "announceProgress", L.OPT_ANNOUNCE, L.QT_ANNOUNCE_OPT)
        AddBool(group, "questTooltips", L.OPT_TOOLTIPS, L.QT_TOOLTIPS_OPT)
        AddBool(group, "questLinks", L.OPT_LINKS, L.QT_LINKS_OPT)

        -- ===== Other addons =====
        local addons = Page(L.SU_ADDONS_TITLE)
        AddBool(addons, "wwtIntegration", L.OPT_WWT, L.QT_WWT_OPT)
        AddBool(addons, "plater", L.OPT_PLATER, L.QT_PLATER_OPT)

        if ns.RegisterIntegrations then ns.RegisterIntegrations(main) end
        Settings.RegisterAddOnCategory(main)
        ns.settingsCategory = main
    end)
    if not ok then
        ns.settingsCategory = nil
        geterrorhandler()(err)
        return false
    end
    return true
end
