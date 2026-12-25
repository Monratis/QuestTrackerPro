-- Quest Tracker Pro: the "Integrations" page under Esc > Options > AddOns > Quest Tracker Pro.
-- Lists QuestieDB and every optional addon Quest Tracker Pro works with, what each one adds,
-- whether it is active right now, and a copyable link to its project page.
local _, ns = ...

local L = ns.L

local CURSE = "https://www.curseforge.com/wow/addons/"
local ROW_H, HEADER_H = 26, 24
local GREEN, YELLOW, GREY = "|cff40ff40", "|cffffb040", "|cff888888"

local function SettingsTable()
    return ns.InitDB and ns.InitDB().quests or nil
end

local function SettingOn(key)
    local s = SettingsTable()
    return not s or s[key] ~= false
end

local function Global(name)
    return function()
        local value = _G[name]
        return type(value) == "table" or type(value) == "function"
    end
end

local function IndexedTable(name)
    return function()
        local value = _G[name]
        return type(value) == "table" and type(value[1]) == "table"
    end
end

local function AddonLoaded(folder)
    local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    if not isLoaded then return false end
    local ok, loaded = pcall(isLoaded, folder)
    return ok and loaded == true
end

local function AnyGlobal(...)
    local args = { ... }
    return function()
        for _, name in ipairs(args) do
            local value = _G[name]
            if type(value) == "table" or type(value) == "function" then
                return true
            end
        end
        return false
    end
end

local GROUPS = {
    { header = "INT_HDR_QUESTS", icon = "Interface\\GossipFrame\\AvailableQuestIcon", entries = {
        { name = "QuestieDB", folder = "QuestieDB", feature = "INT_FEAT_QUESTIEDB",
            active = function() return ns.LibQuestieDB ~= nil end, url = CURSE .. "questiedb" },
        { name = "Questie", folder = "Questie", feature = "INT_FEAT_QUESTIE",
            active = function() return AnyGlobal("Questie", "QuestieLoader")() or AddonLoaded("Questie") end,
            url = CURSE .. "questie" },
        { name = "Forever Dungeon Journal", folder = "ForeverDungeonJournal", feature = "INT_FEAT_FDJ",
            active = Global("ForeverDungeonJournal_NS"), url = CURSE .. "forever-dungeon-journal" },
        { name = "OpenMap", folder = "OpenMap", feature = "INT_FEAT_OPENMAP",
            active = Global("OpenMapAPI"), url = "https://github.com/openmap-world/openmap" },
        { name = "Dungeon Maps Navigation", folder = "DungeonNav", feature = "INT_FEAT_DUNGEONNAV",
            active = Global("DungeonNavLocator"), url = CURSE .. "dungeon-maps-navigation" },
        { name = "TomTom", folder = "TomTom", feature = "INT_FEAT_TOMTOM",
            active = Global("TomTom"), url = CURSE .. "tomtom" },
    } },
    { header = "INT_HDR_GATHER", icon = "Interface\\Icons\\Trade_Herbalism", entries = {
        { name = "GatherMate2", folder = "GatherMate2", feature = "INT_FEAT_GATHERMATE", toggleKey = "gatherGatherMate",
            active = function() return AddonLoaded("GatherMate2") end, url = CURSE .. "gathermate2" },
        { name = "GatherMate2 Data", folder = "GatherMate2_Data", feature = "INT_FEAT_GATHERMATE_DATA",
            toggleKey = "gatherGatherMate",
            active = function()
                if AddonLoaded("GatherMate2_Data") then return true end
                -- (load on demand: installed and on is enough, Quest Tracker Pro loads it when needed)
                local A = C_AddOns
                local ok, state = pcall(function()
                    return A.GetAddOnEnableState("GatherMate2_Data", UnitName("player"))
                end)
                return AddonLoaded("GatherMate2") and ok and type(state) == "number" and state > 0
            end, url = CURSE .. "gathermate2_data" },
        { name = "Mastercraft", folder = "Mastercraft", feature = "INT_FEAT_MASTERCRAFT", toggleKey = "gatherMastercraft",
            active = function() return AddonLoaded("Mastercraft") end,
            url = CURSE .. "mastercraft" },
    } },
    { header = "INT_HDR_GEAR", icon = "Interface\\Icons\\INV_Chest_Plate06", entries = {
        { name = "Monra - Who Won That", folder = "WhoWonThat", feature = "INT_FEAT_WWT", toggleKey = "wwtIntegration",
            active = AnyGlobal("WhoWonThatAPI"), url = CURSE .. "who-won-that" },
        { name = "Monra UI", folder = "MonraUIBags", feature = "INT_FEAT_MBS",
            active = Global("MonraBagSystemAPI"), url = CURSE .. "monra-bag-system" },
        { name = "Auctionator", folder = "Auctionator", feature = "INT_FEAT_AUCTIONATOR",
            active = Global("Auctionator"), url = CURSE .. "auctionator" },
        { name = "Pawn", folder = "Pawn", feature = "INT_FEAT_PAWN",
            active = AnyGlobal("PawnGetItemData", "PawnIsItemAnUpgrade", "PawnUI"), url = CURSE .. "pawn" },
        { name = "GearQuest Forever", folder = "GearQuestForever", feature = "INT_FEAT_GEARQUEST",
            active = Global("GearQuest"), url = CURSE .. "gearquest-forever" },
    } },
    { header = "INT_HDR_UI", feature = "INT_FEAT_UI", icon = "Interface\\Icons\\INV_Misc_Gear_01", entries = {
        { name = "Plater", folder = "Plater", feature = "INT_FEAT_PLATER", toggleKey = "plater",
            active = Global("Plater"), url = CURSE .. "plater-nameplates" },
        { name = "EllesmereUI", folder = "EllesmereUI", active = Global("EllesmereUI"),
            url = CURSE .. "ellesmereui" },
        { name = "ElvUI", folder = "ElvUI", active = IndexedTable("ElvUI"),
            url = "https://tukui.org/elvui" },
        { name = "Tukui", folder = "Tukui", active = IndexedTable("Tukui"),
            url = "https://tukui.org/tukui" },
        { name = "NDui", folder = "NDui", active = IndexedTable("NDui"),
            url = CURSE .. "ndui" },
        { name = "GW2 UI", folder = "GW2_UI", active = Global("GW"),
            url = CURSE .. "gw2-ui" },
    } },
}

