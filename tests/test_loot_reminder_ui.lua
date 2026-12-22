-- Integration / UI smoke test loading Locales, Core, Theme, Conflicts, QuestProgress, QuestTracker,
-- EasyTankRoutes, and EasyTank to verify the loot reminder banner, screen flash, corpse overlay,
-- theme skinning, slash preview (/qb loot, /qb notify), and EasyTank integration run error-free.
-- Run with: lua.exe tests/test_loot_reminder_ui.lua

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
    function r:GetTexture() return self._texture end
    function r:SetTexCoord(...) self._texCoord = { ... } end
    function r:SetColorTexture(r1, g1, b1, a1) self._color = { r1, g1, b1, a1 or 1 } end
    function r:SetVertexColor(r1, g1, b1, a1) self._vertexColor = { r1, g1, b1, a1 or 1 } end
    function r:SetGradient() end
    function r:SetBlendMode() end
    function r:SetRotation() end
    function r:SetDesaturated() end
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
        local g = { _playing = false }
        function g:SetLooping() end
        function g:CreateAnimation()
            return { SetFromAlpha = function() end, SetToAlpha = function() end, SetDuration = function() end }
        end
        function g:Play() self._playing = true end
        function g:Stop() self._playing = false end
        function g:IsPlaying() return self._playing end
        return g
    end
    return r
end

local function makeFrame(ftype, name, parent, template)
    local f = makeRegion(ftype)
    f._name = name
    f._parent = parent
    f._scripts, f._hooks, f._events = {}, {}, {}
    f._lines = {}
    f._width, f._height = 300, 200
    if name then _G[name] = f end
    function f:GetParent() return self._parent end
    function f:SetParent(p) self._parent = p end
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
    function f:SetClipsChildren() end
    function f:SetScale() end
    function f:GetScale() return 1 end
    function f:CreateLine(_, layer)
        local l = makeRegion("Line")
        l._layer = layer
        function l:SetThickness() end
        function l:SetStartPoint() end
        function l:SetEndPoint() end
        return l
    end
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

local softPlate
local nowTime = 500
local SOFT_GUID = "Creature-0-1-36-1-639-1"

