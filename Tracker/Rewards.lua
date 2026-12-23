-- Quest Tracker Pro, tracker: Rewards and upgrades (Pawn, GearQuest) and the quest chains leading to them.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, areaName, buildIndex, field, getIcon, itemInfo = S.QDB, S.areaName, S.buildIndex, S.field, S.getIcon, S.itemInfo
local itemInfoInstant, itemName, journal, onQuest, playerPos, toWorld = S.itemInfoInstant, S.itemName, S.journal, S.onQuest, S.playerPos, S.toWorld
local zone = S.zone

---------------------------------------------------------------------------
-- Rewards and upgrades: what a quest gives and whether it is an upgrade for this character - Pawn's percentage
-- (its best scale) and GearQuest's upgrade mark. A 20%+ upgrade makes the quest, and the chain leading to it,
-- worth doing. Everything hangs off C (the other Tracker/ files use it).
---------------------------------------------------------------------------

do
    (function()
    local BIG = 0.20
    local cache, waiting = {}, {}
    local levelHint, lastSkillStamp, skillCache

    -- Every value of fn(...), or nothing when fn is missing or raises (zero table allocation).
    local function tailCall(ok, ...)
        if ok then return ... end
    end
    local function call(fn, ...)
        if not fn then return nil end
        return tailCall(pcall(fn, ...))
    end

    local spellNameFn = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
    local subClassInfoFn = (C_Item and C_Item.GetItemSubClassInfo) or GetItemSubClassInfo
    local isSpellKnownFn = IsPlayerSpell or (C_SpellBook and C_SpellBook.IsSpellKnown)

    -- Weapon subclass -> { spellID, fallbackName }. Matches WoW Forever / Classic weapon skills.
    local WEAPON_SPELL = {
        [0]  = { 196, "One-Handed Axes" },
        [1]  = { 197, "Two-Handed Axes" },
        [2]  = { 264, "Bows" },
        [3]  = { 266, "Guns" },
        [4]  = { 198, "One-Handed Maces" },
        [5]  = { 199, "Two-Handed Maces" },
        [6]  = { 200, "Polearms" },
        [7]  = { 201, "One-Handed Swords" },
        [8]  = { 202, "Two-Handed Swords" },
        [10] = { 227, "Staves" },
        [13] = { 15590, "Fist Weapons" },
        [15] = { 1180, "Daggers" },
        [16] = { 2567, "Thrown" },
        [18] = { 5011, "Crossbows" },
        [19] = { 5009, "Wands" },
    }
    -- Weapon subclasses each class can ever learn, and the minimum level to learn them.
    local CLASS_WEAPONS = {
        WARRIOR = { [0]=1, [1]=1, [2]=1, [3]=1, [4]=1, [5]=1, [6]=20, [7]=1, [8]=1, [10]=1, [13]=1, [15]=1, [16]=1, [18]=1 },
        PALADIN = { [0]=1, [1]=1, [4]=1, [5]=1, [6]=20, [7]=1, [8]=1 },
        HUNTER  = { [0]=1, [1]=1, [2]=1, [3]=1, [6]=20, [7]=1, [8]=1, [10]=1, [13]=1, [15]=1, [16]=1, [18]=1 },
        ROGUE   = { [0]=1, [2]=1, [3]=1, [4]=1, [7]=1, [13]=1, [15]=1, [16]=1, [18]=1 },
        PRIEST  = { [4]=1, [10]=1, [15]=1, [19]=1 },
        SHAMAN  = { [0]=1, [1]=20, [4]=1, [5]=20, [10]=1, [13]=1, [15]=1 },
        MAGE    = { [7]=1, [10]=1, [15]=1, [19]=1 },
        WARLOCK = { [7]=1, [10]=1, [15]=1, [19]=1 },
        DRUID   = { [4]=1, [5]=1, [6]=20, [10]=1, [13]=1, [15]=1 },
    }
    local DUAL_WIELD_SPELL = 674
    local DUAL_WIELD_LEVEL = { ROGUE = 10, WARRIOR = 20, HUNTER = 20 }
    local ARMOR_SPELL = {
        [1] = { 9078, "Cloth" },
        [2] = { 9077, "Leather" },
        [3] = { 8737, "Mail" },
        [4] = { 750,  "Plate Mail" },
    }
    local ARMOR_SLOTS = { 1, 3, 5, 6, 7, 8, 9, 10 }
    local SHIELD_CLASSES = { WARRIOR = true, PALADIN = true, SHAMAN = true }
    local RELIC_CLASSES = { [7] = "PALADIN", [8] = "DRUID", [9] = "SHAMAN" }
    local WEAPON_MASTERS = {
        Alliance = {
            { id = 11867, name = "Woo Ping",          city = "Stormwind City", skills = { [6]=true, [7]=true, [8]=true, [10]=true, [15]=true, [18]=true } },
            { id = 11865, name = "Buliwyf Stonehand", city = "Ironforge",      skills = { [0]=true, [1]=true, [3]=true, [4]=true, [5]=true, [13]=true } },
            { id = 13084, name = "Bixi Wobblebonk",   city = "Ironforge",      skills = { [15]=true, [16]=true, [18]=true } },
            { id = 11866, name = "Ilyenia Moonfire",  city = "Darnassus",      skills = { [2]=true, [10]=true, [13]=true, [15]=true, [16]=true } },
        },
        Horde = {
            { id = 11868, name = "Sayoc",             city = "Orgrimmar",      skills = { [0]=true, [1]=true, [2]=true, [13]=true, [15]=true, [16]=true } },
            { id = 2704,  name = "Hanashi",           city = "Orgrimmar",      skills = { [2]=true, [7]=true, [8]=true, [10]=true, [16]=true } },
            { id = 11869, name = "Ansekhwa",          city = "Thunder Bluff",  skills = { [3]=true, [4]=true, [5]=true, [10]=true } },
            { id = 11870, name = "Archibald",         city = "Undercity",      skills = { [6]=true, [7]=true, [8]=true, [15]=true, [18]=true } },
        },
    }

    local function currentLevel()
        local lvl = UnitLevel and UnitLevel("player") or 1
        if levelHint and levelHint > lvl then return levelHint end
        return lvl
    end

    local function currentClass()
        return C.playerClass or (UnitClass and select(2, UnitClass("player")))
    end

    local function currentFaction()
        return C.playerFaction or (UnitFactionGroup and UnitFactionGroup("player"))
    end

    -- Snapshot of known weapon/armor skills + dual wield.
    -- Returns (knownSub, anyWeaponKnown, dwKnown, knownArmor, anyArmorKnown, stamp).
    local function readSkills()
        local knownSub, anyKnown, parts = {}, false, {}
        local knownArmor, anyArmor = {}, false
        if isSpellKnownFn then
            for sub, info in pairs(WEAPON_SPELL) do
                if call(isSpellKnownFn, info[1]) == true then
                    knownSub[sub] = true
                    anyKnown = true
                    parts[#parts + 1] = "w" .. sub
                end
            end
            for sub, info in pairs(ARMOR_SPELL) do
                if call(isSpellKnownFn, info[1]) == true then
                    knownArmor[sub] = true
                    anyArmor = true
                    parts[#parts + 1] = "a" .. sub
                end
            end
        end
        if GetNumSkillLines and GetSkillLineInfo then
            local skillLines = {}
            local n = call(GetNumSkillLines) or 0
            for i = 1, n do
                local sname, isHeader, _, rank = call(GetSkillLineInfo, i)
                if sname and not isHeader and rank and rank > 0 then
                    skillLines[sname] = true
                end
            end
            for sub, info in pairs(WEAPON_SPELL) do
                if not knownSub[sub] then
                    local loc = (subClassInfoFn and call(subClassInfoFn, 2, sub))
                        or (spellNameFn and call(spellNameFn, info[1])) or info[2]
                    if skillLines[loc] or skillLines[info[2]] then
                        knownSub[sub] = true
                        anyKnown = true
                        parts[#parts + 1] = "w" .. sub
                    end
                end
            end
            for sub, info in pairs(ARMOR_SPELL) do
                if not knownArmor[sub] then
                    local loc = (subClassInfoFn and call(subClassInfoFn, 4, sub))
                        or (spellNameFn and call(spellNameFn, info[1])) or info[2]
                    if skillLines[loc] or skillLines[info[2]] then
                        knownArmor[sub] = true
                        anyArmor = true
                        parts[#parts + 1] = "a" .. sub
                    end
                end
            end
        end
        if GetInventoryItemID and itemInfoInstant then
            for _, slot in ipairs(ARMOR_SLOTS) do
                local eqID = call(GetInventoryItemID, "player", slot)
                if eqID then
                    local _, _, _, _, _, cid, scid = call(itemInfoInstant, eqID)
                    if cid == 4 and scid and ARMOR_SPELL[scid] and not knownArmor[scid] then
                        knownArmor[scid] = true
                        anyArmor = true
                        parts[#parts + 1] = "a" .. scid
                    end
                end
            end
        end
        local dwKnown = false
        if isSpellKnownFn and call(isSpellKnownFn, DUAL_WIELD_SPELL) == true then
            dwKnown = true
            parts[#parts + 1] = "dw"
        elseif GetInventoryItemID then
            local offID = call(GetInventoryItemID, "player", 17)
            if offID and itemInfoInstant and select(6, call(itemInfoInstant, offID)) == 2 then
                dwKnown = true
                parts[#parts + 1] = "dw"
            end
        end
        table.sort(parts)
        return knownSub, anyKnown, dwKnown, knownArmor, anyArmor, table.concat(parts, ",")
    end

    local function getSkills()
        if not skillCache then
            local ks, ak, dw, ka, aa, st = readSkills()
            skillCache = { ks, ak, dw, ka, aa, st }
        end
        return skillCache[1], skillCache[2], skillCache[3], skillCache[4], skillCache[5], skillCache[6]
    end

    local function skillNameFor(tableMap, classID, subClassID, itemSubType)
        local info = tableMap[subClassID]
        local fromSpell = info and spellNameFn and call(spellNameFn, info[1])
        if type(fromSpell) == "string" and fromSpell ~= "" then return fromSpell end
        local fromApi = subClassInfoFn and call(subClassInfoFn, classID, subClassID)
        if type(fromApi) == "string" and fromApi ~= "" then return fromApi end
        if type(itemSubType) == "string" and itemSubType ~= "" then return itemSubType end
        return info and info[2] or "?"
    end

    -- Checks whether the player can equip itemID now (or after training a weapon/armor skill or Dual Wield).
    -- Returns: usable (boolean), trainSubClass (number|"classTrainer"|nil), trainSkill (string|nil).
    local function checkItemUsability(itemID, atLevel)
        if not itemInfoInstant then return true end
        local _, _, _, instSlot, _, classID, subClassID = call(itemInfoInstant, itemID)
        if not classID then return true end
        local _, _, _, _, reqLevel, _, itemSubType, _, infoSlot = call(itemInfo, itemID)
        local equipSlot = infoSlot or instSlot
        local lvl = atLevel or currentLevel()
        if type(reqLevel) == "number" and reqLevel > lvl then return false end
        local cls = currentClass()
        if not cls then return true end
        if classID == 4 then
            if equipSlot == "INVTYPE_CLOAK" or subClassID == 0 or subClassID == 1 then return true end
            if subClassID == 2 then return cls ~= "MAGE" and cls ~= "PRIEST" and cls ~= "WARLOCK" end
            if subClassID == 3 then
                if cls == "WARRIOR" or cls == "PALADIN" then return true end
                if cls ~= "HUNTER" and cls ~= "SHAMAN" then return false end
                if lvl < 40 then return false end
                local _, _, _, knownArmor, anyArmor = getSkills()
                if anyArmor and not knownArmor[3] then
                    return true, "classTrainer", skillNameFor(ARMOR_SPELL, 4, 3, itemSubType)
                end
                return true
            end
            if subClassID == 4 then
                if (cls ~= "WARRIOR" and cls ~= "PALADIN") or lvl < 40 then return false end
                local _, _, _, knownArmor, anyArmor = getSkills()
                if anyArmor and not knownArmor[4] then
                    return true, "classTrainer", skillNameFor(ARMOR_SPELL, 4, 4, itemSubType)
                end
                return true
            end
            if subClassID == 6 then return SHIELD_CLASSES[cls] == true end
            if RELIC_CLASSES[subClassID] then return cls == RELIC_CLASSES[subClassID] end
            return true
        end
        if classID == 2 then
            local allowed = CLASS_WEAPONS[cls]
            local minLvl = allowed and allowed[subClassID]
            if not minLvl or lvl < minLvl then return false end
            if equipSlot == "INVTYPE_WEAPONOFFHAND" then
                local dwLvl = DUAL_WIELD_LEVEL[cls]
                if not dwLvl or lvl < dwLvl then return false end
            end
            local knownSub, anyKnown, dwKnown = getSkills()
            if anyKnown and WEAPON_SPELL[subClassID] and not knownSub[subClassID] then
                -- Shamans get 2H Axes/Maces from a talent rather than a Weapon Master.
                if cls == "SHAMAN" and (subClassID == 1 or subClassID == 5) then return false end
                return true, subClassID, skillNameFor(WEAPON_SPELL, 2, subClassID, itemSubType)
            end
            if equipSlot == "INVTYPE_WEAPONOFFHAND" and anyKnown and not dwKnown then
                local dwName = (spellNameFn and call(spellNameFn, DUAL_WIELD_SPELL)) or "Dual Wield"
                return true, "classTrainer", dwName
            end
        end
        return true
    end
    C.canUse = checkItemUsability -- (also asked by the auction upgrades)

    -- Whether this class can ever hold a weapon of this kind at this level: known without the item, so the upgrade
    -- searches drop the others before asking the server about them.
    function C.classWields(subClassID, level)
        local allowed = CLASS_WEAPONS[currentClass() or ""]
        if not allowed then return true end
        local needed = allowed[subClassID]
        return needed ~= nil and level >= needed
    end

    -- Nearest Weapon Master(s) or class trainer for an untrained upgrade: text, nearestNpcID.
    function C.trainInfo(u)
        if not (u and u.needsTrain) then return nil end
        if u.trainSubClass == "classTrainer" then
            return L.QT_TRAIN_CLASS, nil
        end
        local list = WEAPON_MASTERS[currentFaction() or ""]
        if not list then return nil end
        local pos = playerPos()
        local matches = {}
        for idx, m in ipairs(list) do
            if m.skills[u.trainSubClass] then
                local dist = idx * 1e9
                local spawns = field(QDB.Npc, m.id, "spawns")
                if pos and pos.cont and type(spawns) == "table" then
                    for area, coords in pairs(spawns) do
                        local mapID = zone.areaToMap and zone.areaToMap[area]
                        local c = type(coords) == "table" and coords[1]
                        if mapID and type(c) == "table" and c[1] and c[1] >= 0 then
                            local cont, wx, wy = toWorld(mapID, c[1], c[2])
                            if cont == pos.cont and wx then
                                local d = math.sqrt((wx - pos.wx) ^ 2 + (wy - pos.wy) ^ 2)
                                if d < dist then dist = d end
                            end
                        end
                    end
                end
                local name = field(QDB.Npc, m.id, "name") or m.name
                local z = field(QDB.Npc, m.id, "zoneID")
                local city = (z and areaName(z)) or m.city
                matches[#matches + 1] = { id = m.id, label = name .. " (" .. city .. ")", dist = dist }
            end
        end
        if #matches == 0 then return nil end
        table.sort(matches, function(a, b) return a.dist < b.dist end)
        local labels = {}
        for i = 1, math.min(2, #matches) do labels[i] = matches[i].label end
        return table.concat(labels, ", "), matches[1].id
    end

    function C.checkSkillChange()
        skillCache = nil
        local _, anyKnown, _, _, anyArmor, stamp = getSkills()
        if not anyKnown and not anyArmor then return false end
        if lastSkillStamp == nil then
            lastSkillStamp = stamp
            return false
        end
        if stamp ~= lastSkillStamp then
            lastSkillStamp = stamp
            return true
        end
        return false
    end

    local function linkOf(itemID)
        local link = itemInfo and select(2, call(itemInfo, itemID))
        if link then return link end
        if not waiting[itemID] then
            waiting[itemID] = true
            if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
        end
        return nil
    end

    -- (quest rewards go by the general choice of scoring, not by the one made in the auction lists)
    local function general(fn, ...)
        local A = ns.Auction
        if A and A.AsGlobal then return A.AsGlobal(fn, ...) end
        return fn(...)
    end

    -- Who scores (Auction/Score.lua): nil or "pawn" is Pawn's own upgrade check, else we compare by that scorer.
    local function scoringEngine()
        local A = ns.Auction
        local engine = A and A.Engine and A.Engine()
        return engine and engine.id or nil, engine and engine.name
    end

    -- An upgrade by GearQuest's or our own weights: pct, empty.
    local function scoredUpgrade(link)
        local A = ns.Auction
        local scorer = A.Scorer()
        local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
        if not (scorer and instant and GetInventoryItemLink) then return nil end
        local itemID, _, _, invType = instant(link)
        local score = scorer(link)
        if not score or score <= 0 then return nil end
        local worn = {}
        for slot = 1, 18 do
            local have = GetInventoryItemLink("player", slot)
            local id, kind, classID, subClassID, _
            if have then id, _, _, kind, _, classID, subClassID = instant(have) end
            -- (a fishing pole in hand is not the weapon to beat)
            if have and not (slot == 16 and classID == 2 and subClassID == 20) then
                worn[slot] = { score = scorer(have) or 0, itemID = id, invType = kind, link = have }
            end
        end
        local delta, base = A.Compare({ itemID = itemID, invType = invType, link = link, score = score,
            questID = true }, worn, -- (a quest pays out once: a ring already worn is only replaced by itself)
            CanDualWield and CanDualWield())
        if not delta or delta <= 0.001 then return nil end
        if base <= 0 then return nil, true end
        return A.Percent(delta, base, worn), nil, delta
    end

    -- { pct = Pawn's best upgrade (0.15 = 15%), empty = fills an empty slot, gq = GearQuest marks it } or nil.
    function C.upgrade(itemID)
        local u = cache[itemID]
        if u ~= nil then return u or nil end
        local link = linkOf(itemID)
        if not link then return nil end -- asked again once the item has loaded
        local equippable = (C_Item and C_Item.IsEquippableItem) or IsEquippableItem
        if equippable and not call(equippable, itemID) then
            cache[itemID] = false
            return nil
        end
        local usable, trainSubClass, trainSkill = checkItemUsability(itemID)
        if not usable then
            cache[itemID] = false
            return nil
        end
        local pct, empty, scale, existing, by, gain
        local engine, engineName = general(scoringEngine)
        if engine and engine ~= "pawn" then
            pct, empty, gain = general(scoredUpgrade, link)
            by = engineName
        elseif PawnGetItemData and PawnIsItemAnUpgrade then
            local item = call(PawnGetItemData, link)
            if item then
                local info = call(PawnIsItemAnUpgrade, item)
                for _, e in ipairs(type(info) == "table" and info or C.none) do
                    local p = e.PercentUpgrade
                    if p then
                        if PawnBigUpgradeThreshold and p >= PawnBigUpgradeThreshold then
                            empty, scale = true, scale or e.LocalizedScaleName
                        elseif not pct or p > pct then
                            pct, scale, existing = p, e.LocalizedScaleName, e.ExistingItemLink
                        end
                    end
                end
            end
        end
        -- GearQuest's list: its top picks per slot from the hunt list, kept only while they beat what is worn.
        local gq = engine ~= "qtp" and _G.GearQuest -- (our own weights: GearQuest is not asked)
        local ind = type(gq) == "table" and gq.Indicator
        local gqKnown = ind and ind.IsUpgradeItem and type(ind.upgradeItems) == "table" and next(ind.upgradeItems) ~= nil
        local gqUp = gqKnown and call(ind.IsUpgradeItem, ind, itemID) == true or false
        local needsTrain = trainSubClass ~= nil
        u = (pct or empty or gqUp) and { pct = pct, empty = empty, gq = gqUp, gqKnown = gqKnown and true or false,
            scale = scale, existing = existing, link = link, by = by, gain = gain,
            needsTrain = needsTrain, trainSubClass = trainSubClass, trainSkill = trainSkill } or false
        cache[itemID] = u
        return u or nil
    end

    function C.upgradeBig(u)
        return u ~= nil and (u.empty or (u.pct ~= nil and u.pct >= BIG)) or false
    end

    -- A number to compare upgrades by.
    function C.upgradeScore(u)
        if not u then return 0 end
        if u.empty then return 10 end
        -- (the share is capped: of two rewards at the cap the one that adds more wins)
        return (u.pct or 0.01) + math.min(u.gain or 0, 1e5) * 1e-9
    end

    -- "+23%" with Pawn's green arrow in front (plain: without it), and GearQuest's badge when it recommends it.
    local ARROW_UP = "|TInterface\\AddOns\\Pawn\\Textures\\UpgradeArrow:0|t"
    local GQ_BADGE = " |cffffd100GQ|r"
    function C.upgradeText(u, plain)
        if not u then return nil end
        local a = (not plain and not u.by and PawnGetItemData) and ARROW_UP or ""
        local text
        if u.empty then
            text = a .. L.QT_UP_EMPTY
        elseif u.pct then
            text = a .. (ns.Auction and ns.Auction.PercentText(u.pct) or ("+%d%%"):format(math.floor(u.pct * 100 + 0.5)))
        else
            text = plain and L.QT_UP_GQ or (L.QT_UP_GQ .. GQ_BADGE)
            if u.needsTrain then text = text .. " (" .. L.QT_UP_TRAIN .. ")" end
            return text
        end
        if u.needsTrain then text = text .. " (" .. L.QT_UP_TRAIN .. ")" end
        if u.gq and not plain then text = text .. GQ_BADGE end
        return text
    end

    -- Gear or level changed: every comparison is stale.
    function C.forgetUpgrades(newLevel)
        if type(newLevel) == "number" then levelHint = newLevel else levelHint = nil end
        skillCache = nil
        wipe(cache)
        if C.forgetChains then C.forgetChains() end
    end

    -- An item the client was asked for has arrived: true if it was one of ours.
    function C.itemArrived(itemID)
        if itemID and waiting[itemID] then
            waiting[itemID] = nil
            return true
        end
        return false
    end

    -- Reward items: { itemID, name, tex, count, quality, choice }. From the quest log when the quest is in it,
    -- else from QuestieDB (equipment that names the quest as its source).
    local dbRewards = {}
    function C.rewards(questID)
        local out = {}
        if onQuest(questID) and GetNumQuestLogRewards then
            local function read(n, info, choice)
                for i = 1, n or 0 do
                    local name, tex, count, quality, _, itemID = call(info, i, questID)
                    if itemID then
                        out[#out + 1] = { itemID = itemID, name = name, tex = tex, count = count, quality = quality,
                            choice = choice, index = i, questID = questID }
                    end
                end
            end
            read(call(GetNumQuestLogRewards, questID), GetQuestLogRewardInfo, false)
            read(call(GetNumQuestLogChoices, questID), GetQuestLogChoiceInfo, true)
            return out
        end
        local ids = zone.rewardsOf and zone.rewardsOf[questID]
        if not ids then return out end
        local list = dbRewards[questID]
        if not list then
            list = {}
            for _, id in ipairs(ids) do list[#list + 1] = { itemID = id } end
            dbRewards[questID] = list
        end
        for _, r in ipairs(list) do
            if not r.name then
                local n = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(r.itemID))
                    or (itemInfo and itemInfo(r.itemID)) or field(QDB.Item, r.itemID, "name")
                if n then r.name = n end
            end
            r.tex = r.tex or (getIcon and getIcon(r.itemID))
            r.quality = r.quality or (itemInfo and select(3, call(itemInfo, r.itemID)))
            out[#out + 1] = r
        end
        return out
    end

    -- The best upgrade among a quest's rewards: upgrade, reward.
    function C.bestUpgrade(questID)
        local best, bestR
        for _, r in ipairs(C.rewards(questID)) do
            local u = C.upgrade(r.itemID)
            if u then
                local s, bs = C.upgradeScore(u), C.upgradeScore(best)
                local take = s > bs
                -- of two about equal ones, the one that needs no training first (the gain only breaks what is left)
                if best and math.abs(s - bs) < 0.001 and (not best.needsTrain) ~= (not u.needsTrain) then
                    take = not u.needsTrain
                end
                if take then
                    best, bestR = u, r
                end
            end
        end
        return best, bestR
    end

    -- Chains, from QuestieDB: nextQuestInChain plus the quests that need this one done (built with the index).
    local chainCache = {}
    local fits = C.ownSide

    -- The step before one: the first prerequisite that is for this character (not the other faction's variant).
    local function prevOf(id)
        local pre = field(QDB.Quest, id, "preQuestSingle")
        local group = field(QDB.Quest, id, "preQuestGroup")
        for _, list in ipairs({ type(pre) == "table" and pre or {}, type(group) == "table" and group or {} }) do
            for _, p in ipairs(list) do
                if type(p) == "number" and fits(p) then return p end
            end
        end
    end

    local function nextOf(id)
        local out, seen = {}, {}
        local n = field(QDB.Quest, id, "nextQuestInChain")
        if type(n) == "number" and n > 0 and fits(n) then
            out[1] = n
            seen[n] = true
        end
        for _, q in ipairs(zone.unlocks and zone.unlocks[id] or {}) do
            if not seen[q] and fits(q) then
                seen[q] = true
                out[#out + 1] = q
            end
        end
        return out
    end
    C.nextOf = nextOf

    -- { before, after, next = quests it opens, last, best = best upgrade further on, bestQuest, breadcrumbTo }.
    function C.chain(id)
        if not zone.unlocks and C.indexState == nil then buildIndex() end
        local c = chainCache[id]
        if c then return c end
        c = { before = 0, after = 0, next = nextOf(id) }
        local seen = { [id] = true }
        local cur = id
        for _ = 1, 25 do
            local p = prevOf(cur)
            if not p or seen[p] then break end
            seen[p] = true
            c.before = c.before + 1
            cur = p
        end
        cur = id
        local following = c.next
        for _ = 1, 25 do
            local n = following[1]
            if not n or seen[n] then break end
            seen[n] = true
            c.after = c.after + 1
            cur = n
            local u = C.bestUpgrade(n)
            if u and C.upgradeScore(u) > C.upgradeScore(c.best) then c.best, c.bestQuest = u, n end
            following = nextOf(n)
        end
        if c.after > 0 then c.last = cur end
        local b = field(QDB.Quest, id, "breadcrumbForQuestId")
        if type(b) == "number" and b > 0 then c.breadcrumbTo = b end
        -- Kept only once the index (and its reverse links) is complete.
        if zone.unlocks then chainCache[id] = c end
        return c
    end

    -- How much more than its experience a quest is worth to this character (the route's "worth the walk", Route.lua):
    -- 1 for an ordinary quest; QUEST_REWARD_BOOST when its own reward is a big upgrade (or a GearQuest pick),
    -- QUEST_CHAIN_BOOST when a quest further on in its chain is one (this step is the way there). Important quests
    -- (attunements, key chains) are never left out by the route: they are asked about apart (C.isImportant).
    local QUEST_REWARD_BOOST, QUEST_CHAIN_BOOST = 4, 3
    function C.questValue(id)
        local best = C.bestUpgrade(id)
        if best and (C.upgradeBig(best) or best.gq) then return QUEST_REWARD_BOOST end
        local c = C.chain(id)
        if c.best and (C.upgradeBig(c.best) or c.best.gq) then return QUEST_CHAIN_BOOST end
        return 1
    end

    function C.forgetChains()
        wipe(chainCache)
        if C.forgetNewAtLevel then C.forgetNewAtLevel() end
    end

    -- The whole chain around a quest, for the details window: { { id, depth, current } } from its first step down,
    -- every branch of what follows (a quest opening several steps them in, one level each), or nil for a lone quest.
    function C.chainTree(id)
        local c = C.chain(id)
        if c.before == 0 and #c.next == 0 then return nil end
        local list, back, seen = {}, {}, { [id] = true }
        local cur = id
        for _ = 1, 25 do
            local p = prevOf(cur)
            if not p or seen[p] then break end
            seen[p] = true
            table.insert(back, 1, p)
            cur = p
        end
        for _, q in ipairs(back) do list[#list + 1] = { id = q, depth = 0 } end
        list[#list + 1] = { id = id, depth = 0, current = true }
        local function walk(q, depth)
            local following = nextOf(q)
            local step = #following > 1 and 1 or 0
            for _, n in ipairs(following) do
                if #list >= 60 then return end
                if not seen[n] then
                    seen[n] = true
                    list[#list + 1] = { id = n, depth = depth + step, group = step > 0 and q or nil,
                        alt = step > 0 and #following or nil }
                    walk(n, depth + step)
                end
            end
        end
        walk(id, 0)
        return list
    end

    -- The few chains worth setting apart (attunements, gear chains). The Dungeon Journal says which they are when it
    -- is installed (below); without it, by the English names of their first and last quests:
    -- { label, names = { [lowercased quest name] = true } }. Any other chain stays among the rest.
    C.ICON_ONYXIA = "Interface/Icons/INV_Misc_Head_Dragon_01"
    C.ICON_TIER05 = "Interface/Icons/INV_Chest_Plate03"
    C.ICON_SLEEPING_BAG = "Interface/Icons/INV_Misc_Bag_10"
    local function nameSet(...)
        local set = {}
        for _, n in ipairs({ ... }) do set[n:lower()] = true end
        return set
    end
    local FEATURED_CHAINS = {
        -- Onyxia's Lair attunement: Alliance (Dragonkin Menace ... Drakefire Amulet), Horde (Warlord's Command ... Blood of
        -- the Black Dragon Champion).
        { label = "Onyxia attunement", icon = C.ICON_ONYXIA, tip = L.QT_CHAIN_ONYXIA, names = nameSet("Dragonkin Menace", "Drakefire Amulet", "Warlord's Command",
            "Blood of the Black Dragon Champion") },
        -- Tier 0.5 (the dungeon set upgrade): one chain for every class, from An Earnest Proposition to its last quest.
        { label = "Tier 0.5 set", icon = C.ICON_TIER05, tip = L.QT_CHAIN_T05, names = nameSet("An Earnest Proposition", "Saving the Best for Last",
            "Back to the Beginning") },
        -- The Cozy Sleeping Bag (Forever): from the note found in the Barrens or Westfall to This Must Be The Place.
        { label = "Sleeping Bag", icon = C.ICON_SLEEPING_BAG, tip = L.QT_CHAIN_SLEEPING_BAG, names = nameSet("Stepping Stones",
            "This Must Be The Place") },
    }

    -- A featured chain: { key, label, icon } - the tracker marks the quest with the icon. nil for any other quest.
    local chainGroupCache = {}

    -- The Dungeon Journal knows both: its "Onyxia Attunement" and "Tier 0.5" pages list the last quests, and
    -- QUEST_PREREQ_CHAINS the steps leading to each. questID -> { key = page, label = the page's name }.
    local featuredIndex
    local function featuredOf(id)
        local fdj = journal()
        if not fdj then return nil end
        if not featuredIndex then
            local index = {}
            local chains = type(fdj.QUEST_PREREQ_CHAINS) == "table" and fdj.QUEST_PREREQ_CHAINS or {}
            for _, page in ipairs({ fdj.ONYXIA_PAGE or false, fdj.TIER05_PAGE or false, fdj.SLEEPING_BAG_PAGE or false }) do
                local d = page and fdj.DB and fdj.DB[page]
                if type(d) == "table" and type(d.quests) == "table" then
                    local label = fdj.LocalizeDungeonName and fdj.LocalizeDungeonName(page) or page
                    local icon, tip = C.ICON_TIER05, L.QT_CHAIN_T05
                    if page == fdj.ONYXIA_PAGE then
                        icon, tip = C.ICON_ONYXIA, L.QT_CHAIN_ONYXIA
                    elseif page == fdj.SLEEPING_BAG_PAGE then
                        icon, tip = C.ICON_SLEEPING_BAG, L.QT_CHAIN_SLEEPING_BAG
                    end
                    local function entryFor(step, total)
                        return { key = page, label = label, icon = icon, tip = tip, step = step, total = total }
                    end
                    for _, q in ipairs(d.quests) do
                        if type(q) == "table" and q.id then
                            -- Steps in order; the alternatives of one step (same name in a row) count once.
                            local steps = type(chains[q.id]) == "table" and chains[q.id] or {}
                            local number, lastName, ids = 0, nil, {}
                            for _, st in ipairs(steps) do
                                if type(st) == "table" and st.id then
                                    if st.name ~= lastName then number, lastName = number + 1, st.name end
                                    ids[#ids + 1] = { st.id, number }
                                end
                            end
                            local total = number
                            local endStep = total
                            local present = false
                            for _, pair in ipairs(ids) do
                                if pair[1] == q.id then present = true end
                            end
                            if not present then total = total + 1; endStep = total end
                            for _, pair in ipairs(ids) do
                                if not index[pair[1]] then index[pair[1]] = entryFor(pair[2], total) end
                            end
                            if not index[q.id] then index[q.id] = entryFor(endStep, total) end
                        end
                    end
                end
            end
            -- (kept only once the journal's data was there)
            if next(index) then featuredIndex = index else return nil end
        end
        return featuredIndex[id]
    end

    function C.chainGroup(id)
        local f = featuredOf(id)
        if f then return f end
        if not zone.unlocks and C.indexState == nil then buildIndex() end
        local cached = chainGroupCache[id]
        if cached ~= nil then return cached or nil end
        local seen, root, cur = { [id] = true }, id, id
        for _ = 1, 40 do
            local p = prevOf(cur)
            if not p or seen[p] then break end
            seen[p] = true
            root, cur = p, p
        end
        local total, last, walked = 1, root, { [root] = true }
        for _ = 1, 60 do
            local n = nextOf(last)[1]
            if not n or walked[n] then break end
            walked[n] = true
            total, last = total + 1, n
        end
        local result = false
        local first, finish = field(QDB.Quest, root, "name"), field(QDB.Quest, last, "name")
        for _, f in ipairs(FEATURED_CHAINS) do
            if (first and f.names[first:lower()]) or (finish and f.names[finish:lower()]) then
                result = { key = root, label = f.label, icon = f.icon, tip = f.tip, total = total }
                break
            end
        end
        -- Kept only once the index (and its reverse links) is complete.
        if zone.unlocks then chainGroupCache[id] = result end
        return result or nil
    end

    -- The upgrade that matters most for a quest - its own reward, or a bigger one later in its chain:
    -- upgrade, reward, quest it comes from.
    function C.bestFor(id)
        local own, r = C.bestUpgrade(id)
        local c = C.chain(id)
        if c.best and C.upgradeScore(c.best) > C.upgradeScore(own) and (C.upgradeBig(c.best) or not own) then
            local _, br = C.bestUpgrade(c.bestQuest)
            return c.best, br, c.bestQuest
        end
        if own then return own, r, id end
        return nil
    end

    -- The tag beside a quest's title, most important first: text, color.
    function C.tag(id, noChain)
        local own = C.bestUpgrade(id)
        local c = C.chain(id)
        -- Bright green when GearQuest agrees (or is not there to ask); paler when only Pawn calls it an upgrade;
        -- amber when the weapon skill still needs training.
        local function upColor(u)
            if u.needsTrain then return C.shop end
            if u.gq or not u.gqKnown then return C.done end
            return { 0.72, 0.84, 0.5 }
        end
        if C.upgradeBig(own) then return L.QT_TAG_UP:format(C.upgradeText(own)), upColor(own) end
        if C.upgradeBig(c.best) then
            return L.QT_TAG_CHAIN_UP:format(C.upgradeText(c.best)), c.best.needsTrain and C.shop or C.purple
        end
        if own then return C.upgradeText(own), own.needsTrain and C.shop or { 0.55, 0.75, 0.55 } end
        if not noChain and c.before + c.after > 0 then
            return L.QT_TAG_CHAIN:format(c.before + 1, c.before + c.after + 1), { 0.6, 0.55, 0.8 }
        end
        if c.breadcrumbTo then return L.QT_TAG_CRUMB, C.dim end
        return nil
    end

    -- The details window's "why do it" lines: { text, color }.
    function C.worth(id, noChain)
        local out = {}
        local own, r = C.bestUpgrade(id)
        if own then
            local src = (own.pct or own.empty) and (own.by or "Pawn") or (own.gq and "GearQuest" or "Pawn")
            out[#out + 1] = { L.QT_WORTH_REWARD:format(r.name or itemName(r.itemID), C.upgradeText(own), src),
                own.needsTrain and C.shop or (C.upgradeBig(own) and C.done or C.text) }
            if own.needsTrain then
                local where = C.trainInfo(own)
                if where then
                    out[#out + 1] = { L.QT_TRAIN_NEED:format(own.trainSkill or "?", where), C.warn }
                end
            end
            if own.gq then
                out[#out + 1] = { L.QT_GQ_YES, C.accent }
            elseif own.gqKnown then
                out[#out + 1] = { L.QT_GQ_NO, C.dim }
            end
        end
        local c = C.chain(id)
        if not noChain and c.before + c.after > 0 then
            local text = L.QT_WORTH_STEP:format(c.before + 1, c.before + c.after + 1)
            if c.last then text = text .. " " .. L.QT_WORTH_LEADS:format(field(QDB.Quest, c.last, "name") or ("#" .. c.last)) end
            out[#out + 1] = { text, C.purple }
        end
        if c.best and c.bestQuest then
            local _, br = C.bestUpgrade(c.bestQuest)
            out[#out + 1] = { L.QT_WORTH_LATER:format(br and (br.name or itemName(br.itemID)) or "?",
                C.upgradeText(c.best), field(QDB.Quest, c.bestQuest, "name") or ("#" .. c.bestQuest)),
                c.best.needsTrain and C.shop or (C.upgradeBig(c.best) and C.done or C.text) }
            if c.best.needsTrain then
                local where = C.trainInfo(c.best)
                if where then
                    out[#out + 1] = { L.QT_TRAIN_NEED:format(c.best.trainSkill or "?", where), C.warn }
                end
            end
        end
        if not noChain and #c.next > 1 then
            local n = {}
            for i = 1, math.min(4, #c.next) do n[i] = field(QDB.Quest, c.next[i], "name") or ("#" .. c.next[i]) end
            out[#out + 1] = { L.QT_WORTH_OPENS:format(table.concat(n, ", ")), C.info }
        end
        if c.breadcrumbTo then
            out[#out + 1] = { L.QT_WORTH_CRUMB:format(field(QDB.Quest, c.breadcrumbTo, "name") or ("#" .. c.breadcrumbTo)), C.dim }
        end
        return out
    end
    end)()
end

