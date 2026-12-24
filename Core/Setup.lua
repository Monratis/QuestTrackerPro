-- Quest Tracker Pro: visual first-time setup guide. Each step pairs a live interactive preview or visual
-- illustration with concise switches that apply immediately to QuestTrackerProDB and the real tracker
-- (ns.QT_SettingChanged). Reopen any time via /qb setup or the button in settings.
local _, ns = ...
local L = ns.L

local FRAME_NAME = "QuestTrackerProSetup"
local W = 540
local PAD = 20
local INNER_W = W - 2 * PAD
local TITLE_H = 28
local COUNT_Y = -(TITLE_H + 10)
local DOTS_Y = -(TITLE_H + 36)
local TOP = TITLE_H + 58
local FOOT = 52
local ROW = 24
local LOGIN_DELAY = 4
local LOGO = "Interface\\AddOns\\QuestTrackerPro\\Logo.tga"
local TEX_WHITE = "Interface\\Buttons\\WHITE8X8"
local TEX_QUEST_AVAIL = "Interface\\GossipFrame\\AvailableQuestIcon"
local TEX_QUEST_TURNIN = "Interface\\GossipFrame\\ActiveQuestIcon"
local TEX_SKULL = "Interface\\TargetingFrame\\UI-TargetingFrame-Skull"
local TEX_STAR = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_1"
local TEX_PARTY = "Interface\\FriendsFrame\\UI-Toast-FriendOnlineIcon"
local TEX_ARROW = "Interface\\ChatFrame\\ChatFrameExpandArrow"
local TEX_GLOW = "Interface\\Buttons\\UI-ActionButton-Border"

local GOLD_R, GOLD_G, GOLD_B = 1, 0.82, 0
local MUTED_R, MUTED_G, MUTED_B = 0.62, 0.65, 0.72
local ACCENT_R, ACCENT_G, ACCENT_B = 1, 0.78, 0.28
local GREEN_R, GREEN_G, GREEN_B = 0.25, 0.90, 0.40

local win, step
local escAdded = false
local leaving = false

local function settings()
    return ns.InitDB().quests
end

local function currentAccent()
    if ns.Theme and ns.Theme.Resolve then
        local t = ns.Theme.Resolve()
        if t and t.accent then return t.accent[1], t.accent[2], t.accent[3] end
    end
    return ACCENT_R, ACCENT_G, ACCENT_B
end

local function Text(parent, template, r, g, b)
    local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlight")
    if r then fs:SetTextColor(r, g, b) end
    return fs
end

local function Para(p, text, template, r, g, b, gap)
    local fs = Text(p, template, r, g, b)
    fs:SetPoint("TOPLEFT", PAD, p.y)
    fs:SetWidth(INNER_W)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(true)
    fs:SetText(text)
    p.y = p.y - math.ceil(fs:GetStringHeight() or 12) - (gap or 10)
    return fs
end

local function Heading(p, text)
    p.y = p.y - 2
    Para(p, text, "GameFontNormal", GOLD_R, GOLD_G, GOLD_B, 6)
end

local function Refresh(p)
    for _, paint in ipairs(p.paints) do paint() end
end

local function IconTex(parent, path, size, layer)
    local t = parent:CreateTexture(nil, layer or "ARTWORK")
    t:SetSize(size, size)
    t:SetTexture(path)
    if type(path) == "string" and path:find("^Interface\\Icons\\") then
        t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    end
    return t
end

-- Dark rounded-look card with 1px border; SetState dims or highlights the border when toggled.
local function Card(parent, x, y, w, h, bgA)
    local f = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(w, h)
    f:SetPoint("TOPLEFT", x, y)
    if f.SetBackdrop then
        f:SetBackdrop({ bgFile = TEX_WHITE, edgeFile = TEX_WHITE, edgeSize = 1 })
        f:SetBackdropColor(0.06, 0.07, 0.09, bgA or 0.85)
        f:SetBackdropBorderColor(1, 1, 1, 0.12)
    end
    function f:SetState(on, r, g, b)
        self:SetAlpha(on and 1 or 0.38)
        if self.SetBackdropBorderColor then
            if on and r then
                self:SetBackdropBorderColor(r, g, b, 0.55)
            else
                self:SetBackdropBorderColor(1, 1, 1, on and 0.14 or 0.08)
            end
        end
    end
    return f
end

-- Compact colored pill badge.
local function Pill(parent, text, r, g, b)
    local f = CreateFrame("Frame", nil, parent)
    f.bg = f:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    f.label = Text(f, "GameFontHighlightSmall", r, g, b)
    f.label:SetPoint("CENTER", 0, 0)
    f.label:SetWordWrap(false)
    function f:SetPill(newText, nr, ng, nb)
        if newText ~= nil then self.label:SetText(newText) end
        local cr, cg, cb = nr or r, ng or g, nb or b
        self.bg:SetColorTexture(cr, cg, cb, 0.20)
        self.label:SetTextColor(cr, cg, cb)
        local tw = math.max(18, math.ceil(self.label:GetStringWidth() or 30))
        self:SetSize(tw + 12, 16)
    end
    f:SetPill(text, r, g, b)
    return f
end

-- Horizontal progress bar built from two textures.
local function MiniBar(parent, w, h, frac, r, g, b)
    local bg = parent:CreateTexture(nil, "BACKGROUND", nil, 2)
    bg:SetSize(w, h)
    bg:SetColorTexture(1, 1, 1, 0.10)
    local fill = parent:CreateTexture(nil, "ARTWORK")
    fill:SetSize(math.max(2, math.floor(w * frac)), h)
    fill:SetPoint("TOPLEFT", bg, "TOPLEFT")
    fill:SetColorTexture(r, g, b, 0.90)
    return bg, fill
end

