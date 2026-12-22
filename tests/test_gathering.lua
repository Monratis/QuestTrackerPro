-- Unit tests: herbs and ore (Gathering.lua). Recording a gathered node, reading Mastercraft's and GatherMate2's
-- nodes (GatherMate2_Data straight from its tables), one mark for the same node of several sources, the profession
-- filter, the skill colours and the game's tracking (the minimap mark leaves the game's dot alone).
-- Run with: lua.exe tests/test_gathering.lua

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

-- The game, as little as the module needs.
local timers = {}
local now = 100
local state = {
    skills = { [186] = 0, [182] = 120 },        -- Mining none, Herbalism 120
    tracking = { { spellID = 2383, active = false }, { spellID = 2580, active = false } },
    loot = {},
    pos = { 0.40, 0.50 },
    combat = false,
    loadedAddons = {},
}

local function region()
    local r = { _shown = true, _mouse = true }
    function r:SetPoint() end
    function r:SetAllPoints() end
    function r:SetSize(w, h) self._w = w end
    function r:SetTexture(t) self._tex = t end
    function r:SetVertexColor(a, b, c, d) self._color = { a, b, c, d } end
    function r:SetDesaturated(v) self._desat = v end
    function r:SetMask() end
    function r:SetShown(v) self._shown = v and true or false end
    return r
end

_G.Minimap = { name = "Minimap" }
_G.CreateFrame = function(_, _, parent)
    local f = region()
    f._parent = parent
    f._w = 12
    function f:GetParent() return self._parent end
    function f:GetWidth() return self._w end
    function f:CreateTexture() return region() end
    function f:RegisterForClicks() end
    function f:SetScript(k, fn) self[k] = fn end
    function f:EnableMouse(v) self._mouse = v and true or false end
    function f:RegisterEvent() end
    function f:Hide() end
    function f:Show() end
    return f
end
_G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end, NewTicker = function() end }
_G.GetTime = function() return now end
_G.time = os.time
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
_G.InCombatLockdown = function() return state.combat end
_G.IsAltKeyDown = function() return false end
_G.IsControlKeyDown = function() return false end
_G.C_Spell = { GetSpellName = function(id)
    local names = { [2575] = "Mining", [2366] = "Herb Gathering", [2383] = "Find Herbs", [2580] = "Find Minerals" }
    return names[id]
end }
_G.C_SkillInfo = { GetSkillLineInfoByID = function(id)
    return { skillID = id, name = id == 186 and "Mining" or "Herbalism", rank = state.skills[id] or 0 }
end }
_G.C_Minimap = {
    GetNumTrackingTypes = function() return #state.tracking end,
    GetTrackingInfo = function(i) return state.tracking[i] end,
    SetTracking = function(i, v) state.tracking[i].active = v end,
}
-- Zones: 1429 (Elwynn, a zone) and 1500 (a cave inside it).
local MAPS = { [1429] = { mapType = 3, parentMapID = 1415 }, [1500] = { mapType = 5, parentMapID = 1429 },
    [1415] = { mapType = 2, parentMapID = 947 } }
_G.C_Map = {
    GetMapInfo = function(id) return MAPS[id] end,
    GetBestMapForUnit = function() return 1500 end,
    GetPlayerMapPosition = function(map)
        if map ~= 1429 then return nil end
        return { GetXY = function() return state.pos[1], state.pos[2] end }
    end,
}
_G.GetNumLootItems = function() return #state.loot end
_G.GetLootSlotLink = function(i) return state.loot[i] end
_G.C_Item = {
    GetItemInfoInstant = function(link)
        local id = tonumber(tostring(link):match("item:(%d+)"))
        return id, nil, nil, nil, nil, 7
    end,
    GetItemIconByID = function(id) return "icon" .. id end,
    GetItemNameByID = function(id) return "item" .. id end,
}
_G.C_AddOns = {
    IsAddOnLoaded = function(n) return state.loadedAddons[n] == true end,
    LoadAddOn = function(n)
        state.loadedAddons[n] = true
        if n == "GatherMate2_Data" then
            -- (Elwynn: a Peacebloom near our own one, a Silverleaf, a Copper Vein)
            _G.GatherMateData2HerbDB = { [1429] = { [4000500000] = 401, [6000600000] = 402 } }
            _G.GatherMateData2MineDB = { [1429] = { [3000300000] = 201 } }
        end
        return true
    end,
}

