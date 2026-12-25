-- Quest Tracker Pro: where the player's own quests are done, on the world map and the minimap - the spawn points
-- of the mobs to kill, the objects to use and the mobs or objects that drop the items still needed. On the minimap only the points around the player show (the layer's range), so walking
-- into a quest's area shows where its mobs stand.
--
-- Only objectives not finished yet, of quests not complete; a complete quest gets a yellow "?" where it is turned
-- in instead (Questie's "Objectives" icons have those too, so leaving them to us must not lose them). Spawns this close together (MERGE map percent) are one
-- mark; the same spot of several quests is one mark naming them all. With Questie loaded the player picks who draws
-- them (Conflicts.lua: Questie's "Objectives" icons).
--
-- A mark is a small, see-through dot in the quest's colour; its tooltip names the quests, the objectives and their
-- progress, and the party members on the same quest with theirs (PartyMap.lua draws no mark of its own there).
-- Click: a waypoint.
--
-- Drawn by the same map layers as the quest givers (MapLayer.lua, ns.MapLayer).
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError or not QT.groups then return end

local MERGE = 1.5           -- map percent: spawns of one quest this close are one mark
local MAX_PINS = 3000       -- marks at most (all quests, all maps)
local DOT = 0.4             -- the dot's share of the mark's size
local ALPHA = 0.5           -- the dot's opacity

-- A colour per quest (soft), so marks of different quests can be told apart.
local COLORS = {
    { 0.95, 0.8, 0.3 }, { 0.45, 0.75, 0.95 }, { 0.55, 0.9, 0.5 }, { 0.9, 0.55, 0.8 },
    { 0.95, 0.6, 0.35 }, { 0.7, 0.6, 0.95 }, { 0.4, 0.85, 0.8 }, { 0.9, 0.45, 0.45 },
}

local function settings() return QT.settings() end

local function yields()
    return ns.Conflicts and ns.Conflicts.Yields and ns.Conflicts.Yields("objectives") or false
end

local function wanted()
    return settings().objectiveMap ~= false
end

local function on()
    return wanted() and not yields()
end

local function miniOn()
    return on() and settings().objectiveMapMinimap ~= false
end

local function questTitle(id)
    return (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)) or QT.field(QT.db.Quest, id, "name")
        or ("#" .. id)
end

-- The objective's line from the quest log ("Kobold Vermin slain: 3/8"), or the label alone.
local function progressText(questID, label)
    if not label then return nil end
    local lower = label:lower()
    for _, obj in ipairs(C_QuestLog.GetQuestObjectives(questID) or {}) do
        if obj.text and obj.text:lower():find(lower, 1, true) then return obj.text end
    end
    return label
end

-- A unit's class, or nil when unknown or kept secret by the game.
local function classOf(unit)
    local _, class = UnitClass(unit)
    if issecretvalue and issecretvalue(class) then return nil end
    return class
end

-- A unit's first name, or nil when unknown or kept secret by the game.
local function nameOf(unit)
    local name = UnitName(unit)
    if issecretvalue and issecretvalue(name) then return nil end
    return name
end

-- full: the name as the party protocol has it ("Name-Realm" for another realm), for the class; shown without realm.
local function colored(full)
    local name = full:match("^[^%-]+") or full
    local class = classOf(full) or classOf(name)
    if not class then
        for i = 1, 4 do
            local unit = "party" .. i
            if UnitExists(unit) and nameOf(unit) == name then class = classOf(unit) end
        end
    end
    local c = class and ((CUSTOM_CLASS_COLORS and CUSTOM_CLASS_COLORS[class]) or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]))
    if not c then return name end
    return ("|cff%02x%02x%02x%s|r"):format(c.r * 255, c.g * 255, c.b * 255, name)
end

-- Party members on the same quest (Questie or Quest Tracker Pro): their progress on this objective
-- ("m:npcID" / "i:itemID" / "o:objectID"), or on the quest when the objective is not told apart.
local function addParty(questID, match)
    local P = ns.PartyProgress
    local list = IsInGroup() and not IsInRaid() and P and P.Get and P.Get(questID)
    for _, m in ipairs(list or {}) do
        if UnitIsConnected(m.name) then
            local o
            if match then
                for _, x in pairs(m.objectives or {}) do
                    if x.typ and x.id and (x.typ .. ":" .. x.id) == match then o = x end
                end
            end
            local name = colored(m.name)
            if o and (o.fin or (o.req and o.req > 0 and o.ful and o.ful >= o.req)) then
                GameTooltip:AddDoubleLine("    " .. name, L.QT_PARTY_DONE, 1, 1, 1, 0.42, 0.88, 0.5)
            elseif o and o.req and o.req > 0 then
                GameTooltip:AddDoubleLine("    " .. name, ("%d/%d"):format(o.ful or 0, o.req), 1, 1, 1, 1, 1, 1)
            else
                GameTooltip:AddDoubleLine("    " .. name, L.QT_PARTY_HAS, 1, 1, 1, 0.42, 0.88, 0.5)
            end
        end
    end
