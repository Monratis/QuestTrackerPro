-- Unit tests for how Core.lua gets QuestieDB: GetLibQuestieDB (1.1.12+), or the global before it.
-- Run with: lua.exe tests/test_questiedb_library.lua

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

local function load()
    local ns = {}
    for _, file in ipairs({ "Locales.lua", "Core.lua" }) do
        assert(addonfile(file))("QuestTrackerPro", ns)
    end
    return ns
end

local old, lib = {}, {}

_G.LibQuestieDB = old
_G.GetLibQuestieDB = nil
check(load().LibQuestieDB == old, "before 1.1.12 the global is used")

local asked
_G.GetLibQuestieDB = function(contract, addonName)
    asked = { contract, addonName }
    return lib
end
check(load().LibQuestieDB == lib, "the library comes from GetLibQuestieDB")
check(asked[1] == 6 and asked[2] == "QuestTrackerPro", "asked by name for contract 6")

_G.GetLibQuestieDB = function() return nil, "update me" end
local ns = load()
check(ns.LibQuestieDB == nil, "a refused contract does not fall back to the global")
check(ns.LibQuestieDBError == "update me", "the reason is kept")

print(("QuestieDB Library Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
