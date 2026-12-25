-- Quest Tracker Pro, tracker: Toasts under the alert, and the dungeon loot reminder visuals.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local FONT_TEXT, FONT_TITLE, QDB, applyFonts, field, finisherNpc = S.FONT_TEXT, S.FONT_TITLE, S.QDB, S.applyFonts, S.field, S.finisherNpc
local getIcon, itemName, makePortrait, setPortrait, settings, showAlert = S.getIcon, S.itemName, S.makePortrait, S.setPortrait, S.settings, S.showAlert

---------------------------------------------------------------------------
-- Toasts: small notes under the alert (moves with it) - a quest item picked up, an objective done, a quest ready
-- to turn in, something to buy in this town for a quest elsewhere. Click-through, fade on their own.
---------------------------------------------------------------------------

local toast, makeToasts, queueProgress
C.progressQuiet = 0        -- GetTime() before which changes are only recorded (log still loading)
do
local TOAST_ROWS, TOAST_HOLD, TOAST_W, TOAST_H, TOAST_GAP = 5, 8, 340, 52, 6
local TOAST_HOLD_LOOT = 11  -- a quest item picked up stays a bit longer
local TOAST_PIC = 34        -- the picture's size
local TOAST_PAD = 8         -- space above and under a card's content
local TOAST_BAR_H, TOAST_BAR_GAP = 3, 6
local TOAST_GAIN_W = 30     -- room kept for the "+N" left of the count
local SLIDE, FADE, BAR_TWEEN, GAIN_TIME = 0.22, 0.9, 0.45, 1.8
local toastFrame
local toasts = {} -- newest first: { key, title, sub, right, frac, icon, color, at, flash, hold, gain, fromFrac }
local held   -- the ones waiting for the level-up card to close, oldest first (nil: nothing holds them)

local function holdOf(e) return e.hold or TOAST_HOLD end

local function placeToasts()
    if not toastFrame then return end
    local pos = settings().toastPos
    toastFrame:ClearAllPoints()
    if pos then
        local x, y = pos[3], pos[4]
        if MonraScale then x, y = MonraScale.FromSaved(toastFrame, x, y) end
        toastFrame:SetPoint(pos[1], UIParent, pos[2], x, y)
    else
        local wwt = _G.WhoWonThatAPI
        local wwtShown = type(wwt) == "table" and type(wwt.IsSummaryButtonShown) == "function" and wwt.IsSummaryButtonShown()
        toastFrame:SetPoint("TOP", UIParent, "TOP", 0, wwtShown and -78 or -72)
    end
end
C.repositionToasts = placeToasts
C.hasToast = function() return toastFrame ~= nil end
C.isToastShown = function() return toastFrame ~= nil and toastFrame:IsShown() == true end

