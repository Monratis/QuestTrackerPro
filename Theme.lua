-- Quest Tracker Pro: theme engine - auto-detects the player's active UI (EllesmereUI, ElvUI,
-- Tukui, NDui, GW2 UI, or standard WoW Blizzard) and allows per-character overrides in options.
local _, ns = ...
local L = ns.L

local T = {}
ns.Theme = T

-- Ordered list of selectable themes in the options dropdown.
T.LIST = {
    { id = "auto",      labelKey = "THEME_AUTO" },
    { id = "blizzard",  labelKey = "THEME_BLIZZARD" },
    { id = "minimal",   labelKey = "THEME_MINIMAL" },
    { id = "ellesmere", labelKey = "THEME_ELLESMERE" },
    { id = "elvui",     labelKey = "THEME_ELVUI" },
    { id = "tukui",     labelKey = "THEME_TUKUI" },
    { id = "ndui",      labelKey = "THEME_NDUI" },
    { id = "gw2",       labelKey = "THEME_GW2" },
    { id = "slate",     labelKey = "THEME_SLATE" },
    -- Extra built-in looks (always available; not shown in the setup guide's short grid).
    { id = "midnight",  labelKey = "THEME_MIDNIGHT",  extra = true },
    { id = "parchment", labelKey = "THEME_PARCHMENT", extra = true },
    { id = "frost",     labelKey = "THEME_FROST",     extra = true },
    { id = "crimson",   labelKey = "THEME_CRIMSON",   extra = true },
    { id = "forest",    labelKey = "THEME_FOREST",    extra = true },
    { id = "glass",     labelKey = "THEME_GLASS",     extra = true },
    { id = "contrast",  labelKey = "THEME_CONTRAST",  extra = true },
    { id = "horde",     labelKey = "THEME_HORDE",     extra = true },
    { id = "alliance",  labelKey = "THEME_ALLIANCE",  extra = true },
}

-- Built-in looks that need no UI addon.
local BUILTIN = {
    auto = true, blizzard = true, minimal = true, slate = true,
    midnight = true, parchment = true, frost = true, crimson = true, forest = true, glass = true,
    contrast = true, horde = true, alliance = true,
}

T.BORDER_OPTIONS = {
    { id = "theme",    labelKey = "THEME_DEFAULT" },
    { id = "thin",     labelKey = "THEME_BORDER_THIN" },
    { id = "blizzard", labelKey = "THEME_BORDER_BLIZZ" },
    { id = "none",     labelKey = "THEME_BORDER_NONE" },
}

T.ACCENT_OPTIONS = {
    { id = "theme",  labelKey = "THEME_DEFAULT" },
    { id = "class",  labelKey = "THEME_ACCENT_CLASS" },
    { id = "wwt",    labelKey = "THEME_ACCENT_WWT" },
    { id = "mbs",    labelKey = "THEME_ACCENT_MBS" },
    { id = "custom", labelKey = "THEME_ACCENT_CUSTOM" },
}

T.OUTLINE_OPTIONS = {
    { id = "theme",        labelKey = "THEME_DEFAULT" },
    { id = "NONE",         labelKey = "THEME_OUTLINE_NONE" },
    { id = "OUTLINE",      labelKey = "THEME_OUTLINE_NORMAL" },
    { id = "THICKOUTLINE", labelKey = "THEME_OUTLINE_THICK" },
}

local BUILTIN_FONTS = {
    { id = "theme",    labelKey = "THEME_DEFAULT", path = nil },
    { id = "blizzard", label = "Friz Quadrata",    path = "Fonts\\FRIZQT__.TTF" },
    { id = "arial",    label = "Arial Narrow",     path = "Fonts\\ARIALN.TTF" },
    { id = "morpheus", label = "Morpheus",         path = "Fonts\\MORPHEUS.TTF" },
    { id = "skurri",   label = "Skurri",           path = "Fonts\\skurri.ttf" },
}

local function settings()
    return ns.InitDB().quests
end

local function clamp01(v, fallback)
    if type(v) ~= "number" then return fallback end
    if v < 0 then return 0 end
    if v > 1 then return 1 end
    return v
end

local function readRGBA(tbl, dr, dg, db, da)
    if type(tbl) ~= "table" then return { dr, dg, db, da } end
    local r = tbl.r or tbl[1]
    local g = tbl.g or tbl[2]
    local b = tbl.b or tbl[3]
    local a = tbl.a or tbl[4]
    if type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then
        return { dr, dg, db, da }
    end
    return { clamp01(r, dr), clamp01(g, dg), clamp01(b, db), clamp01(a, da) }
end

local function normalizeFlag(flag)
    if type(flag) ~= "string" or flag == "NONE" then return "" end
    return flag
end

local function playerClassColor()
    local _, classToken = UnitClass("player")
    if classToken then
        local eui = _G.EllesmereUI
        if eui and type(eui.GetClassColor) == "function" then
            local ok, cc = pcall(eui.GetClassColor, classToken)
            if ok and type(cc) == "table" and cc.r then
                return { cc.r, cc.g, cc.b, 1 }
            end
        end
        if C_ClassColor and C_ClassColor.GetClassColor then
            local ok, cc = pcall(C_ClassColor.GetClassColor, classToken)
            if ok and cc then return { cc.r, cc.g, cc.b, 1 } end
        end
        local cc = RAID_CLASS_COLORS and RAID_CLASS_COLORS[classToken]
        if cc then return { cc.r, cc.g, cc.b, 1 } end
    end
    return { 1, 0.82, 0, 1 }
end

local function lsm()
    local stub = _G.LibStub
    if type(stub) == "table" and type(stub.GetLibrary) == "function" then
        local ok, lib = pcall(stub.GetLibrary, stub, "LibSharedMedia-3.0", true)
        if ok and type(lib) == "table" then return lib end
    elseif type(stub) == "function" then
        local ok, lib = pcall(stub, "LibSharedMedia-3.0", true)
        if ok and type(lib) == "table" then return lib end
    end
    return nil
end

---------------------------------------------------------------------------
-- UI Detection & External Skin Hooks
---------------------------------------------------------------------------

local euiSkin
local listeners = {}
local elvHooked = false
local wwtHooked = false
local resolvingWWT = false
local mbsHooked = false
local resolvingMBS = false
local notifying = false
local dialogRegistry = setmetatable({}, { __mode = "k" })
local buttonRegistry = setmetatable({}, { __mode = "k" })

local UI_NAMES = {
    ellesmere = "EllesmereUI",
    elvui     = "ElvUI",
    tukui     = "Tukui",
    ndui      = "NDui",
    gw2       = "GW2 UI",
    blizzard  = "Blizzard",
}

function T.DetectUI()
    if type(_G.EllesmereUI) == "table" then
        return "ellesmere", UI_NAMES.ellesmere
    end
    if type(_G.ElvUI) == "table" and type(_G.ElvUI[1]) == "table" then
        return "elvui", UI_NAMES.elvui
    end
    if type(_G.Tukui) == "table" and type(_G.Tukui[1]) == "table" then
        return "tukui", UI_NAMES.tukui
    end
    if type(_G.NDui) == "table" and type(_G.NDui[1]) == "table" then
        return "ndui", UI_NAMES.ndui
    end
    if type(_G.GW) == "table" then
        return "gw2", UI_NAMES.gw2
    end
    return "blizzard", UI_NAMES.blizzard
end

function T.IsThemeAvailable(id)
    if BUILTIN[id] then return true end
    if id == "ellesmere" then return type(_G.EllesmereUI) == "table" end
    if id == "elvui" then return type(_G.ElvUI) == "table" and type(_G.ElvUI[1]) == "table" end
    if id == "tukui" then return type(_G.Tukui) == "table" and type(_G.Tukui[1]) == "table" end
    if id == "ndui" then return type(_G.NDui) == "table" and type(_G.NDui[1]) == "table" end
    if id == "gw2" then return type(_G.GW) == "table" end
    return false
end

function T.EffectiveId()
    local s = settings()
    local pick = s.theme
    if not pick or pick == "auto" or not T.IsThemeAvailable(pick) then
        local id = T.DetectUI()
        return id
    end
    return pick
end

function T.ThemeLabel(id)
    if id == "auto" then
        local _, uiName = T.DetectUI()
        return L.THEME_AUTO_FMT:format(uiName)
    end
    for _, entry in ipairs(T.LIST) do
        if entry.id == id then return L[entry.labelKey] or id end
    end
    return id
end

function T.OnChange(fn)
    if type(fn) == "function" then
        listeners[#listeners + 1] = fn
    end
end

local menu, dismiss, activeAnchor, menuSkinnedBy

function T.NotifyChange()
    if notifying then return end
    notifying = true
    pcall(T.ApplyRegisteredDialogs)
    if menu and menu.sf and menu.sf.ScrollBar and menuSkinnedBy ~= T.EffectiveId() then
        T.SkinScrollBar(menu.sf.ScrollBar)
        menuSkinnedBy = T.EffectiveId()
    end
    for _, fn in ipairs(listeners) do
        pcall(fn)
    end
    notifying = false
end

-- Hook live media updates from EllesmereUI and ElvUI.
if type(_G.EllesmereUI) == "table" and type(_G.EllesmereUI.RegisterSkin) == "function" then
    _G.EllesmereUI.RegisterSkin("QuestTrackerPro", function(S)
        euiSkin = S
        if S.OnLooksChanged then
            S.OnLooksChanged(function()
                T.NotifyChange()
            end)
        end
        T.ApplyRegisteredDialogs()
        T.NotifyChange()
    end)
end

function T.HookExternalEvents()
    if not elvHooked and type(_G.ElvUI) == "table" and type(_G.ElvUI[1]) == "table" then
        local E = _G.ElvUI[1]
        if type(E.UpdateMedia) == "function" and hooksecurefunc then
            elvHooked = true
            hooksecurefunc(E, "UpdateMedia", function()
                T.NotifyChange()
            end)
        end
    end
    local wwt = _G.WhoWonThatAPI
    if not wwtHooked and type(wwt) == "table" and type(wwt.OnThemeChanged) == "function" then
        wwtHooked = true
        pcall(wwt.OnThemeChanged, function()
            if settings().themeAccentMode == "wwt" then
                T.NotifyChange()
            end
        end)
    end
    local mbs = _G.MonraBagSystemAPI
    if not mbsHooked and type(mbs) == "table" and type(mbs.OnThemeChanged) == "function" then
        mbsHooked = true
        pcall(mbs.OnThemeChanged, function()
            if settings().themeAccentMode == "mbs" then
                T.NotifyChange()
            end
        end)
    end
end

---------------------------------------------------------------------------
-- Theme Resolvers
---------------------------------------------------------------------------

local function baseTheme(bg, band, border, accent, title, questTitle)
    return {
        bg = bg,
        band = band,
        border = border,
        accent = accent,
        title = title or { 0.95, 0.95, 0.95 },
        questTitle = questTitle or { 0.95, 0.95, 0.95 },
        text = { 0.92, 0.92, 0.90 },
        dim = { 0.58, 0.60, 0.65 },
        done = { 0.35, 0.92, 0.45 },
        warn = { 1.00, 0.52, 0.25 },
        info = { 0.55, 0.78, 1.00 },
        shop = { 1.00, 0.76, 0.30 },
        purple = { 0.74, 0.60, 1.00 },
        hover = { 1, 1, 1, 0.06 },
        barBg = { 1, 1, 1, 0.10 },
        rule = { accent[1], accent[2], accent[3], 0.24 },
        itemBorder = { border[1], border[2], border[3], 1 },
        headerLineAlpha = 0.45,
        backdrop = {
            bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = "Interface\\Buttons\\WHITE8X8",
            edgeSize = 1,
            insets = { left = 0, right = 0, top = 0, bottom = 0 },
            pad = 4,
            headerInset = 1,
        },
        font = {
            path = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF",
            flags = "",
            shadow = true,
        },
    }
end

local function buildPreset(id)
    if id == "midnight" then
        local t = baseTheme(
            { 0.02, 0.03, 0.08, 0.88 },
            { 0.05, 0.07, 0.16, 0.96 },
            { 0.30, 0.40, 0.75, 0.45 },
            { 0.45, 0.62, 1.00, 1.00 },
            { 0.82, 0.88, 1.00 },
            { 0.80, 0.86, 1.00 }
        )
        t.text = { 0.86, 0.89, 0.96 }
        t.dim = { 0.52, 0.58, 0.72 }
        t.hover = { 0.45, 0.62, 1.00, 0.08 }
        t.barBg = { 0.10, 0.12, 0.25, 0.80 }
        t.itemBorder = { 0.20, 0.26, 0.50, 1 }
        t.headerLineAlpha = 0.70
        t.bar = { style = "gloss", h = 3 }
        return t
    end

    if id == "parchment" then
        local t = baseTheme(
            { 0.20, 0.15, 0.09, 0.90 },
            { 0.30, 0.22, 0.12, 0.96 },
            { 0.62, 0.48, 0.26, 0.90 },
            { 0.95, 0.72, 0.30, 1.00 },
            { 1.00, 0.90, 0.68 },
            { 1.00, 0.86, 0.55 }
        )
        t.text = { 0.95, 0.90, 0.80 }
        t.dim = { 0.70, 0.62, 0.50 }
        t.done = { 0.55, 0.95, 0.45 }
        t.hover = { 1.00, 0.85, 0.55, 0.08 }
        t.barBg = { 0.10, 0.07, 0.03, 0.60 }
        t.itemBorder = { 0.55, 0.42, 0.22, 1 }
        t.headerLineAlpha = 0.65
        t.bar = { style = "status", h = 4, edge = { 0.08, 0.05, 0.02, 0.9 } }
        t.font = { path = "Fonts\\FRIZQT__.TTF", flags = "", shadow = true }
        return t
    end

    if id == "frost" then
        local t = baseTheme(
            { 0.04, 0.09, 0.13, 0.82 },
            { 0.07, 0.15, 0.21, 0.94 },
            { 0.55, 0.82, 0.95, 0.40 },
            { 0.55, 0.88, 1.00, 1.00 },
            { 0.88, 0.97, 1.00 },
            { 0.82, 0.95, 1.00 }
        )
        t.text = { 0.90, 0.95, 0.98 }
        t.dim = { 0.58, 0.70, 0.78 }
        t.hover = { 0.55, 0.88, 1.00, 0.08 }
        t.barBg = { 0.10, 0.20, 0.28, 0.75 }
        t.itemBorder = { 0.30, 0.50, 0.62, 1 }
        t.headerLineAlpha = 0.70
        t.bar = { style = "gloss", h = 3 }
        return t
    end

    if id == "crimson" then
        local t = baseTheme(
            { 0.07, 0.02, 0.02, 0.88 },
            { 0.16, 0.04, 0.04, 0.96 },
            { 0.60, 0.14, 0.12, 0.65 },
            { 0.95, 0.28, 0.22, 1.00 },
            { 1.00, 0.82, 0.70 },
            { 1.00, 0.80, 0.55 }
        )
        t.text = { 0.94, 0.90, 0.88 }
        t.dim = { 0.66, 0.54, 0.52 }
        t.hover = { 1.00, 0.40, 0.30, 0.08 }
        t.barBg = { 0.20, 0.05, 0.05, 0.75 }
        t.itemBorder = { 0.45, 0.12, 0.10, 1 }
        t.headerLineAlpha = 0.70
        t.bar = { style = "gloss", h = 3 }
        return t
    end

    if id == "forest" then
        local t = baseTheme(
            { 0.03, 0.07, 0.04, 0.86 },
            { 0.06, 0.13, 0.07, 0.95 },
            { 0.30, 0.55, 0.30, 0.50 },
            { 0.50, 0.90, 0.40, 1.00 },
            { 0.88, 1.00, 0.80 },
            { 0.95, 0.92, 0.60 }
        )
        t.text = { 0.90, 0.94, 0.88 }
        t.dim = { 0.58, 0.68, 0.56 }
        t.done = { 0.45, 1.00, 0.50 }
        t.hover = { 0.50, 0.90, 0.40, 0.08 }
        t.barBg = { 0.08, 0.16, 0.08, 0.75 }
        t.itemBorder = { 0.22, 0.40, 0.22, 1 }
        t.headerLineAlpha = 0.65
        t.bar = { style = "gloss", h = 3 }
        return t
    end

    if id == "glass" then
        -- No panel at all: only outlined text over the world.
        local t = baseTheme(
            { 0, 0, 0, 0 },
            { 0, 0, 0, 0.25 },
            { 0, 0, 0, 0 },
            { 1.00, 0.82, 0.00, 1.00 },
            { 1.00, 0.82, 0.00 },
            { 1.00, 0.86, 0.35 }
        )
        t.text = { 1, 1, 1 }
        t.dim = { 0.78, 0.78, 0.78 }
        t.hover = { 1, 1, 1, 0.06 }
        t.barBg = { 0, 0, 0, 0.55 }
        t.rule = { 1.00, 0.82, 0.00, 0.30 }
        t.itemBorder = { 0, 0, 0, 1 }
        t.headerLineAlpha = 0.60
        t.backdrop = {
            bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = nil,
            edgeSize = 0,
            insets = { left = 0, right = 0, top = 0, bottom = 0 },
            pad = 3,
            headerInset = 0,
        }
        t.font = { path = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", flags = "OUTLINE", shadow = false }
        t.bar = { style = "flat", h = 2, edge = { 0, 0, 0, 0.9 } }
        return t
    end

    if id == "contrast" then
        -- Solid black, white text, clear lines: readable over snow and desert alike.
        local t = baseTheme(
            { 0.00, 0.00, 0.00, 0.92 },
            { 0.10, 0.10, 0.10, 1.00 },
            { 1.00, 1.00, 1.00, 0.35 },
            { 1.00, 0.82, 0.00, 1.00 },
            { 1.00, 0.82, 0.00 },
            { 1.00, 0.85, 0.20 }
        )
        t.text = { 1, 1, 1 }
        t.dim = { 0.82, 0.82, 0.82 }
        t.done = { 0.30, 1.00, 0.45 }
        t.hover = { 1, 1, 1, 0.10 }
        t.barBg = { 1, 1, 1, 0.20 }
        t.rule = { 1, 1, 1, 0.40 }
        t.itemBorder = { 0.55, 0.55, 0.55, 1 }
        t.headerLineAlpha = 0.80
        t.card = { bg = { 1, 1, 1, 0.07 }, border = { 1, 1, 1, 0.30 } }
        t.bar = { style = "flat", h = 3 }
        return t
    end

    if id == "horde" then
        local t = baseTheme(
            { 0.09, 0.04, 0.03, 0.88 },
            { 0.20, 0.07, 0.04, 0.96 },
            { 0.70, 0.45, 0.20, 0.85 },
            { 0.90, 0.25, 0.15, 1.00 },
            { 1.00, 0.82, 0.00 },
            { 1.00, 0.78, 0.45 }
        )
        t.text = { 0.95, 0.91, 0.86 }
        t.dim = { 0.70, 0.60, 0.52 }
        t.hover = { 1.00, 0.45, 0.30, 0.08 }
        t.barBg = { 0, 0, 0, 0.50 }
        t.rule = { 0.70, 0.45, 0.20, 0.40 }
        t.itemBorder = { 0.50, 0.30, 0.14, 1 }
        t.headerLineAlpha = 0.70
        t.card = { bg = { 0.20, 0.07, 0.04, 0.58 }, border = { 0.70, 0.45, 0.20, 0.38 } }
        t.bar = { style = "status", h = 4, edge = { 0, 0, 0, 0.85 } }
        t.font = { path = "Fonts\\FRIZQT__.TTF", flags = "", shadow = true }
        return t
    end

    if id == "alliance" then
        local t = baseTheme(
            { 0.03, 0.05, 0.11, 0.88 },
            { 0.06, 0.10, 0.22, 0.96 },
            { 0.78, 0.64, 0.30, 0.85 },
            { 0.35, 0.60, 1.00, 1.00 },
            { 1.00, 0.86, 0.40 },
            { 1.00, 0.88, 0.55 }
        )
        t.text = { 0.92, 0.94, 0.98 }
        t.dim = { 0.60, 0.65, 0.76 }
        t.hover = { 0.35, 0.60, 1.00, 0.08 }
        t.barBg = { 0, 0, 0, 0.50 }
        t.rule = { 0.78, 0.64, 0.30, 0.40 }
        t.itemBorder = { 0.55, 0.45, 0.20, 1 }
        t.headerLineAlpha = 0.70
        t.card = { bg = { 0.06, 0.10, 0.22, 0.58 }, border = { 0.78, 0.64, 0.30, 0.38 } }
        t.bar = { style = "status", h = 4, edge = { 0, 0, 0, 0.85 } }
        t.font = { path = "Fonts\\FRIZQT__.TTF", flags = "", shadow = true }
        return t
    end

    if id == "slate" then
        local t = baseTheme(
            { 0.035, 0.04, 0.055, 0.84 },
            { 0.075, 0.085, 0.115, 0.96 },
            { 0.55, 0.62, 0.80, 0.16 },
            { 1.00, 0.78, 0.28, 1.00 },
            { 0.93, 0.93, 0.90 },
            { 1.00, 0.86, 0.55 }
        )
        t.bar = { style = "gloss", h = 3 }
        return t
    end

    if id == "blizzard" then
        local t = baseTheme(
            { 0.05, 0.05, 0.07, 0.86 },
            { 0.12, 0.10, 0.06, 0.94 },
            { 0.82, 0.72, 0.48, 0.92 },
            { 1.00, 0.82, 0.00, 1.00 },
            { 1.00, 0.82, 0.00 },
            { 1.00, 0.82, 0.00 }
        )
        t.text = { 0.96, 0.96, 0.94 }
        t.dim = { 0.66, 0.66, 0.62 }
        t.done = { 0.25, 0.95, 0.35 }
        t.hover = { 1, 0.85, 0.30, 0.10 }
        t.barBg = { 0, 0, 0, 0.48 }
        -- The game's own quest tracker: no window behind it, gold Friz titles, grey "-" objectives, each quest on a
        -- soft dark shade that fades out to the right. Pop-ups (toasts, alerts) keep the tooltip frame.
        t.band = { 0, 0, 0, 0.45 }
        t.objective = { 0.80, 0.80, 0.80 }
        t.objDash = true
        t.trackerBgAlpha = 0
        t.trackerEdge = false
        t.card = { bg = { 0, 0, 0, 0.50 }, fadeTo = 0.06, stripe = false }
        -- The modern client's own tracker art (each falls back when an atlas is missing).
        t.headerArt = "ui-questtracker-primary-objective-header"
        t.objNub = "UI-QuestTracker-Objective-Nub"
        t.checkAtlas = "UI-QuestTracker-Tracker-Check"
        t.bar = { style = "stat", h = 7, fill = { 0.26, 0.62, 1.00 } }
        t.levelInTitle = true
        t.hoverWhite = true
        t.font = { path = "Fonts\\FRIZQT__.TTF", flags = "", shadow = true }
        t.rule = { 1.00, 0.82, 0.00, 0.30 }
        t.itemBorder = { 0.45, 0.38, 0.22, 1 }
        t.headerLineAlpha = 0.55
        t.backdrop = {
            bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            edgeSize = 12,
            insets = { left = 3, right = 3, top = 3, bottom = 3 },
            pad = 7,
            headerInset = 4,
        }
        return t
    end

    if id == "minimal" then
        local t = baseTheme(
            { 0.02, 0.02, 0.03, 0.26 },
            { 0.03, 0.03, 0.05, 0.52 },
            { 0, 0, 0, 0 },
            { 1.00, 0.82, 0.00, 1.00 },
            { 1.00, 0.82, 0.00 },
            { 1.00, 0.86, 0.35 }
        )
        t.text = { 0.96, 0.96, 0.96 }
        t.dim = { 0.68, 0.68, 0.68 }
        t.done = { 0.30, 0.95, 0.40 }
        t.hover = { 1, 1, 1, 0.08 }
        t.barBg = { 0, 0, 0, 0.50 }
        t.rule = { 1.00, 0.82, 0.00, 0.28 }
        t.itemBorder = { 0.15, 0.15, 0.15, 1 }
        t.headerLineAlpha = 0.50
        t.card = { bg = { 0, 0, 0, 0.30 } }
        t.backdrop = {
            bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = nil,
            edgeSize = 0,
            insets = { left = 0, right = 0, top = 0, bottom = 0 },
            pad = 3,
            headerInset = 0,
        }
        return t
    end

    if id == "ellesmere" then
        local acc = { 0.047, 0.824, 0.624, 1 }
        local bg = { 0.035, 0.035, 0.035, 0.86 }
        local band = { 0.075, 0.075, 0.075, 0.94 }
        local border = { 0.20, 0.20, 0.20, 1 }
        local fontPath = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
        local fontFlag = "OUTLINE"
        local fontShadow = false

        local eui = _G.EllesmereUI
        if euiSkin and euiSkin.GetAccentColor then
            local ok, r, g, b = pcall(euiSkin.GetAccentColor)
            if ok and r then acc = { r, g, b, 1 } end
        elseif type(eui) == "table" and type(eui.ELLESMERE_GREEN) == "table" then
            local eg = eui.ELLESMERE_GREEN
            if eg.r then acc = { eg.r, eg.g, eg.b, 1 } end
        end

        if euiSkin and euiSkin.GetStyle and euiSkin.GetStyle() == "modern" then
            local mod = _G.EllesmereUIDB and _G.EllesmereUIDB.blizzWindowModernDefault
            if type(mod) == "table" and mod.r then
                bg = { mod.r, mod.g, mod.b, math.min(0.92, mod.a or 0.90) }
            end
        end

        if type(eui) == "table" and type(eui.GetFontPath) == "function" then
            local ok, p = pcall(eui.GetFontPath, "questTracker")
            if ok and type(p) == "string" and p ~= "" then fontPath = p end
            if type(eui.GetFontOutlineFlag) == "function" then
                local okf, f = pcall(eui.GetFontOutlineFlag, "questTracker")
                if okf then fontFlag = normalizeFlag(f) end
            end
            if type(eui.GetFontUseShadow) == "function" then
                local oks, sh = pcall(eui.GetFontUseShadow, "questTracker")
                if oks then fontShadow = sh and true or false end
            else
                fontShadow = (fontFlag == "")
            end
        elseif euiSkin and euiSkin.GetFont then
            local ok, p, f = pcall(euiSkin.GetFont)
            if ok and type(p) == "string" and p ~= "" then
                fontPath = p
                fontFlag = normalizeFlag(f)
                fontShadow = (fontFlag == "")
            end
        end

        local t = baseTheme(bg, band, border, acc, { 0.96, 0.96, 0.96 }, { 1.0, 0.91, 0.471 })
        t.text = { 0.86, 0.86, 0.86 }
        t.dim = { 0.56, 0.56, 0.56 }
        t.done = { 0.251, 1.0, 0.349 }
        t.barBg = { 0.12, 0.12, 0.12, 0.85 }
        t.itemBorder = { 0, 0, 0, 1 }
        t.headerLineAlpha = 0.75
        t.font = { path = fontPath, flags = fontFlag, shadow = fontShadow }
        return t
    end

    if id == "elvui" then
        local bg = { 0.06, 0.06, 0.06, 0.82 }
        local band = { 0.10, 0.10, 0.10, 0.94 }
        local border = { 0.00, 0.00, 0.00, 1.00 }
        local acc = { 0.09, 0.52, 0.82, 1.00 }
        local fontPath = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
        local fontFlag = "OUTLINE"

        local E = type(_G.ElvUI) == "table" and _G.ElvUI[1]
        if type(E) == "table" then
            if type(E.media) == "table" then
                bg = readRGBA(E.media.backdropfadecolor, bg[1], bg[2], bg[3], bg[4])
                band = readRGBA(E.media.backdropcolor, band[1], band[2], band[3], band[4])
                border = readRGBA(E.media.bordercolor, border[1], border[2], border[3], 1)
                acc = readRGBA(E.media.rgbvaluecolor, acc[1], acc[2], acc[3], 1)
                if type(E.media.normFont) == "string" and E.media.normFont ~= "" then
                    fontPath = E.media.normFont
                end
            end
            local gen = type(E.db) == "table" and E.db.general
            if type(gen) == "table" then
                if type(gen.fontStyle) == "string" then
                    fontFlag = normalizeFlag(gen.fontStyle)
                end
                local lib = E.Libs and E.Libs.LSM
                if lib and type(lib.Fetch) == "function" and type(gen.font) == "string" then
                    local ok, fetched = pcall(lib.Fetch, lib, "font", gen.font)
                    if ok and type(fetched) == "string" and fetched ~= "" then
                        fontPath = fetched
                    end
                end
            end
        end

        local t = baseTheme(bg, band, border, acc, { 0.96, 0.96, 0.96 }, { 1.0, 0.82, 0.0 })
        t.text = { 0.92, 0.92, 0.92 }
        t.dim = { 0.58, 0.58, 0.58 }
        t.done = { 0.25, 0.95, 0.40 }
        t.barBg = { 0.08, 0.08, 0.08, 0.85 }
        t.itemBorder = { border[1], border[2], border[3], 1 }
        t.headerLineAlpha = 0.70
        t.font = { path = fontPath, flags = fontFlag, shadow = (fontFlag == "") }
        return t
    end

    if id == "tukui" then
        local bg = { 0.07, 0.07, 0.07, 0.85 }
        local band = { 0.11, 0.11, 0.11, 0.95 }
        local border = { 0.25, 0.25, 0.25, 1.00 }
        local acc = { 1.00, 0.65, 0.16, 1.00 }
        local fontPath = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"

        if type(_G.Tukui) == "table" then
            local C_Tuk = _G.Tukui[2]
            if type(C_Tuk) == "table" then
                if type(C_Tuk.General) == "table" then
                    if C_Tuk.General.BackdropColor then
                        bg = readRGBA(C_Tuk.General.BackdropColor, bg[1], bg[2], bg[3], 0.85)
                        bg[4] = 0.85
                    end
                    if C_Tuk.General.BorderColor then
                        border = readRGBA(C_Tuk.General.BorderColor, border[1], border[2], border[3], 1)
                    end
                end
                if type(C_Tuk.Medias) == "table" and type(C_Tuk.Medias.Font) == "string" then
                    fontPath = C_Tuk.Medias.Font
                end
            end
        end

        local t = baseTheme(bg, band, border, acc, { 0.95, 0.95, 0.95 }, { 1.0, 0.82, 0.0 })
        t.itemBorder = { border[1], border[2], border[3], 1 }
        t.headerLineAlpha = 0.65
        t.font = { path = fontPath, flags = "OUTLINE", shadow = false }
        return t
    end

    if id == "ndui" then
        local acc = playerClassColor()
        local alpha = 0.78
        local fontPath = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"

        if type(_G.NDui) == "table" then
            local C_NDui = _G.NDui[2]
            local DB = _G.NDui[4]
            if type(DB) == "table" then
                if type(DB.r) == "number" and type(DB.g) == "number" and type(DB.b) == "number" then
                    acc = { DB.r, DB.g, DB.b, 1 }
                end
                if type(DB.Font) == "table" and type(DB.Font[1]) == "string" then
                    fontPath = DB.Font[1]
                end
            end
            if type(C_NDui) == "table" and type(C_NDui.db) == "table" and type(C_NDui.db.Skins) == "table" then
                local sa = C_NDui.db.Skins.SkinAlpha
                if type(sa) == "number" then alpha = clamp01(sa, alpha) end
            end
        end

        local t = baseTheme(
            { 0.04, 0.04, 0.04, alpha },
            { 0.08, 0.08, 0.08, math.min(1, alpha + 0.14) },
            { 0.00, 0.00, 0.00, 1.00 },
            acc,
            { 0.96, 0.96, 0.96 },
            { 1.00, 0.84, 0.35 }
        )
        t.itemBorder = { 0, 0, 0, 1 }
        t.headerLineAlpha = 0.75
        t.font = { path = fontPath, flags = "OUTLINE", shadow = false }
        return t
    end

    if id == "gw2" then
        local t = baseTheme(
            { 0.07, 0.06, 0.05, 0.86 },
            { 0.13, 0.11, 0.08, 0.95 },
            { 0.58, 0.48, 0.28, 0.75 },
            { 0.95, 0.78, 0.35, 1.00 },
            { 1.00, 0.88, 0.55 },
            { 1.00, 0.86, 0.42 }
        )
        t.text = { 0.94, 0.92, 0.88 }
        t.dim = { 0.65, 0.61, 0.55 }
        t.hover = { 1.00, 0.85, 0.45, 0.08 }
        t.rule = { 0.95, 0.78, 0.35, 0.30 }
        t.itemBorder = { 0.45, 0.37, 0.20, 1 }
        t.headerLineAlpha = 0.60
        t.font = {
            path = _G.UNIT_NAME_FONT or STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF",
            flags = "",
            shadow = true,
        }
        return t
    end

    -- Fallback to Standard WoW
    return buildPreset("blizzard")
end

---------------------------------------------------------------------------
-- Font Choices (built-in + optional LibSharedMedia-3.0)
---------------------------------------------------------------------------

function T.FontChoices()
    local list = {}
    for _, f in ipairs(BUILTIN_FONTS) do
        list[#list + 1] = {
            id = f.id,
            label = f.labelKey and L[f.labelKey] or f.label,
            path = f.path,
        }
    end
    local lib = lsm()
    if lib and type(lib.List) == "function" and type(lib.Fetch) == "function" then
        local ok, names = pcall(lib.List, lib, "font")
        if ok and type(names) == "table" then
            for _, name in ipairs(names) do
                if type(name) == "string" and name ~= "" then
                    local okf, path = pcall(lib.Fetch, lib, "font", name)
                    if okf and type(path) == "string" and path ~= "" then
                        list[#list + 1] = { id = "lsm:" .. name, label = name, path = path }
                    end
                end
            end
        end
    end
    return list
end

function T.FontLabel(id)
    if not id or id == "theme" then return L.THEME_DEFAULT end
    for _, f in ipairs(BUILTIN_FONTS) do
        if f.id == id then return f.label or L[f.labelKey] end
    end
    local lsmName = type(id) == "string" and id:match("^lsm:(.+)$")
    if lsmName then return lsmName end
    return id
end

local function resolveFontOverride(id)
    if not id or id == "theme" then return nil end
    for _, f in ipairs(BUILTIN_FONTS) do
        if f.id == id then return f.path end
    end
    local lsmName = type(id) == "string" and id:match("^lsm:(.+)$")
    if lsmName then
        local lib = lsm()
        if lib and type(lib.Fetch) == "function" then
            local ok, path = pcall(lib.Fetch, lib, "font", lsmName)
            if ok and type(path) == "string" and path ~= "" then return path end
        end
    end
    return nil
end

---------------------------------------------------------------------------
-- Resolve + Apply Overrides to Tracker Palette C
---------------------------------------------------------------------------

function T.CardLabel(id)
    if id == "auto" then return L.THEME_CARD_AUTO end
    if id == "blizzard" then return L.THEME_CARD_BLIZZARD end
    if id == "minimal" then return L.THEME_CARD_MINIMAL end
    if id == "slate" then return L.THEME_CARD_SLATE end
    local key = "THEME_CARD_" .. tostring(id):upper()
    if BUILTIN[id] and rawget(L, key) then return L[key] end
    return T.ThemeLabel(id)
end

function T.Resolve(overrideId, pure)
    local s = settings()
    local id
    if overrideId == "auto" then
        id = T.DetectUI()
    elseif overrideId then
        id = overrideId
    else
        id = T.EffectiveId()
    end
    local t = buildPreset(id)
    t.id = id
    t.objective = t.objective or { t.text[1], t.text[2], t.text[3] }
    t.bar = t.bar or { style = "flat", h = 2 }
    if not t.card then
        -- Each quest sits on a card of its own: the title bar's colour, a hairline in the border's colour.
        local b, e = t.band, t.border
        local a = math.min(0.6, math.max(0.38, (b[4] or 0.9) * 0.6))
        t.card = {
            bg = { b[1], b[2], b[3], a },
            border = (e[4] or 0) > 0.05 and { e[1], e[2], e[3], 0.22 } or { 1, 1, 1, 0.14 },
        }
    end
    if pure then
        return t
    end

    -- Accent override
    local accMode = s.themeAccentMode or "theme"
    if accMode == "class" then
        t.accent = playerClassColor()
        t.rule = { t.accent[1], t.accent[2], t.accent[3], t.rule[4] or 0.25 }
    elseif accMode == "wwt" and not resolvingWWT then
        local wwt = _G.WhoWonThatAPI
        if type(wwt) == "table" and type(wwt.GetTheme) == "function" then
            resolvingWWT = true
            local ok, wt = pcall(wwt.GetTheme)
            resolvingWWT = false
            local a = ok and type(wt) == "table" and wt.accent
            if type(a) == "table" and type(a[1]) == "number" and type(a[2]) == "number" and type(a[3]) == "number" then
                t.accent = { clamp01(a[1], 1), clamp01(a[2], 0.82), clamp01(a[3], 0), 1 }
                t.rule = { t.accent[1], t.accent[2], t.accent[3], t.rule[4] or 0.25 }
            end
        end
    elseif accMode == "mbs" and not resolvingMBS then
        -- Monra Bag System's accent. It can follow ours in turn: while we ask, a call back here keeps the default.
        local mbs = _G.MonraBagSystemAPI
        if type(mbs) == "table" and type(mbs.GetTheme) == "function" then
            resolvingMBS = true
            local ok, mt = pcall(mbs.GetTheme)
            resolvingMBS = false
            local a = ok and type(mt) == "table" and mt.accent
            if type(a) == "table" and type(a[1]) == "number" and type(a[2]) == "number" and type(a[3]) == "number" then
                t.accent = { clamp01(a[1], 1), clamp01(a[2], 0.82), clamp01(a[3], 0), 1 }
                t.rule = { t.accent[1], t.accent[2], t.accent[3], t.rule[4] or 0.25 }
            end
        end
    elseif accMode == "custom" and type(s.themeAccentColor) == "table" then
        local c = s.themeAccentColor
        t.accent = { clamp01(c[1], 1), clamp01(c[2], 0.82), clamp01(c[3], 0), 1 }
        t.rule = { t.accent[1], t.accent[2], t.accent[3], t.rule[4] or 0.25 }
    end

    -- Background opacity override
    if type(s.themeBgAlpha) == "number" then
        local a = clamp01(s.themeBgAlpha, t.bg[4])
        t.bg[4] = a
        t.trackerBgAlpha = nil
        if a <= 0 then
            t.band[4] = 0
        else
            t.band[4] = math.min(1, a + 0.12)
        end
    end

    -- Title bar opacity override
    if type(s.themeBandAlpha) == "number" then
        t.band[4] = clamp01(s.themeBandAlpha, t.band[4])
    end

    -- Whole window opacity (text included) and full opacity on mouse-over
    t.windowAlpha = type(s.themeWindowAlpha) == "number" and math.max(0.1, clamp01(s.themeWindowAlpha, 1)) or 1
    t.hoverFull = s.themeHoverFull ~= false

    -- Border override
    local brdMode = s.themeBorder or "theme"
    if brdMode ~= "theme" then
        t.trackerEdge = nil -- a border picked by hand shows on the tracker too
    end
    if brdMode == "thin" then
        t.backdrop.bgFile = "Interface\\Buttons\\WHITE8X8"
        t.backdrop.edgeFile = "Interface\\Buttons\\WHITE8X8"
        t.backdrop.edgeSize = 1
        t.backdrop.insets = { left = 0, right = 0, top = 0, bottom = 0 }
        t.backdrop.pad = 4
        t.backdrop.headerInset = 1
        if (t.border[4] or 0) <= 0.05 then
            t.border = { t.accent[1], t.accent[2], t.accent[3], 0.35 }
        end
    elseif brdMode == "blizzard" then
        t.backdrop.bgFile = "Interface\\Tooltips\\UI-Tooltip-Background"
        t.backdrop.edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border"
        t.backdrop.edgeSize = 12
        t.backdrop.insets = { left = 3, right = 3, top = 3, bottom = 3 }
        t.backdrop.pad = 7
        t.backdrop.headerInset = 4
        if (t.border[4] or 0) <= 0.05 then
            t.border = { 0.82, 0.72, 0.48, 0.92 }
        end
    elseif brdMode == "none" then
        t.backdrop.bgFile = "Interface\\Buttons\\WHITE8X8"
        t.backdrop.edgeFile = nil
        t.backdrop.edgeSize = 0
        t.backdrop.insets = { left = 0, right = 0, top = 0, bottom = 0 }
        t.backdrop.pad = 3
        t.backdrop.headerInset = 0
        t.border[4] = 0
    end

    -- Font family override
    local customPath = resolveFontOverride(s.themeFont)
    if customPath then
        t.font.path = customPath
    end

    -- Font outline override
    local outMode = s.themeOutline or "theme"
    if outMode == "NONE" then
        t.font.flags = ""
        t.font.shadow = true
    elseif outMode == "OUTLINE" or outMode == "THICKOUTLINE" then
        t.font.flags = outMode
        t.font.shadow = false
    end

    return t
end

local function writeColor(dst, src)
    dst[1], dst[2], dst[3], dst[4] = src[1], src[2], src[3], src[4]
end

local COLOR_KEYS = {
    "bg", "band", "border", "accent", "title", "questTitle", "text",
    "dim", "done", "warn", "info", "shop", "purple", "hover", "barBg", "rule", "itemBorder", "objective",
}

function T.ApplyTo(C)
    local t = T.Resolve()
    for _, k in ipairs(COLOR_KEYS) do
        if type(C[k]) ~= "table" then C[k] = {} end
        writeColor(C[k], t[k])
    end
    C.headerLineAlpha = t.headerLineAlpha
    C.backdrop = t.backdrop
    C.font = t.font
    C.themeId = t.id
    C.windowAlpha = t.windowAlpha
    C.hoverFull = t.hoverFull
    C.card = t.card
    C.bar = t.bar
    C.headerArt = t.headerArt
    C.objNub = t.objNub
    C.checkAtlas = t.checkAtlas
    C.levelInTitle = t.levelInTitle and true or false
    C.hoverWhite = t.hoverWhite and true or false
    C.objDash = t.objDash and true or false
    C.trackerBgAlpha = t.trackerBgAlpha
    C.trackerEdge = t.trackerEdge ~= false
    return t
end

function T.ResetOverrides()
    local s = settings()
    s.theme = "auto"
    s.themeAccentMode = "theme"
    s.themeAccentColor = nil
    s.themeBgAlpha = nil
    s.themeBandAlpha = nil
    s.themeWindowAlpha = nil
    s.themeHoverFull = nil
    s.themeBorder = "theme"
    s.themeFont = "theme"
    s.themeOutline = "theme"
    T.NotifyChange()
end

---------------------------------------------------------------------------
-- Quest cards: the shade behind one quest in the tracker (and in the options preview)
---------------------------------------------------------------------------

-- An atlas of the client's own art, if this client has it (else false, the texture untouched).
function T.SetAtlasSafe(tex, atlas)
    if not (atlas and tex and tex.SetAtlas and C_Texture and C_Texture.GetAtlasInfo) then return false end
    local okInfo, info = pcall(C_Texture.GetAtlasInfo, atlas)
    if not (okInfo and info) then return false end
    return pcall(tex.SetAtlas, tex, atlas) and true or false
end

local function shade(c, f)
    return math.min(1, c[1] * f), math.min(1, c[2] * f), math.min(1, c[3] * f)
end

local function gradient(tex, orient, r1, g1, b1, a1, r2, g2, b2, a2)
    if tex.SetGradient and CreateColor then
        if pcall(tex.SetGradient, tex, orient, CreateColor(r1, g1, b1, a1), CreateColor(r2, g2, b2, a2)) then
            return true
        end
    end
    if tex.SetGradientAlpha then
        return pcall(tex.SetGradientAlpha, tex, orient, r1, g1, b1, a1, r2, g2, b2, a2) and true or false
    end
    return false
end
T.Gradient = gradient

-- Paints a progress bar's track and fill (placed by the caller) in the theme's bar style:
--   flat   - solid colours;
--   gloss  - the fill lighter at the top;
--   status - the game's status bar texture, tinted;
--   stat   - the modern client's stat bar art (falls back to status).
-- edge (optional): a texture placed 1 px around the track, shown when the style has an edge colour.
function T.StyleBar(track, fill, edge, bar, color, trackColor)
    bar = bar or { style = "flat" }
    local style = bar.style or "flat"
    local fc = bar.fill or color or { 1, 0.82, 0 }
    local tc = trackColor or { 0, 0, 0, 0.5 }
    track:SetVertexColor(1, 1, 1, 1)
    fill:SetVertexColor(1, 1, 1, 1)
    track:SetTexCoord(0, 1, 0, 1)
    fill:SetTexCoord(0, 1, 0, 1)
    if style == "stat" and T.SetAtlasSafe(track, "common-stat-bar-BG") and T.SetAtlasSafe(fill, "common-stat-bar-white") then
        fill:SetVertexColor(fc[1], fc[2], fc[3], 1)
        if edge then edge:Hide() end
        return
    end
    track:SetColorTexture(tc[1], tc[2], tc[3], tc[4] or 1)
    if style == "status" or style == "stat" then
        fill:SetTexture("Interface\\TargetingFrame\\UI-StatusBar")
        fill:SetVertexColor(fc[1], fc[2], fc[3], 1)
    elseif style == "gloss" then
        fill:SetColorTexture(1, 1, 1, 1)
        local r1, g1, b1 = shade(fc, 0.72)
        local r2, g2, b2 = shade(fc, 1.25)
        if not gradient(fill, "VERTICAL", r1, g1, b1, 0.95, r2, g2, b2, 0.95) then
            fill:SetColorTexture(fc[1], fc[2], fc[3], 0.9)
        end
    else
        fill:SetColorTexture(fc[1], fc[2], fc[3], 0.9)
    end
    if edge then
        local e = bar.edge or (style == "stat" and { 0, 0, 0, 0.85 })
        if e then
            edge:SetColorTexture(e[1], e[2], e[3], e[4] or 1)
            edge:Show()
        else
            edge:Hide()
        end
    end
end

-- A fill, a top sheen, a stripe at the left and four 1 px edges, on parent's BACKGROUND layer under its lines.
function T.MakeCard(parent)
    local c = { bg = parent:CreateTexture(nil, "BACKGROUND", nil, -6), edges = {} }
    c.sheen = parent:CreateTexture(nil, "BACKGROUND", nil, -5)
    c.stripe = parent:CreateTexture(nil, "BACKGROUND", nil, -4)
    for i = 1, 4 do
        c.edges[i] = parent:CreateTexture(nil, "BACKGROUND", nil, -5)
    end
    return c
end

-- Places card c over left/top (offsets from parent's TOPLEFT, top positive downward) with size w x h, painted
-- from the theme's card { bg, border, fadeTo, stripe = false }; tint (optional) colours the border, e.g. a quest
-- ready to turn in; stripe (optional) colours a 2 px strip at the left, e.g. the quest's level colour.
function T.PaintCard(c, parent, left, top, w, h, card, tint, stripe)
    card = card or { bg = { 0, 0, 0, 0.4 } }
    local bg, fadeTo = card.bg, card.fadeTo
    c.bg:ClearAllPoints()
    c.bg:SetPoint("TOPLEFT", parent, "TOPLEFT", left, -top)
    c.bg:SetSize(w, h)
    local painted = false
    if fadeTo and c.bg.SetGradient and CreateColor then
        c.bg:SetColorTexture(1, 1, 1, 1)
        painted = pcall(c.bg.SetGradient, c.bg, "HORIZONTAL", CreateColor(bg[1], bg[2], bg[3], bg[4] or 0.4),
            CreateColor(bg[1], bg[2], bg[3], fadeTo))
    end
    if not painted and fadeTo and c.bg.SetGradientAlpha then
        c.bg:SetColorTexture(1, 1, 1, 1)
        painted = pcall(c.bg.SetGradientAlpha, c.bg, "HORIZONTAL", bg[1], bg[2], bg[3], bg[4] or 0.4,
            bg[1], bg[2], bg[3], fadeTo)
    end
    if not painted then
        c.bg:SetColorTexture(bg[1], bg[2], bg[3], fadeTo and ((bg[4] or 0.4) + fadeTo) / 2 or (bg[4] or 0.4))
    end
    c.bg:Show()
    -- A soft light at the top (not on a card that fades out sideways).
    c.sheen:ClearAllPoints()
    if not fadeTo and card.sheen ~= false then
        c.sheen:SetPoint("TOPLEFT", c.bg, "TOPLEFT", 1, -1)
        c.sheen:SetPoint("TOPRIGHT", c.bg, "TOPRIGHT", -1, -1)
        c.sheen:SetHeight(math.max(1, math.min(14, h - 2)))
        c.sheen:SetColorTexture(1, 1, 1, 1)
        if not gradient(c.sheen, "VERTICAL", 1, 1, 1, 0, 1, 1, 1, 0.06) then c.sheen:SetColorTexture(1, 1, 1, 0.03) end
        c.sheen:Show()
    else
        c.sheen:Hide()
    end
    c.stripe:ClearAllPoints()
    if stripe and card.stripe ~= false then
        c.stripe:SetPoint("TOPLEFT", c.bg, "TOPLEFT", 0, 0)
        c.stripe:SetPoint("BOTTOMLEFT", c.bg, "BOTTOMLEFT", 0, 0)
        c.stripe:SetWidth(2)
        c.stripe:SetColorTexture(stripe[1], stripe[2], stripe[3], 0.9)
        c.stripe:Show()
    else
        c.stripe:Hide()
    end
    local e = tint and { tint[1], tint[2], tint[3], 0.45 } or card.border
    local E = c.edges
    for i = 1, 4 do E[i]:ClearAllPoints() end
    if e then
        E[1]:SetPoint("TOPLEFT", c.bg, "TOPLEFT")
        E[1]:SetPoint("TOPRIGHT", c.bg, "TOPRIGHT")
        E[1]:SetHeight(1)
        E[2]:SetPoint("BOTTOMLEFT", c.bg, "BOTTOMLEFT")
        E[2]:SetPoint("BOTTOMRIGHT", c.bg, "BOTTOMRIGHT")
        E[2]:SetHeight(1)
        E[3]:SetPoint("TOPLEFT", c.bg, "TOPLEFT", 0, -1)
        E[3]:SetPoint("BOTTOMLEFT", c.bg, "BOTTOMLEFT", 0, 1)
        E[3]:SetWidth(1)
        E[4]:SetPoint("TOPRIGHT", c.bg, "TOPRIGHT", 0, -1)
        E[4]:SetPoint("BOTTOMRIGHT", c.bg, "BOTTOMRIGHT", 0, 1)
        E[4]:SetWidth(1)
        for i = 1, 4 do
            E[i]:SetColorTexture(e[1], e[2], e[3], e[4] or 0.2)
            E[i]:Show()
        end
    else
        for i = 1, 4 do E[i]:Hide() end
    end
end

function T.HideCard(c)
    c.bg:Hide()
    c.sheen:Hide()
    c.stripe:Hide()
    for i = 1, 4 do c.edges[i]:Hide() end
end

---------------------------------------------------------------------------
-- Standard Dialog Skinning (Options, Cleanup, Conflicts)
---------------------------------------------------------------------------

local function shouldSkinDialogsWith(uiId)
    local eff = T.EffectiveId()
    return eff == uiId
end

local function dialogHairline(cur)
    local b = cur and cur.border
    if not b or (b[4] or 0) < 0.12 or (b[1] + b[2] + b[3]) < 0.25 then
        local a = cur and cur.accent or { 1, 0.82, 0 }
        return { a[1] * 0.4 + 0.55, a[2] * 0.4 + 0.55, a[3] * 0.4 + 0.55, 0.28 }
    end
    return { b[1], b[2], b[3], math.max(0.36, b[4] or 0.55) }
end

local function dialogRectEdges(target, sublevel, thickness)
    local e = {}
    local t = thickness or 1
    local function mk()
        local tex = target:CreateTexture(nil, "BORDER", nil, sublevel or -3)
        return tex
    end
    e.top = mk()
    e.top:SetPoint("TOPLEFT", 0, 0)
    e.top:SetPoint("TOPRIGHT", 0, 0)
    e.top:SetHeight(t)
    e.bot = mk()
    e.bot:SetPoint("BOTTOMLEFT", 0, 0)
    e.bot:SetPoint("BOTTOMRIGHT", 0, 0)
    e.bot:SetHeight(t)
    e.left = mk()
    e.left:SetPoint("TOPLEFT", 0, -t)
    e.left:SetPoint("BOTTOMLEFT", 0, t)
    e.left:SetWidth(t)
    e.right = mk()
    e.right:SetPoint("TOPRIGHT", 0, -t)
    e.right:SetPoint("BOTTOMRIGHT", 0, t)
    e.right:SetWidth(t)
    return e
end

local function setEdgesColor(e, r, g, b, a, shown)
    for _, k in ipairs({ "top", "bot", "left", "right" }) do
        local tex = e[k]
        if tex then
            if shown then
                tex:SetColorTexture(r, g, b, a)
                tex:Show()
            else
                tex:Hide()
            end
        end
    end
end

local function saveBlizzButtonTextures(btn)
    if not btn then return end
    if btn._qtpOrigAlpha then
        for reg in pairs(btn._qtpOrigAlpha) do
            if reg and reg.SetAlpha then reg:SetAlpha(0) end
        end
        return
    end
    local orig = {}
    local function hideTex(reg)
        if reg and reg.GetAlpha and reg.SetAlpha and not reg._qtpOwned then
            orig[reg] = reg:GetAlpha() or 1
            reg:SetAlpha(0)
        end
    end
    for _, fnName in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture", "GetHighlightTexture" }) do
        if btn[fnName] then hideTex(btn[fnName](btn)) end
    end
    for _, key in ipairs({ "Left", "Middle", "Right", "NormalTexture", "PushedTexture", "DisabledTexture" }) do
        hideTex(btn[key])
    end
    if btn.GetRegions then
        for _, reg in ipairs({ btn:GetRegions() }) do
            if reg and reg.GetObjectType and reg:GetObjectType() == "Texture" then
                hideTex(reg)
            end
        end
    end
    btn._qtpOrigAlpha = orig
end

local function restoreBlizzButtonTextures(btn)
    if not (btn and btn._qtpOrigAlpha) then return end
    for reg, alpha in pairs(btn._qtpOrigAlpha) do
        if reg and reg.SetAlpha then reg:SetAlpha(alpha) end
    end
end

local function paintQtpButton(btn, cur)
    if not btn then return end
    local ui = btn._qtpBtn
    if not ui then
        ui = {}
        ui.bg = btn:CreateTexture(nil, "BACKGROUND", nil, -2)
        ui.bg._qtpOwned = true
        ui.bg:SetAllPoints()
        ui.edges = dialogRectEdges(btn, -1, 1)
        for _, k in ipairs({ "top", "bot", "left", "right" }) do
            ui.edges[k]._qtpOwned = true
        end
        btn._qtpBtn = ui
        if btn.HookScript then
            btn:HookScript("OnEnter", function(self) self._qtpHot = true; paintQtpButton(self) end)
            btn:HookScript("OnLeave", function(self) self._qtpHot = false; self._qtpPressed = false; paintQtpButton(self) end)
            btn:HookScript("OnMouseDown", function(self) if self.IsEnabled and not self:IsEnabled() then return end; self._qtpPressed = true; paintQtpButton(self) end)
            btn:HookScript("OnMouseUp", function(self) self._qtpPressed = false; paintQtpButton(self) end)
            btn:HookScript("OnEnable", function(self) paintQtpButton(self) end)
            btn:HookScript("OnDisable", function(self) paintQtpButton(self) end)
        end
    end
    local eff = T.EffectiveId()
    if eff == "blizzard" then
        ui.bg:Hide()
        setEdgesColor(ui.edges, 0, 0, 0, 0, false)
        restoreBlizzButtonTextures(btn)
        return
    end
    cur = cur or T.Resolve()
    saveBlizzButtonTextures(btn)
    local brd = dialogHairline(cur)
    local band = cur.band or cur.bg
    local enabled = not btn.IsEnabled or btn:IsEnabled()
    local acc = cur.accent or { 1, 0.82, 0 }
    local bgR, bgG, bgB, bgA
    local brR, brG, brB, brA
    local txR, txG, txB, txA
    if not enabled then
        bgR, bgG, bgB, bgA = band[1] * 0.6, band[2] * 0.6, band[3] * 0.6, 0.35
        brR, brG, brB, brA = brd[1], brd[2], brd[3], brd[4] * 0.45
        local dim = cur.dim or { 0.55, 0.55, 0.55 }
        txR, txG, txB, txA = dim[1], dim[2], dim[3], 0.55
    elseif btn._qtpHot or btn._qtpPressed then
        bgR = band[1] * 0.8 + acc[1] * 0.2
        bgG = band[2] * 0.8 + acc[2] * 0.2
        bgB = band[3] * 0.8 + acc[3] * 0.2
        bgA = btn._qtpPressed and 0.96 or 0.88
        brR, brG, brB, brA = acc[1], acc[2], acc[3], 0.78
        local tt = cur.title or { 1, 1, 1 }
        txR, txG, txB, txA = tt[1], tt[2], tt[3], 1
    else
        bgR, bgG, bgB, bgA = band[1] * 0.85, band[2] * 0.85, band[3] * 0.85, 0.78
        brR, brG, brB, brA = brd[1], brd[2], brd[3], brd[4]
        local txt = cur.text or { 0.92, 0.92, 0.90 }
        txR, txG, txB, txA = txt[1], txt[2], txt[3], 1
    end
    ui.bg:SetColorTexture(bgR, bgG, bgB, bgA)
    ui.bg:Show()
    setEdgesColor(ui.edges, brR, brG, brB, brA, true)
    local fs = btn.GetFontString and btn:GetFontString()
    if fs and fs.SetTextColor then fs:SetTextColor(txR, txG, txB, txA) end
end

local function paintQtpClose(btn, cur)
    if not btn then return end
    local ui = btn._qtpClose
    if not ui then
        ui = {}
        ui.bg = btn:CreateTexture(nil, "BACKGROUND", nil, -2)
        ui.bg._qtpOwned = true
        ui.bg:SetPoint("TOPLEFT", 3, -3)
        ui.bg:SetPoint("BOTTOMRIGHT", -3, 3)
        ui.edges = dialogRectEdges(btn, -1, 1)
        for _, k in ipairs({ "top", "bot", "left", "right" }) do
            ui.edges[k]._qtpOwned = true
        end
        ui.edges.top:ClearAllPoints(); ui.edges.top:SetPoint("TOPLEFT", ui.bg, "TOPLEFT"); ui.edges.top:SetPoint("TOPRIGHT", ui.bg, "TOPRIGHT")
        ui.edges.bot:ClearAllPoints(); ui.edges.bot:SetPoint("BOTTOMLEFT", ui.bg, "BOTTOMLEFT"); ui.edges.bot:SetPoint("BOTTOMRIGHT", ui.bg, "BOTTOMRIGHT")
        ui.edges.left:ClearAllPoints(); ui.edges.left:SetPoint("TOPLEFT", ui.bg, "TOPLEFT", 0, -1); ui.edges.left:SetPoint("BOTTOMLEFT", ui.bg, "BOTTOMLEFT", 0, 1)
        ui.edges.right:ClearAllPoints(); ui.edges.right:SetPoint("TOPRIGHT", ui.bg, "TOPRIGHT", 0, -1); ui.edges.right:SetPoint("BOTTOMRIGHT", ui.bg, "BOTTOMRIGHT", 0, 1)
        if btn.CreateLine then
            local function diag(x1, y1, x2, y2)
                local ln = btn:CreateLine(nil, "OVERLAY")
                ln._qtpOwned = true
                ln:SetThickness(1.5)
                ln:SetStartPoint("CENTER", x1, y1)
                ln:SetEndPoint("CENTER", x2, y2)
                return ln
            end
            ui.x1 = diag(-4.5, 4.5, 4.5, -4.5)
            ui.x2 = diag(-4.5, -4.5, 4.5, 4.5)
        else
            ui.glyph = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            ui.glyph:SetPoint("CENTER", 0, 1)
            ui.glyph:SetText("x")
        end
        btn._qtpClose = ui
        if btn.HookScript then
            btn:HookScript("OnEnter", function(self) self._qtpHot = true; paintQtpClose(self) end)
            btn:HookScript("OnLeave", function(self) self._qtpHot = false; self._qtpPressed = false; paintQtpClose(self) end)
            btn:HookScript("OnMouseDown", function(self) self._qtpPressed = true; paintQtpClose(self) end)
            btn:HookScript("OnMouseUp", function(self) self._qtpPressed = false; paintQtpClose(self) end)
        end
    end
    local eff = T.EffectiveId()
    if eff == "blizzard" then
        ui.bg:Hide()
        setEdgesColor(ui.edges, 0, 0, 0, 0, false)
        if ui.x1 then ui.x1:Hide(); ui.x2:Hide() end
        if ui.glyph then ui.glyph:Hide() end
        restoreBlizzButtonTextures(btn)
        return
    end
    cur = cur or T.Resolve()
    saveBlizzButtonTextures(btn)
    local brd = dialogHairline(cur)
    local band = cur.band or cur.bg
    local fg = cur.text or { 0.9, 0.9, 0.9 }
    local bgR, bgG, bgB, bgA = band[1] * 0.85, band[2] * 0.85, band[3] * 0.85, 0.65
    local brR, brG, brB, brA = brd[1], brd[2], brd[3], brd[4] * 0.85
    local fgR, fgG, fgB = fg[1], fg[2], fg[3]
    if btn._qtpHot or btn._qtpPressed then
        bgR, bgG, bgB = 0.88, 0.24, 0.22
        bgA = btn._qtpPressed and 0.45 or 0.30
        brR, brG, brB, brA = 0.95, 0.36, 0.32, 0.88
        fgR, fgG, fgB = 1, 0.92, 0.90
    end
    ui.bg:SetColorTexture(bgR, bgG, bgB, bgA)
    ui.bg:Show()
    setEdgesColor(ui.edges, brR, brG, brB, brA, true)
    if ui.x1 then
        ui.x1:SetColorTexture(fgR, fgG, fgB, 1); ui.x1:Show()
        ui.x2:SetColorTexture(fgR, fgG, fgB, 1); ui.x2:Show()
    elseif ui.glyph then
        ui.glyph:SetTextColor(fgR, fgG, fgB); ui.glyph:Show()
    end
end

local function setBlizzChromeShown(frame, parts, show)
    local keys = { "NineSlice", "Bg", "TitleBg", "TopTileStreaks",
        "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner",
        "TopBorder", "BottomBorder", "LeftBorder", "RightBorder" }
    local function toggle(container, keyList)
        for _, key in ipairs(keyList) do
            local reg = container[key]
            if reg and reg.SetShown then
                frame._qtpHidden = frame._qtpHidden or {}
                if not show and frame._qtpHidden[reg] == nil then
                    frame._qtpHidden[reg] = reg.IsShown and reg:IsShown() and true or false
                end
                if show then
                    if frame._qtpHidden[reg] then reg:Show() end
                else
                    reg:Hide()
                end
            end
        end
    end
    toggle(frame, keys)
    if parts and parts.inset then
        toggle(parts.inset, { "NineSlice", "Bg", "InsetBorderTop", "InsetBorderBottom",
            "InsetBorderLeft", "InsetBorderRight", "InsetBorderTopLeft", "InsetBorderTopRight",
            "InsetBorderBottomLeft", "InsetBorderBottomRight" })
    end
end

local function applyQtpDialogSkin(frame, parts)
    local eff = T.EffectiveId()
    local blizz = (eff == "blizzard")
    if not (parts and parts.noShell) then
        setBlizzChromeShown(frame, parts, blizz)
    end
    if blizz then
        if frame._qtpDialog then
            local d = frame._qtpDialog
            d.bg:Hide(); d.band:Hide(); d.line:Hide()
            setEdgesColor(d.edges, 0, 0, 0, 0, false)
        end
        if parts and parts.inset and parts.inset._qtpInset then
            local ins = parts.inset._qtpInset
            ins.bg:Hide()
            setEdgesColor(ins.edges, 0, 0, 0, 0, false)
        end
        if parts and parts.close then paintQtpClose(parts.close) end
        for _, b in ipairs(parts and parts.buttons or {}) do paintQtpButton(b) end
        return
    end

    local cur = T.Resolve()
    local brd = dialogHairline(cur)
    if not (parts and parts.noShell) then
        local d = frame._qtpDialog
        if not d then
            d = {}
            d.bg = frame:CreateTexture(nil, "BACKGROUND", nil, -6)
            d.bg:SetAllPoints()
            d.band = frame:CreateTexture(nil, "BACKGROUND", nil, -5)
            d.band:SetPoint("TOPLEFT", 1, -1)
            d.band:SetPoint("TOPRIGHT", -1, -1)
            d.band:SetHeight(24)
            d.line = frame:CreateTexture(nil, "BORDER", nil, -4)
            d.line:SetPoint("TOPLEFT", d.band, "BOTTOMLEFT")
            d.line:SetPoint("TOPRIGHT", d.band, "BOTTOMRIGHT")
            d.line:SetHeight(1)
            d.edges = dialogRectEdges(frame, -3, 1)
            frame._qtpDialog = d
        end
        local airy = (eff == "glass" or eff == "minimal")
        d.bg:SetColorTexture(cur.bg[1], cur.bg[2], cur.bg[3], math.max(airy and 0.65 or 0.90, cur.bg[4] or 0.94))
        d.bg:Show()
        d.band:SetColorTexture(cur.band[1], cur.band[2], cur.band[3], math.max(airy and 0.72 or 0.92, cur.band[4] or 0.95))
        d.band:Show()
        d.line:SetColorTexture(cur.accent[1], cur.accent[2], cur.accent[3], math.max(0.55, cur.headerLineAlpha or 0.55))
        d.line:Show()
        setEdgesColor(d.edges, brd[1], brd[2], brd[3], brd[4], true)
    end

    if parts and parts.inset then
        local insFrame = parts.inset
        local ins = insFrame._qtpInset
        if not ins then
            ins = {}
            ins.bg = insFrame:CreateTexture(nil, "BACKGROUND", nil, -4)
            ins.bg:SetAllPoints()
            ins.edges = dialogRectEdges(insFrame, -3, 1)
            insFrame._qtpInset = ins
        end
        ins.bg:SetColorTexture(
            cur.band[1] * 0.35 + cur.bg[1] * 0.65,
            cur.band[2] * 0.35 + cur.bg[2] * 0.65,
            cur.band[3] * 0.35 + cur.bg[3] * 0.65,
            0.48
        )
        ins.bg:Show()
        setEdgesColor(ins.edges, brd[1], brd[2], brd[3], brd[4] * 0.55, true)
    end

    if frame.TitleText and frame.TitleText.SetTextColor then
        local tt = cur.title or { 0.96, 0.96, 0.96 }
        frame.TitleText:SetTextColor(tt[1], tt[2], tt[3])
    end
    if parts and parts.close then paintQtpClose(parts.close, cur) end
    for _, b in ipairs(parts and parts.buttons or {}) do paintQtpButton(b, cur) end
end

local function applyDialog(frame, parts)
    if not frame then return end
    parts = parts or {}
    local entry = dialogRegistry[frame]
    local skinned = entry and entry.skinnedBy

    if euiSkin and not skinned and shouldSkinDialogsWith("ellesmere") then
        local ok = pcall(function()
            if not parts.noShell then
                euiSkin.Shell(frame)
            end
            if parts.close and euiSkin.CloseButton then euiSkin.CloseButton(parts.close) end
            if parts.inset and euiSkin.Inset then euiSkin.Inset(parts.inset) end
            for _, b in ipairs(parts.buttons or {}) do euiSkin.Button(b) end
            for _, cb in ipairs(parts.checks or {}) do euiSkin.Checkbox(cb) end
            for _, sb in ipairs(parts.scrollBars or {}) do euiSkin.ScrollBar(sb) end
        end)
        if ok then
            dialogRegistry[frame].skinnedBy = "ellesmere"
            return
        end
    end

    if not skinned and shouldSkinDialogsWith("elvui") and type(_G.ElvUI) == "table" and type(_G.ElvUI[1]) == "table" then
        local E = _G.ElvUI[1]
        local ES = E.GetModule and E:GetModule("Skins", true)
        if ES then
            local ok = pcall(function()
                if not parts.noShell and ES.HandleFrame then ES:HandleFrame(frame) end
                if parts.close and ES.HandleCloseButton then ES:HandleCloseButton(parts.close) end
                for _, b in ipairs(parts.buttons or {}) do
                    if ES.HandleButton then ES:HandleButton(b) end
                end
                for _, cb in ipairs(parts.checks or {}) do
                    if ES.HandleCheckBox then ES:HandleCheckBox(cb) end
                end
                for _, sb in ipairs(parts.scrollBars or {}) do
                    if ES.HandleScrollBar then ES:HandleScrollBar(sb) end
                end
            end)
            if ok then
                dialogRegistry[frame].skinnedBy = "elvui"
                return
            end
        end
    end

    if skinned == "ellesmere" or skinned == "elvui" then return end
    applyQtpDialogSkin(frame, parts)
end

function T.RegisterDialog(frame, parts)
    if not frame then return end
    dialogRegistry[frame] = { parts = parts or {} }
    applyDialog(frame, parts)
end

function T.SkinButton(b)
    if not b then return end
    buttonRegistry[b] = true
    if euiSkin and shouldSkinDialogsWith("ellesmere") then
        b._qtpSkinnedBy = "ellesmere"
        pcall(euiSkin.Button, b)
        return
    elseif shouldSkinDialogsWith("elvui") and type(_G.ElvUI) == "table" and type(_G.ElvUI[1]) == "table" then
        local E = _G.ElvUI[1]
        local ES = E.GetModule and E:GetModule("Skins", true)
        if ES and ES.HandleButton then
            b._qtpSkinnedBy = "elvui"
            pcall(ES.HandleButton, ES, b)
            return
        end
    end
    if b._qtpSkinnedBy then return end
    paintQtpButton(b)
end

function T.SkinCheck(cb)
    if not cb then return end
    if euiSkin and shouldSkinDialogsWith("ellesmere") then
        pcall(euiSkin.Checkbox, cb)
    elseif shouldSkinDialogsWith("elvui") and type(_G.ElvUI) == "table" and type(_G.ElvUI[1]) == "table" then
        local E = _G.ElvUI[1]
        local ES = E.GetModule and E:GetModule("Skins", true)
        if ES and ES.HandleCheckBox then pcall(ES.HandleCheckBox, ES, cb) end
    end
end

function T.SkinScrollBar(sb)
    if not sb then return end
    if euiSkin and shouldSkinDialogsWith("ellesmere") then
        pcall(euiSkin.ScrollBar, sb)
    elseif shouldSkinDialogsWith("elvui") and type(_G.ElvUI) == "table" and type(_G.ElvUI[1]) == "table" then
        local E = _G.ElvUI[1]
        local ES = E.GetModule and E:GetModule("Skins", true)
        if ES and ES.HandleScrollBar then pcall(ES.HandleScrollBar, ES, sb) end
    end
end

function T.SkinClose(btn)
    if not btn then return end
    if euiSkin and shouldSkinDialogsWith("ellesmere") then
        pcall(euiSkin.CloseButton, btn)
    elseif shouldSkinDialogsWith("elvui") and type(_G.ElvUI) == "table" and type(_G.ElvUI[1]) == "table" then
        local E = _G.ElvUI[1]
        local ES = E.GetModule and E:GetModule("Skins", true)
        if ES and ES.HandleCloseButton then pcall(ES.HandleCloseButton, ES, btn) end
    end
end

function T.ApplyRegisteredDialogs()
    for frame, info in pairs(dialogRegistry) do
        applyDialog(frame, info.parts)
    end
    local cur = T.Resolve()
    for b in pairs(buttonRegistry) do
        if not b._qtpSkinnedBy then
            paintQtpButton(b, cur)
        end
    end
end

---------------------------------------------------------------------------
-- Theme Options Builder (shared by standalone window and Blizzard settings)
---------------------------------------------------------------------------

do
    local menuRows = {}

    local function closeMenu()
        if menu then menu:Hide() end
        if dismiss then dismiss:Hide() end
        activeAnchor = nil
    end

    local function ensureMenu()
        if menu then return end
        dismiss = CreateFrame("Button", nil, UIParent)
        dismiss:SetAllPoints(UIParent)
        dismiss:SetFrameStrata("FULLSCREEN_DIALOG")
        dismiss:SetFrameLevel(1)
        dismiss:SetScript("OnClick", closeMenu)
        dismiss:Hide()

        menu = CreateFrame("Frame", "QuestTrackerProMenu", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        menu:SetFrameStrata("FULLSCREEN_DIALOG")
        menu:SetFrameLevel(10)
        menu:SetClampedToScreen(true)
        menu:EnableMouse(true)
        menu:SetScript("OnHide", function()
            if dismiss then dismiss:Hide() end
            activeAnchor = nil
        end)

        menu.sf = CreateFrame("ScrollFrame", nil, menu, "UIPanelScrollFrameTemplate")
        menu.sf:SetPoint("TOPLEFT", 4, -4)
        menu.sf:SetPoint("BOTTOMRIGHT", -24, 4)
        if menu.sf.ScrollBar then
            T.SkinScrollBar(menu.sf.ScrollBar)
            menuSkinnedBy = T.EffectiveId()
        end
        menu.child = CreateFrame("Frame", nil, menu.sf)
        menu.sf:SetScrollChild(menu.child)
    end

    local function openMenu(anchor, items, currentId, onPick)
        ensureMenu()
        if menu:IsShown() and activeAnchor == anchor then
            closeMenu()
            return
        end
        activeAnchor = anchor
        local cur = T.Resolve()
        if menu.SetBackdrop then
            local bd = cur.backdrop
            menu:SetBackdrop({
                bgFile = bd.bgFile or "Interface\\Buttons\\WHITE8X8",
                edgeFile = bd.edgeFile or "Interface\\Buttons\\WHITE8X8",
                edgeSize = bd.edgeSize > 0 and bd.edgeSize or 1,
                insets = bd.insets,
            })
            menu:SetBackdropColor(cur.bg[1], cur.bg[2], cur.bg[3], 0.96)
            if menu.SetBackdropBorderColor then
                local ba = cur.border[4] or 0
                local lum = (cur.border[1] or 0) + (cur.border[2] or 0) + (cur.border[3] or 0)
                if ba <= 0.05 or lum < 0.25 then
                    menu:SetBackdropBorderColor(0.45, 0.45, 0.45, 0.85)
                else
                    menu:SetBackdropBorderColor(cur.border[1], cur.border[2], cur.border[3], math.max(0.5, ba))
                end
            end
        end

        local rowH, maxVisible = 20, 12
        local count = #items
        local visible = math.min(count, maxVisible)
        local mw = math.max(anchor:GetWidth() or 190, 190)
        local mh = visible * rowH + 8
        local needScroll = count > maxVisible
        menu:SetSize(mw + (needScroll and 16 or 0), mh)
        menu.sf:ClearAllPoints()
        menu.sf:SetPoint("TOPLEFT", 4, -4)
        menu.sf:SetPoint("BOTTOMRIGHT", needScroll and -24 or -4, 4)
        if menu.sf.ScrollBar then
            menu.sf.ScrollBar:SetShown(needScroll)
        end

        local cw = mw + (needScroll and 16 or 0) - (needScroll and 28 or 8)
        menu.child:SetSize(cw, math.max(1, count * rowH))
        for i, item in ipairs(items) do
            local b = menuRows[i]
            if not b then
                b = CreateFrame("Button", nil, menu.child)
                b:SetHeight(rowH)
                b.hl = b:CreateTexture(nil, "HIGHLIGHT")
                b.hl:SetAllPoints()
                b.hl:SetColorTexture(1, 1, 1, 0.12)
                b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                b.text:SetPoint("LEFT", 6, 0)
                b.text:SetPoint("RIGHT", -6, 0)
                b.text:SetJustifyH("LEFT")
                b.text:SetWordWrap(false)
                menuRows[i] = b
            end
            b:SetWidth(cw)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", 0, -(i - 1) * rowH)
            local picked = item.id == currentId
            b.text:SetText((picked and "|cff40ff80> |r" or "   ") .. item.label)
            if picked then
                b.text:SetTextColor(1, 0.85, 0.25)
            else
                b.text:SetTextColor(0.95, 0.95, 0.95)
            end
            b:SetScript("OnClick", function()
                closeMenu()
                onPick(item.id)
            end)
            b:Show()
        end
        for i = count + 1, #menuRows do
            menuRows[i]:Hide()
        end
        menu.sf:SetVerticalScroll(0)
        menu:ClearAllPoints()
        menu:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
        dismiss:Show()
        menu:Show()
    end

    local function openColorPicker(r, g, b, onChange, onCancel)
        if not ColorPickerFrame then return end
        if ColorPickerFrame.SetupColorPickerAndShow then
            ColorPickerFrame:SetupColorPickerAndShow({
                r = r, g = g, b = b, hasOpacity = false,
                swatchFunc = function()
                    local nr, ng, nb = ColorPickerFrame:GetColorRGB()
                    onChange(nr, ng, nb)
                end,
                cancelFunc = function()
                    local pr, pg, pb = ColorPickerFrame:GetPreviousValues()
                    onCancel(pr, pg, pb)
                end,
            })
        else
            ColorPickerFrame.hasOpacity = false
            ColorPickerFrame.previousValues = { r, g, b }
            ColorPickerFrame.func = function()
                local nr, ng, nb = ColorPickerFrame:GetColorRGB()
                onChange(nr, ng, nb)
            end
            ColorPickerFrame.cancelFunc = function(prev)
                if prev then onCancel(prev[1], prev[2], prev[3]) end
            end
            ColorPickerFrame:SetColorRGB(r, g, b)
            ColorPickerFrame:Show()
        end
    end

    local function optionLabel(list, id)
        for _, entry in ipairs(list) do
            if entry.id == id then return L[entry.labelKey] or entry.label or id end
        end
        return id
    end

    local function menuItems(list)
        local out = {}
        for _, entry in ipairs(list) do
            out[#out + 1] = { id = entry.id, label = L[entry.labelKey] or entry.label or entry.id }
        end
        return out
    end

    function T.BuildOptions(pg, y, pageW, onApply)
        pg:HookScript("OnHide", closeMenu)

        local gridW = math.min(348, pageW - 24)
        local head = pg:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        head:SetPoint("TOPLEFT", 12, y - 6)
        head:SetText(L.THEME_SECTION)
        local activeLbl = pg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        activeLbl:SetPoint("TOPRIGHT", pg, "TOPLEFT", 12 + gridW, y - 8)
        activeLbl:SetJustifyH("RIGHT")
        local rule = pg:CreateTexture(nil, "ARTWORK")
        rule:SetPoint("TOPLEFT", 12, y - 22)
        rule:SetSize(gridW, 1)
        rule:SetColorTexture(1, 0.82, 0, 0.35)
        y = y - 30

        local updaters = {}
        local hoverThemeId
        local previewBox
        local updatePreview

        -- Visual theme cards (3 columns)
        local cols, cardH, gap = 3, 34, 6
        local cardW = math.floor((gridW - (cols - 1) * gap) / cols)
        local cards = {}

        local function applyCardLook(card, pt, selected, available)
            if card.SetEnabled then card:SetEnabled(available) end
            if not available then
                if card.SetBackdrop and card._cardMode ~= "unavail" then
                    card._cardMode = "unavail"
                    card:SetBackdrop({
                        bgFile = "Interface\\Buttons\\WHITE8X8",
                        edgeFile = "Interface\\Buttons\\WHITE8X8",
                        edgeSize = 1,
                        insets = { left = 0, right = 0, top = 0, bottom = 0 },
                    })
                    card:SetBackdropColor(0.05, 0.05, 0.05, 0.45)
                    if card.SetBackdropBorderColor then
                        card:SetBackdropBorderColor(0.24, 0.24, 0.24, 0.45)
                    end
                end
                card.band:ClearAllPoints()
                card.band:SetPoint("TOPLEFT", 1, -1)
                card.band:SetPoint("TOPRIGHT", -1, -1)
                card.band:SetHeight(8)
                card.band:SetColorTexture(0.09, 0.09, 0.09, 0.50)
                card.stripe:SetColorTexture(0.28, 0.28, 0.28, 0.45)
                card.dot:SetColorTexture(0.35, 0.35, 0.35, 0.55)
                card.label:SetTextColor(0.42, 0.42, 0.42)
                card.hl:SetColorTexture(1, 1, 1, 0)
                for _, edge in ipairs(card.selEdges) do edge:Hide() end
                return
            end
            card.hl:SetColorTexture(1, 1, 1, 0.08)
            if card.SetBackdrop then
                local bd = pt.backdrop
                local bdKey = (bd.bgFile or "") .. "|" .. (bd.edgeFile or "") .. "|" .. tostring(bd.edgeSize)
                if card._cardMode ~= bdKey then
                    card._cardMode = bdKey
                    card:SetBackdrop({
                        bgFile = bd.bgFile or "Interface\\Buttons\\WHITE8X8",
                        edgeFile = bd.edgeFile or "Interface\\Buttons\\WHITE8X8",
                        edgeSize = (bd.edgeFile and bd.edgeSize == 12) and 8 or 1,
                        insets = bd.edgeFile and bd.insets or { left = 0, right = 0, top = 0, bottom = 0 },
                    })
                end
                card:SetBackdropColor(pt.bg[1], pt.bg[2], pt.bg[3], math.max(0.55, pt.bg[4] or 0.8))
                if card.SetBackdropBorderColor then
                    if selected then
                        card:SetBackdropBorderColor(pt.accent[1], pt.accent[2], pt.accent[3], 1)
                    elseif (pt.border[4] or 0) <= 0.05 then
                        card:SetBackdropBorderColor(0.45, 0.45, 0.45, 0.45)
                    else
                        card:SetBackdropBorderColor(pt.border[1], pt.border[2], pt.border[3], math.max(0.45, pt.border[4] or 0.8))
                    end
                end
            end
            local hi = (pt.backdrop and pt.backdrop.edgeFile == "Interface\\Tooltips\\UI-Tooltip-Border") and 2 or 1
            card.band:ClearAllPoints()
            card.band:SetPoint("TOPLEFT", hi, -hi)
            card.band:SetPoint("TOPRIGHT", -hi, -hi)
            card.band:SetHeight(8)
            card.band:SetColorTexture(pt.band[1], pt.band[2], pt.band[3], math.max(0.5, pt.band[4] or 0.9))
            card.stripe:SetColorTexture(pt.accent[1], pt.accent[2], pt.accent[3], 0.95)
            card.dot:SetColorTexture(pt.accent[1], pt.accent[2], pt.accent[3], 1)
            card.label:SetTextColor(pt.title[1], pt.title[2], pt.title[3])
            for _, edge in ipairs(card.selEdges) do
                edge:SetShown(selected)
                edge:SetColorTexture(pt.accent[1], pt.accent[2], pt.accent[3], 0.95)
            end
        end

        for i, entry in ipairs(T.LIST) do
            local col = (i - 1) % cols
            local row = math.floor((i - 1) / cols)
            local card = CreateFrame("Button", nil, pg, BackdropTemplateMixin and "BackdropTemplate" or nil)
            card.themeId = entry.id
            card:SetSize(cardW, cardH)
            card:SetPoint("TOPLEFT", 12 + col * (cardW + gap), y - row * (cardH + gap))

            card.band = card:CreateTexture(nil, "BACKGROUND", nil, 1)
            card.stripe = card:CreateTexture(nil, "BORDER")
            card.stripe:SetPoint("TOPLEFT", card.band, "BOTTOMLEFT")
            card.stripe:SetPoint("TOPRIGHT", card.band, "BOTTOMRIGHT")
            card.stripe:SetHeight(1)

            card.dot = card:CreateTexture(nil, "ARTWORK")
            card.dot:SetSize(6, 6)
            card.dot:SetPoint("LEFT", 8, -4)

            card.label = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            card.label:SetPoint("LEFT", card.dot, "RIGHT", 5, 0)
            card.label:SetPoint("RIGHT", -5, -4)
            card.label:SetJustifyH("LEFT")
            card.label:SetWordWrap(false)
            card.label:SetText(T.CardLabel(entry.id))

            card.hl = card:CreateTexture(nil, "HIGHLIGHT")
            card.hl:SetAllPoints()
            card.hl:SetColorTexture(1, 1, 1, 0.08)

            local eTop = card:CreateTexture(nil, "OVERLAY")
            eTop:SetPoint("TOPLEFT", 0, 0)
            eTop:SetPoint("TOPRIGHT", 0, 0)
            eTop:SetHeight(2)
            local eBot = card:CreateTexture(nil, "OVERLAY")
            eBot:SetPoint("BOTTOMLEFT", 0, 0)
            eBot:SetPoint("BOTTOMRIGHT", 0, 0)
            eBot:SetHeight(2)
            local eLeft = card:CreateTexture(nil, "OVERLAY")
            eLeft:SetPoint("TOPLEFT", 0, 0)
            eLeft:SetPoint("BOTTOMLEFT", 0, 0)
            eLeft:SetWidth(2)
            local eRight = card:CreateTexture(nil, "OVERLAY")
            eRight:SetPoint("TOPRIGHT", 0, 0)
            eRight:SetPoint("BOTTOMRIGHT", 0, 0)
            eRight:SetWidth(2)
            card.selEdges = { eTop, eBot, eLeft, eRight }

            if card.SetMotionScriptsWhileDisabled then
                card:SetMotionScriptsWhileDisabled(true)
            end
            card:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                if T.IsThemeAvailable(self.themeId) then
                    hoverThemeId = self.themeId
                    if updatePreview then updatePreview() end
                    GameTooltip:SetText(T.ThemeLabel(self.themeId))
                else
                    GameTooltip:SetText(T.ThemeLabel(self.themeId), 0.6, 0.6, 0.6)
                    GameTooltip:AddLine(L.THEME_UNAVAILABLE, 0.65, 0.65, 0.65, true)
                end
                GameTooltip:Show()
            end)
            card:SetScript("OnLeave", function()
                if hoverThemeId then
                    hoverThemeId = nil
                    if updatePreview then updatePreview() end
                end
                ns.HideTooltip()
            end)
            card:SetScript("OnClick", function(self)
                if not T.IsThemeAvailable(self.themeId) then return end
                settings().theme = self.themeId
                hoverThemeId = nil
                if onApply then onApply() end
            end)
            cards[i] = card
        end
        local numRows = math.ceil(#T.LIST / cols)
        y = y - numRows * cardH - (numRows - 1) * gap - 10

        -- Live mini-tracker preview box
        local pvCaption = pg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        pvCaption:SetPoint("TOPLEFT", 14, y)
        pvCaption:SetTextColor(0.72, 0.74, 0.80)
        y = y - 16

        local pvW, pvH = gridW, 120
        previewBox = CreateFrame("Frame", nil, pg, BackdropTemplateMixin and "BackdropTemplate" or nil)
        previewBox:SetSize(pvW, pvH)
        previewBox:SetPoint("TOPLEFT", 12, y)
        pg.previewBox = previewBox
        pg.themeCards = cards

        previewBox.band = previewBox:CreateTexture(nil, "BACKGROUND", nil, 1)
        previewBox.headLine = previewBox:CreateTexture(nil, "BORDER")
        previewBox.headLine:SetHeight(1)

        previewBox.title = previewBox:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        previewBox.title:SetJustifyH("CENTER")
        previewBox.title:SetWordWrap(false)
        previewBox.title:SetText(L.THEME_PREVIEW_ZONE)

        previewBox.sec = previewBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        previewBox.sec:SetJustifyH("CENTER")
        previewBox.sec:SetText((L.THEME_PREVIEW_SEC or "QUESTS HERE"):upper())

        previewBox.secRule = previewBox:CreateTexture(nil, "BORDER")
        previewBox.secRule:SetHeight(1)

        previewBox.chip1Bg = previewBox:CreateTexture(nil, "BACKGROUND", nil, 2)
        previewBox.chip1Bg:SetSize(22, 14)
        previewBox.chip1 = previewBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        previewBox.chip1:SetPoint("CENTER", previewBox.chip1Bg, "CENTER", 0, 0)
        previewBox.chip1:SetText("12")

        previewBox.q1 = previewBox:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        previewBox.q1:SetJustifyH("LEFT")
        previewBox.q1:SetWordWrap(false)
        previewBox.q1:SetText(L.THEME_PREVIEW_Q1)

        previewBox.obj1 = previewBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        previewBox.obj1:SetJustifyH("LEFT")
        previewBox.obj1:SetWordWrap(false)
        previewBox.obj1:SetText(L.THEME_PREVIEW_OBJ)

        previewBox.card1 = T.MakeCard(previewBox)
        previewBox.card2 = T.MakeCard(previewBox)

        previewBox.barBg = previewBox:CreateTexture(nil, "BACKGROUND", nil, 2)
        previewBox.barBg:SetHeight(3)
        previewBox.barFill = previewBox:CreateTexture(nil, "ARTWORK")
        previewBox.barFill:SetHeight(3)

        previewBox.chip2Bg = previewBox:CreateTexture(nil, "BACKGROUND", nil, 2)
        previewBox.chip2Bg:SetSize(22, 14)
        previewBox.chip2 = previewBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        previewBox.chip2:SetPoint("CENTER", previewBox.chip2Bg, "CENTER", 0, 0)
        previewBox.chip2:SetText("10")

        previewBox.q2 = previewBox:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        previewBox.q2:SetJustifyH("LEFT")
        previewBox.q2:SetWordWrap(false)
        previewBox.q2:SetText(L.THEME_PREVIEW_Q2)

        previewBox.doneText = previewBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        previewBox.doneText:SetJustifyH("LEFT")
        previewBox.doneText:SetWordWrap(false)
        previewBox.doneText:SetText(L.QT_COMPLETE)

        local function setPvFont(fs, path, size, flags, shadow)
            local fallback = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
            local ok = pcall(fs.SetFont, fs, path or fallback, size, flags or "")
            if not ok then pcall(fs.SetFont, fs, fallback, size, flags or "") end
            if shadow then
                fs:SetShadowOffset(1, -1)
                fs:SetShadowColor(0, 0, 0, 0.85)
            else
                fs:SetShadowOffset(0, 0)
            end
        end

        updatePreview = function()
            local pt = hoverThemeId and T.Resolve(hoverThemeId, true) or T.Resolve()
            local bd = pt.backdrop
            local hi = (bd and bd.headerInset) or 1
            local pad = (bd and bd.pad) or 8

            if hoverThemeId then
                pvCaption:SetText(L.THEME_PREVIEW_FMT:format(T.ThemeLabel(hoverThemeId)))
            else
                local curId = settings().theme or "auto"
                if curId ~= "auto" and not T.IsThemeAvailable(curId) then curId = "auto" end
                pvCaption:SetText(L.THEME_PREVIEW_FMT:format(T.ThemeLabel(curId)))
            end

            if previewBox.SetBackdrop then
                previewBox:SetBackdrop({
                    bgFile = bd.bgFile or "Interface\\Buttons\\WHITE8X8",
                    edgeFile = bd.edgeFile,
                    edgeSize = bd.edgeSize or 0,
                    insets = bd.insets,
                })
                -- As the tracker draws it: a theme may leave the tracker without a window (Blizzard).
                previewBox:SetBackdropColor(pt.bg[1], pt.bg[2], pt.bg[3], pt.trackerBgAlpha or pt.bg[4])
                if previewBox.SetBackdropBorderColor and bd.edgeFile then
                    previewBox:SetBackdropBorderColor(pt.border[1], pt.border[2], pt.border[3],
                        pt.trackerEdge == false and 0 or (pt.border[4] or 1))
                end
            end

            previewBox.band:ClearAllPoints()
            previewBox.band:SetPoint("TOPLEFT", hi, -hi)
            previewBox.band:SetPoint("TOPRIGHT", -hi, -hi)
            previewBox.band:SetHeight(20)
            previewBox.band:SetColorTexture(pt.band[1], pt.band[2], pt.band[3], pt.band[4])

            previewBox.headLine:ClearAllPoints()
            previewBox.headLine:SetPoint("TOPLEFT", previewBox.band, "BOTTOMLEFT")
            previewBox.headLine:SetPoint("TOPRIGHT", previewBox.band, "BOTTOMRIGHT")
            previewBox.headLine:SetColorTexture(pt.accent[1], pt.accent[2], pt.accent[3], pt.headerLineAlpha or 0.45)

            previewBox.title:ClearAllPoints()
            -- (in the middle, as the tracker's zone name)
            previewBox.title:SetPoint("LEFT", previewBox.band, "LEFT", pad + 20, 0)
            previewBox.title:SetPoint("RIGHT", previewBox.band, "RIGHT", -(pad + 20), 0)
            previewBox.title:SetTextColor(pt.title[1], pt.title[2], pt.title[3])
            previewBox:SetAlpha(pt.windowAlpha or 1)

            local topY = -(20 + hi + 5)
            previewBox.sec:ClearAllPoints()
            previewBox.sec:SetPoint("TOPLEFT", previewBox, "TOPLEFT", pad + 20, topY)
            previewBox.sec:SetPoint("TOPRIGHT", previewBox, "TOPRIGHT", -(pad + 20), topY)
            previewBox.sec:SetTextColor(pt.accent[1], pt.accent[2], pt.accent[3])

            previewBox.secRule:ClearAllPoints()
            previewBox.secRule:SetPoint("TOPLEFT", previewBox, "TOPLEFT", pad, topY - 12)
            previewBox.secRule:SetPoint("TOPRIGHT", previewBox, "TOPRIGHT", -pad, topY - 12)
            previewBox.secRule:SetColorTexture(pt.rule[1], pt.rule[2], pt.rule[3], pt.rule[4])

            local q1Y = topY - 17
            previewBox.chip1Bg:ClearAllPoints()
            previewBox.chip1Bg:SetPoint("TOPLEFT", previewBox, "TOPLEFT", pad, q1Y)
            previewBox.chip1Bg:SetColorTexture(1, 0.82, 0, 0.16)
            previewBox.chip1:SetTextColor(1, 0.82, 0)

            previewBox.q1:ClearAllPoints()
            previewBox.q1:SetPoint("LEFT", previewBox.chip1Bg, "RIGHT", 6, 0)
            previewBox.q1:SetPoint("RIGHT", previewBox, "RIGHT", -pad, 0)
            previewBox.q1:SetTextColor(pt.questTitle[1], pt.questTitle[2], pt.questTitle[3])

            previewBox.obj1:ClearAllPoints()
            previewBox.obj1:SetPoint("TOPLEFT", previewBox.q1, "BOTTOMLEFT", 0, -2)
            previewBox.obj1:SetPoint("RIGHT", previewBox, "RIGHT", -pad, 0)
            previewBox.obj1:SetText((pt.objDash and "- " or "") .. L.THEME_PREVIEW_OBJ)
            local oc = pt.objective or pt.text
            previewBox.obj1:SetTextColor(oc[1], oc[2], oc[3])

            previewBox.barBg:ClearAllPoints()
            previewBox.barBg:SetPoint("TOPLEFT", previewBox.obj1, "BOTTOMLEFT", 0, -2)
            previewBox.barBg:SetPoint("RIGHT", previewBox, "RIGHT", -pad, 0)
            local pb = pt.bar or {}
            local bh = math.max(2, math.min(7, pb.h or 3))
            previewBox.barBg:SetHeight(bh)
            previewBox.barFill:SetHeight(bh)

            local bw = math.max(20, pvW - 2 * pad - 28)
            previewBox.barFill:ClearAllPoints()
            previewBox.barFill:SetPoint("TOPLEFT", previewBox.barBg, "TOPLEFT")
            previewBox.barFill:SetWidth(math.floor(bw * 0.375))
            T.StyleBar(previewBox.barBg, previewBox.barFill, nil, pb, pt.accent, pt.barBg)

            local q2Y = q1Y - 37
            T.PaintCard(previewBox.card1, previewBox, pad - 3, -q1Y - 3, pvW - 2 * pad + 6, 36, pt.card, nil, { 1, 0.82, 0 })
            T.PaintCard(previewBox.card2, previewBox, pad - 3, -q2Y - 3, pvW - 2 * pad + 6, 33, pt.card, pt.done,
                { 0.25, 0.9, 0.4 })
            previewBox.chip2Bg:ClearAllPoints()
            previewBox.chip2Bg:SetPoint("TOPLEFT", previewBox, "TOPLEFT", pad, q2Y)
            previewBox.chip2Bg:SetColorTexture(0.25, 0.9, 0.4, 0.16)
            previewBox.chip2:SetTextColor(0.25, 0.9, 0.4)

            previewBox.q2:ClearAllPoints()
            previewBox.q2:SetPoint("LEFT", previewBox.chip2Bg, "RIGHT", 6, 0)
            previewBox.q2:SetPoint("RIGHT", previewBox, "RIGHT", -pad, 0)
            previewBox.q2:SetTextColor(pt.done[1], pt.done[2], pt.done[3])

            previewBox.doneText:ClearAllPoints()
            previewBox.doneText:SetPoint("TOPLEFT", previewBox.q2, "BOTTOMLEFT", 0, -2)
            previewBox.doneText:SetPoint("RIGHT", previewBox, "RIGHT", -pad, 0)
            previewBox.doneText:SetTextColor(pt.done[1], pt.done[2], pt.done[3])

            local f = pt.font or {}
            setPvFont(previewBox.title, f.path, 12, f.flags, f.shadow)
            setPvFont(previewBox.sec, f.path, 10, f.flags, f.shadow)
            setPvFont(previewBox.chip1, f.path, 10, f.flags, f.shadow)
            setPvFont(previewBox.q1, f.path, 11, f.flags, f.shadow)
            setPvFont(previewBox.obj1, f.path, 9, f.flags, f.shadow)
            setPvFont(previewBox.chip2, f.path, 10, f.flags, f.shadow)
            setPvFont(previewBox.q2, f.path, 11, f.flags, f.shadow)
            setPvFont(previewBox.doneText, f.path, 9, f.flags, f.shadow)
        end

        local pureCache = {}
        updaters[#updaters + 1] = function()
            local curId = settings().theme or "auto"
            if curId ~= "auto" and not T.IsThemeAvailable(curId) then
                curId = "auto"
            end
            activeLbl:SetText(T.ThemeLabel(curId))
            for _, card in ipairs(cards) do
                local avail = T.IsThemeAvailable(card.themeId)
                local pt = card.themeId == "auto" and T.Resolve("auto", true) or pureCache[card.themeId]
                if not pt then
                    pt = T.Resolve(card.themeId, true)
                    pureCache[card.themeId] = pt
                end
                applyCardLook(card, pt, avail and card.themeId == curId, avail)
            end
            updatePreview()
        end

        y = y - pvH - 10

        local labelX, ctrlX, ctrlW = 14, 150, 198

        local function addSelectorRow(caption, width, getItems, getId, getLabel, onPick)
            local lbl = pg:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            lbl:SetPoint("TOPLEFT", labelX, y - 4)
            lbl:SetText(caption)
            local btn = ns.MakeButton(pg, "", width or ctrlW)
            btn:SetPoint("TOPLEFT", ctrlX, y)
            btn:SetScript("OnClick", function(self)
                openMenu(self, getItems(), getId(), function(picked)
                    onPick(picked)
                    if onApply then onApply() end
                end)
            end)
            updaters[#updaters + 1] = function()
                btn:SetText(getLabel(getId()))
            end
            y = y - 26
            return btn
        end

        local function accentMenuItems()
            local out = {}
            local hasWWT = type(_G.WhoWonThatAPI) == "table"
            -- Monra Bag System's accent: offered with it installed (or still picked from before).
            local hasMBS = type(_G.MonraBagSystemAPI) == "table" or settings().themeAccentMode == "mbs"
            for _, entry in ipairs(T.ACCENT_OPTIONS) do
                if (entry.id ~= "wwt" or hasWWT) and (entry.id ~= "mbs" or hasMBS) then
                    out[#out + 1] = { id = entry.id, label = L[entry.labelKey] or entry.label or entry.id }
                end
            end
            return out
        end

        local accBtn = addSelectorRow(L.THEME_ACCENT, ctrlW - 28,
            accentMenuItems,
            function() return settings().themeAccentMode or "theme" end,
            function(id) return optionLabel(T.ACCENT_OPTIONS, id) end,
            function(id)
                local s = settings()
                s.themeAccentMode = id
                if id == "custom" and type(s.themeAccentColor) ~= "table" then
                    local cur = T.Resolve()
                    s.themeAccentColor = { cur.accent[1], cur.accent[2], cur.accent[3] }
                end
            end
        )
        local swatch = CreateFrame("Button", nil, pg)
        swatch:SetSize(22, 22)
        swatch:SetPoint("LEFT", accBtn, "RIGHT", 6, 0)
        swatch.brd = swatch:CreateTexture(nil, "BACKGROUND")
        swatch.brd:SetAllPoints()
        swatch.brd:SetColorTexture(0.35, 0.35, 0.40, 0.9)
        swatch.tex = swatch:CreateTexture(nil, "ARTWORK")
        swatch.tex:SetPoint("TOPLEFT", 2, -2)
        swatch.tex:SetPoint("BOTTOMRIGHT", -2, 2)
        swatch:SetScript("OnEnter", function(self)
            self.brd:SetColorTexture(1, 0.82, 0, 1)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(L.THEME_ACCENT_CUSTOM or "Custom color", 1, 1, 1)
            GameTooltip:Show()
        end)
        swatch:SetScript("OnLeave", function(self)
            self.brd:SetColorTexture(0.35, 0.35, 0.40, 0.9)
            ns.HideTooltip()
        end)
        swatch:SetScript("OnClick", function()
            local s = settings()
            local prevMode = s.themeAccentMode
            local prevCol = s.themeAccentColor and { s.themeAccentColor[1], s.themeAccentColor[2], s.themeAccentColor[3] } or nil
            local resolved = T.Resolve()
            local cur = s.themeAccentColor or resolved.accent
            local r0, g0, b0 = cur[1] or 1, cur[2] or 0.82, cur[3] or 0
            s.themeAccentMode = "custom"
            s.themeAccentColor = { r0, g0, b0 }
            if onApply then onApply() end
            openColorPicker(r0, g0, b0,
                function(nr, ng, nb)
                    s.themeAccentMode = "custom"
                    s.themeAccentColor = { nr, ng, nb }
                    if onApply then onApply() end
                end,
                function()
                    s.themeAccentMode = prevMode
                    s.themeAccentColor = prevCol
                    if onApply then onApply() end
                end
            )
        end)
        updaters[#updaters + 1] = function()
            local cur = T.Resolve()
            swatch.tex:SetColorTexture(cur.accent[1], cur.accent[2], cur.accent[3], 1)
        end

        -- "-" / "+" / "Auto" stepper for an opacity setting (nil = theme default).
        local function addAlphaRow(fmt, key, getBase, minA, defaultText)
            local lbl = pg:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            lbl:SetPoint("TOPLEFT", labelX, y - 4)
            local auto = ns.MakeButton(pg, "Auto", 56)
            auto:SetPoint("TOPLEFT", ctrlX + ctrlW - 56, y)
            auto:SetScript("OnClick", function()
                settings()[key] = nil
                if onApply then onApply() end
            end)
            local plus = ns.MakeButton(pg, "+", 28)
            plus:SetPoint("RIGHT", auto, "LEFT", -4, 0)
            local minus = ns.MakeButton(pg, "-", 28)
            minus:SetPoint("RIGHT", plus, "LEFT", -4, 0)
            local function step(delta)
                local s = settings()
                local base = type(s[key]) == "number" and s[key] or getBase()
                s[key] = math.max(minA, math.min(1, math.floor((base + delta) * 20 + 0.5) / 20))
                if onApply then onApply() end
            end
            minus:SetScript("OnClick", function() step(-0.10) end)
            plus:SetScript("OnClick", function() step(0.10) end)
            updaters[#updaters + 1] = function()
                local a = settings()[key]
                local curA = type(a) == "number" and a or getBase()
                local txt = type(a) == "number" and ("%d%%"):format(math.floor(a * 100 + 0.5)) or defaultText
                lbl:SetText(fmt:format(txt))
                auto:SetEnabled(type(a) == "number")
                minus:SetEnabled(curA > minA + 0.001)
                plus:SetEnabled(curA < 0.999)
            end
            y = y - 26
        end

        local function pureTheme()
            return T.Resolve(nil, true)
        end
        addAlphaRow(L.THEME_WINDOW_ALPHA, "themeWindowAlpha", function() return 1 end, 0.1, "100%")
        addAlphaRow(L.THEME_BG_ALPHA, "themeBgAlpha",
            function() return pureTheme().bg[4] or 0.84 end, 0, L.THEME_DEFAULT)
        addAlphaRow(L.THEME_BAND_ALPHA, "themeBandAlpha",
            function() return T.Resolve().band[4] or 0.9 end, 0, L.THEME_DEFAULT)

        local hoverCheck = ns.MakeCheck(pg, labelX - 4, y, L.THEME_HOVER_FULL, function(self)
            settings().themeHoverFull = self:GetChecked() and true or false
            if onApply then onApply() end
        end)
        updaters[#updaters + 1] = function()
            local s = settings()
            local canHover = type(s.themeWindowAlpha) == "number" and s.themeWindowAlpha < 1
            hoverCheck:SetChecked(s.themeHoverFull ~= false)
            hoverCheck:SetEnabled(canHover)
            if hoverCheck.label then hoverCheck.label:SetAlpha(canHover and 1 or 0.45) end
        end
        y = y - 28

        addSelectorRow(L.THEME_BORDER, ctrlW,
            function() return menuItems(T.BORDER_OPTIONS) end,
            function() return settings().themeBorder or "theme" end,
            function(id) return optionLabel(T.BORDER_OPTIONS, id) end,
            function(id) settings().themeBorder = id end
        )

        addSelectorRow(L.THEME_FONT, ctrlW,
            function() return T.FontChoices() end,
            function() return settings().themeFont or "theme" end,
            function(id) return T.FontLabel(id) end,
            function(id) settings().themeFont = id end
        )

        addSelectorRow(L.THEME_OUTLINE, ctrlW,
            function() return menuItems(T.OUTLINE_OPTIONS) end,
            function() return settings().themeOutline or "theme" end,
            function(id) return optionLabel(T.OUTLINE_OPTIONS, id) end,
            function(id) settings().themeOutline = id end
        )

        local resetApp = ns.MakeButton(pg, L.THEME_RESET, 170)
        resetApp:SetPoint("TOPLEFT", 12, y - 2)
        resetApp:SetScript("OnClick", function()
            T.ResetOverrides()
        end)
        y = y - 30

        pg.refreshTheme = function()
            for _, fn in ipairs(updaters) do fn() end
        end
        pg.refreshTheme()
        return y
    end
end
