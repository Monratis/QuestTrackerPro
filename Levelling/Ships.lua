-- Quest Tracker Pro: ships and zeppelins as the player meets them.
--
-- For now a probe only (/qtp shiplog): what this client tells an addon near a dock - the zeppelin masters' yells
-- (who, the text, the speaker's GUID) and, once a second, where the player is and how they move (to see a ride on a
-- ship: moving fast while standing still). Written to QuestTrackerProDB.shiplog (the last MAX entries) for a later
-- look; nothing else reads it yet. Off unless turned on; costs nothing while off.
local _, ns = ...

local S = {}
ns.Ships = S

local MAX = 600            -- entries kept
local NEAR = 400           -- yards from a dock: close enough to log
local SAMPLE = 1           -- seconds between position samples

local function log()
    local db = _G.QuestTrackerProDB
    if type(db) ~= "table" then return nil end
    db.shiplog = db.shiplog or {}
    return db.shiplog
end

local function add(entry)
    local l = log()
    if not l then return end
    entry.t = GetServerTime and GetServerTime() or time()
    l[#l + 1] = entry
    while #l > MAX do table.remove(l, 1) end
end

local function where()
    local y, x, z, inst = UnitPosition("player")
    if not y then return nil end
    -- (UnitPosition gives y (north) first: our world x is north, y is west)
    return y, x, z, inst
end

-- The nearest dock and how far (ns.Walk.Docks: the docks of the transport list).
local docks
local function nearestDock(x, y, cont)
    local best, bestD
    docks = docks or (ns.Walk and ns.Walk.Docks and ns.Walk.Docks()) or {}
    for _, d in ipairs(docks) do
        if d.cont == cont then
            local dd = math.sqrt((d.x - x) ^ 2 + (d.y - y) ^ 2)
            if not bestD or dd < bestD then best, bestD = d, dd end
        end
    end
    return best, bestD
end

local frame, ticker, lastX, lastY
local function sample()
    local x, y, z, inst = where()
    if not x then return end
    local d, dd = nearestDock(x, y, inst)
    local moved = lastX and math.sqrt((x - lastX) ^ 2 + (y - lastY) ^ 2) or 0
    lastX, lastY = x, y
    -- (near a dock, or moving while standing still - on a ship)
    -- (GetUnitSpeed may answer a secret value: not compared then)
    local speed = GetUnitSpeed and GetUnitSpeed("player")
    if type(speed) ~= "number" or (issecretvalue and issecretvalue(speed)) then speed = nil end
    local still = speed == 0
    if not (dd and dd <= NEAR) and not (still and moved > 3) then return end
    add({ k = "pos", x = math.floor(x * 10) / 10, y = math.floor(y * 10) / 10, z = z and math.floor(z) or nil,
        cont = inst, speed = speed, moved = math.floor(moved * 10) / 10,
        falling = IsFalling and IsFalling() or nil, taxi = UnitOnTaxi and UnitOnTaxi("player") or nil,
        dock = d and (d.cont .. ":" .. d.x .. ":" .. d.y) or nil, dist = dd and math.floor(dd) or nil })
end

local function onEvent(_, event, text, sender, _, _, _, _, _, _, _, _, _, guid)
    if event == "PLAYER_ENTERING_WORLD" then
        lastX, lastY = nil, nil
        add({ k = "world" })
        return
    end
    local x, y, _, inst = where()
    local dd
    if x then _, dd = nearestDock(x, y, inst) end
    local npc = type(guid) == "string" and not (issecretvalue and issecretvalue(guid)) and tonumber(guid:match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)")) or nil
    if not (dd and dd <= NEAR * 2) and not npc then return end
    add({ k = event, text = text, sender = sender, guid = guid, npc = npc, dist = dd and math.floor(dd) or nil })
end

function S.Toggle()
    if frame and frame:IsEventRegistered("CHAT_MSG_MONSTER_YELL") then
        frame:UnregisterAllEvents()
        if ticker then ticker:Cancel() end
        ticker = nil
        ns.say("ship log: off (" .. #(log() or {}) .. " entries in QuestTrackerProDB.shiplog)")
        return
    end
    frame = frame or CreateFrame("Frame")
    frame:SetScript("OnEvent", onEvent)
    for _, e in ipairs({ "CHAT_MSG_MONSTER_YELL", "CHAT_MSG_MONSTER_SAY", "CHAT_MSG_MONSTER_EMOTE",
        "PLAYER_ENTERING_WORLD" }) do
        frame:RegisterEvent(e)
    end
    ticker = C_Timer.NewTicker(SAMPLE, sample)
    ns.say("ship log: on - go near a dock or a zeppelin tower, wait for a ship, ride it; /qtp shiplog again to stop")
end

function S.Clear()
    local db = _G.QuestTrackerProDB
    if type(db) == "table" then db.shiplog = nil end
end
