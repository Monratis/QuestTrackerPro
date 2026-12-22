-- Unit tests for /qb clean (quest item clean-up): source/quest/value details,
-- key-item & chain protections, and /qb slash command shortcuts.
-- Run with: lua.exe tests/test_cleanup.lua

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
            CreateAnimation = function()
                return { SetFromAlpha = function() end, SetToAlpha = function() end, SetDuration = function() end, SetSmoothing = function() end, SetStartDelay = function() end }
            end,
            SetScript = function() end, SetLooping = function() end, Play = function() end, Stop = function() end, IsPlaying = function() return false end,
        }
    end
    return r
end

local eventFrames = {}
local createdFrames = {}
local function makeFrame(frameType, name, parent, template)
    local f = makeRegion("Frame")
    f._type = frameType or "Frame"
    f._name = name
    f._parent = parent
    f._scripts = {}
    f._children = {}
    f._checked = false
    f._enabled = true
    f._shown = true
    f._backdrop = nil
    function f:SetScript(ev, fn) self._scripts[ev] = fn end
    function f:Show()
        local wasHidden = not self._shown
        self._shown = true
        if wasHidden and self._scripts["OnShow"] then self._scripts["OnShow"](self) end
    end
    function f:GetScript(ev) return self._scripts[ev] end
    function f:HasScript(ev) return self._scripts[ev] ~= nil end
    function f:FireScript(ev, ...)
        if self._scripts[ev] then return self._scripts[ev](self, ...) end
    end
    function f:HookScript(ev, fn)
        local prev = self._scripts[ev]
        self._scripts[ev] = function(...)
            if prev then prev(...) end
            fn(...)
        end
    end
    function f:RegisterEvent(ev)
        eventFrames[ev] = eventFrames[ev] or {}
        table.insert(eventFrames[ev], self)
    end
    function f:UnregisterEvent() end
    function f:UnregisterAllEvents() end
    function f:SetFrameStrata() end
    function f:SetFrameLevel() end
    function f:GetFrameLevel() return 1 end
    function f:SetClampedToScreen() end
    function f:SetMovable() end
    function f:SetResizable() end
    function f:SetResizeBounds() end
    function f:SetAttribute(k, v) self._attrs = self._attrs or {}; self._attrs[k] = v end
    function f:GetAttribute(k) return self._attrs and self._attrs[k] end
    function f:SetCooldown() end
    function f:EnableMouse() end
    function f:IsMouseOver() return false end
    function f:EnableMouseWheel() end
    function f:SetIgnoreParentScale() end
    function f:SetScale() end
    function f:GetScale() return 1 end
    function f:RegisterForDrag() end
    function f:RegisterForClicks() end
    function f:StartMoving() end
    function f:StartSizing() end
    function f:StopMovingOrSizing() end
    function f:SetBackdrop(bd) self._backdrop = bd end
    function f:GetBackdrop() return self._backdrop end
    function f:SetBackdropColor() end
    function f:SetBackdropBorderColor() end
    function f:SetScrollChild(c) self._scrollChild = c end
    function f:GetScrollChild() return self._scrollChild end
    function f:SetVerticalScroll() end
    function f:GetVerticalScroll() return 0 end
    function f:SetChecked(v) self._checked = v and true or false end
    function f:GetChecked() return self._checked end
    function f:SetEnabled(v) self._enabled = v and true or false end
    function f:IsEnabled() return self._enabled end
    function f:Enable() self._enabled = true end
    function f:Disable() self._enabled = false end
    function f:SetNormalTexture(t) self._normalTex = t end
    function f:GetNormalTexture() return self._normalTex end
    function f:SetPushedTexture() end
    function f:SetHighlightTexture() end
    function f:SetDisabledTexture() end
    function f:SetCheckedTexture() end
    function f:GetFontString()
        self._fs = self._fs or makeRegion("FontString")
        return self._fs
    end
    function f:SetText(t) self:GetFontString():SetText(t) end
    function f:GetText() return self:GetFontString():GetText() end
    function f:SetNormalFontObject() end
    function f:SetHighlightFontObject() end
    function f:SetDisabledFontObject() end
    function f:CreateTexture()
        local t = makeRegion("Texture")
        self._children[#self._children + 1] = t
        return t
    end
    function f:CreateFontString()
        local fs = makeRegion("FontString")
        self._children[#self._children + 1] = fs
        return fs
    end
    function f:GetChildren() return table.unpack(self._children) end
    function f:GetRegions() return table.unpack(self._children) end
    if template == "BasicFrameTemplateWithInset" then
        f.CloseButton = makeFrame("Button", nil, f)
        f.Inset = makeFrame("Frame", nil, f)
    elseif template == "UIPanelScrollFrameTemplate" then
        f.ScrollBar = makeFrame("Slider", nil, f)
    end
    if name then _G[name] = f end
    createdFrames[#createdFrames + 1] = f
    return f
end

local state = {
    bags = {},
    items = {},
    quests = {},
    npcs = {},
    objects = {},
    completed = {},
    questComplete = {},
    questObjectives = {},
    activeQuests = {},
    questLog = {},
    tooltipLines = {},
    deleted = {},
    said = {},
    cursor = nil,
}

_G.UIParent = makeFrame("Frame", "UIParent")
_G.Minimap = makeFrame("Frame", "Minimap")
_G.CreateFrame = makeFrame
_G.CreateFont = function(name)
    local f = makeRegion("Font")
    if name then _G[name] = f end
    return f
end
for _, fn in ipairs({ "GameFontHighlight", "GameFontHighlightSmall", "GameFontNormal", "GameFontNormalSmall", "GameFontDisable", "GameFontDisableSmall" }) do
    _G.CreateFont(fn)
end
_G.tinsert = table.insert
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
_G.UISpecialFrames = {}
_G.SlashCmdList = {}
_G.hooksecurefunc = function() end
_G.GetLocale = function() return "enUS" end
_G.GetTime = function() return 1000 end
_G.UnitLevel = function() return 60 end
_G.UnitClass = function() return "Warrior", "WARRIOR", 1 end
_G.UnitRace = function() return "Human", "Human", 1 end
_G.UnitFactionGroup = function() return "Alliance", "Alliance" end
_G.InCombatLockdown = function() return false end
_G.IsInInstance = function() return false, "none" end
_G.GetZoneText = function() return "Elwynn Forest" end
_G.GetRealZoneText = function() return "Elwynn Forest" end
_G.GetSubZoneText = function() return "" end
_G.GetBindLocation = function() return "Stormwind City" end
_G.GetNumQuestWatches = function() return 0 end
_G.NUM_BAG_SLOTS = 4
_G.Enum = {
    ItemClass = { Questitem = 12, Key = 13 },
}

_G.C_Timer = {
    After = function(_, fn) end,
    NewTicker = function(_, fn) return { Cancel = function() end } end,
}

_G.C_Map = {
    GetBestMapForUnit = function() return 1429 end,
    GetMapInfo = function(id) return { mapID = id, name = "Elwynn Forest" } end,
    GetAreaInfo = function(id)
        local areas = { [12] = "Elwynn Forest", [46] = "Burning Steppes", [1584] = "Blackrock Depths", [41] = "Deadwind Pass" }
        return areas[id]
    end,
}

_G.C_QuestLog = {
    GetNumQuestLogEntries = function() return #state.questLog, #state.questLog end,
    GetInfo = function(i) return state.questLog[i] end,
    IsQuestFlaggedCompleted = function(id) return state.completed[id] == true end,
    IsOnQuest = function(id) return state.activeQuests[id] == true end,
    IsComplete = function(id) return state.questComplete[id] == true end,
    GetQuestObjectives = function(id) return state.questObjectives[id] or {} end,
}

_G.GetQuestDifficultyColor = function(lvl)
    if lvl and lvl <= 50 then
        return { r = 0.5, g = 0.5, b = 0.5, font = "QuestDifficulty_Trivial" }
    end
    return { r = 1, g = 1, b = 0, font = "QuestDifficulty_Standard" }
end

_G.C_Container = {
    GetContainerNumSlots = function(bag) return #(state.bags[bag] or {}) end,
    GetContainerItemInfo = function(bag, slot)
        local item = state.bags[bag] and state.bags[bag][slot]
        if not item then return nil end
        return {
            itemID = item.id,
            stackCount = item.count or 1,
            hyperlink = item.link or ("|cffffffff|Hitem:" .. item.id .. "|h[" .. (item.name or "Item") .. "]|h|r"),
            iconFileID = 134400,
            isLocked = item.locked or false,
        }
    end,
    GetContainerItemQuestInfo = function(bag, slot)
        local item = state.bags[bag] and state.bags[bag][slot]
        if item and item.slotQuest then
            return { questID = item.slotQuest.id, isActive = item.slotQuest.active }
        end
        return {}
    end,
    PickupContainerItem = function(bag, slot)
        local item = state.bags[bag] and state.bags[bag][slot]
        if item then state.cursor = { kind = "item", id = item.id, bag = bag, slot = slot } end
    end,
}

_G.GetCursorInfo = function()
    if state.cursor then return state.cursor.kind, state.cursor.id end
    return nil
end
_G.CursorHasItem = function() return state.cursor ~= nil end
_G.ClearCursor = function() state.cursor = nil end
_G.DeleteCursorItem = function()
    if state.cursor then
        state.deleted[#state.deleted + 1] = state.cursor.id
        state.bags[state.cursor.bag][state.cursor.slot] = nil
        state.cursor = nil
    end
end

_G.GetItemSpell = function(id)
    local it = state.items[id]
    if it and it.spell then return it.spell, 1 end
    return nil
end

_G.C_Item = {
    GetItemInfoInstant = function(id)
        local it = state.items[id]
        if not it then return nil end
        return id, "Quest", "Quest", it.equipLoc or "INVTYPE_NON_EQUIP_IGNORE", 134400, it.classID or 12, 0
    end,
    GetItemInfo = function(id)
        local it = state.items[id]
        if not it then return nil end
        return it.name, "|Hitem:" .. id .. "|h[" .. it.name .. "]|h", 1, 1, 0, "Quest", "Quest",
            1, it.equipLoc or "INVTYPE_NON_EQUIP_IGNORE", 134400, it.sellPrice, it.classID or 12, 0, it.bindType
    end,
}

_G.GameTooltip = {
    SetOwner = function() state.tooltipLines = {} end,
    SetBagItem = function() end,
    AddLine = function(_, text) state.tooltipLines[#state.tooltipLines + 1] = tostring(text or "") end,
    Show = function() end,
    Hide = function() end,
}

_G.LibQuestieDB = {
    RequireContract = function() return true end,
    Enum = { raceMaskById = { [1] = 1 }, classMaskById = { [1] = 1 } },
    Quest = {
        Get = function(id, key) return state.quests[id] and state.quests[id][key] end,
        GetAllIds = function() return {} end,
    },
    Item = {
        Get = function(id, key) return state.items[id] and state.items[id][key] end,
    },
    Npc = {
        Get = function(id, key) return state.npcs[id] and state.npcs[id][key] end,
    },
    Object = {
        Get = function(id, key) return state.objects[id] and state.objects[id][key] end,
    },
    Support = {
        Get = function(name)
            if name == "ZoneDB" then
                return {
                    private = {
                        areaIdToUiMapId = { [12] = 1429 },
                        uiMapIdToAreaId = { [1429] = 12 },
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

-- Populate test data:
-- 1) Item 1001: Safe-to-delete quest drop from Kobold Vermin for done quest #7, 0c value
state.quests[7] = { name = "Kobold Camp Cleanup", zoneOrSort = 12 }
state.npcs[6] = { name = "Kobold Vermin" }
state.items[1001] = {
    name = "Kobold Candle", classID = 12, sellPrice = 0, bindType = 4,
    relatedQuests = { 7 }, npcDrops = { 6 },
}
state.completed[7] = true

-- 2) Item 1002: Quest item with vendor value (250c = 2s 50c) x2 -> 5s, from object Dusty Chest
state.quests[8] = { name = "Lost Necklace", zoneOrSort = 12 }
state.objects[50] = { name = "Dusty Chest" }
state.items[1002] = {
    name = "Tarnished Locket", classID = 12, sellPrice = 250, bindType = 1,
    relatedQuests = { 8 }, objectDrops = { 50 },
}
state.completed[8] = true

-- 3) Item 16309: Drakefire Amulet (protected key/attunement item!) even though quest is done
state.quests[6502] = { name = "Drakefire Amulet", zoneOrSort = 46 }
state.items[16309] = {
    name = "Drakefire Amulet", classID = 12, sellPrice = 0, bindType = 1,
    relatedQuests = { 6502 }, questRewards = { 6502 },
}
state.completed[6502] = true

-- 4) Item 1003: Used in follow-up quest #11 (nextQuestInChain of done quest #10) -> must be PROTECTED
state.quests[10] = { name = "Chain Part 1", zoneOrSort = 12, nextQuestInChain = 11 }
state.quests[11] = { name = "Chain Part 2", zoneOrSort = 12, sourceItemId = 1003 }
state.items[1003] = {
    name = "Encoded Orders", classID = 12, sellPrice = 0, bindType = 4,
    relatedQuests = { 10 },
}
state.completed[10] = true

-- 5) Item 1004: Quest reward item (non-key) from done quest -> shown unticked (reward protection)
state.quests[12] = { name = "Mayor's Token", zoneOrSort = 12 }
state.items[1004] = {
    name = "Marshal's Badge", classID = 12, sellPrice = 0, bindType = 1,
    relatedQuests = { 12 }, questRewards = { 12 },
}
state.completed[12] = true

-- 6) Item 1005: Unbound/tradeable quest item -> shown unticked
state.quests[13] = { name = "A Dusty Tome", zoneOrSort = 12 }
state.items[1005] = {
    name = "A Dusty Tome", classID = 12, sellPrice = 0, bindType = 0,
    relatedQuests = { 13 }, vendors = { 7 },
}
state.npcs[7] = { name = "Quartermaster" }
state.completed[13] = true

-- 7) Item 1006: Equippable quest item -> protected
state.items[1006] = {
    name = "Quest Trinket", classID = 12, sellPrice = 0, bindType = 1, equipLoc = "INVTYPE_TRINKET",
    relatedQuests = { 12 },
}

-- 8) Item 29905: Kael's Vial Remnant (Hyjal attunement) -> protected
state.items[29905] = {
    name = "Kael's Vial Remnant", classID = 12, sellPrice = 0, bindType = 1,
    relatedQuests = { 12 },
}

-- 9) Item 99998: Custom attunement item with OnUse spell -> dynamically protected
state.items[99998] = {
    name = "Sunwell Attunement Medallion", classID = 12, sellPrice = 0, bindType = 1,
    relatedQuests = { 12 }, spell = "Open Portal",
}

