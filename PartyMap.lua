-- Quest Tracker Pro: the party's quest objectives on the world map and the minimap, the way Questie draws them
-- (QuestiePartyObjectives), so a group with Questie and Quest Tracker Pro mixed sees the same.
--
-- What party members run (Questie or this addon) tells us their quests and objective progress (QuestProgress.lua,
-- Questie's party protocol). Questie's rules: a party of up to 5 only, online members only, each objective a member
-- has not finished yet (the mobs, objects, the droppers of an item) - no turn-ins, and nothing for a quest the
-- member asked not to show (Questie's QuestieV1 snapshot: hidden or untracked in their Questie). An objective the
-- player still needs on the same quest is not drawn: the player's own mark (ObjectiveMap.lua) is there, and its
-- tooltip names the members on it and their progress. Once the player's quest is complete, the party's are drawn
-- again. Its extra objectives (no party progress) only without the quest.
-- With Questie loaded here the player picks who draws them (Conflicts.lua, as every feature both addons have).
--
-- A mark is a small, see-through dot in the member's class colour; its tooltip names the quest, the members and
-- their progress. Click: a waypoint.
--
-- Drawn by the same map layers as the quest givers (QuestGivers.lua, ns.MapLayer), so OpenMap's stitched map and
-- the minimap (HereBeDragons or our own placing) work the same.
local _, ns = ...
local L = ns.L
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError or not QT.groups then return end

local LINK = 8              -- map percent: an objective's spawns this close are one place
local PLACES = 3            -- places drawn for one objective on one map (where most of its spawns are)
local MAX_PINS = 500        -- marks at most (the whole party)
local MAX_GROUP = 5          -- party only (as Questie)
local PIN = 16              -- UI units: a mark (the layer sizes it; this when it has no size yet)
local FALLBACK = { r = 0.4, g = 0.8, b = 1 }
local DOT = 0.45            -- the dot's share of the mark's size
local ALPHA = 0.75          -- the dot's opacity

local function settings() return QT.settings() end

local function yields()
    return ns.Conflicts and ns.Conflicts.Yields and ns.Conflicts.Yields("partyMap") or false
end

local function on()
    local s = settings()
    return s.partyProgress ~= false and s.partyMap ~= false and IsInGroup() and GetNumGroupMembers() <= MAX_GROUP
        and not yields()
end

local function miniOn()
    return on() and settings().partyMapMinimap ~= false
end

local function classColor(name)
    local _, class = UnitClass(name)
    local c = class and ((CUSTOM_CLASS_COLORS and CUSTOM_CLASS_COLORS[class]) or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]))
    return c or FALLBACK
end

local function colored(name)
    local c = classColor(name)
    return ("|cff%02x%02x%02x%s|r"):format(c.r * 255, c.g * 255, c.b * 255, name)
end

local function questTitle(id)
    return (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)) or QT.field(QT.db.Quest, id, "name")
        or ("#" .. id)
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
        local what = e.label or "?"
        if e.req and e.req > 0 then what = ("%s: %d/%d"):format(what, e.ful or 0, e.req) end
        GameTooltip:AddLine("  " .. colored(e.name) .. " - " .. what, 1, 1, 1)
    end
    GameTooltip:AddLine(L.PM_CTRL_CLICK, 0.5, 0.5, 0.5)
    GameTooltip:AddLine(L.PM_SHIFT_CLICK, 0.5, 0.5, 0.5)
    GameTooltip:Show()
end

local function hideTip(self)
    if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
end

