-- Unit tests for Together.lua (what the party here shares) and the route going to what a member still needs.
-- Run with: lua.exe tests/test_together.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
if ROOT == "" then ROOT = "." end
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
    end
end

local settings = {}
local units = { player = { name = "Me", map = 1 }, party1 = { name = "Ann", map = 1 }, party2 = { name = "Bob", map = 2 } }
local onQuest = {} -- unit -> questID -> true/false
local mine = { [1] = true, [2] = true }
_G.GetTime = function() return 100 end
_G.geterrorhandler = function() return function(e) error(e) end end
_G.IsInGroup = function() return true end
_G.IsInRaid = function() return false end
_G.GetNumGroupMembers = function() return 3 end
_G.IsInInstance = function() return false end
_G.UnitExists = function(u) return units[u] ~= nil end
_G.UnitIsConnected = function() return true end
_G.UnitName = function(u) return units[u] and units[u].name end
_G.UnitClass = function() return "Mage", "MAGE" end
_G.C_Map = { GetBestMapForUnit = function(u) return units[u] and units[u].map end }
_G.C_QuestLog = {
    IsUnitOnQuest = function(u, id) return onQuest[u] and onQuest[u][id] end,
    IsPushableQuest = function() return true end,
    GetLogIndexForQuestID = function(id) return mine[id] and id or nil end,
    IsQuestFlaggedCompleted = function() return false end,
}

local remote = {}
local ns = {
    InitDB = function() return { quests = settings } end,
    PartyProgress = { All = function() return remote end },
}
assert(addonfile("Together.lua"))("QuestTrackerPro", ns)
local T = ns.Together