-- "active", "off_opt" (loaded, disabled in QTP settings), "off" (installed, turned off) or "missing".
local function Status(entry)
    local ok, detected = pcall(entry.active)
    local isPresent = (ok and detected) or AddonLoaded(entry.folder)
    if isPresent then
        if entry.toggleKey and not SettingOn(entry.toggleKey) then
            return "off_opt"
        end
        return "active"
    end
    local getInfo = (C_AddOns and C_AddOns.GetAddOnInfo) or GetAddOnInfo
    if getInfo then
        local found, name, _, _, _, reason = pcall(getInfo, entry.folder)
        if found and type(name) == "string" and reason ~= "MISSING" then
            return "off"
        end
    end
    return "missing"
end

local STATUS_TEXT = {
    active = function() return GREEN .. L.INT_ACTIVE .. "|r" end,
    off_opt = function() return YELLOW .. L.INT_OFF_OPT .. "|r" end,
    off = function() return YELLOW .. L.INT_OFF .. "|r" end,
    missing = function() return GREY .. L.INT_MISSING .. "|r" end,
}

-- The addon's own icon when installed, otherwise the group's icon.
local function IconOf(entry, fallback)
    local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    if getMeta then
        local ok, icon = pcall(getMeta, entry.folder, "IconTexture")
        if ok and type(icon) == "string" and icon ~= "" then
            return icon
        end
    end
    return fallback
end

