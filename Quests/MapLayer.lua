-- Quest Tracker Pro: the map layers: marks on the world map (Blizzard's or OpenMap's stitched one) and on the minimap,
-- shared by the quest givers (QuestGivers.lua), the objectives, the party's quests, gathering nodes and the route.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError then return end

local PIN = 16              -- UI units: a mark on the world map
local MINI_PIN = 12         -- UI units: a mark on the minimap
local MIN_ZONE = 220        -- UI units: a zone shown smaller than this on the world map gets no marks
local MAX_MAP = 800         -- marks on the world map at most
local MINI_RANGE = 600      -- yards: givers this close are put on the minimap
local MINI_PER_FRAME = 20   -- marks made or placed in one frame
local MINI_MOVE = 150       -- yards walked before the minimap's set is chosen again

---------------------------------------------------------------------------
-- The world map
---------------------------------------------------------------------------

-- On OpenMap's controller view the pad's cursor is no mouse: the mark under it gets the mouse's enter and leave
-- (its tooltip) from here. One watcher for every layer, so only one mark is ever entered.
local layerMarks = {}       -- each world layer's function calling fn for every mark it shows
local REACH = 12            -- screen pixels from the cursor that a small mark counts as under it
local padHovered

local function padEnter(f)
    if f == padHovered then return end
    local was = padHovered
    padHovered = f
    local leave = was and was:GetScript("OnLeave")
    if leave then leave(was) end
    local enter = f and f:GetScript("OnEnter")
    if enter then enter(f) end
end

local function markAt(x, y)
    local best, bestD
    local function try(f)
        local cx, cy = f:GetCenter()
        if not (cx and f:IsVisible()) then return end
        local scale = f:GetEffectiveScale()
        local d = (cx * scale - x) ^ 2 + (cy * scale - y) ^ 2
        local reach = math.max(REACH, f:GetWidth() * scale / 2)
        if d <= reach * reach and (not bestD or d < bestD) then best, bestD = f, d end
    end
    for _, each in ipairs(layerMarks) do each(try) end
    return best
end

local hoverWatch
local function watchPadHover(map)
    if hoverWatch then return end
    hoverWatch = CreateFrame("Frame", nil, map)
    local elapsed = 0
    hoverWatch:SetScript("OnUpdate", perfed("map marks pad cursor", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 0.05 then return end
        elapsed = 0
        local x, y
        if ns.PadMap and ns.PadMap() then x, y = ns.PadCursor(map) end
        padEnter(x and markAt(x, y) or nil)
    end))
    -- (the map closed: the watcher stops with it)
    hoverWatch:SetScript("OnHide", function() padEnter(nil) end)
end

