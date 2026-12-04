-- Unit and integration tests for QuestTrackerPro theme detection, presets,
-- user overrides, live UI sync (EllesmereUI, ElvUI, Tukui, NDui, GW2, Blizzard),
-- options UI, and QuestTracker.lua frame skinning.
--
-- Run with: lua.exe tests/test_themes.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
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
        local chunk, err = loadfile(ROOT .. "/" .. name)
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
    checkEq(id, "blizzard", "DetectUI defaults to blizzard when no UI addon is loaded")
    checkEq(label, "Blizzard", "DetectUI label for blizzard")
    checkEq(ns.Theme.EffectiveId(), "blizzard", "EffectiveId resolves auto -> blizzard")

    -- GW2 UI
    _G.GW = {}
    id, label = ns.Theme.DetectUI()
    checkEq(id, "gw2", "DetectUI detects GW2 UI")
    checkEq(label, "GW2 UI", "DetectUI label for GW2 UI")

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
    checkColor(t.accent, 0.05, 0.82, 0.62, 1.0, "EllesmereUI live accent from ELLESMERE_GREEN")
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
    checkColor(t.accent, 0.9, 0.2, 0.5, 1.0, "EllesmereUI facade S.GetAccentColor overrides accent")
    checkColor(t.bg, 0.07, 0.07, 0.09, 0.92, "EllesmereUI modern style reads blizzWindowModernDefault")

    -- Live accent change via OnLooksChanged
    mockS.GetAccentColor = function() return 0.2, 0.9, 0.7 end
    local before = changeCount
    looksCb()
    check(changeCount > before, "S.OnLooksChanged triggers live theme change")
    t = ns.Theme.Resolve()
    checkColor(t.accent, 0.2, 0.9, 0.7, 1.0, "Live accent updated after OnLooksChanged")

    -- Dialog skinning when theme is auto (ellesmere), and skipped when overridden to blizzard
    local dlg1 = makeFrame("Frame", "TestDlg1", _G.UIParent, "BasicFrameTemplateWithInset")
    ns.Theme.RegisterDialog(dlg1, { close = dlg1.CloseButton, inset = dlg1.Inset })
    local shellCount = 0
    for _, c in ipairs(skinnedCalls) do if c[1] == "Shell" and c[2] == dlg1 then shellCount = shellCount + 1 end end
    checkEq(shellCount, 1, "Dialog skinned with EllesmereUI Shell when theme=auto")

    ns.InitDB().quests.theme = "blizzard"
    local dlg2 = makeFrame("Frame", "TestDlg2", _G.UIParent, "BasicFrameTemplateWithInset")
    ns.Theme.RegisterDialog(dlg2, { close = dlg2.CloseButton, inset = dlg2.Inset })
    local shell2 = 0
    for _, c in ipairs(skinnedCalls) do if c[1] == "Shell" and c[2] == dlg2 then shell2 = shell2 + 1 end end
    checkEq(shell2, 0, "Dialog NOT skinned by EllesmereUI when user overrode theme to blizzard")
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

    -- Override to slate even on plain Blizzard UI
    q.theme = "slate"
    local t = ns.Theme.Resolve()
    checkEq(t.id, "slate", "Theme override to slate works")
    checkColor(t.bg, 0.035, 0.04, 0.055, 0.84, "Slate background color")
    checkColor(t.accent, 1.0, 0.78, 0.28, 1.0, "Slate accent color")

    -- Override to minimal (borderless)
    q.theme = "minimal"
    t = ns.Theme.Resolve()
    checkEq(t.backdrop.edgeFile, nil, "Minimal theme has no edgeFile")
    checkEq(t.backdrop.edgeSize, 0, "Minimal theme has edgeSize 0")
    checkColor(t.bg, 0.02, 0.02, 0.03, 0.26, "Minimal theme translucent bg")

    -- Override to blizzard (standard WoW tooltip border)
    q.theme = "blizzard"
    t = ns.Theme.Resolve()
    checkEq(t.backdrop.edgeFile, "Interface\\Tooltips\\UI-Tooltip-Border", "Blizzard theme uses UI-Tooltip-Border")
    checkEq(t.backdrop.pad, 7, "Blizzard theme uses pad=7 inside border")
    checkColor(t.title, 1.0, 0.82, 0.0, nil, "Blizzard theme uses gold header title")
    checkColor(t.questTitle, 1.0, 0.82, 0.0, nil, "Blizzard theme uses gold quest titles")

    -- Override accent to class color (MAGE = 0.25, 0.78, 0.92)
    q.themeAccentMode = "class"
    t = ns.Theme.Resolve()
    checkColor(t.accent, 0.25, 0.78, 0.92, 1.0, "Class color accent override uses player class color")
    checkColor(t.rule, 0.25, 0.78, 0.92, 0.30, "Divider rule tracks class color accent")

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

