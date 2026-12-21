-- Unit and integration tests for QuestTrackerPro theme detection, presets,
-- user overrides, live UI sync (EllesmereUI, ElvUI, Tukui, NDui, Blizzard),
-- options UI, and the tracker's (Tracker/) frame skinning.
--
-- Run with: lua.exe tests/test_themes.lua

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
        io.stderr:write(("FAIL: %s (expected %s, got %s)\n"):format(
            tostring(msg), tostring(expected), tostring(actual)))
    end
end

local function approx(a, b, eps)
    eps = eps or 0.002
    return type(a) == "number" and type(b) == "number" and math.abs(a - b) <= eps
end

local function checkColor(actual, er, eg, eb, ea, msg)
    local ok = type(actual) == "table"
        and approx(actual[1], er)
        and approx(actual[2], eg)
        and approx(actual[3], eb)
        and (ea == nil or approx(actual[4], ea))
    if ok then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write(("FAIL: %s (got {%s, %s, %s, %s}, expected {%s, %s, %s, %s})\n"):format(
            tostring(msg),
            tostring(actual and actual[1]), tostring(actual and actual[2]),
            tostring(actual and actual[3]), tostring(actual and actual[4]),
            tostring(er), tostring(eg), tostring(eb), tostring(ea)))
    end
end

---------------------------------------------------------------------------
-- Minimal WoW API & Frame Mock Harness
---------------------------------------------------------------------------

local createdFrames = {}
local createdFonts = {}
local eventFrames = {}
local timers = {}
local hookCalls = {}

