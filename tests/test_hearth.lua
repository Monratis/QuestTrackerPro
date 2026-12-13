-- Unit tests for Hearth.lua: learning the inn, the Hearthstone's cooldown, when "Hearth to <town>" is worth it.
-- Run with: lua.exe tests/test_hearth.lua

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

local g = { bind = "Crossroads", stones = 1, cdStart = 0, cdDur = 0, time = 1000, pos = nil, inInstance = false,
    level = 20, xp = 1000, xpMax = 10000, rewards = {} }
_G.GetBindLocation = function() return g.bind end
_G.GetItemCount = function(item) return item == 6948 and g.stones or 0 end
_G.GetItemCooldown = function() return g.cdStart, g.cdDur, 1 end
_G.GetTime = function() return g.time end
_G.IsInInstance = function() return g.inInstance end
_G.UnitLevel = function() return g.level end
_G.UnitXP = function() return g.xp end
_G.UnitXPMax = function() return g.xpMax end
_G.GetMaxPlayerLevel = function() return 60 end
_G.GetQuestLogRewardXP = function(id) return g.rewards[id] or 0 end
_G.QuestTrackerProDB = {}
local timers = {}
_G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
local frame
_G.CreateFrame = function()
    frame = { scripts = {} }
    function frame:RegisterEvent() end
    function frame:SetScript(k, fn) self.scripts[k] = fn end
    return frame
end

-- Turn-in points: quest id -> { cont, wx, wy }
local turnins = {}
local ns = {
    QT = {
        playerPos = function() return g.pos end,
        groups = function(id)
            local t = turnins[id]
            if not t then return {} end
            return { { pts = { { cont = t[1], wx = t[2], wy = t[3] } } } }
        end,
    },
}
assert(addonfile("Hearth.lua"))("QuestTrackerPro", ns)
local H = ns.Hearth
local function event(...) frame.scripts.OnEvent(frame, ...) end
local function runTimers()
    local list = timers
    timers = {}
    for _, fn in ipairs(list) do fn() end
end

-- Nothing learned yet: no advice.
local far = { cont = 1, wx = 5000, wy = 0 }
local all = { { id = 1, complete = true, info = { title = "A" } }, { id = 2, complete = true, info = { title = "B" } } }
turnins[1] = { 1, 10, 10 }
turnins[2] = { 1, 100, 0 }
check(H.Advice(all, {}, far) == nil, "no inn known yet")

