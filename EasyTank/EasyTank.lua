-- Quest Tracker Pro: EasyTank - dummy-proof dungeon tank routes on OpenMap and in a live GPS window.
-- Off by default (QuestTrackerProDB.quests.easyTank; /dm on or Options > Dungeon Map turns it on).
-- Features:
--   * Corridor-following routes, numbered boss order, floor transitions, and optional party quest branches
--   * Automatic kill & instance-copy tracking (ENCOUNTER_END w/ units, BOSS_KILL, target/mouseover/nameplates)
--   * Compact themed EasyTank GPS window inside dungeons (with a live player arrow from EasyTankLocator)
--   * Overlay directly onto OpenMapDungeonView (and Blizzard dungeon maps)
--   * Built-in click-to-edit route editor (/dm edit) with instant Save and Lua Export
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L

local ET = {}
ns.EasyTank = ET

local PIC_W, PIC_H = 1002, 668
local RESET_AFTER = 30 * 60
local DEFAULT_W, DEFAULT_H = 390, 420 -- (the height follows the width once the window is drawn: fitWindow)
local MIN_W, MIN_H = 300, 240
local MAX_W, MAX_H = 900, 900
local atan2 = math.atan2 or math.atan

local function S()
    return ns.InitDB().quests
end

local function isEnabled()
    return S().easyTank == true
end

local function gpsEnabled()
    return isEnabled() and S().easyTankGPS ~= false
end

local function openMapEnabled()
    return isEnabled() and S().easyTankOpenMap ~= false
end

local function isSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) or false
end

local function safeStr(v)
    if isSecret(v) or type(v) ~= "string" then return nil end
    return v
end

local function safeNum(v)
    if isSecret(v) or type(v) ~= "number" or v ~= v then return nil end
    return v
end

local normCache = {}
local function normName(s)
    if type(s) ~= "string" then return "" end
    local n = normCache[s]
    if not n then
        n = (s:lower():gsub("^the ", ""):gsub("[%p%c%s]", ""))
        normCache[s] = n
    end
    return n
end

-- SetBackdrop rebuilds the border pieces: do it once per button, later paints only change colours.
local FLAT_BACKDROP = { bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 }
local function paintBackdrop(btn, bgR, bgG, bgB, bgA, brR, brG, brB, brA)
    if not btn.SetBackdrop then return end
    if not btn.bdDone then
        btn:SetBackdrop(FLAT_BACKDROP)
        btn.bdDone = true
    end
    btn:SetBackdropColor(bgR, bgG, bgB, bgA)
    btn:SetBackdropBorderColor(brR, brG, brB, brA)
end

local function safeSetFont(fs, path, size, flags)
    if not fs then return end
    local fallback = GameFontNormal:GetFont()
    local p = path or fallback
    local ok = p and pcall(fs.SetFont, fs, p, size, flags or "")
    if not ok and fallback then
        pcall(fs.SetFont, fs, fallback, size, flags or "")
    end
end

local function etTheme()
    local t = ns.Theme and ns.Theme.Resolve and ns.Theme.Resolve()
    local bd = t and t.border or { 0.28, 0.34, 0.44, 0.9 }
    local hb
    if not bd or (bd[4] or 0) < 0.12 or (bd[1] + bd[2] + bd[3]) < 0.25 then
        hb = { 1, 1, 1, 0.20 }
    else
        hb = { bd[1], bd[2], bd[3], math.max(0.32, bd[4] or 0.45) }
    end
    return {
        bg = t and t.bg or { 0.08, 0.09, 0.12, 0.94 },
        bd = bd,
        hb = hb,
        acc = t and t.accent or { 0.15, 0.92, 1.0, 1 },
        band = t and t.band or { 0.12, 0.14, 0.18, 0.95 },
        text = t and t.text or { 0.94, 0.94, 0.96 },
        dim = t and t.dim or { 0.60, 0.62, 0.66 },
        title = t and t.title or { 1, 0.82, 0 },
        dot = "Interface\\Buttons\\WHITE8X8",
        fontPath = t and t.font and t.font.path,
        fontFlags = (t and t.font and t.font.flags) or "",
    }
end

