-- Quest Tracker Pro: loot reminder (guaranteed quest drops in instances, boss drops in the open world).
local ADDON, ns = ...

-- The party code (Quests/QuestProgress.lua, loaded before this file) hands over what the reminder shares with it.
local P = ns.PartyProgress
local PS = P.shared
local COMM_LOOT_PREFIX, MAX_GROUP, remote = PS.COMM_LOOT_PREFIX, PS.MAX_GROUP, PS.remote
local dbField, done, enabled, hash, inGroup, isMe = PS.dbField, PS.done, PS.enabled, PS.hash, PS.inGroup, PS.isMe
local secret, settings, short, withSurname = PS.secret, PS.settings, PS.short, PS.withSurname
local LOOT_ICON = [[Interface\GossipFrame\BankerGossipIcon]]

---------------------------------------------------------------------------
-- Loot reminder: watches guaranteed quest drops (95%+, such as boss heads) inside instances with full
-- alerts + party 30s chat reminders. In the open world only a boss (elite, rare elite or world boss) gets a
-- gentle, brief reminder, for 100% or single-item unknown-rate drops when the corpse still holds loot; ordinary
-- mobs get nothing (it only nagged a player about to loot anyway). The open-world one is patient: it waits
-- until the player is out of combat and done looting for a few seconds, shows once per item per few minutes,
-- and goes away when a new fight starts.
---------------------------------------------------------------------------

do
local MIN_DROP_RATE = 95        -- only guaranteed / near-guaranteed quest drops
local LOOT_DELAY_INST = 2.5     -- seconds after death in dungeons/raids before verifying corpse loot
local LOOT_DELAY_OPEN = 10      -- open world: seconds after death before the first check (time to loot it)
local LOOT_EXPIRE_INST = 120    -- max seconds a dungeon/raid self reminder stays active
local LOOT_EXPIRE_OPEN = 15     -- short life for gentle open-world reminders, counted from when shown
local OPEN_CALM = 5             -- open world: seconds out of combat and away from a loot window before showing
local OPEN_RECHECK = 2          -- open world: seconds between checks while the player is still busy
local OPEN_WAIT_MAX = 75        -- open world: give up silently when the player stays busy this long after the kill
local OPEN_ITEM_COOLDOWN = 180  -- open world: seconds before the same quest item can be shown again
local LOOT_POLL_EVERY = 1.5     -- seconds between liveness checks while a reminder is active
local PARTY_REMIND_DELAY = 30   -- seconds after kill before reminding party members in chat
local PARTY_LOCKDOWN_MAX = 90   -- max seconds to wait when chat messaging is locked down
local SEEN_UNIT_TTL = 180       -- seconds to remember seen NPCs in the current instance

local pendingSelf = {}          -- key -> self reminder record
local pendingParty = {}         -- key -> party missing-loot watch record
local lootDone = {}             -- guid -> true: verified empty or already looted
local dismissedKeys = {}        -- key -> true: dismissed by player
local seenByGuid = {}           -- guid -> { guid, npcID, name, at, isBoss }
local seenByName = {}           -- lowerName -> entry
local seenByNpc = {}            -- npcID -> entry
local observedLootedItems = {}  -- itemID -> timestamp seen looted in group/self
local handledAt = {}             -- itemID -> time a loot roll started for it
local partyClaims = {}          -- "npcID:itemID" -> timestamp claimed by another QTP peer
local partyChatAnnounced = {}   -- "npcID:itemID" -> timestamp already announced in party chat
local openedLootGuids = {}      -- guid -> true during current loot window
local itemNpcCache = {}         -- itemID -> { [npcID] = true }
local recentBossKill            -- { name = string, at = number }
local openShownAt = {}          -- itemID -> time an open-world reminder last showed it
local openWatched = {}          -- guid -> true: open-world corpse already watched once (never again)
local combatEndedAt = -1000     -- last PLAYER_REGEN_ENABLED
local lootActivityAt = -1000    -- last LOOT_OPENED / LOOT_CLOSED
local lootWindowOpen = false
local pollTicker
local lootVisualRefresh         -- optional hook set by Tracker/Toasts.lua

-- Helpers in their own scope (Lua allows 200 locals alive at once in the file): only these names are used below.
local isLootInstance, lootReminderOn, normName, inspectSeenUnit, activeSelfEntries, pushVisualUpdate, stopPollIfIdle
local watchDeath, onLootOpened, verifyOpenedCorpses, onChatLoot, onLootRollStart, onPartyChatMsg, scanVisibleUnits
local onBossKill, shouldMarkCorpse
do
function isLootInstance()
    if not IsInInstance then return false end
    local ok, inInst, instType = pcall(IsInInstance)
    if not ok or secret(inInst) or not inInst or secret(instType) then return false end
    return instType == "party" or instType == "raid" or instType == "scenario"
end

local function isPartyDungeon()
    if not IsInInstance then return false end
    local ok, inInst, instType = pcall(IsInInstance)
    if not ok or secret(inInst) or not inInst or secret(instType) then return false end
    if instType ~= "party" then return false end
    if IsInRaid and IsInRaid() then return false end
    local inGroup = (IsInGroup and IsInGroup())
        or (LE_PARTY_CATEGORY_INSTANCE and IsInGroup and IsInGroup(LE_PARTY_CATEGORY_INSTANCE))
    if not inGroup then return false end
    local n = GetNumGroupMembers and GetNumGroupMembers() or 0
    return n >= 2 and n <= MAX_GROUP
end

local function playerInCombat()
    if not UnitAffectingCombat then return false end
    local ok, c = pcall(UnitAffectingCombat, "player")
    return ok and not secret(c) and c and true or false
end

