-- Our "QTP" stat weights (Auction/Weights.lua) beside GearQuest's and Pawn's, read from the installed addons, for
-- tuning. Every column is scaled so that the spec's main stat is 1. Writes dist/weights_comparison.md.
--
--   lua tools/compare_weights.lua "G:/World of Warcraft/_forever_/Interface/AddOns"
local addons = arg[1] or "G:/World of Warcraft/_forever_/Interface/AddOns"

local ns = { Auction = {} }
assert(loadfile("Auction/Weights.lua"))("QuestTrackerPro", ns)

-- GearQuest: its scoring table.
local GQ = {}
assert(loadfile(addons .. "/GearQuestForever/_generated/ScoringWeights.generated.lua"))("GearQuestForever", GQ)

-- Pawn: its "Classic" scales, caught as they are added (Forever's branch).
local pawn = {}
_G.PawnCore = { IsClassic = true, IsForever = true }
_G.PawnAddPluginScaleFromTemplate = function(_, classID, specID, values)
    if specID then pawn[classID .. "." .. specID] = values end
    return {}
end
local addScales
-- (the rest of what the file touches on the way: class names and extra settings on the scales added)
_G.PawnGetClassInfo = function() return "" end
_G.PawnIgnoreStatValue, _G.SECONDARYHANDSLOT = -1000000, ""
_G.PawnAddPluginScaleProvider = function(_, _, add) addScales = add end
_G.PawnLocal = setmetatable({}, { __index = function() return setmetatable({}, { __index = function() return "" end }) end })
assert(loadfile(addons .. "/Pawn/ClassicHawsJon.lua"))("Pawn", {})
-- (after the Classic scales come extras that need the game: all 28 specs are caught by then)
local ok, problem = pcall(addScales)
if not (ok or (pawn["1.1"] and pawn["11.4"])) then error(problem) end

-- class, spec, main stat, GearQuest's id, Pawn's "class.spec"
local SPECS = {
    { "WARRIOR", "ARMS", "str", "arms", "1.1" }, { "WARRIOR", "FURY", "str", "fury", "1.2" },
    { "WARRIOR", "PROT", "sta", "protection", "1.3" },
    { "PALADIN", "HOLY", "heal", "holy", "2.1" }, { "PALADIN", "PROT", "sta", "protection", "2.2" },
    { "PALADIN", "RET", "str", "retribution", "2.3" },
    { "HUNTER", "BM", "agi", "beast_mastery", "3.1" }, { "HUNTER", "MM", "agi", "marksmanship", "3.2" },
    { "HUNTER", "SV", "agi", "survival", "3.3" },
    { "ROGUE", "ASSA", "agi", "assassination", "4.1" }, { "ROGUE", "COMBAT", "agi", "combat", "4.2" },
    { "ROGUE", "SUB", "agi", "subtlety", "4.3" },
    { "PRIEST", "DISC", "heal", "discipline", "5.1" }, { "PRIEST", "HOLY", "heal", "holy", "5.2" },
    { "PRIEST", "SHADOW", "sp", "shadow", "5.3" },
    { "SHAMAN", "ELE", "sp", "elemental", "7.1" }, { "SHAMAN", "ENH", "str", "enhancement", "7.2" },
    { "SHAMAN", "RESTO", "heal", "restoration", "7.3" },
    { "MAGE", "ARCANE", "sp", "arcane", "8.1" }, { "MAGE", "FIRE", "sp", "fire", "8.2" },
    { "MAGE", "FROST", "sp", "frost", "8.3" },
    { "WARLOCK", "AFFLI", "sp", "affliction", "9.1" }, { "WARLOCK", "DEMO", "sp", "demonology", "9.2" },
    { "WARLOCK", "DESTRO", "sp", "destruction", "9.3" },
    { "DRUID", "BALANCE", "sp", "balance", "11.1" }, { "DRUID", "CAT", "agi", "feral", "11.2" },
    { "DRUID", "BEAR", "sta", "bear", "11.3" }, { "DRUID", "RESTO", "heal", "restoration", "11.4" },
}

local STATS = { "str", "agi", "sta", "int", "spi", "ap", "rap", "feralAp", "sp", "heal", "mp5", "hit", "crit", "haste",
    "expertise", "defense", "dodge", "parry", "blockRating", "blockValue", "armor", "dps", "ranged", "offhand" }

local function best(...)
    local out
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if v and v ~= 0 and (not out or v > out) then out = v end
    end
    return out
end

local function fromPawn(v)
    if not v then return {} end
    return {
        str = v.Strength, agi = v.Agility, sta = v.Stamina, int = v.Intellect, spi = v.Spirit, ap = v.Ap, rap = v.Rap,
        feralAp = v.FeralAp, sp = best(v.SpellDamage, v.SpellPower), heal = best(v.Healing, v.SpellPower), mp5 = v.Mp5,
        hit = best(v.HitRating, v.SpellHitRating), crit = best(v.CritRating, v.SpellCritRating),
        haste = best(v.HasteRating, v.SpellHasteRating), expertise = v.ExpertiseRating, defense = v.DefenseRating,
        dodge = v.DodgeRating, parry = v.ParryRating, blockRating = v.BlockRating, blockValue = v.BlockValue,
        armor = v.Armor, dps = best(v.Dps, v.MeleeDps), ranged = best(v.Dps, v.RangedDps),
    }
end

local function fromGQ(class, id)
    local spec = GQ.ScoringWeights[class] and GQ.ScoringWeights[class][id]
    if not spec then return {} end
    local out = {}
    for k, v in pairs(spec.weights) do out[k] = v end
    out.dps, out.ranged = spec.dpsWeight, spec.dpsWeightRanged
    return out
end

local function ours(class, id)
    for _, spec in ipairs(ns.Auction.Weights[class] or {}) do
        if spec.id == id then return spec.w end
    end
    return {}
end

local function scaled(w, main)
    local by = w[main]
    if not by or by == 0 then return w, false end
    local out = {}
    for k, v in pairs(w) do
        if type(v) == "number" then out[k] = v / by end
    end
    return out, true
end

local function cell(v) return (v and v ~= 0) and ("%.2f"):format(v) or "-" end

local out = { "# Stat weights: QTP vs GearQuest vs Pawn", "",
    "Each column is scaled so the spec's main stat is 1. Crit, hit, haste, expertise, dodge and parry are per 1%.",
    "Marked `<<`: a stat where ours is at least twice, or at most half, the average of the other two." }
local summary = {}
for _, s in ipairs(SPECS) do
    local class, id, main = s[1], s[2], s[3]
    local q, okQ = scaled(ours(class, id), main)
    local g, okG = scaled(fromGQ(class, s[4]), main)
    local p, okP = scaled(fromPawn(pawn[s[5]]), main)
    out[#out + 1] = ""
    out[#out + 1] = ("## %s %s (main stat: %s)"):format(class, id, main)
    if not (okQ and okG and okP) then
        out[#out + 1] = ("Not scaled (no main stat): %s%s%s"):format(okQ and "" or "QTP ", okG and "" or "GearQuest ",
            okP and "" or "Pawn")
    end
    out[#out + 1] = ""
    out[#out + 1] = "| stat | QTP | GearQuest | Pawn | |"
    out[#out + 1] = "|---|---|---|---|---|"
    local far = {}
    for _, stat in ipairs(STATS) do
        local a, b, c = q[stat], okG and g[stat] or nil, okP and p[stat] or nil
        if (a or 0) ~= 0 or (b or 0) ~= 0 or (c or 0) ~= 0 then
            local sum, n = 0, 0
            if okG then sum, n = sum + (g[stat] or 0), n + 1 end
            if okP then sum, n = sum + (p[stat] or 0), n + 1 end
            local mean = n > 0 and sum / n or 0
            local mine = a or 0
            -- (tiny weights differ by large factors without mattering)
            local mark = math.max(mine, mean) >= 0.1 and (mine >= 2 * mean or mine <= mean / 2)
            if mark then far[#far + 1] = ("%s %s/%s"):format(stat, cell(a), cell(mean)) end
            out[#out + 1] = ("| %s | %s | %s | %s | %s |"):format(stat, cell(a), cell(b), cell(c), mark and "<<" or "")
        end
    end
    summary[#summary + 1] = ("%-8s %-7s %2d  %s"):format(class, id, #far, table.concat(far, ", "))
end

local file = io.open("dist/weights_comparison.md", "wb")
if not file then
    os.execute("mkdir dist")
    file = assert(io.open("dist/weights_comparison.md", "wb"))
end
file:write(table.concat(out, "\n") .. "\n")
file:close()
print("Stats far from the others (ours/average of GearQuest and Pawn):")
print(table.concat(summary, "\n"))