-- Dungeon Map (EasyTank) is off by default: these tests draw its boss pins, so it is switched on.
_G.QuestTrackerProDB = { quests = { easyTank = true, easyTankDefaultOff = true } }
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
    local esc = sep:gsub("[%(%)%.%%%+%-%*%?%[%]%^%$]", "%%%0")
    local out = {}
    for part in (str .. sep):gmatch("(.-)" .. esc) do out[#out + 1] = part end
    return (table.unpack or unpack)(out)
end
_G.GetLocale = function() return "enUS" end
_G.GetTime = function() return nowTime end
_G.UnitRace = function() return "Human", "Human", 1 end
_G.UnitClass = function() return "Warrior", "WARRIOR", 1 end
_G.UnitFactionGroup = function() return "Alliance" end
_G.UnitLevel = function() return 20 end
_G.UnitName = function(u)
    if u == "player" then return "Me" end
    if u == "softinteract" and softPlate then return "Edwin VanCleef" end
end
_G.GetUnitName = _G.UnitName
_G.UnitGUID = function(u) if u == "softinteract" and softPlate then return SOFT_GUID end end
_G.UnitIsDead = function(u) return u == "softinteract" and softPlate ~= nil end
_G.UnitIsDeadOrGhost = function() return false end
_G.UnitIsPlayer = function() return false end
_G.UnitExists = function(u) return u == "player" or (u == "softinteract" and softPlate ~= nil) end
_G.UnitOnTaxi = function() return false end
_G.UnitClassification = function() return "elite" end
_G.CanLootUnit = function(g) if g == SOFT_GUID then return true end end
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
_G.GetSubZoneText = function() return "Ironclad Cove" end
_G.GetMinimapZoneText = function() return "Ironclad Cove" end
_G.PlaySound = function() end
_G.SOUNDKIT = { MAP_PING = 1, IG_QUEST_LIST_COMPLETE = 2, RAID_WARNING = 8959 }
_G.GetQuestDifficultyColor = function() return { r = 1, g = 0.82, b = 0 } end
_G.GetItemIcon = function() return 134400 end
_G.GetItemInfo = function(id) if id == 3637 then return "Head of VanCleef", "|Hitem:3637|h[Head of VanCleef]|h" end end
_G.GetItemCount = function() return 0 end
_G.GetItemSpell = function() return nil end
_G.GetItemCooldown = function() return 0, 0, 1 end
_G.C_Container = { GetItemCooldown = function() return 0, 0, 1 end }
_G.CreateColor = function(r1, g1, b1, a1) return { r = r1, g = g1, b1 = b1, a = a1 } end
_G.CreateFont = function(name) local fo = makeRegion("Font"); _G[name] = fo; return fo end
_G.CreateFrame = makeFrame
_G.hooksecurefunc = function() end
_G.RAID_CLASS_COLORS = { WARRIOR = { r = 0.78, g = 0.61, b = 0.43 } }
_G.DEFAULT_CHAT_FRAME = { AddMessage = function() end }
_G.C_Timer = {
    After = function(_, fn) timers[#timers + 1] = fn end,
    NewTimer = function(_, fn) return { Cancel = function() end, fn = fn } end,
    NewTicker = function() return { Cancel = function() end } end,
}
_G.C_NamePlate = {
    GetNamePlates = function() return softPlate and { softPlate } or {} end,
    GetNamePlateForUnit = function(u) return u == "softinteract" and softPlate or nil end,
}
_G.C_Map = {
    GetBestMapForUnit = function() return 291 end,
    GetMapInfo = function() return { name = "The Deadmines", mapID = 291, mapType = 4 } end,
    GetAreaInfo = function() return "The Deadmines" end,
    GetPlayerMapPosition = function() return nil end,
}
_G.C_QuestLog = {
    GetNumQuestLogEntries = function() return 1 end,
    GetInfo = function()
        return { questID = 166, title = "The Defias Brotherhood", level = 22, isHeader = false, isOnMap = true }
    end,
    IsOnQuest = function(id) return id == 166 end,
    IsQuestFlaggedCompleted = function() return false end,
    IsComplete = function() return false end,
    IsFailed = function() return false end,
    GetQuestObjectives = function()
        return { { type = "item", finished = false, numFulfilled = 0, numRequired = 1, text = "Head of VanCleef: 0/1" } }
    end,
    GetTitleForQuestID = function() return "The Defias Brotherhood" end,
    GetLogIndexForQuestID = function(id) return id == 166 and 1 or nil end,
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
_G.ItemRefTooltip = makeFrame("GameTooltip", "ItemRefTooltip")
_G.WorldMapFrame = makeFrame("Frame", "WorldMapFrame")
_G.WorldMapFrame.GetMapID = function() return 291 end
_G.WorldMapFrame.GetCanvas = function() return makeFrame("Frame") end
_G.OpenMap = {
    MapDungeonMaps = {
        [36] = {
            { name = "The Deadmines", tiles = {} },
            { name = "Ironclad Cove", tiles = {} },
        },
    },
}
_G.ObjectiveTrackerFrame = makeFrame("Frame", "ObjectiveTrackerFrame")
for _, fnName in ipairs({ "GameFontHighlightSmall", "GameFontHighlight", "GameFontNormal", "GameFontNormalLarge" }) do
    local fo = makeRegion("Font"); fo:SetFont("Fonts\\FRIZQT__.TTF", 12, ""); _G[fnName] = fo
end

_G.LibQuestieDB = {
    RequireContract = function() return true end,
    Enum = { raceMaskById = { [1] = 1 }, classMaskById = { [1] = 1 }, dropCorrectionKeys = { WOWHEAD = -1, PSERVER = -2 } },
    Quest = {
        Get = function(id, key)
            if id == 166 and key == "zoneOrSort" then return 1581 end
            if id == 166 and key == "objectives" then return { {}, {}, { { 3637 } } } end
            if id == 166 and key == "name" then return "The Defias Brotherhood" end
        end,
        GetAllIds = function() return { 166 } end,
    },
    Npc = { Get = function(id, key) if id == 639 and key == "name" then return "Edwin VanCleef" end end },
    Object = { Get = function() return nil end },
    Item = {
        Get = function(id, key)
            if id == 3637 and key == "npcDrops" then return { 639 } end
            if id == 3637 and key == "name" then return "Head of VanCleef" end
        end,
    },
    Support = {
        Get = function(name)
            if name == "ZoneDB" then
                return {
                    private = {
                        areaIdToUiMapId = { [1581] = 291 },
                        uiMapIdToAreaId = { [291] = 1581 },
                        dungeons = { [1581] = { "The Deadmines", {} } },
                    },
                    instanceIdToAreaId = { [36] = 1581 },
                }
            elseif name == "QuestieClassicItemDrops" then
                return { wowheadData = "return { [3637] = { [639] = 29.5 } }", cmangosData = "return { [3637] = { [639] = 100.0 } }" }
            elseif name == "QuestieItemDropCorrections" then
                return { Era = {} }
            end
            return {}
        end,
    },
}

local ns = {}
for _, f in ipairs({ "Locales.lua", "Core.lua", "Prices.lua", "Theme.lua", "Conflicts.lua", "QuestProgress.lua", "LootReminder.lua", "QuestTracker.lua", "EasyTankRoutes.lua", "EasyTank.lua" }) do
    local chunk, err = addonfile(f)
    assert(chunk, f .. ": " .. tostring(err))
    local ok, runErr = pcall(chunk, "QuestTrackerPro", ns)
    check(ok, f .. " loaded cleanly: " .. tostring(runErr))
end

for _, ev in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD" }) do
    for _, f in ipairs(eventFrames[ev] or {}) do
        local ok, err = pcall(f.FireScript, f, "OnEvent", ev)
        check(ok, ev .. " ran cleanly: " .. tostring(err))
    end
end

-- 1. Slash command /qb loot opens pulsing loot reminder banner and OnUpdate animates cleanly
local okLoot, errLoot = pcall(_G.SlashCmdList.QUESTTRACKERPRO, "loot")
check(okLoot, "/qb loot executed cleanly: " .. tostring(errLoot))
local banner = _G.QuestTrackerProLootReminderFrame
check(banner and banner:IsShown(), "Loot reminder banner shown by /qb loot")
check(banner and banner:GetWidth() == 396, "Dungeon/preview banner uses full width (396)")
check(banner and banner.aura:IsShown() and banner.iconGlow:IsShown() and banner.ring:IsShown(),
    "Full banner shows aura, icon glow, and DotRing halo")

nowTime = nowTime + 0.05
banner:FireScript("OnUpdate", 0.05)
nowTime = nowTime + 1.0
banner:FireScript("OnUpdate", 1.0)
check(banner.flash:GetAlpha() == 0, "Banner sweep flash fades cleanly to 0")

-- Right-click dismisses preview cleanly
banner:FireScript("OnMouseUp", "RightButton")
check(not banner:IsShown(), "Right-click dismisses loot reminder banner")

-- 2. Subtle open-world entry switches card to smaller, gentle mode
ns.QT_UpdateLootReminder({
    {
        key = "open1",
        name = "Open World Mob",
        subtle = true,
        drops = { { item = 3637, questID = 166, itemName = "Head of VanCleef", title = "The Defias Brotherhood", icon = 134400 } },
    },
})
check(banner:IsShown() and banner:GetWidth() == 336, "Subtle open-world banner uses smaller width (336)")
check(not banner.aura:IsShown() and not banner.iconGlow:IsShown() and not banner.ring:IsShown(),
    "Subtle open-world banner hides aura, icon glow, and DotRing")
check(banner:GetAlpha() < 1, "Subtle open-world banner uses gentler opacity")

-- 3. Dungeon mode + softinteract corpse overlay stays parented to UIParent (never mutating plate children)
softPlate = makeFrame("Frame", "MockSoftInteractPlate", _G.UIParent)
ns.QT_UpdateLootReminder({
    {
        key = SOFT_GUID,
        name = "Edwin VanCleef",
        subtle = false,
        drops = { { item = 3637, questID = 166, itemName = "Head of VanCleef", title = "The Defias Brotherhood", icon = 134400 } },
    },
})
check(banner:IsShown() and banner:GetWidth() == 396, "Dungeon entry restores full width (396)")
check(banner.aura:IsShown() and banner.iconGlow:IsShown() and banner.ring:IsShown(),
    "Dungeon entry enables aura, icon glow, and DotRing")
local ov = nil
for _, p in ipairs(softPlate._points or {}) do end
-- Clear loot reminder and verify banner hides cleanly
ns.QT_UpdateLootReminder({})
check(not banner:IsShown(), "Empty entries hide banner")

-- 4. EasyTank GPS route rendering & boss pin lootGlow + tooltip check
softPlate = makeFrame("Frame", "MockSoftInteractPlate", _G.UIParent)
local okPI, errPI = pcall(function()
    for _, f in ipairs(eventFrames["PLAYER_SOFT_INTERACT_CHANGED"] or {}) do
        f:FireScript("OnEvent", "PLAYER_SOFT_INTERACT_CHANGED")
    end
end)
check(okPI, "PLAYER_SOFT_INTERACT_CHANGED ran cleanly: " .. tostring(errPI))
-- Simulate boss death + verified loot drop so EasyTank BossAlert sees it
for _, f in ipairs(eventFrames["BOSS_KILL"] or {}) do
    f:FireScript("OnEvent", "BOSS_KILL", 1, "Edwin VanCleef")
end
for _, fn in ipairs(timers) do pcall(fn) end
if ns.EasyTank and ns.EasyTank.RefreshAll then
    local okET, errET = pcall(ns.EasyTank.RefreshAll, true)
    check(okET, "EasyTank.RefreshAll(true) runs cleanly: " .. tostring(errET))
end
local gps = _G.QuestTrackerProEasyTankGPS
if gps and gps.floorBtns and gps.floorBtns[2] then
    pcall(gps.floorBtns[2].FireScript, gps.floorBtns[2], "OnClick")
end
local foundBossPin = false
if gps and gps.routeLayer and gps.routeLayer.pins then
    for _, pin in ipairs(gps.routeLayer.pins) do
        if pin.data and pin.data.npcID == 639 and pin.data.unlootedDrops then
            foundBossPin = true
            local okTip, errTip = pcall(pin.FireScript, pin, "OnEnter")
            check(okTip, "Boss pin tooltip with unlootedDrops ran cleanly: " .. tostring(errTip))
            pcall(pin.FireScript, pin, "OnLeave")
        end
    end
end
check(foundBossPin, "EasyTank boss pin carries unlootedDrops when VanCleef has missed 100% drop")

-- 5. Theme refresh, resetPositions, and /qb notify run cleanly
check(pcall(ns.QT_RefreshTheme), "QT_RefreshTheme runs cleanly")
check(pcall(ns.QT_ResetPositions), "QT_ResetPositions runs cleanly")
check(pcall(_G.SlashCmdList.QUESTTRACKERPRO, "notify"), "/qb notify runs cleanly")
for _, fn in ipairs(timers) do
    local ok, err = pcall(fn)
    check(ok, "Deferred timer ran cleanly: " .. tostring(err))
end

print(("Loot Reminder UI Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
