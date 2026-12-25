-- Quest Tracker Pro, tracker: waypoints, the focus on the map and the boss view.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, done, field, pointTo, toast = S.QDB, S.done, S.field, S.pointTo, S.toast
local zone = S.zone

-- The same on a uiMap (x, y in percent).
-- C.waypointQuest: the quest a waypoint is set for (set by the caller around the call, C.forQuest): the arrow drops it
-- once that quest moves on (an objective finished, complete, gone) and goes back to the route.
-- objective: the log index of the one objective it is for (optional). An error in fn goes to the error handler
-- with its own stack (/qb errors), and the context is put back as it was either way.
function C.forQuest(questID, fn, ...)
    local prevQ, prevO = C.waypointQuest, C.waypointObjective
    C.waypointQuest = questID
    local n, args = select("#", ...), { ... }
    xpcall(function() return fn(unpack(args, 1, n)) end, geterrorhandler())
    C.waypointQuest, C.waypointObjective = prevQ, prevO
end

function C.waypoint(mapID, x, y, title)
    if not (mapID and x and y and x >= 0 and y >= 0) then return end
    -- Our arrow along real paths (Arrow.lua), unless the player gave waypoints to TomTom ("Who does what"); TomTom
    -- too, unless they picked ours.
    local CF = ns.Conflicts
    local ours = ns.Arrow and not (CF and CF.Yields("waypointArrow")) and ns.Arrow.Set(mapID, x, y, title, C.waypointQuest,
        C.waypointQuest and C.waypointObjective)
    local tom = _G.TomTom
    if tom and tom.AddWaypoint and not (ours and CF and CF.Mine and CF.Mine("waypointArrow")) then
        tom:AddWaypoint(mapID, x / 100, y / 100, { title = title, from = L.QT_TITLE, crazy = true })
        -- Also the world map, on that zone, so the player sees where it is.
        if C_Map.OpenWorldMap and not InCombatLockdown() then pcall(C_Map.OpenWorldMap, mapID) end
        if C.mapBeacon then C.mapBeacon(mapID, x, y, title) end
        return
    end
    if C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates
        and (not C_Map.CanSetUserWaypointOnMap or C_Map.CanSetUserWaypointOnMap(mapID)) then
        C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x / 100, y / 100))
        if C_Map.OpenWorldMap and not InCombatLockdown() then pcall(C_Map.OpenWorldMap, mapID) end
        if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
        if C.mapBeacon then C.mapBeacon(mapID, x, y, title) end
        return
    end
    -- Neither TomTom nor the game's pin: open the map there and say the coordinates.
    if C_Map.OpenWorldMap and not InCombatLockdown() then pcall(C_Map.OpenWorldMap, mapID) end
    if C.mapBeacon then C.mapBeacon(mapID, x, y, title) end
    ns.say(L.QT_PIN_FALLBACK:format(title or "?", x, y))
end

-- Where a boss is: on the Dungeon Map when it knows the boss (a dungeon route), else a waypoint to the boss's spawn
-- in the open world. Used by the loot reminder (toast and chat link).
function C.showBoss(npcID, name)
    local ET = ns.EasyTank
    if ET and ET.ShowBoss and ET.ShowBoss(npcID, name) then return true end
    local spawns = npcID and field(QDB.Npc, npcID, "spawns")
    for area, coords in pairs(type(spawns) == "table" and spawns or {}) do
        local c = type(coords) == "table" and coords[1]
        if type(c) == "table" and type(c[1]) == "number" and c[1] >= 0 and type(c[2]) == "number" then
            pointTo(area, c[1], c[2], name)
            return true
        end
    end
    ns.say(L.QP_BOSS_UNKNOWN:format(name or "?"))
    return false
end
ns.QT_ShowBoss = function(npcID, name) return C.showBoss(npcID, name) end

