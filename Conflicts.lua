-- Quest Tracker Pro: features another addon (Questie) does too. Per character the player picks who does each one,
-- and the other side is turned off, so nothing is done twice.
--
-- Our side is our own setting (per character). Their side is a setting in Questie's profile, which is shared by
-- all characters by default: so on every login we set it for this character's choice. When we turn a Questie
-- setting off we keep its old value in Questie's profile (QuestTrackerProOff), and give it back on a character
-- that leaves the feature to Questie (or after the player picks Questie again).
local _, ns = ...
local L = ns.L

local C = {}
ns.Conflicts = C

local needReload -- defined with the window below
local MARKS = "QuestTrackerProOff" -- key in Questie's profile: { [feature key] = Questie's value before we changed it }
local OLD_MARKS = { "BetterQuestTrackerOff", "MonraUtilitiesOff" }

local function loaded(name)
    local isLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
    return isLoaded and isLoaded(name) and true or false
end

local function questieProfile()
    local q = _G.Questie
    local ok, p = pcall(function() return q.db.profile end)
    return ok and type(p) == "table" and p or nil
end

-- ours:    our setting (db.quests) for the feature;
-- active:  does the other addon do it now;
-- get/set: the other addon's raw setting (what we turn off and give back);
-- reload:  a change of their setting needs /reload;
-- undecided: what we do before the player picked: "yield" (leave it to them when they do it) or "both".
local LIST = {
    {
        key = "tracker", addon = "Questie", label = "CF_TRACKER", ours = "enabled", reload = true, undecided = "both",
        get = function(p) return p.trackerEnabled end,
        set = function(p, v) p.trackerEnabled = v end,
    },
    {
        key = "tooltips", addon = "Questie", label = "CF_TOOLTIPS", ours = "questTooltips", undecided = "yield",
        get = function(p) return p.enableTooltips end,
        set = function(p, v) p.enableTooltips = v end,
    },
    {
        key = "announce", addon = "Questie", label = "CF_ANNOUNCE", ours = "announceProgress", undecided = "yield",
        -- Questie only says it with a channel picked.
        active = function(p)
            return p.questAnnounceObjectives and p.questAnnounceChannel ~= nil and p.questAnnounceChannel ~= "disabled"
        end,
        get = function(p) return p.questAnnounceObjectives end,
        set = function(p, v) p.questAnnounceObjectives = v end,
    },
    {
        key = "autoAccept", addon = "Questie", label = "CF_AUTO_ACCEPT", ours = "autoAccept", undecided = "yield",
        get = function(p) return type(p.autoAccept) == "table" and p.autoAccept.enabled end,
        set = function(p, v) if type(p.autoAccept) == "table" then p.autoAccept.enabled = v end end,
    },
    {
        key = "autoTurnIn", addon = "Questie", label = "CF_AUTO_TURNIN", ours = "autoTurnIn", undecided = "yield",
        get = function(p) return p.autocomplete end,
        set = function(p, v) p.autocomplete = v end,
    },
    {
        key = "givers", addon = "Questie", label = "CF_GIVERS", ours = "questGivers", reload = true, undecided = "yield",
        get = function(p) return p.enableAvailable end,
        set = function(p, v) p.enableAvailable = v end,
    },
    {
        key = "partyMap", addon = "Questie", label = "CF_PARTY_MAP", ours = "partyMap", undecided = "yield",
        get = function(p) return p.showPartyQuestObjectives end,
        set = function(p, v)
            p.showPartyQuestObjectives = v
            -- Questie draws (or clears) its party marks at once, as its own option does.
            local loader = _G.QuestieLoader
            local ok, mod = pcall(function() return loader:ImportModule("QuestiePartyObjectives") end)
            if ok and type(mod) == "table" and mod.Update then pcall(mod.Update, mod) end
        end,
    },
}
local byKey = {}
for _, e in ipairs(LIST) do byKey[e.key] = e end

local function profileOf(e)
    if not loaded(e.addon) then return nil end
    return questieProfile()
end

local function theirsActive(e, p)
    local ok, on = pcall(e.active or e.get, p)
    return ok and on and true or false
end

local function choices()
    local db = ns.InitDB()
    db.conflicts = db.conflicts or {}
    return db.conflicts
end

local function settings()
    return ns.InitDB().quests
end

-- Their setting for this character's choice. Returns true when it changed.
local function applyOne(e, p)
    if p[MARKS] == nil then
        for _, oldKey in ipairs(OLD_MARKS) do
            if type(p[oldKey]) == "table" then
                p[MARKS] = p[oldKey]
                p[oldKey] = nil
                break
            end
        end
    end
    local marks = type(p[MARKS]) == "table" and p[MARKS] or {}
    local ok, before = pcall(e.get, p)
    if not ok then return false end
    if choices()[e.key] == "monra" then
        if before then
            if marks[e.key] == nil then marks[e.key] = before end
            pcall(e.set, p, false)
        end
    elseif marks[e.key] ~= nil then
        pcall(e.set, p, marks[e.key])
        marks[e.key] = nil
    end
    p[MARKS] = next(marks) and marks or nil
    local _, after = pcall(e.get, p)
    return (before and true or false) ~= (after and true or false)
end

-- Every feature, for this character. Before Questie builds its tracker, so no /reload is needed at login.
function C.Apply()
    for _, e in ipairs(LIST) do
        local p = profileOf(e)
        if p then applyOne(e, p) end
    end
end

-- Should our side of the feature stay quiet? (Called by the features themselves.)
function C.Yields(key)
    local e = byKey[key]
    local p = e and profileOf(e)
    if not p then return false end
    local choice = choices()[key]
    if choice then return choice ~= "monra" end
    return e.undecided == "yield" and theirsActive(e, p)
