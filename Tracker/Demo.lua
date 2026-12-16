-- Quest Tracker Pro, tracker: /qtp test: a showcase of every kind of line and notification with made-up quests.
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
local readLog, setBlizzardMuted, settings, shopReminders, syncItems, toast = S.readLog, S.setBlizzardMuted, S.settings, S.shopReminders, S.syncItems, S.toast
local tooHard, updateScrollBar, wants = S.tooHard, S.updateScrollBar, S.wants

-- /qtp test: a showcase of every kind of line with made-up quests (for screenshots), instead of the real log.
-- The lines carry no quest IDs: hovering and clicking them does nothing (section headers still fold).
local function renderDemo(s, fold)
    C.head.text:SetText("Tanaris")
    C.layoutHeader(17)
    if s.collapsed then
        -- (no pace strip while folded, as in the real tracker)
        C.footH = 0
        if C.foot then C.foot:Hide() end
        if fold and fold.kind == "tracker" and (fold.fromH or C.HEADER_H) > C.HEADER_H + 1 then
            C.animateTrackerFold(true, fold.fromH, C.HEADER_H, fold.fromRot or (-math.pi / 2), 0)
        else
            C.scroll:Hide()
            updateScrollBar()
            C.frame:SetHeight(C.HEADER_H)
            syncItems()
        end
        return
    end
    C.scroll:Show()
    local y, closed, l = C.sectionArt and 7 or 0, nil, nil
    local function section(key, label, count)
        y = C.cardEnd(y)
        if y > (C.sectionArt and 7 or 0) then y = y + (C.lay.sectionGap or 4) end
        y, closed = addSection(y, "demo:" .. key, label, count)
        return not closed
    end
    -- Each quest on its card: a new quest closes the one before (4 apart), as the real tracker draws them.
    local function quest(title, level, o, color)
        o = o or {}
        o.chip, o.chipColor, o.abandon = tostring(level), { difficultyRGB(level) }, true
        if C.cardTop then y = C.cardEnd(y) + C.lay.questGap end
        y = C.cardBegin(y, o.chipColor)
        local top = y
        if C.poi then
            if not o.item then o.poi = color == C.done and "turnin" or "progress" end
            color = nil
        end
        y, l = addLine(y, o.item and (ITEM_SIZE + 3) or 0, title, FONT_TITLE, color or C.questTitle, o)
        if o.item then
            wants[#wants + 1] = { questID = -1, item = o.item, line = l }
            y = math.max(y, top + ITEM_SIZE + C.LINE_GAP)
        end
    end
    local function sub(text, color, o)
        y = addLine(y, C.OBJ_INDENT, text, FONT_TEXT, color, o)
    end
    local function obj(text, frac, need)
        local t, o = C.splitCount(text, C.objectiveOpts(frac, need))
        sub(t, C.objective, o)
    end

    if section("turnin", L.QT_TURNIN, 2) then
        -- As R.turnin draws it: a card with the NPC's face, its quests (a check each), why, and what comes next.
        y = C.cardBegin(y, C.done)
        local top, ind = y, FACE_SIZE + 7
        y, l = addLine(y, 0, "Yeh'kinya", FONT_TITLE, C.done, { npc = 8579 })
        local nameH = math.ceil(l.text:GetStringHeight())
        l:SetHeight(nameH)
        y = top + nameH + C.LINE_GAP + 1
        y = addLine(y, ind, "Screecher Spirits", FONT_TEXT, C.text, { icon = C.check, iconSize = 11, iconColor = C.done })
        y = addLine(y, ind, "The Prophecy of Mosh'aru", FONT_TEXT, C.text, { icon = C.check, iconSize = 11, iconColor = C.done })
        y = addLine(y, ind, "Opens 2 new quests nearby", FONT_TEXT, C.dim)
        y = addLine(y, ind, L.QT_TURNIN_NEXT:format("The Ancient Egg"), FONT_TEXT, C.purple,
            { icon = C.arrow, iconSize = 9, iconColor = C.purple })
        y = C.cardEnd(math.max(y, top + FACE_SIZE + C.LINE_GAP), C.done)
    end
    if section("log", L.QT_IN_LOG, 4) then
        quest("Screecher Spirits", 45, { item = { itemID = 10699, tex = "Interface\\Icons\\INV_Misc_Herb_07" },
            right = L.QT_USE_NOW, rightColor = C.done })
        obj("Screecher spirits collected: 1/3", 1 / 3, 3)
        sub("Starving Blisterpaw  |cff8f949e(Use the bramble on a dead one)|r", C.info,
            { icon = C.arrow, iconSize = 9, iconColor = C.info })
        quest("Wastewander Justice", 44)
        local doneText, doneOpts = C.splitCount("Wastewander Bandit slain: 10/10", { icon = C.check,
            iconAtlas = C.checkAtlas, strike = C.doneStrike }, true)
        sub(doneText, C.dim, doneOpts)
        obj("Wastewander Thief slain: 6/10", 0.6, 10)
        obj("Wastewander Assassin slain: 2/6", 2 / 6, 6)
        quest("Water Pouch Bounty", 43)
        obj("Wastewander Water Pouch: 3/5  |cff8f949e32%|r", 0.6)
        sub("Buy: Refreshing Spring Water - Innkeeper Fizzgrimble", C.shop, { icon = C.coin, iconSize = 11 })
        quest("The Thirsty Goblin", 47, nil, C.done)
        if C.loc then sub("Tanaris  52, 28  340 yd", C.loc.color) end
        sub(L.QT_COMPLETE .. "  |cff8f949eMarin Noggenfogger|r", C.poi and C.dim or C.done,
            C.poi and { markW = 8 } or { icon = C.check })
        y = C.cardEnd(y, C.done)
    end
    if section("dungeon", "Zul'Farrak  44-54", 3) then
        quest("Divino-matic Rod", 47, { right = "|T" .. C.partyIcon .. ":12:12|t|cff6be0803/3|r" })
        obj("Divino-matic Rod: 0/1", nil)
        sub("Sergeant Bly |cff6be080done|r  Kaelia 0/1", C.dim, { icon = C.partyIcon, iconSize = 11 })
        y = C.cardEnd(y) + C.lay.questGap
        y = C.blockBegin(y)
        y = addLine(y, 0, "Gahz'rilla", FONT_TEXT, { difficultyRGB(50) }, { icon = C.avail, iconSize = 13, right = "50" })
        y = addLine(y, C.markW, L.QT_LEADS_TO:format("Gahz'rilla"), FONT_TEXT, C.dim,
            { icon = C.arrow, iconSize = 9, iconColor = C.dim })
        y = C.blockEnd(y)
        y = C.blockBegin(y)
        y = addLine(y, 0, "Troll Temper", FONT_TEXT, { difficultyRGB(46) }, { icon = C.portal, iconSize = 13, right = "46" })
        y = C.blockEnd(y)
    end
    if section("pickup", L.QT_SEC_PICKUP, 1) then
        y = C.blockBegin(y)
        y = addLine(y, 0, "Thirst Unending", FONT_TEXT, { difficultyRGB(45) }, { icon = C.avail, iconSize = 13, right = "45" })
        y = addLine(y, C.markW, L.QT_PICKUP_SUB:format("Tran'rek", 60), FONT_TEXT, C.dim,
            { icon = C.arrow, iconSize = 9, iconColor = C.dim })
        y = C.blockEnd(y)
    end
    if section("shop", L.QT_SHOP, 1) then
        quest("Ice Cold in Stranglethorn", 40)
        sub(L.QT_QUEST_IN:format("Stranglethorn Vale"), C.dim)
        sub("Buy: Ice Cold Milk - Innkeeper Fizzgrimble", C.shop, { icon = C.coin, iconSize = 11 })
    end
    y = C.cardEnd(y)

    C.finishRenderBody(y, fold)
end

C.renderDemo = renderDemo

-- /qtp test: on - the showcase above and sample notifications; again - back to the real quests.
function C.toggleDemo()
    C.demo = not C.demo
    ns.say(L.QT_TITLE .. " - " .. (C.demo and L.QT_DEMO_ON or L.QT_DEMO_OFF))
    if C.demo and C.testNotifications then C.testNotifications() end
    C.queueRender(true)
end
