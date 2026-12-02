-- Quest Tracker Pro: shared pieces - saved settings (with one-time migration from BetterQuestTrackerDB or
-- MonraUtilitiesDB), money text, UI helpers and the options window.
local ADDON, ns = ...
local L = ns.L

ns.ADDON = ADDON

local settingsSpec
local optionsWindow

-- Registers the settings page builder; Core.lua creates the options window around it on demand.
function ns.AddPage(spec)
    settingsSpec = spec
end

function ns.say(msg)
    print("|cff66ccffQTP:|r " .. msg)
end

local function copyTable(src)
    if type(src) ~= "table" then return src end
    local out = {}
    for k, v in pairs(src) do
        out[k] = type(v) == "table" and copyTable(v) or v
    end
    return out
end

-- Safe to call more than once; every module that needs the settings calls it on ADDON_LOADED.
function ns.InitDB()
    if ns.db then return ns.db end
    local fresh = _G.QuestTrackerProDB == nil
    QuestTrackerProDB = QuestTrackerProDB or {}
    local db = QuestTrackerProDB
    -- One-time migration from BetterQuestTrackerDB or the old combined MonraUtilitiesDB when upgrading.
    local old = fresh and (_G.BetterQuestTrackerDB or _G.MonraUtilitiesDB)
    if type(old) == "table" then
        if db.quests == nil and type(old.quests) == "table" then db.quests = copyTable(old.quests) end
        if db.bank == nil and type(old.bank) == "table" then db.bank = copyTable(old.bank) end
        if db.conflicts == nil and type(old.conflicts) == "table" then db.conflicts = copyTable(old.conflicts) end
        if db.windowPos == nil and type(old.windowPos) == "table" then db.windowPos = copyTable(old.windowPos) end
    end
    -- The setup guide (Setup.lua) is for new players: a character that already had settings (or brought them over
    -- from the old addons) set things up already and can open it with /qtp setup. Stays false until the guide was
    -- really shown and closed.
    if type(db.setupDone) ~= "boolean" then
        db.setupDone = not (fresh and type(old) ~= "table")
    end
    db.minimapAngle = db.minimapAngle or 235
    local q = db.quests or {}
    if q.enabled == nil then q.enabled = true end
    if q.itemButton == nil then q.itemButton = true end
    if q.itemAlert == nil then q.itemAlert = true end
    if q.hintsEverywhere == nil then q.hintsEverywhere = false end
    if q.dropRates == nil then q.dropRates = true end
    if q.reminders == nil then q.reminders = true end
    if q.lootToast == nil then q.lootToast = true end
    if q.shopHighlight == nil then q.shopHighlight = true end
    if q.shopAutoBuy == nil then q.shopAutoBuy = false end
    if q.autoRepair == nil then q.autoRepair = true end
    if q.autoSellJunk == nil then q.autoSellJunk = true end
    if q.turnInAdvice == nil then q.turnInAdvice = true end
    if q.hideBlizzMsgs == nil then q.hideBlizzMsgs = true end
    if q.partyProgress == nil then q.partyProgress = true end
    if q.partyMap == nil then q.partyMap = true end
    if q.partyMapMinimap == nil then q.partyMapMinimap = true end
    if q.questTooltips == nil then q.questTooltips = true end
    if q.questLinks == nil then q.questLinks = true end
    if q.mapAreas == nil then q.mapAreas = true end
    if q.questGivers == nil then q.questGivers = true end
    if q.questGiversMinimap == nil then q.questGiversMinimap = true end
    if q.questGiversLow == nil then q.questGiversLow = false end
    if q.questGiversRepeat == nil then q.questGiversRepeat = true end
    if q.questGiversProf == nil then q.questGiversProf = true end
    if q.questGiversHigh == nil then q.questGiversHigh = false end
    if q.escortAlert == nil then q.escortAlert = true end
    if q.rareAlert == nil then q.rareAlert = true end
    if q.autoShareDungeon == nil then q.autoShareDungeon = true end
    if q.wwtIntegration == nil then q.wwtIntegration = true end
    if q.plater == nil then q.plater = true end
    if q.easyTank == nil then q.easyTank = true end
    -- EasyTank became on by default: switch it on once for characters that only ever had the old default (off).
    if not q.easyTankDefaultOn then
        q.easyTankDefaultOn = true
        q.easyTank = true
    end
    if q.easyTankGPS == nil then q.easyTankGPS = true end
    if q.easyTankOpenMap == nil then q.easyTankOpenMap = true end
    if q.theme == nil then q.theme = "auto" end
    if q.themeAccentMode == nil then q.themeAccentMode = "theme" end
    if q.themeBorder == nil then q.themeBorder = "theme" end
    if q.themeFont == nil then q.themeFont = "theme" end
    if q.themeOutline == nil then q.themeOutline = "theme" end
    q.fontSize = q.fontSize or 13
    q.closed = q.closed or {}
    if q.groupDungeons == nil then q.groupDungeons = true end
    if type(q.sectionHidden) ~= "table" then q.sectionHidden = {} end
    db.quests = q
    ns.db = db
    return db
