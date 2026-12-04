-- Quest Tracker Pro: features another addon (Questie, EllesmereUI Quest Tracker) does too. Per character the player
-- picks who does each one, and the other side is turned off, so nothing is done twice. A new addon is one more block
-- in LIST (its settings table, how to read and write the feature).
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

local function loaded(name)
    local isLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
    return isLoaded and isLoaded(name) and true or false
end

local function questieProfile()
    local q = _G.Questie
    local ok, p = pcall(function() return q.db.profile end)
    return ok and type(p) == "table" and p or nil
end

-- EllesmereUI Quest Tracker: its quest tracker settings of the current profile.
local function euiProfile()
    local db = _G._EQT_DB
    local ok, p = pcall(function() return db.profile.questTracker end)
    return ok and type(p) == "table" and p or nil
end

local function euiStyle(p)
    return (p.useClassicStyle and "classic") or (p.useBlizzardStyle and "blizzard") or "eui"
end

-- Its own rule for "does it draw its tracker": a pick the player made, else on with the EllesmereUI style.
local function euiTracker(p)
    local eui = _G.EllesmereUI
    if not (eui and eui.IS_FOREVER == true) then return false end
    local pick = p.customTrackerPick
    if pick == nil and p.customTracker == false then pick = false end
    if pick ~= nil then return pick and true or false end
    return euiStyle(p) == "eui"
end

local function euiSetTracker(p, v)
    p.customTracker = nil
    if (v and true or false) == (euiStyle(p) == "eui") then
        p.customTrackerPick = nil
    else
        p.customTrackerPick = v and true or false
    end
end

-- NDui: the settings table of this character's profile (its own code reads the same table live).
local function nduiProfile()
    local adb = _G.NDuiADB
    local ok, p = pcall(function()
        local idx = adb.ProfileIndex[UnitName("player") .. "-" .. GetRealmName()] or 1
        local t = idx == 1 and _G.NDuiDB or _G.NDuiPDB[idx - 1]
        return t.Misc
    end)
    return ok and type(p) == "table" and p or nil
end

-- Its auto accept / turn in listens to the dialogs only while one of them is on.
local function euiSync()
    local q = _G.EllesmereUIQuestTracker
    if type(q) == "table" and type(q.SyncAutoQuests) == "function" then q.SyncAutoQuests() end
end

-- Questie's chat filter (no setting of its own): it turns quest links in chat into its own links. Taken off the
-- chat events while the player has links in chat from us, put back when they leave them to Questie.
local QUESTIE_CHAT_EVENTS = {
    "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER", "CHAT_MSG_RAID_WARNING",
    "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_INSTANCE_CHAT_LEADER",
    "CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM", "CHAT_MSG_BN", "CHAT_MSG_BN_WHISPER", "CHAT_MSG_BN_WHISPER_INFORM",
    "CHAT_MSG_CHANNEL", "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_EMOTE",
}
local questieFilterOff, questieFilterHooked = false, false

local function questieChatFilter()
    local loader = _G.QuestieLoader
    local ok, mod = pcall(function() return loader:ImportModule("ChatFilter") end)
    if ok and type(mod) == "table" and type(mod.Filter) == "function" then return mod end
    return nil
end

local function setQuestieChatFilter(off)
    local mod = questieChatFilter()
    if not mod then return end
    local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
    local remove = (ChatFrameUtil and ChatFrameUtil.RemoveMessageEventFilter) or ChatFrame_RemoveMessageEventFilter
    -- Questie registers its filter late in its start-up: take it off again right after.
    if not questieFilterHooked and type(mod.RegisterEvents) == "function" then
        questieFilterHooked = true
        hooksecurefunc(mod, "RegisterEvents", function()
            if questieFilterOff and remove then
                for _, ev in ipairs(QUESTIE_CHAT_EVENTS) do pcall(remove, ev, mod.Filter) end
            end
        end)
    end
    if off then
        if remove then
            for _, ev in ipairs(QUESTIE_CHAT_EVENTS) do pcall(remove, ev, mod.Filter) end
        end
    elseif questieFilterOff and add then
        for _, ev in ipairs(QUESTIE_CHAT_EVENTS) do pcall(add, ev, mod.Filter) end
    end
    questieFilterOff = off