end

---------------------------------------------------------------------------
-- The marks
---------------------------------------------------------------------------

local function showTip(self)
    local p = self.pin
    if not p then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    local lastQuest
    for _, e in ipairs(p.entries) do
        if e.questID ~= lastQuest then
            lastQuest = e.questID
            local level = QT.field(QT.db.Quest, e.questID, "questLevel")
            local r, g, b = QT.difficultyRGB(level)
            local lv = type(level) == "number" and level > 0 and ("[%d] "):format(level) or ""
            GameTooltip:AddLine(lv .. questTitle(e.questID), r, g, b)
        end
        local text = e.turnin and L.QT_MAP_TURNIN:format(e.label or "?") or progressText(e.questID, e.label)
        if text then GameTooltip:AddLine("  " .. text, 1, 1, 1) end
        addParty(e.questID, e.match)
    end
    GameTooltip:AddLine(L.PM_CLICK_GO, 0.5, 0.5, 0.5)
    GameTooltip:AddLine(L.PM_SHIFT_CLICK, 0.5, 0.5, 0.5)
    GameTooltip:Show()
end

local function hideTip(self)
    if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
end

local function click(self)
    local p = self.pin
    local e = p and p.entries[1]
    -- Shift: the quest window (the tracker's).
    if e and IsShiftKeyDown() and ns.QT_ShowDetails then
        ns.QT_ShowDetails(e.questID)
        return
    end
    -- A click: the quest becomes the priority and the arrow leads there.
    if e then QT.waypointFor(e.questID, p.map, p.x, p.y, e.label or questTitle(e.questID)) end
end

local TURNIN = { atlas = "QuestTurnin", texture = "Interface\\GossipFrame\\ActiveQuestIcon" }

-- Kept discreet: a small see-through dot with a thin dark edge in the middle of the (hoverable) mark, no sign
-- (ns.MapDot, MapLayer.lua).
local function makeMark(parent)
    local f = CreateFrame("Button", nil, parent)
    ns.MapDot.make(f)
    -- a turn-in: the game's "?" over the whole mark, no dot
    f.turnin = f:CreateTexture(nil, "OVERLAY", nil, 2)
    f.turnin:SetAllPoints()
    local ok = TURNIN.atlas and f.turnin.SetAtlas and C_Texture and C_Texture.GetAtlasInfo
        and C_Texture.GetAtlasInfo(TURNIN.atlas) and pcall(f.turnin.SetAtlas, f.turnin, TURNIN.atlas)
    if not ok then f.turnin:SetTexture(TURNIN.texture) end
    f.turnin:Hide()
    f:RegisterForClicks("LeftButtonUp")
    f:SetScript("OnEnter", showTip)
    f:SetScript("OnLeave", hideTip)
    f:SetScript("OnClick", click)
    return f
end

-- Whether a connected party member has one of the mark's quests too (the quests to do together).
local function together(p)
    local P = ns.PartyProgress
    if not (settings().sharedMarks ~= false and IsInGroup() and not IsInRaid() and P and P.Get) then return false end
    for _, e in ipairs(p.entries) do
        for _, m in ipairs(P.Get(e.questID) or {}) do
            if UnitIsConnected(m.name) then return true end
        end
    end
    return false
end

local TOGETHER = { 0.35, 1, 0.45 } -- the dots of quests the party shares: one clear colour, nothing added

local function setMark(f, p)
    f.pin = p
    local turnin = p.kind == "t"
    f.turnin:SetShown(turnin)
    f.ring:SetShown(not turnin)
    f.dot:SetShown(not turnin)
    if turnin then return end
    if together(p) then
        ns.MapDot.set(f, DOT * 1.25, TOGETHER[1], TOGETHER[2], TOGETHER[3], 0.9)
        return
    end
    local c = COLORS[(p.entries[1].questID % #COLORS) + 1]
    ns.MapDot.set(f, DOT, c[1], c[2], c[3], ALPHA)
end

---------------------------------------------------------------------------
-- Where the player's quests are done
---------------------------------------------------------------------------

local byMap, generation = {}, 0
local lastSig

-- The quests in the log and their finished objectives: nothing to draw again while it stays the same.
local function signature()
    local parts = {}
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID and info.questID > 0 then
            local id = info.questID
            local s = { id, C_QuestLog.IsComplete(id) and "c" or "", QT.missingSteps and QT.missingSteps(id) or "" }
            for _, obj in ipairs(C_QuestLog.GetQuestObjectives(id) or {}) do
                s[#s + 1] = obj.finished and "1" or "0"
            end
            parts[#parts + 1] = table.concat(s, ":")
        end
    end
    return table.concat(parts, ";")
end

local function rebuild(force)
    local sig = wanted() and signature() or ""
    if not force and sig == lastSig then return false end
    lastSig = sig
    local result, at, count = {}, {}, 0
    if sig ~= "" then
        QT.loadZones()
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            local id = info and not info.isHeader and info.questID
            if id and id > 0 then
                -- a complete quest: where it is turned in ("t" marks: never one with an objective's dot)
                local complete = C_QuestLog.IsComplete(id) and true or false
                local ok, groups = pcall(QT.groups, id, complete and "turnin" or "objective")
                for _, g in ipairs(ok and groups or {}) do
                    if complete or not (g.key and QT.objectiveDone(id, g.key)) then
                        local kind = complete and "t" or (g.match and g.match:sub(1, 1)) or "o"
                        for _, p in ipairs(g.pts) do
                            if p.map and p.x and p.x >= 0 and p.y then
                                local key = table.concat({ complete and "t" or "", p.map, math.floor(p.x / MERGE + 0.5),
                                    math.floor(p.y / MERGE + 0.5) }, ":")
                                local pin = at[key]
                                if not pin and count < MAX_PINS then
                                    count = count + 1
                                    -- (the world position the quest's points already have: the minimap needs no
                                    -- API call per mark)
                                    pin = { map = p.map, x = p.x, y = p.y, kind = kind, entries = {}, seen = {},
                                        cont = p.cont or false, wx = p.wx, wy = p.wy, solo = complete or nil }
                                    at[key] = pin
                                    local list = result[p.map]
                                    if not list then
                                        list = {}
                                        result[p.map] = list
                                    end
                                    list[#list + 1] = pin
                                end
                                local ek = id .. ":" .. (g.label or "")
                                if pin and not pin.seen[ek] then
                                    pin.seen[ek] = true
                                    pin.entries[#pin.entries + 1] = { questID = id, label = g.label, match = g.match,
                                        turnin = complete or nil }
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    byMap = result
    generation = generation + 1
    return true
end

local drawMap, drawMini
local pending, pendingForce = false, false

local function refreshSoon(force)
    if force then pendingForce = true end
    if pending then return end
    pending = true
    C_Timer.After(0.15, perfed("objective map redraw", function()
        pending = false
        local f = pendingForce
        pendingForce = false
        if rebuild(f) or f then
            if drawMap then drawMap() end
            if drawMini then drawMini(true) end
        end
    end))
end

-- A setting changed (our page, the setup guide, the Questie choice, OpenMap's menu).
ns.ObjectiveMap_Refresh = function() refreshSoon(true) end

local layer = {
    on = on, miniOn = miniOn, ref = "QuestTrackerProObjectives", make = makeMark, set = setMark, above = 3,
    gap = 11, -- UI units: dots closer than this on the world map are one (QuestGivers.lua)
    byMap = function() return byMap end, gen = function() return generation end,
    menu = {
        id = "objectiveMap",
        label = L.OM_TITLE,
        icon = "Interface\\CURSOR\\Attack",
        get = function() return settings().objectiveMap ~= false end,
        set = function(v)
            if ns.QT_SettingChanged then
                ns.QT_SettingChanged("objectiveMap", v and true or false)
            else
                settings().objectiveMap = v and true or false
                refreshSoon(true)
            end
        end,
    },
}

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", perfed("objective map events", function(self, event)
    if event == "PLAYER_LOGIN" then
        local api = ns.MapLayer
        if not api then return end
        drawMap = api.world(layer)
        drawMini = api.mini(layer)
        for _, name in ipairs({ "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN",
            "BAG_UPDATE_DELAYED" }) do
            pcall(self.RegisterEvent, self, name)
        end
        -- After the tracker's own start and the login rush.
        C_Timer.After(3, function() refreshSoon(true) end)
        return
    end
    refreshSoon(false)
end))
