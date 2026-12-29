-- Quest Tracker Pro, tracker: Quest log entries, tags, step hints, party progress badges and expand / collapse animations.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local FONT_TEXT, FONT_TITLE, ITEM_SIZE, QDB, addLine, bankNeeds = S.FONT_TEXT, S.FONT_TITLE, S.ITEM_SIZE, S.QDB, S.addLine, S.bankNeeds
local bankText, buyText, difficultyRGB, field, getCount, here = S.bankText, S.buyText, S.difficultyRGB, S.field, S.getCount, S.here
local itemLabel = S.itemLabel
local hintFor, itemButtons, journalQuest, journalText, lines, names = S.hintFor, S.itemButtons, S.journalQuest, S.journalText, S.lines, S.names
local nowState, objectiveRates, objectiveSources, questItem, readyAt, settings = S.nowState, S.objectiveRates, S.objectiveSources, S.questItem, S.readyAt, S.settings
local syncItems, updateScrollBar, wants = S.syncItems, S.updateScrollBar, S.wants

-- Whether the player tracks the quest (watched in the quest log).
local function isTracked(e)
    local Q = C_QuestLog
    if Q.GetQuestWatchType then return Q.GetQuestWatchType(e.id) ~= nil end
    if Q.IsQuestWatched then return Q.IsQuestWatched(e.id) and true or false end
    if IsQuestWatched and e.index then return IsQuestWatched(e.index) and true or false end
    return false
end

