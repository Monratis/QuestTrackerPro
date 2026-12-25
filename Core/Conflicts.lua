-- Quest Tracker Pro: what it does that other addons (Questie, EllesmereUI Quest Tracker ...) do too. Deciding,
-- asking, turning theirs off and giving it back is Monra - Libraries' job (MonraConflicts); here are only the rules:
-- a new addon is one more block in LIST (its settings table, how to read and write the feature).
--
-- Our side is our own setting (per character). Their side is often a setting in a profile all characters share
-- (Questie's): the old value of one we turn off is kept in that profile (QuestTrackerProOff) and given back on a
-- character that leaves the feature to them.
local _, ns = ...
local L = ns.L

local C = {}
ns.Conflicts = C

local needReload -- defined below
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

-- GearQuest Forever: its account-wide settings (read while it draws).
local function gearQuestSettings()
    local db = _G.GearQuestForeverDB
    if type(db) ~= "table" then return nil end
    if type(db.settings) ~= "table" then db.settings = {} end
    return db.settings
end

-- Its score in item tooltips ("s") and its upgrade arrows ("a"): which of the two are on, false when neither.
local function gearQuestMarks(p)
    local v = (p.showGearScore ~= false and "s" or "") .. (p.hideUpgradeArrows ~= true and "a" or "")
    return v ~= "" and v or false
end

local function setGearQuestMarks(p, v)
    if type(v) == "string" then
        p.showGearScore, p.hideUpgradeArrows = v:find("s", 1, true) ~= nil, v:find("a", 1, true) == nil
    else
        p.showGearScore, p.hideUpgradeArrows = v and true or false, not v
    end
    local gq = _G.GearQuest
    if type(gq) == "table" and gq.Indicator and gq.Indicator.ApplyArrowVisibility then
        pcall(gq.Indicator.ApplyArrowVisibility, gq.Indicator)
    end
end

-- Do our own weights score gear (only then do our tooltip lines and bag arrows show)?
local function ourWeightsScore()
    local A = ns.Auction
    if not (A and A.Engine) then return false end
    local engine
    if A.AsGlobal then engine = A.AsGlobal(A.Engine) else engine = A.Engine() end
    return engine ~= nil and engine.id == "qtp"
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
-- keepOurs: picking them leaves our setting on: our side steps aside only at times (the feature asks Yields);
-- needs:   our setting, or a function: the question is asked (and theirs turned off) only while it is true;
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
        -- GW2 UI's quest tracker: its own switch in its settings.
        key = "tracker_gw2", feature = "tracker", addon = "GW2_UI", name = "GW2 UI", suite = "tracker",
        label = "CF_TRACKER", ours = "enabled", undecided = "both",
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
        -- GearQuest's guide arrow to the item picked there. It also pins the spot on the map, which our arrow follows:
        -- two arrows to one place. Picking GearQuest steps our arrow aside only while it guides (Arrow.lua).
        key = "arrow_gearquest", feature = "gearGuideArrow", addon = "GearQuestForever", name = "GearQuest",
        profile = gearQuestSettings, label = "CF_GQ_ARROW", ours = "waypointArrow", keepOurs = true, undecided = "both",
        get = function(p) return p.hideGuideArrow ~= true end,
        set = function(p, v) p.hideGuideArrow = not v end,
        refresh = function()
            local gq = _G.GearQuest
            if type(gq) == "table" and gq.Guide and gq.Guide.Apply then pcall(gq.Guide.Apply, gq.Guide) end
        end,
        hint = "CF_HINT_GQ_ARROW",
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
            if who == "us" and ns.Auction and ns.Auction.SetEngine then ns.Auction.SetEngine("qtp") end
        end,
    },
    {
        -- With our own weights scoring, GearQuest still writes its score on tooltips and draws its arrows beside ours.
        key = "upgradeTip_gearquest", feature = "upgradeTooltip", addon = "GearQuestForever", name = "GearQuest",
        profile = gearQuestSettings, label = "CF_UPGRADE_MARKS", ours = "scoreMarks", needs = ourWeightsScore,
        undecided = "both", get = gearQuestMarks, set = setGearQuestMarks, hint = "CF_HINT_GQ_MARKS",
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

local ME = "QuestTrackerPro"

-- Stable feature ids (the same names in all three addons' GetHandledConflicts), their labels and our setting.
local FEATURE_ID = {
    tracker = "quest.tracker", tooltips = "tooltip.questProgress", announce = "chat.questAnnounce",
    autoAccept = "quest.autoAccept", autoTurnIn = "quest.autoTurnIn", givers = "map.questGivers",
    partyMap = "map.partyObjectives", objectives = "map.questObjectives", nameplates = "nameplate.questIcons",
    linkWindow = "quest.linkWindow", chatLinks = "chat.questLinks", autoSell = "vendor.autoSell",
    autoRepair = "vendor.autoRepair", gather = "map.gatherNodes", trainerAnnounce = "chat.trainerAnnounce",
    levelUp = "character.levelUpScreen", upgradeTooltip = "tooltip.upgradePercent", ahScan = "auction.scan", gearGuideArrow = "arrow.gearGuide",
}
local FEATURE_LABEL = {
    tracker = "CF_TRACKER", tooltips = "CF_TOOLTIPS", announce = "CF_ANNOUNCE", autoAccept = "CF_AUTO_ACCEPT",
    autoTurnIn = "CF_AUTO_TURNIN", givers = "CF_GIVERS", partyMap = "CF_PARTY_MAP", objectives = "CF_OBJECTIVES",
    nameplates = "CF_NAMEPLATES", linkWindow = "CF_LINK_WINDOW", chatLinks = "CF_CHAT_LINKS",
    autoSell = "CF_AUTO_SELL", autoRepair = "CF_AUTO_REPAIR", gather = "CF_GATHER",
    trainerAnnounce = "CF_TRAINER_ANNOUNCE", levelUp = "CF_LEVELUP", upgradeTooltip = "CF_UPGRADE_TIP",
    ahScan = "CF_AH_SCAN", gearGuideArrow = "CF_GQ_ARROW",
}
C.FEATURE_ID = FEATURE_ID

local function featureId(name)
    return FEATURE_ID[name] or name
end

-- ours / feature may be one name or a list (one switch of the other addon covering several of ours).
local function names(v)
    if type(v) == "table" then return v end
    return { v }
end

local function settings()
    return ns.InitDB().quests
end

local provider

local function theirsActive(e, p)
    local ok, on = pcall(e.active or e.get, p)
    return ok and on and true or false
end

-- The LIST as MonraConflicts wants it.
local FEATURES, RULES, SETTING_FEATURE, LABEL_OF = {}, {}, {}, {}
for _, e in ipairs(LIST) do
    local ids = {}
    for i, name in ipairs(names(e.feature or e.key)) do
        local id, setting = featureId(name), names(e.ours)[i]
        ids[i] = id
        LABEL_OF[id] = FEATURE_LABEL[name]
        if not e.keepOurs then SETTING_FEATURE[setting] = id end
        FEATURES[id] = FEATURES[id] or {
            label = function() return L[FEATURE_LABEL[name] or e.label] or id end,
            on = function() return settings()[setting] and true or false end,
            set = not e.keepOurs and function(on) settings()[setting] = on end or nil,
        }
    end
    local theirName = e.name or e.addon
    local rule = {
        id = e.key, feature = ids, addon = e.addon, name = theirName, undecided = e.undecided, reload = e.reload,
        refresh = e.refresh, enforce = e.enforce, manual = e.manual, ownSide = not e.manual, onPick = e.onPick,
        profile = function() return (e.profile or questieProfile)() end,
        label = function() return L[e.label] or e.key end,
        on = function(p) return theirsActive(e, p) end,
        needs = type(e.needs) == "function" and e.needs
            or e.needs and function() return settings()[e.needs] end,
    }
    if e.set then
        rule.save = e.get
        rule.off = function(p) e.set(p, false) end
        rule.restore = e.set
        rule.marks = function(p, create)
            if create and type(p[MARKS]) ~= "table" then p[MARKS] = {} end
            return p[MARKS]
        end
        rule.tidy = function(p)
            if p[MARKS] and not next(p[MARKS]) then p[MARKS] = nil end
        end
    end
    rule.hint = function(state)
        if C.offAfterReload and C.offAfterReload[e.key] then return L.CF_HINT_RELOAD:format(e.fullName or theirName) end
        if state == "ask" and e.hint then return L[e.hint]:format(e.fullName or theirName) end
        if state == "both" and e.manual then return L.CF_MANUAL:format(L[e.label] or e.key, theirName) end
    end
    -- a whole interface: its switches come from MonraSuites; without them the rule is left out
    if not e.suite then
        RULES[#RULES + 1] = rule
    elseif MonraSuites and MonraSuites.Rule(e.addon, e.suite, rule) then
        e.profile, e.active = rule.profile, rule.on
        RULES[#RULES + 1] = rule
    end
end
for _, id in ipairs({ "vendor.autoSell", "vendor.autoRepair" }) do
    LABEL_OF[id] = LABEL_OF[id] or FEATURE_LABEL[id == "vendor.autoSell" and "autoSell" or "autoRepair"]
end

-- Tick or untick of an option can need a reload (the window is not open then).
function needReload()
    StaticPopupDialogs.QUESTTRACKERPRO_RELOAD = StaticPopupDialogs.QUESTTRACKERPRO_RELOAD or {
        text = L.CF_RELOAD, button1 = RELOADUI or "Reload", button2 = CANCEL,
        OnAccept = function()
            if C_UI and C_UI.Reload then C_UI.Reload() elseif ReloadUI then ReloadUI() end
        end,
        timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
    StaticPopup_Show("QUESTTRACKERPRO_RELOAD")
end

local VIEW = { choices = "conflicts", asked = "conflictsAsked", told = "conflictTold", center = "centerStore",
    migrated = "conflictMigrated" }
local quiet = false
local warned = false

provider = MonraConflicts:New({
    folder = ME, title = "Monra - Quest Buddy", command = "/qb conflicts",
    store = function() return MonraConflicts.View(ns.InitDB(), VIEW) end,
    -- answers saved before the engine: "monra" / "other", and the told hand-overs as "feature>owner,..."
    migrate = function(store)
        local db = ns.InitDB()
        for key, choice in pairs(db.conflicts or {}) do
            db.conflicts[key] = choice == "monra" and "us" or choice == "other" and "them" or choice
        end
        local told = {}
        for key in tostring(db.conflictNotice or ""):gmatch("[^,]+") do told[key] = true end
        store.told, db.conflictNotice = told, nil
    end,
    features = FEATURES,
    rules = RULES,
    turnOnTheirs = true,
    -- the first-time setup guide is open (or about to open): the login line and question wait for it
    busy = function()
        local db = ns.InitDB()
        local guide = _G.QuestTrackerProSetup
        return (guide and guide:IsShown()) or (db and db.setupDone == false) or false
    end,
    notes = function()
        -- Questie is here but its settings cannot be read: say so once, so doubles are not left unexplained.
        if warned or not loaded("Questie") or questieProfile() then return {} end
        warned = true
        return { L.CF_NO_PROFILE }
    end,
    beforeChoose = function(key)
        if C.offAfterReload then C.offAfterReload[key] = nil end
    end,
    onChoose = function(key, choice)
        local e
        for _, o in ipairs(LIST) do
            if o.key == key then e = o end
        end
        -- Ours, but their switch cannot be reached from here: the player switches it off there.
        if choice == "us" and e.manual then
            local p = (e.profile or questieProfile)()
            if p and theirsActive(e, p) then
                ns.say(L.CF_MANUAL:format(L[e.label] or e.key, e.name or e.addon))
            end
        end
        if not quiet and ns.QT_SettingsChanged then ns.QT_SettingsChanged() end
        -- (the route's arrow goes or comes with the choice of arrow)
        if ns.Arrow then ns.Arrow.Follow() end
    end,
    strings = {
        autoNote = function(owner) return L.CF_ROW_AUTO:format(owner) end,
        newNote = function(label, _, owner) return L.CF_NOTE_AUTO:format(label, owner) end,
        yieldNote = function(name) return L.CF_ROW_YIELD:format(name) end,
        bothNote = function() return L.CF_ROW_BOTH end,
        offNote = function() return nil end,
        coreNote = function() return nil end,
        manualHint = function() return nil end,
    },
})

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
    provider:Apply()
end

-- Should our side of the feature stay quiet? (Called by the features themselves.)
function C.Yields(feature)
    return provider:Yields(featureId(feature))
end

-- who: "us", "them" or nil (ask again). Returns true when a /reload is needed.
function C.Choose(key, who, silent)
    quiet = silent
    local reload = provider:Choose(key, who)
    quiet = false
    return reload
end

-- The player picked us for the feature over another loaded addon.
function C.Mine(feature)
    return provider:Mine(featureId(feature))
end

-- Our checkbox was ticked: the player wants our side, so it is ours now.
function C.OurSettingOn(settingKey)
    local id = SETTING_FEATURE[settingKey]
    quiet = true
    local reload = id and provider:OurSettingOn(id)
    quiet = false
    if ns.QT_SettingsChanged then ns.QT_SettingsChanged() end
    if reload then needReload() end
end

-- A sibling addon (Monra UI) does the feature now, so there is nothing to ask about it.
function C.SiblingOwns(feature)
    return provider:SiblingOwner(featureId(feature)) ~= nil
end

function C.Any()
    for _, rule in ipairs(provider.rules) do
        if provider:Profile(rule) and not provider:Settled(rule) then return true end
    end
    return false
end

-- How many shared features are on in both addons and not picked yet on this character.
function C.Undecided()
    local count = 0
    for _, rule in ipairs(provider.rules) do
        if provider:State(rule) == "ask" then count = count + 1 end
    end
    return count
end

function C.Rows() return provider:Rows() end
function C.NewNotes() return provider:NewNotes() end

-- A new array of { feature, owner, off, auto, note }, plus label (our locale key) for our own lists.
function C.Handled()
    local out = provider:Handled()
    for _, h in ipairs(out) do h.label = LABEL_OF[h.feature] end
    return out
end

function C.PublicHandled()
    return provider:Handled()
end

function C.AddonName(folder)
    return provider:Name(folder)
end

-- One line of text for an entry: "Auto sell junk: Monra UI does it, Quest Buddy's is off (automatic)".
function C.Describe(h)
    local label = h.label and L[h.label] or h.feature
    return L.CF_LINE:format(label, C.AddonName(h.owner), C.AddonName(h.off), h.auto and L.CF_HOW_AUTO or L.CF_HOW_CHOICE)
end

-- /qb conflicts: the list in chat, also when nothing is in conflict.
function C.PrintList()
    local list = C.Handled()
    if #list == 0 then
        ns.say(C.Any() and L.CF_LIST_UNDECIDED or L.CF_LIST_NONE)
        return
    end
    ns.say(L.CF_LIST_HEAD)
    for _, h in ipairs(list) do ns.say("  - " .. C.Describe(h)) end
end

-- Every place that offers "who does what" opens the shared window.
function C.Open()
    MonraConflictCenter:Open()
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
        C.Apply()
    end
end)
