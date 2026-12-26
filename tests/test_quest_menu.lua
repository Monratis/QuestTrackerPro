-- QuestMenu.lua: hidden and minimised quests, and folding or hiding the tracker in combat and instances.
local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
local fighting = false
_G.InCombatLockdown = function() return fighting end
_G.C_QuestLog = {}
local db, settings = {}, { collapsed = false }
local shown, synced = true, 0
local C = { untracked = function() db.untracked = db.untracked or {}; return db.untracked end }
C.frame = { IsShown = function() return shown end, Hide = function() shown = false end }
local here = {}
local ns = { L = setmetatable({}, { __index = function(_, k) return k end }), InitDB = function() return db end,
    TrackerShare = { C = C, here = here, settings = function() return settings end,
        syncItems = function() synced = synced + 1 end } }
assert(dofile("tests/files.lua")(".")("QuestMenu.lua"))("QuestTrackerPro", ns)

local function ids(list)
    local t = {}
    for _, e in ipairs(list) do t[#t + 1] = e.id end
    return table.concat(t, ",")
end
local all = { { id = 1 }, { id = 2 }, { id = 3 } }

-- hidden from the menu: stays, though the game tracks it again after progress
C.hideQuest(2)
C.onWatch(2, true)
C.onWatch(2, false)
check(ids(C.splitHidden(all)) == "1,3", "menu-hidden stays hidden: " .. ids(C.splitHidden(all)))
-- untracked in the quest log: back when tracked again
C.onWatch(3, true)
check(ids(C.splitHidden(all)) == "1", "untracked leaves the tracker")
C.onWatch(3, false)
check(ids(C.splitHidden(all)) == "1,3", "tracked again is back")
C.unhideQuest(2)
check(ids(C.splitHidden(all)) == "1,2,3", "shown again from the list")

C.toggleMinimized(1)
check(C.isMinimized(1), "minimised")
C.toggleMinimized(1)
check(not C.isMinimized(1), "maximised")
C.toggleMinimized(1)
C.hideQuest(1)
C.forgetQuestChoices(1)
check(not C.isMinimized(1) and ids(C.splitHidden(all)) == "1,2,3", "a quest gone is forgotten")

-- picked on the map: a hidden quest shows while it is the pick
C.hideQuest(2)
ns.Arrow = { Picked = function() return 2 end, Release = function() end }
check(ids(C.splitHidden(all)) == "1,2,3", "the pick shows though hidden")
ns.Arrow = nil
check(ids(C.splitHidden(all)) == "1,3", "hidden again after it")

-- hiding the game's chosen quest lets the choice go too
local super = 3
_G.C_SuperTrack = { GetSuperTrackedQuestID = function() return super end, SetSuperTrackedQuestID = function(q) super = q end }
C.hideQuest(3)
check(super == 0, "the game's choice of a hidden quest is let go")
C.unhideQuest(3)

-- fold in combat: only its own fold is undone
settings.combatCollapse = true
C.autoFold()
check(not settings.collapsed, "no fight, no fold")
fighting = true
C.autoFold()
check(settings.collapsed, "folded in a fight")
fighting = false
C.autoFold()
check(not settings.collapsed, "unfolded after it")
settings.collapsed = true
fighting = true
C.autoFold()
fighting = false
C.autoFold()
check(settings.collapsed, "one folded by the player stays folded")
-- opened by hand in an instance: left open there
settings.collapsed, settings.combatCollapse, settings.instanceCollapse = false, false, true
here.inInstance = true
C.autoFold()
check(settings.collapsed, "folded in an instance")
settings.collapsed = false
C.foldByHand()
C.autoFold()
check(not settings.collapsed, "opened by hand stays open")
here.inInstance = false
C.autoFold()
here.inInstance = true
C.autoFold()
check(settings.collapsed, "folded again on the next visit")

C.hideWhenAsked()
check(shown, "not hidden unless asked")
settings.instanceHide = true
C.hideWhenAsked()
check(not shown and synced == 1, "hidden in an instance, item buttons put away")
here.inInstance = false
shown = true -- (drawn again by the next pass)
C.hideWhenAsked()
check(shown, "back outside")


print(("Quest Menu Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
