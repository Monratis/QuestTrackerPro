-- Quest Tracker Pro, the upgrade window: per slot the auction house's biggest upgrade and best value, beside the best
-- reward of the quests within reach; a second page lists the dungeon quests' rewards by dungeon; a third lists the
-- class trainer's spells (Trainer/). Opened by the arrow in the tracker's title bar; the gear pages are off unless
-- switched on in the options, the trainer's page is on. It wears the tracker's look (as the arrow's card does) and stands beside it until dragged away.
--
-- The search and what it keeps are shared with the auction window's tab (Shared.lua); this only shows them, and only
-- a finished list.
local _, ns = ...
local L = ns.L
local A = ns.Auction
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError or not QT.look then return end

local W = {}
ns.UpgradeWindow = W

local MIN_WIDTH, PAD, ICON = 390, 8, 32
local TEXT_X = PAD + 6 + ICON + 8 -- where a row's two lines of text start
local TAB_ICONS = { slots = "Interface\\Icons\\INV_Misc_Coin_01", dungeons = "Interface\\Icons\\INV_Misc_Key_03",
    trainer = "Interface\\Icons\\INV_Misc_Book_09" }
local PAGES = { "slots", "dungeons", "trainer" }
local BARS = 110 -- kept free under the window: the action and XP bars (screen units)
local width = MIN_WIDTH -- follows the font size
local MAX_BODY = 440
local GAP = 4
local WHITE = "Interface\\Buttons\\WHITE8X8"
local ARROW = "Interface\\AddOns\\QuestTrackerPro\\Media\\UpArrow"

local frame, head, body, content, rows = nil, nil, nil, nil, {}
-- (copies of the shared search, taken before drawing: see Shared.lua)
local found, questFound, worn, age, noPrices, problem, job
local scanning, moneyQueued = false, false
local partial = false -- the list shows what the first search has found so far
local scanned = 0 -- how far Auctionator's scan is, 0..1
local PROGRESS_EVERY = 0.25 -- seconds between two pictures of how far the search is
local painted = 0
local offset = 0
local skinned = false
local search = "" -- the trainer page's search, lower case
local lines = {} -- what the page lists, each with its place (y, h); only the ones in view have a row
local trainerQueued = false

local function quests() return ns.InitDB().quests end

-- The gear pages: the switch is on and something can score items.
function W.GearEnabled()
    return quests().upgradeWindow == true and A.CanScore()
end

local function trainerOn()
    return ns.Trainer ~= nil and ns.TrainerPage ~= nil and ns.Trainer.Enabled()
end

-- Is there any page to show? (Without Pawn or GearQuest the gear page says which addon it misses.)
function W.Enabled()
    return quests().upgradeWindow == true or trainerOn()
end

function W.IsShown()
    return frame ~= nil and frame:IsShown()
end

local function look() return QT.look() end

local function fontSize()
    local f = _G[QT.fonts.text]
    local size
    -- (not "f and f:GetFont()": "and" keeps the first result only, the size would be lost)
    if f then
        local _
        _, size = f:GetFont()
    end
    -- (a font not set up yet reports 0)
    return (size and size > 0) and size or 12
end

local function color(fs, c, alpha)
    fs:SetTextColor(c[1], c[2], c[3], alpha or 1)
end

local function fill(tex, c, alpha)
    tex:SetColorTexture(c[1], c[2], c[3], alpha or c[4] or 1)
end

local function label(parent, font, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or QT.fonts.text)
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end

---------------------------------------------------------------------------
-- What a row says
---------------------------------------------------------------------------
local function gainText(item)
    if item.extra and item.extra ~= "ammo" then return ("+%d"):format(item.delta) end
    if item.pct then return A.PercentText(item.pct) end
    return L.UP_EMPTY_SLOT
end

local function slotName(group)
    if group == "INVTYPE_WEAPON" then return L.AU_SLOT_WEAPON end
    if group == "INVTYPE_WEAPONOFFHAND" then return L.AU_SLOT_OFFHAND end
    return _G[group] or group
end

-- What is worn where `item` would go: the weaker of two rings or trinkets.
local function wornFor(item)
    return A.WornFor(item, worn)
end

local function sync()
    local S = A.Shared
    found, questFound, worn, age, problem = S.found, S.questFound, S.worn, S.age, S.problem
    job, scanning = S.job, S.scanning or false
    scanned = S.scanned or 0
    -- (the first search: what it has found so far is shown while it goes on)
    partial = (not found or S.empty) and job ~= nil and job.found ~= nil and #job.found > 0
    if partial then found, questFound, worn, age = job.found, job.questFound, job.worn, job.age end
    noPrices = not partial and found ~= nil and (not A.HasPriceSource() or S.empty)
end

local function questName(id)
    return QT.field(QT.db.Quest, id, "name")
        or (C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)) or ("#" .. id)
end

-- What stands between the player and a quest's reward, or nil.
local function questNote(item)
    if QT.onQuest(item.questID) then return L.UP_IN_LOG end
    if (item.steps or 0) > 0 then return L.UP_STEPS:format(item.steps) end
    return nil
end

local function has(key)
    if key == "trainer" then return trainerOn() end
    if key == "slots" then return quests().upgradeWindow == true end
    return W.GearEnabled()
end

local function page()
    local saved = quests().upgradePage or "slots"
    if has(saved) then return saved end
    return has("slots") and "slots" or "trainer"
end

-- Only its own box: the auction tab's filters are not seen from here, so they must not hide anything.
local function filters()
    return { hands = "any" }
end

local function folded()
    local q = quests()
    q.upgradeFolded = q.upgradeFolded or {}
    return q.upgradeFolded
end

-- Every gear slot, in the order of the character sheet, and the paper doll's name of its empty square.
local GEAR = {
    { "INVTYPE_HEAD", 1, "HEADSLOT" }, { "INVTYPE_NECK", 2, "NECKSLOT" }, { "INVTYPE_SHOULDER", 3, "SHOULDERSLOT" },
    { "INVTYPE_CHEST", 5, "CHESTSLOT" }, { "INVTYPE_WAIST", 6, "WAISTSLOT" }, { "INVTYPE_LEGS", 7, "LEGSSLOT" },
    { "INVTYPE_FEET", 8, "FEETSLOT" }, { "INVTYPE_WRIST", 9, "WRISTSLOT" }, { "INVTYPE_HAND", 10, "HANDSSLOT" },
    { "INVTYPE_FINGER", 11, "FINGER0SLOT" }, { "INVTYPE_TRINKET", 13, "TRINKET0SLOT" },
    { "INVTYPE_CLOAK", 15, "BACKSLOT" }, { "INVTYPE_WEAPON", 16, "MAINHANDSLOT" },
    { "INVTYPE_WEAPONOFFHAND", 17, "SECONDARYHANDSLOT" }, { "INVTYPE_RANGED", 18, "RANGEDSLOT" },
}

