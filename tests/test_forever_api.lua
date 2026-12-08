-- Static check: globals that WoW Forever (game type "camelot", Mainline UI family) does not have
-- may only be called behind a guard (`X and X()`, `if X then`, `(C_Foo.Bar) or X`, `pcall(X, ...)`).
-- An unguarded call is "attempt to call a nil value" in game.
-- Run with: lua tests/test_forever_api.lua

local LUA_DIR = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or ""
local ROOT = LUA_DIR:gsub("[/\\]tests[/\\]?$", ""):gsub("^tests[/\\]?$", ".")
if ROOT == "" then ROOT = "." end

-- Not defined by Forever's loaded UI code nor in its generated API docs (build 1.60.1).
-- Most are Classic-only or were replaced by C_ namespaces in the Mainline client.
local MISSING = {
    "GetAbandonQuestItems", "GetItemSpell", "GetNumQuestWatches", "GetSpellInfo", "RegisterAddonMessagePrefix",
    "GetCoinTextureString", "GetQuestGreenRange", "InterfaceOptions_AddCategory",
    "SelectQuestLogEntry", "GetContainerItemQuestInfo", "GetContainerItemInfo",
    "GetQuestLogPushable", "IsPlayerAtEffectiveMaxLevel", "SetAbandonQuest", "GetItemIcon", "GetMerchantItemInfo",
    "GetQuestLogSelection", "IsQuestWatched", "UnitBuff", "UnitDebuff", "UnitAura", "GetItemInfo", "GetQuestLogTitle",
    "GetQuestLogIndexByID", "QuestLogPushQuest", "GetQuestLink", "GetMinimapShape", "LibStub",
}

local passed, failed = 0, 0

local function files()
    local list = {}
    local toc = assert(io.open(ROOT .. "/QuestTrackerPro.toc", "r"))
    for line in toc:lines() do
        line = line:gsub("\r", ""):gsub("^%s+", ""):gsub("%s+$", "")
        if line ~= "" and not line:find("^#") and line:find("%.lua$") then
            list[#list + 1] = (line:gsub("\\", "/"))
        end
    end
    toc:close()
    return list
end

-- A call is guarded if the same line or one of the 3 lines above mentions the name without calling it.
local function guarded(lines, i, name)
    for j = math.max(1, i - 3), i do
        local l = lines[j]
        local s = 1
        while true do
            local a, b = l:find(name, s, true)
            if not a then break end
            local before = a > 1 and l:sub(a - 1, a - 1) or ""
            local after = l:sub(b + 1):match("^%s*(.)") or ""
            if not before:match("[%w_%.:]") and not (l:sub(b + 1, b + 1)):match("[%w_]") and after ~= "(" then
                return true
            end
            s = b + 1
        end
    end
    return false
end

for _, f in ipairs(files()) do
    local fh = assert(io.open(ROOT .. "/" .. f, "r"))
    local lines = {}
    for l in fh:lines() do lines[#lines + 1] = (l:gsub("%-%-.*$", "")) end
    fh:close()
    for i, l in ipairs(lines) do
        for _, name in ipairs(MISSING) do
            local s = 1
            while true do
                local a, b = l:find(name, s, true)
                if not a then break end
                local before = a > 1 and l:sub(a - 1, a - 1) or ""
                local isCall = not before:match("[%w_%.:]") and l:sub(b + 1):match("^%s*%(") ~= nil
                    and not (l:sub(b + 1, b + 1)):match("[%w_]")
                if isCall then
                    if guarded(lines, i, name) then
                        passed = passed + 1
                    else
                        failed = failed + 1
                        io.stderr:write(("FAIL: %s:%d unguarded call to %s (not in WoW Forever)\n"):format(f, i, name))
                    end
                end
                s = b + 1
            end
        end
    end
end

print(("Forever API Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
