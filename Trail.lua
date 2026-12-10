-- Quest Tracker Pro: the way the arrow leads (Arrow.lua) as a dotted trail - on the minimap, the walk ahead of the
-- player; on the world map, the walk to the step and, fainter, on through the next numbered steps (RouteMap.lua).
--
-- Cost: nothing without a way. With one: the minimap's dots are placed again only when the player moved or turned or
-- the minimap zoomed (a few dozen points, no new tables); the world map's dashes only while it shows, at most twice a
-- second and only when something changed.
local _, ns = ...
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError or not CreateFrame then return end

local sqrt, floor, min, max, sin, cos = math.sqrt, math.floor, math.min, math.max, math.sin, math.cos
local MEDIA = "Interface\\AddOns\\QuestTrackerPro\\Media\\"

local function settings() return QT.settings() end

local function accent()
    local c = ns.QT_Accent and ns.QT_Accent()
    return c or { 1, 0.82, 0 }
end

-- Shown at all: the trail on, the route's arrow showing, not in an instance, not taken by another addon's arrow.
local function on()
    local s = settings()
    if s.routeTrail == false or s.waypointArrow == false then return false end
    if IsInInstance and IsInInstance() then return false end
    if UnitOnTaxi and UnitOnTaxi("player") then return false end
    return ns.Arrow and ns.Arrow.Path and true or false
end

-- The yards from each point of a path to its end (rides and links count nothing), kept per path.
local restOf = setmetatable({}, { __mode = "k" })
local function restFor(path)
    local r = restOf[path]
    if r then return r end
    r = {}
    local n = #path
    r[n] = 0
    for i = n - 1, 1, -1 do
        local a, b = path[i], path[i + 1]
        r[i] = r[i + 1] + (a.link and 0 or sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2))
    end
    restOf[path] = r
    return r
end

