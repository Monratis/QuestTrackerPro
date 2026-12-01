-- Quest Tracker Pro: the setup guide. A new player gets a small window that walks through the main choices one step
-- at a time (Back / Next): the tracker, quest items, automation, party and chat, the look and the addons it works
-- with. It changes the same saved settings as the settings page and the same way (ns.QT_SettingChanged), so the two
-- never disagree, and every change shows at once on the real tracker. Again any time: /qtp setup, or the button in
-- the settings.
local _, ns = ...
local L = ns.L

local FRAME_NAME = "QuestTrackerProSetup"
local W = 460
local PAD = 22
local TITLE_H = 28  -- the template's title bar
local COUNT_Y = -(TITLE_H + 10) -- the "Step 2 of 8" line
local DOTS_Y = -(TITLE_H + 36)  -- the step bar
local TOP = TITLE_H + 60        -- where a step's page starts
local FOOT = 52     -- room for the buttons at the bottom
local ROW = 26      -- height of one switch
local LOGIN_DELAY = 4
local GOLD_R, GOLD_G, GOLD_B = 1, 0.82, 0
local MUTED_R, MUTED_G, MUTED_B = 0.62, 0.64, 0.7
local ACCENT_R, ACCENT_G, ACCENT_B = 1, 0.78, 0.28

local win, step
local escAdded = false
local leaving = false -- logging out or reloading: the guide hides with the UI, which is not closing it

local function settings()
    return ns.InitDB().quests
end

local function Text(parent, template, r, g, b)
    local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlight")
    if r then fs:SetTextColor(r, g, b) end
    return fs
end

-- A text across the page, wrapped; moves the page's cursor below it.
local function Para(p, text, template, r, g, b, gap)
    local fs = Text(p, template, r, g, b)
    fs:SetPoint("TOPLEFT", PAD, p.y)
    fs:SetWidth(W - 2 * PAD)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(true)
    fs:SetText(text)
    p.y = p.y - math.ceil(fs:GetStringHeight() or 12) - (gap or 10)
    return fs
end

local function Heading(p, text)
    p.y = p.y - 4
    Para(p, text, "GameFontNormal", GOLD_R, GOLD_G, GOLD_B, 6)
end

local function Bullet(p, text)
    local dot = Text(p, "GameFontNormal", GOLD_R, GOLD_G, GOLD_B)
    dot:SetPoint("TOPLEFT", PAD + 2, p.y)
    dot:SetText("\226\128\162")
    local fs = Text(p, "GameFontHighlight")
    fs:SetPoint("TOPLEFT", PAD + 16, p.y)
    fs:SetWidth(W - 2 * PAD - 16)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(true)
    fs:SetText(text)
    p.y = p.y - math.ceil(fs:GetStringHeight() or 12) - 10
end

-- Every control of a page repaints from the saved settings (after any change: one can enable another).
local function Refresh(p)
    for _, paint in ipairs(p.paints) do paint() end
end

local function currentAccent()
    if ns.Theme and ns.Theme.Resolve then
        local t = ns.Theme.Resolve()
        if t and t.accent then return t.accent[1], t.accent[2], t.accent[3] end
    end
    return ACCENT_R, ACCENT_G, ACCENT_B
end

-- A flat button with the accent fill while chosen.
local function Tile(parent, w, h, text)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    b.fill = b:CreateTexture(nil, "BACKGROUND")
    b.fill:SetAllPoints()
    local hover = b:CreateTexture(nil, "HIGHLIGHT")
    hover:SetAllPoints()
    hover:SetColorTexture(1, 1, 1, 0.08)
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
        self:EnableMouse(enabled ~= false)
    end
    return b
end

