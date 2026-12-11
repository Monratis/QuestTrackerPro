-- Unit tests for ns.QuestTrivialRange (Core.lua): WoW Forever's own grey-quest range, never a guess when the game has it.
-- Run with: lua tests/test_trivial_range.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
if ROOT == "" then ROOT = "." end
local addonfile = dofile((ROOT ~= "" and ROOT or ".") .. "/tests/files.lua")(ROOT) -- addon files by name, through the .toc

local passed, failed = 0, 0
local function checkEq(actual, expected, msg)
    if actual == expected then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write(("FAIL: %s (expected %s, got %s)\n"):format(tostring(msg), tostring(expected), tostring(actual)))
    end
end

local function frame()
    return setmetatable({}, { __index = function() return function() end end })
end
_G.CreateFrame = function() return frame() end
_G.GetLocale = function() return "enUS" end
_G.UIParent = frame()
_G.LibQuestieDB = { Support = { Get = function() return {} end } }

local ns = {}
for _, file in ipairs({ "Locales.lua", "ForeverDrops.lua", "Core.lua" }) do
    assert(addonfile(file))("QuestTrackerPro", ns)
end

-- Forever: C_QuestLog.GetTrivialRange is the value its nameplates use.
_G.C_QuestLog = { GetTrivialRange = function() return 10 end }
_G.UnitQuestTrivialLevelRange = function() return 5 end
checkEq(ns.QuestTrivialRange(), 10, "Forever's C_QuestLog.GetTrivialRange first")

-- Without it: the unit query, asked about the player.
local askedUnit
_G.C_QuestLog = {}
_G.UnitQuestTrivialLevelRange = function(unit) askedUnit = unit return 7 end
checkEq(ns.QuestTrivialRange(), 7, "UnitQuestTrivialLevelRange next")
checkEq(askedUnit, "player", "asked about the player")

-- A failing or odd answer falls through, never an error.
_G.C_QuestLog = { GetTrivialRange = function() error("boom") end }
_G.UnitQuestTrivialLevelRange = function() return nil end
checkEq(ns.QuestTrivialRange(), 8, "8 only when the game gives nothing")

-- Nothing at all (no C_QuestLog global): still 8, no error.
_G.C_QuestLog = nil
_G.UnitQuestTrivialLevelRange = nil
checkEq(ns.QuestTrivialRange(), 8, "no API at all: 8")

print(("Trivial Range Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
