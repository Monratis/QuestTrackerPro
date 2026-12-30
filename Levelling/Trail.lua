-- Quest Tracker Pro: the way the arrow leads (Arrow.lua) drawn on the maps - on the minimap, the walk ahead of the
-- player as a half-see-through line with a trail of dots; on the world map, the walk to the step (the same), a ride (its own colour, dashed) and on
-- through the next numbered steps (RouteMap.lua, fainter dashes), with the goal's name, distance and time at the top.
-- Alt + click on the world map: a waypoint there; Alt + right click: gone, the route leads again.
--
-- A way only guessed (path.straight: no real walk known): faint dashes on the world map, only the ring on the minimap.
--
-- Cost: nothing without a way. With one: the minimap's dots are placed again only when the player moved or turned or
-- the minimap zoomed (a few dozen dots, no new tables); the world map only while it shows, at most twice a
-- second and only when something changed.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError or not CreateFrame then return end

local sqrt, floor, min, max, sin, cos = math.sqrt, math.floor, math.min, math.max, math.sin, math.cos
local MEDIA = "Interface\\AddOns\\QuestTrackerPro\\Media\\"
local SOLID = "Interface\\Buttons\\WHITE8X8"
local SHADE = 0.75                      -- the dark underlay's alpha
local LINE_ALPHA = 0.5                  -- the walk's line under its dots
local RIDE_COLOR = { 0.4, 0.8, 1 }      -- a ship, zeppelin or lift leg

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

-- A leg one does not walk: a lift, the tram, a portal. The other links (bridges, tunnels) are walked like any road.
local function ridden(link)
    if type(link) ~= "string" then return link and true or false end
    local name = link:lower()
    return (name:find("lift", 1, true) or name:find("tram", 1, true) or name:find("portal", 1, true)) and true or false
end

-- The walk still ahead as dots: calls fn(x, y) every `step` yards, counted back from the way's end to the player
-- (px, py), so they stay where they are on the ground as the player walks. Lift and tram legs are left out.
-- wanted(ax, ay, bx, by): false skips a leg's dots (off the map).
local function beads(path, idx, px, py, step, fn, wanted)
    local carry = 0
    for i = #path, idx, -1 do
        local a = path[i]
        local bx, by, link = px, py, false
        if i > idx then
            local b = path[i - 1]
            bx, by, link = b.x, b.y, ridden(b.link)
        end
        if not (link or a.guess) then
            local len = sqrt((bx - a.x) ^ 2 + (by - a.y) ^ 2)
            if len > 0 then
                if not wanted or wanted(a.x, a.y, bx, by) then
                    for t = carry, len - 0.001, step do
                        fn(a.x + (bx - a.x) * t / len, a.y + (by - a.y) * t / len)
                    end
                end
                carry = (carry - len) % step
            end
        end
    end
end

-- The part of the segment inside the circle of radius r at (0, 0): t0, t1 along it; nil when outside.
local function inCircle(ax, ay, bx, by, r)
    local dx, dy = bx - ax, by - ay
    local a = dx * dx + dy * dy
    if a == 0 then return nil end
    local b = 2 * (ax * dx + ay * dy)
    local d = b * b - 4 * a * (ax * ax + ay * ay - r * r)
    if d <= 0 then return nil end
    d = sqrt(d)
    local t0, t1 = max(0, (-b - d) / (2 * a)), min(1, (-b + d) / (2 * a))
    if t0 < t1 then return t0, t1 end
end

-- The same for the square of half side h.
local function inSquare(ax, ay, bx, by, h)
    local t0, t1 = 0, 1
    local dx, dy = bx - ax, by - ay
    for side = 1, 4 do
        local p, q
        if side == 1 then p, q = -dx, ax + h
        elseif side == 2 then p, q = dx, h - ax
        elseif side == 3 then p, q = -dy, ay + h
        else p, q = dy, h - ay end
        if p == 0 then
            if q < 0 then return nil end
        elseif p < 0 then
            t0 = max(t0, q / p)
        else
            t1 = min(t1, q / p)
        end
    end
    if t0 < t1 then return t0, t1 end
end

