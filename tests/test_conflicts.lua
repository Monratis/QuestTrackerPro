-- Unit tests for conflict handling (protocol 1 of the MBS / QTP / WWT integration contract): the automatic hand-over
-- to Monra Bag System (auto sell, auto repair) on and off, the player's choice with external addons (EllesmereUI QoL,
-- Leatrix Plus, Kaliel's Tracker), QuestTrackerProAPI.GetHandledConflicts / conflictProtocol, /qb conflicts list in
-- chat, the Integrations page summary, and the provider of the shared "who does what" window
-- (libs/MonraConflictCenter.lua): rows, choices (Questie profile writes, reload), asked marks, notes told once, and
-- the center building its window.
-- Run with: lua.exe tests/test_conflicts.lua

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
    function f:SetToplevel() end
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

local LOADED = {}
local state = {
    disabled = {},
    said = {},
    items = {},
    sold = {},
    tickers = {},
    repairCost = 0,
    repairs = 0,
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
    state.disabled = {}
    state.sold = {}
    state.tickers = {}
    state.repairs = 0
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
    _G.MonraConflictCenter, _G.MonraConflictCenterFrame = nil, nil
    state.chat = {}
    _G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, msg) state.chat[#state.chat + 1] = msg end }
    _G.ReloadUI = function() state.reloaded = true end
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
        local item = state.items[id]
        if item then return item.name, nil, item.quality, nil, nil, nil, nil, nil, nil, nil, item.price end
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
            local item = state.items[entry.id] or {}
            return { itemID = entry.id, stackCount = entry.count, quality = item.quality,
                hyperlink = "|Hitem:" .. entry.id .. "|h[" .. tostring(item.name) .. "]|h" }
        end,
        UseContainerItem = function(bag, slot)
            local entry = state.bankContainers[bag] and state.bankContainers[bag][slot]
            if entry then
                state.sold[#state.sold + 1] = entry.id
                state.bankContainers[bag][slot] = false
            end
        end,
    }
    _G.CreateColor = function(r1, g1, b1, a1) return { r = r1, g = g1, b = b1, a = a1 } end
    _G.CreateFont = function(name) local fo = makeRegion("Font"); _G[name] = fo; return fo end
    _G.CreateFrame = makeFrame
    _G.hooksecurefunc = function() end
    _G.RAID_CLASS_COLORS = { HUNTER = { r = 0.67, g = 0.83, b = 0.45 } }
    _G.C_Timer = {
        After = function(_, fn) timers[#timers + 1] = { fn = fn } end,
        NewTicker = function(_, fn)
            local t = { Cancel = function(self) self.cancelled = true end }
            state.tickers[#state.tickers + 1] = { t = t, fn = fn }
            return t
        end,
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
    _G.C_AddOns = {
        IsAddOnLoaded = function(name) return LOADED[name] == true end,
        GetAddOnMetadata = function() return "1.0.0.81" end,
        DisableAddOn = function(name, who) state.disabled[#state.disabled + 1] = name .. "@" .. tostring(who) end,
    }
    _G.UnitName = function() return "Tester" end
    _G.GetRealmName = function() return "Realm" end
    _G.IsAddOnLoaded = _G.C_AddOns.IsAddOnLoaded
    _G.GetAddOnMetadata = _G.C_AddOns.GetAddOnMetadata
    _G.C_ChatInfo = { RegisterAddonMessagePrefix = function() end }
    _G.ChatFrame_AddMessageEventFilter = function() end
    _G.Settings = {
        RegisterCanvasLayoutCategory = function(p, t) return { panel = p, title = t } end,
        RegisterAddOnCategory = function() end,
    }
    _G.UIParent = makeFrame("Frame", "UIParent")
    _G.MerchantFrame = makeFrame("Frame", "MerchantFrame")
    _G.MerchantFrame._shown = false
    _G.CanMerchantRepair = function() return true end
    _G.GetRepairAllCost = function() return state.repairCost, state.repairCost > 0 end
    _G.GetMoney = function() return 1000000 end
    _G.RepairAllItems = function() state.repairs = state.repairs + 1; state.repairCost = 0 end
    _G.GetMerchantNumItems = function() return 0 end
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
    -- Monra - Libraries, which the game loads first.
    for _, lib in ipairs({ "MonraConflictCenter", "MonraConflicts" }) do
        assert(loadfile(ROOT .. "/../MonraLibraries/Libs/" .. lib .. ".lua"))("MonraLibraries", {})
    end
    load("Locales.lua")
    load("Core.lua")
    load("Prices.lua")
    ns.say = function(msg) state.said[#state.said + 1] = msg end
    load("Conflicts.lua")
    load("Theme.lua")
    load("QuestTracker.lua")
    load("Integrations.lua")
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

-- Runs the sale ticker until it stops (the slot list ends or the vendor closes).
local function runTickers()
    for _ = 1, 50 do
        local any = false
        for _, tk in ipairs(state.tickers) do
            if not tk.t.cancelled then any = true; tk.fn() end
        end
        if not any then return end
    end
end

local function visitVendor()
    state.sold = {}
    state.repairCost = 5000
    state.repairs = 0
    MerchantFrame._shown = true
    fireEvent("MERCHANT_SHOW")
    runTickers()
    MerchantFrame._shown = false
    fireEvent("MERCHANT_CLOSED")
end

local function has(list, v)
    for _, x in ipairs(list) do if x == v then return true end end
    return false
end

local function fillBags()
    state.bankContainers[0] = { { id = 100, count = 1 }, { id = 101, count = 1 }, { id = 102, count = 1 } }
end

state.items = {
    [100] = { name = "Ruined Pelt", quality = 0, price = 150 },
    [101] = { name = "Pinned Grey Charm", quality = 0, price = 500 },
    [102] = { name = "Linen Cloth", quality = 1, price = 10 },
}


local function saidCount(text)
    local n = 0
    for _, m in ipairs(state.said) do
        if m:find(text, 1, true) then n = n + 1 end
    end
    return n
end

local function findEntry(list, feature, owner)
    for _, h in ipairs(list) do
        if h.feature == feature and (not owner or h.owner == owner) then return h end
    end
end

local function mbsApi(sells, repairs)
    return {
        SellsJunk = function() return sells end,
        Repairs = function() return repairs end,
        IsItemPinned = function() return false end,
    }
end

local function resetExternal()
    for k in pairs(LOADED) do LOADED[k] = nil end
    _G.EllesmereUIDB, _G.LeaPlusDB, _G.MastercraftDB, _G.AutoTurnInCharacterDB = nil, nil, nil, nil
end

-- 1. Standalone: no conflict, the API says so, /qb conflicts says nothing is in conflict.
resetExternal()
local ns = setupAddon({ setupDone = true })
local api = _G.QuestTrackerProAPI
check(api.conflictProtocol == 1, "API publishes conflictProtocol = 1")
check(type(api.GetHandledConflicts) == "function", "API publishes GetHandledConflicts")
check(#api.GetHandledConflicts() == 0, "Standalone: no handled conflicts")
check(api.GetHandledConflicts() ~= api.GetHandledConflicts(), "GetHandledConflicts returns a new array each call")
state.said = {}
_G.SlashCmdList.QUESTTRACKERPRO("conflicts list")
check(saidCount(ns.L.CF_LIST_NONE) == 1, "/qb conflicts list says nothing is in conflict when there is none")
check(_G.MonraConflictCenterFrame == nil, "/qb conflicts list: no window")
state.said = {}
_G.SlashCmdList.QUESTTRACKERPRO("conflicts")
check(_G.MonraConflictCenterFrame ~= nil and _G.MonraConflictCenterFrame:IsShown() and #state.said == 0,
    "/qb conflicts opens the shared window, nothing in chat")
check(_G.MonraConflictCenterFrame.empty and _G.MonraConflictCenterFrame.empty:IsShown(), "Shared window: says nothing is done twice")
_G.MonraConflictCenterFrame:Hide()
_G.SlashCmdList.QUESTTRACKERPRO("shared")
check(_G.MonraConflictCenterFrame:IsShown(), "/qb shared opens the shared window too")
fillBags()
visitVendor()
check(#state.sold > 0 and state.repairs == 1, "Standalone: our auto sell and repair run")

-- 2. Monra Bag System's auto sell and repair on: our copies yield, reported as automatic entries.
resetExternal()
ns = setupAddon({ setupDone = true })
_G.MonraBagSystemAPI = mbsApi(true, true)
api = _G.QuestTrackerProAPI
local list = api.GetHandledConflicts()
local sell = findEntry(list, "vendor.autoSell", "MonraUIBags")
local repair = findEntry(list, "vendor.autoRepair", "MonraUIBags")
check(sell and sell.off == "QuestTrackerPro" and sell.auto == true and type(sell.note) == "string" and sell.note ~= "",
    "MBS auto sell on: entry { vendor.autoSell, MonraUIBags, QuestTrackerPro, auto }")
check(repair and repair.off == "QuestTrackerPro" and repair.auto == true, "MBS auto repair on: entry vendor.autoRepair")
check(sell and sell.label == nil and sell.sibling == nil, "Public entries carry only the contract fields")
fillBags()
visitVendor()
check(#state.sold == 0 and state.repairs == 0, "MBS on: we neither sell nor repair")
state.said = {}
_G.SlashCmdList.QUESTTRACKERPRO("conflicts list")
check(saidCount("Monra UI Bags does it") == 2, "/qb conflicts list lists both hand-overs in chat")

-- 2b. Only auto sell on: repair is back with us, at once.
_G.MonraBagSystemAPI = mbsApi(true, false)
list = api.GetHandledConflicts()
check(findEntry(list, "vendor.autoSell") ~= nil and findEntry(list, "vendor.autoRepair") == nil,
    "MBS repair off: only the auto sell entry remains")
fillBags()
visitVendor()
check(#state.sold == 0 and state.repairs == 1, "MBS repair off: we repair, still no sale")

-- 2c. MBS gone: everything ours again.
_G.MonraBagSystemAPI = nil
check(#api.GetHandledConflicts() == 0, "MBS gone: no entries")
fillBags()
visitVendor()
check(#state.sold > 0 and state.repairs == 1, "MBS gone: our auto sell and repair run again")

-- 3. The automatic notes (NewNotes): told once per character in the center's one login line, the signature kept.
local function chatCount(text)
    local n = 0
    for _, m in ipairs(state.chat) do
        if m:find(text, 1, true) then n = n + 1 end
    end
    return n
end
resetExternal()
local db = { setupDone = true }
ns = setupAddon(db)
_G.MonraBagSystemAPI = mbsApi(true, true)
state.said = {}
local notes = ns.Conflicts.NewNotes()
check(#notes == 2 and notes[1]:find("Monra UI Bags", 1, true) ~= nil, "First hand-over: two notes")
check(type(db.conflictTold) == "table" and db.conflictTold["vendor.autoSell>MonraUIBags"] == true,
    "Signature stored in QuestTrackerProDB")
check(#ns.Conflicts.NewNotes() == 0, "Same session: not repeated")
check(#state.said == 0, "No chat line of our own")
db.conflictTold = nil
ns = setupAddon(db) -- next login, same character, nothing told yet
_G.MonraBagSystemAPI = mbsApi(true, true)
state.said = {}
fireEvent("PLAYER_LOGIN")
check(chatCount("/qb conflicts") == 1 and chatCount("Monra UI Bags") == 1, "Login: one center line with the notes")
check(#state.said == 0, "Login: no chat line of our own")
ns = setupAddon(db) -- next login again
_G.MonraBagSystemAPI = mbsApi(true, true)
fireEvent("PLAYER_LOGIN")
check(#state.chat == 0, "Next login: not repeated")
_G.MonraBagSystemAPI = nil
ns.Conflicts.NewNotes()
_G.MonraBagSystemAPI = mbsApi(true, true)
check(#ns.Conflicts.NewNotes() == 0, "MBS off and on again: the known hand-over is not told again")

-- 4. External junk seller (EllesmereUI QoL): asked, nothing turned off before the player picks.
resetExternal()
LOADED.EllesmereUIQoL = true
_G.EllesmereUIDB = {}
ns = setupAddon({ setupDone = true })
api = _G.QuestTrackerProAPI
check(ns.Conflicts.Yields("autoSell") == false and ns.Conflicts.Yields("autoRepair") == false,
    "EllesmereUI QoL undecided: we do not yield")
check(ns.Conflicts.Undecided() == 3, "EllesmereUI QoL: three features to ask about")
check(#api.GetHandledConflicts() == 0, "Undecided: no entry (nothing handled yet)")
check(_G.EllesmereUIDB.autoSellJunk == nil, "Undecided: their setting untouched")
fillBags()
visitVendor()
check(#state.sold > 0 and state.repairs == 1, "Undecided: our default stays (we sell and repair)")
state.said = {}
_G.SlashCmdList.QUESTTRACKERPRO("conflicts list")
check(saidCount(ns.L.CF_LIST_UNDECIDED) == 1, "/qb conflicts list: says a choice is open")

-- 4b. The player leaves auto sell to EllesmereUI: ours off, reported with auto = false.
ns.Conflicts.Choose("autoSell_euiqol", "them", true)
check(ns.Conflicts.Yields("autoSell") == true and ns.InitDB().quests.autoSellJunk == false, "Left to EllesmereUI: ours off")
sell = findEntry(api.GetHandledConflicts(), "vendor.autoSell")
check(sell and sell.owner == "EllesmereUIQoL" and sell.off == "QuestTrackerPro" and sell.auto == false,
    "Player's choice reported with auto = false")
fillBags()
visitVendor()
check(#state.sold == 0 and state.repairs == 1, "Left to EllesmereUI: no sale by us, repair still ours")

-- 4c. The player picks us for repair: their switch goes off, given back when the choice changes.
ns.Conflicts.Choose("autoRepair_euiqol", "us", true)
check(_G.EllesmereUIDB.autoRepair == false, "Picked us: EllesmereUI auto repair switched off")
repair = findEntry(api.GetHandledConflicts(), "vendor.autoRepair")
check(repair and repair.owner == "QuestTrackerPro" and repair.off == "EllesmereUIQoL" and repair.auto == false,
    "Picked us: reported, their copy off")
ns.Conflicts.Choose("autoRepair_euiqol", "them", true)
check(_G.EllesmereUIDB.autoRepair == true, "Picked them again: their switch is back on")

-- 4c2. Its own level-up toast: picking us switches it off (and takes it down at once), picking them gives it back.
local applied = 0
_G.EllesmereUI = { _applyLevelUpToast = function() applied = applied + 1 end }
ns.Conflicts.Choose("levelUp_euiqol", "us", true)
check(_G.EllesmereUIDB.levelUpToast == false and applied == 1, "Picked us: EllesmereUI's level-up toast off")
check(ns.Conflicts.Yields("levelUp") == false, "Picked us: our card shows")
ns.Conflicts.Choose("levelUp_euiqol", "them", true)
check(_G.EllesmereUIDB.levelUpToast == nil and applied == 2, "Picked them: their toast is back")
check(ns.Conflicts.Yields("levelUp") == true, "Picked them: our card stays away")
_G.EllesmereUI = nil

-- 4d. Monra Bag System sells junk: no question about EllesmereUI's auto sell (MBS settles it).
_G.MonraBagSystemAPI = mbsApi(true, false)
ns.InitDB().conflicts = {}
ns.InitDB().quests.autoSellJunk, ns.InitDB().quests.autoRepair = true, true
ns.InitDB().quests.levelUpScreen = false
check(ns.Conflicts.Undecided() == 1, "MBS sells junk: only the repair question is left")
_G.MonraBagSystemAPI = nil

-- 5. Leatrix Plus: read only. Picking us asks the player to switch it off there; not reported as handled.
resetExternal()
LOADED.Leatrix_Plus = true
_G.LeaPlusDB = { AutomateQuests = "On", AutoSellJunk = "Off", AutoRepairGear = "On" }
ns = setupAddon({ setupDone = true })
api = _G.QuestTrackerProAPI
check(ns.Conflicts.Undecided() == 2, "Leatrix Plus: quests and repair asked, sale (off there) not")
state.said = {}
ns.Conflicts.Choose("autoRepair_leatrix", "us", true)
check(_G.LeaPlusDB.AutoRepairGear == "On", "Leatrix Plus setting never written")
check(saidCount("Leatrix Plus") == 1, "Picked us: told to switch it off in Leatrix Plus")
check(findEntry(api.GetHandledConflicts(), "vendor.autoRepair") == nil, "Still on there: not reported as handled")
_G.LeaPlusDB.AutoRepairGear = "Off"
check(findEntry(api.GetHandledConflicts(), "vendor.autoRepair", "QuestTrackerPro") ~= nil, "Switched off there: handled")
ns.Conflicts.Choose("autoQuest_leatrix", "them", true)
list = api.GetHandledConflicts()
check(findEntry(list, "quest.autoAccept", "Leatrix_Plus") and findEntry(list, "quest.autoTurnIn", "Leatrix_Plus"),
    "One Leatrix switch: two entries (accept and turn in)")
check(ns.Conflicts.Yields("autoAccept") == true, "Left to Leatrix Plus: our auto accept yields")

-- 6. Kaliel's Tracker (core feature): never turned off silently; asked; picking us disables it for this character.
resetExternal()
LOADED["!KalielsTracker"] = true
ns = setupAddon({ setupDone = true })
check(ns.InitDB().quests.enabled == true and ns.Conflicts.Yields("tracker") == false, "Kaliel's Tracker: our tracker stays on")
check(#state.disabled == 0, "Kaliel's Tracker: nothing disabled before a choice")
check(ns.Conflicts.Undecided() == 1, "Kaliel's Tracker: asked once")
ns.Conflicts.Choose("tracker_kt", "us", true)
check(state.disabled[1] == "!KalielsTracker@Tester", "Picked us: Kaliel's Tracker disabled for this character")
check(ns.InitDB().conflicts.tracker_kt == "us", "Choice kept: still running at the next login, it is turned off again")
state.disabled = {}
ns.Conflicts.Apply()
check(state.disabled[1] == "!KalielsTracker@Tester", "Next login, Kaliel's Tracker still loaded: off again")
ns.Conflicts.Choose("tracker_kt", "them", true)
check(ns.InitDB().quests.enabled == false and findEntry(_G.QuestTrackerProAPI.GetHandledConflicts(), "quest.tracker", "!KalielsTracker"),
    "Picked Kaliel's Tracker: our tracker off, reported")

-- 6b. EllesmereUI Quest Tracker: loaded counts even before its settings exist and in its Blizzard style; picking
-- us turns the module off for this character, and an old pick made in its settings gets its value back.
resetExternal()
LOADED.EllesmereUIQuestTracker = true
_G._EQT_DB = nil
ns = setupAddon({ setupDone = true })
check(ns.Conflicts.Undecided() == 1, "EllesmereUI Quest Tracker without settings yet: asked")
check(#state.disabled == 0, "EllesmereUI Quest Tracker: nothing disabled before a choice")
local realGUID = _G.UnitGUID
_G.UnitGUID = function(u) if u == "player" then return "Player-1-00000001" end end
ns.Conflicts.Choose("tracker_eui", "us", true)
_G.UnitGUID = realGUID
check(state.disabled[1] == "EllesmereUIQuestTracker@Player-1-00000001",
    "Picked us: the EllesmereUI Quest Tracker module off for this character, named by GUID as the game's list does")
resetExternal()
LOADED.EllesmereUIQuestTracker = true
local eqt = { useBlizzardStyle = true, customTrackerPick = false, QuestTrackerProOff = { tracker_eui = true } }
_G._EQT_DB = { profile = { questTracker = eqt } }
ns = setupAddon({ setupDone = true })
check(ns.Conflicts.Undecided() == 1, "EllesmereUI Quest Tracker in its Blizzard style: still asked")
check(eqt.customTrackerPick == true and eqt.QuestTrackerProOff == nil, "Old pick in its settings given back once")
_G._EQT_DB = nil

-- 7. Integrations page: a short summary (counts) and a button to the shared window.
resetExternal()
ns = setupAddon({ setupDone = true })
_G.MonraBagSystemAPI = mbsApi(true, true)
local page
_G.Settings.RegisterCanvasLayoutSubcategory = function(_, p) page = p; return {} end
ns.RegisterIntegrations({})
check(page ~= nil and page.conflicts ~= nil, "Integrations page has the conflicts section")
page:FireScript("OnShow")
local counts = page.conflicts.counts or {}
check(counts.auto == 2 and counts.ask == 0 and counts.chosen == 0, "Summary counts the two automatic hand-overs")
check((page.conflicts.text or ""):find("Settled automatically: 2", 1, true) ~= nil, "Summary text shows the counts")
check(page.conflicts.open:GetText() == ns.L.OPT_SHARED_BTN, "Button: Who does what...")
page.conflicts.open:FireScript("OnClick")
check(_G.MonraConflictCenterFrame and _G.MonraConflictCenterFrame:IsShown(), "Button opens the shared window")
_G.MonraBagSystemAPI = nil
page:FireScript("OnShow")
check((page.conflicts.text or ""):find(ns.L.INT_CONFLICTS_NONE, 1, true) ~= nil, "Summary says nothing is in conflict")

-- 8. The provider of the shared window: registered, rows, choices, asked marks.
local function rowOf(rows, id)
    for _, r in ipairs(rows) do if r.id == id then return r end end
end
local function providerOf(center)
    for _, p in ipairs(center.providers) do if p.folder == "QuestTrackerPro" then return p end end
end
resetExternal()
ns = setupAddon({ setupDone = true })
local center = _G.MonraConflictCenter
local prov = providerOf(center)
check(prov ~= nil and prov.title == "Monra - Quest Buddy" and prov.command == "/qb conflicts", "Provider registered at load")
check(type(prov.Rows) == "function" and type(prov.Choose) == "function" and type(prov.MarkAsked) == "function"
    and type(prov.NewNotes) == "function", "Provider has Rows, Choose, MarkAsked, NewNotes")
check(#prov.Rows() == 0, "Standalone: no rows")
_G.MonraBagSystemAPI = mbsApi(true, true)
local rows = prov.Rows()
local r = rowOf(rows, "vendor.autoSell>QuestTrackerPro")
check(r and r.auto == true and r.off == "Monra - Quest Buddy" and r.owner == "Monra UI Bags" and r.label == ns.L.CF_AUTO_SELL
    and type(r.note) == "string" and r.note ~= "", "MBS hand-over: automatic row with a note")
_G.MonraBagSystemAPI = nil

-- 8b. Questie: rows, saved picks kept, choices write Questie's profile and say when a reload is needed.
resetExternal()
LOADED.Questie = true
local qprofile = { trackerEnabled = true, enableTooltips = true, questAnnounceObjectives = false }
_G.Questie = { db = { profile = qprofile } }
db = { setupDone = true, conflicts = { tooltips = "other" } }
ns = setupAddon(db)
center, prov = _G.MonraConflictCenter, providerOf(_G.MonraConflictCenter)
rows = prov.Rows()
r = rowOf(rows, "tracker")
check(r and r.choice == nil and r.asked == false and r.us == "Monra - Quest Buddy" and r.them == "Questie"
    and r.label == ns.L.CF_TRACKER and r.note == ns.L.CF_ROW_BOTH, "Questie tracker: undecided row, both do it")
r = rowOf(rows, "tooltips")
check(r and r.choice == "them", "Saved pick 'other' shown as 'them'")
check(rowOf(rows, "announce") == nil, "Questie's side off and not picked: no row")
check(prov.Choose("tracker", "us") == true, "Picking us for the tracker: reload needed")
check(qprofile.trackerEnabled == false and qprofile.QuestTrackerProOff and qprofile.QuestTrackerProOff.tracker.value == true,
    "Questie's tracker switched off, its old value kept")
check(db.conflicts.tracker == "us" and rowOf(prov.Rows(), "tracker").choice == "us", "Saved and shown as 'us'")
check(prov.Choose("tracker", "them") == true and qprofile.trackerEnabled == true and db.quests.enabled == false,
    "Picking Questie: its tracker back, ours off, reload needed")
check(prov.Choose("tracker", nil) == false and db.conflicts.tracker == nil and db.quests.enabled == true,
    "Ask again: choice forgotten, ours back on")
check(rowOf(prov.Rows(), "tracker").choice == nil, "Ask again: back in the undecided rows")
check(prov.Choose("tooltips", "us") == false and qprofile.enableTooltips == false, "Tooltips: no reload needed")
check(prov.Choose("nope", "us") == false, "Unknown id: nothing")
prov.MarkAsked("tracker")
check(db.conflictsAsked and db.conflictsAsked.tracker == true and rowOf(prov.Rows(), "tracker").asked == true,
    "MarkAsked: stored per character")

-- 8c. The center builds its window with our rows; a click picks, the reload button shows.
db = { setupDone = true }
qprofile.trackerEnabled, qprofile.enableTooltips, qprofile.QuestTrackerProOff = true, true, nil
ns = setupAddon(db)
center = _G.MonraConflictCenter
center:Open()
local nAsk = #(center:Collect())
check(nAsk >= 2, "Center: our undecided rows in its 'needs your answer' list")
local frame = _G.MonraConflictCenterFrame
local questieCard = false
for k, w in pairs(frame and frame.pool or {}) do
    if k:sub(1, 1) == "h" and w.text:GetText() == "Questie" then questieCard = true end
end
check(questieCard, "Center window built, a card for the other addon")
local trackerRow
for k, w in pairs(frame.pool) do
    if k:sub(1, 1) == "r" and w.label:GetText() == ns.L.CF_TRACKER then trackerRow = w end
end
check(trackerRow and trackerRow.us.label:GetText() == "Monra - Quest Buddy"
    and trackerRow.them.label:GetText() == "Questie", "Center row: feature and both sides")
check(db.conflictsAsked and db.conflictsAsked.tracker == true, "Center showed the row: marked asked")
check(not frame.reload:IsShown(), "No reload button before a choice")
trackerRow.us:FireScript("OnClick")
check(db.conflicts.tracker == "us" and qprofile.trackerEnabled == false, "Click on our side: picked, Questie's tracker off")
check(center.needReload == true and frame.reload:IsShown(), "Reload button shown")
frame.reload:FireScript("OnClick")
check(state.reloaded == true, "Reload button reloads")

-- 8d. The login line and question wait while the setup guide is pending (Busy), then the center asks.
db = { setupDone = false }
qprofile.trackerEnabled, qprofile.QuestTrackerProOff = true, nil
ns = setupAddon(db)
_G.MonraBagSystemAPI = mbsApi(true, false)
check(providerOf(_G.MonraConflictCenter).Busy() == true, "Busy while the setup guide is pending")
fireEvent("PLAYER_ENTERING_WORLD")
check(_G.MonraConflictCenterFrame == nil, "Setup guide pending: no question at login")
check(#state.chat == 0 and next(db.conflictTold or {}) == nil, "Setup guide pending: no chat line, notes not used up")
check(rowOf(providerOf(_G.MonraConflictCenter).Rows(), "tracker").asked == false, "Rows report the real asked mark")
db.setupDone = true
check(providerOf(_G.MonraConflictCenter).Busy() == false, "Not busy once the guide is done")
flushTimers()
check(_G.MonraConflictCenterFrame and _G.MonraConflictCenterFrame:IsShown(), "Guide done: the shared window asks")
check(chatCount("Monra UI Bags") == 1, "Guide done: the one chat line with the note")
_G.MonraBagSystemAPI = nil

-- 8e. Login with an undecided conflict: the center opens by itself; the next login does not.
db = { setupDone = true }
qprofile.trackerEnabled, qprofile.QuestTrackerProOff = true, nil
ns = setupAddon(db)
fireEvent("PLAYER_ENTERING_WORLD")
check(_G.MonraConflictCenterFrame and _G.MonraConflictCenterFrame:IsShown(), "Login: the shared window asks")
check(chatCount("/qb conflicts") == 0, "No notes: no chat line")
ns = setupAddon(db)
fireEvent("PLAYER_ENTERING_WORLD")
check(_G.MonraConflictCenterFrame == nil, "Next login: asked already, no window")
_G.Questie = nil

-- 8f. Kaliel's Tracker: picking us needs a reload and stays shown as ours until then.
resetExternal()
LOADED["!KalielsTracker"] = true
ns = setupAddon({ setupDone = true })
prov = providerOf(_G.MonraConflictCenter)
r = rowOf(prov.Rows(), "tracker_kt")
check(r and r.hint and r.hint:find("Kaliel's Tracker", 1, true), "Kaliel's Tracker: hint before the pick")
check(prov.Choose("tracker_kt", "us") == true, "Kaliel's Tracker picked off: reload needed")
r = rowOf(prov.Rows(), "tracker_kt")
check(r and r.choice == "us" and r.hint ~= nil, "Until the reload: shown as ours")

-- 9. Herbs and ore (Gathering.lua): Mastercraft's and GatherMate2's node marks against ours.
resetExternal()
LOADED["Mastercraft"] = true
_G.MastercraftDB = { settings = { nodesWhen = "always" } }
ns = setupAddon({ setupDone = true })
check(ns.Conflicts.Yields("gather") == true, "Mastercraft shows nodes, undecided: we yield")
ns.Conflicts.Choose("gather_mastercraft", "us", true)
check(_G.MastercraftDB.settings.nodesWhen == "never", "Picked us: Mastercraft's nodes off")
check(ns.Conflicts.Yields("gather") == false, "Picked us: we draw them")
ns.Conflicts.Choose("gather_mastercraft", "them", true)
check(_G.MastercraftDB.settings.nodesWhen == "always", "Picked Mastercraft: its own setting given back")
check(ns.Conflicts.Yields("gather") == true, "Picked Mastercraft: we yield")

resetExternal()
LOADED["GatherMate2"] = true
local gmMessages = {}
local gmProfile = { showMinimap = true, showWorldMap = false }
local gmAddon = { db = { profile = gmProfile }, SendMessage = function(_, m) gmMessages[#gmMessages + 1] = m end }
local oldStub = _G.LibStub
_G.LibStub = function(name)
    if name == "AceAddon-3.0" then return { GetAddon = function(_, n) if n == "GatherMate2" then return gmAddon end end } end
end
ns = setupAddon({ setupDone = true })
check(ns.Conflicts.Yields("gather") == true, "GatherMate2 shows nodes, undecided: we yield")
ns.Conflicts.Choose("gather_gathermate", "us", true)
check(gmProfile.showMinimap == false and gmProfile.showWorldMap == false, "Picked us: GatherMate2's icons off")
check(#gmMessages > 0, "Picked us: GatherMate2 told to draw again")
ns.Conflicts.Choose("gather_gathermate", "them", true)
check(gmProfile.showMinimap == true and gmProfile.showWorldMap == false, "Picked GatherMate2: minimap on, world map as it was")
_G.LibStub = oldStub
resetExternal()

-- Upgrade % tooltips (Pawn) and the auction house scan (Auctionator).
LOADED["Pawn"], LOADED["Auctionator"] = true, true
_G.PawnCommon = { ShowUpgradesOnTooltips = true }
_G.AUCTIONATOR_CONFIG, _G.AUCTIONATOR_CHARACTER_CONFIG = { autoscan_2 = true }, nil
ns = setupAddon({ setupDone = true })
local engine
ns.Auction = { SetEngine = function(id) engine = id end }
check(not ns.Conflicts.Mine("ahScan") and not ns.Conflicts.Yields("ahScan"), "not picked: nothing changes")
ns.Conflicts.Choose("upgradeTip_pawn", "us", true)
check(_G.PawnCommon.ShowUpgradesOnTooltips == false and engine == "qtp", "picked us: Pawn's advice off, our weights")
ns.Conflicts.Choose("upgradeTip_pawn", "them", true)
check(_G.PawnCommon.ShowUpgradesOnTooltips == true, "picked Pawn: its advice back")
ns.Conflicts.Choose("ahScan_auctionator", "us", true)
check(ns.Conflicts.Mine("ahScan") and _G.AUCTIONATOR_CONFIG.autoscan_2 == false, "picked us: Auctionator's autoscan off")
ns.Conflicts.Choose("ahScan_auctionator", "them", true)
check(not ns.Conflicts.Mine("ahScan") and _G.AUCTIONATOR_CONFIG.autoscan_2 == true, "picked Auctionator: as before")
resetExternal()

-- GearQuest: its guide arrow, and its tooltip score and bag arrows beside our own weights.
LOADED["GearQuestForever"] = true
local gqSettings, repainted = {}, 0
_G.GearQuestForeverDB = { settings = gqSettings }
_G.GearQuest = { Indicator = { ApplyArrowVisibility = function() repainted = repainted + 1 end } }
ns = setupAddon({ setupDone = true })
local scorerId = "gearquest"
ns.Auction = { Engine = function() return { id = scorerId } end }
local function gqState(id)
    for _, row in ipairs(ns.Conflicts.Rows()) do
        if row.id == id then return row end
    end
end
check(gqState("arrow_gearquest") ~= nil, "GearQuest: the arrow is asked about")
check(gqState("upgradeTip_gearquest") == nil, "GearQuest scores: no question about upgrade marks")
ns.Conflicts.Choose("arrow_gearquest", "them", true)
check(ns.Conflicts.Yields("gearGuideArrow") and not ns.Conflicts.Yields("waypointArrow")
    and ns.InitDB().quests.waypointArrow ~= false, "picked GearQuest's arrow: ours stays on for the route")
ns.Conflicts.Choose("arrow_gearquest", "us", true)
check(gqSettings.hideGuideArrow == true and not ns.Conflicts.Yields("gearGuideArrow"), "picked us: its arrow hidden")
ns.Conflicts.Choose("arrow_gearquest", "them", true)
check(gqSettings.hideGuideArrow == false, "picked GearQuest again: its arrow back")
scorerId = "qtp"
check(gqState("upgradeTip_gearquest") ~= nil, "our weights score: upgrade marks asked about")
ns.Conflicts.Choose("upgradeTip_gearquest", "us", true)
check(gqSettings.showGearScore == false and gqSettings.hideUpgradeArrows == true and repainted > 0,
    "picked us: GearQuest's score and arrows off")
ns.Conflicts.Choose("upgradeTip_gearquest", nil, true)
check(gqSettings.showGearScore == true and gqSettings.hideUpgradeArrows == false, "asked again: both given back")
ns.Conflicts.Choose("upgradeTip_gearquest", "them", true)
check(ns.InitDB().quests.scoreMarks == false, "picked GearQuest's marks: ours off")
_G.GearQuest, _G.GearQuestForeverDB = nil, nil
resetExternal()

print(("Conflict Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
