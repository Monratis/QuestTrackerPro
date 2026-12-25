-- Quest Tracker Pro: levelling pace - XP an hour, time to the next level, and the XP waiting in finished quests.
-- Shown as the strip pinned at the bottom of the tracker (Tracker/Render.lua, C.footer) while the character levels.
--
--   ns.Pace.Active()   -> true while there is a level to gain (below max level, XP not switched off)
--   ns.Pace.Stats()    -> one reused table (read it, do not keep it):
--       level, xp, xpMax, remaining, percent, rested, rate (XP/h, nil until there is any), sessionRate, rollingRate,
--       timeToLevel (s), sessionXP, sessionSeconds, killsToLevel, questsToLevel, readyXP, readyCount, readyPercent
--   ns.Pace.Short(n), ns.Pace.Duration(s)   "18.4k", "1h 12m"
--   ns.Pace.Tooltip(tip)   the details, added to a GameTooltip
--   ns.Pace.Print()        /qb xp
--   ns.Pace.onChange       set by the tracker: called after every XP change (and once a minute while levelling)
--
-- Where XP came from: QUEST_TURNED_IN carries the quest's XP; the rest of a gain is a kill when
-- CHAT_MSG_COMBAT_XP_GAIN comes within MATCH seconds of it (either order), otherwise other XP (exploration). The chat
-- text is never read (it can be a secret value in combat), only the moment it arrives.
-- The session survives a /reload or a short log-out: the last gains are saved with the server time and picked up
-- again when the character is back within RESUME seconds.
-- Cost: a few table writes per XP gain, nothing per frame; the quests' XP is summed once per real quest log change.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L

local P = {}
ns.Pace = P

local ROLLING = 900     -- seconds of the rolling rate
local MIN_SPAN = 60     -- rates never divide by less than a minute
local RING = 128        -- recent gains kept for the rolling rate
local MATCH = 1         -- seconds between an XP gain and the event explaining it
local RESUME = 600      -- a session this fresh is continued after a reload or a log-out
local KILL_KEEP, QUEST_KEEP = 20, 10
local LEVELS_SHOWN = 5  -- earlier levels in the tooltip
local PRIOR_LEVELS = 3  -- earlier levels counted into the pace
local MIN_RATE_SPAN = 600 -- seconds of play before a time to the level is told

local secret = rawget(_G, "issecretvalue")
local floor, max, min = math.floor, math.max, math.min