-- 10) Item 99999: Generic "Crypt Key" quest drop -> never auto-ticked
state.items[99999] = {
    name = "Crypt Key", classID = 12, sellPrice = 0, bindType = 4,
    relatedQuests = { 12 },
}

state.bags[0] = {
    { id = 1001, count = 3 },
    { id = 1002, count = 2 },
    { id = 16309, count = 1 },
    { id = 1003, count = 1 },
    { id = 1004, count = 1 },
    { id = 1005, count = 1 },
    { id = 1006, count = 1 },
    { id = 29905, count = 1 },
    { id = 99998, count = 1 },
    { id = 99999, count = 1 },
}

local candidates = ns.QT_CleanupCandidates()
local byId = {}
for _, c in ipairs(candidates) do byId[c.id] = c end

check(byId[16309] == nil, "Protected key/attunement item (Drakefire Amulet) is excluded from cleanup")
check(byId[29905] == nil, "Protected attunement item (Kael's Vial Remnant) is excluded from cleanup")
check(byId[99998] == nil, "Custom attunement item with OnUse spell is dynamically excluded from cleanup")
check(byId[99999] ~= nil and byId[99999].checked == false and byId[99999].sure == false, "Generic key-named drop is never auto-ticked")
check(byId[1003] == nil, "Item needed for follow-up quest in chain (nextQuestInChain) is excluded")
check(byId[1006] == nil, "Equippable item is excluded from cleanup")

