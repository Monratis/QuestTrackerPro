-- Quest Tracker Pro: tells the player when a newer version of the addon exists.
--
-- The game has no internet access, so we learn about newer versions from other players: on login we send our version
-- to the guild, and to the group whenever we join one. When someone has a newer version we remember it (saved per
-- character) and say so in chat, now and at every login until the addon is updated. Someone with an older version gets
-- our version whispered back (at most once per player every 10 minutes), so the news spreads both ways.
local ADDON, ns = ...
local L = ns.L

local PREFIX = "QTPVer"
local TAG = "V1:"
local REPLY_EVERY = 600    -- seconds between two answers to the same player
local MAX_PART = 9999      -- ignore silly version numbers

local function myVersion()
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    return get and get(ADDON, "Version") or nil
end

-- "1.0.0.14" -> { 1, 0, 0, 14 }; nil when it is not a plain dotted version.
local function parse(v)
    if type(v) ~= "string" or not v:match("^%d+[%.%d]*$") then return nil end
    local parts = {}
    for n in v:gmatch("%d+") do
        n = tonumber(n)
        if not n or n > MAX_PART or #parts >= 6 then return nil end
        parts[#parts + 1] = n
    end
    return parts
end

-- 1 when a is newer than b, -1 when older, 0 when the same.
local function compare(a, b)
    local pa, pb = parse(a), parse(b)
    if not pa or not pb then return 0 end
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then return x > y and 1 or -1 end
    end
    return 0
end

local function sendTo(channel, target)
    local v = myVersion()
    if not v then return end
    local send = C_ChatInfo and C_ChatInfo.SendAddonMessage or SendAddonMessage
    if send then pcall(send, PREFIX, TAG .. v, channel, target) end
end

local function groupChannel()
    if not IsInGroup() then return nil end
    if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and not IsInGroup(LE_PARTY_CATEGORY_HOME) then return "INSTANCE_CHAT" end
    return IsInRaid() and "RAID" or "PARTY"
end

local warned = false
local function warn(newer)
    if warned or type(newer) ~= "string" then return end
    warned = true
    ns.say(L.VC_OUTDATED:format(newer, myVersion() or "?"))
end

local lastReply = {}
local function onMessage(prefix, text, _, sender)
    if issecretvalue and (issecretvalue(text) or issecretvalue(sender)) then return end
    if prefix ~= PREFIX or type(text) ~= "string" or text:sub(1, #TAG) ~= TAG then return end
    local mine = myVersion()
    if not mine then return end
    if sender and UnitIsUnit and Ambiguate and UnitIsUnit(Ambiguate(sender, "none"), "player") then return end
    local theirs = text:sub(#TAG + 1)
    local order = compare(theirs, mine)
    if order > 0 then
        local db = ns.InitDB()
        if not parse(db.newestVersion) or compare(theirs, db.newestVersion) > 0 then db.newestVersion = theirs end
        warn(db.newestVersion or theirs)
    elseif order < 0 and sender then
        local now = GetTime()
        if not lastReply[sender] or now - lastReply[sender] > REPLY_EVERY then
            lastReply[sender] = now
            sendTo("WHISPER", sender)
        end
    end
end

local wasInGroup = false
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("CHAT_MSG_ADDON")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:SetScript("OnEvent", function(_, event, ...)
    if event == "CHAT_MSG_ADDON" then
        onMessage(...)
    elseif event == "PLAYER_LOGIN" then
        if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
            C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
        elseif RegisterAddonMessagePrefix then
            RegisterAddonMessagePrefix(PREFIX)
        end
        -- A newer version seen in an earlier session: remind at startup until the addon is updated.
        local db = ns.InitDB()
        if db.newestVersion and compare(db.newestVersion, myVersion()) <= 0 then db.newestVersion = nil end
        C_Timer.After(5, function()
            if db.newestVersion then warn(db.newestVersion) end
        end)
        C_Timer.After(15, function()
            if IsInGuild() then sendTo("GUILD") end
            local ch = groupChannel()
            if ch then sendTo(ch) end
        end)
        wasInGroup = IsInGroup()
    elseif event == "GROUP_ROSTER_UPDATE" then
        local inGroup = IsInGroup()
        if inGroup and not wasInGroup then
            C_Timer.After(2, function()
                local ch = groupChannel()
                if ch then sendTo(ch) end
            end)
        end
        wasInGroup = inGroup
    end
end)