-- A card's layout, worked out once per notification (not every frame): the picture on the left, the title on the
-- first line with the count (and the "+N" and the check) in a column of its own to its right, the quest under it,
-- and the progress bar under both. The card is as tall as its text needs, so nothing runs into anything else.
local function layoutRow(row, e)
    row.entry = e
    local c = e.color or C.accent
    local look = e.npc and "npc" or (e.icon and "icon" or "plain")
    local pic = look ~= "plain"
    row.frame:SetShown(pic)
    row.icon:SetShown(look == "icon")
    row.face:SetShown(look == "npc")
    if e.npc then
        setPortrait(row.face, e.npc)
    elseif e.icon then
        row.icon:SetTexture(e.icon)
    end
    -- The coloured square frames an item icon only: a face is round and the square showed in its corners
    -- (the frame stays as the face's anchor, just clear).
    row.frame:SetColorTexture(c[1], c[2], c[3], look == "npc" and 0 or 0.85)
    row.stripe:SetColorTexture(c[1], c[2], c[3], 0.95)
    row.bar:SetColorTexture(c[1], c[2], c[3], 0.95)

    local hi = (C.backdrop and C.backdrop.headerInset) or 1
    local left = pic and (11 + hi + TOAST_PIC + 2 + 10) or (13 + hi)
    local rightPad = 11 + hi
    local textW = TOAST_W - left - rightPad

    -- The right column: count, check, and room for the rising "+N" left of the count.
    local right = e.right or ""
    row.right:SetText(right)
    row.right:SetTextColor(c[1], c[2], c[3])
    local rw = right ~= "" and math.ceil(row.right:GetStringWidth()) or 0
    if e.done then rw = rw + (rw > 0 and 4 or 0) + 15 end
    if e.gain then rw = rw + TOAST_GAIN_W end
    row.title:SetWidth(math.max(60, textW - (rw > 0 and rw + 10 or 0)))
    row.title:SetText(e.title or "")
    local sub = e.sub or ""
    row.sub:SetWidth(textW)
    row.sub:SetText(sub)
    row.sub:SetShown(sub ~= "")

    local th = math.ceil(row.title:GetStringHeight())
    local sh = sub ~= "" and (math.ceil(row.sub:GetStringHeight()) + 3) or 0
    local bh = e.frac and (TOAST_BAR_GAP + TOAST_BAR_H) or 0
    local textH = th + sh + bh
    local h = math.max(pic and (TOAST_PIC + 2 + 2 * TOAST_PAD) or 0, textH + 2 * TOAST_PAD)
    row._h = h
    row:SetHeight(h)
    row.sheen:SetHeight(math.floor(h / 2))
    local top = math.floor((h - textH) / 2)

    row.title:ClearAllPoints()
    row.title:SetPoint("TOPLEFT", row, "TOPLEFT", left, -top)
    row.sub:ClearAllPoints()
    row.sub:SetPoint("TOPLEFT", row.title, "BOTTOMLEFT", 0, -3)
    -- Count and check sit on the title's line, at the right edge.
    local mid = -(top + math.floor(th / 2))
    row.check:ClearAllPoints()
    row.check:SetPoint("RIGHT", row, "TOPRIGHT", -(9 + hi), mid)
    row.check:SetShown(e.done and true or false)
    row.right:ClearAllPoints()
    row.right:SetPoint("RIGHT", row, "TOPRIGHT", -(e.done and (28 + hi) or (9 + hi)), mid)

    row.barBg:ClearAllPoints()
    row.barBg:SetShown(e.frac ~= nil)
    row.bar:SetShown(false)
    if e.frac then
        row.barBg:SetPoint("TOPLEFT", row, "TOPLEFT", left, -(top + th + sh + TOAST_BAR_GAP))
        row.barBg:SetWidth(textW)
    end
    row.barW = textW
end

-- Every frame: only what moves - the bar, the "+N", sliding in, fading out and the flash.
local function paintRow(row, e, t)
    if row.entry ~= e then layoutRow(row, e) end
    local age = t - e.at
    if e.frac then
        -- The bar grows from where it was to the new count.
        local f = math.max(0, math.min(1, e.frac))
        if e.fromFrac and age < BAR_TWEEN then
            local p = age / BAR_TWEEN
            p = 1 - (1 - p) * (1 - p)
            f = e.fromFrac + (f - e.fromFrac) * p
        end
        row.bar:SetShown(f > 0)
        row.bar:SetWidth(math.max(1, (row.barW or 1) * f))
    end
    -- "+2" left of the count (in room kept for it), rising and fading.
    if e.gain and e.gain > 0 and age < GAIN_TIME then
        local p = age / GAIN_TIME
        if row._gainShown ~= e.gain then
            row._gainShown = e.gain
            row.gain:SetText("+" .. e.gain)
            row.gain:SetTextColor(C.done[1], C.done[2], C.done[3])
        end
        row.gain:ClearAllPoints()
        row.gain:SetPoint("RIGHT", row.right, "LEFT", -5, p * 5)
        row.gain:SetAlpha(p < 0.6 and 1 or (1 - (p - 0.6) / 0.4))
        row.gain:Show()
    else
        row._gainShown = nil
        row.gain:Hide()
    end
    -- Slide in from the right and fade in; fade out at the end; a fresh pick-up on the same card flashes it.
    local a, dx = 1, 0
    if e.slide and age < SLIDE then
        local p = age / SLIDE
        a = p
        dx = (1 - p) * (1 - p) * 24
    end
    local left = holdOf(e) - age
    if not e.pinned and left < FADE then a = math.max(0, left / FADE) end
    row:SetAlpha(a)
    row.offset = dx
    local glow = math.max(0, 1 - (t - (e.flash or e.at)) / (e.flash and 0.45 or 0.6))
    row.glow:SetAlpha(glow * (e.flash and 0.35 or 0.18))
end

-- How far down the cards may reach: not over the item alert when it shows under them (it matters more); cards
-- that do not fit wait until it is gone.
local function roomAboveAlert()
    local a = C.alertFrame
    if not (a and a:IsShown()) then return nil end
    local tt, at, ab = toastFrame:GetTop(), a:GetTop(), a:GetBottom()
    local tl, tr, al, ar = toastFrame:GetLeft(), toastFrame:GetRight(), a:GetLeft(), a:GetRight()
    if not (tt and at and ab and tl and tr and al and ar) then return nil end
    if al >= tr or ar <= tl or ab >= tt then return nil end -- beside it, or above the cards
    return math.max(0, tt - at - TOAST_GAP)
end

local function layoutToasts()
    local t = GetTime()
    for i = #toasts, 1, -1 do
        local e = toasts[i]
        if not e.pinned and not e.waiting and t - e.at > holdOf(e) then table.remove(toasts, i) end
    end
    local room = roomAboveAlert()
    local y, full = 0, false
    for i, row in ipairs(toastFrame.rows) do
        local e = toasts[i]
        if e and full then
            -- Kept back by the alert: its time starts when it shows.
            e.waiting = true
            row._px, row._py = nil, nil
            row:Hide()
        elseif e then
            paintRow(row, e, t)
            local h = row._h or row:GetHeight()
            if room and y + h > room then
                full = true
                e.waiting = true
                row._px, row._py = nil, nil
                row:Hide()
            else
                if e.waiting then
                    e.waiting = nil
                    e.at, e.slide, e.flash = t, true, nil
                    paintRow(row, e, t)
                end
                local ox = row.offset or 0
                if row._px ~= ox or row._py ~= y then
                    row._px, row._py = ox, y
                    row:ClearAllPoints()
                    row:SetPoint("TOP", toastFrame, "TOP", ox, -y)
                end
                row:Show()
                y = y + h + TOAST_GAP
            end
        else
            row._px, row._py = nil, nil
            row:Hide()
        end
    end
    if #toasts == 0 then toastFrame:Hide() end
    if C.syncToastUse then C.syncToastUse() end
end

local function makeRow(f)
    local r = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
    r:SetSize(TOAST_W, TOAST_H)
    r:EnableMouse(false)
    if r.SetBackdrop then
        r:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        r:SetBackdropColor(C.bg[1], C.bg[2], C.bg[3], 0.93)
        r:SetBackdropBorderColor(C.border[1], C.border[2], C.border[3], 0.35)
    end
    -- A soft light from the top edge, so the card is not a flat slab.
    local sheen = r:CreateTexture(nil, "BACKGROUND", nil, 1)
    r.sheen = sheen
    sheen:SetPoint("TOPLEFT", 1, -1)
    sheen:SetPoint("TOPRIGHT", -1, -1)
    sheen:SetHeight(TOAST_H / 2)
    sheen:SetColorTexture(1, 1, 1, 1)
    if sheen.SetGradient and CreateColor then
        sheen:SetGradient("VERTICAL", CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, 0.05))
    else
        sheen:SetAlpha(0.03)
    end
    -- An accent bar down the left edge in the toast's color (as on the alert).
    r.stripe = r:CreateTexture(nil, "BORDER")
    r.stripe:SetPoint("TOPLEFT", 1, -1)
    r.stripe:SetPoint("BOTTOMLEFT", 1, 1)
    r.stripe:SetWidth(3)
    -- The item icon in a thin frame of the toast's color.
    local isz = TOAST_PIC
    r.frame = r:CreateTexture(nil, "BORDER")
    r.frame:SetSize(isz + 2, isz + 2)
    r.frame:SetPoint("LEFT", 12, 0)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(isz, isz)
    r.icon:SetPoint("CENTER", r.frame, "CENTER")
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.face = makePortrait(r, isz)
    r.face:SetPoint("CENTER", r.frame, "CENTER")
    r.face:Hide()
    r.check = r:CreateTexture(nil, "OVERLAY")
    r.check:SetTexture(C.check)
    r.check:SetSize(15, 15)
    r.right = r:CreateFontString(nil, "OVERLAY", C.nfont.count)
    r.right:SetJustifyH("RIGHT")
    r.right:SetWordWrap(false)
    r.title = r:CreateFontString(nil, "OVERLAY", C.nfont.title)
    r.title:SetJustifyH("LEFT")
    r.title:SetWordWrap(false)
    if r.title.SetMaxLines then r.title:SetMaxLines(1) end
    r.title:SetTextColor(C.text[1], C.text[2], C.text[3])
    r.sub = r:CreateFontString(nil, "OVERLAY", C.nfont.text)
    r.sub:SetJustifyH("LEFT")
    r.sub:SetWordWrap(false)
    if r.sub.SetMaxLines then r.sub:SetMaxLines(1) end
    r.sub:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
    r.gain = r:CreateFontString(nil, "OVERLAY", C.nfont.text)
    r.gain:Hide()
    r.barBg = r:CreateTexture(nil, "ARTWORK")
    r.barBg:SetHeight(TOAST_BAR_H)
    r.barBg:SetColorTexture(C.barBg[1], C.barBg[2], C.barBg[3], C.barBg[4])
    r.bar = r:CreateTexture(nil, "OVERLAY")
    r.bar:SetPoint("TOPLEFT", r.barBg, "TOPLEFT")
    r.bar:SetHeight(TOAST_BAR_H)
    r.glow = r:CreateTexture(nil, "BACKGROUND", nil, 2)
    r.glow:SetPoint("TOPLEFT", 1, -1)
    r.glow:SetPoint("BOTTOMRIGHT", -1, 1)
    r.glow:SetColorTexture(1, 1, 1, 1)
    r.glow:SetAlpha(0)
    r:Hide()
    return r
