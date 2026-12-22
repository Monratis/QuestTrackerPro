-- Talent plan: the game's rules (five points a row, a full prerequisite, the points there are), the order of the
-- plan and what edits it takes, presets, the first talent level, and spending free points in the plan's order.
local ROOT = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]tests[/\\][^/\\]*$")) or "."
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, label)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. label) end
end

local function widget()
    local w = { scripts = {} }
    return setmetatable(w, { __index = function(_, key)
        if key == "SetScript" or key == "HookScript" then return function(self, n, fn) self.scripts[n] = fn end end
        if key == "IsShown" or key == "IsVisible" then return function() return false end end
        if key:match("^Get") then return function() return 0 end end
        if key:match("^%u") then return function() end end
    end })
end
_G.CreateFrame = function() return widget() end
_G.UIParent, _G.GameTooltip = widget(), widget()
_G.C_Timer = { After = function(_, fn) fn() end }
_G.UnitClass = function() return "Warrior", "WARRIOR" end
_G.InCombatLockdown = function() return false end
_G.GetMaxPlayerLevel = function() return 60 end
local said, warned = {}, {}
_G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, t) said[#said + 1] = t end }
local clock = 100
_G.GetTime = function() return clock end
_G.UIErrorsFrame = { AddMessage = function(_, t) warned[#warned + 1] = t end }
_G.StaticPopupDialogs = {}

-- tab 1: A (row 1, 5 ranks), B (row 1, 5 ranks), C (row 2, needs A full); tab 2 far to the right: D (row 1)
local ranks = { [1] = 0, [2] = 0, [3] = 0, [4] = 0 }
local nodes = {
    [1] = { posX = 0, posY = 0, maxRanks = 5, groupIDs = { 1 }, visibleEdges = { { targetNode = 3 } } },
    [2] = { posX = 600, posY = 0, maxRanks = 5, groupIDs = { 1 } },
    [3] = { posX = 0, posY = 600, maxRanks = 1, groupIDs = { 1 } },
    [4] = { posX = 6000, posY = 0, maxRanks = 1, groupIDs = { 2 } },
}
local purchases, commits, free, talented = {}, 0, 0, 0
local pending, rollbacks, refuse, failCommit, dropCommit = {}, 0, false, false, false
local dead, group = false, 1
_G.UnitIsDeadOrGhost = function() return dead end
_G.C_SpecializationInfo = { GetActiveSpecGroup = function() return group end, GetCombatConfigIDForSpecGroup = function() return 7 end }
_G.Constants = { LegacyConsts = { LEGACY_TREE_ADVENTURE_ID = 99, LEGACY_TREE_ADVENTURE_TALENTED_NODE_ID = 500 } }
_G.C_Traits = {
    GetConfigInfo = function() return { treeIDs = { 1 } } end,
    GetTreeNodes = function() return { 1, 2, 3, 4 } end,
    GetNodeInfo = function(cid, id)
        if id == 500 then return { activeRank = talented } end
        local n = nodes[id]
        local info = {}
        for k, v in pairs(n) do info[k] = v end
        info.ranksPurchased, info.entryIDs = ranks[id], { id }
        return info
    end,
    GetEntryInfo = function(_, id) return { definitionID = id } end,
    GetDefinitionInfo = function(id) return { overrideName = "Talent " .. id, overrideIcon = id } end,
    GetConfigIDByTreeID = function() return 8 end,
    GetTreeCurrencyInfo = function() return { { quantity = free } } end,
    -- (the game stages a purchase and a commit makes it real, as the game's own window does)
    PurchaseRank = function(_, id)
        if refuse then return false end
        purchases[#purchases + 1] = id
        pending[#pending + 1] = id
        return true
    end,
    -- (like the game: the nodes that have changes, not every rank)
    GetStagedChanges = function()
        local seen, list = {}, {}
        for _, id in ipairs(pending) do if not seen[id] then seen[id] = true; list[#list + 1] = id end end
        return list, {}, {}
    end,
    RollbackConfig = function() pending = {}; rollbacks = rollbacks + 1 end,
    CommitConfig = function()
        commits = commits + 1
        if failCommit then return false end
        if not dropCommit then
            for _, id in ipairs(pending) do ranks[id] = ranks[id] + 1 end
        end
        pending = {}
        return true
    end,
}

local quests = { talentPlan = true }
local look = { accent = { 1, 1, 1 }, text = { 1, 1, 1 }, dim = { 1, 1, 1 }, title = { 1, 1, 1 }, bg = { 0, 0, 0 } }
local ns = {
    L = setmetatable({}, { __index = function(_, k) return k end }),
    InitDB = function() return { quests = quests } end,
    QT = { look = function() return look end, fonts = { text = "t", title = "h", head = "d" },
        headerHeight = function() return 24 end, skin = function() end },
}
assert(addonfile("TalentPlan.lua"))("QuestTrackerPro", ns)
local P = ns.TalentPlan

local function states()
    local out = {}
    for i, s in ipairs(P.Simulate(P.Steps())) do out[i] = s.state end
    return table.concat(out, ",")
end

-- the rules
check(not P.Add(3) and #P.Steps() == 0, "a second-row talent is refused with no points in the tree")
check(warned[#warned] == "TP_WHY_TIER", "and says why")
for _ = 1, 5 do check(P.Add(1), "a point in the first row") end
check(not P.Add(1), "no sixth rank")
check(warned[#warned] == "TP_WHY_MAX", "max rank says so")
check(P.Add(3), "the second row opens with five points in the tree")
check(not P.Add(3), "its single rank is taken")
check(P.Add(4), "another tree has its own rows")
check(states() == "ok,ok,ok,ok,ok,ok,ok", "the plan is valid")
check(P.Simulate(P.Steps())[3].level == 12, "the third point comes at level 12")

-- the order
check(not P.Remove(1), "a point a later talent stands on is not taken out")
check(warned[#warned] == "TP_NEEDED", "with a reason")
check(not P.Move(5, 1), "the second-row talent cannot go before its fifth point")
check(P.Move(6, 1), "an independent talent moves")
check(P.Steps()[7] == 3 and P.Steps()[6] == 4, "and is where it was put")
check(P.RemoveNode(4) and #P.Steps() == 6, "right-click takes the last point of a talent out")

-- what the game says is learned
ranks[1] = 5
check(states() == "done,done,done,done,done,ok", "learned points are done and the rest follows")
ranks[1] = 0

-- a plan that went wrong (levelled differently) is mended
P.Steps()[1], P.Steps()[6] = 3, 1
check(states():find("bad"), "a point before its row is bad")
check(P.AutoOrder() == 0 and states() == "ok,ok,ok,ok,ok,ok", "the order is fixed")
check(P.Steps()[6] == 3, "the talent that needs the row moved after it")

-- the legacy Talented talent: points start sooner, the same number in all
talented = 5
check(P.FirstLevel() == 5 and P.Simulate(P.Steps())[1].level == 5, "starts at level 5 with Talented full")
talented = 0

-- presets
P.New("Second")
check(#P.Steps() == 0 and select(2, P.Presets()) == 2, "a new preset is empty and active")
check(P.Add(1), "plan in it")
P.Select(1)
check(#P.Steps() == 6, "the first preset is as it was")
P.Select(2); P.Rename("PvP")
check(P.Presets()[2].name == "PvP", "renamed")
P.Duplicate()
check(#P.Presets() == 3 and #P.Steps() == 1, "duplicated with its points")
P.Delete()
check(#P.Presets() == 2, "deleted")
P.Select(1)

-- spending free points in order
free = 3
check(P.Learn(true) == 3, "three free points, three learned")
check(purchases[1] == 1 and purchases[2] == 1 and purchases[3] == 1 and commits == 1, "in the plan's order, saved once")
local got, auto = P.Recent()
check(#got == 3 and auto and got[1].name == "Talent 1" and got[3].rank == 3, "what was learned by itself is kept for the level up")
local nxt = P.Next()
check(nxt and nxt.name == "Talent 1" and nxt.rank == 4, "and the next point of the plan can be told")
purchases = {}
free = 0
check(P.Learn(true) == 0 and #purchases == 0, "nothing to spend, nothing spent")

-- safety: auto-learn is careful, and stops itself at the first thing that is not as expected
local function reset(steps)
    clock = clock + 200 -- (each case starts with no tries behind it)
    P.Update() -- (and with no stop)
    for id in pairs(ranks) do ranks[id] = 0 end
    P.Clear()
    for _, id in ipairs(steps) do check(P.Add(id), "plan " .. id) end
    purchases, pending, commits, rollbacks, said = {}, {}, 0, 0, {}
    refuse, failCommit, dropCommit, dead = false, false, false, false
    free = 2
end
local function last() return said[#said] or "" end
local function lastIs(key) return last():find(key, 1, true) ~= nil end

-- (a) strictly in order: a point that cannot be taken yet holds back the ones after it
reset({ 1, 1, 1, 1, 1, 3 })
ranks[1] = 5 -- (all five learned; the row 2 point is next and can be taken)
check(P.Learn(true) == 1 and purchases[1] == 3, "the next point in order is taken")
reset({ 1, 1, 1, 1, 1, 3 })
P.Steps()[1], P.Steps()[6] = 3, 1 -- (the row 2 talent first: cannot be taken yet; the first-row ones after it could)
check(P.Learn(true) == 0 and #purchases == 0, "a blocked next point holds the later ones back")
check(lastIs("TP_BLOCKED"), "and says so")
local n = #said
check(P.Learn(true) == 0 and #said == n, "only once")
check(P.Halted() == nil, "waiting is not a stop")

-- (b) the game refuses: stops, does not try again by itself, the button clears it
reset({ 2, 2 })
refuse = true
check(P.Learn(true) == 0 and P.Halted() == "TP_HALT_REFUSED", "a refused point stops auto-learn")
refuse = false
check(P.Learn(true) == 0 and #purchases == 0, "and it does not try again by itself")
check(P.Learn(false) == 2 and P.Halted() == nil, "Learn next is the player's: it goes and clears the stop")

-- (c) it must show: points the game did not make real stop it, and nothing is claimed
reset({ 2, 2 })
local before = #P.Recent()
dropCommit = true
check(P.Learn(true) == 2, "sent")
check(P.Halted() == "TP_HALT_UNCONFIRMED" and #P.Recent() == before, "not shown by the game: stopped, not claimed")
P.Update()
check(P.Halted() == nil, "the options clear a stop")

-- (d) the commit fails: rolled back, stopped
reset({ 2, 2 })
failCommit = true
check(P.Learn(true) == 0 and rollbacks == 1 and P.Halted() == "TP_HALT_FAILED", "a failed save is rolled back and stops it")

-- (e) nothing of anyone else's goes with it
reset({ 2, 2 })
local realStaged = _G.C_Traits.GetStagedChanges
_G.C_Traits.GetStagedChanges = function() return { 7, 8, 9 }, {}, {} end
check(P.Learn(true) == 0 and #purchases == 0, "points already waiting in the window: nothing is sent")
local armed = false
local realPurchase = _G.C_Traits.PurchaseRank
_G.C_Traits.PurchaseRank = function(c, id) armed = true; return realPurchase(c, id) end
_G.C_Traits.GetStagedChanges = function() if armed then return { 1, 2, 3 }, {}, {} end return {}, {}, {} end
check(P.Learn(true) == 0 and rollbacks == 1 and P.Halted() == "TP_HALT_STAGE", "more waiting than was sent: rolled back and stopped")
_G.C_Traits.PurchaseRank, _G.C_Traits.GetStagedChanges = realPurchase, realStaged
P.Update()

-- (f) not while dead, and not more than it should
reset({ 2, 2, 2, 2, 2 })
dead = true
check(P.Learn(true) == 0 and #purchases == 0, "not while dead")
dead = false
local sent = 0
for _ = 1, 8 do
    free = 1
    sent = sent + P.Learn(true)
    if P.Halted() then break end
end
check(P.Halted() == "TP_HALT_RATE" and sent <= 4, "at most a few tries in a couple of minutes")
P.Update()

-- (g) a plan for each spec group
reset({ 2, 2 })
group = 2
check(#P.Steps() == 0, "the other spec group has its own plan")
check(P.Learn(true) == 0, "and the first one's does not spend its points")
group = 1
check(#P.Steps() == 2, "the first is as it was")

-- (i) a new point says what it opens up
reset({})
for _ = 1, 4 do P.Add(1) end
said = {}
P.Add(1) -- (the fifth point of the tree opens the next row)
check(lastIs("TP_UNLOCKED"), "a point that opens talents says so")
said = {}
P.Add(2)
check(not lastIs("TP_UNLOCKED"), "and a plain point does not")

-- (j) a talent learned outside the plan: a click plans one more point, never one that is already there
reset({})
ranks[2] = 1 -- (1/5 learned by hand)
check(P.Add(2), "click on a talent that has a point")
local res = P.Simulate(P.Steps())
local pendingCount = 0
for _, st in ipairs(res) do if st.state == "ok" then pendingCount = pendingCount + 1 end end
check(pendingCount == 1, "plans exactly one new point")
ranks[2] = 0

-- (h) copy to the other spec
reset({ 2, 2 })
P.CopyToOtherSpec()
group = 2
check(#P.Steps() == 0 and #P.Presets() == 2, "the copy is a preset of the other spec")
P.Select(2)
check(#P.Steps() == 2, "with the same steps")
group = 1

-- (k) a talent reset: the points that came back are never put into the old plan by themselves
do
    quests.talentAutoLearn = true
    reset({ 1, 1, 1 })
    free = 2
    check(P.Learn(true) == 2, "learns by itself before the reset")
    free = 1
    P.Learn(true)
    for id in pairs(ranks) do ranks[id] = 0 end
    free, purchases, pending = 3, {}, {}
    clock = clock + 200
    check(P.Learn(true) == 0 and #purchases == 0 and P.Halted() == "TP_HALT_RESET", "after a reset: paused")
    P.Update() -- (an option changed: the reset still holds, as after a reload)
    check(P.Learn(true) == 0 and #purchases == 0, "and stays paused")
    check(P.Learn(false) == 3, "Learn next: the player wants it")
    quests.talentAutoLearn = nil
end

print(("Talent Plan Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
