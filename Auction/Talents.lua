-- Quest Tracker Pro, upgrades: your talents, read for our own weights (Score.lua) - which tree you are in, what they
-- make a stat worth and how much hit they give. Read only; nothing adjusted when the game gives no talent data.
local _, ns = ...

local A = ns.Auction

local T = {}
A.Talents = T

local cached -- { ranks = { [definitionID] = rank }, points = { tree1, tree2, tree3 } }, false = unreadable
local treeOf

local function plain(value)
    if value == nil or (issecretvalue and issecretvalue(value)) then return nil end
    return value
end

local function call(f, ...)
    if type(f) ~= "function" then return nil end
    local ok, value = pcall(f, ...)
    if ok then return plain(value) end
end

local function activeConfig()
    local id = C_ClassTalents and call(C_ClassTalents.GetActiveConfigID)
    if id then return id end
    local spec = C_SpecializationInfo
    local group = spec and call(spec.GetActiveSpecGroup)
    return group and call(spec.GetCombatConfigIDForSpecGroup, group)
end

local function read()
    local data = A.TalentData
    local configID = data and C_Traits and activeConfig()
    local config = configID and call(C_Traits.GetConfigInfo, configID)
    if type(config) ~= "table" or type(config.treeIDs) ~= "table" then return false end
    if not treeOf then
        treeOf = {}
        for tree, ids in ipairs(data.trees) do
            for _, id in ipairs(ids) do treeOf[id] = tree end
        end
    end
    local out, nodes = { ranks = {}, points = { 0, 0, 0 } }, 0
    for _, treeID in ipairs(config.treeIDs) do
        for _, nodeID in ipairs(call(C_Traits.GetTreeNodes, treeID) or {}) do
            local node = call(C_Traits.GetNodeInfo, configID, nodeID)
            if type(node) == "table" then
                nodes = nodes + 1
                local entryID = (node.activeEntry and node.activeEntry.entryID) or (node.entryIDs and node.entryIDs[1])
                local entry = entryID and call(C_Traits.GetEntryInfo, configID, entryID)
                local id = type(entry) == "table" and plain(entry.definitionID) or nil
                local rank = plain(node.ranksPurchased) or plain(node.activeRank) or plain(node.currentRank) or 0
                if id and rank > 0 then
                    if data.talents[id] then out.ranks[id] = rank end
                    local tree = treeOf[id]
                    if tree then out.points[tree] = out.points[tree] + rank end
                end
            end
        end
    end
    return nodes > 0 and out
end

local function mine()
    if cached == nil then
        local ok, out = pcall(read)
        cached = (ok and out) or false
    end
    return cached or nil
end

function T.Forget()
    cached = nil
end

-- The tree (1-3) with the most points; nil before the first one, or when unreadable.
function T.MainTree()
    local have, best, most = mine(), nil, 0
    for tree, points in ipairs(have and have.points or {}) do
        if points > most then best, most = tree, points end
    end
    return best
end

local function effects(ranks, form)
    local mult, conv = {}, {}
    for id, rank in pairs(ranks) do
        local talent = A.TalentData.talents[id]
        for _, e in ipairs(talent or {}) do
            local value = (e.r[math.min(rank, talent.max)] or 0) / 100
            if e.t == "pct" and (not e.form or e.form == form) then
                for _, stat in ipairs(e.stats) do mult[stat] = (mult[stat] or 1) * (1 + value) end
            elseif e.t == "conv" then
                conv[e.from] = conv[e.from] or {}
                conv[e.from][e.to] = (conv[e.from][e.to] or 0) + value
            end
        end
    end
    return mult, conv
end

local STATS = { "str", "agi", "sta", "int", "spi" }

-- A spec's weights for your talents: what its stats are worth apart from the talents they were worked out with,
-- multiplied and added up again with yours. `key` = "CLASS.SPEC".
function T.Weights(weights, key, form)
    local have, data = mine(), A.TalentData
    local built = data and data.built[key]
    if not (have and built) then return weights end
    local builtMult, builtConv = effects(built, form)
    local yourMult, yourConv = effects(have.ranks, form)
    -- ("spell power" heals as well)
    local function worth(stat)
        if stat == "sp" then return (weights.sp or 0) + (weights.heal or 0) end
        return weights[stat] or 0
    end
    local out = {}
    for name, value in pairs(weights) do out[name] = value end
    for _, stat in ipairs(STATS) do
        local own = (weights[stat] or 0) / (builtMult[stat] or 1)
        for to, share in pairs(builtConv[stat] or {}) do own = own - share * worth(to) end
        -- (a weight the talents would more than explain is left as it is)
        if own >= -0.05 * (weights[stat] or 0) then
            local new = math.max(0, own)
            for to, share in pairs(yourConv[stat] or {}) do new = new + share * worth(to) end
            new = new * (yourMult[stat] or 1)
            if new > 0 or weights[stat] then out[stat] = new end
        end
    end
    return out
end

-- Percent of hit your talents give: kind "phys" for attacks, "spell" for spells.
function T.Hit(kind)
    local have, total = mine(), 0
    for id, rank in pairs(have and have.ranks or {}) do
        local talent = A.TalentData.talents[id]
        for _, e in ipairs(talent or {}) do
            if e.t == "hit" and e.kind == kind then total = total + (e.r[math.min(rank, talent.max)] or 0) end
        end
    end
    return total
end

local watcher = CreateFrame and CreateFrame("Frame")
if watcher then
    for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE",
        "CHARACTER_POINTS_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED" }) do
        pcall(watcher.RegisterEvent, watcher, event)
    end
    watcher:SetScript("OnEvent", T.Forget)
end
