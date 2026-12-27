-- Quest Buddy: what another addon's panel beside the world map needs (Monra UI draws one). Added to the public
-- QuestTrackerProAPI; names and texts come ready to show, so the panel only lays them out.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local API = _G.QuestTrackerProAPI
if not API then return end

local function questName(id)
    return (C_QuestLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id))
        or (ns.QT and ns.QT.field and ns.QT.db and ns.QT.field(ns.QT.db.Quest, id, "name")) or ("#" .. id)
end

local WORDS = { take = "PANEL_TAKE", turnin = "PANEL_TURNIN", repair = "PANEL_REPAIR" }

local function detail(step)
    local q = step.quests and step.quests[1]
    if step.kind == "obj" and q then
        for _, o in ipairs(C_QuestLog.GetQuestObjectives(q) or {}) do
            if o.text and o.text ~= "" and not o.finished then return o.text end
        end
    end
    return step.label
end

local function settings()
    return S.settings()
end

-- The route ahead, skipped steps left out: { { key, kind = "obj"/"take"/"turnin"/"repair", word, name, detail,
-- questID, count, current } }. Empty while the route does not lead the arrow.
function API.GetRouteSteps(limit)
    local A, R = ns.Arrow, ns.Route
    local out = {}
    if not (API.IsReady() and A and A.RouteOn and A.RouteOn() and R and R.Steps) then return out end
    local steps = R.Steps(settings().routePickups ~= false, A.Skipped and A.Skipped(), (limit or 6) + 4)
    local target = A.State and A.State()
    for _, step in ipairs(steps) do
        if not step.skipped and #out < (limit or 6) then
            local q = step.quests and step.quests[1]
            local name
            if step.kind == "repair" then
                name = step.urgent and L.PANEL_REPAIR_NAME or L.PANEL_WORN_NAME
            else
                name = q and questName(q) or step.label or "?"
            end
            out[#out + 1] = {
                key = step.key, kind = step.kind, word = L[WORDS[step.kind] or "PANEL_DO"], name = name,
                detail = detail(step), questID = q, count = step.quests and #step.quests or 0,
                current = target and target.key == step.key or false,
            }
        end
    end
    return out
end

-- The arrow goes to this step; skip leaves it out of the route.
function API.LeadStep(key)
    if ns.Arrow and ns.Arrow.Pin then ns.Arrow.Pin(key) end
end

function API.SkipStep(key)
    if ns.Arrow and ns.Arrow.Skip then ns.Arrow.Skip(key, true) end
end

-- Finished quests of the log, nearest first: { { questID, name, distance } }.
function API.GetTurnIns()
    local out = {}
    if not API.IsReady() then return out end
    local pos = S.playerPos and S.playerPos()
    for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and not info.isHidden and info.questID and C_QuestLog.IsComplete(info.questID) then
            local ok, d = pcall(S.C.questDistance, info.questID, "turnin", pos)
            out[#out + 1] = { questID = info.questID, name = info.title or questName(info.questID),
                distance = ok and d or nil }
        end
    end
    table.sort(out, function(a, b) return (a.distance or 1e9) < (b.distance or 1e9) end)
    return out
end

-- Quests of ours that party members have too: { { questID, name, members = { { name, done, total } } } }.
function API.GetPartyQuests()
    local out = {}
    local P = ns.PartyProgress
    if not (API.IsReady() and P and P.All and P.All()) then return out end
    for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
        local info = C_QuestLog.GetInfo(i)
        local party = info and not info.isHeader and info.questID and P.Get(info.questID)
        if party then
            local members = {}
            for _, m in ipairs(party) do
                local done, total = 0, 0
                for _, o in pairs(m.objectives) do
                    total = total + 1
                    if o.fin then done = done + 1 end
                end
                members[#members + 1] = { name = m.name, done = done, total = total }
            end
            out[#out + 1] = { questID = info.questID, name = info.title or questName(info.questID), members = members }
        end
    end
    return out
end

-- A companion's own section in the tracker (Monra UI: the beast a hunter is after). data = { header, title,
-- lines = { text, ... }, click = fn or nil, stop = fn }, nil takes it away. Nothing is saved: the companion sends it
-- again each session.
function API.SetExternalSection(key, data)
    if type(key) ~= "string" then return end
    ns.externalSections = ns.externalSections or {}
    ns.externalSections[key] = type(data) == "table" and data or nil
    if S.C.queueRender then S.C.queueRender() end
end

-- Whether such a section is seen: false while our tracker is switched off.
function API.ShowsExternalSections()
    local s = settings()
    return s ~= nil and s.enabled and true or false
end

-- fn() a moment after the arrow or the route changes.
function API.OnRouteChanged(fn)
    if ns.Arrow and ns.Arrow.OnState and type(fn) == "function" then ns.Arrow.OnState(fn) end
end
