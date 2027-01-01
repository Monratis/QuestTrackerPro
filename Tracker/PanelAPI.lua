-- Quest Buddy: what another addon's panel beside the world map needs (Monra UI draws one). Added to the public
-- QuestTrackerProAPI; names and texts come ready to show, so the panel only lays them out.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local API = _G.QuestTrackerProAPI
if not API then return end

local function secret(v)
    return issecretvalue and issecretvalue(v) or false
end

local function questName(id)
    local t = C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id)
    if not secret(t) and type(t) == "string" and t ~= "" then return t end
    return (ns.QT and ns.QT.field and ns.QT.db and ns.QT.field(ns.QT.db.Quest, id, "name")) or ("#" .. id)
end

local WORDS = { take = "PANEL_TAKE", turnin = "PANEL_TURNIN", repair = "PANEL_REPAIR" }

local function detail(step)
    local q = step.quests and step.quests[1]
    if step.kind == "obj" and q then
        for _, o in ipairs(C_QuestLog.GetQuestObjectives(q) or {}) do
            if o.text and not secret(o.text) and o.text ~= "" and not o.finished then return o.text end
        end
    end
    return step.label
end

local function settings()
    return S.settings()
end

local function stepDistance(step, pos)
    if type(step.dist) == "number" and step.dist > 0 then return step.dist end
    local q = step.quests and step.quests[1]
    if not (q and C.questDistance) then return nil end
    local mode = step.kind == "turnin" and "turnin" or (step.kind == "take" and "giver" or "objective")
    local ok, d = pcall(C.questDistance, q, mode, pos)
    return ok and type(d) == "number" and d > 0 and d or nil
end

local function selectQuest(questID, track)
    if type(questID) ~= "number" or questID <= 0 then return end
    C.mapFocus = questID
    local onLog = S.onQuest and S.onQuest(questID)
    if onLog and C_QuestLog and C_QuestLog.SetSelectedQuest then
        pcall(C_QuestLog.SetSelectedQuest, questID)
    end
    if track and onLog and C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then
        pcall(C_SuperTrack.SetSuperTrackedQuestID, questID)
    end
    if C.redrawMapAreas then C.redrawMapAreas() end
end

local function bestMapID(questID)
    local p = C.nextStep and C.nextStep(questID)
    local mapID = p and p.map
    if not mapID or mapID == 0 then mapID = GetQuestUiMapID and GetQuestUiMapID(questID) end
    if not mapID or mapID == 0 then mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") end
    return mapID and mapID ~= 0 and mapID or nil
end

-- The route ahead, skipped steps left out: { { key, kind = "obj"/"take"/"turnin"/"repair", word, name, detail,
-- questID, count, current, distance } }. Empty while the route does not lead the arrow.
function API.GetRouteSteps(limit)
    local A, R = ns.Arrow, ns.Route
    local out = {}
    if not (API.IsReady() and A and A.RouteOn and A.RouteOn() and R and R.Steps) then return out end
    local steps = R.Steps(settings().routePickups ~= false, A.Skipped and A.Skipped(), (limit or 6) + 4)
    local target = A.State and A.State()
    local pos = S.playerPos and S.playerPos()
    for _, step in ipairs(steps) do
        if not step.skipped and #out < (limit or 6) then
            local q = step.quests and step.quests[1]
            local name
            if step.kind == "repair" then
                name = step.urgent and L.PANEL_REPAIR_NAME or L.PANEL_WORN_NAME
            else
                name = q and questName(q) or step.label or "?"
            end
            out[#out + 1] = {
                key = step.key, kind = step.kind, word = L[WORDS[step.kind] or "PANEL_DO"], name = name,
                detail = detail(step), questID = q, count = step.quests and #step.quests or 0,
                current = target and target.key == step.key or false,
                distance = stepDistance(step, pos),
            }
        end
    end
    return out
end

