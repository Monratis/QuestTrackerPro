-- Quest Tracker Pro, tracker: "Go there": the nearest place a quest needs the player now, as a waypoint.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, areaName, canTake, canon, field, here = S.QDB, S.areaName, S.canTake, S.canon, S.field, S.here
local objectiveDone, playerPos, pointTo, questieHidden, toWorld, tooHard = S.objectiveDone, S.playerPos, S.pointTo, S.questieHidden, S.toWorld, S.tooHard
local turnedIn, zone = S.turnedIn, S.zone

---------------------------------------------------------------------------
-- "Go there": the nearest place the quest needs the player now - an objective (its mobs, objects, the mobs and
-- chests its items come from, the explore spot), the turn-in once complete, or the quest giver before taking it.
---------------------------------------------------------------------------

-- The upgrade item: the item's own tooltip (stats, armor, everything the game shows) in a second tooltip beside
-- the quest's, with the upgrade below it - how big (Pawn, with its arrow), what it replaces, whether GearQuest
-- recommends getting it, and which quest of the chain gives it.
do
    local tip

    -- The upgrade lines, added to any tooltip.
    function C.addUpgradeLines(t, u, r, fromQuest)
        if not u then return end
        t:AddLine(" ")
        local scale = u.scale and ("  |cff8f949e(Pawn: " .. u.scale .. ")|r") or ""
        local head = u.needsTrain and L.QT_CARD_HEAD_TRAIN or L.QT_CARD_HEAD
        local hc = u.needsTrain and C.shop or C.done
        t:AddLine(head .. "  " .. (C.upgradeText(u) or "") .. scale, hc[1], hc[2], hc[3])
        if u.needsTrain then
            local where = C.trainInfo(u)
            if where then
                t:AddLine(L.QT_TRAIN_NEED:format(u.trainSkill or "?", where), C.warn[1], C.warn[2], C.warn[3], true)
            end
        end
        if u.gq then
            t:AddLine(L.QT_GQ_YES, C.accent[1], C.accent[2], C.accent[3], true)
        elseif u.gqKnown then
            t:AddLine(L.QT_GQ_NO, C.dim[1], C.dim[2], C.dim[3], true)
        end
        if fromQuest then
            t:AddLine(L.QT_CARD_FROM:format(field(QDB.Quest, fromQuest, "name") or ("#" .. fromQuest)),
                C.purple[1], C.purple[2], C.purple[3], true)
        end
        if r and r.choice then t:AddLine(L.QT_CARD_CHOICE, C.dim[1], C.dim[2], C.dim[3], true) end
    end

    local function placeCard(owner, preferred)
        if not (owner and owner:GetLeft() and owner:GetRight()) then return end
        local tipW = tip:GetWidth() or 0
        local tipH = tip:GetHeight() or 0
        local os = owner:GetEffectiveScale()
        local ts = tip:GetEffectiveScale()
        local us = UIParent:GetEffectiveScale()
        local uiW = (UIParent:GetWidth() or 0) * us
        local uiH = (UIParent:GetHeight() or 0) * us
        local ol = owner:GetLeft() * os
        local oright = owner:GetRight() * os
        local otop = (owner:GetTop() or 0) * os
        local obot = (owner:GetBottom() or 0) * os
        local needW = tipW * ts + 6
        local needH = tipH * ts + 6
        local fitsLeft = ol >= needW
        local fitsRight = (uiW - oright) >= needW
        tip:ClearAllPoints()
        -- Under the tooltip first (then above it), lined up with its outer edge: one column beside the tracker,
        -- not a row of three frames.
        local edge = preferred == "right" and "LEFT" or "RIGHT"
        local fitsAcross = (preferred == "right" and (uiW - ol) >= needW) or (preferred ~= "right" and oright >= needW)
        if fitsAcross then
            if obot >= needH then
                tip:SetPoint("TOP" .. edge, owner, "BOTTOM" .. edge, 0, -2)
                return
            elseif (uiH - otop) >= needH then
                tip:SetPoint("BOTTOM" .. edge, owner, "TOP" .. edge, 0, 2)
                return
            end
        end
        if preferred == "right" then
            if fitsRight then
                tip:SetPoint("TOPLEFT", owner, "TOPRIGHT", 4, 0)
                return
            elseif fitsLeft then
                tip:SetPoint("TOPRIGHT", owner, "TOPLEFT", -4, 0)
                return
            end
        else
            if fitsLeft then
                tip:SetPoint("TOPRIGHT", owner, "TOPLEFT", -4, 0)
                return
            elseif fitsRight then
                tip:SetPoint("TOPLEFT", owner, "TOPRIGHT", 4, 0)
                return
            end
        end
        if obot >= needH then
            tip:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -4)
        elseif (uiH - otop) >= needH then
            tip:SetPoint("BOTTOMLEFT", owner, "TOPLEFT", 0, 4)
        elseif ol >= (uiW - oright) then
            tip:SetPoint("TOPRIGHT", owner, "TOPLEFT", -4, 0)
        else
            tip:SetPoint("TOPLEFT", owner, "TOPRIGHT", 4, 0)
        end
    end

    -- side: "left" puts it left of the tooltip it goes with, "right" right of it (flipping if it would clamp onto owner).
    function C.showCard(owner, u, r, fromQuest, side)
        if not (u and r and r.itemID) then return end
        if not tip then
            tip = CreateFrame("GameTooltip", "QTPUpgradeTooltip", UIParent, "GameTooltipTemplate")
            tip:SetFrameStrata("TOOLTIP")
            GameTooltip:HookScript("OnHide", C.hideCard)
        end
        tip:SetOwner(UIParent, "ANCHOR_NONE")
        -- The exact reward from the quest log when there is one (random suffixes), else the item.
        local ok = false
        if r.index and tip.SetQuestLogItem and fromQuest == nil then
            ok = pcall(tip.SetQuestLogItem, tip, r.choice and "choice" or "reward", r.index, r.questID)
            ok = ok and tip:NumLines() > 0
        end
        if not ok then
            if u.link and tip.SetHyperlink then tip:SetHyperlink(u.link) else tip:SetItemByID(r.itemID) end
        end
        C.addUpgradeLines(tip, u, r, fromQuest)
        tip:ClearAllPoints()
        if side == "right" then
            tip:SetPoint("TOPLEFT", owner, "BOTTOMLEFT", 0, -2)
        else
            tip:SetPoint("TOPRIGHT", owner, "BOTTOMRIGHT", 0, -2)
        end
        tip:Show()
        placeCard(owner, side)
    end

    function C.hideCard()
        if tip then tip:Hide() end
    end
