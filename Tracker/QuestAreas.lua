-- Quest Tracker Pro, tracker: Quest areas on the world map for the quest right-clicked in the tracker.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local dbError, settings = S.dbError, S.settings

---------------------------------------------------------------------------
-- Quest areas on the world map, for the quest right-clicked in the tracker only (until the map closes): a
-- see-through red circle over each place it is still done (worked out once per quest state and map, kept) (the turn-in once it is complete), and a red line along
-- the whole route of NPCs that walk around. Hovering one tells the quest and the objectives under the mouse.
---------------------------------------------------------------------------

function C.setupMapAreas()
    local map = _G.WorldMapFrame
    if not (map and map.GetCanvas and map.GetMapID) then return end
    local LINK = 0.07       -- points this close (share of the map width) are one area
    local PAD = 0.015       -- room around an area's outer points
    local MIN_R, MAX_R = 0.02, 0.16
    local RED = { 1, 0.15, 0.1 }
    local AREA_ALPHA = 0.35  -- the areas' opacity (Media\Area.tga: a light fill, a clear rim)
    local ROUTE = 0.008      -- a patrol route's width (share of the map width)
    local MAX_SEGMENTS = 3000
    local pool, used = {}, 0
    local lines, linesUsed = {}, 0
    local routes             -- the frame the patrol routes are drawn on
    -- What is drawn now: circles { x, y, r (canvas units), ... } and route segments { x, y, x2, y2, r (half
    -- the width), ... }, each with questID, title, label, turnin.
    local shown = {}
    local hasRoutes = false
    local pending
    local hover              -- the circle the mouse came in by: it alone keeps the tooltip up to date
    local routeTip           -- the tooltip is up for a route (not over a circle)
    local onPad              -- drawn on OpenMap's controller view (the map's own cursor position is not of it)

    -- How far the point (px, py) is from a circle's center or a route segment.
    local function distance(c, px, py)
        if not c.x2 then return math.sqrt((px - c.x) ^ 2 + (py - c.y) ^ 2) end
        local vx, vy = c.x2 - c.x, c.y2 - c.y
        local len = vx * vx + vy * vy
        local t = len > 0 and math.max(0, math.min(1, ((px - c.x) * vx + (py - c.y) * vy) / len)) or 0
        return math.sqrt((px - c.x - t * vx) ^ 2 + (py - c.y - t * vy) ^ 2)
    end

    -- The canvas drawn on now.
    local function canvasNow()
        if onPad then
            local pad, canvas = ns.PadMap()
            if pad then return canvas end
        end
        return map:GetCanvas()
    end

    -- The cursor on the canvas drawn on (0..1): the map's own, or the pad's on OpenMap's controller view.
    local function cursorOnCanvas()
        if not onPad then return map:GetNormalizedCursorPosition() end
        local pad, canvas = ns.PadMap()
        local x, y
        if pad then x, y = ns.PadCursor(map) end
        if not x then return end
        local left, top, scale = canvas:GetLeft(), canvas:GetTop(), canvas:GetEffectiveScale()
        local w, h = canvas:GetWidth(), canvas:GetHeight()
        if not (left and top and w > 0) then return end
        return (x / scale - left) / w, (top - y / scale) / h, x, y
    end

    -- Whether anything drawn is under the cursor.
    local function anyUnderCursor()
        local nx, ny = cursorOnCanvas()
        local canvas = canvasNow()
        local w, h = canvas:GetWidth(), canvas:GetHeight()
        if not (nx and w > 0) then return false end
        for _, c in ipairs(shown) do
            if distance(c, nx * w, ny * h) <= c.r then return true end
        end
        return false
    end

    local function tipUnderCursor(owner)
        local nx, ny, px, py = cursorOnCanvas()
        local canvas = canvasNow()
        local w, h = canvas:GetWidth(), canvas:GetHeight()
        if not (nx and w > 0) then return end
        if px then
            -- (by the pad's cursor: the mouse's is somewhere else)
            local s = UIParent:GetEffectiveScale()
            GameTooltip:SetOwner(owner, "ANCHOR_NONE")
            GameTooltip:ClearAllPoints()
            GameTooltip:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", px / s + 20, py / s + 20)
        else
            GameTooltip:SetOwner(owner, "ANCHOR_CURSOR")
        end
        local seen, any = {}, false
        for _, c in ipairs(shown) do
            if distance(c, nx * w, ny * h) <= c.r then
                if not seen[c.questID] then
                    seen[c.questID] = true
                    GameTooltip:AddLine(c.title, 1, 0.82, 0)
                end
                local key = c.questID .. ":" .. (c.label or "")
                if not seen[key] then
                    seen[key] = true
                    local text = c.turnin and L.QT_MAP_TURNIN:format(c.label or "?") or c.label
                    if text then GameTooltip:AddLine("  " .. text, 1, 1, 1) end
                end
                any = true
            end
        end
        if any then GameTooltip:Show() else GameTooltip:Hide() end
    end

    local function circle()
        local n = used + 1
        local f = pool[n]
        if not f then
            f = CreateFrame("Frame", nil, map:GetCanvas())
            f.tex = f:CreateTexture(nil, "BACKGROUND")
            f.tex:SetAllPoints()
            -- (a light fill and a clear rim: Media\Area.tga, white so the vertex colour tints it)
            f.tex:SetTexture("Interface\\AddOns\\QuestTrackerPro\\Media\\Area")
            -- Hover only: clicks go on to the map.
            if f.SetMouseClickEnabled then
                f:SetMouseClickEnabled(false)
                f:SetMouseMotionEnabled(true)
            else
                f:EnableMouse(true)
            end
            -- Circles overlap: what is under the mouse changes without a new OnEnter (watched only while hovered).
            local lastNx, lastNy
            local function follow(self)
                if hover ~= self then return end
                local nx, ny = cursorOnCanvas()
                if nx == lastNx and ny == lastNy then return end
                lastNx, lastNy = nx, ny
                tipUnderCursor(self)
            end
            f:SetScript("OnEnter", function(self)
                hover = self
                lastNx, lastNy = cursorOnCanvas()
                tipUnderCursor(self)
                self:SetScript("OnUpdate", follow)
            end)
            f:SetScript("OnLeave", function(self)
                self:SetScript("OnUpdate", nil)
                lastNx, lastNy = nil, nil
                if hover == self then hover = nil end
                if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
            end)
            pool[n] = f
        end
        used = n
        return f
    end

    -- The patrol routes' frame: over the map, never in the mouse's way. It shows the tooltip of a route under
    -- the mouse (a circle's own tooltip goes first).
    local function routeFrame()
        if routes then return routes end
        local canvas = map:GetCanvas()
        routes = CreateFrame("Frame", nil, canvas)
        routes:SetAllPoints(canvas)
        if routes.EnableMouse then routes:EnableMouse(false) end
        local lastNx, lastNy
        routes:SetScript("OnUpdate", perfed("quest area routes", function(self)
            -- (the pad's cursor enters no circle: on the controller view they are found from here too)
            if not (hasRoutes or onPad) or hover then
                routeTip = nil
                lastNx, lastNy = nil, nil
                return
            end
            local nx, ny = cursorOnCanvas()
            if not nx or (not onPad and not self:IsMouseOver()) then
                if routeTip then
                    routeTip = nil
                    if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
                end
                lastNx, lastNy = nil, nil
                return
            end
            if nx == lastNx and ny == lastNy then return end
            lastNx, lastNy = nx, ny
            if anyUnderCursor() then
                -- Another pin's tooltip (a quest icon) stays.
                -- (a mark's tooltip that took over from ours stays too)
                if (routeTip and GameTooltip:GetOwner() == self) or not GameTooltip:IsShown() then
                    routeTip = true
                    tipUnderCursor(self)
                end
            elseif routeTip then
                routeTip = nil
                if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
            end
        end))
        return routes
    end

    local function line()
        linesUsed = linesUsed + 1
        local l = lines[linesUsed]
        if not l then
            l = routeFrame():CreateLine(nil, "ARTWORK")
            l:SetColorTexture(RED[1], RED[2], RED[3], 1)
            lines[linesUsed] = l
        end
        return l
    end

    -- A point of a zone (0..1) on the map shown now (0..1 of its canvas, may lie past it), or nil.
    local function toShown(api, from, here, x, y)
        if from == here then return x, y end
        if api then
            local ok, u, v = pcall(api.WorldFromMap, from, x, y)
            if not (ok and u) then return end
            local ok2, mx, my = pcall(api.MapFromWorld, here, u, v)
            if ok2 and mx then return mx, my end
            return
        end
        -- Blizzard's map: a zone on its continent (or the other way round), through world positions.
        if not (C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos and CreateVector2D) then return end
        local ok, cont, world = pcall(C_Map.GetWorldPosFromMapPos, from, CreateVector2D(x, y))
        if not (ok and cont and world) then return end
        local ok2, _, pos = pcall(C_Map.GetMapPosFromWorldPos, cont, world, here)
        if not (ok2 and pos) then return end
        local px, py = pos:GetXY()
        if px < -0.05 or px > 1.05 or py < -0.05 or py > 1.05 then return end
        return px, py
    end

    -- One quest area's points in groups of nearby points, worked out on each point's own zone (0..1), then put
    -- on the map shown now: { x, y, r } in canvas units.
    local function clusters(pts, here, w, h, api)
        local groupsOf = {}
        for _, p in ipairs(pts) do
            if p.map and p.x and p.x >= 0 then
                local px, py = p.x / 100, p.y / 100
                local list = groupsOf[p.map]
                if not list then
                    list = {}
                    groupsOf[p.map] = list
                end
                local into
                for _, c in ipairs(list) do
                    local dx, dy = px - c.sx / c.n, py - c.sy / c.n
                    if dx * dx + dy * dy <= LINK * LINK then
                        into = c
                        break
                    end
                end
                if not into then
                    into = { sx = 0, sy = 0, n = 0, pts = {} }
                    list[#list + 1] = into
                end
                into.sx, into.sy, into.n = into.sx + px, into.sy + py, into.n + 1
                into.pts[#into.pts + 1] = { px, py }
            end
        end
        local out = {}
        for from, list in pairs(groupsOf) do
            for _, c in ipairs(list) do
                local cx, cy = c.sx / c.n, c.sy / c.n
                local r = 0
                for _, q in ipairs(c.pts) do
                    r = math.max(r, math.sqrt((q[1] - cx) ^ 2 + (q[2] - cy) ^ 2))
                end
                r = math.max(MIN_R, math.min(MAX_R, r + PAD))
                local x, y = toShown(api, from, here, cx, cy)
                local ex, ey = toShown(api, from, here, cx + r, cy)
                if not ex then ex, ey = toShown(api, from, here, cx - r, cy) end
                if x and ex then
                    local cr = math.sqrt(((ex - x) * w) ^ 2 + ((ey - y) * h) ^ 2)
                    -- Never smaller than a dot one can point at, whatever the zoom.
                    out[#out + 1] = { x = x * w, y = y * h, r = math.max(cr, 6) }
                end
            end
        end
        return out
    end

    local queue
    local retries = 0

    -- What is drawn now was worked out for this key: the same again (the settling redraws after the map opens,
    -- a quest log update that changed nothing for the quest) keeps it as it is.
    local drawnKey
    -- Worked out circles and route segments by key (the quest's areas and their place on a map are the same
    -- each time the map shows them): { circles, segments }. Kept for a few maps only.
    local layouts, layoutCount = {}, 0
    local LAYOUTS = 16

    local function clear()
        for i = 1, used do pool[i]:Hide() end
        for i = 1, linesUsed do lines[i]:Hide() end
        hover = nil
        used, linesUsed = 0, 0
        hasRoutes = false
        wipe(shown)
        drawnKey = nil
    end

    -- The quest whose areas are shown on the map: explicitly focused first, then the quest open in the map's
    -- details pane, then the player's picked / super-tracked quest.
    local function activeFocus()
        if C.mapFocus and C.mapFocus > 0 then return C.mapFocus, true end
        local qm = _G.QuestMapFrame
        local df = qm and qm.DetailsFrame
        if df and df.IsShown and df:IsShown() then
            local dq = df.questID
            if not (issecretvalue and issecretvalue(dq)) and type(dq) == "number" and dq > 0 then
                return dq, true
            end
        end
        if C.picked then
            local pq = C.picked()
            if type(pq) == "number" and pq > 0 and S.onQuest and S.onQuest(pq) then return pq, false end
        end
        local ST = C_SuperTrack
        if ST and ST.GetSuperTrackedQuestID then
            local sq = ST.GetSuperTrackedQuestID()
            if not (issecretvalue and issecretvalue(sq)) and type(sq) == "number" and sq > 0
                and S.onQuest and S.onQuest(sq) then
                return sq, false
            end
        end
        return nil, false
    end
    C.getMapFocus = function()
        local id = activeFocus()
        return id
    end

    -- The quest's state: its areas change only with it (in log or giver, objectives done, complete).
    local function questState(id)
        local inLog = S.onQuest and S.onQuest(id)
        if not inLog then return id .. ":g" end
        local s = { id, C_QuestLog.IsComplete(id) and "c" or "" }
        for _, obj in ipairs(C_QuestLog.GetQuestObjectives(id) or {}) do
            s[#s + 1] = obj.finished and "1" or "0"
        end
        return table.concat(s, ":")
    end

    local function layout(id, mapID, w, h, api)
        local ok, areas, complete = pcall(C.questAreas, id)
        local out = { circles = {}, segments = {}, complete = complete }
        if not (ok and areas) then return out end
        local width = math.max(4, ROUTE * w)
        out.width = width
        for _, a in ipairs(areas) do
            for _, c in ipairs(clusters(a.pts, mapID, w, h, api)) do
                c.label = a.label
                out.circles[#out.circles + 1] = c
            end
            -- Where its NPCs walk: the whole route, not just where they stand.
            -- (the controller view's canvas is the whole world: a route as wide as on the zone's own map)
            local path1 = onPad and a.paths and a.paths[1]
            if path1 then
                local x0 = toShown(api, path1.map, mapID, 0, 0)
                local x1 = toShown(api, path1.map, mapID, 1, 0)
                if x0 and x1 then out.width = math.max(1, ROUTE * math.abs(x1 - x0) * w) end
            end
            for _, path in ipairs(a.paths or {}) do
                local px, py
                for _, q in ipairs(path.pts) do
                    local x, y = toShown(api, path.map, mapID, q[1], q[2])
                    if x then x, y = x * w, y * h end
                    if x and px and #out.segments < MAX_SEGMENTS then
                        out.segments[#out.segments + 1] = { px, py, x, y, a.label }
                    end
                    px, py = x, y
                end
            end
        end
        return out
    end

    local function draw()
        pending = nil
        local focus, explicit = activeFocus()
        if dbError or not focus or not settings().mapAreas or not map:IsShown() then
            clear()
            return
        end
        local pad, canvas, mapID
        if ns.PadMap then pad, canvas, mapID = ns.PadMap() end
        if not pad then canvas, mapID = map:GetCanvas(), map:GetMapID() end
        onPad = pad and true or false
        local w, h = canvas:GetWidth(), canvas:GetHeight()
        if not mapID or w <= 0 then
            clear()
            -- The map is not laid out yet (just opened): again on the next frames.
            if retries < 40 then
                retries = retries + 1
                queue(0)
            end
            return
        end
        retries = 0
        local title
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            if info and not info.isHeader and info.questID == focus then title = info.title or ("#" .. focus) end
        end
        if not title and explicit and S.field and S.QDB then
            title = S.field(S.QDB.Quest, focus, "name") or ("#" .. focus)
        end
        if not title then
            clear()
            return
        end
        local api = pad or ns.StitchedMap()
        -- Over the map art: OpenMap's reaches up to its own level.
        local level = pad and canvas:GetFrameLevel() + 2 or ns.MapGround(map) + 2
        if api and api.ArtTopLevel then
            local ok, top = pcall(api.ArtTopLevel)
            if ok and type(top) == "number" then level = math.max(level, top + 1) end
        end
        local lkey = table.concat({ questState(focus), mapID, ("%.1f:%.1f"):format(w, h), api and "s" or "",
            pad and "p" or "" }, "|")
        local key = table.concat({ lkey, level, InCombatLockdown() and "c" or "" }, "|")
        if key == drawnKey then return end
        clear()
        drawnKey = key
        local lay = layouts[lkey]
        if not lay then
            if layoutCount >= LAYOUTS then
                wipe(layouts)
                layoutCount = 0
            end
            lay = layout(focus, mapID, w, h, api)
            -- (nothing found may be the quest data still loading: worked out again next time)
            if #lay.circles > 0 or #lay.segments > 0 then
                layouts[lkey] = lay
                layoutCount = layoutCount + 1
            end
        end
        local rf = routeFrame()
        if rf:GetParent() ~= canvas then
            rf:SetParent(canvas)
            rf:ClearAllPoints()
            rf:SetAllPoints(canvas)
        end
        if not InCombatLockdown() then rf:SetFrameLevel(level) end
        rf:SetAlpha(0.45)
        local complete = lay.complete
        for _, c in ipairs(lay.circles) do
            local f = circle()
            if f:GetParent() ~= canvas then f:SetParent(canvas) end
            f:ClearAllPoints()
            f:SetPoint("CENTER", canvas, "TOPLEFT", c.x, -c.y)
            f:SetSize(2 * c.r, 2 * c.r)
            -- (a frame level on the map cannot change in combat)
            if not InCombatLockdown() then f:SetFrameLevel(level) end
            f.tex:SetVertexColor(RED[1], RED[2], RED[3], AREA_ALPHA)
            f:Show()
            shown[#shown + 1] = { x = c.x, y = c.y, r = c.r, questID = focus, title = title, label = c.label,
                turnin = complete }
        end
        local width = lay.width
        for _, s in ipairs(lay.segments) do
            local l = line()
            l:SetStartPoint("TOPLEFT", canvas, s[1], -s[2])
            l:SetEndPoint("TOPLEFT", canvas, s[3], -s[4])
            l:SetThickness(width)
            l:Show()
            shown[#shown + 1] = { x = s[1], y = s[2], x2 = s[3], y2 = s[4], r = width / 2 + 2, questID = focus,
                title = title, label = s[5], turnin = complete }
            hasRoutes = true
        end
    end

    -- Many changes come at once (map change, quest log): draw once, a moment later.
    local drawToken = 0
    local safeDraw = ns.SafeDraw(draw, function() pending = nil end)
    queue = function(delay)
        if pending then return end
        pending = true
        local tok = drawToken
        C_Timer.After(delay or 0.05, function()
            if tok ~= drawToken then return end
            safeDraw()
        end)
    end
    -- (asked from outside: a new quest to show or a setting, always drawn again)
    C.redrawMapAreas = function()
        drawnKey = nil
        queue()
    end

    -- The map opened or shows another map: drawn at once, and again when its layout has settled (not waiting
    -- on queue's flag, so nothing in between swallows it).
    local function now()
        retries = 0
        safeDraw()
        local tok = drawToken
        for _, delay in ipairs({ 0.15, 0.6 }) do
            C_Timer.After(delay, function()
                if tok == drawToken and map:IsShown() then safeDraw() end
            end)
        end
    end
    if map.OnMapChanged then hooksecurefunc(map, "OnMapChanged", now) end
    map:HookScript("OnShow", now)
    map:HookScript("OnHide", function()
        C.mapFocus = nil
        drawToken = drawToken + 1
        pending = nil
        clear()
    end)
    -- OpenMap: its view moves the map underneath, or switches between its map and Blizzard's.
    local api = _G.OpenMapAPI
    if api and api.RegisterCallback then
        local owner = {}
        pcall(api.RegisterCallback, owner, "OpenMap_StitchedChanged", function()
            wipe(layouts)
            layoutCount = 0
            queue()
        end)
        pcall(api.RegisterCallback, owner, "OpenMap_ViewChanged", function() queue() end)
        -- (the controller view came up or went)
        pcall(api.RegisterCallback, owner, "OpenMap_Showing", function() queue() end)
    end
    local ev = CreateFrame("Frame")
    ev:RegisterEvent("QUEST_LOG_UPDATE")
    ev:RegisterEvent("SUPER_TRACKING_CHANGED")
    -- (drawn in combat at the map's default level: set right once it ends)
    ev:RegisterEvent("PLAYER_REGEN_ENABLED")
    ev:SetScript("OnEvent", perfed("quest area events", function()
        if map:IsShown() then queue() end
    end))
    -- Global Blizzard function hooks (taint-safe): selecting or closing a quest on the map redraws its areas.
    if hooksecurefunc then
        if type(_G.QuestMapFrame_ShowQuestDetails) == "function" then
            hooksecurefunc("QuestMapFrame_ShowQuestDetails", function()
                C.mapFocus = nil
                if map:IsShown() then C.redrawMapAreas() end
            end)
        end
        if type(_G.QuestMapFrame_CloseQuestDetails) == "function" then
            hooksecurefunc("QuestMapFrame_CloseQuestDetails", function()
                if map:IsShown() then queue() end
            end)
        end
    end
end

