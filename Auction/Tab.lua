-- Quest Tracker Pro, auction upgrades: the "QTP Upgrades" tab of the auction window. Off unless switched on in the
-- options; while off, or without Auctionator and a scoring addon, nothing here is created or listens.
local _, ns = ...
local L = ns.L
local A = ns.Auction

local TAB_ID = "QuestTrackerProUpgrades"
local WHITE = "Interface\\Buttons\\WHITE8X8"
local ROW_H, ROWS = 28, 13
local RESCAN_DELAY = 2

local frame, lib, T
local found, job, stale = nil, nil, true
local age, problem, unread
local lines, offset = {}, 0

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

local function button(parent, width, onClick)
    local b = CreateFrame("Button", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    b:SetSize(width, 22)
    b:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    b.label = text(b, 11, "text", "CENTER")
    b.label:SetPoint("LEFT", 6, 0)
    b.label:SetPoint("RIGHT", -6, 0)
    themed(function(t)
        setColor(function(...) b:SetBackdropColor(...) end, t.band, 0.9)
        setColor(function(...) b:SetBackdropBorderColor(...) end, t.border, 0.9)
    end)
    b:SetScript("OnEnter", function(self)
        setColor(function(...) self:SetBackdropBorderColor(...) end, T.accent, 1)
        if self.tipTitle then tooltip(self, self.tipTitle, self.tip) end
    end)
    b:SetScript("OnLeave", function(self)
        setColor(function(...) self:SetBackdropBorderColor(...) end, T.border, 0.9)
        GameTooltip:Hide()
    end)
    b:SetScript("OnClick", onClick)
    return b
end

-- A flat tick box with its label; get/set read and write the setting.
local function check(parent, label, tip, get, set)
    local b = CreateFrame("Button", nil, parent)
    local square = box(b, "band", 0.9)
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
    b:SetSize(19 + fs:GetStringWidth() + 2, 20)
    b.Update = function() mark:SetShown(get()) end
    b:SetScript("OnClick", function()
        set(not get())
        b.Update()
    end)
    b:SetScript("OnEnter", function(self) tooltip(self, label, tip) end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

-- A button that opens the game's context menu with one choice to pick; without that menu a click goes to the
-- next choice. choices() -> { { value, label }, ... }.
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
    function b.Update()
        local shown = "-"
        for _, choice in ipairs(choices()) do
            if choice[1] == get() then shown = choice[2] end
        end
        b.label:SetText(caption:format(shown))
    end
    return b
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
    if job then return L.AU_SEARCHING:format(job.done, job.total) end
    if problem then return L["AU_ERR_" .. problem:upper()] end
    if found and #lines == 0 then return #found == 0 and L.AU_NONE or L.AU_NONE_FILTERED:format(#found) end
    if not found then return "" end
    local shown = 0
    for _, line in ipairs(lines) do
        if line.item then shown = shown + 1 end
    end
    local out = L.AU_SHOWN:format(shown, #found)
    if unread and unread > 0 then out = out .. " " .. L.AU_UNREAD:format(unread) end
    return out
end

local function draw()
    local maxOffset = math.max(0, #lines - ROWS)
    offset = math.max(0, math.min(offset, maxOffset))
    for i, row in ipairs(frame.rows) do
        local line = lines[offset + i]
        local item = line and line.item
        row.item = item
        row:SetShown(line ~= nil)
        row.head:SetText(line and line.head or "")
        row.head:SetShown(line ~= nil and not item)
        row.headRule:SetShown(line ~= nil and not item)
        for _, part in ipairs(row.parts) do part:SetShown(item ~= nil) end
        if item then
            row.icon:SetTexture(item.icon)
            local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[item.quality or 1]
            row.name:SetText(item.name)
            row.name:SetTextColor(color and color.r or 1, color and color.g or 1, color and color.b or 1)
            local note = item.note == "offhand" and L.AU_OFFHAND_EMPTY or nil
            local tag = item.best and item.value and L.AU_BOTH or item.best and L.AU_BEST
                or item.value and L.AU_VALUE or ""
            row.tag:SetText(note and (tag ~= "" and (tag .. " - " .. note) or note) or tag)
            row.gain:SetText(item.pct and ("+%d%%"):format(math.floor(item.pct * 100 + 0.5)) or L.AU_NEW)
            row.price:SetText(money(item.price))
            row.price:SetAlpha(item.price > GetMoney() and 0.45 or 1)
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
    frame.age:SetText(not age and "" or age == 0 and L.AU_AGE_TODAY or L.AU_AGE_DAYS:format(age))
end

local function rebuild()
    if not frame then return end
    lines = {}
    if found then
        for _, group in ipairs(A.Rows(found, options())) do
            lines[#lines + 1] = { head = slotName(group.group) }
            for _, item in ipairs(group.items) do lines[#lines + 1] = { item = item } end
        end
    end
    draw()
end

local function search()
    if not frame or not frame:IsShown() then return end
    stale, problem = false, nil
    job = A.Find(function(current)
        job = current
        frame.status:SetText(statusText())
    end, function(done, result)
        job = nil
        age, unread = done.age, done.unread
        if result == "done" then
            found, offset = done.found, 0
        else
            found, problem = nil, result
            stale = true
        end
        rebuild()
    end)
    rebuild()
end

local queued = false
-- The prices, the gear or the choice of scale changed: search again, now or when the tab is next opened.
local function invalidate(delay)
    stale = true
    if queued or not frame or not frame:IsShown() then return end
    queued = true
    C_Timer.After(delay or RESCAN_DELAY, function()
        queued = false
        if stale then search() end
    end)
end

local function makeRow(parent, i)
    local row = CreateFrame("Button", nil, parent)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
    row:SetPoint("TOPRIGHT", -10, -(i - 1) * ROW_H)
    local hover = row:CreateTexture(nil, "BACKGROUND")
    hover:SetTexture(WHITE)
    hover:SetAllPoints()
    themed(function(t) hover:SetVertexColor(t.accent[1], t.accent[2], t.accent[3], 0.12) end)
    hover:Hide()

    row.head = text(row, 12, "title")
    row.head:SetPoint("BOTTOMLEFT", 4, 5)
    row.headRule = row:CreateTexture(nil, "ARTWORK")
    row.headRule:SetTexture(WHITE)
    row.headRule:SetHeight(1)
    row.headRule:SetPoint("BOTTOMLEFT", 4, 1)
    row.headRule:SetPoint("BOTTOMRIGHT", -4, 1)
    themed(function(t) row.headRule:SetVertexColor(t.accent[1], t.accent[2], t.accent[3], 0.35) end)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ROW_H - 4, ROW_H - 4)
    row.icon:SetPoint("LEFT", 6, 0)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    row.name = text(row, 12, "text")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 8, 0)
    row.name:SetWidth(320)
    row.tag = text(row, 10, "shop")
    row.tag:SetPoint("LEFT", row.name, "RIGHT", 8, 0)
    row.tag:SetWidth(190)
    row.price = text(row, 11, "text", "RIGHT")
    row.price:SetPoint("RIGHT", -6, 0)
    row.price:SetWidth(100)
    row.gain = text(row, 12, "done", "RIGHT")
    row.gain:SetPoint("RIGHT", row.price, "LEFT", -12, 0)
    row.gain:SetWidth(60)
    row.parts = { row.icon, row.name, row.tag, row.price, row.gain }

    row:SetScript("OnEnter", function(self)
        if not self.item then return end
        hover:Show()
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetHyperlink(self.item.shownLink)
        GameTooltip:AddLine(L.AU_ROW_HINT, 0.6, 0.8, 1, true)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function()
        hover:Hide()
        GameTooltip:Hide()
    end)
    row:SetScript("OnClick", function(self)
        local item = self.item
        if not item then return end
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

local function build()
    T = ns.Theme.Resolve()
    local s = A.Settings()
    frame = box(AuctionHouseFrame, "bg", 0.97)
    frame:SetPoint("TOPLEFT", 6, -28)
    frame:SetPoint("BOTTOMRIGHT", -6, 30)
    frame:SetFrameLevel(AuctionHouseFrame:GetFrameLevel() + 10)
    frame:EnableMouse(true)

    local title = text(frame, 14, "title")
    title:SetPoint("TOPLEFT", 12, -11)
    title:SetText(L.AU_TITLE)
    local refresh = button(frame, 110, function()
        if not A.Refresh() then
            ns.say(L.AU_REFRESH_FAILED)
        end
    end)
    refresh:SetPoint("TOPRIGHT", -10, -7)
    refresh.label:SetText(L.AU_REFRESH)
    refresh.tipTitle, refresh.tip = L.AU_REFRESH, L.AU_REFRESH_TIP
    frame.age = text(frame, 11, "dim", "RIGHT")
    frame.age:SetPoint("RIGHT", refresh, "LEFT", -10, 0)

    -- Who scores, and by which scale.
    local engine = chooser(frame, 170, L.AU_ENGINE, function()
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
    engine:SetPoint("TOPLEFT", 10, -36)
    local scale = chooser(frame, 260, L.AU_SCALE, function()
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
    local top = chooser(frame, 120, L.AU_TOP, function()
        return { { 1, "1" }, { 3, "3" }, { 5, "5" }, { 10, "10" }, { 0, L.AU_ALL } }
    end, function() return s.topN end, function(v) filter("topN", v) end)
    top:SetPoint("LEFT", scale, "RIGHT", 6, 0)
    local gain = chooser(frame, 140, L.AU_MIN_GAIN, function()
        return { { 0, L.AU_ANY }, { 3, "+3%" }, { 5, "+5%" }, { 10, "+10%" }, { 20, "+20%" } }
    end, function() return s.minGain end, function(v) filter("minGain", v) end)
    gain:SetPoint("LEFT", top, "RIGHT", 6, 0)

    local hands = chooser(frame, 170, L.AU_HANDS, function()
        return { { "any", L.AU_ANY }, { "one", L.AU_HANDS_ONE }, { "two", L.AU_HANDS_TWO } }
    end, function() return s.hands end, function(v) filter("hands", v) end)
    hands:SetPoint("TOPLEFT", 10, -62)

    local maxCaption = text(frame, 11, "text")
    maxCaption:SetPoint("LEFT", hands, "RIGHT", 10, 0)
    maxCaption:SetText(L.AU_MAX_PRICE)
    local goldBox = box(frame, "band", 0.9)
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
    gold:SetScript("OnTextChanged", function(self, userInput)
        if userInput then filter("maxGold", tonumber(self:GetText()) or 0) end
    end)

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

    local list = box(frame, "bg", 0.5)
    list:SetPoint("TOPLEFT", 10, -92)
    list:SetPoint("TOPRIGHT", -10, -92)
    list:SetHeight(ROWS * ROW_H + 4)
    local body = CreateFrame("Frame", nil, list)
    body:SetPoint("TOPLEFT", 2, -2)
    body:SetPoint("BOTTOMRIGHT", -2, 2)
    frame.rows = {}
    for i = 1, ROWS do frame.rows[i] = makeRow(body, i) end
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta)
        offset = offset - delta * 3
        draw()
    end)
    frame.track = CreateFrame("Frame", nil, body)
    frame.track:SetWidth(4)
    frame.track:SetPoint("TOPRIGHT", -2, -2)
    frame.track:SetPoint("BOTTOMRIGHT", -2, 2)
    frame.track.thumb = frame.track:CreateTexture(nil, "ARTWORK")
    frame.track.thumb:SetTexture(WHITE)
    frame.track.thumb:SetWidth(4)
    themed(function(t) frame.track.thumb:SetVertexColor(t.accent[1], t.accent[2], t.accent[3], 0.6) end)

    frame.status = text(frame, 11, "dim")
    frame.status:SetPoint("BOTTOMLEFT", 12, 8)
    frame.status:SetPoint("BOTTOMRIGHT", -12, 8)

    ns.Theme.OnChange(function()
        T = ns.Theme.Resolve()
        for _, fn in ipairs(paint) do fn(T) end
    end)
    ns.WatchAuctionPrices(function() invalidate() end)

    frame:SetScript("OnShow", function(self)
        self:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
        self:RegisterEvent("PLAYER_LEVEL_UP")
        self:RegisterEvent("PLAYER_MONEY")
        refreshControls()
        if stale then search() else rebuild() end
    end)
    frame:SetScript("OnHide", function(self)
        self:UnregisterAllEvents()
        if job then
            A.Cancel()
            job, stale = nil, true
        end
    end)
    frame:SetScript("OnEvent", function(_, event)
        if event == "PLAYER_MONEY" then rebuild() else invalidate() end
    end)
    frame:Hide()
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
                stale = true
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