-- The picks of every gear slot; a slot without any says what is worn there. Ammo and bags follow, only with picks.
local function allSlots()
    local picks, byGroup, out = A.Picks(found or {}, questFound or {}, filters()), {}, {}
    local hints = A.Hints and A.Hints(found or {}, A.Shared.later, filters()) or {}
    for _, slot in ipairs(picks) do byGroup[slot.group] = slot end
    for _, gear in ipairs(GEAR) do
        local group, id, empty = gear[1], gear[2], gear[3]
        local slot = byGroup[group]
        byGroup[group] = nil
        local main = worn and worn[16]
        -- (a two-hander leaves no off hand to fill)
        if not slot and not (id == 17 and main and main.invType == "INVTYPE_2HWEAPON") then
            local have
            -- (of two rings or trinkets the weaker one, as the picks are measured against)
            if id == 11 or id == 13 then
                have = A.WornFor({ invType = group }, worn)
            else
                have = worn and worn[id]
            end
            slot = { group = group, none = { have = have, empty = empty, next = hints[group] and hints[group].level } }
        end
        out[#out + 1] = slot
    end
    for _, slot in ipairs(picks) do
        if byGroup[slot.group] then out[#out + 1] = slot end
    end
    return out
end

-- A heading per slot, then its picks.
local function slotLines()
    local out = {}
    for _, slot in ipairs(allSlots()) do
        local first = slot.best or slot.quest
        local have = first and wornFor(first)
        local name = have and have.link and have.link:match("%[(.-)%]")
        local shut = folded()[slot.group]
        out[#out + 1] = { head = slotName(slot.group), key = slot.group, folded = shut,
            note = not first and ""
                or name and (have.bag and L.UP_IN_BAG or L.UP_WORN):format(name) or L.UP_WORN_NOTHING }
        if slot.none and not shut then out[#out + 1] = { none = slot.none } end
        local function add(item, kind)
            if shut then return end
            out[#out + 1] = { item = item, kind = kind }
        end
        -- (a reward that is at least as good as anything on sale says so and comes first: it costs nothing)
        local top = slot.quest and slot.quest.delta >= (slot.best and slot.best.delta or 0)
        if top then add(slot.quest, "questTop") end
        if slot.best then add(slot.best, slot.value and "best" or "both") end
        if slot.value then add(slot.value, "value") end
        if slot.quest and not top then add(slot.quest, "quest") end
    end
    return out
end

-- A heading per dungeon, then one reward per quest.
local function dungeonLines(dungeons)
    local out = {}
    for _, dungeon in ipairs(dungeons) do
        local shut = folded()[dungeon.name]
        out[#out + 1] = { head = dungeon.name, key = dungeon.name, folded = shut,
            note = L.UP_ITEMS:format(#dungeon.items) }
        for _, item in ipairs(shut and {} or dungeon.items) do
            out[#out + 1] = { item = item, kind = "slot" }
        end
    end
    return out
end

local TAGS = {
    best = { "UP_TAG_BEST", "done" },
    value = { "UP_TAG_VALUE", "shop" },
    both = { "UP_TAG_BOTH", "done" },
    quest = { "UP_TAG_QUEST", "info" },
    questTop = { "UP_TAG_QUEST_TOP", "info" },
    slot = { nil, "purple" }, -- (on the dungeons' page: the slot it goes to)
}

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
local function tipAnchor()
    local x = frame:GetCenter()
    local mid = UIParent:GetWidth() / 2 / (frame:GetEffectiveScale() / UIParent:GetEffectiveScale())
    return x and x > mid and "ANCHOR_LEFT" or "ANCHOR_RIGHT"
end

local function rowEnter(self)
    local item = self.item
    if self.spell then
        self.hl:Show()
        return ns.TrainerPage.Tooltip(self, self.spell, tipAnchor())
    end
    if not item then
        if self.none and self.none.have then
            GameTooltip:SetOwner(self, tipAnchor())
            GameTooltip:SetHyperlink(self.none.have.link)
            GameTooltip:Show()
        end
        if self.group then ns.TrainerPage.HeadTooltip(self, self.group, tipAnchor()) end
        if self.fold then self.hl:Show() end
        return
    end
    self.hl:Show()
    GameTooltip:SetOwner(self, tipAnchor())
    GameTooltip:SetHyperlink(item.shownLink)
    if item.questID then
        GameTooltip:AddLine((item.dungeon and (item.dungeon .. ": ") or "") .. questName(item.questID), 1, 0.82, 0, true)
        local note = questNote(item)
        if note then GameTooltip:AddLine(note, 1, 1, 1, true) end
    end
    if item.boss then GameTooltip:AddLine(item.dungeon .. ": " .. L.UP_DROP:format(item.boss), 1, 0.82, 0, true) end
    local set = A.SetText(item)
    if set then GameTooltip:AddLine(set, 1, 0.82, 0, true) end
    if item.note == "dagger" then GameTooltip:AddLine(L.AU_NEEDS_DAGGER, 1, 0.5, 0.25, true) end
    local real = A.RealCostText(item, wornFor(item), worn)
    if real then GameTooltip:AddLine(real, 1, 0.82, 0, true) end
    if item.questID or not item.boss then
        GameTooltip:AddLine(item.questID and L.UP_HINT_QUEST or L.UP_HINT_AH, 0.6, 0.8, 1, true)
    end
    GameTooltip:Show()
    -- (beside it, what is worn there now)
    if GameTooltip_ShowCompareItem then GameTooltip_ShowCompareItem(GameTooltip) end
end

local function rowLeave(self)
    self.hl:Hide()
    GameTooltip:Hide()
end

local paint

local function rowClick(self, button)
    if self.fold then
        -- (a search opens every group: a click then must not fold what will be seen after it)
        if page() == "trainer" and search ~= "" then return end
        folded()[self.fold] = not self.shut
        return paint()
    end
    if self.spell then
        if ns.TrainerPage.Click(self.spell, button) then
            GameTooltip:Hide()
            paint()
        end
        return
    end
    local item = self.item
    if not item or button == "RightButton" then return end
    local _, link = ((C_Item and C_Item.GetItemInfo) or GetItemInfo)(item.shownLink)
    if link and IsModifiedClick and IsModifiedClick() and HandleModifiedItemClick then
        HandleModifiedItemClick(link)
    elseif item.questID then
        if ns.QT_ShowDetails then ns.QT_ShowDetails(item.questID) end
    elseif item.boss then
        return -- (nothing to open for a drop)
    elseif A.Shared.Busy() then
        -- (a search sent now would cut Auctionator's scan short)
        ns.say(L.UP_WAIT_SCAN)
    elseif not (A.BuyHere and A.BuyHere(item)) and not (A.OpenInAuctionator or A.Search)(item) then
        ns.say(A.WhyNotBuy and A.WhyNotBuy(item) or L.AU_SEARCH_FAILED)
    end
end

local function makeRow(i)
    local r = CreateFrame("Button", nil, content)
    -- an item's card, and what lights up under the mouse
    r.card = r:CreateTexture(nil, "BACKGROUND", nil, -2)
    r.card:SetPoint("TOPLEFT", PAD - 2, -2)
    r.card:SetPoint("BOTTOMRIGHT", 0, 2)
    r.hl = r:CreateTexture(nil, "BACKGROUND", nil, 1)
    r.hl:SetPoint("TOPLEFT", r.card)
    r.hl:SetPoint("BOTTOMRIGHT", r.card)
    r.hl:Hide()
    r.stripe = r:CreateTexture(nil, "BORDER")
    r.stripe:SetPoint("TOPLEFT", r.card)
    r.stripe:SetPoint("BOTTOMLEFT", r.card)
    r.stripe:SetWidth(3)
    r.rim = r:CreateTexture(nil, "BORDER")
    r.rim:SetSize(ICON, ICON)
    r.rim:SetPoint("LEFT", PAD + 6, 0)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(ICON - 4, ICON - 4)
    r.icon:SetPoint("CENTER", r.rim)
    r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    r.name = label(r)
    r.name:SetPoint("TOPLEFT", r, "TOPLEFT", TEXT_X, -8)
    r.sub = label(r)
    r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -4)
    r.gain = label(r, QT.fonts.title, "RIGHT")
    r.gain:SetPoint("TOPRIGHT", r, "TOPRIGHT", -PAD, -7)
    r.tag = label(r, QT.fonts.text, "RIGHT")
    r.tag:SetPoint("TOPRIGHT", r.gain, "BOTTOMRIGHT", 0, -4)
    r.chip = r:CreateTexture(nil, "BORDER")
    r.chip:SetPoint("TOPLEFT", r.tag, -5, 2)
    r.chip:SetPoint("BOTTOMRIGHT", r.tag, 5, -2)
    -- the heading's parts
    r.title = label(r, QT.fonts.title)
    r.arrow = r:CreateTexture(nil, "ARTWORK")
    r.arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
    r.arrow:SetDesaturated(true)
    r.arrow:SetSize(12, 12)
    r.arrow:SetPoint("BOTTOMLEFT", PAD + 2, 7)
    r.title:SetPoint("BOTTOMLEFT", PAD + 18, 7)
    r.worn = label(r, QT.fonts.text, "RIGHT")
    r.worn:SetPoint("BOTTOMRIGHT", -PAD, 7)
    r.worn:SetPoint("LEFT", r.title, "RIGHT", 10, 0)
    r.band = r:CreateTexture(nil, "BACKGROUND", nil, -1)
    r.band:SetPoint("TOPLEFT", PAD - 2, -6)
    r.band:SetPoint("BOTTOMRIGHT", 0, 2)
    r.headParts = { r.title, r.worn, r.band, r.arrow }
    r.parts = { r.card, r.stripe, r.rim, r.icon, r.name, r.sub, r.gain, r.tag, r.chip }
    r:SetScript("OnEnter", rowEnter)
    r:SetScript("OnLeave", rowLeave)
    r:SetScript("OnClick", rowClick)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    rows[i] = r
    return r
end

local function quality(q)
    local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q or 1]
    return c and c.r or 1, c and c.g or 1, c and c.b or 1
end

-- The same colour lifted toward white: the game's rare blue and epic purple are hard to read on a dark panel.
local function lifted(red, green, blue)
    return red + (1 - red) * 0.35, green + (1 - green) * 0.35, blue + (1 - blue) * 0.35
end

local function paintItem(r, line)
    local C = look()
    local item, tag = line.item, TAGS[line.kind]
    local c = C[tag[2]] or C.accent
    local red, green, blue = quality(item.quality)
    r.icon:SetTexture(item.icon)
    r.rim:SetColorTexture(red, green, blue, 0.9)
    r.name:SetText(item.name)
    r.name:SetTextColor(lifted(red, green, blue))
    if item.questID then
        local text = L.UP_QUEST:format(questName(item.questID))
        if item.dungeon and line.kind ~= "slot" then
            -- (the dungeon and the quest's name; what comes first is in the tooltip)
            text = item.dungeon .. ": " .. questName(item.questID)
        elseif questNote(item) then
            text = questNote(item) .. "  " .. text
        end
        r.sub:SetText(text)
        color(r.sub, C.text, 0.85)
    elseif item.boss then
        r.sub:SetText(L.UP_DROP:format(item.boss))
        color(r.sub, C.text, 0.85)
    else
        local cost = A.Cost(item)
        local remark = A.NoteText(item)
        r.sub:SetText(ns.FormatMoney(math.floor(cost + 0.5)) .. "  " .. (remark or L.UP_AH))
        color(r.sub, cost > GetMoney() and C.warn or C.text, 0.85)
    end
    r.gain:SetText(gainText(item))
    color(r.gain, C.done)
    -- (the name ends before the gain)
    r.name:SetWidth(width - TEXT_X - 2 * PAD - 16 - r.gain:GetStringWidth())
    r.tag:SetText(tag[1] and L[tag[1]] or slotName(A.Group(item.invType)))
    color(r.tag, c)
    -- (the second line ends before the tag, however long that is)
    r.sub:SetWidth(width - TEXT_X - 2 * PAD - 22 - r.tag:GetStringWidth())
    fill(r.stripe, c, 0.95)
    fill(r.chip, c, 0.18)
    r.card:SetColorTexture(1, 1, 1, 0.035)
    fill(r.hl, C.hover, math.max(0.10, C.hover[4] or 0.06))
end

-- A slot with nothing to offer: what is worn there (or the empty square) and that no upgrade was found.
local function paintNone(r, line)
    local C = look()
    local have = line.none.have
    local name, quality_, icon
    if have then
        local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
        local _, _, q = getInfo(have.link)
        name, quality_ = have.link:match("%[(.-)%]"), q
        icon = ((C_Item and C_Item.GetItemIconByID) or GetItemIcon)(have.itemID)
    else
        icon = GetInventorySlotInfo and select(2, GetInventorySlotInfo(line.none.empty))
    end
    r.icon:SetTexture(icon)
    local red, green, blue = quality(quality_ or 0)
    r.rim:SetColorTexture(red, green, blue, 0.5)
    r.name:SetText(name or L.UP_WORN_NOTHING)
    color(r.name, C.text, 0.8)
    r.name:SetWidth(width - TEXT_X - 2 * PAD - 8)
    r.sub:SetText(line.none.next and L.AU_HINT_LEVEL:format(line.none.next)
        or have and have.bag and L.UP_SLOT_NONE_BAG or L.UP_SLOT_NONE)
    color(r.sub, C.dim)
    r.sub:SetWidth(width - TEXT_X - 2 * PAD - 8)
    r.card:SetColorTexture(1, 1, 1, 0.02)
    fill(r.hl, C.hover, math.max(0.10, C.hover[4] or 0.06))
    for _, part in ipairs({ r.stripe, r.gain, r.tag, r.chip }) do part:Hide() end
end

local function paintHead(r, line)
    local C = look()
    r.title:SetText(line.head)
    color(r.title, C.title)
    r.worn:SetText(line.note)
    color(r.worn, C.text, 0.8)
    fill(r.band, C.accent, 0.12)
    fill(r.hl, C.hover, math.max(0.10, C.hover[4] or 0.06))
    r.arrow:SetVertexColor(C.text[1], C.text[2], C.text[3])
    -- (pointing right when folded, down when open)
    if r.arrow.SetRotation then r.arrow:SetRotation(line.folded and 0 or -math.pi / 2) end
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------
-- The height one line of a font takes, as drawn.
local function textHeight(probe)
    probe:SetText("Ag")
    local h = probe:GetStringHeight()
    return math.ceil((h and h > 0) and h or fontSize())
end

local function maxScroll()
    return math.max(0, content:GetHeight() - body:GetHeight())
end

local fillRows

local function scrollTo(y)
    offset = math.max(0, math.min(maxScroll(), y))
    -- (the scroll frame clamps to its own range, refreshed from the child's new height only on demand)
    if body.UpdateScrollChildRect then body:UpdateScrollChildRect() end
    body:SetVerticalScroll(offset)
    local range = maxScroll()
    frame.thumb:SetShown(range > 0)
    frame.track:SetShown(range > 0)
    if range > 0 then
        local h = body:GetHeight()
        local size = math.max(20, h * h / content:GetHeight())
        frame.thumb:SetHeight(size)
        frame.thumb:ClearAllPoints()
        frame.thumb:SetPoint("TOPRIGHT", body, "TOPRIGHT", -1, -(h - size) * offset / range)
    end
    fillRows()
end

-- Rows are made for what is in view only and used again while scrolling (a class has some 200 spells).
fillRows = function()
    local C = look()
    local first, last = offset, offset + body:GetHeight()
    local used = 0
    for _, line in ipairs(lines) do
        if line.y > last then break end
        if line.y + line.h >= first then
            used = used + 1
            local r = rows[used] or makeRow(used)
            local what = line.item or line.spell or line.key or line.none
            local moved = r.what ~= what
            r.what = what
            r:SetHeight(line.h)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -line.y)
            r:SetPoint("TOPRIGHT", content, "TOPRIGHT", -6, -line.y)
            r.item, r.fold, r.shut = line.item, line.key, line.folded and true or false
            r.spell, r.group = line.spell, line.group and line or nil
            r.none = line.none
            if line.spell then ns.TrainerPage.Parts(r, QT.fonts.text, PAD) end
            for _, part in ipairs(r.headParts) do part:SetShown(line.head ~= nil) end
            for _, part in ipairs(r.parts) do part:SetShown((line.item or line.none) ~= nil) end
            for _, part in ipairs(r.spellParts or {}) do part:SetShown(line.spell ~= nil) end
            if moved then
                r.hl:Hide()
                -- (its tooltip spoke of what stood here before)
                if GameTooltip:IsOwned(r) then GameTooltip:Hide() end
            end
            if line.item then
                paintItem(r, line)
            elseif line.none then
                paintNone(r, line)
            elseif line.spell then
                fill(r.hl, C.hover, math.max(0.10, C.hover[4] or 0.06))
                ns.TrainerPage.Paint(r, line, C, math.ceil(fontSize() * 1.8), math.ceil(fontSize() * 7.5), width)
            else
                paintHead(r, line)
            end
            r:EnableMouse(true)
            r:Show()
        end
    end
    for i = used + 1, #rows do
        local r = rows[i]
        r:Hide()
        r.what, r.item, r.fold, r.spell, r.group, r.none = nil, nil, nil, nil, nil, nil
    end
end

-- How far the running scan is: our own says what it is doing, Auctionator's only its share.
local function scanText(separator)
    local status = A.Scan and A.Scan.Status and A.Scan.Status()
    return L.AU_SCANNING .. separator .. (status or ("%d%%"):format(math.floor(scanned * 100)))
end

-- Why there is nothing to list, or how far the search is.
local function message()
    if page() == "trainer" then return search ~= "" and L.TR_NO_MATCH or L.TR_NONE end
    if scanning then return scanText("\n") end
    -- (waiting for its turn)
    if not job and not found and not problem then return L.AU_SEARCH_TITLE end
    if job then
        -- (before the scoring, done and total count other things)
        if job.scoring and job.total > 0 then
            return L.AU_SEARCH_TITLE .. "\n" .. ("%d%%"):format(math.floor(job.done / job.total * 100))
        end
        return L.AU_SEARCH_TITLE
    end
    if problem then return L["AU_ERR_" .. problem:upper()] end
    if page() == "dungeons" then return L.UP_NONE_DUNGEON end
    return #A.Dungeons(questFound or {}, filters()) > 0 and L.UP_NONE_SLOTS or L.UP_NONE
end

-- The footer's left end: the button that asks Auctionator for a scan, and while one runs, how far it is.
local function scanParts()
    local C = look()
    local gear = page() ~= "trainer" and A.CanScore()
    local button = frame.refresh
    local shown = gear and not scanning and A.CanScan() and true or false
    button:SetShown(shown)
    if shown then
        button.text:SetText(L.AU_REFRESH)
        local open = A.HouseOpen()
        color(button.text, open and C.text or C.dim)
        fill(button.bg, open and C.accent or C.dim, 0.18)
        button:SetSize(math.ceil(button.text:GetStringWidth()) + 16, math.ceil(fontSize()) + 8)
    end
    frame.age:ClearAllPoints()
    frame.age:SetPoint("BOTTOMRIGHT", -PAD, 9)
    if shown then
        frame.age:SetPoint("BOTTOMLEFT", button, "BOTTOMRIGHT", 8, 3)
    else
        frame.age:SetPoint("BOTTOMLEFT", PAD, 9)
    end
    frame.progress:SetShown(gear and scanning)
    if gear and scanning then
        fill(frame.progress, C.accent, 0.9)
        frame.progress:SetWidth(math.max(1, (width - 2 * PAD) * scanned))
    end
end

local function footer()
    local C = look()
    local text = ""
    scanParts()
    if page() ~= "trainer" and not A.CanScore() then return frame.age:SetText("") end
    if page() == "trainer" then
        frame.age:SetText(ns.Trainer.Scanned() and L.TR_FOOT_TRAINER or L.TR_FOOT_BASE)
        return color(frame.age, C.dim)
    end
    if scanning then
        text = scanText(" ")
    elseif job and job.scoring and job.total > 0 then
        text = L.UP_SEARCHING:format(math.floor(job.done / job.total * 100))
    elseif not A.HasPriceSource() then
        text = L.UP_NEED_AUCTIONATOR
    elseif noPrices then
        text = L.UP_NO_PRICES
    elseif age and page() == "slots" then
        text = age == 0 and L.AU_AGE_TODAY or L.AU_AGE_DAYS:format(age)
    end
    frame.age:SetText(text)
    color(frame.age, (noPrices or not A.HasPriceSource() or (age and age > 1)) and C.warn or C.dim)
end

paint = function()
    sync()
    local C = look()
    local hh = QT.headerHeight()
    local hi = (C.backdrop and C.backdrop.headerInset) or 1
    head:ClearAllPoints()
    head:SetPoint("TOPLEFT", hi, -hi)
    head:SetPoint("TOPRIGHT", -hi, -hi)
    head:SetHeight(hh - hi)
    -- (skinned when built and when the look changes: a backdrop is not rebuilt on every repaint)
    if not skinned then
        skinned = true
        QT.skin(frame, head)
        -- (the theme's see-through, but never so much that a list over the world cannot be read)
        frame:SetBackdropColor(C.bg[1], C.bg[2], C.bg[3], math.max(0.95, C.bg[4] or 1))
        if frame.qtpShaped then
            ns.Shapes.Recolor(frame, { C.bg[1], C.bg[2], C.bg[3], math.max(0.95, C.bg[4] or 1) })
        end
    end
    head.icon:SetVertexColor(C.accent[1], C.accent[2], C.accent[3])
    color(head.text, C.title or C.text)
    frame.close:SetVertexColor(C.dim[1], C.dim[2], C.dim[3])
    fill(frame.thumb, C.accent, 0.6)
    fill(frame.track, C.dim, 0.18)
    local shown = page()
    local trainer = shown == "trainer"
    local byDungeon = not trainer and found and A.Dungeons(questFound or {}, filters()) or {}
    local dungeons = #byDungeon
    frame.tabs.slots.text:SetText(L.UP_PAGE_SLOTS)
    -- (on the spells page the dungeons' tab keeps the number it had)
    if not trainer or (frame.tabs.dungeons.text:GetText() or "") == "" then
        frame.tabs.dungeons.text:SetText(dungeons > 0 and L.UP_PAGE_DUNGEONS_N:format(dungeons) or L.UP_PAGE_DUNGEONS)
    end
    frame.tabs.trainer.text:SetText(L.TR_TAB)
    -- (wider with the font, and never so narrow that the tabs' icons and names do not fit side by side)
    local open, names = {}, 0
    for _, key in ipairs(PAGES) do
        local on = has(key)
        frame.tabs[key]:SetShown(on)
        if on then
            open[#open + 1] = key
            names = names + frame.tabs[key].text:GetStringWidth()
        end
    end
    local gaps = 2 * PAD + 4 * (#open - 1)
    width = math.ceil(math.max(MIN_WIDTH, 150 + fontSize() * 14, names + 44 * #open + gaps))
    frame:SetWidth(width)
    body:SetWidth(width - 2)
    content:SetWidth(width - 2)
    head.text:SetText(trainer and L.TR_TITLE:format(ns.Trainer.Level()) or L.UP_TITLE)

    local scale, engine
    if not trainer then
        local _
        scale, _, engine = A.Scale()
    end
    local ahead = scale and A.Ahead and A.Ahead() or 0
    frame.scale.text:SetText(scale and (L.UP_SCALE:format(scale.name, engine.name)
        .. (ahead > 0 and ("  +" .. ahead) or "")) or "")
    color(frame.scale.text, C.dim)
    frame.scale.arrow:SetVertexColor(C.dim[1], C.dim[2], C.dim[3])
    frame.scale:SetShown(scale ~= nil)
    frame.scale:SetSize(math.min(width - 2 * PAD, math.ceil(frame.scale.text:GetStringWidth()) + 18),
        textHeight(frame.probe) + 4)
    local box = frame.search
    box:SetShown(trainer)
    box:SetHeight(textHeight(frame.probe) + 6)
    box:SetTextColor(C.text[1], C.text[2], C.text[3])
    box.hint:SetShown(search == "")
    color(box.hint, C.dim)
    fill(box.bg, C.dim, 0.14)

    -- (the window's width shared out: each tab its name's width and an equal part of what is left; the open page is
    -- filled, framed and underlined in the accent)
    local spare = math.max(0, width - gaps - names - 44 * #open) / math.max(1, #open)
    for _, key in ipairs(PAGES) do
        local tab = frame.tabs[key]
        local on = key == shown
        tab:SetWidth(math.floor(tab.text:GetStringWidth() + 44 + spare))
        if on then
            tab.text:SetTextColor(1, 1, 1)
            fill(tab.bg, C.accent, 0.28)
        else
            color(tab.text, C.text, 0.8)
            tab.bg:SetColorTexture(1, 1, 1, 0.06)
        end
        for _, edge in ipairs(tab.edges) do fill(edge, on and C.accent or C.text, on and 0.85 or 0.22) end
        tab.icon:SetDesaturated(not on)
        tab.icon:SetAlpha(on and 1 or 0.75)
        fill(tab.under, C.accent, 1)
        tab.under:SetShown(on)
    end

    local list
    if trainer then
        list = ns.TrainerPage.Lines(search, folded())
    else
        list = (not found) and {} or (shown == "dungeons" and dungeonLines(byDungeon) or slotLines())
    end
    local line1 = textHeight(frame.probe)
    local spellH = math.max(24, line1 + 9)
    local rowH = math.max(ICON + 12, 2 * line1 + 14)
    local headH = textHeight(frame.probeTitle) + 18
    rowH = rowH + 4
    local y = 0
    for _, line in ipairs(list) do
        line.y, line.h = y, line.head and headH or (line.spell and spellH or rowH)
        y = y + line.h
    end
    lines = list

    local empty = #list == 0
    local lacking = not trainer and not A.CanScore()
    frame.message:SetShown(empty and not lacking)
    frame.notice:SetShown(lacking)
    if lacking then
        y = frame.notice.Fill(width - 4 * PAD, C.accent, C.text) + 24
    elseif empty then
        frame.message:SetText(message())
        color(frame.message, C.text)
        y = 90
    end
    local scaleNow = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    content:SetHeight(math.max(1, y + PAD))
    local tabH = math.max(30, line1 + 16)
    local tabsAt = hh + 8
    -- (with one page only there is nothing to switch between)
    local single = #open < 2
    for _, key in ipairs(open) do frame.tabs[key]:SetShown(not single) end
    -- (under the tabs, what belongs to the open page: the scale, or the trainer's search)
    local under = single and tabsAt or tabsAt + tabH + 4
    frame.scale:ClearAllPoints()
    frame.scale:SetPoint("TOPLEFT", PAD - 1, -under)
    frame.search:ClearAllPoints()
    frame.search:SetPoint("TOPLEFT", PAD, -under)
    frame.search:SetPoint("TOPRIGHT", -PAD, -under)
    local top = under + line1 + 10
    local foot = math.max(30, line1 + 18)
    -- As tall as fits between its top and the bars under it; a few rows at least (the clamp then lifts it).
    local room = math.min(MAX_BODY, math.floor(UIParent:GetHeight() * 0.62 / scaleNow))
    local topEdge = frame:GetTop()
    if topEdge then room = math.min(room, math.floor(topEdge - BARS / scaleNow - top - foot)) end
    local h = math.min(y, math.max(room, 3 * rowH))
    body:SetHeight(h)
    local previous
    for _, key in ipairs(open) do
        local tab = frame.tabs[key]
        tab:SetHeight(tabH)
        tab:ClearAllPoints()
        if previous then
            tab:SetPoint("LEFT", previous, "RIGHT", 4, 0)
        else
            tab:SetPoint("TOPLEFT", PAD, -tabsAt)
        end
        previous = tab
    end
    body:ClearAllPoints()
    -- (a thick border, such as Blizzard's, is not to be run over by the rows)
    local edge = math.max(1, (C.backdrop and C.backdrop.headerInset) or 1)
    body:SetPoint("TOPLEFT", edge, -top)
    body:SetWidth(width - 2 * edge)
    content:SetWidth(width - 2 * edge)
    frame:SetHeight(top + h + foot)
    if frame.SetClampRectInsets then frame:SetClampRectInsets(0, 0, 0, -BARS / scaleNow) end
    footer()
    scrollTo(offset)
end

---------------------------------------------------------------------------
-- The shared search
---------------------------------------------------------------------------
local function show()
    if W.IsShown() then paint() end
end

local function changed(what)
    if not W.IsShown() or page() == "trainer" then return end
    if what ~= "progress" then return paint() end
    if GetTime() - painted < PROGRESS_EVERY then return end
    painted = GetTime()
    -- (with a list on the screen only the line under it moves)
    if found and not partial then
        sync()
        footer()
    else
        paint()
    end
end

A.Shared.Watch({ shown = function() return W.IsShown() and page() ~= "trainer" end, changed = changed })

---------------------------------------------------------------------------
-- The frame
---------------------------------------------------------------------------
-- Beside the tracker (beyond the arrow's card when that stands there), or where the player dragged it.
local function place()
    local tracker = _G.QuestTrackerProFrame
    local scale = tracker and tracker:GetEffectiveScale() / UIParent:GetEffectiveScale() or 1
    frame:SetScale(scale)
    frame:ClearAllPoints()
    local saved = quests().upgradePos
    if type(saved) == "table" and saved.x and saved.y then
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", saved.x / scale, saved.y / scale)
        return
    end
    if not tracker or not tracker:IsShown() then
        frame:SetPoint("CENTER")
        return
    end
    local anchor = tracker
    local card = _G.QuestTrackerProArrowPanel
    if card and card:IsShown() then anchor = card end
    if QT.sideFor() == "left" then
        frame:SetPoint("TOPRIGHT", anchor, "TOPLEFT", -GAP, 0)
    else
        frame:SetPoint("TOPLEFT", anchor, "TOPRIGHT", GAP, 0)
    end
end

if MonraScale then
    MonraScale.OnChanged(function() if frame and frame:IsShown() then place() end end)
end

local function build()
    if frame then return end
    frame = CreateFrame("Frame", "QuestTrackerProUpgradeWindow", UIParent,
        BackdropTemplateMixin and "BackdropTemplate" or nil)
    frame:SetWidth(width)
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:Hide()
    if UISpecialFrames then table.insert(UISpecialFrames, "QuestTrackerProUpgradeWindow") end
    if ns.PadWindow then
        ns.PadWindow(frame, { onTab = function(delta)
            local open, at = {}, 1
            for _, key in ipairs(PAGES) do
                local tab = frame.tabs[key]
                if tab:IsShown() then
                    open[#open + 1] = tab
                    if key == quests().upgradePage then at = #open end
                end
            end
            if #open > 1 then open[(at - 1 + delta) % #open + 1]:Click() end
        end })
    end

    head = CreateFrame("Button", nil, frame)
    head.band = head:CreateTexture(nil, "BACKGROUND")
    head.band:SetAllPoints()
    head.line = head:CreateTexture(nil, "BORDER")
    head.line:SetPoint("BOTTOMLEFT")
    head.line:SetPoint("BOTTOMRIGHT")
    head.line:SetHeight(1)
    head.icon = head:CreateTexture(nil, "ARTWORK")
    head.icon:SetTexture(ARROW)
    head.icon:SetSize(12, 12)
    head.icon:SetPoint("LEFT", PAD, 0)
    head.text = label(head, QT.fonts.head)
    head.text:SetPoint("LEFT", head.icon, "RIGHT", 6, 0)
    head.text:SetText(L.UP_TITLE)
    local x = CreateFrame("Button", nil, head)
    x:SetSize(18, 18)
    x:SetPoint("RIGHT", -4, 0)
    frame.close = x:CreateTexture(nil, "ARTWORK")
    frame.close:SetTexture("Interface\\Buttons\\UI-StopButton")
    frame.close:SetSize(12, 12)
    frame.close:SetPoint("CENTER")
    x:SetScript("OnEnter", function() local C = look() frame.close:SetVertexColor(C.accent[1], C.accent[2], C.accent[3]) end)
    x:SetScript("OnLeave", function() local C = look() frame.close:SetVertexColor(C.dim[1], C.dim[2], C.dim[3]) end)
    x:SetScript("OnClick", function() frame:Hide() end)
    x.padSkip, head.padSkip = true, true -- B closes; a right click on the head only moves the window back
    head:RegisterForDrag("LeftButton")
    head:RegisterForClicks("RightButtonUp")
    head:SetScript("OnDragStart", function() frame:StartMoving() end)
    head:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        local left, top = frame:GetLeft(), frame:GetTop()
        local k = frame.GetScale and frame:GetScale() or 1
        if left and top then quests().upgradePos = { x = left * k, y = top * k } end
    end)
    -- (a right click puts it back beside the tracker)
    head:SetScript("OnClick", function()
        quests().upgradePos = nil
        place()
    end)

    -- The scale, chosen here as on the auction tab.
    frame.scale = CreateFrame("Button", nil, frame)
    frame.scale.text = label(frame.scale)
    frame.scale.text:SetPoint("LEFT")
    frame.scale.arrow = frame.scale:CreateTexture(nil, "ARTWORK")
    frame.scale.arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
    frame.scale.arrow:SetDesaturated(true)
    frame.scale.arrow:SetSize(12, 12)
    frame.scale.arrow:SetPoint("LEFT", frame.scale.text, "RIGHT", 3, 0)
    if frame.scale.arrow.SetRotation then frame.scale.arrow:SetRotation(-math.pi / 2) end
    frame.scale.Update = function() end
    frame.scale:SetScript("OnEnter", function(self) color(self.text, look().title or look().text) end)
    frame.scale:SetScript("OnLeave", function(self) color(self.text, look().dim) end)
    frame.scale:SetScript("OnClick", function(self)
        local current, scales, engine = A.Scale()
        if not current then return end
        local list = {}
        for _, entry in ipairs(scales) do list[#list + 1] = { entry.id, entry.name } end
        A.Dropdown(self, list, function() return current.id end, function(value)
            if value == current.id then return end
            A.SetListScale(engine.id, value)
            paint()
        end)
    end)
    -- The trainer page's search, where the other pages have the scale.
    local box = CreateFrame("EditBox", nil, frame)
    box:SetAutoFocus(false)
    box:SetFontObject(QT.fonts.text)
    box:SetTextInsets(6, 6, 0, 0)
    box.bg = box:CreateTexture(nil, "BACKGROUND")
    box.bg:SetAllPoints()
    box.hint = label(box)
    box.hint:SetPoint("LEFT", 6, 0)
    box.hint:SetText(L.TR_SEARCH)
    box:SetScript("OnTextChanged", function(self)
        local text = self:GetText():lower()
        if text == search then return end
        search, offset = text, 0
        paint()
    end)
    box:SetScript("OnEscapePressed", function(self)
        self:SetText("")
        self:ClearFocus()
    end)
    box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    box:Hide()
    frame.search = box
    -- The pages: per slot, the dungeon quests by dungeon, the class trainer.
    frame.tabs = {}
    for _, key in ipairs(PAGES) do
        local tab = CreateFrame("Button", nil, frame)
        tab.bg = tab:CreateTexture(nil, "BACKGROUND")
        tab.bg:SetAllPoints()
        tab.edges = {}
        for i, side in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" },
            { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
            local edge = tab:CreateTexture(nil, "BORDER")
            edge:SetPoint(side[1])
            edge:SetPoint(side[2])
            if i <= 2 then edge:SetHeight(1) else edge:SetWidth(1) end
            tab.edges[i] = edge
        end
        tab.text = label(tab, QT.fonts.title, "CENTER")
        tab.text:SetPoint("CENTER", 10, 0)
        tab.icon = tab:CreateTexture(nil, "ARTWORK")
        tab.icon:SetTexture(TAB_ICONS[key])
        tab.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        tab.icon:SetSize(16, 16)
        tab.icon:SetPoint("RIGHT", tab.text, "LEFT", -6, 0)
        tab.under = tab:CreateTexture(nil, "OVERLAY")
        tab.under:SetPoint("BOTTOMLEFT")
        tab.under:SetPoint("BOTTOMRIGHT")
        tab.under:SetHeight(3)
        tab:SetScript("OnClick", function()
            quests().upgradePage = key
            offset = 0
            box:ClearFocus()
            if key ~= "trainer" and W.GearEnabled() then A.Shared.Open() else A.Shared.Pace() end
            paint()
        end)
        frame.tabs[key] = tab
    end

    body = CreateFrame("ScrollFrame", nil, frame)
    body:SetWidth(width - 2)
    content = CreateFrame("Frame", nil, body)
    content:SetSize(width - 2, 1)
    body:SetScrollChild(content)
    body.padScroll = function(_, to) scrollTo(to) end -- the D-pad brings a row into view
    body:EnableMouseWheel(true)
    body:SetScript("OnMouseWheel", function(_, delta) scrollTo(offset - delta * 40) end)
    -- (its height is known only once laid out)
    body:SetScript("OnSizeChanged", function() if frame:IsShown() then scrollTo(offset) end end)
    frame.thumb = body:CreateTexture(nil, "OVERLAY")
    frame.thumb:SetWidth(3)
    frame.track = body:CreateTexture(nil, "ARTWORK")
    frame.track:SetWidth(1)
    frame.track:SetPoint("TOPRIGHT", body, "TOPRIGHT", -2, 0)
    frame.track:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -2, 0)
    frame.probe = label(frame)
    frame.probe:SetPoint("TOPLEFT")
    frame.probe:SetAlpha(0)
    frame.probeTitle = label(frame, QT.fonts.title)
    frame.probeTitle:SetPoint("TOPLEFT")
    frame.probeTitle:SetAlpha(0)
    frame.message = label(body, QT.fonts.text, "CENTER")
    frame.message:SetPoint("LEFT", PAD * 2, 0)
    frame.message:SetPoint("RIGHT", -PAD * 2, 0)
    frame.message:SetWordWrap(true)
    frame.message:SetSpacing(4)
    frame.notice = ns.AddonNotice(body)
    frame.notice:SetPoint("TOP", 0, -12)
    frame.notice:Hide()

    frame.age = label(frame, QT.fonts.text, "RIGHT")
    frame.age:SetPoint("BOTTOMRIGHT", -PAD, 9)
    frame.age:SetPoint("BOTTOMLEFT", PAD, 9)
    local refresh = CreateFrame("Button", nil, frame)
    refresh:SetPoint("BOTTOMLEFT", PAD, 6)
    refresh.bg = refresh:CreateTexture(nil, "BACKGROUND")
    refresh.bg:SetAllPoints()
    refresh.text = label(refresh, QT.fonts.text, "CENTER")
    refresh.text:SetPoint("CENTER")
    refresh:SetScript("OnEnter", function(self)
        if A.HouseOpen() then fill(self.bg, look().accent, 0.4) end
        GameTooltip:SetOwner(self, tipAnchor())
        GameTooltip:SetText(L.AU_REFRESH)
        GameTooltip:AddLine(L.AU_REFRESH_TIP, 1, 1, 1, true)
        if not A.HouseOpen() then GameTooltip:AddLine(L.UP_SCAN_CLOSED, 1, 0.5, 0.3, true) end
        GameTooltip:Show()
    end)
    refresh:SetScript("OnLeave", function(self)
        fill(self.bg, A.HouseOpen() and look().accent or look().dim, 0.18)
        GameTooltip:Hide()
    end)
    refresh:SetScript("OnClick", function()
        if not A.Refresh() then ns.say(A.HouseOpen() and A.RefreshProblem() or L.UP_SCAN_CLOSED) end
        GameTooltip:Hide()
    end)
    refresh:Hide()
    frame.refresh = refresh
    frame.progress = frame:CreateTexture(nil, "OVERLAY")
    frame.progress:SetPoint("BOTTOMLEFT", PAD, 3)
    frame.progress:SetHeight(2)
    frame.progress:Hide()

    frame:SetScript("OnShow", function(self)
        self:RegisterEvent("PLAYER_MONEY")
        -- (the scan button follows the auction house)
        self:RegisterEvent("AUCTION_HOUSE_SHOW")
        self:RegisterEvent("AUCTION_HOUSE_CLOSED")
        if W.GearEnabled() and page() ~= "trainer" then A.Shared.Open() end
        paint()
    end)
    frame:SetScript("OnHide", function(self)
        self:UnregisterAllEvents()
        for _, r in ipairs(rows) do
            if GameTooltip:IsOwned(r) then GameTooltip:Hide() end
        end
        A.CloseDropdown()
        A.Shared.Pace()
    end)
    frame:SetScript("OnEvent", function()
        -- (selling junk changes the money once per item: one repaint a moment later)
        if moneyQueued then return end
        moneyQueued = true
        C_Timer.After(0.2, function()
            moneyQueued = false
            show()
        end)
    end)
    local tracker = _G.QuestTrackerProFrame
    if tracker and tracker.HookScript then tracker:HookScript("OnHide", function() frame:Hide() end) end
    local function follow() if W.IsShown() then W.Restyle() end end
    if tracker and hooksecurefunc and tracker.SetAlpha then
        hooksecurefunc(tracker, "SetAlpha", function(_, a) frame:SetAlpha(a) end)
        frame:SetAlpha(tracker:GetAlpha() or 1)
    end
    if tracker and hooksecurefunc and tracker.StopMovingOrSizing then
        hooksecurefunc(tracker, "StopMovingOrSizing", follow)
    end
    ns.Theme.OnChange(function() W.Restyle() end)
end

local cardHooked = false
function W.Toggle()
    if W.IsShown() then
        frame:Hide()
    elseif W.Enabled() then
        build()
        -- (the arrow's card may be built later than this window)
        local card = _G.QuestTrackerProArrowPanel
        if not cardHooked and card and card.HookScript then
            cardHooked = true
            local function follow() if W.IsShown() then W.Restyle() end end
            card:HookScript("OnShow", follow)
            card:HookScript("OnHide", follow)
        end
        place()
        frame:Show()
        -- (its height depends on where it now stands)
        W.Restyle()
    end
end

-- The key binding and "/qb up": says why nothing opens.
function W.Command()
    if W.IsShown() or W.Enabled() then W.Toggle() else ns.say(L.UP_OFF) end
end

-- "/qb trainer": straight to the trainer's page.
function W.ShowTrainer()
    if not trainerOn() then return ns.say(L.TR_OFF) end
    quests().upgradePage = "trainer"
    offset = 0
    if W.IsShown() then
        A.Shared.Pace() -- (a gear search under way drops to the background)
        paint()
    else
        W.Toggle()
    end
end

-- What the trainer's page shows changed: repainted once, a moment later (spell events come in bursts).
function W.TrainerChanged()
    if ns.SpellBookPanel then ns.SpellBookPanel.Changed() end
    if trainerQueued or not W.IsShown() or page() ~= "trainer" then return end
    trainerQueued = true
    C_Timer.After(0.2, function()
        trainerQueued = false
        show()
    end)
end

local key = CreateFrame("Button", "QuestTrackerProUpgradeToggle")
key:SetScript("OnClick", W.Command)

-- Follows the switch.
function W.Update()
    if frame and not W.Enabled() then frame:Hide() end
    A.Shared.Update()
    show()
    if ns.SpellBookPanel then ns.SpellBookPanel.Update() end
    ns.QT_Refresh()
end

-- The tracker's look changed (theme, font size).
function W.Restyle()
    skinned = false
    if ns.SpellBookPanel then ns.SpellBookPanel.Restyle() end
    if not W.IsShown() then return end
    place()
    paint()
end

-- Back beside the tracker (the options' "reset positions").
function W.ResetPosition()
    quests().upgradePos = nil
    if W.IsShown() then place() end
end
