-- Unit tests for bank scanning (excluding Account/Warband bank tabs and deprecated containers),
-- bank reminder formatting, and quest turn-in bank reminders.
-- Run with: lua.exe tests/test_bank_reminders.lua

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

local eventFrames, timers, allFrames = {}, {}, {}

local function makeFrame(ftype, name, parent, template)
    local f = makeRegion(ftype)
    allFrames[#allFrames + 1] = f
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
    said = {},
    bags = {},
    bankContainers = {},
    characterTabs = { 6, 7, 8, 9 },
    useModernBank = true,
    questLog = {},
    questObjectives = {},
    progressQuestID = 0,
    progressTitle = "",
    progressCompletable = false,
    progressRequired = {},
}

local function findAlertFrame()
    for _, f in ipairs(allFrames) do
        if f.stripe and f.text and f.sub then return f end
    end
end

local function setupAddon(preDB)
    eventFrames, timers, allFrames = {}, {}, {}
    state.said = {}
    state.bags = {}
    state.bankContainers = {}
    state.characterTabs = { 6, 7, 8, 9 }
    state.useModernBank = true
    state.questLog = {}
    state.questObjectives = {}
    state.progressQuestID = 0
    state.progressTitle = ""
    state.progressCompletable = false
    state.progressRequired = {}

    _G.QuestTrackerProDB = preDB
    _G.QuestTrackerProAPI = nil
    _G.WhoWonThatAPI = nil
    _G.MonraBagSystemAPI = nil
    _G.ForeverDungeonJournal_NS = nil
    _G.Plater = nil
    _G.EllesmereUI, _G.ElvUI, _G.Tukui, _G.NDui, _G.GW = nil, nil, nil, nil, nil
    _G.STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF"
    _G.UNIT_NAME_FONT = "Fonts\\FRIZQT__.TTF"
    _G.UISpecialFrames = {}
    _G.StaticPopupDialogs = {}
    _G.SlashCmdList = {}
    _G.BackdropTemplateMixin = {}
    _G.BANK_CONTAINER = -1
    _G.NUM_BAG_SLOTS = 4
    _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = 5
    _G.NUM_BANKBAGSLOTS = 0
    _G.Enum = {
        UIMapType = { Continent = 2, Zone = 3, Dungeon = 4 },
        BankType = { Character = 0, Account = 2 },
        BagIndex = {
            Backpack = 0,
            Bag_1 = 1,
            Bag_2 = 2,
            Bag_3 = 3,
            Bag_4 = 4,
            ReagentBag = 5,
            CharacterBankTab_1 = 6,
            CharacterBankTab_2 = 7,
            CharacterBankTab_3 = 8,
            CharacterBankTab_4 = 9,
            CharacterBankTab_5 = 10,
            CharacterBankTab_6 = 11,
            AccountBankTab_1 = 12,
            AccountBankTab_2 = 13,
            AccountBankTab_3 = 14,
            AccountBankTab_4 = 15,
            AccountBankTab_5 = 16,
            Bank = -1,
        },
        ItemClass = { Questitem = 12 },
    }
    _G.C_Bank = state.useModernBank and {
        FetchPurchasedBankTabIDs = function(bankType)
            if bankType == 0 then return state.characterTabs end
            return {}
        end,
    } or nil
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
    _G.UnitRace = function() return "Tauren", "Tauren", 6 end
    _G.UnitClass = function() return "Hunter", "HUNTER", 3 end
    _G.UnitFactionGroup = function() return "Horde" end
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
    _G.GetInstanceInfo = function() return "Kalimdor", "none", 0, "", 0, 0, false, 0 end
    _G.GetRealZoneText = function() return "Thunder Bluff" end
    _G.PlaySound = function() end
    _G.SOUNDKIT = { MAP_PING = 1, IG_QUEST_LIST_COMPLETE = 2, RAID_WARNING = 8959 }
    _G.GetQuestDifficultyColor = function() return { r = 1, g = 0.82, b = 0 } end
    _G.GetItemIcon = function() return 134400 end
    _G.GetItemCount = function(id) return state.bags[id] or 0 end
    _G.GetItemSpell = function() return nil end
    _G.GetItemCooldown = function() return 0, 0, 1 end
    _G.GetItemInfo = function(id)
        if id == 4589 then return "Long Elegant Feather" end
        if id == 4306 then return "Silk Cloth" end
    end
    _G.GetItemInfoInstant = function(id) return id, nil, nil, nil, 134400, 0 end
    _G.C_Item = {
        GetItemCount = function(id) return state.bags[id] or 0 end,
        GetItemIconByID = function() return 134400 end,
        GetItemInfo = _G.GetItemInfo,
        GetItemInfoInstant = _G.GetItemInfoInstant,
        GetItemCooldown = function() return 0, 0, 1 end,
    }
    _G.C_Container = {
        GetItemCooldown = function() return 0, 0, 1 end,
        GetContainerNumSlots = function(bag)
            local slots = state.bankContainers[bag]
            return slots and #slots or 0
        end,
        GetContainerItemInfo = function(bag, slot)
            local slots = state.bankContainers[bag]
            local entry = slots and slots[slot]
            if not entry then return nil end
            return { itemID = entry.id, stackCount = entry.count }
        end,
    }
    _G.CreateColor = function(r1, g1, b1, a1) return { r = r1, g = g1, b = b1, a = a1 } end
    _G.CreateFont = function(name) local fo = makeRegion("Font"); _G[name] = fo; return fo end
    _G.CreateFrame = makeFrame
    _G.hooksecurefunc = function() end
    _G.RAID_CLASS_COLORS = { HUNTER = { r = 0.67, g = 0.83, b = 0.45 } }
    _G.C_Timer = {
        After = function(_, fn) timers[#timers + 1] = { fn = fn } end,
        NewTicker = function() return { Cancel = function() end } end,
    }
    _G.C_Map = {
        GetBestMapForUnit = function() return 1456 end,
        GetMapInfo = function() return { name = "Thunder Bluff", mapID = 1456, mapType = 3 } end,
        GetAreaInfo = function() return "Thunder Bluff" end,
        GetPlayerMapPosition = function() return nil end,
    }
    _G.C_QuestLog = {
        GetNumQuestLogEntries = function() return #state.questLog end,
        GetInfo = function(i) return state.questLog[i] end,
        IsOnQuest = function(id)
            for _, e in ipairs(state.questLog) do if e.questID == id then return true end end
            return false
        end,
        IsQuestFlaggedCompleted = function() return false end,
        IsComplete = function() return false end,
        IsFailed = function() return false end,
        GetQuestObjectives = function(id) return state.questObjectives[id] or {} end,
        GetTitleForQuestID = function(id)
            for _, e in ipairs(state.questLog) do if e.questID == id then return e.title end end
        end,
        GetNumQuestLogRewards = function() return 0 end,
        GetNumQuestLogChoices = function() return 0 end,
    }
    _G.GetNumQuestLogRewards = _G.C_QuestLog.GetNumQuestLogRewards
    _G.GetNumQuestLogChoices = _G.C_QuestLog.GetNumQuestLogChoices
    _G.GetQuestID = function() return state.progressQuestID end
    _G.GetTitleText = function() return state.progressTitle end
    _G.IsQuestCompletable = function() return state.progressCompletable end
    _G.CompleteQuest = function() end
    _G.GetQuestMoneyToGet = function() return 0 end
    _G.GetNumQuestItems = function() return #state.progressRequired end
    _G.GetQuestItemInfo = function(kind, i)
        if kind ~= "required" then return nil end
        local e = state.progressRequired[i]
        if not e then return nil end
        return e.name, 134400, e.numItems, 1, false, e.itemID
    end
    _G.C_AddOns = { IsAddOnLoaded = function() return false end, GetAddOnMetadata = function() return "1.0.0.81" end }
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
    _G.WorldMapFrame.GetMapID = function() return 1456 end
    _G.WorldMapFrame.GetCanvas = function() return makeFrame("Frame") end
    _G.ObjectiveTrackerFrame = makeFrame("Frame", "ObjectiveTrackerFrame")
    for _, fnName in ipairs({ "GameFontHighlightSmall", "GameFontHighlight", "GameFontNormal", "GameFontNormalLarge" }) do
        local fo = makeRegion("Font"); fo:SetFont("Fonts\\FRIZQT__.TTF", 12, ""); _G[fnName] = fo
    end

    _G.LibQuestieDB = {
        RequireContract = function() return true end,
        Enum = { raceMaskById = { [6] = 32 }, classMaskById = { [3] = 4 } },
        Quest = {
            Get = function(id, key)
                if id == 2935 and key == "zoneOrSort" then return 47 end
                if id == 2935 and key == "name" then return "Another Message to the Wildhammer" end
                if id == 2935 and key == "objectives" then
                    return { nil, nil, { { 4589, "Long Elegant Feather" } } }
                end
                if id == 7820 and key == "name" then return "A Donation of Silk" end
                if id == 7820 and key == "objectives" then
                    return { nil, nil, { { 4306, "Silk Cloth" } } }
                end
            end,
            GetAllIds = function() return { 2935, 7820 } end,
        },
        Npc = { Get = function() return nil end },
        Object = { Get = function() return nil end },
        Item = {
            Get = function(id, key)
                if id == 4589 and key == "name" then return "Long Elegant Feather" end
                if id == 4306 and key == "name" then return "Silk Cloth" end
            end,
        },
        Support = {
            Get = function(name)
                if name == "ZoneDB" then
                    return {
                        private = {
                            areaIdToUiMapId = { [47] = 1425 },
                            uiMapIdToAreaId = { [1425] = 47, [1456] = 1638 },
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
    ns.Conflicts = { Yields = function() return false end }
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

local function fireEvent(ev, ...)
    for _, f in ipairs(eventFrames[ev] or {}) do
        f:FireScript("OnEvent", ev, ...)
    end
    flushTimers()
    flushTimers()
end

-- Case 1: Warband/Account bank tab (12) and legacy BANK_CONTAINER (-1) contain Long Elegant Feather x6,
-- while CharacterBankTab_1..4 (6..9) only contain Silk Cloth x23.
-- Opening the bank must NOT scan AccountBankTab or legacy -1, and must NOT fire a feather reminder.
local ns = setupAddon()
state.questLog = {
    { questID = 2935, title = "Another Message to the Wildhammer", level = 48, isHeader = false, isOnMap = false },
}
state.questObjectives[2935] = {
    { text = "Long Elegant Feather: 0/10", finished = false, numFulfilled = 0, numRequired = 10 },
}
state.bankContainers = {
    [-1] = { { id = 4589, count = 6 } }, -- legacy container should be ignored when CharacterBankTabs active
    [6] = { { id = 4306, count = 20 } },
    [7] = { { id = 4306, count = 3 } },
    [12] = { { id = 4589, count = 6 } }, -- AccountBankTab_1 (Warband) must be ignored
}
fireEvent("BANKFRAME_OPENED")
local db = ns.InitDB()
check(db.bank[4589] == nil, "AccountBankTab and legacy -1 items are NOT recorded in character bank cache")
check(db.bank[4306] == 23, "CharacterBankTab items ARE recorded accurately (Silk Cloth = 23)")
check(#state.said == 0, "No false bank chat reminder for item absent from character bank")
local af = findAlertFrame()
check(af and not af:IsShown(), "No false bank alert shown for item absent from character bank")

-- Case 2: Item IS in character bank (6 of 10 feathers), 0 in bags -> shows progress (6/10) and quest title in sub.
state.bankContainers[6] = { { id = 4589, count = 6 } }
fireEvent("BANKFRAME_OPENED")
check(af:IsShown(), "Bank alert shows when quest item is actually in character bank")
check(af.text:GetText():find("Long Elegant Feather x6 (6/10)", 1, true) ~= nil,
    "Bank alert includes count and total progress (6/10)")
check(af.sub:GetText():find("Another Message to the Wildhammer", 1, true) ~= nil,
    "Bank alert sub line names the quest")
check(#state.said == 1 and state.said[1]:find("Another Message to the Wildhammer", 1, true) ~= nil,
    "Bank chat line names the quest")

-- Case 3: Player already has 7/10 in bags and 6 in bank -> only tells player to withdraw 3, without (6/10) shortfall.
af:Hide()
state.said = {}
state.bags[4589] = 7
state.questObjectives[2935] = {
    { text = "Long Elegant Feather: 7/10", finished = false, numFulfilled = 7, numRequired = 10 },
}
fireEvent("BANKFRAME_OPENED")
check(af:IsShown(), "Bank alert shows when 3 more needed from bank")
check(af.text:GetText() == "Take from the bank: Long Elegant Feather x3",
    "Bank alert asks only for the missing 3 items, not all 6: got " .. tostring(af.text:GetText()))

-- Case 4: Objective already done -> extra copies in bank are ignored.
af:Hide()
state.said = {}
state.bags[4589] = 10
state.questObjectives[2935] = {
    { text = "Long Elegant Feather: 10/10", finished = true, numFulfilled = 10, numRequired = 10 },
}
fireEvent("BANKFRAME_OPENED")
check(not af:IsShown() and #state.said == 0, "No bank reminder when objective is already complete")

-- Case 5: At quest giver (QUEST_PROGRESS), bank has 23 Silk Cloth, bags have 0, quest requires 40.
-- 0 + 23 < 40 -> MUST NOT nag player!
af:Hide()
db.bank = { [4306] = 23 }
state.bags[4306] = 0
state.progressQuestID = 7820
state.progressTitle = "Waylaid Crate: Journeyman Textiles"
state.progressCompletable = false
state.progressRequired = { { itemID = 4306, name = "Silk Cloth", numItems = 40 } }
fireEvent("QUEST_PROGRESS")
check(not af:IsShown(), "No turn-in bank alert when bags + bank (23) < required (40)")

-- Case 6: At quest giver, bags have 20, bank has 23, quest requires 40 -> 20 + 23 >= 40!
-- Must show clear action + exact missing count (20) + quest title in sub.
af:Hide()
state.bags[4306] = 20
fireEvent("QUEST_PROGRESS")
check(af:IsShown(), "Turn-in bank alert shows when bags + bank >= required")
check(af.text:GetText() == "Take from bank to turn in: Silk Cloth x20",
    "Turn-in alert specifies exact action and count: got " .. tostring(af.text:GetText()))
check(af.sub:GetText() == "Waylaid Crate: Journeyman Textiles",
    "Turn-in alert sub line names the quest: got " .. tostring(af.sub:GetText()))

-- Case 7: Quest is already completable at quest giver -> NO bank alert.
af:Hide()
state.progressCompletable = true
fireEvent("QUEST_PROGRESS")
check(not af:IsShown(), "No turn-in alert when IsQuestCompletable() is true")

-- Case 8: InitDB clears stale bank v1 cache on upgrade.
local ns2 = setupAddon({ bank = { [4589] = 6 }, setupDone = true })
check(ns2.InitDB().bank == nil and ns2.InitDB().bankVer == 2,
    "InitDB clears legacy v1 bank cache on upgrade to bankVer 2")

-- Case 9: never at the bank with Quest Tracker Pro yet, but Monra Bag System has a bank snapshot -> its counts are used.
local ns3 = setupAddon({ setupDone = true })
_G.MonraBagSystemAPI = { GetBankCounts = function() return { [4306] = 23 } end }
local db3 = ns3.InitDB()
check(db3.bank == nil, "No own bank record before the first bank visit")
state.bags[4306] = 20
state.progressQuestID = 7820
state.progressTitle = "Waylaid Crate: Journeyman Textiles"
state.progressCompletable = false
state.progressRequired = { { itemID = 4306, name = "Silk Cloth", numItems = 40 } }
fireEvent("QUEST_PROGRESS")
local af3 = findAlertFrame()
check(af3 and af3:IsShown(), "Turn-in bank alert uses Monra Bag System's bank snapshot when we have no record")
check(af3 and af3.text:GetText() == "Take from bank to turn in: Silk Cloth x20",
    "Snapshot-based turn-in alert names the count: got " .. tostring(af3 and af3.text:GetText()))
_G.MonraBagSystemAPI = nil

-- Case 10: Monra Bag System owns the saved bank record: a bank visit is read live but not saved twice, and after
-- the visit its snapshot is used.
local ns4 = setupAddon({ setupDone = true })
local mbsCalls = 0
_G.MonraBagSystemAPI = { GetBankCounts = function() mbsCalls = mbsCalls + 1 return { [4306] = 23 } end }
state.questLog = {
    { questID = 2935, title = "Another Message to the Wildhammer", level = 48, isHeader = false, isOnMap = false },
}
state.bags[4589] = 0
state.questObjectives[2935] = {
    { text = "Long Elegant Feather: 0/10", finished = false, numFulfilled = 0, numRequired = 10 },
}
state.bankContainers[6] = { { id = 4589, count = 6 } }
state.bankContainers[7] = nil
fireEvent("BANKFRAME_OPENED")
local af4 = findAlertFrame()
check(ns4.InitDB().bank == nil, "With Monra Bag System's snapshot no own bank record is saved")
check(af4 and af4:IsShown() and af4.text:GetText():find("Long Elegant Feather x6", 1, true) ~= nil,
    "The open bank is still read live for the bank reminder")
fireEvent("BANKFRAME_CLOSED")
af4:Hide()
state.bags[4306] = 20
state.progressQuestID = 7820
state.progressTitle = "Waylaid Crate: Journeyman Textiles"
state.progressCompletable = false
state.progressRequired = { { itemID = 4306, name = "Silk Cloth", numItems = 40 } }
local before = mbsCalls
fireEvent("QUEST_PROGRESS")
fireEvent("QUEST_PROGRESS")
check(af4:IsShown() and af4.text:GetText() == "Take from bank to turn in: Silk Cloth x20",
    "After the visit Monra Bag System's snapshot is used: got " .. tostring(af4.text:GetText()))
check(mbsCalls - before <= 1, "The snapshot is read once, not on every check")
_G.MonraBagSystemAPI = nil

print(("Bank Reminder Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
