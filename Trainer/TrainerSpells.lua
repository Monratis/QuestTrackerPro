-- Quest Tracker Pro, class trainer: every spell of the player's class with its level and price, what is learned
-- already and in which group each one falls now. Shown by the upgrade window's Trainer tab (TrainerPage.lua).
--
-- Two sources: Data/TrainerData.lua (levels, base prices, requirements) and what the class trainer lists when it is
-- opened (the real price with this character's reputation, its level, spells the data lacks). The trainer wins.
--
-- Cost: nothing is built until the tab, a trainer or a level up asks for it; spell events only set a flag.
local _, ns = ...
local L = ns.L

local T = {}
ns.Trainer = T

local MAX_SOON = 2 -- "next levels": this many above the player's
local QUESTION_MARK = 134400

-- In the order shown. color: a key of the tracker's look, or the colour itself.
T.GROUPS = {
    { key = "available", label = "TR_AVAILABLE", color = "done" },
    { key = "missing", label = "TR_MISSING", color = { 1, 0.55, 0.1 } },
    { key = "soon", label = "TR_SOON", color = "info" },
    { key = "later", label = "TR_LATER", color = "warn" },
    { key = "talent", label = "TR_TALENT", color = "purple" },
    { key = "other", label = "TR_OTHER", color = "shop" },
    { key = "ignored", label = "TR_IGNORED", color = "dim" },
    { key = "known", label = "TR_KNOWN", color = "dim" },
}
local BY_NAME = { talent = true, other = true, ignored = true, known = true }

local catalogue, byId, chains = nil, {}, {}
local knownStale, level, raisedTo = true, 1, 0
local waiting = {} -- spell ids whose name the client is still loading
local rematch = false

local function quests() return ns.InitDB().quests end

function T.Enabled()
    return quests().trainerList == true
end

local function ignoredList()
    local db = ns.InitDB()
    if type(db.trainerIgnored) ~= "table" then db.trainerIgnored = {} end
    return db.trainerIgnored
end

local function scanned()
    local db = ns.InitDB()
    if type(db.trainer) ~= "table" or type(db.trainer.services) ~= "table" then return nil end
    return db.trainer.services
end

-- A value of the client's that can be compared and added up (Forever may hand out secret ones).
local function plain(value, kind)
    if issecretvalue and issecretvalue(value) then return nil end
    if type(value) ~= kind then return nil end
    if kind == "string" and value == "" then return nil end
    return value
end

local function ask(fn, ...)
    if not fn then return nil end
    local ok, value = pcall(fn, ...)
    if ok then return value end
    return nil
end

local function key(name, rank)
    return name and (name:lower() .. "|" .. (rank or ""):lower()) or nil
end

local function rankNumber(rank)
    return tonumber((rank or ""):match("%d+"))
end

local function playerLevel()
    -- (at the level up's event UnitLevel may still say the old one)
    return math.max(plain(UnitLevel("player"), "number") or 1, raisedTo)
end

---------------------------------------------------------------------------
-- The catalogue
---------------------------------------------------------------------------
local function forPlayer(row, race, faction)
    if row.faction and faction and row.faction ~= faction then return false end
    if row.races and race then
        for _, r in ipairs(row.races) do
            if r == race then return true end
        end
        return false
    end
    return true
end

-- Name, rank and icon from the client; asked for again while it is still loading them.
local function nameEntry(entry)
    local id = entry.id
    -- (the data may hold a spell this client does not have)
    if id and C_Spell and C_Spell.DoesSpellExist and ask(C_Spell.DoesSpellExist, id) == false then entry.gone = true end
    if not id or entry.fromTrainer and entry.name then
        entry.icon = entry.icon or QUESTION_MARK
    else
        local name = plain(ask(C_Spell and C_Spell.GetSpellName, id), "string")
        if name then
            waiting[id] = nil
            entry.name = name
            entry.rank = plain(ask(C_Spell.GetSpellSubtext, id), "string") or ""
        elseif not entry.name and not waiting[id] and C_Spell and C_Spell.RequestLoadSpellData then
            waiting[id] = true
            pcall(C_Spell.RequestLoadSpellData, id)
        end
        entry.icon = entry.icon or plain(ask(C_Spell and C_Spell.GetSpellTexture, id), "number") or QUESTION_MARK
    end
    entry.rankNum = rankNumber(entry.rank)
end

local function settle(entry)
    entry.level = entry.trainerLevel or entry.dataLevel or 1
    if entry.trainerCost then
        entry.price, entry.source = entry.trainerCost, "trainer"
    elseif entry.quest then
        entry.price, entry.source = nil, "quest"
    elseif entry.notAtTrainer then
        entry.price, entry.source = nil, "elsewhere"
    elseif entry.dataCost then
        entry.price, entry.source = entry.dataCost, "data"
    else
        entry.price, entry.source = nil, "unknown"
    end
end

-- Folds what the trainer listed into the catalogue.
local function applyTrainer()
    local list = {}
    for _, entry in ipairs(catalogue) do
        if not entry.fromTrainer then
            entry.trainerCost, entry.trainerLevel, entry.trainerUsed = nil, nil, nil
            entry.seen, entry.notAtTrainer, entry.trainerId = nil, nil, nil
            list[#list + 1] = entry
        end
    end
    catalogue = list

    local services = scanned()
    if services then
        local ids, names = {}, {}
        for _, entry in ipairs(catalogue) do
            ids[entry.id] = entry
            local k = key(entry.name, entry.rank)
            if k then names[k] = names[k] or entry end
        end
        local matched, top = 0, 0
        for _, s in pairs(services) do
            local entry = (s.id and ids[s.id]) or names[key(s.name, s.rank)]
            local twice = entry and entry.seen
            if not entry then
                entry = { id = s.id, name = s.name, rank = s.rank or "", icon = s.icon, fromTrainer = true,
                    dataLevel = s.level }
                nameEntry(entry)
                catalogue[#catalogue + 1] = entry
            else
                matched = matched + 1
                if s.id and s.id ~= entry.id then entry.trainerId = s.id end
            end
            if not twice then
                entry.seen = true
                entry.trainerCost = s.cost
                entry.trainerLevel = s.level and s.level > 0 and s.level or nil
                -- (a talent's ranks go with a respec: only the spellbook says whether they are known)
                entry.trainerUsed = s.used and not entry.talent or nil
            end
            top = math.max(top, s.level or 0)
        end
        -- A class trainer lists the whole class up to its level: what it leaves out is learned elsewhere.
        if matched >= 5 then
            for _, entry in ipairs(catalogue) do
                if not entry.seen and not entry.quest and not entry.talent and (entry.dataLevel or 0) <= top then
                    entry.notAtTrainer = true
                end
            end
        end
    end

    byId = {}
    for _, entry in ipairs(catalogue) do
        settle(entry)
        if entry.id then byId[entry.id] = byId[entry.id] or entry end
        if entry.trainerId then byId[entry.trainerId] = byId[entry.trainerId] or entry end
    end
    knownStale = true
end

local function build()
    if catalogue then return end
    local _, class = UnitClass("player")
    local data = class and ns.TrainerData and ns.TrainerData[class]
    data = data and data() or { spells = {}, chains = {}, quests = {} }
    local race = UnitRace and plain(select(3, UnitRace("player")), "number")
    local faction = UnitFactionGroup and plain(UnitFactionGroup("player"), "string")
    if faction ~= "Alliance" and faction ~= "Horde" then faction = nil end

    catalogue = {}
    local seen = {}
    for _, row in ipairs(data.quests) do
        if not seen[row.id] and forPlayer(row, race, faction) then
            local entry = { id = row.id, dataLevel = row.level, quest = true }
            seen[row.id] = entry
            catalogue[#catalogue + 1] = entry
        end
    end
    for _, row in ipairs(data.spells) do
        if not seen[row.id] and forPlayer(row, race, faction) then
            local entry = { id = row.id, dataLevel = row.level, dataCost = row.cost, req = row.req,
                talent = row.talent }
            seen[row.id] = entry
            catalogue[#catalogue + 1] = entry
        end
    end
    chains = data.chains
    for _, entry in ipairs(catalogue) do nameEntry(entry) end
    applyTrainer()
end

---------------------------------------------------------------------------
-- What the character knows
---------------------------------------------------------------------------
local bookIds, bookNames = {}, {}

-- The spellbook, by id and by "name|rank". Its greyed out future spells do not count.
local function readBook()
    bookIds, bookNames = {}, {}
    local book = C_SpellBook
    if not (book and book.GetNumSpellBookSkillLines and book.GetSpellBookSkillLineInfo and book.GetSpellBookItemInfo) then
        return
    end
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player or 0
    local types = Enum and Enum.SpellBookItemType
    local SPELL, FUTURE = types and types.Spell or 1, types and types.FutureSpell or 2
    for line = 1, plain(ask(book.GetNumSpellBookSkillLines), "number") or 0 do
        local info = ask(book.GetSpellBookSkillLineInfo, line)
        local offset = info and plain(info.itemIndexOffset, "number")
        local count = info and plain(info.numSpellBookItems, "number")
        for slot = (offset or 0) + 1, (offset or 0) + (count or 0) do
            local item = ask(book.GetSpellBookItemInfo, slot, bank)
            if item then
                local kind = plain(item.itemType, "number")
                if kind ~= FUTURE and (kind == nil or kind == SPELL) then
                    local id = plain(item.spellID, "number") or plain(item.actionID, "number")
                    if id then bookIds[id] = true end
                    local k = key(plain(item.name, "string"), plain(item.subName, "string"))
                    if k then bookNames[k] = true end
                end
            end
        end
    end
end

local function knownId(id)
    if not id then return false end
    if bookIds[id] then return true end
    return plain(ask(IsPlayerSpell, id), "boolean") or plain(ask(IsSpellKnown, id), "boolean")
        or plain(ask(C_SpellBook and C_SpellBook.IsSpellKnown, id), "boolean") or false
end

-- A known rank covers the ranks below it (warriors and rogues lose the old one from the book).
local function refreshKnown()
    if not knownStale then return end
    knownStale = false
    readBook()
    local top = {}
    for _, entry in ipairs(catalogue) do
        local k = key(entry.name, entry.rank)
        entry.known = entry.trainerUsed or knownId(entry.id) or knownId(entry.trainerId) or (k and bookNames[k]) or false
        if entry.known and entry.name and entry.rankNum and entry.rankNum > (top[entry.name] or 0) then
            top[entry.name] = entry.rankNum
        end
    end
    for _, entry in ipairs(catalogue) do
        if entry.rankNum and entry.name and entry.rankNum <= (top[entry.name] or 0) then entry.known = true end
    end
    for _, chain in ipairs(chains) do
        local higher = false
        for i = #chain, 1, -1 do
            local entry = byId[chain[i]]
            if higher and entry then entry.known = true end
            higher = higher or (entry and entry.known) or knownId(chain[i])
        end
    end
end

---------------------------------------------------------------------------
-- Groups
---------------------------------------------------------------------------
-- The previous ranks and spells still to be learned first, as ids.
function T.Missing(entry)
    local out = {}
    for _, id in ipairs(entry.req or {}) do
        local need = byId[id]
        if not (need and need.known or knownId(id)) then out[#out + 1] = id end
    end
    return out
end

local function groupOf(entry, at)
    if entry.known then return "known" end
    if entry.id and ignoredList()[entry.id] then return "ignored" end
    if entry.talent and not knownId(entry.talent) then return "talent" end
    if entry.source == "quest" or entry.source == "elsewhere" then return "other" end
    if entry.level > at then return entry.level <= at + MAX_SOON and "soon" or "later" end
    if #T.Missing(entry) > 0 then return "missing" end
    return "available"
end

function T.Name(entry)
    return entry.name or "..."
end

local function byLevel(a, b)
    if a.level ~= b.level then return a.level < b.level end
    local x, y = T.Name(a), T.Name(b)
    if x ~= y then return x < y end
    return (a.rankNum or 0) < (b.rankNum or 0)
end

local function byName(a, b)
    local x, y = T.Name(a), T.Name(b)
    if x ~= y then return x < y end
    if a.level ~= b.level then return a.level < b.level end
    return (a.rankNum or 0) < (b.rankNum or 0)
end

-- The groups that have something, in the order shown: { key, label, color, entries, cost, unpriced }.
-- filter: lower case search text.
function T.Groups(filter)
    build()
    refreshKnown()
    level = playerLevel()
    local groups, byKey = {}, {}
    for _, g in ipairs(T.GROUPS) do
        local group = { key = g.key, label = g.label, color = g.color, entries = {}, cost = 0, unpriced = 0 }
        groups[#groups + 1], byKey[g.key] = group, group
    end
    if filter == "" then filter = nil end
    for _, entry in ipairs(catalogue) do
        if not entry.gone and (not filter
            or (T.Name(entry) .. " " .. (entry.rank or "")):lower():find(filter, 1, true)) then
            entry.group = groupOf(entry, level)
            local group = byKey[entry.group]
            group.entries[#group.entries + 1] = entry
            group.cost = group.cost + (entry.price or 0)
            if entry.source == "unknown" then group.unpriced = group.unpriced + 1 end
        end
    end
    local out = {}
    for _, group in ipairs(groups) do
        if #group.entries > 0 then
            table.sort(group.entries, BY_NAME[group.key] and byName or byLevel)
            out[#out + 1] = group
        end
    end
    return out
end

function T.Level() return playerLevel() end

-- Were prices read at a trainer?
function T.Scanned() return scanned() ~= nil end

---------------------------------------------------------------------------
-- Ignoring
---------------------------------------------------------------------------
-- One rank, or every rank of the spell.
function T.ToggleIgnore(entry, allRanks)
    if not entry.id then return end
    local list = ignoredList()
    local value = not list[entry.id] or nil
    for _, other in ipairs(catalogue or {}) do
        if other == entry or (allRanks and entry.name and other.name == entry.name) then
            if other.id then list[other.id] = value end
        end
    end
end

---------------------------------------------------------------------------
-- Reading the trainer
---------------------------------------------------------------------------
local FILTERS = { "available", "unavailable", "used" }
local KINDS = { available = true, unavailable = true, used = true, header = true }
local open, scanning, pending, read, attempts, told = false, false, false, false, 0, false

-- Name, rank and kind, whatever order the client returns them in.
local function service(index)
    local results = { pcall(GetTrainerServiceInfo, index) }
    if not results[1] then return nil end
    local out, kind = {}, nil
    for i = 2, #results do
        local value = plain(results[i], "string")
        if value and not value:find("[\\/]") then -- (a texture's path is no rank)
            if KINDS[value] then kind = kind or value
            elseif not out.name then out.name = value
            elseif not out.rank then out.rank = value end
        end
    end
    if not out.name or kind == "header" then return nil end
    out.used = kind == "used" or nil
    out.level = plain(ask(GetTrainerServiceLevelReq, index), "number")
    out.cost = plain(ask(GetTrainerServiceCost, index), "number")
    out.icon = plain(ask(GetTrainerServiceIcon, index), "number")
    local data = ask(C_TooltipInfo and C_TooltipInfo.GetTrainerService, index)
    if type(data) == "table" then
        local spell = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Spell
        if data.type == nil or spell == nil or data.type == spell then out.id = plain(data.id, "number") end
    end
    return out
end

-- Every service of the open trainer: the filters that are off are switched on for the read and off again.
local function readTrainer()
    local switched = {}
    scanning = true
    local ok, list = pcall(function()
        for _, filter in ipairs(FILTERS) do
            local value = ask(GetTrainerServiceTypeFilter, filter)
            if not (value == true or (plain(value, "number") or 0) ~= 0) and SetTrainerServiceTypeFilter then
                switched[#switched + 1] = filter
                pcall(SetTrainerServiceTypeFilter, filter, 1)
            end
        end
        local out = {}
        for i = 1, plain(ask(GetNumTrainerServices), "number") or 0 do
            out[#out + 1] = service(i)
        end
        return out
    end)
    for _, filter in ipairs(switched) do pcall(SetTrainerServiceTypeFilter, filter, 0) end
    scanning = false
    return ok and list or {}
end

local function changed()
    if ns.UpgradeWindow and ns.UpgradeWindow.TrainerChanged then ns.UpgradeWindow.TrainerChanged() end
end

local function scan()
    pending = false
    if not open or read or attempts >= 3 then return end
    attempts = attempts + 1
    if plain(ask(IsTradeskillTrainer), "boolean") then return end
    local list = readTrainer()
    build()
    -- A pet trainer, a weapon master or another class's trainer matches next to nothing: left alone.
    local names = {}
    for _, entry in ipairs(catalogue) do
        local k = not entry.fromTrainer and key(entry.name, entry.rank)
        if k then names[k] = true end
    end
    local matched = 0
    for _, s in ipairs(list) do
        local entry = s.id and byId[s.id]
        if (entry and not entry.fromTrainer) or names[key(s.name, s.rank)] then matched = matched + 1 end
    end
    if matched < 3 then return end
    read = true
    -- (added to what was read before: a starting zone's trainer lists only the first levels)
    local db = ns.InitDB()
    local services = scanned() or {}
    for _, s in ipairs(list) do
        local own = key(s.name, s.rank)
        for k, old in pairs(services) do
            if k ~= own and s.id and old.id == s.id then services[k] = nil end
        end
        services[own] = s
    end
    db.trainer = { services = services }
    applyTrainer()
    changed()
    if not told then
        told = true
        ns.say(L.TR_READ:format(#list))
    end
end

---------------------------------------------------------------------------
-- Level up
---------------------------------------------------------------------------
local function announce(at)
    if not T.Enabled() or not quests().trainerAnnounce or (ns.Conflicts and ns.Conflicts.Yields("trainerAnnounce")) then return end
    build()
    refreshKnown()
    local names, total = {}, 0
    for _, entry in ipairs(catalogue) do
        if not entry.gone and entry.level == at and groupOf(entry, at) == "available" then
            names[#names + 1] = T.Name(entry) .. (entry.rank and entry.rank ~= "" and (" (" .. entry.rank .. ")") or "")
            total = total + (entry.price or 0)
        end
    end
    if #names == 0 then return end
    table.sort(names)
    ns.say(L.TR_LEVEL_UP:format(at, #names, ns.FormatMoney(total)))
    ns.say("  " .. table.concat(names, ", "))
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local events = CreateFrame("Frame")
for _, event in ipairs({ "TRAINER_SHOW", "TRAINER_UPDATE", "TRAINER_CLOSED", "PLAYER_LEVEL_UP",
    "LEARNED_SPELL_IN_SKILL_LINE", "SPELLS_CHANGED", "SPELL_DATA_LOAD_RESULT" }) do
    pcall(events.RegisterEvent, events, event)
end

events:SetScript("OnEvent", function(_, event, arg1, arg2)
    if event == "TRAINER_SHOW" or event == "TRAINER_UPDATE" then
        if scanning or not T.Enabled() then return end
        if event == "TRAINER_SHOW" then
            open, read, attempts = true, false, 0
        elseif not open or read then
            return -- (also fired by our own filter changes)
        end
        if not pending then
            pending = true
            C_Timer.After(0.1, scan)
        end
    elseif event == "TRAINER_CLOSED" then
        open, pending, read = false, false, false
    elseif event == "PLAYER_LEVEL_UP" then
        local at = plain(arg1, "number")
        if not at then return end
        raisedTo = at
        knownStale = true
        -- (a moment later: the client has the new spells' names by then)
        if T.Enabled() and quests().trainerAnnounce then
            build()
            C_Timer.After(1, function() announce(at) end)
        end
        changed()
    elseif event == "SPELL_DATA_LOAD_RESULT" then
        local id = plain(arg1, "number")
        -- (a failed load stays marked, so it is not asked for again and again; such a spell is not listed)
        if id and waiting[id] and arg2 == false then
            if byId[id] then
                byId[id].gone = true
                changed()
            end
        elseif id and waiting[id] then
            waiting[id] = nil
            local entry = byId[id]
            if entry then
                nameEntry(entry)
                knownStale = true
                -- (the trainer's list is matched by name where it gave no spell id)
                if not rematch and scanned() then
                    rematch = true
                    C_Timer.After(0.5, function()
                        rematch = false
                        applyTrainer()
                        changed()
                    end)
                end
                changed()
            end
        end
    elseif catalogue then
        knownStale = true
        changed()
    end
end)
