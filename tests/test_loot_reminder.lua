-- Unit tests for dungeon guaranteed loot reminders (visual alert, corpse check, and 30s party chat).
-- Run with: lua.exe tests/test_loot_reminder.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
if ROOT == "" then ROOT = "." end
local addonfile = dofile((ROOT ~= "" and ROOT or ".") .. "/tests/files.lua")(ROOT) -- addon files by name, through the .toc

local passed, failed = 0, 0
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
    end
end

-- Game API stubs ----------------------------------------------------------------------------------
local state
local function resetState()
    state = {
        time = 1000,
        inInstance = true,
        instType = "party",
        instID = 36,
        inGroup = true,
        inInstanceGroup = false,
        inRaid = false,
        groupCount = 3,
        chatLocked = false,
        questLog = {},       -- [questID] = { title = ..., objectives = { { type="item", finished=false, numFulfilled=0, numRequired=1, text="..." } } }
        units = {},          -- unitToken -> { guid, name, dead, cls }
        nameplates = {},     -- unitToken -> plateFrame
        canLoot = {},        -- guid -> boolean|nil
        partyConnected = { Alice = true, Bob = true },
        dropRates = {        -- [itemID] = { [npcID] = rate }
            [3637] = { [639] = 100 },   -- Head of VanCleef from Edwin VanCleef
            [2000] = { [639] = 25 },    -- Low drop trash item
        },
        items = {
            [3637] = { name = "Head of VanCleef", link = "|cffffffff|Hitem:3637::::::::60|h[Head of VanCleef]|h|r", npcDrops = { 639 }, icon = 134150 },
            [2000] = { name = "Defias Bandana", link = "|cffffffff|Hitem:2000::::::::60|h[Defias Bandana]|h|r", npcDrops = { 639 }, icon = 134151 },
            [9999] = { name = "Forever Boss Relic", link = "|cffffffff|Hitem:9999::::::::60|h[Forever Boss Relic]|h|r", npcDrops = { 9001 }, icon = 134152 },
        },
        quests = {
            [166] = { name = "The Defias Brotherhood", objectives = { {}, {}, { { 3637 } } } },
            [167] = { name = "Oh Brother...", objectives = { {}, {}, { { 2000 } } } },
            [900] = { name = "Custom Boss Quest", objectives = { {}, {}, { { 9999 } } } },
        },
        npcs = {
            [639] = { name = "Edwin VanCleef" },
            [9001] = { name = "Custom Forever Boss" },
        },
        lootSlots = {},
        timers = {},
        chatSent = {},
        addonSent = {},
        visualCalls = {},
        sounds = {},
        db = {
            setupDone = true,
            quests = {
                enabled = true,
                dropRates = true,
                lootReminder = true,
                lootReminderParty = true,
                partyProgress = true,
            },
        },
    }
end
resetState()

_G.GetLocale = function() return "enUS" end
_G.GetTime = function() return state.time end
_G.InCombatLockdown = function() return false end
_G.UnitAffectingCombat = function(u) return u == "player" and state.inCombat or false end
_G.IsInInstance = function() return state.inInstance, state.instType end
_G.GetInstanceInfo = function() return "The Deadmines", state.instType, 1, "Normal", 5, 0, false, state.instID end
_G.IsInGroup = function(cat)
    if cat == _G.LE_PARTY_CATEGORY_INSTANCE then return state.inInstanceGroup end
    return state.inGroup
end
_G.IsInRaid = function() return state.inRaid end
_G.GetNumGroupMembers = function() return state.groupCount end
_G.LE_PARTY_CATEGORY_HOME, _G.LE_PARTY_CATEGORY_INSTANCE = 1, 2
_G.UnitInBattleground = function() return false end
_G.UnitInParty = function(name) return name == "Alice" or name == "Bob" or name == "Me" end
_G.UnitInRaid = function() return false end
_G.UnitName = function(u)
    if u == "player" then return "Me" end
    if u == "party1" then return "Alice" end
    if u == "party2" then return "Bob" end
    local rec = state.units[u]
    return rec and rec.name or nil
end
_G.GetUnitName = function(u) return _G.UnitName(u) end
_G.UnitExists = function(u)
    if u == "player" then return true end
    if u == "party1" then return true end
    if u == "party2" then return true end
    return state.units[u] ~= nil
end
_G.UnitIsConnected = function(u)
    if u == "party1" then return state.partyConnected.Alice ~= false end
    if u == "party2" then return state.partyConnected.Bob ~= false end
    return true