end

-- The theme's colours and insets on one card.
local function skinRow(r)
    local hi = (C.backdrop and C.backdrop.headerInset) or 1
    -- (a shaped window's corners: the stripe steps in further)
    local side = C.backdrop and C.backdrop.stripeInset or hi
    local bAlpha = math.max(0.35, C.border[4] or 0.35)
    local lum = (C.border[1] or 0) + (C.border[2] or 0) + (C.border[3] or 0)
    local brd = (lum < 0.25 or (C.border[4] or 0) < 0.12) and { 1, 1, 1, 0.16 }
        or { C.border[1], C.border[2], C.border[3], bAlpha }
    C.setBackdrop(r, math.max(0.88, C.bg[4] or 0.93), brd)
    r.sheen:ClearAllPoints()
    r.sheen:SetPoint("TOPLEFT", hi, -hi)
    r.sheen:SetPoint("TOPRIGHT", -hi, -hi)
    r.stripe:ClearAllPoints()
    r.stripe:SetPoint("TOPLEFT", side, -side)
    r.stripe:SetPoint("BOTTOMLEFT", side, side)
    r.frame:ClearAllPoints()
    r.frame:SetPoint("LEFT", 11 + hi, 0)
    r.title:SetTextColor(C.text[1], C.text[2], C.text[3])
    r.sub:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
    r.barBg:SetColorTexture(C.barBg[1], C.barBg[2], C.barBg[3], C.barBg[4])
end

-- A still card for the settings, made, skinned and laid out like the ones on screen. Returns it and its size.
function ns.ToastPicture(parent, e)
    local r = makeRow(parent)
    skinRow(r)
    layoutRow(r, e)
    if e.frac then
        r.bar:SetShown(true)
        r.bar:SetWidth(math.max(1, r.barW * e.frac))
    end
    r:Show()
    return r, TOAST_W, r._h
end

function makeToasts()
    local f = CreateFrame("Frame", "QuestTrackerProToastFrame", UIParent)
    f:SetSize(TOAST_W, TOAST_H)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(false)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relativePoint, x, y = self:GetPoint()
        if MonraScale then x, y = MonraScale.ToSaved(self, x, y) end
        settings().toastPos = { point, relativePoint, x, y }
    end)
    f:SetScript("OnMouseUp", function(self, mouse)
        if mouse ~= "RightButton" then return end
        for i = #toasts, 1, -1 do
            if toasts[i].pinned then table.remove(toasts, i) end
        end
        self:EnableMouse(false)
        layoutToasts()
    end)
    f.rows = {}
    for i = 1, TOAST_ROWS do
        f.rows[i] = makeRow(f)
    end
    f:SetScript("OnUpdate", layoutToasts)
    f:Hide()
    toastFrame = f
    function C.skinToasts()
        if not toastFrame then return end
        for _, r in ipairs(toastFrame.rows) do
            skinRow(r)
            r.entry = nil -- the font may have changed: lay the card out again
        end
    end
    C.skinToasts()
    placeToasts()
    if MonraScale then MonraScale.Register(f, { place = placeToasts }) end
end

