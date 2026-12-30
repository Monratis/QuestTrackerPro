-- Quest Tracker Pro: shared pieces - saved settings, money text, UI helpers and the options window.
local ADDON, ns = ...
local L = ns.L

ns.ADDON = ADDON

-- QuestieDB, asked for once by name and contract (6); every file reads it from ns. Nil when QuestieDB refuses the
-- contract (it tells the player why itself). Before 1.1.12 there is only the global.
if GetLibQuestieDB then
    ns.LibQuestieDB, ns.LibQuestieDBError = GetLibQuestieDB(6, ADDON)
else
    ns.LibQuestieDB = _G.LibQuestieDB
end

-- /qb perf: the profiler of Monra - Libraries (MonraPerf.lua; none in a version before 1.4.1.25).
ns.Perf = MonraPerf and MonraPerf.New({
    addon = ADDON, title = "Monra - Quest Buddy", tag = "QTP", command = "/qb perf", marks = "render/",
    note = "(in all counts each moment once: route, footer, card/... are inside render, arrow repath/next step inside arrow)",
    show = function(title, text) if ns.ShowText then ns.ShowText(title, text) end end,
})
-- fn, measured by /qb perf under key while it runs.
function ns.Measured(key, fn)
    return ns.Perf and ns.Perf.wrap(key, fn) or fn
end

-- QuestieDB quest data that WoW Forever changed: questID -> key -> fix(value), applied by every QuestieDB reader.
-- Swaps one item objective for another (keeps the count and the rest of the entry).
local function swapItem(from, to)
    return function(o)
        if type(o) ~= "table" or type(o[3]) ~= "table" then return o end
        local copy, items = {}, {}
        for k, v in pairs(o) do copy[k] = v end
        for i, e in ipairs(o[3]) do
            if type(e) == "table" and e[1] == from then
                local n = {}
                for k, v in pairs(e) do n[k] = v end
                n[1] = to
                e = n
            end
            items[i] = e
        end
        copy[3] = items
        return copy
    end
end

-- Replaces a text in every line of a text field (objectivesText: a list of lines).
local function swapText(from, to)
    return function(t)
        if type(t) ~= "table" then return t end
        local copy = {}
        for i, line in ipairs(t) do
            copy[i] = type(line) == "string" and line:gsub(from, to) or line
        end
        return copy
    end
end

local QUEST_FIXES = {
    -- Three Kings of Flame: Forever asks for the Ash of Asharell (Executor Asharell, Burning Steppes), not the
    -- Cinder of Cynders.
    [8961] = {
        objectives = swapItem(21989, 279415),
        objectivesText = swapText("Cinder of Cynders", "Ash of Asharell"),
    },
}

-- Forever quests QuestieDB does not have at all: each field from the quest `base`, or from the quest named for that
-- field, or the value given.
local QUEST_FILL = {
    -- Anthion's Parting Words, Alliance warlock: the Alliance quest (Deliana) with the warlock's Tier 0 pieces.
    [84185] = {
        base = 84181, objectives = 84193, requiredClasses = 84193,
        objectivesText = {
            "Return to Deliana in Ironforge with a set of Dreadmist Sandals, Dreadmist Leggings and Dreadmist Mantle.",
        },
    },
}
ns.ExtraQuestIDs = { 84185 }

-- Quest givers and turn-ins QuestieDB lacks, as Wowhead's WoW Forever pages list them (NPCs the database has
-- spawns for): questID -> startedBy / finishedBy, used only while the database names nobody.
local QUEST_PEOPLE = {
    [8152] = { finishedBy = { { 16284 } } },          -- Rapid Escape: Argent Medic
    [93226] = { startedBy = { { 5396 } } },           -- Buying Friendship: Magram: Captain Pentigast
    [96265] = { startedBy = { { 268606 } }, finishedBy = { { 268606 } } }, -- Secret of the Barrow Deeps: Thera Duskwhisper
    [96266] = { startedBy = { { 268606 } }, finishedBy = { { 268606 } } },
    [96344] = { startedBy = { { 264797 } }, finishedBy = { { 264797 } } }, -- Friendly Advice: Aisarra Nightmeadow
    [96351] = { startedBy = { { 255151 } }, finishedBy = { { 264797 } } }, -- Skill Issue: Rhylin Stonethorn -> Aisarra
    [96404] = { startedBy = { { 264797 } }, finishedBy = { { 264797 } } }, -- A Useful Concoction
    [98913] = { startedBy = { { 263569 } }, finishedBy = { { 263569 } } }, -- Theramore Basic Care Package: Bryanna Embreeze
    [98915] = { startedBy = { { 263569 } }, finishedBy = { { 263569 } } }, -- Theramore Advanced Care Package
    [98969] = { startedBy = { { 268044 } }, finishedBy = { { 268044 } } }, -- The Eyes of the Spire: Loren Ravenlock
    [98970] = { startedBy = { { 268044 } }, finishedBy = { { 268044 } } },
}

