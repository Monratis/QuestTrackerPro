-- The panel's "Defaults" button (DEFAULTS in Core/Panel.lua) must agree with the defaults InitDB (Core/Core.lua) sets.
-- Both are read as text: every key in both places has to carry the same value.
-- Run with: lua.exe tests/test_defaults.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
if ROOT == "" then ROOT = "." end
local function read(p)
    local f = assert(io.open(ROOT .. "/" .. p, "rb"))
    local s = f:read("*a")
    f:close()
    return s
end

local passed, failed = 0, 0
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
    end
end

local core, panel = read("Core/Core.lua"), read("Core/Panel.lua")
local init = {}
for key, value in core:gmatch("if q%.([%w_]+) == nil then q%.%1 = ([^\r\n]-) end") do init[key] = value end
local block = panel:match("local DEFAULTS = (%b{})")
check(block ~= nil, "Panel.lua has DEFAULTS")
local compared = 0
for key, value in (block or ""):gmatch("([%w_]+) = ([^,%s}]+)") do
    if init[key] ~= nil then
        compared = compared + 1
        check(init[key] == value, key .. ": InitDB says " .. init[key] .. ", the panel's Defaults say " .. value)
    end
end
check(compared > 40, "enough keys compared (" .. compared .. ")")

print(string.format("Defaults Tests finished: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
