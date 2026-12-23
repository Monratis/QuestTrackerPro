-- ET.BossMap: where a dungeon boss stands on its floor picture, for Who Won That's loot book.
-- Run with: lua.exe tests/test_boss_map.lua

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

local function anything()
    local f = { scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetScript" then return function(self, name, fn) self.scripts[name] = fn end end
        return function() end
    end })
end
_G.CreateFrame = function() return anything() end
_G.GameTooltip, _G.UIParent = anything(), anything()
_G.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
_G.time, _G.GetTime = os.time, os.clock
_G.SlashCmdList = {}

local db = { quests = { easyTank = true } }
local L = setmetatable({}, { __index = function(_, k) return k end })
local ns = { L = L, InitDB = function() return db end, say = function() end }
for _, file in ipairs({ "DungeonMaps.lua", "EasyTankRoutes.lua", "EasyTank.lua" }) do
    local chunk, err = addonfile(file)
    assert(chunk, err)
    chunk("QuestTrackerPro", ns)
end
local ET = ns.EasyTank

-- a boss by NPC id: Edwin VanCleef (639) of the Deadmines, on the second floor
local m = ET.BossMap(639)
check(m ~= nil, "VanCleef is on the map")
if m then
    check(m.floor == 2, "VanCleef's floor, got " .. tostring(m.floor))
    check(m.x > 0 and m.x < 1 and m.y > 0 and m.y < 1, "a spot on the picture")
    check(type(m.files) == "table" and #m.files > 0, "the floor has pictures: " .. tostring(m.mode))
    check(m.dungeon == "The Deadmines" or m.dungeon == "Deadmines", "the dungeon's name, got " .. tostring(m.dungeon))
end

-- by name when the id is not known; the boss of a dungeon with wings (Dire Maul / Stratholme) is found too
check(ET.BossMap(nil, "Edwin VanCleef") ~= nil, "found by name")
check(ET.BossMap(nil, "edwin vancleef") ~= nil, "the name's case does not matter")
check(ET.BossMap(nil, "Nobody Special") == nil, "an unknown boss gives nil")
check(ET.BossMap() == nil, "nothing asked, nothing found")

-- every boss of every route that has floor pictures answers with a spot inside the picture
local answered = 0
for instID, base in pairs(ns.EasyTankRoutes) do
    if type(instID) == "number" then
        for _, part in ipairs(base.wings or { base }) do
            for _, st in ipairs(part.steps or {}) do
                if st.kind == "boss" and st.npcID then
                    local info = ET.BossMap(st.npcID)
                    if info then
                        answered = answered + 1
                        check(info.x >= 0 and info.x <= 1 and info.y >= 0 and info.y <= 1, st.name .. ": off the picture")
                    end
                end
            end
        end
    end
end
check(answered >= 40, "most bosses have a map, got " .. answered)

print(("Boss Map Tests finished: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
