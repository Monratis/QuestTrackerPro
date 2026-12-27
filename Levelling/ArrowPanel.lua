-- Quest Tracker Pro: the waypoint arrow pinned to the tracker's side (arrowAttached).
--
-- Closed: a small card - the arrow, what to do, how far. Opened (the arrow in its header bar, as the tracker's own):
-- wider, the arrow with its texts beside it, and under them the route's next steps (Route.Steps): the one the arrow
-- leads to lit, a click on another sends the arrow there first (Arrow.Pin). The arrow itself is Arrow.lua's frame,
-- laid into the card (Arrow.Layout): one arrow, one logic, two looks.
--
-- It wears the tracker's own look (QT.skin: the same window, header bar and accent line; the tracker's fonts and
-- colours), so it fits every theme, and fades with the tracker. It stands on the side of the tracker with more room
-- (the item tab's and the tooltips' side), under the item tab when that shows, and follows the tracker when it is
-- dragged. With the tracker hidden or the option off, the arrow floats as before. In an instance or on a taxi the
-- arrow hides, and the card with it.
--
-- Cost: nothing without a target. The card is drawn when the arrow's state changes (Arrow.OnState, folded into one
-- call a frame) and, opened, on quest log changes at most twice a second; the rows are pooled. A one-second check
-- of the side while it shows.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError or not ns.Arrow or not QT.look then return end

local AP = {}
ns.ArrowPanel = AP

local A = ns.Arrow
local W_CLOSED, W_OPEN = 156, 236
local PAD = 8
local ARROW_CLOSED, ARROW_OPEN = 44, 38
local ROWS = 8
local GAP = -1           -- against the tracker: the two edges are one line
local GAP_PAINTED = 12   -- the painted look has no edges: the two inks stand a little apart
local MEDIA = "Interface\\AddOns\\QuestTrackerPro\\Media\\"

local panel, head, rowsBox, rows = nil, nil, nil, {}
local side
local shownSig, rowsSig
local sideTicker
local laidOpen           -- the layout the arrow is in: true opened, false closed, nil floating (anything else: redo)
local hooked             -- the tracker frame whose show, hide and fade the card follows

local function settings()
    return QT.settings and QT.settings() or {}
end

local function tracker()
    return _G.QuestTrackerProFrame
end

local function isOpen()
    return settings().arrowPanelOpen == true
end

local function look()
    return QT.look()
end

-- The size of a font object of the tracker's (the theme's font size setting moves it).
local function fontSize(name)
    local f = _G[name]
    local size
    if f then _, size = f:GetFont() end
    return size or 12
end

local function rowHeight()
    return math.floor(fontSize(QT.fonts.text) * 2 + (look().painted and 14 or 9))
end

local function kindColor(kind)
    local C = look()
    if kind == "take" then return C.shop or { 1, 0.76, 0.3 } end
    if kind == "turnin" then return C.done end
    if kind == "repair" then return { 1, 0.45, 0.4 } end
    return C.accent
end

local function kindWord(kind)
    if kind == "take" then return L.PANEL_TAKE end
    if kind == "turnin" then return L.PANEL_TURNIN end
    if kind == "repair" then return L.PANEL_REPAIR end
    return L.PANEL_DO
end

local function hex(c)
    return ("%02x%02x%02x"):format(math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5),
        math.floor(c[3] * 255 + 0.5))
end

local function questName(id)
    return (C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id))
        or (QT.field and QT.db and QT.field(QT.db.Quest, id, "name")) or ("#" .. id)
end

-- The first objective still open of the step's quest ("Prospector's Pick: 2/5"), else the step's place.
local function detail(step)
    if step.kind == "obj" then
        local q = step.quests[1]
        local objs = q and C_QuestLog and C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(q)
        if type(objs) == "table" then
            for _, o in ipairs(objs) do
                if o.text and o.text ~= "" and not o.finished then return o.text end
            end
        end
    end
    return step.label
end