local near = T.Near()
check(#near == 1 and near[1].name == "Ann", "only the member in the player's zone is here")

-- a name or a class the game keeps secret: may be asked nothing (not compared, not used as a key)
do
    local hidden = setmetatable({}, { __index = function() error("a secret value was read") end,
        __eq = function() error("a secret value was compared") end })
    local name, class = _G.UnitName, _G.UnitClass
    _G.issecretvalue = function(v) return rawequal(v, hidden) end
    _G.UnitName = function() return hidden end
    local ok, list = pcall(T.Near)
    check(ok and #list == 0, "a member whose name is secret is left out: " .. tostring(list))
    check(select(2, pcall(T.Finished, 1, hidden, false)) == false, "nothing is known about a secret name")
    _G.UnitName, _G.UnitClass = name, function() return hidden, hidden end
    _G.RAID_CLASS_COLORS = setmetatable({}, { __index = function(_, k)
        if rawequal(k, hidden) then error("a secret value was used as a key") end
    end })
    ok, list = pcall(T.Near)
    check(ok and #list == 1 and list[1].label == "Ann", "a secret class leaves the name uncoloured: " .. tostring(list))
    _G.UnitClass, _G.RAID_CLASS_COLORS, _G.issecretvalue = class, nil, nil
end

remote = {
    [1] = { Ann = { { typ = "m", id = 11, ful = 2, req = 8 } } },
    [2] = { Bob = { { typ = "m", id = 22, ful = 0, req = 8 } } },
    [3] = { Ann = { { typ = "m", id = 33, ful = 0, req = 1 } } },
}
local list = { { id = 1, complete = true }, { id = 2 } }
T.Mark(list)
check(list[1].together and list[1].together.helps["m:11"], "a finished quest a member here still needs is shared")
check(list[2].together == nil, "a member elsewhere shares nothing")

local offers = T.Offers(near, function() return true end)
check(#offers == 1 and offers[1].id == 3, "the quest only they have is offered")

onQuest.party1 = { [2] = false }
local shares = T.Shares(list, near)
check(#shares == 1 and shares[1].entry.id == 2, "our quest they lack can be shared")

onQuest.party1 = { [2] = true }
T.Mark(list)
check(list[2].together and not list[2].together.helps, "on it without the addon: shared, nothing known to help with")

check(#T.News(list) == 2 and #T.News(list) == 0, "each shared quest is announced once")
local later = { { id = 9, together = {} } }
check(#T.News(later) == 0, "no second notice right after one")
_G.GetTime = function() return 200 end
check(#T.News(later) == 1, "it comes with the next one")

local said = {}
T.Explain(list, function(line) said[#said + 1] = line end)
check(table.concat(said, "\n"):find("Ann: here", 1, true) and table.concat(said, "\n"):find("Bob: not here", 1, true),
    "/qb party says who counts as here")

settings.partyTogether = false
T.Mark(list)
check(list[1].together == nil and #T.Near() == 0, "switched off: nothing shared")
settings.partyTogether = nil

-- A member who finished (handed in) a quest we still have is not offered it again.
_G.ERR_QUEST_PUSH_ALREADY_DONE_S = "%s has already completed that quest."
onQuest.party1 = { [2] = true }
local l2 = { { id = 2 } }
T.Mark(l2)
onQuest.party1 = { [2] = false }
check(#T.Shares(l2, near) == 0, "seen on the quest and gone now: done, not offered")
onQuest.party1 = { [2] = true }
T.Mark(l2)
check(l2[1].together, "took it again: shared once more")

onQuest.party1 = { [7] = false }
local l7 = { { id = 7 } }
check(#T.Shares(l7, near) == 1, "never seen on it: can be shared")
T.Pushed(7)
T.OnSystemMessage("Ann has already completed that quest.")
check(#T.Shares(l7, near) == 0, "'already completed' answer: not offered again")
check(T.Finished(7, "Ann-Realm", nil), "names with a realm match")

-- The route: an objective the player finished but a member needs gets a stop; a shared camp goes first.
local function place(x) return { { cont = 1, wx = x, wy = 0 } } end
local objectives = { [1] = { { "Kobold", "m:11", 900 } }, [4] = { { "Boar", "m:44", -800 } }, [5] = { { "Wolf", "m:55", 900 } } }
ns.QT = {
    groups = function(id, mode)
        local out = {}
        if mode == "objective" then
            for _, o in ipairs(objectives[id] or {}) do out[#out + 1] = { key = o[1], label = o[1], match = o[2], pts = place(o[3]) } end
        else
            out[1] = { label = "giver", pts = place(10) }
        end
        return out
    end,
    objectiveDone = function() return false end,
}
assert(addonfile("Route.lua"))("QuestTrackerPro", ns)
local R = ns.Route
local pos = { cont = 1, wx = 0, wy = 0 }

local stops = R.Order({ { id = 1, complete = true } }, pos, 40)
check(stops and #stops == 1, "a finished quest alone: only its turn-in")
R._test.reset()
local order
stops, order = R.Order({ { id = 1, complete = true, together = { names = { "Ann" }, helps = { ["m:11"] = true } } } }, pos, 40)
check(stops and #stops == 2 and stops[order[1]].members[1].kind == "obj", "the member's objective first, then the turn-in")
R._test.reset()
stops, order = R.Order({ { id = 1, complete = true, together = { who = { "Ann" }, helps = { ["m:11"] = true } } } }, pos, 40)
check(stops[order[1]].with == "Ann", "the step says with whom")

local function firstCamp(together)
    R._test.reset()
    local l = { { id = 4 }, { id = 5, together = together } }
    R.Order(l, pos, 40)
    return l[2].routeStep < l[1].routeStep
end
check(not firstCamp(nil), "alone: the nearer camp first")
check(firstCamp({ names = { "Ann" } }), "shared: its camp first, though a little farther")

-- A secret chat message (16001): type() says "string", reading it is an error - left alone.
local secretText = "Cid has already completed that quest."
_G.issecretvalue = function(v) return v == secretText end
T.Pushed(77)
T.OnSystemMessage(secretText)
check(not T.Finished(77, "Cid"), "a secret system message is not read")
_G.issecretvalue = nil
T.OnSystemMessage(secretText)
check(T.Finished(77, "Cid"), "the same message, readable, is")

print(("Together Tests finished: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