-- The place C.waypoint was asked for is kept in memory (the "focus"): every time the world map shows, it draws a
-- gold beacon with the name there (pulsing for a few seconds after the map opens, then a steady dot), on Blizzard's
-- map and OpenMap's stitched one alike. The first time the map shows after the click it also zooms in on the place
-- (once: opening the map again later keeps the player's own view). Nothing waits on timers for the map: its own
-- OnShow and map changes draw it. The focus goes when the player gets there, after a while, or with a new click.
do
    local MEDIA = "Interface\\AddOns\\QuestTrackerPro\\Media\\"
    local PULSE = 8         -- seconds the rings pulse after the map opens
    local PERIOD = 1.3      -- seconds of one ring's growth
    local RINGS = 3
    local REACHED = 25      -- yards: this close, the place is reached and forgotten
    local KEEP = 15 * 60    -- seconds a focus is kept at most
    local GOLD = { 1, 0.82, 0.2 }
    local focus             -- { map, x, y (percent), title, at, zoom (still to do), u, v, where }
    local beacon, pulseFrom, hooked, ticker

    local function make(canvas)
        local f = CreateFrame("Frame", nil, canvas)
        f:SetSize(1, 1)
        if f.EnableMouse then f:EnableMouse(false) end
        f.rings = {}
        for i = 1, RINGS do
            local t = f:CreateTexture(nil, "OVERLAY")
            t:SetTexture(MEDIA .. "Area")
            t:SetPoint("CENTER")
            t:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 1)
            t:SetBlendMode("ADD")
            f.rings[i] = t
        end
        f.edge = f:CreateTexture(nil, "OVERLAY", nil, 1)
        f.edge:SetTexture(MEDIA .. "DotRing")
        f.edge:SetPoint("CENTER")
        f.edge:SetVertexColor(0, 0, 0, 0.9)
        f.dot = f:CreateTexture(nil, "OVERLAY", nil, 2)
        f.dot:SetTexture(MEDIA .. "Dot")
        f.dot:SetPoint("CENTER")
        f.dot:SetVertexColor(GOLD[1], GOLD[2], GOLD[3], 1)
        f.label = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        f.label:SetPoint("BOTTOM", f, "CENTER", 0, 14)
        f.label:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
        f.label:SetShadowColor(0, 0, 0, 1)
        f.label:SetShadowOffset(1, -1)
        return f
    end

    local function openMapStitched()
        local api = _G.OpenMapAPI
        if not (api and api.IsStitched) then return end
        local ok, on = pcall(api.IsStitched)
        if ok and on then return api end
    end

    -- Where the focus is on the map shown now (0..1 of its canvas), or nil. Kept per shown map (and stitched or
    -- not): a still map, or one only panned, costs no API call per frame.
    local function placeOnShown(map)
        local here = map:GetMapID()
        if not (focus and here) then return end
        local api = openMapStitched()
        local key = here .. (api and ":s" or "")
        local w = focus.where
        if w and w.key == key then return w.x, w.y end
        local fx, fy = focus.x / 100, focus.y / 100
        local px, py
        if api then
            if not focus.u and api.WorldFromMap then
                local ok, u, v = pcall(api.WorldFromMap, focus.map, fx, fy)
                if ok and u then focus.u, focus.v = u, v end
            end
            if focus.u and api.MapFromWorld then
                local ok, mx, my = pcall(api.MapFromWorld, here, focus.u, focus.v)
                if ok and mx then px, py = mx, my end
            end
        elseif here == focus.map then
            px, py = fx, fy
        elseif C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos and CreateVector2D then
            local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, focus.map, CreateVector2D(fx, fy))
            if ok and cont and world then
                local ok2, _, pos = pcall(C_Map.GetMapPosFromWorldPos, cont, world, here)
                if ok2 and pos then
                    local mx, my = pos:GetXY()
                    if mx >= 0 and mx <= 1 and my >= 0 and my <= 1 then px, py = mx, my end
                end
            end
        end
        -- (an answer of none is kept too: OpenMap not ready yet is asked again when the map shows next)
        focus.where = { key = key, x = px, y = py }
        return px, py
    end

    local function hideBeacon()
        if beacon then
            beacon:SetScript("OnUpdate", nil)
            beacon:Hide()
        end
    end

    local function clear()
        focus = nil
        hideBeacon()
        if ticker then
            ticker:Cancel()
            ticker = nil
        end
    end

    local function update(self)
        local map = _G.WorldMapFrame
        if not (focus and map and map:IsShown()) then return hideBeacon() end
        local canvas = map:GetCanvas()
        local w, h = canvas:GetWidth(), canvas:GetHeight()
        local cs = canvas:GetEffectiveScale()
        local nx, ny = placeOnShown(map)
        if not (nx and w > 0 and cs > 0) then
            self:SetAlpha(0)
            return
        end
        self:SetAlpha(1)
        -- (sized in UI units: the same on screen at any zoom)
        local ui = UIParent:GetEffectiveScale() / cs
        self:ClearAllPoints()
        self:SetPoint("CENTER", canvas, "TOPLEFT", nx * w, -ny * h)
        local t = GetTime() - (pulseFrom or 0)
        for i, r in ipairs(self.rings) do
            if t < PULSE then
                local p = ((t / PERIOD) + (i - 1) / RINGS) % 1
                local s = (14 + 70 * p) * ui
                r:SetSize(s, s)
                -- (the last second fades the rings out)
                r:SetAlpha((1 - p) * 0.9 * math.min(1, PULSE - t))
                r:Show()
            else
                r:Hide()
            end
        end
        local d = 14 * ui
        self.dot:SetSize(d, d)
        self.edge:SetSize(d + 3 * ui, d + 3 * ui)
        self.label:SetPoint("BOTTOM", self, "CENTER", 0, 12 * ui)
        -- (the font keeps its size on screen too)
        local fs = math.max(1, math.min(200, math.floor(15 * ui + 0.5)))
        if self.fontSize ~= fs then
            self.fontSize = fs
            local font, _, flags = GameFontNormalLarge:GetFont()
            self.label:SetFont(font, fs, (flags and flags ~= "") and flags or "OUTLINE")
        end
    end

    -- Zooms the map in on the focus: OpenMap's stitched map glides there (about a third of the zone across, never
    -- out from a closer view), Blizzard's own pans and zooms in.
    local function zoomIn(map)
        local fx, fy = focus.x / 100, focus.y / 100
        local api = openMapStitched()
        if api then
            if not (api.ShowWorld and api.WorldFromMap) then return end
            local ok1, u, v = pcall(api.WorldFromMap, focus.map, fx, fy)
            if not (ok1 and u) then return end
            local zoom
            local ok2, au, av = pcall(api.WorldFromMap, focus.map, 0, 0)
            local ok3, bu, bv = pcall(api.WorldFromMap, focus.map, 1, 1)
            if ok2 and ok3 and au and bu then
                local span = math.max(math.abs(bu - au), math.abs(bv - av))
                if span > 0 then zoom = 3 / span end
            end
            if api.GetView then
                local ok4, _, _, now = pcall(api.GetView)
                if ok4 and now and zoom and now > zoom then zoom = now end
            end
            pcall(api.ShowWorld, u, v, zoom)
            return
        end
        if map:GetMapID() ~= focus.map then return end
        if map.PanAndZoomTo then
            pcall(map.PanAndZoomTo, map, fx, fy)
        elseif map.ScrollContainer and map.ScrollContainer.SetPanTarget then
            local sc = map.ScrollContainer
            pcall(sc.SetPanTarget, sc, fx, fy)
            if sc.SetZoomTarget and sc.GetScaleForMaxZoom then
                local ok, z = pcall(sc.GetScaleForMaxZoom, sc)
                if ok and z then pcall(sc.SetZoomTarget, sc, z) end
            end
        end
    end

    -- Draws the focus on the map shown now. opened: the map has just come up (the rings pulse again).
    local function show(opened)
        local map = _G.WorldMapFrame
        if not (focus and map and map:IsShown()) then return end
        if GetTime() - focus.at > KEEP then return clear() end
        if not beacon then beacon = make(map:GetCanvas()) end
        local level = ns.MapGround(map) + 50
        local api = _G.OpenMapAPI
        if api and api.ArtTopLevel then
            local ok, top = pcall(api.ArtTopLevel)
            if ok and type(top) == "number" then level = math.max(level, top + 50) end
        end
        if not InCombatLockdown() then beacon:SetFrameLevel(math.min(level, 9000)) end
        beacon.label:SetText(focus.title or "")
        if opened or not pulseFrom then pulseFrom = GetTime() end
        if opened then focus.where = nil end
        beacon:Show()
        beacon:SetScript("OnUpdate", perfed("waypoint beacon", update))
        if focus.zoom then
            -- (the map's own move to the zone it opened on comes in the next moments: the zoom follows it, then
            -- it is done for this focus)
            local mine = focus
            zoomIn(map)
            C_Timer.After(0.3, function()
                if focus == mine and map:IsShown() then zoomIn(map) end
            end)
            C_Timer.After(0.8, function()
                if focus == mine and map:IsShown() then
                    zoomIn(map)
                    mine.zoom = false
                end
            end)
        end
    end

    -- Reached: the player stands by the place (world positions, yards).
    local function check()
        if not focus then return clear() end
        if GetTime() - focus.at > KEEP then return clear() end
        if not (C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition and C_Map.GetWorldPosFromMapPos
            and CreateVector2D) then return end
        if not focus.world then
            local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, focus.map,
                CreateVector2D(focus.x / 100, focus.y / 100))
            if not (ok and cont and world) then return end
            focus.cont, focus.world = cont, world
        end
        local pm = C_Map.GetBestMapForUnit("player")
        local pos = pm and C_Map.GetPlayerMapPosition(pm, "player")
        if not pos then return end
        local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, pm, pos)
        if not (ok and cont == focus.cont and world) then return end
        local ax, ay = world:GetXY()
        local bx, by = focus.world:GetXY()
        if (ax - bx) ^ 2 + (ay - by) ^ 2 <= REACHED * REACHED then clear() end
    end

    local function hook(map)
        if hooked then return end
        hooked = true
        map:HookScript("OnShow", function() show(true) end)
        map:HookScript("OnHide", hideBeacon)
        if map.OnMapChanged then hooksecurefunc(map, "OnMapChanged", function() show(false) end) end
    end

    function C.mapBeacon(mapID, x, y, title)
        local map = _G.WorldMapFrame
        if not (map and map.GetCanvas and mapID and x and y) then return end
        hook(map)
        focus = { map = mapID, x = x, y = y, title = title, at = GetTime(), zoom = true }
        pulseFrom = nil
        if not ticker and C_Timer.NewTicker then ticker = C_Timer.NewTicker(1, perfed("waypoint check", check)) end
        -- (already open: drawn now; otherwise the map's OnShow does it)
        show(true)
    end
end
