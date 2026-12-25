-- Quest Tracker Pro, tracker: Rare spotter: a needed rare or scarce quest mob in sight.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local FONT_HEAD, FONT_TEXT, FONT_TITLE, QDB, canTake, canon = S.FONT_HEAD, S.FONT_TEXT, S.FONT_TITLE, S.QDB, S.canTake, S.canon
local dbError, difficultyRGB, done, field, known, loadZones = S.dbError, S.difficultyRGB, S.done, S.field, S.known, S.loadZones
local nearbyNpcs, objectiveDone, onQuest, owned, playerPos, questieHidden = S.nearbyNpcs, S.objectiveDone, S.onQuest, S.owned, S.playerPos, S.questieHidden
local refreshPage, settings, showAlert, showDetails, toWorld, tooHard = S.refreshPage, S.settings, S.showAlert, S.showDetails, S.toWorld, S.tooHard
local zone = S.zone

---------------------------------------------------------------------------
-- Rare spotter: a mob the player needs for a quest in the log - a rare, or one with only a few spawn points -
-- shows up in the target, mouseover, focus or on a nameplate: an alert says so (once per mob, so it can be
-- targeted before it is lost). Seen the same way the escort alert sees its NPC: with enemy nameplates off the
-- mob is only noticed when it is targeted or under the mouse.
---------------------------------------------------------------------------
function C.rareSpotter()
    local SPOT_TICK = 1       -- seconds between checks
    local WANTED_TTL = 60     -- seconds the list of wanted mobs is kept when the quest log did not move
    local SPOT_ICON = "Interface/Icons/INV_Misc_Map_01"
    local wanted, wantedAt = {}, -100 -- npc ID -> { { id, name, level } } (each quest once)
    local alerted = {}        -- GUID -> time
    local buf = {}

    local function rebuild()
        wanted, wantedAt = {}, GetTime()
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            local id = info and not info.isHeader and info.questID
            if id and not info.isHidden and not C_QuestLog.IsComplete(id) then
                for _, t in ipairs(C.lookTargets(id)) do
                    if t.kind == "npc" and C.isNotable(t.id) and C.lookOpen(id, t) and not C.friendlyOnly(t.id) then
                        local list = wanted[t.id] or {}
                        local have = false
                        for _, q in ipairs(list) do
                            if q.id == id then have = true break end
                        end
                        if not have then
                            list[#list + 1] = { id = id, level = info.level or info.difficultyLevel,
                                name = info.title or field(QDB.Quest, id, "name") or ("#" .. id) }
                        end
                        wanted[t.id] = list
                    end
                end
            end
        end
    end

    -- The quests in the alert: in the quest's colour, in brackets like a link; in the chat: real links.
    local function questText(quests, chat)
        local out, seen = {}, {}
        for _, q in ipairs(quests) do
            if not seen[q.name] then
                seen[q.name] = true
                if chat and ns.QL_ChatLink then
                    out[#out + 1] = ns.QL_ChatLink(q.id, q.level, q.name)
                else
                    local r, g, b = difficultyRGB(q.level)
                    out[#out + 1] = ("|cff%02x%02x%02x[%s]|r"):format(math.floor(r * 255), math.floor(g * 255),
                        math.floor(b * 255), q.name)
                end
            end
        end
        return table.concat(out, ", ")
    end

    local function spotTick()
        if settings().rareAlert == false or not QDB or C.onTaxi() then return end
        -- Built again when the quest log moved (C.spotDirty, set by the tracker's events), else once a minute.
        if C.spotDirty or GetTime() - wantedAt > WANTED_TTL then
            C.spotDirty = nil
            rebuild()
            -- (the quest marker on nameplates follows the new list)
            if ns.PlateIcons_Refresh then ns.PlateIcons_Refresh() end
        end
        if not next(wanted) then return end
        for _, n in ipairs(nearbyNpcs(buf)) do
            local quests = wanted[n.id]
            -- A friendly NPC (a quest giver the quest also lists as an objective) is not a mob to go for.
            -- Do not call SetRaidTarget automatically: it is a protected action on modern/Forever clients and
            -- raises ADDON_ACTION_BLOCKED ("action only available to the Blizzard UI").
            local dead = known(UnitIsDead(n.unit))
            local canAttack = not UnitCanAttack or known(UnitCanAttack("player", n.unit))
            if quests and not dead and canAttack ~= false then
                local guid = known(UnitGUID(n.unit))
                local now = GetTime()
                if guid and (not alerted[guid] or now - alerted[guid] > 300) then
                    alerted[guid] = now
                    local msg = L.QT_RARE_FOUND:format(n.name)
                    local sub = L.QT_RARE_FOUND_SUB:format(questText(quests))
                        .. "\n|cff808080" .. L.QT_RARE_CLICK .. "|r"
                    local first = quests[1].id
                    showAlert(msg, SPOT_ICON, false, sub, nil, nil, function() showDetails(first) end)
                    DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99Monra - Quest Buddy|r: " .. msg .. " "
                        .. L.QT_RARE_FOUND_SUB:format(questText(quests, true)))
                    local ids = {}
                    for _, q in ipairs(quests) do ids[#ids + 1] = q.id end
                    C.spotGlow(ids)
                    if PlaySound then pcall(PlaySound, 8959) end
                end
            end
        end
    end

    -- The quest marker on nameplates (QuestProgress.lua): is this a mob we would alert about (a rare, or one with
    -- only a few spawns, that a quest in the log needs)?
    ns.QT_RareWanted = function(npcID)
        return settings().rareAlert ~= false and wanted[npcID] ~= nil
    end

    local starter = CreateFrame("Frame")
    starter:RegisterEvent("PLAYER_LOGIN")
    starter:SetScript("OnEvent", function(self)
        self:UnregisterAllEvents()
        C_Timer.NewTicker(SPOT_TICK, perfed("rare spotter", spotTick))
    end)
end
C.rareSpotter()
