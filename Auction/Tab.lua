-- Quest Tracker Pro, auction upgrades: the "QB Upgrades" tab of the auction window. Off unless switched on in the
-- options; while off, or without a price source and a scoring addon, nothing here is created or listens.
local _, ns = ...
local L = ns.L
local A = ns.Auction

local TAB_ID = "QuestTrackerProUpgrades"
local WHITE = "Interface\\Buttons\\WHITE8X8"
local SLOT_W = 164
local SLOT_H, SLOT_ROWS = 32, 12
local EQUIP_H = 42
local ROW_H, ROWS = 39, 9
local PRICE_RIGHT, PRICE_W = -64, 104 -- the price column, from the row's right edge
local HEAD_H = 20
local BAR_H_CONTROLS = 22
-- The empty paper doll art of a worn slot, by slot id.
local SLOT_ART = { "HeadSlot", "NeckSlot", "ShoulderSlot", nil, "ChestSlot", "WaistSlot", "LegsSlot", "FeetSlot",
    "WristSlot", "HandsSlot", "Finger0Slot", nil, "Trinket0Slot", nil, "BackSlot", "MainHandSlot", "SecondaryHandSlot",
    "RangedSlot" }

local frame, lib, T
-- (copies of the shared search, taken before drawing: see Shared.lua)
local found, worn, job
local requested = false -- a scan was asked for because there were no prices at all
local age, problem
local made -- the result the list was made from: a new one starts at the top
local partial = false -- the list shows what the first search has found so far
local drawnAt = 0
local scanning = false -- Auctionator is scanning: nothing of ours runs until it is done
local scanned = 0 -- how far the running scan is, 0..1
local slotItems, selectedSlot, slotOffset = {}, nil, 0
local lines, offset = {}, 0
local picks = {} -- item -> "both"|"best"|"value", as this list marked it (the upgrade window marks them its own way)
local bought = {} -- link -> a bid was sent for it this session (the list may still offer it until it is worn)

-- The switch can be used: a price source and a scoring addon are there.
function A.Available()
    return A.HasPriceSource() and #A.Engines() > 0
end

function A.Enabled()
    return ns.InitDB().quests.ahUpgrades == true and A.Available()
end

---------------------------------------------------------------------------
-- Small parts
---------------------------------------------------------------------------
local paint = {} -- what takes its colours again when the theme changes

local function themed(fn)
    paint[#paint + 1] = fn
    fn(T)
end

local function setColor(region, c, alpha)
    region(c[1], c[2], c[3], alpha or c[4] or 1)
end

local function qualityRGB(q)
    local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q or 1]
    return c and c.r or 1, c and c.g or 1, c and c.b or 1
end