-- Flat selectable tile (used for step dots and the Look step's theme grid).
local function Tile(parent, w, h, text)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    b.fill = b:CreateTexture(nil, "BACKGROUND")
    b.fill:SetAllPoints()
    b.hover = b:CreateTexture(nil, "HIGHLIGHT")
    b.hover:SetAllPoints()
    b.hover:SetColorTexture(1, 1, 1, 0.08)
    b.label = Text(b, "GameFontHighlightSmall")
    b.label:SetPoint("LEFT", 4, 0)
    b.label:SetPoint("RIGHT", -4, 0)
    b.label:SetWordWrap(false)
    b.label:SetText(text)
    function b:Paint(chosen, enabled)
        if chosen then
            local ar, ag, ab = currentAccent()
            self.fill:SetColorTexture(ar, ag, ab, 0.45)
            self.label:SetTextColor(1, 1, 1)
        else
            self.fill:SetColorTexture(0, 0, 0, 0.35)
            self.label:SetTextColor(MUTED_R, MUTED_G, MUTED_B)
        end
        self:SetAlpha(enabled == false and 0.4 or 1)
        self.hover:SetColorTexture(1, 1, 1, enabled == false and 0 or 0.08)
    end
    return b
end

-- Single-line compact switch; optional tooltip shows full description on hover.
local function CheckAt(p, key, label, tooltip, x, y, w, usable)
    local cb = ns.MakeCheck(p, x, y, label, function(self)
        if ns.QT_SettingChanged then
            ns.QT_SettingChanged(key, self:GetChecked() and true or false)
        else
            settings()[key] = self:GetChecked() and true or false
        end
        Refresh(p)
    end)
    cb.label:ClearAllPoints()
    cb.label:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    cb.label:SetWidth(w - 28)
    cb.label:SetJustifyH("LEFT")
    cb.label:SetWordWrap(false)
    if tooltip then
        cb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(label, 1, 0.82, 0)
            GameTooltip:AddLine(tooltip, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        cb:SetScript("OnLeave", ns.HideTooltip)
    end
    p.paints[#p.paints + 1] = function()
        local on = not usable or usable()
        cb:SetChecked(settings()[key] and true or false)
        cb:SetEnabled(on)
        cb.label:SetAlpha(on and 1 or 0.45)
    end
    return cb
end

-- Two-column grid of compact switches below a visual showcase.
local function CheckGrid(p, defs, cols)
    cols = cols or 2
    local gap = 12
    local cw = math.floor((INNER_W - (cols - 1) * gap) / cols)
    local startY = p.y
    for i, d in ipairs(defs) do
        local col = (i - 1) % cols
        local row = math.floor((i - 1) / cols)
        CheckAt(p, d[1], d[2], d[3], PAD - 4 + col * (cw + gap), startY - row * ROW, cw, d[4])
    end
    p.y = startY - math.ceil(#defs / cols) * ROW - 6
end

local function SetPvFont(fs, path, size, flags, shadow)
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

-- Reusable live themed mini-tracker preview (used on Tracker, Look, and Welcome). Drawn in the theme's own shape,
-- not only its colours: the zone (centred or left), a section label (upper case, centred, on a rule), the level as
-- plain coloured text, the objective's bullet (Minimal's star), a rounded bar and the hairline under a quest.
local PV_DOT = "Interface\\AddOns\\QuestTrackerPro\\Media\\Dot"
local function MiniTracker(parent, x, y, w, h, opts)
    opts = opts or {}
    local pv = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    pv:SetSize(w, h)
    pv:SetPoint("TOPLEFT", x, y)
    if pv.SetClipsChildren then pv:SetClipsChildren(true) end
    pv.band = pv:CreateTexture(nil, "BACKGROUND", nil, 1)
    pv.headLine = pv:CreateTexture(nil, "BORDER")
    pv.headLine:SetHeight(1)

    pv.title = Text(pv, "GameFontNormal")
    pv.title:SetWordWrap(false)
    pv.title:SetText(L.THEME_PREVIEW_ZONE)
    pv.count = Text(pv, "GameFontHighlightSmall")
    pv.count:SetText("(3/40)")

    pv.lockPill = Pill(pv, L.SU_MOCK_LOCKED, GOLD_R, GOLD_G, GOLD_B)

    pv.sec = Text(pv, "GameFontHighlightSmall")
    pv.sec:SetWordWrap(false)
    pv.secRule = pv:CreateTexture(nil, "BORDER")
    pv.secRule:SetHeight(1)

    pv.lvl1 = Text(pv, "GameFontHighlight")
    pv.lvl1:SetText("12")
    pv.q1 = Text(pv, "GameFontHighlight")
    pv.q1:SetJustifyH("LEFT")
    pv.q1:SetWordWrap(false)
    pv.q1:SetText(L.THEME_PREVIEW_Q1)
    pv.bullet = pv:CreateTexture(nil, "ARTWORK")
    pv.obj1 = Text(pv, "GameFontHighlightSmall")
    pv.obj1:SetJustifyH("LEFT")
    pv.obj1:SetWordWrap(false)
    pv.obj1:SetText(L.THEME_PREVIEW_OBJ)
    pv.barBg = pv:CreateTexture(nil, "BACKGROUND", nil, 2)
    pv.barFill = pv:CreateTexture(nil, "ARTWORK")
    pv.caps = {}
    for i = 1, 4 do
        pv.caps[i] = pv:CreateTexture(nil, i <= 2 and "BACKGROUND" or "ARTWORK", nil, i <= 2 and 2 or 0)
        pv.caps[i]:SetTexture(PV_DOT)
        pv.caps[i]:SetTexCoord(i % 2 == 1 and 0 or 0.5, i % 2 == 1 and 0.5 or 1, 0, 1)
    end
    pv.rule1 = pv:CreateTexture(nil, "BORDER")
    pv.rule1:SetHeight(1)

    pv.lvl2 = Text(pv, "GameFontHighlight")
    pv.lvl2:SetText("10")
    pv.q2 = Text(pv, "GameFontHighlight")
    pv.q2:SetJustifyH("LEFT")
    pv.q2:SetWordWrap(false)
    pv.q2:SetText(L.THEME_PREVIEW_Q2)
    pv.turnInPill = Pill(pv, L.SU_MOCK_TURNIN_FIRST, GREEN_R, GREEN_G, GREEN_B)

    function pv:Paint(themeId, scaleFont)
        local T = ns.Theme
        local pt = (T and T.Resolve) and T.Resolve(themeId, themeId ~= nil) or {
            bg = { 0.05, 0.06, 0.08, 0.90 },
            border = { 1, 1, 1, 0.16 },
            band = { 0.09, 0.10, 0.14, 0.95 },
            accent = { ACCENT_R, ACCENT_G, ACCENT_B },
            title = { 1, 0.85, 0.25 },
            dim = { MUTED_R, MUTED_G, MUTED_B },
            questTitle = { 1, 1, 1 },
            text = { 0.85, 0.87, 0.92 },
            done = { GREEN_R, GREEN_G, GREEN_B },
            barBg = { 1, 1, 1, 0.10 },
            font = { size = 12 },
            backdrop = { bgFile = TEX_WHITE, edgeFile = TEX_WHITE, edgeSize = 1, pad = 8, headerInset = 1 },
        }
        local bd = pt.backdrop or {}
        local hi = bd.headerInset or 1
        local pad = math.max(6, math.min(10, bd.pad or 8))
        local acc = pt.accent
        local centred = pt.header and pt.header.align == "center"
        local sec = pt.section or {}
        -- The window: the tracker over the world has the scene behind it, so the preview's panel is a little
        -- darker than the theme's own see-through one.
        if self.SetBackdrop then
            local edge = pt.trackerEdge ~= false and bd.edgeFile or nil
            self:SetBackdrop({ bgFile = TEX_WHITE, edgeFile = edge, edgeSize = edge and (bd.edgeSize or 1) or 0 })
            self:SetBackdropColor(pt.bg[1], pt.bg[2], pt.bg[3], math.max(0.75, pt.bg[4] or 0.75))
            if edge and self.SetBackdropBorderColor then
                self:SetBackdropBorderColor(pt.border[1], pt.border[2], pt.border[3], pt.border[4] or 1)
            end
        end
        self.band:ClearAllPoints()
        self.band:SetPoint("TOPLEFT", hi, -hi)
        self.band:SetPoint("TOPRIGHT", -hi, -hi)
        self.band:SetHeight(20)
        local band = pt.band or pt.bg
        self.band:SetColorTexture(band[1], band[2], band[3], band[4])
        self.headLine:ClearAllPoints()
        self.headLine:SetPoint("TOPLEFT", self.band, "BOTTOMLEFT")
        self.headLine:SetPoint("TOPRIGHT", self.band, "BOTTOMRIGHT")
        self.headLine:SetColorTexture(acc[1], acc[2], acc[3], pt.headerLineAlpha or 0.45)

        local f = pt.font or {}
        local base = scaleFont and math.max(9, math.min(14, (settings().fontSize or 13) - 2)) or 11
        SetPvFont(self.title, f.path, base + 1, f.flags, f.shadow)
        SetPvFont(self.count, f.path, base - 1, f.flags, f.shadow)
        SetPvFont(self.sec, f.path, base - 2, f.flags, f.shadow)
        SetPvFont(self.lvl1, f.path, base - 1, f.flags, f.shadow)
        SetPvFont(self.q1, f.path, base, f.flags, f.shadow)
        SetPvFont(self.obj1, f.path, base - 1, f.flags, f.shadow)
        SetPvFont(self.lvl2, f.path, base - 1, f.flags, f.shadow)
        SetPvFont(self.q2, f.path, base, f.flags, f.shadow)

        -- Title bar: the zone and its count, centred as one group or flush left.
        self.title:SetTextColor(pt.title[1], pt.title[2], pt.title[3])
        self.count:SetTextColor(pt.dim[1], pt.dim[2], pt.dim[3])
        local tw, cw = math.ceil(self.title:GetStringWidth() or 0), math.ceil(self.count:GetStringWidth() or 0)
        -- A narrow preview drops the count rather than cut the zone's name.
        local fits = tw + 4 + cw <= w - 2 * pad
        self.count:SetShown(fits)
        if not fits then cw = -4 end
        self.title:ClearAllPoints()
        self.title:SetPoint("LEFT", self.band, "LEFT",
            centred and math.max(pad, math.floor((w - tw - 4 - cw) / 2)) or pad, 0)
        self.count:ClearAllPoints()
        self.count:SetPoint("LEFT", self.title, "RIGHT", 4, 0)
        self.lockPill:ClearAllPoints()
        self.lockPill:SetPoint("RIGHT", self.band, "RIGHT", -pad, 0)
        self.lockPill:SetShown(opts.showLock == true and (settings().locked and true or false))

        -- Section label, then its rule.
        local label = L.THEME_PREVIEW_SEC .. " (2)"
        self.sec:SetText(sec.upper and label:upper() or label)
        local sc = sec.color == "dim" and pt.dim or acc
        self.sec:SetTextColor(sc[1], sc[2], sc[3])
        self.sec:ClearAllPoints()
        if sec.align == "center" then
            self.sec:SetPoint("TOP", self, "TOP", 0, -26)
        else
            self.sec:SetPoint("TOPLEFT", pad, -26)
        end
        self.secRule:ClearAllPoints()
        self.secRule:SetPoint("TOPLEFT", pad, -39)
        self.secRule:SetPoint("TOPRIGHT", -pad, -39)
        local rule = pt.rule or { acc[1], acc[2], acc[3], 0.3 }
        self.secRule:SetColorTexture(rule[1], rule[2], rule[3], rule[4] or 0.3)
        self.secRule:SetShown(sec.rule ~= false)

        -- First quest: the level as coloured text, the title, a bulleted objective, its bar, the hairline.
        local qy = -44
        self.lvl1:ClearAllPoints()
        self.lvl1:SetPoint("TOPLEFT", pad, qy)
        self.lvl1:SetTextColor(1, 0.82, 0)
        self.q1:ClearAllPoints()
        self.q1:SetPoint("TOPLEFT", pad + 18, qy)
        self.q1:SetPoint("RIGHT", -pad, 0)
        self.q1:SetTextColor(pt.questTitle[1], pt.questTitle[2], pt.questTitle[3])
        local oy = qy - base - 3
        local b = pt.bullet
        local bs = (b and b.size) or 5
        if b and b.tex then
            self.bullet:SetTexture(b.tex)
        else
            self.bullet:SetColorTexture(1, 1, 1, 1)
        end
        local bc = (b and b.color) or acc
        self.bullet:SetVertexColor(bc[1], bc[2], bc[3])
        self.bullet:SetSize(bs, bs)
        self.bullet:ClearAllPoints()
        self.bullet:SetPoint("CENTER", self, "TOPLEFT", pad + 12, oy - math.floor(base / 2))
        self.obj1:ClearAllPoints()
        self.obj1:SetPoint("TOPLEFT", pad + 18, oy)
        self.obj1:SetPoint("RIGHT", -pad, 0)
        local oc = pt.objective or pt.text
        self.obj1:SetTextColor(oc[1], oc[2], oc[3])

        local bar = pt.bar or {}
        local bh = math.max(2, math.min(4, bar.h or 3))
        local by = oy - base - 2
        local bx, bw = pad + 18, math.max(40, w - pad * 2 - 18)
        local fw = math.floor(bw * 0.375)
        local tc = pt.barBg
        local r = bar.round and bh / 2 or 0
        self.barBg:ClearAllPoints()
        self.barBg:SetPoint("TOPLEFT", bx + r, by)
        self.barBg:SetSize(bw - 2 * r, bh)
        self.barBg:SetColorTexture(tc[1], tc[2], tc[3], tc[4] or 0.2)
        self.barFill:ClearAllPoints()
        self.barFill:SetPoint("TOPLEFT", bx + r, by)
        self.barFill:SetSize(math.max(1, fw - 2 * r), bh)
        self.barFill:SetColorTexture(acc[1], acc[2], acc[3], 0.95)
        local caps = self.caps
        for i = 1, 4 do caps[i]:SetShown(r > 0) end
        if r > 0 then
            local function cap(t, cx, c, a)
                t:ClearAllPoints()
                t:SetPoint("TOPLEFT", self, "TOPLEFT", cx, by)
                t:SetSize(r, bh)
                t:SetVertexColor(c[1], c[2], c[3], a)
            end
            cap(caps[1], bx, tc, tc[4] or 0.2)
            cap(caps[2], bx + bw - r, tc, tc[4] or 0.2)
            cap(caps[3], bx, acc, 0.95)
            cap(caps[4], bx + fw - r, acc, 0.95)
        end
        local card = pt.card or {}
        local cb = card.border or rule
        self.rule1:ClearAllPoints()
        self.rule1:SetPoint("TOPLEFT", pad, by - bh - 4)
        self.rule1:SetPoint("TOPRIGHT", -pad, by - bh - 4)
        self.rule1:SetColorTexture(cb[1], cb[2], cb[3], cb[4] or 0.3)
        self.rule1:SetShown(card.rule and true or false)

        -- Second quest, ready to turn in.
        local q2y = by - bh - 9
        self.lvl2:ClearAllPoints()
        self.lvl2:SetPoint("TOPLEFT", pad, q2y)
        self.lvl2:SetTextColor(0.25, 0.75, 0.25)
        self.turnInPill:ClearAllPoints()
        self.turnInPill:SetPoint("TOPRIGHT", -pad, q2y + 1)
        self.turnInPill:SetShown(not opts.noTurnIn and (not opts.showTurnIn or (settings().turnInAdvice and true or false)))
        self.q2:ClearAllPoints()
        self.q2:SetPoint("TOPLEFT", pad + 18, q2y)
        if self.turnInPill:IsShown() then
            self.q2:SetPoint("RIGHT", self.turnInPill, "LEFT", -4, 0)
        else
            self.q2:SetPoint("RIGHT", -pad, 0)
        end
        self.q2:SetTextColor(pt.done[1], pt.done[2], pt.done[3])
    end
    return pv
end
ns.MiniTracker = MiniTracker -- the theme cards of the settings (PanelPictures.lua)

local function AddonLoaded(name)
    local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    if not loaded then return false end
    local ok, yes = pcall(loaded, name)
    return ok and yes and true or false
end

local function AddonState(name)
    if AddonLoaded(name) then return "active" end
    local info = (C_AddOns and C_AddOns.GetAddOnInfo) or GetAddOnInfo
    if info then
        local ok, found, _, _, _, reason = pcall(info, name)
        if ok and found and reason ~= "MISSING" then return "disabled" end
    end
    return "missing"
end

local function AddonIcon(folder, fallback)
    local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    if getMeta then
        local ok, tex = pcall(getMeta, folder, "IconTexture")
        if ok and type(tex) == "string" and tex ~= "" then return tex end
    end
    return fallback
end

---------------------------------------------------------------------------
-- The pages
---------------------------------------------------------------------------
local Pages = {}

-- 1. Welcome: hero banner + 3 visual preview cards showing what the addon looks like.
function Pages.welcome(p)
    local hero = Card(p, PAD, p.y, INNER_W, 56, 0.90)
    hero:SetState(true, ACCENT_R, ACCENT_G, ACCENT_B)
    local logo = IconTex(hero, LOGO, 38)
    logo:SetPoint("LEFT", 10, 0)
    local hTitle = Text(hero, "GameFontNormalLarge", GOLD_R, GOLD_G, GOLD_B)
    hTitle:SetPoint("TOPLEFT", logo, "TOPRIGHT", 10, -2)
    hTitle:SetText(L.TITLE)
    local hSub = Text(hero, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    hSub:SetPoint("TOPLEFT", hTitle, "BOTTOMLEFT", 0, -2)
    hSub:SetText(L.SU_WELCOME_NOTE)
    local live = Pill(hero, "QuestieDB", GREEN_R, GREEN_G, GREEN_B)
    live:SetPoint("RIGHT", -12, 0)
    p.y = p.y - 66

    local GAP = 10
    local CW = math.floor((INNER_W - 2 * GAP) / 3) -- three cards
    local CH = 168

    -- Card 1: Smart tracker mini-scene
    local c1 = Card(p, PAD, p.y, CW, CH)
    local c1Head = Text(c1, "GameFontNormal", GOLD_R, GOLD_G, GOLD_B)
    c1Head:SetPoint("TOPLEFT", 10, -10)
    c1Head:SetText(L.SU_CARD_TRACKER)
    local mini = MiniTracker(c1, 5, -30, CW - 10, 100, { noTurnIn = true }) -- no room for the pill here
    p.paints[#p.paints + 1] = function() mini:Paint() end
    local c1Sub = Text(c1, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    c1Sub:SetPoint("BOTTOMLEFT", 10, 8)
    c1Sub:SetPoint("BOTTOMRIGHT", -10, 8)
    c1Sub:SetJustifyH("LEFT")
    c1Sub:SetWordWrap(true)
    c1Sub:SetText(L.SU_CARD_TRACKER_SUB)

    -- Card 2: Big glowing item button + loot toast
    local c2 = Card(p, PAD + CW + GAP, p.y, CW, CH)
    local c2Head = Text(c2, "GameFontNormal", GOLD_R, GOLD_G, GOLD_B)
    c2Head:SetPoint("TOPLEFT", 10, -10)
    c2Head:SetText(L.SU_CARD_ITEMS)

    local slot = Card(c2, 12, -34, 34, 34, 0.95)
    local itemIcon = IconTex(slot, "Interface\\Icons\\INV_Misc_Herb_07", 28)
    itemIcon:SetPoint("CENTER")
    local glow = slot:CreateTexture(nil, "OVERLAY")
    glow:SetTexture(TEX_GLOW)
    glow:SetBlendMode("ADD")
    glow:SetSize(56, 56)
    glow:SetPoint("CENTER")
    glow:SetVertexColor(1, 0.82, 0.25, 0.85)
    local usePill = Pill(c2, L.SU_MOCK_USE_ITEM, GOLD_R, GOLD_G, GOLD_B)
    usePill:SetPoint("LEFT", slot, "RIGHT", 8, 0)

    local toast = Card(c2, 10, -76, CW - 20, 36, 0.95)
    local tIcon = IconTex(toast, "Interface\\Icons\\INV_Fabric_Linen_01", 22)
    tIcon:SetPoint("LEFT", 6, 0)
    local tTxt = Text(toast, "GameFontHighlightSmall")
    tTxt:SetPoint("TOPLEFT", tIcon, "TOPRIGHT", 6, -1)
    tTxt:SetText(L.SU_MOCK_TOAST_ITEM)
    local tSub = Text(toast, "GameFontHighlightSmall", GREEN_R, GREEN_G, GREEN_B)
    tSub:SetPoint("TOPLEFT", tTxt, "BOTTOMLEFT", 0, -1)
    tSub:SetText(L.SU_MOCK_TOAST_DELTA .. "  18%")

    local c2Sub = Text(c2, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    c2Sub:SetPoint("BOTTOMLEFT", 10, 8)
    c2Sub:SetPoint("BOTTOMRIGHT", -10, 8)
    c2Sub:SetJustifyH("LEFT")
    c2Sub:SetWordWrap(true)
    c2Sub:SetText(L.SU_CARD_ITEMS_SUB)

    -- Card 3: Party & dungeons
    local c3 = Card(p, PAD + 2 * (CW + GAP), p.y, CW, CH)
    local c3Head = Text(c3, "GameFontNormal", GOLD_R, GOLD_G, GOLD_B)
    c3Head:SetPoint("TOPLEFT", 10, -10)
    c3Head:SetText(L.SU_CARD_PARTY)

    local pBox = Card(c3, 10, -32, CW - 20, 44, 0.95)
    local pIcon = IconTex(pBox, TEX_PARTY, 14)
    pIcon:SetPoint("TOPLEFT", 7, -6)
    local pTxt = Text(pBox, "GameFontHighlightSmall", 0.55, 0.85, 1)
    pTxt:SetPoint("LEFT", pIcon, "RIGHT", 5, 0)
    pTxt:SetText("M: 5/8   T: 3/8")
    local pBar = MiniBar(pBox, CW - 36, 4, 0.62, 0.40, 0.78, 1)
    pBar:SetPoint("BOTTOMLEFT", 8, 8)

    local dBox = Card(c3, 10, -82, CW - 20, 30, 0.95)
    local skull = IconTex(dBox, TEX_SKULL, 16)
    skull:SetPoint("LEFT", 6, 0)
    local dPill = Pill(dBox, L.SU_MOCK_BOSS, 0.75, 0.52, 1)
    dPill:SetPoint("LEFT", skull, "RIGHT", 6, 0)

    local c3Sub = Text(c3, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    c3Sub:SetPoint("BOTTOMLEFT", 10, 8)
    c3Sub:SetPoint("BOTTOMRIGHT", -10, 8)
    c3Sub:SetJustifyH("LEFT")
    c3Sub:SetWordWrap(true)
    c3Sub:SetText(L.SU_CARD_PARTY_SUB)

    p.y = p.y - CH - 6
end

-- 3. The tracker: live mini-tracker + live mini-map preview on the left, 6 short switches on the right.
function Pages.tracker(p)
    local LW, RW = 250, INNER_W - 262
    local startY = p.y

    local mini = MiniTracker(p, PAD, startY, LW, 100, { showLock = true, showTurnIn = true })

    -- Live mini-map card under the mini-tracker
    local mapCard = Card(p, PAD, startY - 106, LW, 72, 0.92)
    local terrain = mapCard:CreateTexture(nil, "BACKGROUND", nil, 1)
    terrain:SetPoint("TOPLEFT", 4, -4)
    terrain:SetPoint("BOTTOMRIGHT", -4, 4)
    terrain:SetColorTexture(0.08, 0.16, 0.11, 0.9)

    local mapLbl = Text(mapCard, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    mapLbl:SetPoint("TOPLEFT", 8, -6)
    mapLbl:SetText(L.SU_MOCK_MAP)

    local areaBlob = mapCard:CreateTexture(nil, "ARTWORK")
    areaBlob:SetSize(64, 34)
    areaBlob:SetPoint("CENTER", -22, -4)
    areaBlob:SetColorTexture(0.95, 0.25, 0.22, 0.30)
    local areaEdge = mapCard:CreateTexture(nil, "BORDER")
    areaEdge:SetPoint("TOPLEFT", areaBlob, "TOPLEFT", -1, 1)
    areaEdge:SetPoint("BOTTOMRIGHT", areaBlob, "BOTTOMRIGHT", 1, -1)
    areaEdge:SetColorTexture(1, 0.35, 0.30, 0.70)

    local g1 = IconTex(mapCard, TEX_QUEST_AVAIL, 16)
    g1:SetPoint("CENTER", -42, -2)
    local g2 = IconTex(mapCard, TEX_QUEST_AVAIL, 16)
    g2:SetPoint("CENTER", 4, 8)

    -- Circular minimap inset on the right side of mapCard
    local mm = Card(mapCard, LW - 64, -8, 56, 56, 0.98)
    local mmBg = mm:CreateTexture(nil, "BACKGROUND", nil, 1)
    mmBg:SetAllPoints()
    mmBg:SetColorTexture(0.10, 0.20, 0.14, 0.95)
    local mmLbl = Text(mm, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    mmLbl:SetPoint("BOTTOM", 0, 3)
    mmLbl:SetText(L.SU_MOCK_MINIMAP)
    local mmPin = IconTex(mm, TEX_QUEST_AVAIL, 14)
    mmPin:SetPoint("CENTER", 0, 5)

    p.paints[#p.paints + 1] = function()
        local s = settings()
        mini:Paint()
        mini:SetAlpha(s.enabled and 1 or 0.35)
        areaBlob:SetShown(s.mapAreas and true or false)
        areaEdge:SetShown(s.mapAreas and true or false)
        g1:SetShown(s.questGivers and true or false)
        g2:SetShown(s.questGivers and true or false)
        local miniOn = (s.questGivers and s.questGiversMinimap) and true or false
        mmPin:SetShown(miniOn)
        mm:SetState(miniOn, GOLD_R, GOLD_G, GOLD_B)
    end

    local rx = PAD + LW + 10
    local defs = {
        { "enabled", L.SU_OPT_ENABLE, L.QT_ENABLE },
        { "locked", L.SU_OPT_LOCK, L.QT_LOCK },
        { "turnInAdvice", L.SU_OPT_TURNIN, L.QT_TURNIN_OPT },
        { "mapAreas", L.SU_OPT_MAP_AREAS, L.QT_MAP_AREAS },
        { "questGivers", L.SU_OPT_GIVERS, L.QT_GIVERS },
        { "questGiversMinimap", L.SU_OPT_GIVERS_MINI, L.QT_GIVERS_MINIMAP, function() return settings().questGivers end },
    }
    for i, d in ipairs(defs) do
        CheckAt(p, d[1], d[2], d[3], rx, startY - (i - 1) * (ROW + 3), RW, d[4])
    end
    p.y = startY - 186
end

-- 4. Quest items: 3 live visual cards above 2-column switches.
function Pages.items(p)
    local GAP = 10
    local CW = math.floor((INNER_W - 2 * GAP) / 3)
    local CH = 104
    local y = p.y

    -- Card A: Big button + usable alert
    local cA = Card(p, PAD, y, CW, CH)
    local alertPill = Pill(cA, L.SU_MOCK_USE_ITEM, GOLD_R, GOLD_G, GOLD_B)
    alertPill:SetPoint("TOP", 0, -10)
    local btnFrame = Card(cA, math.floor((CW - 40) / 2), -34, 40, 40, 0.96)
    local btnIcon = IconTex(btnFrame, "Interface\\Icons\\INV_Misc_Herb_07", 34)
    btnIcon:SetPoint("CENTER")
    local btnGlow = btnFrame:CreateTexture(nil, "OVERLAY")
    btnGlow:SetTexture(TEX_GLOW)
    btnGlow:SetBlendMode("ADD")
    btnGlow:SetSize(64, 64)
    btnGlow:SetPoint("CENTER")
    btnGlow:SetVertexColor(1, 0.82, 0.25, 0.9)
    local keyBadge = Pill(btnFrame, "F", 1, 1, 1)
    keyBadge:SetPoint("BOTTOMRIGHT", -2, 2)
    local cALbl = Text(cA, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    cALbl:SetPoint("BOTTOM", 0, 8)
    cALbl:SetText(L.SU_OPT_ITEM_BTN)

    -- Card B: Loot toast + hidden Blizzard text
    local cB = Card(p, PAD + CW + GAP, y, CW, CH)
    local toast = Card(cB, 8, -10, CW - 16, 42, 0.96)
    local tIcon = IconTex(toast, "Interface\\Icons\\INV_Fabric_Linen_01", 26)
    tIcon:SetPoint("LEFT", 6, 0)
    local tTitle = Text(toast, "GameFontHighlightSmall")
    tTitle:SetPoint("TOPLEFT", tIcon, "TOPRIGHT", 6, -1)
    tTitle:SetText(L.SU_MOCK_TOAST_ITEM)
    local tDelta = Text(toast, "GameFontHighlightSmall", GREEN_R, GREEN_G, GREEN_B)
    tDelta:SetPoint("TOPLEFT", tTitle, "BOTTOMLEFT", 0, -1)
    tDelta:SetText(L.SU_MOCK_TOAST_DELTA)
    local tBar = MiniBar(toast, CW - 60, 3, 0.3, ACCENT_R, ACCENT_G, ACCENT_B)
    tBar:SetPoint("BOTTOMLEFT", tIcon, "BOTTOMRIGHT", 6, -2)

    local blizzPill = Pill(cB, L.SU_MOCK_BLIZZ_HIDDEN, MUTED_R, MUTED_G, MUTED_B)
    blizzPill:SetPoint("TOP", toast, "BOTTOM", 0, -8)
    local cBLbl = Text(cB, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    cBLbl:SetPoint("BOTTOM", 0, 8)
    cBLbl:SetText(L.SU_OPT_LOOT_TOAST)

    -- Card C: Drop rate % + hints everywhere
    local cC = Card(p, PAD + 2 * (CW + GAP), y, CW, CH)
    local obj = Text(cC, "GameFontHighlightSmall")
    obj:SetPoint("TOPLEFT", 10, -12)
    obj:SetText(L.THEME_PREVIEW_OBJ)
    local arr = IconTex(cC, TEX_ARROW, 11)
    arr:SetPoint("TOPLEFT", 12, -32)
    local mob = Text(cC, "GameFontHighlightSmall", 0.55, 0.85, 1)
    mob:SetPoint("LEFT", arr, "RIGHT", 4, 0)
    mob:SetText(L.SU_MOCK_DROP_HINT)
    local dropPill = Pill(cC, "18%", GOLD_R, GOLD_G, GOLD_B)
    dropPill:SetPoint("TOPLEFT", 12, -50)
    local hintsPill = Pill(cC, L.SU_MOCK_HINTS_ALL, 0.55, 0.85, 1)
    hintsPill:SetPoint("LEFT", dropPill, "RIGHT", 6, 0)
    local cCLbl = Text(cC, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    cCLbl:SetPoint("BOTTOM", 0, 8)
    cCLbl:SetText(L.SU_OPT_DROP_RATES)

    p.paints[#p.paints + 1] = function()
        local s = settings()
        btnFrame:SetState(s.itemButton, GOLD_R, GOLD_G, GOLD_B)
        alertPill:SetAlpha(s.itemAlert and 1 or 0.25)
        cA:SetState(s.itemButton or s.itemAlert, GOLD_R, GOLD_G, GOLD_B)

        toast:SetState(s.lootToast, ACCENT_R, ACCENT_G, ACCENT_B)
        blizzPill:SetAlpha((s.lootToast and s.hideBlizzMsgs) and 1 or 0.25)
        cB:SetState(s.lootToast, ACCENT_R, ACCENT_G, ACCENT_B)

        dropPill:SetAlpha(s.dropRates and 1 or 0.25)
        hintsPill:SetAlpha(s.hintsEverywhere and 1 or 0.25)
        cC:SetState(s.dropRates or s.hintsEverywhere, 0.55, 0.85, 1)
    end

    p.y = y - CH - 12
    CheckGrid(p, {
        { "itemButton", L.SU_OPT_ITEM_BTN, L.QT_ITEM_BIG },
        { "itemAlert", L.SU_OPT_ITEM_ALERT, L.QT_ITEM_ALERT },
        { "lootToast", L.SU_OPT_LOOT_TOAST, L.QT_LOOT_TOAST },
        { "hideBlizzMsgs", L.SU_OPT_HIDE_BLIZZ, L.QT_HIDE_BLIZZ, function() return settings().lootToast end },
        { "dropRates", L.SU_OPT_DROP_RATES, L.QT_DROP_RATES },
        { "hintsEverywhere", L.SU_OPT_HINTS_ALL, L.QT_HINTS },
    })
end

-- 5. Autopilot: 3 visual flow cards above 2x2 switches.
function Pages.auto(p)
    local GAP = 10
    local CW = math.floor((INNER_W - 2 * GAP) / 3)
    local CH = 96
    local y = p.y

    -- Card 1: NPC ! -> ? + Shift skip
    local c1 = Card(p, PAD, y, CW, CH)
    local npcLbl = Text(c1, "GameFontNormal", GOLD_R, GOLD_G, GOLD_B)
    npcLbl:SetPoint("TOP", 0, -10)
    npcLbl:SetText(L.SU_MOCK_NPC)
    local qBang = IconTex(c1, TEX_QUEST_AVAIL, 22)
    qBang:SetPoint("CENTER", -28, 0)
    local arrow = IconTex(c1, TEX_ARROW, 14)
    arrow:SetPoint("CENTER", 0, 0)
    local qAsk = IconTex(c1, TEX_QUEST_TURNIN, 22)
    qAsk:SetPoint("CENTER", 28, 0)
    local shiftPill = Pill(c1, L.SU_MOCK_SHIFT, MUTED_R, MUTED_G, MUTED_B)
    shiftPill:SetPoint("BOTTOM", 0, 10)

    -- Card 2: Dungeon auto-share
    local c2 = Card(p, PAD + CW + GAP, y, CW, CH)
    local sSkull = IconTex(c2, TEX_SKULL, 22)
    sSkull:SetPoint("CENTER", -20, 8)
    local sParty = IconTex(c2, TEX_PARTY, 20)
    sParty:SetPoint("CENTER", 20, 8)
    local sPill = Pill(c2, L.SU_MOCK_SHARE, GREEN_R, GREEN_G, GREEN_B)
    sPill:SetPoint("BOTTOM", 0, 14)

    -- Card 3: Dungeon reminders
    local c3 = Card(p, PAD + 2 * (CW + GAP), y, CW, CH)
    local dIcon = IconTex(c3, "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01", 26)
    dIcon:SetPoint("TOP", 0, -12)
    local dPill = Pill(c3, L.SU_MOCK_BOSS, 0.78, 0.55, 1)
    dPill:SetPoint("BOTTOM", 0, 14)

    p.paints[#p.paints + 1] = function()
        local s = settings()
        qBang:SetAlpha(s.autoAccept and 1 or 0.25)
        qAsk:SetAlpha(s.autoTurnIn and 1 or 0.25)
        c1:SetState(s.autoAccept or s.autoTurnIn, GOLD_R, GOLD_G, GOLD_B)
        c2:SetState(s.autoShareDungeon, GREEN_R, GREEN_G, GREEN_B)
        c3:SetState(s.reminders, 0.78, 0.55, 1)
    end

    p.y = y - CH - 12
    CheckGrid(p, {
        { "autoAccept", L.SU_OPT_AUTO_ACCEPT, L.QT_AUTO_ACCEPT },
        { "autoTurnIn", L.SU_OPT_AUTO_TURNIN, L.QT_AUTO_TURNIN },
        { "autoShareDungeon", L.SU_OPT_AUTO_SHARE, L.QT_AUTO_SHARE_DUNGEON },
        { "reminders", L.SU_OPT_REMINDERS, L.QT_REMINDERS },
    })
end

-- 6. Group: 2x2 visual preview cards above 2-column switches.
function Pages.group(p)
    local GAP = 10
    local CW = math.floor((INNER_W - GAP) / 2)
    local CH = 52
    local y = p.y

    -- Card 1: Party progress + chat announce
    local c1 = Card(p, PAD, y, CW, CH)
    local pIco = IconTex(c1, TEX_PARTY, 16)
    pIco:SetPoint("TOPLEFT", 10, -9)
    local pNames = Text(c1, "GameFontHighlightSmall", 0.55, 0.85, 1)
    pNames:SetPoint("LEFT", pIco, "RIGHT", 6, 0)
    pNames:SetText("M: 5/8   T: 3/8")
    local annPill = Pill(c1, "Chat: 4/8!", GREEN_R, GREEN_G, GREEN_B)
    annPill:SetPoint("RIGHT", -10, 8)
    local pBar = MiniBar(c1, CW - 20, 4, 0.62, 0.40, 0.78, 1)
    pBar:SetPoint("BOTTOMLEFT", 10, 10)

    -- Card 2: Chat links + quest tooltips
    local c2 = Card(p, PAD + CW + GAP, y, CW, CH)
    local linkTxt = Text(c2, "GameFontHighlightSmall", GOLD_R, GOLD_G, GOLD_B)
    linkTxt:SetPoint("TOPLEFT", 10, -10)
    linkTxt:SetText(L.SU_MOCK_CHAT_LINK)
    local tipPill = Pill(c2, L.SU_MOCK_TOOLTIP, 0.55, 0.85, 1)
    tipPill:SetPoint("BOTTOMLEFT", 10, 8)

    -- Card 3: Plater quest mobs
    local c3 = Card(p, PAD, y - CH - 8, CW, CH)
    local plate = Card(c3, 10, -12, CW - 48, 22, 0.95)
    local pFill = plate:CreateTexture(nil, "BACKGROUND", nil, 1)
    pFill:SetPoint("TOPLEFT", 1, -1)
    pFill:SetPoint("BOTTOMRIGHT", -1, 1)
    pFill:SetColorTexture(0.75, 0.18, 0.16, 0.85)
    local pMob = Text(plate, "GameFontHighlightSmall")
    pMob:SetPoint("CENTER")
    pMob:SetText(L.SU_MOCK_DROP_HINT)
    local pBang = IconTex(c3, TEX_QUEST_AVAIL, 18)
    pBang:SetPoint("LEFT", plate, "RIGHT", 6, 0)
    local pCap = Text(c3, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    pCap:SetPoint("BOTTOMLEFT", 10, 4)
    pCap:SetText("Plater: " .. L.SU_MOCK_PLATER)

    -- Card 4: WWT wishlist boss
    local c4 = Card(p, PAD + CW + GAP, y - CH - 8, CW, CH)
    local wSkull = IconTex(c4, TEX_SKULL, 20)
    wSkull:SetPoint("LEFT", 10, 0)
    local wStar = IconTex(c4, TEX_STAR, 14)
    wStar:SetPoint("LEFT", wSkull, "RIGHT", 6, 0)
    local wPill = Pill(c4, L.SU_MOCK_WWT, GOLD_R, GOLD_G, GOLD_B)
    wPill:SetPoint("LEFT", wStar, "RIGHT", 6, 0)

    p.paints[#p.paints + 1] = function()
        local s = settings()
        pNames:SetAlpha(s.partyProgress and 1 or 0.3)
        annPill:SetAlpha(s.announceProgress and 1 or 0.25)
        c1:SetState(s.partyProgress or s.announceProgress, 0.55, 0.85, 1)

        linkTxt:SetAlpha(s.questLinks and 1 or 0.3)
        tipPill:SetAlpha(s.questTooltips and 1 or 0.25)
        c2:SetState(s.questLinks or s.questTooltips, GOLD_R, GOLD_G, GOLD_B)

        local hasPlater = AddonLoaded("Plater")
        c3:SetState(hasPlater and s.plater, 0.90, 0.35, 0.30)
        local hasWWT = type(_G.WhoWonThatAPI) == "table"
        c4:SetState(hasWWT and s.wwtIntegration, GOLD_R, GOLD_G, GOLD_B)
    end

    p.y = y - 2 * CH - 20
    CheckGrid(p, {
        { "partyProgress", L.SU_OPT_PARTY, L.QT_PARTY_OPT },
        { "announceProgress", L.SU_OPT_ANNOUNCE, L.QT_ANNOUNCE_OPT },
        { "questLinks", L.SU_OPT_LINKS, L.QT_LINKS_OPT },
        { "questTooltips", L.SU_OPT_TOOLTIPS, L.QT_TOOLTIPS_OPT },
        { "plater", L.SU_OPT_PLATER, L.QT_PLATER_OPT, function() return AddonLoaded("Plater") end },
        { "wwtIntegration", L.SU_OPT_WWT, L.QT_WWT_OPT, function() return type(_G.WhoWonThatAPI) == "table" end },
    })
end

-- 7. Dungeon Map: mock GPS window on the left, switches on the right, and where the floor maps come from.
local function OpenMapPresent()
    return type(_G.OpenMap) == "table" or AddonLoaded("OpenMap")
end

function Pages.dungeon(p)
    local LW, RW = 250, INNER_W - 262
    local startY = p.y

    local gps = Card(p, PAD, startY, LW, 112, 0.92)
    local banner = Pill(gps, L.SU_DM_MOCK_NEXT, GOLD_R, GOLD_G, GOLD_B)
    banner:SetPoint("TOPLEFT", 10, -10)
    local terrain = gps:CreateTexture(nil, "BACKGROUND", nil, 1)
    terrain:SetPoint("TOPLEFT", 6, -34)
    terrain:SetPoint("BOTTOMRIGHT", -6, 6)
    terrain:SetColorTexture(0.10, 0.10, 0.14, 0.95)
    local route = {}
    local pts = { { 30, -78 }, { 80, -62 }, { 135, -70 }, { 190, -52 }, { 225, -70 } }
    for i, pt in ipairs(pts) do
        local dot = gps:CreateTexture(nil, "ARTWORK")
        dot:SetSize(i % 2 == 1 and 14 or 8, i % 2 == 1 and 14 or 8)
        dot:SetPoint("CENTER", gps, "TOPLEFT", pt[1], pt[2])
        dot:SetColorTexture(1, 0.78, 0.28, 0.9)
        route[#route + 1] = dot
    end
    local skull = IconTex(gps, TEX_SKULL, 16)
    skull:SetPoint("CENTER", gps, "TOPLEFT", 225, -70)
    local me = IconTex(gps, TEX_ARROW, 12)
    me:SetPoint("CENTER", gps, "TOPLEFT", 80, -62)

    local rx = PAD + LW + 10
    CheckAt(p, "easyTank", L.SU_DM_OPT_ENABLE, L.OPT_ET_ENABLE_TIP, rx, startY, RW)
    CheckAt(p, "easyTankGPS", L.SU_DM_OPT_GPS, L.OPT_ET_GPS_TIP, rx, startY - (ROW + 3), RW,
        function() return settings().easyTank end)
    CheckAt(p, "easyTankOpenMap", L.SU_DM_OPT_OPENMAP, L.OPT_ET_OPENMAP_TIP, rx, startY - 2 * (ROW + 3), RW,
        function() return settings().easyTank and OpenMapPresent() end)
    local needOM = Text(p, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    needOM:SetPoint("TOPLEFT", rx + 26, startY - 3 * (ROW + 3) + 2)
    needOM:SetText(L.SU_DM_OPENMAP_OFF)

    p.y = startY - 122
    local art = Para(p, "", "GameFontHighlightSmall", 1, 1, 1, 6)
    art:SetHeight(30)
    p.y = p.y - 24

    p.paints[#p.paints + 1] = function()
        local on = settings().easyTank and true or false
        gps:SetState(on, GOLD_R, GOLD_G, GOLD_B)
        needOM:SetShown(not OpenMapPresent())
        art:SetText(OpenMapPresent() and L.SU_DM_ART_OPENMAP or L.SU_DM_ART_GAME)
    end
end

-- 2. Look: two showcase cards (Auto = default, Minimal), each a live mini-tracker in that theme; click to pick.
-- Colours, font and borders live in /qb > Appearance.
local LOOK_PICKS = {
    { id = "auto", sub = "SU_LOOK_AUTO_SUB" },
    { id = "minimal", sub = "SU_LOOK_MINIMAL_SUB" },
}

function Pages.look(p)
    local T = ns.Theme
    if T and T.Resolve then
        local GAP = 10
        local CW = math.floor((INNER_W - (#LOOK_PICKS - 1) * GAP) / #LOOK_PICKS)
        local PV_H = 100
        local CH = PV_H + 44
        local startY = p.y
        for i, pick in ipairs(LOOK_PICKS) do
            local card = CreateFrame("Button", nil, p, BackdropTemplateMixin and "BackdropTemplate" or nil)
            card:SetSize(CW, CH)
            card:SetPoint("TOPLEFT", PAD + (i - 1) * (CW + GAP), startY)
            if card.SetBackdrop then
                card:SetBackdrop({ bgFile = TEX_WHITE, edgeFile = TEX_WHITE, edgeSize = 2 })
            end
            local hl = card:CreateTexture(nil, "HIGHLIGHT")
            hl:SetPoint("TOPLEFT", 2, -2)
            hl:SetPoint("BOTTOMRIGHT", -2, 2)
            hl:SetColorTexture(1, 1, 1, 0.06)

            local pv = MiniTracker(card, 5, -5, CW - 10, PV_H, { noTurnIn = true })
            local name = Text(card, "GameFontNormal")
            name:SetPoint("TOPLEFT", pv, "BOTTOMLEFT", 1, -5)
            name:SetJustifyH("LEFT")
            name:SetText((T.CardLabel and T.CardLabel(pick.id)) or T.ThemeLabel(pick.id))
            local tag = Pill(card, L.SU_LOOK_DEFAULT, GREEN_R, GREEN_G, GREEN_B)
            tag:SetPoint("LEFT", name, "RIGHT", 6, 0)
            tag:SetShown(pick.id == "auto")
            local check = IconTex(card, "Interface\\Buttons\\UI-CheckBox-Check", 20, "OVERLAY")
            check:SetPoint("TOPRIGHT", pv, "BOTTOMRIGHT", 2, -1)
            local sub = Text(card, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
            sub:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, -3)
            sub:SetPoint("RIGHT", -6, 0)
            sub:SetJustifyH("LEFT")
            sub:SetWordWrap(false)

            card.setupTheme, card.check = pick.id, check
            card:SetScript("OnClick", function()
                settings().theme = pick.id
                T.NotifyChange()
                Refresh(p)
            end)
            card:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(T.ThemeLabel(pick.id), 1, 1, 1)
                GameTooltip:AddLine(sub:GetText(), MUTED_R, MUTED_G, MUTED_B, true)
                GameTooltip:Show()
            end)
            card:SetScript("OnLeave", ns.HideTooltip)

            p.paints[#p.paints + 1] = function()
                local chosen = (settings().theme or "auto") == pick.id
                pv:Paint(pick.id, true)
                -- With no UI addon to follow, Auto is Minimal: say so, as the two previews are the same.
                local uiId = T.DetectUI and T.DetectUI()
                sub:SetText((pick.id == "auto" and uiId == "minimal") and L.SU_LOOK_AUTO_NONE or L[pick.sub])
                check:SetShown(chosen)
                if card.SetBackdropColor then
                    card:SetBackdropColor(0.06, 0.07, 0.09, chosen and 0.95 or 0.6)
                    if chosen then
                        local ar, ag, ab = currentAccent()
                        card:SetBackdropBorderColor(ar, ag, ab, 0.9)
                    else
                        card:SetBackdropBorderColor(1, 1, 1, 0.10)
                    end
                end
            end
        end
        p.y = startY - CH - 10

        local current = Text(p, "GameFontHighlightSmall", GOLD_R, GOLD_G, GOLD_B)
        current:SetPoint("TOPLEFT", PAD, p.y)
        current:SetWidth(INNER_W)
        current:SetJustifyH("LEFT")
        current:SetWordWrap(false)
        p.y = p.y - 18
        p.paints[#p.paints + 1] = function()
            local id = settings().theme or "auto"
            local listed = false
            for _, pick in ipairs(LOOK_PICKS) do
                if pick.id == id then listed = true end
            end
            current:SetText(listed and "" or L.SU_LOOK_CURRENT:format(T.ThemeLabel(id)))
        end
        Para(p, L.SU_LOOK_THEMES_MORE, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B, 12)
    end

    local size = Text(p, "GameFontHighlight")
    size:SetPoint("TOPLEFT", PAD, p.y - 4)
    local smaller = ns.MakeButton(p, "-", 28)
    smaller:SetPoint("LEFT", size, "RIGHT", 10, 0)
    local bigger = ns.MakeButton(p, "+", 28)
    bigger:SetPoint("LEFT", smaller, "RIGHT", 4, 0)
    local more = Text(p, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    more:SetPoint("LEFT", bigger, "RIGHT", 14, 0)
    more:SetText(L.SU_LOOK_MORE)

    local function Resize(delta)
        if ns.QT_ChangeFontSize then ns.QT_ChangeFontSize(delta) end
        Refresh(p)
    end
    smaller:SetScript("OnClick", function() Resize(-1) end)
    bigger:SetScript("OnClick", function() Resize(1) end)
    p.paints[#p.paints + 1] = function()
        size:SetText(L.QT_FONT_SIZE:format(settings().fontSize or 13))
    end
    p.y = p.y - 28
end

-- 8. Addons: 2-column visual addon cards with WoW icons and status pills.
local ADDONS = {
    { folder = "Questie", name = "Questie", text = "SU_ADDON_QUESTIE", icon = TEX_QUEST_AVAIL },
    { folder = "TomTom", name = "TomTom", text = "SU_ADDON_TOMTOM", icon = "Interface\\Icons\\INV_Misc_Map_01", recommend = true },
    { folder = "Pawn", name = "Pawn", text = "SU_ADDON_PAWN", icon = "Interface\\Icons\\INV_Chest_Plate06", recommend = true },
    { folder = "GearQuestForever", name = "GearQuest Forever", text = "SU_ADDON_GEARQUEST", icon = "Interface\\Icons\\INV_Sword_04" },
    { folder = "ForeverDungeonJournal", name = "Forever Dungeon Journal", text = "SU_ADDON_FDJ", icon = TEX_SKULL },
    { folder = "WhoWonThat", name = "Monra - Who Won That", text = "SU_ADDON_WWT", icon = TEX_STAR, recommend = true },
    { folder = "Plater", name = "Plater", text = "SU_ADDON_PLATER", icon = "Interface\\Icons\\Ability_DualWield" },
    { folder = "OpenMap", name = "OpenMap", text = "SU_ADDON_OPENMAP", icon = "Interface\\Icons\\INV_Misc_Map02", recommend = true },
    { folder = "DungeonNav", name = "Dungeon Maps Navigation", text = "SU_ADDON_DUNGEONNAV", icon = "Interface\\Icons\\INV_Misc_Map_01" },
}

local function AddonCards(p, list)
    local GAP = 10
    local CW = math.floor((INNER_W - GAP) / 2)
    local CH = 38
    local startY = p.y
    for i, item in ipairs(list) do
        local a, state = item[1], item[2]
        local col = (i - 1) % 2
        local row = math.floor((i - 1) / 2)
        local c = Card(p, PAD + col * (CW + GAP), startY - row * (CH + 6), CW, CH)
        local ico = IconTex(c, AddonIcon(a.folder, a.icon), 24)
        ico:SetPoint("LEFT", 8, 0)
        local stText = state == "active" and L.SU_ACTIVE or state == "disabled" and L.SU_DISABLED or L.SU_MISSING
        local st = Text(c, "GameFontHighlightSmall")
        st:SetPoint("RIGHT", -8, 0)
        st:SetText(stText)
        local nm = Text(c, "GameFontHighlight")
        nm:SetPoint("TOPLEFT", ico, "TOPRIGHT", 8, -2)
        nm:SetPoint("RIGHT", st, "LEFT", -6, 0)
        nm:SetJustifyH("LEFT")
        nm:SetWordWrap(false)
        nm:SetText(a.name)
        local sub = Text(c, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
        sub:SetPoint("TOPLEFT", nm, "BOTTOMLEFT", 0, -1)
        sub:SetPoint("RIGHT", st, "LEFT", -6, 0)
        sub:SetJustifyH("LEFT")
        sub:SetWordWrap(false)
        sub:SetText(L[a.text])
        if state == "active" then
            c:SetState(true, GREEN_R, GREEN_G, GREEN_B)
        elseif state == "disabled" then
            c:SetState(true, GOLD_R, GOLD_G, GOLD_B)
        else
            c:SetState(false)
        end
    end
    p.y = startY - math.ceil(#list / 2) * (CH + 6) - 4
end

function Pages.addons(p)
    local found, missing = {}, {}
    for _, a in ipairs(ADDONS) do
        local state = AddonState(a.folder)
        if state ~= "missing" then found[#found + 1] = { a, state } end
        if a.recommend and state == "missing" then missing[#missing + 1] = { a, "missing" } end
    end
    Heading(p, L.SU_ADDONS_FOUND)
    if #found == 0 then
        Para(p, L.SU_ADDONS_NONE, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B, 8)
    else
        AddonCards(p, found)
    end
    if ns.Conflicts and ns.Conflicts.Any and ns.Conflicts.Any() then
        if ns.Conflicts.Undecided and ns.Conflicts.Undecided() > 0 then
            Para(p, L.SU_CONFLICT_NOTE, "GameFontNormal", ACCENT_R, ACCENT_G, ACCENT_B, 6)
        end
        local shared = ns.MakeButton(p, L.CF_OPEN, INNER_W)
        shared:SetPoint("TOPLEFT", PAD, p.y)
        shared:SetScript("OnClick", function() ns.Conflicts.Open() end)
        p.y = p.y - 30
    end
    if #missing > 0 then
        Heading(p, L.SU_ADDONS_RECOMMEND)
        AddonCards(p, missing)
    end
end

-- 9. Done: 2x2 visual shortcut cards with icons instead of bullet text.
function Pages.done(p)
    local GAP = 10
    local CW = math.floor((INNER_W - GAP) / 2)
    local CH = 60
    local startY = p.y

    local shortcuts = {
        { minimap = true, title = L.SU_DONE_MINIMAP, sub = L.SU_DONE_MINIMAP_SUB },
        { icon = "Interface\\Icons\\INV_Misc_Gear_01", title = "/qb", sub = L.SU_DONE_QTP_SUB },
        { icon = "Interface\\Icons\\INV_Misc_Map_01", title = "/qb toggle", sub = L.SU_DONE_MQT_SUB },
        { icon = "Interface\\Icons\\INV_Misc_Bag_08", title = "/qb clean", sub = L.SU_DONE_CLEAN_SUB },
        { icon = "Interface\\Icons\\INV_Misc_Map02", title = "/dm", sub = L.SU_DONE_DM_SUB },
        { icon = "Interface\\Icons\\INV_Misc_Book_09", title = "/qb setup", sub = L.SU_DONE_SETUP_SUB },
    }
    for i, s in ipairs(shortcuts) do
        local col = (i - 1) % 2
        local row = math.floor((i - 1) / 2)
        local c = Card(p, PAD + col * (CW + GAP), startY - row * (CH + 10), CW, CH)
        c:SetState(true, ACCENT_R, ACCENT_G, ACCENT_B)
        if s.minimap then
            local bg = c:CreateTexture(nil, "BACKGROUND", nil, 1)
            bg:SetSize(28, 28)
            bg:SetPoint("LEFT", 12, 0)
            bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
            local ico = IconTex(c, LOGO, 20)
            ico:SetPoint("CENTER", bg, "CENTER")
            local ring = c:CreateTexture(nil, "OVERLAY")
            ring:SetSize(46, 46)
            ring:SetPoint("TOPLEFT", bg, "TOPLEFT", -7, 7)
            ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
        else
            local ico = IconTex(c, s.icon, 30)
            ico:SetPoint("LEFT", 12, 0)
        end
        local ttl = Text(c, "GameFontNormal", GOLD_R, GOLD_G, GOLD_B)
        ttl:SetPoint("TOPLEFT", 54, -13)
        ttl:SetText(s.title)
        local sub = Text(c, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
        sub:SetPoint("TOPLEFT", ttl, "BOTTOMLEFT", 0, -4)
        sub:SetPoint("RIGHT", -10, 0)
        sub:SetJustifyH("LEFT")
        sub:SetText(s.sub)
    end
    p.y = startY - 3 * CH - 24
    Para(p, L.SU_TIP_AGAIN, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
end

-- Who scores gear: asked only when Pawn or GearQuest is there (else it is our own weights).
function Pages.scoring(p)
    local A = ns.Auction
    for _, engine in ipairs(A.Engines()) do
        local button = ns.MakeButton(p, engine.name, INNER_W)
        button:SetPoint("TOPLEFT", PAD, p.y)
        button:SetScript("OnClick", function()
            A.SetEngine(engine.id)
            Refresh(p)
        end)
        p.y = p.y - 30
        Para(p, L["SU_SCORE_" .. engine.id:upper()], "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B, 12)
        p.paints[#p.paints + 1] = function()
            local current
            if A.AsGlobal then current = A.AsGlobal(A.Engine) else current = A.Engine() end
            button:SetText(current and current.id == engine.id and L.SU_SCORE_PICKED:format(engine.name) or engine.name)
        end
    end
end

-- the steps: page, title, short 1-line tagline
local STEPS = {
    { "welcome", "SU_WELCOME_TITLE", "SU_WELCOME_INTRO" },
    -- The look comes first after the welcome: every page after it is shown in the look picked.
    { "look", "SU_LOOK_TITLE", "SU_LOOK_INTRO" },
    { "tracker", "SU_TRACKER_TITLE", "SU_TRACKER_INTRO" },
    { "items", "SU_ITEMS_TITLE", "SU_ITEMS_INTRO" },
    { "scoring", "SU_SCORE_TITLE", "SU_SCORE_INTRO" },
    { "auto", "SU_AUTO_TITLE", "SU_AUTO_INTRO" },
    { "group", "SU_GROUP_TITLE", "SU_GROUP_INTRO" },
    { "dungeon", "SU_DM_TITLE", "SU_DM_INTRO" },
    { "addons", "SU_ADDONS_TITLE", "SU_ADDONS_INTRO" },
    { "done", "SU_DONE_TITLE", "SU_DONE_INTRO" },
}

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------
local steps = STEPS -- the steps this time (set as the window is built)

local function stepsNow()
    local A, out = ns.Auction, {}
    local ask = A and A.HasScoringAddon and A.HasScoringAddon()
    for _, s in ipairs(STEPS) do
        if s[1] ~= "scoring" or ask then out[#out + 1] = s end
    end
    return out
end

local function MakeDots(f)
    local SIZE, span = 20, 310
    local first = -span / 2
    local spacing = span / (#steps - 1)
    -- (on a frame of its own: a UI skin fades the textures of the window itself)
    local rail = CreateFrame("Frame", nil, f)
    rail:SetAllPoints()
    local line = rail:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(ACCENT_R, ACCENT_G, ACCENT_B, 0.35)
    line:SetHeight(1)
    line:SetPoint("LEFT", f, "TOP", first, DOTS_Y)
    line:SetPoint("RIGHT", f, "TOP", first + span, DOTS_Y)
    f.dotLine = line
    f.dots = {}
    for i, s in ipairs(steps) do
        local d = Tile(f, SIZE, SIZE, tostring(i))
        d.label:SetJustifyH("CENTER")
        local bg = d:CreateTexture(nil, "BACKGROUND", nil, -1)
        bg:SetAllPoints()
        bg:SetColorTexture(0.05, 0.05, 0.06, 1)
        d:SetFrameLevel(f:GetFrameLevel() + 5)
        d:SetPoint("CENTER", f, "TOP", first + (i - 1) * spacing, DOTS_Y)
        d:SetScript("OnClick", function() f:Go(i) end)
        d:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(L[s[2]], 1, 1, 1)
            GameTooltip:Show()
        end)
        d:SetScript("OnLeave", ns.HideTooltip)
        f.dots[i] = d
    end
end

local function MakePage(f, s)
    local p = CreateFrame("Frame", nil, f)
    p:SetPoint("TOPLEFT", 0, -TOP)
    p:SetSize(W, 10)
    p.paints, p.y = {}, 0
    Para(p, L[s[2]], "GameFontNormalLarge", GOLD_R, GOLD_G, GOLD_B, 4)
    Para(p, L[s[3]], "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B, 12)
    Pages[s[1]](p)
    p:SetHeight(-p.y)
    p:Hide()
    return p
end

local function Build()
    local f = CreateFrame("Frame", FRAME_NAME, UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(W, 400)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 50)
    if MonraScale then MonraScale.Register(f, { fit = true }) end
    f:Hide()

    local title = Text(f, "GameFontHighlight")
    title:SetPoint("TOP", 8, -5)
    title:SetText(L.TITLE .. " - " .. L.SU_TITLE)
    local mark = CreateFrame("Frame", nil, f) -- (a UI skin fades the textures of the window itself)
    mark:SetAllPoints()
    local logo = IconTex(mark, LOGO, 16)
    logo:SetPoint("RIGHT", title, "LEFT", -6, 0)

    f.count = Text(f, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    f.count:SetPoint("TOP", 0, COUNT_Y)
    steps = stepsNow()
    MakeDots(f)

    f.pages = {}
    local tallest = 0
    for i, s in ipairs(steps) do
        f.pages[i] = MakePage(f, s)
        tallest = math.max(tallest, f.pages[i]:GetHeight())
    end
    f:SetHeight(TOP + tallest + FOOT)

    f.back = ns.MakeButton(f, L.SU_BACK, 90)
    f.back:SetPoint("BOTTOMLEFT", PAD - 6, 16)
    f.back:SetScript("OnClick", function() f:Go(step - 1) end)
    f.next = ns.MakeButton(f, L.SU_NEXT, 110)
    f.next:SetPoint("BOTTOMRIGHT", -(PAD - 6), 16)
    f.next:SetScript("OnClick", function()
        if step < #steps then f:Go(step + 1) else f:Hide() end
    end)
    f.skip = ns.MakeButton(f, L.SU_SKIP, 90)
    f.skip:SetPoint("RIGHT", f.next, "LEFT", -8, 0)
    f.skip:SetScript("OnClick", function() f:Hide() end)

    function f:Go(n)
        step = math.max(1, math.min(#steps, n))
        for i, p in ipairs(self.pages) do
            p:SetShown(i == step)
            if i == step then Refresh(p) end
        end
        local ar, ag, ab = currentAccent()
        self.dotLine:SetColorTexture(ar, ag, ab, 0.35)
        for i, d in ipairs(self.dots) do d:Paint(i <= step, true) end
        self.count:SetText(L.SU_STEP:format(step, #steps))
        self.back:SetEnabled(step > 1)
        self.skip:SetShown(step < #steps)
        self.next:SetText(step < #steps and L.SU_NEXT or L.SU_FINISH)
    end

    f:SetScript("OnHide", function()
        if leaving then return end
        ns.InitDB().setupDone = true
        -- Shared features nobody picked yet: the shared window asks once the guide is out of the way (its
        -- login question waits while Conflicts.lua's Busy says the guide is open or pending).
    end)
    if f.CloseButton then
        f.CloseButton:HookScript("OnClick", function()
            ns.InitDB().setupDone = true
        end)
    end
    if ns.Theme and ns.Theme.RegisterDialog then
        ns.Theme.RegisterDialog(f, { close = f.CloseButton, inset = f.Inset })
    end
    if ns.PadWindow then ns.PadWindow(f, { onTab = function(delta) f:Go(step + delta) end }) end
    return f
end

local function Show()
    if not ns.InitDB() then return end
    local panel = _G.SettingsPanel
    if panel and panel:IsShown() and HideUIPanel and not (InCombatLockdown and InCombatLockdown()) then
        pcall(HideUIPanel, panel)
    end
    local options = _G.QuestTrackerProOptionsFrame
    if options and options:IsShown() then options:Hide() end
    if not win then
        win = Build()
        if type(UISpecialFrames) == "table" and not escAdded then
            table.insert(UISpecialFrames, FRAME_NAME)
            escAdded = true
        end
    end
    win:Go(1)
    win:Show()
    win:Raise()
end

local function ShowSetupSoon()
    if not (C_Timer and C_Timer.After) then
        Show()
        return
    end
    C_Timer.After(LOGIN_DELAY, function()
        if ns.InitDB().setupDone or (win and win:IsShown()) then return end
        if (InCombatLockdown and InCombatLockdown()) or (_G.MonraGuideOpen and _G.MonraGuideOpen()) then
            ShowSetupSoon()
            return
        end
        Show()
    end)
end

local watcher = CreateFrame("Frame")
watcher:RegisterEvent("PLAYER_LOGOUT")
watcher:SetScript("OnEvent", function()
    leaving = true
end)

-- ===== shared with the other files =====
ns.ShowSetup, ns.ShowSetupSoon = Show, ShowSetupSoon
