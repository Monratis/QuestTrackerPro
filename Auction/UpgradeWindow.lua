-- Quest Tracker Pro, the upgrade window: per slot the auction house's biggest upgrade and best value, beside the best
-- reward of the quests and of the dungeon quests within reach; a second page lists the dungeon quests by dungeon. Opened by the arrow in the tracker's title bar; off unless switched on in the
-- options. It wears the tracker's look (as the arrow's card does) and stands beside it until dragged away.
--
-- Cost: closed, only a flag is set when a quest is taken or handed in. Opened, one search in small slices
-- (Finder.lua). The auction's candidates are kept until a new scan and the quests' rewards until the quest log or the
-- level changes, so a change of gear only compares again.
local _, ns = ...
local L = ns.L
local A = ns.Auction
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError or not QT.look then return end

local W = {}
ns.UpgradeWindow = W

local MIN_WIDTH, PAD, ICON = 360, 8, 28
local BARS = 110 -- kept free under the window: the action and XP bars (screen units)
local width = MIN_WIDTH -- follows the font size
local MAX_BODY = 360
local GAP = 4
local RESCAN_DELAY = 1.5
local WHITE = "Interface\\Buttons\\WHITE8X8"
local ARROW = "Interface\\AddOns\\QuestTrackerPro\\Media\\UpArrow"

local frame, head, body, content, rows = nil, nil, nil, nil, {}
local found, questFound, worn, age, noPrices, problem, job
local stale, madeWith, queued, watching = true, nil, false, false
local scanning, moneyQueued = false, false
local PARTIAL_EVERY = 0.5 -- seconds between two pictures of a first search
local unread, retried = 0, false -- items the client could not give in time, and whether they were asked for again
local questList, questLevel, questGen = nil, nil, 0 -- what the quests within reach reward
local offset = 0
local skinned = false

local function quests() return ns.InitDB().quests end

-- The switch is on and something can score items.
function W.Enabled()
    return quests().upgradeWindow == true and A.CanScore()
end

function W.IsShown()
    return frame ~= nil and frame:IsShown()
end

local function look() return QT.look() end

local function fontSize()
    local f = _G[QT.fonts.text]
    local _, size = f and f:GetFont()
    return size or 12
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
    if item.pct then return ("+%d%%"):format(math.floor(item.pct * 100 + 0.5)) end
    return L.UP_EMPTY_SLOT
end

local function slotName(group)
    if group == "INVTYPE_WEAPON" then return L.AU_SLOT_WEAPON end
    if group == "INVTYPE_WEAPONOFFHAND" then return L.AU_SLOT_OFFHAND end
    return _G[group] or group
end

-- What is worn where `item` would go: the weaker of two rings or trinkets.
local function wornFor(item)
    local slots = not item.extra and A.SLOTS[item.invType]
    -- (a two-hander is what a one-hand weapon is measured against: the empty off hand is not "nothing worn")
    local main = worn and worn[16]
    if slots and slots[1] == 16 and main and main.invType == "INVTYPE_2HWEAPON" then return main end
    local low
    for i, slot in ipairs(slots or {}) do
        if i == 1 or item.invType ~= "INVTYPE_WEAPON" or (CanDualWield and CanDualWield()) then
            local have = worn and worn[slot]
            if not (i > 1 and have and A.HeldOnly(have)) then
                if not have then return nil end
                if not low or have.score < low.score then low = have end
            end
        end
    end
    return low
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

local function page() return quests().upgradePage == "dungeons" and "dungeons" or "slots" end

-- Only its own box: the auction tab's filters are not seen from here, so they must not hide anything.
local function filters()
    return { hands = "any" }
end

