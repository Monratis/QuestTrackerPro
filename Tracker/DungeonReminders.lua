-- Quest Tracker Pro, tracker: Dungeon reminders: quests picked up inside, boss drops that start quests, quests left half done.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, areaName, done, field, getIcon, here = S.QDB, S.areaName, S.done, S.field, S.getIcon, S.here
local journal, journalText, npcIdOf, onQuest, owned, questZone = S.journal, S.journalText, S.npcIdOf, S.onQuest, S.owned, S.questZone
local settings, showAlert, unitName = S.settings, S.showAlert, S.unitName

---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- Dungeon reminders: dungeon quests are easy to miss - one is picked up only inside, a boss drops the item that
-- starts another, a starter item sits unread in the bags, or the player walks out with a quest half done.
---------------------------------------------------------------------------

-- Which area each journal dungeon is: the area most of its quests belong to in QuestieDB. Works in every client
-- language (the journal's keys are English, "Scarlet Monastery: Library" and so on).
-- C.playerFaction, C.playerClass: set on login
-- C.lastChecklist
local dungeonChecklist, dungeonReminders, nearReminder
do
local journalArea

local function journalDungeonArea(dungeon)
    if not journalArea then
        journalArea = {}
        local fdj = journal()
        for name, d in pairs(fdj and fdj.DB or {}) do
            local votes, best, bestN = {}, nil, 0
            for _, q in ipairs(type(d) == "table" and d.quests or {}) do
                local a = q.id and questZone(q.id)
                if a then
                    votes[a] = (votes[a] or 0) + 1
                    if votes[a] > bestN then best, bestN = a, votes[a] end
                end
            end
            journalArea[name] = best or false
        end
    end
    return journalArea[dungeon] or nil
end

local function journalFits(q)
    if q.faction and q.faction ~= "Both" and q.faction ~= C.playerFaction then return false end
    if type(q.classOnly) == "string" and q.classOnly ~= C.playerClass then return false end
    if type(q.classOnly) == "table" then
        local fits = false
        for _, c in pairs(q.classOnly) do
            if c == C.playerClass then fits = true end
        end
        if not fits then return false end
    end
    return true
end

function C.currentJournalDungeon()
    local fdj = journal()
    if not (here.inInstance and fdj and type(fdj.CurrentDungeon) == "function") then return nil end
    local ok, d = pcall(fdj.CurrentDungeon)
    if ok and type(d) == "string" and type(fdj.DB[d]) == "table" then return d end
    return nil
end

-- What not to miss in the current dungeon: { have = {}, inside = {}, drops = {} }, each a list of
-- { id, entry, name, item = journal item ref }.
function dungeonChecklist()
    local list = { have = {}, inside = {}, drops = {} }
    local fdj = journal()
    if not fdj then return list end
    local cur = C.currentJournalDungeon()
    if not (cur or here.area) then return list end
    local level = UnitLevel("player")
    local seen = {}
    for dungeon, d in pairs(fdj.DB) do
        local match = cur and (dungeon == cur) or (not cur and here.area and journalDungeonArea(dungeon) == here.area)
        if type(d) == "table" and type(d.quests) == "table" and match then
            for _, q in ipairs(d.quests) do
                local id = q.id
                if id and not seen[id] and not q.hideFromMainList and journalFits(q)
                    and not done(id) and not onQuest(id) and (q.requires or 0) <= level then
                    seen[id] = true
                    local entry = { dungeon = dungeon, q = q }
                    local row = { id = id, entry = entry, name = journalText(id, entry, "name") or q.name or ("#" .. id),
                        item = q.startItem }
                    local starter = type(q.startItem) == "table" and q.startItem[1]
                    if starter and owned(starter) then
                        list.have[#list.have + 1] = row
                    elseif starter then
                        list.drops[#list.drops + 1] = row
                    elseif q.startsInDungeon then
                        list.inside[#list.inside + 1] = row
                    end
                end
            end
        end
    end
    return list
end

-- The dungeons the player is in the level range of (the journal's "13-20"), for the tracker's dungeon sections:
-- { owner = questID -> dungeon key (its quests and the steps of the chains leading to them), groups = key ->
-- { key, label, lo, hi, avail = rows }, order = keys by level }. A row is a quest still to be taken:
-- { id, name, level, inside (picked up in the dungeon: from a giver there or an item that drops there), leads
-- (the dungeon quest a chain step opens) }. nil without the journal.
local journalOwner, planCacheKey, planCache
-- The level range of a journal page. Only dungeons have one: raids say "60", quest list pages "58+" or "14+".
local function levelRange(d)
    local lo, hi
    if type(d) == "table" and type(d.level) == "string" then
        lo, hi = d.level:match("^(%d+)%s*%-%s*(%d+)")
    end
    return tonumber(lo), tonumber(hi)
end
function C.forgetPlan(keepRoute)
    planCacheKey, planCache = nil, nil
    -- (called on quest log and level changes: the route through the quests here is made again too; zone border
    -- crossings on the same continent pass keepRoute=true so the route stays stable)
    if not keepRoute and ns.Route then ns.Route.Forget() end
    if ns.Pace then ns.Pace.LogChanged() end
end
function C.dungeonPlan(level)
    local fdj = journal()
    if not fdj then return nil end
    local inside = C.currentJournalDungeon()
    local cacheKey = tostring(level) .. ":" .. tostring(inside)
    if planCacheKey == cacheKey and planCache then return planCache end
    local chains = type(fdj.QUEST_PREREQ_CHAINS) == "table" and fdj.QUEST_PREREQ_CHAINS or {}
    local details = type(fdj.QUEST_PREREQ_DETAILS) == "table" and fdj.QUEST_PREREQ_DETAILS or {}
    if not journalOwner then
        journalOwner = {}
        -- (dungeons first: the journal's quest list pages repeat their quests and get no section of their own)
        for _, dungeons in ipairs({ true, false }) do
            for key, d in pairs(fdj.DB) do
                if (levelRange(d) ~= nil) == dungeons then
                    for _, q in ipairs(type(d) == "table" and type(d.quests) == "table" and d.quests or {}) do
                        if q.id then
                            journalOwner[q.id] = journalOwner[q.id] or key
                            for _, p in ipairs(type(chains[q.id]) == "table" and chains[q.id] or {}) do
                                if type(p) == "table" and p.id then journalOwner[p.id] = journalOwner[p.id] or key end
                            end
                        end
                    end
                end
            end
        end
    end
    local plan = { owner = journalOwner, groups = {}, order = {} }
    for key, d in pairs(fdj.DB) do
        local lo, hi = levelRange(d)
        if lo and hi and level >= lo and level <= hi and key ~= inside and type(d.quests) == "table" then
            local label = fdj.LocalizeDungeonName and fdj.LocalizeDungeonName(key) or key
            local g = { key = key, label = label, lo = lo, hi = hi, avail = {} }
            local seen = {}
            for _, q in ipairs(d.quests) do
                local id = q.id
                -- (a quest of it handed in: the player has been there; one for their side: it is theirs to visit)
                if id and done(id) then g.been = true end
                if id and journalFits(q) then g.fits = true end
                if id and not q.hideFromMainList and journalFits(q) and not done(id) and not onQuest(id)
                    and (q.requires or 0) <= level then
                    local entry = { dungeon = key, q = q }
                    local name = journalText(id, entry, "name") or q.name or ("#" .. id)
                    -- A chain before it: the first step not done yet is the one to take (in the log: shown there).
                    local step
                    for _, p in ipairs(type(chains[id]) == "table" and chains[id] or {}) do
                        if type(p) == "table" and p.id and not done(p.id) then
                            step = p
                            break
                        end
                    end
                    if step then
                        local det = details[step.id]
                        local req = type(det) == "table" and det.requires or 0
                        if not onQuest(step.id) and not seen[step.id] and req <= level then
                            seen[step.id] = true
                            g.avail[#g.avail + 1] = { id = step.id, name = step.name or ("#" .. step.id),
                                level = type(det) == "table" and det.level or nil, leads = name, dungeon = key }
                        end
                    elseif not seen[id] then
                        seen[id] = true
                        g.avail[#g.avail + 1] = { id = id, name = name, level = q.level, dungeon = key,
                            inside = (q.startsInDungeon or q.startItem) and true or false }
                    end
                end
            end
            plan.groups[key] = g
            plan.order[#plan.order + 1] = key
        end
    end
    table.sort(plan.order, function(a, b)
        local ga, gb = plan.groups[a], plan.groups[b]
        if ga.lo ~= gb.lo then return ga.lo < gb.lo end
        return a < b
    end)
    planCacheKey, planCache = cacheKey, plan
    return plan
end

-- Pop-ups only where the thing is to be done: a starter item just looted (the player stands where it dropped),
-- the mob that drops one, the quest giver inside the dungeon. Everything else stays in the tracker.
local reminded = {}         -- "kind:id" -> true, once per session
local enteredArea           -- the dungeon the player is in (nil outside)
local lastDungeon           -- { name, open = quest names still to do } while inside one
local haveSeen = {}         -- starter items already in the bags at the last look

local function remindOnce(key, msg, icon)
    if reminded[key] then return end
    reminded[key] = true
    showAlert(msg, icon)
end

function dungeonReminders(checklist, mine)
    local on = settings().reminders
    if here.inInstance and here.dungeon then
        if here.area then
            local fresh = enteredArea ~= here.area
            enteredArea = here.area
            for _, r in ipairs(checklist.have) do
                -- Just looted - not already there on arrival or after a reload.
                if on and not fresh and not haveSeen[r.id] then
                    remindOnce("have:" .. r.id, L.QT_HAVE_ITEM:format(r.item[2] or "?", r.name), getIcon and getIcon(r.item[1]))
                end
                haveSeen[r.id] = true
            end
        end
        local name = (here.area and areaName(here.area)) or here.instanceName
        if name and name ~= "" then
            local open = {}
            for _, e in ipairs(mine) do
                if not e.complete then
                    local title = e.info.title or ("#" .. e.id)
                    -- (a quest link: a click opens the quest window)
                    open[#open + 1] = ns.QL_ChatLink and ns.QL_ChatLink(e.id, e.info.level, title) or title
                end
            end
            lastDungeon = { name = name, open = open }
        end
    else
        enteredArea = nil
        wipe(haveSeen)
        local left = lastDungeon
        lastDungeon = nil
        -- One chat line, no pop-up. Released spirit or died: the player is coming back, no warning.
        if on and left and #left.open > 0 and not UnitIsDeadOrGhost("player") then
            ns.say(L.QT_LEFT:format(left.name, #left.open) .. " " .. table.concat(left.open, ", "))
        end
    end
end

local giverCache = {}
local function giversOf(questID)
    local set = giverCache[questID]
    if not set then
        set = {}
        local by = field(QDB.Quest, questID, "startedBy")
        for _, npc in ipairs(type(by) == "table" and by[1] or {}) do set[npc] = true end
        giverCache[questID] = set
    end
    return set
end

-- A unit came close (target, mouseover, a nameplate): the boss that drops a quest starter the player does not
-- have yet, or a quest giver inside the dungeon.
function nearReminder(unit)
    if not (settings().reminders and C.lastChecklist and here.dungeon and unit) then return end
    if not UnitExists(unit) or UnitIsPlayer(unit) then return end
    local name, npc = unitName(unit), npcIdOf(unit)
    for _, r in ipairs(C.lastChecklist.drops) do
        local how = type(r.item) == "table" and r.item[4]
        if name and type(how) == "string" and how:find(name, 1, true) then
            remindOnce("loot:" .. r.id, L.QT_LOOT:format(r.item[2] or "?", r.name), getIcon and getIcon(r.item[1]))
        end
    end
    for _, r in ipairs(C.lastChecklist.inside) do
        if npc and giversOf(r.id)[npc] then
            remindOnce("take:" .. r.id, L.QT_TAKE_HERE:format(r.name, name or "?"))
        end
    end
    if npc and settings().wwtIntegration ~= false and C.wwtWishlistByNpc then
        local wished = C.wwtWishlistByNpc[npc]
        if wished then
            for _, w in ipairs(wished) do
                remindOnce("wwt_wish:" .. npc .. ":" .. w.itemID,
                    L.QT_WWT_WISH_ALERT:format(w.bossName or name or "?", w.name),
                    getIcon and getIcon(w.itemID))
            end
        end
    end
end
end -- dungeon reminders

-- For the Tracker/ files after this one.
S.dungeonChecklist, S.dungeonReminders, S.nearReminder = dungeonChecklist, dungeonReminders, nearReminder