-- GatherMate2: its public methods (nothing imported yet).
local GM_NAMES = { ["Herb Gathering"] = { [401] = "Peacebloom", [402] = "Silverleaf" }, Mining = { [201] = "Copper Vein" } }
local gm = {
    db = { profile = { importers = { GatherMate2_Data = { lastImport = 0 } } } },
    GetNodesForZone = function(_, zone, kind, ignore)
        state.gmIgnore = ignore
        return pairs({})
    end,
    DecodeLoc = function(_, id) return math.floor(id / 1000000) / 10000, math.floor(id % 1000000 / 100) / 10000 end,
    GetNameForNode = function(_, kind, id) return GM_NAMES[kind][id] end,
}
_G.LibStub = function(name)
    if name == "AceAddon-3.0" then
        return { GetAddon = function(_, n) if n == "GatherMate2" then return gm end end }
    end
end

-- The addon around the module.
local settings = { gatherNodes = true, gatherMinimap = true, gatherWorldMap = true }
local ns = {
    L = setmetatable({}, { __index = function(_, k) return k .. " %s %s" end }),
    QT = {
        settings = function() return settings end,
        -- a zone of 1000 x 500 yards
        toWorld = function(map, x, y) return 0, (100 - y) * 5, (100 - x) * 10 end,
        waypoint = function() end,
    },
}
local chunk = assert(addonfile("Gathering.lua"))
chunk("QuestTrackerPro", ns)
local G = ns.Gather
check(type(G) == "table", "the module loads")

local function flush()
    local batch = timers
    timers = {}
    for _, fn in ipairs(batch) do fn() end
end

