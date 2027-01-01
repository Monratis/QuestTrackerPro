-- Quest Tracker Pro: a small movable tracker that lists the quests belonging to where the player
-- is: the open world zone, or the dungeon itself while inside one. Two sections: quests in the log that belong here
-- (with their objectives), and quests of this area the player could still pick up.
--
-- All quest data (zones, objectives, spawns, quest givers, requirements) comes from QuestieDB, a hard dependency.
-- What counts as "here" combines the two addons this mirrors:
--   * EllesmereUI's tracker: the quest log header names the current zone or instance;
--   * Questie: the quest's zone (zoneOrSort), and the areas its objectives spawn in, or its turn-in NPC when the
--     quest is complete. The player's area is read by instance ID first, then the map.
local _, ns = ...
local L = ns.L

local CONTRACT = 5          -- the contract asked of a QuestieDB from before 1.1.12 (newer ones: see Core.lua)
-- C.WIDTH, C.MAX_HEIGHT: 300, 460 by default; resized values are saved in settings().width / maxHeight
local MIN_BODY_H = 160 -- the list area never gets smaller than this (a few quests stay readable)
-- C.HEADER_H, C.PAD, C.LINE_GAP, C.OBJ_INDENT: 22, 4, 1, 12 until the theme's layout sets them (applyFonts)
local ITEM_SIZE, BIG_SIZE = 20, 44
local TOO_HARD = 4          -- quest levels above the player: too hard to do yet (take it, do it later)

local QDB = ns.LibQuestieDB
local dbError
if type(QDB) ~= "table" or type(QDB.Quest) ~= "table" then
    dbError = ns.LibQuestieDBError or "QuestieDB is not loaded."
