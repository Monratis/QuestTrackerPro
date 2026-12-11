-- Unit tests for drop chances: Wowhead Forever counts only (ForeverDrops.lua), never Classic tables.
-- Run with: lua.exe tests/test_drop_rates.lua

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

local function frame()
    return setmetatable({}, { __index = function() return function() end end })
end
_G.CreateFrame = function() return frame() end
_G.GetLocale = function() return "enUS" end
_G.UIParent = frame()
-- Classic tables that must be ignored (cmangos said 80% for every gnoll).
_G.LibQuestieDB = { Support = { Get = function(name)
    if name == "QuestieClassicItemDrops" then
        return { wowheadData = "return { [725] = { [117] = 14.1 } }", cmangosData = "return { [725] = { [117] = 80.0, [98] = 80.0 } }" }
    end
    return {}
end } }

local ns = {}
for _, file in ipairs({ "Locales.lua", "ForeverDrops.lua", "Core.lua" }) do
    assert(addonfile(file))("QuestTrackerPro", ns)
end
check(type(ns.ForeverDrops) == "table", "Forever drop table loaded")

-- Gnoll Paw (Wowhead Forever: Riverpaw Gnoll 30.08% of 36221 kills, Riverpaw Bandit 3.03% of 33 kills).
ns.ForeverDrops[725] = { 95, 0, 117484, 117, 30.08, 36221, 125, 3.03, 33, 453, 2.02, 942 }
check(ns.DropRate(725, 117) == 30.08, "Forever chance used, not cmangos 80%")
check(ns.DropRate(725, 453) == 2.02, "small but sound sample shown")
check(ns.DropRate(725, 125) == nil, "33 kills: too few, not shown")
check(ns.DropRate(725, 95) == nil, "0% over many kills: not a source")
check(ns.DropRate(725, 98) == nil, "NPC without Forever data: unknown, no Classic fallback")
check(ns.DropRate(999999, 117) == nil, "item without Forever data: unknown")
check(ns.DropRate(nil, 117) == nil and ns.DropRate(725, nil) == nil, "missing IDs")
check(ns.FormatDropRate(ns.DropRate(725, 117)) == "30%", "formatted")
ns.ForeverDrops[17422] = { 14763, 200, 60 }
check(ns.DropRate(17422, 14763) == 100, "more drops than kills: capped at 100%")

print(("Drop Rate Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