end

-- addon:   the other addon's folder (loaded check); name: how the window calls it;
-- profile: its settings table (default: Questie's); feature: what our code asks Yields about (default: key);
-- ours:    our setting (db.quests) for the feature;
-- active:  does the other addon do it now;
-- get/set: the other addon's raw setting (what we turn off and give back);
-- reload:  a change of their setting needs /reload;
-- refresh: called after we changed their setting (so it takes effect without a reload);
-- enforce: their side has no setting: called with true (turn their side off) or false (give it back) instead;
-- undecided: what we do before the player picked: "yield" (leave it to them when they do it) or "both".
local LIST = {
    {
        key = "tracker", addon = "Questie", name = "Questie", label = "CF_TRACKER", ours = "enabled", reload = true, undecided = "both",
        get = function(p) return p.trackerEnabled end,
        set = function(p, v) p.trackerEnabled = v end,
    },
    {
        key = "tooltips", addon = "Questie", name = "Questie", label = "CF_TOOLTIPS", ours = "questTooltips", undecided = "yield",
        get = function(p) return p.enableTooltips end,
        set = function(p, v) p.enableTooltips = v end,
    },
    {
        key = "announce", addon = "Questie", name = "Questie", label = "CF_ANNOUNCE", ours = "announceProgress", undecided = "yield",
        -- Questie only says it with a channel picked.
        active = function(p)
            return p.questAnnounceObjectives and p.questAnnounceChannel ~= nil and p.questAnnounceChannel ~= "disabled"
        end,
        get = function(p) return p.questAnnounceObjectives end,
        set = function(p, v) p.questAnnounceObjectives = v end,
    },
    {
        key = "autoAccept", addon = "Questie", name = "Questie", label = "CF_AUTO_ACCEPT", ours = "autoAccept", undecided = "yield",
        get = function(p) return type(p.autoAccept) == "table" and p.autoAccept.enabled end,
        set = function(p, v) if type(p.autoAccept) == "table" then p.autoAccept.enabled = v end end,
    },
    {
        key = "autoTurnIn", addon = "Questie", name = "Questie", label = "CF_AUTO_TURNIN", ours = "autoTurnIn", undecided = "yield",
        get = function(p) return p.autocomplete end,
        set = function(p, v) p.autocomplete = v end,
    },
    {
        key = "givers", addon = "Questie", name = "Questie", label = "CF_GIVERS", ours = "questGivers", reload = true, undecided = "yield",
        get = function(p) return p.enableAvailable end,
        set = function(p, v) p.enableAvailable = v end,
    },
    {
        key = "partyMap", addon = "Questie", name = "Questie", label = "CF_PARTY_MAP", ours = "partyMap", undecided = "yield",
        get = function(p) return p.showPartyQuestObjectives end,
        set = function(p, v)
            p.showPartyQuestObjectives = v
            -- Questie draws (or clears) its party marks at once, as its own option does.
            local loader = _G.QuestieLoader
            local ok, mod = pcall(function() return loader:ImportModule("QuestiePartyObjectives") end)
            if ok and type(mod) == "table" and mod.Update then pcall(mod.Update, mod) end
        end,
    },
    {
        -- Questie's "Objectives" icons (world map and minimap) against our objective spawn points (ObjectiveMap.lua).
        key = "objectives", addon = "Questie", name = "Questie", label = "CF_OBJECTIVES", ours = "objectiveMap", undecided = "yield",
        get = function(p) return p.enableObjectives end,
        set = function(p, v)
            p.enableObjectives = v
            -- Questie shows (or hides) its objective icons at once, as its own option does.
            local loader = _G.QuestieLoader
            local ok, mod = pcall(function() return loader:ImportModule("QuestieQuest") end)
            if ok and type(mod) == "table" and mod.ToggleNotes then pcall(mod.ToggleNotes, mod, v and true or false) end
        end,
    },
    {
        -- Questie's nameplate icons (it never draws them in instances on Forever) against ours (QuestProgress.lua).
        key = "nameplates", addon = "Questie", name = "Questie", label = "CF_NAMEPLATES", ours = "plateIcons", undecided = "yield",
        get = function(p) return p.nameplateEnabled end,
        set = function(p, v)
            p.nameplateEnabled = v
            -- Questie hides its icons at once when switched off, as its own option does.
            if not v then
                local loader = _G.QuestieLoader
                local ok, mod = pcall(function() return loader:ImportModule("QuestieNameplate") end)
                if ok and type(mod) == "table" and mod.HideCurrentFrames then pcall(mod.HideCurrentFrames, mod) end
            end
        end,
    },
    {
        -- Questie always opens its tooltip on a clicked quest link (no setting): the link handler in QuestLinks.lua
        -- asks Yields; when the player chose us it takes the game's link slot from Questie, else leaves it alone.
        key = "linkWindow", addon = "Questie", name = "Questie", label = "CF_LINK_WINDOW", ours = "linkWindow", undecided = "yield",
        get = function() return true end,
    },
    {
        -- Quest links in chat (rewritten with level and colour) and our details in the link tooltip (QuestLinks.lua),
        -- against Questie's chat filter, which has no setting: we take it off the chat events when chosen.
        key = "chatLinks", addon = "Questie", name = "Questie", label = "CF_CHAT_LINKS", ours = "questLinks", undecided = "yield",
        get = function() return true end,
        enforce = setQuestieChatFilter,
    },
    {
        -- One switch (Misc > Auto Quest) for both accepting and turning in.
        key = "autoQuest_ndui", feature = { "autoAccept", "autoTurnIn" }, addon = "NDui", name = "NDui", profile = nduiProfile,
        label = "CF_AUTO_QUESTS", ours = { "autoAccept", "autoTurnIn" }, undecided = "yield",
        get = function(p) return p.AutoQuest end,
        set = function(p, v) p.AutoQuest = v and true or false end,
    },
    {
        key = "tracker_eui", feature = "tracker", addon = "EllesmereUIQuestTracker", name = "EllesmereUI", profile = euiProfile,
        label = "CF_TRACKER", ours = "enabled", reload = true, undecided = "both",
        get = euiTracker, set = euiSetTracker,
    },
    {
        key = "autoAccept_eui", feature = "autoAccept", addon = "EllesmereUIQuestTracker", name = "EllesmereUI", profile = euiProfile,
        label = "CF_AUTO_ACCEPT", ours = "autoAccept", undecided = "yield", refresh = euiSync,
        get = function(p) return p.autoAccept end,
        set = function(p, v) p.autoAccept = v and true or false end,
    },
    {
        key = "autoTurnIn_eui", feature = "autoTurnIn", addon = "EllesmereUIQuestTracker", name = "EllesmereUI", profile = euiProfile,
        label = "CF_AUTO_TURNIN", ours = "autoTurnIn", undecided = "yield", refresh = euiSync,
        get = function(p) return p.autoTurnIn end,
        set = function(p, v) p.autoTurnIn = v and true or false end,
    },
}
local byKey = {}
for _, e in ipairs(LIST) do byKey[e.key] = e end

-- ours / feature may be one name or a list (one switch of the other addon covering several of ours).
local function names(v)
    if type(v) == "table" then return v end
    return { v }
end

local function has(list, name)
    for _, n in ipairs(names(list)) do
        if n == name then return true end
    end
    return false
end

local function profileOf(e)
    if not loaded(e.addon) then return nil end
    return (e.profile or questieProfile)()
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
    if e.enforce then
        pcall(e.enforce, choices()[e.key] == "monra")
        return false
    end
    if not e.set then return false end -- their side has no switch: the choice is read by our code only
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
    local changed = (before and true or false) ~= (after and true or false)
    if changed and e.refresh then pcall(e.refresh) end
    return changed
end

-- Every feature, for this character. Before Questie builds its tracker, so no /reload is needed at login.
function C.Apply()
    for _, e in ipairs(LIST) do
        local p = profileOf(e)
        if p then applyOne(e, p) end
    end
end

-- Should our side of the feature stay quiet? (Called by the features themselves.)
function C.Yields(feature)
    for _, e in ipairs(LIST) do
        if has(e.feature or e.key, feature) then
            local p = profileOf(e)
            if p then
                local choice = choices()[e.key]
                if choice then
                    if choice ~= "monra" then return true end
                elseif e.undecided == "yield" and theirsActive(e, p) then
                    return true
                end
            end
        end
    end
    return false
end

-- who: "monra" or the other addon ("other"). Returns true when a /reload is needed.
function C.Choose(key, who, quiet)
    local e = byKey[key]
    local p = e and profileOf(e)
    if not p then return false end
    choices()[key] = who
    -- Ours is on only when every addon sharing this feature was left to us.
    for _, k in ipairs(names(e.ours)) do
        local ours = true
        for _, o in ipairs(LIST) do
            if has(o.ours, k) and profileOf(o) and choices()[o.key] == "other" then ours = false end
        end
        settings()[k] = ours
    end
    local changed = applyOne(e, p)
    -- Left to them while their side is off: turn it on.
    if who ~= "monra" and e.set and not theirsActive(e, p) then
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
    local reload = false
    for _, e in ipairs(LIST) do
        if has(e.ours, settingKey) and choices()[e.key] == "other" and profileOf(e) then
            if C.Choose(e.key, "monra", true) then reload = true end
        end
    end
    if ns.QT_SettingsChanged then ns.QT_SettingsChanged() end
    if reload then needReload() end
end

-- Features another loaded addon does too. undecidedOnly: only those not picked yet where both sides are on.
local function open(undecidedOnly)
    local list = {}
    for _, e in ipairs(LIST) do
        local p = profileOf(e)
        if p then
            local mine = false
            for _, k in ipairs(names(e.ours)) do mine = mine or settings()[k] end
            local both = mine and theirsActive(e, p)
            if not undecidedOnly or (choices()[e.key] == nil and both) then list[#list + 1] = e end
        end
    end
    return list
end

function C.Any()
    return #open(false) > 0
end

-- How many shared features are on in both addons and not picked yet on this character.
function C.Undecided()
    return #open(true)
end

---------------------------------------------------------------------------
-- The choice window
---------------------------------------------------------------------------

local ROW = 26
local win

local function reloadUI()
    if C_UI and C_UI.Reload then
        C_UI.Reload()
    elseif ReloadUI then
        ReloadUI()
    end
end

function needReload()
    StaticPopupDialogs.QUESTTRACKERPRO_RELOAD = StaticPopupDialogs.QUESTTRACKERPRO_RELOAD or {
        text = L.CF_RELOAD, button1 = RELOADUI or "Reload", button2 = CANCEL,
        OnAccept = reloadUI,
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
        f.apply = ns.MakeButton(f, L.CF_APPLY, 160)
        f.apply:SetPoint("BOTTOM", 0, 12)
        -- Every row to one side at once (still one choice per feature, so each can be changed back).
        f.allMonra = ns.MakeButton(f, L.CF_ALL:format(L.CF_MONRA), 135)
        f.allMonra:SetPoint("BOTTOMLEFT", 12, 12)
        f.allOther = ns.MakeButton(f, "", 135)
        f.allOther:SetPoint("BOTTOMRIGHT", -12, 12)
        local level = math.max(f:GetFrameLevel() + 5, f.Inset and (f.Inset:GetFrameLevel() + 2) or 5)
        for _, b in ipairs({ f.apply, f.allMonra, f.allOther }) do b:SetFrameLevel(level) end
        if ns.Theme and ns.Theme.RegisterDialog then
            ns.Theme.RegisterDialog(f, { close = f.CloseButton, inset = f.Inset, buttons = { f.apply, f.allMonra, f.allOther } })
        end
        win = f
    end
    local f = win
    local names, seen = {}, {}
    for _, e in ipairs(list) do
        if not seen[e.name or e.addon] then
            seen[e.name or e.addon] = true
            names[#names + 1] = e.name or e.addon
        end
    end
    f.text:SetText(L.CF_TEXT:format(table.concat(names, ", ")))
    f.allOther:SetText(L.CF_ALL:format(#names == 1 and names[1] or L.CF_OTHERS))
    f:SetSize(480, 100 + #list * ROW + 40)
    local picked, marks = {}, {}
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
        row.label:SetText(#names > 1 and (L[e.label] .. " (" .. (e.name or e.addon) .. ")") or L[e.label])
        -- The picked side: lit and green; the other: grey.
        local function paint(button, text, on)
            button:SetText((on and "|cff40ff40" or "|cff909090") .. text .. "|r")
            if on then button:LockHighlight() else button:UnlockHighlight() end
        end
        local function mark()
            paint(row.monra, L.CF_MONRA, picked[e.key] == "monra")
            paint(row.other, e.name or e.addon, picked[e.key] == "other")
        end
        -- Default: what the player has now (the other addon, unless this character already picked us).
        picked[e.key] = choices()[e.key] or "other"
        row.monra:SetScript("OnClick", function() picked[e.key] = "monra"; mark() end)
        row.other:SetScript("OnClick", function() picked[e.key] = "other"; mark() end)
        mark()
        marks[#marks + 1] = mark
        row:Show()
    end
    local function pickAll(who)
        for _, e in ipairs(list) do picked[e.key] = who end
        for _, m in ipairs(marks) do m() end
    end
    f.allMonra:SetScript("OnClick", function() pickAll("monra") end)
    f.allOther:SetScript("OnClick", function() pickAll("other") end)
    f.apply:SetScript("OnClick", function()
        for _, e in ipairs(list) do
            pcall(C.Choose, e.key, picked[e.key], true)
        end
        if ns.QT_SettingsChanged then pcall(ns.QT_SettingsChanged) end
        f:Hide()
        -- Always reload: both addons then start clean with the new split, so the click visibly does something.
        reloadUI()
    end)
    f:Show()
end

-- From the settings page: every shared feature, to change the choice.
function C.Open()
    show(open(false))
end

-- The first-time setup guide is open (or about to open): do not stack a second window on it.
local function setupBusy()
    local db = ns.InitDB()
    local guide = _G.QuestTrackerProSetup
    return (guide and guide:IsShown()) or (db and db.setupDone == false) or false
end

local warned = false

-- Ask about every shared feature not picked yet. Waits for the setup guide and for combat to end.
function C.AskUndecided()
    if not (loaded("Questie") or loaded("EllesmereUIQuestTracker")) then return end
    if loaded("Questie") and not questieProfile() then
        -- Questie is here but its settings cannot be read: say so once, so the player is not left with doubles unexplained.
        if not warned and not setupBusy() then
            warned = true
            ns.say(L.CF_NO_PROFILE)
        end
        return
    end
    if setupBusy() or InCombatLockdown() then
        C_Timer.After(3, C.AskUndecided)
        return
    end
    show(open(true))
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        -- Questie (an optional dependency) is loaded and initialised before us.
        if arg1 == ns.ADDON then C.Apply() end
    elseif event == "PLAYER_ENTERING_WORLD" then
        -- Another addon's settings (EllesmereUI profile) may be ready only now, or swapped with a profile change.
        C.Apply()
    elseif event == "PLAYER_LOGIN" then
        C.Apply()
        -- Ask once the loading screen and the login spam are over.
        C_Timer.After(6, C.AskUndecided)
    end
end)
