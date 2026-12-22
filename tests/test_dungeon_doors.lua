-- Dungeon entrances (Quests/DungeonDoors.lua): nothing until the game can say where a zone lies; then the Scarlet
-- Monastery's four wings and Stratholme's two sides (placed by hand), and every other entrance where QuestieDB has it,
-- each with its name and its bosses.
local failed = 0
local function check(ok, what)
    if not ok then failed = failed + 1; print("FAIL: " .. what) end
end

local ready, onEvent, layer, tip = false, nil, nil, nil
local lines = {}
local function region()
    return setmetatable({}, { __index = function(t, k)
        if k == "ui" or k == "pin" or k == "text" or k == "said" then return nil end
        return function(_, ...)
            if k == "SetText" then t.said = ... end
        end
    end })
end
_G.CreateFrame = function()
    local f = region()
    rawset(f, "SetScript", function(_, script, fn)
        if script == "OnEvent" then onEvent = fn elseif script == "OnEnter" then tip = fn end
    end)
    rawset(f, "CreateFontString", function() return region() end)
    return f
end
_G.GameTooltip = setmetatable({}, { __index = function(_, k)
    return function(_, a)
        if k == "SetText" then lines = { a } elseif k == "AddLine" then lines[#lines + 1] = a end
    end
end })
_G.STANDARD_TEXT_FONT = "font"
local AREAS = { [25] = "Blackrock Mountain", [1581] = "The Deadmines", [1584] = "Blackrock Depths",
    [2717] = "Molten Core", [3428] = "Ahn'Qiraj", [16919] = "The Hall of Thanes",
    [3429] = "Ruins of Ahn'Qiraj", [16611] = "Ruins of Lordaeron" }
_G.C_Map = { GetAreaInfo = function(id) return AREAS[id] end }

-- (world yards of the zones the hand-placed doors stand in; x% runs west to east, y% north to south)
local RECT = { [1420] = { 3837.5, 3033.3, 825, -1485.4 }, [1423] = { 3691.7, -2256.2, 825, -6558.3 },
    [1436] = { 0, 0, -1000, -1500 }, [1427] = { 0, 0, -1000, -1500 }, [1428] = { 0, 0, -1000, -1500 },
    [1444] = { 0, 0, -1000, -1500 }, [1451] = { 0, 0, -1000, -1500 }, [1455] = { 0, 0, -1000, -1500 },
    [1458] = { 0, 0, -1000, -1500 } }
local settings = {}
local zone = {
    areaToMap = { [40] = 1436, [51] = 1427, [46] = 1428, [357] = 1444, [1377] = 1451, [1537] = 1455, [1497] = 1458 },
    dungeons = {
        [1581] = { "Deadmines", nil, 40, { { 40, 42.5, 71.7 } } },
        [1584] = { "Blackrock Depths", nil, 51, { { 51, 34.8, 85.3 }, { 46, 29.4, 38.3 } } },
        [10022] = { "Dire Maul", nil, 357, { { 357, 62.5, 24.9 } } },
        [3429] = { "Ruins of Ahn'Qiraj", nil, 1377, { { 1377, 28.6, 92.3 } } },
        [16919] = { "The Hall of Thanes", nil, 1537, { { 1537, 27.63, 47.83 } } },
        [16611] = { "Ruins of Lordaeron", nil, 1497, { { 1497, 72.41, 11.37 } } },
    },
}
local ns = {
    L = setmetatable({}, { __index = function(_, k) return k end }),
    QT = {
        settings = function() return settings end,
        zone = zone,
        loadZones = function() end,
        toWorld = function(map, x, y)
            local r = ready and RECT[map]
            if not r then return end
            return 0, r[1] - y / 100 * (r[1] - r[3]), r[2] - x / 100 * (r[2] - r[4])
        end,
    },
    MapDot = { make = function() end, set = function() end },
    MapLayer = { world = function(l) layer = l return function() end end, mini = function() return function() end end },
    HideTooltip = function() end,
}
assert(loadfile("EasyTank/EasyTankRoutes.lua"))("QuestTrackerPro", ns)
assert(loadfile("Quests/DungeonDoors.lua"))("QuestTrackerPro", ns)
onEvent({ UnregisterAllEvents = function() end, RegisterEvent = function() end, SetScript = function() end },
    "PLAYER_LOGIN")

check(layer, "no map layer")
check(next(layer.byMap()) == nil and layer.gen() == 0, "marks before the zones are known")
ready = true
local points = layer.byMap()
local gen = layer.gen()
check(gen > 0, "the marks did not come once the zones were known")
layer.byMap()
check(layer.gen() == gen, "asked again, the same marks are added twice")

-- A pin's tooltip, as one string.
local function said(pin)
    lines = {}
    local f = layer.make({})
    layer.set(f, pin)
    check(f.text.said == pin.label, tostring(pin.label) .. ": no name on the mark")
    tip(f)
    return table.concat(lines, "|")
end

local sm = {}
for _, p in ipairs(points[1420] or {}) do if p.wing then sm[#sm + 1] = p end end
check(#sm == 4, "not four Scarlet Monastery doors")
local door = {}
for _, p in ipairs(sm) do
    door[p.wing] = p
    check(p.x > 75 and p.x < 95 and p.y > 25 and p.y < 40, p.label .. " is not at the monastery")
    check(p.cont == 0 and p.wx and p.wy, p.label .. ": no world place for the minimap")
    check(not p.plain, p.label .. ": a wing's name must stay on OpenMap too")
end
if door.gy and door.lib and door.arm and door.cath then
    check(door.gy.x < door.cath.x and door.cath.x < door.arm.x, "west to east: graveyard, cathedral, armory")
    check(door.cath.y < door.arm.y and door.arm.y < door.lib.y, "north to south: cathedral, armory, library")
    local t = said(door.cath)
    check(t:find("^Scarlet Monastery: Cathedral|") and t:find("Whitemane"), "Cathedral tooltip: " .. t)
end

local strat = points[1423]
check(strat and #strat == 2, "not two Stratholme doors")
if strat and #strat == 2 then
    local live, ud = strat[1], strat[2]
    check(live.x < ud.x and live.y < ud.y, "the main gate lies north-west of the service entrance")
    check(said(live):find("^Stratholme: Living|") and said(live):find("Balnazzar"), "Living tooltip: " .. said(live))
    check(said(ud):find("^Stratholme: Undead|") and said(ud):find("Rivendare"), "Undead tooltip: " .. said(ud))
end

local vc = points[1436] and points[1436][1]
check(vc and vc.label == "The Deadmines" and vc.x == 42.5 and vc.y == 71.7, "the Deadmines from QuestieDB's place")
if vc then
    check(vc.plain, "a single entrance is left to OpenMap's icons on its map")
    check(said(vc):find("VanCleef"), "Deadmines tooltip names no VanCleef: " .. said(vc))
end

local brm, brm2 = points[1427] and points[1427][1], points[1428] and points[1428][1]
check(brm and brm2 and brm.label == "Blackrock Mountain", "Blackrock Mountain on both its sides")
if brm then check(said(brm):find("Blackrock Depths") and said(brm):find("Molten Core"), "what is in the mountain") end

local dm = points[1444] and points[1444][1]
check(dm and dm.label == "Dire Maul North" and not dm.plain, "Dire Maul's north door")
if dm then check(said(dm):find("^Dire Maul: North|") and said(dm):find("King Gordok"), "Dire Maul tooltip: " .. said(dm)) end

local aq = points[1451]
check(aq and #aq == 1 and aq[1].label == "Ahn'Qiraj", "one mark for both Ahn'Qiraj raids")
if aq then check(said(aq[1]) == "Ahn'Qiraj|Ruins of Ahn'Qiraj|Temple of Ahn'Qiraj", "AQ tooltip: " .. said(aq[1])) end
local lord = points[1458] and points[1458][1]
local above
for _, p in ipairs(points[1420] or {}) do if p.label == "Ruins of Lordaeron" then above = p end end
check(lord and not lord.noMini, "Lordaeron on the Undercity's map and the minimap")
check(above and above.noMini and above.x == 63.25, "Lordaeron above ground, on the Tirisfal map only")
check(points[1455] and points[1455][1].label == "The Hall of Thanes", "a Forever dungeon")

settings.dungeonEntrances = false
check(not layer.on() and not layer.miniOn(), "the setting does not turn the marks off")

print(("Dungeon Doors Tests finished: %d failed"):format(failed))
if failed > 0 then os.exit(1) end
