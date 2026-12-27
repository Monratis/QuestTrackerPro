-- Quest Tracker Pro: the themes the Monra addons share (MonraLibraries), as looks of the tracker. "monra" is the
-- same theme as Monra Addons has; "monra_<id>" is one of them for the tracker alone. The other looks and the
-- player's own stay as they are.
local _, ns = ...
local T = ns.Theme
local Shared = MonraTheme
if not (T and T.RegisterLook and Shared) then return end

local function build(choice)
    return function(kit)
        local p = Shared.Colors(choice)
        local function rgb(c, a) return { c[1], c[2], c[3], a or c[4] } end
        local t = kit.base(rgb(p.bg, 0.86), rgb(p.bar, 0.94), rgb(p.border, 1), rgb(p.accent, 1), rgb(p.title),
            rgb(p.text))
        t.text, t.objective, t.dim = rgb(p.text), rgb(p.muted), rgb(p.dim)
        t.done, t.warn = rgb(p.good), rgb(p.bad)
        t.hover = rgb(p.accent, 0.09)
        t.barBg = rgb(p.field, 0.9)
        t.itemBorder = rgb(p.border, 1)
        t.card = { bg = rgb(p.panel, 0.55), border = rgb(p.border, 0.6) }
        t.bar = { style = "flat", h = 4 }
        if (choice or Shared.Get()) == "canvas" then
            -- as Monra UI's character page: its dark surface, brush-stroke headings, no boxes
            -- (the tracker itself has no window: each block sits on a stroke of ink, the world shows between them;
            -- its popups keep the dark surface)
            t.painted = true
            t.trackerBgAlpha, t.trackerEdge = 0, false
            t.bg = rgb(p.bg, 0.95)
            t.border = { 1, 1, 1, 0.13 }
            t.band = { 0, 0, 0, 0 }
            t.cardAll = true
            t.card = { bg = { 0, 0, 0, 0 }, border = { 0, 0, 0, 0 }, noTint = true, sheen = false, stripe = false }
            t.section = { style = "flush", font = "head", count = "brackets" }
            t.sectionBrush = true
            t.header = { align = "left" }
            t.levelInTitle = false
            t.headerLineAlpha = 0
            local lay = t.layout
            lay.pad, lay.headerH, lay.lineGap, lay.objIndent = 8, 30, 2, 12
            lay.cardIn, lay.cardTop, lay.cardBottom, lay.questGap, lay.sectionGap, lay.headGap = 8, 5, 5, 9, 16, 9
            lay.headDelta = 2
        end
        return t
    end
end

local function mine(id)
    return type(id) == "string" and (id == "monra" or id:match("^monra_") ~= nil)
end
T.IsMonraLook = mine

-- "monra" is a card like the other looks; the single themes are picked from it and from the dropdowns
T.RegisterLook("monra", "THEME_MONRA", build(nil))
-- Canvas is a layout of its own here (ink under each block), not just other colours: it gets its own card
if Shared.THEMES.canvas then T.RegisterLook("monra_canvas", "THEME_MONRA_CANVAS", build("canvas")) end
local OWN = { classic = true, slate = true, minimal = true } -- the tracker's own looks of these names are the richer ones
for _, id in ipairs(Shared.ORDER) do
    if not OWN[id] then
        T.RegisterShared("monra_" .. id, "Monra: " .. Shared.THEMES[id].name, build(id))
    end
end

-- the theme of Monra Addons, or the accent choice, changed: draw again
Shared.OnChanged(function()
    local id = T.EffectiveId()
    if mine(id) then T.NotifyChange() end
end)
