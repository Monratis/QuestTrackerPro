-- Quest Tracker Pro: the level-up screen. A small soft dark panel with the character's face in a glowing ring: the biggest gear upgrades now
-- within reach (auction, quest and dungeon quest rewards: the upgrade window's own search, run ahead of the level),
-- the class spells to train as a row of icons, and what opens with the level. Coloured by the theme's accent.
-- /qb levelup shows it again, or a sample. Textures: tools/gen_levelup_art.py.
--
-- Cost: nothing until a level up; the panel is built the first time it shows, and moves by the game's own
-- animations. In combat it waits for the fight's end. The gear search is Auction/Shared.lua's (a little each frame).
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError or not QT.look then return end

local U = {}
ns.LevelUp = U

local FACE, WIDTH, PAD = 64, 300, 14
local SHRINK = 0.7  -- the card is laid out at full size and drawn this much smaller
local SPELL_ICON, GEAR_ROW = 25, 32
local SPELLS_SHOWN, GEAR_SHOWN, DUNGEONS_SHOWN = 9, 3, 2
local STAYS = 20    -- seconds on screen; the mouse on it holds it
local AFTER = 6     -- seconds it stays once the mouse or the controller has left
local PAD_STAYS = 35 -- on screen with a controller: View has to be held first
local FADE = 1.5    -- the last seconds it fades
local LONGEST = 45  -- and never longer than this, whatever rests on it
local AHEAD_EVERY = 60 -- seconds between two looks whether the next level's upgrades are still at hand
local MEDIA = "Interface\\AddOns\\QuestTrackerPro\\Media\\"

local frame
local pool, used = { text = {}, line = {}, row = {} }, { text = 0, line = 0, row = 0 }
local gains  -- the level ups not shown yet: { level, from, talents }
local last   -- the panel shown last, for /qb levelup
local queued, closeAt, shownAt, watching = false, 0, 0, false

local function quests() return ns.InitDB().quests end

function U.Enabled()
    return quests().levelUpScreen == true and not (ns.Conflicts and ns.Conflicts.Yields("levelUp"))
end

local function plain(v)
    if issecretvalue and issecretvalue(v) then return nil end
    return type(v) == "number" and v or nil
end

function U.Shown()
    return frame ~= nil and frame:IsShown() and true or false
end

---------------------------------------------------------------------------
-- What the panel says
---------------------------------------------------------------------------
-- The spells the trainer has for the player now (those of the levels just reached first), and what opens soon.
local function spells(data)
    local T = ns.Trainer
    if not (T and T.Enabled()) then return nil end
    local out = { now = {}, soon = {}, fresh = 0, cost = 0, soonCost = 0 }
    local older = {}
    for _, group in ipairs(T.Groups("")) do
        if group.key == "available" then
            for _, entry in ipairs(group.entries) do
                local list = (entry.level > data.from and entry.level <= data.level) and out.now or older
                list[#list + 1] = entry
                out.cost = out.cost + (entry.price or 0)
            end
        elseif group.key == "soon" then
            for _, entry in ipairs(group.entries) do
                out.soon[#out.soon + 1] = entry
                out.soonCost = out.soonCost + (entry.price or 0)
            end
        end
    end
    out.fresh = #out.now
    for _, entry in ipairs(older) do out.now[#out.now + 1] = entry end
    return out
end

-- The upgrade search's result that answers for this level: the one made ahead, else the running list's.
local function searched(level)
    local S = ns.Auction and ns.Auction.Shared
    if not S then return nil end
    local ahead = S.AheadFor and S.AheadFor(level)
    if ahead then return ahead end
    if S.found and (S.level or 0) >= level then return S end
    -- (made ahead, but the weights or the prices moved since: shown until the new search is in)
    return S.AheadStale and S.AheadStale(level) or nil
end

-- The quick look at the level up: the gear worn now (only a changed slot is scored again).
local function wornNow(before)
    local A = ns.Auction
    local scorer = A.Scorer and A.Scorer()
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local worn = {}
    for slot = 1, 18 do
        local link = slot ~= 4 and GetInventoryItemLink("player", slot)
        if link then
            local had = before and before[slot]
            if had and had.link == link then
                worn[slot] = had
            elseif scorer then
                local itemID, _, _, invType = getInstant(link)
                worn[slot] = { score = scorer(link) or 0, itemID = itemID, invType = invType, link = link }
            end
        end
    end
    -- (the better item the search found in the bags is still the one to beat)
    for slot, had in pairs(before or {}) do
        if had.bag and (not worn[slot] or had.score > worn[slot].score) then worn[slot] = had end
    end
    return worn
end

-- The biggest upgrades within reach at this level, one per slot: rewards of quests and dungeon quests, and auctions
-- the player can pay for. `missing` without an addon that scores gear; `pending` while there is no result for this
-- level yet.
local function upgrades(data)
    local A = ns.Auction
    local S = A and A.Shared
    if not (S and A.CanScore) then return nil end
    if not A.CanScore() then return { missing = true } end
    local result = searched(data.level)
    if not result then
        if S.problem then return nil end
        return { pending = true }
    end
    local worn, money = wornNow(result.worn), GetMoney()
    local dual = CanDualWield and CanDualWield()
    local all = {}
    local function add(item)
        -- (still an upgrade over what is worn, and wearable now that the level is there)
        -- (a set keeps the gain it was found with: neither half says it alone)
        -- (a set of a later level, from a list made with "Levels ahead", is not for now)
        if item.partner then
            local level = UnitLevel("player")
            if (item.required or 0) > level or (item.partner.required or 0) > level then return end
        end
        if not item.extra and not item.partner then
            local delta, base = A.Compare(item, worn, dual)
            if not delta or delta <= 0.001 then return end
            item.delta, item.pct = delta, A.Percent(delta, base, worn)
            if A.Wearable and A.Wearable(item.link) == false then return end
        end
        all[#all + 1] = item
    end
    for _, item in ipairs(result.found or {}) do
        if A.Cost(item) <= money then add(item) end
    end
    -- (a quest handed in since the list was made rewards nothing any more)
    for _, item in ipairs(result.questFound or {}) do
        -- (boss drops are the upgrade window's: nothing to say about them here)
        if not item.boss and not (QT.done and QT.done(item.questID)) then add(item) end
    end
    local out = {}
    for _, group in ipairs(A.Rows(all, { minGain = 0, topN = 0 })) do out[#out + 1] = group.items[1] end
    table.sort(out, function(a, b)
        if a.delta ~= b.delta then return a.delta > b.delta end
        return a.link < b.link
    end)
    return out
end

local function sourceText(item)
    if not item.questID then return L.LU_AUCTION:format(ns.FormatMoney(ns.Auction.Cost(item))), "shop" end
    if item.dungeon then return L.LU_DUNGEON_SOURCE:format(item.dungeon), "purple" end
    local name = QT.field and QT.db and QT.field(QT.db.Quest, item.questID, "name")
    return L.LU_QUEST:format(name or ("#" .. item.questID)), "info"
end

-- Dungeons of the player's level they have not been to (the Dungeon Journal's ranges); the ones just opened first.
local function dungeons(data)
    local S = ns.TrackerShare
    local plan = S and S.C and S.C.dungeonPlan and S.C.dungeonPlan(data.level)
    local seen = ns.InitDB().quests.dungeonsSeen or {}
    local out = {}
    for _, key in ipairs(plan and plan.order or {}) do
        local g = plan.groups[key]
        if g.fits and not g.been and not seen[g.key] then
            out[#out + 1] = { label = g.label, lo = g.lo, hi = g.hi, new = g.lo > data.from }
        end
    end
    table.sort(out, function(a, b)
        if a.new ~= b.new then return a.new end
        if a.lo ~= b.lo then return a.lo > b.lo end
        return a.label < b.label
    end)
    return out
end

-- The last level's time and what filled it (Pace.lua keeps them; only what was played with the addon on).
local function lastLevel(data)
    local db = ns.InitDB()
    local split = db.pace and db.pace.levels and db.pace.levels[data.level - 1]
    if type(split) ~= "table" or (split.seconds or 0) < 60 or not ns.Pace then return nil end
    return L.LU_TIME:format(ns.Pace.Duration(split.seconds), split.kills or 0, split.quests or 0)
end

local function zoneHint(data)
    if not (ns.Next and QT.playerPos) then return nil end
    local pos = QT.playerPos()
    if not pos then return nil end
    local zone = ns.Next.List(pos, data.level)[1]
    return zone and L.LU_ZONE:format(zone.name, zone.count, zone.hub.label) or nil
end

---------------------------------------------------------------------------
-- Drawing: texts, rules and item rows are taken from pools and laid out top to bottom
---------------------------------------------------------------------------
local function setFont(fs, extra)
    local file, size, flags = _G[QT.fonts.text]:GetFont()
    size = math.max(10, math.floor((size or 12) + extra + 1.5))
    fs:SetFont(file or STANDARD_TEXT_FONT, size, flags or "")
    fs:SetShadowOffset(1, -1)
    fs:SetShadowColor(0, 0, 0, 1)
    return size
end

-- A line of text `extra` points larger than the tracker's, in the space from x.
local function text(value, extra, c, y, x, width, justify)
    used.text = used.text + 1
    local fs = pool.text[used.text]
    if not fs then
        fs = frame:CreateFontString(nil, "OVERLAY", QT.fonts.text)
        pool.text[used.text] = fs
    end
    local size = setFont(fs, extra)
    fs:SetJustifyH(justify or "CENTER")
    fs:SetWordWrap(false)
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", x, -y)
    fs:SetWidth(width)
    fs:SetText(value)
    fs:SetTextColor(c[1], c[2], c[3], 1)
    fs:Show()
    return size
end

local function rule(c, y, width, alpha, x)
    used.line = used.line + 1
    local t = pool.line[used.line]
    if not t then
        t = frame:CreateTexture(nil, "ARTWORK")
        t:SetTexture(MEDIA .. "LuLine")
        t:SetBlendMode("ADD")
        pool.line[used.line] = t
    end
    t:ClearAllPoints()
    t:SetPoint("CENTER", frame, "TOPLEFT", x or WIDTH / 2, -y)
    t:SetSize(width, 9)
    t:SetVertexColor(c[1], c[2], c[3], alpha or 1)
    t:Show()
end

-- A section's name between two short rules that fade away from it.
local function heading(value, accent, y)
    local size = text(value, 0, accent, y, PAD, WIDTH - PAD * 2)
    local fs = pool.text[used.text]
    local named = fs.GetStringWidth and fs:GetStringWidth() or 0
    local side = math.floor((WIDTH - PAD * 2 - named) / 2) - 8
    if side >= 16 then
        local middle = y + size / 2 + 1
        rule(accent, middle, side, 0.55, PAD + side / 2)
        rule(accent, middle, side, 0.55, WIDTH - PAD - side / 2)
    end
    return y + size + 8
end

local paint

local function tooltip(row)
    if row.entry then return ns.TrainerPage.Tooltip(row, row.entry, "ANCHOR_RIGHT") end
    local item = row.item
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink(item.shownLink or item.link)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine((sourceText(item)), 1, 0.82, 0, true)
    GameTooltip:Show()
end

local function clicked(row, button)
    if row.entry then
        if ns.TrainerPage.Click(row.entry, button) and last then
            GameTooltip:Hide()
            paint(last)
        end
        return
    end
    local item = row.item
    if button == "RightButton" then return end
    if IsShiftKeyDown() then
        ns.TrainerPage.Link(item.shownLink or item.link)
        return
    end
    local W = ns.UpgradeWindow
    if W and W.GearEnabled() and not W.IsShown() then
        frame:Hide()
        W.Toggle()
    end
end

local function button(height)
    used.row = used.row + 1
    local b = pool.row[used.row]
    if not b then
        b = CreateFrame("Button", nil, frame)
        b.back = b:CreateTexture(nil, "BACKGROUND")
        b.back:SetAllPoints()
        b.edge = b:CreateTexture(nil, "BORDER")
        b.art = b:CreateTexture(nil, "ARTWORK")
        b.art:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        b.edge:SetPoint("TOPLEFT", b.art, -1, 1)
        b.edge:SetPoint("BOTTOMRIGHT", b.art, 1, -1)
        b.over = b:CreateTexture(nil, "HIGHLIGHT")
        b.over:SetAllPoints()
        b.over:SetColorTexture(1, 1, 1, 0.07)
        for _, key in ipairs({ "name", "note", "right" }) do
            b[key] = b:CreateFontString(nil, "OVERLAY", QT.fonts.text)
            b[key]:SetWordWrap(false)
        end
        b.name:SetJustifyH("LEFT")
        b.note:SetJustifyH("LEFT")
        b.right:SetJustifyH("RIGHT")
        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        b:SetScript("OnEnter", tooltip)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b:SetScript("OnClick", clicked)
        pool.row[used.row] = b
    end
    b.entry, b.item = nil, nil
    b.back:SetColorTexture(0, 0, 0, 0)
    b.art:ClearAllPoints()
    b.art:SetPoint("LEFT", 3, 0)
    b.art:SetSize(height, height)
    b.name:ClearAllPoints()
    b.note:ClearAllPoints()
    b.right:ClearAllPoints()
    b.name:SetText("")
    b.note:SetText("")
    b.right:SetText("")
    b:ClearAllPoints()
    b:Show()
    return b
end

-- A spell: its icon alone (name, price and clicks as on the Spells page).
local function spellIcon(entry, fresh, soon, accent, x, y)
    local b = button(SPELL_ICON)
    b.entry = entry
    b:SetSize(SPELL_ICON + 2, SPELL_ICON + 2)
    b:SetPoint("TOPLEFT", x, -y)
    b.art:SetTexture(entry.icon)
    b.edge:SetColorTexture(accent[1], accent[2], accent[3], fresh and 1 or (soon and 0.45 or 0.25))
end

local function gearRow(item, C, y)
    local b = button(GEAR_ROW - 6)
    b.item = item
    b:SetSize(WIDTH - PAD * 2, GEAR_ROW)
    b:SetPoint("TOPLEFT", PAD, -y)
    b.art:SetTexture(item.icon)
    setFont(b.name, 0)
    setFont(b.note, -2)
    setFont(b.right, 0)
    local r, g, bl = 1, 1, 1
    if GetItemQualityColor and item.quality then r, g, bl = GetItemQualityColor(item.quality) end
    b.edge:SetColorTexture(r, g, bl, 0.9)
    b.back:SetColorTexture(1, 1, 1, 0.035)
    b.right:SetPoint("RIGHT", -6, 0)
    b.name:SetPoint("BOTTOMLEFT", b.art, "RIGHT", 7, 0)
    b.name:SetPoint("RIGHT", b, "RIGHT", -48, 0)
    b.name:SetText(item.name or "")
    b.name:SetTextColor(r, g, bl)
    local source, key = sourceText(item)
    local c = C[key] or C.text
    b.note:SetPoint("TOPLEFT", b.art, "RIGHT", 7, -1)
    b.note:SetPoint("RIGHT", b, "RIGHT", -48, 0)
    b.note:SetText(source)
    b.note:SetTextColor(c[1], c[2], c[3])
    -- (as the upgrade window says it: a quiver by its extra speed, else percent, else an empty slot)
    local gain = L.LU_EMPTY_SLOT
    if item.extra and item.extra ~= "ammo" then
        gain = ("+%d"):format(math.floor(item.delta + 0.5))
    elseif item.pct then
        gain = ns.Auction.PercentText(item.pct)
    end
    b.right:SetText(gain)
    b.right:SetTextColor(C.done[1], C.done[2], C.done[3])
end

local function spellSection(list, accent, light, C, y)
    local items = #list.now > 0 and list.now or list.soon
    local soon = #list.now == 0
    local cost = soon and list.soonCost or list.cost
    y = heading((soon and L.LU_SOON or L.LU_ABILITIES):format(#items), light, y)
    -- (more than fit: the last place says how many are left)
    local shown = #items > SPELLS_SHOWN and SPELLS_SHOWN - 1 or #items
    local step = SPELL_ICON + 6
    local places = shown + (#items > shown and 1 or 0)
    local left = math.floor((WIDTH - places * step + 6) / 2)
    for i = 1, shown do
        spellIcon(items[i], not soon and i <= list.fresh, soon, accent, left + (i - 1) * step, y)
    end
    if #items > shown then
        text("+" .. (#items - shown), 1, C.dim, y + 6, left + shown * step, SPELL_ICON)
    end
    y = y + SPELL_ICON + 8
    return y + text(L.LU_TOTAL:format(ns.FormatMoney(cost)), -1, soon and C.dim or C.text, y, PAD, WIDTH - PAD * 2) + 10
end

-- The arrow of the title bar, for a list that was not ready: opens the upgrade window (switching it on if it is off).
local function openLater()
    local W = ns.UpgradeWindow
    if not W then return end
    GameTooltip:Hide()
    if quests().upgradeWindow ~= true then
        quests().upgradeWindow = true
        W.Update()
    end
    frame:Hide()
    quests().upgradePage = "slots"
    if not W.IsShown() then W.Toggle() end
end

local function buildLater()
    local b = ns.ArrowBadge(frame, 26)
    b:SetScript("OnClick", openLater)
    b:SetScript("OnEnter", function(self)
        self.paint(true, QT.look().done)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(L.UP_BUTTON)
        GameTooltip:AddLine(L.LU_OPEN_LATER, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function(self)
        self.paint(false, QT.look().done)
        GameTooltip:Hide()
    end)
    b:Hide()
    b.padStart = true -- (shown only where the gear would be)
    frame.later = b
end

-- Without Pawn or GearQuest nothing can score gear: a button for each, which gives its page's address to copy
-- (the game opens no web pages).
local SCORERS = {
    { "Pawn", "https://www.curseforge.com/wow/addons/pawn" },
    { "GearQuest", "https://www.curseforge.com/wow/addons/gearquest-forever" },
}

local function buildLinks()
    frame.links = {}
    local width = (WIDTH - PAD * 2 - 8) / 2
    for i, addon in ipairs(SCORERS) do
        local b = CreateFrame("Button", nil, frame)
        b:SetSize(width, 22)
        b.back = b:CreateTexture(nil, "BORDER")
        b.back:SetAllPoints()
        b.over = b:CreateTexture(nil, "HIGHLIGHT")
        b.over:SetAllPoints()
        b.over:SetColorTexture(1, 1, 1, 0.1)
        b.label = b:CreateFontString(nil, "OVERLAY", QT.fonts.text)
        b.label:SetPoint("CENTER")
        b.left = PAD + (i - 1) * (width + 8)
        b:SetScript("OnClick", function()
            GameTooltip:Hide()
            frame:Hide() -- (the box with the address opens where the card stands)
            if ns.ShowLink then ns.ShowLink(addon[1], addon[2]) end
        end)
        b.label:SetText(addon[1])
        b:Hide()
        b.padStart = i == 1
        frame.links[i] = b
    end
end

local function gearSection(found, light, C, y)
    y = heading(L.LU_UPGRADES, light, y)
    if found.missing then
        local wide = WIDTH - PAD * 2
        y = y + text(L.LU_NEED_SCORER, -1, C.text, y, PAD, wide) + 3
        y = y + text(L.LU_GET_HERE, -2, C.dim, y, PAD, wide) + 6
        local accent = C.accent
        for _, b in ipairs(frame.links) do
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", b.left, -y)
            setFont(b.label, 0)
            b.back:SetColorTexture(accent[1], accent[2], accent[3], 0.2)
            b:Show()
        end
        return y + 22 + 8
    end
    if found.pending then
        local b = frame.later
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", PAD + 4, -(y + 2))
        b.paint(false, C.done)
        b:Show()
        local x, wide = PAD + 42, WIDTH - PAD * 2 - 42
        local h = text(L.LU_NOT_READY, -1, C.text, y + 1, x, wide, "LEFT")
        h = h + text(L.LU_OPEN_LATER, -2, C.dim, y + h + 3, x, wide, "LEFT") + 3
        return y + math.max(h, 30) + 8
    end
    if #found == 0 then
        return y + text(L.LU_NO_UPGRADES, -1, C.dim, y, PAD, WIDTH - PAD * 2) + 8
    end
    -- (the three biggest, then listed by the gain they show: an empty slot first)
    local shown = {}
    for i = 1, math.min(#found, GEAR_SHOWN) do shown[i] = found[i] end
    table.sort(shown, function(a, b)
        local pa, pb = a.pct or math.huge, b.pct or math.huge
        if pa ~= pb then return pa > pb end
        return a.delta > b.delta
    end)
    for _, item in ipairs(shown) do
        gearRow(item, C, y)
        y = y + GEAR_ROW + 4
    end
    return y + 4
end

-- What the talent plan (Monra UI) did with the new points: what it took by itself (or by the button), else what comes next.
local heard -- the plan tells the screen when it spent points
local function talentPlan(data, C, y, wide)
    local T = _G.MonraUITalentPlan
    if not T then return 0 end
    if not heard then
        heard = true
        T.OnLearned(function() U.Refresh() end)
    end
    local start = y
    y = y + 5
    local got, auto = T.Recent()
    if #got > 0 then
        y = y + text(auto and L.LU_TALENT_AUTO or L.LU_TALENT_PLAN, -1, C.dim, y, PAD, wide) + 2
        for _, t in ipairs(got) do
            local line = ("|T%s:14|t  %s  %d/%d"):format(t.icon or 134400, t.name, t.rank or 1, t.max or 1)
            y = y + text(line, 0, C.done, y, PAD, wide) + 2
        end
    elseif (data.talents or 0) > 0 then
        local nxt = T.Next()
        if nxt then
            local line = ("|T%s:14|t  %s"):format(nxt.icon or 134400, nxt.name)
            y = y + text(L.LU_TALENT_NEXT, -1, C.dim, y, PAD, wide) + 2
            y = y + text(line, 0, C.info, y, PAD, wide) + 2
        end
    end
    -- (nothing to say: no gap either)
    return y > start + 5 and y - start + 3 or 0
end

function paint(data)
    local C = QT.look()
    local accent = C.accent
    local light = { accent[1] * 0.6 + 0.4, accent[2] * 0.6 + 0.4, accent[3] * 0.6 + 0.4 }
    used.text, used.line, used.row = 0, 0, 0

    frame.ground:SetVertexColor(0.02 + accent[1] * 0.05, 0.02 + accent[2] * 0.05, 0.03 + accent[3] * 0.05, 1)
    frame.rays:SetVertexColor(accent[1], accent[2], accent[3], 0.6)
    frame.halo:SetVertexColor(light[1], light[2], light[3], 1)
    for _, spark in ipairs(frame.sparks) do spark:SetVertexColor(light[1], light[2], light[3], 1) end

    local list = spells(data)
    local found = upgrades(data)

    -- the face sits on the panel's top edge; the level under it
    local wide = WIDTH - PAD * 2
    local y = FACE + 22
    y = y + text(L.LU_LEVEL:format(data.level), 10, light, y, PAD, wide) + 6
    local took = lastLevel(data)
    if took then y = y + text(took, -1, C.dim, y, PAD, wide) + 4 end
    if (data.talents or 0) > 0 then y = y + text(L.LU_TALENT:format(data.talents), 1, C.done, y, PAD, wide) + 2 end
    y = y + talentPlan(data, C, y, wide)
    y = y + 10

    frame.later:Hide()
    for _, b in ipairs(frame.links) do b:Hide() end
    if found then y = gearSection(found, light, C, y) end
    if list and (#list.now > 0 or #list.soon > 0) then y = spellSection(list, accent, light, C, y) end

    -- (not for an earlier level shown again: it would replace the tracker's own lists for this level)
    local open, zone = {}, nil
    if data.level >= (plain(UnitLevel("player")) or data.level) then
        open, zone = dungeons(data), zoneHint(data)
    end
    if #open > 0 then
        y = heading(L.LU_DUNGEONS, light, y)
        for i = 1, math.min(#open, DUNGEONS_SHOWN) do
            local g = open[i]
            local line = (g.new and L.LU_DUNGEON_NEW or L.LU_DUNGEON):format(g.label, g.lo, g.hi)
            y = y + text(line, -1, g.new and C.done or C.purple, y, PAD, WIDTH - PAD * 2) + 3
        end
        y = y + 4
    end
    if zone then y = y + text(zone, -1, C.info, y, PAD, WIDTH - PAD * 2) + 6 end

    frame.timer:ClearAllPoints()
    frame.timer:SetPoint("CENTER", frame, "TOPLEFT", WIDTH / 2, -(y + 4))
    frame.timer:SetVertexColor(accent[1], accent[2], accent[3], 0.9)
    y = y + 14

    for i = used.text + 1, #pool.text do pool.text[i]:Hide() end
    for i = used.line + 1, #pool.line do pool.line[i]:Hide() end
    for i = used.row + 1, #pool.row do pool.row[i]:Hide() end
    frame:SetSize(WIDTH, y)
    -- (with a controller: the best upgrade first, else the first spell; the card itself is a stop only when there is
    -- nothing else on it, so that B can still close it)
    if pool.row[1] then pool.row[1].padStart = true end
    frame.padSkip = used.row > 0 or found ~= nil and (found.pending or found.missing) or false
    -- (a low screen or a large UI scale: the whole panel shrinks to fit)
    local room = (UIParent:GetHeight() or 768) - 90
    frame:SetScale(math.min((MonraScale and MonraScale.Get() or 1) * SHRINK, room / y))
end

---------------------------------------------------------------------------
-- The panel
---------------------------------------------------------------------------
local function close()
    if frame then frame:Hide() end
end

-- A looping animation of one texture: what = "Rotation" or "Alpha".
local function loop(region, what, duration, setup, looping)
    local group = region:CreateAnimationGroup()
    local a = group:CreateAnimation(what)
    a:SetDuration(duration)
    setup(a)
    group:SetLooping(looping)
    frame.loops[#frame.loops + 1] = group
end

local function art(parent, layer, file, size, x, y)
    local t = parent:CreateTexture(nil, layer)
    t:SetTexture(MEDIA .. file)
    t:SetBlendMode("ADD")
    t:SetSize(size, size)
    t:SetPoint("CENTER", parent, "TOP", x, y)
    return t
end

-- The face: the character's circular portrait in a black disc (clipped to the glowing ring).
local function buildFace()
    local centre = -(FACE / 2 + 6)
    frame.rays = art(frame, "BORDER", "LuRays", FACE * 2.7, 0, centre)
    loop(frame.rays, "Rotation", 90, function(a) a:SetDegrees(360) end, "REPEAT")

    -- Dot.tga's disc spans ~81% of its box, so 1.24x matches LuHalo's inner ring without a gap.
    local disc = frame:CreateTexture(nil, "ARTWORK")
    disc:SetTexture(MEDIA .. "Dot")
    disc:SetSize(FACE * 1.24, FACE * 1.24)
    disc:SetPoint("CENTER", frame, "TOP", 0, centre)
    disc:SetVertexColor(0, 0, 0, 1)

    frame.portrait = frame:CreateTexture(nil, "OVERLAY")
    frame.portrait:SetSize(FACE, FACE)
    frame.portrait:SetPoint("CENTER", frame, "TOP", 0, centre)
    if frame.CreateMaskTexture and frame.portrait.AddMaskTexture then
        local mask = frame:CreateMaskTexture()
        mask:SetTexture(MEDIA .. "Dot", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        mask:SetSize(FACE * 1.23, FACE * 1.23)
        mask:SetPoint("CENTER", frame, "TOP", 0, centre)
        frame.portrait:AddMaskTexture(mask)
    end

    local over = CreateFrame("Frame", nil, frame)
    over:SetAllPoints()
    over:SetFrameLevel(frame:GetFrameLevel() + 3)
    frame.halo = art(over, "ARTWORK", "LuHalo", FACE * 2, 0, centre)

    -- a few twinkles round the face
    local places = { { -56, -16, 11 }, { 50, -10, 8 }, { -44, -64, 7 }, { 60, -52, 11 }, { -82, -38, 6 },
        { 86, -28, 7 }, { 40, -74, 5 }, { -68, -6, 5 } }
    frame.sparks = {}
    for i, at in ipairs(places) do
        local spark = art(over, "OVERLAY", "Star", at[3], at[1], at[2])
        frame.sparks[i] = spark
        loop(spark, "Alpha", 0.7 + (i % 4) * 0.35, function(a)
            a:SetFromAlpha(0.05)
            a:SetToAlpha(0.9)
        end, "BOUNCE")
    end
end

local function setFace()
    if frame and frame.portrait and SetPortraitTexture then
        pcall(SetPortraitTexture, frame.portrait, "player")
    end
end

-- On this client "Level Up" is one of the event toasts. It is ended by its own hide
-- animation from its last hundredth of a second, so Blizzard's code finishes it and moves its queue on (no taint).
local function endLevelToast()
    local kind = Enum and Enum.EventToastEventType and Enum.EventToastEventType.LevelUp
    local current = _G.TopBannerMgr and _G.TopBannerMgr.currentBanner
    local f = current and current.frame
    if not (kind and f and f:GetParent() == _G.EventToastManagerFrame and f.hideAutomatically) then return end
    if f.ShouldSuppressAnimOut and f:ShouldSuppressAnimOut() then return end
    if not (f.toastInfo and f.toastInfo.eventType == kind) then return end
    local hide, shows = f.hideAnim, f.showAnim
    if not hide or hide:IsPlaying() then return end
    if shows then shows:Stop() end
    local duration = hide:GetDuration() or 0
    hide:Play(false, duration > 0.02 and duration - 0.01 or 0)
end

-- The tracker's notifications share the top of the screen: they wait while the card is up.
local function holdToasts(hold)
    local C = ns.TrackerShare and ns.TrackerShare.C
    if C and C.holdToasts then C.holdToasts(hold) end
end

local function build()
    if frame then return end
    frame = CreateFrame("Frame", "QuestTrackerProLevelUp", UIParent)
    frame:SetFrameStrata("FULLSCREEN_DIALOG") -- (above the toasts, which share the top of the screen)
    frame:SetPoint("TOP", UIParent, "TOP", 0, -90 / SHRINK) -- (offsets are scaled with the frame)
    frame:SetSize(WIDTH, 200)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:Hide()
    if UISpecialFrames then table.insert(UISpecialFrames, "QuestTrackerProLevelUp") end
    if ns.PadWindow then
        ns.PadWindow(frame, { beside = true, withRoot = true, onCancel = close, prompts = {
            { key = "A", label = "Select" }, { key = "X", label = "Ignore spell" }, { key = "B", label = "Close" } } })
    end

    -- (soft to every side: it reaches past the panel, so that the texts stand on its solid middle)
    frame.ground = frame:CreateTexture(nil, "BACKGROUND")
    frame.ground:SetTexture(MEDIA .. "LuSoft")
    frame.ground:SetPoint("TOPLEFT", -40, -(FACE / 2 - 18))
    frame.ground:SetPoint("BOTTOMRIGHT", 40, -22)

    -- (runs down to the middle until the card closes; held while the mouse is on it)
    frame.timer = frame:CreateTexture(nil, "ARTWORK")
    frame.timer:SetTexture(MEDIA .. "LuLine")
    frame.timer:SetBlendMode("ADD")
    frame.timer:SetSize(WIDTH * 0.92, 9)

    frame.loops = {}
    buildFace()
    buildLater()
    buildLinks()

    local x = CreateFrame("Button", nil, frame)
    x.padSkip = true -- B closes
    x:SetSize(20, 20)
    x:SetPoint("TOPRIGHT", -10, -(FACE / 2 + 10))
    x.text = x:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    x.text:SetPoint("CENTER")
    x.text:SetText("x")
    x.text:SetTextColor(0.65, 0.65, 0.65)
    x:SetScript("OnClick", close)
    x:SetScript("OnEnter", function(self) self.text:SetTextColor(1, 0.35, 0.35) end)
    x:SetScript("OnLeave", function(self) self.text:SetTextColor(0.65, 0.65, 0.65) end)

    frame:SetScript("OnMouseUp", function(_, button)
        if button == "RightButton" then close() end
    end)
    -- a short fade in
    local fade = frame:CreateAnimationGroup()
    local alpha = fade:CreateAnimation("Alpha")
    alpha:SetFromAlpha(0)
    alpha:SetToAlpha(1)
    alpha:SetDuration(0.5)
    frame.fade = fade
    -- closes by itself; held a little while the mouse is on it, never past LONGEST
    frame:SetScript("OnUpdate", function(self)
        local now = GetTime()
        if self:IsMouseOver() then closeAt = math.max(closeAt, now + AFTER) end
        -- (never closes under the controller's hands)
        local pad = _G.MonraGamepad
        if pad and pad.HasPad and pad.HasPad(self) then
            closeAt = math.max(closeAt, now + AFTER)
            shownAt = math.max(shownAt, now + AFTER - LONGEST)
        end
        local ends = math.min(closeAt, shownAt + LONGEST)
        if now >= ends then
            self:Hide()
        else
            self:SetAlpha(math.min(1, (ends - now) / FADE))
            self.timer:SetWidth(WIDTH * 0.92 * math.max(0.01, math.min(1, (ends - now) / STAYS)))
        end
    end)
    frame:SetScript("OnHide", function(self)
        self:UnregisterAllEvents()
        for _, group in ipairs(self.loops) do group:Stop() end
        if not self:IsShown() then holdToasts(false) end
        -- (closed: the gear search stops again unless the upgrade window or the auction tab has it on)
        local S = ns.Auction and ns.Auction.Shared
        if S and not self:IsShown() then
            S.Update()
            S.Pace()
        end
    end)
    -- (the game's own "Level Up" banner says the same, right under the card: it gives way)
    local function quietBanner()
        if not frame:IsShown() then return end
        local b = _G.LevelUpDisplay
        if b and b.IsShown and b:IsShown() then b:Hide() end
        endLevelToast()
    end
    if _G.LevelUpDisplay and _G.LevelUpDisplay.HookScript then
        _G.LevelUpDisplay:HookScript("OnShow", quietBanner)
    end
    if hooksecurefunc then
        for _, name in ipairs({ "TopBannerManager_Show", "TopBannerManager_BannerFinished" }) do
            if type(_G[name]) == "function" then hooksecurefunc(name, quietBanner) end
        end
    end
    frame:SetScript("OnShow", function(self)
        for _, group in ipairs(self.loops) do group:Play() end
        holdToasts(true)
        quietBanner()
    end)
    frame:SetScript("OnEvent", function(self, event, unit)
        if event == "UNIT_PORTRAIT_UPDATE" then
            if unit == "player" then setFace() end
            return
        end
        self:Hide() -- (out of the way when a fight starts)
    end)
end

-- The gear search came in while the panel is up.
local function watch()
    local S = ns.Auction and ns.Auction.Shared
    if watching or not S then return end
    watching = true
    S.Watch({
        shown = function() return frame and frame:IsShown() or false end,
        changed = function(what)
            if not (frame and frame:IsShown()) or not last then return end
            if what ~= "done" then return end
            closeAt = math.max(closeAt, GetTime() + STAYS / 2)
            paint(last)
        end,
    })
end

local function show(data)
    build()
    watch()
    last = data
    shownAt = GetTime()
    local pad = _G.MonraGamepad
    local withPad = pad and pad.IsGamepadStyle and pad.IsGamepadStyle()
    closeAt = shownAt + (withPad and PAD_STAYS or STAYS)
    frame:RegisterEvent("PLAYER_REGEN_DISABLED")
    frame:RegisterEvent("UNIT_PORTRAIT_UPDATE")
    frame:SetAlpha(1)
    frame:Show()
    paint(data)
    setFace()
    if frame.fade then frame.fade:Play() end
    -- (the gear list for this level: started or hurried up unless already searched ahead; redrawn when done)
    local A = ns.Auction
    if A and A.Shared and A.CanScore and A.CanScore()
        and not (A.Shared.AheadFor and A.Shared.AheadFor(data.level)) then
        A.Shared.Open()
    end
end

-- The talent plan spent points while the screen is up: it shows them.
function U.Refresh()
    if frame and frame:IsShown() and last then paint(last) end
end

-- /qb levelup: the last level up again, or a sample at the player's level.
function U.Preview()
    local level = plain(UnitLevel("player")) or 10
    show(last or { level = level, from = level - 1, talents = 1 })
    -- (asked for by the player: the controller drives it at once; a frame later, when the navigation is attached)
    local pad = _G.MonraGamepad
    if pad and pad.GivePad and pad.IsGamepadStyle and pad.IsGamepadStyle() and C_Timer then
        C_Timer.After(0.1, function()
            if frame:IsShown() then pad.GivePad(frame) end
        end)
    end
end

---------------------------------------------------------------------------
-- Level up
---------------------------------------------------------------------------
local events = CreateFrame("Frame")

-- The next level's upgrades are searched for ahead (quietly, once).
local function lookAhead(delay)
    C_Timer.After(delay, function()
        local S = ns.Auction and ns.Auction.Shared
        if S and S.Ahead then S.Ahead() end
    end)
end
U.LookAhead = lookAhead

local function present()
    queued = false
    if not gains then return end
    if InCombatLockdown and InCombatLockdown() then
        events:RegisterEvent("PLAYER_REGEN_ENABLED")
        return
    end
    local data = gains
    gains = nil
    show(data)
    lookAhead(45)
end

local function visit()
    local S = ns.TrackerShare
    local key = S and S.C and S.C.currentJournalDungeon and S.C.currentJournalDungeon()
    if not key then return end
    local q = quests()
    q.dungeonsSeen = q.dungeonsSeen or {}
    q.dungeonsSeen[key] = true
end

-- (a moment later: the trainer's list has caught up)
local function presentSoon()
    if queued then return end
    queued = true
    C_Timer.After(1.5, present)
end

events:RegisterEvent("PLAYER_LEVEL_UP")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
local loggedIn = false
-- The next level's list is kept at hand: a talent, new weights, a late scoring addon or a cancelled search would
-- else leave it missing at the level up. A look that finds it there costs next to nothing.
local function keepAhead()
    local S = ns.Auction and ns.Auction.Shared
    if S and S.Ahead then S.Ahead() end
end
events:SetScript("OnEvent", perfed("level up events", function(_, event, level, _, _, talents)
    if event == "PLAYER_ENTERING_WORLD" then
        -- (the tracker learns where the player is a moment later)
        C_Timer.After(5, visit)
        if not loggedIn then
            loggedIn = true
            lookAhead(10)
            if C_Timer.NewTicker then C_Timer.NewTicker(AHEAD_EVERY, perfed("level up ahead", keepAhead)) end
        end
        return
    end
    if event == "PLAYER_REGEN_ENABLED" then
        events:UnregisterEvent("PLAYER_REGEN_ENABLED")
        return presentSoon()
    end
    level = plain(level)
    if not level or not U.Enabled() then return end
    -- (two level ups before the panel shows are added together)
    gains = gains or { from = level - 1, talents = 0 }
    gains.level = level
    gains.talents = gains.talents + (plain(talents) or 0)
    presentSoon()
end))