local function LinkLabel(url)
    if url:find("curseforge", 1, true) then return "CurseForge" end
    if url:find("tukui.org", 1, true) then return "tukui.org" end
    if url:find("github.com", 1, true) then return "GitHub" end
    return "Link"
end

-- Box with the address pre-selected so Ctrl+C copies it.
local function ShowLink(name, url)
    if not (StaticPopupDialogs and StaticPopup_Show) then
        return
    end
    local function EditBoxOf(dialog)
        return dialog.editBox or (dialog.GetEditBox and dialog:GetEditBox())
    end
    StaticPopupDialogs["QTP_LINK"] = StaticPopupDialogs["QTP_LINK"] or {
        text = "%s\n\n" .. L.INT_COPY,
        button1 = _G.CLOSE or _G.OKAY or "Close",
        hasEditBox = 1, editBoxWidth = 340, timeout = 0, whileDead = 1, hideOnEscape = 1,
        OnShow = function(self)
            local box = EditBoxOf(self)
            if box then
                box:SetText(self.data or "")
                box:HighlightText()
                box:SetFocus()
            end
        end,
        EditBoxOnTextChanged = function(box)
            local data = box:GetParent().data
            if data and box:GetText() ~= data then
                box:SetText(data)
                box:HighlightText()
            end
        end,
        EditBoxOnEnterPressed = function(box)
            box:GetParent():Hide()
        end,
        EditBoxOnEscapePressed = function(box)
            box:GetParent():Hide()
        end,
    }
    local dialog = StaticPopup_Show("QTP_LINK", name, nil, url)
    local box = dialog and EditBoxOf(dialog)
    if box then
        dialog.data = url
        box:SetText(url)
        box:HighlightText()
        box:SetFocus()
    end
end

ns.ShowLink = ShowLink

-- What the gear upgrades miss: a line about each missing addon with a button to its address, for the auction tab and
-- the upgrade window. notice.Fill(width, accent, colour) lays it out and returns its height (0: nothing is missing).
local NEEDS = {
    { text = "NEED_SCORER", missing = function() return not ns.Auction.CanScore() end,
        addons = { { "Pawn", CURSE .. "pawn" }, { "GearQuest", CURSE .. "gearquest-forever" } } },
    { text = "NEED_AUCTIONATOR", missing = function() return not ns.Auction.HasPriceSource() end,
        addons = { { "Auctionator", CURSE .. "auctionator" } } },
}

function ns.AddonNotice(parent)
    local notice = CreateFrame("Frame", nil, parent)
    local font = ns.QT and ns.QT.fonts and ns.QT.fonts.text or "GameFontHighlight"
    local function line()
        local fs = notice:CreateFontString(nil, "OVERLAY", font)
        fs:SetJustifyH("CENTER")
        fs:SetWordWrap(true)
        return fs
    end
    local parts = {}
    for i, need in ipairs(NEEDS) do
        local part = { need = need, text = line(), buttons = {} }
        for j, addon in ipairs(need.addons) do
            local b = CreateFrame("Button", nil, notice)
            b.back = b:CreateTexture(nil, "BORDER")
            b.back:SetAllPoints()
            local over = b:CreateTexture(nil, "HIGHLIGHT")
            over:SetAllPoints()
            over:SetColorTexture(1, 1, 1, 0.1)
            b.label = b:CreateFontString(nil, "OVERLAY", font)
            b.label:SetPoint("CENTER")
            b.label:SetText(addon[1])
            b:SetSize(112, 24)
            b:SetScript("OnClick", function() ShowLink(addon[1], addon[2]) end)
            part.buttons[j] = b
        end
        parts[i] = part
    end
    local hint = line()

    function notice.Fill(width, accent, colour)
        local y = 0
        local function put(fs, value, alpha, gap)
            fs:ClearAllPoints()
            fs:SetPoint("TOP", notice, "TOP", 0, -y)
            fs:SetWidth(width)
            fs:SetText(value)
            fs:SetTextColor(colour[1], colour[2], colour[3], alpha)
            fs:Show()
            y = y + math.ceil(fs:GetStringHeight() or 14) + gap
        end
        for _, part in ipairs(parts) do
            local shown = part.need.missing() and true or false
            part.text:SetShown(shown)
            for _, b in ipairs(part.buttons) do b:SetShown(shown) end
            if shown then
                put(part.text, L[part.need.text], 1, 8)
                local n = #part.buttons
                local left = -(n * 112 + (n - 1) * 8) / 2
                for j, b in ipairs(part.buttons) do
                    b:ClearAllPoints()
                    b:SetPoint("TOPLEFT", notice, "TOP", left + (j - 1) * 120, -y)
                    b.back:SetColorTexture(accent[1], accent[2], accent[3], 0.3)
                end
                y = y + 24 + 14
            end
        end
        hint:SetShown(y > 0)
        if y > 0 then put(hint, L.NEED_HINT, 0.65, 0) end
        notice:SetSize(width, math.max(1, y))
        return y
    end

    return notice