-- The arrow goes to this step and the map focuses its quest; skip leaves it out of the route.
function API.LeadStep(key)
    local A, R = ns.Arrow, ns.Route
    if A and A.Pin then A.Pin(key) end
    if R and R.Find then
        local ok, step = pcall(R.Find, settings().routePickups ~= false, key)
        local q = ok and step and step.quests and step.quests[1]
        if type(q) == "number" and q > 0 then selectQuest(q, false) end
    end
end

function API.SkipStep(key)
    if ns.Arrow and ns.Arrow.Skip then ns.Arrow.Skip(key, true) end
end

-- Focuses and highlights a quest on the map (areas + selection + super-track when in the log). nil/0 clears focus.
function API.FocusQuest(questID)
    if not API.IsReady() then return nil end
    if questID == nil or questID == 0 then
        C.mapFocus = nil
        if C.redrawMapAreas then C.redrawMapAreas() end
        return nil
    end
    if type(questID) ~= "number" or questID <= 0 then return nil end
    selectQuest(questID, true)
    return bestMapID(questID)
end

-- The quest currently focused on the map (explicit focus, open details frame, picked or super-tracked).
function API.GetFocusedQuest()
    if C.getMapFocus then return C.getMapFocus() end
    return C.mapFocus
end

-- Finished quests of the log, nearest first: { { questID, name, distance } }.
function API.GetTurnIns()
    local out = {}
    if not API.IsReady() then return out end
    local pos = S.playerPos and S.playerPos()
    for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and not info.isHidden and info.questID and C_QuestLog.IsComplete(info.questID) then
            local ok, d = pcall(C.questDistance, info.questID, "turnin", pos)
            out[#out + 1] = { questID = info.questID, name = info.title or questName(info.questID),
                distance = ok and d or nil }
        end
    end
    table.sort(out, function(a, b) return (a.distance or 1e9) < (b.distance or 1e9) end)
    return out
end

