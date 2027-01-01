-- Quest Tracker Pro, tracker: Section order, quest dungeons, attunements, weeklies and buff items (sleeping bag, consumables).
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, areaByName, areaName, canon, done, field = S.QDB, S.areaByName, S.areaName, S.canon, S.done, S.field
local getCooldown, getCount, here, journal, loadZones, names = S.getCooldown, S.getCount, S.here, S.journal, S.loadZones, S.names
local pointTo, settings, toast, zone = S.pointTo, S.settings, S.toast, S.zone

-- The dungeon (its area ID) a quest is done in, or the one its chain leads to (a pre-quest of a dungeon quest);
-- nil for none. Battlegrounds are in the database's dungeons too: not counted.
do
local BATTLEGROUNDS = { [2597] = true, [3277] = true, [3358] = true, [3820] = true, [4384] = true, [4710] = true }
C.BATTLEGROUNDS = BATTLEGROUNDS -- (QuestGear.lua)
local CHAIN_DEPTH = 15
local questDungeonCache = {}
function C.questDungeon(id)
    local cached = questDungeonCache[id]
    if cached ~= nil then return cached or nil end
    if not zone.ready then return nil end
    local found, cur, seen = false, id, {}
    for _ = 1, CHAIN_DEPTH do
        if not cur or cur <= 0 or seen[cur] then break end
        seen[cur] = true
        local z = field(QDB.Quest, cur, "zoneOrSort")
        local area = type(z) == "number" and z > 0 and canon(z) or nil
        if area and zone.dungeons[area] and not BATTLEGROUNDS[area] then
            found = area
            break
        end
        cur = field(QDB.Quest, cur, "nextQuestInChain")
        if type(cur) ~= "number" then break end
    end
    questDungeonCache[id] = found
    return found or nil
end
end

-- The tracker's sections, in their default order. The player may reorder and hide them (sectionOrder,
-- sectionHidden); an order saved before a section existed gets it at its default place. "important" is the
-- exception: it is always first, whatever order was saved.
C.SECTIONS = { "important", "tracked", "weekly", "turnin", "missable", "log", "pickup", "next", "dungeons", "shop" }

-- Attunements and keys pinned among the important quests (the Onyxia chain is found by C.chainGroup): Attunement to
-- the Core, Blackhand's Command, Seal of Ascension, The Dread Citadel - Naxxramas.
-- A quest of elsewhere this close (yards) is listed with the quests here.
C.NEAR_TOP = 200
C.ATTUNEMENTS = { [7848] = true, [7761] = true, [4743] = true, [9121] = true, [9122] = true, [9123] = true }
function C.isImportant(id)
    if C.ATTUNEMENTS[id] then return true end
    return C.chainGroup ~= nil and C.chainGroup(id) ~= nil
end