-- A heading per slot, then its picks.
local function slotLines()
    local out = {}
    for _, slot in ipairs(A.Picks(found or {}, questFound or {}, filters())) do
        local first = slot.best or slot.quest or slot.dungeon
        local have = wornFor(first)
        local name = have and have.link and have.link:match("%[(.-)%]")
        out[#out + 1] = { head = slotName(slot.group),
            note = first.extra and "" or name and L.UP_WORN:format(name) or L.UP_WORN_NOTHING }
        local share, auction = 0, slot.best and slot.best.delta or 0
        for _, item in pairs({ slot.best, slot.quest, slot.dungeon }) do share = math.max(share, item.delta) end
        local function add(item, kind)
            out[#out + 1] = { item = item, kind = kind }
        end
        -- (a reward that is at least as good as anything else there says so; when nothing on sale beats it, it also
        -- comes first: it costs nothing)
        local top = slot.quest
            and slot.quest.delta >= math.max(auction, slot.dungeon and slot.dungeon.delta or 0)
        if top then add(slot.quest, "questTop") end
        if slot.best then add(slot.best, slot.value and "best" or "both") end
        if slot.value then add(slot.value, "value") end
        if slot.quest and not top then add(slot.quest, "quest") end
        if slot.dungeon then
            add(slot.dungeon, slot.dungeon.delta >= share and not (slot.quest and slot.quest.delta >= share)
                and "dungeonTop" or "dungeon")
        end
    end
    return out
end

-- A heading per dungeon, then one reward per quest.
local function dungeonLines()
    local out = {}
    for _, dungeon in ipairs(A.Dungeons(questFound or {}, filters())) do
        out[#out + 1] = { head = dungeon.name, note = L.UP_QUESTS:format(#dungeon.items) }
        for _, item in ipairs(dungeon.items) do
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
    dungeon = { "UP_TAG_DUNGEON", "purple" },
    dungeonTop = { "UP_TAG_DUNGEON_TOP", "purple" },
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
    if not item then return end
    self.hl:Show()
    GameTooltip:SetOwner(self, tipAnchor())
    GameTooltip:SetHyperlink(item.shownLink)
    if item.questID then
        GameTooltip:AddLine((item.dungeon and (item.dungeon .. ": ") or "") .. questName(item.questID), 1, 0.82, 0, true)
        local note = questNote(item)
        if note then GameTooltip:AddLine(note, 1, 1, 1, true) end
    end
    GameTooltip:AddLine(item.questID and L.UP_HINT_QUEST or L.UP_HINT_AH, 0.6, 0.8, 1, true)
    GameTooltip:Show()
    -- (beside it, what is worn there now)
    if GameTooltip_ShowCompareItem then GameTooltip_ShowCompareItem(GameTooltip) end
end

local function rowLeave(self)
    self.hl:Hide()
    GameTooltip:Hide()
end

local function rowClick(self)
    local item = self.item
    if not item then return end
    local _, link = ((C_Item and C_Item.GetItemInfo) or GetItemInfo)(item.shownLink)
    if link and IsModifiedClick and IsModifiedClick() and HandleModifiedItemClick then
        HandleModifiedItemClick(link)
    elseif item.questID then
        if ns.QT_ShowDetails then ns.QT_ShowDetails(item.questID) end
    elseif not A.Search(item) then
        ns.say(L.AU_SEARCH_FAILED)
    end
end

local function makeRow(i)
    local r = CreateFrame("Button", nil, content)
    r.hl = r:CreateTexture(nil, "BACKGROUND")
    r.hl:SetAllPoints()
    r.hl:Hide()
    r.stripe = r:CreateTexture(nil, "BORDER")
    r.stripe:SetPoint("TOPLEFT", 0, -2)
    r.stripe:SetPoint("BOTTOMLEFT", 0, 2)
    r.stripe:SetWidth(2)
    r.rim = r:CreateTexture(nil, "BORDER")
    r.rim:SetSize(ICON, ICON)
    r.rim:SetPoint("LEFT", PAD, 0)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(ICON - 2, ICON - 2)
    r.icon:SetPoint("CENTER", r.rim)
    r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    r.name = label(r)
    r.name:SetPoint("TOPLEFT", r, "TOPLEFT", PAD + ICON + 6, -5)
    r.sub = label(r)
    r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2)
    r.gain = label(r, QT.fonts.title, "RIGHT")
    r.gain:SetPoint("TOPRIGHT", r, "TOPRIGHT", -PAD, -4)
    r.tag = label(r, QT.fonts.text, "RIGHT")
    r.tag:SetPoint("TOPRIGHT", r.gain, "BOTTOMRIGHT", 0, -2)
    -- the heading's parts
    r.title = label(r, QT.fonts.title)
    r.title:SetPoint("BOTTOMLEFT", PAD, 5)
    r.worn = label(r, QT.fonts.text, "RIGHT")
    r.worn:SetPoint("BOTTOMRIGHT", -PAD, 5)
    r.worn:SetPoint("LEFT", r.title, "RIGHT", 10, 0)
    r.rule = r:CreateTexture(nil, "BORDER")
    r.rule:SetPoint("BOTTOMLEFT", PAD, 1)
    r.rule:SetPoint("BOTTOMRIGHT", -PAD, 1)
    r.rule:SetHeight(1)
    r.headParts = { r.title, r.worn, r.rule }
    r.parts = { r.stripe, r.rim, r.icon, r.name, r.sub, r.gain, r.tag }
    r:SetScript("OnEnter", rowEnter)
    r:SetScript("OnLeave", rowLeave)
    r:SetScript("OnClick", rowClick)
    rows[i] = r
    return r
end

local function quality(q)
    local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q or 1]
    return c and c.r or 1, c and c.g or 1, c and c.b or 1
