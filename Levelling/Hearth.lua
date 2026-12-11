-- Quest Tracker Pro: "Hearth to <town>" - when finished quests are turned in near the inn the Hearthstone is bound
-- to, the Hearthstone is ready and the player is far from there, the tracker's turn-in section says so.
--
-- Where the inn is: the game only names it (GetBindLocation). The place is learned once per character: where the
-- player stands when binding (HEARTHSTONE_BOUND), or where the Hearthstone took them (a moment after it was cast,
-- or after the loading screen). It is kept with the name and used only while the name still matches.
--
--   ns.Hearth.Advice(all, mine, pos) -> nil or { name, quests = { { id, title } }, xp, levelUp }
--     all: the quest log entries (id, complete, info), mine: the quests here (complete, later), pos: playerPos()
-- Cost: one pass over the finished quests' turn-in points (kept by the tracker) per redraw; nothing per frame.
local _, ns = ...

local H = {}
ns.Hearth = H

local HEARTHSTONE = 6948
local HEARTH_SPELL = 8690
local ASTRAL_RECALL = 556  -- the shaman's own way to the same inn
local NEAR_BIND = 250      -- yards: a turn-in this close to the inn is done after hearthing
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

local function offCooldown(ok, start, duration)
    if not ok or type(start) ~= "number" or (secret and secret(start)) then return false end
    if start == 0 or type(duration) ~= "number" then return true end
    return start + duration - GetTime() <= 60
end

-- Ready: the Hearthstone in the bags and off cooldown (or within a minute of it), or a shaman's Astral Recall.
local function ready()
    local have = type(GetItemCount) ~= "function" or (GetItemCount(HEARTHSTONE) or 0) > 0
    if have then
        local cd = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
        if type(cd) ~= "function" or offCooldown(pcall(cd, HEARTHSTONE)) then return true end
    end
    if type(IsSpellKnown) == "function" and type(GetSpellCooldown) == "function" then
        local ok, known = pcall(IsSpellKnown, ASTRAL_RECALL)
        if ok and known and offCooldown(pcall(GetSpellCooldown, ASTRAL_RECALL)) then return true end
    end
    return false
end
H.Ready = ready

-- The spells that take the player to the inn.
local hearthSpell
local function isHearth(spellID)
    if spellID == HEARTH_SPELL or spellID == ASTRAL_RECALL then return true end
    if hearthSpell == nil then
        local ok, _, sid = pcall(GetItemSpell or function() end, HEARTHSTONE)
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

-- skip: quest IDs already in the turn-in advice (they are turned in here).
function H.Advice(all, mine, pos, skip)
    if not (pos and pos.cont and pos.wx and ns.QT and ns.QT.groups) then return nil end
    if IsInInstance and IsInInstance() then return nil end
    local bind = bindSpot()
    if not bind then return nil end
    local d = apart(pos, bind)
    if d and d < FAR then return nil end
    if not ready() then return nil end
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
                    local yd = p.cont and p.wx and not p.entrance and apart(p, bind)
                    if yd and yd <= NEAR_BIND then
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
    return { name = bind.name, quests = quests, xp = xp, levelUp = levelUp }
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
        if castAt and GetTime() - castAt < 20 then
            castAt = nil
            if learn() then learned() end
        end
    end
end)

H._test = { learn = learn, ready = ready, bindSpot = bindSpot }
