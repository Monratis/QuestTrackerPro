-- Quest Tracker Pro, tracker: The tracker frame's shared state and quest item data: which item a quest uses, where and on whom.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, areaByName, canon, field, here, loadZones = S.QDB, S.areaByName, S.canon, S.field, S.here, S.loadZones
local objectiveAreas, questZone, zone = S.objectiveAreas, S.questZone, S.zone

---------------------------------------------------------------------------
-- The tracker frame
---------------------------------------------------------------------------

-- C.frame, C.head, C.scroll, C.content, C.scrollBar: made by createFrame
local lines = {}; C.used = 0

-- The overlay scroll bar: only when the quests do not fit; the thumb follows the scroll.
local function updateScrollBar()
    if not C.scrollBar then return end
    local h, total = C.scroll:GetHeight(), C.content:GetHeight()
    local maxScroll = total - h
    if not C.scroll:IsShown() or maxScroll <= 1 or h <= 8 then
        C.scrollBar:Hide()
        return
    end
    local barH = h - 4
    C.scrollBar:SetHeight(barH)
    C.scrollBar:Show()
    local thumbH = math.min(barH, math.max(20, barH * h / total))
    C.scrollBar.thumbH = thumbH
    local offset = (C.scroll:GetVerticalScroll() / maxScroll) * (barH - thumbH)
    C.scrollBar.thumb:SetHeight(thumbH)
    C.scrollBar.thumb:ClearAllPoints()
    C.scrollBar.thumb:SetPoint("TOP", C.scrollBar, "TOP", 0, -offset)
end

-- Scroll the tracker to an absolute offset (clamped) and move the thumb along. Callers move the item buttons.
local function scrollTo(value)
    local maxScroll = math.max(0, C.content:GetHeight() - C.scroll:GetHeight())
    C.scroll:SetVerticalScroll(math.min(maxScroll, math.max(0, value)))
    if C.scrollBar then C.scrollBar.lastScroll = GetTime() end
    updateScrollBar()
end

---------------------------------------------------------------------------
-- Quest items: a button beside each quest that has one, a big button (with a key binding) for the item that
-- matters now, and a "use it NOW" signal. Secure buttons are children of UIParent placed by absolute position 
-- so the tracker frame never becomes protected; they move and change only out of
-- combat. Their glow and labels are textures and font strings, free to change in combat.
---------------------------------------------------------------------------

local getCount = (C_Item and C_Item.GetItemCount) or GetItemCount
local getItemSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
local getIcon = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
local getCooldown = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown

local wants = {}        -- this render's quests with an item: { questID, item, line (nil if folded away) }
local nowState = {}     -- questID -> true while its item should be used right here
local itemButtons = {} -- (C.big: the big button, made by makeBig)
C.syncPending = false

local function owned(id)
    return id and (getCount(id) or 0) > 0
end

-- (C.talkItem, C.talkNow: used by the other Tracker/ files.)
do
-- NPCs that can be met only with an item used first (a ghost only the item shows, a dragon that talks only to one
-- of its own), for every quest turned in to them. npcID -> itemID.
local TALK_NPC_ITEM = {
    [16016] = 22115, -- Anthion Harmon (a ghost): Extra-Dimensional Ghost Revealer
    [16033] = 22115, -- Bodley (a ghost): Extra-Dimensional Ghost Revealer
    [10321] = 16787, -- Emberstrife: Amulet of Draconic Subversion
}
-- Quests whose text fits but whose item is not used by the NPC: Valadar Starsong (the invitation takes you there).
local TALK_ITEM_SKIP = { [8883] = true }

-- Whether QuestieDB knows anything to do for the quest besides turning it in.
local function hasObjectives(questID)
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) == "table" then
        for i = 1, 6 do
            if type(o[i]) == "table" and #o[i] > 0 then return true end
        end
    end
    if type(field(QDB.Quest, questID, "triggerEnd")) == "table" then return true end
    local extra = field(QDB.Quest, questID, "extraObjectives")
    return type(extra) == "table" and #extra > 0
