-- Quest Tracker Pro: the level-up screen. A soft dark panel with the character's face in a glowing ring; the class
-- spells to train now with their prices, beside them the biggest gear upgrades now within reach (auction, quest and
-- dungeon quest rewards: the upgrade window's own search), and what opens with the level. Coloured by the theme's accent.
-- /qtp levelup shows it again, or a sample. Textures: tools/gen_levelup_art.py.
--
-- Cost: nothing until a level up; the panel is built the first time it shows, and moves by the game's own
-- animations. In combat it waits for the fight's end. The gear search is Auction/Shared.lua's (a little each frame).
local _, ns = ...
local L = ns.L
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError or not QT.look then return end

local U = {}
ns.LevelUp = U

local FACE, ONE, TWO = 104, 360, 640 -- the face; the panel with one column and with two
local SPELL_ROW, GEAR_ROW = 30, 38
local SPELLS_SHOWN, GEAR_SHOWN, DUNGEONS_SHOWN = 9, 5, 3
local STAYS = 20  -- seconds on screen; the mouse on it holds it
local AFTER = 6   -- seconds it stays once the mouse has left
local FADE = 1.5  -- the last seconds it fades
local MEDIA = "Interface\\AddOns\\QuestTrackerPro\\Media\\"

local frame
local pool, used = { text = {}, line = {}, row = {} }, { text = 0, line = 0, row = 0 }
local gains  -- the level ups not shown yet: { level, from, talents }
local last   -- the panel shown last, for /qtp levelup
local queued, closeAt, shownAt, watching, searchFS = false, 0, 0, false, nil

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
    return nil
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
    return worn
end

-- The biggest upgrades within reach at this level, one per slot: rewards of quests and dungeon quests, and auctions
-- the player can pay for. Nil without a way to score gear; `searching` while there is no result for this level yet.
local function upgrades(data)
    local A = ns.Auction
    local S = A and A.Shared
    if not (S and A.CanScore and A.CanScore()) then return nil end
    local result = searched(data.level)
    if not result then
        if S.problem then return nil end
        return { searching = true }
    end
    local worn, money = wornNow(result.worn), GetMoney()
    local dual = CanDualWield and CanDualWield()
    local all = {}
    local function add(item)
        -- (still an upgrade over what is worn, and wearable now that the level is there)
        if not item.extra then
            local delta, base = A.Compare(item, worn, dual)
            if not delta or delta <= 0.001 then return end
            item.delta, item.pct = delta, base > 0 and delta / base or nil
            if A.Wearable and A.Wearable(item.link) == false then return end
        end
        all[#all + 1] = item
    end
    for _, item in ipairs(result.found or {}) do
        if (item.price or 0) <= money then add(item) end
    end
    -- (a quest handed in since the list was made rewards nothing any more)
    for _, item in ipairs(result.questFound or {}) do
        if not (QT.done and QT.done(item.questID)) then add(item) end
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
    if not item.questID then return L.LU_AUCTION:format(ns.FormatMoney(item.price)), "shop" end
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
    size = math.max(9, math.floor((size or 12) + extra + 0.5))
    fs:SetFont(file or STANDARD_TEXT_FONT, size, flags or "")
    fs:SetShadowOffset(1, -1)
    fs:SetShadowColor(0, 0, 0, 1)
    return size
end

-- A line of text `extra` points larger than the tracker's, centred in the column at x.
local function text(value, extra, c, y, x, width)
    used.text = used.text + 1
    local fs = pool.text[used.text]
    if not fs then
        fs = frame:CreateFontString(nil, "OVERLAY", QT.fonts.text)
        pool.text[used.text] = fs
    end
    local size = setFont(fs, extra)
    fs:SetJustifyH("CENTER")
    fs:SetWordWrap(false)
    fs:ClearAllPoints()
    fs:SetPoint("TOPLEFT", x + 6, -y)
    fs:SetWidth(width - 12)
    fs:SetText(value)
    fs:SetTextColor(c[1], c[2], c[3], 1)
    fs:Show()
    return size
end

local function rule(c, centre, y, width, alpha)
    used.line = used.line + 1
    local t = pool.line[used.line]
    if not t then
        t = frame:CreateTexture(nil, "ARTWORK")
        t:SetTexture(MEDIA .. "LuLine")
        t:SetBlendMode("ADD")
        pool.line[used.line] = t
    end
    t:ClearAllPoints()
    t:SetPoint("CENTER", frame, "TOPLEFT", centre, -y)
    t:SetSize(width, 9)
    t:SetVertexColor(c[1], c[2], c[3], alpha or 1)
    t:Show()
end

-- A section's name over a glowing rule.
local function heading(value, accent, y, x, width)
    local size = text(value, 3, accent, y, x, width)
    rule(accent, x + width / 2, y + size + 7, width * 0.85)
    return y + size + 16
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
        local link = item.shownLink or item.link
        if not (ChatEdit_InsertLink and ChatEdit_InsertLink(link)) and ChatFrame_OpenChat then ChatFrame_OpenChat(link) end
        return
    end
    local W = ns.UpgradeWindow
    if W and W.GearEnabled() and not W.IsShown() then
        frame:Hide()
        W.Toggle()
    end
end

-- A row: icon, name, a second line or a figure on the right. A spell or an item.
local function itemRow(x, y, width, height)
    used.row = used.row + 1
    local b = pool.row[used.row]
    if not b then
        b = CreateFrame("Button", nil, frame)
        b.edge = b:CreateTexture(nil, "BORDER")
        b.art = b:CreateTexture(nil, "ARTWORK")
        b.art:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        b.art:SetPoint("LEFT", 3, 0)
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
    b:SetSize(width, height)
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", x, -y)
    local icon = height - 6
    b.art:SetSize(icon, icon)
    b.right:ClearAllPoints()
    b.right:SetPoint("RIGHT", -4, 0)
    b.name:ClearAllPoints()
    b.note:ClearAllPoints()
    setFont(b.name, 1)
    setFont(b.note, -1)
    setFont(b.right, 0)
    b:Show()
    return b
end

local function spellRow(entry, fresh, soon, accent, C, x, y, width)
    local b = itemRow(x, y, width, SPELL_ROW)
    b.entry = entry
    b.art:SetTexture(entry.icon)
    b.edge:SetColorTexture(accent[1], accent[2], accent[3], fresh and 1 or (soon and 0.45 or 0.25))
    local name = ns.Trainer.Name(entry)
    local tag = {}
    if entry.rank and entry.rank ~= "" then tag[#tag + 1] = entry.rank end
    if soon and entry.level then tag[#tag + 1] = L.LU_SOON_LEVEL:format(entry.level) end
    if #tag > 0 then name = name .. "  |cff808080" .. table.concat(tag, " · ") .. "|r" end
    b.name:SetPoint("LEFT", b.art, "RIGHT", 8, 0)
    b.name:SetPoint("RIGHT", b, "RIGHT", -90, 0)
    b.name:SetText(name)
    local colour = fresh and { 1, 1, 1 } or (soon and C.dim or C.text)
    b.name:SetTextColor(colour[1], colour[2], colour[3])
    b.note:SetText("")
    b.right:SetText(ns.TrainerPage.PriceText(entry))
    local price = (entry.price and entry.price > GetMoney()) and C.warn or (soon and C.dim or C.text)
    b.right:SetTextColor(price[1], price[2], price[3])
end

local function gearRow(item, C, x, y, width)
    local b = itemRow(x, y, width, GEAR_ROW)
    b.item = item
    b.art:SetTexture(item.icon)
    local r, g, bl = 1, 1, 1
    if GetItemQualityColor and item.quality then r, g, bl = GetItemQualityColor(item.quality) end
    b.edge:SetColorTexture(r, g, bl, 0.9)
    b.name:SetPoint("BOTTOMLEFT", b.art, "RIGHT", 8, 0)
    b.name:SetPoint("RIGHT", b, "RIGHT", -62, 0)
    b.name:SetText(item.name or "")
    b.name:SetTextColor(r, g, bl)
    local source, key = sourceText(item)
    local c = C[key] or C.text
    b.note:SetPoint("TOPLEFT", b.art, "RIGHT", 8, -1)
    b.note:SetPoint("RIGHT", b, "RIGHT", -62, 0)
    b.note:SetText(source)
    b.note:SetTextColor(c[1], c[2], c[3])
    -- (as the upgrade window says it: a quiver by its extra speed, else percent, else an empty slot)
    local gain = L.LU_EMPTY_SLOT
    if item.extra and item.extra ~= "ammo" then
        gain = ("+%d"):format(math.floor(item.delta + 0.5))
    elseif item.pct then
        gain = ("+%d%%"):format(math.floor(item.pct * 100 + 0.5))
    end
    b.right:SetText(gain)
    b.right:SetTextColor(C.done[1], C.done[2], C.done[3])
end

local function spellColumn(list, accent, light, C, y, x, width)
    local items = #list.now > 0 and list.now or list.soon
    local soon = #list.now == 0
    local cost = soon and list.soonCost or list.cost
    y = heading((soon and L.LU_SOON or L.LU_ABILITIES):format(#items), light, y, x, width)
    for i = 1, math.min(#items, SPELLS_SHOWN) do
        spellRow(items[i], not soon and i <= list.fresh, soon, accent, C, x + 8, y, width - 16)
        y = y + SPELL_ROW + 1
    end
    local total = L.LU_TOTAL:format(ns.FormatMoney(cost))
    if #items > SPELLS_SHOWN then total = L.LU_MORE:format(#items - SPELLS_SHOWN) .. "   " .. total end
    return y + text(total, 0, soon and C.dim or C.text, y + 4, x, width) + 8
end

local function searchMessage()
    local S = ns.Auction and ns.Auction.Shared
    local job = S and S.job
    if job and job.scoring and (job.total or 0) > 0 then
        local pct = math.min(99, math.floor(job.done / job.total * 100 + 0.5))
        return L.LU_SEARCHING_PCT:format(pct)
    end
    return L.LU_SEARCHING
end

local function gearColumn(found, light, C, y, x, width)
    y = heading(L.LU_UPGRADES, light, y, x, width)
    if found.searching or #found == 0 then
        local h = text(found.searching and searchMessage() or L.LU_NO_UPGRADES, 0, C.dim, y + 4, x, width)
        if found.searching then searchFS = pool.text[used.text] end
        return y + h + 10
    end
    for i = 1, math.min(#found, GEAR_SHOWN) do
        gearRow(found[i], C, x + 8, y, width - 16)
        y = y + GEAR_ROW + 1
    end
    return y
end

function paint(data)
    local C = QT.look()
    local accent = C.accent
    local light = { accent[1] * 0.6 + 0.4, accent[2] * 0.6 + 0.4, accent[3] * 0.6 + 0.4 }
    used.text, used.line, used.row = 0, 0, 0
    searchFS = nil

    frame.ground:SetVertexColor(0.02 + accent[1] * 0.05, 0.02 + accent[2] * 0.05, 0.03 + accent[3] * 0.05, 0.95)
    frame.rays:SetVertexColor(accent[1], accent[2], accent[3], 0.65)
    frame.halo:SetVertexColor(light[1], light[2], light[3], 1)
    for _, spark in ipairs(frame.sparks) do spark:SetVertexColor(light[1], light[2], light[3], 1) end

    local list = spells(data)
    local found = upgrades(data)
    local column = list ~= nil and (#list.now > 0 or #list.soon > 0)
    local width = (column and found) and TWO or ONE

    -- the face sits on the panel's top edge; the level under it
    local y = FACE + 20
    y = y + text(L.LU_LEVEL:format(data.level), 10, light, y, 0, width) + 4
    local took = lastLevel(data)
    if took then y = y + text(took, -1, C.dim, y, 0, width) + 3 end
    if (data.talents or 0) > 0 then y = y + text(L.LU_TALENT:format(data.talents), 1, C.done, y, 0, width) + 3 end
    y = y + 10

    -- the spells to train, and beside them the gear
    local top, bottom = y, y
    local half = width == TWO and TWO / 2 or ONE
    if column then bottom = spellColumn(list, accent, light, C, top, 0, half) end
    if found then bottom = math.max(bottom, gearColumn(found, light, C, top, width == TWO and half or 0, half)) end
    y = bottom + 4

    -- (not for an earlier level shown again: it would replace the tracker's own lists for this level)
    local open, zone = {}, nil
    if data.level >= (plain(UnitLevel("player")) or data.level) then
        open, zone = dungeons(data), zoneHint(data)
    end
    if #open > 0 then
        rule(accent, width / 2, y + 6, width * 0.7, 0.7)
        y = heading(L.LU_DUNGEONS, light, y + 14, 0, width)
        for i = 1, math.min(#open, DUNGEONS_SHOWN) do
            local g = open[i]
            local line = (g.new and L.LU_DUNGEON_NEW or L.LU_DUNGEON):format(g.label, g.lo, g.hi)
            y = y + text(line, 1, g.new and C.done or C.purple, y, 0, width) + 4
        end
    end
    if zone then y = y + text(zone, 0, C.info, y + 4, 0, width) + 8 end

    rule(accent, width / 2, y + 8, width * 0.85)
    y = y + 24

    for i = used.text + 1, #pool.text do pool.text[i]:Hide() end
    for i = used.line + 1, #pool.line do pool.line[i]:Hide() end
    for i = used.row + 1, #pool.row do pool.row[i]:Hide() end
    frame:SetSize(width, y)
    -- (a low screen or a large UI scale: the whole panel shrinks to fit)
    local room = (UIParent:GetHeight() or 768) - 70
    frame:SetScale(y > room and room / y or 1)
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
    return group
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
    local centre = -(FACE / 2 + 10)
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
    local places = { { -88, -24, 12 }, { 80, -16, 9 }, { -70, -102, 8 }, { 96, -84, 13 }, { -126, -60, 7 },
        { 132, -46, 8 }, { 62, -114, 6 }, { -106, -10, 6 } }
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

local function build()
    if frame then return end
    frame = CreateFrame("Frame", "QuestTrackerProLevelUp", UIParent)
    frame:SetFrameStrata("DIALOG")
    frame:SetPoint("TOP", UIParent, "TOP", 0, -50)
    frame:SetSize(ONE, 400)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:Hide()
    if UISpecialFrames then table.insert(UISpecialFrames, "QuestTrackerProLevelUp") end

    frame.ground = frame:CreateTexture(nil, "BACKGROUND")
    frame.ground:SetTexture(MEDIA .. "LuSoft")
    frame.ground:SetPoint("TOPLEFT", -90, -(FACE / 2 - 30))
    frame.ground:SetPoint("BOTTOMRIGHT", 90, -30)

    frame.loops = {}
    buildFace()

    local x = CreateFrame("Button", nil, frame)
    x:SetSize(22, 22)
    x:SetPoint("TOPRIGHT", -4, -(FACE / 2 + 6))
    x.text = x:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    x.text:SetPoint("CENTER")
    x.text:SetText("x")
    x:SetScript("OnClick", close)
    x:SetScript("OnEnter", function(self) self.text:SetTextColor(1, 0.35, 0.35) end)
    x:SetScript("OnLeave", function(self) self.text:SetTextColor(1, 1, 1) end)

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
    -- stays while the mouse is on it (the player is reading) or while an upgrade search is still running
    frame:SetScript("OnUpdate", function(self)
        local now = GetTime()
        local S = ns.Auction and ns.Auction.Shared
        if searchFS and S and S.job and now - shownAt < STAYS * 2.5 then
            closeAt = math.max(closeAt, now + AFTER)
        end
        if self:IsMouseOver() then
            closeAt = math.max(closeAt, now + AFTER)
            self:SetAlpha(1)
        elseif now >= closeAt then
            self:Hide()
        else
            self:SetAlpha(math.min(1, (closeAt - now) / FADE))
        end
    end)
    frame:SetScript("OnHide", function(self)
        self:UnregisterAllEvents()
        for _, group in ipairs(self.loops) do group:Stop() end
        -- (closed: the gear search stops again unless the upgrade window or the auction tab has it on)
        local S = ns.Auction and ns.Auction.Shared
        if S and not self:IsShown() then
            S.Update()
            S.Pace()
        end
    end)
    frame:SetScript("OnShow", function(self)
        for _, group in ipairs(self.loops) do group:Play() end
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
    local lastProg = 0
    S.Watch({
        shown = function() return frame and frame:IsShown() or false end,
        changed = function(what)
            if not (frame and frame:IsShown()) or not last then return end
            if what == "progress" then
                local now = GetTime()
                if searchFS and searchFS:IsShown() and now - lastProg >= 0.3 then
                    lastProg = now
                    searchFS:SetText(searchMessage())
                end
                return
            end
            if what ~= "done" then return end
            closeAt = math.max(closeAt, GetTime() + STAYS)
            paint(last)
        end,
    })
end

local function show(data)
    build()
    watch()
    last = data
    shownAt = GetTime()
    closeAt = shownAt + STAYS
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

-- /qtp levelup: the last level up again, or a sample at the player's level.
function U.Preview()
    local level = plain(UnitLevel("player")) or 10
    show(last or { level = level, from = level - 1, talents = 1 })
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
events:SetScript("OnEvent", function(_, event, level, _, _, talents)
    if event == "PLAYER_ENTERING_WORLD" then
        -- (the tracker learns where the player is a moment later)
        C_Timer.After(5, visit)
        if not loggedIn then
            loggedIn = true
            lookAhead(20)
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
end)
