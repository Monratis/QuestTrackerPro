-- Quest Tracker Pro: a small movable tracker that lists the quests belonging to where the player
-- is: the open world zone, or the dungeon itself while inside one. Two sections: quests in the log that belong here
-- (with their objectives), and quests of this area the player could still pick up.
--
-- All quest data (zones, objectives, spawns, quest givers, requirements) comes from QuestieDB, a hard dependency.
-- What counts as "here" combines the two addons this mirrors:
--   * EllesmereUI's tracker: the quest log header names the current zone or instance;
--   * Questie: the quest's zone (zoneOrSort), and the areas its objectives spawn in, or its turn-in NPC when the
--     quest is complete. The player's area is read the way Questie reads it (instance ID first, then the map).
local _, ns = ...
local L = ns.L

local CONTRACT = 5          -- the QuestieDB contract this file was written against (Questie 12.16 uses 5 too)
local WIDTH, MAX_HEIGHT = 300, 460 -- defaults; resized values are saved in settings().width / maxHeight
local MIN_BODY_H = 160 -- the list area never gets smaller than this (a few quests stay readable)
local HEADER_H, PAD, LINE_GAP, OBJ_INDENT = 22, 4, 1, 12
local ITEM_SIZE, BIG_SIZE = 20, 44
local TOO_HARD = 4          -- quest levels above the player: too hard to do yet (take it, do it later)

local QDB = _G.LibQuestieDB
local dbError
if type(QDB) ~= "table" or type(QDB.Quest) ~= "table" then
    dbError = "QuestieDB is not loaded."
elseif type(QDB.RequireContract) == "function" then
    local ok, msg = QDB.RequireContract(CONTRACT)
    if not ok then dbError = msg end
end

-- One field of a QuestieDB entity, or nil (an unknown ID or field never raises here).
local function field(entity, id, key)
    if not (entity and id) then return nil end
    local ok, value = pcall(entity.Get, id, key)
    if not ok then value = nil end
    if QDB and entity == QDB.Quest then return ns.FixQuestField(id, key, value) end
    if QDB and entity == QDB.Item then return ns.FixItemField(id, key, value) end
    return value
end

local function settings()
    return ns.InitDB().quests
end

-- The look: one palette for the tracker and the details window (dark slate with a faint blue cast, gold accent;
-- green / orange / blue only for meaning: done, warning, hint), plus shared marks and sizes.
local C = {
    abandonW = 12, -- the X that abandons a quest
    bg = { 0.035, 0.04, 0.055, 0.84 }, band = { 0.075, 0.085, 0.115, 0.96 }, border = { 0.55, 0.62, 0.8, 0.16 },
    accent = { 1, 0.78, 0.28, 1 }, title = { 0.93, 0.93, 0.9 }, questTitle = { 0.93, 0.93, 0.9 },
    text = { 0.93, 0.93, 0.9 }, dim = { 0.56, 0.58, 0.64 },
    done = { 0.42, 0.88, 0.5 }, warn = { 1, 0.55, 0.25 }, info = { 0.55, 0.76, 1 }, shop = { 1, 0.76, 0.3 },
    purple = { 0.72, 0.6, 1 }, hover = { 1, 1, 1, 0.06 }, barBg = { 1, 1, 1, 0.09 }, rule = { 1, 0.78, 0.28, 0.22 },
    itemBorder = { 0, 0, 0, 1 }, headerLineAlpha = 0.45,
    chipW = 20, markW = 12,
    topGap = 2, botPad = 3,
    arrow = "Interface\\ChatFrame\\ChatFrameExpandArrow", check = "Interface\\RaidFrame\\ReadyCheck-Ready",
    fail = "Interface\\RaidFrame\\ReadyCheck-NotReady", dot = "Interface\\Buttons\\WHITE8X8",
    coin = "Interface\\MoneyFrame\\UI-GoldIcon", none = {},
    avail = "Interface\\GossipFrame\\AvailableQuestIcon", portal = "Interface\\Icons\\Spell_Arcane_PortalUndercity",
}

-- The tracker's own fonts, sized from the settings (Font objects: changing them updates every line at once).
local FONT_TEXT, FONT_TITLE, FONT_HEAD = "QTPTextFont", "QTPTitleFont", "QTPHeadFont"
local FONT_MIN, FONT_MAX = 10, 18
-- The notifications' fonts (kept in C: this file is at Lua's limit of 200 locals).
C.nfont = { title = "QTPToastTitleFont", text = "QTPToastTextFont", count = "QTPToastCountFont",
    alert = "QTPAlertFont" }
C.dfont = { title = "QTPDetailTitleFont", body = "QTPDetailBodyFont", small = "QTPDetailSmallFont" }

function C.chromeH()
    -- (C.footH: the levelling pace strip under the list, 0 while it is not shown)
    return HEADER_H + (C.topGap or 2) + (C.botPad or 3) + (C.footH or 0)
end

function C.applySize()
    local s = settings()
    local size = math.max(FONT_MIN, math.min(FONT_MAX, s.fontSize or 13))
    local hi = (C.backdrop and C.backdrop.headerInset) or 1
    PAD = (C.backdrop and C.backdrop.pad) or 4
    HEADER_H = math.max(22, size + 8)
    C.topGap = 2
    C.botPad = math.max(2, hi + 1)
    if type(s.width) == "number" then
        WIDTH = math.max(220, math.min(700, math.floor(s.width + 0.5)))
    else
        WIDTH = math.floor(196 + size * 8)
    end
    if type(s.maxHeight) == "number" then
        MAX_HEIGHT = math.max(MIN_BODY_H, math.min(1000, math.floor(s.maxHeight + 0.5)))
    else
        MAX_HEIGHT = 460
    end
end

local function applyFonts()
    if ns.Theme and ns.Theme.ApplyTo then
        ns.Theme.ApplyTo(C)
    end
    local lay = C.lay
    if lay then
        HEADER_H, PAD, LINE_GAP, OBJ_INDENT = lay.headerH, lay.pad, lay.lineGap, lay.objIndent
        C.CARD_IN = lay.cardIn
    end
    local size = math.max(FONT_MIN, math.min(FONT_MAX, settings().fontSize or 13))
    local fallbackPath, _, fallbackFlags = GameFontHighlight:GetFont()
    local path = (C.font and C.font.path) or fallbackPath
    local flags = (C.font and C.font.flags) or fallbackFlags or ""
    local shadow = C.font == nil or C.font.shadow ~= false
    local function make(name, base, s)
        local f = _G[name] or CreateFont(name)
        f:CopyFontObject(base)
        if path then
            local ok = pcall(f.SetFont, f, path, s, flags)
            if not ok and fallbackPath then
                pcall(f.SetFont, f, fallbackPath, s, flags)
            end
        end
        if shadow then
            f:SetShadowOffset(1, -1)
            f:SetShadowColor(0, 0, 0, 0.85)
        else
            f:SetShadowOffset(0, 0)
        end
    end
    make(FONT_TEXT, GameFontHighlightSmall, math.max(9, size + (lay and lay.textDelta or -2)))
    make(FONT_TITLE, GameFontHighlight, math.max(9, size + (lay and lay.titleDelta or 0)))
    make(FONT_HEAD, GameFontNormal, math.max(9, size + (lay and lay.headDelta or 1)))
    -- Notifications keep one size whatever the tracker's text size: their cards are laid out around it.
    make(C.nfont.title, GameFontHighlight, 13)
    make(C.nfont.text, GameFontHighlightSmall, 11)
    make(C.nfont.count, GameFontNormal, 14)
    make(C.nfont.alert, GameFontNormal, 15)
    make(C.dfont.title, GameFontNormal, math.max(16, size + 4))
    make(C.dfont.body, GameFontHighlight, math.max(13, size + 1))
    make(C.dfont.small, GameFontHighlightSmall, math.max(12, size))
    C.applySize()
end

function C.setBackdrop(f, bgAlpha, brd)
    if not (f and f.SetBackdrop) then return end
    local bd = C.backdrop
    if bd then
        f:SetBackdrop({
            bgFile = bd.bgFile or "Interface\\Buttons\\WHITE8X8",
            edgeFile = bd.edgeFile,
            edgeSize = bd.edgeSize or 0,
            insets = bd.insets,
        })
    else
        f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
    end
    f:SetBackdropColor(C.bg[1], C.bg[2], C.bg[3], bgAlpha ~= nil and bgAlpha or C.bg[4])
    if f.SetBackdropBorderColor and (not bd or bd.edgeFile) then
        local bc = brd or C.border
        f:SetBackdropBorderColor(bc[1], bc[2], bc[3], bc[4] or 1)
    end
end

---------------------------------------------------------------------------
-- Zones (QuestieDB support data, decoded the way Questie's ZoneDB does it)
---------------------------------------------------------------------------

local zone = {}

local loadZones
do
local function decode(source)
    return ns.DecodeTable and ns.DecodeTable(source) or {}
end

local function merged(base, override)
    local t = decode(base)
    for k, v in pairs(decode(override)) do t[k] = v end
    return t
end

function loadZones()
    if zone.ready then return end
    local data = QDB.Support and QDB.Support.Get and QDB.Support.Get("ZoneDB") or {}
    local p = type(data.private) == "table" and data.private or {}
    zone.areaToMap = merged(p.areaIdToUiMapId, p.areaIdToUiMapIdOverride)
    zone.mapToArea = merged(p.uiMapIdToAreaId, p.uiMapIdToAreaIdOverride)
    zone.parent = merged(p.subZoneToParentZone, p.subZoneToParentZoneOverride)
    zone.dungeons = type(p.dungeons) == "table" and p.dungeons or {}
    zone.instance = type(data.instanceIdToAreaId) == "table" and data.instanceIdToAreaId or {}
    -- A dungeon's other area IDs (wings, floors, the ID its quests use) all mean the dungeon.
    zone.alt = {}
    for areaId, entry in pairs(zone.dungeons) do
        if type(entry[2]) == "table" then
            for _, other in ipairs(entry[2]) do zone.alt[other] = areaId end
        end
    end
    zone.ready = true
end
end

-- The area an ID stands for: a dungeon's main ID, or the zone a sub-zone lies in.
local function canon(area)
    if not area then return nil end
    for _ = 1, 4 do
        if zone.dungeons[area] then return area end
        local up = zone.alt[area] or zone.parent[area]
        if not up or up == area then return area end
        area = up
    end
    return area
end

local areaByName
do
local nameToArea -- built on first use, C_Map.GetAreaInfo needs a loaded client
function areaByName(name)
    if not name or name == "" then return nil end
    if not nameToArea then
        nameToArea = {}
        for areaId in pairs(zone.areaToMap) do
            local n = C_Map.GetAreaInfo(areaId)
            -- Sub areas can share their zone's name; the zone has the lower ID.
            if n and (not nameToArea[n] or areaId < nameToArea[n]) then nameToArea[n] = areaId end
        end
        for areaId, entry in pairs(zone.dungeons) do
            local n = C_Map.GetAreaInfo(areaId)
            if n and not nameToArea[n] then nameToArea[n] = areaId end
            if entry[1] and not nameToArea[entry[1]] then nameToArea[entry[1]] = areaId end
        end
    end
    return nameToArea[name]
end
end

local function areaName(area)
    if not area then return GetRealZoneText() or "?" end
    local dungeon = zone.dungeons[area]
    return C_Map.GetAreaInfo(area) or (dungeon and dungeon[1]) or ("#" .. area)
end

-- Where the player is. here.area is a canonical area ID (nil if unknown).
local here = { zoneText = "" }

local function readHere()
    loadZones()
    local inInstance, instanceType = IsInInstance()
    inInstance = inInstance and true or false
    local isPvP = instanceType == "pvp" or instanceType == "arena"
    here.inInstance = inInstance
    here.instanceType = instanceType
    here.zoneText = GetRealZoneText() or ""
    here.instanceName = inInstance and GetInstanceInfo() or nil
    local area
    if inInstance then
        local instanceID = select(8, GetInstanceInfo())
        area = instanceID and zone.instance[instanceID]
        if not area then
            local byName = areaByName(here.instanceName) or areaByName(here.zoneText)
            if byName and zone.dungeons[canon(byName)] then area = byName end
        end
        if not area then
            local mapID = C_Map.GetBestMapForUnit("player")
            local mapped = mapID and zone.mapToArea[mapID]
            if mapped and zone.dungeons[canon(mapped)] then
                area = mapped
            end
        end
    else
        local mapID = C_Map.GetBestMapForUnit("player")
        local info = mapID and C_Map.GetMapInfo(mapID)
        local continent = Enum and Enum.UIMapType and Enum.UIMapType.Continent or 2
        -- Caves and dungeon entrances have no map of their own: the client reports the continent.
        if info and info.mapType and info.mapType <= continent then area = areaByName(here.zoneText) end
        area = area or (mapID and zone.mapToArea[mapID]) or areaByName(here.zoneText)
    end
    here.area = canon(area)
    here.dungeon = inInstance and not isPvP
end

---------------------------------------------------------------------------
-- Where a quest takes place (cached per quest; the data does not change)
---------------------------------------------------------------------------

-- Its helpers stay in this scope (Lua allows 200 locals alive at once in a file); these names are used further down.
local addNpc, objectiveAreas, finisherAreas, questZone, logQuestHere
do
local ITEM_SOURCES = 40     -- drop sources read per item objective
local objectiveCache, finisherCache = {}, {}

local function addSpawns(set, spawns)
    if type(spawns) ~= "table" then return end
    for area in pairs(spawns) do
        local c = canon(area)
        if c then set[c] = true end
    end
end

function addNpc(set, id)
    if not id then return end
    addSpawns(set, field(QDB.Npc, id, "spawns"))
    local z = field(QDB.Npc, id, "zoneID")
    if type(z) == "number" and z > 0 then set[canon(z)] = true end
end

local function addObject(set, id)
    if not id then return end
    addSpawns(set, field(QDB.Object, id, "spawns"))
    local z = field(QDB.Object, id, "zoneID")
    if type(z) == "number" and z > 0 then set[canon(z)] = true end
end

local function addItem(set, id)
    if not id then return end
    local npcs = field(QDB.Item, id, "npcDrops")
    if type(npcs) == "table" then
        for i = 1, math.min(#npcs, ITEM_SOURCES) do addNpc(set, npcs[i]) end
    end
    local objects = field(QDB.Item, id, "objectDrops")
    if type(objects) == "table" then
        for i = 1, math.min(#objects, ITEM_SOURCES) do addObject(set, objects[i]) end
    end
end

function objectiveAreas(questID)
    local set = objectiveCache[questID]
    if set then return set end
    set = {}
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) == "table" then
        for _, e in ipairs(o[1] or {}) do addNpc(set, e[1]) end
        for _, e in ipairs(o[2] or {}) do addObject(set, e[1]) end
        for _, e in ipairs(o[3] or {}) do addItem(set, e[1]) end
        for _, e in ipairs(o[5] or {}) do
            for _, npc in ipairs(e[1] or {}) do addNpc(set, npc) end
            addNpc(set, e[2])
        end
    end
    local trigger = field(QDB.Quest, questID, "triggerEnd")
    if type(trigger) == "table" then addSpawns(set, trigger[2]) end
    local extra = field(QDB.Quest, questID, "extraObjectives")
    if type(extra) == "table" then
        for _, e in ipairs(extra) do addSpawns(set, e[1]) end
    end
    objectiveCache[questID] = set
    return set
end

function finisherAreas(questID)
    local set = finisherCache[questID]
    if set then return set end
    set = {}
    local by = field(QDB.Quest, questID, "finishedBy")
    if type(by) == "table" then
        for _, id in ipairs(by[1] or {}) do addNpc(set, id) end
        for _, id in ipairs(by[2] or {}) do addObject(set, id) end
    end
    finisherCache[questID] = set
    return set
end

function questZone(questID)
    local z = field(QDB.Quest, questID, "zoneOrSort")
    if type(z) == "number" and z > 0 then return canon(z) end
    return nil
end

function logQuestHere(e)
    local header = e.header
    if header and header ~= "" then
        if here.inInstance then
            local matchName = (here.instanceName and here.instanceName ~= "") and here.instanceName or here.zoneText
            if matchName and matchName ~= "" and header == matchName then return true end
        elseif header == here.zoneText then
            return true
        end
    end
    local a = here.area
    if a then
        if questZone(e.id) == a then return true end
        if e.complete then
            if finisherAreas(e.id)[a] then return true end
        elseif objectiveAreas(e.id)[a] then
            return true
        end
    end
    if here.inInstance and C.currentJournalDungeon then
        local cur = C.currentJournalDungeon()
        -- (journalQuest is defined further down: through C)
        local entry = cur and C.journalQuest and C.journalQuest(e.id)
        if entry and entry.dungeon == cur then return true end
    end
    -- In the open world a quest whose objectives are on the current map counts too (Ellesmere's rule); inside an
    -- instance that flag also matches the parent zone's quests, so it is not used there.
    return not here.inInstance and e.info.isOnMap == true
end
end -- (quest areas scope)

---------------------------------------------------------------------------
-- Quests the player could pick up here
---------------------------------------------------------------------------

local index, indexState -- canonical area -> quest IDs; nil / "building" / "ready" / "failed"
local queueRender -- defined below

-- On a flight path: no notifications and no tracker work (zones fly by); one refresh once landed.
function C.onTaxi() return UnitOnTaxi and UnitOnTaxi("player") and true or false end

local buildIndex
do
local INDEX_STEP = 400      -- quests read per frame while the zone index is built
local builder = CreateFrame("Frame")
builder:Hide()

function buildIndex()
    if indexState then return end
    indexState = "building"
    loadZones()
    local clock = debugprofilestop
    local sliceStart = 0
    local BUDGET = 4
    local function maybeYield(i)
        if i % 50 ~= 0 then return end
        if clock then
            if clock() - sliceStart > BUDGET then coroutine.yield() end
        elseif i % INDEX_STEP == 0 then
            coroutine.yield()
        end
    end
    local co = coroutine.create(function()
        local result, unlocks = {}, {}
        local ids = {}
        for i, id in ipairs(QDB.Quest.GetAllIds() or {}) do ids[i] = id end
        for _, id in ipairs(ns.ExtraQuestIDs or {}) do ids[#ids + 1] = id end
        for i = 1, #ids do
            local id = ids[i]
            -- Which quests each quest opens (the reverse of their prerequisites): the chains.
            for _, key in ipairs({ "preQuestSingle", "preQuestGroup" }) do
                local pre = field(QDB.Quest, id, key)
                if type(pre) == "table" then
                    for _, p in ipairs(pre) do
                        local list = unlocks[p]
                        if not list then
                            list = {}
                            unlocks[p] = list
                        end
                        list[#list + 1] = id
                    end
                end
            end
            local z = field(QDB.Quest, id, "zoneOrSort")
            if type(z) == "number" and z > 0 then
                local c = canon(z)
                local list = result[c]
                if not list then
                    list = {}
                    result[c] = list
                end
                list[#list + 1] = id
            end
            maybeYield(i)
        end
        -- Equipment each quest rewards (items name the quests they come from).
        local rewardsOf = {}
        local items = QDB.Item.GetAllIds and QDB.Item.GetAllIds() or {}
        for i = 1, #items do
            local it = items[i]
            local cls = field(QDB.Item, it, "class")
            if cls == 2 or cls == 4 then
                local qs = field(QDB.Item, it, "questRewards")
                if type(qs) == "table" then
                    for _, q in ipairs(qs) do
                        local list = rewardsOf[q]
                        if not list then
                            list = {}
                            rewardsOf[q] = list
                        end
                        list[#list + 1] = it
                    end
                end
            end
            maybeYield(i)
        end
        index = result
        zone.unlocks = unlocks
        zone.rewardsOf = rewardsOf
    end)
    builder:SetScript("OnUpdate", function(self)
        if clock then sliceStart = clock() end
        local ok, err = coroutine.resume(co)
        if not ok then
            self:Hide()
            indexState = "failed"
            geterrorhandler()(err)
        elseif coroutine.status(co) == "dead" then
            self:Hide()
            indexState = "ready"
            if C.forgetChains then C.forgetChains() end
            queueRender(true)
        end
    end)
    builder:Show()
end
end

local raceFlag, classFlag
local turnedIn = {} -- turned in this session; the completed flag can lag behind QUEST_TURNED_IN

local function hasFlag(mask, flag)
    if not mask or mask == 0 or not flag then return true end
    return (mask % (2 * flag)) >= flag
end

-- Does the quest belong to this character's side (race mask, and the Tier 0.5 steps the database has no mask for)
-- and class? Chains must never show the other faction's variant.
function C.ownSide(id)
    local m = ns.T05Cost
    if m and m.owner then
        local faction, class = m.owner(id)
        if faction then
            local mine = UnitFactionGroup and UnitFactionGroup("player")
            if mine and faction ~= mine then return false end
            if class then
                local _, token = UnitClass("player")
                if token and class ~= token then return false end
            end
        end
    end
    if not (hasFlag(field(QDB.Quest, id, "requiredRaces"), raceFlag)
        and hasFlag(field(QDB.Quest, id, "requiredClasses"), classFlag)) then
        return false
    end
    -- Like Questie: a quest only handed out by NPCs that are friendly to the other faction is not for this side
    -- (a quest the race mask does not cover).
    local starters = field(QDB.Quest, id, "startedBy")
    local npcs = type(starters) == "table" and starters[1]
    if type(npcs) == "table" and next(npcs) and not next(starters[2] or {}) and not next(starters[3] or {}) then
        local mine = UnitFactionGroup and UnitFactionGroup("player")
        local hostile = mine == "Alliance" and "H" or mine == "Horde" and "A" or nil
        if hostile then
            for _, npc in ipairs(npcs) do
                if field(QDB.Npc, npc, "friendlyToFaction") ~= hostile then return true end
            end
            return false
        end
    end
    return true
end

function C.doneRaw(id)
    if turnedIn[id] then return true end
    return C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(id) or false
end

-- A Tier 0.5 step done under its old or new ID counts as done.
local function done(id)
    if C.doneRaw(id) then return true end
    local m = ns.T05Cost
    local same = m and m.sameStep and m.sameStep(id)
    if same then
        for _, other in ipairs(same) do
            if C.doneRaw(other) then return true end
        end
    end
    return false
end

local function onQuest(id)
    return C_QuestLog.IsOnQuest and C_QuestLog.IsOnQuest(id) or false
end

-- Questie's blacklist (removed, event and unavailable quests), when Questie is loaded.
local function questieHidden()
    local loader = _G.QuestieLoader
    if type(loader) ~= "table" or type(loader.ImportModule) ~= "function" then return nil end
    local ok, corrections = pcall(loader.ImportModule, loader, "QuestieCorrections")
    local hidden = ok and type(corrections) == "table" and corrections.hiddenQuests
    return type(hidden) == "table" and next(hidden) and hidden or nil
end

-- Too hard for the player yet: done once readyAt(questLevel) is reached.
local function tooHard(questLevel, level)
    return type(questLevel) == "number" and questLevel > 0 and questLevel - level >= TOO_HARD
end

local function readyAt(questLevel)
    return questLevel - TOO_HARD + 1
end

-- allowSkill: profession quests too (the caller checks the skill itself).
local function canTake(id, level, hidden, allowSkill)
    if onQuest(id) or done(id) then return false end
    if hidden and hidden[id] then return false end
    local Q = QDB.Quest
    if not C.ownSide(id) then return false end
    local minLevel = field(Q, id, "requiredLevel")
    if minLevel and minLevel > level then return false end
    local maxLevel = field(Q, id, "requiredMaxLevel")
    if maxLevel and maxLevel > 0 and level > maxLevel then return false end
    if not allowSkill and field(Q, id, "requiredSkill") then return false end -- profession quests: not worth guessing
    local group = field(Q, id, "preQuestGroup")
    if type(group) == "table" then
        for _, q in ipairs(group) do
            if not done(q) then return false end
        end
    end
    local single = field(Q, id, "preQuestSingle")
    if type(single) == "table" and #single > 0 then
        local any = false
        for _, q in ipairs(single) do
            if done(q) then
                any = true
                break
            end
        end
        if not any then return false end
    end
    local exclusive = field(Q, id, "exclusiveTo")
    if type(exclusive) == "table" then
        for _, q in ipairs(exclusive) do
            if done(q) or onQuest(q) then return false end
        end
    end
    local untilDone = field(Q, id, "availableUntilCompleted")
    if untilDone and done(untilDone) then return false end
    local disabledBy = field(Q, id, "disabledByQuest")
    if disabledBy and onQuest(disabledBy) then return false end
    local leadsTo = field(Q, id, "breadcrumbForQuestId")
    if leadsTo and leadsTo > 0 and (done(leadsTo) or onQuest(leadsTo)) then return false end
    -- Nobody hands it out: nothing to go and get.
    local starters = field(Q, id, "startedBy")
    if type(starters) ~= "table" then return false end
    if not (next(starters[1] or {}) or next(starters[2] or {}) or next(starters[3] or {})) then return false end
    return true
end

---------------------------------------------------------------------------
-- Actions
---------------------------------------------------------------------------

-- Share a quest of the log with the party (the game says if someone cannot take it).
function C.shareQuest(questID)
    if not questID or InCombatLockdown() then return end
    if not IsInGroup() then
        ns.say(L.QT_SHARE_NO_GROUP)
        return
    end
    local Q = C_QuestLog
    local index = Q.GetLogIndexForQuestID and Q.GetLogIndexForQuestID(questID)
        or GetQuestLogIndexByID and GetQuestLogIndexByID(questID)
    if not index or index == 0 or not QuestLogPushQuest then return end
    local prev, prevIdx = Q.GetSelectedQuest and Q.GetSelectedQuest(), GetQuestLogSelection and GetQuestLogSelection()
    if Q.SetSelectedQuest then
        Q.SetSelectedQuest(questID)
    elseif SelectQuestLogEntry then
        SelectQuestLogEntry(index)
    end
    local pushable = true
    if Q.IsPushableQuest then
        local ok, p = pcall(Q.IsPushableQuest, questID)
        if ok then pushable = p and true or false end
    elseif GetQuestLogPushable then
        pushable = GetQuestLogPushable() and true or false
    end
    if pushable then
        pcall(QuestLogPushQuest, index)
    else
        ns.say(L.QT_SHARE_CANT)
    end
    if prev and prev ~= 0 and Q.SetSelectedQuest then
        Q.SetSelectedQuest(prev)
    elseif prevIdx and prevIdx > 0 and SelectQuestLogEntry then
        SelectQuestLogEntry(prevIdx)
    end
end

-- Abandon a quest of the log, through the game's own confirmation (it names the quest items that go with it).
-- In the C table: the main chunk is at Lua's 200-locals limit.
function C.abandonQuest(questID)
    if not questID or InCombatLockdown() then return end
    local Q = C_QuestLog
    local index = Q.GetLogIndexForQuestID and Q.GetLogIndexForQuestID(questID)
        or GetQuestLogIndexByID and GetQuestLogIndexByID(questID)
    if not index or index == 0 then return end
    if not (SetAbandonQuest or Q.SetAbandonQuest) then return end
    local prev, prevIdx = Q.GetSelectedQuest and Q.GetSelectedQuest(), GetQuestLogSelection and GetQuestLogSelection()
    -- Sync both legacy quest-log selection and C_QuestLog selection: Forever may read either one.
    if SelectQuestLogEntry then SelectQuestLogEntry(index) end
    if Q.SetSelectedQuest then Q.SetSelectedQuest(questID) end
    if Q.SetAbandonQuest then Q.SetAbandonQuest() end
    if SetAbandonQuest and SetAbandonQuest ~= Q.SetAbandonQuest then SetAbandonQuest() end
    local title = (Q.GetTitleForQuestID and Q.GetTitleForQuestID(questID))
        or (GetQuestLogTitle and GetQuestLogTitle(index))
        or field(QDB.Quest, questID, "name")
    local getName = GetAbandonQuestName or Q.GetAbandonQuestName
    local abandonName = getName and getName()
    local name = (type(title) == "string" and title:match("%S")) and title
        or ((type(abandonName) == "string" and abandonName:match("%S")) and abandonName)
        or ("#" .. questID)
    local items = GetAbandonQuestItems and GetAbandonQuestItems()
    if not items and Q.GetAbandonQuestItems then
        local ok, list = pcall(Q.GetAbandonQuestItems)
        if ok and type(list) == "table" and #list > 0 then
            local names = {}
            local getItemName = (C_Item and C_Item.GetItemNameByID) or GetItemInfo
            for _, itemID in ipairs(list) do
                local n = getItemName and getItemName(itemID)
                if type(n) == "string" and n ~= "" then names[#names + 1] = n end
            end
            if #names > 0 then items = table.concat(names, ", ") end
        end
    end
    if items then
        StaticPopup_Hide("ABANDON_QUEST")
        StaticPopup_Show("ABANDON_QUEST_WITH_ITEMS", name, items)
    else
        StaticPopup_Hide("ABANDON_QUEST_WITH_ITEMS")
        StaticPopup_Show("ABANDON_QUEST", name)
    end
    -- The abandon target stays set; give the quest log its selection back.
    if prevIdx and prevIdx > 0 and SelectQuestLogEntry then
        SelectQuestLogEntry(prevIdx)
    end
    if prev and prev ~= 0 and Q.SetSelectedQuest then
        Q.SetSelectedQuest(prev)
    end
end

-- Forever: opening the quest map from addon code in combat taints it, and QuestMapFrame_OpenToQuestDetails taints it
-- for the session (see Questie's TrackerUtils:ShowQuestLog). Select the quest and let the client open the map.
-- The map opens where the next thing to do is (the nearest objective still open, or the turn-in), from QuestieDB;
-- the quest's areas are the red circles there (setupMapAreas).
local function showInLog(questID)
    if InCombatLockdown() then
        ns.say(L.QT_MAP_COMBAT)
        return
    end
    if C_QuestLog.SetSelectedQuest then C_QuestLog.SetSelectedQuest(questID) end
    local p = C.nextStep and C.nextStep(questID)
    local mapID = p and p.map
    if not mapID or mapID == 0 then mapID = GetQuestUiMapID and GetQuestUiMapID(questID) end
    if not mapID or mapID == 0 then mapID = C_Map.GetBestMapForUnit("player") end
    C.mapFocus = questID
    if C.redrawMapAreas then C.redrawMapAreas() end
    if C_Map.OpenWorldMap then
        if mapID then C_Map.OpenWorldMap(mapID) end
    elseif ToggleQuestLog then
        ToggleQuestLog()
    end
end

-- The game's link, else Questie's text format (QuestLinks.lua): Questie users get a link either way.
local function linkQuest(questID, name)
    ChatEdit_InsertLink(ns.QuestChatLink and ns.QuestChatLink(questID, name) or ("[" .. (name or questID) .. "]"))
end

---------------------------------------------------------------------------
-- Blizzard's tracker, muted while ours is on
---------------------------------------------------------------------------
-- The way EllesmereUI's custom tracker does it (EQT.MuteBlizzardTracker): Blizzard's tracker stays shown but at
-- alpha 0 and click-through. No Hide(): its OnHide relayouts the managed frame container from our code, which
-- taints it. Only the tracker's named click sinks are switched off (never by walking children), and only frames
-- that were on, so the restore cannot turn on something Blizzard left off. EnableMouse runs no script and these
-- frames are not protected, so it is taint-free and legal in combat.

local setBlizzardMuted
do
local SUB_TRACKERS = { "ScenarioObjectiveTracker", "UIWidgetObjectiveTracker", "CampaignQuestObjectiveTracker",
    "QuestObjectiveTracker", "AdventureObjectiveTracker", "AchievementObjectiveTracker",
    "MonthlyActivitiesObjectiveTracker", "ProfessionsRecipeTracker", "BonusObjectiveTracker",
    "WorldQuestObjectiveTracker", "InitiativeTasksObjectiveTracker" }

-- These two draw through the UI widget pool GameTooltip shares; touching their blocks taints it.
local function sharesWidgetPool(tracker)
    return tracker == _G.ScenarioObjectiveTracker or tracker == _G.UIWidgetObjectiveTracker
end

local mouseOffSet = setmetatable({}, { __mode = "k" }) -- frame -> 1 clicks, 2 motion, 3 both
local hookedTrackers = setmetatable({}, { __mode = "k" })
local muted, blizzardHooked, muteCombatPending = false, false, false

local function mouseOff(f)
    if not (f and f.IsMouseEnabled) or mouseOffSet[f] then return end
    if InCombatLockdown and InCombatLockdown() then
        muteCombatPending = true
        return
    end
    local mode
    if f.IsMouseClickEnabled and f.IsMouseMotionEnabled then
        mode = (f:IsMouseClickEnabled() and 1 or 0) + (f:IsMouseMotionEnabled() and 2 or 0)
    else
        mode = f:IsMouseEnabled() and 3 or 0
    end
    if mode == 0 then return end
    mouseOffSet[f] = mode
    f:EnableMouse(false)
end

local function blockMouseOff(block)
    mouseOff(block)
    mouseOff(block.HeaderButton)
    mouseOff(block.ItemButton)
    mouseOff(block.poiButton)
    if type(block.usedLines) == "table" then
        for _, line in pairs(block.usedLines) do
            if type(line) == "table" then mouseOff(line) end
        end
    end
    if type(block.addedRegions) == "table" then
        for region in pairs(block.addedRegions) do
            if type(region) == "table" then
                mouseOff(region)
                mouseOff(region.Bar)
            end
        end
    end
end

local function eachTracker(fn)
    local seen = {}
    local otf = _G.ObjectiveTrackerFrame
    local modules = otf and (otf.modules or otf.MODULES)
    if type(modules) == "table" then
        for _, t in ipairs(modules) do
            if t and not seen[t] then
                seen[t] = true
                fn(t)
            end
        end
    end
    for _, name in ipairs(SUB_TRACKERS) do
        local t = _G[name]
        if t and not seen[t] then
            seen[t] = true
            fn(t)
        end
    end
end

local function trackerMouseOff(tracker)
    if tracker.Header then mouseOff(tracker.Header.MinimizeButton) end
    if sharesWidgetPool(tracker) or type(tracker.usedBlocks) ~= "table" then return end
    for _, byTemplate in pairs(tracker.usedBlocks) do
        if type(byTemplate) == "table" then
            for _, block in pairs(byTemplate) do
                if type(block) == "table" then blockMouseOff(block) end
            end
        end
    end
end

-- Blocks Blizzard hands out while muted come through AddBlock already laid out.
local function hookTracker(tracker)
    if hookedTrackers[tracker] or sharesWidgetPool(tracker) or not tracker.AddBlock then return end
    hookedTrackers[tracker] = true
    hooksecurefunc(tracker, "AddBlock", function(_, block)
        if muted and block then blockMouseOff(block) end
    end)
    if tracker.AddObjective then
        hooksecurefunc(tracker, "AddObjective", function(_, block)
            if muted and block then blockMouseOff(block) end
        end)
    end
end

-- Classic clients have QuestWatchFrame instead of the modern ObjectiveTrackerFrame.
local function blizzardTracker()
    return _G.ObjectiveTrackerFrame or _G.QuestWatchFrame
end

function setBlizzardMuted(on)
    local otf = blizzardTracker()
    if not otf then return end
    if not on and not muted then return end
    if on and not blizzardHooked then
        blizzardHooked = true
        -- Edit Mode, managed frames and other addons set the alpha back.
        hooksecurefunc(otf, "SetAlpha", function(self, a)
            if muted and a ~= 0 then
                if InCombatLockdown and InCombatLockdown() then
                    muteCombatPending = true
                else
                    self:SetAlpha(0)
                end
            end
        end)
        local qtf = _G.QuestTimerFrame
        if qtf and qtf.SetAlpha then
            hooksecurefunc(qtf, "SetAlpha", function(self, a)
                if muted and a ~= 0 and self.GetParent and self:GetParent() ~= otf then
                    if InCombatLockdown and InCombatLockdown() then
                        muteCombatPending = true
                    else
                        self:SetAlpha(0)
                    end
                end
            end)
        end
        if otf == _G.ObjectiveTrackerFrame then
            eachTracker(hookTracker)
            if otf.AddModule then
                hooksecurefunc(otf, "AddModule", function(_, module)
                    if not module then return end
                    C_Timer.After(0, function()
                        hookTracker(module)
                        if muted then trackerMouseOff(module) end
                    end)
                end)
            end
        end
    end
    muted = on
    if InCombatLockdown and InCombatLockdown() then
        muteCombatPending = true
        return
    end
    if on then
        otf:SetAlpha(0)
        local master = otf.HeaderMenu or otf.Header
        if master then
            mouseOff(master.MinimizeButton)
            mouseOff(master.FilterButton)
        end
        if otf == _G.ObjectiveTrackerFrame then eachTracker(trackerMouseOff) else mouseOff(otf) end
        local qtf = _G.QuestTimerFrame
        if qtf then
            mouseOff(qtf)
            if qtf.GetParent and qtf:GetParent() ~= otf and qtf.SetAlpha then qtf:SetAlpha(0) end
        end
    else
        -- Restore exactly what was switched off, wherever Blizzard's pools moved those frames since.
        local inCombat = InCombatLockdown and InCombatLockdown()
        for f, mode in pairs(mouseOffSet) do
            if inCombat and f.IsProtected and f:IsProtected() then
                muteCombatPending = true
            else
                mouseOffSet[f] = nil
                if mode == 3 or not f.SetMouseClickEnabled then
                    f:EnableMouse(true)
                elseif mode == 1 then
                    pcall(f.SetMouseClickEnabled, f, true)
                else
                    pcall(f.SetMouseMotionEnabled, f, true)
                end
            end
        end
        otf:SetAlpha(1)
        local qtf = _G.QuestTimerFrame
        if qtf and qtf.GetParent and qtf:GetParent() ~= otf and qtf.SetAlpha then qtf:SetAlpha(1) end
    end
end
function C.flushBlizzardMute()
    if muteCombatPending then
        muteCombatPending = false
        setBlizzardMuted(muted)
    end
end
end -- muting

---------------------------------------------------------------------------
-- The tracker frame
---------------------------------------------------------------------------

local frame, head, scroll, content, scrollBar
local lines, used = {}, 0

-- The overlay scroll bar: only when the quests do not fit; the thumb follows the scroll.
local function updateScrollBar()
    if not scrollBar then return end
    local h, total = scroll:GetHeight(), content:GetHeight()
    local maxScroll = total - h
    if not scroll:IsShown() or maxScroll <= 1 or h <= 8 then
        scrollBar:Hide()
        return
    end
    local barH = h - 4
    scrollBar:SetHeight(barH)
    scrollBar:Show()
    local thumbH = math.min(barH, math.max(20, barH * h / total))
    scrollBar.thumbH = thumbH
    local offset = (scroll:GetVerticalScroll() / maxScroll) * (barH - thumbH)
    scrollBar.thumb:SetHeight(thumbH)
    scrollBar.thumb:ClearAllPoints()
    scrollBar.thumb:SetPoint("TOP", scrollBar, "TOP", 0, -offset)
end

-- Scroll the tracker to an absolute offset (clamped) and move the thumb along. Callers move the item buttons.
local function scrollTo(value)
    local maxScroll = math.max(0, content:GetHeight() - scroll:GetHeight())
    scroll:SetVerticalScroll(math.min(maxScroll, math.max(0, value)))
    if scrollBar then scrollBar.lastScroll = GetTime() end
    updateScrollBar()
end

---------------------------------------------------------------------------
-- Quest items: a button beside each quest that has one, a big button (with a key binding) for the item that
-- matters now, and a "use it NOW" signal. Secure buttons are children of UIParent placed by absolute position (as
-- EllesmereUI's tracker does), so the tracker frame never becomes protected; they move and change only out of
-- combat. Their glow and labels are textures and font strings, free to change in combat.
---------------------------------------------------------------------------

local getCount = (C_Item and C_Item.GetItemCount) or GetItemCount
local getItemSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
local getIcon = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
local getCooldown = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown

local wants = {}        -- this render's quests with an item: { questID, item, line (nil if folded away) }
local nowState = {}     -- questID -> true while its item should be used right here
local itemButtons, big = {}, nil
local syncPending = false

local function owned(id)
    return id and (getCount(id) or 0) > 0
end

-- (C.talkItem, C.talkNow: the main chunk is near Lua's 200 locals.)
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

-- The quest's usable item, Questie's way: Blizzard's own quest item first, then usable items from the database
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
    d = { mobGroups = {}, extraTargets = {}, extraSpots = {}, objSpots = {}, trigger = nil, hasExplicitSpot = false, hasSpell = false }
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
    useCache[questID] = d
    return d
end

-- The game hides some unit data from addons (a "secret" value: nameplates, units in combat). Such a value cannot be
-- split, compared or joined into text, so it counts as unknown.
function known(value)
    if value == nil or (issecretvalue and issecretvalue(value)) then return nil end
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
    f:SetScript("OnEvent", function(_, event, unit)
        if event == "PLAYER_ENTERING_WORLD" then
            for i = 1, 40 do platesUp[i] = UnitExists("nameplate" .. i) and true or nil end
            return
        end
        local i = type(unit) == "string" and not (issecretvalue and issecretvalue(unit)) and tonumber(unit:match("^nameplate(%d+)$"))
        if i then platesUp[i] = event == "NAME_PLATE_UNIT_ADDED" or nil end
    end)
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
    if item.fromObjective and not (use.hasExplicitSpot or #use.extraTargets > 0 or use.hasSpell) then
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
        local function checkSpotList(pts)
            for _, p in ipairs(pts) do
                if p.world == nil then
                    p.cont, p.wx, p.wy = toWorld(p.map, p.x, p.y)
                    p.world = p.cont ~= nil
                end
                if pos.cont and p.world and p.cont == pos.cont then
                    local dx, dy = p.wx - pos.wx, p.wy - pos.wy
                    local d2 = dx * dx + dy * dy
                    if d2 <= maxYards2 then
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

---------------------------------------------------------------------------
-- The alert: our own movable frame (drag it; right-click closes), shown only where something is to be done.
---------------------------------------------------------------------------

-- Its own state stays in this scope (Lua allows 200 locals alive at once in a file); these names are used further down.
local alertFrame, makePortrait, setPortrait, finisherNpc, placeAlert, makeAlert, showAlert, alertNow
do
local ALERT_AGAIN = 20      -- seconds before the same quest alerts again
local lastAlert = {}        -- questID -> when it last alerted
local ALERT_HOLD = 10        -- seconds the alert stays after the reason for it is gone
local ALERT_MAX = 45         -- it never stays longer than this

-- An NPC's face: a portrait model of the creature, on a dark square. Shown for the NPC a quest is turned in to.
local FACE_ZOOM = 0.75      -- portrait camera: 1 = the face only (odd creatures crop badly), 0 = the whole body
local FACE_DISTANCE = 1.1   -- a little further back, so heads and horns are not cut off

local function framePortrait(m)
    pcall(m.SetPortraitZoom, m, FACE_ZOOM)
    if m.SetCamDistanceScale then pcall(m.SetCamDistanceScale, m, FACE_DISTANCE) end
    if m.SetPosition then pcall(m.SetPosition, m, 0, 0, 0) end
    if m.SetFacing then pcall(m.SetFacing, m, 0) end
end

-- Faces: a flat round portrait of the creature (as the Dungeon Journal shows its bosses), drawn from its display
-- ID. The display ID: the Dungeon Journal's when it knows it, else asked once of a hidden model (the client may
-- have to fetch the creature first) and kept across sessions. Without the portrait API: a 3D model of the head.
C.facePortraits = type(SetPortraitTextureFromCreatureDisplayID) == "function"
C.faceWaiting = {} -- npc -> { host = true }
C.faceQueue = {}
function C.faceDisplayID(npc)
    local s = settings()
    local mine = type(s.faceIDs) == "table" and s.faceIDs[npc]
    if mine then return mine end
    local fdj = _G.ForeverDungeonJournal_NS
    local id = type(fdj) == "table" and type(fdj.STATIC_DISPLAY_IDS) == "table" and fdj.STATIC_DISPLAY_IDS[npc]
    if type(id) == "number" and id > 0 then return id end
    local fdb = _G.ForeverDungeonJournalDB
    id = type(fdb) == "table" and type(fdb.displayIDs) == "table" and fdb.displayIDs[npc]
    if type(id) == "number" and id > 0 then return id end
    return nil
end
-- One creature at a time on a hidden model: its display ID once loaded (3 s at most; tried again later, 5 times).
function C.faceResolveNext()
    local r = C.faceResolver
    if not r then
        r = CreateFrame("PlayerModel", nil, UIParent)
        r:SetSize(1, 1)
        r:SetPoint("CENTER")
        r:SetAlpha(0)
        r:Hide()
        C.faceResolver = r
        C.faceTries = {}
        r:SetScript("OnUpdate", function(self, elapsed)
            local npc = self.npc
            if not npc then
                self:Hide()
                return
            end
            self.elapsed = self.elapsed + elapsed
            if self.elapsed < 0.1 then return end
            local ok, id = pcall(self.GetDisplayInfo, self)
            local found = ok and type(id) == "number" and id > 0 and id ~= self.before
            if found or self.elapsed >= 3 then
                self.npc = nil
                if self.ClearModel then pcall(self.ClearModel, self) end
                if found then
                    local s = settings()
                    if type(s.faceIDs) ~= "table" then s.faceIDs = {} end
                    s.faceIDs[npc] = id
                    for host in pairs(C.faceWaiting[npc] or C.none) do
                        if host.npc == npc then host.refresh(host, true) end
                    end
                    C.faceWaiting[npc] = nil
                else
                    C.faceTries[npc] = (C.faceTries[npc] or 0) + 1
                    if C.faceTries[npc] < 5 then
                        C_Timer.After(2, function() C.faceQueue[#C.faceQueue + 1] = npc; C.faceResolveNext() end)
                    end
                end
                C.faceResolveNext()
            end
        end)
    end
    if r.npc then return end
    local npc = table.remove(C.faceQueue, 1)
    while npc and C.faceDisplayID(npc) do npc = table.remove(C.faceQueue, 1) end
    if not npc then return end
    r.npc, r.elapsed = npc, 0
    if r.ClearModel then pcall(r.ClearModel, r) end
    local ok, before = pcall(r.GetDisplayInfo, r)
    r.before = ok and before or nil
    r:Show()
    if not pcall(r.SetCreature, r, npc) then r.elapsed = 3 end
end
function C.faceWant(host, npc)
    local w = C.faceWaiting[npc]
    if not w then
        w = setmetatable({}, { __mode = "k" })
        C.faceWaiting[npc] = w
        C.faceQueue[#C.faceQueue + 1] = npc
    end
    w[host] = true
    C.faceResolveNext()
end

function makePortrait(parent, size)
    local m = CreateFrame("Frame", nil, parent)
    m:SetSize(size, size)
    m.tex = m:CreateTexture(nil, "ARTWORK")
    m.tex:SetAllPoints()
    -- No face yet (or none to be had): a dim question mark in a round frame.
    m.none = m:CreateTexture(nil, "BORDER")
    m.none:SetPoint("CENTER")
    m.none:SetSize(size * 0.62, size * 0.62)
    m.none:SetTexture("Interface/Icons/INV_Misc_QuestionMark")
    if m.none.SetDesaturated then m.none:SetDesaturated(true) end
    m.none:SetAlpha(0.5)
    if m.none.SetMask then pcall(m.none.SetMask, m.none, "Interface/CharacterFrame/TempPortraitAlphaMask") end
    -- force: a new NPC (or its display ID just found).
    local function frame(self, force)
        local npc = self.npc
        if not npc then return end
        local id = C.facePortraits and C.faceDisplayID(npc)
        if id then
            if self.model then self.model:Hide() end
            if force == true or self.shownID ~= id then
                self.shownID = id
                local ok = pcall(SetPortraitTextureFromCreatureDisplayID, self.tex, id)
                self.tex:SetShown(ok)
                self.none:SetShown(not ok)
            end
            return
        end
        self.shownID = nil
        self.tex:Hide()
        if C.facePortraits then
            self.none:Show()
            C.faceWant(self, npc)
            return
        end
        -- No portrait API: the model, framed on the head.
        self.none:Hide()
        local mod = self.model
        if not mod then
            mod = CreateFrame("PlayerModel", nil, self)
            mod:SetAllPoints()
            pcall(mod.SetScript, mod, "OnModelLoaded", framePortrait)
            self.model = mod
        end
        mod:Show()
        if force == true then
            if mod.ClearModel then mod:ClearModel() end
            pcall(mod.SetCreature, mod, npc)
            framePortrait(mod)
        end
    end
    m.refresh = frame
    return m
end

function setPortrait(m, npc)
    if m.npc == npc then return end
    m.npc = npc
    m.refresh(m, true)
end

-- The NPC a quest is turned in to (nil when it is an object).
function finisherNpc(questID)
    local by = field(QDB.Quest, questID, "finishedBy")
    return type(by) == "table" and by[1] and by[1][1] or nil
end

function placeAlert()
    local pos = settings().alertPos
    alertFrame:ClearAllPoints()
    if pos then
        alertFrame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        alertFrame:SetPoint("TOP", UIParent, "TOP", 0, -115)
    end
end

function makeAlert()
    local f = CreateFrame("Frame", "QuestTrackerProAlertFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(420, 60)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    -- Click-through, except while shown for placing: an alert in the middle of the screen must not eat clicks
    -- meant for the world, in a fight least of all.
    f:EnableMouse(false)
    f:RegisterForDrag("LeftButton")
    -- Soft top sheen + left accent bar (matches the toast cards and tracker).
    f.sheen = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    f.sheen:SetPoint("TOPLEFT", 1, -1)
    f.sheen:SetPoint("TOPRIGHT", -1, -1)
    f.sheen:SetHeight(24)
    f.sheen:SetColorTexture(1, 1, 1, 1)
    if f.sheen.SetGradient and CreateColor then
        f.sheen:SetGradient("VERTICAL", CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, 0.06))
    else
        f.sheen:SetAlpha(0.03)
    end
    f.stripe = f:CreateTexture(nil, "BORDER")
    f.stripe:SetPoint("TOPLEFT", 1, -1)
    f.stripe:SetPoint("BOTTOMLEFT", 1, 1)
    f.stripe:SetWidth(3)
    f.stripe:SetColorTexture(C.done[1], C.done[2], C.done[3], 0.95)

    f.iconFrame = f:CreateTexture(nil, "BORDER")
    f.iconFrame:SetSize(42, 42)
    f.iconFrame:SetPoint("LEFT", 11, 0)
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetSize(40, 40)
    f.icon:SetPoint("CENTER", f.iconFrame, "CENTER")
    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    f.badgeBg = f:CreateTexture(nil, "BORDER")
    f.badgeBg:SetPoint("TOPRIGHT", -10, -9)
    f.badgeBg:SetHeight(18)
    f.badgeBg:SetColorTexture(C.done[1], C.done[2], C.done[3], 0.16)
    f.badge = f:CreateFontString(nil, "OVERLAY", C.nfont.text)
    f.badge:SetPoint("CENTER", f.badgeBg, "CENTER", 0, 0)
    f.badge:SetTextColor(C.done[1], C.done[2], C.done[3])

    f.text = f:CreateFontString(nil, "OVERLAY", C.nfont.alert)
    f.text:SetJustifyH("LEFT")
    f.text:SetJustifyV("TOP")
    f.text:SetWordWrap(true)
    f.sub = f:CreateFontString(nil, "OVERLAY", C.nfont.text)
    f.sub:SetJustifyH("LEFT")
    f.sub:SetJustifyV("TOP")
    f.sub:SetWordWrap(true)
    f.sub:SetTextColor(C.dim[1], C.dim[2], C.dim[3])

    -- Distances are not shown (the player sees how far it is): kept as a no-op for its callers.
    f.updateDist = function() end
    f:SetScript("OnDragStart", function(self)
        self.held = true
        self:StartMoving()
    end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        self.held = false
        self.hideAt = GetTime() + ALERT_HOLD
        local point, _, relativePoint, x, y = self:GetPoint()
        settings().alertPos = { point, relativePoint, x, y }
    end)
    f:SetScript("OnMouseUp", function(self, mouse)
        if mouse == "RightButton" then
            self:Hide()
        elseif mouse == "LeftButton" and self.click and not self.pinned then
            local click = self.click
            self:Hide()
            click()
        end
    end)
    f:SetScript("OnHide", function(self)
        self.pinned, self.click = false, nil
        self:EnableMouse(false)
    end)
    -- Fades out after a few seconds; not while dragged or shown for placing.
    f:SetScript("OnUpdate", function(self)
        if self.held or self.pinned then
            self:SetAlpha(1)
            return
        end
        local t = GetTime()
        -- A clickable alert stays while the mouse is on it.
        if self.click and self:IsMouseOver() then self.hideAt = math.max(self.hideAt, t + 1) end
        -- Stays while the item is still to be used right here.
        if self.questID and nowState[self.questID] and t - self.shownAt < ALERT_MAX then
            self.hideAt = math.max(self.hideAt, t + 3)
        end
        local left = self.hideAt - t
        if left <= 0 then
            self:Hide()
        else
            local a = math.min(1, left)
            if math.abs(self:GetAlpha() - a) > 0.002 then self:SetAlpha(a) end
        end
    end)
    f:Hide()
    alertFrame = f
    function C.skinAlert()
        if not alertFrame then return end
        local c = alertFrame.questID and C.done or C.accent
        local hi = (C.backdrop and C.backdrop.headerInset) or 1
        C.setBackdrop(alertFrame, math.max(0.88, C.bg[4] or 0.94), { c[1], c[2], c[3], 0.55 })
        alertFrame.sheen:ClearAllPoints()
        alertFrame.sheen:SetPoint("TOPLEFT", hi, -hi)
        alertFrame.sheen:SetPoint("TOPRIGHT", -hi, -hi)
        alertFrame.stripe:ClearAllPoints()
        alertFrame.stripe:SetPoint("TOPLEFT", hi, -hi)
        alertFrame.stripe:SetPoint("BOTTOMLEFT", hi, hi)
        alertFrame.stripe:SetColorTexture(c[1], c[2], c[3], 0.95)
        alertFrame.iconFrame:ClearAllPoints()
        alertFrame.iconFrame:SetPoint("LEFT", 10 + hi, 0)
        alertFrame.iconFrame:SetColorTexture(c[1], c[2], c[3], 0.85)
        alertFrame.badgeBg:ClearAllPoints()
        alertFrame.badgeBg:SetPoint("TOPRIGHT", -(9 + hi), -(8 + hi))
        alertFrame.badgeBg:SetColorTexture(C.done[1], C.done[2], C.done[3], 0.16)
        alertFrame.badge:SetTextColor(C.done[1], C.done[2], C.done[3])
        alertFrame.text:SetTextColor(c[1], c[2], c[3])
        alertFrame.sub:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
    end
    C.skinAlert()
    placeAlert()
end

-- pinned: stays until right-clicked (used to place it). sub: a second, smaller line. questID: the alert stays
-- while that quest's item is still to be used right here. dist: yards shown in a top-right badge.
-- click: a function run on a left click (the alert then takes the mouse while shown).
function showAlert(msg, icon, pinned, sub, questID, dist, click)
    if not alertFrame or (not pinned and C.onTaxi()) then return end
    local f = alertFrame
    local hi = (C.backdrop and C.backdrop.headerInset) or 1
    local w = f:GetWidth() or 420
    local c = questID and C.done or C.accent
    if f.SetBackdropBorderColor then f:SetBackdropBorderColor(c[1], c[2], c[3], 0.55) end
    f.stripe:SetColorTexture(c[1], c[2], c[3], 0.95)
    f.iconFrame:SetColorTexture(c[1], c[2], c[3], 0.85)
    -- icon: a texture, or { npc = id } for the NPC's face in place of an icon.
    local face = type(icon) == "table" and icon.npc or nil
    -- The coloured square frames an item icon only: a face is round, and the square showed in its corners.
    f.iconFrame:SetShown(icon ~= nil and not face)
    f.icon:SetShown(icon ~= nil and not face)
    if icon and not face then f.icon:SetTexture(icon) end
    if face then
        if not f.portrait then
            f.portrait = makePortrait(f, 42)
            f.portrait:SetPoint("CENTER", f.iconFrame, "CENTER")
        end
        f.portrait:Show()
        setPortrait(f.portrait, face)
        f.portrait.refresh(f.portrait, true)
    elseif f.portrait then
        f.portrait:Hide()
    end

    f.badgeBg:Hide()
    f.badge:Hide()
    local badgeW = 0

    local leftX = icon and (61 + hi) or (13 + hi)
    local textW = math.max(120, w - leftX - (11 + hi) - badgeW)
    local subW = math.max(120, w - leftX - (11 + hi))
    f.text:SetTextColor(c[1], c[2], c[3])
    f.text:SetWidth(textW)
    f.text:SetText(msg or "")
    local th = math.ceil(f.text:GetStringHeight())
    local sh = 0
    if sub and sub ~= "" then
        f.sub:SetWidth(subW)
        f.sub:SetText(sub)
        f.sub:Show()
        sh = math.ceil(f.sub:GetStringHeight()) + 4
    else
        f.sub:SetText("")
        f.sub:Hide()
    end
    local totalH = th + sh
    local minH = icon and 60 or 38
    local frameH = math.max(minH, totalH + 20)
    local topPad = math.max(10, math.floor((frameH - totalH) / 2))
    f:SetHeight(frameH)
    f.text:ClearAllPoints()
    f.text:SetPoint("TOPLEFT", f, "TOPLEFT", leftX, -topPad)
    f.sub:ClearAllPoints()
    f.sub:SetPoint("TOPLEFT", f.text, "BOTTOMLEFT", 0, -4)

    f.questID = questID
    f.shownAt = GetTime()
    f.hideAt = GetTime() + ALERT_HOLD
    f.pinned = pinned
    f.click = click
    f:EnableMouse((pinned or click) and true or false)
    f:SetAlpha(1)
    f:Show()
    if not pinned then PlaySound((SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959, "Master") end
end

function alertNow(w, mob, dist)
    if not settings().itemAlert then return end
    local t = GetTime()
    if lastAlert[w.questID] and t - lastAlert[w.questID] < ALERT_AGAIN then return end
    lastAlert[w.questID] = t
    local name = itemName(w.item.itemID)
    local msg
    if w.item.talk then
        msg = mob and L.QT_USE_TALK:format(name, mob) or L.QT_USE_HERE:format(name)
    else
        msg = mob and L.QT_USE_ON:format(name, mob) or L.QT_USE_HERE:format(name)
    end
    local sub = (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(w.questID)) or ("#" .. w.questID)
    showAlert(msg, w.item.tex or (getIcon and getIcon(w.item.itemID)), false, sub, w.questID, dist)
end
end -- (alert scope)

---------------------------------------------------------------------------
-- Toasts: small notes under the alert (moves with it) - a quest item picked up, an objective done, a quest ready
-- to turn in, something to buy in this town for a quest elsewhere. Click-through, fade on their own.
---------------------------------------------------------------------------

local toast, makeToasts, queueProgress
local progressQuiet = 0        -- GetTime() before which changes are only recorded (log still loading)
do
local TOAST_ROWS, TOAST_HOLD, TOAST_W, TOAST_H, TOAST_GAP = 5, 8, 340, 52, 6
local TOAST_HOLD_LOOT = 11  -- a quest item picked up stays a bit longer
local TOAST_PIC = 34        -- the picture's size
local TOAST_PAD = 8         -- space above and under a card's content
local TOAST_BAR_H, TOAST_BAR_GAP = 3, 6
local TOAST_GAIN_W = 30     -- room kept for the "+N" left of the count
local SLIDE, FADE, BAR_TWEEN, GAIN_TIME = 0.22, 0.9, 0.45, 1.8
local toastFrame
local toasts = {} -- newest first: { key, title, sub, right, frac, icon, color, at, flash, hold, gain, fromFrac }

local function holdOf(e) return e.hold or TOAST_HOLD end

local function placeToasts()
    if not toastFrame then return end
    local pos = settings().toastPos
    toastFrame:ClearAllPoints()
    if pos then
        toastFrame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        local wwt = _G.WhoWonThatAPI
        local wwtShown = type(wwt) == "table" and type(wwt.IsSummaryButtonShown) == "function" and wwt.IsSummaryButtonShown()
        toastFrame:SetPoint("TOP", UIParent, "TOP", 0, wwtShown and -78 or -72)
    end
end
C.repositionToasts = placeToasts
C.hasToast = function() return toastFrame ~= nil end
C.isToastShown = function() return toastFrame ~= nil and toastFrame:IsShown() == true end

-- A card's layout, worked out once per notification (not every frame): the picture on the left, the title on the
-- first line with the count (and the "+N" and the check) in a column of its own to its right, the quest under it,
-- and the progress bar under both. The card is as tall as its text needs, so nothing runs into anything else.
local function layoutRow(row, e)
    row.entry = e
    local c = e.color or C.accent
    local look = e.npc and "npc" or (e.icon and "icon" or "plain")
    local pic = look ~= "plain"
    row.frame:SetShown(pic)
    row.icon:SetShown(look == "icon")
    row.face:SetShown(look == "npc")
    if e.npc then
        setPortrait(row.face, e.npc)
    elseif e.icon then
        row.icon:SetTexture(e.icon)
    end
    -- The coloured square frames an item icon only: a face is round and the square showed in its corners
    -- (the frame stays as the face's anchor, just clear).
    row.frame:SetColorTexture(c[1], c[2], c[3], look == "npc" and 0 or 0.85)
    row.stripe:SetColorTexture(c[1], c[2], c[3], 0.95)
    row.bar:SetColorTexture(c[1], c[2], c[3], 0.95)

    local hi = (C.backdrop and C.backdrop.headerInset) or 1
    local left = pic and (11 + hi + TOAST_PIC + 2 + 10) or (13 + hi)
    local rightPad = 11 + hi
    local textW = TOAST_W - left - rightPad

    -- The right column: count, check, and room for the rising "+N" left of the count.
    local right = e.right or ""
    row.right:SetText(right)
    row.right:SetTextColor(c[1], c[2], c[3])
    local rw = right ~= "" and math.ceil(row.right:GetStringWidth()) or 0
    if e.done then rw = rw + (rw > 0 and 4 or 0) + 15 end
    if e.gain then rw = rw + TOAST_GAIN_W end
    row.title:SetWidth(math.max(60, textW - (rw > 0 and rw + 10 or 0)))
    row.title:SetText(e.title or "")
    local sub = e.sub or ""
    row.sub:SetWidth(textW)
    row.sub:SetText(sub)
    row.sub:SetShown(sub ~= "")

    local th = math.ceil(row.title:GetStringHeight())
    local sh = sub ~= "" and (math.ceil(row.sub:GetStringHeight()) + 3) or 0
    local bh = e.frac and (TOAST_BAR_GAP + TOAST_BAR_H) or 0
    local textH = th + sh + bh
    local h = math.max(pic and (TOAST_PIC + 2 + 2 * TOAST_PAD) or 0, textH + 2 * TOAST_PAD)
    row._h = h
    row:SetHeight(h)
    row.sheen:SetHeight(math.floor(h / 2))
    local top = math.floor((h - textH) / 2)

    row.title:ClearAllPoints()
    row.title:SetPoint("TOPLEFT", row, "TOPLEFT", left, -top)
    row.sub:ClearAllPoints()
    row.sub:SetPoint("TOPLEFT", row.title, "BOTTOMLEFT", 0, -3)
    -- Count and check sit on the title's line, at the right edge.
    local mid = -(top + math.floor(th / 2))
    row.check:ClearAllPoints()
    row.check:SetPoint("RIGHT", row, "TOPRIGHT", -(9 + hi), mid)
    row.check:SetShown(e.done and true or false)
    row.right:ClearAllPoints()
    row.right:SetPoint("RIGHT", row, "TOPRIGHT", -(e.done and (28 + hi) or (9 + hi)), mid)

    row.barBg:ClearAllPoints()
    row.barBg:SetShown(e.frac ~= nil)
    row.bar:SetShown(false)
    if e.frac then
        row.barBg:SetPoint("TOPLEFT", row, "TOPLEFT", left, -(top + th + sh + TOAST_BAR_GAP))
        row.barBg:SetWidth(textW)
    end
    row.barW = textW
end

-- Every frame: only what moves - the bar, the "+N", sliding in, fading out and the flash.
local function paintRow(row, e, t)
    if row.entry ~= e then layoutRow(row, e) end
    local age = t - e.at
    if e.frac then
        -- The bar grows from where it was to the new count.
        local f = math.max(0, math.min(1, e.frac))
        if e.fromFrac and age < BAR_TWEEN then
            local p = age / BAR_TWEEN
            p = 1 - (1 - p) * (1 - p)
            f = e.fromFrac + (f - e.fromFrac) * p
        end
        row.bar:SetShown(f > 0)
        row.bar:SetWidth(math.max(1, (row.barW or 1) * f))
    end
    -- "+2" left of the count (in room kept for it), rising and fading.
    if e.gain and e.gain > 0 and age < GAIN_TIME then
        local p = age / GAIN_TIME
        if row._gainShown ~= e.gain then
            row._gainShown = e.gain
            row.gain:SetText("+" .. e.gain)
            row.gain:SetTextColor(C.done[1], C.done[2], C.done[3])
        end
        row.gain:ClearAllPoints()
        row.gain:SetPoint("RIGHT", row.right, "LEFT", -5, p * 5)
        row.gain:SetAlpha(p < 0.6 and 1 or (1 - (p - 0.6) / 0.4))
        row.gain:Show()
    else
        row._gainShown = nil
        row.gain:Hide()
    end
    -- Slide in from the right and fade in; fade out at the end; a fresh pick-up on the same card flashes it.
    local a, dx = 1, 0
    if e.slide and age < SLIDE then
        local p = age / SLIDE
        a = p
        dx = (1 - p) * (1 - p) * 24
    end
    local left = holdOf(e) - age
    if not e.pinned and left < FADE then a = math.max(0, left / FADE) end
    row:SetAlpha(a)
    row.offset = dx
    local glow = math.max(0, 1 - (t - (e.flash or e.at)) / (e.flash and 0.45 or 0.6))
    row.glow:SetAlpha(glow * (e.flash and 0.35 or 0.18))
end

-- How far down the cards may reach: not over the item alert when it shows under them (it matters more); cards
-- that do not fit wait until it is gone.
local function roomAboveAlert()
    local a = alertFrame
    if not (a and a:IsShown()) then return nil end
    local tt, at, ab = toastFrame:GetTop(), a:GetTop(), a:GetBottom()
    local tl, tr, al, ar = toastFrame:GetLeft(), toastFrame:GetRight(), a:GetLeft(), a:GetRight()
    if not (tt and at and ab and tl and tr and al and ar) then return nil end
    if al >= tr or ar <= tl or ab >= tt then return nil end -- beside it, or above the cards
    return math.max(0, tt - at - TOAST_GAP)
end

local function layoutToasts()
    local t = GetTime()
    for i = #toasts, 1, -1 do
        local e = toasts[i]
        if not e.pinned and not e.waiting and t - e.at > holdOf(e) then table.remove(toasts, i) end
    end
    local room = roomAboveAlert()
    local y, full = 0, false
    for i, row in ipairs(toastFrame.rows) do
        local e = toasts[i]
        if e and full then
            -- Kept back by the alert: its time starts when it shows.
            e.waiting = true
            row._px, row._py = nil, nil
            row:Hide()
        elseif e then
            paintRow(row, e, t)
            local h = row._h or row:GetHeight()
            if room and y + h > room then
                full = true
                e.waiting = true
                row._px, row._py = nil, nil
                row:Hide()
            else
                if e.waiting then
                    e.waiting = nil
                    e.at, e.slide, e.flash = t, true, nil
                    paintRow(row, e, t)
                end
                local ox = row.offset or 0
                if row._px ~= ox or row._py ~= y then
                    row._px, row._py = ox, y
                    row:ClearAllPoints()
                    row:SetPoint("TOP", toastFrame, "TOP", ox, -y)
                end
                row:Show()
                y = y + h + TOAST_GAP
            end
        else
            row._px, row._py = nil, nil
            row:Hide()
        end
    end
    if #toasts == 0 then toastFrame:Hide() end
end

function makeToasts()
    local f = CreateFrame("Frame", "QuestTrackerProToastFrame", UIParent)
    f:SetSize(TOAST_W, TOAST_H)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(false)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relativePoint, x, y = self:GetPoint()
        settings().toastPos = { point, relativePoint, x, y }
    end)
    f:SetScript("OnMouseUp", function(self, mouse)
        if mouse ~= "RightButton" then return end
        for i = #toasts, 1, -1 do
            if toasts[i].pinned then table.remove(toasts, i) end
        end
        self:EnableMouse(false)
        layoutToasts()
    end)
    f.rows = {}
    for i = 1, TOAST_ROWS do
        local r = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate" or nil)
        r:SetSize(TOAST_W, TOAST_H)
        r:EnableMouse(false)
        if r.SetBackdrop then
            r:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
            r:SetBackdropColor(C.bg[1], C.bg[2], C.bg[3], 0.93)
            r:SetBackdropBorderColor(C.border[1], C.border[2], C.border[3], 0.35)
        end
        -- A soft light from the top edge, so the card is not a flat slab.
        local sheen = r:CreateTexture(nil, "BACKGROUND", nil, 1)
        r.sheen = sheen
        sheen:SetPoint("TOPLEFT", 1, -1)
        sheen:SetPoint("TOPRIGHT", -1, -1)
        sheen:SetHeight(TOAST_H / 2)
        sheen:SetColorTexture(1, 1, 1, 1)
        if sheen.SetGradient and CreateColor then
            sheen:SetGradient("VERTICAL", CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, 0.05))
        else
            sheen:SetAlpha(0.03)
        end
        -- An accent bar down the left edge in the toast's color (as on the alert).
        r.stripe = r:CreateTexture(nil, "BORDER")
        r.stripe:SetPoint("TOPLEFT", 1, -1)
        r.stripe:SetPoint("BOTTOMLEFT", 1, 1)
        r.stripe:SetWidth(3)
        -- The item icon in a thin frame of the toast's color.
        local isz = TOAST_PIC
        r.frame = r:CreateTexture(nil, "BORDER")
        r.frame:SetSize(isz + 2, isz + 2)
        r.frame:SetPoint("LEFT", 12, 0)
        r.icon = r:CreateTexture(nil, "ARTWORK")
        r.icon:SetSize(isz, isz)
        r.icon:SetPoint("CENTER", r.frame, "CENTER")
        r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        r.face = makePortrait(r, isz)
        r.face:SetPoint("CENTER", r.frame, "CENTER")
        r.face:Hide()
        r.check = r:CreateTexture(nil, "OVERLAY")
        r.check:SetTexture(C.check)
        r.check:SetSize(15, 15)
        r.right = r:CreateFontString(nil, "OVERLAY", C.nfont.count)
        r.right:SetJustifyH("RIGHT")
        r.right:SetWordWrap(false)
        r.title = r:CreateFontString(nil, "OVERLAY", C.nfont.title)
        r.title:SetJustifyH("LEFT")
        r.title:SetWordWrap(false)
        if r.title.SetMaxLines then r.title:SetMaxLines(1) end
        r.title:SetTextColor(C.text[1], C.text[2], C.text[3])
        r.sub = r:CreateFontString(nil, "OVERLAY", C.nfont.text)
        r.sub:SetJustifyH("LEFT")
        r.sub:SetWordWrap(false)
        if r.sub.SetMaxLines then r.sub:SetMaxLines(1) end
        r.sub:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
        r.gain = r:CreateFontString(nil, "OVERLAY", C.nfont.text)
        r.gain:Hide()
        r.barBg = r:CreateTexture(nil, "ARTWORK")
        r.barBg:SetHeight(TOAST_BAR_H)
        r.barBg:SetColorTexture(C.barBg[1], C.barBg[2], C.barBg[3], C.barBg[4])
        r.bar = r:CreateTexture(nil, "OVERLAY")
        r.bar:SetPoint("TOPLEFT", r.barBg, "TOPLEFT")
        r.bar:SetHeight(TOAST_BAR_H)
        r.glow = r:CreateTexture(nil, "BACKGROUND", nil, 2)
        r.glow:SetPoint("TOPLEFT", 1, -1)
        r.glow:SetPoint("BOTTOMRIGHT", -1, 1)
        r.glow:SetColorTexture(1, 1, 1, 1)
        r.glow:SetAlpha(0)
        r:Hide()
        f.rows[i] = r
    end
    f:SetScript("OnUpdate", layoutToasts)
    f:Hide()
    toastFrame = f
    function C.skinToasts()
        if not toastFrame then return end
        local hi = (C.backdrop and C.backdrop.headerInset) or 1
        local bAlpha = math.max(0.35, C.border[4] or 0.35)
        local lum = (C.border[1] or 0) + (C.border[2] or 0) + (C.border[3] or 0)
        local brd = (lum < 0.25 or (C.border[4] or 0) < 0.12) and { 1, 1, 1, 0.16 }
            or { C.border[1], C.border[2], C.border[3], bAlpha }
        for _, r in ipairs(toastFrame.rows) do
            C.setBackdrop(r, math.max(0.88, C.bg[4] or 0.93), brd)
            r.sheen:ClearAllPoints()
            r.sheen:SetPoint("TOPLEFT", hi, -hi)
            r.sheen:SetPoint("TOPRIGHT", -hi, -hi)
            r.stripe:ClearAllPoints()
            r.stripe:SetPoint("TOPLEFT", hi, -hi)
            r.stripe:SetPoint("BOTTOMLEFT", hi, hi)
            r.frame:ClearAllPoints()
            r.frame:SetPoint("LEFT", 11 + hi, 0)
            r.title:SetTextColor(C.text[1], C.text[2], C.text[3])
            r.sub:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
            r.barBg:SetColorTexture(C.barBg[1], C.barBg[2], C.barBg[3], C.barBg[4])
            r.entry = nil -- the font may have changed: lay the card out again
        end
    end
    C.skinToasts()
    placeToasts()
end

-- e = { title, sub, right (short text at the right, e.g. "3/10"), frac (progress 0-1), done, icon, npc (the NPC's
-- face instead of the icon), color }. Neither icon nor npc: a smaller card without a picture.
-- key: a toast with the same key is updated in place and flashes (several pick-ups make one card).
function toast(key, e)
    if not toastFrame or (not e.pinned and C.onTaxi()) then return end
    local t = GetTime()
    local old
    for i = #toasts, 1, -1 do
        if toasts[i].key == key then old = table.remove(toasts, i) end
    end
    e.key, e.at = key, t
    if old then
        e.flash = t
        -- Several pick-ups in a row: the "+N" adds up while it still shows, the bar grows from where it was.
        if e.gain and old.gain and t - old.at < GAIN_TIME then e.gain = e.gain + old.gain end
        if e.frac and old.frac then e.fromFrac = old.frac end
    else
        e.slide = true
    end
    table.insert(toasts, 1, e)
    while #toasts > TOAST_ROWS do table.remove(toasts) end
    if not settings().toastPos then placeToasts() end
    toastFrame:Show()
    layoutToasts()
end

-- Shows a sample card that stays until right-clicked, to drag the notifications where they should appear.
function C.placeToasts(reset)
    if not toastFrame then return end
    if reset then
        placeToasts()
        return
    end
    toast("demo", { title = L.QT_TOAST_DEMO, sub = L.QT_ALERT_DEMO, right = "3/10", frac = 0.3,
        icon = "Interface\\Icons\\INV_Fabric_Linen_01", pinned = true })
    toastFrame:EnableMouse(true)
end

-- /qtp test: every kind of notification, one after another, to see how they look (and that nothing overlaps).
function C.testNotifications()
    if not toastFrame then return end
    local cloth, bramble = "Interface\\Icons\\INV_Fabric_Linen_01", "Interface\\Icons\\INV_Misc_Herb_07"
    local steps = {
        { 0, function()
            showAlert(L.QT_USE_ON:format("Yeh'kinya's Bramble", "Starving Blisterpaw"), bramble, false,
                "Screecher Spirits", -1, 24)
        end },
        { 0.4, function()
            toast("test:cloth", { title = "Linen Cloth", sub = "Pirate Hats Ahoy!", icon = cloth, right = "3/10",
                frac = 0.3, color = C.accent, gain = 1, hold = TOAST_HOLD_LOOT })
        end },
        { 1.6, function()
            toast("test:cloth", { title = "Linen Cloth", sub = "Pirate Hats Ahoy!", icon = cloth, right = "5/10",
                frac = 0.5, color = C.accent, gain = 2, hold = TOAST_HOLD_LOOT })
        end },
        { 2.8, function()
            toast("test:long", { title = "Tapped Dowsing Widget of the Sandsorrow Watch Water Hole",
                sub = "Gadgetzan Water Survey - a quest with a rather long name to cut", icon = bramble,
                right = "8/8", frac = 1, done = true, color = C.done, gain = 1, hold = TOAST_HOLD_LOOT })
        end },
        { 4.0, function()
            toast("test:ready", { title = "Screecher Spirits", sub = L.QT_ENDS:format("Yeh'kinya"),
                right = L.QT_TOAST_READY, done = true, color = C.done, icon = bramble })
            PlaySound((SOUNDKIT and SOUNDKIT.IG_QUEST_LIST_COMPLETE) or 878, "Master")
        end },
        { 5.2, function()
            toast("test:plain", { title = "More Wastewander Justice", sub = L.QT_COMPLETE })
        end },
        { 6.4, function()
            toast("test:failed", { title = "Rescue OOX-17/TN!", sub = FAILED or "Failed",
                right = FAILED or "Failed", color = C.warn })
        end },
        { 7.2, function()
            if C.previewLootReminder then C.previewLootReminder(true, 6) end
        end },
    }
    for _, st in ipairs(steps) do C_Timer.After(st[1], st[2]) end
end

---------------------------------------------------------------------------
-- Dungeon loot reminder visuals: top-edge flash, persistent pulsing gold card,
-- passive Soft Interact light beam on the corpse, and tracker highlight.
---------------------------------------------------------------------------
do
local BORDER_GLOW_TEX = "Interface\\Buttons\\UI-ActionButton-Border"
local RING_GLOW_TEX = "Interface\\AddOns\\QuestTrackerPro\\Media\\DotRing"
local BANNER_W = 396
local BANNER_W_SUBTLE = 336
local GOLD = { 1.0, 0.82, 0.12 }
local GOLD_SUBTLE = { 0.88, 0.72, 0.25 }

local lootBanner, screenFlash, corpseOverlay
local lastTopKey
local previewActive = false
local previewTimer

local function placeLootBanner()
    if not lootBanner then return end
    local pos = settings().lootReminderPos
    lootBanner:ClearAllPoints()
    if type(pos) == "table" and pos[1] and pos[2] then
        lootBanner:SetPoint(pos[1], UIParent, pos[2], pos[3] or 0, pos[4] or 0)
    else
        lootBanner:SetPoint("TOP", UIParent, "TOP", 0, -96)
    end
end

local function triggerScreenFlash()
    if not screenFlash then
        local sf = CreateFrame("Frame", nil, UIParent)
        sf:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
        sf:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", 0, 0)
        sf:SetHeight(110)
        sf:SetFrameStrata("LOW")
        sf:EnableMouse(false)
        local tex = sf:CreateTexture(nil, "OVERLAY")
        tex:SetAllPoints()
        tex:SetBlendMode("ADD")
        tex:SetColorTexture(1, 1, 1, 1)
        if tex.SetGradient and CreateColor then
            tex:SetGradient("VERTICAL", CreateColor(GOLD[1], GOLD[2], GOLD[3], 0), CreateColor(GOLD[1], GOLD[2], GOLD[3], 0.34))
        else
            tex:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 0.22)
        end
        sf.tex = tex
        sf.t = 0
        sf:SetScript("OnUpdate", function(self, elapsed)
            self.t = self.t + elapsed
            local dur = 0.95
            if self.t >= dur then
                self:Hide()
                return
            end
            local p = self.t / dur
            local a = p < 0.2 and (p / 0.2) or (1 - (p - 0.2) / 0.8)
            self:SetAlpha(math.max(0, math.min(1, a)))
        end)
        sf:Hide()
        screenFlash = sf
    end
    screenFlash.t = 0
    screenFlash:SetAlpha(0)
    screenFlash:Show()
end

local function makeLootBanner()
    if lootBanner then return lootBanner end
    if not _G[C.nfont.alert] then applyFonts() end
    local f = CreateFrame("Frame", "QuestTrackerProLootReminderFrame", UIParent,
        BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(BANNER_W, 74)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")

    -- Outer soft aura behind the card
    f.aura = f:CreateTexture(nil, "BACKGROUND", nil, -1)
    f.aura:SetPoint("TOPLEFT", -8, 8)
    f.aura:SetPoint("BOTTOMRIGHT", 8, -8)
    f.aura:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.14)
    f.aura:SetBlendMode("ADD")
    f.auraPulse = f.aura:CreateAnimationGroup()
    f.auraPulse:SetLooping("BOUNCE")
    local af = f.auraPulse:CreateAnimation("Alpha")
    af:SetFromAlpha(0.25)
    af:SetToAlpha(0.9)
    af:SetDuration(0.75)

    -- Top sheen + left edge shade + accent bar (matches QTP alertFrame, toasts & useTab)
    f.sheen = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    f.sheen:SetHeight(28)
    f.sheen:SetColorTexture(1, 1, 1, 1)
    if f.sheen.SetGradient and CreateColor then
        f.sheen:SetGradient("VERTICAL", CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, 0.06))
    else
        f.sheen:SetAlpha(0.03)
    end
    f.shade = f:CreateTexture(nil, "BACKGROUND", nil, 2)
    f.shade:SetWidth(96)
    f.shade:SetColorTexture(1, 1, 1, 1)
    if f.shade.SetGradient and CreateColor then
        f.shade:SetGradient("HORIZONTAL", CreateColor(GOLD[1], GOLD[2], GOLD[3], 0.14), CreateColor(GOLD[1], GOLD[2], GOLD[3], 0))
    else
        f.shade:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 0.08)
    end
    f.stripe = f:CreateTexture(nil, "BORDER")
    f.stripe:SetWidth(3)
    f.stripe:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 1)

    -- Card sweep flash on new drop (same style as toast row glow)
    f.flash = f:CreateTexture(nil, "OVERLAY", nil, 4)
    f.flash:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.35)
    f.flash:SetBlendMode("ADD")
    f.flash:SetAlpha(0)

    -- Framed item icon with QTP's own pulsing ActionButton border + DotRing halo
    f.iconFrame = f:CreateTexture(nil, "BORDER")
    f.iconFrame:SetSize(44, 44)
    f.iconFrame:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.90)
    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetSize(40, 40)
    f.icon:SetPoint("CENTER", f.iconFrame, "CENTER")
    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    f.iconGlow = f:CreateTexture(nil, "OVERLAY", nil, 5)
    f.iconGlow:SetTexture(BORDER_GLOW_TEX)
    f.iconGlow:SetBlendMode("ADD")
    f.iconGlow:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 1)
    f.iconGlow:SetPoint("CENTER", f.icon, "CENTER")
    f.iconGlow:SetSize(74, 74)
    f.iconPulse = f.iconGlow:CreateAnimationGroup()
    f.iconPulse:SetLooping("BOUNCE")
    local ip = f.iconPulse:CreateAnimation("Alpha")
    ip:SetFromAlpha(0.30)
    ip:SetToAlpha(1)
    ip:SetDuration(0.55)

    f.ring = f:CreateTexture(nil, "OVERLAY", nil, 6)
    f.ring:SetTexture(RING_GLOW_TEX)
    f.ring:SetBlendMode("ADD")
    f.ring:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 0.75)
    f.ring:SetPoint("CENTER", f.icon, "CENTER")
    f.ring:SetSize(62, 62)
    f.ringPulse = f.ring:CreateAnimationGroup()
    f.ringPulse:SetLooping("BOUNCE")
    local rp = f.ringPulse:CreateAnimation("Alpha")
    rp:SetFromAlpha(0.15)
    rp:SetToAlpha(0.85)
    rp:SetDuration(0.75)

    f.title = f:CreateFontString(nil, "OVERLAY", C.nfont.alert)
    f.title:SetPoint("TOPLEFT", f.iconFrame, "TOPRIGHT", 11, -1)
    f.title:SetPoint("RIGHT", -12, 0)
    f.title:SetJustifyH("LEFT")
    f.title:SetWordWrap(true)
    f.title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])

    f.sub = f:CreateFontString(nil, "OVERLAY", C.nfont.text)
    f.sub:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -3)
    f.sub:SetPoint("RIGHT", -12, 0)
    f.sub:SetJustifyH("LEFT")
    f.sub:SetWordWrap(true)

    f.extra = f:CreateFontString(nil, "OVERLAY", C.nfont.text)
    f.extra:SetPoint("TOPLEFT", f.sub, "BOTTOMLEFT", 0, -3)
    f.extra:SetPoint("RIGHT", -12, 0)
    f.extra:SetJustifyH("LEFT")
    f.extra:SetWordWrap(true)
    f.extra:Hide()

    f.hint = f:CreateFontString(nil, "OVERLAY", FONT_TEXT)
    f.hint:SetPoint("BOTTOMRIGHT", -10, 6)
    f.hint:SetText(L.QP_LOOT_REMIND_DISMISS)
    -- The mouse help lives in a tooltip: always on the card it was too much text.
    f.hint:Hide()
    f:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        for part in L.QP_LOOT_REMIND_DISMISS:gmatch("[^|]+") do
            local s = part:match("^%s*(.-)%s*$")
            if s ~= "" then GameTooltip:AddLine(s, 0.4, 1, 0.4) end
        end
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function() GameTooltip:Hide() end)

    f:SetScript("OnDragStart", function(self)
        self.held = true
        self.dragged = true
        self:StartMoving()
    end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        self.held = false
        local point, _, relativePoint, x, y = self:GetPoint()
        settings().lootReminderPos = { point, relativePoint, x, y }
    end)
    f:SetScript("OnMouseDown", function(self) self.dragged = nil end)
    f:SetScript("OnMouseUp", function(self, btn)
        if btn == "LeftButton" then
            -- A plain click (not the end of a drag) shows where the boss is.
            if not self.dragged and self.primaryNpc and C.showBoss then
                C.showBoss(self.primaryNpc, self.primaryName)
            end
        elseif btn == "RightButton" then
            if previewActive then
                C.previewLootReminder(false)
            elseif self.primaryKey and ns.LootReminder and ns.LootReminder.Dismiss then
                ns.LootReminder.Dismiss(self.primaryKey)
            end
        end
    end)
    f:SetScript("OnUpdate", function(self, elapsed)
        if self.flashAt then
            local dt = GetTime() - self.flashAt
            if dt >= 0.85 then
                self.flashAt = nil
                self.flash:SetAlpha(0)
            else
                self.flash:SetAlpha(0.45 * (1 - dt / 0.85))
            end
        end
    end)
    f:SetScript("OnHide", function(self)
        self.auraPulse:Stop()
        self.iconPulse:Stop()
        self.ringPulse:Stop()
    end)
    f:Hide()
    lootBanner = f
    function C.skinLootBanner()
        if not lootBanner then return end
        local hi = (C.backdrop and C.backdrop.headerInset) or 1
        local subtle = lootBanner.subtle
        local c = subtle and (C.accent or GOLD_SUBTLE) or GOLD
        local brdAlpha = subtle and 0.48 or 0.82
        C.setBackdrop(lootBanner, math.max(0.88, C.bg[4] or 0.94), { c[1], c[2], c[3], brdAlpha })
        lootBanner.sheen:ClearAllPoints()
        lootBanner.sheen:SetPoint("TOPLEFT", hi, -hi)
        lootBanner.sheen:SetPoint("TOPRIGHT", -hi, -hi)
        lootBanner.shade:ClearAllPoints()
        lootBanner.shade:SetPoint("TOPLEFT", hi, -hi)
        lootBanner.shade:SetPoint("BOTTOMLEFT", hi, hi)
        if lootBanner.shade.SetGradient and CreateColor then
            lootBanner.shade:SetGradient("HORIZONTAL",
                CreateColor(c[1], c[2], c[3], subtle and 0.07 or 0.15),
                CreateColor(c[1], c[2], c[3], 0))
        else
            lootBanner.shade:SetVertexColor(c[1], c[2], c[3], subtle and 0.04 or 0.09)
        end
        lootBanner.stripe:ClearAllPoints()
        lootBanner.stripe:SetPoint("TOPLEFT", hi, -hi)
        lootBanner.stripe:SetPoint("BOTTOMLEFT", hi, hi)
        lootBanner.stripe:SetColorTexture(c[1], c[2], c[3], subtle and 0.70 or 0.98)
        lootBanner.flash:ClearAllPoints()
        lootBanner.flash:SetPoint("TOPLEFT", hi, -hi)
        lootBanner.flash:SetPoint("BOTTOMRIGHT", -hi, hi)
        lootBanner.iconFrame:ClearAllPoints()
        lootBanner.iconFrame:SetPoint("TOPLEFT", 10 + hi, -(10 + hi))
        lootBanner.iconFrame:SetColorTexture(c[1], c[2], c[3], subtle and 0.65 or 0.90)
        lootBanner.hint:ClearAllPoints()
        lootBanner.hint:SetPoint("BOTTOMRIGHT", -(9 + hi), 5 + hi)
        lootBanner.title:SetTextColor(c[1], c[2], c[3])
        lootBanner.sub:SetTextColor(C.text[1], C.text[2], C.text[3])
        lootBanner.extra:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
        lootBanner.hint:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
    end
    C.skinLootBanner()
    placeLootBanner()
    return f
end

-- Parented to UIParent (never to a Blizzard nameplate) so we never taint nameplate layout or inherit IsForbidden.
local function makeCorpseOverlay()
    if corpseOverlay then return corpseOverlay end
    local f = CreateFrame("Frame", nil, UIParent)
    f:SetSize(48, 48)
    f:SetFrameStrata("HIGH")
    f:SetFrameLevel(20)
    f:EnableMouse(false)

    f.beam = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    f.beam:SetSize(28, 124)
    f.beam:SetPoint("BOTTOM", f, "CENTER", 0, -6)
    f.beam:SetBlendMode("ADD")
    f.beam:SetColorTexture(1, 1, 1, 1)
    if f.beam.SetGradient and CreateColor then
        f.beam:SetGradient("VERTICAL", CreateColor(GOLD[1], GOLD[2], GOLD[3], 0.85), CreateColor(GOLD[1], GOLD[2], GOLD[3], 0))
    else
        f.beam:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 0.5)
    end
    f.beamPulse = f.beam:CreateAnimationGroup()
    f.beamPulse:SetLooping("BOUNCE")
    local ba = f.beamPulse:CreateAnimation("Alpha")
    ba:SetFromAlpha(0.45)
    ba:SetToAlpha(1)
    ba:SetDuration(0.6)

    f.glow = f:CreateTexture(nil, "OVERLAY", nil, 4)
    f.glow:SetTexture(BORDER_GLOW_TEX)
    f.glow:SetBlendMode("ADD")
    f.glow:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 1)
    f.glow:SetSize(48, 48)
    f.glow:SetPoint("CENTER")

    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetSize(24, 24)
    f.icon:SetPoint("CENTER")
    f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    f.label = f:CreateFontString(nil, "OVERLAY", FONT_TITLE)
    f.label:SetPoint("BOTTOM", f, "TOP", 0, 4)
    f.label:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
    f.label:SetShadowOffset(1, -1)
    f.label:SetShadowColor(0, 0, 0, 1)
    f:SetScript("OnHide", function(self)
        if self.beamPulse then self.beamPulse:Stop() end
        self:ClearAllPoints()
    end)
    f:Hide()
    corpseOverlay = f
    return f
end

local function updateCorpseOverlays()
    local LR = ns.LootReminder
    if not (LR and C_NamePlate and C_NamePlate.GetNamePlateForUnit and UnitGUID) then
        if corpseOverlay then corpseOverlay:Hide() end
        return
    end
    local plate = C_NamePlate.GetNamePlateForUnit("softinteract")
    if not plate or (plate.IsForbidden and plate:IsForbidden()) or (plate.IsVisible and not plate:IsVisible()) then
        if corpseOverlay then corpseOverlay:Hide() end
        return
    end
    local guid = UnitGUID("softinteract")
    if not guid or (issecretvalue and issecretvalue(guid)) then
        if corpseOverlay then corpseOverlay:Hide() end
        return
    end
    local drop, entry = LR.ShouldMarkCorpse(guid, "softinteract")
    if not drop then
        if corpseOverlay then corpseOverlay:Hide() end
        return
    end
    local ov = makeCorpseOverlay()
    local ok = pcall(function()
        ov:ClearAllPoints()
        ov:SetPoint("BOTTOM", plate, "TOP", 0, 4)
    end)
    if not ok then
        ov:Hide()
        return
    end
    local subtle = entry and entry.subtle and true or false
    ov.beam:SetSize(subtle and 16 or 28, subtle and 68 or 124)
    ov.beam:SetAlpha(subtle and 0.42 or 0.9)
    ov.glow:SetAlpha(subtle and 0.45 or 1.0)
    ov:SetAlpha(subtle and 0.85 or 1.0)
    ov.icon:SetTexture(drop.icon or "Interface\\GossipFrame\\BankerGossipIcon")
    ov.label:SetText(L.QP_CORPSE_PICKUP:format(drop.itemName or "?"))
    ov:Show()
    if subtle then
        ov.beamPulse:Stop()
    else
        ov.beamPulse:Play()
    end
end

local function updateLootBanner(entries)
    if previewActive then return end
    entries = entries or {}
    if #entries == 0 then
        lastTopKey = nil
        if lootBanner then lootBanner:Hide() end
        if C.setLootGlow then C.setLootGlow(nil) end
        updateCorpseOverlays()
        return
    end
    local f = makeLootBanner()
    local first = entries[1]
    local drop = first.drops and first.drops[1]
    if not drop then
        f:Hide()
        return
    end
    local subtle = true
    local questIDs = {}
    local lines = {}
    local totalExtra = 0
    for idx, e in ipairs(entries) do
        if not e.subtle then subtle = false end
        for dIdx, d in ipairs(e.drops or {}) do
            questIDs[d.questID] = subtle and "subtle" or true
            if not (idx == 1 and dIdx == 1) then
                totalExtra = totalExtra + 1
                if #lines < 2 then
                    lines[#lines + 1] = ("• %s — %s"):format(d.itemName or "?", e.name or "?")
                end
            end
        end
    end
    if not subtle then
        for q in pairs(questIDs) do questIDs[q] = true end
    end
    if C.setLootGlow then C.setLootGlow(questIDs) end

    f.subtle = subtle
    f:SetWidth(subtle and BANNER_W_SUBTLE or BANNER_W)
    f:SetAlpha(subtle and 0.86 or 1.0)
    f.iconFrame:SetSize(subtle and 36 or 44, subtle and 36 or 44)
    f.icon:SetSize(subtle and 32 or 40, subtle and 32 or 40)
    C.skinLootBanner()

    f.primaryKey = first.key
    f.primaryNpc, f.primaryName = first.npcID, first.name
    local hi = (C.backdrop and C.backdrop.headerInset) or 1
    local textW = (subtle and BANNER_W_SUBTLE or BANNER_W) - (subtle and 72 or 80) - hi
    f.title:SetWidth(textW)
    f.sub:SetWidth(textW)
    f.extra:SetWidth(textW)
    f.icon:SetTexture(drop.icon or "Interface\\GossipFrame\\BankerGossipIcon")
    f.title:SetText(L.QP_LOOT_REMIND_TITLE:format(drop.itemName or "?"))
    f.sub:SetText(L.QP_LOOT_REMIND_FROM:format(first.name or "?", drop.title or "?"))
    if #lines > 0 then
        if totalExtra > #lines then
            lines[#lines + 1] = L.QP_LOOT_REMIND_MORE:format(totalExtra - #lines)
        end
        f.extra:SetText(table.concat(lines, "\n"))
        f.extra:Show()
    else
        f.extra:SetText("")
        f.extra:Hide()
    end
    local h = 14 + hi * 2 + math.max(14, math.ceil(f.title:GetStringHeight() or 14)) + 3
        + math.max(12, math.ceil(f.sub:GetStringHeight() or 12)) + 18
    if f.extra:IsShown() then
        h = h + 4 + math.max(12, math.ceil(f.extra:GetStringHeight() or 12))
    end
    f:SetHeight(math.max(subtle and 58 or 68, h))

    local topKey = tostring(first.key) .. ":" .. tostring(drop.item)
    if topKey ~= lastTopKey then
        lastTopKey = topKey
        if not subtle then
            f.flashAt = GetTime()
            triggerScreenFlash()
        else
            f.flashAt = nil
            f.flash:SetAlpha(0)
        end
    end
    f.aura:SetShown(not subtle)
    f.iconGlow:SetShown(not subtle)
    f.ring:SetShown(not subtle)
    f:Show()
    if subtle then
        f.auraPulse:Stop()
        f.iconPulse:Stop()
        f.ringPulse:Stop()
    else
        f.auraPulse:Play()
        f.iconPulse:Play()
        f.ringPulse:Play()
    end
    updateCorpseOverlays()
end

function C.previewLootReminder(show, autoHideSec)
    if previewTimer then previewTimer:Cancel(); previewTimer = nil end
    if not show then
        previewActive = false
        updateLootBanner(ns.LootReminder and ns.LootReminder.Entries() or {})
        return
    end
    previewActive = true
    local f = makeLootBanner()
    f.subtle = false
    f:SetWidth(BANNER_W)
    f:SetAlpha(1)
    f.iconFrame:SetSize(44, 44)
    f.icon:SetSize(40, 40)
    C.skinLootBanner()
    f.primaryKey = nil
    f.primaryNpc, f.primaryName = nil, nil
    local hi = (C.backdrop and C.backdrop.headerInset) or 1
    f.title:SetWidth(BANNER_W - 80 - hi)
    f.sub:SetWidth(BANNER_W - 80 - hi)
    f.extra:SetWidth(BANNER_W - 80 - hi)
    f.icon:SetTexture("Interface\\Icons\\INV_Misc_Head_Human_01")
    f.title:SetText(L.QP_LOOT_REMIND_TITLE:format("Head of VanCleef"))
    f.sub:SetText(L.QP_LOOT_REMIND_FROM:format("Edwin VanCleef", "The Defias Brotherhood"))
    f.extra:SetText("")
    f.extra:Hide()
    f:SetHeight(72)
    f.flashAt = GetTime()
    triggerScreenFlash()
    f.aura:Show()
    f.iconGlow:Show()
    f.ring:Show()
    f:Show()
    f.auraPulse:Play()
    f.iconPulse:Play()
    f.ringPulse:Play()
    if PlaySound then pcall(PlaySound, 8959, "Master") end
    if autoHideSec and C_Timer and C_Timer.NewTimer then
        previewTimer = C_Timer.NewTimer(autoHideSec, function()
            previewTimer = nil
            C.previewLootReminder(false)
        end)
    end
end

function C.placeLootBanner(reset)
    if reset then placeLootBanner() end
end

ns.QT_UpdateLootReminder = updateLootBanner
if ns.LootReminder and ns.LootReminder.RegisterVisualRefresh then
    ns.LootReminder.RegisterVisualRefresh(updateCorpseOverlays)
end
end

-- The icon of the item an objective names (the quest's item objectives, matched by name).
local function objectiveIcon(questID, text)
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) ~= "table" or not getIcon then return nil end
    local lower = text:lower()
    for _, e in ipairs(o[3] or {}) do
        local n = itemName(e[1])
        if n and lower:find(n:lower(), 1, true) then return getIcon(e[1]) end
        n = field(QDB.Item, e[1], "name")
        if n and lower:find(n:lower(), 1, true) then return getIcon(e[1]) end
    end
    return nil
end

-- Objective progress: each look compares with the last one. Item and object objectives (something picked up)
-- show a toast; any quest that turns complete shows one too.
local progress = {}            -- questID -> { complete, [i] = numFulfilled }
local function finisherName(questID)
    local by = field(QDB.Quest, questID, "finishedBy")
    if type(by) ~= "table" then return nil end
    local npc = by[1] and by[1][1]
    local obj = by[2] and by[2][1]
    return (npc and field(QDB.Npc, npc, "name")) or (obj and field(QDB.Object, obj, "name"))
end

local function checkProgress()
    local show = settings().lootToast and GetTime() >= progressQuiet
    local seen = {}
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID and not info.isHidden then
            local id = info.questID
            seen[id] = true
            local old = progress[id]
            local now = {
                complete = C_QuestLog.IsComplete(id) and true or false,
                failed = C_QuestLog.IsFailed and C_QuestLog.IsFailed(id) and true or false,
            }
            local title = info.title or ("#" .. id)
            -- The pick-up that finishes the quest shows only the "ready to turn in" card, not both.
            local completing = show and old and now.complete and not old.complete and not now.failed
            if completing then
                for j = #toasts, 1, -1 do
                    if toasts[j].key:find("^p:" .. id .. ":") then table.remove(toasts, j) end
                end
            end
            for k, obj in ipairs(C_QuestLog.GetQuestObjectives(id) or {}) do
                now[k] = obj.numFulfilled or 0
                if show and not completing and old and old[k] and now[k] > old[k] and obj.text and obj.text ~= ""
                    and (obj.type == "item" or obj.type == "object") then
                    -- "Linen Cloth: 3/10" -> name and count, shown apart.
                    local need = obj.numRequired or 0
                    local name = obj.text:gsub("%s*:?%s*%d+%s*/%s*%d+%s*", " "):gsub("^%s+", ""):gsub("%s+$", "")
                    if name == "" then name = obj.text end
                    toast("p:" .. id .. ":" .. k, {
                        title = name, sub = title, icon = objectiveIcon(id, obj.text),
                        right = need > 0 and (now[k] .. "/" .. need) or nil,
                        frac = need > 0 and now[k] / need or nil,
                        done = obj.finished, color = obj.finished and C.done or C.accent,
                        gain = now[k] - old[k], hold = TOAST_HOLD_LOOT,
                        fromFrac = need > 0 and old[k] / need or nil })
                end
            end
            if show and old and now.failed and not old.failed then
                toast("f:" .. id, { title = title, sub = FAILED or "Failed", right = FAILED or "Failed", color = C.warn })
            elseif show and old and now.complete and not old.complete then
                local who = finisherName(id)
                toast("c:" .. id, { title = title, sub = who and L.QT_ENDS:format(who) or L.QT_COMPLETE,
                    right = L.QT_TOAST_READY, done = true, color = C.done, npc = finisherNpc(id) })
                PlaySound((SOUNDKIT and SOUNDKIT.IG_QUEST_LIST_COMPLETE) or 878, "Master")
            end
            progress[id] = now
        end
    end
    for id in pairs(progress) do
        if not seen[id] then progress[id] = nil end
    end
end

local progressPending = false
function queueProgress()
    if progressPending then return end
    progressPending = true
    C_Timer.After(0.1, function()
        progressPending = false
        checkProgress()
    end)
end
end -- toasts

-- Blizzard's own quest messages (the yellow text at the top of the screen: "Linen Cloth: 3/10", an objective or
-- quest done) while our notifications show the same. Every other message still goes to Blizzard's frame.
do
    local NAMES = { ERR_QUEST_ADD_ITEM_SII = true, ERR_QUEST_ADD_FOUND_SII = true,
        ERR_QUEST_OBJECTIVE_COMPLETE_S = true, ERR_QUEST_UNKNOWN_COMPLETE = true }
    local patterns
    -- A format string as a whole-message pattern: "%s: %d/%d" -> "^.-: .-/.-$".
    local function toPattern(fmt)
        local p = fmt:gsub("%%%d?%$?[sd]", "\001"):gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"):gsub("\001", ".-")
        return "^" .. p .. "$"
    end
    local function questMessage(msgType, msg)
        if msgType and GetGameMessageInfo then
            local ok, name = pcall(GetGameMessageInfo, msgType)
            if ok and type(name) == "string" then return NAMES[name] == true end
        end
        if type(msg) ~= "string" or (issecretvalue and issecretvalue(msg)) then return false end
        if not patterns then
            patterns = {}
            for name in pairs(NAMES) do
                local fmt = _G[name]
                if type(fmt) == "string" and fmt ~= "" then patterns[#patterns + 1] = toPattern(fmt) end
            end
        end
        for _, p in ipairs(patterns) do
            if msg:match(p) then return true end
        end
        return false
    end
    local relay = CreateFrame("Frame")
    relay:SetScript("OnEvent", function(_, event, ...)
        local msgType, msg = ...
        if type(msgType) == "string" then msgType, msg = nil, msgType end -- older clients: the message only
        if questMessage(msgType, msg) then return end
        local handler = UIErrorsFrame and UIErrorsFrame:GetScript("OnEvent")
        if handler then handler(UIErrorsFrame, event, ...) end
    end)
    local hidden = false
    function C.hideBlizzQuestMessages(on)
        on = (on and UIErrorsFrame ~= nil) and true or false
        if on == hidden then return end
        hidden = on
        if on then
            UIErrorsFrame:UnregisterEvent("UI_INFO_MESSAGE")
            relay:RegisterEvent("UI_INFO_MESSAGE")
        else
            relay:UnregisterEvent("UI_INFO_MESSAGE")
            UIErrorsFrame:RegisterEvent("UI_INFO_MESSAGE")
        end
    end
end

-- The item buttons' helpers stay in this scope (Lua allows 200 locals alive at once in a file); these names are
-- used further down.
local updateCooldown, placeBig, makeBig, syncItems, checkNow
do
local function setGlow(b, on)
    if on then
        b.glow:Show()
        if not b.pulse:IsPlaying() then b.pulse:Play() end
    else
        b.pulse:Stop()
        b.glow:Hide()
    end
end

function updateCooldown(b)
    if not (b.itemID and getCooldown) then return end
    local start, duration, enable = getCooldown(b.itemID)
    if start and CooldownFrame_Set then CooldownFrame_Set(b.cd, start, duration, enable) end
end

-- Picks "left" or "right" for a tooltip beside a widget (the tracker or a details row), favoring the side with more room.
function C.tipSideFor(widget, ref)
    ref = ref or frame or widget
    local l, r = ref and ref:GetLeft(), ref and ref:GetRight()
    if not (l and r) then return "left" end
    local s = ref:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local spaceLeft = l * s
    local spaceRight = (UIParent:GetWidth() or 0) - r * s
    return spaceLeft >= spaceRight and "left" or "right"
end

local function itemEnter(self)
    if not self.itemID then return end
    C.hideCard()
    GameTooltip:SetOwner(self, C.tipSideFor(self) == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
    if self.logIndex and self.special and GameTooltip.SetQuestLogSpecialItem then
        GameTooltip:SetQuestLogSpecialItem(self.logIndex)
    else
        GameTooltip:SetItemByID(self.itemID)
    end
    if settings().itemAlert and nowState[self.questID] then GameTooltip:AddLine(L.QT_USE_NOW, 0.3, 1, 0.3) end
    GameTooltip:AddLine(L.QT_ITEM_TIP, 0.4, 1, 0.4, true)
    GameTooltip:Show()
end

local function makeItemButton(name, size)
    local b = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate")
    b:SetSize(size, size)
    b:SetFrameStrata("MEDIUM")
    -- The secure template picks the down or up edge itself, following the ActionButtonUseKeyDown setting.
    b:RegisterForClicks("AnyUp", "AnyDown")
    b:SetAttribute("type", "item")
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(C.itemBorder[1], C.itemBorder[2], C.itemBorder[3], C.itemBorder[4] or 1)
    b.bg = bg
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 1, -1)
    b.icon:SetPoint("BOTTOMRIGHT", -1, 1)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.cd = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
    b.cd:SetAllPoints(b.icon)
    b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
    b.count:SetPoint("BOTTOMRIGHT", -1, 1)
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b.glow = b:CreateTexture(nil, "OVERLAY")
    b.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    b.glow:SetBlendMode("ADD")
    b.glow:SetVertexColor(0.3, 1, 0.3)
    b.glow:SetPoint("CENTER")
    b.glow:SetSize(size * 1.9, size * 1.9)
    b.glow:Hide()
    b.pulse = b.glow:CreateAnimationGroup()
    b.pulse:SetLooping("BOUNCE")
    local fade = b.pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.25)
    fade:SetDuration(0.5)
    b:SetScript("OnEnter", itemEnter)
    b:SetScript("OnLeave", ns.HideTooltip)
    b:Hide()
    return b
end

-- Out of combat only: points a button at a wanted item.
local function armItem(b, w)
    if b.itemID ~= w.item.itemID then
        b:SetAttribute("item", "item:" .. w.item.itemID)
        b.itemID = w.item.itemID
    end
    b.armedW = w
    b.questID, b.logIndex, b.special = w.questID, w.item.logIndex, w.item.special
    b.icon:SetTexture(w.item.tex or (getIcon and getIcon(w.item.itemID)) or 134400)
    local n = getCount(w.item.itemID) or 0
    b.count:SetText(n > 1 and n or "")
    updateCooldown(b)
end

local function bigLabel()
    if not big or not big:IsShown() then return end
    if nowState[big.questID] then
        big.label:SetText(L.QT_USE_NOW)
        big.label:SetTextColor(0.3, 1, 0.3)
    else
        local w
        for _, x in ipairs(wants) do
            if x.questID == big.questID then
                w = x
                break
            end
        end
        big.label:SetText(w and itemName(w.item.itemID) or "")
        big.label:SetTextColor(0.8, 0.8, 0.8)
    end
end

local function refreshGlows()
    local glowOn = settings().itemAlert
    for _, b in ipairs(itemButtons) do
        if b:IsShown() then setGlow(b, glowOn and nowState[b.questID]) end
    end
    if big and big:IsShown() then
        setGlow(big, nowState[big.questID])
        bigLabel()
    end
end

function placeBig()
    local pos = settings().itemPos
    big:ClearAllPoints()
    if pos then
        big:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        big:SetPoint("CENTER", UIParent, "CENTER", 0, -190)
    end
end

function makeBig()
    big = makeItemButton("QuestTrackerProItemNow", BIG_SIZE)
    big:SetFrameStrata("HIGH")
    big:SetMovable(true)
    big:SetClampedToScreen(true)
    big:RegisterForDrag("LeftButton")
    big.label = big:CreateFontString(nil, "OVERLAY", FONT_TITLE)
    big.label:SetPoint("BOTTOM", big, "TOP", 0, 6)
    big:SetScript("OnDragStart", function(self)
        if IsShiftKeyDown() and not InCombatLockdown() then
            self.moving = true
            self:StartMoving()
        end
    end)
    -- Only after a real move: a secure button must not be touched in combat (a drag without Shift ends here too).
    big:SetScript("OnDragStop", function(self)
        if not self.moving then return end
        self.moving = false
        if InCombatLockdown() then return end
        self:StopMovingOrSizing()
        local point, _, relativePoint, x, y = self:GetPoint()
        settings().itemPos = { point, relativePoint, x, y }
    end)
    placeBig()
end

function C.skinItemButtons()
    local c = C.itemBorder
    if big and big.bg then
        big.bg:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
    end
    for _, b in ipairs(itemButtons) do
        if b.bg then b.bg:SetColorTexture(c[1], c[2], c[3], c[4] or 1) end
    end
end

-- Places the small buttons beside their quest titles and picks the big button's item. Out of combat only;
-- in combat it waits for PLAYER_REGEN_ENABLED.
-- moveOnly (per-frame callers: dragging, resizing, scrolling): only follows the lines; buttons already armed for
-- the same wanted item keep their icon, count and cooldown, and the big button and glows are left alone.
-- The item to use again (C.bigUse: the Elemental Attractor in a dungeon, its buff off) in a tab that slides out of
-- the tracker's side, the one with more room. Its icon moves with the slide; the secure button that uses the item
-- is laid over the icon once the tab is out (out of combat: a secure button cannot be moved in combat).
C.USE_TAB_W, C.USE_TAB_H, C.USE_TAB_ICON, C.USE_TAB_TIME = 168, 34, 26, 0.25
function C.placeUseTab(t)
    if not (t and frame) then return end
    local p = t.p or 1
    local ease = 1 - (1 - p) * (1 - p)
    local off = (1 - ease) * (C.USE_TAB_W - 8)
    t:ClearAllPoints()
    if t.side == "left" then
        t:SetPoint("TOPRIGHT", frame, "TOPLEFT", off - 2, -2)
    else
        t:SetPoint("TOPLEFT", frame, "TOPRIGHT", 2 - off, -2)
    end
    t:SetAlpha(ease)
    local b = t.btn
    if InCombatLockdown() then return end
    if p < 1 then
        if b:IsShown() then b:Hide() end
        return
    end
    local l, top = t.icon:GetLeft(), t.icon:GetTop()
    if not (l and top) then return end
    local s = t.icon:GetEffectiveScale() / b:GetEffectiveScale()
    local px, py = l * s, top * s
    if b.px ~= px or b.py ~= py or not b:IsShown() then
        b.px, b.py = px, py
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", px, py)
        b:SetFrameStrata(t:GetFrameStrata())
        b:SetFrameLevel(t:GetFrameLevel() + 5)
        b:Show()
    end
end
-- The item's cooldown on the tab: the sweep on the icon, the time left as its second line, the icon grey; ready:
-- a gold glow pulsing round the icon.
function C.cdText(sec)
    if sec >= 3600 then return ("%dh %dm"):format(math.floor(sec / 3600), math.floor(sec % 3600 / 60)) end
    if sec >= 60 then return ("%dm %ds"):format(math.floor(sec / 60), math.floor(sec % 60)) end
    return ("%ds"):format(math.max(1, math.floor(sec)))
end
function C.useTabCooldown(t)
    if not (t and t.itemID) then return end
    -- Asleep in the sleeping bag: the countdown to its last stack instead of the cooldown.
    if t.subFn then
        if t.cdStart then
            t.cdStart = nil
            if t.cd.Clear then pcall(t.cd.Clear, t.cd) else pcall(t.cd.SetCooldown, t.cd, 0, 0) end
        end
        if t.icon.SetDesaturated then t.icon:SetDesaturated(false) end
        if t.btn.icon.SetDesaturated then t.btn.icon:SetDesaturated(false) end
        t.sub:SetText(t.subFn())
        t.sub:SetTextColor(C.done[1], C.done[2], C.done[3])
        if t.glow:IsShown() then
            t.pulse:Stop()
            t.glow:Hide()
        end
        return
    end
    local start, duration, enable
    if getCooldown then
        local ok, a, b, c = pcall(getCooldown, t.itemID)
        if ok then start, duration, enable = a, b, c end
    end
    -- The use button laid over the icon has its own sweep.
    if t.btn:IsShown() then updateCooldown(t.btn) end
    local left = (type(start) == "number" and type(duration) == "number" and enable ~= 0 and enable ~= false
        and start > 0 and duration > 1.5) and (start + duration - GetTime()) or 0
    if left > 0.5 then
        if t.cdStart ~= start then
            t.cdStart = start
            pcall(t.cd.SetCooldown, t.cd, start, duration)
        end
        if t.icon.SetDesaturated then t.icon:SetDesaturated(true) end
        if t.btn.icon.SetDesaturated then t.btn.icon:SetDesaturated(true) end
        t.sub:SetText(L.QT_USE_TAB_CD:format(C.cdText(left)))
        t.sub:SetTextColor(C.warn[1], C.warn[2], C.warn[3])
        if t.glow:IsShown() then
            t.pulse:Stop()
            t.glow:Hide()
        end
    else
        if t.cdStart then
            t.cdStart = nil
            if t.cd.Clear then pcall(t.cd.Clear, t.cd) else pcall(t.cd.SetCooldown, t.cd, 0, 0) end
        end
        if t.icon.SetDesaturated then t.icon:SetDesaturated(false) end
        if t.btn.icon.SetDesaturated then t.btn.icon:SetDesaturated(false) end
        t.sub:SetText(t.baseSub or "")
        t.sub:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
        if not t.glow:IsShown() then
            t.glow:Show()
            t.pulse:Play()
        end
    end
end
function C.syncUseTab()
    if InCombatLockdown() then return end
    local w = C.bigUse
    local t = C.useTab
    if not (w and frame and frame:IsShown() and settings().itemButton and not C.demo) then
        if t then
            local was = t:IsShown()
            t:Hide()
            t.btn:Hide()
            t.itemID = nil
            -- (the arrow's panel stood under it: up again)
            if was and ns.ArrowPanel then ns.ArrowPanel.Anchor() end
        end
        return
    end
    if not t then
        t = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        t:SetSize(C.USE_TAB_W, C.USE_TAB_H)
        -- A gold strip on the outer edge with a soft gold shade fading in from it, the icon in a dark frame with
        -- the cooldown sweep and a glow when ready, two short lines.
        t.shade = t:CreateTexture(nil, "BACKGROUND", nil, 1)
        t.shade:SetWidth(60)
        t.edge = t:CreateTexture(nil, "BORDER")
        t.edge:SetWidth(2)
        t.iconBg = t:CreateTexture(nil, "BORDER")
        t.iconBg:SetSize(C.USE_TAB_ICON + 2, C.USE_TAB_ICON + 2)
        t.icon = t:CreateTexture(nil, "ARTWORK")
        t.icon:SetSize(C.USE_TAB_ICON, C.USE_TAB_ICON)
        t.icon:SetPoint("CENTER", t.iconBg, "CENTER")
        t.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        t.cd = CreateFrame("Cooldown", nil, t, "CooldownFrameTemplate")
        t.cd:SetAllPoints(t.icon)
        if t.cd.SetHideCountdownNumbers then t.cd:SetHideCountdownNumbers(true) end
        t.glow = t:CreateTexture(nil, "OVERLAY")
        t.glow:SetTexture("Interface/Buttons/UI-ActionButton-Border")
        t.glow:SetBlendMode("ADD")
        t.glow:SetPoint("CENTER", t.icon, "CENTER")
        t.glow:SetSize(C.USE_TAB_ICON * 1.85, C.USE_TAB_ICON * 1.85)
        t.glow:Hide()
        t.pulse = t.glow:CreateAnimationGroup()
        t.pulse:SetLooping("BOUNCE")
        local fade = t.pulse:CreateAnimation("Alpha")
        fade:SetFromAlpha(0.9)
        fade:SetToAlpha(0.25)
        fade:SetDuration(0.8)
        t.title = t:CreateFontString(nil, "OVERLAY", FONT_TEXT)
        t.title:SetWordWrap(false)
        t.sub = t:CreateFontString(nil, "OVERLAY", FONT_TEXT)
        t.sub:SetWordWrap(false)
        t.btn = makeItemButton(nil, C.USE_TAB_ICON)
        t:SetScript("OnUpdate", function(self, elapsed)
            if self.p < 1 then
                self.p = math.min(1, self.p + elapsed / C.USE_TAB_TIME)
                C.placeUseTab(self)
            else
                -- The tracker dragged or resized: the button follows (a few times a second is enough).
                self.since = (self.since or 0) + elapsed
                if self.since > 0.2 then
                    self.since = 0
                    C.placeUseTab(self)
                    C.useTabCooldown(self)
                end
            end
        end)
        C.useTab = t
    end
    local side = C.tipSideFor(nil, frame)
    local fresh = not t:IsShown() or t.itemID ~= w.item.itemID
    if fresh then t.p = 0 end
    t.side, t.itemID = side, w.item.itemID
    -- Under the tracker, so it slides out from behind it.
    t:SetFrameStrata(frame:GetFrameStrata())
    t:SetFrameLevel(math.max(0, frame:GetFrameLevel() - 1))
    C.setBackdrop(t)
    local a = C.accent
    t.edge:SetColorTexture(a[1], a[2], a[3], 0.95)
    t.glow:SetVertexColor(a[1], a[2], a[3])
    t.shade:SetColorTexture(1, 1, 1, 1)
    local inner, outer = 0, 0.16
    local fromA, toA = side == "left" and outer or inner, side == "left" and inner or outer
    local okG = CreateColor and t.shade.SetGradient
        and pcall(t.shade.SetGradient, t.shade, "HORIZONTAL", CreateColor(a[1], a[2], a[3], fromA),
            CreateColor(a[1], a[2], a[3], toA))
    if not okG then
        if t.shade.SetGradientAlpha then
            pcall(t.shade.SetGradientAlpha, t.shade, "HORIZONTAL", a[1], a[2], a[3], fromA, a[1], a[2], a[3], toA)
        else
            t.shade:SetColorTexture(a[1], a[2], a[3], 0.08)
        end
    end
    t.iconBg:SetColorTexture(C.itemBorder[1], C.itemBorder[2], C.itemBorder[3], 1)
    local pad, gap = 5, 6
    local textW = C.USE_TAB_W - C.USE_TAB_ICON - pad * 2 - gap - 4
    local just = side == "left" and "LEFT" or "RIGHT"
    for _, r in ipairs({ t.edge, t.shade, t.iconBg, t.title, t.sub }) do r:ClearAllPoints() end
    if side == "left" then
        t.edge:SetPoint("TOPLEFT", 1, -1)
        t.edge:SetPoint("BOTTOMLEFT", 1, 1)
        t.shade:SetPoint("TOPLEFT", t.edge, "TOPRIGHT")
        t.shade:SetPoint("BOTTOMLEFT", t.edge, "BOTTOMRIGHT")
        t.iconBg:SetPoint("LEFT", t, "LEFT", pad + 2, 0)
        t.title:SetPoint("TOPLEFT", t.iconBg, "TOPRIGHT", gap, -1)
    else
        t.edge:SetPoint("TOPRIGHT", -1, -1)
        t.edge:SetPoint("BOTTOMRIGHT", -1, 1)
        t.shade:SetPoint("TOPRIGHT", t.edge, "TOPLEFT")
        t.shade:SetPoint("BOTTOMRIGHT", t.edge, "BOTTOMLEFT")
        t.iconBg:SetPoint("RIGHT", t, "RIGHT", -pad - 2, 0)
        t.title:SetPoint("TOPRIGHT", t.iconBg, "TOPLEFT", -gap, -1)
    end
    t.sub:SetPoint(side == "left" and "BOTTOMLEFT" or "BOTTOMRIGHT", t.iconBg,
        side == "left" and "BOTTOMRIGHT" or "BOTTOMLEFT", side == "left" and gap or -gap, 0)
    t.title:SetWidth(textW)
    t.sub:SetWidth(textW)
    t.title:SetJustifyH(just)
    t.sub:SetJustifyH(just)
    t.title:SetText(w.name or "?")
    t.title:SetTextColor(a[1], a[2], a[3])
    t.baseSub = w.sub or L.QT_USE_TAB_SUB
    t.subFn = w.subFn
    t.icon:SetTexture((getIcon and getIcon(w.item.itemID)) or 134400)
    armItem(t.btn, w)
    t.btn:SetAlpha(1)
    local was = t:IsShown()
    t:Show()
    C.useTabCooldown(t)
    C.placeUseTab(t)
    -- (the arrow's panel goes under it, on the same side)
    if not was and ns.ArrowPanel then ns.ArrowPanel.Anchor() end
end

-- In combat the item buttons cannot move or hide (secure): one whose quest line moved away or went (the list
-- changed under it) would stand by another quest. It goes see-through until the fight ends and it is placed again.
function C.fadeStaleItems()
    local visible = frame and frame:IsShown() and scroll:IsShown()
    for _, b in ipairs(itemButtons) do
        if b:IsShown() then
            local keep = false
            if visible then
                for _, w in ipairs(wants) do
                    local l = w.line
                    if w.questID == b.questID and w.item.itemID == b.itemID and l and l:IsVisible() then
                        local lt, ll = l:GetTop(), l:GetLeft()
                        local s = l:GetEffectiveScale() / b:GetEffectiveScale()
                        if lt and ll and math.abs(ll * s - ITEM_SIZE - 4 - (b.px or 0)) < 1
                            and math.abs(lt * s + 2 - (b.py or 0)) < 1 then
                            keep = true
                            break
                        end
                    end
                end
            end
            b:SetAlpha(keep and 1 or 0)
        end
    end
end

function syncItems(moveOnly)
    if moveOnly ~= true then moveOnly = false end
    if InCombatLockdown() then
        syncPending = true
        C.fadeStaleItems()
        return
    end
    syncPending = false
    local n = 0
    if frame and frame:IsShown() and scroll:IsShown() then
        local top, bottom = scroll:GetTop(), scroll:GetBottom()
        for _, w in ipairs(wants) do
            local l = w.line
            local lt, ll = l and l:IsVisible() and l:GetTop(), l and l:GetLeft()
            local itemH = l and (ITEM_SIZE / (l:GetEffectiveScale() / UIParent:GetEffectiveScale()))
            if top and lt and ll and lt <= top + 0.5 and lt - itemH >= bottom - 0.5 then
                n = n + 1
                local b = itemButtons[n]
                if not b then
                    b = makeItemButton(nil, ITEM_SIZE)
                    itemButtons[n] = b
                end
                local s = l:GetEffectiveScale() / b:GetEffectiveScale()
                local px, py = ll * s - ITEM_SIZE - 4, lt * s + 2
                if b.px ~= px or b.py ~= py then
                    b.px, b.py = px, py
                    b:ClearAllPoints()
                    -- The line's coordinates are in its own scale; the button's size and gaps in the button's.
                    b:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", px, py)
                end
                if not (moveOnly and b.armedW == w and b:IsShown()) then
                    b:SetFrameLevel(frame:GetFrameLevel() + 20)
                    armItem(b, w)
                    b:Show()
                end
                b:SetAlpha(1)
            end
        end
    end
    for i = n + 1, #itemButtons do
        local b = itemButtons[i]
        if b:IsShown() then b:Hide() end
        b.armedW = nil
    end
    C.syncUseTab()
    if moveOnly then return end

    if big then
        -- Only where it is to be used (a mob for it in sight, the spot, the target in range).
        local pick
        if settings().itemButton and frame and frame:IsShown() then
            for _, w in ipairs(wants) do
                if nowState[w.questID] then
                    pick = w
                    break
                end
            end
        end
        if pick then
            armItem(big, pick)
            big:Show()
        else
            big:Hide()
            -- The key binding clicks the button even when hidden: it must not use a stale item.
            if big.itemID then
                big:SetAttribute("item", nil)
                big.itemID = nil
            end
        end
    end
    refreshGlows()
end

-- Runs a few times a second: which items should be used right here, right now.
do
    local npcsBuf, posBuf, seenBuf = {}, {}, {}
    -- Read at most once per check, only when asked for (the same two functions every tick: no garbage).
    local npcs, pos
    local function getNpcs()
        if npcs == nil then npcs = nearbyNpcs(npcsBuf) end
        return npcs
    end
    local function getPos()
        if pos == nil then pos = playerPos(posBuf) or false end
        return pos or nil
    end
    local checkNowBody
    function checkNow()
        if C.perfOn then return C.perfRun("checkNow", checkNowBody) end
        return checkNowBody()
    end
    function checkNowBody()
        local s = settings()
        local changed = false
        if #wants == 0 or C.demo or C.onTaxi() or UnitIsDeadOrGhost("player") or not (s.itemAlert or s.itemButton) then
            if next(nowState) then
                wipe(nowState)
                changed = true
            end
        else
            npcs, pos = nil, nil
            wipe(seenBuf)
            for _, w in ipairs(wants) do
                seenBuf[w.questID] = true
                local now, mob, dist = isNow(w, getNpcs, getPos)
                if now ~= (nowState[w.questID] == true) then
                    nowState[w.questID] = now or nil
                    changed = true
                    if now then alertNow(w, mob, dist) end
                elseif now and dist and alertFrame and alertFrame:IsShown() and alertFrame.questID == w.questID then
                    alertFrame.updateDist(dist)
                end
            end
            for questID in pairs(nowState) do
                if not seenBuf[questID] then
                    nowState[questID] = nil
                    changed = true
                end
            end
        end
        if alertFrame and alertFrame:IsShown() and not alertFrame.pinned
            and type(alertFrame.questID) == "number" and alertFrame.questID > 0
            and not nowState[alertFrame.questID] and not C.questObjectiveHere(alertFrame.questID) then
            alertFrame:Hide()
        end
        if changed then
            refreshGlows()
            queueRender() -- the "USE NOW" mark on the title; also lets the big button switch items out of combat
        end
    end
end
end -- (item buttons scope)

---------------------------------------------------------------------------
-- Where objectives come from (shown in dungeons, optionally everywhere)
---------------------------------------------------------------------------

local isBoss -- defined with the journal below
local objectiveSources, objectiveRates
do
local npcAreaCache, sourceCache, sourceEmptyAt = {}, {}, {}
local rateCache, rateEmptyAt, RATE_RETRY = {}, {}, 30

function C.npcAreas(id)
    local set = npcAreaCache[id]
    if not set then
        set = {}
        addNpc(set, id)
        npcAreaCache[id] = set
    end
    return set
end

function C.dropRatesOn()
    return settings().dropRates ~= false
end

-- Up to three names, the ones in the current area first (inside a dungeon: its own mobs), bosses first, then the
-- best drop chance, each with its chance to drop the item.
local function dropNames(npcs, item)
    local inArea, other, seen = {}, {}, {}
    local rates = item and C.dropRatesOn()
    for i = 1, math.min(#npcs, 40) do
        local npc = npcs[i]
        local n = field(QDB.Npc, npc, "name")
        if n and not seen[n] then
            seen[n] = true
            local boss = isBoss(npc)
            local tags = {}
            if boss then tags[#tags + 1] = L.QT_BOSS end
            local raw = item and ns.DropRate(item, npc)
            local rate = rates and ns.FormatDropRate(raw)
            if rate then tags[#tags + 1] = rate end
            local entry = { name = #tags > 0 and (n .. " (" .. table.concat(tags, ", ") .. ")") or n, boss = boss,
                rate = raw or -1 }
            if here.area and C.npcAreas(npc)[here.area] then
                inArea[#inArea + 1] = entry
            else
                other[#other + 1] = entry
            end
        end
    end
    local list = #inArea > 0 and inArea or other
    table.sort(list, function(a, b)
        if a.boss ~= b.boss then return a.boss end
        if a.rate ~= b.rate then return a.rate > b.rate end -- the best chance first: where to farm
        return a.name < b.name
    end)
    local out = {}
    for i = 1, math.min(3, #list) do out[i] = list[i].name end
    if #out == 0 then return nil end
    local text = table.concat(out, ", ")
    if #list > 3 then text = text .. " +" .. (#list - 3) end
    return text
end

local function objectNames(objects)
    local out, seen = {}, {}
    for i = 1, math.min(#objects, 20) do
        local n = field(QDB.Object, objects[i], "name")
        if n and not seen[n] then
            seen[n] = true
            out[#out + 1] = n
            if #out == 3 then break end
        end
    end
    return #out > 0 and table.concat(out, ", ") or nil
end

-- { key = lowercased name found in the objective text, text = hint } per objective with a source worth naming.
function objectiveSources(questID)
    local key = questID .. ":" .. tostring(here.area) .. (C.dropRatesOn() and ":r" or "")
    local cached = sourceCache[key]
    if cached and (#cached > 0 or GetTime() - (sourceEmptyAt[key] or 0) < RATE_RETRY) then return cached end
    local list = {}
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) == "table" then
        for _, e in ipairs(o[3] or {}) do
            local name = field(QDB.Item, e[1], "name")
            if name then
                local parts = {}
                local drops = dropNames(field(QDB.Item, e[1], "npcDrops") or {}, e[1])
                if drops then parts[#parts + 1] = L.QT_DROP:format(drops) end
                local objects = objectNames(field(QDB.Item, e[1], "objectDrops") or {})
                if objects then parts[#parts + 1] = L.QT_FROM_OBJECT:format(objects) end
                -- A boss drop: in which dungeon (that is where the item has to drop).
                local bosses = C.itemBossSources(e[1])
                local inDungeon = bosses and bosses[1].dungeonName
                if inDungeon and bosses[1].dungeon ~= here.area then
                    parts[#parts + 1] = L.QT_SRC_IN_DUNGEON:format(inDungeon)
                elseif not bosses then
                    -- Trash of one dungeon (Blackrock Bracer: Upper Blackrock Spire): name it, wing included.
                    local wing = C.droppersWing(e[1])
                    if wing then parts[#parts + 1] = L.QT_SRC_IN_DUNGEON:format(wing) end
                end
                if #parts > 0 then
                    list[#list + 1] = { key = name:lower(), text = table.concat(parts, "; "), itemID = e[1],
                        boss = bosses and true or nil }
                end
            end
        end
        for _, e in ipairs(o[2] or {}) do
            local name = field(QDB.Object, e[1], "name")
            if name then list[#list + 1] = { key = name:lower(), text = L.QT_FROM_OBJECT:format(name) } end
        end
        for _, e in ipairs(o[1] or {}) do
            local name = field(QDB.Npc, e[1], "name")
            if name and isBoss(e[1]) then
                list[#list + 1] = { key = name:lower(), text = L.QT_BOSS_HINT }
            end
        end
    end
    sourceCache[key] = list
    sourceEmptyAt[key] = #list == 0 and GetTime() or nil
    return list
end

-- { key = lowercased item name, text = "34%" or "12-45%" } per item objective whose drop chance is known: the
-- mobs in the current area count when some drop it here, else all of them.
function objectiveRates(questID)
    if not C.dropRatesOn() then return nil end
    local key = questID .. ":" .. tostring(here.area)
    local cached = rateCache[key]
    -- (an empty result is asked again after a while: the drop tables may not have been ready yet)
    if cached and (#cached > 0 or GetTime() - (rateEmptyAt[key] or 0) < RATE_RETRY) then return cached end
    local list = {}
    local o = field(QDB.Quest, questID, "objectives")
    for _, e in ipairs(type(o) == "table" and o[3] or {}) do
        local name = field(QDB.Item, e[1], "name")
        local npcs = field(QDB.Item, e[1], "npcDrops")
        if name and type(npcs) == "table" then
            local lo, hi, loHere, hiHere
            for i = 1, math.min(#npcs, 40) do
                local r = ns.DropRate(e[1], npcs[i])
                if r then
                    lo, hi = math.min(lo or r, r), math.max(hi or r, r)
                    if here.area and C.npcAreas(npcs[i])[here.area] then
                        loHere, hiHere = math.min(loHere or r, r), math.max(hiHere or r, r)
                    end
                end
            end
            if loHere then lo, hi = loHere, hiHere end
            if lo then
                local a, b = ns.FormatDropRate(lo), ns.FormatDropRate(hi)
                list[#list + 1] = { key = name:lower(), text = a == b and a or (a:gsub("%%$", "") .. "-" .. b) }
            end
        end
    end
    rateCache[key] = list
    rateEmptyAt[key] = #list == 0 and GetTime() or nil
    return list
end

-- A mob worth an alert and a hint: a rare, or one with only a few spawn points (easy to miss).
-- An NPC friendly to the player's own faction (a quest giver, a guard): not something to kill. One friendly only
-- to the other faction is a fair target.
-- (both read static database fields: kept per NPC, the faction once known)
do
local friendlyCache, notableCache, myFactionKey = {}, {}, nil
function C.friendlyOnly(npc)
    if not npc then return false end
    local hit = friendlyCache[npc]
    if hit ~= nil then return hit end
    local f = field(QDB.Npc, npc, "friendlyToFaction")
    if f == "AH" then
        hit = true
    else
        if not myFactionKey then
            local faction = UnitFactionGroup("player")
            if faction == "Alliance" then myFactionKey = "A" elseif faction == "Horde" then myFactionKey = "H" end
        end
        hit = f ~= nil and f == (myFactionKey or (UnitFactionGroup("player") == "Alliance" and "A" or "H"))
    end
    friendlyCache[npc] = hit
    return hit
end

function C.isNotable(npc)
    if not npc then return false end
    local hit = notableCache[npc]
    if hit ~= nil then return hit end
    local rank = field(QDB.Npc, npc, "rank")
    if rank == 2 or rank == 4 then
        hit = true
    else
        local spawns = field(QDB.Npc, npc, "spawns")
        local n = 0
        if type(spawns) == "table" then
            for _, coords in pairs(spawns) do n = n + (type(coords) == "table" and #coords or 0) end
        end
        hit = n > 0 and n <= 3
    end
    notableCache[npc] = hit
    return hit
end
end

-- What the details window shows under "What to look for": the quest's monster and object objectives, the sole
-- sources (at most 3) of its item objectives, and the places of "go to" objectives (trigger / extra objectives).
-- { kind = "npc" / "obj" / "spot", ent, id, name, spawns (spots), keys (objective names), items, drops }. At most 4.
function C.npcScore(npc)
    local score = 0
    local spawns = field(QDB.Npc, npc, "spawns")
    if type(spawns) == "table" and next(spawns) ~= nil then score = score + 4 end
    local lo = field(QDB.Npc, npc, "minLevel")
    if type(lo) == "number" and lo > 0 and lo < 999 then score = score + 2 end
    local z = field(QDB.Npc, npc, "zoneID")
    if type(z) == "number" and z > 0 then score = score + 1 end
    return score
end
-- Dungeon trash the Dungeon Journal's wing list misses (Blackrock Spire: one instance, two wings on Forever).
local WING_FIX = {}
for _, id in ipairs({ 9096, 9817, 9818, 9819, 10316, 10317, 10318, 10319, 10429, 10509, 10742, 10899 }) do
    WING_FIX[id] = "Upper Blackrock Spire"
end
for _, id in ipairs({ 9043, 9044, 9045, 9097, 9098, 9257, 9258, 9259, 9260, 9261, 9262, 9263, 9264, 9583, 9596,
    9692, 9693, 9716, 9717, 9718, 9736 }) do
    WING_FIX[id] = "Lower Blackrock Spire"
end

-- The dungeon (its wing, when the Dungeon Journal or our list knows it) a mob is in; nil outside dungeons.
function C.npcWing(npc)
    if not npc then return nil end
    local fdj = _G.ForeverDungeonJournal_NS
    local trash = type(fdj) == "table" and fdj.RunLogWingTrash
    for wing, ids in pairs(type(trash) == "table" and trash or C.none) do
        if type(ids) == "table" and ids[npc] then return wing end
    end
    if WING_FIX[npc] then return WING_FIX[npc] end
    local area = C.npcDungeon(npc)
    return area and areaName(area) or nil
end

-- The one dungeon (wing) an item's best droppers are all in, or nil (open world, or spread over several).
function C.droppersWing(itemID)
    local npcs = field(QDB.Item, itemID, "npcDrops")
    if type(npcs) ~= "table" or #npcs == 0 then return nil end
    local best = #npcs > 3 and C.bestDroppers(itemID, npcs, 3) or npcs
    local wing
    for _, npc in ipairs(best) do
        local w = C.npcWing(npc)
        if not w or (wing and w ~= wing) then return nil end
        wing = w
    end
    return wing
end

-- Up to `max` of an item's droppers with the best known Forever drop chance, best first: hostile mobs with a place
-- on the map, one per name. Empty when no chance is known (then no pick would be better than a guess).
function C.bestDroppers(itemID, npcs, max)
    local ranked, seen = {}, {}
    for i = 1, math.min(#npcs, 80) do
        local npc = npcs[i]
        local r = ns.DropRate and ns.DropRate(itemID, npc)
        local n = r and field(QDB.Npc, npc, "name")
        local spawns = n and field(QDB.Npc, npc, "spawns")
        if n and not seen[n] and type(spawns) == "table" and next(spawns) and not C.friendlyOnly(npc) then
            seen[n] = true
            ranked[#ranked + 1] = { npc = npc, rate = r }
        end
    end
    table.sort(ranked, function(a, b)
        if a.rate ~= b.rate then return a.rate > b.rate end
        return a.npc < b.npc
    end)
    local out = {}
    for i = 1, math.min(max, #ranked) do out[i] = ranked[i].npc end
    return out
end

-- The vendor to buy from among an item's vendors: one of the player's side, in this zone first; nil if none.
function C.vendorFor(vendors)
    local first
    for i = 1, math.min(#vendors, 60) do
        local npc = vendors[i]
        local spawns = C.friendlyNpc and C.friendlyNpc(npc) and field(QDB.Npc, npc, "spawns")
        if type(spawns) == "table" and next(spawns) then
            if here.area then
                for area in pairs(spawns) do
                    if canon(area) == here.area then return npc end
                end
            end
            first = first or npc
        end
    end
    return first
end

local lookCache = {}
function C.lookTargets(questID)
    local cached = lookCache[questID]
    if cached then return cached end
    local list, byKey = {}, {}
    local function add(kind, ent, id, key, isItem, drop, itemID)
        if not id then return end
        local name = field(ent, id, "name")
        if not name then return end
        local k = kind == "npc" and ("npc:" .. name:lower()) or (kind .. id)
        local t = byKey[k]
        if not t then
            if #list >= 4 then return end
            t = { kind = kind, ent = ent, id = id, name = name, keys = {}, items = {}, drops = {}, seenKeys = {} }
            byKey[k] = t
            list[#list + 1] = t
        elseif kind == "npc" and id ~= t.id then
            if C.npcScore(id) > C.npcScore(t.id) then
                t.id = id
                if drop and itemID and ns.DropRate and C.dropRatesOn() and not C.friendlyOnly(id) then
                    local r = ns.DropRate(itemID, id)
                    drop = r and ("%s (%s)"):format(key, ns.FormatDropRate(r)) or key
                end
            else
                return
            end
        end
        if key then
            if not t.seenKeys[key] then
                t.seenKeys[key] = true
                t.keys[#t.keys + 1] = key
                if isItem then t.items[#t.items + 1] = key end
                if drop then t.drops[#t.drops + 1] = drop end
            elseif kind == "npc" and drop then
                for idx, d in ipairs(t.drops) do
                    if d == key or d:sub(1, #key + 2) == key .. " (" then
                        t.drops[idx] = drop
                        break
                    end
                end
            end
        end
        return t
    end
    local function spot(name, spawns)
        if type(spawns) ~= "table" or not next(spawns) or #list >= 4 then return end
        list[#list + 1] = { kind = "spot", name = type(name) == "string" and name ~= "" and name or L.QT_D_SPOT_NAME,
            spawns = spawns, keys = {}, items = {}, drops = {} }
    end
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) == "table" then
        for _, e in ipairs(o[1] or {}) do add("npc", QDB.Npc, e[1], field(QDB.Npc, e[1], "name")) end
        for _, e in ipairs(o[2] or {}) do add("obj", QDB.Object, e[1], field(QDB.Object, e[1], "name")) end
        for _, e in ipairs(o[3] or {}) do
            local iname = field(QDB.Item, e[1], "name")
            local npcs = field(QDB.Item, e[1], "npcDrops")
            if iname and type(npcs) == "table" and #npcs > 0 and #npcs <= 3 then
                for _, npc in ipairs(npcs) do
                    local r = ns.DropRate and C.dropRatesOn() and not C.friendlyOnly(npc) and ns.DropRate(e[1], npc)
                    add("npc", QDB.Npc, npc, iname, true, r and ("%s (%s)"):format(iname, ns.FormatDropRate(r)) or iname, e[1])
                end
            elseif iname and type(npcs) == "table" and #npcs > 3 then
                -- Many droppers (Blackrock Bracer: ~35 mobs): the three with the best known Forever chance that
                -- have a place on the map, so the player knows where to farm. Without known chances: none.
                for _, npc in ipairs(C.bestDroppers(e[1], npcs, 3)) do
                    local r = C.dropRatesOn() and ns.DropRate(e[1], npc)
                    add("npc", QDB.Npc, npc, iname, true, r and ("%s (%s)"):format(iname, ns.FormatDropRate(r)) or iname, e[1])
                end
            end
            local objects = field(QDB.Item, e[1], "objectDrops")
            if iname and type(objects) == "table" and #objects > 0 and #objects <= 3 then
                for _, ob in ipairs(objects) do add("obj", QDB.Object, ob, iname, true, iname) end
            end
            -- Bought: the vendor of the player's side (in this zone first), with what it sells and the price.
            local vendors = iname and not (C.fromContainer and C.fromContainer(e[1])) and field(QDB.Item, e[1], "vendors")
            local vendor = type(vendors) == "table" and C.vendorFor(vendors)
            if vendor then
                local t = add("npc", QDB.Npc, vendor, iname, true, nil, e[1])
                if t then
                    t.vendor = true
                    t.sells = t.sells or {}
                    t.sells[#t.sells + 1] = e[1]
                end
            end
        end
    end
    local trigger = field(QDB.Quest, questID, "triggerEnd")
    if type(trigger) == "table" then spot(trigger[1], trigger[2]) end
    for _, e in ipairs(field(QDB.Quest, questID, "extraObjectives") or {}) do
        if type(e) == "table" then spot(e[3], e[1]) end
    end
    lookCache[questID] = list
    return list
end

-- Where the game itself marks a quest on the map (its own objective / turn-in marker): { map, x, y (percent) } or
-- nil. Preferred over anything guessed from the database, which is wrong for some quests (an NPC an item is handed
-- to, not killed). Tries the quest's next waypoint, then its marker on the player's map and the maps above it.
function C.blizzPoint(questID)
    if not (questID and C_QuestLog and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(questID)) then
        return nil
    end
    if C_QuestLog.GetNextWaypoint then
        local ok, map, x, y = pcall(C_QuestLog.GetNextWaypoint, questID)
        if ok and type(map) == "number" and type(x) == "number" and type(y) == "number" then
            return { map = map, x = x * 100, y = y * 100 }
        end
    end
    if C_QuestLog.GetQuestsOnMap and C_Map and C_Map.GetBestMapForUnit then
        local map = C_Map.GetBestMapForUnit("player")
        for _ = 1, 4 do
            if not map or map == 0 then break end
            local ok, list = pcall(C_QuestLog.GetQuestsOnMap, map)
            for _, q in ipairs(ok and type(list) == "table" and list or C.none) do
                if q.questID == questID and type(q.x) == "number" and type(q.y) == "number" then
                    return { map = map, x = q.x * 100, y = q.y * 100 }
                end
            end
            local info = C_Map.GetMapInfo and C_Map.GetMapInfo(map)
            map = info and info.parentMapID
        end
    end
    return nil
end

-- A place the objective text names ("... for Pixel in Splintertree Post"): a sub-zone has no coordinates of its own,
-- so the spot is where the quest's turn-in (or giver) stands inside that zone, preferring the NPC the text names.
-- Returns the text with the place in blue and { name, map, x, y (percent) }, or the text unchanged.
local PLACE_BLUE = "|cff4db8ff"
local placeCache = {}
function C.placeLink(questID, s)
    if type(s) ~= "string" or s == "" or not (C_Map and C_Map.GetAreaInfo) then return s end
    local key = questID .. ":" .. s
    local hit = placeCache[key]
    if hit == nil then
        hit = false
        loadZones()
        local words = {}
        for w in s:gmatch("%S+") do words[#words + 1] = w end
        local lower = s:lower()
        for n = math.min(4, #words), 1, -1 do
            for i = 1, #words - n + 1 do
                local name = table.concat(words, " ", i, i + n - 1):gsub("[%.,;:!%?%)%(\"]+$", ""):gsub("^[%(\"]+", "")
                if name:match("^%u") then
                    local area = areaByName(name)
                    local zoneArea = area and canon(area)
                    if area and zoneArea ~= area then
                        local best
                        for _, mode in ipairs({ "turnin", "giver" }) do
                            for _, g in ipairs(C.questGroups and C.questGroups(questID, mode) or C.none) do
                                for _, p in ipairs(g.pts) do
                                    if p.map and canon(p.area) == zoneArea then
                                        local named = g.label and lower:find(g.label:lower(), 1, true) and true or false
                                        if not best or (named and not best.named) then
                                            best = { name = name, map = p.map, x = p.x, y = p.y, named = named }
                                        end
                                    end
                                end
                            end
                        end
                        if best then hit = best break end
                    end
                end
            end
            if hit then break end
        end
        placeCache[key] = hit
    end
    if not hit then return s end
    local a, b = s:find(hit.name, 1, true)
    if not a then return s end
    local game = C.blizzPoint(questID)
    if game then hit.map, hit.x, hit.y = game.map, game.x, game.y end
    return s:sub(1, a - 1) .. PLACE_BLUE .. hit.name .. "|r" .. s:sub(b + 1), hit
end

-- Whether a target is still worth looking for: false once every objective it serves is finished (an objective
-- the log does not show - not taken yet, or a "go to" place - counts as open).
function C.lookOpen(questID, t)
    if #t.keys == 0 then return true end
    local objectives = C_QuestLog.GetQuestObjectives(questID) or C.none
    for _, key in ipairs(t.keys) do
        local lower, found = C.lower(key), false
        for _, obj in ipairs(objectives) do
            if obj.text and C.lower(obj.text):find(lower, 1, true) then
                found = true
                if not obj.finished then return true end
            end
        end
        if not found then return true end
    end
    return false
end

-- { key = lowercased item name, text } for the item objectives whose only source is a notable (rare) mob, so the
-- tracker can say who drops it even outside dungeons.
local hintCache = {}

-- Quest items a friendly NPC does not just hand over but trades for another item (the database has no such link).
-- Keyed by the lowercased item name: what the player must bring, and where to get it.
C.TRADES = {
    ["warsong saw blades"] = { bring = "Deadly Blunderbuss", how = "made by an engineer" },
}

function C.tradeText(itemName, npcName)
    local t = itemName and C.TRADES[itemName:lower()]
    if not t then return nil end
    return L.QT_HINT_TRADE:format(t.bring, t.how, npcName or "?")
end

function C.rareHints(questID)
    local cached = hintCache[questID]
    if cached then return cached end
    local list = {}
    for _, t in ipairs(C.lookTargets(questID)) do
        if t.kind == "npc" and #t.items > 0 and C.isNotable(t.id) and not t.vendor then
            local rank = field(QDB.Npc, t.id, "rank")
            local fmt = (rank == 2 or rank == 4) and L.QT_HINT_DROPPED_RARE or L.QT_HINT_DROPPED
            if C.friendlyOnly(t.id) then fmt = L.QT_HINT_GIVEN end
            for _, item in ipairs(t.items) do
                local text = C.friendlyOnly(t.id) and C.tradeText(item, t.name) or fmt:format(t.name)
                list[#list + 1] = { key = item:lower(), text = text }
            end
        end
    end
    hintCache[questID] = list
    return list
end
end -- objective sources

---------------------------------------------------------------------------
-- Dungeon Journal (ForeverDungeonJournal, optional): its hand-written quest guide - what exactly to do, notes,
-- warnings, where to pick the quest up and turn it in. Checked by its author against Wowhead, Icy Veins and the
-- game, so it is preferred over anything derived here. Read straight from its data tables.
---------------------------------------------------------------------------

local function journal()
    local fdj = _G.ForeverDungeonJournal_NS
    if type(fdj) == "table" and type(fdj.DB) == "table" then return fdj end
    return nil
end

local journalQuest
do
local journalIndex -- questID -> { dungeon = journal dungeon key or nil, q = entry }
function journalQuest(questID)
    local fdj = journal()
    if not fdj then return nil end
    if not journalIndex then
        journalIndex = {}
        for dungeon, d in pairs(fdj.DB) do
            if type(d) == "table" and type(d.quests) == "table" then
                for _, q in ipairs(d.quests) do
                    if type(q) == "table" and q.id and not journalIndex[q.id] then
                        journalIndex[q.id] = { dungeon = dungeon, q = q }
                    end
                end
            end
        end
        -- Steps of the chains leading to dungeon quests (often done outside the dungeon).
        if type(fdj.QUEST_PREREQ_DETAILS) == "table" then
            for id, q in pairs(fdj.QUEST_PREREQ_DETAILS) do
                if type(q) == "table" and not journalIndex[id] then journalIndex[id] = { q = q } end
            end
        end
    end
    return journalIndex[questID]
end
end
C.journalQuest = journalQuest

-- A boss: the journal's boss list, else QuestieDB's rank 3. The database alone is not enough: it comes from the
-- classic data, where most dungeon bosses are plain elites (rank 1).
do
local journalBosses
function C.isNativeBoss(npc)
    if not npc then return false end
    if not journalBosses then
        journalBosses = {}
        local fdj = journal()
        for _, d in pairs(fdj and fdj.DB or {}) do
            for _, b in ipairs(type(d) == "table" and type(d.bosses) == "table" and d.bosses or {}) do
                if type(b) == "table" and b.npcID then journalBosses[b.npcID] = true end
            end
        end
    end
    return journalBosses[npc] == true or field(QDB.Npc, npc, "rank") == 3
end
end

isBoss = function(npc)
    if C.isNativeBoss(npc) then return true end
    local wwt = _G.WhoWonThatAPI
    if type(wwt) == "table" and type(wwt.IsBossNPC) == "function" then
        local ok, boss = pcall(wwt.IsBossNPC, npc)
        if ok and boss then return true end
    end
    return false
end

-- One text field of a journal quest, in the client's language when the journal has it translated.
local function journalText(questID, entry, key)
    local fdj = journal()
    local loc = fdj and type(fdj.ContentLocales) == "table" and fdj.ContentLocales[GetLocale()]
    local quests = type(loc) == "table" and loc.quests
    local t = type(quests) == "table" and quests[questID]
    local text = (type(t) == "table" and t[key]) or entry.q[key]
    if type(text) == "string" and text ~= "" then return text end
    return nil
end

-- An item reference in the journal: { itemID, name, count, how to get it }.
local function journalItem(ref)
    if type(ref) ~= "table" or not ref[2] then return nil end
    return ref[4] and (ref[2] .. " - " .. ref[4]) or ref[2]
end

local function openJournal(questID)
    local entry = journalQuest(questID)
    local fdj = journal()
    if not (entry and entry.dungeon and fdj and type(fdj.OpenQuestPage) == "function") then return false end
    if InCombatLockdown() then return false end
    pcall(fdj.OpenQuestPage, entry.dungeon, questID)
    return true
end

-- A journal map point { mapID, x, y (0-1), label } as a TomTom waypoint.
local function journalWaypoint(point, title)
    local tom = _G.TomTom
    if not (tom and tom.AddWaypoint and type(point) == "table" and point.mapID and point.x) then return false end
    tom:AddWaypoint(point.mapID, point.x, point.y, { title = point.label or title, from = L.QT_TITLE, crazy = true })
    return true
end

local function journalStartPoint(questID)
    local fdj = journal()
    local maps = fdj and fdj.QUEST_START_MAPS
    local point = type(maps) == "table" and maps[questID]
    if point then return point end
    local entry = journalQuest(questID)
    return entry and (entry.q.startMap or entry.q.map)
end

-- A dungeon quest still to be taken (a row of C.dungeonPlan): a waypoint where to get it - the giver (the journal's
-- point, else the database's), or the dungeon's entrance for one picked up inside.
local goThere -- (below: Waypoints)
function C.goTake(r)
    -- On the way (Route.lua): the giver the detour was measured to.
    if r.pickup and r.map and r.x then
        C.waypoint(r.map, r.x, r.y, (r.giver or "?") .. " - " .. (r.name or ""))
        ns.say(L.QT_GO_POINT:format(r.giver or r.name or "?"))
        return
    end
    local fdj = journal()
    local d = r.dungeon and fdj and fdj.DB[r.dungeon]
    local toEntrance = r.inside and not r.here and type(d) == "table" and type(d.entrance) == "table"
    local point = toEntrance and d.entrance or journalStartPoint(r.id)
    if point and journalWaypoint(point, r.name) then
        ns.say(L.QT_GO_POINT:format(point.label or r.name))
        return
    end
    if point and point.mapID and point.x and C_Map and C_Map.SetUserWaypoint and UiMapPoint then
        local ok = pcall(C_Map.SetUserWaypoint, UiMapPoint.CreateFromCoordinates(point.mapID, point.x, point.y))
        if ok then
            if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
                pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true)
            end
            ns.say(L.QT_GO_POINT:format(point.label or r.name))
            return
        end
    end
    goThere(r.id, "giver", r.name)
end

---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- Dungeon reminders: dungeon quests are easy to miss - one is picked up only inside, a boss drops the item that
-- starts another, a starter item sits unread in the bags, or the player walks out with a quest half done.
---------------------------------------------------------------------------

-- Which area each journal dungeon is: the area most of its quests belong to in QuestieDB. Works in every client
-- language (the journal's keys are English, "Scarlet Monastery: Library" and so on).
local playerFaction, playerClass
local lastChecklist
local dungeonChecklist, dungeonReminders, nearReminder
do
local journalArea

local function journalDungeonArea(dungeon)
    if not journalArea then
        journalArea = {}
        local fdj = journal()
        for name, d in pairs(fdj and fdj.DB or {}) do
            local votes, best, bestN = {}, nil, 0
            for _, q in ipairs(type(d) == "table" and d.quests or {}) do
                local a = q.id and questZone(q.id)
                if a then
                    votes[a] = (votes[a] or 0) + 1
                    if votes[a] > bestN then best, bestN = a, votes[a] end
                end
            end
            journalArea[name] = best or false
        end
    end
    return journalArea[dungeon] or nil
end

local function journalFits(q)
    if q.faction and q.faction ~= "Both" and q.faction ~= playerFaction then return false end
    if type(q.classOnly) == "string" and q.classOnly ~= playerClass then return false end
    if type(q.classOnly) == "table" then
        local fits = false
        for _, c in pairs(q.classOnly) do
            if c == playerClass then fits = true end
        end
        if not fits then return false end
    end
    return true
end

function C.currentJournalDungeon()
    local fdj = journal()
    if not (here.inInstance and fdj and type(fdj.CurrentDungeon) == "function") then return nil end
    local ok, d = pcall(fdj.CurrentDungeon)
    if ok and type(d) == "string" and type(fdj.DB[d]) == "table" then return d end
    return nil
end

-- What not to miss in the current dungeon: { have = {}, inside = {}, drops = {} }, each a list of
-- { id, entry, name, item = journal item ref }.
function dungeonChecklist()
    local list = { have = {}, inside = {}, drops = {} }
    local fdj = journal()
    if not fdj then return list end
    local cur = C.currentJournalDungeon()
    if not (cur or here.area) then return list end
    local level = UnitLevel("player")
    local seen = {}
    for dungeon, d in pairs(fdj.DB) do
        local match = cur and (dungeon == cur) or (not cur and here.area and journalDungeonArea(dungeon) == here.area)
        if type(d) == "table" and type(d.quests) == "table" and match then
            for _, q in ipairs(d.quests) do
                local id = q.id
                if id and not seen[id] and not q.hideFromMainList and journalFits(q)
                    and not done(id) and not onQuest(id) and (q.requires or 0) <= level then
                    seen[id] = true
                    local entry = { dungeon = dungeon, q = q }
                    local row = { id = id, entry = entry, name = journalText(id, entry, "name") or q.name or ("#" .. id),
                        item = q.startItem }
                    local starter = type(q.startItem) == "table" and q.startItem[1]
                    if starter and owned(starter) then
                        list.have[#list.have + 1] = row
                    elseif starter then
                        list.drops[#list.drops + 1] = row
                    elseif q.startsInDungeon then
                        list.inside[#list.inside + 1] = row
                    end
                end
            end
        end
    end
    return list
end

-- The dungeons the player is in the level range of (the journal's "13-20"), for the tracker's dungeon sections:
-- { owner = questID -> dungeon key (its quests and the steps of the chains leading to them), groups = key ->
-- { key, label, lo, hi, avail = rows }, order = keys by level }. A row is a quest still to be taken:
-- { id, name, level, inside (picked up in the dungeon: from a giver there or an item that drops there), leads
-- (the dungeon quest a chain step opens) }. nil without the journal.
local journalOwner, planCacheKey, planCache
function C.forgetPlan()
    planCacheKey, planCache = nil, nil
    -- (called on every quest log, level and zone change: the route through the quests here is made again too)
    if ns.Route then ns.Route.Forget() end
    if ns.Pace then ns.Pace.LogChanged() end
end
function C.dungeonPlan(level)
    local fdj = journal()
    if not fdj then return nil end
    local inside = C.currentJournalDungeon()
    local cacheKey = tostring(level) .. ":" .. tostring(inside)
    if planCacheKey == cacheKey and planCache then return planCache end
    local chains = type(fdj.QUEST_PREREQ_CHAINS) == "table" and fdj.QUEST_PREREQ_CHAINS or {}
    local details = type(fdj.QUEST_PREREQ_DETAILS) == "table" and fdj.QUEST_PREREQ_DETAILS or {}
    if not journalOwner then
        journalOwner = {}
        for key, d in pairs(fdj.DB) do
            for _, q in ipairs(type(d) == "table" and type(d.quests) == "table" and d.quests or {}) do
                if q.id then
                    journalOwner[q.id] = journalOwner[q.id] or key
                    for _, p in ipairs(type(chains[q.id]) == "table" and chains[q.id] or {}) do
                        if type(p) == "table" and p.id then journalOwner[p.id] = journalOwner[p.id] or key end
                    end
                end
            end
        end
    end
    local plan = { owner = journalOwner, groups = {}, order = {} }
    for key, d in pairs(fdj.DB) do
        local lo, hi = type(d) == "table" and type(d.level) == "string" and d.level:match("^(%d+)%s*%-%s*(%d+)")
        lo, hi = tonumber(lo), tonumber(hi)
        if lo and hi and level >= lo and level <= hi and key ~= inside and type(d.quests) == "table" then
            local g = { key = key, label = key, lo = lo, hi = hi, avail = {} }
            local seen = {}
            for _, q in ipairs(d.quests) do
                local id = q.id
                if id and not q.hideFromMainList and journalFits(q) and not done(id) and not onQuest(id)
                    and (q.requires or 0) <= level then
                    local entry = { dungeon = key, q = q }
                    local name = journalText(id, entry, "name") or q.name or ("#" .. id)
                    -- A chain before it: the first step not done yet is the one to take (in the log: shown there).
                    local step
                    for _, p in ipairs(type(chains[id]) == "table" and chains[id] or {}) do
                        if type(p) == "table" and p.id and not done(p.id) then
                            step = p
                            break
                        end
                    end
                    if step then
                        local det = details[step.id]
                        local req = type(det) == "table" and det.requires or 0
                        if not onQuest(step.id) and not seen[step.id] and req <= level then
                            seen[step.id] = true
                            g.avail[#g.avail + 1] = { id = step.id, name = step.name or ("#" .. step.id),
                                level = type(det) == "table" and det.level or nil, leads = name, dungeon = key }
                        end
                    elseif not seen[id] then
                        seen[id] = true
                        g.avail[#g.avail + 1] = { id = id, name = name, level = q.level, dungeon = key,
                            inside = (q.startsInDungeon or q.startItem) and true or false }
                    end
                end
            end
            plan.groups[key] = g
            plan.order[#plan.order + 1] = key
        end
    end
    table.sort(plan.order, function(a, b)
        local ga, gb = plan.groups[a], plan.groups[b]
        if ga.lo ~= gb.lo then return ga.lo < gb.lo end
        return a < b
    end)
    planCacheKey, planCache = cacheKey, plan
    return plan
end

-- Pop-ups only where the thing is to be done: a starter item just looted (the player stands where it dropped),
-- the mob that drops one, the quest giver inside the dungeon. Everything else stays in the tracker.
local reminded = {}         -- "kind:id" -> true, once per session
local enteredArea           -- the dungeon the player is in (nil outside)
local lastDungeon           -- { name, open = quest names still to do } while inside one
local haveSeen = {}         -- starter items already in the bags at the last look

local function remindOnce(key, msg, icon)
    if reminded[key] then return end
    reminded[key] = true
    showAlert(msg, icon)
end

function dungeonReminders(checklist, mine)
    local on = settings().reminders
    if here.inInstance and here.dungeon then
        if here.area then
            local fresh = enteredArea ~= here.area
            enteredArea = here.area
            for _, r in ipairs(checklist.have) do
                -- Just looted - not already there on arrival or after a reload.
                if on and not fresh and not haveSeen[r.id] then
                    remindOnce("have:" .. r.id, L.QT_HAVE_ITEM:format(r.item[2] or "?", r.name), getIcon and getIcon(r.item[1]))
                end
                haveSeen[r.id] = true
            end
        end
        local name = (here.area and areaName(here.area)) or here.instanceName
        if name and name ~= "" then
            local open = {}
            for _, e in ipairs(mine) do
                if not e.complete then open[#open + 1] = e.info.title or ("#" .. e.id) end
            end
            lastDungeon = { name = name, open = open }
        end
    else
        enteredArea = nil
        wipe(haveSeen)
        local left = lastDungeon
        lastDungeon = nil
        -- One chat line, no pop-up. Released spirit or died: the player is coming back, no warning.
        if on and left and #left.open > 0 and not UnitIsDeadOrGhost("player") then
            ns.say(L.QT_LEFT:format(left.name, #left.open) .. " " .. table.concat(left.open, ", "))
        end
    end
end

local giverCache = {}
local function giversOf(questID)
    local set = giverCache[questID]
    if not set then
        set = {}
        local by = field(QDB.Quest, questID, "startedBy")
        for _, npc in ipairs(type(by) == "table" and by[1] or {}) do set[npc] = true end
        giverCache[questID] = set
    end
    return set
end

-- A unit came close (target, mouseover, a nameplate): the boss that drops a quest starter the player does not
-- have yet, or a quest giver inside the dungeon.
function nearReminder(unit)
    if not (settings().reminders and lastChecklist and here.dungeon and unit) then return end
    if not UnitExists(unit) or UnitIsPlayer(unit) then return end
    local name, npc = unitName(unit), npcIdOf(unit)
    for _, r in ipairs(lastChecklist.drops) do
        local how = type(r.item) == "table" and r.item[4]
        if name and type(how) == "string" and how:find(name, 1, true) then
            remindOnce("loot:" .. r.id, L.QT_LOOT:format(r.item[2] or "?", r.name), getIcon and getIcon(r.item[1]))
        end
    end
    for _, r in ipairs(lastChecklist.inside) do
        if npc and giversOf(r.id)[npc] then
            remindOnce("take:" .. r.id, L.QT_TAKE_HERE:format(r.name, name or "?"))
        end
    end
    if npc and settings().wwtIntegration ~= false and C.wwtWishlistByNpc then
        local wished = C.wwtWishlistByNpc[npc]
        if wished then
            for _, w in ipairs(wished) do
                remindOnce("wwt_wish:" .. npc .. ":" .. w.itemID,
                    L.QT_WWT_WISH_ALERT:format(w.bossName or name or "?", w.name),
                    getIcon and getIcon(w.itemID))
            end
        end
    end
end
end -- dungeon reminders

---------------------------------------------------------------------------
-- Bags and bank: a quest item left in the bank (the quest cannot be finished with it there), and the clean-up of
-- quest items nothing needs any more.
---------------------------------------------------------------------------

-- The bag and bank helpers stay in this scope (Lua allows 200 locals alive at once in a file); these names are
-- used further down.
local itemInfoInstant, itemInfo, itemLabel, bankOpen, scanBank, objectiveDone, bankNeeds, bankText
local buysHere, pointTo, buyText, shopReminders, bankReminder, turnInReminder, cleanFrame, refreshCleanup, openCleanup
do
local getNumSlots = (C_Container and C_Container.GetContainerNumSlots) or GetContainerNumSlots
local pickupItem = (C_Container and C_Container.PickupContainerItem) or PickupContainerItem
itemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
itemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local QUEST_CLASS = (Enum and Enum.ItemClass and Enum.ItemClass.Questitem) or 12

-- itemID, count, link, icon, locked of one bag slot (the modern API returns a table, the old one values).
local function slotInfo(bag, slot)
    if C_Container and C_Container.GetContainerItemInfo then
        local t = C_Container.GetContainerItemInfo(bag, slot)
        if type(t) == "table" then return t.itemID, t.stackCount, t.hyperlink, t.iconFileID, t.isLocked end
        return nil
    end
    if not GetContainerItemInfo then return nil end
    local icon, count, locked, _, _, _, link, _, _, id = GetContainerItemInfo(bag, slot)
    return id, count, link, icon, locked
end

-- The quest an item in the bags starts, and whether the player is on it.
local function slotQuest(bag, slot)
    if C_Container and C_Container.GetContainerItemQuestInfo then
        local t = C_Container.GetContainerItemQuestInfo(bag, slot)
        if type(t) == "table" then return t.questID, t.isActive end
    elseif GetContainerItemQuestInfo then
        local _, questID, active = GetContainerItemQuestInfo(bag, slot)
        return questID, active
    end
    return nil
end

function itemLabel(id)
    return (itemInfo and itemInfo(id)) or field(QDB.Item, id, "name") or ("#" .. id)
end

local function playerBags()
    local list = {}
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do list[#list + 1] = bag end
    return list
end

-- Whether the bags' contents moved since the last call: each slot's item and count (an empty slot too, for the "bags
-- full" reminder). BAG_UPDATE_DELAYED also comes for a lock, a cooldown or a durability change, and every looted
-- grey item redrew the whole tracker. The same table is written over each time.
do
    local sig, sigLen = {}, nil
    function C.bagsMoved()
        local n, moved = 0, sigLen == nil
        for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
            local slots = getNumSlots and getNumSlots(bag) or 0
            n = n + 1
            if sig[n] ~= slots then sig[n], moved = slots, true end
            for slot = 1, slots do
                local id, count = slotInfo(bag, slot)
                n = n + 1
                id = id or 0
                if sig[n] ~= id then sig[n], moved = id, true end
                n = n + 1
                count = count or 0
                if sig[n] ~= count then sig[n], moved = count, true end
            end
        end
        if sigLen ~= n then moved = true end
        for k = n + 1, sigLen or 0 do sig[k] = nil end
        sigLen = n
        return moved
    end
end

-- Character bank containers only: on modern clients with Character Bank Tabs, read only purchased character tabs
-- (excluding Account/Warband bank tabs and deprecated BANK_CONTAINER); otherwise fall back to classic bank bags.
local function bankBags()
    if C_Bank and Enum and Enum.BankType and Enum.BankType.Character
        and (C_Bank.FetchPurchasedBankTabIDs or C_Bank.FetchPurchasedBankTabData) then
        local list = {}
        if C_Bank.FetchPurchasedBankTabIDs then
            for _, id in ipairs(C_Bank.FetchPurchasedBankTabIDs(Enum.BankType.Character) or {}) do
                if type(id) == "number" then list[#list + 1] = id end
            end
        else
            for _, tab in ipairs(C_Bank.FetchPurchasedBankTabData(Enum.BankType.Character) or {}) do
                if type(tab) == "table" and type(tab.ID) == "number" then list[#list + 1] = tab.ID end
            end
        end
        if #list > 0 or (Enum.BagIndex and Enum.BagIndex.CharacterBankTab_1 and (getNumSlots(BANK_CONTAINER or -1) or 0) == 0) then
            return list
        end
    end
    local list, seen = {}, {}
    local function add(bag)
        if type(bag) == "number" and not seen[bag] then
            seen[bag] = true
            list[#list + 1] = bag
        end
    end
    add(BANK_CONTAINER or -1)
    local numBankBags = NUM_BANKBAGSLOTS
    if type(numBankBags) == "number" and numBankBags > 0 then
        local first = (NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4) + 1
        for bag = first, first + numBankBags - 1 do add(bag) end
    end
    if Enum and type(Enum.BagIndex) == "table" then
        for name, bag in pairs(Enum.BagIndex) do
            if type(name) == "string" and name:find("Bank")
                and not name:find("^Account") and not name:find("^CharacterBankTab") then
                add(bag)
            end
        end
    end
    return list
end

-- The bank can only be read while it is open: its contents are kept per character until the next visit.
bankOpen = false
-- Monra Bag System's API while it keeps a bank snapshot (GetBankCounts gives nil with its snapshot off).
function C.mbsBankAPI()
    local mbs = _G.MonraBagSystemAPI
    if type(mbs) ~= "table" or type(mbs.GetBankCounts) ~= "function" then return nil end
    local ok, counts = pcall(mbs.GetBankCounts)
    if ok and type(counts) == "table" then return mbs end
end

-- With Monra Bag System loaded it owns the saved bank record (contract "bank.snapshot"): our scan then only
-- serves the open bank, and nothing is saved twice.
function scanBank()
    local items = {}
    for _, bag in ipairs(bankBags()) do
        for slot = 1, getNumSlots(bag) or 0 do
            local id, count = slotInfo(bag, slot)
            if id then items[id] = (items[id] or 0) + (count or 1) end
        end
    end
    C.mbsBankCache = nil
    if C.mbsBankAPI() then
        C.liveBank = items
        ns.InitDB().bank = nil
    else
        C.liveBank = nil
        ns.InitDB().bank = items
    end
end

-- What the bank holds: the open bank as scanned, else Monra Bag System's snapshot (read once per bank visit),
-- else our own record from the last visit.
function C.bankCounts()
    if bankOpen and C.liveBank then return C.liveBank end
    if C.mbsBankCache == nil then
        local mbs = _G.MonraBagSystemAPI
        local ok, counts = false, nil
        if type(mbs) == "table" and type(mbs.GetBankCounts) == "function" then ok, counts = pcall(mbs.GetBankCounts) end
        C.mbsBankCache = ok and type(counts) == "table" and counts or false
    end
    if C.mbsBankCache then return C.mbsBankCache end
    return ns.InitDB().bank
end

-- Log objective matching this item name: done (bool), required (number or nil), fulfilled (number or nil).
-- Lower-cased text, kept: objective texts and names are matched many times per tracker pass, and each :lower() was
-- a new string. (Emptied now and then: objective texts carry their counts, so new ones keep coming.)
do
    local lowerMemo, lowerCount = {}, 0
    function C.lower(s)
        local l = lowerMemo[s]
        if l then return l end
        if lowerCount >= 2000 then
            wipe(lowerMemo)
            lowerCount = 0
        end
        l = s:lower()
        lowerMemo[s] = l
        lowerCount = lowerCount + 1
        return l
    end
end

function objectiveDone(questID, name)
    if not name then return false end
    local lower = C.lower(name)
    for _, obj in ipairs(C_QuestLog.GetQuestObjectives(questID) or C.none) do
        if obj.text and C.lower(obj.text):find(lower, 1, true) then
            return obj.finished == true, obj.numRequired, obj.numFulfilled
        end
    end
    return false
end

-- Items an unfinished quest still needs that sit in the bank:
-- { { id, name, count (in bank), take (how many to withdraw), required (or nil), inBags } } or nil.
function bankNeeds(questID)
    local bank = C.bankCounts()
    if type(bank) ~= "table" or not next(bank) then return nil end
    local out, seen
    local function check(id, isObjective)
        if type(id) ~= "number" or (bank[id] or 0) == 0 or (seen and seen[id]) then return end
        local name = itemLabel(id)
        local inBank = bank[id]
        local inBags = getCount(id) or 0
        local req, missing
        if isObjective then
            local done, numReq, numFul = objectiveDone(questID, name)
            if done then return end
            if type(numReq) == "number" and numReq > 0 then
                req = numReq
                local have = math.max(inBags, numFul or 0)
                missing = math.max(0, req - have)
                if missing == 0 then return end
            end
        else
            -- Only when the bags lack it: a spare copy in the bank is fine.
            if inBags > 0 then return end
            req, missing = 1, 1
        end
        out, seen = out or {}, seen or {}
        seen[id] = true
        out[#out + 1] = {
            id = id,
            name = name,
            count = inBank,
            take = missing and math.min(inBank, missing) or inBank,
            required = req,
            inBags = inBags,
        }
    end
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) == "table" then
        for _, e in ipairs(o[3] or {}) do check(e[1], true) end
        for _, e in ipairs(o[6] or {}) do check(e[3], false) end
    end
    check(field(QDB.Quest, questID, "sourceItemId"), false)
    for _, id in ipairs(field(QDB.Quest, questID, "requiredSourceItems") or {}) do check(id, false) end
    local entry = journalQuest(questID)
    if entry and type(entry.q.requiredItem) == "table" then check(entry.q.requiredItem[1], false) end
    return out
end

function bankText(needs, showNeed)
    local parts = {}
    for _, n in ipairs(needs) do
        local qty = n.take or n.count
        local s = n.name .. (qty > 1 and (" x" .. qty) or "")
        if showNeed and n.required and (n.inBags or 0) + n.count < n.required then
            s = s .. " (" .. ((n.inBags or 0) + n.count) .. "/" .. n.required .. ")"
        end
        parts[#parts + 1] = s
    end
    return table.concat(parts, ", ")
end

---------------------------------------------------------------------------
-- Shopping: items a quest in the log still needs that a vendor in the current area sells (a quest of another
-- zone can need something bought in a city). Cached per item and area; whether it is still needed is read live.
---------------------------------------------------------------------------

do
local vendorCache, buyItems = {}, {}

function C.fromContainer(itemID)
    local c = field(QDB.Item, itemID, "itemDrops")
    if type(c) == "table" and #c > 0 then return true end
    -- Handed out by a quest (the reports of a quest chain): the database lists a vendor, but it is a reward.
    local r = field(QDB.Item, itemID, "questRewards")
    return type(r) == "table" and #r > 0
end

-- A vendor in the current area selling the item: { npc, name, area, x, y } or nil.
local function vendorHere(itemID)
    if not here.area then return nil end
    local key = itemID .. ":" .. here.area
    local v = vendorCache[key]
    if v ~= nil then return v or nil end
    v = false
    -- An item that comes out of a container (a bundle) is opened, not bought: the vendor sells the bundle.
    local vendors = not C.fromContainer(itemID) and field(QDB.Item, itemID, "vendors")
    if type(vendors) == "table" then
        for i = 1, math.min(#vendors, 60) do
            local npc = vendors[i]
            local spawns = C.friendlyNpc(npc) and field(QDB.Npc, npc, "spawns")
            if type(spawns) == "table" then
                for area, coords in pairs(spawns) do
                    if canon(area) == here.area then
                        local c = type(coords) == "table" and coords[1]
                        v = { npc = npc, name = field(QDB.Npc, npc, "name") or "?", area = area,
                            x = c and c[1], y = c and c[2] }
                        break
                    end
                end
            end
            if v then break end
        end
    end
    vendorCache[key] = v
    return v or nil
end

-- The items a quest may need bought: { id, objective = true for an item objective }.
local function buyCandidates(questID)
    local list = buyItems[questID]
    if list then return list end
    list = {}
    local seen = {}
    local function add(id, objective)
        if type(id) == "number" and not seen[id] then
            seen[id] = true
            list[#list + 1] = { id = id, objective = objective }
        end
    end
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) == "table" then
        for _, e in ipairs(o[3] or {}) do add(e[1], true) end
    end
    add(field(QDB.Quest, questID, "sourceItemId"), false)
    for _, id in ipairs(field(QDB.Quest, questID, "requiredSourceItems") or {}) do add(id, false) end
    buyItems[questID] = list
    return list
end

-- Whether any of the quest's objectives is finished (the parts bought for its first step were used then).
function C.anyObjectiveDone(questID)
    for _, o in ipairs(C_QuestLog.GetQuestObjectives(questID) or C.none) do
        if o.finished then return true end
    end
    return false
end

-- What to buy here for an unfinished quest: { { itemID, name, vendor } } or nil.
function buysHere(questID)
    if not here.area then return nil end
    local out
    for _, c in ipairs(buyCandidates(questID)) do
        local v = vendorHere(c.id)
        if v then
            local name = itemLabel(c.id)
            local needed
            -- (a part to make something of: not again once the quest has moved on - the parts are used up then)
            if c.objective then needed = not objectiveDone(questID, name)
            else needed = not owned(c.id) and not C.anyObjectiveDone(questID) end
            if needed then
                out = out or {}
                out[#out + 1] = { itemID = c.id, name = name, vendor = v }
            end
        end
    end
    return out
end

-- A waypoint: TomTom when installed, else the game's own map pin.
function pointTo(area, x, y, title)
    if not (area and x and x >= 0) then return end
    local mapID = zone.areaToMap[area] or zone.areaToMap[canon(area)]
    if not mapID or mapID == 0 then return end
    C.waypoint(mapID, x, y, title)
end

-- The same on a uiMap (x, y in percent).
function C.waypoint(mapID, x, y, title)
    if not (mapID and x and y and x >= 0 and y >= 0) then return end
    -- Our arrow along real paths (Arrow.lua), unless the player gave waypoints to TomTom ("Who does what"); TomTom
    -- too, unless they picked ours.
    local CF = ns.Conflicts
    local ours = ns.Arrow and not (CF and CF.Yields("waypointArrow")) and ns.Arrow.Set(mapID, x, y, title)
    local tom = _G.TomTom
    if tom and tom.AddWaypoint and not (ours and CF and CF.Mine and CF.Mine("waypointArrow")) then
        tom:AddWaypoint(mapID, x / 100, y / 100, { title = title, from = L.QT_TITLE, crazy = true })
        -- Also the world map, on that zone, so the player sees where it is.
        if C_Map.OpenWorldMap and not InCombatLockdown() then pcall(C_Map.OpenWorldMap, mapID) end
        if C.mapBeacon then C.mapBeacon(mapID, x, y, title) end
        return
    end
    if C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates
        and (not C_Map.CanSetUserWaypointOnMap or C_Map.CanSetUserWaypointOnMap(mapID)) then
        C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x / 100, y / 100))
        if C_Map.OpenWorldMap and not InCombatLockdown() then pcall(C_Map.OpenWorldMap, mapID) end
        if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
        if C.mapBeacon then C.mapBeacon(mapID, x, y, title) end
        return
    end
    -- Neither TomTom nor the game's pin: open the map there and say the coordinates.
    if C_Map.OpenWorldMap and not InCombatLockdown() then pcall(C_Map.OpenWorldMap, mapID) end
    if C.mapBeacon then C.mapBeacon(mapID, x, y, title) end
    ns.say(L.QT_PIN_FALLBACK:format(title or "?", x, y))
end

-- Where a boss is: on the Dungeon Map when it knows the boss (a dungeon route), else a waypoint to the boss's spawn
-- in the open world. Used by the loot reminder (toast and chat link).
function C.showBoss(npcID, name)
    local ET = ns.EasyTank
    if ET and ET.ShowBoss and ET.ShowBoss(npcID, name) then return true end
    local spawns = npcID and field(QDB.Npc, npcID, "spawns")
    for area, coords in pairs(type(spawns) == "table" and spawns or {}) do
        local c = type(coords) == "table" and coords[1]
        if type(c) == "table" and type(c[1]) == "number" and c[1] >= 0 and type(c[2]) == "number" then
            pointTo(area, c[1], c[2], name)
            return true
        end
    end
    ns.say(L.QP_BOSS_UNKNOWN:format(name or "?"))
    return false
end
ns.QT_ShowBoss = function(npcID, name) return C.showBoss(npcID, name) end

-- The place C.waypoint was asked for is kept in memory (the "focus"): every time the world map shows, it draws a
-- gold beacon with the name there (pulsing for a few seconds after the map opens, then a steady dot), on Blizzard's
-- map and OpenMap's stitched one alike. The first time the map shows after the click it also zooms in on the place
-- (once: opening the map again later keeps the player's own view). Nothing waits on timers for the map: its own
-- OnShow and map changes draw it. The focus goes when the player gets there, after a while, or with a new click.
do
    local MEDIA = "Interface\\AddOns\\QuestTrackerPro\\Media\\"
    local PULSE = 8         -- seconds the rings pulse after the map opens
    local PERIOD = 1.3      -- seconds of one ring's growth
    local RINGS = 3
    local REACHED = 25      -- yards: this close, the place is reached and forgotten
    local KEEP = 15 * 60    -- seconds a focus is kept at most
    local GOLD = { 1, 0.82, 0.2 }
    local focus             -- { map, x, y (percent), title, at, zoom (still to do), u, v, where }
    local beacon, pulseFrom, hooked, ticker

    local function make(canvas)
        local f = CreateFrame("Frame", nil, canvas)
        f:SetSize(1, 1)
        if f.EnableMouse then f:EnableMouse(false) end
        f.rings = {}
        for i = 1, RINGS do
            local t = f:CreateTexture(nil, "OVERLAY")
            t:SetTexture(MEDIA .. "Area")
            t:SetPoint("CENTER")
            t:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 1)
            t:SetBlendMode("ADD")
            f.rings[i] = t
        end
        f.edge = f:CreateTexture(nil, "OVERLAY", nil, 1)
        f.edge:SetTexture(MEDIA .. "DotRing")
        f.edge:SetPoint("CENTER")
        f.edge:SetVertexColor(0, 0, 0, 0.9)
        f.dot = f:CreateTexture(nil, "OVERLAY", nil, 2)
        f.dot:SetTexture(MEDIA .. "Dot")
        f.dot:SetPoint("CENTER")
        f.dot:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 1)
        f.label = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        f.label:SetPoint("BOTTOM", f, "CENTER", 0, 14)
        f.label:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
        f.label:SetShadowColor(0, 0, 0, 1)
        f.label:SetShadowOffset(1, -1)
        return f
    end

    local function openMapStitched()
        local api = _G.OpenMapAPI
        if not (api and api.IsStitched) then return end
        local ok, on = pcall(api.IsStitched)
        if ok and on then return api end
    end

    -- Where the focus is on the map shown now (0..1 of its canvas), or nil. Kept per shown map (and stitched or
    -- not): a still map, or one only panned, costs no API call per frame.
    local function placeOnShown(map)
        local here = map:GetMapID()
        if not (focus and here) then return end
        local api = openMapStitched()
        local key = here .. (api and ":s" or "")
        local w = focus.where
        if w and w.key == key then return w.x, w.y end
        local fx, fy = focus.x / 100, focus.y / 100
        local px, py
        if api then
            if not focus.u and api.WorldFromMap then
                local ok, u, v = pcall(api.WorldFromMap, focus.map, fx, fy)
                if ok and u then focus.u, focus.v = u, v end
            end
            if focus.u and api.MapFromWorld then
                local ok, mx, my = pcall(api.MapFromWorld, here, focus.u, focus.v)
                if ok and mx then px, py = mx, my end
            end
        elseif here == focus.map then
            px, py = fx, fy
        elseif C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos and CreateVector2D then
            local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, focus.map, CreateVector2D(fx, fy))
            if ok and cont and world then
                local ok2, _, pos = pcall(C_Map.GetMapPosFromWorldPos, cont, world, here)
                if ok2 and pos then
                    local mx, my = pos:GetXY()
                    if mx >= 0 and mx <= 1 and my >= 0 and my <= 1 then px, py = mx, my end
                end
            end
        end
        -- (an answer of none is kept too: OpenMap not ready yet is asked again when the map shows next)
        focus.where = { key = key, x = px, y = py }
        return px, py
    end

    local function hideBeacon()
        if beacon then
            beacon:SetScript("OnUpdate", nil)
            beacon:Hide()
        end
    end

    local function clear()
        focus = nil
        hideBeacon()
        if ticker then
            ticker:Cancel()
            ticker = nil
        end
    end

    local function update(self)
        local map = _G.WorldMapFrame
        if not (focus and map and map:IsShown()) then return hideBeacon() end
        local canvas = map:GetCanvas()
        local w, h = canvas:GetWidth(), canvas:GetHeight()
        local cs = canvas:GetEffectiveScale()
        local nx, ny = placeOnShown(map)
        if not (nx and w > 0 and cs > 0) then
            self:SetAlpha(0)
            return
        end
        self:SetAlpha(1)
        -- (sized in UI units: the same on screen at any zoom)
        local ui = UIParent:GetEffectiveScale() / cs
        self:ClearAllPoints()
        self:SetPoint("CENTER", canvas, "TOPLEFT", nx * w, -ny * h)
        local t = GetTime() - (pulseFrom or 0)
        for i, r in ipairs(self.rings) do
            if t < PULSE then
                local p = ((t / PERIOD) + (i - 1) / RINGS) % 1
                local s = (14 + 70 * p) * ui
                r:SetSize(s, s)
                -- (the last second fades the rings out)
                r:SetAlpha((1 - p) * 0.9 * math.min(1, PULSE - t))
                r:Show()
            else
                r:Hide()
            end
        end
        local d = 14 * ui
        self.dot:SetSize(d, d)
        self.edge:SetSize(d + 3 * ui, d + 3 * ui)
        self.label:SetPoint("BOTTOM", self, "CENTER", 0, 12 * ui)
        -- (the font keeps its size on screen too)
        local fs = math.max(1, math.min(200, math.floor(15 * ui + 0.5)))
        if self.fontSize ~= fs then
            self.fontSize = fs
            local font, _, flags = GameFontNormalLarge:GetFont()
            self.label:SetFont(font, fs, (flags and flags ~= "") and flags or "OUTLINE")
        end
    end

    -- Zooms the map in on the focus: OpenMap's stitched map glides there (about a third of the zone across, never
    -- out from a closer view), Blizzard's own pans and zooms in.
    local function zoomIn(map)
        local fx, fy = focus.x / 100, focus.y / 100
        local api = openMapStitched()
        if api then
            if not (api.ShowWorld and api.WorldFromMap) then return end
            local ok1, u, v = pcall(api.WorldFromMap, focus.map, fx, fy)
            if not (ok1 and u) then return end
            local zoom
            local ok2, au, av = pcall(api.WorldFromMap, focus.map, 0, 0)
            local ok3, bu, bv = pcall(api.WorldFromMap, focus.map, 1, 1)
            if ok2 and ok3 and au and bu then
                local span = math.max(math.abs(bu - au), math.abs(bv - av))
                if span > 0 then zoom = 3 / span end
            end
            if api.GetView then
                local ok4, _, _, now = pcall(api.GetView)
                if ok4 and now and zoom and now > zoom then zoom = now end
            end
            pcall(api.ShowWorld, u, v, zoom)
            return
        end
        if map:GetMapID() ~= focus.map then return end
        if map.PanAndZoomTo then
            pcall(map.PanAndZoomTo, map, fx, fy)
        elseif map.ScrollContainer and map.ScrollContainer.SetPanTarget then
            local sc = map.ScrollContainer
            pcall(sc.SetPanTarget, sc, fx, fy)
            if sc.SetZoomTarget and sc.GetScaleForMaxZoom then
                local ok, z = pcall(sc.GetScaleForMaxZoom, sc)
                if ok and z then pcall(sc.SetZoomTarget, sc, z) end
            end
        end
    end

    -- Draws the focus on the map shown now. opened: the map has just come up (the rings pulse again).
    local function show(opened)
        local map = _G.WorldMapFrame
        if not (focus and map and map:IsShown()) then return end
        if GetTime() - focus.at > KEEP then return clear() end
        if not beacon then beacon = make(map:GetCanvas()) end
        local level = map:GetCanvas():GetFrameLevel() + 50
        local api = _G.OpenMapAPI
        if api and api.ArtTopLevel then
            local ok, top = pcall(api.ArtTopLevel)
            if ok and type(top) == "number" then level = math.max(level, top + 50) end
        end
        if not InCombatLockdown() then beacon:SetFrameLevel(math.min(level, 9000)) end
        beacon.label:SetText(focus.title or "")
        if opened or not pulseFrom then pulseFrom = GetTime() end
        if opened then focus.where = nil end
        beacon:Show()
        beacon:SetScript("OnUpdate", update)
        if focus.zoom then
            -- (the map's own move to the zone it opened on comes in the next moments: the zoom follows it, then
            -- it is done for this focus)
            local mine = focus
            zoomIn(map)
            C_Timer.After(0.3, function()
                if focus == mine and map:IsShown() then zoomIn(map) end
            end)
            C_Timer.After(0.8, function()
                if focus == mine and map:IsShown() then
                    zoomIn(map)
                    mine.zoom = false
                end
            end)
        end
    end

    -- Reached: the player stands by the place (world positions, yards).
    local function check()
        if not focus then return clear() end
        if GetTime() - focus.at > KEEP then return clear() end
        if not (C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition and C_Map.GetWorldPosFromMapPos
            and CreateVector2D) then return end
        if not focus.world then
            local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, focus.map,
                CreateVector2D(focus.x / 100, focus.y / 100))
            if not (ok and cont and world) then return end
            focus.cont, focus.world = cont, world
        end
        local pm = C_Map.GetBestMapForUnit("player")
        local pos = pm and C_Map.GetPlayerMapPosition(pm, "player")
        if not pos then return end
        local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, pm, pos)
        if not (ok and cont == focus.cont and world) then return end
        local ax, ay = world:GetXY()
        local bx, by = focus.world:GetXY()
        if (ax - bx) ^ 2 + (ay - by) ^ 2 <= REACHED * REACHED then clear() end
    end

    local function hook(map)
        if hooked then return end
        hooked = true
        map:HookScript("OnShow", function() show(true) end)
        map:HookScript("OnHide", hideBeacon)
        if map.OnMapChanged then hooksecurefunc(map, "OnMapChanged", function() show(false) end) end
    end

    function C.mapBeacon(mapID, x, y, title)
        local map = _G.WorldMapFrame
        if not (map and map.GetCanvas and mapID and x and y) then return end
        hook(map)
        focus = { map = mapID, x = x, y = y, title = title, at = GetTime(), zoom = true }
        pulseFrom = nil
        if not ticker and C_Timer.NewTicker then ticker = C_Timer.NewTicker(1, check) end
        -- (already open: drawn now; otherwise the map's OnShow does it)
        show(true)
    end
end

function buyText(b)
    local v = b.vendor
    local where = (v.x and v.y and v.x >= 0) and (" (%.0f, %.0f)"):format(v.x, v.y) or ""
    local other = v.area and canon(v.area) ~= here.area
    if b.pick then
        -- An object usually carries the item's own name: then the place says it all.
        local place = areaName(canon(v.area)) .. where
        if v.name ~= b.name then place = v.name .. ", " .. place end
        return L.QT_PICK:format(b.name, place)
    end
    if other then where = ", " .. areaName(canon(v.area)) .. where end
    return L.QT_BUY:format(b.name, v.name .. where) .. (b.itemID and C.buyPriceText(b.itemID) or "")
end

-- An NPC the player can deal with: not one friendly only to the other faction.
function C.friendlyNpc(npc)
    local f = field(QDB.Npc, npc, "friendlyToFaction")
    if type(f) ~= "string" or f == "" or f == "AH" then return true end
    return f == (UnitFactionGroup("player") == "Alliance" and "A" or "H")
end

-- Where to get an item objective that nothing else points at, cached per item and area: { spot = { name, area,
-- x, y }, pick = true for an object } or false. Bought: the nearest vendor of the player's side (here first, then
-- anywhere). Picked: an object standing in a few spots only (a plant in a town). Mob drops and objects spread
-- over a zone are what the map areas and objective waypoints show already.
C.itemSpots = {}
function C.itemSpot(itemID)
    local key = itemID .. ":" .. tostring(here.area)
    local s = C.itemSpots[key]
    if s ~= nil then return s end
    s = false
    local npcs = field(QDB.Item, itemID, "npcDrops")
    if not (type(npcs) == "table" and #npcs > 0) then
        local function best(ent, ids, limit, npc)
            local first, count = nil, 0
            for i = 1, math.min(#ids, limit) do
                local id = ids[i]
                local spawns = (not npc or C.friendlyNpc(id)) and field(ent, id, "spawns")
                if type(spawns) == "table" then
                    local name
                    for area, coords in pairs(spawns) do
                        local hereMatch = here.area and canon(area) == here.area
                        for _, c in ipairs(type(coords) == "table" and coords or C.none) do
                            if c[1] and c[2] and c[1] >= 0 then
                                count = count + 1
                                if (hereMatch and not (first and first.here)) or not first then
                                    name = name or field(ent, id, "name") or "?"
                                    local spot = { name = name, area = area, x = c[1], y = c[2], here = hereMatch or nil }
                                    first = spot
                                end
                            end
                        end
                    end
                end
            end
            return first, count
        end
        local objects = field(QDB.Item, itemID, "objectDrops")
        if type(objects) == "table" and #objects > 0 then
            local spot, count = best(QDB.Object, objects, 6)
            if spot and count <= 5 then s = { spot = spot, pick = true } end
        else
            local vendors = not C.fromContainer(itemID) and field(QDB.Item, itemID, "vendors")
            local spot = type(vendors) == "table" and best(QDB.Npc, vendors, 60, true)
            if spot then s = { spot = spot } end
        end
    end
    C.itemSpots[key] = s
    return s
end

-- The item objectives of a quest still to get that way, besides what buysHere lists already:
-- { { itemID, name, vendor = spot, pick } } or nil.
function C.fetchSpots(questID, buys)
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) ~= "table" then return nil end
    local out
    for _, e in ipairs(o[3] or {}) do
        local id = e[1]
        local covered = false
        for _, b in ipairs(buys or C.none) do
            if b.itemID == id then
                covered = true
                break
            end
        end
        local s = not covered and type(id) == "number" and C.itemSpot(id)
        if s then
            local name = itemLabel(id)
            if not objectiveDone(questID, name) then
                out = out or {}
                out[#out + 1] = { itemID = id, name = name, vendor = s.spot, pick = s.pick }
            end
        end
    end
    return out
end

-- Items the Auction House can sell: not bound when picked up, not quest-bound (bind 0 none, 2 on equip, 3 on use).
-- nil while the client has not loaded the item yet (asked for; GET_ITEM_INFO_RECEIVED renders again).
do
    local ahCache, ahWaiting = {}, {}
    function C.auctionable(itemID)
        local v = ahCache[itemID]
        if v ~= nil then return v end
        if not itemInfo then return false end
        local name, _, _, _, _, _, _, _, _, _, _, _, _, bind = itemInfo(itemID)
        if not name then
            ahWaiting[itemID] = true
            if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
            return nil
        end
        v = bind == 0 or bind == 2 or bind == 3
        ahCache[itemID] = v
        return v
    end
    function C.auctionArrived(itemID)
        if itemID and ahWaiting[itemID] then
            ahWaiting[itemID] = nil
            return true
        end
        return false
    end
end

-- Vendor prices on WoW Forever (Wowhead Forever "buyprice", before reputation discounts), in copper: itemID -> price.
C.KNOWN_PRICES = {
    [12810] = 2000,    -- Enchanted Leather (Lhara, Darkmoon Faire): 20 silver
    [21939] = 400000,  -- Fel Elemental Rod (Vi'el, Winterspring): 40 gold
    [22014] = 1333333, -- Hallowed Brazier (Argent Dawn quartermasters, Honored): 133g 33s 33c
}

-- What a vendor asks for one of the item, in copper: the price this character saw at a vendor, else a known Forever
-- price, or nil. Never a guess.
function C.buyPrice(itemID)
    local seen = settings().vendorPrices
    seen = type(seen) == "table" and seen[itemID]
    if type(seen) == "number" and seen > 0 then return seen end
    return C.KNOWN_PRICES[itemID]
end

-- " - 40g" when the price is known, else "".
function C.buyPriceText(itemID)
    local price = C.buyPrice(itemID)
    return price and (" - " .. ns.FormatMoney(price)) or ""
end

-- The Auction House price of an item from Auctionator, in copper, or nil.
function C.auctionPrice(itemID)
    local api = _G.Auctionator and _G.Auctionator.API and _G.Auctionator.API.v1
    if not (api and api.GetAuctionPriceByItemID) then return nil end
    local ok, price = pcall(api.GetAuctionPriceByItemID, "QuestTrackerPro", itemID)
    return ok and type(price) == "number" and price > 0 and price or nil
end

-- The gold the Tier 0.5 chain still takes from this character (Tier05Cost.lua), or nil for a quest outside it.
-- Prices: a vendor's, else the Auction House's (Auctionator); items already in the bags or bank cost nothing.
function C.t05Summary(questID)
    local m = ns.T05Cost
    if not (m and questID and m.isStep(questID)) then return nil end
    local _, class = UnitClass("player")
    return m.summary({
        faction = UnitFactionGroup("player"), class = class, done = done, onQuest = onQuest,
        count = function(id) return getCount(id, true) or 0 end,
        price = function(id) return C.buyPrice(id) or C.auctionPrice(id) end,
        itemName = function(id, fallback)
            return (itemInfo and itemInfo(id)) or field(QDB.Item, id, "name") or fallback
        end,
    })
end

-- The tooltip of the Tier 0.5 cost tag: per gear upgrade, what is still to pay and buy.
function C.t05Tooltip(tip, s)
    tip:AddLine(L.QT_T05_COST_TITLE, 1, 0.82, 0)
    for _, g in ipairs(s.groups) do
        tip:AddLine(" ")
        local pieces = table.concat(g.pieces or {}, ", ")
        if g.done then
            tip:AddDoubleLine(pieces, L.QT_T05_COST_DONE, 0.6, 0.6, 0.6, C.done[1], C.done[2], C.done[3])
        else
            tip:AddDoubleLine(pieces, #g.lines > 0 and (ns.FormatMoney(g.cost) .. (g.unknown and " +" or ""))
                or L.QT_T05_COST_FREE, 1, 1, 1, 1, 1, 1)
            for _, line in ipairs(g.lines) do
                local left = line.kind == "money" and L.QT_T05_COST_FEE
                    or (line.count > 1 and ("%s x%d"):format(line.name, line.count) or line.name)
                tip:AddDoubleLine("   " .. left, line.cost and ns.FormatMoney(line.cost) or L.QT_T05_COST_NO_PRICE,
                    0.8, 0.8, 0.8, 0.9, 0.9, 0.9)
            end
        end
    end
    if s.unknown then
        tip:AddLine(" ")
        tip:AddLine(L.QT_T05_COST_UNKNOWN, 0.6, 0.6, 0.6, true)
    end
end

-- The cost tag of the quest details window: shown for a Tier 0.5 step in the log while gold is still to spend.
function C.setT05CostPill(p, questID)
    if not p then return end
    local s = questID and C.t05Summary(questID)
    p.summary = s
    if not s or (s.total <= 0 and not s.unknown) then
        p:Hide()
        return
    end
    local col = C.shop
    p.label:SetFontObject(C.dfont.small)
    p.label:SetText(L.QT_T05_COST_LEFT:format(ns.FormatMoney(s.total) .. (s.unknown and " +" or "")))
    p.label:SetTextColor(col[1], col[2], col[3])
    p:SetSize(math.max(34, math.ceil(p.label:GetStringWidth() or 40)) + 16, 20)
    if p.SetBackdrop then
        p:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
        p:SetBackdropColor(col[1], col[2], col[3], 0.14)
        p:SetBackdropBorderColor(col[1], col[2], col[3], 0.45)
    end
    p:Show()
end

-- Item objectives still to get that the Auction House sells and no vendor does (a vendor line says it already):
-- { { itemID, text } } or nil.
function C.auctionSpots(questID, buys, fetched)
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) ~= "table" then return nil end
    local out
    for _, e in ipairs(o[3] or {}) do
        local id = e[1]
        local covered = type(id) ~= "number"
        for _, list in ipairs({ buys or C.none, fetched or C.none }) do
            for _, b in ipairs(list) do
                if b.itemID == id and not b.pick then covered = true end
            end
        end
        if not covered and C.auctionable(id) then
            local name = itemLabel(id)
            if not objectiveDone(questID, name) then
                local price = C.auctionPrice(id)
                out = out or {}
                out[#out + 1] = { itemID = id, text = price and L.QT_BUY_AH_PRICE:format(name, ns.FormatMoney(price))
                    or L.QT_BUY_AH:format(name) }
            end
        end
    end
    return out
end

-- Moves a window that would cover another addon's open window (Who Won That's Loot Book) beside it: on the side
-- with more room. Only for this opening; a position the player dragged it to stays saved.
function C.besideOtherWindow(win, other)
    if not (win and other and other.IsShown and other:IsShown() and other.GetLeft) then return end
    local ws, os = win:GetEffectiveScale(), other:GetEffectiveScale()
    local wl, wr = win:GetLeft(), win:GetRight()
    local wb, wt = win:GetBottom(), win:GetTop()
    local ol, orr, ob, ot = other:GetLeft(), other:GetRight(), other:GetBottom(), other:GetTop()
    if not (wl and wr and wb and wt and ol and orr and ob and ot) then return end
    wl, wr, wb, wt = wl * ws, wr * ws, wb * ws, wt * ws
    ol, orr, ob, ot = ol * os, orr * os, ob * os, ot * os
    if wr <= ol or wl >= orr or wt <= ob or wb >= ot then return end
    local screenW = UIParent:GetWidth() * UIParent:GetEffectiveScale()
    win:ClearAllPoints()
    if screenW - orr >= ol then
        win:SetPoint("TOPLEFT", other, "TOPRIGHT", 8, 0)
    else
        win:SetPoint("TOPRIGHT", other, "TOPLEFT", -8, 0)
    end
end

-- The dungeon (its area ID) an NPC lives in, or nil.
function C.npcDungeon(npc)
    loadZones()
    local z = field(QDB.Npc, npc, "zoneID")
    local area = type(z) == "number" and z > 0 and canon(z) or nil
    if area and zone.dungeons[area] then return area end
    local spawns = field(QDB.Npc, npc, "spawns")
    for a in pairs(type(spawns) == "table" and spawns or C.none) do
        local c = canon(a)
        if zone.dungeons[c] then return c end
    end
    return nil
end

-- Where a quest item comes from: { npcs = { { id, name, rate, boss, dungeon, dungeonName } }, objects = { { id,
-- name } } }, bosses first, then the best drop chance. Cached per item (the drop rate option is read each time).
local SOURCE_SCAN, SOURCE_KEEP = 40, 8
local itemSourceCache = {}
function C.itemSources(itemID)
    if type(itemID) ~= "number" then return nil end
    local s = itemSourceCache[itemID]
    if not s then
        s = { npcs = {}, objects = {} }
        local npcs = field(QDB.Item, itemID, "npcDrops")
        local seenNpc = {}
        for i = 1, math.min(type(npcs) == "table" and #npcs or 0, SOURCE_SCAN) do
            local npc = npcs[i]
            local name = field(QDB.Npc, npc, "name")
            if name and not C.friendlyOnly(npc) then
                local key = name:lower()
                local idx = seenNpc[key]
                if not idx or C.npcScore(npc) > C.npcScore(s.npcs[idx].id) then
                    local dungeon = C.npcDungeon(npc)
                    local entry = { id = npc, name = name, boss = isBoss(npc) or nil, dungeon = dungeon,
                        dungeonName = dungeon and areaName(dungeon) or nil }
                    if idx then
                        s.npcs[idx] = entry
                    else
                        s.npcs[#s.npcs + 1] = entry
                        seenNpc[key] = #s.npcs
                    end
                end
            end
        end
        local objects = field(QDB.Item, itemID, "objectDrops")
        for i = 1, math.min(type(objects) == "table" and #objects or 0, SOURCE_KEEP) do
            local name = field(QDB.Object, objects[i], "name")
            if name then s.objects[#s.objects + 1] = { id = objects[i], name = name } end
        end
        itemSourceCache[itemID] = s
    end
    local rates = C.dropRatesOn() and ns.DropRate
    for _, n in ipairs(s.npcs) do n.rate = rates and ns.DropRate(itemID, n.id) or nil end
    table.sort(s.npcs, function(a, b)
        if (a.boss or false) ~= (b.boss or false) then return a.boss == true end
        if (a.rate or 0) ~= (b.rate or 0) then return (a.rate or 0) > (b.rate or 0) end
        return a.name < b.name
    end)
    return s
end

-- The bosses (with their dungeon) among an item's sources: the ones the Who Won That Loot Book can open.
function C.itemBossSources(itemID)
    local out
    for _, n in ipairs((C.itemSources(itemID) or C.none).npcs or C.none) do
        if n.boss and n.dungeon then
            out = out or {}
            out[#out + 1] = n
        end
    end
    return out
end

-- Whether Who Won That is there to open its Loot Book.
function C.wwtCanOpen()
    local wwt = _G.WhoWonThatAPI
    return settings().wwtIntegration ~= false and type(wwt) == "table"
        and (type(wwt.OpenBoss) == "function" or type(wwt.OpenDungeon) == "function")
end

-- Who Won That's Loot Book on the page of a boss (or its dungeon, for an older WWT). True when it was asked.
function C.openBossInWWT(src)
    local wwt = _G.WhoWonThatAPI
    if not (src and src.dungeonName and type(wwt) == "table") or settings().wwtIntegration == false then return false end
    if type(wwt.OpenBoss) == "function" then
        return (pcall(wwt.OpenBoss, src.dungeonName, src.name, src.id))
    elseif type(wwt.OpenDungeon) == "function" then
        return (pcall(wwt.OpenDungeon, src.dungeonName))
    end
    return false
end

-- A waypoint to where an item drops: the given source, else the nearest one (a dungeon: its entrance).
function C.goItemSource(itemID, npcID)
    local label = itemLabel(itemID)
    if npcID then return C.goEntity(QDB.Npc, npcID, label) end
    local s = C.itemSources(itemID)
    local n = s and s.npcs[1]
    -- One in the player's area first (the boss of this dungeon, the mobs around).
    for _, c in ipairs(s and s.npcs or C.none) do
        if c.dungeon == here.area or (here.area and C.npcAreas(c.id)[here.area]) then
            n = c
            break
        end
    end
    if n then return C.goEntity(QDB.Npc, n.id, label) end
    local o = s and s.objects[1]
    if o then return C.goEntity(QDB.Object, o.id, label) end
    ns.say(L.QT_GO_NONE)
end

-- The tooltip of a "drops from" line: the item, then each source with where it is and its chance.
function C.addItemSourceTooltip(tip, itemID)
    local s = C.itemSources(itemID)
    if not s then return end
    local shown = 0
    if #s.npcs > 0 then
        tip:AddLine(" ")
        tip:AddLine(L.QT_SRC_DROPS, C.info[1], C.info[2], C.info[3])
        for _, n in ipairs(s.npcs) do
            if shown >= SOURCE_KEEP then break end
            shown = shown + 1
            local where = n.dungeonName or (function()
                local z = field(QDB.Npc, n.id, "zoneID")
                return type(z) == "number" and z > 0 and areaName(canon(z)) or nil
            end)()
            local left = (n.boss and ("|cffff8040" .. L.QT_SRC_BOSS .. "|r ") or "") .. n.name
                .. (where and ("  |cff8f949e" .. where .. "|r") or "")
            local right = n.rate and ns.FormatDropRate(n.rate) or ""
            tip:AddDoubleLine(left, right, 1, 1, 1, 0.9, 0.9, 0.9)
        end
        if #s.npcs > shown then tip:AddLine(("+%d"):format(#s.npcs - shown), 0.6, 0.6, 0.6) end
    end
    if #s.objects > 0 then
        tip:AddLine(" ")
        local names = {}
        for i = 1, math.min(#s.objects, 4) do names[i] = s.objects[i].name end
        tip:AddLine(L.QT_FROM_OBJECT:format(table.concat(names, ", ")), C.info[1], C.info[2], C.info[3], true)
    end
end

-- Entering an area (or taking a quest in it): a toast per thing to buy here, once per visit.
local shopArea, shopTold = nil, {}
function shopReminders(all, buys)
    if shopArea ~= here.area then
        shopArea = here.area
        wipe(shopTold)
    end
    if not settings().reminders then return end
    local sound = false
    for _, e in ipairs(all) do
        for _, b in ipairs(buys[e.id] or {}) do
            local key = e.id .. ":" .. b.itemID
            if not shopTold[key] then
                shopTold[key] = true
                toast("b:" .. key, { title = L.QT_TOAST_BUY:format(b.name),
                    sub = b.vendor.name .. "  -  " .. (e.info.title or ("#" .. e.id)),
                    icon = getIcon and getIcon(b.itemID), color = C.shop })
                sound = true
            end
        end
    end
    if sound then PlaySound((SOUNDKIT and SOUNDKIT.MAP_PING) or 3175, "Master") end
end

-- At a vendor: the items quests in the log still need glow in the merchant window (the tooltip says how many and
-- for what) and a button buys them (shopHighlight); with shopAutoBuy they are bought as the window opens. Only what
-- is missing, only for money (never for tokens), never more than the vendor has. A function, not a block: the main
-- chunk is at Lua's 200-locals limit.
function C.setupMerchant()
    if not MerchantFrame or C.shopRefresh then return end
    local perPage = MERCHANT_ITEMS_PER_PAGE or 10
    local glows, needs = {}, {}
    local button
    local busyUntil, autoDone = 0, false

    local function itemIDAt(index)
        local id = GetMerchantItemID and GetMerchantItemID(index)
        if id then return id end
        local link = GetMerchantItemLink and GetMerchantItemLink(index)
        return link and tonumber(link:match("item:(%d+)"))
    end

    -- price (per lot), lot size, lots in stock (-1: no limit), extended cost (tokens).
    local function infoAt(index)
        if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
            local i = C_MerchantFrame.GetItemInfo(index)
            if i then return i.price, i.stackCount, i.numAvailable, i.hasExtendedCost end
        end
        if not GetMerchantItemInfo then return end
        local _, _, price, quantity, numAvailable, _, _, extendedCost = GetMerchantItemInfo(index)
        return price, quantity, numAvailable, extendedCost
    end

    -- What this vendor asks for each item (per piece, money only): remembered for the price hints.
    local function recordPrices()
        local prices = settings().vendorPrices
        if type(prices) ~= "table" or not GetMerchantNumItems then return end
        for index = 1, GetMerchantNumItems() or 0 do
            local id = itemIDAt(index)
            local price, lot, _, extended = infoAt(index)
            if id and not extended and type(price) == "number" and price > 0 then
                prices[id] = math.floor(price / math.max(1, lot or 1) + 0.5)
            end
        end
    end

    -- How many more of the item the quest needs: an item objective by its log progress, any other item 1 if not
    -- in the bags. An objective the log does not name (not loaded yet) needs nothing: never buy on a guess.
    local function missing(questID, c)
        local name = itemLabel(c.id)
        if c.objective then
            local lower = C.lower(name)
            for _, obj in ipairs(C_QuestLog.GetQuestObjectives(questID) or C.none) do
                if obj.text and C.lower(obj.text):find(lower, 1, true) then
                    if obj.finished then return 0 end
                    return math.max(0, (obj.numRequired or 1) - (obj.numFulfilled or 0))
                end
            end
            return 0
        end
        return owned(c.id) and 0 or 1
    end

    -- itemID -> { count = still missing, quests = { title, ... } } over every unfinished quest of the log.
    local function scanNeeds()
        wipe(needs)
        if dbError then return end
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            local id = info and not info.isHeader and not info.isHidden and info.questID
            if id and not (C_QuestLog.IsComplete and C_QuestLog.IsComplete(id)) then
                for _, c in ipairs(buyCandidates(id)) do
                    local n = missing(id, c)
                    if n > 0 then
                        local need = needs[c.id] or { count = 0, quests = {} }
                        needs[c.id] = need
                        need.count = c.objective and (need.count + n) or math.max(need.count, n)
                        need.quests[#need.quests + 1] = info.title or ("#" .. id)
                    end
                end
            end
        end
    end

    local function onBuyTab()
        return MerchantFrame:IsShown() and (MerchantFrame.selectedTab or 1) == 1
    end

    -- What this vendor can sell of it: { { index, id, lots, lot, count, cost } }, total cost.
    local function buyList()
        local list, total = {}, 0
        for index = 1, GetMerchantNumItems() do
            local id = itemIDAt(index)
            local need = id and needs[id]
            if need and need.count > 0 then
                local price, lot, stock, ext = infoAt(index)
                lot = (lot and lot > 0) and lot or 1
                if price and not ext and stock ~= 0 then
                    local lots = math.ceil(need.count / lot)
                    if stock and stock > 0 then lots = math.min(lots, stock) end
                    list[#list + 1] = { index = index, id = id, lots = lots, lot = lot, count = lots * lot,
                        cost = lots * price }
                    total = total + lots * price
                end
            end
        end
        return list, total
    end

    local refresh

    local function buy(list)
        if GetTime() < busyUntil or #list == 0 then return end
        local money, spent, parts = GetMoney(), 0, {}
        for _, b in ipairs(list) do
            if b.cost > money then
                ns.say(L.QT_SHOP_NO_MONEY:format(itemLabel(b.id)))
            else
                if b.lot > 1 then
                    -- Sold in lots: one call buys one lot.
                    for _ = 1, b.lots do BuyMerchantItem(b.index) end
                else
                    local max = GetMerchantItemMaxStack and GetMerchantItemMaxStack(b.index) or 0
                    if max < 1 then max = b.count end
                    local left = b.count
                    while left > 0 do
                        local n = math.min(left, max)
                        BuyMerchantItem(b.index, n)
                        left = left - n
                    end
                end
                money, spent = money - b.cost, spent + b.cost
                parts[#parts + 1] = itemLabel(b.id) .. (b.count > 1 and (" x" .. b.count) or "")
            end
        end
        if #parts > 0 then
            ns.say(L.QT_SHOP_BOUGHT:format(table.concat(parts, ", "), ns.FormatMoney(spent)))
        end
        -- The bags fill in a moment later: no second purchase of the same thing before that.
        busyUntil = GetTime() + 2
        C_Timer.After(2.1, function() refresh() end)
        refresh()
    end

    local function glowFor(n)
        local g = glows[n]
        if g then return g end
        local b = _G["MerchantItem" .. n .. "ItemButton"]
        if not b then return nil end
        g = b:CreateTexture(nil, "OVERLAY")
        g:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
        g:SetBlendMode("ADD")
        g:SetPoint("CENTER")
        g:SetSize((b:GetWidth() or 37) * 1.9, (b:GetHeight() or 37) * 1.9)
        g:SetVertexColor(C.shop[1], C.shop[2], C.shop[3])
        g:Hide()
        glows[n] = g
        return g
    end

    local function makeButton()
        if button then return button end
        button = CreateFrame("Button", nil, MerchantFrame, "UIPanelButtonTemplate")
        button:SetSize(150, 20)
        local anchor = _G.MerchantItem2 or MerchantFrame
        button:SetPoint("BOTTOMRIGHT", anchor, "TOPRIGHT", 0, 4)
        button:SetScript("OnClick", function()
            scanNeeds()
            buy(buyList())
        end)
        button:SetScript("OnEnter", function(self)
            local list, total = buyList()
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(L.QT_TITLE, 1, 0.82, 0)
            for _, b in ipairs(list) do
                GameTooltip:AddDoubleLine(itemLabel(b.id) .. (b.count > 1 and (" x" .. b.count) or ""),
                    ns.FormatMoney(b.cost), 1, 1, 1, 1, 1, 1)
            end
            GameTooltip:AddLine(L.QT_SHOP_TOTAL:format(ns.FormatMoney(total)), C.shop[1], C.shop[2], C.shop[3])
            GameTooltip:Show()
        end)
        button:SetScript("OnLeave", function() GameTooltip:Hide() end)
        return button
    end

    function refresh()
        local s = settings()
        local open = MerchantFrame:IsShown() and not dbError
        local active = open and (s.shopHighlight or s.shopAutoBuy)
        if active then scanNeeds() else wipe(needs) end
        local tab = open and onBuyTab()
        local page = MerchantFrame.page or 1
        for n = 1, perPage do
            local g = glowFor(n)
            if g then
                local id = tab and s.shopHighlight and itemIDAt((page - 1) * perPage + n)
                local need = id and needs[id]
                g:SetShown(need and need.count > 0 or false)
            end
        end
        local list = {}
        if tab and active then list = buyList() end
        if #list > 0 then
            local b = makeButton()
            b:SetText(L.QT_SHOP_BUY_BTN:format(#list))
            b:SetEnabled(GetTime() >= busyUntil)
            b:Show()
        elseif button then
            button:Hide()
        end
    end
    C.shopRefresh = function()
        if MerchantFrame:IsShown() then refresh() end
    end

    if MerchantFrame_Update then hooksecurefunc("MerchantFrame_Update", C.shopRefresh) end
    hooksecurefunc(GameTooltip, "SetMerchantItem", function(tt, index)
        if not settings().shopHighlight then return end
        local id = itemIDAt(index)
        local need = id and needs[id]
        if need and need.count > 0 then
            tt:AddLine(L.QT_SHOP_NEEDED:format(need.count, table.concat(need.quests, ", ")),
                C.shop[1], C.shop[2], C.shop[3], true)
            tt:Show()
        end
    end)

    -- Monra Bag System's answer to one of its MonraBagSystemAPI questions (false without it, or on an error).
    local function mbsAsks(name, ...)
        local mbs = _G.MonraBagSystemAPI
        if type(mbs) ~= "table" or type(mbs[name]) ~= "function" then return false end
        local ok, yes = pcall(mbs[name], ...)
        return ok and yes == true
    end

    -- Auto repair: everything, from the player's own money, when the vendor repairs and it can be paid.
    -- Left to Monra Bag System while its own auto repair is on (it can also use guild money).
    local function repair()
        if not (settings().autoRepair and CanMerchantRepair and CanMerchantRepair()) then return end
        if mbsAsks("Repairs") or ns.Conflicts.Yields("autoRepair") then return end
        local cost, can = GetRepairAllCost()
        if not (can and cost and cost > 0) then return end
        if GetMoney() < cost then
            ns.say(L.QT_REPAIR_NO_MONEY:format(ns.FormatMoney(cost)))
            return
        end
        RepairAllItems()
        ns.say(L.QT_REPAIRED:format(ns.FormatMoney(cost)))
    end

    -- Auto sell junk: grey items with a vendor price, one every moment (the server drops sales sent too fast).
    local Cn = C_Container
    local function slotData(bag, slot)
        if Cn and Cn.GetContainerItemInfo then
            local i = Cn.GetContainerItemInfo(bag, slot)
            if i then return i.quality, i.hasNoValue, i.isLocked, i.stackCount, i.itemID, i.hyperlink end
            return nil
        end
        if GetContainerItemInfo then
            local _, count, locked, quality, _, _, link, _, noValue, id = GetContainerItemInfo(bag, slot)
            return quality, noValue, locked, count, id, link
        end
    end
    local function junkSlots()
        local list = {}
        local numSlots = (Cn and Cn.GetContainerNumSlots) or GetContainerNumSlots
        for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
            for slot = 1, numSlots(bag) or 0 do
                local quality, noValue, locked, count, id, link = slotData(bag, slot)
                if quality == 0 and not noValue and not locked and id and not mbsAsks("IsItemPinned", link or id) then
                    local price = (itemInfo and select(11, itemInfo(id))) or 0
                    if price > 0 then list[#list + 1] = { bag = bag, slot = slot, value = price * (count or 1) } end
                end
            end
        end
        return list
    end
    local selling, sellSold, sellEarned, showToken = nil, 0, 0, 0
    local function tryAutoBuy()
        if settings().shopAutoBuy and not autoDone and onBuyTab() and MerchantFrame:IsShown() then
            autoDone = true
            refresh()
            buy(buyList())
        end
    end
    local function stopSelling(runAutoBuy)
        if selling then
            selling:Cancel()
            selling = nil
            if sellSold > 0 then ns.say(L.QT_SOLD_JUNK:format(sellSold, ns.FormatMoney(sellEarned))) end
            sellSold, sellEarned = 0, 0
            if runAutoBuy then C_Timer.After(0.2, tryAutoBuy) end
        end
    end
    -- Left to Monra Bag System while its own auto sell is on: it also sells what the player marked as junk and
    -- keeps pinned items. Otherwise ours still never sells an item pinned there. Another junk seller the player
    -- left it to (Conflicts.lua) does it instead too.
    local function sellJunk()
        if selling or not settings().autoSellJunk or mbsAsks("SellsJunk") or ns.Conflicts.Yields("autoSell") then return false end
        local list = junkSlots()
        if #list == 0 then return false end
        local use = (Cn and Cn.UseContainerItem) or UseContainerItem
        local i = 0
        sellEarned, sellSold = 0, 0
        selling = C_Timer.NewTicker(0.15, function()
            i = i + 1
            local s = list[i]
            if not s or not MerchantFrame:IsShown() then
                stopSelling(MerchantFrame:IsShown())
                return
            end
            -- Still the same grey item there (nothing moved in the meantime).
            local quality, _, locked = slotData(s.bag, s.slot)
            if quality == 0 and not locked then
                use(s.bag, s.slot)
                sellEarned, sellSold = sellEarned + s.value, sellSold + 1
            end
        end)
        return true
    end

    local ev = CreateFrame("Frame")
    for _, name in ipairs({ "MERCHANT_SHOW", "MERCHANT_CLOSED", "MERCHANT_UPDATE", "BAG_UPDATE_DELAYED",
        "QUEST_LOG_UPDATE" }) do
        pcall(ev.RegisterEvent, ev, name)
    end
    ev:SetScript("OnEvent", function(_, event)
        if event == "MERCHANT_CLOSED" then
            showToken = showToken + 1
            stopSelling(false)
            autoDone = false
            if button then button:Hide() end
            return
        end
        if event == "MERCHANT_SHOW" then
            autoDone = false
            showToken = showToken + 1
            local tok = showToken
            -- The window and its items are there a moment after the event.
            C_Timer.After(0.3, function()
                if tok ~= showToken or not MerchantFrame:IsShown() then return end
                recordPrices()
                local isSelling = sellJunk()
                repair()
                refresh()
                if not isSelling then tryAutoBuy() end
            end)
            return
        end
        if event == "MERCHANT_UPDATE" and MerchantFrame:IsShown() then recordPrices() end
        C.shopRefresh()
    end)
end

end -- shopping

do
-- At the bank: everything the quests in the log still need from it.
bankReminder = function()
    if not settings().reminders then return end
    local all, byId, titles, seenTitle = {}, {}, {}, {}
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID and not C_QuestLog.IsComplete(info.questID) then
            local needs = bankNeeds(info.questID)
            if needs then
                local title = info.title or ("#" .. info.questID)
                if not seenTitle[title] then
                    seenTitle[title] = true
                    titles[#titles + 1] = title
                end
                for _, n in ipairs(needs) do
                    local prev = byId[n.id]
                    if prev then
                        prev.take = math.min(prev.count, prev.take + n.take)
                        if n.required then prev.required = (prev.required or 0) + n.required end
                    else
                        local copy = {
                            id = n.id,
                            name = n.name,
                            count = n.count,
                            take = n.take,
                            required = n.required,
                            inBags = n.inBags,
                        }
                        byId[n.id] = copy
                        all[#all + 1] = copy
                    end
                end
                ns.say(L.QB_IN_BANK:format(bankText(needs, true)) .. " - " .. title)
            end
        end
    end
    if #all > 0 then
        showAlert(L.QB_TAKE:format(bankText(all, true)), getIcon and getIcon(all[1].id), false,
            table.concat(titles, ", "))
    end
end

-- Items the currently shown quest turn-in requires, when the player lacks them in bags but holds enough in the bank
-- to finish the turn-in right away. Returns nil if anything is still short even with the bank.
local function turnInBankNeeds(questID)
    local bank = C.bankCounts()
    if type(bank) ~= "table" or not next(bank) then return nil end
    if GetNumQuestItems and GetQuestItemInfo then
        local n = GetNumQuestItems() or 0
        if n == 0 then return nil end
        local out, seen = {}, {}
        for i = 1, n do
            local name, _, numItems, _, _, itemID = GetQuestItemInfo("required", i)
            if type(itemID) ~= "number" and GetQuestItemLink then
                local link = GetQuestItemLink("required", i)
                itemID = link and tonumber(link:match("item:(%d+)")) or nil
            end
            if type(itemID) ~= "number" then return nil end
            local req = (type(numItems) == "number" and numItems > 0) and numItems or 1
            local inBags = getCount(itemID) or 0
            if inBags < req then
                local inBank = bank[itemID] or 0
                if inBags + inBank < req then return nil end
                if not seen[itemID] then
                    seen[itemID] = true
                    out[#out + 1] = {
                        id = itemID,
                        name = name or itemLabel(itemID),
                        count = inBank,
                        take = req - inBags,
                        required = req,
                        inBags = inBags,
                    }
                end
            end
        end
        return #out > 0 and out or nil
    end
    local needs = bankNeeds(questID)
    if not needs then return nil end
    for _, item in ipairs(needs) do
        if not item.required or (item.inBags or 0) + item.count < item.required then return nil end
    end
    return needs
end

-- At the quest giver, turning in a quest that lacks an item the bank holds enough of to finish it.
turnInReminder = function()
    if not settings().reminders then return end
    if IsQuestCompletable and IsQuestCompletable() then return end
    local questID = GetQuestID and GetQuestID()
    if not (questID and questID > 0) then return end
    local needs = turnInBankNeeds(questID)
    if not needs then return end
    local title = GetTitleText and GetTitleText()
    if not title or title == "" then
        title = (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID))
            or field(QDB.Quest, questID, "name") or ("#" .. questID)
    end
    showAlert(L.QB_TURNIN:format(bankText(needs)), getIcon and getIcon(needs[1].id), false, title)
end
end

-- Free slots in the general bags (backpack and bags 1-4, plain bags only: a profession or special bag does not
-- take loot of every kind): Monra Bag System's count when it gives one, else our own. free, total or nil.
function C.freeBagSlots()
    local mbs = _G.MonraBagSystemAPI
    if type(mbs) == "table" and type(mbs.GetFreeSlots) == "function" then
        local ok, free, total = pcall(mbs.GetFreeSlots)
        if ok and type(free) == "number" then return free, total end
    end
    local numFree = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
    if not numFree then return nil end
    local free, total = 0, 0
    for bag = 0, 4 do
        local n, family = numFree(bag)
        if type(n) == "number" and (family == nil or family == 0) then
            free = free + n
            total = total + (getNumSlots(bag) or 0)
        end
    end
    if total == 0 then return nil end
    return free, total
end

-- Entering a dungeon or raid with the bags almost full: one alert per entry (the loot would not fit).
function C.bagsFullReminder()
    local s = settings()
    local kind = here.instanceType
    if not (here.inInstance and (kind == "party" or kind == "raid")) then
        C.bagsFullTold = nil
        return
    end
    if C.bagsFullTold or s.bagsFullReminder == false then return end
    local free, total = C.freeBagSlots()
    if not free then return end
    C.bagsFullTold = true
    local limit = tonumber(s.bagsFullThreshold) or 6
    if free >= limit then return end
    local name = here.instanceName or (here.area and areaName(here.area)) or ""
    local msg = L.QT_BAGS_FULL:format(free)
    ns.say(msg .. (name ~= "" and (" - " .. name) or ""))
    showAlert(msg, "Interface/Icons/INV_Misc_Bag_08", false, L.QT_BAGS_FULL_SUB)
end

-- Quest items in the bags worth deleting: no sell value, and no quest of this character needs them.
-- sure = every quest the database ties the item to is done (or not for this character); otherwise the use is
-- unknown and the player decides.
do (function()
-- Dungeon/raid keys, attunements, boss-summoning items, and permanent quest tools that must never be deleted.
local PROTECTED_KEY_ITEMS = {
    [5396] = true,  -- Key to Searing Gorge
    [6893] = true,  -- Workshop Key (Gnomeregan)
    [7146] = true,  -- The Scarlet Key
    [9240] = true,  -- Mallet of Zul'Farrak
    [11000] = true, -- Shadowforge Key
    [12219] = true, -- Unadorned Seal of Ascension (UBRS pre-quest)
    [12344] = true, -- Seal of Ascension (UBRS)
    [12382] = true, -- Key to the City (Stratholme)
    [12846] = true, -- Argent Dawn Commission
    [13544] = true, -- Spectral Essence (Scholomance)
    [13704] = true, -- Skeleton Key (Scholomance)
    [16309] = true, -- Drakefire Amulet (Onyxia)
    [17191] = true, -- Scepter of Celebras (Maraudon)
    [17203] = true, -- Sulfuron Ingot
    [17333] = true, -- Aqual Quintessence (Molten Core)
    [18249] = true, -- Crescent Key (Dire Maul)
    [18250] = true, -- Gordok Shackle Key
    [18266] = true, -- Gordok Courtyard Key
    [18268] = true, -- Gordok Inner Door Key
    [18562] = true, -- Elementium Ore
    [18563] = true, -- Bindings of the Windseeker (Left)
    [18564] = true, -- Bindings of the Windseeker (Right)
    [18987] = true, -- Blackhand's Command (BWL attunement)
    [19974] = true, -- Mudskunk Lure (ZG)
    [20402] = true, -- Agent of Nozdormu
    [21176] = true, -- Black Qiraji Resonating Crystal
    [21229] = true, -- Qiraji Lord's Insignia
    [21986] = true, -- Banner of Provocation (T0.5)
    [22057] = true, -- Brazier of Invocation (T0.5)
    [22520] = true, -- Phylactery of Kel'Thuzad
    [22754] = true, -- Eternal Quintessence (Molten Core)
    [24140] = true, -- Blackened Urn (Nightbane, Karazhan)
    [24490] = true, -- The Master's Key (Karazhan)
    [27991] = true, -- Shadow Labyrinth Key
    [28395] = true, -- Shattered Halls Key
    [29905] = true, -- Kael's Vial Remnant (Hyjal attunement)
    [29906] = true, -- Vashj's Vial Remnant (Hyjal attunement)
    [30622] = true, -- Flamewrought Key (Alliance)
    [30623] = true, -- Reservoir Key
    [30633] = true, -- Auchenai Key
    [30634] = true, -- Warpforged Key
    [30635] = true, -- Key of Time
    [30637] = true, -- Flamewrought Key (Horde)
    [31084] = true, -- Key to the Arcatraz
    [31241] = true, -- Primed Key Mold (Shattered Halls)
    [31704] = true, -- The Tempest Key
    [32405] = true, -- Verdant Sphere
    [32449] = true, -- Essence-Infused Moonstone (Anzu)
    [32649] = true, -- Medallion of Karabor (Black Temple)
    [32757] = true, -- Blessed Medallion of Karabor
    [44581] = true, -- Heroic Key to the Focusing Iris
    [44582] = true, -- Key to the Focusing Iris
    [45796] = true, -- Celestial Planetarium Key
    [45798] = true, -- Heroic Celestial Planetarium Key
}

local function isKeyOrAttunementName(name)
    if type(name) ~= "string" or name == "" then return false end
    local lo = name:lower()
    for _, pat in ipairs({
        "attun", "medallion", "quintessence", "scepter", "mallet", "brazier",
        "seal of ", "amulet", "moonstone", "vial remnant", "blackened urn", "key",
    }) do
        if lo:find(pat, 1, true) then return true end
    end
    return false
end

local function formatMoney(copper)
    copper = tonumber(copper) or 0
    if copper <= 0 then return nil end
    if GetCoinTextureString then return GetCoinTextureString(copper) end
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. "g" end
    if s > 0 then parts[#parts + 1] = s .. "s" end
    if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
    return table.concat(parts, " ")
end

local function fitsPlayer(questID)
    return C.ownSide(questID)
end
C.fitsPlayer = fitsPlayer

local function questUsesItem(questID, itemID)
    if field(QDB.Quest, questID, "sourceItemId") == itemID then return true end
    for _, id in ipairs(field(QDB.Quest, questID, "requiredSourceItems") or {}) do
        if id == itemID then return true end
    end
    local o = field(QDB.Quest, questID, "objectives")
    if type(o) == "table" then
        for _, e in ipairs(o[3] or {}) do if e[1] == itemID then return true end end
        for _, e in ipairs(o[6] or {}) do if e[3] == itemID then return true end end
    end
    local entry = journalQuest(questID)
    if entry then
        for _, key in ipairs({ "requiredItem", "startItem", "noteItem" }) do
            if type(entry.q[key]) == "table" and entry.q[key][1] == itemID then return true end
        end
    end
    return false
end

local function neededItems()
    local need = {}
    local function add(id)
        if type(id) == "number" then need[id] = true end
    end
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID then
            local q = info.questID
            add(field(QDB.Quest, q, "sourceItemId"))
            for _, id in ipairs(field(QDB.Quest, q, "requiredSourceItems") or {}) do add(id) end
            local o = field(QDB.Quest, q, "objectives")
            if type(o) == "table" then
                for _, e in ipairs(o[3] or {}) do add(e[1]) end
                for _, e in ipairs(o[6] or {}) do add(e[3]) end
            end
            if GetQuestLogSpecialItemInfo then
                local link = GetQuestLogSpecialItemInfo(i)
                add(link and tonumber(link:match("item:(%d+)")))
            end
            local entry = journalQuest(q)
            if entry then
                for _, key in ipairs({ "requiredItem", "startItem", "noteItem" }) do
                    if type(entry.q[key]) == "table" then add(entry.q[key][1]) end
                end
            end
        end
    end
    return need
end

-- A quest this character can never take any more: its alternative is done, the quest it leads to is done, it closed
-- with another quest, or the player is past its top level (levels only go up).
local function closedForGood(q, level)
    local Q = QDB.Quest
    local exclusive = field(Q, q, "exclusiveTo")
    if type(exclusive) == "table" then
        for _, other in ipairs(exclusive) do
            if done(other) then return true end
        end
    end
    local untilDone = field(Q, q, "availableUntilCompleted")
    if untilDone and done(untilDone) then return true end
    local leadsTo = field(Q, q, "breadcrumbForQuestId")
    if leadsTo and leadsTo > 0 and done(leadsTo) then return true end
    local maxLevel = field(Q, q, "requiredMaxLevel")
    if maxLevel and maxLevel > 0 and level > maxLevel then return true end
    return false
end

local function isProtectedItem(id, equipLoc, bindType)
    if PROTECTED_KEY_ITEMS[id] then return true end
    if type(equipLoc) == "string" and equipLoc ~= "" then return true end
    if type(bindType) == "number" and bindType >= 7 then return true end
    return false
end

local function chainNeedsItem(questID, itemID, level)
    local seen = { [questID] = true }
    local cur = field(QDB.Quest, questID, "nextQuestInChain")
    for _ = 1, 5 do
        if type(cur) ~= "number" or cur <= 0 or seen[cur] then break end
        seen[cur] = true
        if (onQuest(cur) or (not done(cur) and fitsPlayer(cur) and not closedForGood(cur, level)))
            and questUsesItem(cur, itemID) then
            return true
        end
        cur = field(QDB.Quest, cur, "nextQuestInChain")
    end
    return false
end

local function entityNames(entity, ids)
    local out, seen = {}, {}
    for _, eid in ipairs(ids or {}) do
        local n = field(entity, eid, "name")
        if n and not seen[n] then
            seen[n] = true
            out[#out + 1] = n
            if #out == 3 then break end
        end
    end
    return #out > 0 and table.concat(out, ", ") or nil
end

local function describeItemSources(id, related, rewardQuests)
    local sources = {}
    local npcs = field(QDB.Item, id, "npcDrops")
    if type(npcs) == "table" and #npcs > 0 then
        local s = entityNames(QDB.Npc, npcs)
        if s then sources[#sources + 1] = L.QC_SRC_NPC:format(s) end
    end
    local objs = field(QDB.Item, id, "objectDrops")
    if type(objs) == "table" and #objs > 0 then
        local s = entityNames(QDB.Object, objs)
        if s then sources[#sources + 1] = L.QC_SRC_OBJ:format(s) end
    end
    local items = field(QDB.Item, id, "itemDrops")
    if type(items) == "table" and #items > 0 then
        local s = entityNames(QDB.Item, items)
        if s then sources[#sources + 1] = L.QC_SRC_ITEM:format(s) end
    end
    local vendors = field(QDB.Item, id, "vendors")
    if type(vendors) == "table" and #vendors > 0 then
        local s = entityNames(QDB.Npc, vendors)
        if s then sources[#sources + 1] = L.QC_SRC_VENDOR:format(s) end
    end
    if type(rewardQuests) == "table" and #rewardQuests > 0 then
        local s = entityNames(QDB.Quest, rewardQuests)
        if s then sources[#sources + 1] = L.QC_SRC_REWARD:format(s) end
    end
    if #sources == 0 then
        for _, q in ipairs(related) do
            if field(QDB.Quest, q, "sourceItemId") == id then
                sources[#sources + 1] = L.QC_SRC_QUEST
                break
            end
        end
    end
    return sources, sources[1] or L.QC_SRC_UNKNOWN
end

local function describeQuests(related, rewardQuests, startId, slotStartId, level)
    local quests, seen, rewardSet = {}, {}, {}
    for _, q in ipairs(rewardQuests or {}) do rewardSet[q] = true end
    local function addQ(q)
        if type(q) ~= "number" or q <= 0 or seen[q] then return end
        seen[q] = true
        local qName = field(QDB.Quest, q, "name") or ("#" .. q)
        local z = questZone(q)
        local zName = z and areaName(z)
        local tag
        if rewardSet[q] then
            tag = L.QC_QUEST_REWARD
        elseif q == startId or q == slotStartId then
            tag = L.QC_QUEST_STARTS
        elseif done(q) then
            tag = L.QC_QUEST_DONE
        elseif not fitsPlayer(q) then
            tag = L.QC_QUEST_WRONG
        elseif closedForGood(q, level) then
            tag = L.QC_QUEST_CLOSED
        else
            tag = L.QC_QUEST_DONE
        end
        quests[#quests + 1] = { id = q, name = qName, zone = zName, tag = tag }
    end
    for _, q in ipairs(related) do addQ(q) end
    for _, q in ipairs(rewardQuests or {}) do addQ(q) end
    local summary
    if #quests > 0 then
        local first = quests[1]
        summary = first.name .. " (" .. first.tag .. ")" .. (first.zone and (" - " .. first.zone) or "")
        if #quests > 1 then summary = summary .. " +" .. (#quests - 1) end
    else
        summary = L.QC_QUEST_UNKNOWN
    end
    return quests, summary
end

-- The clean-up verdict on one quest item: nil when the window does not list it (not a quest item, item info not
-- cached yet, a quest still needs it, a protected key or tool), else a table whose sure is true for the "safe to
-- delete" (ticked) rows. need: neededItems(); startsID, active: the bag slot's quest (slotQuest), if known.
-- The window (cleanupCandidates) and QuestTrackerProAPI.IsObsoleteQuestItem both judge through this one function.
local function judgeQuestItem(id, need, level, startsID, active)
    if not id then return nil end
    local classID = itemInfoInstant and select(6, itemInfoInstant(id))
    local equipLoc, sellPrice, bindType
    if itemInfo then
        local _, _, _, _, _, _, _, _, eq, _, sp, _, _, bt = itemInfo(id)
        equipLoc, sellPrice, bindType = eq, sp, bt
    end
    -- Quest items with cached itemInfo only; protected keys/equippables/needed items are never listed.
    if classID ~= QUEST_CLASS or sellPrice == nil or need[id] or isProtectedItem(id, equipLoc, bindType) then
        return nil
    end
    local related = {}
    for _, q in ipairs(field(QDB.Item, id, "relatedQuests") or {}) do related[#related + 1] = q end
    local starts = field(QDB.Item, id, "startQuest")
    if type(starts) == "number" and starts > 0 then related[#related + 1] = starts end
    if startsID and startsID > 0 then related[#related + 1] = startsID end
    local rewardQuests = field(QDB.Item, id, "questRewards") or {}
    local itemName = itemLabel(id)
    local keyLike = isKeyOrAttunementName(itemName)
    local hasOnUse = (GetItemSpell and GetItemSpell(id) ~= nil) or false
    if keyLike and (#rewardQuests > 0 or hasOnUse) then return nil end
    if active then return nil end
    for _, q in ipairs(related) do
        -- On it, still to do, or needed by a follow-up quest in the chain: keep.
        if onQuest(q) or (not done(q) and fitsPlayer(q) and not closedForGood(q, level))
            or chainNeedsItem(q, id, level) then
            return nil
        end
    end
    local hasReward = (#rewardQuests > 0)
    local hasValue = (sellPrice > 0)
    local isUnbound = (bindType == 0)
    local sure, reason = false, nil
    if #related > 0 and not hasValue and not hasReward and not isUnbound and not keyLike and not hasOnUse then
        sure, reason = true, L.QC_DONE
    elseif keyLike then
        reason = L.QC_REASON_KEY
    elseif hasValue then
        reason = L.QC_REASON_SELL
    elseif hasReward then
        reason = L.QC_REASON_REWARD
    elseif #related == 0 then
        reason = L.QC_UNKNOWN
    elseif isUnbound then
        reason = L.QC_REASON_UNBOUND
    else
        reason = L.QC_UNKNOWN
    end
    return {
        sure = sure, reason = reason, sellPrice = sellPrice, name = itemName,
        related = related, rewardQuests = rewardQuests, starts = starts,
    }
end

local function cleanupCandidates()
    local need = neededItems()
    local level = UnitLevel("player") or 1
    local out = {}
    for _, bag in ipairs(playerBags()) do
        for slot = 1, getNumSlots(bag) or 0 do
            local id, count, link, icon, locked = slotInfo(bag, slot)
            local startsID, active
            if id and not locked then startsID, active = slotQuest(bag, slot) end
            local v = id and not locked and judgeQuestItem(id, need, level, startsID, active)
            if v then
                local sellPrice = v.sellPrice
                local qty = count or 1
                local totalPrice = sellPrice * qty
                local valueText = totalPrice > 0 and formatMoney(totalPrice) or L.QC_VAL_NONE
                local valueTip
                if totalPrice > 0 then
                    valueTip = qty > 1
                        and L.QC_VAL_EACH:format(formatMoney(totalPrice), formatMoney(sellPrice))
                        or L.QC_VAL_SELL:format(formatMoney(totalPrice))
                else
                    valueTip = L.QC_VAL_NONE
                end
                local sources, shortSource = describeItemSources(id, v.related, v.rewardQuests)
                local quests, questSummary = describeQuests(v.related, v.rewardQuests, v.starts, startsID, level)
                out[#out + 1] = {
                    bag = bag, slot = slot, id = id, count = qty, link = link, icon = icon,
                    name = v.name, sure = v.sure, reason = v.reason, checked = v.sure,
                    sellPrice = sellPrice, totalPrice = totalPrice, valueText = valueText, valueTip = valueTip,
                    sources = sources, shortSource = shortSource,
                    quests = quests, questSummary = questSummary,
                }
            end
        end
    end
    table.sort(out, function(a, b)
        if a.sure ~= b.sure then return a.sure end
        return a.name < b.name
    end)
    return out
end
C.cleanupCandidates = cleanupCandidates

-- Monra Bag System asks isObsoleteQuestItem for every bag and bank slot it draws. What the quest log needs and
-- where each item first sits in the bags are read once per frame (GetTime changes every frame) and again after a
-- quest log or bag change, not once per call: { [itemID] = bag * 1000 + slot }.
local obsNeed, obsSlots, obsAt
function C.forgetObsoleteState()
    obsNeed, obsSlots, obsAt = nil, nil, nil
end

-- Would the clean-up window offer this item as safe to delete (a ticked row)? The bag slot's own quest info is used
-- when the item is in the bags; locked slots do not matter here.
function C.isObsoleteQuestItem(itemID)
    if type(itemID) ~= "number" or itemID <= 0 then return false end
    -- Only quest items can be judged obsolete (judgeQuestItem's first test): the rest needs no scan at all.
    if not (itemInfoInstant and select(6, itemInfoInstant(itemID)) == QUEST_CLASS) then return false end
    local now = GetTime()
    if obsAt ~= now or not obsNeed then
        obsNeed, obsSlots, obsAt = neededItems(), nil, now
    end
    if not obsSlots then
        obsSlots = {}
        for _, bag in ipairs(playerBags()) do
            for slot = 1, getNumSlots(bag) or 0 do
                local id = slotInfo(bag, slot)
                if id and not obsSlots[id] then obsSlots[id] = bag * 1000 + slot end
            end
        end
    end
    local startsID, active
    local pos = obsSlots[itemID]
    if pos then startsID, active = slotQuest(math.floor(pos / 1000), pos % 1000) end
    local v = judgeQuestItem(itemID, obsNeed, UnitLevel("player") or 1, startsID, active)
    return (v and v.sure) and true or false
end

local cleanRows, cleanList, questList = {}, {}, {}
-- The player's own ticks, by item / quest: a new scan (after each delete/abandon) keeps them.
local cleanTicks, questTicks = {}, {}
local cleanTab = "items"

local function isGrayQuest(qLevel, playerLevel)
    if type(qLevel) ~= "number" or qLevel <= 0 then return false end
    if GetQuestDifficultyColor then
        local c = GetQuestDifficultyColor(qLevel)
        if c then
            if c.font == "QuestDifficulty_Trivial" then return true end
            if c.r and c.g and c.b and c.r <= 0.55 and c.g <= 0.55 and c.b <= 0.55 and math.abs(c.r - c.g) < 0.05 then
                return true
            end
        end
    end
    return (playerLevel - qLevel) >= 9
end

local function lowLevelQuestCandidates()
    local playerLevel = UnitLevel("player") or 1
    local bagItems = {}
    for _, bag in ipairs(playerBags()) do
        for slot = 1, getNumSlots(bag) or 0 do
            local id, count = slotInfo(bag, slot)
            if id then bagItems[#bagItems + 1] = { id = id, count = count or 1, name = itemLabel(id) } end
        end
    end
    local out = {}
    local n = C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetNumQuestLogEntries() or 0
    for i = 1, n do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID then
            local qID = info.questID
            local complete = (C_QuestLog.IsComplete and C_QuestLog.IsComplete(qID)) or info.isComplete
            local qLevel = info.level or field(QDB.Quest, qID, "questLevel") or 0
            if not complete and isGrayQuest(qLevel, playerLevel) then
                local title = info.title or field(QDB.Quest, qID, "name") or ("#" .. qID)
                local z = questZone(qID)
                local zName = z and areaName(z) or L.QC_QUEST_UNKNOWN
                local objs = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(qID) or {}
                local doneCount, totalCount = 0, #objs
                for _, o in ipairs(objs) do
                    if o.finished then doneCount = doneCount + 1 end
                end
                local progText = totalCount > 0 and L.QC_OBJ_PROG:format(doneCount, totalCount) or L.QC_OBJ_NONE
                local qBags, qBagCount = {}, 0
                for _, bi in ipairs(bagItems) do
                    if questUsesItem(qID, bi.id) then
                        qBagCount = qBagCount + 1
                        qBags[#qBags + 1] = bi.name .. (bi.count > 1 and (" x" .. bi.count) or "")
                    end
                end
                local special = (info.frequency and info.frequency > 0) or (info.suggestedGroup and info.suggestedGroup > 0)
                local sure = not special
                local reason = sure and L.QC_GRAY_SAFE or L.QC_KEEP_SPECIAL
                local diff = math.max(1, playerLevel - qLevel)
                out[#out + 1] = {
                    id = qID,
                    level = qLevel,
                    title = title,
                    zone = zName,
                    diff = diff,
                    progText = progText,
                    bagCount = qBagCount,
                    bagNames = qBags,
                    sure = sure,
                    checked = sure,
                    reason = reason,
                }
            end
        end
    end
    table.sort(out, function(a, b)
        if a.level ~= b.level then return a.level < b.level end
        return a.title < b.title
    end)
    return out
end
C.lowLevelQuestCandidates = lowLevelQuestCandidates

local function activeList()
    return cleanTab == "quests" and questList or cleanList
end

local function cleanChecked()
    local n = 0
    for _, r in ipairs(activeList()) do
        if r.checked then n = n + 1 end
    end
    return n
end

-- The next entry the action button takes: the first ticked one (highlighted in the list).
local function cleanNext()
    for _, r in ipairs(activeList()) do
        if r.checked then return r end
    end
end

local function abandonNext()
    if InCombatLockdown() then
        ns.say(L.QC_COMBAT)
        return
    end
    local r = cleanNext()
    if not r then return end
    C.abandonQuest(r.id)
    C_Timer.After(0.5, function() refreshCleanup() end)
end

-- The game deletes an item only inside the player's own click (a hardware event), one per click: not from a timer,
-- and not from a confirmation popup's button either. So each click on Delete destroys the next ticked item, the one
-- the button and the highlight name. Never in combat or over something already on the cursor.
local function deleteNext()
    if InCombatLockdown() then
        ns.say(L.QC_COMBAT)
        return
    end
    if GetCursorInfo() then return end
    local r = cleanNext()
    if not r then return end
    -- Still the same item in the same slot (the bags may have changed since the list was made) and still not protected/needed.
    local id, _, _, _, locked = slotInfo(r.bag, r.slot)
    if id == r.id and not locked and not isProtectedItem(id) and not neededItems()[id] then
        pickupItem(r.bag, r.slot)
        local kind, cursorID = GetCursorInfo()
        if kind == "item" and cursorID == r.id then
            DeleteCursorItem()
            ns.say(L.QC_DELETED:format(r.link or r.name))
        elseif CursorHasItem() then
            ClearCursor()
        end
    end
    -- Off the list at once, so the next click takes the next item; a scan follows once the bags update.
    for i, e in ipairs(cleanList) do
        if e == r then
            table.remove(cleanList, i)
            break
        end
    end
    refreshCleanup(true)
    C_Timer.After(0.5, function() refreshCleanup() end)
end

local CLEAN_ROW_H = 48

local function cleanRow(i)
    local r = cleanRows[i]
    if r then return r end
    r = CreateFrame("Button", nil, cleanFrame.content)
    r:SetSize(380, CLEAN_ROW_H)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * CLEAN_ROW_H)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r.hl = r:CreateTexture(nil, "HIGHLIGHT")
    r.hl:SetAllPoints()
    r.hl:SetColorTexture(1, 1, 1, 0.06)
    r.check = CreateFrame("CheckButton", nil, r, "UICheckButtonTemplate")
    r.check:SetSize(22, 22)
    r.check:SetPoint("LEFT", 2, 0)
    if ns.Theme and ns.Theme.SkinCheck then ns.Theme.SkinCheck(r.check) end
    r.check:SetScript("OnClick", function(self)
        if r.entry then
            r.entry.checked = self:GetChecked() and true or false
            if cleanTab == "quests" then
                questTicks[r.entry.id] = r.entry.checked
            else
                cleanTicks[r.entry.id] = r.entry.checked
            end
        end
        refreshCleanup(true)
    end)
    r.next = r:CreateTexture(nil, "BACKGROUND")
    r.next:SetAllPoints()
    r.next:SetColorTexture(1, 0.25, 0.2, 0.16)
    r.next:Hide()
    r.nextBar = r:CreateTexture(nil, "BORDER")
    r.nextBar:SetPoint("TOPLEFT", 0, 0)
    r.nextBar:SetPoint("BOTTOMLEFT", 0, 0)
    r.nextBar:SetWidth(2)
    r.nextBar:SetColorTexture(1, 0.35, 0.30, 0.90)
    r.nextBar:Hide()
    r.iconBrd = r:CreateTexture(nil, "BORDER")
    r.iconBrd:SetSize(26, 26)
    r.iconBrd:SetPoint("LEFT", r.check, "RIGHT", 4, 0)
    r.iconBrd:SetColorTexture(0, 0, 0, 0.75)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(24, 24)
    r.icon:SetPoint("CENTER", r.iconBrd, "CENTER")
    r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    r.value = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.value:SetPoint("TOPRIGHT", -6, -3)
    r.value:SetJustifyH("RIGHT")
    r.value:SetWordWrap(false)
    r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.name:SetPoint("TOPLEFT", r.iconBrd, "TOPRIGHT", 7, 5)
    r.name:SetPoint("RIGHT", r.value, "LEFT", -6, 0)
    r.name:SetJustifyH("LEFT")
    r.name:SetWordWrap(false)
    r.quest = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    r.quest:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2)
    r.quest:SetPoint("RIGHT", -6, 0)
    r.quest:SetJustifyH("LEFT")
    r.quest:SetWordWrap(false)
    r.reason = r:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    r.reason:SetPoint("TOPLEFT", r.quest, "BOTTOMLEFT", 0, -2)
    r.reason:SetPoint("RIGHT", -6, 0)
    r.reason:SetJustifyH("LEFT")
    r.reason:SetWordWrap(false)
    r:SetScript("OnClick", function(self, btn)
        if btn == "RightButton" and cleanTab == "quests" and self.entry then
            C.abandonQuest(self.entry.id)
            C_Timer.After(0.5, function() refreshCleanup() end)
            return
        end
        if not self.check then return end
        self.check:SetChecked(not self.check:GetChecked())
        local fn = self.check:GetScript("OnClick")
        if fn then fn(self.check) end
    end)
    r:SetScript("OnEnter", function(self)
        if not self.entry then return end
        local e = self.entry
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if cleanTab == "quests" then
            GameTooltip:SetText(("[%d] %s"):format(e.level, e.title), 0.7, 0.7, 0.7)
            GameTooltip:AddLine(L.QC_BELOW_LVL:format(e.diff) .. " - " .. e.zone, 0.9, 0.9, 0.9)
            GameTooltip:AddLine(e.progText, 0.9, 0.9, 0.9)
            if e.bagCount and e.bagCount > 0 then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine(L.QC_BAG_ITEMS:format(e.bagCount) .. ": " .. table.concat(e.bagNames, ", "), 1, 0.82, 0, true)
            end
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(e.reason, 0.85, 0.75, 0.45, true)
            GameTooltip:Show()
            return
        end
        GameTooltip:SetBagItem(e.bag, e.slot)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.QC_TIP_QUESTS, 1, 0.82, 0)
        if e.quests and #e.quests > 0 then
            for _, q in ipairs(e.quests) do
                local z = q.zone and (" (" .. q.zone .. ")") or ""
                GameTooltip:AddLine(("  %s (#%d) - %s%s"):format(q.name, q.id, q.tag, z), 0.9, 0.9, 0.9, true)
            end
        else
            GameTooltip:AddLine("  " .. L.QC_QUEST_UNKNOWN, 0.7, 0.7, 0.7)
        end
        GameTooltip:AddLine(L.QC_TIP_SOURCE, 1, 0.82, 0)
        if e.sources and #e.sources > 0 then
            for _, src in ipairs(e.sources) do
                GameTooltip:AddLine("  " .. src, 0.9, 0.9, 0.9, true)
            end
        else
            GameTooltip:AddLine("  " .. L.QC_SRC_UNKNOWN, 0.7, 0.7, 0.7)
        end
        GameTooltip:AddLine(L.QC_TIP_VALUE .. " " .. (e.valueTip or L.QC_VAL_NONE), 1, 0.82, 0)
        if e.reason and e.reason ~= "" then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(e.reason, 0.85, 0.75, 0.45, true)
        end
        GameTooltip:Show()
    end)
    r:SetScript("OnLeave", ns.HideTooltip)
    cleanRows[i] = r
    return r
end

-- keep: only repaint (a tick changed), do not scan the bags/log again.
function refreshCleanup(keep, autoPick)
    if not (cleanFrame and cleanFrame:IsShown()) then return end
    if not keep then
        cleanList = cleanupCandidates()
        for _, e in ipairs(cleanList) do
            if cleanTicks[e.id] ~= nil then e.checked = cleanTicks[e.id] end
        end
        questList = lowLevelQuestCandidates()
        for _, e in ipairs(questList) do
            if questTicks[e.id] ~= nil then e.checked = questTicks[e.id] end
        end
        if autoPick and #cleanList == 0 and #questList > 0 then
            cleanTab = "quests"
        end
    end
    local isQuests = (cleanTab == "quests")
    local list = activeList()
    local nextEntry = cleanNext()
    for i, e in ipairs(list) do
        local r = cleanRow(i)
        r.entry = e
        r.check:SetChecked(e.checked)
        if isQuests then
            r.icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
            r.name:SetText(("|cff9d9d9d[%d]|r %s"):format(e.level, e.title))
            r.value:SetText("|cff8f949e" .. e.zone .. "|r")
            local bagTag = (e.bagCount and e.bagCount > 0) and (" - |cffffd100" .. L.QC_BAG_ITEMS:format(e.bagCount) .. "|r") or ""
            r.quest:SetText(L.QC_BELOW_LVL:format(e.diff) .. " - " .. e.progText .. bagTag)
            r.reason:SetText(e.reason or "")
        else
            r.icon:SetTexture(e.icon or (getIcon and getIcon(e.id)) or 134400)
            r.name:SetText((e.link or e.name) .. (e.count > 1 and (" x" .. e.count) or ""))
            r.value:SetText((e.totalPrice and e.totalPrice > 0) and e.valueText or "|cff8f949e0c|r")
            r.quest:SetText(e.questSummary or L.QC_QUEST_UNKNOWN)
            r.reason:SetText((e.shortSource or L.QC_SRC_UNKNOWN) .. " - " .. (e.reason or ""))
        end
        local isNext = (e == nextEntry)
        r.next:SetShown(isNext)
        r.nextBar:SetShown(isNext)
        r:Show()
    end
    for i = #list + 1, #cleanRows do
        cleanRows[i]:Hide()
        cleanRows[i].entry = nil
    end
    cleanFrame.content:SetHeight(math.max(1, #list * CLEAN_ROW_H))
    cleanFrame.hint:SetText(isQuests and L.QC_QUEST_HINT or L.QC_HINT)
    cleanFrame.empty:SetText(isQuests and L.QC_QUEST_EMPTY or L.QC_EMPTY)
    cleanFrame.empty:SetShown(#list == 0)
    cleanFrame.tabItems:SetText(("%s (%d)"):format(L.QC_TAB_ITEMS, #cleanList))
    cleanFrame.tabQuests:SetText(("%s (%d)"):format(L.QC_TAB_QUESTS, #questList))
    cleanFrame.tabItems:SetEnabled(isQuests)
    cleanFrame.tabQuests:SetEnabled(not isQuests)
    local n = cleanChecked()
    cleanFrame.toggleAll:SetText((#list > 0 and n == #list) and L.QC_NONE or L.QC_ALL)
    cleanFrame.toggleAll:SetEnabled(#list > 0)
    cleanFrame.delete:SetText((isQuests and L.QC_ABANDON_NEXT or L.QC_DELETE_NEXT):format(n))
    cleanFrame.delete:SetEnabled(n > 0)
end
C.refreshCleanupIfOpen = function()
    if cleanFrame and cleanFrame:IsShown() then refreshCleanup() end
end

function openCleanup()
    if not cleanFrame then
        local f = CreateFrame("Frame", "QuestTrackerProCleanupFrame", UIParent, "BasicFrameTemplateWithInset")
        f:SetSize(430, 490)
        f:SetFrameStrata("HIGH")
        f:SetClampedToScreen(true)
        f:SetMovable(true)
        f:EnableMouse(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", function(self)
            self:StopMovingOrSizing()
            local point, _, relativePoint, x, y = self:GetPoint()
            settings().cleanPos = { point, relativePoint, x, y }
        end)
        local pos = settings().cleanPos
        if pos then f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else f:SetPoint("CENTER") end
        tinsert(UISpecialFrames, "QuestTrackerProCleanupFrame")
        local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        title:SetPoint("TOP", 0, -5)
        title:SetText(L.QC_TITLE)
        f.tabItems = ns.MakeButton(f, L.QC_TAB_ITEMS, 130)
        f.tabItems:SetPoint("TOPLEFT", 14, -30)
        f.tabItems:SetScript("OnClick", function()
            cleanTab = "items"
            refreshCleanup()
        end)
        f.tabQuests = ns.MakeButton(f, L.QC_TAB_QUESTS, 130)
        f.tabQuests:SetPoint("LEFT", f.tabItems, "RIGHT", 6, 0)
        f.tabQuests:SetScript("OnClick", function()
            cleanTab = "quests"
            refreshCleanup()
        end)
        local hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        hint:SetPoint("TOPLEFT", 14, -58)
        hint:SetPoint("RIGHT", -14, 0)
        hint:SetJustifyH("LEFT")
        hint:SetText(L.QC_HINT)
        f.hint = hint
        local scrollFrame = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
        scrollFrame:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", -2, -10)
        scrollFrame:SetPoint("BOTTOMRIGHT", -32, 46)
        f.content = CreateFrame("Frame", nil, scrollFrame)
        f.content:SetSize(380, 1)
        scrollFrame:SetScrollChild(f.content)
        f.empty = f:CreateFontString(nil, "OVERLAY", "GameFontDisable")
        f.empty:SetPoint("CENTER", scrollFrame, "CENTER")
        f.empty:SetText(L.QC_EMPTY)
        f.delete = ns.MakeButton(f, "", 185)
        f.delete:SetPoint("BOTTOMRIGHT", -12, 12)
        f.delete:SetScript("OnClick", function()
            if cleanTab == "quests" then abandonNext() else deleteNext() end
        end)
        -- The button names the item/quest its next click acts on.
        f.delete:SetScript("OnEnter", function(self)
            local r = cleanNext()
            if not r then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            local tip = cleanTab == "quests"
                and L.QC_ABANDON_TIP:format(r.title)
                or L.QC_NEXT_TIP:format(r.link or r.name)
            GameTooltip:SetText(tip, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        f.delete:SetScript("OnLeave", ns.HideTooltip)
        local again = ns.MakeButton(f, L.QC_REFRESH, 84)
        again:SetPoint("BOTTOMLEFT", 12, 12)
        again:SetScript("OnClick", function() refreshCleanup() end)
        f.toggleAll = ns.MakeButton(f, L.QC_ALL, 64)
        f.toggleAll:SetPoint("LEFT", again, "RIGHT", 6, 0)
        f.toggleAll:SetScript("OnClick", function()
            local list = activeList()
            local target = (cleanChecked() < #list)
            local ticks = (cleanTab == "quests") and questTicks or cleanTicks
            for _, e in ipairs(list) do
                e.checked = target
                ticks[e.id] = target
            end
            refreshCleanup(true)
        end)
        f:SetScript("OnShow", function() refreshCleanup(false, true) end)
        f:Hide()
        if ns.Theme and ns.Theme.RegisterDialog then
            ns.Theme.RegisterDialog(f, {
                close = f.CloseButton,
                inset = f.Inset,
                scrollBars = { scrollFrame.ScrollBar },
                buttons = { f.tabItems, f.tabQuests, f.delete, again, f.toggleAll },
            })
        end
        cleanFrame = f
    end
    cleanFrame:Show()
end

end)() end -- clean-up
end -- (bags, bank and clean-up scope)

local function hintFor(sources, text)
    local lower = text:lower()
    for _, s in ipairs(sources) do
        if lower:find(s.key, 1, true) then return s.text, s end
    end
    return nil
end

-- Outside a dungeon (hints everywhere off): only the item objectives a dungeon boss has to drop.
function C.bossDropSources(questID)
    local out
    for _, s in ipairs(objectiveSources(questID) or C.none) do
        if s.boss then
            out = out or {}
            out[#out + 1] = s
        end
    end
    return out
end

local function difficultyRGB(level)
    if GetQuestDifficultyColor and level and level > 0 then
        local c = GetQuestDifficultyColor(level)
        if c then return c.r, c.g, c.b end
    end
    return 1, 0.82, 0
end

local function names(entity, ids)
    local out = {}
    for _, id in ipairs(ids or {}) do
        local n = field(entity, id, "name")
        if n then out[#out + 1] = n end
        if #out == 3 then break end
    end
    return table.concat(out, ", ")
end

---------------------------------------------------------------------------
-- Rewards and upgrades: what a quest gives and whether it is an upgrade for this character - Pawn's percentage
-- (its best scale) and GearQuest's upgrade mark. A 20%+ upgrade makes the quest, and the chain leading to it,
-- worth doing. Everything hangs off C so the file stays under Lua's 200 locals.
---------------------------------------------------------------------------

do
    (function()
    local BIG = 0.20
    local cache, waiting = {}, {}
    local levelHint, lastSkillStamp, skillCache

    -- Every value of fn(...), or nothing when fn is missing or raises (zero table allocation).
    local function tailCall(ok, ...)
        if ok then return ... end
    end
    local function call(fn, ...)
        if not fn then return nil end
        return tailCall(pcall(fn, ...))
    end

    local spellNameFn = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
    local subClassInfoFn = (C_Item and C_Item.GetItemSubClassInfo) or GetItemSubClassInfo
    local isSpellKnownFn = IsPlayerSpell or (C_SpellBook and C_SpellBook.IsSpellKnown)

    -- Weapon subclass -> { spellID, fallbackName }. Matches WoW Forever / Classic weapon skills.
    local WEAPON_SPELL = {
        [0]  = { 196, "One-Handed Axes" },
        [1]  = { 197, "Two-Handed Axes" },
        [2]  = { 264, "Bows" },
        [3]  = { 266, "Guns" },
        [4]  = { 198, "One-Handed Maces" },
        [5]  = { 199, "Two-Handed Maces" },
        [6]  = { 200, "Polearms" },
        [7]  = { 201, "One-Handed Swords" },
        [8]  = { 202, "Two-Handed Swords" },
        [10] = { 227, "Staves" },
        [13] = { 15590, "Fist Weapons" },
        [15] = { 1180, "Daggers" },
        [16] = { 2567, "Thrown" },
        [18] = { 5011, "Crossbows" },
        [19] = { 5009, "Wands" },
    }
    -- Weapon subclasses each class can ever learn, and the minimum level to learn them.
    local CLASS_WEAPONS = {
        WARRIOR = { [0]=1, [1]=1, [2]=1, [3]=1, [4]=1, [5]=1, [6]=20, [7]=1, [8]=1, [10]=1, [13]=1, [15]=1, [16]=1, [18]=1 },
        PALADIN = { [0]=1, [1]=1, [4]=1, [5]=1, [6]=20, [7]=1, [8]=1 },
        HUNTER  = { [0]=1, [1]=1, [2]=1, [3]=1, [6]=20, [7]=1, [8]=1, [10]=1, [13]=1, [15]=1, [18]=1 },
        ROGUE   = { [0]=1, [2]=1, [3]=1, [4]=1, [7]=1, [13]=1, [15]=1, [16]=1, [18]=1 },
        PRIEST  = { [4]=1, [10]=1, [15]=1, [19]=1 },
        SHAMAN  = { [0]=1, [1]=20, [4]=1, [5]=20, [10]=1, [13]=1, [15]=1 },
        MAGE    = { [7]=1, [10]=1, [15]=1, [19]=1 },
        WARLOCK = { [7]=1, [10]=1, [15]=1, [19]=1 },
        DRUID   = { [4]=1, [5]=1, [6]=20, [10]=1, [13]=1, [15]=1 },
    }
    local DUAL_WIELD_SPELL = 674
    local DUAL_WIELD_LEVEL = { ROGUE = 10, WARRIOR = 20, HUNTER = 20 }
    local ARMOR_SPELL = {
        [1] = { 9078, "Cloth" },
        [2] = { 9077, "Leather" },
        [3] = { 8737, "Mail" },
        [4] = { 750,  "Plate Mail" },
    }
    local ARMOR_SLOTS = { 1, 3, 5, 6, 7, 8, 9, 10 }
    local SHIELD_CLASSES = { WARRIOR = true, PALADIN = true, SHAMAN = true }
    local RELIC_CLASSES = { [7] = "PALADIN", [8] = "DRUID", [9] = "SHAMAN" }
    local WEAPON_MASTERS = {
        Alliance = {
            { id = 11867, name = "Woo Ping",          city = "Stormwind City", skills = { [6]=true, [7]=true, [8]=true, [10]=true, [15]=true, [18]=true } },
            { id = 11865, name = "Buliwyf Stonehand", city = "Ironforge",      skills = { [0]=true, [1]=true, [3]=true, [4]=true, [5]=true, [13]=true } },
            { id = 13084, name = "Bixi Wobblebonk",   city = "Ironforge",      skills = { [15]=true, [16]=true, [18]=true } },
            { id = 11866, name = "Ilyenia Moonfire",  city = "Darnassus",      skills = { [2]=true, [10]=true, [13]=true, [15]=true, [16]=true } },
        },
        Horde = {
            { id = 11868, name = "Sayoc",             city = "Orgrimmar",      skills = { [0]=true, [1]=true, [2]=true, [13]=true, [15]=true, [16]=true } },
            { id = 2704,  name = "Hanashi",           city = "Orgrimmar",      skills = { [2]=true, [7]=true, [8]=true, [10]=true, [16]=true } },
            { id = 11869, name = "Ansekhwa",          city = "Thunder Bluff",  skills = { [3]=true, [4]=true, [5]=true, [10]=true } },
            { id = 11870, name = "Archibald",         city = "Undercity",      skills = { [6]=true, [7]=true, [8]=true, [15]=true, [18]=true } },
        },
    }

    local function currentLevel()
        local lvl = UnitLevel and UnitLevel("player") or 1
        if levelHint and levelHint > lvl then return levelHint end
        return lvl
    end

    local function currentClass()
        return playerClass or (UnitClass and select(2, UnitClass("player")))
    end

    local function currentFaction()
        return playerFaction or (UnitFactionGroup and UnitFactionGroup("player"))
    end

    -- Snapshot of known weapon/armor skills + dual wield.
    -- Returns (knownSub, anyWeaponKnown, dwKnown, knownArmor, anyArmorKnown, stamp).
    local function readSkills()
        local knownSub, anyKnown, parts = {}, false, {}
        local knownArmor, anyArmor = {}, false
        if isSpellKnownFn then
            for sub, info in pairs(WEAPON_SPELL) do
                if call(isSpellKnownFn, info[1]) == true then
                    knownSub[sub] = true
                    anyKnown = true
                    parts[#parts + 1] = "w" .. sub
                end
            end
            for sub, info in pairs(ARMOR_SPELL) do
                if call(isSpellKnownFn, info[1]) == true then
                    knownArmor[sub] = true
                    anyArmor = true
                    parts[#parts + 1] = "a" .. sub
                end
            end
        end
        if GetNumSkillLines and GetSkillLineInfo then
            local skillLines = {}
            local n = call(GetNumSkillLines) or 0
            for i = 1, n do
                local sname, isHeader, _, rank = call(GetSkillLineInfo, i)
                if sname and not isHeader and rank and rank > 0 then
                    skillLines[sname] = true
                end
            end
            for sub, info in pairs(WEAPON_SPELL) do
                if not knownSub[sub] then
                    local loc = (subClassInfoFn and call(subClassInfoFn, 2, sub))
                        or (spellNameFn and call(spellNameFn, info[1])) or info[2]
                    if skillLines[loc] or skillLines[info[2]] then
                        knownSub[sub] = true
                        anyKnown = true
                        parts[#parts + 1] = "w" .. sub
                    end
                end
            end
            for sub, info in pairs(ARMOR_SPELL) do
                if not knownArmor[sub] then
                    local loc = (subClassInfoFn and call(subClassInfoFn, 4, sub))
                        or (spellNameFn and call(spellNameFn, info[1])) or info[2]
                    if skillLines[loc] or skillLines[info[2]] then
                        knownArmor[sub] = true
                        anyArmor = true
                        parts[#parts + 1] = "a" .. sub
                    end
                end
            end
        end
        if GetInventoryItemID and itemInfoInstant then
            for _, slot in ipairs(ARMOR_SLOTS) do
                local eqID = call(GetInventoryItemID, "player", slot)
                if eqID then
                    local _, _, _, _, _, cid, scid = call(itemInfoInstant, eqID)
                    if cid == 4 and scid and ARMOR_SPELL[scid] and not knownArmor[scid] then
                        knownArmor[scid] = true
                        anyArmor = true
                        parts[#parts + 1] = "a" .. scid
                    end
                end
            end
        end
        local dwKnown = false
        if isSpellKnownFn and call(isSpellKnownFn, DUAL_WIELD_SPELL) == true then
            dwKnown = true
            parts[#parts + 1] = "dw"
        elseif GetInventoryItemID then
            local offID = call(GetInventoryItemID, "player", 17)
            if offID and itemInfoInstant and select(6, call(itemInfoInstant, offID)) == 2 then
                dwKnown = true
                parts[#parts + 1] = "dw"
            end
        end
        table.sort(parts)
        return knownSub, anyKnown, dwKnown, knownArmor, anyArmor, table.concat(parts, ",")
    end

    local function getSkills()
        if not skillCache then
            local ks, ak, dw, ka, aa, st = readSkills()
            skillCache = { ks, ak, dw, ka, aa, st }
        end
        return skillCache[1], skillCache[2], skillCache[3], skillCache[4], skillCache[5], skillCache[6]
    end

    local function skillNameFor(tableMap, classID, subClassID, itemSubType)
        local info = tableMap[subClassID]
        local fromSpell = info and spellNameFn and call(spellNameFn, info[1])
        if type(fromSpell) == "string" and fromSpell ~= "" then return fromSpell end
        local fromApi = subClassInfoFn and call(subClassInfoFn, classID, subClassID)
        if type(fromApi) == "string" and fromApi ~= "" then return fromApi end
        if type(itemSubType) == "string" and itemSubType ~= "" then return itemSubType end
        return info and info[2] or "?"
    end

    -- Checks whether the player can equip itemID now (or after training a weapon/armor skill or Dual Wield).
    -- Returns: usable (boolean), trainSubClass (number|"classTrainer"|nil), trainSkill (string|nil).
    local function checkItemUsability(itemID)
        if not itemInfoInstant then return true end
        local _, _, _, instSlot, _, classID, subClassID = call(itemInfoInstant, itemID)
        if not classID then return true end
        local _, _, _, _, reqLevel, _, itemSubType, _, infoSlot = call(itemInfo, itemID)
        local equipSlot = infoSlot or instSlot
        local lvl = currentLevel()
        if type(reqLevel) == "number" and reqLevel > lvl then return false end
        local cls = currentClass()
        if not cls then return true end
        if classID == 4 then
            if equipSlot == "INVTYPE_CLOAK" or subClassID == 0 or subClassID == 1 then return true end
            if subClassID == 2 then return cls ~= "MAGE" and cls ~= "PRIEST" and cls ~= "WARLOCK" end
            if subClassID == 3 then
                if cls == "WARRIOR" or cls == "PALADIN" then return true end
                if cls ~= "HUNTER" and cls ~= "SHAMAN" then return false end
                if lvl < 40 then return false end
                local _, _, _, knownArmor, anyArmor = getSkills()
                if anyArmor and not knownArmor[3] then
                    return true, "classTrainer", skillNameFor(ARMOR_SPELL, 4, 3, itemSubType)
                end
                return true
            end
            if subClassID == 4 then
                if (cls ~= "WARRIOR" and cls ~= "PALADIN") or lvl < 40 then return false end
                local _, _, _, knownArmor, anyArmor = getSkills()
                if anyArmor and not knownArmor[4] then
                    return true, "classTrainer", skillNameFor(ARMOR_SPELL, 4, 4, itemSubType)
                end
                return true
            end
            if subClassID == 6 then return SHIELD_CLASSES[cls] == true end
            if RELIC_CLASSES[subClassID] then return cls == RELIC_CLASSES[subClassID] end
            return true
        end
        if classID == 2 then
            local allowed = CLASS_WEAPONS[cls]
            local minLvl = allowed and allowed[subClassID]
            if not minLvl or lvl < minLvl then return false end
            if equipSlot == "INVTYPE_WEAPONOFFHAND" then
                local dwLvl = DUAL_WIELD_LEVEL[cls]
                if not dwLvl or lvl < dwLvl then return false end
            end
            local knownSub, anyKnown, dwKnown = getSkills()
            if anyKnown and WEAPON_SPELL[subClassID] and not knownSub[subClassID] then
                -- Shamans get 2H Axes/Maces from a talent rather than a Weapon Master.
                if cls == "SHAMAN" and (subClassID == 1 or subClassID == 5) then return false end
                return true, subClassID, skillNameFor(WEAPON_SPELL, 2, subClassID, itemSubType)
            end
            if equipSlot == "INVTYPE_WEAPONOFFHAND" and anyKnown and not dwKnown then
                local dwName = (spellNameFn and call(spellNameFn, DUAL_WIELD_SPELL)) or "Dual Wield"
                return true, "classTrainer", dwName
            end
        end
        return true
    end

    -- Nearest Weapon Master(s) or class trainer for an untrained upgrade: text, nearestNpcID.
    function C.trainInfo(u)
        if not (u and u.needsTrain) then return nil end
        if u.trainSubClass == "classTrainer" then
            return L.QT_TRAIN_CLASS, nil
        end
        local list = WEAPON_MASTERS[currentFaction() or ""]
        if not list then return nil end
        local pos = playerPos()
        local matches = {}
        for idx, m in ipairs(list) do
            if m.skills[u.trainSubClass] then
                local dist = idx * 1e9
                local spawns = field(QDB.Npc, m.id, "spawns")
                if pos and pos.cont and type(spawns) == "table" then
                    for area, coords in pairs(spawns) do
                        local mapID = zone.areaToMap and zone.areaToMap[area]
                        local c = type(coords) == "table" and coords[1]
                        if mapID and type(c) == "table" and c[1] and c[1] >= 0 then
                            local cont, wx, wy = toWorld(mapID, c[1], c[2])
                            if cont == pos.cont and wx then
                                local d = math.sqrt((wx - pos.wx) ^ 2 + (wy - pos.wy) ^ 2)
                                if d < dist then dist = d end
                            end
                        end
                    end
                end
                local name = field(QDB.Npc, m.id, "name") or m.name
                local z = field(QDB.Npc, m.id, "zoneID")
                local city = (z and areaName(z)) or m.city
                matches[#matches + 1] = { id = m.id, label = name .. " (" .. city .. ")", dist = dist }
            end
        end
        if #matches == 0 then return nil end
        table.sort(matches, function(a, b) return a.dist < b.dist end)
        local labels = {}
        for i = 1, math.min(2, #matches) do labels[i] = matches[i].label end
        return table.concat(labels, ", "), matches[1].id
    end

    function C.checkSkillChange()
        skillCache = nil
        local _, anyKnown, _, _, anyArmor, stamp = getSkills()
        if not anyKnown and not anyArmor then return false end
        if lastSkillStamp == nil then
            lastSkillStamp = stamp
            return false
        end
        if stamp ~= lastSkillStamp then
            lastSkillStamp = stamp
            return true
        end
        return false
    end

    local function linkOf(itemID)
        local link = itemInfo and select(2, call(itemInfo, itemID))
        if link then return link end
        if not waiting[itemID] then
            waiting[itemID] = true
            if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
        end
        return nil
    end

    -- { pct = Pawn's best upgrade (0.15 = 15%), empty = fills an empty slot, gq = GearQuest marks it } or nil.
    function C.upgrade(itemID)
        local u = cache[itemID]
        if u ~= nil then return u or nil end
        local link = linkOf(itemID)
        if not link then return nil end -- asked again once the item has loaded
        local equippable = (C_Item and C_Item.IsEquippableItem) or IsEquippableItem
        if equippable and not call(equippable, itemID) then
            cache[itemID] = false
            return nil
        end
        local usable, trainSubClass, trainSkill = checkItemUsability(itemID)
        if not usable then
            cache[itemID] = false
            return nil
        end
        local pct, empty, scale, existing
        if PawnGetItemData and PawnIsItemAnUpgrade then
            local item = call(PawnGetItemData, link)
            if item then
                local info = call(PawnIsItemAnUpgrade, item)
                for _, e in ipairs(type(info) == "table" and info or C.none) do
                    local p = e.PercentUpgrade
                    if p then
                        if PawnBigUpgradeThreshold and p >= PawnBigUpgradeThreshold then
                            empty, scale = true, scale or e.LocalizedScaleName
                        elseif not pct or p > pct then
                            pct, scale, existing = p, e.LocalizedScaleName, e.ExistingItemLink
                        end
                    end
                end
            end
        end
        -- GearQuest's list: its top picks per slot from the hunt list, kept only while they beat what is worn.
        local gq = _G.GearQuest
        local ind = type(gq) == "table" and gq.Indicator
        local gqKnown = ind and ind.IsUpgradeItem and type(ind.upgradeItems) == "table" and next(ind.upgradeItems) ~= nil
        local gqUp = gqKnown and call(ind.IsUpgradeItem, ind, itemID) == true or false
        local needsTrain = trainSubClass ~= nil
        u = (pct or empty or gqUp) and { pct = pct, empty = empty, gq = gqUp, gqKnown = gqKnown and true or false,
            scale = scale, existing = existing, link = link,
            needsTrain = needsTrain, trainSubClass = trainSubClass, trainSkill = trainSkill } or false
        cache[itemID] = u
        return u or nil
    end

    function C.upgradeBig(u)
        return u ~= nil and (u.empty or (u.pct ~= nil and u.pct >= BIG)) or false
    end

    -- A number to compare upgrades by.
    function C.upgradeScore(u)
        if not u then return 0 end
        if u.empty then return 10 end
        return u.pct or 0.01
    end

    -- "+23%" with Pawn's green arrow in front (plain: without it), and GearQuest's badge when it recommends it.
    local ARROW_UP = "|TInterface\\AddOns\\Pawn\\Textures\\UpgradeArrow:0|t"
    local GQ_BADGE = " |cffffd100GQ|r"
    function C.upgradeText(u, plain)
        if not u then return nil end
        local a = (not plain and PawnGetItemData) and ARROW_UP or ""
        local text
        if u.empty then
            text = a .. L.QT_UP_EMPTY
        elseif u.pct then
            text = a .. ("+%d%%"):format(math.floor(u.pct * 100 + 0.5))
        else
            text = plain and L.QT_UP_GQ or (L.QT_UP_GQ .. GQ_BADGE)
            if u.needsTrain then text = text .. " (" .. L.QT_UP_TRAIN .. ")" end
            return text
        end
        if u.needsTrain then text = text .. " (" .. L.QT_UP_TRAIN .. ")" end
        if u.gq and not plain then text = text .. GQ_BADGE end
        return text
    end

    -- Gear or level changed: every comparison is stale.
    function C.forgetUpgrades(newLevel)
        if type(newLevel) == "number" then levelHint = newLevel else levelHint = nil end
        skillCache = nil
        wipe(cache)
        if C.forgetChains then C.forgetChains() end
    end

    -- An item the client was asked for has arrived: true if it was one of ours.
    function C.itemArrived(itemID)
        if itemID and waiting[itemID] then
            waiting[itemID] = nil
            return true
        end
        return false
    end

    -- Reward items: { itemID, name, tex, count, quality, choice }. From the quest log when the quest is in it,
    -- else from QuestieDB (equipment that names the quest as its source).
    local dbRewards = {}
    function C.rewards(questID)
        local out = {}
        if onQuest(questID) and GetNumQuestLogRewards then
            local function read(n, info, choice)
                for i = 1, n or 0 do
                    local name, tex, count, quality, _, itemID = call(info, i, questID)
                    if itemID then
                        out[#out + 1] = { itemID = itemID, name = name, tex = tex, count = count, quality = quality,
                            choice = choice, index = i, questID = questID }
                    end
                end
            end
            read(call(GetNumQuestLogRewards, questID), GetQuestLogRewardInfo, false)
            read(call(GetNumQuestLogChoices, questID), GetQuestLogChoiceInfo, true)
            return out
        end
        local ids = zone.rewardsOf and zone.rewardsOf[questID]
        if not ids then return out end
        local list = dbRewards[questID]
        if not list then
            list = {}
            for _, id in ipairs(ids) do list[#list + 1] = { itemID = id } end
            dbRewards[questID] = list
        end
        for _, r in ipairs(list) do
            if not r.name then
                local n = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(r.itemID))
                    or (itemInfo and itemInfo(r.itemID)) or field(QDB.Item, r.itemID, "name")
                if n then r.name = n end
            end
            r.tex = r.tex or (getIcon and getIcon(r.itemID))
            r.quality = r.quality or (itemInfo and select(3, call(itemInfo, r.itemID)))
            out[#out + 1] = r
        end
        return out
    end

    -- The best upgrade among a quest's rewards: upgrade, reward.
    function C.bestUpgrade(questID)
        local best, bestR
        for _, r in ipairs(C.rewards(questID)) do
            local u = C.upgrade(r.itemID)
            if u then
                local s, bs = C.upgradeScore(u), C.upgradeScore(best)
                if s > bs or (s == bs and best and best.needsTrain and not u.needsTrain) then
                    best, bestR = u, r
                end
            end
        end
        return best, bestR
    end

    -- Chains, from QuestieDB: nextQuestInChain plus the quests that need this one done (built with the index).
    local chainCache = {}
    local fits = C.ownSide

    -- The step before one: the first prerequisite that is for this character (not the other faction's variant).
    local function prevOf(id)
        local pre = field(QDB.Quest, id, "preQuestSingle")
        local group = field(QDB.Quest, id, "preQuestGroup")
        for _, list in ipairs({ type(pre) == "table" and pre or {}, type(group) == "table" and group or {} }) do
            for _, p in ipairs(list) do
                if type(p) == "number" and fits(p) then return p end
            end
        end
    end

    local function nextOf(id)
        local out, seen = {}, {}
        local n = field(QDB.Quest, id, "nextQuestInChain")
        if type(n) == "number" and n > 0 and fits(n) then
            out[1] = n
            seen[n] = true
        end
        for _, q in ipairs(zone.unlocks and zone.unlocks[id] or {}) do
            if not seen[q] and fits(q) then
                seen[q] = true
                out[#out + 1] = q
            end
        end
        return out
    end
    C.nextOf = nextOf

    -- { before, after, next = quests it opens, last, best = best upgrade further on, bestQuest, breadcrumbTo }.
    function C.chain(id)
        if not zone.unlocks and indexState == nil then buildIndex() end
        local c = chainCache[id]
        if c then return c end
        c = { before = 0, after = 0, next = nextOf(id) }
        local seen = { [id] = true }
        local cur = id
        for _ = 1, 25 do
            local p = prevOf(cur)
            if not p or seen[p] then break end
            seen[p] = true
            c.before = c.before + 1
            cur = p
        end
        cur = id
        local following = c.next
        for _ = 1, 25 do
            local n = following[1]
            if not n or seen[n] then break end
            seen[n] = true
            c.after = c.after + 1
            cur = n
            local u = C.bestUpgrade(n)
            if u and C.upgradeScore(u) > C.upgradeScore(c.best) then c.best, c.bestQuest = u, n end
            following = nextOf(n)
        end
        if c.after > 0 then c.last = cur end
        local b = field(QDB.Quest, id, "breadcrumbForQuestId")
        if type(b) == "number" and b > 0 then c.breadcrumbTo = b end
        -- Kept only once the index (and its reverse links) is complete.
        if zone.unlocks then chainCache[id] = c end
        return c
    end

    function C.forgetChains()
        wipe(chainCache)
        if C.forgetNewAtLevel then C.forgetNewAtLevel() end
    end

    -- The whole chain around a quest, for the details window: { { id, depth, current } } from its first step down,
    -- every branch of what follows (a quest opening several steps them in, one level each), or nil for a lone quest.
    function C.chainTree(id)
        local c = C.chain(id)
        if c.before == 0 and #c.next == 0 then return nil end
        local list, back, seen = {}, {}, { [id] = true }
        local cur = id
        for _ = 1, 25 do
            local p = prevOf(cur)
            if not p or seen[p] then break end
            seen[p] = true
            table.insert(back, 1, p)
            cur = p
        end
        for _, q in ipairs(back) do list[#list + 1] = { id = q, depth = 0 } end
        list[#list + 1] = { id = id, depth = 0, current = true }
        local function walk(q, depth)
            local following = nextOf(q)
            local step = #following > 1 and 1 or 0
            for _, n in ipairs(following) do
                if #list >= 60 then return end
                if not seen[n] then
                    seen[n] = true
                    list[#list + 1] = { id = n, depth = depth + step, group = step > 0 and q or nil,
                        alt = step > 0 and #following or nil }
                    walk(n, depth + step)
                end
            end
        end
        walk(id, 0)
        return list
    end

    -- The few chains worth setting apart (attunements, gear chains). The Dungeon Journal says which they are when it
    -- is installed (below); without it, by the English names of their first and last quests:
    -- { label, names = { [lowercased quest name] = true } }. Any other chain stays among the rest.
    C.ICON_ONYXIA = "Interface/Icons/INV_Misc_Head_Dragon_01"
    C.ICON_TIER05 = "Interface/Icons/INV_Chest_Plate03"
    C.ICON_SLEEPING_BAG = "Interface/Icons/INV_Misc_Bag_10"
    local function nameSet(...)
        local set = {}
        for _, n in ipairs({ ... }) do set[n:lower()] = true end
        return set
    end
    local FEATURED_CHAINS = {
        -- Onyxia's Lair attunement: Alliance (Dragonkin Menace ... Drakefire Amulet), Horde (Warlord's Command ... Blood of
        -- the Black Dragon Champion).
        { label = "Onyxia attunement", icon = C.ICON_ONYXIA, tip = L.QT_CHAIN_ONYXIA, names = nameSet("Dragonkin Menace", "Drakefire Amulet", "Warlord's Command",
            "Blood of the Black Dragon Champion") },
        -- Tier 0.5 (the dungeon set upgrade): one chain for every class, from An Earnest Proposition to its last quest.
        { label = "Tier 0.5 set", icon = C.ICON_TIER05, tip = L.QT_CHAIN_T05, names = nameSet("An Earnest Proposition", "Saving the Best for Last",
            "Back to the Beginning") },
        -- The Cozy Sleeping Bag (Forever): from the note found in the Barrens or Westfall to This Must Be The Place.
        { label = "Sleeping Bag", icon = C.ICON_SLEEPING_BAG, tip = L.QT_CHAIN_SLEEPING_BAG, names = nameSet("Stepping Stones",
            "This Must Be The Place") },
    }

    -- A featured chain: { key, label, icon } - the tracker marks the quest with the icon. nil for any other quest.
    local chainGroupCache = {}

    -- The Dungeon Journal knows both: its "Onyxia Attunement" and "Tier 0.5" pages list the last quests, and
    -- QUEST_PREREQ_CHAINS the steps leading to each. questID -> { key = page, label = the page's name }.
    local featuredIndex
    local function featuredOf(id)
        local fdj = journal()
        if not fdj then return nil end
        if not featuredIndex then
            local index = {}
            local chains = type(fdj.QUEST_PREREQ_CHAINS) == "table" and fdj.QUEST_PREREQ_CHAINS or {}
            for _, page in ipairs({ fdj.ONYXIA_PAGE or false, fdj.TIER05_PAGE or false, fdj.SLEEPING_BAG_PAGE or false }) do
                local d = page and fdj.DB and fdj.DB[page]
                if type(d) == "table" and type(d.quests) == "table" then
                    local label = fdj.LocalizeDungeonName and fdj.LocalizeDungeonName(page) or page
                    local icon, tip = C.ICON_TIER05, L.QT_CHAIN_T05
                    if page == fdj.ONYXIA_PAGE then
                        icon, tip = C.ICON_ONYXIA, L.QT_CHAIN_ONYXIA
                    elseif page == fdj.SLEEPING_BAG_PAGE then
                        icon, tip = C.ICON_SLEEPING_BAG, L.QT_CHAIN_SLEEPING_BAG
                    end
                    local function entryFor(step, total)
                        return { key = page, label = label, icon = icon, tip = tip, step = step, total = total }
                    end
                    for _, q in ipairs(d.quests) do
                        if type(q) == "table" and q.id then
                            -- Steps in order; the alternatives of one step (same name in a row) count once.
                            local steps = type(chains[q.id]) == "table" and chains[q.id] or {}
                            local number, lastName, ids = 0, nil, {}
                            for _, st in ipairs(steps) do
                                if type(st) == "table" and st.id then
                                    if st.name ~= lastName then number, lastName = number + 1, st.name end
                                    ids[#ids + 1] = { st.id, number }
                                end
                            end
                            local total = number
                            local endStep = total
                            local present = false
                            for _, pair in ipairs(ids) do
                                if pair[1] == q.id then present = true end
                            end
                            if not present then total = total + 1; endStep = total end
                            for _, pair in ipairs(ids) do
                                if not index[pair[1]] then index[pair[1]] = entryFor(pair[2], total) end
                            end
                            if not index[q.id] then index[q.id] = entryFor(endStep, total) end
                        end
                    end
                end
            end
            -- (kept only once the journal's data was there)
            if next(index) then featuredIndex = index else return nil end
        end
        return featuredIndex[id]
    end

    function C.chainGroup(id)
        local f = featuredOf(id)
        if f then return f end
        if not zone.unlocks and indexState == nil then buildIndex() end
        local cached = chainGroupCache[id]
        if cached ~= nil then return cached or nil end
        local seen, root, cur = { [id] = true }, id, id
        for _ = 1, 40 do
            local p = prevOf(cur)
            if not p or seen[p] then break end
            seen[p] = true
            root, cur = p, p
        end
        local total, last, walked = 1, root, { [root] = true }
        for _ = 1, 60 do
            local n = nextOf(last)[1]
            if not n or walked[n] then break end
            walked[n] = true
            total, last = total + 1, n
        end
        local result = false
        local first, finish = field(QDB.Quest, root, "name"), field(QDB.Quest, last, "name")
        for _, f in ipairs(FEATURED_CHAINS) do
            if (first and f.names[first:lower()]) or (finish and f.names[finish:lower()]) then
                result = { key = root, label = f.label, icon = f.icon, tip = f.tip, total = total }
                break
            end
        end
        -- Kept only once the index (and its reverse links) is complete.
        if zone.unlocks then chainGroupCache[id] = result end
        return result or nil
    end

    -- The upgrade that matters most for a quest - its own reward, or a bigger one later in its chain:
    -- upgrade, reward, quest it comes from.
    function C.bestFor(id)
        local own, r = C.bestUpgrade(id)
        local c = C.chain(id)
        if c.best and C.upgradeScore(c.best) > C.upgradeScore(own) and (C.upgradeBig(c.best) or not own) then
            local _, br = C.bestUpgrade(c.bestQuest)
            return c.best, br, c.bestQuest
        end
        if own then return own, r, id end
        return nil
    end

    -- The tag beside a quest's title, most important first: text, color.
    function C.tag(id, noChain)
        local own = C.bestUpgrade(id)
        local c = C.chain(id)
        -- Bright green when GearQuest agrees (or is not there to ask); paler when only Pawn calls it an upgrade;
        -- amber when the weapon skill still needs training.
        local function upColor(u)
            if u.needsTrain then return C.shop end
            if u.gq or not u.gqKnown then return C.done end
            return { 0.72, 0.84, 0.5 }
        end
        if C.upgradeBig(own) then return L.QT_TAG_UP:format(C.upgradeText(own)), upColor(own) end
        if C.upgradeBig(c.best) then
            return L.QT_TAG_CHAIN_UP:format(C.upgradeText(c.best)), c.best.needsTrain and C.shop or C.purple
        end
        if own then return C.upgradeText(own), own.needsTrain and C.shop or { 0.55, 0.75, 0.55 } end
        if not noChain and c.before + c.after > 0 then
            return L.QT_TAG_CHAIN:format(c.before + 1, c.before + c.after + 1), { 0.6, 0.55, 0.8 }
        end
        if c.breadcrumbTo then return L.QT_TAG_CRUMB, C.dim end
        return nil
    end

    -- The details window's "why do it" lines: { text, color }.
    function C.worth(id, noChain)
        local out = {}
        local own, r = C.bestUpgrade(id)
        if own then
            local src = (own.pct or own.empty) and "Pawn" or (own.gq and "GearQuest" or "Pawn")
            out[#out + 1] = { L.QT_WORTH_REWARD:format(r.name or itemName(r.itemID), C.upgradeText(own), src),
                own.needsTrain and C.shop or (C.upgradeBig(own) and C.done or C.text) }
            if own.needsTrain then
                local where = C.trainInfo(own)
                if where then
                    out[#out + 1] = { L.QT_TRAIN_NEED:format(own.trainSkill or "?", where), C.warn }
                end
            end
            if own.gq then
                out[#out + 1] = { L.QT_GQ_YES, C.accent }
            elseif own.gqKnown then
                out[#out + 1] = { L.QT_GQ_NO, C.dim }
            end
        end
        local c = C.chain(id)
        if not noChain and c.before + c.after > 0 then
            local text = L.QT_WORTH_STEP:format(c.before + 1, c.before + c.after + 1)
            if c.last then text = text .. " " .. L.QT_WORTH_LEADS:format(field(QDB.Quest, c.last, "name") or ("#" .. c.last)) end
            out[#out + 1] = { text, C.purple }
        end
        if c.best and c.bestQuest then
            local _, br = C.bestUpgrade(c.bestQuest)
            out[#out + 1] = { L.QT_WORTH_LATER:format(br and (br.name or itemName(br.itemID)) or "?",
                C.upgradeText(c.best), field(QDB.Quest, c.bestQuest, "name") or ("#" .. c.bestQuest)),
                c.best.needsTrain and C.shop or (C.upgradeBig(c.best) and C.done or C.text) }
            if c.best.needsTrain then
                local where = C.trainInfo(c.best)
                if where then
                    out[#out + 1] = { L.QT_TRAIN_NEED:format(c.best.trainSkill or "?", where), C.warn }
                end
            end
        end
        if not noChain and #c.next > 1 then
            local n = {}
            for i = 1, math.min(4, #c.next) do n[i] = field(QDB.Quest, c.next[i], "name") or ("#" .. c.next[i]) end
            out[#out + 1] = { L.QT_WORTH_OPENS:format(table.concat(n, ", ")), C.info }
        end
        if c.breadcrumbTo then
            out[#out + 1] = { L.QT_WORTH_CRUMB:format(field(QDB.Quest, c.breadcrumbTo, "name") or ("#" .. c.breadcrumbTo)), C.dim }
        end
        return out
    end
    end)()
end

---------------------------------------------------------------------------
-- "Go there": the nearest place the quest needs the player now - an objective (its mobs, objects, the mobs and
-- chests its items come from, the explore spot), the turn-in once complete, or the quest giver before taking it.
---------------------------------------------------------------------------

-- The upgrade item: the item's own tooltip (stats, armor, everything the game shows) in a second tooltip beside
-- the quest's, with the upgrade below it - how big (Pawn, with its arrow), what it replaces, whether GearQuest
-- recommends getting it, and which quest of the chain gives it.
do
    local tip

    -- The upgrade lines, added to any tooltip.
    function C.addUpgradeLines(t, u, r, fromQuest)
        if not u then return end
        t:AddLine(" ")
        local scale = u.scale and ("  |cff8f949e(Pawn: " .. u.scale .. ")|r") or ""
        local head = u.needsTrain and L.QT_CARD_HEAD_TRAIN or L.QT_CARD_HEAD
        local hc = u.needsTrain and C.shop or C.done
        t:AddLine(head .. "  " .. (C.upgradeText(u) or "") .. scale, hc[1], hc[2], hc[3])
        if u.needsTrain then
            local where = C.trainInfo(u)
            if where then
                t:AddLine(L.QT_TRAIN_NEED:format(u.trainSkill or "?", where), C.warn[1], C.warn[2], C.warn[3], true)
            end
        end
        if u.gq then
            t:AddLine(L.QT_GQ_YES, C.accent[1], C.accent[2], C.accent[3], true)
        elseif u.gqKnown then
            t:AddLine(L.QT_GQ_NO, C.dim[1], C.dim[2], C.dim[3], true)
        end
        if fromQuest then
            t:AddLine(L.QT_CARD_FROM:format(field(QDB.Quest, fromQuest, "name") or ("#" .. fromQuest)),
                C.purple[1], C.purple[2], C.purple[3], true)
        end
        if r and r.choice then t:AddLine(L.QT_CARD_CHOICE, C.dim[1], C.dim[2], C.dim[3], true) end
    end

    local function placeCard(owner, preferred)
        if not (owner and owner:GetLeft() and owner:GetRight()) then return end
        local tipW = tip:GetWidth() or 0
        local tipH = tip:GetHeight() or 0
        local os = owner:GetEffectiveScale()
        local ts = tip:GetEffectiveScale()
        local us = UIParent:GetEffectiveScale()
        local uiW = (UIParent:GetWidth() or 0) * us
        local uiH = (UIParent:GetHeight() or 0) * us
        local ol = owner:GetLeft() * os
        local oright = owner:GetRight() * os
        local otop = (owner:GetTop() or 0) * os
        local obot = (owner:GetBottom() or 0) * os
        local needW = tipW * ts + 6
        local needH = tipH * ts + 6
        local fitsLeft = ol >= needW
        local fitsRight = (uiW - oright) >= needW
        tip:ClearAllPoints()
        -- Under the tooltip first (then above it), lined up with its outer edge: one column beside the tracker,
        -- not a row of three frames.
        local edge = preferred == "right" and "LEFT" or "RIGHT"
        local fitsAcross = (preferred == "right" and (uiW - ol) >= needW) or (preferred ~= "right" and oright >= needW)
        if fitsAcross then
            if obot >= needH then
                tip:SetPoint("TOP" .. edge, owner, "BOTTOM" .. edge, 0, -2)
                return
            elseif (uiH - otop) >= needH then
                tip:SetPoint("BOTTOM" .. edge, owner, "TOP" .. edge, 0, 2)
                return
            end
        end
        if preferred == "right" then
            if fitsRight then
                tip:SetPoint("TOPLEFT", owner, "TOPRIGHT", 4, 0)
                return
            elseif fitsLeft then
                tip:SetPoint("TOPRIGHT", owner, "TOPLEFT", -4, 0)
                return
            end
        else
            if fitsLeft then
                tip:SetPoint("TOPRIGHT", owner, "TOPLEFT", -4, 0)
                return
            elseif fitsRight then
                tip:SetPoint("TOPLEFT", owner, "TOPRIGHT", 4, 0)
                return
            end
        end
        if obot >= needH then
            tip:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -4)
        elseif (uiH - otop) >= needH then
            tip:SetPoint("BOTTOMLEFT", owner, "TOPLEFT", 0, 4)
        elseif ol >= (uiW - oright) then
            tip:SetPoint("TOPRIGHT", owner, "TOPLEFT", -4, 0)
        else
            tip:SetPoint("TOPLEFT", owner, "TOPRIGHT", 4, 0)
        end
    end

    -- side: "left" puts it left of the tooltip it goes with, "right" right of it (flipping if it would clamp onto owner).
    function C.showCard(owner, u, r, fromQuest, side)
        if not (u and r and r.itemID) then return end
        if not tip then
            tip = CreateFrame("GameTooltip", "QTPUpgradeTooltip", UIParent, "GameTooltipTemplate")
            tip:SetFrameStrata("TOOLTIP")
            GameTooltip:HookScript("OnHide", C.hideCard)
        end
        tip:SetOwner(UIParent, "ANCHOR_NONE")
        -- The exact reward from the quest log when there is one (random suffixes), else the item.
        local ok = false
        if r.index and tip.SetQuestLogItem and fromQuest == nil then
            ok = pcall(tip.SetQuestLogItem, tip, r.choice and "choice" or "reward", r.index, r.questID)
            ok = ok and tip:NumLines() > 0
        end
        if not ok then
            if u.link and tip.SetHyperlink then tip:SetHyperlink(u.link) else tip:SetItemByID(r.itemID) end
        end
        C.addUpgradeLines(tip, u, r, fromQuest)
        tip:ClearAllPoints()
        if side == "right" then
            tip:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -2)
        else
            tip:SetPoint("TOPRIGHT", owner, "BOTTOMRIGHT", 0, -2)
        end
        tip:Show()
        placeCard(owner, side)
    end

    function C.hideCard()
        if tip then tip:Hide() end
    end
end

-- Hides the tooltip and the upgrade card beside it.
function C.hideTips()
    GameTooltip:Hide()
    C.hideCard()
end

do
    local MAX_POINTS = 600
    local cache = {} -- "questID:mode" -> groups

    -- A spawn list as points, with world positions worked out once.
    local function addSpawnList(pts, spawns)
        if type(spawns) ~= "table" then return end
        for area, coords in pairs(spawns) do
            local d = zone.dungeons[canon(area)]
            for _, c in ipairs(type(coords) == "table" and coords or C.none) do
                if #pts >= MAX_POINTS then return end
                if type(c) == "table" and c[1] then
                    local p
                    if c[1] >= 0 and c[2] then
                        p = { area = area, x = c[1], y = c[2] }
                    elseif c[1] < 0 and d and type(d[4]) == "table" and d[4][1] then
                        -- Inside a dungeon: its entrance.
                        local en = d[4][1]
                        if en[1] and en[2] and en[3] then p = { area = en[1], x = en[2], y = en[3] } end
                    end
                    if p then
                        if c[1] < 0 then p.entrance = true end -- (stands for a place inside the dungeon)
                        p.map = zone.areaToMap[p.area] or zone.areaToMap[canon(p.area)]
                        if p.map then p.cont, p.wx, p.wy = toWorld(p.map, p.x, p.y) end
                        pts[#pts + 1] = p
                        if c[1] < 0 then break end
                    end
                end
            end
        end
    end

    -- Patrol routes ({ [area] = { { {x, y}, ... }, ... } } in percent) as { map, pts = { {x, y} (0..1) } }.
    local function addPaths(paths, routes)
        if type(routes) ~= "table" then return end
        for area, list in pairs(routes) do
            local m = zone.areaToMap[area] or zone.areaToMap[canon(area)]
            if m and type(list) == "table" then
                for _, route in ipairs(list) do
                    if type(route) == "table" then
                        local pts = {}
                        for _, c in ipairs(route) do
                            if type(c) == "table" and c[1] and c[2] and c[1] >= 0 then
                                pts[#pts + 1] = { c[1] / 100, c[2] / 100 }
                            end
                        end
                        if #pts >= 2 then paths[#paths + 1] = { map = m, pts = pts } end
                    end
                end
            end
        end
    end

    -- Where a quest is done, in groups: { key = the objective's name (to skip it once finished), label, pts,
    -- paths (where its NPCs walk) }.
    local function groups(questID, mode)
        local ck = questID .. ":" .. mode
        local list = cache[ck]
        if list then return list end
        list = {}
        -- match: the objective as the party protocol names it ("m:npcID", "o:objectID", "i:itemID").
        local function group(key, label, match)
            local g = { key = key, label = label or key, pts = {}, npcs = {}, paths = {}, match = match }
            list[#list + 1] = g
            return g
        end
        -- notMob: a vendor or quest giver, not a mob the objective is done on.
        local function entity(g, ent, id, notMob)
            if not id then return end
            addSpawnList(g.pts, field(ent, id, "spawns"))
            addPaths(g.paths, field(ent, id, "waypoints"))
            if ent == QDB.Npc and not notMob then g.npcs[id] = true end
        end
        if mode == "giver" or mode == "turnin" then
            local by = field(QDB.Quest, questID, mode == "giver" and "startedBy" or "finishedBy")
            if type(by) == "table" then
                for _, id in ipairs(by[1] or {}) do entity(group(nil, field(QDB.Npc, id, "name")), QDB.Npc, id) end
                for _, id in ipairs(by[2] or {}) do entity(group(nil, field(QDB.Object, id, "name")), QDB.Object, id) end
            end
        else
            local o = field(QDB.Quest, questID, "objectives")
            if type(o) == "table" then
                for _, e in ipairs(o[1] or {}) do
                    local n = field(QDB.Npc, e[1], "name")
                    entity(group(n, nil, "m:" .. tostring(e[1])), QDB.Npc, e[1])
                end
                for _, e in ipairs(o[2] or {}) do
                    local n = field(QDB.Object, e[1], "name")
                    entity(group(n, nil, "o:" .. tostring(e[1])), QDB.Object, e[1])
                end
                for _, e in ipairs(o[3] or {}) do
                    local item = field(QDB.Item, e[1], "name")
                    local g = group(item, nil, "i:" .. tostring(e[1]))
                    local npcs = field(QDB.Item, e[1], "npcDrops") or {}
                    for i = 1, math.min(#npcs, 15) do entity(g, QDB.Npc, npcs[i]) end
                    local objects = field(QDB.Item, e[1], "objectDrops") or {}
                    for i = 1, math.min(#objects, 10) do entity(g, QDB.Object, objects[i]) end
                    -- Bought, not dropped: the vendors.
                    if #g.pts == 0 then
                        local vendors = field(QDB.Item, e[1], "vendors") or {}
                        local n = 0
                        for i = 1, math.min(#vendors, 60) do
                            if n < 10 and C.friendlyNpc(vendors[i]) then
                                n = n + 1
                                entity(g, QDB.Npc, vendors[i], true)
                            end
                        end
                    end
                end
                for _, e in ipairs(o[5] or {}) do
                    local g = group(type(e[3]) == "string" and e[3] or field(QDB.Npc, e[2], "name"), nil,
                        "m:" .. tostring(e[2]))
                    for _, npc in ipairs(e[1] or {}) do entity(g, QDB.Npc, npc) end
                    entity(g, QDB.Npc, e[2])
                end
            end
            local trigger = field(QDB.Quest, questID, "triggerEnd")
            if type(trigger) == "table" then addSpawnList(group(trigger[1]).pts, trigger[2]) end
            for _, e in ipairs(field(QDB.Quest, questID, "extraObjectives") or {}) do
                addSpawnList(group(nil, type(e[3]) == "string" and e[3] or nil).pts, e[1])
            end
            -- Objectives the database has no place for: the places of PlacesData.lua (C.PLACES first), matched to
            -- the log's objectives by index. A place to use an item is routed only while the player has it.
            local places = C.PLACES[questID] or (ns.PlacesData and ns.PlacesData[questID])
            if places then
                local objs = C_QuestLog.GetQuestObjectives(questID)
                if not (objs and objs[1]) then
                    -- (not in the log, or its text not loaded yet: asked again next time)
                    return list
                end
                for oi, pl in pairs(places) do
                    local o = objs[oi]
                    local text = o and o.text and o.text:gsub("^%d+/%d+%s*", ""):gsub(":?%s*%d+/%d+$", "")
                    if text and text ~= "" then
                        local low = C.lower(text)
                        local covered = false
                        for _, g in ipairs(list) do
                            if #g.pts > 0 and g.key and low:find(C.lower(g.key), 1, true) then
                                covered = true
                                break
                            end
                        end
                        if not covered then
                            local g = group(text)
                            g.manual, g.item = true, pl[3]
                            for sx, sy in pl[2]:gmatch("([%d%.]+),([%d%.]+)") do
                                local p = { map = pl[1], x = tonumber(sx), y = tonumber(sy) }
                                p.cont, p.wx, p.wy = toWorld(p.map, p.x, p.y)
                                g.pts[#g.pts + 1] = p
                            end
                        end
                    end
                end
            end
        end
        cache[ck] = list
        return list
    end

    C.questGroups = groups

    -- The nearest point still to be done: point, label, distance in yards (nil when it cannot be told).
    -- (runs for every quest on every tracker pass over up to MAX_POINTS points a group: squared distances, the
    -- square root once at the end, and each point's zone worked out once)
    local function nearest(questID, mode, pos)
        local best, bestLabel, bestD, bestRank, bestG
        local cont, px, py, pmap, pwx, pwy
        if pos then
            cont, pmap, px, py, pwx, pwy = pos.cont, pos.map, pos.x, pos.y, pos.wx, pos.wy
        end
        local hereArea = here.area
        for _, g in ipairs(groups(questID, mode)) do
            if not (mode == "objective" and g.key and objectiveDone(questID, g.key)) then
                for _, p in ipairs(g.pts) do
                    local d, rank
                    if cont and p.cont == cont then
                        local dx, dy = p.wx - pwx, p.wy - pwy
                        d, rank = dx * dx + dy * dy, 0
                    elseif pos and p.map == pmap then
                        local dx, dy = p.x - px, p.y - py
                        d, rank = (dx * dx + dy * dy) * 1600, 1
                    else
                        if bestRank and bestRank < 2 then
                            rank = 3 -- (never better than a point with a distance)
                        else
                            local ca = p.canon
                            if ca == nil then
                                ca = canon(p.area) or false
                                p.canon = ca
                            end
                            rank = (ca or nil) == hereArea and 2 or 3
                        end
                    end
                    if not bestRank or rank < bestRank or (rank == bestRank and d and (not bestD or d < bestD)) then
                        best, bestLabel, bestD, bestRank, bestG = p, g.label, d, rank, g
                    end
                end
            end
        end
        return best, bestLabel, bestD and math.sqrt(bestD), bestG
    end

    -- A waypoint to the nearest spawn of one mob.
    function C.goNpc(npc, title) return C.goEntity(QDB.Npc, npc, title) end

    -- The same for an NPC or an object (ent = QDB.Npc or QDB.Object): the nearest spawn.
    function C.goEntity(ent, npc, title)
        local pts = {}
        addSpawnList(pts, field(ent, npc, "spawns"))
        local pos = playerPos()
        local best, bestD
        for _, p in ipairs(pts) do
            local d
            if pos and pos.cont and p.cont == pos.cont then
                d = math.sqrt((p.wx - pos.wx) ^ 2 + (p.wy - pos.wy) ^ 2)
            else
                d = canon(p.area) == here.area and 1e6 or 1e9
            end
            if not bestD or d < bestD then best, bestD = p, d end
        end
        if not best then
            ns.say(L.QT_GO_NONE)
            return
        end
        local name = field(ent, npc, "name") or "?"
        pointTo(best.area, best.x, best.y, name .. (title and (" - " .. title) or ""))
        ns.say(L.QT_GO_SET:format(name, areaName(canon(best.area)), best.x, best.y))
    end

    -- How far the player is from the next thing to do for a quest (yards), or nil when unknown.
    function C.questDistance(questID, mode, pos)
        local _, _, d = nearest(questID, mode, pos)
        return d
    end

    -- The nearest spot still to do for a quest in the log (the turn-in once it is complete): { area, x, y, map }.
    function C.nextStep(questID)
        local pos = playerPos()
        local complete = C_QuestLog.IsComplete(questID)
        local p = nearest(questID, complete and "turnin" or "objective", pos)
        if not p and not complete then p = nearest(questID, "turnin", pos) end
        return p
    end

    -- Where a quest in the log is still to be done (the turn-in once it is complete): { { label, pts, paths } },
    -- complete.
    function C.questAreas(questID)
        local complete = C_QuestLog.IsComplete(questID)
        local out = {}
        for _, g in ipairs(groups(questID, complete and "turnin" or "objective")) do
            if complete or not (g.key and objectiveDone(questID, g.key)) then
                out[#out + 1] = { label = g.label, pts = g.pts, paths = g.paths }
            end
        end
        return out, complete
    end

    -- mode: "objective", "turnin" or "giver". Says where it points to.
    function goThere(questID, mode, title)
        if mode == "objective" then
            local game = C.blizzPoint(questID)
            if game then
                C.waypoint(game.map, game.x, game.y, title)
                ns.say(L.QT_GO_POINT:format(title or "?"))
                return
            end
        end
        local p, label = nearest(questID, mode, playerPos())
        if not p then
            ns.say(L.QT_GO_NONE)
            return
        end
        label = label or title or ""
        pointTo(p.area, p.x, p.y, label .. (title and title ~= label and (" - " .. title) or ""))
        ns.say(L.QT_GO_SET:format(label, areaName(canon(p.area)), p.x, p.y))
    end

    -----------------------------------------------------------------------
    -- "Turn in first": finished quests whose turn-in is worth the trip now rather than more questing - it is on
    -- the way, nothing is left to do here, it levels the player up, or it opens the next quests of a chain.
    -----------------------------------------------------------------------
    local HUB_YARDS = 120     -- turn-ins this close together are one stop
    local NEAR_STOP = 250     -- a stop this close is always worth it
    local LEVEL_TRIP = 1500   -- how far a level-up is worth walking
    local CHAIN_TRIP = 1000   -- how far follow-up quests are worth walking
    local MANY_TRIP = 700     -- how far a stop with MANY_QUESTS is worth walking
    local MANY_QUESTS = 3

    local function rewardXP(id)
        if not GetQuestLogRewardXP then return 0 end
        local ok, xp = pcall(GetQuestLogRewardXP, id)
        return ok and type(xp) == "number" and xp or 0
    end

    local function yardsApart(a, b)
        if a.cont and a.cont == b.cont then return math.sqrt((a.wx - b.wx) ^ 2 + (a.wy - b.wy) ^ 2) end
        if a.map and a.map == b.map then return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) * 40 end
        return nil
    end

    -- Quests that become available once the stop's quests are turned in (at the new level): ids to do now,
    -- ids too hard yet (to take along for later).
    local function followUps(stop, level)
        local hidden = questieHidden()
        local marked = {}
        for _, r in ipairs(stop.quests) do
            if not turnedIn[r.id] then
                turnedIn[r.id] = true
                marked[#marked + 1] = r.id
            end
        end
        local out, later, seen = {}, {}, {}
        local ok, err = pcall(function()
            for _, r in ipairs(stop.quests) do
                for _, n in ipairs(C.nextOf(r.id)) do
                    if not seen[n] then
                        seen[n] = true
                        if canTake(n, level, hidden) then
                            if tooHard(field(QDB.Quest, n, "questLevel"), level) then
                                later[#later + 1] = n
                            else
                                out[#out + 1] = n
                            end
                        end
                    end
                end
            end
        end)
        for _, id in ipairs(marked) do turnedIn[id] = nil end
        if not ok then geterrorhandler()(err) end
        return out, later
    end

    -- Quests of this area that open at the next level (counted once per area and level).
    local newCache = {}
    function C.forgetNewAtLevel()
        wipe(newCache)
    end
    local function newAtLevel(level)
        local list = index and here.area and index[here.area]
        if not list then return 0 end
        local key = here.area .. ":" .. level
        if newCache[key] then return newCache[key] end
        local hidden, n = questieHidden(), 0
        for _, id in ipairs(list) do
            local req = field(QDB.Quest, id, "requiredLevel")
            if req == level and canTake(id, level, hidden)
                and not tooHard(field(QDB.Quest, id, "questLevel"), level) then
                n = n + 1
            end
        end
        newCache[key] = n
        return n
    end

    -- all: every quest of the log (with .complete), mine: the quests here (with .dist to their next objective).
    -- Returns nil, or { key, point, name, dist, quests = { { id, title } }, xp, reasons = { text }, next = { ids } }.
    function C.turnInAdvice(all, mine, pos)
        if here.inInstance or not pos then return nil end
        local level = UnitLevel("player")
        -- Finished quests with a turn-in point the distance to is known.
        local ready = {}
        for _, e in ipairs(all) do
            if e.complete then
                local p, label, d, g = nearest(e.id, "turnin", pos)
                if p and d and here.area and canon(p.area) == here.area then
                    ready[#ready + 1] = { id = e.id, title = e.info.title or ("#" .. e.id), p = p, label = label, d = d,
                        npc = g and next(g.npcs) }
                end
            end
        end
        if #ready == 0 then return nil end
        table.sort(ready, function(a, b) return a.d < b.d end)
        -- Stops: the nearest turn-in left, with every other one close to it.
        local stops, taken = {}, {}
        for i, r in ipairs(ready) do
            if not taken[i] then
                local stop = { point = r.p, name = r.label, dist = r.d, npc = r.npc, quests = {} }
                for j = i, #ready do
                    local o = ready[j]
                    local apart = not taken[j] and yardsApart(r.p, o.p)
                    if apart and apart <= HUB_YARDS then
                        taken[j] = true
                        stop.quests[#stop.quests + 1] = { id = o.id, title = o.title }
                    end
                end
                stops[#stops + 1] = stop
            end
        end
        -- The open work here: the nearest objective still to do (quests too hard yet do not count).
        local openD, open = nil, 0
        for _, e in ipairs(mine) do
            if not e.complete and not e.later then
                open = open + 1
                if e.dist and (not openD or e.dist < openD) then openD = e.dist end
            end
        end
        local maxLevel = GetMaxPlayerLevel and GetMaxPlayerLevel() or 60
        local xpLeft = (UnitXPMax("player") or 0) - (UnitXP("player") or 0)
        local best, bestScore
        for _, stop in ipairs(stops) do
            local xp = 0
            for _, q in ipairs(stop.quests) do xp = xp + rewardXP(q.id) end
            stop.xp = xp
            local levelUp = level < maxLevel and xp > 0 and xpLeft > 0 and xp >= xpLeft
            stop.next, stop.later = followUps(stop, levelUp and level + 1 or level)
            local reasons, d, n = {}, stop.dist, #stop.quests
            if d <= NEAR_STOP or (openD and d < openD) then
                reasons[#reasons + 1] = L.QT_TURNIN_WAY
            elseif open == 0 then
                reasons[#reasons + 1] = L.QT_TURNIN_NOTHING
            end
            if levelUp and (#reasons > 0 or d <= LEVEL_TRIP) then
                local new = newAtLevel(level + 1)
                reasons[#reasons + 1] = new > 0 and L.QT_TURNIN_LEVEL_NEW:format(level + 1, new)
                    or L.QT_TURNIN_LEVEL:format(level + 1)
            end
            if #stop.next > 0 and (#reasons > 0 or d <= CHAIN_TRIP) then
                reasons[#reasons + 1] = L.QT_TURNIN_CHAIN:format(#stop.next)
            end
            if n >= MANY_QUESTS and (#reasons > 0 or d <= MANY_TRIP) then
                reasons[#reasons + 1] = L.QT_TURNIN_MANY:format(n)
            end
            if #reasons > 0 then
                stop.reasons = reasons
                -- Worth more the more it brings, less the farther it is.
                local score = (n + #stop.next * 2 + (levelUp and 4 or 0) + #reasons) / (1 + d / 300)
                if not bestScore or score > bestScore then best, bestScore = stop, score end
            end
        end
        if not best then return nil end
        local ids = {}
        for _, q in ipairs(best.quests) do ids[#ids + 1] = q.id end
        table.sort(ids)
        best.key = table.concat(ids, ",")
        return best
    end
end

---------------------------------------------------------------------------
-- Timed quests: active countdowns from C_QuestLog.GetQuestTimers() and total
-- duration from C_QuestLog.GetTimeAllowed(), painted in place every second.
---------------------------------------------------------------------------
do
    local timerEnd = {}     -- questID -> GetTime() when its timer expires
    local timerTotal = {}   -- questID -> total allowed seconds (or nil)
    local timerLines = {}   -- { line, questID, total, height } placed by last render
    local tickArmed = false
    local expireQueued = {} -- questID -> true once 0s refresh was queued
    local red = { 1, 0.3, 0.3 }

    local function formatClock(sec)
        sec = math.max(0, math.floor(sec))
        if SecondsToClock then return SecondsToClock(sec) end
        local h = math.floor(sec / 3600)
        local m = math.floor((sec % 3600) / 60)
        local s = sec % 60
        if h > 0 then return ("%d:%02d:%02d"):format(h, m, s) end
        return ("%02d:%02d"):format(m, s)
    end

    function C.timerText(left)
        local prefix = (TIME_REMAINING and TIME_REMAINING ~= "") and TIME_REMAINING or L.QT_TIME_LEFT
        return prefix .. " " .. formatClock(left)
    end

    function C.timerColor(left, total)
        if total and total > 0 then
            local pct = left / total
            if pct <= 0.15 or left <= 20 then return red end
            if pct <= 0.33 or left <= 60 then return C.warn end
            return C.info
        end
        if left <= 20 then return red end
        if left <= 60 then return C.warn end
        return C.info
    end

    function C.hasTimer(questID)
        return questID ~= nil and timerEnd[questID] ~= nil
    end

    function C.timeLeft(questID)
        local ends = questID and timerEnd[questID]
        if not ends then return nil end
        return math.max(0, ends - GetTime()), timerTotal[questID]
    end

    function C.clearTimerLines()
        wipe(timerLines)
    end

    function C.refreshTimers()
        wipe(timerEnd)
        wipe(timerTotal)
        wipe(timerLines)
        local timers = C_QuestLog and C_QuestLog.GetQuestTimers and C_QuestLog.GetQuestTimers()
        if type(timers) ~= "table" then
            wipe(expireQueued)
            return
        end
        local now = GetTime()
        local active = {}
        for _, t in ipairs(timers) do
            local id = type(t) == "table" and t.questID
            local rem = type(t) == "table" and t.questTimer
            if id and type(rem) == "number" and rem > 0 then
                local failed = C_QuestLog.IsFailed and C_QuestLog.IsFailed(id)
                if not failed then
                    active[id] = true
                    timerEnd[id] = now + rem
                    if C_QuestLog.GetTimeAllowed then
                        local ok, total = pcall(C_QuestLog.GetTimeAllowed, id)
                        if ok and type(total) == "number" and total > 0 then
                            timerTotal[id] = total
                        end
                    end
                end
            end
        end
        for id in pairs(expireQueued) do
            if not active[id] then expireQueued[id] = nil end
        end
    end

    local function paintLine(entry, now)
        local l = entry.line
        local ends = timerEnd[entry.questID]
        if not ends then return false end
        local left = math.max(0, ends - now)
        local text = C.timerText(left)
        if l.text:GetText() ~= text then
            l.text:SetText(text)
            if math.ceil(l.text:GetStringHeight()) ~= entry.height then return false end
        end
        local col = C.timerColor(left, entry.total)
        l.text:SetTextColor(col[1], col[2], col[3])
        l.mark:SetVertexColor(col[1], col[2], col[3])
        if entry.total and entry.total > 0 and l.barBg:IsShown() then
            local f = math.max(0, math.min(1, left / entry.total))
            if f > 0 then
                l.bar:SetWidth(math.max(1, l.barBg:GetWidth() * f))
                l.bar:SetColorTexture(col[1], col[2], col[3], 0.9)
                l.bar:Show()
            else
                l.bar:Hide()
            end
        end
        if left <= 0 and not expireQueued[entry.questID] then
            expireQueued[entry.questID] = true
            C_Timer.After(0.5, function() queueRender() end)
        end
        return true
    end

    local function onTick()
        tickArmed = false
        if #timerLines == 0 or not (frame and frame:IsShown()) then return end
        local now = GetTime()
        for _, entry in ipairs(timerLines) do
            if not paintLine(entry, now) then
                queueRender()
                break
            end
        end
        C.armTimerTick()
    end

    function C.armTimerTick()
        if tickArmed or #timerLines == 0 or not (frame and frame:IsShown()) then return end
        local now = GetTime()
        local wait = 1
        for _, entry in ipairs(timerLines) do
            local ends = timerEnd[entry.questID]
            if ends then
                local left = ends - now
                if left > 0 then
                    local frac = left - math.floor(left)
                    if frac < wait then wait = frac end
                end
            end
        end
        tickArmed = true
        C_Timer.After(wait + 0.02, onTick)
    end

    function C.addTimerLine(y, x, questID, title, addLineFn)
        local ends = timerEnd[questID]
        if not ends then return y end
        local left = math.max(0, ends - GetTime())
        local total = timerTotal[questID]
        local col = C.timerColor(left, total)
        local pct = (total and total > 0) and math.max(0, math.min(1, left / total)) or nil
        local sl
        y, sl = addLineFn(y, x, C.timerText(left), FONT_TEXT, col, {
            icon = C.dot, iconSize = 5, iconColor = col, bar = pct, barColor = col,
        })
        sl.kind, sl.questID, sl.title = "quest", questID, title
        timerLines[#timerLines + 1] = {
            line = sl, questID = questID, total = total, height = math.ceil(sl.text:GetStringHeight()),
        }
        return y
    end
end

---------------------------------------------------------------------------
-- Quest details: our own window (Blizzard's map and quest frames taint when opened from addon code on Forever).
-- What the quest is about, its objectives, why it is worth doing (rewards, upgrades, chain), and buttons to go.
-- Built from quest log reads for quests in the log, from QuestieDB for the others. Works in combat.
---------------------------------------------------------------------------

local showDetails
function C.setupDetails()
    local DW, DH = 500, 560
    local SIDE_W = 270 -- the quest chain panel, to the right of the window's main column
    local win, sf, child, scrollBar
    local texts, rows, marks, callouts, cards = {}, {}, {}, {}, {}
    local usedT, usedR, usedM, usedCal, usedCard = 0, 0, 0, 0, 0
    local current

    local function metrics()
        local hi = (C.backdrop and C.backdrop.headerInset) or 1
        local pad = math.max(9, (C.backdrop and C.backdrop.pad or 4) + 5)
        local cw = DW - 2 * pad - 8
        return hi, pad, cw
    end

    local function proseColor()
        return {
            C.text[1] * 0.88 + C.dim[1] * 0.12,
            C.text[2] * 0.88 + C.dim[2] * 0.12,
            C.text[3] * 0.88 + C.dim[3] * 0.12,
        }
    end

    local function readingColor()
        return {
            math.min(1, C.text[1] * 0.94 + 0.04),
            math.min(1, C.text[2] * 0.93 + 0.03),
            math.min(1, C.text[3] * 0.90 + 0.02),
        }
    end

    local function hairlineBorder()
        local b = C.border
        if not b or (b[4] or 0) < 0.12 or (b[1] + b[2] + b[3]) < 0.25 then
            return { C.accent[1] * 0.4 + 0.55, C.accent[2] * 0.4 + 0.55, C.accent[3] * 0.4 + 0.55, 0.22 }
        end
        return { b[1], b[2], b[3], math.max(0.32, b[4] or 0.45) }
    end

    local function surfaceBg(tint, ratio, alpha)
        local r = C.band[1] * 0.65 + C.bg[1] * 0.35
        local g = C.band[2] * 0.65 + C.bg[2] * 0.35
        local b = C.band[3] * 0.65 + C.bg[3] * 0.35
        if tint and ratio and ratio > 0 then
            r = r * (1 - ratio) + tint[1] * ratio
            g = g * (1 - ratio) + tint[2] * ratio
            b = b * (1 - ratio) + tint[3] * ratio
        end
        return { r, g, b, alpha or 0.72 }
    end

    local function sunkenBg()
        return { C.bg[1] * 0.65, C.bg[2] * 0.65, C.bg[3] * 0.65, 0.78 }
    end

    local function cardBorder(tint, alpha)
        if tint then return { tint[1], tint[2], tint[3], alpha or 0.42 } end
        local hb = hairlineBorder()
        local rl = C.rule or hb
        return {
            hb[1] * 0.62 + rl[1] * 0.38,
            hb[2] * 0.62 + rl[2] * 0.38,
            hb[3] * 0.62 + rl[3] * 0.38,
            math.max(0.22, math.min(0.46, (hb[4] or 0.32) * 0.75)),
        }
    end

    local function contrastOn(col)
        if (0.299 * col[1] + 0.587 * col[2] + 0.114 * col[3]) > 0.62 then
            return 0.08, 0.08, 0.08
        end
        return 1, 0.98, 0.94
    end

    local function titleColor(level)
        local r, g, b = difficultyRGB(level)
        if r < 0.58 and math.abs(r - g) < 0.05 and math.abs(g - b) < 0.05 then
            return 0.72, 0.72, 0.72
        end
        return r, g, b
    end

    local function text(y, x, s, font, color, spacing)
        usedT = usedT + 1
        local fs = texts[usedT]
        if not fs then
            fs = child:CreateFontString(nil, "OVERLAY")
            fs:SetJustifyH("LEFT")
            fs:SetJustifyV("TOP")
            texts[usedT] = fs
        end
        local _, _, cw = metrics()
        fs:SetFontObject(font or C.dfont.body)
        if fs.SetSpacing then fs:SetSpacing(spacing or 0) end
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", x, -y)
        fs:SetWidth(math.max(40, cw - x - 2))
        fs:SetText(s)
        local c = color or C.text
        fs:SetTextColor(c[1], c[2], c[3])
        fs:Show()
        return y + math.ceil(fs:GetStringHeight()) + 4
    end

    local function cardText(y, s, opts)
        opts = opts or C.none
        local _, _, cw = metrics()
        usedCard = usedCard + 1
        local box = cards[usedCard]
        if not box then
            box = CreateFrame("Frame", nil, child, BackdropTemplateMixin and "BackdropTemplate" or nil)
            box.bg = box:CreateTexture(nil, "BACKGROUND")
            box.bg:SetAllPoints()
            box.bar = box:CreateTexture(nil, "BORDER")
            box.bar:SetPoint("TOPLEFT", 1, -1)
            box.bar:SetPoint("BOTTOMLEFT", 1, 1)
            box.bar:SetWidth(2)
            box.ico = box:CreateTexture(nil, "ARTWORK")
            box.fs = box:CreateFontString(nil, "OVERLAY")
            box.fs:SetJustifyH("LEFT")
            box.fs:SetJustifyV("TOP")
            box.fs:SetWordWrap(true)
            cards[usedCard] = box
        end
        local padX = opts.padX or 10
        local padY = opts.padY or 7
        local hasIcon = opts.icon ~= nil
        local iconGap = hasIcon and 20 or 0
        local leftPad = (opts.bar and (padX + 2) or padX) + iconGap
        local font = opts.font or C.dfont.body
        local shown, place = s or "", nil
        if opts.questID and not opts.done then shown, place = C.placeLink(opts.questID, shown) end
        local clickable = place ~= nil or (opts.go and opts.questID ~= nil)
        box.fs:SetFontObject(font)
        if box.fs.SetSpacing then box.fs:SetSpacing(opts.spacing or 2) end
        box.fs:ClearAllPoints()
        box.fs:SetPoint("TOPLEFT", box, "TOPLEFT", leftPad, -padY)
        box.fs:SetWidth(math.max(40, cw - leftPad - padX - (clickable and 20 or 0)))
        box.fs:SetText(shown)
        local c = opts.color or C.text
        box.fs:SetTextColor(c[1], c[2], c[3])
        box.place = place
        box.goQuest = opts.go and opts.questID or nil
        if not box.placeInit then
            box.placeInit = true
            box:SetScript("OnMouseUp", function(self, button)
                local pl = self.place
                if button ~= "LeftButton" then return end
                if pl then
                    C.waypoint(pl.map, pl.x, pl.y, pl.name)
                elseif self.goQuest then
                    goThere(self.goQuest, win.mode, win.title:GetText())
                end
            end)
            box:SetScript("OnEnter", function(self)
                if not (self.place or self.goQuest) then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if self.place then
                    GameTooltip:SetText(L.QT_CLICK_PLACE:format(self.place.name), 0.3, 0.72, 1)
                else
                    GameTooltip:SetText(win.mode == "giver" and L.QT_CLICK_GO_GIVER or L.QT_CLICK_GO, 0.4, 1, 0.4)
                end
                GameTooltip:Show()
            end)
            box:SetScript("OnLeave", function() GameTooltip:Hide() end)
        end
        box:EnableMouse(clickable)
        if clickable and not box.goIcon then
            box.goIcon = box:CreateTexture(nil, "ARTWORK")
            box.goIcon:SetSize(12, 12)
            box.goIcon:SetPoint("RIGHT", box, "RIGHT", -8, 0)
            box.goIcon:SetTexture(C.arrow)
            box.hl = box:CreateTexture(nil, "HIGHLIGHT")
            box.hl:SetAllPoints()
        end
        if box.goIcon then
            box.goIcon:SetShown(clickable)
            box.goIcon:SetVertexColor(C.accent[1], C.accent[2], C.accent[3], 0.95)
            box.hl:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.16)
            box.hl:SetShown(clickable)
        end

        local th = math.max(hasIcon and (opts.iconSize or 12) or 12, math.ceil(box.fs:GetStringHeight() or 12))
        local h = th + padY * 2
        box:ClearAllPoints()
        box:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
        box:SetSize(cw, h)

        local bg = opts.bg or surfaceBg(nil, 0, 0.72)
        local br = opts.border or cardBorder(nil)
        if box.SetBackdrop then
            box.bg:Hide()
            box:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
            box:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 0.72)
            box:SetBackdropBorderColor(br[1], br[2], br[3], br[4] or 0.30)
        else
            box.bg:Show()
            box.bg:SetColorTexture(bg[1], bg[2], bg[3], bg[4] or 0.72)
        end
        if opts.bar then
            box.bar:SetWidth(opts.barW or 2)
            box.bar:SetColorTexture(opts.bar[1], opts.bar[2], opts.bar[3], opts.barA or 0.85)
            box.bar:Show()
        else
            box.bar:Hide()
        end
        if hasIcon then
            local sz = opts.iconSize or 12
            local fo = _G[font]
            local fh = fo and select(2, fo:GetFont()) or 14
            local cy = padY + math.floor(fh * 0.54 + 0.5)
            box.ico:SetTexture(opts.icon)
            box.ico:SetSize(sz, sz)
            box.ico:ClearAllPoints()
            box.ico:SetPoint("CENTER", box, "TOPLEFT", (opts.bar and 16 or 14), -cy)
            local ic = opts.iconColor or { 1, 1, 1 }
            box.ico:SetVertexColor(ic[1], ic[2], ic[3])
            box.ico:Show()
        else
            box.ico:Hide()
        end
        box:Show()
        return y + h + (opts.gap or 5)
    end

    local function mark(y, tex, color, size, font)
        usedM = usedM + 1
        local t = marks[usedM]
        if not t then
            t = child:CreateTexture(nil, "ARTWORK")
            marks[usedM] = t
        end
        size = size or 12
        local fo = _G[font or C.dfont.body]
        local fh = fo and select(2, fo:GetFont()) or 14
        local cy = math.floor(fh * 0.54 + 0.5)
        t:SetTexture(tex)
        t:SetSize(size, size)
        t:ClearAllPoints()
        t:SetPoint("CENTER", child, "TOPLEFT", C.markW / 2 - 2, -(y + cy))
        local c = color or { 1, 1, 1 }
        t:SetVertexColor(c[1], c[2], c[3])
        t:Show()
    end

    local function callout(y, s, color)
        usedCal = usedCal + 1
        local box = callouts[usedCal]
        local _, _, cw = metrics()
        if not box then
            box = CreateFrame("Frame", nil, child)
            box.bg = box:CreateTexture(nil, "BACKGROUND")
            box.bg:SetAllPoints()
            box.bar = box:CreateTexture(nil, "BORDER")
            box.bar:SetPoint("TOPLEFT", 0, 0)
            box.bar:SetPoint("BOTTOMLEFT", 0, 0)
            box.bar:SetWidth(2)
            box.fs = box:CreateFontString(nil, "OVERLAY")
            box.fs:SetJustifyH("LEFT")
            box.fs:SetJustifyV("TOP")
            box.fs:SetPoint("TOPLEFT", 11, -7)
            callouts[usedCal] = box
        end
        box.fs:SetFontObject(C.dfont.body)
        if box.fs.SetSpacing then box.fs:SetSpacing(3) end
        box.fs:SetWidth(math.max(40, cw - 20))
        box.fs:SetText(s)
        local c = color or C.info
        box.fs:SetTextColor(c[1], c[2], c[3])
        local cb = surfaceBg(c, 0.22, 0.76)
        box.bg:SetColorTexture(cb[1], cb[2], cb[3], cb[4])
        box.bar:SetColorTexture(c[1], c[2], c[3], 0.90)
        local h = math.ceil(box.fs:GetStringHeight()) + 14
        box:ClearAllPoints()
        box:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
        box:SetSize(cw, h)
        box:Show()
        return y + h + 6
    end

    local function section(y, label)
        if y > 4 then y = y + 14 end
        local _, _, cw = metrics()
        local ny = text(y, 0, label:upper(), C.dfont.small, C.accent)
        usedM = usedM + 1
        local t = marks[usedM]
        if not t then
            t = child:CreateTexture(nil, "ARTWORK")
            marks[usedM] = t
        end
        t:SetTexture(C.dot)
        t:SetVertexColor(C.rule[1], C.rule[2], C.rule[3], C.rule[4])
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -(ny - 1))
        t:SetSize(cw, 1)
        t:Show()
        return ny + 8
    end

    local function rowEnter(self)
        if not self.itemID then return end
        C.hideCard()
        GameTooltip:SetOwner(self, C.tipSideFor(self, win) == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
        GameTooltip:SetItemByID(self.itemID)
        GameTooltip:Show()
        local u = C.upgrade(self.itemID)
        if u then
            C.addUpgradeLines(GameTooltip, u, self.reward, nil)
            if u.needsTrain then
                local _, npc = C.trainInfo(u)
                if npc then GameTooltip:AddLine(L.QT_CLICK_TRAIN, 0.4, 1, 0.4) end
            end
            GameTooltip:Show()
        end
        local r = self.reward
        local wwt = _G.WhoWonThatAPI
        if settings().wwtIntegration ~= false and r and r.wwtVal and r.wwtVal > 0
            and type(wwt) == "table" and type(wwt.FormatMoney) == "function" then
            local srcLabel = r.wwtSrc == "disenchant" and L.QT_WWT_VAL_DE
                or (r.wwtSrc == "vendor" and L.QT_WWT_VAL_VENDOR or L.QT_WWT_VAL_AH)
            local fmt = r.wwtBestChoice and L.QT_WWT_VALUE_BEST or L.QT_WWT_VALUE
            GameTooltip:AddLine(fmt:format(srcLabel, wwt.FormatMoney(r.wwtVal)), 0.88, 0.74, 0.45)
            GameTooltip:Show()
        end
    end

    local function reward(y, r)
        usedR = usedR + 1
        local b = rows[usedR]
        local _, _, cw = metrics()
        if not b then
            b = CreateFrame("Button", nil, child, BackdropTemplateMixin and "BackdropTemplate" or nil)
            b.iconBrd = b:CreateTexture(nil, "BORDER")
            b.iconBrd:SetSize(34, 34)
            b.iconBrd:SetPoint("LEFT", 5, 0)
            b.icon = b:CreateTexture(nil, "ARTWORK")
            b.icon:SetSize(32, 32)
            b.icon:SetPoint("CENTER", b.iconBrd, "CENTER")
            b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            b.name = b:CreateFontString(nil, "OVERLAY", C.dfont.body)
            b.name:SetPoint("LEFT", b.iconBrd, "RIGHT", 9, 0)
            b.name:SetJustifyH("LEFT")
            b.name:SetWordWrap(false)
            b.tag = b:CreateFontString(nil, "OVERLAY", C.dfont.small)
            b.tag:SetPoint("RIGHT", -8, 0)
            b.tag:SetJustifyH("RIGHT")
            b.hl = b:CreateTexture(nil, "HIGHLIGHT")
            b.hl:SetAllPoints()
            b:RegisterForClicks("LeftButtonUp")
            b:SetScript("OnEnter", rowEnter)
            b:SetScript("OnLeave", C.hideTips)
            b:SetScript("OnClick", function(self)
                if not self.itemID then return end
                if IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then
                    local link = itemInfo and select(2, itemInfo(self.itemID))
                    if link then ChatEdit_InsertLink(link) end
                    return
                end
                local u = C.upgrade(self.itemID)
                if u and u.needsTrain then
                    local _, npc = C.trainInfo(u)
                    if npc then C.goNpc(npc, u.trainSkill) end
                end
            end)
            rows[usedR] = b
        end
        local ib = C.itemBorder or C.border
        b.iconBrd:SetColorTexture(ib[1], ib[2], ib[3], ib[4] or 0.9)
        b.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
        b.itemID, b.reward = r.itemID, r
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
        b:SetSize(cw, 42)
        b.icon:SetTexture(r.tex or (getIcon and getIcon(r.itemID)) or 134400)
        local q = r.quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[r.quality]
        local name = (r.name or itemName(r.itemID)) .. ((r.count or 1) > 1 and (" x" .. r.count) or "")
        b.name:SetFontObject(C.dfont.body)
        b.name:SetText(name)
        if q then b.name:SetTextColor(q.r, q.g, q.b) else b.name:SetTextColor(C.text[1], C.text[2], C.text[3]) end
        local u = C.upgrade(r.itemID)
        local tagText = u and C.upgradeText(u) or ""
        local tc = (u and u.needsTrain) and C.shop or (C.upgradeBig(u) and C.done or C.dim)
        local featured = C.upgradeBig(u)
        if tagText == "" and settings().wwtIntegration ~= false and r.wwtVal and r.wwtVal > 0 then
            local wwt = _G.WhoWonThatAPI
            if type(wwt) == "table" and type(wwt.FormatMoney) == "function" then
                local suffix = r.wwtSrc == "disenchant" and (" " .. L.QT_WWT_VAL_DE) or ""
                tagText = (r.wwtBestChoice and "|cffffd100* |r" or "") .. wwt.FormatMoney(r.wwtVal) .. suffix
                tc = r.wwtBestChoice and C.shop or C.dim
                if r.wwtBestChoice then featured = true end
            end
        end
        b.featured = featured and tc or nil
        if b.SetBackdrop then
            b:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
            if b.featured then
                local rbg = surfaceBg(b.featured, 0.18, 0.76)
                local rbr = cardBorder(b.featured, 0.50)
                b:SetBackdropColor(rbg[1], rbg[2], rbg[3], rbg[4])
                b:SetBackdropBorderColor(rbr[1], rbr[2], rbr[3], rbr[4])
            else
                local rbg = surfaceBg(nil, 0, 0.68)
                local rbr = cardBorder(nil)
                b:SetBackdropColor(rbg[1], rbg[2], rbg[3], rbg[4])
                b:SetBackdropBorderColor(rbr[1], rbr[2], rbr[3], rbr[4])
            end
        end
        b.tag:SetFontObject(C.dfont.small)
        b.tag:SetText(tagText)
        b.tag:SetTextColor(tc[1], tc[2], tc[3])
        b.name:ClearAllPoints()
        b.name:SetPoint("LEFT", b.iconBrd, "RIGHT", 9, 0)
        b.name:SetPoint("RIGHT", b.tag, "LEFT", -8, 0)
        b:Show()
        return y + 46
    end

    local function updateScrollBar()
        if not (sf and scrollBar) then return end
        local sfH = sf:GetHeight()
        if not sfH or sfH < 10 then
            sfH = DH - (win.hi or 1) - (win.bandH or 62) - 8 - 56
        end
        local childH = math.max(1, child:GetHeight() or 1)
        local maxScroll = math.max(0, childH - sfH)
        local curScroll = math.max(0, math.min(maxScroll, sf:GetVerticalScroll() or 0))
        if win.topFade then
            win.topFade:SetShown(maxScroll > 1 and curScroll > 2)
        end
        if win.botFade then
            win.botFade:SetShown(maxScroll > 1 and curScroll < maxScroll - 2)
        end
        if maxScroll <= 1 then
            scrollBar:Hide()
            return
        end
        scrollBar:Show()
        local trackH = scrollBar:GetHeight()
        if not trackH or trackH < 10 then trackH = sfH end
        local thumbH = math.max(24, math.floor(trackH * (sfH / childH)))
        local offset = math.floor((curScroll / maxScroll) * math.max(0, trackH - thumbH))
        scrollBar.thumbH = thumbH
        scrollBar.thumb:SetHeight(thumbH)
        scrollBar.thumb:ClearAllPoints()
        scrollBar.thumb:SetPoint("TOP", scrollBar, "TOP", 0, -offset)
    end

    local function updateLayout()
        if not win then return end
        local hi, pad, cw = metrics()
        win.band:ClearAllPoints()
        win.band:SetPoint("TOPLEFT", hi, -hi)
        win.band:SetPoint("TOPRIGHT", -hi, -hi)
        win.close:ClearAllPoints()
        win.close:SetPoint("TOPRIGHT", win.band, "TOPRIGHT", -(pad - hi - 2), -10)
        win.title:ClearAllPoints()
        win.title:SetPoint("TOPLEFT", win.band, "TOPLEFT", pad - hi, -12)
        win.share:ClearAllPoints()
        win.share:SetPoint("RIGHT", win.close, "LEFT", -6, 0)
        win.title:SetPoint("RIGHT", win.share, "LEFT", -10, 0)
        win.meta:ClearAllPoints()
        win.meta:SetPoint("TOPLEFT", win.title, "BOTTOMLEFT", 0, -5)
        win.meta:SetPoint("RIGHT", win.band, "RIGHT", -(pad - hi), 0)

        local titleH = math.max(17, math.ceil(win.title:GetStringHeight() or 18))
        local metaH = math.max(13, math.ceil(win.meta:GetStringHeight() or 14))
        local pillH = 0
        if win.statusPill and win.statusPill:IsShown() then
            win.statusPill:ClearAllPoints()
            win.statusPill:SetPoint("TOPLEFT", win.meta, "BOTTOMLEFT", 0, -7)
            pillH = win.statusPill:GetHeight() + 7
            if win.costPill and win.costPill:IsShown() then
                win.costPill:ClearAllPoints()
                win.costPill:SetPoint("LEFT", win.statusPill, "RIGHT", 6, 0)
            end
            if win.worthPill and win.worthPill:IsShown() then
                win.worthPill:ClearAllPoints()
                local after = (win.costPill and win.costPill:IsShown()) and win.costPill or win.statusPill
                win.worthPill:SetPoint("LEFT", after, "RIGHT", 6, 0)
            end
        end
        local bandH = math.max(62, 12 + titleH + 5 + metaH + pillH + 12)
        win.hi, win.bandH = hi, bandH
        win.band:SetHeight(bandH)

        sf:ClearAllPoints()
        sf:SetPoint("TOPLEFT", win, "TOPLEFT", pad, -(hi + bandH + 6))
        sf:SetPoint("BOTTOMRIGHT", win, "BOTTOMLEFT", DW - pad - 8, 52)
        child:SetWidth(cw)

        if win.topFade then
            win.topFade:ClearAllPoints()
            win.topFade:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, 0)
            win.topFade:SetPoint("TOPRIGHT", sf, "TOPRIGHT", 0, 0)
        end
        if win.botFade then
            win.botFade:ClearAllPoints()
            win.botFade:SetPoint("BOTTOMLEFT", sf, "BOTTOMLEFT", 0, 0)
            win.botFade:SetPoint("BOTTOMRIGHT", sf, "BOTTOMRIGHT", 0, 0)
        end
        if win.fadeLayer then
            win.fadeLayer:SetFrameLevel(sf:GetFrameLevel() + 5)
        end

        scrollBar:ClearAllPoints()
        scrollBar:SetPoint("TOPRIGHT", win, "TOPLEFT", DW - (pad - 2), -(hi + bandH + 6))
        scrollBar:SetPoint("BOTTOMRIGHT", win, "BOTTOMLEFT", DW - (pad - 2), 52)

        win.foot:ClearAllPoints()
        win.foot:SetPoint("BOTTOMLEFT", hi, 44)
        win.foot:SetPoint("BOTTOMRIGHT", win, "BOTTOMLEFT", DW - hi, 44)

        local innerW = DW - 2 * pad
        local goW = math.max(106, math.floor(innerW * 0.28))
        local secW = math.max(72, math.floor(innerW * 0.19))
        local abW = math.max(90, math.floor(innerW * 0.23))
        win.go:SetWidth(goW)
        win.go:ClearAllPoints()
        win.go:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", pad, 10)
        win.map:SetWidth(secW)
        win.map:ClearAllPoints()
        win.map:SetPoint("LEFT", win.go, "RIGHT", 8, 0)
        win.link:SetWidth(secW)
        win.link:ClearAllPoints()
        win.link:SetPoint("LEFT", win.map, "RIGHT", 8, 0)
        win.abandon:SetWidth(abW)
        win.abandon:ClearAllPoints()
        win.abandon:SetPoint("BOTTOMRIGHT", win, "BOTTOMLEFT", DW - pad, 10)
        if win.side then
            win.side:ClearAllPoints()
            win.side:SetPoint("TOPLEFT", win, "TOPLEFT", DW, -(hi + bandH + 6))
            win.side:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -pad, 10)
        end
    end

    local function makeDetailButton(parent, label, width, kind)
        local b = CreateFrame("Button", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        b:SetSize(width, 28)
        b:RegisterForClicks("LeftButtonUp")
        if b.SetMotionScriptsWhileDisabled then b:SetMotionScriptsWhileDisabled(true) end
        b.kind = kind or "secondary"
        local fs = b:CreateFontString(nil, "OVERLAY", C.dfont.small)
        fs:SetPoint("LEFT", 6, 0)
        fs:SetPoint("RIGHT", -6, 0)
        fs:SetJustifyH("CENTER")
        fs:SetWordWrap(false)
        b.label = fs
        function b:SetText(txt)
            self.label:SetText(txt or "")
        end
        function b:GetText()
            return self.label:GetText()
        end
        b:SetText(label)
        function b:Paint()
            local enabled = self:IsEnabled()
            local hb = hairlineBorder()
            local bgR, bgG, bgB, bgA
            local brR, brG, brB, brA
            local txR, txG, txB, txA = C.text[1], C.text[2], C.text[3], 1
            if not enabled then
                local dbg = surfaceBg(nil, 0, 0.28)
                bgR, bgG, bgB, bgA = dbg[1], dbg[2], dbg[3], dbg[4]
                brR, brG, brB, brA = hb[1], hb[2], hb[3], hb[4] * 0.45
                txR, txG, txB, txA = C.dim[1], C.dim[2], C.dim[3], 0.48
            elseif self.kind == "primary" then
                bgR, bgG, bgB = C.accent[1], C.accent[2], C.accent[3]
                bgA = self.pressed and 0.36 or (self.hot and 0.28 or 0.18)
                brR, brG, brB = C.accent[1], C.accent[2], C.accent[3]
                brA = self.hot and 0.92 or 0.60
                txR, txG, txB = contrastOn(C.accent)
            elseif self.kind == "danger" then
                bgR, bgG, bgB = 0.85, 0.20, 0.18
                bgA = self.pressed and 0.36 or (self.hot and 0.26 or 0.14)
                brR, brG, brB = 0.90, 0.28, 0.25
                brA = self.hot and 0.90 or 0.50
                if self.hot then txR, txG, txB = 1, 0.80, 0.76 else txR, txG, txB = 0.96, 0.58, 0.54 end
            else
                local sbg = surfaceBg(self.hot and C.accent or nil, self.hot and 0.10 or 0, self.pressed and 0.96 or (self.hot and 0.88 or 0.68))
                bgR, bgG, bgB, bgA = sbg[1], sbg[2], sbg[3], sbg[4]
                if self.hot then
                    brR, brG, brB, brA = C.accent[1], C.accent[2], C.accent[3], 0.72
                    txR, txG, txB = C.title[1], C.title[2], C.title[3]
                else
                    brR, brG, brB, brA = hb[1], hb[2], hb[3], hb[4]
                end
            end
            if self.SetBackdrop then
                self:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
                self:SetBackdropColor(bgR, bgG, bgB, bgA)
                self:SetBackdropBorderColor(brR, brG, brB, brA)
            end
            self.label:SetFontObject(C.dfont.small)
            self.label:SetTextColor(txR, txG, txB, txA)
        end
        b:SetScript("OnEnter", function(self)
            self.hot = true
            self:Paint()
            if self.tipFn then self:tipFn() end
        end)
        b:SetScript("OnLeave", function(self)
            self.hot = false
            self.pressed = false
            self:Paint()
            GameTooltip:Hide()
        end)
        b:SetScript("OnMouseDown", function(self)
            if not self:IsEnabled() then return end
            self.pressed = true
            self:Paint()
        end)
        b:SetScript("OnMouseUp", function(self)
            self.pressed = false
            self:Paint()
        end)
        b:SetScript("OnEnable", b.Paint)
        b:SetScript("OnDisable", b.Paint)
        b:Paint()
        return b
    end

    local function makeCloseButton(parent)
        local b = CreateFrame("Button", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        b:SetSize(24, 24)
        b:RegisterForClicks("LeftButtonUp")
        if b.CreateLine then
            local function diag(x1, y1, x2, y2)
                local ln = b:CreateLine(nil, "ARTWORK")
                ln:SetThickness(1.6)
                ln:SetStartPoint("CENTER", x1, y1)
                ln:SetEndPoint("CENTER", x2, y2)
                return ln
            end
            b.x1 = diag(-5, 5, 5, -5)
            b.x2 = diag(-5, -5, 5, 5)
        else
            b.glyph = b:CreateFontString(nil, "OVERLAY", C.dfont.title)
            b.glyph:SetPoint("CENTER", 0, 1)
            b.glyph:SetText("x")
        end
        function b:Paint()
            local hb = hairlineBorder()
            local sbg = surfaceBg(nil, 0, 0.55)
            local bgR, bgG, bgB, bgA = sbg[1], sbg[2], sbg[3], sbg[4]
            local brR, brG, brB, brA = hb[1], hb[2], hb[3], hb[4] * 0.85
            local fgR, fgG, fgB = proseColor()[1], proseColor()[2], proseColor()[3]
            if self.hot or self.pressed then
                bgR, bgG, bgB = 0.88, 0.24, 0.22
                bgA = self.pressed and 0.42 or 0.28
                brR, brG, brB, brA = 0.95, 0.36, 0.32, 0.85
                fgR, fgG, fgB = 1, 0.92, 0.90
            end
            if self.SetBackdrop then
                self:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
                self:SetBackdropColor(bgR, bgG, bgB, bgA)
                self:SetBackdropBorderColor(brR, brG, brB, brA)
            end
            if self.x1 then
                self.x1:SetColorTexture(fgR, fgG, fgB, 1)
                self.x2:SetColorTexture(fgR, fgG, fgB, 1)
            elseif self.glyph then
                self.glyph:SetTextColor(fgR, fgG, fgB)
            end
        end
        b:SetScript("OnEnter", function(self)
            self.hot = true
            self:Paint()
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetText(CLOSE or "Close", 1, 1, 1)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function(self)
            self.hot = false
            self.pressed = false
            self:Paint()
            GameTooltip:Hide()
        end)
        b:SetScript("OnMouseDown", function(self)
            self.pressed = true
            self:Paint()
        end)
        b:SetScript("OnMouseUp", function(self)
            self.pressed = false
            self:Paint()
        end)
        b:SetScript("OnClick", function() win:Hide() end)
        b:Paint()
        return b
    end

    local function setStatusPill(label, col, p)
        p = p or (win and win.statusPill)
        if not p then return end
        if not label or not col then
            p:Hide()
            return
        end
        p.label:SetFontObject(C.dfont.small)
        p.label:SetText(label)
        p.label:SetTextColor(col[1], col[2], col[3])
        local tw = math.max(34, math.ceil(p.label:GetStringWidth() or 40))
        p:SetSize(tw + 16, 20)
        if p.SetBackdrop then
            p:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
            p:SetBackdropColor(col[1], col[2], col[3], 0.14)
            p:SetBackdropBorderColor(col[1], col[2], col[3], 0.45)
        end
        p:Show()
    end

    -- The "where to look" cards of the quest (split from refresh: Lua 5.1 allows 60 upvalues per function).
    local function renderLook(y, id, complete, pc, cw)
        -- Where to look: the mobs, objects and places the objectives name (and the few that drop a quest item), each
        -- with its model, rank, level and the places it is at. Every place is a button: it puts a waypoint there, so
        -- the player can run from one to the next. The player's own zone comes first, the nearest place first.
        win.mobRows = win.mobRows or {}
        local usedMob = 0
        local function placeClick(self)
            if self.area then pointTo(self.area, self.px, self.py, self.title) end
        end
        if not complete then
            loadZones()
            local pos = playerPos()
            for _, t in ipairs(C.lookTargets(id)) do
              if C.lookOpen(id, t) then
                local npc = t.kind == "npc" and t.id or nil
                local rank = npc and field(QDB.Npc, npc, "rank")
                local lo, hi = npc and field(QDB.Npc, npc, "minLevel"), npc and field(QDB.Npc, npc, "maxLevel")
                local spawns = t.spawns or field(t.ent, t.id, "spawns")
                local routes = npc and field(QDB.Npc, npc, "waypoints")
                local acc, total = {}, 0
                local function gather(area, coords, isSpawn)
                    if type(coords) ~= "table" then return end
                    for _, c in ipairs(coords) do
                        if type(c) == "table" and c[1] and c[2] and c[1] >= 0 then
                            local z = acc[area] or { area = area, pts = {} }
                            z.pts[#z.pts + 1] = c
                            acc[area] = z
                            if isSpawn then total = total + 1 end
                        end
                    end
                end
                if type(spawns) == "table" then
                    for area, coords in pairs(spawns) do gather(area, coords, true) end
                end
                local patrols = false
                if type(routes) == "table" then
                    for area, list in pairs(routes) do
                        for _, route in ipairs(type(list) == "table" and list or {}) do
                            if type(route) == "table" and #route >= 2 then
                                patrols = true
                                gather(area, route, false)
                            end
                        end
                    end
                end
                local zones = {}
                for area, z in pairs(acc) do
                    -- Spots closer than one grid cell (8% of the map) count as one place.
                    local cells = {}
                    for _, c in ipairs(z.pts) do
                        local k = math.floor(c[1] / 8) * 100 + math.floor(c[2] / 8)
                        local cell = cells[k] or { x = 0, y = 0, n = 0 }
                        cell.x, cell.y, cell.n = cell.x + c[1], cell.y + c[2], cell.n + 1
                        cells[k] = cell
                    end
                    local places = {}
                    for _, cell in pairs(cells) do
                        places[#places + 1] = { x = cell.x / cell.n, y = cell.y / cell.n, n = cell.n }
                    end
                    local mine = pos and pos.map and pos.map == (zone.areaToMap[area] or zone.areaToMap[canon(area)])
                    table.sort(places, function(a, b)
                        if mine then
                            local da = (a.x - pos.x) ^ 2 + (a.y - pos.y) ^ 2
                            local db = (b.x - pos.x) ^ 2 + (b.y - pos.y) ^ 2
                            if da ~= db then return da < db end
                        end
                        if a.n ~= b.n then return a.n > b.n end
                        return a.x < b.x
                    end)
                    zones[#zones + 1] = { area = area, name = areaName(canon(area)), n = #z.pts, places = places,
                        here = canon(area) == here.area }
                end
                table.sort(zones, function(a, b)
                    if a.here ~= b.here then return a.here end
                    if a.n ~= b.n then return a.n > b.n end
                    return a.name < b.name
                end)
                local rare = rank == 2 or rank == 4
                local head = {}
                local friendly = npc and C.friendlyOnly(npc)
                if friendly then
                    head[#head + 1] = L.QT_D_TALK
                elseif npc then
                    local tag = rare and L.QT_D_RARE or (rank == 3 and L.QT_BOSS_HINT) or (rank == 1 and L.QT_D_ELITE) or nil
                    local validLo = type(lo) == "number" and lo > 0 and lo < 999
                    local validHi = validLo and type(hi) == "number" and hi > lo and hi < 999
                    local lvl = validLo and (validHi and (lo .. "-" .. hi) or tostring(lo)) or "??"
                    head[#head + 1] = L.QT_D_LEVEL:format(lvl) .. (tag and ("  ·  " .. tag) or "")
                elseif t.kind == "obj" then
                    head[#head + 1] = L.QT_D_OBJECT
                else
                    head[#head + 1] = L.QT_D_SPOT_HINT
                end
                if #t.drops > 0 then
                    local verb = friendly and L.QT_D_GIVES or npc and L.QT_D_DROPS or L.QT_D_FOUND
                    head[#head + 1] = "|cff8fd0ff" .. verb:format(table.concat(t.drops, ", ")) .. "|r"
                    if friendly then
                        for _, item in ipairs(t.items) do
                            local trade = C.tradeText(item, t.name)
                            if trade then head[#head + 1] = "|cffffd100" .. trade .. "|r" end
                        end
                    end
                end
                -- A vendor: what it sells for the quest and the price (when known for sure).
                if t.sells and #t.sells > 0 then
                    local parts = {}
                    for _, itemID in ipairs(t.sells) do
                        local price = C.buyPrice(itemID)
                        local money = price and ns.FormatMoney(price)
                        parts[#parts + 1] = itemLabel(itemID) .. (money and (" (" .. money .. ")") or "")
                    end
                    head[#head + 1] = "|cffffd100" .. L.QT_D_SELLS:format(table.concat(parts, ", ")) .. "|r"
                end
                usedMob = usedMob + 1
                if usedMob == 1 then y = section(y, L.QT_D_LOOK) end
                local row = win.mobRows[usedMob]
                if not row then
                    row = CreateFrame("Frame", nil, child, BackdropTemplateMixin and "BackdropTemplate" or nil)
                    -- The face (a flat round portrait); an icon in its place for an object or a spot.
                    row.face = makePortrait(row, 64)
                    row.face:SetPoint("TOPLEFT", 10, -10)
                    row.noModel = row:CreateTexture(nil, "ARTWORK")
                    row.noModel:SetSize(40, 40)
                    row.noModel:SetPoint("CENTER", row.face, "CENTER")
                    row.noModel:Hide()
                    row.name = row:CreateFontString(nil, "OVERLAY")
                    row.name:SetJustifyH("LEFT")
                    row.name:SetWordWrap(false)
                    row.info = row:CreateFontString(nil, "OVERLAY")
                    row.info:SetJustifyH("LEFT")
                    row.info:SetJustifyV("TOP")
                    row.info:SetWordWrap(true)
                    row.note = row:CreateFontString(nil, "OVERLAY")
                    row.note:SetJustifyH("LEFT")
                    row.note:SetJustifyV("TOP")
                    row.note:SetWordWrap(true)
                    row.zoneLbl, row.places = {}, {}
                    win.mobRows[usedMob] = row
                end
                local col = rare and C.purple or ((rank == 1 or rank == 3) and C.warn or C.text)
                local left, tw = 84, math.max(40, cw - 94)
                row.name:SetFontObject(C.dfont.body)
                row.name:ClearAllPoints()
                row.name:SetPoint("TOPLEFT", row, "TOPLEFT", left, -8)
                row.name:SetWidth(tw)
                row.name:SetText(t.name)
                row.name:SetTextColor(col[1], col[2], col[3])
                row.info:SetFontObject(C.dfont.small)
                if row.info.SetSpacing then row.info:SetSpacing(3) end
                row.info:ClearAllPoints()
                row.info:SetPoint("TOPLEFT", row, "TOPLEFT", left, -26)
                row.info:SetWidth(tw)
                row.info:SetText(table.concat(head, "\n"))
                row.info:SetTextColor(pc[1], pc[2], pc[3])
                local cy = 26 + math.ceil(row.info:GetStringHeight() or 12) + 6
                -- A mob in a dungeon (a boss, or trash such as the Blackrock Bracer droppers): its dungeon / wing; a
                -- click shows the entrance on the map, a right-click opens it in the Dungeon Journal.
                local dungeon = npc and not friendly and (isBoss(npc) and C.bossDungeon(npc, t.name) or C.npcWing(npc))
                    or nil
                if dungeon then
                    local b = row.dungeonBtn
                    if not b then
                        b = CreateFrame("Button", nil, row)
                        b.bg = b:CreateTexture(nil, "BACKGROUND")
                        b.bg:SetAllPoints()
                        b.icon = b:CreateTexture(nil, "ARTWORK")
                        b.icon:SetSize(12, 12)
                        b.icon:SetPoint("LEFT", 5, 0)
                        b.icon:SetTexture(C.portal)
                        b.fs = b:CreateFontString(nil, "OVERLAY")
                        b.fs:SetPoint("LEFT", b.icon, "RIGHT", 4, 0)
                        b.hl = b:CreateTexture(nil, "HIGHLIGHT")
                        b.hl:SetAllPoints()
                        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
                        b:SetScript("OnClick", function(self, button)
                            if button == "RightButton" and C.openDungeonJournal(self.dungeon) then return end
                            C.goDungeon(self.dungeon, self.boss)
                        end)
                        b:SetScript("OnEnter", function(self)
                            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                            GameTooltip:SetText(self.dungeon or "?", 1, 0.82, 0)
                            GameTooltip:AddLine(L.QT_D_DUNGEON_TIP, 0.4, 1, 0.4)
                            if C.canOpenDungeonJournal(self.dungeon) then
                                GameTooltip:AddLine(L.QT_D_DUNGEON_JOURNAL_TIP, 0.4, 1, 0.4)
                            end
                            GameTooltip:Show()
                        end)
                        b:SetScript("OnLeave", C.hideTips)
                        row.dungeonBtn = b
                    end
                    b.dungeon, b.boss = dungeon, t.name
                    b.bg:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.14)
                    b.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
                    b.fs:SetFontObject(C.dfont.small)
                    b.fs:SetText(L.QT_D_DUNGEON_MAP:format(dungeon))
                    b.fs:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
                    b:SetSize(math.min(tw, math.ceil(b.fs:GetStringWidth() or 100) + 26), 19)
                    b:ClearAllPoints()
                    b:SetPoint("TOPLEFT", row, "TOPLEFT", left, -cy)
                    b:Show()
                    cy = cy + 25
                elseif row.dungeonBtn then
                    row.dungeonBtn:Hide()
                end
                local usedZ, usedP = 0, 0
                local title = field(QDB.Quest, id, "name")
                for zi = 1, math.min(#zones, 3) do
                    local z = zones[zi]
                    usedZ = usedZ + 1
                    local lbl = row.zoneLbl[usedZ]
                    if not lbl then
                        lbl = row:CreateFontString(nil, "OVERLAY")
                        lbl:SetJustifyH("LEFT")
                        row.zoneLbl[usedZ] = lbl
                    end
                    lbl:SetFontObject(C.dfont.small)
                    lbl:ClearAllPoints()
                    lbl:SetPoint("TOPLEFT", row, "TOPLEFT", left, -cy)
                    lbl:SetText(L.QT_D_ZONE_PLACES:format(z.name))
                    lbl:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
                    lbl:Show()
                    cy = cy + 16
                    local px = left
                    for pi = 1, math.min(#z.places, 8) do
                        usedP = usedP + 1
                        local b = row.places[usedP]
                        if not b then
                            b = CreateFrame("Button", nil, row)
                            b.bg = b:CreateTexture(nil, "BACKGROUND")
                            b.bg:SetAllPoints()
                            b.fs = b:CreateFontString(nil, "OVERLAY")
                            b.fs:SetPoint("CENTER")
                            b.hl = b:CreateTexture(nil, "HIGHLIGHT")
                            b.hl:SetAllPoints()
                            b:RegisterForClicks("LeftButtonUp")
                            b:SetScript("OnClick", placeClick)
                            b:SetScript("OnEnter", function(self)
                                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                                GameTooltip:AddLine(L.QT_D_PLACE_TIP, 0.4, 1, 0.4)
                                GameTooltip:Show()
                            end)
                            b:SetScript("OnLeave", C.hideTips)
                            row.places[usedP] = b
                        end
                        b.bg:SetColorTexture(C.info[1], C.info[2], C.info[3], 0.16)
                        b.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
                        b.fs:SetFontObject(C.dfont.small)
                        b.fs:SetText(("%d, %d"):format(z.places[pi].x + 0.5, z.places[pi].y + 0.5))
                        b.fs:SetTextColor(C.info[1], C.info[2], C.info[3])
                        local bw = 62
                        if px + bw > left + tw and px > left then
                            px = left
                            cy = cy + 22
                        end
                        b:SetSize(bw, 19)
                        b:ClearAllPoints()
                        b:SetPoint("TOPLEFT", row, "TOPLEFT", px, -cy)
                        b.area, b.px, b.py, b.title = z.area, z.places[pi].x, z.places[pi].y, t.name .. (title and (" - " .. title) or "")
                        b:Show()
                        px = px + bw + 4
                    end
                    cy = cy + 25
                end
                for i = usedZ + 1, #row.zoneLbl do row.zoneLbl[i]:Hide() end
                for i = usedP + 1, #row.places do row.places[i]:Hide() end
                local notes = {}
                if rare then notes[#notes + 1] = "|cffb899ff" .. L.QT_D_RARE_NOTE .. "|r" end
                if patrols then notes[#notes + 1] = "|cff8fd0ff" .. L.QT_D_PATROL .. "|r" end
                if not rare and total > 0 and total <= 3 and t.kind ~= "spot" then
                    notes[#notes + 1] = "|cffffa040" .. L.QT_D_FEW_SPAWNS .. "|r"
                end
                local noteText = #notes > 0 and table.concat(notes, "\n") or nil
                row.note:SetFontObject(C.dfont.small)
                if row.note.SetSpacing then row.note:SetSpacing(3) end
                row.note:ClearAllPoints()
                row.note:SetPoint("TOPLEFT", row, "TOPLEFT", left, -cy)
                row.note:SetWidth(tw)
                row.note:SetText(noteText or "")
                if noteText then
                    cy = cy + math.ceil(row.note:GetStringHeight() or 12) + 6
                end
                local h = math.max(96, cy + 6)
                local bg = surfaceBg(rare and C.purple or nil, rare and 0.14 or 0, 0.74)
                local br = cardBorder(rare and C.purple or nil, rare and 0.36 or nil)
                if row.SetBackdrop then
                    row:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
                    row:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 0.72)
                    row:SetBackdropBorderColor(br[1], br[2], br[3], br[4] or 0.3)
                end
                row:ClearAllPoints()
                row:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
                row:SetSize(cw, h)
                row:Show()
                if npc then
                    row.noModel:Hide()
                    row.face:Show()
                    setPortrait(row.face, npc)
                else
                    -- No face for an object or a place: an icon in its place.
                    row.face:Hide()
                    row.noModel:SetTexture(t.kind == "obj" and "Interface/Icons/INV_Misc_Gear_01" or "Interface/Icons/INV_Misc_Map_01")
                    row.noModel:SetDesaturated(false)
                    row.noModel:SetAlpha(1)
                    row.noModel:Show()
                end
                y = y + h + 5
              end
            end
        end
        for i = usedMob + 1, #win.mobRows do win.mobRows[i]:Hide() end
        return y
    end

    local function refresh()
        if not (win and win:IsShown() and current) then return end
        usedT, usedR, usedM, usedCal, usedCard = 0, 0, 0, 0, 0
        local id = current
        local logIndex = C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(id)
        local inLog = logIndex and logIndex > 0 and onQuest(id)
        local complete = inLog and C_QuestLog.IsComplete(id)
        local failed = inLog and C_QuestLog.IsFailed and C_QuestLog.IsFailed(id)
        -- Turned in already (not in the log): the player cannot take it again, and must see that at once.
        local alreadyDone = not inLog and done(id)
        if inLog and not failed and not (frame and frame:IsShown()) then C.refreshTimers() end
        local left, total
        if inLog and not failed then left, total = C.timeLeft(id) end
        local level = field(QDB.Quest, id, "questLevel")
        if inLog then
            local info = C_QuestLog.GetInfo(logIndex)
            level = info and (info.level or info.difficultyLevel) or level
        end
        local title = (inLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id))
            or field(QDB.Quest, id, "name") or ("#" .. id)
        win.title:SetFontObject(C.dfont.title)
        win.title:SetText(title)
        win.title:SetTextColor(titleColor(level))
        local meta = {}
        meta[#meta + 1] = L.QT_D_LEVEL:format(level or 0)
        local z = questZone(id)
        if z then meta[#meta + 1] = areaName(z) end
        win.metaBase = table.concat(meta, "  ·  ")
        win.timedQuest = left and id or nil
        if left then
            local col = C.timerColor(left, total)
            meta[#meta + 1] = ("|cff%02x%02x%02x%s|r"):format(math.floor(col[1] * 255), math.floor(col[2] * 255), math.floor(col[3] * 255), C.timerText(left))
        elseif C.isWeekly(id, title) and not alreadyDone then
            local sec = C.weeklyResetSeconds()
            if sec then
                meta[#meta + 1] = ("|cff%02x%02x%02x%s|r"):format(math.floor(C.accent[1] * 255),
                    math.floor(C.accent[2] * 255), math.floor(C.accent[3] * 255),
                    L.QT_WEEKLY_RESETS:format(C.weeklyTimeText(sec)))
            end
        end
        win.meta:SetFontObject(C.dfont.small)
        win.meta:SetText(table.concat(meta, "  ·  "))
        local pc = proseColor()
        win.meta:SetTextColor(pc[1], pc[2], pc[3])
        if failed then
            setStatusPill(FAILED or "Failed", C.warn)
        elseif complete then
            setStatusPill(L.QT_COMPLETE, C.done)
        elseif alreadyDone then
            setStatusPill(L.QT_D_ALREADY_DONE, C.done)
        elseif not inLog then
            setStatusPill(L.QT_D_NOT_TAKEN, C.shop)
        else
            setStatusPill(L.QL_IN_LOG, C.info)
        end
        C.setT05CostPill(win.costPill, inLog and id)
        -- Why it is worth doing (an upgrade, a breadcrumb): a tag beside the status, the details on hover.
        win.worthLines = C.worth(id, true)
        local wtag, wcol = C.tag(id, true)
        if #win.worthLines > 0 and wtag then
            setStatusPill(wtag, wcol, win.worthPill)
        else
            setStatusPill(nil, nil, win.worthPill)
        end
        win.tree = C.chainTree(id)
        win.side:SetShown(win.tree ~= nil)
        win:SetWidth(win.tree and DW + win.sideW or DW)
        updateLayout()

        local _, _, cw = metrics()
        local y = 2
        if alreadyDone then
            local note = L.QT_D_ALREADY_DONE_NOTE
            if C.isWeekly(id, title) then
                local label = C.weeklyResetLabel(C.weeklyResetSeconds())
                note = label and L.QT_D_WEEKLY_DONE_NOTE:format(label) or L.QT_D_WEEKLY_DONE_NOTE_PLAIN
            end
            y = cardText(y, "|T" .. C.check .. ":14:14|t  " .. note, {
                bg = surfaceBg(C.done, 0.22, 0.80),
                border = cardBorder(C.done, 0.60),
                bar = C.done,
                barA = 1,
                color = C.done,
                padY = 8,
                gap = 6,
            })
        end
        y = section(y, L.QT_D_OBJECTIVES)
        -- A finished quest has nothing left to do here: its objectives fold into one line (click to open them).
        C.objOpen = C.objOpen or {}
        local showObj = not complete or C.objOpen[id] == true
        local tg = win.objToggle
        if complete then
            if not tg then
                tg = CreateFrame("Button", nil, child, BackdropTemplateMixin and "BackdropTemplate" or nil)
                tg.fs = tg:CreateFontString(nil, "OVERLAY")
                tg.fs:SetPoint("LEFT", 12, 0)
                tg.fs:SetPoint("RIGHT", -12, 0)
                tg.fs:SetJustifyH("LEFT")
                tg.fs:SetWordWrap(false)
                tg.hl = tg:CreateTexture(nil, "HIGHLIGHT")
                tg.hl:SetAllPoints()
                tg:RegisterForClicks("LeftButtonUp")
                tg:SetScript("OnClick", function(self)
                    if self.questID then
                        C.objOpen[self.questID] = not C.objOpen[self.questID]
                        refresh()
                    end
                end)
                win.objToggle = tg
            end
            tg.questID = id
            local bg = surfaceBg(C.done, 0.15, 0.68)
            local br = cardBorder(C.done, 0.34)
            if tg.SetBackdrop then
                tg:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
                tg:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 0.7)
                tg:SetBackdropBorderColor(br[1], br[2], br[3], br[4] or 0.3)
            end
            tg.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
            tg.fs:SetFontObject(C.dfont.body)
            tg.fs:SetText((showObj and L.QT_D_OBJ_HIDE or L.QT_D_OBJ_DONE))
            tg.fs:SetTextColor(C.done[1], C.done[2], C.done[3])
            tg:ClearAllPoints()
            tg:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
            tg:SetSize(cw, 28)
            tg:Show()
            y = y + 32
        elseif tg then
            tg:Hide()
        end
        local description, objectivesText
        if inLog and GetQuestLogQuestText then
            local ok, d, o = pcall(GetQuestLogQuestText, logIndex)
            if ok then description, objectivesText = d, o end
        end
        local hadLiveObj = false
        if inLog and showObj then
            for _, o in ipairs(C_QuestLog.GetQuestObjectives(id) or {}) do
                if o.text and o.text ~= "" then
                    hadLiveObj = true
                    if o.finished then
                        y = cardText(y, o.text, {
                            bg = surfaceBg(C.done, 0.15, 0.68),
                            border = cardBorder(C.done, 0.34),
                            bar = C.done,
                            barA = 0.75,
                            icon = C.check,
                            iconSize = 14,
                            color = { C.done[1] * 0.55 + C.dim[1] * 0.45, C.done[2] * 0.55 + C.dim[2] * 0.45, C.done[3] * 0.55 + C.dim[3] * 0.45 },
                            padY = 7,
                            gap = 5,
                        })
                    else
                        y = cardText(y, o.text, {
                            bg = surfaceBg(nil, 0, 0.74),
                            border = cardBorder(nil),
                            bar = C.accent,
                            barA = 0.85,
                            icon = C.dot,
                            iconSize = 6,
                            iconColor = C.accent,
                            color = C.text,
                            padY = 7,
                            gap = 5,
                            questID = id,
                            go = true,
                        })
                    end
                end
            end
        end
        if not (objectivesText and objectivesText ~= "") then
            local t = field(QDB.Quest, id, "objectivesText")
            if type(t) == "table" then objectivesText = table.concat(t, "\n") end
        end
        if showObj and objectivesText and objectivesText ~= "" then
            if hadLiveObj then
                y = cardText(y + 1, objectivesText, {
                    bg = sunkenBg(),
                    border = cardBorder(nil),
                    font = C.dfont.small,
                    color = pc,
                    spacing = 3,
                    padY = 7,
                    gap = 5,
                    questID = id,
                    go = true,
                })
            else
                y = cardText(y, objectivesText, {
                    bg = surfaceBg(nil, 0, 0.74),
                    border = cardBorder(nil),
                    bar = C.accent,
                    barA = 0.65,
                    color = C.text,
                    spacing = 3,
                    padY = 8,
                    gap = 5,
                    questID = id,
                    go = true,
                })
            end
        end

        -- The Dungeon Journal's guide, when it has this quest.
        local entry = journalQuest(id)
        if entry then
            local firstNote = true
            for _, key in ipairs({ "objective", "warning" }) do
                local s = (showObj or key ~= "objective") and journalText(id, entry, key)
                if s then
                    if firstNote then y = y + 3; firstNote = false end
                    y = callout(y, s, key == "warning" and C.warn or C.info)
                end
            end
        end

        y = renderLook(y, id, complete, pc, cw)

        local whereLines = {}
        local whereGo = {} -- { ent, id } the start / turn-in NPCs and objects, each a button that marks it on the map
        local by = field(QDB.Quest, id, inLog and "finishedBy" or "startedBy")
        if type(by) == "table" then
            local n = 0
            for _, ent in ipairs({ { QDB.Npc, by[1] }, { QDB.Object, by[2] } }) do
                for _, eid in ipairs(type(ent[2]) == "table" and ent[2] or {}) do
                    if n < 3 and field(ent[1], eid, "name") and type(field(ent[1], eid, "spawns")) == "table" then
                        n = n + 1
                        whereGo[n] = { ent[1], eid }
                    end
                end
            end
        end
        if type(by) == "table" then
            local who = names(QDB.Npc, by[1])
            if who == "" then who = names(QDB.Object, by[2]) end
            if who == "" and not inLog then who = names(QDB.Item, by[3]) end
            if who ~= "" and #whereGo == 0 then
                whereLines[#whereLines + 1] = (inLog and L.QT_ENDS or L.QT_STARTS):format("|cffffffff" .. who .. "|r")
            end
        end
        local minLevel = field(QDB.Quest, id, "requiredLevel")
        if not inLog and minLevel and minLevel > 0 then
            whereLines[#whereLines + 1] = L.QT_REQ_LEVEL:format(minLevel)
        end
        win.whereLinks = win.whereLinks or {}
        if #whereLines > 0 or #whereGo > 0 then
            y = section(y, L.QT_D_WHERE)
        end
        -- Each start / turn-in NPC (or object) is a line whose name is blue and underlined: a click marks it on the map.
        for i, g in ipairs(whereGo) do
            local b = win.whereLinks[i]
            if not b then
                b = CreateFrame("Button", nil, child, BackdropTemplateMixin and "BackdropTemplate" or nil)
                b.pre = b:CreateFontString(nil, "OVERLAY")
                b.pre:SetJustifyH("LEFT")
                b.nm = b:CreateFontString(nil, "OVERLAY")
                b.nm:SetJustifyH("LEFT")
                b.line = b:CreateTexture(nil, "ARTWORK")
                b.line:SetHeight(1)
                b:RegisterForClicks("LeftButtonUp")
                b:SetScript("OnClick", function(self)
                    if self.ent then C.goEntity(self.ent, self.eid, self.title) end
                end)
                b:SetScript("OnEnter", function(self)
                    self.nm:SetTextColor(1, 1, 1)
                    self.line:SetColorTexture(1, 1, 1, 1)
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    GameTooltip:AddLine(L.QT_D_PLACE_TIP, 0.4, 1, 0.4)
                    GameTooltip:Show()
                end)
                b:SetScript("OnLeave", function(self)
                    self.nm:SetTextColor(C.info[1], C.info[2], C.info[3])
                    self.line:SetColorTexture(C.info[1], C.info[2], C.info[3], 0.9)
                    C.hideTips()
                end)
                win.whereLinks[i] = b
            end
            b.ent, b.eid, b.title = g[1], g[2], field(QDB.Quest, id, "name")
            local fmt = inLog and L.QT_ENDS or L.QT_STARTS
            local pfx = fmt:match("^(.-)%%s")
            b.pre:SetFontObject(C.dfont.body)
            b.pre:SetText(pfx or "")
            b.pre:SetTextColor(pc[1], pc[2], pc[3])
            b.nm:SetFontObject(C.dfont.body)
            b.nm:SetText(field(g[1], g[2], "name") or "?")
            b.nm:SetTextColor(C.info[1], C.info[2], C.info[3])
            b.pre:ClearAllPoints()
            b.pre:SetPoint("LEFT", b, "LEFT", 12, 0)
            b.nm:ClearAllPoints()
            b.nm:SetPoint("LEFT", b.pre, "RIGHT", 0, 0)
            b.nm:SetWidth(math.max(20, math.min(b.nm:GetStringWidth() + 2, cw - 24 - b.pre:GetStringWidth())))
            b.line:SetColorTexture(C.info[1], C.info[2], C.info[3], 0.9)
            b.line:ClearAllPoints()
            b.line:SetPoint("TOPLEFT", b.nm, "BOTTOMLEFT", 0, 0)
            b.line:SetPoint("TOPRIGHT", b.nm, "BOTTOMRIGHT", 0, 0)
            local bg = surfaceBg(C.info, 0.08, 0.72)
            local br = cardBorder(nil)
            if b.SetBackdrop then
                b:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
                b:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 0.72)
                b:SetBackdropBorderColor(br[1], br[2], br[3], br[4] or 0.3)
            end
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
            b:SetSize(cw, 30)
            b:Show()
            y = y + 33
        end
        for i = #whereGo + 1, #win.whereLinks do win.whereLinks[i]:Hide() end
        if #whereLines > 0 then
            y = cardText(y, table.concat(whereLines, "\n"), {
                bg = surfaceBg(C.info, 0.08, 0.72),
                border = cardBorder(nil),
                bar = C.info,
                barA = 0.65,
                color = pc,
                spacing = 4,
                padY = 8,
                gap = 3,
            })
        end

        local rewards = C.rewards(id)
        local xp = inLog and GetQuestLogRewardXP and select(2, pcall(GetQuestLogRewardXP, id))
        local money = inLog and GetQuestLogRewardMoney and select(2, pcall(GetQuestLogRewardMoney, id))
        xp = type(xp) == "number" and xp or 0
        money = type(money) == "number" and money or 0
        if #rewards > 0 or xp > 0 or money > 0 then
            for _, r in ipairs(rewards) do
                r.wwtVal, r.wwtSrc, r.wwtBestChoice = nil, nil, nil
            end
            if settings().wwtIntegration ~= false and type(_G.WhoWonThatAPI) == "table"
                and type(_G.WhoWonThatAPI.GetItemValue) == "function" then
                local hasChoiceUpgrade, bestChoiceVal, bestChoiceRow = false, 0, nil
                local choiceCount = 0
                for _, r in ipairs(rewards) do
                    local ok, val, src = pcall(_G.WhoWonThatAPI.GetItemValue, "item:" .. r.itemID)
                    r.wwtVal = ok and type(val) == "number" and val or nil
                    r.wwtSrc = ok and src or nil
                    if r.choice then
                        choiceCount = choiceCount + 1
                        if C.upgrade(r.itemID) then hasChoiceUpgrade = true end
                        if r.wwtVal and r.wwtVal > bestChoiceVal then
                            bestChoiceVal, bestChoiceRow = r.wwtVal, r
                        end
                    end
                end
                if choiceCount > 1 and not hasChoiceUpgrade and bestChoiceRow and bestChoiceVal > 0 then
                    bestChoiceRow.wwtBestChoice = true
                end
            end
            y = section(y, L.QT_D_REWARDS)
            local line = {}
            if xp > 0 then line[#line + 1] = L.QT_D_XP:format(xp) end
            if money > 0 then line[#line + 1] = ns.FormatMoney(money) end
            if #line > 0 then
                y = cardText(y, table.concat(line, "   ·   "), {
                    bg = surfaceBg(C.shop, 0.14, 0.72),
                    border = cardBorder(C.shop, 0.36),
                    color = C.text,
                    padY = 7,
                    gap = #rewards > 0 and 6 or 4,
                })
            end
            local choiceShown = false
            for _, r in ipairs(rewards) do
                if r.choice and not choiceShown then
                    choiceShown = true
                    y = text(y + 2, 0, L.QT_D_CHOICE, C.dfont.small, pc)
                end
                y = reward(y, r)
            end
        end

        -- The quest chain, in the panel on the right: a progress bar, then every step with the zone it is done in;
        -- done steps ticked, the one shown marked, the ones in the log blue, the next one tagged. A click opens it.
        win.chainRows = win.chainRows or {}
        local usedC = 0
        local tree = win.tree
        if tree then
            local side = win.side
            local _, sidePad = metrics()
            local sideCw = win.sideW - sidePad - 14
            side.child:SetWidth(sideCw)
            local hb = cardBorder(nil)
            side.line:SetColorTexture(hb[1], hb[2], hb[3], hb[4])
            side.title:SetFontObject(C.dfont.small)
            side.title:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
            side.title:SetText(L.QT_D_CHAIN:upper())
            side.count:SetFontObject(C.dfont.small)
            side.count:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
            -- Steps: the alternatives of one step (a quest handing out a random one) count once.
            local order, stepOf, stepDone, stepLog = {}, {}, {}, {}
            for i, n in ipairs(tree) do
                local key = n.group and ("g" .. n.group) or ("q" .. n.id)
                stepOf[i] = key
                if stepDone[key] == nil then
                    order[#order + 1] = key
                    stepDone[key] = false
                end
                if done(n.id) then stepDone[key] = true end
                if onQuest(n.id) then stepLog[key] = true end
            end
            local doneCount, nextKey = 0, nil
            for _, key in ipairs(order) do
                if stepDone[key] then
                    doneCount = doneCount + 1
                elseif not nextKey then
                    nextKey = key
                end
            end
            side.count:SetText(L.QT_D_CHAIN_DONE:format(doneCount, #order))
            side.barBg:SetColorTexture(C.barBg[1], C.barBg[2], C.barBg[3], math.max(0.35, C.barBg[4] or 0.4))
            side.barFill:SetColorTexture(C.done[1], C.done[2], C.done[3], 0.95)
            side.barFill:SetWidth(math.max(0.01, (sideCw - 2) * doneCount / math.max(1, #order)))
            local sy, curY = 0, 0
            for i, n in ipairs(tree) do
                usedC = usedC + 1
                local b = win.chainRows[usedC]
                if not b then
                    b = CreateFrame("Button", nil, side.child)
                    b.curBg = b:CreateTexture(nil, "BACKGROUND")
                    b.curBg:SetAllPoints()
                    b.curBg:Hide()
                    b.curBar = b:CreateTexture(nil, "BORDER")
                    b.curBar:SetPoint("TOPLEFT", 0, 0)
                    b.curBar:SetPoint("BOTTOMLEFT", 0, 0)
                    b.curBar:SetWidth(3)
                    b.curBar:Hide()
                    b.icon = b:CreateTexture(nil, "ARTWORK")
                    b.tag = b:CreateFontString(nil, "OVERLAY")
                    b.tag:SetPoint("TOPRIGHT", -6, -5)
                    b.label = b:CreateFontString(nil, "OVERLAY")
                    b.label:SetJustifyH("LEFT")
                    b.label:SetWordWrap(false)
                    b.zone = b:CreateFontString(nil, "OVERLAY")
                    b.zone:SetJustifyH("LEFT")
                    b.zone:SetWordWrap(false)
                    b.hl = b:CreateTexture(nil, "HIGHLIGHT")
                    b.hl:SetAllPoints()
                    b:RegisterForClicks("LeftButtonUp")
                    b:SetScript("OnClick", function(self)
                        if self.questID and self.questID ~= current then showDetails(self.questID) end
                    end)
                    b:SetScript("OnEnter", function(self)
                        if self.questID == current then return end
                        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
                        GameTooltip:AddLine(self.label:GetText() or "", 1, 1, 1)
                        GameTooltip:AddLine(L.QT_CLICK_DETAILS, 0.4, 1, 0.4)
                        GameTooltip:Show()
                    end)
                    b:SetScript("OnLeave", C.hideTips)
                    win.chainRows[usedC] = b
                end
                b.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
                local q = n.id
                local lvl = field(QDB.Quest, q, "questLevel")
                local name = field(QDB.Quest, q, "name") or ("#" .. q)
                local z = questZone(q)
                local zoneText = z and areaName(z) or nil
                if n.alt then
                    local one = L.QT_D_CHAIN_ONEOF:format(n.alt)
                    zoneText = zoneText and (one .. "  ·  " .. zoneText) or one
                end
                local x = math.min(n.depth, 3) * 10
                local h = zoneText and 36 or 24
                b.questID = q
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", side.child, "TOPLEFT", x, -sy)
                b:SetSize(sideCw - x, h)
                b.label:SetFontObject(C.dfont.body)
                b.label:SetText(("[%s] %s"):format(lvl and lvl > 0 and lvl or "?", name))
                b.zone:SetFontObject(C.dfont.small)
                b.zone:SetText(zoneText or "")
                b.zone:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
                local col, tex, size, tint
                if n.current then
                    col, tex, size, tint = C.accent, C.arrow, 13, C.accent
                    b.curBg:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.14)
                    b.curBg:Show()
                    b.curBar:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.90)
                    b.curBar:Show()
                    curY = sy
                else
                    b.curBg:Hide()
                    b.curBar:Hide()
                    if done(q) then
                        col, tex, size, tint = C.dim, C.check, 13, nil
                    elseif onQuest(q) then
                        col, tex, size, tint = C.info, C.dot, 6, C.info
                    else
                        local r, g, bl = difficultyRGB(lvl)
                        col, tex, size, tint = { r, g, bl }, C.dot, 6, C.dim
                    end
                end
                local isNext = stepOf[i] == nextKey and not stepLog[nextKey] and not done(q)
                b.tag:SetFontObject(C.dfont.small)
                b.tag:SetText(isNext and L.QT_D_CHAIN_NEXT or "")
                b.tag:SetTextColor(C.shop[1], C.shop[2], C.shop[3])
                b.icon:SetTexture(tex)
                b.icon:SetSize(size, size)
                b.icon:ClearAllPoints()
                b.icon:SetPoint("TOPLEFT", (14 - size) / 2 + 5, -(5 + (13 - math.min(size, 13)) / 2))
                b.label:ClearAllPoints()
                b.label:SetPoint("TOPLEFT", 24, -4)
                b.label:SetPoint("RIGHT", b.tag, "LEFT", -4, 0)
                b.zone:ClearAllPoints()
                b.zone:SetPoint("TOPLEFT", 24, -20)
                b.zone:SetPoint("RIGHT", -6, 0)
                local t = tint or { 1, 1, 1 }
                b.icon:SetVertexColor(t[1], t[2], t[3])
                b.label:SetTextColor(col[1], col[2], col[3])
                b:Show()
                sy = sy + h + 2
            end
            side.child:SetHeight(math.max(1, sy))
            if win.sideFor ~= id then
                win.sideFor = id
                local sfH = side.sf:GetHeight()
                if not sfH or sfH < 10 then sfH = 400 end
                side.sf:SetVerticalScroll(math.max(0, math.min(math.max(0, sy - sfH), curY - 70)))
            end
        end
        for i = usedC + 1, #win.chainRows do win.chainRows[i]:Hide() end

        if description and description ~= "" then
            y = section(y, L.QT_D_DESCRIPTION)
            y = cardText(y, description, {
                bg = sunkenBg(),
                border = cardBorder(nil),
                padX = 12,
                padY = 10,
                spacing = 4,
                color = readingColor(),
                gap = 4,
            })
        end

        for i = usedT + 1, #texts do texts[i]:Hide() end
        for i = usedR + 1, #rows do rows[i]:Hide() end
        for i = usedM + 1, #marks do marks[i]:Hide() end
        for i = usedCal + 1, #callouts do callouts[i]:Hide() end
        for i = usedCard + 1, #cards do cards[i]:Hide() end
        child:SetHeight(math.max(1, y + 6))
        local sfH = sf:GetHeight()
        if not sfH or sfH < 10 then
            sfH = DH - (win.hi or 1) - (win.bandH or 62) - 8 - 56
        end
        local maxScroll = math.max(0, (y + 6) - sfH)
        if sf:GetVerticalScroll() > maxScroll then sf:SetVerticalScroll(maxScroll) end
        updateScrollBar()

        -- Buttons: go there, map (in the log), link, abandon (in the log).
        win.mode = complete and "turnin" or (inLog and "objective" or "giver")
        win.go:SetText(complete and L.QT_D_GO_TURNIN or (inLog and L.QT_D_GO or L.QT_D_GO_GIVER))
        win.go:SetEnabled(not alreadyDone)
        win.map:SetEnabled(inLog and not InCombatLockdown() or false)
        win.inLog = inLog
        win.abandon:SetEnabled(inLog and not InCombatLockdown() or false)
        win.share:SetEnabled(inLog and IsInGroup() and not InCombatLockdown() or false)
        win.share:Paint()
        win.go:Paint()
        win.map:Paint()
        win.link:Paint()
        win.abandon:Paint()
    end

    local function place()
        local pos = settings().detailPos
        win:ClearAllPoints()
        if pos then
            win:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
        elseif frame and frame:IsShown() then
            -- Beside the tracker, on the side facing the middle of the screen.
            local cx = frame:GetCenter()
            local uiW = UIParent:GetWidth()
            local left = cx and uiW and (cx * frame:GetEffectiveScale() > uiW * UIParent:GetEffectiveScale() / 2)
            if left then
                win:SetPoint("TOPRIGHT", frame, "TOPLEFT", -8, 0)
            else
                win:SetPoint("TOPLEFT", frame, "TOPRIGHT", 8, 0)
            end
        else
            win:SetPoint("CENTER")
        end
        C.besideOtherWindow(win, _G.WhoWonThatLootBook)
    end

    local function build()
        win = CreateFrame("Frame", "QuestTrackerProDetailsFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        win:SetSize(DW, DH)
        -- Above the world map (HIGH) and whatever map addons pin on it, such as a cursor coordinates box.
        win:SetFrameStrata("DIALOG")
        if win.SetToplevel then win:SetToplevel(true) end
        win:SetClampedToScreen(true)
        win:SetMovable(true)
        win:EnableMouse(true)
        win:RegisterForDrag("LeftButton")
        win:SetScript("OnDragStart", win.StartMoving)
        win:SetScript("OnDragStop", function(self)
            self:StopMovingOrSizing()
            local point, _, relativePoint, x, y = self:GetPoint()
            settings().detailPos = { point, relativePoint, x, y }
        end)
        local band = win:CreateTexture(nil, "BACKGROUND", nil, 1)
        win.band = band
        local sheen = win:CreateTexture(nil, "BACKGROUND", nil, 2)
        sheen:SetAllPoints(band)
        if sheen.SetGradient and CreateColor then
            sheen:SetColorTexture(1, 1, 1, 1)
            sheen:SetGradient("VERTICAL", CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, 0.05))
        else
            sheen:SetColorTexture(1, 1, 1, 0.02)
        end
        win.sheen = sheen
        local line = win:CreateTexture(nil, "BORDER")
        line:SetPoint("TOPLEFT", band, "BOTTOMLEFT")
        line:SetPoint("TOPRIGHT", band, "BOTTOMRIGHT")
        line:SetHeight(1)
        win.line = line
        win.close = makeCloseButton(win)
        -- Top right, beside the close button: share the quest with the party.
        win.share = makeDetailButton(win, L.QT_D_SHARE, 60, "secondary")
        win.share:SetHeight(24)
        win.share:SetScript("OnClick", function()
            if current and win.inLog then C.shareQuest(current) end
        end)
        win.share.tipFn = function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(L.QT_D_SHARE_TIP, 1, 1, 1)
            if not win.inLog then
                GameTooltip:AddLine(L.QT_D_NOT_TAKEN, C.dim[1], C.dim[2], C.dim[3], true)
            elseif not IsInGroup() then
                GameTooltip:AddLine(L.QT_SHARE_NO_GROUP, C.dim[1], C.dim[2], C.dim[3], true)
            elseif InCombatLockdown() then
                GameTooltip:AddLine(L.QC_COMBAT, C.warn[1], C.warn[2], C.warn[3], true)
            end
            GameTooltip:Show()
        end
        win.title = win:CreateFontString(nil, "OVERLAY", C.dfont.title)
        win.title:SetJustifyH("LEFT")
        win.title:SetWordWrap(true)
        if win.title.SetSpacing then win.title:SetSpacing(2) end
        win.meta = win:CreateFontString(nil, "OVERLAY", C.dfont.small)
        win.meta:SetJustifyH("LEFT")
        win.meta:SetWordWrap(true)

        local pill = CreateFrame("Frame", nil, win, BackdropTemplateMixin and "BackdropTemplate" or nil)
        pill.label = pill:CreateFontString(nil, "OVERLAY", C.dfont.small)
        pill.label:SetPoint("CENTER", 0, 0)
        pill.label:SetWordWrap(false)
        pill:Hide()
        win.statusPill = pill

        -- Tier 0.5 chain: the gold still to spend, beside the status; hovering it breaks it down per gear piece.
        local cost = CreateFrame("Frame", nil, win, BackdropTemplateMixin and "BackdropTemplate" or nil)
        cost.label = cost:CreateFontString(nil, "OVERLAY", C.dfont.small)
        cost.label:SetPoint("CENTER", 0, 0)
        cost.label:SetWordWrap(false)
        cost:EnableMouse(true)
        cost:SetScript("OnEnter", function(self)
            if not self.summary then return end
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
            C.t05Tooltip(GameTooltip, self.summary)
            GameTooltip:Show()
        end)
        cost:SetScript("OnLeave", function() GameTooltip:Hide() end)
        cost:Hide()
        win.costPill = cost

        local worthPill = CreateFrame("Frame", nil, win, BackdropTemplateMixin and "BackdropTemplate" or nil)
        worthPill.label = worthPill:CreateFontString(nil, "OVERLAY")
        worthPill.label:SetPoint("CENTER", 0, 0)
        worthPill.label:SetWordWrap(false)
        worthPill:EnableMouse(true)
        worthPill:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
            GameTooltip:SetText(L.QT_D_WORTH, 1, 1, 1)
            for _, w in ipairs(win.worthLines or {}) do
                GameTooltip:AddLine(w[1], w[2][1], w[2][2], w[2][3], true)
            end
            GameTooltip:Show()
        end)
        worthPill:SetScript("OnLeave", function() GameTooltip:Hide() end)
        worthPill:Hide()
        win.worthPill = worthPill

        sf = CreateFrame("ScrollFrame", nil, win)
        child = CreateFrame("Frame", nil, sf)
        child:SetSize(DW - 40, 1)
        sf:SetScrollChild(child)
        sf:EnableMouseWheel(true)
        local function scrollBy(delta)
            local sfH = sf:GetHeight()
            if not sfH or sfH < 10 then return end
            local maxScroll = math.max(0, child:GetHeight() - sfH)
            sf:SetVerticalScroll(math.min(maxScroll, math.max(0, sf:GetVerticalScroll() - delta * 40)))
            updateScrollBar()
        end
        sf:SetScript("OnMouseWheel", function(_, delta) scrollBy(delta) end)
        sf:SetScript("OnSizeChanged", function() updateScrollBar() end)

        local edgeFrame = CreateFrame("Frame", nil, win, BackdropTemplateMixin and "BackdropTemplate" or nil)
        edgeFrame:SetAllPoints(win)
        if edgeFrame.EnableMouse then edgeFrame:EnableMouse(false) end
        edgeFrame:Hide()
        win.edgeFrame = edgeFrame

        local fadeLayer = CreateFrame("Frame", nil, win)
        fadeLayer:SetAllPoints(sf)
        fadeLayer:EnableMouse(false)
        fadeLayer:SetFrameLevel(sf:GetFrameLevel() + 5)
        win.fadeLayer = fadeLayer

        if fadeLayer.CreateTexture and CreateColor then
            local topFade = fadeLayer:CreateTexture(nil, "OVERLAY")
            topFade:SetHeight(10)
            topFade:SetColorTexture(1, 1, 1, 1)
            if topFade.SetGradient then
                topFade:SetGradient("VERTICAL", CreateColor(0, 0, 0, 0), CreateColor(0, 0, 0, 0.42))
            else
                topFade:SetColorTexture(0, 0, 0, 0.16)
            end
            topFade:Hide()
            win.topFade = topFade

            local botFade = fadeLayer:CreateTexture(nil, "OVERLAY")
            botFade:SetHeight(12)
            botFade:SetColorTexture(1, 1, 1, 1)
            if botFade.SetGradient then
                botFade:SetGradient("VERTICAL", CreateColor(0, 0, 0, 0.45), CreateColor(0, 0, 0, 0))
            else
                botFade:SetColorTexture(0, 0, 0, 0.18)
            end
            botFade:Hide()
            win.botFade = botFade
        end

        scrollBar = CreateFrame("Frame", nil, win)
        scrollBar:SetWidth(6)
        scrollBar:EnableMouse(true)
        scrollBar:EnableMouseWheel(true)
        scrollBar.track = scrollBar:CreateTexture(nil, "BACKGROUND")
        scrollBar.track:SetPoint("TOP", 0, 0)
        scrollBar.track:SetPoint("BOTTOM", 0, 0)
        scrollBar.track:SetWidth(2)
        local thumb = CreateFrame("Frame", nil, scrollBar)
        thumb:SetWidth(6)
        thumb:EnableMouse(true)
        thumb.tex = thumb:CreateTexture(nil, "ARTWORK")
        thumb.tex:SetPoint("TOP", 0, 0)
        thumb.tex:SetPoint("BOTTOM", 0, 0)
        thumb.tex:SetWidth(4)
        function scrollBar:Tint(hot)
            local tb = C.barBg
            self.track:SetColorTexture(tb[1], tb[2], tb[3], math.max(0.20, (tb[4] or 0.4) * 0.45))
            if hot then
                thumb.tex:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.88)
                thumb.tex:SetWidth(5)
            else
                thumb.tex:SetColorTexture(C.text[1], C.text[2], C.text[3], 0.28)
                thumb.tex:SetWidth(4)
            end
        end
        scrollBar.thumb = thumb
        scrollBar:Tint(false)
        thumb:SetScript("OnEnter", function() scrollBar:Tint(true) end)
        thumb:SetScript("OnLeave", function(self) if not self.dragging then scrollBar:Tint(false) end end)
        thumb:SetScript("OnMouseDown", function(self, mouse)
            if mouse ~= "LeftButton" then return end
            local _, cy = GetCursorPosition()
            self.dragging = { y = cy / self:GetEffectiveScale(), start = sf:GetVerticalScroll() }
            self:SetScript("OnUpdate", function(me)
                local _, ny = GetCursorPosition()
                local range = scrollBar:GetHeight() - (scrollBar.thumbH or 24)
                local maxScroll = child:GetHeight() - sf:GetHeight()
                if range <= 0 or maxScroll <= 0 then return end
                local moved = me.dragging.y - ny / me:GetEffectiveScale()
                sf:SetVerticalScroll(math.min(maxScroll, math.max(0, me.dragging.start + moved * maxScroll / range)))
                updateScrollBar()
            end)
        end)
        thumb:SetScript("OnMouseUp", function(self)
            self.dragging = nil
            self:SetScript("OnUpdate", nil)
            if not self:IsMouseOver() then scrollBar:Tint(false) end
        end)
        scrollBar:SetScript("OnMouseDown", function(_, mouse)
            if mouse ~= "LeftButton" then return end
            local _, cy = GetCursorPosition()
            cy = cy / scrollBar:GetEffectiveScale()
            local page = sf:GetHeight() * 0.85
            local maxScroll = math.max(0, child:GetHeight() - sf:GetHeight())
            if cy > thumb:GetTop() then
                sf:SetVerticalScroll(math.max(0, sf:GetVerticalScroll() - page))
            elseif cy < thumb:GetBottom() then
                sf:SetVerticalScroll(math.min(maxScroll, sf:GetVerticalScroll() + page))
            end
            updateScrollBar()
        end)
        scrollBar:SetScript("OnMouseWheel", function(_, delta) scrollBy(delta) end)
        scrollBar:Hide()

        -- The quest chain, beside the main column.
        local side = CreateFrame("Frame", nil, win)
        win.side = side
        win.sideW = SIDE_W
        side:Hide()
        side.line = side:CreateTexture(nil, "BORDER")
        side.line:SetPoint("TOPLEFT", 0, 0)
        side.line:SetPoint("BOTTOMLEFT", 0, 0)
        side.line:SetWidth(1)
        side.title = side:CreateFontString(nil, "OVERLAY")
        side.title:SetPoint("TOPLEFT", 12, -2)
        side.title:SetJustifyH("LEFT")
        side.count = side:CreateFontString(nil, "OVERLAY")
        side.count:SetPoint("TOPRIGHT", -2, -2)
        side.count:SetJustifyH("RIGHT")
        side.barBg = side:CreateTexture(nil, "ARTWORK")
        side.barBg:SetPoint("TOPLEFT", 12, -22)
        side.barBg:SetPoint("TOPRIGHT", -2, -22)
        side.barBg:SetHeight(5)
        side.barFill = side:CreateTexture(nil, "OVERLAY")
        side.barFill:SetPoint("TOPLEFT", side.barBg, "TOPLEFT", 0, 0)
        side.barFill:SetHeight(5)
        side.sf = CreateFrame("ScrollFrame", nil, side)
        side.sf:SetPoint("TOPLEFT", 12, -36)
        side.sf:SetPoint("BOTTOMRIGHT", -2, 0)
        side.child = CreateFrame("Frame", nil, side.sf)
        side.child:SetSize(SIDE_W - 30, 1)
        side.sf:SetScrollChild(side.child)
        side.sf:EnableMouseWheel(true)
        side.sf:SetScript("OnMouseWheel", function(self, delta)
            local maxScroll = math.max(0, side.child:GetHeight() - self:GetHeight())
            self:SetVerticalScroll(math.min(maxScroll, math.max(0, self:GetVerticalScroll() - delta * 40)))
        end)

        local foot = win:CreateTexture(nil, "BORDER")
        foot:SetHeight(1)
        win.foot = foot
        win.go = makeDetailButton(win, L.QT_D_GO, 80, "primary")
        win.go:SetScript("OnClick", function()
            if current then goThere(current, win.mode, win.title:GetText()) end
        end)
        win.go.tipFn = function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(self:GetText() or L.QT_D_GO, 1, 1, 1)
            if self:IsEnabled() then
                GameTooltip:AddLine(win.mode == "giver" and L.QT_CLICK_GO_GIVER or L.QT_CLICK_GO, 0.4, 1, 0.4, true)
            else
                GameTooltip:AddLine(L.QT_D_ALREADY_DONE_NOTE, C.done[1], C.done[2], C.done[3], true)
            end
            GameTooltip:Show()
        end

        win.map = makeDetailButton(win, L.QT_D_MAP, 80, "secondary")
        win.map:SetScript("OnClick", function()
            if current and win.inLog then showInLog(current) end
        end)
        win.map.tipFn = function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(L.QT_D_MAP, 1, 1, 1)
            if not win.inLog then
                GameTooltip:AddLine(L.QT_D_NOT_TAKEN, C.dim[1], C.dim[2], C.dim[3], true)
            elseif InCombatLockdown() then
                GameTooltip:AddLine(L.QC_COMBAT, C.warn[1], C.warn[2], C.warn[3], true)
            else
                GameTooltip:AddLine(L.QT_CLICK_MAP, 0.4, 1, 0.4, true)
            end
            GameTooltip:Show()
        end

        win.link = makeDetailButton(win, L.QT_D_LINK, 80, "secondary")
        win.link:SetScript("OnClick", function()
            if current then linkQuest(current, win.title:GetText()) end
        end)
        win.link.tipFn = function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(L.QT_D_LINK, 1, 1, 1)
            GameTooltip:AddLine(L.QT_CLICK_LINK, 0.4, 1, 0.4, true)
            GameTooltip:Show()
        end

        win.abandon = makeDetailButton(win, L.QT_D_ABANDON, 80, "danger")
        win.abandon:SetScript("OnClick", function()
            if current and win.inLog then C.abandonQuest(current) end
        end)
        win.abandon.tipFn = function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(L.QT_ABANDON_TIP, 1, 0.5, 0.4)
            local title = win.title and win.title:GetText()
            if title and title ~= "" then
                GameTooltip:AddLine(title, 1, 1, 1, true)
            end
            if not win.inLog then
                GameTooltip:AddLine(L.QT_D_NOT_TAKEN, C.dim[1], C.dim[2], C.dim[3], true)
            elseif InCombatLockdown() then
                GameTooltip:AddLine(L.QC_COMBAT, C.warn[1], C.warn[2], C.warn[3], true)
            end
            GameTooltip:Show()
        end

        win:SetScript("OnShow", function(self)
            self:RegisterEvent("QUEST_LOG_UPDATE")
            self:RegisterEvent("PLAYER_REGEN_DISABLED")
            self:RegisterEvent("PLAYER_REGEN_ENABLED")
            self:RegisterEvent("GROUP_ROSTER_UPDATE") -- (the Share button)
        end)
        win:SetScript("OnHide", function(self)
            self:UnregisterAllEvents()
            current = nil
            self.timedQuest = nil
        end)
        win:SetScript("OnUpdate", function(self, elapsed)
            if not self.timedQuest then return end
            self.timerElapsed = (self.timerElapsed or 0) + elapsed
            if self.timerElapsed < 0.25 then return end
            self.timerElapsed = 0
            local l, tot = C.timeLeft(self.timedQuest)
            if l and l > 0 then
                local col = C.timerColor(l, tot)
                local colored = ("|cff%02x%02x%02x%s|r"):format(math.floor(col[1] * 255), math.floor(col[2] * 255), math.floor(col[3] * 255), C.timerText(l))
                self.meta:SetText((self.metaBase or "") .. "  ·  " .. colored)
            else
                self.timedQuest = nil
                refresh()
            end
        end)
        win:SetScript("OnEvent", function() refresh() end)
        tinsert(UISpecialFrames, "QuestTrackerProDetailsFrame")
        win:Hide()
        function C.skinDetails()
            if not win then return end
            local hb = hairlineBorder()
            local airy = (C.themeId == "glass" or C.themeId == "minimal")
            C.setBackdrop(win, math.max(airy and 0.45 or 0.84, C.bg[4] or 0.94))
            if win.edgeFrame then
                if not (C.backdrop and C.backdrop.edgeFile) and win.edgeFrame.SetBackdrop then
                    win.edgeFrame:SetBackdrop({ edgeFile = C.dot, edgeSize = 1 })
                    if win.edgeFrame.SetBackdropBorderColor then
                        win.edgeFrame:SetBackdropBorderColor(hb[1], hb[2], hb[3], hb[4])
                    end
                    win.edgeFrame:Show()
                else
                    win.edgeFrame:Hide()
                end
            end
            win.band:SetColorTexture(C.band[1], C.band[2], C.band[3], math.max(airy and 0.62 or 0.86, C.band[4] or 0.94))
            win.line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], math.max(0.50, C.headerLineAlpha or 0.50))
            win.foot:SetColorTexture(hb[1], hb[2], hb[3], hb[4] * 0.75)
            if win.topFade and CreateColor then
                win.topFade:SetColorTexture(1, 1, 1, 1)
                if win.topFade.SetGradient then
                    win.topFade:SetGradient("VERTICAL", CreateColor(C.bg[1], C.bg[2], C.bg[3], 0), CreateColor(C.bg[1], C.bg[2], C.bg[3], 0.82))
                else
                    win.topFade:SetColorTexture(C.bg[1], C.bg[2], C.bg[3], 0.25)
                end
            end
            if win.botFade and CreateColor then
                win.botFade:SetColorTexture(1, 1, 1, 1)
                if win.botFade.SetGradient then
                    win.botFade:SetGradient("VERTICAL", CreateColor(C.bg[1], C.bg[2], C.bg[3], 0.84), CreateColor(C.bg[1], C.bg[2], C.bg[3], 0))
                else
                    win.botFade:SetColorTexture(C.bg[1], C.bg[2], C.bg[3], 0.28)
                end
            end
            win.title:SetFontObject(C.dfont.title)
            local pc = proseColor()
            win.meta:SetFontObject(C.dfont.small)
            win.meta:SetTextColor(pc[1], pc[2], pc[3])
            if win.statusPill and win.statusPill.label then
                win.statusPill.label:SetFontObject(C.dfont.small)
            end
            win.close:Paint()
            win.share:Paint()
            scrollBar:Tint(scrollBar.thumb and (scrollBar.thumb:IsMouseOver() or scrollBar.thumb.dragging))
            win.go:Paint()
            win.map:Paint()
            win.link:Paint()
            win.abandon:Paint()
            local ib = C.itemBorder or C.border
            for _, b in ipairs(rows) do
                if b.hl then b.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4]) end
                if b.iconBrd then b.iconBrd:SetColorTexture(ib[1], ib[2], ib[3], ib[4] or 0.9) end
            end
            for _, b in ipairs(win.chainRows or {}) do
                if b.hl then b.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4]) end
            end
            updateLayout()
            if win:IsShown() then refresh() end
        end
        C.skinDetails()
    end

    -- Opens the window on a quest; the same quest again closes it. nil: just repaint (rewards loaded).
    function showDetails(id)
        if id == nil then
            refresh()
            return
        end
        if not win then build() end
        if win:IsShown() and current == id then
            win:Hide()
            return
        end
        current = id
        place()
        win:Show()
        C.besideOtherWindow(win, _G.WhoWonThatLootBook) -- (a hidden window may not know its edges yet)
        sf:SetVerticalScroll(0)
        refresh()
    end
end
C.setupDetails()

---------------------------------------------------------------------------
-- Tracker lines
---------------------------------------------------------------------------

local function lineEnter(self)
    C.hideCard()
    -- Blizzard theme: a quest's title turns white under the mouse, as in the game's tracker.
    if C.hoverWhite and self.head and self.text then self.text:SetTextColor(1, 1, 1) end
    if self.section then
        -- Brightened to the text colour (the title colour may be a dark class colour).
        if self.mark and self.mark:IsShown() then
            self.mark:SetVertexColor(C.text[1], C.text[2], C.text[3])
        end
        if self.right and self.right:IsShown() then
            self.right:SetTextColor(C.text[1], C.text[2], C.text[3])
        end
        if self.section == "weekly" then
            local label = C.weeklyResetLabel(C.weeklyResetSeconds())
            if label then
                local side = C.tipSideFor(self)
                GameTooltip:SetOwner(self, side == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
                GameTooltip:SetText(L.QT_WEEKLY_HEAD, 1, 0.82, 0)
                local fmt = self.weeklyDone and L.QT_WEEKLY_TIP_NEXT or L.QT_WEEKLY_TIP_LEFT
                GameTooltip:AddLine(fmt:format(label), 1, 1, 1)
                GameTooltip:Show()
            end
        end
        return
    end
    local side = C.tipSideFor(self)
    local anchor = side == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT"
    if self.kind == "next" and self.nextZone then
        local z = self.nextZone
        GameTooltip:SetOwner(self, anchor)
        GameTooltip:SetText(z.name, C.done[1], C.done[2], C.done[3])
        GameTooltip:AddLine(L.QT_NEXT_TIP:format(z.count), 0.9, 0.9, 0.9, true)
        for i = 1, math.min(8, #z.quests) do
            local q = z.quests[i]
            local c = { difficultyRGB(q.level) }
            GameTooltip:AddLine(("[%s] %s"):format(tostring(q.level or "?"), field(QDB.Quest, q.id, "name") or ("#" .. q.id)),
                c[1], c[2], c[3])
        end
        if #z.quests > 8 then GameTooltip:AddLine("...", 0.7, 0.7, 0.7) end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.QT_NEXT_CLICK:format(z.hub.label), 0.4, 1, 0.4)
        GameTooltip:Show()
        return
    end
    if self.kind == "hearth" and self.hearth then
        local h = self.hearth
        GameTooltip:SetOwner(self, anchor)
        GameTooltip:SetText(L.QT_HEARTH:format(h.name), C.done[1], C.done[2], C.done[3])
        for _, q in ipairs(h.quests) do GameTooltip:AddLine("- " .. q.title, 0.9, 0.9, 0.9, true) end
        if h.xp > 0 then GameTooltip:AddLine(L.QT_D_XP:format(h.xp), 0.7, 0.7, 0.7) end
        if h.levelUp then GameTooltip:AddLine(L.QT_HEARTH_LEVEL, C.done[1], C.done[2], C.done[3]) end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.QT_HEARTH_TIP, C.info[1], C.info[2], C.info[3], true)
        GameTooltip:Show()
        return
    end
    if self.kind == "turnin" and self.advice then
        local a = self.advice
        GameTooltip:SetOwner(self, anchor)
        GameTooltip:SetText(L.QT_TURNIN_AT:format(a.name or "?"), C.done[1], C.done[2], C.done[3])
        for _, q in ipairs(a.quests) do GameTooltip:AddLine("- " .. q.title, 0.9, 0.9, 0.9, true) end
        if a.xp > 0 then GameTooltip:AddLine(L.QT_D_XP:format(a.xp), 0.7, 0.7, 0.7) end
        GameTooltip:AddLine(" ")
        for _, r in ipairs(a.reasons) do GameTooltip:AddLine(r, C.info[1], C.info[2], C.info[3], true) end
        if #a.next > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(L.QT_TURNIN_NEXT_TIP, C.purple[1], C.purple[2], C.purple[3])
            for _, id in ipairs(a.next) do
                GameTooltip:AddLine("- " .. (field(QDB.Quest, id, "name") or ("#" .. id)), 0.9, 0.9, 0.9, true)
            end
        end
        if #a.later > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(L.QT_TURNIN_LATER_TIP, C.warn[1], C.warn[2], C.warn[3])
            for _, id in ipairs(a.later) do
                local ql = field(QDB.Quest, id, "questLevel") or 0
                GameTooltip:AddLine("- " .. (field(QDB.Quest, id, "name") or ("#" .. id)) .. "  |cff8f949e("
                    .. readyAt(ql) .. ")|r", 0.9, 0.9, 0.9, true)
            end
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.QT_CLICK_TURNIN, 0.4, 1, 0.4)
        GameTooltip:Show()
        return
    end
    if self.kind == "drop" and self.dropItem then
        GameTooltip:SetOwner(self, anchor)
        GameTooltip:SetItemByID(self.dropItem)
        C.addItemSourceTooltip(GameTooltip, self.dropItem)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.QT_SRC_CLICK, 0.4, 1, 0.4)
        local boss = C.itemBossSources(self.dropItem)
        if boss and C.wwtCanOpen() then
            GameTooltip:AddLine(L.QT_SRC_CLICK_WWT:format(boss[1].name), 0.4, 1, 0.4)
        end
        GameTooltip:AddLine(L.QT_SRC_CLICK_DETAILS, 0.4, 1, 0.4)
        GameTooltip:Show()
        return
    end
    if self.kind == "route" and self.route then
        GameTooltip:SetOwner(self, anchor)
        GameTooltip:SetText(self.route.item or "?", 1, 0.82, 0)
        GameTooltip:AddLine(L.QT_WEEKLY_ROUTE_TIP:format(self.route.boss or "?", self.route.dungeon or "?"), 1, 1, 1, true)
        GameTooltip:AddLine(L.QT_WEEKLY_ROUTE_CLICK, 0.4, 1, 0.4)
        GameTooltip:Show()
        return
    end
    if self.kind == "wwt_wish" and self.wwtWish then
        local w = self.wwtWish
        GameTooltip:SetOwner(self, anchor)
        GameTooltip:SetItemByID(w.itemID)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.QT_WWT_WISH_TIP:format(w.bossName or "?"), 1, 0.82, 0, true)
        GameTooltip:AddLine(L.QT_WWT_WISH_CLICK, 0.4, 1, 0.4)
        GameTooltip:Show()
        return
    end
    local id = self.questID
    if not id then return end
    GameTooltip:SetOwner(self, anchor)
    if self.kind == "buy" and self.buy then
        GameTooltip:SetText(self.title or ("#" .. id), 1, 0.82, 0)
        GameTooltip:AddLine(buyText(self.buy), 1, 0.75, 0.3, true)
        local z = questZone(id)
        if z then GameTooltip:AddLine(L.QT_QUEST_IN:format(areaName(z)), 0.7, 0.7, 0.7) end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(self.buy.pick and L.QT_CLICK_SPOT or L.QT_CLICK_VENDOR, 0.4, 1, 0.4)
        GameTooltip:AddLine(L.QT_CLICK_LINK, 0.4, 1, 0.4)
        GameTooltip:Show()
        return
    end
    GameTooltip:SetText(self.title or field(QDB.Quest, id, "name") or ("#" .. id), 1, 0.82, 0)
    local z = questZone(id)
    if z then GameTooltip:AddLine(areaName(z), 0.7, 0.7, 0.7) end
    -- A step of a key chain (Onyxia attunement, Tier 0.5): the icon beside its name says which.
    local fc = C.chainGroup(id)
    if fc and fc.tip then
        local line = fc.step and ("%s  %d/%d"):format(fc.tip, fc.step, fc.total) or fc.tip
        GameTooltip:AddLine(line, C.purple[1], C.purple[2], C.purple[3])
    end
    if self.take then
        local t = self.take
        local entry = journalQuest(id)
        local pickup = entry and journalText(id, entry, "pickup")
        if t.inside then GameTooltip:AddLine(L.QT_TAKE_IN_DUNGEON, C.purple[1], C.purple[2], C.purple[3], true) end
        if pickup then GameTooltip:AddLine(L.QT_PICKUP:format(pickup), 1, 1, 1, true) end
        if t.leads then GameTooltip:AddLine(L.QT_LEADS_TO:format(t.leads), C.info[1], C.info[2], C.info[3], true) end
        if t.loot then GameTooltip:AddLine(t.loot, 1, 0.82, 0, true) end
        if t.pickup then
            GameTooltip:AddLine(L.QT_PICKUP_FROM:format(t.giver or "?"), 1, 1, 1, true)
            local text = field(QDB.Quest, id, "objectivesText")
            if type(text) == "table" and text[1] then GameTooltip:AddLine(text[1], 0.9, 0.9, 0.9, true) end
        end
        GameTooltip:AddLine(" ")
        local how = (t.here and t.loot and L.QT_CLICK_JOURNAL_OPEN) or (t.inside and not t.here and L.QT_CLICK_ENTRANCE)
            or L.QT_CLICK_TAKE
        GameTooltip:AddLine(how, 0.4, 1, 0.4)
        if t.pickup then GameTooltip:AddLine(L.QT_PICKUP_RCLICK, 0.4, 1, 0.4) end
        GameTooltip:AddLine(L.QT_CLICK_LINK, 0.4, 1, 0.4)
        GameTooltip:Show()
        return
    end
    if self.kind ~= "avail" then
        if C_QuestLog.IsFailed and C_QuestLog.IsFailed(id) then
            GameTooltip:AddLine(FAILED or "Failed", C.warn[1], C.warn[2], C.warn[3])
        else
            local left, total = C.timeLeft(id)
            if left then
                local col = C.timerColor(left, total)
                GameTooltip:AddLine(C.timerText(left), col[1], col[2], col[3])
            end
        end
    end
    for _, w in ipairs(C.worth(id)) do GameTooltip:AddLine(w[1], w[2][1], w[2][2], w[2][3], true) end
    local text = field(QDB.Quest, id, "objectivesText")
    if type(text) == "table" and text[1] then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(text[1], 0.9, 0.9, 0.9, true)
    end
    C.addPartyTooltip(GameTooltip, id)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(L.QT_CLICK_DETAILS, 0.4, 1, 0.4)
    GameTooltip:AddLine(self.kind == "avail" and L.QT_CLICK_GO_GIVER or L.QT_CLICK_GO, 0.4, 1, 0.4)
    if self.kind ~= "avail" then
        GameTooltip:AddLine(L.QT_CLICK_MAP, 0.4, 1, 0.4)
        GameTooltip:AddLine(L.QT_CLICK_SHARE, 0.4, 1, 0.4)
    end
    local entry = journalQuest(id)
    if entry and entry.dungeon then GameTooltip:AddLine(L.QT_CLICK_JOURNAL, 0.4, 1, 0.4) end
    GameTooltip:AddLine(L.QT_CLICK_LINK, 0.4, 1, 0.4)
    GameTooltip:Show()
    -- The upgrade it leads to, in a small card beside the tooltip.
    local u, r, from = C.bestFor(id)
    if u then C.showCard(GameTooltip, u, r, from ~= id and from or nil, side) end
end

local function lineClick(self, mouse)
    if self.section then
        local s = settings()
        local prevH = frame and frame:GetHeight() or HEADER_H
        if IsShiftKeyDown() and C.renderedSections and #C.renderedSections > 0 then
            local anyOpen = false
            for _, k in ipairs(C.renderedSections) do
                if not s.closed[k] then
                    anyOpen = true
                    break
                end
            end
            for _, k in ipairs(C.renderedSections) do
                s.closed[k] = anyOpen and true or nil
            end
            C.pendingFold = { kind = "section", fromH = prevH }
        else
            s.closed[self.section] = not s.closed[self.section]
            C.pendingFold = { kind = "section", key = self.section, fromH = prevH,
                closing = s.closed[self.section] and true or false }
        end
        queueRender(true)
        return
    end
    if self.kind == "hearth" then return end -- (the Hearthstone is the player's own click: a protected action)
    if self.kind == "next" and self.nextZone then
        local h = self.nextZone.hub
        C.waypoint(h.map, h.x, h.y, h.label .. " - " .. self.nextZone.name)
        ns.say(L.QT_GO_POINT:format(h.label .. " (" .. self.nextZone.name .. ")"))
        return
    end
    if self.kind == "turnin" and self.advice then
        local a = self.advice
        pointTo(a.point.area, a.point.x, a.point.y, (a.name or "?") .. " - " .. L.QT_TURNIN)
        ns.say(L.QT_GO_SET:format(a.name or "?", areaName(canon(a.point.area)), a.point.x, a.point.y))
        return
    end
    if self.kind == "drop" and self.dropItem then
        local boss = C.itemBossSources(self.dropItem)
        if IsShiftKeyDown() then
            linkQuest(self.questID, self.title)
        elseif IsControlKeyDown() and boss and C.openBossInWWT(boss[1]) then
            return
        elseif mouse == "RightButton" then
            showDetails(self.questID)
        else
            C.goItemSource(self.dropItem)
        end
        return
    end
    if self.kind == "route" and self.route and mouse ~= "RightButton" and not IsShiftKeyDown() then
        C.goDungeon(self.route.dungeon, self.route.boss)
        return
    end
    if self.kind == "wwt_wish" and self.wwtWish then
        local wwt = _G.WhoWonThatAPI
        if type(wwt) == "table" and type(wwt.OpenDungeon) == "function" then
            pcall(wwt.OpenDungeon, self.wwtWish.dungeonKey or self.wwtWish.dungeonName)
        end
        return
    end
    local id = self.questID
    if not id then return end
    -- A dungeon quest still to be taken: where to get it.
    if self.take and mouse ~= "RightButton" and not IsShiftKeyDown() and not IsControlKeyDown() then
        -- Inside the dungeon already, a drop is looted here: its journal page tells from whom.
        if self.take.here and self.take.loot then
            if not openJournal(id) then showDetails(id) end
        else
            C.goTake(self.take)
        end
        return
    end
    if mouse == "RightButton" and IsControlKeyDown() then
        if self.kind ~= "avail" then C.shareQuest(id) end
    elseif IsShiftKeyDown() then
        linkQuest(id, self.title)
    elseif self.kind == "buy" and self.buy then
        local v = self.buy.vendor
        pointTo(v.area, v.x, v.y, v.name .. " - " .. self.buy.name)
    elseif IsControlKeyDown() then
        openJournal(id)
    elseif mouse == "RightButton" then
        if self.kind ~= "avail" then showInLog(id) else showDetails(id) end
    elseif IsAltKeyDown() then
        if self.kind == "avail" then
            if not journalWaypoint(journalStartPoint(id), self.title) then goThere(id, "giver", self.title) end
        else
            local complete = C_QuestLog.IsComplete(id)
            local entry = journalQuest(id)
            if complete or not (entry and journalWaypoint(entry.q.objectiveMap, self.title)) then
                goThere(id, complete and "turnin" or "objective", self.title)
            end
        end
    else
        showDetails(id)
    end
end

local function acquire()
    -- `used` only counts lines that exist: a build cut short (the game's "script ran too long") must not leave
    -- it ahead of `lines`, or every later pass crashes on lines[i]:Hide().
    local n = used + 1
    local l = lines[n]
    if not l then
        l = CreateFrame("Button", nil, content)
        l:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        l.hl = l:CreateTexture(nil, "HIGHLIGHT")
        l.hl:SetPoint("TOPLEFT", -2, 1)
        l.hl:SetPoint("BOTTOMRIGHT", 2, -1)
        l.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
        -- Lights up softly while a quest mob of this quest is spotted (C.spotGlow).
        l.spot = l:CreateTexture(nil, "BACKGROUND", nil, 1)
        l.spot:SetPoint("TOPLEFT", -2, 1)
        l.spot:SetPoint("BOTTOMRIGHT", 2, -1)
        l.spot:Hide()
        l.chipBg = l:CreateTexture(nil, "BACKGROUND")
        l.chip = l:CreateFontString(nil, "OVERLAY", FONT_TEXT)
        l.chip:SetJustifyH("CENTER")
        l.mark = l:CreateTexture(nil, "ARTWORK")
        l.text = l:CreateFontString(nil, "OVERLAY", FONT_TEXT)
        l.text:SetJustifyH("LEFT")
        l.text:SetJustifyV("TOP")
        l.right = l:CreateFontString(nil, "OVERLAY", FONT_TEXT)
        l.right:SetJustifyH("RIGHT")
        -- The X at the right of a quest's title: abandon it (the game asks first).
        local x = CreateFrame("Button", nil, l)
        x:SetSize(C.abandonW, C.abandonW)
        x:SetPoint("TOPRIGHT", 0, 0)
        x.icon = x:CreateTexture(nil, "ARTWORK")
        x.icon:SetAllPoints()
        x.icon:SetTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
        x.icon:SetAlpha(0.45)
        x:SetScript("OnEnter", function(self)
            C.hideCard()
            self.icon:SetAlpha(1)
            local p = self:GetParent()
            GameTooltip:SetOwner(self, C.tipSideFor(self) == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
            GameTooltip:SetText(L.QT_ABANDON_TIP, 1, 0.5, 0.4)
            if p and p.title and p.title ~= "" then
                GameTooltip:AddLine(p.title, 1, 1, 1, true)
            end
            GameTooltip:Show()
        end)
        x:SetScript("OnLeave", function(self)
            self.icon:SetAlpha(0.45)
            GameTooltip:Hide()
        end)
        x:SetScript("OnClick", function(self) C.abandonQuest(self:GetParent().questID) end)
        l.abandon = x
        l.right:SetWordWrap(false)
        l.barBg = l:CreateTexture(nil, "BACKGROUND")
        l.barBg:SetColorTexture(C.barBg[1], C.barBg[2], C.barBg[3], C.barBg[4])
        l.bar = l:CreateTexture(nil, "ARTWORK")
        l.rule = l:CreateTexture(nil, "BACKGROUND")
        l.rule:SetColorTexture(C.rule[1], C.rule[2], C.rule[3], C.rule[4])
        l.rule:SetHeight(1)
        l:SetScript("OnClick", lineClick)
        l:SetScript("OnEnter", lineEnter)
        l:SetScript("OnLeave", function(self)
            if self.head and self.textColor and C.hoverWhite then
                local tc = self.textColor
                self.text:SetTextColor(tc[1], tc[2], tc[3])
            end
            if self.section then
                if self.mark and self.mark:IsShown() then
                    self.mark:SetVertexColor(C.accent[1], C.accent[2], C.accent[3])
                end
                if self.right and self.right:IsShown() then
                    local rc = self.rightColor or C.dim
                    self.right:SetTextColor(rc[1], rc[2], rc[3])
                end
            end
            C.hideTips()
        end)
        lines[n] = l
    end
    used = n
    l:SetAlpha(1)
    l.kind, l.questID, l.section, l.title, l.buy, l.advice, l.wwtWish, l.dropItem = nil, nil, nil, nil, nil, nil, nil, nil
    l.take, l.head, l.rightColor, l.weeklyDone = nil, nil, nil, nil
    l.spot:Hide()
    l.chip:Hide()
    l.chipBg:Hide()
    l.mark:Hide()
    l.right:Hide()
    l.abandon:Hide()
    l.barBg:Hide()
    l.bar:Hide()
    l.rule:Hide()
    if l.barEdge then l.barEdge:Hide() end
    if l.spark then l.spark:Hide() end
    if l.caps then for i = 1, 4 do l.caps[i]:Hide() end end
    if l.strike then l.strike:Hide() end
    if l.sband then l.sband:Hide() end
    if l.face then l.face:Hide() end
    l:Show()
    return l
end

-- Adds one line at y (from the top of the content) and returns the y below it, and the line.
-- color: { r, g, b }. o (optional): chip = level text + chipColor; icon (+ iconSize, iconColor, rotate) in the
-- mark column; right = text at the right edge (+ rightColor); bar = progress 0-1 (+ barColor); rule = a divider
-- below; flat = no hover highlight; npc = the NPC's face at the left (FACE_SIZE).
local FACE_SIZE = 30
-- Quest cards: each quest of the log sits on a card of its own (the theme's C.card), so it is clear where one quest
-- ends and the next begins. Lines added while a card is open (C.cardTop) are inset into it. All on C: the main
-- chunk has no locals to spare, and render() is near Lua 5.1's 60 upvalues.
C.CARD_IN = 4
C.lay = C.lay or { questGap = 5, cardTop = 4, cardBottom = 3 }
C.qcards, C.usedQC = {}, 0

function C.resetQuestCards()
    for i = 1, C.usedQC do ns.Theme.HideCard(C.qcards[i]) end
    C.usedQC, C.cardTop = 0, nil
end

-- stripe (optional): the colour of the strip at the card's left (the quest's level colour).
function C.cardBegin(y, stripe)
    C.cardTop, C.cardStripe = y, stripe
    return y + C.lay.cardTop
end

-- Closes the open card at y (as addLine returned it); tint colours its border (a quest ready to turn in).
function C.cardEnd(y, tint)
    local top = C.cardTop
    if not top then return y end
    local bottom = y - LINE_GAP + C.lay.cardBottom
    C.usedQC = C.usedQC + 1
    local c = C.qcards[C.usedQC]
    if not c then
        c = ns.Theme.MakeCard(content)
        C.qcards[C.usedQC] = c
    end
    ns.Theme.PaintCard(c, content, 0, top, WIDTH - 2 * PAD, bottom - top, C.card, tint, C.cardStripe)
    C.cardTop, C.cardStripe = nil, nil
    return bottom
end

-- An unfinished objective's look: a dot in the accent colour, or the game's own grey "-" (Blizzard theme).
function C.objectiveOpts(bar)
    if C.objNub then
        return { icon = C.dot, iconAtlas = C.objNub, iconSize = 10, iconColor = C.objective, bar = bar,
            iconH = C.objDash and 2 or nil, iconSizeFallback = 6 }
    end
    if C.objDash then
        return { icon = C.dot, iconSize = 6, iconH = 2, iconColor = C.objective, bar = bar }
    end
    local b = C.bullet
    if b and b.tex then
        return { icon = b.tex, iconSize = b.size or 8, iconColor = b.color or C.accent, bar = bar, rotate = b.rotate }
    end
    return { icon = C.dot, iconSize = 5, iconColor = C.accent, bar = bar }
end

-- One half-circle end of a pill bar (Media\Dot cut in half), at x / y from the line's top left.
function C.barCap(l, t, side, x, y, r, bh, color, alpha)
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", l, "TOPLEFT", x, y)
    t:SetSize(r, bh)
    if side == "L" then t:SetTexCoord(0, 0.5, 0, 1) else t:SetTexCoord(0.5, 1, 0, 1) end
    t:SetVertexColor(color[1], color[2], color[3], alpha)
    t:Show()
end

local function addLine(y, x, text, font, color, o)
    o = o or C.none
    local l = acquire()
    local inCard = C.cardTop and C.CARD_IN or 0
    local padR = o.rightPad or inCard
    x = x + inCard
    local w = WIDTH - 2 * PAD - x - padR
    local fo = _G[font]
    local size = fo and select(2, fo:GetFont()) or 12
    local tx = 0
    if o.npc then
        if not l.face then
            l.face = makePortrait(l, FACE_SIZE)
            l.face:SetPoint("TOPLEFT", 0, 0)
            l.face:EnableMouse(false)
        end
        setPortrait(l.face, o.npc)
        l.face:Show()
        tx = FACE_SIZE + 7
    elseif o.chip and C.levelInTitle then
        -- "[26] Title", the level in its colour, as the game's quest log writes it.
        local c = o.chipColor or C.text
        text = ("|cff%02x%02x%02x[%s]|r %s"):format(math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5),
            math.floor(c[3] * 255 + 0.5), o.chip, text)
    elseif o.chip then
        local c = o.chipColor or C.text
        l.chip:SetFontObject(FONT_TEXT)
        l.chip:SetText(o.chip)
        l.chip:SetTextColor(c[1], c[2], c[3])
        l.chip:ClearAllPoints()
        l.chip:SetPoint("TOPLEFT", 0, -1)
        l.chip:SetWidth(C.chipW)
        l.chipBg:ClearAllPoints()
        l.chipBg:SetPoint("TOPLEFT", l.chip, "TOPLEFT", 0, 2)
        l.chipBg:SetPoint("BOTTOMRIGHT", l.chip, "BOTTOMRIGHT", 0, -2)
        -- On a card the level's colour is the card's strip: the number alone, no box.
        l.chipBg:SetColorTexture(c[1], c[2], c[3], C.cardTop and 0 or 0.16)
        l.chip:Show()
        l.chipBg:Show()
        tx = C.chipW + 4
    elseif o.icon then
        local s = o.iconSize or math.floor(size * 0.95)
        local c = o.iconColor or { 1, 1, 1 }
        l.mark:SetTexCoord(0, 1, 0, 1)
        if o.iconAtlas and ns.Theme.SetAtlasSafe(l.mark, o.iconAtlas) then
            -- The game's own art, in its own colours.
            l.mark:SetSize(s, s)
            l.mark:SetVertexColor(1, 1, 1)
        else
            if o.iconAtlas then s = o.iconSizeFallback or s end
            l.mark:SetTexture(o.icon)
            l.mark:SetSize(s, o.iconH or s)
            l.mark:SetVertexColor(c[1], c[2], c[3])
        end
        if l.mark.SetRotation then l.mark:SetRotation(o.rotate or 0) end
        l.mark:ClearAllPoints()
        l.mark:SetPoint("CENTER", l, "TOPLEFT", C.markW / 2 - 1, -math.floor(size / 2) - 1)
        l.mark:Show()
        tx = C.markW
    end
    local rw = 0
    if o.abandon then
        -- Centred on the title's first line.
        l.abandon:ClearAllPoints()
        l.abandon:SetPoint("TOPRIGHT", 0, -math.max(0, math.floor((size - C.abandonW) / 2 + 0.5)))
        l.abandon:Show()
        rw = C.abandonW + 6
    end
    -- The right-hand note is in the smaller text font: dropped onto the title's baseline.
    local rfo = _G[FONT_TEXT]
    local rsize = rfo and select(2, rfo:GetFont()) or size
    l.right:ClearAllPoints()
    l.right:SetPoint("TOPRIGHT", -rw, -math.max(0, size - rsize))
    if o.right then
        local c = o.rightColor or C.dim
        l.rightColor = c
        l.right:SetFontObject(FONT_TEXT)
        l.right:SetText(o.right)
        l.right:SetTextColor(c[1], c[2], c[3])
        l.right:Show()
        rw = rw + math.ceil(l.right:GetStringWidth()) + 8
    end
    local c = color or C.text
    l.text:SetFontObject(font)
    l.text:ClearAllPoints()
    if o.center then
        -- In the middle of the line: as far in from both sides as the wider one.
        local inset = math.max(tx, rw)
        l.text:SetPoint("TOPLEFT", inset, 0)
        l.text:SetWidth(math.max(40, w - 2 * inset))
        l.text:SetJustifyH("CENTER")
    else
        l.text:SetPoint("TOPLEFT", tx, 0)
        l.text:SetWidth(math.max(40, w - tx - rw))
        l.text:SetJustifyH("LEFT")
    end
    l.text:SetText(text)
    l.text:SetTextColor(c[1], c[2], c[3])
    local h = math.max(math.ceil(l.text:GetStringHeight()), size, o.npc and FACE_SIZE or 0)
    if o.strike then
        -- A finished objective crossed out, as wide as its text.
        if not l.strike then l.strike = l:CreateTexture(nil, "OVERLAY") end
        l.strike:ClearAllPoints()
        l.strike:SetPoint("LEFT", l.text, "TOPLEFT", 0, -math.floor(size / 2) - 1)
        l.strike:SetSize(math.min(math.ceil(l.text:GetStringWidth()), math.max(40, w - tx - rw)), 1)
        l.strike:SetColorTexture(c[1], c[2], c[3], 0.75)
        l.strike:Show()
    end
    if o.bar then
        local bw = o.barW or (w - tx)
        -- On a card the bar is thin and close under its text: the gap between quests stays the larger one.
        local slim = inCard > 0 and not o.barH
        -- The theme's bar (C.bar: style, height); a bar with its own height and colours keeps them flat.
        local look = (o.barH or o.barColor or o.barTrack) and C.none or C.bar
        local bh = o.barH or (look and look.h) or (slim and 2 or 3)
        -- The track: the bar's own hue, lighter (o.barTrack), else the neutral one.
        local tc = o.barTrack or C.barBg
        local gap = slim and 2 or 3
        if not l.barEdge then
            l.barEdge = l:CreateTexture(nil, "BACKGROUND", nil, -1)
        end
        l.barBg:ClearAllPoints()
        l.barBg:SetPoint("TOPLEFT", tx, -(h + gap))
        l.barBg:SetSize(bw, bh)
        l.barEdge:ClearAllPoints()
        l.barEdge:SetPoint("TOPLEFT", l.barBg, "TOPLEFT", -1, 1)
        l.barEdge:SetPoint("BOTTOMRIGHT", l.barBg, "BOTTOMRIGHT", 1, -1)
        local bc = o.barColor or C.accent
        local pill = look and look ~= C.none and look.round
        if pill then
            -- A pill: the track and the fill are a flat middle with a half circle (Media\Dot) at each end.
            ns.Theme.StyleBar(l.barBg, l.bar, l.barEdge, { style = "flat", fill = look.fill }, bc, tc)
            if l.barEdge then l.barEdge:Hide() end
            if not l.caps then
                l.caps = {}
                for i = 1, 4 do
                    l.caps[i] = l:CreateTexture(nil, i <= 2 and "BACKGROUND" or "ARTWORK")
                    l.caps[i]:SetTexture(C.dot == nil and "" or "Interface\\AddOns\\QuestTrackerPro\\Media\\Dot")
                end
            end
            local r = bh / 2
            local fc2 = look.fill or bc
            l.barBg:ClearAllPoints()
            l.barBg:SetPoint("TOPLEFT", tx + r, -(h + gap))
            l.barBg:SetSize(math.max(1, bw - bh), bh)
            local cap, cy = C.barCap, -(h + gap)
            cap(l, l.caps[1], "L", tx, cy, r, bh, tc, tc[4] or 1)
            cap(l, l.caps[2], "R", tx + bw - r, cy, r, bh, tc, tc[4] or 1)
            l.barBg:Show()
            local f = math.max(0, math.min(1, o.bar))
            if f > 0 then
                local fw = math.max(bh, bw * f)
                l.bar:ClearAllPoints()
                l.bar:SetPoint("TOPLEFT", l.barBg, "TOPLEFT", 0, 0)
                l.bar:SetSize(math.max(1, fw - bh), bh)
                l.bar:Show()
                cap(l, l.caps[3], "L", tx, cy, r, bh, fc2, 0.95)
                cap(l, l.caps[4], "R", tx + fw - r, cy, r, bh, fc2, 0.95)
                if look.spark then
                    if not l.spark then l.spark = l:CreateTexture(nil, "OVERLAY", nil, 1) end
                    l.spark:SetTexture(look.spark)
                    l.spark:SetVertexColor(1, 1, 1, 0.95)
                    l.spark:SetSize(bh * 2 + 2, bh * 2 + 2)
                    l.spark:ClearAllPoints()
                    l.spark:SetPoint("CENTER", l.caps[4], "RIGHT", 0, 0)
                    l.spark:Show()
                end
            end
        else
        ns.Theme.StyleBar(l.barBg, l.bar, l.barEdge, look ~= C.none and look or nil, bc, tc)
        l.barBg:Show()
        local f = math.max(0, math.min(1, o.bar))
        if f > 0 then
            -- The stat bar art has a rim: the fill sits inside it.
            local inset = look and look.style == "stat" and l.bar.GetAtlas and l.bar:GetAtlas() and 1 or 0
            l.bar:ClearAllPoints()
            l.bar:SetPoint("TOPLEFT", l.barBg, "TOPLEFT", inset, -inset)
            l.bar:SetSize(math.max(1, (bw - 2 * inset) * f), math.max(1, bh - 2 * inset))
            l.bar:Show()
            -- The theme's spark (C.bar.spark): a bright mark where the fill ends.
            if look and look.spark and look ~= C.none then
                if not l.spark then l.spark = l:CreateTexture(nil, "OVERLAY", nil, 1) end
                l.spark:SetTexture(look.spark)
                l.spark:SetVertexColor(1, 1, 1, 0.95)
                l.spark:SetSize(bh * 2 + 2, bh * 2 + 2)
                l.spark:ClearAllPoints()
                l.spark:SetPoint("CENTER", l.bar, "RIGHT", 0, 0)
                l.spark:Show()
            end
        end
        end
        h = h + gap + bh
    end
    if o.rule then
        l.rule:ClearAllPoints()
        l.rule:SetPoint("BOTTOMLEFT", 0, 0)
        l.rule:SetPoint("BOTTOMRIGHT", 0, 0)
        h = h + 4
        -- A section header on the game's own header art (Blizzard theme), else the divider.
        if C.headerArt then
            if not l.sband then l.sband = l:CreateTexture(nil, "BACKGROUND", nil, -2) end
            l.sband:ClearAllPoints()
            l.sband:SetPoint("TOPLEFT", -2, 3)
            l.sband:SetPoint("BOTTOMRIGHT", 2, -1)
            if ns.Theme.SetAtlasSafe(l.sband, C.headerArt) then
                l.sband:Show()
            else
                l.sband:Hide()
                l.rule:Show()
            end
        else
            l.rule:Show()
        end
    end
    l.textColor = c
    l.hl:SetShown(not o.flat)
    l:ClearAllPoints()
    l:SetPoint("TOPLEFT", content, "TOPLEFT", x, -y)
    l:SetSize(w, h)
    return y + h + LINE_GAP, l
end

-- A spotted quest mob (rare spotter): the titles of its quests in the tracker light up softly in the quest's
-- colour for a few seconds, pulsing gently and fading out. Lines are redrawn meanwhile: each frame looks again.
do
local SPOT_GLOW = 8 -- seconds
local glowUntil = {} -- questID -> time
local lootQuests = {} -- questID -> true while an unlooted 100% drop sits on a corpse
local driver
local function glowTick()
    local now, any = GetTime(), false
    for q, untilT in pairs(glowUntil) do
        if now >= untilT then glowUntil[q] = nil else any = true end
    end
    if next(lootQuests) then any = true end
    for i = 1, used do
        local l = lines[i]
        local hasLoot = l.head and lootQuests[l.questID]
        local untilT = l.head and glowUntil[l.questID]
        if hasLoot then
            local a = hasLoot == "subtle"
                and (0.07 + 0.05 * (0.5 + 0.5 * math.sin(now * 3.5)))
                or (0.16 + 0.14 * (0.5 + 0.5 * math.sin(now * 5.5)))
            l.spot:SetColorTexture(1.0, 0.82, 0.12, a)
            l.spot:Show()
        elseif untilT then
            local left = untilT - now
            local fade = math.min(1, left / 1.5, (SPOT_GLOW - left) / 0.3)
            local a = (0.14 + 0.12 * (0.5 + 0.5 * math.sin(now * 5))) * math.max(0, fade)
            local r, g, b = difficultyRGB(type(l.head) == "number" and l.head or nil)
            l.spot:SetColorTexture(r, g, b, a)
            l.spot:Show()
        elseif l.spot:IsShown() then
            l.spot:Hide()
        end
    end
    if not any then driver:SetScript("OnUpdate", nil) end
end
function C.spotGlow(questIDs)
    local untilT = GetTime() + SPOT_GLOW
    for _, q in ipairs(questIDs) do glowUntil[q] = untilT end
    driver = driver or CreateFrame("Frame")
    driver:SetScript("OnUpdate", glowTick)
end
function C.setLootGlow(questMap)
    wipe(lootQuests)
    if type(questMap) == "table" then
        for q, v in pairs(questMap) do
            if v then lootQuests[q] = v end
        end
    end
    if next(lootQuests) or next(glowUntil) then
        driver = driver or CreateFrame("Frame")
        driver:SetScript("OnUpdate", glowTick)
    elseif driver then
        glowTick()
    end
end
end

-- A section header: arrow (down open, right closed), label, count at the right, a divider.
local function addSection(y, key, label, count)
    local closed = settings().closed[key]
    if C.renderedSections then C.renderedSections[#C.renderedSections + 1] = key end
    local name = (label:gsub("%s*%(%%d%)", "")):upper()
    local l
    local sec = C.section
    if sec and sec.style == "flush" then
        -- The theme's own header: its icon (dim when folded), the title flush left, the count in brackets or at the right.
        local title = (label:gsub("%s*%(%%d%)", ""))
        if sec.upper then title = title:upper() end
        local brackets = sec.count == "brackets"
        -- The header's colour: the accent, or the quiet "dim" a theme asks for (a folded one is dimmer still).
        local sc = sec.color == "dim" and C.dim or C.accent
        if closed then sc = { C.dim[1] * 0.7, C.dim[2] * 0.7, C.dim[3] * 0.7 } end
        y, l = addLine(y, 0, brackets and ("%s (%s)"):format(title, tostring(count)) or title,
            (sec.font == "text" and FONT_TEXT) or (sec.font == "head" and FONT_HEAD) or FONT_TITLE, sc, {
            icon = sec.icon, iconSize = sec.iconSize or 12, iconColor = closed and C.dim or C.accent,
            right = (not brackets) and tostring(count) or nil, rule = sec.rule ~= false,
            center = sec.align == "center" })
        l.section = key
        return y + (C.lay.headGap or 1), closed
    end
    y, l = addLine(y, 0, name, FONT_TEXT, C.accent, {
        icon = C.arrow, iconSize = 12, iconColor = C.accent, rotate = closed and 0 or -math.pi / 2,
        right = tostring(count), rule = true, center = true })
    l.section = key
    return y + 1, closed
end

-- The dungeon (its area ID) a quest is done in, or the one its chain leads to (a pre-quest of a dungeon quest);
-- nil for none. Battlegrounds are in the database's dungeons too: not counted.
do
local BATTLEGROUNDS = { [2597] = true, [3277] = true, [3358] = true, [3820] = true, [4384] = true, [4710] = true }
local CHAIN_DEPTH = 15
local questDungeonCache = {}
function C.questDungeon(id)
    local cached = questDungeonCache[id]
    if cached ~= nil then return cached or nil end
    if not zone.ready then return nil end
    local found, cur, seen = false, id, {}
    for _ = 1, CHAIN_DEPTH do
        if not cur or cur <= 0 or seen[cur] then break end
        seen[cur] = true
        local z = field(QDB.Quest, cur, "zoneOrSort")
        local area = type(z) == "number" and z > 0 and canon(z) or nil
        if area and zone.dungeons[area] and not BATTLEGROUNDS[area] then
            found = area
            break
        end
        cur = field(QDB.Quest, cur, "nextQuestInChain")
        if type(cur) ~= "number" then break end
    end
    questDungeonCache[id] = found
    return found or nil
end
end

-- The tracker's sections, in their default order. The player may reorder and hide them (sectionOrder,
-- sectionHidden); an order saved before a section existed gets it at its default place.
C.SECTIONS = { "weekly", "important", "turnin", "missable", "log", "pickup", "next", "dungeons", "tracked", "shop" }

-- Attunements and keys pinned among the important quests (the Onyxia chain is found by C.chainGroup): Attunement to
-- the Core, Blackhand's Command, Seal of Ascension, The Dread Citadel - Naxxramas.
C.ATTUNEMENTS = { [7848] = true, [7761] = true, [4743] = true, [9121] = true, [9122] = true, [9123] = true }
function C.isImportant(id)
    if C.ATTUNEMENTS[id] then return true end
    return C.chainGroup ~= nil and C.chainGroup(id) ~= nil
end

-- Weekly quests at max level: "In Demand - ..." from Pix Xizzix in Booty Bay (neutral: the same for both factions).
-- There are several variants, each sending the player to other dungeons. In the log one is pinned at the top (the
-- "weekly" section) with, under each item still to get, the boss and dungeon it drops in (read from the quest's
-- text; a click points to the dungeon's entrance). Not taken, a reminder to go to Pix; done, the time to the
-- weekly reset, and a notification when it can be taken again.
C.WEEKLY = { [96075] = true, [96076] = true, [96087] = true, [96088] = true }
C.WEEKLY_GIVER_QUEST = 96088 -- any variant: the giver is the same
C.WEEKLY_LEVEL = 60
function C.isWeekly(id, title)
    return C.WEEKLY[id] or (type(title) == "string" and title:find("^In Demand %-") ~= nil) or false
end
function C.weeklyResetSeconds()
    local D = C_DateAndTime
    if D and D.GetSecondsUntilWeeklyReset then
        local ok, sec = pcall(D.GetSecondsUntilWeeklyReset)
        if ok and type(sec) == "number" and sec > 0 then return sec end
    end
    local now = (GetServerTime and GetServerTime()) or (time and time())
    if type(now) ~= "number" or now <= 0 then return nil end
    local region = GetCurrentRegion and GetCurrentRegion() or 1
    -- Epoch 1970-01-01 00:00 UTC was Thursday: Tue 15:00 = +5d 15h, Wed 04:00 = +6d 4h, Wed 23:00 = +6d 23h.
    local anchor = (region == 3 and (6 * 86400 + 4 * 3600))
        or ((region == 2 or region == 4) and (6 * 86400 + 23 * 3600))
        or (5 * 86400 + 15 * 3600)
    local rem = (anchor - now) % 604800
    return rem == 0 and 604800 or rem
end
function C.weeklyTimeText(sec)
    local d, h, m = math.floor(sec / 86400), math.floor(sec % 86400 / 3600), math.floor(sec % 3600 / 60)
    if d > 0 then return ("%dd %dh"):format(d, h) end
    if h > 0 then return ("%dh %dm"):format(h, m) end
    return ("%dm"):format(math.max(m, 1))
end
function C.weeklyResetLabel(sec)
    if type(sec) ~= "number" or sec <= 0 then return nil end
    local text = C.weeklyTimeText(sec)
    local now = (GetServerTime and GetServerTime()) or (time and time())
    if now and date then
        local ok, stamp = pcall(date, "%a %H:%M", now + sec)
        if ok and type(stamp) == "string" and stamp ~= "" then
            text = text .. "  (" .. stamp .. ")"
        end
    end
    return text
end
function C.weeklyShortTime(sec)
    if type(sec) ~= "number" or sec <= 0 then return nil end
    if sec >= 86400 then return ("%dd"):format(math.floor(sec / 86400)) end
    if sec >= 3600 then return ("%dh"):format(math.floor(sec / 3600)) end
    return ("%dm"):format(math.max(math.floor(sec / 60), 1))
end
function C.weeklyTimerColor(sec, isDone)
    if isDone or type(sec) ~= "number" or sec >= 86400 then return C.dim end
    if sec < 3600 then return { 1, 0.3, 0.3 } end
    return C.warn
end
function C.armWeeklyTick(sec)
    if not (C_Timer and C_Timer.After and GetTime) or type(sec) ~= "number" or sec <= 0 then
        C.weeklyTickAt = nil
        return
    end
    local step = sec >= 86400 and 86400 or (sec >= 3600 and 3600 or 60)
    local rem = sec % step
    local wait = math.min((rem > 0 and rem or step) + 1, 3600)
    local now = GetTime()
    local at = now + wait
    if C.weeklyTickAt and C.weeklyTickAt > now and C.weeklyTickAt <= at + 1 then return end
    C.weeklyTickAt = at
    C_Timer.After(wait, function()
        if C.weeklyTickAt ~= at then return end
        C.weeklyTickAt = nil
        if frame and frame:IsShown() and queueRender then queueRender() end
    end)
end

-- "Acquire A from Boss in Dungeon, B from Boss2 in Dungeon2, and C from ..., and bring them to ..." (or "Travel
-- to Dungeon to acquire a A from Boss, ...") as { { item, boss, dungeon } }.
function C.parseWeeklyRoutes(text)
    local out = {}
    if type(text) ~= "string" then return out end
    text = text:gsub("%s+", " ")
    local default = text:match("[Tt]ravel to (.-) to ")
    local body = text:match("^(.-),? and bring ") or text:match("^(.-),? [Bb]ring them") or text
    body = body:gsub("^.-[Aa]cquire ", "")
    local function trim(s)
        s = s and s:gsub("^%s+", ""):gsub("%s+$", "")
        s = s and s:gsub("^[Tt]he ", "")
        return s ~= "" and s or nil
    end
    for part in (body .. ","):gmatch("(.-),") do
        part = part:gsub("^%s*and ", ""):gsub("^%s+", "")
        local item, rest = part:match("^(.-) from (.+)$")
        if item and rest then
            local boss, dungeon = rest:match("^(.-) in (.+)$")
            item = item:gsub("^an? ", "")
            out[#out + 1] = { item = trim(item), boss = trim(boss or rest), dungeon = trim(dungeon) or trim(default) }
        end
    end
    return out
end
-- The routes of a weekly in the log (its text read once while it stays in the log).
function C.weeklyRoutes(e)
    C.weeklyRouteCache = C.weeklyRouteCache or {}
    local cached = C.weeklyRouteCache[e.id]
    if cached then return cached end
    local text
    local idx = e.index or (C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(e.id))
    if idx and GetQuestLogQuestText then
        local ok, _, o = pcall(GetQuestLogQuestText, idx)
        if ok and type(o) == "string" and o ~= "" then text = o end
    end
    if not text then
        local t = field(QDB.Quest, e.id, "objectivesText")
        if type(t) == "table" then text = table.concat(t, " ") elseif type(t) == "string" then text = t end
    end
    local routes = C.parseWeeklyRoutes(text)
    if #routes > 0 then C.weeklyRouteCache[e.id] = routes end
    return routes
end
-- The route for one objective line ("Ysera's Tear: 0/1"), by its item's name.
-- Which route belongs to which objective. The quest text and the objectives do not always spell an item the same
-- way ("Nefarian's Remit" vs "Nefarion's Remit"), so, in order: the exact name, the name without punctuation and
-- case, a near spelling (edit distance), and last the routes and objectives left over, paired in list order.
function C.flatName(s) return (s:lower():gsub("[^%a%d]", "")) end
function C.editDistance(a, b)
    local la, lb = #a, #b
    if math.abs(la - lb) > 3 then return 99 end
    local prev, cur = {}, {}
    for j = 0, lb do prev[j] = j end
    for i = 1, la do
        cur[0] = i
        for j = 1, lb do
            local cost = a:byte(i) == b:byte(j) and 0 or 1
            cur[j] = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
        end
        prev, cur = cur, prev
    end
    return prev[lb]
end
-- objs: the objective texts that have text, in order. Returns { [objective index] = route }.
function C.weeklyAssign(questID, objs, given)
    local routes = given or (C.weeklyRouteCache and C.weeklyRouteCache[questID])
    if not (routes and #routes > 0) then return C.none end
    local key = questID .. "|" .. table.concat(objs, "|")
    C.weeklyAssignCache = C.weeklyAssignCache or {}
    local cached = C.weeklyAssignCache[key]
    if cached then return cached end
    local out, usedRoute = {}, {}
    local names = {}
    for i, text in ipairs(objs) do names[i] = C.flatName((text:gsub(":%s*%d+%s*/%s*%d+%s*$", ""))) end
    local function pass(match)
        for i = 1, #objs do
            if not out[i] then
                for k, r in ipairs(routes) do
                    if not usedRoute[k] and r.item and match(names[i], C.flatName(r.item), objs[i], r.item) then
                        out[i], usedRoute[k] = r, true
                        break
                    end
                end
            end
        end
    end
    pass(function(_, _, text, item) return text:lower():find(item:lower(), 1, true) ~= nil end)
    pass(function(n, it) return n == it or (#it > 3 and n:find(it, 1, true) ~= nil) end)
    pass(function(n, it) return C.editDistance(n, it) <= math.max(2, math.floor(#it / 6)) end)
    local freeObj, freeRoute = {}, {}
    for i = 1, #objs do if not out[i] then freeObj[#freeObj + 1] = i end end
    for k = 1, #routes do if not usedRoute[k] then freeRoute[#freeRoute + 1] = k end end
    if #freeObj == #freeRoute then
        for n, i in ipairs(freeObj) do out[i] = routes[freeRoute[n]] end
    end
    -- A dungeon with wings (Blackrock Spire: Lower / Upper): name the wing the boss is in, not the whole dungeon.
    for i, r in pairs(out) do
        local wing = r.boss and C.bossDungeon(nil, r.boss)
        if wing and wing ~= r.dungeon then
            out[i] = { item = r.item, boss = r.boss, dungeon = wing }
        end
    end
    C.weeklyAssignCache[key] = out
    return out
end

-- A waypoint to a dungeon's entrance: the Dungeon Journal's (the wing whose boss it is), else the database's.
-- The dungeon a boss is in, by its name as the Dungeon Journal (its wing) or the database knows it; nil for none.
-- A boss as the Dungeon Journal names him: the same name, a known alias (Dathrohan turns into Balnazzar), or the
-- one boss whose last word matches ("Emperor Thaurissan" is "Emperor Dagran Thaurissan" there).
C.BOSS_ALIAS = { ["Grand Crusader Saidan Dathrohan"] = "Balnazzar", ["Saidan Dathrohan"] = "Balnazzar" }
function C.journalBoss(name)
    local fdj = journal()
    if not (fdj and name and type(fdj.BOSS_LEVELS) == "table") then return name end
    local levels = fdj.BOSS_LEVELS
    local function has(n)
        for _, t in pairs(levels) do
            if type(t) == "table" and t[n] then return true end
        end
    end
    if has(name) then return name end
    local alias = C.BOSS_ALIAS[name]
    if alias and has(alias) then return alias end
    local last = name:match("(%S+)$")
    local found
    for _, t in pairs(levels) do
        if type(t) == "table" then
            for n in pairs(t) do
                if type(n) == "string" and n:match("(%S+)$") == last then
                    if found and found ~= n then return name end
                    found = n
                end
            end
        end
    end
    return found or name
end
function C.bossDungeon(npc, bossName)
    local fdj = journal()
    bossName = C.journalBoss(bossName)
    if fdj and bossName then
        for k, levels in pairs(type(fdj.BOSS_LEVELS) == "table" and fdj.BOSS_LEVELS or C.none) do
            if type(levels) == "table" and levels[bossName] then return k end
        end
    end
    local area = npc and C.npcDungeon(npc)
    return area and areaName(area) or nil
end
function C.goDungeon(name, boss)
    if not name then return false end
    boss = C.journalBoss(boss)
    local fdj = journal()
    if fdj then
        local want = name:lower():gsub("^the ", "")
        local key
        for k, levels in pairs(type(fdj.BOSS_LEVELS) == "table" and fdj.BOSS_LEVELS or C.none) do
            if boss and type(levels) == "table" and levels[boss] and type(fdj.DB[k]) == "table" and fdj.DB[k].entrance then
                key = k
                break
            end
        end
        if not key then
            for k, d in pairs(fdj.DB) do
                local kl = type(k) == "string" and k:lower():gsub("^the ", "")
                if kl and type(d) == "table" and d.entrance and (kl == want or kl:sub(1, #want + 1) == want .. ":") then
                    key = k
                    if kl == want then break end
                end
            end
        end
        local point = key and fdj.DB[key].entrance
        if point and point.mapID and point.x and point.y then
            C.waypoint(point.mapID, point.x * 100, point.y * 100, point.label or key)
            ns.say(L.QT_GO_POINT:format(point.label or key))
            return true
        end
    end
    loadZones()
    local area = areaByName(name) or areaByName("The " .. name)
    area = area and canon(area)
    local d = area and zone.dungeons[area]
    local en = d and type(d[4]) == "table" and d[4][1]
    if en and en[1] and en[2] then
        pointTo(en[1], en[2], en[3], name)
        ns.say(L.QT_GO_POINT:format(name))
        return true
    end
    ns.say(L.QT_GO_NONE)
    return false
end

-- The Forever Dungeon Journal on a dungeon's page (its map), when it has that dungeon.
function C.canOpenDungeonJournal(name)
    local fdj = journal()
    return name and fdj and type(fdj.OpenDungeonMap) == "function" and fdj.DB[name] ~= nil or false
end
function C.openDungeonJournal(name)
    if not C.canOpenDungeonJournal(name) then return false end
    return (pcall(journal().OpenDungeonMap, name))
end

-- The weekly's state, from the quest log (all: readLog's entries). Remembers the weeklies in the log, so the
-- turn-in of one (complete, or flagged done, when it leaves the log) marks the week done until the reset.
-- Returns nil when one is in the log, else { name, giver, done, resetIn }.
function C.weeklyCheck(all)
    if (UnitLevel("player") or 0) < C.WEEKLY_LEVEL then return nil end
    local s = settings()
    if type(s.weeklyLog) ~= "table" then s.weeklyLog = {} end
    local now = (GetServerTime and GetServerTime()) or (time and time()) or 0
    local inLog = {}
    for _, e in ipairs(all) do
        if C.isWeekly(e.id, e.info.title) then
            inLog[e.id] = true
            s.weeklyLog[e.id] = { title = e.info.title, complete = e.complete or nil }
        end
    end
    for id, was in pairs(s.weeklyLog) do
        if not inLog[id] then
            if (type(was) == "table" and was.complete) or done(id) then
                s.weeklyDoneUntil = now + (C.weeklyResetSeconds() or 7 * 86400)
                s.weeklyDoneName = type(was) == "table" and was.title or nil
                s.weeklyDoneId = id
            end
            s.weeklyLog[id] = nil
            if C.weeklyRouteCache then C.weeklyRouteCache[id] = nil end
        end
    end
    if next(inLog) then return nil end
    local again = false
    if s.weeklyDoneUntil and now >= s.weeklyDoneUntil then
        s.weeklyDoneUntil, s.weeklyDoneName, s.weeklyDoneId, again = nil, nil, nil, true
    end
    local isDone = s.weeklyDoneUntil ~= nil
    local by = field(QDB.Quest, C.WEEKLY_GIVER_QUEST, "startedBy")
    local giver = type(by) == "table" and names(QDB.Npc, by[1]) or ""
    giver = giver ~= "" and giver or "Pix Xizzix"
    local w = { id = isDone and (s.weeklyDoneId or C.WEEKLY_GIVER_QUEST) or C.WEEKLY_GIVER_QUEST,
        giver = giver, done = isDone,
        name = isDone and (s.weeklyDoneName or L.QT_WEEKLY_NAME) or L.QT_WEEKLY_NAME,
        resetIn = isDone and C.weeklyTimeText(math.max(s.weeklyDoneUntil - now, 60)) or nil }
    -- Once per session (and right after the reset), while it can be taken.
    C.weeklyTold = C.weeklyTold or false
    if not isDone and s.reminders and C.hasToast() and (again or not C.weeklyTold) then
        C.weeklyTold = true
        toast("weekly", { title = again and L.QT_TOAST_WEEKLY_AGAIN or L.QT_TOAST_WEEKLY,
            sub = L.QT_WEEKLY_FROM:format(giver), color = C.accent, hold = 10 })
    end
    return w
end
-- Unstable Magic: "Unstable Magic" (98477) gives the Elemental Attractor (Horde; the Alliance's Arcane Censer gives
-- the same buff), not used up: Magical Awareness for 2 hours, while which skilled casters and powerful enemies
-- (dungeons mostly) drop Motes of Unstable Magic. Ten of them are the repeatable "More Unstable Magic" (98476) at
-- Nuara Tremorhoof in Mulgore: 500 Earthen Ring reputation. In a dungeon with the buff off a tab slides out of the
-- tracker's side with the attractor to use (and a notification tells it once); ten motes gathered, a notification
-- names where to turn them in.
C.KEEP_USED = {
    { item = 281371, buff = 1297774 }, -- Elemental Attractor
    { item = 275730, buff = 1297774 }, -- Arcane Censer
}
C.MOTES = { item = 274964, need = 10, npc = 272633, quest = 98476, map = 1412, x = 33.5, y = 22.7 }
-- Cozy Sleeping Bag: sleeping in it gives Well Rested (429959; 1331671 is up while asleep in it): each minute asleep
-- a stack more (up to three), the buff back to its full 2 hours each time, so at three stacks a minute asleep only
-- refreshes it. Below max level with the bag carried, not asleep, the bag off cooldown: under three stacks, or three
-- with less than an hour left, the same tab slides out with the bag to use (and a notification tells it once, again
-- once it was full). Asleep and not full yet, the tab counts down to three stacks with the full 2 hours. Read from
-- the aura only: where auras cannot be read (dungeons) it is not offered.
C.SLEEP_BAG = { item = 211527, buff = 429959, sleeping = 1331671, stacks = 3, stackTime = 60, buffTime = 7200,
    refresh = 3600 }
C.SLEEP_MAX_LEVEL = 60
function C.atMaxLevel()
    if GameRulesUtil and GameRulesUtil.IsPlayerAtEffectiveMaxLevel then
        local ok, atMax = pcall(GameRulesUtil.IsPlayerAtEffectiveMaxLevel)
        if ok and atMax then return true end
    end
    local maxLevel = (GetMaxPlayerLevel and GetMaxPlayerLevel()) or C.SLEEP_MAX_LEVEL
    return (UnitLevel("player") or 0) >= math.min(maxLevel, C.SLEEP_MAX_LEVEL)
end
-- Well Rested's stacks, its seconds left and whether asleep in the bag; nil when auras cannot be read. Keeps
-- C.sleepState (the last read: a stack gained or the buff refreshed changes it) and, asleep, C.sleepNext: when the
-- next stack (or refresh) comes.
function C.sleepRead()
    local k = C.SLEEP_BAG
    if not (C.aurasReadable() and C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID) then return nil end
    local ok1, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, k.buff)
    local ok2, sleep = pcall(C_UnitAuras.GetPlayerAuraBySpellID, k.sleeping)
    if not (ok1 and ok2) or C.isSecret(aura) or C.isSecret(sleep) then return nil end
    local stacks, left, exp = 0, 0, 0
    if aura then
        local n, e = aura.applications, aura.expirationTime
        if C.isSecret(n) or C.isSecret(e) then return nil end
        stacks = (type(n) == "number" and n > 0) and n or 1
        if type(e) == "number" and e > 0 then
            exp = math.floor(e + 0.5)
            left = e - GetTime()
        else
            left = k.buffTime -- no end: taken as full
        end
    end
    local asleep = sleep ~= nil
    local state = stacks .. ":" .. exp .. (asleep and ":z" or ":-")
    if state ~= C.sleepState then
        C.sleepState = state
        C.sleepNext = asleep and (GetTime() + k.stackTime) or nil
    end
    C.sleepStacks = stacks
    return stacks, left, asleep
end
-- Seconds left on the item's cooldown (0: ready).
function C.itemCdLeft(id)
    if not getCooldown then return 0 end
    local ok, start, duration, enable = pcall(getCooldown, id)
    if not ok or type(start) ~= "number" or type(duration) ~= "number" or C.isSecret(start) or C.isSecret(duration)
        or enable == 0 or enable == false or start <= 0 or duration <= 1.5 then
        return 0
    end
    return math.max(0, start + duration - GetTime())
end
-- Looked at again in sec seconds (one timer at a time, the sooner kept).
function C.sleepRecheck(sec)
    if not (C_Timer and C_Timer.After) then return end
    local at = GetTime() + sec
    if C.sleepRecheckAt and C.sleepRecheckAt > GetTime() and C.sleepRecheckAt <= at then return end
    C.sleepRecheckAt = at
    C_Timer.After(sec, function()
        if C.sleepRecheckAt ~= at then return end
        C.sleepRecheckAt = nil
        if queueRender then queueRender() end
    end)
end
-- Whether the sleeping bag is to be offered now (or counted down, asleep in it); sets C.bigUse when free.
function C.sleepBagCheck(s)
    local k = C.SLEEP_BAG
    if not getCount or (getCount(k.item) or 0) == 0 or C.atMaxLevel() then
        C.sleepState, C.sleepNext = nil, nil
        return false
    end
    local stacks, left, asleep = C.sleepRead()
    if stacks == nil then return false end
    local full = stacks >= k.stacks
    local name = C.itemNameOf(k.item)
    if asleep then
        -- Three stacks with (nearly) the full 2 hours: nothing more to sleep for.
        if full and left >= k.buffTime - 90 then return false end
        if not C.bigUse then
            C.bigUse = { questID = "use:" .. k.item, item = { itemID = k.item }, keepUsed = true, name = name, keep = k,
                sub = L.QT_SLEEP_TAB_SUB:format(stacks, k.stacks), subFn = C.sleepTabText }
        end
        return true
    end
    if full and left >= k.refresh then
        C.sleepTold = nil
        C.sleepRecheck(left - k.refresh + 1)
        return false
    end
    local cd = C.itemCdLeft(k.item)
    if cd > 0 then
        C.sleepRecheck(cd + 0.5)
        return false
    end
    local sub = full and L.QT_SLEEP_TAB_LOW:format(C.weeklyTimeText(math.max(left, 60)))
        or L.QT_SLEEP_TAB_SUB:format(stacks, k.stacks)
    if not C.bigUse then
        C.bigUse = { questID = "use:" .. k.item, item = { itemID = k.item }, keepUsed = true, name = name, keep = k,
            sub = sub }
    end
    if s.reminders and C.hasToast() and not C.sleepTold and not UnitIsDeadOrGhost("player")
        and not InCombatLockdown() then
        C.sleepTold = true
        toast("use:" .. k.item, { title = L.QT_USE_ITEM:format(name),
            sub = full and L.QT_SLEEP_LOW_WHY:format(C.weeklyTimeText(math.max(left, 60)))
                or L.QT_SLEEP_WHY:format(stacks, k.stacks),
            color = C.accent, hold = 10 })
    end
    return true
end
-- The tab's second line asleep: the stacks and the time to three stacks (or, at three, to the refresh).
function C.sleepTabText()
    local k = C.SLEEP_BAG
    local stacks = C.sleepStacks or 0
    local left = (C.sleepNext and (C.sleepNext - GetTime()) or 0) + math.max(0, k.stacks - stacks - 1) * k.stackTime
    if stacks >= k.stacks then
        return L.QT_SLEEP_TAB_REFRESH:format(C.cdText(math.max(left, 1)))
    end
    return L.QT_SLEEP_TAB_TIMER:format(stacks, k.stacks, C.cdText(math.max(left, 1)))
end
-- Whether the item's buff is up. In dungeons the game keeps auras secret (they cannot be read), so the buff's end is
-- also kept here (across sessions): read from the aura wherever it can be read, else set when the item is used (its
-- cast, or its cooldown starting) for the buff's 2 hours. Not known: taken as off (a reminder to use it).
C.BUFF_TIME = 7200
C.BUFF_REFRESH = 3600 -- entering a dungeon with less than this left: refresh it first
function C.isSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) and true or false
end
function C.aurasReadable()
    if C_Secrets and C_Secrets.ShouldAurasBeSecret then
        local ok, secret = pcall(C_Secrets.ShouldAurasBeSecret)
        if ok and secret then return false end
    end
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        return (pcall(C_UnitAuras.GetAuraDataByIndex, "player", 1, "HELPFUL"))
    end
    return true
end
-- The spells and names that count for an item's buff: the buff's, and the spell the item casts.
function C.buffKeys(k)
    if k.ids then return k.ids, k.names end
    local ids, names = { [k.buff] = true }, { ["Magical Awareness"] = true }
    local spellName = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(k.buff))
        or (GetSpellInfo and GetSpellInfo(k.buff))
    if type(spellName) == "string" then names[spellName] = true end
    local itemSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
    if itemSpell then
        local ok, n, id = pcall(itemSpell, k.item)
        if ok and type(n) == "string" then names[n] = true end
        if ok and type(id) == "number" then ids[id] = true end
    end
    if spellName then k.ids, k.names = ids, names end
    return ids, names
end
-- The aura read: true (and seconds left when known), false, or nil when it cannot be read.
function C.readBuff(k)
    if not C.aurasReadable() then return nil end
    local ids, names = C.buffKeys(k)
    if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
        for id in pairs(ids) do
            local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, id)
            if not ok or C.isSecret(aura) then return nil end
            if aura ~= nil then
                local exp = aura.expirationTime
                if type(exp) == "number" and not C.isSecret(exp) and exp > 0 then return true, exp - GetTime() end
                return true
            end
        end
    end
    local result = false
    local ok = pcall(function()
        for i = 1, 40 do
            local name, id, exp
            if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
                local a = C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")
                if not a then break end
                name, id, exp = a.name, a.spellId, a.expirationTime
            elseif UnitBuff then
                local n, _, _, _, _, e, _, _, _, sid = UnitBuff("player", i)
                if not n then break end
                name, id, exp = n, sid, e
            else
                result = nil
                break
            end
            if C.isSecret(name) or C.isSecret(id) then
                result = nil
                break
            end
            if (id and ids[id]) or (name and names[name]) then
                result = true
                if type(exp) == "number" and not C.isSecret(exp) and exp > 0 then C.readLeft = exp - GetTime() end
                break
            end
        end
    end)
    if not ok then return nil end
    local left = C.readLeft
    C.readLeft = nil
    return result, left
end
function C.buffNow()
    return (GetServerTime and GetServerTime()) or (time and time()) or 0
end
-- The item used: the buff from now on (or from when its cooldown started).
function C.buffStarted(k, ago)
    local s = settings()
    if type(s.buffUntil) ~= "table" then s.buffUntil = {} end
    s.buffUntil[k.item] = C.buffNow() - (ago or 0) + C.BUFF_TIME
    if type(s.buffDied) == "table" and (ago or 0) == 0 then s.buffDied[k.item] = nil end
end
-- Dying takes the buff off: it is off until the item is used again (a cooldown started before the death no
-- longer counts as the buff), and the reminder is told again.
function C.buffLost()
    local s = settings()
    if type(s.buffUntil) ~= "table" then s.buffUntil = {} end
    if type(s.buffDied) ~= "table" then s.buffDied = {} end
    local now = C.buffNow()
    for _, k in ipairs(C.KEEP_USED) do
        s.buffUntil[k.item] = 0
        s.buffDied[k.item] = now
        if C.buffLow then C.buffLow[k.item] = nil end
        if C.keepUsedTold then C.keepUsedTold[k.item] = nil end
    end
end
-- From the kept end time only (no aura read): read once on a loading screen and when the item is used. The end not
-- known: taken as off (better one click too many than a run without it). Returns up, unknown.
function C.buffUp(k)
    local s = settings()
    local function untilOf() return type(s.buffUntil) == "table" and s.buffUntil[k.item] or nil end
    if untilOf() == nil and not (C.buffRead and C.buffRead[k.item]) then
        C.buffRead = C.buffRead or {}
        C.buffRead[k.item] = true
        C.hasBuff(k)
    end
    local u = untilOf()
    if type(u) ~= "number" then return false, true end
    return C.buffNow() < u, false
end
function C.hasBuff(k)
    local s = settings()
    if type(s.buffUntil) ~= "table" then s.buffUntil = {} end
    local now = C.buffNow()
    local found, left = C.readBuff(k)
    if found == true then
        if left then
            s.buffUntil[k.item] = now + math.floor(left)
        elseif (s.buffUntil[k.item] or 0) <= now then
            s.buffUntil[k.item] = nil -- up, but its end unknown
        end
        return true
    elseif found == false then
        s.buffUntil[k.item] = 0
        return false
    end
    -- Not readable: its cooldown tells when it was used last.
    if getCooldown then
        local ok, start, duration = pcall(getCooldown, k.item)
        if ok and type(start) == "number" and start > 0 and type(duration) == "number" and duration > 1.5
            and not C.isSecret(start) then
            local ago = GetTime() - start
            local died = type(s.buffDied) == "table" and s.buffDied[k.item] or nil
            if ago < C.BUFF_TIME and (s.buffUntil[k.item] or 0) < now + C.BUFF_TIME - ago - 5
                and not (type(died) == "number" and now - ago <= died + 1) then
                C.buffStarted(k, ago)
            end
        end
    end
    local untilT = s.buffUntil[k.item]
    if untilT == nil then return false end
    return now < untilT
end
function C.itemNameOf(id)
    return (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id))
        or (GetItemInfo and GetItemInfo(id)) or field(QDB.Item, id, "name") or ("#" .. id)
end
-- Sets C.bigUse (the item for the tab at the tracker's side: in a dungeon, the buff off) and tells what to do.
-- nil when there is nothing to do, else { use = { { itemID, name } }, motes, need, turnIns, npcName }.
function C.keepUsedCheck()
    local s = settings()
    local count = function(id) return getCount and (getCount(id) or 0) or 0 end
    C.keepUsedTold = C.keepUsedTold or {}
    local out = { use = {}, motes = count(C.MOTES.item), need = C.MOTES.need }
    C.bigUse = nil
    local carried = false
    for _, k in ipairs(C.KEEP_USED) do
        if count(k.item) > 0 then
            carried = true
            local up, unknown = C.buffUp(k)
            local low = up and C.buffLow and C.buffLow[k.item]
            if not up or low then
                local name = C.itemNameOf(k.item)
                local sub = (low and L.QT_USE_TAB_LOW:format(C.weeklyTimeText(math.max(low - C.buffNow(), 60))))
                    or (unknown and L.QT_USE_TAB_UNKNOWN) or L.QT_USE_TAB_SUB
                out.use[#out.use + 1] = { itemID = k.item, name = name }
                if here.inInstance and not C.bigUse then
                    C.bigUse = { questID = "use:" .. k.item, item = { itemID = k.item }, keepUsed = true, name = name,
                        keep = k, sub = sub }
                end
                -- Told once each time the buff runs out, in a dungeon (where the motes are).
                if here.inInstance and s.reminders and C.hasToast() and not C.keepUsedTold[k.item]
                    and not UnitIsDeadOrGhost("player") then
                    C.keepUsedTold[k.item] = true
                    toast("use:" .. k.item, { title = L.QT_USE_ITEM:format(name), sub = (low or unknown) and sub or L.QT_USE_ITEM_WHY,
                        color = C.accent, hold = 10 })
                end
            else
                C.keepUsedTold[k.item] = nil
            end
        end
    end
    C.sleepBagCheck(s)
    if not carried and out.motes == 0 then return nil end
    out.turnIns = math.floor(out.motes / out.need)
    local npcName = field(QDB.Npc, C.MOTES.npc, "name")
    out.npcName = type(npcName) == "string" and npcName or "Nuara Tremorhoof"
    -- Ten gathered: told once (again after the next turn-in brings the count under ten).
    if out.turnIns > 0 then
        if s.reminders and C.hasToast() and not C.motesTold then
            C.motesTold = true
            toast("motes", { title = L.QT_MOTES_READY:format(out.motes), sub = L.QT_MOTES_TURNIN:format(out.npcName),
                color = C.done, hold = 10 })
        end
    else
        C.motesTold = nil
    end
    -- Only when there is something to do: the buff to put up, or motes to turn in.
    if #out.use == 0 and out.turnIns == 0 then return nil end
    return out
end
-- The buff is read on each loading screen (entering a dungeon: the end time kept from outside, where auras can be
-- read) and set when the item is used; nothing is polled.
do
    local f = CreateFrame("Frame")
    f:RegisterEvent("PLAYER_ENTERING_WORLD")
    f:RegisterEvent("PLAYER_DEAD")
    f:RegisterEvent("PLAYER_ALIVE")
    f:RegisterEvent("PLAYER_UNGHOST")
    if f.RegisterUnitEvent then
        f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
    else
        f:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
    end
    f:SetScript("OnEvent", function(_, event, unit, _, spellID)
        if event == "PLAYER_DEAD" then
            C.buffLost()
        elseif event == "PLAYER_ALIVE" or event == "PLAYER_UNGHOST" then
            -- Back alive: the reminder (held while dead) can show now.
            if UnitIsDeadOrGhost("player") then return end
        elseif event == "PLAYER_ENTERING_WORLD" then
            -- Entering a dungeon with the buff running out within the hour: refresh it (the end time, or nil).
            local inside = IsInInstance and IsInInstance()
            local s = settings()
            C.buffLow = {}
            for _, k in ipairs(C.KEEP_USED) do
                C.hasBuff(k)
                local untilT = type(s.buffUntil) == "table" and s.buffUntil[k.item]
                local now = C.buffNow()
                if inside and type(untilT) == "number" and untilT > now and untilT - now < C.BUFF_REFRESH then
                    C.buffLow[k.item] = untilT
                end
            end
        else
            if unit ~= "player" or type(spellID) ~= "number" or C.isSecret(spellID) then return end
            local hit = false
            for _, k in ipairs(C.KEEP_USED) do
                if C.buffKeys(k)[spellID] then
                    C.buffStarted(k, 0)
                    if C.buffLow then C.buffLow[k.item] = nil end
                    hit = true
                end
            end
            if not hit then return end
        end
        if queueRender then queueRender() end
    end)
end
-- Well Rested's stacks or sleeping changed (the sleeping bag carried, below max level): the tab follows.
do
    local f = CreateFrame("Frame")
    if f.RegisterUnitEvent then
        f:RegisterUnitEvent("UNIT_AURA", "player")
    else
        f:RegisterEvent("UNIT_AURA")
    end
    -- (the player's auras change many times a second in a fight: read once a moment later, not on every change)
    local waiting = false
    local function readSleep()
        waiting = false
        if C.sleepState == nil then return end
        local before = C.sleepState
        C.sleepRead()
        if C.sleepState ~= before and queueRender then queueRender() end
    end
    f:SetScript("OnEvent", function(_, _, unit)
        if unit ~= "player" or C.sleepState == nil or waiting then return end
        if C_Timer and C_Timer.After then
            waiting = true
            C_Timer.After(0.25, readSleep)
        else
            readSleep()
        end
    end)
end

function C.sectionOrder()
    local saved = settings().sectionOrder
    local out, seen, known = {}, {}, {}
    for _, key in ipairs(C.SECTIONS) do known[key] = true end
    if type(saved) == "table" then
        for _, key in ipairs(saved) do
            if known[key] and not seen[key] then
                out[#out + 1] = key
                seen[key] = true
            end
        end
    end
    for i, key in ipairs(C.SECTIONS) do
        if not seen[key] then
            -- after the section that comes before it by default (or first)
            local at = 1
            for j = i - 1, 1, -1 do
                for k, have in ipairs(out) do
                    if have == C.SECTIONS[j] then at = k + 1 end
                end
                if at > 1 then break end
            end
            table.insert(out, at, key)
            seen[key] = true
        end
    end
    return out
end
function C.sectionLabel(key)
    local labels = { important = L.QT_IMPORTANT, weekly = L.QT_WEEKLY, turnin = L.QT_TURNIN, missable = L.QT_MISSABLE, log = L.QT_IN_LOG,
        dungeons = L.QT_SEC_DUNGEONS, tracked = L.QT_TRACKED, shop = L.QT_SHOP, pickup = L.QT_SEC_PICKUP, next = L.QT_SEC_NEXT }
    return ((labels[key] or key):gsub("%s*%(%%d%)", ""))
end

-- Whether the player tracks the quest (watched in the quest log).
local function isTracked(e)
    local Q = C_QuestLog
    if Q.GetQuestWatchType then return Q.GetQuestWatchType(e.id) ~= nil end
    if Q.IsQuestWatched then return Q.IsQuestWatched(e.id) and true or false end
    if IsQuestWatched and e.index then return IsQuestWatched(e.index) and true or false end
    return false
end

local function readLog()
    local list = {}
    local header
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info then
            if info.isHeader then
                header = info.title
            elseif info.questID and not info.isHidden then
                list[#list + 1] = { id = info.questID, info = info, header = header, index = i }
            end
        end
    end
    return list
end

local function tagOptions(id, o)
    local tag, color = C.tag(id)
    if tag then
        o.right = tag
        o.rightColor = color
    end
    return o
end

function C.logQuestBody(y, e)
    local t0 = C.perfOn and debugprofilestop()
    local id, info = e.id, e.info
    local level = info.level or info.difficultyLevel
    local item = questItem(id, e.complete)
    local failed = C_QuestLog.IsFailed and C_QuestLog.IsFailed(id)
    local o = tagOptions(id, { chip = tostring(level or "?"), chipColor = { difficultyRGB(level) }, abandon = true })
    if e.later then
        o.right, o.rightColor = tostring(readyAt(level)), C.warn
    end
    if item and settings().itemAlert and nowState[id] then
        o.right, o.rightColor = L.QT_USE_NOW, C.done
    end
    -- A dungeon quest in a party: how many of us have it (hover: their progress).
    local party = ns.PartyProgress and ns.PartyProgress.Get(id)
    local badge = C.partyBadge(id, nil, party)
    if badge then o.right = o.right and (badge .. "  " .. o.right) or badge end
    local top = y
    local l
    local title = info.title or ("#" .. id)
    local fc = C.chainGroup(id)
    if fc and fc.icon then title = ("|T%s:14:14:0:0|t %s"):format(fc.icon, title) end
    -- (the route's order is the tracker's order: no step number before the title, it ran into the level)
    y, l = addLine(y, item and (ITEM_SIZE + 3) or 0, title, FONT_TITLE,
        e.complete and C.done or ((failed and C.warn) or (e.later and C.dim) or C.questTitle), o)
    l.kind, l.questID, l.title, l.head = "quest", id, info.title, level or true
    if item then
        wants[#wants + 1] = { questID = id, item = item, line = l, header = e.header, isOnMap = info.isOnMap }
        y = math.max(y, top + ITEM_SIZE + LINE_GAP)
    end
    local ind = OBJ_INDENT -- sub lines start indented beneath the quest header
    local function sub(text, color, opts)
        local sl
        y, sl = addLine(y, ind, text, FONT_TEXT, color, opts)
        sl.kind, sl.questID, sl.title = "quest", id, info.title
        return sl
    end
    if t0 then t0 = C.perfLap("card/title", t0) end
    if e.where then sub(L.QT_QUEST_IN:format(e.where), C.dim) end
    -- Party members on it too: their names in class colours (hover the quest: their progress).
    local with = C.partyWith(id, party)
    if with then sub(("|T%s:11:11|t %s"):format(C.partyIcon, with), C.dim) end
    -- A quest item left in the bank: the quest cannot be finished with it there.
    local inBank = not e.complete and bankNeeds(id)
    if inBank then sub(L.QB_IN_BANK:format(bankText(inBank, true)), C.warn, { icon = C.dot, iconSize = 5, iconColor = C.warn }) end
    -- Something for it is sold right here.
    for _, b in ipairs(e.buys or {}) do
        local bl = sub(buyText(b), C.shop, { icon = C.coin, iconSize = 11 })
        bl.kind, bl.buy = "buy", b
    end
    -- Item objectives no mob drops: the vendor to buy them from (any zone) or the spot to pick them up.
    if not e.complete and not here.inInstance then
        local fetched = C.fetchSpots(id, e.buys)
        for _, b in ipairs(fetched or {}) do
            local bl = b.pick and sub(buyText(b), C.info, { icon = C.dot, iconSize = 5, iconColor = C.info })
                or sub(buyText(b), C.shop, { icon = C.coin, iconSize = 11 })
            bl.kind, bl.buy = "buy", b
        end
        -- Sold at the Auction House (with Auctionator: its last price).
        for _, a in ipairs(C.auctionSpots(id, e.buys, fetched) or {}) do
            sub(a.text, C.shop, { icon = C.coin, iconSize = 11 })
        end
    end
    if t0 then t0 = C.perfLap("card/bank, buy, fetch", t0) end
    -- The journal's guide: what exactly to do here, and its warning.
    local entry = (here.dungeon or settings().hintsEverywhere) and journalQuest(id)
    if entry and not e.complete then
        for _, key in ipairs({ "objective", "warning" }) do
            local s = journalText(id, entry, key)
            if s then sub(s, key == "warning" and C.warn or C.info, { icon = C.dot, iconSize = 4, iconColor = C.info }) end
        end
    end
    if failed then
        sub(FAILED or "Failed", C.warn, { icon = C.fail })
        return y
    end
    -- A step the log does not count (smash the picks at a forge): said until it is done.
    local step = C.stepHint(id)
    if step then
        sub(step, C.warn, { icon = C.arrow, iconSize = 9, iconColor = C.warn })
        -- (the log says complete, but the turn-in is not ready yet: no "Ready to turn in")
        if e.complete then return C.addTimerLine(y, ind, id, info.title, addLine) end
    end
    -- What is left has no place on the map (and the quest has moved on): the quest text's own last word on where.
    local where = not e.complete and C.whereHint(id)
    if where then sub(where, C.info, { icon = C.arrow, iconSize = 9, iconColor = C.info }) end
    if e.complete then
        local by = field(QDB.Quest, id, "finishedBy")
        local npcNames = type(by) == "table" and names(QDB.Npc, by[1]) or ""
        local who = type(by) == "table" and (npcNames ~= "" and npcNames or names(QDB.Object, by[2])) or ""
        sub(L.QT_COMPLETE .. (who ~= "" and ("  |cff8f949e" .. who .. "|r") or ""), C.done, { icon = C.check })
        return C.addTimerLine(y, ind, id, info.title, addLine)
    end
    if t0 then t0 = C.perfLap("card/journal, step", t0) end
    local sources = (here.dungeon or settings().hintsEverywhere) and objectiveSources(id) or C.bossDropSources(id)
    if not sources or #sources == 0 then sources = C.rareHints(id) end
    local rates = objectiveRates(id)
    if t0 then t0 = C.perfLap("card/sources", t0) end
    local textIdx, texts = {}, {}
    local objectives = C_QuestLog.GetQuestObjectives(id) or C.none
    for _, obj in ipairs(objectives) do
        if obj.text and obj.text ~= "" then
            texts[#texts + 1] = obj.text
            textIdx[obj] = #texts
        end
    end
    local routeOf = C.weeklyAssign(id, texts)
    for i, obj in ipairs(objectives) do
        if obj.text and obj.text ~= "" then
            if obj.finished then
                sub(obj.text, C.dim, { icon = C.check, iconAtlas = C.checkAtlas, strike = C.doneStrike })
            else
                local need = obj.numRequired or 0
                -- A bar only once there is progress: an empty track under every "0/N" line is just noise.
                local got = obj.numFulfilled or 0
                local bar = (need > 1 and got > 0) and got / need or nil
                local hint, src
                if sources then hint, src = hintFor(sources, obj.text) end
                local route = not hint and routeOf[textIdx[obj]]
                if route and route.dungeon then
                    hint = L.QT_WEEKLY_ROUTE:format(route.boss or "?", route.dungeon)
                else
                    route = nil
                end
                -- The hint names each mob with its chance; without one, the chance follows the objective.
                local rate = not hint and rates and hintFor(rates, obj.text)
                local text = rate and (obj.text .. "  |cff8f949e" .. rate .. "|r") or obj.text
                sub(text, C.objective, C.objectiveOpts(bar))
                if hint then
                    local hl = sub(hint, src and src.boss and C.warn or C.info,
                        { icon = C.arrow, iconSize = 9, iconColor = C.info })
                    -- An item to get: hover tells where and from what, a click leads there.
                    if src and src.itemID then hl.kind, hl.dropItem = "drop", src.itemID end
                    if route then hl.kind, hl.route = "route", route end
                end
            end
            local others = party and C.partyText(party, i)
            if others then sub(others, C.dim, { icon = C.partyIcon, iconSize = 11 }) end
        end
    end
    if t0 then C.perfLap("card/objectives", t0) end
    return C.addTimerLine(y, ind, id, info.title, addLine)
end

-- Quests with a step between the log's objectives and the turn-in that the log never shows: questID ->
-- { item made by the step, how many the turn-in takes, locale key }. Shown while the player has fewer.
-- Objective places missing from the database, over PlacesData.lua's (same form: [objective index] = { map,
-- "x,y;...", item to use there }).
C.PLACES = {
    -- Traditions of the Bluff: the crafted Prepared Incense is used on the south cliff of Hunter Rise.
    [97485] = { [2] = { 1456, "53.9,88.0", 278078 } },
}
C.STEPS = {
    [746] = { item = 4703, need = 5, text = "QT_STEP_746" }, -- Dwarven Digging: Prospector's Picks -> Broken Tools
}
function C.stepHint(questID)
    local st = C.STEPS[questID]
    if not st or not getCount then return nil end
    if (getCount(st.item) or 0) >= st.need then return nil end
    return L[st.text]
end

-- The last sentence of the quest's objectives text ("... and spread the incense off the south-facing cliff of
-- Hunter's Rise.") when an objective is done and one left has no spot on the map: where to go next. Cached per
-- quest and state.
do
    local textCache = {}
    local function lastSentence(id)
        local t = textCache[id]
        if t == nil then
            local lines = field(QDB.Quest, id, "objectivesText")
            local text = type(lines) == "table" and table.concat(lines, " ") or (type(lines) == "string" and lines) or ""
            text = text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
            t = text:match("^.*[%.!]%s+(.-[%.!]?)$") or text
            if t == "" or #t > 160 then t = false end
            textCache[id] = t
        end
        return t or nil
    end
    function C.whereHint(id)
        if not C.anyObjectiveDone(id) then return nil end
        local groups = C.questGroups(id, "objective")
        for _, o in ipairs(C_QuestLog.GetQuestObjectives(id) or C.none) do
            if not o.finished and o.text then
                local placed = false
                for _, g in ipairs(groups) do
                    if #g.pts > 0 and g.key and not g.manual and o.text:find(g.key, 1, true) then
                        placed = true
                        break
                    end
                end
                if not placed then return lastSentence(id) end
            end
        end
        return nil
    end
end

local function addLogQuest(y, e)
    local level = e.info.level or e.info.difficultyLevel
    y = C.logQuestBody(C.cardBegin(y, { difficultyRGB(level) }), e)
    return C.cardEnd(y, e.complete and C.done or nil)
end

-- Party members' progress on one objective: "Name 3/8  Name2 done" (green when they have it).
function C.partyText(party, index)
    local parts = {}
    for _, p in ipairs(party) do
        local o = p.objectives[index]
        if o then
            local name = p.name:match("^[^%-]+") or p.name
            if o.fin or (o.req > 0 and o.ful >= o.req) then
                parts[#parts + 1] = ("|cff6be080%s|r"):format(name)
            else
                parts[#parts + 1] = ("%s %d/%d"):format(name, o.ful, o.req)
            end
        end
    end
    return #parts > 0 and table.concat(parts, "  ") or nil
end
C.partyIcon = "Interface\\FriendsFrame\\UI-Toast-FriendOnlineIcon"
C.hearthIcon = "Interface\\Icons\\INV_Misc_Rune_01"
C.mapIcon = "Interface\\Icons\\INV_Misc_Map_01"

do -- party badges
-- Whether a party member has a quest: what their addon told us (Questie or ours), else the game (party members
-- only; nil when it cannot tell).
local function unitOnQuest(unit, questID)
    if C_QuestLog and C_QuestLog.IsUnitOnQuest then
        local ok, on = pcall(C_QuestLog.IsUnitOnQuest, unit, questID)
        if ok and on ~= nil then return on and true or false end
    end
    if IsUnitOnQuest then
        local idx = C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(questID)
        if idx and idx > 0 then
            local ok, on = pcall(IsUnitOnQuest, idx, unit)
            if ok then return on and true or false end
        end
    end
    return nil
end

-- The party on one quest: { { name, class, has (true / false / nil: unknown), objectives (from their addon) } }
-- for the other members, or nil outside a party (a raid too).
function C.partyOn(questID, progress)
    if not IsInGroup() or IsInRaid() then return nil end
    progress = progress or (ns.PartyProgress and ns.PartyProgress.Get(questID)) or C.none
    local byName = {}
    for _, p in ipairs(progress) do byName[p.name:match("^[^%-%s]+") or p.name] = p.objectives end
    local out = {}
    for i = 1, 4 do
        local unit = "party" .. i
        if UnitExists(unit) then
            -- on WoW Forever UnitName's second return is the character's surname, shown with the name
            local name, surname = UnitName(unit)
            name = name or "?"
            local objectives = byName[name]
            local has = objectives and true or unitOnQuest(unit, questID)
            if type(surname) == "string" and surname ~= "" and not (issecretvalue and issecretvalue(surname)) then
                name = name .. " " .. surname
            end
            out[#out + 1] = { name = name, class = select(2, UnitClass(unit)), has = has, objectives = objectives }
        end
    end
    return #out > 0 and out or nil
end

-- Whether the quest is done in a dungeon (or leads to one in the Dungeon Journal).
local function dungeonQuest(questID)
    local entry = journalQuest(questID)
    return (C.questDungeon(questID) or (entry and entry.dungeon)) and true or false
end

-- "2/5" for a dungeon quest in a party: how many of us (the player included) have it; green when all do.
function C.partyBadge(questID, party, progress)
    if not dungeonQuest(questID) then return nil end
    party = party or C.partyOn(questID, progress)
    if not party then return nil end
    local have = 1
    for _, p in ipairs(party) do
        if p.has then have = have + 1 end
    end
    local total = #party + 1
    local color = have == total and "6be080" or "e6c24d"
    return ("|T%s:12:12|t|cff%s%d/%d|r"):format(C.partyIcon, color, have, total)
end

-- The other members on a quest, by name in class colours ("Ann, Bob"), finished ones with a tick; nil for none.
function C.partyWith(questID, progress)
    local party = C.partyOn(questID, progress)
    if not party then return nil end
    local names = {}
    for _, p in ipairs(party) do
        if p.has then
            local cc = p.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[p.class]
            local n = (cc and cc.colorStr) and ("|c%s%s|r"):format(cc.colorStr, p.name) or p.name
            if p.objectives then
                local all, any = true, false
                for _, o in pairs(p.objectives) do
                    any = true
                    if not (o.fin or (o.req > 0 and o.ful >= o.req)) then all = false end
                end
                if any and all then n = n .. " |TInterface\\RaidFrame\\ReadyCheck-Ready:10:10|t" end
            end
            names[#names + 1] = n
        end
    end
    return names[1] and table.concat(names, ", ") or nil
end

-- An objective's name without its count ("Kobold slain: 3/8" -> "Kobold slain").
local function objectiveName(text)
    text = text:gsub(":%s*%d+%s*/%s*%d+%s*$", ""):gsub("^%s*%d+%s*/%s*%d+%s*", "")
    return text
end

-- An objective a member reported, by name: the player's own log line, else the mob, item or object it names.
local function partyObjectiveName(o, i, mine)
    local text = mine[i] and mine[i].text and objectiveName(mine[i].text) or ""
    if text ~= "" then return text end
    local ent = (o.typ == "m" and QDB.Npc) or (o.typ == "i" and QDB.Item) or (o.typ == "o" and QDB.Object)
    local n = ent and o.id and field(ent, o.id, "name")
    return type(n) == "string" and n or ("#" .. i)
end
C.partyObjectiveName = partyObjectiveName

-- The tooltip: each party member - has it or not, and their objectives when their addon shares them. Every
-- dungeon quest; any other quest only names the members who have it.
function C.addPartyTooltip(tip, questID)
    local party = C.partyOn(questID)
    if not party then return end
    local dungeon = dungeonQuest(questID)
    if not dungeon then
        local any = false
        for _, p in ipairs(party) do any = any or (p.has and true or false) end
        if not any then return end
    end
    tip:AddLine(" ")
    tip:AddLine(L.QT_PARTY_HEAD, 1, 0.82, 0)
    local mine = C_QuestLog.GetQuestObjectives(questID) or {}
    for _, p in ipairs(party) do
        local cc = p.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[p.class]
        local name = (cc and cc.colorStr) and ("|c%s%s|r"):format(cc.colorStr, p.name) or p.name
        if not dungeon and not p.has then
            -- (not on it: left out)
        elseif p.has == false then
            tip:AddDoubleLine(name, L.QT_PARTY_NO, 1, 1, 1, 1, 0.4, 0.3)
        elseif p.has == nil then
            tip:AddDoubleLine(name, L.QT_PARTY_UNKNOWN, 1, 1, 1, 0.6, 0.6, 0.6)
        elseif not p.objectives then
            tip:AddDoubleLine(name, L.QT_PARTY_HAS, 1, 1, 1, 0.42, 0.88, 0.5)
        else
            local all = true
            for _, o in pairs(p.objectives) do
                if not (o.fin or (o.req > 0 and o.ful >= o.req)) then all = false end
            end
            tip:AddDoubleLine(name, all and L.QT_COMPLETE or L.QT_PARTY_HAS, 1, 1, 1, 0.42, 0.88, 0.5)
            if not all then
                local idx = {}
                for i in pairs(p.objectives) do idx[#idx + 1] = i end
                table.sort(idx)
                for _, i in ipairs(idx) do
                    local o = p.objectives[i]
                    local text = partyObjectiveName(o, i, mine)
                    local doneIt = o.fin or (o.req > 0 and o.ful >= o.req)
                    if doneIt then
                        tip:AddDoubleLine("   " .. text, L.QT_PARTY_DONE, 0.75, 0.75, 0.75, 0.42, 0.88, 0.5)
                    else
                        tip:AddDoubleLine("   " .. text, ("%d/%d"):format(o.ful, o.req), 0.75, 0.75, 0.75, 1, 1, 1)
                    end
                end
            end
        end
    end
end

end -- party badges

-- Smooth expand / collapse animations for the tracker and individual sections (in a do-block: no main-chunk locals).
do
    local FOLD_DUR = 0.18
    local SEC_DUR = 0.15
    local animDriver = CreateFrame("Frame")
    local anim

    local function easeOutCubic(t)
        local inv = 1 - t
        return 1 - inv * inv * inv
    end

    local function setHeadArrow(rot)
        if not (head and head.arrow) then return end
        head.arrowRot = rot
        if head.arrow.SetRotation then head.arrow:SetRotation(rot) end
    end

    local function finishAnim(a)
        anim = nil
        animDriver:SetScript("OnUpdate", nil)
        if not frame then return end
        local s = settings()
        if a.kind == "tracker" then
            setHeadArrow(s.collapsed and 0 or -math.pi / 2)
            if head and head.line then
                head.line:SetAlpha(1)
                head.line:SetShown(not s.collapsed)
            end
            scroll:SetAlpha(1)
            if s.collapsed then
                for i = 1, used do lines[i]:Hide() end
                used = 0
                if C.resetQuestCards then C.resetQuestCards() end
                scroll:Hide()
                frame:SetHeight(HEADER_H)
            else
                scroll:Show()
                scroll:SetHeight(math.max(1, a.toH - C.chromeH()))
                frame:SetHeight(a.toH)
            end
        else
            scroll:SetAlpha(1)
            if not frame.sizing and not s.collapsed then
                scroll:SetHeight(math.max(1, a.toH - C.chromeH()))
                frame:SetHeight(a.toH)
            end
            if a.sectionLine and a.sectionLine.mark and a.sectionLine.mark.SetRotation then
                a.sectionLine.mark:SetRotation(a.toRot)
            end
            if a.fadeLines then
                for _, l in ipairs(a.fadeLines) do l:SetAlpha(1) end
            end
        end
        updateScrollBar()
        syncItems()
    end

    local function stepAnim()
        if not anim or not frame or not frame:IsShown() or frame.sizing then
            C.cancelFoldAnim()
            return
        end
        local now = GetTime()
        local t = (now - anim.startT) / anim.dur
        if t >= 1 then
            finishAnim(anim)
            return
        end
        if now - (anim.lastTick or 0) < 0.015 then return end
        anim.lastTick = now
        local e = easeOutCubic(math.max(0, t))
        local curH = anim.fromH + (anim.toH - anim.fromH) * e
        local chrome = C.chromeH()
        if math.abs(curH - (anim.lastH or -1)) >= 0.5 then
            anim.lastH = curH
            frame:SetHeight(curH)
            scroll:SetHeight(math.max(1, curH - chrome))
        end
        if anim.kind == "tracker" then
            setHeadArrow(anim.fromRot + (anim.toRot - anim.fromRot) * e)
            local frac = anim.collapsing and (1 - e) or e
            scroll:SetAlpha(0.15 + 0.85 * frac)
            if head and head.line then
                head.line:Show()
                head.line:SetAlpha(frac)
            end
        else
            if anim.sectionLine and anim.sectionLine.mark and anim.sectionLine.mark.SetRotation then
                anim.sectionLine.mark:SetRotation(anim.fromRot + (anim.toRot - anim.fromRot) * e)
            end
            if anim.fadeLines then
                for _, l in ipairs(anim.fadeLines) do l:SetAlpha(e) end
            end
        end
    end

    function C.isFoldAnimating()
        return anim ~= nil
    end

    function C.cancelFoldAnim()
        if not anim then return end
        local a = anim
        anim = nil
        animDriver:SetScript("OnUpdate", nil)
        -- Stopped early (a refresh, the frame hidden): jump to where the animation was going, so the tracker is
        -- never left half folded, e.g. a bare header bar while it counts as open.
        if frame and not frame.sizing then
            finishAnim(a)
            return
        end
        if a.fadeLines then
            for _, l in ipairs(a.fadeLines) do l:SetAlpha(1) end
        end
        if a.sectionLine and a.sectionLine.mark and a.sectionLine.mark.SetRotation then
            a.sectionLine.mark:SetRotation(a.toRot)
        end
        if scroll then scroll:SetAlpha(1) end
        if head and head.line then
            head.line:SetAlpha(1)
            head.line:SetShown(not settings().collapsed)
        end
    end

    function C.setHeadArrow(rot)
        setHeadArrow(rot)
    end

    function C.animateTrackerFold(collapsing, fromH, toH, fromRot, toRot)
        if not frame then return end
        anim = {
            kind = "tracker",
            startT = GetTime(),
            dur = FOLD_DUR,
            fromH = fromH,
            toH = toH,
            fromRot = fromRot,
            toRot = toRot,
            collapsing = collapsing,
        }
        if scrollBar then scrollBar:Hide() end
        -- Sync item buttons once up front (collapsing updates big button and hides line buttons; expanding
        -- hides line buttons until finishAnim so they never float past the growing drawer).
        if collapsing then
            syncItems()
        elseif not InCombatLockdown() then
            for i = 1, #itemButtons do
                if itemButtons[i]:IsShown() then itemButtons[i]:Hide() end
                itemButtons[i].armedW = nil
            end
        else
            syncPending = true
        end
        scroll:Show()
        frame:SetHeight(fromH)
        scroll:SetHeight(math.max(1, fromH - C.chromeH()))
        animDriver:SetScript("OnUpdate", stepAnim)
        stepAnim()
    end

    function C.animateSectionFold(closing, fromH, toH, sectionLine, fadeLines)
        if not frame then return false end
        local fromRot = closing and (-math.pi / 2) or 0
        local toRot = closing and 0 or (-math.pi / 2)
        if math.abs(toH - fromH) < 1 and (not fadeLines or #fadeLines == 0) and not sectionLine then
            return false
        end
        anim = {
            kind = "section",
            startT = GetTime(),
            dur = SEC_DUR,
            fromH = fromH,
            toH = toH,
            fromRot = fromRot,
            toRot = toRot,
            sectionLine = sectionLine,
            fadeLines = fadeLines,
        }
        if math.abs(toH - fromH) >= 1 then
            if scrollBar then scrollBar:Hide() end
        else
            scroll:SetHeight(math.max(1, toH - C.chromeH()))
            updateScrollBar()
        end
        frame:SetHeight(fromH)
        scroll:SetHeight(math.max(1, fromH - C.chromeH()))
        C_Timer.After(0, syncItems)
        animDriver:SetScript("OnUpdate", stepAnim)
        stepAnim()
        return true
    end

    function C.finishRenderBody(y, fold)
        if C.syncFooter then C.syncFooter() end
        if y > LINE_GAP then y = y - LINE_GAP end
        content:SetHeight(math.max(y, 1))
        local chrome = C.chromeH()
        local h = frame.sizing and math.max(1, frame:GetHeight() - chrome) or math.min(y, MAX_HEIGHT)
        local targetH = chrome + h
        local maxScroll = math.max(0, y - h)
        if scroll:GetVerticalScroll() > maxScroll then scroll:SetVerticalScroll(maxScroll) end
        if not frame.sizing and fold and fold.kind == "tracker" then
            C.animateTrackerFold(false, fold.fromH or HEADER_H, targetH, fold.fromRot or 0, -math.pi / 2)
            return
        end
        if not frame.sizing and fold and fold.kind == "section" then
            local secLine, fadeLines
            if fold.key then
                for i = 1, used do
                    local l = lines[i]
                    if l.section == fold.key then
                        secLine = l
                        if not fold.closing then
                            fadeLines = {}
                            for j = i + 1, used do
                                if lines[j].section then break end
                                fadeLines[#fadeLines + 1] = lines[j]
                                lines[j]:SetAlpha(0)
                            end
                        end
                        break
                    end
                end
            end
            if C.animateSectionFold(fold.closing, fold.fromH or targetH, targetH, secLine, fadeLines) then
                return
            end
        end
        scroll:SetAlpha(1)
        scroll:SetHeight(math.max(h, 1))
        if not frame.sizing then
            frame:SetHeight(targetH)
        end
        updateScrollBar()
        -- Next frame, once the new lines have their positions.
        C_Timer.After(0, syncItems)
    end
end

-- /qtp test: a showcase of every kind of line with made-up quests (for screenshots), instead of the real log.
-- The lines carry no quest IDs: hovering and clicking them does nothing (section headers still fold).
local function renderDemo(s, fold)
    head.text:SetText("Tanaris")
    C.layoutHeader(17)
    if s.collapsed then
        -- (no pace strip while folded, as in the real tracker)
        C.footH = 0
        if C.foot then C.foot:Hide() end
        if fold and fold.kind == "tracker" and (fold.fromH or HEADER_H) > HEADER_H + 1 then
            C.animateTrackerFold(true, fold.fromH, HEADER_H, fold.fromRot or (-math.pi / 2), 0)
        else
            scroll:Hide()
            updateScrollBar()
            frame:SetHeight(HEADER_H)
            syncItems()
        end
        return
    end
    scroll:Show()
    local y, closed, l = 0, nil, nil
    local function section(key, label, count)
        y = C.cardEnd(y)
        if y > 0 then y = y + (C.lay.sectionGap or 4) end
        y, closed = addSection(y, "demo:" .. key, label, count)
        return not closed
    end
    -- Each quest on its card: a new quest closes the one before (4 apart), as the real tracker draws them.
    local function quest(title, level, o, color)
        o = o or {}
        o.chip, o.chipColor, o.abandon = tostring(level), { difficultyRGB(level) }, true
        if C.cardTop then y = C.cardEnd(y) + C.lay.questGap end
        y = C.cardBegin(y, o.chipColor)
        local top = y
        y, l = addLine(y, o.item and (ITEM_SIZE + 3) or 0, title, FONT_TITLE, color or C.questTitle, o)
        if o.item then
            wants[#wants + 1] = { questID = -1, item = o.item, line = l }
            y = math.max(y, top + ITEM_SIZE + LINE_GAP)
        end
    end
    local function sub(text, color, o)
        y = addLine(y, OBJ_INDENT, text, FONT_TEXT, color, o)
    end
    local function obj(text, frac)
        sub(text, C.objective, C.objectiveOpts(frac))
    end

    if section("turnin", L.QT_TURNIN, 2) then
        -- As R.turnin draws it: a card with the NPC's face, its quests (a check each), why, and what comes next.
        y = C.cardBegin(y, C.done)
        local top, ind = y, FACE_SIZE + 7
        y, l = addLine(y, 0, "Yeh'kinya", FONT_TITLE, C.done, { npc = 8579 })
        local nameH = math.ceil(l.text:GetStringHeight())
        l:SetHeight(nameH)
        y = top + nameH + LINE_GAP + 1
        y = addLine(y, ind, "Screecher Spirits", FONT_TEXT, C.text, { icon = C.check, iconSize = 11, iconColor = C.done })
        y = addLine(y, ind, "The Prophecy of Mosh'aru", FONT_TEXT, C.text, { icon = C.check, iconSize = 11, iconColor = C.done })
        y = addLine(y, ind, "Opens 2 new quests nearby", FONT_TEXT, C.dim)
        y = addLine(y, ind, L.QT_TURNIN_NEXT:format("The Ancient Egg"), FONT_TEXT, C.purple,
            { icon = C.arrow, iconSize = 9, iconColor = C.purple })
        y = C.cardEnd(math.max(y, top + FACE_SIZE + LINE_GAP), C.done)
    end
    if section("log", L.QT_IN_LOG, 4) then
        quest("Screecher Spirits", 45, { item = { itemID = 10699, tex = "Interface\\Icons\\INV_Misc_Herb_07" },
            right = L.QT_USE_NOW, rightColor = C.done })
        obj("Screecher spirits collected: 1/3", 1 / 3)
        sub("Starving Blisterpaw  |cff8f949e(Use the bramble on a dead one)|r", C.info,
            { icon = C.arrow, iconSize = 9, iconColor = C.info })
        quest("Wastewander Justice", 44)
        sub("Wastewander Bandit slain: 10/10", C.dim, { icon = C.check, iconAtlas = C.checkAtlas, strike = C.doneStrike })
        obj("Wastewander Thief slain: 6/10", 0.6)
        obj("Wastewander Assassin slain: 2/6", 2 / 6)
        quest("Water Pouch Bounty", 43)
        obj("Wastewander Water Pouch: 3/5  |cff8f949e32%|r", 0.6)
        sub("Buy: Refreshing Spring Water - Innkeeper Fizzgrimble", C.shop, { icon = C.coin, iconSize = 11 })
        quest("The Thirsty Goblin", 47, nil, C.done)
        sub(L.QT_COMPLETE .. "  |cff8f949eMarin Noggenfogger|r", C.done, { icon = C.check })
        y = C.cardEnd(y, C.done)
    end
    if section("dungeon", "Zul'Farrak  44-54", 3) then
        quest("Divino-matic Rod", 47, { right = "|T" .. C.partyIcon .. ":12:12|t|cff6be0803/3|r" })
        obj("Divino-matic Rod: 0/1", nil)
        sub("Sergeant Bly |cff6be080done|r  Kaelia 0/1", C.dim, { icon = C.partyIcon, iconSize = 11 })
        y = C.cardEnd(y) + C.lay.questGap
        y = addLine(y, 0, "Gahz'rilla", FONT_TEXT, { difficultyRGB(50) }, { icon = C.avail, iconSize = 13, right = "50" })
        y = addLine(y, C.markW, L.QT_LEADS_TO:format("Gahz'rilla"), FONT_TEXT, C.dim,
            { icon = C.arrow, iconSize = 9, iconColor = C.dim })
        y = addLine(y, 0, "Troll Temper", FONT_TEXT, { difficultyRGB(46) }, { icon = C.portal, iconSize = 13, right = "46" })
    end
    if section("shop", L.QT_SHOP, 1) then
        quest("Ice Cold in Stranglethorn", 40)
        sub(L.QT_QUEST_IN:format("Stranglethorn Vale"), C.dim)
        sub("Buy: Ice Cold Milk - Innkeeper Fizzgrimble", C.shop, { icon = C.coin, iconSize = 11 })
    end
    y = C.cardEnd(y)

    C.finishRenderBody(y, fold)
end

-- /qtp test: on - the showcase above and sample notifications; again - back to the real quests.
function C.toggleDemo()
    C.demo = not C.demo
    ns.say(L.QT_TITLE .. " - " .. (C.demo and L.QT_DEMO_ON or L.QT_DEMO_OFF))
    if C.demo and C.testNotifications then C.testNotifications() end
    queueRender(true)
end

function C.renderBody()
    if not frame then return end
    local fold = C.pendingFold
    C.pendingFold = nil
    if used > #lines then used = #lines end -- a pass cut short earlier must not leave `used` past the pool
    if C.perfOn then C.perfMark() end
    local s = settings()
    wipe(wants)
    C.hideBlizzQuestMessages(not dbError and s.enabled and s.lootToast and s.hideBlizzMsgs)
    if dbError or not s.enabled then
        C.cancelFoldAnim()
        C.clearTimerLines()
        C.armWeeklyTick(nil)
        -- (no route while the tracker is off: its map marks go too)
        if ns.Route then ns.Route.Clear() end
        frame:Hide()
        setBlizzardMuted(false)
        syncItems()
        return
    end
    -- Ours replaces Blizzard's: muted while ours is on (also catches blocks added since the last pass).
    setBlizzardMuted(true)
    readHere()
    C.refreshTimers()
    local collapsingNow = s.collapsed and fold and fold.kind == "tracker" and (fold.fromH or HEADER_H) > HEADER_H + 1
    if not fold then
        C.cancelFoldAnim()
    end
    if not collapsingNow then
        for i = 1, used do lines[i]:Hide() end
        used = 0
        C.resetQuestCards()
        C.renderedSections = {}
        if C.weeklyCard then C.weeklyCard:Hide() end
    end

    head.text:ClearAllPoints()
    head.text:SetWidth(0)
    head.text:SetText(areaName(here.area))
    -- The arrow is turned by the fold animation; a fold with nothing to animate sets it right away.
    if not (fold and fold.kind == "tracker") or (s.collapsed and not collapsingNow) then
        C.setHeadArrow(s.collapsed and 0 or -math.pi / 2)
        if head.line then
            head.line:SetAlpha(1)
            head.line:SetShown(not s.collapsed)
        end
    end
    frame:Show()
    if C.updateResize then C.updateResize() end
    if not frame.sizing then
        frame:SetWidth(WIDTH)
        scroll:SetWidth(WIDTH - 2 * PAD)
        content:SetWidth(WIDTH - 2 * PAD)
    end
    if C.demo then
        C.clearTimerLines()
        C.armWeeklyTick(nil)
        return renderDemo(s, fold)
    end

    if C.perfOn then C.perfMark("setup") end
    if indexState == nil then buildIndex() end
    local all, mine, others, tracked, buys = readLog(), {}, {}, {}, {}
    if C.perfOn then C.perfMark("read log") end
    local needShop = not s.collapsed or s.reminders
    for _, e in ipairs(all) do
        e.complete = C_QuestLog.IsComplete(e.id) and true or false
        e.buys = needShop and not e.complete and not here.inInstance and buysHere(e.id) or nil
        buys[e.id] = e.buys
        if logQuestHere(e) then
            mine[#mine + 1] = e
        elseif not s.collapsed then
            if isTracked(e) or C.hasTimer(e.id) then
                -- Tracked in the quest log or actively timed: shown wherever the player is.
                tracked[#tracked + 1] = e
            elseif e.buys then
                -- A quest of somewhere else that needs something sold here.
                others[#others + 1] = e
            end
        end
    end
    do
        local _, numQuests = C_QuestLog.GetNumQuestLogEntries()
        local questCount = type(numQuests) == "number" and numQuests or #all
        C.layoutHeader(questCount)
    end
    shopReminders(all, buys)
    -- Runs folded or not: it also tells when a weekly can be taken (again).
    local weeklyNote = C.weeklyCheck(all)
    C.keepUsedCheck()

    if s.collapsed then
        -- Folded: no pace strip (its height leaves C.chromeH()).
        C.footH = 0
        if C.foot then C.foot:Hide() end
        C.clearTimerLines()
        C.armWeeklyTick(nil)
        -- Folded: reminders still run and the big item button still offers the items of the quests here,
        -- without sorting/distance/turn-in calculations.
        local checklist = here.dungeon and dungeonChecklist() or { have = {}, inside = {}, drops = {} }
        lastChecklist = checklist
        dungeonReminders(checklist, mine)
        -- (the route's arrow still moves on: the plan is kept, so this is a few table reads)
        if ns.Route and ns.Arrow then
            if s.routeOrder ~= false and not here.inInstance then
                local level = UnitLevel("player")
                for _, e in ipairs(mine) do
                    e.later = not e.complete and tooHard(e.info.level or e.info.difficultyLevel, level) or false
                end
                ns.Route.Order(mine, playerPos(), here.area)
            else
                ns.Route.Clear()
            end
            ns.Arrow.Follow()
        end
        for _, e in ipairs(mine) do
            local item = questItem(e.id, e.complete)
            if item then wants[#wants + 1] = { questID = e.id, item = item, header = e.header, isOnMap = e.info and e.info.isOnMap } end
        end
        if collapsingNow then
            C.animateTrackerFold(true, fold.fromH, HEADER_H, fold.fromRot or (-math.pi / 2), 0)
        else
            scroll:Hide()
            updateScrollBar()
            frame:SetHeight(HEADER_H)
            syncItems()
        end
        return
    end

    if C.perfOn then C.perfMark("sort log") end
    -- Nearest first: the next objective still open, or the turn-in once complete.
    local pos = playerPos()
    C.sortPos = pos
    -- Too hard yet: listed last, left out of advice.
    local level = UnitLevel("player")
    for _, e in ipairs(mine) do
        e.later = not e.complete and tooHard(e.info.level or e.info.difficultyLevel, level) or false
    end
    for i, e in ipairs(mine) do
        e.order = i
        e.timed = C.hasTimer(e.id)
        e.dist = C.questDistance(e.id, e.complete and "turnin" or "objective", pos)
    end
    -- A route through the quests here (Route.lua): its step numbers order them; the rest follow, nearest first.
    if ns.Route then
        if s.routeOrder ~= false and not here.inInstance then
            ns.Route.Order(mine, pos, here.area)
        else
            for _, e in ipairs(mine) do e.routeStep = nil end
            ns.Route.Clear()
        end
        -- (the arrow on the route's next step: looked at once this redraw is over, the pickups below included)
        if ns.Arrow then ns.Arrow.Follow() end
    end
    table.sort(mine, function(a, b)
        if a.timed ~= b.timed then return a.timed end
        if a.timed and b.timed then
            local ta, tb = C.timeLeft(a.id) or 1e9, C.timeLeft(b.id) or 1e9
            if ta ~= tb then return ta < tb end
        end
        if a.later ~= b.later then return b.later end
        local ra, rb = a.routeStep, b.routeStep
        if ra ~= rb then
            if ra and rb then return ra < rb end
            return ra ~= nil
        end
        local da, db = a.dist or 1e9, b.dist or 1e9
        if da ~= db then return da < db end
        return a.order < b.order
    end)
    -- Finished quests worth turning in before going on (a note once per new advice).
    local advice = s.turnInAdvice and C.turnInAdvice(all, mine, pos) or nil
    C.adviceTold = C.adviceTold or {}
    if advice and not C.adviceTold[advice.key] and s.lootToast then
        C.adviceTold[advice.key] = true
        toast("turnin", { title = L.QT_TOAST_TURNIN:format(advice.name or "?"), sub = advice.reasons[1],
            color = C.done, npc = advice.npc })
    end
    local checklist = here.dungeon and dungeonChecklist() or { have = {}, inside = {}, drops = {} }
    lastChecklist = checklist
    -- Reminders run folded or not.
    dungeonReminders(checklist, mine)
    if C.perfOn then C.perfMark("advice") end
    scroll:Show()

    local y = 0
    local closed
    local R = {}
    -- Turn in first: the stop, why, and what it opens next.
    -- Hearth.lua: finished quests turned in near the inn, the Hearthstone ready, the player far from there.
    local hearthSkip
    if advice then
        hearthSkip = {}
        for _, q in ipairs(advice.quests) do hearthSkip[q.id] = true end
    end
    local hearth = s.hearthHint ~= false and ns.Hearth and ns.Hearth.Advice(all, mine, pos, hearthSkip) or nil
    local function drawHearth()
        local l
        y, l = addLine(y, 0, L.QT_HEARTH:format(hearth.name), FONT_TITLE, C.done,
            { icon = C.hearthIcon, iconSize = 13 })
        l.kind, l.hearth = "hearth", hearth
        local why = L.QT_HEARTH_SUB:format(#hearth.quests)
        if hearth.levelUp then why = why .. "  ·  " .. L.QT_HEARTH_LEVEL end
        y, l = addLine(y, C.markW, why, FONT_TEXT, C.dim, { icon = C.arrow, iconSize = 9, iconColor = C.dim })
        l.kind, l.hearth = "hearth", hearth
    end
    R.turnin = function()
        if not advice and not hearth then return false end
        y, closed = addSection(y, "turnin", L.QT_TURNIN, (advice and #advice.quests or 0) + (hearth and #hearth.quests or 0))
        if closed then return true end
        if hearth then
            drawHearth()
            if advice then y = y + C.lay.questGap end
        end
        if advice then
            local l
            -- A card like a finished quest's: the NPC's face at the left, its name, then one quest per line
            -- (a check each), why in one quiet line, and what it opens next - all in the column beside the face.
            y = C.cardBegin(y, C.done)
            local top = y
            local ind = FACE_SIZE + 7
            y, l = addLine(y, 0, advice.name or "?", FONT_TITLE, C.done, { npc = advice.npc })
            l.kind, l.advice = "turnin", advice
            -- The face reaches down beside the lines below: the name's line is only as tall as its text.
            local nameH = math.ceil(l.text:GetStringHeight())
            l:SetHeight(nameH)
            y = top + nameH + LINE_GAP + 1
            for _, q in ipairs(advice.quests) do
                y, l = addLine(y, ind, q.title, FONT_TEXT, C.text, { icon = C.check, iconSize = 11, iconColor = C.done })
                l.kind, l.advice = "turnin", advice
            end
            y, l = addLine(y, ind, table.concat(advice.reasons, "  ·  "), FONT_TEXT, C.dim)
            l.kind, l.advice = "turnin", advice
            if #advice.next > 0 then
                local n = {}
                for i = 1, math.min(3, #advice.next) do
                    n[i] = field(QDB.Quest, advice.next[i], "name") or ("#" .. advice.next[i])
                end
                if #advice.next > 3 then n[#n + 1] = "..." end
                y, l = addLine(y, ind, L.QT_TURNIN_NEXT:format(table.concat(n, ", ")), FONT_TEXT, C.purple,
                    { icon = C.arrow, iconSize = 9, iconColor = C.purple })
                l.kind, l.advice = "turnin", advice
            end
            y = C.cardEnd(math.max(y, top + FACE_SIZE + LINE_GAP), C.done)
        end
        return true
    end
    -- Inside a dungeon, what is easy to miss (including WWT wishlist drops from bosses here).
    R.missable = function()
        local wishedDrops = (here.dungeon and s.wwtIntegration ~= false and C.wwtWishlistForDungeon)
            and C.wwtWishlistForDungeon() or {}
        local missable = #checklist.have + #checklist.inside + #checklist.drops + #wishedDrops
        if missable == 0 then return false end
        y, closed = addSection(y, "missable", L.QT_MISSABLE, missable)
        if not closed then
            local function row(text, color, entry)
                local l
                y, l = addLine(y, 0, text, FONT_TEXT, color, { icon = C.dot, iconSize = 5, iconColor = color })
                l.kind, l.questID, l.title = "avail", entry.id, entry.name
            end
            for _, w in ipairs(wishedDrops) do
                local l
                y, l = addLine(y, 0, L.QT_WWT_WISH:format(w.name, w.bossName or "?"), FONT_TEXT, C.accent,
                    { icon = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_1", iconSize = 11 })
                l.kind, l.wwtWish = "wwt_wish", w
            end
            for _, r in ipairs(checklist.have) do row(L.QT_HAVE_ITEM:format(r.item[2] or "?", r.name), C.warn, r) end
            for _, r in ipairs(checklist.inside) do
                row(L.QT_TAKE_INSIDE:format(r.name, journalText(r.id, r.entry, "pickup") or "?"), C.accent, r)
            end
            for _, r in ipairs(checklist.drops) do row(L.QT_LOOT:format(journalItem(r.item) or "?", r.name), C.text, r) end
        end
        return true
    end

    for _, e in ipairs(tracked) do
        e.later = not e.complete and tooHard(e.info.level or e.info.difficultyLevel, level) or false
        e.timed = C.hasTimer(e.id)
        e.dist = C.questDistance(e.id, e.complete and "turnin" or "objective", pos)
        local fa = e.complete and finisherAreas(e.id)
        local z = fa and next(fa) or questZone(e.id)
        e.where = z and areaName(z) or nil
    end
    table.sort(tracked, function(a, b)
        if a.timed ~= b.timed then return a.timed end
        if a.timed and b.timed then
            local ta, tb = C.timeLeft(a.id) or 1e9, C.timeLeft(b.id) or 1e9
            if ta ~= tb then return ta < tb end
        end
        local da, db = a.dist or 1e9, b.dist or 1e9
        if da ~= db then return da < db end
        return (a.info.title or "") < (b.info.title or "")
    end)

    -- Dungeon quests and the quests leading to them: under the dungeon's name (an option; not inside that dungeon,
    -- where the header already names it).
    -- Only dungeons the player is in the level range of. With the Dungeon Journal: its ranges, and also the quests
    -- still to be taken; without it, the quests in the log whose dungeon quest is neither grey nor too hard.
    local groups, byDungeon = {}, {}
    local plan = s.groupDungeons ~= false and C.dungeonPlan(level) or nil
    local function groupOf(key, label, sectionKey)
        local g = byDungeon[key]
        if not g then
            g = { key = sectionKey, label = label, list = {}, avail = {} }
            byDungeon[key] = g
            groups[#groups + 1] = g
        end
        return g
    end
    if plan then
        for _, key in ipairs(plan.order) do
            local pg = plan.groups[key]
            if #pg.avail > 0 then
                groupOf(key, ("%s  %d-%d"):format(pg.label, pg.lo, pg.hi), "dungeon:" .. key).avail = pg.avail
            end
        end
    end
    local function inRangeFallback(area, id)
        local ql = field(QDB.Quest, id, "questLevel")
        local dq = id
        for _ = 1, 15 do
            local z = field(QDB.Quest, dq, "zoneOrSort")
            if type(z) == "number" and z > 0 and canon(z) == area then break end
            dq = field(QDB.Quest, dq, "nextQuestInChain")
            if type(dq) ~= "number" or dq <= 0 then break end
            ql = field(QDB.Quest, dq, "questLevel") or ql
        end
        if type(ql) ~= "number" then return false end
        local green = ns.QuestTrivialRange()
        return not tooHard(ql, level) and level - ql <= green
    end
    local function pullDungeon(list)
        if s.groupDungeons == false then return list end
        local keep = {}
        for _, e in ipairs(list) do
            local g
            if plan then
                local key = plan.owner[e.id]
                local pg = key and plan.groups[key]
                if pg then
                    g = groupOf(key, ("%s  %d-%d"):format(pg.label, pg.lo, pg.hi), "dungeon:" .. key)
                end
            else
                local area = C.questDungeon(e.id)
                if area and not (here.dungeon and here.area == area) and inRangeFallback(area, e.id) then
                    g = groupOf(area, areaName(area) or "?", "dungeon:" .. area)
                end
            end
            if g then g.list[#g.list + 1] = e else keep[#keep + 1] = e end
        end
        return keep
    end
    -- Weeklies in the log: pinned in their own section at the top instead of where they would be.
    local weeklyLog = {}
    if not (s.sectionHidden or {}).weekly then
        for _, e in ipairs(all) do
            if C.isWeekly(e.id, e.info.title) then
                C.weeklyRoutes(e)
                e.later = false
                e.timed = C.hasTimer(e.id)
                e.dist = e.dist or C.questDistance(e.id, e.complete and "turnin" or "objective", pos)
                weeklyLog[#weeklyLog + 1] = e
            end
        end
        if #weeklyLog > 0 then
            local function unpin(list)
                local keep = {}
                for _, e in ipairs(list) do
                    if not C.isWeekly(e.id, e.info.title) then keep[#keep + 1] = e end
                end
                return keep
            end
            mine, tracked = unpin(mine), unpin(tracked)
        end
    else
        weeklyNote = nil
    end
    -- Important quests in the log (Tier 0.5, attunements, the Sleeping Bag): pinned in their own section, shown only
    -- while there are some.
    local importantLog = {}
    if not (s.sectionHidden or {}).important then
        local pinned = {}
        for _, e in ipairs(all) do
            if not pinned[e.id] and not C.isWeekly(e.id, e.info.title) and C.isImportant(e.id) then
                pinned[e.id] = true
                e.later = false
                e.timed = C.hasTimer(e.id)
                e.dist = e.dist or C.questDistance(e.id, e.complete and "turnin" or "objective", pos)
                importantLog[#importantLog + 1] = e
            end
        end
        if #importantLog > 0 then
            local function unpin(list)
                local keep = {}
                for _, e in ipairs(list) do
                    if not pinned[e.id] then keep[#keep + 1] = e end
                end
                return keep
            end
            mine, tracked = unpin(mine), unpin(tracked)
        end
    end
    local hereList = here.dungeon and mine or pullDungeon(mine)
    tracked = pullDungeon(tracked)
    -- Inside a dungeon only what can be done here: quests of the open world and of other dungeons are left out
    -- (a timed quest stays, so its clock is still seen). Quests of this dungeon are in hereList already.
    if here.dungeon then
        local keep = {}
        for _, e in ipairs(tracked) do
            if e.timed then keep[#keep + 1] = e end
        end
        tracked = keep
        wipe(groups)
    end

    -- The quest items of quests not drawn (a folded or hidden section): still offered on the big button.
    local function offerItems(list)
        for _, e in ipairs(list) do
            local item = questItem(e.id, e.complete)
            if item then wants[#wants + 1] = { questID = e.id, item = item, header = e.header, isOnMap = e.info and e.info.isOnMap } end
        end
    end
    local function questSection(key, label, list)
        y, closed = addSection(y, key, label, #list)
        if not closed then
            for i, e in ipairs(list) do y = addLogQuest(y, e) + (i < #list and 5 or 0) end
        else
            offerItems(list)
        end
    end

    -- A quest still to be taken: "!", or a portal when picked up inside the dungeon; a second line for a chain step
    -- (the dungeon quest it opens) or a drop (what to loot).
    local function drawTake(r)
        local l
        local color = r.level and { difficultyRGB(r.level) } or C.text
        y, l = addLine(y, 0, r.name, FONT_TEXT, color, {
            icon = r.inside and C.portal or C.avail, iconSize = 13,
            right = r.level and tostring(r.level) or nil })
        l.kind, l.questID, l.title, l.take = "avail", r.id, r.name, r
        local sub = (r.leads and L.QT_LEADS_TO:format(r.leads)) or r.loot
        if sub then
            y, l = addLine(y, C.markW, sub, FONT_TEXT, C.dim, { icon = C.arrow, iconSize = 9, iconColor = C.dim })
            l.kind, l.questID, l.title, l.take = "avail", r.id, r.name, r
        end
    end

    -- Inside a dungeon: the section is named after it, and under its quests in the log come the ones to be taken
    -- here (from a giver inside, or an item that drops here).
    local takeHere = {}
    if here.dungeon and not (s.sectionHidden or {}).log then
        for _, r in ipairs(checklist.inside) do
            takeHere[#takeHere + 1] = { id = r.id, name = r.name, level = r.entry.q.level, inside = true,
                dungeon = r.entry.dungeon, here = true }
        end
        for _, r in ipairs(checklist.drops) do
            takeHere[#takeHere + 1] = { id = r.id, name = r.name, level = r.entry.q.level, inside = true,
                dungeon = r.entry.dungeon, here = true, loot = journalItem(r.item) }
        end
        checklist = { have = checklist.have, inside = {}, drops = {} }
    end

    -- Weekly quests: the ones in the log, then the watched one still to be taken (click: to its giver) or done
    -- this week (with the time to the reset).
    -- Weekly: a card of its own at the top - the quest's name with a gold meter of the items got (its track the
    -- same gold, lighter), each item with the dungeon it drops in (click: the entrance on the map), the turn-in once
    -- complete; not in the log, where to take it or when it can be taken again.
    R.weekly = function()
        local count = #weeklyLog + (weeklyNote and 1 or 0)
        if count == 0 then
            C.armWeeklyTick(nil)
            return false
        end
        local top = y
        local IN = 8
        local s = settings()
        -- Done this week and the player asked not to see it: nothing until the reset (the tick redraws then).
        if s.weeklyHideDone and #weeklyLog == 0 and weeklyNote and weeklyNote.done then
            C.armWeeklyTick(C.weeklyResetSeconds())
            return false
        end
        if C.renderedSections then C.renderedSections[#C.renderedSections + 1] = "weekly" end
        -- Head: the label, folds on click, and the weekly reset countdown on the right.
        local l
        local resetSec = C.weeklyResetSeconds()
        local weeklyDone = #weeklyLog == 0 and weeklyNote and weeklyNote.done and true or false
        -- Done this week: folds by itself once (a click still opens it), and opens again after the reset.
        if weeklyDone then
            if s.weeklyFoldedFor ~= s.weeklyDoneUntil then
                s.weeklyFoldedFor = s.weeklyDoneUntil
                s.closed.weekly = true
            end
        elseif s.weeklyFoldedFor then
            s.weeklyFoldedFor = nil
            s.closed.weekly = nil
        end
        local closed = s.closed.weekly
        local short = C.weeklyShortTime(resetSec)
        y, l = addLine(y + 5, IN, weeklyDone and L.QT_WEEKLY_HEAD_DONE or L.QT_WEEKLY_HEAD, FONT_TEXT, C.dim, {
            icon = C.arrow, iconSize = 10, iconColor = C.accent, rotate = closed and 0 or -math.pi / 2,
            right = (weeklyDone and short) and L.QT_WEEKLY_AGAIN:format(short) or short,
            rightColor = C.weeklyTimerColor(resetSec, weeklyDone), rightPad = IN })
        l.section = "weekly"
        l.weeklyDone = weeklyDone or nil
        C.armWeeklyTick(resetSec)
        if closed then
            offerItems(weeklyLog)
        else
            for i, e in ipairs(weeklyLog) do
                if i > 1 then y = y + 4 end
                local title = (e.info.title or ("#" .. e.id)):gsub("^In Demand %- ", "")
                local done, total = 0, 0
                local objs = C_QuestLog.GetQuestObjectives(e.id) or {}
                for _, obj in ipairs(objs) do
                    if obj.text and obj.text ~= "" then
                        total = total + 1
                        if obj.finished then done = done + 1 end
                    end
                end
                y, l = addLine(y + 1, IN, title, FONT_TITLE, e.complete and C.done or C.title, {
                    bar = total > 0 and (e.complete and 1 or done / total) or nil, barH = 4,
                    barColor = e.complete and C.done or C.accent,
                    barTrack = e.complete and { C.done[1], C.done[2], C.done[3], 0.2 }
                        or { C.accent[1], C.accent[2], C.accent[3], 0.2 } })
                l.kind, l.questID, l.title, l.head = "quest", e.id, e.info.title, true
                y = y + 5
                if e.complete then
                    local by = field(QDB.Quest, e.id, "finishedBy")
                    local who = type(by) == "table" and names(QDB.Npc, by[1]) or ""
                    y, l = addLine(y, IN, L.QT_WEEKLY_TURNIN:format(who ~= "" and who or "Pix Xizzix"), FONT_TEXT,
                        C.text, { icon = C.check, iconSize = 12 })
                    l.kind, l.questID, l.title = "quest", e.id, e.info.title
                else
                    local oi, texts = 0, {}
                    for _, obj in ipairs(objs) do
                        if obj.text and obj.text ~= "" then texts[#texts + 1] = obj.text end
                    end
                    local routeOf = C.weeklyAssign(e.id, texts)
                    for _, obj in ipairs(objs) do
                        if obj.text and obj.text ~= "" then
                            oi = oi + 1
                            local item = obj.text:gsub(":%s*%d+%s*/%s*%d+%s*$", "")
                            local route = routeOf[oi]
                            if obj.finished then
                                y, l = addLine(y + 2, IN + 4, item, FONT_TEXT, C.dim, { icon = C.check, iconSize = 12 })
                                l.kind, l.questID, l.title = "quest", e.id, e.info.title
                            else
                                -- The dungeon in its own dim column on the right, so the items line up.
                                y, l = addLine(y + 2, IN + 4, item, FONT_TEXT, C.text, {
                                    icon = route and C.portal or C.dot, iconSize = route and 12 or 5,
                                    iconColor = route and { 1, 1, 1 } or C.accent,
                                    right = route and route.dungeon or nil, rightColor = C.dim, rightPad = IN })
                                if route then
                                    l.kind, l.route, l.questID = "route", route, e.id
                                else
                                    l.kind, l.questID, l.title = "quest", e.id, e.info.title
                                end
                            end
                        end
                    end
                end
            end
            local w = weeklyNote
            if w then
                if #weeklyLog > 0 then y = y + 4 end
                y, l = addLine(y + 1, IN, w.name, FONT_TITLE, w.done and C.dim or C.title)
                l.kind, l.questID, l.title = "avail", w.id, w.name
                if w.done then
                    y, l = addLine(y, IN, L.QT_WEEKLY_AGAIN:format(w.resetIn or "?"), FONT_TEXT, C.dim,
                        { icon = C.check, iconSize = 12 })
                    l.kind, l.questID, l.title = "avail", w.id, w.name
                else
                    local take = { id = w.id, name = w.name, level = C.WEEKLY_LEVEL }
                    l.take = take
                    y, l = addLine(y, IN, L.QT_WEEKLY_FROM:format(w.giver), FONT_TEXT, C.text,
                        { icon = C.avail, iconSize = 13 })
                    l.kind, l.questID, l.title, l.take = "avail", w.id, w.name, take
                end
            end
        end
        y = y + 6
        -- The card behind the lines: a faint gold wash, a gold strip on the left, a thin gold border.
        local card = C.weeklyCard
        if not card then
            card = CreateFrame("Frame", nil, content, BackdropTemplateMixin and "BackdropTemplate" or nil)
            card.strip = card:CreateTexture(nil, "BORDER")
            card.strip:SetPoint("TOPLEFT", 1, -1)
            card.strip:SetPoint("BOTTOMLEFT", 1, 1)
            card.strip:SetWidth(2)
            C.weeklyCard = card
        end
        local a = C.accent
        card:SetFrameLevel(math.max(0, content:GetFrameLevel()))
        if card.SetBackdrop then
            card:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
            card:SetBackdropColor(a[1], a[2], a[3], 0.06)
            card:SetBackdropBorderColor(a[1], a[2], a[3], 0.3)
        end
        card.strip:SetColorTexture(a[1], a[2], a[3], 0.9)
        card:ClearAllPoints()
        card:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -top)
        card:SetSize(WIDTH - 2 * PAD, y - top)
        card:Show()
        return true
    end
    R.log = function()
        -- Nothing here to show: no header with a zero.
        if #hereList + #takeHere == 0 then return false end
        local label = here.dungeon and (C.currentJournalDungeon() or areaName(here.area)) or L.QT_IN_LOG
        y, closed = addSection(y, "log", label, #hereList + #takeHere)
        if closed then
            offerItems(hereList)
        else
            for i, e in ipairs(hereList) do
                y = addLogQuest(y, e) + ((i < #hereList or #takeHere > 0) and C.lay.questGap or 0)
            end
            for _, r in ipairs(takeHere) do drawTake(r) end
        end
        return true
    end
    -- On the way (Route.lua): quests to take whose giver is close to the route through the quests here, so nothing
    -- needs a trip back. "!" lines like the dungeons' quests to take (click: waypoint to that giver, right-click:
    -- the quest's details).
    R.pickup = function()
        if not (ns.Route and s.routeOrder ~= false and s.routePickups ~= false) or here.inInstance or C.demo then
            return false
        end
        local list = ns.Route.Pickups(pos, UnitLevel("player") or 1)
        if #list == 0 then return false end
        y, closed = addSection(y, "pickup", L.QT_SEC_PICKUP, #list)
        if closed then return true end
        for _, r in ipairs(list) do
            local l
            y, l = addLine(y, 0, r.name, FONT_TEXT, r.level and { difficultyRGB(r.level) } or C.text, {
                icon = C.avail, iconSize = 13, right = r.level and tostring(r.level) or nil })
            l.kind, l.questID, l.title, l.take = "avail", r.id, r.name, r
            local sub = L.QT_PICKUP_SUB:format(r.giver, math.floor(r.detour + 0.5))
            if r.shared and r.with then
                -- (the same mobs as a quest of the route: both done in one go)
                local w = field(QDB.Quest, r.with, "name")
                sub = sub .. "  ·  " .. L.QT_PICKUP_SHARED:format(w or ("#" .. r.with))
            elseif r.fits then
                sub = sub .. "  ·  " .. L.QT_PICKUP_FITS
            end
            -- (the step numbers are on the quests here: not while that section is folded or hidden)
            local logShown = not ((s.sectionHidden or {}).log or (s.closed or {}).log)
            if r.step and logShown then sub = sub .. "  ·  " .. L.QT_PICKUP_BEFORE:format(r.step) end
            y, l = addLine(y, C.markW, sub, FONT_TEXT, C.dim, { icon = C.arrow, iconSize = 9, iconColor = C.dim })
            l.kind, l.questID, l.title, l.take = "avail", r.id, r.name, r
        end
        return true
    end
    -- Where next (Next.lua): the zone runs dry - the zones with the most quests to take for this level, each with
    -- where to start (click: waypoint there; /qtp where shows it any time for a while).
    R.next = function()
        if not ns.Next or s.whereNext == false or here.inInstance or C.demo then return false end
        local lv = UnitLevel("player") or 1
        local forced = GetTime() < (ns.Next.forcedUntil or 0)
        -- (work still here or in the log: not even worked out)
        if not forced and ns.Next.Busy(mine, all, lv) then return false end
        local list, hereCount = ns.Next.List(pos, lv)
        if #list == 0 then return false end
        if not forced and hereCount >= 2 then return false end
        y, closed = addSection(y, "next", L.QT_SEC_NEXT, #list)
        if closed then return true end
        for _, z in ipairs(list) do
            local l
            y, l = addLine(y, 0, z.name, FONT_TITLE, C.questTitle,
                { icon = C.mapIcon, iconSize = 13, right = L.QT_NEXT_COUNT:format(z.count) })
            l.kind, l.nextZone = "next", z
            local sub = L.QT_NEXT_START:format(z.hub.label)
            if z.seconds then sub = sub .. "  ·  " .. L.QT_NEXT_TIME:format(math.max(1, math.floor(z.seconds / 60 + 0.5))) end
            if z.other then sub = sub .. "  ·  " .. L.QT_NEXT_OTHER end
            y, l = addLine(y, C.markW, sub, FONT_TEXT, C.dim, { icon = C.arrow, iconSize = 9, iconColor = C.dim })
            l.kind, l.nextZone = "next", z
        end
        return true
    end
    -- One section per dungeon: its quests in the log, then the ones still to be taken ("!", a portal when picked
    -- up inside the dungeon; click: where to get it).
    R.dungeons = function()
        if #groups == 0 then return false end
        for i, g in ipairs(groups) do
            if i > 1 then y = y + (C.lay.sectionGap or 4) end
            y, closed = addSection(y, g.key, g.label, #g.list + #g.avail)
            if closed then
                offerItems(g.list)
            else
                for j, e in ipairs(g.list) do y = addLogQuest(y, e) + ((j < #g.list or #g.avail > 0) and C.lay.questGap or 0) end
                for _, r in ipairs(g.avail) do drawTake(r) end
            end
        end
        return true
    end
    R.important = function()
        if #importantLog == 0 then return false end
        questSection("important", L.QT_IMPORTANT, importantLog)
        return true
    end
    R.tracked = function()
        if #tracked == 0 then return false end
        questSection("tracked", L.QT_TRACKED, tracked)
        return true
    end
    -- Quests of somewhere else that need something sold here.
    R.shop = function()
        if #others == 0 then return false end
        y, closed = addSection(y, "shop", L.QT_SHOP, #others)
        if not closed then
            for i, e in ipairs(others) do
                local level = e.info.level or e.info.difficultyLevel
                local l
                y = C.cardBegin(y, { difficultyRGB(level) })
                y, l = addLine(y, 0, e.info.title or ("#" .. e.id), FONT_TITLE, C.questTitle,
                    { chip = tostring(level or "?"), chipColor = { difficultyRGB(level) }, abandon = true })
                l.kind, l.questID, l.title = "quest", e.id, e.info.title
                local ind = OBJ_INDENT
                local z = questZone(e.id)
                if z then
                    y, l = addLine(y, ind, L.QT_QUEST_IN:format(areaName(z)), FONT_TEXT, C.dim, { flat = true })
                end
                for _, b in ipairs(e.buys) do
                    y, l = addLine(y, ind, buyText(b), FONT_TEXT, C.shop, { icon = C.coin, iconSize = 11 })
                    l.kind, l.questID, l.title, l.buy = "buy", e.id, e.info.title, b
                end
                y = C.cardEnd(y)
                if i < #others then y = y + C.lay.questGap end
            end
        end
        return true
    end

    -- The sections in the player's order; hidden ones are left out (their quest items still offered).
    local hidden = s.sectionHidden or {}
    if C.perfOn then C.perfMark("prepare") end
    for _, key in ipairs(C.sectionOrder()) do
        if hidden[key] then
            if key == "log" then
                offerItems(hereList)
            elseif key == "tracked" then
                offerItems(tracked)
            elseif key == "dungeons" then
                for _, g in ipairs(groups) do offerItems(g.list) end
            end
        elseif R[key] then
            local start = y
            if y > 0 then y = y + (C.lay.sectionGap or 4) end
            if not R[key]() then y = start end
            if C.perfOn then C.perfMark(key) end
        end
    end

    if y == 0 then
        -- Empty zone / no visible quests: keep the body open with a clear message so the tracker
        -- never looks collapsed and the bottom-right resize handle stays clear of the header.
        y = 8
        local mainMsg = #all == 0 and L.QT_EMPTY_LOG or L.QT_EMPTY_ZONE:format(areaName(here.area))
        local subMsg = #all == 0 and L.QT_EMPTY_HINT_LOG or L.QT_EMPTY_HINT_OTHER:format(#all)
        y = addLine(y, 0, mainMsg, FONT_TITLE, C.text, { flat = true, center = true })
        y = y + 3
        y = addLine(y, 0, subMsg, FONT_TEXT, C.dim, { flat = true, center = true })
        y = math.max(y + 8, 52)
    end

    C.finishRenderBody(y, fold)
    C.armTimerTick()
    if C.perfOn then C.perfMark("finish") end
end

-- An error part way through the refresh used to leave the lines drawn but the frame a bare header bar (the height
-- is set last), with nothing said when Lua errors are hidden. Report it in the error window, and still open the
-- tracker over what was drawn.
-- /qtp perf: how much time the tracker's own work takes (each event, the redraw, the item checks), measured only
-- while switched on - off, it costs one flag test. Printed when switched off again.
do
    local stats, since = {}, nil
    function C.perfAdd(key, ms)
        local s = stats[key]
        if not s then
            s = { n = 0, total = 0, max = 0 }
            stats[key] = s
        end
        s.n, s.total = s.n + 1, s.total + ms
        if ms > s.max then s.max = ms end
    end
    -- The parts of one render: the time since the last mark under "render/<name>" (no name: the render starts).
    local markAt
    function C.perfMark(name)
        local t = debugprofilestop()
        if name and markAt then C.perfAdd("render/" .. name, t - markAt) end
        markAt = t
    end
    -- A lap: the time since t0 under key; returns now (the next lap's start).
    function C.perfLap(key, t0)
        local t = debugprofilestop()
        C.perfAdd(key, t - t0)
        return t
    end
    -- Runs fn(...) and counts its time under key when measuring.
    local function counted(key, t0, ...)
        C.perfAdd(key, debugprofilestop() - t0)
        return ...
    end
    function C.perfRun(key, fn, ...)
        if not C.perfOn then return fn(...) end
        return counted(key, debugprofilestop(), fn(...))
    end
    -- (for the other files: ns.Perf.run(key, fn, ...) measures while on; ns.Perf.wrap(key, fn) gives fn measured)
    ns.Perf = { run = function(...) return C.perfRun(...) end, on = function() return C.perfOn == true end }
    function C.perfToggle()
        if not debugprofilestop then return end
        if not C.perfOn then
            wipe(stats)
            since, markAt = GetTime(), nil
            if UpdateAddOnMemoryUsage and GetAddOnMemoryUsage then
                UpdateAddOnMemoryUsage()
                C.perfMem0 = GetAddOnMemoryUsage("QuestTrackerPro")
            end
            C.perfOn = true
            print("|cff66ccffQTP|r perf: measuring. Play a while, then /qtp perf again for the results.")
            return
        end
        C.perfOn = false
        local secs = math.max(1, GetTime() - (since or GetTime()))
        local keys, sum = {}, 0
        for k, s in pairs(stats) do
            keys[#keys + 1] = k
            -- (the parts of a render are in the render's own time already)
            if k:sub(1, 7) ~= "render/" and k:sub(1, 5) ~= "card/" and k ~= "arrow repath" and k ~= "arrow next step"
                and k ~= "route" and k ~= "route pickups" and k ~= "footer" then
                sum = sum + s.total
            end
        end
        table.sort(keys, function(a, b) return stats[a].total > stats[b].total end)
        -- (in chat as before, and in a window, every line, selected for Ctrl+C)
        local lines = {}
        local meta = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
        lines[1] = ("Quest Tracker Pro %s perf: %.0f s, %.1f ms in all (%.2f ms per second)"):format(
            meta and meta("QuestTrackerPro", "Version") or "?", secs, sum, sum / secs)
        for i = 1, #keys do
            local s = stats[keys[i]]
            lines[#lines + 1] = ("  %s: %d x, %.1f ms (avg %.2f, max %.2f)"):format(keys[i], s.n, s.total,
                s.total / s.n, s.max)
        end
        lines[#lines + 1] = "  (in all counts each moment once: route, footer, card/... are inside render, arrow repath/next step inside arrow)"
        -- Memory: at the start, now, and after a full garbage collection (what is really kept; the rest was garbage
        -- not collected yet). The collection is a one-off stall of the game, only here.
        if UpdateAddOnMemoryUsage and GetAddOnMemoryUsage then
            UpdateAddOnMemoryUsage()
            local now = GetAddOnMemoryUsage("QuestTrackerPro") or 0
            collectgarbage("collect")
            UpdateAddOnMemoryUsage()
            local kept = GetAddOnMemoryUsage("QuestTrackerPro") or 0
            lines[#lines + 1] = ("  memory: %.0f KB at start, %.0f KB now, %.0f KB kept after a collection"):format(
                C.perfMem0 or 0, now, kept)
            lines[#lines + 1] = ("  all addons' Lua memory after it: %.0f KB"):format(collectgarbage("count"))
        end
        print("|cff66ccffQTP|r " .. lines[1])
        -- (in chat the main entries; the parts of a render and of a card only in the window)
        local shown = 0
        for i = 2, #lines do
            local l = lines[i]
            if shown < 15 and not (l:find("^  render/") or l:find("^  card/")) then
                print(l)
                shown = shown + 1
            end
        end
        if ns.ShowText then ns.ShowText("Quest Tracker Pro - /qtp perf", table.concat(lines, "\n")) end
    end
end

-- The levelling pace strip pinned under the list (Pace.lua): XP an hour, the time to the next level and the XP
-- waiting in finished quests. Outside the scroll area, so it stays at the bottom; its height is part of C.chromeH()
-- while shown, so sizing, resizing and the fold animation all leave room for it.
do
    local foot
    local function footActive()
        local s = settings()
        return s.paceFooter ~= false and not s.collapsed and ns.Pace ~= nil and ns.Pace.Active() or false
    end
    local function footHeight()
        local f = _G[FONT_TEXT]
        local _, size = f and f:GetFont()
        return math.floor((size or 12) + 10)
    end
    local paint
    local function paintBody()
        local a, d, ok = C.accent or C.dim, C.dim, C.done or { 0.4, 1, 0.4 }
        local P = ns.Pace
        local st = P.Stats()
        foot.line:SetColorTexture(a[1], a[2], a[3], 0.35)
        foot.text:SetTextColor(d[1], d[2], d[3])
        foot.text:SetText(P.Line(st) or "")
        local right, green = P.Right(st)
        foot.right:SetText(right or "")
        if green then
            foot.right:SetTextColor(ok[1], ok[2], ok[3])
        else
            foot.right:SetTextColor(d[1], d[2], d[3])
        end
        -- (the right text never takes more than half the strip: the pace keeps its room)
        local fw = foot:GetWidth() or 0
        foot.paintedW = fw
        if right and fw > 0 then
            foot.right:SetWidth(math.min(foot.right:GetStringWidth() + 2, fw * 0.5))
        end
    end
    function C.buildFooter()
        foot = CreateFrame("Frame", nil, frame)
        foot:SetPoint("TOPLEFT", scroll, "BOTTOMLEFT", 0, 0)
        foot:SetPoint("TOPRIGHT", scroll, "BOTTOMRIGHT", 0, 0)
        foot:SetHeight(1)
        foot:EnableMouse(true)
        if foot.SetHitRectInsets then foot:SetHitRectInsets(0, 18, 0, 0) end -- the resize grip keeps its corner
        foot.line = foot:CreateTexture(nil, "ARTWORK")
        foot.line:SetPoint("TOPLEFT", 0, -2)
        foot.line:SetPoint("TOPRIGHT", 0, -2)
        foot.line:SetHeight(1)
        -- One line of text: the pace on the left, handing in on the right.
        foot.right = foot:CreateFontString(nil, "OVERLAY", FONT_TEXT)
        foot.right:SetPoint("BOTTOMRIGHT", foot, "BOTTOMRIGHT", -20, 3) -- (the resize grip keeps its corner)
        foot.right:SetJustifyH("RIGHT")
        foot.right:SetWordWrap(false)
        foot.text = foot:CreateFontString(nil, "OVERLAY", FONT_TEXT)
        foot.text:SetPoint("BOTTOMLEFT", foot, "BOTTOMLEFT", 2, 3)
        foot.text:SetPoint("RIGHT", foot.right, "LEFT", -6, 0)
        foot.text:SetJustifyH("LEFT")
        foot.text:SetWordWrap(false)
        paint = function() return C.perfRun("footer", paintBody) end
        -- (a new width re-caps the right text; a height change comes with a render that paints anyway)
        foot:SetScript("OnSizeChanged", function()
            if (C.footH or 0) > 0 and foot:GetWidth() ~= foot.paintedW then paint() end
        end)
        foot:SetScript("OnEnter", function(self)
            if not ns.Pace then return end
            GameTooltip:SetOwner(self, C.tipSideFor(self) == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
            ns.Pace.Tooltip(GameTooltip)
            GameTooltip:Show()
        end)
        foot:SetScript("OnLeave", function() ns.HideTooltip() end)
        foot:Hide()
        -- It goes with the list: hidden with it, faded with it, and out of the way while the list is too short
        -- for it (the first moments of the unfold animation).
        scroll:HookScript("OnHide", function() foot:Hide() end)
        scroll:HookScript("OnShow", function() foot:SetShown((C.footH or 0) > 0) end)
        hooksecurefunc(scroll, "SetAlpha", function(_, alpha) foot:SetAlpha(alpha) end)
        hooksecurefunc(scroll, "SetHeight", function(_, h)
            if (C.footH or 0) > 0 and scroll:IsShown() then
                foot:SetShown(h > C.footH or not (C.isFoldAnimating and C.isFoldAnimating()))
            end
        end)
        C.foot = foot
        if ns.Pace then ns.Pace.onChange = C.updateFooter end
    end
    -- Before the frame is sized (C.finishRenderBody): shown or not, its height, its text.
    function C.syncFooter()
        if not foot then return end
        local on = footActive()
        C.footH = on and footHeight() or 0
        foot:SetHeight(math.max(1, C.footH))
        foot:SetShown(on and scroll:IsShown())
        if on then paint() end
    end
    -- An XP change: the text at once; a redraw only when the strip comes or goes.
    function C.updateFooter()
        if not foot then return end
        local on = footActive()
        if not on and settings().collapsed then
            -- Folded: the frame is only the header; nothing to redraw.
            C.footH = 0
            foot:Hide()
            return
        end
        if on ~= ((C.footH or 0) > 0) then
            queueRender()
            return
        end
        if on then paint() end
    end
end

local function render()
    if C.warming then return end -- QuestieDB data is still being read, a frame at a time (C.warmThenRefresh)
    if C.perfOn and not C.perfInRender then
        C.perfInRender = true
        C.perfRun("render", render)
        C.perfInRender = false
        return
    end
    local stack
    local ok, err = xpcall(C.renderBody, function(e)
        stack = debugstack and debugstack(2, 20, 0) or nil
        return e
    end)
    if ok then return end
    if ns.ReportError then ns.ReportError(err, stack) end
    if frame and frame:IsShown() and not frame.sizing and not settings().collapsed
        and not (C.isFoldAnimating and C.isFoldAnimating()) then
        local h = MAX_HEIGHT
        content:SetHeight(h)
        scroll:Show()
        scroll:SetAlpha(1)
        scroll:SetHeight(h)
        frame:SetHeight(C.chromeH() + h)
        updateScrollBar()
    end
end

local pending = false
function queueRender(now)
    if not now and C.onTaxi() then
        C.renderAfterTaxi = true
        return
    end
    if now then
        pending = false
        render()
        return
    end
    if pending then return end
    pending = true
    C_Timer.After(0.2, function()
        if pending then
            pending = false
            render()
        end
    end)
end

-- WoW's own layout cache (layout-local.txt) remembers a dragged named frame's anchor and size, and puts them
-- back after /reload over ours, e.g. a folded 22px bar. We save the position ourselves, so keep ours out of it.
function C.forgetLayout()
    if frame.SetUserPlaced then frame:SetUserPlaced(false) end
end

local function placeFrame()
    local pos = settings().pos
    C.forgetLayout()
    frame:ClearAllPoints()
    if pos then
        frame:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -80, -260)
    end
    C_Timer.After(0, syncItems)
end

local function createFrame()
    -- Unnamed frame so WoW's layout-local.txt never reads stale cached dimensions (e.g. a 22px height) or saves it.
    frame = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    _G.QuestTrackerProFrame = frame
    frame:SetSize(WIDTH, HEADER_H)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:SetResizable(true)
    if frame.SetDontSavePosition then frame:SetDontSavePosition(true) end
    local function setResizeBounds(minW, minH, maxW, maxH)
        if frame.SetResizeBounds then
            frame:SetResizeBounds(minW, minH, maxW, maxH)
        elseif frame.SetMinResize then
            frame:SetMinResize(minW, minH)
            frame:SetMaxResize(maxW, maxH)
        end
    end
    local function defaultBounds()
        local maxScreenH = math.max(400, math.floor((UIParent:GetHeight() or 1000) - 40))
        local chrome = C.chromeH()
        return 220, chrome + MIN_BODY_H, 700, math.min(chrome + 1000, maxScreenH)
    end
    setResizeBounds(defaultBounds())
    local function savePos(pinRight)
        C.forgetLayout()
        local top, uiTop = frame:GetTop(), UIParent:GetTop()
        if not (top and uiTop) then return end
        if pinRight then
            local right, uiRight = frame:GetRight(), UIParent:GetRight()
            if right and uiRight then
                local x, y = right - uiRight, top - uiTop
                frame:ClearAllPoints()
                frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", x, y)
                settings().pos = { "TOPRIGHT", "TOPRIGHT", x, y }
            end
        else
            local left, uiLeft = frame:GetLeft(), UIParent:GetLeft()
            if left and uiLeft then
                local x, y = left - uiLeft, top - uiTop
                frame:ClearAllPoints()
                frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x, y)
                settings().pos = { "TOPLEFT", "TOPLEFT", x, y }
            end
        end
    end
    C.savePos = savePos
    if frame.SetBackdrop then
        frame:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8",
            edgeSize = 1 })
        frame:SetBackdropColor(C.bg[1], C.bg[2], C.bg[3], C.bg[4])
        frame:SetBackdropBorderColor(C.border[1], C.border[2], C.border[3], C.border[4])
    end
    placeFrame()
    frame:Hide()
    frame:HookScript("OnHide", function()
        if C.cancelFoldAnim then C.cancelFoldAnim() end
        if head then head:SetScript("OnUpdate", nil) end
        if frame.moving then
            frame.moving = false
            frame:StopMovingOrSizing()
            C.forgetLayout()
        end
        if frame.sizing then
            for _, rh in ipairs(frame.resizeHandles or C.none) do
                rh:SetScript("OnUpdate", nil)
            end
            frame.sizing = false
            frame:StopMovingOrSizing()
            C.forgetLayout()
            setResizeBounds(defaultBounds())
            C.applySize()
        end
        syncItems()
    end)

    head = CreateFrame("Button", nil, frame)
    head:SetPoint("TOPLEFT", 1, -1)
    head:SetPoint("TOPRIGHT", -1, -1)
    head:SetHeight(HEADER_H - 2)
    head:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    head:RegisterForDrag("LeftButton")
    local band = head:CreateTexture(nil, "BACKGROUND")
    band:SetAllPoints()
    band:SetColorTexture(C.band[1], C.band[2], C.band[3], C.band[4])
    head.band = band
    head.hl = head:CreateTexture(nil, "HIGHLIGHT")
    head.hl:SetAllPoints()
    head.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
    local line = head:CreateTexture(nil, "BORDER")
    line:SetPoint("BOTTOMLEFT")
    line:SetPoint("BOTTOMRIGHT")
    line:SetHeight(1)
    line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], C.headerLineAlpha or 0.45)
    head.line = line
    head.arrow = head:CreateTexture(nil, "ARTWORK")
    head.arrow:SetTexture(C.arrow)
    head.arrow:SetSize(12, 12)
    head.arrow:SetVertexColor(C.dim[1], C.dim[2], C.dim[3])
    head.arrow:SetPoint("RIGHT", -PAD, 0)
    head.count = head:CreateFontString(nil, "OVERLAY", FONT_TEXT)
    head.count:SetPoint("LEFT", PAD, 0)
    head.count:SetJustifyH("LEFT")
    head.count:SetWordWrap(false)
    head.countVal = 0
    function head.updateCountColor(n)
        head.countVal = n or 0
        if head.countVal >= 40 then
            head.count:SetTextColor(1, 0.35, 0.35)
        elseif head.countVal >= 35 then
            head.count:SetTextColor(C.warn[1], C.warn[2], C.warn[3])
        else
            head.count:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
        end
    end
    head.updateCountColor(0)
    head.text = head:CreateFontString(nil, "OVERLAY", FONT_HEAD)
    head.text:SetPoint("LEFT", head.count, "RIGHT", 6, 0)
    head.text:SetPoint("RIGHT", head.arrow, "LEFT", -6, 0)
    head.text:SetJustifyH("CENTER")
    head.text:SetWordWrap(false)

    -- The fold arrow at the right of the bar points down when open and right when folded (the fold animation
    -- turns it); dim, accent while the mouse is over the bar.
    function C.updateHeaderFold(hot)
        if not (head and head.arrow) then return end
        local isHot = hot ~= nil and hot or head:IsMouseOver()
        local ac = isHot and C.accent or C.dim
        head.arrow:SetVertexColor(ac[1], ac[2], ac[3])
    end

    function C.layoutHeader(questCount)
        if not (head and head.count and head.text and head.arrow) then return end
        if questCount ~= nil then
            head.count:SetText(("%d/40"):format(questCount))
            if head.updateCountColor then head.updateCountColor(questCount) end
        end
        local hs = C.header
        head.text:SetWidth(0) -- only the centred header sets a width of its own
        if hs and hs.align == "left" then
            -- The theme's own header: its icon, the title flush left, the count in brackets right after it.
            if not head.icon then head.icon = head:CreateTexture(nil, "ARTWORK") end
            local isz = hs.icon and (hs.iconSize or 13) or -5 -- no icon: the title starts at the edge
            if hs.icon then
                head.icon:SetTexture(hs.icon)
                head.icon:SetSize(isz, isz)
                head.icon:SetVertexColor(C.accent[1], C.accent[2], C.accent[3])
                head.icon:ClearAllPoints()
                head.icon:SetPoint("LEFT", PAD, 0)
                head.icon:Show()
            else
                head.icon:Hide()
            end
            if questCount ~= nil then head.count:SetText(("(%d/40)"):format(questCount)) end
            head.text:SetJustifyH("LEFT")
            head.text:ClearAllPoints()
            head.text:SetPoint("LEFT", PAD + isz + 5, 0)
            head.count:ClearAllPoints()
            head.count:SetPoint("LEFT", head.text, "LEFT", math.ceil(head.text:GetStringWidth() or 0) + 6, 0)
            head.text:SetPoint("RIGHT", head.arrow, "LEFT", -6, 0)
            return
        end
        if hs and hs.align == "center" then
            -- The zone and its count "(17/40)" as one group in the middle of the bar (narrowed only if too long).
            if head.icon then head.icon:Hide() end
            if questCount ~= nil then head.count:SetText(("(%d/40)"):format(questCount)) end
            local barW = frame:GetWidth() or WIDTH
            local countW = math.ceil(head.count:GetStringWidth() or 0)
            local side = PAD + 12 + 6 -- room for the fold arrow, kept on both sides so the group stays centred
            local maxW = math.max(20, barW - 2 * side - countW - 5)
            local titleW = math.ceil((head.text.GetUnboundedStringWidth and head.text:GetUnboundedStringWidth())
                or head.text:GetStringWidth() or 0)
            titleW = math.min(titleW, maxW)
            local x = math.floor((barW - titleW - 5 - countW) / 2 + 0.5)
            head.text:SetJustifyH("LEFT")
            head.text:ClearAllPoints()
            head.text:SetPoint("LEFT", x, 0)
            head.text:SetWidth(titleW + 1)
            head.count:ClearAllPoints()
            head.count:SetPoint("LEFT", head.text, "LEFT", titleW + 5, 0)
            return
        end
        if head.icon then head.icon:Hide() end
        head.text:SetJustifyH("CENTER")
        head.count:ClearAllPoints()
        head.count:SetPoint("LEFT", PAD, 0)
        local countW = math.ceil(head.count:GetStringWidth() or 0)
        local leftInset = PAD + countW + 6
        local rightInset = PAD + 12 + 6
        local symInset = math.max(leftInset, rightInset)
        local barW = frame:GetWidth() or WIDTH
        local titleW = math.ceil((head.text.GetUnboundedStringWidth and head.text:GetUnboundedStringWidth())
            or head.text:GetStringWidth() or 0)
        head.text:ClearAllPoints()
        if titleW > 0 and titleW <= (barW - 2 * symInset) then
            head.text:SetPoint("LEFT", symInset, 0)
            head.text:SetPoint("RIGHT", -symInset, 0)
        else
            head.text:SetPoint("LEFT", leftInset, 0)
            head.text:SetPoint("RIGHT", -rightInset, 0)
        end
    end
    head:SetScript("OnDragStart", function()
        if settings().locked or frame.sizing then return end
        frame.moving = true
        frame:StartMoving()
        if InCombatLockdown() then
            syncPending = true
            return
        end
        head:SetScript("OnUpdate", function()
            if InCombatLockdown() then
                syncPending = true
                head:SetScript("OnUpdate", nil)
            else
                syncItems(true)
            end
        end)
    end)
    head:SetScript("OnDragStop", function()
        head:SetScript("OnUpdate", nil)
        if not frame.moving then return end
        frame.moving = false
        frame:StopMovingOrSizing()
        local cx = frame:GetCenter()
        local uiW = UIParent:GetWidth() or 0
        savePos(cx and uiW > 0 and cx > uiW / 2)
        syncItems()
        C_Timer.After(0, syncItems)
    end)
    head:SetScript("OnClick", function(_, mouse)
        if mouse == "RightButton" then
            if ns.OpenWindow then ns.OpenWindow() end
        elseif IsControlKeyDown() and type(_G.WhoWonThatAPI) == "table" and type(_G.WhoWonThatAPI.OpenDungeon) == "function" then
            pcall(_G.WhoWonThatAPI.OpenDungeon, here.dungeon and (here.instanceName or areaName(here.area)) or nil)
        else
            local s = settings()
            local prevH = frame:GetHeight() or HEADER_H
            local prevRot = head.arrowRot or (s.collapsed and 0 or -math.pi / 2)
            s.collapsed = not s.collapsed
            C.pendingFold = { kind = "tracker", fromH = prevH, fromRot = prevRot }
            queueRender(true)
        end
    end)
    head:SetScript("OnEnter", function(self)
        C.hideCard()
        if C.updateHeaderFold then C.updateHeaderFold(true) end
        GameTooltip:SetOwner(self, C.tipSideFor(self) == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
        GameTooltip:SetText(L.QT_TITLE)
        GameTooltip:AddLine(L.QT_AREA:format(areaName(here.area) .. (here.area and (" (" .. here.area .. ")") or "")),
            1, 1, 1)
        GameTooltip:AddLine(L.QT_DRAG, 0.4, 1, 0.4)
        if type(_G.WhoWonThatAPI) == "table" then
            GameTooltip:AddLine(L.QT_WWT_OPEN_BOOK, 0.4, 1, 0.4)
        end
        GameTooltip:Show()
    end)
    head:SetScript("OnLeave", function()
        if C.updateHeaderFold then C.updateHeaderFold(false) end
        ns.HideTooltip()
    end)

    scroll = CreateFrame("ScrollFrame", nil, frame)
    scroll:SetPoint("TOPLEFT", PAD, -(HEADER_H + (C.topGap or 2)))
    scroll:SetWidth(WIDTH - 2 * PAD)
    scroll:SetHeight(1)
    content = CreateFrame("Frame", nil, scroll)
    content:SetSize(WIDTH - 2 * PAD, 1)
    scroll:SetScrollChild(content)
    C.buildFooter()
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        scrollTo(self:GetVerticalScroll() - delta * 30)
        syncItems()
    end)

    -- Overlay scroll bar in the right padding, as in modern UIs: a thin pill without a track that fades in while the
    -- mouse is over the tracker or it scrolls, and fades out after. Drag the thumb, or click above/below it to page.
    scrollBar = CreateFrame("Frame", nil, frame)
    scrollBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -(HEADER_H + (C.topGap or 2) + 1))
    scrollBar:SetWidth(8) -- the hit area; the pill drawn inside is thinner
    scrollBar:EnableMouse(true)
    scrollBar:EnableMouseWheel(true)
    scrollBar:SetAlpha(0)
    scrollBar:Hide()
    local thumb = CreateFrame("Frame", nil, scrollBar)
    thumb:SetWidth(8)
    thumb:EnableMouse(true)
    thumb.tex = thumb:CreateTexture(nil, "ARTWORK")
    thumb.tex:SetPoint("TOPRIGHT", -2, 0)
    thumb.tex:SetPoint("BOTTOMRIGHT", -2, 0)
    thumb.tex:SetWidth(3)
    local function tint(hot)
        if hot then
            thumb.tex:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.75)
            thumb.tex:SetWidth(4)
        else
            thumb.tex:SetColorTexture(C.text[1], C.text[2], C.text[3], 0.22)
            thumb.tex:SetWidth(3)
        end
    end
    tint(false)
    scrollBar.thumb = thumb
    scrollBar.tint = tint
    local sbElapsed, sbWant = 0, nil
    scrollBar:SetScript("OnUpdate", function(self, elapsed)
        local a = self:GetAlpha()
        -- Settled: look at the mouse again only every 0.05 s.
        if a == sbWant then
            sbElapsed = sbElapsed + elapsed
            if sbElapsed < 0.05 then return end
        end
        sbElapsed = 0
        local want = (frame:IsMouseOver() or thumb.dragging or GetTime() - (self.lastScroll or 0) < 1.2) and 1 or 0
        sbWant = want
        if a == want then return end
        local step = elapsed * (want > a and 8 or 3)
        self:SetAlpha(want > a and math.min(want, a + step) or math.max(want, a - step))
    end)
    thumb:SetScript("OnEnter", function() tint(true) end)
    thumb:SetScript("OnLeave", function(self) if not self.dragging then tint(false) end end)
    thumb:SetScript("OnMouseDown", function(self, mouse)
        if mouse ~= "LeftButton" then return end
        local _, cy = GetCursorPosition()
        self.dragging = { y = cy / self:GetEffectiveScale(), start = scroll:GetVerticalScroll() }
        self:SetScript("OnUpdate", function(me)
            local _, ny = GetCursorPosition()
            local range = scrollBar:GetHeight() - (scrollBar.thumbH or 20)
            local maxScroll = content:GetHeight() - scroll:GetHeight()
            if range <= 0 or maxScroll <= 0 then return end
            local moved = me.dragging.y - ny / me:GetEffectiveScale()
            scrollTo(me.dragging.start + moved * maxScroll / range)
            syncItems(true)
        end)
    end)
    thumb:SetScript("OnMouseUp", function(self)
        self.dragging = nil
        self:SetScript("OnUpdate", nil)
        if not self:IsMouseOver() then tint(false) end
    end)
    scrollBar:SetScript("OnMouseDown", function(self, mouse)
        if mouse ~= "LeftButton" then return end
        local _, cy = GetCursorPosition()
        cy = cy / self:GetEffectiveScale()
        local page = scroll:GetHeight() * 0.9
        if cy > thumb:GetTop() then
            scrollTo(scroll:GetVerticalScroll() - page)
        elseif cy < thumb:GetBottom() then
            scrollTo(scroll:GetVerticalScroll() + page)
        end
        syncItems()
    end)
    scrollBar:SetScript("OnMouseWheel", function(_, delta)
        scrollTo(scroll:GetVerticalScroll() - delta * 30)
        syncItems()
    end)

    -- Resize handles: visible corner grip at bottom-right plus subtle edge / bottom-left strips.
    frame.resizeHandles = {}
    local function addHandle(edge, lockW, lockH, pinRight, isGrip)
        local h = CreateFrame("Frame", nil, frame)
        h:EnableMouse(true)
        local function setHot(hot)
            if h.gripTex then
                if hot then
                    h.gripTex:SetVertexColor(C.accent[1], C.accent[2], C.accent[3], 1)
                else
                    h.gripTex:SetVertexColor(C.dim[1], C.dim[2], C.dim[3], 0.65)
                end
            end
            if h.hl then
                for _, t in ipairs(h.hl) do t:SetShown(hot) end
            end
        end
        if isGrip then
            h:SetSize(16, 16)
            h:SetPoint("BOTTOMRIGHT", -1, 1)
            h.gripTex = h:CreateTexture(nil, "OVERLAY")
            h.gripTex:SetAllPoints()
            h.gripTex:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
            setHot(false)
        else
            h.hl = {}
            local function line()
                local t = h:CreateTexture(nil, "OVERLAY")
                t:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.65)
                t:Hide()
                h.hl[#h.hl + 1] = t
                return t
            end
            if edge == "RIGHT" then
                h:SetPoint("TOPLEFT", frame, "TOPRIGHT", -2, -HEADER_H)
                h:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 4, 16)
                local t = line()
                t:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -HEADER_H)
                t:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 16)
                t:SetWidth(2)
            elseif edge == "LEFT" then
                h:SetPoint("TOPLEFT", frame, "TOPLEFT", -4, -HEADER_H)
                h:SetPoint("BOTTOMRIGHT", frame, "BOTTOMLEFT", 2, 12)
                local t = line()
                t:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -HEADER_H)
                t:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 12)
                t:SetWidth(2)
            elseif edge == "BOTTOM" then
                h:SetPoint("TOPLEFT", frame, "BOTTOMLEFT", 12, 2)
                h:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -16, -4)
                local t = line()
                t:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 12, 0)
                t:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -16, 0)
                t:SetHeight(2)
            elseif edge == "BOTTOMLEFT" then
                h:SetSize(14, 14)
                h:SetPoint("BOTTOMLEFT", -2, -2)
                local t1, t2 = line(), line()
                t1:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
                t1:SetSize(2, 10)
                t2:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 0)
                t2:SetSize(10, 2)
            end
        end

        local startH, wasClipped, lastRenderW, lastRenderAt = 0, false, 0, 0
        local function finish(self)
            self:SetScript("OnUpdate", nil)
            if frame.sizing ~= edge then return end
            frame.sizing = false
            frame:StopMovingOrSizing()
            setResizeBounds(defaultBounds())
            local pr = pinRight
            if pr == nil then
                local cx = frame:GetCenter()
                local uiW = UIParent:GetWidth() or 0
                pr = cx and uiW > 0 and cx > uiW / 2
            end
            savePos(pr)
            local s = settings()
            if not lockW then
                s.width = math.max(220, math.min(700, math.floor(frame:GetWidth() + 0.5)))
            end
            if not lockH then
                local finalH = math.floor(frame:GetHeight() + 0.5)
                local chrome = C.chromeH()
                local newMaxH = math.max(MIN_BODY_H, math.min(1000, finalH - chrome))
                if edge == "BOTTOM" or wasClipped or math.abs(finalH - startH) >= 12 then
                    s.maxHeight = newMaxH
                end
            end
            C.applySize()
            scroll:SetWidth(WIDTH - 2 * PAD)
            content:SetWidth(WIDTH - 2 * PAD)
            render()
            syncItems()
            if not self:IsMouseOver() then setHot(false) end
        end

        h:SetScript("OnEnter", function(self)
            setHot(true)
            if isGrip then
                C.hideCard()
                GameTooltip:SetOwner(self, C.tipSideFor(self) == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
                GameTooltip:SetText(L.QT_RESIZE_TIP)
                GameTooltip:Show()
            end
        end)
        h:SetScript("OnLeave", function(self)
            if frame.sizing ~= edge then setHot(false) end
            if isGrip then ns.HideTooltip() end
        end)
        h:SetScript("OnMouseDown", function(self, mouse)
            if mouse ~= "LeftButton" or settings().locked or settings().collapsed or frame.sizing or frame.moving then return end
            if C.cancelFoldAnim then C.cancelFoldAnim() end
            C.hideCard()
            ns.HideTooltip()
            local curW = math.floor(frame:GetWidth() + 0.5)
            startH = math.floor(frame:GetHeight() + 0.5)
            wasClipped = content:GetHeight() > scroll:GetHeight() + 1
            lastRenderW, lastRenderAt = curW, 0
            local minW, minH, maxW, maxH = defaultBounds()
            setResizeBounds(lockW and curW or minW, lockH and startH or minH, lockW and curW or maxW, lockH and startH or maxH)
            frame.sizing = edge
            frame:StartSizing(edge)
            setHot(true)
            self:SetScript("OnUpdate", function()
                local w = math.floor(frame:GetWidth() + 0.5)
                local fh = math.floor(frame:GetHeight() + 0.5)
                local cw = math.max(40, w - 2 * PAD)
                local sh = math.max(1, fh - C.chromeH())
                WIDTH = w
                scroll:SetWidth(cw)
                content:SetWidth(cw)
                scroll:SetHeight(sh)
                local maxScroll = math.max(0, content:GetHeight() - sh)
                if scroll:GetVerticalScroll() > maxScroll then scroll:SetVerticalScroll(maxScroll) end
                updateScrollBar()
                if not lockW and math.abs(w - lastRenderW) >= 4 and GetTime() - lastRenderAt >= 0.06 then
                    lastRenderW = w
                    lastRenderAt = GetTime()
                    render()
                elseif not InCombatLockdown() then
                    syncItems(true)
                else
                    syncPending = true
                end
            end)
        end)
        h:SetScript("OnMouseUp", function(self, mouse)
            if mouse == "LeftButton" then finish(self) end
        end)
        h:SetScript("OnHide", function(self)
            if frame.sizing == edge then finish(self) end
            setHot(false)
        end)
        h.setHot = setHot
        h.edge = edge
        frame.resizeHandles[#frame.resizeHandles + 1] = h
    end

    addHandle("BOTTOMRIGHT", false, false, false, true)
    addHandle("BOTTOMLEFT", false, false, true, false)
    addHandle("RIGHT", false, true, false, false)
    addHandle("LEFT", false, true, true, false)
    addHandle("BOTTOM", true, false, nil, false)

    -- Window opacity: the whole tracker (text too), back to full while the mouse is over it if wanted.
    local fadeElapsed = 0
    frame:HookScript("OnUpdate", function(self, elapsed)
        local base = C.windowAlpha or 1
        local a = self:GetAlpha()
        if base >= 1 and a >= 1 then return end
        fadeElapsed = fadeElapsed + elapsed
        if fadeElapsed < 0.05 then return end
        local step = fadeElapsed * 4
        fadeElapsed = 0
        local want = base
        if base < 1 and C.hoverFull ~= false and (self:IsMouseOver() or self.moving or self.sizing) then want = 1 end
        if math.abs(a - want) < 0.001 then return end
        self:SetAlpha(want > a and math.min(want, a + step) or math.max(want, a - step))
    end)

    function C.skinTracker()
        if not frame then return end
        -- (the arrow's panel beside it wears the same look)
        if ns.ArrowPanel and ns.ArrowPanel.Restyle then C_Timer.After(0, ns.ArrowPanel.Restyle) end
        if not frame:IsMouseOver() then frame:SetAlpha(C.windowAlpha or 1) end
        local hi = (C.backdrop and C.backdrop.headerInset) or 1
        C.applySize()
        -- A theme may draw the tracker with no window behind it (Blizzard: as the game's own tracker).
        C.setBackdrop(frame, C.trackerBgAlpha)
        if C.trackerEdge == false and frame.SetBackdropBorderColor then frame:SetBackdropBorderColor(0, 0, 0, 0) end
        head:ClearAllPoints()
        head:SetPoint("TOPLEFT", hi, -hi)
        head:SetPoint("TOPRIGHT", -hi, -hi)
        head:SetHeight(HEADER_H - hi)
        head.band:SetTexCoord(0, 1, 0, 1)
        head.band:SetColorTexture(C.band[1], C.band[2], C.band[3], C.band[4])
        -- Blizzard theme: the game's own tracker header art behind the zone name.
        if C.headerArt then ns.Theme.SetAtlasSafe(head.band, C.headerArt) end
        if head.hl then head.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4]) end
        -- (no line under the header art: the art has its own rim)
        head.line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], C.headerArt and 0 or (C.headerLineAlpha or 0.45))
        -- The accent line under the title bar, or along the window's top edge (C.header.lineTop).
        head.line:ClearAllPoints()
        local lineTop = C.header and C.header.lineTop
        head.line:SetPoint(lineTop and "TOPLEFT" or "BOTTOMLEFT", 0, lineTop and hi or 0)
        head.line:SetPoint(lineTop and "TOPRIGHT" or "BOTTOMRIGHT", 0, lineTop and hi or 0)
        if not (C.isFoldAnimating and C.isFoldAnimating()) then
            head.line:SetAlpha(1)
            head.line:SetShown(not settings().collapsed)
        end
        head.arrow:ClearAllPoints()
        head.arrow:SetPoint("RIGHT", -PAD, 0)
        if C.updateHeaderFold then C.updateHeaderFold() end
        if head.count then
            head.count:ClearAllPoints()
            head.count:SetPoint("LEFT", PAD, 0)
            if head.updateCountColor then head.updateCountColor(head.countVal or 0) end
        end
        local htc = (C.header and C.header.color == "accent") and C.accent or C.title
        head.text:SetTextColor(htc[1], htc[2], htc[3])
        if C.layoutHeader then C.layoutHeader() end
        scroll:ClearAllPoints()
        scroll:SetPoint("TOPLEFT", PAD, -(HEADER_H + (C.topGap or 2)))
        scroll:SetWidth(WIDTH - 2 * PAD)
        content:SetWidth(WIDTH - 2 * PAD)
        scrollBar:ClearAllPoints()
        scrollBar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -math.max(1, hi), -(HEADER_H + (C.topGap or 2) + 1))
        if scrollBar.tint then
            scrollBar.tint(scrollBar.thumb and (scrollBar.thumb:IsMouseOver() or scrollBar.thumb.dragging))
        end
        for _, rh in ipairs(frame.resizeHandles or {}) do
            if rh.edge == "RIGHT" then
                rh:ClearAllPoints()
                rh:SetPoint("TOPLEFT", frame, "TOPRIGHT", -2, -HEADER_H)
                rh:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 4, 16)
                if rh.hl and rh.hl[1] then
                    rh.hl[1]:ClearAllPoints()
                    rh.hl[1]:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -HEADER_H)
                    rh.hl[1]:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 16)
                end
            elseif rh.edge == "LEFT" then
                rh:ClearAllPoints()
                rh:SetPoint("TOPLEFT", frame, "TOPLEFT", -4, -HEADER_H)
                rh:SetPoint("BOTTOMRIGHT", frame, "BOTTOMLEFT", 2, 12)
                if rh.hl and rh.hl[1] then
                    rh.hl[1]:ClearAllPoints()
                    rh.hl[1]:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -HEADER_H)
                    rh.hl[1]:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 0, 12)
                end
            end
            if rh.hl then
                for _, t in ipairs(rh.hl) do
                    t:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.65)
                end
            end
            if rh.setHot then rh.setHot(rh:IsMouseOver() or frame.sizing == rh.edge) end
        end
        for _, l in ipairs(lines) do
            if l.hl then l.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4]) end
            if l.barBg then l.barBg:SetColorTexture(C.barBg[1], C.barBg[2], C.barBg[3], C.barBg[4]) end
            if l.rule then l.rule:SetColorTexture(C.rule[1], C.rule[2], C.rule[3], C.rule[4]) end
        end
    end
    C.skinTracker()

    function C.updateResize()
        if not frame or not frame.resizeHandles then return end
        local s = settings()
        local show = not s.locked and not s.collapsed
        local lvl = frame:GetFrameLevel() + 10
        for _, h in ipairs(frame.resizeHandles) do
            h:SetFrameLevel(lvl)
            h:SetShown(show)
        end
    end
    C.updateResize()
end

---------------------------------------------------------------------------
-- Auto quests (both on by default): clicks through the NPC dialogs.
--   * turn in: pick the finished quest, "Continue", "Complete Quest";
--   * accept: pick the offered quest, "Accept" (turn-ins first).
-- Never inside instances, never while Shift is held, never for repeatable quests. Turn in: never for quests that
-- take money, never when the reward needs a choice (the player picks it). Accept: never grey or escort quests.
-- When Questie automates the same step, the player's choice decides who does it (Conflicts.lua).
---------------------------------------------------------------------------

-- A function, not a do-block: the main chunk is at Lua's 200-locals limit.
function C.setupAutoQuests()
    local stopped = false -- the player took over this conversation (Shift held, or a quest we leave alone)
    local tried = {}      -- quests already picked in this conversation: never picked twice (no loops)
    local ESCORT = 84     -- the game's quest tag ID of escort quests

    -- kind: "turnIn" or "accept".
    local function allowed(kind)
        if stopped or dbError then return false end
        local s = settings()
        if not (kind == "accept" and s.autoAccept or kind == "turnIn" and s.autoTurnIn) then return false end
        if IsShiftKeyDown() then
            stopped = true
            return false
        end
        if IsInInstance() then return false end
        return not ns.Conflicts.Yields(kind == "accept" and "autoAccept" or "autoTurnIn")
    end

    local function repeatable(id)
        if not id or id == 0 then return false end
        local flags = field(QDB.Quest, id, "specialFlags")
        return type(flags) == "number" and flags % 2 == 1
    end

    local function escort(id)
        if not id or id == 0 then return false end
        local tag
        if C_QuestLog and C_QuestLog.GetQuestTagInfo then
            local ok, info = pcall(C_QuestLog.GetQuestTagInfo, id)
            tag = ok and type(info) == "table" and info.tagID or nil
        end
        if not tag and GetQuestTagInfo then
            local ok, t = pcall(GetQuestTagInfo, id)
            tag = ok and t or nil
        end
        return tag == ESCORT
    end

    -- Grey for the player: no experience worth the click (the game's own flag when there is one).
    local function trivial(id, isTrivial)
        if isTrivial then return true end
        local level = id and id > 0 and field(QDB.Quest, id, "questLevel")
        if type(level) ~= "number" or level <= 0 then return false end
        return level < UnitLevel("player") - ns.QuestTrivialRange()
    end

    local function takeable(id, isTrivial)
        return not (repeatable(id) or escort(id) or trivial(id, isTrivial))
    end

    local function finished(id, isComplete)
        if isComplete then return true end
        return id and C_QuestLog.IsComplete and C_QuestLog.IsComplete(id) or false
    end

    local function onGossip()
        if not (C_GossipInfo and C_GossipInfo.GetActiveQuests) then return end
        if allowed("turnIn") then
            for _, q in ipairs(C_GossipInfo.GetActiveQuests() or {}) do
                local id = q.questID
                if id and not tried[id] and finished(id, q.isComplete) and not repeatable(id) then
                    tried[id] = true
                    C_GossipInfo.SelectActiveQuest(id)
                    return
                end
            end
        end
        if allowed("accept") and C_GossipInfo.GetAvailableQuests then
            for _, q in ipairs(C_GossipInfo.GetAvailableQuests() or {}) do
                local id = q.questID
                if id and not tried[id] and not q.repeatable and takeable(id, q.isTrivial) then
                    tried[id] = true
                    C_GossipInfo.SelectAvailableQuest(id)
                    return
                end
            end
        end
    end

    local function onGreeting()
        if allowed("turnIn") then
            for i = 1, GetNumActiveQuests() do
                local title, isComplete = GetActiveTitle(i)
                local id = GetActiveQuestID and GetActiveQuestID(i) or nil
                local key = id or title
                if key and not tried[key] and isComplete and not repeatable(id) then
                    tried[key] = true
                    SelectActiveQuest(i)
                    return
                end
            end
        end
        if allowed("accept") then
            for i = 1, GetNumAvailableQuests() do
                local isTrivial, _, isRepeatable, _, id
                if GetAvailableQuestInfo then
                    isTrivial, _, isRepeatable, _, id = GetAvailableQuestInfo(i)
                end
                if type(id) ~= "number" then id = nil end
                local key = id or GetAvailableTitle(i)
                if key and not tried[key] and not isRepeatable and takeable(id, isTrivial) then
                    tried[key] = true
                    SelectAvailableQuest(i)
                    return
                end
            end
        end
    end

    local function onDetail()
        if not allowed("accept") then return end
        local id = GetQuestID()
        if not id or id == 0 then return end
        if not takeable(id) then
            stopped = true
            return
        end
        AcceptQuest()
    end

    local function onProgress()
        if not allowed("turnIn") or not IsQuestCompletable() then return end
        local id = GetQuestID()
        if repeatable(id) or (GetQuestMoneyToGet and GetQuestMoneyToGet() > 0) then
            stopped = true
            return
        end
        CompleteQuest()
    end

    local function onComplete()
        if not allowed("turnIn") then return end
        if repeatable(GetQuestID()) or GetNumQuestChoices() > 1 then
            stopped = true -- a reward to choose: the player picks it
            return
        end
        GetQuestReward(1)
    end

    local function anyOpen()
        for _, name in ipairs({ "GossipFrame", "QuestFrame", "ImmersionFrame" }) do
            local f = _G[name]
            if f and f:IsVisible() then return true end
        end
        return false
    end

    -- Between two dialogs of one NPC every window is closed for a moment: wait before calling it the end.
    local function closed()
        C_Timer.After(0.5, function()
            if not anyOpen() then
                stopped = false
                wipe(tried)
            end
        end)
    end

    local handlers = {
        GOSSIP_SHOW = onGossip, QUEST_GREETING = onGreeting, QUEST_DETAIL = onDetail, QUEST_PROGRESS = onProgress,
        QUEST_COMPLETE = onComplete, GOSSIP_CLOSED = closed, QUEST_FINISHED = closed,
    }
    local auto = CreateFrame("Frame")
    for e in pairs(handlers) do pcall(auto.RegisterEvent, auto, e) end
    auto:SetScript("OnEvent", function(_, event) handlers[event]() end)
end
C.setupAutoQuests()

---------------------------------------------------------------------------
-- Auto share dungeon quests: on entering a dungeon in a party, shares the
-- pushable quests in the log that are to be done in this dungeon.
---------------------------------------------------------------------------

function C.setupAutoShare()
    local currentDungeonKey
    local shared = {}
    local offeredByParty = {}
    local runToken = 0
    local waitingCombat = false
    -- What the next run shares: everything (on entering the dungeon) or only the quests just picked up.
    local pendingAll = false
    local pendingIds = {}
    -- Party members by GUID: someone new joins inside the dungeon -> everything is shared again once they are near
    -- (a quest is only shared with those close by).
    local members = {}          -- GUID -> true: in the party at the last look
    local arriving = {}         -- GUID -> unit token: new, not near yet
    local arriveTicker

    local function inDungeonParty()
        if not IsInGroup() or IsInRaid() then return false end
        local inInstance, instanceType = IsInInstance()
        return inInstance and instanceType == "party"
    end

    local function dungeonKey()
        local instanceID = select(8, GetInstanceInfo())
        return (instanceID and instanceID ~= 0 and instanceID) or here.area or here.instanceName or here.zoneText
    end

    local function questLogIndex(questID)
        return (C_QuestLog and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(questID))
            or (GetQuestLogIndexByID and GetQuestLogIndexByID(questID))
    end

    local function withSelectedQuest(questID, logIndex, fn)
        local prev = C_QuestLog and C_QuestLog.GetSelectedQuest and C_QuestLog.GetSelectedQuest()
        local prevIdx = GetQuestLogSelection and GetQuestLogSelection()
        if C_QuestLog and C_QuestLog.SetSelectedQuest then
            C_QuestLog.SetSelectedQuest(questID)
        elseif SelectQuestLogEntry and logIndex and logIndex > 0 then
            SelectQuestLogEntry(logIndex)
        end
        local ok, res = pcall(fn, logIndex)
        if prev and prev ~= 0 and C_QuestLog and C_QuestLog.SetSelectedQuest then
            C_QuestLog.SetSelectedQuest(prev)
        elseif prevIdx and prevIdx > 0 and SelectQuestLogEntry then
            SelectQuestLogEntry(prevIdx)
        end
        return ok, res
    end

    local function isPushable(questID, logIndex)
        if C_QuestLog and C_QuestLog.IsPushableQuest then
            local ok, pushable = pcall(C_QuestLog.IsPushableQuest, questID)
            if ok then return pushable == true end
        end
        if GetQuestLogPushable and logIndex and logIndex > 0 then
            local ok, pushable = withSelectedQuest(questID, logIndex, GetQuestLogPushable)
            if ok then return pushable and true or false end
        end
        return false
    end

    local function pushQuest(questID, logIndex)
        if not QuestLogPushQuest or InCombatLockdown() then return false end
        if not logIndex or logIndex == 0 then return false end
        return withSelectedQuest(questID, logIndex, function(idx)
            QuestLogPushQuest(idx)
        end)
    end

    local function collectQuests()
        readHere()
        local a = here.area
        local fdj = journal()
        local cur = C.currentJournalDungeon and C.currentJournalDungeon()
        local list = {}
        for _, e in ipairs(readLog()) do
            local id = e.id
            if id and not shared[id] and (pendingAll or pendingIds[id]) then
                e.complete = C_QuestLog.IsComplete and C_QuestLog.IsComplete(id) and true or false
                local entry = cur and journalQuest(id)
                local turnInInside = entry and entry.dungeon == cur and fdj and fdj.TurnInInsideDungeon
                    and fdj.TurnInInsideDungeon(entry.q.turnin, entry.dungeon)
                -- Only quests with work left in this dungeon (open objectives, or turn-in inside).
                local doHere = not e.complete or (a and finisherAreas(id)[a]) or turnInInside
                if doHere and logQuestHere(e) and isPushable(id, e.index) then
                    list[#list + 1] = { id = id, title = e.info and e.info.title or ("#" .. id) }
                end
            end
        end
        return list
    end

    local function runShare()
        if dbError or not settings().autoShareDungeon or not QuestLogPushQuest then return end
        if not inDungeonParty() then return end
        if InCombatLockdown() then
            waitingCombat = true
            return
        end
        waitingCombat = false
        local list = collectQuests()
        if #list == 0 then
            pendingAll = false
            wipe(pendingIds)
            return
        end
        local token = runToken
        local dungeonName = here.area and areaName(here.area) or here.instanceName or areaName(nil)
        local pushed = {}
        local function finishSay()
            if #pushed > 0 then
                ns.say(L.QT_SHARED_DUNGEON:format(dungeonName, table.concat(pushed, ", ")))
            end
        end
        local function step(i)
            if token ~= runToken then
                finishSay()
                return
            end
            if dbError or not settings().autoShareDungeon or not inDungeonParty() then
                finishSay()
                return
            end
            if InCombatLockdown() then
                waitingCombat = true
                finishSay()
                return
            end
            local q = list[i]
            if not q then
                finishSay()
                return
            end
            if not shared[q.id] then
                local idx = questLogIndex(q.id)
                if idx and idx > 0 and isPushable(q.id, idx) and pushQuest(q.id, idx) then
                    shared[q.id] = true
                    pushed[#pushed + 1] = q.title
                end
            end
            pendingIds[q.id] = nil
            if i < #list then
                C_Timer.After(0.8, function() step(i + 1) end)
            else
                pendingAll = false
                wipe(pendingIds)
                finishSay()
            end
        end
        step(1)
    end

    -- questID: share only that one (just picked up); nil: everything not shared yet (entering the dungeon). A run
    -- cut short (a newer one, combat) leaves the rest pending for the next.
    local function scheduleShare(delay, questID)
        if dbError or not settings().autoShareDungeon then return end
        if not inDungeonParty() then return end
        if questID then pendingIds[questID] = true else pendingAll = true end
        runToken = runToken + 1
        local token = runToken
        C_Timer.After(delay or 2.5, function()
            if token ~= runToken then return end
            runShare()
        end)
    end

    local function partyGuids()
        local out = {}
        for i = 1, 4 do
            local unit = "party" .. i
            local guid = UnitExists(unit) and UnitGUID(unit)
            if guid then out[guid] = unit end
        end
        return out
    end

    local function checkArrivals()
        if not inDungeonParty() or not next(arriving) then
            wipe(arriving)
            if arriveTicker then
                arriveTicker:Cancel()
                arriveTicker = nil
            end
            return
        end
        local now = partyGuids()
        local came = false
        for guid in pairs(arriving) do
            local unit = now[guid]
            if not unit then
                arriving[guid] = nil
            elseif UnitIsVisible(unit) and UnitIsConnected(unit) and not UnitIsDeadOrGhost(unit) then
                arriving[guid] = nil
                came = true
            end
        end
        if came then
            -- They have none of our quests yet: share all again (the others get "already on it").
            wipe(shared)
            scheduleShare(1.5)
        end
        if not next(arriving) and arriveTicker then
            arriveTicker:Cancel()
            arriveTicker = nil
        end
    end

    -- The party changed: remember who is in it; a new member while we are in the dungeon is waited for.
    local function onRoster()
        local inside = inDungeonParty() and settings().autoShareDungeon and not dbError
        if not inside and not next(members) and not next(arriving) then return end
        local now = partyGuids()
        for guid, unit in pairs(now) do
            if not members[guid] and inside then arriving[guid] = unit end
        end
        wipe(members)
        for guid in pairs(now) do members[guid] = true end
        if next(arriving) then
            checkArrivals()
            if next(arriving) and not arriveTicker then arriveTicker = C_Timer.NewTicker(3, checkArrivals) end
        end
    end

    local function onAreaEvent(isInitialLogin, isReloadingUi)
        readHere()
        local inInstance, instanceType = IsInInstance()
        if not (inInstance and instanceType == "party") then
            runToken = runToken + 1
            waitingCombat = false
            pendingAll = false
            wipe(pendingIds)
            -- Preserve shared state across corpse runs until the player is back outside alive.
            if not UnitIsDeadOrGhost("player") then
                currentDungeonKey = nil
                wipe(shared)
                wipe(offeredByParty)
            end
            return
        end
        local key = dungeonKey()
        if key ~= currentDungeonKey then
            currentDungeonKey = key
            wipe(shared)
        end
        -- Those already in the party when we come in are not new.
        wipe(members)
        for guid in pairs(partyGuids()) do members[guid] = true end
        if isInitialLogin or isReloadingUi then return end
        scheduleShare(2.5)
    end

    local f = CreateFrame("Frame")
    for _, name in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_REGEN_ENABLED",
        "PLAYER_UNGHOST", "PLAYER_ALIVE", "QUEST_ACCEPT_CONFIRM", "QUEST_ACCEPTED", "GROUP_ROSTER_UPDATE" }) do
        pcall(f.RegisterEvent, f, name)
    end
    f:SetScript("OnEvent", function(_, event, arg1, arg2)
        if event == "PLAYER_ENTERING_WORLD" then
            onAreaEvent(arg1, arg2)
        elseif event == "ZONE_CHANGED_NEW_AREA" then
            local inInstance, instanceType = IsInInstance()
            if not (inInstance and instanceType == "party") then
                onAreaEvent(false, false)
            else
                readHere()
                if dungeonKey() ~= currentDungeonKey then
                    onAreaEvent(false, false)
                end
            end
        elseif event == "GROUP_ROSTER_UPDATE" then
            onRoster()
        elseif event == "QUEST_ACCEPT_CONFIRM" then
            if type(arg2) == "string" and arg2 ~= "" then
                offeredByParty[arg2] = GetTime() + 30
            end
        elseif event == "QUEST_ACCEPTED" then
            local questID = type(arg2) == "number" and arg2 or (type(arg1) == "number" and arg1 or nil)
            if not questID or not inDungeonParty() or not settings().autoShareDungeon then return end
            local title = C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID)
            if title and offeredByParty[title] and offeredByParty[title] >= GetTime() then
                offeredByParty[title] = nil
                shared[questID] = true
                return
            end
            if not shared[questID] then
                scheduleShare(0.8, questID)
            end
        elseif event == "PLAYER_REGEN_ENABLED" then
            if waitingCombat then
                waitingCombat = false
                runShare()
            end
        elseif event == "PLAYER_UNGHOST" or event == "PLAYER_ALIVE" then
            if not IsInInstance() and not UnitIsDeadOrGhost("player") then
                currentDungeonKey = nil
                wipe(shared)
                wipe(offeredByParty)
            end
        end
    end)
end

---------------------------------------------------------------------------
-- Quest areas on the world map, for the quest right-clicked in the tracker only (until the map closes): a
-- see-through red circle over each place it is still done (worked out once per quest state and map, kept) (the turn-in once it is complete), and a red line along
-- the whole route of NPCs that walk around. Hovering one tells the quest and the objectives under the mouse.
---------------------------------------------------------------------------

function C.setupMapAreas()
    local map = _G.WorldMapFrame
    if not (map and map.GetCanvas and map.GetMapID) then return end
    local LINK = 0.07       -- points this close (share of the map width) are one area
    local PAD = 0.015       -- room around an area's outer points
    local MIN_R, MAX_R = 0.02, 0.16
    local RED = { 1, 0.15, 0.1 }
    local AREA_ALPHA = 0.35  -- the areas' opacity (Media\Area.tga: a light fill, a clear rim)
    local ROUTE = 0.008      -- a patrol route's width (share of the map width)
    local MAX_SEGMENTS = 3000
    local pool, used = {}, 0
    local lines, linesUsed = {}, 0
    local routes             -- the frame the patrol routes are drawn on
    -- What is drawn now: circles { x, y, r (canvas units), ... } and route segments { x, y, x2, y2, r (half
    -- the width), ... }, each with questID, title, label, turnin.
    local shown = {}
    local hasRoutes = false
    local pending
    local hover              -- the circle the mouse came in by: it alone keeps the tooltip up to date
    local routeTip           -- the tooltip is up for a route (not over a circle)

    -- How far the point (px, py) is from a circle's center or a route segment.
    local function distance(c, px, py)
        if not c.x2 then return math.sqrt((px - c.x) ^ 2 + (py - c.y) ^ 2) end
        local vx, vy = c.x2 - c.x, c.y2 - c.y
        local len = vx * vx + vy * vy
        local t = len > 0 and math.max(0, math.min(1, ((px - c.x) * vx + (py - c.y) * vy) / len)) or 0
        return math.sqrt((px - c.x - t * vx) ^ 2 + (py - c.y - t * vy) ^ 2)
    end

    -- Whether anything drawn is under the cursor.
    local function anyUnderCursor()
        local nx, ny = map:GetNormalizedCursorPosition()
        local canvas = map:GetCanvas()
        local w, h = canvas:GetWidth(), canvas:GetHeight()
        if not (nx and w > 0) then return false end
        for _, c in ipairs(shown) do
            if distance(c, nx * w, ny * h) <= c.r then return true end
        end
        return false
    end

    local function tipUnderCursor(owner)
        local nx, ny = map:GetNormalizedCursorPosition()
        local canvas = map:GetCanvas()
        local w, h = canvas:GetWidth(), canvas:GetHeight()
        if not (nx and w > 0) then return end
        GameTooltip:SetOwner(owner, "ANCHOR_CURSOR")
        local seen, any = {}, false
        for _, c in ipairs(shown) do
            if distance(c, nx * w, ny * h) <= c.r then
                if not seen[c.questID] then
                    seen[c.questID] = true
                    GameTooltip:AddLine(c.title, 1, 0.82, 0)
                end
                local key = c.questID .. ":" .. (c.label or "")
                if not seen[key] then
                    seen[key] = true
                    local text = c.turnin and L.QT_MAP_TURNIN:format(c.label or "?") or c.label
                    if text then GameTooltip:AddLine("  " .. text, 1, 1, 1) end
                end
                any = true
            end
        end
        if any then GameTooltip:Show() else GameTooltip:Hide() end
    end

    local function circle()
        local n = used + 1
        local f = pool[n]
        if not f then
            f = CreateFrame("Frame", nil, map:GetCanvas())
            f.tex = f:CreateTexture(nil, "BACKGROUND")
            f.tex:SetAllPoints()
            -- (a light fill and a clear rim: Media\Area.tga, white so the vertex colour tints it)
            f.tex:SetTexture("Interface\\AddOns\\QuestTrackerPro\\Media\\Area")
            -- Hover only: clicks go on to the map.
            if f.SetMouseClickEnabled then
                f:SetMouseClickEnabled(false)
                f:SetMouseMotionEnabled(true)
            else
                f:EnableMouse(true)
            end
            -- Circles overlap: what is under the mouse changes without a new OnEnter (watched only while hovered).
            local lastNx, lastNy
            local function follow(self)
                if hover ~= self then return end
                local nx, ny = map:GetNormalizedCursorPosition()
                if nx == lastNx and ny == lastNy then return end
                lastNx, lastNy = nx, ny
                tipUnderCursor(self)
            end
            f:SetScript("OnEnter", function(self)
                hover = self
                lastNx, lastNy = map:GetNormalizedCursorPosition()
                tipUnderCursor(self)
                self:SetScript("OnUpdate", follow)
            end)
            f:SetScript("OnLeave", function(self)
                self:SetScript("OnUpdate", nil)
                lastNx, lastNy = nil, nil
                if hover == self then hover = nil end
                if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
            end)
            pool[n] = f
        end
        used = n
        return f
    end

    -- The patrol routes' frame: over the map, never in the mouse's way. It shows the tooltip of a route under
    -- the mouse (a circle's own tooltip goes first).
    local function routeFrame()
        if routes then return routes end
        local canvas = map:GetCanvas()
        routes = CreateFrame("Frame", nil, canvas)
        routes:SetAllPoints(canvas)
        if routes.EnableMouse then routes:EnableMouse(false) end
        local lastNx, lastNy
        routes:SetScript("OnUpdate", function(self)
            if not hasRoutes or hover then
                routeTip = nil
                lastNx, lastNy = nil, nil
                return
            end
            if not canvas:IsMouseOver() then
                if routeTip then
                    routeTip = nil
                    if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
                end
                lastNx, lastNy = nil, nil
                return
            end
            local nx, ny = map:GetNormalizedCursorPosition()
            if nx == lastNx and ny == lastNy then return end
            lastNx, lastNy = nx, ny
            if anyUnderCursor() then
                -- Another pin's tooltip (a quest icon) stays.
                if routeTip or not GameTooltip:IsShown() then
                    routeTip = true
                    tipUnderCursor(self)
                end
            elseif routeTip then
                routeTip = nil
                if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
            end
        end)
        return routes
    end

    local function line()
        linesUsed = linesUsed + 1
        local l = lines[linesUsed]
        if not l then
            l = routeFrame():CreateLine(nil, "ARTWORK")
            l:SetColorTexture(RED[1], RED[2], RED[3], 1)
            lines[linesUsed] = l
        end
        return l
    end

    -- OpenMap's stitched world map (when it shows): its art covers the canvas, and the map under the view is a
    -- continent. Its API places a zone's point on that map and tells the level its art reaches.
    local function stitched()
        local api = _G.OpenMapAPI
        if api and api.IsStitched and api.WorldFromMap and api.MapFromWorld then
            local ok, on = pcall(api.IsStitched)
            if ok and on then return api end
        end
    end

    -- A point of a zone (0..1) on the map shown now (0..1 of its canvas, may lie past it), or nil.
    local function toShown(api, from, here, x, y)
        if from == here then return x, y end
        if api then
            local ok, u, v = pcall(api.WorldFromMap, from, x, y)
            if not (ok and u) then return end
            local ok2, mx, my = pcall(api.MapFromWorld, here, u, v)
            if ok2 and mx then return mx, my end
            return
        end
        -- Blizzard's map: a zone on its continent (or the other way round), through world positions.
        if not (C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos and CreateVector2D) then return end
        local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, from, CreateVector2D(x, y))
        if not (ok and cont and world) then return end
        local ok2, _, pos = pcall(C_Map.GetMapPosFromWorldPos, cont, world, here)
        if not (ok2 and pos) then return end
        local px, py = pos:GetXY()
        if px < -0.05 or px > 1.05 or py < -0.05 or py > 1.05 then return end
        return px, py
    end

    -- One quest area's points in groups of nearby points, worked out on each point's own zone (0..1), then put
    -- on the map shown now: { x, y, r } in canvas units.
    local function clusters(pts, here, w, h, api)
        local groupsOf = {}
        for _, p in ipairs(pts) do
            if p.map and p.x and p.x >= 0 then
                local px, py = p.x / 100, p.y / 100
                local list = groupsOf[p.map]
                if not list then
                    list = {}
                    groupsOf[p.map] = list
                end
                local into
                for _, c in ipairs(list) do
                    local dx, dy = px - c.sx / c.n, py - c.sy / c.n
                    if dx * dx + dy * dy <= LINK * LINK then
                        into = c
                        break
                    end
                end
                if not into then
                    into = { sx = 0, sy = 0, n = 0, pts = {} }
                    list[#list + 1] = into
                end
                into.sx, into.sy, into.n = into.sx + px, into.sy + py, into.n + 1
                into.pts[#into.pts + 1] = { px, py }
            end
        end
        local out = {}
        for from, list in pairs(groupsOf) do
            for _, c in ipairs(list) do
                local cx, cy = c.sx / c.n, c.sy / c.n
                local r = 0
                for _, q in ipairs(c.pts) do
                    r = math.max(r, math.sqrt((q[1] - cx) ^ 2 + (q[2] - cy) ^ 2))
                end
                r = math.max(MIN_R, math.min(MAX_R, r + PAD))
                local x, y = toShown(api, from, here, cx, cy)
                local ex, ey = toShown(api, from, here, cx + r, cy)
                if not ex then ex, ey = toShown(api, from, here, cx - r, cy) end
                if x and ex then
                    local cr = math.sqrt(((ex - x) * w) ^ 2 + ((ey - y) * h) ^ 2)
                    -- Never smaller than a dot one can point at, whatever the zoom.
                    out[#out + 1] = { x = x * w, y = y * h, r = math.max(cr, 6) }
                end
            end
        end
        return out
    end

    local queue
    local retries = 0

    -- What is drawn now was worked out for this key: the same again (the settling redraws after the map opens,
    -- a quest log update that changed nothing for the quest) keeps it as it is.
    local drawnKey
    -- Worked out circles and route segments by key (the quest's areas and their place on a map are the same
    -- each time the map shows them): { circles, segments }. Kept for a few maps only.
    local layouts, layoutCount = {}, 0
    local LAYOUTS = 16

    local function clear()
        for i = 1, used do pool[i]:Hide() end
        for i = 1, linesUsed do lines[i]:Hide() end
        hover = nil
        used, linesUsed = 0, 0
        hasRoutes = false
        wipe(shown)
        drawnKey = nil
    end

    -- The quest's state: its areas change only with it (objectives done, complete).
    local function questState(id)
        local s = { id, C_QuestLog.IsComplete(id) and "c" or "" }
        for _, obj in ipairs(C_QuestLog.GetQuestObjectives(id) or {}) do
            s[#s + 1] = obj.finished and "1" or "0"
        end
        return table.concat(s, ":")
    end

    local function layout(id, mapID, w, h, api)
        local ok, areas, complete = pcall(C.questAreas, id)
        local out = { circles = {}, segments = {}, complete = complete }
        if not (ok and areas) then return out end
        local width = math.max(4, ROUTE * w)
        out.width = width
        for _, a in ipairs(areas) do
            for _, c in ipairs(clusters(a.pts, mapID, w, h, api)) do
                c.label = a.label
                out.circles[#out.circles + 1] = c
            end
            -- Where its NPCs walk: the whole route, not just where they stand.
            for _, path in ipairs(a.paths or {}) do
                local px, py
                for _, q in ipairs(path.pts) do
                    local x, y = toShown(api, path.map, mapID, q[1], q[2])
                    if x then x, y = x * w, y * h end
                    if x and px and #out.segments < MAX_SEGMENTS then
                        out.segments[#out.segments + 1] = { px, py, x, y, a.label }
                    end
                    px, py = x, y
                end
            end
        end
        return out
    end

    local function draw()
        pending = nil
        local focus = C.mapFocus
        if dbError or not focus or not settings().mapAreas or not map:IsShown() then
            clear()
            return
        end
        local mapID = map:GetMapID()
        local canvas = map:GetCanvas()
        local w, h = canvas:GetWidth(), canvas:GetHeight()
        if not mapID or w <= 0 then
            clear()
            -- The map is not laid out yet (just opened): again on the next frames.
            if retries < 40 then
                retries = retries + 1
                queue(0)
            end
            return
        end
        retries = 0
        local title
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            if info and not info.isHeader and info.questID == focus then title = info.title or ("#" .. focus) end
        end
        if not title then
            clear()
            return
        end
        local api = stitched()
        -- Over the map art: OpenMap's reaches up to its own level.
        local level = canvas:GetFrameLevel() + 2
        if api and api.ArtTopLevel then
            local ok, top = pcall(api.ArtTopLevel)
            if ok and type(top) == "number" then level = math.max(level, top + 1) end
        end
        local lkey = table.concat({ questState(focus), mapID, ("%.1f:%.1f"):format(w, h), api and "s" or "" }, "|")
        local key = table.concat({ lkey, level, InCombatLockdown() and "c" or "" }, "|")
        if key == drawnKey then return end
        clear()
        drawnKey = key
        local lay = layouts[lkey]
        if not lay then
            if layoutCount >= LAYOUTS then
                wipe(layouts)
                layoutCount = 0
            end
            lay = layout(focus, mapID, w, h, api)
            -- (nothing found may be the quest data still loading: worked out again next time)
            if #lay.circles > 0 or #lay.segments > 0 then
                layouts[lkey] = lay
                layoutCount = layoutCount + 1
            end
        end
        local rf = routeFrame()
        if not InCombatLockdown() then rf:SetFrameLevel(level) end
        rf:SetAlpha(0.45)
        local complete = lay.complete
        for _, c in ipairs(lay.circles) do
            local f = circle()
            f:ClearAllPoints()
            f:SetPoint("CENTER", canvas, "TOPLEFT", c.x, -c.y)
            f:SetSize(2 * c.r, 2 * c.r)
            -- (a frame level on the map cannot change in combat)
            if not InCombatLockdown() then f:SetFrameLevel(level) end
            f.tex:SetVertexColor(RED[1], RED[2], RED[3], AREA_ALPHA)
            f:Show()
            shown[#shown + 1] = { x = c.x, y = c.y, r = c.r, questID = focus, title = title, label = c.label,
                turnin = complete }
        end
        local width = lay.width
        for _, s in ipairs(lay.segments) do
            local l = line()
            l:SetStartPoint("TOPLEFT", canvas, s[1], -s[2])
            l:SetEndPoint("TOPLEFT", canvas, s[3], -s[4])
            l:SetThickness(width)
            l:Show()
            shown[#shown + 1] = { x = s[1], y = s[2], x2 = s[3], y2 = s[4], r = width / 2 + 2, questID = focus,
                title = title, label = s[5], turnin = complete }
            hasRoutes = true
        end
    end

    -- Many changes come at once (map change, quest log): draw once, a moment later.
    local drawToken = 0
    -- Drawn inside Blizzard's map calls too: an error of ours is reported but never stops the map's own code.
    local function safeDraw()
        local ok, err = pcall(draw)
        if not ok then
            pending = nil
            local handler = geterrorhandler and geterrorhandler()
            if handler then handler(err) end
        end
    end
    queue = function(delay)
        if pending then return end
        pending = true
        local tok = drawToken
        C_Timer.After(delay or 0.05, function()
            if tok ~= drawToken then return end
            safeDraw()
        end)
    end
    -- (asked from outside: a new quest to show or a setting, always drawn again)
    C.redrawMapAreas = function()
        drawnKey = nil
        queue()
    end

    -- The map opened or shows another map: drawn at once, and again when its layout has settled (not waiting
    -- on queue's flag, so nothing in between swallows it).
    local function now()
        retries = 0
        safeDraw()
        local tok = drawToken
        for _, delay in ipairs({ 0.15, 0.6 }) do
            C_Timer.After(delay, function()
                if tok == drawToken and map:IsShown() then safeDraw() end
            end)
        end
    end
    if map.OnMapChanged then hooksecurefunc(map, "OnMapChanged", now) end
    map:HookScript("OnShow", now)
    map:HookScript("OnHide", function()
        C.mapFocus = nil
        drawToken = drawToken + 1
        pending = nil
        clear()
    end)
    -- OpenMap: its view moves the map underneath, or switches between its map and Blizzard's.
    local api = _G.OpenMapAPI
    if api and api.RegisterCallback then
        local owner = {}
        pcall(api.RegisterCallback, owner, "OpenMap_StitchedChanged", function()
            wipe(layouts)
            layoutCount = 0
            queue()
        end)
        pcall(api.RegisterCallback, owner, "OpenMap_ViewChanged", function() queue() end)
    end
    local ev = CreateFrame("Frame")
    ev:RegisterEvent("QUEST_LOG_UPDATE")
    -- (drawn in combat at the map's default level: set right once it ends)
    ev:RegisterEvent("PLAYER_REGEN_ENABLED")
    ev:SetScript("OnEvent", function()
        if map:IsShown() then queue() end
    end)
end

---------------------------------------------------------------------------
-- Settings page in the main window
---------------------------------------------------------------------------

local pages = {}

local function refreshPage()
    local anyVisible = false
    for _, pg in ipairs(pages) do
        if pg:IsVisible() then anyVisible = true; break end
    end
    if not anyVisible then return end
    local s = settings()
    local statusText
    if dbError then
        statusText = "|cffff6060" .. L.QT_NO_DB:format(dbError) .. "|r"
    else
        readHere()
        local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
        local version = getMeta and getMeta("QuestieDB", "Version") or "?"
        local state = indexState == "ready" and "" or ("  " .. L.QT_LOADING)
        local wwtLine = ""
        if type(_G.WhoWonThatAPI) == "table" then
            local wv = getMeta and getMeta("WhoWonThat", "Version") or ""
            wwtLine = "\nWho Won That " .. (wv ~= "" and wv or "active")
        end
        statusText = ("QuestieDB %s%s\n%s%s"):format(version, wwtLine,
            L.QT_AREA:format(areaName(here.area) .. (here.area and (" (" .. here.area .. ")") or "")), state)
    end
    for _, pg in ipairs(pages) do
        if pg:IsVisible() then
            for key, cb in pairs(pg.checks) do cb:SetChecked(s[key] and true or false) end
            if pg.showSize then pg.showSize() end
            if pg.showBagLimit then pg.showBagLimit() end
            if pg.refreshTheme then pg.refreshTheme() end
            pg.status:SetText(statusText)
            pg.fit()
        end
    end
end

function C.refreshTheme()
    applyFonts()
    if C.skinTracker then C.skinTracker() end
    if C.skinAlert then C.skinAlert() end
    if C.skinToasts then C.skinToasts() end
    if C.skinLootBanner then C.skinLootBanner() end
    if C.skinItemButtons then C.skinItemButtons() end
    if C.skinDetails then C.skinDetails() end
    if frame then
        frame:SetWidth(WIDTH)
        scroll:SetWidth(WIDTH - 2 * PAD)
        content:SetWidth(WIDTH - 2 * PAD)
    end
    queueRender(true)
    refreshPage()
end

-- The first render after login read the QuestieDB data of every quest in the log in one frame (its first read of a quest
-- is the slow one) and hit the game's "script ran too long". Read it a few ms per frame first, then draw.
function C.warmThenRefresh()
    local keys = { "name", "objectives", "sourceItemId", "requiredSourceItems", "startedBy", "finishedBy", "zoneOrSort",
        "preQuestSingle", "preQuestGroup" }
    local ids = {}
    if QDB and C_QuestLog and C_QuestLog.GetNumQuestLogEntries then
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            if info and not info.isHeader and info.questID then ids[#ids + 1] = info.questID end
        end
    end
    local clock = debugprofilestop
    if #ids == 0 or not clock then
        C.refreshTheme()
        return
    end
    local n = -1
    local deadline = GetTime() + 15 -- never leave the tracker undrawn, whatever goes wrong below
    C.warming = true
    -- Blizzard's tracker is muted by the render, which waits: mute it now so it never shows meanwhile.
    if settings().enabled and not dbError then setBlizzardMuted(true) end
    -- Skins, fonts and the settings page do not need the data: apply them now (the render itself waits).
    C.refreshTheme()
    local waiter = CreateFrame("Frame")
    waiter:SetScript("OnUpdate", function(self)
        local ok, done = pcall(function()
            -- The first read of a field a quest lacks makes QuestieDB list every quest ID: a frame of its own.
            if n < 0 then
                n = 0
                pcall(QDB.Quest.GetAllIds)
                return false
            end
            local start = clock()
            while n < #ids and clock() - start < 5 do
                n = n + 1
                for _, key in ipairs(keys) do field(QDB.Quest, ids[n], key) end
            end
            return n >= #ids
        end)
        if done or not ok or GetTime() > deadline then
            self:SetScript("OnUpdate", nil)
            self:Hide()
            C.warming = nil
            C.refreshTheme()
        end
    end)
end

-- A true / false setting changed (the settings page or the setup guide): everything that depends on it follows.
function C.settingChanged(key, value)
    settings()[key] = value
    if value then ns.Conflicts.OurSettingOn(key) end
    C.settingsChanged({ [key] = value })
end

-- Several settings at once (the settings panel's "Defaults"): everything follows once, not once per setting, and
-- nothing is taken back from Questie (only a switch turned on by hand does that).
function C.settingsChanged(changes)
    local s = settings()
    for key, value in pairs(changes) do s[key] = value end
    if changes.itemAlert == false and alertFrame and alertFrame.questID then alertFrame:Hide() end
    if changes.lootReminder == false and ns.LootReminder and ns.LootReminder.Reset then
        ns.LootReminder.Reset()
    end
    if changes.itemAlert ~= nil or changes.itemButton ~= nil then checkNow() end
    if changes.plater ~= nil and ns.Plater_Refresh then ns.Plater_Refresh() end
    if (changes.plateIcons ~= nil or changes.plater ~= nil) and ns.PlateIcons_Refresh then
        ns.PlateIcons_Refresh()
    end
    if ns.EasyTank and ns.EasyTank.RefreshAll and (changes.easyTank ~= nil or changes.easyTankGPS ~= nil
        or changes.easyTankOpenMap ~= nil) then
        ns.EasyTank.RefreshAll()
    end
    if C.redrawMapAreas then C.redrawMapAreas() end
    if ns.QG_Refresh then ns.QG_Refresh() end
    if ns.PartyMap_Refresh then ns.PartyMap_Refresh() end
    if ns.ObjectiveMap_Refresh then ns.ObjectiveMap_Refresh() end
    if ns.Gather_Refresh then ns.Gather_Refresh() end
    if ns.RouteMap_Refresh then ns.RouteMap_Refresh() end
    -- (the route is planned again over the other kind of distance)
    if (changes.realPaths ~= nil or changes.routeOrder ~= nil) and ns.Route then ns.Route.Clear() end
    if ns.Arrow and (changes.arrowRoute ~= nil or changes.waypointArrow ~= nil or changes.routePickups ~= nil) then ns.Arrow.Follow(true) end
    if ns.Trail and (changes.routeTrail ~= nil or changes.waypointArrow ~= nil) then ns.Trail.Refresh() end
    if ns.ArrowPanel and (changes.arrowAttached ~= nil or changes.enabled ~= nil or changes.arrowPanelOpen ~= nil) then
        ns.ArrowPanel.Refresh(true)
    end
    if changes.realPaths ~= nil then
        if ns.Walk then ns.Walk.Reset() end
        if ns.Next then ns.Next.Forget() end
    end
    if C.shopRefresh then C.shopRefresh() end
    queueRender(true)
    refreshPage()
end

-- The tracker's text size, one step up or down.
function C.setSize(delta)
    local s = settings()
    s.fontSize = math.max(FONT_MIN, math.min(FONT_MAX, (s.fontSize or 13) + delta))
    applyFonts()
    if frame then
        frame:SetWidth(WIDTH)
        scroll:SetWidth(WIDTH - 2 * PAD)
        content:SetWidth(WIDTH - 2 * PAD)
    end
    queueRender(true)
    refreshPage()
end

-- The bags-full dungeon alert's limit (free slots), one step up or down.
function C.setBagsFullThreshold(delta)
    local s = settings()
    s.bagsFullThreshold = math.max(1, math.min(30, (tonumber(s.bagsFullThreshold) or 6) + delta))
    refreshPage()
end

-- Every window of the tracker back where it starts.
function C.resetPositions()
    settings().pos = nil
    settings().width = nil
    settings().maxHeight = nil
    settings().collapsed = false
    settings().itemPos = nil
    settings().alertPos = nil
    settings().toastPos = nil
    settings().lootReminderPos = nil
    C.applySize()
    C.placeToasts(true)
    if C.placeLootBanner then C.placeLootBanner(true) end
    if frame then
        frame:SetWidth(WIDTH)
        scroll:SetWidth(WIDTH - 2 * PAD)
        content:SetWidth(WIDTH - 2 * PAD)
        placeFrame()
    end
    if big then
        if InCombatLockdown() then syncPending = true else placeBig() end
    end
    if alertFrame then placeAlert() end
    if ns.EasyTank and ns.EasyTank.ResetPosition then ns.EasyTank.ResetPosition() end
    queueRender(true)
end

-- Shows the alert until right-clicked, to drag it where it should appear.
function C.moveAlert()
    showAlert(L.QT_ALERT_DEMO, nil, true)
    C.placeToasts()
end

function C.openCleanup()
    if not dbError then openCleanup() end
end

-- The page scrolls: the options do not fit the window's height, and long labels wrap to its width.
local PAGE_W = 386          -- default scroll child width (the 420 window, less the scroll bar)

local function build(p, width)
    local pageW = width or PAGE_W
    local labelW = pageW - 14 - 26 - 8
    local sf = CreateFrame("ScrollFrame", nil, p, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 4, -2)
    sf:SetPoint("BOTTOMRIGHT", -30, 8)
    if ns.Theme and ns.Theme.SkinScrollBar and sf.ScrollBar then
        ns.Theme.SkinScrollBar(sf.ScrollBar)
    end
    local pg = CreateFrame("Frame", nil, sf)
    pg:SetSize(pageW, 1)
    sf:SetScrollChild(pg)
    pg.checks = {}
    pg.fit = function()
        if not pg.status then return end
        local _, _, _, _, top = pg.status:GetPoint(1)
        pg:SetHeight(math.max(1, -top + pg.status:GetStringHeight() + 12))
    end
    local y = -6
    local function check(key, text)
        local cb = ns.MakeCheck(pg, 10, y, text, function(self)
            C.settingChanged(key, self:GetChecked() and true or false)
        end)
        -- A long label wraps under itself, next to the box.
        cb.label:ClearAllPoints()
        cb.label:SetPoint("TOPLEFT", cb, "TOPRIGHT", 2, -5)
        cb.label:SetWidth(labelW)
        cb.label:SetJustifyH("LEFT")
        cb.label:SetWordWrap(true)
        pg.checks[key] = cb
        y = y - math.max(24, cb.label:GetStringHeight() + 10)
    end
    -- With the game's settings panel (Panel.lua) the switches live there: this window is the look editor.
    local native = ns.settingsCategory ~= nil
    if not native then
    check("enabled", L.QT_ENABLE)
    check("locked", L.QT_LOCK)
    check("itemButton", L.QT_ITEM_BIG)
    check("itemAlert", L.QT_ITEM_ALERT)
    check("hintsEverywhere", L.QT_HINTS)
    check("dropRates", L.QT_DROP_RATES)
    check("reminders", L.QT_REMINDERS)
    check("bagsFullReminder", L.QT_BAGS_FULL_OPT)
    check("shopHighlight", L.QT_SHOP_HIGHLIGHT)
    check("shopAutoBuy", L.QT_SHOP_AUTOBUY)
    check("autoRepair", ns.VendorNote(L.QT_AUTO_REPAIR))
    check("autoSellJunk", ns.VendorNote(L.QT_AUTO_SELL_JUNK))
    check("lootToast", L.QT_LOOT_TOAST)
    check("hideBlizzMsgs", L.QT_HIDE_BLIZZ)
    check("turnInAdvice", L.QT_TURNIN_OPT)
    check("paceFooter", L.QT_PACE_OPT)
    check("routeOrder", L.QT_ROUTE_OPT)
    check("routePickups", L.QT_PICKUP_OPT)
    check("hearthHint", L.QT_HEARTH_OPT)
    check("whereNext", L.QT_NEXT_OPT)
    check("realPaths", L.QT_REAL_PATHS)
    check("autoTurnIn", L.QT_AUTO_TURNIN)
    check("autoAccept", L.QT_AUTO_ACCEPT)
    check("autoShareDungeon", L.QT_AUTO_SHARE_DUNGEON)
    check("wwtIntegration", L.QT_WWT_OPT)
    check("partyProgress", L.QT_PARTY_OPT)
    check("partyMap", L.QT_PARTY_MAP)
    check("partyMapMinimap", L.QT_GIVERS_MINIMAP)
    check("plater", L.QT_PLATER_OPT)
    check("questTooltips", L.QT_TOOLTIPS_OPT)
    check("questLinks", L.QT_LINKS_OPT)
    check("linkWindow", L.QT_LINK_WINDOW)
    check("announceProgress", L.QT_ANNOUNCE_OPT)
    check("mapAreas", L.QT_MAP_AREAS)
    check("objectiveMap", L.QT_OBJ_MAP)
    check("objectiveMapMinimap", L.QT_GIVERS_MINIMAP)
    check("routeMap", L.QT_ROUTE_MAP)
    check("gatherNodes", L.QT_GATHER)
    check("gatherMinimap", L.QT_GATHER_MINIMAP)
    check("questGivers", L.QT_GIVERS)
    check("questGiversMinimap", L.QT_GIVERS_MINIMAP)
    check("questGiversLow", L.QT_GIVERS_LOW)
    check("questGiversRepeat", L.QT_GIVERS_REPEAT)
    check("questGiversProf", L.QT_GIVERS_PROF)
    check("escortAlert", L.QT_ESCORT_OPT)
    check("rareAlert", L.QT_RARE_OPT)
    check("lootReminder", L.QT_LOOT_REMIND_OPT)
    check("lootReminderParty", L.QT_LOOT_PARTY_OPT)
    check("easyTank", L.OPT_ET_ENABLE)
    check("easyTankGPS", L.OPT_ET_GPS)
    check("easyTankOpenMap", L.OPT_ET_OPENMAP)
    -- The bags-full dungeon alert's limit: - / + buttons.
    local bagLabel = pg:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    bagLabel:SetPoint("TOPLEFT", 14, y - 6)
    pg.showBagLimit = function()
        bagLabel:SetText(L.OPT_BAGS_FULL_LIMIT .. ": " .. tostring(settings().bagsFullThreshold or 6))
    end
    local fewer = ns.MakeButton(pg, "-", 28)
    fewer:SetPoint("LEFT", bagLabel, "RIGHT", 10, 0)
    fewer:SetScript("OnClick", function() C.setBagsFullThreshold(-1) end)
    local more = ns.MakeButton(pg, "+", 28)
    more:SetPoint("LEFT", fewer, "RIGHT", 4, 0)
    more:SetScript("OnClick", function() C.setBagsFullThreshold(1) end)
    pg.showBagLimit()
    y = y - 30
    end

    -- Text size of the tracker: - / + buttons.
    local sizeLabel = pg:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    sizeLabel:SetPoint("TOPLEFT", 14, y - 6)
    pg.showSize = function()
        sizeLabel:SetText(L.QT_FONT_SIZE:format(settings().fontSize or 13))
    end
    local smaller = ns.MakeButton(pg, "-", 28)
    smaller:SetPoint("LEFT", sizeLabel, "RIGHT", 10, 0)
    smaller:SetScript("OnClick", function() C.setSize(-1) end)
    local bigger = ns.MakeButton(pg, "+", 28)
    bigger:SetPoint("LEFT", smaller, "RIGHT", 4, 0)
    bigger:SetScript("OnClick", function() C.setSize(1) end)
    pg.showSize()
    y = y - 30

    if ns.Theme and ns.Theme.BuildOptions then
        y = ns.Theme.BuildOptions(pg, y, pageW, ns.Theme.NotifyChange or C.refreshTheme)
    end

    if not native then
    local reset = ns.MakeButton(pg, L.QT_RESET, 170)
    reset:SetPoint("TOPLEFT", 12, y - 4)
    reset:SetScript("OnClick", C.resetPositions)
    -- Shows the alert until right-clicked, to drag it where it should appear.
    local moveAlert = ns.MakeButton(pg, L.QT_ALERT_MOVE, 170)
    moveAlert:SetPoint("LEFT", reset, "RIGHT", 8, 0)
    moveAlert:SetScript("OnClick", C.moveAlert)
    local clean = ns.MakeButton(pg, L.QC_OPEN, 348)
    clean:SetPoint("TOPLEFT", reset, "BOTTOMLEFT", 0, -6)
    clean:SetScript("OnClick", C.openCleanup)
    -- Who does the features another addon (Questie, Monra Bag System...) does too: the shared window.
    local shared = ns.MakeButton(pg, L.CF_OPEN, 348)
    shared:SetPoint("TOPLEFT", clean, "BOTTOMLEFT", 0, -6)
    shared:SetScript("OnClick", function() ns.Conflicts.Open() end)
    -- The setup guide again (Setup.lua).
    local guide = ns.MakeButton(pg, L.SU_OPEN, 348)
    guide:SetPoint("TOPLEFT", shared, "BOTTOMLEFT", 0, -6)
    guide:SetScript("OnClick", function()
        if ns.ShowSetup then ns.ShowSetup() end
    end)
    y = y - 114
    end

    pg.status = pg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    pg.status:SetPoint("TOPLEFT", 12, y - 6)
    pg.status:SetWidth(pageW - 24)
    pg.status:SetJustifyH("LEFT")

    pages[#pages + 1] = pg
    p:HookScript("OnShow", refreshPage)
    refreshPage()
end

ns.AddPage({ key = "quests", label = L.TAB_QUESTS, build = build, refresh = refreshPage })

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
        if settings().rareAlert == false or not next(QDB) or C.onTaxi() then return end
        -- Built again when the quest log moved (C.spotDirty, set by the tracker's events), else once a minute.
        if C.spotDirty or GetTime() - wantedAt > WANTED_TTL then
            C.spotDirty = nil
            rebuild()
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
                    DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99Quest Tracker Pro|r: " .. msg .. " "
                        .. L.QT_RARE_FOUND_SUB:format(questText(quests, true)))
                    local ids = {}
                    for _, q in ipairs(quests) do ids[#ids + 1] = q.id end
                    C.spotGlow(ids)
                    if PlaySound then pcall(PlaySound, 8959) end
                end
            end
        end
    end

    local starter = CreateFrame("Frame")
    starter:RegisterEvent("PLAYER_LOGIN")
    starter:SetScript("OnEvent", function(self)
        self:UnregisterAllEvents()
        C_Timer.NewTicker(SPOT_TICK, spotTick)
    end)
end
C.rareSpotter()

-- Other files (party progress) ask the tracker to redraw.
ns.QT_Refresh = function() queueRender() end
-- The theme's accent colour (the route's map marks, RouteMap.lua).
ns.QT_Accent = function() return C.accent end
-- QuestGivers.lua (quest givers on the maps) reads quests through the tracker's own rules.
ns.QT = {
    dbError = dbError, db = QDB, field = field, settings = settings, loadZones = loadZones, zone = zone,
    canon = canon, canTake = canTake, hidden = questieHidden, done = done, onQuest = onQuest, fits = function(...) return C.fitsPlayer(...) end, playerPos = playerPos, difficultyRGB = difficultyRGB,
    toWorld = toWorld, nearbyNpcs = nearbyNpcs, showAlert = showAlert, tooHard = tooHard,
    distance = function(...) return C.questDistance(...) end,
    waypoint = function(...) return C.waypoint(...) end,
    -- Where a quest is done (mode "objective" or "turnin"): groups { label, match, pts = { map, x, y } }.
    groups = function(...) return C.questGroups(...) end,
    -- Is the quest's objective of this name (a mob, an item) finished in the quest log?
    objectiveDone = objectiveDone, owned = function(id) return owned(id) end,
    weeklyResetSeconds = C.weeklyResetSeconds,
    weeklyShortTime = C.weeklyShortTime,
    parseWeeklyRoutes = C.parseWeeklyRoutes,
    weeklyAssign = C.weeklyAssign,
    lookTargets = C.lookTargets,
    itemSources = C.itemSources,
    npcWing = function(...) return C.npcWing(...) end,
    droppersWing = function(...) return C.droppersWing(...) end,
    auctionSpots = function(...) return C.auctionSpots(...) end,
    isImportant = function(...) return C.isImportant(...) end,
    buyPrice = function(...) return C.buyPrice(...) end,
    -- The side of the tracker with more room (the item tab, tooltips and the arrow's panel all take it).
    sideFor = function() return C.tipSideFor(nil, frame) end,
    -- The item tab by the tracker's top (the arrow's panel goes under it): its height, or nil when not shown.
    useTabHeight = function() return C.useTab and C.useTab:IsShown() and C.USE_TAB_H or nil end,
    -- The tracker's own look for a panel beside it (the arrow's): its colours (C), its font objects, its header
    -- height, and skin(f, head) - the window and the header bar exactly as the tracker draws them.
    look = function() return C end,
    fonts = { text = FONT_TEXT, title = FONT_TITLE, head = FONT_HEAD },
    headerHeight = function() return HEADER_H end,
    skin = function(f, h)
        C.setBackdrop(f, C.trackerBgAlpha)
        if C.trackerEdge == false and f.SetBackdropBorderColor then f:SetBackdropBorderColor(0, 0, 0, 0) end
        if h then
            h.band:SetTexCoord(0, 1, 0, 1)
            h.band:SetColorTexture(C.band[1], C.band[2], C.band[3], C.band[4])
            if C.headerArt then ns.Theme.SetAtlasSafe(h.band, C.headerArt) end
            h.line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], C.headerArt and 0 or (C.headerLineAlpha or 0.45))
        end
    end,
}
-- The setup guide changes the same settings the same way the settings page does.
ns.QT_SettingChanged = C.settingChanged
ns.QT_SettingsBatch = function(changes) C.settingsChanged(changes) end
ns.QT_ChangeFontSize = C.setSize
-- The game's settings panel (Panel.lua).
ns.QT_RefreshTheme = function() C.refreshTheme() end
ns.QT_ResetPositions = function() C.resetPositions() end
-- The sections window (Panel.lua): keys in the current order, their names, and a redraw after a change.
ns.QT_Sections = {
    order = function() return C.sectionOrder() end,
    defaults = C.SECTIONS,
    label = function(key) return C.sectionLabel(key) end,
    changed = function()
        queueRender(true)
        -- (hiding "On the way" stops the quest givers' background work it needs, showing it starts it)
        if ns.QG_Refresh then ns.QG_Refresh() end
    end,
}
ns.QT_MoveAlert = function() C.moveAlert() end
ns.QT_OpenCleanup = function() C.openCleanup() end
ns.QT_CleanupCandidates = function()
    if dbError then return {} end
    return C.cleanupCandidates()
end
ns.QT_GrayQuests = function()
    if dbError then return {} end
    return C.lowLevelQuestCandidates()
end
-- QuestLinks.lua: a clicked quest link opens the quest window (the same quest again closes it).
ns.QT_ShowDetails = function(questID)
    if dbError or type(questID) ~= "number" then return false end
    showDetails(questID)
    return true
end
-- Conflicts.lua changed our settings.
ns.QT_SettingsChanged = function()
    if ns.QG_Refresh then ns.QG_Refresh() end
    if ns.ObjectiveMap_Refresh then ns.ObjectiveMap_Refresh() end
    if ns.Gather_Refresh then ns.Gather_Refresh() end
    queueRender(true)
    refreshPage()
end

---------------------------------------------------------------------------
-- Who Won That bridge & public QuestTrackerProAPI
---------------------------------------------------------------------------

function C.setupWWTBridge()
    local hookedWWT = false
    local wishCacheKey, wishCacheList, wishCacheByNpc, wishHasPlaceholder

    local function simpleName(s)
        if type(s) ~= "string" then return nil end
        local out = s:lower():gsub("[%p%c%d]", ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " "):gsub("^the ", "")
        return out ~= "" and out or nil
    end

    local function wwtDungeonList()
        local wwt = _G.WhoWonThatAPI
        if type(wwt) ~= "table" or type(wwt.GetDungeonLoot) ~= "function" or type(wwt.IsWished) ~= "function" then
            return {}, {}
        end
        local key = here.instanceName or (here.area and areaName(here.area)) or (C.currentJournalDungeon and C.currentJournalDungeon())
        if not key then return {}, {} end
        if wishCacheKey == key and wishCacheList then
            return wishCacheList, wishCacheByNpc
        end
        local ok, info = pcall(wwt.GetDungeonLoot, key)
        local list, byNpc = {}, {}
        if ok and type(info) == "table" and type(info.bosses) == "table" then
            wishHasPlaceholder = false
            for _, boss in ipairs(info.bosses) do
                for _, itemID in ipairs(boss.items or {}) do
                    local wok, wished = pcall(wwt.IsWished, itemID)
                    if wok and wished then
                        local lbl = itemLabel(itemID)
                        if lbl:sub(1, 1) == "#" then wishHasPlaceholder = true end
                        local entry = {
                            itemID = itemID,
                            name = lbl,
                            bossName = boss.name,
                            bossNpc = boss.npc,
                            dungeonKey = info.key,
                            dungeonName = info.name,
                        }
                        list[#list + 1] = entry
                        if boss.npc then
                            byNpc[boss.npc] = byNpc[boss.npc] or {}
                            table.insert(byNpc[boss.npc], entry)
                        end
                    end
                end
            end
        end
        wishCacheKey, wishCacheList, wishCacheByNpc = key, list, byNpc
        C.wwtWishlistByNpc = byNpc
        return list, byNpc
    end

    function C.wwtWishlistForDungeon()
        local list = wwtDungeonList()
        return list
    end

    local function invalidateWishlist()
        wishCacheKey, wishCacheList, wishCacheByNpc, wishHasPlaceholder = nil, nil, nil, nil
        C.wwtWishlistByNpc = nil
        queueRender()
    end
    C.invalidateWishlist = function()
        if wishHasPlaceholder then invalidateWishlist() end
    end

    local lastEndWarn = {}
    local function onWWTEndOfRun(runInfo)
        if dbError or not settings().reminders or settings().wwtIntegration == false then return end
        readHere()
        if not (here.dungeon and here.area) then return end
        local warnKey = tostring(runInfo and runInfo.id or here.area) .. ":" .. tostring(here.area)
        if lastEndWarn[warnKey] and GetTime() - lastEndWarn[warnKey] < 30 then return end
        lastEndWarn[warnKey] = GetTime()

        local fdj = journal()
        local cur = C.currentJournalDungeon and C.currentJournalDungeon()
        local turnInInside, unfinished = {}, {}
        for _, e in ipairs(readLog()) do
            if logQuestHere(e) then
                local complete = C_QuestLog.IsComplete and C_QuestLog.IsComplete(e.id) and true or false
                local title = (e.info and e.info.title) or ("#" .. e.id)
                if complete then
                    local entry = cur and journalQuest(e.id)
                    local inside = (finisherAreas(e.id)[here.area] == true)
                        or (entry and entry.dungeon == cur and fdj and fdj.TurnInInsideDungeon
                            and fdj.TurnInInsideDungeon(entry.q.turnin, entry.dungeon))
                    if inside then
                        turnInInside[#turnInInside + 1] = title
                    end
                else
                    unfinished[#unfinished + 1] = title
                end
            end
        end
        local checklist = dungeonChecklist()
        local dName = (runInfo and runInfo.name) or areaName(here.area)
        if #turnInInside > 0 then
            local msg = L.QT_WWT_END_TURNIN:format(dName, table.concat(turnInInside, ", "))
            ns.say(msg)
            toast("wwt_end_turnin", { title = L.QT_TOAST_READY, sub = msg, color = C.done })
        elseif checklist.have and #checklist.have > 0 then
            local r = checklist.have[1]
            local msg = L.QT_WWT_END_HAVE:format(r.item[2] or "?", r.name)
            ns.say(msg)
            showAlert(msg, getIcon and getIcon(r.item[1]))
        elseif #unfinished > 0 then
            local msg = L.QT_WWT_END_UNFINISHED:format(dName, #unfinished, table.concat(unfinished, ", "))
            ns.say(msg)
            toast("wwt_end_open", { title = dName, sub = msg, color = C.warn })
        end
    end

    function C.hookWWT()
        if hookedWWT then return end
        local wwt = _G.WhoWonThatAPI
        if type(wwt) ~= "table" then return end
        hookedWWT = true
        if type(wwt.RegisterEndOfRun) == "function" then
            pcall(wwt.RegisterEndOfRun, onWWTEndOfRun)
        end
        if type(wwt.OnWishlistChanged) == "function" then
            pcall(wwt.OnWishlistChanged, invalidateWishlist)
        end
        if ns.Theme and ns.Theme.HookExternalEvents then
            ns.Theme.HookExternalEvents()
        end
        queueRender()
    end

    -- FDJ startItem index by itemID (fallback when QuestieDB has no startQuest for a custom item).
    local fdjStartItems
    local function findStartQuest(itemID)
        local sq = field(QDB.Item, itemID, "startQuest")
        if type(sq) == "number" and sq > 0 then return sq end
        local fdj = journal()
        if fdj and not fdjStartItems then
            fdjStartItems = {}
            for _, d in pairs(fdj.DB or {}) do
                for _, q in ipairs(type(d) == "table" and d.quests or {}) do
                    if type(q) == "table" and q.id and type(q.startItem) == "table" and type(q.startItem[1]) == "number" then
                        fdjStartItems[q.startItem[1]] = q.id
                    end
                end
            end
        end
        return fdjStartItems and fdjStartItems[itemID] or nil
    end

    local function getItemQuestInfo(itemID)
        if dbError or type(itemID) ~= "number" or itemID <= 0 then return nil end
        local startsQuest
        local sq = findStartQuest(itemID)
        if sq and sq > 0 then
            local Q = QDB.Quest
            local fits = C.ownSide(sq)
            local entry = journalQuest(sq)
            if fits and entry and entry.q then
                if entry.q.faction and entry.q.faction ~= "Both" and playerFaction and entry.q.faction ~= playerFaction then
                    fits = false
                end
                if type(entry.q.classOnly) == "string" and playerClass and entry.q.classOnly ~= playerClass then
                    fits = false
                end
            end
            local reqLvl = field(Q, sq, "requiredLevel") or (entry and entry.q and entry.q.requires) or 0
            local lvl = field(Q, sq, "questLevel") or reqLvl
            local plvl = UnitLevel("player") or 1
            local status
            if done(sq) then
                status = "done"
            elseif onQuest(sq) then
                status = (C_QuestLog.IsComplete and C_QuestLog.IsComplete(sq)) and "complete" or "in_log"
            elseif fits and reqLvl <= plvl then
                status = "available"
            else
                status = "locked"
            end
            local qname = (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(sq))
                or field(Q, sq, "name") or (entry and journalText(sq, entry, "name")) or ("#" .. sq)
            startsQuest = {
                id = sq,
                name = qname,
                level = lvl,
                minLevel = reqLvl,
                fits = fits,
                status = status,
            }
        end
        local selfList, partyList
        if ns.PartyProgress and ns.PartyProgress.ForItem then
            selfList, partyList = ns.PartyProgress.ForItem(itemID)
        end
        if not startsQuest and not selfList and not partyList then return nil end
        return { startsQuest = startsQuest, neededBySelf = selfList, neededByParty = partyList }
    end

    local FDJ_ALIASES = {
        ["stratholme main gate"] = { "stratholme living", "stratholme main gate", "stratholme" },
        ["stratholme service entrance"] = { "stratholme undead", "stratholme service entrance", "stratholme" },
        ["blackrock spire"] = { "lower blackrock spire", "upper blackrock spire", "blackrock spire" },
    }

    local function dungeonMatches(targetKey, candidate)
        local a = simpleName(targetKey)
        local b = simpleName(candidate)
        if not (a and b) then return false end
        if a == b then return true end
        local aliases = FDJ_ALIASES[a]
        if aliases then
            for _, al in ipairs(aliases) do
                if b == al or b:find(al, 1, true) == 1 then return true end
            end
        end
        -- Family match (e.g. "scarlet monastery" -> "scarlet monastery graveyard", "library", etc.)
        if b:find(a .. " ", 1, true) == 1 then return true end
        return false
    end

    -- The items unfinished quests in the log still need, with where they come from:
    -- { { itemID, name, questID, questName, ful, req, sources = { { id, name, rate, boss, dungeonName } },
    --     objects = { { id, name } } } }. npcID: only the items that NPC drops.
    local function questItemNeeds(npcID)
        if dbError then return {} end
        local out = {}
        for _, e in ipairs(readLog()) do
            local complete = C_QuestLog.IsComplete and C_QuestLog.IsComplete(e.id)
            local o = not complete and field(QDB.Quest, e.id, "objectives")
            for _, it in ipairs(type(o) == "table" and o[3] or C.none) do
                local itemID = it[1]
                local name = type(itemID) == "number" and itemLabel(itemID)
                if name and not objectiveDone(e.id, name) then
                    local src = C.itemSources(itemID) or { npcs = {}, objects = {} }
                    local match = not npcID
                    local sources = {}
                    for _, n in ipairs(src.npcs) do
                        if n.id == npcID then match = true end
                        sources[#sources + 1] = { id = n.id, name = n.name, rate = n.rate,
                            rateText = n.rate and ns.FormatDropRate(n.rate) or nil, boss = n.boss == true,
                            dungeonName = n.dungeonName }
                    end
                    if match then
                        local ful, req = 0, it[2] or 1
                        local lower = name:lower()
                        for _, obj in ipairs(C_QuestLog.GetQuestObjectives(e.id) or C.none) do
                            if obj.text and obj.text:lower():find(lower, 1, true) then
                                ful, req = obj.numFulfilled or 0, obj.numRequired or req
                                break
                            end
                        end
                        local objects = {}
                        for _, ob in ipairs(src.objects) do objects[#objects + 1] = { id = ob.id, name = ob.name } end
                        out[#out + 1] = {
                            itemID = itemID, name = name, questID = e.id,
                            questName = (e.info and e.info.title) or ("#" .. e.id),
                            ful = ful, req = req, sources = sources, objects = objects,
                        }
                    end
                end
            end
        end
        return out
    end

    local STATUS_ORDER = { complete = 1, in_log = 2, available = 3, prereq = 4, locked = 5, done = 6 }

    local function getDungeonQuests(dungeonKey, dungeonName)
        if dbError then return nil end
        loadZones()
        local searchKey = dungeonKey or dungeonName
        if not searchKey then return nil end
        local seen, ids = {}, {}
        local fdjMeta = {}
        local minLvl, maxLvl
        local function addQuestId(qid, meta)
            if type(qid) ~= "number" or qid <= 0 then return end
            if meta and not fdjMeta[qid] then fdjMeta[qid] = meta end
            if not seen[qid] then
                seen[qid] = true
                ids[#ids + 1] = qid
            end
        end

        local fdj = journal()
        if fdj and type(fdj.DB) == "table" then
            for dKey, d in pairs(fdj.DB) do
                if type(d) == "table" and (dungeonMatches(searchKey, dKey) or (dungeonName and dungeonMatches(dungeonName, dKey))) then
                    if type(d.levelMin) == "number" and (not minLvl or d.levelMin < minLvl) then minLvl = d.levelMin end
                    if type(d.levelMax) == "number" and (not maxLvl or d.levelMax > maxLvl) then maxLvl = d.levelMax end
                    for _, q in ipairs(d.quests or {}) do
                        if type(q) == "table" and q.id and not q.hideFromMainList then
                            addQuestId(q.id, { dungeon = dKey, q = q })
                        end
                    end
                end
            end
        end

        if indexState == "ready" and type(index) == "table" then
            for areaId, entry in pairs(zone.dungeons or {}) do
                local areaLabel = C_Map.GetAreaInfo(areaId) or (type(entry) == "table" and entry[1])
                if dungeonMatches(searchKey, areaLabel) or (dungeonName and dungeonMatches(dungeonName, areaLabel)) then
                    for _, qid in ipairs(index[areaId] or {}) do
                        addQuestId(qid)
                    end
                end
            end
        end

        -- Also include matching quests currently in the player's log (covers custom quests even before index finishes).
        for _, e in ipairs(readLog()) do
            if e.header and (dungeonMatches(searchKey, e.header) or (dungeonName and dungeonMatches(dungeonName, e.header))) then
                addQuestId(e.id)
            end
        end

        local level = UnitLevel("player") or 1
        local hidden = questieHidden()
        local Q = QDB.Quest
        local out = {}
        local counts = { total = 0, inLog = 0, available = 0, done = 0, upgrades = 0 }
        local needsAll -- the log's quest items still to get, asked once

        for _, qid in ipairs(ids) do
            local meta = fdjMeta[qid]
            local qdata = meta and meta.q
            local fits = C.ownSide(qid)
            if fits and qdata then
                if qdata.faction and qdata.faction ~= "Both" and playerFaction and qdata.faction ~= playerFaction then
                    fits = false
                end
                if type(qdata.classOnly) == "string" and playerClass and qdata.classOnly ~= playerClass then
                    fits = false
                elseif type(qdata.classOnly) == "table" and playerClass then
                    local okClass = false
                    for _, c in pairs(qdata.classOnly) do
                        if c == playerClass then okClass = true end
                    end
                    if not okClass then fits = false end
                end
            end
            if fits and not (hidden and hidden[qid]) then
                local isDone = done(qid)
                local inLog = onQuest(qid)
                local status, prereqName
                local reqLvl = field(Q, qid, "requiredLevel") or (qdata and qdata.requires) or 0
                local qLvl = field(Q, qid, "questLevel") or reqLvl
                local skip = false
                if isDone then
                    status = "done"
                elseif inLog then
                    status = (C_QuestLog.IsComplete and C_QuestLog.IsComplete(qid)) and "complete" or "in_log"
                elseif canTake(qid, level, hidden) then
                    status = "available"
                else
                    -- Check why it is not takeable yet (prereq vs level vs permanently locked by exclusive quest).
                    local excl = field(Q, qid, "exclusiveTo")
                    if type(excl) == "table" then
                        for _, ex in ipairs(excl) do
                            if done(ex) or onQuest(ex) then skip = true break end
                        end
                    end
                    local untilDone = field(Q, qid, "availableUntilCompleted")
                    if untilDone and done(untilDone) then skip = true end
                    local leadsTo = field(Q, qid, "breadcrumbForQuestId")
                    if leadsTo and leadsTo > 0 and (done(leadsTo) or onQuest(leadsTo)) then skip = true end
                    if not skip then
                        local preSingle = field(Q, qid, "preQuestSingle")
                        local preGroup = field(Q, qid, "preQuestGroup")
                        local missingPre
                        if type(preGroup) == "table" then
                            for _, pq in ipairs(preGroup) do
                                if not done(pq) then missingPre = pq break end
                            end
                        end
                        if not missingPre and type(preSingle) == "table" and #preSingle > 0 then
                            local anyPre = false
                            for _, pq in ipairs(preSingle) do
                                if done(pq) then anyPre = true break end
                            end
                            if not anyPre then missingPre = preSingle[1] end
                        end
                        if missingPre then
                            status = "prereq"
                            prereqName = field(Q, missingPre, "name") or ("#" .. missingPre)
                        elseif reqLvl > level then
                            status = "locked"
                        else
                            skip = true
                        end
                    end
                end

                if not skip then
                    local qname = (inLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(qid))
                        or (meta and journalText(qid, meta, "name"))
                        or field(Q, qid, "name") or ("#" .. qid)
                    local giverName
                    local by = field(Q, qid, "startedBy")
                    if type(by) == "table" and type(by[1]) == "table" and by[1][1] then
                        giverName = field(QDB.Npc, by[1][1], "name")
                    end
                    if not giverName and meta then
                        giverName = journalText(qid, meta, "pickup")
                    end
                    local turnInInside = false
                    if meta and fdj and fdj.TurnInInsideDungeon then
                        turnInInside = fdj.TurnInInsideDungeon(qdata.turnin, meta.dungeon) and true or false
                    end
                    local rawRewards = C.rewards(qid)
                    local rewards, bestUpg, bestUpText = {}, nil, nil
                    for _, r in ipairs(rawRewards) do
                        local u = C.upgrade(r.itemID)
                        local ut = u and C.upgradeText(u, true) or nil
                        if u and (not bestUpg or C.upgradeScore(u) > C.upgradeScore(bestUpg)) then
                            bestUpg, bestUpText = u, ut
                        end
                        rewards[#rewards + 1] = {
                            itemID = r.itemID,
                            name = r.name or itemLabel(r.itemID),
                            tex = r.tex,
                            quality = r.quality,
                            upgrade = u ~= nil,
                            upgradeBig = C.upgradeBig(u),
                            upgradeText = ut,
                        }
                    end

                    counts.total = counts.total + 1
                    if status == "done" then
                        counts.done = counts.done + 1
                    elseif status == "in_log" or status == "complete" then
                        counts.inLog = counts.inLog + 1
                    elseif status == "available" then
                        counts.available = counts.available + 1
                    end
                    if bestUpg and status ~= "done" then
                        counts.upgrades = counts.upgrades + 1
                    end

                    -- An open quest's items still to get, each with the boss (or mob) it drops from.
                    local needItems
                    if status == "in_log" then
                        needsAll = needsAll or questItemNeeds()
                        for _, n in ipairs(needsAll) do
                            if n.questID == qid then
                                local from = n.sources[1]
                                needItems = needItems or {}
                                needItems[#needItems + 1] = { itemID = n.itemID, name = n.name, ful = n.ful,
                                    req = n.req, from = from and from.name or (n.objects[1] and n.objects[1].name),
                                    boss = from and from.boss or false }
                            end
                        end
                    end
                    out[#out + 1] = {
                        id = qid,
                        name = qname,
                        needItems = needItems,
                        level = qLvl,
                        minLevel = reqLvl,
                        status = status,
                        prereqName = prereqName,
                        giverName = giverName,
                        turnInInside = turnInInside,
                        startsInDungeon = qdata and qdata.startsInDungeon == true or false,
                        startItemID = qdata and type(qdata.startItem) == "table" and qdata.startItem[1] or nil,
                        startItemName = qdata and type(qdata.startItem) == "table" and qdata.startItem[2] or nil,
                        upgradeText = bestUpText,
                        upgradeBig = bestUpg and C.upgradeBig(bestUpg) or false,
                        rewards = rewards,
                    }
                end
            end
        end

        table.sort(out, function(a, b)
            local oa, ob = STATUS_ORDER[a.status] or 9, STATUS_ORDER[b.status] or 9
            if oa ~= ob then return oa < ob end
            if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) < (b.level or 0) end
            return (a.name or "") < (b.name or "")
        end)

        return { minLevel = minLvl, maxLevel = maxLvl, quests = out, counts = counts }
    end

    local function pointToQuest(questID)
        if dbError or type(questID) ~= "number" then return false end
        if onQuest(questID) then
            local complete = C_QuestLog.IsComplete and C_QuestLog.IsComplete(questID)
            local title = (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID))
                or field(QDB.Quest, questID, "name") or ("#" .. questID)
            local entry = journalQuest(questID)
            if complete or not (entry and journalWaypoint(entry.q.objectiveMap, title)) then
                goThere(questID, complete and "turnin" or "objective", title)
            end
            return true
        end
        local title = field(QDB.Quest, questID, "name") or ("#" .. questID)
        if not journalWaypoint(journalStartPoint(questID), title) then
            goThere(questID, "giver", title)
        end
        return true
    end

    -- Whether the quest log moved since the last call: QUEST_LOG_UPDATE also comes when nothing in it changed
    -- (party members' logs, zone changes...), and every notice makes Monra Bag System ask again about each bag item
    -- and Who Won That redraw its Loot Book. Kept per quest: ID, title, header, complete, failed and each objective's
    -- count and text (late quest data comes in with this event too). The same table is written over each time (no
    -- garbage). The tracker itself is redrawn on QUEST_LOG_UPDATE only when this moved.
    local sig, sigLen, sigN, sigMoved = {}, nil, 0, false
    local function sigPut(v)
        sigN = sigN + 1
        if sig[sigN] ~= v then
            sig[sigN] = v
            sigMoved = true
        end
    end
    function C.questLogMoved()
        local Q = C_QuestLog
        sigN, sigMoved = 0, sigLen == nil
        for i = 1, Q.GetNumQuestLogEntries() or 0 do
            local info = Q.GetInfo(i)
            if info and info.isHeader then
                sigPut(info.title or false)
            elseif info and info.questID then
                local q = info.questID
                sigPut(q)
                sigPut(info.title or false)
                sigPut(info.isOnMap and true or false)
                sigPut(Q.IsComplete and Q.IsComplete(q) and true or false)
                sigPut(Q.IsFailed and Q.IsFailed(q) and true or false)
                local objs = Q.GetQuestObjectives and Q.GetQuestObjectives(q) or C.none
                sigPut(#objs)
                for _, o in ipairs(objs) do
                    sigPut(o.numFulfilled or 0)
                    sigPut(o.finished and true or false)
                    sigPut(o.text or false)
                end
            end
        end
        if sigLen ~= sigN then sigMoved = true end
        for k = sigN + 1, sigLen or 0 do sig[k] = nil end
        sigLen = sigN
        return sigMoved
    end

    local questLogListeners = {}
    function C.notifyQuestLogListeners()
        for _, fn in ipairs(questLogListeners) do
            pcall(fn)
        end
    end

    _G.QuestTrackerProAPI = {
        version = 1,
        IsReady = function() return dbError == nil end,
        IsBossNPC = function(npcID)
            if dbError or type(npcID) ~= "number" then return false end
            return C.isNativeBoss(npcID)
        end,
        GetItemQuestInfo = getItemQuestInfo,
        GetDungeonQuests = getDungeonQuests,
        OpenQuestDetails = function(questID)
            if not dbError and type(questID) == "number" then showDetails(questID) end
        end,
        PointToQuest = pointToQuest,
        -- Quest items still to get (all, or the ones one NPC drops) and where they come from.
        GetQuestItemNeeds = function() return questItemNeeds() end,
        GetQuestItemsFromNpc = function(npcID)
            if type(npcID) ~= "number" then return {} end
            return questItemNeeds(npcID)
        end,
        -- A waypoint to where a quest item drops (that NPC, else the nearest source).
        PointToQuestItem = function(itemID, npcID)
            if dbError or type(itemID) ~= "number" then return false end
            C.goItemSource(itemID, type(npcID) == "number" and npcID or nil)
            return true
        end,
        GetTheme = function()
            if ns.Theme and ns.Theme.Resolve then
                local t = ns.Theme.Resolve()
                return { id = t.id, accent = t.accent, bg = t.bg, font = t.font }
            end
            return nil
        end,
        OnThemeChanged = function(fn)
            if ns.Theme and ns.Theme.OnChange and type(fn) == "function" then
                ns.Theme.OnChange(fn)
            end
        end,
        OnQuestLogChanged = function(fn)
            if type(fn) == "function" then
                questLogListeners[#questLogListeners + 1] = fn
            end
        end,
        -- The quest item clean-up window (/qtp clean), and whether it would offer an item as safe to delete.
        OpenCleanup = function() C.openCleanup() end,
        IsObsoleteQuestItem = function(itemID)
            if dbError or type(itemID) ~= "number" then return false end
            local ok, obsolete = pcall(C.isObsoleteQuestItem, itemID)
            return ok and obsolete == true
        end,
        IsToastShown = function() return C.isToastShown and C.isToastShown() or false end,
        RepositionToasts = function() if C.repositionToasts then C.repositionToasts() end end,
        -- Conflict handling (protocol 1 of the shared contract): what is done by one addon only right now.
        conflictProtocol = 1,
        GetHandledConflicts = function()
            local ok, list = pcall(ns.Conflicts.PublicHandled)
            return ok and type(list) == "table" and list or {}
        end,
    }
end
C.setupWWTBridge()

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(self, event, arg1)
    if C.perfOn then return C.perfRun(event, C.onTrackerEvent, self, event, arg1) end
    return C.onTrackerEvent(self, event, arg1)
end)
function C.onTrackerEvent(self, event, arg1)
    if event == "PLAYER_LOGIN" then
        if dbError then
            ns.say(L.QT_NO_DB:format(dbError))
            return
        end
        local raceID = select(3, UnitRace("player"))
        raceFlag = QDB.Enum and QDB.Enum.raceMaskById and QDB.Enum.raceMaskById[raceID]
        -- Without the database's table an empty flag would let every quest through (the other faction's too): the
        -- race mask is one bit per race ID.
        if not raceFlag and type(raceID) == "number" and raceID > 0 then raceFlag = 2 ^ (raceID - 1) end
        local classID = select(3, UnitClass("player"))
        classFlag = classID and 2 ^ (classID - 1)
        playerFaction = UnitFactionGroup("player")
        playerClass = select(2, UnitClass("player"))
        applyFonts()
        if ns.Theme and ns.Theme.OnChange then
            ns.Theme.OnChange(C.refreshTheme)
        end
        C.setupMapAreas()
        C.setupAutoShare()
        createFrame()
        makeBig()
        makeAlert()
        makeToasts()
        C.setupMerchant()
        C.hookWWT()
        C_Timer.After(0, function()
            C.hookWWT()
            C.warmThenRefresh()
        end)
        progressQuiet = GetTime() + 5
        for _, name in ipairs({ "PLAYER_ENTERING_WORLD", "LOADING_SCREEN_DISABLED", "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED",
            "ZONE_CHANGED_INDOORS", "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN",
            "QUEST_WATCH_UPDATE", "QUEST_WATCH_LIST_CHANGED", "QUEST_TIMERS_UPDATE", "PLAYER_LEVEL_UP", "BAG_UPDATE_DELAYED", "PLAYER_REGEN_ENABLED",
            "PLAYER_TARGET_CHANGED", "BAG_UPDATE_COOLDOWN", "UPDATE_MOUSEOVER_UNIT", "NAME_PLATE_UNIT_ADDED",
            "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "PLAYERBANKSLOTS_CHANGED", "BANK_TABS_CHANGED", "QUEST_PROGRESS",
            "GET_ITEM_INFO_RECEIVED", "PLAYER_EQUIPMENT_CHANGED", "SKILL_LINES_CHANGED", "SPELLS_CHANGED",
            "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED", "PLAYER_CONTROL_GAINED", "GROUP_ROSTER_UPDATE",
            "UNIT_QUEST_LOG_CHANGED" }) do
            pcall(self.RegisterEvent, self, name)
        end
        C_Timer.NewTicker(0.25, checkNow)
        -- Walked 30+ yards since the last sort: sort again by distance.
        C_Timer.NewTicker(3, function()
            if C.onTaxi() then return end
            -- Landed (in case PLAYER_CONTROL_GAINED did not come): the refresh put off during the flight.
            if C.renderAfterTaxi then
                C.renderAfterTaxi = nil
                queueRender()
                return
            end
            local s = settings()
            if not s.enabled or s.collapsed then return end
            local p, last = playerPos(), C.sortPos
            if not (p and p.cont) then return end
            if not (last and last.cont == p.cont) or (p.wx - last.wx) ^ 2 + (p.wy - last.wy) ^ 2 > 900 then
                queueRender()
            end
        end)
        return
    end
    if event == "PLAYER_REGEN_ENABLED" then
        if syncPending then
            if big then placeBig() end
            syncItems()
        end
        if C.flushBlizzardMute then C.flushBlizzardMute() end
        return
    end
    if event == "PLAYER_CONTROL_GAINED" then
        -- Off the flight path: the tracker refresh put off during the flight.
        if C.renderAfterTaxi then
            C_Timer.After(0.5, function()
                if C.onTaxi() or not C.renderAfterTaxi then return end
                C.renderAfterTaxi = nil
                queueRender()
            end)
        end
        return
    end
    if event == "PLAYER_TARGET_CHANGED" then
        checkNow()
        nearReminder("target")
        return
    end
    if event == "UPDATE_MOUSEOVER_UNIT" then
        nearReminder("mouseover")
        return
    end
    if event == "NAME_PLATE_UNIT_ADDED" then
        nearReminder(arg1)
        return
    end
    if event == "BANKFRAME_OPENED" then
        bankOpen = true
        -- The bank's slots fill in right after the event.
        C_Timer.After(0.3, function()
            if not bankOpen then return end
            scanBank()
            bankReminder()
            queueRender()
        end)
        return
    end
    if event == "BANKFRAME_CLOSED" then
        if bankOpen then scanBank() end
        bankOpen = false
        C.liveBank, C.mbsBankCache = nil, nil -- Monra Bag System's snapshot of this visit is read when next needed
        queueRender()
        return
    end
    -- The party badges on dungeon quests: who is in the party and who has which quest.
    if event == "GROUP_ROSTER_UPDATE" or event == "UNIT_QUEST_LOG_CHANGED" then
        if event == "GROUP_ROSTER_UPDATE" or (type(arg1) == "string" and arg1:find("^party")) then
            queueRender()
        end
        return
    end
    if event == "PLAYERBANKSLOTS_CHANGED" or event == "BANK_TABS_CHANGED" then
        if bankOpen then
            scanBank()
            queueRender()
        end
        return
    end
    if event == "GET_ITEM_INFO_RECEIVED" then
        if C.invalidateWishlist then C.invalidateWishlist() end
        if C.auctionArrived(arg1) then queueRender() end
        if C.itemArrived(arg1) then
            C.forgetChains()
            queueRender()
            showDetails(nil)
        end
        return
    end
    if event == "PLAYER_EQUIPMENT_CHANGED" then
        C.forgetUpgrades()
        queueRender()
        showDetails(nil)
        return
    end
    if event == "SKILL_LINES_CHANGED" or event == "SPELLS_CHANGED" then
        if C.checkSkillChange() then
            C.forgetUpgrades()
            queueRender()
            showDetails(nil)
        end
        return
    end
    if event == "QUEST_PROGRESS" then
        turnInReminder()
        return
    end
    if event == "BAG_UPDATE_DELAYED" then
        C.forgetObsoleteState()
        -- Bank bags count as bags: taking an item out or putting one in changes the kept contents.
        if bankOpen then scanBank() end
        if cleanFrame and cleanFrame:IsShown() then refreshCleanup() end
        -- Nothing in the bags came, went or changed its count (a lock, a cooldown...): nothing to redraw.
        if not C.bagsMoved() and not bankOpen then return end
    end
    if event == "BAG_UPDATE_COOLDOWN" then
        for _, b in ipairs(itemButtons) do
            if b:IsShown() then updateCooldown(b) end
        end
        if big and big:IsShown() then updateCooldown(big) end
        -- The Hearthstone came off cooldown (or went on): the "Hearth to" line may come or go.
        if ns.Hearth and settings().hearthHint ~= false then
            local r = ns.Hearth.Ready()
            if r ~= C.hearthReady then
                C.hearthReady = r
                queueRender()
            end
        end
        return
    end
    if event == "ADDON_LOADED" then
        -- Blizzard's tracker can load after us: mute it as soon as it exists.
        if arg1 == "Blizzard_ObjectiveTracker" and frame then queueRender() end
        return
    end
    if event == "PLAYER_ENTERING_WORLD" or event == "LOADING_SCREEN_DISABLED"
        or event == "ZONE_CHANGED_NEW_AREA" or event == "ZONE_CHANGED" or event == "ZONE_CHANGED_INDOORS" then
        if not dbError then
            local wasArea, wasZone, wasInst, wasResting = here.area, here.zoneText, here.inInstance, C.wasResting
            readHere()
            C.wasResting = IsResting and IsResting() and true or false
            checkNow()
            C.bagsFullReminder()
            -- A new sub-zone (walking through a zone fires these often): the tracker shows the zone, so it is drawn
            -- again only when the zone, the instance or resting (an inn, a city) changed. (Inside a dungeon always: the
            -- Dungeon Journal tells the wing by where you stand.)
            if (event == "ZONE_CHANGED" or event == "ZONE_CHANGED_INDOORS") and wasZone ~= nil
                and not here.inInstance and here.area == wasArea and here.zoneText == wasZone and here.inInstance == wasInst
                and C.wasResting == wasResting then
                return
            end
        end
    end
    if event == "PLAYER_ENTERING_WORLD" or event == "LOADING_SCREEN_DISABLED"
        or event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        if event == "PLAYER_ENTERING_WORLD" then
            progressQuiet = GetTime() + 3
            C.checkSkillChange()
            C.forgetUpgrades()
            if C.forgetPlan then C.forgetPlan() end
        end
        -- Re-apply our own position and rendered height after loading screens or scale changes settle.
        C_Timer.After(0, function()
            if frame and not frame.moving and not frame.sizing then
                placeFrame()
                queueRender(true)
                -- Older versions could save a middle anchor (e.g. RIGHT): folding then pulled the bar down to the
                -- middle. Pinned by its top edge from now on, where it stands now.
                local pos = settings().pos
                if pos and pos[1] ~= "TOPLEFT" and pos[1] ~= "TOPRIGHT" and C.savePos then
                    local cx, uiW = frame:GetCenter(), UIParent:GetWidth() or 0
                    C.savePos(cx and uiW > 0 and cx > uiW / 2)
                end
            end
        end)
        if event ~= "PLAYER_ENTERING_WORLD" then
            queueRender()
            return
        end
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        if C.forgetPlan then C.forgetPlan() end
    end
    if event == "QUEST_LOG_UPDATE" or event == "QUEST_WATCH_UPDATE" or event == "QUEST_ACCEPTED"
        or event == "PLAYER_ENTERING_WORLD" then
        queueProgress()
    end
    if event == "QUEST_TURNED_IN" and arg1 then turnedIn[arg1] = true end
    if event == "QUEST_ACCEPTED" or event == "QUEST_REMOVED" or event == "QUEST_TURNED_IN"
        or event == "PLAYER_LEVEL_UP" then
        C.spotDirty = true
        C.forgetChains()
        C.forgetObsoleteState()
        if C.forgetPlan then C.forgetPlan() end
        if event == "PLAYER_LEVEL_UP" then C.forgetUpgrades(arg1) end
        if C.notifyQuestLogListeners then C.notifyQuestLogListeners() end
    elseif event == "QUEST_LOG_UPDATE" then
        -- The event also comes when nothing in the log changed (party members' logs, loot, zone changes...): then
        -- no cache is dropped and the tracker is not redrawn.
        if not C.questLogMoved() then return end
        C.spotDirty = true
        C.forgetObsoleteState()
        if C.forgetPlan then C.forgetPlan() end
        C.notifyQuestLogListeners()
        if C.refreshCleanupIfOpen then C.refreshCleanupIfOpen() end
    end
    queueRender()
    refreshPage()
end

-- Key binding (Bindings.xml): clicks the big quest item button.
BINDING_HEADER_QUESTTRACKERPRO = L.TITLE
_G["BINDING_NAME_CLICK QuestTrackerProItemNow:LeftButton"] = L.QT_BIND_USE

local function toggleTracker()
    local s = settings()
    s.enabled = not s.enabled
    ns.say(L.QT_TITLE .. " - " .. (s.enabled and L.MSG_ON or L.MSG_OFF))
    queueRender(true)
    refreshPage()
end
ns.ToggleTracker = toggleTracker

SLASH_QUESTTRACKERPRO1 = "/qtp"
SLASH_QUESTTRACKERPRO2 = "/questtrackerpro"
SLASH_QUESTTRACKERPRO3 = "/bqt"
SlashCmdList.QUESTTRACKERPRO = function(msg)
    local word = (msg or ""):lower():match("^%s*(%S*)") or ""
    if word == "clean" then
        if not dbError then openCleanup() end
    elseif word == "toggle" then
        toggleTracker()
    elseif word == "shared" or word == "conflicts" then
        -- "/qtp conflicts list": the list in chat; else the shared "who does what" window.
        if (msg or ""):lower():match("^%s*%S+%s+list") then ns.Conflicts.PrintList() else ns.Conflicts.Open() end
    elseif word == "setup" or word == "welcome" then
        if ns.ShowSetup then ns.ShowSetup() end
    elseif word == "test" or word == "demo" then
        if not dbError then C.toggleDemo() end
    elseif word == "loot" then
        if not dbError and C.previewLootReminder then C.previewLootReminder(true, 10) end
    elseif word == "errors" or word == "error" or word == "err" then
        if ns.ShowErrors then ns.ShowErrors() end
    elseif word == "why" then
        C.explainHere()
    elseif word == "perf" then
        C.perfToggle()
    elseif word == "xp" then
        if ns.Pace then ns.Pace.Print() end
    elseif word == "way" then
        if ns.Arrow then ns.Arrow.Slash((msg or ""):match("^%s*%S+%s*(.*)$")) end
    elseif word == "shiplog" then
        if ns.Ships then ns.Ships.Toggle() end
    elseif word == "where" or word == "next" then
        if not dbError and ns.Next then
            ns.Next.Print(playerPos(), UnitLevel("player") or 1)
            queueRender(true)
        end
    else
        if ns.OpenWindow then ns.OpenWindow() end
    end
end

-- /mqt why: for each quest in the log, why the tracker lists it here or leaves it out.
function C.explainHere()
    if dbError then
        print("|cff66ccffQTP|r " .. dbError)
        return
    end
    readHere()
    local function setText(set)
        local t = {}
        for a in pairs(set or {}) do t[#t + 1] = tostring(a) end
        table.sort(t)
        return #t > 0 and table.concat(t, ",") or "-"
    end
    local watches = (C_QuestLog.GetNumQuestWatches and C_QuestLog.GetNumQuestWatches()) or (GetNumQuestWatches and GetNumQuestWatches()) or 0
    local super = C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID and C_SuperTrack.GetSuperTrackedQuestID() or 0
    local log = readLog()
    local _, numQuests = C_QuestLog.GetNumQuestLogEntries()
    print(("|cff66ccffQTP why|r here: area=%s instance=%s (%s) zone=%s watches=%d super=%s log=%d/%s collapsed=%s"):format(
        tostring(here.area), tostring(here.inInstance), tostring(here.instanceName), tostring(here.zoneText), watches,
        tostring(super), #log, tostring(numQuests), tostring(settings().collapsed)))
    for _, e in ipairs(log) do
        e.complete = C_QuestLog.IsComplete(e.id) and true or false
        local raw = field(QDB.Quest, e.id, "zoneOrSort")
        print(("%s |cffffd100%d %s|r trk=%s hdr=%s sort=%s->%s obj=%s fin=%s"):format(
            logQuestHere(e) and "|cff40ff40SHOW|r" or "|cffff5050hide|r", e.id, tostring(e.info.title),
            tostring(isTracked(e)), tostring(e.header), tostring(raw), tostring(questZone(e.id)), setText(objectiveAreas(e.id)),
            setText(finisherAreas(e.id))))
    end
end

SLASH_MONRAQUESTTRACKER1 = "/mqt"
SlashCmdList.MONRAQUESTTRACKER = function(msg)
    if (msg or ""):lower():match("^%s*why") then
        C.explainHere()
        return
    end
    -- /mqt clean: the quest item clean-up.
    if (msg or ""):lower():match("^%s*clean") then
        if not dbError then openCleanup() end
        return
    end
    -- /mqt test: sample notifications only (/qtp test: the tracker showcase too).
    if (msg or ""):lower():match("^%s*test") then
        if not dbError and C.testNotifications then C.testNotifications() end
        return
    end
    if (msg or ""):lower():match("^%s*loot") then
        if not dbError and C.previewLootReminder then C.previewLootReminder(true, 10) end
        return
    end
    toggleTracker()
end