-- Open world: the player is still fighting or looting (or just was), so a reminder now would only nag.
local function openWorldBusy(now)
    return playerInCombat() or lootWindowOpen
        or now - combatEndedAt < OPEN_CALM or now - lootActivityAt < OPEN_CALM
end

local OPEN_BOSS_CLS = { worldboss = true, elite = true, rareelite = true }
local OPEN_BOSS_RANK = { [1] = true, [2] = true, [3] = true } -- QuestieDB rank: elite, rare elite, boss

-- Open world: only a boss kill is worth a loot reminder.
local function isOpenWorldBoss(unit, npcID)
    if unit and UnitClassification then
        local ok, cls = pcall(UnitClassification, unit)
        if ok and type(cls) == "string" and not secret(cls) then return OPEN_BOSS_CLS[cls] == true end
    end
    return npcID ~= nil and OPEN_BOSS_RANK[dbField("Npc", npcID, "rank")] == true
end

function lootReminderOn()
    return settings().lootReminder ~= false
end

local function lootPartyOn()
    return settings().lootReminderParty ~= false and enabled() and isPartyDungeon()
end

local function guidNpcId(guid)
    if secret(guid) or not guid or type(guid) ~= "string" then return nil end
    local gtype, _, _, _, _, id = strsplit("-", guid)
    if gtype == "Creature" or gtype == "Vehicle" then return tonumber(id) end
    return nil
end

local function canPlayerLootGuid(guid)
    if not guid or not CanLootUnit then return nil end
    local ok, hasLoot, canLoot = pcall(CanLootUnit, guid)
    if not ok or secret(hasLoot) or hasLoot == nil then return nil end
    if not hasLoot then return false end
    if not secret(canLoot) and canLoot == false then return false end
    return true
end

function normName(s)
    if type(s) ~= "string" then return nil end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""):lower())
end

local function samePlayerName(a, b)
    if type(a) ~= "string" or type(b) ~= "string" or a == "" or b == "" then return false end
    local sa = short(a):lower()
    local sb = short(b):lower()
    if sa == sb then return true end
    local fa = sa:match("^(%S+)") or sa
    local fb = sb:match("^(%S+)") or sb
    return fa == fb and (not sa:find("%s") or not sb:find("%s"))
end

local function isMemberConnected(playerName)
    if not (UnitName and UnitExists) then return true end
    for i = 1, 4 do
        local u = "party" .. i
        if UnitExists(u) then
            local n, sur = UnitName(u)
            if type(n) == "string" and not secret(n) then
                local full = withSurname(n, sur)
                if samePlayerName(playerName, full) or samePlayerName(playerName, n) then
                    if UnitIsConnected then
                        local ok, conn = pcall(UnitIsConnected, u)
                        if ok and not secret(conn) then return conn and true or false end
                    end
                    return true
                end
            end
        end
    end
    return true
end

local function itemDropsFromNpc(itemID, npcID)
    if not itemID or not npcID then return false end
    local map = itemNpcCache[itemID]
    if map == nil then
        map = {}
        local drops = dbField("Item", itemID, "npcDrops")
        if type(drops) == "table" then
            for _, id in ipairs(drops) do
                if type(id) == "number" then map[id] = true end
            end
        end
        itemNpcCache[itemID] = map
    end
    return map[npcID] == true
end

-- An item a loot roll decided is not on the corpse for anyone to forget: whoever won it has it (a quest item that
-- drops for each player separately never rolls). True when a roll started at or after `since` (a few seconds of
-- slack: the roll can start just before the death is noticed).
local function handledSince(itemID, since)
    local t = handledAt[itemID]
    return t ~= nil and t >= (since or 0) - 5
end

-- Seen looted for this kill (at `since`, a few seconds of slack: the loot can come just before the death is noticed).
-- An earlier drop says nothing about this corpse.
local function seenSince(itemID, since)
    local t = observedLootedItems[itemID]
    return t ~= nil and t >= (since or 0) - 3
end

local function isGuaranteedDrop(itemID, npcID, req, fromBossEvent, confirmedDropped, inInstance)
    local rate = ns.DropRate and ns.DropRate(itemID, npcID)
    if type(rate) == "number" then
        return rate >= MIN_DROP_RATE, rate
    end
    if confirmedDropped then
        return true, 100
    end
    -- Unknown drop rate: inside instances only on confirmed boss kills with 1-item drops;
    -- in the open world only 1-item drops (and verifySelfEntry still requires CanLootUnit == true).
    if (req or 1) == 1 and (fromBossEvent or not inInstance) then
        return true, nil
    end
    return false, nil
end

local function dropDisplayInfo(itemID, questID)
    local iname, ilink
    if GetItemInfo then
        local ok, n, l = pcall(GetItemInfo, itemID)
        if ok then
            if type(n) == "string" and not secret(n) and n ~= "" then iname = n end
            if type(l) == "string" and not secret(l) and l ~= "" then ilink = l end
        end
    end
    iname = iname or dbField("Item", itemID, "name") or ("#" .. tostring(itemID))
    local title = (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID))
    if secret(title) then title = nil end
    title = title or dbField("Quest", questID, "name") or ("#" .. tostring(questID))
    local icon = (GetItemIcon and GetItemIcon(itemID))
        or (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(itemID))
        or LOOT_ICON
    if secret(icon) then icon = LOOT_ICON end
    return iname, ilink, title, icon
end

