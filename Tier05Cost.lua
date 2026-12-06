-- Tier 0.5 (Dungeon Set 2) chain: the gold still to spend, step by step, grouped by the gear each part upgrades.
-- Pure data and logic; QuestTracker.lua gives it the game (quest state, item counts, prices) through `api`.
local _, ns = ...

local M = {}
ns.T05Cost = M

-- Quest IDs per faction and class (WoW Forever): An Earnest Proposition, Just Compensation, Anthion's Parting
-- Words, Saving the Best for Last; then the older IDs of the same steps (a character may have done those).
local EP = {
    Alliance = { DRUID = 84147, HUNTER = 84148, MAGE = 84149, PALADIN = 84150, PRIEST = 84151, ROGUE = 84152, WARLOCK = 84153, WARRIOR = 84154, SHAMAN = 97447 },
    Horde = { DRUID = 84155, HUNTER = 84156, MAGE = 84157, PRIEST = 84158, ROGUE = 84159, SHAMAN = 84160, WARLOCK = 84161, WARRIOR = 84162, PALADIN = 97411 },
}
local JC = {
    Alliance = { DRUID = 84163, HUNTER = 84164, MAGE = 84165, PALADIN = 84166, PRIEST = 84167, ROGUE = 84168, WARLOCK = 84169, WARRIOR = 84170, SHAMAN = 97448 },
    Horde = { DRUID = 84171, HUNTER = 84172, MAGE = 84173, PRIEST = 84174, ROGUE = 84175, SHAMAN = 84176, WARLOCK = 84177, WARRIOR = 84178, PALADIN = 97412 },
}
local PW = {
    Alliance = { DRUID = 84179, HUNTER = 84180, MAGE = 84181, PALADIN = 84182, PRIEST = 84183, ROGUE = 84184, WARLOCK = 84185, WARRIOR = 84186, SHAMAN = 97449 },
    Horde = { DRUID = 84187, HUNTER = 84188, MAGE = 84189, PRIEST = 84190, ROGUE = 84191, SHAMAN = 84192, WARLOCK = 84193, WARRIOR = 84194, PALADIN = 97413 },
}
local SB = {
    Alliance = { DRUID = 84195, HUNTER = 84196, MAGE = 84197, PALADIN = 84198, PRIEST = 84199, ROGUE = 84200, WARLOCK = 84201, WARRIOR = 84202, SHAMAN = 97450 },
    Horde = { DRUID = 84203, HUNTER = 84204, MAGE = 84205, PRIEST = 84206, ROGUE = 84207, SHAMAN = 84208, WARLOCK = 84209, WARRIOR = 84210, PALADIN = 97414 },
}
local OLD = {
    { Alliance = { DRUID = 8905, HUNTER = 8906, MAGE = 8907, PALADIN = 8908, PRIEST = 8909, ROGUE = 8910, WARLOCK = 8911, WARRIOR = 8912 },
      Horde = { DRUID = 8913, HUNTER = 8914, MAGE = 8915, PRIEST = 8916, ROGUE = 8917, SHAMAN = 8918, WARLOCK = 8919, WARRIOR = 8920 } },
    { Alliance = { DRUID = 8926, HUNTER = 8931, MAGE = 8932, PALADIN = 8933, PRIEST = 8934, ROGUE = 8935, WARLOCK = 8936, WARRIOR = 8937 },
      Horde = { DRUID = 8927, HUNTER = 8938, MAGE = 8939, PRIEST = 8940, ROGUE = 8941, SHAMAN = 8942, WARLOCK = 8943, WARRIOR = 8944 } },
    { Alliance = { DRUID = 8951, HUNTER = 8952, MAGE = 8953, PALADIN = 8954, PRIEST = 8955, ROGUE = 8956, WARLOCK = 8958, WARRIOR = 8959 },
      Horde = { SHAMAN = 8957, DRUID = 9016, HUNTER = 9017, MAGE = 9018, PRIEST = 9019, ROGUE = 9020, WARLOCK = 9021, WARRIOR = 9022 } },
    { Alliance = { DRUID = 8999, HUNTER = 9000, MAGE = 9001, PALADIN = 9002, PRIEST = 9003, ROGUE = 9004, WARLOCK = 9005, WARRIOR = 9006 },
      Horde = { DRUID = 9007, HUNTER = 9008, PRIEST = 9009, ROGUE = 9010, SHAMAN = 9011, WARLOCK = 9012, WARRIOR = 9013, MAGE = 9014 } },
}
local FACTION_STEPS = {
    Alliance = { supernatural = 8922, back = 8977, search = 8929, bodley = 8960, report = 8997 },
    Horde = { supernatural = 8923, back = 8978, search = 8930, bodley = 9032, report = 8998 },
}