-- 5. Full integration test: load QuestTracker.lua + Core.lua + Theme.lua, fire login, switch themes live!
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
    local ns = loadAddon({ "Locales.lua", "Core.lua", "Theme.lua", "Conflicts.lua", "QuestProgress.lua", "QuestLinks.lua", "QuestTracker.lua" })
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
    checkEq(tfs, 13, "Tracker default quest title font size is 13")
    checkEq(fs, 11, "Quest objective font size is 2pt smaller than quest title")

    -- Verify tracker frame and alert/toast frames got EllesmereUI theme
    local qtf = _G["QuestTrackerProFrame"]
    local af = _G["QuestTrackerProAlertFrame"]
    local tf = _G["QuestTrackerProToastFrame"]
    check(qtf ~= nil and af ~= nil and tf ~= nil, "Tracker, Alert, and Toast frames created")
    checkColor(qtf._backdropColor, 0.035, 0.035, 0.035, 0.86, "Tracker frame backdrop matches EllesmereUI")
    checkEq(qtf:GetBackdrop().edgeFile, "Interface\\Buttons\\WHITE8X8", "Tracker uses 1px WHITE8X8 border in EllesmereUI")

    -- Open options window and verify BuildOptions controls were created and populated
    ns.OpenWindow()
    local opt = _G["QuestTrackerProOptionsFrame"]
    check(opt ~= nil and opt:IsShown(), "Options window opens cleanly with theme controls")

    -- Switch live to Blizzard theme + Custom opacity 40% + Class Accent!
    local q = ns.InitDB().quests
    q.theme = "blizzard"
    q.themeBgAlpha = 0.4
    q.themeAccentMode = "class"
    ns.Theme.NotifyChange()

    checkEq(qtf:GetBackdrop().edgeFile, "Interface\\Tooltips\\UI-Tooltip-Border", "Live theme switch updates tracker to Blizzard border")
    checkColor(qtf._backdropColor, 0.05, 0.05, 0.07, 0.4, "Live bg alpha override applied to tracker")
    fp, _, ff = textFont:GetFont()
    checkEq(fp, "Fonts\\FRIZQT__.TTF", "Live theme switch updates font to Blizzard FRIZQT")
    checkEq(ff, "", "Live theme switch clears outline for Blizzard font")

    -- Switch live to Minimal (borderless)
    q.theme = "minimal"
    q.themeBgAlpha = nil
    ns.Theme.NotifyChange()
    checkEq(qtf:GetBackdrop().edgeFile, nil, "Live switch to minimal removes tracker border")
    checkColor(qtf._backdropColor, 0.02, 0.02, 0.03, 0.26, "Live switch to minimal updates bg alpha")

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

    q.theme = "slate"
    ns.Theme.NotifyChange()
    checkEq(df:GetBackdrop().edgeFile, "Interface\\Buttons\\WHITE8X8", "Live theme change updates open DetailsFrame border")
    check(not df.edgeFrame:IsShown(), "DetailsFrame hides hairline edgeFrame when theme has border")
    checkColor(df.go._backdropBorderColor, 0.25, 0.78, 0.92, 0.60, "DetailsFrame primary CTA respects class accent override")
    q.themeAccentMode = "theme"
    ns.Theme.NotifyChange()
    checkColor(df.go._backdropBorderColor, 1.0, 0.78, 0.28, 0.60, "DetailsFrame primary CTA updates accent color on live theme switch")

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
    q.theme = "blizzard"
    ns.Theme.NotifyChange()
    checkEq(af:GetBackdrop().edgeFile, "Interface\\Tooltips\\UI-Tooltip-Border", "Live theme updates AlertFrame border")
    checkEq(toastRow:GetBackdrop().edgeFile, "Interface\\Tooltips\\UI-Tooltip-Border", "Live theme updates Toast row border")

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

    -- Unavailable UI cards (ElvUI, Tukui, NDui, GW2 UI) must be grayed out and non-clickable
    check(themeCards.auto:IsEnabled(), "Auto card is enabled")
    check(themeCards.blizzard:IsEnabled(), "Blizzard card is enabled")
    check(themeCards.minimal:IsEnabled(), "Minimal card is enabled")
    check(themeCards.slate:IsEnabled(), "Slate card is enabled")
    check(themeCards.ellesmere:IsEnabled(), "EllesmereUI card is enabled when EllesmereUI is loaded")
    check(not themeCards.elvui:IsEnabled(), "ElvUI card is disabled when ElvUI is not loaded")
    check(not themeCards.tukui:IsEnabled(), "Tukui card is disabled when Tukui is not loaded")
    check(not themeCards.ndui:IsEnabled(), "NDui card is disabled when NDui is not loaded")
    check(not themeCards.gw2:IsEnabled(), "GW2 UI card is disabled when GW2 UI is not loaded")
    checkColor(themeCards.elvui.label._textColor, 0.42, 0.42, 0.42, 1.0, "Unavailable ElvUI card label is grayed out")

    -- Hovering or clicking a disabled card does nothing to preview or settings
    if themeCards.elvui and pvBox then
        local beforeTheme = q.theme
        local beforePvEdge = pvBox:GetBackdrop().edgeFile
        themeCards.elvui:FireScript("OnEnter")
        checkEq(pvBox:GetBackdrop().edgeFile, beforePvEdge, "Hovering unavailable card does not change previewBox")
        themeCards.elvui:FireScript("OnLeave")
        themeCards.elvui:FireScript("OnClick", "LeftButton")
        checkEq(q.theme, beforeTheme, "Clicking unavailable card does not change saved theme")
    end

    -- Hovering Slate card previews Slate in previewBox WITHOUT mutating saved setting or tracker
    if themeCards.slate and pvBox then
        local beforeTheme = q.theme
        local beforeTrackerEdge = qtf:GetBackdrop().edgeFile
        themeCards.slate:FireScript("OnEnter")
        checkEq(q.theme, beforeTheme, "Hovering theme card does not mutate saved theme")
        checkEq(qtf:GetBackdrop().edgeFile, beforeTrackerEdge, "Hovering theme card does not mutate real tracker")
        checkColor(pvBox._backdropColor, 0.035, 0.04, 0.055, 0.84, "Hovering Slate card updates previewBox backdrop live")
        checkEq(pvBox:GetBackdrop().edgeFile, "Interface\\Buttons\\WHITE8X8", "Hovering Slate card updates previewBox border live")

        -- Leaving Slate card restores previewBox back to active Blizzard theme
        themeCards.slate:FireScript("OnLeave")
        checkEq(pvBox:GetBackdrop().edgeFile, "Interface\\Tooltips\\UI-Tooltip-Border", "Leaving card restores previewBox to active Blizzard theme")

        -- Clicking Slate card applies it to both settings, previewBox, and real tracker
        themeCards.slate:FireScript("OnClick", "LeftButton")
        checkEq(q.theme, "slate", "Clicking Slate card updates settings().theme")
        checkColor(qtf._backdropColor, 0.035, 0.04, 0.055, 0.84, "Clicking Slate card updates real tracker live")
        checkColor(pvBox._backdropColor, 0.035, 0.04, 0.055, 0.84, "Clicking Slate card updates previewBox live")
    end

    if resetBtn then
        resetBtn:FireScript("OnClick", "LeftButton")
        checkEq(q.theme, "auto", "Clicking Reset appearance restores theme=auto")
        checkEq(pvBox:GetBackdrop().edgeFile, "Interface\\Buttons\\WHITE8X8", "Reset updates previewBox back to EllesmereUI")
    end

    -- Test Cleanup frame opens cleanly
    _G.SlashCmdList.MONRAQUESTTRACKER("clean")
    local cf = _G["QuestTrackerProCleanupFrame"]
    check(cf ~= nil and cf:IsShown(), "/mqt clean opens CleanupFrame without error")

    -- Test /mqt test notifications
    _G.SlashCmdList.MONRAQUESTTRACKER("test")
    flushTimers()
    check(af:IsShown() and tf:IsShown(), "/mqt test displays alert and toast notifications")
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
        "Locales.lua", "Core.lua", "Theme.lua", "Conflicts.lua",
        "QuestProgress.lua", "QuestLinks.lua", "QuestTracker.lua",
        "Integrations.lua", "Setup.lua", "Panel.lua",
    })
    fireEvent("ADDON_LOADED", "QuestTrackerPro")
    fireEvent("PLAYER_LOGIN")
    flushTimers()

    -- Panel.lua registered and filters theme dropdown to available themes + shows Auto (EllesmereUI)
    check(ns.settingsCategory ~= nil, "Panel.RegisterPanel succeeded")
    check(panelDropdownOpts ~= nil, "Panel registered theme dropdown")
    if panelDropdownOpts then
        local opts = panelDropdownOpts()
        local byVal = {}
        for _, o in ipairs(opts) do byVal[o.value] = o.label end
        checkEq(byVal.auto, "Auto (EllesmereUI)", "Panel dropdown auto option shows detected UI name")
        check(byVal.blizzard ~= nil and byVal.minimal ~= nil and byVal.slate ~= nil and byVal.ellesmere ~= nil,
            "Panel dropdown includes available themes")
        check(byVal.elvui == nil and byVal.tukui == nil and byVal.ndui == nil and byVal.gw2 == nil,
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
    setup:Go(7)
    local lookPage = setup.pages[7]
    check(lookPage:IsShown(), "Setup step 7 (Look) is shown")
    -- The Look step shows three showcase cards: Auto (default), Minimal and High Contrast.
    local cards = {}
    for _, f in ipairs(createdFrames) do
        if f._kind == "Button" and f.setupTheme then cards[f.setupTheme] = f end
    end
    check(cards.auto ~= nil and cards.minimal ~= nil and cards.contrast ~= nil,
        "Setup look page shows Auto, Minimal and High Contrast cards")
    check(cards.slate == nil and cards.elvui == nil, "Setup look page leaves other themes to the settings")
    if cards.contrast then
        cards.contrast:FireScript("OnClick", "LeftButton")
        checkEq(ns.InitDB().quests.theme, "contrast", "Clicking High Contrast card in Setup applies the theme")
        check(cards.contrast.check:IsShown() and not cards.auto.check:IsShown(),
            "Setup marks only the chosen theme card")
    end

    -- Setup.lua: all 9 visual pages navigate and paint cleanly
    checkEq(#setup.pages, 9, "Setup guide builds all 9 pages")
    for i = 1, 8 do
        setup:Go(i)
        check(setup.pages[i]:IsShown(), ("Setup step %d shows cleanly"):format(i))
    end
    setup:Go(7)

    -- QuestTrackerProAPI GetTheme & OnThemeChanged
    local apiNotified = 0
    _G.QuestTrackerProAPI.OnThemeChanged(function() apiNotified = apiNotified + 1 end)
    local apiTheme = _G.QuestTrackerProAPI.GetTheme()
    checkEq(apiTheme.id, "contrast", "QuestTrackerProAPI.GetTheme returns current theme id")
    panelThemeSetting:SetValue("blizzard")
    check(apiNotified >= 1, "Panel theme change notifies QuestTrackerProAPI.OnThemeChanged")
    checkEq(_G.QuestTrackerProAPI.GetTheme().id, "blizzard", "QuestTrackerProAPI.GetTheme reflects Blizzard switch")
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

    loadAddon({ "Locales.lua", "Core.lua", "Theme.lua", "Conflicts.lua", "QuestProgress.lua" })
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

print(("Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
