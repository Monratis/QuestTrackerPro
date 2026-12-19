-- Quest Tracker Pro, tracker: the gear that quests within this character's reach reward (the upgrade window).
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local S = ns.TrackerShare
local C = S.C
local QDB, buildIndex, canTake, done, field = S.QDB, S.buildIndex, S.canTake, S.done, S.field
local onQuest, questieHidden, tooHard, zone = S.onQuest, S.questieHidden, S.tooHard, S.zone
local areaByName, areaName, canon, journal, journalQuest = S.areaByName, S.areaName, S.canon, S.journal, S.journalQuest

-- Raids (area IDs): their gear is not offered. Forever has not opened them (or not all), and a raid is no quest trip.
-- Onyxia's Lair, Zul'Gurub, Blackwing Lair, Molten Core, Ruins and Temple of Ahn'Qiraj, Naxxramas, and the later
-- raids, should the database list them.
local RAIDS = { [2159] = true, [1977] = true, [2677] = true, [2717] = true, [3429] = true, [3428] = true,
    [3456] = true, [3457] = true, [3836] = true, [3923] = true, [3607] = true, [3845] = true, [3606] = true,
    [3959] = true, [4075] = true, [3805] = true }

local MAX_STEPS = 8 -- a chain longer than this before the reward is not "within reach"

