-- Quest Tracker Pro, tracker: The alert: our own movable frame, shown only where something is to be done.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, field, getIcon, itemName, nowState, settings = S.QDB, S.field, S.getIcon, S.itemName, S.nowState, S.settings

---------------------------------------------------------------------------
-- The alert: our own movable frame (drag it; right-click closes), shown only where something is to be done.
---------------------------------------------------------------------------

-- Its own state stays in this scope (Lua allows 200 locals alive at once in a file); these names are used further down.
local makePortrait, setPortrait, finisherNpc, placeAlert, makeAlert, showAlert, alertNow
do
local ALERT_AGAIN = 20      -- seconds before the same quest alerts again
local lastAlert = {}        -- questID -> when it last alerted
local ALERT_HOLD = 10        -- seconds the alert stays after the reason for it is gone
local ALERT_MAX = 45         -- it never stays longer than this

-- An NPC's face: a portrait model of the creature, on a dark square. Shown for the NPC a quest is turned in to.
local FACE_ZOOM = 0.75      -- portrait camera: 1 = the face only (odd creatures crop badly), 0 = the whole body
local FACE_DISTANCE = 1.1   -- a little further back, so heads and horns are not cut off

local function framePortrait(m)
    pcall(m.SetPortraitZoom, m, FACE_ZOOM)
    if m.SetCamDistanceScale then pcall(m.SetCamDistanceScale, m, FACE_DISTANCE) end
    if m.SetPosition then pcall(m.SetPosition, m, 0, 0, 0) end
    if m.SetFacing then pcall(m.SetFacing, m, 0) end
end

-- Faces: a flat round portrait of the creature (as the Dungeon Journal shows its bosses), drawn from its display
-- ID. The display ID: the Dungeon Journal's when it knows it, else asked once of a hidden model (the client may
-- have to fetch the creature first) and kept across sessions. Without the portrait API: a 3D model of the head.
C.facePortraits = type(SetPortraitTextureFromCreatureDisplayID) == "function"
C.faceWaiting = {} -- npc -> { host = true }
C.faceQueue = {}
function C.faceDisplayID(npc)
    local s = settings()
    local mine = type(s.faceIDs) == "table" and s.faceIDs[npc]
    if mine then return mine end
    local fdj = _G.ForeverDungeonJournal_NS
    local id = type(fdj) == "table" and type(fdj.STATIC_DISPLAY_IDS) == "table" and fdj.STATIC_DISPLAY_IDS[npc]
    if type(id) == "number" and id > 0 then return id end
    local fdb = _G.ForeverDungeonJournalDB
    id = type(fdb) == "table" and type(fdb.displayIDs) == "table" and fdb.displayIDs[npc]
    if type(id) == "number" and id > 0 then return id end
    return nil
