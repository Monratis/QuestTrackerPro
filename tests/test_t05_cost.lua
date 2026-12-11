-- Unit tests for the Tier 0.5 chain cost summary (Tier05Cost.lua).
-- Run with: lua tests/test_t05_cost.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
local addonfile = dofile((ROOT ~= "" and ROOT or ".") .. "/tests/files.lua")(ROOT) -- addon files by name, through the .toc
if ROOT == "" then ROOT = "." end

local passed, failed = 0, 0
local function checkEq(actual, expected, msg)
    if actual == expected then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write(("FAIL: %s (expected %s, got %s)\n"):format(tostring(msg), tostring(expected), tostring(actual)))
    end
end

local ns = {}
local chunk = assert(addonfile("Tier05Cost.lua"))
chunk("QuestTrackerPro", ns)
local M = ns.T05Cost

local G = 10000
-- Known prices: Fel Elemental Rod 40g, Hallowed Brazier 133g 33s 33c, Enchanted Leather 20s; the rest unknown.
local PRICES = { [21939] = 40 * G, [22014] = 1333333, [12810] = 2000 }

local function api(state)
    return {
        faction = state.faction or "Alliance", class = state.class or "DRUID",
        done = function(id) return state.done and state.done[id] or false end,
        onQuest = function(id) return state.on and state.on[id] or false end,
        count = function(id) return state.bags and state.bags[id] or 0 end,
        price = function(id) return (state.prices or PRICES)[id] end,
        itemName = function(_, fallback) return fallback end,
    }
end

checkEq(M.isStep(84147), true, "An Earnest Proposition (Alliance druid) is a step")
checkEq(M.isStep(8921), true, "The Ectoplasmic Distiller is a step")
checkEq(M.isStep(12345), false, "an unrelated quest is not a step")

-- On the first step: everything is ahead.
local s = M.summary(api({ on = { [84147] = true } }))
checkEq(#s.groups, 4, "four gear groups")
checkEq(s.groups[1].pieces[1], "Wildheart Bracers", "first group is the bracers")
checkEq(s.groups[1].cost, 20 * G, "bracers: 20g quest fee")
checkEq(s.groups[1].done, false, "bracers not done yet")
checkEq(s.groups[2].pieces[1] .. "+" .. s.groups[2].pieces[2], "Wildheart Belt+Wildheart Gloves", "second group pieces")
checkEq(s.groups[2].cost, 80 * G, "belt and gloves: 40g fee + 40g rod (materials unknown)")
checkEq(s.groups[2].unknown, true, "belt and gloves: materials without price")
checkEq(s.groups[3].cost, 20 * 2000, "boots, legs, shoulders: 20 Enchanted Leather")
checkEq(s.groups[4].cost, 1333333, "helm and chest: Hallowed Brazier")
checkEq(s.total, 20 * G + 80 * G + 40000 + 1333333, "total of known prices")
checkEq(s.unknown, true, "some prices unknown")

-- Further on (Anthion's Strange Request in the log), with the leather already in the bags.
s = M.summary(api({ on = { [8947] = true }, bags = { [12810] = 20 } }))
checkEq(s.groups[1].done, true, "bracers done once later steps are reached")
checkEq(s.groups[2].done, true, "belt and gloves done")
checkEq(s.groups[2].cost, 0, "nothing left for belt and gloves")
checkEq(s.groups[3].cost, 0, "leather in the bags costs nothing")
checkEq(s.total, 1333333, "only the brazier is left at a known price")

-- A completed earlier step through the old quest ID.
s = M.summary(api({ done = { [8905] = true } }))
checkEq(s.groups[1].done, true, "old An Earnest Proposition counts")
checkEq(s.groups[1].cost, 0, "no fee once done")

-- Horde shaman uses its own IDs and Tier 0 pieces.
s = M.summary(api({ faction = "Horde", class = "SHAMAN", on = { [84160] = true } }))
checkEq(s.groups[1].pieces[1], "Bindings of Elements", "Horde shaman bracers")
checkEq(s.groups[1].cost, 20 * G, "Horde shaman fee")

-- Unknown class: nothing.
checkEq(M.summary(api({ class = "DEATHKNIGHT" })), nil, "unknown class gives nil")

-- Owner of a step (the chain must never show the other faction's variant).
do
    local f, c = M.owner(84147)
    checkEq(f, "Alliance", "84147 is Alliance")
    checkEq(c, "DRUID", "84147 is a druid step")
    f, c = M.owner(8923)
    checkEq(f, "Horde", "8923 (Horde summons) is Horde")
    checkEq(c, nil, "8923 has no class")
    checkEq(M.owner(8921), nil, "a shared step has no owner")
    checkEq(M.sameStep(84147)[1], 8905, "new EP (Alliance druid) = old 8905")
    checkEq(M.sameStep(8905)[1], 84147, "old EP = new one")
    checkEq(M.sameStep(8921), nil, "a shared step has no twin")
end

print(("Tier 0.5 Cost Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