-- Adds to `need` the quests still to be done before `id`; false when `id` cannot be had at this level. Every quest on
-- the way has to be open to this character in all but the quests before it (canTake's anyPre). `path` guards against a
-- circle of prerequisites.
local function open(id, level, hidden, need, path, depth)
    if depth > MAX_STEPS or not canTake(id, level, hidden, false, nil, true) then return false end
    local function step(q, into)
        if into[q] or done(q) then return true end
        if path[q] then return false end
        path[q] = true
        local ok = onQuest(q) or open(q, level, hidden, into, path, depth + 1)
        path[q] = nil
        if ok then into[q] = true end
        return ok
    end
    -- all of a group
    local group = field(QDB.Quest, id, "preQuestGroup")
    if type(group) == "table" then
        for _, q in ipairs(group) do
            if not step(q, need) then return false end
        end
    end
    -- any one of the single ones: none when one is done, else the first that can be had
    local single = field(QDB.Quest, id, "preQuestSingle")
    if type(single) ~= "table" or #single == 0 then return true end
    for _, q in ipairs(single) do
        if done(q) then return true end
    end
    for _, q in ipairs(single) do
        local try = {}
        for known in pairs(need) do try[known] = true end
        if step(q, try) then
            for more in pairs(try) do need[more] = true end
            return true
        end
    end
    return false
end

-- How many quests have to be done before `id` can be picked up (0: now, or it is in the log), or nil when it cannot
-- be had at this level. `anyLevel`: a quest far above the player counts too (dungeons are done in a group).
local function stepsTo(id, level, hidden, anyLevel)
    if onQuest(id) then return 0 end
    if not anyLevel and tooHard(field(QDB.Quest, id, "questLevel"), level) then return nil end
    local need = {}
    if not open(id, level, hidden, need, { [id] = true }, 0) then return nil end
    local steps = 0
    for _ in pairs(need) do steps = steps + 1 end
    return steps <= MAX_STEPS and steps or nil
end

-- The Dungeon Journal's wings and names are not the database's: a journal dungeon is the area most of its quests are
-- filed under. key -> area ID, or false.
local journalAreas = {}

local function areaOfJournal(key)
    local area = journalAreas[key]
    if area ~= nil then return area end
    area = false
    local fdj = journal()
    local d = fdj and fdj.DB and fdj.DB[key]
    local votes, most = {}, 0
    for _, q in ipairs(type(d) == "table" and d.quests or {}) do
        local z = type(q) == "table" and q.id and field(QDB.Quest, q.id, "zoneOrSort")
        z = type(z) == "number" and z > 0 and canon(z)
        if z and zone.dungeons[z] then
            votes[z] = (votes[z] or 0) + 1
            if votes[z] > most then area, most = z, votes[z] end
        end
    end
    if not area then
        -- (by name: "Dire Maul: East" is Dire Maul)
        local named = areaByName((key:gsub("%s*:.*$", "")))
        named = named and canon(named)
        area = named and zone.dungeons[named] and named or false
    end
    journalAreas[key] = area
    return area
end

-- The dungeon (or raid) a quest is done in, or nil: by the area the database files it under, else by the Dungeon
-- Journal. Battlegrounds are in the database's dungeons too: not counted. false: a raid (not offered).
local function dungeonOf(questID)
    local dungeons = zone.dungeons
    if not dungeons then return nil end
    local area = field(QDB.Quest, questID, "zoneOrSort")
    area = type(area) == "number" and area > 0 and canon(area)
    local key
    if not (area and dungeons[area]) then
        local entry = journalQuest(questID)
        key = entry and entry.dungeon
        if not key then return nil end
        area = areaOfJournal(key)
    end
    if area then
        if C.BATTLEGROUNDS and C.BATTLEGROUNDS[area] then return nil end
        if RAIDS[area] then return false end
        return areaName(area)
    end
    local fdj = journal()
    return fdj and fdj.LocalizeDungeonName and fdj.LocalizeDungeonName(key) or key
end

local DUNGEON_AHEAD = 3 -- a dungeon whose lowest level is this far above the player is already listed

-- What the bosses of the dungeons within reach drop, by the Dungeon Journal's loot lists (none without the journal):
-- { itemID, boss, dungeon }, added to `out` for items not in `byItem`.
local function bossDrops(level, pause, byItem, out)
    local fdj = journal()
    if not fdj then return end
    local keys = {}
    for key, d in pairs(fdj.DB) do
        if type(d) == "table" and type(d.bosses) == "table" then keys[#keys + 1] = key end
    end
    table.sort(keys)
    for i, key in ipairs(keys) do
        local d = fdj.DB[key]
        local low = tonumber(tostring(d.level or ""):match("%d+"))
        local area = areaOfJournal(key)
        if low and low <= level + DUNGEON_AHEAD and not (area and (RAIDS[area]
            or (C.BATTLEGROUNDS and C.BATTLEGROUNDS[area]))) then
            -- (under the same name as the dungeon's quests)
            local name = area and areaName(area)
                or (fdj.LocalizeDungeonName and fdj.LocalizeDungeonName(key)) or key
            for _, boss in ipairs(d.bosses) do
                for _, drop in ipairs(type(boss.loot) == "table" and boss.loot or {}) do
                    local itemID = type(drop) == "table" and drop[1]
                    if itemID and not byItem[itemID] and byItem[itemID] ~= false then
                        local wear = field(QDB.Item, itemID, "requiredLevel")
                        if not (wear and wear > level) then
                            byItem[itemID] = true
                            out[#out + 1] = { itemID = itemID, boss = boss.name or "?", dungeon = name }
                        end
                    end
                end
            end
        end
        pause(i, #keys)
    end
end

-- Every piece of gear a quest within reach rewards: { itemID, questID, steps, inLog, dungeon }, one quest per item (one
-- in the log first, else the one with the fewest steps). Runs inside a search's coroutine: `pause` hands the frame
-- back.
function C.questGear(level, pause)
    if C.indexState == nil then buildIndex() end
    while C.indexState == "building" do pause(0, 0, true) end
    local rewardsOf = zone.rewardsOf
    if not rewardsOf then return {} end
    local quests = {}
    for questID in pairs(rewardsOf) do quests[#quests + 1] = questID end
    table.sort(quests)
    local hidden = questieHidden()
    local byItem, out = {}, {}
    for i, questID in ipairs(quests) do
        local dungeon = dungeonOf(questID)
        local steps = stepsTo(questID, level, hidden, dungeon)
        if steps then
            local inLog = onQuest(questID) and true or false
            for _, itemID in ipairs(dungeon == false and {} or rewardsOf[questID]) do
                local have = byItem[itemID]
                -- (a reward this level cannot wear is not worth asking the server about)
                local wear = not have and field(QDB.Item, itemID, "requiredLevel")
                if wear and wear > level then
                    byItem[itemID] = false
                elseif have == false then
                    -- (dropped before)
                elseif not have then
                    have = { itemID = itemID, questID = questID, steps = steps, inLog = inLog, dungeon = dungeon }
                    byItem[itemID] = have
                    out[#out + 1] = have
                elseif (inLog and not have.inLog) or (inLog == have.inLog and steps < have.steps) then
                    have.questID, have.steps, have.inLog, have.dungeon = questID, steps, inLog, dungeon
                end
            end
        end
        pause(i, #quests) -- (yields only once the slice is used up)
    end
    bossDrops(level, pause, byItem, out)
    return out
end