local function makeRegion(kind)
    local r = {
        _kind = kind,
        _shown = true,
        _alpha = 1,
        _points = {},
        _color = nil,
        _vertexColor = nil,
        _font = { "Fonts\\FRIZQT__.TTF", 12, "" },
        _shadow = { 0, 0 },
        _text = "",
        _width = 120,
        _height = 14,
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
        self._fontObj = obj
        if obj and obj.GetFont then
            local p, s, f = obj:GetFont()
            self._font = { p, s, f }
        end
    end
    function r:SetFont(p, s, f) self._font = { p, s, f or "" } end
    function r:GetFont() return self._font[1], self._font[2], self._font[3] end
    function r:SetShadowOffset(x, y) self._shadow = { x, y } end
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
    function r:SetStartPoint() end
    function r:SetEndPoint() end
    function r:SetThickness() end
    function r:CreateAnimationGroup()
        return {
            SetLooping = function() end,
            CreateAnimation = function()
                return { SetFromAlpha = function() end, SetToAlpha = function() end, SetDuration = function() end }
            end,
            Play = function() end,
            Stop = function() end,
        }
    end
    return r
end

local function makeFrame(ftype, name, parent, template)
    local f = makeRegion(ftype)
    f._name = name
    f._parent = parent
    f._template = template
    f._scripts = {}
    f._hooks = {}
    f._events = {}
    f._children = {}
    f._regions = {}
    f._checked = false
    f._enabled = true
    f._width = 300
    f._height = 200
    f._left, f._top, f._right, f._bottom = 100, 700, 400, 500
    f._backdrop = nil
    f._backdropColor = nil
    f._backdropBorderColor = nil
    f._scroll = 0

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
    function f:FireScript(ev, ...)
        if self._scripts[ev] then self._scripts[ev](self, ...) end
        if self._hooks[ev] then
            for _, fn in ipairs(self._hooks[ev]) do fn(self, ...) end
        end
    end
    function f:SetFrameStrata(s) self._strata = s end
    function f:GetFrameStrata() return self._strata end
    function f:Raise() self._raised = (self._raised or 0) + 1 end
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
    function f:GetCenter() return self._left + self._width / 2, self._top - self._height / 2 end
    function f:GetLeft() return self._left end
    function f:GetTop() return self._top end
    function f:GetRight() return self._left + self._width end
    function f:GetBottom() return self._top - self._height end
    function f:GetSize() return self._width, self._height end
    function f:IsMouseOver() return false end
    function f:IsForbidden() return false end
    function f:SetScrollChild(ch) self._scrollChild = ch end
    function f:SetVerticalScroll(v) self._scroll = v end
    function f:GetVerticalScroll() return self._scroll end
    function f:SetBackdrop(bd) self._backdrop = bd end
    function f:GetBackdrop() return self._backdrop end
    function f:SetBackdropColor(r1, g1, b1, a1) self._backdropColor = { r1, g1, b1, a1 } end
    function f:SetBackdropBorderColor(r1, g1, b1, a1) self._backdropBorderColor = { r1, g1, b1, a1 } end
    function f:GetRegions() return table.unpack(self._regions) end
    function f:GetChildren() return table.unpack(self._children) end
    function f:CreateTexture(_, layer)
        local t = makeRegion("Texture")
        t._layer = layer
        self._regions[#self._regions + 1] = t
        return t
    end
    function f:CreateFontString(_, layer, fontObj)
        local fs = makeRegion("FontString")
        fs._layer = layer
        if fontObj then fs:SetFontObject(fontObj) end
        self._regions[#self._regions + 1] = fs
        return fs
    end
    function f:CreateLine() return makeRegion("Line") end
    function f:SetOwner() end
    function f:AddLine() end
    function f:NumLines() return 0 end
    -- edit boxes
    function f:SetAutoFocus() end
    function f:SetMultiLine() end
    function f:SetMaxLetters() end
    function f:SetCursorPosition() end
    function f:HighlightText() end
    function f:SetFocus() self._focus = true end
    function f:ClearFocus() self._focus = false end
    function f:HasFocus() return self._focus and true or false end
    function f:SetTextInsets() end
    function f:StartMoving() end
    function f:StopMovingOrSizing() end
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

local function resetEnvironment()
    createdFrames = {}
    createdFonts = {}
    eventFrames = {}
    timers = {}
    hookCalls = {}

    _G.QuestTrackerProDB = nil
    _G.EllesmereUI = nil
    _G.EllesmereUIDB = nil
    _G.ElvUI = nil
    _G.Tukui = nil
    _G.NDui = nil
    _G.GW = nil
    _G.LibStub = nil
    _G.LibQuestieDB = nil
    _G.Questie = nil

    _G.STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF"
    _G.UNIT_NAME_FONT = "Fonts\\FRIZQT__.TTF"
    _G.UISpecialFrames = {}
    _G.StaticPopupDialogs = {}
    _G.StaticPopup_Show = function() end
    _G.SlashCmdList = {}
    _G.BackdropTemplateMixin = {}
    _G.tinsert = table.insert
    _G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
    _G.GetLocale = function() return "enUS" end
    _G.GetTime = function() return 100 end
    _G.UnitClass = function() return "Mage", "MAGE", 8 end
    _G.UnitRace = function() return "Human", "Human", 1 end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.UnitLevel = function() return 60 end
    _G.InCombatLockdown = function() return false end
    _G.IsShiftKeyDown = function() return false end
    _G.IsControlKeyDown = function() return false end
    _G.IsAltKeyDown = function() return false end
    _G.GetCursorPosition = function() return 500, 500 end
    _G.CreateColor = function(r1, g1, b1, a1) return { r = r1, g = g1, b = b1, a = a1 } end
    _G.CreateFont = function(name)
        local fo = makeRegion("Font")
        _G[name] = fo
        createdFonts[name] = fo
        return fo
    end
    _G.CreateFrame = makeFrame
    _G.hooksecurefunc = function(tbl, fnName, hookFn)
        if type(tbl) == "table" and type(tbl[fnName]) == "function" then
            local orig = tbl[fnName]
            tbl[fnName] = function(...)
                orig(...)
                return hookFn(...)
            end
            hookCalls[#hookCalls + 1] = { tbl = tbl, fn = fnName }
        end
    end
    _G.RAID_CLASS_COLORS = {
        MAGE = { r = 0.25, g = 0.78, b = 0.92 },
        WARRIOR = { r = 0.78, g = 0.61, b = 0.43 },
    }
    _G.C_ClassColor = {
        GetClassColor = function(tok) return _G.RAID_CLASS_COLORS[tok] end,
    }
    _G.C_Timer = {
        After = function(delay, fn) timers[#timers + 1] = { delay = delay, fn = fn } end,
        NewTicker = function() return { Cancel = function() end } end,
    }
    _G.C_Map = {
        GetBestMapForUnit = function() return 1453 end,
        GetMapInfo = function() return { name = "Stormwind City", mapID = 1453 } end,
        GetAreaInfo = function() return "Stormwind City" end,
        GetPlayerMapPosition = function() return nil end,
    }
    _G.C_QuestLog = {
        GetNumQuestLogEntries = function() return 0 end,
        GetInfo = function() return nil end,
        IsComplete = function() return false end,
        IsFailed = function() return false end,
        GetQuestObjectives = function() return {} end,
        GetTitleForQuestID = function(id) return "Quest #" .. tostring(id) end,
    }
    _G.C_AddOns = {
        IsAddOnLoaded = function() return false end,
        GetAddOnMetadata = function() return "1.0.0.12" end,
    }
    _G.GetInstanceInfo = function() return "Eastern Kingdoms", "none", 0, "", 0, 0, false, 0 end
    _G.GetZoneText = function() return "Stormwind City" end
    _G.GetRealZoneText = function() return "Stormwind City" end
    _G.GetSubZoneText = function() return "" end
    _G.PlaySound = function() end
    _G.SOUNDKIT = { RAID_WARNING = 8959, IG_QUEST_LIST_COMPLETE = 2 }
    _G.GetAddOnMetadata = _G.C_AddOns.GetAddOnMetadata
    _G.IsAddOnLoaded = _G.C_AddOns.IsAddOnLoaded
    _G.IsInGroup = function() return false end
    _G.GetNumGroupMembers = function() return 0 end
    _G.IsInRaid = function() return false end
    _G.IsInInstance = function() return false, "none" end
    _G.C_ChatInfo = { RegisterAddonMessagePrefix = function() end }
    _G.ChatFrame_AddMessageEventFilter = function() end
    _G.GameTooltip_OnLoad = nil
    _G.Settings = {
        RegisterCanvasLayoutCategory = function(panel, title) return { panel = panel, title = title } end,
        RegisterAddOnCategory = function() end,
    }
    _G.UIParent = makeFrame("Frame", "UIParent")
    _G.UIParent:SetSize(1920, 1080)
    _G.Minimap = makeFrame("Frame", "Minimap")
    _G.Minimap:SetSize(140, 140)
    _G.GameTooltip = makeFrame("GameTooltip", "GameTooltip")
    _G.WorldMapFrame = makeFrame("Frame", "WorldMapFrame")
    _G.WorldMapFrame.GetMapID = function() return 1453 end
    _G.WorldMapFrame.GetCanvas = function() return makeFrame("Frame") end
    _G.ObjectiveTrackerFrame = makeFrame("Frame", "ObjectiveTrackerFrame")

    for _, fnName in ipairs({ "GameFontHighlightSmall", "GameFontHighlight", "GameFontNormal", "GameFontNormalLarge" }) do
        local fo = makeRegion("Font")
        fo:SetFont("Fonts\\FRIZQT__.TTF", 12, "")
        _G[fnName] = fo
    end
end

local function loadAddon(files)
    local ns = {}
    for _, name in ipairs(files) do
        local chunk, err = addonfile(name)
        assert(chunk, "loadfile failed for " .. name .. ": " .. tostring(err))
        chunk("QuestTrackerPro", ns)
    end
    return ns
end

local function fireEvent(ev, ...)
    for _, f in ipairs(eventFrames[ev] or {}) do
        if f._scripts.OnEvent then
            f._scripts.OnEvent(f, ev, ...)
        end
    end
end

local function flushTimers()
    local q = timers
    timers = {}
    for _, t in ipairs(q) do t.fn() end
end

---------------------------------------------------------------------------
-- Tests
---------------------------------------------------------------------------

-- 1. Auto-detection across all supported UIs
do
    resetEnvironment()
    local ns = loadAddon({ "Locales.lua", "Core.lua", "Theme.lua" })
    ns.InitDB()

    -- Standard WoW (no UI overhaul loaded)
    local id, label = ns.Theme.DetectUI()
    checkEq(id, "minimal", "DetectUI defaults to minimal when no UI addon is loaded")
    checkEq(label, "Minimal", "DetectUI label for minimal")
    checkEq(ns.Theme.EffectiveId(), "minimal", "EffectiveId resolves auto -> minimal")

    -- GW2 UI has no theme of its own: the default look stays
    _G.GW = {}
    id = ns.Theme.DetectUI()
    checkEq(id, "minimal", "GW2 UI is not a theme: DetectUI keeps the default")

    -- NDui
    _G.NDui = { {}, { db = { Skins = { SkinAlpha = 0.72 } } }, {}, { r = 0.2, g = 0.6, b = 1.0, Font = { "Fonts\\NDUI.TTF" } } }
    id = ns.Theme.DetectUI()
    checkEq(id, "ndui", "DetectUI detects NDui")
    local t = ns.Theme.Resolve()
    checkColor(t.accent, 0.2, 0.6, 1.0, 1.0, "NDui live accent read from DB.r/g/b")
    checkColor(t.bg, 0.04, 0.04, 0.04, 0.72, "NDui live SkinAlpha read from C.db.Skins.SkinAlpha")
    checkEq(t.font.path, "Fonts\\NDUI.TTF", "NDui live font read from DB.Font[1]")

    -- Tukui
    _G.Tukui = { {}, { General = { BackdropColor = { 0.12, 0.12, 0.12 }, BorderColor = { 0.3, 0.3, 0.3 } }, Medias = { Font = "Fonts\\TUKUI.TTF" } } }
    id = ns.Theme.DetectUI()
    checkEq(id, "tukui", "DetectUI detects Tukui")
    t = ns.Theme.Resolve()
    checkColor(t.bg, 0.12, 0.12, 0.12, 0.85, "Tukui live backdrop color")
    checkColor(t.border, 0.3, 0.3, 0.3, 1.0, "Tukui live border color")
    checkEq(t.font.path, "Fonts\\TUKUI.TTF", "Tukui live font path")

    -- ElvUI (both {r,g,b,a} and numeric array formats, plus LSM font + fontStyle)
    _G.ElvUI = { {
        media = {
            backdropfadecolor = { r = 0.05, g = 0.05, b = 0.07, a = 0.75 },
            backdropcolor = { 0.11, 0.11, 0.13, 0.92 },
            bordercolor = { r = 0.15, g = 0.15, b = 0.18 },
            rgbvaluecolor = { r = 0.1, g = 0.8, b = 0.4 },
            normFont = "Fonts\\ELV_NORM.TTF",
        },
        db = { general = { font = "Expressway", fontStyle = "NONE" } },
        Libs = { LSM = { Fetch = function(_, kind, name)
            if kind == "font" and name == "Expressway" then return "Fonts\\Expressway.TTF" end
        end } },
        UpdateMedia = function() end,
    } }
    id = ns.Theme.DetectUI()
    checkEq(id, "elvui", "DetectUI detects ElvUI")
    t = ns.Theme.Resolve()
    checkColor(t.bg, 0.05, 0.05, 0.07, 0.75, "ElvUI live backdropfadecolor")
    checkColor(t.band, 0.11, 0.11, 0.13, 0.92, "ElvUI live backdropcolor")
    checkColor(t.border, 0.15, 0.15, 0.18, 1.0, "ElvUI live bordercolor")
    checkColor(t.accent, 0.1, 0.8, 0.4, 1.0, "ElvUI live rgbvaluecolor")
    check(t.card.bg[4] == 0 and t.objDash, "ElvUI: a list without boxes")
    checkEq(t.font.path, "Fonts\\Expressway.TTF", "ElvUI live LSM font fetch")
    checkEq(t.font.flags, "", "ElvUI fontStyle NONE normalizes to empty flag")
    checkEq(t.font.shadow, true, "ElvUI shadow enabled when outline is empty")

    -- EllesmereUI (highest priority)
    _G.EllesmereUI = {
        ELLESMERE_GREEN = { r = 0.05, g = 0.82, b = 0.62 },
        GetFontPath = function(mod) return mod == "questTracker" and "Fonts\\EUI_Highway.TTF" or nil end,
        GetFontOutlineFlag = function() return "OUTLINE" end,
        GetFontUseShadow = function() return false end,
    }
    id = ns.Theme.DetectUI()
    checkEq(id, "ellesmere", "DetectUI detects EllesmereUI")
    t = ns.Theme.Resolve()
    checkColor(t.card.bg, 0, 0, 0, 0, "Auto with EllesmereUI: no boxes, as its own tracker")
    checkEq(t.levelInTitle, true, "Auto with EllesmereUI: the level in the title")
    checkColor(t.questTitle, 1, 0.91, 0.471, nil, "Auto with EllesmereUI: its tracker's title colour")
    checkEq(t.font.path, "Fonts\\EUI_Highway.TTF", "EllesmereUI live questTracker font")
    checkEq(t.font.flags, "OUTLINE", "EllesmereUI live outline flag")
    checkEq(t.font.shadow, false, "EllesmereUI shadow off when GetFontUseShadow returns false")
end

-- 2. EllesmereUI RegisterSkin + OnLooksChanged live callback + ElvUI UpdateMedia hook
do
    resetEnvironment()
    local registeredName, registeredApply, looksCb
    local skinnedCalls = {}
    _G.EllesmereUI = {
        ELLESMERE_GREEN = { r = 0.047, g = 0.824, b = 0.624 },
        RegisterSkin = function(name, apply)
            registeredName = name
            registeredApply = apply
        end,
        GetFontPath = function() return "Fonts\\EUI_Highway.TTF" end,
        GetFontOutlineFlag = function() return "" end,
        GetFontUseShadow = function() return true end,
    }
    local ns = loadAddon({ "Locales.lua", "Core.lua", "Theme.lua", "Conflicts.lua" })
    checkEq(registeredName, "QuestTrackerPro", "RegisterSkin called with QuestTrackerPro")
    check(type(registeredApply) == "function", "RegisterSkin received apply callback")

    local changeCount = 0
    ns.Theme.OnChange(function() changeCount = changeCount + 1 end)

    local mockS = {
        GetStyle = function() return "modern" end,
        GetAccentColor = function() return 0.9, 0.2, 0.5 end,
        GetFont = function() return "Fonts\\EUI_Modern.TTF", "" end,
        OnLooksChanged = function(fn) looksCb = fn end,
        Shell = function(f) skinnedCalls[#skinnedCalls + 1] = { "Shell", f } end,
        CloseButton = function(b) skinnedCalls[#skinnedCalls + 1] = { "CloseButton", b } end,
        Inset = function(i) skinnedCalls[#skinnedCalls + 1] = { "Inset", i } end,
        Button = function(b) skinnedCalls[#skinnedCalls + 1] = { "Button", b } end,
        Checkbox = function(c) skinnedCalls[#skinnedCalls + 1] = { "Checkbox", c } end,
        ScrollBar = function(s) skinnedCalls[#skinnedCalls + 1] = { "ScrollBar", s } end,
    }
    _G.EllesmereUIDB = { blizzWindowModernDefault = { r = 0.07, g = 0.07, b = 0.09, a = 0.95 } }
    registeredApply(mockS)
    check(changeCount >= 1, "RegisterSkin dispatch triggers OnChange")
    local t = ns.Theme.Resolve()
    check(t.accent[1] ~= 0.25, "Auto takes the UI's own accent, not the class colour")
    checkColor(t.bg, 0.07, 0.07, 0.09, 0.75, "EllesmereUI modern style colour at its tracker's opacity")

    -- Live accent change via OnLooksChanged
    mockS.GetAccentColor = function() return 0.2, 0.9, 0.7 end
    local before = changeCount
    looksCb()
    check(changeCount > before, "S.OnLooksChanged triggers live theme change")
    t = ns.Theme.Resolve()
    check(t.accent[1] ~= 0.25, "Still the UI's accent after OnLooksChanged")

    -- Dialog skinning when theme is auto (ellesmere), and skipped when overridden to minimal
    local dlg1 = makeFrame("Frame", "TestDlg1", _G.UIParent, "BasicFrameTemplateWithInset")
    ns.Theme.RegisterDialog(dlg1, { close = dlg1.CloseButton, inset = dlg1.Inset })
    local shellCount = 0
    for _, c in ipairs(skinnedCalls) do if c[1] == "Shell" and c[2] == dlg1 then shellCount = shellCount + 1 end end
    checkEq(shellCount, 1, "Dialog skinned with EllesmereUI Shell when theme=auto")

    ns.InitDB().quests.theme = "minimal"
    local dlg2 = makeFrame("Frame", "TestDlg2", _G.UIParent, "BasicFrameTemplateWithInset")
    ns.Theme.RegisterDialog(dlg2, { close = dlg2.CloseButton, inset = dlg2.Inset })
    local shell2 = 0
    for _, c in ipairs(skinnedCalls) do if c[1] == "Shell" and c[2] == dlg2 then shell2 = shell2 + 1 end end
    checkEq(shell2, 0, "Dialog NOT skinned by EllesmereUI when user overrode theme to minimal")
end

-- 3. ElvUI UpdateMedia live hook + Dialog skinning
do
    resetEnvironment()
    local elvSkinned = {}
    local E = {
        media = {
            backdropfadecolor = { 0.06, 0.06, 0.06, 0.8 },
            backdropcolor = { 0.1, 0.1, 0.1, 0.95 },
            bordercolor = { 0, 0, 0 },
            rgbvaluecolor = { 0.3, 0.6, 1.0 },
            normFont = "Fonts\\ELV.TTF",
        },
        db = { general = { fontStyle = "OUTLINE" } },
        UpdateMedia = function() end,
        GetModule = function(_, name)
            if name == "Skins" then
                return {
                    HandleFrame = function(_, f) elvSkinned[#elvSkinned + 1] = { "Frame", f } end,
                    HandleButton = function(_, b) elvSkinned[#elvSkinned + 1] = { "Button", b } end,
                    HandleCheckBox = function(_, c) elvSkinned[#elvSkinned + 1] = { "CheckBox", c } end,
                    HandleCloseButton = function(_, b) elvSkinned[#elvSkinned + 1] = { "Close", b } end,
                    HandleScrollBar = function(_, s) elvSkinned[#elvSkinned + 1] = { "Scroll", s } end,
                }
            end
        end,
    }
    _G.ElvUI = { E }
    local ns = loadAddon({ "Locales.lua", "Core.lua", "Theme.lua" })
    fireEvent("ADDON_LOADED", "QuestTrackerPro")
    fireEvent("PLAYER_LOGIN")

    local changeCount = 0
    ns.Theme.OnChange(function() changeCount = changeCount + 1 end)

    E.media.rgbvaluecolor = { 1, 0.3, 0.3 }
    E.UpdateMedia()
    checkEq(changeCount, 1, "ElvUI UpdateMedia triggers live theme refresh")
    checkColor(ns.Theme.Resolve().accent, 1, 0.3, 0.3, 1.0, "ElvUI live accent updated after UpdateMedia")

    local dlg = makeFrame("Frame", "ElvDlg", _G.UIParent, "BasicFrameTemplateWithInset")
    ns.Theme.RegisterDialog(dlg, { close = dlg.CloseButton })
    local gotFrame = false
    for _, entry in ipairs(elvSkinned) do if entry[1] == "Frame" and entry[2] == dlg then gotFrame = true end end
    check(gotFrame, "ElvUI Skins:HandleFrame called for dialog when ElvUI is active")
end

-- 4. User overrides (theme, accent class/custom, bgAlpha, border, font + LSM, outline, reset)
do
    resetEnvironment()
    _G.LibStub = {
        GetLibrary = function(_, name)
            if name == "LibSharedMedia-3.0" then
                return {
                    List = function() return { "Ubuntu", "Poppins" } end,
                    Fetch = function(_, kind, key)
                        if kind == "font" and key == "Ubuntu" then return "Fonts\\Ubuntu.ttf" end
                        if kind == "font" and key == "Poppins" then return "Fonts\\Poppins.ttf" end
                    end,
                }
            end
        end,
    }
    local ns = loadAddon({ "Locales.lua", "Core.lua", "Theme.lua" })
    local q = ns.InitDB().quests

    -- Retired looks (midnight, dark and its old name slate) fall back to Minimal, and the setting is moved too
    local t
    for _, old in ipairs({ "slate", "dark", "midnight" }) do
        q.theme = old
        t = ns.Theme.Resolve()
        checkEq(t.id, "minimal", "Retired theme " .. old .. " resolves to minimal")
        checkEq(q.theme, "minimal", "Retired theme " .. old .. " is migrated to minimal in the settings")
        checkEq(ns.Theme.Resolve(old).id, "minimal", "Resolve(" .. old .. ") gives minimal")
    end

    -- Override to minimal (borderless, centred zone and section labels)
    q.theme = "minimal"
    t = ns.Theme.Resolve()
    checkEq(t.backdrop.edgeFile, nil, "Minimal theme has no edgeFile")
    checkEq(t.backdrop.edgeSize, 0, "Minimal theme has edgeSize 0")
    checkColor(t.bg, 0.03, 0.03, 0.035, 0.40, "Minimal theme dark list panel")
    checkEq(t.header.align, "center", "Minimal centres the zone name and quest count")
    checkEq(t.section.align, "center", "Minimal centres the section labels")
    checkColor(t.accent, 0.25, 0.78, 0.92, 1.0, "Minimal accent is the class colour (Mage)")

    -- Override accent to class color (MAGE = 0.25, 0.78, 0.92)
    q.themeAccentMode = "class"
    t = ns.Theme.Resolve()
    checkColor(t.accent, 0.25, 0.78, 0.92, 1.0, "Class color accent override uses player class color")
    checkColor(t.rule, 0.25, 0.78, 0.92, 0.40, "Divider rule tracks class color accent")

    -- Override accent to custom color
    q.themeAccentMode = "custom"
    q.themeAccentColor = { 0.8, 0.2, 0.9 }
    t = ns.Theme.Resolve()
    checkColor(t.accent, 0.8, 0.2, 0.9, 1.0, "Custom accent override uses custom RGB")

    -- Override background opacity to 0% (transparent) and 50%
    q.themeBgAlpha = 0
    t = ns.Theme.Resolve()
    check(approx(t.bg[4], 0) and approx(t.band[4], 0), "0% bg alpha makes bg and band transparent")
    q.themeBgAlpha = 0.5
    t = ns.Theme.Resolve()
    check(approx(t.bg[4], 0.5) and approx(t.band[4], 0.62), "50% bg alpha updates bg and band opacity")

    -- Override border on minimal theme -> thin 1px and blizzard
    q.theme = "minimal"
    q.themeBorder = "thin"
    t = ns.Theme.Resolve()
    checkEq(t.backdrop.edgeFile, "Interface\\Buttons\\WHITE8X8", "Border override thin sets WHITE8X8")
    checkEq(t.backdrop.edgeSize, 1, "Border override thin sets edgeSize=1")
    check((t.border[4] or 0) > 0.1, "Border override thin gives visible border alpha on borderless theme")

    q.themeBorder = "none"
    t = ns.Theme.Resolve()
    checkEq(t.backdrop.edgeFile, nil, "Border override none removes edgeFile")
    check(approx(t.border[4], 0), "Border override none zeroes border alpha")

    -- Font override (built-in + LSM)
    local choices = ns.Theme.FontChoices()
    check(#choices >= 7, "FontChoices includes built-ins + LibSharedMedia fonts")
    q.themeFont = "arial"
    checkEq(ns.Theme.Resolve().font.path, "Fonts\\ARIALN.TTF", "Built-in font override arial resolves")
    q.themeFont = "lsm:Ubuntu"
    checkEq(ns.Theme.Resolve().font.path, "Fonts\\Ubuntu.ttf", "LSM font override resolves via Fetch")
    checkEq(ns.Theme.FontLabel("lsm:Ubuntu"), "Ubuntu", "FontLabel strips lsm: prefix")

    -- Outline override
    q.themeOutline = "THICKOUTLINE"
    t = ns.Theme.Resolve()
    checkEq(t.font.flags, "THICKOUTLINE", "Outline override THICKOUTLINE")
    checkEq(t.font.shadow, false, "Shadow disabled for THICKOUTLINE")
    q.themeOutline = "NONE"
    t = ns.Theme.Resolve()
    checkEq(t.font.flags, "", "Outline override NONE sets empty flag")
    checkEq(t.font.shadow, true, "Shadow enabled for NONE")

    -- ResetOverrides restores defaults
    ns.Theme.ResetOverrides()
    checkEq(q.theme, "auto", "ResetOverrides restores theme=auto")
    checkEq(q.themeAccentMode, "theme", "ResetOverrides restores themeAccentMode=theme")
    checkEq(q.themeBgAlpha, nil, "ResetOverrides restores themeBgAlpha=nil")
    checkEq(q.themeBorder, "theme", "ResetOverrides restores themeBorder=theme")
    checkEq(q.themeFont, "theme", "ResetOverrides restores themeFont=theme")
    checkEq(q.themeOutline, "theme", "ResetOverrides restores themeOutline=theme")
end

-- 5. Full integration test: load the tracker (Tracker/) + Core.lua + Theme.lua, fire login, switch themes live!
do
    resetEnvironment()
    _G.LibQuestieDB = {
        RequireContract = function(v) return v == 5 end,
        Enum = { raceMaskById = {}, classMaskById = {} },
        Quest = {
            Get = function(id, key)
                if id == 101 then
                    if key == "name" then return "Test Wolf Hunt" end
                    if key == "questLevel" then return 60 end
                    if key == "zoneOrSort" then return 1519 end
                    if key == "objectivesText" then return { "Slay wolves in Elwynn" } end
                end
                return nil
            end,
            AllIds = function() return { 101 } end,
        },
        Npc = { Get = function() return nil end },
        Object = { Get = function() return nil end },
        Item = { Get = function() return nil end },
        Support = {
            Get = function(name)
                if name == "ZoneDB" then
                    return {
                        private = {
                            areaIdToUiMapId = { [1519] = 1453 },
                            uiMapIdToAreaId = { [1453] = 1519 },
                            subZoneToParentZone = {},
                            dungeons = {},
                        },
                        instanceIdToAreaId = {},
                    }
                end
                return {}
            end,
        },
    }
    _G.C_QuestLog.GetNumQuestLogEntries = function() return 1 end
    _G.C_QuestLog.GetInfo = function(idx)
        if idx == 1 then
            return { questID = 101, title = "Test Wolf Hunt", level = 60, isHeader = false }
        end
        return nil
    end
    _G.C_QuestLog.IsOnQuest = function(id) return id == 101 end
    _G.C_QuestLog.GetLogIndexForQuestID = function(id) return id == 101 and 1 or nil end
    _G.C_QuestLog.GetQuestObjectives = function(id)
        if id == 101 then
            return { { text = "Wolves slain: 2/5", finished = false, numFulfilled = 2, numRequired = 5 } }
        end
        return {}
    end
    _G.GetQuestDifficultyColor = function() return { r = 1, g = 0.82, b = 0 } end
    _G.GetQuestLogQuestText = function() return "Hunt some wolves.", "Slay 5 wolves." end

    _G.EllesmereUI = {
        ELLESMERE_GREEN = { r = 0.05, g = 0.85, b = 0.65 },
        GetFontPath = function() return "Fonts\\EUI_Highway.TTF" end,
        GetFontOutlineFlag = function() return "OUTLINE" end,
        GetFontUseShadow = function() return false end,
    }
    local ns = loadAddon({ "Locales.lua", "Core.lua", "Prices.lua", "Shapes.lua", "Theme.lua", "Looks.lua", "LookWidgets.lua", "LookEditor.lua", "Conflicts.lua", "QuestProgress.lua", "QuestLinks.lua", "QuestTracker.lua" })
    fireEvent("ADDON_LOADED", "QuestTrackerPro")
    fireEvent("PLAYER_LOGIN")
    flushTimers()

    -- Verify created fonts match EllesmereUI initially
    local textFont = _G["QTPTextFont"]
    local titleFont = _G["QTPTitleFont"]
    local headFont = _G["QTPHeadFont"]
    check(textFont ~= nil and titleFont ~= nil and headFont ~= nil, "QTP font objects created on login")
    local fp, fs, ff = textFont:GetFont()
    local _, tfs = titleFont:GetFont()
    checkEq(fp, "Fonts\\EUI_Highway.TTF", "Tracker font matches EllesmereUI on login")
    checkEq(ff, "OUTLINE", "Tracker font outline matches EllesmereUI on login")
    checkEq(tfs, 12, "Auto: the quest title at the UI tracker's size")
    checkEq(fs, 10, "Auto: objectives at the UI tracker's size")

    -- Verify tracker frame and alert/toast frames got EllesmereUI theme
    local qtf = _G["QuestTrackerProFrame"]
    local af = _G["QuestTrackerProAlertFrame"]
    local tf = _G["QuestTrackerProToastFrame"]
    check(qtf ~= nil and af ~= nil and tf ~= nil, "Tracker, Alert, and Toast frames created")
    checkColor(qtf._backdropColor, 0.035, 0.035, 0.035, 0.75, "Tracker frame backdrop: the UI tracker's colour and opacity")
    checkEq(qtf:GetBackdrop().edgeFile, "Interface\\Buttons\\WHITE8X8", "Tracker uses 1px WHITE8X8 border in EllesmereUI")

    -- Open options window and verify BuildOptions controls were created and populated
    ns.OpenWindow()
    local opt = _G["QuestTrackerProOptionsFrame"]
    check(opt ~= nil and opt:IsShown(), "Options window opens cleanly with theme controls")

    -- Switch live to Minimal + Custom opacity 40% + Class Accent!
    local q = ns.InitDB().quests
    q.theme = "minimal"
    q.themeBgAlpha = 0.4
    q.themeAccentMode = "class"
    ns.Theme.NotifyChange()

    checkEq(qtf:GetBackdrop().edgeFile, nil, "Live theme switch to Minimal removes the EllesmereUI edge")
    checkColor(qtf._backdropColor, 0.03, 0.03, 0.035, 0.4, "Live bg alpha override applied to tracker")
    fp, _, ff = textFont:GetFont()
    checkEq(fp, "Fonts\\FRIZQT__.TTF", "Live theme switch updates font to the Minimal font")
    checkEq(ff, "", "Live theme switch clears the EllesmereUI outline")

    -- Switch live to Minimal (borderless)
    q.theme = "minimal"
    q.themeBgAlpha = nil
    ns.Theme.NotifyChange()
    checkEq(qtf:GetBackdrop().edgeFile, nil, "Live switch to minimal removes tracker border")
    checkColor(qtf._backdropColor, 0.03, 0.03, 0.035, 0.40, "Live switch to minimal updates bg alpha")

    -- Click a quest line to open QuestTrackerProDetailsFrame and verify it themes live too
    local lineClicked = false
    for _, f in ipairs(createdFrames) do
        if f.questID == 101 and f._scripts.OnClick then
            f:FireScript("OnClick", "LeftButton")
            lineClicked = true
            break
        end
    end
    check(lineClicked, "Quest line rendered in tracker and clickable")
    local df = _G["QuestTrackerProDetailsFrame"]
    check(df ~= nil and df:IsShown(), "QuestTrackerProDetailsFrame opened on click")
    checkEq(df:GetBackdrop().edgeFile, nil, "DetailsFrame starts in minimal borderless theme")
    check(df.edgeFrame ~= nil and df.edgeFrame:IsShown(), "DetailsFrame shows hairline edgeFrame in borderless theme")
    check(df.go ~= nil and df.map ~= nil and df.link ~= nil and df.abandon ~= nil and df.close ~= nil,
        "DetailsFrame creates themed footer and close buttons")
    checkEq(df.go:GetBackdrop().edgeFile, "Interface\\Buttons\\WHITE8X8", "DetailsFrame Go button uses flat themed backdrop")
    checkEq(df.abandon:GetBackdrop().edgeFile, "Interface\\Buttons\\WHITE8X8", "DetailsFrame Abandon button uses flat themed backdrop")

    q.theme = "auto"
    ns.Theme.NotifyChange()
    checkEq(df:GetBackdrop().edgeFile, "Interface\\Buttons\\WHITE8X8", "Live theme change updates open DetailsFrame border")
    check(not df.edgeFrame:IsShown(), "DetailsFrame hides hairline edgeFrame when theme has border")
    checkColor(df.go._backdropBorderColor, 0.25, 0.78, 0.92, 0.60, "DetailsFrame primary CTA respects class accent override")
    q.themeAccentMode = "theme"
    ns.Theme.NotifyChange()
    checkColor(df.go._backdropBorderColor, 0.05, 0.85, 0.65, 0.60, "DetailsFrame primary CTA uses the UI's accent in Auto")

    -- Abandon from DetailsFrame syncs both selections and never passes blank GetAbandonQuestName() (" ")
    local selectedLegacy, selectedModern = 2, 999
    local abandonArmedLegacy, abandonArmedModern = false, false
    local popupShownWhich, popupShownName
    _G.GetQuestLogSelection = function() return selectedLegacy end
    _G.SelectQuestLogEntry = function(idx) selectedLegacy = idx end
    _G.C_QuestLog.GetSelectedQuest = function() return selectedModern end
    _G.C_QuestLog.SetSelectedQuest = function(qid) selectedModern = qid end
    _G.SetAbandonQuest = function() abandonArmedLegacy = (selectedLegacy == 1) end
    _G.C_QuestLog.SetAbandonQuest = function() abandonArmedModern = (selectedModern == 101) end
    _G.GetAbandonQuestName = function() return " " end
    _G.StaticPopup_Hide = function() end
    _G.StaticPopup_Show = function(which, arg1)
        popupShownWhich, popupShownName = which, arg1
    end
    df.abandon:FireScript("OnClick", "LeftButton")
    check(abandonArmedLegacy and abandonArmedModern, "Abandon syncs both legacy and C_QuestLog selections before arming")
    checkEq(selectedLegacy, 2, "Abandon restores legacy quest log selection")
    checkEq(selectedModern, 999, "Abandon restores C_QuestLog selection")
    checkEq(popupShownWhich, "ABANDON_QUEST", "Abandon shows ABANDON_QUEST confirmation popup")
    checkEq(popupShownName, "Quest #101", "Abandon passes real quest title instead of blank GetAbandonQuestName()")
    _G.GetQuestLogSelection, _G.SelectQuestLogEntry = nil, nil
    _G.C_QuestLog.GetSelectedQuest, _G.C_QuestLog.SetSelectedQuest = nil, nil
    _G.SetAbandonQuest, _G.C_QuestLog.SetAbandonQuest, _G.GetAbandonQuestName = nil, nil, nil
    _G.StaticPopup_Hide, _G.StaticPopup_Show = nil, function() end

    -- Reset appearance live
    ns.Theme.ResetOverrides()
    checkEq(qtf:GetBackdrop().edgeFile, "Interface\\Buttons\\WHITE8X8", "ResetOverrides restores EllesmereUI border live")
    fp = select(1, textFont:GetFont())
    checkEq(fp, "Fonts\\EUI_Highway.TTF", "ResetOverrides restores EllesmereUI font live")

    -- Test Alert and Toast live re-skinning
    local toastRow = tf.rows[1]
    check(toastRow ~= nil, "Toast row 1 exists")
    q.theme = "minimal"
    ns.Theme.NotifyChange()
    checkEq(af:GetBackdrop().edgeFile, nil, "Live theme updates AlertFrame to Minimal (no edge)")
    q.theme = "auto"
    ns.Theme.NotifyChange()
    checkEq(af:GetBackdrop().edgeFile, "Interface\\Buttons\\WHITE8X8", "Live theme updates AlertFrame border")
    checkEq(toastRow:GetBackdrop().edgeFile, "Interface\\Buttons\\WHITE8X8", "Live theme updates Toast row border")

    -- Test Options UI interactive controls: 3x3 Theme Cards, Hover Live Preview, Click Apply, Reset
    local themeCards = {}
    local pvBox
    local resetBtn
    for _, f in ipairs(createdFrames) do
        if f.themeId and f._kind == "Button" then
            themeCards[f.themeId] = f
        elseif f.previewBox then
            pvBox = f.previewBox
        elseif f._kind == "Button" and f._scripts and f._scripts.OnClick and f:GetText() == "Reset appearance" then
            resetBtn = f
        end
    end
    check(pvBox ~= nil, "Live preview box created in options window")
    local cardCount = 0
    for _ in pairs(themeCards) do cardCount = cardCount + 1 end
    checkEq(cardCount, #ns.Theme.LIST, "One visual theme card per theme in options window")
    check(resetBtn ~= nil, "Found Reset appearance button in options window")

    -- The two choices
    check(themeCards.auto:IsEnabled(), "Auto card is enabled")
    check(themeCards.minimal:IsEnabled(), "Minimal card is enabled")
    check(themeCards.midnight == nil and themeCards.dark == nil, "Midnight and Dark are gone")
    check(themeCards.elvui == nil and themeCards.blizzard == nil, "Retired themes have no card")

    -- Hovering Minimal card previews Minimal in previewBox WITHOUT mutating saved setting or tracker
    if themeCards.minimal and pvBox then
        local beforeTheme = q.theme
        local beforeTrackerEdge = qtf:GetBackdrop().edgeFile
        themeCards.minimal:FireScript("OnEnter")
        checkEq(q.theme, beforeTheme, "Hovering theme card does not mutate saved theme")
        checkEq(qtf:GetBackdrop().edgeFile, beforeTrackerEdge, "Hovering theme card does not mutate real tracker")
        checkEq(pvBox:GetBackdrop().edgeFile, nil, "Hovering Minimal card updates previewBox border live")

        -- Leaving the card restores previewBox to the active theme (Auto with EllesmereUI: a flat edge)
        themeCards.minimal:FireScript("OnLeave")
        checkEq(pvBox:GetBackdrop().edgeFile, "Interface\\Buttons\\WHITE8X8", "Leaving card restores previewBox to the active theme")

        -- Clicking the card applies it to both settings and the real tracker
        themeCards.minimal:FireScript("OnClick", "LeftButton")
        checkEq(q.theme, "minimal", "Clicking Minimal card updates settings().theme")
        checkEq(qtf:GetBackdrop().edgeFile, nil, "Clicking Minimal card updates real tracker live")
    end

    if resetBtn then
        resetBtn:FireScript("OnClick", "LeftButton")
        checkEq(q.theme, "auto", "Clicking Reset appearance restores theme=auto")
        checkEq(pvBox:GetBackdrop().edgeFile, "Interface\\Buttons\\WHITE8X8", "Reset updates previewBox back to EllesmereUI")
    end

    -- Test Cleanup frame opens cleanly
    _G.SlashCmdList.QUESTTRACKERPRO("clean")
    local cf = _G["QuestTrackerProCleanupFrame"]
    check(cf ~= nil and cf:IsShown(), "/qb clean opens CleanupFrame without error")

    -- Test /qb notify notifications
    _G.SlashCmdList.QUESTTRACKERPRO("notify")
    flushTimers()
    check(af:IsShown() and tf:IsShown(), "/qb notify displays alert and toast notifications")
end

-- 6. Integration with Panel.lua, Setup.lua, Core.lua OpenLookWindow, and QuestTrackerProAPI
do
    resetEnvironment()
    local panelDropdownOpts, panelThemeSetting
    local registeredCategories = {}
    _G.Settings = {
        VarType = { Boolean = "boolean", Number = "number", String = "string" },
        RegisterVerticalLayoutCategory = function(name)
            local cat = { _name = name, _id = #registeredCategories + 1, GetID = function(self) return self._id end }
            registeredCategories[#registeredCategories + 1] = cat
            return cat
        end,
        RegisterVerticalLayoutSubcategory = function(parent, name)
            return { _parent = parent, _name = name }
        end,
        RegisterAddOnSetting = function(cat, key, var, tbl, varType, label, def)
            local s = {
                _key = var, _tbl = tbl, _cb = nil,
                SetValueChangedCallback = function(self, cb) self._cb = cb end,
                SetValue = function(self, v)
                    self._tbl[self._key] = v
                    if self._cb then self._cb(self, v) end
                end,
            }
            if var == "theme" then panelThemeSetting = s end
            return s
        end,
        CreateCheckbox = function() return {} end,
        CreateSliderOptions = function() return {} end,
        CreateSlider = function() return {} end,
        CreateControlTextContainer = function()
            local data = {}
            return {
                Add = function(_, v, l) data[#data + 1] = { value = v, label = l } end,
                GetData = function() return data end,
            }
        end,
        CreateDropdown = function(_, setting, optsFn)
            if setting == panelThemeSetting then panelDropdownOpts = optsFn end
        end,
        RegisterAddOnCategory = function() end,
        OpenToCategory = function() return true end,
    }
    _G.EllesmereUI = {
        ELLESMERE_GREEN = { r = 0.05, g = 0.85, b = 0.65 },
        GetFontPath = function() return "Fonts\\EUI_Highway.TTF" end,
        GetFontOutlineFlag = function() return "OUTLINE" end,
        GetFontUseShadow = function() return false end,
    }
    _G.LibQuestieDB = {
        RequireContract = function() return true end,
        Enum = { raceMaskById = {}, classMaskById = {} },
        Quest = { Get = function() return nil end },
        Npc = { Get = function() return nil end },
        Object = { Get = function() return nil end },
        Item = { Get = function() return nil end },
        Support = { Get = function() return {} end },
    }

    local ns = loadAddon({
        "Locales.lua", "Core.lua", "Prices.lua", "Theme.lua", "Conflicts.lua",
        "QuestProgress.lua", "QuestLinks.lua", "QuestTracker.lua",
        "Integrations.lua", "Setup.lua", "Panel.lua",
    })
    fireEvent("ADDON_LOADED", "QuestTrackerPro")
    fireEvent("PLAYER_LOGIN")
    flushTimers()

    -- Panel.lua registered and filters theme dropdown to available themes; Auto names no UI addon
    check(ns.settingsCategory ~= nil, "Panel.RegisterPanel succeeded")
    check(panelDropdownOpts ~= nil, "Panel registered theme dropdown")
    if panelDropdownOpts then
        local opts = panelDropdownOpts()
        local byVal = {}
        for _, o in ipairs(opts) do byVal[o.value] = o.label end
        checkEq(byVal.auto, "Auto", "Panel dropdown auto option is just Auto (no UI addon named)")
        check(byVal.minimal ~= nil and byVal.midnight == nil and byVal.dark == nil and byVal.blizzard == nil,
            "Panel dropdown offers exactly Auto and Minimal")
        check(byVal.elvui == nil and byVal.tukui == nil and byVal.ndui == nil,
            "Panel dropdown omits unavailable UIs")
    end

    -- OpenLookWindow raises above SettingsPanel in DIALOG strata
    ns.OpenLookWindow()
    local opt = _G["QuestTrackerProOptionsFrame"]
    check(opt ~= nil and opt:IsShown(), "OpenLookWindow opens Look editor")
    checkEq(opt:GetFrameStrata(), "DIALOG", "Look editor uses DIALOG strata to sit above SettingsPanel")
    check((opt._raised or 0) >= 1, "Look editor calls Raise() when shown")

    -- Setup.lua step 6 (Look) uses CardLabel, grays out unavailable UIs, and updates on theme change
    ns.ShowSetup()
    local setup = _G["QuestTrackerProSetup"]
    check(setup ~= nil and setup:IsShown(), "ShowSetup opens Setup guide")
    setup:Go(2)
    local lookPage = setup.pages[2]
    check(lookPage:IsShown(), "Setup step 2 (Look) is shown, right after the welcome")
    -- The Look step shows two cards: Auto (default) and Minimal.
    local cards = {}
    for _, f in ipairs(createdFrames) do
        if f._kind == "Button" and f.setupTheme then cards[f.setupTheme] = f end
    end
    check(cards.auto ~= nil and cards.minimal ~= nil and cards.midnight == nil and cards.dark == nil,
        "Setup look page shows Auto and Minimal cards")
    check(cards.elvui == nil and cards.blizzard == nil, "Setup look page has no retired themes")
    if cards.minimal then
        cards.minimal:FireScript("OnClick", "LeftButton")
        checkEq(ns.InitDB().quests.theme, "minimal", "Clicking the Minimal card in Setup applies the theme")
        check(cards.minimal.check:IsShown() and not cards.auto.check:IsShown(),
            "Setup marks only the chosen theme card")
    end

    -- Setup.lua: all 9 visual pages navigate and paint cleanly
    checkEq(#setup.pages, 9, "Setup guide builds all 9 pages")
    for i = 1, 8 do
        setup:Go(i)
        check(setup.pages[i]:IsShown(), ("Setup step %d shows cleanly"):format(i))
    end

    -- With a scoring addon there, the guide asks which one to use.
    local picked, before = "pawn", ns.Auction
    ns.Auction = {
        HasScoringAddon = function() return true end,
        Engines = function() return { { id = "pawn", name = "Pawn" }, { id = "qtp", name = "QTP" } } end,
        Engine = function() return { id = picked } end,
        SetEngine = function(id) picked = id end,
    }
    assert(addonfile("Setup.lua"))("QuestTrackerPro", ns)
    ns.ShowSetup()
    local asked = _G["QuestTrackerProSetup"]
    checkEq(#asked.pages, 10, "Setup guide adds the scoring page with a scoring addon")
    asked:Go(5)
    check(asked.pages[5]:IsShown(), "the scoring page shows cleanly")
    ns.Auction = before
    setup:Go(2)

    -- QuestTrackerProAPI GetTheme & OnThemeChanged
    local apiNotified = 0
    _G.QuestTrackerProAPI.OnThemeChanged(function() apiNotified = apiNotified + 1 end)
    local apiTheme = _G.QuestTrackerProAPI.GetTheme()
    checkEq(apiTheme.id, "minimal", "QuestTrackerProAPI.GetTheme returns current theme id")
    panelThemeSetting:SetValue("auto")
    check(apiNotified >= 1, "Panel theme change notifies QuestTrackerProAPI.OnThemeChanged")
    checkEq(_G.QuestTrackerProAPI.GetTheme().id, "ellesmere", "QuestTrackerProAPI.GetTheme reflects the switch to Auto")
end

-- 7. Item tooltip deduplication: never add the same quest twice to an item tooltip
do
    resetEnvironment()
    local tipLines = { "Wolf Pelt" }
    local tip = _G.GameTooltip
    local function syncLines()
        for i = 1, 10 do
            local fs = _G["GameTooltipTextLeft" .. i]
            if tipLines[i] then
                if not fs then
                    fs = makeRegion("FontString")
                    _G["GameTooltipTextLeft" .. i] = fs
                end
                fs:SetText(tipLines[i])
                fs:Show()
            elseif fs then
                fs:SetText("")
                fs:Hide()
            end
        end
    end
    syncLines()
    function tip:NumLines() return #tipLines end
    function tip:GetLeftLine(i) return _G["GameTooltipTextLeft" .. i] end
    function tip:AddLine(txt)
        tipLines[#tipLines + 1] = tostring(txt)
        syncLines()
    end
    function tip:GetItem() return "Wolf Pelt", "|Hitem:1234::::::::60:::::|h[Wolf Pelt]|h" end
    function tip:GetUnit() return nil end

    _G.LibQuestieDB = {
        RequireContract = function() return true end,
        Enum = { raceMaskById = {}, classMaskById = {} },
        Quest = {
            Get = function(id, key)
                if id == 101 and key == "name" then return "Wolf Hunt" end
                if id == 101 and key == "objectives" then return { nil, nil, { { 1234, 5 } } } end
                return nil
            end,
        },
        Npc = { Get = function() return nil end },
        Object = { Get = function() return nil end },
        Item = { Get = function() return nil end },
        Support = { Get = function() return {} end },
    }
    _G.C_QuestLog.GetNumQuestLogEntries = function() return 1 end
    _G.C_QuestLog.GetInfo = function(idx)
        return idx == 1 and { questID = 101, title = "Wolf Hunt", level = 60, isHeader = false } or nil
    end
    _G.C_QuestLog.GetTitleForQuestID = function(id) return id == 101 and "Wolf Hunt" or nil end
    _G.C_QuestLog.GetQuestObjectives = function(id)
        return id == 101 and { { text = "Wolf Pelt: 2/5", type = "item", finished = false, numFulfilled = 2, numRequired = 5 } } or {}
    end

    loadAddon({ "Locales.lua", "Core.lua", "Prices.lua", "Theme.lua", "Conflicts.lua", "QuestProgress.lua" })
    fireEvent("ADDON_LOADED", "QuestTrackerPro")
    fireEvent("PLAYER_LOGIN")

    tip:FireScript("OnTooltipSetItem")
    tip:FireScript("OnTooltipSetItem")
    -- Even if OnTooltipCleared fires without wiping lines, existing line guard prevents duplicates
    tip:FireScript("OnTooltipCleared")
    tip:FireScript("OnTooltipSetItem")

    local titleCount = 0
    for _, line in ipairs(tipLines) do
        if line == "Wolf Hunt" then titleCount = titleCount + 1 end
    end
    checkEq(titleCount, 1, "Item tooltip shows quest title exactly once across rapid/repeated calls")
end

-- Extra looks (Core/ThemeLooks.lua): Classic and Slate are listed, resolve to their own tables, and the
-- tracker's helpers for them (count at the right, framed cards) work.
do
    resetEnvironment()
    local ns = loadAddon({ "Locales.lua", "Core.lua", "Theme.lua", "ThemeLooks.lua" })
    ns.InitDB()
    local T = ns.Theme
    local listed = {}
    for _, e in ipairs(T.LIST) do listed[e.id] = e.labelKey end
    for _, id in ipairs({ "classic", "slatecard" }) do
        check(listed[id] ~= nil, "Look listed in the options: " .. id)
        check(T.IsThemeAvailable(id), "Look always available: " .. id)
        check(T.ThemeLabel(id) ~= id and T.ThemeLabel(id) ~= nil, "Look has a label: " .. id)
        check(T.CardLabel(id) ~= id, "Look has a card label: " .. id)
        ns.InitDB().quests.theme = id
        checkEq(T.EffectiveId(), id, "Picked look is the effective one: " .. id)
        local t = T.Resolve()
        checkEq(t.id, id, "Resolve builds the look: " .. id)
    end
    checkEq(listed.minimal, "THEME_MINIMAL", "Minimal stays listed")
    checkEq(T.LIST[1].id, "auto", "Auto stays first")

    ns.InitDB().quests.theme = "obsidian"
    checkEq(T.EffectiveId(), "minimal", "Retired Obsidian look: Minimal")

    local t

    -- Classic: free-standing; the game's own tracker.
    ns.InitDB().quests.theme = "classic"
    t = T.Resolve()
    checkEq(t.trackerBgAlpha, 0, "Classic: no window behind the tracker")
    checkEq(t.card.bg[4], 0, "Classic: no box behind a quest")
    checkEq(t.headerArt, "ui-questtracker-primary-objective-header", "Classic: the game's header art")
    checkEq(t.sectionArt, "UI-QuestTracker-Secondary-Objective-Header", "Classic: the game's section art")
    checkEq(t.bar.style, "none", "Classic: no progress bars, as the game's tracker")
    checkEq(t.font.flags, "", "Classic: shadow without outline")
    check(t.poi and t.plainLevel and t.abandonHover, "Classic: quest icons, plain level, abandon on hover")

    -- Slate: framed cards drawn through one pooled backdrop frame per card.
    ns.InitDB().quests.theme = "slatecard"
    t = T.Resolve()
    checkEq(t.bar.style, "segments", "Slate: segmented bars")
    check(t.card.edgeFile ~= nil and t.chipBox, "Slate: framed cards and a boxed level")
    check(t.cardAll and t.sectionPlate ~= nil, "Slate: every section on cards, labels on plates")
    local parent = CreateFrame("Frame")
    local c = T.MakeCard(parent)
    T.PaintCard(c, parent, 0, 10, 200, 40, t.card)
    check(c.art ~= nil and c.art:IsShown(), "Slate: the framed card is shown")
    check(not c.bg:IsShown(), "Slate: the flat fill is hidden under the frame")
    local art = c.art
    T.PaintCard(c, parent, 0, 60, 200, 30, t.card, { 0.2, 1, 0.2 })
    check(c.art == art, "Slate: the card's frame is made once and reused")
    T.HideCard(c)
    check(not c.art:IsShown(), "Slate: hiding the card hides its frame")
    -- Back to a flat look: the frame stays hidden.
    ns.InitDB().quests.theme = "minimal"
    T.PaintCard(c, parent, 0, 10, 200, 40, T.Resolve().card)
    check(not c.art:IsShown(), "Flat card after Slate: no frame")
    ns.InitDB().quests.theme = "auto"
end

-- The tracker's helpers for those looks.
do
    resetEnvironment()
    local ns = loadAddon({ "Locales.lua", "Core.lua", "Prices.lua", "Theme.lua", "ThemeLooks.lua", "Conflicts.lua",
        "QuestProgress.lua", "QuestLinks.lua", "QuestTracker.lua" })
    fireEvent("ADDON_LOADED", "QuestTrackerPro")
    fireEvent("PLAYER_LOGIN")
    flushTimers()
    local C = ns.TrackerShare.C
    ns.InitDB().quests.theme = "slatecard"
    ns.Theme.ApplyTo(C)
    local text, o = C.splitCount("Wastewander Thief slain: 6/10", { icon = "x" })
    checkEq(text, "Wastewander Thief slain", "Count at the right: text without the count")
    checkEq(o and o.right, "6/10", "Count at the right: the count")
    checkEq(o and o.icon, "x", "Count at the right: other options kept")
    text, o = C.splitCount("8/10 Ogres slain", {})
    checkEq(text, "Ogres slain", "Count first (some locales): text")
    checkEq(o.right, "8/10", "Count first (some locales): count")
    text = C.splitCount("Talk to Rexxar")
    checkEq(text, "Talk to Rexxar", "No count: text unchanged")
    local _, od = C.splitCount("Bandit slain: 10/10", {}, true)
    check(od.rightColor == C.dim, "A finished objective's count is dim")
    local opts = C.objectiveOpts(0.5, 6)
    checkEq(opts.barMax, 6, "Objective options carry how many are needed")
    local gen = C.lookGen
    ns.InitDB().quests.theme = "minimal"
    ns.Theme.ApplyTo(C)
    check(C.lookGen ~= gen, "Applying a theme bumps the look generation")
    checkEq(C.countRight, false, "Minimal: counts stay in the text")
    text = C.splitCount("Wastewander Thief slain: 6/10", {})
    checkEq(text, "Wastewander Thief slain: 6/10", "Minimal: text unchanged")
    ns.InitDB().quests.theme = "auto"
end

-- The player's own looks (Core/Looks.lua) and their editor (Core/LookEditor.lua).
do
    resetEnvironment()
    _G.QuestTrackerProNodes = nil
    local ns = loadAddon({ "Locales.lua", "Core.lua", "Prices.lua", "Shapes.lua", "Theme.lua", "ThemeLooks.lua", "Looks.lua",
        "LookWidgets.lua", "LookEditor.lua", "Conflicts.lua", "QuestProgress.lua", "QuestLinks.lua", "QuestTracker.lua" })
    fireEvent("ADDON_LOADED", "QuestTrackerPro")
    fireEvent("PLAYER_LOGIN")
    flushTimers()
    local T, Looks, q = ns.Theme, ns.Looks, ns.InitDB().quests
    local L = ns.L

    checkEq(#Looks.List(), 0, "No own looks at first")
    checkEq(rawget(_G, "QuestTrackerProNodes") and QuestTrackerProNodes.looks, nil, "Nothing saved by looking")

    -- A snapshot of each built-in look draws like it.
    for _, entry in ipairs(T.LIST) do
        q.theme = entry.id
        local from = T.Resolve()
        local made = Looks.Build(Looks.Snapshot(from), T.PresetKit)
        checkEq(made.poi and true or false, from.poi and true or false, entry.id .. " copy: quest marks")
        checkEq(made.cardAll and true or false, from.cardAll and true or false, entry.id .. " copy: cards")
        checkEq(made.headerArt, from.headerArt, entry.id .. " copy: title bar art")
        checkEq(made.sectionArt, from.sectionArt, entry.id .. " copy: section art")
        checkEq(made.bar.style, from.bar.style, entry.id .. " copy: bar style")
        checkEq(made.layout.questGap, from.layout.questGap, entry.id .. " copy: space between quests")
        checkColor(made.accent, from.accent[1], from.accent[2], from.accent[3], 1, entry.id .. " copy: accent")
    end

    -- A code goes out and comes back.
    q.theme = "slatecard"
    local values = Looks.Snapshot(T.Resolve())
    values.accent = { 1, 0, 0, 1 }
    values.questgap, values.font = 9, "lsm:Friz; =!% Test"
    local code = Looks.Encode("Zażółć !;= look", values)
    check(code:match("^QTP2!![%w_%-]+!%x+$") ~= nil, "The code is one plain word")
    local name, back = Looks.Decode(code)
    checkEq(name, "Zażółć !;= look", "The name survives the code")
    checkColor(back.accent, 1, 0, 0, 1, "A colour survives the code")
    checkEq(back.questgap, 9, "A number survives the code")
    checkEq(back.font, "lsm:Friz; =!% Test", "A font name survives the code")
    checkEq(back.card, "framed", "A choice survives the code")
    checkEq(select(1, Looks.Decode("  " .. code:sub(1, 40) .. "\n" .. code:sub(41) .. " ")), name,
        "Line breaks picked up on the way do not matter")

    -- Bad codes are refused, with the reason.
    local function why(c) local n, e = Looks.Decode(c); return n == nil and e or ("accepted " .. tostring(n)) end
    checkEq(why(""), "empty", "Nothing pasted")
    checkEq(why("hello"), "format", "Not a code")
    checkEq(why(code:sub(1, #code - 60)), "damaged", "A code cut short")
    local swapped = code:sub(11, 11) == "A" and "B" or "A"
    checkEq(why(code:sub(1, 10) .. swapped .. code:sub(12)), "damaged", "A changed code")
    checkEq(why((code:gsub("^QTP2", "QTP3"))), "version", "A newer version's code")

    -- Only what differs from the defaults travels.
    local plain = Looks.Encode("Plain", {})
    check(#plain < 30, "A look of defaults is a tiny code: " .. #plain)
    local small = Looks.Encode("Red", { accent = { 1, 0, 0, 1 }, questgap = 9, strike = true })
    check(#small < 40, "Three changes stay short: " .. #small)
    check(select(2, Looks.Decode(small)).strike == true, "A flag survives the code")
    checkEq(select(2, Looks.Decode(plain)).headh, 24, "Defaults come back")

    -- The format is fixed: this code must mean the same in every later version.
    local pinName, pin, pinLayout = Looks.Decode("QTP2!!A1Bpbg8CBQEBCgFAAfQBAoL_AACZFZ4bAP8AJQNFSgRyYWlkUQVhcmlhbA!8cb7a5")
    checkEq(pinName, "Pin", "The pinned code's name")
    check(pin.frame == "thin" and pin.card == "box" and pin.headh == 30 and pin.strike and pin.font == "arial"
        and pin.bartex == "raid", "Its choices, numbers, flags and names")
    checkColor(pin.bg, 1, 0, 0, 0.6, "A see-through colour", 0.003)
    checkColor(pin.accent, 0, 1, 0, 1, "An opaque colour")
    check(pinLayout.order[1] == "log" and pinLayout.order[2] == "weekly" and pinLayout.hidden.shop
        and pinLayout.width == 320 and pinLayout.height == 500, "Its layout")

    -- A whole look fits one chat line, and comes back as it was.
    for _, id in ipairs({ "minimal", "classic", "slatecard" }) do
        q.theme = id
        local snap = Looks.Snapshot(T.Resolve())
        local full = Looks.Encode("My " .. id, snap)
        check(#full <= 255, "A whole look's code is short: " .. id .. " " .. #full)
        local _, got = Looks.Decode(full)
        check(Looks.Encode("My " .. id, got) == full, "and survives the round trip: " .. id)
    end
    q.theme = "auto"
    local numbered = {}
    for _, entry in ipairs(Looks.WIRE) do
        for _, key in ipairs(type(entry) == "table" and entry or { entry }) do
            check(Looks.FIELDS[key] ~= nil, "A known field: " .. key)
            check(not numbered[key], "Numbered once: " .. key)
            numbered[key] = true
        end
    end
    for key in pairs(Looks.FIELDS) do check(numbered[key], "Every field is in the code format: " .. key) end
    check(#Looks.WIRE <= 127, "A field's number fits seven bits")

    -- Shapes: they travel in the code, are drawn by the theme, and no two pieces of a box overlap.
    local shaped = Looks.Clean({ card = "box", cardshape = "chamfer", cardcorners = "diag", cardsize = "12",
        cardedgew = 2, bar = "gloss", barshape = "slant" })
    local _, back = Looks.Decode(Looks.Encode("s", shaped))
    for _, key in ipairs({ "cardshape", "cardcorners", "cardsize", "cardedgew", "barshape" }) do
        checkEq(back[key], shaped[key], "A shape comes back from its code: " .. key)
    end
    local drawnShape = Looks.Build(shaped, T.PresetKit)
    check(drawnShape.card.shape.shape == "chamfer" and drawnShape.card.shape.size == 12, "The card's shape")
    checkEq(drawnShape.bar.shape, "slant", "The bar's shape")
    local snapShape = Looks.Snapshot(drawnShape)
    check(snapShape.cardshape == "chamfer" and snapShape.cardsize == "12" and snapShape.barshape == "slant",
        "A copy of a shaped look keeps its shapes")
    checkEq(Looks.Build(Looks.Clean({ card = "round" }), T.PresetKit).card.round, 6, "A rounded style is as before")
    for _, card in ipairs({ "box", "lines" }) do
        checkEq(Looks.Build(Looks.Clean({ card = card, cardstripe = true }), T.PresetKit).card.stripe, nil,
            card .. " cards: the stripe switched on is drawn")
        checkEq(Looks.Build(Looks.Clean({ card = card, cardstripe = false }), T.PresetKit).card.stripe, false,
            card .. " cards: the stripe switched off is not")
    end

    local boxes = {}
    local parent = { GetEffectiveScale = function() return 1 end }
    function parent:CreateTexture()
        local t = {}
        function t:SetPoint(_, _, _, x, y) self.x, self.y = x, -y end
        function t:SetSize(w, h) self.w, self.h = w, h end
        function t:Show() self.on = true end
        function t:Hide() self.on = false end
        function t:ClearAllPoints() end
        function t:SetTexture() end
        function t:SetTexCoord() end
        function t:SetVertexColor() end
        function t:SetDrawLayer() end
        boxes[#boxes + 1] = t
        return t
    end
    local set = { n = 0 }
    for _, shape in ipairs(Looks.FIELDS.cardshape.choices) do
        for _, corners in ipairs(Looks.FIELDS.cardcorners.choices) do
            for edgeW = 0, 3 do
                for _, h in ipairs({ 10, 60 }) do
                    ns.Shapes.Paint(set, parent, 0, 0, 100, h, { shape = shape, corners = corners, size = 16,
                        edgeW = edgeW, fill = { 1, 1, 1, 0.5 }, edge = { 1, 0, 0, 0.5 } })
                    local area, apart = 0, true
                    for i = 1, set.n do
                        local a = set[i]
                        area = area + a.w * a.h
                        for j = i + 1, set.n do
                            local b = set[j]
                            local ox = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
                            local oy = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
                            -- (the fill and the outline of one shaped corner share a place, not a texel)
                            local twin = a.x == b.x and a.y == b.y and a.w == b.w and a.h == b.h
                            if ox > 0.01 and oy > 0.01 and not twin then apart = false end
                        end
                    end
                    local name = shape .. " " .. corners .. " edge " .. edgeW .. " h " .. h
                    check(apart, "Pieces do not overlap: " .. name)
                    check(area >= 100 * h - (2 * edgeW) ^ 2 - 0.01, "The box is covered: " .. name)
                end
            end
        end
    end
    ns.Shapes.Hide(set)
    check(set.n == 0 and not boxes[1].on, "Hiding a shape hides its pieces")
    ns.Shapes.PaintBar(set, parent, 0, 0, 1, 8, "slant", { 1, 1, 1 }, 1)
    check(set.n >= 2, "A barely started slanted bar still shows its ends")

    -- A code from 1.0.0.174 is still read.
    local function sum(s)
        local h = 7
        for i = 1, #s do h = (h * 31 + s:byte(i)) % 16777216 end
        return ("%06x"):format(h)
    end
    local text = "Old!accent=ff0000ff;questgap=9;card=framed;@width=320"
    local oldName, oldValues, oldLayout = Looks.Decode("QTP1!" .. text .. "!" .. sum(text))
    checkEq(oldName, "Old", "An old code's name")
    check(oldValues.questgap == 9 and oldValues.card == "framed" and oldLayout.width == 320, "and what it says")
    checkEq(why(string.rep("x", 20000)), "format", "Far too long")

    -- What a code says is checked: it cannot reach outside the fields and their limits.
    local clean = Looks.Clean({ pad = 999, questgap = -5, frame = "evil", font = "Interface\\x.ttf",
        accent = { 5, -1, 0.5 }, bg = "red", nonsense = 1 })
    checkEq(clean.pad, 16, "A number is kept in its range (top)")
    checkEq(clean.questgap, 0, "A number is kept in its range (bottom)")
    checkEq(clean.frame, "none", "An unknown choice takes the default")
    checkEq(clean.font, "theme", "A file path is not a font choice")
    checkColor(clean.accent, 1, 0, 0.5, 1, "A colour is clamped")
    checkEq(clean.nonsense, nil, "Unknown fields are dropped")
    checkEq(Looks.CleanName("|cffff0000Red|r\n"), "cffff0000Redr", "A name carries no escape codes")
    checkEq(Looks.CleanName(""), L.LOOK_DEFAULT_NAME, "An empty name gets one")
    checkEq(#Looks.CleanName("a" .. string.rep("\128", 900)), 4, "A character is at most four bytes")
    checkEq(Looks.Clean({ font = "lsm:Path/Like\\Name" }).font, "lsm:Path/Like\\Name", "A shared font may have slashes")
    local ticked = Looks.Build(Looks.Clean({ check = "star", checkcol = { 1, 0, 0, 1 }, donetext = "own",
        donecol = { 0, 0, 1, 1 }, hidedone = false }), T.PresetKit)
    check(ticked.doneMark.tex:find("Star") ~= nil, "A finished objective takes its own mark")
    checkEq(ticked.doneText[3], 1, "and its own text colour")
    local again = Looks.Snapshot(ticked)
    checkEq(again.check, "star", "The mark comes back from the look")
    checkEq(again.donetext, "own", "and so does the text colour")
    checkEq(Looks.Build(Looks.Clean({ hidedone = true }), T.PresetKit).hideDone, true, "Finished objectives can be hidden")
    checkEq(Looks.Build(Looks.Clean({ pad = 0, frame = "none" }), T.PresetKit).layout.pad, 0, "The margin can be 0")
    checkEq(Looks.Build(Looks.Clean({ pad = 0, winshape = "round", winsize = "12", winedgew = 2 }),
        T.PresetKit).layout.pad, 2, "A shaped window keeps only its edge line clear")
    local framed = Looks.Build({ frame = "tooltip", pad = 2 }, T.PresetKit)
    checkEq(framed.layout.pad, 3, "The tooltip frame's own line stays clear")

    -- Importing adds the look; it is a theme like any other.
    local id = Looks.Import(code)
    check(Looks.IsId(id), "An imported look gets an id")
    check(T.IsThemeAvailable(id), "An own look is available")
    checkEq(T.ThemeLabel(id), "Zażółć !;= look", "An own look goes by its name")
    checkEq(#T.List(), #T.LIST + 1, "The list of themes includes it")
    q.theme = id
    q.themeAccentMode, q.themeAccentColor = "custom", { 0, 1, 0 }
    checkColor(T.Resolve().accent, 1, 0, 0, 1, "An own look keeps its colours over the quick adjustments")
    q.themeAccentMode, q.themeAccentColor = "theme", nil
    check(Looks.Set(id, "mark", "icon"), "A field can be changed")
    check(T.Resolve().poi, "and the theme follows")
    check(not Looks.Set(id, "mark", "nope"), "A bad value is refused")
    checkEq(Looks.Value(id, "mark"), "icon", "and the old one stays")
    local ok2, msg = Looks.Import("junk")
    check(ok2 == nil and msg == L.LOOK_ERR_FORMAT, "Importing junk says why")

    -- The tracker draws it, and a deleted look falls back to Auto.
    T.ApplyTo(ns.TrackerShare.C)
    checkEq(ns.TrackerShare.C.themeId, id, "The tracker wears the own look")
    checkEq(ns.TrackerShare.C.poi, true, "with its quest marks")
    Looks.Remove(id)
    check(not T.IsThemeAvailable(id), "A deleted look is gone")
    checkEq(T.EffectiveId(), (T.DetectUI()), "and the character falls back to Auto")

    for i = 1, Looks.MAX do Looks.Add("n" .. i, {}) end
    checkEq(Looks.Add("one more", {}), nil, "No more than MAX looks")
    for _, look in ipairs(Looks.List()) do Looks.Remove(look.id) end

    -- Textures travel by id, never as a path; what this player lacks is left out.
    local tex = Looks.Clean({ bartex = "Interface\\evil", bgtex = "rock", edge = "lsm:Nope" })
    checkEq(tex.bartex, "none", "A file path is not a texture choice")
    checkEq(tex.bgtex, "rock", "A built-in texture is kept")
    local drawn = Looks.Build(tex, T.PresetKit)
    check(drawn.backdrop.bgFile:find("Rock") ~= nil, "The window wears it")
    checkEq(drawn.backdrop.edgeFile, nil, "A texture this player lacks draws nothing")

    -- The sharer's layout goes with the code and is taken only when asked for.
    local layoutCode = Looks.Encode("L", {}, { order = { "tracked", "log", "bogus" }, hidden = { shop = true },
        width = 320, height = 500 })
    local _, _, got = Looks.Decode(layoutCode)
    checkEq(got.order[1] .. "," .. got.order[2] .. "," .. tostring(got.order[3]), "tracked,log,nil",
        "Only known sections travel")
    check(got.hidden.shop and got.width == 320 and got.height == 500, "Hidden sections and size travel")
    q.width, q.sectionOrder = 280, nil
    local panelTable = q.sectionHidden
    Looks.Remove(Looks.Import(layoutCode))
    checkEq(q.width, 280, "Not asked: the player's size stays")
    Looks.Remove(Looks.Import(layoutCode, true))
    checkEq(q.width, 320, "Asked: the sharer's size")
    checkEq(q.sectionOrder[1], "tracked", "and section order")
    check(q.sectionHidden == panelTable and panelTable.shop, "The hidden sections table is changed in place")
    q.width, q.sectionOrder, q.sectionHidden = nil, nil, {}

    -- Content switches and effects reach the tracker.
    local fx = Looks.Add("fx", { level = false, abandon = false, pulse = true, flash = true, smooth = true,
        combatalpha = 40, headcount = false })
    q.theme = fx
    local C = ns.TrackerShare.C
    T.ApplyTo(C)
    check(C.noLevel and C.noAbandon and C.noHeadCount, "Level, abandon button and count can be left out")
    check(C.fxPulse and C.fxFlash and C.fxSmooth, "Effects are on")
    checkEq(C.combatAlpha, 0.4, "Combat opacity")
    Looks.Set(fx, "headh", 34)
    T.ApplyTo(C)
    C.applySize()
    checkEq(C.HEADER_H, 34, "The title bar height reaches the tracker")
    ns.QT_Refresh()
    flushTimers()
    q.theme = "auto"
    T.ApplyTo(C)
    check(not (C.noLevel or C.fxPulse or C.combatAlpha or C.bandTex), "A built-in look has none of it")
    Looks.Remove(fx)

    -- The editor: make a copy, open a group, change a field.
    createdFrames = createdFrames or {}
    q.theme = "minimal"
    ns.OpenLookWindow()
    local function byText(text)
        for i = #createdFrames, 1, -1 do
            local f = createdFrames[i]
            if f._kind == "Button" and f.GetText and f:GetText() == text then return f end
        end
    end
    local make = byText(L.LOOK_NEW)
    check(make ~= nil, "The editor offers a new look")
    make:FireScript("OnClick", "LeftButton")
    check(Looks.IsId(q.theme), "New from this look: made and put on")
    checkEq(#Looks.List(), 1, "one own look now")
    -- (the mock page is never "visible", so the window's own refresh is called here)
    local page
    for _, f in ipairs(createdFrames) do
        if f.refreshTheme then page = f end
    end
    page.refreshTheme()
    local head
    for _, f in ipairs(createdFrames) do
        if f.lookGroup == "bar" then head = f end
    end
    check(head ~= nil, "An own look shows its field groups")
    -- every part's panel builds (in the game each is built on its first click)
    local chips = {}
    for _, f in ipairs(createdFrames) do
        -- (the newest of each: the game's panel and our window each build an editor)
        if f.lookGroup then chips[f.lookGroup] = f end
    end
    local parts = 0
    for _ in pairs(chips) do parts = parts + 1 end
    checkEq(parts, 11, "Eleven parts to edit")
    for _, chip in pairs(chips) do
        local ok, err = pcall(function()
            chip:FireScript("OnClick", "LeftButton")
            page.refreshTheme()
        end)
        check(ok, "Panel " .. chip.lookGroup .. ": " .. tostring(err))
    end
    if head then head:FireScript("OnClick", "LeftButton") end
    page.refreshTheme()
    local del = byText(L.LOOK_DELETE)
    del:FireScript("OnClick", "LeftButton")
    checkEq(#Looks.List(), 1, "The first click on Delete only asks")
    del:FireScript("OnClick", "LeftButton")
    checkEq(#Looks.List(), 0, "The second deletes")
    checkEq(q.theme, "auto", "and Auto is back")
end

print(("Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
