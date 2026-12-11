-- Arrow.lua: the turn of the arrow and the distance to a path's leg.
local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
_G.math.atan2 = math.atan2 or math.atan
local ns = { L = setmetatable({}, { __index = function(_, k) return k end }) }
assert(dofile("tests/files.lua")(".")("Arrow.lua"))("QuestTrackerPro", ns)
local T = ns.Arrow._test
local pi = math.pi
-- World x north, y west. Facing north, a target to the west: a quarter turn counter-clockwise (left).
check(math.abs(T.angle(0, 0, 0, 100, 0) - pi / 2) < 1e-9, "west while facing north: +pi/2")
check(math.abs(T.angle(0, 0, 100, 0, 0)) < 1e-9, "north while facing north: straight on")
-- Facing west, a target to the north: a quarter turn clockwise (right).
check(math.abs(T.angle(0, 0, 100, 0, pi / 2) + pi / 2) < 1e-9, "north while facing west: -pi/2")
check(math.abs(T.toLeg(50, 30, { x = 0, y = 0 }, { x = 100, y = 0 }) - 30) < 1e-9, "beside a leg")
check(math.abs(T.toLeg(-40, 30, { x = 0, y = 0 }, { x = 100, y = 0 }) - 50) < 1e-9, "before a leg's start")
-- A stop with an objective and a quest handed in at the same place: both named in the title.
_G.C_QuestLog = { GetTitleForQuestID = function(id) return "Q" .. id end }
ns.L.ARROW_DO, ns.L.ARROW_ALSO, ns.L.ARROW_TURNIN, ns.L.ARROW_MORE = "%s: %s", "%s | %s", "Hand in: %s", "%s +%d"
local title = T.stepTitle({ kind = "obj", label = "Wolves", quests = { 1, 2 }, turnins = { 2 }, doing = { [1] = true } })
check(title == "Wolves: Q1 | Hand in: Q2", "mixed title: " .. title)
check(T.stepTitle({ kind = "obj", label = "W", quests = { 1 }, turnins = { 1 }, doing = { [1] = true } }) == "W: Q1",
    "a quest done and handed in at one place: named once")
check(T.stepTitle({ kind = "turnin", quests = { 3 } }) == "Hand in: Q3", "turn-in title")
-- A waypoint for a quest lets go only on real progress: of its own objective, the quest complete or gone; never on
-- an empty read (a loading screen) or another objective finishing.
do
    local objs, complete, inLog = { { finished = false }, { finished = false } }, false, true
    ns.QT = { onQuest = function() return inLog end }
    _G.C_QuestLog.IsComplete = function() return complete end
    _G.C_QuestLog.GetQuestObjectives = function() return objs end
    local t = { forQuest = 5, forObjective = 2 }
    t.progress = T.progress(5, 2)
    check(not T.served(t), "nothing moved: kept")
    objs = {}
    check(not T.served(t), "empty read: kept")
    objs = { { finished = true }, { finished = false } }
    check(not T.served(t), "another objective finished: kept")
    objs = { { finished = true }, { finished = true } }
    check(T.served(t), "its objective finished: served")
    local w = { forQuest = 5 }
    objs = { { finished = false } }
    w.progress = T.progress(5)
    complete = true
    check(T.served(w), "quest complete: served")
    complete, inLog = false, false
    check(T.served(w), "quest gone: served")
end
-- In game GetUnitSpeed may answer a secret number: comparing it raised "attempt to compare a secret number value"
-- every tick. Moving is told from the player's own place instead.
do
    local fh = io.open("Levelling/Arrow.lua", "r")
    local src = fh and fh:read("*a") or ""
    if fh then fh:close() end
    check(src ~= "" and not src:find("GetUnitSpeed%s*%(", 1), "Arrow.lua compares no GetUnitSpeed value")
end
-- At the level cap there is no guide: the arrow leads only to the quest the player picked in the game.
do
    local level, st, inLog = 59, 7, true
    _G.UnitLevel = function() return level end
    _G.GetMaxPlayerLevel = function() return 60 end
    _G.C_SuperTrack = { GetSuperTrackedQuestID = function() return st end }
    ns.QT = { onQuest = function() return inLog end }
    check(not T.capped(), "level 59: the guide")
    level = 60
    check(T.capped(), "level 60: no guide")
    check(T.pickedQuest() == 7, "the game's pick is the arrow's quest")
    inLog = false
    check(T.pickedQuest() == nil, "a pick no longer in the log: nothing")
    inLog, st = true, 0
    check(T.pickedQuest() == nil, "nothing picked: nothing")
end
-- A ghost is led to the body: found on the player's map or a parent of it; alive: nothing.
do
    local ghost, at = true, { [20] = { 0.25, 0.5 } }
    _G.UnitIsGhost = function() return ghost end
    _G.C_Map = {
        GetBestMapForUnit = function() return 10 end,
        GetMapInfo = function(m) return { parentMapID = m == 10 and 20 or 0 } end,
    }
    _G.C_DeathInfo = { GetCorpseMapPosition = function(m)
        local p = at[m]
        return p and { GetXY = function() return p[1], p[2] end } or nil
    end }
    local m, x, y = T.corpseSpot()
    check(m == 20 and math.abs(x - 25) < 1e-9 and math.abs(y - 50) < 1e-9, "ghost: body on the parent map")
    at = {}
    check(T.corpseSpot() == nil, "body not known: nothing")
    ghost, at = false, { [10] = { 0.1, 0.1 } }
    check(T.corpseSpot() == nil, "alive: nothing")
end
print(("Arrow Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