-- A number from the game, or nil (missing function, error, secret value).
local function num(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, v = pcall(fn, ...)
    if not ok or (secret and secret(v)) or type(v) ~= "number" then return nil end
    return v
end

local function serverNow() return num(GetServerTime) or floor(GetTime()) end

---------------------------------------------------------------------------
-- Saved state (QuestTrackerProDB.pace, per character)
---------------------------------------------------------------------------
-- pace = { start, last, xp, kills, quests,   the session (server times)
--          gT = {}, gA = {}, head, n,         ring of recent gains: time, amount
--          levels = { [level] = { seconds, xp, kills, quests } }, levelAt (the level being timed) }
local S
local killAvg, questAvg = {}, {}  -- recent kill / quest XP (this session only)
local killHead, questHead = 0, 0
local last = { level = nil, xp = 0, xpMax = 0 }
local lastTick                        -- server time the level's play time was last added up to
local pendingQuest, pendingAt = 0, 0  -- quest XP announced, not yet seen as a gain
local unclaimed, unclaimedAt = 0, 0   -- a gain waiting for its kill message
local killMsgAt                       -- a kill message waiting for its gain
local lastKill, lastKillAt            -- the last kill sample (taken back if it was a quest)

local function state()
    if S then return S end
    local db = rawget(_G, "QuestTrackerProDB")
    if type(db) ~= "table" then return nil end
    local p = type(db.pace) == "table" and db.pace or {}
    db.pace = p
    if type(p.levels) ~= "table" then p.levels = {} end
    local now = serverNow()
    if type(p.start) ~= "number" or type(p.last) ~= "number" or now - p.last > RESUME or now < p.last or now < p.start
        or type(p.gT) ~= "table" or type(p.gA) ~= "table" then
        p.start, p.xp, p.kills, p.quests, p.active = now, 0, 0, 0, 0
        p.gT, p.gA, p.head, p.n = {}, {}, 0, 0
    end
    p.last = now
    p.head, p.n = tonumber(p.head) or 0, tonumber(p.n) or 0
    S = p
    return p
end

local function push(list, head, keep, v)
    head = head % keep + 1
    list[head] = v
    return head
end

local function average(list)
    local sum, n = 0, 0
    for _, v in pairs(list) do sum, n = sum + v, n + 1 end
    return n > 0 and sum / n or nil
end

local function pushGain(t, a)
    local p = S
    p.head = p.head % RING + 1
    p.gT[p.head], p.gA[p.head] = t, a
    if p.n < RING then p.n = p.n + 1 end
end

local function rollingSum(now)
    local p, sum, i = S, 0, S.head
    for _ = 1, p.n do
        local t = p.gT[i]
        if not t or now - t > ROLLING then break end
        sum = sum + (p.gA[i] or 0)
        i = i - 1
        if i < 1 then i = RING end
    end
    return sum
end

local function levelSplit(level)
    local sp = S.levels[level]
    if type(sp) ~= "table" then
        sp = { seconds = 0, xp = 0, kills = 0, quests = 0 }
        S.levels[level] = sp
    end
    return sp
end

-- Play time at this level, added up to now.
local function tick()
    if not S or not last.level then return end
    local now = serverNow()
    if lastTick and now > lastTick then
        local sp = levelSplit(last.level)
        sp.seconds = sp.seconds + (now - lastTick)
        S.active = (S.active or 0) + (now - lastTick)
    end
    lastTick = now
    S.last = now
end

local function readClient()
    return num(UnitLevel, "player"), num(UnitXP, "player"), num(UnitXPMax, "player")
end

---------------------------------------------------------------------------
-- Active, and the XP waiting in finished quests
---------------------------------------------------------------------------
function P.Active()
    local level = num(UnitLevel, "player")
    if not level then return false end
    local cap = num(GetMaxPlayerLevel) or 60
    if level >= cap then return false end
    if type(IsXPUserDisabled) == "function" then
        local ok, off = pcall(IsXPUserDisabled)
        if ok and off == true then return false end
    end
    return true
end

local ready = { dirty = true, xp = 0, count = 0, allXP = 0, allCount = 0 }
local function readyXP()
    if not ready.dirty then return ready.xp, ready.count end
    ready.dirty = false
    local xp, count, all, allCount = 0, 0, 0, 0
    local log = C_QuestLog
    local n = log and log.GetNumQuestLogEntries and select(1, log.GetNumQuestLogEntries()) or 0
    for i = 1, n do
        local info = log.GetInfo and log.GetInfo(i)
        local id = info and not info.isHeader and info.questID
        if id and id > 0 and id ~= ready.gone then
            -- (the XP the game says the quest gives at the player's level now)
            local r = num(GetQuestLogRewardXP, id) or 0
            if r > 0 then
                all, allCount = all + r, allCount + 1
                if log.IsComplete and log.IsComplete(id) then xp, count = xp + r, count + 1 end
            end
        end
    end
    ready.xp, ready.count, ready.allXP, ready.allCount = xp, count, all, allCount
    return xp, count
end

-- XP to the next level, per level (the classic table); a level the client reports goes by the client, the levels
-- after it by the table scaled the same way (a client with other numbers keeps their proportions).
local XP_TABLE = { 400, 900, 1400, 2100, 2800, 3600, 4500, 5400, 6500, 7600, 8800, 10100, 11400, 12900, 14400, 16000,
    17700, 19400, 21300, 23200, 25200, 27300, 29400, 31700, 34000, 36400, 38900, 41400, 44300, 47400, 50800, 54500,
    58600, 62800, 67100, 71600, 76100, 80800, 85700, 90700, 95800, 101000, 106300, 111800, 117500, 123200, 129100,
    135100, 141200, 147500, 153900, 160400, 167100, 173900, 180800, 187900, 195000, 202300, 209800 }

-- Where gaining `gain` XP now leaves the player: level, percent into it (capped at the max level).
local function after(level, xp, xpMax, gain)
    local cap = num(GetMaxPlayerLevel) or 60
    local scale = XP_TABLE[level] and xpMax / XP_TABLE[level] or 1
    local have, need = xp + gain, xpMax
    while have >= need and level < cap do
        have = have - need
        level = level + 1
        need = (XP_TABLE[level] or need / scale) * scale
    end
    if level >= cap then return cap, 0 end
    return level, have / need * 100
end

---------------------------------------------------------------------------
-- Stats
---------------------------------------------------------------------------
local st = {}
function P.Stats()
    local p = state()
    local level, xp, xpMax = readClient()
    if not p or not level or not xp or not xpMax or xpMax <= 0 then return nil end
    tick()
    local now = serverNow()
    st.level, st.xp, st.xpMax = level, xp, xpMax
    st.remaining = max(0, xpMax - xp)
    st.percent = xp / xpMax * 100
    st.rested = num(GetXPExhaustion) or 0
    -- Play time of the session (time logged out between a log-out and coming back is not counted).
    local age = p.active or max(0, now - p.start)
    st.sessionXP, st.sessionSeconds = p.xp, age
    st.sessionRate = p.xp > 0 and p.xp / max(MIN_SPAN, age) * 3600 or nil
    local roll = rollingSum(now)
    st.rollingRate = roll > 0 and roll / max(MIN_SPAN, min(ROLLING, age)) * 3600 or nil
    -- The pace to count on: the whole session together with the last few levels as really played (their time and
    -- XP), so a few quests handed in at once, or a long walk, do not swing it. The last 15 minutes stay a line of
    -- their own in the tooltip.
    local pXP, pSec = 0, 0
    for lv = level - 1, level - PRIOR_LEVELS, -1 do
        local sp = p.levels[lv]
        if type(sp) == "table" and (sp.seconds or 0) >= 120 and (sp.xp or 0) > 0 then
            pXP, pSec = pXP + sp.xp, pSec + sp.seconds
        end
    end
    -- (the level now: its time and XP from before this session count too)
    local cur = p.levels[level]
    if type(cur) == "table" and (cur.seconds or 0) > age then
        pXP, pSec = pXP + max(0, (cur.xp or 0) - p.xp), pSec + (cur.seconds - age)
    end
    local spanXP, span = p.xp + pXP, age + pSec
    st.rate = spanXP > 0 and span >= MIN_RATE_SPAN and spanXP / span * 3600 or nil
    -- (the finished quests' XP comes with the next turn-ins: only the rest is still to be earned)
    st.readyXP, st.readyCount = readyXP()
    local toEarn = max(0, st.remaining - (st.readyXP or 0))
    st.timeToLevel = st.rate and toEarn / st.rate * 3600 or nil
    local k, q = average(killAvg), average(questAvg)
    -- k is a kill's base XP. Rested doubles it: the pool R gives R / k kills at twice the XP, the rest at base XP.
    if k and k > 0 then
        local rk = min(st.rested / k, st.remaining / (2 * k))
        st.killsToLevel = math.ceil(rk + (st.remaining - rk * 2 * k) / k)
    else
        st.killsToLevel = nil
    end
    st.questsToLevel = q and q > 0 and math.ceil(st.remaining / q) or nil
    st.readyXP, st.readyCount = readyXP()
    st.readyPercent = st.readyXP > 0 and st.readyXP / xpMax * 100 or 0
    st.levelUpReady = st.readyXP >= st.remaining and st.remaining > 0
    -- Every quest in the log, finished or not: what handing them all in would give at this level.
    st.allXP, st.allCount = ready.allXP, ready.allCount
    st.allPercent = st.allXP > 0 and st.allXP / xpMax * 100 or 0
    st.afterLevel, st.afterPercent = after(level, xp, xpMax, st.readyXP)
    st.allLevel, st.allLevelPercent = after(level, xp, xpMax, st.allXP)
    return st
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function changed()
    if P.onChange then
        local ok, err = pcall(P.onChange)
        if not ok then geterrorhandler()(err) end
    end
end

local function killSample(a)
    S.kills = S.kills + 1
    levelSplit(last.level or 0).kills = levelSplit(last.level or 0).kills + 1
    -- Kept as base XP: a kill while rested gave twice that.
    killHead = push(killAvg, killHead, KILL_KEEP, (num(GetXPExhaustion) or 0) > 0 and a / 2 or a)
    lastKill, lastKillAt = a, GetTime()
end

local function questSample(a)
    S.quests = S.quests + 1
    levelSplit(last.level or 0).quests = levelSplit(last.level or 0).quests + 1
    questHead = push(questAvg, questHead, QUEST_KEEP, a)
end

-- newLevel: PLAYER_LEVEL_UP's level (UnitLevel can still give the old one then).
local function onXP(newLevel)
    if not state() then return end
    local level, xp, xpMax = readClient()
    if not level or not xp or not xpMax then return end
    if type(newLevel) == "number" and newLevel > level and not (secret and secret(newLevel)) then
        level = newLevel
    end
    -- Less XP on the same level: the level-up was read before the level changed (or a passing wrong reading).
    -- Keep the old reading: the next one, on the new level, counts the gain across the level once.
    if last.level == level and xp < last.xp then return end
    local d
    if last.level and level > last.level then
        -- Level up: what was left of the old level, plus what is on the new one.
        d = max(0, last.xpMax - last.xp) + xp
    elseif last.level == level then
        d = xp - last.xp
    else
        d = 0 -- first reading (or a level down): nothing to count
    end
    tick()
    local leveledFrom = last.level and level > last.level and last.level or nil
    last.level, last.xp, last.xpMax = level, xp, xpMax
    if d > 0 then
        local t = GetTime()
        local msgAt = killMsgAt
        killMsgAt = nil -- a kill message explains this gain or none
        S.xp = S.xp + d
        pushGain(serverNow(), d)
        levelSplit(leveledFrom or level).xp = levelSplit(leveledFrom or level).xp + d
        local q = 0
        if pendingQuest > 0 and t - pendingAt <= MATCH then
            q = min(d, pendingQuest)
            pendingQuest = pendingQuest - q
            questSample(q)
        end
        local rest = d - q
        if rest > 0 then
            if msgAt and t - msgAt <= MATCH then
                killSample(rest)
            else
                unclaimed, unclaimedAt = rest, t
            end
        end
    end
    if leveledFrom then
        lastTick = serverNow()
        levelSplit(level)
    end
    changed()
end

local function onKillMessage()
    local t = GetTime()
    if unclaimed > 0 and t - unclaimedAt <= MATCH then
        killSample(unclaimed)
        unclaimed = 0
    else
        killMsgAt = t
    end
end

local function onTurnedIn(xpReward)
    ready.dirty = true
    if not S or type(xpReward) ~= "number" or xpReward <= 0 or (secret and secret(xpReward)) then return end
    local t = GetTime()
    -- The gain came first and was taken for a kill: it was this quest.
    if lastKill and lastKillAt and t - lastKillAt <= MATCH and lastKill <= xpReward then
        S.kills = max(0, S.kills - 1)
        local sp = levelSplit(last.level or 0)
        sp.kills = max(0, sp.kills - 1)
        killAvg[killHead] = nil
        killHead = killHead > 1 and killHead - 1 or KILL_KEEP
        questSample(lastKill)
        xpReward = xpReward - lastKill
        lastKill = nil
    elseif unclaimed > 0 and t - unclaimedAt <= MATCH then
        local q = min(unclaimed, xpReward)
        unclaimed = unclaimed - q
        xpReward = xpReward - q
        questSample(q)
    end
    if xpReward > 0 then
        pendingQuest, pendingAt = pendingQuest + xpReward, t
    end
end

local events = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_XP_UPDATE", "PLAYER_LEVEL_UP", "QUEST_TURNED_IN",
    "CHAT_MSG_COMBAT_XP_GAIN", "UPDATE_EXHAUSTION", "PLAYER_LOGOUT" }) do
    pcall(events.RegisterEvent, events, e)
end
local ticker
events:SetScript("OnEvent", perfed("pace events", function(_, event, a1, a2)
    if event == "PLAYER_ENTERING_WORLD" then
        if state() and not last.level then
            local level, xp, xpMax = readClient()
            last.level, last.xp, last.xpMax = level, xp or 0, xpMax or 0
            lastTick = serverNow()
        end
        if not ticker and C_Timer and C_Timer.NewTicker then
            -- The time to level and the rolling rate change with time alone: once a minute while levelling.
            ticker = C_Timer.NewTicker(60, perfed("pace tick", function()
                if P.Active() then
                    tick()
                    changed()
                end
            end))
        end
        ready.dirty = true
        changed()
    elseif event == "PLAYER_XP_UPDATE" or event == "PLAYER_LEVEL_UP" then
        if event == "PLAYER_LEVEL_UP" then
            ready.dirty = true
            onXP(a1)
        else
            onXP()
        end
    elseif event == "CHAT_MSG_COMBAT_XP_GAIN" then
        onKillMessage()
    elseif event == "QUEST_TURNED_IN" then
        -- (still in the log for a moment: left out of the ready XP, or it would count twice beside the new XP)
        ready.gone = a1
        onTurnedIn(a2)
        changed()
    elseif event == "UPDATE_EXHAUSTION" then
        changed()
    elseif event == "PLAYER_LOGOUT" then
        tick()
    end
end))

-- The quest log really changed (the tracker tells, Tracker/DungeonReminders.lua C.forgetPlan): the XP waiting in it is summed
-- again on the next read - not on every QUEST_LOG_UPDATE, which also comes for loot and party members.
function P.LogChanged() ready.dirty = true end

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------
function P.Short(n)
    if type(n) ~= "number" then return "?" end
    if n >= 1e6 then return ("%.1fM"):format(n / 1e6) end
    if n >= 1e4 then return ("%.0fk"):format(n / 1e3) end
    if n >= 1e3 then return ("%.1fk"):format(n / 1e3) end
    return ("%d"):format(floor(n + 0.5))
end

function P.Duration(sec)
    if type(sec) ~= "number" or sec ~= sec or sec == math.huge then return "?" end
    sec = floor(sec + 0.5)
    if sec < 60 then return L.PACE_UNDER_MIN end
    local h, m = floor(sec / 3600), floor(sec % 3600 / 60)
    if h >= 100 then return L.PACE_LONG end
    if h > 0 then return L.PACE_HM:format(h, m) end
    return L.PACE_M:format(m)
end

-- The footer's line: "18.4k XP/h · 42m to 27 · ready +31%".
function P.Line(s)
    s = s or P.Stats()
    if not s then return nil end
    local parts = {}
    if s.rate then
        parts[#parts + 1] = L.PACE_PCT:format(floor(s.percent))
        parts[#parts + 1] = L.PACE_RATE:format(P.Short(s.rate))
        parts[#parts + 1] = L.PACE_TO_LEVEL:format(P.Duration(s.timeToLevel), s.level + 1)
    else
        parts[#parts + 1] = L.PACE_LEVEL:format(s.level, s.percent)
    end
    return table.concat(parts, "  ·  ")
end

-- The footer's right side: where handing in the finished quests puts the player ("Hand in: 94%", "Hand in: level 27
-- (12%)"), else what every quest in the log is worth ("Log +85%"). -> text, finished (true: the green kind).
function P.Right(s)
    s = s or P.Stats()
    if not s then return nil end
    if s.readyXP > 0 then
        if s.afterLevel > s.level then
            return L.PACE_AFTER_LEVEL:format(s.afterLevel, floor(s.afterPercent)), true
        end
        return L.PACE_AFTER:format(floor(s.afterPercent)), true
    end
    if s.allXP > 0 then return L.PACE_LOG:format(floor(s.allPercent + 0.5)), false end
    return nil
end

function P.Tooltip(tip)
    local s = P.Stats()
    if not s then return end
    tip:AddLine(L.PACE_TITLE)
    tip:AddDoubleLine(L.PACE_TIP_LEVEL:format(s.level), ("%s / %s (%.1f%%)"):format(P.Short(s.xp), P.Short(s.xpMax), s.percent),
        1, 1, 1, 1, 1, 1)
    tip:AddDoubleLine(L.PACE_TIP_REMAINING, P.Short(s.remaining), 0.8, 0.8, 0.8, 1, 1, 1)
    if s.rested > 0 then
        tip:AddDoubleLine(L.PACE_TIP_RESTED, P.Short(s.rested), 0.8, 0.8, 0.8, 0.4, 0.6, 1)
    end
    tip:AddLine(" ")
    tip:AddDoubleLine(L.PACE_TIP_ROLLING, s.rollingRate and L.PACE_RATE:format(P.Short(s.rollingRate)) or "-",
        0.8, 0.8, 0.8, 1, 1, 1)
    tip:AddDoubleLine(L.PACE_TIP_SESSION:format(P.Duration(s.sessionSeconds)),
        s.sessionRate and L.PACE_RATE:format(P.Short(s.sessionRate)) or "-", 0.8, 0.8, 0.8, 1, 1, 1)
    if s.timeToLevel then
        tip:AddDoubleLine(L.PACE_TIP_TIME, P.Duration(s.timeToLevel), 0.8, 0.8, 0.8, 1, 1, 1)
    end
    if s.killsToLevel then
        tip:AddDoubleLine(L.PACE_TIP_KILLS, "~" .. s.killsToLevel, 0.8, 0.8, 0.8, 1, 1, 1)
    end
    if s.questsToLevel then
        tip:AddDoubleLine(L.PACE_TIP_QUESTS, "~" .. s.questsToLevel, 0.8, 0.8, 0.8, 1, 1, 1)
    end
    if s.readyXP > 0 then
        tip:AddLine(" ")
        tip:AddDoubleLine(L.PACE_TIP_READY:format(s.readyCount), ("%s (+%d%%)"):format(P.Short(s.readyXP),
            floor(s.readyPercent + 0.5)), 0.8, 0.8, 0.8, 0.4, 1, 0.4)
        tip:AddDoubleLine(L.PACE_TIP_AFTER, L.PACE_TIP_AT:format(s.afterLevel, floor(s.afterPercent)),
            0.8, 0.8, 0.8, 0.4, 1, 0.4)
        if s.levelUpReady then tip:AddLine(L.PACE_TIP_READY_LEVEL, 0.4, 1, 0.4, true) end
    end
    if s.allXP > 0 then
        if s.readyXP <= 0 then tip:AddLine(" ") end
        tip:AddDoubleLine(L.PACE_TIP_ALL:format(s.allCount), ("%s (+%d%%)"):format(P.Short(s.allXP),
            floor(s.allPercent + 0.5)), 0.8, 0.8, 0.8, 0.55, 0.85, 0.55)
        tip:AddDoubleLine(L.PACE_TIP_AFTER_ALL, L.PACE_TIP_AT:format(s.allLevel, floor(s.allLevelPercent)),
            0.8, 0.8, 0.8, 0.55, 0.85, 0.55)
        tip:AddLine(L.PACE_TIP_XP_NOTE, 0.6, 0.6, 0.6, true)
    end
    local shown = 0
    for lv = s.level - 1, 1, -1 do
        local sp = S and S.levels[lv]
        if type(sp) == "table" and (sp.seconds or 0) > 0 then
            if shown == 0 then
                tip:AddLine(" ")
                tip:AddLine(L.PACE_TIP_LEVELS, 1, 0.82, 0)
            end
            tip:AddDoubleLine(L.PACE_TIP_LEVEL:format(lv), P.Duration(sp.seconds), 0.8, 0.8, 0.8, 1, 1, 1)
            shown = shown + 1
            if shown >= LEVELS_SHOWN then break end
        end
    end
end

function P.Print()
    local s = P.Stats()
    if not s then return end
    local say = ns.say or print
    if not P.Active() then
        say(L.PACE_MAXED)
        return
    end
    say(P.Line(s))
    say(L.PACE_PRINT_SESSION:format(P.Short(s.sessionXP), P.Duration(s.sessionSeconds), S.kills or 0, S.quests or 0))
    for lv = s.level - 1, max(1, s.level - LEVELS_SHOWN), -1 do
        local sp = S.levels[lv]
        if type(sp) == "table" and (sp.seconds or 0) > 0 then
            say(L.PACE_PRINT_LEVEL:format(lv, P.Duration(sp.seconds), sp.kills or 0, sp.quests or 0))
        end
    end
end

-- Tests reach the internals.
P._test = {
    reset = function()
        S, last.level, last.xp, last.xpMax, lastTick = nil, nil, 0, 0, nil
        pendingQuest, pendingAt, unclaimed, unclaimedAt, killMsgAt, lastKill, lastKillAt = 0, 0, 0, 0, nil, nil, nil
        wipe(killAvg)
        wipe(questAvg)
        killHead, questHead = 0, 0
        ready.dirty = true
    end,
    event = function(...) events:GetScript("OnEvent")(events, ...) end,
    state = function() return S end,
}