end

local function paintItem(r, line)
    local C = look()
    local item, tag = line.item, TAGS[line.kind]
    local c = C[tag[2]] or C.accent
    local red, green, blue = quality(item.quality)
    r.icon:SetTexture(item.icon)
    r.rim:SetColorTexture(red, green, blue, 0.9)
    r.name:SetText(item.name)
    r.name:SetTextColor(red, green, blue)
    if item.questID then
        local text = L.UP_QUEST:format(questName(item.questID))
        if item.dungeon and line.kind ~= "slot" then
            -- (the dungeon and the quest's name; what comes first is in the tooltip)
            text = item.dungeon .. ": " .. questName(item.questID)
        elseif questNote(item) then
            text = questNote(item) .. "  " .. text
        end
        r.sub:SetText(text)
        color(r.sub, C.dim)
    else
        r.sub:SetText(ns.FormatMoney(math.floor(item.price + 0.5)) .. "  " .. L.UP_AH)
        color(r.sub, item.price > GetMoney() and C.warn or C.dim)
    end
    r.gain:SetText(gainText(item))
    color(r.gain, C.done)
    -- (the name ends before the gain)
    r.name:SetWidth(width - ICON - 3 * PAD - 16 - r.gain:GetStringWidth())
    r.tag:SetText(tag[1] and L[tag[1]] or slotName(A.Group(item.invType)))
    color(r.tag, c)
    -- (the second line ends before the tag, however long that is)
    r.sub:SetWidth(width - ICON - 3 * PAD - 14 - r.tag:GetStringWidth())
    fill(r.stripe, c, 0.95)
    fill(r.hl, C.hover, math.max(0.10, C.hover[4] or 0.06))
end

local function paintHead(r, line)
    local C = look()
    r.title:SetText(line.head)
    color(r.title, C.title)
    r.worn:SetText(line.note)
    color(r.worn, C.dim)
    fill(r.rule, C.rule or C.border, 0.5)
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

local function scrollTo(y)
    offset = math.max(0, math.min(maxScroll(), y))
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
end

-- Why there is nothing to list, or how far the search is.
local function message()
    if scanning then return L.AU_SCANNING end
    if job then
        -- (before the scoring, done and total count other things)
        if job.scoring and job.total > 0 then
            return L.AU_SEARCH_TITLE .. "\n" .. ("%d%%"):format(math.floor(job.done / job.total * 100))
        end
        return L.AU_SEARCH_TITLE
    end
    if problem then return L["AU_ERR_" .. problem:upper()] end
    -- (not "nothing better" while some items could not be looked at)
    if unread > 0 then return L.AU_UNREAD:format(unread) end
    return page() == "dungeons" and L.UP_NONE_DUNGEON or L.UP_NONE
end

local function footer()
    local C = look()
    local text = ""
    if job and job.scoring and job.total > 0 then
        text = L.UP_SEARCHING:format(math.floor(job.done / job.total * 100))
    elseif unread > 0 then
        text = L.AU_UNREAD:format(unread)
    elseif not A.HasPriceSource() then
        text = L.UP_NEED_AUCTIONATOR
    elseif noPrices then
        text = L.UP_NO_PRICES
    elseif age and page() == "slots" then
        text = age == 0 and L.AU_AGE_TODAY or L.AU_AGE_DAYS:format(age)
    end
    frame.age:SetText(text)
    color(frame.age, (unread > 0 or noPrices or not A.HasPriceSource() or (age and age > 1)) and C.warn or C.dim)
end

local function paint()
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
        frame:SetBackdropColor(C.bg[1], C.bg[2], C.bg[3], math.max(0.80, C.bg[4] or 1))
    end
    head.icon:SetVertexColor(C.accent[1], C.accent[2], C.accent[3])
    color(head.text, C.title or C.text)
    frame.close:SetVertexColor(C.dim[1], C.dim[2], C.dim[3])
    fill(frame.thumb, C.accent, 0.6)
    fill(frame.track, C.dim, 0.18)
    local scale, _, engine = A.Scale()
    frame.scale:SetText(scale and L.UP_SCALE:format(scale.name, engine.name) or "")
    color(frame.scale, C.dim)
    fill(frame.sep, C.rule or C.border, 0.5)

    width = math.max(MIN_WIDTH, 150 + fontSize() * 14)
    frame:SetWidth(width)
    body:SetWidth(width - 2)
    content:SetWidth(width - 2)

    local shown = page()
    local dungeons = found and #A.Dungeons(questFound or {}, filters()) or 0
    frame.tabs.slots.text:SetText(L.UP_PAGE_SLOTS)
    frame.tabs.dungeons.text:SetText(dungeons > 0 and L.UP_PAGE_DUNGEONS_N:format(dungeons) or L.UP_PAGE_DUNGEONS)
    for key, tab in pairs(frame.tabs) do
        local on = key == shown
        tab:SetWidth(tab.text:GetStringWidth() + 16)
        color(tab.text, on and (C.title or C.text) or C.dim)
        fill(tab.under, C.accent, 0.9)
        tab.under:SetShown(on)
    end

    local list = (not found) and {} or (shown == "dungeons" and dungeonLines() or slotLines())
    local line1 = textHeight(frame.probe)
    local rowH = math.max(ICON + 12, 2 * line1 + 14)
    local headH = textHeight(frame.probeTitle) + 12
    local y = 0
    for i, line in ipairs(list) do
        local r = rows[i] or makeRow(i)
        local h = line.head and headH or rowH
        r:SetHeight(h)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -y)
        r:SetPoint("TOPRIGHT", content, "TOPRIGHT", -6, -y)
        r.item = line.item
        for _, part in ipairs(r.headParts) do part:SetShown(line.head ~= nil) end
        for _, part in ipairs(r.parts) do part:SetShown(line.item ~= nil) end
        r.hl:Hide()
        if line.item then paintItem(r, line) else paintHead(r, line) end
        r:EnableMouse(line.item ~= nil)
        r:Show()
        y = y + h
    end
    for i = #list + 1, #rows do
        rows[i]:Hide()
        rows[i].item = nil
    end

    local empty = #list == 0
    frame.message:SetShown(empty)
    if empty then
        frame.message:SetText(message())
        color(frame.message, C.text)
        y = 90
    end
    local scaleNow = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    content:SetHeight(math.max(1, y))
    local tabH = line1 + 8
    local tabsAt = hh + 8 + textHeight(frame.probe) + 4
    local top = tabsAt + tabH + 4
    local foot = math.max(30, line1 + 18)
    -- As tall as fits between its top and the bars under it; a few rows at least (the clamp then lifts it).
    local room = math.min(MAX_BODY, math.floor(UIParent:GetHeight() * 0.62 / scaleNow))
    local topEdge = frame:GetTop()
    if topEdge then room = math.min(room, math.floor(topEdge - BARS / scaleNow - top - foot)) end
    local h = math.min(y, math.max(room, 3 * rowH))
    body:SetHeight(h)
    for _, tab in pairs(frame.tabs) do tab:SetHeight(tabH) end
    frame.tabs.slots:ClearAllPoints()
    frame.tabs.slots:SetPoint("TOPLEFT", PAD - 2, -tabsAt)
    frame.sep:ClearAllPoints()
    frame.sep:SetPoint("TOPLEFT", PAD, -(top - 3))
    frame.sep:SetPoint("TOPRIGHT", -PAD, -(top - 3))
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
-- The search
---------------------------------------------------------------------------
-- What the quests within reach reward: worked out again only after the quest log or the level changed.
local function questGear(level, pause)
    if questList and questLevel == level then return questList end
    local gen = questGen
    local list = ns.TrackerShare.C.questGear(level, pause)
    -- (not kept when the quest log moved meanwhile, or while the index was not there yet)
    if gen == questGen and ns.TrackerShare.C.indexState == "ready" then questList, questLevel = list, level end
    return list