-- A card about an item to use (e.useItem): a secure button over its picture, a click uses it. The rest of the card
-- stays click-through. Armed, moved and shown out of combat only; in a fight it goes invisible when its card goes.
-- One button: for the newest such card.
do
    local b
    local function usable()
        if not (toastFrame and toastFrame:IsShown()) then return nil end
        for _, r in ipairs(toastFrame.rows) do
            if r:IsShown() and r.entry and r.entry.useItem then return r end
        end
    end
    local function sync()
        local row = usable()
        local id = row and row.entry.useItem
        if InCombatLockdown() then
            if b and b:IsShown() then b:SetAlpha(b.armedID == id and row:GetAlpha() or 0) end
            return
        end
        if not row then
            if b and b:IsShown() then b:Hide() end
            return
        end
        if not b then
            b = CreateFrame("Button", "QuestTrackerProToastUse", UIParent, "SecureActionButtonTemplate")
            b:SetSize(TOAST_PIC + 2, TOAST_PIC + 2)
            b:RegisterForClicks("AnyUp", "AnyDown")
            b:SetAttribute("type", "item")
            b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
            b:SetScript("OnEnter", function(self)
                if not self.armedID then return end
                GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
                GameTooltip:SetItemByID(self.armedID)
                GameTooltip:AddLine(L.QT_ITEM_TIP, 0.4, 1, 0.4, true)
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", ns.HideTooltip)
            b:SetScript("OnUpdate", sync)
            b:Hide()
        end
        if b.armedID ~= id then
            b.armedID = id
            b:SetAttribute("item", "item:" .. id)
        end
        -- (by screen coordinates, never anchored to the card: that would make the card protected)
        if MonraScale and toastFrame.GetScale then b:SetScale(toastFrame:GetScale()) end
        local x, y = row.frame:GetCenter()
        if x and y then
            local s = row:GetEffectiveScale() / b:GetEffectiveScale()
            x, y = x * s, y * s
            if b.px ~= x or b.py ~= y then
                b.px, b.py = x, y
                b:ClearAllPoints()
                b:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
            end
        end
        b:SetFrameStrata(row:GetFrameStrata())
        b:SetFrameLevel(row:GetFrameLevel() + 10)
        b:SetAlpha(row:GetAlpha())
        if not b:IsShown() then b:Show() end
    end
    C.syncToastUse = sync
end

-- e = { title, sub, right (short text at the right, e.g. "3/10"), frac (progress 0-1), done, icon, npc (the NPC's
-- face instead of the icon), color, useItem (an item ID: a click on the picture uses it) }. Neither icon nor npc: a smaller card without a picture.
-- key: a toast with the same key is updated in place and flashes (several pick-ups make one card).
function toast(key, e)
    if not toastFrame or (not e.pinned and C.onTaxi()) then return end
    if held and not e.pinned then
        for i = #held, 1, -1 do
            if held[i].key == key then table.remove(held, i) end
        end
        e.key = key
        held[#held + 1] = e
        return
    end
    local t = GetTime()
    local old
    for i = #toasts, 1, -1 do
        if toasts[i].key == key then old = table.remove(toasts, i) end
    end
    e.key, e.at = key, t
    if old then
        e.flash = t
        -- Several pick-ups in a row: the "+N" adds up while it still shows, the bar grows from where it was.
        if e.gain and old.gain and t - old.at < GAIN_TIME then e.gain = e.gain + old.gain end
        if e.frac and old.frac then e.fromFrac = old.frac end
    else
        e.slide = true
    end
    table.insert(toasts, 1, e)
    while #toasts > TOAST_ROWS do table.remove(toasts) end
    if not settings().toastPos then placeToasts() end
    toastFrame:Show()
    layoutToasts()
end

-- While the level-up card is up (it stands where the notifications do) they wait, and show once it has gone.
-- Moved elsewhere by the player, they carry on.
function C.holdToasts(hold)
    if not toastFrame then return end
    if hold then
        if held or settings().toastPos then return end
        held = {}
        for i = #toasts, 1, -1 do
            local e = table.remove(toasts, i)
            if not e.pinned then held[#held + 1] = e end
        end
        toastFrame:Hide()
        return
    end
    local waiting = held
    held = nil
    for _, e in ipairs(waiting or {}) do
        e.flash, e.gain, e.fromFrac = nil, nil, nil
        toast(e.key, e)
    end
end

-- Shows a sample card that stays until right-clicked, to drag the notifications where they should appear.
function C.placeToasts(reset)
    if not toastFrame then return end
    if reset then
        placeToasts()
        return
    end
    toast("demo", { title = L.QT_TOAST_DEMO, sub = L.QT_ALERT_DEMO, right = "3/10", frac = 0.3,
        icon = "Interface\\Icons\\INV_Fabric_Linen_01", pinned = true })
    toastFrame:EnableMouse(true)
end

-- /qb test: every kind of notification, one after another, to see how they look (and that nothing overlaps).
function C.testNotifications()
    if not toastFrame then return end
    local cloth, bramble = "Interface\\Icons\\INV_Fabric_Linen_01", "Interface\\Icons\\INV_Misc_Herb_07"
    local steps = {
        { 0, function()
            showAlert(L.QT_USE_ON:format("Yeh'kinya's Bramble", "Starving Blisterpaw"), bramble, false,
                "Screecher Spirits", -1, 24)
        end },
        { 0.4, function()
            toast("test:cloth", { title = "Linen Cloth", sub = "Pirate Hats Ahoy!", icon = cloth, right = "3/10",
                frac = 0.3, color = C.accent, gain = 1, hold = TOAST_HOLD_LOOT })
        end },
        { 1.6, function()
            toast("test:cloth", { title = "Linen Cloth", sub = "Pirate Hats Ahoy!", icon = cloth, right = "5/10",
                frac = 0.5, color = C.accent, gain = 2, hold = TOAST_HOLD_LOOT })
        end },
        { 2.8, function()
            toast("test:long", { title = "Tapped Dowsing Widget of the Sandsorrow Watch Water Hole",
                sub = "Gadgetzan Water Survey - a quest with a rather long name to cut", icon = bramble,
                right = "8/8", frac = 1, done = true, color = C.done, gain = 1, hold = TOAST_HOLD_LOOT })
        end },
        { 4.0, function()
            toast("test:ready", { title = "Screecher Spirits", sub = L.QT_ENDS:format("Yeh'kinya"),
                right = L.QT_TOAST_READY, done = true, color = C.done, icon = bramble })
            PlaySound((SOUNDKIT and SOUNDKIT.IG_QUEST_LIST_COMPLETE) or 878, "Master")
        end },
        { 5.2, function()
            toast("test:plain", { title = "More Wastewander Justice", sub = L.QT_COMPLETE })
        end },
        { 6.4, function()
            toast("test:failed", { title = "Rescue OOX-17/TN!", sub = FAILED or "Failed",
                right = FAILED or "Failed", color = C.warn })
        end },
        { 7.2, function()
            if C.previewLootReminder then C.previewLootReminder(true, 6) end
        end },
    }
    for _, st in ipairs(steps) do C_Timer.After(st[1], st[2]) end
end

---------------------------------------------------------------------------
-- Dungeon loot reminder visuals: top-edge flash, persistent pulsing gold card,
-- passive Soft Interact light beam on the corpse, and tracker highlight.
---------------------------------------------------------------------------
do
local BORDER_GLOW_TEX = "Interface\\Buttons\\UI-ActionButton-Border"
local RING_GLOW_TEX = "Interface\\AddOns\\QuestTrackerPro\\Media\\DotRing"
local BANNER_W = 396
local BANNER_W_SUBTLE = 336
local GOLD = { 1.0, 0.82, 0.12 }
local GOLD_SUBTLE = { 0.88, 0.72, 0.25 }

local lootBanner, screenFlash, corpseOverlay
local lastTopKey
local previewActive = false
local previewTimer

local function placeLootBanner()
    if not lootBanner then return end
    local pos = settings().lootReminderPos
    lootBanner:ClearAllPoints()
    if type(pos) == "table" and pos[1] and pos[2] then
        local x, y = pos[3] or 0, pos[4] or 0
        if MonraScale then x, y = MonraScale.FromSaved(lootBanner, x, y) end
        lootBanner:SetPoint(pos[1], UIParent, pos[2], x, y)
    else
        lootBanner:SetPoint("TOP", UIParent, "TOP", 0, -96)
    end
end

local function triggerScreenFlash()
    if not screenFlash then
        local sf = CreateFrame("Frame", nil, UIParent)
        sf:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
        sf:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", 0, 0)
        sf:SetHeight(110)
        sf:SetFrameStrata("LOW")
        sf:EnableMouse(false)
        local tex = sf:CreateTexture(nil, "OVERLAY")
        tex:SetAllPoints()
        tex:SetBlendMode("ADD")
        tex:SetColorTexture(1, 1, 1, 1)
        if tex.SetGradient and CreateColor then
            tex:SetGradient("VERTICAL", CreateColor(GOLD[1], GOLD[2], GOLD[3], 0), CreateColor(GOLD[1], GOLD[2], GOLD[3], 0.34))
        else
            tex:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 0.22)
        end
        sf.tex = tex
        sf.t = 0
        sf:SetScript("OnUpdate", perfed("toast scroll", function(self, elapsed)
            self.t = self.t + elapsed
            local dur = 0.95
            if self.t >= dur then
                self:Hide()
                return
            end
            local p = self.t / dur
            local a = p < 0.2 and (p / 0.2) or (1 - (p - 0.2) / 0.8)
            self:SetAlpha(math.max(0, math.min(1, a)))
        end))
        sf:Hide()
        screenFlash = sf
    end
    screenFlash.t = 0
    screenFlash:SetAlpha(0)
    screenFlash:Show()
end

local function makeLootBanner()
    if lootBanner then return lootBanner end
    if not _G[C.nfont.alert] then applyFonts() end
    local f = CreateFrame("Frame", "QuestTrackerProLootReminderFrame", UIParent,
        BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(BANNER_W, 74)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    if ns.PadWindow then ns.PadWindow(f, { beside = true, withRoot = true, onCancel = function() f:Hide() end }) end
    if MonraScale then MonraScale.Register(f, { place = placeLootBanner }) end

    -- Outer soft aura behind the card
    f.aura = f:CreateTexture(nil, "BACKGROUND", nil, -1)
    f.aura:SetPoint("TOPLEFT", -8, 8)
    f.aura:SetPoint("BOTTOMRIGHT", 8, -8)
    f.aura:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.14)
    f.aura:SetBlendMode("ADD")
    f.auraPulse = f.aura:CreateAnimationGroup()
    f.auraPulse:SetLooping("BOUNCE")
    local af = f.auraPulse:CreateAnimation("Alpha")
    af:SetFromAlpha(0.25)
    af:SetToAlpha(0.9)
    af:SetDuration(0.75)

    -- Top sheen + left edge shade + accent bar (matches QTP alertFrame, toasts & useTab)
    f.sheen = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    f.sheen:SetHeight(28)
    f.sheen:SetColorTexture(1, 1, 1, 1)
    if f.sheen.SetGradient and CreateColor then
        f.sheen:SetGradient("VERTICAL", CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, 0.06))
    else
        f.sheen:SetAlpha(0.03)
    end
    f.shade = f:CreateTexture(nil, "BACKGROUND", nil, 2)
    f.shade:SetWidth(96)
    f.shade:SetColorTexture(1, 1, 1, 1)
    if f.shade.SetGradient and CreateColor then
        f.shade:SetGradient("HORIZONTAL", CreateColor(GOLD[1], GOLD[2], GOLD[3], 0.14), CreateColor(GOLD[1], GOLD[2], GOLD[3], 0))
    else
        f.shade:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 0.08)
    end
    f.stripe = f:CreateTexture(nil, "BORDER")
    f.stripe:SetWidth(3)
    f.stripe:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 1)

    -- Card sweep flash on new drop (same style as toast row glow)
    f.flash = f:CreateTexture(nil, "OVERLAY", nil, 4)
    f.flash:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.35)
    f.flash:SetBlendMode("ADD")
    f.flash:SetAlpha(0)

    -- Framed item icon with QTP's own pulsing ActionButton border + DotRing halo
    f.iconFrame = f:CreateTexture(nil, "BORDER")
    f.iconFrame:SetSize(44, 44)
    f.iconFrame:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.90)
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetSize(40, 40)
    f.icon:SetPoint("CENTER", f.iconFrame, "CENTER")
    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    f.iconGlow = f:CreateTexture(nil, "OVERLAY", nil, 5)
    f.iconGlow:SetTexture(BORDER_GLOW_TEX)
    f.iconGlow:SetBlendMode("ADD")
    f.iconGlow:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 1)
    f.iconGlow:SetPoint("CENTER", f.icon, "CENTER")
    f.iconGlow:SetSize(74, 74)
    f.iconPulse = f.iconGlow:CreateAnimationGroup()
    f.iconPulse:SetLooping("BOUNCE")
    local ip = f.iconPulse:CreateAnimation("Alpha")
    ip:SetFromAlpha(0.30)
    ip:SetToAlpha(1)
    ip:SetDuration(0.55)

    f.ring = f:CreateTexture(nil, "OVERLAY", nil, 6)
    f.ring:SetTexture(RING_GLOW_TEX)
    f.ring:SetBlendMode("ADD")
    f.ring:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 0.75)
    f.ring:SetPoint("CENTER", f.icon, "CENTER")
    f.ring:SetSize(62, 62)
    f.ringPulse = f.ring:CreateAnimationGroup()
    f.ringPulse:SetLooping("BOUNCE")
    local rp = f.ringPulse:CreateAnimation("Alpha")
    rp:SetFromAlpha(0.15)
    rp:SetToAlpha(0.85)
    rp:SetDuration(0.75)

    f.title = f:CreateFontString(nil, "OVERLAY", C.nfont.alert)
    f.title:SetPoint("TOPLEFT", f.iconFrame, "TOPRIGHT", 11, -1)
    f.title:SetPoint("RIGHT", -12, 0)
    f.title:SetJustifyH("LEFT")
    f.title:SetWordWrap(true)
    f.title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])

    f.sub = f:CreateFontString(nil, "OVERLAY", C.nfont.text)
    f.sub:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -3)
    f.sub:SetPoint("RIGHT", -12, 0)
    f.sub:SetJustifyH("LEFT")
    f.sub:SetWordWrap(true)

    f.extra = f:CreateFontString(nil, "OVERLAY", C.nfont.text)
    f.extra:SetPoint("TOPLEFT", f.sub, "BOTTOMLEFT", 0, -3)
    f.extra:SetPoint("RIGHT", -12, 0)
    f.extra:SetJustifyH("LEFT")
    f.extra:SetWordWrap(true)
    f.extra:Hide()

    f.hint = f:CreateFontString(nil, "OVERLAY", FONT_TEXT)
    f.hint:SetPoint("BOTTOMRIGHT", -10, 6)
    f.hint:SetText(L.QP_LOOT_REMIND_DISMISS)
    -- The mouse help lives in a tooltip: always on the card it was too much text.
    f.hint:Hide()
    f:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        for part in L.QP_LOOT_REMIND_DISMISS:gmatch("[^|]+") do
            local s = part:match("^%s*(.-)%s*$")
            if s ~= "" then GameTooltip:AddLine(s, 0.4, 1, 0.4) end
        end
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function() GameTooltip:Hide() end)

    f:SetScript("OnDragStart", function(self)
        self.held = true
        self.dragged = true
        self:StartMoving()
    end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        self.held = false
        local point, _, relativePoint, x, y = self:GetPoint()
        if MonraScale then x, y = MonraScale.ToSaved(self, x, y) end
        settings().lootReminderPos = { point, relativePoint, x, y }
    end)
    f:SetScript("OnMouseDown", function(self) self.dragged = nil end)
    f:SetScript("OnMouseUp", function(self, btn)
        if btn == "LeftButton" then
            -- A plain click (not the end of a drag) shows where the boss is.
            if not self.dragged and self.primaryNpc and C.showBoss then
                C.showBoss(self.primaryNpc, self.primaryName)
            end
        elseif btn == "RightButton" then
            if previewActive then
                C.previewLootReminder(false)
            elseif self.primaryKey and ns.LootReminder and ns.LootReminder.Dismiss then
                ns.LootReminder.Dismiss(self.primaryKey)
            end
        end
    end)
    f:SetScript("OnUpdate", perfed("toast animation", function(self, elapsed)
        if self.flashAt then
            local dt = GetTime() - self.flashAt
            if dt >= 0.85 then
                self.flashAt = nil
                self.flash:SetAlpha(0)
            else
                self.flash:SetAlpha(0.45 * (1 - dt / 0.85))
            end
        end
    end))
    f:SetScript("OnHide", function(self)
        self.auraPulse:Stop()
        self.iconPulse:Stop()
        self.ringPulse:Stop()
    end)
    f:Hide()
    lootBanner = f
    function C.skinLootBanner()
        if not lootBanner then return end
        local hi = (C.backdrop and C.backdrop.headerInset) or 1
        local subtle = lootBanner.subtle
        local c = subtle and (C.accent or GOLD_SUBTLE) or GOLD
        local brdAlpha = subtle and 0.48 or 0.82
        C.setBackdrop(lootBanner, math.max(0.88, C.bg[4] or 0.94), { c[1], c[2], c[3], brdAlpha })
        local side = C.backdrop and C.backdrop.stripeInset or hi
        lootBanner.sheen:ClearAllPoints()
        lootBanner.sheen:SetPoint("TOPLEFT", hi, -hi)
        lootBanner.sheen:SetPoint("TOPRIGHT", -hi, -hi)
        lootBanner.shade:ClearAllPoints()
        lootBanner.shade:SetPoint("TOPLEFT", side, -side)
        lootBanner.shade:SetPoint("BOTTOMLEFT", side, side)
        if lootBanner.shade.SetGradient and CreateColor then
            lootBanner.shade:SetGradient("HORIZONTAL",
                CreateColor(c[1], c[2], c[3], subtle and 0.07 or 0.15),
                CreateColor(c[1], c[2], c[3], 0))
        else
            lootBanner.shade:SetVertexColor(c[1], c[2], c[3], subtle and 0.04 or 0.09)
        end
        lootBanner.stripe:ClearAllPoints()
        lootBanner.stripe:SetPoint("TOPLEFT", side, -side)
        lootBanner.stripe:SetPoint("BOTTOMLEFT", side, side)
        lootBanner.stripe:SetColorTexture(c[1], c[2], c[3], subtle and 0.70 or 0.98)
        lootBanner.flash:ClearAllPoints()
        lootBanner.flash:SetPoint("TOPLEFT", side, -side)
        lootBanner.flash:SetPoint("BOTTOMRIGHT", -side, side)
        lootBanner.iconFrame:ClearAllPoints()
        lootBanner.iconFrame:SetPoint("TOPLEFT", 10 + hi, -(10 + hi))
        lootBanner.iconFrame:SetColorTexture(c[1], c[2], c[3], subtle and 0.65 or 0.90)
        lootBanner.hint:ClearAllPoints()
        lootBanner.hint:SetPoint("BOTTOMRIGHT", -(9 + hi), 5 + hi)
        lootBanner.title:SetTextColor(c[1], c[2], c[3])
        lootBanner.sub:SetTextColor(C.text[1], C.text[2], C.text[3])
        lootBanner.extra:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
        lootBanner.hint:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
    end
    C.skinLootBanner()
    placeLootBanner()
    return f
