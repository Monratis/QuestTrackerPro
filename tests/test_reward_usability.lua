-- Tests for quest reward usability checks and weapon master training hints.
-- Run with: lua.exe tests/test_reward_usability.lua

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

local eventFrames, timers = {}, {}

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
    function r:SetTexCoord() end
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

local createdFrames = {}
local function makeFrame(ftype, name, parent, template)
    local f = makeRegion(ftype)
    f._name = name
    f._scripts, f._hooks, f._events, f._children, f._lines = {}, {}, {}, {}, {}
    f._width, f._height = 300, 200
    if name then _G[name] = f end
    if parent and parent._children then parent._children[#parent._children + 1] = f end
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
    function f:SetScrollChild(ch) self._scrollChild = ch end
    function f:SetVerticalScroll(v) self._scroll = v end
    function f:GetVerticalScroll() return self._scroll or 0 end
    function f:SetBackdrop(bd) self._backdrop = bd end
    function f:GetBackdrop() return self._backdrop end
    function f:SetBackdropColor(r1, g1, b1, a1) self._backdropColor = { r1, g1, b1, a1 } end
    function f:SetBackdropBorderColor() end
    function f:CreateTexture(_, layer) local t = makeRegion("Texture"); t._layer = layer; return t end
    function f:CreateFontString(_, layer, fo)
        local fs = makeRegion("FontString")
        if fo then fs:SetFontObject(fo) end
        self._fontStrings = self._fontStrings or {}
        self._fontStrings[#self._fontStrings + 1] = fs
        return fs
    end
    function f:SetOwner() self._lines = {} end
    function f:SetText(t) self._text = tostring(t or ""); self._lines = { tostring(t or "") } end
    function f:AddLine(t) self._lines[#self._lines + 1] = tostring(t or "") end
    function f:SetItemByID(id) self._itemID = id end
    function f:SetHyperlink(l) self._link = l end
    function f:NumLines() return #self._lines end
    function f:GetUnit() return nil end
    function f:GetItem() return nil end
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

-- Item catalog for test cases:
-- 1001: 1H Sword req 14
-- 1002: Polearm req 15
-- 1003: 1H Mace req 14
-- 1004: Mail chest req 15
-- 1005: Cloth cloak req 15
-- 1006: 1H Sword req 18
-- 1007: Off-hand 1H Axe req 15
-- 1008: 1H Axe req 14
-- 1009: Leather chest req 15
-- 1010: Plate chest req 40
local ITEMS = {
    [1001] = { name = "Scout's Sword",   req = 14, class = "Weapon", sub = "One-Handed Swords", slot = "INVTYPE_WEAPON",        cid = 2, scid = 7, val = 1200 },
    [1002] = { name = "Long Halberd",    req = 15, class = "Weapon", sub = "Polearms",          slot = "INVTYPE_2HWEAPON",      cid = 2, scid = 6, val = 1800 },
    [1003] = { name = "Heavy Mace",      req = 14, class = "Weapon", sub = "One-Handed Maces",  slot = "INVTYPE_WEAPON",        cid = 2, scid = 4, val = 1100 },
    [1004] = { name = "Chain Hauberk",   req = 15, class = "Armor",  sub = "Mail",              slot = "INVTYPE_CHEST",         cid = 4, scid = 3, val = 1500 },
    [1005] = { name = "Ranger Cloak",    req = 15, class = "Armor",  sub = "Cloth",             slot = "INVTYPE_CLOAK",         cid = 4, scid = 1, val = 900 },
    [1006] = { name = "Highland Blade",  req = 18, class = "Weapon", sub = "One-Handed Swords", slot = "INVTYPE_WEAPON",        cid = 2, scid = 7, val = 2000 },
    [1007] = { name = "Offhand Hatchet", req = 15, class = "Weapon", sub = "One-Handed Axes",   slot = "INVTYPE_WEAPONOFFHAND", cid = 2, scid = 0, val = 1300 },
    [1008] = { name = "Forest Axe",      req = 14, class = "Weapon", sub = "One-Handed Axes",   slot = "INVTYPE_WEAPON",        cid = 2, scid = 0, val = 1000 },
    [1009] = { name = "Tanner Vest",     req = 15, class = "Armor",  sub = "Leather",           slot = "INVTYPE_CHEST",         cid = 4, scid = 2, val = 1400 },
    [1010] = { name = "Steel Breastplate", req = 40, class = "Armor", sub = "Plate Mail",       slot = "INVTYPE_CHEST",         cid = 4, scid = 4, val = 2400 },
}

local state = {
    className = "Hunter",
    classFile = "HUNTER",
    classID = 3,
    faction = "Alliance",
    level = 15,
    spells = { [196] = true, [264] = true }, -- 1H Axes + Bows
    playerPos = { cont = 1, wx = 100, wy = 100 },
    waypoints = {},
    choices = { 1001 },
}

local function setupEnv()
    eventFrames, timers, createdFrames = {}, {}, {}
    state.className, state.classFile, state.classID = "Hunter", "HUNTER", 3
    state.faction = "Alliance"
    state.level = 15
    state.spells = { [196] = true, [264] = true }
    state.playerPos = { cont = 1, wx = 100, wy = 100 }
    state.waypoints = {}
    _G.QuestTrackerProDB = nil
    _G.QuestTrackerProAPI = nil
    _G.WhoWonThatAPI = nil
    _G.GearQuest = nil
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
    _G.UnitRace = function() return "Night Elf", "NightElf", 4 end
    _G.UnitClass = function() return state.className, state.classFile, state.classID end
    _G.UnitFactionGroup = function() return state.faction end
    _G.UnitLevel = function() return state.level end
    _G.UnitIsDeadOrGhost = function() return false end
    _G.UnitIsPlayer = function() return false end
    _G.UnitExists = function() return false end
    _G.UnitName = function() return "Hero" end
    _G.UnitGUID = function() return nil end
    _G.InCombatLockdown = function() return false end
    _G.IsShiftKeyDown = function() return false end
    _G.IsControlKeyDown = function() return false end
    _G.IsAltKeyDown = function() return false end
    _G.IsInGroup = function() return false end
    _G.IsInRaid = function() return false end
    _G.IsInGuild = function() return false end
    _G.GetNumGroupMembers = function() return 0 end
    _G.IsInInstance = function() return true, "party" end
    _G.GetInstanceInfo = function() return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36 end
    _G.GetRealZoneText = function() return "The Deadmines" end
    _G.PlaySound = function() end
    _G.SOUNDKIT = { MAP_PING = 1, IG_QUEST_LIST_COMPLETE = 2 }
    _G.GetQuestDifficultyColor = function() return { r = 1, g = 0.82, b = 0 } end
    _G.GetQuestLogQuestText = function() return "Test quest.", "Do the thing." end
    _G.IsPlayerSpell = function(id) return state.spells[id] == true end
    _G.GetSpellInfo = function(id)
        local names = {
            [196] = "One-Handed Axes", [200] = "Polearms", [201] = "One-Handed Swords",
            [264] = "Bows", [674] = "Dual Wield", [1180] = "Daggers",
            [750] = "Plate Mail", [8737] = "Mail", [9077] = "Leather", [9078] = "Cloth",
        }
        return names[id]
    end
    _G.IsEquippableItem = function(id) return ITEMS[id] ~= nil end
    _G.GetItemInfoInstant = function(id)
        local it = ITEMS[id]
        if not it then return nil end
        return id, it.class, it.sub, it.slot, 134400, it.cid, it.scid
    end
    _G.GetItemInfo = function(id)
        local it = ITEMS[id]
        if not it then return nil end
        local link = ("|cff1eff00|Hitem:%d::::::::%d:::::|h[%s]|h|r"):format(id, state.level, it.name)
        return it.name, link, 2, it.req + 5, it.req, it.class, it.sub, 1, it.slot, 134400, it.val, it.cid, it.scid
    end
    _G.GetItemIcon = function() return 134400 end
    _G.GetItemCount = function() return 0 end
    _G.GetItemSpell = function() return nil end
    _G.GetItemCooldown = function() return 0, 0, 1 end
    _G.C_Container = { GetItemCooldown = function() return 0, 0, 1 end }
    _G.CreateColor = function(r1, g1, b1, a1) return { r = r1, g = g1, b = b1, a = a1 } end
    _G.CreateFont = function(name) local fo = makeRegion("Font"); _G[name] = fo; return fo end
    _G.CreateFrame = makeFrame
    _G.hooksecurefunc = function() end
    _G.RAID_CLASS_COLORS = { HUNTER = { r = 0.67, g = 0.83, b = 0.45 }, MAGE = { r = 0.25, g = 0.78, b = 0.92 }, ROGUE = { r = 1, g = 0.96, b = 0.41 } }
    _G.C_Timer = { After = function(_, fn) timers[#timers + 1] = { fn = fn } end, NewTicker = function() return { Cancel = function() end } end }
    _G.C_Map = {
        GetBestMapForUnit = function() return 291 end,
        GetMapInfo = function() return { name = "The Deadmines", mapID = 291, mapType = 4 } end,
        GetAreaInfo = function(id)
            local areas = {
                [1581] = "The Deadmines", [1519] = "Stormwind City", [1537] = "Ironforge",
                [1657] = "Darnassus", [1637] = "Orgrimmar", [1638] = "Thunder Bluff", [1497] = "Undercity",
            }
            return areas[id]
        end,
        GetPlayerMapPosition = function()
            return { GetXY = function() return state.playerPos.wx / 100, state.playerPos.wy / 100 end }
        end,
        GetWorldPosFromMapPos = function(mapID, vec)
            if mapID == 1454 then return 1, { x = 50, y = 50 } end -- Orgrimmar (Kalimdor)
            if mapID == 1458 then return 0, { x = 50, y = 50 } end -- Undercity (Eastern Kingdoms)
            return state.playerPos.cont, { x = state.playerPos.wx, y = state.playerPos.wy }
        end,
    }
    _G.CreateVector2D = function(x, y) return { x = x, y = y } end
    _G.TomTom = {
        AddWaypoint = function(_, m, x, y, opts)
            state.waypoints[#state.waypoints + 1] = { map = m, x = x, y = y, title = opts and opts.title }
        end,
    }
    _G.C_QuestLog = {
        GetNumQuestLogEntries = function() return 1 end,
        GetInfo = function(i) if i == 1 then return { questID = 500, title = "Test Quest", level = 15, isHeader = false } end end,
        IsOnQuest = function(id) return id == 500 end,
        IsQuestFlaggedCompleted = function() return false end,
        IsComplete = function() return false end,
        IsFailed = function() return false end,
        GetQuestObjectives = function() return {} end,
        GetTitleForQuestID = function(id) if id == 500 then return "Test Quest" end end,
        GetNumQuestLogRewards = function() return 0 end,
        GetNumQuestLogChoices = function() return #state.choices end,
        GetQuestLogChoiceInfo = function(i, id)
            local itemID = id == 500 and state.choices[i]
            local it = itemID and ITEMS[itemID]
            if it then return it.name, 134400, 1, 2, true, itemID end
        end,
    }
    _G.GetNumQuestLogRewards = _G.C_QuestLog.GetNumQuestLogRewards
    _G.GetNumQuestLogChoices = _G.C_QuestLog.GetNumQuestLogChoices
    _G.GetQuestLogChoiceInfo = _G.C_QuestLog.GetQuestLogChoiceInfo
    _G.C_AddOns = { IsAddOnLoaded = function() return false end, GetAddOnMetadata = function() return "1.0.0.18" end }
    _G.IsAddOnLoaded = _G.C_AddOns.IsAddOnLoaded
    _G.GetAddOnMetadata = _G.C_AddOns.GetAddOnMetadata
    _G.C_ChatInfo = { RegisterAddonMessagePrefix = function() end }
    _G.ChatFrame_AddMessageEventFilter = function() end
    _G.Settings = { RegisterCanvasLayoutCategory = function(p, t) return { panel = p, title = t } end, RegisterAddOnCategory = function() end }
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

    local NPCS = {
        [11867] = { name = "Woo Ping",          zoneID = 1519, spawns = { [1519] = { { 57, 57 } } } },
        [11865] = { name = "Buliwyf Stonehand", zoneID = 1537, spawns = { [1537] = { { 61, 89 } } } },
        [13084] = { name = "Bixi Wobblebonk",   zoneID = 1537, spawns = { [1537] = { { 62, 89 } } } },
        [11866] = { name = "Ilyenia Moonfire",  zoneID = 1657, spawns = { [1657] = { { 57, 46 } } } },
        [11868] = { name = "Sayoc",             zoneID = 1637, spawns = { [1637] = { { 81, 19 } } } },
        [2704]  = { name = "Hanashi",           zoneID = 1637, spawns = { [1637] = { { 81, 19 } } } },
        [11869] = { name = "Ansekhwa",          zoneID = 1638, spawns = { [1638] = { { 41, 62 } } } },
        [11870] = { name = "Archibald",         zoneID = 1497, spawns = { [1497] = { { 57, 32 } } } },
    }
    _G.LibQuestieDB = {
        RequireContract = function() return true end,
        Enum = { raceMaskById = { [4] = 8 }, classMaskById = { [1] = 1, [3] = 4, [4] = 8, [8] = 128 } },
        Quest = {
            Get = function(id, key)
                if id == 500 then
                    if key == "name" then return "Test Quest" end
                    if key == "questLevel" then return 15 end
                    if key == "requiredLevel" then return 12 end
                    if key == "zoneOrSort" then return 1581 end
                end
            end,
            GetAllIds = function() return { 500 } end,
        },
        Npc = { Get = function(id, key) return NPCS[id] and NPCS[id][key] end },
        Object = { Get = function() return nil end },
        Item = { Get = function() return nil end },
        Support = {
            Get = function(name)
                if name == "ZoneDB" then
                    return {
                        private = {
                            areaIdToUiMapId = { [1581] = 291, [1519] = 1453, [1537] = 1455, [1657] = 1457, [1637] = 1454, [1638] = 1456, [1497] = 1458 },
                            uiMapIdToAreaId = { [291] = 1581 },
                            subZoneToParentZone = {},
                            dungeons = { [1581] = { "The Deadmines", {} } },
                        },
                        instanceIdToAreaId = { [36] = 1581 },
                    }
                end
            end,
        },
    }
    _G.ForeverDungeonJournal_NS = {
        CurrentDungeon = function() return "The Deadmines" end,
        TurnInInsideDungeon = function() return false end,
        DB = {
            ["The Deadmines"] = {
                levelMin = 12, levelMax = 22,
                bosses = {},
                quests = { { id = 500, name = "Test Quest", requires = 12 } },
            },
        },
    }
    _G.PawnGetItemData = function(link) return { Link = link } end
    _G.PawnIsItemAnUpgrade = function()
        return { { PercentUpgrade = 0.28, LocalizedScaleName = "Hunter" } }
    end
end

local function fireEvent(ev, ...)
    for _, f in ipairs(eventFrames[ev] or {}) do
        if f._scripts.OnEvent then f._scripts.OnEvent(f, ev, ...) end
    end
end

local function loadAddon()
    local ns = {}
    for _, file in ipairs({ "Locales.lua", "Core.lua", "Prices.lua", "VersionCheck.lua", "Theme.lua", "Conflicts.lua", "QuestProgress.lua", "QuestLinks.lua", "Flight.lua", "QuestTracker.lua" }) do
        local chunk = assert(addonfile(file))
        chunk("QuestTrackerPro", ns)
    end
    fireEvent("ADDON_LOADED", "QuestTrackerPro")
    fireEvent("PLAYER_LOGIN")
    fireEvent("PLAYER_ENTERING_WORLD")
    for _, t in ipairs(timers) do t.fn() end
    return ns
end

local function getQuestInfo()
    local d = _G.QuestTrackerProAPI.GetDungeonQuests("deadmines", "The Deadmines")
    return d and d.quests and d.quests[1]
end

local function detailsScrollChild()
    local win = _G.QuestTrackerProDetailsFrame
    if not win then return nil end
    for _, ch in ipairs(win._children or {}) do
        if ch._scrollChild then return ch._scrollChild end
    end
    return nil
end

local function detailsHasText(sc, pat1, pat2)
    if not sc then return false end
    local function scan(frame)
        if frame ~= sc and frame.IsShown and not frame:IsShown() then return false end
        for _, fs in ipairs(frame._fontStrings or {}) do
            if not fs.IsShown or fs:IsShown() then
                local t = fs:GetText() or ""
                if t:find(pat1, 1, true) and (not pat2 or t:find(pat2, 1, true)) then
                    return true
                end
            end
        end
        for _, ch in ipairs(frame._children or {}) do
            if scan(ch) then return true end
        end
        return false
    end
    return scan(sc)
end

-- 1. Level 15 Hunter + 1H Sword (not trained yet, Alliance)
setupEnv()
state.choices = { 1001 }
loadAddon()
local q = getQuestInfo()
checkEq(q.rewards[1].upgrade, true, "lvl 15 Hunter 1H Sword is a trainable upgrade")
check(q.rewards[1].upgradeText and q.rewards[1].upgradeText:find("train", 1, true) ~= nil, "lvl 15 Hunter 1H Sword tag mentions train")

-- The "why do it" lines are in the tooltip of the tag beside the status.
local function worthTip()
    local pill = _G.QuestTrackerProDetailsFrame and _G.QuestTrackerProDetailsFrame.worthPill
    if not (pill and pill:IsShown()) then return "" end
    _G.GameTooltip._lines = {}
    pill:GetScript("OnEnter")(pill)
    return table.concat(_G.GameTooltip._lines or {}, "\n")
end

-- Details window shows training info and clicking sets waypoint to Woo Ping
_G.QuestTrackerProAPI.OpenQuestDetails(500)
local detailsWin = _G.QuestTrackerProDetailsFrame
local sc = detailsScrollChild()
check(detailsWin and detailsWin:IsShown(), "Details window opened")
local wt = worthTip()
check(wt:find("Woo Ping", 1, true) ~= nil and wt:find("Stormwind City", 1, true) ~= nil, "Why-do-it tag tooltip mentions Woo Ping (Stormwind City)")

-- Hover and click reward row
local rewardBtn
for _, ch in ipairs(sc and sc._children or {}) do
    if ch.itemID == 1001 then rewardBtn = ch break end
end
check(rewardBtn ~= nil, "Found reward button for 1H Sword")
if rewardBtn then
    rewardBtn:GetScript("OnEnter")(rewardBtn)
    local tipText = table.concat(_G.GameTooltip._lines or {}, "\n")
    check(tipText:find("Woo Ping", 1, true) ~= nil, "Reward tooltip mentions Woo Ping")
    check(tipText:find("waypoint", 1, true) ~= nil, "Reward tooltip mentions click waypoint")
    rewardBtn:GetScript("OnClick")(rewardBtn)
    check(#state.waypoints == 1 and state.waypoints[1].title:find("Woo Ping", 1, true) ~= nil, "Clicking reward row sets waypoint to Woo Ping")
end

-- 2. Hunter trains 1H Swords -> warning disappears on SPELLS_CHANGED
state.spells[201] = true
fireEvent("SPELLS_CHANGED")
q = getQuestInfo()
checkEq(q.rewards[1].upgrade, true, "Trained Hunter 1H Sword stays upgrade")
check(q.rewards[1].upgradeText and not q.rewards[1].upgradeText:find("train", 1, true), "Trained Hunter 1H Sword removes train tag")

-- 3. Level 15 Hunter + Polearm -> NOT an upgrade (needs level 20), then unlocks at 20
setupEnv()
state.choices = { 1002 }
loadAddon()
q = getQuestInfo()
checkEq(q.rewards[1].upgrade, false, "lvl 15 Hunter Polearm is NOT an upgrade (needs lvl 20)")
state.level = 20
fireEvent("PLAYER_LEVEL_UP", 20)
q = getQuestInfo()
checkEq(q.rewards[1].upgrade, true, "lvl 20 Hunter Polearm becomes trainable upgrade")
check(q.rewards[1].upgradeText and q.rewards[1].upgradeText:find("train", 1, true) ~= nil, "lvl 20 Hunter Polearm shows train tag")

-- 4. Level 15 Hunter + 1H Mace -> NEVER usable
setupEnv()
state.choices = { 1003 }
loadAddon()
q = getQuestInfo()
checkEq(q.rewards[1].upgrade, false, "lvl 15 Hunter 1H Mace is NEVER an upgrade")

-- 5. Level 15 Hunter + Mail Chest -> NOT usable below 40, trainable at 40, clean once trained
setupEnv()
state.spells[9077] = true -- Leather known
state.choices = { 1004 }
loadAddon()
q = getQuestInfo()
checkEq(q.rewards[1].upgrade, false, "lvl 15 Hunter Mail chest is NOT an upgrade")
state.level = 40
fireEvent("PLAYER_LEVEL_UP", 40)
q = getQuestInfo()
checkEq(q.rewards[1].upgrade, true, "lvl 40 Hunter Mail chest becomes trainable upgrade")
check(q.rewards[1].upgradeText and q.rewards[1].upgradeText:find("train", 1, true) ~= nil, "lvl 40 Hunter Mail shows train tag before visiting trainer")
state.spells[8737] = true
fireEvent("SPELLS_CHANGED")
q = getQuestInfo()
check(q.rewards[1].upgradeText and not q.rewards[1].upgradeText:find("train", 1, true), "lvl 40 Hunter Mail clears train tag after learning Mail")

-- 5b. Level 39 Warrior + Plate Chest -> NOT usable below 40, trainable at 40, clean once trained
setupEnv()
state.className, state.classFile, state.classID = "Warrior", "WARRIOR", 1
state.level = 39
state.spells = { [196] = true, [8737] = true }
state.choices = { 1010 }
loadAddon()
q = getQuestInfo()
checkEq(q.rewards[1].upgrade, false, "lvl 39 Warrior Plate chest is NOT an upgrade")
state.level = 40
fireEvent("PLAYER_LEVEL_UP", 40)
q = getQuestInfo()
checkEq(q.rewards[1].upgrade, true, "lvl 40 Warrior Plate chest becomes trainable upgrade")
check(q.rewards[1].upgradeText and q.rewards[1].upgradeText:find("train", 1, true) ~= nil, "lvl 40 Warrior Plate shows train tag before visiting trainer")
state.spells[750] = true
fireEvent("SPELLS_CHANGED")
q = getQuestInfo()
check(q.rewards[1].upgradeText and not q.rewards[1].upgradeText:find("train", 1, true), "lvl 40 Warrior Plate clears train tag after learning Plate Mail")

-- 6. Level 15 Hunter + Cloth Cloak -> always wearable
setupEnv()
state.choices = { 1005 }
loadAddon()
q = getQuestInfo()
checkEq(q.rewards[1].upgrade, true, "lvl 15 Hunter Cloth cloak is wearable")

-- 7. Level 15 Hunter + Sword requiring level 18 -> NOT usable at 15, unlocks at 18
setupEnv()
state.choices = { 1006 }
state.spells[201] = true
loadAddon()
q = getQuestInfo()
checkEq(q.rewards[1].upgrade, false, "lvl 15 Hunter req-18 Sword is NOT an upgrade")
state.level = 18
fireEvent("PLAYER_LEVEL_UP", 18)
q = getQuestInfo()
checkEq(q.rewards[1].upgrade, true, "lvl 18 Hunter req-18 Sword becomes an upgrade")

-- 8. Level 15 Hunter + Offhand 1H Axe -> NOT usable at 15 (Dual Wield is lvl 20), trainable at 20, clean once trained
setupEnv()
state.choices = { 1007 }
loadAddon()
q = getQuestInfo()
checkEq(q.rewards[1].upgrade, false, "lvl 15 Hunter Off-hand weapon is NOT an upgrade")
state.level = 20
fireEvent("PLAYER_LEVEL_UP", 20)
q = getQuestInfo()
checkEq(q.rewards[1].upgrade, true, "lvl 20 Hunter Off-hand weapon needs Dual Wield training")
check(q.rewards[1].upgradeText and q.rewards[1].upgradeText:find("train", 1, true) ~= nil, "lvl 20 Off-hand shows train tag")
state.spells[674] = true
fireEvent("SPELLS_CHANGED")
q = getQuestInfo()
check(q.rewards[1].upgradeText and not q.rewards[1].upgradeText:find("train", 1, true), "Dual Wield learned clears train tag")

-- 9. Level 15 Rogue + 1H Axe (WoW Forever) -> trainable!
setupEnv()
state.className, state.classFile, state.classID = "Rogue", "ROGUE", 4
state.spells = { [1180] = true } -- Daggers only
state.choices = { 1008 }
loadAddon()
q = getQuestInfo()
checkEq(q.rewards[1].upgrade, true, "lvl 15 Rogue 1H Axe is trainable in Forever")
_G.QuestTrackerProAPI.OpenQuestDetails(500)
check(worthTip():find("Buliwyf Stonehand", 1, true) ~= nil, "Alliance Rogue 1H Axe suggests Buliwyf Stonehand (Ironforge)")

-- 10. Horde distance sorting: on Kalimdor, Hanashi (Orgrimmar) comes before Archibald (Undercity)
setupEnv()
state.faction = "Horde"
state.playerPos = { cont = 1, wx = 60, wy = 60 }
state.choices = { 1001 }
loadAddon()
_G.QuestTrackerProAPI.OpenQuestDetails(500)
check(worthTip():find("Hanashi (Orgrimmar)", 1, true) ~= nil, "Horde on Kalimdor lists Hanashi (Orgrimmar)")

-- 11. Level 15 Mage + Leather armor -> NEVER wearable
setupEnv()
state.className, state.classFile, state.classID = "Mage", "MAGE", 8
state.spells = { [227] = true, [5009] = true }
state.choices = { 1009 }
loadAddon()
q = getQuestInfo()
checkEq(q.rewards[1].upgrade, false, "Mage Leather chest is NEVER an upgrade")

-- 12. WhoWonThat money choice is NOT suppressed when the other choice is unusable
setupEnv()
state.choices = { 1003, 1008 } -- 1003 Mace (unusable for Hunter, val 1100), 1008 Axe (not Pawn upgrade if Pawn returns nil)
_G.PawnIsItemAnUpgrade = function() return nil end
_G.WhoWonThatAPI = {
    GetItemValue = function(link)
        local id = tonumber(link:match("item:(%d+)"))
        return ITEMS[id] and ITEMS[id].val or 0, "vendor"
    end,
    FormatMoney = function(c) return tostring(c) .. "c" end,
}
loadAddon()
_G.QuestTrackerProAPI.OpenQuestDetails(500)
local sawStar = false
for _, ch in ipairs(detailsScrollChild()._children or {}) do
    if ch.itemID == 1003 and ch.reward and ch.reward.wwtBestChoice then sawStar = true end
end
check(sawStar, "WhoWonThat best-value choice works even with unusable weapon in choices")

-- 13. A quest the database knows no places for (one Forever added): placed where the game marks it - its objective
-- while open, its turn-in once complete.
setupEnv()
local complete = false
_G.C_QuestLog.IsComplete = function() return complete end
_G.C_QuestLog.GetLogIndexForQuestID = function(id) if id == 500 then return 1 end end
_G.C_QuestLog.GetNextWaypoint = function(id) if id == 500 then return 1429, 0.4, 0.6 end end
local qns = loadAddon()
local G = qns.QT.groups
local og = G(500, "objective")
check(#og == 1 and og[1].game and og[1].pts[1].map == 1429 and og[1].pts[1].x == 40 and og[1].pts[1].y == 60,
    "open quest without data: its objective at the game's mark")
check(og[1].pts[1].cont ~= nil, "the game's mark has a world position")
check(#G(500, "turnin") == 0, "open quest without data: no turn-in guessed")
complete = true
_G.GetTime = function() return 200 end
check(#G(500, "turnin") == 1 and G(500, "turnin")[1].game, "complete quest without data: its turn-in at the game's mark")

-- 14. A flight master near the player whose flight path the character does not know: said once (and not when the
-- game's flight points know it, nor after the flight map was opened at them).
local function band(a, b)
    local r, v = 0, 1
    while a > 0 and b > 0 do
        if a % 2 == 1 and b % 2 == 1 then r = r + v end
        a, b, v = math.floor(a / 2), math.floor(b / 2), v * 2
    end
    return r
end
local function flightRun(nodes, opened)
    setupEnv()
    _G.bit = { band = band }
    _G.IsInInstance = function() return false end
    _G.QuestTrackerProDB = nil
    local sounds = 0
    _G.PlaySound = function() sounds = sounds + 1 end
    _G.C_TaxiMap = { GetTaxiNodesForMap = function() return nodes end }
    local Q = _G.LibQuestieDB
    Q.Enum.npcFlags = { FLIGHT_MASTER = 8 }
    local get = Q.Npc.Get
    Q.Npc.Get = function(id, key)
        if id == 352 then
            local fm = { name = "Dungar Longdrink", npcFlags = 8 + 2, spawns = { [1581] = { { 50, 50 } } } }
            return fm[key]
        end
        return get(id, key)
    end
    Q.Npc.GetAllIds = function() return { 11867, 352 } end
    local fns = loadAddon()
    local tick = fns.TrackerShare.C.flightTick
    if opened then
        _G.UnitGUID = function(u) if u == "npc" then return "Creature-0-1-2-3-352-0000" end end
        fireEvent("TAXIMAP_OPENED")
    end
    tick() -- finds the flight masters
    for _, t in ipairs(timers) do t.fn() end
    tick()
    local first = sounds
    tick()
    return first, sounds
end
local first, again = flightRun({})
check(first == 1 and again == 1, "an unknown flight master near: said once (" .. first .. ", " .. again .. ")")
first = flightRun({ { nodeID = 1, position = { x = 0.5, y = 0.5 }, isUndiscovered = false },
    { nodeID = 7, position = { x = 0.9, y = 0.9 }, isUndiscovered = true } })
check(first == 0, "a flight point the game knows there: nothing said")
first = flightRun({ { nodeID = 1, position = { x = 0.5, y = 0.5 }, isUndiscovered = false } })
check(first == 1, "the game lists everything as discovered: not believed, said")
first = flightRun({ { nodeID = 1, position = { x = 0.5, y = 0.5 }, isUndiscovered = true } })
check(first == 1, "a flight point the game marks undiscovered there: said")
first = flightRun({}, true)
check(first == 0, "the flight map opened at them: known")
-- The other side's flight point next to it says nothing about this one.
first = flightRun({ { nodeID = 2, position = { x = 0.5, y = 0.5 }, isUndiscovered = false, faction = 1 },
    { nodeID = 1, position = { x = 0.5, y = 0.5 }, isUndiscovered = true, faction = 2 } })
check(first == 1, "a known flight point of the other side there: still said")
-- Known when it was on the flight map last opened (anywhere).
do
    local saved
    local function run()
        setupEnv()
        _G.bit = { band = band }
        _G.IsInInstance = function() return false end
        _G.QuestTrackerProDB = saved
        local sounds = 0
        _G.PlaySound = function() sounds = sounds + 1 end
        _G.C_TaxiMap = { GetTaxiNodesForMap = function() return {} end,
            GetAllTaxiNodes = function() return { { nodeID = 1, position = { x = 0.5, y = 0.5 }, state = 1 } } end }
        _G.GetTaxiMapID = function() return 1415 end
        local Q = _G.LibQuestieDB
        Q.Enum.npcFlags = { FLIGHT_MASTER = 8 }
        local get = Q.Npc.Get
        Q.Npc.Get = function(id, key)
            if id == 352 then return ({ name = "Dungar Longdrink", npcFlags = 8, spawns = { [1581] = { { 50, 50 } } } })[key] end
            return get(id, key)
        end
        Q.Npc.GetAllIds = function() return { 352 } end
        local fns = loadAddon()
        return fns, function() return sounds end
    end
    local fns = run()
    _G.UnitGUID = function(u) if u == "npc" then return "Creature-0-1-2-3-999-0000" end end
    fireEvent("TAXIMAP_OPENED")
    saved = _G.QuestTrackerProDB
    check(type(saved.flightNodes) == "table" and #saved.flightNodes == 1, "the known flight points saved")
    local fns2, count = run()
    local tick = fns2.TrackerShare.C.flightTick
    tick()
    for _, t in ipairs(timers) do t.fn() end
    tick()
    check(count() == 0, "a flight point saved from the flight map: nothing said")
    -- A DISTANT node is not learned: not saved, and dropped from what was saved before.
    do
        setupEnv()
        _G.bit = { band = band }
        _G.IsInInstance = function() return false end
        _G.QuestTrackerProDB = { flightNodesV = 2, flightNodes = { { nodeID = 9, cont = 0, wx = 1, wy = 1 } } }
        _G.C_TaxiMap = { GetTaxiNodesForMap = function() return {} end,
            GetAllTaxiNodes = function() return { { nodeID = 1, slotIndex = 1, position = { x = 0.5, y = 0.5 } },
                { nodeID = 9, slotIndex = 2, position = { x = 0.1, y = 0.1 } } } end }
        _G.TaxiNodeGetType = function(i) return i == 1 and "CURRENT" or "DISTANT" end
        _G.GetTaxiMapID = function() return 1415 end
        _G.UnitGUID = function(u) if u == "npc" then return "Creature-0-1-2-3-999-0000" end end
        loadAddon()
        fireEvent("TAXIMAP_OPENED")
        local list = _G.QuestTrackerProDB.flightNodes
        check(#list == 1 and list[1].nodeID == 1, "a DISTANT node is not a known flight point")
        _G.TaxiNodeGetType = nil
    end
    -- Regression #6: a node with state == nil and no slotIndex is NOT saved as known.
    saved = nil
    setupEnv()
    _G.bit = { band = band }
    _G.IsInInstance = function() return false end
    _G.QuestTrackerProDB = nil
    _G.C_TaxiMap = { GetTaxiNodesForMap = function() return {} end,
        GetAllTaxiNodes = function() return { { nodeID = 9, position = { x = 0.5, y = 0.5 }, state = nil } } end }
    _G.GetTaxiMapID = function() return 1415 end
    _G.UnitGUID = function(u) if u == "npc" then return "Creature-0-1-2-3-999-0000" end end
    loadAddon()
    fireEvent("TAXIMAP_OPENED")
    check(not (_G.QuestTrackerProDB.flightNodes and _G.QuestTrackerProDB.flightNodes[1]),
        "a node with state == nil is not saved as known")
end

print(("Reward Usability Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