-- Tier 0 pieces by slot: 1 helm, 2 shoulders, 3 chest, 4 bracers, 5 gloves, 6 belt, 7 legs, 8 boots.
local T0 = {
    WARRIOR = { { 16731, "Helm of Valor" }, { 16733, "Spaulders of Valor" }, { 16730, "Breastplate of Valor" }, { 16735, "Bracers of Valor" }, { 16737, "Gauntlets of Valor" }, { 16736, "Belt of Valor" }, { 16732, "Legplates of Valor" }, { 16734, "Boots of Valor" } },
    PALADIN = { { 16727, "Lightforge Helm" }, { 16729, "Lightforge Spaulders" }, { 16726, "Lightforge Breastplate" }, { 16722, "Lightforge Bracers" }, { 16724, "Lightforge Gauntlets" }, { 16723, "Lightforge Belt" }, { 16728, "Lightforge Legplates" }, { 16725, "Lightforge Boots" } },
    HUNTER = { { 16677, "Beaststalker's Cap" }, { 16679, "Beaststalker's Mantle" }, { 16674, "Beaststalker's Tunic" }, { 16681, "Beaststalker's Bindings" }, { 16676, "Beaststalker's Gloves" }, { 16680, "Beaststalker's Belt" }, { 16678, "Beaststalker's Pants" }, { 16675, "Beaststalker's Boots" } },
    ROGUE = { { 16707, "Shadowcraft Cap" }, { 16708, "Shadowcraft Spaulders" }, { 16721, "Shadowcraft Tunic" }, { 16710, "Shadowcraft Bracers" }, { 16712, "Shadowcraft Gloves" }, { 16713, "Shadowcraft Belt" }, { 16709, "Shadowcraft Pants" }, { 16711, "Shadowcraft Boots" } },
    PRIEST = { { 16693, "Devout Crown" }, { 16695, "Devout Mantle" }, { 16690, "Devout Robe" }, { 16697, "Devout Bracers" }, { 16692, "Devout Gloves" }, { 16696, "Devout Belt" }, { 16694, "Devout Skirt" }, { 16691, "Devout Sandals" } },
    SHAMAN = { { 16667, "Coif of Elements" }, { 16669, "Pauldrons of Elements" }, { 16666, "Vest of Elements" }, { 16671, "Bindings of Elements" }, { 16672, "Gauntlets of Elements" }, { 16673, "Cord of Elements" }, { 16668, "Kilt of Elements" }, { 16670, "Boots of Elements" } },
    MAGE = { { 16686, "Magister's Crown" }, { 16689, "Magister's Mantle" }, { 16688, "Magister's Robes" }, { 16683, "Magister's Bindings" }, { 16684, "Magister's Gloves" }, { 16685, "Magister's Belt" }, { 16687, "Magister's Leggings" }, { 16682, "Magister's Boots" } },
    WARLOCK = { { 16698, "Dreadmist Mask" }, { 16701, "Dreadmist Mantle" }, { 16700, "Dreadmist Robe" }, { 16703, "Dreadmist Bracers" }, { 16705, "Dreadmist Wraps" }, { 16702, "Dreadmist Belt" }, { 16699, "Dreadmist Leggings" }, { 16704, "Dreadmist Sandals" } },
    DRUID = { { 16720, "Wildheart Cowl" }, { 16718, "Wildheart Spaulders" }, { 16706, "Wildheart Vest" }, { 16714, "Wildheart Bracers" }, { 16717, "Wildheart Gloves" }, { 16716, "Wildheart Belt" }, { 16719, "Wildheart Kilt" }, { 16715, "Wildheart Boots" } },
}