end

local function MakeRow(page, entry, group, y, stripe)
    local row = CreateFrame("Frame", nil, page)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", page, "TOPLEFT", 12, -y)
    row:SetPoint("TOPRIGHT", page, "TOPRIGHT", -12, -y)
    if stripe then
        local bg = row:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(1, 1, 1, 0.04)
    end
    local icon = row:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20)
    icon:SetPoint("LEFT", 4, 0)
    icon:SetTexture(IconOf(entry, group.icon))
    local name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    name:SetPoint("LEFT", icon, "RIGHT", 8, 0)
    name:SetWidth(155)
    name:SetJustifyH("LEFT")
    name:SetWordWrap(false)
    name:SetText(entry.name)
    local link = ns.MakeButton and ns.MakeButton(row, LinkLabel(entry.url or ""), 96) or CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
    link:SetSize(96, 20)
    link:SetPoint("RIGHT", -2, 0)
    link:SetText(LinkLabel(entry.url or ""))
    link:SetScript("OnClick", function()
        ShowLink(entry.name, entry.url)
    end)
    -- (an addon with no known project page: no link)
    if not entry.url then link:Hide() end
    local status = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    status:SetPoint("RIGHT", link, "LEFT", -10, 0)
    status:SetWidth(130)
    status:SetJustifyH("RIGHT")
    local feature = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    feature:SetPoint("LEFT", name, "RIGHT", 8, 0)
    feature:SetPoint("RIGHT", status, "LEFT", -8, 0)
    feature:SetJustifyH("LEFT")
    feature:SetWordWrap(false)
    feature:SetText(L[entry.feature or group.feature] or "")
    row.Refresh = function()
        status:SetText(STATUS_TEXT[Status(entry)]())
    end
    return row
end

-- "Handled conflicts": a short summary (counts) and the button to the shared "who does what" window
-- (libs/MonraConflictCenter.lua), which lists them for Quest Tracker Pro, Monra Bag System and Who Won That.
local function ConflictCounts()
    local mcc = _G.MonraConflictCenter
    if type(mcc) == "table" and type(mcc.Collect) == "function" then
        local ok, ask, chosen, auto = pcall(mcc.Collect, mcc)
        if ok and type(ask) == "table" then return #ask, #chosen, #auto end
    end
    -- Without the shared window: our own rows only.
    local ask, chosen, auto = 0, 0, 0
    local ok, rows = pcall(function() return ns.Conflicts.Rows() end)
    for _, r in ipairs(ok and type(rows) == "table" and rows or {}) do
        if r.auto then auto = auto + 1 elseif r.choice then chosen = chosen + 1 else ask = ask + 1 end
    end
    return ask, chosen, auto
end

