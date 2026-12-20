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

local needReload -- defined with the shared window below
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

-- EllesmereUI's framework settings: EllesmereUIQoL reads autoSellJunk / autoRepair from them at every vendor visit.
local function euiDB()
    local db = _G.EllesmereUIDB
    return type(db) == "table" and db or nil
end

-- Mastercraft: its account-wide settings (autoJunk / autoRepair, read at every vendor visit).
local function mastercraftProfile()
    local ok, p = pcall(function() return _G.MastercraftDB.settings end)
    return ok and type(p) == "table" and p or nil
end

-- GatherMate2: its addon object (AceAddon), or nil.
local function gatherMate()
    local stub = rawget(_G, "LibStub")
    if not stub then return nil end
    local ok, gm = pcall(function() return stub("AceAddon-3.0"):GetAddon("GatherMate2", true) end)
    return ok and type(gm) == "table" and gm or nil
end

-- Its profile (AceDB; showMinimap / showWorldMap).
local function gatherMateProfile()
    local gm = gatherMate()
    local ok, p = pcall(function() return gm.db.profile end)
    return ok and type(p) == "table" and p or nil
end

-- GatherMate2 draws again at once, as its own options do.
local function gatherMateRefresh()
    local gm = gatherMate()
    if gm then pcall(gm.SendMessage, gm, "GatherMate2ConfigChanged") end
end

-- ElvUI: the general settings of its current profile (vendorGrays, autoRepair "NONE" / "PLAYER" / "GUILD").
local function elvGeneral()
    local ok, p = pcall(function() return _G.ElvUI[1].db.general end)
    return ok and type(p) == "table" and p or nil
end

-- Leatrix Plus: its saved options ("On" / "Off"), read only: it works from its own copy and writes that back at
-- logout, so a change from here would not hold. Picking us asks the player to switch it off there (manual).
local function leatrixDB()
    local db = _G.LeaPlusDB
    return type(db) == "table" and db or nil
end

local function leaGet(key)
    return function(p) return p[key] == "On" end
end

-- PathLab: its account-wide options (nil until it has saved one).
local function pathlabOptions()
    if not loaded("Pathlab") then return nil end
    if type(_G.PathlabOptions) ~= "table" then _G.PathlabOptions = {} end
    return _G.PathlabOptions
end

-- AutoTurnIn: one switch per character for accepting and turning in.
local function autoTurnInDB()
    local db = _G.AutoTurnInCharacterDB
    return type(db) == "table" and db or nil
end

-- What's Training?: its account-wide settings (announce: new spells in the chat at each level up).
local function whatsTrainingDB()
    local db = _G.WhatsTrainingDB
    return type(db) == "table" and db or nil
end

local function gnomeLevelUpDB()
    local db = _G.GnomeLevelUpDB
    return type(db) == "table" and db or nil
end

-- Pawn: its account-wide options (upgrade advice on item tooltips).
local function pawnOptions()
    local p = _G.PawnCommon
    return type(p) == "table" and p or nil
end

