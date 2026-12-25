-- Quest Tracker Pro, tracker: Blizzard's own quest messages, and the quest item buttons (one per quest, and the big one).
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local BIG_SIZE, FONT_TEXT, FONT_TITLE, ITEM_SIZE, alertNow, getCooldown = S.BIG_SIZE, S.FONT_TEXT, S.FONT_TITLE, S.ITEM_SIZE, S.alertNow, S.getCooldown
local getCount, getIcon, isNow, itemButtons, itemName, nearbyNpcs = S.getCount, S.getIcon, S.isNow, S.itemButtons, S.itemName, S.nearbyNpcs
local nowState, playerPos, settings, wants = S.nowState, S.playerPos, S.settings, S.wants

-- Blizzard's own quest messages (the yellow text at the top of the screen: "Linen Cloth: 3/10", an objective or
-- quest done) while our notifications show the same. Every other message still goes to Blizzard's frame.
do
    local NAMES = { ERR_QUEST_ADD_ITEM_SII = true, ERR_QUEST_ADD_FOUND_SII = true,
        ERR_QUEST_OBJECTIVE_COMPLETE_S = true, ERR_QUEST_UNKNOWN_COMPLETE = true }
    local patterns
    -- A format string as a whole-message pattern: "%s: %d/%d" -> "^.-: .-/.-$".
    local function toPattern(fmt)
        local p = fmt:gsub("%%%d?%$?[sd]", "\001"):gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"):gsub("\001", ".-")
        return "^" .. p .. "$"
    end
    local function questMessage(msgType, msg)
        if msgType and GetGameMessageInfo then
            local ok, name = pcall(GetGameMessageInfo, msgType)
            if ok and type(name) == "string" then return NAMES[name] == true end
        end
        if type(msg) ~= "string" or (issecretvalue and issecretvalue(msg)) then return false end
        if not patterns then
            patterns = {}
            for name in pairs(NAMES) do
                local fmt = _G[name]
                if type(fmt) == "string" and fmt ~= "" then patterns[#patterns + 1] = toPattern(fmt) end
            end
        end
        for _, p in ipairs(patterns) do
            if msg:match(p) then return true end
        end
        return false
    end
    local relay = CreateFrame("Frame")
    relay:SetScript("OnEvent", perfed("item button relay", function(_, event, ...)
        local msgType, msg = ...
        if type(msgType) == "string" then msgType, msg = nil, msgType end -- older clients: the message only
        if questMessage(msgType, msg) then return end
        local handler = UIErrorsFrame and UIErrorsFrame:GetScript("OnEvent")
        if handler then handler(UIErrorsFrame, event, ...) end
    end))
    local hidden = false
    function C.hideBlizzQuestMessages(on)
        on = (on and UIErrorsFrame ~= nil) and true or false
        if on == hidden then return end
        hidden = on
        if on then
            UIErrorsFrame:UnregisterEvent("UI_INFO_MESSAGE")
            relay:RegisterEvent("UI_INFO_MESSAGE")
        else
            relay:UnregisterEvent("UI_INFO_MESSAGE")
            UIErrorsFrame:RegisterEvent("UI_INFO_MESSAGE")
        end
    end
end

-- The item buttons' helpers stay in this scope (Lua allows 200 locals alive at once in a file); these names are
-- used further down.
local updateCooldown, placeBig, makeBig, syncItems, checkNow
do
local function setGlow(b, on)
    if on then
        b.glow:Show()
        if not b.pulse:IsPlaying() then b.pulse:Play() end
    else
        b.pulse:Stop()
        b.glow:Hide()
    end
end

function updateCooldown(b)
    if not (b.itemID and getCooldown) then return end
    local start, duration, enable = getCooldown(b.itemID)
    if issecretvalue and (issecretvalue(start) or issecretvalue(duration) or issecretvalue(enable)) then return end
    if start and CooldownFrame_Set then CooldownFrame_Set(b.cd, start, duration, enable) end
end

-- Picks "left" or "right" for a tooltip beside a widget (the tracker or a details row), favoring the side with more room.
function C.tipSideFor(widget, ref)
    ref = ref or C.frame or widget
    local l, r = ref and ref:GetLeft(), ref and ref:GetRight()
    if not (l and r) then return "left" end
    local s = ref:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local spaceLeft = l * s
    local spaceRight = (UIParent:GetWidth() or 0) - r * s
    return spaceLeft >= spaceRight and "left" or "right"
end

local function itemEnter(self)
    if not self.itemID then return end
    C.hideCard()
    GameTooltip:SetOwner(self, C.tipSideFor(self) == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
    if self.logIndex and self.special and GameTooltip.SetQuestLogSpecialItem then
        GameTooltip:SetQuestLogSpecialItem(self.logIndex)
    else
        GameTooltip:SetItemByID(self.itemID)
    end
    if settings().itemAlert and nowState[self.questID] then GameTooltip:AddLine(L.QT_USE_NOW, 0.3, 1, 0.3) end
    GameTooltip:AddLine(L.QT_ITEM_TIP, 0.4, 1, 0.4, true)
    GameTooltip:Show()
end

-- The item buttons' shape: each texture gets a mask of its own size (the icon's rim then shows all round), and the
-- cooldown swipe takes the same shape.
local MASKS = { round = "MaskRound", circle = "MaskCircle", hex = "MaskHex" }
function C.shapeIcon(owner, ...)
    local file = MASKS[C.itemShape or ""]
    if not (file or owner.qtpShapedIcon) or not owner.CreateMaskTexture then return end
    owner.qtpShapedIcon = true
    file = file and ("Interface\\AddOns\\QuestTrackerPro\\Media\\" .. file) or "Interface\\Buttons\\WHITE8X8"
    for i = 1, select("#", ...) do
        local t = select(i, ...)
        if t and t.AddMaskTexture then
            if not t.qtpMask then
                t.qtpMask = owner:CreateMaskTexture()
                t.qtpMask:SetAllPoints(t)
                t:AddMaskTexture(t.qtpMask)
            end
            -- (no shape again: a plain white mask lets everything through)
            t.qtpMask:SetTexture(file, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        end
    end
    local cd = owner.cd
    if cd and cd.SetSwipeTexture then
        pcall(cd.SetSwipeTexture, cd, file)
        if cd.SetSwipeColor then pcall(cd.SetSwipeColor, cd, 0, 0, 0, 0.8) end
    end
end

-- What a quest item button looks like: on screen and in the settings' picture.
local function dressItemButton(b, size)
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(C.itemBorder[1], C.itemBorder[2], C.itemBorder[3], C.itemBorder[4] or 1)
    b.bg = bg
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 1, -1)
    b.icon:SetPoint("BOTTOMRIGHT", -1, 1)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.cd = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
    b.cd:SetAllPoints(b.icon)
    b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    b.count:SetPoint("BOTTOMRIGHT", -1, 1)
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    C.shapeIcon(b, bg, b.icon, b.GetHighlightTexture and b:GetHighlightTexture())
    b.glow = b:CreateTexture(nil, "OVERLAY")
    b.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    b.glow:SetBlendMode("ADD")
    b.glow:SetVertexColor(0.3, 1, 0.3)
    b.glow:SetPoint("CENTER")
    b.glow:SetSize(size * 1.9, size * 1.9)
    b.glow:Hide()
    b.pulse = b.glow:CreateAnimationGroup()
    b.pulse:SetLooping("BOUNCE")
    local fade = b.pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.25)
    fade:SetDuration(0.5)