-- Binding at the inn learns its place.
g.pos = { cont = 1, wx = 0, wy = 0, map = 10, x = 50, y = 50 }
event("HEARTHSTONE_BOUND")
runTimers()
check(QuestTrackerProDB.bind and QuestTrackerProDB.bind.name == "Crossroads", "bind learned")
local a = H.Advice(all, {}, far)
check(a and #a.quests == 2 and a.name == "Crossroads", "two turn-ins at the inn: hearth there")

-- Close to the inn: walk.
check(H.Advice(all, {}, { cont = 1, wx = 300, wy = 0 }) == nil, "near the inn: no hearth")
-- Another continent: hearth still works.
check(H.Advice(all, {}, { cont = 2, wx = 0, wy = 0 }) ~= nil, "other continent: hearth")
-- On cooldown.
g.cdStart, g.cdDur = g.time - 100, 3600
check(H.Advice(all, {}, far) == nil, "Hearthstone on cooldown")
g.cdStart = g.time - 3590
check(H.Advice(all, {}, far) ~= nil, "ready within a minute counts")
g.cdStart, g.cdDur = 0, 0
-- No Hearthstone.
g.stones = 0
check(H.Advice(all, {}, far) == nil, "no Hearthstone in the bags")
g.stones = 1
-- Bound somewhere else since: the learned place no longer counts.
g.bind = "Orgrimmar"
check(H.Advice(all, {}, far) == nil, "bound elsewhere: unknown inn")
g.bind = "Crossroads"
-- Quests still open here need more turn-ins to be worth leaving.
local mine = { { complete = false, later = false } }
check(H.Advice(all, mine, far) == nil, "open quests here: two turn-ins are not enough")
all[3] = { id = 3, complete = true, info = { title = "C" } }
all[4] = { id = 4, complete = true, info = { title = "D" } }
turnins[3], turnins[4] = { 1, 0, 50 }, { 1, 50, 50 }
check(H.Advice(all, mine, far) ~= nil, "four turn-ins: worth it even with quests open here")
-- One turn-in that gives the level, nothing open here.
local one = { { id = 1, complete = true, info = { title = "A" } } }
g.rewards[1] = 9500
a = H.Advice(one, {}, far)
check(a and a.levelUp, "one turn-in that levels up")
-- Turn-ins far from the inn do not count.
turnins[5] = { 1, 4000, 0 }
check(H.Advice({ { id = 5, complete = true, info = {} } }, {}, far) == nil, "turn-in far from the inn")
-- Quests already in the turn-in advice, ones with an ender close by and dungeon entrances do not count.
check(H.Advice(all, {}, far, { [1] = true, [2] = true, [3] = true }) == nil or #H.Advice(all, {}, far, { [1] = true, [2] = true, [3] = true }).quests < 2,
    "advice quests skipped")
ns.QT.distance = function(id) return id == 1 and 200 or nil end
local a2 = H.Advice(all, {}, far)
local has1 = false
for _, q in ipairs(a2 and a2.quests or {}) do if q.id == 1 then has1 = true end end
check(not has1, "a quest with an ender close by is turned in on foot")
ns.QT.distance = nil
local realGroups = ns.QT.groups
ns.QT.groups = function() return { { pts = { { cont = 1, wx = 0, wy = 0, entrance = true } } } } end
check(H.Advice(all, {}, far) == nil, "a dungeon entrance near the inn is not a turn-in there")
ns.QT.groups = realGroups

-- In an instance: nothing.
g.inInstance = true
check(H.Advice(all, {}, far) == nil, "not in an instance")
g.inInstance = false

-- After a hearth on the same continent the inn is learned a moment later, where the player arrived.
QuestTrackerProDB.bind = nil
g.pos = { cont = 1, wx = 3000, wy = 3000, map = 10 }
event("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 8690)
check(#timers == 1, "waits for the teleport")
g.pos = { cont = 1, wx = 7, wy = 7, map = 10 }
g.time = g.time + 2
runTimers()
check(QuestTrackerProDB.bind and QuestTrackerProDB.bind.wx == 7, "learned after hearthing")
-- Across continents: the old position a moment after the loading screen is not the inn.
QuestTrackerProDB.bind = nil
g.pos = { cont = 1, wx = 3000, wy = 3000, map = 10 }
event("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 556) -- Astral Recall
g.time = g.time + 2
runTimers()
check(QuestTrackerProDB.bind == nil, "not learned while the position has not moved")
g.pos = nil
g.pos = { cont = 2, wx = 1, wy = 1, map = 20 }
event("PLAYER_ENTERING_WORLD")
check(QuestTrackerProDB.bind and QuestTrackerProDB.bind.cont == 2, "learned after the loading screen")

-- A mage's teleport: offered for the hand-ins of the city it lands in, only when the spell is known.
g.pos = nil
local town = { { id = 6, complete = true, info = { title = "E" } }, { id = 7, complete = true, info = { title = "F" } } }
turnins[6], turnins[7] = { 1, 1700, -4300 }, { 1, 2100, -4600 }
check(H.Advice(town, {}, { cont = 1, wx = -5000, wy = 0 }) == nil, "no teleport known: nothing")
_G.IsSpellKnown = function(id) return id == 3567 end
_G.GetSpellInfo = function() return "Teleport: Orgrimmar" end
_G.GetSpellCooldown = function() return 0, 0 end
g.time = g.time + 5
a = H.Advice(town, {}, { cont = 1, wx = -5000, wy = 0 })
check(a and a.spell == "Teleport: Orgrimmar" and #a.quests == 2, "teleport to the city's hand-ins")
-- Without its reagent: not offered.
_G.IsUsableSpell = function() return false, false end
check(H.Advice(town, {}, { cont = 1, wx = -5000, wy = 0 }) == nil, "no reagent: no teleport")
_G.IsUsableSpell, _G.IsSpellKnown = nil, nil

-- Options expose itemID/spellID/spellName so the arrow's button can use Hearthstone, teleports or gadgets directly.
do
    _G.IsSpellKnown = function(id) return id == 556 or id == 18960 end
    _G.C_Spell = { GetSpellName = function(id) return id == 556 and "Astral Recall" or "Teleport: Moonglade" end }
    _G.GetSpellCooldown = function() return 0, 0 end
    g.stones = 1
    _G.GetItemCount = function(item) return (item == 6948 or item == 18986) and 1 or 0 end
    _G.GetItemInfo = function(id) return id == 18986 and "Ultrasafe Transporter: Gadgetzan" or "Hearthstone" end
    H.Forget()
    local byKey = {}
    for _, o in ipairs(H.Options()) do byKey[o.key] = o end
    check(byKey.hearth and byKey.hearth.itemID == 6948 and byKey.hearth.spellID == nil, "hearth option carries itemID 6948")
    check(byKey.astral and byKey.astral.spellID == 556 and byKey.astral.spellName == "Astral Recall", "astral recall carries spellID & spellName")
    check(byKey[18960] and byKey[18960].spellID == 18960 and byKey[18960].spellName == "Teleport: Moonglade", "moonglade teleport carries spellID & spellName")
    check(byKey[23489] and byKey[23489].itemID == 18986, "gadget carries itemID")
    _G.C_Spell, _G.IsSpellKnown, _G.GetItemInfo = nil, nil, nil
    _G.GetItemCount = function(item) return item == 6948 and g.stones or 0 end
end

-- The inn not learned: the innkeeper in the place of that name.
QuestTrackerProDB.bind = nil
g.bind = "Razor Hill"
_G.CreateVector2D = function(x, y) return { x = x, y = y } end
_G.C_Map = { GetAreaInfo = function(id) return id == 362 and "Razor Hill" or "Elsewhere" end }
_G.C_MapExplorationInfo = { GetExploredAreaIDsAtPosition = function(_, v) return { v.x > 0.5 and 362 or 1 } end }
_G.bit = _G.bit or { band = function(a, b) return math.floor(a / b) % 2 == 1 and b or 0 end }
local npcs = { [1] = { npcFlags = 128, spawns = { [14] = { { 20, 20 } } } }, [2] = { npcFlags = 128, spawns = { [14] = { { 51, 41 } } } } }
ns.QT.db = { Enum = { npcFlags = { INNKEEPER = 128 } }, Npc = { GetAllIds = function() return { 1, 2 } end } }
ns.QT.field = function(_, id, key) return npcs[id][key] end
ns.QT.zone = { areaToMap = { [14] = 1411 } }
ns.QT.toWorld = function(_, x, y) return 1, x * 10, y * 10 end
H._test.findInn()
local b = QuestTrackerProDB.bind
check(b and b.name == "Razor Hill" and b.wx == 510 and b.wy == 410, "the inn found by its innkeeper")

print(("Hearth Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