end

-- Hides the tooltip and the upgrade card beside it.
function C.hideTips()
    GameTooltip:Hide()
    C.hideCard()
end

do
    local MAX_POINTS = 600
    local cache = {} -- "questID:mode" -> groups
    local blizzCache, BLIZZ_AGAIN = {}, 10 -- the same for quests placed by the game's mark: { list, at } (seconds)

    -- A spawn list as points, with world positions worked out once.
    local function addSpawnList(pts, spawns)
        if type(spawns) ~= "table" then return end
        for area, coords in pairs(spawns) do
            local d = zone.dungeons[canon(area)]
            for _, c in ipairs(type(coords) == "table" and coords or C.none) do
                if #pts >= MAX_POINTS then return end
                if type(c) == "table" and c[1] then
                    local p
                    if c[1] >= 0 and c[2] then
                        p = { area = area, x = c[1], y = c[2] }
                    elseif c[1] < 0 and d and type(d[4]) == "table" and d[4][1] then
                        -- Inside a dungeon: its entrance.
                        local en = d[4][1]
                        if en[1] and en[2] and en[3] then p = { area = en[1], x = en[2], y = en[3] } end
                    end
                    if p then
                        if c[1] < 0 then p.entrance = true end -- (stands for a place inside the dungeon)
                        p.map = zone.areaToMap[p.area] or zone.areaToMap[canon(p.area)]
                        if p.map then p.cont, p.wx, p.wy = toWorld(p.map, p.x, p.y) end
                        pts[#pts + 1] = p
                        if c[1] < 0 then break end
                    end
                end
            end
        end
    end

    -- Patrol routes ({ [area] = { { {x, y}, ... }, ... } } in percent) as { map, pts = { {x, y} (0..1) } }.
    local function addPaths(paths, routes)
        if type(routes) ~= "table" then return end
        for area, list in pairs(routes) do
            local m = zone.areaToMap[area] or zone.areaToMap[canon(area)]
            if m and type(list) == "table" then
                for _, route in ipairs(list) do
                    if type(route) == "table" then
                        local pts = {}
                        for _, c in ipairs(route) do
                            if type(c) == "table" and c[1] and c[2] and c[1] >= 0 then
                                pts[#pts + 1] = { c[1] / 100, c[2] / 100 }
                            end
                        end
                        if #pts >= 2 then paths[#paths + 1] = { map = m, pts = pts } end
                    end
                end
            end
        end
    end

    -- Where a quest is done, in groups: { key = the objective's name (to skip it once finished), label, pts,
    -- paths (where its NPCs walk) }.
    local function groups(questID, mode)
        -- An item to get before the objective can be done (C.sourceSteps): its places are part of the answer, so
        -- the answers with and without it are kept apart.
        local missingKey, missing = "", nil
        if mode == "objective" and C.missingSteps then missingKey, missing = C.missingSteps(questID) end
        local ck = questID .. ":" .. mode .. ":" .. missingKey
        local list = cache[ck]
        if list then return list end
        local b = blizzCache[ck]
        if b and GetTime() - b.at < BLIZZ_AGAIN then return b.list end
        list = {}
        -- match: the objective as the party protocol names it ("m:npcID", "o:objectID", "i:itemID").
        local function group(key, label, match)
            local g = { key = key, label = label or key, pts = {}, npcs = {}, paths = {}, match = match }
            list[#list + 1] = g
            return g
        end
        -- notMob: a vendor or quest giver, not a mob the objective is done on.
        local function entity(g, ent, id, notMob)
            if not id then return end
            addSpawnList(g.pts, field(ent, id, "spawns"))
            addPaths(g.paths, field(ent, id, "waypoints"))
            if ent == QDB.Npc and not notMob then g.npcs[id] = true end
        end
        if mode == "giver" or mode == "turnin" then
            local by = field(QDB.Quest, questID, mode == "giver" and "startedBy" or "finishedBy")
            if type(by) == "table" then
                for _, id in ipairs(by[1] or {}) do entity(group(nil, field(QDB.Npc, id, "name")), QDB.Npc, id) end
                for _, id in ipairs(by[2] or {}) do entity(group(nil, field(QDB.Object, id, "name")), QDB.Object, id) end
                -- A quest an item starts (a dropped note, a map): where the item comes from.
                if mode == "giver" then
                    for _, id in ipairs(by[3] or {}) do
                        local g = group(nil, field(QDB.Item, id, "name"))
                        local from = C.stepSource(id) or id
                        local npcs = field(QDB.Item, from, "npcDrops") or C.none
                        for i = 1, math.min(#npcs, 15) do entity(g, QDB.Npc, npcs[i]) end
                        local objects = field(QDB.Item, from, "objectDrops") or C.none
                        for i = 1, math.min(#objects, 10) do entity(g, QDB.Object, objects[i]) end
                    end
                end
            end
        else
            local o = field(QDB.Quest, questID, "objectives")
            if type(o) == "table" then
                for _, e in ipairs(o[1] or {}) do
                    local n = field(QDB.Npc, e[1], "name")
                    entity(group(n, nil, "m:" .. tostring(e[1])), QDB.Npc, e[1])
                end
                for _, e in ipairs(o[2] or {}) do
                    local n = field(QDB.Object, e[1], "name")
                    entity(group(n, nil, "o:" .. tostring(e[1])), QDB.Object, e[1])
                end
                for _, e in ipairs(o[3] or {}) do
                    local item = field(QDB.Item, e[1], "name")
                    local g = group(item, nil, "i:" .. tostring(e[1]))
                    local npcs = field(QDB.Item, e[1], "npcDrops") or {}
                    for i = 1, math.min(#npcs, 15) do entity(g, QDB.Npc, npcs[i]) end
                    local objects = field(QDB.Item, e[1], "objectDrops") or {}
                    for i = 1, math.min(#objects, 10) do entity(g, QDB.Object, objects[i]) end
                    -- Bought, not dropped: the vendors.
                    if #g.pts == 0 then
                        local vendors = field(QDB.Item, e[1], "vendors") or {}
                        local n = 0
                        for i = 1, math.min(#vendors, 60) do
                            if n < 10 and C.friendlyNpc(vendors[i]) then
                                n = n + 1
                                entity(g, QDB.Npc, vendors[i], true)
                            end
                        end
                    end
                end
                for _, e in ipairs(o[5] or {}) do
                    local g = group(type(e[3]) == "string" and e[3] or field(QDB.Npc, e[2], "name"), nil,
                        "m:" .. tostring(e[2]))
                    for _, npc in ipairs(e[1] or {}) do entity(g, QDB.Npc, npc) end
                    entity(g, QDB.Npc, e[2])
                end
            end
            local trigger = field(QDB.Quest, questID, "triggerEnd")
            if type(trigger) == "table" then addSpawnList(group(trigger[1]).pts, trigger[2]) end
            for _, e in ipairs(field(QDB.Quest, questID, "extraObjectives") or {}) do
                addSpawnList(group(nil, type(e[3]) == "string" and e[3] or nil).pts, e[1])
            end
            -- Objectives the database has no place for: the places of PlacesData.lua (C.PLACES first), matched to
            -- the log's objectives by index. A place to use an item is routed only while the player has it.
            local places = C.PLACES[questID] or (ns.PlacesData and ns.PlacesData[questID])
            if places then
                local objs = C_QuestLog.GetQuestObjectives(questID)
                if not (objs and objs[1]) then
                    -- (not in the log, or its text not loaded yet: asked again next time)
                    return list
                end
                for oi, pl in pairs(places) do
                    local o = objs[oi]
                    local text = o and o.text and o.text:gsub("^%d+/%d+%s*", ""):gsub(":?%s*%d+/%d+$", "")
                    if text and text ~= "" then
                        local low = C.lower(text)
                        local covered = false
                        for _, g in ipairs(list) do
                            if #g.pts > 0 and g.key and low:find(C.lower(g.key), 1, true) then
                                covered = true
                                break
                            end
                        end
                        if not covered then
                            local g = group(text)
                            g.manual, g.item = true, pl[3]
                            for sx, sy in pl[2]:gmatch("([%d%.]+),([%d%.]+)") do
                                local p = { map = pl[1], x = tonumber(sx), y = tonumber(sy) }
                                p.cont, p.wx, p.wy = toWorld(p.map, p.x, p.y)
                                g.pts[#g.pts + 1] = p
                            end
                        end
                    end
                end
            end
        end
        -- The item still to get: where it comes from, and not yet the object it is used on.
        local fetched
        for _, id in ipairs(missing or C.none) do
            local g = group(field(QDB.Item, id, "name"), nil, "i:" .. tostring(id))
            local from = C.stepSource(id) or id
            local objects = field(QDB.Item, from, "objectDrops") or {}
            for i = 1, math.min(#objects, 10) do
                entity(g, QDB.Object, objects[i])
                fetched = fetched or {}
                fetched["o:" .. tostring(objects[i])] = true
            end
            local npcs = field(QDB.Item, from, "npcDrops") or {}
            for i = 1, math.min(#npcs, 15) do entity(g, QDB.Npc, npcs[i]) end
            if #g.pts == 0 then
                local n = 0
                local vendors = field(QDB.Item, from, "vendors") or C.none
                for i = 1, math.min(#vendors, 60) do
                    if n < 10 and C.friendlyNpc(vendors[i]) then
                        n = n + 1
                        entity(g, QDB.Npc, vendors[i], true)
                    end
                end
            end
            if #g.pts > 0 then g.step = true end
        end
        local stepPlaced = false
        for _, g in ipairs(list) do stepPlaced = stepPlaced or g.step end
        if stepPlaced then
            for i = #list, 1, -1 do
                local m = list[i].match
                -- (an objective item made at an object - the joined pendant at the shrine - waits the same way)
                local madeAt = m and m:sub(1, 2) == "i:"
                    and not next(field(QDB.Item, tonumber(m:sub(3)), "npcDrops") or C.none)
                if not list[i].step and m and (m:sub(1, 2) == "o:" or madeAt) and not (fetched and fetched[m]) then
                    table.remove(list, i)
                end
            end
        end
        -- Nothing in the database (a quest Forever added, or one with no places): where the game itself marks it -
        -- its objective while open, its turn-in once complete. Not cached: the game's mark moves on with the quest,
        -- and is read again after a while.
        local any = false
        for _, g in ipairs(list) do
            if #g.pts > 0 then any = true break end
        end
        if not any and (mode == "objective" or mode == "turnin") and C.blizzPoint then
            local complete = C_QuestLog.IsComplete and C_QuestLog.IsComplete(questID)
            if (mode == "turnin") == (complete and true or false) then
                local bp = C.blizzPoint(questID)
                if bp then
                    local p = { map = bp.map, x = bp.x, y = bp.y }
                    p.cont, p.wx, p.wy = toWorld(p.map, p.x, p.y)
                    if p.cont then
                        local g = group(nil, C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID))
                        g.game = true
                        g.pts[1] = p
                        blizzCache[ck] = { list = list, at = GetTime() }
                        return list
                    end
                end
            end
            blizzCache[ck] = { list = list, at = GetTime() }
            return list
        end
        cache[ck] = list
        return list
    end

    C.questGroups = groups

    -- The nearest point still to be done: point, label, distance in yards (nil when it cannot be told).
    -- (runs for every quest on every tracker pass over up to MAX_POINTS points a group: squared distances, the
    -- square root once at the end, and each point's zone worked out once)
    local function nearest(questID, mode, pos)
        local best, bestLabel, bestD, bestRank, bestG
        local cont, px, py, pmap, pwx, pwy
        if pos then
            cont, pmap, px, py, pwx, pwy = pos.cont, pos.map, pos.x, pos.y, pos.wx, pos.wy
        end
        local hereArea = here.area
        for _, g in ipairs(groups(questID, mode)) do
            if not (mode == "objective" and g.key and objectiveDone(questID, g.key)) then
                for _, p in ipairs(g.pts) do
                    local d, rank
                    if cont and p.cont == cont then
                        local dx, dy = p.wx - pwx, p.wy - pwy
                        d, rank = dx * dx + dy * dy, 0
                    elseif pos and p.map == pmap then
                        local dx, dy = p.x - px, p.y - py
                        d, rank = (dx * dx + dy * dy) * 1600, 1
                    else
                        if bestRank and bestRank < 2 then
                            rank = 3 -- (never better than a point with a distance)
                        else
                            local ca = p.canon
                            if ca == nil then
                                ca = canon(p.area) or false
                                p.canon = ca
                            end
                            rank = (ca or nil) == hereArea and 2 or 3
                        end
                    end
                    if not bestRank or rank < bestRank or (rank == bestRank and d and (not bestD or d < bestD)) then
                        best, bestLabel, bestD, bestRank, bestG = p, g.label, d, rank, g
                    end
                end
            end
        end
        return best, bestLabel, bestD and math.sqrt(bestD), bestG
    end

    -- "Tanaris  67, 22  340 yd" for the nearest place of a quest (mode as for nearest), as the look asks (C.loc);
    -- nil when the look shows none or no place is known.
    function C.locText(questID, mode, pos)
        local want = C.loc
        if not want then return nil end
        local p, _, d = nearest(questID, mode, pos or C.sortPos or playerPos())
        if not p then return nil end
        local parts = {}
        if want.zone then
            local info = p.map and C_Map.GetMapInfo and C_Map.GetMapInfo(p.map)
            local zone = info and info.name or (p.area and areaName(canon(p.area)))
            if zone then parts[#parts + 1] = zone end
        end
        if want.coords and p.x and p.y and p.x >= 0 then parts[#parts + 1] = ("%.0f, %.0f"):format(p.x, p.y) end
        if want.dist and d then parts[#parts + 1] = L.QT_LOC_YARDS:format(math.floor(d + 0.5)) end
        if #parts == 0 then return nil end
        return table.concat(parts, "  ")
    end

    -- A waypoint to the nearest spawn of one mob.
    function C.goNpc(npc, title) return C.goEntity(QDB.Npc, npc, title) end

    -- The same for an NPC or an object (ent = QDB.Npc or QDB.Object): the nearest spawn.
    function C.goEntity(ent, npc, title)
        local pts = {}
        addSpawnList(pts, field(ent, npc, "spawns"))
        local pos = playerPos()
        local best, bestD
        for _, p in ipairs(pts) do
            local d
            if pos and pos.cont and p.cont == pos.cont then
                d = math.sqrt((p.wx - pos.wx) ^ 2 + (p.wy - pos.wy) ^ 2)
            else
                d = canon(p.area) == here.area and 1e6 or 1e9
            end
            if not bestD or d < bestD then best, bestD = p, d end
        end
        if not best then
            ns.say(L.QT_GO_NONE)
            return
        end
        local name = field(ent, npc, "name") or "?"
        pointTo(best.area, best.x, best.y, name .. (title and (" - " .. title) or ""))
        ns.say(L.QT_GO_SET:format(name, areaName(canon(best.area)), best.x, best.y))
    end

    -- How far the player is from the next thing to do for a quest (yards), or nil when unknown.
    function C.questDistance(questID, mode, pos)
        local _, _, d = nearest(questID, mode, pos)
        return d
    end

    -- The nearest spot still to do for a quest in the log (the turn-in once it is complete, or the giver if not taken): { area, x, y, map }.
    function C.nextStep(questID)
        local pos = playerPos()
        if S.onQuest and not S.onQuest(questID) then
            return nearest(questID, "giver", pos)
        end
        local complete = C_QuestLog.IsComplete(questID)
        local p = nearest(questID, complete and "turnin" or "objective", pos)
        if not p and not complete then p = nearest(questID, "turnin", pos) end
        return p
    end

    -- Where a quest is still to be done (the turn-in once complete, or the giver if not taken): { { label, pts, paths } },
    -- complete.
    function C.questAreas(questID)
        if S.onQuest and not S.onQuest(questID) then
            local out = {}
            for _, g in ipairs(groups(questID, "giver")) do
                out[#out + 1] = { label = g.label, pts = g.pts, paths = g.paths }
            end
            return out, false
        end
        local complete = C_QuestLog.IsComplete(questID)
        local out = {}
        for _, g in ipairs(groups(questID, complete and "turnin" or "objective")) do
            if complete or not (g.key and objectiveDone(questID, g.key)) then
                out[#out + 1] = { label = g.label, pts = g.pts, paths = g.paths }
            end
        end
        return out, complete
    end

    -- mode: "objective", "turnin" or "giver". Says where it points to.
    local goThere
    function C.goThere(questID, mode, title)
        if mode == "giver" then return goThere(questID, mode, title) end
        C.forQuest(questID, goThere, questID, mode, title)
    end
    function goThere(questID, mode, title)
        if mode == "objective" then
            local game = C.blizzPoint(questID)
            if game then
                C.waypoint(game.map, game.x, game.y, title)
                ns.say(L.QT_GO_POINT:format(title or "?"))
                return
            end
        end
        local p, label, _, g = nearest(questID, mode, playerPos())
        if not p then
            ns.say(L.QT_GO_NONE)
            return
        end
        -- (the waypoint is for that one objective: the arrow lets go once it is finished, not when another one is)
        if mode == "objective" and g and g.key then
            local low = C.lower(g.key)
            for i, o in ipairs(C_QuestLog.GetQuestObjectives(questID) or C.none) do
                if o.text and C.lower(o.text):find(low, 1, true) then
                    C.waypointObjective = i
                    break
                end
            end
        end
        label = label or title or ""
        pointTo(p.area, p.x, p.y, label .. (title and title ~= label and (" - " .. title) or ""))
        ns.say(L.QT_GO_SET:format(label, areaName(canon(p.area)), p.x, p.y))
    end

    -----------------------------------------------------------------------
    -- "Turn in first": finished quests whose turn-in is worth the trip now rather than more questing - it is on
    -- the way, nothing is left to do here, it levels the player up, or it opens the next quests of a chain.
    -----------------------------------------------------------------------
    local HUB_YARDS = 120     -- turn-ins this close together are one stop
    local NEAR_STOP = 250     -- a stop this close is always worth it
    local LEVEL_TRIP = 1500   -- how far a level-up is worth walking
    local CHAIN_TRIP = 1000   -- how far follow-up quests are worth walking
    local MANY_TRIP = 700     -- how far a stop with MANY_QUESTS is worth walking
    local MANY_QUESTS = 3

    local function rewardXP(id)
        if not GetQuestLogRewardXP then return 0 end
        local ok, xp = pcall(GetQuestLogRewardXP, id)
        return ok and type(xp) == "number" and xp or 0
    end

    local function yardsApart(a, b)
        if a.cont and a.cont == b.cont then return math.sqrt((a.wx - b.wx) ^ 2 + (a.wy - b.wy) ^ 2) end
        if a.map and a.map == b.map then return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) * 40 end
        return nil
    end

    -- Quests that become available once the stop's quests are turned in (at the new level): ids to do now,
    -- ids too hard yet (to take along for later).
    local function followUps(stop, level)
        local hidden = questieHidden()
        local marked = {}
        for _, r in ipairs(stop.quests) do
            if not turnedIn[r.id] then
                turnedIn[r.id] = true
                marked[#marked + 1] = r.id
            end
        end
        local out, later, seen = {}, {}, {}
        local ok, err = pcall(function()
            for _, r in ipairs(stop.quests) do
                for _, n in ipairs(C.nextOf(r.id)) do
                    if not seen[n] then
                        seen[n] = true
                        if canTake(n, level, hidden) then
                            if tooHard(field(QDB.Quest, n, "questLevel"), level) then
                                later[#later + 1] = n
                            else
                                out[#out + 1] = n
                            end
                        end
                    end
                end
            end
        end)
        for _, id in ipairs(marked) do turnedIn[id] = nil end
        if not ok then geterrorhandler()(err) end
        return out, later
    end

    -- Quests of this area that open at the next level (counted once per area and level).
    local newCache = {}
    function C.forgetNewAtLevel()
        wipe(newCache)
    end
    local function newAtLevel(level)
        local list = C.index and here.area and C.index[here.area]
        if not list then return 0 end
        local key = here.area .. ":" .. level
        if newCache[key] then return newCache[key] end
        local hidden, n = questieHidden(), 0
        for _, id in ipairs(list) do
            local req = field(QDB.Quest, id, "requiredLevel")
            if req == level and canTake(id, level, hidden)
                and not tooHard(field(QDB.Quest, id, "questLevel"), level) then
                n = n + 1
            end
        end
        newCache[key] = n
        return n
    end

    -- all: every quest of the log (with .complete), mine: the quests here (with .dist to their next objective).
    -- Returns nil, or { key, point, name, dist, quests = { { id, title } }, xp, reasons = { text }, next = { ids } }.
    function C.turnInAdvice(all, mine, pos)
        if here.inInstance or not pos then return nil end
        local level = UnitLevel("player")
        -- Finished quests with a turn-in point the distance to is known.
        local ready = {}
        for _, e in ipairs(all) do
            if e.complete then
                local p, label, d, g = nearest(e.id, "turnin", pos)
                if p and d and here.area and canon(p.area) == here.area then
                    ready[#ready + 1] = { id = e.id, title = e.info.title or ("#" .. e.id), p = p, label = label, d = d,
                        npc = g and next(g.npcs) }
                end
            end
        end
        if #ready == 0 then return nil end
        table.sort(ready, function(a, b) return a.d < b.d end)
        -- Stops: the nearest turn-in left, with every other one close to it.
        local stops, taken = {}, {}
        for i, r in ipairs(ready) do
            if not taken[i] then
                local stop = { point = r.p, name = r.label, dist = r.d, npc = r.npc, quests = {} }
                for j = i, #ready do
                    local o = ready[j]
                    local apart = not taken[j] and yardsApart(r.p, o.p)
                    if apart and apart <= HUB_YARDS then
                        taken[j] = true
                        stop.quests[#stop.quests + 1] = { id = o.id, title = o.title }
                    end
                end
                stops[#stops + 1] = stop
            end
        end
        -- The open work here: the nearest objective still to do (quests too hard yet do not count).
        local openD, open = nil, 0
        for _, e in ipairs(mine) do
            if not e.complete and not e.later then
                open = open + 1
                if e.dist and (not openD or e.dist < openD) then openD = e.dist end
            end
        end
        local maxLevel = GetMaxPlayerLevel and GetMaxPlayerLevel() or 60
        local xpLeft = (UnitXPMax("player") or 0) - (UnitXP("player") or 0)
        local best, bestScore
        for _, stop in ipairs(stops) do
            local xp = 0
            for _, q in ipairs(stop.quests) do xp = xp + rewardXP(q.id) end
            stop.xp = xp
            local levelUp = level < maxLevel and xp > 0 and xpLeft > 0 and xp >= xpLeft
            stop.next, stop.later = followUps(stop, levelUp and level + 1 or level)
            local reasons, d, n = {}, stop.dist, #stop.quests
            if d <= NEAR_STOP or (openD and d < openD) then
                reasons[#reasons + 1] = L.QT_TURNIN_WAY
            elseif open == 0 then
                reasons[#reasons + 1] = L.QT_TURNIN_NOTHING
            end
            if levelUp and (#reasons > 0 or d <= LEVEL_TRIP) then
                local new = newAtLevel(level + 1)
                reasons[#reasons + 1] = new > 0 and L.QT_TURNIN_LEVEL_NEW:format(level + 1, new)
                    or L.QT_TURNIN_LEVEL:format(level + 1)
            end
            if #stop.next > 0 and (#reasons > 0 or d <= CHAIN_TRIP) then
                reasons[#reasons + 1] = L.QT_TURNIN_CHAIN:format(#stop.next)
            end
            if n >= MANY_QUESTS and (#reasons > 0 or d <= MANY_TRIP) then
                reasons[#reasons + 1] = L.QT_TURNIN_MANY:format(n)
            end
            if #reasons > 0 then
                stop.reasons = reasons
                -- Worth more the more it brings, less the farther it is.
                local score = (n + #stop.next * 2 + (levelUp and 4 or 0) + #reasons) / (1 + d / 300)
                if not bestScore or score > bestScore then best, bestScore = stop, score end
            end
        end
        if not best then return nil end
        local ids = {}
        for _, q in ipairs(best.quests) do ids[#ids + 1] = q.id end
        table.sort(ids)
        best.key = table.concat(ids, ",")
        return best
    end
end

