-- Unit tests for quest item "use now" alerts and target/zone filtering.
-- Run with: lua.exe tests/test_item_alert.lua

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
    function r:SetDesaturated() end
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
        local ag = { _playing = false }
        function ag:SetLooping() end
        function ag:CreateAnimation()
            return { SetFromAlpha = function() end, SetToAlpha = function() end, SetDuration = function() end }
        end
        function ag:Play() self._playing = true end
        function ag:Stop() self._playing = false end
        function ag:IsPlaying() return self._playing end
        return ag
    end
    return r
end

local eventFrames, timers, tickers = {}, {}, {}

local function makeFrame(ftype, name, parent, template)
    local f = makeRegion(ftype)
    f._name = name
    f._scripts, f._hooks, f._events = {}, {}, {}
    f._lines = {}
    f._width, f._height = 300, 200
    if name then _G[name] = f end
    -- (the game: a protected frame cannot be anchored to a region - a texture or a font string)
    if template and template:find("Secure") then
        local plain = f.SetPoint
        function f:SetPoint(point, rel, ...)
            if type(rel) == "table" and (rel._kind == "Texture" or rel._kind == "FontString") then
                error("Cannot anchor protected frames to regions", 2)
            end
            return plain(self, point, rel, ...)
        end
    end
    function f:RegisterEvent(ev)
        self._events[ev] = true
        eventFrames[ev] = eventFrames[ev] or {}
        eventFrames[ev][#eventFrames[ev] + 1] = self
    end
    function f:RegisterUnitEvent(ev) self:RegisterEvent(ev) end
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
    function f:GetFrameStrata() return "HIGH" end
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
    function f:SetAttribute(k, v) self._attrs = self._attrs or {}; self._attrs[k] = v end
    function f:GetAttribute(k) return self._attrs and self._attrs[k] end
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
    function f:CreateMaskTexture() return makeRegion("MaskTexture") end
    function f:AddMaskTexture() end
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

local state

local function resetState()
    state = {
        time = 100,
        inInstance = false,
        instanceType = "none",
        instanceName = nil,
        instanceID = 0,
        zoneText = "Orgrimmar",
        mapID = 1454,
        mapType = 3,
        resting = true,
        playerPos = { x = 0.50, y = 0.50 }, -- Orgrimmar
        logEntries = {},
        tracked = {},
        objectives = {},
        specialItems = {},
        specialRange = {},
        itemCounts = {},
        itemSpells = {},
        itemNames = {},
        itemUsable = {},
        itemRange = {},
        quests = {},
        npcs = {},
        objects = {},
        items = {},
        target = nil, -- { name, guid, isPlayer, playerControlled, otherPet, friend, canAttack, combat, dead, close }
    }
end

local function flushTimers()
    local batch = timers
    timers = {}
    for _, t in ipairs(batch) do t.fn() end
end

local function fireEvent(ev, ...)
    for _, f in ipairs(eventFrames[ev] or {}) do
        f:FireScript("OnEvent", ev, ...)
    end
    flushTimers()
end

local ns_ref
local function setupAddon()
    eventFrames, timers, tickers = {}, {}, {}
    resetState()

    -- Default quests:
    -- 91685: "Ley of the Land" (Azshara = 16), item 247238 (Mana-Siphoning Wand), o[3] Tear of Mennar (246938) from Celegos (247972) in Azshara.
    -- 3520: "Screecher Spirits" (Feralas = 357), item 10699 (Yeh'kinya's Bramble), extraObjectives targeting 5307 (Vale Screecher).
    -- 50001: "Rift Survey" (Azshara = 16), item 50011, o[2] object 50021 in Azshara at (40, 60).
    -- 50002: "Hunter Path" (zoneOrSort = -261, no spawns).
    state.quests = {
        [91685] = {
            name = "Ley of the Land",
            zoneOrSort = 16,
            sourceItemId = 247238,
            startedBy = { { 247473 } },
            finishedBy = { { 247473 } },
            objectives = { nil, nil, { { 246938, nil, 0 } } },
        },
        [3520] = {
            name = "Screecher Spirits",
            zoneOrSort = 357,
            sourceItemId = 10699,
            objectives = { nil, nil, { { 10695, "Screecher Spirit", 0 } } },
            extraObjectives = { { { [357] = { { 55, 45 } } }, nil, "Use Yeh'kinya's Bramble", 1, { { "monster", 5307 } } } },
        },
        [50001] = {
            name = "Rift Survey",
            zoneOrSort = 16,
            sourceItemId = 50011,
            objectives = { nil, { { 50021, "Ley Conduit" } } },
        },
        [50002] = {
            name = "Hunter Path",
            zoneOrSort = -261,
            sourceItemId = 50012,
            objectives = { nil, nil, { { 50022, nil, 0 } } },
        },
    }
    state.items = {
        [246938] = { name = "Tear of Mennar", npcDrops = { 247972 } },
        [10695] = { name = "Screecher Spirit", npcDrops = { 5307 } },
        [50022] = { name = "Wild Mark" },
    }
    state.npcs = {
        [247972] = { name = "Celegos", zoneID = 16, spawns = { [16] = { { 38, 81 } } } },
        [247473] = { name = "Izvi Gildfizz", zoneID = 16, spawns = { [16] = { { 22, 51 } } }, friendlyToFaction = "H" },
        [8719] = { name = "Auctioneer Wabang", zoneID = 1637, spawns = { [1637] = { { 55, 62 } } }, friendlyToFaction = "H" },
        [3296] = { name = "Orgrimmar Grunt", zoneID = 1637, spawns = { [1637] = { { 50, 50 } } }, friendlyToFaction = "H" },
        [5307] = { name = "Vale Screecher", zoneID = 357, spawns = { [357] = { { 55, 45 } } } },
        [248001] = { name = "Azshara Naga", zoneID = 16, spawns = { [16] = { { 40, 75 } } } },
    }
    state.objects = {
        [50021] = { name = "Ley Conduit", zoneID = 16, spawns = { [16] = { { 40, 60 } } } },
    }
    state.itemCounts = { [247238] = 1, [10699] = 1, [50011] = 1, [50012] = 1 }
    state.itemSpells = { [247238] = "Siphon Mana", [10699] = "Bramble", [50011] = "Survey", [50012] = "Track" }
    state.itemNames = {
        [247238] = "Mana-Siphoning Wand",
        [10699] = "Yeh'kinya's Bramble",
        [50011] = "Ley Surveyor",
        [50012] = "Hunter Totem",
    }
    state.itemUsable = { [247238] = true, [10699] = true, [50011] = true, [50012] = true }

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
    _G.GetTime = function() return state.time end
    _G.UnitRace = function() return "Tauren", "Tauren", 6 end
    _G.UnitClass = function() return "Hunter", "HUNTER", 3 end
    _G.UnitFactionGroup = function() return "Horde" end
    _G.UnitLevel = function() return 54 end
    _G.UnitIsDeadOrGhost = function() return false end
    _G.UnitOnTaxi = function() return false end
    _G.IsMounted = function() return false end
    _G.IsResting = function() return state.resting end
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
        return "Kalimdor", "none", 0, "", 0, 0, false, 0
    end
    _G.GetRealZoneText = function() return state.zoneText end
    _G.PlaySound = function() end
    _G.SOUNDKIT = { MAP_PING = 1, IG_QUEST_LIST_COMPLETE = 2, RAID_WARNING = 8959 }
    _G.GetQuestDifficultyColor = function() return { r = 1, g = 0.82, b = 0 } end
    _G.GetItemIcon = function() return 134400 end
    _G.GetItemCount = function(id) return state.itemCounts[id] or 0 end
    _G.GetItemSpell = function(id) return state.itemSpells[id] end
    _G.GetItemInfo = function(id)
        local t = state.itemInfo and state.itemInfo[id]
        if t then return table.unpack(t, 1, 14) end
        return state.itemNames[id]
    end
    _G.GetItemCooldown = function() return 0, 0, 1 end
    _G.IsUsableItem = function(id) return state.itemUsable[id], false end
    _G.IsItemInRange = function(id, unit)
        if unit == "target" and state.target then
            return state.itemRange[id]
        end
        return nil
    end
    _G.CheckInteractDistance = function(unit)
        if unit == "target" and state.target then return state.target.close ~= false end
        return false
    end
    _G.GetQuestLogSpecialItemInfo = function(idx)
        return state.specialItems[idx]
    end
    _G.IsQuestLogSpecialItemInRange = function(idx)
        return state.specialRange[idx]
    end
    _G.C_Container = { GetItemCooldown = function() return 0, 0, 1 end }
    _G.C_Item = {
        GetItemCount = _G.GetItemCount,
        GetItemSpell = _G.GetItemSpell,
        GetItemNameByID = function(id) return state.itemNames[id] end,
        GetItemIconByID = function() return 134400 end,
        IsUsableItem = _G.IsUsableItem,
        IsItemInRange = _G.IsItemInRange,
    }
    _G.UnitExists = function(u) return u == "player" or (u == "target" and state.target ~= nil) end
    _G.UnitName = function(u)
        if u == "player" then return "Tester" end
        if u == "target" and state.target then return state.target.name end
        return nil
    end
    _G.UnitGUID = function(u)
        if u == "target" and state.target then return state.target.guid end
        return nil
    end
    _G.UnitIsPlayer = function(u)
        if u == "target" and state.target then return state.target.isPlayer == true end
        return u == "player"
    end
    _G.UnitPlayerControlled = function(u)
        if u == "target" and state.target then return state.target.playerControlled == true end
        return u == "player"
    end
    _G.UnitIsOtherPlayersPet = function(u)
        if u == "target" and state.target then return state.target.otherPet == true end
        return false
    end
    _G.UnitIsFriend = function(a, b)
        if a == "player" and b == "target" and state.target then return state.target.friend == true end
        return false
    end
    _G.UnitCanAttack = function(a, b)
        if a == "player" and b == "target" and state.target then return state.target.canAttack == true end
        return false
    end
    _G.UnitAffectingCombat = function(u)
        if u == "target" and state.target then return state.target.combat == true end
        return false
    end
    _G.UnitIsDead = function(u)
        if u == "target" and state.target then return state.target.dead == true end
        return false
    end
    _G.CreateColor = function(r1, g1, b1, a1) return { r = r1, g = g1, b = b1, a = a1 } end
    _G.CreateFont = function(name) local fo = makeRegion("Font"); _G[name] = fo; return fo end
    _G.CreateFrame = makeFrame
    _G.hooksecurefunc = function() end
    _G.RAID_CLASS_COLORS = { HUNTER = { r = 0.67, g = 0.83, b = 0.45 } }
    _G.C_Timer = {
        After = function(_, fn) timers[#timers + 1] = { fn = fn } end,
        NewTicker = function(interval, fn)
            local t = { interval = interval, fn = fn, cancelled = false }
            function t:Cancel() self.cancelled = true end
            tickers[#tickers + 1] = t
            return t
        end,
    }
    _G.CreateVector2D = function(x, y)
        local v = { x = x, y = y }
        function v:SetXY(nx, ny) self.x, self.y = nx, ny end
        function v:GetXY() return self.x, self.y end
        return v
    end
    _G.C_Map = {
        GetBestMapForUnit = function() return state.mapID end,
        GetMapInfo = function() return { name = state.zoneText, mapID = state.mapID, mapType = state.mapType } end,
        GetAreaInfo = function(id)
            if id == 1637 then return "Orgrimmar" end
            if id == 16 then return "Azshara" end
            if id == 357 then return "Feralas" end
            if id == 2437 then return "Ragefire Chasm" end
            return nil
        end,
        GetPlayerMapPosition = function()
            local p = state.playerPos
            if not p then return nil end
            return { GetXY = function() return p.x, p.y end }
        end,
        GetWorldPosFromMapPos = function(mapID, vec)
            -- Simple linear world coords in yards on Kalimdor (cont = 1): 1% = 40 yd
            local x, y = vec:GetXY()
            if mapID == 1447 then -- Azshara
                return 1, _G.CreateVector2D(x * 4000, y * 4000)
            elseif mapID == 1454 then -- Orgrimmar
                return 1, _G.CreateVector2D(8000 + x * 1000, 8000 + y * 1000)
            elseif mapID == 1444 then -- Feralas
                return 1, _G.CreateVector2D(12000 + x * 4000, 12000 + y * 4000)
            end
            return nil
        end,
    }
    _G.C_QuestLog = {
        GetNumQuestLogEntries = function() return #state.logEntries end,
        GetInfo = function(i) return state.logEntries[i] end,
        GetLogIndexForQuestID = function(id)
            for i, e in ipairs(state.logEntries) do
                if not e.isHeader and e.questID == id then return i end
            end
        end,
        GetQuestWatchType = function(id) return state.tracked[id] and 1 or nil end,
        IsOnQuest = function(id)
            for _, e in ipairs(state.logEntries) do
                if not e.isHeader and e.questID == id then return true end
            end
            return false
        end,
        IsQuestFlaggedCompleted = function() return false end,
        IsComplete = function() return false end,
        IsFailed = function() return false end,
        GetQuestObjectives = function(id) return state.objectives[id] or {} end,
        GetTitleForQuestID = function(id) return state.quests[id] and state.quests[id].name end,
        GetNumQuestLogRewards = function() return 0 end,
        GetNumQuestLogChoices = function() return 0 end,
    }
    _G.GetNumQuestLogRewards = _G.C_QuestLog.GetNumQuestLogRewards
    _G.GetNumQuestLogChoices = _G.C_QuestLog.GetNumQuestLogChoices
    _G.C_AddOns = { IsAddOnLoaded = function() return false end, GetAddOnMetadata = function() return "1.0.0.99" end }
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
        Enum = { raceMaskById = { [6] = 32 }, classMaskById = { [3] = 4 } },
        Quest = {
            Get = function(id, key) return state.quests[id] and state.quests[id][key] end,
            GetAllIds = function() return { 91685, 3520, 50001, 50002 } end,
        },
        Npc = { Get = function(id, key) return state.npcs[id] and state.npcs[id][key] end },
        Object = { Get = function(id, key) return state.objects[id] and state.objects[id][key] end },
        Item = { Get = function(id, key) return state.items[id] and state.items[id][key] end },
        Support = {
            Get = function(name)
                if name == "ZoneDB" then
                    return {
                        private = {
                            areaIdToUiMapId = { [1637] = 1454, [16] = 1447, [357] = 1444, [2437] = 213 },
                            uiMapIdToAreaId = { [1454] = 1637, [1447] = 16, [1444] = 357, [213] = 2437 },
                            subZoneToParentZone = {},
                            dungeons = { [2437] = { "Ragefire Chasm", {} } },
                        },
                        instanceIdToAreaId = { [389] = 2437 },
                    }
                end
                return {}
            end,
        },
    }

    local ns = {}
    ns_ref = ns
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
    load("QuestTracker.lua")

    fireEvent("PLAYER_LOGIN")
end

local function resetAlert()
    local af = _G.QuestTrackerProAlertFrame
    if af then af:Hide() end
    local big = _G.QuestTrackerProItemNow
    if big then big:Hide() end
end

local function runCheckNow()
    -- Run checkNow ticker and target change event
    for _, t in ipairs(tickers) do
        if t.interval == 0.25 and not t.cancelled then t.fn() end
    end
end

-- 1. Repro: In Orgrimmar with "Ley of the Land" (Azshara) tracked, targeting player "Haze" must NOT alert.
setupAddon()
state.logEntries = {
    { title = "Azshara", isHeader = true },
    { questID = 91685, title = "Ley of the Land", level = 54, isHeader = false, isOnMap = false },
}
state.tracked[91685] = true
state.objectives[91685] = { { text = "Tear of Mennar: 0/1", finished = false } }
state.specialItems[2] = "|Hitem:247238::::::::54|h[Mana-Siphoning Wand]|h"
state.specialRange[2] = 1
fireEvent("PLAYER_ENTERING_WORLD", true, false)

state.target = {
    name = "Haze",
    guid = "Player-4455-00001234",
    isPlayer = true,
    playerControlled = true,
    friend = true,
    canAttack = false,
    combat = false,
    dead = false,
    close = true,
}
fireEvent("PLAYER_TARGET_CHANGED")
runCheckNow()
local af = _G.QuestTrackerProAlertFrame
local big = _G.QuestTrackerProItemNow
check(af ~= nil and not af:IsShown(), "In Orgrimmar targeting player Haze with Azshara quest does NOT show alert")
check(big ~= nil and not big:IsShown(), "In Orgrimmar targeting player Haze with Azshara quest does NOT show big item button")

-- 2. In Orgrimmar targeting a friendly NPC (Auctioneer Wabang) or neutral mob with Azshara quest must NOT alert.
state.target = {
    name = "Auctioneer Wabang",
    guid = "Creature-0-1-1-1-8719-1",
    isPlayer = false,
    playerControlled = false,
    friend = true,
    canAttack = false,
    combat = false,
    dead = false,
    close = true,
}
fireEvent("PLAYER_TARGET_CHANGED")
check(not af:IsShown(), "In Orgrimmar targeting Auctioneer Wabang with Azshara quest does NOT show alert")

state.target = {
    name = "Training Dummy",
    guid = "Creature-0-1-1-1-31144-1",
    isPlayer = false,
    playerControlled = false,
    friend = false,
    canAttack = true,
    combat = false,
    dead = false,
    close = true,
}
fireEvent("PLAYER_TARGET_CHANGED")
check(not af:IsShown(), "In Orgrimmar targeting attackable NPC with Azshara quest does NOT show alert")

-- 3. Unknown-zone quest (zoneOrSort = -261, no spawns) while resting in Orgrimmar (not on map) must NOT alert.
state.logEntries = {
    { title = "Hunter", isHeader = true },
    { questID = 50002, title = "Hunter Path", level = 54, isHeader = false, isOnMap = false },
}
state.tracked = { [50002] = true }
state.objectives[50002] = { { text = "Wild Mark: 0/1", finished = false } }
state.specialItems = { [2] = "|Hitem:50012::::::::54|h[Hunter Totem]|h" }
state.specialRange = { [2] = 1 }
fireEvent("QUEST_LOG_UPDATE")
fireEvent("PLAYER_TARGET_CHANGED")
check(not af:IsShown(), "Unknown-zone quest while resting in Orgrimmar (isOnMap=false) does NOT alert")

-- 4. Move to Azshara with "Ley of the Land": players, pets, quest givers, friendly NPCs, and live combat mobs do NOT alert.
setupAddon()
state.inInstance = false
state.zoneText = "Azshara"
state.mapID = 1447
state.resting = false
state.playerPos = { x = 0.40, y = 0.75 }
state.logEntries = {
    { title = "Azshara", isHeader = true },
    { questID = 91685, title = "Ley of the Land", level = 54, isHeader = false, isOnMap = true },
}
state.objectives[91685] = { { text = "Tear of Mennar: 0/1", finished = false } }
state.specialItems[2] = "|Hitem:247238::::::::54|h[Mana-Siphoning Wand]|h"
state.specialRange[2] = 1
fireEvent("PLAYER_ENTERING_WORLD", true, false)

-- 4a: Player in Azshara
state.target = {
    name = "Haze",
    guid = "Player-4455-00001234",
    isPlayer = true,
    playerControlled = true,
    friend = true,
    canAttack = false,
    close = true,
}
fireEvent("PLAYER_TARGET_CHANGED")
af = _G.QuestTrackerProAlertFrame
big = _G.QuestTrackerProItemNow
check(not af:IsShown(), "In Azshara targeting player Haze does NOT show alert")

-- 4b: Hunter pet / player-controlled companion in Azshara
state.target = {
    name = "Cat",
    guid = "Pet-0-1-1-1-999-1",
    isPlayer = false,
    playerControlled = true,
    otherPet = true,
    friend = true,
    canAttack = false,
    close = true,
}
fireEvent("PLAYER_TARGET_CHANGED")
check(not af:IsShown(), "In Azshara targeting a player pet does NOT show alert")

-- 4c: Quest giver/finisher Izvi Gildfizz (247473)
state.target = {
    name = "Izvi Gildfizz",
    guid = "Creature-0-1-1-1-247473-1",
    isPlayer = false,
    playerControlled = false,
    friend = true,
    canAttack = false,
    close = true,
}
fireEvent("PLAYER_TARGET_CHANGED")
check(not af:IsShown(), "In Azshara targeting quest giver Izvi Gildfizz does NOT show alert")

-- 4d: Live mob in combat
state.target = {
    name = "Azshara Naga",
    guid = "Creature-0-1-1-1-248001-1",
    isPlayer = false,
    playerControlled = false,
    friend = false,
    canAttack = true,
    combat = true,
    dead = false,
    close = true,
}
fireEvent("PLAYER_TARGET_CHANGED")
check(not af:IsShown(), "In Azshara targeting live mob in combat does NOT show alert")

-- 4e: Dead enemy mob corpse in Azshara (with special range = 1) DOES alert
state.target = {
    name = "Azshara Naga",
    guid = "Creature-0-1-1-1-248001-1",
    isPlayer = false,
    playerControlled = false,
    friend = false,
    canAttack = false,
    combat = false,
    dead = true,
    close = true,
}
fireEvent("PLAYER_TARGET_CHANGED")
check(af:IsShown() and af.text:GetText():find("Mana-Siphoning Wand", 1, true) ~= nil
    and af.text:GetText():find("Azshara Naga", 1, true) ~= nil,
    "In Azshara targeting eligible quest zone mob corpse shows item alert")

-- 5. Teleporting from Azshara to Orgrimmar clears the active alert and nowState immediately
state.zoneText = "Orgrimmar"
state.mapID = 1454
state.resting = true
state.playerPos = { x = 0.50, y = 0.50 }
fireEvent("ZONE_CHANGED_NEW_AREA")
check(not af:IsShown(), "Zoning from Azshara into Orgrimmar clears the stale Azshara alert immediately")
check(not big:IsShown(), "Zoning from Azshara into Orgrimmar hides the big item button immediately")

-- 6. Quest with object spots (o[2] objSpots): never fires on random target via IsQuestLogSpecialItemInRange,
--    only fires when standing at the object spot.
setupAddon()
state.zoneText = "Azshara"
state.mapID = 1447
state.resting = false
state.playerPos = { x = 0.10, y = 0.10 } -- far from (40, 60)
state.logEntries = {
    { title = "Azshara", isHeader = true },
    { questID = 50001, title = "Rift Survey", level = 54, isHeader = false, isOnMap = true },
}
state.objectives[50001] = { { text = "Ley Conduit: 0/1", finished = false } }
state.specialItems[2] = "|Hitem:50011::::::::54|h[Ley Surveyor]|h"
state.specialRange[2] = 1
state.target = {
    name = "Azshara Naga",
    guid = "Creature-0-1-1-1-248001-1",
    isPlayer = false,
    playerControlled = false,
    friend = false,
    canAttack = true,
    combat = false,
    dead = false,
    close = true,
}
fireEvent("PLAYER_ENTERING_WORLD", true, false)
fireEvent("PLAYER_TARGET_CHANGED")
af = _G.QuestTrackerProAlertFrame
check(not af:IsShown(), "Quest with o[2] object spots does NOT trigger on random mob far from the spot")

-- Move right onto (40, 60)
state.playerPos = { x = 0.40, y = 0.60 }
runCheckNow()
check(af:IsShown() and af.text:GetText():find("Ley Surveyor", 1, true) ~= nil,
    "Quest with o[2] object spots triggers HERE alert when standing at the spot")

-- 6b. A place only PlacesData knows (Thunderhorn Cleansing: the totem used at the well): the alert fires within a
--     few yards of the well's point (it is read off a guide), never from far off.
setupAddon()
state.zoneText = "Azshara"
state.mapID = 1447
state.resting = false
state.quests[50003] = { name = "Well Cleansing", zoneOrSort = 16, sourceItemId = 50013 }
state.itemCounts[50013] = 1
state.itemNames[50013] = "Cleansing Totem"
ns_ref.PlacesData = ns_ref.PlacesData or {}
ns_ref.PlacesData[50003] = { [1] = { 1447, "40.0,60.0", 50013 } }
state.playerPos = { x = 0.42, y = 0.60 } -- 80 yards off
state.logEntries = {
    { title = "Azshara", isHeader = true },
    { questID = 50003, title = "Well Cleansing", level = 54, isHeader = false, isOnMap = true },
}
state.objectives[50003] = { { text = "Cleanse the well: 0/1", finished = false } }
state.specialItems[2] = "|Hitem:50013::::::::54|h[Cleansing Totem]|h"
state.specialRange[2] = 0
state.target = nil
fireEvent("PLAYER_ENTERING_WORLD", true, false)
runCheckNow()
af = _G.QuestTrackerProAlertFrame
check(not af:IsShown(), "PlacesData place: no alert 80 yards off")
state.playerPos = { x = 0.403, y = 0.60 } -- 12 yards off: at the well
runCheckNow()
check(af:IsShown() and af.text:GetText():find("Cleansing Totem", 1, true) ~= nil,
    "PlacesData place: use-here alert at the well")
ns_ref.PlacesData[50003] = nil

-- 7. Explicit mob target (Screecher Spirits: Yeh'kinya's Bramble on Vale Screecher 5307) still works in Feralas,
--    and does NOT fire inside Ragefire Chasm instance.
setupAddon()
state.zoneText = "Feralas"
state.mapID = 1444
state.resting = false
state.playerPos = { x = 0.55, y = 0.45 }
state.logEntries = {
    { title = "Feralas", isHeader = true },
    { questID = 3520, title = "Screecher Spirits", level = 44, isHeader = false, isOnMap = true },
}
state.objectives[3520] = { { text = "Screecher Spirit: 0/3", finished = false } }
state.specialItems[2] = "|Hitem:10699::::::::54|h[Yeh'kinya's Bramble]|h"
state.specialRange[2] = 1
state.itemRange[10699] = true
state.target = {
    name = "Vale Screecher",
    guid = "Creature-0-1-1-1-5307-1",
    isPlayer = false,
    playerControlled = false,
    friend = false,
    canAttack = false,
    combat = false,
    dead = true,
    close = true,
}
fireEvent("PLAYER_ENTERING_WORLD", true, false)
fireEvent("PLAYER_TARGET_CHANGED")
af = _G.QuestTrackerProAlertFrame
big = _G.QuestTrackerProItemNow
check(af:IsShown() and af.text:GetText():find("Yeh'kinya's Bramble", 1, true) ~= nil
    and af.text:GetText():find("Vale Screecher", 1, true) ~= nil,
    "Explicit mob quest triggers alert on matching creature in its zone")
check(big:IsShown(), "Big item button shows for matching explicit mob quest")

-- Inside an instance, outdoor quests must NOT fire
state.inInstance = true
state.instanceType = "party"
state.instanceName = "Ragefire Chasm"
state.instanceID = 389
state.zoneText = "Ragefire Chasm"
state.mapID = 213
state.mapType = 4
fireEvent("ZONE_CHANGED_NEW_AREA")
check(not af:IsShown() and not big:IsShown(),
    "Outdoor quest alert and big button clear when entering a dungeon instance")

-- 8. An item to use before meeting the quest's NPC (In Search of Anthion: the Ghost Revealer shows his ghost).
--    The quest has no objectives; the item shows on the tracker and the alert fires near where the NPC stands.
setupAddon()
state.zoneText = "Azshara"
state.mapID = 1447
state.resting = false
state.playerPos = { x = 0.10, y = 0.10 }
state.quests[50003] = {
    name = "In Search of Anthion", finishedBy = { { 70100 } }, sourceItemId = 22115, zoneOrSort = 16,
    objectivesText = { "Use the Extra-Dimensional Ghost Revealer at the entrance to Stratholme and speak with the ghost of Anthion Harmon." },
}
state.npcs[70100] = { name = "Anthion Harmon", spawns = { [16] = { { 50, 50 } } } }
state.itemCounts[22115] = 1
state.itemSpells[22115] = "Ghost Sight"
state.itemNames[22115] = "Extra-Dimensional Ghost Revealer"
state.itemUsable[22115] = true
state.logEntries = {
    { title = "Azshara", isHeader = true },
    { questID = 50003, title = "In Search of Anthion", level = 60, isHeader = false, isOnMap = true },
}
state.tracked = { [50003] = true }
state.objectives[50003] = {}
state.specialItems = {}
state.specialRange = {}
fireEvent("PLAYER_ENTERING_WORLD", true, false)
runCheckNow()
af = _G.QuestTrackerProAlertFrame
big = _G.QuestTrackerProItemNow
check(not af:IsShown(), "talk item: no alert far from the NPC")
state.playerPos = { x = 0.505, y = 0.50 } -- 20 yd away
runCheckNow()
check(af:IsShown() and af.text:GetText():find("Extra-Dimensional Ghost Revealer", 1, true) ~= nil
    and af.text:GetText():find("then talk to Anthion Harmon", 1, true) ~= nil,
    "talk item: alert near the NPC names the item and the NPC")
local pending = timers
timers = {}
for _, t in ipairs(pending) do t.fn() end -- the render the alert asked for, which arms the big button
check(big:IsShown() and big.itemID == 22115, "talk item: big button carries the item")
-- With the item's effect already on, it is not asked for again.
_G.C_UnitAuras = { GetAuraDataBySpellName = function(unit, name) if unit == "player" and name == "Ghost Sight" then return {} end end }
check(_G.QuestTrackerProAlertUse ~= nil, "the use-item button is made without anchoring to a texture")
resetAlert()
state.time = state.time + 60
runCheckNow()
check(not af:IsShown(), "talk item: no alert while the item's effect is on")
_G.C_UnitAuras = nil
-- A turn-in quest whose text never says to use the item it gave gets no talk alert.
setupAddon()
state.quests[50003] = { name = "Delivery", finishedBy = { { 70100 } }, sourceItemId = 22115,
    objectivesText = { "Bring the Extra-Dimensional Ghost Revealer to Anthion Harmon." } }
state.npcs[70100] = { name = "Anthion Harmon", spawns = { [16] = { { 50, 50 } } } }
state.itemCounts[22115], state.itemSpells[22115], state.itemNames[22115] = 1, "Ghost Sight", "Extra-Dimensional Ghost Revealer"
state.itemUsable[22115] = true
state.zoneText, state.mapID, state.resting = "Azshara", 1447, false
state.playerPos = { x = 0.505, y = 0.50 }
state.logEntries = {
    { title = "Azshara", isHeader = true },
    { questID = 50003, title = "Delivery", level = 60, isHeader = false, isOnMap = true },
}
state.tracked = { [50003] = true }
state.objectives[50003] = {}
fireEvent("PLAYER_ENTERING_WORLD", true, false)
runCheckNow()
af = _G.QuestTrackerProAlertFrame
check(not af:IsShown() or not af.text:GetText():find("then talk to", 1, true), "talk item: no alert without a use/wear instruction")

-- 9. Every quest turned in to a ghost (Anthion Harmon, 16016) wants the Ghost Revealer once it is ready to turn in.
setupAddon()
state.quests[50004] = { name = "Anthion's Strange Request", finishedBy = { { 16016 } },
    objectives = { [3] = { { 12810 } } }, objectivesText = { "Bring the items to Anthion Harmon." } }
state.npcs[16016] = { name = "Anthion Harmon", spawns = { [16] = { { 50, 50 } } } }
state.itemCounts[22115], state.itemSpells[22115], state.itemNames[22115] = 1, "Ghost Sight", "Extra-Dimensional Ghost Revealer"
state.itemUsable[22115] = true
state.zoneText, state.mapID, state.resting = "Azshara", 1447, false
state.playerPos = { x = 0.505, y = 0.50 }
state.logEntries = {
    { title = "Azshara", isHeader = true },
    { questID = 50004, title = "Anthion's Strange Request", level = 60, isHeader = false, isOnMap = true },
}
state.tracked = { [50004] = true }
state.objectives[50004] = { { text = "Enchanted Leather: 0/20", finished = false } }
fireEvent("PLAYER_ENTERING_WORLD", true, false)
runCheckNow()
af = _G.QuestTrackerProAlertFrame
check(not af:IsShown(), "ghost NPC: no alert while the quest is not ready to turn in")
local isComplete = _G.C_QuestLog.IsComplete
_G.C_QuestLog.IsComplete = function(id) return id == 50004 end
state.objectives[50004] = { { text = "Enchanted Leather: 20/20", finished = true } }
_G.UnitXP = _G.UnitXP or function() return 0 end
_G.UnitXPMax = _G.UnitXPMax or function() return 1000 end
fireEvent("QUEST_LOG_UPDATE")
local pending9 = timers
timers = {}
for _, t in ipairs(pending9) do t.fn() end -- the render that rebuilds the quest's item
runCheckNow()
check(af:IsShown() and af.text:GetText():find("then talk to Anthion Harmon", 1, true) ~= nil,
    "ghost NPC: alert to use the Ghost Revealer once the quest is ready to turn in")
_G.C_QuestLog.IsComplete = isComplete

-- Auction House hints: tradeable item objectives say they can be bought there (Auctionator: with its price);
-- bound or quest items and items a vendor line covers do not.
local function bindInfo(name, bind)
    local t = { name }
    t[14] = bind
    return t
end
state.quests[50010] = { name = "Cloth Collection", objectives = { [3] = { { 4306 }, { 21987 }, { 22014 } } } }
state.itemInfo = { [4306] = bindInfo("Silk Cloth", 0), [21987] = bindInfo("Incendicite of Incendius", 1),
    [22014] = bindInfo("Hallowed Brazier", 0) }
local QT = ns_ref.QT
local ah = QT.auctionSpots(50010, nil, { { itemID = 22014 } })
check(ah and #ah == 1 and ah[1].itemID == 4306, "only the tradeable item without a vendor line gets an AH hint")
check(ah and ah[1].text == "Buy Silk Cloth at the Auction House", "AH hint text without Auctionator")
_G.Auctionator = { API = { v1 = { GetAuctionPriceByItemID = function(_, id) return id == 4306 and 12345 or nil end } } }
ah = QT.auctionSpots(50010, nil, { { itemID = 22014 } })
check(ah and ah[1].text:find("Auction House (about ", 1, true), "AH hint shows the Auctionator price")
_G.Auctionator = nil

-- Important quests: attunements are pinned, ordinary quests are not; the section is listed first by default.
check(QT.isImportant(7848) == true, "Attunement to the Core is an important quest")
check(not QT.isImportant(91685), "an ordinary quest is not important")
check(ns_ref.QT_Sections.defaults[1] == "important", "Important quests section is listed first")
do
    local q = QuestTrackerProDB.quests
    local saved = q.sectionOrder
    q.sectionOrder = { "tracked", "weekly", "log", "important" }
    local order = ns_ref.QT_Sections.order()
    check(order[1] == "important" and order[2] == "tracked", "Important quests stay on top of a saved order")
    q.sectionOrder = saved
end
check(ns_ref.QT_Sections.label("important") == "Important quests", "Important quests section label")

-- Vendor prices: only sure ones - the price seen at a vendor, else a known Forever price; never a guess.
local brazier = bindInfo("Hallowed Brazier", 0)
brazier[11] = 18750
state.itemInfo[22014] = brazier
check(QT.buyPrice(22014) == 1333333, "Hallowed Brazier: Wowhead Forever price before it was seen at a vendor")
ns_ref.InitDB().quests.vendorPrices[22014] = 70000
check(QT.buyPrice(22014) == 70000, "price seen at a vendor is used")
check(QT.buyPrice(21939) == 400000, "Fel Elemental Rod: 40 gold (Wowhead Forever)")
check(QT.buyPrice(12810) == 2000, "Enchanted Leather: 20 silver (Wowhead Forever)")

-- What to look for: an item sold by a vendor lists the vendor with what it sells.
state.items[22014] = { name = "Hallowed Brazier", vendors = { 70001 } }
state.npcs[70001] = { name = "Quartermaster Test", spawns = { [1637] = { { 50, 50 } } } }
state.quests[50011] = { name = "Brazier Quest", objectives = { [3] = { { 22014 } } } }
local found
for _, t in ipairs(QT.lookTargets(50011)) do
    if t.vendor then found = t end
end
check(found and found.id == 70001 and found.sells and found.sells[1] == 22014, "vendor listed in What to look for with the item it sells")

-- What to look for: an item many mobs drop (Blackrock Bracer for "Final Preparations") lists the three with the
-- best known Forever chance, best first; a mob with no place on the map or no known chance is skipped.
state.items[59001] = { name = "Test Bracer", npcDrops = { 70101, 70102, 70103, 70104, 70105, 70106 } }
for i, npc in ipairs({ 70101, 70102, 70103, 70104, 70105 }) do
    state.npcs[npc] = { name = "Orc " .. i, spawns = { [1583] = { { 10 * i, 50 } } } }
end
state.npcs[70104].spawns = nil
state.npcs[70106] = { name = "Orc 6", spawns = { [1583] = { { 60, 50 } } } }
ns_ref.ForeverDrops = ns_ref.ForeverDrops or {}
ns_ref.ForeverDrops[59001] = { 70101, 0.4, 500, 70102, 3.2, 500, 70103, 1.1, 500, 70104, 9.9, 500, 70105, 2.0, 500 }
state.quests[50012] = { name = "Final Test", objectives = { [3] = { { 59001 } } } }
local picked = {}
for _, t in ipairs(QT.lookTargets(50012)) do picked[#picked + 1] = t.id end
check(#picked == 3 and picked[1] == 70102 and picked[2] == 70105 and picked[3] == 70103,
    "many droppers: the three best chances with a place on the map, best first")

-- Blackrock Spire trash: the wing is named (Upper / Lower), and an item whose best droppers share one wing says so.
check(QT.npcWing(9819) == "Upper Blackrock Spire", "Blackhand Veteran is in Upper Blackrock Spire")
check(QT.npcWing(9264) == "Lower Blackrock Spire", "Firebrand Pyromancer is in Lower Blackrock Spire")
check(QT.npcWing(70101) == nil, "an open-world mob has no dungeon")
for _, npc in ipairs({ 9817, 9818, 9819, 9264 }) do
    state.npcs[npc] = { name = "Spire mob " .. npc, spawns = { [1583] = { { -1, -1 } } } }
end
state.items[59002] = { name = "Spire Bracer", npcDrops = { 9264, 9817, 9818, 9819 } }
ns_ref.ForeverDrops[59002] = { 9264, 0.22, 1349, 9817, 3.03, 7660, 9818, 3.23, 5703, 9819, 3.77, 9630 }
check(QT.droppersWing(59002) == "Upper Blackrock Spire", "best droppers all in Upper Blackrock Spire: that wing")
check(QT.droppersWing(59001) == nil, "open-world droppers: no dungeon")

print(("Item Alert Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
