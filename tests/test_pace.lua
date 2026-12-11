-- Unit tests for Pace.lua: XP an hour, level-up gains, kill / quest split, session resume, the footer line.
-- Run with: lua.exe tests/test_pace.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
if ROOT == "" then ROOT = "." end
local addonfile = dofile((ROOT ~= "" and ROOT or ".") .. "/tests/files.lua")(ROOT) -- addon files by name, through the .toc

local passed, failed = 0, 0
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
    end
end

-- Game API stubs ----------------------------------------------------------------------------------
local g
local function reset()
    g = { level = 20, xp = 1000, xpMax = 10000, rested = 0, server = 100000, time = 500, maxLevel = 60,
        log = {}, rewards = {}, xpOff = false }
end
reset()

_G.GetLocale = function() return "enUS" end
_G.GetServerTime = function() return g.server end
_G.GetTime = function() return g.time end
_G.UnitLevel = function() return g.level end
_G.UnitXP = function() return g.xp end
_G.UnitXPMax = function() return g.xpMax end
_G.GetXPExhaustion = function() return g.rested > 0 and g.rested or nil end
_G.GetMaxPlayerLevel = function() return g.maxLevel end
_G.IsXPUserDisabled = function() return g.xpOff end
_G.GetQuestLogRewardXP = function(id) return g.rewards[id] or 0 end
_G.C_QuestLog = {
    GetNumQuestLogEntries = function() return #g.log end,
    GetInfo = function(i) return g.log[i] end,
    IsComplete = function(id)
        for _, q in ipairs(g.log) do if q.questID == id then return q.complete end end
        return false
    end,
}
_G.C_Timer = { NewTicker = function() return {} end, After = function() end }
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
_G.geterrorhandler = function() return function(e) error(e) end end
_G.QuestTrackerProDB = {}
local frames = {}
_G.CreateFrame = function()
    local f = { scripts = {} }
    function f:RegisterEvent() end
    function f:SetScript(k, fn) self.scripts[k] = fn end
    function f:GetScript(k) return self.scripts[k] end
    frames[#frames + 1] = f
    return f
end

local ns = {}
local function load(file)
    local chunk = assert(addonfile(file))
    chunk("QuestTrackerPro", ns)
end
load("Locales.lua")
load("Pace.lua")
local P, T = ns.Pace, ns.Pace._test

local function login()
    T.reset()
    T.event("PLAYER_ENTERING_WORLD")
end
local function gain(d, server, t)
    g.server = g.server + (server or 0)
    g.time = g.time + (t or 0)
    g.xp = g.xp + d
    T.event("PLAYER_XP_UPDATE", "player")
end

-- A fresh session: no rate yet, the level and percent instead.
login()
local s = P.Stats()
check(s and s.rate == nil, "no rate before any gain")
check(P.Line():find("Level 20", 1, true), "line without a rate shows the level: " .. tostring(P.Line()))

-- Kills: a gain, then its kill message within a second.
gain(500, 60, 10)
T.event("CHAT_MSG_COMBAT_XP_GAIN", "secret text")
check(T.state().kills == 1, "gain then kill message counts a kill")
-- The other order: message first.
g.time = g.time + 5
T.event("CHAT_MSG_COMBAT_XP_GAIN", "x")
gain(500, 60, 0.2)
check(T.state().kills == 2, "kill message then gain counts a kill")
check(T.state().xp == 1000, "session XP adds up: " .. tostring(T.state().xp))

-- Rate: 1000 XP in two minutes is too short a time to tell a pace (one turn-in would swing it): no time to level
-- yet; the last 15 minutes' rate is there.
s = P.Stats()
check(s.rate == nil and s.timeToLevel == nil, "no pace before ten minutes: " .. tostring(s.rate))
check(s.rollingRate and math.abs(s.rollingRate - 30000) < 1, "rolling rate 30k: " .. tostring(s.rollingRate))
-- Ten minutes in, with nothing more: 1000 XP over 600 s -> 6000 XP/h, the walk counted too.
g.server = g.server + 480
s = P.Stats()
check(s.rate and math.abs(s.rate - 6000) < 1, "session pace 6k: " .. tostring(s.rate))
check(s.timeToLevel and math.abs(s.timeToLevel - (8000 / 6000 * 3600)) < 1, "time to level")
check(P.Line():find("XP/h", 1, true), "line has the rate: " .. P.Line())
check(P.Line():find("to 21", 1, true), "line has the next level: " .. P.Line())

-- Quest: QUEST_TURNED_IN before the gain.
g.time = g.time + 10
T.event("QUEST_TURNED_IN", 123, 2000, 0)
gain(2000, 30, 0.1)
check(T.state().quests == 1 and T.state().kills == 2, "turn-in then gain is a quest")
-- Quest: the gain first (and a kill message for it), the turn-in after: the kill is taken back.
g.time = g.time + 10
gain(1500, 30, 0)
T.event("CHAT_MSG_COMBAT_XP_GAIN", "x")
check(T.state().kills == 3, "looked like a kill at first")
T.event("QUEST_TURNED_IN", 124, 1500, 0)
check(T.state().kills == 2 and T.state().quests == 2, "kill taken back when the turn-in comes after")

-- Level up: what was left of the old level plus what is on the new one.
local before = T.state().xp
g.xp = 9800
T.event("PLAYER_XP_UPDATE", "player")
g.level, g.xp, g.xpMax = 21, 300, 11000
g.server = g.server + 30
T.event("PLAYER_LEVEL_UP", 21)
T.event("PLAYER_XP_UPDATE", "player")
local d = T.state().xp - before
check(d == (9800 - 5500) + 200 + 300, "level-up gain counted across the level: " .. d)
check(T.state().levels[20] and T.state().levels[20].seconds > 0, "time at level 20 saved")

-- Level up read while UnitLevel still gives the old level: counted once, across the level.
before = T.state().xp
g.xp = 10500
T.event("PLAYER_XP_UPDATE", "player")
local base = T.state().xp
g.level, g.xp, g.xpMax = 21, 400, 11000
local real = UnitLevel
_G.UnitLevel = function() return 21 end -- still the old level in the same frame
g.level = 21
T.event("PLAYER_XP_UPDATE", "player")
check(T.state().xp == base, "XP drop on the old level waits for the level")
T.event("PLAYER_LEVEL_UP", 22)
_G.UnitLevel = real
g.level = 22
T.event("PLAYER_XP_UPDATE", "player")
check(T.state().xp - base == (11000 - 10500) + 400, "stale level-up counted once: " .. (T.state().xp - base))
g.xpMax = 12000

-- A gain that went down (zone-in glitch) is not counted.
before = T.state().xp
g.xp = 100
T.event("PLAYER_XP_UPDATE", "player")
check(T.state().xp == before, "negative delta ignored")

-- Kills to level with rested XP: base kill XP 100, rested pool 1000 (10 kills at 200), the rest at 100.
do
    T.reset()
    g.level, g.xp, g.xpMax, g.rested = 30, 0, 5000, 0
    T.event("PLAYER_ENTERING_WORLD")
    for _ = 1, 3 do
        g.time = g.time + 5
        gain(100, 10, 0)
        T.event("CHAT_MSG_COMBAT_XP_GAIN", "x")
    end
    g.rested = 1000
    local st = P.Stats()
    local rem = 5000 - 300
    check(st.killsToLevel == math.ceil(10 + (rem - 2000) / 100), "kills to level with rested: " .. tostring(st.killsToLevel))
    g.rested = 0
end

-- Ready XP: complete quests' rewards; level-up text when they cover the rest.
g.log = { { questID = 1, complete = true }, { questID = 2, complete = false }, { isHeader = true } }
g.rewards = { [1] = 5500, [2] = 9999 }
P.LogChanged()
s = P.Stats()
check(s.readyXP == 5500 and s.readyCount == 1, "ready XP only of complete quests")
check(s.allXP == 5500 + 9999 and s.allCount == 2, "all quests' XP counts the unfinished too")
local right, green = P.Right()
check(right and right:find("Hand in", 1, true) and green, "right side shows handing in: " .. tostring(right))
g.rewards[1] = 20000
P.LogChanged()
s = P.Stats()
right = P.Right()
check(s.afterLevel > s.level and right:find("Hand in: level " .. s.afterLevel, 1, true),
    "ready XP that gives the level names it: " .. tostring(right))
check(s.afterPercent >= 0 and s.afterPercent < 100, "percent into the new level")
g.log = { { questID = 2, complete = false } }
P.LogChanged()
right, green = P.Right()
check(right and right:find("Log +", 1, true) and not green, "nothing finished: the log's worth: " .. tostring(right))

-- Resume: a reload within 10 minutes keeps the session; a long break starts a new one.
local start = T.state().start
local db = QuestTrackerProDB.pace
T.reset()
g.server = db.last + 120
T.event("PLAYER_ENTERING_WORLD")
check(T.state().start == start and T.state().xp > 0, "session resumed after a reload")
T.reset()
g.server = g.server + 3600
T.event("PLAYER_ENTERING_WORLD")
check(T.state().start ~= start and T.state().xp == 0, "new session after a long break")
check(T.state().levels[20], "per-level times kept across sessions")

-- Active: not at max level, not with XP switched off.
check(P.Active(), "levelling: active")
g.xpOff = true
check(not P.Active(), "XP switched off: inactive")
g.xpOff = false
g.level = 60
check(not P.Active(), "max level: inactive")

-- Secret values are never read as numbers.
_G.issecretvalue = function() return true end
T.reset()
load("Pace.lua")
P, T = ns.Pace, ns.Pace._test
T.event("PLAYER_ENTERING_WORLD")
check(P.Stats() == nil, "secret XP values: no stats, no error")
_G.issecretvalue = nil

-- Durations
load("Pace.lua")
P = ns.Pace
check(P.Duration(30) == "<1m", "under a minute")
check(P.Duration(42 * 60) == "42m", "minutes")
check(P.Duration(3600 + 5 * 60) == "1h 05m", "hours")
check(P.Short(18400) == "18k" and P.Short(1840) == "1.8k" and P.Short(184) == "184", "short numbers")

print(("Pace Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
