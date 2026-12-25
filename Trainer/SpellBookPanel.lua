-- Quest Tracker Pro, the class spells beside the spellbook: the upgrade window's Spells page on its own, pinned to
-- the right of the game's spellbook and as tall as it. It comes and goes with the spellbook; what its rows say is
-- TrainerPage.lua's, and folding and hidden spells are shared with the window.
local _, ns = ...
local L = ns.L
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError or not QT.look or not ns.TrainerPage then return end

local B = {}
ns.SpellBookPanel = B

local PAD, GAP, MIN_WIDTH = 8, 4, 330

local frame, head, body, content, rows = nil, nil, nil, nil, {}
local lines = {} -- what the list holds, each with its place (y, h); only the ones in view have a row
local offset, search, width = 0, "", MIN_WIDTH
local book, window -- the spellbook's page and the window it sits in
local dismissed, skinned, queued = false, false, false

local function quests() return ns.InitDB().quests end
local function look() return QT.look() end

local function enabled()
    return ns.Trainer.Enabled() and quests().spellBookPanel ~= false
end

function B.IsShown()
    return frame ~= nil and frame:IsShown()
end

local function fontSize()
    local f = _G[QT.fonts.text]
    local size
    -- (not "f and f:GetFont()": "and" keeps the first result only, the size would be lost)
    if f then
        local _
        _, size = f:GetFont()
    end
    -- (a font not set up yet reports 0)
    return (size and size > 0) and size or 12
end

local function color(fs, c, alpha)
    fs:SetTextColor(c[1], c[2], c[3], alpha or 1)
end

local function fill(tex, c, alpha)
    tex:SetColorTexture(c[1], c[2], c[3], alpha or c[4] or 1)
end

local function label(parent, font, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or QT.fonts.text)
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end

local function folded()
    local q = quests()
    q.upgradeFolded = q.upgradeFolded or {}
    return q.upgradeFolded
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
-- To the right of the panel, unless the screen ends there.
local function tipAnchor()
    local right = frame:GetRight()
    local edge = UIParent:GetWidth() / (frame:GetEffectiveScale() / UIParent:GetEffectiveScale())
    return right and right > edge - 260 and "ANCHOR_LEFT" or "ANCHOR_RIGHT"
end

local paint

local function rowEnter(self)
    self.hl:Show()
    if self.spell then
        ns.TrainerPage.Tooltip(self, self.spell, tipAnchor())
    elseif self.group then
        ns.TrainerPage.HeadTooltip(self, self.group, tipAnchor())
    end
end

local function rowLeave(self)
    self.hl:Hide()
    GameTooltip:Hide()
end

local function rowClick(self, button)
    if self.fold then
        -- (a search opens every group: a click then must not fold what will be seen after it)
        if search ~= "" then return end
        folded()[self.fold] = not self.shut
    elseif not (self.spell and ns.TrainerPage.Click(self.spell, button)) then
        return
    end
    GameTooltip:Hide()
    paint()
    -- (the window may show the same page)
    if ns.UpgradeWindow then ns.UpgradeWindow.TrainerChanged() end
end

local function makeRow(i)
    local r = CreateFrame("Button", nil, content)
    r.hl = r:CreateTexture(nil, "BACKGROUND", nil, 1)
    r.hl:SetPoint("TOPLEFT", PAD - 2, -2)
    r.hl:SetPoint("BOTTOMRIGHT", 0, 2)
    r.hl:Hide()
    r.band = r:CreateTexture(nil, "BACKGROUND", nil, -1)
    r.band:SetPoint("TOPLEFT", PAD - 2, -6)
    r.band:SetPoint("BOTTOMRIGHT", 0, 2)
    r.arrow = r:CreateTexture(nil, "ARTWORK")
    r.arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
    r.arrow:SetDesaturated(true)
    r.arrow:SetSize(12, 12)
    r.arrow:SetPoint("BOTTOMLEFT", PAD + 2, 7)
    r.title = label(r, QT.fonts.title)
    r.title:SetPoint("BOTTOMLEFT", PAD + 18, 7)
    r.note = label(r, QT.fonts.text, "RIGHT")
    r.note:SetPoint("BOTTOMRIGHT", -PAD, 7)
    r.note:SetPoint("LEFT", r.title, "RIGHT", 10, 0)
    r.headParts = { r.band, r.arrow, r.title, r.note }
    r:SetScript("OnEnter", rowEnter)
    r:SetScript("OnLeave", rowLeave)
    r:SetScript("OnClick", rowClick)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    rows[i] = r
    return r
