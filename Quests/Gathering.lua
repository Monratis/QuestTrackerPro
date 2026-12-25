-- Quest Tracker Pro: herbs and ore on the minimap and the world map, for the gathering professions this character
-- has (Herbalism: herbs, Mining: veins). Shown are the places where nodes spawn:
--   * the ones the player gathered (any character of the account: QuestTrackerProNodes),
--   * the ones Mastercraft remembered (its own saved nodes, read only, never changed or copied),
--   * GatherMate2's (with GatherMate2_Data: the whole world), through its public methods.
-- A mark is the herb's or ore's icon in a ring coloured by how hard it is for the player's skill (red: not yet,
-- orange, yellow, green, grey). With "Only what I can gather now" the red ones are left out.
--
-- The game's own Find Herbs / Find Minerals tracking is never touched or covered: while it is on, the minimap marks of
-- that profession are only an empty ring, so the game's yellow dot of a node that is there now shows inside it, and
-- those marks take no mouse (the game's own tooltip on its dot works). Alt-click on a mark turns the tracking on.
--
-- Cost: nothing while the player does not gather; one zone's nodes are read when the player enters it (or opens it
-- on the world map), at most ZONES_KEPT zones are kept; the minimap's layer (QuestGivers.lua) picks the ones around.
-- With Mastercraft or GatherMate2 drawing nodes too, the player picks who does (Conflicts.lua, "gather").
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError then return end

local MERGE = 15            -- yards: nodes of one name this close are one spawn point
local ZONES_KEPT = 4        -- zones whose nodes are kept read
local MAX_ZONE = 4000       -- marks of one zone at most
local MEDIA = "Interface\\AddOns\\QuestTrackerPro\\Media\\"
local secret = rawget(_G, "issecretvalue")

-- The gathering professions: skill line, the gather casts (their ranks), the game's tracking spell, GatherMate2's
-- name of the node type, the icon when the herb or ore is not known.
local PROF = {
    Mining = { skill = 186, casts = { 2575, 2576, 3564, 10248 }, find = 2580, gm = "Mining",
        icon = "Interface\\Icons\\Trade_Mining" },
    Herbalism = { skill = 182, casts = { 2366, 2368, 3570, 11993 }, find = 2383, gm = "Herb Gathering",
        icon = "Interface\\Icons\\INV_Misc_Flower_02" },
}
local SHORT = { M = "Mining", H = "Herbalism", Mining = "Mining", Herbalism = "Herbalism" }