local function text(parent, size, key, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    themed(function(t)
        fs:SetFont(t.font and t.font.path or STANDARD_TEXT_FONT, size, t.font and t.font.flags or "")
        setColor(function(...) fs:SetTextColor(...) end, t[key], 1)
        -- (no shadow where the theme's font has none: with an outline it doubles the edge)
        local shadow = not (t.font and t.font.shadow == false)
        fs:SetShadowOffset(shadow and 1 or 0, shadow and -1 or 0)
        fs:SetShadowColor(0, 0, 0, shadow and 0.8 or 0)
    end)
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end

local function box(parent, bgKey, alpha)
    local f = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    themed(function(t)
        setColor(function(...) f:SetBackdropColor(...) end, t[bgKey], alpha)
        -- (a theme without borders has none here either)
        setColor(function(...) f:SetBackdropBorderColor(...) end, t.border, (t.border[4] or 1) * 0.8)
    end)
    return f
end

local function fill(row, layer, key, alpha)
    local tex = row:CreateTexture(nil, layer)
    tex:SetTexture(WHITE)
    themed(function(t) tex:SetVertexColor(t[key][1], t[key][2], t[key][3], alpha) end)
    return tex
end

-- A flat button with a soft sheen. `primary` fills it with the accent colour.
local function button(parent, width, onClick, primary)
    local b = CreateFrame("Button", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    b:SetSize(width, BAR_H_CONTROLS)
    b:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    local sheen = b:CreateTexture(nil, "BORDER")
    sheen:SetTexture(WHITE)
    sheen:SetPoint("TOPLEFT", 1, -1)
    sheen:SetPoint("TOPRIGHT", -1, -1)
    sheen:SetHeight(10)
    if sheen.SetGradient and CreateColor then
        sheen:SetGradient("VERTICAL", CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, primary and 0.14 or 0.06))
    else
        sheen:SetVertexColor(1, 1, 1, 0.04)
    end
    b.label = text(b, 11, "text", "CENTER")
    -- (white on the accent, dark on a light one)
    if primary then
        themed(function(t)
            local a = t.accent
            if 0.3 * a[1] + 0.59 * a[2] + 0.11 * a[3] > 0.7 then
                b.label:SetTextColor(0.05, 0.05, 0.05)
                b.label:SetShadowColor(0, 0, 0, 0)
            else
                b.label:SetTextColor(1, 1, 1)
            end
        end)
    end
    b.label:SetPoint("LEFT", 6, 0)
    b.label:SetPoint("RIGHT", -6, 0)
    local over = false
    local function look()
        if primary then
            setColor(function(...) b:SetBackdropColor(...) end, T.accent, over and 0.85 or 0.6)
        else
            setColor(function(...) b:SetBackdropColor(...) end, over and T.accent or T.text, over and 0.18 or 0.07)
        end
        setColor(function(...) b:SetBackdropBorderColor(...) end, (over or primary) and T.accent or T.text,
            over and 1 or primary and 0.9 or 0.13)
    end
    themed(look)
    b:SetScript("OnEnter", function(self)
        over = true
        look()
        if self.tipTitle then
            -- below the button: above it lie the window's title and tabs
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
            GameTooltip:SetText(self.tipTitle, 1, 1, 1)
            if self.tip then GameTooltip:AddLine(self.tip, nil, nil, nil, true) end
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave", function()
        over = false
        look()
        GameTooltip:Hide()
    end)
    b:SetScript("OnMouseDown", function(self) self.label:SetPoint("LEFT", 7, -1) end)
    b:SetScript("OnMouseUp", function(self) self.label:SetPoint("LEFT", 6, 0) end)
    b:SetScript("OnClick", function(self, ...)
        if not self.off then return onClick(self, ...) end
        if self.why then ns.say(self.why) end
    end)
    -- Greyed while its work cannot be done. It still takes the click, to say in the chat why: `why`.
    function b.SetOn(on, why)
        b.off, b.why = not on, why
        b:SetAlpha(on and 1 or 0.45)
    end
    return b
end

-- Shared custom themed dropdown menu for `chooser`.
local dropdownMenu, dropdownCatcher

local function closeDropdown()
    if dropdownMenu then dropdownMenu:Hide() end
end

local function openDropdown(owner, list, get, set)
    if dropdownMenu and dropdownMenu:IsShown() and dropdownMenu.owner == owner then
        dropdownMenu:Hide()
        return
    end
    if not dropdownMenu then
        dropdownCatcher = CreateFrame("Button", nil, UIParent)
        dropdownCatcher:SetAllPoints(UIParent)
        dropdownCatcher:SetFrameStrata("FULLSCREEN_DIALOG")
        dropdownCatcher:SetScript("OnClick", closeDropdown)
        dropdownCatcher:Hide()

        dropdownMenu = box(UIParent, "bg", 0.98)
        dropdownMenu:SetFrameStrata("FULLSCREEN_DIALOG")
        dropdownMenu:SetFrameLevel(dropdownCatcher:GetFrameLevel() + 5)
        dropdownMenu:SetClampedToScreen(true)
        dropdownMenu:EnableMouse(true)
        dropdownMenu.items = {}
        if ns.PadWindow then ns.PadWindow(dropdownMenu) end
        dropdownMenu:SetScript("OnHide", function(self)
            dropdownCatcher:Hide()
            if self.owner and self.owner.arrow and self.owner.arrow.SetRotation then
                self.owner.arrow:SetRotation(-math.pi / 2)
            end
            self.owner = nil
        end)
    end
    if dropdownMenu.owner and dropdownMenu.owner.arrow and dropdownMenu.owner.arrow.SetRotation then
        dropdownMenu.owner.arrow:SetRotation(-math.pi / 2)
    end
    dropdownMenu.owner = owner

    local rowH, pad, maxW = 22, 4, owner:GetWidth()
    for i, choice in ipairs(list) do
        local item = dropdownMenu.items[i]
        if not item then
            item = CreateFrame("Button", nil, dropdownMenu)
            item:SetHeight(rowH)
            item.hl = item:CreateTexture(nil, "BACKGROUND")
            item.hl:SetTexture(WHITE)
            item.hl:SetAllPoints()
            item.hl:Hide()
            item.bar = item:CreateTexture(nil, "ARTWORK")
            item.bar:SetTexture(WHITE)
            item.bar:SetPoint("TOPLEFT", 2, -3)
            item.bar:SetPoint("BOTTOMLEFT", 2, 3)
            item.bar:SetWidth(2)
            item.label = text(item, 11, "text")
            item.label:SetPoint("LEFT", 10, 0)
            item.label:SetPoint("RIGHT", -10, 0)
            item:SetScript("OnEnter", function(self) self.hl:Show() end)
            item:SetScript("OnLeave", function(self) self.hl:Hide() end)
            dropdownMenu.items[i] = item
        end
        local selected = get() == choice[1]
        item.hl:SetVertexColor(T.accent[1], T.accent[2], T.accent[3], 0.22)
        item.bar:SetVertexColor(T.accent[1], T.accent[2], T.accent[3], 1)
        item.bar:SetShown(selected)
        item.label:SetText(choice[2])
        setColor(function(...) item.label:SetTextColor(...) end, selected and T.accent or T.text, 1)
        maxW = math.max(maxW, item.label:GetStringWidth() + 24)
        item:SetScript("OnClick", function()
            set(choice[1])
            owner.Update()
            dropdownMenu:Hide()
        end)
        item:ClearAllPoints()
        item:SetPoint("TOPLEFT", 1, -pad - (i - 1) * rowH)
        item:SetPoint("TOPRIGHT", -1, -pad - (i - 1) * rowH)
        item:Show()
    end
    for i = #list + 1, #dropdownMenu.items do
        dropdownMenu.items[i]:Hide()
    end

    dropdownMenu:SetSize(maxW, #list * rowH + pad * 2)
    dropdownMenu:ClearAllPoints()
    dropdownMenu:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -2)
    if owner.arrow and owner.arrow.SetRotation then owner.arrow:SetRotation(math.pi / 2) end
    dropdownCatcher:Show()
    dropdownMenu:Show()
end

-- A drop-down as wide as what it says: what it chooses, the choice, an arrow. `maxWidth` cuts a long choice.
local function chooser(parent, maxWidth, caption, choices, get, set)
    local b
    b = button(parent, maxWidth, function(self)
        local list = choices()
        if #list == 0 then return end
        openDropdown(self, list, get, set)
    end)
    b.label:Hide()
    local name = text(b, 11, "dim")
    name:SetPoint("LEFT", 8, 0)
    name:SetText(caption)
    local arrow = b:CreateTexture(nil, "OVERLAY")
    arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
    arrow:SetSize(12, 12)
    arrow:SetPoint("RIGHT", -4, 0)
    arrow:SetDesaturated(true)
    themed(function(t) arrow:SetVertexColor(t.dim[1], t.dim[2], t.dim[3]) end)
    if arrow.SetRotation then arrow:SetRotation(-math.pi / 2) end
    b.arrow = arrow
    local value = text(b, 11, "title")
    value:SetPoint("LEFT", name, "RIGHT", 5, 0)
    function b.Update()
        local chosen = "-"
        for _, choice in ipairs(choices()) do
            if choice[1] == get() then chosen = choice[2] end
        end
        value:SetWidth(0)
        value:SetText(chosen)
        -- (left pad, gap, gap before the arrow, arrow, right pad)
        local around = math.ceil(name:GetStringWidth()) + 8 + 5 + 6 + 12 + 4
        local wide = math.min(math.ceil(value:GetStringWidth()) + 1, maxWidth - around)
        value:SetWidth(wide)
        b:SetWidth(around + wide)
    end
    return b
end

-- A small coloured label in a row.
local function chip(row, key)
    local c = CreateFrame("Frame", nil, row, BackdropTemplateMixin and "BackdropTemplate" or nil)
    c:SetHeight(15)
    c:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    c.label = text(c, 10, "text", "CENTER")
    c.label:SetPoint("CENTER")
    function c.Set(message, colorKey)
        local color = T[colorKey or key]
        c:SetBackdropColor(color[1], color[2], color[3], 0.16)
        c:SetBackdropBorderColor(color[1], color[2], color[3], 0.6)
        c.label:SetTextColor(color[1], color[2], color[3])
        c.label:SetText(message)
        c:SetWidth(c.label:GetStringWidth() + 10)
        c:Show()
    end
    return c
end

local function makeTrack(parent, onDrag)
    local track = CreateFrame("Frame", nil, parent)
    track:SetWidth(5)
    track:SetPoint("TOPRIGHT", -2, -2)
    track:SetPoint("BOTTOMRIGHT", -2, 2)
    track.line = track:CreateTexture(nil, "BACKGROUND")
    track.line:SetTexture(WHITE)
    track.line:SetWidth(1)
    track.line:SetPoint("TOP")
    track.line:SetPoint("BOTTOM")
    track.thumb = track:CreateTexture(nil, "ARTWORK")
    track.thumb:SetTexture(WHITE)
    track.thumb:SetWidth(5)
    track:EnableMouse(true)
    local function drag(self)
        local top, height = self:GetTop(), self:GetHeight()
        if not top or not height or height <= 0 then return end
        local _, y = GetCursorPosition()
        onDrag((top - y / self:GetEffectiveScale()) / height)
    end
    track:SetScript("OnMouseDown", function(self)
        drag(self)
        self:SetScript("OnUpdate", drag)
    end)
    track:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
    track:SetScript("OnHide", function(self) self:SetScript("OnUpdate", nil) end)
    themed(function(t)
        track.thumb:SetVertexColor(t.accent[1], t.accent[2], t.accent[3], 0.6)
        track.line:SetVertexColor(t.dim[1], t.dim[2], t.dim[3], 0.18)
    end)
    return track
end

local function updateTrack(track, total, visible, curOffset)
    local maxOffset = math.max(0, total - visible)
    track:SetShown(maxOffset > 0)
    if maxOffset > 0 then
        local h = track:GetHeight()
        local thumb = math.max(20, h * visible / total)
        track.thumb:SetHeight(thumb)
        track.thumb:ClearAllPoints()
        track.thumb:SetPoint("TOP", track, "TOP", 0, -(h - thumb) * curOffset / maxOffset)
    end
end

---------------------------------------------------------------------------
-- The list
---------------------------------------------------------------------------
local function money(copper)
    return ns.FormatMoney(math.floor(copper + 0.5))
end

local function options()
    local s = A.Settings()
    local limit = s.maxGold * 10000 + s.maxSilver * 100
    local maxPrice = limit > 0 and limit or nil
    return {
        maxPrice = maxPrice, minGain = 0, topN = s.topN, hideWorse = true, hands = "any", only = s.show,
    }
end

local function slotName(group)
    if group == "INVTYPE_WEAPON" then return L.AU_SLOT_WEAPON end
    if group == "INVTYPE_WEAPONOFFHAND" then return L.AU_SLOT_OFFHAND end
    return _G[group] or group
end

local function gainLabel(item)
    if item.extra and item.extra ~= "ammo" then return ("+%d"):format(item.delta) end
    if item.pct then return A.PercentText(item.pct) end
    return L.AU_NEW
end

local function wornFor(item)
    return A.WornFor(item, worn)
end

local function sync()
    local S = A.Shared
    scanning, scanned = S.scanning or false, S.scanned or 0
    job, worn, age, problem = S.job, S.worn, S.age, S.problem
    found = S.found
    -- (the first search: what it has found so far is shown while it goes on)
    partial = (not found or S.empty) and job ~= nil and job.found ~= nil and #job.found > 0
    if partial then found, worn, age = job.found, job.worn, job.age end
    -- (no prices at all is not "nothing better")
    if found and S.empty and not partial then found, problem = nil, "no_source" end
end

local function itemVisual(link, itemID)
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local name, _, quality, _, _, _, _, _, _, icon = getInfo(link or itemID)
    if not icon then
        local getIcon = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
        icon = getIcon and getIcon(itemID)
    end
    return name or (link and link:match("%[(.-)%]")), quality or 1, icon
end

-- Which filters are on, as advice: what to loosen when they hide every upgrade.
local function filterTips()
    local s, tips = A.Settings(), {}
    if s.maxGold > 0 or s.maxSilver > 0 then tips[#tips + 1] = L.AU_TIP_GOLD end
    if s.show then tips[#tips + 1] = L.AU_TIP_SHOW end
    return table.concat(tips, "\n")
end

-- The big panel in the list, where the player looks: how far a scan or a search is, or why there is nothing to
-- show and what to do about it. Hidden while there are items.
local showEverything -- (defined with the controls)
local refreshPrices, draw, openBuy, rebuild
local dots = 0
local buying = false -- the tab is being opened to buy something

local function notice()
    local n = frame.notice
    if scanning then
        local status = A.Scan and A.Scan.Status and A.Scan.Status()
        n.Say(L.AU_SCANNING, status and status .. "\n\n" .. L.AU_SCAN_WAIT or L.AU_SCAN_WAIT, scanned)
    elseif job and not (found and #slotItems > 0) then
        local scoring = job.scoring and job.total > 0
        local rescoring = A.Shared.rescoring
        n.Say(rescoring and L.AU_RESCORE:format(rescoring) or L.AU_SEARCH_TITLE, scoring and L.AU_SEARCHING:format(job.done, job.total) or L.AU_READING,
            scoring and job.done / job.total or 0)
    elseif problem then
        n.Say(L.AU_ERR_TITLE, L["AU_ERR_" .. problem:upper()], nil,
            problem == "no_source" and L.AU_REFRESH or nil, refreshPrices)
    elseif found and #found == 0 then
        n.Say(L.AU_NONE_TITLE, L.AU_NONE .. "\n\n" .. L.AU_NONE_TIP, nil, L.AU_REFRESH, refreshPrices)
    elseif found and #slotItems == 0 then
        n.Say(L.AU_FILTERED_TITLE, L.AU_NONE_FILTERED:format(#found) .. "\n\n" .. filterTips(), nil,
            L.AU_SHOW_ALL, showEverything)
    else
        n:Hide()
    end
    -- (the button's dots move with every second of the scan)
    dots = scanning and dots % 3 + 1 or 0
    frame.refresh.label:SetText(scanning and L.AU_SCAN_BUTTON:format(("."):rep(dots)) or L.AU_REFRESH)
    frame.refresh.SetOn(not scanning, L.AU_SCANNING)
end

local function activeSlot()
    for _, entry in ipairs(slotItems) do
        if entry.key == selectedSlot then return entry end
    end
    return slotItems[1]
end

local function setLinesForActive()
    lines = {}
    local active = activeSlot()
    if not active then return nil end
    selectedSlot = active.key
    local best = 0
    for _, item in ipairs(active.items) do best = math.max(best, item.delta or 0) end
    for _, item in ipairs(active.items) do
        lines[#lines + 1] = {
            item = item,
            share = best > 0 and (item.delta or 0) / best or 0,
            slotLabel = active.key == "ALL" and slotName(A.Group(item.invType)) or nil,
        }
    end
    return active
end

draw = function()
    local maxSlotOffset = math.max(0, #slotItems - SLOT_ROWS)
    slotOffset = math.max(0, math.min(slotOffset, maxSlotOffset))
    for i, row in ipairs(frame.slotRows) do
        local entry = slotItems[slotOffset + i]
        row.entry = entry
        row:SetShown(entry ~= nil)
        if entry then
            local selected = entry.key == selectedSlot
            row.selected = selected
            row.selBg:SetShown(selected)
            row.selBar:SetShown(selected)
            row.hover:Hide()
            local isAll = entry.key == "ALL"
            row.sep:SetShown(isAll)
            row.rim:SetShown(not isAll)
            row.icon:SetShown(not isAll and entry.worn ~= nil)
            row.emptySlot:SetShown(not isAll and entry.worn == nil)
            if not isAll then
                if entry.worn then
                    local _, q, icon = itemVisual(entry.worn.link, entry.worn.itemID)
                    local r, g, b = qualityRGB(q)
                    row.rim:SetVertexColor(r, g, b, 0.9)
                    row.icon:SetTexture(icon)
                else
                    local slots = A.SLOTS[entry.group or entry.items[1].invType]
                    local art = slots and SLOT_ART[slots[1]]
                    local texture = art and GetInventorySlotInfo and select(2, GetInventorySlotInfo(art))
                    row.rim:SetVertexColor(T.text[1], T.text[2], T.text[3], 0.14)
                    if texture then
                        row.emptySlot:SetTexture(texture)
                        row.emptySlot:SetVertexColor(1, 1, 1, 1)
                    else
                        row.emptySlot:SetTexture(WHITE)
                        row.emptySlot:SetVertexColor(T.band[1], T.band[2], T.band[3], 0.95)
                    end
                end
                row.title:SetPoint("LEFT", 32, 0)
            else
                row.title:SetPoint("LEFT", 10, 0)
            end
            row.title:SetText(entry.head)
            setColor(function(...) row.title:SetTextColor(...) end, selected and T.accent or T.title, 1)
            row.gain:SetText(entry.best and gainLabel(entry.best) or entry.short or "")
        end
    end
    updateTrack(frame.slotTrack, #slotItems, SLOT_ROWS, slotOffset)

    local active = setLinesForActive()
    local eb = frame.equipBar
    if active then
        if active.key == "ALL" then
            eb.rim:Hide()
            eb.icon:Hide()
            eb.prefix:Hide()
            eb.name:ClearAllPoints()
            eb.name:SetPoint("TOPLEFT", 10, -6)
            eb.name:SetPoint("RIGHT", eb.age, "LEFT", -8, 0)
            eb.name:SetText(L.AU_ALL_SLOTS)
            setColor(function(...) eb.name:SetTextColor(...) end, T.title, 1)
            eb.sub:SetText(L.AU_OVERVIEW_TIP)
            eb.sub:Show()
            eb.offers:SetText(active.count == 1 and L.AU_OFFER_ONE or L.AU_OFFERS:format(active.count))
            eb.link = nil
        else
            eb.rim:Show()
            eb.sub:Hide()
            eb.prefix:SetText(active.worn and active.worn.bag and L.AU_IN_BAG or L.AU_EQUIPPED)
            eb.prefix:Show()
            eb.name:ClearAllPoints()
            eb.name:SetPoint("LEFT", eb.prefix, "RIGHT", 6, 0)
            eb.name:SetPoint("RIGHT", eb.age, "LEFT", -8, 0)
            if active.worn then
                local wName, wQual, wIcon = itemVisual(active.worn.link, active.worn.itemID)
                local r, g, b = qualityRGB(wQual)
                eb.rim:SetVertexColor(r, g, b, 0.9)
                eb.icon:SetTexture(wIcon)
                eb.icon:Show()
                eb.name:SetText(wName or active.worn.link)
                eb.name:SetTextColor(r, g, b)
                eb.link = active.worn.link
            else
                eb.rim:SetVertexColor(T.dim[1], T.dim[2], T.dim[3], 0.45)
                eb.icon:Hide()
                eb.name:SetText(L.AU_EQUIPPED_NONE)
                setColor(function(...) eb.name:SetTextColor(...) end, T.warn, 1)
                eb.link = nil
            end
            eb.offers:SetText(active.hint or #active.items == 1 and L.AU_OFFER_ONE or L.AU_OFFERS:format(#active.items))
        end
    else
        eb.link = nil
    end

    local maxOffset = math.max(0, #lines - ROWS)
    offset = math.max(0, math.min(offset, maxOffset))
    for i, row in ipairs(frame.rows) do
        local line = lines[offset + i]
        local item = line and line.item
        row.item = item
        if not item then
            row.hover:Hide()
            row.edge:Hide()
        end
        row:SetShown(item ~= nil)
        if item then
            row.stripe:SetShown((offset + i) % 2 == 0)
            row.icon:SetTexture(item.icon)
            local r, g, b = qualityRGB(item.quality)
            row.rim:SetVertexColor(r, g, b)
            row.name:SetText(item.name)
            row.name:SetTextColor(r, g, b)

            row.slotTag:Hide()
            row.pick:Hide()
            row.note:Hide()
            row.req:Hide()
            local leftAnchor = row.name
            local xOff = 0
            if line.slotLabel then
                row.slotTag:SetText(line.slotLabel)
                row.slotTag:SetWidth(row.slotTag:GetStringWidth() + 2)
                row.slotTag:Show()
                xOff = row.slotTag:GetStringWidth() + 6
            end
            local mark = picks[item]
            if mark == "both" then row.pick.Set(L.AU_BOTH, "purple")
            elseif mark == "best" then row.pick.Set(L.AU_BEST, "done")
            elseif mark == "value" then row.pick.Set(L.AU_VALUE, "shop") end
            if row.pick:IsShown() then
                row.pick:ClearAllPoints()
                row.pick:SetPoint("TOPLEFT", leftAnchor, "BOTTOMLEFT", xOff, -3)
                xOff = xOff + row.pick:GetWidth() + 5
            end
            local remark = A.NoteText(item)
            if remark then
                row.note:ClearAllPoints()
                row.note:SetPoint("TOPLEFT", leftAnchor, "BOTTOMLEFT", xOff, -3)
                row.note.Set(remark, "warn")
                xOff = xOff + row.note:GetWidth() + 5
            end
            if not line.slotLabel and (item.required or 0) > 1 then
                row.req:ClearAllPoints()
                row.req:SetPoint("TOPLEFT", leftAnchor, "BOTTOMLEFT", xOff, -4)
                row.req:SetText(L.AU_REQ_LEVEL:format(item.required))
                row.req:Show()
            end

            row.buy.label:SetText(bought[item.link] and L.AU_BOUGHT or L.AU_BUY)
            row.gain:SetText(gainLabel(item))
            row.meter:SetWidth(math.max(3, 60 * line.share))
            row.price:SetText(money(A.Cost(item)))
            local net = A.RealCost(item, wornFor(item), worn)
            row.price:SetPoint("RIGHT", row, "RIGHT", PRICE_RIGHT, net and 7 or 0)
            row.net:SetText(not net and "" or net <= 0 and L.AU_NET_FREE or L.AU_NET:format(money(net)))
        end
    end
    updateTrack(frame.track, #lines, ROWS, offset)

    notice()
    if partial and job.total > 0 then
        frame.age:SetText(L.UP_SEARCHING:format(math.floor(job.done / job.total * 100)))
    else
        frame.age:SetText(not age and "" or age == 0 and L.AU_AGE_TODAY or L.AU_AGE_DAYS:format(age))
    end
    local tone = T[age and age > 1 and "warn" or "dim"]
    frame.age:SetTextColor(tone[1], tone[2], tone[3])
end

rebuild = function()
    if not frame then return end
    slotItems, picks = {}, {}
    sync()
    if found ~= made then made, offset, slotOffset = found, 0, 0 end
    if found then
        local groups = A.Rows(found, options())
        for _, g in ipairs(groups) do
            for _, item in ipairs(g.items) do
                picks[item] = item.best and item.value and "both" or item.best and "best" or item.value and "value" or nil
            end
        end
        if #groups > 1 then
            local bestItems, topItem = {}, nil
            for _, g in ipairs(groups) do
                local pick = g.items[1]
                bestItems[#bestItems + 1] = pick
                if not topItem or (pick.pct or math.huge) > (topItem.pct or math.huge)
                    or ((pick.pct or math.huge) == (topItem.pct or math.huge) and pick.delta > topItem.delta) then
                    topItem = pick
                end
            end
            table.sort(bestItems, function(a, b)
                local ap, bp = a.pct or math.huge, b.pct or math.huge
                if ap ~= bp then return ap > bp end
                if a.delta ~= b.delta then return a.delta > b.delta end
                return A.Cost(a) < A.Cost(b)
            end)
            slotItems[#slotItems + 1] = { key = "ALL", head = L.AU_ALL_SLOTS, items = bestItems, count = #groups,
                best = topItem }
        end
        for _, g in ipairs(groups) do
            slotItems[#slotItems + 1] = {
                key = g.group,
                head = slotName(g.group),
                items = g.items,
                count = #g.items,
                worn = wornFor(g.items[1]),
                best = g.items[1],
            }
        end
        -- (slots with nothing to list say why, after the ones with something)
        local hints, order = A.Hints(found, A.Shared.later, options()), {}
        for group in pairs(hints) do order[#order + 1] = group end
        table.sort(order, function(a, b) return (A.SLOTS[a][1]) < (A.SLOTS[b][1]) end)
        for _, group in ipairs(order) do
            local hint = hints[group]
            slotItems[#slotItems + 1] = { key = group, head = slotName(group), items = {}, count = 0, group = group,
                worn = A.WornFor({ invType = group }, worn),
                short = hint.level and L.AU_HINT_LEVEL_SHORT:format(hint.level) or L.AU_HINT_FROM_SHORT,
                hint = hint.level and L.AU_HINT_LEVEL:format(hint.level) or L.AU_HINT_FROM:format(money(hint.from)) }
        end
    end
    draw()
end

-- The shared search moved on.
local function changed(what)
    if not frame or not frame:IsVisible() then return end
    sync()
    if what == "progress" then
        if partial and GetTime() - drawnAt >= 0.5 then
            drawnAt = GetTime()
            rebuild()
        else
            notice()
        end
        return
    end
    rebuild()
    -- With no prices at all there is nothing to show: ask for a scan, once. Any later scan is the player's click.
    if what == "done" and not requested and not scanning and problem == "no_source" then
        requested = true
        A.Refresh()
    end
end

-- Ammo is a commodity, bought by the stack: not something our dialog (one auction, one bid) can do.
local function canBuyHere(item)
    return item.extra ~= "ammo" and C_AuctionHouse ~= nil and C_AuctionHouse.PlaceBid ~= nil
        and C_AuctionHouse.SendBrowseQuery ~= nil and C_AuctionHouse.SendSearchQuery ~= nil
end

local function clickItem(item)
    if not item then return end
    local _, link = ((C_Item and C_Item.GetItemInfo) or GetItemInfo)(item.shownLink)
    if link and IsModifiedClick and IsModifiedClick() and HandleModifiedItemClick then
        HandleModifiedItemClick(link)
    elseif A.Shared.Busy() then
        ns.say(L.UP_WAIT_SCAN)
    elseif openBuy and canBuyHere(item) then
        openBuy(item)
    elseif not A.OpenInAuctionator(item) then
        ns.say(A.WhyNotBuy(item))
    end
end

local function makeSlotRow(parent, i)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(SLOT_H)
    row:SetPoint("TOPLEFT", 0, -(i - 1) * SLOT_H)
    row:SetPoint("TOPRIGHT", -8, -(i - 1) * SLOT_H)
    row.selBg = fill(row, "BACKGROUND", "accent", 0.16)
    row.selBg:SetAllPoints()
    row.hover = fill(row, "BACKGROUND", "accent", 0.09)
    row.hover:SetAllPoints()
    row.hover:Hide()
    row.selBar = fill(row, "ARTWORK", "accent", 1)
    row.selBar:SetPoint("TOPLEFT")
    row.selBar:SetPoint("BOTTOMLEFT")
    row.selBar:SetWidth(3)
    row.sep = fill(row, "BORDER", "border", 0.6)
    row.sep:SetPoint("BOTTOMLEFT", 6, 0)
    row.sep:SetPoint("BOTTOMRIGHT", -4, 0)
    row.sep:SetHeight(1)

    row.rim = row:CreateTexture(nil, "BORDER")
    row.rim:SetTexture(WHITE)
    row.rim:SetSize(20, 20)
    row.rim:SetPoint("LEFT", 7, 0)
    row.emptySlot = row:CreateTexture(nil, "ARTWORK")
    row.emptySlot:SetTexture(WHITE)
    row.emptySlot:SetSize(18, 18)
    row.emptySlot:SetPoint("CENTER", row.rim)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(18, 18)
    row.icon:SetPoint("CENTER", row.rim)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.gain = text(row, 11, "done", "RIGHT")
    row.gain:SetPoint("RIGHT", -6, 0)
    row.gain:SetWidth(42)
    row.title = text(row, 12, "title")
    row.title:SetPoint("LEFT", 32, 0)
    row.title:SetPoint("RIGHT", row.gain, "LEFT", -2, 0)

    row:SetScript("OnEnter", function(self)
        if self.entry and not self.selected then self.hover:Show() end
    end)
    row:SetScript("OnLeave", function(self) self.hover:Hide() end)
    row:SetScript("OnClick", function(self)
        if not self.entry then return end
        selectedSlot = self.entry.key
        offset = 0
        draw()
    end)
    return row
end

local function makeDetailRow(parent, i)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
    row:SetPoint("TOPRIGHT", -8, -(i - 1) * ROW_H)
    row.stripe = fill(row, "BACKGROUND", "text", 0.04)
    row.stripe:SetAllPoints()
    local hover = fill(row, "BORDER", "accent", 0.13)
    hover:SetAllPoints()
    hover:Hide()
    local edge = fill(row, "ARTWORK", "accent", 1)
    edge:SetPoint("TOPLEFT")
    edge:SetPoint("BOTTOMLEFT")
    edge:SetWidth(3)
    edge:Hide()
    row.hover, row.edge = hover, edge

    row.rim = row:CreateTexture(nil, "BORDER", nil, 1)
    row.rim:SetTexture(WHITE)
    row.rim:SetSize(30, 30)
    row.rim:SetPoint("LEFT", 8, 0)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(27, 27)
    row.icon:SetPoint("CENTER", row.rim)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    local buyPill = button(row, 48, function() clickItem(row.item) end, true)
    buyPill:SetHeight(22)
    buyPill:SetPoint("RIGHT", -6, 0)
    buyPill.label:SetText(L.AU_BUY)
    row.buy = buyPill

    row.price = text(row, 12, "text", "RIGHT")
    row.price:SetPoint("RIGHT", row, "RIGHT", PRICE_RIGHT, 0)
    row.price:SetWidth(PRICE_W)
    -- (under it: the price less what the replaced gear brings back)
    row.net = text(row, 10, "dim", "RIGHT")
    row.net:SetPoint("RIGHT", row, "RIGHT", PRICE_RIGHT, -8)

    row.gain = text(row, 13, "done", "RIGHT")
    row.gain:SetPoint("RIGHT", row, "RIGHT", PRICE_RIGHT - PRICE_W - 12, 4)
    row.gain:SetWidth(64)
    row.meter = fill(row, "ARTWORK", "done", 0.85)
    row.meter:SetHeight(3)
    row.meter:SetPoint("TOPRIGHT", row.gain, "BOTTOMRIGHT", 0, -3)

    row.name = text(row, 13, "text")
    row.name:SetPoint("TOPLEFT", 46, -5)
    row.name:SetPoint("RIGHT", row.gain, "LEFT", -10, 0)

    row.slotTag = text(row, 10, "dim")
    row.slotTag:SetPoint("TOPLEFT", row.name, "BOTTOMLEFT", 0, -4)
    row.pick = chip(row, "done")
    row.note = chip(row, "warn")
    row.req = text(row, 10, "dim")

    row:SetScript("OnEnter", function(self)
        if not self.item then return end
        hover:Show()
        edge:Show()
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink(self.item.shownLink)
        if GameTooltip_ShowCompareItem then GameTooltip_ShowCompareItem(GameTooltip) end
        local set = A.SetText(self.item)
        if set then GameTooltip:AddLine(set, 1, 0.82, 0, true) end
        local real = A.RealCostText(self.item, wornFor(self.item), worn)
        if real then GameTooltip:AddLine(real, 1, 0.82, 0, true) end
        GameTooltip:AddLine(canBuyHere(self.item) and L.AU_ROW_HINT_OWN or L.AU_ROW_HINT, 0.6, 0.8, 1, true)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
        hover:Hide()
        edge:Hide()
        GameTooltip:Hide()
    end)
    row:SetScript("OnClick", function(self) clickItem(self.item) end)
    return row
end

---------------------------------------------------------------------------
-- Overlays (notice & direct buy)
---------------------------------------------------------------------------
-- The panel over the list: a large heading, a progress bar (only while something runs) and a text under it.
local BAR_W, BAR_H = 460, 24
local function buildNotice(list)
    local panel = box(list, "bg", 1)
    panel:SetAllPoints(list)
    panel:SetFrameLevel(list:GetFrameLevel() + 10)
    panel:EnableMouse(true)

    local bar = box(panel, "band", 0.9)
    bar:SetSize(BAR_W, BAR_H)
    bar:SetPoint("CENTER")
    local fillTex = bar:CreateTexture(nil, "ARTWORK")
    fillTex:SetTexture(WHITE)
    fillTex:SetPoint("TOPLEFT", 1, -1)
    fillTex:SetPoint("BOTTOMLEFT", 1, 1)
    themed(function(t) fillTex:SetVertexColor(t.accent[1], t.accent[2], t.accent[3], 0.9) end)
    local percent = text(bar, 14, "text", "CENTER")
    percent:SetPoint("CENTER")

    local heading = text(panel, 24, "title", "CENTER")
    heading:SetPoint("BOTTOM", panel, "CENTER", 0, BAR_H / 2 + 22)
    local body = text(panel, 14, "text", "CENTER")
    body:SetWidth(620)
    body:SetWordWrap(true)
    body:SetSpacing(5)

    local run
    local action = button(panel, 180, function() if run then run() end end, true)
    action:SetHeight(28)
    action:SetPoint("TOP", body, "BOTTOM", 0, -18)

    function panel.Say(title, message, progress, label, onClick)
        run = onClick
        action.label:SetText(label or "")
        action:SetShown(label ~= nil)
        heading:SetText(title)
        body:SetText(message)
        body:ClearAllPoints()
        if progress then
            body:SetPoint("TOP", panel, "CENTER", 0, -BAR_H / 2 - 16)
            local share = math.max(0, math.min(1, progress))
            fillTex:SetWidth(math.max(1, (BAR_W - 2) * share))
            percent:SetText(("%d%%"):format(math.floor(share * 100)))
        else
            body:SetPoint("TOP", panel, "CENTER", 0, BAR_H / 2)
        end
        bar:SetShown(progress ~= nil)
        panel:Show()
    end
    panel:Hide()
    return panel
end

-- The game's messages that mean a bid did not go through: any other red error has nothing to do with it.
local BUY_ERRORS = { "ERR_ITEM_NOT_FOUND", "ERR_AUCTION_DATABASE_ERROR", "ERR_NOT_ENOUGH_MONEY",
    "ERR_AUCTION_HIGHER_BID", "ERR_AUCTION_BID_OWN", "ERR_AUCTION_BID_INCREMENT", "ERR_ITEM_MAX_COUNT" }

local function isBuyError(message)
    if issecretvalue and issecretvalue(message) then return false end
    for _, name in ipairs(BUY_ERRORS) do
        if _G[name] and message == _G[name] then return true end
    end
    return false
end

-- Direct-buy modal over the list: queries live auctions for the clicked item, buys, and confirms completion.
local function buildBuy(list)
    local overlay = box(list, "bg", 0.94)
    overlay:SetAllPoints(list)
    overlay:SetFrameLevel(list:GetFrameLevel() + 20)
    overlay:EnableMouse(true)

    local card = box(overlay, "band", 0.98)
    card:SetSize(450, 184)
    card:SetPoint("CENTER")

    local headBtn = CreateFrame("Button", nil, card)
    headBtn:SetPoint("TOPLEFT", 16, -14)
    headBtn:SetPoint("TOPRIGHT", -16, -14)
    headBtn:SetHeight(36)
    local rim = headBtn:CreateTexture(nil, "BORDER")
    rim:SetTexture(WHITE)
    rim:SetSize(34, 34)
    rim:SetPoint("LEFT")
    local icon = headBtn:CreateTexture(nil, "ARTWORK")
    icon:SetSize(30, 30)
    icon:SetPoint("CENTER", rim)
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    local name = text(headBtn, 14, "title")
    name:SetPoint("LEFT", rim, "RIGHT", 10, 7)
    name:SetPoint("RIGHT", -60, 0)
    local gain = text(headBtn, 14, "done", "RIGHT")
    gain:SetPoint("RIGHT", 0, 7)
    local sub = text(headBtn, 11, "dim")
    sub:SetPoint("LEFT", rim, "RIGHT", 10, -9)
    sub:SetPoint("RIGHT")

    local info = text(card, 12, "text", "CENTER")
    info:SetPoint("TOP", headBtn, "BOTTOM", 0, -14)
    info:SetWidth(410)
    local price = text(card, 16, "title", "CENTER")
    price:SetPoint("TOP", info, "BOTTOM", 0, -8)

    local state = {}
    local buyBtn, openBtn, closeBtn

    -- `why`: what a click on the greyed button says.
    local function setBuyState(canBuy, label, why)
        buyBtn.label:SetText(label or L.AU_BUY)
        buyBtn.SetOn(canBuy, why and state.item and L.AU_BUY_SAY:format(state.item.shownLink, why) or why)
    end

    -- What stands in the way of a purchase, in the chat too: once for each reason while this item is open.
    local function tell(reason)
        if not state.item or state.said[reason] then return end
        state.said[reason] = true
        ns.say(L.AU_BUY_SAY:format(state.item.shownLink, reason))
    end

    local function warn(reason)
        setColor(function(...) info:SetTextColor(...) end, T.warn, 1)
        info:SetText(reason)
        tell(reason)
    end

    local function close()
        overlay:UnregisterAllEvents()
        state = {}
        overlay:Hide()
    end
    overlay.Close = close

    local function queryLive()
        local tag = state
        if not tag.item or not C_AuctionHouse then return end
        tag.ask = A.AskAuctions(tag.item, {
            alive = function(ask)
                return state == tag and tag.ask == ask and not tag.buying and not tag.confirmed and overlay:IsShown()
            end,
            results = function(key) return tag.read(key) end,
            none = function(other)
                local reason = other > 0 and L.AU_BUY_OTHER:format(other) or L.AU_BUY_NONE
                setColor(function(...) info:SetTextColor(...) end, T.text, 1)
                info:SetText(reason)
                price:SetText("")
                setBuyState(false, L.AU_BUY, reason)
                tell(reason)
            end,
            giveUp = function(why)
                warn(L.AU_BUY_NO_ANSWER)
                setBuyState(false, L.AU_BUY, L.AU_BUY_NO_ANSWER)
                -- (what stood in the way, for a bug report)
                ns.say(why)
            end,
        })
    end

    local function confirmSuccess()
        if not state.buying then return end
        local item, paid = state.item, state.boughtPrice or state.price or 0
        state.buying, state.confirmed = false, true
        if PlaySound and SOUNDKIT and SOUNDKIT.LOOT_WINDOW_COIN_SOUND then
            pcall(PlaySound, SOUNDKIT.LOOT_WINDOW_COIN_SOUND)
        end
        local link = item.shownLink or item.name
        local msg = L.AU_BUY_CONFIRMED:format(link, money(paid))
        ns.say(msg)
        draw()
        setColor(function(...) info:SetTextColor(...) end, T.done, 1)
        info:SetText(L.AU_BUY_DONE)
        price:SetText(money(paid))
        setColor(function(...) price:SetTextColor(...) end, T.title, 1)
        openBtn:Hide()
        closeBtn:Hide()
        buyBtn:ClearAllPoints()
        buyBtn:SetPoint("BOTTOM", card, "BOTTOM", 0, 14)
        setBuyState(true, L.AU_BUY_OK)
    end

    local function confirmError(errMsg)
        if not state.buying then return end
        state.buying = false
        bought[state.item.link] = nil
        closeBtn.SetOn(true)
        openBtn.SetOn(true)
        draw()
        -- (a second try may fail for the same reason: it is said again)
        state.said = {}
        warn(errMsg or L.AU_BUY_FAILED)
        setBuyState(false, L.AU_BUY, errMsg or L.AU_BUY_FAILED)
        C_Timer.After(0.5, function()
            if overlay:IsShown() and not state.confirmed and not state.buying then queryLive() end
        end)
    end

    local function startBuy(action)
        state.buying = true
        state.moneyBefore = GetMoney()
        state.boughtPrice = state.price
        setColor(function(...) info:SetTextColor(...) end, T.text, 1)
        info:SetText(L.AU_BUY_WAIT)
        setBuyState(false, L.AU_BUYING, L.AU_BUY_WAIT)
        local tag = state
        bought[state.item.link] = true
        -- (closing now would lose the answer)
        closeBtn.SetOn(false, L.AU_BUY_WAIT)
        openBtn.SetOn(false, L.AU_BUY_WAIT)
        draw()
        local ok, err = pcall(action)
        if not ok then return confirmError(L.AU_BUY_FAILED .. " " .. tostring(err)) end
        -- (no answer is not a failure: the buy button stays off, so the same item is never paid for twice)
        C_Timer.After(8, function()
            if state == tag and state.buying and overlay:IsShown() then
                if GetMoney() <= state.moneyBefore - (state.boughtPrice or 1) then
                    confirmSuccess()
                else
                    warn(L.AU_BUY_UNSURE)
                    setBuyState(false, L.AU_BUYING, L.AU_BUY_UNSURE)
                    closeBtn.SetOn(true)
                    openBtn.SetOn(true)
                end
            end
        end)
    end

    buyBtn = button(card, 110, function()
        if state.confirmed then
            close()
            return
        end
        if not state.item or state.buying or not C_AuctionHouse then return end
        local auctionID, cost = state.auctionID, state.price
        if auctionID and cost then
            -- (far above the listed price, above the limit, or bid on before: asked twice)
            if state.doubt and not state.sure then
                state.sure = true
                setBuyState(true, L.AU_BUY_CONFIRM)
                return
            end
            startBuy(function() C_AuctionHouse.PlaceBid(auctionID, cost) end)
        end
    end, true)
    openBtn = button(card, 150, function()
        local item = state.item
        close()
        if not item then return end
        if A.Shared.Busy() then
            ns.say(L.UP_WAIT_SCAN)
        elseif not A.OpenInAuctionator(item) then
            ns.say(L.AU_SEARCH_FAILED)
        end
    end)
    openBtn.label:SetText(L.AU_BUY_IN_AUCTIONATOR)
    openBtn:SetShown(A.HasAuctionator())
    closeBtn = button(card, 84, close)
    closeBtn.label:SetText(L.AU_BUY_CLOSE)

    local function resetButtons()
        openBtn:SetShown(A.HasAuctionator())
        closeBtn:Show()
        openBtn.SetOn(true)
        closeBtn.SetOn(true)
        openBtn:ClearAllPoints()
        openBtn:SetPoint("BOTTOM", card, "BOTTOM", 0, 14)
        buyBtn:ClearAllPoints()
        buyBtn:SetPoint("RIGHT", openBtn, "LEFT", -8, 0)
        closeBtn:ClearAllPoints()
        closeBtn:SetPoint("LEFT", openBtn, "RIGHT", 8, 0)
    end
    resetButtons()

    headBtn:SetScript("OnEnter", function(self)
        if not state.item then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink(state.item.shownLink)
        if GameTooltip_ShowCompareItem then GameTooltip_ShowCompareItem(GameTooltip) end
        GameTooltip:Show()
    end)
    headBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    overlay:SetScript("OnEvent", function(_, event, arg1, arg2)
        if event == "AUCTION_HOUSE_CLOSED" then
            close()
            return
        elseif state.buying then
            if event == "AUCTION_HOUSE_SHOW_ERROR" then
                confirmError(arg1 and L.AU_BUY_FAILED_CODE:format(tostring(arg1)) or L.AU_BUY_FAILED)
            elseif (event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN")
                and arg1 == "QuestTrackerPro" then
                confirmError(L.AU_BUY_BLOCKED)
            elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" then
                if arg1 == state.auctionID then confirmSuccess() end
            elseif event == "PLAYER_MONEY" then
                if GetMoney() <= state.moneyBefore - (state.boughtPrice or 1) then confirmSuccess() end
            elseif event == "UI_ERROR_MESSAGE" and isBuyError(arg2) then
                confirmError(arg2)
            elseif event == "CHAT_MSG_SYSTEM" and type(arg1) == "string"
                and not (issecretvalue and issecretvalue(arg1)) then
                local bidMsg = ERR_AUCTION_BID_PLACED
                local wonPrefix = ERR_AUCTION_WON_S and ERR_AUCTION_WON_S:gsub("%%s.*", "")
                if (bidMsg and arg1 == bidMsg) or (wonPrefix and arg1:sub(1, #wonPrefix) == wonPrefix) then
                    confirmSuccess()
                end
            end
            return
        elseif state.ask and not state.confirmed then
            state.ask.event(event, arg1)
        end
    end)

    -- Lists what is on sale of the clicked item. False while more pages of it are on their way.
    local function read(key)
        local count = C_AuctionHouse.GetNumItemSearchResults(key) or 0
        local bestID, bestPrice, matches, ownOnly, bidOnly = nil, nil, 0, false, false
        for i = 1, count do
            local r = C_AuctionHouse.GetItemSearchResultInfo(key, i)
            if r then
                -- (the search finds every suffix of the item: only the one that was scored will do)
                local rName = r.itemLink and r.itemLink:match("%[(.-)%]")
                -- (a link the client has not loaded yet carries no name; an item without a suffix has only the one
                -- kind, so that is no reason to leave its auctions out)
                if (rName == state.item.name or (not state.item.suffix and (rName or "") == ""))
                    and not (state.item.suffix and A.Scan and not A.Scan.SameVariant(state.item.link, r.itemLink)) then
                    if (r.buyoutAmount or 0) <= 0 then
                        bidOnly = true
                    elseif r.containsOwnerItem then
                        ownOnly = true
                    else
                        matches = matches + 1
                        if not bestPrice or r.buyoutAmount < bestPrice then
                            bestPrice, bestID = r.buyoutAmount, r.auctionID
                        end
                    end
                end
            end
        end
        -- (the wanted suffix may stand behind the first page of results)
        if not bestID and C_AuctionHouse.HasFullItemSearchResults and C_AuctionHouse.RequestMoreItemSearchResults
            and not C_AuctionHouse.HasFullItemSearchResults(key) then
            C_AuctionHouse.RequestMoreItemSearchResults(key)
            return false
        end
        state.auctionID, state.price, state.sure = bestID, bestPrice, false
        setColor(function(...) info:SetTextColor(...) end, T.text, 1)
        if bestID then
            info:SetText(matches > 1 and L.AU_BUY_FOUND:format(matches) or L.AU_BUY_ONE)
            price:SetText(money(bestPrice))
            local afford = bestPrice <= GetMoney()
            setColor(function(...) price:SetTextColor(...) end, afford and T.title or T.warn, 1)
            setBuyState(afford, L.AU_BUY)
            local limit = options().maxPrice
            local doubt = bought[state.item.link] and L.AU_BUY_AGAIN
                or (bestPrice > state.item.price * 1.5 or (limit and bestPrice > limit)) and L.AU_BUY_DEARER
            state.doubt = doubt ~= nil and doubt ~= false
            if state.doubt then
                setColor(function(...) info:SetTextColor(...) end, T.warn, 1)
                info:SetText(doubt)
                setColor(function(...) price:SetTextColor(...) end, T.warn, 1)
            end
            if not afford then
                info:SetText(L.AU_BUY_NO_MONEY)
                setBuyState(false, L.AU_BUY, L.AU_BUY_NO_MONEY)
                tell(L.AU_BUY_NO_MONEY)
            end
        else
            local reason = ownOnly and L.AU_BUY_OWN or bidOnly and L.AU_BUY_BIDONLY
                or count > 0 and L.AU_BUY_OTHER:format(count) or L.AU_BUY_NONE
            info:SetText(reason)
            price:SetText("")
            setBuyState(false, L.AU_BUY, reason)
            tell(reason)
        end
        return true
    end

    -- A purchase is waiting for its answer: nothing may take its place.
    function overlay.Busy()
        return state.buying == true
    end

    function overlay.Open(item)
        close()
        resetButtons()
        state = { item = item, said = {}, read = read }
        local r, g, b = qualityRGB(item.quality)
        rim:SetVertexColor(r, g, b)
        icon:SetTexture(item.icon)
        name:SetText(item.name)
        name:SetTextColor(r, g, b)
        gain:SetText(gainLabel(item))
        sub:SetText(L.AU_COL_PRICE .. ": " .. money(item.price))
        setColor(function(...) info:SetTextColor(...) end, T.text, 1)
        info:SetText(L.AU_BUY_CHECKING)
        price:SetText("")
        setBuyState(false, L.AU_BUY, L.AU_BUY_CHECKING)
        for _, ev in ipairs({ "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED", "PLAYER_MONEY",
            "UI_ERROR_MESSAGE", "CHAT_MSG_SYSTEM", "AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_SHOW_ERROR",
            "AUCTION_HOUSE_PURCHASE_COMPLETED", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN",
            "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED",
            "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "AUCTION_HOUSE_BROWSE_FAILURE" }) do
            overlay:RegisterEvent(ev)
        end
        overlay:Show()
        queryLive()
    end

    overlay:Hide()
    return overlay
end

refreshPrices = function()
    if scanning or A.Refresh() then return end
    ns.say(A.RefreshProblem())
end

---------------------------------------------------------------------------
-- The frame
---------------------------------------------------------------------------
local controls = {}

local function refreshControls()
    if controls[1] then controls[1].Place() end
    for _, control in ipairs(controls) do control.Update() end
end

local function buildEquipBar(parent)
    local eb = CreateFrame("Button", nil, parent)
    eb:SetPoint("TOPLEFT", 1, -1)
    eb:SetPoint("TOPRIGHT", -1, -1)
    eb:SetHeight(EQUIP_H)
    eb.bg = fill(eb, "BACKGROUND", "band", 0.65)
    eb.bg:SetAllPoints()
    eb.rule = fill(eb, "BORDER", "accent", 0.45)
    eb.rule:SetPoint("BOTTOMLEFT")
    eb.rule:SetPoint("BOTTOMRIGHT")
    eb.rule:SetHeight(1)

    eb.rim = eb:CreateTexture(nil, "BORDER")
    eb.rim:SetTexture(WHITE)
    eb.rim:SetSize(28, 28)
    eb.rim:SetPoint("LEFT", 10, 0)
    eb.icon = eb:CreateTexture(nil, "ARTWORK")
    eb.icon:SetSize(25, 25)
    eb.icon:SetPoint("CENTER", eb.rim)
    eb.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    eb.offers = text(eb, 11, "dim", "RIGHT")
    eb.offers:SetPoint("RIGHT", -10, 0)
    -- (how old the prices are: here, where the row of controls above can never run into it)
    eb.age = text(eb, 11, "dim", "RIGHT")
    eb.age:SetPoint("RIGHT", eb.offers, "LEFT", -14, 0)
    eb.prefix = text(eb, 11, "dim")
    eb.prefix:SetPoint("LEFT", eb.rim, "RIGHT", 8, 0)
    eb.prefix:SetText(L.AU_EQUIPPED)
    eb.name = text(eb, 13, "title")
    eb.sub = text(eb, 11, "dim")
    eb.sub:SetPoint("BOTTOMLEFT", 10, 6)
    eb.sub:SetPoint("RIGHT", eb.age, "LEFT", -8, 0)

    eb:SetScript("OnEnter", function(self)
        if not self.link then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink(self.link)
        GameTooltip:Show()
    end)
    eb:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return eb
end

-- The page lies over the whole auction window: who opens it with the controller drives it (B hands the pad back to
-- the game, which closes the auction window as on any of its pages). A frame later: the navigation is attached then.
local function takePad(page)
    local pad = _G.MonraGamepad
    -- (inside another window that window has the controller)
    if page.padHosted or not (pad and pad.GivePad and pad.IsGamepadStyle and pad.IsGamepadStyle() and C_Timer) then return end
    C_Timer.After(0.1, function()
        if page:IsVisible() then pad.GivePad(page) end
    end)
end

local function dropPad(page)
    local pad = _G.MonraGamepad
    if pad and pad.DropPad then pad.DropPad(page) end
end

local function build()
    T = ns.Theme.Resolve()
    local s = A.Settings()
    frame = box(AuctionHouseFrame, "bg", 1)
    frame:SetPoint("TOPLEFT", 6, -28)
    frame:SetPoint("BOTTOMRIGHT", -6, 30)
    frame:SetFrameLevel(AuctionHouseFrame:GetFrameLevel() + 10)
    frame:EnableMouse(true)
    if ns.PadWindow then ns.PadWindow(frame, { beside = true }) end

    -- One row: who scores and the filters on the left, the prices' refresh on the right.
    local refresh = button(frame, 120, function() refreshPrices() end, true)
    frame.refresh = refresh
    refresh:SetPoint("TOPRIGHT", -10, -9)
    refresh.label:SetText(L.AU_REFRESH)
    refresh:SetWidth(math.ceil(refresh.label:GetStringWidth()) + 24)
    refresh.tipTitle, refresh.tip = L.AU_REFRESH, L.AU_REFRESH_TIP
    refresh:SetShown(A.CanScan())

    -- Who scores, and by which scale.
    local engine = chooser(frame, 190, L.AU_ENGINE, function()
        local out = {}
        for _, e in ipairs(A.Engines()) do out[#out + 1] = { e.id, e.name } end
        return out
    end, function()
        local e = A.Engine()
        return e and e.id
    end, function(value)
        local current = A.Engine()
        if current and current.id == value then return end
        A.SetListEngine(value)
        refreshControls()
    end)
    engine:SetPoint("TOPLEFT", 10, -9)
    local scale = chooser(frame, 220, L.AU_SCALE, function()
        local _, scales = A.Scale()
        local out = {}
        for _, entry in ipairs(scales) do out[#out + 1] = { entry.id, entry.name } end
        return out
    end, function()
        local current = A.Scale()
        return current and current.id
    end, function(value)
        local current, _, e = A.Scale()
        if current and current.id == value then return end
        if e then A.SetListScale(e.id, value) end
    end)

    local function filter(key, value)
        s[key] = value
        offset = 0
        rebuild()
    end
    local top = chooser(frame, 130, L.AU_TOP, function()
        return { { 1, "1" }, { 3, "3" }, { 5, "5" }, { 10, "10" }, { 0, L.AU_ALL } }
    end, function() return s.topN end, function(v) filter("topN", v) end)
    top:SetPoint("LEFT", scale, "RIGHT", 4, 0)
    -- Only the marked items, such as every slot's "Best + value" in one list.
    local show = chooser(frame, 160, L.AU_SHOW, function()
        return { { "all", L.AU_ALL }, { "both", L.AU_BOTH }, { "best", L.AU_BEST }, { "value", L.AU_VALUE } }
    end, function() return s.show or "all" end, function(v)
        filter("show", v ~= "all" and v or nil)
        refreshControls()
    end)
    show:SetPoint("LEFT", top, "RIGHT", 4, 0)
    -- Lists what can be worn a few levels from now.
    local ahead = chooser(frame, 120, L.AU_AHEAD, function()
        local out = {}
        for _, n in ipairs({ 0, 1, 2, 3, 4, A.LEVEL_SPAN }) do out[#out + 1] = { n, "+" .. n } end
        return out
    end, function() return A.Ahead() end, function(v)
        if v == A.Ahead() then return end
        s.ahead = v
        refreshControls()
        A.Shared.Invalidate(0)
    end)
    -- (the count per slot says nothing about a list of marked items)
    local showText = top.Update
    function top.Update()
        showText()
        top.SetOn(s.show == nil, L.AU_TOP_OFF)
    end
    -- (with one scoring addon there is nothing to choose: its drop-down is left out)
    engine.Place = function()
        local choice = #A.Engines() > 1
        engine:SetShown(choice)
        scale:ClearAllPoints()
        if choice then
            scale:SetPoint("LEFT", engine, "RIGHT", 4, 0)
        else
            scale:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -9)
        end
    end

    local function coinInput(width, maxLetters, iconPath, initial, onChange)
        local wrap = box(frame, "bg", 1)
        wrap:SetSize(width, BAR_H_CONTROLS)
        -- (the same soft face as the buttons beside it)
        themed(function(t)
            wrap:SetBackdropColor(t.text[1], t.text[2], t.text[3], 0.07)
            wrap:SetBackdropBorderColor(t.text[1], t.text[2], t.text[3], 0.13)
        end)
        local coin = wrap:CreateTexture(nil, "OVERLAY")
        coin:SetTexture(iconPath)
        coin:SetSize(13, 13)
        coin:SetPoint("RIGHT", -4, 0)
        local edit = CreateFrame("EditBox", nil, wrap)
        edit.monraField = true -- the pad keyboard may fill it
        edit:SetPoint("LEFT", wrap, "LEFT", 5, 0)
        edit:SetPoint("RIGHT", coin, "LEFT", -3, 0)
        edit:SetHeight(14)
        if edit.SetTextInsets then edit:SetTextInsets(0, 0, 0, 0) end
        edit:SetAutoFocus(false)
        edit:SetNumeric(true)
        edit:SetMaxLetters(maxLetters)
        edit:SetJustifyH("RIGHT")
        if edit.SetJustifyV then edit:SetJustifyV("MIDDLE") end
        edit:SetFontObject("GameFontHighlightSmall")
        wrap:EnableMouse(true)
        wrap:SetScript("OnMouseDown", function() edit:SetFocus() end)
        themed(function(t)
            edit:SetFont(t.font and t.font.path or STANDARD_TEXT_FONT, 11, t.font and t.font.flags or "")
            edit:SetTextColor(t.text[1], t.text[2], t.text[3])
        end)
        edit:SetText(initial > 0 and tostring(initial) or "")
        edit:SetScript("OnEnterPressed", edit.ClearFocus)
        edit:SetScript("OnEscapePressed", edit.ClearFocus)
        local zero = text(wrap, 11, "dim", "RIGHT")
        zero:SetPoint("RIGHT", coin, "LEFT", -3, 0)
        zero:SetText("0")
        zero:SetShown(initial == 0)
        edit:SetScript("OnTextChanged", function(self, userInput)
            zero:SetShown(self:GetText() == "")
            if userInput then onChange(tonumber(self:GetText()) or 0) end
        end)
        return wrap, edit
    end

    local maxCaption = text(frame, 11, "dim")
    maxCaption:SetPoint("LEFT", show, "RIGHT", 10, 0)
    maxCaption:SetText(L.AU_MAX_PRICE)
    local goldBox, gold = coinInput(52, 6, "Interface\\MoneyFrame\\UI-GoldIcon", s.maxGold,
        function(v) filter("maxGold", v) end)
    goldBox:SetPoint("LEFT", maxCaption, "RIGHT", 6, 0)
    local silverBox, silver = coinInput(38, 2, "Interface\\MoneyFrame\\UI-SilverIcon", s.maxSilver,
        function(v) filter("maxSilver", math.min(99, v)) end)
    silverBox:SetPoint("LEFT", goldBox, "RIGHT", 4, 0)
    gold:SetScript("OnTabPressed", function() silver:SetFocus() end)
    silver:SetScript("OnTabPressed", function(self) self:ClearFocus() end)

    showEverything = function()
        s.maxGold, s.maxSilver, s.show = 0, 0, nil
        gold:SetText("")
        silver:SetText("")
        refreshControls()
        offset = 0
        rebuild()
    end

    controls = { engine, scale, top, show, ahead }

    local content = CreateFrame("Frame", nil, frame)
    content:SetPoint("TOPLEFT", 10, -40)
    content:SetPoint("BOTTOMRIGHT", -10, 8)

    -- Left pane: equipment slots with best upgrade badge.
    local slotsBox = box(content, "bg", 1)
    slotsBox:SetPoint("TOPLEFT")
    slotsBox:SetPoint("BOTTOMLEFT")
    slotsBox:SetWidth(SLOT_W)
    -- (the row of controls is full: it sits under the slots, where their rows leave room)
    ahead:SetParent(slotsBox)
    ahead:SetPoint("BOTTOMLEFT", 4, 1)
    ahead:SetFrameLevel(slotsBox:GetFrameLevel() + 10)
    local slotTitles = CreateFrame("Frame", nil, slotsBox)
    slotTitles:SetPoint("TOPLEFT", 2, -2)
    slotTitles:SetPoint("TOPRIGHT", -10, -2)
    slotTitles:SetHeight(HEAD_H)
    local stLeft = text(slotTitles, 11, "dim")
    stLeft:SetPoint("LEFT", 8, 0)
    stLeft:SetText(L.AU_SLOT_COL)
    local stRight = text(slotTitles, 11, "dim", "RIGHT")
    stRight:SetPoint("RIGHT", -4, 0)
    stRight:SetText(L.AU_BEST_COL)
    local stLine = fill(slotTitles, "ARTWORK", "accent", 0.5)
    stLine:SetPoint("BOTTOMLEFT")
    stLine:SetPoint("BOTTOMRIGHT")
    stLine:SetHeight(1)

    local slotBody = CreateFrame("Frame", nil, slotsBox)
    slotBody:SetPoint("TOPLEFT", 2, -2 - HEAD_H)
    slotBody:SetPoint("BOTTOMRIGHT", -2, 2)
    frame.slotRows = {}
    for i = 1, SLOT_ROWS do frame.slotRows[i] = makeSlotRow(slotBody, i) end
    slotsBox:EnableMouseWheel(true)
    slotsBox:SetScript("OnMouseWheel", function(_, delta)
        slotOffset = slotOffset - delta * 2
        draw()
    end)
    frame.slotTrack = makeTrack(slotBody, function(share)
        local to = math.floor(share * #slotItems - SLOT_ROWS / 2 + 0.5)
        to = math.max(0, math.min(math.max(0, #slotItems - SLOT_ROWS), to))
        if to ~= slotOffset then slotOffset = to; draw() end
    end)

    -- Right pane: equipped item strip + detailed upgrade offers.
    local detailBox = box(content, "bg", 1)
    detailBox:SetPoint("TOPLEFT", slotsBox, "TOPRIGHT", 8, 0)
    detailBox:SetPoint("BOTTOMRIGHT")
    frame.equipBar = buildEquipBar(detailBox)
    frame.age = frame.equipBar.age

    local titles = CreateFrame("Frame", nil, detailBox)
    titles:SetPoint("TOPLEFT", 2, -EQUIP_H - 2)
    titles:SetPoint("TOPRIGHT", -10, -EQUIP_H - 2)
    titles:SetHeight(HEAD_H)
    local colItem = text(titles, 11, "dim")
    colItem:SetPoint("LEFT", 46, 0)
    colItem:SetText(L.AU_COL_ITEM)
    local colPrice = text(titles, 11, "dim", "RIGHT")
    colPrice:SetPoint("RIGHT", -64, 0)
    colPrice:SetText(L.AU_COL_PRICE)
    local colUp = text(titles, 11, "dim", "RIGHT")
    colUp:SetPoint("RIGHT", colPrice, "LEFT", -84, 0)
    colUp:SetText(L.AU_COL_UPGRADE)
    local under = fill(titles, "ARTWORK", "accent", 0.5)
    under:SetPoint("BOTTOMLEFT")
    under:SetPoint("BOTTOMRIGHT")
    under:SetHeight(1)

    local body = CreateFrame("Frame", nil, detailBox)
    body:SetPoint("TOPLEFT", 2, -EQUIP_H - HEAD_H - 2)
    body:SetPoint("BOTTOMRIGHT", -2, 2)
    frame.rows = {}
    for i = 1, ROWS do frame.rows[i] = makeDetailRow(body, i) end
    detailBox:EnableMouseWheel(true)
    detailBox:SetScript("OnMouseWheel", function(_, delta)
        offset = offset - delta * 2
        draw()
    end)
    frame.track = makeTrack(body, function(share)
        local to = math.floor(share * #lines - ROWS / 2 + 0.5)
        to = math.max(0, math.min(math.max(0, #lines - ROWS), to))
        if to ~= offset then offset = to; draw() end
    end)

    frame.notice = buildNotice(content)
    frame.buy = buildBuy(content)
    openBuy = frame.buy.Open

    ns.Theme.OnChange(function()
        T = ns.Theme.Resolve()
        for _, fn in ipairs(paint) do fn(T) end
        refreshControls()
        draw()
    end)
    frame:SetScript("OnShow", function(self)
        takePad(self)
        refreshControls()
        A.Shared.Open()
        rebuild()
        -- (not on the way to a buy: the scan would get in the way of its search)
        if not buying and A.ScanOnOpen then A.ScanOnOpen() end
    end)
    frame:SetScript("OnHide", function(self)
        dropPad(self)
        closeDropdown()
        if frame.buy then frame.buy.Close() end
        A.Shared.Pace()
    end)
    frame:Hide()
    A.Shared.Watch({ shown = function() return frame:IsVisible() end, changed = changed })
end

---------------------------------------------------------------------------
-- On and off
---------------------------------------------------------------------------
-- The auction window exists only after it was opened once; Auctionator brings the tab library.
-- Without an addon the tab needs, it says which and where to get it. Auctionator brings the library that makes
-- tabs: without it we put a tab of our own in the auction window's row.
local function buildMissing()
    local t = ns.Theme.Resolve()
    local page = CreateFrame("Frame", nil, AuctionHouseFrame)
    page:SetPoint("TOPLEFT", 6, -28)
    page:SetPoint("BOTTOMRIGHT", -6, 30)
    page:SetFrameLevel(AuctionHouseFrame:GetFrameLevel() + 10)
    page:EnableMouse(true)
    local bg = page:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(t.bg[1], t.bg[2], t.bg[3], 0.98)
    local notice = ns.AddonNotice(page)
    notice:SetPoint("CENTER")
    page:SetScript("OnShow", function() notice.Fill(420, t.accent, t.text) end)
    page:Hide()
    return page
end

-- The tab's name in the colour of the player's class. (A colour code, so that it stays whoever paints the tab.)
local function tabName()
    local class = UnitClass and select(2, UnitClass("player"))
    local colour = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    if not (colour and colour.colorStr) then return L.AU_TAB end
    return "|c" .. colour.colorStr .. L.AU_TAB .. "|r"
end

local function ownButton(page)
    local b = CreateFrame("Button", nil, AuctionHouseFrame, "UIPanelButtonTemplate")
    b:SetSize(130, 24)
    b:SetPoint("TOPRIGHT", AuctionHouseFrame, "BOTTOMRIGHT", -8, -2)
    b:SetText(tabName())
    b:SetScript("OnClick", function() page:SetShown(not page:IsShown()) end)
    -- (another page of the auction window: out of its way)
    if hooksecurefunc and AuctionHouseFrame.SetDisplayMode then
        hooksecurefunc(AuctionHouseFrame, "SetDisplayMode", function() page:Hide() end)
    end
    AuctionHouseFrame:HookScript("OnHide", function() page:Hide() end)
    return b
end

-- The tab furthest right on the row of `last`: another addon may have put its own there already.
local function rowEnd(house, last, ours)
    local top, left, right = last:GetTop(), last:GetLeft(), last:GetRight()
    local best = last
    if not (top and left and right) then return best end
    local function look(parent, depth)
        for _, child in ipairs({ parent:GetChildren() }) do
            if child ~= ours and not (child.IsForbidden and child:IsForbidden()) and child:IsShown() then
                local t, l, r = child:GetTop(), child:GetLeft(), child:GetRight()
                if child:GetObjectType() == "Button" and t and l and r and math.abs(t - top) < 6
                    and l > left and r > right and r - l < 200 then
                    best, right = child, r
                end
                if depth > 1 then look(child, depth - 1) end
            end
        end
    end
    look(house, 2)
    return best
end

local selectOwn -- opens our page from our own tab or button

-- Where there is no tab library: a tab with the game's own art in the auction window's row, so it looks like its
-- neighbours in any interface. A window without that row gets a button.
local function ownTab(page)
    local house = AuctionHouseFrame
    local tabs = house.Tabs
    if not (tabs and #tabs > 0 and house.SetDisplayMode and PanelTemplates_TabResize) then
        selectOwn = function() page:Show() end
        return ownButton(page)
    end
    local natives = {}
    for i, native in ipairs(tabs) do natives[i] = native end
    local tab = CreateFrame("Button", "QuestTrackerProAHTab", house, "AuctionHouseFrameDisplayModeTabTemplate")
    tab:SetText(tabName())
    PanelTemplates_TabResize(tab, 20, nil, 70)
    PanelTemplates_DeselectTab(tab)
    -- On the window's list of tabs, like the game's own: interface addons that dress whatever is on it find ours too.
    if tabs[#tabs] ~= tab then tabs[#tabs + 1] = tab end
    ns.Theme.SkinTab(tab)

    local function place()
        local last = natives[#natives]
        -- (as far from its neighbour as the window's own tabs are from each other)
        local gap = 3
        if natives[2] then
            local _, _, relativePoint, x = natives[2]:GetPoint(1)
            if type(relativePoint) == "string" and relativePoint:find("RIGHT") and type(x) == "number" then gap = x end
        end
        local after = rowEnd(house, last, tab)
        tab:ClearAllPoints()
        -- (a tab that hangs on ours cannot be hung on)
        if not pcall(tab.SetPoint, tab, "LEFT", after, "RIGHT", gap, 0) then
            tab:SetPoint("LEFT", last, "RIGHT", gap, 0)
        end
    end

    local function deselect()
        page:Hide()
        PanelTemplates_DeselectTab(tab)
        ns.Theme.SetTabSelection(tab, false)
    end

    selectOwn = function()
        -- (no page of the game's: any of its tabs turns back to it)
        house:SetDisplayMode({})
        house.displayMode = nil
        for _, native in ipairs(natives) do PanelTemplates_DeselectTab(native) end
        PanelTemplates_SelectTab(tab)
        ns.Theme.SetTabSelection(tab, true)
        if house.SetTitle then house:SetTitle(tabName()) end
        page:Show()
    end
    tab:SetScript("OnClick", function()
        if PlaySound and SOUNDKIT then PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB) end
        selectOwn()
    end)
    if hooksecurefunc then hooksecurefunc(house, "SetDisplayMode", deselect) end
    house:HookScript("OnHide", deselect)
    place()
    return tab, place
end

local missing, own, placeOwn -- the notice, our own tab where there is no tab library, and what puts it in its place
local home -- the page's own place, while another window shows it

local function addTab()
    if not A.TabOn() or not AuctionHouseFrame then return end
    lib = lib or (LibStub and LibStub("LibAHTab-1-0", true))
    if not frame and not missing then
        if A.Available() then
            build()
            if lib then
                lib:CreateTab(TAB_ID, frame, tabName(), tabName())
            else
                -- (only Auctionator brings the tab library)
                own, placeOwn = ownTab(frame)
            end
        else
            missing = buildMissing()
            if lib then
                lib:CreateTab(TAB_ID, missing, tabName(), tabName())
            else
                own, placeOwn = ownTab(missing)
            end
        end
    end
    if own then
        own:Show()
        if placeOwn then placeOwn() end
    else
        lib:GetButton(TAB_ID):Show()
    end
end

-- The switch is on: the tab stands there, with the list or with what the list misses.
function A.TabOn()
    return ns.InitDB().quests.ahUpgrades == true
end

local watcher

-- Follows the switch: listens for the auction window only while the feature is on.
function A.Update()
    if A.TabOn() then
        if not watcher then
            watcher = CreateFrame("Frame")
            watcher:SetScript("OnEvent", function()
                -- A moment later, so that the tab stands after Auctionator's own.
                C_Timer.After(0.1, addTab)
            end)
        end
        watcher:RegisterEvent("AUCTION_HOUSE_SHOW")
        if AuctionHouseFrame and AuctionHouseFrame:IsShown() then addTab() end
    else
        if watcher then watcher:UnregisterAllEvents() end
        local page = frame or missing
        if page then
            if page:IsShown() and AuctionHouseFrameDisplayMode then
                AuctionHouseFrame:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
            end
            page:Hide()
            if own then own:Hide() else lib:GetButton(TAB_ID):Hide() end
        end
    end
    A.Shared.Update()
end

-- A buy from the upgrade window: the auction window turns to our tab and the buy dialog opens there. False when it
-- cannot (auction house closed, tab switched off, ammo).
function A.BuyHere(item)
    if not (A.TabOn() and A.HouseOpen() and canBuyHere(item)) then return false end
    addTab()
    if not frame then return false end
    -- (turning to the tab closes the dialog, and the answer to the bid would be lost)
    if frame.buy.Busy() then
        ns.say(L.AU_BUY_WAIT)
        return true
    end
    if home and frame:IsVisible() then
        openBuy(item)
        return true
    end
    buying = true
    if own then selectOwn() else lib:SetSelected(TAB_ID) end
    buying = false
    if not frame:IsVisible() then return false end
    openBuy(item)
    return true
end

-- What to say when neither our dialog nor Auctionator could take the item.
function A.WhyNotBuy(item)
    if not A.HouseOpen() then return L.AU_SEARCH_FAILED end
    if item.extra == "ammo" then return L.AU_BUY_AMMO end
    if not A.TabOn() and not A.HasAuctionator() then return L.AU_BUY_NEED_TAB end
    return L.AU_SEARCH_FAILED
end

-- The same drop-down for the upgrade window's choice of scale.
function A.Dropdown(owner, list, get, set)
    T = ns.Theme.Resolve()
    for _, fn in ipairs(paint) do fn(T) end
    openDropdown(owner, list, get, set)
end

function A.CloseDropdown()
    closeDropdown()
end

-- Another auction window (Monra UI's) shows the page inside its own frame, at the page's own size scaled to fit.
function A.CanHost()
    return A.TabOn() and A.Available()
end

-- into: the frame to show it in; nil gives it back to the game's auction window. False when it cannot be shown.
function A.Host(into)
    if into then
        if not A.CanHost() then return false end
        addTab()
        if not frame then return false end
        frame:Hide()
        home = home or { wide = frame:GetWidth(), high = frame:GetHeight() }
        frame.padHosted = true
        frame:SetParent(into)
        frame:ClearAllPoints()
        frame:SetPoint("CENTER", into, "CENTER")
        frame:SetSize(home.wide, home.high)
        frame:SetScale(math.min(into:GetWidth() / home.wide, into:GetHeight() / home.high))
        frame:SetFrameLevel(into:GetFrameLevel() + 2)
        if frame.gamepadNav then frame.gamepadNav.Refresh() end
        frame:Show()
    elseif home then
        home = nil
        frame:Hide()
        frame.padHosted = nil
        frame:SetParent(AuctionHouseFrame)
        frame:SetScale(1)
        frame:ClearAllPoints()
        frame:SetPoint("TOPLEFT", 6, -28)
        frame:SetPoint("BOTTOMRIGHT", -6, 30)
        frame:SetFrameLevel(AuctionHouseFrame:GetFrameLevel() + 10)
        if frame.gamepadNav then frame.gamepadNav.Refresh() end
    end
    return true
end

-- The buy dialog while it is up: the window around the page keeps the controller on it.
function A.Popup()
    local buy = frame and frame.buy
    return buy and buy:IsShown() and buy or nil
end

-- True when there was a dialog to answer: closed, unless a purchase is still waiting for its answer.
function A.ClosePopup()
    local buy = A.Popup()
    if not buy then return false end
    if not buy.Busy() then buy.Close() end
    return true
end

local api = _G.QuestTrackerProAPI
if api then
    api.CanHostUpgrades, api.HostUpgrades = A.CanHost, A.Host
    api.UpgradesPopup, api.CloseUpgradesPopup = A.Popup, A.ClosePopup
end

-- At login every addon is loaded: the price source and the scoring addons can be looked for.
local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    A.Update()
end)
