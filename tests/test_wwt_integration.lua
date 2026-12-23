-- Integration tests for QuestTrackerPro <-> WhoWonThatAPI bridge and standalone safety.
-- Run with: lua.exe tests/test_wwt_integration.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
local addonfile = dofile((ROOT ~= "" and ROOT or ".") .. "/tests/files.lua")(ROOT) -- addon files by name, through the .toc
if ROOT == "" then ROOT = "." end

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
        io.stderr:write(("FAIL: %s (expected %s, got %s)\n"):format(
            tostring(msg), tostring(expected), tostring(actual)))
    end
end

local createdFrames, eventFrames, timers = {}, {}, {}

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

local function makeFrame(ftype, name, parent, template)
    local f = makeRegion(ftype)
    f._name = name
    f._scripts, f._hooks, f._events, f._children, f._regions = {}, {}, {}, {}, {}
    f._lines = {}
    f._width, f._height = 300, 200
    f._left, f._top = 100, 700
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
    function f:SetBackdropColor(r1, g1, b1, a1) self._backdropColor = { r1, g1, b1, a1 } end
    function f:SetBackdropBorderColor() end
    function f:CreateTexture(_, layer) local t = makeRegion("Texture"); t._layer = layer; return t end
    function f:CreateFontString(_, layer, fo) local fs = makeRegion("FontString"); if fo then fs:SetFontObject(fo) end; return fs end
    function f:SetOwner() self._lines = {} end
    function f:SetText(t) self._text = tostring(t or ""); self._lines = { tostring(t or "") } end
    function f:AddLine(t) self._lines[#self._lines + 1] = tostring(t or "") end
    function f:SetItemByID(id) self._itemID = id end
    function f:SetHyperlink(l) self._link = l end
    function f:NumLines() return #self._lines end
    function f:GetUnit() return self._unitName, self._unit end
    function f:GetItem() return self._itemName, self._itemLink end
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
    createdFrames[#createdFrames + 1] = f
    return f
end

local function resetEnv(withWWT)
    createdFrames, eventFrames, timers = {}, {}, {}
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
    _G.UnitIsDeadOrGhost = function() return false end
    _G.UnitIsPlayer = function() return false end
    _G.UnitExists = function(u) return u == "target" end
    _G.UnitName = function(u) return u == "target" and "Edwin VanCleef" or "Hero" end
    _G.UnitGUID = function(u) return u == "target" and "Creature-0-0-0-0-639-0" or nil end
    _G.InCombatLockdown = function() return false end
    _G.IsShiftKeyDown = function() return false end
    _G.IsControlKeyDown = function() return false end
    _G.IsAltKeyDown = function() return false end
    _G.IsInGroup = function() return false end
    _G.IsInRaid = function() return false end
    _G.GetNumGroupMembers = function() return 0 end
    _G.IsInInstance = function() return true, "party" end
    _G.GetInstanceInfo = function() return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36 end
    _G.GetRealZoneText = function() return "The Deadmines" end
    _G.PlaySound = function() end
    _G.SOUNDKIT = { MAP_PING = 1, IG_QUEST_LIST_COMPLETE = 2 }
    _G.GetQuestDifficultyColor = function() return { r = 1, g = 0.82, b = 0 } end
    _G.GetQuestLogQuestText = function() return "Kill VanCleef.", "Bring his head." end
    _G.GetItemInfo = function(id)
        if id == 5191 then return "Cruel Barb", "|cff0070dd|Hitem:5191::::::::20:::::|h[Cruel Barb]|h|r", 3, 25, 19, "Weapon", "Swords", 1, "INVTYPE_WEAPON", 135275, 2500 end
        if id == 2041 then return "Tunics of Westfall", "|cff1eff00|Hitem:2041::::::::20:::::|h[Tunics of Westfall]|h|r", 2, 22, 18, "Armor", "Leather", 1, "INVTYPE_CHEST", 132624, 1500 end
        if id == 2042 then return "Staff of Westfall", "|cff1eff00|Hitem:2042::::::::20:::::|h[Staff of Westfall]|h|r", 2, 22, 18, "Weapon", "Staves", 1, "INVTYPE_2HWEAPON", 135145, 4200 end
        if id == 2874 then return "An Unsent Letter", "|cffffffff|Hitem:2874::::::::20:::::|h[An Unsent Letter]|h|r", 1, 1, 1, "Quest", "Quest", 1, "", 134939, 0 end
    end
    _G.GetItemIcon = function() return 134400 end
    _G.GetItemCount = function() return 0 end
    _G.GetItemSpell = function() return nil end
    _G.GetItemCooldown = function() return 0, 0, 1 end
    _G.C_Container = { GetItemCooldown = function() return 0, 0, 1 end }
    _G.CreateColor = function(r1, g1, b1, a1) return { r = r1, g = g1, b = b1, a = a1 } end
    _G.CreateFont = function(name) local fo = makeRegion("Font"); _G[name] = fo; return fo end
    _G.CreateFrame = makeFrame
    _G.hooksecurefunc = function(tbl, fnName, hookFn)
        if type(tbl) == "table" and type(tbl[fnName]) == "function" then
            local orig = tbl[fnName]
            tbl[fnName] = function(...) orig(...); return hookFn(...) end
        end
    end
    _G.RAID_CLASS_COLORS = { WARRIOR = { r = 0.78, g = 0.61, b = 0.43 } }
    _G.C_Timer = {
        After = function(_, fn) timers[#timers + 1] = { fn = fn } end,
        NewTicker = function() return { Cancel = function() end } end,
    }
    _G.C_Map = {
        GetBestMapForUnit = function() return 291 end,
        GetMapInfo = function() return { name = "The Deadmines", mapID = 291, mapType = 4 } end,
        GetAreaInfo = function(id) return id == 1581 and "The Deadmines" or "Westfall" end,
        GetPlayerMapPosition = function() return nil end,
    }
    _G.C_QuestLog = {
        GetNumQuestLogEntries = function() return 1 end,
        GetInfo = function(i)
            if i == 1 then return { questID = 166, title = "The Defias Brotherhood", level = 22, isHeader = false } end
        end,
        IsOnQuest = function(id) return id == 166 end,
        IsQuestFlaggedCompleted = function(id) return id == 165 end,
        IsComplete = function(id) return id == 166 end,
        IsFailed = function() return false end,
        GetQuestObjectives = function(id)
            if id == 166 then return { { text = "Head of VanCleef: 1/1", finished = true, type = "item", numFulfilled = 1, numRequired = 1 } } end
            return {}
        end,
        GetTitleForQuestID = function(id)
            if id == 166 then return "The Defias Brotherhood" end
            if id == 373 then return "The Unsent Letter" end
        end,
        GetNumQuestLogRewards = function() return 0 end,
        GetNumQuestLogChoices = function() return 2 end,
        GetQuestLogChoiceInfo = function(i, id)
            if id == 166 and i == 1 then return "Tunics of Westfall", 132624, 1, 2, true, 2041 end
            if id == 166 and i == 2 then return "Staff of Westfall", 135145, 1, 2, true, 2042 end
        end,
    }
    _G.GetNumQuestLogRewards = _G.C_QuestLog.GetNumQuestLogRewards
    _G.GetNumQuestLogChoices = _G.C_QuestLog.GetNumQuestLogChoices
    _G.GetQuestLogChoiceInfo = _G.C_QuestLog.GetQuestLogChoiceInfo
    _G.C_AddOns = { IsAddOnLoaded = function() return false end, GetAddOnMetadata = function() return "1.0.0.12" end }
    _G.IsAddOnLoaded = _G.C_AddOns.IsAddOnLoaded
    _G.GetAddOnMetadata = _G.C_AddOns.GetAddOnMetadata
    _G.C_ChatInfo = { RegisterAddonMessagePrefix = function() end }
    _G.ChatFrame_AddMessageEventFilter = function() end
    _G.Settings = {
        RegisterCanvasLayoutCategory = function(p, t) return { panel = p, title = t } end,
        RegisterAddOnCategory = function() end,
    }
    _G.UIParent = makeFrame("Frame", "UIParent"); _G.UIParent:SetSize(1920, 1080)
    _G.Minimap = makeFrame("Frame", "Minimap"); _G.Minimap:SetSize(140, 140)
    _G.GameTooltip = makeFrame("GameTooltip", "GameTooltip")
    _G.WorldMapFrame = makeFrame("Frame", "WorldMapFrame")
    _G.WorldMapFrame.GetMapID = function() return 291 end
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
                if id == 166 then
                    if key == "name" then return "The Defias Brotherhood" end
                    if key == "questLevel" then return 22 end
                    if key == "requiredLevel" then return 18 end
                    if key == "zoneOrSort" then return 1581 end
                    if key == "finishedBy" then return { { 234 }, {} } end
                elseif id == 373 then
                    if key == "name" then return "The Unsent Letter" end
                    if key == "questLevel" then return 22 end
                    if key == "requiredLevel" then return 16 end
                    if key == "zoneOrSort" then return 1581 end
                    if key == "startedBy" then return { {}, {}, { 2874 } } end
                end
            end,
            GetAllIds = function() return { 166, 373 } end,
        },
        Npc = { Get = function(id, key) if id == 234 and key == "name" then return "Gryan Stoutmantle" end end },
        Object = { Get = function() return nil end },
        Item = { Get = function(id, key) if id == 2874 and key == "startQuest" then return 373 end end },
        Support = {
            Get = function(name)
                if name == "ZoneDB" then
                    return {
                        private = {
                            areaIdToUiMapId = { [1581] = 291 },
                            uiMapIdToAreaId = { [291] = 1581 },
                            subZoneToParentZone = {},
                            dungeons = { [1581] = { "The Deadmines", {} } },
                        },
                        instanceIdToAreaId = { [36] = 1581 },
                    }
                end
                return {}
            end,
        },
    }

    _G.ForeverDungeonJournal_NS = {
        CurrentDungeon = function() return "The Deadmines" end,
        TurnInInsideDungeon = function(_, d) return false end,
        DB = {
            ["The Deadmines"] = {
                levelMin = 17, levelMax = 26,
                bosses = { { npcID = 639, name = "Edwin VanCleef" } },
                quests = {
                    { id = 166, name = "The Defias Brotherhood", faction = "Alliance", requires = 18 },
                    { id = 373, name = "The Unsent Letter", faction = "Alliance", requires = 16, startItem = { 2874, "An Unsent Letter", 1, "Edwin VanCleef" } },
                },
            },
        },
    }

    if withWWT then
        local state = {
            endHooks = {}, wishHooks = {}, themeHooks = {},
            openedDungeon = nil, summaryShown = false, accent = { 0.35, 0.70, 1, 1 },
        }
        _G.WhoWonThatAPI = {
            version = 1,
            IsWished = function(id) return id == 5191 end,
            GetDungeonLoot = function()
                return {
                    key = "deadmines", name = "The Deadmines", minLevel = 17, maxLevel = 26,
                    bosses = { { name = "Edwin VanCleef", npc = 639, items = { 5191, 2874 } } },
                }
            end,
            GetBossWishlist = function(npcID)
                if npcID == 639 then
                    return { { id = 5191, name = "Cruel Barb" } }
                end
            end,
            IsBossNPC = function(npcID) return npcID == 645 end, -- Cookie (not in FDJ mock)
            OpenDungeon = function(name) state.openedDungeon = name end,
            GetItemValue = function(link)
                if link == "item:2041" then return 1500, "vendor" end
                if link == "item:2042" then return 9500, "disenchant" end
            end,
            FormatMoney = function(c) return tostring(math.floor(c / 100)) .. "s" end,
            RegisterEndOfRun = function(fn) state.endHooks[#state.endHooks + 1] = fn end,
            OnWishlistChanged = function(fn) state.wishHooks[#state.wishHooks + 1] = fn end,
            GetTheme = function() return { accent = state.accent } end,
            OnThemeChanged = function(fn) state.themeHooks[#state.themeHooks + 1] = fn end,
            IsSummaryButtonShown = function() return state.summaryShown end,
            _state = state,
        }
    end
end

local function loadAll()
    local ns = {}
    for _, f in ipairs({ "Locales.lua", "Core.lua", "Prices.lua", "Theme.lua", "Conflicts.lua", "QuestProgress.lua", "QuestLinks.lua", "QuestTracker.lua", "Integrations.lua" }) do
        local chunk, err = addonfile(f)
        assert(chunk, "loadfile failed for " .. f .. ": " .. tostring(err))
        chunk("QuestTrackerPro", ns)
    end
    for _, f in ipairs(eventFrames["ADDON_LOADED"] or {}) do
        if f._scripts.OnEvent then f._scripts.OnEvent(f, "ADDON_LOADED", "QuestTrackerPro") end
    end
    for _, f in ipairs(eventFrames["PLAYER_LOGIN"] or {}) do
        if f._scripts.OnEvent then f._scripts.OnEvent(f, "PLAYER_LOGIN") end
    end
    local q = timers
    timers = {}
    for _, t in ipairs(q) do t.fn() end
    return ns
end

-- 1. Standalone without WWT works cleanly
do
    resetEnv(false)
    local ns = loadAll()
    check(_G.QuestTrackerProAPI ~= nil and _G.QuestTrackerProAPI.version == 1, "QuestTrackerProAPI exposed standalone")
    checkEq(_G.QuestTrackerProAPI.IsReady(), true, "IsReady returns true")
    local qi = _G.QuestTrackerProAPI.GetItemQuestInfo(2874)
    check(qi and qi.startsQuest and qi.startsQuest.id == 373, "GetItemQuestInfo identifies quest starter item")
    checkEq(qi.startsQuest.status, "available", "Quest 373 status is available")
    local dq = _G.QuestTrackerProAPI.GetDungeonQuests("deadmines", "The Deadmines")
    check(dq and dq.counts.total >= 2, "GetDungeonQuests returns Deadmines quests")
    checkEq(_G.QuestTrackerProAPI.IsBossNPC(639), true, "IsBossNPC recognizes FDJ boss without WWT")
    checkEq(_G.QuestTrackerProAPI.IsBossNPC(645), false, "Non-FDJ boss unknown without WWT")

    -- upgrades by our own weights, for the Loot Book of Who Won That
    local api = _G.QuestTrackerProAPI
    local said = { ["item:1"] = { score = 11, pct = 0.45 }, ["item:2"] = { score = 9, empty = true },
        ["item:3"] = { score = 5, pct = 3, level = 33 }, ["item:4"] = false }
    local active, heard = true, 0
    ns.Auction = ns.Auction or {}
    ns.Auction.PercentText = function(pct) return pct >= 3 and ">+300%" or ("+%d%%"):format(math.floor(pct * 100 + 0.5)) end
    ns.Auction.Marks = {
        Active = function() return active end,
        Check = function(link) return said[link] end,
        OnChanged = function() heard = heard + 1 end,
    }
    local info = api.GetUpgradeInfo("item:1")
    check(info and info.pct == 0.45 and info.text == "+45%" and not info.empty, "GetUpgradeInfo: percent and text")
    check(api.GetUpgradeInfo("item:2").empty == true, "GetUpgradeInfo: an empty slot")
    check(api.GetUpgradeInfo("item:3").level == 33 and api.GetUpgradeInfo("item:3").text == ">+300%",
        "GetUpgradeInfo: a later level and the capped percent")
    checkEq(api.GetUpgradeInfo("item:4"), false, "GetUpgradeInfo: no upgrade")
    checkEq(api.GetUpgradeInfo("item:5"), nil, "GetUpgradeInfo: not readable yet")
    active = false
    checkEq(api.GetUpgradeInfo("item:1"), nil, "GetUpgradeInfo: silent while our weights are not the ones scoring")
    api.OnUpgradesChanged(function() end)
    checkEq(heard, 1, "OnUpgradesChanged listens to the marks")
end

-- 2. Full integration with WhoWonThatAPI
do
    resetEnv(true)
    local ns = loadAll()
    local wwt = _G.WhoWonThatAPI

    -- Boss lookup falls back to WWT
    checkEq(wwt._state.endHooks[1] ~= nil, true, "QTP registered end-of-run hook on WhoWonThatAPI")
    checkEq(wwt._state.wishHooks[1] ~= nil, true, "QTP registered wishlist change hook")

    -- Wishlist rendered in tracker and clickable to open WWT Loot Book
    local wishLine
    for _, f in ipairs(createdFrames) do
        if f.kind == "wwt_wish" and f.wwtWish then wishLine = f; break end
    end
    check(wishLine ~= nil, "WWT wishlist item rendered in tracker Don't miss section")
    if wishLine then
        wishLine:FireScript("OnClick", "LeftButton")
        checkEq(wwt._state.openedDungeon, "deadmines", "Clicking WWT wishlist line opens WWT Loot Book on Deadmines")
        wishLine:FireScript("OnEnter")
        local joined = table.concat(_G.GameTooltip._lines, "\n")
        check(joined:find("Edwin VanCleef", 1, true) ~= nil, "Wishlist tooltip names the boss")
    end

    -- Unit tooltip shows WWT wishlist
    _G.GameTooltip._unitName, _G.GameTooltip._unit = "Edwin VanCleef", "target"
    _G.GameTooltip:SetOwner(UIParent, "ANCHOR_NONE")
    _G.GameTooltip:FireScript("OnTooltipSetUnit")
    local unitTip = table.concat(_G.GameTooltip._lines, "\n")
    check(unitTip:find("Cruel Barb", 1, true) ~= nil, "Unit tooltip shows wished item Cruel Barb on boss")

    -- Theme sync "wwt"
    ns.InitDB().quests.themeAccentMode = "wwt"
    local resolved = ns.Theme.Resolve()
    checkEq(math.floor(resolved.accent[1] * 100 + 0.5), 35, "Theme 'wwt' accent syncs red channel from WWT")
    checkEq(math.floor(resolved.accent[3] * 100 + 0.5), 100, "Theme 'wwt' accent syncs blue channel from WWT")

    -- EndOfRun callback triggers toast without errors
    wwt._state.summaryShown = true
    _G.C_QuestLog.IsComplete = function() return false end
    wwt._state.endHooks[1]({ id = 36, name = "The Deadmines", instanceType = "party" })
    local tf = _G["QuestTrackerProToastFrame"]
    check(tf ~= nil and tf:IsShown(), "EndOfRun triggers toast/alert when unfinished quests exist")
    local _, _, _, _, ty = tf:GetPoint(1)
    checkEq(ty, -78, "Toast shifts below WWT SummaryButton (-78) when summary button is shown")

    -- Reward values from WWT shown in Quest Details
    _G.QuestTrackerProAPI.OpenQuestDetails(166)
    local df = _G["QuestTrackerProDetailsFrame"]
    check(df and df:IsShown(), "OpenQuestDetails opens QuestTrackerProDetailsFrame")
    local foundBestVal = false
    for _, f in ipairs(createdFrames) do
        if f.itemID == 2042 and f.reward and f.reward.wwtBestChoice then
            foundBestVal = true
            checkEq(f.reward.wwtSrc, "disenchant", "Best choice reward uses WWT disenchant value")
            check(f.tag:GetText():find("95s", 1, true) ~= nil, "Best value reward row displays formatted WWT value")
        end
    end
    check(foundBestVal, "Highest-value choice reward flagged when no reward is an upgrade")

    -- Integrations tab registration & live status detection
    local canvasPage, canvasName
    _G.Settings.RegisterCanvasLayoutSubcategory = function(cat, page, title)
        canvasPage, canvasName = page, title
        return { _parent = cat, _page = page, _title = title }
    end
    ns.RegisterIntegrations({ _id = 1 })
    check(canvasPage ~= nil and canvasName == "Integrations", "Integrations sub-page registers under Monra - Quest Buddy")
    local wwtEntry, qdbEntry
    for _, grp in ipairs(ns.Integrations.GROUPS) do
        for _, e in ipairs(grp.entries) do
            if e.folder == "WhoWonThat" then wwtEntry = e end
            if e.folder == "QuestieDB" then qdbEntry = e end
        end
    end
    checkEq(ns.Integrations.Status(qdbEntry), "active", "Integrations reports QuestieDB active")
    checkEq(ns.Integrations.Status(wwtEntry), "active", "Integrations reports Monra - Who Won That active when API loaded")
    ns.InitDB().quests.wwtIntegration = false
    checkEq(ns.Integrations.Status(wwtEntry), "off_opt", "Integrations reports Monra - Who Won That turned off in settings")
    ns.InitDB().quests.wwtIntegration = true
    _G.WhoWonThatAPI = nil
    checkEq(ns.Integrations.Status(wwtEntry), "missing", "Integrations reports Monra - Who Won That missing when unloaded")
    canvasPage:FireScript("OnShow")
end

print(("WWT Integration Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