end

-- Parented to UIParent (never to a Blizzard nameplate) so we never taint nameplate layout or inherit IsForbidden.
local function makeCorpseOverlay()
    if corpseOverlay then return corpseOverlay end
    local f = CreateFrame("Frame", nil, UIParent)
    f:SetSize(48, 48)
    f:SetFrameStrata("HIGH")
    f:SetFrameLevel(20)
    f:EnableMouse(false)

    f.beam = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    f.beam:SetSize(28, 124)
    f.beam:SetPoint("BOTTOM", f, "CENTER", 0, -6)
    f.beam:SetBlendMode("ADD")
    f.beam:SetColorTexture(1, 1, 1, 1)
    if f.beam.SetGradient and CreateColor then
        f.beam:SetGradient("VERTICAL", CreateColor(GOLD[1], GOLD[2], GOLD[3], 0.85), CreateColor(GOLD[1], GOLD[2], GOLD[3], 0))
    else
        f.beam:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 0.5)
    end
    f.beamPulse = f.beam:CreateAnimationGroup()
    f.beamPulse:SetLooping("BOUNCE")
    local ba = f.beamPulse:CreateAnimation("Alpha")
    ba:SetFromAlpha(0.45)
    ba:SetToAlpha(1)
    ba:SetDuration(0.6)

    f.glow = f:CreateTexture(nil, "OVERLAY", nil, 4)
    f.glow:SetTexture(BORDER_GLOW_TEX)
    f.glow:SetBlendMode("ADD")
    f.glow:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 1)
    f.glow:SetSize(48, 48)
    f.glow:SetPoint("CENTER")

    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetSize(24, 24)
    f.icon:SetPoint("CENTER")
    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    f.label = f:CreateFontString(nil, "OVERLAY", FONT_TITLE)
    f.label:SetPoint("BOTTOM", f, "TOP", 0, 4)
    f.label:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
    f.label:SetShadowOffset(1, -1)
    f.label:SetShadowColor(0, 0, 0, 1)
    f:SetScript("OnHide", function(self)
        if self.beamPulse then self.beamPulse:Stop() end
        self:ClearAllPoints()
    end)
    f:Hide()
    corpseOverlay = f
    return f
