-- Unit tests for the Weekly In Demand header countdown timer, reset fallback,
-- Quest Details weekly completion note, and duplicate/9999 NPC deduplication.
-- Run with: lua.exe tests/test_weekly_timer.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
if ROOT == "" then ROOT = "." end
local addonfile = dofile((ROOT ~= "" and ROOT or ".") .. "/tests/files.lua")(ROOT) -- addon files by name, through the .toc

local passed, failed = 0, 0
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
    end
end

local function checkEq(actual, expected, msg)
    if actual == expected then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write(("FAIL: %s (expected %s, got %s)\n"):format(tostring(msg), tostring(expected), tostring(actual)))
    end
end

local eventFrames, timers, createdFrames, createdRegions = {}, {}, {}, {}

local function makeRegion(kind)
    local r = {
        _kind = kind, _shown = true, _alpha = 1, _points = {}, _text = "",
        _width = 120, _height = 14, _font = { "Fonts\\FRIZQT__.TTF", 12, "" },
    }
    createdRegions[#createdRegions + 1] = r
    function r:IsObjectType(t) return self._kind == t end
    function r:GetObjectType() return self._kind end
    function r:Show() self._shown = true end
    function r:Hide() self._shown = false end
    function r:SetShown(v) self._shown = v and true or false end
    function r:IsShown() return self._shown end
    function r:IsVisible() return self._shown end
    function r:SetAlpha(a) self._alpha = a end
    function r:GetAlpha() return self._alpha end
    function r:ClearAllPoints() self._points = {} end
    function r:SetPoint(...) self._points[#self._points + 1] = { ... } end
    function r:GetPoint(i)
        local p = self._points[i or 1]
        if p then return p[1], p[2], p[3], p[4] or 0, p[5] or 0 end
        return "TOPLEFT", nil, "TOPLEFT", 0, 0
    end
    function r:SetAllPoints() end
    function r:SetSize(w, h) self._width, self._height = w, h end
    function r:SetWidth(w) self._width = w end
    function r:SetHeight(h) self._height = h end
    function r:GetWidth() return self._width end
    function r:GetHeight() return self._height end
    function r:SetTexture(tex) self._texture = tex end
    function r:SetTexCoord(...) self._texCoord = { ... } end
    function r:SetColorTexture(r1, g1, b1, a1) self._color = { r1, g1, b1, a1 or 1 } end
    function r:SetVertexColor(r1, g1, b1, a1) self._vertexColor = { r1, g1, b1, a1 or 1 } end
    function r:SetGradient() end
    function r:SetBlendMode() end
    function r:SetRotation() end
    function r:SetJustifyH() end
    function r:SetJustifyV() end
    function r:SetWordWrap() end
    function r:SetMaxLines() end
    function r:SetFontObject(fo)
        local obj = type(fo) == "string" and _G[fo] or fo
        if obj and obj.GetFont then
            local p, s, f = obj:GetFont()
            self._font = { p, s, f }
        end
    end
    function r:SetFont(p, s, f) self._font = { p, s, f or "" } end
    function r:GetFont() return self._font[1], self._font[2], self._font[3] end
    function r:SetShadowOffset() end
    function r:SetShadowColor() end
    function r:CopyFontObject(src)
        local obj = type(src) == "string" and _G[src] or src
        if obj and obj.GetFont then
            local p, s, f = obj:GetFont()
            self._font = { p, s, f }
        end
    end
    function r:SetText(t) self._text = tostring(t or "") end
    function r:GetText() return self._text end
    function r:SetTextColor(r1, g1, b1, a1) self._textColor = { r1, g1, b1, a1 or 1 } end
    function r:GetStringWidth() return #self._text * 6 end
    function r:GetStringHeight() return (self._font[2] or 12) + 2 end
    function r:CreateAnimationGroup()
        return {
            SetLooping = function() end,
            CreateAnimation = function() return { SetFromAlpha = function() end, SetToAlpha = function() end, SetDuration = function() end } end,
            Play = function() end,
            Stop = function() end,
        }
    end
    return r
end

local eventFrames, timers, createdFrames = {}, {}, {}

local function makeFrame(ftype, name, parent, template)
    local f = makeRegion(ftype)
    f._name = name
    f._scripts, f._hooks, f._events = {}, {}, {}
    f._lines = {}
    f._width, f._height = 300, 200
    createdFrames[#createdFrames + 1] = f
    if name then _G[name] = f end
    function f:RegisterEvent(ev)
        self._events[ev] = true
        eventFrames[ev] = eventFrames[ev] or {}
        eventFrames[ev][#eventFrames[ev] + 1] = self
    end
    function f:UnregisterEvent(ev) self._events[ev] = nil end
    function f:UnregisterAllEvents() self._events = {} end
    function f:SetScript(ev, fn) self._scripts[ev] = fn end
    function f:GetScript(ev) return self._scripts[ev] end
    function f:HookScript(ev, fn)
        self._hooks[ev] = self._hooks[ev] or {}
        self._hooks[ev][#self._hooks[ev] + 1] = fn
    end
    function f:FireScript(ev, ...)
        if self._scripts[ev] then self._scripts[ev](self, ...) end
        if self._hooks[ev] then for _, fn in ipairs(self._hooks[ev]) do fn(self, ...) end end
    end
    function f:SetFrameStrata() end
    function f:SetFrameLevel(l) self._level = l end
    function f:GetFrameLevel() return self._level or 1 end
    function f:SetClampedToScreen() end
    function f:SetMovable() end
    function f:SetResizable() end
    function f:SetResizeBounds() end
    function f:EnableMouse() end
    function f:EnableMouseWheel() end
    function f:RegisterForDrag() end
    function f:RegisterForClicks() end
    function f:SetAttribute() end
    function f:SetHighlightTexture() end
    function f:SetNormalTexture() end
    function f:SetPushedTexture() end
    function f:SetDisabledTexture() end
    function f:LockHighlight() end
    function f:UnlockHighlight() end
    function f:SetChecked(v) self._checked = v and true or false end
    function f:GetChecked() return self._checked end
    function f:SetEnabled(v) self._enabled = v and true or false end
    function f:IsEnabled() return self._enabled end
    function f:SetMotionScriptsWhileDisabled() end
    function f:GetEffectiveScale() return 1 end
    function f:GetCenter() return 250, 600 end
    function f:GetLeft() return 100 end
    function f:GetTop() return 700 end
    function f:GetRight() return 400 end
    function f:GetBottom() return 500 end
    function f:GetSize() return self._width, self._height end
    function f:IsMouseOver() return false end
    function f:IsForbidden() return false end
    function f:SetScrollChild() end
    function f:SetVerticalScroll(v) self._scroll = v end
    function f:GetVerticalScroll() return self._scroll or 0 end
    function f:SetBackdrop(bd) self._backdrop = bd end
    function f:GetBackdrop() return self._backdrop end
    function f:SetBackdropColor() end
    function f:SetBackdropBorderColor() end
    function f:CreateTexture(_, layer) local t = makeRegion("Texture"); t._layer = layer; return t end
    function f:CreateFontString(_, layer, fo) local fs = makeRegion("FontString"); if fo then fs:SetFontObject(fo) end; return fs end
    function f:SetOwner() self._lines = {} end
    function f:SetText(t) self._text = tostring(t or ""); self._lines = { tostring(t or "") } end
    function f:AddLine(t) self._lines[#self._lines + 1] = tostring(t or "") end
    function f:NumLines() return #self._lines end
    function f:SetCooldown() end
    function f:SetPortraitTexture() end
    function f:SetUnit() end
    if template == "BasicFrameTemplateWithInset" then
        f.CloseButton = makeFrame("Button", nil, f)
        f.Inset = makeFrame("Frame", nil, f)
    elseif template == "UIPanelScrollFrameTemplate" then
        f.ScrollBar = makeFrame("Slider", nil, f)
    end
    if ftype == "Button" then
        f.Text = makeRegion("FontString")
        function f:GetFontString() return self.Text end
        function f:SetText(t) self._text = tostring(t or ""); self.Text:SetText(t) end
    end
    return f
end

local state = {
    now = 100,
    serverTime = 1796411591, -- 2026-12-04 19:13:11 UTC
    region = 3,
    weeklyReset = 377209,
    inLog = true,
    done = false,
}

local function setupAddon()
    eventFrames, timers, createdFrames, createdRegions = {}, {}, {}, {}
    _G.QuestTrackerProDB = nil
    _G.QuestTrackerProAPI = nil
    _G.WhoWonThatAPI = nil
    _G.ForeverDungeonJournal_NS = nil
    _G.Plater = nil
    _G.EllesmereUI, _G.ElvUI, _G.Tukui, _G.NDui, _G.GW = nil, nil, nil, nil, nil
    _G.STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF"
    _G.UNIT_NAME_FONT = "Fonts\\FRIZQT__.TTF"
    _G.UISpecialFrames = {}
    _G.StaticPopupDialogs = {}
    _G.SlashCmdList = {}
    _G.BackdropTemplateMixin = {}
    _G.Enum = { UIMapType = { Continent = 2, Zone = 3, Dungeon = 4 } }
    _G.tinsert = table.insert
    _G.unpack = _G.unpack or table.unpack
    _G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
    _G.strsplit = function(sep, str)
        local out = {}
        for part in (str .. sep):gmatch("(.-)" .. sep) do out[#out + 1] = part end
        return (table.unpack or unpack)(out)
    end
    _G.GetLocale = function() return "enUS" end
    _G.GetTime = function() return state.now end
    _G.GetServerTime = function() return state.serverTime end
    _G.GetCurrentRegion = function() return state.region end
    _G.date = function() return "Wed 05:00" end
    _G.C_DateAndTime = {
        GetSecondsUntilWeeklyReset = function() return state.weeklyReset end,
    }
    _G.UnitRace = function() return "Human", "Human", 1 end
    _G.UnitClass = function() return "Warrior", "WARRIOR", 1 end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.UnitLevel = function() return 60 end
    _G.UnitIsDeadOrGhost = function() return false end
    _G.UnitIsPlayer = function() return false end
    _G.UnitExists = function() return false end
    _G.UnitOnTaxi = function() return false end
    _G.InCombatLockdown = function() return false end
    _G.IsShiftKeyDown = function() return false end
    _G.IsControlKeyDown = function() return false end
    _G.IsAltKeyDown = function() return false end
    _G.IsInGroup = function() return false end
    _G.IsInRaid = function() return false end
    _G.GetNumGroupMembers = function() return 0 end
    _G.IsInInstance = function() return false, "none" end
    _G.GetInstanceInfo = function() return "Azeroth", "none", 0, "", 0, 0, false, 0 end
    _G.GetRealZoneText = function() return "Stranglethorn Vale" end
    _G.PlaySound = function() end
    _G.SOUNDKIT = { MAP_PING = 1, IG_QUEST_LIST_COMPLETE = 2 }
    _G.GetQuestDifficultyColor = function() return { r = 1, g = 0.82, b = 0 } end
    _G.GetItemIcon = function() return 134400 end
    _G.GetItemCount = function() return 0 end
    _G.GetItemSpell = function() return nil end
    _G.GetItemCooldown = function() return 0, 0, 1 end
    _G.C_Container = { GetItemCooldown = function() return 0, 0, 1 end }
    _G.CreateColor = function(r1, g1, b1, a1) return { r = r1, g = g1, b = b1, a = a1 } end
    _G.CreateFont = function(name) local fo = makeRegion("Font"); _G[name] = fo; return fo end
    _G.CreateFrame = makeFrame
    _G.hooksecurefunc = function() end
    _G.RAID_CLASS_COLORS = { WARRIOR = { r = 0.78, g = 0.61, b = 0.43 } }
    _G.C_Timer = {
        After = function(delay, fn) timers[#timers + 1] = { delay = delay, due = state.now + (delay or 0), fn = fn } end,
        NewTicker = function() return { Cancel = function() end } end,
    }
    _G.C_Map = {
        GetBestMapForUnit = function() return 1434 end,
        GetMapInfo = function() return { name = "Stranglethorn Vale", mapID = 1434, mapType = 3 } end,
        GetAreaInfo = function(id)
            if id == 33 then return "Stranglethorn Vale" end
            if id == 1477 then return "The Temple of Atal'Hakkar" end
            return nil
        end,
        GetPlayerMapPosition = function() return nil end,
    }
    _G.C_QuestLog = {
        GetNumQuestLogEntries = function() return (state.inLog and 2 or 0), (state.inLog and 1 or 0) end,
        GetInfo = function(i)
            if not state.inLog then return nil end
            if i == 1 then return { title = "Stranglethorn Vale", isHeader = true } end
            if i == 2 then return { questID = 96088, title = "In Demand - Titan Relics", level = 60, isHeader = false } end
        end,
        IsOnQuest = function(id) return state.inLog and id == 96088 end,
        IsQuestFlaggedCompleted = function(id) return state.done and (id == 96088 or id == 100) end,
        IsComplete = function() return false end,
        IsFailed = function() return false end,
        GetQuestObjectives = function(id)
            if state.inLog and id == 96088 then
                return {
                    { text = "Ysera's Tear: 0/1", finished = false, numFulfilled = 0, numRequired = 1 },
                }
            end
            return {}
        end,
        GetLogIndexForQuestID = function(id) return (state.inLog and id == 96088) and 2 or nil end,
        GetQuestTimers = function() return {} end,
        IsQuestWatched = function() return true end,
        GetTitleForQuestID = function(id) return id == 96088 and "In Demand - Titan Relics" or nil end,
        GetNumQuestLogRewards = function() return 0 end,
        GetNumQuestLogChoices = function() return 0 end,
    }
    _G.GetNumQuestLogRewards = _G.C_QuestLog.GetNumQuestLogRewards
    _G.GetNumQuestLogChoices = _G.C_QuestLog.GetNumQuestLogChoices
    _G.GetQuestLogQuestText = function()
        return "", "Acquire Ysera's Tear from the Shade of Eranikus in the Sunken Temple, and bring them to Pix Xizzix in Booty Bay."
    end
    _G.C_AddOns = { IsAddOnLoaded = function() return false end, GetAddOnMetadata = function() return "1.0.0.96" end }
    _G.IsAddOnLoaded = _G.C_AddOns.IsAddOnLoaded
    _G.GetAddOnMetadata = _G.C_AddOns.GetAddOnMetadata
    _G.C_ChatInfo = { RegisterAddonMessagePrefix = function() end }
    _G.ChatFrame_AddMessageEventFilter = function() end
    _G.Settings = {
        RegisterCanvasLayoutCategory = function(p, t) return { panel = p, title = t } end,
        RegisterAddOnCategory = function() end,
    }
    _G.UIParent = makeFrame("Frame", "UIParent")
    _G.Minimap = makeFrame("Frame", "Minimap")
    _G.GameTooltip = makeFrame("GameTooltip", "GameTooltip")
    _G.WorldMapFrame = makeFrame("Frame", "WorldMapFrame")
    _G.WorldMapFrame.GetMapID = function() return 1434 end
    _G.WorldMapFrame.GetCanvas = function() return makeFrame("Frame") end
    _G.ObjectiveTrackerFrame = makeFrame("Frame", "ObjectiveTrackerFrame")
    for _, fnName in ipairs({ "GameFontHighlightSmall", "GameFontHighlight", "GameFontNormal", "GameFontNormalLarge" }) do
        local fo = makeRegion("Font"); fo:SetFont("Fonts\\FRIZQT__.TTF", 12, ""); _G[fnName] = fo
    end
    _G.LibQuestieDB = {
        Enum = { raceMaskById = { [1] = 1 }, classMaskById = { [1] = 1 } },
        Quest = {
            Get = function(id, key)
                if id == 96088 then
                    if key == "name" then return "In Demand - Titan Relics" end
                    if key == "questLevel" then return 60 end
                    if key == "startedBy" then return { { 227853 } } end
                    if key == "finishedBy" then return { { 227853 } } end
                    if key == "zoneOrSort" then return 33 end
                    if key == "objectives" then return { nil, nil, { { 272026 }, { 272027 }, { 272028 } } } end
                elseif id == 99001 then
                    -- Reversed npcDrops order: 218571 (9999, no spawns) first, 5709 (55, with spawns) second
                    if key == "name" then return "Test Reversed" end
                    if key == "objectives" then return { nil, nil, { { 272099 } } } end
                elseif id == 99002 then
                    -- Standalone 9999 sentinel NPC with no non-9999 duplicate
                    if key == "name" then return "Test Sentinel" end
                    if key == "questLevel" then return 60 end
                    if key == "zoneOrSort" then return 33 end
                    if key == "objectives" then return { { { 218571 } } } end
                elseif id == 100 then
                    if key == "name" then return "Normal Quest" end
                    if key == "questLevel" then return 20 end
                    if key == "zoneOrSort" then return 33 end
                end
                return nil
            end,
            GetAllIds = function() return { 96088, 100 } end,
        },
        Npc = {
            Get = function(id, key)
                if id == 227853 then
                    if key == "name" then return "Pix Xizzix" end
                    if key == "spawns" then return { [33] = { { 28.4, 75.8 } } } end
                elseif id == 5709 then
                    if key == "name" then return "Shade of Eranikus" end
                    if key == "minLevel" or key == "maxLevel" then return 55 end
                    if key == "rank" then return 1 end
                    if key == "zoneID" then return 1477 end
                    if key == "spawns" then return { [1477] = { { -1, -1 } } } end
                elseif id == 218571 then
                    if key == "name" then return "Shade of Eranikus" end
                    if key == "minLevel" or key == "maxLevel" then return 9999 end
                    if key == "rank" then return 1 end
                    if key == "zoneID" then return 1477 end
                elseif id == 247234 then
                    if key == "name" then return "Varrox Bleakhoof" end
                    if key == "rank" then return 1 end
                    if key == "spawns" then return { [16554] = { { -1, -1 } } } end
                elseif id == 261809 then
                    if key == "name" then return "Nanaya" end
                    if key == "rank" then return 1 end
                end
                return nil
            end,
        },
        Item = {
            Get = function(id, key)
                if id == 272026 then
                    if key == "name" then return "Ysera's Tear" end
                    if key == "npcDrops" then return { 5709, 218571 } end
                elseif id == 272099 then
                    if key == "name" then return "Reversed Tear" end
                    if key == "npcDrops" then return { 218571, 5709 } end
                elseif id == 272027 then
                    if key == "name" then return "Mark of Xavius" end
                    if key == "npcDrops" then return { 247234 } end
                elseif id == 272028 then
                    if key == "name" then return "Freya's Sigil" end
                    if key == "npcDrops" then return { 261809 } end
                end
                return nil
            end,
            GetAllIds = function() return {} end,
        },
        Object = { Get = function() return nil end },
        Support = {
            Get = function(name)
                if name == "ZoneDB" then
                    return {
                        private = {
                            areaIdToUiMapId = { [33] = 1434 },
                            uiMapIdToAreaId = { [1434] = 33 },
                            subZoneToParentZone = {},
                            dungeons = { [1477] = { "The Temple of Atal'Hakkar", {} } },
                        },
                        instanceIdToAreaId = {},
                    }
                end
                return {}
            end,
        },
        RequireContract = function() return true end,
    }

    local ns = {}
    local function load(file)
        local chunk, err = addonfile(file)
        assert(chunk, err)
        chunk("QuestTrackerPro", ns)
    end
    load("Locales.lua")
    load("Core.lua")
    load("Prices.lua")
    ns.say = function() end
    load("Theme.lua")
    -- These layout numbers are the Minimal theme's.
    ns.InitDB().quests.theme = "minimal"
    load("QuestTracker.lua")

    for _, f in ipairs(eventFrames["PLAYER_LOGIN"] or {}) do
        f:FireScript("OnEvent", "PLAYER_LOGIN")
    end
    return ns
end

local function flushDue(maxDelay)
    local cutoff = state.now + (maxDelay or 1)
    local ran = true
    local guard = 0
    while ran and guard < 30 do
        ran = false
        guard = guard + 1
        for i = 1, #timers do
            if timers[i].due <= cutoff then
                local t = table.remove(timers, i)
                t.fn()
                ran = true
                break
            end
        end
    end
end

local function countPendingLongTimers()
    local n = 0
    for _, t in ipairs(timers) do
        if t.delay and t.delay > 1 then n = n + 1 end
    end
    return n
end

local function findWeeklyHeader()
    for _, f in ipairs(createdFrames) do
        if f.section == "weekly" and f:IsShown() then return f end
    end
    return nil
end

local function detailsContains(pattern)
    for _, f in ipairs(createdRegions) do
        if f._shown and type(f._text) == "string" and f._text:find(pattern, 1, true) then
            return true
        end
    end
    return false
end

-- 1. Formatting thresholds: days >= 24h, hours < 24h, minutes < 1h
local ns = setupAddon()
local QT = ns.QT
checkEq(QT.weeklyShortTime(377209), "4d", "377209s formats as 4d")
checkEq(QT.weeklyShortTime(86400), "1d", "Exactly 24h formats as 1d")
checkEq(QT.weeklyShortTime(86399), "23h", "Below 24h formats as 23h")
checkEq(QT.weeklyShortTime(31609), "8h", "31609s formats as 8h")
checkEq(QT.weeklyShortTime(3600), "1h", "Exactly 1h formats as 1h")
checkEq(QT.weeklyShortTime(3599), "59m", "Below 1h formats as 59m")
checkEq(QT.weeklyShortTime(60), "1m", "60s formats as 1m")
checkEq(QT.weeklyShortTime(15), "1m", "Under 60s clamps to 1m")
checkEq(QT.weeklyShortTime(0), nil, "0s returns nil")
checkEq(QT.weeklyShortTime(nil), nil, "nil returns nil")

-- 2. Primary API and UTC regional fallback
checkEq(QT.weeklyResetSeconds(), 377209, "Uses C_DateAndTime.GetSecondsUntilWeeklyReset when available")
state.weeklyReset = nil
state.region = 3
checkEq(QT.weeklyResetSeconds(), 377209, "EU fallback matches Wednesday 04:00 UTC exactly")
state.region = 1
checkEq(QT.weeklyResetSeconds(), 330409, "US fallback matches Tuesday 15:00 UTC exactly")
state.region = 3
state.weeklyReset = 377209

-- 3. Active quest in log (>= 24h): shows 4d on right, dim color, symmetric right inset (Blizzard PAD=7 -> 270)
flushDue(1)
local hdr = findWeeklyHeader()
check(hdr ~= nil, "Weekly section header is rendered")
checkEq(hdr.right:GetText(), "4d", "Active Titan Relics shows 4d in Weekly · In Demand header")
check(hdr.right:IsShown(), "Right countdown fontstring is shown")
checkEq(hdr:GetWidth(), 300 - 2 * 3 - 8 - 8, "Weekly header line has symmetric 8px right padding inside card")
check(hdr.rightColor[1] < 0.85, "Header countdown uses calm dim color when >= 24h left")

-- Hover and leave tooltip + color restore (active < 24h -> warn)
state.weeklyReset = 31609 -- 8h
ns.QT_Refresh()
flushDue(1)
hdr = findWeeklyHeader()
checkEq(hdr.right:GetText(), "8h", "Below 24h shows hours (8h)")
local warnR, warnG = hdr.rightColor[1], hdr.rightColor[2]
check(warnR > 0.9 and warnG < 0.8 and warnG > 0.4, "Below 24h uses warn color while quest not done")
hdr:FireScript("OnEnter")
checkEq(hdr.right._textColor[1], 0.92, "Hovering weekly header brightens countdown to the text color")
check(hdr.right._textColor[2] > warnG, "Hovering weekly header brightens green channel above warn")
check(_G.GameTooltip:NumLines() >= 2, "Hovering weekly header shows tooltip")
check(_G.GameTooltip._lines[2]:find("Time left to complete:", 1, true) ~= nil, "Active tooltip shows time left to complete")
hdr:FireScript("OnLeave")
checkEq(hdr.right._textColor[1], warnR, "Leaving weekly header restores warn color")
checkEq(hdr.right._textColor[2], warnG, "Leaving weekly header restores warn green channel")

-- Below 1h -> minutes + urgent red color
state.weeklyReset = 1850 -- 30m 50s
ns.QT_Refresh()
flushDue(1)
hdr = findWeeklyHeader()
checkEq(hdr.right:GetText(), "30m", "Below 1h shows minutes (30m)")
checkEq(hdr.rightColor[1], 1, "Below 1h uses red urgent color while not done")
checkEq(hdr.rightColor[2], 0.3, "Below 1h urgent red green channel")

-- Check single-timer boundary tick: 1850s -> step 60, rem 50, wait 51s
local tickTimer
for _, t in ipairs(timers) do
    if t.delay and t.delay > 1 then tickTimer = t end
end
check(tickTimer ~= nil, "Schedules weekly boundary timer")
checkEq(tickTimer and tickTimer.delay, 51, "Boundary timer waits exact seconds to next minute + 1s")

-- Repeated render inside same interval does not stack a second tick timer
local beforeLong = countPendingLongTimers()
ns.QT_Refresh()
flushDue(1)
checkEq(countPendingLongTimers(), beforeLong, "Repeated render does not stack a second weekly tick timer")

-- Fire the boundary timer with decreased time
state.now = state.now + 51
state.weeklyReset = 1799 -- 29m 59s
flushDue(1)
checkEq(hdr.right:GetText(), "29m", "Weekly tick updates countdown to 29m automatically")

-- 4. Available to pick up (not in log, not done)
state.inLog = false
state.done = false
state.weeklyReset = 12000 -- 3h
ns.QT_Refresh()
flushDue(1)
hdr = findWeeklyHeader()
check(hdr ~= nil, "Weekly header rendered when available to take")
checkEq(hdr.right:GetText(), "3h", "Available state shows remaining time in header")
check(hdr.rightColor[1] > 0.9 and hdr.rightColor[2] > 0.4, "Available < 24h uses warn color")

-- 5. Done this week (turned in): transition from in-log -> done
checkEq(ns.InitDB().quests.weeklyHideDone, true, "Hide weekly when done is on by default")
ns.InitDB().quests.weeklyHideDone = false
state.inLog = true
state.done = false
state.weeklyReset = 1800 -- 30m
ns.QT_Refresh()
flushDue(1)
state.inLog = false
state.done = true
ns.QT_Refresh()
flushDue(1)
hdr = findWeeklyHeader()
check(hdr ~= nil, "Weekly header rendered when done this week")
checkEq(hdr.right:GetText(), "Done this week - again in 30m", "Done state shows the full again-in text in header")
checkEq(hdr.text:GetText(), "Weekly", "Done state uses the short head label")
checkEq(ns.InitDB().quests.closed.weekly, true, "Done this week folds the weekly section by itself")
check(hdr.rightColor[1] < 0.85, "Done state uses calm dim color even < 1h")
hdr:FireScript("OnEnter")
check(_G.GameTooltip._lines[2]:find("Next weekly quest in:", 1, true) ~= nil, "Done tooltip shows next weekly quest time")
hdr:FireScript("OnLeave")

-- 6. Collapsed weekly section still shows timer in header
ns.InitDB().quests.closed.weekly = true
ns.QT_Refresh()
flushDue(1)
hdr = findWeeklyHeader()
check(hdr ~= nil, "Collapsed weekly header rendered")
checkEq(hdr.right:GetText(), "Done this week - again in 30m", "Collapsed weekly header still shows countdown")

-- 6a. "Hide weekly when done till reset": no Weekly section while done this week
ns.InitDB().quests.weeklyHideDone = true
ns.QT_Refresh()
flushDue(1)
check(findWeeklyHeader() == nil, "Done weekly is hidden with weeklyHideDone")
state.done = false
state.inLog = true
ns.QT_Refresh()
flushDue(1)
check(findWeeklyHeader() ~= nil, "Weekly in the log still shows with weeklyHideDone")
state.done = true
state.inLog = false
ns.InitDB().quests.weeklyHideDone = false
ns.QT_Refresh()
flushDue(1)
check(findWeeklyHeader() ~= nil, "Done weekly shows again with weeklyHideDone off")

-- 6b. A click opens it again and it stays open for this week; the reset unfolds it
ns.InitDB().quests.closed.weekly = nil
ns.QT_Refresh()
flushDue(1)
checkEq(ns.InitDB().quests.closed.weekly, nil, "Opened by hand stays open while done")
ns.InitDB().quests.closed.weekly = true
state.done = false
ns.InitDB().quests.weeklyDoneUntil = 1
ns.QT_Refresh()
flushDue(1)
checkEq(ns.InitDB().quests.closed.weekly, nil, "After the reset the weekly section opens again")

-- 6c. A weekly completed in the log but not turned in, gone after the reset, does not mark the new week done.
do
    local oldIsComplete = _G.C_QuestLog.IsComplete
    local base = state.serverTime
    state.weeklyReset = 3600
    state.inLog, state.done = true, false
    _G.C_QuestLog.IsComplete = function(id) return id == 96088 end
    ns.QT_Refresh()
    flushDue(1)
    state.inLog = false
    state.serverTime = base + 3601
    state.weeklyReset = 604800 - 3601
    _G.C_QuestLog.IsComplete = function() return false end
    ns.QT_Refresh()
    flushDue(1)
    checkEq(ns.InitDB().quests.weeklyDoneUntil, nil, "A completed weekly gone after the reset is not marked done this week")
    hdr = findWeeklyHeader()
    check(hdr ~= nil, "Weekly is offered again after a stale completion disappears")
    checkEq(hdr and hdr.right:GetText(), "6d", "Available weekly after the reset shows this week's countdown")
    _G.C_QuestLog.IsComplete = oldIsComplete
    state.serverTime = base
end

-- 7. Duplicate NPC & 9999 level deduplication
local targets = QT.lookTargets(96088)
checkEq(#targets, 3, "Titan Relics lookTargets deduplicates Shade of Eranikus to 3 total bosses")
checkEq(targets[1].id, 5709, "Titan Relics keeps real Shade of Eranikus (5709) instead of 218571")
checkEq(#targets[1].drops, 1, "Deduplicated Shade of Eranikus keeps single drop entry")

local revTargets = QT.lookTargets(99001)
checkEq(#revTargets, 1, "Reversed npcDrops deduplicates to 1 target")
checkEq(revTargets[1].id, 5709, "Reversed npcDrops upgrades 218571 (9999) to 5709 (lvl 55 with spawns)")

local sources = QT.itemSources(272026)
checkEq(#sources.npcs, 1, "itemSources deduplicates Shade of Eranikus to 1 source")
checkEq(sources.npcs[1].id, 5709, "itemSources keeps 5709 over 218571")

-- 8. Quest Details: weekly done note + active meta reset + standalone 9999 -> ??
state.weeklyReset = 377209 -- 4d 8h
state.inLog = false
state.done = true
ns.QT_ShowDetails(96088)
check(detailsContains("A new weekly quest will be available in 4d 8h"), "Completed weekly details shows reset time instead of 'It cannot be taken again'")
check(not detailsContains("cannot be taken again"), "Completed weekly details does not say 'cannot be taken again'")
check(detailsContains("Level 55"), "Quest Details shows Shade of Eranikus at Level 55")
check(not detailsContains("9999"), "Quest Details never renders 9999 level")

-- Normal completed quest still keeps standard already-done note
ns.QT_ShowDetails(100)
check(detailsContains("It cannot be taken again"), "Non-weekly completed quest still shows standard permanent-completion note")

-- Active weekly details meta shows Resets in 4d 8h
state.inLog = true
state.done = false
ns.QT_ShowDetails(96088)
check(detailsContains("Resets in 4d 8h"), "Active weekly Quest Details meta shows Resets in 4d 8h")

-- Standalone 9999 NPC (no non-9999 duplicate) renders as Level ?? instead of Level 9999
ns.QT_ShowDetails(99002)
check(detailsContains("Level ??"), "Standalone 9999 NPC renders as Level ??")
check(not detailsContains("9999"), "Standalone 9999 NPC never shows 9999")


-- Routes are paired with objectives even when the quest text spells an item differently.
do
    local routes = QT.parseWeeklyRoutes("Acquire Nefarian's Remit from General Drakkisath in Blackrock Spire, Overseer's License from Overlord Wyrmthalak in Blackrock Spire, and Bronzebeard Wedding Contract from Emperor Thaurissan in Blackrock Depths, and bring them to Pix Xizzix in Booty Bay.")
    checkEq(#routes, 3, "three routes parsed")
    local m = QT.weeklyAssign(1, { "Nefarion's Remit: 0/1", "Overseer's License: 0/1", "Bronzebeard Wedding Contract: 0/1" }, routes)
    checkEq(m[1] and m[1].boss, "General Drakkisath", "misspelt item still gets its boss")
    checkEq(m[2] and m[2].dungeon, "Blackrock Spire", "exact item keeps its dungeon")
    checkEq(m[3] and m[3].boss, "Emperor Thaurissan", "third item matched")
    local o = QT.weeklyAssign(2, { "Bronzebeard Wedding Contract: 0/1", "Nefarion's Remit: 0/1" }, routes)
    checkEq(o[2] and o[2].boss, "General Drakkisath", "order of objectives does not matter")
    local w = QT.weeklyAssign(3, { "Totally Different: 0/1", "Overseer's License: 0/1", "Other Thing: 0/1" }, routes)
    checkEq(w[2] and w[2].boss, "Overlord Wyrmthalak", "names win over list order")
end

-- Every In Demand variant parses: with the dungeon in each part, with "Travel to X", and with no dungeon at all.
do
    local titan = QT.parseWeeklyRoutes("Acquire Ysera's Tear from the Shade of Eranikus in the Sunken Temple, a Mark of Xavius from Varrox Bleakhoof in Blackmaw Hold, and Freya's Sigil from Nanaya in the Shaper's Terrace, and bring them to Pix Xizzix in Booty Bay.")
    checkEq(#titan, 3, "Titan Relics: three routes")
    checkEq(titan[1].boss, "Shade of Eranikus", "Titan Relics: boss without 'the'")
    checkEq(titan[1].dungeon, "Sunken Temple", "Titan Relics: dungeon without 'the'")
    checkEq(titan[2].item, "Mark of Xavius", "Titan Relics: item without 'a'")
    local elven = QT.parseWeeklyRoutes("Travel to Dire Maul to acquire a Felvine Seed from Alzzin the Wildshaper, an Ancient Memento from Prince Tortheldrin, and an Earthstone Diamond Pinky Ring from King Gordok, and bring them to Pix Xizzix in Booty Bay.")
    checkEq(#elven, 3, "Elven Curiosities: three routes")
    checkEq(elven[2].dungeon, "Dire Maul", "Elven Curiosities: the 'Travel to' dungeon is the default")
    checkEq(elven[3].boss, "King Gordok", "Elven Curiosities: boss")
    local plague = QT.parseWeeklyRoutes("Acquire Headmaster's Records from Darkmaster Gandling, Grain Shipment Orders from Baron Rivendare, and Dathrohan's Correspondence from Grand Crusader Saidan Dathrohan, and bring them to Pix Xizzix in Booty Bay.")
    checkEq(#plague, 3, "Plague Records: three routes")
    checkEq(plague[2].boss, "Baron Rivendare", "Plague Records: boss without a dungeon in the text")
    checkEq(plague[2].dungeon, nil, "Plague Records: dungeon left to the Dungeon Journal")
    local m = QT.weeklyAssign(4, { "Headmaster's Records: 0/1", "Grain Shipment Records: 0/1", "Dathrohan's Correspondence: 0/1" }, plague)
    checkEq(m[2] and m[2].boss, "Baron Rivendare", "Plague Records: 'Orders' vs 'Records' still matched")
    checkEq(m[3] and m[3].boss, "Grand Crusader Saidan Dathrohan", "Plague Records: third item matched")
end

print(("Weekly Timer Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