-- Quests of ours that party members have too: { { questID, name, level, zone, distance, members = { { name, done, total } } } }.
function API.GetPartyQuests()
    local out = {}
    local P = ns.PartyProgress
    if not (API.IsReady() and P and P.All and P.All()) then return out end
    local pos = S.playerPos and S.playerPos()
    for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
        local info = C_QuestLog.GetInfo(i)
        local party = info and not info.isHeader and info.questID and P.Get(info.questID)
        if party then
            local members = {}
            for _, m in ipairs(party) do
                local done, total = 0, 0
                for _, o in pairs(m.objectives) do
                    total = total + 1
                    if o.fin then done = done + 1 end
                end
                members[#members + 1] = { name = m.name, done = done, total = total }
            end
            local id = info.questID
            local complete = C_QuestLog.IsComplete and C_QuestLog.IsComplete(id)
            local ok, d = pcall(C.questDistance, id, complete and "turnin" or "objective", pos)
            local z = S.questZone and S.questZone(id)
            out[#out + 1] = {
                questID = id, name = info.title or questName(id), members = members,
                level = info.level or (S.field and S.QDB and S.field(S.QDB.Quest, id, "questLevel")),
                zone = z and S.areaName and S.areaName(z) or nil,
                distance = ok and d or nil,
            }
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Quest details straight from Quest Buddy (for embedded map panels)
---------------------------------------------------------------------------

local function buildTargets(id, complete)
    if complete or not C.lookTargets then return {} end
    S.loadZones()
    local pos = S.playerPos and S.playerPos()
    local QDB, field, canon, areaName = S.QDB, S.field, S.canon, S.areaName
    local zone = S.zone
    local out = {}
    local ok, list = pcall(C.lookTargets, id)
    for _, t in ipairs(ok and list or {}) do
        if not C.lookOpen or C.lookOpen(id, t) then
            local npc = t.kind == "npc" and t.id or nil
            local rank = npc and field(QDB.Npc, npc, "rank")
            local lo = npc and field(QDB.Npc, npc, "minLevel")
            local hi = npc and field(QDB.Npc, npc, "maxLevel")
            local spawns = t.spawns or field(t.ent, t.id, "spawns")
            local routes = npc and field(QDB.Npc, npc, "waypoints")
            local acc, total, patrols = {}, 0, false
            local function gather(area, coords, isSpawn)
                if type(coords) ~= "table" then return end
                for _, c in ipairs(coords) do
                    if type(c) == "table" and c[1] and c[2] and c[1] >= 0 then
                        local z = acc[area] or { area = area, pts = {} }
                        z.pts[#z.pts + 1] = c
                        acc[area] = z
                        if isSpawn then total = total + 1 end
                    end
                end
            end
            if type(spawns) == "table" then
                for area, coords in pairs(spawns) do gather(area, coords, true) end
            end
            if type(routes) == "table" then
                for area, rlist in pairs(routes) do
                    for _, route in ipairs(type(rlist) == "table" and rlist or {}) do
                        if type(route) == "table" and #route >= 2 then
                            patrols = true
                            gather(area, route, false)
                        end
                    end
                end
            end
            local zones = {}
            for area, z in pairs(acc) do
                local cells = {}
                for _, c in ipairs(z.pts) do
                    local k = math.floor(c[1] / 8) * 100 + math.floor(c[2] / 8)
                    local cell = cells[k] or { x = 0, y = 0, n = 0 }
                    cell.x, cell.y, cell.n = cell.x + c[1], cell.y + c[2], cell.n + 1
                    cells[k] = cell
                end
                local places = {}
                for _, cell in pairs(cells) do
                    places[#places + 1] = { x = cell.x / cell.n, y = cell.y / cell.n, n = cell.n }
                end
                local mine = pos and pos.map and zone and zone.areaToMap
                    and pos.map == (zone.areaToMap[area] or zone.areaToMap[canon(area)])
                table.sort(places, function(a, b)
                    if mine then
                        local da = (a.x - pos.x) ^ 2 + (a.y - pos.y) ^ 2
                        local db = (b.x - pos.x) ^ 2 + (b.y - pos.y) ^ 2
                        if da ~= db then return da < db end
                    end
                    if a.n ~= b.n then return a.n > b.n end
                    return a.x < b.x
                end)
                local capped = {}
                for pi = 1, math.min(#places, 6) do
                    capped[pi] = { x = places[pi].x, y = places[pi].y }
                end
                zones[#zones + 1] = {
                    area = area, name = areaName(canon(area)), n = #z.pts,
                    places = capped, here = S.here and canon(area) == S.here.area or false,
                }
            end
            table.sort(zones, function(a, b)
                if a.here ~= b.here then return a.here end
                if a.n ~= b.n then return a.n > b.n end
                return a.name < b.name
            end)
            while #zones > 3 do zones[#zones] = nil end
            local rare = rank == 2 or rank == 4
            local friendly = npc and C.friendlyOnly and C.friendlyOnly(npc)
            local infoLines = {}
            if friendly then
                infoLines[#infoLines + 1] = L.QT_D_TALK
            elseif npc then
                local tag = rare and L.QT_D_RARE or (rank == 3 and L.QT_BOSS_HINT) or (rank == 1 and L.QT_D_ELITE) or nil
                local validLo = type(lo) == "number" and lo > 0 and lo < 999
                local validHi = validLo and type(hi) == "number" and hi > lo and hi < 999
                local lvl = validLo and (validHi and (lo .. "-" .. hi) or tostring(lo)) or "??"
                infoLines[#infoLines + 1] = L.QT_D_LEVEL:format(lvl) .. (tag and ("  ·  " .. tag) or "")
            elseif t.kind == "obj" then
                infoLines[#infoLines + 1] = L.QT_D_OBJECT
            else
                infoLines[#infoLines + 1] = L.QT_D_SPOT_HINT
            end
            if t.drops and #t.drops > 0 then
                local verb = friendly and L.QT_D_GIVES or npc and L.QT_D_DROPS or L.QT_D_FOUND
                infoLines[#infoLines + 1] = "|cff8fd0ff" .. verb:format(table.concat(t.drops, ", ")) .. "|r"
                if friendly and C.tradeText then
                    for _, item in ipairs(t.items or {}) do
                        local trade = C.tradeText(item, t.name)
                        if trade then infoLines[#infoLines + 1] = "|cffffd100" .. trade .. "|r" end
                    end
                end
            end
            if t.sells and #t.sells > 0 and C.buyPrice then
                local parts = {}
                for _, itemID in ipairs(t.sells) do
                    local price = C.buyPrice(itemID)
                    local money = price and ns.FormatMoney and ns.FormatMoney(price)
                    parts[#parts + 1] = S.itemLabel(itemID) .. (money and (" (" .. money .. ")") or "")
                end
                infoLines[#infoLines + 1] = "|cffffd100" .. L.QT_D_SELLS:format(table.concat(parts, ", ")) .. "|r"
            end
            local notes = {}
            if rare then notes[#notes + 1] = L.QT_D_RARE_NOTE end
            if patrols then notes[#notes + 1] = L.QT_D_PATROL end
            if not rare and total > 0 and total <= 3 and t.kind ~= "spot" then
                notes[#notes + 1] = L.QT_D_FEW_SPAWNS
            end
            local dungeon = npc and not friendly
                and ((C.isBoss and C.isBoss(npc) and C.bossDungeon and C.bossDungeon(npc, t.name))
                    or (C.npcWing and C.npcWing(npc))) or nil
            out[#out + 1] = {
                name = t.name, kind = t.kind, npcID = npc, rare = rare,
                rank = rank, infoLines = infoLines, notes = notes,
                dungeon = dungeon, zones = zones,
            }
        end
    end
    return out
end

local function buildWhere(id, inLog)
    local QDB, field, names = S.QDB, S.field, S.names
    local by = field(QDB.Quest, id, inLog and "finishedBy" or "startedBy")
    local links, lines = {}, {}
    local fmt = inLog and L.QT_ENDS or L.QT_STARTS
    local pfx = fmt:match("^(.-)%%s") or ""
    if type(by) == "table" then
        for _, ent in ipairs({ { "npc", QDB.Npc, by[1] }, { "obj", QDB.Object, by[2] } }) do
            for _, eid in ipairs(type(ent[3]) == "table" and ent[3] or {}) do
                local nm = field(ent[2], eid, "name")
                if #links < 3 and nm and type(field(ent[2], eid, "spawns")) == "table" then
                    links[#links + 1] = { entKind = ent[1], id = eid, prefix = pfx, name = nm }
                end
            end
        end
        if #links == 0 then
            local who = names(QDB.Npc, by[1])
            if who == "" then who = names(QDB.Object, by[2]) end
            if who == "" and not inLog then who = names(QDB.Item, by[3]) end
            if who ~= "" then lines[#lines + 1] = fmt:format("|cffffffff" .. who .. "|r") end
        end
    end
    local minLevel = field(QDB.Quest, id, "requiredLevel")
    if not inLog and minLevel and minLevel > 0 then
        lines[#lines + 1] = L.QT_REQ_LEVEL:format(minLevel)
    end
    return links, lines
end

local function buildRewards(id, inLog)
    local raw = C.rewards and C.rewards(id) or {}
    local xp = inLog and GetQuestLogRewardXP and select(2, pcall(GetQuestLogRewardXP, id))
    local money = inLog and GetQuestLogRewardMoney and select(2, pcall(GetQuestLogRewardMoney, id))
    xp = (not secret(xp) and type(xp) == "number") and xp or 0
    money = (not secret(money) and type(money) == "number") and money or 0
    local items, hasChoiceUpg, bestVal, bestRow, choices = {}, false, 0, nil, 0
    for _, r in ipairs(raw) do
        local u = C.upgrade and C.upgrade(r.itemID)
        local ut = u and C.upgradeText and C.upgradeText(u) or nil
        local wv, ws
        if ns.ItemValue then wv, ws = ns.ItemValue(r.itemID) end
        local row = {
            itemID = r.itemID,
            name = r.name or S.itemLabel(r.itemID),
            tex = r.tex or (S.getIcon and S.getIcon(r.itemID)) or 134400,
            count = r.count or 1,
            quality = r.quality,
            choice = r.choice and true or false,
            upgradeText = ut,
            upgradeBig = u and C.upgradeBig and C.upgradeBig(u) or false,
            needsTrain = u and u.needsTrain and true or false,
            value = (type(wv) == "number" and wv > 0) and wv or nil,
            valueText = (type(wv) == "number" and wv > 0 and ns.ValueText) and ns.ValueText(wv) or nil,
            valueSrc = ws,
        }
        if row.choice then
            choices = choices + 1
            if u then hasChoiceUpg = true end
            if row.value and row.value > bestVal then bestVal, bestRow = row.value, row end
        end
        items[#items + 1] = row
    end
    if choices > 1 and not hasChoiceUpg and bestRow then bestRow.bestChoice = true end
    return {
        xp = xp,
        xpText = xp > 0 and L.QT_D_XP:format(xp) or nil,
        money = money,
        moneyText = (money > 0 and ns.FormatMoney) and ns.FormatMoney(money) or nil,
        items = items,
    }
end

local function buildChain(id)
    local tree = C.chainTree and C.chainTree(id)
    if not tree then return nil end
    local QDB, field, done, onQuest = S.QDB, S.field, S.done, S.onQuest
    local order, stepOf, stepDone, stepLog = {}, {}, {}, {}
    for i, n in ipairs(tree) do
        local key = n.group and ("g" .. n.group) or ("q" .. n.id)
        stepOf[i] = key
        if stepDone[key] == nil then
            order[#order + 1] = key
            stepDone[key] = false
        end
        if done(n.id) then stepDone[key] = true end
        if onQuest(n.id) then stepLog[key] = true end
    end
    local doneCount, nextKey = 0, nil
    for _, key in ipairs(order) do
        if stepDone[key] then doneCount = doneCount + 1
        elseif not nextKey then nextKey = key end
    end
    local steps = {}
    for i, n in ipairs(tree) do
        local q = n.id
        local lvl = field(QDB.Quest, q, "questLevel")
        local z = S.questZone and S.questZone(q)
        local r, g, b = S.difficultyRGB(lvl)
        steps[#steps + 1] = {
            id = q,
            name = field(QDB.Quest, q, "name") or ("#" .. q),
            level = lvl,
            color = { r, g, b },
            zone = z and S.areaName and S.areaName(z) or nil,
            depth = n.depth or 0,
            alt = n.alt and L.QT_D_CHAIN_ONEOF:format(n.alt) or nil,
            current = n.current and true or false,
            done = done(q) and true or false,
            inLog = onQuest(q) and true or false,
            isNext = (stepOf[i] == nextKey and not stepLog[nextKey] and not done(q)) and true or false,
        }
    end
    return { done = doneCount, total = #order, steps = steps }
end

-- Complete quest details table built directly from Quest Buddy's data.
function API.GetQuestDetails(questID)
    if not API.IsReady() or type(questID) ~= "number" or questID <= 0 then return nil end
    local QDB, field, done, onQuest = S.QDB, S.field, S.done, S.onQuest
    local logIndex = C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(questID)
    local inLog = logIndex and logIndex > 0 and onQuest(questID) and true or false
    local complete = inLog and C_QuestLog.IsComplete and C_QuestLog.IsComplete(questID) and true or false
    local failed = inLog and C_QuestLog.IsFailed and C_QuestLog.IsFailed(questID) and true or false
    local alreadyDone = (not inLog) and done(questID) and true or false
    local level = field(QDB.Quest, questID, "questLevel")
    if inLog then
        local info = C_QuestLog.GetInfo(logIndex)
        level = info and (info.level or info.difficultyLevel) or level
    end
    local title = questName(questID)
    local r, g, b = S.difficultyRGB(level)
    local z = S.questZone and S.questZone(questID)
    local zoneName = z and S.areaName and S.areaName(z) or nil
    local meta = { L.QT_D_LEVEL:format(level or 0) }
    if zoneName then meta[#meta + 1] = zoneName end
    local left, total
    if inLog and not failed and C.timeLeft then
        left, total = C.timeLeft(questID)
        if left and C.timerText and C.timerColor then
            local tc = C.timerColor(left, total)
            meta[#meta + 1] = ("|cff%02x%02x%02x%s|r"):format(
                math.floor(tc[1] * 255), math.floor(tc[2] * 255), math.floor(tc[3] * 255), C.timerText(left))
        end
    elseif C.isWeekly and C.isWeekly(questID, title) and not alreadyDone and C.weeklyResetSeconds then
        local sec = C.weeklyResetSeconds()
        if sec and C.weeklyTimeText then
            meta[#meta + 1] = L.QT_WEEKLY_RESETS:format(C.weeklyTimeText(sec))
        end
    end
    local statusText, statusColor
    if failed then statusText, statusColor = FAILED or "Failed", C.warn
    elseif complete then statusText, statusColor = L.QT_COMPLETE, C.done
    elseif alreadyDone then statusText, statusColor = L.QT_D_ALREADY_DONE, C.done
    elseif not inLog then statusText, statusColor = L.QT_D_NOT_TAKEN, C.shop
    else statusText, statusColor = L.QL_IN_LOG, C.info end
    local description, objectivesText
    if inLog and GetQuestLogQuestText then
        local ok, d, o = pcall(GetQuestLogQuestText, logIndex)
        if ok then
            if not secret(d) then description = d end
            if not secret(o) then objectivesText = o end
        end
    end
    if not (objectivesText and objectivesText ~= "") then
        local t = field(QDB.Quest, questID, "objectivesText")
        if type(t) == "table" then objectivesText = table.concat(t, "\n") end
    end
    local objectives = {}
    if inLog then
        for _, o in ipairs(C_QuestLog.GetQuestObjectives(questID) or {}) do
            if o.text and not secret(o.text) and o.text ~= "" then
                objectives[#objectives + 1] = { text = o.text, finished = o.finished and true or false }
            end
        end
    end
    local journal = {}
    local entry = S.journalQuest and S.journalQuest(questID)
    if entry and S.journalText then
        journal.objective = S.journalText(questID, entry, "objective")
        journal.warning = S.journalText(questID, entry, "warning")
    end
    local worthLines = C.worth and C.worth(questID, true) or {}
    local wtag, wcol
    if C.tag then wtag, wcol = C.tag(questID, true) end
    local whereLinks, whereLines = buildWhere(questID, inLog)
    local mode = complete and "turnin" or (inLog and "objective" or "giver")
    local tracked = C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID
        and C_SuperTrack.GetSuperTrackedQuestID() == questID or false
    local watched = C_QuestLog.GetQuestWatchType and C_QuestLog.GetQuestWatchType(questID) ~= nil or false
    return {
        id = questID,
        title = title,
        level = level,
        titleColor = { r, g, b },
        zone = zoneName,
        meta = table.concat(meta, "  ·  "),
        inLog = inLog,
        complete = complete,
        failed = failed,
        alreadyDone = alreadyDone,
        statusText = statusText,
        statusColor = statusColor,
        worthTag = (#worthLines > 0 and wtag) or nil,
        worthColor = (#worthLines > 0 and wcol) or nil,
        worthLines = worthLines,
        description = (description and description ~= "") and description or nil,
        objectivesText = (objectivesText and objectivesText ~= "") and objectivesText or nil,
        objectives = objectives,
        journal = (journal.objective or journal.warning) and journal or nil,
        targets = buildTargets(questID, complete),
        whereLinks = whereLinks,
        whereLines = whereLines,
        rewards = buildRewards(questID, inLog),
        chain = buildChain(questID),
        mode = mode,
        goLabel = complete and L.QT_D_GO_TURNIN or (inLog and L.QT_D_GO or L.QT_D_GO_GIVER),
        canGo = not alreadyDone,
        canShare = inLog and IsInGroup and IsInGroup() and not InCombatLockdown() or false,
        canAbandon = inLog and not InCombatLockdown() or false,
        tracked = tracked,
        watched = watched,
        mapID = bestMapID(questID),
        alreadyDoneNote = alreadyDone and L.QT_D_ALREADY_DONE_NOTE or nil,
    }
end

function API.GoToQuest(questID, mode)
    if not API.IsReady() or type(questID) ~= "number" then return false end
    selectQuest(questID, true)
    local m = mode or (S.onQuest(questID) and (C_QuestLog.IsComplete(questID) and "turnin" or "objective") or "giver")
    C.goThere(questID, m, questName(questID))
    return true
end

function API.GoToPlace(questID, area, x, y, title)
    if not API.IsReady() or not (area and x and y) then return false end
    C.forQuest(questID, S.pointTo, area, x, y, title or (questID and questName(questID)))
    if type(questID) == "number" then selectQuest(questID, false) end
    return true
end

function API.GoToEntity(questID, entKind, eid, title)
    if not API.IsReady() or not (entKind and eid and S.QDB) then return false end
    local ent = entKind == "npc" and S.QDB.Npc or (entKind == "obj" and S.QDB.Object or nil)
    if not ent then return false end
    C.forQuest(questID, C.goEntity, ent, eid, title or (questID and questName(questID)))
    if type(questID) == "number" then selectQuest(questID, false) end
    return true
end

function API.GoToDungeon(dungeon, boss)
    if not API.IsReady() or not (dungeon and C.goDungeon) then return false end
    C.goDungeon(dungeon, boss)
    return true
end

function API.LinkQuest(questID, title)
    if not API.IsReady() or type(questID) ~= "number" then return false end
    S.linkQuest(questID, title or questName(questID))
    return true
end

function API.ShareQuest(questID)
    if not API.IsReady() or type(questID) ~= "number" or not C.shareQuest then return false end
    C.shareQuest(questID)
    return true
end

function API.AbandonQuest(questID)
    if not API.IsReady() or type(questID) ~= "number" or not C.abandonQuest then return false end
    C.abandonQuest(questID)
    return true
end

function API.ToggleTrackQuest(questID)
    if type(questID) ~= "number" or not (S.onQuest and S.onQuest(questID)) then return false end
    local ST = C_SuperTrack
    if ST and ST.SetSuperTrackedQuestID and ST.GetSuperTrackedQuestID then
        local on = ST.GetSuperTrackedQuestID() == questID
        pcall(ST.SetSuperTrackedQuestID, on and 0 or questID)
        if not on then selectQuest(questID, false) end
    end
    return true
end

-- A companion's own section in the tracker (Monra UI: the beast a hunter is after). data = { header, title,
-- lines = { text, ... }, click = fn or nil, stop = fn }, nil takes it away. Nothing is saved: the companion sends it
-- again each session.
function API.SetExternalSection(key, data)
    if type(key) ~= "string" then return end
    ns.externalSections = ns.externalSections or {}
    ns.externalSections[key] = type(data) == "table" and data or nil
    if C.queueRender then C.queueRender() end
end

-- Whether such a section is seen: false while our tracker is switched off.
function API.ShowsExternalSections()
    local s = settings()
    return s ~= nil and s.enabled and true or false
end

-- fn() a moment after the arrow or the route changes.
function API.OnRouteChanged(fn)
    if ns.Arrow and ns.Arrow.OnState and type(fn) == "function" then ns.Arrow.OnState(fn) end
end