local function makeFlatBtn(parent, w, h, label, onClick, fontSize)
    local b = CreateFrame("Button", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    b:SetSize(w, h)
    b:RegisterForClicks("LeftButtonUp")
    if b.SetMotionScriptsWhileDisabled then b:SetMotionScriptsWhileDisabled(true) end
    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.label:SetPoint("LEFT", 4, 0)
    b.label:SetPoint("RIGHT", -4, 0)
    b.label:SetJustifyH("CENTER")
    b.label:SetWordWrap(false)
    b.fontSize = fontSize or 11
    function b:SetText(txt) self.label:SetText(txt or "") end
    function b:GetText() return self.label:GetText() end
    function b:Paint()
        local c = etTheme()
        local fontKey = tostring(c.fontPath) .. "|" .. self.fontSize .. "|" .. tostring(c.fontFlags)
        if self.fontKey ~= fontKey then
            safeSetFont(self.label, c.fontPath, self.fontSize, c.fontFlags)
            self.fontKey = fontKey
        end
        local bgR, bgG, bgB, bgA
        local brR, brG, brB, brA
        local txR, txG, txB, txA = c.text[1], c.text[2], c.text[3], 1
        if not self:IsEnabled() then
            bgR, bgG, bgB, bgA = 1, 1, 1, 0.02
            brR, brG, brB, brA = c.hb[1], c.hb[2], c.hb[3], c.hb[4] * 0.45
            txR, txG, txB, txA = c.dim[1], c.dim[2], c.dim[3], 0.50
        elseif self.selected then
            bgR, bgG, bgB = c.acc[1], c.acc[2], c.acc[3]
            bgA = self.pressed and 0.36 or (self.hot and 0.28 or 0.20)
            brR, brG, brB, brA = c.acc[1], c.acc[2], c.acc[3], 0.92
            txR, txG, txB = 1, 0.98, 0.94
        else
            bgR, bgG, bgB = 1, 1, 1
            bgA = self.pressed and 0.16 or (self.hot and 0.12 or 0.05)
            if self.hot then
                brR, brG, brB, brA = c.acc[1], c.acc[2], c.acc[3], 0.72
                txR, txG, txB = 1, 1, 1
            else
                brR, brG, brB, brA = c.hb[1], c.hb[2], c.hb[3], c.hb[4] * 0.85
            end
        end
        paintBackdrop(self, bgR, bgG, bgB, bgA, brR, brG, brB, brA)
        self.label:SetTextColor(txR, txG, txB, txA)
    end
    function b:SetSelected(sel)
        self.selected = sel and true or false
        self:Paint()
    end
    b:SetText(label)
    b:SetScript("OnEnter", function(self)
        self.hot = true
        self:Paint()
        if self.tipFn then self:tipFn() end
    end)
    b:SetScript("OnLeave", function(self)
        self.hot = false
        self.pressed = false
        self:Paint()
        ns.HideTooltip()
    end)
    b:SetScript("OnMouseDown", function(self)
        if not self:IsEnabled() then return end
        self.pressed = true
        self:Paint()
    end)
    b:SetScript("OnMouseUp", function(self)
        self.pressed = false
        self:Paint()
    end)
    b:SetScript("OnEnable", b.Paint)
    b:SetScript("OnDisable", b.Paint)
    if onClick then b:SetScript("OnClick", onClick) end
    b:Paint()
    return b
end

local function makeCloseGlyphBtn(parent, size, onClick, tip)
    local b = CreateFrame("Button", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    b:SetSize(size, size)
    b:RegisterForClicks("LeftButtonUp")
    local half = math.floor(size * 0.24 * 10 + 0.5) / 10
    if b.CreateLine then
        local function diag(x1, y1, x2, y2)
            local ln = b:CreateLine(nil, "ARTWORK")
            ln:SetThickness(1.5)
            ln:SetStartPoint("CENTER", b, x1, y1)
            ln:SetEndPoint("CENTER", b, x2, y2)
            return ln
        end
        b.x1 = diag(-half, half, half, -half)
        b.x2 = diag(-half, -half, half, half)
    else
        b.glyph = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.glyph:SetPoint("CENTER", 0, 1)
        b.glyph:SetText("x")
    end
    function b:Paint()
        local c = etTheme()
        local bgR, bgG, bgB, bgA = 1, 1, 1, 0.04
        local brR, brG, brB, brA = c.hb[1], c.hb[2], c.hb[3], c.hb[4] * 0.85
        local fgR, fgG, fgB = c.text[1], c.text[2], c.text[3]
        if self.hot or self.pressed then
            bgR, bgG, bgB = 0.88, 0.24, 0.22
            bgA = self.pressed and 0.42 or 0.28
            brR, brG, brB, brA = 0.95, 0.36, 0.32, 0.88
            fgR, fgG, fgB = 1, 0.94, 0.92
        end
        paintBackdrop(self, bgR, bgG, bgB, bgA, brR, brG, brB, brA)
        if self.x1 then
            self.x1:SetColorTexture(fgR, fgG, fgB, 1)
            self.x2:SetColorTexture(fgR, fgG, fgB, 1)
        elseif self.glyph then
            self.glyph:SetTextColor(fgR, fgG, fgB)
        end
    end
    b:SetScript("OnEnter", function(self)
        self.hot = true
        self:Paint()
        if tip then
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText(tip)
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave", function(self)
        self.hot = false
        self.pressed = false
        self:Paint()
        ns.HideTooltip()
    end)
    b:SetScript("OnMouseDown", function(self) self.pressed = true; self:Paint() end)
    b:SetScript("OnMouseUp", function(self) self.pressed = false; self:Paint() end)
    if onClick then b:SetScript("OnClick", onClick) end
    b:Paint()
    return b
end

---------------------------------------------------------------------------
-- Run & Kill State (persisted per character in QuestTrackerProDB.quests.easyTankRun)
---------------------------------------------------------------------------

local hereID        -- current instanceID when inside party/raid, else nil
local hereName      -- current instance name
local activeWingId  -- selected wing id for multi-wing instances
local currentFloor  -- auto-detected floor in GPS (1..N)
local manualFloor   -- user-selected floor override in GPS
local gpsFrame
local omEditBtn
local editorActive = false
local editorState = { mode = "bend", instID = nil, wingID = nil, floor = 1, toDir = 1 }

local function getRun()
    local s = S()
    if type(s.easyTankRun) ~= "table" or type(s.easyTankRun.killed) ~= "table" then
        s.easyTankRun = { killed = {} }
    end
    return s.easyTankRun
end

local function runExpired(run)
    return run.leftAt ~= nil and (time() - run.leftAt) > RESET_AFTER
end

local checkedDead = {}   -- corpse GUIDs already looked at in this run

local function resetRun(id, zoneUID)
    wipe(checkedDead)
    local s = S()
    s.easyTankRun = { map = id, zone = zoneUID, killed = {}, stepOverride = nil, leftAt = nil }
end

local function instanceInfo()
    local ok, name, itype, _, _, _, _, _, id = pcall(GetInstanceInfo)
    if not ok then return nil end
    itype = safeStr(itype)
    id = safeNum(id)
    name = safeStr(name)
    if (itype == "party" or itype == "raid") and id and id > 0 then
        return id, name, itype
    end
    return nil
end

---------------------------------------------------------------------------
-- Route Data Access, Wing Resolution & Floor Detection
---------------------------------------------------------------------------

local function customKey(instID, wingID)
    if wingID then return tostring(instID) .. ":" .. tostring(wingID) end
    return tostring(instID)
end

local function getBaseRoute(instID)
    return ns.EasyTankRoutes and ns.EasyTankRoutes[instID] or nil
end

local function wingFromHintText(base, text)
    if not (base and base.wings and type(text) == "string" and text ~= "") then return nil end
    local low = text:lower()
    for _, w in ipairs(base.wings) do
        if low:find(w.id, 1, true) or low:find(w.name:lower(), 1, true) then
            return w.id
        end
        if w.id == "gy" and low:find("graveyard", 1, true) then return "gy" end
        if w.id == "lib" and low:find("library", 1, true) then return "lib" end
        if w.id == "arm" and low:find("armory", 1, true) then return "arm" end
        if w.id == "cath" and low:find("cathedral", 1, true) then return "cath" end
        if w.id == "live" and (low:find("living", 1, true) or low:find("main gate", 1, true) or low:find("crusader", 1, true)) then return "live" end
        if w.id == "ud" and (low:find("undead", 1, true) or low:find("service", 1, true) or low:find("gauntlet", 1, true)) then return "ud" end
        if w.id == "north" and (low:find("north", 1, true) or low:find("gordok", 1, true)) then return "north" end
        if w.id == "west" and (low:find("west", 1, true) or low:find("capital", 1, true) or low:find("highborne", 1, true) or low:find("immol", 1, true)) then return "west" end
        if w.id == "east" and (low:find("east", 1, true) or low:find("warpwood", 1, true) or low:find("eldretharr", 1, true)) then return "east" end
        if w.id == "lbrs" and low:find("lower", 1, true) then return "lbrs" end
        if w.id == "ubrs" and low:find("upper", 1, true) then return "ubrs" end
    end
    return nil
end

-- Where the game's own map really changes floor, learned while walking:
-- [instID]["a>b"] = { x, y (on floor a), x2, y2 (on floor b), n }. A route's stairs marker moves there.
local stairsGen = 0          -- bumped when a learned floor change moves, so the routes are rebuilt
local STAIRS_N_CAP = 8       -- a learned floor change averages at most this many crossings
local stairsCache = setmetatable({}, { __mode = "k" })

local function learnedStairs(instID)
    local s = S()
    if type(s.easyTankStairs) ~= "table" then s.easyTankStairs = {} end
    local t = s.easyTankStairs[instID]
    if type(t) ~= "table" then
        t = {}
        s.easyTankStairs[instID] = t
    end
    return t
end

-- The steps with every stairs marker moved to the learned floor change (the same steps when none is learned).
local function withLearnedStairs(instID, steps)
    local t = learnedStairs(instID)
    if next(t) == nil then return steps end
    local c = stairsCache[steps]
    if c and c.gen == stairsGen and c.inst == instID then return c.out end
    local out
    for i, st in ipairs(steps) do
        if st.kind == "stairs" and st.floor and st.toFloor then
            local x, y
            local fw = t[st.floor .. ">" .. st.toFloor]
            if type(fw) == "table" and fw.x then x, y = fw.x, fw.y end
            if not x then
                local bw = t[st.toFloor .. ">" .. st.floor]
                if type(bw) == "table" and bw.x2 then x, y = bw.x2, bw.y2 end
            end
            if x and y and (math.abs(x - st.x) > 0.002 or math.abs(y - st.y) > 0.002) then
                if not out then
                    out = {}
                    for k, v in ipairs(steps) do out[k] = v end
                end
                local cp = {}
                for k, v in pairs(st) do cp[k] = v end
                -- The drawn way there led to the old spot: keep it only when the marker barely moved.
                if math.abs(x - st.x) + math.abs(y - st.y) > 0.06 then cp.pts = nil end
                cp.x, cp.y, cp.learned = x, y, true
                out[i] = cp
            end
        end
    end
    out = out or steps
    stairsCache[steps] = { gen = stairsGen, inst = instID, out = out }
    return out
end

-- Resolves active route table: { instID, name, steps, branches, wings, wing }
local function getActiveRoute(instID, preferWingID, preferFloor, hintText)
    local base = getBaseRoute(instID)
    if not base then return nil end
    local s = S()
    local custom = type(s.easyTankCustomRoutes) == "table" and s.easyTankCustomRoutes or nil

    if base.wings and #base.wings > 0 then
        local chosen = base.wings[1]
        local wingMatch = preferWingID or wingFromHintText(base, hintText)
        if wingMatch then
            for _, w in ipairs(base.wings) do
                if w.id == wingMatch then chosen = w break end
            end
        elseif preferFloor then
            local bestScore = -1
            for _, w in ipairs(base.wings) do
                local score = 0
                if w.floor == preferFloor then score = score + 2 end
                for _, st in ipairs(w.steps or {}) do
                    if st.floor == preferFloor then score = score + 2 break end
                end
                if score > bestScore then
                    bestScore = score
                    chosen = w
                end
            end
        end
        local key = customKey(instID, chosen.id)
        local ov = custom and custom[key]
        return {
            instID = instID,
            name = base.name,
            wing = chosen,
            wings = base.wings,
            steps = (ov and ov.steps) or withLearnedStairs(instID, chosen.steps or {}),
            branches = (ov and ov.branches) or chosen.branches or base.branches or {},
            raid = base.raid,
        }
    end

    local key = customKey(instID, nil)
    local ov = custom and custom[key]
    return {
        instID = instID,
        name = base.name,
        steps = (ov and ov.steps) or withLearnedStairs(instID, base.steps or {}),
        branches = (ov and ov.branches) or base.branches or {},
        raid = base.raid,
    }
end

local function detectWingFromEnvironment(instID)
    local base = getBaseRoute(instID)
    if not (base and base.wings) then return nil end
    -- 1. ForeverDungeonJournal if loaded
    local fdj = _G.ForeverDungeonJournal_NS
    if fdj and type(fdj.CurrentDungeon) == "function" then
        local ok, dname = pcall(fdj.CurrentDungeon)
        local wid = wingFromHintText(base, ok and safeStr(dname))
        if wid then return wid end
    end
    -- 2. SubZoneText against OpenMap floor names & wing names
    local sub = safeStr(GetSubZoneText()) or safeStr(GetMinimapZoneText()) or ""
    if sub ~= "" then
        local wid = wingFromHintText(base, sub)
        if wid then return wid end
        local om = _G.OpenMap
        local floors = om and om.MapDungeonMaps and om.MapDungeonMaps[instID]
        if floors then
            local lowSub = sub:lower()
            for fl, f in ipairs(floors) do
                if (f.name and f.name:lower() == lowSub) or (f.wing and f.wing:lower():find(lowSub, 1, true)) then
                    if f.wing then
                        local w2 = wingFromHintText(base, f.wing)
                        if w2 then return w2 end
                    end
                    for _, w in ipairs(base.wings) do
                        if w.floor == fl then return w.id end
                        for _, st in ipairs(w.steps or {}) do
                            if st.floor == fl then return w.id end
                        end
                    end
                end
            end
        end
    end
    return nil
end

local playerMapInfo -- defined below, with the map art

-- The floor you are on: the game's own map first, then the subzone text against the floor names.
local function detectFloorFromSubZone(instID)
    if not instID then return nil end
    local _, pf = playerMapInfo(instID)
    if pf then return pf end
    local sub = safeStr(GetSubZoneText())
    local mini = safeStr(GetMinimapZoneText())
    local om = _G.OpenMap
    local floors = om and ((om.MapDungeonMaps and om.MapDungeonMaps[instID]) or (om.MapDungeonDrawn and om.MapDungeonDrawn[instID]))
    if floors then
        for _, txt in ipairs({ sub, mini }) do
            if txt and txt ~= "" then
                local low = txt:lower()
                for fl, f in ipairs(floors) do
                    if f.name and f.name:lower() == low then return fl end
                    if type(f.subzones) == "table" then
                        for _, sz in ipairs(f.subzones) do
                            if type(sz) == "string" and sz:lower() == low then return fl end
                        end
                    end
                end
            end
        end
    end
    return nil
end

-- A step can stand for one of several NPCs (`npcIDs`: the Ring of Law sends out one of six).
local function isStepNPC(step, npcID)
    if not npcID then return false end
    if step.npcID == npcID then return true end
    for _, id in ipairs(step.npcIDs or {}) do
        if id == npcID then return true end
    end
    return false
end

local function isBossKilled(instID, step)
    if not step then return false end
    local run = getRun()
    if run.map ~= instID or runExpired(run) then return false end
    if step.npcID and run.killed[step.npcID] then return true end
    for _, id in ipairs(step.npcIDs or {}) do
        if run.killed[id] then return true end
    end
    if step.name and run.killed["n:" .. normName(step.name)] then return true end
    return false
end

local function toggleBossKilled(instID, step)
    if not step then return end
    local run = getRun()
    if run.map ~= instID or runExpired(run) then
        resetRun(instID, run.zone)
        run = getRun()
    end
    local was = isBossKilled(instID, step)
    local val = not was or nil
    if step.npcID then run.killed[step.npcID] = val end
    for _, id in ipairs(step.npcIDs or {}) do run.killed[id] = val end
    if step.name then run.killed["n:" .. normName(step.name)] = val end
    run.stepOverride = nil
end

-- Checks if player or any party member actively needs branch quest
local function isBranchQuestActive(branch)
    if not branch or not branch.questID then return false end
    local qid = branch.questID
    if C_QuestLog and C_QuestLog.GetLogIndexForQuestID then
        local idx = C_QuestLog.GetLogIndexForQuestID(qid)
        if idx and idx > 0 then
            local comp = C_QuestLog.IsComplete and C_QuestLog.IsComplete(qid)
            if not comp then return true end
        end
    end
    if ns.PartyProgress and ns.PartyProgress.Get then
        local list = ns.PartyProgress.Get(qid)
        if list then
            for _, member in ipairs(list) do
                for _, obj in pairs(member.objectives or {}) do
                    if not obj.fin then return true end
                end
            end
        end
    end
    return false
end

---------------------------------------------------------------------------
-- Quest NPCs on the Dungeon Map
-- QuestieDB knows in which dungeon a quest NPC is, but not where inside it (its spawns there are -1, -1). So the
-- map marks what it can place: bosses and branches of the route a quest needs (kill, loot, turn in), and the spots
-- where quest NPCs were seen - the route data's own `spots`, and the ones learned in play: a quest NPC targeted or
-- moused over within about 10 yards while the locator has your position is remembered where you stand
-- (QuestTrackerProDB.quests.easyTankSpots[instID][npcID] = { { floor, x, y, n }, ... }). Export (/dm edit)
-- writes the learned spots out, so they can be shipped with the routes.
---------------------------------------------------------------------------

local NEED_TTL = 5          -- seconds the list of needed NPCs is kept (the quest log event clears it sooner)
local SPOT_MERGE = 0.04     -- map share: sightings of one NPC this close are one spot
local SPOT_MAX = 6          -- spots per NPC at most (quest mobs often stand in several places)
local SPOT_N_CAP = 8        -- a spot averages at most this many sightings, so a bad first fix can still move

local needCache, needAt, needSig = nil, -100, ""

-- NPCs the quests of the player (and of the party, through PartyProgress) still need here:
-- npcID -> { { questID, label, turnin }, ... }.
local function questNeeds()
    local now = GetTime()
    if needCache and now - needAt < NEED_TTL then return needCache, needSig end
    local out = {}
    needCache, needAt = out, now
    local QT = ns.QT
    if type(QT) ~= "table" or QT.dbError or not QT.groups then
        needSig = ""
        return out, needSig
    end
    local function add(npcID, questID, label, turnin)
        local list = out[npcID]
        if not list then
            list = {}
            out[npcID] = list
        end
        for _, e in ipairs(list) do
            if e.questID == questID and e.label == label then return end
        end
        list[#list + 1] = { questID = questID, label = label, turnin = turnin }
    end
    local mine = {}
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        local id = info and not info.isHeader and info.questID
        if id and id > 0 then
            mine[id] = true
            local complete = C_QuestLog.IsComplete(id)
            local ok, groups = pcall(QT.groups, id, complete and "turnin" or "objective")
            for _, g in ipairs(ok and groups or {}) do
                if complete or not (g.key and QT.objectiveDone(id, g.key)) then
                    for npc in pairs(g.npcs or {}) do add(npc, id, g.label, complete or nil) end
                end
            end
        end
    end
    -- Party members' quests the player does not have: their unfinished objectives ("m:npcID", "i:itemID").
    local P = ns.PartyProgress
    local all = IsInGroup() and not IsInRaid() and P and P.All and P.All()
    for questID, members in pairs(all or {}) do
        if not mine[questID] then
            local open = {}
            for _, objectives in pairs(members) do
                for _, o in pairs(objectives or {}) do
                    if o.typ and o.id and not o.fin then open[o.typ .. ":" .. o.id] = true end
                end
            end
            if next(open) then
                local ok, groups = pcall(QT.groups, questID, "objective")
                for _, g in ipairs(ok and groups or {}) do
                    if g.match and open[g.match] then
                        for npc in pairs(g.npcs or {}) do add(npc, questID, g.label) end
                    end
                end
            end
        end
    end
    local keys = {}
    for npc, list in pairs(out) do
        local t = 0
        for _, e in ipairs(list) do if e.turnin then t = 1 end end
        keys[#keys + 1] = npc * 2 + t
    end
    table.sort(keys)
    needSig = table.concat(keys, ",")
    return out, needSig
end

local spotGen = 0   -- bumped when a learned spot is added, so the maps redraw

local function learnedSpots(instID)
    local s = S()
    if type(s.easyTankSpots) ~= "table" then s.easyTankSpots = {} end
    local t = s.easyTankSpots[instID]
    if type(t) ~= "table" then
        t = {}
        s.easyTankSpots[instID] = t
    end
    return t
end

-- Every known spot of the instance: { npcID, name, floor, x, y, learned }.
local function allSpots(instID, route)
    local out = {}
    local base = getBaseRoute(instID)
    local wing = route and route.wing
    for _, src in ipairs({ base and base.spots or false, wing and wing.spots or false }) do
        for _, sp in ipairs(src or {}) do
            if sp.npcID and sp.floor and sp.x and sp.y then out[#out + 1] = sp end
        end
    end
    for npcID, list in pairs(learnedSpots(instID)) do
        for _, sp in ipairs(type(list) == "table" and list or {}) do
            if sp.floor and sp.x and sp.y then
                out[#out + 1] = { npcID = npcID, name = sp.name, floor = sp.floor, x = sp.x, y = sp.y, learned = true,
                    shared = sp.shared }
            end
        end
    end
    return out
end

-- Remembers where a quest NPC was seen. shared: told by another player (EasyTankShare.lua), not seen here; such a
-- spot never moves one of your own, and your own sighting confirms it. Returns true when it is a new spot.
local function rememberSpot(instID, npcID, name, floor, u, v, shared)
    local t = learnedSpots(instID)
    local list = t[npcID]
    if type(list) ~= "table" then
        list = {}
        t[npcID] = list
    end
    for _, sp in ipairs(list) do
        if sp.floor == floor and math.abs(sp.x - u) < SPOT_MERGE and math.abs(sp.y - v) < SPOT_MERGE then
            if shared and not sp.shared then return false end
            if not shared then sp.shared = nil end
            local n = math.min(sp.n or 1, SPOT_N_CAP)
            sp.x = math.floor((sp.x * n + u) / (n + 1) * 10000 + 0.5) / 10000
            sp.y = math.floor((sp.y * n + v) / (n + 1) * 10000 + 0.5) / 10000
            sp.n = n + 1
            sp.name = sp.name or name
            return false
        end
    end
    if #list >= SPOT_MAX then return false end
    list[#list + 1] = { floor = floor, x = math.floor(u * 10000 + 0.5) / 10000,
        y = math.floor(v * 10000 + 0.5) / 10000, n = 1, name = name, shared = shared or nil }
    spotGen = spotGen + 1
    return true
end

-- For EasyTankShare.lua: the learned spots, adding one told by another player, and news of your own new spots.
ET.LearnedSpots = learnedSpots
function ET.AddSharedSpot(instID, npcID, floor, u, v)
    return rememberSpot(instID, npcID, nil, floor, u, v, true)
end
ET.OnSpotLearned = nil -- function(instID, npcID, floor, x, y)

-- Computes step states and active target index for a route
local function evaluateRoute(instID, route, shownFloor)
    local steps = route and route.steps or {}
    local run = getRun()
    local firstUnkilled, totalBosses, killedBosses = nil, 0, 0
    for i, st in ipairs(steps) do
        if st.kind == "boss" then
            totalBosses = totalBosses + 1
            if isBossKilled(instID, st) then
                killedBosses = killedBosses + 1
            elseif not firstUnkilled then
                firstUnkilled = i
            end
        end
    end

    local targetIdx = firstUnkilled
    if run.map == instID and run.stepOverride and steps[run.stepOverride] then
        targetIdx = run.stepOverride
    end

    -- If a preceding stairs step on `shownFloor` leads toward `targetIdx`'s floor, guide to those stairs first.
    local navIdx = targetIdx
    if targetIdx and targetIdx > 1 and shownFloor then
        local targetStep = steps[targetIdx]
        if targetStep.floor ~= shownFloor then
            for k = targetIdx - 1, 1, -1 do
                local prevStep = steps[k]
                if prevStep.kind == "stairs" and prevStep.floor == shownFloor then
                    navIdx = k
                    break
                end
            end
        end
    end

    return {
        steps = steps,
        targetIdx = targetIdx,
        navIdx = navIdx,
        totalBosses = totalBosses,
        killedBosses = killedBosses,
    }
end

---------------------------------------------------------------------------
-- Dungeon Map Art Provider (OpenMap + normalized FDJ fallback)
---------------------------------------------------------------------------

local FDJ_NAME_BY_ID = {
    [2959] = "City of Dalaran",
    [2970] = "The Drowned City",
    [2974] = "Blackmaw Hold",
    [2994] = "Alcaz Prison",
    [2998] = "Excavation Site: Wetlands",
    [2999] = "Ruins of Lordaeron",
    [3001] = "Shaper's Terrace",
    [3039] = "Krol'dok Stronghold",
    [3065] = "Hall of Thanes",
}

-- Drawn maps of the new Forever dungeons by Santiago Reyes (Atlas de Azeroth: Forever, https://sreyesmaps.com),
-- used with his permission. Each floor is 3 by 2 tiles of 512 pixels (Maps\<name>1..6) that together are the map.
-- Floors are in EasyTankRoutes order. These pictures are not covered by the addon's license.
local FAN_DIR = "Interface\\AddOns\\QuestTrackerPro\\Maps\\"
local FAN_ART = {
    [2959] = { { "Dalaran", "City of Dalaran" }, { "Underbelly", "The Underbelly" } },
    [2970] = { { "DrownedCity", "The Drowned City" }, { "AtalByzal", "Atal'Byzal" } },
    [2974] = {
        { "BlackmawHold", "Blackmaw Grove" }, { "FesteringGrotto", "Festering Grotto" },
        { "FallenGrove", "Depths of the Fallen Grove" }, { "Elders", "Depths of the Elders" },
        { "Burrow", "Depths of the Burrow" }, { "ForbiddenMagic", "Depths of Forbidden Magic" },
    },
    [2994] = { { "AlcazMain", "Main Unit" }, { "AlcazMaxSecurity", "Maximum Security" } },
    [2998] = { { "ExcavationSite", "Excavation Site: Wetlands" } },
    [2999] = { { "RuinsOfLordaeron", "Ruins of Lordaeron" } },
    [3001] = { { "ShapersTerrace", "Shaper's Terrace" } },
    [3039] = { { "KroldokStronghold", "Krol'dok Stronghold" } },
    [3065] = { { "HallOfThanes", "Hall of Thanes" } },
}
local FAN_CREDIT = "Map: Santiago Reyes, Atlas de Azeroth: Forever"
local fanCache = {}

-- Routes drawn on the game's own pictures where OpenMap shows another layout: Scholomance's is on the original
-- dungeon's maps, OpenMap has the Mists remake, on which none of it fits.
local OWN_ART_ONLY = { [289] = true }

local function getDungeonFloors(instID)
    local fan = FAN_ART[instID]
    if fan then
        local out = fanCache[instID]
        if not out then
            out = {}
            for i, f in ipairs(fan) do
                local tiles = {}
                for k = 1, 6 do tiles[k] = FAN_DIR .. f[1] .. k end
                out[i] = { fanTiles = tiles, name = f[2] }
            end
            fanCache[instID] = out
        end
        return out, "fan"
    end
    local om = not OWN_ART_ONLY[instID] and _G.OpenMap
    if om then
        if type(om.MapDungeonMaps) == "table" and type(om.MapDungeonMaps[instID]) == "table" then
            return om.MapDungeonMaps[instID], "tiles"
        end
        if type(om.MapDungeonDrawn) == "table" and type(om.MapDungeonDrawn[instID]) == "table" then
            return om.MapDungeonDrawn[instID], "tiles"
        end
    end
    -- (no OpenMap: the game's own dungeon maps)
    if ns.DungeonMapArt and ns.DungeonMapArt[instID] then return ns.DungeonMapArt[instID], "tiles" end
    local fdj = _G.ForeverDungeonJournal_NS
    local fdjName = FDJ_NAME_BY_ID[instID]
    if fdj and fdjName and type(fdj.DUNGEON_MAPS) == "table" and type(fdj.DUNGEON_MAPS[fdjName]) == "table" then
        local floors = fdj.DUNGEON_MAPS[fdjName].floors
        if type(floors) == "table" and #floors > 0 then
            -- Align FDJ floor order with OpenMap / EasyTankRoutes floor indices
            local order
            if instID == 2959 and #floors >= 2 then
                order = { 2, 1 }
            elseif instID == 2974 and #floors >= 7 then
                order = { 1, 2, 4, 5, 6, 7 }
            else
                order = {}
                for i = 1, #floors do order[i] = i end
            end
            local out = {}
            for i, srcIdx in ipairs(order) do
                local f = floors[srcIdx]
                if f then
                    out[i] = {
                        singleTexture = f.texture,
                        texBottom = f.texBottom or (668 / 1024),
                        texRight = f.texRight or 1,
                        name = f.label or ("Floor " .. i),
                    }
                end
            end
            return out, "single"
        end
    end
    return nil, nil
end

---------------------------------------------------------------------------
-- Live Player Projection (EasyTankLocator, then DungeonNavLocator if loaded, then UnitPosition)
---------------------------------------------------------------------------

-- The locator borrows the game's quest tracker only while the GPS is open inside an instance.
local function updateLocatorState()
    local Locator = ns.EasyTankLocator
    if not Locator then return end
    local want = gpsEnabled() and hereID ~= nil and gpsFrame ~= nil and gpsFrame:IsShown()
    if want then
        if not Locator.IsRunning() then
            local hx, hy
            local b = ns.EasyTankBounds and ns.EasyTankBounds[hereID]
            local f = b and (b[currentFloor or 1] or b[1])
            if f and f.n then hx, hy = (f.n + f.s) / 2, (f.w + f.e) / 2 end
            Locator.Start(hx, hy)
        end
    elseif Locator.IsRunning() then
        Locator.Stop()
    end
end

local function projectPointOnBounds(bndsTbl, floorIdx, wx, wy)
    local b = bndsTbl and bndsTbl[floorIdx]
    if not b then return nil end
    if b.n then
        local u = (b.w - wy) / (b.w - b.e)
        local v = (b.n - wx) / (b.n - b.s)
        if u >= -0.04 and u <= 1.04 and v >= -0.04 and v <= 1.04 then
            return math.max(0, math.min(1, u)), math.max(0, math.min(1, v)), false
        end
    elseif b.sx and bndsTbl.w2p then
        local w2p = bndsTbl.w2p
        local px = w2p[1] * wx + w2p[2] * wy + w2p[3]
        local py = w2p[4] * wx + w2p[5] * wy + w2p[6]
        local u = b.sx * px + b.ox
        local v = b.sy * py + b.oy
        if u >= -0.04 and u <= 1.04 and v >= -0.04 and v <= 1.04 then
            return math.max(0, math.min(1, u)), math.max(0, math.min(1, v)), (b.sy < 0)
        end
    end
    return nil
end

-- Returns u, v, facing, nil, walkRot (the walking direction on the map, when the locator knows it);
-- or nil, nil, nil, reason (a short text for the GPS footer).
local function getProjectedPlayerPos(instID, floorIdx)
    local bndsTbl = ns.EasyTankBounds and ns.EasyTankBounds[instID]
    if not bndsTbl then return nil, nil, nil, "no floor bounds for this dungeon yet" end
    local facing = safeNum(GetPlayerFacing and GetPlayerFacing())
    local own = ns.EasyTankLocator
    local ownWhy
    if own and own.IsRunning() then
        local wx, wy = own.Get()
        if wx and wy then
            local u, v, flipY = projectPointOnBounds(bndsTbl, floorIdx, wx, wy)
            if u and v then
                if flipY and facing then facing = math.pi - facing end
                -- Where one second of walking takes you, on the map: a steadier direction than comparing positions.
                local walkRot
                local vx, vy = 0, 0
                if own.Velocity then vx, vy = own.Velocity() end
                if vx * vx + vy * vy > 1 then
                    local u2, v2 = projectPointOnBounds(bndsTbl, floorIdx, wx + vx, wy + vy)
                    if u2 and v2 then
                        local mx, my = (u2 - u) * PIC_W, (v2 - v) * PIC_H
                        -- screen y grows downward, SetRotation turns counter-clockwise from "up"
                        if mx * mx + my * my > 0.25 then walkRot = atan2(-mx, -my) end
                    end
                end
                return u, v, facing, nil, walkRot
            end
        end
        local st = own.Status()
        if st and st ~= "" then ownWhy = st end
    end
    local loc = _G.DungeonNavLocator
    if type(loc) == "table" and type(loc.Get) == "function" then
        local ok, wx, wy, _, heading = pcall(loc.Get)
        wx, wy, heading = safeNum(wx), safeNum(wy), safeNum(heading)
        if ok and wx and wy then
            facing = facing or heading
            local u, v, flipY = projectPointOnBounds(bndsTbl, floorIdx, wx, wy)
            if u and v then
                if flipY and facing then facing = math.pi - facing end
                return u, v, facing
            end
        end
    end
    -- No DungeonNav: use the game's own instance coordinates. The axis order of UnitPosition differs between
    -- clients, so accept whichever order lands inside this floor's bounds.
    if ownWhy then return nil, nil, nil, ownWhy end
    if not UnitPosition then return nil, nil, nil, "UnitPosition missing" end
    local ok, a, b = pcall(UnitPosition, "player")
    if not ok then return nil, nil, nil, "UnitPosition failed" end
    if isSecret(a) or isSecret(b) then return nil, nil, nil, "position hidden by the game" end
    a, b = safeNum(a), safeNum(b)
    if not (a and b) then return nil, nil, nil, "UnitPosition returns nothing here" end
    for swap = 0, 1 do
        local px, py = a, b
        if swap == 1 then px, py = b, a end
        local u, v, flipY = projectPointOnBounds(bndsTbl, floorIdx, px, py)
        if u and v then
            local f = facing
            if flipY and f then f = math.pi - f end
            return u, v, f
        end
    end
    for fl in pairs(bndsTbl) do
        if type(fl) == "number" and fl ~= floorIdx then
            if projectPointOnBounds(bndsTbl, fl, a, b) or projectPointOnBounds(bndsTbl, fl, b, a) then
                return nil, nil, nil, ("you are on floor %d"):format(fl)
            end
        end
    end
    return nil, nil, nil, ("outside map bounds (%.0f, %.0f)"):format(a, b)
end

-- This client hides instance coordinates (UnitPosition returns only the instance id), but the game's own map
-- frames can still draw you. playerMapInfo gives the map the game puts you on, and which of our floors it is.
local floorByMap = {}

playerMapInfo = function(instID)
    if not (C_Map and C_Map.GetBestMapForUnit) then return nil end
    local ok, mapID = pcall(C_Map.GetBestMapForUnit, "player")
    mapID = ok and safeNum(mapID) or nil
    if not mapID then return nil end
    local idx = floorByMap[mapID]
    if idx == nil then
        idx = false
        local floors = getDungeonFloors(instID)
        local nFloors = floors and #floors or 0
        local okI, info = pcall(C_Map.GetMapInfo, mapID)
        local nm = okI and type(info) == "table" and safeStr(info.name) or nil
        if nm and floors then
            local low = nm:lower()
            for i, fl in ipairs(floors) do
                if fl.name and fl.name:lower() == low then idx = i break end
            end
        end
        if not idx and C_Map.GetMapGroupID and C_Map.GetMapGroupMembersInfo then
            local okG, g = pcall(C_Map.GetMapGroupID, mapID)
            local okM, members = false, nil
            if okG and g then okM, members = pcall(C_Map.GetMapGroupMembersInfo, g) end
            if okM and type(members) == "table" then
                for k, m in ipairs(members) do
                    if type(m) == "table" and m.mapID == mapID and k <= nFloors then idx = k break end
                end
            end
        end
        if not idx and nFloors == 1 then idx = 1 end
        floorByMap[mapID] = idx
    end
    return mapID, idx or nil
end

-- The game's map just moved you from floor a to floor b: remember where you are (on both floors' pictures),
-- so the route's stairs marker shows the real way between them. Needs the locator's fresh position.
local function learnStairs(instID, a, b)
    local own = ns.EasyTankLocator
    if not (own and own.IsRunning() and a and b and a ~= b) then return end
    local wx, wy = own.Get()
    local bnds = ns.EasyTankBounds and ns.EasyTankBounds[instID]
    if not (wx and wy and bnds and bnds[a] and bnds[b]) then return end
    local u, v = projectPointOnBounds(bnds, a, wx, wy)
    local u2, v2 = projectPointOnBounds(bnds, b, wx, wy)
    if not (u and v and u2 and v2) then return end
    local t = learnedStairs(instID)
    local key = a .. ">" .. b
    local e = t[key]
    local function r(x) return math.floor(x * 10000 + 0.5) / 10000 end
    -- A crossing far from the known one is another way between the floors: the latest way you took wins.
    if type(e) ~= "table" or not e.x or math.abs(e.x - u) + math.abs(e.y - v) > 0.08 then
        t[key] = { x = r(u), y = r(v), x2 = r(u2), y2 = r(v2), n = 1 }
    else
        local n = math.min(e.n or 1, STAIRS_N_CAP)
        e.x, e.y = r((e.x * n + u) / (n + 1)), r((e.y * n + v) / (n + 1))
        e.x2, e.y2 = r(((e.x2 or u2) * n + u2) / (n + 1)), r(((e.y2 or v2) * n + v2) / (n + 1))
        e.n = n + 1
    end
    stairsGen = stairsGen + 1
end

---------------------------------------------------------------------------
-- Shared Vector & Pin Renderer (works on both OpenMapDungeonView & EasyTank GPS)
---------------------------------------------------------------------------

local function createOverlayPool(parent, levelBoost)
    local f = CreateFrame("Frame", nil, parent)
    f:SetAllPoints(parent)
    f:SetFrameLevel((parent:GetFrameLevel() or 1) + (levelBoost or 10))
    f.lines = {}
    f.pins = {}
    f.arrows = {}
    return f
end

local function drawSegmentWithHalo(pool, usedLines, parent, x1, y1, x2, y2, thick, r, g, b, a)
    usedLines = usedLines + 1
    local h = pool.lines[usedLines]
    if not h then
        h = parent:CreateLine(nil, "ARTWORK", nil, 1)
        pool.lines[usedLines] = h
    end
    h:SetThickness(thick + 2.5)
    h:SetColorTexture(0, 0, 0, a * 0.65)
    h:SetStartPoint("TOPLEFT", parent, x1, -y1)
    h:SetEndPoint("TOPLEFT", parent, x2, -y2)
    h:Show()

    usedLines = usedLines + 1
    local l = pool.lines[usedLines]
    if not l then
        l = parent:CreateLine(nil, "ARTWORK", nil, 2)
        pool.lines[usedLines] = l
    end
    l:SetThickness(thick)
    l:SetColorTexture(r, g, b, a)
    l:SetStartPoint("TOPLEFT", parent, x1, -y1)
    l:SetEndPoint("TOPLEFT", parent, x2, -y2)
    l:Show()
    return usedLines
end

local function drawDirectionArrow(pool, usedArrows, parent, x1, y1, x2, y2, size, r, g, b, a)
    local dx, dy = x2 - x1, y2 - y1
    local len = math.sqrt(dx * dx + dy * dy)
    if len < size * 1.4 then return usedArrows end
    local count = math.max(1, math.floor(len / (size * 4.5)))
    local angle = atan2(-dy, dx) - math.pi / 2
    for k = 1, count do
        local t = k / (count + 1)
        local cx = x1 + dx * t
        local cy = y1 + dy * t
        usedArrows = usedArrows + 1
        local tex = pool.arrows[usedArrows]
        if not tex then
            tex = parent:CreateTexture(nil, "OVERLAY", nil, 3)
            tex:SetTexture("Interface\\Minimap\\MinimapArrow")
            pool.arrows[usedArrows] = tex
        end
        tex:SetSize(size, size)
        tex:SetVertexColor(r, g, b, a)
        if tex.SetRotation then tex:SetRotation(angle) end
        tex:ClearAllPoints()
        tex:SetPoint("CENTER", parent, "TOPLEFT", cx, -cy)
        tex:Show()
    end
    return usedArrows
end

-- The quests needing an NPC, as tooltip lines: title (in its colour), then the objective's progress.
local function addQuestLines(quests)
    local QT = ns.QT
    if not (quests and QT) then return end
    for _, e in ipairs(quests) do
        local id = e.questID
        local level = QT.field(QT.db.Quest, id, "questLevel")
        local r, g, b = QT.difficultyRGB(level)
        local title = (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id))
            or QT.field(QT.db.Quest, id, "name") or ("#" .. id)
        GameTooltip:AddLine((type(level) == "number" and level > 0 and ("[%d] "):format(level) or "") .. title, r, g, b)
        if e.turnin then
            GameTooltip:AddLine("  " .. L.ET_TIP_TURNIN, 0.42, 0.88, 0.5)
        elseif e.label then
            local text = e.label
            local lower = e.label:lower()
            for _, obj in ipairs(C_QuestLog.GetQuestObjectives(id) or {}) do
                if obj.text and obj.text:lower():find(lower, 1, true) then text = obj.text break end
            end
            GameTooltip:AddLine("  " .. text, 1, 1, 1)
        end
    end
end

local function getOrMakePin(pool, idx, onPinClick)
    local p = pool.pins[idx]
    if p then
        p.onPinClick = onPinClick
        return p
    end
    p = CreateFrame("Button", nil, pool)
    p:SetSize(22, 22)
    p:SetFrameLevel((pool:GetFrameLevel() or 1) + 5)
    p:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    p.onPinClick = onPinClick

    p.ring = p:CreateTexture(nil, "ARTWORK", nil, 1)
    p.ring:SetAllPoints()
    p.ring:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")

    p.fill = p:CreateTexture(nil, "ARTWORK", nil, 2)
    p.fill:SetPoint("CENTER")
    p.fill:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")

    p.icon = p:CreateTexture(nil, "OVERLAY", nil, 3)
    p.icon:SetPoint("CENTER")

    p.label = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    p.label:SetPoint("CENTER")
    p.label:SetJustifyH("CENTER")

    -- Marks over the pin, above a boss's face too.
    p.top = CreateFrame("Frame", nil, p)
    p.top:SetAllPoints()
    p.top:SetFrameLevel((p:GetFrameLevel() or 1) + 6)

    -- A quest needs this NPC: a small "!" (objective) or "?" (turn in) at the pin's top right.
    p.badge = p.top:CreateTexture(nil, "OVERLAY", nil, 5)
    p.badge:SetPoint("CENTER", p, "TOPRIGHT", -2, -2)
    p.badge:Hide()

    p.lootGlow = p.top:CreateTexture(nil, "OVERLAY", nil, 4)
    p.lootGlow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    p.lootGlow:SetBlendMode("ADD")
    p.lootGlow:SetVertexColor(1.0, 0.82, 0.12, 1)
    p.lootGlow:SetPoint("CENTER")
    p.lootGlow:Hide()
    p.lootPulse = p.lootGlow:CreateAnimationGroup()
    p.lootPulse:SetLooping("BOUNCE")
    local lp = p.lootPulse:CreateAnimation("Alpha")
    lp:SetFromAlpha(0.35)
    lp:SetToAlpha(1)
    lp:SetDuration(0.55)
    p:HookScript("OnHide", function(self)
        if self.lootPulse then self.lootPulse:Stop() end
    end)

    p:SetScript("OnEnter", function(self)
        local d = self.data
        if not d then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        local title = d.name or d.label or "?"
        if d.order then title = d.order .. ". " .. title end
        GameTooltip:SetText(title, 1, 0.85, 0.2)
        if d.tip and d.tip ~= "" then
            GameTooltip:AddLine(d.tip, 1, 1, 1, true)
        end
        if d.tank then
            GameTooltip:AddLine(L.ET_TANK_TIP:format(d.tank), 1, 0.82, 0.35, true)
        end
        if d.kind == "boss" then
            if d.killed then
                GameTooltip:AddLine(L.ET_TIP_KILLED, 0.3, 1, 0.35)
            elseif d.isNext then
                GameTooltip:AddLine(L.ET_TIP_NEXT, 0.2, 0.95, 1)
            end
            if type(d.unlootedDrops) == "table" then
                for _, drop in ipairs(d.unlootedDrops) do
                    GameTooltip:AddLine(L.ET_TIP_FORGOT_LOOT:format(drop.itemName or "?"), 1.0, 0.82, 0.12)
                end
            end
            GameTooltip:AddLine(L.ET_TIP_CLICK_BOSS, 0.65, 0.65, 0.65)
        elseif d.kind == "stairs" and d.toFloor then
            GameTooltip:AddLine(L.ET_TIP_CLICK_FLOOR:format(d.toFloor), 0.7, 0.85, 1)
        elseif d.kind == "quest" then
            GameTooltip:AddLine(d.questActive and L.ET_TIP_QUEST_ACTIVE or L.ET_TIP_QUEST_OPT, 1, 0.82, 0.2)
        elseif d.kind == "spot" then
            GameTooltip:AddLine(d.shared and L.ET_TIP_SPOT_SHARED or d.learned and L.ET_TIP_SPOT_LEARNED or L.ET_TIP_SPOT,
                0.65, 0.65, 0.65, true)
        end
        if d.quests then
            addQuestLines(d.quests)
            if d.kind ~= "boss" then GameTooltip:AddLine(L.PM_SHIFT_CLICK, 0.5, 0.5, 0.5) end
        end
        GameTooltip:Show()
    end)
    p:SetScript("OnLeave", function(self)
        if GameTooltip:GetOwner() == self then GameTooltip:Hide() end
    end)
    p:SetScript("OnClick", function(self, btn)
        if self.onPinClick and self.data then self.onPinClick(self.data, btn) end
    end)
    pool.pins[idx] = p
    return p
end

-- A boss pin shows the boss's face (as the tracker draws it), its number in the corner, and a tick once it is dead.
-- false when there is no face to show: the pin keeps its plain number then.
local function bossFace(p, npcID, sz, order, killed)
    local share = ns.TrackerShare
    if not (npcID and share and share.makePortrait) then return false end
    if not p.face then
        p.face = share.makePortrait(p, sz)
        p.face:SetPoint("CENTER")
        p.numBg = p.top:CreateTexture(nil, "ARTWORK")
        p.numBg:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")
        p.numBg:SetVertexColor(0, 0, 0, 0.92)
        p.num = p.top:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        p.num:SetPoint("CENTER", p.numBg)
        p.dead = p.top:CreateTexture(nil, "OVERLAY")
        p.dead:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
        p.dead:SetPoint("CENTER")
        p.face.none:SetAlpha(0)
        -- (the face may come later: the number moves to the corner then)
        local refresh = p.face.refresh
        p.face.refresh = function(self, force)
            refresh(self, force)
            local has = not self.none:IsShown()
            p.numBg:SetShown(has)
            p.num:SetShown(has)
            p.label:SetShown(not has)
        end
    end
    local inner = math.floor(sz * 0.86)
    p.face:SetSize(inner, inner)
    share.setPortrait(p.face, npcID)
    p.face.refresh(p.face)
    if p.face.tex.SetDesaturated then p.face.tex:SetDesaturated(killed and true or false) end
    local bs = math.max(11, math.floor(sz * 0.48))
    p.numBg:SetSize(bs, bs)
    p.numBg:ClearAllPoints()
    p.numBg:SetPoint("CENTER", p, "BOTTOMLEFT", 3, 3)
    p.num:SetText(tostring(order))
    p.dead:SetSize(math.floor(sz * 0.7), math.floor(sz * 0.7))
    p.dead:SetShown(killed and true or false)
    p.face:Show()
    return true
end

local function hideFace(p)
    if p.face then
        p.face:Hide()
        p.numBg:Hide()
        p.num:Hide()
        p.dead:Hide()
    end
end

-- Quest state of a route's branches as drawn last time ("" when it has none): redraw only when it changes.
local function branchSignature(route)
    local sig
    for _, br in ipairs(route and route.branches or {}) do
        sig = (sig or "") .. (isBranchQuestActive(br) and "1" or "0")
    end
    return sig
end

-- What the map shows depends on: the branches' quest state, the needed NPCs, the learned spots and floor changes.
local function routeSignature(route)
    local _, sig = questNeeds()
    return (branchSignature(route) or "") .. "|" .. sig .. "|" .. spotGen .. "|" .. stairsGen
end


local function renderRoute(pool, pw, ph, instID, route, shownFloor, opts)
    if not (pool and pw and ph and pw > 0 and ph > 0 and route) then
        if pool then
            pool.route, pool.branchSig = nil, nil
            for _, l in ipairs(pool.lines) do l:Hide() end
            for _, a in ipairs(pool.arrows) do a:Hide() end
            for _, p in ipairs(pool.pins) do p:Hide() end
        end
        return
    end
    opts = opts or {}
    local eval = evaluateRoute(instID, route, shownFloor)
    local steps = eval.steps
    local navIdx = eval.navIdx
    local targetIdx = eval.targetIdx

    local usedLines, usedArrows, usedPins = 0, 0, 0
    local scale = math.max(0.7, math.min(1.6, pw / 520))
    local pinSize = math.floor((opts.pinSize or 20) * scale)
    local arrowSize = math.floor((opts.arrowSize or 14) * scale)
    local bossOrder = 0
    local needs = questNeeds()
    local QUEST_BADGE = "Interface\\GossipFrame\\AvailableQuestIcon"
    local TURNIN_BADGE = "Interface\\GossipFrame\\ActiveQuestIcon"
    local function badge(p, quests, sz)
        if not quests then
            p.badge:Hide()
            return
        end
        local turnin = true
        for _, e in ipairs(quests) do
            if not e.turnin then turnin = false end
        end
        local bs = math.max(10, math.floor(sz * 0.7))
        p.badge:SetSize(bs, bs)
        p.badge:SetTexture(turnin and TURNIN_BADGE or QUEST_BADGE)
        p.badge:Show()
    end
    local pinned = {} -- NPCs that have a route pin already: no spot of their own

    local lastBoss = 1
    for i = 1, (targetIdx or 1) - 1 do
        if steps[i].kind == "boss" then lastBoss = i end
    end

    for i, st in ipairs(steps) do
        local prev = steps[i - 1]
        if targetIdx and i > lastBoss and prev and st.floor == shownFloor and prev.floor == shownFloor then
            local chain = { { prev.x, prev.y } }
            if type(st.pts) == "table" then
                for _, pt in ipairs(st.pts) do
                    chain[#chain + 1] = { pt[1], pt[2] }
                end
            end
            chain[#chain + 1] = { st.x, st.y }

            local isActive = i <= targetIdx
            local r, g, b, a, thick
            if isActive then
                r, g, b, a, thick = 0.15, 0.92, 1.0, 0.96, math.max(2.6, 3.2 * scale)
            else
                r, g, b, a, thick = 0.75, 0.85, 0.95, 0.30, math.max(1.2, 1.4 * scale)
            end

            for k = 1, #chain - 1 do
                local x1, y1 = chain[k][1] * pw, chain[k][2] * ph
                local x2, y2 = chain[k + 1][1] * pw, chain[k + 1][2] * ph
                usedLines = drawSegmentWithHalo(pool, usedLines, pool, x1, y1, x2, y2, thick, r, g, b, a)
                if isActive then
                    usedArrows = drawDirectionArrow(pool, usedArrows, pool, x1, y1, x2, y2, arrowSize, r, g, b, 0.98)
                end
            end
        end
    end

    pool.route = route
    pool.instID = instID
    pool.branchSig = routeSignature(route)
    for _, br in ipairs(route.branches or {}) do
        local quests = br.npcID and needs[br.npcID] or nil
        local qActive = isBranchQuestActive(br) or quests ~= nil
        local killed = isBossKilled(instID, br)
        if br.npcID then pinned[br.npcID] = true end
        if br.floor == shownFloor and not killed then
            local anchor = br.after and steps[br.after] -- no line from the start: it would cross walls
            local dx, dy = 0, 0
            if anchor then dx, dy = br.x - anchor.x, (br.y - anchor.y) * PIC_H / PIC_W end
            if anchor and anchor.floor == shownFloor and dx * dx + dy * dy < 0.12 * 0.12 then
                usedLines = drawSegmentWithHalo(pool, usedLines, pool,
                    anchor.x * pw, anchor.y * ph, br.x * pw, br.y * ph,
                    math.max(1.8, 2.2 * scale),
                    qActive and 1.0 or 0.85, qActive and 0.82 or 0.65, qActive and 0.15 or 0.25,
                    qActive and 0.92 or 0.45)
            end
            usedPins = usedPins + 1
            local p = getOrMakePin(pool, usedPins, opts.onPinClick)
            hideFace(p)
            local sz = math.floor(pinSize * 0.7)
            p:SetSize(sz, sz)
            p:ClearAllPoints()
            p:SetPoint("CENTER", pool, "TOPLEFT", br.x * pw, -br.y * ph)
            p.ring:SetVertexColor(0, 0, 0, 0.9)
            p.fill:SetSize(sz * 0.78, sz * 0.78)
            p.fill:SetVertexColor(qActive and 1.0 or 0.65, qActive and 0.78 or 0.55, 0.12, 1)
            p.icon:Hide()
            p.label:SetText("!")
            p.label:SetTextColor(0.08, 0.05, 0.0)
            p.label:Show()
            badge(p, nil)
            if p.lootPulse then p.lootPulse:Stop() end
            if p.lootGlow then p.lootGlow:Hide() end
            p.data = {
                instID = instID, kind = "quest", name = br.name, tip = br.tip, tank = br.tank,
                npcID = br.npcID, questID = br.questID, questActive = qActive, quests = quests,
            }
            p:Show()
        end
    end

    for i, st in ipairs(steps) do
        if st.kind == "boss" then bossOrder = bossOrder + 1 end
        if st.floor == shownFloor then
            usedPins = usedPins + 1
            local p = getOrMakePin(pool, usedPins, opts.onPinClick)
            local killed = (st.kind == "boss") and isBossKilled(instID, st)
            local isNext = (i == navIdx) or (i == targetIdx)
            local sz = isNext and math.floor(pinSize * 1.35) or pinSize
            if st.kind ~= "boss" then sz = math.floor(sz * 0.72) end
            hideFace(p)
            -- (the next one on top of its neighbours)
            p:SetFrameLevel((pool:GetFrameLevel() or 1) + (isNext and 20 or 5))
            p:SetSize(sz, sz)
            p:ClearAllPoints()
            p:SetPoint("CENTER", pool, "TOPLEFT", st.x * pw, -st.y * ph)

            if st.kind == "start" then
                p.ring:SetVertexColor(0.05, 0.2, 0.05, 0.95)
                p.fill:SetSize(sz * 0.76, sz * 0.76)
                p.fill:SetVertexColor(0.2, 0.85, 0.35, 1)
                p.icon:Hide()
                p.label:SetText("S")
                p.label:SetTextColor(1, 1, 1)
                p.label:Show()
                if p.lootPulse then p.lootPulse:Stop() end
                if p.lootGlow then p.lootGlow:Hide() end
            elseif st.kind == "stairs" or st.kind == "jump" then
                p.ring:SetVertexColor(isNext and 0.15 or 0.2, isNext and 0.92 or 0.15, isNext and 1.0 or 0.3, 0.95)
                p.fill:SetSize(sz * 0.78, sz * 0.78)
                p.fill:SetVertexColor(0.68, 0.35, 0.95, 1)
                p.icon:Hide()
                local arrow = (st.toFloor and st.toFloor > st.floor) and "^" or "v"
                p.label:SetText(arrow .. (st.toFloor or ""))
                p.label:SetTextColor(1, 1, 1)
                p.label:Show()
                if p.lootPulse then p.lootPulse:Stop() end
                if p.lootGlow then p.lootGlow:Hide() end
            else
                if isNext and not killed then
                    p.ring:SetVertexColor(0.15, 0.95, 1.0, 1)
                    p.fill:SetSize(sz * 0.78, sz * 0.78)
                    p.fill:SetVertexColor(1.0, 0.72, 0.12, 1)
                elseif killed then
                    p.ring:SetVertexColor(0.1, 0.35, 0.12, 0.85)
                    p.fill:SetSize(sz * 0.76, sz * 0.76)
                    p.fill:SetVertexColor(0.22, 0.75, 0.32, 0.88)
                else
                    p.ring:SetVertexColor(0, 0, 0, 0.9)
                    p.fill:SetSize(sz * 0.76, sz * 0.76)
                    p.fill:SetVertexColor(0.25, 0.55, 0.85, 0.95)
                end
                p.icon:Hide()
                p.label:SetText(killed and "v" or tostring(bossOrder))
                p.label:SetTextColor(killed and 1 or 0.05, killed and 1 or 0.05, killed and 1 or 0.05)
                p.label:Show()
                bossFace(p, st.npcID, sz, bossOrder, killed)
            end

            local quests = st.npcID and needs[st.npcID] or nil
            badge(p, quests, sz)
            local unlooted = (st.kind == "boss" and ns.LootReminder and ns.LootReminder.BossAlert)
                and ns.LootReminder.BossAlert(st.npcID, st.name) or nil
            if unlooted then
                p.ring:SetVertexColor(1.0, 0.82, 0.12, 1)
                p.fill:SetSize(sz * 0.78, sz * 0.78)
                p.fill:SetVertexColor(0.95, 0.68, 0.10, 0.95)
                if p.lootGlow then
                    p.lootGlow:SetSize(sz * 1.9, sz * 1.9)
                    p.lootGlow:Show()
                    p.lootPulse:Play()
                end
                local bs = math.max(11, math.floor(sz * 0.75))
                p.badge:SetSize(bs, bs)
                p.badge:SetTexture("Interface\\GossipFrame\\BankerGossipIcon")
                p.badge:Show()
            else
                if p.lootPulse then p.lootPulse:Stop() end
                if p.lootGlow then p.lootGlow:Hide() end
            end
            p.data = {
                instID = instID, index = i, order = (st.kind == "boss") and bossOrder or nil,
                kind = st.kind, name = st.name, tip = st.tip, tank = st.tank, npcID = st.npcID,
                toFloor = st.toFloor, killed = killed, isNext = isNext, step = st, quests = quests,
                unlootedDrops = unlooted,
            }
            p:Show()
        end
        if st.npcID then pinned[st.npcID] = true end
    end

    -- Quest NPCs seen in this dungeon (route data and learned spots), only while a quest needs them.
    for _, sp in ipairs(allSpots(instID, route)) do
        local quests = needs[sp.npcID]
        if quests and sp.floor == shownFloor and not pinned[sp.npcID] then
            usedPins = usedPins + 1
            local p = getOrMakePin(pool, usedPins, opts.onPinClick)
            hideFace(p)
            local sz = math.floor(pinSize * 0.65)
            p:SetSize(sz, sz)
            p:ClearAllPoints()
            p:SetPoint("CENTER", pool, "TOPLEFT", sp.x * pw, -sp.y * ph)
            p.ring:SetVertexColor(0, 0, 0, 0.85)
            p.fill:SetSize(sz * 0.78, sz * 0.78)
            p.fill:SetVertexColor(1.0, 0.82, 0.1, 0.95)
            p.icon:Hide()
            local turnin = true
            for _, e in ipairs(quests) do
                if not e.turnin then turnin = false end
            end
            p.label:SetText(turnin and "?" or "!")
            p.label:SetTextColor(0.08, 0.05, 0.0)
            p.label:Show()
            badge(p, nil)
            if p.lootPulse then p.lootPulse:Stop() end
            if p.lootGlow then p.lootGlow:Hide() end
            local QT = ns.QT
            local name = sp.name or (QT and QT.field and QT.field(QT.db.Npc, sp.npcID, "name")) or ("#" .. sp.npcID)
            p.data = { instID = instID, kind = "spot", name = name, npcID = sp.npcID, learned = sp.learned,
                shared = sp.shared, quests = quests }
            p:Show()
        end
    end

    for i = usedLines + 1, #pool.lines do pool.lines[i]:Hide() end
    for i = usedArrows + 1, #pool.arrows do pool.arrows[i]:Hide() end
    for i = usedPins + 1, #pool.pins do pool.pins[i]:Hide() end
end

---------------------------------------------------------------------------
-- Built-in Route Editor (works directly on OpenMapDungeonView)
---------------------------------------------------------------------------

local editorWin
local openMapRedraw

local function cloneSteps(steps)
    local out = {}
    for i, st in ipairs(steps or {}) do
        local c = {}
        for k, v in pairs(st) do
            if k == "pts" and type(v) == "table" then
                local p = {}
                for j, pt in ipairs(v) do p[j] = { pt[1], pt[2] } end
                c.pts = p
            else
                c[k] = v
            end
        end
        out[i] = c
    end
    return out
end

local function ensureCustomEditable()
    local s = S()
    s.easyTankCustomRoutes = s.easyTankCustomRoutes or {}
    local key = customKey(editorState.instID, editorState.wingID)
    if not s.easyTankCustomRoutes[key] then
        local route = getActiveRoute(editorState.instID, editorState.wingID, editorState.floor)
        s.easyTankCustomRoutes[key] = {
            steps = cloneSteps(route and route.steps or {}),
            branches = cloneSteps(route and route.branches or {}),
        }
    end
    return s.easyTankCustomRoutes[key]
end

local function serializeStepList(tblName, list)
    local out = { tblName .. " = {" }
    for _, st in ipairs(list or {}) do
        local p = {
            ("floor = %d"):format(st.floor or 1),
            ("x = %.4f"):format(st.x or 0.5),
            ("y = %.4f"):format(st.y or 0.5),
            ('kind = "%s"'):format(st.kind or "boss"),
        }
        if st.name then p[#p + 1] = ('name = "%s"'):format(st.name:gsub('"', '\\"')) end
        if st.npcID then p[#p + 1] = ("npcID = %d"):format(st.npcID) end
        if st.npcIDs then p[#p + 1] = ("npcIDs = { %s }"):format(table.concat(st.npcIDs, ", ")) end
        if st.toFloor then p[#p + 1] = ("toFloor = %d"):format(st.toFloor) end
        if st.questID then p[#p + 1] = ("questID = %d"):format(st.questID) end
        if st.optional then p[#p + 1] = "optional = true" end
        if st.tip then p[#p + 1] = ('tip = "%s"'):format(st.tip:gsub('"', '\\"')) end
        if st.tank then p[#p + 1] = ('tank = "%s"'):format(st.tank:gsub('"', '\\"')) end
        if st.pts and #st.pts > 0 then
            local ptsStr = {}
            for _, pt in ipairs(st.pts) do
                ptsStr[#ptsStr + 1] = ("{ %.4f, %.4f }"):format(pt[1], pt[2])
            end
            p[#p + 1] = "pts = { " .. table.concat(ptsStr, ", ") .. " }"
        end
        out[#out + 1] = "    { " .. table.concat(p, ", ") .. " },"
    end
    out[#out + 1] = "},"
    return table.concat(out, "\n")
end

local function serializeRouteLua(instID, wingID, route)
    local head = ("-- Dungeon Map custom export for instance %d%s"):format(instID, wingID and (" (" .. wingID .. ")") or "")
    local parts = { head, serializeStepList("steps", route and route.steps) }
    if route and route.branches and #route.branches > 0 then
        parts[#parts + 1] = serializeStepList("branches", route.branches)
    end
    -- Quest NPC spots learned in play (all wings of the instance share them).
    local spots = {}
    for _, sp in ipairs(allSpots(instID, route)) do
        local name = sp.name and (', name = "%s"'):format((sp.name:gsub('"', '\\"'))) or ""
        spots[#spots + 1] = ("    { floor = %d, x = %.4f, y = %.4f, npcID = %d%s },"):format(sp.floor, sp.x, sp.y,
            sp.npcID, name)
    end
    if #spots > 0 then
        parts[#parts + 1] = "spots = {\n" .. table.concat(spots, "\n") .. "\n},"
    end
    return table.concat(parts, "\n")
end

local exportBox
local function showExportDialog(text)
    if not exportBox then
        local f = CreateFrame("Frame", "QuestTrackerProEasyTankExport", UIParent, "BasicFrameTemplateWithInset")
        f:SetSize(540, 360)
        f:SetPoint("CENTER")
        f:SetFrameStrata("FULLSCREEN_DIALOG")
        f:SetMovable(true)
        f:EnableMouse(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        tinsert(UISpecialFrames, "QuestTrackerProEasyTankExport")
        if MonraScale then MonraScale.Register(f, { fit = true }) end
        if ns.PadWindow then ns.PadWindow(f) end
        if f.TitleText then f.TitleText:SetText("Dungeon Map Route Export (Lua)") end

        local sf = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 14, -32)
        sf:SetPoint("BOTTOMRIGHT", -32, 14)
        local eb = CreateFrame("EditBox", nil, sf)
        eb:SetMultiLine(true)
        eb:SetFontObject(ChatFontNormal)
        eb:SetWidth(480)
        eb:SetAutoFocus(true)
        eb:SetScript("OnEscapePressed", function() f:Hide() end)
        sf:SetScrollChild(eb)
        f.eb = eb
        if ns.Theme and ns.Theme.RegisterDialog then
            ns.Theme.RegisterDialog(f, { close = f.CloseButton, inset = f.Inset, scrollBars = { sf.ScrollBar } })
        end
        exportBox = f
    end
    exportBox.eb:SetText(text)
    exportBox:Show()
    exportBox.eb:HighlightText()
    exportBox.eb:SetFocus()
end

local function applyEditorTheme()
    if not editorWin then return end
    local c = etTheme()
    editorWin:SetBackdropColor(c.bg[1], c.bg[2], c.bg[3], math.max(0.92, c.bg[4] or 0.94))
    editorWin:SetBackdropBorderColor(c.hb[1], c.hb[2], c.hb[3], c.hb[4])
    if editorWin.hdrBg then
        editorWin.hdrBg:SetColorTexture(c.band[1], c.band[2], c.band[3], math.max(0.88, c.band[4] or 0.95))
    end
    if editorWin.hdrLine then
        editorWin.hdrLine:SetColorTexture(c.acc[1], c.acc[2], c.acc[3], 0.65)
    end
    safeSetFont(editorWin.info, c.fontPath, 11, c.fontFlags)
    editorWin.info:SetTextColor(c.text[1], c.text[2], c.text[3])
    if editorWin.close and editorWin.close.Paint then editorWin.close:Paint() end
    for _, b in ipairs(editorWin.allBtns or {}) do
        if b.Paint then b:Paint() end
    end
end

local function refreshEditorToolbar()
    if omEditBtn and omEditBtn.SetSelected then
        omEditBtn:SetSelected(editorActive and isEnabled())
    end
    if not editorWin then return end
    editorWin:SetShown(editorActive and isEnabled())
    if not editorWin:IsShown() then return end
    for k, btn in pairs(editorWin.modeBtns) do
        btn:SetSelected(editorState.mode == k)
    end
    local dirLbl = editorState.toDir > 0 and "^" or "v"
    editorWin.modeBtns.stairs:SetText("+ Stairs " .. dirLbl)
    editorWin.info:SetText((L.ET_EDIT_STATUS):format(
        editorState.instID or 0, editorState.floor or 1, editorState.mode))
end

local function buildEditorToolbar()
    if editorWin then return editorWin end
    local f = CreateFrame("Frame", "QuestTrackerProEasyTankEditor", UIParent, "BackdropTemplate")
    if ns.PadWindow then ns.PadWindow(f, { beside = true, hint = false }) end
    f:SetSize(458, 70)
    f:SetPoint("TOP", UIParent, "TOP", 0, -40)
    if MonraScale then MonraScale.Register(f, { fit = true }) end
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Buttons\\WHITE8X8",
        edgeSize = 1,
        insets = { left = 1, right = 1, top = 1, bottom = 1 },
    })

    f.hdrBg = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    f.hdrBg:SetPoint("TOPLEFT", 1, -1)
    f.hdrBg:SetPoint("TOPRIGHT", -1, -1)
    f.hdrBg:SetHeight(26)
    f.hdrLine = f:CreateTexture(nil, "BORDER")
    f.hdrLine:SetPoint("TOPLEFT", f.hdrBg, "BOTTOMLEFT")
    f.hdrLine:SetPoint("TOPRIGHT", f.hdrBg, "BOTTOMRIGHT")
    f.hdrLine:SetHeight(1)

    f.info = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.info:SetPoint("LEFT", f.hdrBg, "LEFT", 10, 0)
    f.info:SetPoint("RIGHT", f.hdrBg, "RIGHT", -28, 0)
    f.info:SetJustifyH("LEFT")
    f.info:SetWordWrap(false)

    f.close = makeCloseGlyphBtn(f, 18, function()
        editorActive = false
        refreshEditorToolbar()
    end, CLOSE or "Close")
    f.close:SetPoint("RIGHT", f.hdrBg, "RIGHT", -5, 0)

    f.modeBtns = {}
    f.allBtns = {}
    local function btn(label, x, w, onClick, modeKey)
        local b = makeFlatBtn(f, w, 24, label, onClick, 11)
        b:SetPoint("BOTTOMLEFT", x, 9)
        if modeKey then f.modeBtns[modeKey] = b end
        f.allBtns[#f.allBtns + 1] = b
        return b
    end

    btn("+ Bend", 10, 62, function() editorState.mode = "bend"; refreshEditorToolbar() end, "bend")
    btn("+ Boss", 76, 62, function() editorState.mode = "boss"; refreshEditorToolbar() end, "boss")
    local sb = btn("+ Stairs ^", 142, 86, function()
        if editorState.mode == "stairs" then
            editorState.toDir = -editorState.toDir
        else
            editorState.mode = "stairs"
        end
        refreshEditorToolbar()
    end, "stairs")
    sb.tipFn = function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Click again while selected to toggle Up (^) / Down (v)")
        GameTooltip:Show()
    end

    btn("Undo", 236, 52, function()
        if not editorState.instID then return end
        local custom = ensureCustomEditable()
        local steps = custom.steps
        local fl = editorState.floor
        for i = #steps, 1, -1 do
            local st = steps[i]
            if not fl or st.floor == fl then
                if st.pts and #st.pts > 0 then
                    table.remove(st.pts)
                else
                    table.remove(steps, i)
                end
                break
            end
        end
        ET.RefreshAll()
    end)
    btn("Reset", 292, 56, function()
        if not editorState.instID then return end
        local s = S()
        if s.easyTankCustomRoutes then
            s.easyTankCustomRoutes[customKey(editorState.instID, editorState.wingID)] = nil
        end
        ET.RefreshAll()
    end)
    btn("Export", 352, 96, function()
        if not editorState.instID then return end
        local route = getActiveRoute(editorState.instID, editorState.wingID, editorState.floor)
        showExportDialog(serializeRouteLua(editorState.instID, editorState.wingID, route))
    end)

    f:Hide()
    editorWin = f
    applyEditorTheme()
    return f
end

local function handleEditorClick(instID, wingID, fl, u, v)
    if not (editorActive and instID and u and v) then return false end
    editorState.instID = instID
    editorState.wingID = wingID
    editorState.floor = fl
    local custom = ensureCustomEditable()
    local steps = custom.steps
    u = math.floor(u * 10000 + 0.5) / 10000
    v = math.floor(v * 10000 + 0.5) / 10000

    if editorState.mode == "bend" then
        local target
        for i = #steps, 1, -1 do
            if steps[i].floor == fl then target = steps[i] break end
        end
        if not target then
            steps[#steps + 1] = { floor = fl, x = u, y = v, kind = "start", name = "Start" }
        else
            target.pts = target.pts or {}
            target.pts[#target.pts + 1] = { u, v }
        end
    elseif editorState.mode == "boss" then
        steps[#steps + 1] = { floor = fl, x = u, y = v, kind = "boss", name = "Boss " .. (#steps + 1) }
    elseif editorState.mode == "stairs" then
        local dest = math.max(1, fl + (editorState.toDir or 1))
        if dest == fl then dest = fl + 1 end
        steps[#steps + 1] = { floor = fl, x = u, y = v, kind = "stairs", toFloor = dest, name = "To Floor " .. dest }
    end
    ET.RefreshAll()
    refreshEditorToolbar()
    return true
end

---------------------------------------------------------------------------
-- OpenMap Dungeon Overlay (hooks OpenMapDungeonView.page without modifying OpenMap)
---------------------------------------------------------------------------

local omPool, omHooked
local omLastInst, omLastFloor
local setupOpenMapHooks

local function resolveOpenMapViewInfo(view)
    local inst = view and view.inst
    if type(inst) ~= "table" then return nil end
    local instID = safeNum(inst[1])
    local instName = safeStr(inst[2])
    if (not instID or instID == 0) and instName then
        for id, r in pairs(ns.EasyTankRoutes or {}) do
            if r.name == instName then instID = id break end
        end
    end
    if not instID or instID == 0 then return nil end
    local fl = safeNum(view.floor) or 1
    local fInfo = view.floors and view.floors[fl]
    local hint = (fInfo and safeStr(fInfo.wing)) or instName
    return instID, fl, hint
end

openMapRedraw = function()
    local view = _G.OpenMapDungeonView
    if not view or not view.page then return end
    if not openMapEnabled() or not view:IsShown() then
        if omPool then omPool:Hide() end
        if omEditBtn then omEditBtn:Hide() end
        return
    end
    if not omHooked and setupOpenMapHooks then
        setupOpenMapHooks()
        return
    end
    if not omPool then
        omPool = createOverlayPool(view.page, 18)
    end
    local instID, fl, hint = resolveOpenMapViewInfo(view)
    local route = instID and not OWN_ART_ONLY[instID] and getActiveRoute(instID, nil, fl, hint)
    if not route then
        omPool:Hide()
        if omEditBtn then omEditBtn:Hide() end
        return
    end
    omLastInst, omLastFloor = instID, fl
    if omEditBtn then omEditBtn:Show() end
    omPool:Show()
    local pw, ph = view.page:GetWidth() or 0, view.page:GetHeight() or 0
    renderRoute(omPool, pw, ph, instID, route, fl, {
        pinSize = 22, arrowSize = 14,
        onPinClick = function(data, btn)
            if data.kind == "boss" and (btn == "RightButton" or IsShiftKeyDown()) then
                toggleBossKilled(data.instID or instID, data.step)
                ET.RefreshAll()
            elseif data.quests and IsShiftKeyDown() and ns.QT_ShowDetails then
                ns.QT_ShowDetails(data.quests[1].questID)
            elseif data.kind == "stairs" and data.toFloor and view.floors and view.floors[data.toFloor] then
                ns.say(L.ET_SWITCH_FLOOR:format(data.toFloor))
            end
        end,
    })
end

setupOpenMapHooks = function()
    local view = _G.OpenMapDungeonView
    if not view or omHooked then return end
    omHooked = true
    if view.page then
        view.page:HookScript("OnSizeChanged", openMapRedraw)
    end
    view:HookScript("OnShow", function()
        C_Timer.After(0.02, openMapRedraw)
    end)
    view:HookScript("OnHide", function()
        if omPool then omPool:Hide() end
        if omEditBtn then omEditBtn:Hide() end
    end)

    -- Watch floor/inst switches while OpenMapDungeonView is open
    local watchElapsed = 0
    local watcher = CreateFrame("Frame", nil, view)
    watcher:SetScript("OnUpdate", perfed("dungeon map watcher", function(_, dt)
        watchElapsed = watchElapsed + dt
        if watchElapsed < 0.15 then return end
        watchElapsed = 0
        if not openMapEnabled() then return end
        local id, fl = resolveOpenMapViewInfo(view)
        if id ~= omLastInst or fl ~= omLastFloor then
            openMapRedraw()
        end
    end))

    -- Click capture on OpenMapDungeonView itself (view.port does not EnableMouse)
    local editPressPos
    view:HookScript("OnMouseDown", function(_, button)
        if editorActive and button == "LeftButton" and IsControlKeyDown() then
            local cx, cy = GetCursorPosition()
            editPressPos = { cx, cy }
        else
            editPressPos = nil
        end
    end)
    view:HookScript("OnMouseUp", function(_, button)
        if not (editorActive and button == "LeftButton" and IsControlKeyDown() and editPressPos) then
            editPressPos = nil
            return
        end
        local cx, cy = GetCursorPosition()
        local dx, dy = cx - editPressPos[1], cy - editPressPos[2]
        editPressPos = nil
        if dx * dx + dy * dy > 36 then return end
        if not (view:IsShown() and view.page) then return end
        local id, fl, hint = resolveOpenMapViewInfo(view)
        if not id then return end
        local es = view.page:GetEffectiveScale()
        local l, t, w, h = view.page:GetLeft(), view.page:GetTop(), view.page:GetWidth(), view.page:GetHeight()
        if not (l and t and w and h and w > 0 and h > 0) then return end
        local u, v = (cx / es - l) / w, (t - cy / es) / h
        if u >= 0 and u <= 1 and v >= 0 and v <= 1 then
            local route = getActiveRoute(id, nil, fl, hint)
            handleEditorClick(id, route and route.wing and route.wing.id, fl, u, v)
        end
    end)

    -- Small EasyTank Edit button placed cleanly next to OpenMap's dungeon title (`view.where`)
    local b = makeFlatBtn(view, 124, 22, "Dungeon Map Edit", function()
        local id, fl, hint = resolveOpenMapViewInfo(view)
        if not id then return end
        local route = getActiveRoute(id, nil, fl, hint)
        editorState.instID = id
        editorState.wingID = route and route.wing and route.wing.id
        editorState.floor = fl
        editorActive = not editorActive
        buildEditorToolbar()
        refreshEditorToolbar()
    end, 11)
    if view.where then
        b:SetPoint("LEFT", view.where, "RIGHT", 14, 0)
    else
        b:SetPoint("TOPLEFT", view, "TOPLEFT", 180, -9)
    end
    b:SetFrameLevel((view:GetFrameLevel() or 1) + 25)
    b:SetSelected(editorActive and isEnabled())
    b.tipFn = function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Dungeon Map Route Editor")
        GameTooltip:AddLine(L.ET_EDIT_OM_TIP, 1, 1, 1, true)
        GameTooltip:Show()
    end
    omEditBtn = b
    openMapRedraw()
end

local omTicker

local function startOpenMapPoll()
    if omHooked or omTicker then return end
    if _G.OpenMapDungeonView then
        setupOpenMapHooks()
        return
    end
    if C_Timer and C_Timer.NewTicker then
        omTicker = C_Timer.NewTicker(0.25, perfed("dungeon map OpenMap", function()
            if omHooked then
                if omTicker then omTicker:Cancel(); omTicker = nil end
                return
            end
            if _G.OpenMapDungeonView then
                if omTicker then omTicker:Cancel(); omTicker = nil end
                setupOpenMapHooks()
                return
            end
            if not (_G.WorldMapFrame and _G.WorldMapFrame:IsShown()) then
                if omTicker then omTicker:Cancel(); omTicker = nil end
            end
        end))
    end
end

local function initOpenMapBridge()
    if _G.OpenMapDungeonView and openMapEnabled() then
        setupOpenMapHooks()
    end
    local api = _G.OpenMapAPI
    if api and api.RegisterCallback then
        local owner = {}
        pcall(api.RegisterCallback, owner, "OpenMap_DungeonMapShown", function()
            if not openMapEnabled() then return end
            C_Timer.After(0.02, function()
                if not openMapEnabled() then return end
                setupOpenMapHooks()
                openMapRedraw()
            end)
        end)
        pcall(api.RegisterCallback, owner, "OpenMap_DungeonMapHidden", function()
            if omPool then omPool:Hide() end
            if omEditBtn then omEditBtn:Hide() end
        end)
    end
    -- OpenMap creates OpenMapDungeonView lazily when first opening a dungeon from WorldMapFrame.
    -- Poll via C_Timer only while WorldMapFrame is shown instead of parenting a child frame to WorldMapFrame.
    if _G.WorldMapFrame and _G.WorldMapFrame.HookScript then
        _G.WorldMapFrame:HookScript("OnShow", function()
            if openMapEnabled() and not omHooked then
                C_Timer.After(0.05, startOpenMapPoll)
            end
        end)
    end
end

---------------------------------------------------------------------------
-- EasyTank GPS Floating Window (compact themed live dungeon route GPS)
---------------------------------------------------------------------------

local gpsView = { zoom = 1, ox = 0, oy = 0, tiles = {} }

local function applyGPSTheme()
    if not gpsFrame then return end
    local c = etTheme()

    gpsFrame:SetBackdropColor(c.bg[1], c.bg[2], c.bg[3], math.max(0.88, c.bg[4] or 0.92))
    gpsFrame:SetBackdropBorderColor(c.hb[1], c.hb[2], c.hb[3], c.hb[4])
    gpsFrame.headerBg:SetColorTexture(c.band[1], c.band[2], c.band[3], math.max(0.88, c.band[4] or 0.95))
    local function mix(r, g, b, k)
        return c.bg[1] + (r - c.bg[1]) * k, c.bg[2] + (g - c.bg[2]) * k, c.bg[3] + (b - c.bg[3]) * k
    end
    local r, g, b = mix(c.text[1], c.text[2], c.text[3], 0.055)
    gpsFrame.bannerBg:SetColorTexture(r, g, b, 0.96)
    r, g, b = mix(1, 0.74, 0.20, 0.13)
    gpsFrame.tankBg:SetColorTexture(r, g, b, 1)
    gpsFrame.bannerLine:SetColorTexture(c.hb[1], c.hb[2], c.hb[3], c.hb[4])
    safeSetFont(gpsFrame.titleText, c.fontPath, 14, c.fontFlags)
    gpsFrame.titleText:SetTextColor(c.title[1], c.title[2], c.title[3])
    safeSetFont(gpsFrame.eyebrow, c.fontPath, 10, c.fontFlags)
    gpsFrame.eyebrow:SetTextColor(c.acc[1], c.acc[2], c.acc[3])
    safeSetFont(gpsFrame.nextTitle, c.fontPath, 16, c.fontFlags)
    gpsFrame.nextTitle:SetTextColor(c.text[1], c.text[2], c.text[3])
    safeSetFont(gpsFrame.nextSub, c.fontPath, 11, c.fontFlags)
    gpsFrame.nextSub:SetTextColor(c.dim[1], c.dim[2], c.dim[3])
    safeSetFont(gpsFrame.nextTank, c.fontPath, 11, c.fontFlags)
    gpsFrame.nextTank:SetTextColor(c.text[1], c.text[2], c.text[3])
    safeSetFont(gpsFrame.tankBadge, c.fontPath, 10, "")
    safeSetFont(gpsFrame.floorText, c.fontPath, 11, c.fontFlags)
    gpsFrame.floorText:SetTextColor(c.text[1] * 0.90, c.text[2] * 0.90, c.text[3] * 0.90)
    safeSetFont(gpsFrame.progText, c.fontPath, 11, c.fontFlags)
    gpsFrame.progText:SetTextColor(c.text[1], c.text[2], c.text[3])

    if gpsFrame.closeBtn then gpsFrame.closeBtn:Paint() end
    if gpsFrame.resetBtn then gpsFrame.resetBtn:Paint() end
    if gpsFrame.lockBtn then gpsFrame.lockBtn:SetSelected(S().easyTankLocked == true) end
    if gpsFrame.stepPrev then gpsFrame.stepPrev:Paint() end
    if gpsFrame.stepNext then gpsFrame.stepNext:Paint() end
    for _, b in ipairs(gpsFrame.floorBtns or {}) do b:Paint() end
    for _, b in ipairs(gpsFrame.wingBtns or {}) do
        if b.Paint then b:Paint() end
    end
end

-- The window's parts, top to bottom: header, wing tabs, the "next" card, the map, the footer.
local HEADER_H, WINGS_H, CARD_H, FOOT_H = 28, 22, 60, 20

-- The window is as tall as its parts and the map picture at this width need: no bars beside the map.
local function fitWindow()
    local f = gpsFrame
    if not (f and f.banner and f.port) or f.sizing then return end
    local w = f:GetWidth() or DEFAULT_W
    local chrome = 2 + HEADER_H + (f.wingBar:IsShown() and WINGS_H or 0) + 2 + (f.cardH or CARD_H) + 4 + 4 + FOOT_H + 4
    local maxH = (UIParent:GetHeight() or 768) * 0.92 / (f.GetScale and f:GetScale() or 1)
    local h = math.floor(math.min(maxH, chrome + (w - 12) * PIC_H / PIC_W) + 0.5)
    if math.abs((f:GetHeight() or 0) - h) < 1 then return end
    -- Grow and shrink downwards: the header stays where you put it.
    local point = f:GetPoint(1)
    local left, top = f:GetLeft(), f:GetTop()
    if type(point) == "string" and not point:find("^TOP") and left and top then
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
        local k = f.GetScale and MonraScale and MonraScale.FactorOf(f) or 1
        if S().easyTankPos then
            S().easyTankPos = { point = "TOPLEFT", relPoint = "BOTTOMLEFT", x = left * k, y = top * k }
        end
    end
    f:SetHeight(h)
end

-- The "next" card: the tank's advice sits under the boss's name. A dungeon that has advice keeps room for two
-- lines of it on every step, so the window does not jump from boss to boss.
local function layoutCard()
    local f = gpsFrame
    if not (f and f.tankBox) then return end
    local width = f.banner:GetWidth()
    f.cardWidth = width
    if not width or width < 100 then width = (f:GetWidth() or DEFAULT_W) - 4 end
    local h = CARD_H
    if f.hasAdvice then
        local textH = 26
        if f.tankText then
            f.nextTank:SetWidth(width - 70)
            f.nextTank:SetText(f.tankText)
            textH = math.max(textH, math.ceil(f.nextTank:GetStringHeight() or 12))
        end
        f.tankBox:SetHeight(textH + 10)
        h = h + textH + 10 + 6
    end
    f.tankBox:SetShown(f.tankText ~= nil)
    f.cardH = h
    f.banner:SetHeight(h)
    fitWindow()
end

-- One segment a boss beside the count: green when down, the accent for the next one. Returns the width used.
local function paintPips(f, eval, instID, room)
    local c = etTheme()
    local total = eval.totalBosses or 0
    local w = total > 0 and math.min(10, math.floor(room / total) - 2) or 0
    local shown = w >= 3 and total or 0
    local order = 0
    for i, st in ipairs(eval.steps) do
        if st.kind == "boss" and order < shown then
            order = order + 1
            local pip = f.pips[order]
            if not pip then
                pip = f.foot:CreateTexture(nil, "ARTWORK")
                pip:SetHeight(6)
                f.pips[order] = pip
            end
            pip:SetWidth(w)
            pip:ClearAllPoints()
            pip:SetPoint("RIGHT", f.progText, "LEFT", -8 - (shown - order) * (w + 2), 0)
            if isBossKilled(instID, st) then
                pip:SetColorTexture(0.30, 0.82, 0.40, 1)
            elseif i == (eval.navIdx or eval.targetIdx) then
                pip:SetColorTexture(c.acc[1], c.acc[2], c.acc[3], 1)
            else
                pip:SetColorTexture(c.dim[1], c.dim[2], c.dim[3], 0.35)
            end
            pip:Show()
        end
    end
    for i = order + 1, #f.pips do f.pips[i]:Hide() end
    return order > 0 and order * (w + 2) + 8 or 0
end

local function layoutGPSMap(panOnly)
    if not (gpsFrame and gpsFrame.port and gpsFrame.page) then return end
    local w = gpsFrame.port:GetWidth() or 0
    local h = gpsFrame.port:GetHeight() or 0
    if w <= 0 or h <= 0 then return end
    local s = math.min(w / PIC_W, h / PIC_H) * gpsView.zoom
    local pw, ph = PIC_W * s, PIC_H * s
    local mx, my = math.max(0, (pw - w) / 2), math.max(0, (ph - h) / 2)
    gpsView.ox = math.max(-mx, math.min(mx, gpsView.ox))
    gpsView.oy = math.max(-my, math.min(my, gpsView.oy))
    gpsFrame.page:SetSize(pw, ph)
    gpsFrame.page:ClearAllPoints()
    gpsFrame.page:SetPoint("CENTER", gpsFrame.port, "CENTER", gpsView.ox, gpsView.oy)
    -- Dragging only moves the page: map tiles and route layer are children of it, so skip the re-layout/redraw.
    if panOnly == true then return end

    if gpsView.mode == "single" then
        gpsFrame.singleTex:SetSize(pw, ph)
        gpsFrame.singleTex:ClearAllPoints()
        gpsFrame.singleTex:SetAllPoints(gpsFrame.page)
    elseif gpsView.mode == "fan" then
        for i, tex in ipairs(gpsView.tiles) do
            if i <= 6 then
                local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
                tex:SetSize(pw / 3, ph / 2)
                tex:ClearAllPoints()
                tex:SetPoint("TOPLEFT", gpsFrame.page, "TOPLEFT", col * pw / 3, -row * ph / 2)
                tex:SetTexCoord(0, 1, 0, 1)
            end
        end
    else
        for i, tex in ipairs(gpsView.tiles) do
            local col, row = (i - 1) % 4, math.floor((i - 1) / 4)
            local tw, th = math.min(256, PIC_W - col * 256), math.min(256, PIC_H - row * 256)
            tex:SetSize(tw * s, th * s)
            tex:ClearAllPoints()
            tex:SetPoint("TOPLEFT", gpsFrame.page, "TOPLEFT", col * 256 * s, -row * 256 * s)
            tex:SetTexCoord(0, tw / 256, 0, th / 256)
        end
    end

    if gpsView.route and hereID then
        renderRoute(gpsFrame.routeLayer, pw, ph, hereID, gpsView.route, gpsView.floor, {
            pinSize = 28, arrowSize = 11,
            onPinClick = function(data, btn)
                if data.kind == "boss" then
                    if btn == "RightButton" or IsShiftKeyDown() then
                        toggleBossKilled(data.instID or hereID, data.step)
                    else
                        local run = getRun()
                        run.stepOverride = data.index
                    end
                    ET.RefreshAll()
                elseif data.quests and IsShiftKeyDown() and ns.QT_ShowDetails then
                    ns.QT_ShowDetails(data.quests[1].questID)
                elseif data.kind == "stairs" and data.toFloor then
                    manualFloor = data.toFloor
                    ET.RefreshAll()
                end
            end,
        })
    end
end

local function renderGPSContent()
    if not gpsFrame or not gpsFrame:IsShown() or not hereID then return end
    local route = getActiveRoute(hereID, activeWingId, manualFloor or currentFloor)
    if not route then
        gpsFrame:Hide()
        return
    end
    gpsView.route = route

    local floors, artMode = getDungeonFloors(hereID)
    local numFloors = floors and #floors or 1
    local eval = evaluateRoute(hereID, route, manualFloor or currentFloor or (route.wing and route.wing.floor) or 1)
    local targetStep = eval.navIdx and eval.steps[eval.navIdx] or (eval.targetIdx and eval.steps[eval.targetIdx])

    local fl = manualFloor or currentFloor or (targetStep and targetStep.floor) or (route.wing and route.wing.floor) or 1
    if fl < 1 then fl = 1 end
    if fl > numFloors then fl = numFloors end
    gpsView.floor = fl

    gpsView.mode = artMode or "none"
    -- Map art only changes with dungeon, floor or art source: do not reload up to 12 textures on every refresh.
    local artKey = tostring(hereID) .. ":" .. fl .. ":" .. tostring(artMode) .. ":" .. tostring(floors and floors[fl])
    if artKey == gpsView.artKey then
        -- unchanged
    elseif artMode == "single" and floors[fl] and floors[fl].singleTexture then
        gpsFrame.singleTex:SetTexture(floors[fl].singleTexture)
        gpsFrame.singleTex:SetTexCoord(0, floors[fl].texRight or 1, 0, floors[fl].texBottom or 1)
        gpsFrame.singleTex:Show()
        for _, tex in ipairs(gpsView.tiles) do tex:Hide() end
        gpsFrame.noArtText:Hide()
    elseif artMode == "fan" and floors[fl] and floors[fl].fanTiles then
        gpsFrame.singleTex:Hide()
        for k, tex in ipairs(gpsView.tiles) do
            local file = floors[fl].fanTiles[k]
            if file then tex:SetTexture(file, nil, nil, "TRILINEAR") end
            tex:SetShown(file ~= nil)
        end
        gpsFrame.noArtText:Hide()
    elseif artMode == "tiles" and floors[fl] and floors[fl].tiles then
        gpsFrame.singleTex:Hide()
        for k, tex in ipairs(gpsView.tiles) do
            local file = floors[fl].tiles[k]
            if file then tex:SetTexture(file, nil, nil, "TRILINEAR") end
            tex:SetShown(file ~= nil)
        end
        gpsFrame.noArtText:Hide()
    else
        gpsFrame.singleTex:Hide()
        for _, tex in ipairs(gpsView.tiles) do tex:Hide() end
        gpsFrame.noArtText:Show()
    end
    gpsView.artKey = artKey
    gpsFrame.creditText:SetShown(artMode == "fan")

    gpsFrame.titleText:SetText(route.name or hereName or "Dungeon Map")
    local wingBtns = gpsFrame.wingBtns
    if route.wings and #route.wings > 1 then
        local xOff = 6
        for i, w in ipairs(route.wings) do
            local b = wingBtns[i]
            if not b then
                b = makeFlatBtn(gpsFrame.wingBar, 40, 18, w.id:upper(), function(self)
                    activeWingId = self.wingId
                    manualFloor = self.wingFloor
                    getRun().stepOverride = nil
                    ET.RefreshAll()
                end, 10)
                wingBtns[i] = b
            end
            b.wingId, b.wingFloor = w.id, w.floor
            if b.layoutKey ~= w.id then
                b:SetText(w.id:upper())
                b:SetWidth(math.max(38, ((b.label and b.label:GetStringWidth()) or 24) + 16))
                b.layoutKey = w.id
            end
            b:ClearAllPoints()
            b:SetPoint("LEFT", gpsFrame.wingBar, "LEFT", xOff, 0)
            xOff = xOff + b:GetWidth() + 4
            local sel = (route.wing and route.wing.id == w.id) and true or false
            if b.selected ~= sel then b:SetSelected(sel) end
            b:Show()
        end
        for i = #route.wings + 1, #wingBtns do wingBtns[i]:Hide() end
        gpsFrame.wingBar:Show()
        gpsFrame.banner:SetPoint("TOPLEFT", gpsFrame.wingBar, "BOTTOMLEFT", 0, -2)
        gpsFrame.banner:SetPoint("TOPRIGHT", gpsFrame.wingBar, "BOTTOMRIGHT", 0, -2)
    else
        for _, b in ipairs(wingBtns) do b:Hide() end
        gpsFrame.wingBar:Hide()
        gpsFrame.banner:SetPoint("TOPLEFT", gpsFrame.header, "BOTTOMLEFT", 0, -2)
        gpsFrame.banner:SetPoint("TOPRIGHT", gpsFrame.header, "BOTTOMRIGHT", 0, -2)
    end

    local face = targetStep and targetStep.kind == "boss" and targetStep.npcID
    local share = ns.TrackerShare
    if face and share and share.makePortrait then
        if not gpsFrame.nextFace then
            gpsFrame.nextFace = share.makePortrait(gpsFrame.banner, 42)
            gpsFrame.nextFace:SetPoint("TOPLEFT", 11, -9)
        end
        share.setPortrait(gpsFrame.nextFace, face)
        gpsFrame.nextFace:Show()
    elseif gpsFrame.nextFace then
        gpsFrame.nextFace:Hide()
    end
    local textLeft = (face and gpsFrame.nextFace) and 62 or 12
    gpsFrame.eyebrow:SetPoint("TOPLEFT", textLeft, -8)
    gpsFrame.nextTitle:SetPoint("TOPLEFT", textLeft, -22)
    gpsFrame.nextSub:SetPoint("TOPLEFT", textLeft, -43)

    local c = etTheme()
    local stripe = c.acc
    if targetStep then
        local eyebrow = L.ET_NEXT:upper()
        if targetStep.kind == "boss" then
            local order = 0
            for idx = 1, eval.navIdx or eval.targetIdx do
                if eval.steps[idx] and eval.steps[idx].kind == "boss" then order = order + 1 end
            end
            eyebrow = ("%s   %d / %d"):format(eyebrow, order, eval.totalBosses)
        elseif targetStep.kind == "stairs" or targetStep.kind == "jump" then
            stripe = { 0.68, 0.35, 0.95 } -- (the colour of the stairs on the map)
        end
        gpsFrame.eyebrow:SetText(eyebrow)
        gpsFrame.nextTitle:SetText(targetStep.name or "?")
        local sub = targetStep.tip or ""
        if targetStep.floor ~= fl then
            sub = ("|cffffb040" .. L.ET_ON_FLOOR:format(targetStep.floor) .. "|r  ") .. sub
        end
        gpsFrame.nextSub:SetText(sub ~= "" and sub or L.ET_FOLLOW_ARROWS)
    else
        stripe = { 0.30, 0.82, 0.40 }
        gpsFrame.eyebrow:SetText(("%d / %d"):format(eval.killedBosses, eval.totalBosses))
        gpsFrame.nextTitle:SetText(L.ET_COMPLETE)
        gpsFrame.nextSub:SetText(L.ET_COMPLETE_SUB)
    end
    gpsFrame.stripe:SetColorTexture(stripe[1], stripe[2], stripe[3], 1)

    local hasAdvice = false
    for _, st in ipairs(eval.steps) do
        if st.kind == "boss" and st.tank then hasAdvice = true break end
    end
    gpsFrame.textLeft, gpsFrame.hasAdvice = textLeft, hasAdvice
    gpsFrame.tankText = targetStep and targetStep.tank or nil
    layoutCard()

    local flName = (floors and floors[fl] and floors[fl].name) or (L.ET_FLOOR .. " " .. fl)
    gpsFrame.floorText:SetText(flName ~= route.name and flName or "") -- (the header already says it)
    local wingIsFloor = route.wings and #route.wings == numFloors -- (the wing tabs already pick those)
    local shown = (numFloors > 1 and not wingIsFloor) and numFloors or 0
    for i = 1, math.max(shown, #gpsFrame.floorBtns) do
        local b = gpsFrame.floorBtns[i]
        if not b and i <= shown then
            b = makeFlatBtn(gpsFrame.foot, 22, 20, tostring(i), function(self)
                manualFloor = self.floor
                ET.RefreshAll()
            end, 11)
            b.floor = i
            b.tipFn = function(self)
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                local list = hereID and getDungeonFloors(hereID)
                GameTooltip:SetText(list and list[self.floor] and list[self.floor].name or L.ET_ON_FLOOR:format(self.floor))
                GameTooltip:Show()
            end
            b:SetPoint("LEFT", (i - 1) * 25, 0)
            gpsFrame.floorBtns[i] = b
        end
        if b then
            b:SetShown(i <= shown)
            if b.selected ~= (i == fl) then b:SetSelected(i == fl) end
        end
    end
    gpsFrame.progText:SetText(L.ET_PROGRESS:format(eval.killedBosses, eval.totalBosses))
    local footW = (gpsFrame:GetWidth() or DEFAULT_W) - 22
    local progW = gpsFrame.progText:GetStringWidth() or 60
    local pipsW = paintPips(gpsFrame, eval, hereID, math.min(130, footW - shown * 25 - progW - 80))
    gpsFrame.floorText:ClearAllPoints()
    gpsFrame.floorText:SetPoint("LEFT", shown * 25 + 6, 0)
    gpsFrame.floorText:SetPoint("RIGHT", -(progW + pipsW + 8), 0)

    layoutGPSMap()
end

-- Where the window starts out: left of the tracker when that is on the right side, else left of the minimap, below
-- the buffs.
local function placeDefault(f)
    f:ClearAllPoints()
    local C = ns.TrackerShare and ns.TrackerShare.C
    local tracker = C and C.frame
    local left = tracker and tracker:IsShown() and tracker:GetLeft()
    if left then
        left = left * tracker:GetEffectiveScale() / UIParent:GetEffectiveScale()
    end
    local k = f.GetScale and f:GetScale() or 1
    if left and left > UIParent:GetWidth() / 2 then
        f:SetPoint("TOPRIGHT", UIParent, "TOPLEFT", (left - 12) / k, -110 / k)
    else
        f:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -260 / k, -110 / k)
    end
end

local function buildGPSFrame()
    if gpsFrame then return gpsFrame end
    local s = S()
    local f = CreateFrame("Frame", "QuestTrackerProEasyTankGPS", UIParent, "BackdropTemplate")
    if ns.PadWindow then ns.PadWindow(f, { beside = true, hint = false }) end
    local sz = type(s.easyTankSize) == "table" and s.easyTankSize or {}
    f:SetSize(math.max(MIN_W, sz.w or DEFAULT_W), DEFAULT_H)
    f:SetResizable(true)
    if f.SetResizeBounds then
        f:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
    elseif f.SetMinResize then
        f:SetMinResize(MIN_W, MIN_H)
        f:SetMaxResize(MAX_W, MAX_H)
    end
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetFrameStrata("MEDIUM")
    if f.SetToplevel then f:SetToplevel(true) end -- (over the tracker where they meet)
    f:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Buttons\\WHITE8X8",
        edgeSize = 1,
        insets = { left = 1, right = 1, top = 1, bottom = 1 },
    })
    local function place()
        local pos = type(S().easyTankPos) == "table" and S().easyTankPos
        if not (pos and pos.point) then return placeDefault(f) end
        local x, y = pos.x or 0, pos.y or 0
        if MonraScale then x, y = MonraScale.FromSaved(f, x, y) end
        f:ClearAllPoints()
        f:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, x, y)
    end
    place()
    f:SetScript("OnShow", function(self)
        if self.Raise then self:Raise() end
    end)
    local M = _G.MonraEditMode
    if M and M.RegisterPoint then
        M.RegisterPoint({
            key = "QuestBuddy:gps", group = "Quest Buddy", label = "Dungeon map", frame = f, anchor = "TOPRIGHT",
            get = function() return S().easyTankPos end,
            put = function(saved) S().easyTankPos = saved end,
            set = function(point, x, y)
                if MonraScale then x, y = MonraScale.ToSaved(f, x, y) end
                S().easyTankPos = { point = point, relPoint = point, x = x, y = y }
            end,
            place = place,
            shown = function() return f:IsShown() end,
        })
    end
    if MonraScale then MonraScale.Register(f, { place = place }) end

    local hdr = CreateFrame("Frame", nil, f)
    hdr:SetPoint("TOPLEFT", 2, -2)
    hdr:SetPoint("TOPRIGHT", -2, -2)
    hdr:SetHeight(HEADER_H)
    hdr:EnableMouse(true)
    hdr:RegisterForDrag("LeftButton")
    hdr:SetScript("OnDragStart", function()
        if not S().easyTankLocked then f:StartMoving() end
    end)
    hdr:SetScript("OnDragStop", function()
        f:StopMovingOrSizing()
        local p, _, rp, x, y = f:GetPoint(1)
        if MonraScale then x, y = MonraScale.ToSaved(f, x, y) end
        S().easyTankPos = { point = p, relPoint = rp, x = x, y = y }
    end)
    f.header = hdr
    f.headerBg = hdr:CreateTexture(nil, "BACKGROUND")
    f.headerBg:SetAllPoints()

    f.titleText = hdr:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.titleText:SetPoint("LEFT", 10, 0)
    f.titleText:SetPoint("RIGHT", -68, 0)
    f.titleText:SetJustifyH("LEFT")
    f.titleText:SetWordWrap(false)

    f.closeBtn = makeCloseGlyphBtn(hdr, 18, function()
        f:Hide()
        updateLocatorState()
    end, L.ET_CLOSE_TIP)
    f.closeBtn:SetPoint("RIGHT", -3, 0)

    -- (icons, not letters)
    local function iconOn(b, texture)
        b.icon = b:CreateTexture(nil, "OVERLAY")
        b.icon:SetPoint("CENTER")
        b.icon:SetSize(16, 16)
        b.icon:SetTexture(texture)
        return b
    end
    local LOCKED, UNLOCKED = "Interface\\Buttons\\LockButton-Locked-Up", "Interface\\Buttons\\LockButton-Unlocked-Up"

    f.resetBtn = makeFlatBtn(hdr, 18, 18, "", function()
        if hereID then
            resetRun(hereID, getRun().zone)
            manualFloor = nil
            ET.RefreshAll()
        end
    end, 10)
    iconOn(f.resetBtn, "Interface\\Buttons\\UI-RefreshButton")
    f.resetBtn:SetPoint("RIGHT", -24, 0)
    f.resetBtn.tipFn = function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText(L.ET_RESET_RUN_TIP)
        GameTooltip:Show()
    end

    f.lockBtn = makeFlatBtn(hdr, 18, 18, "", function(self)
        local locked = not S().easyTankLocked
        S().easyTankLocked = locked
        self:SetSelected(locked)
        self.icon:SetTexture(locked and LOCKED or UNLOCKED)
        ns.say("Dungeon Map GPS: " .. (locked and L.ET_LOCKED or L.ET_UNLOCKED))
    end, 10)
    iconOn(f.lockBtn, s.easyTankLocked and LOCKED or UNLOCKED)
    f.lockBtn:SetPoint("RIGHT", -45, 0)
    f.lockBtn.tipFn = function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText(L.ET_LOCK_TIP)
        GameTooltip:Show()
    end

    f.wingBar = CreateFrame("Frame", nil, f)
    f.wingBar:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 0, -2)
    f.wingBar:SetPoint("TOPRIGHT", hdr, "BOTTOMRIGHT", 0, -2)
    f.wingBar:SetHeight(20)
    f.wingBar:Hide()
    f.wingBtns = {}

    -- The "next" card: a stripe and a soft sheen, the boss's face and name, the tank's advice under them.
    local ban = CreateFrame("Frame", nil, f)
    ban:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 0, -2)
    ban:SetPoint("TOPRIGHT", hdr, "BOTTOMRIGHT", 0, -2)
    ban:SetHeight(CARD_H)
    f.banner = ban
    f.bannerBg = ban:CreateTexture(nil, "BACKGROUND")
    f.bannerBg:SetAllPoints()
    local sheen = ban:CreateTexture(nil, "BACKGROUND", nil, 1)
    sheen:SetPoint("TOPLEFT")
    sheen:SetPoint("TOPRIGHT")
    sheen:SetHeight(24)
    sheen:SetColorTexture(1, 1, 1, 1)
    if sheen.SetGradient and CreateColor then
        pcall(sheen.SetGradient, sheen, "VERTICAL", CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, 0.06))
    else
        sheen:SetColorTexture(1, 1, 1, 0.02)
    end
    f.stripe = ban:CreateTexture(nil, "BORDER")
    f.stripe:SetPoint("TOPLEFT")
    f.stripe:SetPoint("BOTTOMLEFT")
    f.stripe:SetWidth(3)
    f.bannerLine = ban:CreateTexture(nil, "ARTWORK")
    f.bannerLine:SetPoint("BOTTOMLEFT")
    f.bannerLine:SetPoint("BOTTOMRIGHT")
    f.bannerLine:SetHeight(1)

    local function stepBtn(lbl, x, delta)
        local b = makeFlatBtn(ban, 22, 18, lbl, function()
            if not (hereID and gpsView.route) then return end
            local eval = evaluateRoute(hereID, gpsView.route, gpsView.floor)
            local steps = eval.steps
            if #steps == 0 then return end
            local cur = eval.targetIdx or 1
            local nxt = cur + delta
            while nxt >= 1 and nxt <= #steps and steps[nxt].kind == "start" do
                nxt = nxt + delta
            end
            nxt = math.max(1, math.min(#steps, nxt))
            getRun().stepOverride = nxt
            manualFloor = steps[nxt].floor
            ET.RefreshAll()
        end, 12)
        b:SetPoint("TOPRIGHT", x, -5)
        return b
    end
    f.stepPrev = stepBtn("<", -30, -1)
    f.stepNext = stepBtn(">", -6, 1)
    for b, tip in pairs({ [f.stepPrev] = L.ET_PREV_TIP, [f.stepNext] = L.ET_NEXT_TIP }) do
        b.tipFn = function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText(tip)
            GameTooltip:Show()
        end
    end

    local function line(template, rightInset)
        local fs = ban:CreateFontString(nil, "OVERLAY", template)
        fs:SetPoint("TOPLEFT", 12, -8)
        fs:SetPoint("RIGHT", ban, "RIGHT", -rightInset, 0)
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
        return fs
    end
    f.eyebrow = line("GameFontNormalSmall", 58)
    f.nextTitle = line("GameFontNormal", 8)
    f.nextSub = line("GameFontHighlightSmall", 8)

    local box = CreateFrame("Frame", nil, ban)
    box:SetPoint("BOTTOMLEFT", 9, 6)
    box:SetPoint("BOTTOMRIGHT", -5, 6)
    box:SetHeight(36)
    box:Hide()
    f.tankBox = box
    local boxBg = box:CreateTexture(nil, "BACKGROUND")
    boxBg:SetAllPoints()
    f.tankBg = boxBg -- (coloured with the theme)
    local badge = box:CreateTexture(nil, "ARTWORK")
    badge:SetPoint("LEFT", 6, 0)
    badge:SetSize(36, 14)
    badge:SetColorTexture(1, 0.76, 0.28, 1)
    f.tankBadge = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.tankBadge:SetPoint("CENTER", badge, "CENTER", 0, 0)
    f.tankBadge:SetTextColor(0.13, 0.08, 0.01)
    f.tankBadge:SetShadowColor(0, 0, 0, 0)
    f.tankBadge:SetText("TANK")
    f.nextTank = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.nextTank:SetPoint("LEFT", 49, 0)
    f.nextTank:SetJustifyH("LEFT")
    f.nextTank:SetWordWrap(true)

    ban:SetScript("OnSizeChanged", function(_, width)
        if width ~= f.cardWidth then layoutCard() end -- (a new width wraps the advice differently)
    end)

    local foot = CreateFrame("Frame", nil, f)
    foot:SetPoint("BOTTOMLEFT", 4, 4)
    foot:SetPoint("BOTTOMRIGHT", -18, 4)
    foot:SetHeight(20)

    f.foot, f.floorBtns, f.pips = foot, {}, {}

    f.floorText = foot:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.floorText:SetPoint("LEFT", 44, 0)
    f.floorText:SetPoint("RIGHT", -46, 0)
    f.floorText:SetJustifyH("LEFT")
    f.floorText:SetWordWrap(false)

    f.progText = foot:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f.progText:SetPoint("RIGHT", -2, 0)

    local port = CreateFrame("Frame", nil, f)
    port:SetPoint("TOPLEFT", ban, "BOTTOMLEFT", 4, -4)
    port:SetPoint("BOTTOMRIGHT", foot, "TOPRIGHT", 12, 4)
    port:SetClipsChildren(true)
    port:EnableMouse(true)
    port:EnableMouseWheel(true)
    port:SetScript("OnSizeChanged", layoutGPSMap)
    f.port = port

    local bgTex = port:CreateTexture(nil, "BACKGROUND")
    bgTex:SetAllPoints()
    bgTex:SetColorTexture(0.06, 0.05, 0.04, 1)

    local page = CreateFrame("Frame", nil, port)
    f.page = page
    for i = 1, 12 do
        gpsView.tiles[i] = page:CreateTexture(nil, "ARTWORK")
    end
    f.singleTex = page:CreateTexture(nil, "ARTWORK")
    f.singleTex:Hide()

    f.creditText = port:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.creditText:SetPoint("TOPRIGHT", -4, -3)
    f.creditText:SetText(FAN_CREDIT)
    f.creditText:SetAlpha(0.8)
    f.creditText:Hide()

    f.posText =port:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.posText:SetPoint("BOTTOMLEFT", 4, 3)
    f.posText:SetPoint("BOTTOMRIGHT", -4, 3)
    f.posText:SetJustifyH("LEFT")
    f.posText:SetWordWrap(false)
    f.posText:Hide()

    f.noArtText = port:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.noArtText:SetPoint("CENTER")
    f.noArtText:SetText(L.ET_NO_ART)
    f.noArtText:Hide()

    f.routeLayer = createOverlayPool(page, 6)

    local arrowHost = CreateFrame("Frame", nil, page)
    arrowHost:SetAllPoints(page)
    arrowHost:SetFrameLevel((page:GetFrameLevel() or 1) + 40)
    -- "You are here": a dark halo under a bright green arrow, so it stands out over the route lines.
    local halo = arrowHost:CreateTexture(nil, "OVERLAY", nil, 6)
    halo:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")
    halo:SetSize(20, 20)
    halo:SetVertexColor(0, 0, 0, 0.35)
    halo:Hide()
    local arrow = arrowHost:CreateTexture(nil, "OVERLAY", nil, 7)
    arrow:SetTexture("Interface\\Minimap\\MinimapArrow")
    arrow:SetSize(17, 17)
    arrow:SetVertexColor(0.3, 1, 0.4, 1)
    arrow:Hide()
    f.playerArrow = arrow

    -- The game's own unit frame draws you even where coordinates are hidden.
    local okN, native = pcall(CreateFrame, "UnitPositionFrame", nil, arrowHost)
    if okN and native then
        native:SetAllPoints(page)
        native:EnableMouse(false)
        native:Hide()
        f.nativeArrow = native
    end

    port:SetScript("OnMouseWheel", function(_, delta)
        local z = math.max(1, math.min(5, gpsView.zoom * (delta > 0 and 1.2 or 0.83)))
        gpsView.zoom = z
        if z == 1 then gpsView.ox, gpsView.oy = 0, 0 end
        layoutGPSMap()
    end)
    local dragStart
    port:SetScript("OnMouseDown", function(_, btn)
        if btn == "LeftButton" then
            local now = GetTime()
            if port.lastClick and now - port.lastClick < 0.32 then
                port.lastClick = nil
                gpsView.zoom, gpsView.ox, gpsView.oy = 1, 0, 0
                layoutGPSMap()
                return
            end
            port.lastClick = now
            local cx, cy = GetCursorPosition()
            local es = port:GetEffectiveScale()
            dragStart = { x = cx / es, y = cy / es }
        elseif btn == "RightButton" then
            gpsView.zoom, gpsView.ox, gpsView.oy = 1, 0, 0
            manualFloor = nil
            ET.RefreshAll()
        end
    end)
    port:SetScript("OnMouseUp", function() dragStart = nil end)
    -- Footer note under the map: only touch the font string when the text really changes.
    local function setPosText(txt)
        if txt then
            if f.posTextValue ~= txt then
                f.posText:SetText(txt)
                f.posTextValue = txt
            end
            f.posText:Show()
        else
            f.posText:Hide()
        end
    end

    port:SetScript("OnUpdate", perfed("dungeon map view", function(_, dt)
        if dragStart then
            if not IsMouseButtonDown("LeftButton") then
                dragStart = nil
            else
                local cx, cy = GetCursorPosition()
                local es = port:GetEffectiveScale()
                local nx, ny = cx / es, cy / es
                gpsView.ox = gpsView.ox + (nx - dragStart.x)
                gpsView.oy = gpsView.oy + (ny - dragStart.y)
                dragStart.x, dragStart.y = nx, ny
                layoutGPSMap(true)
            end
        end
        -- Every frame: ease the shown arrow toward the latest position and direction, so it slides instead of
        -- stepping (and single noisy fixes are softened).
        if f.tgtU and f.dispU and arrow:IsShown() then
            local k = math.min(1, dt * 8)
            f.dispU = f.dispU + (f.tgtU - f.dispU) * k
            f.dispV = f.dispV + (f.tgtV - f.dispV) * k
            local pw, ph = page:GetWidth() or 0, page:GetHeight() or 0
            local ax, ay = f.dispU * pw, -f.dispV * ph
            if not f.arrowX or math.abs(ax - f.arrowX) + math.abs(ay - f.arrowY) > 0.05 then
                arrow:ClearAllPoints()
                arrow:SetPoint("CENTER", page, "TOPLEFT", ax, ay)
                f.arrowX, f.arrowY = ax, ay
            end
            local tr = f.tgtRot
            if tr and arrow.SetRotation then
                local cur = f.dispRot or tr
                local diff = (tr - cur + math.pi) % (2 * math.pi) - math.pi
                cur = cur + diff * math.min(1, dt * 10)
                if f.dispRot ~= cur then
                    arrow:SetRotation(cur)
                    f.dispRot = cur
                end
            end
        end
        f.locWait = (f.locWait or 0) + dt
        if f.locWait >= 0.1 then
            f.locWait = 0
            local pw, ph = page:GetWidth() or 0, page:GetHeight() or 0
            if hereID and pw > 0 and ph > 0 then
                -- You changed floor on the game's map: follow you (a manual floor pick stays until then) and
                -- remember where the floors meet.
                if f.pfInst ~= hereID then f.pfInst, f.lastPF = hereID, nil end
                local _, pfNow = playerMapInfo(hereID)
                if pfNow and pfNow ~= f.lastPF then
                    local was = f.lastPF
                    f.lastPF = pfNow
                    if was then learnStairs(hereID, was, pfNow) end
                    if pfNow ~= currentFloor or was then
                        currentFloor, manualFloor = pfNow, nil
                        ET.RefreshAll(false)
                    end
                end
                local u, v, heading, why, walkRot = getProjectedPlayerPos(hereID, gpsView.floor)
                if u and v then
                    if not f.haloAnchored then
                        halo:ClearAllPoints()
                        halo:SetPoint("CENTER", arrow, "CENTER")
                        f.haloAnchored = true
                    end
                    halo:Show()
                    -- The arrow glides to this target every frame (below). A new floor, a first fix or a big jump
                    -- (a teleport) moves it at once.
                    if f.trkFloor ~= gpsView.floor then
                        f.trkU, f.trkV, f.moveRot, f.trkFloor = nil, nil, nil, gpsView.floor
                        f.dispU = nil
                    end
                    local jumpU, jumpV = (u - (f.dispU or u)) * PIC_W, (v - (f.dispV or v)) * PIC_H
                    if not f.dispU or not arrow:IsShown() or jumpU * jumpU + jumpV * jumpV > 120 * 120 then
                        f.dispU, f.dispV = u, v
                    end
                    f.tgtU, f.tgtV = u, v
                    -- The arrowhead points where you are walking: from the locator's velocity when it has one;
                    -- otherwise from the last reference point on the map (kept until you have moved some pixels).
                    -- Standing still keeps the last direction; before any movement it is the way the character faces.
                    if walkRot then
                        f.moveRot = walkRot
                        f.trkU, f.trkV = u, v
                    elseif f.trkU then
                        local mx, my = (u - f.trkU) * PIC_W, (v - f.trkV) * PIC_H
                        if mx * mx + my * my >= 64 then
                            -- screen y grows downward, SetRotation turns counter-clockwise from "up"
                            f.moveRot = atan2(-mx, -my)
                            f.trkU, f.trkV = u, v
                        end
                    else
                        f.trkU, f.trkV = u, v
                    end
                    f.tgtRot = f.moveRot or heading
                    if not arrow:IsShown() then
                        arrow:ClearAllPoints()
                        arrow:SetPoint("CENTER", page, "TOPLEFT", f.dispU * pw, -f.dispV * ph)
                        f.arrowX, f.arrowY = f.dispU * pw, -f.dispV * ph
                        f.dispRot = f.tgtRot
                        if f.dispRot and arrow.SetRotation then arrow:SetRotation(f.dispRot) end
                    end
                    arrow:Show()
                    if f.nativeArrow then f.nativeArrow:Hide() end
                    setPosText(nil)
                else
                    arrow:Hide()
                    halo:Hide()
                    local native = f.nativeArrow
                    local mapID, pf
                    if native then mapID, pf = playerMapInfo(hereID) end
                    if native and mapID then
                        if not pf or pf == gpsView.floor then
                            local okA = true
                            if native.map ~= mapID then
                                okA = pcall(function()
                                    native:SetUiMapID(mapID)
                                    native:ClearUnits()
                                    native:AddUnit("player", "Interface\\Minimap\\MinimapArrow", 17, 17, 0.3, 1, 0.4, 1, 7, true)
                                    native:FinalizeUnits()
                                end)
                                native.map = okA and mapID or nil
                            end
                            if okA then
                                native:Show()
                                setPosText(nil)
                            else
                                native:Hide()
                                setPosText("|cffffb040native arrow failed|r")
                            end
                        else
                            native:Hide()
                            setPosText("|cffffb040" .. (L.ET_ON_FLOOR:format(pf)) .. "|r")
                        end
                    else
                        if native then native:Hide() end
                        setPosText("|cffffb040" .. (why or "?") .. "|r")
                    end
                end
            else
                arrow:Hide()
                halo:Hide()
                if f.nativeArrow then f.nativeArrow:Hide() end
                setPosText(nil)
            end
        end
    end))

    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(14, 14)
    grip:SetPoint("BOTTOMRIGHT", -2, 2)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:SetScript("OnMouseDown", function()
        if not S().easyTankLocked then
            f.sizing = true
            f:StartSizing("RIGHT") -- (width only: the height follows the map picture)
        end
    end)
    grip:SetScript("OnMouseUp", function()
        f:StopMovingOrSizing()
        f.sizing = nil
        S().easyTankSize = { w = math.floor(f:GetWidth() + 0.5) }
        ET.RefreshAll(false)
    end)

    f:Hide()
    gpsFrame = f
    applyGPSTheme()
    return f
end

---------------------------------------------------------------------------
-- Public Refresh & State Sync
---------------------------------------------------------------------------

-- The trash warning of the dungeon, or of the wing you are in, once a run. A wing not recognised yet says
-- nothing rather than warn about another one's monks.
local function warnTrash(instID, run)
    if not isEnabled() then return end
    local base = getBaseRoute(instID)
    if not base or (base.wings and not activeWingId) then return end
    local route = getActiveRoute(instID, activeWingId)
    local first = route and route.steps and route.steps[1]
    local text = first and first.tank
    if not text then return end
    if type(run.tankSaid) ~= "table" then run.tankSaid = {} end
    if run.tankSaid[text] then return end
    run.tankSaid[text] = true
    ns.say(L.ET_TANK_TIP:format(text))
end

local function syncInstanceState()
    local id, name = instanceInfo()
    local run = getRun()
    if not id then
        if hereID then
            run.leftAt = run.leftAt or time()
        end
        hereID, hereName, activeWingId, currentFloor, manualFloor = nil, nil, nil, nil, nil
    else
        if run.map ~= id or runExpired(run) then
            resetRun(id, nil)
        else
            run.leftAt = nil
        end
        if hereID ~= id then
            hereID, hereName = id, name
            activeWingId = detectWingFromEnvironment(id)
            currentFloor = detectFloorFromSubZone(id)
            manualFloor = nil
            gpsView.zoom, gpsView.ox, gpsView.oy = 1, 0, 0
        else
            local detectedWing = detectWingFromEnvironment(id)
            if detectedWing and not activeWingId then activeWingId = detectedWing end
            local df = detectFloorFromSubZone(id)
            if df and df ~= currentFloor then
                currentFloor = df
                manualFloor = nil
            end
        end
        warnTrash(id, getRun())
    end
end

function ET.RefreshAll(forceShowGPS)
    syncInstanceState()
    if hereID and gpsEnabled() and getActiveRoute(hereID, activeWingId, manualFloor or currentFloor) then
        buildGPSFrame()
        if forceShowGPS ~= false then
            gpsFrame:Show()
            renderGPSContent()
        elseif gpsFrame:IsShown() then
            renderGPSContent()
        end
    elseif gpsFrame then
        gpsFrame:Hide()
    end
    updateLocatorState()
    openMapRedraw()
    refreshEditorToolbar()
end

-- Shows a dungeon boss on the Dungeon Map: opens it on the boss's floor with the boss as the next target. True when
-- the route of the dungeon you are in knows that boss (by NPC id, else by name).
function ET.ShowBoss(npcID, name)
    if not (hereID and gpsEnabled()) then return false end
    local base = getBaseRoute(hereID)
    if not base then return false end
    local wanted = name and normName(name) or nil
    local function find(route)
        for i, st in ipairs(route and route.steps or {}) do
            if st.kind == "boss" and (isStepNPC(st, npcID)
                or (wanted and st.name and normName(st.name) == wanted)) then
                return i, st
            end
        end
    end
    local route = getActiveRoute(hereID, activeWingId, manualFloor or currentFloor)
    local idx, step = find(route)
    if not idx then
        for _, w in ipairs(base.wings or {}) do
            idx, step = find(getActiveRoute(hereID, w.id))
            if idx then
                activeWingId = w.id
                break
            end
        end
    end
    if not idx then return false end
    manualFloor = step.floor or manualFloor
    getRun().stepOverride = idx
    ET.RefreshAll(true)
    return true
end

-- Where a dungeon boss stands, for addons that draw a piece of the map themselves (Who Won That's loot book): the
-- floor, the spot on it (0..1 over the picture) and the picture's files. Found by NPC id, else by name, in any
-- dungeon or wing the routes know. Nil when no route has that boss or the dungeon has no map picture.
-- { instID, dungeon, floor, floorName, x, y, tip, mode = "fan" (3 x 2 pictures) | "tiles" (4 x 3 pictures of 256
--   pixels over a 1002 x 668 map) | "single" (one picture, cut at texRight / texBottom), files = { ... }, credit }
function ET.BossMap(npcID, name)
    local routes = ns.EasyTankRoutes
    if type(routes) ~= "table" or not (type(npcID) == "number" or type(name) == "string") then return nil end
    local wanted = type(name) == "string" and normName(name) or nil
    local function search(byName)
        for instID, base in pairs(routes) do
            if type(instID) == "number" and type(base) == "table" then
                local parts = { base }
                for _, w in ipairs(base.wings or {}) do parts[#parts + 1] = w end
                for _, part in ipairs(parts) do
                    for _, st in ipairs(part.steps or {}) do
                        if st.kind == "boss" and (byName and wanted and st.name and normName(st.name) == wanted
                            or not byName and isStepNPC(st, npcID)) then
                            return instID, base, st
                        end
                    end
                end
            end
        end
    end
    local instID, base, step = search(false)
    if not instID then instID, base, step = search(true) end
    if not instID then return nil end
    local floors, mode = getDungeonFloors(instID)
    local index = step.floor or 1
    local f = floors and floors[index]
    if not f then return nil end
    local files
    if mode == "fan" then
        files = f.fanTiles
    elseif mode == "tiles" then
        files = f.tiles
    elseif f.singleTexture then
        files = { f.singleTexture }
    end
    if type(files) ~= "table" or #files == 0 then return nil end
    return {
        instID = instID, dungeon = base.name, floor = index, floorName = f.name, x = step.x, y = step.y, tip = step.tip,
        mode = mode, files = files, texRight = f.texRight, texBottom = f.texBottom, picW = PIC_W, picH = PIC_H,
        credit = mode == "fan" and FAN_CREDIT or nil,
    }
end

-- whether there is a GPS window to show or hide here
function ET.HasWindow()
    return S().easyTank and hereID and gpsFrame and true or false
end

function ET.ToggleGPS()
    local s = S()
    if not s.easyTank then
        s.easyTank = true
        ns.say("Dungeon Map " .. L.MSG_ON)
        ET.RefreshAll(true)
        if ns.QT_SettingsChanged then ns.QT_SettingsChanged() end
        return
    end
    if hereID and gpsFrame then
        if gpsFrame:IsShown() then
            gpsFrame:Hide()
        else
            gpsFrame:Show()
            renderGPSContent()
        end
        updateLocatorState()
    else
        s.easyTank = false
        ns.say("Dungeon Map " .. L.MSG_OFF)
        ET.RefreshAll()
        if ns.QT_SettingsChanged then ns.QT_SettingsChanged() end
    end
end

function ET.ResetPosition()
    local s = S()
    s.easyTankPos = nil
    s.easyTankSize = nil
    if gpsFrame then
        gpsFrame:SetSize(DEFAULT_W, DEFAULT_H)
        placeDefault(gpsFrame)
        fitWindow()
        layoutGPSMap()
    end
end

---------------------------------------------------------------------------
-- Events (Combat Log, Encounters, Unit Inspect, Subzone, Reset)
---------------------------------------------------------------------------

local function guidInfo(guid)
    if isSecret(guid) or type(guid) ~= "string" then return nil end
    local kind, _, _, _, zone, npc = strsplit("-", guid)
    if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
    return tonumber(npc), zone
end

local function markKilled(npcID, name)
    if not hereID then return end
    local route = getActiveRoute(hereID, activeWingId, manualFloor or currentFloor)
    if not route then return end
    local run = getRun()
    if run.map ~= hereID then resetRun(hereID, nil); run = getRun() end
    local nKey = name and ("n:" .. normName(name)) or nil
    local changed = false

    local function mark(key)
        if not run.killed[key] then
            run.killed[key] = true
            changed = true
        end
    end
    local function hit(entry)
        if isStepNPC(entry, npcID) or (nKey and entry.name and ("n:" .. normName(entry.name)) == nKey) then
            if entry.npcID then mark(entry.npcID) end
            if entry.name then mark("n:" .. normName(entry.name)) end
            return true
        end
    end

    for _, st in ipairs(route.steps or {}) do
        if hit(st) and run.stepOverride ~= nil then
            run.stepOverride = nil
            changed = true
        end
    end
    for _, br in ipairs(route.branches or {}) do
        hit(br)
    end
    -- Only redraw when something new was recorded: mousing over a corpse fires this constantly.
    if changed then
        ET.RefreshAll(false)
    end
end

local function inspectUnit(unit)
    if not hereID then return end
    local guid = UnitGUID(unit)
    local npcID, zone = guidInfo(guid)
    if not npcID then return end
    local run = getRun()
    if run.map == hereID and zone then
        if run.zone and run.zone ~= zone then
            resetRun(hereID, zone)
            ET.RefreshAll(false)
        elseif not run.zone then
            run.zone = zone
        end
    end
    local dead = UnitIsDead(unit)
    if not isSecret(dead) and dead then
        -- Corpses get moused over, targeted and re-reported by health events again and again: check each once.
        if checkedDead[guid] then return end
        checkedDead[guid] = true
        local uname = safeStr(UnitName(unit))
        markKilled(npcID, uname)
    end
end

-- A quest NPC close by (target or mouseover, within duel range: about 10 yards) is remembered where you stand,
-- when the locator knows your position on a floor that is certain (the game's map or the subzone says which).
local LEARN_EVERY = 4   -- seconds between two sightings of one unit
local learnedAt = {}    -- GUID -> time

local function learnUnit(unit)
    if not (hereID and UnitExists(unit)) then return end
    local guid = UnitGUID(unit)
    local npcID = guidInfo(guid)
    if not (npcID and questNeeds()[npcID]) then return end
    local now = GetTime()
    if learnedAt[guid] and now - learnedAt[guid] < LEARN_EVERY then return end
    local okD, near = pcall(CheckInteractDistance, unit, 3)
    if not okD or isSecret(near) or not near then return end
    local _, fl = playerMapInfo(hereID)
    fl = fl or currentFloor
    if not fl then
        local floors = getDungeonFloors(hereID)
        if floors and #floors == 1 then fl = 1 end
    end
    if not fl then return end
    local u, v = getProjectedPlayerPos(hereID, fl)
    if not (u and v) then return end
    learnedAt[guid] = now
    if rememberSpot(hereID, npcID, safeStr(UnitName(unit)), fl, u, v) then
        if ET.OnSpotLearned then pcall(ET.OnSpotLearned, hereID, npcID, fl, u, v) end
        ET.RefreshAll(false)
    end
end

local resetPattern = _G.INSTANCE_RESET_SUCCESS
    and ("^" .. _G.INSTANCE_RESET_SUCCESS:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%s", ".+") .. "$")
    or nil

local questRedrawPending = false
-- Opening the world map (M) inside a dungeon with a known route also brings up the Dungeon Map GPS if it was
-- closed. The world map itself always opens normally: it is never hidden or replaced.
local mapKeyHooked = false
local function hookMapKey()
    if mapKeyHooked or not (_G.WorldMapFrame and _G.WorldMapFrame.HookScript) then return end
    mapKeyHooked = true
    _G.WorldMapFrame:HookScript("OnShow", function()
        syncInstanceState()
        if not (hereID and gpsEnabled() and getActiveRoute(hereID, activeWingId, manualFloor or currentFloor)) then return end
        buildGPSFrame()
        if not gpsFrame:IsShown() then
            gpsFrame:Show()
            renderGPSContent()
            updateLocatorState()
        end
    end)
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("ZONE_CHANGED")
ev:RegisterEvent("ZONE_CHANGED_INDOORS")
ev:RegisterEvent("ZONE_CHANGED_NEW_AREA")
ev:RegisterEvent("ENCOUNTER_END")
ev:RegisterEvent("BOSS_KILL")
ev:RegisterEvent("PLAYER_TARGET_CHANGED")
ev:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
ev:RegisterEvent("NAME_PLATE_UNIT_ADDED")
ev:RegisterEvent("QUEST_LOG_UPDATE")
ev:RegisterEvent("CHAT_MSG_SYSTEM")
if ev.RegisterUnitEvent then
    pcall(ev.RegisterUnitEvent, ev, "UNIT_HEALTH", "target", "mouseover")
end

ev:SetScript("OnEvent", perfed("dungeon map events", function(_, event, arg1, arg2, _, _, arg5, arg6)
    if event == "PLAYER_LOGIN" then
        initOpenMapBridge()
        hookMapKey()
        ET.RefreshAll()
        -- A quest NPC targeted from afar is learned once you walk up to it.
        if C_Timer and C_Timer.NewTicker then
            C_Timer.NewTicker(1, perfed("dungeon map learn", function()
                if hereID and isEnabled() then learnUnit("target") end
            end))
        end
        return
    end
    if event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then
        ET.RefreshAll()
        return
    end
    if event == "ZONE_CHANGED" or event == "ZONE_CHANGED_INDOORS" then
        if hereID then
            local changed = false
            local dw = detectWingFromEnvironment(hereID)
            if dw and dw ~= activeWingId then
                activeWingId = dw
                manualFloor = nil
                changed = true
            end
            local df = detectFloorFromSubZone(hereID)
            if df and df ~= currentFloor then
                currentFloor = df
                manualFloor = nil
                changed = true
            end
            -- Subzone text changes often while walking: redraw only when the wing or floor really changed.
            if changed then ET.RefreshAll(false) end
        end
        return
    end
    if event == "QUEST_LOG_UPDATE" then
        if not isEnabled() then return end
        -- Bursts of this event: one redraw shortly after the last.
        if questRedrawPending then return end
        questRedrawPending = true
        needCache = nil
        C_Timer.After(0.2, function()
            questRedrawPending = false
            if not isEnabled() then return end
            -- Only the quest marks depend on the quest log: skip the redraw unless one of them changed.
            needCache = nil
            local layer = gpsFrame and gpsFrame.routeLayer
            if gpsFrame and gpsFrame:IsShown() and layer and layer.route
                and routeSignature(layer.route) ~= layer.branchSig then
                renderGPSContent()
            end
            if omPool and omPool:IsShown() and omPool.route
                and routeSignature(omPool.route) ~= omPool.branchSig then
                openMapRedraw()
            end
        end)
        return
    end
    if not isEnabled() then return end

    if event == "CHAT_MSG_SYSTEM" then
        -- Instance reset messages arrive outside the dungeon, so no hereID gate here.
        local msg = resetPattern and safeStr(arg1)
        if msg and msg:match(resetPattern) then
            resetRun(hereID, nil)
            ET.RefreshAll(false)
        end
        return
    end
    if not hereID then return end

    if event == "ENCOUNTER_END" then
        if safeNum(arg5) == 1 then
            local encName = safeStr(arg2)
            if encName then markKilled(nil, encName) end
            if type(arg6) == "table" then
                for k in pairs(arg6) do
                    local id = tonumber(k)
                    if id then markKilled(id, nil) end
                end
            end
        end
    elseif event == "BOSS_KILL" then
        markKilled(nil, safeStr(arg2))
    elseif event == "PLAYER_TARGET_CHANGED" then
        learnUnit("target")
        inspectUnit("target")
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        learnUnit("mouseover")
        inspectUnit("mouseover")
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        inspectUnit(arg1)
    elseif event == "UNIT_HEALTH" then
        -- Fires constantly in combat: only a dead unit is interesting here.
        local dead = UnitIsDead(arg1)
        if not isSecret(dead) and dead then inspectUnit(arg1) end
    end
end))

---------------------------------------------------------------------------
-- Slash Commands: /dungeonmap, /dm
---------------------------------------------------------------------------

SLASH_EASYTANK1 = "/dungeonmap"
SLASH_EASYTANK2 = "/dm"
SlashCmdList.EASYTANK = function(msg)
    local cmd = (msg or ""):lower():match("^%s*(%S*)") or ""
    if cmd == "edit" then
        if not S().easyTank then
            S().easyTank = true
            ET.RefreshAll()
            if ns.QT_SettingsChanged then ns.QT_SettingsChanged() end
        end
        editorActive = not editorActive
        if hereID and not editorState.instID then
            local route = getActiveRoute(hereID, activeWingId, manualFloor or currentFloor)
            editorState.instID = hereID
            editorState.wingID = route and route.wing and route.wing.id
            editorState.floor = gpsView.floor or 1
        end
        buildEditorToolbar()
        refreshEditorToolbar()
    elseif cmd == "pos" then
        local loc = _G.DungeonNavLocator
        ns.say("Dungeon Map pos: instance " .. tostring(hereID) .. ", floor " .. tostring(gpsView.floor)
            .. ", DungeonNav " .. (type(loc) == "table" and "yes" or "no")
            .. ", bounds " .. ((hereID and ns.EasyTankBounds and ns.EasyTankBounds[hereID]) and "yes" or "NO"))
        local own = ns.EasyTankLocator
        if own then
            local ox, oy, oz, om = own.Get()
            ns.say(("Locator: running=%s fix=%s %s %s rms=%s status=%s"):format(tostring(own.IsRunning()),
                tostring(ox and math.floor(ox)), tostring(oy and math.floor(oy)), tostring(oz and math.floor(oz)),
                tostring(om and math.floor(om * 10) / 10), tostring(own.Status())))
        end
        local ok, a, b, c, d = pcall(UnitPosition or function() end, "player")
        ns.say(("UnitPosition: ok=%s %s, %s, %s, %s"):format(tostring(ok), tostring(a), tostring(b), tostring(c), tostring(d)))
        local u, v = nil, nil
        if hereID then u, v = getProjectedPlayerPos(hereID, gpsView.floor or 1) end
        ns.say("Projected: " .. tostring(u) .. ", " .. tostring(v))
    elseif cmd == "reset" then
        if hereID then
            resetRun(hereID, getRun().zone)
            manualFloor = nil
            ET.RefreshAll()
            ns.say(L.ET_RUN_RESET)
        else
            ET.ResetPosition()
            ns.say(L.ET_POS_RESET)
        end
    elseif cmd == "share" then
        -- Sharing learned quest NPC spots with the group and the guild (EasyTankShare.lua).
        local s = S()
        s.easyTankShare = (s.easyTankShare == false)
        ns.say(s.easyTankShare and L.ET_SHARE_ON or L.ET_SHARE_OFF)
    elseif cmd == "on" then
        S().easyTank = true
        ns.say("Dungeon Map " .. L.MSG_ON)
        ET.RefreshAll(true)
        if ns.QT_SettingsChanged then ns.QT_SettingsChanged() end
    elseif cmd == "off" then
        S().easyTank = false
        ns.say("Dungeon Map " .. L.MSG_OFF)
        ET.RefreshAll()
        if ns.QT_SettingsChanged then ns.QT_SettingsChanged() end
    else
        ET.ToggleGPS()
    end
end

if ns.Theme and ns.Theme.OnChange then
    ns.Theme.OnChange(function()
        if applyGPSTheme then applyGPSTheme() end
        if applyEditorTheme then applyEditorTheme() end
        if omEditBtn and omEditBtn.Paint then omEditBtn:Paint() end
    end)
end