check(byId[1001] ~= nil, "Done quest item (Kobold Candle) is listed")
check(byId[1001].sure == true and byId[1001].checked == true, "Done 0c bound quest item is auto-ticked")
check(byId[1001].questSummary:find("Kobold Camp Cleanup", 1, true) ~= nil, "Shows quest name in questSummary")
check(byId[1001].questSummary:find("Elwynn Forest", 1, true) ~= nil, "Shows zone name in questSummary")
check(byId[1001].shortSource:find("Kobold Vermin", 1, true) ~= nil, "Shows NPC drop source in shortSource")

check(byId[1002] ~= nil, "Quest item with vendor value is listed")
check(byId[1002].sure == false and byId[1002].checked == false, "Item with vendor value is NOT auto-ticked")
check(byId[1002].valueText == "5s", "Stack vendor value formatted accurately (250c * 2 = 5s)")
check(byId[1002].shortSource:find("Dusty Chest", 1, true) ~= nil, "Shows object drop source")

check(byId[1004] ~= nil and byId[1004].checked == false, "Quest reward item is NOT auto-ticked")
check(byId[1005] ~= nil and byId[1005].checked == false, "Unbound/tradeable item is NOT auto-ticked")
check(byId[1005].shortSource:find("Quartermaster", 1, true) ~= nil, "Shows vendor source")

