-- Quest Tracker Pro, talent plan: a Plan button on the game's talent window. In plan mode a click on a talent plans a
-- point instead of spending it, and the plan is drawn on the real talents (the order of each point). Plans are
-- presets per class, can be reordered in a panel beside the window, and can be spent by themselves, in order, when
-- a talent point is free. The rules are the game's (Forever grid): five points in a tree per row, one prerequisite
-- that must be full, the points you have.
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end
local L = ns.L
local QT = ns.QT
if type(QT) ~= "table" or QT.dbError or not QT.look then return end

local P = {}
ns.TalentPlan = P

local GRID, PER_TIER, BASE_LEVEL = 600, 5, 10
local ROW, PAD, GAP, WIDTH = 24, 8, 4, 300

local function quests() return ns.InitDB().quests end
local function enabled() return quests().talentPlan ~= false end

local function plain(value)
    if value == nil or (issecretvalue and issecretvalue(value)) then return nil end
    return value
end

local function call(f, ...)
    if type(f) ~= "function" then return nil end
    local ok, value = pcall(f, ...)
    if ok then return plain(value) end
end

local function say(text)
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffQuest Tracker Pro|r: " .. text) end
end

local lastWarn, lastWarnAt = nil, 0
local function warn(text)
    local now = GetTime and GetTime() or 0
    if text == lastWarn and now - lastWarnAt < 1 then return end
    lastWarn, lastWarnAt = text, now
    if UIErrorsFrame then UIErrorsFrame:AddMessage(text, 1, 0.3, 0.3) end
    say(text) -- (the talent window can cover the red text: the chat keeps it)
end

---------------------------------------------------------------------------
-- The tree: what the game's talent data says (C_Traits)
---------------------------------------------------------------------------
local model, modelConfig
local planning, tfFrame = false, nil -- plan mode on; the game's talent page (set when it is hooked)

local viewing -- the spec group the talent window shows (nil: the window is closed)

local function activeGroup()
    local spec = _G.C_SpecializationInfo
    return spec and call(spec.GetActiveSpecGroup) or 1
end

-- The group the plan is for: what the window shows (the other spec can be planned too), else the active one.
local function currentGroup() return viewing or activeGroup() end

local function configID()
    local spec = _G.C_SpecializationInfo
    local group = currentGroup()
    local id = spec and call(spec.GetCombatConfigIDForSpecGroup, group)
    if id then return id end
    if group == activeGroup() then
        return _G.C_ClassTalents and call(_G.C_ClassTalents.GetActiveConfigID) or nil
    end
end

