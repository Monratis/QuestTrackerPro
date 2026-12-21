-- Quest Tracker Pro: the player's own looks. A look is a full set of values (colours, shapes, sizes) under a name,
-- kept account wide; the theme engine (Core/Theme.lua) draws it like a built-in one, under the id "my:<n>". A look
-- travels as a short text code another player can paste in. A code is data only: it is parsed against the list of
-- fields below (never run as Lua), unknown fields are ignored and every value is checked and clamped.
local _, ns = ...
local T = ns.Theme

local Looks = {}
ns.Looks = Looks

Looks.MAX = 30              -- looks kept
Looks.NAME_MAX = 24         -- characters of a name
Looks.CODE_MAX = 4000       -- bytes of a pasted code

local VERSION = "QTP2"
local MEDIA = "Interface\\AddOns\\QuestTrackerPro\\Media\\"
local WHITE = "Interface\\Buttons\\WHITE8X8"
local TOOLTIP_EDGE = "Interface\\Tooltips\\UI-Tooltip-Border"

---------------------------------------------------------------------------
-- The fields of a look: groups in the order the editor shows them
---------------------------------------------------------------------------

local function color(key, r, g, b, a, alpha)
    return { key = key, kind = "color", def = { r, g, b, a }, alpha = alpha or nil }
end
local function choice(key, def, ...)
    return { key = key, kind = "choice", def = def, choices = { ... } }
end
local function num(key, def, min, max, step)
    return { key = key, kind = "num", def = def, min = min, max = max, step = step }
end
-- A texture: "none", one of T.MEDIA's ids or "lsm:Name".
local function media(key, mediaType)
    return { key = key, kind = "media", def = "none", media = mediaType }
end
local function flag(key, def)
    return { key = key, kind = "flag", def = def }
end
-- The four shape fields of a part (Core/Shapes.lua). "auto": as the style draws it. as: the name the editor
-- captions them by.
local function shaped(prefix, sizes, size)
    local out = {
        choice(prefix .. "shape", "auto", "auto", "square", "round", "chamfer", "scoop", "step"),
        choice(prefix .. "corners", "all", "all", "top", "bottom", "left", "right", "diag", "anti"),
        { key = prefix .. "size", kind = "choice", def = size, choices = sizes },
        num(prefix .. "edgew", 1, 0, 3),
    }
    for i, as in ipairs({ "cardshape", "cardcorners", "cardsize", "cardedgew" }) do
        out[i].as = as
    end
    return out
end
local SIZES = { "4", "6", "8", "10", "12", "16" }

-- A part's own font and outline: "theme"/"same" follow the look's font.
local function face(key)
    return { key = key, kind = "font", def = "theme" }
end
local function outline(key)
    return choice(key, "same", "same", "none", "outline", "thick")
end

-- One group per part of the tracker, as the editor shows them.
Looks.GROUPS = {
    { id = "window", fields = {
        choice("frame", "none", "none", "thin", "tooltip"),
        shaped("win", SIZES, "8"),
        color("bg", 0.03, 0.03, 0.04, 0.55, true),
        media("bgtex", "background"),
        color("border", 0.30, 0.30, 0.34, 1, true),
        media("edge", "border"),
        num("pad", 6, 0, 16),
    } },
    { id = "head", fields = {
        face("headface"),
        num("headsize", 1, -1, 5),
        outline("headol"),
        color("title", 1, 0.82, 0, 1),
        choice("headalign", "center", "left", "center"),
        choice("headicon", "none", "none", "star", "pin", "quest", "ring", "triangle", "hexagon", "plus",
            "chevron", "heart"),
        flag("headcount", true),
        choice("head", "band", "band", "art"),
        shaped("hb", SIZES, "8"),
        color("band", 0.06, 0.06, 0.07, 0.70, true),
        media("bandtex", "statusbar"),
        flag("bandgrad", false),
        color("band2", 0.20, 0.20, 0.26, 0, true),
        choice("headline", "bottom", "bottom", "top", "none"),
        color("line", 1, 0.82, 0, 0.60, true),
        num("headh", 24, 22, 36),
    } },
    { id = "sec", fields = {
        choice("sec", "line", "line", "plain", "art", "plate"),
        shaped("pl", SIZES, "6"),
        choice("rulestyle", "solid", "solid", "fade", "dots", "double"),
        num("ruleh", 1, 1, 3),
        face("secface"),
        choice("secfont", "text", "head", "title", "text"),
        num("secsize", 0, -4, 4),
        outline("secol"),
        color("accent", 1, 0.82, 0, 1),
        color("rule", 1, 0.82, 0, 0.35, true),
        color("plate", 0.05, 0.06, 0.08, 0.92, true),
        choice("secalign", "left", "left", "center"),
        choice("seccount", "brackets", "brackets", "right", "none"),
        choice("secicon", "none", "none", "star", "diamond", "arrow", "quest", "ring", "triangle", "hexagon",
            "plus", "chevron", "heart"),
        flag("caps", true),
        flag("secdim", false),
        num("secgap", 8, 0, 20),
        num("headgap", 2, 0, 12),
    } },
    { id = "card", fields = {
        choice("card", "lines", "none", "lines", "box", "framed", "round"),
        shaped("card", SIZES, "8"),
        color("cardbg", 0.06, 0.07, 0.09, 0.80, true),
        media("cardtex", "background"),
        flag("cardgrad", false),
        color("cardbg2", 0.16, 0.18, 0.24, 0.60, true),
        color("cardedge", 0.42, 0.48, 0.58, 0.55, true),
        flag("cardstripe", false),
        flag("cardtint", true),
        flag("cardall", true),
        num("cardin", 4, 0, 12),
        num("cardpad", 4, 0, 10),
        num("questgap", 4, 0, 16),
    } },
    { id = "quest", fields = {
        choice("mark", "number", "number", "box", "title", "icon"),
        shaped("chip", { "4", "6", "8" }, "4"),
        choice("itemshape", "auto", "auto", "round", "circle", "hex"),
        face("titleface"),
        num("titlesize", 0, -2, 4),
        outline("titleol"),
        color("quest", 0.97, 0.94, 0.84, 1),
        color("done", 0.45, 0.88, 0.45, 1),
        flag("level", true),
        flag("questzone", true),
        flag("turnin", true),
        flag("abandon", true),
        flag("abandonhover", true),
        flag("hoverwhite", false),
        color("hover", 1, 1, 1, 0.07, true),
    } },
    -- Where the quest's NPC or objective is, written on the tracker (off unless asked for).
    { id = "loc", fields = {
        choice("loc", "off", "off", "turnin", "all"),
        choice("locpos", "line", "line", "after"),
        flag("loczone", true),
        flag("loccoords", true),
        flag("locdist", true),
        color("loccol", 0.55, 0.78, 1.00, 1),
    } },
    { id = "obj", fields = {
        face("objface"),
        num("textsize", -2, -4, 2),
        outline("objol"),
        color("obj", 0.90, 0.90, 0.90, 1),
        color("dim", 0.62, 0.64, 0.68, 1),
        choice("bullet", "square", "square", "dash", "dot", "star", "diamond", "arrow", "none",
            "ring", "triangle", "hexagon", "plus", "chevron", "heart"),
        num("bulletsize", 0, 0, 14),
        -- Finished objectives: gone, or their mark, text colour and crossing out.
        flag("hidedone", false),
        choice("check", "modern", "modern", "classic", "dot", "star", "diamond", "ring", "heart", "plus", "none"),
        color("checkcol", 0.45, 0.88, 0.45, 1),
        choice("donetext", "faded", "faded", "green", "own"),
        color("donecol", 0.45, 0.50, 0.45, 1),
        flag("strike", false),
        flag("countright", false),
        num("indent", 12, 0, 30),
        num("linegap", 2, 0, 6),
    } },
    { id = "bar", fields = {
        choice("bar", "flat", "none", "flat", "round", "gloss", "status", "segments"),
        choice("barshape", "auto", "auto", "square", "round", "chamfer", "slant"),
        media("bartex", "statusbar"),
        flag("barown", false),
        color("barfill", 0.35, 0.72, 1.00, 1),
        flag("bargrad", false),
        color("bar2", 0.90, 0.45, 0.85, 1),
        color("barbg", 1, 1, 1, 0.12, true),
        num("barh", 4, 2, 14),
    } },
    { id = "text", fields = {
        { key = "font", kind = "font", def = "theme" },
        choice("outline", "none", "none", "outline", "thick"),
        flag("shadow", true),
        color("text", 0.90, 0.90, 0.88, 1),
        color("warn", 1.00, 0.55, 0.28, 1),
        color("info", 0.55, 0.78, 1.00, 1),
        color("shop", 1.00, 0.76, 0.30, 1),
    } },
    { id = "fx", fields = {
        flag("smooth", false),
        flag("flash", false),
        flag("pulse", false),
        num("combatalpha", 100, 10, 100, 10),
    } },
}

