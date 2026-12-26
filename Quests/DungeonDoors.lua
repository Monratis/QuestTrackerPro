-- Quest Tracker Pro: dungeon and raid entrances on the world map and the minimap, each named; pointing at one lists its
-- bosses. Dungeons with more than one door (the Scarlet Monastery's wings, Stratholme's sides, Dire Maul's) are named
-- door by door.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError then return end

local SHARE = 0.45 -- (the dot's share of the mark: the monastery's doors stand close together)

-- Where a name sits from its dot: { point, dx, dy }. Under it unless said otherwise.
local BELOW, ABOVE, LEFT, RIGHT = { "TOP", 0, -4 }, { "BOTTOM", 0, 4 }, { "RIGHT", -5, 0 }, { "LEFT", 5, 0 }

-- Doors placed by hand: the entrance triggers of Classic / Wrath server data, in world yards (x grows north, y west);
-- Forever's own buildings have their doorways there (the client ships no triggers for them). map: the zone they stand
-- in; instance: whose routes (ns.EasyTankRoutes) name the bosses behind each.
local DOORS = {
    { map = 1420, instance = 189, title = "Scarlet Monastery", doors = { -- Tirisfal Glades
        { wing = "gy",   label = "Graveyard", x = 2924.4, y = -798.4, at = { "BOTTOMRIGHT", -3, 2 } },
        { wing = "cath", label = "Cathedral", x = 2925.2, y = -820.5, at = { "BOTTOMLEFT", 3, 2 } },
        { wing = "arm",  label = "Armory",    x = 2878.0, y = -839.3, at = { "TOPLEFT", 3, -2 } },
        { wing = "lib",  label = "Library",   x = 2859.7, y = -824.9, at = { "TOPRIGHT", -3, -2 } },
    } },
    { map = 1423, instance = 329, title = "Stratholme", doors = { -- Eastern Plaguelands
        -- (the main gate is two doorways 35 yd apart: marked once, between them; its name under it, as the map
        -- writes "Stratholme" over the gate)
        { wing = "live", label = "Living", x = 3392.5, y = -3379.3, at = BELOW },
        { wing = "ud",   label = "Undead", x = 3237.5, y = -4060.6, at = ABOVE },
    } },
}

-- Every other entrance, where QuestieDB has it (its dungeon places, in percent of their zones). area: the dungeon's
-- area (QuestieDB's key and the game's name for it); instance: whose routes name its bosses; several: one place shared
-- by more than one instance (label: the area it is named after; fallback: its name should the game not say);
-- name/title: a door of a dungeon with several; also: a second zone map that shows the same way in (world map only).
-- Entrances without a title are left to OpenMap's own dungeon icons on its map.
local ENTRANCES = {
    { area = 2437, instance = 389 }, { area = 718, instance = 43 }, { area = 1581, instance = 36 },
    { area = 209, instance = 33 }, { area = 717, instance = 34 }, { area = 719, instance = 48 },
    { area = 721, instance = 90 }, { area = 491, instance = 47, at = LEFT }, { area = 722, instance = 129, at = RIGHT },
    { area = 1337, instance = 70 }, { area = 1176, instance = 209 }, { area = 2100, instance = 349 },
    { area = 1477, instance = 109 }, { area = 2057, instance = 289 }, { area = 1977, instance = 309 },
    { area = 2159, instance = 249 },
    { area = 1584, label = 25, fallback = "Blackrock Mountain", several = { 1584, 1583, 2717, 2677 } },
    -- (area 3428 is called just "Ahn'Qiraj": the temple's own line comes from its instance, 531)
    { area = 3429, label = 3428, fallback = "Ahn'Qiraj", several = { 3429, 3428 },
        instanceNames = { [3428] = { 531, "Temple of Ahn'Qiraj" } } },
    { area = 10022, instance = 429, wing = "north", name = "Dire Maul North", title = "Dire Maul: North", at = ABOVE },
    { area = 10023, instance = 429, wing = "west", name = "Dire Maul West", title = "Dire Maul: West", at = LEFT },
    { area = 10026, instance = 429, wing = "east", name = "Dire Maul East", title = "Dire Maul: East", at = RIGHT },
    -- (Forever's own)
    { area = 16919, instance = 3065 }, { area = 16732, instance = 2998 },
    -- (QuestieDB has the Ruins of Lordaeron on the Undercity's map only; its way in stands above ground, in Tirisfal)
    { area = 16611, instance = 2999, also = { { map = 1420, x = 63.25, y = 67.5 } } },
    { area = 16544, instance = 2959 }, { area = 16550, instance = 2970 }, { area = 16842, instance = 3039 },
    { area = 16620, instance = 2994 }, { area = 16554, instance = 2974 }, { area = 16667, instance = 3001 },
    { area = 16871, instance = 3052 }, { area = 16597, instance = 2981 },
}

local points, generation = {}, 0
local built = {} -- (a group of doors, or one entrance's place, already marked)

local function add(pin)
    local list = points[pin.map]
    if not list then
        list = {}
        points[pin.map] = list
    end
    list[#list + 1] = pin
    generation = generation + 1
end

-- A group of hand-placed doors, once the game can say where its zone lies.
local function addDoors(place)
    local cont, north, west = QT.toWorld(place.map, 0, 0)
    local _, south, east = QT.toWorld(place.map, 100, 100)
    if not (cont and north and south) or north == south or west == east then return end
    built[place] = true
    for _, d in ipairs(place.doors) do
        add({ map = place.map, x = (west - d.y) / (west - east) * 100, y = (north - d.x) / (north - south) * 100,
            cont = cont, wx = d.x, wy = d.y, wing = d.wing, label = d.label, at = d.at, instance = place.instance,
            title = place.title .. ": " .. d.label })
    end
end

-- The game's name for an area in the player's language, else QuestieDB's.
local function areaName(area)
    local name = C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(area)
    if name and name ~= "" then return name end
    local d = QT.zone.dungeons and QT.zone.dungeons[area]
    return d and d[1]
end

-- A line of a shared entrance's tooltip.
local function raidName(e, area)
    local own = e.instanceNames and e.instanceNames[area]
    if not own then return areaName(area) end
    local name = GetRealZoneText and GetRealZoneText(own[1])
    if name and name ~= "" then return name end
    return own[2]
end

-- One mark of an entrance at x, y of a zone map; false while that map's place in the world is unknown.
local function mark(e, map, x, y, noMini)
    local cont, wx, wy = QT.toWorld(map, x, y)
    local label = e.name or (e.label and (areaName(e.label) or e.fallback)) or areaName(e.area)
    if not (cont and label) then return false end
    local names
    if e.several then
        names = {}
        for _, area in ipairs(e.several) do names[#names + 1] = raidName(e, area) end
    end
    add({ map = map, x = x, y = y, cont = cont, wx = wx, wy = wy, wing = e.wing, noMini = noMini,
        label = label, at = e.at or BELOW, instance = e.instance, names = names,
        title = e.title or label, plain = not e.title })
    return true
end

local function addEntrance(e)
    local zone = QT.zone
    local d = zone.dungeons and zone.dungeons[e.area]
    if not (d and type(d[4]) == "table") then return end
    local all = true
    for i, loc in ipairs(d[4]) do
        local key = e.area .. ":" .. i
        local map = zone.areaToMap and zone.areaToMap[loc[1]]
        if not built[key] then
            built[key] = map and loc[2] and loc[3] and mark(e, map, loc[2], loc[3]) or nil
            all = all and built[key] == true
        end
    end
    for i, p in ipairs(e.also or {}) do
        local key = e.area .. ":also" .. i
        if not built[key] then
            built[key] = mark(e, p.map, p.x, p.y, true) or nil
            all = all and built[key] == true
        end
    end
    built[e] = all or nil -- (nothing left to ask about: the next draws skip it)
end

-- The marks by zone map, filled in as the game and QuestieDB can say where things are.
local function byMap()
    for _, place in ipairs(DOORS) do
        if not built[place] then addDoors(place) end
    end
    if QT.loadZones then pcall(QT.loadZones) end
    if QT.zone then
        for _, e in ipairs(ENTRANCES) do
            if not built[e] then addEntrance(e) end
        end
    end
    return points
end

-- The way in to instance map `instance` as a world point { cont, wx, wy }, the first of its doors; nil when not known.
function ns.DungeonDoors_Where(instance)
    for _, list in pairs(byMap()) do
        for _, pin in ipairs(list) do
            if pin.instance == instance and pin.cont then return pin end
        end
    end
end

local function addBosses(steps)
    for _, step in ipairs(steps or {}) do
        if step.kind == "boss" then GameTooltip:AddLine(step.name, 1, 1, 1) end
    end
end

local function showTip(f)
    local pin = f.pin
    if not (pin and GameTooltip) then return end
    GameTooltip:SetOwner(f, "ANCHOR_RIGHT")
    GameTooltip:SetText(pin.title)
    for _, name in ipairs(pin.names or {}) do GameTooltip:AddLine(name, 1, 1, 1) end
    local route = pin.instance and ns.EasyTankRoutes and ns.EasyTankRoutes[pin.instance]
    if route and route.wings then
        for _, wing in ipairs(route.wings) do
            if wing.id == pin.wing then addBosses(wing.steps) end
        end
    elseif route then
        addBosses(route.steps)
    end
    GameTooltip:Show()
end

local function makeMark(parent)
    local f = CreateFrame("Frame", nil, parent)
    ns.MapDot.make(f)
    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f:EnableMouse(true)
    -- (pointing only: a click goes through to the map)
    if f.SetMouseClickEnabled then pcall(f.SetMouseClickEnabled, f, false) end
    f:SetScript("OnEnter", showTip)
    f:SetScript("OnLeave", function() ns.HideTooltip() end)
    return f
end

local function setMark(f, pin)
    f.pin = pin
    local ui = f.ui or 1
    ns.MapDot.set(f, SHARE, 0.35, 1, 0.45, 1) -- (the green of an instance's portal)
    f.text:SetFont(STANDARD_TEXT_FONT, 11 * ui, "OUTLINE")
    f.text:ClearAllPoints()
    f.text:SetPoint(pin.at[1], f, "CENTER", pin.at[2] * ui, pin.at[3] * ui)
    f.text:SetText(pin.label)
end

local function on() return QT.settings().dungeonEntrances ~= false end

local drawWorld, drawMini
local function refresh()
    if drawWorld then drawWorld() end
    if drawMini then drawMini(true) end
end
ns.DungeonDoors_Refresh = refresh

local layer = {
    on = on, miniOn = on, ref = "QuestTrackerProDoors",
    make = makeMark, set = setMark, above = 8,
    byMap = byMap, gen = function() return generation end,
    menu = {
        id = "dungeonEntrances",
        label = L.OPT_DUNGEONS_MAP,
        icon = "Interface\\Minimap\\Dungeon",
        get = on,
        set = function(v)
            if ns.QT_SettingChanged then
                ns.QT_SettingChanged("dungeonEntrances", v and true or false)
            else
                QT.settings().dungeonEntrances = v and true or false
                refresh()
            end
        end,
    },
}

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", perfed("dungeon doors", function(self)
    drawWorld = ns.MapLayer.world(layer)
    drawMini = ns.MapLayer.mini(layer)
    self:UnregisterAllEvents()
    for _, name in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }) do
        self:RegisterEvent(name)
    end
    self:SetScript("OnEvent", function() if drawMini then drawMini(true) end end)
    if drawMini then drawMini(true) end
end))
