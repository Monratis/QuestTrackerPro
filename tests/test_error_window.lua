-- Unit tests: the Lua error window must never break itself. A first build that dies part-way (the game's
-- "script ran too long" in SetBackdrop) once left a half-built window and every later report crashed on win.edit.
-- Run with: lua.exe tests/test_error_window.lua

local ROOT = "."
local addonfile = dofile((ROOT ~= "" and ROOT or ".") .. "/tests/files.lua")(ROOT) -- addon files by name, through the .toc

local passed, failed = 0, 0
local function check(cond, msg)
    if cond then passed = passed + 1 else failed = failed + 1 io.stderr:write("FAIL: " .. tostring(msg) .. "\n") end
end

-- A frame that accepts any method; SetBackdrop can be made to fail once.
local failBackdrop = false
local function stub()
    local t = {}
    return setmetatable(t, {
        __index = function(_, k)
            if k == "SetBackdrop" then
                return function() if failBackdrop then failBackdrop = false error("script ran too long") end end
            end
            if k == "IsShown" then return function() return false end end
            return function() return stub() end
        end,
        __call = function() return stub() end,
    })
end

local env = setmetatable({}, { __index = function(t, k)
    local g = _G[k]
    if g ~= nil then return g end
    return stub()
end })
env.CreateFrame = function() return stub() end
env.GetBuildInfo = function() return "1", "2", "3", 4 end
env.print = function() end
env.geterrorhandler, env.seterrorhandler = nil, nil
env.BackdropTemplateMixin = nil
env.wipe = function(t) for k in pairs(t) do t[k] = nil end end
env.tinsert = table.insert
env.UISpecialFrames = {}

local ns = {}
local f = assert(addonfile("Core.lua", "t", env))
local ok, err = pcall(f, "QuestTrackerPro", ns)
check(ok, "Core.lua loads in the test environment: " .. tostring(err))

if ok and ns.ReportError then
    failBackdrop = true
    local ok1, e1 = pcall(ns.ReportError, "first error", "stack")
    check(ok1, "ReportError survives a window build that dies part-way: " .. tostring(e1))
    local ok2, e2 = pcall(ns.ReportError, "second error", "stack")
    check(ok2, "a later ReportError does not hit a half-built window: " .. tostring(e2))
    local ok3, e3 = pcall(ns.ShowErrors)
    check(ok3, "ShowErrors works afterwards: " .. tostring(e3))
else
    check(false, "ns.ReportError exists")
end

-- Our own question box (instead of the game's StaticPopup) builds and shows, with and without a text to copy.
if ns.Ask then
    local ok4, e4 = pcall(ns.Ask, { text = "Abandon?", onAccept = function() end })
    check(ok4, "ns.Ask asks a question: " .. tostring(e4))
    local ok5, e5 = pcall(ns.Ask, { text = "Link", copy = "https://example.com" })
    check(ok5, "ns.Ask shows a text to copy: " .. tostring(e5))
else
    check(false, "ns.Ask exists")
end

-- The chained error handler runs for every error in the game: another addon's errors must not read the (costly)
-- stack, and a flood of errors without a file reads it at most 5 times a second. Ours are still reported.
do
    local installed
    local stackReads = 0
    local env2 = setmetatable({}, { __index = env })
    env2.geterrorhandler = function() return nil end
    env2.seterrorhandler = function(fn) installed = fn end
    env2.debugstack = function() stackReads = stackReads + 1 return "" end
    env2.GetTime = function() return 100 end
    local ns2 = {}
    assert(pcall(assert(addonfile("Core.lua", "t", env2)), "QuestTrackerPro", ns2))
    local reported = 0
    ns2.ReportError = function() reported = reported + 1 end
    check(installed ~= nil, "error handler installed")
    if installed then
        for _ = 1, 50 do installed("Interface/AddOns/OtherAddon/File.lua:10: boom") end
        check(stackReads == 0, "another addon's errors do not read the stack")
        for _ = 1, 50 do installed("attempt to index a nil value") end
        check(stackReads == 5, "a flood of errors without a file reads the stack 5 times a second")
        installed("Interface/AddOns/QuestTrackerPro/QuestProgress.lua:1: ours")
        check(reported == 1, "our own error is still reported")
    end
end

print(("Error Window Tests finished: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