-- QuestTrackerProAPI.IsObsoleteQuestItem gives the same answer as the window's ticked ("safe to delete") rows.
local api = _G.QuestTrackerProAPI
check(type(api.IsObsoleteQuestItem) == "function" and type(api.OpenCleanup) == "function",
    "API publishes IsObsoleteQuestItem and OpenCleanup")
for _, slot in ipairs(state.bags[0]) do
    local c = byId[slot.id]
    local expected = (c ~= nil and c.checked == true)
    check(api.IsObsoleteQuestItem(slot.id) == expected,
        "IsObsoleteQuestItem(" .. slot.id .. ") matches the clean-up window (" .. tostring(expected) .. ")")
end
check(api.IsObsoleteQuestItem(1001) == true, "IsObsoleteQuestItem: the done quest's item is obsolete")
check(api.IsObsoleteQuestItem(1002) == false, "IsObsoleteQuestItem: an item with vendor value is not")
check(api.IsObsoleteQuestItem(424242) == false, "IsObsoleteQuestItem: an unknown item is not")
check(api.IsObsoleteQuestItem("x") == false and api.IsObsoleteQuestItem(nil) == false,
    "IsObsoleteQuestItem: bad input is not")
-- An item the slot says starts a quest the player is on: kept by the window, so not obsolete either.
state.bags[0][1].slotQuest = { id = 7, active = true }
check(api.IsObsoleteQuestItem(1001) == false, "IsObsoleteQuestItem: an item whose quest is active is not obsolete")
state.bags[0][1].slotQuest = nil
check(api.IsObsoleteQuestItem(1001) == true, "IsObsoleteQuestItem: obsolete again without the active quest")