end

local function makeItemButton(name, size)
    local b = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate")
    b:SetSize(size, size)
    b:SetFrameStrata("MEDIUM")
    -- The secure template picks the down or up edge itself, following the ActionButtonUseKeyDown setting.
    b:RegisterForClicks("AnyUp", "AnyDown")
    b:SetAttribute("type", "item")
    dressItemButton(b, size)
    b:SetScript("OnEnter", itemEnter)
    b:SetScript("OnLeave", ns.HideTooltip)
    b:Hide()
    return b
end

-- Out of combat only: points a button at a wanted item.
local function armItem(b, w)
    if b.itemID ~= w.item.itemID then
        b:SetAttribute("item", "item:" .. w.item.itemID)
        b.itemID = w.item.itemID
    end
    b.armedW = w
    b.questID, b.logIndex, b.special = w.questID, w.item.logIndex, w.item.special
    b.icon:SetTexture(w.item.tex or (getIcon and getIcon(w.item.itemID)) or 134400)
    local n = getCount(w.item.itemID) or 0
    b.count:SetText(n > 1 and n or "")
    updateCooldown(b)
end

local function bigLabel()
    if not C.big or not C.big:IsShown() then return end
    if nowState[C.big.questID] then
        C.big.label:SetText(L.QT_USE_NOW)
        C.big.label:SetTextColor(0.3, 1, 0.3)
    else
        local w
        for _, x in ipairs(wants) do
            if x.questID == C.big.questID then
                w = x
                break
            end
        end
        C.big.label:SetText(w and itemName(w.item.itemID) or "")
        C.big.label:SetTextColor(0.8, 0.8, 0.8)
    end
