-- Quest Tracker Pro: quest givers with a quest the player can take now, as a "!" over them on the world map
-- (Blizzard's, or OpenMap's stitched one) and on the minimap - the way Questie shows its available quests.
--
-- Which quests: the tracker's own rules (canTake in QuestTracker.lua, through ns.QT): race, class, level,
-- prerequisites, exclusive and breadcrumb quests, not done, not in the log, not on Questie's blacklist. Low-level
-- (grey) quests only when asked for. Givers are NPCs and objects (wanted posters); quests started by items are not
-- drawn (an item drops anywhere).
--
-- The world map: our own frames on the map's canvas (as the red quest areas, setupMapAreas), placed through
-- OpenMapAPI while OpenMap's stitched map shows. Not drawn for a zone that is shown too small to read (zoomed far
-- out on OpenMap's map).
-- The minimap: HereBeDragons-Pins when a copy is loaded (TomTom, Questie and others bring one): OpenMap_MiniMap
-- keeps those right on its painted map. Without one, our own frames on the Minimap.
local _, ns = ...
local L = ns.L
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError then return end

local QDB, field = QT.db, QT.field
local STEP = 300            -- quests checked per frame
local SPAWNS = 30           -- places drawn for one giver on one map
local PIN = 16              -- UI units: a mark on the world map
local MINI_PIN = 12         -- UI units: a mark on the minimap
local MIN_ZONE = 220        -- UI units: a zone shown smaller than this on the world map gets no marks
local MAX_MAP = 800         -- marks on the world map at most
local MINI_RANGE = 600      -- yards: givers this close are put on the minimap
local MINI_MOVE = 150       -- yards walked before the minimap's set is chosen again
local TIP_LINES = 10        -- quests named in a giver's tooltip, then "and n more"

local LOOK = {
    normal = { atlas = "QuestNormal", texture = "Interface\\GossipFrame\\AvailableQuestIcon" },
    rep = { atlas = "QuestDaily", texture = "Interface\\GossipFrame\\AvailableQuestIcon", tint = { 0.45, 0.75, 1 } },
    low = { atlas = "TrivialQuests", texture = "Interface\\GossipFrame\\AvailableQuestIcon", grey = true },
}

local function settings() return QT.settings() end

local function yields()
    return ns.Conflicts and ns.Conflicts.Yields and ns.Conflicts.Yields("givers") or false
end

local function mapOn()
    return settings().questGivers and not yields()
end

local function miniOn()
    return mapOn() and settings().questGiversMinimap
end

---------------------------------------------------------------------------
-- Who has a quest to give: byMap[uiMapID] = { { map, x, y (percent), giver }, ... }; a giver is
-- { kind (1 NPC, 2 object), id, name, quests = { { id, level, low, rep }, ... } }
---------------------------------------------------------------------------

local byMap = {}
local candidates            -- quest IDs with an NPC or object giver (read once)
local places = { {}, {} }   -- kind -> giver ID -> { { map, x, y }, ... }
local generation = 0        -- goes up with every new set of givers
local onChange              -- (the maps: draw again)