-- Calls fn(x, y) at every point `step` yards apart along the way still ahead of the player (px, py): from the
-- player to path[idx], then on to the end. The points keep their place as the player walks (counted from the
-- way's end). Legs that start at a link (a lift, a tram) are skipped. Stops after `limit` yards or when fn says so.
local function alongWay(path, idx, px, py, step, limit, fn)
    local rest = restFor(path)
    local n = #path
    if idx > n then return end
    local ax, ay = px, py
    local aRest = rest[idx] + sqrt((px - path[idx].x) ^ 2 + (py - path[idx].y) ^ 2)
    local startRest = aRest
    local i = idx
    while i <= n do
        local b = path[i]
        local bRest = rest[i]
        local len = aRest - bRest
        local skip = i > idx and path[i - 1].link
        if len > 0 and not skip then
            -- the first mark on this leg: the multiple of `step` (from the end) just below aRest
            local d = floor(aRest / step) * step
            while d > bRest do
                if startRest - d > limit then return end
                local t = (aRest - d) / len
                if fn(ax + (b.x - ax) * t, ay + (b.y - ay) * t, startRest - d) then return end
                d = d - step
            end
        end
        ax, ay, aRest = b.x, b.y, bRest
        i = i + 1
    end
end

---------------------------------------------------------------------------
-- The minimap: dots on the walk ahead
---------------------------------------------------------------------------
local OUTDOOR = { [0] = 466 + 2 / 3, 400, 333 + 1 / 3, 266 + 2 / 3, 200, 133 + 1 / 3 }
local INDOOR = { [0] = 300, 240, 180, 120, 80, 50 }
local MINI_GAP = 9      -- pixels between dots
local MINI_DOT = 5      -- pixels
local MINI_MAX = 70

local mini = {}
do
    local holder, pool, shown = nil, {}, 0
    local lastPath, lastIdx, lastX, lastY, lastFacing, lastZoom, lastIndoors, lastColor
    local elapsed = 0
    local posBuf = {}
    -- per placing: the projection
    local k, half, sn, cs, rotate, square, ppx, ppy

    local function dot(i)
        local d = pool[i]
        if not d then
            d = holder:CreateTexture(nil, "OVERLAY", nil, -2)
            d:SetTexture(MEDIA .. "Dot")
            d:SetSize(MINI_DOT, MINI_DOT)
            d.edge = holder:CreateTexture(nil, "OVERLAY", nil, -3)
            d.edge:SetTexture(MEDIA .. "Dot")
            d.edge:SetSize(MINI_DOT + 2, MINI_DOT + 2)
            d.edge:SetPoint("CENTER", d, "CENTER")
            d.edge:SetVertexColor(0, 0, 0, 0.6)
            pool[i] = d
        end
        return d
    end

    local function hideFrom(i)
        for j = i, shown do
            pool[j]:Hide()
            pool[j].edge:Hide()
        end
        if i <= shown then shown = i - 1 end
    end

    local count
    local r, g, b
    local function place(wx, wy, ahead)
        -- (world positions: x grows to the north, y to the west)
        local dx, dy = (ppy - wy) * k, (wx - ppx) * k
        if rotate then dx, dy = dx * cs - dy * sn, dx * sn + dy * cs end
        local inside
        if square then
            inside = dx >= -half and dx <= half and dy >= -half and dy <= half
        else
            inside = dx * dx + dy * dy <= (half - 2) * (half - 2)
        end
        -- (not under the player's own arrow)
        if ahead * k < 9 then return false end
        if not inside then return true end
        count = count + 1
        if count > MINI_MAX then return true end
        local d = dot(count)
        d:ClearAllPoints()
        d:SetPoint("CENTER", Minimap, "CENTER", dx, dy)
        -- (further on, a little fainter)
        local a = max(0.45, 1 - ahead * k / (half * 2.2))
        d:SetVertexColor(r, g, b, a)
        d.edge:SetAlpha(a)
        d:Show()
        d.edge:Show()
        return false
    end

    function mini.update(force)
        local path, idx
        if on() and Minimap and Minimap:IsVisible() then
            path, idx = ns.Arrow.Path()
        end
        if not (path and idx and #path >= 2) then
            if shown > 0 then hideFrom(1) end
            lastPath = nil
            return
        end
        local p = QT.playerPos(posBuf)
        if not (p and p.cont and p.wx) then
            if shown > 0 then hideFrom(1) end
            return
        end
        local zoom = Minimap:GetZoom() or 0
        local indoors = IsIndoors and IsIndoors() and true or false
        rotate = GetCVar("rotateMinimap") == "1"
        local facing = (rotate and GetPlayerFacing and GetPlayerFacing()) or 0
        local c = accent()
        local color = c[1] * 1e6 + c[2] * 1e3 + c[3]
        if not force and path == lastPath and idx == lastIdx and p.wx == lastX and p.wy == lastY
            and facing == lastFacing and zoom == lastZoom and indoors == lastIndoors and color == lastColor then
            return
        end
        lastPath, lastIdx, lastX, lastY, lastFacing, lastZoom, lastIndoors, lastColor =
            path, idx, p.wx, p.wy, facing, zoom, indoors, color
        if not holder then
            holder = CreateFrame("Frame", nil, Minimap)
            holder:SetAllPoints(Minimap)
        end
        -- (under the marks of the givers and the route)
        holder:SetFrameLevel(Minimap:GetFrameLevel() + 1)
        local reach = (indoors and INDOOR[zoom] or OUTDOOR[zoom] or 466) / 2
        half = Minimap:GetWidth() / 2
        k = half / reach
        sn, cs = 0, 1
        if rotate then sn, cs = sin(-facing), cos(-facing) end
        square = GetMinimapShape and GetMinimapShape() == "SQUARE"
        ppx, ppy = p.wx, p.wy
        r, g, b = c[1], c[2], c[3]
        count = 0
        alongWay(path, idx, p.wx, p.wy, MINI_GAP / k, reach * 1.5, place)
        hideFrom(min(count, MINI_MAX) + 1)
        shown = max(shown, min(count, MINI_MAX))
    end

    local ticker = CreateFrame("Frame")
    ticker:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 0.05 then return end
        elapsed = 0
        mini.update(false)
    end)
end

---------------------------------------------------------------------------
-- The world map: dashes to the step, then on through the next steps
---------------------------------------------------------------------------
local DASH, GAP = 7, 5          -- UI units
local THICK, THICK_NEXT = 2.2, 1.6
local MAP_MAX = 400

local world = {}
do
    local map, canvas, layer
    local lines, used = {}, 0
    local drawnKey
    local corners = {} -- mapID -> { cont, x0, y0, x1, y1 } or false

    -- A map's corners in world yards: (0, 0) and (100, 100) (the client's maps are not turned).
    local function cornersOf(mapID)
        local c = corners[mapID]
        if c == nil then
            local cont, x0, y0 = QT.toWorld(mapID, 0, 0)
            local cont2, x1, y1 = QT.toWorld(mapID, 100, 100)
            if cont and cont2 == cont and x0 and x1 and x1 ~= x0 and y1 ~= y0 then
                c = { cont = cont, x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
            else
                c = false
            end
            corners[mapID] = c
        end
        return c or nil
    end

    local function line()
        used = used + 1
        local l = lines[used]
        if not l then
            l = layer:CreateLine(nil, "OVERLAY")
            l:SetTexture("Interface\\Buttons\\WHITE8X8")
            lines[used] = l
        end
        return l
    end

    local function clear()
        for i = 1, used do lines[i]:Hide() end
        used = 0
    end

    -- Dashes from (ax, ay) to (bx, by), canvas pixels; dash and gap in pixels.
    local function dashes(ax, ay, bx, by, dash, gap, thick, r, g, b, a, w, h)
        local dx, dy = bx - ax, by - ay
        local len = sqrt(dx * dx + dy * dy)
        if len < 1 then return end
        local ux, uy = dx / len, dy / len
        local t = 0
        while t < len and used < MAP_MAX do
            local e = min(t + dash, len)
            local x1, y1, x2, y2 = ax + ux * t, ay + uy * t, ax + ux * e, ay + uy * e
            -- (only what lies on the canvas)
            if not ((x1 < 0 and x2 < 0) or (y1 < 0 and y2 < 0) or (x1 > w and x2 > w) or (y1 > h and y2 > h)) then
                local l = line()
                l:SetStartPoint("TOPLEFT", canvas, x1, -y1)
                l:SetEndPoint("TOPLEFT", canvas, x2, -y2)
                l:SetThickness(thick)
                l:SetVertexColor(r, g, b, a)
                l:Show()
            end
            t = t + dash + gap
        end
    end

    local pinBuf = {}
    function world.draw(force)
        if not (map and map:IsShown()) then return end
        local mapID = map:GetMapID()
        local api = _G.OpenMapAPI
        local stitched = false
        if api and api.IsStitched then
            local ok, s = pcall(api.IsStitched)
            stitched = ok and s
        end
        local path, idx, target, ride, cont
        if on() and not stitched then path, idx, target, ride, cont = ns.Arrow.Path() end
        local c = mapID and cornersOf(mapID)
        local p = path and QT.playerPos()
        if not (path and idx and c and p and p.wx and p.cont == c.cont and cont == c.cont) then
            if used > 0 then clear() end
            drawnKey = nil
            return
        end
        local w, h = canvas:GetWidth(), canvas:GetHeight()
        local ui = UIParent:GetEffectiveScale() / canvas:GetEffectiveScale()
        local pinsGen = ns.Route and ns.Route.MapPins and select(2, ns.Route.MapPins()) or 0
        local key = table.concat({ mapID, tostring(path), idx, floor(p.wx / 4), floor(p.wy / 4),
            ("%.1f:%.1f:%.3f"):format(w, h, ui), pinsGen, tostring(target.key), tostring(ride) }, "|")
        if not force and key == drawnKey then return end
        drawnKey = key
        clear()
        -- world yards -> canvas pixels (x grows to the north, y to the west: the map's x is world y)
        local sx, sy = w / (c.y1 - c.y0), h / (c.x1 - c.x0)
        local function px(wy) return (wy - c.y0) * sx end
        local function py(wx) return (wx - c.x0) * sy end
        local col = accent()
        local dash, gap = DASH * ui, GAP * ui
        -- The walk ahead: one dash every (dash + gap) yards worth of pixels, kept in place as the player walks.
        local yardsPerPx = 1 / math.abs(sx)
        local step = (dash + gap) * yardsPerPx
        local rest = restFor(path)
        local total = rest[idx] + sqrt((p.wx - path[idx].x) ^ 2 + (p.wy - path[idx].y) ^ 2)
        step = max(step, total / (MAP_MAX * 0.7))
        local half = step * dash / (dash + gap)
        -- (each dash from a mark to half a step further along the way: drawn as short straight pieces)
        local marks = {}
        alongWay(path, idx, p.wx, p.wy, half, 1e9, function(x, y) marks[#marks + 1] = x marks[#marks + 1] = y end)
        for i = 1, #marks - 2, 4 do
            dashes(px(marks[i + 1]), py(marks[i]), px(marks[i + 3]), py(marks[i + 2]), 1e6, 0,
                THICK * ui, col[1], col[2], col[3], 0.95, w, h)
        end
        -- The first ride: a fainter dotted leg from the dock to where it lands (same continent).
        local from = path[#path]
        local aX, aY = px(from.y), py(from.x)
        if ride and ride.to and ride.to.cont == c.cont and ride.to.x then
            local bX, bY = px(ride.to.y), py(ride.to.x)
            dashes(aX, aY, bX, bY, 2 * ui, 4 * ui, THICK_NEXT * ui, col[1], col[2], col[3], 0.55, w, h)
            aX, aY = bX, bY
        elseif target.x and target.cont == c.cont then
            aX, aY = px(target.y), py(target.x)
        end
        -- On through the next numbered steps (their order), fainter.
        if ns.Route and ns.Route.MapPins and not ride then
            wipe(pinBuf)
            local byMap = ns.Route.MapPins()
            for m, list in pairs(byMap) do
                local mc = cornersOf(m)
                if mc and mc.cont == c.cont then
                    for _, pin in ipairs(list) do
                        local cont2, wx, wy = QT.toWorld(m, pin.x, pin.y)
                        if cont2 == c.cont and wx then
                            pinBuf[#pinBuf + 1] = { step = pin.step, x = wx, y = wy }
                        end
                    end
                end
            end
            table.sort(pinBuf, function(a, b) return a.step < b.step end)
            local started = false
            for _, pin in ipairs(pinBuf) do
                local near = target.x and (pin.x - target.x) ^ 2 + (pin.y - target.y) ^ 2 < 30 * 30
                if started then
                    local bX, bY = px(pin.y), py(pin.x)
                    dashes(aX, aY, bX, bY, 4 * ui, 5 * ui, THICK_NEXT * ui, col[1], col[2], col[3], 0.5, w, h)
                    aX, aY = bX, bY
                elseif near then
                    started = true
                end
            end
        end
    end

    function world.setup()
        map = _G.WorldMapFrame
        if not (map and map.GetCanvas and map.GetMapID) then return end
        canvas = map:GetCanvas()
        layer = CreateFrame("Frame", nil, canvas)
        layer:SetAllPoints(canvas)
        -- (under the route's medals and the givers: they sit some levels over the map art)
        layer:SetFrameLevel(canvas:GetFrameLevel() + 3)
        local elapsed = 0
        local watch = CreateFrame("Frame", nil, map)
        watch:SetScript("OnUpdate", function(_, dt)
            elapsed = elapsed + dt
            if elapsed < 0.5 then return end
            elapsed = 0
            world.draw(false)
        end)
        map:HookScript("OnShow", function() world.draw(true) end)
        if map.OnMapChanged then hooksecurefunc(map, "OnMapChanged", function() world.draw(true) end) end
        if map.OnCanvasScaleChanged then
            hooksecurefunc(map, "OnCanvasScaleChanged", function() world.draw(false) end)
        end
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function()
    local ok, err = pcall(world.setup)
    if not ok and ns.ReportError then ns.ReportError(err) end
end)

ns.Trail = {
    Refresh = function()
        mini.update(true)
        world.draw(true)
    end,
    _alongWay = alongWay, -- (tests)
}