local FIELDS, ORDER = {}, {}
for _, g in ipairs(Looks.GROUPS) do
    -- (a part's shape fields sit in the list as a list of their own)
    local flat = {}
    for _, f in ipairs(g.fields) do
        if f.key then
            flat[#flat + 1] = f
        else
            for _, inner in ipairs(f) do flat[#flat + 1] = inner end
        end
    end
    g.fields = flat
    for _, f in ipairs(g.fields) do
        FIELDS[f.key] = f
        ORDER[#ORDER + 1] = f
    end
end
Looks.FIELDS = FIELDS

---------------------------------------------------------------------------
-- Checked values
---------------------------------------------------------------------------

local function unit(v)
    if type(v) ~= "number" or v ~= v then return nil end
    return math.max(0, math.min(1, v))
end

local function cleanFont(v)
    if type(v) ~= "string" then return nil end
    if v == "theme" or v == "blizzard" or v == "arial" or v == "morpheus" or v == "skurri" then return v end
    -- A shared media font by name: only the name travels; it is looked up among the fonts this player has.
    if v:match("^lsm:[^|%c]+$") and #v <= 120 then return v end
    return nil
end

-- A value fit for field f, or nil.
local function checked(f, v)
    if f.kind == "color" then
        if type(v) ~= "table" then return nil end
        local r, g, b = unit(v[1]), unit(v[2]), unit(v[3])
        if not (r and g and b) then return nil end
        return { r, g, b, unit(v[4]) or 1 }
    elseif f.kind == "choice" then
        for _, c in ipairs(f.choices) do
            if c == v then return v end
        end
        return nil
    elseif f.kind == "num" then
        if type(v) ~= "number" or v ~= v then return nil end
        return math.max(f.min, math.min(f.max, math.floor(v + 0.5)))
    elseif f.kind == "flag" then
        if type(v) ~= "boolean" then return nil end
        return v
    elseif f.kind == "font" then
        return cleanFont(v)
    elseif f.kind == "media" then
        if type(v) ~= "string" then return nil end
        if v == "none" then return v end
        for _, m in ipairs(T.MEDIA[f.media]) do
            if m.id == v then return v end
        end
        -- (another addon's texture by name, looked up among this player's own; never a file path)
        if v:match("^lsm:[^|%c]+$") and #v <= 80 then return v end
        return nil
    end
    return nil
end

local function copy(v)
    if type(v) == "table" then return { v[1], v[2], v[3], v[4] } end
    return v
end

-- A complete, checked set of values: what is missing or wrong takes the field's default.
function Looks.Clean(values)
    local out = {}
    values = type(values) == "table" and values or {}
    for _, f in ipairs(ORDER) do
        local v = checked(f, values[f.key])
        if v == nil then v = copy(f.def) end
        out[f.key] = v
    end
    return out
end

-- A name safe to show: no escape sequences or control characters, at most NAME_MAX characters.
function Looks.CleanName(name)
    name = type(name) == "string" and name or ""
    name = name:gsub("[|%c]", ""):gsub("^%s+", ""):gsub("%s+$", "")
    local out, n = {}, 0
    -- (whole UTF-8 characters)
    for ch in name:gmatch("[%z\1-\127\194-\244][\128-\191]?[\128-\191]?[\128-\191]?") do
        n = n + 1
        if n > Looks.NAME_MAX then break end
        out[#out + 1] = ch
    end
    if n == 0 then return ns.L.LOOK_DEFAULT_NAME end
    return table.concat(out)
end

---------------------------------------------------------------------------
-- The saved looks
---------------------------------------------------------------------------

-- Account wide, beside the gathered nodes. Created only when something is saved.
local function store(create)
    local db = rawget(_G, "QuestTrackerProNodes")
    if type(db) ~= "table" then
        if not create then return nil end
        db = {}
        QuestTrackerProNodes = db
    end
    if type(db.looks) ~= "table" then
        if not create then return nil end
        db.looks = {}
    end
    if type(db.looks.list) ~= "table" then
        if not create then return nil end
        db.looks.list = {}
    end
    return db.looks
end

function Looks.IsId(id)
    return type(id) == "string" and id:match("^my:%d+$") ~= nil
end

-- The saved looks, oldest first: { id, name, v }.
function Looks.List()
    local s = store()
    local out = {}
    for _, e in ipairs(s and s.list or {}) do
        if type(e) == "table" and Looks.IsId(e.id) then out[#out + 1] = e end
    end
    return out
end

function Looks.Get(id)
    if not Looks.IsId(id) then return nil end
    for _, e in ipairs(Looks.List()) do
        if e.id == id then return e end
    end
    return nil
end

-- Returns the new look's id, or nil with MAX looks already kept.
function Looks.Add(name, values)
    local s = store(true)
    if #Looks.List() >= Looks.MAX then return nil end
    local n = type(s.next) == "number" and s.next or 1
    while Looks.Get("my:" .. n) do n = n + 1 end
    s.next = n + 1
    local e = { id = "my:" .. n, name = Looks.CleanName(name), v = Looks.Clean(values) }
    s.list[#s.list + 1] = e
    return e.id
end

function Looks.Remove(id)
    local s = store()
    for i, e in ipairs(s and s.list or {}) do
        if type(e) == "table" and e.id == id then
            table.remove(s.list, i)
            return true
        end
    end
    return false
end

function Looks.Rename(id, name)
    local e = Looks.Get(id)
    if not e then return false end
    e.name = Looks.CleanName(name)
    return true
end

function Looks.Value(id, key)
    local e, f = Looks.Get(id), FIELDS[key]
    if not (e and f) then return nil end
    local v = type(e.v) == "table" and checked(f, e.v[key])
    if v == nil then return copy(f.def) end
    return v
end

function Looks.Set(id, key, value)
    local e, f = Looks.Get(id), FIELDS[key]
    if not (e and f) then return false end
    local v = checked(f, value)
    if v == nil then return false end
    e.v = type(e.v) == "table" and e.v or {}
    e.v[key] = v
    return true
end

---------------------------------------------------------------------------
-- Values -> theme table (what Theme.lua draws)
---------------------------------------------------------------------------

local function rgb(c) return { c[1], c[2], c[3] } end
local function rgba(c, a) return { c[1], c[2], c[3], a or c[4] } end

local GLYPHS = { ring = "GlyphRing", triangle = "GlyphTriangle", hexagon = "GlyphHexagon", plus = "GlyphPlus",
    chevron = "GlyphChevron", heart = "GlyphHeart" }
-- A finished objective's own mark: texture, size, turn. ("modern" and "classic" are the game's checks.)
local DONE_MARKS = { dot = { MEDIA .. "Dot", 7 }, star = { MEDIA .. "Star", 10 },
    diamond = { "Interface\\Buttons\\WHITE8X8", 6, math.pi / 4 }, ring = { MEDIA .. "GlyphRing", 9 },
    heart = { MEDIA .. "GlyphHeart", 9 }, plus = { MEDIA .. "GlyphPlus", 9 } }
-- The corners of a window that its title bar shares.
local TOP_OF = { all = "top", top = "top", left = "topleft", right = "topright", diag = "topleft",
    anti = "topright" }

local function shapeOf(v, prefix)
    if v[prefix .. "shape"] == "auto" then return nil end
    return { shape = v[prefix .. "shape"], corners = v[prefix .. "corners"], size = tonumber(v[prefix .. "size"]),
        edgeW = v[prefix .. "edgew"] }
end

local MARKS = {
    number = {},
    box    = { chipBox = true },
    title  = { levelInTitle = true },
    icon   = { poi = true, levelInTitle = true, plainLevel = true },
}

function Looks.Build(values, kit)
    local v = Looks.Clean(values)
    local t = kit.base(rgba(v.bg), rgba(v.band), rgba(v.border), rgba(v.accent), rgb(v.title), rgb(v.quest))
    t.text, t.objective, t.dim, t.done = rgb(v.text), rgb(v.obj), rgb(v.dim), rgb(v.done)
    t.warn, t.info, t.shop = rgb(v.warn), rgb(v.info), rgb(v.shop)
    t.hover, t.barBg, t.rule, t.lineColor = rgba(v.hover), rgba(v.barbg), rgba(v.rule), rgb(v.line)
    t.itemBorder = { 0, 0, 0, 1 }

    -- Window
    local bd = { bgFile = WHITE, edgeFile = nil, edgeSize = 0, insets = { left = 0, right = 0, top = 0, bottom = 0 },
        pad = v.pad, headerInset = 0 }
    t.trackerEdge = false
    if v.frame == "thin" then
        bd.edgeFile, bd.edgeSize, bd.headerInset, t.trackerEdge = WHITE, 1, 1, nil
    elseif v.frame == "tooltip" then
        bd.edgeFile, bd.edgeSize, bd.headerInset, t.trackerEdge = TOOLTIP_EDGE, 12, 4, nil
        bd.insets = { left = 3, right = 3, top = 3, bottom = 3 }
        bd.pad = math.max(v.pad, 3)
    elseif v.frame == "thin" then
        bd.pad = math.max(v.pad, 1)
    end
    local bgFile = T.MediaPath("background", v.bgtex)
    if bgFile then bd.bgFile = bgFile end
    local edgeFile, edgeSize = T.MediaPath("border", v.edge)
    if edgeFile then
        bd.edgeFile, bd.edgeSize, bd.headerInset, t.trackerEdge = edgeFile, edgeSize or 12, 4, nil
        bd.insets = { left = 3, right = 3, top = 3, bottom = 3 }
        bd.pad = math.max(v.pad, 3)
    end
    local win = shapeOf(v, "win")
    if win then
        -- The player's own window shape stands in place of the frame and its textures. The popups' side stripes keep
        -- clear of the corners; the tracker's margin is the player's, down to the edge line itself.
        local cut = win.shape == "square" and 0 or win.size
        bd.shape, bd.bgFile, bd.edgeFile, bd.edgeSize = win, WHITE, nil, 0
        bd.insets = { left = 0, right = 0, top = 0, bottom = 0 }
        bd.headerInset = win.edgeW
        bd.stripeInset = win.edgeW + math.ceil(cut * 0.3)
        bd.pad = math.max(v.pad, win.edgeW)
        t.trackerEdge = nil
        if win.edgeW == 0 then t.trackerEdge = false end
    end
    t.backdrop = bd
    if v.head == "band" then
        t.headShape = shapeOf(v, "hb")
        if not t.headShape and win and win.shape ~= "square" and TOP_OF[win.corners] then
            t.headShape = { shape = win.shape, corners = TOP_OF[win.corners], size = win.size, edgeW = 0,
                derived = true }
        end
    end
    if v.head ~= "art" then
        t.bandTex = T.MediaPath("statusbar", v.bandtex)
        t.band2 = v.bandgrad and rgba(v.band2) or nil
    end
    t.noHeadCount = not v.headcount or nil
    t.noLevel, t.noAbandon = not v.level or nil, not v.abandon or nil
    t.noQuestZone, t.noTurnIn = not v.questzone or nil, not v.turnin or nil
    t.fxSmooth, t.fxFlash, t.fxPulse = v.smooth or nil, v.flash or nil, v.pulse or nil
    t.combatAlpha = v.combatalpha < 100 and v.combatalpha / 100 or nil

    -- Title bar
    t.header = { align = v.headalign, lineTop = v.headline == "top" or nil }
    if v.headicon == "star" then
        t.header.icon, t.header.iconSize = MEDIA .. "Star", 14
    elseif v.headicon == "pin" then
        t.header.iconAtlas, t.header.icon, t.header.iconSize = "Waypoint-MapPin-Untracked", MEDIA .. "Star", 16
    elseif v.headicon == "quest" then
        t.header.iconAtlas, t.header.icon, t.header.iconSize = "UI-QuestIcon-TurnIn-Normal", MEDIA .. "Star", 16
    elseif GLYPHS[v.headicon] then
        t.header.icon, t.header.iconSize = MEDIA .. GLYPHS[v.headicon], 13
    end
    t.headerLineAlpha = v.headline == "none" and 0 or v.line[4]
    if v.head == "art" then
        t.headerArt, t.nativeHead = "ui-questtracker-primary-objective-header", true
    end

    -- Section names
    -- (own: the section names have a font object of their own, QTPSecFont)
    t.section = { style = "flush", font = "own", base = v.secfont, count = v.seccount, upper = v.caps,
        align = v.secalign == "center" and "center" or nil, color = v.secdim and "dim" or nil,
        rule = v.sec ~= "plain" }
    local SEC_ICONS = { star = { MEDIA .. "Star", 10 }, diamond = { WHITE, 6, math.pi / 4 },
        arrow = { "Interface\\ChatFrame\\ChatFrameExpandArrow", 11 },
        quest = { "Interface\\GossipFrame\\AvailableQuestIcon", 13 } }
    local si = SEC_ICONS[v.secicon] or (GLYPHS[v.secicon] and { MEDIA .. GLYPHS[v.secicon], 10 })
    if si then t.section.icon, t.section.iconSize, t.section.rotate = si[1], si[2], si[3] end
    if v.sec == "art" then
        t.sectionArt = "UI-QuestTracker-Secondary-Objective-Header"
    elseif v.sec == "plate" then
        t.sectionPlate = rgba(v.plate)
        t.plateShape = shapeOf(v, "pl")
    end
    if v.rulestyle ~= "solid" or v.ruleh > 1 then t.ruleStyle, t.ruleH = v.rulestyle, v.ruleh end
    if v.mark == "number" or v.mark == "box" then t.chipShape = shapeOf(v, "chip") end
    if v.itemshape ~= "auto" then t.itemShape = v.itemshape end

    -- Quest marks
    for k, val in pairs(MARKS[v.mark]) do t[k] = val end

    -- Cards
    local cardTex, cardGrad = T.MediaPath("background", v.cardtex), v.cardgrad and rgba(v.cardbg2) or nil
    local clear = { 0, 0, 0, 0 }
    if v.card == "none" then
        t.card = { bg = clear, border = clear, noTint = true, sheen = false, stripe = false }
    elseif v.card == "lines" then
        t.card = { bg = clear, border = rgba(v.cardedge), rule = true, sheen = false,
            noTint = (not v.cardtint) or nil }
    else
        t.card = { bg = rgba(v.cardbg), border = rgba(v.cardedge), sheen = false, tex = cardTex, grad = cardGrad,
            noTint = (not v.cardtint) or nil }
        if v.card == "framed" then
            t.card.edgeFile, t.card.edgeSize, t.card.edgeInset = TOOLTIP_EDGE, 12, 3
        elseif v.card == "round" then
            t.card.round = 6
        end
    end
    -- (no stripe key: the card has one; not "x and nil or false", which is always false)
    if v.card ~= "none" and not v.cardstripe then t.card.stripe = false end
    if v.cardshape ~= "auto" and (v.card == "box" or v.card == "round") then
        t.card.shape = { shape = v.cardshape, corners = v.cardcorners, size = tonumber(v.cardsize),
            edgeW = v.cardedgew }
        t.card.round, t.card.tex = nil, nil
    end
    t.cardAll = (v.card ~= "none" and v.cardall) or nil

    if v.loc ~= "off" and (v.loczone or v.loccoords or v.locdist) then
        t.loc = { all = v.loc == "all", after = v.locpos == "after", zone = v.loczone, coords = v.loccoords,
            dist = v.locdist, color = rgb(v.loccol) }
    end

    -- Objectives
    if v.bullet == "dash" then
        t.objDash = true
    elseif v.bullet == "dot" then
        t.bullet = { tex = MEDIA .. "Dot", size = 6 }
    elseif v.bullet == "star" then
        t.bullet = { tex = MEDIA .. "Star", size = 9, color = rgb(v.accent) }
    elseif v.bullet == "diamond" then
        t.bullet = { tex = WHITE, size = 5, rotate = math.pi / 4 }
    elseif v.bullet == "arrow" then
        t.bullet = { tex = "Interface\\ChatFrame\\ChatFrameExpandArrow", size = 9 }
    elseif v.bullet == "none" then
        t.bullet = { tex = WHITE, size = 0.01 }
    end
    if GLYPHS[v.bullet] then t.bullet = { tex = MEDIA .. GLYPHS[v.bullet], size = 8 } end
    if v.bulletsize > 0 and v.bullet ~= "dash" and v.bullet ~= "none" then
        t.bullet = t.bullet or { tex = WHITE, size = 5 }
        t.bullet.size = v.bulletsize
    end
    t.checkAtlas = v.check == "classic" and "ui-questtracker-tracker-check" or "Tracker-Check"
    t.doneStrike = v.strike or nil
    local mark = DONE_MARKS[v.check]
    if mark then
        t.doneMark = { tex = mark[1], size = mark[2], rotate = mark[3], color = rgb(v.checkcol) }
    elseif v.check == "none" then
        t.doneMark = { none = true }
    end
    if v.donetext == "green" then
        t.doneText = rgb(v.done)
    elseif v.donetext == "own" then
        t.doneText = rgb(v.donecol)
    end
    t.hideDone = v.hidedone or nil
    t.countRight = v.countright or nil
    t.abandonHover = v.abandonhover or nil
    t.hoverWhite = v.hoverwhite or nil

    -- Bars
    local style = v.bar == "round" and "flat" or v.bar
    t.bar = { style = style, h = v.barh, round = v.bar == "round" or nil, tex = T.MediaPath("statusbar", v.bartex),
        fill = v.barown and rgb(v.barfill) or nil, grad = v.bargrad and rgb(v.bar2) or nil }
    if v.barshape ~= "auto" and v.bar ~= "none" and v.bar ~= "segments" then
        t.bar.shape, t.bar.round, t.bar.tex, t.bar.style = v.barshape, nil, nil, "flat"
    end

    local lay = t.layout
    -- (the tooltip frame asks for a wider margin than the look may: bd.pad has it)
    lay.pad, lay.headerH, lay.headDelta = bd.pad, v.headh, v.headsize
    t.headerMin = v.headh
    lay.sectionGap, lay.headGap = v.secgap, v.headgap
    lay.titleDelta, lay.textDelta = v.titlesize, v.textsize
    lay.questGap, lay.lineGap, lay.objIndent = v.questgap, v.linegap, v.indent
    local boxed = v.card ~= "none"
    lay.cardIn = (boxed and v.card ~= "lines") and v.cardin or 0
    lay.cardTop, lay.cardBottom = boxed and v.cardpad or 0, boxed and v.cardpad or 0

    local font = { path = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", shadow = v.shadow,
        flags = v.outline == "outline" and "OUTLINE" or (v.outline == "thick" and "THICKOUTLINE" or "") }
    font.path = (v.font ~= "theme" and T.FontPath(v.font)) or font.path
    t.font = font
    -- Each part may have its own font and outline.
    local FLAGS = { none = "", outline = "OUTLINE", thick = "THICKOUTLINE" }
    local function part(faceKey, olKey)
        return { path = (v[faceKey] ~= "theme" and T.FontPath(v[faceKey])) or font.path,
            flags = FLAGS[v[olKey]] or font.flags }
    end
    t.fonts = { head = part("headface", "headol"), sec = part("secface", "secol"),
        title = part("titleface", "titleol"), text = part("objface", "objol") }
    local base = v.secfont == "head" and v.headsize or (v.secfont == "text" and v.textsize or v.titlesize)
    lay.secDelta = base + v.secsize
    return t
end

---------------------------------------------------------------------------
-- A theme table -> values ("new look from this one")
---------------------------------------------------------------------------

function Looks.Snapshot(t)
    local v = {}
    local function put(key, c, a)
        if type(c) == "table" then v[key] = { c[1], c[2], c[3], a or c[4] or 1 } end
    end
    local bd, lay, card = t.backdrop or {}, t.layout or {}, t.card or {}
    local sec, hdr, bar = t.section or {}, t.header or {}, t.bar or {}

    put("bg", t.bg, t.trackerBgAlpha)
    put("band", t.band)
    put("border", t.border)
    put("accent", t.accent)
    put("title", hdr.color == "accent" and t.accent or t.title, 1)
    put("quest", t.questTitle)
    put("done", t.done)
    put("dim", t.dim)
    put("obj", t.objective or t.text)
    put("text", t.text)
    put("warn", t.warn)
    put("info", t.info)
    put("shop", t.shop)
    put("hover", t.hover)
    put("barbg", t.barBg)
    put("rule", t.rule)
    put("line", t.lineColor or t.accent, t.headerLineAlpha)
    put("plate", t.sectionPlate)
    if (card.bg and (card.bg[4] or 0) > 0) then put("cardbg", card.bg) end
    if (card.border and (card.border[4] or 1) > 0) then put("cardedge", card.border) end

    if t.trackerEdge == false or not bd.edgeFile then
        v.frame = "none"
    else
        v.frame = (bd.edgeSize or 1) > 1 and "tooltip" or "thin"
    end
    v.pad = lay.pad or bd.pad
    v.head = t.headerArt and "art" or "band"
    v.headalign = hdr.align == "left" and "left" or "center"
    v.headicon = hdr.iconAtlas and "pin" or (hdr.icon and "star" or "none")
    v.headline = (t.headerLineAlpha or 0.45) <= 0 and "none" or (hdr.lineTop and "top" or "bottom")
    v.headh, v.headsize = t.headerMin or 22, lay.headDelta
    v.sec = t.sectionArt and "art" or (t.sectionPlate and "plate" or (sec.rule == false and "plain" or "line"))
    v.secalign = sec.align == "center" and "center" or "left"
    v.secfont = sec.base or (sec.font ~= "own" and sec.font) or "title"
    v.seccount = sec.count == "brackets" and "brackets" or "right"
    v.caps = (sec.upper or not sec.style) and true or false
    v.secdim = sec.color == "dim"
    v.secgap, v.headgap = lay.sectionGap, lay.headGap
    v.mark = t.poi and "icon" or (t.levelInTitle and "title" or (t.chipBox and "box" or "number"))
    v.titlesize, v.textsize = lay.titleDelta, lay.textDelta
    v.questgap, v.linegap, v.indent = lay.questGap, lay.lineGap, lay.objIndent
    v.abandonhover = t.abandonHover and true or false
    v.hoverwhite = t.hoverWhite and true or false

    if card.rule then
        v.card = "lines"
    elseif card.edgeFile then
        v.card = "framed"
    elseif card.round then
        v.card = "round"
    elseif (card.bg and (card.bg[4] or 0) > 0.01) or (card.border and (card.border[4] or 0) > 0.01) then
        v.card = "box"
    else
        v.card = "none"
    end
    local shape = card.shape
    local function putShape(prefix, o)
        if not o or o.derived then return end
        v[prefix .. "shape"], v[prefix .. "corners"] = o.shape, o.corners
        v[prefix .. "size"], v[prefix .. "edgew"] = tostring(o.size), o.edgeW
    end
    putShape("win", bd.shape)
    putShape("hb", t.headShape)
    putShape("pl", t.plateShape)
    putShape("chip", t.chipShape)
    v.rulestyle, v.ruleh, v.itemshape = t.ruleStyle, t.ruleH, t.itemShape
    local loc = t.loc
    if loc then
        v.loc, v.locpos = loc.all and "all" or "turnin", loc.after and "after" or "line"
        v.loczone, v.loccoords, v.locdist = loc.zone, loc.coords, loc.dist
        put("loccol", loc.color)
    end
    if shape then
        v.card = "box"
        putShape("card", shape)
    end
    v.cardstripe = card.stripe ~= false and v.card ~= "none"
    v.cardtint = not card.noTint
    v.cardall = t.cardAll and true or false
    v.cardin, v.cardpad = lay.cardIn, lay.cardTop

    local tex = t.bullet and t.bullet.tex
    v.bullet = t.objDash and "dash" or (tex and (tex:find("Star") and "star" or "dot")) or "square"
    for key, file in pairs(GLYPHS) do
        if tex and tex:find(file) then v.bullet = key end
        if sec.icon and sec.icon:find(file) then v.secicon = key end
        if hdr.icon and hdr.icon:find(file) then v.headicon = key end
    end
    v.check = t.checkAtlas == "ui-questtracker-tracker-check" and "classic" or "modern"
    v.strike = t.doneStrike and true or false
    local mark = t.doneMark
    if mark then
        v.check = "none"
        for key, d in pairs(DONE_MARKS) do
            if d[1] == mark.tex then v.check = key end
        end
        if mark.color then put("checkcol", mark.color) end
    end
    if t.doneText then
        local same = t.done and t.doneText[1] == t.done[1] and t.doneText[2] == t.done[2] and t.doneText[3] == t.done[3]
        v.donetext = same and "green" or "own"
        if not same then put("donecol", t.doneText) end
    end
    v.hidedone = t.hideDone and true or false
    v.countright = t.countRight and true or false

    v.bar = bar.style == "none" and "none" or (bar.round and "round")
        or (bar.style == "stat" and "status") or bar.style or "flat"
    v.barh = bar.h
    v.barshape = bar.shape
    v.bartex = T.MediaId("statusbar", bar.tex)
    if bar.fill then v.barown, v.barfill = true, { bar.fill[1], bar.fill[2], bar.fill[3], 1 } end

    local f = t.font or {}
    v.outline = f.flags == "OUTLINE" and "outline" or (f.flags == "THICKOUTLINE" and "thick" or "none")
    v.shadow = f.shadow and true or false
    v.font = T.FontId(f.path) or "theme"
    return Looks.Clean(v)
end

---------------------------------------------------------------------------
-- Share codes: QTP2!!<base64>!<checksum>
--
-- Binary, in URL-safe base64, holding only what differs from the fields' defaults:
--   name (length, bytes), the sharer's layout (flags, then what they say), then one entry per changed field:
--   its number in WIRE, and its value (nothing for a flag: it is the opposite of the default).
-- The numbers in WIRE and WIRE_SECTIONS, the order of a field's choices and the defaults are part of the
-- format: only ever add at the end. Entries go in ascending order, so a field added later comes last and an
-- older addon stops there, keeping the rest.
-- QTP1 codes (1.0.0.174: name!key=value;...!checksum) are still read.
---------------------------------------------------------------------------

local WIRE = {
    "frame", "bg", "bgtex", "border", "edge", "pad",
    "headface", "headsize", "headol", "title", "headalign", "headicon", "headcount", "head", "band", "bandtex",
    "bandgrad", "band2", "headline", "line", "headh",
    "sec", "secface", "secfont", "secsize", "secol", "accent", "rule", "plate", "secalign", "seccount", "secicon",
    "caps", "secdim", "secgap", "headgap",
    "card", "cardbg", "cardtex", "cardgrad", "cardbg2", "cardedge", "cardstripe", "cardtint", "cardall", "cardin",
    "cardpad", "questgap",
    "mark", "titleface", "titlesize", "titleol", "quest", "done", "level", "questzone", "turnin", "abandon",
    "abandonhover", "hoverwhite", "hover",
    "objface", "textsize", "objol", "obj", "dim", "bullet", "check", "strike", "countright", "indent", "linegap",
    "bar", "bartex", "barown", "barfill", "bargrad", "bar2", "barbg", "barh",
    "font", "outline", "shadow", "text", "warn", "info", "shop",
    "smooth", "flash", "pulse", "combatalpha",
    -- (a group shares one number: all of its values follow. Numbers are few, 127 at most. A group never gains a
    -- member: a new field takes a number of its own)
    { "cardshape", "cardcorners", "cardsize", "cardedgew" }, "barshape",
    { "winshape", "wincorners", "winsize", "winedgew" }, { "hbshape", "hbcorners", "hbsize", "hbedgew" },
    { "plshape", "plcorners", "plsize", "pledgew" }, { "chipshape", "chipcorners", "chipsize", "chipedgew" },
    "rulestyle", "ruleh", "itemshape", "bulletsize",
    "loc", "locpos", "loczone", "loccoords", "locdist", "loccol",
    "checkcol", "donetext", "donecol", "hidedone",
}
local WIRE_SECTIONS = { "weekly", "important", "turnin", "missable", "log", "pickup", "next", "dungeons", "tracked",
    "shop", "together" }
Looks.WIRE = WIRE
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"

local function checksum(s)
    local h = 7
    for i = 1, #s do h = (h * 31 + s:byte(i)) % 16777216 end
    return ("%06x"):format(h)
end

local function toBase64(data)
    local out = {}
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        for k = 1, c and 4 or (b and 3 or 2) do
            local d = math.floor(n / 64 ^ (4 - k)) % 64
            out[#out + 1] = B64:sub(d + 1, d + 1)
        end
    end
    return table.concat(out)
end

local function fromBase64(s)
    if s:find("[^A-Za-z0-9_%-]") then return nil end
    local out, n, have = {}, 0, 0
    for ch in s:gmatch(".") do
        n, have = n * 64 + B64:find(ch, 1, true) - 1, have + 6
        if have >= 8 then
            have = have - 8
            out[#out + 1] = string.char(math.floor(n / 2 ^ have))
            n = n % 2 ^ have
        end
    end
    return table.concat(out)
end

local function byte(x) return math.floor(math.max(0, math.min(1, x)) * 255 + 0.5) end

local function same(f, a, b)
    if f.kind ~= "color" then return a == b end
    return byte(a[1]) == byte(b[1]) and byte(a[2]) == byte(b[2]) and byte(a[3]) == byte(b[3])
        and byte(a[4] or 1) == byte(b[4] or 1)
end

-- The sections the tracker knows, and the limits of its size (Tracker/Base.lua).
local function sectionKeys()
    local C = ns.TrackerShare and ns.TrackerShare.C
    local known = {}
    for _, key in ipairs(C and C.SECTIONS or {}) do known[key] = true end
    return known
end

local function sectionNumbers(keys)
    local known, number, out = sectionKeys(), {}, {}
    for i, key in ipairs(WIRE_SECTIONS) do number[key] = i end
    for _, key in ipairs(keys) do
        if known[key] and number[key] then out[#out + 1] = number[key] end
    end
    return out
end

-- layout (optional): { order = { keys }, hidden = { [key] = true }, width, height } - the sharer's tracker.
function Looks.Encode(name, values, layout)
    local v = Looks.Clean(values)
    local out = {}
    local function put(n) out[#out + 1] = string.char(n) end
    local function str(s)
        put(#s)
        out[#out + 1] = s
    end

    str(Looks.CleanName(name))

    local order, hidden, width, height
    if layout then
        local keys = {}
        for key, on in pairs(layout.hidden or {}) do
            if on then keys[#keys + 1] = key end
        end
        hidden = sectionNumbers(keys)
        table.sort(hidden)
        order = sectionNumbers(layout.order or {})
        if #order == 0 then order = nil end
        width = type(layout.width) == "number" and math.max(0, math.min(65535, math.floor(layout.width + 0.5))) or nil
        height = type(layout.height) == "number" and math.max(0, math.min(65535, math.floor(layout.height + 0.5)))
            or nil
    end
    put((order and 1 or 0) + (hidden and 2 or 0) + (width and 4 or 0) + (height and 8 or 0))
    for _, list in ipairs({ order or false, hidden or false }) do
        if list then
            put(#list)
            for _, n in ipairs(list) do put(n) end
        end
    end
    for _, size in ipairs({ width or false, height or false }) do
        if size then
            put(math.floor(size / 256))
            put(size % 256)
        end
    end

    local function plain(f, x)
        if f.kind == "choice" then
            for i, c in ipairs(f.choices) do
                if c == x then put(i) end
            end
        elseif f.kind == "num" then
            put(x + 128)
        elseif f.kind ~= "flag" then
            str(x)
        end
    end
    for number, key in ipairs(WIRE) do
        local group = type(key) == "table" and key
        local f, x = FIELDS[not group and key], v[not group and key]
        if group then
            local changed = false
            for _, k in ipairs(group) do changed = changed or not same(FIELDS[k], v[k], FIELDS[k].def) end
            if changed then
                put(number)
                for _, k in ipairs(group) do plain(FIELDS[k], v[k]) end
            end
        elseif not same(f, x, f.def) then
            if f.kind == "color" then
                -- (an opaque colour needs no alpha byte: the number's high bit says one follows)
                local a = byte(x[4] or 1)
                put(a < 255 and number + 128 or number)
                put(byte(x[1]))
                put(byte(x[2]))
                put(byte(x[3]))
                if a < 255 then put(a) end
            else
                put(number)
                plain(f, x)
            end
        end
    end

    local body = toBase64(table.concat(out))
    -- (the empty second part keeps the shape of a QTP1 code: an older addon says "newer version", not "damaged")
    return VERSION .. "!!" .. body .. "!" .. checksum("!" .. body)
end

-- name, values, layout out of the bytes of a QTP2 code; nothing when they end too soon.
local function unpackData(data)
    local at = 1
    local function get()
        local b = data:byte(at)
        if not b then error("short", 0) end
        at = at + 1
        return b
    end
    local function str()
        local n = get()
        if at + n - 1 > #data then error("short", 0) end
        local s = data:sub(at, at + n - 1)
        at = at + n
        return s
    end

    local name = str()
    local known, layout = sectionKeys(), nil
    local function list()
        local out, seen = {}, {}
        for _ = 1, get() do
            local key = WIRE_SECTIONS[get()]
            if key and known[key] and not seen[key] then
                out[#out + 1] = key
                seen[key] = true
            end
        end
        return out
    end
    local flags = get()
    local function has(bitValue) return math.floor(flags / bitValue) % 2 == 1 end
    local function size() return math.max(100, math.min(1000, get() * 256 + get())) end
    if flags > 0 then layout = {} end
    if has(1) then layout.order = list() end
    if has(2) then
        layout.hidden = {}
        for _, key in ipairs(list()) do layout.hidden[key] = true end
    end
    if has(4) then layout.width = size() end
    if has(8) then layout.height = size() end

    local values = {}
    while at <= #data do
        local n = get()
        local alpha = n >= 128
        local key = WIRE[n % 128]
        local group = type(key) == "table" and key
        local f = FIELDS[not group and key]
        -- (a field of a newer addon: it and all after it are unknown)
        if not (f or group) then break end
        local function plain(field)
            if field.kind == "choice" then return field.choices[get()] end
            if field.kind == "num" then return get() - 128 end
            return str()
        end
        local x
        if group then
            for _, k in ipairs(group) do values[k] = plain(FIELDS[k]) end
        elseif f.kind == "color" then
            local r, g, b = get(), get(), get()
            x = { r / 255, g / 255, b / 255, (alpha and get() or 255) / 255 }
        elseif f.kind == "flag" then
            x = not f.def
        else
            x = plain(f)
        end
        if f then values[f.key] = x end
    end
    return name, values, layout
end

local function unescape(s)
    return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

local function checksum(s)
    local h = 7
    for i = 1, #s do h = (h * 31 + s:byte(i)) % 16777216 end
    return ("%06x"):format(h)
end

local function read(f, s)
    if f.kind == "color" then
        local r, g, b, a = s:match("^(%x%x)(%x%x)(%x%x)(%x%x)$")
        if not r then return nil end
        return { tonumber(r, 16) / 255, tonumber(g, 16) / 255, tonumber(b, 16) / 255, tonumber(a, 16) / 255 }
    elseif f.kind == "num" then
        return s:match("^%-?%d+$") and tonumber(s) or nil
    elseif f.kind == "flag" then
        if s == "1" then return true elseif s == "0" then return false end
        return nil
    elseif f.kind == "font" or f.kind == "media" then
        return unescape(s)
    end
    return s
end

-- name, values, layout of a QTP1 body.
local function unpackText(name, body)
    local values = {}
    for key, s in body:gmatch("([%w_]+)=([^;]*)") do
        local f = FIELDS[key]
        if f then values[key] = read(f, s) end
    end
    local layout
    local known = sectionKeys()
    local function list(s)
        local out, seen = {}, {}
        for key in s:gmatch("%a+") do
            if known[key] and not seen[key] then
                out[#out + 1] = key
                seen[key] = true
            end
        end
        return out
    end
    for key, s in body:gmatch("@(%a+)=([^;]*)") do
        layout = layout or {}
        if key == "order" then
            layout.order = list(s)
        elseif key == "hidden" then
            layout.hidden = {}
            for _, k in ipairs(list(s)) do layout.hidden[k] = true end
        elseif key == "width" or key == "height" then
            local n = s:match("^%d+$") and tonumber(s)
            if n then layout[key] = math.max(100, math.min(1000, n)) end
        end
    end
    return unescape(name), values, layout
end

-- name, values, layout from a pasted code; else nil and why: "empty", "format", "version" (made by a newer
-- addon) or "damaged" (cut short or changed).
function Looks.Decode(code)
    if type(code) ~= "string" or code == "" then return nil, "empty" end
    if #code > Looks.CODE_MAX * 2 then return nil, "format" end
    code = code:gsub("%s+", "")
    if code == "" then return nil, "empty" end
    if #code > Looks.CODE_MAX then return nil, "format" end
    local ver, name, body, sum = code:match("^(QTP%d+)!([^!]*)!([^!]*)!(%x+)$")
    if not ver then
        return nil, code:match("^QTP%d+!") and "damaged" or "format"
    end
    if ver ~= VERSION and ver ~= "QTP1" then return nil, "version" end
    if checksum(name .. "!" .. body) ~= sum:lower() then return nil, "damaged" end
    local values, layout
    if ver == "QTP1" then
        name, values, layout = unpackText(name, body)
    else
        local data = fromBase64(body)
        local ok, a, b, c = pcall(unpackData, data or "")
        if not ok then return nil, "damaged" end
        name, values, layout = a, b, c
    end
    return Looks.CleanName(name), Looks.Clean(values), layout
end