-- The skill a node needs and what it gives (the game's own values), by its English name; the item (herb or ore)
-- tells the same on every client language.
local NODES = {
    -- Herbalism
    ["Peacebloom"] = { 1, 2447 }, ["Silverleaf"] = { 1, 765 }, ["Earthroot"] = { 15, 2449 },
    ["Mageroyal"] = { 50, 785 }, ["Briarthorn"] = { 70, 2450 }, ["Stranglekelp"] = { 85, 3820 },
    ["Bruiseweed"] = { 100, 2453 }, ["Wild Steelbloom"] = { 115, 3355 }, ["Grave Moss"] = { 120, 3369 },
    ["Kingsblood"] = { 125, 3356 }, ["Liferoot"] = { 150, 3357 }, ["Fadeleaf"] = { 160, 3818 },
    ["Goldthorn"] = { 170, 3821 }, ["Khadgar's Whisker"] = { 185, 3358 }, ["Wintersbite"] = { 195, 3819 },
    ["Firebloom"] = { 205, 4625 }, ["Purple Lotus"] = { 210, 8831 }, ["Arthas' Tears"] = { 220, 8836 },
    ["Sungrass"] = { 230, 8838 }, ["Blindweed"] = { 235, 8839 }, ["Ghost Mushroom"] = { 245, 8845 },
    ["Gromsblood"] = { 250, 8846 }, ["Golden Sansam"] = { 260, 13464 }, ["Dreamfoil"] = { 270, 13463 },
    ["Mountain Silversage"] = { 280, 13465 }, ["Plaguebloom"] = { 285, 13466 }, ["Icecap"] = { 290, 13467 },
    ["Black Lotus"] = { 300, 13468 },
    -- Mining
    ["Copper Vein"] = { 1, 2770 }, ["Tin Vein"] = { 65, 2771 }, ["Incendicite Mineral Vein"] = { 65, 3340 },
    ["Silver Vein"] = { 75, 2775 }, ["Ooze Covered Silver Vein"] = { 75, 2775 },
    ["Lesser Bloodstone Deposit"] = { 75, 4278 }, ["Iron Deposit"] = { 125, 2772 },
    ["Indurium Mineral Vein"] = { 150, 5833 }, ["Gold Vein"] = { 155, 2776 },
    ["Ooze Covered Gold Vein"] = { 155, 2776 }, ["Mithril Deposit"] = { 175, 3858 },
    ["Ooze Covered Mithril Deposit"] = { 175, 3858 }, ["Truesilver Deposit"] = { 230, 7911 },
    ["Ooze Covered Truesilver Deposit"] = { 230, 7911 }, ["Dark Iron Deposit"] = { 230, 11370 },
    ["Small Thorium Vein"] = { 245, 10620 }, ["Ooze Covered Thorium Vein"] = { 245, 10620 },
    ["Rich Thorium Vein"] = { 275, 10620 }, ["Ooze Covered Rich Thorium Vein"] = { 275, 10620 },
    ["Hakkari Thorium Vein"] = { 275, 10620 }, ["Small Obsidian Chunk"] = { 305, 22202 },
    ["Large Obsidian Chunk"] = { 310, 22202 },
}
-- item -> the lowest skill of a node giving it
local BY_ITEM = {}
for _, v in pairs(NODES) do
    if not BY_ITEM[v[2]] or BY_ITEM[v[2]] > v[1] then BY_ITEM[v[2]] = v[1] end
end

local function settings() return QT.settings() end

local function yields()
    return ns.Conflicts and ns.Conflicts.Yields and ns.Conflicts.Yields("gather") or false
end

local function wanted() return settings().gatherNodes ~= false end
local function on() return wanted() and settings().gatherWorldMap ~= false and not yields() end
local function miniOn() return wanted() and settings().gatherMinimap ~= false and not yields() end

local function usable(v)
    return v ~= nil and not (secret and secret(v))
end

---------------------------------------------------------------------------
-- The player's professions and the game's tracking
---------------------------------------------------------------------------

local skills -- [prof] = rank (0: not learned); nil: read again

local function spellName(id)
    local ok, name
    if C_Spell and C_Spell.GetSpellName then
        ok, name = pcall(C_Spell.GetSpellName, id)
    elseif GetSpellInfo then
        ok, name = pcall(GetSpellInfo, id)
    end
    return ok and usable(name) and name ~= "" and name or nil
end

local profNames = {} -- [prof] = the profession's name in the client's language

local function readSkills()
    skills = { Mining = 0, Herbalism = 0 }
    local byName = {}
    for prof, d in pairs(PROF) do
        local got = false
        if C_SkillInfo and C_SkillInfo.GetSkillLineInfoByID then
            local ok, info = pcall(C_SkillInfo.GetSkillLineInfoByID, d.skill)
            if ok and type(info) == "table" and usable(info.rank) and type(info.rank) == "number" then
                skills[prof] = info.rank
                if usable(info.name) and type(info.name) == "string" and info.name ~= "" then
                    profNames[prof] = info.name
                end
                got = true
            end
        end
        if not got then
            byName[prof] = prof
            local n = spellName(d.casts[1])
            if n then byName[n] = prof end
        end
    end
    -- (an older client: the skill list by name)
    if next(byName) and GetNumSkillLines and GetSkillLineInfo then
        local okN, n = pcall(GetNumSkillLines)
        for i = 1, (okN and type(n) == "number" and n or 0) do
            local ok, name, header, _, rank = pcall(GetSkillLineInfo, i)
            if ok and not header and usable(name) and byName[name] and type(rank) == "number" then
                skills[byName[name]] = rank
            end
        end
    end
end

local function skillOf(prof)
    if not skills then readSkills() end
    return skills[prof] or 0
end

-- The game's tracking: [prof] = { index, active }, read again when it changes.
local tracking

local function readTracking()
    tracking = {}
    local M = C_Minimap
    if not (M and M.GetNumTrackingTypes and M.GetTrackingInfo) then return end
    local okN, n = pcall(M.GetNumTrackingTypes)
    for i = 1, (okN and type(n) == "number" and n or 0) do
        local ok, info = pcall(M.GetTrackingInfo, i)
        if ok and type(info) == "table" and usable(info.spellID) then
            for prof, d in pairs(PROF) do
                if info.spellID == d.find then tracking[prof] = { index = i, active = info.active and true or false } end
            end
        end
    end
end

local function trackingOn(prof)
    if not tracking then readTracking() end
    local t = tracking[prof]
    return t and t.active or false
end

-- Alt-click: the game's own tracking for this profession (as its tracking menu does).
local function turnTrackingOn(prof)
    if not tracking then readTracking() end
    local t = tracking[prof]
    if t and not t.active and C_Minimap and C_Minimap.SetTracking and not InCombatLockdown() then
        pcall(C_Minimap.SetTracking, t.index, true)
    end
end

---------------------------------------------------------------------------
-- Zones and positions
---------------------------------------------------------------------------

-- Sub-zones and caves belong to their zone: all nodes of a zone live on the zone's map.
local zoneOf = {}
local function zoneMap(mapID)
    if not mapID then return nil end
    local z = zoneOf[mapID]
    if z ~= nil then return z or nil end
    local id, info = mapID, C_Map.GetMapInfo(mapID)
    while info and info.mapType and info.mapType > 3 and info.parentMapID and info.parentMapID > 0 do
        id = info.parentMapID
        info = C_Map.GetMapInfo(id)
    end
    z = info and info.mapType == 3 and id or false
    zoneOf[mapID] = z
    return z or nil
end

-- A zone's size in yards (nil inside instances).
local sizeOf = {}
local function zoneSize(mapID)
    local s = sizeOf[mapID]
    if s == nil then
        local _, ax, ay = QT.toWorld(mapID, 0, 0)
        local _, bx, by = QT.toWorld(mapID, 100, 100)
        s = ax and bx and { math.abs(ay - by), math.abs(ax - bx) } or false
        sizeOf[mapID] = s
    end
    return s or nil
end

---------------------------------------------------------------------------
-- The nodes this account gathered
---------------------------------------------------------------------------

local function saved()
    local db = rawget(_G, "QuestTrackerProNodes")
    if type(db) ~= "table" then
        db = {}
        QuestTrackerProNodes = db
    end
    db.zones = type(db.zones) == "table" and db.zones or {}
    return db
end

local zones = {}        -- [zone mapID] = its marks (all sources, all professions)
local zoneOrder = {}    -- the read zones, oldest first
local view = {}         -- [zone mapID] = the marks to show (byMap of the layer)
local generation = 0
local refreshSoon       -- (below)

-- The skill colours, as the game's: red (not yet), orange, yellow, green, grey.
local function difficulty(req, skill)
    if not req then return 1, 1, 1 end
    if skill < req then return 1, 0.15, 0.15 end
    if skill < req + 25 then return 1, 0.5, 0.25 end
    if skill < req + 50 then return 1, 1, 0 end
    if skill < req + 100 then return 0.25, 0.75, 0.25 end
    return 0.55, 0.55, 0.55
end

-- One mark: { map, x, y (percent), prof, entries = { { name, prof, item, req, src, count } } }
local function newPin(mapID, x, y, prof, name, item, src, count)
    local known = name and NODES[name]
    item = item or (known and known[2])
    local req = (known and known[1]) or (item and BY_ITEM[item])
    return { map = mapID, x = x * 100, y = y * 100, prof = prof, kind = prof,
        entries = { { name = name, prof = prof, item = item, req = req, src = src, count = count } } }
end

-- Is a node of this kind already marked this close (yards)? grid: "kind:cx:cy" -> pins. The kind is the
-- profession and the herb or ore it gives (the same on every client language), else its name.
local function near(grid, size, name, x, y)
    local cx, cy = math.floor(x * size[1] / MERGE), math.floor(y * size[2] / MERGE)
    for i = cx - 1, cx + 1 do
        for j = cy - 1, cy + 1 do
            for _, p in ipairs(grid[name .. ":" .. i .. ":" .. j] or {}) do
                local dx, dy = (p.x / 100 - x) * size[1], (p.y / 100 - y) * size[2]
                if dx * dx + dy * dy <= MERGE * MERGE then return p end
            end
        end
    end
    return nil, name .. ":" .. cx .. ":" .. cy
end

local function add(list, grid, size, mapID, x, y, prof, name, item, src, count)
    if #list >= MAX_ZONE or type(x) ~= "number" or type(y) ~= "number" or not prof then return end
    if x < 0 or x > 1 or y < 0 or y > 1 then return end
    name = type(name) == "string" and name or "?"
    local known = NODES[name]
    item = item or (known and known[2])
    local key
    if size then
        local have
        have, key = near(grid, size, prof .. ":" .. (item or name), x, y)
        if have then
            local e = have.entries[1]
            e.item = e.item or item
            return
        end
    end
    local p = newPin(mapID, x, y, prof, name, item, src, count)
    list[#list + 1] = p
    if key then
        grid[key] = grid[key] or {}
        table.insert(grid[key], p)
    end
end

-- GatherMate2, when loaded: its addon object (public methods only).
local function gatherMate()
    if settings().gatherGatherMate == false or not LibStub then return nil end
    local ok, ace = pcall(LibStub, "AceAddon-3.0", true)
    if not ok or type(ace) ~= "table" or not ace.GetAddon then return nil end
    local ok2, gm = pcall(ace.GetAddon, ace, "GatherMate2", true)
    if ok2 and type(gm) == "table" and gm.GetNodesForZone and gm.DecodeLoc and gm.GetNameForNode then return gm end
end

-- GatherMate2_Data (the world's nodes for Forever): GatherMate2 takes them in only when the player imports them in
-- its options. Until then they are read straight from the data addon (loaded once, on demand, out of combat; its
-- tables are only read, never changed or kept).
local GM_DATA = { Mining = "GatherMateData2MineDB", Herbalism = "GatherMateData2HerbDB" }
local gmDataTried = false
local function loadGatherMateData(gm)
    if gmDataTried or InCombatLockdown() then return end
    gmDataTried = true
    local ok, imported = pcall(function() return gm.db.profile.importers["GatherMate2_Data"].lastImport end)
    if ok and type(imported) == "number" and imported > 0 then return end -- (in GatherMate2's own nodes already)
    local A = C_AddOns
    local load = (A and A.LoadAddOn) or rawget(_G, "LoadAddOn")
    local isLoaded = (A and A.IsAddOnLoaded) or rawget(_G, "IsAddOnLoaded")
    if load and isLoaded and not isLoaded("GatherMate2_Data") then pcall(load, "GatherMate2_Data") end
end

local function decode(coord)
    return math.floor(coord / 1000000) / 10000, math.floor(coord % 1000000 / 100) / 10000
end

-- A zone's marks from every source: ours first (a node of another source this close is the same one).
local function readZone(mapID)
    local list, grid, size = {}, {}, zoneSize(mapID)
    for _, n in ipairs(saved().zones[mapID] or {}) do
        if type(n) == "table" then add(list, grid, size, mapID, n.x, n.y, SHORT[n.p], n.n, n.i, "qtp", n.c) end
    end
    if settings().gatherMastercraft ~= false then
        local ok, mc = pcall(function() return _G.MastercraftDB.nodes[mapID] end)
        for _, n in ipairs(ok and type(mc) == "table" and mc or {}) do
            if type(n) == "table" then add(list, grid, size, mapID, n.x, n.y, SHORT[n.p], n.n, n.i, "mc") end
        end
    end
    local gm = gatherMate()
    if gm then
        loadGatherMateData(gm)
        for prof, d in pairs(PROF) do
            -- (all of its nodes: GatherMate2's own display filter is not ours)
            pcall(function()
                local f, s, v = gm:GetNodesForZone(mapID, d.gm, true)
                if type(f) ~= "function" then return end
                for coord, nodeID in f, s, v do
                    local x, y = gm:DecodeLoc(coord)
                    add(list, grid, size, mapID, x, y, prof, gm:GetNameForNode(d.gm, nodeID), nil, "gm")
                end
            end)
            local data = rawget(_G, GM_DATA[prof])
            local zone = type(data) == "table" and data[mapID]
            if type(zone) == "table" then
                pcall(function()
                    for coord, nodeID in pairs(zone) do
                        if type(coord) == "number" then
                            local x, y = decode(coord)
                            add(list, grid, size, mapID, x, y, prof, gm:GetNameForNode(d.gm, nodeID), nil, "gm")
                        end
                    end
                end)
            end
        end
    end
    return list
end

-- The marks of a zone this character can use (its professions; with "only what I can gather", its skill).
local function filter(list)
    local out, only = {}, settings().gatherOnlyCan == true
    for _, p in ipairs(list) do
        local skill = skillOf(p.prof)
        local req = p.entries[1].req
        if skill > 0 and not (only and req and skill < req) then out[#out + 1] = p end
    end
    return out
end

local function rebuildViews()
    wipe(view)
    if wanted() then
        for mapID, list in pairs(zones) do view[mapID] = filter(list) end
    end
    generation = generation + 1
end

-- A zone read (kept among the last few). Returns true when it was not read yet.
local function ensureZone(mapID)
    mapID = zoneMap(mapID)
    if not mapID then return false end
    if zones[mapID] then
        if zoneOrder[#zoneOrder] ~= mapID then
            for i = #zoneOrder, 1, -1 do
                if zoneOrder[i] == mapID then table.remove(zoneOrder, i) end
            end
            zoneOrder[#zoneOrder + 1] = mapID
        end
        return false
    end
    zones[mapID] = readZone(mapID)
    zoneOrder[#zoneOrder + 1] = mapID
    while #zoneOrder > ZONES_KEPT do
        local old = table.remove(zoneOrder, 1)
        zones[old], view[old] = nil, nil
    end
    view[mapID] = wanted() and filter(zones[mapID]) or nil
    generation = generation + 1
    return true
end

-- The layer's set: the player's zone, and the zone open on the world map.
local function byMap()
    if wanted() then
        local p = C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
        if p then ensureZone(p) end
        local wm = rawget(_G, "WorldMapFrame")
        if wm and wm:IsShown() and wm.GetMapID then ensureZone(wm:GetMapID()) end
    end
    return view
end

---------------------------------------------------------------------------
-- Gathering: the cast's target is the node, the loot tells its herb or ore
---------------------------------------------------------------------------

local castProf -- [spellID or spell name] = prof
local function gatherProf(spellID)
    if not usable(spellID) then return nil end
    if not castProf then
        castProf = {}
        for prof, d in pairs(PROF) do
            for _, id in ipairs(d.casts) do
                castProf[id] = prof
                local n = spellName(id)
                if n then castProf[n] = prof end
            end
        end
    end
    if castProf[spellID] then return castProf[spellID] end
    local n = spellName(spellID)
    return n and castProf[n] or nil
end

local pending -- { name, prof, map, x, y, guid, spell, at, done, item }

local function store(node)
    if node.stored then return end
    node.stored = true
    local db = saved()
    local list = db.zones[node.map] or {}
    db.zones[node.map] = list
    local size = zoneSize(node.map)
    for _, n in ipairs(list) do
        if n.n == node.name then
            local dx, dy = n.x - node.x, n.y - node.y
            if size then dx, dy = dx * size[1], dy * size[2] else dx, dy = dx * 1000, dy * 1000 end
            if dx * dx + dy * dy <= MERGE * MERGE then
                n.c = (n.c or 1) + 1
                n.i = n.i or node.item
                n.t = time()
                return
            end
        end
    end
    local rec = { x = node.x, y = node.y, n = node.name, p = node.prof == "Mining" and "M" or "H", i = node.item,
        c = 1, t = time() }
    list[#list + 1] = rec
    -- (the zone already read: the new mark joins it at once)
    local z = zones[node.map]
    if z then
        z[#z + 1] = newPin(node.map, rec.x, rec.y, node.prof, rec.n, rec.i, "qtp", 1)
        refreshSoon()
    end
end

local function readLoot()
    local node = pending
    if not node or node.stored or node.item then return end
    if GetTime() - node.at > 12 then return end
    local info = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local other
    for slot = 1, (GetNumLootItems and GetNumLootItems() or 0) do
        local ok, link = pcall(GetLootSlotLink, slot)
        if ok and usable(link) and type(link) == "string" and info then
            local id, _, _, _, _, classID = info(link)
            if id and BY_ITEM[id] then
                node.item = id
                break
            end
            -- (an ore or herb we do not know: any trade good, unless a later slot is a known one - stone lies with ore)
            if id and classID == 7 then other = other or id end
        end
    end
    node.item = node.item or other
    if node.done then store(node) end
end

local function onCast(event, unit, a, b, c)
    if unit ~= "player" then return end
    if event == "UNIT_SPELLCAST_SENT" then
        -- (unit, target, castGUID, spellID)
        local prof = gatherProf(c)
        if not prof or not wanted() then return end
        local name = usable(a) and type(a) == "string" and a ~= "" and a or nil
        if not name then
            local line = rawget(_G, "GameTooltipTextLeft1")
            local text = line and line:GetText()
            name = usable(text) and type(text) == "string" and text ~= "" and text or nil
        end
        if not name then return end
        local best = C_Map.GetBestMapForUnit("player")
        local zone = zoneMap(best)
        local pos = zone and C_Map.GetPlayerMapPosition(zone, "player")
        local x, y
        if pos then x, y = pos:GetXY() end
        if not (x and y) or (x == 0 and y == 0) then return end
        pending = { name = name, prof = prof, map = zone, x = x, y = y, guid = usable(b) and b or nil,
            spell = c, at = GetTime() }
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        -- (unit, castGUID, spellID)
        local node = pending
        if not node or node.done then return end
        if node.guid and usable(a) and a then
            if a ~= node.guid then return end
        elseif not usable(b) or b ~= node.spell then
            return
        end
        node.done = true
        if node.item then
            store(node)
        else
            -- (the loot comes a moment after the cast: its herb or ore, then stored either way)
            C_Timer.After(2, function() store(node) end)
        end
    else
        -- interrupted or failed: not gathered
        local node = pending
        if node and not node.done and ((node.guid and a == node.guid) or (not node.guid and b == node.spell)) then
            pending = nil
        end
    end
end

---------------------------------------------------------------------------
-- The marks
---------------------------------------------------------------------------

local function itemIcon(id)
    if not id then return nil end
    local f = (C_Item and C_Item.GetItemIconByID) or GetItemIcon
    local ok, icon = pcall(f, id)
    return ok and icon or nil
end

local function itemName(id)
    local f = (C_Item and C_Item.GetItemNameByID) or GetItemInfo
    local ok, name = pcall(f, id)
    return ok and name or nil
end

local function profName(prof)
    if not skills then readSkills() end
    return profNames[prof] or (prof == "Mining" and spellName(2575)) or prof
end

local function showTip(self)
    local p = self.pin
    if not p then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    local profs = {}
    for _, e in ipairs(p.entries) do
        local skill = skillOf(e.prof)
        local r, g, b = difficulty(e.req, skill)
        GameTooltip:AddLine(e.name or "?", r, g, b)
        local item = e.item and itemName(e.item)
        if item and item ~= e.name then GameTooltip:AddLine("  " .. item, 1, 1, 1) end
        if e.req then GameTooltip:AddLine("  " .. L.GN_REQ:format(profName(e.prof), e.req), 0.8, 0.8, 0.8) end
        if e.src == "qtp" and (e.count or 0) > 0 then
            GameTooltip:AddLine("  " .. L.GN_SEEN:format(e.count), 0.6, 0.6, 0.6)
        elseif e.src == "mc" then
            GameTooltip:AddLine("  " .. L.GN_FROM_MC, 0.6, 0.6, 0.6)
        elseif e.src == "gm" then
            GameTooltip:AddLine("  " .. L.GN_FROM_GM, 0.6, 0.6, 0.6)
        end
        profs[e.prof] = true
    end
    for prof in pairs(profs) do
        GameTooltip:AddLine(L.GN_SKILL:format(profName(prof), skillOf(prof)), 0.6, 0.6, 0.6)
        if not trackingOn(prof) then
            local find = spellName(PROF[prof].find) or prof
            GameTooltip:AddLine(L.GN_TRACK_OFF:format(find), 1, 0.82, 0, true)
        end
    end
    GameTooltip:AddLine(L.PM_CTRL_CLICK, 0.5, 0.5, 0.5)
    GameTooltip:Show()
end

local function hideTip(self)
    if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
end

local function click(self)
    local p = self.pin
    local e = p and p.entries[1]
    if not e then return end
    if IsAltKeyDown() then
        turnTrackingOn(e.prof)
    elseif IsControlKeyDown() then
        QT.waypoint(p.map, p.x, p.y, e.name)
    end
end

local function makeMark(parent)
    local f = CreateFrame("Button", nil, parent)
    -- the icon fills the mark, round; the ring lies over its edge
    f.icon = f:CreateTexture(nil, "OVERLAY")
    f.icon:SetAllPoints()
    f.ring = f:CreateTexture(nil, "OVERLAY", nil, 1)
    f.ring:SetTexture(MEDIA .. "GatherRing")
    f.ring:SetAllPoints()
    f:RegisterForClicks("LeftButtonUp")
    f:SetScript("OnEnter", showTip)
    f:SetScript("OnLeave", hideTip)
    f:SetScript("OnClick", click)
    return f
end

local function setMark(f, p)
    f.pin = p
    local e = p.entries[1]
    local r, g, b = difficulty(e.req, skillOf(e.prof))
    -- On the minimap while the game's tracking of this profession is on: only the ring, around the game's own dot,
    -- and no mouse (the game's tooltip on its dot).
    local live = f:GetParent() == Minimap and trackingOn(e.prof)
    local tex = itemIcon(e.item) or PROF[e.prof].icon
    if f.iconTex ~= tex then
        f.iconTex = tex
        f.icon:SetTexture(tex)
        -- (round, inside the ring: the mask after the texture)
        if f.icon.SetMask then f.icon:SetMask("Interface\\CharacterFrame\\TempPortraitAlphaMask") end
    end
    f.icon:SetDesaturated(r == 1 and g < 0.2)
    f.icon:SetShown(not live)
    f:EnableMouse(not live)
    -- (the ring's colour after the icon and its mask)
    f.ring:SetVertexColor(r, g, b, 0.95)
end

---------------------------------------------------------------------------
-- Drawing and events
---------------------------------------------------------------------------

local drawMap, drawMini
local pendingDraw = false

refreshSoon = function()
    if pendingDraw then return end
    pendingDraw = true
    C_Timer.After(0.2, function()
        pendingDraw = false
        rebuildViews()
        if drawMap then drawMap() end
        if drawMini then drawMini(true) end
    end)
end

-- A setting changed (our page, the setup guide, the conflicts window, OpenMap's menu).
ns.Gather_Refresh = function()
    skills, tracking = nil, nil
    -- (a source switched on or off: the zones are read again)
    wipe(zones)
    wipe(zoneOrder)
    refreshSoon()
end

local layer = {
    on = on, miniOn = miniOn, ref = "QuestTrackerProGather", make = makeMark, set = setMark, above = 2,
    byMap = byMap, gen = function() return generation end,
    menu = {
        id = "gatherNodes",
        label = L.GN_TITLE,
        icon = PROF.Herbalism.icon,
        get = function() return settings().gatherNodes ~= false end,
        set = function(v)
            if ns.QT_SettingChanged then
                ns.QT_SettingChanged("gatherNodes", v and true or false)
            else
                settings().gatherNodes = v and true or false
                ns.Gather_Refresh()
            end
        end,
    },
}

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", perfed("gathering events", function(self, event, ...)
    if event == "PLAYER_LOGIN" then
        local api = ns.MapLayer
        if not api then return end
        drawMap = api.world(layer)
        drawMini = api.mini(layer)
        for _, name in ipairs({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED",
            "UNIT_SPELLCAST_INTERRUPTED", "LOOT_READY", "LOOT_OPENED", "SKILL_LINES_CHANGED", "CHAT_MSG_SKILL",
            "MINIMAP_UPDATE_TRACKING", "ZONE_CHANGED_NEW_AREA" }) do
            pcall(self.RegisterEvent, self, name)
        end
        -- GatherMate2_Data after the login rush, only for a gatherer (not in the middle of a zone being drawn).
        C_Timer.After(6, function()
            if not wanted() or (skillOf("Mining") == 0 and skillOf("Herbalism") == 0) then return end
            local gm = gatherMate()
            if gm and not gmDataTried then
                loadGatherMateData(gm)
                ns.Gather_Refresh()
            end
        end)
        return
    end
    if event == "LOOT_READY" or event == "LOOT_OPENED" then
        readLoot()
    elseif event == "SKILL_LINES_CHANGED" or event == "CHAT_MSG_SKILL" then
        -- (a new profession, a skill-up: which nodes show and their colours)
        skills = nil
        refreshSoon()
    elseif event == "MINIMAP_UPDATE_TRACKING" then
        tracking = nil
        if drawMini then drawMini(true) end
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        if drawMini then drawMini(true) end
    else
        onCast(event, ...)
    end
end))

-- For the tests.
ns.Gather = { difficulty = difficulty, zoneMap = zoneMap, readZone = readZone, gatherProf = gatherProf,
    onCast = onCast, readLoot = readLoot, filter = filter, NODES = NODES, makeMark = makeMark, setMark = setMark,
    loadGatherMateData = loadGatherMateData, turnTrackingOn = turnTrackingOn,
    resetTracking = function() tracking = nil end }
