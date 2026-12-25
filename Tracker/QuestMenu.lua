-- Quest Tracker Pro, tracker: what a player does with one quest (the right-click menu, minimise, hide) and
-- folding or hiding the whole tracker in combat and in instances.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C

local function store(key)
    local db = ns.InitDB and ns.InitDB()
    if not db then return {} end
    db[key] = db[key] or {}
    return db[key]
end

local function redraw()
    if ns.Route and ns.Route.Forget then ns.Route.Forget() end
    if C.queueRender then C.queueRender(true) end
end

---------------------------------------------------------------------------
-- Hidden quests: questID -> "menu" (hidden here: stays so) or "log" (untracked in the game: back when tracked
-- again). Two kinds because the game puts a quest back on its watch list by itself at every bit of progress
-- (autoQuestWatch), which must not bring back one hidden from our menu.
---------------------------------------------------------------------------
function C.hidden()
    return store("hidden")
end

-- The game's watch list changed (Body.lua's hooks).
function C.onWatch(questID, off)
    local hidden = C.hidden()
    if off then
        hidden[questID] = hidden[questID] or "log"
    elseif hidden[questID] == "log" then
        hidden[questID] = nil
    end
end

function C.hideQuest(questID)
    C.hidden()[questID] = "menu"
    if ns.Arrow and ns.Arrow.Release then ns.Arrow.Release(questID) end
    -- (the arrow off: the game's chosen quest is the pick, and it would keep this one shown)
    local ST = C_SuperTrack
    if ST and ST.SetSuperTrackedQuestID and ST.GetSuperTrackedQuestID() == questID then pcall(ST.SetSuperTrackedQuestID, 0) end
    if C_QuestLog.RemoveQuestWatch then pcall(C_QuestLog.RemoveQuestWatch, questID) end
    redraw()
end

function C.unhideQuest(questID, later)
    C.hidden()[questID] = nil
    C.untracked()[questID] = nil
    if C_QuestLog.AddQuestWatch then pcall(C_QuestLog.AddQuestWatch, questID) end
    if not later then redraw() end
end

-- A quest gone from the log: nothing is remembered about it, should it be taken again.
function C.forgetQuestChoices(questID)
    C.hidden()[questID] = nil
    store("minimized")[questID] = nil
end

-- The log without the hidden quests, and the hidden ones of it.
function C.picked()
    local A = ns.Arrow
    return A and A.Picked and A.Picked() or nil
end

function C.splitHidden(all)
    local hidden = C.hidden()
    local shown, gone = {}, {}
    -- (picked on the map since: shown while it is the pick)
    local picked = C.picked()
    for _, e in ipairs(all) do
        if hidden[e.id] and e.id ~= picked then gone[#gone + 1] = e else shown[#shown + 1] = e end
    end
    return shown, gone
end

---------------------------------------------------------------------------
-- Minimised quests: only the title line (and its clock)
---------------------------------------------------------------------------
function C.isMinimized(questID)
    return store("minimized")[questID] == true
end

function C.toggleMinimized(questID)
    local m = store("minimized")
    m[questID] = not m[questID] or nil
    if C.queueRender then C.queueRender(true) end
end

---------------------------------------------------------------------------
-- The menus (the drop-down of Core/Theme.lua: it also works with a controller)
---------------------------------------------------------------------------
local function open(anchor, items)
    if not (ns.Theme and ns.Theme.OpenMenu) then return end
    if ns.HideTooltip then ns.HideTooltip() end
    if C.hideCard then C.hideCard() end
    local run = {}
    for i, item in ipairs(items) do
        item.id = i
        run[i] = item.run
    end
    ns.Theme.OpenMenu(anchor, items, nil, function(i)
        if run[i] then run[i]() end
    end)
end

C.openMenu = open

-- The game keeps a new player's quests tracked.
function C.canUntrack()
    local P = C_PlayerInfo
    return not (P and P.IsPlayerNPERestricted and P.IsPlayerNPERestricted())
end

function C.questMenuItems(questID, title)
    local items = { { label = "|cffffd100" .. (title or ("#" .. questID)) .. "|r" } }
    local function add(label, run) items[#items + 1] = { label = label, run = run } end
    add(C.isMinimized(questID) and L.QM_MAXIMIZE or L.QM_MINIMIZE, function() C.toggleMinimized(questID) end)
    -- ("Focus" of the game's tracker menu, in the game's own words)
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID and SUPER_TRACK_QUEST and STOP_SUPER_TRACK_QUEST then
        local on = C_SuperTrack.GetSuperTrackedQuestID() == questID
        add(on and STOP_SUPER_TRACK_QUEST or SUPER_TRACK_QUEST, function()
            C_SuperTrack.SetSuperTrackedQuestID(on and 0 or questID)
        end)
    end
    if C.canUntrack() then add(L.QM_HIDE, function() C.hideQuest(questID) end) end
    add(L.QM_DETAILS, function() S.showDetails(questID) end)
    add(L.QM_MAP, function() S.showInLog(questID) end)
    add(L.QM_LINK, function() S.linkQuest(questID, title) end)
    if IsInGroup and IsInGroup() then add(L.QT_D_SHARE, function() C.shareQuest(questID) end) end
    add(L.QT_D_ABANDON, function() C.abandonQuest(questID) end)
    local s = S.settings()
    add(s.locked and L.QM_UNLOCK or L.QM_LOCK, function()
        s.locked = not s.locked
        if C.queueRender then C.queueRender(true) end
    end)
    return items
end

function C.questMenu(anchor, questID, title)
    open(anchor, C.questMenuItems(questID, title))
end

function C.hiddenMenu(anchor, list)
    local items = {}
    for _, e in ipairs(list) do
        local id = e.id
        items[#items + 1] = { label = e.info.title or ("#" .. id), run = function() C.unhideQuest(id) end }
    end
    if #list > 1 then
        items[#items + 1] = { label = "|cff66ccff" .. L.QM_SHOW_ALL .. "|r", run = function()
            for _, e in ipairs(list) do C.unhideQuest(e.id, true) end
            redraw()
        end }
    end
    open(anchor, items)
end

---------------------------------------------------------------------------
-- In combat and in instances: fold or hide
---------------------------------------------------------------------------
local function wants(combatKey, instanceKey)
    local s = S.settings()
    local fighting = C.inCombat or (InCombatLockdown and InCombatLockdown())
    return (fighting and s[combatKey] or S.here.inInstance and s[instanceKey]) and true or false
end

function C.autoHidden()
    -- (folded away with the game's tracker: Extras.lua)
    return C.padHidden or wants("combatHide", "instanceHide")
end

-- Folds through the same switch as a click on the header, and undoes only its own fold. A click on the header
-- meanwhile (C.foldByHand) is left alone until the fight or the instance is over.
function C.autoFold()
    local s = S.settings()
    if not wants("combatCollapse", "instanceCollapse") then
        C.foldOverride = nil
        if s.autoFolded then s.collapsed, s.autoFolded = false, nil end
    elseif not C.foldOverride and not s.collapsed then
        s.collapsed, s.autoFolded = true, true
    end
end

function C.foldByHand()
    C.foldOverride = true
    S.settings().autoFolded = nil
end

-- A hidden tracker is drawn as ever (reminders and the route go on) and then put away with its item buttons.
local renderBody = C.renderBody
function C.renderBody(...)
    renderBody(...)
    if C.frame and C.autoHidden() and C.frame:IsShown() then
        C.frame:Hide()
        S.syncItems()
    end
end