local function nameIcon(traits, cid, info)
    local entryID = info.entryIDs and info.entryIDs[1]
    local entry = entryID and call(traits.GetEntryInfo, cid, entryID)
    local def = type(entry) == "table" and entry.definitionID and call(traits.GetDefinitionInfo, entry.definitionID)
    if type(def) ~= "table" then return nil, nil end
    -- (an override can be an empty string: the spell's own name and icon then)
    local name, icon = def.overrideName, def.overrideIcon
    if name == "" then name = nil end
    if icon == 0 then icon = nil end
    local spellID = def.spellID or def.overriddenSpellID
    if spellID and (not name or not icon) and _G.C_Spell then
        local s = call(_G.C_Spell.GetSpellInfo, spellID)
        if type(s) == "table" then name, icon = name or s.name, icon or s.iconID end
    end
    return name, icon, spellID
end

-- The first talent point comes at level 10, earlier by the rank of the legacy "Talented" talent (up to 5 ranks: from
-- level 5 when it is full). Read each time: it is learned while playing.
local function firstLevel()
    local legacy = _G.Constants and _G.Constants.LegacyConsts
    local traits = _G.C_Traits
    local rank = 0
    if legacy and legacy.LEGACY_TREE_ADVENTURE_ID and legacy.LEGACY_TREE_ADVENTURE_TALENTED_NODE_ID and traits
        and traits.GetConfigIDByTreeID then
        local cid = call(traits.GetConfigIDByTreeID, legacy.LEGACY_TREE_ADVENTURE_ID)
        local info = cid and call(traits.GetNodeInfo, cid, legacy.LEGACY_TREE_ADVENTURE_TALENTED_NODE_ID)
        if type(info) == "table" then rank = math.max(0, math.min(5, tonumber(plain(info.activeRank)) or 0)) end
    end
    return BASE_LEVEL - rank
end
P.FirstLevel = firstLevel

local function snap(delta) return math.floor(delta / GRID + 0.5) + 1 end

-- { cid, nodes = { [nodeID] = { tab, tier, column, max, prereq, name, icon } }, cap }
local function build()
    local traits = _G.C_Traits
    local cid = traits and configID()
    if not cid then return nil end
    local config = call(traits.GetConfigInfo, cid)
    if type(config) ~= "table" or type(config.treeIDs) ~= "table" then return nil end
    local raw = {}
    for _, treeID in ipairs(config.treeIDs) do
        for _, nodeID in ipairs(call(traits.GetTreeNodes, treeID) or {}) do
            local info = call(traits.GetNodeInfo, cid, nodeID)
            if type(info) == "table" and plain(info.posX) and plain(info.posY) then
                raw[#raw + 1] = { id = nodeID, x = info.posX, y = info.posY, max = info.maxRanks or 1,
                    group = info.groupIDs and info.groupIDs[1], edges = info.visibleEdges, info = info }
            end
        end
    end
    if #raw == 0 then return nil end
    -- (nodes far below the grid are not talents)
    local ys = {}
    for _, n in ipairs(raw) do ys[#ys + 1] = n.y end
    table.sort(ys)
    local cut
    for i = 2, #ys do
        if ys[i] - ys[i - 1] > GRID * 4 then cut = ys[i]; break end
    end
    local list = {}
    for _, n in ipairs(raw) do
        if not (cut and n.y >= cut) then list[#list + 1] = n end
    end
    -- the trees side by side: by their group, or by the gaps between columns
    local xs, seen = {}, {}
    for _, n in ipairs(list) do
        if not seen[n.x] then seen[n.x] = true; xs[#xs + 1] = n.x end
    end
    table.sort(xs)
    local clusterOf, minX, count = {}, { xs[1] }, 1
    for i, x in ipairs(xs) do
        if i > 1 and x - xs[i - 1] > GRID * 2.5 then count = count + 1; minX[count] = x end
        clusterOf[x] = count
    end
    local minY = list[1].y
    for _, n in ipairs(list) do if n.y < minY then minY = n.y end end

    local nodes = {}
    for _, n in ipairs(list) do
        local tab = clusterOf[n.x]
        local name, icon, spell = nameIcon(traits, cid, n.info)
        nodes[n.id] = { tab = tab, tier = snap(n.y - minY), column = snap(n.x - minX[tab]), max = n.max,
            name = name or "?", icon = icon, spell = spell, edges = n.edges }
    end
    -- one prerequisite each: the node that points at it (not a pair that points both ways)
    local pointsAt = {}
    for id, n in pairs(nodes) do
        for _, e in ipairs(n.edges or {}) do
            local target = e.targetNode and nodes[e.targetNode]
            if target then pointsAt[id .. ">" .. e.targetNode] = true end
        end
    end
    for id, n in pairs(nodes) do
        for _, e in ipairs(n.edges or {}) do
            local target = e.targetNode and nodes[e.targetNode]
            if target and not target.prereq then
                if not pointsAt[e.targetNode .. ">" .. id] or n.tier < target.tier then target.prereq = id end
            end
        end
    end
    for _, n in pairs(nodes) do n.edges = nil end
    return { cid = cid, nodes = nodes }
end

local function getModel()
    local cid = configID()
    if model and modelConfig ~= cid then model = nil end
    if not model then
        local ok, m = pcall(build)
        model = ok and m or nil
        modelConfig = cid
    end
    return model
end

local function liveRank(cid, nodeID)
    local info = call(_G.C_Traits.GetNodeInfo, cid, nodeID)
    return type(info) == "table" and plain(info.ranksPurchased) or 0
end

local function unspent(m)
    local traits = _G.C_Traits
    local total, found = 0, false
    for _, treeID in ipairs((call(traits.GetConfigInfo, m.cid) or {}).treeIDs or {}) do
        local currencies = call(traits.GetTreeCurrencyInfo, m.cid, treeID, false)
        for _, cur in ipairs(type(currencies) == "table" and currencies or {}) do
            total, found = total + (plain(cur.quantity) or 0), true
        end
    end
    if found then return total end
    return _G.GetUnspentTalentPoints and call(_G.GetUnspentTalentPoints, false, false) or 0
end

---------------------------------------------------------------------------
-- Plans: presets per class, each a list of node ids, one per point, in the order they are taken
---------------------------------------------------------------------------
-- A plan belongs to a class and to a spec group (the two talent sets of dual spec each have their own).
local function classKey(group)
    local _, class = UnitClass("player")
    return (class or "?") .. ":" .. tostring(group or currentGroup())
end

local function bookFor(group)
    local q = quests()
    q.talentPlans = q.talentPlans or {}
    local key = classKey(group)
    local b = q.talentPlans[key]
    if not b then
        b = { active = 1, list = {} }
        q.talentPlans[key] = b
    end
    if #b.list == 0 then b.list[1] = { name = L.TP_PRESET:format(1), steps = {} } end
    if not b.list[b.active] then b.active = 1 end
    return b
end

local function book() return bookFor(currentGroup()) end

local function current() local b = book() return b.list[b.active], b end

function P.Steps() return current().steps end

local reasons = { max = "TP_WHY_MAX", cap = "TP_WHY_CAP", tier = "TP_WHY_TIER", prereq = "TP_WHY_PREREQ",
    missing = "TP_WHY_MISSING" }

local function why(step, m)
    local text = L[reasons[step.why] or "TP_WHY_MISSING"]
    if step.why == "tier" then
        return text:format(step.need or 0)
    elseif step.why == "prereq" then
        local pre = m and step.prereq and m.nodes[step.prereq]
        return text:format(pre and pre.name or "?")
    end
    return text
end
P.Why = why

-- Walks the plan as the game would take it: what is already learned counts first, then each point in turn.
-- Every step gets state "done" (learned), "ok" (can be taken after the ones before it) or "bad" with a reason.
function P.Simulate(steps, snap)
    local m = getModel()
    if not m then return nil end
    local rank, live, tabPoints, total = {}, {}, {}, 0
    for id, n in pairs(m.nodes) do
        local r = snap and snap[id] or liveRank(m.cid, id)
        rank[id], live[id] = r, r
        tabPoints[n.tab] = (tabPoints[n.tab] or 0) + r
        total = total + r
    end
    local seen, out = {}, {}
    local first = firstLevel()
    local maxLevel = _G.GetMaxPlayerLevel and _G.GetMaxPlayerLevel() or 60
    -- (the same number of points in all: the legacy talent only brings the first ones sooner)
    local cap = math.max(0, maxLevel - BASE_LEVEL + 1)
    local doneCount = 0
    for i, id in ipairs(steps) do
        local n = m.nodes[id]
        local s = { node = id, level = first }
        out[i] = s
        if not n then
            s.state, s.why = "bad", "missing"
        else
            seen[id] = (seen[id] or 0) + 1
            s.rank, s.max = seen[id], n.max
            if seen[id] <= live[id] then
                s.state = "done"
            elseif rank[id] >= n.max then
                s.state, s.why = "bad", "max"
            elseif total >= cap then
                s.state, s.why = "bad", "cap"
            elseif (tabPoints[n.tab] or 0) < (n.tier - 1) * PER_TIER then
                s.state, s.why, s.need = "bad", "tier", (n.tier - 1) * PER_TIER - (tabPoints[n.tab] or 0)
            elseif n.prereq and rank[n.prereq] < m.nodes[n.prereq].max then
                s.state, s.why, s.prereq = "bad", "prereq", n.prereq
            else
                s.state = "ok"
                rank[id], tabPoints[n.tab], total = rank[id] + 1, (tabPoints[n.tab] or 0) + 1, total + 1
            end
        end
        -- (the level a point comes at counts the points really spent, whoever planned them)
        if s.state == "done" then
            doneCount = doneCount + 1
            s.level = first - 1 + doneCount
        elseif s.state == "ok" then
            s.level = first - 1 + total
        else
            s.level = first + total
        end
    end
    return out
end

local function badCount(res)
    local c = 0
    for _, s in ipairs(res or {}) do if s.state == "bad" then c = c + 1 end end
    return c
end

local function copy(steps)
    local out = {}
    for i, v in ipairs(steps) do out[i] = v end
    return out
end

local result, dirty = nil, true
local avail, availDirty = nil, true -- what a click could plan now ({ [nodeID] = true })
local function changed()
    dirty = true
    availDirty = true
    if P.Repaint then P.Repaint() end
end

-- A change is taken when it leaves the plan no worse than it was (the game too will not take back a point
-- another one stands on).
local function accept(new, why2)
    local m = getModel()
    local before, after = P.Simulate(current().steps), P.Simulate(new)
    if not after then return false end
    if badCount(after) > badCount(before) then
        warn(why2 or L.TP_NEEDED)
        return false
    end
    current().steps = new
    changed()
    return true
end

-- The talents a click would plan right now (as { [nodeID] = true }), for telling what a new point opens up.
local function plannable(m, steps)
    local out = {}
    local snap = {}
    for id in pairs(m.nodes) do snap[id] = liveRank(m.cid, id) end
    for id in pairs(m.nodes) do
        local try = {}
        for i, v in ipairs(steps) do try[i] = v end
        try[#try + 1] = id
        local res = P.Simulate(try, snap)
        local last = res and res[#res]
        if last and last.state == "ok" then out[id] = true end
    end
    return out
end

function P.Add(nodeID)
    P.Resume()
    local m = getModel()
    if not (m and m.nodes[nodeID]) then return false end
    local new = copy(current().steps)
    -- (points learned already count as the plan's first ones: a click always plans one more, never one that is there)
    local planned = 0
    for _, id in ipairs(new) do if id == nodeID then planned = planned + 1 end end
    local pad = liveRank(m.cid, nodeID) - planned
    if pad > 0 then
        local at = #new + 1
        for i, st in ipairs(P.Simulate(new) or {}) do
            if st.state ~= "done" then at = i; break end
        end
        for _ = 1, pad do table.insert(new, at, nodeID) end
    end
    new[#new + 1] = nodeID
    local res = P.Simulate(new)
    local last = res and res[#res]
    if not last then return false end
    if last.state == "bad" then
        warn(why(last, m))
        return false
    end
    local before = plannable(m, current().steps)
    current().steps = new
    local names = {}
    for id in pairs(plannable(m, new)) do
        if not before[id] then names[#names + 1] = m.nodes[id].name end
    end
    if #names > 0 then
        table.sort(names)
        local shown = #names > 4 and (table.concat(names, ", ", 1, 4) .. "...") or table.concat(names, ", ")
        say(L.TP_UNLOCKED:format(shown))
    end
    changed()
    return true
end

function P.Remove(index)
    P.Resume()
    local steps = current().steps
    if not steps[index] then return false end
    local new = copy(steps)
    table.remove(new, index)
    return accept(new)
end

function P.RemoveNode(nodeID)
    P.Resume()
    local steps = current().steps
    for i = #steps, 1, -1 do
        if steps[i] == nodeID then
            local new = copy(steps)
            table.remove(new, i)
            local m = getModel()
            local n = m and m.nodes[nodeID]
            return accept(new, L.TP_NEEDED_BY:format(n and n.name or "?"))
        end
    end
    warn(L.TP_NOT_PLANNED)
    return false
end

function P.Move(index, delta)
    local steps = current().steps
    local to = index + delta
    if not (steps[index] and steps[to]) then return false end
    local new = copy(steps)
    new[index], new[to] = new[to], new[index]
    return accept(new, L.TP_ORDER_BREAKS)
end

-- Puts the points in an order the game accepts, keeping the order wanted as far as it can be; what can never be
-- taken is dropped.
function P.AutoOrder()
    local steps = copy(current().steps)
    local out = {}
    local progress = true
    while #steps > 0 and progress do
        progress = false
        for i = 1, #steps do
            local try = copy(out)
            try[#try + 1] = steps[i]
            local res = P.Simulate(try)
            if res and res[#res].state ~= "bad" and badCount(res) == 0 then
                out[#out + 1] = table.remove(steps, i)
                progress = true
                break
            end
        end
    end
    current().steps = out
    changed()
    return #steps
end

function P.Clear()
    P.Resume()
    current().steps = {}
    changed()
end

-- Presets
function P.Presets() local b = book() return b.list, b.active end

function P.Select(i)
    P.Resume()
    local b = book()
    if b.list[i] then b.active = i; changed() end
end

function P.New(name, steps)
    local b = book()
    b.list[#b.list + 1] = { name = name or L.TP_PRESET:format(#b.list + 1), steps = steps or {} }
    b.active = #b.list
    changed()
end

function P.Rename(name)
    if name and name ~= "" then current().name = name:sub(1, 40); changed() end
end

function P.Duplicate()
    local p = current()
    P.New(L.TP_COPY:format(p.name), copy(p.steps))
end

-- The active preset, copied to the other spec's presets (its tree is the same: a class has one).
function P.CopyToOtherSpec()
    local group = currentGroup()
    local other = group == 1 and 2 or 1
    local p = current()
    local target = bookFor(other)
    target.list[#target.list + 1] = { name = p.name, steps = copy(p.steps) }
    say(L.TP_COPIED:format(p.name))
    return #target.list
end

function P.Delete()
    local b = book()
    table.remove(b.list, b.active)
    b.active = math.max(1, b.active - 1)
    book()
    changed()
end

---------------------------------------------------------------------------
-- Spending the points
---------------------------------------------------------------------------
local busy = false
local halted -- why auto-learn stopped itself: it stays stopped until the player acts (Learn next, the option)
local attempts = {} -- when auto-learn last went to spend: only a few in a couple of minutes
local blockedShown -- the point the plan was waiting at when it last said so
local leftPlan -- the player has just left plan mode: the next auto-learn may spend with the talent window open
local learned = {} -- what was spent from the plan: { at, auto, list }

local function halt(reason)
    halted = reason
    say(L.TP_PAUSED:format(reason))
    if P.Repaint then P.Repaint() end
end

function P.Halted() return halted end

-- How many changes wait in the game's own talent window (nil when the game cannot say).
local function stagedChanges(m)
    local traits = _G.C_Traits
    if not traits.GetStagedChanges then return nil end
    local ok, buy, refund, pick = pcall(traits.GetStagedChanges, m.cid)
    if not ok then return nil end
    return (buy and #buy or 0) + (refund and #refund or 0) + (pick and #pick or 0)
end

local function canSpend(m)
    if InCombatLockdown and InCombatLockdown() then return false end
    local traits, classTalents = _G.C_Traits, _G.C_ClassTalents
    if classTalents and classTalents.CanChangeTalents then
        local ok, can, canAdd = pcall(classTalents.CanChangeTalents)
        if ok and can == false and not canAdd then return false end
    end
    if traits.CanEditConfig then
        local ok, can = pcall(traits.CanEditConfig, m.cid)
        if ok and can == false then return false end
    end
    local waiting = stagedChanges(m)
    return not (waiting and waiting > 0)
end

local function rollback(m)
    if _G.C_Traits.RollbackConfig then pcall(_G.C_Traits.RollbackConfig, m.cid) end
end

-- The game was told to save: it must show the points now, else auto-learn stops itself and nothing is claimed.
local confirm
function confirm(m, got, silent, refused, waited)
    waited = waited or 0
    local names = {}
    for _, t in ipairs(got) do
        if liveRank(m.cid, t.node) < t.rank then
            if waited < 5 then
                -- (the server can be slow: ask again for a few seconds before giving up)
                C_Timer.After(0.25, function() confirm(m, got, silent, refused, waited + 0.25) end)
            else
                busy = false
                halt(L.TP_HALT_UNCONFIRMED)
            end
            return
        end
        names[#names + 1] = t.name
    end
    busy = false
    say(L.TP_LEARNED:format(table.concat(names, ", ")))
    -- (kept for the level up screen: by itself, or by the button)
    learned[#learned + 1] = { at = GetTime(), auto = silent and true or false, list = got }
    while #learned > 10 do table.remove(learned, 1) end
    if refused then halt(L.TP_HALT_REFUSED:format(refused)) end
    if ns.LevelUp and ns.LevelUp.Refresh then ns.LevelUp.Refresh() end
    changed()
end

-- How many points are in the talents now.
local function spentPoints(m)
    local total = 0
    for nodeID in pairs(m.nodes) do total = total + liveRank(m.cid, nodeID) end
    return total
end

-- The player acts on the plan (Learn next, an edit, another preset): auto-learn goes on after a talent reset.
function P.Resume()
    local b = book()
    b.reset, b.spent = nil, nil
    if halted == L.TP_HALT_RESET then halted = nil end
end

-- Spends as many free points as the plan has next steps for, strictly in the plan's order: the first point not
-- learned yet must be one the game takes. By itself ("silent") it is also careful: never while the talent window is
-- open (unless the player has just left plan mode in it: "fromPlan"), in plan mode, in a fight or dead, and it stops
-- for good (until the player acts) at the first thing that is not as expected. Returns how many points it sent.
function P.Learn(silent, fromPlan)
    if P.Sync then P.Sync() end
    local traits = _G.C_Traits
    local m = traits and getModel()
    if not m or busy then return 0 end
    if currentGroup() ~= activeGroup() then
        -- (points go to the active spec only: the window may show the other one)
        if not silent then say(L.TP_ACTIVATE) end
        return 0
    end
    -- (points came back: the talents were reset, the player may be after another build - never put back by itself.
    -- Kept with the plans, so it holds over a reload.)
    local b, spent = book(), spentPoints(m)
    if b.spent and spent < b.spent and unspent(m) > 0 then b.reset, b.spent = true, spent end
    if not b.spent or spent > b.spent then b.spent = spent end
    if not silent then
        halted = nil -- (the player asked for it)
        b.reset = nil
    elseif b.reset then
        if not halted then halt(L.TP_HALT_RESET) end
        return 0
    elseif halted or planning or (not fromPlan and tfFrame and tfFrame:IsShown())
        or (_G.UnitIsDeadOrGhost and _G.UnitIsDeadOrGhost("player")) then
        return 0
    end
    local free = unspent(m)
    if free <= 0 then
        if not silent then say(L.TP_NO_POINTS) end
        return 0
    end
    if not canSpend(m) then
        if not silent then say(L.TP_CANT) end
        return 0
    end
    local take, blocked = {}, nil
    for _, s in ipairs(P.Simulate(current().steps) or {}) do
        if s.state ~= "done" then
            if s.state ~= "ok" then
                if #take == 0 then blocked = s end
                break
            end
            if #take >= free then break end
            take[#take + 1] = s
        end
    end
    if #take == 0 then
        if blocked then
            local text = L.TP_BLOCKED:format(m.nodes[blocked.node] and m.nodes[blocked.node].name or "?")
            if not silent or blockedShown ~= blocked.node then say(text) end
            blockedShown = blocked.node
        elseif not silent then
            say(L.TP_NOTHING)
        end
        return 0
    end
    blockedShown = nil
    if silent then
        local now = GetTime()
        for i = #attempts, 1, -1 do
            if now - attempts[i] > 120 then table.remove(attempts, i) end
        end
        if #attempts >= 4 then halt(L.TP_HALT_RATE); return 0 end
        attempts[#attempts + 1] = now
    end
    local got, refused = {}, nil
    for _, s in ipairs(take) do
        local n = m.nodes[s.node]
        local ok, done = pcall(traits.PurchaseRank, m.cid, s.node)
        if not ok or done == false then refused = n.name; break end
        got[#got + 1] = { node = s.node, name = n.name, icon = n.icon, rank = s.rank, max = s.max, level = s.level }
    end
    if #got == 0 then
        rollback(m)
        if silent then halt(L.TP_HALT_REFUSED:format(refused or "?")) else say(L.TP_FAILED) end
        return 0
    end
    -- (what waits must be exactly what was sent: nothing of anyone else's goes with it)
    local waiting = stagedChanges(m)
    local distinct, seenNode = 0, {}
    for _, t in ipairs(got) do
        if not seenNode[t.node] then seenNode[t.node] = true; distinct = distinct + 1 end
    end
    -- (the game lists the nodes with changes, not each rank)
    if waiting and waiting ~= distinct then
        rollback(m)
        if silent then halt(L.TP_HALT_STAGE) else say(L.TP_FAILED) end
        return 0
    end
    local commit = (type(traits.CommitConfig) == "function" and traits.CommitConfig)
        or (_G.C_ClassTalents and _G.C_ClassTalents.CommitConfig)
    local ok, done = pcall(commit, m.cid)
    if not ok or done == false then
        rollback(m)
        if silent then halt(L.TP_HALT_FAILED) else say(L.TP_FAILED) end
        return 0
    end
    busy = true
    C_Timer.After(0.5, function() confirm(m, got, silent, refused) end)
    return #got
end

-- What was learned lately, newest last: { { name, icon, rank, max, level } ... } and whether all of it was by itself.
function P.Recent(age)
    local out, auto = {}, true
    local from = GetTime() - (age or 300)
    for _, entry in ipairs(learned) do
        if entry.at >= from then
            for _, t in ipairs(entry.list) do out[#out + 1] = t end
            if not entry.auto then auto = false end
        end
    end
    return out, auto
end

-- The next point the plan would take now: { name, icon, rank, max, level }, or nil.
function P.Next()
    local m = getModel()
    local res = m and P.Simulate(current().steps)
    for _, s in ipairs(res or {}) do
        if s.state == "ok" then
            local n = m.nodes[s.node]
            return { name = n.name, icon = n.icon, rank = s.rank, max = s.max, level = s.level }
        end
    end
end

local autoQueued = false
local function autoLearn()
    autoQueued = false
    local fromPlan = leftPlan
    leftPlan = nil
    if enabled() and quests().talentAutoLearn and #current().steps > 0 then P.Learn(true, fromPlan) end
end

local function queueAuto()
    if autoQueued or not (enabled() and quests().talentAutoLearn) then return end
    autoQueued = true
    C_Timer.After(1.5, autoLearn)
end

local events = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_LEVEL_UP", "PLAYER_TALENT_UPDATE", "TRAIT_CONFIG_UPDATED",
    "TRAIT_NODE_CHANGED", "ACTIVE_PLAYER_SPECIALIZATION_CHANGED", "PLAYER_REGEN_ENABLED" }) do
    pcall(events.RegisterEvent, events, e)
end
events:SetScript("OnEvent", perfed("talent plan events", function(_, event)
    dirty, availDirty = true, true
    if event == "TRAIT_CONFIG_UPDATED" or event == "ACTIVE_PLAYER_SPECIALIZATION_CHANGED" then model = nil end
    if event == "ACTIVE_PLAYER_SPECIALIZATION_CHANGED" and P.Repaint then P.Repaint() end
    if event ~= "TRAIT_NODE_CHANGED" then queueAuto() end
end))

-- What the options changed.
function P.Update()
    halted = nil
    if not enabled() then
        if P.Hide then P.Hide() end
    elseif P.Show then
        P.Show()
    end
    queueAuto()
end

---------------------------------------------------------------------------
-- Drawing: the plan on the game's talents, the button and the panel
---------------------------------------------------------------------------
local frame, head, list, content, rows = nil, nil, nil, nil, {}
local button, overlays, driver = nil, {}, nil
local hot = nil
local menuOwner

local function look() return QT.look() end

local function color(fs, c, alpha) fs:SetTextColor(c[1], c[2], c[3], alpha or 1) end

local function label(parent, font, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or QT.fonts.text)
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end

local function nodeOf(btn)
    local id = plain(btn.nodeID)
    if not id and btn.nodeInfo then id = plain(btn.nodeInfo.ID) end
    if not id and btn.GetNodeID then id = call(btn.GetNodeID, btn) end
    if not id and btn.GetNodeInfo then
        local info = call(btn.GetNodeInfo, btn)
        id = type(info) == "table" and plain(info.ID) or nil
    end
    return id
end

local function eachButton(fn)
    local tf = tfFrame
    if not tf then return end
    local done = false
    if tf.EnumerateAllTalentButtons then
        local ok = pcall(function()
            for a, b in tf:EnumerateAllTalentButtons() do
                local btn = type(b) == "table" and b or a
                if type(btn) == "table" and btn.IsShown and btn:IsShown() then
                    local id = nodeOf(btn)
                    if id then fn(btn, id); done = true end
                end
            end
        end)
        if ok and done then return end
    end
    local parent = tf.ButtonsParent
    if parent and parent.GetChildren then
        for _, btn in ipairs({ parent:GetChildren() }) do
            if btn.IsShown and btn:IsShown() then
                local id = nodeOf(btn)
                if id then fn(btn, id) end
            end
        end
    end
end

local function stateColor(state)
    local C = look()
    if state == "done" then return 0.4, 0.85, 0.4 end
    if state == "bad" then return 1, 0.3, 0.3 end
    return C.accent[1], C.accent[2], C.accent[3]
end

local function overlayTip(self)
    -- (our own tooltip: the game's OnEnter would run its code from here and taint it)
    local btn = self.btn
    local id = nodeOf(btn)
    local m = id and getModel()
    local node = m and m.nodes[id]
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if node and node.spell and GameTooltip.SetSpellByID and pcall(GameTooltip.SetSpellByID, GameTooltip, node.spell) then
        GameTooltip:AddLine(" ")
    else
        GameTooltip:SetText(node and node.name or "?", 1, 1, 1)
    end
    if node then
        local ranks = liveRank(m.cid, id)
        GameTooltip:AddLine(L.TP_RANK_LINE:format(ranks, node.max), 0.8, 0.8, 0.8)
    end
    if GameTooltip:IsShown() or node then
        local more = id and enabled() and P.Simulate((function()
            local t = {}
            for i, v in ipairs(current().steps) do t[i] = v end
            t[#t + 1] = id
            return t
        end)())
        local last = more and more[#more]
        if last and last.state == "bad" then
            GameTooltip:AddLine(P.Why(last, getModel()), 1, 0.3, 0.3, true)
            GameTooltip:AddLine(L.TP_ORDER_HINT, 0.8, 0.8, 0.8, true)
        else
            GameTooltip:AddLine(L.TP_TIP_ADD, 0.6, 0.8, 1)
        end
        GameTooltip:AddLine(L.TP_TIP_REMOVE, 0.6, 0.8, 1)
        GameTooltip:Show()
    end
end

local function overlayLeave(self)
    GameTooltip:Hide()
end

local function makeOverlay(btn)
    local o = CreateFrame("Button", nil, btn:GetParent() or tfFrame)
    o.btn = btn
    o:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    o.glow = o:CreateTexture(nil, "OVERLAY")
    o.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    o.glow:SetBlendMode("ADD")
    o.glow:SetPoint("CENTER")
    -- in plan mode: a green frame on what can be planned now, a dark veil on what is not open yet
    o.ready = o:CreateTexture(nil, "OVERLAY")
    o.ready:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    o.ready:SetBlendMode("ADD")
    o.ready:SetPoint("CENTER")
    o.ready:SetVertexColor(0.3, 1, 0.4)
    -- (quiet: "you can plan this" must not compete with the planned markers)
    o.ready:SetAlpha(0)
    -- planned: a solid 3px frame in the state colour just outside the game's own green "can learn" border
    o.edge = {}
    for i = 1, 4 do
        local t = o:CreateTexture(nil, "OVERLAY", nil, 1)
        t:SetColorTexture(1, 1, 1, 1)
        o.edge[i] = t
    end
    local e = o.edge
    e[1]:SetPoint("TOPLEFT", o, "TOPLEFT", -4, 4);     e[1]:SetPoint("TOPRIGHT", o, "TOPRIGHT", 4, 4);         e[1]:SetHeight(3)
    e[2]:SetPoint("BOTTOMLEFT", o, "BOTTOMLEFT", -4, -4); e[2]:SetPoint("BOTTOMRIGHT", o, "BOTTOMRIGHT", 4, -4); e[2]:SetHeight(3)
    e[3]:SetPoint("TOPLEFT", o, "TOPLEFT", -4, 4);     e[3]:SetPoint("BOTTOMLEFT", o, "BOTTOMLEFT", -4, -4);   e[3]:SetWidth(3)
    e[4]:SetPoint("TOPRIGHT", o, "TOPRIGHT", 4, 4);    e[4]:SetPoint("BOTTOMRIGHT", o, "BOTTOMRIGHT", 4, -4);  e[4]:SetWidth(3)
    o.veil = o:CreateTexture(nil, "ARTWORK")
    o.veil:SetAllPoints()
    o.veil:SetColorTexture(0, 0, 0, 0.55)
    -- planned marker: a dark pill with a frame in the state colour, so it reads without the colour too
    o.bord = o:CreateTexture(nil, "OVERLAY", nil, 1)
    o.bord:SetColorTexture(1, 1, 1, 1)
    o.badge = o:CreateTexture(nil, "OVERLAY", nil, 2)
    o.badge:SetColorTexture(0.04, 0.04, 0.06, 0.92)
    -- a tick for a planned point that is learned already
    o.check = o:CreateTexture(nil, "OVERLAY", nil, 3)
    o.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
    o.check:SetSize(22, 22)
    o.check:SetPoint("TOPRIGHT", o, "TOPRIGHT", 7, 7)
    o.check:Hide()
    -- (the game's outlined number font, as on item counts: readable over any talent art)
    o.text = label(o, _G.NumberFontNormalLarge and "NumberFontNormalLarge" or QT.fonts.title, "CENTER")
    -- (top right: the game draws the rank, 2/3, at the bottom right)
    o.text:SetPoint("TOPRIGHT", o, "TOPRIGHT", 3, 3)
    o.badge:SetPoint("TOPLEFT", o.text, "TOPLEFT", -4, 2)
    o.badge:SetPoint("BOTTOMRIGHT", o.text, "BOTTOMRIGHT", 4, -2)
    o.bord:SetPoint("TOPLEFT", o.badge, "TOPLEFT", -1, 1)
    o.bord:SetPoint("BOTTOMRIGHT", o.badge, "BOTTOMRIGHT", 1, -1)
    o:SetScript("OnEnter", overlayTip)
    o:SetScript("OnLeave", overlayLeave)
    o:SetScript("OnClick", function(self, mouse)
        if P.Sync then P.Sync() end
        local id = nodeOf(self.btn)
        if not id then return end
        if mouse == "RightButton" then P.RemoveNode(id) else P.Add(id) end
        if GameTooltip:IsOwned(self) then overlayTip(self) end
    end)
    overlays[btn] = o
    return o
end

-- Which spec group the window shows now (its Primary / Secondary tabs).
local function syncGroup()
    local tab = tfFrame and tfFrame.GetTab and call(tfFrame.GetTab, tfFrame)
    local group
    if tab ~= nil and tab == tfFrame.primarySpecTabID then group = 1
    elseif tab ~= nil and tab == tfFrame.secondarySpecTabID then group = 2 end
    if group == viewing then return false end
    viewing, model, dirty, availDirty = group, nil, true, true
    return true
end

P.Sync = syncGroup

local function refreshOverlays()
    if syncGroup() and frame and frame:IsShown() then P.Repaint() end
    local steps = current().steps
    if dirty or not result then
        result = P.Simulate(steps) or {}
        dirty = false
    end
    -- (what a click could plan right now: worked out again only when the plan or the game's talents changed)
    if planning and (availDirty or not avail) then
        local m = getModel()
        avail = m and plannable(m, steps) or {}
        avail.live = {}
        if m then for id in pairs(m.nodes) do avail.live[id] = liveRank(m.cid, id) end end
        availDirty = false
    end
    local at = {}
    for i, s in ipairs(result) do
        at[s.node] = at[s.node] or {}
        local list2 = at[s.node]
        list2[#list2 + 1] = { i = i, state = s.state }
    end
    local touched = {}
    eachButton(function(btn, id)
        local o = overlays[btn] or makeOverlay(btn)
        touched[btn] = true
        o:SetParent(btn:GetParent() or tfFrame)
        o:ClearAllPoints()
        o:SetAllPoints(btn)
        o:SetFrameLevel(btn:GetFrameLevel() + 8)
        o:EnableMouse(planning)
        local mine = at[id]
        o.glow:SetSize(btn:GetWidth() * 1.7, btn:GetHeight() * 1.7)
        o.ready:SetSize(btn:GetWidth() * 1.6, btn:GetHeight() * 1.6)
        local pending = false
        for _, p in ipairs(mine or {}) do if p.state ~= "done" then pending = true end end
        local show = planning and enabled()
        o.ready:SetShown(show and avail and avail[id] and not pending or false)
        o.veil:SetShown(show and avail and not avail[id] and not pending and not (avail.live and avail.live[id] > 0) or false)
        if mine and enabled() then
            local worst, bits = "done", {}
            for _, p in ipairs(mine) do
                -- (a point already learned has no number: only what is still to take)
                if p.state ~= "done" then bits[#bits + 1] = p.i end
                if p.state == "bad" then worst = "bad"
                elseif p.state == "ok" and worst ~= "bad" then worst = "ok" end
            end
            if #bits == 0 then worst = "done" end
            -- (a comma: a slash would read as the rank, 2/3)
            local text = #bits > 3 and (bits[1] .. "-" .. bits[#bits]) or table.concat(bits, ",")
            -- (a blocked step gets "!" too: not only a red number)
            if worst == "bad" then text = "!" .. text end
            o.text:SetText(text)
            local r, g, b = stateColor(worst)
            o.text:SetTextColor(1, 1, 1)
            o.bord:SetVertexColor(r, g, b)
            for _, t in ipairs(o.edge) do t:SetVertexColor(r, g, b); t:SetShown(#bits > 0) end
            o.check:SetShown(#bits == 0)
            o.check:SetVertexColor(r, g, b)
            o.glow:SetVertexColor(r, g, b)
            o.glow:SetShown(worst ~= "done" or hot == id)
            o.text:SetShown(#bits > 0); o.badge:SetShown(#bits > 0); o.bord:SetShown(#bits > 0)
        else
            o.text:Hide(); o.badge:Hide(); o.bord:Hide(); o.check:Hide()
            for _, t in ipairs(o.edge) do t:Hide() end
            o.glow:SetShown(false)
        end
        if hot == id then
            o.glow:SetVertexColor(1, 1, 1)
            o.glow:Show()
        end
        o:Show()
    end)
    for btn, o in pairs(overlays) do
        if not touched[btn] then o:Hide() end
    end
end

local function stepRank(s) return s.rank and s.max and (s.rank .. "/" .. s.max) or "" end

local function makeRow(i)
    local r = CreateFrame("Button", nil, content)
    r:SetHeight(ROW)
    r.bg = r:CreateTexture(nil, "BACKGROUND")
    r.bg:SetAllPoints()
    r.level = label(r, QT.fonts.text)
    r.level:SetPoint("LEFT", PAD, 0)
    r.level:SetWidth(34)
    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(ROW - 6, ROW - 6)
    r.icon:SetPoint("LEFT", PAD + 38, 0)
    r.name = label(r, QT.fonts.text)
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 4, 0)
    r.rank = label(r, QT.fonts.text, "RIGHT")
    local function small(tex, rotate, onClick, x)
        local b = CreateFrame("Button", nil, r)
        b:SetSize(16, ROW)
        b:SetPoint("RIGHT", x, 0)
        b.tex = b:CreateTexture(nil, "ARTWORK")
        b.tex:SetTexture(tex)
        b.tex:SetSize(12, 12)
        b.tex:SetPoint("CENTER")
        if rotate and b.tex.SetRotation then b.tex:SetRotation(rotate) end
        b.tex:SetDesaturated(true)
        b:SetScript("OnEnter", function(self) self.tex:SetDesaturated(false) end)
        b:SetScript("OnLeave", function(self) self.tex:SetDesaturated(true) end)
        b:SetScript("OnClick", function() onClick(r.index) end)
        return b
    end
    local arrow = "Interface\\ChatFrame\\ChatFrameExpandArrow"
    r.del = small("Interface\\Buttons\\UI-StopButton", nil, function(n) P.Remove(n) end, -4)
    r.down = small(arrow, -math.pi / 2, function(n) P.Move(n, 1) end, -22)
    r.up = small(arrow, math.pi / 2, function(n) P.Move(n, -1) end, -38)
    r.rank:SetPoint("RIGHT", r, "RIGHT", -58, 0)
    r.name:SetPoint("RIGHT", r.rank, "LEFT", -4, 0)
    r:SetScript("OnEnter", function(self) hot = self.node; refreshOverlays() end)
    r:SetScript("OnLeave", function() hot = nil; refreshOverlays() end)
    rows[i] = r
    return r
end

local function repaintPanel()
    if not (frame and frame:IsShown()) then return end
    local C = look()
    local m = getModel()
    local p, b = current()
    result = P.Simulate(p.steps) or {}
    dirty = false
    head.text:SetText(p.name .. (#b.list > 1 and (" (" .. b.active .. "/" .. #b.list .. ")") or ""))
    local firstOk
    local done = 0
    for i, s in ipairs(result) do
        local r = rows[i] or makeRow(i)
        local n = m and m.nodes[s.node]
        r.index, r.node = i, s.node
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, -(i - 1) * ROW)
        r:SetPoint("TOPRIGHT", content, "TOPRIGHT", -6, -(i - 1) * ROW)
        r.level:SetText("Lv" .. s.level)
        r.icon:SetTexture(n and n.icon or nil)
        r.name:SetText(n and n.name or "?")
        r.rank:SetText(stepRank(s))
        if s.state == "ok" and not firstOk then firstOk = i end
        if s.state == "done" then done = done + 1 end
        local cr, cg, cb = stateColor(s.state)
        r.name:SetTextColor(cr, cg, cb)
        r.level:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
        r.rank:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
        r.icon:SetDesaturated(s.state == "done")
        r.bg:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], firstOk == i and 0.22 or 0)
        r.up:SetShown(i > 1)
        r.down:SetShown(i < #result)
        r:Show()
    end
    for i = #result + 1, #rows do rows[i]:Hide() end
    content:SetHeight(math.max(1, #result * ROW))
    -- (a shorter list must pull the view back; the scroll frame refreshes its range only on demand)
    if list.UpdateScrollChildRect then list:UpdateScrollChildRect() end
    list:SetVerticalScroll(math.max(0, math.min(list:GetVerticalScroll(),
        math.max(0, content:GetHeight() - list:GetHeight()))))
    frame.empty:SetShown(#result == 0)
    if halted then
        frame.count:SetText(L.TP_PAUSED:format(halted))
        frame.count:SetTextColor(1, 0.35, 0.3)
    else
        frame.count:SetText(L.TP_COUNT:format(done, #result))
        color(frame.count, C.dim)
    end
    frame.learn:SetEnabled(firstOk ~= nil)
end

local function showMenu()
    local b = book()
    if _G.MenuUtil and MenuUtil.CreateContextMenu then
        MenuUtil.CreateContextMenu(head, function(_, root)
            for i, preset in ipairs(b.list) do
                root:CreateRadio(preset.name, function() return book().active == i end, function() P.Select(i) end)
            end
            root:CreateDivider()
            root:CreateButton(L.TP_NEW, function() StaticPopup_Show("QTP_TALENT_NEW") end)
            root:CreateButton(L.TP_RENAME, function() StaticPopup_Show("QTP_TALENT_RENAME") end)
            root:CreateButton(L.TP_DUPLICATE, function() P.Duplicate() end)
            root:CreateButton(L.TP_COPY_OTHER, function() P.CopyToOtherSpec() end)
            if #b.list > 1 then root:CreateButton(L.TP_DELETE, function() StaticPopup_Show("QTP_TALENT_DELETE") end) end
            root:CreateDivider()
            root:CreateCheckbox(L.TP_AUTO, function() return quests().talentAutoLearn and true or false end, function()
                quests().talentAutoLearn = not quests().talentAutoLearn
                P.Update()
                queueAuto()
            end)
        end)
    else
        -- (no menus: a click goes to the next preset)
        P.Select(b.active % #b.list + 1)
    end
end

local function flat(parent, text, onClick, name)
    local b = CreateFrame("Button", name, parent)
    b:SetHeight(20)
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    b.label = label(b, QT.fonts.text, "CENTER")
    b.label:SetPoint("CENTER")
    b.label:SetText(text)
    b:SetWidth(math.max(50, b.label:GetStringWidth() + 16))
    b:SetScript("OnClick", onClick)
    b:SetScript("OnEnter", function(self) self.hover = true; self:Refresh() end)
    b:SetScript("OnLeave", function(self) self.hover = false; self:Refresh() end)
    function b:Refresh()
        local C = look()
        local on = self:IsEnabled()
        self.bg:SetColorTexture(C.accent[1], C.accent[2], C.accent[3],
            self.active and 0.55 or (self.hover and on and 0.35 or 0.18))
        if self.edge then self.edge:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], self.active and 1 or 0.6) end
        self.label:SetTextColor(C.text[1], C.text[2], C.text[3], on and 1 or 0.4)
    end
    local enable = b.SetEnabled
    b.SetEnabled = function(self, v) enable(self, v); self:Refresh() end
    b:Refresh()
    return b
end

local function buildPanel()
    if frame then return end
    frame = CreateFrame("Frame", "QuestTrackerProTalentPlan", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    frame:SetWidth(WIDTH)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:Hide()
    if ns.PadWindow then ns.PadWindow(frame, { beside = true }) end
    head = CreateFrame("Button", nil, frame)
    head.band = head:CreateTexture(nil, "BACKGROUND")
    head.band:SetAllPoints()
    head.line = head:CreateTexture(nil, "BORDER")
    head.line:SetPoint("BOTTOMLEFT")
    head.line:SetPoint("BOTTOMRIGHT")
    head.line:SetHeight(1)
    head.text = label(head, QT.fonts.head)
    head.text:SetPoint("LEFT", PAD, 0)
    head.text:SetPoint("RIGHT", -24, 0)
    head.arrow = head:CreateTexture(nil, "ARTWORK")
    head.arrow:SetTexture("Interface\\ChatFrame\\ChatFrameExpandArrow")
    head.arrow:SetSize(12, 12)
    head.arrow:SetPoint("RIGHT", -6, 0)
    if head.arrow.SetRotation then head.arrow:SetRotation(-math.pi / 2) end
    head:SetScript("OnClick", showMenu)
    head:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText(L.TP_PRESETS_TIP, 1, 1, 1, 1, true)
    end)
    head:SetScript("OnLeave", function() GameTooltip:Hide() end)

    list = CreateFrame("ScrollFrame", nil, frame)
    content = CreateFrame("Frame", nil, list)
    content:SetSize(WIDTH - 2, 1)
    list:SetScrollChild(content)
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(self, delta)
        local range = math.max(0, content:GetHeight() - self:GetHeight())
        self:SetVerticalScroll(math.max(0, math.min(range, self:GetVerticalScroll() - delta * ROW * 2)))
    end)
    frame.empty = label(list, QT.fonts.text, "CENTER")
    frame.empty:SetPoint("TOPLEFT", PAD * 2, -PAD * 2)
    frame.empty:SetPoint("TOPRIGHT", -PAD * 2, -PAD * 2)
    frame.empty:SetWordWrap(true)
    frame.empty:SetText(L.TP_EMPTY)
    frame.count = label(frame, QT.fonts.text, "RIGHT")
    frame.count:SetPoint("BOTTOMRIGHT", -PAD, 34)
    -- (the same option as in the preset menu, but where it can be seen)
    frame.auto = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate")
    frame.auto:SetSize(24, 24)
    frame.auto:SetPoint("BOTTOMLEFT", PAD - 4, 54)
    frame.auto.label = label(frame, QT.fonts.text, "LEFT")
    frame.auto.label:SetPoint("LEFT", frame.auto, "RIGHT", 2, 0)
    frame.auto.label:SetPoint("RIGHT", frame, "RIGHT", -PAD, 0)
    frame.auto.label:SetText(L.TP_AUTO)
    frame.auto:SetScript("OnClick", function(self)
        quests().talentAutoLearn = self:GetChecked() and true or false
        P.Update()
        queueAuto()
        if halted == nil and P.Repaint then P.Repaint() end
    end)
    frame.learn = flat(frame, L.TP_LEARN, function() P.Learn(false) end)
    frame.learn:SetPoint("BOTTOMLEFT", PAD, 8)
    frame.order = flat(frame, L.TP_AUTO_ORDER, function()
        local dropped = P.AutoOrder()
        if dropped > 0 then say(L.TP_DROPPED:format(dropped)) end
    end)
    frame.order:SetPoint("LEFT", frame.learn, "RIGHT", GAP, 0)
    frame.clear = flat(frame, L.TP_CLEAR, function(self)
        if self.sure then
            self.sure = nil
            self.label:SetText(L.TP_CLEAR)
            P.Clear()
        else
            self.sure = true
            self.label:SetText(L.TP_SURE)
            C_Timer.After(3, function()
                if self.sure then self.sure = nil; self.label:SetText(L.TP_CLEAR) end
            end)
        end
    end)
    frame.clear:SetPoint("LEFT", frame.order, "RIGHT", GAP, 0)
    frame.learn.tip = L.TP_LEARN_TIP
    frame.learn:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText(L.TP_LEARN_TIP, 1, 1, 1, 1, true)
    end)
    frame.learn:HookScript("OnLeave", function() GameTooltip:Hide() end)
    frame:SetScript("OnHide", function() hot = nil end)
    if ns.Theme and ns.Theme.OnChange then ns.Theme.OnChange(function() P.Restyle() end) end
end

local skinned = false
function P.Restyle()
    skinned = false
    if button and button.Refresh then button:Refresh() end
    if frame and frame:IsShown() then P.ShowPanel() end
end

function P.ShowPanel()
    buildPanel()
    local window = _G.PlayerSpellsFrame or tfFrame
    local C = look()
    local hh = QT.headerHeight()
    -- (above the tracker, which would else show through it)
    frame:SetFrameStrata("HIGH")
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", window, "TOPRIGHT", GAP, 0)
    frame:SetPoint("BOTTOMLEFT", window, "BOTTOMRIGHT", GAP, 0)
    head:ClearAllPoints()
    head:SetPoint("TOPLEFT", 1, -1)
    head:SetPoint("TOPRIGHT", -1, -1)
    head:SetHeight(hh - 1)
    if not skinned then
        skinned = true
        QT.skin(frame, head)
        frame:SetBackdropColor(C.bg[1], C.bg[2], C.bg[3], math.max(0.95, C.bg[4] or 1))
    end
    color(head.text, C.title or C.text)
    head.arrow:SetVertexColor(C.dim[1], C.dim[2], C.dim[3])
    color(frame.empty, C.text)
    list:ClearAllPoints()
    list:SetPoint("TOPLEFT", 1, -(hh + 4))
    list:SetPoint("BOTTOMRIGHT", -1, 82)
    content:SetWidth(WIDTH - 2)
    frame.auto:SetChecked(quests().talentAutoLearn and true or false)
    color(frame.auto.label, C.text)
    for _, b in ipairs({ frame.learn, frame.order, frame.clear }) do b:Refresh() end
    frame:Show()
    repaintPanel()
end

local function setPlanning(on)
    planning = on and enabled() and true or false
    availDirty = true
    if button then
        button.active = planning
        button:Refresh()
    end
    if planning then P.ShowPanel() elseif frame then frame:Hide() end
    dirty = true
    if tfFrame and tfFrame:IsShown() then refreshOverlays() end
end

function P.Repaint()
    if frame and frame:IsShown() then repaintPanel() end
    if tfFrame and tfFrame:IsShown() then dirty = true; refreshOverlays() end
end

function P.Hide()
    setPlanning(false)
    for _, o in pairs(overlays) do o:Hide() end
    if button then button:Hide() end
end

function P.Show()
    if not (tfFrame and tfFrame:IsShown() and enabled()) then return end
    if button then button:Show() end
    refreshOverlays()
end

local function inspecting()
    local outer = _G.PlayerSpellsFrame
    return outer and outer.IsInspecting and outer:IsInspecting()
end

local function makeButton()
    local outer = _G.PlayerSpellsFrame
    -- (on the window itself, above its title bar: on the talents page it would sit under it)
    local owner = outer or tfFrame
    -- (in the addon's own look, theme included, not the game's red button)
    button = flat(owner, L.TP_BUTTON, function()
        setPlanning(not planning)
        -- (only the player's own click spends right away: the other ways out of plan mode close or change the window)
        if not planning then leftPlan = true; queueAuto() end
    end, "QuestTrackerProTalentPlanButton")
    button:SetSize(64, 22)
    button.edge = button:CreateTexture(nil, "BORDER")
    button.edge:SetPoint("BOTTOMLEFT")
    button.edge:SetPoint("BOTTOMRIGHT")
    button.edge:SetHeight(2)
    button:Refresh()
    button:SetFrameStrata("HIGH")
    button:SetFrameLevel(owner:GetFrameLevel() + 50)
    -- (left of the window's close button, and of other planners' buttons there)
    local anchor = _G.TalentPlannerModernToggleButton
    anchor = (anchor and anchor:IsShown() and anchor) or (outer and (_G.PlayerSpellsFrameCloseButton or outer.CloseButton))
    if anchor then button:SetPoint("RIGHT", anchor, "LEFT", -4, 0)
    else button:SetPoint("TOPRIGHT", tfFrame, "TOPRIGHT", -30, -6) end
    button:SetScript("OnEnter", function(self)
        self.hover = true
        self:Refresh()
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText(L.TP_BUTTON, 1, 1, 1)
        GameTooltip:AddLine(L.TP_BUTTON_TIP, 1, 0.82, 0, true)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function(self) self.hover = false; self:Refresh(); GameTooltip:Hide() end)
end

local function opened()
    if not enabled() or inspecting() then
        P.Hide()
        return
    end
    if not button then makeButton() end
    button:Show()
    dirty = true
    refreshOverlays()
end

local function hook()
    if tfFrame then return true end
    local outer = _G.PlayerSpellsFrame
    local tf = outer and outer.TalentsFrame
    if not (tf and tf.HookScript) then return false end
    tfFrame = tf
    tf:HookScript("OnShow", opened)
    tf:HookScript("OnHide", function()
        viewing, model, dirty = nil, nil, true
        setPlanning(false)
        if button then button:Hide() end
        queueAuto()
    end)
    driver = CreateFrame("Frame", nil, tf)
    local acc = 0
    driver:SetScript("OnUpdate", perfed("talent plan learn", function(_, elapsed)
        acc = acc + elapsed
        if acc < 0.25 then return end
        acc = 0
        if enabled() and not inspecting() then
            refreshOverlays()
        elseif planning or button and button:IsShown() then
            -- (someone else's talents are shown: no planning over them)
            P.Hide()
        elseif enabled() and button and not button:IsShown() and tfFrame:IsShown() then
            P.Show()
        end
    end))
    if tf:IsShown() then opened() end
    return true
end

local function popupText(self)
    local box = self.EditBox or self.editBox
    return box and box:GetText() or ""
end
local function namePopup(text, accept, initial)
    return { text = text, button1 = ACCEPT or "OK", button2 = CANCEL or "Cancel", hasEditBox = 1, maxLetters = 40,
        timeout = 0, whileDead = 1, hideOnEscape = 1, preferredIndex = 3,
        OnShow = function(self)
            local box = self.EditBox or self.editBox
            if box then box:SetText(initial and initial() or ""); box:HighlightText() end
        end,
        OnAccept = function(self) accept(popupText(self)) end,
        EditBoxOnEnterPressed = function(box)
            local parent = box:GetParent()
            accept(box:GetText())
            parent:Hide()
        end }
end
StaticPopupDialogs["QTP_TALENT_NEW"] = namePopup(L.TP_NEW_ASK, function(name)
    P.New(name ~= "" and name or nil)
end)
StaticPopupDialogs["QTP_TALENT_RENAME"] = namePopup(L.TP_RENAME_ASK, function(name) P.Rename(name) end,
    function() return current().name end)
StaticPopupDialogs["QTP_TALENT_DELETE"] = { text = L.TP_DELETE_ASK, button1 = YES or "Yes", button2 = NO or "No",
    timeout = 0, whileDead = 1, hideOnEscape = 1, preferredIndex = 3, OnAccept = function() P.Delete() end }

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function(self)
    if hook() then self:UnregisterAllEvents() end
end)
hook()