end

-- An item to use before meeting the NPC a quest is turned in to, used near that NPC: the NPC's own item (above) once
-- the quest is ready to turn in, or, for a quest with nothing to do but meet the NPC, the item its text says to use
-- or wear first ("Use the Extra-Dimensional Ghost Revealer ... and speak with the ghost of Anthion Harmon", "wear the
-- Amulet of Draconic Subversion and speak with Emberstrife") - whether or not the log calls such a quest complete.
local talkCache = {}
function C.talkItem(questID, logIndex, complete)
    local c = talkCache[questID]
    if c == nil then
        c = false
        local by = field(QDB.Quest, questID, "finishedBy")
        local npcs = type(by) == "table" and by[1]
        if type(npcs) == "table" and #npcs > 0 and not TALK_ITEM_SKIP[questID] then
            local npcItem
            for _, npc in ipairs(npcs) do npcItem = npcItem or TALK_NPC_ITEM[npc] end
            local talkOnly = not hasObjectives(questID)
            local ids = {}
            local text = ""
            if talkOnly then
                ids[1] = field(QDB.Quest, questID, "sourceItemId")
                for _, id in ipairs(field(QDB.Quest, questID, "requiredSourceItems") or {}) do ids[#ids + 1] = id end
                text = field(QDB.Quest, questID, "objectivesText")
                if type(text) == "table" then text = table.concat(text, " ") end
                text = type(text) == "string" and text:lower() or ""
                local verb = text:find("%f[%a]use%f[%A]") or text:find("%f[%a]wear%f[%A]")
                    or text:find("%f[%a]equip%f[%A]")
                if not verb or text:find("find a use", 1, true) then ids = {} end -- "find a use for": a riddle
            end
            if npcItem or #ids > 0 then
                c = { ids = ids, npcs = npcs, npcItem = npcItem, talkOnly = talkOnly, text = text }
            end
        end
        talkCache[questID] = c
    end
    if not c then return nil end
    local function make(id)
        return { itemID = id, tex = getIcon and getIcon(id), logIndex = logIndex, talk = c.npcs }
    end
    if c.npcItem and (complete or c.talkOnly) and owned(c.npcItem) then return make(c.npcItem) end
    for _, id in ipairs(c.ids) do
        if type(id) == "number" and owned(id) and getItemSpell and getItemSpell(id) then
            local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
            name = name or (GetItemInfo and GetItemInfo(id))
            local at = type(name) == "string" and c.text:find(name:lower(), 1, true)
            -- "Use the X on 3 mosshoof coursers": used on mobs, not before meeting the NPC.
            if at and c.text:sub(at + #name, at + #name + 3) == " on " then at = nil end
            if at then return make(id) end
        end
    end
    return nil
end
end

-- The quest's usable item: Blizzard's own quest item first, then usable items from the database
-- (an item to use before meeting the quest's NPC, the item the quest gives, items needed to start it, item and
-- spell objectives).
local function questItem(questID, complete)
    local logIndex = (C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(questID))
        or (GetQuestLogIndexByID and GetQuestLogIndexByID(questID))
    if GetQuestLogSpecialItemInfo and logIndex and logIndex > 0 then
        local link, tex, _, showDone = GetQuestLogSpecialItemInfo(logIndex)
        local id = link and tonumber(link:match("item:(%d+)"))
        if id and (not complete or showDone) and owned(id) then
            return { itemID = id, tex = tex, special = true, logIndex = logIndex }
        end
    end
    local talk = C.talkItem(questID, logIndex, complete)
    if talk then return talk end
    if complete then return nil end
    local function try(id)
        if type(id) == "number" and owned(id) and getItemSpell and getItemSpell(id) then
            return { itemID = id, tex = getIcon and getIcon(id), logIndex = logIndex }
        end
    end
    local found = try(field(QDB.Quest, questID, "sourceItemId"))
    if found then return found end
    for _, id in ipairs(field(QDB.Quest, questID, "requiredSourceItems") or {}) do
        found = try(id)
        if found then return found end
    end
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) == "table" then
        for _, e in ipairs(o[6] or {}) do
            found = try(e[3])
            if found then return found end
        end
        for _, e in ipairs(o[3] or {}) do
            found = try(e[1])
            if found then
                found.fromObjective = true
                return found
            end
        end
    end
    return nil
end

-- These helpers stay in this scope (Lua allows 200 locals alive at once in a file); the names here are used further
-- down.
local known, unitName, npcIdOf, toWorld, playerPos, nearbyNpcs, isNow
do
local NEAR = 0.15           -- map percent: fallback "use it here" distance when world positions are unavailable
local NEAR_YARDS = 6        -- yards: this close to a quest spot counts as "use it here"
local PLACE_YARDS = 20      -- yards: the same for a place of PlacesData / C.PLACES (a well, a cliff: wider, and its
                            -- point is read off a guide, not a spawn)

-- Where and on what a quest's item is used: objective NPCs (the target signal) and spots on the map (objective
-- objects, the explore trigger, Questie's extra objectives). Cached; the data does not change.
local useCache = {}

local function addPoints(points, spawns)
    if type(spawns) ~= "table" then return end
    for area, coords in pairs(spawns) do
        local mapID = zone.areaToMap[area]
        if mapID and mapID ~= 0 and type(coords) == "table" then
            for _, c in ipairs(coords) do
                if #points >= 300 then return end
                if type(c) == "table" and c[1] and c[2] and c[1] >= 0 then
                    points[#points + 1] = { map = mapID, x = c[1], y = c[2] }
                end
            end
        end
    end
end

local function useData(questID)
    local d = useCache[questID]
    if d then return d end
    d = { mobGroups = {}, extraTargets = {}, extraSpots = {}, objSpots = {}, placeSpots = {}, trigger = nil,
        hasExplicitSpot = false, hasSpell = false }
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) == "table" then
        d.hasSpell = type(o[6]) == "table" and #o[6] > 0
        for _, e in ipairs(o[1] or {}) do
            if e[1] then d.mobGroups[#d.mobGroups + 1] = { npcs = { [e[1]] = true }, text = e[2] } end
        end
        for _, e in ipairs(o[5] or {}) do
            local npcs = {}
            for _, npc in ipairs(e[1] or {}) do npcs[npc] = true end
            if e[2] then npcs[e[2]] = true end
            if next(npcs) then d.mobGroups[#d.mobGroups + 1] = { npcs = npcs, text = e[3] } end
        end
        for _, e in ipairs(o[2] or {}) do
            local pts = {}
            addPoints(pts, field(QDB.Object, e[1], "spawns"))
            if #pts > 0 then d.objSpots[#d.objSpots + 1] = { points = pts, text = e[2] } end
        end
    end
    local trigger = field(QDB.Quest, questID, "triggerEnd")
    if type(trigger) == "table" then
        local pts = {}
        addPoints(pts, trigger[2])
        if #pts > 0 then
            d.trigger = { text = trigger[1], points = pts }
            d.hasExplicitSpot = true
        end
    end
    for _, e in ipairs(field(QDB.Quest, questID, "extraObjectives") or {}) do
        local pts, npcs = {}, {}
        addPoints(pts, e[1])
        if type(e[5]) == "table" then
            for _, ref in ipairs(e[5]) do
                if type(ref) == "table" then
                    if ref[1] == "monster" and ref[2] then
                        npcs[ref[2]] = true
                    elseif ref[1] == "object" and ref[2] then
                        addPoints(pts, field(QDB.Object, ref[2], "spawns"))
                    end
                end
            end
        end
        if next(npcs) then d.extraTargets[#d.extraTargets + 1] = { npcs = npcs, realIdx = e[4], text = e[3] } end
        if #pts > 0 then
            d.extraSpots[#d.extraSpots + 1] = { points = pts, realIdx = e[4], text = e[3] }
            d.hasExplicitSpot = true
        end
    end
    -- Places the database has none for (PlacesData.lua, C.PLACES first): "use the totem at the well". { points,
    -- idx (the log objective), item (the one used there, if named) }
    local places = C.PLACES and C.PLACES[questID] or (ns.PlacesData and ns.PlacesData[questID])
    if type(places) == "table" then
        for idx, pl in pairs(places) do
            local pts = {}
            if type(pl) == "table" and pl[1] and type(pl[2]) == "string" then
                for sx, sy in pl[2]:gmatch("([%d%.]+),([%d%.]+)") do
                    pts[#pts + 1] = { map = pl[1], x = tonumber(sx), y = tonumber(sy) }
                end
            end
            if #pts > 0 then
                d.placeSpots[#d.placeSpots + 1] = { points = pts, idx = idx, item = pl[3] }
            end
        end
    end
    useCache[questID] = d
    return d
end

-- The game hides some unit data from addons (a "secret" value: nameplates, units in combat). Such a value cannot be
-- split, compared or joined into text, so it counts as unknown.
function known(value)
    if (issecretvalue and issecretvalue(value)) or value == nil then return nil end
    return value
end

function unitName(unit)
    return known(UnitName(unit))
end

function npcIdOf(unit)
    local guid = known(UnitGUID(unit))
    if not guid then return nil end
    local kind, _, _, _, _, id = strsplit("-", guid)
    if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
    return nil
end

-- A map point (percent) in world yards: continent, x, y. nil where the client cannot tell (instances).
do
    local vec
    function toWorld(mapID, x, y)
        if not (C_Map.GetWorldPosFromMapPos and CreateVector2D and mapID and x and y) then return nil end
        if vec == nil then vec = CreateVector2D(0, 0) end
        local arg = vec
        if vec and vec.SetXY then
            vec:SetXY(x / 100, y / 100)
        else
            arg = CreateVector2D(x / 100, y / 100)
        end
        local ok, cont, pos = pcall(C_Map.GetWorldPosFromMapPos, mapID, arg)
        if not (ok and cont and pos) then return nil end
        local wx, wy
        if pos.GetXY then wx, wy = pos:GetXY() else wx, wy = pos.x, pos.y end
        if not wx then return nil end
        return cont, wx, wy
    end
end

-- Where the player stands: { map, x, y (percent), cont, wx, wy (world yards, when known) } or nil.
-- Passing an existing table `out` reuses it to avoid per-tick allocations.
function playerPos(out)
    if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition) then return nil end
    local mapID = C_Map.GetBestMapForUnit("player")
    if not mapID then return nil end
    local pos = C_Map.GetPlayerMapPosition(mapID, "player")
    if not pos then return nil end
    local x, y = pos:GetXY()
    if not x then return nil end
    local p = out or {}
    p.map, p.x, p.y = mapID, x * 100, y * 100
    p.cont, p.wx, p.wy = toWorld(mapID, p.x, p.y)
    return p
end

-- NPCs around the player: target, focus, mouseover and every shown nameplate. { id, name, unit } each.
-- (the unit tokens once: this runs four times a second)
local NEAR_UNITS = { "target", "focus", "mouseover" }
for i = 1, 40 do NEAR_UNITS[#NEAR_UNITS + 1] = "nameplate" .. i end
-- With a buffer `out` the entry tables are reused between calls (valid until the next call with that buffer).
-- The nameplates shown now, by their number (kept from the plate events: this runs five times a second, and most of
-- the 40 tokens are empty).
C.platesUp = {}
do
    local platesUp = C.platesUp
    local f = CreateFrame("Frame")
    f:RegisterEvent("NAME_PLATE_UNIT_ADDED")
    f:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
    f:RegisterEvent("PLAYER_ENTERING_WORLD")
    f:SetScript("OnEvent", perfed("item data events", function(_, event, unit)
        if event == "PLAYER_ENTERING_WORLD" then
            for i = 1, 40 do platesUp[i] = UnitExists("nameplate" .. i) and true or nil end
            return
        end
        local i = type(unit) == "string" and not (issecretvalue and issecretvalue(unit)) and tonumber(unit:match("^nameplate(%d+)$"))
        if i then platesUp[i] = event == "NAME_PLATE_UNIT_ADDED" or nil end
    end))
end
function nearbyNpcs(out)
    out = out or {}
    local n = 0
    for k, unit in ipairs(NEAR_UNITS) do
        -- (a plate token: only when its plate is up; k 4.. are nameplate1..40)
        if (k <= 3 or C.platesUp[k - 3]) and UnitExists(unit) and not UnitIsPlayer(unit) then
            local id = npcIdOf(unit)
            if id then
                n = n + 1
                local e = out[n]
                if not e then
                    e = {}
                    out[n] = e
                end
                e.id, e.name, e.unit = id, unitName(unit) or "?", unit
            end
        end
    end
    for i = #out, n + 1, -1 do out[i] = nil end
    return out
end

-- Whether the item reaches the unit: true / false, or nil when the client cannot tell (the item has no range of
-- its own, or the check is not allowed right now).
local itemInRange = (C_Item and C_Item.IsItemInRange) or IsItemInRange
local function itemReach(itemID, unit)
    if not itemInRange then return nil end
    local ok, r = pcall(itemInRange, itemID, unit)
    if not ok then return nil end
    r = known(r)
    if r == nil then return nil end
    return r == true or r == 1
end

-- Close to the unit when the item cannot tell: returns true, false, or nil when unknown (combat/restricted).
-- distIndex 3 = duel (~10 yd).
local function unitClose(unit, distIndex)
    if not CheckInteractDistance then return nil end
    local ok, close = pcall(CheckInteractDistance, unit, distIndex or 3)
    if not ok then return nil end
    close = known(close)
    if close == nil then return nil end
    return close == true or close == 1
end

do
local isUsableItem = (C_Item and C_Item.IsUsableItem) or IsUsableItem

local function canUseItem(itemID)
    if not isUsableItem then return nil end
    local ok, usable, noMana = pcall(isUsableItem, itemID)
    if not ok then return nil end
    usable = known(usable)
    if usable == nil then return nil end
    if usable == false and not noMana then return false end
    return usable == true
end

local function isObjDone(objs, realIdx, text)
    if not objs then return false end
    if type(realIdx) == "number" and objs[realIdx] then
        return objs[realIdx].finished == true
    end
    if type(text) == "string" and text ~= "" then
        local needle = C.lower(text)
        for _, obj in ipairs(objs) do
            if type(obj.text) == "string" and C.lower(obj.text):find(needle, 1, true) then
                return obj.finished == true
            end
        end
    end
    return false
end

local function allObjectivesDone(objs)
    if not objs or #objs == 0 then return false end
    for _, obj in ipairs(objs) do
        if not obj.finished then return false end
    end
    return true
end

local activeExplicit, activeMob, starterCache = {}, {}, {}

local function isStarterOrFinisher(questID, npcID)
    if not npcID then return false end
    local set = starterCache[questID]
    if not set then
        set = {}
        for _, key in ipairs({ "startedBy", "finishedBy" }) do
            local by = field(QDB.Quest, questID, key)
            if type(by) == "table" then
                for _, id in ipairs(by[1] or {}) do set[id] = true end
            end
        end
        starterCache[questID] = set
    end
    return set[npcID] == true
end

local function questObjectiveHere(questID, w)
    if not zone.ready then loadZones() end
    local areas = objectiveAreas(questID)
    local hasAreas = next(areas) ~= nil
    if here.area then
        if hasAreas then
            if areas[here.area] then return true end
            if here.inInstance and C.currentJournalDungeon and C.journalQuest then
                local cur = C.currentJournalDungeon()
                local entry = cur and C.journalQuest(questID)
                if entry and entry.dungeon == cur then return true end
            end
            return false
        end
        local qz = questZone(questID)
        if qz then return qz == here.area end
    end
    if here.inInstance then
        if C.currentJournalDungeon and C.journalQuest then
            local cur = C.currentJournalDungeon()
            local entry = cur and C.journalQuest(questID)
            if entry and entry.dungeon == cur then return true end
        end
        if hasAreas or questZone(questID) then return false end
    end
    local header = w and w.header
    if here.area and type(header) == "string" and header ~= "" and C_Map and C_Map.GetAreaInfo then
        local ha = areaByName(header)
        if ha and canon(ha) ~= here.area then return false end
    end
    if IsResting and IsResting() and not here.inInstance then
        local onMap = w and w.isOnMap == true
        if not onMap and header ~= here.zoneText then return false end
    end
    return true
end
C.questObjectiveHere = questObjectiveHere

local function specialTargetOk(questID, w)
    if not questObjectiveHere(questID, w) then return false end
    if not (UnitExists and UnitExists("target")) then return false end
    if UnitIsPlayer and known(UnitIsPlayer("target")) then return false end
    if UnitPlayerControlled and known(UnitPlayerControlled("target")) then return false end
    if UnitIsOtherPlayersPet and known(UnitIsOtherPlayersPet("target")) then return false end
    local tid = npcIdOf("target")
    if not tid or isStarterOrFinisher(questID, tid) then return false end
    if UnitIsFriend and known(UnitIsFriend("player", "target")) then return false end
    if C.friendlyOnly and C.friendlyOnly(tid) then return false end
    local canAttack = not UnitCanAttack or known(UnitCanAttack("player", "target"))
    local dead = UnitIsDead and known(UnitIsDead("target"))
    if not (canAttack or dead) then return false end
    local inCombat = UnitAffectingCombat and known(UnitAffectingCombat("target"))
    if inCombat and canAttack and not dead then return false end
    return true
end

do
local TALK_YARDS = 45 -- yards: this close to an NPC that must be met with an item used first (a ghost, a disguise)

-- Where the NPCs a quest is turned in to stand (their spawns), for items used before meeting them.
local talkSpots = {}
local function talkPoints(questID, npcs)
    local pts = talkSpots[questID]
    if not pts then
        pts = {}
        for _, npc in ipairs(npcs) do addPoints(pts, field(QDB.Npc, npc, "spawns")) end
        talkSpots[questID] = pts
    end
    return pts
end

-- Whether the player already has the item's effect on (the ghost sight, the disguise): by its spell, else its name.
local function itemEffectOn(itemID)
    if not (C_UnitAuras and getItemSpell) then return false end
    if C.aurasReadable and not C.aurasReadable() then return false end
    local spellName, spellID = getItemSpell(itemID)
    if spellID and C_UnitAuras.GetPlayerAuraBySpellID then
        local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, spellID)
        if ok and aura then return true end
    end
    if type(spellName) == "string" and C_UnitAuras.GetAuraDataBySpellName then
        local ok, aura = pcall(C_UnitAuras.GetAuraDataBySpellName, "player", spellName, "HELPFUL")
        if ok and aura then return true end
    end
    return false
end

-- An item to use before meeting the quest's NPC: now when the player comes near where the NPC stands and does not
-- have the item's effect on yet. Returns true, the NPC's name, the distance in yards (nil if only the map knows).
function C.talkNow(w, getPos)
    local item = w.item
    if getCooldown then
        local start, duration, enable = getCooldown(item.itemID)
        start, duration, enable = known(start), known(duration), known(enable)
        if enable ~= 0 and start and duration and duration > 1.5 and (start + duration - GetTime()) > 0.5 then
            return false
        end
    end
    if itemEffectOn(item.itemID) then return false end
    local pos = getPos()
    if not pos then return false end
    local maxYards = nowState[w.questID] and (TALK_YARDS + 10) or TALK_YARDS
    local best, onMap
    for _, p in ipairs(talkPoints(w.questID, item.talk)) do
        if p.world == nil then
            p.cont, p.wx, p.wy = toWorld(p.map, p.x, p.y)
            p.world = p.cont ~= nil
        end
        if pos.cont and p.world and p.cont == pos.cont then
            local dx, dy = p.wx - pos.wx, p.wy - pos.wy
            local d = math.sqrt(dx * dx + dy * dy)
            if d <= maxYards and (not best or d < best) then best = d end
        elseif not (pos.cont and p.world) and p.map == pos.map then
            local dx, dy = p.x - pos.x, p.y - pos.y
            if dx * dx + dy * dy < 1 then onMap = true end
        end
    end
    if not (best or onMap) then return false end
    local npc = item.talk[1]
    return true, npc and field(QDB.Npc, npc, "name"), best
end
end

-- True when the quest's item should be used right now; then the mob to use it on, or the distance to the spot.
function isNow(w, getNpcs, getPos)
    if w.keepUsed then return false end
    local item = w.item
    if item.talk then return C.talkNow(w, getPos) end
    if C_QuestLog.IsComplete and C_QuestLog.IsComplete(w.questID) then return false end
    if getCooldown then
        local start, duration, enable = getCooldown(item.itemID)
        start, duration, enable = known(start), known(duration), known(enable)
        if enable ~= 0 and start and duration and duration > 1.5 and (start + duration - GetTime()) > 0.5 then
            return false
        end
    end
    local objs = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(w.questID)
    if allObjectivesDone(objs) then return false end
    if here.inInstance and not questObjectiveHere(w.questID, w) then return false end

    local use = useData(w.questID)
    -- Passive item-collection objectives (o[3]) that happen to have a click spell should not prompt unless
    -- Questie explicitly marks where/on what to use them.
    if item.fromObjective and not (use.hasExplicitSpot or #use.extraTargets > 0 or use.hasSpell or #use.placeSpots > 0) then
        return false
    end

    local mounted = IsMounted and IsMounted()
    local usable
    local function itemUsable()
        if usable == nil then usable = canUseItem(item.itemID) end
        return usable
    end

    wipe(activeExplicit)
    wipe(activeMob)
    local hasMobTargets = false
    for _, g in ipairs(use.extraTargets) do
        if not isObjDone(objs, g.realIdx, g.text) then
            for npc in pairs(g.npcs) do
                activeExplicit[npc] = true
                hasMobTargets = true
            end
        end
    end
    if not use.hasExplicitSpot and #use.extraTargets == 0 then
        for _, g in ipairs(use.mobGroups) do
            if not isObjDone(objs, nil, g.text) then
                for npc in pairs(g.npcs) do
                    activeMob[npc] = true
                    hasMobTargets = true
                end
            end
        end
    end

    local hasSpots = #use.extraSpots > 0 or use.trigger ~= nil or (not use.hasExplicitSpot and #use.objSpots > 0)
        or #use.placeSpots > 0
    -- Blizzard's own range check: only when the target is actually close (not 30-40 yd away) and usable. It only
    -- measures range, not whether the target is the right one, so the target must be one of the quest's mobs when
    -- the quest names any; a quest used at a spot is left to the spot check below.
    local specialRange
    if item.special and item.logIndex and IsQuestLogSpecialItemInRange then
        local ok, inRange = pcall(IsQuestLogSpecialItemInRange, item.logIndex)
        if ok then specialRange = known(inRange) end
        local targetOk
        if hasMobTargets then
            local tid = npcIdOf("target")
            targetOk = tid ~= nil and (activeExplicit[tid] or activeMob[tid]) and true or false
        else
            -- Nothing known to aim at: never guess outside the quest's area or when spots exist, and never prompt
            -- on players, pets, friendly/service NPCs, quest givers, or a live mob the player is fighting.
            targetOk = not hasSpots and specialTargetOk(w.questID, w)
        end
        if targetOk and (specialRange == 1 or specialRange == true) and unitClose("target", 3) ~= false
            and (mounted or itemUsable() ~= false) then
            return true, unitName("target")
        end
    end

    -- A mob for it: require close proximity (~10 yd; never fire on distant 30-40 yd nameplates or targets).
    if hasMobTargets then
        for _, n in ipairs(getNpcs()) do
            if not (n.unit == "target" and (specialRange == 0 or specialRange == false))
                and not (mounted and n.unit:sub(1, 9) == "nameplate") then
                local isExplicit = activeExplicit[n.id]
                if isExplicit or activeMob[n.id] then
                    local close = unitClose(n.unit, 3)
                    local okClose = (n.unit == "target") and (close ~= false) or (close == true)
                    if okClose and (n.unit ~= "target" or mounted or itemUsable() ~= false) then
                        local reach = itemReach(item.itemID, n.unit)
                        if reach == true then
                            return true, n.name
                        elseif reach == nil and isExplicit and (n.unit == "target" or n.unit == "mouseover") and not known(UnitIsDead(n.unit)) and close == true then
                            return true, n.name
                        end
                    end
                end
            end
        end
    end

    local pos = hasSpots and getPos()
    if pos and (mounted or hasMobTargets or itemUsable() ~= false) then
        local maxYards = nowState[w.questID] and (NEAR_YARDS + 2) or NEAR_YARDS
        local maxYards2 = maxYards * maxYards
        local maxPct = nowState[w.questID] and (NEAR + 0.05) or NEAR
        local maxPct2 = maxPct * maxPct
        local best, bestPct
        local function checkSpotList(pts, wide)
            local lim2 = maxYards2
            if wide then
                local m = nowState[w.questID] and (PLACE_YARDS + 5) or PLACE_YARDS
                lim2 = m * m
            end
            for _, p in ipairs(pts) do
                if p.world == nil then
                    p.cont, p.wx, p.wy = toWorld(p.map, p.x, p.y)
                    p.world = p.cont ~= nil
                end
                if pos.cont and p.world and p.cont == pos.cont then
                    local dx, dy = p.wx - pos.wx, p.wy - pos.wy
                    local d2 = dx * dx + dy * dy
                    if d2 <= lim2 then
                        local d = math.sqrt(d2)
                        if not best or d < best then best = d end
                    end
                elseif not (pos.cont and p.world) and p.map == pos.map then
                    local dx, dy = p.x - pos.x, p.y - pos.y
                    if dx * dx + dy * dy < maxPct2 then bestPct = true end
                end
            end
        end
        for _, s in ipairs(use.extraSpots) do
            if not isObjDone(objs, s.realIdx, s.text) then checkSpotList(s.points) end
        end
        if use.trigger and not isObjDone(objs, nil, use.trigger.text) then
            checkSpotList(use.trigger.points)
        end
        if not use.hasExplicitSpot then
            for _, s in ipairs(use.objSpots) do
                if not isObjDone(objs, nil, s.text) then checkSpotList(s.points) end
            end
        end
        for _, s in ipairs(use.placeSpots) do
            local o = type(objs) == "table" and objs[s.idx]
            if not (o and o.finished) and (not s.item or s.item == item.itemID) then checkSpotList(s.points, true) end
        end
        if best then return true, nil, best end
        if bestPct then return true, nil, nil end
    end
    return false
end
end -- isNow
end -- (quest item helpers scope)

local function itemName(id)
    local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
    return name or (GetItemInfo and GetItemInfo(id)) or ("#" .. id)
end

-- For the Tracker/ files after this one.
S.getCooldown, S.getCount, S.getIcon, S.isNow, S.itemButtons, S.itemName = getCooldown, getCount, getIcon, isNow, itemButtons, itemName
S.known, S.lines, S.nearbyNpcs, S.nowState, S.npcIdOf, S.owned = known, lines, nearbyNpcs, nowState, npcIdOf, owned
S.playerPos, S.questItem, S.scrollTo, S.toWorld, S.unitName, S.updateScrollBar = playerPos, questItem, scrollTo, toWorld, unitName, updateScrollBar
S.wants = wants