-- Monra Bag System asks IsObsoleteQuestItem for every slot it draws: the bags and the quest log are read once per
-- frame (and again after a change), and items that are not quest items need no scan at all.
local function fire(ev, ...)
    for _, f in ipairs(eventFrames[ev] or {}) do f:FireScript("OnEvent", ev, ...) end
end
state.items[2001] = { name = "Linen Cloth", classID = 7, sellPrice = 10, bindType = 0 }
local slotReads, logReads = 0, 0
local realSlotInfo, realLogInfo = _G.C_Container.GetContainerItemInfo, _G.C_QuestLog.GetInfo
_G.C_Container.GetContainerItemInfo = function(...) slotReads = slotReads + 1; return realSlotInfo(...) end
_G.C_QuestLog.GetInfo = function(...) logReads = logReads + 1; return realLogInfo(...) end
state.quests[99] = { name = "Candle Collector", zoneOrSort = 12, requiredSourceItems = { 1001 } }
state.questLog = { { questID = 99, title = "Candle Collector", isHeader = false } }
fire("BAG_UPDATE_DELAYED")
slotReads, logReads = 0, 0
check(api.IsObsoleteQuestItem(2001) == false and slotReads == 0 and logReads == 0,
    "IsObsoleteQuestItem: a non-quest item is answered without reading the bags or the quest log")