-- What a step costs: money the quest takes on turn-in (copper, from Wowhead Forever's "Required money") and items
-- that can be bought (vendor or Auction House): { itemID, count, English name }. Items only found in the world
-- (blood samples, ectoplasm, drops) cost nothing.
local GOLD = 10000
local COSTS = {
    ep = { money = 20 * GOLD },
    [8921] = { money = 40 * GOLD, items = { { 16006, 1, "Delicate Arcanite Converter" }, { 16203, 4, "Greater Eternal Essence" },
        { 13423, 10, "Stonescale Oil" } } },
    [8928] = { items = { { 21939, 1, "Fel Elemental Rod" } } },
    [8947] = { items = { { 11371, 3, "Dark Iron Bar" }, { 12810, 20, "Enchanted Leather" }, { 14342, 3, "Mooncloth" },
        { 15407, 4, "Cured Rugged Hide" } } },
    [8950] = { items = { { 20520, 4, "Dark Rune" }, { 14344, 8, "Large Brilliant Shard" } } },
    [8961] = { items = { { 22014, 1, "Hallowed Brazier" } } },
    [8994] = { items = { { 13512, 1, "Flask of Supreme Power" } } },
}

-- Every quest of the chain (any class, any faction): id -> true.
local ALL = {}
local function addAll(t)
    for _, list in pairs(t) do
        for _, id in pairs(list) do ALL[id] = true end
    end
end
for _, t in ipairs({ EP, JC, PW, SB }) do addAll(t) end
for _, t in ipairs(OLD) do addAll(t) end
for _, f in pairs(FACTION_STEPS) do
    for _, id in pairs(f) do ALL[id] = true end
end
for _, id in ipairs({ 8921, 8924, 8925, 8928, 8945, 8946, 8947, 8948, 8949, 8950, 9015, 8961, 8962, 8963, 8964, 8965,
    8966, 8967, 8968, 8969, 8970, 8985, 8986, 8987, 8988, 8989, 8990, 8991, 8992, 8994, 8995, 8996 }) do
    ALL[id] = true
end

-- Who a step is for: id -> { faction, class or nil }. Faction-only steps (the summons, the report) have no class.
local OWNER = {}
for _, t in ipairs({ EP, JC, PW, SB }) do
    for faction, list in pairs(t) do
        for class, id in pairs(list) do OWNER[id] = { faction, class } end
    end
end
for _, t in ipairs(OLD) do
    for faction, list in pairs(t) do
        for class, id in pairs(list) do OWNER[id] = { faction, class } end
    end
end
for faction, f in pairs(FACTION_STEPS) do
    for _, id in pairs(f) do OWNER[id] = { faction } end
end

-- "Alliance" / "Horde" and the class token a Tier 0.5 step belongs to (nil, nil for a step of the other kind).
-- The quest database has no race mask for these, so the tracker asks here.
function M.owner(questID)
    local o = OWNER[questID]
    if o then return o[1], o[2] end
end

-- The same step under its other IDs (the old 89xx quest and the new 84xxx one): id -> { ids }.
local SAME = {}
for _, group in ipairs({ EP, JC, PW, SB }) do
    for faction, list in pairs(group) do
        for class, id in pairs(list) do
            local n = (group == EP and 1) or (group == JC and 2) or (group == PW and 3) or 4
            local old = OLD[n][faction][class]
            if old then
                SAME[id] = { old }
                SAME[old] = { id }
            end
        end
    end
end

-- Other IDs of the same step, or nil.
function M.sameStep(questID)
    return SAME[questID]
end

function M.isStep(questID)
    return ALL[questID] == true
end

-- The chain in order for one character: { { ids = { ... }, cost = key or nil, reward = group or nil } }. A step
-- with alternatives (the relic, the summons) lists them all.
local function stepsFor(faction, class)
    local f = FACTION_STEPS[faction]
    if not (f and EP[faction] and EP[faction][class]) then return nil end
    local function own(new, n)
        local ids = { new[faction][class] }
        local old = OLD[n][faction][class]
        if old then ids[#ids + 1] = old end
        return ids
    end
    local function one(id, cost) return { ids = { id }, cost = cost } end
    local steps = {
        { ids = own(EP, 1), cost = "ep", reward = 1 },
        one(f.supernatural), one(8921, 8921), one(8924), one(8925), one(8928, 8928), one(f.back),
        { ids = own(JC, 2), reward = 2 },
        one(f.search), one(8945), one(8946), one(8947, 8947), one(8948), one(8949), one(8950, 8950), one(9015),
        { ids = own(PW, 3), reward = 3 },
        one(f.bodley), one(8961, 8961), { ids = { 8962, 8963, 8964, 8965 } }, { ids = { 8966, 8967, 8968, 8969 } },
        one(8970), { ids = { 8985, 8986, 8987, 8988 } }, { ids = { 8989, 8990, 8991, 8992 } }, one(8994, 8994),
        one(8995), one(8996), one(f.report),
        { ids = own(SB, 4), reward = 4 },
    }
    return steps
end

-- The Tier 0 slots each part of the chain upgrades: bracers; belt and gloves; boots, legs and shoulders; helm
-- and chest.
local GROUP_SLOTS = { { 4 }, { 6, 5 }, { 8, 7, 2 }, { 1, 3 } }

-- api: { faction, class, done(id), onQuest(id), count(itemID) (bags and bank), price(itemID) (copper or nil),
-- itemName(itemID, fallback) }.
-- Returns nil for a class or faction the chain does not know, else:
-- { total = copper still to spend on known prices, unknown = true when an item has no price,
--   groups = { { pieces = { names }, done = bool, cost = copper, unknown = bool,
--     lines = { { kind = "money" | "item", name, count, cost (nil: no price), itemID } } } } }
function M.summary(api)
    local steps = stepsFor(api.faction, api.class)
    if not steps then return nil end
    -- A step is behind the player once it is done or any later step is done or in the quest log.
    local reached = 0
    for i, s in ipairs(steps) do
        for _, id in ipairs(s.ids) do
            if api.done(id) then reached = math.max(reached, i) end
            if api.onQuest(id) then reached = math.max(reached, i - 1) end
        end
    end
    local out = { total = 0, unknown = false, groups = {} }
    local group = 1
    local current = { lines = {}, cost = 0, unknown = false }
    for i, s in ipairs(steps) do
        local c = s.cost and COSTS[s.cost]
        if c and i > reached then
            if c.money then
                current.lines[#current.lines + 1] = { kind = "money", cost = c.money }
                current.cost = current.cost + c.money
            end
            for _, it in ipairs(c.items or {}) do
                local need = math.max(0, it[2] - (api.count(it[1]) or 0))
                if need > 0 then
                    local each = api.price(it[1])
                    local cost = each and each * need or nil
                    current.lines[#current.lines + 1] = { kind = "item", itemID = it[1], count = need, cost = cost,
                        name = api.itemName(it[1], it[3]) }
                    if cost then current.cost = current.cost + cost else current.unknown = true end
                end
            end
        end
        if s.reward then
            current.done = i <= reached
            current.pieces = {}
            for _, slot in ipairs(GROUP_SLOTS[group]) do
                local p = T0[api.class] and T0[api.class][slot]
                if p then current.pieces[#current.pieces + 1] = api.itemName(p[1], p[2]) end
            end
            out.total = out.total + current.cost
            out.unknown = out.unknown or current.unknown
            out.groups[#out.groups + 1] = current
            group = group + 1
            current = { lines = {}, cost = 0, unknown = false }
        end
    end
    return out
end
