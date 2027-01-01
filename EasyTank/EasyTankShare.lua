-- Quest Tracker Pro: the Dungeon Map's learned quest NPC spots, shared between players.
-- QuestieDB does not know where quest NPCs stand inside dungeons; every player learns some spots (EasyTank.lua).
-- Sharing them over addon messages lets players complete the maps together:
--   * a newly learned spot goes to the group and the guild at once;
--   * entering a dungeon in a group, everyone sends the group their spots of that dungeon (once per entry);
--   * at login the guild gets a digest (per dungeon: how many spots, a checksum); a guild member whose spots differ
--     answers with their own digest by whisper, and each side whispers the other its spots of the dungeons that
--     differ (once per player and dungeon per session).
-- Spots from others are checked (a dungeon with a map, a floor it has, an NPC QuestieDB knows inside an instance),
-- capped per sender, and never move a spot you saw yourself. Off with /dm share.
local _, ns = ...
local L = ns.L

local PREFIX = "QTPSpot"
local SPOTS_TAG = "S1:"
local DIGEST_TAG = "D1:"
local MAX_LEN = 240          -- characters in one addon message (the game allows 255)
local SEND_EVERY = 0.35      -- seconds between two of our messages
local MAX_QUEUE = 400        -- messages waiting at most
local MAX_FROM_SENDER = 300  -- spots accepted from one player per session
local PUSH_PEERS = 5         -- players we whisper one dungeon's spots to after a guild digest, per session
local SAY_EVERY = 60         -- seconds between two "received" chat lines about one player
local MOD = 2147483647

local function S() return ns.InitDB().quests end
local function enabled()
    local s = S()
    return s.easyTank ~= false and s.easyTankShare ~= false and ns.EasyTank ~= nil
end

local function isMe(sender)
    if not sender then return true end
    local name = Ambiguate and Ambiguate(sender, "none") or sender
    return UnitIsUnit and UnitIsUnit(name, "player") or name == UnitName("player")
end

-- A sender name as given and without its "-Realm" suffix (the group and guild APIs differ).
local function nameForms(sender)
    local name = Ambiguate and Ambiguate(sender, "none") or sender
    if name == sender then return { sender } end
    return { sender, name }
end

local function inGroup(sender)
    for _, name in ipairs(nameForms(sender)) do
        if (UnitInParty and UnitInParty(name)) or (UnitInRaid and UnitInRaid(name)) then return true end
    end
    return false
end

local function inGuild(sender)
    local forms = nameForms(sender)
    for _, name in ipairs(forms) do
        if UnitIsInMyGuild and UnitIsInMyGuild(name) then return true end
    end
    -- (a guild member far away: the roster knows them)
    if not (GetNumGuildMembers and GetGuildRosterInfo) then return false end
    for i = 1, GetNumGuildMembers() or 0 do
        local member = GetGuildRosterInfo(i)
        if member and not (issecretvalue and issecretvalue(member)) then
            local short = Ambiguate and Ambiguate(member, "none") or member
            for _, name in ipairs(forms) do
                if name == member or name == short then return true end
            end
        end
    end
    return false
end

local GROUP_CHANNELS = { PARTY = true, RAID = true, INSTANCE_CHAT = true, GUILD = true }

-- Only channels that already imply membership, or a whisper from someone in our group or guild (the guild digest
-- flow answers by whisper).
local function trusted(channel, sender)
    if GROUP_CHANNELS[channel] then return true end
    return channel == "WHISPER" and sender and (inGroup(sender) or inGuild(sender))
end

local function groupChannel()
    if not IsInGroup() then return nil end
    if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and not IsInGroup(LE_PARTY_CATEGORY_HOME) then return "INSTANCE_CHAT" end
    return IsInRaid() and "RAID" or "PARTY"
end

---------------------------------------------------------------------------
-- Sending (one message every SEND_EVERY seconds)
---------------------------------------------------------------------------

local queue, sending = {}, false

local function pump()
    local m = table.remove(queue, 1)
    if not m then
        sending = false
        return
    end
    local send = C_ChatInfo and C_ChatInfo.SendAddonMessage or SendAddonMessage
    if send then pcall(send, PREFIX, m[1], m[2], m[3]) end
    C_Timer.After(SEND_EVERY, pump)
end