local function placesOf(kind, id)
    local cache = places[kind]
    local list = cache[id]
    if list then return list end
    list = {}
    local zone = QT.zone
    local spawns = field(kind == 1 and QDB.Npc or QDB.Object, id, "spawns")
    if type(spawns) == "table" then
        for area, coords in pairs(spawns) do
            local mapID = zone.areaToMap[area] or zone.areaToMap[QT.canon(area)]
            if mapID and mapID ~= 0 and type(coords) == "table" then
                local n = 0
                for _, c in ipairs(coords) do
                    if n >= SPAWNS then break end
                    if type(c) == "table" and type(c[1]) == "number" and c[1] >= 0 and type(c[2]) == "number" then
                        n = n + 1
                        list[#list + 1] = { map = mapID, x = c[1], y = c[2] }
                    end
                end
            end
        end
    end
    cache[id] = list
    return list
end

-- Grey for the player: levels below this give no experience worth the walk (Questie's rule).
local function greenRange()
    if C_QuestLog and C_QuestLog.GetTrivialRange then
        local ok, r = pcall(C_QuestLog.GetTrivialRange)
        if ok and type(r) == "number" then return r end
    end
    if GetQuestGreenRange then
        local ok, r = pcall(GetQuestGreenRange)
        if ok and type(r) == "number" then return r end
    end
    return 8
end

local function starters(id)
    local by = field(QDB.Quest, id, "startedBy")
    if type(by) ~= "table" then return nil end
    local npcs = type(by[1]) == "table" and next(by[1]) and by[1] or nil
    local objs = type(by[2]) == "table" and next(by[2]) and by[2] or nil
    if npcs or objs then return npcs, objs end
    return nil
end

local function work()
    QT.loadZones()
    local Q = QDB.Quest
    if not candidates then
        local list = {}
        local ids = Q.GetAllIds()
        for i = 1, #ids do
            if starters(ids[i]) then list[#list + 1] = ids[i] end
            if i % STEP == 0 then coroutine.yield() end
        end
        candidates = list
    end
    local level = UnitLevel("player") or 1
    local hidden = QT.hidden()
    local green = greenRange()
    local showLow = settings().questGiversLow
    local givers, result = {}, {}
    for i, id in ipairs(candidates) do
        if QT.canTake(id, level, hidden) then
            local qLevel = field(Q, id, "questLevel")
            local low = type(qLevel) == "number" and qLevel > 0 and level - qLevel > green
            if showLow or not low then
                local flags = field(Q, id, "specialFlags")
                local q = { id = id, level = qLevel, low = low, rep = type(flags) == "number" and flags % 2 == 1 }
                local npcs, objs = starters(id)
                for kind, list in pairs({ npcs or false, objs or false }) do
                    for _, gid in ipairs(list or {}) do
                        local key = kind .. ":" .. gid
                        local g = givers[key]
                        if not g then
                            g = { kind = kind, id = gid, quests = {} }
                            givers[key] = g
                            for _, p in ipairs(placesOf(kind, gid)) do
                                local onMap = result[p.map]
                                if not onMap then
                                    onMap = {}
                                    result[p.map] = onMap
                                end
                                onMap[#onMap + 1] = { map = p.map, x = p.x, y = p.y, giver = g }
                            end
                        end
                        g.quests[#g.quests + 1] = q
                    end
                end
            end
        end
        if i % STEP == 0 then coroutine.yield() end
    end
    byMap = result
    generation = generation + 1
end

local worker = CreateFrame("Frame")
worker:Hide()
local co, again

local function compute()
    if co then
        again = true
        return
    end
    if not mapOn() then
        if next(byMap) then
            byMap = {}
            generation = generation + 1
            if onChange then onChange() end
        end
        return
    end
    co = coroutine.create(work)
    worker:Show()
end

worker:SetScript("OnUpdate", function(self)
    local ok, err = coroutine.resume(co)
    if not ok then
        co = nil
        self:Hide()
        geterrorhandler()(err)
    elseif coroutine.status(co) == "dead" then
        co = nil
        self:Hide()
        if again then
            again = false
            compute()
        elseif onChange then
            onChange()
        end
    end
end)

-- Many quest events come at once (a turn-in, the next quest, the log): look again a moment later.
local soon
local function computeSoon(delay)
    if soon then return end
    soon = true
    C_Timer.After(delay or 0.5, function()
        soon = false
        compute()
    end)
end

---------------------------------------------------------------------------
-- A mark: its look and its tooltip (one for both maps)
---------------------------------------------------------------------------

local function giverName(g)
    if not g.name then
        g.name = field(g.kind == 1 and QDB.Npc or QDB.Object, g.id, "name") or ("#" .. g.id)
    end
    return g.name
end

-- normal over repeatable over grey: the best a giver has
local function lookOf(g)
    local best = "low"
    for _, q in ipairs(g.quests) do
        if not q.low and not q.rep then return LOOK.normal end
        if not q.low then best = "rep" end
    end
    return LOOK[best]
end

local function paint(tex, look)
    local ok = look.atlas and tex.SetAtlas and C_Texture and C_Texture.GetAtlasInfo
        and C_Texture.GetAtlasInfo(look.atlas) and pcall(tex.SetAtlas, tex, look.atlas)
    if ok then
        tex:SetDesaturated(false)
        tex:SetVertexColor(1, 1, 1)
        return
    end
    tex:SetTexture(look.texture)
    tex:SetTexCoord(0, 1, 0, 1)
    tex:SetDesaturated(look.grey and true or false)
    local t = look.tint
    if t then tex:SetVertexColor(t[1], t[2], t[3]) else tex:SetVertexColor(1, 1, 1) end
end

local function questName(id)
    return (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)) or field(QDB.Quest, id, "name")
        or ("#" .. id)
end

local function showTip(self)
    local g = self.pin and self.pin.giver
    if not g then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(giverName(g), 1, 1, 1)
    table.sort(g.quests, function(a, b)
        if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) > (b.level or 0) end
        return a.id < b.id
    end)
    for i, q in ipairs(g.quests) do
        if i > TIP_LINES then
            GameTooltip:AddLine(L.QG_MORE:format(#g.quests - TIP_LINES), 0.6, 0.6, 0.6)
            break
        end
        local r, gr, b = QT.difficultyRGB(q.level)
        local text = (type(q.level) == "number" and q.level > 0 and ("[%d] "):format(q.level) or "") .. questName(q.id)
        if q.rep then text = text .. " |cff73bfff(" .. L.QG_REPEAT .. ")|r" end
        GameTooltip:AddLine(text, r, gr, b)
    end
    GameTooltip:AddLine(L.QG_CLICK, 0.5, 0.5, 0.5)
    GameTooltip:Show()
end

local function hideTip(self)
    if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
end

local function click(self)
    local p = self.pin
    if p then QT.waypoint(p.map, p.x, p.y, giverName(p.giver)) end
end

local function makeMark(parent)
    local f = CreateFrame("Button", nil, parent)
    f.tex = f:CreateTexture(nil, "OVERLAY")
    f.tex:SetAllPoints()
    f:RegisterForClicks("LeftButtonUp")
    f:SetScript("OnEnter", showTip)
    f:SetScript("OnLeave", hideTip)
    f:SetScript("OnClick", click)
    return f
end

local function setMark(f, pin)
    f.pin = pin
    if f.look ~= lookOf(pin.giver) then
        f.look = lookOf(pin.giver)
        paint(f.tex, f.look)
    end
end

---------------------------------------------------------------------------
-- The world map
---------------------------------------------------------------------------

local drawMap -- (set up at login)

local function setupWorldMap()
    local map = _G.WorldMapFrame
    if not (map and map.GetCanvas and map.GetMapID) then return end
    local pool, used = {}, 0
    local pending

    -- OpenMap's stitched world map, when it shows (as setupMapAreas).
    local function stitched()
        local api = _G.OpenMapAPI
        if api and api.IsStitched and api.WorldFromMap and api.MapFromWorld then
            local ok, on = pcall(api.IsStitched)
            if ok and on then return api end
        end
    end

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
    local function inView(canvas, w, h)
        local sc = map.ScrollContainer
        local cl, ct = canvas:GetLeft(), canvas:GetTop()
        local l, r, t, b
        if sc then l, r, t, b = sc:GetLeft(), sc:GetRight(), sc:GetTop(), sc:GetBottom() end
        if not (cl and ct and l and r and t and b) then return -0.05, -0.05, 1.05, 1.05 end
        local cs, ss = canvas:GetEffectiveScale(), sc:GetEffectiveScale()
        local mx, my = 0.02, 0.02
        return (l * ss / cs - cl) / w - mx, (ct - t * ss / cs) / h - my,
            (r * ss / cs - cl) / w + mx, (ct - b * ss / cs) / h + my
    end

    local function mark()
        used = used + 1
        local f = pool[used]
        if not f then
            f = makeMark(map:GetCanvas())
            pool[used] = f
        end
        return f
    end

    local function draw()
        pending = nil
        for i = 1, used do pool[i]:Hide() end
        used = 0
        if not (mapOn() and map:IsShown()) then return end
        local mapID = map:GetMapID()
        local canvas = map:GetCanvas()
        local w, h = canvas:GetWidth(), canvas:GetHeight()
        if not mapID or w <= 0 or h <= 0 then return end
        local api = stitched()
        local ui = UIParent:GetEffectiveScale() / canvas:GetEffectiveScale() -- canvas units of one UI unit
        local size = PIN * ui
        local level = canvas:GetFrameLevel() + 2
        if api and api.ArtTopLevel then
            local ok, top = pcall(api.ArtTopLevel)
            if ok and type(top) == "number" then level = math.max(level, top + 1) end
        end
        level = level + 4 -- over the red quest areas
        local x0, y0, x1, y1 = inView(canvas, w, h)
        local function put(p, x, y)
            if used >= MAX_MAP or x < x0 or x > x1 or y < y0 or y > y1 then return end
            local f = mark()
            setMark(f, p)
            f:ClearAllPoints()
            f:SetPoint("CENTER", canvas, "TOPLEFT", x * w, -y * h)
            f:SetSize(size, size)
            -- (a frame level on the map cannot change in combat)
            if not InCombatLockdown() then f:SetFrameLevel(level) end
            f:Show()
        end
        if api then
            for from, list in pairs(byMap) do
                -- The zone's corners on the view: out of sight, or too small to read, it has none.
                local ax, ay = toShown(api, from, mapID, 0, 0)
                local bx, by = toShown(api, from, mapID, 1, 1)
                if ax and bx and math.abs(bx - ax) * w / ui >= MIN_ZONE
                    and math.max(ax, bx) >= x0 and math.min(ax, bx) <= x1
                    and math.max(ay, by) >= y0 and math.min(ay, by) <= y1 then
                    for _, p in ipairs(list) do
                        local x, y = toShown(api, from, mapID, p.x / 100, p.y / 100)
                        if x then put(p, x, y) end
                    end
                end
            end
        else
            for _, p in ipairs(byMap[mapID] or {}) do put(p, p.x / 100, p.y / 100) end
        end
    end

    local function queue()
        if pending then return end
        pending = true
        C_Timer.After(0.05, draw)
    end
    drawMap = queue

    if map.OnMapChanged then hooksecurefunc(map, "OnMapChanged", queue) end
    if map.OnCanvasScaleChanged then hooksecurefunc(map, "OnCanvasScaleChanged", queue) end
    map:HookScript("OnShow", queue)
    local api = _G.OpenMapAPI
    if api and api.RegisterCallback then
        local owner = {}
        pcall(api.RegisterCallback, owner, "OpenMap_StitchedChanged", function() queue() end)
        pcall(api.RegisterCallback, owner, "OpenMap_ViewChanged", function() queue() end)
    end
    -- A switch in OpenMap's menu (and on its map, when starred there).
    if api and api.RegisterMenuToggle then
        pcall(api.RegisterMenuToggle, "QuestTrackerPro", {
            id = "questGivers",
            label = L.QG_TITLE,
            icon = "Interface\\GossipFrame\\AvailableQuestIcon",
            get = function() return settings().questGivers and true or false end,
            set = function(v)
                if ns.QT_SettingChanged then
                    ns.QT_SettingChanged("questGivers", v and true or false)
                else
                    settings().questGivers = v and true or false
                    ns.QG_Refresh()
                end
            end,
        })
    end
end

---------------------------------------------------------------------------
-- The minimap
---------------------------------------------------------------------------

local drawMini -- (set up at login)

local function setupMinimap()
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
    local REF = "QuestTrackerProGivers"
    local pool, used = {}, 0
    local near = {}             -- the marks shown now (our own placing)
    local from, fromGen         -- where (and for which set) the shown marks were chosen
    local contOf = {}           -- uiMapID -> continent (false: none)

    local function toWorld(mapID, x, y)
        if not (C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
        local ok, cont, pos = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(x / 100, y / 100))
        if not (ok and cont and pos) then return nil end
        local wx, wy
        if pos.GetXY then wx, wy = pos:GetXY() else wx, wy = pos.x, pos.y end
        return cont, wx, wy
    end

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
            pool[used] = f
        end
        return f
    end

    local function clear()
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
    local elapsed = 0
    placer:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed < 0.05 then return end
        elapsed = 0
        local p = QT.playerPos()
        if not (p and p.cont) then
            for _, f in ipairs(near) do f:Hide() end
            return
        end
        local zoom = Minimap:GetZoom() or 0
        local reach = ((IsIndoors and IsIndoors()) and INDOOR[zoom] or OUTDOOR[zoom] or 466) / 2
        local half = Minimap:GetWidth() / 2
        local k = half / reach
        local rotate = GetCVar("rotateMinimap") == "1"
        local s, c = 0, 1
        if rotate and GetPlayerFacing then
            local facing = GetPlayerFacing() or 0
            s, c = math.sin(-facing), math.cos(-facing)
        end
        local square = GetMinimapShape and GetMinimapShape() == "SQUARE"
        for _, f in ipairs(near) do
            local q = f.pin
            local dx, dy = (p.wx - q.wx) * k, (q.wy - p.wy) * k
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
    end)

    -- The givers around the player, chosen again after a walk or a new set.
    local function update(force)
        if not miniOn() then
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
        for mapID, list in pairs(byMap) do
            if continent(mapID) == p.cont then
                for _, q in ipairs(list) do
                    if q.wx == nil then
                        local cont, wx, wy = toWorld(q.map, q.x, q.y)
                        q.wx, q.wy = (cont == p.cont and wx) or false, wy
                    end
                    if q.wx and (q.wx - p.wx) ^ 2 + (q.wy - p.wy) ^ 2 <= r2 then
                        local f = mark()
                        setMark(f, q)
                        if hbd then
                            f:SetSize(MINI_PIN, MINI_PIN)
                            pcall(hbd.AddMinimapIconMap, hbd, REF, f, q.map, q.x / 100, q.y / 100, false, false)
                        else
                            f:Hide()
                            near[#near + 1] = f
                        end
                    end
                end
            end
        end
        if hbd then placer:Hide() else placer:Show() end
    end
    drawMini = update
    C_Timer.NewTicker(2, function() update(false) end)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

onChange = function()
    if drawMap then drawMap() end
    if drawMini then drawMini(true) end
end

-- A setting changed (our page, the setup guide, the Questie choice, OpenMap's menu).
function ns.QG_Refresh()
    computeSoon(0.1)
    onChange()
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_LOGIN" then
        setupWorldMap()
        setupMinimap()
        for _, name in ipairs({ "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "PLAYER_LEVEL_UP",
            "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }) do
            pcall(self.RegisterEvent, self, name)
        end
        -- After the tracker's own start (its race and class flags) and the login rush.
        computeSoon(3)
        return
    end
    if event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
        if drawMini then drawMini(true) end
        return
    end
    computeSoon(0.5)
end)