end

-- who: "monra" or the other addon ("other"). Returns true when a /reload is needed.
function C.Choose(key, who, quiet)
    local e = byKey[key]
    local p = e and profileOf(e)
    if not p then return false end
    choices()[key] = who
    settings()[e.ours] = who == "monra"
    local changed = applyOne(e, p)
    -- Left to them while their side is off: turn it on.
    if who ~= "monra" and not theirsActive(e, p) then
        local ok, before = pcall(e.get, p)
        if ok and not before then
            pcall(e.set, p, true)
            changed = true
        end
    end
    if not quiet and ns.QT_SettingsChanged then ns.QT_SettingsChanged() end
    return changed and e.reload or false
end

-- Our checkbox was ticked: the player wants our side, so it is ours now.
function C.OurSettingOn(settingKey)
    for _, e in ipairs(LIST) do
        if e.ours == settingKey and choices()[e.key] == "other" and profileOf(e) then
            if C.Choose(e.key, "monra") then needReload() end
            return
        end
    end
end

-- Features another loaded addon does too. undecidedOnly: only those not picked yet where both sides are on.
local function open(undecidedOnly)
    local list = {}
    for _, e in ipairs(LIST) do
        local p = profileOf(e)
        if p then
            local both = settings()[e.ours] and theirsActive(e, p)
            if not undecidedOnly or (choices()[e.key] == nil and both) then list[#list + 1] = e end
        end
    end
    return list
end

function C.Any()
    return #open(false) > 0
end

---------------------------------------------------------------------------
-- The choice window
---------------------------------------------------------------------------

local ROW = 26
local win

function needReload()
    StaticPopupDialogs.QUESTTRACKERPRO_RELOAD = StaticPopupDialogs.QUESTTRACKERPRO_RELOAD or {
        text = L.CF_RELOAD, button1 = RELOADUI or "Reload", button2 = CANCEL,
        OnAccept = function() ReloadUI() end,
        timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
    StaticPopup_Show("QUESTTRACKERPRO_RELOAD")
end

local function pickButton(parent, text)
    local b = ns.MakeButton(parent, text, 90)
    b:SetHeight(20)
    return b
end

local function show(list)
    if #list == 0 then return end
    if not win then
        local f = CreateFrame("Frame", "QuestTrackerProConflicts", UIParent, "BasicFrameTemplateWithInset")
        f:SetPoint("CENTER", 0, 80)
        f:SetFrameStrata("DIALOG")
        f:SetMovable(true)
        f:EnableMouse(true)
        f:SetClampedToScreen(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        tinsert(UISpecialFrames, "QuestTrackerProConflicts")
        f.title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        f.title:SetPoint("TOP", 0, -5)
        f.title:SetText(L.TITLE)
        f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        f.text:SetPoint("TOPLEFT", 16, -34)
        f.text:SetPoint("RIGHT", -16, 0)
        f.text:SetJustifyH("LEFT")
        f.rows = {}
        f.apply = ns.MakeButton(f, L.CF_APPLY, 120)
        f.apply:SetPoint("BOTTOM", 0, 12)
        if ns.Theme and ns.Theme.RegisterDialog then
            ns.Theme.RegisterDialog(f, { close = f.CloseButton, inset = f.Inset })
        end
        win = f
    end
    local f = win
    f.text:SetText(L.CF_TEXT:format(list[1].addon))
    f:SetSize(480, 100 + #list * ROW + 40)
    local picked = {}
    for _, row in ipairs(f.rows) do row:Hide() end
    for i, e in ipairs(list) do
        local row = f.rows[i]
        if not row then
            row = CreateFrame("Frame", nil, f)
            row:SetSize(448, ROW)
            row.label = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            row.label:SetPoint("LEFT", 0, 0)
            row.monra = pickButton(row, L.CF_MONRA)
            row.other = pickButton(row, "")
            row.other:SetPoint("RIGHT", 0, 0)
            row.monra:SetPoint("RIGHT", row.other, "LEFT", -4, 0)
            f.rows[i] = row
        end
        row:SetPoint("TOPLEFT", 16, -84 - (i - 1) * ROW)
        row.label:SetText(L[e.label])
        -- The picked side: lit and green; the other: grey.
        local function paint(button, text, on)
            button:SetText((on and "|cff40ff40" or "|cff909090") .. text .. "|r")
            if on then button:LockHighlight() else button:UnlockHighlight() end
        end
        local function mark()
            paint(row.monra, L.CF_MONRA, picked[e.key] == "monra")
            paint(row.other, e.addon, picked[e.key] == "other")
        end
        -- Default: what the player has now (the other addon, unless this character already picked us).
        picked[e.key] = choices()[e.key] or "other"
        row.monra:SetScript("OnClick", function() picked[e.key] = "monra"; mark() end)
        row.other:SetScript("OnClick", function() picked[e.key] = "other"; mark() end)
        mark()
        row:Show()
    end
    f.apply:SetScript("OnClick", function()
        local reload = false
        for _, e in ipairs(list) do
            if C.Choose(e.key, picked[e.key], true) then reload = true end
        end
        if ns.QT_SettingsChanged then ns.QT_SettingsChanged() end
        f:Hide()
        if reload then needReload() end
    end)
    f:Show()
end

-- From the settings page: every shared feature, to change the choice.
function C.Open()
    show(open(false))
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        -- Questie (an optional dependency) is loaded and initialised before us.
        if arg1 == ns.ADDON then C.Apply() end
    elseif event == "PLAYER_LOGIN" then
        C.Apply()
        -- Ask once the loading screen and the login spam are over.
        C_Timer.After(6, function()
            if not InCombatLockdown() then show(open(true)) end
        end)
    end
end)
