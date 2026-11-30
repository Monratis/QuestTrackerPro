-- Better Quest Tracker: shared pieces - saved settings (with one-time migration from MonraUtilitiesDB),
-- money text, UI helpers and the options window.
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
    print("|cff66ccff" .. L.TITLE .. ":|r " .. msg)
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
    local fresh = _G.BetterQuestTrackerDB == nil
    BetterQuestTrackerDB = BetterQuestTrackerDB or {}
    local db = BetterQuestTrackerDB
    -- One-time migration from the old combined MonraUtilitiesDB when upgrading.
    local old = fresh and _G.MonraUtilitiesDB
    if type(old) == "table" then
        if db.quests == nil and type(old.quests) == "table" then db.quests = copyTable(old.quests) end
        if db.bank == nil and type(old.bank) == "table" then db.bank = copyTable(old.bank) end
        if db.conflicts == nil and type(old.conflicts) == "table" then db.conflicts = copyTable(old.conflicts) end
        if db.windowPos == nil and type(old.windowPos) == "table" then db.windowPos = copyTable(old.windowPos) end
    end
    local q = db.quests or {}
    if q.enabled == nil then q.enabled = true end
    if q.itemButton == nil then q.itemButton = true end
    if q.itemAlert == nil then q.itemAlert = true end
    if q.hintsEverywhere == nil then q.hintsEverywhere = false end
    if q.reminders == nil then q.reminders = true end
    if q.lootToast == nil then q.lootToast = true end
    if q.turnInAdvice == nil then q.turnInAdvice = true end
    if q.hideBlizzMsgs == nil then q.hideBlizzMsgs = true end
    if q.partyProgress == nil then q.partyProgress = true end
    if q.questTooltips == nil then q.questTooltips = true end
    if q.questLinks == nil then q.questLinks = true end
    if q.mapAreas == nil then q.mapAreas = true end
    q.fontSize = q.fontSize or 13
    q.closed = q.closed or {}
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
    return cb
end

function ns.MakeButton(parent, text, width)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width or 100, 22)
    b:SetText(text)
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
    local f = CreateFrame("Frame", "BetterQuestTrackerOptionsFrame", UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(WIDTH, HEIGHT)
    local pos = ns.db.windowPos
    if pos then
        f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        f:SetPoint("CENTER")
    end
    f:SetFrameStrata("HIGH")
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
    tinsert(UISpecialFrames, "BetterQuestTrackerOptionsFrame")

    local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    title:SetPoint("TOP", 8, -5)
    title:SetText(L.TITLE)
    local logo = f:CreateTexture(nil, "ARTWORK")
    logo:SetSize(16, 16)
    logo:SetPoint("RIGHT", title, "LEFT", -6, 0)
    logo:SetTexture("Interface\\AddOns\\BetterQuestTracker\\Logo.tga")

    local page = CreateFrame("Frame", nil, f)
    page:SetPoint("TOPLEFT", 0, -28)
    page:SetPoint("BOTTOMRIGHT", 0, 0)
    if settingsSpec and settingsSpec.build then
        settingsSpec.build(page)
    end
    optionsWindow = f
end

function ns.OpenWindow()
    if not optionsWindow then createOptionsWindow() end
    optionsWindow:SetShown(not optionsWindow:IsShown())
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(_, _, arg1)
    if arg1 == ns.ADDON then ns.InitDB() end
end)
