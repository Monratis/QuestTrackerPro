-- Quest Tracker Pro: two more built-in looks for the tracker, registered with the theme engine (Core/Theme.lua):
--   Classic  - the game's own tracker art, free-standing (no window behind the list);
--   Slate    - each quest on its own framed slate card, segmented progress bars, one azure accent.
-- Each builder returns a full theme table (see the knobs listed above buildPreset in Theme.lua). Everything here runs
-- when a theme is resolved (login, settings change), never while drawing: the tracker reads the result from C.
local _, ns = ...
local T = ns.Theme
if not (T and T.RegisterLook) then return end

local MEDIA = "Interface\\AddOns\\QuestTrackerPro\\Media\\"
local NO_EDGE = {
    bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = nil, edgeSize = 0,
    insets = { left = 0, right = 0, top = 0, bottom = 0 }, pad = 3, headerInset = 0,
}
local function noEdge()
    local b = {}
    for k, v in pairs(NO_EDGE) do b[k] = v end
    b.insets = { left = 0, right = 0, top = 0, bottom = 0 }
    return b
end

---------------------------------------------------------------------------
-- Classic
---------------------------------------------------------------------------

T.RegisterLook("classic", "THEME_CLASSIC", function(kit)
    -- The game's own tracker, measured from Blizzard_ObjectiveTracker on this client: the two header arts, the round
    -- quest icon, 12 pt gold titles, grey "- " objectives, no bars, no boxes, a drop shadow without outline.
    local gold = { 1, 0.82, 0 }
    local t = kit.base({ 0, 0, 0, 0 }, { 0, 0, 0, 0 }, { 0, 0, 0, 0 }, { gold[1], gold[2], gold[3], 1 }, gold, gold)
    t.text = { 0.80, 0.80, 0.80 }
    t.objective = { 0.80, 0.80, 0.80 }
    t.dim = { 0.60, 0.60, 0.60 }
    t.done = { 0.25, 0.85, 0.25 }
    t.info = { 0.60, 0.82, 1.00 }
    t.hover = { 0, 0, 0, 0 }
    t.barBg = { 0, 0, 0, 0.62 }
    t.rule = { gold[1], gold[2], gold[3], 0.30 }
    t.headerLineAlpha = 0
    t.backdrop = noEdge()
    -- Free-standing: no window, no box behind the list or a quest.
    t.trackerBgAlpha = 0
    t.trackerEdge = false
    t.card = { bg = { 0, 0, 0, 0 }, noTint = true, sheen = false, stripe = false }
    t.headerArt = "ui-questtracker-primary-objective-header"
    t.sectionArt = "UI-QuestTracker-Secondary-Objective-Header"
    t.nativeHead = true
    t.poi = true
    t.plainLevel = true
    t.abandonHover = true
    t.objDash = true
    t.checkAtlas = "ui-questtracker-tracker-check"
    t.levelInTitle = true
    t.hoverWhite = true
    t.section = { style = "flush", font = "head", count = "brackets" }
    t.header = { align = "left" }
    t.bar = { style = "none" }
    local lay = t.layout
    lay.headerH, lay.pad, lay.lineGap, lay.objIndent = 30, 8, 3, 24
    lay.cardIn, lay.cardTop, lay.cardBottom, lay.questGap, lay.sectionGap, lay.headGap = 0, 0, 0, 9, 11, 9
    lay.textDelta, lay.titleDelta, lay.headDelta = -1, -1, 1
    t.font = { path = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", flags = "", shadow = true }
    return t
end)

---------------------------------------------------------------------------
-- Slate
---------------------------------------------------------------------------

T.RegisterLook("slatecard", "THEME_SLATECARD", function(kit)
    local acc = { 0.35, 0.72, 1.00, 1 }
    local steel = { 0.42, 0.48, 0.58, 1 }
    local t = kit.base({ 0, 0, 0, 0 }, { 0.05, 0.06, 0.08, 0.92 }, steel, acc, { 1, 0.92, 0.70 }, { 1, 0.92, 0.70 })
    t.text = { 0.88, 0.90, 0.94 }
    t.objective = { 0.88, 0.90, 0.94 }
    t.dim = { 0.55, 0.58, 0.64 }
    t.done = { 0.40, 0.86, 0.48 }
    t.info = { 0.55, 0.80, 1.00 }
    t.shop = { 1.00, 0.78, 0.35 }
    t.barBg = { 1, 1, 1, 0.10 }
    t.itemBorder = { 0, 0, 0, 1 }
    t.headerLineAlpha = 0.6
    t.backdrop = noEdge()
    t.trackerEdge = false
    -- Each quest on a slate card framed by the game's tooltip edge in steel; green once it can be turned in.
    t.card = { bg = { 0.06, 0.07, 0.09, 0.92 }, border = steel, edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 12, edgeInset = 3 }
    t.chipBox = true
    -- Every block of every section on a card of its own, the section labels on a slate plate.
    t.cardAll = true
    t.sectionPlate = { 0.05, 0.06, 0.08, 0.92 }
    t.section = { style = "flush", upper = true, font = "text" }
    t.header = { align = "left", iconAtlas = "Waypoint-MapPin-Untracked", icon = kit.star, iconSize = 16 }
    t.bullet = { tex = MEDIA .. "Dot", size = 6 }
    t.checkAtlas = "Tracker-Check"
    -- One block per item asked for (up to 10), else one flat bar.
    t.bar = { style = "segments", h = 4 }
    t.countRight = true
    local lay = t.layout
    lay.cardIn, lay.cardTop, lay.cardBottom, lay.questGap, lay.sectionGap, lay.headGap = 8, 7, 6, 5, 10, 2
    lay.lineGap, lay.headerH = 2, 24
    t.font = { path = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", flags = "", shadow = true }
    return t
end)
