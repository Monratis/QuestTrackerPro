-- Quest Tracker Pro, tracker: the render pass of the tracker body (C.renderBody) and the route's quest list.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local FACE_SIZE, FONT_TEXT, FONT_TITLE, ITEM_SIZE, QDB, addLine = S.FACE_SIZE, S.FONT_TEXT, S.FONT_TITLE, S.ITEM_SIZE, S.QDB, S.addLine
local addLogQuest, addSection, areaName, buildIndex, buyText, buysHere = S.addLogQuest, S.addSection, S.areaName, S.buildIndex, S.buyText, S.buysHere
local canon, dbError, difficultyRGB, dungeonChecklist, dungeonReminders, field = S.canon, S.dbError, S.difficultyRGB, S.dungeonChecklist, S.dungeonReminders, S.field
local finisherAreas, here, isTracked, journalItem, journalText, lines = S.finisherAreas, S.here, S.isTracked, S.journalItem, S.journalText, S.lines
local logQuestHere, names, playerPos, questItem, questZone, readHere = S.logQuestHere, S.names, S.playerPos, S.questItem, S.questZone, S.readHere
local objectiveAreas = S.objectiveAreas
local readLog, setBlizzardMuted, settings, shopReminders, syncItems, toast = S.readLog, S.setBlizzardMuted, S.settings, S.shopReminders, S.syncItems, S.toast
local tooHard, updateScrollBar, wants = S.tooHard, S.updateScrollBar, S.wants
local showAlert = S.showAlert
local toldStarter = {} -- quest item -> true: the "use it" alert came, once per session



-- The quests the player stopped tracking in the game ({ [questID] = true }, kept per character): "not now", so the
-- route leaves them out until they are tracked again. Told from the game's own calls - a quest that was never
-- tracked (automatic tracking off, the watch list full) is not one of them.
function C.untracked()
    local db = ns.InitDB and ns.InitDB()
    if not db then return {} end
    db.untracked = db.untracked or {}
    return db.untracked
end
if hooksecurefunc and C_QuestLog and C_QuestLog.RemoveQuestWatch and C_QuestLog.AddQuestWatch then
    local function mark(questID, off)
        if not questID then return end
        C.untracked()[questID] = off
        if C.onWatch then C.onWatch(questID, off) end
        -- (the pick itself untracked: let go, or the route would keep it in)
        if off and ns.Arrow and ns.Arrow.Release then ns.Arrow.Release(questID) end
        if ns.Route and ns.Route.Forget then ns.Route.Forget() end
        if C.queueRender then C.queueRender() end
    end
    hooksecurefunc(C_QuestLog, "RemoveQuestWatch", function(questID) mark(questID, true) end)
    hooksecurefunc(C_QuestLog, "AddQuestWatch", function(questID) mark(questID, nil) end)
end

