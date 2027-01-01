-- Unit tests for working next to Monra Bag System at a vendor: Quest Tracker Pro leaves auto repair and auto sell to it
-- while its own options are on, and never sells an item pinned there. Without Monra Bag System nothing changes.
-- Run with: lua.exe tests/test_mbs_integration.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
if ROOT == "" then ROOT = "." end
local addonfile = dofile((ROOT ~= "" and ROOT or ".") .. "/tests/files.lua")(ROOT) -- addon files by name, through the .toc
-- (Monra - Libraries' profiler, as far as the addon uses it: counts what goes through it, prints on switching off)
_G.MonraPerf = { New = function()
    local p, active, seen = {}, false, {}
    function p.on() return active end
    function p.mark() end
    function p.lap(_, t) return t end
    function p.run(key, fn, ...)
        if active then seen[key] = (seen[key] or 0) + 1 end
        return fn(...)
    end
    function p.wrap(key, fn) return function(...) return p.run(key, fn, ...) end end
    function p.toggle()
        active = not active
        if not active then
            for key, n in pairs(seen) do print(("%s: %d x"):format(key, n)) end
            seen = {}
        end
        return active
    end
    return p
end }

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
    merchant = {},
    bought = {},
    itemExtra = {},
    npcs = {},
}

local function findAlertFrame()
    for _, f in ipairs(allFrames) do
        if f.stripe and f.text and f.sub then return f end
    end
end