for _, slot in ipairs(state.bags[0]) do
    local c = byId[slot.id]
    if slot.id ~= 1001 then
        check(api.IsObsoleteQuestItem(slot.id) == (c ~= nil and c.checked == true),
            "IsObsoleteQuestItem(" .. slot.id .. ") with the shared reads: same answer as the window")
    end
end
check(api.IsObsoleteQuestItem(1001) == false, "IsObsoleteQuestItem: an item a quest in the log needs is not obsolete")
check(slotReads == #state.bags[0], "IsObsoleteQuestItem: the bags are read once for every item asked in a frame ("
    .. slotReads .. " slot reads)")
check(logReads == 1, "IsObsoleteQuestItem: the quest log is read once for every item asked in a frame ("
    .. logReads .. " reads)")
-- The quest leaves the log: QUEST_LOG_UPDATE makes the next answer read it again.
state.questLog = {}
fire("QUEST_LOG_UPDATE")
check(api.IsObsoleteQuestItem(1001) == true, "IsObsoleteQuestItem: obsolete again after QUEST_LOG_UPDATE")
-- A new frame reads everything again even without an event.
state.questLog = { { questID = 99, title = "Candle Collector", isHeader = false } }
_G.GetTime = function() return 1001 end
check(api.IsObsoleteQuestItem(1001) == false, "IsObsoleteQuestItem: a new frame sees the quest log change")
state.questLog = {}
_G.GetTime = function() return 1002 end
check(api.IsObsoleteQuestItem(1001) == true, "IsObsoleteQuestItem: and back on the next frame")
-- The item moves to a slot whose quest the player is on: BAG_UPDATE_DELAYED reads the slots again.
local moved = state.bags[0][1]
state.bags[0][1] = { id = 2001, count = 1 }
state.bags[0][11] = { id = 1001, count = 3, slotQuest = { id = 7, active = true } }
fire("BAG_UPDATE_DELAYED")
check(api.IsObsoleteQuestItem(1001) == false, "IsObsoleteQuestItem: follows the item to its new slot after BAG_UPDATE_DELAYED")
state.bags[0][1], state.bags[0][11] = moved, nil
fire("BAG_UPDATE_DELAYED")
check(api.IsObsoleteQuestItem(1001) == true, "IsObsoleteQuestItem: and back to the first slot")
_G.C_Container.GetContainerItemInfo, _G.C_QuestLog.GetInfo = realSlotInfo, realLogInfo
_G.GetTime = function() return 1000 end

-- QuestTrackerProAPI.OpenCleanup opens the same window as /qb clean.
api.OpenCleanup()
local cfApi = _G["QuestTrackerProCleanupFrame"]
check(cfApi ~= nil and cfApi:IsShown(), "OpenCleanup opens QuestTrackerProCleanupFrame")
if cfApi then cfApi:Hide() end

-- Test /qb clean opens CleanupFrame and renders row details + tooltip
_G.SlashCmdList.QUESTTRACKERPRO("clean")
local cf = _G["QuestTrackerProCleanupFrame"]
check(cf ~= nil and cf:IsShown(), "/qb clean opens QuestTrackerProCleanupFrame")

-- Test /qb toggle and /qb why
local okToggle = pcall(_G.SlashCmdList.QUESTTRACKERPRO, "toggle")
local okWhy = pcall(_G.SlashCmdList.QUESTTRACKERPRO, "why")
check(okToggle, "/qb toggle executes without error")
check(okWhy, "/qb why executes without error")