-- The route goes through every quest of the log, whatever zone its log header names: hand-ins and objectives alike.
-- The planner's order decides what comes first (what is near), and Route.lua keeps the nearest places when there are
-- very many; a quest with no place on this continent gets no stop. Left out: quests too hard yet, and unfinished
-- dungeon quests (not done on the way), and quests the player stopped tracking (unless picked).
function C.routeQuests(all)
    local level = UnitLevel("player")
    local off = C.untracked()
    local wanted = ns.Route and ns.Route.Wanted and ns.Route.Wanted()
    local list = {}
    for _, e in ipairs(all) do
        local z = not e.complete and questZone(e.id)
        e.later = not e.complete and tooHard(e.info.level or e.info.difficultyLevel, level) or false
        -- (tracked again by a way that did not tell us: the game's word counts)
        if off[e.id] and isTracked(e) then off[e.id] = nil end
        if not (z and S.zone.dungeons[z]) and (not off[e.id] or e.id == wanted) then list[#list + 1] = e end
    end
    return list
end

-- Unfinished and done only in a dungeon: not listed outside, tracked or not. A finished one stays (its turn-in),
-- and so does one with something to do in this zone; a quest leading to a dungeon quest is not one.
function C.awayInDungeon(e)
    if e.complete then return false end
    local areas = objectiveAreas(e.id)
    if here.area and areas[here.area] then return false end
    local function dungeon(a) return a and S.zone.dungeons[a] and not (C.BATTLEGROUNDS or {})[a] and true or false end
    if dungeon(questZone(e.id)) then return true end
    for a in pairs(areas) do
        if not dungeon(a) then return false end
    end
    return next(areas) ~= nil
end

local function drawBody()
    if not C.frame then return end
    local fold = C.pendingFold
    C.pendingFold = nil
    if C.used > #lines then C.used = #lines end -- a pass cut short earlier must not leave `used` past the pool
    if C.perfOn then C.perfMark() end
    local s = settings()
    wipe(wants)
    C.hideBlizzQuestMessages(not dbError and s.enabled and s.lootToast and s.hideBlizzMsgs)
    local yieldingToGamepad = type(_G.MonraGamepad) == "table"
        and type(_G.MonraGamepad.IsGamepadStyle) == "function"
        and (function()
            local ok, isPad = pcall(_G.MonraGamepad.IsPadInterface or _G.MonraGamepad.IsGamepadStyle)
            return ok and isPad == true
        end)()
    if dbError or not s.enabled or (yieldingToGamepad and s.padShow == false) then
        C.cancelFoldAnim()
        C.clearTimerLines()
        C.armWeeklyTick(nil)
        -- (no route while the tracker is off: its map marks go too)
        if ns.Route then ns.Route.Clear() end
        C.frame:Hide()
        setBlizzardMuted(false)
        syncItems()
        return
    end
    -- Ours replaces Blizzard's: muted while ours is on (also catches blocks added since the last pass).
    setBlizzardMuted(true)
    readHere()
    C.refreshTimers()
    if C.autoFold then C.autoFold() end
    local collapsingNow = s.collapsed and fold and fold.kind == "tracker" and (fold.fromH or C.HEADER_H) > C.HEADER_H + 1
    if not fold then
        C.cancelFoldAnim()
    end
    if not collapsingNow then
        for i = 1, C.used do lines[i]:Hide() end
        C.used = 0
        C.resetQuestCards()
        C.renderedSections = {}
        if C.weeklyCard then C.weeklyCard:Hide() end
    end

    C.head.text:ClearAllPoints()
    C.head.text:SetWidth(0)
    C.head.text:SetText(areaName(here.area))
    -- The arrow is turned by the fold animation; a fold with nothing to animate sets it right away.
    if not (fold and fold.kind == "tracker") or (s.collapsed and not collapsingNow) then
        C.setHeadArrow(s.collapsed and 0 or -math.pi / 2)
        if C.head.line then
            C.head.line:SetAlpha(1)
            C.head.line:SetShown(not s.collapsed)
        end
    end
    C.frame:Show()
    if C.updateResize then C.updateResize() end
    if not C.frame.sizing then
        C.frame:SetWidth(C.WIDTH)
        C.scroll:SetWidth(C.WIDTH - 2 * C.PAD)
        C.content:SetWidth(C.WIDTH - 2 * C.PAD)
    end
    if C.demo then
        C.clearTimerLines()
        C.armWeeklyTick(nil)
        return C.renderDemo(s, fold)
    end

    if C.perfOn then C.perfMark("setup") end
    if C.indexState == nil then buildIndex() end
    local all, mine, others, tracked, buys = readLog(), {}, {}, {}, {}
    if C.perfOn then C.perfMark("read log") end
    local needShop = not s.collapsed or s.reminders
    for _, e in ipairs(all) do
        e.complete = C_QuestLog.IsComplete(e.id) and true or false
        e.buys = needShop and not e.complete and not here.inInstance and buysHere(e.id) or nil
        buys[e.id] = e.buys
        C.noteProgress(e.id)
    end
    -- Hidden quests are left out of everything drawn and of the route; the log as a whole still counts below.
    local everything, gone = all, {}
    if C.splitHidden then all, gone = C.splitHidden(everything) end
    -- What the party here shares (Together.lua); quests done in a dungeon are not done on the way.
    local near = {}
    if ns.Together then
        near = ns.Together.Mark(all)
        for _, e in ipairs(all) do
            local z = e.together and questZone(e.id)
            if z and S.zone.dungeons[z] then e.together = nil end
        end
    end
    local picked = C.picked and C.picked()
    for _, e in ipairs(all) do
        -- (the one picked on the map and a timed one are still shown)
        e.away = not here.dungeon and e.id ~= picked and not C.hasTimer(e.id) and C.awayInDungeon(e) or false
        -- (a finished quest a member still works on here counts as of this place; the one picked on the map is
        -- listed wherever it is)
        if e.away then
            if not s.collapsed and e.buys then others[#others + 1] = e end
        elseif e.id == picked or logQuestHere(e) or (e.together and e.together.helps and here.area and questZone(e.id) == here.area) then
            mine[#mine + 1] = e
        elseif not s.collapsed then
            if isTracked(e) or C.hasTimer(e.id) then
                -- Tracked in the quest log or actively timed: shown wherever the player is.
                tracked[#tracked + 1] = e
            elseif e.buys then
                -- A quest of somewhere else that needs something sold here.
                others[#others + 1] = e
            end
        end
    end
    -- (something new to do together here: said once)
    if near[1] and s.lootToast then
        local news = ns.Together.News(mine)
        if news[1] then
            local titles = {}
            for i = 1, math.min(3, #news) do titles[i] = news[i].info.title or ("#" .. news[i].id) end
            toast("turnin", { title = L.QT_TOAST_TOGETHER:format(table.concat(news[1].together.names, ", ")),
                sub = table.concat(titles, ", "), color = C.info })
        end
    end
    do
        local _, numQuests = C_QuestLog.GetNumQuestLogEntries()
        local questCount = type(numQuests) == "number" and numQuests or #everything
        C.layoutHeader(questCount)
    end
    shopReminders(everything, buys)
    -- Runs folded or not: it also tells when a weekly can be taken (again).
    local weeklyNote = C.weeklyCheck(everything)
    C.keepUsedCheck()

    if s.collapsed then
        -- Folded: no pace strip (its height leaves C.chromeH()).
        C.footH = 0
        if C.foot then C.foot:Hide() end
        C.clearTimerLines()
        C.armWeeklyTick(nil)
        -- Folded: reminders still run and the big item button still offers the items of the quests here,
        -- without sorting/distance/turn-in calculations.
        local checklist = here.dungeon and dungeonChecklist() or { have = {}, inside = {}, drops = {} }
        C.lastChecklist = checklist
        dungeonReminders(checklist, mine)
        -- (the route's arrow still moves on: the plan is kept, so this is a few table reads)
        if ns.Route and ns.Arrow then
            if s.routeOrder ~= false and not here.inInstance then
                ns.Route.Order(C.routeQuests(all), playerPos(), here.area)
            else
                ns.Route.Clear()
            end
            ns.Arrow.Follow()
        end
        for _, e in ipairs(mine) do
            local item = questItem(e.id, e.complete)
            if item then wants[#wants + 1] = { questID = e.id, item = item, header = e.header, isOnMap = e.info and e.info.isOnMap } end
        end
        if collapsingNow then
            C.animateTrackerFold(true, fold.fromH, C.HEADER_H, fold.fromRot or (-math.pi / 2), 0)
        else
            C.scroll:Hide()
            updateScrollBar()
            C.frame:SetHeight(C.HEADER_H)
            syncItems()
        end
        return
    end

    if C.perfOn then C.perfMark("sort log") end
    -- Nearest first: the next objective still open, or the turn-in once complete.
    local pos = playerPos()
    C.sortPos = pos
    -- Too hard yet: listed last, left out of advice.
    local level = UnitLevel("player")
    -- A quest of elsewhere (tracked or not) that is the one being done, or is close by, belongs with the quests here.
    local doing = C.doing()
    do
        local moved = {}
        for _, e in ipairs(mine) do moved[e] = true end
        for _, e in ipairs(all) do
            if not moved[e] and not e.away then
                local d = C.questDistance(e.id, e.complete and "turnin" or "objective", pos)
                if e.id == doing or (d and d <= C.NEAR_TOP) then
                    moved[e] = true
                    mine[#mine + 1] = e
                end
            end
        end
        local function elsewhere(list)
            local keep = {}
            for _, e in ipairs(list) do
                if not moved[e] then keep[#keep + 1] = e end
            end
            return keep
        end
        tracked, others = elsewhere(tracked), elsewhere(others)
    end
    for i, e in ipairs(mine) do
        e.order = i
        e.timed = C.hasTimer(e.id)
        e.dist = C.questDistance(e.id, e.complete and "turnin" or "objective", pos)
        e.doing = e.id == doing and not e.complete
    end
    -- The route through the quests here (Route.lua) feeds the arrow and its panel; the list itself stays nearest first.
    if ns.Route then
        if s.routeOrder ~= false and not here.inInstance then
            ns.Route.Order(C.routeQuests(all), pos, here.area)
        else
            C.routeQuests(all) -- (still marks the quests too hard yet: greyed and last)
            for _, e in ipairs(mine) do e.routeStep = nil end
            ns.Route.Clear()
        end
        -- (the arrow on the route's next step: looked at once this redraw is over, the pickups below included)
        if ns.Arrow then ns.Arrow.Follow() end
    end
    -- (a quest whose item is to be used right here, now: first, where the eye is)
    local useNow = S.nowState
    table.sort(mine, function(a, b)
        local ua, ub = useNow[a.id] == true, useNow[b.id] == true
        if ua ~= ub then return ua end
        -- (then the quest being done, wherever the others are)
        if a.doing ~= b.doing then return a.doing end
        if a.timed ~= b.timed then return a.timed end
        if a.timed and b.timed then
            local ta, tb = C.timeLeft(a.id) or 1e9, C.timeLeft(b.id) or 1e9
            if ta ~= tb then return ta < tb end
        end
        if a.later ~= b.later then return b.later end
        local da, db = a.dist or 1e9, b.dist or 1e9
        if da ~= db then return da < db end
        return a.order < b.order
    end)
    -- Finished quests worth turning in before going on (a note once per new advice).
    -- (a finished quest a member here still works on is not one to hurry off with)
    local handIn = {}
    for _, e in ipairs(all) do
        if not (e.complete and e.together and e.together.helps) then handIn[#handIn + 1] = e end
    end
    local advice = s.turnInAdvice and C.turnInAdvice(handIn, mine, pos) or nil
    C.adviceTold = C.adviceTold or {}
    if advice and not C.adviceTold[advice.key] and s.lootToast then
        C.adviceTold[advice.key] = true
        toast("turnin", { title = L.QT_TOAST_TURNIN:format(advice.name or "?"), sub = advice.reasons[1],
            color = C.done, npc = advice.npc })
    end
    local checklist = here.dungeon and dungeonChecklist() or { have = {}, inside = {}, drops = {} }
    C.lastChecklist = checklist
    -- Reminders run folded or not.
    dungeonReminders(checklist, mine)
    if C.perfOn then C.perfMark("advice") end
    C.scroll:Show()

    local y = 0
    local closed
    local R = {}
    -- Turn in first: the stop, why, and what it opens next.
    -- Hearth.lua: finished quests turned in near the inn, the Hearthstone ready, the player far from there.
    local hearthSkip
    if advice then
        hearthSkip = {}
        for _, q in ipairs(advice.quests) do hearthSkip[q.id] = true end
    end
    local hearth = s.hearthHint ~= false and ns.Hearth and ns.Hearth.Advice(handIn, mine, pos, hearthSkip) or nil
    C.hearthLine = nil
    local function drawHearth()
        local l
        y = C.blockBegin(y)
        y, l = addLine(y, 0, hearth.spell or L.QT_HEARTH:format(hearth.name), FONT_TITLE, C.done,
            { icon = C.hearthIcon, iconSize = 13 })
        l.kind, l.hearth = "hearth", hearth
        C.hearthLine = l
        local why = L.QT_HEARTH_SUB:format(#hearth.quests)
        if hearth.levelUp then why = why .. "  ·  " .. L.QT_HEARTH_LEVEL end
        y, l = addLine(y, C.markW, why, FONT_TEXT, C.dim, { icon = C.arrow, iconSize = 9, iconColor = C.dim })
        l.kind, l.hearth = "hearth", hearth
        y = C.blockEnd(y)
    end
    R.turnin = function()
        if not advice and not hearth then return false end
        y, closed = addSection(y, "turnin", L.QT_TURNIN, (advice and #advice.quests or 0) + (hearth and #hearth.quests or 0))
        if closed then return true end
        if hearth then
            drawHearth()
            if advice then y = y + C.lay.questGap end
        end
        if advice then
            local l
            -- A card like a finished quest's: the NPC's face at the left, its name, then one quest per line
            -- (a check each), why in one quiet line, and what it opens next - all in the column beside the face.
            y = C.cardBegin(y, C.done)
            local top = y
            local ind = FACE_SIZE + 7
            y, l = addLine(y, 0, advice.name or "?", FONT_TITLE, C.done, { npc = advice.npc })
            l.kind, l.advice = "turnin", advice
            -- The face reaches down beside the lines below: the name's line is only as tall as its text.
            local nameH = math.ceil(l.text:GetStringHeight())
            l:SetHeight(nameH)
            y = top + nameH + C.LINE_GAP + 1
            local at = advice.quests[1] and C.locText and C.locText(advice.quests[1].id, "turnin")
            if at then
                y, l = addLine(y, ind, at, FONT_TEXT, C.loc.color, { flat = true })
                l.kind, l.advice = "turnin", advice
            end
            for _, q in ipairs(advice.quests) do
                y, l = addLine(y, ind, q.title, FONT_TEXT, C.text, { icon = C.check, iconSize = 11, iconColor = C.done })
                l.kind, l.advice = "turnin", advice
            end
            y, l = addLine(y, ind, table.concat(advice.reasons, "  ·  "), FONT_TEXT, C.dim)
            l.kind, l.advice = "turnin", advice
            if #advice.next > 0 then
                local n = {}
                for i = 1, math.min(3, #advice.next) do
                    n[i] = field(QDB.Quest, advice.next[i], "name") or ("#" .. advice.next[i])
                end
                if #advice.next > 3 then n[#n + 1] = "..." end
                y, l = addLine(y, ind, L.QT_TURNIN_NEXT:format(table.concat(n, ", ")), FONT_TEXT, C.purple,
                    { icon = C.arrow, iconSize = 9, iconColor = C.purple })
                l.kind, l.advice = "turnin", advice
            end
            y = C.cardEnd(math.max(y, top + FACE_SIZE + C.LINE_GAP), C.done)
        end
        return true
    end
    -- Inside a dungeon, what is easy to miss (including WWT wishlist drops from bosses here).
    R.missable = function()
        local wishedDrops = (here.dungeon and s.wwtIntegration ~= false and C.wwtWishlistForDungeon)
            and C.wwtWishlistForDungeon() or {}
        local missable = #checklist.have + #checklist.inside + #checklist.drops + #wishedDrops
        if missable == 0 then return false end
        y, closed = addSection(y, "missable", L.QT_MISSABLE, missable)
        if not closed then
            local function row(text, color, entry)
                local l
                y, l = addLine(y, 0, text, FONT_TEXT, color, { icon = C.dot, iconSize = 5, iconColor = color })
                l.kind, l.questID, l.title = "avail", entry.id, entry.name
            end
            y = C.blockBegin(y)
            for _, w in ipairs(wishedDrops) do
                local l
                y, l = addLine(y, 0, L.QT_WWT_WISH:format(w.name, w.bossName or "?"), FONT_TEXT, C.accent,
                    { icon = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_1", iconSize = 11 })
                l.kind, l.wwtWish = "wwt_wish", w
            end
            for _, r in ipairs(checklist.have) do row(L.QT_HAVE_ITEM:format(r.item[2] or "?", r.name), C.warn, r) end
            for _, r in ipairs(checklist.inside) do
                row(L.QT_TAKE_INSIDE:format(r.name, journalText(r.id, r.entry, "pickup") or "?"), C.accent, r)
            end
            for _, r in ipairs(checklist.drops) do row(L.QT_LOOT:format(journalItem(r.item) or "?", r.name), C.text, r) end
            y = C.blockEnd(y)
        end
        return true
    end

    for _, e in ipairs(tracked) do
        e.later = not e.complete and tooHard(e.info.level or e.info.difficultyLevel, level) or false
        e.timed = C.hasTimer(e.id)
        e.dist = C.questDistance(e.id, e.complete and "turnin" or "objective", pos)
        local fa = e.complete and finisherAreas(e.id)
        local z = fa and next(fa) or questZone(e.id)
        e.where = z and areaName(z) or nil
    end
    table.sort(tracked, function(a, b)
        if a.timed ~= b.timed then return a.timed end
        if a.timed and b.timed then
            local ta, tb = C.timeLeft(a.id) or 1e9, C.timeLeft(b.id) or 1e9
            if ta ~= tb then return ta < tb end
        end
        local da, db = a.dist or 1e9, b.dist or 1e9
        if da ~= db then return da < db end
        return (a.info.title or "") < (b.info.title or "")
    end)

    -- Dungeon quests and the quests leading to them: under the dungeon's name (an option; not inside that dungeon,
    -- where the header already names it).
    -- Only dungeons the player is in the level range of. With the Dungeon Journal: its ranges, and also the quests
    -- still to be taken; without it, the quests in the log whose dungeon quest is neither grey nor too hard.
    local groups, byDungeon = {}, {}
    local plan = s.groupDungeons ~= false and C.dungeonPlan(level) or nil
    local function groupOf(key, label, sectionKey)
        local g = byDungeon[key]
        if not g then
            g = { key = sectionKey, label = label, list = {}, avail = {} }
            byDungeon[key] = g
            groups[#groups + 1] = g
        end
        return g
    end
    if plan then
        for _, key in ipairs(plan.order) do
            local pg = plan.groups[key]
            if #pg.avail > 0 then
                groupOf(key, ("%s  %d-%d"):format(pg.label, pg.lo, pg.hi), "dungeon:" .. key).avail = pg.avail
            end
        end
    end
    local function inRangeFallback(area, id)
        local ql = field(QDB.Quest, id, "questLevel")
        local dq = id
        for _ = 1, 15 do
            local z = field(QDB.Quest, dq, "zoneOrSort")
            if type(z) == "number" and z > 0 and canon(z) == area then break end
            dq = field(QDB.Quest, dq, "nextQuestInChain")
            if type(dq) ~= "number" or dq <= 0 then break end
            ql = field(QDB.Quest, dq, "questLevel") or ql
        end
        if type(ql) ~= "number" then return false end
        local green = ns.QuestTrivialRange()
        return not tooHard(ql, level) and level - ql <= green
    end
    local function pullDungeon(list)
        if s.groupDungeons == false then return list end
        local keep = {}
        for _, e in ipairs(list) do
            local g
            if plan then
                local key = plan.owner[e.id]
                local pg = key and plan.groups[key]
                if pg then
                    g = groupOf(key, ("%s  %d-%d"):format(pg.label, pg.lo, pg.hi), "dungeon:" .. key)
                end
            else
                local area = C.questDungeon(e.id)
                if area and not (here.dungeon and here.area == area) and inRangeFallback(area, e.id) then
                    g = groupOf(area, areaName(area) or "?", "dungeon:" .. area)
                end
            end
            if g then g.list[#g.list + 1] = e else keep[#keep + 1] = e end
        end
        return keep
    end
    -- Weeklies in the log: pinned in their own section at the top instead of where they would be.
    local weeklyLog = {}
    if not (s.sectionHidden or {}).weekly then
        for _, e in ipairs(all) do
            if C.isWeekly(e.id, e.info.title) then
                C.weeklyRoutes(e)
                e.later = false
                e.timed = C.hasTimer(e.id)
                e.dist = e.dist or C.questDistance(e.id, e.complete and "turnin" or "objective", pos)
                weeklyLog[#weeklyLog + 1] = e
            end
        end
        if #weeklyLog > 0 then
            local function unpin(list)
                local keep = {}
                for _, e in ipairs(list) do
                    if not C.isWeekly(e.id, e.info.title) then keep[#keep + 1] = e end
                end
                return keep
            end
            mine, tracked = unpin(mine), unpin(tracked)
        end
    else
        weeklyNote = nil
    end
    -- Important quests in the log (Tier 0.5, attunements, the Sleeping Bag): pinned in their own section, shown only
    -- while there are some.
    local importantLog = {}
    if not (s.sectionHidden or {}).important then
        local pinned = {}
        for _, e in ipairs(all) do
            if not pinned[e.id] and not e.away and not C.isWeekly(e.id, e.info.title) and C.isImportant(e.id) then
                pinned[e.id] = true
                e.later = false
                e.timed = C.hasTimer(e.id)
                e.dist = e.dist or C.questDistance(e.id, e.complete and "turnin" or "objective", pos)
                importantLog[#importantLog + 1] = e
            end
        end
        if #importantLog > 0 then
            local function unpin(list)
                local keep = {}
                for _, e in ipairs(list) do
                    if not pinned[e.id] then keep[#keep + 1] = e end
                end
                return keep
            end
            mine, tracked = unpin(mine), unpin(tracked)
        end
    end
    -- What the party here shares stays where it belongs: a line on the quest a member lacks (click: share it), and
    -- under the quests here the ones only a member has.
    local offers = {}
    if near[1] and not C.demo then
        offers = ns.Together.Offers(near, function(id) return here.area ~= nil and questZone(id) == here.area end)
        for _, sh in ipairs(ns.Together.Shares(mine, near)) do sh.entry.share = sh.names end
    end
    local hereList = here.dungeon and mine or pullDungeon(mine)
    tracked = pullDungeon(tracked)
    -- Inside a dungeon only what can be done here: quests of the open world and of other dungeons are left out
    -- (a timed quest stays, so its clock is still seen). Quests of this dungeon are in hereList already.
    if here.dungeon then
        local keep = {}
        for _, e in ipairs(tracked) do
            if e.timed then keep[#keep + 1] = e end
        end
        tracked = keep
        wipe(groups)
    end

    -- The quest items of quests not drawn (a folded or hidden section): still offered on the big button.
    local function offerItems(list)
        for _, e in ipairs(list) do
            local item = questItem(e.id, e.complete)
            if item then wants[#wants + 1] = { questID = e.id, item = item, header = e.header, isOnMap = e.info and e.info.isOnMap } end
        end
    end
    local function questSection(key, label, list)
        y, closed = addSection(y, key, label, #list)
        if not closed then
            local gap = C.poi and C.lay.questGap or 5
            for i, e in ipairs(list) do y = addLogQuest(y, e) + (i < #list and gap or 0) end
        else
            offerItems(list)
        end
    end

    -- A quest still to be taken: "!", or a portal when picked up inside the dungeon; a second line for a chain step
    -- (the dungeon quest it opens) or a drop (what to loot).
    local function drawTake(r)
        local l
        local color = r.level and { difficultyRGB(r.level) } or C.text
        y = C.blockBegin(y)
        y, l = addLine(y, 0, r.name, FONT_TEXT, color, {
            icon = r.inside and C.portal or C.avail, iconSize = 13,
            right = r.level and tostring(r.level) or nil })
        l.kind, l.questID, l.title, l.take = "avail", r.id, r.name, r
        local at = C.loc and C.loc.all and not r.inside and C.locText(r.id, "giver")
        if at then
            y, l = addLine(y, C.markW, at, FONT_TEXT, C.loc.color, { icon = C.arrow, iconSize = 9,
                iconColor = C.loc.color })
            l.kind, l.questID, l.title, l.take = "avail", r.id, r.name, r
        end
        local sub = (r.leads and L.QT_LEADS_TO:format(r.leads)) or r.loot
        if sub then
            y, l = addLine(y, C.markW, sub, FONT_TEXT, C.dim, { icon = C.arrow, iconSize = 9, iconColor = C.dim })
            l.kind, l.questID, l.title, l.take = "avail", r.id, r.name, r
        end
        y = C.blockEnd(y)
    end

    -- Inside a dungeon: the section is named after it, and under its quests in the log come the ones to be taken
    -- here (from a giver inside, or an item that drops here).
    local takeHere = {}
    if here.dungeon and not (s.sectionHidden or {}).log then
        for _, r in ipairs(checklist.inside) do
            takeHere[#takeHere + 1] = { id = r.id, name = r.name, level = r.entry.q.level, inside = true,
                dungeon = r.entry.dungeon, here = true }
        end
        for _, r in ipairs(checklist.drops) do
            takeHere[#takeHere + 1] = { id = r.id, name = r.name, level = r.entry.q.level, inside = true,
                dungeon = r.entry.dungeon, here = true, loot = journalItem(r.item) }
        end
        checklist = { have = checklist.have, inside = {}, drops = {} }
    end

    -- Weekly quests: the ones in the log, then the watched one still to be taken (click: to its giver) or done
    -- this week (with the time to the reset).
    -- Weekly: a card of its own at the top - the quest's name with a gold meter of the items got (its track the
    -- same gold, lighter), each item with the dungeon it drops in (click: the entrance on the map), the turn-in once
    -- complete; not in the log, where to take it or when it can be taken again.
    R.weekly = function()
        local count = #weeklyLog + (weeklyNote and 1 or 0)
        if count == 0 then
            C.armWeeklyTick(nil)
            return false
        end
        local top = y
        local IN = C.poi and C.POI_W or 8
        local s = settings()
        -- Done this week and the player asked not to see it: nothing until the reset (the tick redraws then).
        if s.weeklyHideDone and #weeklyLog == 0 and weeklyNote and weeklyNote.done then
            C.armWeeklyTick(C.weeklyResetSeconds())
            return false
        end
        if C.renderedSections then C.renderedSections[#C.renderedSections + 1] = "weekly" end
        -- Head: the label, folds on click, and the weekly reset countdown on the right.
        local l
        local resetSec = C.weeklyResetSeconds()
        local weeklyDone = #weeklyLog == 0 and weeklyNote and weeklyNote.done and true or false
        -- Done this week: folds by itself once (a click still opens it), and opens again after the reset.
        if weeklyDone then
            if s.weeklyFoldedFor ~= s.weeklyDoneUntil then
                s.weeklyFoldedFor = s.weeklyDoneUntil
                s.closed.weekly = true
            end
        elseif s.weeklyFoldedFor then
            s.weeklyFoldedFor = nil
            s.closed.weekly = nil
        end
        local closed = s.closed.weekly
        local short = C.weeklyShortTime(resetSec)
        -- The Classic look draws it as one of the game's section headers, with no box under it.
        local native = C.sectionArt ~= nil
        y, l = addLine(y + 5, (native or C.sectionPlate) and 0 or IN, weeklyDone and L.QT_WEEKLY_HEAD_DONE or L.QT_WEEKLY_HEAD,
            FONT_TEXT, native and C.accent or C.dim, {
            icon = (not native) and C.arrow or nil, iconSize = 10, iconColor = C.accent,
            rotate = closed and 0 or -math.pi / 2,
            right = (weeklyDone and short) and L.QT_WEEKLY_AGAIN:format(short) or short,
            rightColor = C.weeklyTimerColor(resetSec, weeklyDone), rightPad = (native and 0) or (C.sectionPlate and 6) or IN,
            rule = native or C.sectionPlate ~= nil,
            button = native and ("ui-questtrackerbutton-secondary-" .. (closed and "expand" or "collapse")) or nil })
        l.section = "weekly"
        l.weeklyDone = weeklyDone or nil
        C.armWeeklyTick(resetSec)
        if not closed then y = C.blockBegin(y) end
        if closed then
            offerItems(weeklyLog)
        else
            for i, e in ipairs(weeklyLog) do
                if i > 1 then y = y + 4 end
                local title = (e.info.title or ("#" .. e.id)):gsub("^In Demand %- ", "")
                local done, total = 0, 0
                local objs = C_QuestLog.GetQuestObjectives(e.id) or {}
                for _, obj in ipairs(objs) do
                    if obj.text and obj.text ~= "" then
                        total = total + 1
                        if obj.finished then done = done + 1 end
                    end
                end
                y, l = addLine(y + 1, IN, title, FONT_TITLE, e.complete and C.done or C.title, {
                    bar = total > 0 and (e.complete and 1 or done / total) or nil, barH = 4,
                    barColor = e.complete and C.done or C.accent,
                    barTrack = e.complete and { C.done[1], C.done[2], C.done[3], 0.2 }
                        or { C.accent[1], C.accent[2], C.accent[3], 0.2 } })
                l.kind, l.questID, l.title, l.head = "quest", e.id, e.info.title, true
                l.padStart = true
                y = y + 5
                if e.complete then
                    local by = field(QDB.Quest, e.id, "finishedBy")
                    local who = type(by) == "table" and names(QDB.Npc, by[1]) or ""
                    y, l = addLine(y, IN, L.QT_WEEKLY_TURNIN:format(who ~= "" and who or "Pix Xizzix"), FONT_TEXT,
                        C.text, { icon = C.check, iconSize = 12 })
                    l.kind, l.questID, l.title = "quest", e.id, e.info.title
                else
                    local oi, texts = 0, {}
                    for _, obj in ipairs(objs) do
                        if obj.text and obj.text ~= "" then texts[#texts + 1] = obj.text end
                    end
                    local routeOf = C.weeklyAssign(e.id, texts)
                    for _, obj in ipairs(objs) do
                        if obj.text and obj.text ~= "" then
                            oi = oi + 1
                            local item = obj.text:gsub(":%s*%d+%s*/%s*%d+%s*$", "")
                            local route = routeOf[oi]
                            if obj.finished then
                                y, l = addLine(y + 2, IN + 4, item, FONT_TEXT, C.dim, { icon = C.check, iconSize = 12 })
                                l.kind, l.questID, l.title = "quest", e.id, e.info.title
                            else
                                -- The dungeon in its own dim column on the right, so the items line up.
                                y, l = addLine(y + 2, IN + 4, item, FONT_TEXT, C.text, {
                                    icon = route and C.portal or C.dot, iconSize = route and 12 or 5,
                                    iconColor = route and { 1, 1, 1 } or C.accent,
                                    right = route and route.dungeon or nil, rightColor = C.dim, rightPad = IN })
                                if route then
                                    l.kind, l.route, l.questID = "route", route, e.id
                                else
                                    l.kind, l.questID, l.title = "quest", e.id, e.info.title
                                end
                            end
                        end
                    end
                end
            end
            local w = weeklyNote
            if w then
                if #weeklyLog > 0 then y = y + 4 end
                y, l = addLine(y + 1, IN, w.name, FONT_TITLE, w.done and C.dim or C.title)
                l.kind, l.questID, l.title = "avail", w.id, w.name
                if w.done then
                    y, l = addLine(y, IN, L.QT_WEEKLY_AGAIN:format(w.resetIn or "?"), FONT_TEXT, C.dim,
                        { icon = C.check, iconSize = 12 })
                    l.kind, l.questID, l.title = "avail", w.id, w.name
                else
                    local take = { id = w.id, name = w.name, level = C.WEEKLY_LEVEL }
                    l.take = take
                    y, l = addLine(y, IN, L.QT_WEEKLY_FROM:format(w.giver), FONT_TEXT, C.text,
                        { icon = C.avail, iconSize = 13 })
                    l.kind, l.questID, l.title, l.take = "avail", w.id, w.name, take
                end
            end
        end
        if C.cardAll or C.sectionArt then
            if C.weeklyCard then C.weeklyCard:Hide() end
            y = C.blockEnd(y)
            return true
        end
        y = y + 6
        -- The card behind the lines: a faint gold wash, a gold strip on the left, a thin gold border.
        local card = C.weeklyCard
        if not card then
            card = CreateFrame("Frame", nil, C.content, BackdropTemplateMixin and "BackdropTemplate" or nil)
            card.strip = card:CreateTexture(nil, "BORDER")
            card.strip:SetPoint("TOPLEFT", 1, -1)
            card.strip:SetPoint("BOTTOMLEFT", 1, 1)
            card.strip:SetWidth(2)
            C.weeklyCard = card
        end
        local a = C.accent
        card:SetFrameLevel(math.max(0, C.content:GetFrameLevel()))
        if card.SetBackdrop then
            card:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
            card:SetBackdropColor(a[1], a[2], a[3], 0.06)
            card:SetBackdropBorderColor(a[1], a[2], a[3], 0.3)
        end
        card.strip:SetColorTexture(a[1], a[2], a[3], 0.9)
        card:ClearAllPoints()
        card:SetPoint("TOPLEFT", C.content, "TOPLEFT", 0, -top)
        card:SetSize(C.WIDTH - 2 * C.PAD, y - top)
        card:Show()
        return true
    end
    -- A quest waiting in the bags (an item that starts it): a greyed entry with the item to click.
    local starters = C.bagStarters and C.bagStarters() or {}
    local function starterText(r)
        return L.QT_HAVE_ITEM:format(C.itemNameOf(r.itemID) or ("#" .. r.itemID), r.name)
    end
    if s.reminders and not (C.onTaxi and C.onTaxi()) then
        for _, r in ipairs(starters) do
            if not toldStarter[r.itemID] then
                toldStarter[r.itemID] = true
                showAlert(starterText(r), r.icon)
                -- (the alert's icon uses the item, as "use it here" does)
                if C.alertFrame and C.ensureAlertBtn then
                    C.alertFrame.useItemID = r.itemID
                    local b = C.ensureAlertBtn()
                    if b then C.syncAlertBtn(b) end
                end
                break -- (one alert at a time)
            end
        end
    end
    local function drawStarter(r)
        local l
        y = C.blockBegin(y)
        local top = y
        y, l = addLine(y, ITEM_SIZE + 3, r.name, FONT_TITLE, C.dim)
        l.kind, l.questID, l.title = "avail", r.questID, r.name
        wants[#wants + 1] = { questID = r.questID, line = l, starter = true,
            item = { itemID = r.itemID, tex = r.icon } }
        y, l = addLine(y, ITEM_SIZE + 3, starterText(r), FONT_TEXT, C.dim)
        l.kind, l.questID, l.title = "avail", r.questID, r.name
        y = C.blockEnd(math.max(y, top + ITEM_SIZE + C.LINE_GAP))
    end
    R.log = function()
        -- Nothing here to show: no header with a zero.
        local count = #hereList + #takeHere + #starters + #offers
        if count == 0 then return false end
        local label = here.dungeon and (C.currentJournalDungeon() or areaName(here.area)) or L.QT_IN_LOG
        y, closed = addSection(y, "log", label, count)
        if closed then
            offerItems(hereList)
        else
            for i, e in ipairs(hereList) do
                y = addLogQuest(y, e) + ((i < #hereList or #takeHere > 0) and C.lay.questGap or 0)
            end
            for _, r in ipairs(takeHere) do drawTake(r) end
            for _, r in ipairs(starters) do drawStarter(r) end
            -- (a quest only a member has: click to see where to take it)
            for _, o in ipairs(offers) do
                local name = field(QDB.Quest, o.id, "name") or ("#" .. o.id)
                drawTake({ id = o.id, name = name, level = field(QDB.Quest, o.id, "questLevel"),
                    loot = L.QT_TOGETHER_THEIRS:format(table.concat(o.names, ", ")) })
            end
        end
        return true
    end
    -- On the way (Route.lua): quests to take whose giver is close to the route through the quests here, so nothing
    -- needs a trip back. "!" lines like the dungeons' quests to take (click: waypoint to that giver, right-click:
    -- the quest's details).
    R.pickup = function()
        if not (ns.Route and s.routeOrder ~= false and s.routePickups ~= false) or here.inInstance or C.demo then
            return false
        end
        local list = ns.Route.Pickups(pos, UnitLevel("player") or 1)
        if #list == 0 then return false end
        y, closed = addSection(y, "pickup", L.QT_SEC_PICKUP, #list)
        if closed then return true end
        for _, r in ipairs(list) do
            local l
            y = C.blockBegin(y)
            y, l = addLine(y, 0, r.name, FONT_TEXT, r.level and { difficultyRGB(r.level) } or C.text, {
                icon = C.avail, iconSize = 13, right = r.level and tostring(r.level) or nil })
            l.kind, l.questID, l.title, l.take = "avail", r.id, r.name, r
            local sub = L.QT_PICKUP_SUB:format(r.giver, math.floor(r.detour + 0.5))
            if r.shared and r.with then
                -- (the same mobs as a quest of the route: both done in one go)
                local w = field(QDB.Quest, r.with, "name")
                sub = sub .. "  ·  " .. L.QT_PICKUP_SHARED:format(w or ("#" .. r.with))
            elseif r.fits then
                sub = sub .. "  ·  " .. L.QT_PICKUP_FITS
            end
            -- (the step numbers are on the quests here: not while that section is folded or hidden)
            local logShown = not ((s.sectionHidden or {}).log or (s.closed or {}).log)
            if r.step and logShown then sub = sub .. "  ·  " .. L.QT_PICKUP_BEFORE:format(r.step) end
            y, l = addLine(y, C.markW, sub, FONT_TEXT, C.dim, { icon = C.arrow, iconSize = 9, iconColor = C.dim })
            l.kind, l.questID, l.title, l.take = "avail", r.id, r.name, r
            y = C.blockEnd(y)
        end
        return true
    end
    -- Where next (Next.lua): the zone runs dry - the zones with the most quests to take for this level, each with
    -- where to start (click: waypoint there; /qb where shows it any time for a while).
    R.next = function()
        if not ns.Next or s.whereNext == false or here.inInstance or C.demo then return false end
        local lv = UnitLevel("player") or 1
        local forced = GetTime() < (ns.Next.forcedUntil or 0)
        -- (work still here or in the log: not even worked out)
        if not forced and ns.Next.Busy(mine, everything, lv) then return false end
        local list, hereCount = ns.Next.List(pos, lv)
        if #list == 0 then return false end
        if not forced and hereCount >= 2 then return false end
        y, closed = addSection(y, "next", L.QT_SEC_NEXT, #list)
        if closed then return true end
        for _, z in ipairs(list) do
            local l
            y = C.blockBegin(y)
            y, l = addLine(y, 0, z.name, FONT_TITLE, C.questTitle,
                { icon = C.mapIcon, iconSize = 13, right = L.QT_NEXT_COUNT:format(z.count) })
            l.kind, l.nextZone = "next", z
            local sub = L.QT_NEXT_START:format(z.hub.label)
            if z.seconds then sub = sub .. "  ·  " .. L.QT_NEXT_TIME:format(math.max(1, math.floor(z.seconds / 60 + 0.5))) end
            if z.other then sub = sub .. "  ·  " .. L.QT_NEXT_OTHER end
            y, l = addLine(y, C.markW, sub, FONT_TEXT, C.dim, { icon = C.arrow, iconSize = 9, iconColor = C.dim })
            l.kind, l.nextZone = "next", z
            y = C.blockEnd(y)
        end
        return true
    end
    -- One section per dungeon: its quests in the log, then the ones still to be taken ("!", a portal when picked
    -- up inside the dungeon; click: where to get it).
    R.dungeons = function()
        if #groups == 0 then return false end
        -- Several dungeons: one header over all of them, folding the whole list at once.
        if #groups > 1 then
            local total = 0
            for _, g in ipairs(groups) do total = total + #g.list + #g.avail end
            y, closed = addSection(y, "dungeons", L.QT_SEC_DUNGEONS, total)
            if closed then
                for _, g in ipairs(groups) do offerItems(g.list) end
                return true
            end
        end
        for i, g in ipairs(groups) do
            if i > 1 then y = y + (C.lay.sectionGap or 4) end
            y, closed = addSection(y, g.key, g.label, #g.list + #g.avail)
            if closed then
                offerItems(g.list)
            else
                for j, e in ipairs(g.list) do y = addLogQuest(y, e) + ((j < #g.list or #g.avail > 0) and C.lay.questGap or 0) end
                for _, r in ipairs(g.avail) do drawTake(r) end
            end
        end
        return true
    end
    R.important = function()
        if #importantLog == 0 then return false end
        questSection("important", L.QT_IMPORTANT, importantLog)
        return true
    end
    R.tracked = function()
        if #tracked == 0 then return false end
        questSection("tracked", L.QT_TRACKED, tracked)
        return true
    end
    -- Quests of somewhere else that need something sold here.
    R.shop = function()
        if #others == 0 then return false end
        y, closed = addSection(y, "shop", L.QT_SHOP, #others)
        if not closed then
            for i, e in ipairs(others) do
                local level = e.info.level or e.info.difficultyLevel
                local l
                y = C.cardBegin(y, { difficultyRGB(level) })
                y, l = addLine(y, 0, e.info.title or ("#" .. e.id), FONT_TITLE, C.questTitle,
                    { chip = tostring(level or "?"), chipColor = { difficultyRGB(level) }, abandon = true })
                l.kind, l.questID, l.title = "quest", e.id, e.info.title
                local ind = C.OBJ_INDENT
                local z = questZone(e.id)
                if z and not C.noQuestZone then
                    y, l = addLine(y, ind, L.QT_QUEST_IN:format(areaName(z)), FONT_TEXT, C.dim, { flat = true })
                end
                for _, b in ipairs(e.buys) do
                    y, l = addLine(y, ind, buyText(b), FONT_TEXT, C.shop, { icon = C.coin, iconSize = 11 })
                    l.kind, l.questID, l.title, l.buy = "buy", e.id, e.info.title, b
                end
                y = C.cardEnd(y)
                if i < #others then y = y + C.lay.questGap end
            end
        end
        return true
    end

    -- (quest pop-ups first of all, Extras.lua)
    if C.drawPopups then y = C.drawPopups(y) end
    -- The sections in the player's order; hidden ones are left out (their quest items still offered).
    local hidden = s.sectionHidden or {}
    if C.perfOn then C.perfMark("prepare") end
    for _, key in ipairs(C.sectionOrder()) do
        if hidden[key] then
            if key == "log" then
                offerItems(hereList)
            elseif key == "tracked" then
                offerItems(tracked)
            elseif key == "dungeons" then
                for _, g in ipairs(groups) do offerItems(g.list) end
            end
        elseif R[key] then
            local start = y
            -- (the game's header art reaches below the title bar and above a section's label: room for both)
            if y > 0 then y = y + (C.lay.sectionGap or 4) elseif C.sectionArt or C.cardAll then y = 7 end
            if not R[key]() then y = start end
            if C.perfOn then C.perfMark(key) end
        end
    end

    -- The rest of what the game's tracker shows: achievements, recipes...
    if C.drawExtras then y = C.drawExtras(y) end

    if y == 0 then
        -- Empty zone / no visible quests: keep the body open with a clear message so the tracker
        -- never looks collapsed and the bottom-right resize handle stays clear of the header.
        y = 8
        local mainMsg = #everything == 0 and L.QT_EMPTY_LOG or L.QT_EMPTY_ZONE:format(areaName(here.area))
        local subMsg = #everything == 0 and L.QT_EMPTY_HINT_LOG or L.QT_EMPTY_HINT_OTHER:format(#everything)
        y = addLine(y, 0, mainMsg, FONT_TITLE, C.text, { flat = true, center = true })
        y = y + 3
        y = addLine(y, 0, subMsg, FONT_TEXT, C.dim, { flat = true, center = true })
        y = math.max(y + 8, 52)
    end

    -- The way back for hidden quests.
    if #gone > 0 then
        local l
        y, l = addLine(y + 4, 0, L.QT_HIDDEN:format(#gone), FONT_TEXT, C.dim, { flat = true, center = true })
        l.kind, l.hiddenList = "hidden", gone
    end

    C.finishRenderBody(y, fold)
    C.armTimerTick()
    if C.perfOn then C.perfMark("finish") end
end

-- One pass over the tracker. The steps after the drawing belong to other files (QuestMenu, Extras, GameHelpers).
function C.renderBody()
    C.needsMoney = nil -- (set again by a line that asks for money)
    drawBody()
    C.hideWhenAsked()
    C.dodgeKept()
    C.placeStands()
end

