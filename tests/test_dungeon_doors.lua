-- Dungeon doors (Quests/DungeonDoors.lua): nothing until the game can say where a zone lies, then the Scarlet
-- Monastery's four wings and Stratholme's two sides on their maps, each with its name and its bosses.
local failed = 0
local function check(ok, what)
    if not ok then failed = failed + 1; print("FAIL: " .. what) end
end

local ready, onEvent, layer = false, nil, nil
local lines = {}
local function region()
    return setmetatable({}, { __index = function(t, k)
        if k == "ui" or k == "pin" or k == "text" then return nil end
        return function(self, ...)
            if k == "SetText" then t.said = ... end
        end
    end })
end
_G.CreateFrame = function()
    local f = region()
    rawset(f, "SetScript", function(_, script, fn) if script == "OnEvent" then onEvent = fn end end)
    rawset(f, "CreateFontString", function() return region() end)
    return f
end
_G.GameTooltip = setmetatable({}, { __index = function(_, k)
    return function(_, a) if k == "SetText" or k == "AddLine" then lines[#lines + 1] = a end end
end })
_G.STANDARD_TEXT_FONT = "font"

local ns = {
    QT = {
        -- (x% runs west to east, y% north to south; Tirisfal Glades and Eastern Plaguelands)
        toWorld = function(map, x, y)
            if not ready then return end
            if map == 1420 then return 0, 3837.5 - y / 100 * 3012.5, 3033.3 - x / 100 * 4518.7 end
            if map == 1423 then return 0, 3691.7 - y / 100 * 2866.7, -2256.2 - x / 100 * 4302.1 end
        end,
    },
    MapDot = { make = function() end, set = function() end },
    MapLayer = { world = function(l) layer = l end, mini = function() return function() end end },
    HideTooltip = function() end,
}
assert(loadfile("EasyTank/EasyTankRoutes.lua"))("QuestTrackerPro", ns)
assert(loadfile("Quests/DungeonDoors.lua"))("QuestTrackerPro", ns)
onEvent({ UnregisterAllEvents = function() end, RegisterEvent = function() end, SetScript = function() end },
    "PLAYER_LOGIN")

check(layer, "no map layer")
check(next(layer.byMap()) == nil and layer.gen() == 0, "marks before the zone is known")
ready = true
local list = layer.byMap()[1420]
check(list and #list == 4 and layer.gen() == 2, "not four doors")
local door = {}
for _, p in ipairs(list or {}) do
    door[p.door.wing] = p
    check(p.x > 75 and p.x < 95 and p.y > 25 and p.y < 40, p.door.label .. " is not at the monastery")
    check(p.cont == 0 and p.wx == p.door.x and p.wy == p.door.y, p.door.label .. ": world place for the minimap")
end
if door.gy and door.lib and door.arm and door.cath then
    check(door.gy.x < door.cath.x and door.cath.x < door.arm.x, "west to east: graveyard, cathedral, armory")
    check(door.cath.y < door.arm.y and door.arm.y < door.lib.y, "north to south: cathedral, armory, library")
    local f = layer.make({})
    for wing, p in pairs(door) do
        layer.set(f, p)
        check(f.text.said == p.door.label, wing .. ": no name on the mark")
    end
    -- (the tooltip: the wing, then its bosses)
    local tip
    local made
    local make = _G.CreateFrame
    _G.CreateFrame = function(...)
        made = make(...)
        rawset(made, "SetScript", function(_, script, fn) if script == "OnEnter" then tip = fn end end)
        return made
    end
    local g = layer.make({})
    layer.set(g, door.cath)
    tip(g)
    check(lines[1] == "Scarlet Monastery: Cathedral", "tooltip title: " .. tostring(lines[1]))
    check(table.concat(lines, "|"):find("Whitemane"), "tooltip does not name the bosses")
end

local strat = layer.byMap()[1423]
check(strat and #strat == 2, "not two Stratholme doors")
if strat and #strat == 2 then
    local live, ud = strat[1], strat[2]
    check(live.door.label == "Living" and ud.door.label == "Undead", "Stratholme's sides not named")
    check(live.x < ud.x and live.y < ud.y, "the main gate lies north-west of the service entrance")
    for _, p in ipairs(strat) do
        check(p.x > 0 and p.x < 100 and p.y > 0 and p.y < 100, p.door.label .. " is off its map")
    end
    local tip
    local make = _G.CreateFrame
    _G.CreateFrame = function(...)
        local made = make(...)
        rawset(made, "SetScript", function(_, script, fn) if script == "OnEnter" then tip = fn end end)
        return made
    end
    for i, want in ipairs({ { "Stratholme: Living", "Balnazzar" }, { "Stratholme: Undead", "Rivendare" } }) do
        lines = {}
        local f = layer.make({})
        layer.set(f, strat[i])
        tip(f)
        check(lines[1] == want[1], "tooltip title: " .. tostring(lines[1]))
        check(table.concat(lines, "|"):find(want[2]), "tooltip does not name " .. want[2])
    end
end

print(("Dungeon Doors Tests finished: %d failed"):format(failed))
if failed > 0 then os.exit(1) end