end
-- One creature at a time on a hidden model: its display ID once loaded (3 s at most; tried again later, 5 times).
function C.faceResolveNext()
    local r = C.faceResolver
    if not r then
        r = CreateFrame("PlayerModel", nil, UIParent)
        r:SetSize(1, 1)
        r:SetPoint("CENTER")
        r:SetAlpha(0)
        r:Hide()
        C.faceResolver = r
        C.faceTries = {}
        r:SetScript("OnUpdate", function(self, elapsed)
            local npc = self.npc
            if not npc then
                self:Hide()
                return
            end
            self.elapsed = self.elapsed + elapsed
            if self.elapsed < 0.1 then return end
            local ok, id = pcall(self.GetDisplayInfo, self)
            local found = ok and type(id) == "number" and id > 0 and id ~= self.before
            if found or self.elapsed >= 3 then
                self.npc = nil
                if self.ClearModel then pcall(self.ClearModel, self) end
                if found then
                    local s = settings()
                    if type(s.faceIDs) ~= "table" then s.faceIDs = {} end
                    s.faceIDs[npc] = id
                    for host in pairs(C.faceWaiting[npc] or C.none) do
                        if host.npc == npc then host.refresh(host, true) end
                    end
                    C.faceWaiting[npc] = nil
                else
                    C.faceTries[npc] = (C.faceTries[npc] or 0) + 1
                    if C.faceTries[npc] < 5 then
                        C_Timer.After(2, function() C.faceQueue[#C.faceQueue + 1] = npc; C.faceResolveNext() end)
                    end
                end
                C.faceResolveNext()
            end
        end)
    end
    if r.npc then return end
    local npc = table.remove(C.faceQueue, 1)
    while npc and C.faceDisplayID(npc) do npc = table.remove(C.faceQueue, 1) end
    if not npc then return end
    r.npc, r.elapsed = npc, 0
    if r.ClearModel then pcall(r.ClearModel, r) end
    local ok, before = pcall(r.GetDisplayInfo, r)
    r.before = ok and before or nil
    r:Show()
    if not pcall(r.SetCreature, r, npc) then r.elapsed = 3 end
end
function C.faceWant(host, npc)
    local w = C.faceWaiting[npc]
    if not w then
        w = setmetatable({}, { __mode = "k" })
        C.faceWaiting[npc] = w
        C.faceQueue[#C.faceQueue + 1] = npc
    end
    w[host] = true
    C.faceResolveNext()
end

function makePortrait(parent, size)
    local m = CreateFrame("Frame", nil, parent)
    m:SetSize(size, size)
    m.tex = m:CreateTexture(nil, "ARTWORK")
    m.tex:SetAllPoints()
    -- No face yet (or none to be had): a dim question mark in a round frame.
    m.none = m:CreateTexture(nil, "BORDER")
    m.none:SetPoint("CENTER")
    m.none:SetSize(size * 0.62, size * 0.62)
    m.none:SetTexture("Interface/Icons/INV_Misc_QuestionMark")
    if m.none.SetDesaturated then m.none:SetDesaturated(true) end
    m.none:SetAlpha(0.5)
    if m.none.SetMask then pcall(m.none.SetMask, m.none, "Interface/CharacterFrame/TempPortraitAlphaMask") end
    -- force: a new NPC (or its display ID just found).
    local function frame(self, force)
        local npc = self.npc
        if not npc then return end
        local id = C.facePortraits and C.faceDisplayID(npc)
        if id then
            if self.model then self.model:Hide() end
            if force == true or self.shownID ~= id then
                self.shownID = id
                local ok = pcall(SetPortraitTextureFromCreatureDisplayID, self.tex, id)
                self.tex:SetShown(ok)
                self.none:SetShown(not ok)
            end
            return
        end
        self.shownID = nil
        self.tex:Hide()
        if C.facePortraits then
            self.none:Show()
            C.faceWant(self, npc)
            return
        end
        -- No portrait API: the model, framed on the head.
        self.none:Hide()
        local mod = self.model
        if not mod then
            mod = CreateFrame("PlayerModel", nil, self)
            mod:SetAllPoints()
            pcall(mod.SetScript, mod, "OnModelLoaded", framePortrait)
            self.model = mod
        end
        mod:Show()
        if force == true then
            if mod.ClearModel then mod:ClearModel() end
            pcall(mod.SetCreature, mod, npc)
            framePortrait(mod)
        end
    end
    m.refresh = frame
    return m
end

function setPortrait(m, npc)
    if m.npc == npc then return end
    m.npc = npc
    m.refresh(m, true)
end

-- The NPC a quest is turned in to (nil when it is an object).
function finisherNpc(questID)
    local by = field(QDB.Quest, questID, "finishedBy")
    return type(by) == "table" and by[1] and by[1][1] or nil
end

function placeAlert()
    local pos = settings().alertPos
    C.alertFrame:ClearAllPoints()
    if pos then
        local x, y = pos[3], pos[4]
        if MonraScale then x, y = MonraScale.FromSaved(C.alertFrame, x, y) end
        C.alertFrame:SetPoint(pos[1], UIParent, pos[2], x, y)
    else
        C.alertFrame:SetPoint("TOP", UIParent, "TOP", 0, -115)
    end
end

function makeAlert()
    local f = CreateFrame("Frame", "QuestTrackerProAlertFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    if ns.PadWindow then ns.PadWindow(f, { beside = true, withRoot = true, onCancel = function() f:Hide() end,
        secureButton = function() return C.alertBtn end }) end
    f:SetSize(420, 60)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    -- Click-through, except while shown for placing: an alert in the middle of the screen must not eat clicks
    -- meant for the world, in a fight least of all.
    f:EnableMouse(false)
    f:RegisterForDrag("LeftButton")
    -- Soft top sheen + left accent bar (matches the toast cards and tracker).
    f.sheen = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    f.sheen:SetPoint("TOPLEFT", 1, -1)
    f.sheen:SetPoint("TOPRIGHT", -1, -1)
    f.sheen:SetHeight(24)
    f.sheen:SetColorTexture(1, 1, 1, 1)
    if f.sheen.SetGradient and CreateColor then
        f.sheen:SetGradient("VERTICAL", CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, 0.06))
    else
        f.sheen:SetAlpha(0.03)
    end
    f.stripe = f:CreateTexture(nil, "BORDER")
    f.stripe:SetPoint("TOPLEFT", 1, -1)
    f.stripe:SetPoint("BOTTOMLEFT", 1, 1)
    f.stripe:SetWidth(3)
    f.stripe:SetColorTexture(C.done[1], C.done[2], C.done[3], 0.95)

    f.iconFrame = f:CreateTexture(nil, "BORDER")
    f.iconFrame:SetSize(42, 42)
    f.iconFrame:SetPoint("LEFT", 11, 0)
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetSize(40, 40)
    f.icon:SetPoint("CENTER", f.iconFrame, "CENTER")
    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    f.badgeBg = f:CreateTexture(nil, "BORDER")
    f.badgeBg:SetPoint("TOPRIGHT", -10, -9)
    f.badgeBg:SetHeight(18)
    f.badgeBg:SetColorTexture(C.done[1], C.done[2], C.done[3], 0.16)
    f.badge = f:CreateFontString(nil, "OVERLAY", C.nfont.text)
    f.badge:SetPoint("CENTER", f.badgeBg, "CENTER", 0, 0)
    f.badge:SetTextColor(C.done[1], C.done[2], C.done[3])

    f.text = f:CreateFontString(nil, "OVERLAY", C.nfont.alert)
    f.text:SetJustifyH("LEFT")
    f.text:SetJustifyV("TOP")
    f.text:SetWordWrap(true)
    f.sub = f:CreateFontString(nil, "OVERLAY", C.nfont.text)
    f.sub:SetJustifyH("LEFT")
    f.sub:SetJustifyV("TOP")
    f.sub:SetWordWrap(true)
    f.sub:SetTextColor(C.dim[1], C.dim[2], C.dim[3])

    -- Distances are not shown (the player sees how far it is): kept as a no-op for its callers.
    f.updateDist = function() end
    f:SetScript("OnDragStart", function(self)
        self.held = true
        self:StartMoving()
    end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        self.held = false
        self.hideAt = GetTime() + ALERT_HOLD
        local point, _, relativePoint, x, y = self:GetPoint()
        if MonraScale then x, y = MonraScale.ToSaved(self, x, y) end
        settings().alertPos = { point, relativePoint, x, y }
    end)
    f:SetScript("OnMouseUp", function(self, mouse)
        if mouse == "RightButton" then
            self:Hide()
        elseif mouse == "LeftButton" and self.click and not self.pinned then
            local click = self.click
            self:Hide()
            click()
        end
    end)
    f:SetScript("OnHide", function(self)
        self.pinned, self.click = false, nil
        self:EnableMouse(false)
    end)
    -- Fades out after a few seconds; not while dragged or shown for placing.
    f:SetScript("OnUpdate", function(self)
        if self.held or self.pinned then
            self:SetAlpha(1)
            return
        end
        local t = GetTime()
        -- A clickable alert stays while the mouse is on it.
        if self.click and self:IsMouseOver() then self.hideAt = math.max(self.hideAt, t + 1) end
        -- Stays while the item is still to be used right here.
        if self.questID and nowState[self.questID] and t - self.shownAt < ALERT_MAX then
            self.hideAt = math.max(self.hideAt, t + 3)
        end
        local left = self.hideAt - t
        if left <= 0 then
            self:Hide()
        else
            local a = math.min(1, left)
            if math.abs(self:GetAlpha() - a) > 0.002 then self:SetAlpha(a) end
        end
    end)
    f:Hide()
    C.alertFrame = f

    -- "Use <item> here": the alert's icon is a secure button, so a click on it uses the item. The rest of the
    -- alert stays click-through. A secure button is armed and shown out of combat only; in a fight it keeps the
    -- item it had, and goes invisible (alpha) when that is not the alert's.
    local function syncAlertBtn(b)
        local a = C.alertFrame
        local want = a and a:IsShown() and a.useItemID and a.iconFrame:IsShown() or false
        if InCombatLockdown() then
            b:SetAlpha(want and b.armedID == a.useItemID and a:GetAlpha() or 0)
            return
        end
        if not want then
            if b:IsShown() then b:Hide() end
            return
        end
        if b.armedID ~= a.useItemID then
            b.armedID = a.useItemID
            b:SetAttribute("type", "item")
            b:SetAttribute("item", "item:" .. a.useItemID)
        end
        -- (by screen coordinates, never anchored to the alert: a secure button anchored to a frame makes that frame
        -- protected too, and it could then not be shown or hidden in a fight)
        if MonraScale and a.GetScale then b:SetScale(a:GetScale()) end -- (the alert's size: it stands on UIParent)
        local left, bottom, height = a:GetLeft(), a:GetBottom(), a:GetHeight()
        if left and bottom and height then
            local s = a:GetEffectiveScale() / b:GetEffectiveScale()
            local x, y = (left + 10 + (b.hi or 1) + 21) * s, (bottom + height / 2) * s
            if b.px ~= x or b.py ~= y then
                b.px, b.py = x, y
                b:ClearAllPoints()
                b:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x, y)
            end
        end
        b:SetFrameStrata(a:GetFrameStrata())
        b:SetFrameLevel(a:GetFrameLevel() + 10)
        b:SetAlpha(a:GetAlpha())
        if not b:IsShown() then b:Show() end
    end
    C.syncAlertBtn = syncAlertBtn
    -- (where on the alert the button goes; syncAlertBtn puts it there)
    local function placeAlertBtn(b, hi)
        b.hi, b.px = hi or 1, nil
    end
    C.placeAlertBtn = placeAlertBtn
    function C.ensureAlertBtn()
        local b = C.alertBtn
        if b then return b end
        if InCombatLockdown() then return nil end
        b = CreateFrame("Button", "QuestTrackerProAlertUse", UIParent, "SecureActionButtonTemplate")
        b:SetSize(42, 42)
        placeAlertBtn(b, C.backdrop and C.backdrop.headerInset)
        b:RegisterForClicks("AnyUp", "AnyDown")
        b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
        b:SetScript("OnEnter", function(self)
            if not self.armedID then return end
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetItemByID(self.armedID)
            GameTooltip:AddLine(L.QT_ITEM_TIP, 0.4, 1, 0.4, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", ns.HideTooltip)
        b:SetScript("OnUpdate", syncAlertBtn)
        b:Hide()
        C.alertBtn = b
        return b
    end
    C.ensureAlertBtn()

    function C.skinAlert()
        if not C.alertFrame then return end
        local c = C.alertFrame.questID and C.done or C.accent
        local hi = (C.backdrop and C.backdrop.headerInset) or 1
        C.setBackdrop(C.alertFrame, math.max(0.88, C.bg[4] or 0.94), { c[1], c[2], c[3], 0.55 })
        local side = C.backdrop and C.backdrop.stripeInset or hi
        C.alertFrame.sheen:ClearAllPoints()
        C.alertFrame.sheen:SetPoint("TOPLEFT", hi, -hi)
        C.alertFrame.sheen:SetPoint("TOPRIGHT", -hi, -hi)
        C.alertFrame.stripe:ClearAllPoints()
        C.alertFrame.stripe:SetPoint("TOPLEFT", side, -side)
        C.alertFrame.stripe:SetPoint("BOTTOMLEFT", side, side)
        C.alertFrame.stripe:SetColorTexture(c[1], c[2], c[3], 0.95)
        C.alertFrame.iconFrame:ClearAllPoints()
        C.alertFrame.iconFrame:SetPoint("LEFT", 10 + hi, 0)
        C.alertFrame.iconFrame:SetColorTexture(c[1], c[2], c[3], 0.85)
        if C.alertBtn and not InCombatLockdown() then C.placeAlertBtn(C.alertBtn, hi) end
        C.alertFrame.badgeBg:ClearAllPoints()
        C.alertFrame.badgeBg:SetPoint("TOPRIGHT", -(9 + hi), -(8 + hi))
        C.alertFrame.badgeBg:SetColorTexture(C.done[1], C.done[2], C.done[3], 0.16)
        C.alertFrame.badge:SetTextColor(C.done[1], C.done[2], C.done[3])
        C.alertFrame.text:SetTextColor(c[1], c[2], c[3])
        C.alertFrame.sub:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
    end
    C.skinAlert()
    placeAlert()
    if MonraScale then MonraScale.Register(C.alertFrame, { place = placeAlert }) end
end

-- pinned: stays until right-clicked (used to place it). sub: a second, smaller line. questID: the alert stays
-- while that quest's item is still to be used right here. dist: yards shown in a top-right badge.
-- click: a function run on a left click (the alert then takes the mouse while shown).
function showAlert(msg, icon, pinned, sub, questID, dist, click)
    if not C.alertFrame or (not pinned and C.onTaxi()) then return end
    local f = C.alertFrame
    local hi = (C.backdrop and C.backdrop.headerInset) or 1
    local w = f:GetWidth() or 420
    local c = questID and C.done or C.accent
    if f.SetBackdropBorderColor then f:SetBackdropBorderColor(c[1], c[2], c[3], 0.55) end
    if f.qtpShaped then ns.Shapes.Recolor(f, nil, { c[1], c[2], c[3], 0.55 }) end
    f.stripe:SetColorTexture(c[1], c[2], c[3], 0.95)
    f.iconFrame:SetColorTexture(c[1], c[2], c[3], 0.85)
    -- icon: a texture, or { npc = id } for the NPC's face in place of an icon.
    local face = type(icon) == "table" and icon.npc or nil
    -- The coloured square frames an item icon only: a face is round, and the square showed in its corners.
    f.iconFrame:SetShown(icon ~= nil and not face)
    f.icon:SetShown(icon ~= nil and not face)
    if icon and not face then f.icon:SetTexture(icon) end
    if face then
        if not f.portrait then
            f.portrait = makePortrait(f, 42)
            f.portrait:SetPoint("CENTER", f.iconFrame, "CENTER")
        end
        f.portrait:Show()
        setPortrait(f.portrait, face)
        f.portrait.refresh(f.portrait, true)
    elseif f.portrait then
        f.portrait:Hide()
    end

    f.badgeBg:Hide()
    f.badge:Hide()
    local badgeW = 0

    local leftX = icon and (61 + hi) or (13 + hi)
    local textW = math.max(120, w - leftX - (11 + hi) - badgeW)
    local subW = math.max(120, w - leftX - (11 + hi))
    f.text:SetTextColor(c[1], c[2], c[3])
    f.text:SetWidth(textW)
    f.text:SetText(msg or "")
    local th = math.ceil(f.text:GetStringHeight())
    local sh = 0
    if sub and sub ~= "" then
        f.sub:SetWidth(subW)
        f.sub:SetText(sub)
        f.sub:Show()
        sh = math.ceil(f.sub:GetStringHeight()) + 4
    else
        f.sub:SetText("")
        f.sub:Hide()
    end
    local totalH = th + sh
    local minH = icon and 60 or 38
    local frameH = math.max(minH, totalH + 20)
    local topPad = math.max(10, math.floor((frameH - totalH) / 2))
    f:SetHeight(frameH)
    f.text:ClearAllPoints()
    f.text:SetPoint("TOPLEFT", f, "TOPLEFT", leftX, -topPad)
    f.sub:ClearAllPoints()
    f.sub:SetPoint("TOPLEFT", f.text, "BOTTOMLEFT", 0, -4)

    f.questID = questID
    f.useItemID = nil
    f.shownAt = GetTime()
    f.hideAt = GetTime() + ALERT_HOLD
    f.pinned = pinned
    f.click = click
    f:EnableMouse((pinned or click) and true or false)
    f:SetAlpha(1)
    f:Show()
    if not pinned then PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959, "Master") end
end

function alertNow(w, mob, dist)
    if not settings().itemAlert then return end
    local t = GetTime()
    if lastAlert[w.questID] and t - lastAlert[w.questID] < ALERT_AGAIN then return end
    lastAlert[w.questID] = t
    local name = itemName(w.item.itemID)
    local msg
    if w.item.talk then
        msg = mob and L.QT_USE_TALK:format(name, mob) or L.QT_USE_HERE:format(name)
    else
        msg = mob and L.QT_USE_ON:format(name, mob) or L.QT_USE_HERE:format(name)
    end
    local sub = (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(w.questID)) or ("#" .. w.questID)
    showAlert(msg, w.item.tex or (getIcon and getIcon(w.item.itemID)), false, sub, w.questID, dist)
    -- (the icon is clickable: it uses the item)
    if C.alertFrame then
        C.alertFrame.useItemID = w.item.itemID
        local b = C.ensureAlertBtn()
        if b then C.syncAlertBtn(b) end
    end
end
end -- (alert scope)

-- For the Tracker/ files after this one.
S.alertNow, S.finisherNpc, S.makeAlert, S.makePortrait, S.placeAlert, S.setPortrait = alertNow, finisherNpc, makeAlert, makePortrait, placeAlert, setPortrait
S.showAlert = showAlert