end

local function paintHead(r, line)
    local C = look()
    r.title:SetText(line.head)
    color(r.title, C.title)
    r.note:SetText(line.note)
    color(r.note, C.text, 0.8)
    fill(r.band, C.accent, 0.12)
    r.arrow:SetVertexColor(C.text[1], C.text[2], C.text[3])
    -- (pointing right when folded, down when open)
    if r.arrow.SetRotation then r.arrow:SetRotation(line.folded and 0 or -math.pi / 2) end
end

-- Rows are made for what is in view only and used again while scrolling.
local function fillRows()
    local C = look()
    local first, last = offset, offset + body:GetHeight()
    local used = 0
    for _, line in ipairs(lines) do
        if line.y > last then break end
        if line.y + line.h >= first then
            used = used + 1
            local r = rows[used] or makeRow(used)
            local what = line.spell or line.key
            if r.what ~= what then
                r.what = what
                r.hl:Hide()
                -- (its tooltip spoke of what stood here before)
                if GameTooltip:IsOwned(r) then GameTooltip:Hide() end
            end
            r:SetHeight(line.h)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -line.y)
            r:SetPoint("TOPRIGHT", content, "TOPRIGHT", -6, -line.y)
            r.fold, r.shut = line.key, line.folded and true or false
            r.spell, r.group = line.spell, line.group and line or nil
            if line.spell then ns.TrainerPage.Parts(r, QT.fonts.text, PAD) end
            for _, part in ipairs(r.headParts) do part:SetShown(line.head ~= nil) end
            for _, part in ipairs(r.spellParts or {}) do part:SetShown(line.spell ~= nil) end
            fill(r.hl, C.hover, math.max(0.10, C.hover[4] or 0.06))
            if line.spell then
                ns.TrainerPage.Paint(r, line, C, math.ceil(fontSize() * 1.8), math.ceil(fontSize() * 7.5), width)
            else
                paintHead(r, line)
            end
            r:Show()
        end
    end
    for i = used + 1, #rows do
        local r = rows[i]
        r:Hide()
        r.what, r.fold, r.spell, r.group = nil, nil, nil, nil
    end
end