---------------------------------------------------------------------------
-- The painted look (C.painted): no window and no rules - a stroke of ink under the title, under the arrow's block
-- and under each step (as under each quest of the tracker), gold behind the title and the step the arrow leads to,
-- the step numbers in the tracker's medals. Every part is put back as it was under the other looks.
---------------------------------------------------------------------------
-- A stroke of ink on parent over the region, a little wider than it (the stroke's ends fade out).
local function inkUnder(tex, region, up, down, alpha, flip)
    look().paintInk(tex, alpha, flip)
    tex:ClearAllPoints()
    tex:SetPoint("TOPLEFT", region, "TOPLEFT", -10, up)
    tex:SetPoint("BOTTOMRIGHT", region, "BOTTOMRIGHT", 18, -down)
    tex:Show()
end

local function paintRowLook(r, c, current)
    local painted = look().painted
    local x = painted and PAD + 26 or PAD + 14
    r.name:SetPoint("TOPLEFT", r, "TOPLEFT", x, painted and -6 or -4)
    r.num:ClearAllPoints()
    if not painted then
        r.num:SetPoint("TOPLEFT", r, "TOPLEFT", PAD, -4)
        if r.ink then
            r.ink:Hide()
            r.gold:Hide()
            r.medal:Hide()
            r.medalBg:Hide()
        end
        return
    end
    if not r.ink then
        -- (the ink lies on the box, under every row: a row's ink never covers its neighbour's text)
        r.ink = rowsBox:CreateTexture(nil, "BACKGROUND")
        r.gold = r:CreateTexture(nil, "BACKGROUND")
        r.medalBg = r:CreateTexture(nil, "ARTWORK", nil, 1)
        r.medalBg:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")
        r.medalBg:SetVertexColor(0.047, 0.039, 0.035, 0.95)
        r.medalBg:SetSize(16, 16)
        r.medalBg:SetPoint("CENTER", r, "TOPLEFT", PAD + 9, -15)
        r.medal = r:CreateTexture(nil, "ARTWORK", nil, 2)
        r.medal:SetTexture(MEDIA .. "Medal.tga")
        if r.medal.SetDesaturated then r.medal:SetDesaturated(true) end
        r.medal:SetSize(22, 22)
        r.medal:SetPoint("CENTER", r.medalBg, "CENTER", 0, 0)
    end
    inkUnder(r.ink, r, 2, 2, 0.90, r.index % 2 == 0)
    look().paintGold(r.gold, 0.5)
    r.gold:ClearAllPoints()
    r.gold:SetPoint("TOPLEFT", r, "TOPLEFT", x - 14, 0)
    r.gold:SetPoint("BOTTOMRIGHT", r, "BOTTOMRIGHT", -12, 2)
    r.gold:SetShown(current)
    r.num:SetPoint("CENTER", r.medalBg, "CENTER", 0, 0)
    r.medal:SetVertexColor(c[1], c[2], c[3])
    r.medal:Show()
    r.medalBg:Show()
end

-- The title bar: painted, the title stands at the left with its count, as the tracker's section titles.
local function paintHead(open, count)
    local C = look()
    local painted = C.painted
    head.text:ClearAllPoints()
    if painted then
        head.text:SetPoint("LEFT", head, "LEFT", PAD, 0)
    else
        head.text:SetPoint("LEFT", head.count, "RIGHT", 4, 0)
    end
    head.text:SetPoint("RIGHT", head.detach, "LEFT", -3, 0)
    head.text:SetJustifyH(painted and "LEFT" or "CENTER")
    local n = open and count > 0 and count or nil
    if painted and n then head.text:SetText(("%s (%d)"):format(head.title, n)) else head.text:SetText(head.title) end
    head.count:SetText(not painted and n and tostring(n) or "")
    head.line:SetShown(not painted)
    local fc = painted and C.text or C.dim
    head.fold:SetVertexColor(fc[1], fc[2], fc[3])
    head.detach.paint(painted and C.text or C.dim)
    if not painted then
        if panel.headInk then
            panel.headInk:Hide()
            panel.blockInk:Hide()
        end
        return
    end
    if not panel.headInk then
        panel.headInk = panel:CreateTexture(nil, "BACKGROUND", nil, -6)
        panel.blockInk = panel:CreateTexture(nil, "BACKGROUND", nil, -7)
    end
    -- (one stroke per part here, not the one big one QT.skin lays under a whole window)
    if panel.ink then panel.ink:Hide() end
    inkUnder(panel.headInk, head, 3, 3, 0.95)
    if head.gold then
        head.gold:ClearAllPoints()
        head.gold:SetPoint("TOPLEFT", head, "TOPLEFT", -6, 2)
        head.gold:SetPoint("BOTTOMLEFT", head, "BOTTOMLEFT", -6, -2)
        head.gold:SetWidth(math.min(head:GetWidth() - 30, math.ceil(head.text:GetStringWidth()) + 80))
    end
end

---------------------------------------------------------------------------
-- The card
---------------------------------------------------------------------------
local function paintRow(r, step, current)
    local C = look()
    local c = kindColor(step.kind)
    r.step = step
    r.num:SetTextColor(c[1], c[2], c[3])
    local name = step.kind == "repair" and (step.urgent and L.PANEL_REPAIR_NAME or L.PANEL_WORN_NAME) or questName(step.quests[1])
    if #step.quests > 1 then name = L.ARROW_MORE:format(name, #step.quests - 1) end
    r.name:SetText(name)
    local d = detail(step)
    local word = "|cff" .. hex(c) .. kindWord(step.kind) .. "|r"
    local sub = d and d ~= "" and (word .. "  " .. d) or word
    -- (quests handed in at the same stop as the objective: named after it, in the turn-in colour)
    if step.kind == "obj" and step.turnins then
        local turn = {}
        for _, q in ipairs(step.turnins) do
            if not (step.doing and step.doing[q]) then turn[#turn + 1] = q end
        end
        if turn[1] then
            local tn = questName(turn[1])
            if #turn > 1 then tn = L.ARROW_MORE:format(tn, #turn - 1) end
            sub = sub .. "  |cff" .. hex(kindColor("turnin")) .. kindWord("turnin") .. "|r " .. tn
        end
    end
    if step.with then sub = L.ARROW_WITH:format(sub, step.with) end
    r.sub:SetText(sub)
    local t = step.skipped and C.dim or (current and (C.questTitle or C.title) or C.text)
    r.name:SetTextColor(t[1], t[2], t[3])
    r:SetAlpha(step.skipped and 0.55 or 1)
    local s = (C.painted and current) and C.text or C.dim -- (the dim grey is lost on the gold stroke)
    r.sub:SetTextColor(s[1], s[2], s[3])
    r.lit:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.10)
    r.bar:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.95)
    r.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4] or 0.06)
    r.lit:SetShown(current and not C.painted)
    r.bar:SetShown(current and not C.painted)
    paintRowLook(r, c, current)
    r:Show()
