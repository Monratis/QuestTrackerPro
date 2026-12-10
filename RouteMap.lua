-- Quest Tracker Pro: the route through the quests here (Route.lua) on the world map and the minimap - the next steps
-- as small numbered marks in the accent colour, the same numbers the tracker shows beside the quests. Hover: the
-- step's place and its quests; click: a waypoint there.
--
-- Drawn by the same map layers as the quest givers and objectives (QuestGivers.lua, ns.MapLayer); redrawn only when
-- the numbered stops change (Route.onChange), never per frame.
local _, ns = ...
local L = ns.L
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError then return end

local NUM_SIZE = 10        -- UI units: the number's height

local function settings() return QT.settings() end

local function on()
    local s = settings()
    return s.routeMap ~= false and s.routeOrder ~= false and ns.Route ~= nil
end
local function miniOn()
    return on() and settings().routeMapMinimap ~= false
end

local function accent()
    local c = ns.QT_Accent and ns.QT_Accent()
    return c or { 1, 0.82, 0 }
end

local function questTitle(id)
    return (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)) or QT.field(QT.db.Quest, id, "name")
        or ("#" .. id)
end

local function showTip(self)
    local p = self.pin
    if not p then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(L.RM_STEP:format(p.step, p.label or ""), 1, 0.82, 0)
    local seen = {}
    for _, m in ipairs(p.members or {}) do
        if not seen[m.q .. m.kind] then
            seen[m.q .. m.kind] = true
            local text = m.kind == "turnin" and L.RM_TURNIN:format(questTitle(m.q)) or questTitle(m.q)
            GameTooltip:AddLine(text, 1, 1, 1, true)
        end
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(L.RM_CLICK, 0.4, 1, 0.4)
    GameTooltip:Show()
end

local function click(self)
    local p = self.pin
    if p and QT.waypoint then QT.waypoint(p.map, p.x, p.y, L.RM_STEP:format(p.step, p.label or "")) end
end

local function makeMark(parent)
    local f = CreateFrame("Button", nil, parent)
    ns.MapDot.make(f)
    -- The number sits in a frame scaled to one UI unit, so it keeps one size on screen at every zoom.
    f.inner = CreateFrame("Frame", nil, f)
    f.inner:SetSize(1, 1)
    f.inner:SetPoint("CENTER")
    f.num = f.inner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.num:SetPoint("CENTER", 0, 0)
    local font, _, flags = f.num:GetFont()
    if font then f.num:SetFont(font, NUM_SIZE, (flags and flags ~= "") and flags or "OUTLINE") end
    f:RegisterForClicks("LeftButtonUp")
    f:SetScript("OnEnter", showTip)
    f:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f:SetScript("OnClick", click)
    return f
end

local function setMark(f, p)
    f.pin = p
    local c = accent()
    ns.MapDot.set(f, 0.95, c[1], c[2], c[3], 0.95)
    f.inner:SetScale(math.max(0.01, f.ui or 1))
    f.num:SetText(p.step)
    f.num:SetTextColor(0, 0, 0)
end

local layer = {
    on = on, miniOn = miniOn, ref = "QuestTrackerProRoute", make = makeMark, set = setMark, above = 6,
    byMap = function() return (ns.Route.MapPins()) end,
    gen = function() local _, g = ns.Route.MapPins() return g end,
}

local drawMap, drawMini
local pending = false
local function redraw()
    if pending then return end
    pending = true
    C_Timer.After(0.1, function()
        pending = false
        if drawMap then drawMap() end
        if drawMini then drawMini(true) end
    end)
end
ns.RouteMap_Refresh = redraw

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function()
    local api = ns.MapLayer
    if not (api and ns.Route) then return end
    drawMap = api.world(layer)
    drawMini = api.mini(layer)
    ns.Route.onChange = redraw
end)
