-- Quest Tracker Pro: the ways to jump - the Hearthstone (where it is bound), a shaman's Astral Recall, a mage's
-- and a druid's teleports, an engineer's transporters - only the ones the character has and can use now.
-- The tracker's turn-in section says "Hearth to <town>" (or the teleport's name) when finished quests wait where
-- one of them lands; Walk.lua takes them into travel times (the arrow says to use one when that is much quicker),
-- and Route.lua into the first leg of the route.
--
-- Where the inn is: the game only names it (GetBindLocation). The place is learned once per character: where the
-- player stands when binding (HEARTHSTONE_BOUND), or where the Hearthstone took them (a moment after it was cast,
-- or after the loading screen). Before either, the innkeeper of that name is looked for in the quest database (over
-- frames, out of combat). It is kept with the name and used only while the name still matches. Where a teleport lands
-- is known beforehand and corrected the first time it is used.
--
--   ns.Hearth.Advice(all, mine, pos) -> nil or { name, spell (nil for the Hearthstone), quests = { { id, title } },
--     xp, levelUp }
--   ns.Hearth.Options() -> { { key, spell (name, nil for the Hearthstone), place, cont, wx, wy, sec, cost, long,
--     radius } } usable now
--     all: the quest log entries (id, complete, info), mine: the quests here (complete, later), pos: playerPos()
-- Cost: one pass over the finished quests' turn-in points (kept by the tracker) per redraw; nothing per frame.
local _, ns = ...

local H = {}
ns.Hearth = H

local HEARTHSTONE = 6948
local HEARTH_SPELL = 8690
local ASTRAL_RECALL = 556  -- the shaman's own way to the same inn
local NEAR_BIND = 250      -- yards: a turn-in this close to the inn is done after hearthing
local NEAR_CITY = 1200     -- yards: a city teleport lands in the middle of one: its turn-ins are all around
local CAST = 15            -- seconds: casting and the loading screen
local FAR = 1000           -- yards: closer than this the player can walk
local MIN_QUESTS = 2       -- turn-ins that make it worth it (or one that gives the level)
local BUSY_QUESTS = 4      -- with quests still open here, only this many make it worth leaving

local secret = rawget(_G, "issecretvalue")

local function db()
    local d = rawget(_G, "QuestTrackerProDB")
    return type(d) == "table" and d or nil
end

local function bindName()
    if type(GetBindLocation) ~= "function" then return nil end
    local ok, name = pcall(GetBindLocation)
    if not ok or type(name) ~= "string" or name == "" or (secret and secret(name)) then return nil end
    return name
end

-- The learned inn, while the Hearthstone is still bound there.
local function bindSpot()
    local d = db()
    local b = d and d.bind
    if type(b) ~= "table" or not (b.cont and b.wx and b.wy) then return nil end
    if b.name ~= bindName() then return nil end
    return b
end

local function learn()
    local d = db()
    local name = bindName()
    local pos = ns.QT and ns.QT.playerPos and ns.QT.playerPos()
    if not (d and name and pos and pos.cont and pos.wx) then return false end
    if IsInInstance and IsInInstance() then return false end
    d.bind = { name = name, cont = pos.cont, wx = pos.wx, wy = pos.wy, map = pos.map, x = pos.x, y = pos.y }
    return true
end

---------------------------------------------------------------------------
-- The inn not learned yet: the innkeeper standing in the place of that name (over frames: thousands of NPCs)
---------------------------------------------------------------------------
local SCAN = 800 -- NPCs looked at a frame
local searched = {} -- bind name -> true: looked for this session

local function areaName(id)
    if not (C_Map and C_Map.GetAreaInfo) then return nil end
    local ok, n = pcall(C_Map.GetAreaInfo, id)
    return ok and n or nil
end

local function standsIn(map, x, y, name)
    local ok, ids = pcall(C_MapExplorationInfo.GetExploredAreaIDsAtPosition, map, CreateVector2D(x / 100, y / 100))
    for _, id in ipairs(ok and type(ids) == "table" and ids or {}) do
        if areaName(id) == name then return true end
    end
    return false