-- (an abandoned quest can still have its line in the log for a while: the game's own word on it counts)
local function readLog()
    local list = {}
    local onQuest = C_QuestLog.IsOnQuest
    local header
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info then
            if info.isHeader then
                header = info.title
            elseif info.questID and not info.isHidden and not info.isTask
                and not (onQuest and onQuest(info.questID) == false) then
                list[#list + 1] = { id = info.questID, info = info, header = header, index = i }
            end
        end
    end
    return list
end

-- The quest being done: the one whose objectives went up last (for a while after it did).
do
    local DOING_FOR = 600 -- seconds
    local had = {} -- questID -> objectives counted at the last look
    local last, lastAt

    function C.noteProgress(id)
        local sum = 0
        for _, o in ipairs(C_QuestLog.GetQuestObjectives(id) or C.none) do sum = sum + (o.numFulfilled or 0) end
        if had[id] and sum > had[id] then last, lastAt = id, GetTime() end
        had[id] = sum
    end

    function C.doing()
        if last and GetTime() - lastAt < DOING_FOR then return last end
        return nil
    end
end

local function tagOptions(id, o)
    local tag, color = C.tag(id)
    if tag then
        o.right = tag
        o.rightColor = color
    end
    return o
end

function C.logQuestBody(y, e)
    local t0 = C.perfOn and debugprofilestop()
    local id, info = e.id, e.info
    local level = info.level or info.difficultyLevel
    local item = questItem(id, e.complete)
    local failed = C_QuestLog.IsFailed and C_QuestLog.IsFailed(id)
    local o = tagOptions(id, { chip = tostring(level or "?"), chipColor = { difficultyRGB(level) }, abandon = true })
    if C.poi and not item then o.poi = e.complete and "turnin" or "progress" end
    o.pulse = e.complete and true or nil
    if e.later then
        o.right, o.rightColor = tostring(readyAt(level)), C.warn
    end
    if item and settings().itemAlert and nowState[id] then
        o.right, o.rightColor = L.QT_USE_NOW, C.done
    end
    -- A dungeon quest in a party: how many of us have it (hover: their progress).
    local party = ns.PartyProgress and ns.PartyProgress.Get(id)
    local badge = C.partyBadge(id, nil, party)
    if badge then o.right = o.right and (badge .. "  " .. o.right) or badge end
    local top = y
    local l
    local title = info.title or ("#" .. id)
    local fc = C.chainGroup(id)
    if fc and fc.icon then title = ("|T%s:14:14:0:0|t %s"):format(fc.icon, title) end
    if C.picked and C.picked() == id then title = "|A:Waypoint-MapPin-Tracked:14:14|a " .. title end
    local minimized = C.isMinimized and C.isMinimized(id)
    if minimized then title = title .. "  |cff8f949e+|r" end
    -- (the route's order is the tracker's order: no step number before the title, it ran into the level)
    local group = C.canGroup and C.canGroup(id)
    if group then o.rightPad = (o.rightPad or (C.cardTop and C.CARD_IN) or 0) + C.GROUP_W end
    y, l = addLine(y, item and (ITEM_SIZE + 3) or 0, title, FONT_TITLE,
        -- (the Classic look keeps a finished title gold: its icon says it is done)
        (e.complete and not C.poi and not C.painted) and C.done or ((failed and C.warn) or (e.later and C.dim) or C.questTitle), o)
    l.kind, l.questID, l.title, l.head = "quest", id, info.title, level or true
    l.padStart = true -- handed the pad, the tracker starts on its first quest
    if group then C.groupButton(l, id) end
    if item then
        wants[#wants + 1] = { questID = id, item = item, line = l, header = e.header, isOnMap = info.isOnMap }
        y = math.max(y, top + ITEM_SIZE + C.LINE_GAP)
    end
    local ind = C.OBJ_INDENT -- sub lines start indented beneath the quest header
    local function sub(text, color, opts)
        local sl
        y, sl = addLine(y, ind, text, FONT_TEXT, color, opts)
        sl.kind, sl.questID, sl.title = "quest", id, info.title
        return sl
    end
    if t0 then t0 = C.perfLap("card/title", t0) end
    if minimized then return C.addTimerLine(y, ind, id, info.title, addLine) end
    -- The game's own next step of the way, for the quest followed; and the money it still asks for.
    local followed = (C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID and C_SuperTrack.GetSuperTrackedQuestID() == id)
        or (QuestMapFrame_GetFocusedQuestID and QuestMapFrame_GetFocusedQuestID() == id)
    if C_QuestLog.GetNextWaypointText and not failed and (followed or e.complete) then
        local way = C_QuestLog.GetNextWaypointText(id)
        if way and way ~= "" then sub(way, C.info, { icon = C.arrow, iconSize = 9, iconColor = C.info }) end
    end
    local money = C_QuestLog.GetRequiredMoney and C_QuestLog.GetRequiredMoney(id) or 0
    if money > 0 and GetMoney and GetMoneyString then
        C.needsMoney = true
        if money > GetMoney() then sub(GetMoneyString(GetMoney()) .. " / " .. GetMoneyString(money), C.objective) end
    end
    if e.where and not C.noQuestZone then sub(L.QT_QUEST_IN:format(e.where), C.dim) end
    -- Where to go for what is still to do (a finished quest says it under "Ready to turn in").
    if C.loc and C.loc.all and not e.complete then
        local at = C.locText(id, "objective")
        if at then sub(at, C.loc.color, { icon = C.arrow, iconSize = 9, iconColor = C.loc.color }) end
    end
    -- Party members on it too: their names in class colours (hover the quest: their progress).
    local with = C.partyWith(id, party)
    if with then sub(("|T%s:11:11|t %s"):format(C.partyIcon, with), e.together and C.text or C.dim) end
    -- One a member here lacks: a click on the line shares it.
    if e.share then
        local sl = sub(L.QT_TOGETHER_SHARE:format(table.concat(e.share, ", ")), C.info,
            { icon = C.partyIcon, iconSize = 11 })
        sl.kind = "share"
    end
    -- A quest item left in the bank: the quest cannot be finished with it there.
    local inBank = not e.complete and bankNeeds(id)
    if inBank then sub(L.QB_IN_BANK:format(bankText(inBank, true)), C.warn, { icon = C.dot, iconSize = 5, iconColor = C.warn }) end
    -- Something for it is sold right here.
    for _, b in ipairs(e.buys or {}) do
        local bl = sub(buyText(b), C.shop, { icon = C.coin, iconSize = 11 })
        bl.kind, bl.buy = "buy", b
    end
    -- Item objectives no mob drops: the vendor to buy them from (any zone) or the spot to pick them up.
    -- (not while something is still to get first: the objective is then made from it, not picked up or bought)
    local steps = not e.complete and C.sourceSteps(id)
    if not e.complete and not here.inInstance and not steps then
        local fetched = C.fetchSpots(id, e.buys)
        for _, b in ipairs(fetched or {}) do
            local bl = b.pick and sub(buyText(b), C.info, { icon = C.dot, iconSize = 5, iconColor = C.info })
                or sub(buyText(b), C.shop, { icon = C.coin, iconSize = 11 })
            bl.kind, bl.buy = "buy", b
        end
        -- Sold at the Auction House (with Auctionator: its last price).
        local auctions = C.auctionSpots(id, e.buys, fetched)
        for _, a in ipairs(auctions or {}) do
            sub(a.text, C.shop, { icon = C.coin, iconSize = 11 })
        end
        -- No source known at all: the quest that rewards it, or a profession makes it.
        for _, a in ipairs(C.otherSpots(id, e.buys, fetched, auctions) or {}) do
            sub(a.text, C.info, { icon = C.dot, iconSize = 5, iconColor = C.info })
        end
    end
    if t0 then t0 = C.perfLap("card/bank, buy, fetch", t0) end
    -- The journal's guide: what exactly to do here, and its warning.
    local entry = (here.dungeon or settings().hintsEverywhere) and journalQuest(id)
    if entry and not e.complete then
        for _, key in ipairs({ "objective", "warning" }) do
            local s = journalText(id, entry, key)
            if s then sub(s, key == "warning" and C.warn or C.info, { icon = C.dot, iconSize = 4, iconColor = C.info }) end
        end
    end
    if failed then
        sub(FAILED or "Failed", C.warn, { icon = C.fail })
        return y
    end
    -- A step the log does not count (smash the picks at a forge): said until it is done.
    local step = C.stepHint(id)
    if step then
        sub(step, C.warn, { icon = C.arrow, iconSize = 9, iconColor = C.warn })
        -- (the log says complete, but the turn-in is not ready yet: no "Ready to turn in")
        if e.complete then return C.addTimerLine(y, ind, id, info.title, addLine) end
    end
    local use = not e.complete and C.useHint(id)
    if use then sub(use, C.warn, { icon = C.arrow, iconSize = 9, iconColor = C.warn }) end
    -- What is left has no place on the map (and the quest has moved on): the quest text's own last word on where.
    local where = not e.complete and C.whereHint(id)
    if where then sub(where, C.info, { icon = C.arrow, iconSize = 9, iconColor = C.info }) end
    if e.complete then
        local by = field(QDB.Quest, id, "finishedBy")
        local npcNames = type(by) == "table" and names(QDB.Npc, by[1]) or ""
        local who = type(by) == "table" and (npcNames ~= "" and npcNames or names(QDB.Object, by[2])) or ""
        if C.noTurnIn then who = "" end
        local at = C.locText and C.locText(id, "turnin")
        local tail = ""
        if at and C.loc.after then
            local c = C.loc.color
            tail = ("  |cff%02x%02x%02x%s|r"):format(c[1] * 255, c[2] * 255, c[3] * 255, at)
        end
        sub(L.QT_COMPLETE .. (who ~= "" and ("  |cff8f949e" .. who .. "|r") or "") .. tail,
            C.poi and C.dim or C.done, C.poi and { markW = 8 } or { icon = C.check })
        if at and not C.loc.after then sub(at, C.loc.color, { icon = C.arrow, iconSize = 9, iconColor = C.loc.color }) end
        -- (done for the player, not for a member here: what they still need)
        if e.together and e.together.helps and party then C.partyLeft(id, party, e.together.helps, sub) end
        return C.addTimerLine(y, ind, id, info.title, addLine)
    end
    if t0 then t0 = C.perfLap("card/journal, step", t0) end
    local sources = (here.dungeon or settings().hintsEverywhere) and objectiveSources(id) or C.bossDropSources(id)
    if not sources or #sources == 0 then sources = C.rareHints(id) end
    local rates = objectiveRates(id)
    if t0 then t0 = C.perfLap("card/sources", t0) end
    local textIdx, texts = {}, {}
    local objectives = C_QuestLog.GetQuestObjectives(id) or C.none
    for _, obj in ipairs(objectives) do
        if obj.text and obj.text ~= "" then
            texts[#texts + 1] = obj.text
            textIdx[obj] = #texts
        end
    end
    local routeOf = C.weeklyAssign(id, texts)
    -- Two steps: first the item (with where it comes from), then the objective, dimmed until the item is there.
    local waiting = false
    -- (many parts - a manual's pages: one count and the next one to find, not a line each)
    local shown = steps
    if steps and #steps > 4 then
        local have, nextOne = 0, nil
        for _, s in ipairs(steps) do
            if s.have then have = have + 1 else nextOne = nextOne or s end
        end
        if nextOne then
            sub(L.QT_STEP_COUNT:format(have, #steps), C.objective, C.objectiveOpts(have > 0 and have / #steps or nil))
        end
        shown = { nextOne }
    end
    for _, s in ipairs(shown or C.none) do
        local name = itemLabel(s.itemID)
        if s.have then
            if not C.hideDone then sub(name .. ": 1/1", C.doneText or C.dim, C.doneOpts()) end
        else
            waiting = true
            sub(name .. ": 0/1", C.objective, C.objectiveOpts())
            local from = C.stepSource(s.itemID) or s.itemID
            local text = C.stepText(from)
            -- (sold right here: the buy line above says it already)
            for _, b in ipairs(e.buys or C.none) do
                if b.itemID == from then text = nil end
            end
            -- (it comes out of another item: name that one too)
            if from ~= s.itemID then
                local box = L.QT_FROM_OBJECT:format(itemLabel(from))
                text = text and (box .. " - " .. text) or box
            end
            if text then
                local hl = sub(text, C.info, { icon = C.arrow, iconSize = 9, iconColor = C.info })
                hl.kind, hl.dropItem = "drop", from
            end
        end
    end
    -- What is made at an object from those (the joined pendant at the shrine): where.
    if steps and not waiting then
        local o = field(QDB.Quest, id, "objectives")
        for _, o3 in ipairs(type(o) == "table" and o[3] or C.none) do
            local src = not (field(QDB.Item, o3[1], "npcDrops") or C.none)[1] and C.itemSources(o3[1])
            if src and src.objects[1] then
                local hl = sub(L.QT_STEP_MAKE:format(src.objects[1].name), C.info,
                    { icon = C.arrow, iconSize = 9, iconColor = C.info })
                hl.kind, hl.dropItem = "drop", o3[1]
            end
        end
    end
    for i, obj in ipairs(objectives) do
        if obj.text and obj.text ~= "" then
            if obj.finished then
                if not C.hideDone then
                    local text, oo = C.splitCount(obj.text, C.doneOpts(), true)
                    oo.key, oo.prog = id .. ":" .. i, obj.numRequired or 1
                    sub(text, C.doneText or C.dim, oo)
                end
            else
                local need = obj.numRequired or 0
                -- A bar only once there is progress: an empty track under every "0/N" line is just noise.
                local got = obj.numFulfilled or 0
                local bar = (need > 1 and got > 0) and got / need or nil
                local hint, src
                if sources then hint, src = hintFor(sources, obj.text) end
                local route = not hint and routeOf[textIdx[obj]]
                if route and route.dungeon then
                    hint = L.QT_WEEKLY_ROUTE:format(route.boss or "?", route.dungeon)
                else
                    route = nil
                end
                -- The hint names each mob with its chance; without one, the chance follows the objective.
                local rate = not hint and rates and hintFor(rates, obj.text)
                -- (a progress bar objective: the game's tracker draws the percentage, its text has none)
                local percent = obj.type == "progressbar" and GetQuestProgressBarPercent
                    and math.floor(GetQuestProgressBarPercent(id) or 0)
                if percent then bar = percent > 0 and percent / 100 or nil end
                local text, oo = C.splitCount(obj.text, C.objectiveOpts(bar, need))
                if percent and not text:find("%", 1, true) then text = ("%s (%d%%)"):format(text, percent) end
                oo.key, oo.prog = id .. ":" .. i, got
                if rate then text = text .. "  |cff8f949e" .. rate .. "|r" end
                sub(text, waiting and C.dim or C.objective, oo)
                if hint then
                    local hl = sub(hint, src and src.boss and C.warn or C.info,
                        { icon = C.arrow, iconSize = 9, iconColor = C.info })
                    -- An item to get: hover tells where and from what, a click leads there.
                    if src and src.itemID then hl.kind, hl.dropItem = "drop", src.itemID end
                    if route then hl.kind, hl.route = "route", route end
                end
            end
            local others = party and C.partyText(party, i)
            if others then sub(others, e.together and C.info or C.dim, { icon = C.partyIcon, iconSize = 11 }) end
        end
    end
    if t0 then C.perfLap("card/objectives", t0) end
    return C.addTimerLine(y, ind, id, info.title, addLine)
end

-- Quests with a step between the log's objectives and the turn-in that the log never shows: questID ->
-- { item made by the step, how many the turn-in takes, locale key }. Shown while the player has fewer.
-- Objective places missing from the database, over PlacesData.lua's (same form: [objective index] = { map,
-- "x,y;...", item to use there }).
C.PLACES = {
    -- Traditions of the Bluff: the crafted Prepared Incense is used on the south cliff of Hunter Rise.
    [97485] = { [2] = { 1456, "53.9,88.0", 278078 } },
    -- Mulgore's well cleansings: the totem is used at the well (the database has no place for it).
    [754] = { [1] = { 1412, "53.7,66.2", 5411 } }, -- Winterhoof Cleansing
    [758] = { [1] = { 1412, "44.6,45.4", 5415 } }, -- Thunderhorn Cleansing
    [760] = { [1] = { 1412, "42.8,14.2", 5416 } }, -- Wildmane Cleansing
}
C.STEPS = {
    [746] = { item = 4703, need = 5, text = "QT_STEP_746" }, -- Dwarven Digging: Prospector's Picks -> Broken Tools
}
-- A place where an item has to be used for an objective the log does not explain ("Filled Etched Phial": fill it at
-- the flame): "Use <item> at <zone>", once the player has the item and the objective is not done.
function C.useHint(questID)
    local places = C.PLACES[questID] or (ns.PlacesData and ns.PlacesData[questID])
    if not (places and getCount) then return nil end
    local objs = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(questID)
    for oi, pl in pairs(places) do
        local item = pl[3]
        local o = objs and objs[oi]
        if item and o and not o.finished and (getCount(item) or 0) > 0 then
            local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(pl[1])
            local where = info and info.name
            local first = pl[2]:match("([%d%.]+,[%d%.]+)")
            if where and first then
                return L.QT_USE_AT:format(itemLabel(item), where, (first:gsub(",", ", ")))
            end
        end
    end
    return nil
end
function C.stepHint(questID)
    local st = C.STEPS[questID]
    if not st or not getCount then return nil end
    if (getCount(st.item) or 0) >= st.need then return nil end
    return L[st.text]
end

-- The last sentence of the quest's objectives text ("... and spread the incense off the south-facing cliff of
-- Hunter's Rise.") when an objective is done and one left has no spot on the map: where to go next. Cached per
-- quest and state.
do
    local textCache = {}
    local function lastSentence(id)
        local t = textCache[id]
        if t == nil then
            local lines = field(QDB.Quest, id, "objectivesText")
            local text = type(lines) == "table" and table.concat(lines, " ") or (type(lines) == "string" and lines) or ""
            text = text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
            t = text:match("^.*[%.!]%s+(.-[%.!]?)$") or text
            if t == "" or #t > 160 then t = false end
            textCache[id] = t
        end
        return t or nil
    end
    function C.whereHint(id)
        if not C.anyObjectiveDone(id) then return nil end
        local groups = C.questGroups(id, "objective")
        for _, o in ipairs(C_QuestLog.GetQuestObjectives(id) or C.none) do
            if not o.finished and o.text then
                local placed = false
                for _, g in ipairs(groups) do
                    if #g.pts > 0 and g.key and not g.manual and o.text:find(g.key, 1, true) then
                        placed = true
                        break
                    end
                end
                if not placed then return lastSentence(id) end
            end
        end
        return nil
    end
end

local function addLogQuest(y, e)
    local level = e.info.level or e.info.difficultyLevel
    y = C.logQuestBody(C.cardBegin(y, { difficultyRGB(level) }), e)
    return C.cardEnd(y, e.complete and C.done or nil)
end

-- Party members' progress on one objective: "Name 3/8  Name2 done" (green when they have it).
function C.partyText(party, index)
    local parts = {}
    for _, p in ipairs(party) do
        local o = p.objectives[index]
        if o then
            local name = p.name:match("^[^%-]+") or p.name
            if o.fin or (o.req > 0 and o.ful >= o.req) then
                parts[#parts + 1] = ("|cff6be080%s|r"):format(name)
            else
                parts[#parts + 1] = ("%s %d/%d"):format(name, o.ful, o.req)
            end
        end
    end
    return #parts > 0 and table.concat(parts, "  ") or nil
end
C.partyIcon = "Interface\\FriendsFrame\\UI-Toast-FriendOnlineIcon"
C.hearthIcon = "Interface\\Icons\\INV_Misc_Rune_01"
C.mapIcon = "Interface\\Icons\\INV_Misc_Map_01"

do -- party badges
-- Whether a party member has a quest: what their addon told us (Questie or ours), else the game (party members
-- only; nil when it cannot tell).
local function unitOnQuest(unit, questID)
    if C_QuestLog and C_QuestLog.IsUnitOnQuest then
        local ok, on = pcall(C_QuestLog.IsUnitOnQuest, unit, questID)
        if ok and on ~= nil then return on and true or false end
    end
    if IsUnitOnQuest then
        local idx = C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(questID)
        if idx and idx > 0 then
            local ok, on = pcall(IsUnitOnQuest, idx, unit)
            if ok then return on and true or false end
        end
    end
    return nil
end

-- The party on one quest: { { name, class, has (true / false / nil: unknown), objectives (from their addon) } }
-- for the other members, or nil outside a party (a raid too).
function C.partyOn(questID, progress)
    if not IsInGroup() or IsInRaid() then return nil end
    progress = progress or (ns.PartyProgress and ns.PartyProgress.Get(questID)) or C.none
    local byName = {}
    for _, p in ipairs(progress) do byName[p.name:match("^[^%-%s]+") or p.name] = p.objectives end
    local out = {}
    for i = 1, 4 do
        local unit = "party" .. i
        if UnitExists(unit) then
            -- on WoW Forever UnitName's second return is the character's surname, shown with the name
            local name, surname = UnitName(unit)
            if issecretvalue and issecretvalue(name) then name = nil end
            name = name or "?"
            local objectives = byName[name]
            local has = objectives and true or unitOnQuest(unit, questID)
            if type(surname) == "string" and surname ~= "" and not (issecretvalue and issecretvalue(surname)) then
                name = name .. " " .. surname
            end
            local _, class = UnitClass(unit)
            if issecretvalue and issecretvalue(class) then class = nil end
            out[#out + 1] = { name = name, class = class, has = has, objectives = objectives }
        end
    end
    return #out > 0 and out or nil
end

-- Whether the quest is done in a dungeon (or leads to one in the Dungeon Journal).
local function dungeonQuest(questID)
    local entry = journalQuest(questID)
    return (C.questDungeon(questID) or (entry and entry.dungeon)) and true or false
end

-- "2/5" for a dungeon quest in a party: how many of us (the player included) have it; green when all do.
function C.partyBadge(questID, party, progress)
    if not dungeonQuest(questID) then return nil end
    party = party or C.partyOn(questID, progress)
    if not party then return nil end
    local have = 1
    for _, p in ipairs(party) do
        if p.has then have = have + 1 end
    end
    local total = #party + 1
    local color = have == total and "6be080" or "e6c24d"
    return ("|T%s:12:12|t|cff%s%d/%d|r"):format(C.partyIcon, color, have, total)
end

-- The other members on a quest, by name in class colours ("Ann, Bob"), finished ones with a tick; nil for none.
function C.partyWith(questID, progress)
    local party = C.partyOn(questID, progress)
    if not party then return nil end
    local names = {}
    for _, p in ipairs(party) do
        if p.has then
            local cc = p.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[p.class]
            local n = (cc and cc.colorStr) and ("|c%s%s|r"):format(cc.colorStr, p.name) or p.name
            if p.objectives then
                local all, any = true, false
                for _, o in pairs(p.objectives) do
                    any = true
                    if not (o.fin or (o.req > 0 and o.ful >= o.req)) then all = false end
                end
                if any and all then n = n .. " |TInterface\\RaidFrame\\ReadyCheck-Ready:10:10|t" end
            end
            names[#names + 1] = n
        end
    end
    return names[1] and table.concat(names, ", ") or nil
end

-- An objective's name without its count ("Kobold slain: 3/8" -> "Kobold slain").
local function objectiveName(text)
    text = text:gsub(":%s*%d+%s*/%s*%d+%s*$", ""):gsub("^%s*%d+%s*/%s*%d+%s*", "")
    return text
end

-- An objective a member reported, by name: the player's own log line, else the mob, item or object it names.
local function partyObjectiveName(o, i, mine)
    local text = mine[i] and mine[i].text and objectiveName(mine[i].text) or ""
    if text ~= "" then return text end
    local ent = (o.typ == "m" and QDB.Npc) or (o.typ == "i" and QDB.Item) or (o.typ == "o" and QDB.Object)
    local n = ent and o.id and field(ent, o.id, "name")
    return type(n) == "string" and n or ("#" .. i)
end

-- A line for each objective a member here still needs ("Ann: Kobold slain 3/8"). helps: by protocol name.
function C.partyLeft(questID, party, helps, sub)
    local mine = C_QuestLog.GetQuestObjectives(questID) or {}
    for _, p in ipairs(party) do
        local idx = {}
        for i, o in pairs(p.objectives) do
            if o.typ and o.id and helps[o.typ .. ":" .. o.id] and not (o.fin or (o.req > 0 and o.ful >= o.req)) then
                idx[#idx + 1] = i
            end
        end
        table.sort(idx)
        for _, i in ipairs(idx) do
            local o = p.objectives[i]
            sub(("%s: %s %d/%d"):format(p.name:match("^[^%-]+") or p.name, partyObjectiveName(o, i, mine), o.ful, o.req),
                C.info, { icon = C.partyIcon, iconSize = 11 })
        end
    end
end

-- The tooltip: each party member - has it or not, and their objectives when their addon shares them. Every
-- dungeon quest; any other quest only names the members who have it.
function C.addPartyTooltip(tip, questID)
    local party = C.partyOn(questID)
    if not party then return end
    local dungeon = dungeonQuest(questID)
    if not dungeon then
        local any = false
        for _, p in ipairs(party) do any = any or (p.has and true or false) end
        if not any then return end
    end
    tip:AddLine(" ")
    tip:AddLine(L.QT_PARTY_HEAD, 1, 0.82, 0)
    local mine = C_QuestLog.GetQuestObjectives(questID) or {}
    for _, p in ipairs(party) do
        local cc = p.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[p.class]
        local name = (cc and cc.colorStr) and ("|c%s%s|r"):format(cc.colorStr, p.name) or p.name
        if not dungeon and not p.has then
            -- (not on it: left out)
        elseif p.has == false then
            tip:AddDoubleLine(name, L.QT_PARTY_NO, 1, 1, 1, 1, 0.4, 0.3)
        elseif p.has == nil then
            tip:AddDoubleLine(name, L.QT_PARTY_UNKNOWN, 1, 1, 1, 0.6, 0.6, 0.6)
        elseif not p.objectives then
            tip:AddDoubleLine(name, L.QT_PARTY_HAS, 1, 1, 1, 0.42, 0.88, 0.5)
        else
            local all = true
            for _, o in pairs(p.objectives) do
                if not (o.fin or (o.req > 0 and o.ful >= o.req)) then all = false end
            end
            tip:AddDoubleLine(name, all and L.QT_COMPLETE or L.QT_PARTY_HAS, 1, 1, 1, 0.42, 0.88, 0.5)
            if not all then
                local idx = {}
                for i in pairs(p.objectives) do idx[#idx + 1] = i end
                table.sort(idx)
                for _, i in ipairs(idx) do
                    local o = p.objectives[i]
                    local text = partyObjectiveName(o, i, mine)
                    local doneIt = o.fin or (o.req > 0 and o.ful >= o.req)
                    if doneIt then
                        tip:AddDoubleLine("   " .. text, L.QT_PARTY_DONE, 0.75, 0.75, 0.75, 0.42, 0.88, 0.5)
                    else
                        tip:AddDoubleLine("   " .. text, ("%d/%d"):format(o.ful, o.req), 0.75, 0.75, 0.75, 1, 1, 1)
                    end
                end
            end
        end
    end
end

end -- party badges

-- Smooth expand / collapse animations for the tracker and individual sections (in a do-block: no main-chunk locals).
do
    local FOLD_DUR = 0.18
    local SEC_DUR = 0.15
    local animDriver = CreateFrame("Frame")
    local anim

    local function easeOutCubic(t)
        local inv = 1 - t
        return 1 - inv * inv * inv
    end

    local function setHeadArrow(rot)
        if not (C.head and C.head.arrow) then return end
        C.head.arrowRot = rot
        if C.nativeHead then rot = 0 end -- (the game's collapse button does not turn)
        if C.head.arrow.SetRotation then C.head.arrow:SetRotation(rot) end
    end

    local function finishAnim(a)
        anim = nil
        animDriver:SetScript("OnUpdate", nil)
        if not C.frame then return end
        local s = settings()
        if a.kind == "tracker" then
            setHeadArrow(s.collapsed and 0 or -math.pi / 2)
            if C.head and C.head.line then
                C.head.line:SetAlpha(1)
                C.head.line:SetShown(not s.collapsed)
            end
            C.scroll:SetAlpha(1)
            if s.collapsed then
                for i = 1, C.used do lines[i]:Hide() end
                C.used = 0
                if C.resetQuestCards then C.resetQuestCards() end
                C.scroll:Hide()
                C.frame:SetHeight(C.HEADER_H)
            else
                C.scroll:Show()
                C.scroll:SetHeight(math.max(1, a.toH - C.chromeH()))
                C.frame:SetHeight(a.toH)
            end
        else
            C.scroll:SetAlpha(1)
            if not C.frame.sizing and not s.collapsed then
                C.scroll:SetHeight(math.max(1, a.toH - C.chromeH()))
                C.frame:SetHeight(a.toH)
            end
            if a.sectionLine and a.sectionLine.mark and a.sectionLine.mark.SetRotation then
                a.sectionLine.mark:SetRotation(a.toRot)
            end
            if a.fadeLines then
                for _, l in ipairs(a.fadeLines) do l:SetAlpha(1) end
            end
        end
        updateScrollBar()
        syncItems()
    end

    local function stepAnim()
        if not anim or not C.frame or not C.frame:IsShown() or C.frame.sizing then
            C.cancelFoldAnim()
            return
        end
        local now = GetTime()
        local t = (now - anim.startT) / anim.dur
        if t >= 1 then
            finishAnim(anim)
            return
        end
        if now - (anim.lastTick or 0) < 0.015 then return end
        anim.lastTick = now
        local e = easeOutCubic(math.max(0, t))
        local curH = anim.fromH + (anim.toH - anim.fromH) * e
        local chrome = C.chromeH()
        if math.abs(curH - (anim.lastH or -1)) >= 0.5 then
            anim.lastH = curH
            C.frame:SetHeight(curH)
            C.scroll:SetHeight(math.max(1, curH - chrome))
        end
        if anim.kind == "tracker" then
            setHeadArrow(anim.fromRot + (anim.toRot - anim.fromRot) * e)
            local frac = anim.collapsing and (1 - e) or e
            C.scroll:SetAlpha(0.15 + 0.85 * frac)
            if C.head and C.head.line then
                C.head.line:Show()
                C.head.line:SetAlpha(frac)
            end
        else
            if anim.sectionLine and anim.sectionLine.mark and anim.sectionLine.mark.SetRotation then
                anim.sectionLine.mark:SetRotation(anim.fromRot + (anim.toRot - anim.fromRot) * e)
            end
            if anim.fadeLines then
                for _, l in ipairs(anim.fadeLines) do l:SetAlpha(e) end
            end
        end
    end

    function C.isFoldAnimating()
        return anim ~= nil
    end

    function C.cancelFoldAnim()
        if not anim then return end
        local a = anim
        anim = nil
        animDriver:SetScript("OnUpdate", nil)
        -- Stopped early (a refresh, the frame hidden): jump to where the animation was going, so the tracker is
        -- never left half folded, e.g. a bare header bar while it counts as open.
        if C.frame and not C.frame.sizing then
            finishAnim(a)
            return
        end
        if a.fadeLines then
            for _, l in ipairs(a.fadeLines) do l:SetAlpha(1) end
        end
        if a.sectionLine and a.sectionLine.mark and a.sectionLine.mark.SetRotation then
            a.sectionLine.mark:SetRotation(a.toRot)
        end
        if C.scroll then C.scroll:SetAlpha(1) end
        if C.head and C.head.line then
            C.head.line:SetAlpha(1)
            C.head.line:SetShown(not settings().collapsed)
        end
    end

    function C.setHeadArrow(rot)
        setHeadArrow(rot)
    end

    function C.animateTrackerFold(collapsing, fromH, toH, fromRot, toRot)
        if not C.frame then return end
        anim = {
            kind = "tracker",
            startT = GetTime(),
            dur = FOLD_DUR,
            fromH = fromH,
            toH = toH,
            fromRot = fromRot,
            toRot = toRot,
            collapsing = collapsing,
        }
        if C.scrollBar then C.scrollBar:Hide() end
        -- Sync item buttons once up front (collapsing updates big button and hides line buttons; expanding
        -- hides line buttons until finishAnim so they never float past the growing drawer).
        if collapsing then
            syncItems()
        elseif not InCombatLockdown() then
            for i = 1, #itemButtons do
                if itemButtons[i]:IsShown() then itemButtons[i]:Hide() end
                itemButtons[i].armedW = nil
            end
        else
            C.syncPending = true
        end
        C.scroll:Show()
        C.frame:SetHeight(fromH)
        C.scroll:SetHeight(math.max(1, fromH - C.chromeH()))
        animDriver:SetScript("OnUpdate", stepAnim)
        stepAnim()
    end

    function C.animateSectionFold(closing, fromH, toH, sectionLine, fadeLines)
        if not C.frame then return false end
        local fromRot = closing and (-math.pi / 2) or 0
        local toRot = closing and 0 or (-math.pi / 2)
        if math.abs(toH - fromH) < 1 and (not fadeLines or #fadeLines == 0) and not sectionLine then
            return false
        end
        anim = {
            kind = "section",
            startT = GetTime(),
            dur = SEC_DUR,
            fromH = fromH,
            toH = toH,
            fromRot = fromRot,
            toRot = toRot,
            sectionLine = sectionLine,
            fadeLines = fadeLines,
        }
        if math.abs(toH - fromH) >= 1 then
            if C.scrollBar then C.scrollBar:Hide() end
        else
            C.scroll:SetHeight(math.max(1, toH - C.chromeH()))
            updateScrollBar()
        end
        C.frame:SetHeight(fromH)
        C.scroll:SetHeight(math.max(1, fromH - C.chromeH()))
        C_Timer.After(0, syncItems)
        animDriver:SetScript("OnUpdate", stepAnim)
        stepAnim()
        return true
    end

    function C.finishRenderBody(y, fold)
        if C.syncFooter then C.syncFooter() end
        if y > C.LINE_GAP then y = y - C.LINE_GAP end
        C.content:SetHeight(math.max(y, 1))
        local chrome = C.chromeH()
        local h = C.frame.sizing and math.max(1, C.frame:GetHeight() - chrome) or math.min(y, C.MAX_HEIGHT, C.screenRoom(chrome))
        local targetH = chrome + h
        local maxScroll = math.max(0, y - h)
        if C.scroll:GetVerticalScroll() > maxScroll then C.scroll:SetVerticalScroll(maxScroll) end
        if not C.frame.sizing and fold and fold.kind == "tracker" then
            C.animateTrackerFold(false, fold.fromH or C.HEADER_H, targetH, fold.fromRot or 0, -math.pi / 2)
            return
        end
        if not C.frame.sizing and fold and fold.kind == "section" then
            local secLine, fadeLines
            if fold.key then
                for i = 1, C.used do
                    local l = lines[i]
                    if l.section == fold.key then
                        secLine = l
                        if not fold.closing then
                            fadeLines = {}
                            for j = i + 1, C.used do
                                if lines[j].section then break end
                                fadeLines[#fadeLines + 1] = lines[j]
                                lines[j]:SetAlpha(0)
                            end
                        end
                        break
                    end
                end
            end
            if C.animateSectionFold(fold.closing, fold.fromH or targetH, targetH, secLine, fadeLines) then
                return
            end
        end
        C.scroll:SetAlpha(1)
        C.scroll:SetHeight(math.max(h, 1))
        if not C.frame.sizing then
            C.frame:SetHeight(targetH)
        end
        updateScrollBar()
        -- Next frame, once the new lines have their positions.
        C_Timer.After(0, syncItems)
    end
end

-- For the Tracker/ files after this one.
S.addLogQuest, S.isTracked, S.readLog = addLogQuest, isTracked, readLog