end

-- Copper as gold / silver / copper with the game's coin icons.
function ns.FormatMoney(copper)
    copper = math.floor(copper or 0)
    local coins = (C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString) or GetCoinTextureString
    if coins then
        local ok, text = pcall(coins, copper)
        if ok and type(text) == "string" then return text end
    end
    local gold, silver, rest = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local parts = {}
    if gold > 0 then parts[#parts + 1] = gold .. "g" end
    if silver > 0 then parts[#parts + 1] = silver .. "s" end
    if rest > 0 or #parts == 0 then parts[#parts + 1] = rest .. "c" end
    return table.concat(parts, " ")
end

---------------------------------------------------------------------------
-- Drop chances: QuestieDB ships Wowhead and private-server (cmangos) drop rates for quest items plus manual
-- corrections. Questie's own DropDB is reused once it has decoded them; without Questie the tables are decoded
-- here, once, on first use (ns.WarmDropRates does it at a quiet moment).
---------------------------------------------------------------------------

local dropTables -- false: not available; table: { wowhead, pserver, corrections, keys }
local qdbCached  -- false: not available; table: Questie DropDB module

local function decodeDrops(text)
    if type(text) == "table" then return text end
    if type(text) ~= "string" then return nil end
    local chunk = (loadstring or load)(text)
    if not chunk then return nil end
    local ok, t = pcall(chunk)
    return ok and type(t) == "table" and t or nil
end

local function loadDropTables()
    local lib = _G.LibQuestieDB
    local support = type(lib) == "table" and lib.Support
    if not (support and support.Get) then return false end
    local src = support.Get("QuestieClassicItemDrops")
    if type(src) ~= "table" then
        for _, m in pairs(support.GetAll and support.GetAll() or {}) do
            if type(m) == "table" and m.wowheadData then
                src = m
                break
            end
        end
    end
    if type(src) ~= "table" then return false end
    local corr = support.Get("QuestieItemDropCorrections")
    local keys = (lib.Enum and lib.Enum.dropCorrectionKeys) or { WOWHEAD = -1, PSERVER = -2 }
    return {
        wowhead = decodeDrops(src.wowheadData) or {},
        pserver = decodeDrops(src.cmangosData or src.mangos3Data) or {},
        corrections = type(corr) == "table" and type(corr.Era) == "table" and corr.Era or {},
        keys = keys,
    }
end

local function questieDropDB()
    if qdbCached ~= nil then return qdbCached or nil end
    local loader = _G.QuestieLoader
    if type(loader) ~= "table" or type(loader.ImportModule) ~= "function" then return nil end
    local ok, db = pcall(loader.ImportModule, loader, "DropDB")
    if ok and type(db) == "table" and db.tableWowhead and type(db.GetItemDroprate) == "function" then
        qdbCached = db
        return db
    end
    return nil
end

-- Chance (0-100) that the NPC drops the item, or nil when unknown. Manual corrections > private server > Wowhead,
-- the same order Questie uses.
function ns.DropRate(itemID, npcID)
    if not itemID or not npcID then return nil end
    local qdb = dropTables == nil and questieDropDB()
    if qdb then
        local ok, r = pcall(qdb.GetItemDroprate, itemID, npcID)
        if ok and type(r) == "table" and type(r[1]) == "number" then return r[1] end
        if ok then return nil end
    end
    if dropTables == nil then dropTables = loadDropTables() end
    if not dropTables then return nil end
    local d = dropTables
    local c = d.corrections[itemID] and d.corrections[itemID][npcID]
    if c then
        if c >= 0 then return c end
        if c == d.keys.WOWHEAD and d.wowhead[itemID] and d.wowhead[itemID][npcID] then return d.wowhead[itemID][npcID] end
        if c == d.keys.PSERVER and d.pserver[itemID] and d.pserver[itemID][npcID] then return d.pserver[itemID][npcID] end
    end
    local p = d.pserver[itemID] and d.pserver[itemID][npcID]
    if p then return math.abs(p) end
    local w = d.wowhead[itemID] and d.wowhead[itemID][npcID]
    return w and math.abs(w) or nil
end

-- Decodes the tables now (out of combat) unless Questie already has them, so the first tooltip does not hitch.
function ns.WarmDropRates()
    if dropTables ~= nil or questieDropDB() then return end
    if InCombatLockdown and InCombatLockdown() then return end
    dropTables = loadDropTables()
end

-- "34%", "4.5%", "0.25%"
function ns.FormatDropRate(rate)
    if type(rate) ~= "number" then return nil end
    if rate >= 10 then return ("%.0f%%"):format(rate) end
    if rate >= 2 then return ("%.1f%%"):format(rate) end
    if rate >= 0.01 then return ("%.2f%%"):format(rate) end
    return "<0.01%"
end

---------------------------------------------------------------------------
-- Small UI helpers
---------------------------------------------------------------------------

function ns.MakeCheck(parent, x, y, text, onClick)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    cb:SetPoint("TOPLEFT", x, y)
    cb.label = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    cb.label:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    cb.label:SetText(text)
    cb:SetScript("OnClick", onClick)
    if ns.Theme and ns.Theme.SkinCheck then ns.Theme.SkinCheck(cb) end
    return cb
end

function ns.MakeButton(parent, text, width)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width or 100, 22)
    b:SetText(text)
    if ns.Theme and ns.Theme.SkinButton then ns.Theme.SkinButton(b) end
    return b
end

function ns.HideTooltip()
    GameTooltip:Hide()
end

---------------------------------------------------------------------------
-- Options window
---------------------------------------------------------------------------

local WIDTH, HEIGHT = 420, 488

local function createOptionsWindow()
    ns.InitDB()
    local f = CreateFrame("Frame", "QuestTrackerProOptionsFrame", UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(WIDTH, HEIGHT)
    local pos = ns.db.windowPos
    if pos then
        f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        f:SetPoint("CENTER")
    end
    f:SetFrameStrata("DIALOG")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relativePoint, x, y = self:GetPoint()
        ns.db.windowPos = { point, relativePoint, x, y }
    end)
    f:Hide()
    tinsert(UISpecialFrames, "QuestTrackerProOptionsFrame")

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    title:SetPoint("TOP", 8, -5)
    title:SetText(L.TITLE)
    local logo = f:CreateTexture(nil, "ARTWORK")
    logo:SetSize(16, 16)
    logo:SetPoint("RIGHT", title, "LEFT", -6, 0)
    logo:SetTexture("Interface\\AddOns\\QuestTrackerPro\\Logo.tga")

    local page = CreateFrame("Frame", nil, f)
    page:SetPoint("TOPLEFT", 0, -28)
    page:SetPoint("BOTTOMRIGHT", 0, 0)
    if settingsSpec and settingsSpec.build then
        settingsSpec.build(page)
    end
    if ns.Theme and ns.Theme.RegisterDialog then
        ns.Theme.RegisterDialog(f, { close = f.CloseButton, inset = f.Inset })
    end
    optionsWindow = f
end

-- The look editor (theme cards with their preview); with no settings panel in the game, every setting.
function ns.OpenLookWindow()
    if not optionsWindow then createOptionsWindow() end
    local show = not optionsWindow:IsShown()
    optionsWindow:SetShown(show)
    if show and optionsWindow.Raise then optionsWindow:Raise() end
end

-- /qtp and the minimap button: the game's settings panel (Panel.lua), else our own window.
function ns.OpenWindow()
    if ns.OpenPanel and ns.OpenPanel() then return end
    ns.OpenLookWindow()
end

---------------------------------------------------------------------------
-- Minimap button
---------------------------------------------------------------------------

local ICON = "Interface\\AddOns\\QuestTrackerPro\\Logo.tga"
local atan2 = math.atan2 or math.atan
local minimapButton

local function placeMinimapButton()
    local a = math.rad(ns.db.minimapAngle or 235)
    local r = Minimap:GetWidth() / 2 + 5
    minimapButton:ClearAllPoints()
    minimapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
end

local function dragMinimapButton()
    local mx, my = Minimap:GetCenter()
    local scale = Minimap:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    ns.db.minimapAngle = math.deg(atan2(cy / scale - my, cx / scale - mx))
    placeMinimapButton()
end

local function createMinimapButton()
    local b = CreateFrame("Button", "QuestTrackerProMinimapButton", Minimap)
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(20, 20)
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetPoint("TOPLEFT", 7, -5)

    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(18, 18)
    b.icon:SetPoint("TOPLEFT", 7, -6)
    b.icon:SetTexture(ICON)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetPoint("TOPLEFT")

    b:SetScript("OnClick", function(_, mouse)
        if mouse == "RightButton" then
            if ns.ToggleTracker then ns.ToggleTracker() end
        else
            ns.OpenWindow()
        end
    end)
    b:SetScript("OnDragStart", function(self) self:SetScript("OnUpdate", dragMinimapButton) end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText(L.TITLE)
        GameTooltip:AddLine(L.QT_TITLE .. ": " .. (ns.db.quests.enabled and L.STATE_ON or L.STATE_OFF))
        GameTooltip:AddLine(L.MM_LEFT, 1, 1, 1)
        GameTooltip:AddLine(L.MM_RIGHT, 1, 1, 1)
        GameTooltip:AddLine(L.MM_DRAG, 1, 1, 1)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", ns.HideTooltip)

    minimapButton = b
    placeMinimapButton()
end

local function registerBlizzardOptions()
    local panel = CreateFrame("Frame", "QuestTrackerProBlizzOptionsPanel")
    panel.name = L.TITLE

    local logo = panel:CreateTexture(nil, "ARTWORK")
    logo:SetSize(24, 24)
    logo:SetPoint("TOPLEFT", 16, -12)
    logo:SetTexture(ICON)

    local header = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    header:SetPoint("LEFT", logo, "RIGHT", 8, 0)
    header:SetText(L.TITLE)

    local body = CreateFrame("Frame", nil, panel)
    body:SetPoint("TOPLEFT", 8, -44)
    body:SetPoint("BOTTOMRIGHT", -8, 8)
    if settingsSpec and settingsSpec.build then
        settingsSpec.build(body, 540)
    end

    if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
        local category = Settings.RegisterCanvasLayoutCategory(panel, L.TITLE)
        Settings.RegisterAddOnCategory(category)
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(panel)
    end
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == ns.ADDON then ns.InitDB() end
    elseif event == "PLAYER_LOGIN" then
        ns.InitDB()
        if ns.Theme and ns.Theme.HookExternalEvents then ns.Theme.HookExternalEvents() end
        createMinimapButton()
        -- The game's settings panel (Panel.lua), like Who Won That's; our window on a client without it.
        if not (ns.RegisterPanel and ns.RegisterPanel()) then registerBlizzardOptions() end
        if not ns.db.setupDone and ns.ShowSetupSoon then
            ns.ShowSetupSoon() -- first use: the setup guide
        end
    end
end)
