-- The bundled list of quests nobody can take on Forever (used without Questie).
local ROOT = (arg and arg[0] or ""):match("^(.*)[/\\]tests[/\\]") or "."
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)
local ns = {}
assert(addonfile("ForeverHiddenQuests.lua"))("QuestTrackerPro", ns)

local hidden = ns.HiddenQuests
assert(hidden[787], "a quest that is not in the game")
assert(hidden[1374], "removed on Forever")
assert(hidden[6642], "a later content phase")
assert(not hidden[7490], "the current content phase")
assert(not hidden[2], "an ordinary quest")

print("Hidden Quests Tests finished: 5 passed, 0 failed")