-- 1. Gathering a herb: the cast's target names it, the loot tells the herb; stored on the zone's map.
_G.QuestTrackerProNodes = nil
G.onCast("UNIT_SPELLCAST_SENT", "player", "Peacebloom", "Cast-1", 2366)
G.onCast("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-1", 2366)
state.loot = { "|Hitem:2447:::|h[Peacebloom]|h" }
G.readLoot()
local zone = QuestTrackerProNodes.zones[1429]
check(zone and #zone == 1, "gathered in a cave: stored on its zone (1429)")
check(zone and zone[1].n == "Peacebloom" and zone[1].p == "H" and zone[1].i == 2447, "name, profession and herb stored")
check(zone and math.abs(zone[1].x - 0.40) < 1e-9 and math.abs(zone[1].y - 0.50) < 1e-9, "the zone's position")

-- The same node again (5 yards away): counted, not a second one.
state.pos = { 0.405, 0.50 }
G.onCast("UNIT_SPELLCAST_SENT", "player", "Peacebloom", "Cast-2", 2366)
G.onCast("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-2", 2366)
G.readLoot()
check(#zone == 1 and zone[1].c == 2, "the same spawn point: one node, gathered twice")

-- An interrupted cast stores nothing.
state.pos = { 0.9, 0.9 }
G.onCast("UNIT_SPELLCAST_SENT", "player", "Silverleaf", "Cast-3", 2366)
G.onCast("UNIT_SPELLCAST_INTERRUPTED", "player", "Cast-3", 2366)
flush()
check(#zone == 1, "an interrupted gather is not stored")

-- Another spell is not a gather.
G.onCast("UNIT_SPELLCAST_SENT", "player", "Hogger", "Cast-4", 133)
check(G.gatherProf(133) == nil and G.gatherProf(2575) == "Mining" and G.gatherProf(10248) == "Mining",
    "only the gather casts (all ranks) count")

-- Stone lies with the ore in an earlier slot: the vein is its ore.
do
    local info = _G.C_Item and _G.C_Item.GetItemInfoInstant or _G.GetItemInfoInstant
    state.pos = { 0.1, 0.1 }
    G.onCast("UNIT_SPELLCAST_SENT", "player", "Copper Vein", "Cast-9", 2575)
    G.onCast("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-9", 2575)
    state.loot = { "|Hitem:2835:::|h[Rough Stone]|h", "|Hitem:2770:::|h[Copper Ore]|h" }
    G.readLoot()
    flush()
    check(zone[#zone].n == "Copper Vein" and zone[#zone].i == 2770, "copper vein: the ore, not the stone")
    table.remove(zone)
end

-- 2. A zone from every source: GatherMate2_Data read from its tables, Mastercraft's nodes, ours first.
_G.MastercraftDB = { nodes = { [1429] = {
    { x = 0.401, y = 0.50, n = "Peacebloom", p = "Herbalism", i = 2447 },  -- ours (4 yards): the same one
    { x = 0.70, y = 0.20, n = "Mageroyal", p = "Herbalism", i = 785 },
} } }
G.loadGatherMateData(gm)
check(state.loadedAddons.GatherMate2_Data == true, "GatherMate2_Data loaded on demand (not imported in GatherMate2)")
local list = G.readZone(1429)
check(state.gmIgnore == true, "GatherMate2's own nodes read without its display filter")
local by = {}
for _, p in ipairs(list) do
    local e = p.entries[1]
    by[e.name] = (by[e.name] or 0) + 1
    by[e.name .. ":src"] = e.src
end
check(by.Peacebloom == 1 and by["Peacebloom:src"] == "qtp", "one Peacebloom: ours wins over Mastercraft and GatherMate2")
check(by.Silverleaf == 1 and by["Silverleaf:src"] == "gm", "GatherMate2_Data's Silverleaf")
check(by.Mageroyal == 1 and by["Mageroyal:src"] == "mc", "Mastercraft's Mageroyal")
check(by["Copper Vein"] == 1, "GatherMate2_Data's vein read too")

-- Mastercraft off in our options: its nodes are not read.
settings.gatherMastercraft = false
local without = G.readZone(1429)
check(#without == #list - 1, "Mastercraft's nodes switched off")
settings.gatherMastercraft = nil

-- 3. Only the professions the character has: no Mining, no veins.
local shown = G.filter(list)
local veins = 0
for _, p in ipairs(shown) do if p.prof == "Mining" then veins = veins + 1 end end
check(veins == 0 and #shown == #list - 1, "no Mining: veins left out")
-- "Only what I can gather now": Mageroyal (50) yes at 120; a node above the skill no.
table.insert(list, { prof = "Herbalism", entries = { { name = "Liferoot", req = 150, prof = "Herbalism" } } })
settings.gatherOnlyCan = true
local can = G.filter(list)
local liferoot = false
for _, p in ipairs(can) do if p.entries[1].name == "Liferoot" then liferoot = true end end
check(not liferoot, "only what I can gather: a node above my skill left out")
settings.gatherOnlyCan = nil

-- 4. Skill colours as the game's.
local r, g = G.difficulty(150, 120)
check(r == 1 and g < 0.2, "red: not yet")
r, g = G.difficulty(100, 110)
check(r == 1 and g == 0.5, "orange")
r, g = G.difficulty(1, 200)
check(r == 0.55, "grey")

-- 5. The game's tracking: on the minimap the mark is an empty ring and takes no mouse; on the world map it stays.
local mini = G.makeMark(Minimap)
local world = G.makeMark({})
local pin = list[1]
G.setMark(mini, pin)
check(mini.icon._shown and mini._mouse, "Find Herbs off: icon and tooltip on the minimap")
state.tracking[1].active = true
G.resetTracking()
G.setMark(mini, pin)
G.setMark(world, pin)
check(not mini.icon._shown and not mini._mouse, "Find Herbs on: only the ring, the game's dot and tooltip are free")
check(world.icon._shown and world._mouse, "the world map keeps its icons")
-- Alt-click turns the tracking on (not in combat).
state.tracking[1].active = false
G.resetTracking()
G.turnTrackingOn("Herbalism")
check(state.tracking[1].active == true, "Alt-click: Find Herbs on")

print(("Gathering Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