end

local function placeRow(r, i, h)
    r:SetHeight(h)
    r:ClearAllPoints()
    r:SetPoint("TOPLEFT", rowsBox, "TOPLEFT", 0, -(i - 1) * h)
    r:SetPoint("TOPRIGHT", rowsBox, "TOPRIGHT", 0, -(i - 1) * h)
end

local function makeRow(i)
    local font = QT.fonts.text
    local r = CreateFrame("Button", nil, rowsBox)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r.lit = r:CreateTexture(nil, "BACKGROUND")
    r.lit:SetAllPoints()
    r.bar = r:CreateTexture(nil, "BORDER")
    r.bar:SetPoint("TOPLEFT", 0, -2)
    r.bar:SetPoint("BOTTOMLEFT", 0, 2)
    r.bar:SetWidth(2)
    r.hl = r:CreateTexture(nil, "HIGHLIGHT")
    r.hl:SetAllPoints()
    r.num = r:CreateFontString(nil, "OVERLAY", font)
    r.num:SetPoint("TOPLEFT", r, "TOPLEFT", PAD, -4)
    r.num:SetJustifyH("LEFT")
    r.num:SetText(i)
    r.index = i
    r.name = r:CreateFontString(nil, "OVERLAY", font)
    r.name:SetPoint("TOPLEFT", r, "TOPLEFT", PAD + 14, -4)
    r.name:SetPoint("RIGHT", r, "RIGHT", -PAD, 0)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)
    r.sub = r:CreateFontString(nil, "OVERLAY", font)
    r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -1)
    r.sub:SetPoint("RIGHT", r, "RIGHT", -PAD, 0)
    r.sub:SetJustifyH("LEFT")
    r.sub:SetWordWrap(false)
    r:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            if self.step then AP.Menu(self, self.step) end
            return
        end
        local step = self.step
        if not step then return end
        if IsShiftKeyDown() then
            A.Pin(step.key)
            return
        end
        -- (the arrow goes there, and the quest's window opens; a stop of several: the one handed in first)
        local id = step.turnins and step.turnins[1] or step.quests and step.quests[1]
        local show = ns.TrackerShare and ns.TrackerShare.showDetails
        local closed
        if id and show then
            GameTooltip:Hide()
            closed = show(id)
        end
        A.Pin(step.key, closed)
    end)
    r:SetScript("OnEnter", function(self)
        local step = self.step
        if not step then return end
        GameTooltip:SetOwner(self, side == "left" and "ANCHOR_LEFT" or "ANCHOR_RIGHT")
        local c = kindColor(step.kind)
        GameTooltip:AddLine(kindWord(step.kind) .. (step.label and (": " .. step.label) or ""), c[1], c[2], c[3])
        local isTurn = {}
        for _, q in ipairs(step.turnins or {}) do
            if step.kind ~= "turnin" and not (step.doing and step.doing[q]) then isTurn[q] = true end
        end
        for _, q in ipairs(step.quests) do
            if isTurn[q] then
                local tc = kindColor("turnin")
                GameTooltip:AddLine(kindWord("turnin") .. ": " .. questName(q), tc[1], tc[2], tc[3])
            else
                GameTooltip:AddLine(questName(q), 1, 1, 1)
            end
        end
        if step.with then GameTooltip:AddLine(L.PANEL_WITH:format(step.with), 0.55, 0.76, 1) end
        if step.skipped then GameTooltip:AddLine(L.PANEL_SKIPPED, 0.6, 0.6, 0.6) end
        GameTooltip:AddLine(L.PANEL_ROW_HINT, 0.6, 0.8, 1, true)
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rows[i] = r
    return r
end

---------------------------------------------------------------------------
-- A step's menu (right-click on its row): skip it or take it back, abandon its quests. Drawn in the tracker's look.
---------------------------------------------------------------------------
local menu
local MENU_W, ITEM_H = 190, 20

local function menuItem(i)
    local b = menu.items[i]
    if b then return b end
    b = CreateFrame("Button", nil, menu)
    b:SetHeight(ITEM_H)
    b.hl = b:CreateTexture(nil, "HIGHLIGHT")
    b.hl:SetAllPoints()
    b.text = b:CreateFontString(nil, "OVERLAY", QT.fonts.text)
    b.text:SetPoint("LEFT", PAD, 0)
    b.text:SetPoint("RIGHT", -PAD, 0)
    b.text:SetJustifyH("LEFT")
    b.text:SetWordWrap(false)
    b:SetScript("OnClick", function(self)
        menu:Hide()
        if self.fn then self.fn() end
    end)
    menu.items[i] = b
    return b
end

local function buildMenu()
    if menu then return end
    menu = CreateFrame("Frame", "QuestTrackerProStepMenu", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    menu:SetFrameStrata("DIALOG")
    menu:SetClampedToScreen(true)
    menu:EnableMouse(true)
    menu:Hide()
    menu.items = {}
    menu.title = menu:CreateFontString(nil, "OVERLAY", QT.fonts.text)
    menu.title:SetPoint("TOPLEFT", PAD, -6)
    menu.title:SetPoint("TOPRIGHT", -PAD, -6)
    menu.title:SetJustifyH("LEFT")
    menu.title:SetWordWrap(false)
    -- (Escape closes it; a click anywhere else too)
    if UISpecialFrames then table.insert(UISpecialFrames, "QuestTrackerProStepMenu") end
    if ns.PadWindow then ns.PadWindow(menu) end
    menu:RegisterEvent("GLOBAL_MOUSE_DOWN")
    menu:SetScript("OnEvent", function(self)
        if self:IsShown() and not self:IsMouseOver() then self:Hide() end
    end)
end

-- The menu of a step, by its row: { text, fn, color } items.
function AP.Menu(owner, step)
    buildMenu()
    local C = look()
    local list = {}
    if step.skipped then
        list[#list + 1] = { text = L.PANEL_MENU_UNSKIP, fn = function() A.Skip(step.key, false) end }
    else
        list[#list + 1] = { text = L.PANEL_MENU_SKIP, fn = function() A.Skip(step.key, true) end }
    end
    -- (only quests in the log can be abandoned: a quest to take is not there yet)
    for _, q in ipairs(step.quests or {}) do
        if QT.onQuest and QT.onQuest(q) and QT.abandon then
            list[#list + 1] = { text = L.PANEL_MENU_ABANDON:format(questName(q)), color = { 1, 0.45, 0.4 },
                fn = function() QT.abandon(q) end }
        end
    end
    local t = C.title or C.text
    menu.title:SetText(step.kind == "repair" and (step.urgent and L.PANEL_REPAIR_NAME or L.PANEL_WORN_NAME)
        or questName(step.quests and step.quests[1]))
    menu.title:SetTextColor(t[1], t[2], t[3])
    local top = 6 + math.ceil(menu.title:GetStringHeight()) + 4
    for i, it in ipairs(list) do
        local b = menuItem(i)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", 1, -(top + (i - 1) * ITEM_H))
        b:SetPoint("TOPRIGHT", -1, -(top + (i - 1) * ITEM_H))
        b.text:SetText(it.text)
        local c = it.color or C.text
        b.text:SetTextColor(c[1], c[2], c[3])
        b.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], math.max(0.12, C.hover[4] or 0.06))
        b.fn = it.fn
        b:Show()
    end
    for i = #list + 1, #menu.items do menu.items[i]:Hide() end
    menu:SetSize(MENU_W, top + #list * ITEM_H + 6)
    QT.skin(menu)
    -- (a menu over the game: the theme's colours, but solid, with an edge, so it stands out from the world)
    menu:SetBackdropColor(C.bg[1], C.bg[2], C.bg[3], 0.95)
    local solid = C.border or C.accent
    if menu.qtpShaped then
        ns.Shapes.Recolor(menu, { C.bg[1], C.bg[2], C.bg[3], 0.95 },
            { solid[1], solid[2], solid[3], math.max(0.6, solid[4] or 1) })
    end
    if menu.SetBackdropBorderColor then
        local e = C.border or C.accent
        menu:SetBackdropBorderColor(e[1], e[2], e[3], math.max(0.6, e[4] or 1))
    end
    menu:ClearAllPoints()
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    if MonraScale then
        menu:SetScale(MonraScale.Get())
        scale = scale * MonraScale.Get()
    end
    menu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale - 4, y / scale + 4)
    menu:Show()
    GameTooltip:Hide()
end

local function build()
    if panel then return end
    panel = CreateFrame("Frame", "QuestTrackerProArrowPanel", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    panel:SetSize(W_CLOSED, 120)
    panel:EnableMouse(true)
    panel:SetClampedToScreen(true)
    panel:Hide()
    if ns.PadWindow then ns.PadWindow(panel, { beside = true, hint = false }) end
    -- The header bar, drawn as the tracker's (QT.skin): its band, the accent line under it, its font.
    head = CreateFrame("Button", nil, panel)
    head:RegisterForClicks("LeftButtonUp")
    head.band = head:CreateTexture(nil, "BACKGROUND")
    head.band:SetAllPoints()
    head.hl = head:CreateTexture(nil, "HIGHLIGHT")
    head.hl:SetAllPoints()
    head.line = head:CreateTexture(nil, "BORDER")
    head.line:SetPoint("BOTTOMLEFT")
    head.line:SetPoint("BOTTOMRIGHT")
    head.line:SetHeight(1)
    head.fold = head:CreateTexture(nil, "ARTWORK")
    head.fold:SetSize(12, 12)
    head.fold:SetPoint("RIGHT", -PAD + 2, 0)
    head.count = head:CreateFontString(nil, "OVERLAY", QT.fonts.text)
    head.count:SetPoint("LEFT", PAD - 2, 0)
    head.count:SetJustifyH("LEFT")
    head.text = head:CreateFontString(nil, "OVERLAY", QT.fonts.head)
    head.text:SetPoint("LEFT", head.count, "RIGHT", 4, 0)
    -- Takes the arrow off the tracker: it floats then, and is dragged where wanted.
    head.detach = CreateFrame("Button", nil, head)
    head.detach:SetSize(16, 16)
    head.detach:SetPoint("RIGHT", head.fold, "LEFT", -3, 0)
    head.detach.paint = ns.DockGlyph(head.detach)
    head.detach:SetScript("OnEnter", function(self)
        self.paint(look().accent)
        GameTooltip:SetOwner(self, side == "left" and "ANCHOR_LEFT" or "ANCHOR_RIGHT")
        GameTooltip:SetText(L.PANEL_DETACH)
        GameTooltip:Show()
    end)
    head.detach:SetScript("OnLeave", function(self)
        local C = look()
        self.paint(C.painted and C.text or C.dim)
        GameTooltip:Hide()
    end)
    head.detach:SetScript("OnClick", function()
        GameTooltip:Hide()
        if ns.TrackerShare.C.settingChanged then ns.TrackerShare.C.settingChanged("arrowAttached", false) end
    end)
    head.text:SetWordWrap(false)
    -- A click on the bar opens or closes the route's steps (as the tracker's bar folds it).
    head:SetScript("OnClick", function()
        settings().arrowPanelOpen = not isOpen()
        AP.Refresh(true)
    end)
    head:SetScript("OnEnter", function(self)
        local C = look()
        head.fold:SetVertexColor(C.accent[1], C.accent[2], C.accent[3])
        GameTooltip:SetOwner(self, side == "left" and "ANCHOR_LEFT" or "ANCHOR_RIGHT")
        GameTooltip:AddLine(isOpen() and L.PANEL_CLOSE or L.PANEL_OPEN)
        GameTooltip:Show()
    end)
    head:SetScript("OnLeave", function()
        local C = look()
        local c = C.painted and C.text or C.dim
        head.fold:SetVertexColor(c[1], c[2], c[3])
        GameTooltip:Hide()
    end)
    panel.sep = panel:CreateTexture(nil, "BORDER")
    panel.sep:SetHeight(1)
    rowsBox = CreateFrame("Frame", nil, panel)
    -- (the steps fade in when opened)
    rowsBox.fade = rowsBox:CreateAnimationGroup()
    local a = rowsBox.fade:CreateAnimation("Alpha")
    a:SetFromAlpha(0)
    a:SetToAlpha(1)
    a:SetDuration(0.18)
    a:SetSmoothing("OUT")
    panel:SetScript("OnHide", function()
        if A.SyncJumpButton then A.SyncJumpButton() end
    end)
end

-- The tracker's look on the card: its window, its header bar, its colours.
local function paintCard()
    local C = look()
    local hi = (C.backdrop and C.backdrop.headerInset) or 1
    local hh = QT.headerHeight()
    head:ClearAllPoints()
    head:SetPoint("TOPLEFT", hi, -hi)
    head:SetPoint("TOPRIGHT", -hi, -hi)
    head:SetHeight(hh - hi)
    QT.skin(panel, head)
    head.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4] or 0.06)
    head.fold:SetTexture(C.arrow or "Interface\\ChatFrame\\ChatFrameExpandArrow")
    head.count:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
    local t = C.title or C.text
    head.text:SetTextColor(t[1], t[2], t[3])
    local r = C.rule or C.border
    panel.sep:SetColorTexture(r[1], r[2], r[3], r[4] or 0.3)
end

---------------------------------------------------------------------------
-- Where it stands
---------------------------------------------------------------------------
local function attachedNow()
    local s = settings()
    local f = tracker()
    return s.arrowAttached ~= false and s.enabled ~= false and f ~= nil and f:IsShown()
end

-- The card follows the tracker: shown and hidden with it, faded with it.
local function hookTracker(f)
    if hooked == f then return end
    hooked = f
    -- (a moment later: the tracker's own show or hide finishes first)
    f:HookScript("OnShow", function() C_Timer.After(0, function() AP.Refresh(true) end) end)
    f:HookScript("OnHide", function() C_Timer.After(0, function() AP.Refresh(true) end) end)
    hooksecurefunc(f, "SetAlpha", function(_, a)
        if panel then panel:SetAlpha(a) end
        if A.SyncJumpButton then A.SyncJumpButton() end
    end)
end

-- Beside the tracker, top to top (under the item tab when it shows); the side with more room.
function AP.Anchor()
    if not panel then return end
    local f = tracker()
    if not f then return end
    local was = side
    side = QT.sideFor and QT.sideFor() or "left"
    -- (moved to the other side by the item tab's call: drawn again there, the arrow's tooltip side too)
    if was and was ~= side and panel:IsShown() then
        C_Timer.After(0, function() AP.Refresh(true) end)
    end
    local tabH = QT.useTabHeight and QT.useTabHeight()
    local y = tabH and -(tabH + 6) or 0
    local gap = look().painted and GAP_PAINTED or GAP
    panel:ClearAllPoints()
    if side == "left" then
        panel:SetPoint("TOPRIGHT", f, "TOPLEFT", -gap, y)
    else
        panel:SetPoint("TOPLEFT", f, "TOPRIGHT", gap, y)
    end
    panel:SetFrameStrata(f:GetFrameStrata())
    panel:SetFrameLevel(f:GetFrameLevel() + 2)
    panel:SetScale(f:GetEffectiveScale() / UIParent:GetEffectiveScale())
    panel:SetAlpha(f:GetAlpha())
    if A.SyncJumpButton then A.SyncJumpButton() end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
-- Minimum room for two lines of the title and one line of distance (keeps a steady height while walking,
-- growing smoothly whenever wrapped text needs more space).
local function textHeight()
    return math.floor(fontSize(QT.fonts.title) * 2.25 + 5 + fontSize(QT.fonts.text) * 1.15 + 2)
end

local function cardSig(open, target, jumpWay, textH, steps)
    return (open and "o" or "c") .. ":" .. tostring(target.key) .. ":" .. tostring(target.title)
        .. ":" .. tostring(jumpWay and jumpWay.key or "") .. ":" .. tostring(textH) .. ":" .. #steps
        .. ":" .. (ns.Route and ns.Route.StepsGen and ns.Route.StepsGen() or "")
end

local function layoutArrow(open)
    if laidOpen == open then return end
    laidOpen = open
    local C = look()
    local hh = QT.headerHeight()
    local t = C.questTitle or C.title
    if open then
        A.Layout({ frame = panel, side = side, size = ARROW_OPEN, point = "TOPLEFT", x = PAD - 2, y = -(hh + 6),
            textBeside = true, textW = W_OPEN - ARROW_OPEN - PAD * 2 - 6, justify = "LEFT",
            fontObj1 = QT.fonts.title, fontObj2 = QT.fonts.text, title = t, dim = C.dim })
    else
        A.Layout({ frame = panel, side = side, size = ARROW_CLOSED, point = "TOP", y = -(hh + 6),
            textW = W_CLOSED - PAD * 2, justify = "CENTER",
            fontObj1 = QT.fonts.title, fontObj2 = QT.fonts.text, title = t, dim = C.dim })
    end
end

local function floatArrow()
    if laidOpen == nil then return end
    laidOpen = nil
    A.Layout(nil)
end

local function stopSideCheck()
    if sideTicker then
        sideTicker:Cancel()
        sideTicker = nil
    end
end

-- the card stands beside the tracker at its size
if MonraScale then MonraScale.OnChanged(function() AP.Anchor() end) end

function AP.Refresh(force)
    local f = tracker()
    if f then hookTracker(f) end
    if not attachedNow() then
        if panel then panel:Hide() end
        stopSideCheck()
        floatArrow()
        return
    end
    build()
    local target, showing = A.State()
    if not (target and showing) then
        panel:Hide()
        stopSideCheck()
        -- (the arrow stays laid in the card, hidden with it)
        if laidOpen == nil then layoutArrow(isOpen()) end
        return
    end
    local open = isOpen()
    -- (the route's steps only while the route leads the arrow: a click on one must have somewhere to go)
    local steps = open and A.RouteOn() and ns.Route and ns.Route.Steps
        and ns.Route.Steps(settings().routePickups ~= false, A.Skipped and A.Skipped(), ROWS) or {}
    -- (the same picture as last time: only the rows' progress may have moved)
    local jumpWay = A.Jump and A.Jump()
    local textH = A.TextHeight and A.TextHeight() or 0
    local sig = cardSig(open, target, jumpWay, textH, steps)
    if not force and sig == shownSig and panel:IsShown() then
        if open then AP.RefreshRows(steps, target) end
        return
    end
    paintCard()
    AP.Anchor()
    if force then laidOpen = "redo" end
    layoutArrow(open)
    textH = A.TextHeight and A.TextHeight() or 0
    shownSig = cardSig(open, target, jumpWay, textH, steps)
    local hh = QT.headerHeight()
    panel:SetWidth(open and W_OPEN or W_CLOSED)
    -- The bar: what the arrow leads to; opened, how many steps.
    head.title = target.auto and L.PANEL_NEXT or L.PANEL_WAYPOINT
    paintHead(open, #steps)
    -- (the arrow in the bar: down while open, right while closed - as the tracker's)
    head.fold:SetRotation(open and (-math.pi / 2) or 0)
    local th = math.max(textHeight(), textH)
    local top
    if open then
        top = hh + 6 + math.max(ARROW_OPEN, th) + 6
    else
        top = hh + 6 + ARROW_CLOSED + 4 + th + 6
    end
    if open and #steps > 0 then
        local rh = rowHeight()
        panel.sep:ClearAllPoints()
        panel.sep:SetPoint("TOPLEFT", PAD, -top)
        panel.sep:SetPoint("TOPRIGHT", -PAD, -top)
        panel.sep:SetShown(not look().painted)
        rowsBox:ClearAllPoints()
        rowsBox:SetPoint("TOPLEFT", panel, "TOPLEFT", 1, -(top + 3))
        rowsBox:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -1, -(top + 3))
        rowsBox:SetHeight(#steps * rh)
        local wasShown = rowsBox:IsShown()
        rowsBox:Show()
        rowsSig = nil
        AP.RefreshRows(steps, target)
        if not wasShown then rowsBox.fade:Play() end
        panel:SetHeight(top + 3 + #steps * rh + 4)
    else
        panel.sep:Hide()
        rowsBox:Hide()
        panel:SetHeight(top)
    end
    if look().painted then
        -- (the arrow's block, from under the title to the first step)
        panel.blockInk:ClearAllPoints()
        panel.blockInk:SetPoint("TOPLEFT", panel, "TOPLEFT", -10, -(hh + 1))
        panel.blockInk:SetPoint("TOPRIGHT", panel, "TOPRIGHT", 18, -(hh + 1))
        panel.blockInk:SetHeight(top - hh + 1)
        look().paintInk(panel.blockInk, 0.92, true)
        panel.blockInk:Show()
    end
    panel:Show()
    if A.SyncJumpButton and C_Timer and C_Timer.After then C_Timer.After(0, A.SyncJumpButton) end
    if not sideTicker then
        -- (the tracker dragged to the other half: the card follows to the side with room)
        sideTicker = C_Timer.NewTicker(1, perfed("arrow panel side", function()
            if panel:IsShown() and QT.sideFor and QT.sideFor() ~= side then AP.Refresh(true) end
        end))
    end
end

-- The rows only (progress texts change with the quest log; the steps with the plan).
function AP.RefreshRows(steps, target)
    local parts = {}
    for i, step in ipairs(steps) do
        parts[i] = step.key .. "=" .. tostring(detail(step)) .. (step.skipped and "s" or "")
    end
    local pinned = A.Pinned and A.Pinned()
    local s = table.concat(parts, "|") .. "@" .. tostring(target.key) .. "@" .. tostring(pinned)
    if s == rowsSig then return end
    rowsSig = s
    local rh = rowHeight()
    for i, step in ipairs(steps) do
        local r = rows[i] or makeRow(i)
        placeRow(r, i, rh)
        r.current = step.key == target.key
        paintRow(r, step, r.current)
    end
    for i = #steps + 1, #rows do
        rows[i]:Hide()
        rows[i].step = nil
        if rows[i].ink then rows[i].ink:Hide() end -- (it lies on the box, not on the row)
    end
end

-- The tracker's look changed (theme, font size): the card again, in it.
function AP.Restyle()
    if not panel then return end
    shownSig, rowsSig = nil, nil
    if laidOpen ~= nil then laidOpen = "redo" end
    AP.Refresh(true)
end

---------------------------------------------------------------------------
-- Wiring
---------------------------------------------------------------------------
A.OnState(function() AP.Refresh() end)

-- Opened: the steps' progress follows the quest log (twice a second at most).
do
    local ev = CreateFrame("Frame")
    local soon
    ev:RegisterEvent("QUEST_LOG_UPDATE")
    ev:RegisterEvent("PLAYER_ENTERING_WORLD")
    ev:SetScript("OnEvent", perfed("arrow panel events", function(_, event)
        if event == "PLAYER_ENTERING_WORLD" then
            AP.Refresh(true)
            return
        end
        if soon or not (panel and panel:IsShown() and isOpen()) then return end
        soon = true
        C_Timer.After(0.5, function()
            soon = false
            AP.Refresh()
        end)
    end))
end
