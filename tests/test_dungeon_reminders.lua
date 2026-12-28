-- Unit tests for dungeon entrance/exit reminders and instance quest filtering.
-- Run with: lua.exe tests/test_dungeon_reminders.lua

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

local function makeRegion(kind)
    local r = {
        _kind = kind, _shown = true, _alpha = 1, _points = {}, _text = "",
        _width = 120, _height = 14, _font = { "Fonts\\FRIZQT__.TTF", 12, "" },
    }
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

local eventFrames, timers = {}, {}

local function makeFrame(ftype, name, parent, template)
    local f = makeRegion(ftype)
    f._name = name
    f._scripts, f._hooks, f._events = {}, {}, {}
    f._lines = {}
    f._width, f._height = 300, 200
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
    inInstance = false,
    instanceType = "none",
    instanceName = nil,
    instanceID = 0,
    zoneText = "Westfall",
    mapID = 1436,
    mapType = 3,
    dead = false,
    said = {},
}

local function setupAddon()
    eventFrames, timers = {}, {}
    state.said = {}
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
    _G.GetTime = function() return 100 end
    _G.UnitRace = function() return "Human", "Human", 1 end
    _G.UnitClass = function() return "Warrior", "WARRIOR", 1 end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.UnitLevel = function() return 20 end
    _G.UnitIsDeadOrGhost = function() return state.dead end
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
    _G.IsInInstance = function() return state.inInstance, state.instanceType end
    _G.GetInstanceInfo = function()
        if state.inInstance then
            return state.instanceName, state.instanceType, 1, "Normal", 5, 0, false, state.instanceID
        end
        return "Azeroth", "none", 0, "", 0, 0, false, 0
    end
    _G.GetRealZoneText = function() return state.zoneText end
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
        After = function(_, fn) timers[#timers + 1] = { fn = fn } end,
        NewTicker = function() return { Cancel = function() end } end,
    }
    _G.C_Map = {
        GetBestMapForUnit = function() return state.mapID end,
        GetMapInfo = function() return { name = state.zoneText, mapID = state.mapID, mapType = state.mapType } end,
        GetAreaInfo = function(id)
            if id == 1581 then return "The Deadmines" end
            if id == 40 then return "Westfall" end
            return nil
        end,
        GetPlayerMapPosition = function() return nil end,
    }
    _G.C_QuestLog = {
        GetNumQuestLogEntries = function() return 5 end,
        GetInfo = function(i)
            local entries = {
                { title = "Westfall", isHeader = true },
                { questID = 12, title = "The People's Militia", level = 15, isHeader = false, isOnMap = true },
                { questID = 22, title = "Goretusk Liver Pie", level = 16, isHeader = false, isOnMap = true },
                { title = "The Deadmines", isHeader = true },
                { questID = 166, title = "The Defias Brotherhood", level = 22, isHeader = false, isOnMap = false },
            }
            return entries[i]
        end,
        IsOnQuest = function(id) return id == 12 or id == 22 or id == 166 end,
        IsQuestFlaggedCompleted = function() return false end,
        IsComplete = function() return false end,
        IsFailed = function() return false end,
        GetQuestObjectives = function() return {} end,
        GetTitleForQuestID = function(id)
            if id == 12 then return "The People's Militia" end
            if id == 22 then return "Goretusk Liver Pie" end
            if id == 166 then return "The Defias Brotherhood" end
        end,
        GetNumQuestLogRewards = function() return 0 end,
        GetNumQuestLogChoices = function() return 0 end,
    }
    _G.GetNumQuestLogRewards = _G.C_QuestLog.GetNumQuestLogRewards
    _G.GetNumQuestLogChoices = _G.C_QuestLog.GetNumQuestLogChoices
    _G.C_AddOns = { IsAddOnLoaded = function() return false end, GetAddOnMetadata = function() return "1.0.0.38" end }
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
    _G.WorldMapFrame.GetMapID = function() return state.mapID end
    _G.WorldMapFrame.GetCanvas = function() return makeFrame("Frame") end
    _G.ObjectiveTrackerFrame = makeFrame("Frame", "ObjectiveTrackerFrame")
    for _, fnName in ipairs({ "GameFontHighlightSmall", "GameFontHighlight", "GameFontNormal", "GameFontNormalLarge" }) do
        local fo = makeRegion("Font"); fo:SetFont("Fonts\\FRIZQT__.TTF", 12, ""); _G[fnName] = fo
    end

    _G.LibQuestieDB = {
        RequireContract = function() return true end,
        Enum = { raceMaskById = { [1] = 1 }, classMaskById = { [1] = 1 } },
        Quest = {
            Get = function(id, key)
                if id == 12 and key == "zoneOrSort" then return 40 end
                if id == 22 and key == "zoneOrSort" then return 40 end
                if id == 166 and key == "zoneOrSort" then return 1581 end
            end,
            GetAllIds = function() return { 12, 22, 166 } end,
        },
        Npc = { Get = function() return nil end },
        Object = { Get = function() return nil end },
        Item = { Get = function() return nil end },
        Support = {
            Get = function(name)
                if name == "ZoneDB" then
                    return {
                        private = {
                            areaIdToUiMapId = { [40] = 1436, [1581] = 291 },
                            -- Map 999 is an outdoor mine/cave subzone whose parent is Westfall (40),
                            -- and map 290 is the outdoor Deadmines entrance mapped to 1581.
                            uiMapIdToAreaId = { [1436] = 40, [291] = 1581, [290] = 1581, [999] = 9990 },
                            subZoneToParentZone = { [9990] = 40 },
                            dungeons = { [1581] = { "The Deadmines", {} } },
                        },
                        instanceIdToAreaId = { [36] = 1581 },
                    }
                end
                return {}
            end,
        },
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
    ns.say = function(msg) state.said[#state.said + 1] = msg end
    load("Theme.lua")
    load("QuestTracker.lua")

    for _, f in ipairs(eventFrames["PLAYER_LOGIN"] or {}) do
        f:FireScript("OnEvent", "PLAYER_LOGIN")
    end
    return ns
end

local function flushTimers()
    local batch = timers
    timers = {}
    for _, t in ipairs(batch) do t.fn() end
end

local function fireZone(ev, ...)
    for _, f in ipairs(eventFrames[ev] or {}) do
        f:FireScript("OnEvent", ev, ...)
    end
    flushTimers()
    flushTimers()
end

-- Case 1: Walking through outdoor dungeon entrance (map 290 -> dungeon area 1581, not inInstance)
-- then stepping into a custom dungeon (inInstance=true, instanceID=2959, area=nil).
setupAddon()
state.inInstance = false
state.instanceType = "none"
state.zoneText = "The Deadmines"
state.mapID = 290
state.mapType = 3
fireZone("ZONE_CHANGED_NEW_AREA")
check(#state.said == 0, "No message while outside dungeon entrance")

state.inInstance = true
state.instanceType = "party"
state.instanceName = "Custom Forever Dungeon"
state.instanceID = 2959
state.zoneText = "Westfall" -- stale or outer zone text
state.mapID = 999
state.mapType = 4 -- Dungeon mapType whose mapped area resolves to Westfall (40)
fireZone("PLAYER_ENTERING_WORLD", false, false)
check(#state.said == 0, "Entering custom dungeon does NOT fire unfinished-quest warning for outdoor quests")

-- Leaving the custom dungeon should NOT report Westfall outdoor quests either!
state.inInstance = false
state.instanceType = "none"
state.instanceName = nil
state.instanceID = 0
state.zoneText = "Westfall"
state.mapID = 1436
state.mapType = 3
fireZone("PLAYER_ENTERING_WORLD", false, false)
check(#state.said == 0, "Leaving custom dungeon does NOT report unrelated Westfall quests")

-- Case 2: Entering a standard dungeon (The Deadmines) after walking through entrance cave (map 290)
-- with an unfinished Deadmines quest (166) and two Westfall quests (12, 22).
setupAddon()
state.inInstance = false
state.instanceType = "none"
state.zoneText = "The Deadmines"
state.mapID = 290
state.mapType = 3
fireZone("ZONE_CHANGED_NEW_AREA")

state.inInstance = true
state.instanceType = "party"
state.instanceName = "The Deadmines"
state.instanceID = 36
state.zoneText = "The Deadmines"
state.mapID = 291
state.mapType = 4
fireZone("PLAYER_ENTERING_WORLD", false, false)
check(#state.said == 0, "Entering The Deadmines does not fire left-dungeon warning")

-- Leaving The Deadmines alive SHOULD warn ONLY about The Defias Brotherhood (166), not Westfall quests.
state.inInstance = false
state.instanceType = "none"
state.instanceName = nil
state.instanceID = 0
state.zoneText = "Westfall"
state.mapID = 1436
state.mapType = 3
fireZone("PLAYER_ENTERING_WORLD", false, false)
check(#state.said == 1, "Leaving The Deadmines alive with unfinished quest prints one warning")
if state.said[1] then
    check(state.said[1]:find("The Defias Brotherhood", 1, true) ~= nil, "Warning includes Deadmines quest")
    check(state.said[1]:find("People's Militia", 1, true) == nil, "Warning excludes unrelated Westfall quest 12")
    check(state.said[1]:find("Goretusk Liver Pie", 1, true) == nil, "Warning excludes unrelated Westfall quest 22")
end

-- With quest links loaded the warning names each quest as a clickable link.
local linked = setupAddon()
linked.QL_ChatLink = function(id, _, title) return "|Hquest:" .. id .. "|h[" .. title .. "]|h" end
state.inInstance, state.instanceType, state.instanceName, state.instanceID = true, "party", "The Deadmines", 36
state.zoneText, state.mapID, state.mapType = "The Deadmines", 291, 4
fireZone("PLAYER_ENTERING_WORLD", false, false)
state.inInstance, state.instanceType, state.instanceName, state.instanceID = false, "none", nil, 0
state.zoneText, state.mapID, state.mapType = "Westfall", 1436, 3
fireZone("PLAYER_ENTERING_WORLD", false, false)
check(state.said[1] and state.said[1]:find("|Hquest:166|h[The Defias Brotherhood]|h", 1, true) ~= nil,
    "Warning links the quest")

-- Case 3: Leaving while dead/ghost suppresses warning cleanly.
setupAddon()
state.inInstance = true
state.instanceType = "party"
state.instanceName = "The Deadmines"
state.instanceID = 36
state.zoneText = "The Deadmines"
state.mapID = 291
state.mapType = 4
fireZone("PLAYER_ENTERING_WORLD", false, false)

state.dead = true
state.inInstance = false
state.instanceType = "none"
state.instanceName = nil
state.instanceID = 0
state.zoneText = "Westfall"
state.mapID = 1436
state.mapType = 3
fireZone("PLAYER_ENTERING_WORLD", false, false)
check(#state.said == 0, "Leaving dungeon as ghost suppresses warning")

print(("Dungeon Reminder Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
