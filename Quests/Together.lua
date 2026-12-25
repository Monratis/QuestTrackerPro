-- Quest Tracker Pro: what the party can do together right here.
--
-- Looks at the party members in the player's zone and their quests (their addon's progress, QuestProgress.lua; else
-- the game's "is this unit on the quest"). The tracker shows the shared quests in a section of their own, with the
-- quests only a member has and the ones the player could share; Route.lua goes to shared places first, and to the
-- objectives a member still needs even when the player is done with them.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end

local T = {}
ns.Together = T

local MAX_GROUP = 5   -- party only
local MAX_LINES = 3   -- quests to take / to share listed
local CHECK = 5       -- seconds between two looks at who is here
local TOAST_GAP = 30  -- seconds between two notices (the party's quest logs arrive in pieces)

local function settings()
    return ns.InitDB().quests
end

function T.On()
    local s = settings()
    if s.partyProgress == false or s.partyTogether == false then return false end
    if not IsInGroup() or IsInRaid() or GetNumGroupMembers() > MAX_GROUP then return false end
    return not (IsInInstance and IsInInstance())
end

local function zoneOf(unit)
    if not (C_Map and C_Map.GetBestMapForUnit) then return nil end
    local ok, map = pcall(C_Map.GetBestMapForUnit, unit)
    if not (ok and map) then return nil end
    return ns.ZoneMap and ns.ZoneMap(map) or map
end

-- A unit's first name, or nil when unknown or kept secret by the game.
local function nameOf(unit)
    local name = UnitName(unit)
    if issecretvalue and issecretvalue(name) then return nil end
    return name
end

local function colored(unit, name)
    local _, class = UnitClass(unit)
    if issecretvalue and issecretvalue(class) then return name end
    local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
    return (c and c.colorStr) and ("|c%s%s|r"):format(c.colorStr, name) or name
end

-- The members here (online, in sight or in the player's zone): { { unit, name, label } }.
function T.Near()
    local out = {}
    if not T.On() then return out end
    local mine
    for i = 1, 4 do
        local unit = "party" .. i
        if UnitExists(unit) and (not UnitIsConnected or UnitIsConnected(unit)) then
            local here = UnitIsVisible and UnitIsVisible(unit)
            if not here then
                mine = mine or zoneOf("player")
                here = mine ~= nil and zoneOf(unit) == mine
            end
            local name = here and nameOf(unit)
            if name then out[#out + 1] = { unit = unit, name = name, label = colored(unit, name) } end
        end
    end
    return out
end

-- The members' progress by first name (the party protocol's names may carry a realm or surname).
local function byFirstName(players)
    local out = {}
    for name, objectives in pairs(players or {}) do out[name:match("^[^%-%s]+") or name] = objectives end
    return out
end

-- true / false, or nil when the game cannot tell.
local function unitOnQuest(unit, questID)
    if not (C_QuestLog and C_QuestLog.IsUnitOnQuest) then return nil end
    local ok, on = pcall(C_QuestLog.IsUnitOnQuest, unit, questID)
    if ok and on ~= nil then return on and true or false end
    return nil
end

-- Members who already did a quest we still have. The game cannot tell what another player has completed, so it is
-- learned: a member seen on a quest and no longer on it handed it in (or dropped it), and a share answered with
-- "has already completed that quest" says it outright. Neither is offered the quest again.
local seen = {} -- questID -> { [first name] = true }: seen on the quest
local done = {} -- questID -> { [first name] = true }: finished it

local function firstName(name)
    if issecretvalue and issecretvalue(name) then return nil end
    return name and (name:match("^[^%-%s]+") or name)
end

-- Notes whether the member is on the quest (nil: unknown) and tells whether they are known to be done with it.
function T.Finished(id, name, on)
    name = firstName(name)
    if not (id and name) then return false end
    if on then
        seen[id] = seen[id] or {}
        seen[id][name] = true
        if done[id] then done[id][name] = nil end -- took it again
        return false
    end
    if done[id] and done[id][name] then return true end
    if on == false and seen[id] and seen[id][name] then
        done[id] = done[id] or {}
        done[id][name] = true
        return true
    end
    return false
end

local lastPush -- questID of the quest shared last (answers come as system messages)

function T.Pushed(id)
    lastPush = id
end

-- "Ann has already completed that quest." as this client words it.
local function alreadyDonePattern()
    local text = _G.ERR_QUEST_PUSH_ALREADY_DONE_S
    if type(text) ~= "string" then return nil end
    return "^" .. text:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%%s", "(.+)") .. "$"
end

function T.OnSystemMessage(msg)
    -- (a secret string still says it is a "string", but indexing it is an error)
    if issecretvalue and issecretvalue(msg) then return end
    local pattern = alreadyDonePattern()
    local who = pattern and lastPush and type(msg) == "string" and msg:match(pattern)
    if who then
        who = firstName(who)
        done[lastPush] = done[lastPush] or {}
        done[lastPush][who] = true
        if ns.QT_Refresh then ns.QT_Refresh() end
    end
end

local function open(o)
    return not (o.fin or (o.req > 0 and o.ful >= o.req))
end

-- Sets e.together on each log entry ({ id, complete }) that a member here is on and someone still has work on:
-- { names = { coloured names }, who = { plain names }, helps = { ["m:npcID"] = true, ... } (what members still need) or nil }.
function T.Mark(list, near)
    near = near or T.Near()
    local all = near[1] and ns.PartyProgress and ns.PartyProgress.All and ns.PartyProgress.All() or nil
    for _, e in ipairs(list) do
        e.together = nil
        if near[1] then
            local data = byFirstName(all and all[e.id])
            local names, who, helps, needed = {}, {}, nil, false
            for _, m in ipairs(near) do
                local objectives = data[m.name]
                local on = unitOnQuest(m.unit, e.id)
                if objectives then on = true end
                T.Finished(e.id, m.name, on)
                if on then
                    names[#names + 1] = m.label
                    who[#who + 1] = m.name
                    for _, o in pairs(objectives or {}) do
                        if open(o) then
                            needed = true
                            if o.typ and o.id and o.id ~= 0 then
                                helps = helps or {}
                                helps[o.typ .. ":" .. o.id] = true
                            end
                        end
                    end
                end
            end
            if names[1] and (needed or not e.complete) then e.together = { names = names, who = who, helps = helps } end
        end
    end
    return near
end

-- Quests members here have and the player does not (and has not done): { { id, names } }. wanted(id): whether the
-- quest is one of this zone that the player could take.
function T.Offers(near, wanted)
    local all = near[1] and ns.PartyProgress and ns.PartyProgress.All and ns.PartyProgress.All()
    local out = {}
    if not all then return out end
    local ids = {}
    for id in pairs(all) do ids[#ids + 1] = id end
    table.sort(ids)
    local Q = C_QuestLog
    for _, id in ipairs(ids) do
        if #out >= MAX_LINES then break end
        local index = Q.GetLogIndexForQuestID and Q.GetLogIndexForQuestID(id)
        if (not index or index == 0) and not (Q.IsQuestFlaggedCompleted and Q.IsQuestFlaggedCompleted(id)) then
            local data, names = byFirstName(all[id]), {}
            for _, m in ipairs(near) do
                if data[m.name] then names[#names + 1] = m.label end
            end
            if names[1] and wanted(id) then out[#out + 1] = { id = id, names = names } end
        end
    end
    return out
end

-- Quests of the list the player could share: a member here is known not to have them. { { entry, names } }.
function T.Shares(list, near)
    local out = {}
    local Q = C_QuestLog
    if not (near[1] and Q.IsPushableQuest) then return out end
    for _, e in ipairs(list) do
        if #out >= MAX_LINES then break end
        if not e.complete then
            local names = {}
            for _, m in ipairs(near) do
                local on = unitOnQuest(m.unit, e.id)
                if on == false and not T.Finished(e.id, m.name, false) then names[#names + 1] = m.label end
            end
            if names[1] then
                local ok, pushable = pcall(Q.IsPushableQuest, e.id)
                if ok and pushable then out[#out + 1] = { entry = e, names = names } end
            end
        end
    end
    return out
end

local told = {} -- questID -> said already this session
local toldAt

-- The shared quests of the list not announced yet (marked as said): entries. Nothing for a while after a notice:
-- those wait for the next one.
function T.News(list)
    local out = {}
    if toldAt and GetTime() - toldAt < TOAST_GAP then return out end
    for _, e in ipairs(list) do
        if e.together and not told[e.id] then
            told[e.id] = true
            out[#out + 1] = e
        end
    end
    if out[1] then toldAt = GetTime() end
    return out
end

-- "/qb party": who counts as here and what is shared, to see why something is or is not shown.
function T.Explain(list, say)
    if not T.On() then
        say("off: needs a party of up to " .. MAX_GROUP .. " outside instances, party progress and party quests on")
        return
    end
    local near, here = T.Near(), {}
    for _, m in ipairs(near) do here[m.name] = true end
    local all = ns.PartyProgress and ns.PartyProgress.All and ns.PartyProgress.All() or {}
    say("your map " .. tostring(zoneOf("player")))
    for i = 1, 4 do
        local unit = "party" .. i
        local name = UnitExists(unit) and nameOf(unit)
        if name then
            local quests = 0
            for _, players in pairs(all) do
                if byFirstName(players)[name] then quests = quests + 1 end
            end
            say(("%s: %s, map %s, %d quests from their addon"):format(name, here[name] and "here" or "not here",
                tostring(zoneOf(unit)), quests))
        end
    end
    T.Mark(list, near)
    local n = 0
    for _, e in ipairs(list) do
        if e.together then
            n = n + 1
            local helps = {}
            for match in pairs(e.together.helps or {}) do helps[#helps + 1] = match end
            table.sort(helps)
            say(("shared %d with %s%s"):format(e.id, table.concat(e.together.who, ", "),
                helps[1] and (", still needed: " .. table.concat(helps, " ")) or ""))
        end
    end
    if n == 0 then say("nothing shared here") end
end

-- A member arriving in the zone or leaving it sends no event: looked at now and then, the tracker redrawn on change.
local last = ""
function T.Check()
    local names = {}
    for _, m in ipairs(T.Near()) do names[#names + 1] = m.name end
    local now = table.concat(names, ",")
    if now ~= last then
        last = now
        if ns.QT_Refresh then ns.QT_Refresh() end
    end
end

if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(CHECK, perfed("together check", T.Check)) end

if CreateFrame then
    local f = CreateFrame("Frame")
    if pcall(f.RegisterEvent, f, "CHAT_MSG_SYSTEM") then
        f:SetScript("OnEvent", function(_, _, msg) T.OnSystemMessage(msg) end)
    end
end
-- A share done by hand counts as the last one too.
if hooksecurefunc and _G.QuestLogPushQuest then
    hooksecurefunc("QuestLogPushQuest", function()
        local index = GetQuestLogSelection and GetQuestLogSelection()
        local id = index and index > 0 and C_QuestLog and C_QuestLog.GetQuestIDForLogIndex
            and C_QuestLog.GetQuestIDForLogIndex(index)
        if id then lastPush = id end
    end)
end