-- Weekly quests at max level: "In Demand - ..." from Pix Xizzix in Booty Bay (neutral: the same for both factions).
-- There are several variants, each sending the player to other dungeons. In the log one is pinned at the top (the
-- "weekly" section) with, under each item still to get, the boss and dungeon it drops in (read from the quest's
-- text; a click points to the dungeon's entrance). Not taken, a reminder to go to Pix; done, the time to the
-- weekly reset, and a notification when it can be taken again.
C.WEEKLY = { [96075] = true, [96076] = true, [96087] = true, [96088] = true }
C.WEEKLY_GIVER_QUEST = 96088 -- any variant: the giver is the same
C.WEEKLY_LEVEL = 60
function C.isWeekly(id, title)
    return C.WEEKLY[id] or (type(title) == "string" and title:find("^In Demand %-") ~= nil) or false
end
function C.weeklyResetSeconds()
    local D = C_DateAndTime
    if D and D.GetSecondsUntilWeeklyReset then
        local ok, sec = pcall(D.GetSecondsUntilWeeklyReset)
        if ok and type(sec) == "number" and sec > 0 then return sec end
    end
    local now = (GetServerTime and GetServerTime()) or (time and time())
    if type(now) ~= "number" or now <= 0 then return nil end
    local region = GetCurrentRegion and GetCurrentRegion() or 1
    -- Epoch 1970-01-01 00:00 UTC was Thursday: Tue 15:00 = +5d 15h, Wed 04:00 = +6d 4h, Wed 23:00 = +6d 23h.
    local anchor = (region == 3 and (6 * 86400 + 4 * 3600))
        or ((region == 2 or region == 4) and (6 * 86400 + 23 * 3600))
        or (5 * 86400 + 15 * 3600)
    local rem = (anchor - now) % 604800
    return rem == 0 and 604800 or rem
end
function C.weeklyTimeText(sec)
    local d, h, m = math.floor(sec / 86400), math.floor(sec % 86400 / 3600), math.floor(sec % 3600 / 60)
    if d > 0 then return ("%dd %dh"):format(d, h) end
    if h > 0 then return ("%dh %dm"):format(h, m) end
    return ("%dm"):format(math.max(m, 1))
end
function C.weeklyResetLabel(sec)
    if type(sec) ~= "number" or sec <= 0 then return nil end
    local text = C.weeklyTimeText(sec)
    local now = (GetServerTime and GetServerTime()) or (time and time())
    if now and date then
        local ok, stamp = pcall(date, "%a %H:%M", now + sec)
        if ok and type(stamp) == "string" and stamp ~= "" then
            text = text .. "  (" .. stamp .. ")"
        end
    end
    return text
end
function C.weeklyShortTime(sec)
    if type(sec) ~= "number" or sec <= 0 then return nil end
    if sec >= 86400 then return ("%dd"):format(math.floor(sec / 86400)) end
    if sec >= 3600 then return ("%dh"):format(math.floor(sec / 3600)) end
    return ("%dm"):format(math.max(math.floor(sec / 60), 1))
end
function C.weeklyTimerColor(sec, isDone)
    if isDone or type(sec) ~= "number" or sec >= 86400 then return C.dim end
    if sec < 3600 then return { 1, 0.3, 0.3 } end
    return C.warn
end
function C.armWeeklyTick(sec)
    if not (C_Timer and C_Timer.After and GetTime) or type(sec) ~= "number" or sec <= 0 then
        C.weeklyTickAt = nil
        return
    end
    local step = sec >= 86400 and 86400 or (sec >= 3600 and 3600 or 60)
    local rem = sec % step
    local wait = math.min((rem > 0 and rem or step) + 1, 3600)
    local now = GetTime()
    local at = now + wait
    if C.weeklyTickAt and C.weeklyTickAt > now and C.weeklyTickAt <= at + 1 then return end
    C.weeklyTickAt = at
    C_Timer.After(wait, function()
        if C.weeklyTickAt ~= at then return end
        C.weeklyTickAt = nil
        if C.frame and C.frame:IsShown() and C.queueRender then C.queueRender() end
    end)
end

-- "Acquire A from Boss in Dungeon, B from Boss2 in Dungeon2, and C from ..., and bring them to ..." (or "Travel
-- to Dungeon to acquire a A from Boss, ...") as { { item, boss, dungeon } }.
function C.parseWeeklyRoutes(text)
    local out = {}
    if type(text) ~= "string" then return out end
    text = text:gsub("%s+", " ")
    local default = text:match("[Tt]ravel to (.-) to ")
    local body = text:match("^(.-),? and bring ") or text:match("^(.-),? [Bb]ring them") or text
    body = body:gsub("^.-[Aa]cquire ", "")
    local function trim(s)
        s = s and s:gsub("^%s+", ""):gsub("%s+$", "")
        s = s and s:gsub("^[Tt]he ", "")
        return s ~= "" and s or nil
    end
    for part in (body .. ","):gmatch("(.-),") do
        part = part:gsub("^%s*and ", ""):gsub("^%s+", "")
        local item, rest = part:match("^(.-) from (.+)$")
        if item and rest then
            local boss, dungeon = rest:match("^(.-) in (.+)$")
            item = item:gsub("^an? ", "")
            out[#out + 1] = { item = trim(item), boss = trim(boss or rest), dungeon = trim(dungeon) or trim(default) }
        end
    end
    return out
end
-- The routes of a weekly in the log (its text read once while it stays in the log).
function C.weeklyRoutes(e)
    C.weeklyRouteCache = C.weeklyRouteCache or {}
    local cached = C.weeklyRouteCache[e.id]
    if cached then return cached end
    local text
    local idx = e.index or (C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(e.id))
    if idx and GetQuestLogQuestText then
        local ok, _, o = pcall(GetQuestLogQuestText, idx)
        if ok and type(o) == "string" and o ~= "" then text = o end
    end
    if not text then
        local t = field(QDB.Quest, e.id, "objectivesText")
        if type(t) == "table" then text = table.concat(t, " ") elseif type(t) == "string" then text = t end
    end
    local routes = C.parseWeeklyRoutes(text)
    if #routes > 0 then C.weeklyRouteCache[e.id] = routes end
    return routes
end
-- The route for one objective line ("Ysera's Tear: 0/1"), by its item's name.
-- Which route belongs to which objective. The quest text and the objectives do not always spell an item the same
-- way ("Nefarian's Remit" vs "Nefarion's Remit"), so, in order: the exact name, the name without punctuation and
-- case, a near spelling (edit distance), and last the routes and objectives left over, paired in list order.
function C.flatName(s) return (s:lower():gsub("[^%a%d]", "")) end
function C.editDistance(a, b)
    local la, lb = #a, #b
    if math.abs(la - lb) > 3 then return 99 end
    local prev, cur = {}, {}
    for j = 0, lb do prev[j] = j end
    for i = 1, la do
        cur[0] = i
        for j = 1, lb do
            local cost = a:byte(i) == b:byte(j) and 0 or 1
            cur[j] = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
        end
        prev, cur = cur, prev
    end
    return prev[lb]
end
-- objs: the objective texts that have text, in order. Returns { [objective index] = route }.
function C.weeklyAssign(questID, objs, given)
    local routes = given or (C.weeklyRouteCache and C.weeklyRouteCache[questID])
    if not (routes and #routes > 0) then return C.none end
    local key = questID .. "|" .. table.concat(objs, "|")
    C.weeklyAssignCache = C.weeklyAssignCache or {}
    local cached = C.weeklyAssignCache[key]
    if cached then return cached end
    local out, usedRoute = {}, {}
    local names = {}
    for i, text in ipairs(objs) do names[i] = C.flatName((text:gsub(":%s*%d+%s*/%s*%d+%s*$", ""))) end
    local function pass(match)
        for i = 1, #objs do
            if not out[i] then
                for k, r in ipairs(routes) do
                    if not usedRoute[k] and r.item and match(names[i], C.flatName(r.item), objs[i], r.item) then
                        out[i], usedRoute[k] = r, true
                        break
                    end
                end
            end
        end
    end
    pass(function(_, _, text, item) return text:lower():find(item:lower(), 1, true) ~= nil end)
    pass(function(n, it) return n == it or (#it > 3 and n:find(it, 1, true) ~= nil) end)
    pass(function(n, it) return C.editDistance(n, it) <= math.max(2, math.floor(#it / 6)) end)
    local freeObj, freeRoute = {}, {}
    for i = 1, #objs do if not out[i] then freeObj[#freeObj + 1] = i end end
    for k = 1, #routes do if not usedRoute[k] then freeRoute[#freeRoute + 1] = k end end
    if #freeObj == #freeRoute then
        for n, i in ipairs(freeObj) do out[i] = routes[freeRoute[n]] end
    end
    -- A dungeon with wings (Blackrock Spire: Lower / Upper): name the wing the boss is in, not the whole dungeon.
    for i, r in pairs(out) do
        local wing = r.boss and C.bossDungeon(nil, r.boss)
        if wing and wing ~= r.dungeon then
            out[i] = { item = r.item, boss = r.boss, dungeon = wing }
        end
    end
    C.weeklyAssignCache[key] = out
    return out
end

-- A waypoint to a dungeon's entrance: the Dungeon Journal's (the wing whose boss it is), else the database's.
-- The dungeon a boss is in, by its name as the Dungeon Journal (its wing) or the database knows it; nil for none.
-- A boss as the Dungeon Journal names him: the same name, a known alias (Dathrohan turns into Balnazzar), or the
-- one boss whose last word matches ("Emperor Thaurissan" is "Emperor Dagran Thaurissan" there).
C.BOSS_ALIAS = { ["Grand Crusader Saidan Dathrohan"] = "Balnazzar", ["Saidan Dathrohan"] = "Balnazzar" }
function C.journalBoss(name)
    local fdj = journal()
    if not (fdj and name and type(fdj.BOSS_LEVELS) == "table") then return name end
    local levels = fdj.BOSS_LEVELS
    local function has(n)
        for _, t in pairs(levels) do
            if type(t) == "table" and t[n] then return true end
        end
    end
    if has(name) then return name end
    local alias = C.BOSS_ALIAS[name]
    if alias and has(alias) then return alias end
    local last = name:match("(%S+)$")
    local found
    for _, t in pairs(levels) do
        if type(t) == "table" then
            for n in pairs(t) do
                if type(n) == "string" and n:match("(%S+)$") == last then
                    if found and found ~= n then return name end
                    found = n
                end
            end
        end
    end
    return found or name
end
function C.bossDungeon(npc, bossName)
    local fdj = journal()
    bossName = C.journalBoss(bossName)
    if fdj and bossName then
        for k, levels in pairs(type(fdj.BOSS_LEVELS) == "table" and fdj.BOSS_LEVELS or C.none) do
            if type(levels) == "table" and levels[bossName] then return k end
        end
    end
    local area = npc and C.npcDungeon(npc)
    return area and areaName(area) or nil
end
function C.goDungeon(name, boss)
    if not name then return false end
    boss = C.journalBoss(boss)
    local fdj = journal()
    if fdj then
        local want = name:lower():gsub("^the ", "")
        local key
        for k, levels in pairs(type(fdj.BOSS_LEVELS) == "table" and fdj.BOSS_LEVELS or C.none) do
            if boss and type(levels) == "table" and levels[boss] and type(fdj.DB[k]) == "table" and fdj.DB[k].entrance then
                key = k
                break
            end
        end
        if not key then
            for k, d in pairs(fdj.DB) do
                local kl = type(k) == "string" and k:lower():gsub("^the ", "")
                if kl and type(d) == "table" and d.entrance and (kl == want or kl:sub(1, #want + 1) == want .. ":") then
                    key = k
                    if kl == want then break end
                end
            end
        end
        local point = key and fdj.DB[key].entrance
        if point and point.mapID and point.x and point.y then
            C.waypoint(point.mapID, point.x * 100, point.y * 100, point.label or key)
            ns.say(L.QT_GO_POINT:format(point.label or key))
            return true
        end
    end
    loadZones()
    local area = areaByName(name) or areaByName("The " .. name)
    area = area and canon(area)
    local d = area and zone.dungeons[area]
    local en = d and type(d[4]) == "table" and d[4][1]
    if en and en[1] and en[2] then
        pointTo(en[1], en[2], en[3], name)
        ns.say(L.QT_GO_POINT:format(name))
        return true
    end
    ns.say(L.QT_GO_NONE)
    return false
end

-- The Forever Dungeon Journal on a dungeon's page (its map), when it has that dungeon.
function C.canOpenDungeonJournal(name)
    local fdj = journal()
    return name and fdj and type(fdj.OpenDungeonMap) == "function" and fdj.DB[name] ~= nil or false
end
function C.openDungeonJournal(name)
    if not C.canOpenDungeonJournal(name) then return false end
    return (pcall(journal().OpenDungeonMap, name))
end

-- The weekly's state, from the quest log (all: readLog's entries). Remembers the weeklies in the log, so the
-- turn-in of one (complete, or flagged done, when it leaves the log) marks the week done until the reset.
-- A completion only counts in the week it was seen: a completed weekly that vanishes at the reset was not
-- turned in. Returns nil when one is in the log, else { name, giver, done, resetIn }.
function C.weeklyCheck(all)
    if (UnitLevel("player") or 0) < C.WEEKLY_LEVEL then return nil end
    local s = settings()
    if type(s.weeklyLog) ~= "table" then s.weeklyLog = {} end
    local now = (GetServerTime and GetServerTime()) or (time and time()) or 0
    local resetAt = now + (C.weeklyResetSeconds() or 7 * 86400)
    local inLog = {}
    for _, e in ipairs(all) do
        if C.isWeekly(e.id, e.info.title) then
            inLog[e.id] = true
            s.weeklyLog[e.id] = { title = e.info.title, complete = e.complete or nil, resetAt = resetAt }
        end
    end
    for id, was in pairs(s.weeklyLog) do
        if not inLog[id] then
            local complete = type(was) == "table" and was.complete and type(was.resetAt) == "number"
                and now < was.resetAt
            if complete or done(id) then
                s.weeklyDoneUntil = resetAt
                s.weeklyDoneName = type(was) == "table" and was.title or nil
                s.weeklyDoneId = id
            end
            s.weeklyLog[id] = nil
            if C.weeklyRouteCache then C.weeklyRouteCache[id] = nil end
        end
    end
    if next(inLog) then return nil end
    local again = false
    if s.weeklyDoneUntil and now >= s.weeklyDoneUntil then
        s.weeklyDoneUntil, s.weeklyDoneName, s.weeklyDoneId, again = nil, nil, nil, true
    end
    local isDone = s.weeklyDoneUntil ~= nil
    local by = field(QDB.Quest, C.WEEKLY_GIVER_QUEST, "startedBy")
    local giver = type(by) == "table" and names(QDB.Npc, by[1]) or ""
    giver = giver ~= "" and giver or "Pix Xizzix"
    local w = { id = isDone and (s.weeklyDoneId or C.WEEKLY_GIVER_QUEST) or C.WEEKLY_GIVER_QUEST,
        giver = giver, done = isDone,
        name = isDone and (s.weeklyDoneName or L.QT_WEEKLY_NAME) or L.QT_WEEKLY_NAME,
        resetIn = isDone and C.weeklyTimeText(math.max(s.weeklyDoneUntil - now, 60)) or nil }
    -- Once per session (and right after the reset), while it can be taken.
    C.weeklyTold = C.weeklyTold or false
    if not isDone and s.reminders and C.hasToast() and (again or not C.weeklyTold) then
        C.weeklyTold = true
        toast("weekly", { title = again and L.QT_TOAST_WEEKLY_AGAIN or L.QT_TOAST_WEEKLY,
            sub = L.QT_WEEKLY_FROM:format(giver), color = C.accent, hold = 10 })
    end
    return w
end
-- Unstable Magic: "Unstable Magic" (98477) gives the Elemental Attractor (Horde; the Alliance's Arcane Censer gives
-- the same buff), not used up: Magical Awareness for 2 hours, while which skilled casters and powerful enemies
-- (dungeons mostly) drop Motes of Unstable Magic. Ten of them are the repeatable "More Unstable Magic" (98476) at
-- Nuara Tremorhoof in Mulgore: 500 Earthen Ring reputation. In a dungeon with the buff off a tab slides out of the
-- tracker's side with the attractor to use (and a notification tells it once); ten motes gathered, a notification
-- names where to turn them in.
C.KEEP_USED = {
    { item = 281371, buff = 1297774 }, -- Elemental Attractor
    { item = 275730, buff = 1297774 }, -- Arcane Censer
}
C.MOTES = { item = 274964, need = 10, npc = 272633, quest = 98476, map = 1412, x = 33.5, y = 22.7 }
-- Cozy Sleeping Bag: sleeping in it gives Well Rested (429959; 1331671 is up while asleep in it): each minute asleep
-- a stack more (up to three), the buff back to its full 2 hours each time, so at three stacks a minute asleep only
-- refreshes it. Below max level with the bag carried, not asleep, the bag off cooldown: under three stacks, or three
-- with less than an hour left, the same tab slides out with the bag to use (and a notification tells it once, again
-- once it was full). Asleep and not full yet, the tab counts down to three stacks with the full 2 hours. Read from
-- the aura only: where auras cannot be read (dungeons) it is not offered.
C.SLEEP_BAG = { item = 211527, buff = 429959, sleeping = 1331671, stacks = 3, stackTime = 60, buffTime = 7200,
    refresh = 3600 }
C.SLEEP_MAX_LEVEL = 60
function C.atMaxLevel()
    if GameRulesUtil and GameRulesUtil.IsPlayerAtEffectiveMaxLevel then
        local ok, atMax = pcall(GameRulesUtil.IsPlayerAtEffectiveMaxLevel)
        if ok and atMax then return true end
    end
    local maxLevel = (GetMaxPlayerLevel and GetMaxPlayerLevel()) or C.SLEEP_MAX_LEVEL
    return (UnitLevel("player") or 0) >= math.min(maxLevel, C.SLEEP_MAX_LEVEL)
end
-- Well Rested's stacks, its seconds left and whether asleep in the bag; nil when auras cannot be read. Keeps
-- C.sleepState (the last read: a stack gained or the buff refreshed changes it) and, asleep, C.sleepNext: when the
-- next stack (or refresh) comes.
function C.sleepRead()
    local k = C.SLEEP_BAG
    if not (C.aurasReadable() and C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID) then return nil end
    local ok1, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, k.buff)
    local ok2, sleep = pcall(C_UnitAuras.GetPlayerAuraBySpellID, k.sleeping)
    if not (ok1 and ok2) or C.isSecret(aura) or C.isSecret(sleep) then return nil end
    local stacks, left, exp = 0, 0, 0
    if aura then
        local n, e = aura.applications, aura.expirationTime
        if C.isSecret(n) or C.isSecret(e) then return nil end
        stacks = (type(n) == "number" and n > 0) and n or 1
        if type(e) == "number" and e > 0 then
            exp = math.floor(e + 0.5)
            left = e - GetTime()
        else
            left = k.buffTime -- no end: taken as full
        end
    end
    local asleep = sleep ~= nil
    local state = stacks .. ":" .. exp .. (asleep and ":z" or ":-")
    if state ~= C.sleepState then
        C.sleepState = state
        C.sleepNext = asleep and (GetTime() + k.stackTime) or nil
    end
    C.sleepStacks = stacks
    return stacks, left, asleep
end
-- Seconds left on the item's cooldown (0: ready).
function C.itemCdLeft(id)
    if not getCooldown then return 0 end
    local ok, start, duration, enable = pcall(getCooldown, id)
    if not ok or type(start) ~= "number" or type(duration) ~= "number" or C.isSecret(start) or C.isSecret(duration)
        or enable == 0 or enable == false or start <= 0 or duration <= 1.5 then
        return 0
    end
    return math.max(0, start + duration - GetTime())
end
-- Looked at again in sec seconds (one timer at a time, the sooner kept).
function C.sleepRecheck(sec)
    if not (C_Timer and C_Timer.After) then return end
    local at = GetTime() + sec
    if C.sleepRecheckAt and C.sleepRecheckAt > GetTime() and C.sleepRecheckAt <= at then return end
    C.sleepRecheckAt = at
    C_Timer.After(sec, function()
        if C.sleepRecheckAt ~= at then return end
        C.sleepRecheckAt = nil
        if C.queueRender then C.queueRender() end
    end)
end
-- Whether the sleeping bag is to be offered now (or counted down, asleep in it); sets C.bigUse when free.
function C.sleepBagCheck(s)
    local k = C.SLEEP_BAG
    if not getCount or (getCount(k.item) or 0) == 0 or C.atMaxLevel() then
        C.sleepState, C.sleepNext = nil, nil
        return false
    end
    local stacks, left, asleep = C.sleepRead()
    if stacks == nil then return false end
    local full = stacks >= k.stacks
    local name = C.itemNameOf(k.item)
    if asleep then
        -- Three stacks with (nearly) the full 2 hours: nothing more to sleep for.
        if full and left >= k.buffTime - 90 then return false end
        if not C.bigUse then
            C.bigUse = { questID = "use:" .. k.item, item = { itemID = k.item }, keepUsed = true, name = name, keep = k,
                sub = L.QT_SLEEP_TAB_SUB:format(stacks, k.stacks), subFn = C.sleepTabText }
        end
        return true
    end
    if full and left >= k.refresh then
        C.sleepTold = nil
        C.sleepRecheck(left - k.refresh + 1)
        return false
    end
    local cd = C.itemCdLeft(k.item)
    if cd > 0 then
        C.sleepRecheck(cd + 0.5)
        return false
    end
    local sub = full and L.QT_SLEEP_TAB_LOW:format(C.weeklyTimeText(math.max(left, 60)))
        or L.QT_SLEEP_TAB_SUB:format(stacks, k.stacks)
    if not C.bigUse then
        C.bigUse = { questID = "use:" .. k.item, item = { itemID = k.item }, keepUsed = true, name = name, keep = k,
            sub = sub }
    end
    if s.reminders and C.hasToast() and not C.sleepTold and not UnitIsDeadOrGhost("player")
        and not InCombatLockdown() then
        C.sleepTold = true
        toast("use:" .. k.item, { title = L.QT_USE_ITEM:format(name),
            sub = full and L.QT_SLEEP_LOW_WHY:format(C.weeklyTimeText(math.max(left, 60)))
                or L.QT_SLEEP_WHY:format(stacks, k.stacks),
            color = C.accent, hold = 10, icon = S.getIcon and S.getIcon(k.item), useItem = k.item })
    end
    return true
end
-- The tab's second line asleep: the stacks and the time to three stacks (or, at three, to the refresh).
function C.sleepTabText()
    local k = C.SLEEP_BAG
    local stacks = C.sleepStacks or 0
    local left = (C.sleepNext and (C.sleepNext - GetTime()) or 0) + math.max(0, k.stacks - stacks - 1) * k.stackTime
    if stacks >= k.stacks then
        return L.QT_SLEEP_TAB_REFRESH:format(C.cdText(math.max(left, 1)))
    end
    return L.QT_SLEEP_TAB_TIMER:format(stacks, k.stacks, C.cdText(math.max(left, 1)))
end
-- Whether the item's buff is up. In dungeons the game keeps auras secret (they cannot be read), so the buff's end is
-- also kept here (across sessions): read from the aura wherever it can be read, else set when the item is used (its
-- cast, or its cooldown starting) for the buff's 2 hours. Not known: taken as off (a reminder to use it).
C.BUFF_TIME = 7200
C.BUFF_REFRESH = 3600 -- entering a dungeon with less than this left: refresh it first
function C.isSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) and true or false
end
function C.aurasReadable()
    if C_Secrets and C_Secrets.ShouldAurasBeSecret then
        local ok, secret = pcall(C_Secrets.ShouldAurasBeSecret)
        if ok and secret then return false end
    end
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        return (pcall(C_UnitAuras.GetAuraDataByIndex, "player", 1, "HELPFUL"))
    end
    return true
end
-- The spells and names that count for an item's buff: the buff's, and the spell the item casts.
function C.buffKeys(k)
    if k.ids then return k.ids, k.names end
    local ids, names = { [k.buff] = true }, { ["Magical Awareness"] = true }
    local spellName = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(k.buff))
        or (GetSpellInfo and GetSpellInfo(k.buff))
    if type(spellName) == "string" then names[spellName] = true end
    local itemSpell = (C_Item and C_Item.GetItemSpell) or GetItemSpell
    if itemSpell then
        local ok, n, id = pcall(itemSpell, k.item)
        if ok and type(n) == "string" then names[n] = true end
        if ok and type(id) == "number" then ids[id] = true end
    end
    if spellName then k.ids, k.names = ids, names end
    return ids, names
end
-- The aura read: true (and seconds left when known), false, or nil when it cannot be read.
function C.readBuff(k)
    if not C.aurasReadable() then return nil end
    local ids, names = C.buffKeys(k)
    if C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID then
        for id in pairs(ids) do
            local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, id)
            if not ok or C.isSecret(aura) then return nil end
            if aura ~= nil then
                local exp = aura.expirationTime
                if type(exp) == "number" and not C.isSecret(exp) and exp > 0 then return true, exp - GetTime() end
                return true
            end
        end
    end
    local result = false
    local ok = pcall(function()
        for i = 1, 40 do
            local name, id, exp
            if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
                local a = C_UnitAuras.GetAuraDataByIndex("player", i, "HELPFUL")
                if not a then break end
                name, id, exp = a.name, a.spellId, a.expirationTime
            elseif UnitBuff then
                local n, _, _, _, _, e, _, _, _, sid = UnitBuff("player", i)
                if not n then break end
                name, id, exp = n, sid, e
            else
                result = nil
                break
            end
            if C.isSecret(name) or C.isSecret(id) then
                result = nil
                break
            end
            if (id and ids[id]) or (name and names[name]) then
                result = true
                if type(exp) == "number" and not C.isSecret(exp) and exp > 0 then C.readLeft = exp - GetTime() end
                break
            end
        end
    end)
    if not ok then return nil end
    local left = C.readLeft
    C.readLeft = nil
    return result, left
end
function C.buffNow()
    return (GetServerTime and GetServerTime()) or (time and time()) or 0
end
-- The item used: the buff from now on (or from when its cooldown started).
function C.buffStarted(k, ago)
    local s = settings()
    if type(s.buffUntil) ~= "table" then s.buffUntil = {} end
    s.buffUntil[k.item] = C.buffNow() - (ago or 0) + C.BUFF_TIME
    if type(s.buffDied) == "table" and (ago or 0) == 0 then s.buffDied[k.item] = nil end
end
-- Dying takes the buff off: it is off until the item is used again (a cooldown started before the death no
-- longer counts as the buff), and the reminder is told again.
function C.buffLost()
    local s = settings()
    if type(s.buffUntil) ~= "table" then s.buffUntil = {} end
    if type(s.buffDied) ~= "table" then s.buffDied = {} end
    local now = C.buffNow()
    for _, k in ipairs(C.KEEP_USED) do
        s.buffUntil[k.item] = 0
        s.buffDied[k.item] = now
        if C.buffLow then C.buffLow[k.item] = nil end
        if C.keepUsedTold then C.keepUsedTold[k.item] = nil end
    end
end
-- From the kept end time only (no aura read): read once on a loading screen and when the item is used. The end not
-- known: taken as off (better one click too many than a run without it). Returns up, unknown.
function C.buffUp(k)
    local s = settings()
    local function untilOf() return type(s.buffUntil) == "table" and s.buffUntil[k.item] or nil end
    if untilOf() == nil and not (C.buffRead and C.buffRead[k.item]) then
        C.buffRead = C.buffRead or {}
        C.buffRead[k.item] = true
        C.hasBuff(k)
    end
    local u = untilOf()
    if type(u) ~= "number" then return false, true end
    return C.buffNow() < u, false
end
function C.hasBuff(k)
    local s = settings()
    if type(s.buffUntil) ~= "table" then s.buffUntil = {} end
    local now = C.buffNow()
    local found, left = C.readBuff(k)
    if found == true then
        if left then
            s.buffUntil[k.item] = now + math.floor(left)
        elseif (s.buffUntil[k.item] or 0) <= now then
            s.buffUntil[k.item] = nil -- up, but its end unknown
        end
        return true
    elseif found == false then
        s.buffUntil[k.item] = 0
        return false
    end
    -- Not readable: its cooldown tells when it was used last.
    if getCooldown then
        local ok, start, duration = pcall(getCooldown, k.item)
        if ok and type(start) == "number" and type(duration) == "number" and not C.isSecret(start)
            and not C.isSecret(duration) and start > 0 and duration > 1.5 then
            local ago = GetTime() - start
            local died = type(s.buffDied) == "table" and s.buffDied[k.item] or nil
            if ago < C.BUFF_TIME and (s.buffUntil[k.item] or 0) < now + C.BUFF_TIME - ago - 5
                and not (type(died) == "number" and now - ago <= died + 1) then
                C.buffStarted(k, ago)
            end
        end
    end
    local untilT = s.buffUntil[k.item]
    if untilT == nil then return false end
    return now < untilT
end
function C.itemNameOf(id)
    return (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id))
        or (GetItemInfo and GetItemInfo(id)) or field(QDB.Item, id, "name") or ("#" .. id)
end
-- Sets C.bigUse (the item for the tab at the tracker's side: in a dungeon, the buff off) and tells what to do.
-- nil when there is nothing to do, else { use = { { itemID, name } }, motes, need, turnIns, npcName }.
function C.keepUsedCheck()
    local s = settings()
    local count = function(id) return getCount and (getCount(id) or 0) or 0 end
    C.keepUsedTold = C.keepUsedTold or {}
    local out = { use = {}, motes = count(C.MOTES.item), need = C.MOTES.need }
    C.bigUse = nil
    local carried = false
    for _, k in ipairs(C.KEEP_USED) do
        if count(k.item) > 0 then
            carried = true
            local up, unknown = C.buffUp(k)
            local low = up and C.buffLow and C.buffLow[k.item]
            if not up or low then
                local name = C.itemNameOf(k.item)
                local sub = (low and L.QT_USE_TAB_LOW:format(C.weeklyTimeText(math.max(low - C.buffNow(), 60))))
                    or (unknown and L.QT_USE_TAB_UNKNOWN) or L.QT_USE_TAB_SUB
                out.use[#out.use + 1] = { itemID = k.item, name = name }
                if here.inInstance and not C.bigUse then
                    C.bigUse = { questID = "use:" .. k.item, item = { itemID = k.item }, keepUsed = true, name = name,
                        keep = k, sub = sub }
                end
                -- Told once each time the buff runs out, in a dungeon (where the motes are).
                if here.inInstance and s.reminders and C.hasToast() and not C.keepUsedTold[k.item]
                    and not UnitIsDeadOrGhost("player") then
                    C.keepUsedTold[k.item] = true
                    toast("use:" .. k.item, { title = L.QT_USE_ITEM:format(name), sub = (low or unknown) and sub or L.QT_USE_ITEM_WHY,
                        color = C.accent, hold = 10, icon = S.getIcon and S.getIcon(k.item), useItem = k.item })
                end
            else
                C.keepUsedTold[k.item] = nil
            end
        end
    end
    C.sleepBagCheck(s)
    if not carried and out.motes == 0 then return nil end
    out.turnIns = math.floor(out.motes / out.need)
    local npcName = field(QDB.Npc, C.MOTES.npc, "name")
    out.npcName = type(npcName) == "string" and npcName or "Nuara Tremorhoof"
    -- Ten gathered: told once (again after the next turn-in brings the count under ten).
    if out.turnIns > 0 then
        if s.reminders and C.hasToast() and not C.motesTold then
            C.motesTold = true
            toast("motes", { title = L.QT_MOTES_READY:format(out.motes), sub = L.QT_MOTES_TURNIN:format(out.npcName),
                color = C.done, hold = 10 })
        end
    else
        C.motesTold = nil
    end
    -- Only when there is something to do: the buff to put up, or motes to turn in.
    if #out.use == 0 and out.turnIns == 0 then return nil end
    return out
end
-- The buff is read on each loading screen (entering a dungeon: the end time kept from outside, where auras can be
-- read) and set when the item is used; nothing is polled.
do
    local f = CreateFrame("Frame")
    f:RegisterEvent("PLAYER_ENTERING_WORLD")
    f:RegisterEvent("PLAYER_DEAD")
    f:RegisterEvent("PLAYER_ALIVE")
    f:RegisterEvent("PLAYER_UNGHOST")
    if f.RegisterUnitEvent then
        f:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
    else
        f:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
    end
    f:SetScript("OnEvent", perfed("section spell events", function(_, event, unit, _, spellID)
        if event == "PLAYER_DEAD" then
            C.buffLost()
        elseif event == "PLAYER_ALIVE" or event == "PLAYER_UNGHOST" then
            -- Back alive: the reminder (held while dead) can show now.
            if UnitIsDeadOrGhost("player") then return end
        elseif event == "PLAYER_ENTERING_WORLD" then
            -- Entering a dungeon with the buff running out within the hour: refresh it (the end time, or nil).
            local inside = IsInInstance and IsInInstance()
            local s = settings()
            C.buffLow = {}
            for _, k in ipairs(C.KEEP_USED) do
                C.hasBuff(k)
                local untilT = type(s.buffUntil) == "table" and s.buffUntil[k.item]
                local now = C.buffNow()
                if inside and type(untilT) == "number" and untilT > now and untilT - now < C.BUFF_REFRESH then
                    C.buffLow[k.item] = untilT
                end
            end
        else
            if unit ~= "player" or type(spellID) ~= "number" or C.isSecret(spellID) then return end
            local hit = false
            for _, k in ipairs(C.KEEP_USED) do
                if C.buffKeys(k)[spellID] then
                    C.buffStarted(k, 0)
                    if C.buffLow then C.buffLow[k.item] = nil end
                    hit = true
                end
            end
            if not hit then return end
        end
        if C.queueRender then C.queueRender() end
    end))
end
-- Well Rested's stacks or sleeping changed (the sleeping bag carried, below max level): the tab follows.
do
    local f = CreateFrame("Frame")
    if f.RegisterUnitEvent then
        f:RegisterUnitEvent("UNIT_AURA", "player")
    else
        f:RegisterEvent("UNIT_AURA")
    end
    -- (the player's auras change many times a second in a fight: read once a moment later, not on every change)
    local waiting = false
    local function readSleep()
        waiting = false
        if C.sleepState == nil then return end
        local before = C.sleepState
        C.sleepRead()
        if C.sleepState ~= before and C.queueRender then C.queueRender() end
    end
    f:SetScript("OnEvent", perfed("section aura events", function(_, _, unit)
        if unit ~= "player" or C.sleepState == nil or waiting then return end
        if C_Timer and C_Timer.After then
            waiting = true
            C_Timer.After(0.25, readSleep)
        else
            readSleep()
        end
    end))
end

function C.sectionOrder()
    local saved = settings().sectionOrder
    local out, seen, known = { "important" }, { important = true }, {}
    for _, key in ipairs(C.SECTIONS) do known[key] = true end
    if type(saved) == "table" then
        for _, key in ipairs(saved) do
            if known[key] and not seen[key] then
                out[#out + 1] = key
                seen[key] = true
            end
        end
    end
    for i, key in ipairs(C.SECTIONS) do
        if not seen[key] then
            -- after the section that comes before it by default (or first)
            local at = 1
            for j = i - 1, 1, -1 do
                for k, have in ipairs(out) do
                    if have == C.SECTIONS[j] then at = k + 1 end
                end
                if at > 1 then break end
            end
            table.insert(out, at, key)
            seen[key] = true
        end
    end
    return out
end
function C.sectionLabel(key)
    local labels = { important = L.QT_IMPORTANT, weekly = L.QT_WEEKLY, turnin = L.QT_TURNIN, missable = L.QT_MISSABLE, log = L.QT_IN_LOG,
        dungeons = L.QT_SEC_DUNGEONS, tracked = L.QT_TRACKED, shop = L.QT_SHOP, pickup = L.QT_SEC_PICKUP, next = L.QT_SEC_NEXT }
    return ((labels[key] or key):gsub("%s*%(%%d%)", ""))
end