local function nobody(by)
    if type(by) ~= "table" then return true end
    for _, list in pairs(by) do
        if type(list) == "table" and next(list) then return false end
    end
    return true
end

local questFixCache = {}

local function rawQuestField(questID, key)
    local QDB = ns.LibQuestieDB
    if not (QDB and QDB.Quest and QDB.Quest.Get) then return nil end
    local ok, v = pcall(QDB.Quest.Get, questID, key)
    if ok then return v end
    return nil
end

-- QuestieDB item data missing on WoW Forever: itemID -> key -> value, used when QuestieDB has nothing (nil or empty).
local ITEM_FILL = {
    -- Magister's Mantle (Tier 0 mage shoulders): dropped by Ras Frostwhisper, Scholomance.
    [16689] = { npcDrops = { 10508 } },
}

-- Items both factions have their own world sources for, all listed on the one item: only the player's own. Trial of
-- the Sea Lion's pendant halves - Alliance: Westfall and Darkshore, Horde: Silverpine and the Barrens.
local FACTION_OBJECTS = {
    [15882] = { Alliance = { 177790 }, Horde = { 177844 } },
    [15883] = { Alliance = { 177792 }, Horde = { 177794 } },
}

function ns.FixItemField(itemID, key, value)
    local own = key == "objectDrops" and FACTION_OBJECTS[itemID]
    if own then return own[UnitFactionGroup("player")] or value end
    -- No source in QuestieDB at all: the mobs Wowhead Forever lists (Data/ForeverDrops.lua), best chance first.
    if key == "npcDrops" and ns.ForeverOnly and ns.ForeverOnly[itemID] and not (value and next(value)) then
        local rows, ranked = ns.ForeverDrops[itemID], {}
        for i = 1, #rows, 3 do ranked[#ranked + 1] = { rows[i], rows[i + 1] } end
        table.sort(ranked, function(a, b) return a[2] > b[2] end)
        local out = {}
        for i, r in ipairs(ranked) do out[i] = r[1] end
        return out
    end
    local fill = ITEM_FILL[itemID]
    local v = fill and fill[key]
    if v == nil then return value end
    if value == nil or (type(value) == "table" and next(value) == nil) then return v end
    return value
end

function ns.FixQuestField(questID, key, value)
    local people = QUEST_PEOPLE[questID]
    if people and people[key] and nobody(value) then return people[key] end
    local fill = value == nil and QUEST_FILL[questID]
    if fill then
        local from = fill[key]
        if from == nil then from = fill.base end
        if type(from) ~= "number" then return from end
        return ns.FixQuestField(from, key, rawQuestField(from, key))
    end
    local fixes = QUEST_FIXES[questID]
    local fix = fixes and fixes[key]
    if not fix or value == nil then return value end
    local c = questFixCache[questID .. ":" .. key]
    if c and c.from == value then return c.to end
    local fixed = fix(value)
    questFixCache[questID .. ":" .. key] = { from = value, to = fixed }
    return fixed
end

-- Auto repair and auto sell are left to Monra Bag System while its own options are on: our options say so.
function ns.VendorNote(text)
    if type(_G.MonraBagSystemAPI) == "table" then
        return text .. " " .. L.QT_MBS_VENDOR
    end
    return text
end

function ns.say(msg)
    print("|cff66ccffQTP:|r " .. msg)
end

