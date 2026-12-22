-- Body.lua: a quest the player stopped tracking is left off the route, until tracked again or picked.
local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
local hooks = {}
_G.hooksecurefunc = function(_, name, fn) hooks[name] = fn end
_G.C_QuestLog = { RemoveQuestWatch = function() end, AddQuestWatch = function() end }
_G.UnitLevel = function() return 10 end
local db, forgot, wanted = {}, 0, nil
local C = {}
local ns = { L = setmetatable({}, { __index = function(_, k) return k end }), InitDB = function() return db end,
    TrackerShare = { C = C, zone = { dungeons = {} }, questZone = function() return 1 end,
        isTracked = function(e) return e.watched end,
        tooHard = function() return false end },
    Route = { Forget = function() forgot = forgot + 1 end, Wanted = function() return wanted end } }
assert(dofile("tests/files.lua")(".")("Body.lua"))("QuestTrackerPro", ns)

local all = { { id = 1, info = {} }, { id = 2, info = {}, complete = true } }
local function ids()
    local t = {}
    for _, e in ipairs(C.routeQuests(all)) do t[#t + 1] = e.id end
    return table.concat(t, ",")
end
check(ids() == "1,2", "never tracked is not untracked: " .. ids())
hooks.RemoveQuestWatch(1)
hooks.RemoveQuestWatch(2)
check(ids() == "" and forgot == 2, "untracked quests leave the route, which is planned again")
wanted = 2
check(ids() == "2", "a picked one is kept: " .. ids())
wanted = nil
hooks.AddQuestWatch(1)
check(ids() == "1", "tracked again: back on the route: " .. ids())

print(("Untracked Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