---------------------------------------------------------------------------
-- The minimap: a line along the walk ahead
---------------------------------------------------------------------------
local OUTDOOR = { [0] = 466 + 2 / 3, 400, 333 + 1 / 3, 266 + 2 / 3, 200, 133 + 1 / 3 }
local INDOOR = { [0] = 300, 240, 180, 120, 80, 50 }
local MINI_DOT, MINI_RIM = 3, 5     -- pixels: a dot and its dark rim
local MINI_STEP = 9                 -- pixels from dot to dot
local MINI_LINE = 3                 -- pixels: the line's width
local MINI_GAP = 9                  -- pixels round the player's own arrow left free
local MINI_RING = 13                -- pixels: the mark at the way's end
local MINI_MAX = 70                 -- dots

local mini = {}
do
    local holder, ring
    local dots, usedDots = {}, 0
    local lines, used = {}, 0
    local lastPath, lastIdx, lastX, lastY, lastFacing, lastZoom, lastIndoors, lastColor
    local elapsed = 0
    local posBuf = {}
    -- per placing: the projection
    local k, half, sn, cs, rotate, square, ppx, ppy

    local function clear()
        for i = 1, usedDots do dots[i]:Hide() end
        for i = 1, used do lines[i]:Hide() end
        used, usedDots = 0, 0
        if ring then ring:Hide() end
    end

    local function dot(x, y, size, level, r, g, b, a)
        usedDots = usedDots + 1
        local d = dots[usedDots]
        if not d then
            d = holder:CreateTexture(nil, "OVERLAY")
            d:SetTexture(MEDIA .. "Dot")
            dots[usedDots] = d
        end
        d:SetDrawLayer("OVERLAY", level)
        d:SetSize(size, size)
        d:SetVertexColor(r, g, b, a)
        d:ClearAllPoints()
        d:SetPoint("CENTER", Minimap, "CENTER", x, y)
        d:Show()
    end

    local r, g, b_

    -- (world positions: x grows to the north, y to the west)
    local function screen(wx, wy)
        local dx, dy = (ppy - wy) * k, (wx - ppx) * k
        if rotate then dx, dy = dx * cs - dy * sn, dx * sn + dy * cs end
        return dx, dy
    end

    local function onMap(wx1, wy1, wx2, wy2)
        local ax, ay = screen(wx1, wy1)
        local bx, by = screen(wx2, wy2)
        if square then return inSquare(ax, ay, bx, by, half - 3) ~= nil end
        return inCircle(ax, ay, bx, by, half - 3) ~= nil
    end

    -- The walk's line: each leg cut to the minimap, the first one starting clear of the player's arrow.
    local function walk(path, idx, px, py)
        local ax, ay = px, py
        for i = idx, #path do
            local b = path[i]
            if not (b.guess or i > idx and ridden(path[i - 1].link)) and used < MINI_MAX then
                local x1, y1 = screen(ax, ay)
                local x2, y2 = screen(b.x, b.y)
                local t0, t1
                if square then t0, t1 = inSquare(x1, y1, x2, y2, half - 3)
                else t0, t1 = inCircle(x1, y1, x2, y2, half - 3) end
                if t0 and i == idx then
                    local len = sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2)
                    t0 = max(t0, MINI_GAP / len)
                end
                if t0 and t0 < t1 then
                    used = used + 1
                    local l = lines[used]
                    if not l then
                        l = holder:CreateLine(nil, "OVERLAY")
                        l:SetTexture(SOLID)
                        lines[used] = l
                    end
                    l:SetDrawLayer("OVERLAY", -6)
                    l:SetThickness(MINI_LINE)
                    l:SetVertexColor(r, g, b_, LINE_ALPHA)
                    l:SetStartPoint("CENTER", Minimap, x1 + (x2 - x1) * t0, y1 + (y2 - y1) * t0)
                    l:SetEndPoint("CENTER", Minimap, x1 + (x2 - x1) * t1, y1 + (y2 - y1) * t1)
                    l:Show()
                end
            end
            ax, ay = b.x, b.y
        end
    end

    local function bead(wx, wy)
        local x, y = screen(wx, wy)
        local edge = half - 3
        if square then
            if x < -edge or x > edge or y < -edge or y > edge then return end
        elseif x * x + y * y > edge * edge then
            return
        end
        if x * x + y * y < MINI_GAP * MINI_GAP or usedDots >= MINI_MAX * 2 then return end
        dot(x, y, MINI_RIM, -4, 0, 0, 0, SHADE)
        dot(x, y, MINI_DOT, -2, r, g, b_, 0.95)
    end

    function mini.update(force)
        local path, idx
        if on() and Minimap and Minimap:IsVisible() then
            path, idx = ns.Arrow.Path()
        end
        if not (path and idx and #path >= 2) then
            if usedDots > 0 or ring then clear() end
            lastPath = nil
            return
        end
        local p = QT.playerPos(posBuf)
        if not (p and p.cont and p.wx) then
            clear()
            return
        end
        local zoom = Minimap:GetZoom() or 0
        -- (not "probe() or IsIndoors()": the probe's "outdoors" is false and must stand)
        local indoors
        if ns.MapLayer and ns.MapLayer.minimapIndoors then
            indoors = ns.MapLayer.minimapIndoors()
        else
            indoors = IsIndoors and IsIndoors() and true or false
        end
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
        r, g, b_ = c[1], c[2], c[3]
        clear()
        if not path.straight then
            -- (meeting the path smoothly from where the player really is, not via the next corner)
            local vp, vi = ns.Arrow.Lead and ns.Arrow.Lead(p.wx, p.wy), 1
            if not vp then vp, vi = path, idx end
            walk(vp, vi, p.wx, p.wy)
            beads(vp, vi, p.wx, p.wy, MINI_STEP / k, bead, onMap)
        end
        -- The way's end, once it is on the minimap.
        local goal = path[#path]
        local gx, gy = screen(goal.x, goal.y)
        local inside
        if square then
            inside = gx >= -half and gx <= half and gy >= -half and gy <= half
        else
            inside = gx * gx + gy * gy <= (half - 4) ^ 2
        end
        if inside and gx * gx + gy * gy > MINI_GAP * MINI_GAP then
            if not ring then
                ring = holder:CreateTexture(nil, "OVERLAY")
                ring:SetTexture(MEDIA .. "Ring")
                ring:SetSize(MINI_RING, MINI_RING)
            end
            ring:SetVertexColor(r, g, b_, 1)
            ring:ClearAllPoints()
            ring:SetPoint("CENTER", Minimap, "CENTER", gx, gy)
            ring:Show()
        end
    end

    local ticker = CreateFrame("Frame")
    ticker:SetScript("OnUpdate", perfed("trail", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 0.05 then return end
        elapsed = 0
        mini.update(false)
    end))
end

---------------------------------------------------------------------------
-- The world map: a line to the step, then dashes on through the next steps
---------------------------------------------------------------------------
local DOT, RIM = 3.5, 5.5       -- UI units: the walk's dots and their dark rim
local STEP = 10                 -- UI units from dot to dot
local LINE_WIDTH = 3            -- UI units: the walk's line
local THICK_NEXT = 1.8
local EDGE = 2.2                -- UI units the underlay is wider than its line
local RING = 18
local MAP_MAX = 400             -- pieces or dots (each with its underlay)

local world = {}
do
    local map, canvas, layer, ring, label
    local lines, used = {}, 0
    local dots, usedDots = {}, 0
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

    local function line(level)
        used = used + 1
        local l = lines[used]
        if not l then
            l = layer:CreateLine(nil, "OVERLAY")
            l:SetTexture(SOLID)
            lines[used] = l
        end
        l:SetDrawLayer("OVERLAY", level)
        return l
    end

    local function dot(x, y, size, level, r, g, b, a)
        usedDots = usedDots + 1
        local d = dots[usedDots]
        if not d then
            d = layer:CreateTexture(nil, "OVERLAY")
            d:SetTexture(MEDIA .. "Dot")
            dots[usedDots] = d
        end
        d:SetDrawLayer("OVERLAY", level)
        d:SetSize(size, size)
        d:SetVertexColor(r, g, b, a)
        d:ClearAllPoints()
        d:SetPoint("CENTER", canvas, "TOPLEFT", x, -y)
        d:Show()
    end

    local function clear()
        for i = 1, used do lines[i]:Hide() end
        for i = 1, usedDots do dots[i]:Hide() end
        used, usedDots = 0, 0
        if ring then ring:Hide() end
    end

    -- Dashes from (ax, ay) to (bx, by), canvas pixels; dash and gap in pixels. edge: how much wider the dark
    -- underlay is.
    -- (ox, oy: where the clip box starts on the canvas; the points come relative to it)
    local function dashes(ax, ay, bx, by, dash, gap, thick, edge, r, g, b, a, w, h, ox, oy)
        ox, oy = ox or 0, oy or 0
        local dx, dy = bx - ax, by - ay
        local len = sqrt(dx * dx + dy * dy)
        if len < 0.5 then return end
        local ux, uy = dx / len, dy / len
        local t = 0
        while t < len and used < MAP_MAX * 2 do
            local e = min(t + dash, len)
            local x1, y1, x2, y2 = ax + ux * t, ay + uy * t, ax + ux * e, ay + uy * e
            -- (only what lies on the canvas)
            if not ((x1 < 0 and x2 < 0) or (y1 < 0 and y2 < 0) or (x1 > w and x2 > w) or (y1 > h and y2 > h)) then
                for pass = 1, 2 do
                    local under = pass == 1
                    local width = under and thick + edge or thick
                    local level = under and -4 or -2
                    local cr, cg, cb, ca = r, g, b, a
                    if under then cr, cg, cb, ca = 0, 0, 0, SHADE * a end
                    local l = line(level)
                    l:SetStartPoint("TOPLEFT", canvas, x1 + ox, -(y1 + oy))
                    l:SetEndPoint("TOPLEFT", canvas, x2 + ox, -(y2 + oy))
                    l:SetThickness(width)
                    l:SetVertexColor(cr, cg, cb, ca)
                    l:Show()
                end
            end
            t = t + dash + gap
        end
    end

    local function setLabel(text)
        if not text then
            if label then label:Hide() end
            return
        end
        if not label then
            local parent = map.ScrollContainer or map
            local holder = CreateFrame("Frame", nil, parent)
            holder:SetSize(1, 1)
            holder:SetPoint("TOP", parent, "TOP", 0, -14)
            holder:SetFrameStrata("HIGH")
            label = holder:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            label:SetPoint("CENTER")
            label:SetShadowOffset(1, -1)
            label:SetShadowColor(0, 0, 0, 1)
            local font = label.GetFont and label:GetFont()
            if font then label:SetFont(font, 14, "OUTLINE") end
        end
        label:SetText(text)
        label:Show()
    end

    local pinBuf = {}
    -- OpenMap's stitched world map (OpenMapAPI): the same trail over it, placed by its own projection.
    local function openMap()
        local api = _G.OpenMapAPI
        if not (api and api.IsStitched and api.CanvasFromWorldPos) then return nil end
        local ok, st = pcall(api.IsStitched)
        return ok and st and api or nil
    end

    -- World yards as a point (0..1) on the controller view's canvas: both are linear, so two corners of one zone
    -- give the whole continent.
    local function padProjection(api, here, zone, cont)
        local c0, x0, y0 = QT.toWorld(zone, 0, 0)
        local c1, x1, y1 = QT.toWorld(zone, 100, 100)
        if c0 ~= cont or c1 ~= cont or x0 == x1 or y0 == y1 then return end
        local function point(mx, my)
            local ok, u, v = pcall(api.WorldFromMap, zone, mx, my)
            if not (ok and u) then return end
            local ok2, px, py = pcall(api.MapFromWorld, here, u, v)
            if ok2 then return px, py end
        end
        local ax, ay = point(0, 0)
        local bx, by = point(1, 1)
        if not (ax and bx) then return end
        return function(wx, wy)
            return ax + (wy - y0) / (y1 - y0) * (bx - ax), ay + (wx - x0) / (x1 - x0) * (by - ay)
        end
    end

    function world.draw(force)
        if not (map and map:IsShown()) then return end
        setLabel(on() and ns.Arrow.Eta and ns.Arrow.Eta() or nil)
        local pad, surface, mapID, padView
        if ns.PadMap then pad, surface, mapID, padView = ns.PadMap() end
        if not pad then surface, mapID = map:GetCanvas(), map:GetMapID() end
        if surface ~= canvas then
            clear()
            drawnKey = nil
            canvas = surface
            layer:SetParent(canvas)
            layer:ClearAllPoints()
            layer:SetAllPoints(canvas)
            layer:SetFrameLevel(pad and canvas:GetFrameLevel() + 3 or ns.MapGround(map) + 3)
        end
        local om = not pad and openMap() or nil
        local path, idx, target, ride, cont
        if on() then path, idx, target, ride, cont = ns.Arrow.Path() end
        local p = path and QT.playerPos()
        local w, h = canvas:GetWidth(), canvas:GetHeight()
        -- proj(world x, world y) -> canvas pixels (nil where the map has no place for it); lo/hi: where dashes are
        -- drawn at all (the map's own rectangle; on OpenMap's map more, it shows past it)
        local proj, lo, hiW, hiH, viewKey
        if pad then
            local c = path and idx and p and p.wx and p.cont == cont and C_Map.GetBestMapForUnit("player")
            local at = c and padProjection(pad, mapID, c, cont)
            if at then
                proj = function(wx, wy)
                    local x, y = at(wx, wy)
                    return x * w, y * h
                end
                -- (the whole world: the view shows any part of it)
                lo, hiW, hiH = 0, 1, 1
                viewKey = padView
            end
        elseif om and path and p and p.wx and p.cont == cont then
            proj = function(wx, wy)
                local ok, x, y = pcall(om.CanvasFromWorldPos, cont, wx, wy)
                if ok and x and y then return x * w, y * h end
            end
            lo, hiW, hiH = -2, 3, 3
            local gok, u, v, z = pcall(om.GetView)
            viewKey = gok and ("%.4f:%.4f:%.3f"):format(u or 0, v or 0, z or 0) or ""
            local top = om.ArtTopLevel and om.ArtTopLevel()
            local want = math.max(ns.MapGround(map) + 3, (tonumber(top) or 0) + 1)
            if layer:GetFrameLevel() ~= want then layer:SetFrameLevel(want) end
        elseif not om then
            local c = mapID and cornersOf(mapID)
            if path and idx and c and p and p.wx and p.cont == c.cont and cont == c.cont then
                -- (world yards -> canvas pixels: x grows to the north, y to the west; the map's x is world y)
                local sx, sy = w / (c.y1 - c.y0), h / (c.x1 - c.x0)
                proj = function(wx, wy) return (wy - c.y0) * sx, (wx - c.x0) * sy end
                lo, hiW, hiH = 0, 1, 1
                viewKey = ""
            end
        end
        local here0x, here0y
        if proj then here0x, here0y = proj(p.wx, p.wy) end
        if not (proj and idx and here0x) then
            clear()
            drawnKey = nil
            return
        end
        local ui = UIParent:GetEffectiveScale() / canvas:GetEffectiveScale()
        local pinsGen = ns.Route and ns.Route.MapPins and select(2, ns.Route.MapPins()) or 0
        local key = table.concat({ mapID, tostring(path), idx, floor(p.wx / 4), floor(p.wy / 4),
            ("%.1f:%.1f:%.3f"):format(w, h, ui), pinsGen, tostring(target.key), tostring(ride), viewKey }, "|")
        if not force and key == drawnKey then return end
        drawnKey = key
        clear()
        local cw0, ch0, cw1, ch1 = lo * w, lo * h, hiW * w, hiH * h
        local function dash(ax, ay, bx, by, d, g, thick, r, gg, b, a)
            if ax and bx then
                dashes(ax - cw0, ay - ch0, bx - cw0, by - ch0, d, g, thick, EDGE * ui, r, gg, b, a, cw1 - cw0,
                    ch1 - ch0, cw0, ch0)
            end
        end
        local col = accent()
        -- The walk ahead: dots (their spacing in yards, from how the map scales them here).
        if not path.straight then
            -- (the line under the dots, cut to the box: scaled to a square of half side 1 to clip it)
            local mx, my, hx, hy = (cw0 + cw1) / 2, (ch0 + ch1) / 2, (cw1 - cw0) / 2, (ch1 - ch0) / 2
            local vp, vi = ns.Arrow.Lead and ns.Arrow.Lead(p.wx, p.wy), 1
            if not vp then vp, vi = path, idx end
            local ax, ay = here0x, here0y
            for i = vi, #vp do
                local bx, by = proj(vp[i].x, vp[i].y)
                if vp[i].guess then
                    -- (a leg only guessed: dashes, as for a whole way guessed)
                    dash(ax, ay, bx, by, 6 * ui, 6 * ui, THICK_NEXT * ui, col[1], col[2], col[3], 0.6)
                elseif ax and bx and not (i > vi and ridden(vp[i - 1].link)) and used < MAP_MAX then
                    local t0, t1 = inSquare((ax - mx) / hx, (ay - my) / hy, (bx - mx) / hx, (by - my) / hy, 1)
                    if t0 then
                        local l = line(-6)
                        l:SetStartPoint("TOPLEFT", canvas, ax + (bx - ax) * t0, -(ay + (by - ay) * t0))
                        l:SetEndPoint("TOPLEFT", canvas, ax + (bx - ax) * t1, -(ay + (by - ay) * t1))
                        l:SetThickness(LINE_WIDTH * ui)
                        l:SetVertexColor(col[1], col[2], col[3], LINE_ALPHA)
                        l:Show()
                    end
                end
                ax, ay = bx, by
            end
            local x1, y1 = proj(p.wx + 100, p.wy)
            local perYard = x1 and sqrt((x1 - here0x) ^ 2 + (y1 - here0y) ^ 2) / 100 or 0
            if perYard > 0 then
                beads(vp, vi, p.wx, p.wy, STEP * ui / perYard, function(wx, wy)
                    local x, y = proj(wx, wy)
                    if not x or x < cw0 or y < ch0 or x > cw1 or y > ch1 or usedDots >= MAP_MAX * 2 then return end
                    dot(x, y, RIM * ui, -4, 0, 0, 0, SHADE)
                    dot(x, y, DOT * ui, -2, col[1], col[2], col[3], 0.95)
                end)
            end
        else
            -- No walk known (a guess): a faint dashed line all the same, so the map shows which way to head.
            local ax, ay = here0x, here0y
            for i = idx, #path do
                local bx, by = proj(path[i].x, path[i].y)
                dash(ax, ay, bx, by, 6 * ui, 6 * ui, THICK_NEXT * ui, col[1], col[2], col[3], 0.6)
                if bx then ax, ay = bx, by end
            end
        end
        -- (a lift, the tram or a portal: not walked)
        for i = idx, #path - 1 do
            if ridden(path[i].link) then
                local ax, ay = proj(path[i].x, path[i].y)
                local bx, by = proj(path[i + 1].x, path[i + 1].y)
                dash(ax, ay, bx, by, 2 * ui, 4 * ui, THICK_NEXT * ui, RIDE_COLOR[1], RIDE_COLOR[2], RIDE_COLOR[3], 0.9)
            end
        end
        -- The first ride: a fainter dotted leg from the dock to where it lands (same continent).
        local from = path[#path]
        local aX, aY = proj(from.x, from.y)
        if ride and ride.to and ride.to.cont == cont and ride.to.x then
            local bX, bY = proj(ride.to.x, ride.to.y)
            dash(aX, aY, bX, bY, 4 * ui, 5 * ui, THICK_NEXT * ui, RIDE_COLOR[1], RIDE_COLOR[2], RIDE_COLOR[3], 0.9)
            aX, aY = bX, bY
        elseif target.x and target.cont == cont then
            aX, aY = proj(target.x, target.y)
        end
        -- A ring round the way's goal (a ride's far end, else the step's place).
        if aX then
            if not ring then
                ring = layer:CreateTexture(nil, "OVERLAY")
                ring:SetTexture(MEDIA .. "Ring")
            end
            ring:SetSize(RING * ui, RING * ui)
            ring:SetVertexColor(col[1], col[2], col[3], 1)
            ring:ClearAllPoints()
            ring:SetPoint("CENTER", canvas, "TOPLEFT", aX, -aY)
            ring:Show()
        end
        -- On through the next numbered steps (their order), fainter.
        if ns.Route and ns.Route.MapPins and not ride then
            wipe(pinBuf)
            local byMap = ns.Route.MapPins()
            for m, list in pairs(byMap) do
                for _, pin in ipairs(list) do
                    local cont2, wx, wy = QT.toWorld(m, pin.x, pin.y)
                    if cont2 == cont and wx then
                        pinBuf[#pinBuf + 1] = { step = pin.step, at = #pinBuf, x = wx, y = wy }
                    end
                end
            end
            table.sort(pinBuf, function(a, b)
                if a.step ~= b.step then return a.step < b.step end
                return a.at < b.at
            end)
            local started = false
            for _, pin in ipairs(pinBuf) do
                local near = target.x and (pin.x - target.x) ^ 2 + (pin.y - target.y) ^ 2 < 30 * 30
                if started then
                    local bX, bY = proj(pin.x, pin.y)
                    dash(aX, aY, bX, bY, 4 * ui, 5 * ui, THICK_NEXT * ui, col[1], col[2], col[3], 0.5)
                    if bX then aX, aY = bX, bY end
                elseif near then
                    started = true
                end
            end
        end
    end

    -- Alt + click: a waypoint there; Alt + right click: the one set by hand gone.
    local function click(_, button, x, y)
        if not (IsAltKeyDown and IsAltKeyDown()) or settings().waypointArrow == false or not ns.Arrow then
            return false
        end
        if button == "RightButton" then
            return ns.Arrow.ClearManual()
        end
        local mapID = map:GetMapID()
        local om = openMap()
        if om then
            local ok, mid, u, v = pcall(function()
                local wu, wv = om.CursorPosition()
                local m = om.MapAt(wu, wv)
                return m, om.MapFromWorld(m, wu, wv)
            end)
            if not (ok and mid and u) then return false end
            mapID, x, y = mid, u, v
        end
        if not (mapID and x and y) then return false end
        return ns.Arrow.Set(mapID, x * 100, y * 100) and true or false
    end

    function world.setup()
        map = _G.WorldMapFrame
        if not (map and map.GetCanvas and map.GetMapID) then return end
        canvas = map:GetCanvas()
        layer = CreateFrame("Frame", nil, canvas)
        layer:SetAllPoints(canvas)
        -- (under the route's medals and the givers: they sit some levels over the map art)
        layer:SetFrameLevel(ns.MapGround(map) + 3)
        local elapsed = 0
        local watch = CreateFrame("Frame", nil, map)
        local seenPad = false
        watch:SetScript("OnUpdate", perfed("trail watch", function(_, dt)
            elapsed = elapsed + dt
            -- (the controller view comes up and goes without any of the map's calls)
            local pad = ns.PadMap and ns.PadMap() and true or false
            if pad ~= seenPad then
                seenPad = pad
                elapsed = 1
            end
            if elapsed < 0.5 then return end
            elapsed = 0
            world.draw(false)
        end))
        map:HookScript("OnShow", function() world.draw(true) end)
        if map.AddCanvasClickHandler then map:AddCanvasClickHandler(click) end
        -- (a waypoint set, cleared or moved on: at once, not at the next half second)
        if ns.Arrow and ns.Arrow.OnState then
            ns.Arrow.OnState(function()
                if map:IsShown() then C_Timer.After(0, function() world.draw(true) end) end
            end)
        end
        -- (OpenMap's stitched map: drawn again as its view moves and when it turns on or off)
        local api = _G.OpenMapAPI
        if api and api.RegisterCallback then
            local owner = {}
            pcall(api.RegisterCallback, owner, "OpenMap_ViewChanged", function() world.draw(false) end)
            pcall(api.RegisterCallback, owner, "OpenMap_StitchedChanged", function() world.draw(true) end)
        end
        if map.OnMapChanged then hooksecurefunc(map, "OnMapChanged", function() world.draw(true) end) end
        if map.OnCanvasScaleChanged then
            hooksecurefunc(map, "OnCanvasScaleChanged", function() world.draw(false) end)
        end
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", perfed("trail events", function()
    local ok, err = pcall(world.setup)
    if not ok and ns.ReportError then ns.ReportError(err) end
end))

ns.Trail = {
    Refresh = function()
        mini.update(true)
        world.draw(true)
    end,
    _beads = beads, _inCircle = inCircle, _inSquare = inSquare, -- (tests)
}
