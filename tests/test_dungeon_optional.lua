-- Optional NPCs on the Dungeon Map routes, and a step that stands for one of several NPCs (the Ring of Law).
-- Run with: lua.exe tests/test_dungeon_optional.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
if ROOT == "" then ROOT = "." end
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
    end
end

-- A frame that accepts anything: the events are what is under test, nothing is drawn.
local frames = {}
local function anything()
    local f = { scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetScript" then return function(self, name, fn) self.scripts[name] = fn end end
        return function() end
    end })
end
_G.CreateFrame = function() local f = anything(); frames[#frames + 1] = f; return f end
_G.GameTooltip, _G.UIParent = anything(), anything()
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
_G.time, _G.GetTime = os.time, os.clock
_G.strsplit = function(sep, s)
    local out = {}
    for part in (s .. sep):gmatch("(.-)%" .. sep) do out[#out + 1] = part end
    return (table.unpack or unpack)(out)
end
_G.GetInstanceInfo = function() return "Blackrock Depths", "party", 1, "Normal", 5, 0, false, 230 end
_G.IsInInstance = function() return true, "party" end
_G.GetSubZoneText = function() return "" end
_G.GetMinimapZoneText = function() return "" end
_G.IsInGroup, _G.IsInRaid = function() return false end, function() return false end
local target
_G.UnitGUID = function() return target and ("Creature-0-1-230-1-" .. target .. "-0000000001") end
_G.UnitIsDead = function() return target ~= nil end
_G.UnitName = function() return "Somebody" end
_G.UnitExists = function() return false end -- (no quest NPC to remember a spot for)

_G.SlashCmdList = {}
local db = { quests = { easyTank = true, easyTankGPS = false, easyTankOpenMap = false } }
local said = {}
local L = setmetatable({ ET_TANK_TIP = "Tank: %s" }, { __index = function(_, k) return k end })
local ns = { L = L, InitDB = function() return db end, say = function(msg) said[#said + 1] = msg end }
for _, file in ipairs({ "EasyTankRoutes.lua", "EasyTank.lua" }) do
    local chunk, err = addonfile(file)
    assert(chunk, err)
    chunk("QuestTrackerPro", ns)
end

local function fire(event, ...)
    for _, f in ipairs(frames) do
        if f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
    end
end

-- Data: every optional NPC has a place on a floor and an id, inside its own wing.
local total = 0
for instID, route in pairs(ns.EasyTankRoutes) do
    check(not (route.wings and route.wings.branches), instID .. ": optional NPCs outside a wing")
    for _, part in ipairs(route.wings or { route }) do
        local floors = {}
        for _, st in ipairs(part.steps or {}) do floors[st.floor] = true end
        for _, br in ipairs(part.branches or {}) do
            total = total + 1
            check(br.name and br.npcID, instID .. ": optional NPC without name or id")
            check(br.x > 0 and br.x < 1 and br.y > 0 and br.y < 1, instID .. " " .. br.name .. ": off the picture")
            check(floors[br.floor], instID .. " " .. br.name .. ": on a floor the route never visits")
        end
    end
end
check(total >= 40, "optional NPCs present, got " .. total)

-- The Ring of Law is done when whichever of the six it sent out dies.
fire("PLAYER_ENTERING_WORLD")
local ring
for _, st in ipairs(ns.EasyTankRoutes[230].steps) do
    if st.name == "Ring of Law" then ring = st end
end
check(ring and ring.npcIDs and #ring.npcIDs == 6, "Ring of Law lists its six challengers")
local function ringDone()
    local run = db.quests.easyTankRun
    return run and run.killed["n:ringoflaw"] == true
end
target = 9018 -- High Interrogator Gerstahn: another boss
fire("PLAYER_TARGET_CHANGED")
check(not ringDone(), "another boss dying leaves the Ring of Law open")
target = 9028 -- Grizzle
fire("PLAYER_TARGET_CHANGED")
check(ringDone(), "a challenger dying finishes the Ring of Law")

-- Tank advice: every boss of the levelling dungeons has it, and the trash warning is said once a run.
for _, instID in ipairs({ 389, 36, 43, 33, 34, 48, 90, 47, 189 }) do
    local route = ns.EasyTankRoutes[instID]
    for _, part in ipairs(route.wings or { route }) do
        local steps = part.steps
        check(steps[1].kind == "start" and steps[1].tank, instID .. " " .. (part.id or "") .. ": no trash warning")
        for _, st in ipairs(steps) do
            if st.kind == "boss" then check(st.tank, instID .. " " .. st.name .. ": no tank advice") end
        end
    end
end
_G.GetInstanceInfo = function() return "The Deadmines", "party", 1, "Normal", 5, 0, false, 36 end
local function warnings()
    local n = 0
    for _, msg in ipairs(said) do
        if msg == "Tank: " .. ns.EasyTankRoutes[36].steps[1].tank then n = n + 1 end
    end
    return n
end
fire("PLAYER_ENTERING_WORLD")
fire("ZONE_CHANGED_NEW_AREA")
check(warnings() == 1, "the trash warning is said once on entering, got " .. warnings())

print(("Dungeon Optional NPC Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
