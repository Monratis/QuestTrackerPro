-- Quest Tracker Pro, auction upgrades: who scores an item (Pawn or GearQuest, the player picks) and whether it
-- beats what is worn. Nothing is scored by weights of our own.
local _, ns = ...

local A = {}
ns.Auction = A

local DEFAULTS = {
    engine = "", scale = {}, maxGold = 0, maxSilver = 0, topN = 5, hideWorse = true,
}

-- The tab's settings, per character.
function A.Settings()
    local q = ns.InitDB().quests
    if type(q.auction) ~= "table" then q.auction = {} end
    local s = q.auction
    for key, value in pairs(DEFAULTS) do
        if type(s[key]) ~= type(value) then
            s[key] = type(value) == "table" and {} or value
        end
    end
    return s
end

local function playerClass()
    local _, class = UnitClass("player")
    return class
end

---------------------------------------------------------------------------
-- Pawn
---------------------------------------------------------------------------
local Pawn = { id = "pawn", name = "Pawn", folder = "Pawn" }

function Pawn.present()
    return type(PawnGetItemData) == "function" and type(PawnGetSingleValueFromItem) == "function"
        and type(PawnGetAllScalesEx) == "function"
end

local function pawnReady()
    if type(PawnIsInitialized) ~= "nil" then
        if type(PawnIsInitialized) == "function" then return PawnIsInitialized() and true or false end
        return PawnIsInitialized and true or false
    end
    return true
end

