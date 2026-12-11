-- Quest Tracker Pro: quest progress - shared with the party, and shown in tooltips.
--
-- Party: talks with party members who run Questie (or this addon), using Questie's party protocol ("questie" addon
-- messages, msgVer 5) so both sides see each other's objective progress (the tracker shows theirs).
-- Tooltips: a mob, item or world object one of our quests needs shows the objective with our and the party's progress.
--
-- We do not pretend to be Questie: every packet carries our own addon title and version (read from the .toc), in the
-- "addon" and "ver" fields; Questie ignores the extra field and our version never asks its users to update.
--
-- Wire format (as Questie's QuestieSerializer + QuestieStreamLib "1short" + AceComm framing):
--   * a value is a type byte and its data; type bytes above 31 are small numbers (value + 32);
--   * "1short": byte 0 travels as 238, bytes 237 and 238 as 237 followed by 1 or 2;
--   * the payload is a one-entry table { [1] = packet }, written without its header: key 1, then the packet;
--   * messages over 255 bytes are split: "\001" first part, "\002" next parts, "\003" last part.
-- Packets: 1 quest update { quest = { id, objectives = { { id, typ, fin, ful, req } } } }, 2 quest removed { id },
-- 11 request full quest list, 12 full quest list { [1] = flat block }.
--
-- When Questie itself is loaded it already speaks for the player: we only listen then.
local ADDON, ns = ...

local PREFIX = "questie"
-- Questie's "QuestieV1" messages: which of a member's quests they want drawn on the party's maps (a full snapshot
-- { [questID] = true/false }, CBOR, deflated, LibDeflate's addon-channel encoding). Read only, when we can decode it.
local VIS_PREFIX = "QuestieV1"
local VIS_MAX_BYTES = 254 * 3
local MSG_VER = 5
local MAX_GROUP = 5        -- party only: no broadcasts to raids
local BLOCK_BYTES = 200    -- full quest list: bytes of quest data per packet (as Questie)
local SEND_EVERY = 0.4     -- seconds between two addon messages we send
local REQUEST_AGAIN = 10   -- seconds before we ask the group for their quest logs again

-- No Lua 5.3 bitwise operators: the game's parser rejects them. The fallback only masks to 32 bits (b = 2^32 - 1).
local band = bit and bit.band or function(a) return a % 4294967296 end
local char, byte, floor = string.char, string.byte, math.floor

local P = {}
ns.PartyProgress = P

-- remote[questID][player] = { [objectiveIndex] = { ful, req, fin } }
local remote = {}
-- visibility[player] = { [questID] = true } from QuestieV1; no entry: every quest shown
local visibility = {}

local function settings()
    return ns.InitDB().quests
end

local function enabled()
    return settings().partyProgress ~= false
end

local function questieLoaded()
    local loaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded
    return loaded and loaded("Questie") and true or false
end

local function meta(key)
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    return get and get(ADDON, key) or nil
end

-- Our title (colour codes stripped) and version: "major.minor.patch" is what Questie compares.
local cachedTitle, cachedVersion
local function identity()
    if not cachedTitle then
        cachedTitle = (meta("Title") or ADDON):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        local a, b, c = (meta("Version") or ""):match("^(%d+)%.(%d+)%.(%d+)")
        cachedVersion = a and (a .. "." .. b .. "." .. c) or "0.0.0"
    end
    return cachedTitle, cachedVersion
end

---------------------------------------------------------------------------
-- Serializer (QuestieSerializer, "1short" stream)
---------------------------------------------------------------------------

-- Strings longer than 4 characters may come back as a hash of an earlier string of the same message.
local function hash(s)
    local h = 5381
    for i = 1, #s do h = band(31 * h + byte(s, i), 4294967295) end
    if h < 0 then h = h + 4294967296 end
    return h
end

local Writer = {}
Writer.__index = Writer

function Writer.new() return setmetatable({ out = {} }, Writer) end

function Writer:byte(b)
    local out = self.out
    if b == 0 then
        out[#out + 1] = char(238)
    elseif b == 237 or b == 238 then
        out[#out + 1] = char(237)
        out[#out + 1] = char(b == 237 and 1 or 2)
    else
        out[#out + 1] = char(b)
    end
end

function Writer:short(v)
    self:byte(floor(v / 256) % 256)
    self:byte(v % 256)
end

function Writer:int(v)
    self:byte(floor(v / 16777216) % 256)
    self:byte(floor(v / 65536) % 256)
    self:byte(floor(v / 256) % 256)
    self:byte(v % 256)
end

function Writer:number(v)
    v = floor(v + 0.5) -- only whole numbers travel here
    local sign = 0
    if v < 0 then
        v, sign = -v, 1
    end
    v = math.min(v, 2147483646)
    if v < 222 and sign == 0 then
        self:byte(32 + v)
    elseif v < 255 then
        self:byte(12 + sign)
        self:byte(v)
    elseif v < 65530 then
        self:byte(14 + sign)
        self:short(v)
    else
        self:byte(2 + sign)
        self:int(v)
    end
end

function Writer:string(s)
    s = s:sub(1, 254)
    self:byte(7)
    self:byte(#s)
    for i = 1, #s do self:byte(byte(s, i)) end
end

local function count(t)
    local n, array = 0, true
    for k, v in pairs(t) do
        if k ~= nil and v ~= nil then n = n + 1 end
    end
    for i = 1, n do
        if t[i] == nil then
            array = false
            break
        end
    end
    return n, array
end

function Writer:value(v)
    local kind = type(v)
    if kind == "number" then
        self:number(v)
    elseif kind == "string" then
        self:string(v)
    elseif kind == "boolean" then
        self:byte(v and 17 or 16)
    elseif kind == "table" then
        local n, array = count(v)
        if array then
            if n <= 255 then
                self:byte(20)
                self:byte(n)
            else
                self:byte(21)
                self:short(n)
            end
            for i = 1, n do self:value(v[i]) end
        else
            if n <= 255 then
                self:byte(10)
                self:byte(n)
            else
                self:byte(11)
                self:short(n)
            end
            for k, x in pairs(v) do
                if x ~= nil then
                    self:value(k)
                    self:value(x)
                end
            end
        end
    else
        self:byte(1) -- nil
    end
end

local function serialize(packet)
    local w = Writer.new()
    w:number(1)
    w:value(packet)
    return table.concat(w.out)
end

local Reader = {}
Reader.__index = Reader

function Reader.new(data)
    return setmetatable({ bin = { byte(data, 1, -1) }, pos = 1, hashes = {} }, Reader)
end

function Reader:raw()
    local b = self.bin[self.pos]
    if not b then error("end of data") end
    self.pos = self.pos + 1
    return b
end

function Reader:byte()
    local v = self:raw()
    if v == 238 then return 0 end
    if v == 237 then return (self:raw() == 1) and 237 or 238 end
    return v
end

function Reader:short() return self:byte() * 256 + self:byte() end

function Reader:int()
    return ((self:byte() * 256 + self:byte()) * 256 + self:byte()) * 256 + self:byte()
end

function Reader:string(len)
    if len <= 0 then return "" end
    local t = {}
    for i = 1, len do t[i] = char(self:byte()) end
    return table.concat(t)
end

function Reader:remember(s)
    if type(s) == "string" then
        local h = hash(s)
        if not self.hashes[h] then self.hashes[h] = s end
    end
end

local function toFloat(i)
    local b1, b2 = floor(i / 16777216) % 256, floor(i / 65536) % 256
    local sign = b1 > 127 and -1 or 1
    local expo = (b1 % 128) * 2 + floor(b2 / 128)
    local mant = i % 8388608
    if mant == 0 and expo == 0 then return 0 end
    return sign * math.ldexp(1 + mant / 8388608, expo - 127)
end

function Reader:object()
    local t = self:byte()
    if t > 31 then return t - 32 end
    if t == 2 then return self:int() end
    if t == 3 then return -self:int() end
    if t == 4 or t == 5 then
        local v = self:int() * 4294967296 + self:int()
        return t == 4 and v or -v
    end
    if t == 6 then return toFloat(self:int()) end
    if t == 7 then return self:string(self:byte()) end
    if t == 8 then return self:string(self:short()) end
    if t == 9 then return self.hashes[self:int()] end
    if t == 10 then return self:table(self:byte()) end
    if t == 11 then return self:table(self:short()) end
    if t == 12 then return self:byte() end
    if t == 13 then return -self:byte() end
    if t == 14 then return self:short() end
    if t == 15 then return -self:short() end
    if t == 16 then return false end
    if t == 17 then return true end
    if t == 20 then return self:array(self:byte()) end
    if t == 21 then return self:array(self:short()) end
    if t == 22 then return self:array(self:int()) end
    if t == 1 or t == 18 or t == 19 then return nil end
    error("unknown type " .. t)
end

function Reader:table(n)
    local out = {}
    for _ = 1, n do
        local k = self:object()
        self:remember(k)
        local v = self:object()
        self:remember(v)
        if k ~= nil then out[k] = v end
    end
    return out
end

function Reader:array(n)
    local out = {}
    for i = 1, n do
        local v = self:object()
        self:remember(v)
        out[i] = v
    end
    return out
end

local function deserialize(data)
    local ok, t = pcall(function() return Reader.new(data):table(1)[1] end)
    return ok and type(t) == "table" and t or nil
end

---------------------------------------------------------------------------
-- Sending: AceComm-style framing, a small throttled queue
---------------------------------------------------------------------------

local queue, sending = {}, false

local function pump()
    local m = table.remove(queue, 1)
    if not m then
        sending = false
        return
    end
    if m[2] == "WHISPER" or IsInGroup() then
        local send = C_ChatInfo and C_ChatInfo.SendAddonMessage or SendAddonMessage
        pcall(send, PREFIX, m[1], m[2], m[3])
    end
    C_Timer.After(SEND_EVERY, pump)
end

local function send(packet, distribution, target)
    local title, version = identity()
    packet.ver, packet.msgVer, packet.addon = version, MSG_VER, title
    local text = serialize(packet)
    local parts = {}
    if #text <= 255 then
        parts[1] = text
    else
        local pos = 1
        while pos <= #text do
            local chunk = text:sub(pos, pos + 253)
            pos = pos + 254
            local mark = (#parts == 0) and "\001" or ((pos > #text) and "\003" or "\002")
            parts[#parts + 1] = mark .. chunk
        end
    end
    for _, p in ipairs(parts) do queue[#queue + 1] = { p, distribution, target } end
    if not sending then
        sending = true
        pump()
    end
end

local function groupChannel()
    if not IsInGroup() or IsInRaid() or GetNumGroupMembers() > MAX_GROUP then return nil end
    if UnitInBattleground and UnitInBattleground("player") then return nil end
    if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and not IsInGroup(LE_PARTY_CATEGORY_HOME) then return "INSTANCE_CHAT" end
    return "PARTY"
end

-- We talk for the player only when Questie does not.
local function mayTalk()
    return enabled() and not questieLoaded() and groupChannel() ~= nil
end

---------------------------------------------------------------------------
-- Our quest log as Questie packs it
---------------------------------------------------------------------------

local TYPE_SLOT = { monster = 1, object = 2, item = 3 } -- QuestieDB objectives: creatures, objects, items

local function dbField(entity, id, key)
    local QDB = _G.LibQuestieDB
    if not (QDB and QDB[entity] and id) then return nil end
    local ok, v = pcall(QDB[entity].Get, id, key)
    if entity == "Quest" then return ns.FixQuestField(id, key, ok and v or nil) end
    if entity == "Item" then return ns.FixItemField(id, key, ok and v or nil) end
    if not ok then return nil end
    return v or nil
end

-- What each log objective of a quest is about, by its index: { id, npcs = {}, objects = {}, items = {} }. The k-th
-- objective of a type is the k-th QuestieDB target of that type; monster objectives past the creatures are the
-- kill credits (any of a group of NPCs counts).
local function targets(questID, list)
    local db = dbField("Quest", questID, "objectives")
    db = type(db) == "table" and db or {}
    local seen, out = {}, {}
    for i, o in ipairs(list) do
        local kind = o.type or "event"
        seen[kind] = (seen[kind] or 0) + 1
        local k = seen[kind]
        local t = { id = 0, npcs = {}, objects = {}, items = {} }
        local slot = TYPE_SLOT[kind] and db[TYPE_SLOT[kind]]
        local entry = type(slot) == "table" and slot[k]
        if type(entry) == "table" and type(entry[1]) == "number" then
            t.id = entry[1]
            local into = kind == "monster" and t.npcs or kind == "object" and t.objects or t.items
            into[1] = entry[1]
        elseif kind == "monster" and type(db[5]) == "table" then
            local credit = db[5][k - (type(slot) == "table" and #slot or 0)]
            if type(credit) == "table" then
                for _, npc in ipairs(type(credit[1]) == "table" and credit[1] or {}) do t.npcs[#t.npcs + 1] = npc end
                if type(credit[2]) == "number" then
                    t.npcs[#t.npcs + 1] = credit[2]
                    t.id = credit[2]
                end
            end
        end
        out[i] = t
    end
    return out
end

-- The objectives of one quest: { id, typ (first letter), ful, req, fin } per log objective. The id is the QuestieDB
-- target (0 when unknown: then Questie only shows the numbers).
local function ourObjectives(questID)
    local list = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(questID)
    if not list or #list == 0 then return nil end
    local tg = targets(questID, list)
    local out = {}
    for i, o in ipairs(list) do
        local kind = o.type or "event"
        local id = tg[i].id
        out[i] = {
            id = id, typ = kind:sub(1, 1),
            ful = o.numFulfilled or (o.finished and 1 or 0), req = o.numRequired or 1,
            fin = o.finished and true or false, text = o.text,
        }
    end
    return out
end

local function readLog()
    local quests = {}
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID and info.questID > 0 then
            quests[info.questID] = ourObjectives(info.questID) or {}
        end
    end
    return quests
end

local function sameObjectives(a, b)
    if #a ~= #b then return false end
    for i = 1, #a do
        if a[i].ful ~= b[i].ful or a[i].req ~= b[i].req or a[i].fin ~= b[i].fin then return false end
    end
    return true
end

local last = {} -- what the group last heard from us: questID -> objectives

local function updatePacket(questID, objectives)
    local objs = {}
    for i, o in ipairs(objectives) do
        objs[i] = { id = o.id ~= 0 and o.id or nil, typ = o.typ, fin = o.fin or nil, ful = o.ful, req = o.req }
    end
    return { msgId = 1, quest = { id = questID, objectives = objs } }
end

-- The full list in blocks: { count, questID, n, (id, type byte, ful, req) * n, ... } - quests with objectives only.
local function sendFullList(distribution, target)
    local blocks, block, n = {}, { 0 }, 0
    for questID, objectives in pairs(readLog()) do
        if #objectives > 0 then
            local start = #block
            block[#block + 1] = questID
            block[#block + 1] = #objectives
            for _, o in ipairs(objectives) do
                block[#block + 1] = o.id
                block[#block + 1] = byte(o.typ)
                block[#block + 1] = o.ful
                block[#block + 1] = o.req
            end
            n = n + 1
            if #serialize(block) > BLOCK_BYTES and n > 1 then
                -- Too big: this quest starts the next block.
                local moved = {}
                for i = start + 1, #block do moved[#moved + 1] = block[i] end
                for i = #block, start + 1, -1 do block[i] = nil end
                block[1] = n - 1
                blocks[#blocks + 1] = block
                block, n = { 0 }, 1
                for _, v in ipairs(moved) do block[#block + 1] = v end
            end
        end
    end
    if n > 0 then
        block[1] = n
        blocks[#blocks + 1] = block
    end
    for _, b in ipairs(blocks) do send({ msgId = 12, [1] = b }, distribution, target) end
end

-- Tell the group what changed since last time.
local function broadcastChanges()
    local channel = enabled() and not questieLoaded() and groupChannel() or nil
    local now = readLog()
    local moved = false
    for questID, objectives in pairs(now) do
        local before = last[questID]
        if not before or not sameObjectives(before, objectives) then moved = true end
        -- Objectives to announce (QuestLinks.lua decides if they are said), only for quests we already knew: each
        -- objective that got finished, the last one too (as Questie does). Not every kill or item.
        if before and #before > 0 and ns.AnnounceProgress then
            for i, o in ipairs(objectives) do
                local b = before[i]
                if b and o.fin and not b.fin then ns.AnnounceProgress(questID, o.text, o.req or o.ful) end
            end
        end
        if #objectives > 0 and (not before or not sameObjectives(before, objectives)) and channel then
            send(updatePacket(questID, objectives), channel)
        end
    end
    for questID in pairs(last) do
        if not now[questID] then
            moved = true
            if channel then send({ msgId = 2, id = questID }, channel) end
        end
    end
    last = now
    -- The nameplates follow only a real change of progress (the quest log tells of much more).
    if moved and ns.Plater_LogChanged then ns.Plater_LogChanged() end
    -- The party's marks leave out what our own quests still need.
    if moved and ns.PartyMap_Refresh then ns.PartyMap_Refresh() end
end

local lastRequest, requestPending = 0, false
local function requestLogs()
    if questieLoaded() or not enabled() then return end
    local channel = groupChannel()
    if not channel then return end
    local elapsed = GetTime() - lastRequest
    if elapsed < REQUEST_AGAIN then
        if not requestPending then
            requestPending = true
            C_Timer.After(REQUEST_AGAIN - elapsed + 0.1, function()
                requestPending = false
                requestLogs()
            end)
        end
        return
    end
    lastRequest = GetTime()
    -- With Questie loaded it asks and tells by itself (we hear the answers too). Else: ask for their logs (they
    -- whisper them back) and tell ours to the group.
    send({ msgId = 11 }, channel)
    sendFullList(channel)
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------

local function short(name)
    return (Ambiguate and Ambiguate(name, "none")) or name
end

local function isMe(name)
    return name == UnitName("player") or name == GetUnitName("player", true) or short(name) == UnitName("player")
end

local function inGroup(name)
    return UnitInParty(name) or UnitInRaid(name) or UnitInParty(short(name)) or UnitInRaid(short(name))
end

local COMM_LOOT_PREFIX = "QTPLoot"
local onLootProgressUpdate, onLootAddonClaim

local function changed()
    if ns.QT_Refresh then ns.QT_Refresh() end
    if ns.PartyMap_Refresh then ns.PartyMap_Refresh() end
    if ns.PlateIcons_Refresh then ns.PlateIcons_Refresh() end
    if onLootProgressUpdate then onLootProgressUpdate() end
end

local function store(questID, player, objectives)
    if type(questID) ~= "number" then return end
    remote[questID] = remote[questID] or {}
    remote[questID][player] = objectives
end

local function readPacket(p, sender)
    local who = short(sender)
    if p.msgId == 1 and type(p.quest) == "table" and type(p.quest.objectives) == "table" then
        local objs = {}
        for i, o in pairs(p.quest.objectives) do
            if type(i) == "number" and type(o) == "table" then
                objs[i] = { ful = tonumber(o.ful) or 0, req = tonumber(o.req) or 0, fin = o.fin and true or false,
                    id = tonumber(o.id), typ = type(o.typ) == "string" and o.typ or nil }
            end
        end
        store(p.quest.id, who, objs)
    elseif p.msgId == 2 then
        if remote[p.id] then
            remote[p.id][who] = nil
            if not next(remote[p.id]) then remote[p.id] = nil end
        end
    elseif p.msgId == 11 then
        if mayTalk() then sendFullList("WHISPER", sender) end
    elseif p.msgId == 12 and type(p[1]) == "table" then
        local b = p[1]
        local len = #b
        local pos = 2
        local quests = math.min(tonumber(b[1]) or 0, math.floor((len - 1) / 2))
        for _ = 1, quests do
            if pos + 1 > len then break end
            local questID, n = b[pos], tonumber(b[pos + 1]) or 0
            pos = pos + 2
            if n < 0 or pos + n * 4 - 1 > len then break end
            local objs = {}
            for i = 1, n do
                local ful, req = tonumber(b[pos + 2]) or 0, tonumber(b[pos + 3]) or 0
                local typ = tonumber(b[pos + 1])
                objs[i] = { ful = ful, req = req, fin = req > 0 and ful >= req, id = tonumber(b[pos]),
                    typ = typ and typ > 0 and typ < 256 and char(typ) or nil }
                pos = pos + 4
            end
            store(questID, who, objs)
        end
    else
        return
    end
    changed()
end

local spool = {}

local function decodeVisibility(text)
    if #text > VIS_MAX_BYTES or not (C_EncodingUtil and C_EncodingUtil.DeserializeCBOR
        and C_EncodingUtil.DecompressString and Enum and Enum.CompressionMethod and LibStub) then return nil end
    local lib = LibStub("LibDeflate", true)
    if not (lib and lib.DecodeForWoWAddonChannel) then return nil end
    local ok, t = pcall(function()
        local packed = lib:DecodeForWoWAddonChannel(text)
        local cbor = packed and C_EncodingUtil.DecompressString(packed, Enum.CompressionMethod.Deflate)
        return cbor and C_EncodingUtil.DeserializeCBOR(cbor)
    end)
    if not (ok and type(t) == "table") then return nil end
    -- The whole snapshot or nothing (as Questie).
    for questID, show in pairs(t) do
        if type(questID) ~= "number" or type(show) ~= "boolean" then return nil end
    end
    return t
end

local function secret(v)
    return issecretvalue and issecretvalue(v) or false
end

local function onMessage(prefix, text, distribution, sender)
    if prefix == COMM_LOOT_PREFIX then
        if onLootAddonClaim and not secret(text) and not secret(sender) then
            onLootAddonClaim(text, sender)
        end
        return
    end
    if (prefix ~= PREFIX and prefix ~= VIS_PREFIX) or not enabled() or not sender or isMe(sender) then return end
    if distribution ~= "WHISPER" and distribution ~= "PARTY" and distribution ~= "RAID"
        and distribution ~= "INSTANCE_CHAT" then return end
    if not inGroup(sender) then return end
    local key = prefix .. "\t" .. distribution .. "\t" .. sender
    local mark = text:sub(1, 1)
    if mark == "\001" then
        spool[key] = { text:sub(2) }
        return
    elseif mark == "\002" then
        if spool[key] then table.insert(spool[key], text:sub(2)) end
        return
    elseif mark == "\003" then
        local parts = spool[key]
        spool[key] = nil
        if not parts then return end
        parts[#parts + 1] = text:sub(2)
        text = table.concat(parts)
    elseif mark == "\004" then
        text = text:sub(2)
    end
    if prefix == VIS_PREFIX then
        local snapshot = decodeVisibility(text)
        if snapshot then
            visibility[short(sender)] = snapshot
            changed()
        end
        return
    end
    local p = deserialize(text)
    if p and type(p.msgVer) == "number" and floor(p.msgVer) == MSG_VER and type(p.msgId) == "number" then
        readPacket(p, sender)
    end
end

-- Forget players who left the group.
local function prune()
    local any = false
    for questID, players in pairs(remote) do
        for name in pairs(players) do
            if not inGroup(name) then
                players[name] = nil
                any = true
            end
        end
        if not next(players) then remote[questID] = nil end
    end
    for name in pairs(visibility) do
        if not inGroup(name) then visibility[name] = nil end
    end
    for key in pairs(spool) do
        local sender = key:match("^[^\t]+\t[^\t]+\t(.+)$")
        if sender and not inGroup(sender) then spool[key] = nil end
    end
    if any then changed() end
end

---------------------------------------------------------------------------
-- For the tracker
---------------------------------------------------------------------------

-- Party members on this quest: { { name, objectives = { [index] = { ful, req, fin } } } }, sorted by name.
function P.Get(questID)
    local players = enabled() and remote[questID]
    if not players then return nil end
    local out = {}
    for name, objectives in pairs(players) do out[#out + 1] = { name = name, objectives = objectives } end
    if #out == 0 then return nil end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- Every party member's quests: { [questID] = { [name] = objectives } } (read only), nil when switched off.
function P.All()
    return enabled() and remote or nil
end

-- Our own objectives of a quest in the log ({ id, typ, fin } per objective), or nil when it is not in the log.
function P.Mine(questID)
    local inLog = C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(questID)
    if not inLog then return nil end
    return ourObjectives(questID) or {}
end

-- Whether a member wants their quest drawn on the party's maps (Questie's QuestieV1; unknown: yes).
function P.Visible(name, questID)
    local v = visibility[name]
    return not v or v[questID] == true
end

function P.Reset()
    wipe(remote)
    wipe(visibility)
    wipe(spool)
    wipe(queue)
    changed()
end

-- Exposes active quest objective & party progress for an itemID (used by Who Won That during rolls).
-- Defined with the tooltips below; P.ForItem needs them.
local index, buildIndex, done

function P.ForItem(itemID)
    if type(itemID) ~= "number" then return nil, nil end
    if not index then buildIndex() end
    local refs = index and index.item and index.item[itemID]
    if not refs or #refs == 0 then return nil, nil end
    local byQuest, order = {}, {}
    for _, r in ipairs(refs) do
        if not byQuest[r[1]] then
            byQuest[r[1]] = {}
            order[#order + 1] = r[1]
        end
        byQuest[r[1]][#byQuest[r[1]] + 1] = r[2]
    end
    local selfList, partyList = {}, {}
    local grouped = IsInGroup()
    for _, questID in ipairs(order) do
        local list = C_QuestLog.GetQuestObjectives(questID) or {}
        local party = grouped and P.Get(questID) or nil
        local title = (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID))
            or dbField("Quest", questID, "name") or ("#" .. questID)
        for _, objIdx in ipairs(byQuest[questID]) do
            local o = list[objIdx]
            if o and not o.finished then
                selfList[#selfList + 1] = {
                    questID = questID,
                    title = title,
                    text = o.text,
                    ful = o.numFulfilled or 0,
                    req = o.numRequired or 0,
                }
            end
            for _, p in ipairs(party or {}) do
                local po = p.objectives[objIdx]
                if po and not done(po) then
                    partyList[#partyList + 1] = {
                        name = p.name:match("^[^%-]+") or p.name,
                        questID = questID,
                        title = title,
                        ful = po.ful or 0,
                        req = po.req or 0,
                    }
                end
            end
        end
    end
    return (#selfList > 0 and selfList or nil), (#partyList > 0 and partyList or nil)
end

---------------------------------------------------------------------------
-- Tooltips: a mob, item or object one of our quests needs shows the objective, our progress and the party's.
-- Questie does the same: who shows them is the player's choice (Conflicts.lua).
---------------------------------------------------------------------------

-- Tooltips and nameplates in their own scope (Lua allows 200 locals alive at once in the file): only these
-- names are used after it.
local withSurname, questTitlesDirty, hookTooltips, refreshPlater, hookPlater, LOOT_ICON, refreshPlateIcons
do
local MAX_DROPS = 40 -- drop sources read per item objective
-- index: { npc = {}, item = {}, object = {} }: id (object: name) -> { { questID, index, item } }

local function tooltipsOn()
    return settings().questTooltips ~= false and not ns.Conflicts.Yields("tooltips")
end

-- item: for an NPC reference, the quest item it drops (for the drop chance).
local function addRef(map, key, questID, i, item)
    if key == nil then return end
    local list = map[key]
    if not list then
        list = {}
        map[key] = list
    end
    for _, r in ipairs(list) do
        if r[1] == questID and r[2] == i then
            r[3] = r[3] or item
            return
        end
    end
    list[#list + 1] = { questID, i, item }
end

function buildIndex()
    index = { npc = {}, item = {}, object = {}, escort = {} }
    for n = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(n)
        local questID = info and not info.isHeader and info.questID
        -- (an escort quest in the log: the NPC walked with, for the quest marker on nameplates)
        if questID and questID > 0 and ns.QG_IsEscortQuest and ns.QG_IsEscortQuest(questID) then
            local by = dbField("Quest", questID, "startedBy")
            for _, npc in ipairs(type(by) == "table" and type(by[1]) == "table" and by[1] or {}) do
                index.escort[npc] = true
            end
        end
        local list = questID and questID > 0 and C_QuestLog.GetQuestObjectives(questID)
        if list and #list > 0 then
            for i, t in ipairs(targets(questID, list)) do
                for _, npc in ipairs(t.npcs) do addRef(index.npc, npc, questID, i) end
                for _, obj in ipairs(t.objects) do addRef(index.object, dbField("Object", obj, "name"), questID, i) end
                for _, item in ipairs(t.items) do
                    addRef(index.item, item, questID, i)
                    local drops = dbField("Item", item, "npcDrops")
                    for d = 1, math.min(MAX_DROPS, type(drops) == "table" and #drops or 0) do
                        addRef(index.npc, drops[d], questID, i, item)
                    end
                    drops = dbField("Item", item, "objectDrops")
                    for d = 1, math.min(MAX_DROPS, type(drops) == "table" and #drops or 0) do
                        addRef(index.object, dbField("Object", drops[d], "name"), questID, i)
                    end
                end
            end
        end
    end
end

function done(o)
    return o.fin or (o.req > 0 and o.ful >= o.req)
end

local function stripColors(s)
    return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

-- A tooltip's left line i (shown, readable): the font string and its text without colours or outer spaces.
local function tipLine(tip, i)
    local tname = tip.GetName and tip:GetName()
    local fs = (tip.GetLeftLine and tip:GetLeftLine(i)) or (tname and _G[tname .. "TextLeft" .. i])
    if not fs or (fs.IsShown and not fs:IsShown()) then return nil end
    local t = fs:GetText()
    if type(t) ~= "string" or secret(t) then return nil end
    return fs, (stripColors(t):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- The line naming the quest (the game's own quest lines, or Questie's): its index, or nil.
local function questLineIndex(tip, title)
    if not title or title == "" then return nil end
    local n = tip.NumLines and tip:NumLines() or 0
    for i = 2, n do
        local _, plain = tipLine(tip, i)
        if plain and (plain == title or plain:gsub("^%[%d+%]%s*", "") == title) then return i end
    end
    return nil
end

-- An objective's name without its count ("Satyr Horns: 1/16" / "1/16 Satyr Horns" -> "satyr horns").
local function objectiveKey(text)
    return ((text or ""):gsub(":%s*%d+%s*/%s*%d+%s*$", ""):gsub("^%s*%d+%s*/%s*%d+%s*", ""):gsub("^%-%s*", "")
        :lower())
end

-- A unit's whole name: on WoW Forever UnitName's second return is the character's surname, not a realm.
function withSurname(n, surname)
    if type(surname) == "string" and surname ~= "" and not (issecretvalue and issecretvalue(surname)) then
        return n .. " " .. surname
    end
    return n
end

-- The player or a party member by the name the tooltip shows: the whole name to colour, or nil.
local function groupMember(name)
    if not (UnitName and UnitExists) then return nil end
    local me, mySurname = UnitName("player")
    if name == me then return withSurname(me, mySurname) end
    for i = 1, 4 do
        local unit = "party" .. i
        if UnitExists(unit) then
            local n, surname = UnitName(unit)
            if n == name then return withSurname(n, surname) end
        end
    end
    return nil
end

-- A member's name (without the realm) in their class colour; full is "Name", "Name Surname" or "Name-Realm".
local function classColored(full)
    local name = full:match("^[^%-]+") or full
    if not (UnitClass and UnitName and UnitExists) then return name end
    local first = name:match("^%S+") or name -- UnitName gives the first name only
    local _, class
    if first == UnitName("player") then _, class = UnitClass("player") end
    if not class then _, class = UnitClass(full) end
    if not class then _, class = UnitClass(first) end
    if not class then
        for i = 1, 4 do
            local unit = "party" .. i
            if UnitExists(unit) and UnitName(unit) == first then _, class = UnitClass(unit) end
        end
    end
    local c = class and ((CUSTOM_CLASS_COLORS and CUSTOM_CLASS_COLORS[class]) or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]))
    if not c then return name end
    return ("|cff%02x%02x%02x%s|r"):format(c.r * 255, c.g * 255, c.b * 255, name)
end

-- Adds the quest lines for these references; true when something was added. npcID: the mob under the cursor,
-- whose chance to drop each item is shown. When the tooltip already names the quest (the game's own quest lines,
-- or Questie's), only what it lacks is added: the drop chance at the end of its objective line, and the party.
local function addQuestLines(tip, refs, npcID)
    if not refs then return false end
    local byQuest, order = {}, {}
    for _, r in ipairs(refs) do
        if not byQuest[r[1]] then
            byQuest[r[1]] = {}
            order[#order + 1] = r[1]
        end
        table.insert(byQuest[r[1]], r)
    end
    local added = false
    for _, questID in ipairs(order) do
        local list = C_QuestLog.GetQuestObjectives(questID) or {}
        local party = P.Get(questID)
        local lines = {}
        for _, r in ipairs(byQuest[questID]) do
            local i = r[2]
            local o = list[i]
            local mine = o and not o.finished
            local others = {}
            for _, p in ipairs(party or {}) do
                local po = p.objectives[i]
                if po and not done(po) then
                    others[#others + 1] = ("%s %d/%d"):format(classColored(p.name), po.ful, po.req)
                end
            end
            if o and (mine or #others > 0) then
                local text = o.text or ""
                local rate = npcID and r[3] and settings().dropRates ~= false and ns.FormatDropRate(ns.DropRate(r[3], npcID))
                local tag = rate and ("  |cff9d9d9d[" .. rate .. "]|r") or nil
                lines[#lines + 1] = { text .. (tag or ""), o.finished, others, o.text, tag }
            end
        end
        if #lines > 0 then
            local title = C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID)
                or dbField("Quest", questID, "name") or ("#" .. questID)
            local at = questLineIndex(tip, title)
            if at then
                -- The tooltip lists the quest already (the game shows each group member's name and progress under
                -- it): its block is made better instead of repeated - names in class colours, the drop chance at
                -- the end of the first line of each objective. The party only gets a line of ours when the block
                -- names no one.
                local named, rated = false, {}
                local meSeen, objSeen = false, false -- the player's own progress is in the block
                local me = UnitName and UnitName("player")
                local n = tip.NumLines and tip:NumLines() or 0
                for j = at + 1, n do
                    local fs, plain = tipLine(tip, j)
                    if not fs then break end
                    local member = groupMember(plain)
                    if member then
                        fs:SetText(classColored(member))
                        named = true
                        if plain == me then meSeen = true end
                    else
                        local key, hit = plain:lower(), false
                        for li, l in ipairs(lines) do
                            local ok = objectiveKey(l[4])
                            if ok ~= "" and key:find(ok, 1, true) then
                                hit = true
                                if l[5] and not rated[li] then
                                    rated[li] = true
                                    local t = fs:GetText()
                                    if not t:find(l[5], 1, true) then fs:SetText(t .. l[5]) end
                                end
                            end
                        end
                        -- Another progress line of the block (an objective already done, another member's).
                        if not hit and (plain:find("^%-?%s*%d+%s*/%s*%d+") or plain:find(":%s*%d+%s*/%s*%d+$")) then
                            hit = true
                        end
                        -- (past the quest's block)
                        if not hit then break end
                        if not named then objSeen = true end
                    end
                    added = true
                end
                -- The block lacks the player's own progress (it names only the others): ours, then the party when
                -- the block names no one.
                local mineShown = meSeen or (not named and objSeen)
                for _, l in ipairs(lines) do
                    if not mineShown then
                        tip:AddLine("   " .. l[1], l[2] and 0.42 or 1, l[2] and 0.88 or 1, l[2] and 0.5 or 1)
                        added = true
                    end
                    if not named and #l[3] > 0 then
                        tip:AddLine("      " .. table.concat(l[3], "  "), 0.55, 0.76, 1)
                        added = true
                    end
                end
            else
                tip:AddLine(title, 1, 0.82, 0)
                for _, l in ipairs(lines) do
                    if l[2] then
                        tip:AddLine("   " .. l[1], 0.42, 0.88, 0.5)
                    else
                        tip:AddLine("   " .. l[1], 1, 1, 1)
                    end
                    if #l[3] > 0 then tip:AddLine("      " .. table.concat(l[3], "  "), 0.55, 0.76, 1) end
                end
                added = true
            end
        end
    end
    return added
end

questTitlesDirty = true -- the quest log changed since its titles were read (the tooltip's block, below)
local shown = setmetatable({}, { __mode = "k" }) -- tooltips already given our lines since they were cleared
local shownWWT = setmetatable({}, { __mode = "k" })

local function wwtOn()
    return settings().wwtIntegration ~= false
end

local function wwtBossWishlist(npcID)
    local wwt = wwtOn() and _G.WhoWonThatAPI
    if type(wwt) ~= "table" or type(wwt.GetBossWishlist) ~= "function" then return nil end
    local ok, list = pcall(wwt.GetBossWishlist, npcID)
    if ok and type(list) == "table" and #list > 0 then return list end
    return nil
end

local function decorate(tip, map, key)
    if shown[tip] or not tooltipsOn() or key == nil or secret(key) then return end
    if not index then buildIndex() end
    shown[tip] = true
    if addQuestLines(tip, index[map][key], map == "npc" and key or nil) then
        tip:Show()
    else
        shown[tip] = nil
    end
end

local function onUnit(tip)
    if not tip or (tip.IsForbidden and tip:IsForbidden()) then return end
    local _, unit = tip:GetUnit()
    if not unit or secret(unit) then return end
    local guid = UnitGUID(unit)
    if not guid or secret(guid) then return end
    local kind, _, _, _, _, npc = strsplit("-", guid)
    if kind == "Creature" or kind == "Vehicle" then
        local npcID = tonumber(npc)
        decorate(tip, "npc", npcID)
        if npcID and not shownWWT[tip] then
            local wished = wwtBossWishlist(npcID)
            if wished then
                shownWWT[tip] = true
                for _, item in ipairs(wished) do
                    local label = item.name or item.link or ("#" .. tostring(item.id or "?"))
                    tip:AddLine("|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:0|t Wishlist: " .. label, 1, 0.82, 0)
                end
                tip:Show()
            end
        end
    end
end

local function onItem(tip)
    if not tip or (tip.IsForbidden and tip:IsForbidden()) then return end
    local _, link = tip:GetItem()
    if not link or secret(link) then return end
    decorate(tip, "item", tonumber(link:match("item:(%d+)")))
    if not shownWWT[tip] and wwtOn() then
        local owner = tip.GetOwner and tip:GetOwner()
        local oname = owner and owner.GetName and owner:GetName()
        if type(oname) == "string" and oname:find("QuestInfo", 1, true) then
            local wwt = _G.WhoWonThatAPI
            if type(wwt) == "table" and type(wwt.GetItemValue) == "function" and type(wwt.FormatMoney) == "function" then
                local ok, val, src = pcall(wwt.GetItemValue, link)
                if ok and type(val) == "number" and val > 0 then
                    shownWWT[tip] = true
                    local srcLabel = src == "disenchant" and ns.L.QT_WWT_VAL_DE
                        or (src == "vendor" and ns.L.QT_WWT_VAL_VENDOR or ns.L.QT_WWT_VAL_AH)
                    tip:AddLine(ns.L.QT_WWT_VALUE:format(srcLabel, wwt.FormatMoney(val)), 0.88, 0.74, 0.45)
                    tip:Show()
                end
            end
        end
    end
end

-- World objects have no ID in the tooltip: their name is the first line, the owner is the world (UIParent).
local function onShow(tip)
    if not tip or (tip.IsForbidden and tip:IsForbidden()) then return end
    if shown[tip] or tip:GetOwner() ~= UIParent or tip:GetUnit() or tip:GetItem() then return end
    local first = _G[tip:GetName() .. "TextLeft1"]
    local name = first and first:GetText()
    if name and not secret(name) then decorate(tip, "object", name) end
end

function hookTooltips()
    for _, tip in ipairs({ GameTooltip, ItemRefTooltip }) do
        if tip then
            tip:HookScript("OnTooltipCleared", function(self)
                shown[self] = nil
                shownWWT[self] = nil
            end)
        end
    end
    local function own(tip) return tip == GameTooltip or tip == ItemRefTooltip end
    -- The game's own quest block in a mob's tooltip (the quest's name, each group member, their progress): left
    -- out for a quest of the player's log, so ours (the player's progress with the drop chance, the party in
    -- class colours) stands there alone. A quest the player does not have keeps the game's block.
    local LT = Enum and Enum.TooltipDataLineType
    if TooltipDataProcessor and TooltipDataProcessor.AddLinePreCall and LT and LT.QuestTitle then
        local skipping = setmetatable({}, { __mode = "k" }) -- tooltip -> skipping the block of a quest of ours
        -- (the titles of the log, read again only after it changed: a mob's tooltip asks for each of its quests)
        local titles = {}
        local function myQuest(title)
            if type(title) ~= "string" or secret(title) then return false end
            if questTitlesDirty then
                questTitlesDirty = false
                wipe(titles)
                for i = 1, C_QuestLog.GetNumQuestLogEntries() do
                    local info = C_QuestLog.GetInfo(i)
                    if info and not info.isHeader and type(info.title) == "string" then titles[info.title] = true end
                end
            end
            return titles[title] == true
        end
        TooltipDataProcessor.AddLinePreCall(LT.QuestTitle, function(tip, line)
            skipping[tip] = own(tip) and tooltipsOn() and myQuest(line and line.leftText) or nil
            return skipping[tip] and true or nil
        end)
        for _, tip in ipairs({ GameTooltip, ItemRefTooltip }) do
            if tip then tip:HookScript("OnTooltipCleared", function(self) skipping[self] = nil end) end
        end
        for _, kind in ipairs({ LT.QuestPlayer, LT.QuestObjective }) do
            if kind then
                TooltipDataProcessor.AddLinePreCall(kind, function(tip)
                    return skipping[tip] and true or nil
                end)
            end
        end
    end
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tip)
            if own(tip) then onUnit(tip) end
        end)
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tip)
            if own(tip) then onItem(tip) end
        end)
    else
        GameTooltip:HookScript("OnTooltipSetUnit", onUnit)
        GameTooltip:HookScript("OnTooltipSetItem", onItem)
        if ItemRefTooltip then ItemRefTooltip:HookScript("OnTooltipSetItem", onItem) end
    end
    GameTooltip:HookScript("OnShow", onShow)
end

---------------------------------------------------------------------------
-- Plater: quest mob highlighting and QuestInfo data (open world and dungeons)
---------------------------------------------------------------------------

local platerHooked = false
local platerPending = false

local function platerOn()
    return settings().plater ~= false
end

local function plateNpcId(plateFrame)
    if not plateFrame then return nil end
    local npcId = plateFrame.namePlateNpcId
    if type(npcId) == "number" and not secret(npcId) and npcId > 0 then return npcId end
    local guid = plateFrame.namePlateUnitGUID or (plateFrame.unitFrame and plateFrame.unitFrame.namePlateUnitGUID)
    if not guid or secret(guid) then
        local unit = plateFrame.namePlateUnitToken or (plateFrame.unitFrame and plateFrame.unitFrame.unit)
        if unit and not secret(unit) then guid = UnitGUID(unit) end
    end
    if not guid or secret(guid) or type(guid) ~= "string" then return nil end
    local kind, _, _, _, _, id = strsplit("-", guid)
    if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
    return nil
end

local function platerQuestData(npcID)
    if not npcID or secret(npcID) then return nil end
    if not index then buildIndex() end
    local refs = index.npc[npcID]
    local wished = wwtOn() and wwtBossWishlist(npcID) or nil
    if not refs and not wished then return nil end
    local unitQuestData = {}
    local firstCur, firstTot, firstText, firstName
    if refs then
        local byQuest, order = {}, {}
        for _, r in ipairs(refs) do
            if not byQuest[r[1]] then
                byQuest[r[1]] = {}
                order[#order + 1] = r[1]
            end
            byQuest[r[1]][#byQuest[r[1]] + 1] = r[2]
        end
        local grouped = IsInGroup()
        for _, questID in ipairs(order) do
            local list = C_QuestLog.GetQuestObjectives(questID) or {}
            local party = grouped and P.Get(questID) or nil
            local title = (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID))
                or dbField("Quest", questID, "name") or ("#" .. questID)
            for _, objIdx in ipairs(byQuest[questID]) do
                local o = list[objIdx]
                if o and not o.finished then
                    local text = o.text or ""
                    local p1, p2 = text:match("(%d+)/(%d+)")
                    local cur = p1 or tostring(o.numFulfilled or 0)
                    local tot = p2 or tostring(o.numRequired or 1)
                    local isGroup = false
                    local groupCur = tonumber(cur) or 0
                    for _, p in ipairs(party or {}) do
                        local po = p.objectives[objIdx]
                        if po and not done(po) then
                            isGroup = true
                            if (po.ful or 0) < groupCur then groupCur = po.ful or 0 end
                        end
                    end
                    local groupStr = isGroup and tostring(groupCur) or cur
                    unitQuestData[#unitQuestData + 1] = {
                        questName = title,
                        questText = text,
                        finished = false,
                        groupQuest = isGroup,
                        groupFinished = false,
                        amount = cur,
                        groupAmount = groupStr,
                        total = tot,
                        yourQuest = true,
                        isCampaignQuest = false,
                    }
                    if not firstName then
                        firstCur, firstTot, firstText, firstName = groupStr, tot, text, title
                    end
                end
            end
        end
    end
    if wished then
        for _, item in ipairs(wished) do
            local itemName = item.name or ("#" .. tostring(item.id or "?"))
            unitQuestData[#unitQuestData + 1] = {
                questName = "Wishlist",
                questText = itemName,
                finished = false,
                groupQuest = false,
                groupFinished = false,
                amount = "0",
                groupAmount = "0",
                total = "1",
                yourQuest = true,
                isCampaignQuest = false,
            }
            if not firstName then
                firstCur, firstTot, firstText, firstName = "0", "1", itemName, "Wishlist"
            end
        end
    end
    if #unitQuestData == 0 then return nil end
    return unitQuestData, firstCur, firstTot, firstText, firstName
end

local function clearPlaterQuest(plateFrame)
    if not plateFrame._qtpQuest then return end
    plateFrame._qtpQuest = nil
    local unitFrame = plateFrame.unitFrame
    plateFrame.namePlateIsQuestObjective = false
    plateFrame.QuestInfo = nil
    plateFrame.QuestAmountCurrent = nil
    plateFrame.QuestAmountTotal = nil
    plateFrame.QuestText = nil
    plateFrame.QuestName = nil
    plateFrame.QuestIsCampaign = nil
    if unitFrame then
        unitFrame.namePlateIsQuestObjective = false
        unitFrame.QuestInfo = nil
        unitFrame.QuestAmountCurrent = nil
        unitFrame.QuestAmountTotal = nil
        unitFrame.QuestText = nil
        unitFrame.QuestName = nil
        unitFrame.QuestIsCampaign = nil
    end
end

local function applyPlaterQuest(plateFrame)
    local npcID = plateNpcId(plateFrame)
    local data, cur, tot, text, name = platerQuestData(npcID)
    if not data then
        clearPlaterQuest(plateFrame)
        return false
    end
    local unitFrame = plateFrame.unitFrame
    plateFrame._qtpQuest = true
    plateFrame.namePlateIsQuestObjective = true
    plateFrame.QuestInfo = data
    plateFrame.QuestAmountCurrent = cur
    plateFrame.QuestAmountTotal = tot
    plateFrame.QuestText = text
    plateFrame.QuestName = name
    plateFrame.QuestIsCampaign = false
    if unitFrame then
        unitFrame.namePlateIsQuestObjective = true
        unitFrame.QuestInfo = data
        unitFrame.QuestAmountCurrent = cur
        unitFrame.QuestAmountTotal = tot
        unitFrame.QuestText = text
        unitFrame.QuestName = name
        unitFrame.QuestIsCampaign = false
    end
    return true
end

local function hasQuestIndicator(plateFrame)
    local indicators = plateFrame.IconIndicators
    if type(indicators) ~= "table" then return false end
    local limit = (indicators.Next or 1) - 1
    for i = 1, limit do
        local ind = indicators[i]
        if ind and ind:IsShown() then
            local tex = ind:GetTexture()
            if type(tex) == "string" and tex:find("PortraitQuestBadge", 1, true) then
                return true
            end
        end
    end
    return false
end

function refreshPlater(now)
    local Plater = _G.Plater
    if not (platerHooked and Plater and Plater.UpdateAllPlates) then return end
    if now then
        platerPending = false
        pcall(Plater.UpdateAllPlates)
        return
    end
    if platerPending then return end
    platerPending = true
    C_Timer.After(0.2, function()
        if platerPending then
            platerPending = false
            if _G.Plater and _G.Plater.UpdateAllPlates then
                pcall(_G.Plater.UpdateAllPlates)
            end
        end
    end)
end
ns.Plater_Refresh = function() refreshPlater(true) end
ns.Plater_LogChanged = function()
    if platerOn() then refreshPlater() end
end

function hookPlater()
    if platerHooked then return end
    local Plater = _G.Plater
    if type(Plater) ~= "table" or type(Plater.UpdatePlateFrame) ~= "function" then return end
    platerHooked = true

    if type(Plater.IsQuestObjective) == "function" then
        local origIsQuestObjective = Plater.IsQuestObjective
        Plater.IsQuestObjective = function(plateFrame, ...)
            if origIsQuestObjective(plateFrame, ...) then
                if plateFrame and plateFrame._qtpQuest then plateFrame._qtpQuest = nil end
                return true
            end
            if platerOn() and applyPlaterQuest(plateFrame) then return true end
            if plateFrame then clearPlaterQuest(plateFrame) end
            return false
        end
    end

    hooksecurefunc(Plater, "UpdatePlateFrame", function(plateFrame, actorType)
        if not plateFrame or (plateFrame.IsForbidden and plateFrame:IsForbidden()) then return end
        if not platerOn() then
            clearPlaterQuest(plateFrame)
            return
        end
        if actorType ~= "enemynpc" and actorType ~= "friendlynpc" then return end
        if not (plateFrame and plateFrame.unitFrame) then return end
        local unitFrame = plateFrame.unitFrame
        local profile = Plater.db and Plater.db.profile
        local plateCfg = profile and profile.plate_config and profile.plate_config[actorType]
        if not (plateCfg and plateCfg.quest_enabled) then return end

        local isQuest = plateFrame.namePlateIsQuestObjective == true
        local applied = false
        if not isQuest then
            applied = applyPlaterQuest(plateFrame)
            if applied then isQuest = true end
        elseif plateFrame._qtpQuest then
            applied = true
        end
        if applied then
            local unit = unitFrame.namePlateUnitToken or unitFrame.unit
            if plateCfg.quest_color_enabled and unit and not secret(unit) then
                if actorType == "enemynpc" then
                    if not (Plater.IsUnitTapDenied and Plater.IsUnitTapDenied(unit)) then
                        if Plater.SetQuestColorByReaction then Plater.SetQuestColorByReaction(unitFrame) end
                    end
                elseif actorType == "friendlynpc" then
                    if Plater.ChangeHealthBarColor_Internal and plateCfg.quest_color and unitFrame.healthBar then
                        Plater.ChangeHealthBarColor_Internal(unitFrame.healthBar, unpack(plateCfg.quest_color))
                    end
                    if unitFrame.healthBar then unitFrame.healthBar:Show() end
                    if unitFrame.BuffFrame then unitFrame.BuffFrame:Show() end
                    if unitFrame.BuffFrame2 then unitFrame.BuffFrame2:Show() end
                    if unitFrame.healthBar and unitFrame.healthBar.unitName then unitFrame.healthBar.unitName:Show() end
                    plateFrame.IsNpcWithoutHealthBar = false
                end
            end
        end

        if isQuest and profile.indicator_quest and Plater.AddIndicator and not hasQuestIndicator(plateFrame) then
            Plater.AddIndicator(plateFrame, "quest")
        end
    end)
end

---------------------------------------------------------------------------
-- Quest icons on nameplates, with any nameplate addon (Blizzard, Plater, ElvUI...), in the open world and in
-- dungeons: a gold bag over a mob that drops an item a quest in our log still needs (us or a party member), and a
-- "!" over a mob to kill (only while Plater does not mark those itself: our Plater hook above).
-- Questie draws its own icons outside instances (on Forever never inside): who does it there is the player's
-- choice (Conflicts.lua, "nameplates").
---------------------------------------------------------------------------

LOOT_ICON = [[Interface\GossipFrame\BankerGossipIcon]]
local KILL_ICON = [[Interface\TargetingFrame\PortraitQuestBadge]]
local plateIcons = {} -- nameplate frame -> our icon frame

local function plateIconsOn()
    if settings().plateIcons == false then return false end
    if ns.Conflicts.Yields("nameplates") and not IsInInstance() then return false end
    return true
end

-- Plater marks mobs to kill itself only with its quest option on and something to show it (the health bar colour or
-- the quest indicator); otherwise our "!" stays. (a few table reads per nameplate)
local function platerMarksKills()
    if not (platerHooked and platerOn()) then return false end
    local profile = _G.Plater and _G.Plater.db and _G.Plater.db.profile
    local cfg = type(profile) == "table" and type(profile.plate_config) == "table" and profile.plate_config.enemynpc
    if type(cfg) ~= "table" or not cfg.quest_enabled then return false end
    return (cfg.quest_color_enabled or profile.indicator_quest) and true or false
end

-- A quest's objectives, read once per pass over every plate (they ask for the same quests again and again).
local plateObjs, plateObjsPass = {}, false
local function plateObjectives(questID)
    if not plateObjsPass then return C_QuestLog.GetQuestObjectives(questID) end
    local objs = plateObjs[questID]
    if objs == nil then
        objs = C_QuestLog.GetQuestObjectives(questID) or false
        plateObjs[questID] = objs
    end
    return objs or nil
end

-- "loot", "kill" or nil for an NPC id: an unfinished objective of ours or of a party member on that quest.
local function plateIconKind(npcID)
    if not npcID then return nil end
    if not index then buildIndex() end
    local refs = index.npc[npcID]
    if not refs then return nil end
    local grouped = IsInGroup()
    local kind
    for _, r in ipairs(refs) do
        local questID, objIdx = r[1], r[2]
        local objs = plateObjectives(questID)
        local o = objs and objs[objIdx]
        local need = o and not o.finished
        if not need and grouped then
            for _, p in ipairs(P.Get(questID) or {}) do
                local po = p.objectives[objIdx]
                if po and not done(po) then
                    need = true
                    break
                end
            end
        end
        if need then
            if r[3] then return "loot" end
            kind = "kill"
        end
    end
    return kind
end

-- The health bar to sit next to, whichever addon draws the plate (else the plate itself).
local function plateAnchor(plate)
    for _, f in ipairs({ plate.unitFrame, plate.UnitFrame }) do
        if type(f) == "table" and not (f.IsForbidden and f:IsForbidden()) then
            local bar = f.healthBar or f.Health
            if type(bar) == "table" and not (bar.IsForbidden and bar:IsForbidden()) and bar.IsVisible and bar:IsVisible() then return bar end
        end
    end
    return plate
end

-- The quest marker: the game's own raid marker look (square or star, the player's choice) over the few NPCs we
-- point the player to - a real rare a quest needs (the rare spotter's alert), an escort NPC (to take the escort or
-- walked with), and the friendly NPC the arrow leads to (to take a quest or hand one in). Never an ordinary mob. Drawn by us and seen only by the player: the game does not let an addon set a
-- real raid marker (SetRaidTarget is Blizzard-UI only).
local MARKER_TEX = { square = [[Interface\TargetingFrame\UI-RaidTargetingIcon_6]],
    star = [[Interface\TargetingFrame\UI-RaidTargetingIcon_1]] }
local plateMarks = {} -- nameplate frame -> our marker frame

local function markerTexture()
    local m = settings().questMarker
    if m == nil then m = "square" end
    return MARKER_TEX[m]
end

local function hidePlateIcon(plate)
    if not plate or (plate.IsForbidden and plate:IsForbidden()) then return end
    local f = plateIcons[plate]
    if f then f:Hide() end
    local m = plateMarks[plate]
    if m then m:Hide() end
end

-- Next to the health bar's left end; a plate without a bar: over the head, or left of our icon there.
local function showPlateMark(plate, anchor, tex)
    local m = plateMarks[plate]
    if not m then
        m = CreateFrame("Frame", nil, plate)
        m:EnableMouse(false)
        m.icon = m:CreateTexture(nil, "ARTWORK")
        m.icon:SetAllPoints(m)
        plateMarks[plate] = m
    end
    m:SetFrameStrata("HIGH")
    m:SetFrameLevel(10)
    m:SetSize(20, 20)
    m:ClearAllPoints()
    if anchor ~= plate then
        m:SetPoint("RIGHT", anchor, "LEFT", -4, 0)
    elseif plateIcons[plate] and plateIcons[plate]:IsShown() then
        m:SetPoint("RIGHT", plateIcons[plate], "LEFT", -2, 0)
    else
        m:SetPoint("BOTTOM", plate, "TOP", 0, 2)
    end
    m.icon:SetTexture(tex)
    m:Show()
end

local function updatePlateIcon(unit)
    if not unit or secret(unit) then return end
    local plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit(unit)
    if not plate or (plate.IsForbidden and plate:IsForbidden()) then return end
    local kind
    local dead = UnitIsDead(unit)
    -- The NPC the arrow leads to (a giver, the one to hand in to): a bouncing "!" or "?" over the head, whatever
    -- the kill and loot marks are set to.
    local wanted, wantedKind = nil, nil
    if ns.Arrow and ns.Arrow.Wanted then wanted, wantedKind = ns.Arrow.Wanted() end
    local markTex = markerTexture()
    local marked = false
    if (wanted or markTex or plateIconsOn()) and not secret(dead) and not dead then
        local guid = UnitGUID(unit)
        if guid and not secret(guid) and type(guid) == "string" then
            local gtype, _, _, _, _, id = strsplit("-", guid)
            if gtype == "Creature" or gtype == "Vehicle" then
                local npc = tonumber(id)
                if wanted and wanted[npc] then
                    kind = wantedKind
                elseif plateIconsOn() then
                    kind = plateIconKind(npc)
                end
                if markTex and npc then
                    if ns.QT_RareWanted and ns.QT_RareWanted(npc) then
                        marked = true
                    elseif (wanted and wanted[npc]) or (ns.QG_EscortGiver and ns.QG_EscortGiver(npc))
                        or (index or (buildIndex() or index)).escort[npc] then
                        -- (a friendly NPC only: never a mob to fight)
                        local foe = UnitCanAttack and UnitCanAttack("player", unit)
                        marked = not secret(foe) and not foe
                    end
                end
            end
        end
    end
    if kind == "kill" and platerMarksKills() then kind = nil end
    if not kind then
        hidePlateIcon(plate)
        if marked then showPlateMark(plate, plateAnchor(plate), markTex) end
        return
    end
    local f = plateIcons[plate]
    if not f then
        f = CreateFrame("Frame", nil, plate)
        f:SetSize(18, 18)
        f:EnableMouse(false)
        f.icon = f:CreateTexture(nil, "ARTWORK")
        f.icon:SetAllPoints(f)
        plateIcons[plate] = f
    end
    f:SetFrameStrata("HIGH")
    f:SetFrameLevel(10)
    f:ClearAllPoints()
    local anchor = plateAnchor(plate)
    if f.bounce then f.bounce:Stop() end
    if kind == "take" or kind == "turnin" then
        -- (over the head, a little bigger, bouncing gently)
        f:SetSize(26, 26)
        f:SetPoint("BOTTOM", anchor, "TOP", 0, 6)
        local ok = f.icon.SetAtlas and pcall(f.icon.SetAtlas, f.icon, kind == "take" and "QuestNormal" or "QuestTurnin")
            and C_Texture and C_Texture.GetAtlasInfo
            and C_Texture.GetAtlasInfo(kind == "take" and "QuestNormal" or "QuestTurnin")
        if not ok then
            f.icon:SetTexture(kind == "take" and [[Interface\GossipFrame\AvailableQuestIcon]]
                or [[Interface\GossipFrame\ActiveQuestIcon]])
            f.icon:SetTexCoord(0, 1, 0, 1)
        end
        if not f.bounce then
            f.bounce = f:CreateAnimationGroup()
            local up = f.bounce:CreateAnimation("Translation")
            up:SetOffset(0, 5)
            up:SetDuration(0.45)
            up:SetSmoothing("IN_OUT")
            f.bounce:SetLooping("BOUNCE")
        end
        f.bounce:Play()
        f:Show()
        if marked then showPlateMark(plate, anchor, markTex)
        elseif plateMarks[plate] then plateMarks[plate]:Hide() end
        return
    end
    f:SetSize(18, 18)
    if anchor == plate then
        f:SetPoint("BOTTOM", plate, "TOP", 0, 2)
    else
        f:SetPoint("LEFT", anchor, "RIGHT", 4, 0)
    end
    if kind == "loot" then
        f.icon:SetTexture(LOOT_ICON)
        f.icon:SetTexCoord(0, 1, 0, 1)
    else
        f.icon:SetTexture(KILL_ICON)
        f.icon:SetTexCoord(2 / 32, 26 / 32, 1 / 32, 31 / 32)
    end
    f:Show()
    if marked then showPlateMark(plate, anchor, markTex)
    elseif plateMarks[plate] then plateMarks[plate]:Hide() end
end

local function refreshPlatePass()
    for _, plate in ipairs(C_NamePlate.GetNamePlates() or {}) do
        if plate and not (plate.IsForbidden and plate:IsForbidden()) then
            local unit = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
                or (plate.unitFrame and plate.unitFrame.unit)
            if unit and not secret(unit) then
                updatePlateIcon(unit)
            else
                hidePlateIcon(plate)
            end
        end
    end
end

function refreshPlateIcons()
    if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
    wipe(plateObjs)
    plateObjsPass = true
    local ok, err = pcall(refreshPlatePass)
    plateObjsPass = false
    wipe(plateObjs)
    if not ok then error(err, 0) end
end
ns.PlateIcons_Refresh = refreshPlateIcons
-- A new step of the arrow: its NPC's mark moves.
if ns.Arrow and ns.Arrow.OnState then ns.Arrow.OnState(function() refreshPlateIcons() end) end

local plateEvents = CreateFrame("Frame")
plateEvents:RegisterEvent("NAME_PLATE_UNIT_ADDED")
plateEvents:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
plateEvents:RegisterEvent("PLAYER_ENTERING_WORLD")
plateEvents:SetScript("OnEvent", function(_, event, unit)
    if event == "NAME_PLATE_UNIT_ADDED" then
        updatePlateIcon(unit)
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        if unit and not secret(unit) and C_NamePlate and C_NamePlate.GetNamePlateForUnit then
            hidePlateIcon(C_NamePlate.GetNamePlateForUnit(unit))
        end
    else
        C_Timer.After(1, refreshPlateIcons)
    end
end)
end -- (tooltips and plates scope: their own locals stay in here; the names above are what the rest uses)

---------------------------------------------------------------------------
-- Loot reminder: watches guaranteed quest drops (95%+, such as boss heads) inside instances with full
-- alerts + party 30s chat reminders. In the open world only a boss (elite, rare elite or world boss) gets a
-- gentle, brief reminder, for 100% or single-item unknown-rate drops when the corpse still holds loot; ordinary
-- mobs get nothing (it only nagged a player about to loot anyway). The open-world one is patient: it waits
-- until the player is out of combat and done looting for a few seconds, shows once per item per few minutes,
-- and goes away when a new fight starts.
---------------------------------------------------------------------------

do
local MIN_DROP_RATE = 95        -- only guaranteed / near-guaranteed quest drops
local LOOT_DELAY_INST = 2.5     -- seconds after death in dungeons/raids before verifying corpse loot
local LOOT_DELAY_OPEN = 10      -- open world: seconds after death before the first check (time to loot it)
local LOOT_EXPIRE_INST = 120    -- max seconds a dungeon/raid self reminder stays active
local LOOT_EXPIRE_OPEN = 15     -- short life for gentle open-world reminders, counted from when shown
local OPEN_CALM = 5             -- open world: seconds out of combat and away from a loot window before showing
local OPEN_RECHECK = 2          -- open world: seconds between checks while the player is still busy
local OPEN_WAIT_MAX = 75        -- open world: give up silently when the player stays busy this long after the kill
local OPEN_ITEM_COOLDOWN = 180  -- open world: seconds before the same quest item can be shown again
local LOOT_POLL_EVERY = 1.5     -- seconds between liveness checks while a reminder is active
local PARTY_REMIND_DELAY = 30   -- seconds after kill before reminding party members in chat
local PARTY_LOCKDOWN_MAX = 90   -- max seconds to wait when chat messaging is locked down
local SEEN_UNIT_TTL = 180       -- seconds to remember seen NPCs in the current instance

local pendingSelf = {}          -- key -> self reminder record
local pendingParty = {}         -- key -> party missing-loot watch record
local lootDone = {}             -- guid -> true: verified empty or already looted
local dismissedKeys = {}        -- key -> true: dismissed by player
local seenByGuid = {}           -- guid -> { guid, npcID, name, at, isBoss }
local seenByName = {}           -- lowerName -> entry
local seenByNpc = {}            -- npcID -> entry
local observedLootedItems = {}  -- itemID -> timestamp seen looted in group/self
local handledAt = {}             -- itemID -> time a loot roll started for it
local partyClaims = {}          -- "npcID:itemID" -> timestamp claimed by another QTP peer
local partyChatAnnounced = {}   -- "npcID:itemID" -> timestamp already announced in party chat
local openedLootGuids = {}      -- guid -> true during current loot window
local itemNpcCache = {}         -- itemID -> { [npcID] = true }
local recentBossKill            -- { name = string, at = number }
local openShownAt = {}          -- itemID -> time an open-world reminder last showed it
local openWatched = {}          -- guid -> true: open-world corpse already watched once (never again)
local combatEndedAt = -1000     -- last PLAYER_REGEN_ENABLED
local lootActivityAt = -1000    -- last LOOT_OPENED / LOOT_CLOSED
local lootWindowOpen = false
local pollTicker
local lootVisualRefresh         -- optional hook set by Tracker/Toasts.lua

-- Helpers in their own scope (Lua allows 200 locals alive at once in the file): only these names are used below.
local isLootInstance, lootReminderOn, normName, inspectSeenUnit, activeSelfEntries, pushVisualUpdate, stopPollIfIdle
local watchDeath, onLootOpened, verifyOpenedCorpses, onChatLoot, onLootRollStart, onPartyChatMsg, scanVisibleUnits
local onBossKill, shouldMarkCorpse
do
function isLootInstance()
    if not IsInInstance then return false end
    local ok, inInst, instType = pcall(IsInInstance)
    if not ok or secret(inInst) or not inInst or secret(instType) then return false end
    return instType == "party" or instType == "raid" or instType == "scenario"
end

local function isPartyDungeon()
    if not IsInInstance then return false end
    local ok, inInst, instType = pcall(IsInInstance)
    if not ok or secret(inInst) or not inInst or secret(instType) then return false end
    if instType ~= "party" then return false end
    if IsInRaid and IsInRaid() then return false end
    local inGroup = (IsInGroup and IsInGroup())
        or (LE_PARTY_CATEGORY_INSTANCE and IsInGroup and IsInGroup(LE_PARTY_CATEGORY_INSTANCE))
    if not inGroup then return false end
    local n = GetNumGroupMembers and GetNumGroupMembers() or 0
    return n >= 2 and n <= MAX_GROUP
end

local function playerInCombat()
    if not UnitAffectingCombat then return false end
    local ok, c = pcall(UnitAffectingCombat, "player")
    return ok and not secret(c) and c and true or false
end

-- Open world: the player is still fighting or looting (or just was), so a reminder now would only nag.
local function openWorldBusy(now)
    return playerInCombat() or lootWindowOpen
        or now - combatEndedAt < OPEN_CALM or now - lootActivityAt < OPEN_CALM
end

local OPEN_BOSS_CLS = { worldboss = true, elite = true, rareelite = true }
local OPEN_BOSS_RANK = { [1] = true, [2] = true, [3] = true } -- QuestieDB rank: elite, rare elite, boss

-- Open world: only a boss kill is worth a loot reminder.
local function isOpenWorldBoss(unit, npcID)
    if unit and UnitClassification then
        local ok, cls = pcall(UnitClassification, unit)
        if ok and type(cls) == "string" and not secret(cls) then return OPEN_BOSS_CLS[cls] == true end
    end
    return npcID ~= nil and OPEN_BOSS_RANK[dbField("Npc", npcID, "rank")] == true
end

function lootReminderOn()
    return settings().lootReminder ~= false
end

local function lootPartyOn()
    return settings().lootReminderParty ~= false and enabled() and isPartyDungeon()
end

local function guidNpcId(guid)
    if not guid or secret(guid) or type(guid) ~= "string" then return nil end
    local gtype, _, _, _, _, id = strsplit("-", guid)
    if gtype == "Creature" or gtype == "Vehicle" then return tonumber(id) end
    return nil
end

local function canPlayerLootGuid(guid)
    if not guid or not CanLootUnit then return nil end
    local ok, hasLoot, canLoot = pcall(CanLootUnit, guid)
    if not ok or secret(hasLoot) or hasLoot == nil then return nil end
    if not hasLoot then return false end
    if not secret(canLoot) and canLoot == false then return false end
    return true
end

function normName(s)
    if type(s) ~= "string" then return nil end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""):lower())
end

local function samePlayerName(a, b)
    if type(a) ~= "string" or type(b) ~= "string" or a == "" or b == "" then return false end
    local sa = short(a):lower()
    local sb = short(b):lower()
    if sa == sb then return true end
    local fa = sa:match("^(%S+)") or sa
    local fb = sb:match("^(%S+)") or sb
    return fa == fb and (not sa:find("%s") or not sb:find("%s"))
end

local function isMemberConnected(playerName)
    if not (UnitName and UnitExists) then return true end
    for i = 1, 4 do
        local u = "party" .. i
        if UnitExists(u) then
            local n, sur = UnitName(u)
            if type(n) == "string" and not secret(n) then
                local full = withSurname(n, sur)
                if samePlayerName(playerName, full) or samePlayerName(playerName, n) then
                    if UnitIsConnected then
                        local ok, conn = pcall(UnitIsConnected, u)
                        if ok and not secret(conn) then return conn and true or false end
                    end
                    return true
                end
            end
        end
    end
    return true
end

local function itemDropsFromNpc(itemID, npcID)
    if not itemID or not npcID then return false end
    local map = itemNpcCache[itemID]
    if map == nil then
        map = {}
        local drops = dbField("Item", itemID, "npcDrops")
        if type(drops) == "table" then
            for _, id in ipairs(drops) do
                if type(id) == "number" then map[id] = true end
            end
        end
        itemNpcCache[itemID] = map
    end
    return map[npcID] == true
end

-- An item a loot roll decided is not on the corpse for anyone to forget: whoever won it has it (a quest item that
-- drops for each player separately never rolls). True when a roll started at or after `since` (a few seconds of
-- slack: the roll can start just before the death is noticed).
local function handledSince(itemID, since)
    local t = handledAt[itemID]
    return t ~= nil and t >= (since or 0) - 5
end

local function isGuaranteedDrop(itemID, npcID, req, fromBossEvent, confirmedDropped, inInstance)
    local rate = ns.DropRate and ns.DropRate(itemID, npcID)
    if type(rate) == "number" then
        return rate >= MIN_DROP_RATE, rate
    end
    if confirmedDropped then
        return true, 100
    end
    -- Unknown drop rate: inside instances only on confirmed boss kills with 1-item drops;
    -- in the open world only 1-item drops (and verifySelfEntry still requires CanLootUnit == true).
    if (req or 1) == 1 and (fromBossEvent or not inInstance) then
        return true, nil
    end
    return false, nil
end

local function dropDisplayInfo(itemID, questID)
    local iname, ilink
    if GetItemInfo then
        local ok, n, l = pcall(GetItemInfo, itemID)
        if ok then
            if type(n) == "string" and not secret(n) and n ~= "" then iname = n end
            if type(l) == "string" and not secret(l) and l ~= "" then ilink = l end
        end
    end
    iname = iname or dbField("Item", itemID, "name") or ("#" .. tostring(itemID))
    local title = (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID))
    if secret(title) then title = nil end
    title = title or dbField("Quest", questID, "name") or ("#" .. tostring(questID))
    local icon = (GetItemIcon and GetItemIcon(itemID))
        or (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(itemID))
        or LOOT_ICON
    if secret(icon) then icon = LOOT_ICON end
    return iname, ilink, title, icon
end

local function neededSelfDrops(npcID, fromBossEvent, inInstance)
    if not npcID then return {} end
    if not index then buildIndex() end
    local refs = index.npc[npcID]
    local out = {}
    for _, r in ipairs(refs or {}) do
        if r[3] then
            local o = (C_QuestLog.GetQuestObjectives(r[1]) or {})[r[2]]
            if o and not o.finished and not handledSince(r[3], GetTime()) then
                local seen = observedLootedItems[r[3]] ~= nil
                local ok, rate = isGuaranteedDrop(r[3], npcID, o.numRequired, fromBossEvent, seen, inInstance)
                if ok then
                    local iname, ilink, title, icon = dropDisplayInfo(r[3], r[1])
                    out[#out + 1] = {
                        item = r[3],
                        questID = r[1],
                        objIdx = r[2],
                        rate = rate,
                        at = GetTime(),
                        req = o.numRequired or 1,
                        itemName = iname,
                        itemLink = ilink,
                        title = title,
                        icon = icon,
                    }
                end
            end
        end
    end
    return out
end

local function filterActiveDrops(drops)
    local kept = {}
    for _, d in ipairs(drops or {}) do
        local inLog = not C_QuestLog.GetLogIndexForQuestID or C_QuestLog.GetLogIndexForQuestID(d.questID)
        if inLog then
            local o = (C_QuestLog.GetQuestObjectives(d.questID) or {})[d.objIdx]
            if o and not o.finished and not handledSince(d.item, d.at) then
                local iname, ilink, title, icon = dropDisplayInfo(d.item, d.questID)
                d.itemName, d.itemLink, d.title, d.icon = iname, ilink, title, icon
                kept[#kept + 1] = d
            end
        end
    end
    return kept
end

local function neededPartyDrops(npcID, fromBossEvent)
    if not npcID then return {} end
    local out = {}
    for questID, players in pairs(remote) do
        for playerName, objs in pairs(players) do
            if not isMe(playerName) and inGroup(playerName) and isMemberConnected(playerName) then
                for objIdx, po in pairs(objs) do
                    if po.typ == "i" and po.id and po.id > 0 and not done(po) and itemDropsFromNpc(po.id, npcID) then
                        local seen = observedLootedItems[po.id] ~= nil
                        local ok, rate = isGuaranteedDrop(po.id, npcID, po.req, fromBossEvent, seen, true)
                        if ok then
                            out[#out + 1] = {
                                player = playerName,
                                questID = questID,
                                objIdx = objIdx,
                                itemID = po.id,
                                startFul = po.ful or 0,
                                rate = rate,
                                needsProof = (rate == nil),
                                looted = false,
                            }
                        end
                    end
                end
            end
        end
    end
    return out
end

function inspectSeenUnit(unit)
    if not unit or secret(unit) or not UnitExists(unit) then return nil end
    local guid = UnitGUID(unit)
    local npcID = guidNpcId(guid)
    if not npcID then return nil end
    local uname = UnitName(unit)
    if secret(uname) or type(uname) ~= "string" then uname = nil end
    local cls = UnitClassification and UnitClassification(unit)
    if secret(cls) then cls = nil end
    -- The same mob seen again (mouseover, target, its plate): its record is brought up to date, not made anew.
    local rec = seenByGuid[guid]
    if rec then
        rec.at = GetTime()
        if cls == "worldboss" then rec.isBoss = true end
        if uname and rec.name ~= uname then
            rec.name = uname
            rec.ln = normName(uname)
        end
        seenByNpc[npcID] = rec
        if rec.ln then seenByName[rec.ln] = rec end
        return rec
    end
    rec = {
        guid = guid,
        npcID = npcID,
        name = uname or dbField("Npc", npcID, "name"),
        at = GetTime(),
        isBoss = (cls == "worldboss"),
    }
    seenByGuid[guid] = rec
    seenByNpc[npcID] = rec
    if rec.name then
        rec.ln = normName(rec.name)
        if rec.ln then seenByName[rec.ln] = rec end
    end
    return rec
end

local function resolveBossByName(encName)
    local ln = normName(encName)
    if not ln then return nil, nil, nil end
    local seen = seenByName[ln]
    if seen and (GetTime() - seen.at <= SEEN_UNIT_TTL) then
        return seen.guid, seen.npcID, seen.name
    end
    if ns.EasyTankRoutes and GetInstanceInfo then
        local ok, _, _, _, _, _, _, _, instID = pcall(GetInstanceInfo)
        local route = ok and instID and ns.EasyTankRoutes[instID]
        if type(route) == "table" then
            local function matchStep(st)
                if st and st.npcID and normName(st.name) == ln then return st.npcID, st.name end
                return nil
            end
            for _, st in ipairs(route.steps or {}) do
                local id, nm = matchStep(st)
                if id then return seenByNpc[id] and seenByNpc[id].guid or nil, id, nm end
            end
            for _, br in ipairs(route.branches or {}) do
                local id, nm = matchStep(br)
                if id then return seenByNpc[id] and seenByNpc[id].guid or nil, id, nm end
            end
            for _, w in ipairs(route.wings or {}) do
                for _, st in ipairs(w.steps or {}) do
                    local id, nm = matchStep(st)
                    if id then return seenByNpc[id] and seenByNpc[id].guid or nil, id, nm end
                end
                for _, br in ipairs(w.branches or {}) do
                    local id, nm = matchStep(br)
                    if id then return seenByNpc[id] and seenByNpc[id].guid or nil, id, nm end
                end
            end
        end
    end
    if not index then buildIndex() end
    for npcID in pairs(index.npc) do
        local nm = dbField("Npc", npcID, "name")
        if nm and normName(nm) == ln then
            return seenByNpc[npcID] and seenByNpc[npcID].guid or nil, npcID, nm
        end
    end
    for _, players in pairs(remote) do
        for _, objs in pairs(players) do
            for _, po in pairs(objs) do
                if po.typ == "i" and po.id and po.id > 0 then
                    local drops = dbField("Item", po.id, "npcDrops")
                    if type(drops) == "table" then
                        for _, npcID in ipairs(drops) do
                            local nm = dbField("Npc", npcID, "name")
                            if nm and normName(nm) == ln then
                                return seenByNpc[npcID] and seenByNpc[npcID].guid or nil, npcID, nm
                            end
                        end
                    end
                end
            end
        end
    end
    return nil, nil, nil
end

function activeSelfEntries()
    local list = {}
    local now = GetTime()
    for key, e in pairs(pendingSelf) do
        e.drops = filterActiveDrops(e.drops)
        if #e.drops == 0 or (e.expiresAt and now >= e.expiresAt) or (e.guid and lootDone[e.guid]) then
            pendingSelf[key] = nil
        elseif not e.dismissed and not dismissedKeys[key] and e.verified then
            list[#list + 1] = e
        end
    end
    table.sort(list, function(a, b) return (a.diedAt or 0) > (b.diedAt or 0) end)
    return list
end

function pushVisualUpdate()
    local active = activeSelfEntries()
    if ns.QT_UpdateLootReminder then pcall(ns.QT_UpdateLootReminder, active) end
    if lootVisualRefresh then pcall(lootVisualRefresh) end
    if ns.EasyTank and ns.EasyTank.RefreshAll then pcall(ns.EasyTank.RefreshAll, false) end
end

function stopPollIfIdle()
    if pollTicker and not next(pendingSelf) then
        pollTicker:Cancel()
        pollTicker = nil
    end
end

local function ensurePollTicker()
    if pollTicker or not (C_Timer and C_Timer.NewTicker) or not next(pendingSelf) then return end
    pollTicker = C_Timer.NewTicker(LOOT_POLL_EVERY, function()
        if not next(pendingSelf) then
            stopPollIfIdle()
            return
        end
        local changedAny = false
        local now = GetTime()
        for key, e in pairs(pendingSelf) do
            local prevCount = #e.drops
            e.drops = filterActiveDrops(e.drops)
            if #e.drops == 0 or now >= (e.expiresAt or 0) then
                pendingSelf[key] = nil
                changedAny = true
            elseif e.guid then
                local can = canPlayerLootGuid(e.guid)
                if can == false then
                    lootDone[e.guid] = true
                    pendingSelf[key] = nil
                    changedAny = true
                elseif #e.drops ~= prevCount then
                    changedAny = true
                end
            elseif #e.drops ~= prevCount then
                changedAny = true
            end
        end
        if changedAny then pushVisualUpdate() end
        stopPollIfIdle()
    end)
end

local function verifySelfEntry(key, tries)
    local e = pendingSelf[key]
    if not e then return end
    e.drops = filterActiveDrops(e.drops)
    if #e.drops == 0 or (e.guid and lootDone[e.guid]) or dismissedKeys[key] then
        pendingSelf[key] = nil
        pushVisualUpdate()
        stopPollIfIdle()
        return
    end
    if e.guid and CanLootUnit then
        local can = canPlayerLootGuid(e.guid)
        if can == nil then
            if tries < 4 then
                C_Timer.After(1.5, function() verifySelfEntry(key, tries + 1) end)
            else
                pendingSelf[key] = nil
                stopPollIfIdle()
            end
            return
        end
        if can == false then
            lootDone[e.guid] = true
            pendingSelf[key] = nil
            pushVisualUpdate()
            stopPollIfIdle()
            return
        end
    elseif e.subtle or not e.guid then
        -- Open world requires CanLootUnit confirmation; guidless dungeon bosses require a >=95% DB rate.
        local hasRate = false
        if not e.subtle then
            for _, d in ipairs(e.drops) do
                if type(d.rate) == "number" and d.rate >= MIN_DROP_RATE then
                    hasRate = true
                    break
                end
            end
        end
        if not hasRate then
            pendingSelf[key] = nil
            stopPollIfIdle()
            return
        end
    end
    if e.subtle and not e.notified then
        local now = GetTime()
        local readyAt = (e.diedAt or now) + LOOT_DELAY_OPEN
        if now < readyAt or openWorldBusy(now) then
            if now - (e.diedAt or now) >= OPEN_WAIT_MAX then
                pendingSelf[key] = nil
                stopPollIfIdle()
            else
                C_Timer.After(math.max(OPEN_RECHECK, readyAt - now), function() verifySelfEntry(key, 1) end)
            end
            return
        end
        -- The same item was already shown a moment ago (farming several mobs): do not show it again.
        for i = #e.drops, 1, -1 do
            local t = openShownAt[e.drops[i].item]
            if t and now - t < OPEN_ITEM_COOLDOWN then table.remove(e.drops, i) end
        end
        if #e.drops == 0 then
            pendingSelf[key] = nil
            stopPollIfIdle()
            return
        end
        for _, d in ipairs(e.drops) do openShownAt[d.item] = now end
        e.expiresAt = now + LOOT_EXPIRE_OPEN
    end
    e.verified = true
    if not e.notified then
        e.notified = true
        if not e.subtle then
            local first = e.drops[1]
            local L = ns.L
            -- The boss is a link: a click shows where it is (see the SetItemRef hook below).
            local boss = e.name or "?"
            if e.npcID then boss = ("|cff33ccff|Hqtpboss:%d|h[%s]|h|r"):format(e.npcID, boss) end
            DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99Quest Tracker Pro|r: "
                .. L.QP_LOOT_REMIND_TITLE:format(first.itemName or "?") .. " — "
                .. L.QP_LOOT_REMIND_FROM:format(boss, first.title or "?"))
            if PlaySound then pcall(PlaySound, 8959, "Master") end
        end
    end
    ensurePollTicker()
    pushVisualUpdate()
end

local function recordSelfWatch(guid, npcID, name, fromBossEvent, openBoss)
    if not lootReminderOn() or not npcID then return end
    if guid and lootDone[guid] then return end
    local inInst = isLootInstance()
    if not inInst and not (guid and openBoss) then return end
    local key = guid or ("npc:" .. tostring(npcID))
    if dismissedKeys[key] then return end
    if pendingSelf[key] then
        if fromBossEvent then pendingSelf[key].fromBossEvent = true end
        return
    end
    if not inInst then
        -- Seeing the same corpse again later (after a fight, on retarget) must not start a new reminder.
        if openWatched[guid] then return end
        openWatched[guid] = true
    end
    if guid and pendingSelf["npc:" .. tostring(npcID)] then
        local old = pendingSelf["npc:" .. tostring(npcID)]
        pendingSelf["npc:" .. tostring(npcID)] = nil
        old.key, old.guid = guid, guid
        pendingSelf[guid] = old
        verifySelfEntry(guid, 1)
        return
    end
    local drops = neededSelfDrops(npcID, fromBossEvent, inInst)
    if #drops == 0 then return end
    local delay = inInst and LOOT_DELAY_INST or LOOT_DELAY_OPEN
    -- Open world: the real life starts when the card is shown (verifySelfEntry); until then it may wait.
    local expire = inInst and LOOT_EXPIRE_INST or (OPEN_WAIT_MAX + LOOT_EXPIRE_OPEN)
    pendingSelf[key] = {
        key = key,
        guid = guid,
        npcID = npcID,
        name = name or dbField("Npc", npcID, "name") or "?",
        drops = drops,
        subtle = not inInst,
        fromBossEvent = fromBossEvent and true or false,
        diedAt = GetTime(),
        expiresAt = GetTime() + expire,
        verified = false,
        notified = false,
        dismissed = false,
    }
    C_Timer.After(delay, function() verifySelfEntry(key, 1) end)
end

local function partyChatChannel()
    if not isPartyDungeon() then return nil end
    if LE_PARTY_CATEGORY_INSTANCE and IsInGroup and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
        return "INSTANCE_CHAT"
    end
    return "PARTY"
end

local function chatLocked()
    return C_ChatInfo and C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() and true or false
end

local function peerJitterSeconds()
    local me = UnitName and UnitName("player") or ""
    if type(me) ~= "string" or secret(me) or me == "" then return 0.5 end
    return 0.2 + (hash(me) % 8) * 0.25
end

local function sendPartyClaim(npcID, itemID, channel)
    local send = C_ChatInfo and C_ChatInfo.SendAddonMessage or SendAddonMessage
    if not send or not channel then return end
    pcall(send, COMM_LOOT_PREFIX, ("C:%d:%d"):format(npcID or 0, itemID or 0), channel)
end

local function partyClaimKey(npcID, itemID)
    return tostring(npcID or 0) .. ":" .. tostring(itemID or 0)
end

onLootAddonClaim = function(text, sender)
    if type(text) ~= "string" or not sender or isMe(sender) or not inGroup(sender) then return end
    local npcID, itemID = text:match("^C:(%d+):(%d+)$")
    if npcID and itemID then
        partyClaims[npcID .. ":" .. itemID] = GetTime()
    end
end

local function checkPartyReminder(key)
    local entry = pendingParty[key]
    if not entry then return end
    if not lootPartyOn() then
        pendingParty[key] = nil
        return
    end
    local now = GetTime()
    if now - entry.diedAt > PARTY_LOCKDOWN_MAX then
        pendingParty[key] = nil
        return
    end
    if chatLocked() then
        C_Timer.After(2, function() checkPartyReminder(key) end)
        return
    end
    local channel = partyChatChannel()
    if not channel then
        pendingParty[key] = nil
        return
    end
    local byItem, itemOrder = {}, {}
    for _, c in ipairs(entry.candidates) do
        if not c.looted and not handledSince(c.itemID, entry.diedAt)
            and inGroup(c.player) and isMemberConnected(c.player) then
            local pMap = remote[c.questID]
            local objs = pMap and pMap[c.player]
            local po = objs and objs[c.objIdx]
            if po and not done(po) and (po.ful or 0) <= c.startFul then
                local confirmed = (not c.needsProof) or (observedLootedItems[c.itemID] ~= nil)
                if confirmed then
                    local ckey = partyClaimKey(entry.npcID, c.itemID)
                    local recentClaim = partyClaims[ckey] and (now - partyClaims[ckey] < 90)
                    local recentChat = partyChatAnnounced[ckey] and (now - partyChatAnnounced[ckey] < 90)
                    if not recentClaim and not recentChat then
                        if not byItem[c.itemID] then
                            byItem[c.itemID] = { itemID = c.itemID, questID = c.questID, players = {}, seen = {} }
                            itemOrder[#itemOrder + 1] = c.itemID
                        end
                        local display = short(c.player)
                        if not byItem[c.itemID].seen[display] then
                            byItem[c.itemID].seen[display] = true
                            table.insert(byItem[c.itemID].players, display)
                        end
                    end
                end
            end
        end
    end
    pendingParty[key] = nil
    local sendChat = SendChatMessage or (C_ChatInfo and C_ChatInfo.SendChatMessage)
    if not sendChat then return end
    for _, itemID in ipairs(itemOrder) do
        local g = byItem[itemID]
        if #g.players > 0 then
            table.sort(g.players)
            local ckey = partyClaimKey(entry.npcID, itemID)
            partyClaims[ckey] = now
            partyChatAnnounced[ckey] = now
            sendPartyClaim(entry.npcID, itemID, channel)
            local iname, ilink = dropDisplayInfo(itemID, g.questID)
            local itemText = ilink or ("[" .. iname .. "]")
            local msg = ns.L.QP_LOOT_PARTY_CHAT:format(table.concat(g.players, ", "), itemText, entry.bossName or "?")
            pcall(sendChat, msg, channel)
        end
    end
end

local function recordPartyWatch(guid, npcID, bossName, fromBossEvent)
    if not lootPartyOn() or not npcID then return end
    local key = guid or ("npc:" .. tostring(npcID))
    if pendingParty[key] then return end
    if guid and pendingParty["npc:" .. tostring(npcID)] then return end
    local cands = neededPartyDrops(npcID, fromBossEvent)
    if #cands == 0 then return end
    pendingParty[key] = {
        key = key,
        guid = guid,
        npcID = npcID,
        bossName = bossName or dbField("Npc", npcID, "name") or "?",
        diedAt = GetTime(),
        candidates = cands,
    }
    C_Timer.After(PARTY_REMIND_DELAY + peerJitterSeconds(), function()
        checkPartyReminder(key)
    end)
end

local function isRecentBossName(name)
    if not (recentBossKill and name) then return false end
    if GetTime() - recentBossKill.at > 5 then return false end
    return normName(name) == normName(recentBossKill.name)
end

local function onMobDied(guid, npcID, name, fromBossEvent, openBoss)
    if not npcID then return end
    if not fromBossEvent and isRecentBossName(name) then fromBossEvent = true end
    recordSelfWatch(guid, npcID, name, fromBossEvent, openBoss)
    recordPartyWatch(guid, npcID, name, fromBossEvent)
end

function watchDeath(unit, fromBossEvent)
    if not lootReminderOn() and not lootPartyOn() then return end
    if not unit or secret(unit) or not UnitExists(unit) then return end
    local dead = UnitIsDead(unit)
    if secret(dead) or not dead then return end
    local rec = inspectSeenUnit(unit)
    local guid = rec and rec.guid or UnitGUID(unit)
    if not guid or secret(guid) then return end
    local npcID = (rec and rec.npcID) or guidNpcId(guid)
    if not npcID then return end
    local name = (rec and rec.name) or UnitName(unit)
    if name and secret(name) then name = nil end
    local bossFlag = fromBossEvent or (rec and rec.isBoss) or isRecentBossName(name)
    local openBoss = not isLootInstance() and isOpenWorldBoss(unit, npcID)
    onMobDied(guid, npcID, name, bossFlag, openBoss)
end

onLootProgressUpdate = function()
    local now = GetTime()
    for _, entry in pairs(pendingParty) do
        for _, c in ipairs(entry.candidates) do
            if not c.looted then
                local pMap = remote[c.questID]
                local po = pMap and pMap[c.player] and pMap[c.player][c.objIdx]
                if po and (done(po) or (po.ful or 0) > c.startFul) then
                    c.looted = true
                end
            end
        end
    end
    if next(pendingSelf) then
        local changedAny = false
        for key, e in pairs(pendingSelf) do
            local prev = #e.drops
            e.drops = filterActiveDrops(e.drops)
            if #e.drops == 0 or (e.expiresAt and now >= e.expiresAt) then
                pendingSelf[key] = nil
                changedAny = true
            elseif #e.drops ~= prev then
                changedAny = true
            end
        end
        if changedAny then
            pushVisualUpdate()
            stopPollIfIdle()
        end
    end
end

function onLootOpened()
    wipe(openedLootGuids)
    if not (GetNumLootItems and GetLootSourceInfo) then return end
    for slot = 1, GetNumLootItems() do
        local guid = GetLootSourceInfo(slot)
        if guid and not secret(guid) then
            openedLootGuids[guid] = true
            local link = GetLootSlotLink and GetLootSlotLink(slot)
            local itemID = type(link) == "string" and not secret(link) and tonumber(link:match("item:(%d+)"))
            if itemID then
                observedLootedItems[itemID] = GetTime()
            end
        end
    end
end

function verifyOpenedCorpses()
    local toCheck = {}
    local openedNpc = {}
    for guid in pairs(openedLootGuids) do
        toCheck[guid] = true
        local nid = guidNpcId(guid)
        if nid then openedNpc[nid] = guid end
    end
    wipe(openedLootGuids)
    for key, e in pairs(pendingSelf) do
        if not e.guid and e.npcID and openedNpc[e.npcID] then
            local guid = openedNpc[e.npcID]
            pendingSelf[key] = nil
            e.key, e.guid = guid, guid
            pendingSelf[guid] = e
        end
    end
    for key, e in pairs(pendingSelf) do
        if e.guid and (toCheck[e.guid] or not next(toCheck)) then
            verifySelfEntry(key, 1)
        end
    end
    pushVisualUpdate()
end

function onChatLoot(msg, arg2, _, _, arg5, _, _, _, _, _, _, arg12)
    if type(msg) ~= "string" or secret(msg) then return end
    local itemID = tonumber(msg:match("|Hitem:(%d+):"))
    if not itemID then return end
    observedLootedItems[itemID] = GetTime()
    local looter
    if type(arg5) == "string" and not secret(arg5) and arg5 ~= "" then
        looter = arg5
    elseif type(arg2) == "string" and not secret(arg2) and arg2 ~= "" then
        looter = arg2
    end
    local selfLoot = (looter and isMe(looter))
        or (arg12 and not secret(arg12) and UnitGUID and arg12 == UnitGUID("player"))
    if selfLoot then
        local changedAny = false
        for key, e in pairs(pendingSelf) do
            for i = #e.drops, 1, -1 do
                if e.drops[i].item == itemID then
                    if (e.drops[i].req or 1) <= 1 then
                        table.remove(e.drops, i)
                        changedAny = true
                    end
                end
            end
            if #e.drops == 0 then
                if e.guid then lootDone[e.guid] = true end
                pendingSelf[key] = nil
                changedAny = true
            end
        end
        if changedAny then
            pushVisualUpdate()
            stopPollIfIdle()
        end
    end
    for _, entry in pairs(pendingParty) do
        for _, c in ipairs(entry.candidates) do
            if not c.looted and c.itemID == itemID then
                if looter and samePlayerName(c.player, looter) then
                    c.looted = true
                elseif not looter and msg:find(short(c.player), 1, true) then
                    c.looted = true
                end
            end
        end
    end
end

-- A loot roll started for an item: the roll decides who gets it, so it is never "left on the corpse".
function onLootRollStart(rollID)
    if not rollID or secret(rollID) then return end
    local link = GetLootRollItemLink and GetLootRollItemLink(rollID)
    local itemID = type(link) == "string" and not secret(link) and tonumber(link:match("item:(%d+)"))
    if not itemID then return end
    handledAt[itemID] = GetTime()
    pushVisualUpdate()
end

function onPartyChatMsg(msg)
    if type(msg) ~= "string" or secret(msg) then return end
    if msg:sub(1, 4) ~= "QTP:" then return end
    local itemID = tonumber(msg:match("|Hitem:(%d+):"))
    if itemID then
        for _, entry in pairs(pendingParty) do
            for _, c in ipairs(entry.candidates) do
                if c.itemID == itemID then
                    partyChatAnnounced[partyClaimKey(entry.npcID, itemID)] = GetTime()
                end
            end
        end
    end
end

function scanVisibleUnits(fromBossEvent)
    watchDeath("target", fromBossEvent)
    watchDeath("mouseover", fromBossEvent)
    watchDeath("softinteract", fromBossEvent)
    if C_NamePlate and C_NamePlate.GetNamePlates then
        for _, plate in ipairs(C_NamePlate.GetNamePlates() or {}) do
            if plate and not (plate.IsForbidden and plate:IsForbidden()) then
                local u = plate.namePlateUnitToken or (plate.UnitFrame and plate.UnitFrame.unit)
                    or (plate.unitFrame and plate.unitFrame.unit)
                if u and not secret(u) then watchDeath(u, fromBossEvent) end
            end
        end
    end
end

function onBossKill(encName)
    if not isLootInstance() then return end
    if secret(encName) or type(encName) ~= "string" or encName == "" then encName = nil end
    if encName then
        recentBossKill = { name = encName, at = GetTime() }
        local guid, npcID, resolvedName = resolveBossByName(encName)
        if npcID then
            onMobDied(guid, npcID, resolvedName or encName, true)
        end
    end
    scanVisibleUnits(true)
    if C_Timer and C_Timer.After then
        C_Timer.After(0.5, function()
            if encName then
                local guid, npcID, resolvedName = resolveBossByName(encName)
                if npcID then onMobDied(guid, npcID, resolvedName or encName, true) end
            end
            scanVisibleUnits(true)
        end)
    end
end

function shouldMarkCorpse(guid, unit)
    if not lootReminderOn() then return nil end
    if not guid or secret(guid) or lootDone[guid] then return nil end
    local e = pendingSelf[guid]
    if e then
        e.drops = filterActiveDrops(e.drops)
        if #e.drops > 0 and not e.dismissed and not dismissedKeys[guid] then
            return e.drops[1], e
        end
        return nil
    end
    if unit and not secret(unit) and UnitExists and UnitExists(unit) then
        local dead = UnitIsDead(unit)
        if secret(dead) or not dead then return nil end
        local npcID = guidNpcId(guid)
        if not npcID then return nil end
        local inInst = isLootInstance()
        if not inInst and not isOpenWorldBoss(unit, npcID) then return nil end
        local drops = neededSelfDrops(npcID, false, inInst)
        if #drops > 0 and canPlayerLootGuid(guid) == true then
            return drops[1], { subtle = not inInst }
        end
    end
    return nil
end
end -- (helpers scope: their own locals stay in here; the names above are what the events below use)

local function bossAlert(npcID, name)
    if not lootReminderOn() or not isLootInstance() then return nil end
    local lname = normName(name)
    for _, e in ipairs(activeSelfEntries()) do
        if not e.subtle and ((npcID and e.npcID == npcID) or (lname and normName(e.name) == lname)) then
            return e.drops, e
        end
    end
    return nil
end

local function dismissReminder(key)
    if not key then return end
    dismissedKeys[key] = true
    local e = pendingSelf[key]
    if e then
        e.dismissed = true
        pendingSelf[key] = nil
    end
    pushVisualUpdate()
    stopPollIfIdle()
end

local function resetLootWatch()
    wipe(pendingSelf)
    wipe(pendingParty)
    wipe(lootDone)
    wipe(dismissedKeys)
    wipe(seenByGuid)
    wipe(seenByName)
    wipe(seenByNpc)
    wipe(observedLootedItems)
    wipe(handledAt)
    wipe(partyClaims)
    wipe(partyChatAnnounced)
    wipe(openedLootGuids)
    wipe(openShownAt)
    wipe(openWatched)
    combatEndedAt, lootActivityAt, lootWindowOpen = -1000, -1000, false
    recentBossKill = nil
    stopPollIfIdle()
    pushVisualUpdate()
end

ns.LootReminder = {
    Entries = activeSelfEntries,
    Dismiss = dismissReminder,
    ShouldMarkCorpse = shouldMarkCorpse,
    BossAlert = bossAlert,
    RegisterVisualRefresh = function(fn) lootVisualRefresh = fn end,
    Reset = resetLootWatch,
}

local lootEvents = CreateFrame("Frame")
lootEvents:RegisterEvent("UNIT_HEALTH")
lootEvents:RegisterEvent("NAME_PLATE_UNIT_ADDED")
lootEvents:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
lootEvents:RegisterEvent("PLAYER_TARGET_CHANGED")
lootEvents:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
lootEvents:RegisterEvent("LOOT_OPENED")
lootEvents:RegisterEvent("LOOT_CLOSED")
lootEvents:RegisterEvent("CHAT_MSG_LOOT")
lootEvents:RegisterEvent("PLAYER_ENTERING_WORLD")
lootEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
lootEvents:RegisterEvent("PLAYER_REGEN_DISABLED")
-- Chat link of the reminder ("|Hqtpboss:npcID|h"): a click shows the boss on the Dungeon Map / the world map.
if hooksecurefunc then
    pcall(hooksecurefunc, "SetItemRef", function(link)
        local id = type(link) == "string" and not secret(link) and link:match("^qtpboss:(%d+)")
        if not id then return end
        local npcID = tonumber(id)
        if ns.QT_ShowBoss then pcall(ns.QT_ShowBoss, npcID, dbField("Npc", npcID, "name")) end
    end)
end
pcall(lootEvents.RegisterEvent, lootEvents, "START_LOOT_ROLL")
pcall(lootEvents.RegisterEvent, lootEvents, "BOSS_KILL")
pcall(lootEvents.RegisterEvent, lootEvents, "ENCOUNTER_END")
pcall(lootEvents.RegisterEvent, lootEvents, "PLAYER_SOFT_INTERACT_CHANGED")
pcall(lootEvents.RegisterEvent, lootEvents, "CHAT_MSG_PARTY")
pcall(lootEvents.RegisterEvent, lootEvents, "CHAT_MSG_PARTY_LEADER")
pcall(lootEvents.RegisterEvent, lootEvents, "CHAT_MSG_INSTANCE_CHAT")
pcall(lootEvents.RegisterEvent, lootEvents, "CHAT_MSG_INSTANCE_CHAT_LEADER")
-- UNIT_HEALTH comes many times a second in a group fight, mostly for the player, party, raid and their pets: none
-- of those is a mob to loot. Each token is judged once.
local mobTokenCache = {}
local function mobToken(unit)
    if type(unit) ~= "string" or secret(unit) then return false end
    local ok = mobTokenCache[unit]
    if ok == nil then
        ok = not (unit == "player" or unit == "pet" or unit == "vehicle" or unit:find("^party") or unit:find("^raid"))
        mobTokenCache[unit] = ok
    end
    return ok
end
lootEvents:SetScript("OnEvent", function(self, event, ...)
    local perf = ns.Perf
    if perf and perf.on() then return perf.run("loot:" .. event, self.handle, self, event, ...) end
    return self.handle(self, event, ...)
end)
function lootEvents.handle(_, event, arg1, arg2, arg3, arg4, arg5, arg6, arg7, arg8, arg9, arg10, arg11, arg12)
    if event == "UNIT_HEALTH" then
        if mobToken(arg1) then watchDeath(arg1, false) end
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        if isLootInstance() then inspectSeenUnit(arg1) end
        watchDeath(arg1, false)
        if arg1 == "softinteract" and lootVisualRefresh then pcall(lootVisualRefresh) end
    elseif event == "NAME_PLATE_UNIT_REMOVED" then
        watchDeath(arg1, false)
        if arg1 == "softinteract" and lootVisualRefresh then pcall(lootVisualRefresh) end
    elseif event == "PLAYER_TARGET_CHANGED" then
        if isLootInstance() then inspectSeenUnit("target") end
        watchDeath("target", false)
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        if isLootInstance() then inspectSeenUnit("mouseover") end
        watchDeath("mouseover", false)
    elseif event == "PLAYER_SOFT_INTERACT_CHANGED" then
        if isLootInstance() then inspectSeenUnit("softinteract") end
        watchDeath("softinteract", false)
        if lootVisualRefresh then pcall(lootVisualRefresh) end
    elseif event == "BOSS_KILL" then
        onBossKill(arg2)
    elseif event == "ENCOUNTER_END" then
        if not secret(arg5) and tonumber(arg5) == 1 then
            onBossKill(arg2)
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
        combatEndedAt = GetTime()
        scanVisibleUnits(false)
    elseif event == "PLAYER_REGEN_DISABLED" then
        -- A new fight: an open-world card already shown has had its moment, take it away.
        local changedAny = false
        for key, e in pairs(pendingSelf) do
            if e.subtle and e.notified then
                pendingSelf[key] = nil
                changedAny = true
            end
        end
        if changedAny then
            pushVisualUpdate()
            stopPollIfIdle()
        end
    elseif event == "LOOT_OPENED" then
        lootWindowOpen = true
        lootActivityAt = GetTime()
        onLootOpened()
    elseif event == "LOOT_CLOSED" then
        lootWindowOpen = false
        lootActivityAt = GetTime()
        if C_Timer and C_Timer.After then
            C_Timer.After(0.25, verifyOpenedCorpses)
        else
            verifyOpenedCorpses()
        end
    elseif event == "START_LOOT_ROLL" then
        onLootRollStart(arg1)
    elseif event == "CHAT_MSG_LOOT" then
        onChatLoot(arg1, arg2, arg3, arg4, arg5, arg6, arg7, arg8, arg9, arg10, arg11, arg12)
    elseif event == "CHAT_MSG_PARTY" or event == "CHAT_MSG_PARTY_LEADER"
        or event == "CHAT_MSG_INSTANCE_CHAT" or event == "CHAT_MSG_INSTANCE_CHAT_LEADER" then
        onPartyChatMsg(arg1)
    elseif event == "PLAYER_ENTERING_WORLD" then
        resetLootWatch()
    end
end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local pendingLog = false
local function logChanged()
    if pendingLog then return end
    pendingLog = true
    C_Timer.After(0.5, function()
        pendingLog = false
        index = nil
        broadcastChanges()
        refreshPlateIcons()
        if onLootProgressUpdate then onLootProgressUpdate() end
    end)
end

local wasInGroup, members = false, 0
local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("CHAT_MSG_ADDON")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("QUEST_LOG_UPDATE")
events:SetScript("OnEvent", function(_, event, arg1, ...)
    if event == "ADDON_LOADED" then
        if arg1 == "Plater" then
            hookPlater()
            refreshPlater()
        end
    elseif event == "CHAT_MSG_ADDON" then
        onMessage(arg1, ...)
    elseif event == "PLAYER_LOGIN" then
        if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
            C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
            C_ChatInfo.RegisterAddonMessagePrefix(VIS_PREFIX)
            C_ChatInfo.RegisterAddonMessagePrefix(COMM_LOOT_PREFIX)
        end
        last = readLog()
        hookTooltips()
        hookPlater()
        wasInGroup, members = IsInGroup(), GetNumGroupMembers()
        if wasInGroup then C_Timer.After(3, requestLogs) end
        C_Timer.After(8, ns.WarmDropRates)
    elseif event == "GROUP_ROSTER_UPDATE" then
        local inGroupNow, n = IsInGroup(), GetNumGroupMembers()
        if not inGroupNow then
            if next(remote) then P.Reset() end
        else
            prune()
            -- Joined a group, or someone joined ours: ask for the quest logs (they answer with theirs).
            if not wasInGroup or n > members then C_Timer.After(1, requestLogs) end
        end
        wasInGroup, members = inGroupNow, n
    elseif event == "QUEST_LOG_UPDATE" then
        questTitlesDirty = true
        logChanged()
    end
end)
