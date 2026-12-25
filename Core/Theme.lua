-- Quest Tracker Pro: theme engine - auto-detects the player's active UI (EllesmereUI, ElvUI,
-- Tukui, NDui, or our own Minimal look) and allows per-character overrides in options.
local _, ns = ...
local L = ns.L

local T = {}
ns.Theme = T

-- Ordered list of selectable themes in the options dropdown.
T.LIST = {
    { id = "auto",     labelKey = "THEME_AUTO" },
    { id = "minimal",  labelKey = "THEME_MINIMAL" },
}

-- Built-in looks that need no UI addon.
local BUILTIN = { auto = true, minimal = true }
-- Retired looks: a character that had one gets Minimal.
local RETIRED = { midnight = true, dark = true, slate = true, obsidian = true }

-- The player's own look (Core/Looks.lua), or nil.
local function ownLook(id)
    return ns.Looks and ns.Looks.Get(id)
end

-- Looks picked from a list only (Core/MonraLooks.lua: one per shared theme), with their names.
T.SHARED = {}

function T.RegisterShared(id, label, build)
    if T.PRESETS[id] then return end
    BUILTIN[id] = true
    T.PRESETS[id] = build
    T.SHARED[#T.SHARED + 1] = { id = id, label = label, shared = true }
end

-- Every theme there is now: the built-in ones, then the player's own.
function T.List()
    local out = {}
    for _, entry in ipairs(T.LIST) do out[#out + 1] = entry end
    for _, entry in ipairs(T.SHARED) do out[#out + 1] = entry end
    for _, look in ipairs(ns.Looks and ns.Looks.List() or {}) do
        out[#out + 1] = { id = look.id, label = look.name, own = true }
    end
    return out
end

-- Looks defined in other files (Core/ThemeLooks.lua): id -> function(kit) returning the theme table.
T.PRESETS = {}

-- Adds a built-in look: listed in the options after the ones above, built by build(T.PresetKit).
function T.RegisterLook(id, labelKey, build)
    if type(id) ~= "string" or type(build) ~= "function" or T.PRESETS[id] then return end
    BUILTIN[id] = true
    T.PRESETS[id] = build
    T.LIST[#T.LIST + 1] = { id = id, labelKey = labelKey }
end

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
    blizzard  = "Blizzard",
    minimal   = "Minimal",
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
    -- No UI addon: the player's interface is the game's own, so Auto looks like the game's tracker.
    if T.PRESETS and T.PRESETS.classic then return "classic", UI_NAMES.blizzard end
    return "minimal", UI_NAMES.minimal
end

function T.IsThemeAvailable(id)
    if BUILTIN[id] or ownLook(id) then return true end
    if id == "ellesmere" then return type(_G.EllesmereUI) == "table" end
    if id == "elvui" then return type(_G.ElvUI) == "table" and type(_G.ElvUI[1]) == "table" end
    if id == "tukui" then return type(_G.Tukui) == "table" and type(_G.Tukui[1]) == "table" end
    if id == "ndui" then return type(_G.NDui) == "table" and type(_G.NDui[1]) == "table" end
    return false
end

function T.EffectiveId()
    local s = settings()
    local pick = s.theme
    if pick and RETIRED[pick] then
        pick = "minimal"
        s.theme = pick
    end
    if not pick or pick == "auto" or not T.IsThemeAvailable(pick) then
        local id = T.DetectUI()
        return id
    end
    return pick
end

function T.ThemeLabel(id)
    -- Auto is just "Auto": it takes the look of the UI addon it finds, without naming it.
    if id == "auto" then return L.THEME_AUTO end
    local own = ownLook(id)
    if own then return own.name end
    for _, entry in ipairs(T.LIST) do
        if entry.id == id then return L[entry.labelKey] or id end
    end
    for _, entry in ipairs(T.SHARED) do
        if entry.id == id then return entry.label end
    end
    return id
end

function T.OnChange(fn)
    if type(fn) == "function" then
        listeners[#listeners + 1] = fn
    end
end

local menu, dismiss, activeAnchor, menuSkinnedBy

-- The upgrade arrow: a round badge (tinted disc and ring, a glow under the mouse), in the title bar and on the
-- level-up card. badge.paint(hot, colour).
function ns.ArrowBadge(parent, size)
    local media = "Interface\\AddOns\\QuestTrackerPro\\Media\\"
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(size, size)
    local function layer(level, file, edge)
        local t = b:CreateTexture(nil, level)
        t:SetTexture(media .. file)
        t:SetSize(edge, edge)
        t:SetPoint("CENTER")
        return t
    end
    b.glow = layer("BACKGROUND", "Glow", size * 2)
    b.glow:SetBlendMode("ADD")
    b.disc = layer("BORDER", "Dot", size * 1.2) -- (the disc fills about 80% of its box)
    b.ring = layer("ARTWORK", "Ring", size)
    b.icon = layer("OVERLAY", "UpArrow", size * 0.58)
    function b.paint(hot, c)
        local k = hot and 0.6 or 0.34
        b.glow:SetVertexColor(c[1], c[2], c[3], hot and 0.75 or 0.3)
        b.disc:SetVertexColor(c[1] * k, c[2] * k, c[3] * k, 1)
        b.ring:SetVertexColor(c[1], c[2], c[3], 1)
        b.icon:SetVertexColor(1, 1, 1, 1)
    end
    b:SetScript("OnMouseDown", function(self) self.icon:SetPoint("CENTER", 1, -1) end)
    b:SetScript("OnMouseUp", function(self) self.icon:SetPoint("CENTER", 0, 0) end)
    return b
end

function T.NotifyChange()
    if notifying then return end
    notifying = true
    pcall(T.ApplyRegisteredDialogs)
    if menu and menu.sf and menu.sf.ScrollBar and menuSkinnedBy ~= T.EffectiveId() then
        T.SkinScrollBar(menu.sf.ScrollBar)
        menuSkinnedBy = T.EffectiveId()
    end
    for _, fn in ipairs(listeners) do
        local ok, err = pcall(fn)
        if not ok and geterrorhandler then geterrorhandler()(err) end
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

local lsmHooked
function T.HookExternalEvents()
    -- Media other addons register after us: drawn again once it arrives.
    local media = not lsmHooked and lsm()
    if media and type(media.RegisterCallback) == "function" then
        lsmHooked = true
        local pending
        pcall(media.RegisterCallback, "QuestTrackerPro", "LibSharedMedia_Registered", function()
            if pending or not ownLook(settings().theme) or not (C_Timer and C_Timer.After) then return end
            pending = true
            C_Timer.After(1, function()
                pending = false
                T.NotifyChange()
            end)
        end)
    end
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
        -- Metrics of the tracker, in px. Every theme owns its copy and may change any of them.
        layout = {
            pad = 4, headerH = 22, lineGap = 1, objIndent = 12, cardIn = 4,
            cardTop = 4, cardBottom = 3, questGap = 5, sectionGap = 4, headGap = 1,
            textDelta = -2, titleDelta = 0, headDelta = 1, -- font sizes relative to the player's size setting
        },
    }
end

local STAR = "Interface\\AddOns\\QuestTrackerPro\\Media\\Star"

-- A theme defines shape as well as colour; each theme is self-contained and shares nothing with another. Besides
-- the palette it may set (all optional; nil keeps the default look):
--   layout  { pad, headerH, lineGap, objIndent, cardIn, cardTop, cardBottom, questGap, sectionGap (above a section),
--             headGap (under its label), text/title/headDelta }
--   card    { bg, border, fadeTo, stripe, sheen, rule, round }  the block behind one quest
--   bar     { style, h, fill, edge, spark, round }       progress bars (spark = texture at the fill's end)
--   section { style = "flush"|nil, icon, iconSize, count = "brackets"|"right", upper, color = "dim"|nil,
--             font = "text"|"head"|nil (title font), rule = false, align = "center"|nil }  section headers
--   header  { align = "left"|"center", icon, iconSize }  the tracker's title bar
--   bullet  { tex, size, rotate, color }                 the mark in front of an open objective
--   doneStrike, backdrop, headerArt, objNub, checkAtlas, objDash, levelInTitle, trackerBgAlpha, trackerEdge, font
-- The colour of the character's class, lifted toward white until it reads on a dark panel: shaman blue or
-- warlock purple stay recognisable but legible.
local function classAccent()
    local cc = playerClassColor()
    local r, g, b = cc[1], cc[2], cc[3]
    for _ = 1, 6 do
        if 0.2126 * r + 0.7152 * g + 0.0722 * b >= 0.42 then break end
        r, g, b = r + (1 - r) * 0.2, g + (1 - g) * 0.2, b + (1 - b) * 0.2
    end
    return r, g, b
end

-- What a look in another file builds on (Core/ThemeLooks.lua).
T.PresetKit = { base = baseTheme, classColor = playerClassColor, star = STAR }

-- The tracker as a UI suite leaves the game's own one once skinned: a list without boxes, section names on a line,
-- "- " objectives and bars in the suite's own texture with a dark pixel edge.
local function skinnedList(t, barTex)
    t.card = { bg = { 0, 0, 0, 0 }, border = { 0, 0, 0, 0 }, noTint = true, sheen = false, stripe = false }
    t.section = { style = "flush", font = "head", count = "brackets" }
    t.header = { align = "left" }
    t.objDash = true
    t.levelInTitle = true
    t.bar = { style = "flat", h = 5, edge = { 0, 0, 0, 0.9 }, tex = type(barTex) == "string" and barTex or nil }
    local lay = t.layout
    lay.pad, lay.headerH, lay.lineGap, lay.objIndent = 6, 24, 2, 12
    lay.cardIn, lay.cardTop, lay.cardBottom, lay.questGap, lay.sectionGap, lay.headGap = 0, 2, 2, 6, 8, 3
end

local function buildPreset(id)
    local extra = T.PRESETS[id]
    if extra then return extra(T.PresetKit) end
    local own = ownLook(id)
    if own then return ns.Looks.Build(own.v, T.PresetKit) end
    if id == "minimal" then
        -- Clean and light, for the explorer: the class colour on dark, stars beside the objectives, finished ones
        -- crossed out, slim rounded bars, the zone centred. Colours keep their meaning (green done, orange warning,
        -- blue info); the class colour is only the accent.
        local a1, a2, a3 = classAccent()
        local t = baseTheme(
            { 0.03, 0.03, 0.035, 0.40 },
            { 0.04, 0.04, 0.045, 0.45 },
            { 0, 0, 0, 0 },
            { a1, a2, a3, 1.00 },
            { a1, a2, a3 },
            { 0.97, 0.94, 0.84 }
        )
        t.text = { 0.92, 0.91, 0.86 }
        t.objective = { 0.97, 0.96, 0.92 }
        t.dim = { 0.80, 0.78, 0.72 }
        t.done = { 0.58, 0.84, 0.45 }
        t.warn = { 1.00, 0.67, 0.35 }
        t.info = { 0.50, 0.80, 1.00 }
        t.shop = { 0.98, 0.74, 0.28 }
        t.purple = { 0.86, 0.75, 1.00 }
        t.hover = { a1, a2, a3, 0.09 }
        t.barBg = { a1, a2, a3, 0.16 }
        t.rule = { a1, a2, a3, 0.40 }
        t.itemBorder = { 0, 0, 0, 1 }
        t.headerLineAlpha = 0.70
        t.backdrop = {
            bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = nil,
            edgeSize = 0,
            insets = { left = 0, right = 0, top = 0, bottom = 0 },
            pad = 3,
            headerInset = 0,
        }
        -- Structure: a list, not boxes. One see-through dark panel behind the whole list, no fill behind a quest, a
        -- hairline in the accent fading out under each one (green when it is finished), upper-case section labels on
        -- a rule (centred, like the zone and its quest count in the title bar), quest text flush left.
        -- Grid 2/4/6/8: 6 above and under a quest, 10 before a section, 4 under its label.
        -- Type: zone 15, quest title 14, objectives 12, section label 12 upper case (at the default size 13).
        t.card = { bg = { 0, 0, 0, 0 }, border = { a1, a2, a3, 0.42 }, rule = true, sheen = false, stripe = false }
        t.section = { style = "flush", count = "brackets", upper = true, font = "text", align = "center" }
        t.header = { align = "center" }
        t.bullet = { tex = STAR, size = 9, color = { a1, a2, a3 } }
        t.doneStrike = true
        t.bar = { style = "flat", h = 4, round = true }
        t.layout.lineGap, t.layout.questGap, t.layout.cardTop, t.layout.cardBottom = 2, 0, 6, 6
        t.layout.cardIn, t.layout.sectionGap, t.layout.headGap = 0, 10, 2
        t.layout.objIndent, t.layout.headerH, t.layout.textDelta = 12, 24, -1
        t.layout.titleDelta, t.layout.headDelta = 1, 2
        t.font = { path = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", flags = "", shadow = true }
        return t
    end

    if id == "ellesmere" then
        local bg = { 0.035, 0.035, 0.035, 0.86 }
        local border = { 0.20, 0.20, 0.20, 1 }
        local fontPath = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
        local fontFlag = "OUTLINE"
        local fontShadow = false

        local eui = _G.EllesmereUI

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

        -- Auto wears what the player's own tracker settings say, read here each time (their defaults when the
        -- module has saved none). The stock styles of EllesmereUI keep the game's tracker: so do we.
        local eqt = type(_G._EQT_DB) == "table" and type(_G._EQT_DB.profile) == "table"
            and _G._EQT_DB.profile.questTracker
        eqt = type(eqt) == "table" and eqt or {}
        if (eqt.useClassicStyle or eqt.useBlizzardStyle) and T.PRESETS.classic then return buildPreset("classic") end

        local function rgb(r, g, b, dr, dg, db)
            return { type(r) == "number" and r or dr, type(g) == "number" and g or dg, type(b) == "number" and b or db }
        end
        local function num(v, d) return type(v) == "number" and v or d end
        local accent = type(eui) == "table" and type(eui.ELLESMERE_GREEN) == "table" and eui.ELLESMERE_GREEN
        accent = accent and rgb(accent.r, accent.g, accent.b, 0.047, 0.824, 0.624) or { 0.047, 0.824, 0.624 }
        -- Header and line colour: class colour, a colour of the player's own, or (unset) the accent.
        local function pick(useClass, useAccent, r, g, b)
            if useClass then
                local c = playerClassColor()
                return { c[1], c[2], c[3] }
            end
            if useAccent ~= false then return { accent[1], accent[2], accent[3] } end
            return rgb(r, g, b, 1, 1, 1)
        end
        local head = pick(eqt.headerShowClassColor, eqt.headerUseAccent, eqt.headerR, eqt.headerG, eqt.headerB)
        local line = pick(eqt.lineShowClassColor, eqt.lineUseAccent, eqt.lineR, eqt.lineG, eqt.lineB)
        local lineAlpha = math.max(0, math.min(1, num(eqt.lineAlpha, 100) / 100))
        if type(eqt.bgR) == "number" then bg = { eqt.bgR, num(eqt.bgG, eqt.bgR), num(eqt.bgB, eqt.bgR), bg[4] } end
        local alpha = math.max(0, math.min(1, num(eqt.bgAlpha, 0.75)))
        local titles = rgb(eqt.titleR, eqt.titleG, eqt.titleB, 1.000, 0.910, 0.471)

        local t = baseTheme({ bg[1], bg[2], bg[3], alpha }, { 0, 0, 0, 0 }, border,
            { head[1], head[2], head[3], 1 }, head, titles)
        t.text = { 0.90, 0.90, 0.90 }
        t.objective = { 0.80, 0.80, 0.80 }
        t.dim = { 0.60, 0.60, 0.60 }
        t.done = rgb(eqt.completedR, eqt.completedG, eqt.completedB, 0.251, 1.000, 0.349)
        t.hover = { 1, 1, 1, 0.07 }
        t.barBg = { 0.15, 0.15, 0.15, 0.80 }
        t.rule = { line[1], line[2], line[3], lineAlpha * 0.6 }
        t.itemBorder = { 0, 0, 0, 1 }
        t.headerLineAlpha = eqt.showTopLine == false and 0 or lineAlpha
        t.lineColor = line
        -- Their tracker draws no boxes: a list on one panel.
        t.card = { bg = { 0, 0, 0, 0 }, border = { 0, 0, 0, 0 }, noTint = true, sheen = false, stripe = false }
        t.objDash = true
        t.levelInTitle = true
        t.section = { style = "flush", font = "head", count = "brackets" }
        t.header = { align = "left", lineTop = eqt.topLinePos ~= "below" }
        t.bar = { style = "flat", h = 5, edge = { 0, 0, 0, 0.9 } }
        local lay = t.layout
        lay.pad, lay.headerH, lay.lineGap, lay.objIndent = 8, 24, 2, 12
        lay.cardIn, lay.cardTop, lay.cardBottom, lay.questGap, lay.sectionGap, lay.headGap = 0, 2, 2, 6, 8, 3
        -- Their font sizes, moved along by the tracker's own size setting (13 = as theirs).
        lay.titleDelta = num(eqt.titleFontSize, 12) - 13
        lay.textDelta = num(eqt.objectiveFontSize, 10) - 13
        lay.headDelta = num(eqt.headerFontSize, 13) - 13
        t.font = { path = fontPath, flags = fontFlag, shadow = fontShadow }
        -- Dialogs and notifications keep EllesmereUI's pixel edge; the tracker itself has none.
        t.backdrop = {
            bgFile = "Interface\\Buttons\\WHITE8X8",
            edgeFile = "Interface\\Buttons\\WHITE8X8",
            edgeSize = 1,
            insets = { left = 0, right = 0, top = 0, bottom = 0 },
            pad = 8,
            headerInset = 0,
        }
        t.trackerEdge = false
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
        skinnedList(t, type(E) == "table" and type(E.media) == "table" and E.media.normTex)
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
        local tuk = type(_G.Tukui) == "table" and _G.Tukui[2]
        skinnedList(t, type(tuk) == "table" and type(tuk.Medias) == "table" and tuk.Medias.Normal)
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
        local db = type(_G.NDui) == "table" and _G.NDui[4]
        skinnedList(t, type(db) == "table" and db.normTex)
        return t
    end

    -- Fallback to our own default look
    return buildPreset("minimal")
end

---------------------------------------------------------------------------
-- Textures a look may pick: the game's own, plus LibSharedMedia's. A look keeps the choice's id ("rock",
-- "lsm:Name"), never a file path.
---------------------------------------------------------------------------

T.MEDIA = {
    statusbar = {
        { id = "game", label = "Status bar", path = "Interface\\TargetingFrame\\UI-StatusBar" },
        { id = "raid", label = "Raid bar", path = "Interface\\RaidFrame\\Raid-Bar-Hp-Fill" },
        { id = "skills", label = "Skill bar", path = "Interface\\PaperDollInfoFrame\\UI-Character-Skills-Bar" },
    },
    background = {
        { id = "rock", label = "Rock", path = "Interface\\FrameGeneral\\UI-Background-Rock" },
        { id = "marble", label = "Marble", path = "Interface\\FrameGeneral\\UI-Background-Marble" },
        { id = "parchment", label = "Parchment",
            path = "Interface\\AchievementFrame\\UI-Achievement-Parchment-Horizontal" },
        { id = "dialog", label = "Dialog", path = "Interface\\DialogFrame\\UI-DialogBox-Background" },
        { id = "tooltip", label = "Tooltip", path = "Interface\\Tooltips\\UI-Tooltip-Background" },
    },
    border = {
        { id = "tooltip", label = "Tooltip", path = "Interface\\Tooltips\\UI-Tooltip-Border", size = 12 },
        { id = "dialog", label = "Dialog", path = "Interface\\DialogFrame\\UI-DialogBox-Border", size = 16 },
        { id = "gold", label = "Gold dialog", path = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border", size = 16 },
    },
}

local function lsmFetch(kind, name)
    local lib = lsm()
    if lib and type(lib.Fetch) == "function" then
        -- (true: nothing back for a name this player does not have, instead of the library's default)
        local ok, path = pcall(lib.Fetch, lib, kind, name, true)
        if ok and type(path) == "string" and path ~= "" then return path end
    end
    return nil
end

function T.MediaChoices(kind)
    local list = { { id = "none", label = L.THEME_BORDER_NONE } }
    for _, m in ipairs(T.MEDIA[kind] or {}) do list[#list + 1] = { id = m.id, label = m.label, path = m.path } end
    local lib = lsm()
    if lib and type(lib.List) == "function" then
        local ok, names = pcall(lib.List, lib, kind)
        if ok and type(names) == "table" then
            for _, name in ipairs(names) do
                if type(name) == "string" and name ~= "" and name ~= "None" then
                    local path = lsmFetch(kind, name)
                    if path then list[#list + 1] = { id = "lsm:" .. name, label = name, path = path } end
                end
            end
        end
    end
    return list
end

-- The file (and edge size) of a choice; nil for "none" or media this player does not have.
function T.MediaPath(kind, id)
    for _, m in ipairs(T.MEDIA[kind] or {}) do
        if m.id == id then return m.path, m.size end
    end
    local name = type(id) == "string" and id:match("^lsm:(.+)$")
    if name then return lsmFetch(kind, name), kind == "border" and 12 or nil end
    return nil
end

function T.MediaId(kind, path)
    if type(path) ~= "string" then return nil end
    for _, m in ipairs(T.MediaChoices(kind)) do
        if m.path == path then return m.id end
    end
    return nil
end

function T.MediaLabel(kind, id)
    for _, m in ipairs(T.MEDIA[kind] or {}) do
        if m.id == id then return m.label end
    end
    if id == "none" then return L.THEME_BORDER_NONE end
    return (type(id) == "string" and id:match("^lsm:(.+)$")) or tostring(id)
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

-- The file of a font choice ("blizzard", "lsm:Name"), or nil when this player has no such font.
T.FontPath = resolveFontOverride

-- The font choice that gives this file, or nil.
function T.FontId(path)
    if type(path) ~= "string" then return nil end
    for _, f in ipairs(T.FontChoices()) do
        if f.path == path then return f.id end
    end
    return nil
end

---------------------------------------------------------------------------
-- Resolve + Apply Overrides to Tracker Palette C
---------------------------------------------------------------------------

function T.CardLabel(id)
    if id == "auto" then return L.THEME_CARD_AUTO end
    if id == "minimal" then return L.THEME_CARD_MINIMAL end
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
        id = RETIRED[overrideId] and "minimal" or overrideId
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

    -- Whole window opacity (text included) and full opacity on mouse-over
    t.windowAlpha = type(s.themeWindowAlpha) == "number" and math.max(0.1, clamp01(s.themeWindowAlpha, 1)) or 1
    t.hoverFull = s.themeHoverFull ~= false

    -- A player's own look says the rest itself: the adjustments below are for the built-in ones.
    if ownLook(id) then return t end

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
    C.section = t.section
    C.header = t.header
    C.bullet = t.bullet
    C.doneStrike = t.doneStrike and true or false
    C.doneMark, C.doneText, C.hideDone = t.doneMark, t.doneText, t.hideDone and true or false
    C.lay = t.layout
    C.countRight = t.countRight and true or false
    C.chipBox = t.chipBox and true or false
    C.sectionArt = t.sectionArt
    C.fonts = t.fonts
    C.headerMin = t.headerMin
    C.bandTex, C.band2 = t.bandTex, t.band2
    C.noLevel, C.noAbandon = t.noLevel and true or false, t.noAbandon and true or false
    C.noHeadCount, C.noQuestZone = t.noHeadCount and true or false, t.noQuestZone and true or false
    C.noTurnIn = t.noTurnIn and true or false
    C.fxSmooth, C.fxFlash, C.fxPulse = t.fxSmooth and true or false, t.fxFlash and true or false, t.fxPulse and true or false
    C.combatAlpha = t.combatAlpha
    C.lineColor = t.lineColor
    C.sectionPlate = t.sectionPlate
    C.sectionBrush = t.sectionBrush
    C.headShape, C.plateShape, C.chipShape = t.headShape, t.plateShape, t.chipShape
    C.ruleStyle, C.ruleH, C.itemShape = t.ruleStyle, t.ruleH, t.itemShape
    C.loc = t.loc
    C.nativeHead = t.nativeHead and true or false
    C.poi = t.poi and true or false
    C.plainLevel = t.plainLevel and true or false
    C.abandonHover = t.abandonHover and true or false
    C.cardAll = t.cardAll and true or false
    -- Bumped on every apply: pooled lines repaint their theme-dependent parts once when it changes.
    C.lookGen = (C.lookGen or 0) + 1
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

-- A texture in a colour, with an optional image file and an optional second colour towards the right.
function T.Paint(tex, file, color, color2)
    local r, g, b, a = color[1], color[2], color[3], color[4] or 1
    tex:SetVertexColor(1, 1, 1, 1)
    if not (file or color2) then
        tex:SetColorTexture(r, g, b, a)
        return
    end
    if file then tex:SetTexture(file) else tex:SetColorTexture(1, 1, 1, 1) end
    if color2 and T.Gradient(tex, "HORIZONTAL", r, g, b, a, color2[1], color2[2], color2[3], color2[4] or 1) then return end
    tex:SetVertexColor(r, g, b, a)
end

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
    if bar.grad and style ~= "segments" then
        if bar.tex then fill:SetTexture(bar.tex) else fill:SetColorTexture(1, 1, 1, 1) end
        local g = bar.grad
        if not gradient(fill, "HORIZONTAL", fc[1], fc[2], fc[3], 1, g[1], g[2], g[3], 1) then
            fill:SetVertexColor(fc[1], fc[2], fc[3], 1)
        end
    elseif bar.tex then
        fill:SetTexture(bar.tex)
        fill:SetVertexColor(fc[1], fc[2], fc[3], 1)
    elseif style == "status" or style == "stat" then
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
local ROUND = "Interface\\AddOns\\QuestTrackerPro\\Media\\Round"
local ROUND_EDGE = 12 / 32 -- the corner's share of Media\Round.tga
local ROUND_COLS = { { 0, ROUND_EDGE }, { ROUND_EDGE, 1 - ROUND_EDGE }, { 1 - ROUND_EDGE, 1 } }

-- The rounded fill of a card (card.round = corner radius in px): nine pieces of one texture, tinted.
local function paintRound(c, parent, w, h, r, color, alpha)
    if not c.nine then
        c.nine = {}
        for i = 1, 9 do
            c.nine[i] = parent:CreateTexture(nil, "BACKGROUND", nil, -6)
            c.nine[i]:SetTexture(ROUND)
        end
    end
    r = math.max(1, math.min(r, math.floor(math.min(w, h) / 2)))
    local N, cols = c.nine, ROUND_COLS
    local k = 0
    for row = 1, 3 do
        for col = 1, 3 do
            k = k + 1
            local p = N[k]
            p:ClearAllPoints()
            local x0 = col == 1 and 0 or (col == 2 and r or w - r)
            local x1 = col == 1 and r or (col == 2 and w - r or w)
            local y0 = row == 1 and 0 or (row == 2 and r or h - r)
            local y1 = row == 1 and r or (row == 2 and h - r or h)
            p:SetPoint("TOPLEFT", c.bg, "TOPLEFT", x0, -y0)
            p:SetPoint("BOTTOMRIGHT", c.bg, "TOPLEFT", x1, -y1)
            p:SetTexCoord(cols[col][1], cols[col][2], cols[row][1], cols[row][2])
            p:SetVertexColor(color[1], color[2], color[3], 1)
            p:SetAlpha(alpha)
            p:Show()
        end
    end
end

function T.PaintCard(c, parent, left, top, w, h, card, tint, stripe)
    card = card or { bg = { 0, 0, 0, 0.4 } }
    -- card.noTint: a quest ready to turn in looks like any other (its green title says it).
    if card.noTint then tint = nil end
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
    -- (a pooled card may have had another look's texture or gradient: always set)
    if card.tex or card.grad then
        T.Paint(c.bg, card.tex, bg, card.grad)
    elseif not fadeTo and c.bg.SetVertexColor then
        c.bg:SetVertexColor(1, 1, 1, 1)
    end
    c.bg:Show()
    if c.nine then for i = 1, 9 do c.nine[i]:Hide() end end
    if c.art then c.art:Hide() end
    if c.shape then ns.Shapes.Hide(c.shape) end
    if card.shape and ns.Shapes then
        -- The player's own shape: fill, outline and the level stripe on its straight left side.
        local o = card.shape
        c.shape = c.shape or { n = 0 }
        local fill = bg
        if tint then
            local m = c.mix or {}
            c.mix = m
            for i = 1, 3 do m[i] = bg[i] * 0.88 + tint[i] * 0.12 end
            m[4] = bg[4]
            fill = m
        end
        local edge = card.border
        if tint then edge = { tint[1], tint[2], tint[3], 0.6 } end
        ns.Shapes.Paint(c.shape, parent, left, top, w, h, { shape = o.shape, corners = o.corners, size = o.size,
            edgeW = o.edgeW, fill = fill, grad = card.grad, edge = o.edgeW > 0 and edge or nil })
        c.bg:Hide()
        c.sheen:Hide()
        for i = 1, 4 do c.edges[i]:Hide() end
        c.stripe:ClearAllPoints()
        if stripe and card.stripe ~= false then
            local inset = o.shape ~= "square" and math.min(o.size, math.floor(h / 2) - 1) or 0
            local shaped = ns.Shapes.CORNERS[o.corners] or ns.Shapes.CORNERS.all
            c.stripe:SetPoint("TOPLEFT", c.bg, "TOPLEFT", o.edgeW, -math.max(shaped[1] and inset or 0, o.edgeW))
            c.stripe:SetPoint("BOTTOMLEFT", c.bg, "BOTTOMLEFT", o.edgeW,
                math.max(shaped[3] and inset or 0, o.edgeW))
            c.stripe:SetWidth(2)
            c.stripe:SetColorTexture(stripe[1], stripe[2], stripe[3], 0.9)
            c.stripe:Show()
        else
            c.stripe:Hide()
        end
        return
    end
    if card.edgeFile then
        -- The game's framed art (card.edgeFile, e.g. the tooltip edge): one backdrop frame per pooled card, made once,
        -- just above the content's own textures and below its lines. A quest ready to turn in tints the edge.
        if not c.art then
            c.art = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
            c.art:EnableMouse(false)
        end
        local a = c.art
        if a.SetBackdrop then
            local key = card.edgeFile .. (card.tex or "")
            if a.qtpEdge ~= key then
                local ins = card.edgeInset or 3
                a:SetBackdrop({ bgFile = card.tex or "Interface\\Buttons\\WHITE8X8", edgeFile = card.edgeFile,
                    edgeSize = card.edgeSize or 12, insets = { left = ins, right = ins, top = ins, bottom = ins } })
                a.qtpEdge = key
            end
            a:SetFrameLevel(parent:GetFrameLevel())
            a:ClearAllPoints()
            a:SetPoint("TOPLEFT", parent, "TOPLEFT", left, -top)
            a:SetSize(w, h)
            a:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 0.9)
            local e = tint or card.border or { 1, 1, 1, 0.3 }
            a:SetBackdropBorderColor(e[1], e[2], e[3], tint and 1 or (e[4] or 1))
            a:Show()
            c.bg:Hide()
            c.sheen:Hide()
            c.stripe:Hide()
            for i = 1, 4 do c.edges[i]:Hide() end
            return
        end
    end
    if card.round then
        -- A rounded card: the pieces replace the flat fill; a quest ready to turn in tints the fill instead of the edge.
        c.bg:SetColorTexture(0, 0, 0, 0)
        local col, a = bg, bg[4] or 0.4
        if tint then
            -- The card's own fill with a quarter of the tint mixed in: green, but still the same bubble.
            local m = c.mix or {}
            c.mix = m
            for i = 1, 3 do m[i] = bg[i] * 0.88 + tint[i] * 0.12 end
            col = m
        end
        paintRound(c, parent, w, h, card.round, col, a)
        c.sheen:Hide()
        c.stripe:Hide()
        for i = 1, 4 do c.edges[i]:Hide() end
        return
    end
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
    if e and card.rule then
        -- Only a hairline under the card, fading out to the right; green for a finished quest.
        E[2]:SetPoint("BOTTOMLEFT", c.bg, "BOTTOMLEFT")
        E[2]:SetPoint("BOTTOMRIGHT", c.bg, "BOTTOMRIGHT")
        E[2]:SetHeight(1)
        E[2]:SetColorTexture(1, 1, 1, 1)
        if not gradient(E[2], "HORIZONTAL", e[1], e[2], e[3], e[4] or 0.3, e[1], e[2], e[3], 0) then
            E[2]:SetColorTexture(e[1], e[2], e[3], (e[4] or 0.3) * 0.5)
        end
        E[2]:Show()
        E[1]:Hide(); E[3]:Hide(); E[4]:Hide()
    elseif e then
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
            if E[i].SetVertexColor then E[i]:SetVertexColor(1, 1, 1, 1) end
            E[i]:SetColorTexture(e[1], e[2], e[3], e[4] or 0.2)
            E[i]:Show()
        end
    else
        for i = 1, 4 do E[i]:Hide() end
    end
end

function T.HideCard(c)
    if c.art then c.art:Hide() end
    if c.shape then ns.Shapes.Hide(c.shape) end
    c.bg:Hide()
    if c.nine then for i = 1, 9 do c.nine[i]:Hide() end end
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
        "TopLeftCorner", "TopRightCorner", "BottomLeftCorner", "BottomRightCorner", "BotLeftCorner", "BotRightCorner",
        "TopBorder", "BottomBorder", "LeftBorder", "RightBorder",
        -- BasicFrameTemplateWithInset keeps its inner box on the window itself
        "InsetBg", "InsetBorderTop", "InsetBorderBottom", "InsetBorderLeft", "InsetBorderRight",
        "InsetBorderTopLeft", "InsetBorderTopRight", "InsetBorderBottomLeft", "InsetBorderBottomRight" }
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

-- A tab of ours in one of the game's own windows: dressed like its neighbours, by the UI addon that skins that window
-- (whatever theme our own frames have).
function T.SkinTab(tab)
    if euiSkin and euiSkin.Tab then
        local db = _G.EllesmereUIDB
        if not (db and db.reskinAuctionHouse == false) then pcall(euiSkin.Tab, tab) end
        return
    end
    if type(_G.NDui) == "table" then
        pcall(function() _G.NDui[1].ReskinTab(tab) end)
        return
    end
    pcall(function()
        local E = _G.ElvUI[1]
        local skins = E.private.skins.blizzard
        if skins.enable and skins.auctionhouse then E:GetModule("Skins"):HandleTab(tab) end
    end)
end

-- Ellesmere draws the line under the open tab itself and cannot tell for a tab it does not know.
function T.SetTabSelection(tab, selected)
    if euiSkin and euiSkin.SetTabSelection then pcall(euiSkin.SetTabSelection, tab, selected) end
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
-- Drop-down menu and colour picker (the look editor, Core/LookEditor.lua)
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
        if ns.PadWindow then ns.PadWindow(menu) end -- a drop-down list takes the pad over from its window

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

    -- skin: { bg, line } to draw the menu in, else the look's colours.
    local function openMenu(anchor, items, currentId, onPick, skin)
        ensureMenu()
        if menu:IsShown() and activeAnchor == anchor then
            closeMenu()
            return
        end
        activeAnchor = anchor
        if MonraScale and anchor and anchor.GetEffectiveScale then
            menu:SetScale(anchor:GetEffectiveScale() / UIParent:GetEffectiveScale())
        end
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
        if skin and menu.SetBackdrop then
            menu:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8",
                edgeSize = 1 })
            menu:SetBackdropColor(skin.bg[1], skin.bg[2], skin.bg[3], 1)
            menu:SetBackdropBorderColor(skin.line[1], skin.line[2], skin.line[3], 1)
        end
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
            -- An entry that can be deleted (item.onDelete) has an "x" at its right; it asks once more first.
            if item.onDelete and not b.del then
                b.del = CreateFrame("Button", nil, b)
                b.del:SetHeight(rowH)
                b.del:SetPoint("RIGHT", -2, 0)
                b.del.text = b.del:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                b.del.text:SetPoint("RIGHT", -4, 0)
                local hl = b.del:CreateTexture(nil, "HIGHLIGHT")
                hl:SetAllPoints()
                hl:SetColorTexture(1, 0.3, 0.25, 0.3)
            end
            b.text:SetPoint("RIGHT", item.onDelete and -24 or -6, 0)
            if b.del then
                local del = b.del
                del:SetShown(item.onDelete ~= nil)
                del:SetWidth(20)
                del.armed = false
                del.text:SetText("|cffff6655x|r")
                del:SetScript("OnClick", function()
                    if not del.armed then
                        del.armed = true
                        del:SetWidth(70)
                        del.text:SetText("|cffff6655" .. ns.L.LOOK_DELETE_SHORT .. "|r")
                        return
                    end
                    closeMenu()
                    item.onDelete(item.id)
                end)
            end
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

    T.OpenMenu, T.CloseMenu, T.OpenColorPicker = openMenu, closeMenu, openColorPicker
end