local function click(self)
    local p = self.pin
    -- Shift: the quest window (the tracker's), for a quest the player may not have.
    if p and IsShiftKeyDown() and ns.QT_ShowDetails and p.entries[1] then
        ns.QT_ShowDetails(p.entries[1].questID)
        return
    end
    -- Ctrl: a waypoint; a plain click does nothing (no waypoint by mistake).
    if p and IsControlKeyDown() then QT.waypoint(p.map, p.x, p.y, p.entries[1] and p.entries[1].label or questTitle(p.entries[1].questID)) end
end

-- Kept discreet (as ObjectiveMap.lua): a small see-through dot in the class colour with a thin dark edge in the
-- middle of the (hoverable) mark, no sign.
local function makeMark(parent)
    local f = CreateFrame("Button", nil, parent)
    f.ring = f:CreateTexture(nil, "OVERLAY")
    f.ring:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")
    f.ring:SetPoint("CENTER")
    f.ring:SetVertexColor(0, 0, 0, 0.5)
    f.dot = f:CreateTexture(nil, "OVERLAY", nil, 1)
    f.dot:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")
    f.dot:SetPoint("CENTER")
    f:RegisterForClicks("LeftButtonUp")
    f:SetScript("OnEnter", showTip)
    f:SetScript("OnLeave", hideTip)
    f:SetScript("OnClick", click)
    return f
end

local function setMark(f, p)
    f.pin = p
    local s = f:GetWidth() or 0
    if s <= 0 then s = PIN end
    local d = math.max(4, math.floor(s * DOT + 0.5))
    f.ring:SetSize(d + 2, d + 2)
    f.dot:SetSize(d, d)
    local c = classColor(p.entries[1].name)
    f.dot:SetVertexColor(c.r, c.g, c.b, ALPHA)
end

---------------------------------------------------------------------------
-- Where the party's quests are
---------------------------------------------------------------------------

local byMap, generation = {}, 0
local count = 0

-- An objective's points on each map in a few places: { map, x, y } (percent), most spawns first.
local function places(pts)
    local byMapPts = {}
    for _, p in ipairs(pts) do
        if p.map and p.x and p.x >= 0 then
            local list = byMapPts[p.map]
            if not list then
                list = {}
                byMapPts[p.map] = list
            end
            local into
            for _, c in ipairs(list) do
                local dx, dy = p.x - c.sx / c.n, p.y - c.sy / c.n
                if dx * dx + dy * dy <= LINK * LINK then
                    into = c
                    break
                end
            end
            if not into then
                into = { sx = 0, sy = 0, n = 0 }
                list[#list + 1] = into
            end
            into.sx, into.sy, into.n = into.sx + p.x, into.sy + p.y, into.n + 1
        end
    end
    local out = {}
    for map, list in pairs(byMapPts) do
        table.sort(list, function(a, b) return a.n > b.n end)
        for i = 1, math.min(#list, PLACES) do
            local c = list[i]
            out[#out + 1] = { map = map, x = c.sx / c.n, y = c.sy / c.n, slot = i }
        end
    end
    return out
end

-- A member's objectives by protocol name ("m:123"): the objective (progress), for the groups to find theirs.
local function byMatch(objectives)
    local out, all, any = {}, true, false
    for _, o in pairs(objectives) do
        any = true
        if o.typ and o.id and o.id ~= 0 then out[o.typ .. ":" .. o.id] = o end
        if not o.fin then all = false end
    end
    return out, any and all
end

local function rebuild()
    local result, pins = {}, {}
    count = 0
    local P = ns.PartyProgress
    local all = on() and P and P.All and P.All()
    if all then
        QT.loadZones()
        local quests = {}
        for questID in pairs(all) do quests[#quests + 1] = questID end
        table.sort(quests)
        for _, questID in ipairs(quests) do
            local names = {}
            for name in pairs(all[questID]) do
                -- (offline members and quests they keep off the map: not drawn, as Questie)
                if UnitIsConnected(name) and P.Visible(name, questID) then names[#names + 1] = name end
            end
            table.sort(names)
            -- The player's own quest: what it still needs (nil: the player does not have it, or it needs nothing).
            local mine, mineNeeds = P.Mine and P.Mine(questID), nil
            if mine and not C_QuestLog.IsComplete(questID) then
                for _, o in ipairs(mine) do
                    if not o.fin then
                        mineNeeds = mineNeeds or {}
                        if o.id and o.id ~= 0 then mineNeeds[o.typ .. ":" .. o.id] = true end
                    end
                end
            end
            local ok, groups = pcall(QT.groups, questID, "objective")
            if not ok then groups = {} end
            local groupPlaces = {}
            for _, name in ipairs(names) do
                local objs = all[questID][name]
                local matched, complete = byMatch(objs)
                for gi, g in ipairs(complete and {} or groups) do
                    local o = g.match and matched[g.match]
                    local skip
                    if g.match then
                        skip = (o and o.fin) or (mineNeeds and mineNeeds[g.match])
                    else
                        skip = mineNeeds ~= nil
                    end
                    if not skip then
                        local kind = (g.match and g.match:sub(1, 1)) or "o"
                        local pls = groupPlaces[gi]
                        if not pls then
                            pls = places(g.pts)
                            groupPlaces[gi] = pls
                        end
                        for _, pl in ipairs(pls) do
                            local key = table.concat({ questID, gi, pl.map, pl.slot }, ":")
                            local pin = pins[key]
                            if not pin and count < MAX_PINS then
                                count = count + 1
                                pin = { map = pl.map, x = pl.x, y = pl.y, kind = kind, entries = {} }
                                pins[key] = pin
                                local list = result[pl.map]
                                if not list then
                                    list = {}
                                    result[pl.map] = list
                                end
                                list[#list + 1] = pin
                            end
                            if pin then
                                pin.entries[#pin.entries + 1] = { name = name, questID = questID, label = g.label,
                                    ful = o and o.ful, req = o and o.req }
                            end
                        end
                    end
                end
            end
        end
    end
    byMap = result
    generation = generation + 1
end

local drawMap, drawMini
local pending = false

local function refreshSoon()
    if pending then return end
    pending = true
    C_Timer.After(0.5, function()
        pending = false
        rebuild()
        if drawMap then drawMap() end
        if drawMini then drawMini(true) end
    end)
end

-- QuestProgress.lua heard news from the party; a setting changed.
ns.PartyMap_Refresh = refreshSoon

local layer = {
    on = on, miniOn = miniOn, ref = "QuestTrackerProParty", make = makeMark, set = setMark, above = 5,
    byMap = function() return byMap end, gen = function() return generation end,
    menu = {
        id = "partyMap",
        label = L.PM_TITLE,
        icon = "Interface\\CURSOR\\Attack",
        get = function() return settings().partyMap ~= false end,
        set = function(v)
            if ns.QT_SettingChanged then
                ns.QT_SettingChanged("partyMap", v and true or false)
            else
                settings().partyMap = v and true or false
                refreshSoon()
            end
        end,
    },
}

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("UNIT_CONNECTION")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        local api = ns.MapLayer
        if not api then return end
        drawMap = api.world(layer)
        drawMini = api.mini(layer)
    end
    refreshSoon()
end)