end

local function updateCorpseOverlays()
    local LR = ns.LootReminder
    if not (LR and C_NamePlate and C_NamePlate.GetNamePlateForUnit and UnitGUID) then
        if corpseOverlay then corpseOverlay:Hide() end
        return
    end
    local plate = C_NamePlate.GetNamePlateForUnit("softinteract")
    if not plate or (plate.IsForbidden and plate:IsForbidden()) or (plate.IsVisible and not plate:IsVisible()) then
        if corpseOverlay then corpseOverlay:Hide() end
        return
    end
    local guid = UnitGUID("softinteract")
    if not guid or (issecretvalue and issecretvalue(guid)) then
        if corpseOverlay then corpseOverlay:Hide() end
        return
    end
    local drop, entry = LR.ShouldMarkCorpse(guid, "softinteract")
    if not drop then
        if corpseOverlay then corpseOverlay:Hide() end
        return
    end
    local ov = makeCorpseOverlay()
    local ok = pcall(function()
        ov:ClearAllPoints()
        ov:SetPoint("BOTTOM", plate, "TOP", 0, 4)
    end)
    if not ok then
        ov:Hide()
        return
    end
    local subtle = entry and entry.subtle and true or false
    ov.beam:SetSize(subtle and 16 or 28, subtle and 68 or 124)
    ov.beam:SetAlpha(subtle and 0.42 or 0.9)
    ov.glow:SetAlpha(subtle and 0.45 or 1.0)
    ov:SetAlpha(subtle and 0.85 or 1.0)
    ov.icon:SetTexture(drop.icon or "Interface\\GossipFrame\\BankerGossipIcon")
    ov.label:SetText(L.QP_CORPSE_PICKUP:format(drop.itemName or "?"))
    ov:Show()
    if subtle then
        ov.beamPulse:Stop()
    else
        ov.beamPulse:Play()
    end