local function setupAddon(preDB)
    eventFrames, timers, allFrames = {}, {}, {}
    state.said = {}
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
    state.merchant = {}
    state.bought = {}
    state.itemExtra = {}
    state.npcs = {}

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
    _G.MerchantFrame = makeFrame("Frame", "MerchantFrame")
    _G.MerchantFrame._shown = false
    _G.CanMerchantRepair = function() return true end
    _G.GetRepairAllCost = function() return state.repairCost, state.repairCost > 0 end
    _G.GetMoney = function() return 1000000 end
    _G.RepairAllItems = function() state.repairs = state.repairs + 1; state.repairCost = 0 end
    _G.GetMerchantNumItems = function() return #state.merchant end
    _G.GetMerchantItemID = function(index)
        local item = state.merchant[index]
        return item and item.id
    end
    _G.GetMerchantItemInfo = function(index)
        local item = state.merchant[index]
        if not item then return nil end
        return item.name or "", 134400, item.price or 10, 1, -1, true, false, nil
    end
    _G.GetMerchantItemMaxStack = function() return 0 end
    _G.BuyMerchantItem = function(index, count)
        state.bought[#state.bought + 1] = { index = index, count = count or 1 }
    end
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
        Npc = {
            Get = function(id, key)
                local npc = state.npcs[id]
                if npc and key then return npc[key] end
            end,
        },
        Object = { Get = function() return nil end },
        Item = {
            Get = function(id, key)
                local extra = state.itemExtra[id]
                if extra and key and extra[key] ~= nil then return extra[key] end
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

-- Case 1: no Monra Bag System -> Quest Tracker Pro sells every grey and repairs, as before.
setupAddon({ setupDone = true })
fillBags()
visitVendor()
check(has(state.sold, 100) and has(state.sold, 101), "Without MBS: both greys sold")
check(not has(state.sold, 102), "Without MBS: white items never sold")
check(state.repairs == 1, "Without MBS: repaired once")

-- Case 2: Monra Bag System with its own auto sell and repair on -> we do neither.
setupAddon({ setupDone = true })
_G.MonraBagSystemAPI = {
    SellsJunk = function() return true end,
    Repairs = function() return true end,
    IsItemPinned = function(item) return item == 101 or (type(item) == "string" and item:find("item:101", 1, true) ~= nil) end,
}
fillBags()
visitVendor()
check(#state.sold == 0, "MBS sells junk: Monra - Quest Buddy sells nothing")
check(state.repairs == 0, "MBS repairs: Monra - Quest Buddy does not repair")

-- Case 3: Monra Bag System installed but its auto sell / repair off -> ours runs, pinned items stay.
_G.MonraBagSystemAPI.SellsJunk = function() return false end
_G.MonraBagSystemAPI.Repairs = function() return false end
fillBags()
visitVendor()
check(has(state.sold, 100), "MBS auto sell off: our sale sells the grey")
check(not has(state.sold, 101), "MBS auto sell off: the item pinned in MBS is kept")
check(state.repairs == 1, "MBS auto repair off: we repair")

-- Case 4: a broken bridge never blocks our own sale.
_G.MonraBagSystemAPI = { SellsJunk = function() error("boom") end, IsItemPinned = function() error("boom") end }
fillBags()
visitVendor()
check(has(state.sold, 100) and has(state.sold, 101), "Erroring MBS bridge: we sell as without it")

-- Case 5: our option text says who does the work.
local ns5 = setupAddon({ setupDone = true })
check(ns5.VendorNote("x") == "x", "No note without MBS")
_G.MonraBagSystemAPI = {}
check(ns5.VendorNote("x") == "x " .. ns5.L.QT_MBS_VENDOR, "Note added with MBS")
_G.MonraBagSystemAPI = nil

-- Bags-full warning on entering a dungeon or raid (feature 5).
local function setFreeSlots(freeByBag)
    for bag = 0, 4 do
        state.bankContainers[bag] = {}
        for i = 1, 16 do state.bankContainers[bag][i] = false end
    end
    _G.C_Container.GetContainerNumFreeSlots = function(bag)
        local e = freeByBag[bag]
        if not e then return 16, 0 end
        return e[1], e[2] or 0
    end
end

local function enterInstance(kind, name)
    _G.IsInInstance = function() return true, kind end
    _G.GetInstanceInfo = function() return name, kind, 1, "", 5, 0, false, 36 end
    fireEvent("ZONE_CHANGED_NEW_AREA")
end

local function leaveInstance()
    _G.IsInInstance = function() return false, "none" end
    _G.GetInstanceInfo = function() return "Kalimdor", "none", 0, "", 0, 0, false, 0 end
    fireEvent("ZONE_CHANGED_NEW_AREA")
end

local function bagsWarnings()
    local n = 0
    for _, m in ipairs(state.said) do
        if m:find("Bags almost full", 1, true) then n = n + 1 end
    end
    return n
end

-- Without MBS: native count of the plain bags (a profession bag does not count).
local nsB = setupAddon({ setupDone = true })
check(nsB.InitDB().quests.bagsFullReminder == true, "Bags-full warning is on by default")
check(nsB.InitDB().quests.bagsFullThreshold == 6, "Bags-full limit is 6 by default")
setFreeSlots({ [0] = { 1 }, [1] = { 1 }, [2] = { 1 }, [3] = { 1 }, [4] = { 30, 8 } })
enterInstance("party", "The Deadmines")
check(bagsWarnings() == 1, "Without MBS: 4 free plain slots (profession bag ignored) -> one warning")
check(state.said[#state.said]:find("4", 1, true) ~= nil, "Without MBS: warning says 4 free slots")
local alert = findAlertFrame()
check(alert ~= nil and alert:IsShown() and alert.text:GetText():find("Bags almost full", 1, true) ~= nil,
    "Without MBS: the alert shows the warning")
fireEvent("ZONE_CHANGED_NEW_AREA")
enterInstance("party", "The Deadmines")
check(bagsWarnings() == 1, "Once per instance entry: no repeat inside")
leaveInstance()
enterInstance("raid", "Molten Core")
check(bagsWarnings() == 2, "Entering again (a raid): warned again")
leaveInstance()
setFreeSlots({})
enterInstance("party", "The Deadmines")
check(bagsWarnings() == 2, "Without MBS: plenty of room, no warning")
leaveInstance()
setFreeSlots({ [0] = { 0 }, [1] = { 0 }, [2] = { 0 }, [3] = { 0 }, [4] = { 0 } })
enterInstance("pvp", "Warsong Gulch")
check(bagsWarnings() == 2, "A battleground is not a dungeon: no warning")
leaveInstance()
nsB.InitDB().quests.bagsFullReminder = false
enterInstance("party", "The Deadmines")
check(bagsWarnings() == 2, "Option off: no warning")
leaveInstance()
nsB.InitDB().quests.bagsFullReminder = true
nsB.InitDB().quests.bagsFullThreshold = 1
enterInstance("party", "The Deadmines")
check(bagsWarnings() == 3, "Limit 1 with 0 free: warned")
leaveInstance()

-- With MBS: its count wins over ours.
setupAddon({ setupDone = true })
setFreeSlots({})
local mbsAsked = 0
_G.MonraBagSystemAPI = { GetFreeSlots = function() mbsAsked = mbsAsked + 1; return 2, 80 end }
enterInstance("party", "Ragefire Chasm")
check(mbsAsked >= 1, "With MBS: GetFreeSlots asked")
check(bagsWarnings() == 1 and state.said[#state.said]:find("2", 1, true) ~= nil, "With MBS: warns with its count (2)")
leaveInstance()
_G.MonraBagSystemAPI = { GetFreeSlots = function() return 40, 80 end }
setFreeSlots({ [0] = { 0 }, [1] = { 0 }, [2] = { 0 }, [3] = { 0 }, [4] = { 0 } })
enterInstance("party", "Ragefire Chasm")
check(bagsWarnings() == 1, "With MBS: its roomy count wins over ours (no warning)")
leaveInstance()

-- An erroring (or empty) MBS API: our own count is used.
_G.MonraBagSystemAPI = { GetFreeSlots = function() error("boom") end }
enterInstance("party", "Ragefire Chasm")
check(bagsWarnings() == 2, "Erroring MBS API: falls back to our count and warns")
leaveInstance()
_G.MonraBagSystemAPI = { GetFreeSlots = function() return nil end }
enterInstance("party", "Ragefire Chasm")
check(bagsWarnings() == 3, "MBS API without a count: falls back to our count and warns")
leaveInstance()
_G.MonraBagSystemAPI = nil

-- Accent mode "mbs" (feature 9).
local nsT = setupAddon({ setupDone = true })
local T = nsT.Theme
local hasMbsOption = false
for _, e in ipairs(T.ACCENT_OPTIONS) do if e.id == "mbs" then hasMbsOption = true end end
check(hasMbsOption and nsT.L.THEME_ACCENT_MBS ~= nil, "Accent option mbs exists with a label")
local base = T.Resolve().accent
local function sameAccent(a, b)
    return math.abs(a[1] - b[1]) < 1e-6 and math.abs(a[2] - b[2]) < 1e-6 and math.abs(a[3] - b[3]) < 1e-6
end
nsT.InitDB().quests.themeAccentMode = "mbs"
check(sameAccent(T.Resolve().accent, base), "mbs accent without MBS: the default accent")
local mbsListeners = {}
_G.MonraBagSystemAPI = {
    GetTheme = function() return { accent = { 0.1, 0.2, 0.3, 1 } } end,
    OnThemeChanged = function(fn) mbsListeners[#mbsListeners + 1] = fn end,
}
check(sameAccent(T.Resolve().accent, { 0.1, 0.2, 0.3 }), "mbs accent with MBS: follows its accent")
T.HookExternalEvents()
T.HookExternalEvents()
check(#mbsListeners == 1, "Hooked to MBS theme changes once")
local notified = 0
T.OnChange(function() notified = notified + 1 end)
if mbsListeners[1] then mbsListeners[1]() end
check(notified == 1, "An MBS theme change redraws while following it")
nsT.InitDB().quests.themeAccentMode = "theme"
if mbsListeners[1] then mbsListeners[1]() end
check(notified == 1, "An MBS theme change is ignored while not following it")
nsT.InitDB().quests.themeAccentMode = "mbs"
_G.MonraBagSystemAPI.GetTheme = function() error("boom") end
check(sameAccent(T.Resolve().accent, base), "Erroring MBS GetTheme: the default accent")
-- MBS follows us while we follow MBS: no endless loop, the default accent.
_G.MonraBagSystemAPI.GetTheme = function()
    local t = _G.QuestTrackerProAPI.GetTheme()
    return { accent = t and t.accent }
end
local okLoop, loopTheme = pcall(T.Resolve)
check(okLoop and sameAccent(loopTheme.accent, base), "Mutual follow (MBS follows QTP): guarded, default accent")
_G.MonraBagSystemAPI = nil
nsT.InitDB().quests.themeAccentMode = "theme"

-- OnQuestLogChanged (Monra Bag System asks again about every bag item, Who Won That redraws its Loot Book): told
-- when the quest log really moved, not on every QUEST_LOG_UPDATE.
setupAddon({ setupDone = true })
local heard = 0
_G.QuestTrackerProAPI.OnQuestLogChanged(function() heard = heard + 1 end)
state.questLog = { { questID = 2935, title = "Another Message to the Wildhammer", isHeader = false } }
state.questObjectives[2935] = { { text = "Long Elegant Feather: 0/1", numFulfilled = 0, numRequired = 1, finished = false } }
fireEvent("QUEST_LOG_UPDATE")
check(heard == 1, "Quest log notice: the first QUEST_LOG_UPDATE tells")
fireEvent("QUEST_LOG_UPDATE")
fireEvent("QUEST_LOG_UPDATE")
check(heard == 1, "Quest log notice: QUEST_LOG_UPDATE without a change does not tell again")
state.questObjectives[2935][1].numFulfilled = 1
state.questObjectives[2935][1].finished = true
fireEvent("QUEST_LOG_UPDATE")
check(heard == 2, "Quest log notice: an objective's progress tells")
fireEvent("QUEST_ACCEPTED", 7820)
check(heard == 3, "Quest log notice: QUEST_ACCEPTED always tells")
state.questLog[2] = { questID = 7820, title = "A Donation of Silk", isHeader = false }
fireEvent("QUEST_LOG_UPDATE")
check(heard == 4, "Quest log notice: a quest added to the log tells")
local realComplete = _G.C_QuestLog.IsComplete
_G.C_QuestLog.IsComplete = function(id) return id == 7820 end
fireEvent("QUEST_LOG_UPDATE")
check(heard == 5, "Quest log notice: a quest becoming complete tells")
_G.C_QuestLog.IsComplete = realComplete
state.questLog[2] = nil
fireEvent("QUEST_LOG_UPDATE")
check(heard == 6, "Quest log notice: a quest leaving the log tells")
fireEvent("PLAYER_LEVEL_UP", 61)
check(heard == 7, "Quest log notice: a level up always tells")
fireEvent("QUEST_LOG_UPDATE")
check(heard == 7, "Quest log notice: nothing moved since: quiet")

-- The tracker itself is redrawn on QUEST_LOG_UPDATE only when the log moved (the event comes very often).
local trackerFrame = _G.QuestTrackerProFrame
local draws, realSetWidth = 0, trackerFrame.SetWidth
trackerFrame.SetWidth = function(self, w)
    draws = draws + 1
    return realSetWidth(self, w)
end
fireEvent("QUEST_LOG_UPDATE")
fireEvent("QUEST_LOG_UPDATE")
check(draws == 0, "Tracker: QUEST_LOG_UPDATE without a change is not redrawn")
state.questObjectives[2935][1].numFulfilled = 0
state.questObjectives[2935][1].finished = false
state.questObjectives[2935][1].text = "Long Elegant Feather: 0/1"
fireEvent("QUEST_LOG_UPDATE")
check(draws > 0, "Tracker: QUEST_LOG_UPDATE after an objective moved is redrawn")
local before = draws
state.questLog[1].title = "Another Message to the Wildhammer (late data)"
fireEvent("QUEST_LOG_UPDATE")
check(draws > before, "Tracker: a quest title arriving late is redrawn")

-- A new sub-zone only (walking through a zone): the tracker shows the zone, so it is not drawn again.
fireEvent("ZONE_CHANGED")
before = draws
fireEvent("ZONE_CHANGED")
fireEvent("ZONE_CHANGED_INDOORS")
check(draws == before, "Tracker: a sub-zone change in the same zone is not redrawn")
_G.IsResting = function() return true end
fireEvent("ZONE_CHANGED")
check(draws > before, "Tracker: starting to rest (an inn, a city) is redrawn")
_G.IsResting = nil
before = draws
local realZoneText = _G.GetRealZoneText
_G.GetRealZoneText = function() return "Mulgore" end
fireEvent("ZONE_CHANGED")
check(draws > before, "Tracker: another zone is redrawn")
_G.GetRealZoneText = realZoneText

-- The bags: redrawn only when an item came, went or changed its count (not for a lock or a cooldown).
state.bankContainers[0] = { { id = 2589, count = 5 } }
fireEvent("BAG_UPDATE_DELAYED")
before = draws
fireEvent("BAG_UPDATE_DELAYED")
check(draws == before, "Tracker: BAG_UPDATE_DELAYED with the same bags is not redrawn")
state.bankContainers[0][1].count = 6
fireEvent("BAG_UPDATE_DELAYED")
check(draws > before, "Tracker: a stack that grew is redrawn")
before = draws
state.bankContainers[0][2] = { id = 2592, count = 1 }
fireEvent("BAG_UPDATE_DELAYED")
check(draws > before, "Tracker: a new item in the bags is redrawn")
state.bankContainers[0] = nil
trackerFrame.SetWidth = realSetWidth

-- NPCs around: a nameplate is looked at only while its plate is up (kept from the plate events).
local nsNow = setupAddon({ setupDone = true })
local realExists, realGUID, realName = _G.UnitExists, _G.UnitGUID, _G.UnitName
_G.UnitName = function(u) if u == "nameplate7" then return "Plainstrider" end end
_G.UnitExists = function(u) return u == "nameplate7" end
_G.UnitGUID = function(u) if u == "nameplate7" then return "Creature-0-0-0-0-1234-0000000001" end end
local function npcsAround()
    local ids = {}
    for _, e in ipairs(nsNow.QT.nearbyNpcs()) do ids[#ids + 1] = e.id .. "@" .. e.unit end
    return table.concat(ids, ",")
end
check(npcsAround() == "", "Nearby NPCs: a plate never announced is not read")
fireEvent("NAME_PLATE_UNIT_ADDED", "nameplate7")
check(npcsAround() == "1234@nameplate7", "Nearby NPCs: a plate that came up is read: " .. npcsAround())
fireEvent("NAME_PLATE_UNIT_REMOVED", "nameplate7")
check(npcsAround() == "", "Nearby NPCs: a plate that went away is not read")
fireEvent("PLAYER_ENTERING_WORLD")
check(npcsAround() == "1234@nameplate7", "Nearby NPCs: plates already up after a loading screen are read")
_G.UnitExists, _G.UnitGUID, _G.UnitName = realExists, realGUID, realName

-- /qb perf: measures the tracker's events and redraws while on, prints them when switched off.
local printed, realPrint, clockNow = {}, _G.print, 0
_G.debugprofilestop = function() clockNow = clockNow + 2 return clockNow end
_G.print = function(msg) printed[#printed + 1] = tostring(msg) end
_G.SlashCmdList.QUESTTRACKERPRO("perf")
state.questLog = { { questID = 2935, title = "Another Message to the Wildhammer", isHeader = false } }
state.questObjectives[2935] = { { text = "Long Elegant Feather: 1/1", numFulfilled = 1, numRequired = 1, finished = true } }
fireEvent("QUEST_LOG_UPDATE")
_G.SlashCmdList.QUESTTRACKERPRO("perf")
_G.print = realPrint
local out = table.concat(printed, "\n")
check(out:find("QUEST_LOG_UPDATE: 1 x", 1, true) ~= nil, "Perf: the event is counted: " .. out)
check(out:find("render: 1 x", 1, true) ~= nil, "Perf: the redraw is counted")
printed = {}
_G.print = function(msg) printed[#printed + 1] = tostring(msg) end
fireEvent("QUEST_LOG_UPDATE")
_G.print = realPrint
check(#printed == 0, "Perf: switched off, nothing is measured or printed")
_G.debugprofilestop = nil

-- Auto-buy matches an item objective by its whole name, never by a substring ("Linen Cloth" is not
-- "Bolt of Linen Cloth"); both counter layouts ("Linen Cloth: 0/10", "0/10 Linen Cloth") count as the item.
local function autoBuyCount(objectives)
    local nsShop = setupAddon({ setupDone = true })
    nsShop.InitDB().quests.shopAutoBuy = true
    nsShop.InitDB().quests.autoSellJunk = false
    nsShop.InitDB().quests.autoRepair = false
    state.items[4306] = { name = "Linen Cloth", quality = 1, price = 10 }
    state.itemExtra[4306] = { vendors = { 70001 } }
    state.npcs[70001] = { name = "Cloth Vendor", spawns = { [1638] = { { 41, 62 } } } }
    state.merchant = { { id = 4306, price = 10 } }
    state.questLog = { { questID = 7820, title = "A Donation of Silk", isHeader = false } }
    state.questObjectives[7820] = objectives
    fireEvent("ZONE_CHANGED_NEW_AREA")
    visitVendor()
    local count = 0
    for _, b in ipairs(state.bought) do count = count + b.count end
    return count
end

check(autoBuyCount({ { text = "Bolt of Linen Cloth: 0/10", finished = false, numFulfilled = 0, numRequired = 10 } }) == 0,
    "Auto-buy: a longer item name containing ours is not bought")
check(autoBuyCount({ { text = "Bolt of Linen Cloth: 0/10", finished = false, numFulfilled = 0, numRequired = 10 },
    { text = "Linen Cloth: 0/10", finished = false, numFulfilled = 0, numRequired = 10 } }) == 10,
    "Auto-buy: the exact objective is bought, not the longer one first")
check(autoBuyCount({ { text = "Linen Cloth: 0/10", finished = false, numFulfilled = 0, numRequired = 10 } }) == 10,
    "Auto-buy: counter after the name (Name: 0/10) buys what is missing")
check(autoBuyCount({ { text = "0/10 Linen Cloth", finished = false, numFulfilled = 0, numRequired = 10 } }) == 10,
    "Auto-buy: counter before the name (0/10 Name) buys what is missing")

print(("MBS Integration Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
