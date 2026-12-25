-- Quest Tracker Pro, the upgrade window's Trainer tab: what its rows say (the spells of TrainerSpells.lua), their
-- tooltips and clicks. The window (Auction/UpgradeWindow.lua) lays them out and draws its own headings.
local _, ns = ...
local L = ns.L
local T = ns.Trainer
if not T then return end

local P = {}
ns.TrainerPage = P

local ICON = 20
local COLLAPSED = { known = true, ignored = true } -- folded until the player says otherwise
local EXPLAIN = { available = "TR_AVAILABLE_TIP", missing = "TR_MISSING_TIP", soon = "TR_SOON_TIP",
    later = "TR_LATER_TIP", talent = "TR_TALENT_TIP", other = "TR_OTHER_TIP", ignored = "TR_IGNORED_TIP",
    known = "TR_KNOWN_TIP" }

local function money(copper) return ns.FormatMoney(copper) end

function P.PriceText(entry)
    if entry.source == "quest" then return L.TR_QUEST end
    if entry.source == "elsewhere" then return "-" end
    if not entry.price then return "?" end
    return money(entry.price)
end

local function cost(group)
    local parts = {}
    if group.cost > 0 then parts[#parts + 1] = money(group.cost) end
    if group.unpriced > 0 then parts[#parts + 1] = "+" .. group.unpriced .. " ?" end
    return table.concat(parts, "  ")
end

-- The window's lines: a heading per group, then its spells. folded: the window's saved table.
function P.Lines(filter, folded)
    local out = {}
    for _, group in ipairs(T.Groups(filter)) do
        local foldKey = "trainer:" .. group.key
        local shut = folded[foldKey]
        if shut == nil then shut = COLLAPSED[group.key] end
        -- (a search shows what it finds, folded or not)
        if filter ~= "" then shut = false end
        out[#out + 1] = { head = ("%s (%d)"):format(L[group.label], #group.entries), key = foldKey,
            folded = shut and true or false, note = cost(group), group = group }
        if not shut then
            for _, entry in ipairs(group.entries) do
                out[#out + 1] = { spell = entry, color = group.color }
            end
        end
    end
    return out
end

---------------------------------------------------------------------------
-- A spell's row
---------------------------------------------------------------------------
local function label(parent, font, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY", font)
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end

-- The row's own parts, made the first time it shows a spell.
function P.Parts(r, font, pad)
    if r.spellParts then return end
    r.sIcon = r:CreateTexture(nil, "ARTWORK")
    r.sIcon:SetSize(ICON, ICON)
    r.sIcon:SetPoint("LEFT", pad + 8, 0)
    r.sIcon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    r.sPrice = label(r, font, "RIGHT")
    r.sPrice:SetPoint("RIGHT", -pad, 0)
    r.sLevel = label(r, font, "RIGHT")
    r.sName = label(r, font)
    r.sName:SetPoint("LEFT", r.sIcon, "RIGHT", 7, 0)
    r.spellParts = { r.sIcon, r.sPrice, r.sLevel, r.sName }
end

local function levelColor(level, fallback)
    if GetQuestDifficultyColor then
        local c = GetQuestDifficultyColor(level)
        if c then return c.r, c.g, c.b end
    end
    return fallback[1], fallback[2], fallback[3]
end

-- widths: what the level and the price columns take.
function P.Paint(r, line, C, levelWidth, priceWidth, width)
    local entry = line.spell
    local dim = entry.group == "known" or entry.group == "ignored"
    r.sIcon:SetTexture(entry.icon)
    r.sIcon:SetDesaturated(dim)
    local name = T.Name(entry)
    if entry.rank and entry.rank ~= "" then name = name .. "  |cff808080" .. entry.rank .. "|r" end
    r.sName:SetText(name)
    local c = dim and C.dim or C.text
    r.sName:SetTextColor(c[1], c[2], c[3], 1)
    r.sLevel:ClearAllPoints()
    r.sLevel:SetPoint("RIGHT", r, "RIGHT", -(priceWidth + 14), 0)
    r.sLevel:SetWidth(levelWidth)
    r.sLevel:SetText(tostring(entry.level))
    if dim then r.sLevel:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
    else r.sLevel:SetTextColor(levelColor(entry.level, C.text)) end
    r.sPrice:SetWidth(priceWidth)
    r.sPrice:SetText(P.PriceText(entry))
    -- (marked only for what could be bought now or soon: far off, not having the money says nothing)
    local near = entry.group == "available" or entry.group == "missing" or entry.group == "soon"
    local tooDear = near and entry.price and entry.price > GetMoney()
    local p = tooDear and C.warn or (dim and C.dim) or C.text
    r.sPrice:SetTextColor(p[1], p[2], p[3], 1)
    r.sName:SetWidth(math.max(40, width - levelWidth - priceWidth - ICON - 56))
end

---------------------------------------------------------------------------
-- Tooltips and clicks
---------------------------------------------------------------------------
local function spellName(id)
    local name = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id)
    if not name then return "#" .. id end
    local rank = C_Spell.GetSpellSubtext and C_Spell.GetSpellSubtext(id)
    if rank and rank ~= "" then name = name .. " (" .. rank .. ")" end
    return name
end

function P.Tooltip(row, entry, anchor)
    GameTooltip:SetOwner(row, anchor)
    local shown = entry.id and GameTooltip.SetSpellByID and pcall(GameTooltip.SetSpellByID, GameTooltip, entry.id)
    if not shown then GameTooltip:SetText(T.Name(entry)) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddDoubleLine(L.TR_LEVEL, tostring(entry.level), 1, 0.82, 0, 1, 1, 1)
    if entry.source == "quest" then
        GameTooltip:AddLine(L.TR_FROM_QUEST, 0.9, 0.8, 0.5, true)
    elseif entry.source == "elsewhere" then
        GameTooltip:AddLine(L.TR_NOT_SOLD, 0.9, 0.8, 0.5, true)
    elseif entry.source == "unknown" then
        GameTooltip:AddLine(L.TR_PRICE_UNKNOWN, 0.6, 0.6, 0.6, true)
    else
        GameTooltip:AddDoubleLine(L.TR_PRICE, money(entry.price), 1, 0.82, 0, 1, 1, 1)
        GameTooltip:AddLine(entry.source == "trainer" and L.TR_PRICE_TRAINER or L.TR_PRICE_BASE, 0.6, 0.6, 0.6, true)
    end
    if entry.group == "talent" then
        GameTooltip:AddLine(L.TR_NEEDS_TALENT:format(spellName(entry.talent)), 1, 0.3, 0.3, true)
    elseif entry.group == "missing" then
        local names = {}
        for _, id in ipairs(T.Missing(entry)) do names[#names + 1] = spellName(id) end
        GameTooltip:AddLine(L.TR_NEEDS:format(table.concat(names, ", ")), 1, 0.55, 0.1, true)
    end
    GameTooltip:AddLine(L.TR_HINT, 0.6, 0.8, 1, true)
    GameTooltip:Show()
end

function P.HeadTooltip(row, line, anchor)
    local group = line.group
    GameTooltip:SetOwner(row, anchor)
    GameTooltip:SetText(L[group.label])
    GameTooltip:AddLine(L[EXPLAIN[group.key]], 1, 1, 1, true)
    if group.cost > 0 then GameTooltip:AddDoubleLine(L.TR_TOTAL, cost(group), 1, 0.82, 0, 1, 1, 1) end
    GameTooltip:Show()
end

-- A link goes only into a chat line the player opened. Opening one from here would leave the game's chat box marked
-- as touched by this addon, and the game may then refuse the player's own messages ("blocked: SendChatMessage").
function P.Link(link)
    local insert = (ChatFrameUtil and ChatFrameUtil.InsertLink) or ChatEdit_InsertLink
    return link and insert and insert(link) and true or false
end

-- Right click ignores (Shift: every rank), shift click links the spell in chat. True: the list changed.
function P.Click(entry, button)
    if button == "RightButton" then
        T.ToggleIgnore(entry, IsShiftKeyDown())
        return true
    end
    if not IsShiftKeyDown() or not entry.id then return false end
    P.Link(C_Spell and C_Spell.GetSpellLink and C_Spell.GetSpellLink(entry.id))
    return false
end
