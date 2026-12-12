-- Unit tests: Magical Awareness (Elemental Attractor / Arcane Censer buff) is lost on death and must be used again.
-- Run with: lua.exe tests/test_keep_used_death.lua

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
    function f:SetFrameStrata(s) self._strata = s end
    function f:GetFrameStrata() return self._strata or "MEDIUM" end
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
    _G.GetTime = function() return state.gameTime or 100 end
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
    _G.GetItemCount = function(id) return (state.items and state.items[id]) or 0 end
    _G.GetItemSpell = function() return nil end
    _G.GetItemCooldown = function() return 0, 0, 1 end
    _G.C_Container = { GetItemCooldown = function() return state.cdStart or 0, state.cdStart and 3600 or 0, 1 end }
    _G.GetServerTime = function() return state.serverTime or 1000000 end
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
    state.ns = ns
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

-- Auras cannot be read (as in a dungeon): only the kept end time and the item's cooldown count.
local ATTRACTOR, BUFF = 281371, 1297774
local function setupKeep()
    state.items = { [ATTRACTOR] = 1 }
    state.serverTime, state.gameTime, state.cdStart = 1000000, 5000, nil
    setupAddon()
    _G.C_Secrets = { ShouldAurasBeSecret = function() return true end }
end
local function untilOf() return state.ns.QT.settings().buffUntil[ATTRACTOR] end

-- 1. Used: the buff is up for 2 hours.
setupKeep()
state.cdStart = state.gameTime
fireZone("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", BUFF)
check(untilOf() == state.serverTime + 7200, "Using the attractor keeps the buff for 2 hours")

-- 2. Died: the buff is off.
state.serverTime, state.gameTime = state.serverTime + 600, state.gameTime + 600
state.dead = true
fireZone("PLAYER_DEAD")
check(untilOf() == 0, "Dying takes the buff off")

-- 3. Released and entering the dungeon again: the cooldown from before the death does not bring it back.
state.serverTime, state.gameTime = state.serverTime + 60, state.gameTime + 60
state.inInstance, state.instanceType, state.instanceName, state.instanceID = true, "party", "The Deadmines", 36
fireZone("PLAYER_ENTERING_WORLD", false, false)
check(untilOf() == 0, "A cooldown started before the death does not count as the buff")
state.dead = false
fireZone("PLAYER_ALIVE")
fireZone("PLAYER_UNGHOST")
check(untilOf() == 0, "Back alive the buff is still off (to be used again)")

-- 4. Used again after the revive: the buff is up again.
state.serverTime, state.gameTime = state.serverTime + 30, state.gameTime + 30
state.cdStart = state.gameTime
fireZone("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-2", BUFF)
check(untilOf() == state.serverTime + 7200, "Using it again after the revive puts the buff back")
fireZone("PLAYER_ENTERING_WORLD", false, false)
check(untilOf() == state.serverTime + 7200, "A cooldown started after the death counts as the buff")

print(("Keep Used Death Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
