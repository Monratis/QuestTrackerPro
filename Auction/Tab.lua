-- Quest Tracker Pro, auction upgrades: the "QTP Upgrades" tab of the auction window. Off unless switched on in the
-- options; while off, or without Auctionator and a scoring addon, nothing here is created or listens.
local _, ns = ...
local L = ns.L
local A = ns.Auction

local TAB_ID = "QuestTrackerProUpgrades"
local WHITE = "Interface\\Buttons\\WHITE8X8"
local ROW_H, ROWS = 30, 11
local HEAD_H = 20 -- the column titles above the rows
-- Where the columns stand in a row: from the left edge, or (below zero) from the right one.
local NAME_X, NAME_W, PICK_X, GAIN_X, PRICE_X = 46, 310, 366, -150, -10
local RESCAN_DELAY = 2

local frame, lib, T
local found, job, stale = nil, nil, true -- the list is kept until the prices, the gear or the choices change
local requested = false -- a scan was asked for because there were no prices at all
local age, problem, unread
local scanning = false -- Auctionator is scanning: nothing of ours runs until it is done
local scanned = 0 -- how far the running scan is, 0..1
local lines, offset, shown = {}, 0, 0
local folded = {} -- slots folded away, until logout
local madeWith -- the scale and level the list was made with
local refused = false -- Auctionator would not scan just now: said at the bottom for a while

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