local function neededSelfDrops(npcID, fromBossEvent, inInstance)
    if not npcID then return {} end
    local index = PS.index()
    local refs = index.npc[npcID]
    local out = {}
    for _, r in ipairs(refs or {}) do
        if r[3] then
            local o = (C_QuestLog.GetQuestObjectives(r[1]) or {})[r[2]]
            if o and not o.finished and not handledSince(r[3], GetTime()) then
                local seen = seenSince(r[3], GetTime())
                local ok, rate = isGuaranteedDrop(r[3], npcID, o.numRequired, fromBossEvent, seen, inInstance)
                if ok then
                    local iname, ilink, title, icon = dropDisplayInfo(r[3], r[1])
                    out[#out + 1] = {
                        item = r[3],
                        questID = r[1],
                        objIdx = r[2],
                        rate = rate,
                        at = GetTime(),
                        req = o.numRequired or 1,
                        itemName = iname,
                        itemLink = ilink,
                        title = title,
                        icon = icon,
                    }
                end
            end
        end
    end
    return out
end

local function filterActiveDrops(drops)
    local kept = {}
    for _, d in ipairs(drops or {}) do
        local inLog = not C_QuestLog.GetLogIndexForQuestID or C_QuestLog.GetLogIndexForQuestID(d.questID)
        if inLog then
            local o = (C_QuestLog.GetQuestObjectives(d.questID) or {})[d.objIdx]
            if o and not o.finished and not handledSince(d.item, d.at) then
                local iname, ilink, title, icon = dropDisplayInfo(d.item, d.questID)
                d.itemName, d.itemLink, d.title, d.icon = iname, ilink, title, icon
                kept[#kept + 1] = d
            end
        end
    end
    return kept
end

local function neededPartyDrops(npcID, fromBossEvent)
    if not npcID then return {} end
    local out = {}
    for questID, players in pairs(remote) do
        for playerName, objs in pairs(players) do
            if not isMe(playerName) and inGroup(playerName) and isMemberConnected(playerName) then
                for objIdx, po in pairs(objs) do
                    if po.typ == "i" and po.id and po.id > 0 and not done(po) and itemDropsFromNpc(po.id, npcID) then
                        local seen = seenSince(po.id, GetTime())
                        local ok, rate = isGuaranteedDrop(po.id, npcID, po.req, fromBossEvent, seen, true)
                        if ok then
                            out[#out + 1] = {
                                player = playerName,
                                questID = questID,
                                objIdx = objIdx,
                                itemID = po.id,
                                startFul = po.ful or 0,
                                rate = rate,
                                needsProof = (rate == nil),
                                looted = false,
                            }
                        end
                    end
                end
            end
        end
    end
    return out
end

function inspectSeenUnit(unit)
    if secret(unit) or not unit or not UnitExists(unit) then return nil end
    local guid = UnitGUID(unit)
    local npcID = guidNpcId(guid)
    if not npcID then return nil end
    local uname = UnitName(unit)
    if secret(uname) or type(uname) ~= "string" then uname = nil end
    local cls = UnitClassification and UnitClassification(unit)
    if secret(cls) then cls = nil end
    -- The same mob seen again (mouseover, target, its plate): its record is brought up to date, not made anew.
    local rec = seenByGuid[guid]
    if rec then
        rec.at = GetTime()
        if cls == "worldboss" then rec.isBoss = true end
        if uname and rec.name ~= uname then
            rec.name = uname
            rec.ln = normName(uname)
        end
        seenByNpc[npcID] = rec
        if rec.ln then seenByName[rec.ln] = rec end
        return rec
    end
    rec = {
        guid = guid,
        npcID = npcID,
        name = uname or dbField("Npc", npcID, "name"),
        at = GetTime(),
        isBoss = (cls == "worldboss"),
    }
    seenByGuid[guid] = rec
    seenByNpc[npcID] = rec
    if rec.name then
        rec.ln = normName(rec.name)
        if rec.ln then seenByName[rec.ln] = rec end
    end
    return rec
end

local function resolveBossByName(encName)
    local ln = normName(encName)
    if not ln then return nil, nil, nil end
    local seen = seenByName[ln]
    if seen and (GetTime() - seen.at <= SEEN_UNIT_TTL) then
        return seen.guid, seen.npcID, seen.name
    end
    if ns.EasyTankRoutes and GetInstanceInfo then
        local ok, _, _, _, _, _, _, _, instID = pcall(GetInstanceInfo)
        local route = ok and instID and ns.EasyTankRoutes[instID]
        if type(route) == "table" then
            local function matchStep(st)
                if st and st.npcID and normName(st.name) == ln then return st.npcID, st.name end
                return nil
            end
            for _, st in ipairs(route.steps or {}) do
                local id, nm = matchStep(st)
                if id then return seenByNpc[id] and seenByNpc[id].guid or nil, id, nm end
            end
            for _, br in ipairs(route.branches or {}) do
                local id, nm = matchStep(br)
                if id then return seenByNpc[id] and seenByNpc[id].guid or nil, id, nm end
            end
            for _, w in ipairs(route.wings or {}) do
                for _, st in ipairs(w.steps or {}) do
                    local id, nm = matchStep(st)
                    if id then return seenByNpc[id] and seenByNpc[id].guid or nil, id, nm end
                end
                for _, br in ipairs(w.branches or {}) do
                    local id, nm = matchStep(br)
                    if id then return seenByNpc[id] and seenByNpc[id].guid or nil, id, nm end
                end
            end
        end
    end
    local index = PS.index()
    for npcID in pairs(index.npc) do
        local nm = dbField("Npc", npcID, "name")
        if nm and normName(nm) == ln then
            return seenByNpc[npcID] and seenByNpc[npcID].guid or nil, npcID, nm
        end
    end
    for _, players in pairs(remote) do
        for _, objs in pairs(players) do
            for _, po in pairs(objs) do
                if po.typ == "i" and po.id and po.id > 0 then
                    local drops = dbField("Item", po.id, "npcDrops")
                    if type(drops) == "table" then
                        for _, npcID in ipairs(drops) do
                            local nm = dbField("Npc", npcID, "name")
                            if nm and normName(nm) == ln then
                                return seenByNpc[npcID] and seenByNpc[npcID].guid or nil, npcID, nm
                            end
                        end
                    end
                end
            end
        end
    end
    return nil, nil, nil
end

function activeSelfEntries()
    local list = {}
    local now = GetTime()
    for key, e in pairs(pendingSelf) do
        e.drops = filterActiveDrops(e.drops)
        if #e.drops == 0 or (e.expiresAt and now >= e.expiresAt) or (e.guid and lootDone[e.guid]) then
            pendingSelf[key] = nil
        elseif not e.dismissed and not dismissedKeys[key] and e.verified then
            list[#list + 1] = e
        end
    end
    table.sort(list, function(a, b) return (a.diedAt or 0) > (b.diedAt or 0) end)
    return list
end

function pushVisualUpdate()
    local active = activeSelfEntries()
    if ns.QT_UpdateLootReminder then pcall(ns.QT_UpdateLootReminder, active) end
    if lootVisualRefresh then pcall(lootVisualRefresh) end
    if ns.EasyTank and ns.EasyTank.RefreshAll then pcall(ns.EasyTank.RefreshAll, false) end
end

function stopPollIfIdle()
    if pollTicker and not next(pendingSelf) then
        pollTicker:Cancel()
        pollTicker = nil
    end
end

local function ensurePollTicker()
    if pollTicker or not (C_Timer and C_Timer.NewTicker) or not next(pendingSelf) then return end
    pollTicker = C_Timer.NewTicker(LOOT_POLL_EVERY, function()
        if not next(pendingSelf) then
            stopPollIfIdle()
            return
        end
        local changedAny = false
        local now = GetTime()
        for key, e in pairs(pendingSelf) do
            local prevCount = #e.drops
            e.drops = filterActiveDrops(e.drops)
            if #e.drops == 0 or now >= (e.expiresAt or 0) then
                pendingSelf[key] = nil
                changedAny = true
            elseif e.guid then
                local can = canPlayerLootGuid(e.guid)
                if can == false then
                    lootDone[e.guid] = true
                    pendingSelf[key] = nil
                    changedAny = true
                elseif #e.drops ~= prevCount then
                    changedAny = true
                end
            elseif #e.drops ~= prevCount then
                changedAny = true
            end
        end
        if changedAny then pushVisualUpdate() end
        stopPollIfIdle()
    end)
end

local function verifySelfEntry(key, tries)
    local e = pendingSelf[key]
    if not e then return end
    e.drops = filterActiveDrops(e.drops)
    if #e.drops == 0 or (e.guid and lootDone[e.guid]) or dismissedKeys[key] then
        pendingSelf[key] = nil
        pushVisualUpdate()
        stopPollIfIdle()
        return
    end
    if e.guid and CanLootUnit then
        local can = canPlayerLootGuid(e.guid)
        if can == nil then
            if tries < 4 then
                C_Timer.After(1.5, function() verifySelfEntry(key, tries + 1) end)
            else
                pendingSelf[key] = nil
                stopPollIfIdle()
            end
            return
        end
        if can == false then
            lootDone[e.guid] = true
            pendingSelf[key] = nil
            pushVisualUpdate()
            stopPollIfIdle()
            return
        end
    elseif e.subtle or not e.guid then
        -- Open world requires CanLootUnit confirmation; guidless dungeon bosses require a >=95% DB rate.
        local hasRate = false
        if not e.subtle then
            for _, d in ipairs(e.drops) do
                if type(d.rate) == "number" and d.rate >= MIN_DROP_RATE then
                    hasRate = true
                    break
                end
            end
        end
        if not hasRate then
            pendingSelf[key] = nil
            stopPollIfIdle()
            return
        end
    end
    if e.subtle and not e.notified then
        local now = GetTime()
        local readyAt = (e.diedAt or now) + LOOT_DELAY_OPEN
        if now < readyAt or openWorldBusy(now) then
            if now - (e.diedAt or now) >= OPEN_WAIT_MAX then
                pendingSelf[key] = nil
                stopPollIfIdle()
            else
                C_Timer.After(math.max(OPEN_RECHECK, readyAt - now), function() verifySelfEntry(key, 1) end)
            end
            return
        end
        -- The same item was already shown a moment ago (farming several mobs): do not show it again.
        for i = #e.drops, 1, -1 do
            local t = openShownAt[e.drops[i].item]
            if t and now - t < OPEN_ITEM_COOLDOWN then table.remove(e.drops, i) end
        end
        if #e.drops == 0 then
            pendingSelf[key] = nil
            stopPollIfIdle()
            return
        end
        for _, d in ipairs(e.drops) do openShownAt[d.item] = now end
        e.expiresAt = now + LOOT_EXPIRE_OPEN
    end
    e.verified = true
    if not e.notified then
        e.notified = true
        if not e.subtle then
            local first = e.drops[1]
            local L = ns.L
            -- The boss is a link: a click shows where it is (see the SetItemRef hook below).
            local boss = e.name or "?"
            if e.npcID then boss = ("|cff33ccff|Hqtpboss:%d|h[%s]|h|r"):format(e.npcID, boss) end
            DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99Monra - Quest Buddy|r: "
                .. L.QP_LOOT_REMIND_TITLE:format(first.itemName or "?") .. " — "
                .. L.QP_LOOT_REMIND_FROM:format(boss, first.title or "?"))
            if PlaySound then pcall(PlaySound, 8959, "Master") end
        end
    end
    ensurePollTicker()
    pushVisualUpdate()
end

local function recordSelfWatch(guid, npcID, name, fromBossEvent, openBoss)
    if not lootReminderOn() or not npcID then return end
    if guid and lootDone[guid] then return end
    local inInst = isLootInstance()
    if not inInst and not (guid and openBoss) then return end
    local key = guid or ("npc:" .. tostring(npcID))
    if dismissedKeys[key] then return end
    if pendingSelf[key] then
        if fromBossEvent then pendingSelf[key].fromBossEvent = true end
        return
    end
    if not inInst then
        -- Seeing the same corpse again later (after a fight, on retarget) must not start a new reminder.
        if openWatched[guid] then return end
        openWatched[guid] = true
    end
    if guid and pendingSelf["npc:" .. tostring(npcID)] then
        local old = pendingSelf["npc:" .. tostring(npcID)]
        pendingSelf["npc:" .. tostring(npcID)] = nil
        old.key, old.guid = guid, guid
        pendingSelf[guid] = old
        verifySelfEntry(guid, 1)
        return
    end
    local drops = neededSelfDrops(npcID, fromBossEvent, inInst)
    if #drops == 0 then return end
    local delay = inInst and LOOT_DELAY_INST or LOOT_DELAY_OPEN
    -- Open world: the real life starts when the card is shown (verifySelfEntry); until then it may wait.
    local expire = inInst and LOOT_EXPIRE_INST or (OPEN_WAIT_MAX + LOOT_EXPIRE_OPEN)
    pendingSelf[key] = {
        key = key,
        guid = guid,
        npcID = npcID,
        name = name or dbField("Npc", npcID, "name") or "?",
        drops = drops,
        subtle = not inInst,
        fromBossEvent = fromBossEvent and true or false,
        diedAt = GetTime(),
        expiresAt = GetTime() + expire,
        verified = false,
        notified = false,
        dismissed = false,
    }
    C_Timer.After(delay, function() verifySelfEntry(key, 1) end)
end

local function partyChatChannel()
    if not isPartyDungeon() then return nil end
    if LE_PARTY_CATEGORY_INSTANCE and IsInGroup and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
        return "INSTANCE_CHAT"
    end
    return "PARTY"
end

local function chatLocked()
    return C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() and true or false
end

local function peerJitterSeconds()
    local me = UnitName and UnitName("player") or ""
    if type(me) ~= "string" or secret(me) or me == "" then return 0.5 end
    return 0.2 + (hash(me) % 8) * 0.25
end

local function sendPartyClaim(npcID, itemID, channel)
    local send = C_ChatInfo and C_ChatInfo.SendAddonMessage or SendAddonMessage
    if not send or not channel then return end
    pcall(send, COMM_LOOT_PREFIX, ("C:%d:%d"):format(npcID or 0, itemID or 0), channel)
end

local function partyClaimKey(npcID, itemID)
    return tostring(npcID or 0) .. ":" .. tostring(itemID or 0)
end

P.onLootAddonClaim = function(text, sender)
    if type(text) ~= "string" or not sender or isMe(sender) or not inGroup(sender) then return end
    local npcID, itemID = text:match("^C:(%d+):(%d+)$")
    if npcID and itemID then
        partyClaims[npcID .. ":" .. itemID] = GetTime()
    end
end

local function checkPartyReminder(key)
    local entry = pendingParty[key]
    if not entry then return end
    if not lootPartyOn() then
        pendingParty[key] = nil
        return
    end
    local now = GetTime()
    if now - entry.diedAt > PARTY_LOCKDOWN_MAX then
        pendingParty[key] = nil
        return
    end
    if chatLocked() then
        C_Timer.After(2, function() checkPartyReminder(key) end)
        return
    end
    local channel = partyChatChannel()
    if not channel then
        pendingParty[key] = nil
        return
    end
    local byItem, itemOrder = {}, {}
    for _, c in ipairs(entry.candidates) do
        if not c.looted and not handledSince(c.itemID, entry.diedAt)
            and inGroup(c.player) and isMemberConnected(c.player) then
            local pMap = remote[c.questID]
            local objs = pMap and pMap[c.player]
            local po = objs and objs[c.objIdx]
            if po and not done(po) and (po.ful or 0) <= c.startFul then
                local confirmed = (not c.needsProof) or seenSince(c.itemID, entry.diedAt)
                if confirmed then
                    local ckey = partyClaimKey(entry.npcID, c.itemID)
                    local recentClaim = partyClaims[ckey] and (now - partyClaims[ckey] < 90)
                    local recentChat = partyChatAnnounced[ckey] and (now - partyChatAnnounced[ckey] < 90)
                    if not recentClaim and not recentChat then
                        if not byItem[c.itemID] then
                            byItem[c.itemID] = { itemID = c.itemID, questID = c.questID, players = {}, seen = {} }
                            itemOrder[#itemOrder + 1] = c.itemID
                        end
                        local display = short(c.player)
                        if not byItem[c.itemID].seen[display] then
                            byItem[c.itemID].seen[display] = true
                            table.insert(byItem[c.itemID].players, display)
                        end
                    end
                end
            end
        end
    end
    pendingParty[key] = nil
    local sendChat = SendChatMessage or (C_ChatInfo and C_ChatInfo.SendChatMessage)
    if not sendChat then return end
    for _, itemID in ipairs(itemOrder) do
        local g = byItem[itemID]
        if #g.players > 0 then
            table.sort(g.players)
            local ckey = partyClaimKey(entry.npcID, itemID)
            partyClaims[ckey] = now
            partyChatAnnounced[ckey] = now
            sendPartyClaim(entry.npcID, itemID, channel)
            local iname, ilink = dropDisplayInfo(itemID, g.questID)
            local itemText = ilink or ("[" .. iname .. "]")
            local msg = ns.L.QP_LOOT_PARTY_CHAT:format(table.concat(g.players, ", "), itemText, entry.bossName or "?")
            pcall(sendChat, msg, channel)
        end
    end
end

local function recordPartyWatch(guid, npcID, bossName, fromBossEvent)
    if not lootPartyOn() or not npcID then return end
    local key = guid or ("npc:" .. tostring(npcID))
    if pendingParty[key] then return end
    if guid and pendingParty["npc:" .. tostring(npcID)] then return end
    local cands = neededPartyDrops(npcID, fromBossEvent)
    if #cands == 0 then return end
    pendingParty[key] = {
        key = key,
        guid = guid,
        npcID = npcID,
        bossName = bossName or dbField("Npc", npcID, "name") or "?",
        diedAt = GetTime(),
        candidates = cands,
    }
    C_Timer.After(PARTY_REMIND_DELAY + peerJitterSeconds(), function()
        checkPartyReminder(key)
    end)
end

local function isRecentBossName(name)
    if not (recentBossKill and name) then return false end
    if GetTime() - recentBossKill.at > 5 then return false end
    return normName(name) == normName(recentBossKill.name)
end

local function onMobDied(guid, npcID, name, fromBossEvent, openBoss)
    if not npcID then return end
    if not fromBossEvent and isRecentBossName(name) then fromBossEvent = true end
    recordSelfWatch(guid, npcID, name, fromBossEvent, openBoss)
    recordPartyWatch(guid, npcID, name, fromBossEvent)
end

function watchDeath(unit, fromBossEvent)
    if not lootReminderOn() and not lootPartyOn() then return end
    if secret(unit) or not unit or not UnitExists(unit) then return end
    local dead = UnitIsDead(unit)
    if secret(dead) or not dead then return end
    local rec = inspectSeenUnit(unit)
    local guid = rec and rec.guid or UnitGUID(unit)
    if secret(guid) or not guid then return end
    local npcID = (rec and rec.npcID) or guidNpcId(guid)
    if not npcID then return end
    local name = (rec and rec.name) or UnitName(unit)
    if secret(name) then name = nil end
    local bossFlag = fromBossEvent or (rec and rec.isBoss) or isRecentBossName(name)
    local openBoss = not isLootInstance() and isOpenWorldBoss(unit, npcID)
    onMobDied(guid, npcID, name, bossFlag, openBoss)
end

P.onLootProgressUpdate = function()
    local now = GetTime()
    for _, entry in pairs(pendingParty) do
        for _, c in ipairs(entry.candidates) do
            if not c.looted then
                local pMap = remote[c.questID]
                local po = pMap and pMap[c.player] and pMap[c.player][c.objIdx]
                if po and (done(po) or (po.ful or 0) > c.startFul) then
                    c.looted = true
                end
            end
        end
    end
    if next(pendingSelf) then
        local changedAny = false
        for key, e in pairs(pendingSelf) do
            local prev = #e.drops
            e.drops = filterActiveDrops(e.drops)
            if #e.drops == 0 or (e.expiresAt and now >= e.expiresAt) then
                pendingSelf[key] = nil
                changedAny = true
            elseif #e.drops ~= prev then
                changedAny = true
            end
        end
        if changedAny then
            pushVisualUpdate()
            stopPollIfIdle()
        end
    end
end

function onLootOpened()
    wipe(openedLootGuids)
    if not (GetNumLootItems and GetLootSourceInfo) then return end
    for slot = 1, GetNumLootItems() do
        local guid = GetLootSourceInfo(slot)
        if not secret(guid) and guid then
            openedLootGuids[guid] = true
            local link = GetLootSlotLink and GetLootSlotLink(slot)
            local itemID = type(link) == "string" and not secret(link) and tonumber(link:match("item:(%d+)"))
            if itemID then
                observedLootedItems[itemID] = GetTime()
            end
        end
    end
end

function verifyOpenedCorpses()
    local toCheck = {}
    local openedNpc = {}
    for guid in pairs(openedLootGuids) do
        toCheck[guid] = true
        local nid = guidNpcId(guid)
        if nid then openedNpc[nid] = guid end
    end
    wipe(openedLootGuids)
    for key, e in pairs(pendingSelf) do
        if not e.guid and e.npcID and openedNpc[e.npcID] then
            local guid = openedNpc[e.npcID]
            pendingSelf[key] = nil
            e.key, e.guid = guid, guid
            pendingSelf[guid] = e
        end
    end
    for key, e in pairs(pendingSelf) do
        if e.guid and (toCheck[e.guid] or not next(toCheck)) then
            verifySelfEntry(key, 1)
        end
    end
    pushVisualUpdate()
end

function onChatLoot(msg, arg2, _, _, arg5, _, _, _, _, _, _, arg12)
    if type(msg) ~= "string" or secret(msg) then return end
    local itemID = tonumber(msg:match("|Hitem:(%d+):"))
    if not itemID then return end
    observedLootedItems[itemID] = GetTime()
    local looter
    if type(arg5) == "string" and not secret(arg5) and arg5 ~= "" then
        looter = arg5
    elseif type(arg2) == "string" and not secret(arg2) and arg2 ~= "" then
        looter = arg2
    end
    local selfLoot = (looter and isMe(looter))
        or (not secret(arg12) and arg12 and UnitGUID and arg12 == UnitGUID("player"))
    if selfLoot then
        local changedAny = false
        for key, e in pairs(pendingSelf) do
            for i = #e.drops, 1, -1 do
                if e.drops[i].item == itemID then
                    if (e.drops[i].req or 1) <= 1 then
                        table.remove(e.drops, i)
                        changedAny = true
                    end
                end
            end
            if #e.drops == 0 then
                if e.guid then lootDone[e.guid] = true end
                pendingSelf[key] = nil
                changedAny = true
            end
        end
        if changedAny then
            pushVisualUpdate()
            stopPollIfIdle()
        end
    end
    for _, entry in pairs(pendingParty) do
        for _, c in ipairs(entry.candidates) do
            if not c.looted and c.itemID == itemID then
                if looter and samePlayerName(c.player, looter) then
                    c.looted = true
                elseif not looter and msg:find(short(c.player), 1, true) then
                    c.looted = true
                end
            end
        end
    end
end

-- A loot roll started for an item: the roll decides who gets it, so it is never "left on the corpse".
function onLootRollStart(rollID)
    if secret(rollID) or not rollID then return end
    local link = GetLootRollItemLink and GetLootRollItemLink(rollID)
    local itemID = type(link) == "string" and not secret(link) and tonumber(link:match("item:(%d+)"))
    if not itemID then return end
    handledAt[itemID] = GetTime()
    pushVisualUpdate()
end

function onPartyChatMsg(msg)
    if type(msg) ~= "string" or secret(msg) then return end
    if msg:sub(1, 3) ~= "QB:" and msg:sub(1, 4) ~= "QTP:" then return end -- "QTP:": older versions
    local itemID = tonumber(msg:match("|Hitem:(%d+):"))
    if itemID then
        for _, entry in pairs(pendingParty) do
            for _, c in ipairs(entry.candidates) do
                if c.itemID == itemID then
                    partyChatAnnounced[partyClaimKey(entry.npcID, itemID)] = GetTime()
                end
            end
        end
    end
end

function scanVisibleUnits(fromBossEvent)
    watchDeath("target", fromBossEvent)
    watchDeath("mouseover", fromBossEvent)
    watchDeath("softinteract", fromBossEvent)
    if C_NamePlate and C_NamePlate.GetNamePlates then
        for _, plate in ipairs(C_NamePlate.GetNamePlates() or {}) do
            if plate and not (plate.IsForbidden and plate:IsForbidden()) then
                local u = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
                    or (plate.unitFrame and plate.unitFrame.unit)
                if not secret(u) and u then watchDeath(u, fromBossEvent) end
            end
        end
    end
end

function onBossKill(encName)
    if not isLootInstance() then return end
    if secret(encName) or type(encName) ~= "string" or encName == "" then encName = nil end
    if encName then
        recentBossKill = { name = encName, at = GetTime() }
        local guid, npcID, resolvedName = resolveBossByName(encName)
        if npcID then
            onMobDied(guid, npcID, resolvedName or encName, true)
        end
    end
    scanVisibleUnits(true)
    if C_Timer and C_Timer.After then
        C_Timer.After(0.5, function()
            if encName then
                local guid, npcID, resolvedName = resolveBossByName(encName)
                if npcID then onMobDied(guid, npcID, resolvedName or encName, true) end
            end
            scanVisibleUnits(true)
        end)
    end
end

function shouldMarkCorpse(guid, unit)
    if not lootReminderOn() then return nil end
    if secret(guid) or not guid or lootDone[guid] then return nil end
    local e = pendingSelf[guid]
    if e then
        e.drops = filterActiveDrops(e.drops)
        if #e.drops > 0 and not e.dismissed and not dismissedKeys[guid] then
            return e.drops[1], e
        end
        return nil
    end
    if not secret(unit) and unit and UnitExists and UnitExists(unit) then
        local dead = UnitIsDead(unit)
        if secret(dead) or not dead then return nil end
        local npcID = guidNpcId(guid)
        if not npcID then return nil end
        local inInst = isLootInstance()
        if not inInst and not isOpenWorldBoss(unit, npcID) then return nil end
        local drops = neededSelfDrops(npcID, false, inInst)
        if #drops > 0 and canPlayerLootGuid(guid) == true then
            return drops[1], { subtle = not inInst }
        end
    end
    return nil
end
end -- (helpers scope: their own locals stay in here; the names above are what the events below use)

local function bossAlert(npcID, name)
    if not lootReminderOn() or not isLootInstance() then return nil end
    local lname = normName(name)
    for _, e in ipairs(activeSelfEntries()) do
        if not e.subtle and ((npcID and e.npcID == npcID) or (lname and normName(e.name) == lname)) then
            return e.drops, e
        end
    end
    return nil
end

local function dismissReminder(key)
    if not key then return end
    dismissedKeys[key] = true
    local e = pendingSelf[key]
    if e then
        e.dismissed = true
        pendingSelf[key] = nil
    end
    pushVisualUpdate()
    stopPollIfIdle()
end

local function resetLootWatch()
    wipe(pendingSelf)
    wipe(pendingParty)
    wipe(lootDone)
    wipe(dismissedKeys)
    wipe(seenByGuid)
    wipe(seenByName)
    wipe(seenByNpc)
    wipe(observedLootedItems)
    wipe(handledAt)
    wipe(partyClaims)
    wipe(partyChatAnnounced)
    wipe(openedLootGuids)
    wipe(openShownAt)
    wipe(openWatched)
    combatEndedAt, lootActivityAt, lootWindowOpen = -1000, -1000, false
    recentBossKill = nil
    stopPollIfIdle()
    pushVisualUpdate()
end

ns.LootReminder = {
    Entries = activeSelfEntries,
    Dismiss = dismissReminder,
    ShouldMarkCorpse = shouldMarkCorpse,
    BossAlert = bossAlert,
    RegisterVisualRefresh = function(fn) lootVisualRefresh = fn end,
    Reset = resetLootWatch,
}

local lootEvents = CreateFrame("Frame")
lootEvents:RegisterEvent("UNIT_HEALTH")
lootEvents:RegisterEvent("NAME_PLATE_UNIT_ADDED")
lootEvents:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
lootEvents:RegisterEvent("PLAYER_TARGET_CHANGED")
lootEvents:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
lootEvents:RegisterEvent("LOOT_OPENED")
lootEvents:RegisterEvent("LOOT_CLOSED")
lootEvents:RegisterEvent("CHAT_MSG_LOOT")
lootEvents:RegisterEvent("PLAYER_ENTERING_WORLD")
lootEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
lootEvents:RegisterEvent("PLAYER_REGEN_DISABLED")
-- Chat link of the reminder ("|Hqtpboss:npcID|h"): a click shows the boss on the Dungeon Map / the world map.
if hooksecurefunc then
    pcall(hooksecurefunc, "SetItemRef", function(link)
        local id = type(link) == "string" and not secret(link) and link:match("^qtpboss:(%d+)")
        if not id then return end
        local npcID = tonumber(id)
        if ns.QT_ShowBoss then pcall(ns.QT_ShowBoss, npcID, dbField("Npc", npcID, "name")) end
    end)
end
pcall(lootEvents.RegisterEvent, lootEvents, "START_LOOT_ROLL")
pcall(lootEvents.RegisterEvent, lootEvents, "BOSS_KILL")
pcall(lootEvents.RegisterEvent, lootEvents, "ENCOUNTER_END")
pcall(lootEvents.RegisterEvent, lootEvents, "PLAYER_SOFT_INTERACT_CHANGED")
pcall(lootEvents.RegisterEvent, lootEvents, "CHAT_MSG_PARTY")
pcall(lootEvents.RegisterEvent, lootEvents, "CHAT_MSG_PARTY_LEADER")
pcall(lootEvents.RegisterEvent, lootEvents, "CHAT_MSG_INSTANCE_CHAT")
pcall(lootEvents.RegisterEvent, lootEvents, "CHAT_MSG_INSTANCE_CHAT_LEADER")
-- UNIT_HEALTH comes many times a second in a group fight, mostly for the player, party, raid and their pets: none
-- of those is a mob to loot. Each token is judged once.
local mobTokenCache = {}
local function mobToken(unit)
    if type(unit) ~= "string" or secret(unit) then return false end
    local ok = mobTokenCache[unit]
    if ok == nil then
        ok = not (unit == "player" or unit == "pet" or unit == "vehicle" or unit:find("^party") or unit:find("^raid"))
        mobTokenCache[unit] = ok
    end
    return ok
end
lootEvents:SetScript("OnEvent", function(self, event, ...)
    local perf = ns.Perf
    if perf and perf.on() then return perf.run("loot:" .. event, self.handle, self, event, ...) end
    return self.handle(self, event, ...)
end)
function lootEvents.handle(_, event, arg1, arg2, arg3, arg4, arg5, arg6, arg7, arg8, arg9, arg10, arg11, arg12)
    if event == "UNIT_HEALTH" then
        if mobToken(arg1) then watchDeath(arg1, false) end
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        if isLootInstance() then inspectSeenUnit(arg1) end
        watchDeath(arg1, false)
        if arg1 == "softinteract" and lootVisualRefresh then pcall(lootVisualRefresh) end
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        watchDeath(arg1, false)
        if arg1 == "softinteract" and lootVisualRefresh then pcall(lootVisualRefresh) end
    elseif event == "PLAYER_TARGET_CHANGED" then
        if isLootInstance() then inspectSeenUnit("target") end
        watchDeath("target", false)
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        if isLootInstance() then inspectSeenUnit("mouseover") end
        watchDeath("mouseover", false)
    elseif event == "PLAYER_SOFT_INTERACT_CHANGED" then
        if isLootInstance() then inspectSeenUnit("softinteract") end
        watchDeath("softinteract", false)
        if lootVisualRefresh then pcall(lootVisualRefresh) end
    elseif event == "BOSS_KILL" then
        onBossKill(arg2)
    elseif event == "ENCOUNTER_END" then
        if not secret(arg5) and tonumber(arg5) == 1 then
            onBossKill(arg2)
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
        combatEndedAt = GetTime()
        scanVisibleUnits(false)
    elseif event == "PLAYER_REGEN_DISABLED" then
        -- A new fight: an open-world card already shown has had its moment, take it away.
        local changedAny = false
        for key, e in pairs(pendingSelf) do
            if e.subtle and e.notified then
                pendingSelf[key] = nil
                changedAny = true
            end
        end
        if changedAny then
            pushVisualUpdate()
            stopPollIfIdle()
        end
    elseif event == "LOOT_OPENED" then
        lootWindowOpen = true
        lootActivityAt = GetTime()
        onLootOpened()
    elseif event == "LOOT_CLOSED" then
        lootWindowOpen = false
        lootActivityAt = GetTime()
        if C_Timer and C_Timer.After then
            C_Timer.After(0.25, verifyOpenedCorpses)
        else
            verifyOpenedCorpses()
        end
    elseif event == "START_LOOT_ROLL" then
        onLootRollStart(arg1)
    elseif event == "CHAT_MSG_LOOT" then
        onChatLoot(arg1, arg2, arg3, arg4, arg5, arg6, arg7, arg8, arg9, arg10, arg11, arg12)
    elseif event == "CHAT_MSG_PARTY" or event == "CHAT_MSG_PARTY_LEADER"
        or event == "CHAT_MSG_INSTANCE_CHAT" or event == "CHAT_MSG_INSTANCE_CHAT_LEADER" then
        onPartyChatMsg(arg1)
    elseif event == "PLAYER_ENTERING_WORLD" then
        resetLootWatch()
    end
end
end