end

local function refreshGlows()
    local glowOn = settings().itemAlert
    for _, b in ipairs(itemButtons) do
        if b:IsShown() then setGlow(b, glowOn and nowState[b.questID]) end
    end
    if C.big and C.big:IsShown() then
        setGlow(C.big, nowState[C.big.questID])
        bigLabel()
    end
end

-- A still copy of the big button for the settings, glowing as when the item is to be used. Returns it and the
-- height it takes with its label.
function ns.ItemButtonPicture(parent, icon)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(BIG_SIZE, BIG_SIZE)
    dressItemButton(b, BIG_SIZE)
    b.icon:SetTexture(icon)
    b.label = b:CreateFontString(nil, "OVERLAY", FONT_TITLE)
    b.label:SetPoint("BOTTOM", b, "TOP", 0, 6)
    b.label:SetText(L.QT_USE_NOW)
    b.label:SetTextColor(0.3, 1, 0.3)
    setGlow(b, true)
    return b, BIG_SIZE
end

function placeBig()
    local pos = settings().itemPos
    C.big:ClearAllPoints()
    if pos then
        local x, y = pos[3], pos[4]
        if MonraScale then x, y = MonraScale.FromSaved(C.big, x, y) end
        C.big:SetPoint(pos[1], UIParent, pos[2], x, y)
    else
        C.big:SetPoint("CENTER", UIParent, "CENTER", 0, -190)
    end
end

function makeBig()
    C.big = makeItemButton("QuestTrackerProItemNow", BIG_SIZE)
    C.big:SetFrameStrata("HIGH")
    C.big:SetMovable(true)
    C.big:SetClampedToScreen(true)
    C.big:RegisterForDrag("LeftButton")
    C.big.label = C.big:CreateFontString(nil, "OVERLAY", FONT_TITLE)
    C.big.label:SetPoint("BOTTOM", C.big, "TOP", 0, 6)
    C.big:SetScript("OnDragStart", function(self)
        if IsShiftKeyDown() and not InCombatLockdown() then
            self.moving = true
            self:StartMoving()
        end
    end)
    -- Only after a real move: a secure button must not be touched in combat (a drag without Shift ends here too).
    C.big:SetScript("OnDragStop", function(self)
        if not self.moving then return end
        self.moving = false
        if InCombatLockdown() then return end
        self:StopMovingOrSizing()
        local point, _, relativePoint, x, y = self:GetPoint()
        if MonraScale then x, y = MonraScale.ToSaved(self, x, y) end
        settings().itemPos = { point, relativePoint, x, y }
    end)
    placeBig()
    if MonraScale then MonraScale.Register(C.big, { place = placeBig }) end
end

function C.skinItemButtons()
    local c = C.itemBorder
    if C.big and C.big.bg then
        C.big.bg:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
        C.shapeIcon(C.big, C.big.bg, C.big.icon, C.big.GetHighlightTexture and C.big:GetHighlightTexture())
    end
    for _, b in ipairs(itemButtons) do
        if b.bg then
            b.bg:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
            C.shapeIcon(b, b.bg, b.icon, b.GetHighlightTexture and b:GetHighlightTexture())
        end
    end
end