-- A switch for a true / false setting of the tracker. usable: nil, or a function that says whether it can be used
-- (an option for an addon that is not loaded is greyed out).
local function Check(p, key, label, usable)
    local cb = ns.MakeCheck(p, PAD - 4, p.y, label, function(self)
        if ns.QT_SettingChanged then
            ns.QT_SettingChanged(key, self:GetChecked() and true or false)
        else
            settings()[key] = self:GetChecked() and true or false
        end
        Refresh(p)
    end)
    cb.label:ClearAllPoints()
    cb.label:SetPoint("TOPLEFT", cb, "TOPRIGHT", 2, -5)
    cb.label:SetWidth(W - 2 * PAD - 30)
    cb.label:SetJustifyH("LEFT")
    cb.label:SetWordWrap(true)
    p.paints[#p.paints + 1] = function()
        local on = not usable or usable()
        cb:SetChecked(settings()[key] and true or false)
        cb:SetEnabled(on)
        cb.label:SetAlpha(on and 1 or 0.45)
    end
    p.y = p.y - math.max(ROW, math.ceil(cb.label:GetStringHeight() or 12) + 10)
end

local function AddonLoaded(name)
    local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
    if not loaded then return false end
    local ok, yes = pcall(loaded, name)
    return ok and yes and true or false
end

-- "active", "disabled" (installed, not loaded) or "missing".
local function AddonState(name)
    if AddonLoaded(name) then return "active" end
    local info = (C_AddOns and C_AddOns.GetAddOnInfo) or GetAddOnInfo
    if info then
        local ok, found, _, _, _, reason = pcall(info, name)
        if ok and found and reason ~= "MISSING" then return "disabled" end
    end
    return "missing"
end

---------------------------------------------------------------------------
-- The pages
---------------------------------------------------------------------------
local Pages = {}

function Pages.welcome(p)
    Bullet(p, L.SU_WELCOME_1)
    Bullet(p, L.SU_WELCOME_2)
    Bullet(p, L.SU_WELCOME_3)
    p.y = p.y - 4
    Para(p, L.SU_WELCOME_NOTE, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
end

function Pages.tracker(p)
    Check(p, "enabled", L.QT_ENABLE)
    Check(p, "locked", L.QT_LOCK)
    Check(p, "turnInAdvice", L.QT_TURNIN_OPT)
    Check(p, "mapAreas", L.QT_MAP_AREAS)
    Check(p, "questGivers", L.QT_GIVERS)
    Check(p, "questGiversMinimap", L.QT_GIVERS_MINIMAP, function() return settings().questGivers end)
end

function Pages.items(p)
    Check(p, "itemButton", L.QT_ITEM_BIG)
    Check(p, "itemAlert", L.QT_ITEM_ALERT)
    Check(p, "lootToast", L.QT_LOOT_TOAST)
    Check(p, "hideBlizzMsgs", L.QT_HIDE_BLIZZ, function() return settings().lootToast end)
    Check(p, "dropRates", L.QT_DROP_RATES)
    Check(p, "hintsEverywhere", L.QT_HINTS)
end

function Pages.auto(p)
    Check(p, "autoAccept", L.QT_AUTO_ACCEPT)
    Check(p, "autoTurnIn", L.QT_AUTO_TURNIN)
    Check(p, "autoShareDungeon", L.QT_AUTO_SHARE_DUNGEON)
    Check(p, "reminders", L.QT_REMINDERS)
end

function Pages.group(p)
    Check(p, "partyProgress", L.QT_PARTY_OPT)
    Check(p, "announceProgress", L.QT_ANNOUNCE_OPT)
    Check(p, "questLinks", L.QT_LINKS_OPT)
    Check(p, "questTooltips", L.QT_TOOLTIPS_OPT)
    Check(p, "plater", L.QT_PLATER_OPT, function() return AddonLoaded("Plater") end)
    Check(p, "wwtIntegration", L.QT_WWT_OPT, function() return type(_G.WhoWonThatAPI) == "table" end)
end

-- The look: a tile per theme (the ones of UI addons that are not loaded greyed out) and the text size.
function Pages.look(p)
    local T = ns.Theme
    if T and T.LIST then
        local COLS, BH, GAP = 3, 26, 4
        local box = CreateFrame("Frame", nil, p)
        box:SetPoint("TOPLEFT", PAD, p.y)
        box:SetPoint("TOPRIGHT", -PAD, p.y)
        local rows = math.ceil(#T.LIST / COLS)
        box:SetHeight(rows * (BH + GAP) + GAP)
        local bg = box:CreateTexture(nil, "BACKGROUND", nil, -1)
        bg:SetAllPoints()
        bg:SetColorTexture(0, 0, 0, 0.35)
        local BW = math.floor((W - 2 * PAD - (COLS + 1) * GAP) / COLS)
        for i, entry in ipairs(T.LIST) do
            local col, row = (i - 1) % COLS, math.floor((i - 1) / COLS)
            local label = (T.CardLabel and T.CardLabel(entry.id)) or T.ThemeLabel(entry.id)
            local t = Tile(box, BW, BH, label)
            t:SetPoint("TOPLEFT", GAP + col * (BW + GAP), -GAP - row * (BH + GAP))
            t:SetScript("OnClick", function()
                if T.IsThemeAvailable and not T.IsThemeAvailable(entry.id) then return end
                settings().theme = entry.id
                T.NotifyChange() -- the tracker and the dialogs restyle
                Refresh(p)
            end)
            t:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(T.ThemeLabel(entry.id), 1, 1, 1)
                if not T.IsThemeAvailable(entry.id) then
                    GameTooltip:AddLine(L.THEME_UNAVAILABLE, MUTED_R, MUTED_G, MUTED_B, true)
                end
                GameTooltip:Show()
            end)
            t:SetScript("OnLeave", ns.HideTooltip)
            p.paints[#p.paints + 1] = function()
                t:Paint((settings().theme or "auto") == entry.id, T.IsThemeAvailable(entry.id))
            end
        end
        p.y = p.y - box:GetHeight() - 12
    end

    local size = Text(p, "GameFontHighlight")
    size:SetPoint("TOPLEFT", PAD, p.y - 4)
    local smaller = ns.MakeButton(p, "-", 28)
    smaller:SetPoint("LEFT", size, "RIGHT", 10, 0)
    local bigger = ns.MakeButton(p, "+", 28)
    bigger:SetPoint("LEFT", smaller, "RIGHT", 4, 0)
    local function Resize(delta)
        if ns.QT_ChangeFontSize then ns.QT_ChangeFontSize(delta) end
        Refresh(p)
    end
    smaller:SetScript("OnClick", function() Resize(-1) end)
    bigger:SetScript("OnClick", function() Resize(1) end)
    p.paints[#p.paints + 1] = function()
        size:SetText(L.QT_FONT_SIZE:format(settings().fontSize or 13))
    end
    p.y = p.y - 34
    Para(p, L.SU_LOOK_MORE, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
end

-- Addons: what was found that Quest Tracker Pro uses, and the recommended ones that are missing.
local ADDONS = {
    { folder = "Questie", name = "Questie", text = "SU_ADDON_QUESTIE" },
    { folder = "TomTom", name = "TomTom", text = "SU_ADDON_TOMTOM", recommend = true },
    { folder = "Pawn", name = "Pawn", text = "SU_ADDON_PAWN", recommend = true },
    { folder = "GearQuestForever", name = "GearQuest Forever", text = "SU_ADDON_GEARQUEST" },
    { folder = "ForeverDungeonJournal", name = "Forever Dungeon Journal", text = "SU_ADDON_FDJ" },
    { folder = "WhoWonThat", name = "Who Won That", text = "SU_ADDON_WWT", recommend = true },
    { folder = "Plater", name = "Plater", text = "SU_ADDON_PLATER" },
}

local function AddonRow(p, a, state)
    local row = CreateFrame("Frame", nil, p)
    row:SetPoint("TOPLEFT", PAD, p.y)
    row:SetPoint("TOPRIGHT", -PAD, p.y)
    row:SetHeight(ROW - 4)
    local name = Text(row, "GameFontHighlight")
    name:SetPoint("LEFT", 4, 0)
    name:SetWidth(150)
    name:SetJustifyH("LEFT")
    name:SetWordWrap(false)
    name:SetText(a.name)
    local right = Text(row, "GameFontHighlightSmall")
    right:SetPoint("RIGHT")
    right:SetJustifyH("RIGHT")
    right:SetText(state == "active" and L.SU_ACTIVE or state == "disabled" and L.SU_DISABLED or "")
    local feature = Text(row, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    feature:SetPoint("LEFT", name, "RIGHT", 6, 0)
    feature:SetPoint("RIGHT", right, "LEFT", -8, 0)
    feature:SetJustifyH("LEFT")
    feature:SetWordWrap(false)
    feature:SetText(L[a.text])
    p.y = p.y - ROW + 2
end

function Pages.addons(p)
    local found, missing = {}, {}
    for _, a in ipairs(ADDONS) do
        local state = AddonState(a.folder)
        if state ~= "missing" then found[#found + 1] = { a, state } end
        if a.recommend and state ~= "active" then missing[#missing + 1] = a end
    end
    Heading(p, L.SU_ADDONS_FOUND)
    if #found == 0 then
        Para(p, L.SU_ADDONS_NONE, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    end
    for _, f in ipairs(found) do AddonRow(p, f[1], f[2]) end
    -- With Questie: who does the features both addons have.
    if ns.Conflicts and ns.Conflicts.Any and ns.Conflicts.Any() then
        p.y = p.y - 4
        local shared = ns.MakeButton(p, L.CF_OPEN, W - 2 * PAD)
        shared:SetPoint("TOPLEFT", PAD, p.y)
        shared:SetScript("OnClick", function() ns.Conflicts.Open() end)
        p.y = p.y - 30
    end
    if #missing > 0 then
        Heading(p, L.SU_ADDONS_RECOMMEND)
        for _, a in ipairs(missing) do AddonRow(p, a, "missing") end
    end
end

function Pages.done(p)
    Bullet(p, L.SU_TIP_SLASH)
    Bullet(p, L.SU_TIP_MINIMAP)
    Bullet(p, L.SU_TIP_CLEAN)
    Bullet(p, L.SU_TIP_AGAIN)
end

-- the steps: page, title, the line under it
local STEPS = {
    { "welcome", "SU_WELCOME_TITLE", "SU_WELCOME_INTRO" },
    { "tracker", "SU_TRACKER_TITLE", "SU_TRACKER_INTRO" },
    { "items", "SU_ITEMS_TITLE", "SU_ITEMS_INTRO" },
    { "auto", "SU_AUTO_TITLE", "SU_AUTO_INTRO" },
    { "group", "SU_GROUP_TITLE", "SU_GROUP_INTRO" },
    { "look", "SU_LOOK_TITLE", "SU_LOOK_INTRO" },
    { "addons", "SU_ADDONS_TITLE", "SU_ADDONS_INTRO" },
    { "done", "SU_DONE_TITLE", "SU_DONE_INTRO" },
}

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------
-- The step bar: a numbered square per step on a thin line; the ones done and the one you are on in the accent.
local function MakeDots(f)
    local SIZE, span = 20, 280
    local first = -span / 2
    local spacing = span / (#STEPS - 1)
    local line = f:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(ACCENT_R, ACCENT_G, ACCENT_B, 0.35)
    line:SetHeight(1)
    line:SetPoint("LEFT", f, "TOP", first, DOTS_Y)
    line:SetPoint("RIGHT", f, "TOP", first + span, DOTS_Y)
    f.dotLine = line
    f.dots = {}
    for i, s in ipairs(STEPS) do
        local d = Tile(f, SIZE, SIZE, tostring(i))
        d.label:SetJustifyH("CENTER")
        local bg = d:CreateTexture(nil, "BACKGROUND", nil, -1)
        bg:SetAllPoints()
        bg:SetColorTexture(0.05, 0.05, 0.06, 1) -- covers the line under it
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
    Para(p, L[s[2]], "GameFontNormalLarge", GOLD_R, GOLD_G, GOLD_B, 6)
    Para(p, L[s[3]], "GameFontHighlight", MUTED_R, MUTED_G, MUTED_B, 14)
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
    f:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
    f:Hide()

    local title = Text(f, "GameFontHighlight")
    title:SetPoint("TOP", 8, -5)
    title:SetText(L.TITLE .. " - " .. L.SU_TITLE)
    local logo = f:CreateTexture(nil, "ARTWORK")
    logo:SetSize(16, 16)
    logo:SetPoint("RIGHT", title, "LEFT", -6, 0)
    logo:SetTexture("Interface\\AddOns\\QuestTrackerPro\\Logo.tga")

    f.count = Text(f, "GameFontHighlightSmall", MUTED_R, MUTED_G, MUTED_B)
    f.count:SetPoint("TOP", 0, COUNT_Y)
    MakeDots(f)

    f.pages = {}
    local tallest = 0
    for i, s in ipairs(STEPS) do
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
        if step < #STEPS then f:Go(step + 1) else f:Hide() end
    end)
    f.skip = ns.MakeButton(f, L.SU_SKIP, 90)
    f.skip:SetPoint("RIGHT", f.next, "LEFT", -8, 0)
    f.skip:SetScript("OnClick", function() f:Hide() end)

    function f:Go(i)
        step = math.max(1, math.min(#STEPS, i))
        for n, p in ipairs(self.pages) do
            p:SetShown(n == step)
            if n == step then Refresh(p) end
        end
        for n, d in ipairs(self.dots) do
            d:Paint(n <= step)
            d.fill:SetAlpha(n == step and 1 or 0.45)
        end
        if self.dotLine then
            local ar, ag, ab = currentAccent()
            self.dotLine:SetColorTexture(ar, ag, ab, 0.35)
        end
        self.count:SetText(L.SU_STEP:format(step, #STEPS))
        self.back:SetShown(step > 1)
        self.skip:SetShown(step < #STEPS)
        self.next:SetText(step < #STEPS and L.SU_NEXT or L.SU_FINISH)
    end

    -- Closed in any way (Finish, Skip, X, Escape): done, it will not open by itself again. Not when the UI goes
    -- away (logout, /reload).
    f:HookScript("OnHide", function()
        if leaving then return end
        ns.InitDB().setupDone = true
        step = nil -- opened again later: from the first step
    end)

    if ns.Theme and ns.Theme.RegisterDialog then
        ns.Theme.RegisterDialog(f, { close = f.CloseButton, inset = f.Inset,
            buttons = { f.back, f.next, f.skip } })
    end
    if ns.Theme and ns.Theme.OnChange then
        ns.Theme.OnChange(function()
            if win and win:IsShown() and step then
                win:Go(step)
            end
        end)
    end
    return f
end

local function Show()
    if not ns.InitDB() then return end
    -- opened from the game's settings: they close, or they would cover the guide
    local panel = _G.SettingsPanel
    if panel and panel:IsShown() and HideUIPanel then pcall(HideUIPanel, panel) end
    local options = _G.QuestTrackerProOptionsFrame
    if options and options:IsShown() then options:Hide() end
    if not win then
        win = Build()
        if type(UISpecialFrames) == "table" and not escAdded then
            table.insert(UISpecialFrames, FRAME_NAME) -- Esc closes it
            escAdded = true
        end
    end
    win:Go(step or 1)
    win:Show()
    win:Raise()
end

-- First use: a moment after login, so it does not open in the middle of the loading screen or the login chat;
-- during combat it waits. Marked as done only once it was really shown and closed.
local function ShowSetupSoon()
    if not (C_Timer and C_Timer.After) then
        Show()
        return
    end
    C_Timer.After(LOGIN_DELAY, function()
        if ns.InitDB().setupDone or (win and win:IsShown()) then return end
        if InCombatLockdown and InCombatLockdown() then
            ShowSetupSoon()
            return
        end
        Show()
    end)
end

local watcher = CreateFrame("Frame")
watcher:RegisterEvent("PLAYER_LOGOUT") -- also fires on /reload
watcher:SetScript("OnEvent", function()
    leaving = true
end)

-- ===== shared with the other files =====
ns.ShowSetup, ns.ShowSetupSoon = Show, ShowSetupSoon