-- With a controller (Monra - Libraries' MonraGamepad) a window of ours is walked with the D-pad: A clicks, X
-- right-clicks, LT / RT scroll, B closes, and LB / RB turn its tabs when opts.onTab is given. Attached a frame
-- later, when the window is built (a script set after the helper's hooks would take their place).
-- opts.beside: a pop-up, a HUD panel or a panel next to a window of the game; it takes the pad only when the
-- player hands it over (Monra - Libraries' key binding, or /mlib pad) and B hands it back.
-- The frame level on the world map that Blizzard's own art reaches, for our drawings to count up from. The map's
-- explored ground, quest blobs and highlights are pins with fixed levels from 2000: a few levels over the canvas
-- is under all of them. Without the game's level manager: the canvas's own level.
function ns.MapGround(map)
    local level = map:GetCanvas():GetFrameLevel()
    local levels = map.GetPinFrameLevelsManager and map:GetPinFrameLevelsManager()
    if levels and levels.GetValidFrameLevel then
        local ok, top = pcall(levels.GetValidFrameLevel, levels, "PIN_FRAME_LEVEL_MAP_HIGHLIGHT")
        if ok and type(top) == "number" then level = math.max(level, top - 1) end
    end
    return level
end

function ns.PadWindow(frame, opts)
    local pad = _G.MonraGamepad
    if not (pad and pad.AttachNav) or frame.padWanted then return end
    frame.padWanted = true
    local function attach()
        opts = opts or {}
        opts.auto = true
        if frame.CloseButton then frame.CloseButton.padSkip = true end
        if pad.CreatePromptBar then
            local prompts = opts.prompts or { { key = "A", label = "Select" }, { key = "X", label = "Right-click" },
                { key = "LT/RT", label = "Scroll" }, { key = "B", label = opts.beside and "Back" or "Close" } }
            if opts.onTab then table.insert(prompts, 3, { key = "LB/RB", label = "Tab" }) end
            opts.promptBar = pad.CreatePromptBar(frame, prompts, { height = 24, below = true })
        end
        frame.gamepadNav = pad.AttachNav(frame, opts)
    end
    if C_Timer and C_Timer.After then C_Timer.After(0, attach) else attach() end
end

-- Our own question box. Never a StaticPopup: one shown from addon code taints the game's dialogs, and what runs
-- through them later (Esc, the gamepad's buttons, the map) is blocked and blamed on us.
-- opts: text; button and onAccept (without onAccept there is only the closing button); cancel (its label);
-- copy (a text to show selected in a box, for Ctrl+C).
local ask
local function buildAsk()
    local f = CreateFrame("Frame", "QuestTrackerProAsk", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(420, 130)
    f:SetPoint("TOP", 0, -160)
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    if f.SetBackdrop then
        f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        f:SetBackdropColor(0.05, 0.05, 0.07, 0.96)
        f:SetBackdropBorderColor(1, 0.82, 0, 0.8)
    end
    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.text:SetPoint("TOP", 0, -18)
    f.text:SetWidth(380)
    f.text:SetWordWrap(true)
    local box = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    box:SetSize(360, 20)
    box:SetPoint("BOTTOM", 0, 48)
    box:SetAutoFocus(false)
    box:SetScript("OnEscapePressed", function() f:Hide() end)
    box:SetScript("OnEnterPressed", function() f:Hide() end)
    box:SetScript("OnTextChanged", function(self, userInput)
        if userInput then
            self:SetText(f.copy or "")
            self:HighlightText()
        end
    end)
    f.box = box
    f.accept = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    f.accept:SetSize(160, 24)
    f.accept:SetScript("OnClick", function()
        local run = f.onAccept
        f:Hide()
        if run then run() end
    end)
    f.cancel = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    f.cancel:SetSize(160, 24)
    f.cancel:SetScript("OnClick", function() f:Hide() end)
    f:SetScript("OnHide", function() f.onAccept = nil end)
    f:Hide()
    if type(UISpecialFrames) == "table" then tinsert(UISpecialFrames, "QuestTrackerProAsk") end
    if ns.PadWindow then ns.PadWindow(f) end
    return f
end

function ns.Ask(opts)
    ask = ask or buildAsk()
    local f = ask
    f:Hide()
    f.onAccept, f.copy = opts.onAccept, opts.copy
    f.text:SetText(opts.text or "")
    f.accept:ClearAllPoints()
    f.cancel:ClearAllPoints()
    f.accept:SetShown(opts.onAccept ~= nil)
    if opts.onAccept then
        f.accept:SetText(opts.button or OKAY or "OK")
        f.accept:SetPoint("BOTTOMLEFT", 30, 16)
        f.cancel:SetPoint("BOTTOMRIGHT", -30, 16)
    else
        f.cancel:SetPoint("BOTTOM", 0, 16)
    end
    f.cancel:SetText(opts.cancel or CANCEL or "Cancel")
    f.box:SetShown(opts.copy ~= nil)
    f.box:SetText(opts.copy or "")
    -- (a quest can destroy a long list of items: the box grows with its text)
    local tall = f.text.GetStringHeight and tonumber(f.text:GetStringHeight()) or 0
    f:SetHeight(math.max(opts.copy and 150 or 120, tall + (opts.copy and 110 or 76)))
    f:Show()
    if opts.copy then
        f.box:SetFocus()
        f.box:HighlightText()
    end
    return f
end

-- Safe to call more than once; every module that needs the settings calls it on ADDON_LOADED.
function ns.InitDB()
    if ns.db then return ns.db end
    local fresh = _G.QuestTrackerProDB == nil
    QuestTrackerProDB = QuestTrackerProDB or {}
    local db = QuestTrackerProDB
    -- The setup guide (Setup.lua) is for new players: a character that already had settings set things up already and can open it with /qb setup. Stays false until the guide was
    -- really shown and closed.
    if type(db.setupDone) ~= "boolean" then
        db.setupDone = not fresh
    end
    db.minimapAngle = db.minimapAngle or 235
    local q = type(db.quests) == "table" and db.quests or {}
    if q.enabled == nil then q.enabled = true end
    if q.itemButton == nil then q.itemButton = true end
    if q.padShow == nil then q.padShow = true end
    if q.itemAlert == nil then q.itemAlert = true end
    if q.hintsEverywhere == nil then q.hintsEverywhere = false end
    if q.dropRates == nil then q.dropRates = true end
    if q.reminders == nil then q.reminders = true end
    if q.bagsFullReminder == nil then q.bagsFullReminder = true end
    if type(q.bagsFullThreshold) ~= "number" then q.bagsFullThreshold = 6 end
    if q.lootToast == nil then q.lootToast = true end
    if q.shopHighlight == nil then q.shopHighlight = true end
    if q.shopAutoBuy == nil then q.shopAutoBuy = false end
    if q.ahUpgrades == nil then q.ahUpgrades = true end
    if not q.ahDefaultOn then
        q.ahDefaultOn = true
        q.ahUpgrades = true
    end
    if q.upgradeWindow == nil then q.upgradeWindow = true end
    -- (switched on once for everyone who had it off from the time it was not on by default)
    if not q.upgradeDefaultOn then
        q.upgradeDefaultOn = true
        q.upgradeWindow = true
    end
    if q.scoreMarks == nil then q.scoreMarks = true end
    if q.ahScanOwn == nil then q.ahScanOwn = true end
    if q.trainerList == nil then q.trainerList = true end
    if q.levelUpScreen == nil then q.levelUpScreen = true end
    if not q.levelUpDefaultOn then
        q.levelUpDefaultOn = true
        local pick = db.conflicts and db.conflicts.levelUp_gnomelevelup
        if pick ~= "other" and pick ~= "them" then q.levelUpScreen = true end
    end
    if q.trainerAnnounce == nil then q.trainerAnnounce = true end
    if q.spellBookPanel == nil then q.spellBookPanel = true end
    if q.autoRepair == nil then q.autoRepair = true end
    if q.autoSellJunk == nil then q.autoSellJunk = true end
    if q.autoAccept == nil then q.autoAccept = true end
    if q.autoTurnIn == nil then q.autoTurnIn = true end
    if q.autoAbandonGrey == nil then q.autoAbandonGrey = false end
    if q.turnInAdvice == nil then q.turnInAdvice = true end
    if q.paceFooter == nil then q.paceFooter = true end
    if q.routeOrder == nil then q.routeOrder = true end
    if q.routePickups == nil then q.routePickups = true end
    if q.hearthHint == nil then q.hearthHint = true end
    if q.flightReminder == nil then q.flightReminder = true end
    if q.whereNext == nil then q.whereNext = true end
    if q.realPaths == nil then q.realPaths = true end
    if q.routeMap == nil then q.routeMap = true end
    if q.routeMapMinimap == nil then q.routeMapMinimap = true end
    if q.waypointArrow == nil then q.waypointArrow = true end
    if q.arrowSound == nil then q.arrowSound = false end
    if q.arrowTracks == nil then q.arrowTracks = false end
    if q.arrowRoute == nil then q.arrowRoute = true end
    if q.arrowAttached == nil then q.arrowAttached = true end
    if q.routeTrail == nil then q.routeTrail = true end
    if q.arrowPanelOpen == nil then q.arrowPanelOpen = false end
    if q.hideBlizzMsgs == nil then q.hideBlizzMsgs = true end
    if q.partyProgress == nil then q.partyProgress = true end
    if q.partyMap == nil then q.partyMap = true end
    if q.partyTogether == nil then q.partyTogether = true end
    if q.partyMapMinimap == nil then q.partyMapMinimap = true end
    if q.announceProgress == nil then q.announceProgress = false end
    if q.questTooltips == nil then q.questTooltips = true end
    if q.questLinks == nil then q.questLinks = true end
    if q.linkWindow == nil then q.linkWindow = true end
    if q.mapAreas == nil then q.mapAreas = true end
    if q.objectiveMap == nil then q.objectiveMap = true end
    if q.dungeonEntrances == nil then q.dungeonEntrances = true end
    if q.objectiveMapMinimap == nil then q.objectiveMapMinimap = true end
    if q.gatherNodes == nil then q.gatherNodes = true end
    if q.gatherMinimap == nil then q.gatherMinimap = true end
    if q.gatherWorldMap == nil then q.gatherWorldMap = true end
    if q.gatherOnlyCan == nil then q.gatherOnlyCan = false end
    if q.gatherMastercraft == nil then q.gatherMastercraft = true end
    if q.gatherGatherMate == nil then q.gatherGatherMate = true end
    if q.questGivers == nil then q.questGivers = true end
    if q.questGiversMinimap == nil then q.questGiversMinimap = true end
    if q.questGiversLow == nil then q.questGiversLow = false end
    if q.questGiversRepeat == nil then q.questGiversRepeat = true end
    if q.questGiversProf == nil then q.questGiversProf = true end
    if q.escortAlert == nil then q.escortAlert = true end
    if q.rareAlert == nil then q.rareAlert = true end
    if q.autoShareDungeon == nil then q.autoShareDungeon = true end
    if q.autoShareZone == nil then q.autoShareZone = true end
    if q.wwtIntegration == nil then q.wwtIntegration = true end
    if q.plater == nil then q.plater = true end
    if q.plateIcons == nil then q.plateIcons = true end
    if q.questMarker ~= "square" and q.questMarker ~= "star" and q.questMarker ~= "off" then q.questMarker = "square" end
    if q.lootReminder == nil then q.lootReminder = true end
    if q.lootReminderParty == nil then q.lootReminderParty = true end
    if q.weeklyHideDone == nil then q.weeklyHideDone = true end
    -- No longer switches in the settings: always at their best value, whatever was saved.
    q.arrowRoute, q.weeklyHideDone = true, true
    q.objectiveMapMinimap, q.routeMapMinimap, q.partyMapMinimap = true, true, true
    q.gatherMinimap, q.gatherWorldMap, q.gatherOnlyCan = true, true, false
    q.gatherMastercraft, q.gatherGatherMate = true, true
    if type(q.vendorPrices) ~= "table" then q.vendorPrices = {} end
    -- Dungeon Map (EasyTank) is off by default. It used to be switched on for everyone: switch it off once for every
    -- character (1.0.0.108); turned on again after that, it stays on.
    if q.easyTank == nil then q.easyTank = false end
    if not q.easyTankDefaultOff then
        q.easyTankDefaultOff = true
        q.easyTank = false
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
    -- Always start expanded on login / reload (never stay collapsed across sessions).
    q.collapsed = false
    if q.groupDungeons == nil then q.groupDungeons = true end
    if type(q.sectionHidden) ~= "table" then q.sectionHidden = {} end
    -- "Tracked" moved to the top: once also in an order saved before (the player may move it again).
    if not q.trackedOnTop then
        q.trackedOnTop = true
        if type(q.sectionOrder) == "table" then
            for i = #q.sectionOrder, 1, -1 do
                if q.sectionOrder[i] == "tracked" then table.remove(q.sectionOrder, i) end
            end
            table.insert(q.sectionOrder, 1, "tracked")
        end
    end
    db.quests = q
    -- Bank scanner v2: clear old caches that could include Warband/Account bank tabs or legacy containers.
    if db.bankVer ~= 2 then
        db.bank = nil
        db.bankVer = 2
    end
    ns.db = db
    return db
end

-- How many levels below the player a quest stays green (more is grey): WoW Forever's own value, the one its
-- nameplates use (C_QuestLog.GetTrivialRange), else the unit query of the same client family; 8 only as a last resort.
function ns.QuestTrivialRange()
    if C_QuestLog and C_QuestLog.GetTrivialRange then
        local ok, r = pcall(C_QuestLog.GetTrivialRange)
        if ok and type(r) == "number" then return r end
    end
    if UnitQuestTrivialLevelRange then
        local ok, r = pcall(UnitQuestTrivialLevelRange, "player")
        if ok and type(r) == "number" then return r end
    end
    return 8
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
-- Serialized "return { ... }" Lua tables (QuestieDB support data)
---------------------------------------------------------------------------

-- Decodes QuestieDB's serialized "return { ... }" Lua table strings directly in pure Lua.
do
    local byte, sub, find, match, tonumber = string.byte, string.sub, string.find, string.match, tonumber

    local function skipWS(s, i, n)
        while i <= n do
            local _, j = find(s, "^%s+", i)
            if j then i = j + 1 end
            if i <= n and byte(s, i) == 45 and byte(s, i + 1) == 45 then
                if byte(s, i + 2) == 91 and byte(s, i + 3) == 91 then
                    local _, ce = find(s, "]]", i + 4, true)
                    i = ce and (ce + 1) or (n + 1)
                else
                    local nl = find(s, "\n", i + 2, true)
                    i = nl and (nl + 1) or (n + 1)
                end
            else
                break
            end
        end
        return i
    end

    local parseValue

    local function parseString(s, i, n, quote)
        local j = i + 1
        local hasEscape = false
        while j <= n do
            local b = byte(s, j)
            if b == 92 then
                hasEscape = true
                j = j + 2
            elseif b == quote then
                local raw = sub(s, i + 1, j - 1)
                if hasEscape then
                    raw = raw:gsub("\\n", "\n"):gsub("\\r", "\r"):gsub("\\t", "\t"):gsub("\\(.)", "%1")
                end
                return raw, j + 1
            else
                j = j + 1
            end
        end
        return nil, n + 1
    end

    local function parseTable(s, i, n)
        local t = {}
        local arrIdx = 0
        i = skipWS(s, i + 1, n)
        while i <= n do
            local b = byte(s, i)
            if b == 125 then -- '}'
                return t, i + 1
            end
            local key
            if b == 91 then -- '['
                i = skipWS(s, i + 1, n)
                key, i = parseValue(s, i, n)
                i = skipWS(s, i, n)
                if byte(s, i) ~= 93 then return nil, n + 1 end -- ']'
                i = skipWS(s, i + 1, n)
                if byte(s, i) ~= 61 then return nil, n + 1 end -- '='
                i = skipWS(s, i + 1, n)
                local val
                val, i = parseValue(s, i, n)
                if key ~= nil then t[key] = val end
            else
                local ident = match(s, "^([%a_][%w_]*)%s*(=)", i)
                if ident and sub(s, i + #ident) :find("^%s*=[^=]") then
                    local _, eqPos = find(s, "^[%a_][%w_]*%s*=", i)
                    i = skipWS(s, eqPos + 1, n)
                    local val
                    val, i = parseValue(s, i, n)
                    t[ident] = val
                else
                    local val
                    val, i = parseValue(s, i, n)
                    arrIdx = arrIdx + 1
                    t[arrIdx] = val
                end
            end
            i = skipWS(s, i, n)
            local sep = byte(s, i)
            if sep == 44 or sep == 59 then -- ',' or ';'
                i = skipWS(s, i + 1, n)
            elseif sep == 125 then
                return t, i + 1
            else
                return nil, n + 1
            end
        end
        return nil, n + 1
    end

    parseValue = function(s, i, n)
        i = skipWS(s, i, n)
        if i > n then return nil, i end
        local b = byte(s, i)
        if b == 123 then -- '{'
            return parseTable(s, i, n)
        elseif b == 34 or b == 39 then -- '"' or "'"
            return parseString(s, i, n, b)
        elseif sub(s, i, i + 3) == "true" and not match(sub(s, i + 4, i + 4), "[%w_]") then
            return true, i + 4
        elseif sub(s, i, i + 4) == "false" and not match(sub(s, i + 5, i + 5), "[%w_]") then
            return false, i + 5
        elseif sub(s, i, i + 2) == "nil" and not match(sub(s, i + 3, i + 3), "[%w_]") then
            return nil, i + 3
        end
        local numStr, numEnd = match(s, "^(%-?%d*%.?%d+[eE][%+%-]?%d+)()", i)
        if not numStr then
            numStr, numEnd = match(s, "^(%-?%d*%.?%d+)()", i)
        end
        if numStr then
            return tonumber(numStr), numEnd
        end
        return nil, n + 1
    end

    function ns.DecodeTable(text)
        if type(text) == "table" then return text end
        if type(text) ~= "string" then return nil end
        local n = #text
        local i = skipWS(text, 1, n)
        if sub(text, i, i + 5) == "return" and not match(sub(text, i + 6, i + 6), "[%w_]") then
            i = skipWS(text, i + 6, n)
        end
        if byte(text, i) ~= 123 then return nil end
        local t = parseTable(text, i, n)
        return type(t) == "table" and t or nil
    end
end

-- Fewer kills than this on Wowhead Forever: the chance is noise, not shown.
local MIN_DROP_SAMPLE = 50

-- Our own corrections (Forever, checked): itemID -> npcID -> chance (0-100). They win over Wowhead's numbers.
local DROP_FIXES = {}

-- Chance (0-100) that the NPC drops the item on WoW Forever, or nil when unknown: our corrections first, then
-- Wowhead Forever's drop counts (ForeverDrops.lua: npc, chance, kills per entry) - Forever data only.
-- Classic numbers (cmangos, Wowhead Classic) are never used: they are often far off on Forever.
local dropIndex = {}
function ns.DropRate(itemID, npcID)
    if not itemID or not npcID then return nil end
    local fix = DROP_FIXES[itemID] and DROP_FIXES[itemID][npcID]
    if fix then return fix end
    local idx = dropIndex[itemID]
    if idx == nil then
        idx = false
        local row = ns.ForeverDrops and ns.ForeverDrops[itemID]
        if type(row) == "table" then
            idx = {}
            for i = 1, #row - 2, 3 do
                -- (0%: seen killed often, never dropping it - not a source)
                if (row[i + 2] or 0) >= MIN_DROP_SAMPLE and (row[i + 1] or 0) > 0 then idx[row[i]] = math.min(row[i + 1], 100) end
            end
        end
        dropIndex[itemID] = idx
    end
    return idx and idx[npcID] or nil
end

-- Kept for callers from before: the Forever table needs no decoding.
function ns.WarmDropRates() end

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
-- Settings
---------------------------------------------------------------------------

-- /qb and the minimap button: our settings in Monra Addons (Panel.lua), the only place with them.
function ns.OpenWindow()
    if not (ns.OpenPanel and ns.OpenPanel()) then ns.say(L.NEED_LIBRARIES) end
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
    if not (mx and my and scale and scale > 0) then return end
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

-- Lua errors of this addon. The game hides them unless scriptErrors is on, so they are caught here and listed in a
-- small window whose text can be selected and copied for a bug report (/qb errors opens it again).
do
    local errors, byKey = {}, {}
    local win

    local function errorText()
        local meta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
        local version = meta and meta(ns.ADDON, "Version") or "?"
        local _, build, _, toc = GetBuildInfo()
        local out = { ("Monra - Quest Buddy %s - client %s (%s)"):format(tostring(version), tostring(build), tostring(toc)) }
        for _, e in ipairs(errors) do
            out[#out + 1] = ""
            out[#out + 1] = ("[%dx] %s"):format(e.count, e.msg)
            if e.stack and e.stack ~= "" then out[#out + 1] = e.stack end
        end
        if #errors == 0 then out[#out + 1] = "" out[#out + 1] = "No errors." end
        return table.concat(out, "\n")
    end

    local function makeWindow()
        local w = CreateFrame("Frame", "QuestTrackerProErrors", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        w:SetSize(560, 320)
        w:SetPoint("CENTER")
        w:SetFrameStrata("DIALOG")
        w:SetClampedToScreen(true)
        w:SetMovable(true)
        w:EnableMouse(true)
        w:RegisterForDrag("LeftButton")
        w:SetScript("OnDragStart", w.StartMoving)
        w:SetScript("OnDragStop", w.StopMovingOrSizing)
        if MonraScale then MonraScale.Register(w, { fit = true }) end
        if w.SetBackdrop then
            w:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8",
                edgeSize = 1 })
            w:SetBackdropColor(0.05, 0.05, 0.07, 0.96)
            w:SetBackdropBorderColor(0.85, 0.3, 0.3, 1)
        end
        if type(UISpecialFrames) == "table" then tinsert(UISpecialFrames, "QuestTrackerProErrors") end
        if ns.PadWindow then ns.PadWindow(w) end
        local title = w:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        title:SetPoint("TOPLEFT", 10, -9)
        title:SetText("Monra - Quest Buddy - Lua errors")
        w.title = title
        local hint = w:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        hint:SetPoint("LEFT", title, "RIGHT", 10, 0)
        hint:SetText("Ctrl+A, then Ctrl+C to copy")
        local close = CreateFrame("Button", nil, w)
        close.padSkip = true -- B closes
        close:SetSize(24, 24)
        close:SetPoint("TOPRIGHT", -4, -4)
        local cross = close:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        cross:SetPoint("CENTER")
        cross:SetText("\195\151")
        close:SetScript("OnClick", function() w:Hide() end)
        local clear = CreateFrame("Button", nil, w, "UIPanelButtonTemplate")
        clear:SetSize(80, 22)
        clear:SetPoint("BOTTOMRIGHT", -10, 8)
        clear:SetText("Clear")
        w.clear = clear
        local sf = CreateFrame("ScrollFrame", nil, w, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 10, -30)
        sf:SetPoint("BOTTOMRIGHT", -30, 36)
        local edit = CreateFrame("EditBox", nil, sf)
        edit:SetMultiLine(true)
        edit:SetMaxLetters(0) -- no limit: a report is copied whole
        edit:SetAutoFocus(false)
        edit:SetFontObject(ChatFontNormal)
        edit:SetWidth(510)
        edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() w:Hide() end)
        -- Read only: typing puts the report back (selecting and copying still work).
        edit:SetScript("OnTextChanged", function(self, userInput)
            if userInput then self:SetText(w.text or "") end
        end)
        sf:SetScrollChild(edit)
        w.edit = edit
        clear:SetScript("OnClick", function()
            wipe(errors)
            wipe(byKey)
            w.text = errorText()
            edit:SetText(w.text)
        end)
        w:Hide()
        win = w -- published only once fully built, so a failure part-way (e.g. "script ran too long") retries next time
    end

    -- byItself: an error opened it, not the player. Then it waits for the end of a fight and leaves the keyboard be.
    local afterFight
    function ns.ShowErrors(byItself)
        if byItself and InCombatLockdown and InCombatLockdown() then
            if not afterFight then
                afterFight = CreateFrame("Frame")
                afterFight:SetScript("OnEvent", function(self)
                    self:UnregisterAllEvents()
                    ns.ShowErrors(true)
                end)
            end
            afterFight:RegisterEvent("PLAYER_REGEN_ENABLED")
            return
        end
        if not win then pcall(makeWindow) end
        if not win then return end
        win.mode = "errors"
        win.title:SetText("Monra - Quest Buddy - Lua errors")
        win.clear:Show()
        win.text = errorText()
        win.edit:SetText(win.text)
        win:Show()
        if byItself then return end
        win.edit:SetFocus()
        win.edit:HighlightText()
    end

    -- Any text to copy (/qb perf), in the same window: selected, ready for Ctrl+C.
    function ns.ShowText(title, text)
        if not win then pcall(makeWindow) end
        if not win then return end
        win.mode = "text"
        win.title:SetText(title)
        win.clear:Hide()
        win.text = text
        win.edit:SetText(text)
        win:Show()
        win.edit:SetFocus()
        win.edit:HighlightText()
    end

    -- One entry per message (repeats are counted); the window opens on each new one.
    local function report(msg, stack)
        msg = tostring(msg)
        local key = msg .. "\n" .. (stack or "") -- the same message from another place keeps its own stack
        local e = byKey[key]
        if e then
            e.count = e.count + 1
            if win and win:IsShown() and win.mode ~= "text" then
                win.text = errorText()
                win.edit:SetText(win.text)
            end
            return
        end
        if #errors >= 100 then return end
        e = { msg = msg, stack = stack, count = 1 }
        byKey[key] = e
        errors[#errors + 1] = e
        print("|cffff5050Monra - Quest Buddy: Lua error|r " .. msg .. "  |cff8f949e(/qb errors)|r")
        ns.ShowErrors(true)
    end

    -- The error reporter itself must never raise: it runs inside error handlers and render recovery.
    function ns.ReportError(msg, stack)
        pcall(report, msg, stack)
    end

    -- Chained in front of the game's (or another error addon's) handler, which still runs as before.
    if geterrorhandler and seterrorhandler then
        local prev = geterrorhandler()
        -- Runs for every error in the game, so it stays cheap: an error whose message names another addon's file is
        -- skipped at once, and the (costly) stack of the rest is read at most 5 times a second.
        local stackBudget, budgetAt = 0, -1
        seterrorhandler(function(msg, ...)
            pcall(function()
                local text = type(msg) == "string" and msg or tostring(msg)
                if text:find("QuestTrackerPro", 1, true) then
                    ns.ReportError(text, debugstack and debugstack(4, 1000, 0) or "")
                    return
                end
                if text:find("AddOns[/\\]") then return end -- another addon's own error
                local now = GetTime and GetTime() or 0
                if now - budgetAt >= 1 then stackBudget, budgetAt = 5, now end
                if stackBudget <= 0 or not debugstack then return end
                stackBudget = stackBudget - 1
                local stack = debugstack(4, 1000, 0) or ""
                if stack:find("AddOns[/\\]QuestTrackerPro") then ns.ReportError(text, stack) end
            end)
            if prev then return prev(msg, ...) end
        end)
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
        if ns.RegisterPanel then ns.RegisterPanel() end
        if not ns.db.setupDone and ns.ShowSetupSoon then
            ns.ShowSetupSoon() -- first use: the setup guide
        end
    end
end)