local function BuildConflicts(page, y)
    local header = page:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    header:SetPoint("TOPLEFT", page, "TOPLEFT", 14, -(y + 6))
    header:SetText(L.INT_HDR_CONFLICTS)
    local open = ns.MakeButton and ns.MakeButton(page, L.OPT_SHARED_BTN, 200) or CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    open:SetSize(200, 20)
    open:SetPoint("TOPRIGHT", page, "TOPRIGHT", -14, -(y + 2))
    open:SetText(L.OPT_SHARED_BTN)
    open:SetScript("OnClick", function()
        if ns.Conflicts and ns.Conflicts.Open then ns.Conflicts.Open() end
    end)
    open:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(L.INT_CONFLICTS_TIP, 1, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    open:SetScript("OnLeave", function() GameTooltip:Hide() end)
    local summary = page:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    summary:SetPoint("TOPLEFT", page, "TOPLEFT", 18, -(y + HEADER_H + 4))
    summary:SetPoint("RIGHT", open, "LEFT", -8, 0)
    summary:SetJustifyH("LEFT")
    local section = { header = header, open = open, summary = summary }
    -- Returns the height the section takes now.
    function section.Refresh()
        local ask, chosen, auto = ConflictCounts()
        section.counts = { ask = ask, chosen = chosen, auto = auto }
        if ask + chosen + auto == 0 then
            section.text = GREY .. L.INT_CONFLICTS_NONE .. "|r"
        else
            section.text = L.INT_CONFLICTS_SUMMARY:format(ask, chosen, auto)
            if ask > 0 then section.text = YELLOW .. section.text .. "|r" end
        end
        summary:SetText(section.text)
        return HEADER_H + 4 + 16 + 12
    end
    return section
end

local function BuildPage()
    -- The list grew past one screen: the page scrolls (the settings canvas does not by itself).
    local outer = CreateFrame("Frame")
    local scroll = CreateFrame("ScrollFrame", nil, outer, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 0, 0)
    scroll:SetPoint("BOTTOMRIGHT", -26, 0)
    local page = CreateFrame("Frame", nil, scroll)
    page:SetSize(660, 800)
    scroll:SetScrollChild(page)
    local title = page:CreateFontString(nil, "ARTWORK", "GameFontHighlightHuge")
    title:SetPoint("TOPLEFT", 12, -14)
    title:SetText(L.INT_TITLE)
    local intro = page:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    intro:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    intro:SetPoint("RIGHT", page, "RIGHT", -12, 0)
    intro:SetJustifyH("LEFT")
    intro:SetText(L.INT_INTRO)
    local rows = {}
    local y = 76
    for _, group in ipairs(GROUPS) do
        local header = page:CreateFontString(nil, "ARTWORK", "GameFontNormal")
        header:SetPoint("TOPLEFT", page, "TOPLEFT", 14, -(y + 6))
        header:SetText(L[group.header] or "")
        y = y + HEADER_H
        for i, entry in ipairs(group.entries) do
            rows[#rows + 1] = MakeRow(page, entry, group, y, i % 2 == 1)
            y = y + ROW_H
        end
        y = y + 6
    end
    local conflicts = BuildConflicts(page, y)
    outer:SetScript("OnShow", function()
        local w = scroll:GetWidth()
        if type(w) == "number" and w > 0 then page:SetWidth(w) end
        for _, row in ipairs(rows) do
            row.Refresh()
        end
        page:SetHeight(y + conflicts.Refresh() + 12)
    end)
    outer.conflicts = conflicts
    outer:Hide()
    return outer
end

-- Adds the Integrations page next to the settings (Panel.lua calls this, with the hub's or the game's Settings).
function ns.RegisterIntegrations(category, settings)
    settings = settings or _G.Settings
    if not (category and settings and settings.RegisterCanvasLayoutSubcategory) then
        return
    end
    local page = BuildPage()
    local _ = settings.RegisterCanvasLayoutSubcategory(category, page, L.INT_TITLE)
end

ns.Integrations = { GROUPS = GROUPS, Status = Status, STATUS_TEXT = STATUS_TEXT, IconOf = IconOf, ShowLink = ShowLink }