-- Auctionator: the settings table its own Config.Set writes to (the character's while it keeps one).
local function auctionatorConfig()
    local p = _G.AUCTIONATOR_CHARACTER_CONFIG or _G.AUCTIONATOR_CONFIG
    return type(p) == "table" and p or nil
end

-- An addon without a setting of its own for the feature (a whole other quest tracker): the profile is an empty
-- table, so the entry counts while the addon is loaded.
local function present()
    return {}
end

-- The player picked us over a whole addon: it is turned off for this character from the next /reload on (the
-- window offers the reload). The choice is forgotten, so turning it on again in the AddOns list asks again; until
-- the reload the row stays shown as ours (C.offAfterReload).
local function disableForCharacter(key, folder)
    return function(off)
        -- the pick is kept: while the addon still runs (turned on again, or an older version's call that the game
        -- ignored), every login turns it off again
        if not off or not loaded(folder) then return end
        local disable = (C_AddOns and C_AddOns.DisableAddOn) or DisableAddOn
        -- this character: the game's own AddOns list names it by GUID (a name does nothing there)
        local who = (UnitGUID and UnitGUID("player")) or UnitName("player")
        if disable then pcall(disable, folder, who) end
        if C_AddOns and C_AddOns.SaveAddOns then pcall(C_AddOns.SaveAddOns) end
        C.offAfterReload = C.offAfterReload or {}
        C.offAfterReload[key] = true
    end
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
-- hint:    locale key of an extra line shown on the row before the player picked (%s = their name).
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
        -- EllesmereUI Quest Tracker: loaded, it always takes the tracker over (its own one, or Blizzard's restyled
        -- in its Blizzard / Classic styles), and its settings can be unread until it builds them. So the module
        -- loaded counts, and picking us turns the whole module off for this character, as its own switch does.
        key = "tracker_eui", feature = "tracker", addon = "EllesmereUIQuestTracker", name = "EllesmereUI", fullName = "EllesmereUI Quest Tracker",
        profile = present,
        label = "CF_TRACKER", ours = "enabled", reload = true, undecided = "both",
        get = function() return true end,
        enforce = disableForCharacter("tracker_eui", "EllesmereUIQuestTracker"), hint = "CF_HINT_ADDON_OFF",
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
    -- Below: other addons found since 1.0.0.123. Until the player picks, both keep running (undecided = "both"):
    -- we never turn a feature off on our own guess.
    {
        -- Kaliel's Tracker: a whole quest tracker, no switch to turn it off. Picking us turns it off for this
        -- character (AddOns list); picking it turns our tracker off.
        key = "tracker_kt", feature = "tracker", addon = "!KalielsTracker", name = "Kaliel's Tracker", profile = present,
        label = "CF_TRACKER", ours = "enabled", reload = true, undecided = "both",
        get = function() return true end,
        enforce = disableForCharacter("tracker_kt", "!KalielsTracker"), hint = "CF_HINT_ADDON_OFF",
    },
    {
        -- Leatrix Plus: one switch (Automation > Automate quests) for both accepting and turning in.
        key = "autoQuest_leatrix", feature = { "autoAccept", "autoTurnIn" }, addon = "Leatrix_Plus", name = "Leatrix Plus",
        profile = leatrixDB, label = "CF_AUTO_QUESTS", ours = { "autoAccept", "autoTurnIn" }, undecided = "both",
        get = leaGet("AutomateQuests"), manual = true,
    },
    {
        key = "autoSell_leatrix", feature = "autoSell", addon = "Leatrix_Plus", name = "Leatrix Plus", profile = leatrixDB,
        label = "CF_AUTO_SELL", ours = "autoSellJunk", undecided = "both",
        get = leaGet("AutoSellJunk"), manual = true,
    },
    {
        key = "autoRepair_leatrix", feature = "autoRepair", addon = "Leatrix_Plus", name = "Leatrix Plus", profile = leatrixDB,
        label = "CF_AUTO_REPAIR", ours = "autoRepair", undecided = "both",
        get = leaGet("AutoRepairGear"), manual = true,
    },
    {
        -- TomTom: its own waypoint arrow. Until the player picks, a waypoint goes to both arrows; picking us keeps
        -- our waypoints off TomTom, picking TomTom turns our arrow quiet (TomTom itself is left as it is).
        key = "arrow_tomtom", feature = "waypointArrow", addon = "TomTom", name = "TomTom", profile = present,
        label = "CF_ARROW", ours = "waypointArrow", undecided = "both",
        get = function() return true end,
    },
    {
        -- PathLab: its own line on the world map and the minimap (its options are read live).
        key = "trail_pathlab", feature = "routeTrail", addon = "Pathlab", name = "PathLab", profile = pathlabOptions,
        label = "CF_TRAIL", ours = "routeTrail", undecided = "both",
        get = function(p) return p.world ~= false or p.minimap ~= false end,
        set = function(p, v) p.world, p.minimap = v and true or false, v and true or false end,
    },
    {
        -- AutoTurnIn: one switch per character for both.
        key = "autoQuest_ati", feature = { "autoAccept", "autoTurnIn" }, addon = "AutoTurnIn", name = "AutoTurnIn",
        profile = autoTurnInDB, label = "CF_AUTO_QUESTS", ours = { "autoAccept", "autoTurnIn" }, undecided = "both",
        get = function(p) return p.enabled end,
        set = function(p, v) p.enabled = v and true or false end,
    },
    {
        -- EllesmereUI Quality of Life: sells junk and repairs at vendors (on unless switched off).
        key = "autoSell_euiqol", feature = "autoSell", addon = "EllesmereUIQoL", name = "EllesmereUI", profile = euiDB,
        label = "CF_AUTO_SELL", ours = "autoSellJunk", undecided = "both",
        get = function(p) return p.autoSellJunk ~= false end,
        set = function(p, v) p.autoSellJunk = v and true or false end,
    },
    {
        key = "autoRepair_euiqol", feature = "autoRepair", addon = "EllesmereUIQoL", name = "EllesmereUI", profile = euiDB,
        label = "CF_AUTO_REPAIR", ours = "autoRepair", undecided = "both",
        get = function(p) return p.autoRepair ~= false end,
        set = function(p, v) p.autoRepair = v and true or false end,
    },
    {
        key = "autoSell_mastercraft", feature = "autoSell", addon = "Mastercraft", name = "Mastercraft",
        profile = mastercraftProfile, label = "CF_AUTO_SELL", ours = "autoSellJunk", undecided = "both",
        get = function(p) return p.autoJunk end,
        set = function(p, v) p.autoJunk = v and true or false end,
    },
    {
        key = "autoRepair_mastercraft", feature = "autoRepair", addon = "Mastercraft", name = "Mastercraft",
        profile = mastercraftProfile, label = "CF_AUTO_REPAIR", ours = "autoRepair", undecided = "both",
        get = function(p) return p.autoRepair end,
        set = function(p, v) p.autoRepair = v and true or false end,
    },
    {
        -- Gathering nodes on the map and minimap (Gathering.lua). Mastercraft: Settings > Nodes > Show nodes
        -- ("tracking" / "farming" / "always"; "never" is off). Its saved nodes stay readable for us either way.
        key = "gather_mastercraft", feature = "gather", addon = "Mastercraft", name = "Mastercraft",
        profile = mastercraftProfile, label = "CF_GATHER", ours = "gatherNodes", undecided = "yield",
        get = function(p)
            local when = p.nodesWhen or "tracking"
            return when ~= "never" and when or false
        end,
        set = function(p, v)
            if type(v) == "string" then p.nodesWhen = v elseif v then p.nodesWhen = "tracking" else p.nodesWhen = "never" end
        end,
    },
    {
        -- GatherMate2: its minimap and world map icons ("mw" / "m" / "w": which were on, given back as they were).
        -- Its nodes (and GatherMate2_Data's) stay readable for us either way.
        key = "gather_gathermate", feature = "gather", addon = "GatherMate2", name = "GatherMate2",
        profile = gatherMateProfile, label = "CF_GATHER", ours = "gatherNodes", undecided = "yield",
        refresh = gatherMateRefresh,
        get = function(p)
            local v = (p.showMinimap and "m" or "") .. (p.showWorldMap and "w" or "")
            return v ~= "" and v or false
        end,
        set = function(p, v)
            if type(v) == "string" then
                p.showMinimap, p.showWorldMap = v:find("m", 1, true) ~= nil, v:find("w", 1, true) ~= nil
            else
                p.showMinimap, p.showWorldMap = v and true or false, v and true or false
            end
            gatherMateRefresh()
        end,
    },
    {
        key = "trainer_whatstraining", feature = "trainerAnnounce", addon = "WhatsTraining", name = "What's Training?",
        profile = whatsTrainingDB, label = "CF_TRAINER_ANNOUNCE", ours = "trainerAnnounce", needs = "trainerList",
        undecided = "yield",
        get = function(p) return p.announce end,
        set = function(p, v) p.announce = v and true or false end,
    },
    {
        -- "+12% upgrade" on item tooltips. Picking us also scores by our own weights, the ones our lines are drawn from.
        key = "upgradeTip_pawn", feature = "upgradeTooltip", addon = "Pawn", name = "Pawn", profile = pawnOptions,
        label = "CF_UPGRADE_TIP", ours = "scoreMarks", undecided = "both",
        get = function(p) return p.ShowUpgradesOnTooltips end,
        set = function(p, v) p.ShowUpgradesOnTooltips = v and true or false end,
        refresh = function() if _G.PawnResetTooltips then _G.PawnResetTooltips() end end,
        onPick = function(who)
            if who == "monra" and ns.Auction and ns.Auction.SetEngine then ns.Auction.SetEngine("qtp") end
        end,
    },
    {
        -- The full scan of the auction house is allowed once in 15 minutes: two scanners get in each other's way.
        -- Picking us switches Auctionator's automatic scan off; its prices are still read.
        key = "ahScan_auctionator", feature = "ahScan", addon = "Auctionator", name = "Auctionator",
        profile = auctionatorConfig, label = "CF_AH_SCAN", ours = "ahScanOwn", undecided = "both",
        active = function() return true end,
        get = function(p) return p.autoscan_2 end,
        set = function(p, v) p.autoscan_2 = v and true or false end,
    },
    {
        key = "levelUp_gnomelevelup", feature = "levelUp", addon = "GnomeLevelUp", name = "GnomeLevelUp",
        profile = gnomeLevelUpDB, label = "CF_LEVELUP", ours = "levelUpScreen", needs = "levelUpScreen",
        undecided = "both", reload = true,
        get = function(p) return p.enabled ~= false end,
        set = function(p, v) p.enabled = v and true or false end,
    },
    {
        -- EllesmereUI Quality of Life: its own "Level Up" toast (on unless switched off), drawn right across our card.
        key = "levelUp_euiqol", feature = "levelUp", addon = "EllesmereUIQoL", name = "EllesmereUI", profile = euiDB,
        label = "CF_LEVELUP", ours = "levelUpScreen", needs = "levelUpScreen", undecided = "both",
        get = function(p) return p.levelUpToast ~= false end,
        set = function(p, v)
            if v then p.levelUpToast = nil else p.levelUpToast = false end -- (only Off is saved there)
        end,
        refresh = function()
            local E = _G.EllesmereUI
            if E and E._applyLevelUpToast then E._applyLevelUpToast() end
        end,
    },
    {
        -- ElvUI: General > Vendor Grays and Auto Repair (who pays: kept when given back).
        key = "autoSell_elvui", feature = "autoSell", addon = "ElvUI", name = "ElvUI", profile = elvGeneral,
        label = "CF_AUTO_SELL", ours = "autoSellJunk", undecided = "both",
        get = function(p) return p.vendorGrays end,
        set = function(p, v) p.vendorGrays = v and true or false end,
    },
    {
        key = "autoRepair_elvui", feature = "autoRepair", addon = "ElvUI", name = "ElvUI", profile = elvGeneral,
        label = "CF_AUTO_REPAIR", ours = "autoRepair", undecided = "both",
        get = function(p)
            local v = p.autoRepair
            return type(v) == "string" and v ~= "NONE" and v or false
        end,
        set = function(p, v)
            if type(v) == "string" then p.autoRepair = v elseif v then p.autoRepair = "PLAYER" else p.autoRepair = "NONE" end
        end,
    },
}

-- Our sibling addons (Monra Bag System, Who Won That): never asked about. The owner list of the shared integration
-- contract decides, and our copy follows their option live (back on as soon as theirs is off or the addon is gone).
local SIBLINGS = {
    { id = "vendor.autoSell", feature = "autoSell", owner = "MonraBagSystem", name = "Monra - EasyBags",
        api = "MonraBagSystemAPI", ask = "SellsJunk", note = "Monra - EasyBags's auto sell is on: it sells the junk" },
    { id = "vendor.autoRepair", feature = "autoRepair", owner = "MonraBagSystem", name = "Monra - EasyBags",
        api = "MonraBagSystemAPI", ask = "Repairs", note = "Monra - EasyBags's auto repair is on: it repairs" },
}

-- Stable feature ids (the same names in all three addons' GetHandledConflicts) and their labels.
local FEATURE_ID = {
    tracker = "quest.tracker", tooltips = "tooltip.questProgress", announce = "chat.questAnnounce",
    autoAccept = "quest.autoAccept", autoTurnIn = "quest.autoTurnIn", givers = "map.questGivers",
    partyMap = "map.partyObjectives", objectives = "map.questObjectives", nameplates = "nameplate.questIcons",
    linkWindow = "quest.linkWindow", chatLinks = "chat.questLinks", autoSell = "vendor.autoSell",
    autoRepair = "vendor.autoRepair", gather = "map.gatherNodes", trainerAnnounce = "chat.trainerAnnounce",
    levelUp = "character.levelUpScreen", upgradeTooltip = "tooltip.upgradePercent", ahScan = "auction.scan",
}
local FEATURE_LABEL = {
    tracker = "CF_TRACKER", tooltips = "CF_TOOLTIPS", announce = "CF_ANNOUNCE", autoAccept = "CF_AUTO_ACCEPT",
    autoTurnIn = "CF_AUTO_TURNIN", givers = "CF_GIVERS", partyMap = "CF_PARTY_MAP", objectives = "CF_OBJECTIVES",
    nameplates = "CF_NAMEPLATES", linkWindow = "CF_LINK_WINDOW", chatLinks = "CF_CHAT_LINKS",
    autoSell = "CF_AUTO_SELL", autoRepair = "CF_AUTO_REPAIR", gather = "CF_GATHER",
    trainerAnnounce = "CF_TRAINER_ANNOUNCE", levelUp = "CF_LEVELUP", upgradeTooltip = "CF_UPGRADE_TIP",
    ahScan = "CF_AH_SCAN",
}
C.FEATURE_ID, C.SIBLINGS = FEATURE_ID, SIBLINGS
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
    if choices()[e.key] == "monra" and not (e.needs and not settings()[e.needs]) then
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
    -- Before 1.0.0.134 picking us switched EllesmereUI's own tracker off in its settings instead of turning the
    -- module off: give that setting its old value back once, so its tracker works again if it is turned back on.
    local eqt = euiProfile()
    local old = eqt and type(eqt[MARKS]) == "table" and eqt[MARKS]
    if old and old.tracker_eui ~= nil then
        euiSetTracker(eqt, old.tracker_eui)
        old.tracker_eui = nil
        eqt[MARKS] = next(old) and old or nil
    end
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

-- who: "monra", the other addon ("other") or nil (not picked: ask again, undecided defaults). Returns true when a
-- /reload is needed.
function C.Choose(key, who, quiet)
    local e = byKey[key]
    local p = e and profileOf(e)
    if not p then return false end
    if who ~= "monra" and who ~= "other" then who = nil end
    local before = choices()[key]
    if C.offAfterReload then C.offAfterReload[key] = nil end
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
    if e.onPick then e.onPick(who) end
    -- Their side has no switch, we act on it (a whole addon turned off, Questie's chat filter): a new choice counts as
    -- a change.
    if e.enforce and before ~= who then changed = true end
    -- Ours, but their switch cannot be reached from here: the player switches it off there.
    if who == "monra" and e.manual and theirsActive(e, p) then
        ns.say(L.CF_MANUAL:format(L[e.label] or e.key, e.name or e.addon))
    end
    -- Left to them while their side is off: turn it on.
    if who == "other" and e.set and not theirsActive(e, p) then
        local ok, before = pcall(e.get, p)
        if ok and not before then
            pcall(e.set, p, true)
            changed = true
        end
    end
    if not quiet and ns.QT_SettingsChanged then ns.QT_SettingsChanged() end
    -- (the route's arrow goes or comes with the choice of arrow)
    if ns.Arrow then ns.Arrow.Follow() end
    return changed and e.reload or false
end

-- The player picked us for the feature over another loaded addon.
function C.Mine(feature)
    for _, e in ipairs(LIST) do
        if has(e.feature or e.key, feature) and profileOf(e) and choices()[e.key] == "monra" then return true end
    end
    return false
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

-- A sibling addon (Monra Bag System) does the feature now, by the shared owner list. Our copy is off then, so
-- there is nothing to ask about it: that sibling settles it with the other addon.
local function siblingOwner(feature)
    for _, s in ipairs(SIBLINGS) do
        if s.feature == feature then
            local api = _G[s.api]
            if type(api) == "table" and type(api[s.ask]) == "function" then
                local ok, yes = pcall(api[s.ask])
                if ok and yes == true then return s end
            end
        end
    end
    return nil
end

function C.SiblingOwns(feature)
    return siblingOwner(feature) ~= nil
end

local function siblingSettled(e)
    for _, f in ipairs(names(e.feature or e.key)) do
        if not siblingOwner(f) then return false end
    end
    return true
end

-- Features another loaded addon does too. undecidedOnly: only those not picked yet where both sides are on.
local function open(undecidedOnly)
    local list = {}
    for _, e in ipairs(LIST) do
        local p = profileOf(e)
        if p and not siblingSettled(e) then
            local mine = false
            for _, k in ipairs(names(e.ours)) do mine = mine or settings()[k] end
            if e.needs and not settings()[e.needs] then mine = false end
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
-- Handled conflicts: what is in effect now (QuestTrackerProAPI.GetHandledConflicts, /qtp conflicts, the
-- Integrations page, the once-per-character chat line). Protocol 1 of the shared integration contract.
---------------------------------------------------------------------------

C.PROTOCOL = 1
local ME = "QuestTrackerPro"
local NAMES = { [ME] = "Monra - Quest Buddy" }
for _, s in ipairs(SIBLINGS) do NAMES[s.owner] = s.name end
for _, e in ipairs(LIST) do NAMES[e.addon] = NAMES[e.addon] or e.name end

-- A new array of { feature, owner, off, auto, note }, plus label (our locale key) for our own lists.
function C.Handled()
    local out = {}
    for _, s in ipairs(SIBLINGS) do
        if siblingOwner(s.feature) == s then
            out[#out + 1] = { feature = s.id, owner = s.owner, off = ME, auto = true, note = s.note,
                label = FEATURE_LABEL[s.feature], sibling = true }
        end
    end
    for _, e in ipairs(LIST) do
        local p = profileOf(e)
        if p and not siblingSettled(e) then
            local choice = choices()[e.key]
            local owner, off, auto, note
            if choice == "monra" then
                -- A switch we cannot reach still on: not settled, both still do it.
                if not (e.manual and theirsActive(e, p)) then
                    owner, off, auto, note = ME, e.addon, false, "The player picked Monra - Quest Buddy"
                end
            elseif choice then
                owner, off, auto, note = e.addon, ME, false, "The player picked " .. (e.name or e.addon)
            elseif e.undecided == "yield" and theirsActive(e, p) then
                owner, off, auto, note = e.addon, ME, true, "Left to " .. (e.name or e.addon) .. " until the player picks"
            end
            if owner then
                for _, f in ipairs(names(e.feature or e.key)) do
                    out[#out + 1] = { feature = FEATURE_ID[f] or f, owner = owner, off = off, auto = auto, note = note,
                        label = FEATURE_LABEL[f] }
                end
            end
        end
    end
    return out
end

-- The public copy: only the fields of the contract.
function C.PublicHandled()
    local out = {}
    for i, h in ipairs(C.Handled()) do
        out[i] = { feature = h.feature, owner = h.owner, off = h.off, auto = h.auto, note = h.note }
    end
    return out
end

function C.AddonName(folder)
    return NAMES[folder] or folder
end

-- One line of text for an entry: "Auto sell junk: Monra Bag System does it, Quest Tracker Pro's is off (automatic)".
function C.Describe(h)
    local label = h.label and L[h.label] or h.feature
    return L.CF_LINE:format(label, C.AddonName(h.owner), C.AddonName(h.off), h.auto and L.CF_HOW_AUTO or L.CF_HOW_CHOICE)
end

-- /qtp conflicts: the list in chat, also when nothing is in conflict.
function C.PrintList()
    local list = C.Handled()
    if #list == 0 then
        ns.say(C.Any() and L.CF_LIST_UNDECIDED or L.CF_LIST_NONE)
        return
    end
    ns.say(L.CF_LIST_HEAD)
    for _, h in ipairs(list) do ns.say("  - " .. C.Describe(h)) end
end

---------------------------------------------------------------------------
-- The shared "who does what" window (libs/MonraConflictCenter.lua): one window, one look and one login question
-- for Monra Bag System, Quest Tracker Pro and Who Won That. Quest Tracker Pro is one provider of rows in it.
-- The saved choices stay as they were: QuestTrackerProDB.conflicts[key] = "monra" (us) or "other" (them).
---------------------------------------------------------------------------

local TO_CENTER = { monra = "us", other = "them" }
local FROM_CENTER = { us = "monra", them = "other" }

local function reloadUI()
    if C_UI and C_UI.Reload then
        C_UI.Reload()
    elseif ReloadUI then
        ReloadUI()
    end
end

-- Ticking one of our options back on needs a reload (the center's window is not open then).
function needReload()
    StaticPopupDialogs.QUESTTRACKERPRO_RELOAD = StaticPopupDialogs.QUESTTRACKERPRO_RELOAD or {
        text = L.CF_RELOAD, button1 = RELOADUI or "Reload", button2 = CANCEL,
        OnAccept = reloadUI,
        timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
    StaticPopup_Show("QUESTTRACKERPRO_RELOAD")
end

-- The first-time setup guide is open (or about to open): the center's login line and question wait for it (Busy).
local function setupBusy()
    local db = ns.InitDB()
    local guide = _G.QuestTrackerProSetup
    return (guide and guide:IsShown()) or (db and db.setupDone == false) or false
end

-- Rows the player was shown already, per character: { [row id] = true }.
local function askedList()
    local db = ns.InitDB()
    if type(db.conflictsAsked) ~= "table" then db.conflictsAsked = {} end
    return db.conflictsAsked
end

-- Our rows for the center: the hand-overs to a sibling (automatic), every feature the player picked, and every
-- feature both addons do now that is not picked yet.
function C.Rows()
    local rows, us = {}, NAMES[ME]
    for _, s in ipairs(SIBLINGS) do
        if siblingOwner(s.feature) == s then
            rows[#rows + 1] = { id = s.id, label = L[FEATURE_LABEL[s.feature]] or s.id, us = us, them = s.name,
                auto = true, feature = s.id, owner = s.name, off = us, note = L.CF_ROW_AUTO:format(s.name) }
        end
    end
    for _, e in ipairs(LIST) do
        local p = profileOf(e)
        if p and not siblingSettled(e) then
            local choice = choices()[e.key]
            if C.offAfterReload and C.offAfterReload[e.key] then choice = "monra" end
            local mine = false
            for _, k in ipairs(names(e.ours)) do mine = mine or settings()[k] end
            if e.needs and not settings()[e.needs] then mine = false end
            local theirs = theirsActive(e, p)
            if choice or (mine and theirs) then
                local name = e.name or e.addon
                local row = { id = e.key, label = L[e.label] or e.key, us = us, them = name, choice = TO_CENTER[choice],
                    asked = askedList()[e.key] == true or choice ~= nil }
                if not choice then
                    row.note = e.undecided == "yield" and L.CF_ROW_YIELD:format(name) or L.CF_ROW_BOTH
                    if e.hint then row.hint = L[e.hint]:format(e.fullName or name) end
                elseif C.offAfterReload and C.offAfterReload[e.key] then
                    row.hint = L.CF_HINT_RELOAD:format(e.fullName or name)
                elseif choice == "monra" and e.manual and theirs then
                    row.hint = L.CF_MANUAL:format(L[e.label] or e.key, name)
                end
                rows[#rows + 1] = row
            end
        end
    end
    return rows
end

-- The center's buttons: "us", "them" or nil (ask again). True when a /reload is needed.
function C.CenterChoose(id, choice)
    if not byKey[id] then return false end
    return C.Choose(id, FROM_CENTER[choice]) and true or false
end

function C.MarkAsked(id)
    askedList()[id] = true
end

-- New automatic hand-overs to a sibling, told once per character: the signature of the ones already told is kept in
-- QuestTrackerProDB.conflictNotice ("feature>owner" joined with ","). The center says them in its one login line.
local warned = false
function C.NewNotes()
    local notes = {}
    if not warned and loaded("Questie") and not questieProfile() then
        -- Questie is here but its settings cannot be read: say so once, so the player is not left with doubles unexplained.
        warned = true
        notes[#notes + 1] = L.CF_NO_PROFILE
    end
    local db = ns.InitDB()
    local seen = {}
    for sig in tostring(db.conflictNotice or ""):gmatch("[^,]+") do seen[sig] = true end
    local told = false
    for _, h in ipairs(C.Handled()) do
        if h.sibling then
            local sig = h.feature .. ">" .. h.owner
            if not seen[sig] then
                seen[sig] = true
                told = true
                notes[#notes + 1] = L.CF_NOTE_AUTO:format(h.label and L[h.label] or h.feature, C.AddonName(h.owner))
            end
        end
    end
    if told then
        local sigs = {}
        for sig in pairs(seen) do sigs[#sigs + 1] = sig end
        table.sort(sigs)
        db.conflictNotice = table.concat(sigs, ",")
    end
    return notes
end

local function center()
    local mcc = _G.MonraConflictCenter
    return type(mcc) == "table" and type(mcc.Open) == "function" and mcc or nil
end

C.PROVIDER = {
    folder = ME,
    title = "Monra - Quest Buddy",
    command = "/qtp conflicts",
    Rows = function() return C.Rows() end,
    Choose = function(id, choice) return C.CenterChoose(id, choice) end,
    MarkAsked = function(id) C.MarkAsked(id) end,
    NewNotes = function() return C.NewNotes() end,
    Busy = function() return setupBusy() end,
    -- the window's own questions (an EllesmereUI module against a whole addon) remember here, per character
    Store = function()
        local db = ns.InitDB()
        if type(db.centerStore) ~= "table" then db.centerStore = {} end
        return db.centerStore
    end,
}
if center() and type(center().Register) == "function" then center():Register(C.PROVIDER) end

-- Every place that offers "who does what" opens the shared window (the chat list when it is missing).
function C.Open()
    local mcc = center()
    if mcc then mcc:Open() else C.PrintList() end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        -- Questie is loaded and initialised before us (the game loads addons by name).
        if arg1 == ns.ADDON then C.Apply() end
    elseif event == "AUCTION_HOUSE_SHOW" then
        if ns.Auction and ns.Auction.AutoScan then ns.Auction.AutoScan() end
    else
        -- Another addon's settings (EllesmereUI profile) may be ready only now, or swapped with a profile change.
        -- The login question and the chat line belong to the center (PLAYER_LOGIN + 6 s).
        C.Apply()
    end
end)