end

local function updateLootBanner(entries)
    if previewActive then return end
    entries = entries or {}
    if #entries == 0 then
        lastTopKey = nil
        if lootBanner then lootBanner:Hide() end
        if C.setLootGlow then C.setLootGlow(nil) end
        updateCorpseOverlays()
        return
    end
    local f = makeLootBanner()
    local first = entries[1]
    local drop = first.drops and first.drops[1]
    if not drop then
        f:Hide()
        return
    end
    local subtle = true
    local questIDs = {}
    local lines = {}
    local totalExtra = 0
    for idx, e in ipairs(entries) do
        if not e.subtle then subtle = false end
        for dIdx, d in ipairs(e.drops or {}) do
            questIDs[d.questID] = subtle and "subtle" or true
            if not (idx == 1 and dIdx == 1) then
                totalExtra = totalExtra + 1
                if #lines < 2 then
                    lines[#lines + 1] = ("• %s — %s"):format(d.itemName or "?", e.name or "?")
                end
            end
        end
    end
    if not subtle then
        for q in pairs(questIDs) do questIDs[q] = true end
    end
    if C.setLootGlow then C.setLootGlow(questIDs) end

    f.subtle = subtle
    f:SetWidth(subtle and BANNER_W_SUBTLE or BANNER_W)
    f:SetAlpha(subtle and 0.86 or 1.0)
    f.iconFrame:SetSize(subtle and 36 or 44, subtle and 36 or 44)
    f.icon:SetSize(subtle and 32 or 40, subtle and 32 or 40)
    C.skinLootBanner()

    f.primaryKey = first.key
    f.primaryNpc, f.primaryName = first.npcID, first.name
    local hi = (C.backdrop and C.backdrop.headerInset) or 1
    local textW = (subtle and BANNER_W_SUBTLE or BANNER_W) - (subtle and 72 or 80) - hi
    f.title:SetWidth(textW)
    f.sub:SetWidth(textW)
    f.extra:SetWidth(textW)
    f.icon:SetTexture(drop.icon or "Interface\\GossipFrame\\BankerGossipIcon")
    f.title:SetText(L.QP_LOOT_REMIND_TITLE:format(drop.itemName or "?"))
    f.sub:SetText(L.QP_LOOT_REMIND_FROM:format(first.name or "?", drop.title or "?"))
    if #lines > 0 then
        if totalExtra > #lines then
            lines[#lines + 1] = L.QP_LOOT_REMIND_MORE:format(totalExtra - #lines)
        end
        f.extra:SetText(table.concat(lines, "\n"))
        f.extra:Show()
    else
        f.extra:SetText("")
        f.extra:Hide()
    end
    local h = 14 + hi * 2 + math.max(14, math.ceil(f.title:GetStringHeight() or 14)) + 3
        + math.max(12, math.ceil(f.sub:GetStringHeight() or 12)) + 18
    if f.extra:IsShown() then
        h = h + 4 + math.max(12, math.ceil(f.extra:GetStringHeight() or 12))
    end
    f:SetHeight(math.max(subtle and 58 or 68, h))

    local topKey = tostring(first.key) .. ":" .. tostring(drop.item)
    if topKey ~= lastTopKey then
        lastTopKey = topKey
        if not subtle then
            f.flashAt = GetTime()
            triggerScreenFlash()
        else
            f.flashAt = nil
            f.flash:SetAlpha(0)
        end
    end
    f.aura:SetShown(not subtle)
    f.iconGlow:SetShown(not subtle)
    f.ring:SetShown(not subtle)
    f:Show()
    if subtle then
        f.auraPulse:Stop()
        f.iconPulse:Stop()
        f.ringPulse:Stop()
    else
        f.auraPulse:Play()
        f.iconPulse:Play()
        f.ringPulse:Play()
    end
    updateCorpseOverlays()
end

C.toastFrame = function() return toastFrame end
C.lootBannerFrame = function() return makeLootBanner() end

function C.previewLootReminder(show, autoHideSec)
    if previewTimer then previewTimer:Cancel(); previewTimer = nil end
    if not show then
        previewActive = false
        updateLootBanner(ns.LootReminder and ns.LootReminder.Entries() or {})
        return
    end
    previewActive = true
    local f = makeLootBanner()
    f.subtle = false
    f:SetWidth(BANNER_W)
    f:SetAlpha(1)
    f.iconFrame:SetSize(44, 44)
    f.icon:SetSize(40, 40)
    C.skinLootBanner()
    f.primaryKey = nil
    f.primaryNpc, f.primaryName = nil, nil
    local hi = (C.backdrop and C.backdrop.headerInset) or 1
    f.title:SetWidth(BANNER_W - 80 - hi)
    f.sub:SetWidth(BANNER_W - 80 - hi)
    f.extra:SetWidth(BANNER_W - 80 - hi)
    f.icon:SetTexture("Interface\\Icons\\INV_Misc_Head_Human_01")
    f.title:SetText(L.QP_LOOT_REMIND_TITLE:format("Head of VanCleef"))
    f.sub:SetText(L.QP_LOOT_REMIND_FROM:format("Edwin VanCleef", "The Defias Brotherhood"))
    f.extra:SetText("")
    f.extra:Hide()
    f:SetHeight(72)
    f.flashAt = GetTime()
    triggerScreenFlash()
    f.aura:Show()
    f.iconGlow:Show()
    f.ring:Show()
    f:Show()
    f.auraPulse:Play()
    f.iconPulse:Play()
    f.ringPulse:Play()
    if PlaySound then pcall(PlaySound, 8959, "Master") end
    if autoHideSec and C_Timer and C_Timer.NewTimer then
        previewTimer = C_Timer.NewTimer(autoHideSec, function()
            previewTimer = nil
            C.previewLootReminder(false)
        end)
    end
end

function C.placeLootBanner(reset)
    if reset then placeLootBanner() end
end

ns.QT_UpdateLootReminder = updateLootBanner
if ns.LootReminder and ns.LootReminder.RegisterVisualRefresh then
    ns.LootReminder.RegisterVisualRefresh(updateCorpseOverlays)
end
end

-- The icon of the item an objective names (the quest's item objectives, matched by name).
local function objectiveIcon(questID, text)
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) ~= "table" or not getIcon then return nil end
    local lower = text:lower()
    for _, e in ipairs(o[3] or {}) do
        local n = itemName(e[1])
        if n and lower:find(n:lower(), 1, true) then return getIcon(e[1]) end
        n = field(QDB.Item, e[1], "name")
        if n and lower:find(n:lower(), 1, true) then return getIcon(e[1]) end
    end
    return nil
end

-- Objective progress: each look compares with the last one. Item and object objectives (something picked up)
-- show a toast; any quest that turns complete shows one too.
local progress = {}            -- questID -> { complete, [i] = numFulfilled }
local function finisherName(questID)
    local by = field(QDB.Quest, questID, "finishedBy")
    if type(by) ~= "table" then return nil end
    local npc = by[1] and by[1][1]
    local obj = by[2] and by[2][1]
    return (npc and field(QDB.Npc, npc, "name")) or (obj and field(QDB.Object, obj, "name"))
end

local function checkProgress()
    local show = settings().lootToast and GetTime() >= C.progressQuiet
    local seen = {}
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID and not info.isHidden then
            local id = info.questID
            seen[id] = true
            local old = progress[id]
            local now = {
                complete = C_QuestLog.IsComplete(id) and true or false,
                failed = C_QuestLog.IsFailed and C_QuestLog.IsFailed(id) and true or false,
            }
            local title = info.title or ("#" .. id)
            -- The pick-up that finishes the quest shows only the "ready to turn in" card, not both.
            local completing = show and old and now.complete and not old.complete and not now.failed
            if completing then
                for j = #toasts, 1, -1 do
                    if toasts[j].key:find("^p:" .. id .. ":") then table.remove(toasts, j) end
                end
            end
            for k, obj in ipairs(C_QuestLog.GetQuestObjectives(id) or {}) do
                now[k] = obj.numFulfilled or 0
                if show and not completing and old and old[k] and now[k] > old[k] and obj.text and obj.text ~= ""
                    and (obj.type == "item" or obj.type == "object") then
                    -- "Linen Cloth: 3/10" -> name and count, shown apart.
                    local need = obj.numRequired or 0
                    local name = obj.text:gsub("%s*:?%s*%d+%s*/%s*%d+%s*", " "):gsub("^%s+", ""):gsub("%s+$", "")
                    if name == "" then name = obj.text end
                    toast("p:" .. id .. ":" .. k, {
                        title = name, sub = title, icon = objectiveIcon(id, obj.text),
                        right = need > 0 and (now[k] .. "/" .. need) or nil,
                        frac = need > 0 and now[k] / need or nil,
                        done = obj.finished, color = obj.finished and C.done or C.accent,
                        gain = now[k] - old[k], hold = TOAST_HOLD_LOOT,
                        fromFrac = need > 0 and old[k] / need or nil })
                end
            end
            if show and old and now.failed and not old.failed then
                toast("f:" .. id, { title = title, sub = FAILED or "Failed", right = FAILED or "Failed", color = C.warn })
            elseif show and old and now.complete and not old.complete then
                local who = finisherName(id)
                toast("c:" .. id, { title = title, sub = who and L.QT_ENDS:format(who) or L.QT_COMPLETE,
                    right = L.QT_TOAST_READY, done = true, color = C.done, npc = finisherNpc(id) })
                PlaySound((SOUNDKIT and SOUNDKIT.IG_QUEST_LIST_COMPLETE) or 878, "Master")
            end
            progress[id] = now
        end
    end
    for id in pairs(progress) do
        if not seen[id] then progress[id] = nil end
    end
end

local progressPending = false
function queueProgress()
    if progressPending then return end
    progressPending = true
    C_Timer.After(0.1, perfed("progress toasts", function()
        progressPending = false
        checkProgress()
    end))
end
end -- toasts

-- For the Tracker/ files after this one.
S.makeToasts, S.queueProgress, S.toast = makeToasts, queueProgress, toast