-- Test OnEnter tooltip on first row populates quests, source, and value
local firstRow
for _, f in ipairs(createdFrames) do
    if f.entry and f.entry.id == 1001 then
        firstRow = f
        break
    end
end
check(firstRow ~= nil, "Cleanup row created for Kobold Candle")
if firstRow then
    check(firstRow.quest:GetText():find("Kobold Camp Cleanup", 1, true) ~= nil, "Row quest label displays quest name")
    check(firstRow.reason:GetText():find("Kobold Vermin", 1, true) ~= nil, "Row reason displays source")
    firstRow:FireScript("OnEnter")
    local joined = table.concat(state.tooltipLines, "\n")
    check(joined:find("Kobold Camp Cleanup", 1, true) ~= nil, "Tooltip includes quest name")
    check(joined:find("Kobold Vermin", 1, true) ~= nil, "Tooltip includes drop source")
    check(joined:find("No vendor value", 1, true) ~= nil, "Tooltip includes vendor value")
end

-- Test Gray quests tab ("sprzatanie swiata"): only incomplete gray quests
state.quests[201] = { name = "Old Elwynn Task", zoneOrSort = 12, questLevel = 8 }
state.quests[202] = { name = "Finished Gray Quest", zoneOrSort = 12, questLevel = 10 }
state.quests[203] = { name = "Current Level Quest", zoneOrSort = 12, questLevel = 58 }
state.quests[204] = { name = "Low Dungeon Quest", zoneOrSort = 12, questLevel = 20 }
state.questComplete[202] = true
state.questObjectives[201] = {
    { finished = true },
    { finished = false },
}
state.questLog = {
    { questID = 201, title = "Old Elwynn Task", level = 8, isHeader = false },
    { questID = 202, title = "Finished Gray Quest", level = 10, isHeader = false, isComplete = true },
    { questID = 203, title = "Current Level Quest", level = 58, isHeader = false },
    { questID = 204, title = "Low Dungeon Quest", level = 20, isHeader = false, suggestedGroup = 5 },
}

local gray = ns.QT_GrayQuests()
local grayById = {}
for _, g in ipairs(gray) do grayById[g.id] = g end
check(grayById[201] ~= nil, "Incomplete gray quest is listed")
check(grayById[201].checked == true and grayById[201].sure == true, "Incomplete outdoor gray quest is auto-ticked")
check(grayById[201].progText:find("1/2", 1, true) ~= nil, "Shows objective progress for gray quest")
check(grayById[202] == nil, "Completed gray quest is excluded")
check(grayById[203] == nil, "Non-gray current level quest is excluded")
check(grayById[204] ~= nil and grayById[204].checked == false, "Group/dungeon gray quest is listed unticked")

if cf and cf.tabQuests then
    cf.tabQuests:FireScript("OnClick")
    check(cf.delete:GetText():find("1", 1, true) ~= nil, "Switching to Gray quests tab updates action button count")
    check(cf.tabQuests:GetText():find("(2)", 1, true) ~= nil, "Gray quests tab shows count badge")
    if cf.toggleAll then
        cf.toggleAll:FireScript("OnClick")
        check(cf.delete:GetText():find("2", 1, true) ~= nil, "All button ticks all gray quests")
        cf.toggleAll:FireScript("OnClick")
        check(cf.delete:GetText():find("0", 1, true) ~= nil, "None button unticks all gray quests")
    end
end

-- An item in the bags that starts a quest not taken yet is listed as a starter; on the quest, it is not.
state.bags = { [0] = { { id = 3001, slotQuest = { id = 555, active = false } } } }
state.items[3001] = { name = "Torn Note", classID = 12, sellPrice = 0, bindType = 1 }
state.quests[555] = { name = "A Torn Note" }
state.questLog, state.activeQuests = {}, {}
local starters = ns.TrackerShare.C.bagStarters()
check(#starters == 1 and starters[1].questID == 555 and starters[1].itemID == 3001, "a quest starter in the bags")
state.activeQuests[555] = true
check(#ns.TrackerShare.C.bagStarters() == 0, "no starter once the quest is taken")

print(("Cleanup Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