local function text(parent, size, key, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    themed(function(t)
        fs:SetFont(t.font and t.font.path or STANDARD_TEXT_FONT, size, t.font and t.font.flags or "")
        setColor(function(...) fs:SetTextColor(...) end, t[key], 1)
        fs:SetShadowOffset(1, -1)
        fs:SetShadowColor(0, 0, 0, 0.8)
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
        setColor(function(...) f:SetBackdropBorderColor(...) end, t.border, 0.8)
    end)
    return f
end

local function tooltip(owner, title, body)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:SetText(title, 1, 1, 1)
    if body then GameTooltip:AddLine(body, nil, nil, nil, true) end
    GameTooltip:Show()
end

-- A flat button. `primary` fills it with the accent colour.
local function button(parent, width, onClick, primary)
    local b = CreateFrame("Button", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    b:SetSize(width, 22)
    b:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    b.label = text(b, 11, "text", "CENTER")
    if primary then themed(function() b.label:SetTextColor(1, 1, 1) end) end
    b.label:SetPoint("LEFT", 6, 0)
    b.label:SetPoint("RIGHT", -6, 0)
    local over = false
    local function look()
        if primary then
            setColor(function(...) b:SetBackdropColor(...) end, T.accent, over and 0.55 or 0.32)
        else
            setColor(function(...) b:SetBackdropColor(...) end, over and T.accent or T.band, over and 0.22 or 0.95)
        end
        setColor(function(...) b:SetBackdropBorderColor(...) end, (over or primary) and T.accent or T.dim,
            over and 1 or primary and 0.8 or 0.45)
    end
    themed(look)
    b:SetScript("OnEnter", function(self)
        over = true
        look()
        if self.tipTitle then tooltip(self, self.tipTitle, self.tip) end
    end)
    b:SetScript("OnLeave", function()
        over = false
        look()
        GameTooltip:Hide()
    end)
    b:SetScript("OnMouseDown", function(self) self.label:SetPoint("LEFT", 7, -1) end)
    b:SetScript("OnMouseUp", function(self) self.label:SetPoint("LEFT", 6, 0) end)
    b:SetScript("OnClick", onClick)
    -- Greyed and not clickable while its work cannot be done.
    function b.SetOn(on)
        b:SetEnabled(on)
        b:SetAlpha(on and 1 or 0.45)
    end
    return b
end

-- A flat tick box with its label; get/set read and write the setting.
local function check(parent, label, tip, get, set)
    local b = CreateFrame("Button", nil, parent)
    local square = box(b, "band", 0.95)
    square:SetSize(14, 14)
    square:SetPoint("LEFT")
    local mark = square:CreateTexture(nil, "OVERLAY")
    mark:SetTexture(WHITE)
    mark:SetPoint("TOPLEFT", 3, -3)
    mark:SetPoint("BOTTOMRIGHT", -3, 3)
    themed(function(t) mark:SetVertexColor(t.accent[1], t.accent[2], t.accent[3]) end)
    local fs = text(b, 11, "text")
    fs:SetPoint("LEFT", square, "RIGHT", 5, 0)
    fs:SetText(label)
    b:SetSize(19 + fs:GetStringWidth() + 2, 22)
    local function edge(over)
        local on = over or get()
        setColor(function(...) square:SetBackdropBorderColor(...) end, on and T.accent or T.dim, on and 1 or 0.7)
    end
    b.Update = function()
        mark:SetShown(get())
        edge(false)
    end
    b:SetScript("OnClick", function()
        set(not get())
        b.Update()
    end)
    b:SetScript("OnEnter", function(self)
        edge(true)
        tooltip(self, label, tip)
    end)
    b:SetScript("OnLeave", function()
        edge(false)
        GameTooltip:Hide()
    end)
    return b
end

-- A drop-down: what it chooses on the left, the choice in the accent colour, an arrow. It opens the game's context
-- menu; without that menu a click goes to the next choice. choices() -> { { value, label }, ... }.
local function chooser(parent, width, caption, choices, get, set)
    local b
    b = button(parent, width, function(self)
        local list = choices()
        if #list == 0 then return end
        if MenuUtil and MenuUtil.CreateContextMenu then
            MenuUtil.CreateContextMenu(self, function(_, root)
                for _, choice in ipairs(list) do
                    root:CreateRadio(choice[2], function() return get() == choice[1] end, function()
                        set(choice[1])
                        self.Update()
                    end)
                end
            end)
        else
            local nextIndex = 1
            for i, choice in ipairs(list) do
                if choice[1] == get() then nextIndex = i % #list + 1 end
            end
            set(list[nextIndex][1])
            self.Update()
        end
    end)
    b.label:Hide()
    local name = text(b, 11, "dim")
    name:SetPoint("LEFT", 8, 0)
    name:SetText(caption)
    local arrow = b:CreateTexture(nil, "OVERLAY")
    arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
    arrow:SetSize(14, 14)
    arrow:SetPoint("RIGHT", -4, 0)
    if arrow.SetRotation then arrow:SetRotation(-math.pi / 2) end
    local value = text(b, 11, "title", "RIGHT")
    value:SetPoint("LEFT", name, "RIGHT", 6, 0)
    value:SetPoint("RIGHT", arrow, "LEFT", -3, 0)
    function b.Update()
        local chosen = "-"
        for _, choice in ipairs(choices()) do
            if choice[1] == get() then chosen = choice[2] end
        end
        value:SetText(chosen)
    end
    return b
end

-- A small coloured label in a row.
local function chip(row, key)
    local c = CreateFrame("Frame", nil, row, BackdropTemplateMixin and "BackdropTemplate" or nil)
    c:SetHeight(16)
    c:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    c.label = text(c, 10, "text", "CENTER")
    c.label:SetPoint("CENTER")
    function c.Set(message, colorKey)
        local color = T[colorKey or key]
        c:SetBackdropColor(color[1], color[2], color[3], 0.16)
        c:SetBackdropBorderColor(color[1], color[2], color[3], 0.6)
        c.label:SetTextColor(color[1], color[2], color[3])
        c.label:SetText(message)
        c:SetWidth(c.label:GetStringWidth() + 12)
        c:Show()
    end
    return c
end

---------------------------------------------------------------------------
-- The list
---------------------------------------------------------------------------
local function money(copper)
    return ns.FormatMoney(math.floor(copper + 0.5))
end

local function options()
    local s = A.Settings()
    local maxPrice = s.maxGold > 0 and s.maxGold * 10000 or nil
    if s.affordable then maxPrice = math.min(maxPrice or math.huge, GetMoney()) end
    local _, class = UnitClass("player")
    return {
        maxPrice = maxPrice, minGain = s.minGain, topN = s.topN, hideWorse = s.hideWorse, hands = s.hands,
        armorOnly = s.armorOnly and A.BestArmor(class, UnitLevel("player")) or nil,
    }
end

local function slotName(group)
    if group == "INVTYPE_WEAPON" then return L.AU_SLOT_WEAPON end
    if group == "INVTYPE_WEAPONOFFHAND" then return L.AU_SLOT_OFFHAND end
    return _G[group] or group
end

local function statusText()
    if refused then return L.AU_REFRESH_FAILED end
    if scanning then return L.AU_SCAN_STATUS:format(math.floor(scanned * 100)) end
    if job then return L.AU_SEARCHING:format(job.done, job.total) end
    if problem then return L["AU_ERR_" .. problem:upper()] end
    if found and #lines == 0 then return #found == 0 and L.AU_NONE or L.AU_NONE_FILTERED:format(#found) end
    if not found then return "" end
    local out = L.AU_SHOWN:format(shown, #found)
    if unread and unread > 0 then out = out .. " " .. L.AU_UNREAD:format(unread) end
    return out
end

-- Which filters are on, as advice: what to loosen when they hide every upgrade.
local function filterTips()
    local s, tips = A.Settings(), {}
    if s.maxGold > 0 then tips[#tips + 1] = L.AU_TIP_GOLD end
    if s.affordable then tips[#tips + 1] = L.AU_TIP_AFFORD end
    if s.minGain > 0 then tips[#tips + 1] = L.AU_TIP_GAIN end
    if s.armorOnly then tips[#tips + 1] = L.AU_TIP_ARMOR end
    if s.hands ~= "any" then tips[#tips + 1] = L.AU_TIP_HANDS end
    return table.concat(tips, "\n")
end

-- The big panel in the list, where the player looks: how far a scan or a search is, or why there is nothing to
-- show and what to do about it. Hidden while there are items.
local showEverything -- (defined with the controls)
local refreshPrices, draw

local function notice()
    local n = frame.notice
    if scanning then
        n.Say(L.AU_SCANNING, L.AU_SCAN_WAIT, scanned)
    elseif job then
        local scoring = job.scoring and job.total > 0
        n.Say(L.AU_SEARCH_TITLE, scoring and L.AU_SEARCHING:format(job.done, job.total) or L.AU_READING,
            scoring and job.done / job.total or 0)
    elseif problem then
        n.Say(L.AU_ERR_TITLE, L["AU_ERR_" .. problem:upper()], nil,
            problem == "no_source" and L.AU_REFRESH or nil, refreshPrices)
    elseif found and #found == 0 then
        n.Say(L.AU_NONE_TITLE, L.AU_NONE .. "\n\n" .. L.AU_NONE_TIP, nil, L.AU_REFRESH, refreshPrices)
    elseif found and #lines == 0 then
        n.Say(L.AU_FILTERED_TITLE, L.AU_NONE_FILTERED:format(#found) .. "\n\n" .. filterTips(), nil,
            L.AU_SHOW_ALL, showEverything)
    else
        n:Hide()
    end
    frame.status:SetShown(refused or not n:IsShown())
    frame.refresh.SetOn(not scanning)
end

draw = function()
    local maxOffset = math.max(0, #lines - ROWS)
    offset = math.max(0, math.min(offset, maxOffset))
    for i, row in ipairs(frame.rows) do
        local line = lines[offset + i]
        local item = line and line.item
        row.item, row.group = item, line and line.group
        if not item then
            row.hover:Hide()
            row.edge:Hide()
        end
        row:SetShown(line ~= nil)
        for _, part in ipairs(row.headParts) do part:SetShown(line ~= nil and not item) end
        for _, part in ipairs(row.parts) do part:SetShown(item ~= nil) end
        row.stripe:SetShown(item ~= nil and (offset + i) % 2 == 0)
        if line and not item then
            row.head:SetText(line.head)
            if row.arrow.SetRotation then row.arrow:SetRotation(line.folded and 0 or -math.pi / 2) end
            row.count:SetText(line.count)
        elseif item then
            row.icon:SetTexture(item.icon)
            local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[item.quality or 1]
            local r, g, b = color and color.r or 1, color and color.g or 1, color and color.b or 1
            row.rim:SetVertexColor(r, g, b)
            row.name:SetText(item.name)
            row.name:SetTextColor(r, g, b)
            row.pick:Hide()
            row.note:Hide()
            if item.best and item.value then row.pick.Set(L.AU_BOTH, "purple")
            elseif item.best then row.pick.Set(L.AU_BEST, "done")
            elseif item.value then row.pick.Set(L.AU_VALUE, "shop") end
            if item.note == "offhand" then
                row.note:ClearAllPoints()
                row.note:SetPoint("LEFT", row, "LEFT", PICK_X + (row.pick:IsShown() and row.pick:GetWidth() + 4 or 0), 0)
                row.note.Set(L.AU_OFFHAND_EMPTY, "warn")
            end
            row.gain:SetText(item.extra and item.extra ~= "ammo" and ("+%d"):format(item.delta)
                or item.pct and ("+%d%%"):format(math.floor(item.pct * 100 + 0.5)) or L.AU_NEW)
            row.meter:SetWidth(math.max(2, 60 * line.share))
            row.price:SetText(money(item.price))
            row.price:SetAlpha(item.price > GetMoney() and 0.5 or 1)
        end
    end
    local track = frame.track
    track:SetShown(maxOffset > 0)
    if maxOffset > 0 then
        local h = track:GetHeight()
        local thumb = math.max(20, h * ROWS / #lines)
        track.thumb:SetHeight(thumb)
        track.thumb:ClearAllPoints()
        track.thumb:SetPoint("TOP", track, "TOP", 0, -(h - thumb) * offset / maxOffset)
    end
    frame.status:SetText(statusText())
    notice()
    frame.age:SetText(not age and "" or age == 0 and L.AU_AGE_TODAY or L.AU_AGE_DAYS:format(age))
    local tone = T[age and age > 1 and "warn" or "dim"]
    frame.age:SetTextColor(tone[1], tone[2], tone[3])
end

local function rebuild()
    if not frame then return end
    lines, shown = {}, 0
    if found then
        for _, group in ipairs(A.Rows(found, options())) do
            local closed = folded[group.group] == true
            lines[#lines + 1] = { head = slotName(group.group), group = group.group, count = #group.items,
                folded = closed }
            local best = 0
            for _, item in ipairs(group.items) do best = math.max(best, item.delta or 0) end
            for _, item in ipairs(group.items) do
                shown = shown + 1
                if not closed then
                    lines[#lines + 1] = { item = item, share = best > 0 and (item.delta or 0) / best or 0 }
                end
            end
        end
    end
    draw()
end

local function search()
    if not frame or not frame:IsVisible() or scanning then return end
    stale, problem = false, nil
    madeWith = A.Key()
    job = A.Find(function(current)
        job = current
        frame.status:SetText(statusText())
        notice()
    end, function(done, result)
        job = nil
        age, unread = done.age, done.unread
        if result == "done" and done.empty then
            result = "no_source"
        end
        if result == "done" then
            found, offset = done.found, 0
        else
            found, problem = nil, result
            stale = true
        end
        rebuild()
        -- With no prices at all there is nothing to show: ask for a scan, once. Any later scan is the player's click.
        if not requested and not scanning and result == "no_source" then
            requested = true
            A.Refresh()
        end
    end)
    rebuild()
end

local queued = false
-- The prices, the gear or the choice of scale changed: search again, now or when the tab is next opened.
local function invalidate(delay)
    stale = true
    if scanning or queued or not frame or not frame:IsVisible() then return end
    queued = true
    C_Timer.After(delay or RESCAN_DELAY, function()
        queued = false
        if stale then search() end
    end)
end

-- A column's left edge, `x` from the left of a row or (below zero) its right edge from the right.
local function place(region, row, x, y)
    if x < 0 then
        region:SetPoint("RIGHT", row, "RIGHT", x, y or 0)
    else
        region:SetPoint("LEFT", row, "LEFT", x, y or 0)
    end
end

local function fill(row, layer, key, alpha)
    local tex = row:CreateTexture(nil, layer)
    tex:SetTexture(WHITE)
    themed(function(t) tex:SetVertexColor(t[key][1], t[key][2], t[key][3], alpha) end)
    return tex
end

local function makeRow(parent, i)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
    row:SetPoint("TOPRIGHT", -10, -(i - 1) * ROW_H)
    row.stripe = fill(row, "BACKGROUND", "text", 0.05)
    row.stripe:SetAllPoints()
    local hover = fill(row, "BORDER", "accent", 0.14)
    hover:SetAllPoints()
    hover:Hide()
    local edge = fill(row, "ARTWORK", "accent", 1)
    edge:SetPoint("TOPLEFT")
    edge:SetPoint("BOTTOMLEFT")
    edge:SetWidth(3)
    edge:Hide()
    row.hover, row.edge = hover, edge

    -- A slot's heading: a band with its name, how many items it lists, and a click folds it.
    local band = fill(row, "BORDER", "accent", 0.10)
    band:SetPoint("TOPLEFT", 0, -3)
    band:SetPoint("BOTTOMRIGHT", 0, 3)
    local stripe = fill(row, "ARTWORK", "accent", 0.9)
    stripe:SetPoint("TOPLEFT", band)
    stripe:SetPoint("BOTTOMLEFT", band)
    stripe:SetWidth(3)
    row.arrow = row:CreateTexture(nil, "ARTWORK")
    row.arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
    row.arrow:SetSize(14, 14)
    row.arrow:SetPoint("LEFT", 9, 0)
    row.head = text(row, 13, "title")
    row.head:SetPoint("LEFT", 28, 0)
    row.count = text(row, 11, "text", "RIGHT")
    row.count:SetPoint("RIGHT", -8, 0)
    row.headParts = { band, stripe, row.arrow, row.head, row.count }

    row.rim = row:CreateTexture(nil, "BORDER", nil, 1)
    row.rim:SetTexture(WHITE)
    row.rim:SetSize(ROW_H - 4, ROW_H - 4)
    row.rim:SetPoint("LEFT", 8, 0)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ROW_H - 7, ROW_H - 7)
    row.icon:SetPoint("CENTER", row.rim)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    row.name = text(row, 13, "text")
    place(row.name, row, NAME_X)
    row.name:SetWidth(NAME_W)
    row.pick = chip(row, "done")
    row.pick:SetPoint("LEFT", row, "LEFT", PICK_X, 0)
    row.note = chip(row, "warn")
    row.gain = text(row, 14, "done", "RIGHT")
    place(row.gain, row, GAIN_X, 3)
    row.gain:SetWidth(70)
    -- How this upgrade compares with the best one of its slot.
    row.meter = fill(row, "ARTWORK", "done", 0.85)
    row.meter:SetHeight(3)
    row.meter:SetPoint("BOTTOMLEFT", row, "BOTTOMRIGHT", GAIN_X - 60, 4)
    row.price = text(row, 12, "text", "RIGHT")
    place(row.price, row, PRICE_X)
    row.price:SetWidth(130)
    row.parts = { row.rim, row.icon, row.name, row.pick, row.note, row.gain, row.meter, row.price }

    row:SetScript("OnEnter", function(self)
        if not self.item then return end
        hover:Show()
        edge:Show()
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink(self.item.shownLink)
        GameTooltip:AddLine(L.AU_ROW_HINT, 0.6, 0.8, 1, true)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
        hover:Hide()
        edge:Hide()
        GameTooltip:Hide()
    end)
    row:SetScript("OnClick", function(self)
        local item = self.item
        if not item then
            if self.group then
                folded[self.group] = not folded[self.group] or nil
                rebuild()
            end
            return
        end
        local _, link = ((C_Item and C_Item.GetItemInfo) or GetItemInfo)(item.shownLink)
        if link and IsModifiedClick and IsModifiedClick() and HandleModifiedItemClick then
            HandleModifiedItemClick(link)
        elseif not A.Search(item) then
            ns.say(L.AU_SEARCH_FAILED)
        end
    end)
    return row
end

---------------------------------------------------------------------------
-- The frame
---------------------------------------------------------------------------
local controls = {}

local function refreshControls()
    for _, control in ipairs(controls) do control.Update() end
end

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
    local fill = bar:CreateTexture(nil, "ARTWORK")
    fill:SetTexture(WHITE)
    fill:SetPoint("TOPLEFT", 1, -1)
    fill:SetPoint("BOTTOMLEFT", 1, 1)
    themed(function(t) fill:SetVertexColor(t.accent[1], t.accent[2], t.accent[3], 0.9) end)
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

    -- progress: 0..1 shows the bar; without it the text moves up into its place. label and onClick add a button.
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
            fill:SetWidth(math.max(1, (BAR_W - 2) * share))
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

-- Follows Auctionator's scans for as long as the tab exists.
local function watchScans()
    A.WatchScan(function(progress, completed)
        local was = scanning
        scanning, scanned = progress ~= nil, progress or 0
        if not scanning then
            -- New prices: what was kept is dropped, and one search follows.
            if completed then
                A.Forget()
                invalidate()
            elseif was and stale then
                invalidate()
            end
            rebuild()
        elseif job then
            A.Cancel()
            job, stale = nil, true
            rebuild()
        else
            frame.status:SetText(statusText())
            notice()
        end
    end)
end

refreshPrices = function()
    if refused or scanning or A.Refresh() then return end
    ns.say(L.AU_REFRESH_FAILED)
    refused = true
    draw()
    C_Timer.After(8, function()
        refused = false
        draw()
    end)
end

local function build()
    T = ns.Theme.Resolve()
    local s = A.Settings()
    frame = box(AuctionHouseFrame, "bg", 1)
    frame:SetPoint("TOPLEFT", 6, -28)
    frame:SetPoint("BOTTOMRIGHT", -6, 30)
    frame:SetFrameLevel(AuctionHouseFrame:GetFrameLevel() + 10)
    frame:EnableMouse(true)

    local band = fill(frame, "BORDER", "accent", 0.14)
    band:SetPoint("TOPLEFT", 1, -1)
    band:SetPoint("TOPRIGHT", -1, -1)
    band:SetHeight(32)
    local rule = fill(frame, "ARTWORK", "accent", 0.8)
    rule:SetPoint("TOPLEFT", band, "BOTTOMLEFT")
    rule:SetPoint("TOPRIGHT", band, "BOTTOMRIGHT")
    rule:SetHeight(1)
    local title = text(frame, 15, "title")
    title:SetPoint("LEFT", band, "LEFT", 12, 0)
    title:SetText(L.AU_TITLE)
    local refresh = button(frame, 130, function() refreshPrices() end, true)
    frame.refresh = refresh
    refresh:SetPoint("RIGHT", band, "RIGHT", -8, 0)
    refresh.label:SetText(L.AU_REFRESH)
    refresh.tipTitle, refresh.tip = L.AU_REFRESH, L.AU_REFRESH_TIP
    frame.age = text(frame, 11, "dim", "RIGHT")
    frame.age:SetPoint("RIGHT", refresh, "LEFT", -10, 0)

    local bar = box(frame, "band", 0.55)
    bar:SetPoint("TOPLEFT", 10, -37)
    bar:SetPoint("TOPRIGHT", -10, -37)
    bar:SetHeight(56)

    -- Who scores, and by which scale.
    local engine = chooser(frame, 180, L.AU_ENGINE, function()
        local out = {}
        for _, e in ipairs(A.Engines()) do out[#out + 1] = { e.id, e.name } end
        return out
    end, function()
        local e = A.Engine()
        return e and e.id
    end, function(value)
        s.engine = value
        refreshControls()
        invalidate(0)
    end)
    engine:SetPoint("TOPLEFT", 16, -42)
    local scale = chooser(frame, 270, L.AU_SCALE, function()
        local _, scales = A.Scale()
        local out = {}
        for _, entry in ipairs(scales) do out[#out + 1] = { entry.id, entry.name } end
        return out
    end, function()
        local current = A.Scale()
        return current and current.id
    end, function(value)
        local e = A.Engine()
        if e then s.scale[e.id] = value end
        invalidate(0)
    end)
    scale:SetPoint("LEFT", engine, "RIGHT", 6, 0)

    local function filter(key, value)
        s[key] = value
        offset = 0
        rebuild()
    end
    local top = chooser(frame, 130, L.AU_TOP, function()
        return { { 1, "1" }, { 3, "3" }, { 5, "5" }, { 10, "10" }, { 0, L.AU_ALL } }
    end, function() return s.topN end, function(v) filter("topN", v) end)
    top:SetPoint("LEFT", scale, "RIGHT", 6, 0)
    local gain = chooser(frame, 150, L.AU_MIN_GAIN, function()
        return { { 0, L.AU_ANY }, { 3, "+3%" }, { 5, "+5%" }, { 10, "+10%" }, { 20, "+20%" } }
    end, function() return s.minGain end, function(v) filter("minGain", v) end)
    gain:SetPoint("LEFT", top, "RIGHT", 6, 0)

    local hands = chooser(frame, 180, L.AU_HANDS, function()
        return { { "any", L.AU_ANY }, { "one", L.AU_HANDS_ONE }, { "two", L.AU_HANDS_TWO } }
    end, function() return s.hands end, function(v) filter("hands", v) end)
    hands:SetPoint("TOPLEFT", 16, -68)

    local maxCaption = text(frame, 11, "text")
    maxCaption:SetPoint("LEFT", hands, "RIGHT", 14, 0)
    maxCaption:SetText(L.AU_MAX_PRICE)
    local goldBox = box(frame, "bg", 1)
    goldBox:SetSize(60, 22)
    goldBox:SetPoint("LEFT", maxCaption, "RIGHT", 6, 0)
    local gold = CreateFrame("EditBox", nil, goldBox)
    gold:SetPoint("TOPLEFT", 5, 0)
    gold:SetPoint("BOTTOMRIGHT", -5, 0)
    gold:SetAutoFocus(false)
    gold:SetNumeric(true)
    gold:SetMaxLetters(6)
    gold:SetFontObject("GameFontHighlightSmall")
    gold:SetText(s.maxGold > 0 and tostring(s.maxGold) or "")
    gold:SetScript("OnEnterPressed", gold.ClearFocus)
    gold:SetScript("OnEscapePressed", gold.ClearFocus)
    local any = text(goldBox, 11, "dim")
    any:SetPoint("LEFT", 6, 0)
    any:SetText(L.AU_ANY)
    any:SetShown(s.maxGold == 0)
    gold:SetScript("OnTextChanged", function(self, userInput)
        any:SetShown(self:GetText() == "")
        if userInput then filter("maxGold", tonumber(self:GetText()) or 0) end
    end)
    showEverything = function()
        s.maxGold, s.minGain, s.hands = 0, 0, "any"
        s.affordable, s.armorOnly, s.hideWorse = false, false, false
        gold:SetText("")
        refreshControls()
        offset = 0
        rebuild()
    end

    local affordable = check(frame, L.AU_AFFORD, L.AU_AFFORD_TIP,
        function() return s.affordable end, function(v) filter("affordable", v) end)
    affordable:SetPoint("LEFT", goldBox, "RIGHT", 14, 0)
    local armor = check(frame, L.AU_ARMOR, L.AU_ARMOR_TIP,
        function() return s.armorOnly end, function(v) filter("armorOnly", v) end)
    armor:SetPoint("LEFT", affordable, "RIGHT", 14, 0)
    local worse = check(frame, L.AU_HIDE_WORSE, L.AU_HIDE_WORSE_TIP,
        function() return s.hideWorse end, function(v) filter("hideWorse", v) end)
    worse:SetPoint("LEFT", armor, "RIGHT", 14, 0)
    controls = { engine, scale, top, gain, hands, affordable, armor, worse }

    local list = box(frame, "bg", 1)
    list:SetPoint("TOPLEFT", 10, -97)
    list:SetPoint("TOPRIGHT", -10, -97)
    list:SetHeight(HEAD_H + ROWS * ROW_H + 4)
    local titles = CreateFrame("Frame", nil, list)
    titles:SetPoint("TOPLEFT", 2, -2)
    titles:SetPoint("TOPRIGHT", -12, -2)
    titles:SetHeight(HEAD_H)
    for _, column in ipairs({ { L.AU_COL_ITEM, NAME_X }, { L.AU_COL_PICK, PICK_X },
        { L.AU_COL_UPGRADE, GAIN_X, "RIGHT" }, { L.AU_COL_PRICE, PRICE_X, "RIGHT" } }) do
        local title = text(titles, 11, "dim", column[3])
        place(title, titles, column[2])
        title:SetText(column[1])
    end
    local under = fill(titles, "ARTWORK", "accent", 0.5)
    under:SetPoint("BOTTOMLEFT")
    under:SetPoint("BOTTOMRIGHT")
    under:SetHeight(1)
    local body = CreateFrame("Frame", nil, list)
    body:SetPoint("TOPLEFT", 2, -2 - HEAD_H)
    body:SetPoint("BOTTOMRIGHT", -2, 2)
    frame.rows = {}
    for i = 1, ROWS do frame.rows[i] = makeRow(body, i) end
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta)
        offset = offset - delta * 3
        draw()
    end)
    frame.track = CreateFrame("Frame", nil, body)
    frame.track:SetWidth(6)
    frame.track:SetPoint("TOPRIGHT", -2, -2)
    frame.track:SetPoint("BOTTOMRIGHT", -2, 2)
    frame.track.thumb = frame.track:CreateTexture(nil, "ARTWORK")
    frame.track.thumb:SetTexture(WHITE)
    frame.track.thumb:SetWidth(6)
    frame.track:EnableMouse(true)
    local function drag(self)
        local top, height = self:GetTop(), self:GetHeight()
        if not top or not height or height <= 0 then return end
        local _, y = GetCursorPosition()
        local share = (top - y / self:GetEffectiveScale()) / height
        local to = math.floor(share * #lines - ROWS / 2 + 0.5)
        to = math.max(0, math.min(math.max(0, #lines - ROWS), to))
        if to ~= offset then
            offset = to
            draw()
        end
    end
    frame.track:SetScript("OnMouseDown", function(self)
        drag(self)
        self:SetScript("OnUpdate", drag)
    end)
    frame.track:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
    frame.track:SetScript("OnHide", function(self) self:SetScript("OnUpdate", nil) end)
    themed(function(t) frame.track.thumb:SetVertexColor(t.accent[1], t.accent[2], t.accent[3], 0.6) end)

    frame.notice = buildNotice(list)

    frame.status = text(frame, 11, "dim")
    frame.status:SetPoint("BOTTOMLEFT", 12, 8)
    frame.status:SetPoint("BOTTOMRIGHT", -12, 8)

    ns.Theme.OnChange(function()
        T = ns.Theme.Resolve()
        for _, fn in ipairs(paint) do fn(T) end
        refreshControls()
        draw()
    end)
    -- What is worn changes what counts as an upgrade, also while the tab is closed.
    local gear = CreateFrame("Frame")
    gear:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
    gear:RegisterEvent("PLAYER_LEVEL_UP")
    gear:SetScript("OnEvent", function() invalidate() end)

    frame:SetScript("OnShow", function(self)
        self:RegisterEvent("PLAYER_MONEY")
        refreshControls()
        if (stale or madeWith ~= A.Key()) and not scanning then search() else rebuild() end
    end)
    frame:SetScript("OnHide", function(self)
        self:UnregisterAllEvents()
        if job then
            A.Cancel()
            job, stale = nil, true
        end
    end)
    frame:SetScript("OnEvent", function(_, event)
        if event == "PLAYER_MONEY" then rebuild() end
    end)
    frame:Hide()
    watchScans()
    -- Pawn calls this when a scale or its weights change.
    local function rescore()
        A.ForgetScores()
        invalidate()
    end
    for _, name in ipairs({ "PawnSetStatValue", "PawnSetScaleNormalizationFactor", "PawnImportScale",
        "PawnResetScalesCore" }) do
        if type(_G[name]) == "function" and hooksecurefunc then hooksecurefunc(name, rescore) end
    end
end

---------------------------------------------------------------------------
-- On and off
---------------------------------------------------------------------------
-- The auction window exists only after it was opened once; Auctionator brings the tab library.
local function addTab()
    if not A.Enabled() or not AuctionHouseFrame then return end
    lib = lib or (LibStub and LibStub("LibAHTab-1-0", true))
    if not lib then return end
    if not frame then
        build()
        lib:CreateTab(TAB_ID, frame, L.AU_TAB, L.AU_TITLE)
    end
    lib:GetButton(TAB_ID):Show()
end

local watcher

-- Follows the switch: listens for the auction window only while the feature is on.
function A.Update()
    if A.Enabled() then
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
        A.Cancel()
        job, found, stale = nil, nil, true
        if frame then
            if frame:IsShown() and AuctionHouseFrameDisplayMode then
                AuctionHouseFrame:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
            end
            frame:Hide()
            lib:GetButton(TAB_ID):Hide()
        end
    end
end

-- At login every addon is loaded: the price source and the scoring addons can be looked for.
local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function(self)
    self:UnregisterAllEvents()
    A.Update()
end)
