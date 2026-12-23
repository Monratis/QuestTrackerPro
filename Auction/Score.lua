-- Quest Tracker Pro, auction upgrades: who scores an item (Pawn, GearQuest or our own weights, Weights.lua; the player
-- picks, ours is used when neither addon is there) and whether it beats what is worn.
local _, ns = ...

local A = {}
ns.Auction = A

local DEFAULTS = {
    engine = "", scale = {}, maxGold = 0, maxSilver = 0, topN = 5, hideWorse = true, ahead = 0,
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
-- Our own weights (Weights.lua)
---------------------------------------------------------------------------
local QTP = { id = "qtp", name = "QTP", folder = "QuestTrackerPro" }

-- The spec of each talent tab, and the usual levelling spec for a character without talents.
local TAB_SPECS = {
    WARRIOR = { "ARMS", "FURY", "PROT" }, PALADIN = { "HOLY", "PROT", "RET" }, HUNTER = { "BM", "MM", "SV" },
    ROGUE = { "ASSA", "COMBAT", "SUB" }, PRIEST = { "DISC", "HOLY", "SHADOW" }, SHAMAN = { "ELE", "ENH", "RESTO" },
    MAGE = { "ARCANE", "FIRE", "FROST" }, WARLOCK = { "AFFLI", "DEMO", "DESTRO" },
    DRUID = { "BALANCE", "CAT", "RESTO" },
}
local LEVELLING = { WARRIOR = "ARMS", PALADIN = "RET", HUNTER = "BM", ROGUE = "COMBAT", PRIEST = "SHADOW",
    SHAMAN = "ENH", MAGE = "FROST", WARLOCK = "AFFLI", DRUID = "CAT" }
-- Worth less below level 60, where a percent of them is a smaller share of what the character does.
local BY_LEVEL = { "crit", "hit", "haste", "expertise", "dodge", "parry", "blockRating" }

local function classSpecs()
    local all = A.Weights
    return all and all[playerClass() or ""]
end

function QTP.present()
    return classSpecs() ~= nil
end

function QTP.scales()
    local out = {}
    for _, spec in ipairs(classSpecs() or {}) do out[#out + 1] = { id = spec.id, name = spec.name } end
    return out
end

-- The talent tree with the most points, else the usual levelling spec.
function QTP.default(scales)
    local class = playerClass() or ""
    local best, most = LEVELLING[class], 0
    local tree = A.Talents and A.Talents.MainTree()
    if tree then
        best = (TAB_SPECS[class] or {})[tree] or best
    elseif GetTalentTabInfo then
        for tab, id in ipairs(TAB_SPECS[class] or {}) do
            local ok, a, _, c, _, e = pcall(GetTalentTabInfo, tab)
            -- (name, icon, points, ... or id, name, description, icon, points, ...)
            local points = ok and tonumber(type(a) == "number" and e or c) or 0
            if points > most then best, most = id, points end
        end
    end
    return best or (scales[1] and scales[1].id)
end

local function specOf(scaleID)
    for _, spec in ipairs(classSpecs() or {}) do
        if spec.id == scaleID then return spec end
    end
end

-- A spec's weights for this character: adjusted to the talents, when the spec is of the tree they are in (a Shadow
-- priest looking at Discipline gets Discipline's own).
local function weightsOf(spec)
    local talents, class = A.Talents, playerClass() or ""
    if not talents then return spec.w end
    local tree = spec.id == "BEAR" and 2
    for index, id in ipairs(TAB_SPECS[class] or {}) do
        if id == spec.id then tree = index end
    end
    local main = talents.MainTree()
    if main and tree and main ~= tree then return spec.w end
    local form = (spec.id == "CAT" or spec.id == "BEAR") and spec.id or nil
    return talents.Weights(spec.w, class .. "." .. spec.id, form)
end

-- The hit still wanted from gear: the cap less what the talents give.
local function hitCapOf(spec)
    if not spec.hitCap then return nil end
    local given = A.Talents and A.Talents.Hit(spec.hitCap == 8 and "phys" or "spell") or 0
    return math.max(0, spec.hitCap - given)
end

-- (the weights are in it: scores kept from before a change of them must not be used)
function QTP.stamp(scaleID)
    local spec = specOf(scaleID)
    local parts = {}
    for key, value in pairs(spec and weightsOf(spec) or {}) do parts[#parts + 1] = key .. "=" .. tostring(value) end
    if spec and spec.hitCap then parts[#parts + 1] = "cap=" .. tostring(hitCapOf(spec)) end
    table.sort(parts)
    -- (r3: how spell damage and healing are read, and caster items for those who cast nothing)
    return scaleID .. "/r3@" .. tostring(UnitLevel("player")) .. "," .. table.concat(parts, ",")
end

-- A spec that gets nothing from spell damage or healing (hunters, warriors, rogues, ferals) gets nothing from the
-- rest of a caster's item either: its crit, hit, haste and mana are there for spells.
local SPELL_STATS = {}
for _, name in ipairs({ "SPELL_POWER", "SPELL_DAMAGE_DONE", "SPELL_HEALING_DONE", "ARCANE_DAMAGE_DONE",
    "FIRE_DAMAGE_DONE", "FROST_DAMAGE_DONE", "HOLY_DAMAGE_DONE", "NATURE_DAMAGE_DONE", "SHADOW_DAMAGE_DONE" }) do
    SPELL_STATS[#SPELL_STATS + 1] = mod(name)
end
local CASTER_ONLY = { "crit", "hit", "haste", "int", "spi", "mp5" }

local function forSpells(stats)
    for _, key in ipairs(SPELL_STATS) do
        if (stats[key] or 0) ~= 0 then return true end
    end
    return false
end

local function casts(spec)
    local w = spec.w
    return (w.sp or w.heal or w.spHoly or w.spNature) ~= nil
end

-- A spec's weights at a level.
function A.LevelWeights(weights, level)
    local factor = math.max(0.3, math.min(1, (level or 60) / 60))
    local out = {}
    for key, value in pairs(weights) do out[key] = value end
    for _, key in ipairs(BY_LEVEL) do
        if out[key] then out[key] = out[key] * factor end
    end
    return out
end

-- Spell damage and healing as the item's English "Equip:" lines say them; the game's stats do not always tell them
-- apart. Returns healing and damage when a line gives healing its own number ("healing done by up to 10 and damage
-- done by up to 4", in either order), true third when a line is spell damage without any healing, and true fourth
-- when an English line was read at all.
local function spellLines(link)
    local data = C_TooltipInfo and C_TooltipInfo.GetHyperlink and C_TooltipInfo.GetHyperlink(link)
    local healing, damage, damageAlone, read
    local magic = 0 -- spell damage of every school on a line of its own
    for _, line in ipairs(data and data.lines or {}) do
        local text = line.leftText and line.leftText:lower()
        if text and text:find("^equip:") then
            read = true
            local heal = text:match("healing[^%.]-by up to (%d+)")
            if heal then
                healing = (healing or 0) + tonumber(heal)
                damage = (damage or 0) + (tonumber(text:match("damage[^%.]-by up to (%d+)")) or 0)
            elseif text:find("spell") and text:find("damage") and not text:find("heal") then
                damageAlone = true
                if text:find("magical spells") then magic = magic + (tonumber(text:match("by up to (%d+)")) or 0) end
            end
        end
    end
    return healing, damage and damage + magic, damageAlone, read
end

local DAMAGE, HEALING, POWER = "ITEM_MOD_SPELL_DAMAGE_DONE_SHORT", "ITEM_MOD_SPELL_HEALING_DONE_SHORT",
    "ITEM_MOD_SPELL_POWER_SHORT"

-- The item's stats with spell damage and healing put right.
local function spellStats(stats, link)
    if not (stats[DAMAGE] or stats[HEALING] or stats[POWER]) then return stats end
    local healing, damage, damageAlone, read = spellLines(link)
    -- (nothing read, another language: the game's numbers stand as they are)
    if not healing and (not read or damageAlone or stats[HEALING] or stats[POWER] or not stats[DAMAGE]) then
        return stats
    end
    local out = {}
    for key, value in pairs(stats) do out[key] = value end
    if healing then
        out[POWER], out[HEALING], out[DAMAGE] = nil, healing, damage
    else
        -- ("damage and healing" reported as spell damage only: it heals as well)
        out[HEALING] = out[DAMAGE]
    end
    return out
end

function QTP.scorer(scaleID)
    local spec = specOf(scaleID)
    if not spec then return nil end
    local weights = A.LevelWeights(weightsOf(spec), UnitLevel("player"))
    local getStats = (C_Item and C_Item.GetItemStats) or GetItemStats
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local physical
    if not casts(spec) then
        physical = {}
        for key, value in pairs(weights) do physical[key] = value end
        for _, key in ipairs(CASTER_ONLY) do physical[key] = nil end
    end
    return function(link)
        if not getInfo(link) then return nil end
        local _, _, _, invType, _, classID, subClassID = getInstant(link)
        local stats = getStats(link)
        if type(stats) ~= "table" then return 0, true end
        local used = physical and forSpells(stats) and physical or weights
        -- (every weapon is scored as in the main hand; A.Compare takes off what the off hand loses)
        stats = spellStats(stats, link)
        return A.WeighStats(stats, { invType = invType, classID = classID, subClassID = subClassID },
            used, used.dps, used.ranged or used.dps)
    end
end

---------------------------------------------------------------------------
-- Our hit cap
---------------------------------------------------------------------------
-- Percent of hit on each item (10 rating points are 1%) and whether it is a caster's; an item's stats never change.
local hitOfLink, spellHit = {}, {}
local function hitOf(link, spellless)
    if not link then return 0 end
    local hit = hitOfLink[link]
    if hit then return spellless and spellHit[link] and 0 or hit end
    local getStats = (C_Item and C_Item.GetItemStats) or GetItemStats
    local stats = getStats and getStats(link)
    if type(stats) ~= "table" then return 0 end -- (not loaded yet: asked again)
    hit = (stats.ITEM_MOD_HIT_RATING_SHORT or 0) / 10
    hitOfLink[link], spellHit[link] = hit, forSpells(stats)
    return spellless and spellHit[link] and 0 or hit
end

-- The spec of our own weights in use, or nil while another engine scores.
local function ourSpec()
    local engine = A.Engine()
    if not engine or engine.id ~= "qtp" then return nil end
    local scale = A.Scale()
    return scale and specOf(scale.id)
end

-- What to take off the plain difference of two scores, so that hit counts only up to the cap: `item` (and `also`)
-- take the place of `out1` and `out2` in `worn`. 0 unless our own weights are in use.
function A.HitCorrection(item, worn, out1, out2, also)
    if not item.link then return 0 end
    local spec = ourSpec()
    if not (spec and spec.hitCap and spec.w.hit) then return 0 end
    local spellless = not casts(spec)
    local new = hitOf(item.link, spellless) + hitOf(also and also.link, spellless)
    local old = hitOf(out1 and out1.link, spellless) + hitOf(out2 and out2.link, spellless)
    if new == 0 and old == 0 then return 0 end
    local now = 0
    for _, have in pairs(worn) do now = now + hitOf(have.link, spellless) end
    local cap = hitCapOf(spec)
    local useful = math.min(cap, now - old + new) - math.min(cap, now)
    local weight = A.LevelWeights(weightsOf(spec), UnitLevel("player")).hit
    return weight * (useful - (new - old))
end

-- What a weapon's score loses in the off hand, as a number to add (0 or less): its damage counts for less there.
function A.OffHandLoss(link)
    local spec = link and ourSpec()
    if not (spec and spec.w.offhand) then return 0 end
    local getStats = (C_Item and C_Item.GetItemStats) or GetItemStats
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local _, _, _, _, _, classID = getInstant(link)
    local stats = classID == 2 and getStats(link)
    if type(stats) ~= "table" then return 0 end
    return (stats[DPS] or 0) * (spec.w.offhand - (spec.w.dps or 0))
end

---------------------------------------------------------------------------
-- Engines
---------------------------------------------------------------------------
local ENGINES = { Pawn, GQ, QTP } -- (ours last: the one used when there is no other)

-- The scoring addons that are loaded, in a fixed order.
function A.Engines()
    local out = {}
    for _, engine in ipairs(ENGINES) do
        if engine.present() then out[#out + 1] = engine end
    end
    return out
end

-- Two choices of who scores. The one made in the auction lists (ahEngine, ahScale) is theirs alone; tooltips, bag
-- arrows, quest rewards and "who does what" keep the player's general one (engine, scale), which the lists follow
-- until a choice is made in them. Outside AsGlobal everything here answers for the lists.
local general = false

function A.AsGlobal(fn, ...)
    local was = general
    general = true
    local ok, a, b, c = pcall(fn, ...)
    general = was
    if not ok then error(a, 0) end
    return a, b, c
end

-- The engine picked by the player, or the first one there.
function A.Engine()
    local s = A.Settings()
    local chosen = not general and s.ahEngine or s.engine
    -- (no list built: the bag marks ask many times a second)
    local first
    for _, engine in ipairs(ENGINES) do
        if engine.present() then
            if engine.id == chosen then return engine end
            first = first or engine
        end
    end
    return first
end

-- Is there a scoring addon to choose instead of our own weights?
function A.HasScoringAddon()
    return (Pawn.present() or GQ.present()) and true or false
end

-- What was compared with the old choice is compared again: the lists and the quest rewards.
function A.EngineChanged()
    local C = ns.TrackerShare and ns.TrackerShare.C
    if C then
        if C.forgetUpgrades then C.forgetUpgrades() end
        if C.queueRender then C.queueRender() end
    end
    if A.Shared and A.Shared.Invalidate then A.Shared.Invalidate(0) end
    if ns.UpgradeWindow then ns.UpgradeWindow.Update() end
    if A.Marks then A.Marks.Forget() end
end

-- The player's choice of who scores ("" = automatic: the first of Pawn, GearQuest, our own).
function A.SetEngine(id)
    A.Settings().engine = id
    -- (our upgrade marks were picked over Pawn's or GearQuest's: another scorer gives theirs back)
    local conflicts = ns.Conflicts
    if id ~= "qtp" and conflicts and conflicts.Mine and conflicts.Mine("upgradeTooltip") then
        conflicts.Choose("upgradeTip_pawn", "other")
        conflicts.Choose("upgradeTip_gearquest", "other")
    end
    A.EngineChanged()
end

-- A choice made in the auction lists: they are worked out again, nothing else changes.
local function listsChanged()
    if A.Shared and A.Shared.Rescore then
        local engine = A.Engine()
        A.Shared.Rescore(engine and engine.name)
    end
    local C = ns.TrackerShare and ns.TrackerShare.C
    if C and C.queueRender then C.queueRender() end
    if ns.UpgradeWindow then ns.UpgradeWindow.Update() end
end

function A.SetListEngine(id)
    A.Settings().ahEngine = id
    listsChanged()
end

function A.SetListScale(engineID, scaleID)
    local s = A.Settings()
    if type(s.ahScale) ~= "table" then s.ahScale = {} end
    s.ahScale[engineID] = scaleID
    listsChanged()
end

-- The scale in use, all scales of the engine, and the engine. The scale is nil when the engine has none.
function A.Scale()
    local engine = A.Engine()
    if not engine then return nil, {}, nil end
    local scales = engine.scales()
    local s = A.Settings()
    local chosen = not general and type(s.ahScale) == "table" and s.ahScale[engine.id] or s.scale[engine.id]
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
    return (Pawn.present() or GQ.present() or QTP.present()) and true or false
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

-- A hunter is never offered a thrown weapon.
function A.NeverRanged(invType)
    return invType == "INVTYPE_THROWN" and select(2, UnitClass("player")) == "HUNTER"
end

-- worn[slot] = { score, itemID, invType } for what is equipped. Returns how much `item` (same fields) adds,
-- the score it replaces and a note ("offhand": the off hand is left empty), or nil when it cannot go anywhere.
local function compare(item, worn, dualWield)
    local slots = SLOTS[item.invType]
    if not slots then return nil end
    local main = worn[16]
    local twoHanded = main and main.invType == "INVTYPE_2HWEAPON"

    if item.invType == "INVTYPE_2HWEAPON" then
        local off = worn[17]
        local base = (main and main.score or 0) + (off and off.score + A.OffHandLoss(off.link) or 0)
        return item.score - base, base, nil, main, worn[17]
    end
    local off = item.invType == "INVTYPE_WEAPONOFFHAND"
    if off and not dualWield then return nil end
    -- With a two-hand weapon worn, a shield or off-hand item alone cannot be used; a one-hand weapon is measured
    -- against the two-hander.
    if twoHanded then
        if slots[1] == 17 then return nil end
        if slots[1] == 16 then return item.score - main.score, main.score, "offhand", main end
    end

    local gain, base, replaced
    for i, slot in ipairs(slots) do
        if i == 1 or item.invType ~= "INVTYPE_WEAPON"
            or (dualWield and not (worn[slot] and A.HeldOnly(worn[slot]))) then
            local have = worn[slot]
            local score = have and have.score or 0
            local new = item.score
            if slot == 17 then
                new = new + A.OffHandLoss(item.link)
                if have then score = score + A.OffHandLoss(have.link) end
            end
            -- A second copy of the same ring, trinket or weapon can only replace the first one when it can never be
            -- had twice: a quest pays out once, and a unique item is worn once. One bought at auction may fill the
            -- other slot.
            if have and have.itemID == item.itemID and (item.questID or A.OneOnly(item.link)) then
                return new - score, score, nil, have
            end
            if not gain or new - score > gain then gain, base, replaced = new - score, score, have end
        end
    end
    return gain, base, nil, replaced
end

-- How big an upgrade is, as a share of what is replaced - the same way Pawn and the other upgrade addons count it,
-- so the numbers can be compared. Weak gear scores next to nothing, so the share is capped. nil when nothing is
-- replaced.
-- A share over +300% only says that the worn item is next to worthless for this build (a cloth helm with spirit on
-- a hunter), not how good the new one is: it is shown as "more than +300%". Lists break the tie by the gain itself.
local MOST = 3
A.PERCENT_MOST = MOST
-- The score of an ordinary piece of what is worn: the mean of the scored items.
local function typical(worn)
    local sum, n = 0, 0
    for _, have in pairs(worn or {}) do
        if type(have) == "table" and (have.score or 0) > 0 then sum, n = sum + have.score, n + 1 end
    end
    return n > 0 and sum / n or 0
end

-- `worn` (optional) makes the share honest: the item replaced counts for no less than an ordinary piece of what is
-- worn, so a good item over a worthless one (spirit and intellect on a hunter) reads as what it adds to the whole
-- set, not as +1000% of nothing.
function A.Percent(delta, base, worn)
    if not base or base <= 0 then return nil end
    return math.min(MOST, delta / math.max(base, typical(worn)))
end

-- "+45%", or ">+300%" at the cap. `format` takes the number ("+%d%% upgrade").
function A.PercentText(pct, format)
    local text = (format or "+%d%%"):format(math.floor(math.min(pct, MOST) * 100 + 0.5))
    return pct >= MOST and ">" .. text or text
end

function A.Compare(item, worn, dualWield)
    if A.NeverRanged(item.invType) then return nil end
    local delta, base, note, out1, out2 = compare(item, worn, dualWield)
    if delta then delta = delta + A.HitCorrection(item, worn, out1, out2) end
    return delta, base, note
end