elseif not _G.GetLibQuestieDB and type(QDB.RequireContract) == "function" then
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
local C = { WIDTH = 300, MAX_HEIGHT = 460, HEADER_H = 22, PAD = 4, LINE_GAP = 1, OBJ_INDENT = 12,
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
-- The notifications' fonts.
C.nfont = { title = "QTPToastTitleFont", text = "QTPToastTextFont", count = "QTPToastCountFont",
    alert = "QTPAlertFont" }
C.dfont = { title = "QTPDetailTitleFont", body = "QTPDetailBodyFont", small = "QTPDetailSmallFont" }

function C.chromeH()
    -- (C.footH: the levelling pace strip under the list, 0 while it is not shown)
    return C.HEADER_H + (C.topGap or 2) + (C.botPad or 3) + (C.footH or 0)
end

function C.applySize()
    local s = settings()
    local size = math.max(FONT_MIN, math.min(FONT_MAX, s.fontSize or 13))
    local hi = (C.backdrop and C.backdrop.headerInset) or 1
    C.PAD = (C.backdrop and C.backdrop.pad) or 4
    C.HEAD_PAD = math.max(C.PAD, 4) -- (the title bar's text and buttons never sit on the very edge)
    C.HEADER_H = math.max(C.headerMin or 22, size + 8)
    C.topGap = 2
    C.botPad = math.max(2, hi + 1)
    if type(s.width) == "number" then
        C.WIDTH = math.max(220, math.min(700, math.floor(s.width + 0.5)))
    else
        C.WIDTH = math.floor(196 + size * 8)
    end
    if type(s.maxHeight) == "number" then
        C.MAX_HEIGHT = math.max(MIN_BODY_H, math.min(1000, math.floor(s.maxHeight + 0.5)))
    else
        C.MAX_HEIGHT = 460
    end
end

local function applyFonts()
    if ns.Theme and ns.Theme.ApplyTo then
        ns.Theme.ApplyTo(C)
    end
    local lay = C.lay
    if lay then
        C.HEADER_H, C.PAD, C.LINE_GAP, C.OBJ_INDENT = lay.headerH, lay.pad, lay.lineGap, lay.objIndent
        C.CARD_IN = lay.cardIn
        C.HEAD_PAD = math.max(C.PAD, 4)
    end
    local size = math.max(FONT_MIN, math.min(FONT_MAX, settings().fontSize or 13))
    local fallbackPath, _, fallbackFlags = GameFontHighlight:GetFont()
    local path = (C.font and C.font.path) or fallbackPath
    local flags = (C.font and C.font.flags) or fallbackFlags or ""
    local shadow = C.font == nil or C.font.shadow ~= false
    -- over (a player's own look): that part's own font file and outline.
    local function make(name, base, s, over)
        local f = _G[name] or CreateFont(name)
        f:CopyFontObject(base)
        if path then
            local ok = pcall(f.SetFont, f, over and over.path or path, s, over and over.flags or flags)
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
    local parts = C.fonts or C.none
    make(FONT_TEXT, GameFontHighlightSmall, math.max(9, size + (lay and lay.textDelta or -2)), parts.text)
    make(FONT_TITLE, GameFontHighlight, math.max(9, size + (lay and lay.titleDelta or 0)), parts.title)
    make(FONT_HEAD, GameFontNormal, math.max(9, size + (lay and lay.headDelta or 1)), parts.head)
    -- (section names: only a player's own look uses this one)
    make("QTPSecFont", GameFontNormal, math.max(9, size + (lay and lay.secDelta or 0)), parts.sec)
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

-- The title bar in the player's own shape, in place of its flat band. (The tracker's and the arrow panel's.)
function C.paintHead(head)
    local shape = not C.headerArt and C.headShape
    if not (shape or head.qtpShape) then return end
    head.band:SetShown(not shape)
    if not shape then return ns.Shapes.Frame(head, nil) end
    local lc = C.lineColor or C.accent
    ns.Shapes.Frame(head, { shape = shape.shape, corners = shape.corners, size = shape.size, edgeW = shape.edgeW,
        fill = C.band, grad = C.band2, edge = shape.edgeW > 0 and { lc[1], lc[2], lc[3], 0.8 } or nil, sub = -7 })
end

function C.setBackdrop(f, bgAlpha, brd)
    if not (f and f.SetBackdrop) then return end
    local bd = C.backdrop
    local shape = bd and bd.shape
    if shape or f.qtpShaped then
        f.qtpShaped = shape and true or nil
        -- (a popup's soft top light would stick out of a shaped corner, and its stripe steps in)
        if f.sheen then f.sheen:SetShown(not shape) end
        if f.stripe then
            local i = shape and bd.stripeInset or 1
            f.stripe:ClearAllPoints()
            f.stripe:SetPoint("TOPLEFT", i, -i)
            f.stripe:SetPoint("BOTTOMLEFT", i, i)
        end
        if not shape then
            ns.Shapes.Frame(f, nil)
        else
            f:SetBackdrop(nil)
            ns.Shapes.Frame(f, { shape = shape.shape, corners = shape.corners, size = shape.size,
                edgeW = shape.edgeW, edge = shape.edgeW > 0 and (brd or C.border) or nil, sub = -8,
                fill = { C.bg[1], C.bg[2], C.bg[3], bgAlpha or C.bg[4] } })
            return
        end
    end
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
-- Zones (QuestieDB support data, decoded)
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
        -- (journalQuest is defined in Tracker/Journal.lua: through C)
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

-- C.index, C.indexState: canonical area -> quest IDs; nil / "building" / "ready" / "failed"
-- C.queueRender: defined in Tracker/Render.lua

-- On a flight path: no notifications and no tracker work (zones fly by); one refresh once landed.
function C.onTaxi() return UnitOnTaxi and UnitOnTaxi("player") and true or false end

local buildIndex
do
local INDEX_STEP = 400      -- quests read per frame while the zone index is built
local builder = CreateFrame("Frame")
builder:Hide()

function buildIndex()
    if C.indexState then return end
    C.indexState = "building"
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
        C.index = result
        zone.unlocks = unlocks
        zone.rewardsOf = rewardsOf
    end)
    builder:SetScript("OnUpdate", function(self)
        if clock then sliceStart = clock() end
        local ok, err = coroutine.resume(co)
        if not ok then
            self:Hide()
            C.indexState = "failed"
            geterrorhandler()(err)
        elseif coroutine.status(co) == "dead" then
            self:Hide()
            C.indexState = "ready"
            if C.forgetChains then C.forgetChains() end
            C.queueRender(true)
        end
    end)
    builder:Show()
end
end

-- C.raceFlag, C.classFlag: set on login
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
    if not (hasFlag(field(QDB.Quest, id, "requiredRaces"), C.raceFlag)
        and hasFlag(field(QDB.Quest, id, "requiredClasses"), C.classFlag)) then
        return false
    end
    -- A quest only handed out by NPCs that are friendly to the other faction is not for this side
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

-- Quests nobody can take (removed, event, later phase): Questie's blacklist, or our copy of it
-- (Data/ForeverHiddenQuests.lua) without Questie or before its list is built. Second: true when it is Questie's.
local function questieList()
    local loader = _G.QuestieLoader
    if type(loader) ~= "table" or type(loader.ImportModule) ~= "function" then return nil end
    local ok, corrections = pcall(loader.ImportModule, loader, "QuestieCorrections")
    local hidden = ok and type(corrections) == "table" and corrections.hiddenQuests
    return type(hidden) == "table" and next(hidden) and hidden or nil
end

local function questieHidden()
    local live = questieList()
    if live then return live, true end
    return ns.HiddenQuests, false
end

-- Too hard for the player yet: done once readyAt(questLevel) is reached.
local function tooHard(questLevel, level)
    return type(questLevel) == "number" and questLevel > 0 and questLevel - level >= TOO_HARD
end

local function readyAt(questLevel)
    return questLevel - TOO_HARD + 1
end

-- allowSkill: profession quests too (the caller checks the skill itself). assume: a quest of the log counted as
-- handed in already (what its turn-in opens: Route.lua's follow-up quests). anyPre: the quests before it are not
-- asked about (QuestGear.lua follows the chain itself).
local function canTake(id, level, hidden, allowSkill, assume, anyPre)
    if onQuest(id) or done(id) then return false end
    local done = assume and function(q) return q == assume or done(q) end or done
    if hidden and hidden[id] then return false end
    local Q = QDB.Quest
    if not C.ownSide(id) then return false end
    local minLevel = field(Q, id, "requiredLevel")
    if minLevel and minLevel > level then return false end
    local maxLevel = field(Q, id, "requiredMaxLevel")
    if maxLevel and maxLevel > 0 and level > maxLevel then return false end
    if not allowSkill and field(Q, id, "requiredSkill") then return false end -- profession quests: not worth guessing
    local group = not anyPre and field(Q, id, "preQuestGroup")
    if type(group) == "table" then
        for _, q in ipairs(group) do
            if not done(q) then return false end
        end
    end
    local single = not anyPre and field(Q, id, "preQuestSingle")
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

-- Abandon a quest of the log, after a confirmation in the game's words (it names the quest items that go with it).
-- (In C: the other Tracker/ files call it.)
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
    local text
    if items then
        text = (ABANDON_QUEST_CONFIRM_WITH_ITEMS or "Abandon \"%s\"?\n%s will be destroyed."):format(name, items)
    else
        text = (ABANDON_QUEST_CONFIRM or "Abandon \"%s\"?"):format(name)
    end
    ns.Ask({ text = text, button = L.QT_D_ABANDON, onAccept = function()
        -- (a fight may have started while the box was open: the game drops no quest then)
        if not C.abandonQuestNow(questID) then ns.say(L.QT_ABANDON_FAILED:format(name)) end
    end })
    -- Give the quest log its selection back.
    if prevIdx and prevIdx > 0 and SelectQuestLogEntry then
        SelectQuestLogEntry(prevIdx)
    end
    if prev and prev ~= 0 and Q.SetSelectedQuest then
        Q.SetSelectedQuest(prev)
    end
end

-- Forever: the world map is never opened or turned from addon code. Whatever the game then runs on it is tainted:
-- its quest pins are blocked (SetPassThroughButtons) and so are the gamepad's buttons, both blamed on us. So the
-- player opens it; the chat says which zone, and our marks are on it then.
function C.tellMap(mapID)
    local map = _G.WorldMapFrame
    if not mapID or (map and map.IsShown and map:IsShown() and map.GetMapID and map:GetMapID() == mapID) then return end
    local info = C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
    if info and info.name then ns.say(L.QT_MAP_OPEN:format(info.name)) end
end

-- The quest's zone on the map is where the next thing to do is (the nearest objective still open, or the turn-in),
-- from QuestieDB; the quest's areas are the red circles there (setupMapAreas).
local function showInLog(questID)
    if C_QuestLog.SetSelectedQuest then C_QuestLog.SetSelectedQuest(questID) end
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID and onQuest(questID) then
        pcall(C_SuperTrack.SetSuperTrackedQuestID, questID)
    end
    local p = C.nextStep and C.nextStep(questID)
    local mapID = p and p.map
    if not mapID or mapID == 0 then mapID = GetQuestUiMapID and GetQuestUiMapID(questID) end
    if not mapID or mapID == 0 then mapID = C_Map.GetBestMapForUnit("player") end
    C.mapFocus = questID
    if C.redrawMapAreas then C.redrawMapAreas() end
    C.tellMap(mapID)
end

-- The game's link, else Questie's text format (QuestLinks.lua): Questie users get a link either way.
-- (ChatEdit_InsertLink is only there with the game's old names switched on)
function C.insertLink(link)
    local insert = (ChatFrameUtil and ChatFrameUtil.InsertLink) or ChatEdit_InsertLink
    return insert and insert(link)
end
local function linkQuest(questID, name)
    C.insertLink(ns.QuestChatLink and ns.QuestChatLink(questID, name) or ("[" .. (name or questID) .. "]"))
end

-- Shared with the other Tracker/ files (in .toc order). Only values that never change after loading go here;
-- whatever changes while playing is a field of C.
local S = { C = C }
ns.TrackerShare = S

S.BIG_SIZE, S.FONT_HEAD, S.FONT_MAX, S.FONT_MIN, S.FONT_TEXT, S.FONT_TITLE = BIG_SIZE, FONT_HEAD, FONT_MAX, FONT_MIN, FONT_TEXT, FONT_TITLE
S.ITEM_SIZE, S.MIN_BODY_H, S.QDB, S.addNpc, S.applyFonts, S.areaByName = ITEM_SIZE, MIN_BODY_H, QDB, addNpc, applyFonts, areaByName
S.areaName, S.buildIndex, S.canTake, S.canon, S.dbError, S.done = areaName, buildIndex, canTake, canon, dbError, done
S.field, S.finisherAreas, S.here, S.linkQuest, S.loadZones, S.logQuestHere = field, finisherAreas, here, linkQuest, loadZones, logQuestHere
S.objectiveAreas, S.onQuest, S.questZone, S.questieHidden, S.readHere, S.readyAt = objectiveAreas, onQuest, questZone, questieHidden, readHere, readyAt
S.settings, S.showInLog, S.tooHard, S.turnedIn, S.zone = settings, showInLog, tooHard, turnedIn, zone
