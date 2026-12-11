-- Unit tests for VersionCheck.lua: version messages from other players, the outdated warning and replies.
-- Run with: lua.exe tests/test_version_check.lua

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

-- Game API stubs ----------------------------------------------------------------------------------
local state
local function reset(myVersion)
    state = {
        version = myVersion, said = {}, sent = {}, timers = {}, time = 1000,
        inGroup = false, inRaid = false, inGuild = true, db = {},
    }
end
reset("1.0.0.98")

_G.GetLocale = function() return "enUS" end
_G.GetTime = function() return state.time end
_G.GetAddOnMetadata = function(addon, field)
    if addon == "QuestTrackerPro" and field == "Version" then return state.version end
end
_G.C_AddOns = nil
_G.C_ChatInfo = {
    RegisterAddonMessagePrefix = function() end,
    SendAddonMessage = function(prefix, text, channel, target)
        state.sent[#state.sent + 1] = { prefix = prefix, text = text, channel = channel, target = target }
    end,
}
_G.C_Timer = { After = function(_, fn) state.timers[#state.timers + 1] = fn end }
_G.IsInGroup = function() return state.inGroup end
_G.IsInRaid = function() return state.inRaid end
_G.IsInGuild = function() return state.inGuild end
_G.UnitIsUnit = function(a, b) return a == "Me" and b == "player" end
_G.Ambiguate = function(name) return (name:gsub("%-.*$", "")) end
_G.LE_PARTY_CATEGORY_HOME, _G.LE_PARTY_CATEGORY_INSTANCE = 1, 2

local frames = {}
_G.CreateFrame = function()
    local f = { events = {} }
    function f:RegisterEvent(e) self.events[e] = true end
    function f:SetScript(_, fn) self.onEvent = fn end
    frames[#frames + 1] = f
    return f
end

local function flushTimers()
    while #state.timers > 0 do
        local list = state.timers
        state.timers = {}
        for _, fn in ipairs(list) do fn() end
    end
end

-- Load the addon pieces ---------------------------------------------------------------------------
local function loadAddon()
    frames = {}
    local ns = {}
    for _, file in ipairs({ "Locales.lua", "VersionCheck.lua" }) do
        local chunk = assert(addonfile(file))
        if file == "VersionCheck.lua" then
            ns.say = function(msg) state.said[#state.said + 1] = msg end
            ns.InitDB = function() return state.db end
        end
        chunk("QuestTrackerPro", ns)
    end
    local f = frames[#frames]
    local function fire(event, ...)
        local ok, err = pcall(f.onEvent, f, event, ...)
        check(ok, event .. " handler raised: " .. tostring(err))
    end
    return ns, fire
end

local function msg(fire, text, sender)
    fire("CHAT_MSG_ADDON", "QTPVer", text, "GUILD", sender or "Other-Realm")
end

-- 1. Fresh character, someone has a newer version (the 1.0.0.97 error: newestVersion was nil)
reset("1.0.0.95")
local _, fire = loadAddon()
fire("PLAYER_LOGIN")
flushTimers()
check(#state.said == 0, "No warning at login without a known newer version")
msg(fire, "V1:1.0.0.98")
check(#state.said == 1, "Newer version from another player gives one warning")
check(state.said[1] and state.said[1]:find("1.0.0.98", 1, true), "Warning names the newer version")
check(state.said[1] and state.said[1]:find("1.0.0.95", 1, true), "Warning names our version")
check(state.db.newestVersion == "1.0.0.98", "Newer version is remembered")
msg(fire, "V1:1.0.0.99")
check(#state.said == 1, "Only one warning per session")
check(state.db.newestVersion == "1.0.0.99", "An even newer version replaces the remembered one")
msg(fire, "V1:1.0.0.97")
check(state.db.newestVersion == "1.0.0.99", "An older (but still newer than ours) version does not replace it")

-- 2. Remembered version is reported at the next login, and cleared once we are up to date
reset("1.0.0.95")
state.db.newestVersion = "1.0.0.98"
_, fire = loadAddon()
fire("PLAYER_LOGIN")
flushTimers()
check(#state.said == 1 and state.said[1]:find("1.0.0.98", 1, true), "Remembered newer version is reported at login")

reset("1.0.0.98")
state.db.newestVersion = "1.0.0.98"
_, fire = loadAddon()
fire("PLAYER_LOGIN")
flushTimers()
check(state.db.newestVersion == nil, "Remembered version is cleared once we have it")
check(#state.said == 0, "No warning when up to date")

-- 3. Broken saved value does not break the warning
reset("1.0.0.95")
state.db.newestVersion = "garbage"
_, fire = loadAddon()
fire("PLAYER_LOGIN")
flushTimers()
check(#state.said == 0, "Unparsable saved version is not reported")
msg(fire, "V1:1.0.0.96")
check(state.db.newestVersion == "1.0.0.96", "Unparsable saved version is replaced")
check(#state.said == 1, "Warning still shown with an unparsable saved version")

-- 4. Older version: we whisper ours back, at most once per 10 minutes per player
reset("1.0.0.98")
_, fire = loadAddon()
fire("PLAYER_LOGIN")
flushTimers()
state.sent = {}
msg(fire, "V1:1.0.0.90", "Old-Realm")
check(#state.sent == 1 and state.sent[1].channel == "WHISPER" and state.sent[1].target == "Old-Realm",
    "Older version gets a whisper back")
check(state.sent[1] and state.sent[1].text == "V1:1.0.0.98", "Whisper carries our version")
msg(fire, "V1:1.0.0.90", "Old-Realm")
check(#state.sent == 1, "No second whisper within 10 minutes")
state.time = state.time + 601
msg(fire, "V1:1.0.0.90", "Old-Realm")
check(#state.sent == 2, "Whisper again after 10 minutes")
check(#state.said == 0, "No warning from an older version")

-- 5. Junk and own messages
reset("1.0.0.98")
_, fire = loadAddon()
for _, text in ipairs({ "V1:", "V1:abc", "V1:1.0.0.99999", "V1:1.2.3.4.5.6.7", "V2:9.9.9", "", "hello" }) do
    msg(fire, text)
end
check(#state.said == 0 and state.db.newestVersion == nil, "Junk messages are ignored")
fire("CHAT_MSG_ADDON", "OtherPrefix", "V1:9.9.9.9", "GUILD", "Other")
check(#state.said == 0, "Other prefixes are ignored")
msg(fire, "V1:9.9.9.9", "Me-Realm")
check(#state.said == 0, "Own messages are ignored")
fire("CHAT_MSG_ADDON", "QTPVer", nil, "GUILD", nil)
check(true, "nil text does not raise")

-- 6. No version in the .toc: nothing is sent or shown
reset(nil)
_, fire = loadAddon()
fire("PLAYER_LOGIN")
flushTimers()
msg(fire, "V1:1.0.0.98")
check(#state.said == 0 and #state.sent == 0, "Without our own version nothing happens")

-- 7. Joining a group sends our version to it
reset("1.0.0.98")
_, fire = loadAddon()
fire("PLAYER_LOGIN")
flushTimers()
state.sent = {}
state.inGroup = true
fire("GROUP_ROSTER_UPDATE")
flushTimers()
check(#state.sent == 1 and state.sent[1].channel == "PARTY", "Joining a party sends our version")
fire("GROUP_ROSTER_UPDATE")
flushTimers()
check(#state.sent == 1, "Roster changes while in the group do not resend")

print(("Version Check Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