end

local function findInn()
    local name = bindName()
    if not name or searched[name] or bindSpot() then return end
    local QT = ns.QT
    local QDB = QT and QT.db
    local flag = QDB and QDB.Enum and QDB.Enum.npcFlags and QDB.Enum.npcFlags.INNKEEPER
    if not (flag and QDB.Npc and QDB.Npc.GetAllIds and QT.field and QT.zone and QT.zone.areaToMap and QT.toWorld
        and C_MapExplorationInfo and C_MapExplorationInfo.GetExploredAreaIDsAtPosition and CreateVector2D and C_Timer) then
        return
    end
    local ok, all = pcall(QDB.Npc.GetAllIds)
    if not ok or type(all) ~= "table" then return end
    searched[name] = true
    -- (a set instead of a list: its keys are the ids)
    local ids = all
    if #all == 0 and next(all) then
        ids = {}
        for id in pairs(all) do ids[#ids + 1] = id end
    end
    local i = 1
    local function step()
        if bindName() ~= name or bindSpot() then return end
        if InCombatLockdown and InCombatLockdown() then
            C_Timer.After(1, step)
            return
        end
        local last = math.min(#ids, i + SCAN - 1)
        for k = i, last do
            local f = QT.field(QDB.Npc, ids[k], "npcFlags")
            if type(f) == "number" and bit.band(f, flag) ~= 0 then
                for area, coords in pairs(QT.field(QDB.Npc, ids[k], "spawns") or {}) do
                    local c = type(coords) == "table" and coords[1]
                    local map = QT.zone.areaToMap[area]
                    if map and type(c) == "table" and c[1] and c[1] >= 0 and c[2] and standsIn(map, c[1], c[2], name) then
                        local cont, wx, wy = QT.toWorld(map, c[1], c[2])
                        local d = db()
                        if cont and wx and d then
                            d.bind = { name = name, cont = cont, wx = wx, wy = wy, map = map, x = c[1], y = c[2] }
                            if ns.QT_Refresh then ns.QT_Refresh() end
                            return
                        end
                    end
                end
            end
        end
        i = last + 1
        if i <= #ids then C_Timer.After(0, step) end
    end
    step()
end

local function offCooldown(ok, start, duration)
    if not ok or type(start) ~= "number" or (secret and secret(start)) then return false end
    if start == 0 or type(duration) ~= "number" then return true end
    if secret and secret(duration) then return false end
    return start + duration - GetTime() <= 60
end

local function knows(spell)
    for _, fn in ipairs({ rawget(_G, "IsSpellKnown"), rawget(_G, "IsPlayerSpell") }) do
        local ok, known = pcall(fn, spell)
        if ok and known then return true end
    end
    return false
end

local function spellReady(spell)
    local cd = rawget(_G, "GetSpellCooldown")
    if cd then return offCooldown(pcall(cd, spell)) end
    if not (C_Spell and C_Spell.GetSpellCooldown) then return false end
    local ok, t = pcall(C_Spell.GetSpellCooldown, spell)
    return ok and type(t) == "table" and offCooldown(true, t.startTime, t.duration) or false
end

-- A teleport that cannot be cast for want of its reagent (the game greys it out). Out of mana counts as ready (a
-- drink), and so does a druid in a form.
local function hasReagent(spell)
    local usable = (C_Spell and C_Spell.IsSpellUsable) or rawget(_G, "IsUsableSpell")
    if not usable then return true end
    if GetShapeshiftForm and (GetShapeshiftForm() or 0) > 0 then return true end
    local ok, yes, noMana = pcall(usable, spell)
    return not ok or yes or noMana or false
end

local function itemReady(item)
    if type(GetItemCount) == "function" and (GetItemCount(item) or 0) < 1 then return false end
    local cd = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
    return type(cd) ~= "function" or offCooldown(pcall(cd, item))
end

local function spellName(spell)
    if C_Spell and C_Spell.GetSpellName then
        local ok, n = pcall(C_Spell.GetSpellName, spell)
        if ok and n then return n end
    end
    local ok, n = pcall(rawget(_G, "GetSpellInfo"), spell)
    return ok and n or nil
end

local function itemName(item)
    local fn = (C_Item and C_Item.GetItemNameByID) or rawget(_G, "GetItemInfo")
    local ok, n = pcall(fn, item)
    return ok and n or nil
end

-- Where each lands (world yards, as QT.toWorld gives them); `area` names the place. Dalaran (Forever's own): at its
-- skycutter, until the first teleport there shows the real spot.
local TELEPORTS = {
    { spell = 3561, area = 1519, cont = 0, wx = -9016, wy = 875 },   -- Stormwind
    { spell = 3562, area = 1537, cont = 0, wx = -4614, wy = -915 },  -- Ironforge
    { spell = 3563, area = 1497, cont = 0, wx = 1773, wy = 61 },     -- Undercity
    { spell = 3565, area = 1657, cont = 1, wx = 9661, wy = 2514 },   -- Darnassus
    { spell = 3566, area = 1638, cont = 1, wx = -965, wy = 283 },    -- Thunder Bluff
    { spell = 3567, area = 1637, cont = 1, wx = 1676, wy = -4315 },  -- Orgrimmar
    { spell = 1297659, area = 279, cont = 0, wx = 545, wy = 424 },   -- Dalaran
    { spell = 1297660, area = 279, cont = 0, wx = 545, wy = 424 },
    { spell = 1308652, area = 279, cont = 0, wx = 545, wy = 424 },
    { spell = 18960, area = 493, cont = 1, wx = 7992, wy = -2680 },  -- Moonglade (druid)
}
local GADGETS = {
    { item = 18986, spell = 23489, area = 440, cont = 1, wx = -7109, wy = -3825 }, -- Gadgetzan
    { item = 18984, spell = 23486, area = 618, cont = 1, wx = 6755, wy = -4662 },  -- Everlook
}

-- cost: seconds it counts as in travel times - the cast, and what using it up is worth (the Hearthstone's hour must
-- save minutes of walking; a teleport with no cooldown only its mana and rune). long: kept for turn-ins.
local function option(t, spell, penalty, long, sname)
    local d = db()
    local at = d and d.landed and d.landed[t.spell] or t
    return { key = t.spell, spell = spell, spellID = not t.item and t.spell or nil, spellName = sname,
        itemID = t.item, place = areaName(t.area) or spell, cont = at.cont, wx = at.wx, wy = at.wy,
        sec = CAST, cost = CAST + penalty, long = long, radius = NEAR_CITY }
end

local options, optionsAt
local function gather()
    local out = {}
    local bind = bindSpot()
    if not bind then findInn() end
    if bind then
        local function inn(key, spell, penalty, long, itemID, spellID, sname)
            out[#out + 1] = { key = key, spell = spell, itemID = itemID, spellID = spellID, spellName = sname,
                place = bind.name, cont = bind.cont, wx = bind.wx, wy = bind.wy,
                sec = CAST, cost = CAST + penalty, long = long, radius = NEAR_BIND }
        end
        -- (a shaman's own way first: the Hearthstone's hour is kept)
        if knows(ASTRAL_RECALL) and spellReady(ASTRAL_RECALL) then
            local sn = spellName(ASTRAL_RECALL)
            inn("astral", sn or "Astral Recall", 45, false, nil, ASTRAL_RECALL, sn)
        end
        if itemReady(HEARTHSTONE) then inn("hearth", nil, 150, true, HEARTHSTONE) end
    end
    for _, t in ipairs(TELEPORTS) do
        if knows(t.spell) and spellReady(t.spell) and hasReagent(t.spell) then
            local sn = spellName(t.spell)
            out[#out + 1] = option(t, sn or "Teleport", 20, false, sn)
        end
    end
    for _, t in ipairs(GADGETS) do
        if type(GetItemCount) == "function" and itemReady(t.item) then
            out[#out + 1] = option(t, itemName(t.item) or "Transporter", 90, true)
        end
    end
    return out
end

-- (asked by every travel time: gathered once a second at most)
function H.Options()
    local settings = ns.QT and ns.QT.settings and ns.QT.settings()
    if settings and settings.hearthHint == false then return {} end
    local now = GetTime()
    if not options or now - optionsAt >= 1 or now < optionsAt then
        options, optionsAt = gather(), now
    end
    return options
end

function H.Forget() options = nil end

-- What can be used now, as text: changes when a cooldown ends or starts.
function H.Ready()
    H.Forget()
    local t = {}
    for _, o in ipairs(H.Options()) do t[#t + 1] = tostring(o.key) end
    return table.concat(t, ",")
end

-- The spells that take the player to the inn.
local hearthSpell
local function isHearth(spellID)
    if spellID == HEARTH_SPELL or spellID == ASTRAL_RECALL then return true end
    if hearthSpell == nil then
        local ok, _, sid = pcall((C_Item and C_Item.GetItemSpell) or GetItemSpell or function() end, HEARTHSTONE)
        hearthSpell = ok and type(sid) == "number" and sid or false
    end
    return hearthSpell and spellID == hearthSpell or false
end

local function apart(a, b)
    if a.cont ~= b.cont then return nil end
    local dx, dy = a.wx - b.wx, a.wy - b.wy
    return math.sqrt(dx * dx + dy * dy)
end

local function rewardXP(id)
    if type(GetQuestLogRewardXP) ~= "function" then return 0 end
    local ok, xp = pcall(GetQuestLogRewardXP, id)
    if not ok or type(xp) ~= "number" or (secret and secret(xp)) then return 0 end
    return xp
end

-- The finished quests turned in where way `o` lands, when it is worth using.
local function there(o, all, mine, pos, skip)
    local d = apart(pos, o)
    if d and d < FAR then return nil end
    local quests, xp = {}, 0
    local QT = ns.QT
    for _, e in ipairs(all) do
        -- (a quest with another ender close by is turned in on foot)
        local close = QT.distance and QT.distance(e.id, "turnin", pos)
        if e.complete and not (skip and skip[e.id]) and not (close and close < FAR) then
            local near = false
            for _, g in ipairs(QT.groups(e.id, "turnin")) do
                for _, p in ipairs(g.pts) do
                    -- (a dungeon's entrance stands for an NPC inside it: not at the inn)
                    local yd = p.cont and p.wx and not p.entrance and apart(p, o)
                    if yd and yd <= o.radius then
                        near = true
                        break
                    end
                end
                if near then break end
            end
            if near then
                quests[#quests + 1] = { id = e.id, title = (e.info and e.info.title) or ("#" .. e.id) }
                xp = xp + rewardXP(e.id)
            end
        end
    end
    if #quests == 0 then return nil end
    local left = (UnitXPMax and UnitXPMax("player") or 0) - (UnitXP and UnitXP("player") or 0)
    local cap = GetMaxPlayerLevel and GetMaxPlayerLevel() or 60
    local levelUp = (UnitLevel("player") or 1) < cap and xp > 0 and left > 0 and xp >= left
    local open = 0
    for _, e in ipairs(mine) do
        if not e.complete and not e.later then open = open + 1 end
    end
    local need = open > 0 and BUSY_QUESTS or MIN_QUESTS
    if #quests < need and not (levelUp and open == 0) then return nil end
    return { name = o.place, spell = o.spell, quests = quests, xp = xp, levelUp = levelUp, cost = o.cost,
        key = o.key, itemID = o.itemID, spellID = o.spellID, spellName = o.spellName }
end

-- skip: quest IDs already in the turn-in advice (they are turned in here).
function H.Advice(all, mine, pos, skip)
    if not (pos and pos.cont and pos.wx and ns.QT and ns.QT.groups) then return nil end
    if IsInInstance and IsInInstance() then return nil end
    H.Forget()
    local best
    for _, o in ipairs(H.Options()) do
        local a = there(o, all, mine, pos, skip)
        -- (the most quests; as many: the cheaper way)
        if a and (not best or #a.quests > #best.quests or (#a.quests == #best.quests and a.cost < best.cost)) then
            best = a
        end
    end
    return best
end

-- Where a teleport really lands, noted the first time it is used (on the other side of the loading screen).
local landing
local function noteLanding()
    local l = landing
    if not l then return end
    if GetTime() - l.at > 30 then
        landing = nil
        return
    end
    local p = ns.QT and ns.QT.playerPos and ns.QT.playerPos()
    local d = db()
    if not (d and p and p.cont and p.wx) then return end
    local moved = not l.cont or p.cont ~= l.cont or (apart(p, l) or 0) > 200
    if not moved then return end
    d.landed = d.landed or {}
    d.landed[l.spell] = { cont = p.cont, wx = p.wx, wy = p.wy }
    landing = nil
    H.Forget()
end

local function isTeleport(spellID)
    for _, t in ipairs(TELEPORTS) do
        if t.spell == spellID then return true end
    end
    for _, t in ipairs(GADGETS) do
        if t.spell == spellID then return true end
    end
    return false
end

-- Learning the inn.
local f = CreateFrame("Frame")
for _, e in ipairs({ "HEARTHSTONE_BOUND", "UNIT_SPELLCAST_SUCCEEDED", "PLAYER_ENTERING_WORLD" }) do
    pcall(f.RegisterEvent, f, e)
end
local castAt, castPos
local function learned()
    if ns.QT_Refresh then ns.QT_Refresh() end
end
f:SetScript("OnEvent", function(_, event, unit, _, spellID)
    if event == "HEARTHSTONE_BOUND" then
        -- (the bind's new name may come a moment after the event)
        if C_Timer and C_Timer.After then
            C_Timer.After(0.5, function() if learn() then learned() end end)
        elseif learn() then
            learned()
        end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        H.Forget()
        if unit == "player" and isTeleport(spellID) then
            local p = ns.QT and ns.QT.playerPos and ns.QT.playerPos()
            landing = { spell = spellID, at = GetTime(), cont = p and p.cont, wx = p and p.wx, wy = p and p.wy }
            if C_Timer and C_Timer.After then C_Timer.After(2, noteLanding) end
        end
        if unit == "player" and isHearth(spellID) then
            castAt = GetTime()
            castPos = ns.QT and ns.QT.playerPos and ns.QT.playerPos()
            if castPos then castPos = { cont = castPos.cont, wx = castPos.wx, wy = castPos.wy } end
            -- On the same continent there is no loading screen: the player is there a moment later. Learned only
            -- once the position really moved (after a loading screen it can still be the old one for a moment:
            -- then PLAYER_ENTERING_WORLD learns it).
            if C_Timer and C_Timer.After then
                C_Timer.After(2, function()
                    if not castAt or GetTime() - castAt >= 10 then return end
                    local p = ns.QT.playerPos()
                    local moved = p and p.cont and (not castPos or not castPos.cont or p.cont ~= castPos.cont
                        or (apart(p, castPos) or 0) > 200)
                    if moved and learn() then
                        castAt = nil
                        learned()
                    end
                end)
            end
        end
    elseif event == "PLAYER_ENTERING_WORLD" then
        H.Forget()
        if landing then
            if C_Timer and C_Timer.After then C_Timer.After(1, noteLanding) else noteLanding() end
        end
        if castAt and GetTime() - castAt < 20 then
            castAt = nil
            if learn() then learned() end
        end
    end
end)

H._test = { learn = learn, bindSpot = bindSpot, findInn = findInn }