function Pawn.scales()
    local out = {}
    if not pawnReady() then return out end
    local ok, all = pcall(PawnGetAllScalesEx)
    if not ok or type(all) ~= "table" then return out end
    for _, scale in ipairs(all) do
        if scale.IsVisible and scale.Name then
            out[#out + 1] = { id = scale.Name, name = scale.LocalizedName or scale.Name }
        end
    end
    return out
end

function Pawn.default(scales)
    return scales[1] and scales[1].id
end

-- Pawn keeps no record of an item that adds no stats (a shirt, a trinket that is only used): that scores nothing.
local function addsNothing(link)
    if type(PawnCanItemHaveStats) == "function" then
        local ok, can = pcall(PawnCanItemHaveStats, link)
        if ok and not can then return true end
    end
    local getStats = (C_Item and C_Item.GetItemStats) or GetItemStats
    local stats = getStats and getStats(link)
    return type(stats) == "table" and next(stats) == nil
end

-- Changes with the scale's weights; nil when Pawn cannot show them (then no score is kept between sessions).
function Pawn.stamp(scaleID)
    if type(PawnGetAllStatValues) ~= "function" then return nil end
    local ok, values = pcall(PawnGetAllStatValues, scaleID)
    if not ok or type(values) ~= "table" then return nil end
    local parts = {}
    for key, value in pairs(values) do parts[#parts + 1] = tostring(key) .. "=" .. tostring(value) end
    table.sort(parts)
    local common = _G.PawnCommon
    local scale = common and common.Scales and common.Scales[scaleID]
    parts[#parts + 1] = "n=" .. tostring(scale and scale.NormalizationFactor)
    return table.concat(parts, ",")
end

-- The scorer answers nil while Pawn cannot read the item yet (it is not loaded), so it is asked again; a second
-- true beside a number says the number is a stand-in for a failure and must not be kept.
function Pawn.scorer(scaleID)
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    return function(link)
        local ok, item = pcall(PawnGetItemData, link)
        if not ok or not item then
            -- (maybe only not all read yet: taken as nothing now, asked again next time)
            if getInfo(link) and addsNothing(link) then return 0, true end
            return nil
        end
        local done, value, base = pcall(PawnGetSingleValueFromItem, item, scaleID)
        if not done then return 0, true end
        return base or value or 0
    end
end

---------------------------------------------------------------------------
-- GearQuest
---------------------------------------------------------------------------
local GQ = { id = "gearquest", name = "GearQuest", folder = "GearQuestForever" }

function GQ.present()
    local g = _G.GearQuest
    return type(g) == "table" and type(g.Spec) == "table" and type(g.Spec.GetOptions) == "function"
        and type(g.Custom) == "table" and type(g.Custom.Weights) == "function"
end

function GQ.scales()
    local out, class = {}, playerClass()
    local g = _G.GearQuest
    local ok, options = pcall(g.Spec.GetOptions, g.Spec, class)
    for _, option in ipairs(ok and type(options) == "table" and options or {}) do
        if option.id and not option.comingLater then
            out[#out + 1] = { id = option.id, name = option.label or option.id }
        end
    end
    if type(g.Custom.List) == "function" then
        local done, list = pcall(g.Custom.List, g.Custom, class)
        for _, record in ipairs(done and type(list) == "table" and list or {}) do
            if record.id then out[#out + 1] = { id = record.id, name = record.name or record.id } end
        end
    end
    return out
end

-- The spec in use in GearQuest itself.
function GQ.default(scales)
    local g = _G.GearQuest
    if type(g.GetEffectiveSpec) == "function" then
        local ok, spec = pcall(g.GetEffectiveSpec, g)
        for _, entry in ipairs(scales) do
            if ok and entry.id == spec then return spec end
        end
    end
    return scales[1] and scales[1].id
end

-- The game's name of a stat -> GearQuest's. It weighs a chance by the percent, the game counts rating points:
-- `per` of them make one percent at level 60.
local function mod(name) return "ITEM_MOD_" .. name .. "_SHORT" end
local KEYS = {
    [mod("STRENGTH")] = "str", [mod("AGILITY")] = "agi", [mod("STAMINA")] = "sta", [mod("INTELLECT")] = "int",
    [mod("SPIRIT")] = "spi", [mod("ATTACK_POWER")] = "ap", [mod("RANGED_ATTACK_POWER")] = "rap",
    [mod("FERAL_ATTACK_POWER")] = "feralAp", [mod("MELEE_ATTACK_POWER")] = "feralAp",
    [mod("ARCANE_DAMAGE_DONE")] = "spArcane", [mod("FIRE_DAMAGE_DONE")] = "spFire",
    [mod("FROST_DAMAGE_DONE")] = "spFrost", [mod("HOLY_DAMAGE_DONE")] = "spHoly",
    [mod("NATURE_DAMAGE_DONE")] = "spNature", [mod("SHADOW_DAMAGE_DONE")] = "spShadow",
    [mod("DEFENSE_SKILL_RATING")] = "defense", [mod("BLOCK_VALUE")] = "blockValue",
    [mod("MANA_REGENERATION")] = "mp5", [mod("POWER_REGEN0")] = "mp5",
    [mod("HEALTH_REGENERATION")] = "hp5", [mod("HEALTH_REGEN")] = "hp5",
    [mod("HEALTH")] = "health", [mod("MANA")] = "mana", RESISTANCE0_NAME = "armor",
}
local RATINGS = {
    [mod("CRIT_RATING")] = { "crit", 14 }, [mod("HIT_RATING")] = { "hit", 10 },
    [mod("HASTE_RATING")] = { "haste", 10 }, [mod("EXPERTISE_RATING")] = { "expertise", 10 },
    [mod("DODGE_RATING")] = { "dodge", 12 }, [mod("PARRY_RATING")] = { "parry", 15 },
    [mod("BLOCK_RATING")] = { "blockRating", 5 },
}
local ARMOR_KIND = { "Cloth", "Leather", "Mail", "Plate" }
local DPS = mod("DAMAGE_PER_SECOND")
local RANGED = { INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true }

-- Sum of an item's stats times the spec's weights. info = { invType, classID, subClassID }.
function A.WeighStats(stats, info, weights, dps, dpsRanged, kinds)
    local total = 0
    for name, amount in pairs(stats) do
        local key = KEYS[name]
        if key then
            total = total + amount * (weights[key] or 0)
        elseif RATINGS[name] then
            total = total + amount / RATINGS[name][2] * (weights[RATINGS[name][1]] or 0)
        end
    end
    local spell = stats[mod("SPELL_POWER")] or 0
    local damage = spell + (stats[mod("SPELL_DAMAGE_DONE")] or 0)
    local healing = spell + (stats[mod("SPELL_HEALING_DONE")] or 0)
    total = total + damage * (weights.sp or 0) + healing * (weights.heal or 0)
    if damage == 0 then total = total + healing / 3 * (weights.sp_from_heal or 0) end
    if info.classID == 2 then
        total = total + (stats[DPS] or 0) * ((RANGED[info.invType] and dpsRanged or dps) or 0)
    elseif info.classID == 4 and info.invType ~= "INVTYPE_CLOAK" and kinds then
        local share = kinds[ARMOR_KIND[info.subClassID or 0] or ""]
        if share then total = total * share end
    end
    return total
end

-- The weights GearQuest holds for a spec or custom scale at this level.
local function gqWeights(scaleID)
    local g = _G.GearQuest
    local class = playerClass()
    local record
    if type(g.Custom.Get) == "function" then
        local ok, found = pcall(g.Custom.Get, g.Custom, class, scaleID)
        record = ok and found or nil
    end
    record = record or { base = scaleID }
    local ok, weights, dps, dpsRanged = pcall(g.Custom.Weights, g.Custom, class, record, UnitLevel("player"))
    if not ok or type(weights) ~= "table" or next(weights) == nil then return nil end
    return weights, dps, dpsRanged, record
end

-- Changes when the player edits the weights in GearQuest.
function GQ.stamp(scaleID)
    local weights, dps, dpsRanged, record = gqWeights(scaleID)
    if not weights then return "" end
    local parts = { tostring(dps), tostring(dpsRanged) }
    for key, value in pairs(weights) do parts[#parts + 1] = key .. "=" .. tostring(value) end
    table.sort(parts)
    return table.concat(parts, ",") .. ",base=" .. tostring(record and record.base)
end

function GQ.scorer(scaleID)
    local g = _G.GearQuest
    local class = playerClass()
    local weights, dps, dpsRanged, record = gqWeights(scaleID)
    if not weights then return nil end
    local kinds = type(g.StatWeightsArmorClass) == "table" and g.StatWeightsArmorClass[class]
    kinds = kinds and (kinds[record.base] or kinds.default) or nil
    local getStats = (C_Item and C_Item.GetItemStats) or GetItemStats
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    return function(link)
        if not getInfo(link) then return nil end
        local _, _, _, invType, _, classID, subClassID = getInstant(link)
        local stats = getStats(link)
        if type(stats) ~= "table" then return 0, true end
        return A.WeighStats(stats, { invType = invType, classID = classID, subClassID = subClassID },
            weights, tonumber(dps), tonumber(dpsRanged), kinds)
    end
end

---------------------------------------------------------------------------
-- Engines
---------------------------------------------------------------------------
local ENGINES = { Pawn, GQ }

-- The scoring addons that are loaded, in a fixed order.
function A.Engines()
    local out = {}
    for _, engine in ipairs(ENGINES) do
        if engine.present() then out[#out + 1] = engine end
    end
    return out
end

-- The engine picked by the player, or the first one there.
function A.Engine()
    local chosen = A.Settings().engine
    local list = A.Engines()
    for _, engine in ipairs(list) do
        if engine.id == chosen then return engine end
    end
    return list[1]
end

-- The scale in use, all scales of the engine, and the engine. The scale is nil when the engine has none.
function A.Scale()
    local engine = A.Engine()
    if not engine then return nil, {}, nil end
    local scales = engine.scales()
    local chosen = A.Settings().scale[engine.id]
    for _, entry in ipairs(scales) do
        if entry.id == chosen then return entry, scales, engine end
    end
    local fallback = engine.default(scales)
    for _, entry in ipairs(scales) do
        if entry.id == fallback then return entry, scales, engine end
    end
    return nil, scales, engine
end

-- function(link) -> score, or nil while the item cannot be read; nil when nothing can score.
function A.Scorer()
    local scale, _, engine = A.Scale()
    if not scale then return nil end
    return engine.scorer(scale.id)
end

-- (asked by the tracker's title bar on every redraw: no list is built)
function A.CanScore()
    return (Pawn.present() or GQ.present()) and true or false
end

---------------------------------------------------------------------------
-- Scores kept between sessions
---------------------------------------------------------------------------
local function version(folder)
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    return get and get(folder, "Version") or "?"
end

-- link -> score on the scale in use, in the character's saved variables: an item's score changes only with the
-- weights, the scoring addon, this addon or the game. One scale is kept (bounded by the items there are). nil when the
-- engine cannot say what its weights are.
function A.ScoreStore()
    local scale, _, engine = A.Scale()
    if not scale or not engine.stamp then return nil end
    local stamp = engine.stamp(scale.id)
    if not stamp or stamp == "" then return nil end
    local build = GetBuildInfo and select(2, GetBuildInfo()) or "?"
    local key = table.concat({ engine.id, scale.id, stamp, version(engine.folder), version("QuestTrackerPro"), build }, "/")
    local q = ns.InitDB().quests
    local store = q.upgradeScores
    if type(store) ~= "table" or store.key ~= key or type(store.items) ~= "table" then
        store = { key = key, items = {} }
        q.upgradeScores = store
    end
    return store.items
end

---------------------------------------------------------------------------
-- What an item would replace
---------------------------------------------------------------------------
local SLOTS = {
    INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_CHEST = { 5 },
    INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 },
    INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 },
    INVTYPE_WEAPON = { 16, 17 }, INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 },
    INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_SHIELD = { 17 }, INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 },
    INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 }, INVTYPE_RELIC = { 18 },
    -- Bags, quivers and ammo are listed after the gear; Finder.lua compares them itself, without a score.
    INVTYPE_BAG = { 20 }, INVTYPE_QUIVER = { 21 }, INVTYPE_AMMO = { 22 },
}
A.SLOTS = SLOTS

-- The group a result is listed under: one per kind of slot.
local GROUP = {
    INVTYPE_ROBE = "INVTYPE_CHEST", INVTYPE_RANGEDRIGHT = "INVTYPE_RANGED", INVTYPE_THROWN = "INVTYPE_RANGED",
    INVTYPE_WEAPONMAINHAND = "INVTYPE_WEAPON", INVTYPE_2HWEAPON = "INVTYPE_WEAPON",
    INVTYPE_SHIELD = "INVTYPE_WEAPONOFFHAND", INVTYPE_HOLDABLE = "INVTYPE_WEAPONOFFHAND",
}
function A.Group(invType)
    return GROUP[invType] or invType
end

-- Only one of these can be worn: its tooltip says "Unique" or "Unique-Equipped". While the tooltip is not there
-- yet it counts as not unique, so it is looked at again once loaded.
function A.OneOnly(link)
    local data = link and C_TooltipInfo and C_TooltipInfo.GetHyperlink(link)
    local equipped = ITEM_UNIQUE_EQUIPPABLE or "Unique-Equipped"
    for _, line in ipairs(data and data.lines or {}) do
        local text = line.leftText
        if text and (text == (ITEM_UNIQUE or "Unique") or text:sub(1, #equipped) == equipped) then return true end
    end
    return false
end

-- A shield or an off-hand item: a one-hand weapon is never measured against it.
function A.HeldOnly(have)
    return have.invType == "INVTYPE_SHIELD" or have.invType == "INVTYPE_HOLDABLE"
end

-- worn[slot] = { score, itemID, invType } for what is equipped. Returns how much `item` (same fields) adds,
-- the score it replaces and a note ("offhand": the off hand is left empty), or nil when it cannot go anywhere.
function A.Compare(item, worn, dualWield)
    local slots = SLOTS[item.invType]
    if not slots then return nil end
    local main = worn[16]
    local twoHanded = main and main.invType == "INVTYPE_2HWEAPON"

    if item.invType == "INVTYPE_2HWEAPON" then
        local base = (main and main.score or 0) + (worn[17] and worn[17].score or 0)
        return item.score - base, base
    end
    local off = item.invType == "INVTYPE_WEAPONOFFHAND"
    if off and not dualWield then return nil end
    -- With a two-hand weapon worn, a shield or off-hand item alone cannot be used; a one-hand weapon is measured
    -- against the two-hander.
    if twoHanded then
        if slots[1] == 17 then return nil end
        if slots[1] == 16 then return item.score - main.score, main.score, "offhand" end
    end

    local base
    for i, slot in ipairs(slots) do
        if i == 1 or item.invType ~= "INVTYPE_WEAPON"
            or (dualWield and not (worn[slot] and A.HeldOnly(worn[slot]))) then
            local have = worn[slot]
            -- A second copy of the same ring, trinket or weapon can only replace the first one when it can never be
            -- had twice: a quest pays out once, and a unique item is worn once. One bought at auction may fill the
            -- other slot.
            if have and have.itemID == item.itemID and (item.questID or A.OneOnly(item.link)) then
                return item.score - have.score, have.score
            end
            local score = have and have.score or 0
            if not base or score < base then base = score end
        end
    end
    return item.score - base, base
end