end

local invalidate

-- Drops the running search. A first search's picture so far goes with it: it must not pass for a finished list.
local function cancel()
    if not job then return end
    A.Cancel("panel")
    if found == job.found then found, questFound = nil, nil end
    job, stale = nil, true
end

local function search()
    if not W.IsShown() then return end
    -- (it follows the scan's end; meanwhile the window says what is going on)
    if scanning then return paint() end
    stale, problem = false, nil
    madeWith = A.Key()
    -- The list of the last search stays up while the next one runs. A first search has none: it shows what it has
    -- found so far, now and then.
    local first, painted = found == nil, 0
    job = A.Find(function(current)
        job = current
        if first and GetTime() - painted >= PARTIAL_EVERY then
            painted = GetTime()
            if current.scoring then
                found, questFound, worn = current.found, current.questFound, current.worn
            end
            paint()
        end
    end, function(finished, result)
        job = nil
        if result == "done" then
            found, questFound, worn = finished.found, finished.questFound, finished.worn
            age = finished.age
            noPrices = not A.HasPriceSource() or finished.empty
            unread = finished.unread or 0
            -- (the server may just be slow: once more, a moment later)
            if unread == 0 then
                retried = false
            elseif not retried then
                retried = true
                invalidate()
            end
        else
            found, questFound, problem, stale = nil, nil, result, true
        end
        paint()
    end, { owner = "panel", reuse = true, quests = questGear })
    paint()
end

invalidate = function()
    stale = true
    if queued or not W.IsShown() then return end
    queued = true
    C_Timer.After(RESCAN_DELAY, function()
        queued = false
        if stale then search() end
    end)
end

local function watchScans()
    if watching or not A.HasPriceSource() then return end
    watching = true
    A.WatchScan(function(progress, completed)
        local was = scanning
        scanning = progress ~= nil
        if scanning then
            -- (nothing of ours runs while Auctionator scans)
            cancel()
            if not was and W.IsShown() then paint() end
        else
            if completed then
                A.Forget()
                stale = true
            end
            if stale then invalidate() end
            if W.IsShown() then paint() end
        end
    end)
end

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
        frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", saved.x, saved.y)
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
    head:RegisterForDrag("LeftButton")
    head:RegisterForClicks("RightButtonUp")
    head:SetScript("OnDragStart", function() frame:StartMoving() end)
    head:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        local left, top = frame:GetLeft(), frame:GetTop()
        if left and top then quests().upgradePos = { x = left, y = top } end
    end)
    -- (a right click puts it back beside the tracker)
    head:SetScript("OnClick", function()
        quests().upgradePos = nil
        place()
    end)

    frame.scale = label(frame)
    frame.scale:SetPoint("TOPLEFT", head, "BOTTOMLEFT", PAD - 1, -5)
    frame.scale:SetPoint("RIGHT", frame, "RIGHT", -PAD, 0)
    frame.sep = frame:CreateTexture(nil, "BORDER")
    frame.sep:SetHeight(1)

    -- The two pages: per slot, and the dungeon quests by dungeon.
    frame.tabs = {}
    for _, key in ipairs({ "slots", "dungeons" }) do
        local tab = CreateFrame("Button", nil, frame)
        tab.text = label(tab, QT.fonts.text, "CENTER")
        tab.text:SetPoint("CENTER")
        tab.under = tab:CreateTexture(nil, "ARTWORK")
        tab.under:SetPoint("BOTTOMLEFT", 4, 0)
        tab.under:SetPoint("BOTTOMRIGHT", -4, 0)
        tab.under:SetHeight(2)
        tab:SetScript("OnClick", function()
            quests().upgradePage = key
            offset = 0
            paint()
        end)
        frame.tabs[key] = tab
    end
    frame.tabs.dungeons:SetPoint("LEFT", frame.tabs.slots, "RIGHT", 4, 0)

    body = CreateFrame("ScrollFrame", nil, frame)
    body:SetWidth(width - 2)
    content = CreateFrame("Frame", nil, body)
    content:SetSize(width - 2, 1)
    body:SetScrollChild(content)
    body:EnableMouseWheel(true)
    body:SetScript("OnMouseWheel", function(_, delta) scrollTo(offset - delta * 40) end)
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

    frame.age = label(frame, QT.fonts.text, "RIGHT")
    frame.age:SetPoint("BOTTOMRIGHT", -PAD, 9)

    frame:SetScript("OnShow", function(self)
        for _, event in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "PLAYER_MONEY" }) do
            self:RegisterEvent(event)
        end
        if stale or madeWith ~= A.Key() then search() else paint() end
    end)
    frame:SetScript("OnHide", function(self)
        self:UnregisterAllEvents()
        for _, r in ipairs(rows) do
            if GameTooltip:IsOwned(r) then GameTooltip:Hide() end
        end
        cancel()
        -- (nothing is listened to while closed: the gear or the quests may change, so the next opening looks again)
        stale = true
    end)
    frame:SetScript("OnEvent", function(_, event)
        if event == "PLAYER_MONEY" then
            -- (selling junk changes the money once per item: one repaint a moment later)
            if moneyQueued then return end
            moneyQueued = true
            C_Timer.After(0.2, function()
                moneyQueued = false
                if W.IsShown() then paint() end
            end)
        else
            invalidate()
        end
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
    A.OnWeights(function() invalidate() end)
    local log = CreateFrame("Frame")
    for _, event in ipairs({ "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED" }) do log:RegisterEvent(event) end
    log:SetScript("OnEvent", function()
        questList, questGen = nil, questGen + 1
        if W.IsShown() then invalidate() end
    end)
    watchScans()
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

-- The key binding and "/qtp up": says why nothing opens.
function W.Command()
    if W.IsShown() or W.Enabled() then W.Toggle() else ns.say(L.UP_OFF) end
end

local key = CreateFrame("Button", "QuestTrackerProUpgradeToggle")
key:SetScript("OnClick", W.Command)

-- Follows the switch.
function W.Update()
    if frame and not W.Enabled() then
        frame:Hide()
        found, questFound, stale = nil, nil, true
    end
    ns.QT_Refresh()
end

-- The tracker's look changed (theme, font size).
function W.Restyle()
    skinned = false
    if not W.IsShown() then return end
    place()
    paint()
end

-- Back beside the tracker (the options' "reset positions").
function W.ResetPosition()
    quests().upgradePos = nil
    if W.IsShown() then place() end
end
