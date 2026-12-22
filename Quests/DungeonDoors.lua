-- Quest Tracker Pro: which door leads where, for dungeons entered by more than one: the Scarlet Monastery's four
-- wings and Stratholme's two sides are named at their entrances on the world map and the minimap; pointing at one
-- lists its bosses.
local _, ns = ...
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError then return end

local SHARE = 0.45 -- (the dot's share of the mark: the monastery's doors stand close together)

-- The doors' places are the entrance triggers of Classic / Wrath server data, in world yards (x grows north, y west);
-- Forever's own buildings have their doorways there (the client ships no triggers for them). point, dx, dy: where
-- the name sits from its door, so that neighbours fan out from one another. map: the zone they stand in; instance:
-- whose routes (ns.EasyTankRoutes) name the bosses behind each.
local PLACES = {
    { map = 1420, instance = 189, title = "Scarlet Monastery", doors = { -- Tirisfal Glades
        { wing = "gy",   label = "Graveyard", x = 2924.4, y = -798.4, point = "BOTTOMRIGHT", dx = -3, dy = 2 },
        { wing = "cath", label = "Cathedral", x = 2925.2, y = -820.5, point = "BOTTOMLEFT",  dx = 3,  dy = 2 },
        { wing = "arm",  label = "Armory",    x = 2878.0, y = -839.3, point = "TOPLEFT",     dx = 3,  dy = -2 },
        { wing = "lib",  label = "Library",   x = 2859.7, y = -824.9, point = "TOPRIGHT",    dx = -3, dy = -2 },
    } },
    { map = 1423, instance = 329, title = "Stratholme", doors = { -- Eastern Plaguelands
        -- (the main gate is two doorways 35 yd apart: marked once, between them)
        { wing = "live", label = "Living", x = 3392.5, y = -3379.3, point = "TOP", dx = 0, dy = -4 }, -- (under: the map writes "Stratholme" over it)
        { wing = "ud",   label = "Undead", x = 3237.5, y = -4060.6, point = "BOTTOM", dx = 0, dy = 4 },
    } },
}

local points, generation = {}, 0

-- The doors on their zones' maps, each worked out once the game can say where the zone lies.
local function byMap()
    for _, place in ipairs(PLACES) do
        if not points[place.map] then
            local cont, north, west = QT.toWorld(place.map, 0, 0)
            local _, south, east = QT.toWorld(place.map, 100, 100)
            if cont and north and south and north ~= south and west ~= east then
                local list = {}
                for i, d in ipairs(place.doors) do
                    list[i] = { map = place.map, x = (west - d.y) / (west - east) * 100,
                        y = (north - d.x) / (north - south) * 100, door = d, place = place,
                        cont = cont, wx = d.x, wy = d.y }
                end
                points[place.map] = list
                generation = generation + 1
            end
        end
    end
    return points
end

local function showTip(f)
    local door, place = f.pin and f.pin.door, f.pin and f.pin.place
    if not (door and GameTooltip) then return end
    GameTooltip:SetOwner(f, "ANCHOR_RIGHT")
    GameTooltip:SetText(place.title .. ": " .. door.label)
    local route = ns.EasyTankRoutes and ns.EasyTankRoutes[place.instance]
    for _, wing in ipairs(route and route.wings or {}) do
        if wing.id == door.wing then
            for _, step in ipairs(wing.steps) do
                if step.kind == "boss" then GameTooltip:AddLine(step.name, 1, 1, 1) end
            end
        end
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
    local door, ui = pin.door, f.ui or 1
    ns.MapDot.set(f, SHARE, 0.35, 1, 0.45, 1) -- (the green of an instance's portal)
    f.text:SetFont(STANDARD_TEXT_FONT, 11 * ui, "OUTLINE")
    f.text:ClearAllPoints()
    f.text:SetPoint(door.point, f, "CENTER", door.dx * ui, door.dy * ui)
    f.text:SetText(door.label)
end

local layer = {
    on = function() return true end, miniOn = function() return true end, ref = "QuestTrackerProDoors",
    make = makeMark, set = setMark, above = 8,
    byMap = byMap, gen = function() return generation end,
}

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(self)
    ns.MapLayer.world(layer)
    local drawMini = ns.MapLayer.mini(layer)
    self:UnregisterAllEvents()
    for _, name in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }) do
        self:RegisterEvent(name)
    end
    self:SetScript("OnEvent", function() if drawMini then drawMini(true) end end)
    if drawMini then drawMini(true) end
end)
