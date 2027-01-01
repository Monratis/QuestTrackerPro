-- Quest Tracker Pro, tracker: Who Won That bridge, the public QuestTrackerProAPI.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, areaName, canTake, dbError, done, dungeonChecklist = S.QDB, S.areaName, S.canTake, S.dbError, S.done, S.dungeonChecklist
local field, finisherAreas, getIcon, here, itemLabel, journal = S.field, S.finisherAreas, S.getIcon, S.here, S.itemLabel, S.journal
local journalQuest, journalStartPoint, journalText, journalWaypoint, loadZones, logQuestHere = S.journalQuest, S.journalStartPoint, S.journalText, S.journalWaypoint, S.loadZones, S.logQuestHere
local objectiveDone, onQuest, questieHidden, readHere, readLog, settings = S.objectiveDone, S.onQuest, S.questieHidden, S.readHere, S.readLog, S.settings
local showAlert, showDetails, toast, zone = S.showAlert, S.showDetails, S.toast, S.zone

---------------------------------------------------------------------------
-- Who Won That bridge & public QuestTrackerProAPI
---------------------------------------------------------------------------

function C.setupWWTBridge()
    local hookedWWT = false
    local wishCacheKey, wishCacheList, wishCacheByNpc, wishHasPlaceholder

    local function simpleName(s)
        if type(s) ~= "string" then return nil end
        local out = s:lower():gsub("[%p%c%d]", ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " "):gsub("^the ", "")
        return out ~= "" and out or nil
    end

    local function wwtDungeonList()
        local wwt = _G.WhoWonThatAPI
        if type(wwt) ~= "table" or type(wwt.GetDungeonLoot) ~= "function" or type(wwt.IsWished) ~= "function" then
            return {}, {}
        end
        local key = here.instanceName or (here.area and areaName(here.area)) or (C.currentJournalDungeon and C.currentJournalDungeon())
        if not key then return {}, {} end
        if wishCacheKey == key and wishCacheList then
            return wishCacheList, wishCacheByNpc
        end
        local ok, info = pcall(wwt.GetDungeonLoot, key)
        local list, byNpc = {}, {}
        if ok and type(info) == "table" and type(info.bosses) == "table" then
            wishHasPlaceholder = false
            for _, boss in ipairs(info.bosses) do
                for _, itemID in ipairs(boss.items or {}) do
                    local wok, wished = pcall(wwt.IsWished, itemID)
                    if wok and wished then
                        local lbl = itemLabel(itemID)
                        if lbl:sub(1, 1) == "#" then wishHasPlaceholder = true end
                        local entry = {
                            itemID = itemID,
                            name = lbl,
                            bossName = boss.name,
                            bossNpc = boss.npc,
                            dungeonKey = info.key,
                            dungeonName = info.name,
                        }
                        list[#list + 1] = entry
                        if boss.npc then
                            byNpc[boss.npc] = byNpc[boss.npc] or {}
                            table.insert(byNpc[boss.npc], entry)
                        end
                    end
                end
            end
        end
        wishCacheKey, wishCacheList, wishCacheByNpc = key, list, byNpc
        C.wwtWishlistByNpc = byNpc
        return list, byNpc
    end

    function C.wwtWishlistForDungeon()
        local list = wwtDungeonList()
        return list
    end

    local function invalidateWishlist()
        wishCacheKey, wishCacheList, wishCacheByNpc, wishHasPlaceholder = nil, nil, nil, nil
        C.wwtWishlistByNpc = nil
        C.queueRender()
    end
    C.invalidateWishlist = function()
        if wishHasPlaceholder then invalidateWishlist() end
    end

    local lastEndWarn = {}
    local function onWWTEndOfRun(runInfo)
        if dbError or not settings().reminders or settings().wwtIntegration == false then return end
        readHere()
        if not (here.dungeon and here.area) then return end
        local warnKey = tostring(runInfo and runInfo.id or here.area) .. ":" .. tostring(here.area)
        if lastEndWarn[warnKey] and GetTime() - lastEndWarn[warnKey] < 30 then return end
        lastEndWarn[warnKey] = GetTime()

        local fdj = journal()
        local cur = C.currentJournalDungeon and C.currentJournalDungeon()
        local turnInInside, unfinished = {}, {}
        for _, e in ipairs(readLog()) do
            if logQuestHere(e) then
                local complete = C_QuestLog.IsComplete and C_QuestLog.IsComplete(e.id) and true or false
                local title = (e.info and e.info.title) or ("#" .. e.id)
                if complete then
                    local entry = cur and journalQuest(e.id)
                    local inside = (finisherAreas(e.id)[here.area] == true)
                        or (entry and entry.dungeon == cur and fdj and fdj.TurnInInsideDungeon
                            and fdj.TurnInInsideDungeon(entry.q.turnin, entry.dungeon))
                    if inside then
                        turnInInside[#turnInInside + 1] = title
                    end
                else
                    unfinished[#unfinished + 1] = title
                end
            end
        end
        local checklist = dungeonChecklist()
        local dName = (runInfo and runInfo.name) or areaName(here.area)
        if #turnInInside > 0 then
            local msg = L.QT_WWT_END_TURNIN:format(dName, table.concat(turnInInside, ", "))
            ns.say(msg)
            toast("wwt_end_turnin", { title = L.QT_TOAST_READY, sub = msg, color = C.done })
        elseif checklist.have and #checklist.have > 0 then
            local r = checklist.have[1]
            local msg = L.QT_WWT_END_HAVE:format(r.item[2] or "?", r.name)
            ns.say(msg)
            showAlert(msg, getIcon and getIcon(r.item[1]))
        elseif #unfinished > 0 then
            local msg = L.QT_WWT_END_UNFINISHED:format(dName, #unfinished, table.concat(unfinished, ", "))
            ns.say(msg)
            toast("wwt_end_open", { title = dName, sub = msg, color = C.warn })
        end
    end

    function C.hookWWT()
        if hookedWWT then return end
        local wwt = _G.WhoWonThatAPI
        if type(wwt) ~= "table" then return end
        hookedWWT = true
        if type(wwt.RegisterEndOfRun) == "function" then
            pcall(wwt.RegisterEndOfRun, onWWTEndOfRun)
        end
        if type(wwt.OnWishlistChanged) == "function" then
            pcall(wwt.OnWishlistChanged, invalidateWishlist)
        end
        if ns.Theme and ns.Theme.HookExternalEvents then
            ns.Theme.HookExternalEvents()
        end
        C.queueRender()
    end

    -- FDJ startItem index by itemID (fallback when QuestieDB has no startQuest for a custom item).
    local fdjStartItems
    local function findStartQuest(itemID)
        local sq = field(QDB.Item, itemID, "startQuest")
        if type(sq) == "number" and sq > 0 then return sq end
        local fdj = journal()
        if fdj and not fdjStartItems then
            fdjStartItems = {}
            for _, d in pairs(fdj.DB or {}) do
                for _, q in ipairs(type(d) == "table" and d.quests or {}) do
                    if type(q) == "table" and q.id and type(q.startItem) == "table" and type(q.startItem[1]) == "number" then
                        fdjStartItems[q.startItem[1]] = q.id
                    end
                end
            end
        end
        return fdjStartItems and fdjStartItems[itemID] or nil
    end

    local function getItemQuestInfo(itemID)
        if dbError or type(itemID) ~= "number" or itemID <= 0 then return nil end
        local startsQuest
        local sq = findStartQuest(itemID)
        if sq and sq > 0 then
            local Q = QDB.Quest
            local fits = C.ownSide(sq)
            local entry = journalQuest(sq)
            if fits and entry and entry.q then
                if entry.q.faction and entry.q.faction ~= "Both" and C.playerFaction and entry.q.faction ~= C.playerFaction then
                    fits = false
                end
                if type(entry.q.classOnly) == "string" and C.playerClass and entry.q.classOnly ~= C.playerClass then
                    fits = false
                end
            end
            local reqLvl = field(Q, sq, "requiredLevel") or (entry and entry.q and entry.q.requires) or 0
            local lvl = field(Q, sq, "questLevel") or reqLvl
            local plvl = UnitLevel("player") or 1
            local status
            if done(sq) then
                status = "done"
            elseif onQuest(sq) then
                status = (C_QuestLog.IsComplete and C_QuestLog.IsComplete(sq)) and "complete" or "in_log"
            elseif fits and reqLvl <= plvl then
                status = "available"
            else
                status = "locked"
            end
            local qname = (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(sq))
                or field(Q, sq, "name") or (entry and journalText(sq, entry, "name")) or ("#" .. sq)
            startsQuest = {
                id = sq,
                name = qname,
                level = lvl,
                minLevel = reqLvl,
                fits = fits,
                status = status,
            }
        end
        local selfList, partyList
        if ns.PartyProgress and ns.PartyProgress.ForItem then
            selfList, partyList = ns.PartyProgress.ForItem(itemID)
        end
        if not startsQuest and not selfList and not partyList then return nil end
        return { startsQuest = startsQuest, neededBySelf = selfList, neededByParty = partyList }
    end

    local FDJ_ALIASES = {
        ["stratholme main gate"] = { "stratholme living", "stratholme main gate", "stratholme" },
        ["stratholme service entrance"] = { "stratholme undead", "stratholme service entrance", "stratholme" },
        ["blackrock spire"] = { "lower blackrock spire", "upper blackrock spire", "blackrock spire" },
    }

    -- Who Won That lists these dungeons by wing, the quest data and the log by the whole dungeon: matched exactly,
    -- as a prefix match would pull in every wing.
    local WING_OF = {
        ["scarlet monastery graveyard"] = "scarlet monastery",
        ["scarlet monastery library"] = "scarlet monastery",
        ["scarlet monastery armory"] = "scarlet monastery",
        ["scarlet monastery cathedral"] = "scarlet monastery",
        ["lower blackrock spire"] = "blackrock spire",
        ["upper blackrock spire"] = "blackrock spire",
    }

    local function dungeonMatches(targetKey, candidate)
        local a = simpleName(targetKey)
        local b = simpleName(candidate)
        if not (a and b) then return false end
        if a == b or WING_OF[a] == b then return true end
        local aliases = FDJ_ALIASES[a]
        if aliases then
            for _, al in ipairs(aliases) do
                if b == al or b:find(al, 1, true) == 1 then return true end
            end
        end
        -- Family match (e.g. "scarlet monastery" -> "scarlet monastery graveyard", "library", etc.)
        if b:find(a .. " ", 1, true) == 1 then return true end
        return false
    end

    -- The items unfinished quests in the log still need, with where they come from:
    -- { { itemID, name, questID, questName, ful, req, sources = { { id, name, rate, boss, dungeonName } },
    --     objects = { { id, name } } } }. npcID: only the items that NPC drops.
    local function questItemNeeds(npcID)
        if dbError then return {} end
        local out = {}
        for _, e in ipairs(readLog()) do
            local complete = C_QuestLog.IsComplete and C_QuestLog.IsComplete(e.id)
            local o = not complete and field(QDB.Quest, e.id, "objectives")
            for _, it in ipairs(type(o) == "table" and o[3] or C.none) do
                local itemID = it[1]
                local name = type(itemID) == "number" and itemLabel(itemID)
                if name and not objectiveDone(e.id, name) then
                    local src = C.itemSources(itemID) or { npcs = {}, objects = {} }
                    local match = not npcID
                    local sources = {}
                    for _, n in ipairs(src.npcs) do
                        if n.id == npcID then match = true end
                        sources[#sources + 1] = { id = n.id, name = n.name, rate = n.rate,
                            rateText = n.rate and ns.FormatDropRate(n.rate) or nil, boss = n.boss == true,
                            dungeonName = n.dungeonName }
                    end
                    if match then
                        local ful, req = 0, it[2] or 1
                        local lower = name:lower()
                        for _, obj in ipairs(C_QuestLog.GetQuestObjectives(e.id) or C.none) do
                            if obj.text and obj.text:lower():find(lower, 1, true) then
                                ful, req = obj.numFulfilled or 0, obj.numRequired or req
                                break
                            end
                        end
                        local objects = {}
                        for _, ob in ipairs(src.objects) do objects[#objects + 1] = { id = ob.id, name = ob.name } end
                        out[#out + 1] = {
                            itemID = itemID, name = name, questID = e.id,
                            questName = (e.info and e.info.title) or ("#" .. e.id),
                            ful = ful, req = req, sources = sources, objects = objects,
                        }
                    end
                end
            end
        end
        return out
    end

    local STATUS_ORDER = { complete = 1, in_log = 2, available = 3, prereq = 4, locked = 5, done = 6 }

    local function getDungeonQuests(dungeonKey, dungeonName)
        if dbError then return nil end
        loadZones()
        local searchKey = dungeonKey or dungeonName
        if not searchKey then return nil end
        local seen, ids = {}, {}
        local fdjMeta = {}
        local minLvl, maxLvl
        local function addQuestId(qid, meta)
            if type(qid) ~= "number" or qid <= 0 then return end
            if meta and not fdjMeta[qid] then fdjMeta[qid] = meta end
            if not seen[qid] then
                seen[qid] = true
                ids[#ids + 1] = qid
            end
        end

        local fdj = journal()
        if fdj and type(fdj.DB) == "table" then
            for dKey, d in pairs(fdj.DB) do
                if type(d) == "table" and (dungeonMatches(searchKey, dKey) or (dungeonName and dungeonMatches(dungeonName, dKey))) then
                    if type(d.levelMin) == "number" and (not minLvl or d.levelMin < minLvl) then minLvl = d.levelMin end
                    if type(d.levelMax) == "number" and (not maxLvl or d.levelMax > maxLvl) then maxLvl = d.levelMax end
                    for _, q in ipairs(d.quests or {}) do
                        if type(q) == "table" and q.id and not q.hideFromMainList then
                            addQuestId(q.id, { dungeon = dKey, q = q })
                        end
                    end
                end
            end
        end

        if C.indexState == "ready" and type(C.index) == "table" then
            for areaId, entry in pairs(zone.dungeons or {}) do
                local areaLabel = C_Map.GetAreaInfo(areaId) or (type(entry) == "table" and entry[1])
                if dungeonMatches(searchKey, areaLabel) or (dungeonName and dungeonMatches(dungeonName, areaLabel)) then
                    for _, qid in ipairs(C.index[areaId] or {}) do
                        addQuestId(qid)
                    end
                end
            end
        end

        -- Also include matching quests currently in the player's log (covers custom quests even before index finishes).
        for _, e in ipairs(readLog()) do
            if e.header and (dungeonMatches(searchKey, e.header) or (dungeonName and dungeonMatches(dungeonName, e.header))) then
                addQuestId(e.id)
            end
        end

        local level = UnitLevel("player") or 1
        local hidden = questieHidden()
        local Q = QDB.Quest
        local out = {}
        local counts = { total = 0, inLog = 0, available = 0, done = 0, upgrades = 0 }
        local needsAll -- the log's quest items still to get, asked once

        for _, qid in ipairs(ids) do
            local meta = fdjMeta[qid]
            local qdata = meta and meta.q
            local fits = C.ownSide(qid)
            if fits and qdata then
                if qdata.faction and qdata.faction ~= "Both" and C.playerFaction and qdata.faction ~= C.playerFaction then
                    fits = false
                end
                if type(qdata.classOnly) == "string" and C.playerClass and qdata.classOnly ~= C.playerClass then
                    fits = false
                elseif type(qdata.classOnly) == "table" and C.playerClass then
                    local okClass = false
                    for _, c in pairs(qdata.classOnly) do
                        if c == C.playerClass then okClass = true end
                    end
                    if not okClass then fits = false end
                end
            end
            if fits and not (hidden and hidden[qid]) then
                local isDone = done(qid)
                local inLog = onQuest(qid)
                local status, prereqName
                local reqLvl = field(Q, qid, "requiredLevel") or (qdata and qdata.requires) or 0
                local qLvl = field(Q, qid, "questLevel") or reqLvl
                local skip = false
                if isDone then
                    status = "done"
                elseif inLog then
                    status = (C_QuestLog.IsComplete and C_QuestLog.IsComplete(qid)) and "complete" or "in_log"
                elseif canTake(qid, level, hidden) then
                    status = "available"
                else
                    -- Check why it is not takeable yet (prereq vs level vs permanently locked by exclusive quest).
                    local excl = field(Q, qid, "exclusiveTo")
                    if type(excl) == "table" then
                        for _, ex in ipairs(excl) do
                            if done(ex) or onQuest(ex) then skip = true break end
                        end
                    end
                    local untilDone = field(Q, qid, "availableUntilCompleted")
                    if untilDone and done(untilDone) then skip = true end
                    local leadsTo = field(Q, qid, "breadcrumbForQuestId")
                    if leadsTo and leadsTo > 0 and (done(leadsTo) or onQuest(leadsTo)) then skip = true end
                    if not skip then
                        local preSingle = field(Q, qid, "preQuestSingle")
                        local preGroup = field(Q, qid, "preQuestGroup")
                        local missingPre
                        if type(preGroup) == "table" then
                            for _, pq in ipairs(preGroup) do
                                if not done(pq) then missingPre = pq break end
                            end
                        end
                        if not missingPre and type(preSingle) == "table" and #preSingle > 0 then
                            local anyPre = false
                            for _, pq in ipairs(preSingle) do
                                if done(pq) then anyPre = true break end
                            end
                            if not anyPre then missingPre = preSingle[1] end
                        end
                        if missingPre then
                            status = "prereq"
                            prereqName = field(Q, missingPre, "name") or ("#" .. missingPre)
                        elseif reqLvl > level then
                            status = "locked"
                        else
                            skip = true
                        end
                    end
                end

                if not skip then
                    local qname = (inLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(qid))
                        or (meta and journalText(qid, meta, "name"))
                        or field(Q, qid, "name") or ("#" .. qid)
                    local giverName
                    local by = field(Q, qid, "startedBy")
                    if type(by) == "table" and type(by[1]) == "table" and by[1][1] then
                        giverName = field(QDB.Npc, by[1][1], "name")
                    end
                    if not giverName and meta then
                        giverName = journalText(qid, meta, "pickup")
                    end
                    local turnInInside = false
                    if meta and fdj and fdj.TurnInInsideDungeon then
                        turnInInside = fdj.TurnInInsideDungeon(qdata.turnin, meta.dungeon) and true or false
                    end
                    local rawRewards = C.rewards(qid)
                    local rewards, bestUpg, bestUpText = {}, nil, nil
                    for _, r in ipairs(rawRewards) do
                        local u = C.upgrade(r.itemID)
                        local ut = u and C.upgradeText(u, true) or nil
                        if u and (not bestUpg or C.upgradeScore(u) > C.upgradeScore(bestUpg)) then
                            bestUpg, bestUpText = u, ut
                        end
                        rewards[#rewards + 1] = {
                            itemID = r.itemID,
                            name = r.name or itemLabel(r.itemID),
                            tex = r.tex,
                            quality = r.quality,
                            upgrade = u ~= nil,
                            upgradeBig = C.upgradeBig(u),
                            upgradeText = ut,
                        }
                    end

                    counts.total = counts.total + 1
                    if status == "done" then
                        counts.done = counts.done + 1
                    elseif status == "in_log" or status == "complete" then
                        counts.inLog = counts.inLog + 1
                    elseif status == "available" then
                        counts.available = counts.available + 1
                    end
                    if bestUpg and status ~= "done" then
                        counts.upgrades = counts.upgrades + 1
                    end

                    -- An open quest's items still to get, each with the boss (or mob) it drops from.
                    local needItems
                    if status == "in_log" then
                        needsAll = needsAll or questItemNeeds()
                        for _, n in ipairs(needsAll) do
                            if n.questID == qid then
                                local from = n.sources[1]
                                needItems = needItems or {}
                                needItems[#needItems + 1] = { itemID = n.itemID, name = n.name, ful = n.ful,
                                    req = n.req, from = from and from.name or (n.objects[1] and n.objects[1].name),
                                    boss = from and from.boss or false }
                            end
                        end
                    end
                    out[#out + 1] = {
                        id = qid,
                        name = qname,
                        needItems = needItems,
                        level = qLvl,
                        minLevel = reqLvl,
                        status = status,
                        prereqName = prereqName,
                        giverName = giverName,
                        turnInInside = turnInInside,
                        startsInDungeon = qdata and qdata.startsInDungeon == true or false,
                        startItemID = qdata and type(qdata.startItem) == "table" and qdata.startItem[1] or nil,
                        startItemName = qdata and type(qdata.startItem) == "table" and qdata.startItem[2] or nil,
                        upgradeText = bestUpText,
                        upgradeBig = bestUpg and C.upgradeBig(bestUpg) or false,
                        rewards = rewards,
                    }
                end
            end
        end

        table.sort(out, function(a, b)
            local oa, ob = STATUS_ORDER[a.status] or 9, STATUS_ORDER[b.status] or 9
            if oa ~= ob then return oa < ob end
            if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) < (b.level or 0) end
            return (a.name or "") < (b.name or "")
        end)

        return { minLevel = minLvl, maxLevel = maxLvl, quests = out, counts = counts }
    end

    local function pointToQuest(questID)
        if dbError or type(questID) ~= "number" then return false end
        C.mapFocus = questID
        if onQuest(questID) then
            if C_QuestLog.SetSelectedQuest then pcall(C_QuestLog.SetSelectedQuest, questID) end
            if C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then
                pcall(C_SuperTrack.SetSuperTrackedQuestID, questID)
            end
            local complete = C_QuestLog.IsComplete and C_QuestLog.IsComplete(questID)
            local title = (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID))
                or field(QDB.Quest, questID, "name") or ("#" .. questID)
            local entry = journalQuest(questID)
            if complete or not (entry and journalWaypoint(entry.q.objectiveMap, title)) then
                C.goThere(questID, complete and "turnin" or "objective", title)
            end
            if C.redrawMapAreas then C.redrawMapAreas() end
            return true
        end
        local title = field(QDB.Quest, questID, "name") or ("#" .. questID)
        if not journalWaypoint(journalStartPoint(questID), title) then
            C.goThere(questID, "giver", title)
        end
        if C.redrawMapAreas then C.redrawMapAreas() end
        return true
    end

    -- Whether the quest log moved since the last call: QUEST_LOG_UPDATE also comes when nothing in it changed
    -- (party members' logs, zone changes...), and every notice makes Monra Bag System ask again about each bag item
    -- and Who Won That redraw its Loot Book. Kept per quest: ID, title, header, complete, failed and each objective's
    -- count and text (late quest data comes in with this event too). The same table is written over each time (no
    -- garbage). The tracker itself is redrawn on QUEST_LOG_UPDATE only when this moved.
    local sig, sigLen, sigN, sigMoved = {}, nil, 0, false
    local function sigPut(v)
        sigN = sigN + 1
        if sig[sigN] ~= v then
            sig[sigN] = v
            sigMoved = true
        end
    end
    function C.questLogMoved()
        local Q = C_QuestLog
        sigN, sigMoved = 0, sigLen == nil
        for i = 1, Q.GetNumQuestLogEntries() or 0 do
            local info = Q.GetInfo(i)
            if info and info.isHeader then
                sigPut(info.title or false)
            elseif info and info.questID then
                local q = info.questID
                sigPut(q)
                sigPut(Q.IsOnQuest and Q.IsOnQuest(q) and true or false)
                sigPut(info.title or false)
                sigPut(info.isOnMap and true or false)
                sigPut(Q.IsComplete and Q.IsComplete(q) and true or false)
                sigPut(Q.IsFailed and Q.IsFailed(q) and true or false)
                local objs = Q.GetQuestObjectives and Q.GetQuestObjectives(q) or C.none
                sigPut(#objs)
                for _, o in ipairs(objs) do
                    sigPut(o.numFulfilled or 0)
                    sigPut(o.finished and true or false)
                    sigPut(o.text or false)
                end
            end
        end
        if sigLen ~= sigN then sigMoved = true end
        for k = sigN + 1, sigLen or 0 do sig[k] = nil end
        sigLen = sigN
        return sigMoved
    end

    local questLogListeners = {}
    function C.notifyQuestLogListeners()
        for _, fn in ipairs(questLogListeners) do
            local ok, err = pcall(fn)
            if not ok and geterrorhandler then geterrorhandler()(err) end
        end
    end

    _G.QuestTrackerProAPI = {
        version = 1,
        IsReady = function() return dbError == nil end,
        IsBossNPC = function(npcID)
            if dbError or type(npcID) ~= "number" then return false end
            return C.isNativeBoss(npcID)
        end,
        -- For bag addons. Are Quest Tracker Pro's own weights the ones scoring? Second: is it to be shown on items?
        UsesOwnScoring = function()
            local marks = ns.Auction and ns.Auction.Marks
            if not marks then return false, false end
            return marks.Active()
        end,
        -- Is it an upgrade by those weights? To wear now, or with anyLevel also at a later level. true / false, or nil
        -- when the item cannot be read yet. (An addon that draws the arrow sets `QTPArrowOwned` on its item buttons.)
        IsUpgrade = function(link, anyLevel)
            local marks = ns.Auction and ns.Auction.Marks
            if not marks then return false end
            local said = marks.Check(link)
            if said == nil then return nil end
            return (said and (said.pct or said.empty) and (anyLevel or not said.level)) and true or false
        end,
        -- How big an upgrade it is by those weights, for addons that show it themselves: { pct = 0.45 (of the item
        -- replaced, at most 3), text = "+45%" or ">+300%", empty = true when the slot is empty, level = the level it
        -- can be worn from, when later than now }, false when it is no upgrade (or no gear this character can use),
        -- nil when the item cannot be read yet or our weights are not the ones scoring.
        GetUpgradeInfo = function(link)
            local marks = ns.Auction and ns.Auction.Marks
            if not marks or not marks.Active() then return nil end
            local said = marks.Check(link)
            if said == nil then return nil end
            if not said or not (said.pct or said.empty) then return false end
            return {
                pct = said.pct, empty = said.empty and true or nil, level = said.level,
                text = said.pct and ns.Auction.PercentText(said.pct) or nil,
            }
        end,
        -- Fires when the answers above may have changed (gear, level, talents or the scoring chosen).
        OnUpgradesChanged = function(fn)
            local marks = ns.Auction and ns.Auction.Marks
            if marks and type(fn) == "function" then marks.OnChanged(fn) end
        end,
        -- Auction prices from our own scan: copper for one item and the scan's day (days since 1970), or nil. A link
        -- with a suffix is answered only by that variant.
        GetAuctionPrice = function(link)
            local scan = ns.Auction and ns.Auction.Scan
            if not scan then return nil end
            return scan.Price(link)
        end,
        -- The player picked us to scan the auction house: our prices are then the ones to prefer.
        ScansAuctionHouse = function()
            return ns.Auction ~= nil and ns.Auction.OwnScanner ~= nil and ns.Auction.OwnScanner() and true or false
        end,
        -- Called after each finished scan of ours.
        OnAuctionPricesChanged = function(listener)
            local scan = ns.Auction and ns.Auction.Scan
            if not scan or type(listener) ~= "function" then return end
            scan.Watch(function(progress, completed)
                if progress == nil and completed then pcall(listener) end
            end)
        end,
        GetItemQuestInfo = getItemQuestInfo,
        -- Where a dungeon boss is on the dungeon map: { floor, floorName, x, y (0..1), tip, mode, files, ... } (see
        -- EasyTank.BossMap), or nil when the routes do not know the boss or have no picture of its floor.
        GetBossMap = function(npcID, name)
            local et = ns.EasyTank
            if not (et and et.BossMap) then return nil end
            local ok, info = pcall(et.BossMap, npcID, name)
            return ok and info or nil
        end,
        GetDungeonQuests = getDungeonQuests,
        -- Where the way in to instance map `instance` is: continent, x and y in world yards; nil when not known.
        GetDungeonDoor = function(instance)
            if dbError or type(instance) ~= "number" then return nil end
            local door = ns.DungeonDoors_Where and ns.DungeonDoors_Where(instance)
            if not door then return nil end
            return door.cont, door.wx, door.wy
        end,
        OpenQuestDetails = function(questID)
            if not dbError and type(questID) == "number" then showDetails(questID) end
        end,
        PointToQuest = pointToQuest,
        -- Quest items still to get (all, or the ones one NPC drops) and where they come from.
        GetQuestItemNeeds = function() return questItemNeeds() end,
        GetQuestItemsFromNpc = function(npcID)
            if type(npcID) ~= "number" then return {} end
            return questItemNeeds(npcID)
        end,
        -- A waypoint to where a quest item drops (that NPC, else the nearest source).
        PointToQuestItem = function(itemID, npcID)
            if dbError or type(itemID) ~= "number" then return false end
            C.goItemSource(itemID, type(npcID) == "number" and npcID or nil)
            return true
        end,
        GetTheme = function()
            if ns.Theme and ns.Theme.Resolve then
                local t = ns.Theme.Resolve()
                return { id = t.id, accent = t.accent, bg = t.bg, font = t.font }
            end
            return nil
        end,
        OnThemeChanged = function(fn)
            if ns.Theme and ns.Theme.OnChange and type(fn) == "function" then
                ns.Theme.OnChange(fn)
            end
        end,
        OnQuestLogChanged = function(fn)
            if type(fn) == "function" then
                questLogListeners[#questLogListeners + 1] = fn
            end
        end,
        -- The quest item clean-up window (/qb clean), and whether it would offer an item as safe to delete.
        OpenCleanup = function() C.openCleanup() end,
        IsObsoleteQuestItem = function(itemID)
            if dbError or type(itemID) ~= "number" then return false end
            local ok, obsolete = pcall(C.isObsoleteQuestItem, itemID)
            return ok and obsolete == true
        end,
        IsToastShown = function() return C.isToastShown and C.isToastShown() or false end,
        RepositionToasts = function() if C.repositionToasts then C.repositionToasts() end end,
        -- Conflict handling (protocol 1 of the shared contract): what is done by one addon only right now.
        conflictProtocol = 1,
        GetHandledConflicts = function()
            local ok, list = pcall(ns.Conflicts.PublicHandled)
            return ok and type(list) == "table" and list or {}
        end,
    }
end
C.setupWWTBridge()