-- Places the small buttons beside their quest titles and picks the big button's item. Out of combat only;
-- in combat it waits for PLAYER_REGEN_ENABLED.
-- moveOnly (per-frame callers: dragging, resizing, scrolling): only follows the lines; buttons already armed for
-- the same wanted item keep their icon, count and cooldown, and the big button and glows are left alone.
-- The item to use again (C.bigUse: the Elemental Attractor in a dungeon, its buff off) in a tab that slides out of
-- the tracker's side, the one with more room. Its icon moves with the slide; the secure button that uses the item
-- is laid over the icon once the tab is out (out of combat: a secure button cannot be moved in combat).
C.USE_TAB_W, C.USE_TAB_H, C.USE_TAB_ICON, C.USE_TAB_TIME = 168, 34, 26, 0.25
function C.placeUseTab(t)
    if not (t and C.frame) then return end
    local p = t.p or 1
    local ease = 1 - (1 - p) * (1 - p)
    local off = (1 - ease) * (C.USE_TAB_W - 8)
    t:ClearAllPoints()
    if t.side == "left" then
        t:SetPoint("TOPRIGHT", C.frame, "TOPLEFT", off - 2, -2)
    else
        t:SetPoint("TOPLEFT", C.frame, "TOPRIGHT", 2 - off, -2)
    end
    t:SetAlpha(ease)
    local b = t.btn
    if InCombatLockdown() then return end
    -- (the tab and its button stand on UIParent: they take the tracker's size)
    if MonraScale and C.frame.GetScale then
        t:SetScale(C.frame:GetScale())
        b:SetScale(C.frame:GetScale())
    end
    if p < 1 then
        if b:IsShown() then b:Hide() end
        return
    end
    local l, top = t.icon:GetLeft(), t.icon:GetTop()
    if not (l and top) then return end
    local s = t.icon:GetEffectiveScale() / b:GetEffectiveScale()
    local px, py = l * s, top * s
    if b.px ~= px or b.py ~= py or not b:IsShown() then
        b.px, b.py = px, py
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", px, py)
        b:SetFrameStrata(t:GetFrameStrata())
        b:SetFrameLevel(t:GetFrameLevel() + 5)
        b:Show()
    end
end
-- The item's cooldown on the tab: the sweep on the icon, the time left as its second line, the icon grey; ready:
-- a gold glow pulsing round the icon.
function C.cdText(sec)
    if sec >= 3600 then return ("%dh %dm"):format(math.floor(sec / 3600), math.floor(sec % 3600 / 60)) end
    if sec >= 60 then return ("%dm %ds"):format(math.floor(sec / 60), math.floor(sec % 60)) end
    return ("%ds"):format(math.max(1, math.floor(sec)))
end
function C.useTabCooldown(t)
    if not (t and t.itemID) then return end
    -- Asleep in the sleeping bag: the countdown to its last stack instead of the cooldown.
    if t.subFn then
        if t.cdStart then
            t.cdStart = nil
            if t.cd.Clear then pcall(t.cd.Clear, t.cd) else pcall(t.cd.SetCooldown, t.cd, 0, 0) end
        end
        if t.icon.SetDesaturated then t.icon:SetDesaturated(false) end
        if t.btn.icon.SetDesaturated then t.btn.icon:SetDesaturated(false) end
        t.sub:SetText(t.subFn())
        t.sub:SetTextColor(C.done[1], C.done[2], C.done[3])
        if t.glow:IsShown() then
            t.pulse:Stop()
            t.glow:Hide()
        end
        return
    end
    local start, duration, enable
    if getCooldown then
        local ok, a, b, c = pcall(getCooldown, t.itemID)
        if ok and not (issecretvalue and (issecretvalue(a) or issecretvalue(b) or issecretvalue(c))) then
            start, duration, enable = a, b, c
        end
    end
    -- The use button laid over the icon has its own sweep.
    if t.btn:IsShown() then updateCooldown(t.btn) end
    local left = (type(start) == "number" and type(duration) == "number" and enable ~= 0 and enable ~= false
        and start > 0 and duration > 1.5) and (start + duration - GetTime()) or 0
    if left > 0.5 then
        if t.cdStart ~= start then
            t.cdStart = start
            pcall(t.cd.SetCooldown, t.cd, start, duration)
        end
        if t.icon.SetDesaturated then t.icon:SetDesaturated(true) end
        if t.btn.icon.SetDesaturated then t.btn.icon:SetDesaturated(true) end
        t.sub:SetText(L.QT_USE_TAB_CD:format(C.cdText(left)))
        t.sub:SetTextColor(C.warn[1], C.warn[2], C.warn[3])
        if t.glow:IsShown() then
            t.pulse:Stop()
            t.glow:Hide()
        end
    else
        if t.cdStart then
            t.cdStart = nil
            if t.cd.Clear then pcall(t.cd.Clear, t.cd) else pcall(t.cd.SetCooldown, t.cd, 0, 0) end
        end
        if t.icon.SetDesaturated then t.icon:SetDesaturated(false) end
        if t.btn.icon.SetDesaturated then t.btn.icon:SetDesaturated(false) end
        t.sub:SetText(t.baseSub or "")
        t.sub:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
        if not t.glow:IsShown() then
            t.glow:Show()
            t.pulse:Play()
        end
    end
end
-- The item button the pad presses: the one beside the line the pad stands on, else the one offered in the tab,
-- else the big quest item button.
function C.padItemButton()
    local pad = _G.MonraGamepad
    local line = pad and pad.Focused and pad.Focused(C.frame)
    if line then
        for _, b in ipairs(itemButtons) do
            local w = b.armedW
            if b:IsShown() and w and (w.line == line or (line.questID and b.questID == line.questID)) then return b end
        end
    end
    local tab = C.useTab and C.useTab.btn
    if tab and tab:IsShown() then return tab end
    if C.big and C.big:IsShown() then return C.big end
end

-- What to press, shown on that button: Y while the tracker has the pad, else the pad button bound to it, if one is.
do
    local marked
    function C.markPadItem()
        local pad = _G.MonraGamepad
        if not (pad and pad.MarkButton) then return end
        local b, key = C.padItemButton(), nil
        if b and pad.HasPad and pad.HasPad(C.frame) and not InCombatLockdown() then
            key = "PAD4"
        elseif b and GetBindingKey and b:GetName() then
            local bound = GetBindingKey("CLICK " .. b:GetName() .. ":LeftButton")
            key = bound and bound:match("PAD[%w]+$")
        end
        if marked and marked ~= b then pad.MarkButton(marked, nil) end
        marked = b
        if b then pad.MarkButton(b, key, { size = 22, x = -3, y = 3 }) end
    end
    if CreateFrame then
        local f, since = CreateFrame("Frame"), 0
        f:SetScript("OnUpdate", function(_, elapsed)
            since = since + (elapsed or 0)
            if since < 0.2 then return end
            since = 0
            C.markPadItem()
        end)
    end
end

function C.syncUseTab()
    if InCombatLockdown() then return end
    local w = C.bigUse
    local t = C.useTab
    if not (w and C.frame and C.frame:IsShown() and settings().itemButton and not C.demo) then
        if t then
            local was = t:IsShown()
            t:Hide()
            t.btn:Hide()
            t.itemID = nil
            -- (the bound key presses it even while hidden: nothing left for it to use)
            t.btn:SetAttribute("item", nil)
            t.btn.itemID = nil
            -- (the arrow's panel stood under it: up again)
            if was and ns.ArrowPanel then ns.ArrowPanel.Anchor() end
        end
        return
    end
    if not t then
        t = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        t:SetSize(C.USE_TAB_W, C.USE_TAB_H)
        -- A gold strip on the outer edge with a soft gold shade fading in from it, the icon in a dark frame with
        -- the cooldown sweep and a glow when ready, two short lines.
        t.shade = t:CreateTexture(nil, "BACKGROUND", nil, 1)
        t.shade:SetWidth(60)
        t.edge = t:CreateTexture(nil, "BORDER")
        t.edge:SetWidth(2)
        t.iconBg = t:CreateTexture(nil, "BORDER")
        t.iconBg:SetSize(C.USE_TAB_ICON + 2, C.USE_TAB_ICON + 2)
        t.icon = t:CreateTexture(nil, "ARTWORK")
        t.icon:SetSize(C.USE_TAB_ICON, C.USE_TAB_ICON)
        t.icon:SetPoint("CENTER", t.iconBg, "CENTER")
        t.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        t.cd = CreateFrame("Cooldown", nil, t, "CooldownFrameTemplate")
        t.cd:SetAllPoints(t.icon)
        if t.cd.SetHideCountdownNumbers then t.cd:SetHideCountdownNumbers(true) end
        t.glow = t:CreateTexture(nil, "OVERLAY")
        t.glow:SetTexture("Interface/Buttons/UI-ActionButton-Border")
        t.glow:SetBlendMode("ADD")
        t.glow:SetPoint("CENTER", t.icon, "CENTER")
        t.glow:SetSize(C.USE_TAB_ICON * 1.85, C.USE_TAB_ICON * 1.85)
        t.glow:Hide()
        t.pulse = t.glow:CreateAnimationGroup()
        t.pulse:SetLooping("BOUNCE")
        local fade = t.pulse:CreateAnimation("Alpha")
        fade:SetFromAlpha(0.9)
        fade:SetToAlpha(0.25)
        fade:SetDuration(0.8)
        t.title = t:CreateFontString(nil, "OVERLAY", FONT_TEXT)
        t.title:SetWordWrap(false)
        t.sub = t:CreateFontString(nil, "OVERLAY", FONT_TEXT)
        t.sub:SetWordWrap(false)
        -- (named: a key or pad button can be bound to it)
        t.btn = makeItemButton("QuestTrackerProUseTabButton", C.USE_TAB_ICON)
        t:SetScript("OnUpdate", function(self, elapsed)
            if self.p < 1 then
                self.p = math.min(1, self.p + elapsed / C.USE_TAB_TIME)
                C.placeUseTab(self)
            else
                -- The tracker dragged or resized: the button follows (a few times a second is enough).
                self.since = (self.since or 0) + elapsed
                if self.since > 0.2 then
                    self.since = 0
                    C.placeUseTab(self)
                    C.useTabCooldown(self)
                end
            end
        end)
        C.useTab = t
    end
    local side = C.tipSideFor(nil, C.frame)
    local fresh = not t:IsShown() or t.itemID ~= w.item.itemID
    if fresh then t.p = 0 end
    t.side, t.itemID = side, w.item.itemID
    -- Under the tracker, so it slides out from behind it.
    t:SetFrameStrata(C.frame:GetFrameStrata())
    t:SetFrameLevel(math.max(0, C.frame:GetFrameLevel() - 1))
    C.setBackdrop(t)
    local a = C.accent
    t.edge:SetColorTexture(a[1], a[2], a[3], 0.95)
    t.glow:SetVertexColor(a[1], a[2], a[3])
    t.shade:SetColorTexture(1, 1, 1, 1)
    local inner, outer = 0, 0.16
    local fromA, toA = side == "left" and outer or inner, side == "left" and inner or outer
    local okG = CreateColor and t.shade.SetGradient
        and pcall(t.shade.SetGradient, t.shade, "HORIZONTAL", CreateColor(a[1], a[2], a[3], fromA),
            CreateColor(a[1], a[2], a[3], toA))
    if not okG then
        if t.shade.SetGradientAlpha then
            pcall(t.shade.SetGradientAlpha, t.shade, "HORIZONTAL", a[1], a[2], a[3], fromA, a[1], a[2], a[3], toA)
        else
            t.shade:SetColorTexture(a[1], a[2], a[3], 0.08)
        end
    end
    t.iconBg:SetColorTexture(C.itemBorder[1], C.itemBorder[2], C.itemBorder[3], 1)
    C.shapeIcon(t, t.iconBg, t.icon)
    local pad, gap = 5, 6
    local textW = C.USE_TAB_W - C.USE_TAB_ICON - pad * 2 - gap - 4
    local just = side == "left" and "LEFT" or "RIGHT"
    for _, r in ipairs({ t.edge, t.shade, t.iconBg, t.title, t.sub }) do r:ClearAllPoints() end
    if side == "left" then
        t.edge:SetPoint("TOPLEFT", 1, -1)
        t.edge:SetPoint("BOTTOMLEFT", 1, 1)
        t.shade:SetPoint("TOPLEFT", t.edge, "TOPRIGHT")
        t.shade:SetPoint("BOTTOMLEFT", t.edge, "BOTTOMRIGHT")
        t.iconBg:SetPoint("LEFT", t, "LEFT", pad + 2, 0)
        t.title:SetPoint("TOPLEFT", t.iconBg, "TOPRIGHT", gap, -1)
    else
        t.edge:SetPoint("TOPRIGHT", -1, -1)
        t.edge:SetPoint("BOTTOMRIGHT", -1, 1)
        t.shade:SetPoint("TOPRIGHT", t.edge, "TOPLEFT")
        t.shade:SetPoint("BOTTOMRIGHT", t.edge, "BOTTOMLEFT")
        t.iconBg:SetPoint("RIGHT", t, "RIGHT", -pad - 2, 0)
        t.title:SetPoint("TOPRIGHT", t.iconBg, "TOPLEFT", -gap, -1)
    end
    t.sub:SetPoint(side == "left" and "BOTTOMLEFT" or "BOTTOMRIGHT", t.iconBg,
        side == "left" and "BOTTOMRIGHT" or "BOTTOMLEFT", side == "left" and gap or -gap, 0)
    t.title:SetWidth(textW)
    t.sub:SetWidth(textW)
    t.title:SetJustifyH(just)
    t.sub:SetJustifyH(just)
    t.title:SetText(w.name or "?")
    t.title:SetTextColor(a[1], a[2], a[3])
    t.baseSub = w.sub or L.QT_USE_TAB_SUB
    t.subFn = w.subFn
    t.icon:SetTexture((getIcon and getIcon(w.item.itemID)) or 134400)
    armItem(t.btn, w)
    t.btn:SetAlpha(1)
    C.markPadItem()
    local was = t:IsShown()
    t:Show()
    C.useTabCooldown(t)
    C.placeUseTab(t)
    -- (the arrow's panel goes under it, on the same side)
    if not was and ns.ArrowPanel then ns.ArrowPanel.Anchor() end
end

-- In combat the item buttons cannot move or hide (secure): one whose quest line moved away or went (the list
-- changed under it) would stand by another quest. It goes see-through until the fight ends and it is placed again.
function C.fadeStaleItems()
    local visible = C.frame and C.frame:IsShown() and C.scroll:IsShown()
    for _, b in ipairs(itemButtons) do
        if b:IsShown() then
            local keep = false
            if visible then
                for _, w in ipairs(wants) do
                    local l = w.line
                    if w.questID == b.questID and w.item.itemID == b.itemID and l and l:IsVisible() then
                        local lt, ll = l:GetTop(), l:GetLeft()
                        local s = l:GetEffectiveScale() / b:GetEffectiveScale()
                        if lt and ll and math.abs(ll * s - ITEM_SIZE - 4 - (b.px or 0)) < 1
                            and math.abs(lt * s + 2 - (b.py or 0)) < 1 then
                            keep = true
                            break
                        end
                    end
                end
            end
            b:SetAlpha(keep and 1 or 0)
        end
    end
end

-- "Use your Hearthstone" (or a teleport) in the tracker: a secure button laid over its title line, so a click uses it.
-- Out of combat only (a secure button cannot be moved or re-armed in combat).
function C.syncHearthBtn()
    local l = C.hearthLine
    local h = l and l.hearth
    local b = C.hearthBtn
    local top, bottom = C.scroll and C.scroll:GetTop(), C.scroll and C.scroll:GetBottom()
    local lt, ll, lh = l and l:IsVisible() and l:GetTop(), l and l:GetLeft(), l and l:GetHeight()
    local ok = h and (h.itemID or h.spellID) and C.frame and C.frame:IsShown() and C.scroll:IsShown() and not C.demo
        and top and lt and ll and lh and lh > 0 and lt <= top + 0.5 and lt - lh >= bottom - 0.5 and l.kind == "hearth"
    if not ok then
        if b then
            if b:IsShown() then b:Hide() end
            b.armedKey = nil
        end
        return
    end
    if not b then
        b = CreateFrame("Button", "QuestTrackerProHearthNow", UIParent, "SecureActionButtonTemplate")
        b:RegisterForClicks("AnyUp", "AnyDown")
        b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
        b:SetScript("OnEnter", function(self)
            local line = C.hearthLine
            local f = line and line:GetScript("OnEnter")
            if f then f(line) end
        end)
        b:SetScript("OnLeave", function()
            local line = C.hearthLine
            local f = line and line:GetScript("OnLeave")
            if f then f(line) end
        end)
        b:EnableMouseWheel(true)
        b:SetScript("OnMouseWheel", function(_, delta)
            local f = C.scroll and C.scroll:GetScript("OnMouseWheel")
            if f then f(C.scroll, delta) end
        end)
        C.hearthBtn = b
    end
    local key = tostring(h.key)
    if b.armedKey ~= key then
        b.armedKey = key
        if h.itemID then
            b:SetAttribute("type", "item")
            b:SetAttribute("item", "item:" .. h.itemID)
            b:SetAttribute("spell", nil)
        else
            b:SetAttribute("type", "spell")
            b:SetAttribute("spell", h.spellName or h.spell or h.spellID)
            b:SetAttribute("item", nil)
        end
    end
    local s = l:GetEffectiveScale() / b:GetEffectiveScale()
    local px, py, w, hh = ll * s, lt * s, l:GetWidth() * s, lh * s
    if b.px ~= px or b.py ~= py or b.pw ~= w or b.ph ~= hh or not b:IsShown() then
        b.px, b.py, b.pw, b.ph = px, py, w, hh
        b:SetSize(w, hh)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", px, py)
    end
    b:SetFrameStrata(C.frame:GetFrameStrata())
    b:SetFrameLevel(C.frame:GetFrameLevel() + 20)
    b:SetAlpha(1)
    if not b:IsShown() then b:Show() end
end

function syncItems(moveOnly)
    if moveOnly ~= true then moveOnly = false end
    if InCombatLockdown() then
        C.syncPending = true
        C.fadeStaleItems()
        if C.hearthBtn then C.hearthBtn:SetAlpha(0) end
        return
    end
    C.syncHearthBtn()
    C.syncPending = false
    local n = 0
    if C.frame and C.frame:IsShown() and C.scroll:IsShown() then
        local top, bottom = C.scroll:GetTop(), C.scroll:GetBottom()
        local shared = MonraScale and C.frame.GetScale and C.frame:GetScale() or 1
        for _, w in ipairs(wants) do
            local l = w.line
            local lt, ll = l and l:IsVisible() and l:GetTop(), l and l:GetLeft()
            local itemH = l and (ITEM_SIZE * shared / (l:GetEffectiveScale() / UIParent:GetEffectiveScale()))
            if top and lt and ll and lt <= top + 0.5 and lt - itemH >= bottom - 0.5 then
                n = n + 1
                local b = itemButtons[n]
                if not b then
                    -- (named: the pad's Y is bound to it by name)
                    b = makeItemButton("QuestTrackerProItem" .. n, ITEM_SIZE)
                    itemButtons[n] = b
                end
                if MonraScale and b.SetScale then b:SetScale(shared) end
                local s = l:GetEffectiveScale() / b:GetEffectiveScale()
                local px, py = ll * s - ITEM_SIZE - 4, lt * s + 2
                if b.px ~= px or b.py ~= py then
                    b.px, b.py = px, py
                    b:ClearAllPoints()
                    -- The line's coordinates are in its own scale; the button's size and gaps in the button's.
                    b:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", px, py)
                end
                if not (moveOnly and b.armedW == w and b:IsShown()) then
                    b:SetFrameLevel(C.frame:GetFrameLevel() + 20)
                    armItem(b, w)
                    b:Show()
                end
                b:SetAlpha(1)
            end
        end
    end
    for i = n + 1, #itemButtons do
        local b = itemButtons[i]
        if b:IsShown() then b:Hide() end
        b.armedW = nil
    end
    C.syncUseTab()
    if moveOnly then return end

    if C.big then
        -- Only where it is to be used (a mob for it in sight, the spot, the target in range).
        local pick
        if settings().itemButton and C.frame and C.frame:IsShown() then
            for _, w in ipairs(wants) do
                if nowState[w.questID] then
                    pick = w
                    break
                end
            end
        end
        if pick then
            armItem(C.big, pick)
            C.big:Show()
        else
            C.big:Hide()
            -- The key binding clicks the button even when hidden: it must not use a stale item.
            if C.big.itemID then
                C.big:SetAttribute("item", nil)
                C.big.itemID = nil
            end
        end
    end
    refreshGlows()
end

-- Runs a few times a second: which items should be used right here, right now.
do
    local npcsBuf, posBuf, seenBuf = {}, {}, {}
    -- Read at most once per check, only when asked for (the same two functions every tick: no garbage).
    local npcs, pos
    local function getNpcs()
        if npcs == nil then npcs = nearbyNpcs(npcsBuf) end
        return npcs
    end
    local function getPos()
        if pos == nil then pos = playerPos(posBuf) or false end
        return pos or nil
    end
    local checkNowBody
    function checkNow()
        if C.perfOn then return C.perfRun("checkNow", checkNowBody) end
        return checkNowBody()
    end
    function checkNowBody()
        local s = settings()
        local changed = false
        if #wants == 0 or C.demo or C.onTaxi() or UnitIsDeadOrGhost("player") or not (s.itemAlert or s.itemButton) then
            if next(nowState) then
                wipe(nowState)
                changed = true
            end
        else
            npcs, pos = nil, nil
            wipe(seenBuf)
            for _, w in ipairs(wants) do
                seenBuf[w.questID] = true
                -- (an item that only starts a quest has no place to be used at)
                local now, mob, dist
                if not w.starter then now, mob, dist = isNow(w, getNpcs, getPos) end
                now = now or false
                if now ~= (nowState[w.questID] == true) then
                    nowState[w.questID] = now or nil
                    changed = true
                    if now then alertNow(w, mob, dist) end
                elseif now and dist and C.alertFrame and C.alertFrame:IsShown() and C.alertFrame.questID == w.questID then
                    C.alertFrame.updateDist(dist)
                end
            end
            for questID in pairs(nowState) do
                if not seenBuf[questID] then
                    nowState[questID] = nil
                    changed = true
                end
            end
        end
        if C.alertFrame and C.alertFrame:IsShown() and not C.alertFrame.pinned
            and type(C.alertFrame.questID) == "number" and C.alertFrame.questID > 0
            and not nowState[C.alertFrame.questID] and not C.questObjectiveHere(C.alertFrame.questID) then
            C.alertFrame:Hide()
        end
        if changed then
            refreshGlows()
            C.queueRender() -- the "USE NOW" mark on the title; also lets the big button switch items out of combat
        end
    end
end
end -- (item buttons scope)

-- For the Tracker/ files after this one.
S.checkNow, S.makeBig, S.placeBig, S.syncItems, S.updateCooldown = checkNow, makeBig, placeBig, syncItems, updateCooldown