-- A layer of marks (the quest givers here, the party's quests in PartyMap.lua): on() - drawn at all, byMap() -
-- { [uiMapID] = { { map, x, y (percent), ... } } }, gen() - goes up with every new set, make(parent) - a new mark,
-- set(mark, point) - shows the point on it, above - frame levels over the map art; menu - the switch in OpenMap's
-- menu (optional). Returns the function that draws it again (a moment later).
local function setupWorldMap(layer)
    local map = _G.WorldMapFrame
    if not (map and map.GetCanvas and map.GetMapID) then return end
    local makeMark, setMark = layer.make, layer.set
    local pool, used = {}, 0
    local pending
    local corners               -- the zones' corners on the stitched map shown (see draw)

    -- A point of a zone (0..1) on the map shown now (0..1 of its canvas, may lie past it), or nil.
    local function toShown(api, from, here, x, y)
        if from == here then return x, y end
        if not api then return end
        local ok, u, v = pcall(api.WorldFromMap, from, x, y)
        if not (ok and u) then return end
        local ok2, mx, my = pcall(api.MapFromWorld, here, u, v)
        if ok2 and mx then return mx, my end
    end

    -- The part of the canvas the map's window shows (0..1 of the canvas), a little past its edges.
    -- When in doubt the whole canvas: a mark too many is drawn off-screen, never one too few on it.
    local function inView(canvas, w, h, api, view)
        local sc = view and (canvas.GetParent and canvas:GetParent()) or map.ScrollContainer
        -- Blizzard's map zoomed out shows the whole canvas (its window's place may not be laid out yet).
        if not api and sc and sc.IsZoomedOut and sc:IsZoomedOut() then return -0.05, -0.05, 1.05, 1.05 end
        local cl, ct = canvas:GetLeft(), canvas:GetTop()
        local l, r, t, b
        if sc then l, r, t, b = sc:GetLeft(), sc:GetRight(), sc:GetTop(), sc:GetBottom() end
        if not (cl and ct and l and r and t and b) or r - l < 1 or t - b < 1 then return -0.05, -0.05, 1.05, 1.05 end
        local cs, ss = canvas:GetEffectiveScale(), sc:GetEffectiveScale()
        if not (cs and cs > 0 and ss and ss > 0) then return -0.05, -0.05, 1.05, 1.05 end
        local mx, my = 0.02, 0.02
        local x0, y0 = (l * ss / cs - cl) / w - mx, (ct - t * ss / cs) / h - my
        local x1, y1 = (r * ss / cs - cl) / w + mx, (ct - b * ss / cs) / h + my
        -- (a view that cannot be: a layout not done yet)
        if not (x1 - x0 > 0.01 and y1 - y0 > 0.01) then return -0.05, -0.05, 1.05, 1.05 end
        return x0, y0, x1, y1
    end

    -- The canvas the marks go on: OpenMap's controller view's while that shows, else the map's.
    local function surface()
        local pad, canvas, mapID, view
        if ns.PadMap then pad, canvas, mapID, view = ns.PadMap() end
        if pad then return canvas, mapID, pad, view end
        return map:GetCanvas(), map:GetMapID(), ns.StitchedMap(), nil
    end

    local function mark(canvas)
        used = used + 1
        local f = pool[used]
        if not f then
            f = makeMark(canvas)
            f.surface = canvas
            pool[used] = f
        elseif f.surface ~= canvas then
            f:SetParent(canvas)
            f.surface = canvas
        end
        return f
    end

    layerMarks[#layerMarks + 1] = function(fn)
        for i = 1, used do fn(pool[i]) end
    end
    watchPadHover(map)

    local queue
    local retries = 0
    local openMapRetries = 0

    -- What the shown marks were drawn for: the same again (the settling redraws after the map opens, an event
    -- that changed nothing, the map opened again as it was) keeps them as they are.
    local drawnKey
    local drawnUi -- canvas units of one UI unit when the marks were sized

    local function draw()
        pending = nil
        if not (layer.on() and map:IsShown()) then
            for i = 1, used do pool[i]:Hide() end
            used = 0
            drawnKey = nil
            return
        end
        local byMap, generation = layer.byMap(), layer.gen()
        local canvas, mapID, api, view = surface()
        local w, h = canvas:GetWidth(), canvas:GetHeight()
        if not mapID or w <= 0 or h <= 0 then
            for i = 1, used do pool[i]:Hide() end
            used = 0
            drawnKey = nil
            -- The map is not laid out yet (just opened): again on the next frames, never given up on at once.
            if retries < 40 then
                retries = retries + 1
                queue(0)
            end
            return
        end
        retries = 0
        local ui = UIParent:GetEffectiveScale() / canvas:GetEffectiveScale() -- canvas units of one UI unit
        local size = PIN * ui
        drawnUi = ui
        -- (over Blizzard's map art; the controller view has none of it, and its cursor is just over its own)
        local level = view and canvas:GetFrameLevel() + 2 or ns.MapGround(map) + 2
        local hasArtTop = not (api and api.ArtTopLevel)
        if api and api.ArtTopLevel then
            local ok, top = pcall(api.ArtTopLevel)
            if ok and type(top) == "number" then
                level = math.max(level, top + 1)
                hasArtTop = true
            end
        end
        level = level + (layer.above or 4) -- over the red quest areas
        local x0, y0, x1, y1 = inView(canvas, w, h, api, view)
        local kind = view and "p" or (api and "s" or "b")
        local key = table.concat({ mapID, generation, ("%.1f:%.1f:%.3f"):format(w, h, size),
            ("%.3f:%.3f:%.3f:%.3f"):format(x0, y0, x1, y1), kind, level,
            InCombatLockdown() and "c" or "", tostring(byMap), hasArtTop and "t" or "" }, "|")
        if key == drawnKey then return end
        drawnKey = key
        for i = 1, used do pool[i]:Hide() end
        used = 0
        -- A layer of small dots (layer.gap, UI units) never piles them up: a mark that would touch one already
        -- placed joins it (one dot whose tooltip names them all), so a zone seen from afar shows separate dots,
        -- not heaps of overlapping colours.
        local gap = layer.gap and layer.gap * ui
        local grid = gap and {}
        local function put(p, x, y)
            -- (p.plain: a place OpenMap's own map marks itself, so ours stays off it)
            if api and p.plain then return end
            -- (solo marks - turn-in "?" - are never dropped behind objective dots hitting MAX_MAP)
            if (not p.solo and used >= MAX_MAP) or x < x0 or x > x1 or y < y0 or y > y1 then return end
            local px, py = x * w, y * h
            -- (a solo mark - a turn-in among objective dots - never joins a dot, nor takes one in)
            if grid and not p.solo then
                local cx, cy = math.floor(px / gap), math.floor(py / gap)
                for i = cx - 1, cx + 1 do
                    for j = cy - 1, cy + 1 do
                        local cell = grid[i .. ":" .. j]
                        for _, o in ipairs(cell or {}) do
                            if (o.px - px) ^ 2 + (o.py - py) ^ 2 < gap * gap then
                                local m = o.f.pin
                                -- (the first join copies the mark's own pin: the layer's data stays as it is)
                                if m == o.p then
                                    m = { map = m.map, x = m.x, y = m.y, kind = m.kind, entries = {} }
                                    for k, e in ipairs(o.p.entries) do m.entries[k] = e end
                                    o.f.pin = m
                                end
                                for _, e in ipairs(p.entries or {}) do
                                    local dup = false
                                    for _, have in ipairs(m.entries) do
                                        if have.questID == e.questID and have.label == e.label
                                            and have.name == e.name then
                                            dup = true
                                            break
                                        end
                                    end
                                    if not dup then m.entries[#m.entries + 1] = e end
                                end
                                return
                            end
                        end
                    end
                end
            end
            local f = mark(canvas)
            f:ClearAllPoints()
            f:SetPoint("CENTER", canvas, "TOPLEFT", px, -py)
            f:SetSize(size, size)
            f.ui = ui
            setMark(f, p)
            -- (a frame level on the map cannot change in combat; p.raise / solo: over the layer's other marks)
            -- (the controller view's canvas is OpenMap's own frame, not Blizzard's map)
            if view or not InCombatLockdown() then f:SetFrameLevel(level + (p.raise or (p.solo and 2 or 0))) end
            f:Show()
            if grid and not p.solo then
                local k = math.floor(px / gap) .. ":" .. math.floor(py / gap)
                local cell = grid[k]
                if not cell then
                    cell = {}
                    grid[k] = cell
                end
                cell[#cell + 1] = { px = px, py = py, f = f, p = p }
            end
        end
        local missingArt = not hasArtTop
        local missingZones = false
        if api then
            -- Where a zone lies on the stitched map does not change while its view moves: worked out once per
            -- shown map, view kind and set of givers, not on every step of a drag.
            if not (corners and corners.map == mapID and corners.gen == generation and corners.kind == kind) then
                corners = { map = mapID, gen = generation, kind = kind, zones = {} }
            end
            local deferred = {}
            for from, list in pairs(byMap) do
                local z = corners.zones[from]
                if z == nil then
                    local ax, ay = toShown(api, from, mapID, 0, 0)
                    local bx, by = toShown(api, from, mapID, 1, 1)
                    -- (only a found place is kept: OpenMap not ready yet is asked again on the next draw)
                    if ax and bx then
                        z = { ax, ay, bx, by }
                        corners.zones[from] = z
                    else
                        missingZones = true
                    end
                end
                -- The zone's corners on the view: out of sight, it has none. Regular marks wait until the zone
                -- is big enough to read (MIN_ZONE); solo marks (turn-in "?") always show in view (e.g. cities).
                if z and math.max(z[1], z[3]) >= x0 and math.min(z[1], z[3]) <= x1
                    and math.max(z[2], z[4]) >= y0 and math.min(z[2], z[4]) <= y1 then
                    local bigEnough = math.abs(z[3] - z[1]) * w / ui >= MIN_ZONE
                    for _, p in ipairs(list) do
                        if p.solo or bigEnough then
                            if p.shownOn ~= corners then
                                p.sx, p.sy = toShown(api, from, mapID, p.x / 100, p.y / 100)
                                p.shownOn = p.sx and corners or nil
                            end
                            if p.sx then
                                if p.solo then put(p, p.sx, p.sy)
                                else deferred[#deferred + 1] = p end
                            end
                        end
                    end
                end
            end
            for _, p in ipairs(deferred) do put(p, p.sx, p.sy) end
        else
            local deferred = {}
            for _, p in ipairs(byMap[mapID] or {}) do
                if p.solo then put(p, p.x / 100, p.y / 100)
                else deferred[#deferred + 1] = p end
            end
            for _, p in ipairs(deferred) do put(p, p.x / 100, p.y / 100) end
        end
        -- OpenMap may still be building its stitched art / zone rects on first open: retry shortly.
        if missingArt or missingZones then
            if openMapRetries < 40 then
                openMapRetries = openMapRetries + 1
                drawnKey = nil
                queue(0.15)
            end
        else
            openMapRetries = 0
        end
    end

    local safeDraw = ns.SafeDraw(draw, function() pending = nil end)
    safeDraw = perfed("world map marks", safeDraw)
    queue = function(delay)
        if pending then return end
        pending = true
        C_Timer.After(delay or 0.05, safeDraw)
    end
    -- The map opened or shows another map: drawn at once (not a frame without marks), and again a moment later
    -- (twice), when its layout (size, zoom, OpenMap's view) has settled. These follow-ups do not wait on queue's
    -- flag, so a retry or a drag in between never swallows them.
    local settleToken = 0
    local function settle(token)
        if token == settleToken and map:IsShown() then safeDraw() end
    end
    local function now()
        retries = 0
        openMapRetries = 0
        safeDraw()
        settleToken = settleToken + 1
        local token = settleToken
        C_Timer.After(0.15, function() settle(token) end)
        C_Timer.After(0.6, function() settle(token) end)
    end
    if map.OnMapChanged then hooksecurefunc(map, "OnMapChanged", now) end
    if map.OnCanvasScaleChanged then hooksecurefunc(map, "OnCanvasScaleChanged", function() queue() end) end
    if map.OnCanvasPanChanged then hooksecurefunc(map, "OnCanvasPanChanged", function() queue() end) end
    map:HookScript("OnShow", now)
    -- The marks keep one size on screen whatever the zoom: the canvas they sit on scales (zoom animations,
    -- OpenMap's own zoom) without always telling, so its scale is watched on every frame while the map shows
    -- and the marks are sized again at once when it moved. (A child of the map: it runs only while the map
    -- shows; a still map costs one scale read per frame. Only sizes change here: the full draw, which also
    -- picks the marks in view, waits for the map's own zoom and pan calls.)
    local keeper = CreateFrame("Frame", nil, map)
    local seenView
    keeper:SetScript("OnUpdate", perfed("map marks scale", function()
        -- (the controller view pans, zooms and comes up without any of the map's calls)
        local pad, padCanvas, _, view
        if ns.PadMap then pad, padCanvas, _, view = ns.PadMap() end
        if view ~= seenView then
            seenView = view
            queue()
        end
        if used == 0 or not drawnUi then return end
        local cs = (pad and padCanvas or map:GetCanvas()):GetEffectiveScale()
        if cs <= 0 then return end
        local ui = UIParent:GetEffectiveScale() / cs
        if math.abs(ui - drawnUi) <= drawnUi * 0.01 then return end
        drawnUi = ui
        local size = PIN * ui
        for i = 1, used do
            local f = pool[i]
            f:SetSize(size, size)
            f.ui = ui
            if f.pin then setMark(f, f.pin) end
        end
    end))
    -- Marks drawn in combat keep the map's default level (maybe under OpenMap's art): set right once it ends.
    local regen = CreateFrame("Frame")
    regen:RegisterEvent("PLAYER_REGEN_ENABLED")
    regen:SetScript("OnEvent", function()
        if map:IsShown() then queue() end
    end)
    local api = _G.OpenMapAPI
    if api and api.RegisterCallback then
        local owner = {}
        pcall(api.RegisterCallback, owner, "OpenMap_StitchedChanged", function()
            corners = nil
            drawnKey = nil
            retries = 0
            openMapRetries = 0
            queue()
        end)
        pcall(api.RegisterCallback, owner, "OpenMap_ViewChanged", function() queue() end)
        pcall(api.RegisterCallback, owner, "OpenMap_Showing", function()
            corners = nil
            drawnKey = nil
            retries = 0
            openMapRetries = 0
            queue()
        end)
    end
    -- A switch in OpenMap's menu (and on its map, when starred there).
    if layer.menu and api and api.RegisterMenuToggle then
        pcall(api.RegisterMenuToggle, "QuestTrackerPro", layer.menu)
    end
    -- (asked from outside: something changed that the key may not tell, so always drawn)
    return function(delay)
        drawnKey = nil
        queue(delay)
    end
end

---------------------------------------------------------------------------
-- The minimap
---------------------------------------------------------------------------

-- Is the minimap in its "indoor" scale? IsIndoors() is not the same thing (caves, some buildings, a zoom changed by
-- another addon), and a wrong guess scales every mark wrong, so they seem to slide about. Like HereBeDragons, ask the
-- minimap itself: with the two zoom CVars equal, nudge the zoom; if it does not take, the minimap is indoor-scaled.
local miniIndoor, miniIndoorZoom, miniProbing = false, nil, false
local function minimapIndoors()
    local zoom = Minimap:GetZoom() or 0
    if miniIndoorZoom == zoom then return miniIndoor end
    if miniProbing or not (GetCVar and Minimap.SetZoom) then return IsIndoors and IsIndoors() and true or false end
    miniProbing = true
    local ok = pcall(function()
        if GetCVar("minimapZoom") == GetCVar("minimapInsideZoom") then
            Minimap:SetZoom(zoom < 2 and zoom + 1 or zoom - 1)
        end
        miniIndoor = (tonumber(GetCVar("minimapZoom")) or 0) ~= (Minimap:GetZoom() or 0)
        Minimap:SetZoom(zoom)
    end)
    miniProbing = false
    if not ok then return IsIndoors and IsIndoors() and true or false end
    miniIndoorZoom = zoom
    return miniIndoor
end
-- (forgotten when the area changes, so the next look probes again)
do
    local ev = CreateFrame("Frame")
    for _, e in ipairs({ "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD",
        "MINIMAP_UPDATE_ZOOM" }) do
        pcall(ev.RegisterEvent, ev, e)
    end
    ev:SetScript("OnEvent", function(_, e)
        if not miniProbing then miniIndoorZoom = nil end
    end)
end

-- (the same layer; ref names its HereBeDragons icons, miniOn() says if it shows on the minimap)
local function setupMinimap(layer)
    local hbd
    if LibStub then
        for _, name in ipairs({ "HereBeDragons-Pins-2.0", "HereBeDragonsQuestie-Pins-2.0" }) do
            local ok, lib = pcall(LibStub, name, true)
            if ok and type(lib) == "table" and lib.AddMinimapIconMap and lib.RemoveAllMinimapIcons then
                hbd = lib
                break
            end
        end
    end
    local REF = layer.ref
    local makeMark, setMark, byMap, generation = layer.make, layer.set, nil, nil
    local pool, used = {}, 0
    local near = {}             -- the marks shown now (our own placing)
    local from, fromGen         -- where (and for which set) the shown marks were chosen
    local contOf = {}           -- uiMapID -> continent (false: none)

    local toWorld = QT.toWorld
    local function continent(mapID)
        local c = contOf[mapID]
        if c == nil then
            c = toWorld(mapID, 50, 50) or false
            contOf[mapID] = c
        end
        return c
    end

    local function mark()
        used = used + 1
        local f = pool[used]
        if not f then
            f = makeMark(Minimap)
            f:SetSize(MINI_PIN, MINI_PIN)
            f.ui = 1
            pool[used] = f
        end
        return f
    end

    local batch = 0             -- the set being made; a newer one (or clear) ends an older one
    local function clear()
        batch = batch + 1
        if hbd then pcall(hbd.RemoveAllMinimapIcons, hbd, REF) end
        for i = 1, used do pool[i]:Hide() end
        used = 0
        wipe(near)
    end

    -- Our own placing (no HereBeDragons): the minimap's reach in yards, by its zoom, indoors and out.
    local OUTDOOR = { [0] = 466 + 2 / 3, 400, 333 + 1 / 3, 266 + 2 / 3, 200, 133 + 1 / 3 }
    local INDOOR = { [0] = 300, 240, 180, 120, 80, 50 }
    local placer = CreateFrame("Frame")
    placer:Hide()
    local elapsed, nearGen = 0, 0
    local lastWx, lastWy, lastFacing, lastZoom, lastIndoors, lastNearGen
    local posBuf = {}
    placer:SetScript("OnUpdate", perfed("minimap marks", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 0.05 then return end
        elapsed = 0
        local p = QT.playerPos(posBuf)
        if not (p and p.cont) then
            for _, f in ipairs(near) do f:Hide() end
            lastNearGen = nil
            return
        end
        local zoom = Minimap:GetZoom() or 0
        local indoors = minimapIndoors()
        local rotate = GetCVar("rotateMinimap") == "1"
        local facing = (rotate and GetPlayerFacing and GetPlayerFacing()) or 0
        if lastNearGen == nearGen and p.wx == lastWx and p.wy == lastWy
            and facing == lastFacing and zoom == lastZoom and indoors == lastIndoors then
            return
        end
        lastNearGen, lastWx, lastWy, lastFacing, lastZoom, lastIndoors = nearGen, p.wx, p.wy, facing, zoom, indoors
        local reach = (indoors and INDOOR[zoom] or OUTDOOR[zoom] or 466) / 2
        local half = Minimap:GetWidth() / 2
        local k = half / reach
        local s, c = 0, 1
        if rotate then s, c = math.sin(-facing), math.cos(-facing) end
        local square = GetMinimapShape and GetMinimapShape() == "SQUARE"
        for _, f in ipairs(near) do
            local q = f.pin
            -- (world positions: x grows to the north, y to the west)
            local dx, dy = (p.wy - q.wy) * k, (q.wx - p.wx) * k
            if rotate then dx, dy = dx * c - dy * s, dx * s + dy * c end
            local inside
            if square then
                inside = math.abs(dx) <= half and math.abs(dy) <= half
            else
                inside = dx * dx + dy * dy <= half * half
            end
            if inside then
                f:ClearAllPoints()
                f:SetPoint("CENTER", Minimap, "CENTER", dx, dy)
                f:Show()
            else
                f:Hide()
            end
        end
    end))

    -- The givers around the player, chosen again after a walk or a new set.
    local function update(force)
        byMap, generation = layer.byMap(), layer.gen()
        if not layer.miniOn() then
            if used > 0 then clear() end
            from = nil
            placer:Hide()
            return
        end
        local p = QT.playerPos()
        if not (p and p.cont) then return end
        if not force and from and fromGen == generation and from.cont == p.cont
            and (p.wx - from.wx) ^ 2 + (p.wy - from.wy) ^ 2 < MINI_MOVE * MINI_MOVE then
            return
        end
        from, fromGen = p, generation
        clear()
        local r2 = MINI_RANGE * MINI_RANGE
        local found, away = {}, {}
        for mapID, list in pairs(byMap) do
            if continent(mapID) == p.cont then
                for _, q in ipairs(list) do
                    if q.cont == nil then
                        local cont, wx, wy = toWorld(q.map, q.x, q.y)
                        q.cont, q.wx, q.wy = cont or false, wx, wy
                    end
                    if not q.noMini and q.cont == p.cont and q.wx then
                        local d = (q.wx - p.wx) ^ 2 + (q.wy - p.wy) ^ 2
                        if d <= r2 then
                            found[#found + 1] = q
                            away[q] = d
                        end
                    end
                end
            end
        end
        -- A full quest log can ask for hundreds of marks, and making them all in one frame stops a slow computer
        -- for a moment: the nearest first, a few more each frame.
        table.sort(found, function(u, v) return away[u] < away[v] end)
        local token, i = batch, 0
        local function more()
            if token ~= batch then return end
            for _ = 1, MINI_PER_FRAME do
                i = i + 1
                local q = found[i]
                if not q then break end
                local f = mark()
                if hbd then f:SetSize(MINI_PIN, MINI_PIN) end
                setMark(f, q)
                if hbd then
                    pcall(hbd.AddMinimapIconMap, hbd, REF, f, q.map, q.x / 100, q.y / 100, false, false)
                else
                    f:Hide()
                    near[#near + 1] = f
                end
            end
            nearGen = nearGen + 1
            -- (our own placing runs only while there is a mark around to place)
            if hbd or #near == 0 then placer:Hide() else placer:Show() end
            if i < #found then C_Timer.After(0, more) end
        end
        more()
    end
    C_Timer.NewTicker(2, perfed("minimap marks choose", function() update(false) end))
    return update
end

-- For PartyMap.lua (the party's quests on the same maps).
ns.MapLayer = { world = setupWorldMap, mini = setupMinimap, minimapIndoors = minimapIndoors }

-- The small dots of ObjectiveMap.lua and PartyMap.lua: a flat fill in the mark's colour with a very gentle gradient
-- and a smooth edge, over a thin dark outline (Media\Dot*.tga, white so the vertex colour tints them).
local MEDIA = "Interface\\AddOns\\QuestTrackerPro\\Media\\"

ns.MapDot = {
    -- Builds the dot's textures on the mark f (centred).
    make = function(f)
        f.ring = f:CreateTexture(nil, "OVERLAY")
        f.ring:SetTexture(MEDIA .. "DotRing")
        f.ring:SetPoint("CENTER")
        f.ring:SetVertexColor(0, 0, 0, 0.45)
        f.dot = f:CreateTexture(nil, "OVERLAY", nil, 1)
        f.dot:SetTexture(MEDIA .. "Dot")
        f.dot:SetPoint("CENTER")
    end,
    -- share: the dot's share of the mark's size; r, g, b, a: its colour. Everything scales with the mark (f.ui:
    -- the parent's units of one UI unit, set by the layer), so a dot keeps one size on screen at every zoom - no
    -- floor or edge in the canvas's own units that would blow it up when the map zooms in.
    set = function(f, share, r, g, b, a)
        local u = f.ui or 1
        local w = f:GetWidth() or 0
        if w <= 0 then w = PIN * u end
        -- (both textures hold the same circle: the fill's edge sits inside the outline's)
        local d = math.max(4 * u, w * share) + 2 * u
        f.ring:SetSize(d, d)
        f.dot:SetSize(d, d)
        f.dot:SetVertexColor(r, g, b, a)
    end,
}