end
_G.UnitGUID = function(u) return state.units[u] and state.units[u].guid or nil end
_G.UnitIsDead = function(u) return state.units[u] and state.units[u].dead or false end
_G.UnitClassification = function(u) return state.units[u] and state.units[u].cls or "normal" end
_G.CanLootUnit = function(guid) return state.canLoot[guid] end
_G.GetNumLootItems = function() return #state.lootSlots end
_G.GetLootSourceInfo = function(slot) return state.lootSlots[slot] and state.lootSlots[slot].guid or nil end
_G.GetLootSlotLink = function(slot) return state.lootSlots[slot] and state.lootSlots[slot].link or nil end
_G.GetItemInfo = function(id)
    local it = state.items[id]
    if it then return it.name, it.link end
end
_G.GetItemIcon = function(id)
    local it = state.items[id]
    return it and it.icon or nil
end
_G.PlaySound = function(id) state.sounds[#state.sounds + 1] = id end
_G.Ambiguate = function(name) return (name:gsub("%-.*$", "")) end
_G.strsplit = function(sep, str)
    local esc = sep:gsub("[%(%)%.%%%+%-%*%?%[%]%^%$]", "%%%0")
    local out = {}
    for part in (str .. sep):gmatch("(.-)" .. esc) do out[#out + 1] = part end
    return table.unpack(out)
end
_G.wipe = function(t)
    for k in pairs(t) do t[k] = nil end
    return t
end
_G.tinsert = table.insert
_G.DEFAULT_CHAT_FRAME = { AddMessage = function() end }
_G.GameTooltip = { HookScript = function() end, Hide = function() end }
_G.ItemRefTooltip = { HookScript = function() end }
_G.Minimap = { GetWidth = function() return 140 end }
_G.UISpecialFrames = {}
_G.Settings = nil
_G.InterfaceOptions_AddCategory = function() end
_G.GetBuildInfo = function() return "1.0", "1", "Jan 1", 16001 end
_G.GetAddOnMetadata = function() return "1.0.0.99" end
_G.C_AddOns = {
    IsAddOnLoaded = function() return false end,
    GetAddOnMetadata = function() return "1.0.0.99" end,
}
_G.C_ChatInfo = {
    RegisterAddonMessagePrefix = function() end,
    SendAddonMessage = function(prefix, text, channel, target)
        state.addonSent[#state.addonSent + 1] = { prefix = prefix, text = text, channel = channel, target = target }
    end,
    InChatMessagingLockdown = function() return state.chatLocked end,
}
_G.SendChatMessage = function(msg, channel)
    state.chatSent[#state.chatSent + 1] = { msg = msg, channel = channel }
end
_G.C_Timer = {
    After = function(delay, fn)
        state.timers[#state.timers + 1] = { at = state.time + (delay or 0), fn = fn }
    end,
    NewTicker = function(interval, fn)
        local t = { interval = interval, fn = fn, cancelled = false }
        function t:Cancel() self.cancelled = true end
        return t
    end,
}
_G.C_NamePlate = {
    GetNamePlates = function()
        local list = {}
        for _, p in pairs(state.nameplates) do list[#list + 1] = p end
        return list
    end,
    GetNamePlateForUnit = function(u) return state.nameplates[u] end,
}
_G.C_QuestLog = {
    GetNumQuestLogEntries = function()
        local ids = {}
        for id in pairs(state.questLog) do ids[#ids + 1] = id end
        table.sort(ids)
        state._logIds = ids
        return #ids
    end,
    GetInfo = function(idx)
        local id = state._logIds and state._logIds[idx]
        if not id then return nil end
        return { questID = id, title = state.questLog[id].title, isHeader = false }
    end,
    GetLogIndexForQuestID = function(id)
        return state.questLog[id] and 1 or nil
    end,
    GetQuestObjectives = function(id)
        return state.questLog[id] and state.questLog[id].objectives or nil
    end,
    GetTitleForQuestID = function(id)
        return state.quests[id] and state.quests[id].name or nil
    end,
}

_G.LibQuestieDB = {
    Quest = { Get = function(id, key) return state.quests[id] and state.quests[id][key] end },
    Item = { Get = function(id, key) return state.items[id] and state.items[id][key] end },
    Npc = { Get = function(id, key) return state.npcs[id] and state.npcs[id][key] end },
}

local frames = {}
_G.CreateFrame = function(_, name, parent)
    local f = { _events = {}, _scripts = {}, _hooks = {}, _parent = parent }
    if name then _G[name] = f end
    function f:RegisterEvent(ev) self._events[ev] = true end
    function f:UnregisterEvent(ev) self._events[ev] = nil end
    function f:SetScript(s, fn) self._scripts[s] = fn end
    function f:HookScript(s, fn) self._hooks[s] = self._hooks[s] or {}; self._hooks[s][#self._hooks[s] + 1] = fn end
    function f:SetSize() end
    function f:SetPoint() end
    function f:ClearAllPoints() end
    function f:SetFrameStrata() end
    function f:SetFrameLevel() end
    function f:SetMovable() end
    function f:EnableMouse() end
    function f:SetClampedToScreen() end
    function f:RegisterForDrag() end
    function f:RegisterForClicks() end
    function f:SetHighlightTexture() end
    function f:Hide() self._shown = false end
    function f:Show() self._shown = true end
    function f:IsShown() return self._shown end
    function f:IsForbidden() return false end
    function f:CreateTexture()
        return {
            SetSize = function() end, SetPoint = function() end, SetAllPoints = function() end,
            SetTexture = function(self, t) self._texture = t end, SetTexCoord = function() end, Hide = function() end, Show = function() end,
        }
    end
    function f:CreateFontString()
        return { SetPoint = function() end, SetText = function() end }
    end
    frames[#frames + 1] = f
    return f
end

local function fireEvent(ev, ...)
    for _, f in ipairs(frames) do
        if f._events[ev] and f._scripts.OnEvent then
            f._scripts.OnEvent(f, ev, ...)
        end
    end
end

local function advanceTime(seconds)
    local target = state.time + seconds
    while true do
        local bestIdx, bestAt
        for i, t in ipairs(state.timers) do
            if t.at <= target and (not bestAt or t.at < bestAt) then
                bestIdx, bestAt = i, t.at
            end
        end
        if not bestIdx then break end
        local t = table.remove(state.timers, bestIdx)
        if t.at > state.time then state.time = t.at end
        t.fn()
    end
    state.time = target
end

-- Load addon files --------------------------------------------------------------------------------
local ns = {}
local function syncTestQuestLog()
    fireEvent("QUEST_LOG_UPDATE")
    advanceTime(0.6)
end
local oldResetState = resetState
resetState = function()
    oldResetState()
    _G.QuestTrackerProDB = state.db
    ns.db = state.db
    if ns.LootReminder and ns.LootReminder.Reset then ns.LootReminder.Reset() end
    if ns.PartyProgress and ns.PartyProgress.Reset then ns.PartyProgress.Reset() end
end
_G.QuestTrackerProDB = state.db
for _, file in ipairs({ "Locales.lua", "Core.lua" }) do
    assert(addonfile(file))("QuestTrackerPro", ns)
end
ns.DropRate = function(itemID, npcID)
    return state.dropRates[itemID] and state.dropRates[itemID][npcID] or nil
end
ns.Conflicts = { Yields = function() return false end }
ns.EasyTankRoutes = {
    [36] = { steps = { { kind = "boss", npcID = 639, name = "Edwin VanCleef" } } },
}
assert(addonfile("QuestProgress.lua"))("QuestTrackerPro", ns)
assert(addonfile("LootReminder.lua"))("QuestTrackerPro", ns)
ns.QT_UpdateLootReminder = function(entries)
    local copy = {}
    for i, e in ipairs(entries or {}) do copy[i] = e end
    state.visualCalls[#state.visualCalls + 1] = copy
end

fireEvent("PLAYER_LOGIN")

local VANCLEEF_GUID = "Creature-0-1-36-1-639-1"
local TRASH_GUID = "Creature-0-1-36-1-639-2"

local OPEN_MOB_GUID = "Creature-0-1-0-1-639-99"
local OPEN_CUSTOM_GUID = "Creature-0-1-0-1-9001-99"

-- 1. Open world: 100% drop waits 10s, triggers gentle (subtle) reminder with no sound/chat, expires in 15s
resetState()
state.inInstance = false
state.instType = "none"
state.inGroup = false
state.questLog[166] = {
    title = "The Defias Brotherhood",
    objectives = { { type = "item", finished = false, numFulfilled = 0, numRequired = 1, text = "Head of VanCleef: 0/1" } },
}
state.units.target = { guid = OPEN_MOB_GUID, name = "Edwin VanCleef", dead = true, cls = "elite" }
state.canLoot[OPEN_MOB_GUID] = true
fireEvent("PLAYER_ENTERING_WORLD")
syncTestQuestLog()
fireEvent("PLAYER_TARGET_CHANGED")
advanceTime(8)
check(#ns.LootReminder.Entries() == 0, "Open world waits 10s before showing gentle reminder")
advanceTime(3)
local openEntries = ns.LootReminder.Entries()
check(#openEntries == 1 and openEntries[1].subtle == true, "Open world 100% drop shows subtle reminder")
check(#state.sounds == 0, "Open world subtle reminder plays no alarm sound")
check(#state.chatSent == 0, "Open world never sends party chat")
check(ns.LootReminder.BossAlert(639, "Edwin VanCleef") == nil, "Open world does not light up EasyTank dungeon pins")
local _, openCorpse = ns.LootReminder.ShouldMarkCorpse(OPEN_MOB_GUID, "target")
check(openCorpse and openCorpse.subtle == true, "Open world corpse overlay stays subtle")
advanceTime(16)
check(#ns.LootReminder.Entries() == 0, "Open world subtle reminder auto-expires after 15s")

-- 1a. Open world: waits while the player fights or loots, then shows; a new fight takes it away; the same item
-- is not shown again right away (farming).
local function openWorldKill(guid)
    state.units.target = { guid = guid, name = "Edwin VanCleef", dead = true, cls = "elite" }
    state.canLoot[guid] = true
    fireEvent("PLAYER_TARGET_CHANGED")
end
resetState()
state.inInstance = false
state.instType = "none"
state.inGroup = false
state.questLog[166] = {
    title = "The Defias Brotherhood",
    objectives = { { type = "item", finished = false, numFulfilled = 0, numRequired = 1, text = "Head of VanCleef: 0/1" } },
}
fireEvent("PLAYER_ENTERING_WORLD")
syncTestQuestLog()
state.inCombat = true
openWorldKill("Creature-0-1-0-1-639-201")
advanceTime(30)
check(#ns.LootReminder.Entries() == 0, "Open world: no reminder while the player is still in combat")
state.inCombat = false
fireEvent("PLAYER_REGEN_ENABLED")
advanceTime(3)
check(#ns.LootReminder.Entries() == 0, "Open world: no reminder right after combat ends")
fireEvent("LOOT_OPENED")
advanceTime(2)
check(#ns.LootReminder.Entries() == 0, "Open world: no reminder while a loot window is open")
fireEvent("LOOT_CLOSED")
advanceTime(4)
check(#ns.LootReminder.Entries() == 0, "Open world: no reminder right after looting something else")
advanceTime(4)
check(#ns.LootReminder.Entries() == 1, "Open world: reminder shows once the player is calm")
state.inCombat = true
fireEvent("PLAYER_REGEN_DISABLED")
check(#ns.LootReminder.Entries() == 0, "Open world: a new fight takes the shown reminder away")
state.inCombat = false
fireEvent("PLAYER_REGEN_ENABLED")
openWorldKill("Creature-0-1-0-1-639-202")
advanceTime(20)
check(#ns.LootReminder.Entries() == 0, "Open world: the same item is not shown again within the cooldown")
advanceTime(200)
openWorldKill("Creature-0-1-0-1-639-203")
advanceTime(12)
check(#ns.LootReminder.Entries() == 1, "Open world: the item can be shown again after the cooldown")

-- 1b2. Open world: an ordinary (non-boss) mob never gets a reminder or a corpse beam
resetState()
state.inInstance = false
state.instType = "none"
state.inGroup = false
state.questLog[166] = {
    title = "The Defias Brotherhood",
    objectives = { { type = "item", finished = false, numFulfilled = 0, numRequired = 1, text = "Head of VanCleef: 0/1" } },
}
fireEvent("PLAYER_ENTERING_WORLD")
syncTestQuestLog()
state.units.target = { guid = "Creature-0-1-0-1-639-401", name = "Edwin VanCleef", dead = true, cls = "normal" }
state.canLoot["Creature-0-1-0-1-639-401"] = true
fireEvent("PLAYER_TARGET_CHANGED")
advanceTime(30)
check(#ns.LootReminder.Entries() == 0, "Open world: an ordinary mob gets no loot reminder")
check(ns.LootReminder.ShouldMarkCorpse("Creature-0-1-0-1-639-401", "target") == nil,
    "Open world: an ordinary mob's corpse gets no beam")

-- 1c. Open world: a player busy for too long after the kill gets no late reminder
resetState()
state.inInstance = false
state.instType = "none"
state.inGroup = false
state.questLog[166] = {
    title = "The Defias Brotherhood",
    objectives = { { type = "item", finished = false, numFulfilled = 0, numRequired = 1, text = "Head of VanCleef: 0/1" } },
}
fireEvent("PLAYER_ENTERING_WORLD")
syncTestQuestLog()
state.inCombat = true
openWorldKill("Creature-0-1-0-1-639-301")
advanceTime(80)
state.inCombat = false
fireEvent("PLAYER_REGEN_ENABLED")
advanceTime(20)
check(#ns.LootReminder.Entries() == 0, "Open world: gives up after a long fight instead of nagging late")

-- 1b. Open world: unknown drop rate (nil) with req==1 triggers subtle only if CanLootUnit==true; req>1 skipped
resetState()
state.inInstance = false
state.instType = "none"
state.questLog[900] = {
    title = "Custom Boss Quest",
    objectives = { { type = "item", finished = false, numFulfilled = 0, numRequired = 1, text = "Forever Boss Relic: 0/1" } },
}
state.units.target = { guid = OPEN_CUSTOM_GUID, name = "Custom Forever Boss", dead = true, cls = "rareelite" }
state.canLoot[OPEN_CUSTOM_GUID] = true
fireEvent("PLAYER_ENTERING_WORLD")
syncTestQuestLog()
fireEvent("PLAYER_TARGET_CHANGED")
advanceTime(11)
check(#ns.LootReminder.Entries() == 1 and ns.LootReminder.Entries()[1].subtle == true,
    "Open world unknown-rate 1-item drop with CanLootUnit==true triggers subtle reminder")

resetState()
state.inInstance = false
state.instType = "none"
state.questLog[900] = {
    title = "Custom Collect Quest",
    objectives = { { type = "item", finished = false, numFulfilled = 0, numRequired = 5, text = "Forever Boss Relic: 0/5" } },
}
state.units.target = { guid = OPEN_CUSTOM_GUID, name = "Custom Forever Boss", dead = true }
state.canLoot[OPEN_CUSTOM_GUID] = true
fireEvent("PLAYER_ENTERING_WORLD")
syncTestQuestLog()
fireEvent("PLAYER_TARGET_CHANGED")
advanceTime(12)
check(#ns.LootReminder.Entries() == 0, "Open world unknown-rate multi-item drop does not spam")

-- 2. Low drop-rate item inside dungeon does not trigger spam
resetState()
state.questLog[167] = {
    title = "Oh Brother...",
    objectives = { { type = "item", finished = false, numFulfilled = 0, numRequired = 5, text = "Defias Bandana: 0/5" } },
}
state.units.target = { guid = TRASH_GUID, name = "Edwin VanCleef", dead = true }
state.canLoot[TRASH_GUID] = true
fireEvent("PLAYER_ENTERING_WORLD")
syncTestQuestLog()
fireEvent("PLAYER_TARGET_CHANGED")
advanceTime(5)
check(#ns.LootReminder.Entries() == 0, "25% drop inside dungeon does not trigger loot reminder")

-- 3. 100% drop in dungeon: persists across LOOT_OPENED -> LOOT_CLOSED if not picked up, clears once looted
resetState()
state.questLog[166] = {
    title = "The Defias Brotherhood",
    objectives = { { type = "item", finished = false, numFulfilled = 0, numRequired = 1, text = "Head of VanCleef: 0/1" } },
}
state.units.target = { guid = VANCLEEF_GUID, name = "Edwin VanCleef", dead = true, cls = "elite" }
state.canLoot[VANCLEEF_GUID] = true
fireEvent("PLAYER_ENTERING_WORLD")
syncTestQuestLog()
fireEvent("PLAYER_TARGET_CHANGED")
advanceTime(3)
local active = ns.LootReminder.Entries()
check(#active == 1 and active[1].drops[1].item == 3637, "100% dungeon boss drop triggers active reminder")
check(ns.LootReminder.BossAlert(639, "Edwin VanCleef") ~= nil, "EasyTank BossAlert sees unlooted drop")
check(ns.LootReminder.ShouldMarkCorpse(VANCLEEF_GUID, "target") ~= nil, "SoftInteract corpse overlay matches unlooted boss")

-- Opening and closing loot WITHOUT taking the head keeps the reminder alive!
state.lootSlots = { { guid = VANCLEEF_GUID, link = state.items[3637].link } }
fireEvent("LOOT_OPENED")
fireEvent("LOOT_CLOSED")
advanceTime(0.5)
check(#ns.LootReminder.Entries() == 1, "Closing loot without taking the head keeps reminder active")

-- Actually looting it clears CanLootUnit and finishes objective -> clears immediately
state.canLoot[VANCLEEF_GUID] = false
state.questLog[166].objectives[1].finished = true
state.questLog[166].objectives[1].numFulfilled = 1
fireEvent("LOOT_OPENED")
fireEvent("LOOT_CLOSED")
advanceTime(0.5)
check(#ns.LootReminder.Entries() == 0, "Looting the head clears the reminder")
check(ns.LootReminder.BossAlert(639, "Edwin VanCleef") == nil, "BossAlert clears once looted")

-- 4. Dismissing hides reminder even if still on corpse
resetState()
state.questLog[166] = {
    title = "The Defias Brotherhood",
    objectives = { { type = "item", finished = false, numFulfilled = 0, numRequired = 1, text = "Head of VanCleef: 0/1" } },
}
state.units.target = { guid = VANCLEEF_GUID, name = "Edwin VanCleef", dead = true }
state.canLoot[VANCLEEF_GUID] = true
fireEvent("PLAYER_ENTERING_WORLD")
syncTestQuestLog()
fireEvent("PLAYER_TARGET_CHANGED")
advanceTime(3)
check(#ns.LootReminder.Entries() == 1, "Reminder shown before dismiss")
ns.LootReminder.Dismiss(VANCLEEF_GUID)
check(#ns.LootReminder.Entries() == 0, "Dismiss hides reminder")

-- 5. Party 30s chat warning works even when LOCAL player does NOT have the quest; combines multiple players
resetState()
fireEvent("PLAYER_ENTERING_WORLD")
local remote = ns.PartyProgress.All()
remote[166] = {
    Alice = { [1] = { ful = 0, req = 1, fin = false, id = 3637, typ = "i" } },
    Bob = { [1] = { ful = 0, req = 1, fin = false, id = 3637, typ = "i" } },
}
-- Resolve Edwin VanCleef purely via BOSS_KILL + EasyTankRoutes (without our quest log having 166)
syncTestQuestLog()
fireEvent("BOSS_KILL", 1, "Edwin VanCleef")
advanceTime(25)
check(#state.chatSent == 0, "No party chat message before 30s")
advanceTime(8)
check(#state.chatSent == 1, "Sends one combined party chat warning after 30s")
check(state.chatSent[1] and state.chatSent[1].channel == "PARTY", "Uses PARTY channel in normal dungeon")
check(state.chatSent[1] and state.chatSent[1].msg:find("^QTP: Alice, Bob forgot to pick up ") ~= nil,
    "Combines Alice and Bob into QTP party message")
check(state.chatSent[1] and state.chatSent[1].msg:find("from Edwin VanCleef$", 1) ~= nil,
    "Message names the boss")

-- 6. Cancels player from party warning when CHAT_MSG_LOOT arrives before 30s
resetState()
fireEvent("PLAYER_ENTERING_WORLD")
state.inInstanceGroup = true
remote = ns.PartyProgress.All()
remote[166] = {
    Alice = { [1] = { ful = 0, req = 1, fin = false, id = 3637, typ = "i" } },
    Bob = { [1] = { ful = 0, req = 1, fin = false, id = 3637, typ = "i" } },
}
fireEvent("BOSS_KILL", 1, "Edwin VanCleef")
advanceTime(10)
fireEvent("CHAT_MSG_LOOT", "Bob receives loot: " .. state.items[3637].link, "Bob", nil, nil, "Bob")
advanceTime(25)
check(#state.chatSent == 1, "Still sends for Alice when only Bob looted")
check(state.chatSent[1] and state.chatSent[1].channel == "INSTANCE_CHAT", "Uses INSTANCE_CHAT in LFG dungeon")
check(state.chatSent[1] and state.chatSent[1].msg:find("Alice forgot", 1, true) ~= nil
    and not state.chatSent[1].msg:find("Bob", 1, true), "Omits Bob after Bob looted")

-- 6b. A loot roll decides who gets the item: nobody "forgot" it, so no party chat line
resetState()
fireEvent("PLAYER_ENTERING_WORLD")
_G.GetLootRollItemLink = function(rollID) return state.items[3637].link end
remote = ns.PartyProgress.All()
remote[166] = {
    Alice = { [1] = { ful = 0, req = 1, fin = false, id = 3637, typ = "i" } },
}
fireEvent("BOSS_KILL", 1, "Edwin VanCleef")
advanceTime(2)
fireEvent("START_LOOT_ROLL", 77)
advanceTime(35)
check(#state.chatSent == 0, "No 'forgot to pick up' for an item that went to a loot roll")
_G.GetLootRollItemLink = nil

-- 7. Duplicate prevention across multiple QTP users via QTPLoot addon claim
resetState()
fireEvent("PLAYER_ENTERING_WORLD")
remote = ns.PartyProgress.All()
remote[166] = {
    Alice = { [1] = { ful = 0, req = 1, fin = false, id = 3637, typ = "i" } },
}
fireEvent("BOSS_KILL", 1, "Edwin VanCleef")
advanceTime(15)
fireEvent("CHAT_MSG_ADDON", "QTPLoot", "C:639:3637", "PARTY", "Alice")
advanceTime(20)
check(#state.chatSent == 0, "Suppresses duplicate chat warning when another QTP peer already claimed it")

-- 8. Defers during InChatMessagingLockdown and sends once lockdown clears
resetState()
fireEvent("PLAYER_ENTERING_WORLD")
remote = ns.PartyProgress.All()
remote[166] = {
    Alice = { [1] = { ful = 0, req = 1, fin = false, id = 3637, typ = "i" } },
}
state.chatLocked = true
fireEvent("BOSS_KILL", 1, "Edwin VanCleef")
advanceTime(33)
check(#state.chatSent == 0, "Defers party chat while chat messaging is locked down")
state.chatLocked = false
advanceTime(3)
check(#state.chatSent == 1, "Sends deferred party chat once lockdown clears")

-- 9. Respects lootReminderParty = false and Raid suppression
resetState()
state.db.quests.lootReminderParty = false
fireEvent("PLAYER_ENTERING_WORLD")
remote = ns.PartyProgress.All()
remote[166] = {
    Alice = { [1] = { ful = 0, req = 1, fin = false, id = 3637, typ = "i" } },
}
fireEvent("BOSS_KILL", 1, "Edwin VanCleef")
advanceTime(35)
check(#state.chatSent == 0, "Does not send party chat when lootReminderParty is disabled")

-- 10. Custom Forever boss (dropRate == nil): requires observed drop proof for party chat, and CanLootUnit for self
resetState()
fireEvent("PLAYER_ENTERING_WORLD")
remote = ns.PartyProgress.All()
remote[900] = {
    Alice = { [1] = { ful = 0, req = 1, fin = false, id = 9999, typ = "i" } },
    Bob = { [1] = { ful = 0, req = 1, fin = false, id = 9999, typ = "i" } },
}
-- First kill: neither looted -> unverified nil drop rate does NOT false-alarm party chat
local BOSS9001_GUID = "Creature-0-1-36-1-9001-1"
state.units.target = { guid = BOSS9001_GUID, name = "Custom Forever Boss", dead = true, cls = "worldboss" }
fireEvent("PLAYER_TARGET_CHANGED")
fireEvent("BOSS_KILL", 2, "Custom Forever Boss")
advanceTime(35)
check(#state.chatSent == 0, "Custom boss with nil drop rate does not false-alarm if nobody saw the item drop")

-- Second kill: Alice loots item 9999 -> proves drop occurred -> Bob gets reminded after 30s
resetState()
fireEvent("PLAYER_ENTERING_WORLD")
remote = ns.PartyProgress.All()
remote[900] = {
    Alice = { [1] = { ful = 0, req = 1, fin = false, id = 9999, typ = "i" } },
    Bob = { [1] = { ful = 0, req = 1, fin = false, id = 9999, typ = "i" } },
}
state.units.target = { guid = BOSS9001_GUID, name = "Custom Forever Boss", dead = true, cls = "worldboss" }
fireEvent("PLAYER_TARGET_CHANGED")
fireEvent("BOSS_KILL", 2, "Custom Forever Boss")
advanceTime(5)
fireEvent("CHAT_MSG_LOOT", "Alice receives loot: " .. state.items[9999].link, "Alice", nil, nil, "Alice")
advanceTime(30)
check(#state.chatSent == 1 and state.chatSent[1].msg:find("Bob forgot to pick up", 1, true) ~= nil,
    "Custom boss with proven drop reminds remaining party member after 30s")

-- 10b. An earlier drop says nothing about a later corpse: nobody is told off for an item that was not there
resetState()
fireEvent("PLAYER_ENTERING_WORLD")
remote = ns.PartyProgress.All()
remote[900] = {
    Alice = { [1] = { ful = 0, req = 5, fin = false, id = 9999, typ = "i" } },
    Bob = { [1] = { ful = 0, req = 5, fin = false, id = 9999, typ = "i" } },
}
fireEvent("CHAT_MSG_LOOT", "Alice receives loot: " .. state.items[9999].link, "Alice", nil, nil, "Alice")
advanceTime(60)
state.units.target = { guid = "Creature-0-1-36-1-9001-2", name = "Custom Forever Boss", dead = true, cls = "elite" }
fireEvent("PLAYER_TARGET_CHANGED")
advanceTime(40)
check(#state.chatSent == 0, "an item seen dropping a minute ago: no 'forgot' for the next corpse")

-- 11. Raid instance: self reminder works (e.g. Onyxia/Hakkar head), party chat does NOT spam raid
resetState()
state.instType = "raid"
state.inRaid = true
state.groupCount = 20
state.questLog[166] = {
    title = "The Defias Brotherhood",
    objectives = { { type = "item", finished = false, numFulfilled = 0, numRequired = 1, text = "Head of VanCleef: 0/1" } },
}
state.units.target = { guid = VANCLEEF_GUID, name = "Edwin VanCleef", dead = true, cls = "worldboss" }
state.canLoot[VANCLEEF_GUID] = true
fireEvent("PLAYER_ENTERING_WORLD")
syncTestQuestLog()
remote = ns.PartyProgress.All()
remote[166] = {
    Alice = { [1] = { ful = 0, req = 1, fin = false, id = 3637, typ = "i" } },
}
fireEvent("PLAYER_TARGET_CHANGED")
advanceTime(35)
check(#ns.LootReminder.Entries() == 1, "Self loot reminder still works in raid instances")
check(#state.chatSent == 0, "Does not spam raid chat")

-- Plater: our "!" over a mob to kill stays unless Plater marks quest mobs itself (its quest option on).
resetState()
state.quests[168] = { name = "Kill VanCleef", objectives = { { { 639 } } } }
state.questLog[168] = {
    title = "Kill VanCleef",
    objectives = { { type = "monster", finished = false, numFulfilled = 0, numRequired = 1, text = "Edwin VanCleef slain: 0/1" } },
}
syncTestQuestLog()
_G.hooksecurefunc = _G.hooksecurefunc or function() end
local platerCfg = { quest_enabled = false, quest_color_enabled = true }
_G.Plater = { UpdatePlateFrame = function() end, db = { profile = { plate_config = { enemynpc = platerCfg } } } }
fireEvent("ADDON_LOADED", "Plater")
local function plateShowsIcon(token)
    state.units[token] = { guid = VANCLEEF_GUID, name = "Edwin VanCleef", dead = false }
    state.nameplates[token] = { IsForbidden = function() return false end }
    local n = #frames
    fireEvent("NAME_PLATE_UNIT_ADDED", token)
    advanceTime(1)
    for i = n + 1, #frames do
        if frames[i]._shown then return true end
    end
    return false
end
-- (the quest marker, a frame of its own, is switched off here: only the kill icon is counted)
ns.InitDB().quests.questMarker = "off"
check(plateShowsIcon("nameplate3"), "Plater with its quest option off: our kill icon still shows")
platerCfg.quest_enabled = true
check(not plateShowsIcon("nameplate4"), "Plater marking quest mobs itself: no second kill icon from us")
-- The quest marker (square / star) is only for the rare mob we alert about and the arrow's NPC: an ordinary
-- quest mob gets none.
ns.InitDB().quests.questMarker = "square"
check(not plateShowsIcon("nameplate5"), "No quest marker over an ordinary quest mob")
ns.QT_RareWanted = function(npc) return npc == 639 end
check(plateShowsIcon("nameplate6"), "Quest marker over the rare quest mob we alert about")
-- Several wanted mobs in sight: a skull for the first, a star for the second, then the next marks; a mob keeps
-- its mark, and one that leaves frees it.
local plates = {}
local function markOf(token)
    local plate = state.nameplates[token]
    for _, f in ipairs(frames) do
        if f._shown and f._parent == plate and f.icon then return f.icon._texture end
    end
end
local function mobPlate(token, n)
    state.units[token] = { guid = VANCLEEF_GUID .. n, name = "Edwin VanCleef", dead = false }
    state.nameplates[token] = { IsForbidden = function() return false end }
    fireEvent("NAME_PLATE_UNIT_ADDED", token)
end
local function isMark(token, id) return tostring(markOf(token)):find("RaidTargetingIcon_" .. id, 1, true) ~= nil end
fireEvent("NAME_PLATE_UNIT_REMOVED", "nameplate6")
mobPlate("nameplate11", "a")
mobPlate("nameplate12", "b")
mobPlate("nameplate13", "c")
check(isMark("nameplate11", 8), "first wanted mob: skull")
check(isMark("nameplate12", 1), "second: star")
check(isMark("nameplate13", 2), "third: the next mark")
fireEvent("NAME_PLATE_UNIT_ADDED", "nameplate12")
check(isMark("nameplate12", 1), "a mob keeps its mark")
fireEvent("NAME_PLATE_UNIT_REMOVED", "nameplate11")
mobPlate("nameplate14", "d")
check(isMark("nameplate14", 8), "a freed skull goes to the next one")
ns.QT_RareWanted = nil
ns.QG_EscortGiver = function(npc) return npc == 639 end
check(plateShowsIcon("nameplate7"), "Quest marker over a friendly escort NPC")
state.units.nameplate8 = nil
local oldCanAttack = _G.UnitCanAttack
_G.UnitCanAttack = function() return true end
check(not plateShowsIcon("nameplate8"), "No quest marker over a hostile mob, even one listed as an escort giver")
_G.UnitCanAttack = oldCanAttack
ns.QG_EscortGiver = nil
ns.QT_RareWanted = nil
ns.InitDB().quests.questMarker = "off"
_G.Plater = nil

print(("Loot Reminder Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
