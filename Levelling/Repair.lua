-- Quest Tracker Pro: worn gear is repaired on the way, broken gear before anything else.
--
-- An equipped item at LOW of its durability or under (the game's yellow figure): the best repair NPC on this continent
-- becomes a step of the route, where it adds the least walking. An item broken (0, the red figure): the nearest
-- repairer comes first, over the route, a waypoint or a picked quest, as a ghost's corpse does (Arrow.lua).
-- Right-click on the arrow skips it like any step.
--
--   ns.Repair.Level() -> 0 fine, 1 worn, 2 broken
--   ns.Repair.Step(stops, gen) -> nil or the route step { key, map, x, y (percent), kind = "repair", label, npc,
--     urgent (broken), before (the stop it comes before; nil: after the last) }
--     stops: the route's stops in order ({ x, y } world yards); gen: changes when they do
--
-- Repair NPCs: QuestieDB's NPCs with the repair flag, of the player's side, found once, the first time the gear needs
-- one (spread over frames, out of combat).
-- Cost: 18 durability reads when the durability or the equipment changes; the choice at most every LOOK seconds
-- while worn (repairers x stops); nothing per frame.
local _, ns = ...

local R = {}
ns.Repair = R

local SCAN = 800      -- NPCs looked at a frame
local LOOK = 3        -- seconds a choice stands
local LOW = 0.2       -- of the durability left: worn, a repair goes into the route
local TOWARD = 0.3    -- a yard from the repairer to the next stop counts as this much of a yard walked there
local STAY = 0.7      -- the repairer chosen stays unless another is this much better
local LAST_SLOT = 18  -- equipment slots 1..18 (the tabard has no durability)

local sqrt = math.sqrt

local level = 0       -- 0 fine, 1 worn, 2 broken
local places          -- { { npc, name, map, x, y, cont, wx, wy } }, once found
local scanning = false
local chosen, step, chosenAt, chosenGen
local pos = {}

function R.Level()
    return level
end

local function worn()
    if type(GetInventoryItemDurability) ~= "function" then return 0 end
    local worst = 0
    for slot = 1, LAST_SLOT do
        local cur, max = GetInventoryItemDurability(slot)
        if cur and max and max > 0 then
            if cur == 0 then return 2 end
            if cur <= LOW * max then worst = 1 end
        end
    end
    return worst
end

local function follow()
    if ns.Arrow and ns.Arrow.Follow then ns.Arrow.Follow() end
end

-- Looks at the gear again; the arrow hears of it when it gets worn, breaks or is repaired.
function R.Check()
    local now = worn()
    if now == level then return end
    level, chosen, step, chosenAt = now, nil, nil, nil
    follow()
end

-- Every repair NPC of the player's side, with its places (over frames: thousands of NPCs).
local function scan()
    if scanning or places then return end
    local QT = ns.QT
    local QDB = QT and QT.db
    if not QDB then return end
    if QT.loadZones then QT.loadZones() end
    local flag = QDB.Enum and QDB.Enum.npcFlags and QDB.Enum.npcFlags.REPAIR
    local all = flag and QDB.Npc and QDB.Npc.GetAllIds and select(2, pcall(QDB.Npc.GetAllIds))
    if type(all) ~= "table" or not (QT.zone and QT.zone.areaToMap and QT.toWorld) then return end
    -- (a set instead of a list: its keys are the ids)
    local ids = all
    if #all == 0 and next(all) then
        ids = {}
        for id in pairs(all) do ids[#ids + 1] = id end
    end
    scanning = true
    local side = UnitFactionGroup("player") == "Alliance" and "A" or "H"
    local found, i = {}, 1
    local function slice()
        if InCombatLockdown and InCombatLockdown() then
            C_Timer.After(1, slice)
            return
        end
        local last = math.min(#ids, i + SCAN - 1)
        for k = i, last do
            local id = ids[k]
            local f = QT.field(QDB.Npc, id, "npcFlags")
            if type(f) == "number" and bit.band(f, flag) ~= 0 then
                -- (friendly to the player for sure: one friendly to nobody would be a fight, not a repair)
                local friend = QT.field(QDB.Npc, id, "friendlyToFaction")
                local spawns = (friend == side or friend == "AH") and QT.field(QDB.Npc, id, "spawns")
                if type(spawns) == "table" then
                    local name = QT.field(QDB.Npc, id, "name") or "?"
                    for area, coords in pairs(spawns) do
                        local c = type(coords) == "table" and coords[1]
                        local map = QT.zone.areaToMap[area]
                        if map and type(c) == "table" and c[1] and c[1] >= 0 and c[2] then
                            local cont, wx, wy = QT.toWorld(map, c[1], c[2])
                            if cont and wx then
                                found[#found + 1] = { npc = id, name = name, map = map, x = c[1], y = c[2],
                                    cont = cont, wx = wx, wy = wy }
                            end
                        end
                    end
                end
            end
        end
        i = last + 1
        if i <= #ids then
            C_Timer.After(0, slice)
        else
            places, scanning = found, false
            follow()
        end
    end
    slice()
end

local function apart(ax, ay, bx, by)
    return sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

-- Broken: the walk there, and a little of the walk on to the next stop.
local function urgentCost(p, me, toward)
    local d = apart(p.wx, p.wy, me.wx, me.wy)
    if toward and toward.x then d = d + TOWARD * apart(p.wx, p.wy, toward.x, toward.y) end
    return d
end

-- Worn: the yards added by going past p before stops[k] (k over the last: after it).
local function added(p, me, stops, k)
    local a = stops[k - 1]
    local ax, ay = a and a.x or me.wx, a and a.y or me.wy
    local b = stops[k]
    local d = apart(ax, ay, p.wx, p.wy)
    if b then d = d + apart(p.wx, p.wy, b.x, b.y) - apart(ax, ay, b.x, b.y) end
    return d
end

-- The repairer to go to and the stop it comes before; the last choice stays unless clearly beaten.
local function choose(me, stops)
    local urgent = level == 2
    local best, bestC, before
    for _, p in ipairs(places) do
        if p.cont == me.cont then
            if urgent then
                local c = urgentCost(p, me, stops[1])
                if not bestC or c < bestC then best, bestC = p, c end
            else
                for k = 1, #stops + 1 do
                    local c = added(p, me, stops, k)
                    if not bestC or c < bestC then best, bestC, before = p, c, stops[k] end
                end
            end
        end
    end
    if best and chosen and chosen.cont == me.cont then
        local old
        if urgent then
            old = urgentCost(chosen, me, stops[1])
        else
            -- (the same place in the route, while the route still has that stop)
            for k = 1, #stops + 1 do
                if stops[k] == (step and step.before) then
                    old = added(chosen, me, stops, k)
                    break
                end
            end
        end
        if old and bestC >= STAY * old then return chosen, step.before end
    end
    return best, before
end

local NONE = {}
local skipped -- the level the player said no to (a right-click on the arrow)
function R.Skip()
    skipped = level
    chosen, step = nil, nil
end

function R.Step(stops, gen)
    if level == 0 then
        skipped = nil
        return nil
    end
    if skipped and level <= skipped then return nil end
    if not places then
        scan()
        if not places then return nil end
    end
    local now = GetTime()
    local me = ns.QT and ns.QT.playerPos and ns.QT.playerPos(pos)
    if not (me and me.cont and me.wx) then return step end
    if chosenAt and now - chosenAt < LOOK and gen == chosenGen and (not chosen or chosen.cont == me.cont) then
        return step
    end
    local best, before = choose(me, stops or NONE)
    chosenAt, chosenGen = now, gen
    if not best then
        chosen, step = nil, nil
    elseif best ~= chosen or not step or step.before ~= before then
        chosen = best
        local urgent = level == 2
        -- (worn and broken are two keys: a repair skipped while worn comes back once something breaks)
        step = { key = (urgent and "repair:" or "repair:low:") .. best.npc .. ":" .. best.map, map = best.map,
            x = best.x, y = best.y, kind = "repair", label = best.name, npc = best.npc, urgent = urgent or nil,
            before = before }
    end
    return step
end

-- What the steps list shows of it (the panel draws anew when this changes).
function R.Gen()
    return level > 0 and step and (step.key .. tostring(step.before)) or ""
end

if CreateFrame then
    local f = CreateFrame("Frame")
    if f and f.RegisterEvent then
        for _, e in ipairs({ "UPDATE_INVENTORY_DURABILITY", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_ENTERING_WORLD",
            "MERCHANT_CLOSED" }) do
            pcall(f.RegisterEvent, f, e)
        end
        f:SetScript("OnEvent", function() R.Check() end)
    end
end

R._test = { reset = function() level, places, scanning, chosen, step, chosenAt = 0, nil, false, nil, nil, nil end }
