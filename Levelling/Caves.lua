-- Quest Tracker Pro: caves and mines (and other rooms under the ground, and a mesa's top reached by lift: Thunder
-- Bluff), from Data/CavesData.lua (tools/navgen/caves.py,
-- read from the game's own files): a place inside one is reached through its entrance, not over the hill above it.
-- Walk.lua uses them as it uses the cities inside a mountain (Ironforge, Undercity): the walk goes to the entrance,
-- then in.
--
-- A cave is its indoor rooms (turned rectangles) and its entrances (walkable points outside). Whether a quest place
-- is inside: in one of the rooms (2D: the database has no heights). Whether the player is inside: in a room AND
-- the game says indoors, or did since the player came into the rooms (the generator keeps only rooms flagged
-- indoors; on the hill above a cave the game says outdoors).
--
-- Cost: the data is read once, on first use, into 512-yard buckets; a lookup is a few table reads and point-in-
-- rectangle tests. Track() runs on the arrow's tick only while it has a target.
local _, ns = ...

local Caves = {}
ns.Caves = Caves

local BUCKET = 512
local PAD = 3          -- yards round each room
local floor, cos, sin = math.floor, math.cos, math.sin

local buckets          -- "cont:bx:by" -> { cave, ... }
local entered          -- the cave the player went into through an entrance (until they leave its rooms)

local function bkey(cont, x, y)
    return cont .. ":" .. floor(x / BUCKET) .. ":" .. floor(y / BUCKET)
end

local function build()
    buckets = {}
    local data = ns.CavesData
    if type(data) ~= "table" then return end
    local id = 0
    for cont, list in pairs(data) do
        for _, raw in ipairs(list) do
            id = id + 1
            local c = { id = id, cont = cont, x0 = raw[1], y0 = raw[2], x1 = raw[3], y1 = raw[4], area = raw[5],
                rooms = {}, entrances = {}, open = raw.open or nil, extra = raw.extra or 0 }
            local r = raw.rects or {}
            -- (a mesa's top is its own cells: no pad, its lifts' bottoms stand right at its edge)
            local pad = raw.open and 0 or PAD
            for i = 1, #r - 4, 5 do
                local a = r[i + 4]
                c.rooms[#c.rooms + 1] = { x = r[i], y = r[i + 1], hx = r[i + 2] + pad, hy = r[i + 3] + pad,
                    c = cos(a), s = sin(a) }
            end
            local e, tops = raw.e or {}, raw.tops or {}
            c.lift = raw.lift
            for i = 1, #e - 1, 2 do
                local x, y = e[i], e[i + 1]
                -- (a lift: its bottom is the way in, its top where the ride ends)
                local top = tops[i] and { x = tops[i], y = tops[i + 1] } or nil
                c.entrances[#c.entrances + 1] = { cont = cont, x = x, y = y,
                    k = cont .. ":" .. floor(x / 4 + 0.5) .. ":" .. floor(y / 4 + 0.5), cave = c, top = top }
            end
            if #c.rooms > 0 and #c.entrances > 0 then
                for bx = floor(c.x0 / BUCKET), floor(c.x1 / BUCKET) do
                    for by = floor(c.y0 / BUCKET), floor(c.y1 / BUCKET) do
                        local k = cont .. ":" .. bx .. ":" .. by
                        local b = buckets[k]
                        if not b then
                            b = {}
                            buckets[k] = b
                        end
                        b[#b + 1] = c
                    end
                end
            end
        end
    end
end

local LIFT_FOOT = 25   -- yards from a lift's bottom: below, not on the mesa (the tops are ~40 yd off)
local function inRooms(c, x, y)
    if x < c.x0 or x > c.x1 or y < c.y0 or y > c.y1 then return false end
    if c.open then
        for _, e in ipairs(c.entrances) do
            if (e.x - x) ^ 2 + (e.y - y) ^ 2 <= LIFT_FOOT * LIFT_FOOT then return false end
        end
    end
    for _, r in ipairs(c.rooms) do
        local dx, dy = x - r.x, y - r.y
        local u, v = dx * r.c + dy * r.s, -dx * r.s + dy * r.c
        if u <= r.hx and u >= -r.hx and v <= r.hy and v >= -r.hy then return true end
    end
    return false
end

-- The cave (or mesa top) a place is in: open ones first when `openFirst`, else closed ones first.
local function find(cont, x, y, openFirst)
    if not (cont and x and y) then return nil end
    if not buckets then build() end
    local b = buckets[bkey(cont, x, y)]
    if not b then return nil end
    local other
    for _, c in ipairs(b) do
        if c.cont == cont and inRooms(c, x, y) then
            if (c.open or false) == openFirst then return c end
            other = other or c
        end
    end
    return other
end

-- The cave a place (cont, x, y) is inside, or nil. A place over a cave under a mesa's top (the Pools of Vision under
-- Spirit Rise): the top - the database has no heights, and far more is done up there than in the cave below.
function Caves.At(cont, x, y)
    return find(cont, x, y, true)
end

-- The entrance of cave c nearest to (x, y): { cont, x, y, k, cave }.
function Caves.Entrance(c, x, y)
    local best, bestD
    for _, e in ipairs(c.entrances) do
        local d = (e.x - x) ^ 2 + (e.y - y) ^ 2
        if not bestD or d < bestD then best, bestD = e, d end
    end
    return best
end

-- The player's place, each arrow tick while it has a target. Going in: the game says indoors while the player is
-- in a cave's rooms (the hill above is outdoors); from then on the player stays in it while in its rooms (a mouth or
-- a big hall can be flagged outdoors). Not ticked for STALE seconds (the arrow off): forgotten.
-- The client hides heights, so "on the hill above" can only be told by the game's indoors flag: a player who stays
-- flagged outdoors for OUT_GRACE seconds is no longer in the cave (a way up the slope, or out of a back exit), even
-- while their place is still over its rooms. (A hall flagged outdoors is crossed well within that.)
local STALE = 2
local OUT_GRACE = 8
local tracked = 0
local outSince, hereX, hereY
function Caves.Track(cont, x, y)
    local now = GetTime and GetTime() or 0
    hereX, hereY = x, y
    if now - tracked > STALE then entered = nil end
    tracked = now
    local indoors = IsIndoors and IsIndoors()
    if entered and not (entered.cont == cont and inRooms(entered, x, y)) then entered = nil end
    if entered then
        if indoors then
            outSince = nil
        else
            outSince = outSince or now
            if now - outSince > OUT_GRACE then entered = nil end
        end
    end
    if not entered then outSince = nil end
    -- (a cave under a mesa's top: the tents up there are indoors too - in it only while indoors)
    if entered and entered.under and not indoors then entered = nil end
    if not entered and indoors then
        local c = find(cont, x, y, false)
        if c and not c.open then
            entered = c
            local top = find(cont, x, y, true)
            c.under = top and top.open and true or nil
        end
    end
end

-- The cave the player is inside, or nil (see the top of the file).
function Caves.PlayerIn(cont, x, y)
    local c = find(cont, x, y, false)
    if not c then return nil end
    -- (a mesa's top: the terrain has one height per place, the place says it - unless indoors in a cave under it)
    if c.open then return c end
    local now = GetTime and GetTime() or 0
    if (entered == c and now - tracked <= STALE) or (IsIndoors and IsIndoors()) then return c end
    -- (over a cave, outdoors: on the mesa above it, if there is one)
    local top = find(cont, x, y, true)
    return top and top.open and top or nil
end

-- Whether (x, y) is where the player was at the last Track (a walk from the player, not between two other places).
function Caves.IsPlayerAt(x, y)
    return hereX ~= nil and GetTime and GetTime() - tracked <= STALE and (x - hereX) ^ 2 + (y - hereY) ^ 2 < 36
end

-- (tests)
Caves._reset = function()
    buckets, entered, tracked, outSince, hereX, hereY = nil, nil, 0, nil, nil, nil
end