local function post(text, channel, target)
    if #queue >= MAX_QUEUE then return end
    queue[#queue + 1] = { text, channel, target }
    if not sending then
        sending = true
        C_Timer.After(0, pump)
    end
end

---------------------------------------------------------------------------
-- What we know
---------------------------------------------------------------------------

local function spotsOf(instID)
    local ET = ns.EasyTank
    local t = ET and ET.LearnedSpots and ET.LearnedSpots(instID)
    return type(t) == "table" and t or {}
end

-- "npc.floor.x.y" with x, y in 0..10000.
local function encodeSpot(npcID, sp)
    return ("%d.%d.%d.%d"):format(npcID, sp.floor, math.floor(sp.x * 10000 + 0.5), math.floor(sp.y * 10000 + 0.5))
end

-- All spots of a dungeon as messages ("S1:inst:spot,spot,...").
local function spotMessages(instID)
    local out, cur = {}, nil
    local head = SPOTS_TAG .. instID .. ":"
    for npcID, list in pairs(spotsOf(instID)) do
        for _, sp in ipairs(type(list) == "table" and list or {}) do
            if sp.floor and sp.x and sp.y then
                local e = encodeSpot(npcID, sp)
                if cur and #cur + 1 + #e > MAX_LEN then
                    out[#out + 1] = cur
                    cur = nil
                end
                cur = cur and (cur .. "," .. e) or (head .. e)
            end
        end
    end
    if cur then out[#out + 1] = cur end
    return out
end

-- Per dungeon: count of spots and a checksum of where they are (rounded, so tiny differences do not count).
local function digestOf(instID)
    local count, sum = 0, 0
    for npcID, list in pairs(spotsOf(instID)) do
        for _, sp in ipairs(type(list) == "table" and list or {}) do
            if sp.floor and sp.x and sp.y then
                count = count + 1
                local k = npcID * 7 + sp.floor * 131 + math.floor(sp.x * 25) * 1009 + math.floor(sp.y * 25) * 30011
                sum = math.fmod(sum + k, MOD)
            end
        end
    end
    return count, sum
end

local function myDigest()
    local out = {}
    local all = S().easyTankSpots
    for instID in pairs(type(all) == "table" and all or {}) do
        if type(instID) == "number" then
            local c, s = digestOf(instID)
            if c > 0 then out[instID] = { c, s } end
        end
    end
    return out
end

local function digestMessages()
    local out, cur = {}, nil
    for instID, d in pairs(myDigest()) do
        local e = ("%d.%d.%d"):format(instID, d[1], d[2])
        if cur and #cur + 1 + #e > MAX_LEN then
            out[#out + 1] = cur
            cur = nil
        end
        cur = cur and (cur .. "," .. e) or (DIGEST_TAG .. e)
    end
    out[#out + 1] = cur or (DIGEST_TAG .. "0.0.0")
    return out
end

---------------------------------------------------------------------------
-- Checking what others send
---------------------------------------------------------------------------

local function validFloor(instID, floor)
    local b = ns.EasyTankBounds and ns.EasyTankBounds[instID]
    return type(b) == "table" and b[floor] ~= nil
end

local npcOk = {}
-- An NPC QuestieDB knows to stand inside an instance (spawn -1, -1).
local function validNpc(npcID)
    local v = npcOk[npcID]
    if v ~= nil then return v end
    v = false
    local QT = ns.QT
    if type(QT) == "table" and QT.field and QT.db and QT.db.Npc and QT.field(QT.db.Npc, npcID, "name") then
        local spawns = QT.field(QT.db.Npc, npcID, "spawns")
        for _, coords in pairs(type(spawns) == "table" and spawns or {}) do
            for _, c in ipairs(type(coords) == "table" and coords or {}) do
                if type(c) == "table" and type(c[1]) == "number" and c[1] < 0 then v = true end
            end
        end
    end
    npcOk[npcID] = v
    return v
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------

local fromSender = {}   -- sender -> spots accepted this session
local saidAt = {}       -- sender -> time of the last chat line
local repliedTo = {}    -- sender -> true: answered their guild digest
local pushed = {}       -- "sender:inst" -> true
local pushCount = {}    -- inst -> players pushed to after a guild digest

local redrawPending = false
local function redraw()
    if redrawPending then return end
    redrawPending = true
    C_Timer.After(0.5, function()
        redrawPending = false
        local ET = ns.EasyTank
        if ET and ET.RefreshAll then ET.RefreshAll(false) end
    end)
end

local function onSpots(text, sender)
    local inst, body = text:match("^S1:(%d+):(.+)$")
    inst = tonumber(inst)
    if not (inst and body and ns.EasyTankBounds and ns.EasyTankBounds[inst]) then return end
    local ET = ns.EasyTank
    if not (ET and ET.AddSharedSpot) then return end
    local added = 0
    for npc, fl, x, y in body:gmatch("(%d+)%.(%d+)%.(%d+)%.(%d+)") do
        local got = fromSender[sender] or 0
        if got >= MAX_FROM_SENDER then break end
        npc, fl, x, y = tonumber(npc), tonumber(fl), tonumber(x), tonumber(y)
        if npc and fl and x and y and x <= 10000 and y <= 10000 and validFloor(inst, fl) and validNpc(npc) then
            fromSender[sender] = got + 1
            if ET.AddSharedSpot(inst, npc, fl, x / 10000, y / 10000) then added = added + 1 end
        end
    end
    if added > 0 then
        redraw()
        local now = GetTime()
        if not saidAt[sender] or now - saidAt[sender] > SAY_EVERY then
            saidAt[sender] = now
            ns.say(L.ET_SHARE_GOT:format(added, Ambiguate and Ambiguate(sender, "short") or sender))
        end
    end
end

local function pushTo(sender, instID, afterGuildDigest)
    local key = sender .. ":" .. instID
    if pushed[key] then return end
    if afterGuildDigest then
        if (pushCount[instID] or 0) >= PUSH_PEERS then return end
        pushCount[instID] = (pushCount[instID] or 0) + 1
    end
    pushed[key] = true
    for _, m in ipairs(spotMessages(instID)) do post(m, "WHISPER", sender) end
end

-- channel "GUILD": a guild member's login digest; "WHISPER": an answer to ours.
local function onDigest(text, sender, channel)
    local theirs = {}
    for inst, c, s in text:sub(#DIGEST_TAG + 1):gmatch("(%d+)%.(%d+)%.(%d+)") do
        inst = tonumber(inst)
        if inst and inst > 0 then theirs[inst] = { tonumber(c), tonumber(s) } end
    end
    local mine = myDigest()
    local differs = false
    for inst, d in pairs(mine) do
        local t = theirs[inst]
        if not t or t[1] ~= d[1] or t[2] ~= d[2] then
            differs = true
            pushTo(sender, inst, channel == "GUILD")
        end
    end
    for inst in pairs(theirs) do
        if not mine[inst] then differs = true end
    end
    -- Our digest back, so they can send what we lack (whispers are never answered: no loops).
    if channel == "GUILD" and differs and not repliedTo[sender] then
        repliedTo[sender] = true
        C_Timer.After(2 + math.random() * 18, function()
            if not enabled() then return end
            for _, m in ipairs(digestMessages()) do post(m, "WHISPER", sender) end
        end)
    end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local sentForInstance -- the dungeon whose spots went to the group on this entry

local function onEnterWorld()
    local ok, _, itype, _, _, _, _, _, id = pcall(GetInstanceInfo)
    if not (ok and (itype == "party" or itype == "raid") and type(id) == "number" and ns.EasyTankBounds
        and ns.EasyTankBounds[id]) then
        sentForInstance = nil
        return
    end
    if sentForInstance == id then return end
    sentForInstance = id
    C_Timer.After(3 + math.random() * 5, function()
        local ch = enabled() and groupChannel()
        if not ch then return end
        for _, m in ipairs(spotMessages(id)) do post(m, ch) end
    end)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("CHAT_MSG_ADDON")
events:SetScript("OnEvent", function(_, event, prefix, text, channel, sender)
    if event == "CHAT_MSG_ADDON" then
        if issecretvalue and (issecretvalue(text) or issecretvalue(sender)) then return end
        if prefix ~= PREFIX or type(text) ~= "string" or not enabled() or isMe(sender) then return end
        if not trusted(channel, sender) then return end
        if text:sub(1, #SPOTS_TAG) == SPOTS_TAG then
            onSpots(text, sender)
        elseif text:sub(1, #DIGEST_TAG) == DIGEST_TAG and (channel == "GUILD" or channel == "WHISPER") then
            onDigest(text, sender, channel)
        end
    elseif event == "PLAYER_LOGIN" then
        if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
            C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
        elseif RegisterAddonMessagePrefix then
            RegisterAddonMessagePrefix(PREFIX)
        end
        local ET = ns.EasyTank
        if ET then
            -- A spot we just learned: to the group and the guild at once.
            ET.OnSpotLearned = function(instID, npcID, floor, x, y)
                if not enabled() then return end
                local m = SPOTS_TAG .. instID .. ":" .. encodeSpot(npcID, { floor = floor, x = x, y = y })
                local ch = groupChannel()
                if ch then post(m, ch) end
                if IsInGuild() then post(m, "GUILD") end
            end
        end
        C_Timer.After(40, function()
            if enabled() and IsInGuild() then
                for _, m in ipairs(digestMessages()) do post(m, "GUILD") end
            end
        end)
    elseif event == "PLAYER_ENTERING_WORLD" then
        C_Timer.After(1, onEnterWorld)
    end
end)