local function scrollTo(y)
    local h = body:GetHeight()
    local total = content:GetHeight()
    local range = math.max(0, total - h)
    offset = math.max(0, math.min(range, y))
    -- (the scroll frame clamps to its own range, refreshed from the child's new height only on demand)
    if body.UpdateScrollChildRect then body:UpdateScrollChildRect() end
    body:SetVerticalScroll(offset)
    frame.thumb:SetShown(range > 0)
    if range > 0 then
        local size = math.max(20, h * h / total)
        frame.thumb:SetHeight(size)
        frame.thumb:ClearAllPoints()
        frame.thumb:SetPoint("TOPRIGHT", body, "TOPRIGHT", -1, -(h - size) * offset / range)
    end
    fillRows()
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
local function textHeight(probe)
    probe:SetText("Ag")
    local h = probe:GetStringHeight()
    return math.ceil((h and h > 0) and h or fontSize())
end

paint = function()
    local C = look()
    local hh = QT.headerHeight()
    local hi = (C.backdrop and C.backdrop.headerInset) or 1
    head:ClearAllPoints()
    head:SetPoint("TOPLEFT", hi, -hi)
    head:SetPoint("TOPRIGHT", -hi, -hi)
    head:SetHeight(hh - hi)
    if not skinned then
        skinned = true
        QT.skin(frame, head)
        local bg = { C.bg[1], C.bg[2], C.bg[3], math.max(0.95, C.bg[4] or 1) }
        frame:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
        if frame.qtpShaped then ns.Shapes.Recolor(frame, bg) end
    end
    color(head.text, C.title or C.text)
    head.text:SetText(L.TR_TITLE:format(ns.Trainer.Level()))
    frame.close:SetVertexColor(C.dim[1], C.dim[2], C.dim[3])
    fill(frame.thumb, C.accent, 0.6)

    width = math.ceil(math.max(MIN_WIDTH, 150 + fontSize() * 14))
    frame:SetWidth(width)

    local line1 = textHeight(frame.probe)
    local box = frame.search
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", PAD, -(hh + 8))
    box:SetPoint("TOPRIGHT", -PAD, -(hh + 8))
    box:SetHeight(line1 + 6)
    box:SetTextColor(C.text[1], C.text[2], C.text[3])
    box.hint:SetShown(search == "")
    color(box.hint, C.dim)
    fill(box.bg, C.dim, 0.14)

    frame.foot:SetText(ns.Trainer.Scanned() and L.TR_FOOT_TRAINER or L.TR_FOOT_BASE)
    color(frame.foot, C.dim)

    local edge = math.max(1, hi)
    body:ClearAllPoints()
    body:SetPoint("TOPLEFT", edge, -(hh + line1 + 20))
    body:SetPoint("BOTTOMRIGHT", -edge, math.max(28, line1 + 16))
    content:SetWidth(width - 2 * edge)

    local spellH = math.max(24, line1 + 9)
    local headH = textHeight(frame.probeTitle) + 18
    lines = ns.TrainerPage.Lines(search, folded())
    local y = 0
    for _, line in ipairs(lines) do
        line.y, line.h = y, line.head and headH or spellH
        y = y + line.h
    end
    frame.message:SetShown(#lines == 0)
    if #lines == 0 then
        frame.message:SetText(search ~= "" and L.TR_NO_MATCH or L.TR_NONE)
        color(frame.message, C.text)
    end
    content:SetHeight(math.max(1, y + PAD))
    scrollTo(offset)
end

---------------------------------------------------------------------------
-- The frame
---------------------------------------------------------------------------
local function build()
    if frame then return end
    frame = CreateFrame("Frame", "QuestTrackerProSpellPanel", UIParent,
        BackdropTemplateMixin and "BackdropTemplate" or nil)
    frame:SetWidth(width)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:Hide()
    if ns.PadWindow then ns.PadWindow(frame, { beside = true }) end

    head = CreateFrame("Frame", nil, frame)
    head.band = head:CreateTexture(nil, "BACKGROUND")
    head.band:SetAllPoints()
    head.line = head:CreateTexture(nil, "BORDER")
    head.line:SetPoint("BOTTOMLEFT")
    head.line:SetPoint("BOTTOMRIGHT")
    head.line:SetHeight(1)
    head.text = label(head, QT.fonts.head)
    head.text:SetPoint("LEFT", PAD, 0)
    -- (closed by hand: gone until the spellbook is opened again)
    local x = CreateFrame("Button", nil, head)
    x:SetSize(18, 18)
    x:SetPoint("RIGHT", -4, 0)
    frame.close = x:CreateTexture(nil, "ARTWORK")
    frame.close:SetTexture("Interface\\Buttons\\UI-StopButton")
    frame.close:SetSize(12, 12)
    frame.close:SetPoint("CENTER")
    x:SetScript("OnEnter", function() local C = look() frame.close:SetVertexColor(C.accent[1], C.accent[2], C.accent[3]) end)
    x:SetScript("OnLeave", function() local C = look() frame.close:SetVertexColor(C.dim[1], C.dim[2], C.dim[3]) end)
    x:SetScript("OnClick", function()
        dismissed = true
        frame:Hide()
    end)

    local box = CreateFrame("EditBox", nil, frame)
    box:SetAutoFocus(false)
    box:SetFontObject(QT.fonts.text)
    box:SetTextInsets(6, 6, 0, 0)
    box.bg = box:CreateTexture(nil, "BACKGROUND")
    box.bg:SetAllPoints()
    box.hint = label(box)
    box.hint:SetPoint("LEFT", 6, 0)
    box.hint:SetText(L.TR_SEARCH)
    box:SetScript("OnTextChanged", function(self)
        local text = self:GetText():lower()
        if text == search then return end
        search, offset = text, 0
        paint()
    end)
    box:SetScript("OnEscapePressed", function(self)
        self:SetText("")
        self:ClearFocus()
    end)
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    frame.search = box

    body = CreateFrame("ScrollFrame", nil, frame)
    content = CreateFrame("Frame", nil, body)
    content:SetSize(width - 2, 1)
    body:SetScrollChild(content)
    body:EnableMouseWheel(true)
    body:SetScript("OnMouseWheel", function(_, delta) scrollTo(offset - delta * 40) end)
    -- (its height comes from the spellbook's: known only once laid out)
    body:SetScript("OnSizeChanged", function() if B.IsShown() then scrollTo(offset) end end)
    frame.thumb = body:CreateTexture(nil, "OVERLAY")
    frame.thumb:SetWidth(3)
    frame.probe = label(frame)
    frame.probe:SetPoint("TOPLEFT")
    frame.probe:SetAlpha(0)
    frame.probeTitle = label(frame, QT.fonts.title)
    frame.probeTitle:SetPoint("TOPLEFT")
    frame.probeTitle:SetAlpha(0)
    frame.message = label(body, QT.fonts.text, "CENTER")
    frame.message:SetPoint("LEFT", PAD * 2, 0)
    frame.message:SetPoint("RIGHT", -PAD * 2, 0)
    frame.message:SetWordWrap(true)
    frame.foot = label(frame, QT.fonts.text, "RIGHT")
    frame.foot:SetPoint("BOTTOMLEFT", PAD, 9)
    frame.foot:SetPoint("BOTTOMRIGHT", -PAD, 9)

    frame:SetScript("OnShow", function(self) self:RegisterEvent("PLAYER_MONEY") end)
    frame:SetScript("OnHide", function(self)
        self:UnregisterAllEvents()
        self.search:ClearFocus()
        for _, r in ipairs(rows) do
            if GameTooltip:IsOwned(r) then GameTooltip:Hide() end
        end
    end)
    frame:SetScript("OnEvent", function() B.Changed() end)
    ns.Theme.OnChange(function() B.Restyle() end)
end

-- Pinned to the spellbook's right side, top to bottom.
local function show()
    build()
    frame:SetScale(1)
    if window.GetFrameStrata then frame:SetFrameStrata(window:GetFrameStrata()) end
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", window, "TOPRIGHT", GAP, 0)
    frame:SetPoint("BOTTOMLEFT", window, "BOTTOMRIGHT", GAP, 0)
    frame:Show()
    paint()
end

-- Follows the spellbook and the switches.
function B.Update()
    if book and book:IsVisible() and enabled() and not dismissed then
        show()
    elseif frame then
        frame:Hide()
    end
end

-- The tracker's look changed (theme, font size).
function B.Restyle()
    skinned = false
    if B.IsShown() then show() end
end

-- What is listed changed: repainted once, a moment later (spell events come in bursts).
function B.Changed()
    if queued or not B.IsShown() then return end
    queued = true
    C_Timer.After(0.2, function()
        queued = false
        if B.IsShown() then paint() end
    end)
end

---------------------------------------------------------------------------
-- The spellbook
---------------------------------------------------------------------------
-- The game's spellbook is a page of PlayerSpellsFrame (beside the talents), loaded when first opened; older clients
-- have a SpellBookFrame of their own.
local function hook()
    if book then return true end
    local outer = _G.PlayerSpellsFrame
    local page = outer and outer.SpellBookFrame or _G.SpellBookFrame
    if not (page and page.HookScript) then return false end
    book, window = page, outer and outer.SpellBookFrame and outer or page
    page:HookScript("OnShow", function()
        dismissed = false
        B.Update()
    end)
    page:HookScript("OnHide", function()
        if frame then frame:Hide() end
    end)
    B.Update()
    return true
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(self)
    if hook() then self:UnregisterAllEvents() end
end)
hook()
