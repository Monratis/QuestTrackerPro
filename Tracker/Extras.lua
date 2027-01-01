-- Quest Tracker Pro, tracker: the rest of what the game's tracker shows, since ours replaces it: quest pop-ups,
-- achievements, recipes, collections, Traveler's Log activities, initiative tasks, bonus objectives and world
-- quests. The scenario block and the zone widgets stay the game's own (BlizzardTracker.lua), ours moving below
-- them. And the game's "fold the tracker" (its shortcut, Controller Forever's button) folds ours away.
local _, ns = ...
local S = ns.TrackerShare
local C = S.C
local addLine, addSection, lines = S.addLine, S.addSection, S.lines
local FONT_TEXT, FONT_TITLE = S.FONT_TEXT, S.FONT_TITLE

local MAX_CRITERIA = 5

local function inFight()
    return InCombatLockdown and InCombatLockdown() and true or false
end

local untrackMenu

-- Clicks as the game's tracker takes them: Shift with a chat line open links, without one it stops tracking.
function C.chatActive()
    if ChatFrameUtil and ChatFrameUtil.GetActiveWindow then return ChatFrameUtil.GetActiveWindow() and true or false end
    return ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow() and true or false
end

local function modified(action)
    return IsModifiedClick and IsModifiedClick(action) and true or false
end

local function linked(getLink)
    if not (modified("CHATLINK") and C.chatActive()
        and ((ChatFrameUtil and ChatFrameUtil.InsertLink) or ChatEdit_InsertLink)) then return false end
    local link = getLink and getLink()
    local insert = (ChatFrameUtil and ChatFrameUtil.InsertLink) or ChatEdit_InsertLink
    if link then insert(link) end
    return true
end

local function stopped(stop)
    stop()
    C.queueRender()
end

-- (the game's windows cannot be opened from an addon in a fight)
local function open(fn, ...)
    if fn and not inFight() then fn(...) end
end

-- One entry's click: opts { link, view, viewLabel, stop, modifier }.
local function entryClick(title, opts)
    return function(anchor, mouse)
        if linked(opts.link) then return end
        if mouse == "RightButton" then
            untrackMenu(anchor, title, opts.view, opts.viewLabel, opts.stop)
        elseif modified(opts.modifier or "QUESTWATCHTOGGLE") then
            stopped(opts.stop)
        elseif opts.view then
            opts.view()
        end
    end
end

function untrackMenu(anchor, title, view, viewLabel, stop)
    local items = { { label = "|cffffd100" .. title .. "|r" } }
    if view then items[#items + 1] = { label = viewLabel, run = view } end
    items[#items + 1] = { label = OBJECTIVES_STOP_TRACKING or "Stop tracking", run = function()
        stop()
        C.queueRender()
    end }
    C.openMenu(anchor, items)
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
local function row(y, x, text, font, color, o, extra)
    local l
    y, l = addLine(y, x, text, font, color, o)
    l.kind, l.extra = "extra", extra
    return y
end

local function title(y, text, extra, e)
    local group, item = e and e.group, e and e.item
    local o = group and { rightPad = C.GROUP_W } or nil
    local at, top = C.used + 1, y
    y = row(y, item and (S.ITEM_SIZE + 3) or C.markW, text, FONT_TITLE, C.questTitle, o, extra)
    if group then C.groupButton(lines[at], group) end
    -- (a task's usable item: its button beside the title, as on a quest)
    if item and S.wants then
        S.wants[#S.wants + 1] = { questID = e.itemQuest, item = item, line = lines[at] }
        y = math.max(y, top + S.ITEM_SIZE + (C.LINE_GAP or 1))
    end
    return y
end

local function objective(y, text, extra, finished, failed)
    return row(y, C.OBJ_INDENT, "- " .. text, FONT_TEXT, (failed and C.warn) or (finished and C.done) or C.text,
        { flat = true }, extra)
end

-- A section of entries { title, extra, { { text, finished, failed }, ... } }.
local function section(y, key, label, entries)
    if #entries == 0 then return y end
    if y > 0 then y = y + (C.sectionGap and C.sectionGap(y) or C.lay.sectionGap or 4) end
    local closed
    y, closed = addSection(y, key, label or key, #entries)
    if closed then return y end
    for i, e in ipairs(entries) do
        y = title(y, e.title, e.extra, e)
        for _, o in ipairs(e) do y = objective(y, o[1], e.extra, o[2], o[3]) end
        if i < #entries then y = y + C.lay.questGap end
    end
    return y
end

---------------------------------------------------------------------------
-- Quest pop-ups ("Quest discovered", "Click to complete"): first of all, as in the game's tracker
---------------------------------------------------------------------------
local function popups()
    local out, seen = {}, {}
    if not GetNumAutoQuestPopUps or (SplashFrame and SplashFrame:IsShown()) then return out end
    for i = 1, GetNumAutoQuestPopUps() do
        local id, kind = GetAutoQuestPopUp(i)
        local name = id and not seen[id] and not (C_QuestLog.IsQuestBounty and C_QuestLog.IsQuestBounty(id))
            and C_QuestLog.GetTitleForQuestID(id)
        if name and name ~= "" then
            seen[id] = true
            out[#out + 1] = { id = id, kind = kind, name = name }
        end
    end
    return out
end

local function openPopup(p)
    local show = p.kind == "COMPLETE" and ShowQuestComplete or ShowQuestOffer
    if not show then return end
    show(p.id)
    if RemoveAutoQuestPopUp then RemoveAutoQuestPopUp(p.id) end
    C.queueRender()
end

local function drawPopups(y)
    for _, p in ipairs(popups()) do
        local extra = { click = function() openPopup(p) end }
        local complete = p.kind == "COMPLETE"
        y = row(y, C.markW, p.name, FONT_TITLE, C.done, nil, extra)
        local done = QUEST_WATCH_POPUP_CLICK_TO_COMPLETE or "Click to complete quest"
        if C_QuestLog.IsQuestTask and C_QuestLog.IsQuestTask(p.id) then
            done = QUEST_WATCH_POPUP_CLICK_TO_COMPLETE_TASK or done
        end
        y = row(y, C.OBJ_INDENT, complete and done
            or (QUEST_WATCH_POPUP_QUEST_DISCOVERED or "Quest discovered!"), FONT_TEXT, C.accent, { flat = true }, extra)
        if not complete then
            y = row(y, C.OBJ_INDENT, QUEST_WATCH_POPUP_CLICK_TO_VIEW or "Click to view", FONT_TEXT, C.dim,
                { flat = true }, extra)
        end
        y = y + C.lay.questGap
    end
    return y
end

---------------------------------------------------------------------------
-- Achievements
---------------------------------------------------------------------------
local function tracked(kind)
    local T = C_ContentTracking
    local enum = Enum and Enum.ContentTrackingType
    if not (T and T.GetTrackedIDs and enum) then return {} end
    return T.GetTrackedIDs(enum[kind]) or {}
end

local function openAchievement(id)
    -- (the game's own way in: this client's window is not the one the older calls look for)
    open(ShowAchievementFrameForAchievement, id)
end

-- One redraw to come, for the clock that is due soonest.
local due, turn = nil, 0
function C.tickSoon(seconds, section)
    local s = S.settings()
    if (section and s.closed and s.closed[section]) or C.autoHidden() then return end
    if not (C_Timer and C_Timer.After) then return end
    seconds = seconds or 1
    local at = (GetTime and GetTime() or 0) + seconds
    if due and due <= at then return end
    due, turn = at, turn + 1
    local mine = turn
    C_Timer.After(seconds, function()
        if mine ~= turn then return end
        due = nil
        C.queueRender()
    end)
end

-- Timed achievements without listed criteria: the game tells their clock only in the update event.
local timed = {}
function C.achievementClock(achievementID, elapsed, duration)
    if achievementID and elapsed and duration then
        timed[achievementID] = { ends = GetTime() + duration - elapsed }
    end
end

local function clock(text, left, section)
    C.tickSoon(1, section or "x_ach")
    left = math.floor(left)
    return ("%s (%d:%02d)"):format(text, math.floor(left / 60), left % 60)
end

local function criteria(entry, id, description)
    local n = GetAchievementNumCriteria(id) or 0
    if n == 0 then
        if description and description ~= "" then
            local t, text, failed = timed[id], description, false
            if t then
                local left = t.ends - GetTime()
                if left > 0 then text = clock(text, left) else failed = true end
            end
            if IsAchievementEligible and not IsAchievementEligible(id) then failed = true end
            entry[#entry + 1] = { text, false, failed }
        end
        return
    end
    for i = 1, n do
        local text, kind, done, _, _, _, flags, asset, quantity, _, eligible, duration, elapsed =
            GetAchievementCriteriaInfo(id, i)
        if not done then
            if #entry >= MAX_CRITERIA then
                entry[#entry + 1] = { "..." }
                return
            end
            if description and flags and EVALUATION_TREE_FLAG_PROGRESS_BAR and bit
                and bit.band(flags, EVALUATION_TREE_FLAG_PROGRESS_BAR) == EVALUATION_TREE_FLAG_PROGRESS_BAR then
                text = (quantity or ""):gsub(" / ", "/") .. " " .. description
            elseif kind == CRITERIA_TYPE_ACHIEVEMENT and asset then
                text = select(2, GetAchievementInfo(asset)) or text
            end
            text = text or ""
            -- (a timed one: what is left of it, counted down while it runs)
            if duration and elapsed and elapsed < duration then text = clock(text, duration - elapsed) end
            entry[#entry + 1] = { text, false, eligible == false }
        end
    end
end

local function achievements()
    local out = {}
    for _, id in ipairs(tracked("Achievement")) do
        local _, name, _, _, _, _, _, description, _, _, _, _, mine = GetAchievementInfo(id)
        if name and not mine then
            local e = { title = name }
            local stop = function()
                C_ContentTracking.StopTracking(Enum.ContentTrackingType.Achievement, id,
                    Enum.ContentTrackingStopType.Manual)
            end
            e.extra = { click = entryClick(name, { stop = stop,
                link = function() return GetAchievementLink and GetAchievementLink(id) end,
                view = function() openAchievement(id) end,
                viewLabel = OBJECTIVES_VIEW_ACHIEVEMENT or "View achievement" }) }
            criteria(e, id, description)
            out[#out + 1] = e
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Recipes: what is still to get for them
---------------------------------------------------------------------------
local function reagent(entry, slot)
    local U = ProfessionsUtil
    local first = slot.reagents and slot.reagents[1]
    if not (U and first) or (U.IsReagentSlotRequired and not U.IsReagentSlotRequired(slot)) then return end
    local name
    if U.IsReagentSlotBasicRequired and not U.IsReagentSlotBasicRequired(slot) then
        name = slot.slotInfo and slot.slotInfo.slotText
    elseif first.itemID then
        name = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(first.itemID))
            or (GetItemInfo and GetItemInfo(first.itemID)) or "..."
    elseif first.currencyID then
        local info = C_CurrencyInfo.GetCurrencyInfo(first.currencyID)
        name = info and info.name
    end
    if not name then return end
    local need = slot.GetQuantityRequired and slot:GetQuantityRequired(first) or slot.quantityRequired or 1
    local have = U.AccumulateReagentsInPossession(slot.reagents) or 0
    entry[#entry + 1] = { ("%d/%d %s"):format(have, need, name), have >= need }
end

local function recipes()
    local out = {}
    local T = C_TradeSkillUI
    if not (T and T.GetRecipesTracked and ProfessionsUtil and ProfessionsUtil.GetRecipeSchematic) then return out end
    for _, recraft in ipairs({ false, true }) do
        for _, id in ipairs(T.GetRecipesTracked(recraft) or {}) do
            local schematic = ProfessionsUtil.GetRecipeSchematic(id, recraft)
            if schematic then
                local name = schematic.name or "?"
                if recraft and PROFESSIONS_CRAFTING_FORM_RECRAFTING_HEADER then
                    name = PROFESSIONS_CRAFTING_FORM_RECRAFTING_HEADER:format(name)
                end
                local e = { title = name }
                -- (a recraft opens nothing, as in the game's; a recipe not learned is inspected)
                local view = not recraft and function()
                    if not ProfessionsFrame and ProfessionsFrame_LoadUI then open(ProfessionsFrame_LoadUI) end
                    if T.IsRecipeProfessionLearned and not T.IsRecipeProfessionLearned(id) then
                        open(Professions and Professions.InspectRecipe, id)
                    else
                        open(T.OpenRecipe, id)
                    end
                end or nil
                e.extra = { click = entryClick(name, { view = view, modifier = "RECIPEWATCHTOGGLE",
                    viewLabel = PROFESSIONS_TRACKING_VIEW_RECIPE or "View recipe",
                    stop = function() T.SetRecipeTracked(id, false, recraft) end,
                    link = function() return T.GetRecipeLink and T.GetRecipeLink(id) end }) }
                for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do reagent(e, slot) end
                out[#out + 1] = e
            end
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Collections, Traveler's Log, initiative tasks
---------------------------------------------------------------------------
local function collectionClick(kind, id, name, target, targetID)
    local T = C_ContentTracking
    local function stop() T.StopTracking(kind, id, Enum.ContentTrackingStopType.Manual) end
    local types, targets = Enum.ContentTrackingType, Enum.ContentTrackingTargetType or {}
    local module = _G.AdventureObjectiveTracker
    local function view()
        if target == targets.Achievement then
            open(ShowAchievementFrameForAchievement, targetID)
        elseif target == targets.Profession and module and module.ClickProfessionTarget then
            open(module.ClickProfessionTarget, module, targetID)
        else
            open(ContentTrackingUtil and ContentTrackingUtil.OpenMapToTrackable, kind, id)
        end
    end
    local journal = kind == types.Appearance and module and module.OpenToAppearance
    return function(anchor, mouse)
        local U = ContentTrackingUtil
        if U and U.ProcessChatLink and U.ProcessChatLink(kind, id) then return end
        if mouse == "RightButton" then
            untrackMenu(anchor, name, journal and function() open(journal, module, id) end or nil,
                CONTENT_TRACKING_OPEN_JOURNAL_OPTION or "Open in journal", stop)
        elseif U and U.IsTrackingModifierDown and U.IsTrackingModifierDown() then
            stopped(stop)
        elseif kind == types.Appearance and modified("DRESSUP") then
            open(DressUpVisual, id)
        else
            view()
        end
    end
end

local function collections()
    local out = {}
    local T = C_ContentTracking
    if not (T and T.GetCollectableSourceTypes and T.GetCurrentTrackingTarget) then return out end
    for _, kind in ipairs(T.GetCollectableSourceTypes() or {}) do
        for _, id in ipairs(T.GetTrackedIDs(kind) or {}) do
            local target, targetID = T.GetCurrentTrackingTarget(kind, id)
            if target then
                local name = T.GetTitle(kind, id) or "?"
                local e = { title = name }
                e[1] = { T.GetObjectiveText(target, targetID) or CONTENT_TRACKING_RETRIEVING_INFO or "..." }
                e.extra = { click = collectionClick(kind, id, name, target, targetID) }
                out[#out + 1] = e
            end
        end
    end
    return out
end

local function requirements(name, list, opts)
    local e = { title = name }
    for _, r in ipairs(list or {}) do
        if not r.completed and r.requirementText then e[#e + 1] = { (r.requirementText:gsub(" / ", "/")) } end
    end
    e.extra = { click = entryClick(name, opts) }
    return e
end

local function activities()
    local out = {}
    local P = C_PerksActivities
    if not (P and P.GetTrackedPerksActivities) then return out end
    local t = P.GetTrackedPerksActivities()
    for _, id in ipairs(t and t.trackedIDs or {}) do
        local info = P.GetPerksActivityInfo(id)
        if info and not info.completed then
            out[#out + 1] = requirements(info.activityName or "?", info.requirementsList, {
                stop = function() P.RemoveTrackedPerksActivity(id) end,
                link = function() return P.GetPerksActivityChatLink and P.GetPerksActivityChatLink(id) end,
                view = function()
                    if not EncounterJournal and EncounterJournal_LoadUI then open(EncounterJournal_LoadUI) end
                    open(MonthlyActivitiesFrame_OpenFrameToActivity, id)
                end,
                viewLabel = OBJECTIVES_VIEW_IN_TRAVELERS_LOG or "View in Traveler's Log" })
        end
    end
    return out
end

local function endeavors()
    local out = {}
    local N = C_NeighborhoodInitiative
    if not (N and N.GetTrackedInitiativeTasks) then return out end
    local t = N.GetTrackedInitiativeTasks()
    for _, id in ipairs(t and t.trackedIDs or {}) do
        local info = N.GetInitiativeTaskInfo(id)
        if info and not info.completed then
            out[#out + 1] = requirements(info.taskName or "?", info.requirementsList, {
                stop = function() N.RemoveTrackedInitiativeTask(id) end,
                link = function() return N.GetInitiativeTaskChatLink and N.GetInitiativeTaskChatLink(id) end,
                view = function() open(HousingFramesUtil and HousingFramesUtil.OpenFrameToTaskID, id) end,
                viewLabel = OBJECTIVES_VIEW_IN_ENDEAVORS_TAB or "View in Endeavors" })
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Bonus objectives of the area, and world quests (of the area, then watched)
---------------------------------------------------------------------------
local function task(id, watched)
    local inArea, _, n, name = GetTaskInfo(id)
    if not n or not (watched or inArea) then return nil end
    local e = { title = name or C_QuestLog.GetTitleForQuestID(id) or "?" }
    for i = 1, n do
        local text, kind, finished = GetQuestObjectiveInfo(id, i, false)
        if text and text ~= "" then
            if kind == "progressbar" and not finished and GetQuestProgressBarPercent and not text:find("%", 1, true) then
                text = ("%s (%d%%)"):format(text, math.floor(GetQuestProgressBarPercent(id) or 0))
            end
            e[#e + 1] = { text, finished }
        end
    end
    local Q = C_QuestLog
    local threat = Q.IsThreatQuest and Q.IsThreatQuest(id) or false
    local world = watched or (Q.IsWorldQuest and Q.IsWorldQuest(id))
    if threat and Q.IsComplete and Q.IsComplete(id) then
        local index = Q.GetLogIndexForQuestID and Q.GetLogIndexForQuestID(id)
        local text = index and GetQuestLogCompletionText and GetQuestLogCompletionText(index)
        e[#e + 1] = { text or QUEST_WATCH_QUEST_READY or "Ready to turn in", true }
    end
    -- (running out: said as the game's tracker says it)
    if world and QuestUtils_ShouldDisplayExpirationWarning and QuestUtils_ShouldDisplayExpirationWarning(id) then
        local minutes = C_TaskQuest and C_TaskQuest.GetQuestTimeLeftMinutes and C_TaskQuest.GetQuestTimeLeftMinutes(id)
        if minutes and minutes > 0 and minutes < (WORLD_QUESTS_TIME_CRITICAL_MINUTES or 15) then
            local left = SecondsToTime and SecondsToTime(minutes * 60) or (minutes .. " min")
            e[#e + 1] = { (BONUS_OBJECTIVE_TIME_LEFT or "Time left: %s"):format(left), false, true }
            C.tickSoon(10, "x_world")
        end
    end
    e.group = C.canGroup and C.canGroup(id) and id or nil
    e.extra = { tooltip = C.taskTooltip and function(owner) C.taskTooltip(owner, id, e.title) end }
    e.item = S.questItem and S.questItem(id, Q.IsComplete and Q.IsComplete(id)) or nil
    e.itemQuest = e.item and id or nil
    if world or threat then
        e.extra.click = function(anchor, mouse)
            if linked(function() return GetQuestLink and GetQuestLink(id) end) then return end
            local function stop()
                -- (not QuestUtil's: that redraws the game's whole tracker from our code)
                C_QuestLog.RemoveWorldQuestWatch(id)
            end
            if mouse == "RightButton" then
                if watched and not threat then untrackMenu(anchor, e.title, nil, nil, stop) end
            elseif watched and not threat and IsShiftKeyDown() then
                stopped(stop)
            else
                local map = C_TaskQuest and C_TaskQuest.GetQuestZoneID and C_TaskQuest.GetQuestZoneID(id)
                if map then C.tellMap(map) end
            end
        end
    end
    return e
end

-- A scenario's bonus steps: the game's bonus module draws them, and that one is muted.
local function bonusSteps(out)
    local Sc, Info = C_Scenario, C_ScenarioInfo
    if not (Sc and Sc.GetBonusSteps and Info and Info.GetCriteriaInfoByStep) then return end
    local steps = Sc.GetBonusSteps() or {}
    -- (one step replaces another once that one is done: the game's tracker shows one of the two)
    local gone = {}
    for _, pair in ipairs(Sc.GetSupersededObjectives and Sc.GetSupersededObjectives() or {}) do
        local later, earlier = pair[1], pair[2]
        local _, _, count = Sc.GetStepInfo(earlier)
        local done = true
        for i = 1, count or 0 do
            local c = Info.GetCriteriaInfoByStep(earlier, i)
            if c and not c.completed then done = false end
        end
        gone[done and earlier or later] = true
    end
    for _, step in ipairs(steps) do
        local name, _, count, failed, _, _, show = Sc.GetStepInfo(step)
        if name and show ~= false and not gone[step] then
            local e = { title = name }
            for i = 1, count or 0 do
                local c = Info.GetCriteriaInfoByStep(step, i)
                if c and c.description then
                    local text = c.description
                    if not (c.isFormatted or c.isWeightedProgress) then
                        text = ("%d/%d %s"):format(c.quantity or 0, c.totalQuantity or 0, text)
                    end
                    if c.duration and c.elapsed and c.duration > 0 and c.elapsed < c.duration and not c.completed then
                        text = clock(text, c.duration - c.elapsed, "x_bonus")
                    end
                    e[#e + 1] = { text, c.completed, failed or c.failed }
                end
            end
            out[#out + 1] = e
        end
    end
end

local function tasks()
    local bonus, world, seen = {}, {}, {}
    local Q = C_QuestLog
    bonusSteps(bonus)
    if not GetTaskInfo then return bonus, world end
    for _, id in ipairs(GetTasksTable and GetTasksTable() or {}) do
        local isWorld = Q.IsWorldQuest and Q.IsWorldQuest(id)
        if not (Q.GetQuestWatchType and Q.GetQuestWatchType(id)) then
            local e = task(id, false)
            if e then
                seen[id] = true
                local list = isWorld and world or bonus
                list[#list + 1] = e
            end
        end
    end
    for i = 1, Q.GetNumWorldQuestWatches and Q.GetNumWorldQuestWatches() or 0 do
        local id = Q.GetQuestIDForWorldQuestWatchIndex(i)
        local e = id and not seen[id] and task(id, true)
        if e then world[#world + 1] = e end
    end
    return bonus, world
end

---------------------------------------------------------------------------
-- Drawing. A group that fails leaves no rows behind; the rest stands.
---------------------------------------------------------------------------
local function guard(y, fn)
    local used, wanted = C.used, S.wants and #S.wants
    local ok, result = pcall(fn, y)
    if ok then return result end
    for i = C.used, used + 1, -1 do
        if lines[i] then lines[i]:Hide() end
    end
    C.used = used
    for i = S.wants and #S.wants or 0, (wanted or 0) + 1, -1 do S.wants[i] = nil end
    ns.lastExtraError = result
    return y
end

function C.drawPopups(y)
    return guard(y, drawPopups)
end

-- A companion's sections (API.SetExternalSection): clicks as on the game's own entries.
local function external(y)
    local sections = ns.externalSections
    if not sections then return y end
    local keys = {}
    for key in pairs(sections) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local data = sections[key]
        local e = { title = data.title, extra = { click = entryClick(data.title, {
            view = data.click, viewLabel = SHOW_MAP or "Show map", stop = data.stop }) } }
        for _, text in ipairs(data.lines) do e[#e + 1] = { text } end
        y = section(y, "x_ext_" .. key, data.header, { e })
    end
    return y
end

local GROUPS = {
    { "x_ach", "TRACKER_HEADER_ACHIEVEMENTS", achievements },
    { "x_collect", "ADVENTURE_TRACKING_MODULE_HEADER_TEXT", collections },
    { "x_activity", "TRACKER_HEADER_MONTHLY_ACTIVITIES", activities },
    { "x_endeavor", "TRACKER_HEADER_INITIATIVE_TASKS", endeavors },
    { "x_recipe", "PROFESSIONS_TRACKER_HEADER_PROFESSION", recipes },
    { "x_bonus", "TRACKER_HEADER_BONUS_OBJECTIVES", function(found) return found.bonus end },
    { "x_world", "TRACKER_HEADER_WORLD_QUESTS", function(found) return found.world end },
}

function C.drawExtras(y)
    local found = {} -- (tasks read once for both of their groups)
    local ok, bonus, world = pcall(tasks)
    found.bonus, found.world = ok and bonus or {}, ok and world or {}
    if not ok then ns.lastExtraError = bonus end
    y = guard(y, external)
    for _, g in ipairs(GROUPS) do
        y = guard(y, function(at) return section(at, g[1], _G[g[2]], g[3](found)) end)
    end
    return y
end

---------------------------------------------------------------------------
-- Room for the game's own blocks
---------------------------------------------------------------------------
-- The scenario block and the zone widgets stand where the game's tracker stands (BlizzardTracker.lua). While one
-- of them lies over ours, ours moves below it; the saved place is untouched and taken back afterwards.
local function box(f)
    local l, r, t, b = f:GetLeft(), f:GetRight(), f:GetTop(), f:GetBottom()
    if not (l and r and t and b) then return nil end
    local k = f:GetEffectiveScale()
    return l * k, r * k, t * k, b * k
end

function C.dodgeKept()
    local f = C.frame
    if not (f and f:IsShown()) or f.sizing or f.moving then return end
    if f.IsProtected and f:IsProtected() and inFight() then return end
    if C.dodged then
        C.dodged = nil
        S.placeFrame()
    end
    local left, right, top, bottom = box(f)
    if not left then return end
    -- (below one block can be onto the next: again from there)
    local low, height = nil, top - bottom
    local kept = S.keptTrackers or {}
    for _ = 1, #kept do
        for _, name in ipairs(kept) do
            local t = _G[name]
            if t and t:IsVisible() and (t:GetHeight() or 0) > 1 then
                local l, r, tt, tb = box(t)
                local at = low or top
                if l and l < right and r > left and tb < at and tt > at - height then low = math.min(low or tb, tb) end
            end
        end
    end
    if not low then return end
    local k = f:GetEffectiveScale()
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left / k, low / k - 4)
    C.dodged = true
end

local dodgeAsked
local function dodgeSoon()
    if dodgeAsked then return end
    dodgeAsked = true
    C_Timer.After(0, function()
        dodgeAsked = false
        local was = C.dodged
        C.dodgeKept()
        -- (the item buttons stand by coordinates: after the move, in the next frame)
        if (was or C.dodged) and S.syncItems then C_Timer.After(0, S.syncItems) end
    end)
end

local hookedKept = {}
local function hookKept()
    for _, name in ipairs(S.keptTrackers or {}) do
        local t = _G[name]
        if t and t.EndLayout and not hookedKept[t] then
            hookedKept[t] = true
            hooksecurefunc(t, "EndLayout", dodgeSoon)
        end
    end
end

---------------------------------------------------------------------------
-- Folded away by the game's own tracker switch
---------------------------------------------------------------------------
-- The game's tracker is muted, not gone: Controller Forever's "Show / Hide Quest Tracker" and macros still fold
-- it, and ours goes and comes with it (the game's LB + RB + D-pad Up gives it the pad: below). Session only, as the game's own.
function C.padToggle(collapsed)
    -- (remembered while ours is off too: switched on, it is as the game's is)
    C.padHidden = collapsed and true or nil
    if S.settings().enabled ~= false and C.queueRender then C.queueRender(true) end
end

-- The game's quest shortcut hands the pad to its tracker, unseen under ours: ours takes it (MonraGamepad.GivePad).
function C.padTake()
    local pad = _G.MonraGamepad
    if S.settings().enabled == false or not (pad and pad.GivePad and C.frame) then return false end
    return pad.GivePad(C.frame)
end

-- The game's tracker gives the pad up: so does ours.
function C.padDrop()
    local pad = _G.MonraGamepad
    if pad and pad.DropPad and C.frame then pad.DropPad(C.frame) end
end

-- Edit Mode's "Text Size" of the game's tracker sizes ours, when it is moved there (not when a layout loads).
local lastSize
function C.editTextSize(size)
    local was = lastSize
    lastSize = size
    local edit = _G.EditModeManagerFrame
    if was and size ~= was and edit and edit:IsShown() and C.setSize then
        C.setSize(size - (S.settings().fontSize or 13))
    end
end

local hookedFold
local function hookFold()
    local otf = _G.ObjectiveTrackerFrame
    if hookedFold or not (otf and otf.SetCollapsed and hooksecurefunc) then return end
    hookedFold = true
    hooksecurefunc(otf, "SetCollapsed", function(_, collapsed) C.padToggle(collapsed) end)
    if otf.FocusGamepad then hooksecurefunc(otf, "FocusGamepad", function() C.padTake() end) end
    if otf.UnfocusGamepad then hooksecurefunc(otf, "UnfocusGamepad", function() C.padDrop() end) end
    local manager = _G.ObjectiveTrackerManager
    if manager and manager.SetTextSize then
        hooksecurefunc(manager, "SetTextSize", function(_, size) C.editTextSize(size) end)
    end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
if CreateFrame then
    local ev = CreateFrame("Frame")
    ev:RegisterEvent("PLAYER_LOGIN")
    for _, name in ipairs({ "CONTENT_TRACKING_UPDATE", "TRACKED_ACHIEVEMENT_UPDATE", "TRACKED_ACHIEVEMENT_LIST_CHANGED",
        "ACHIEVEMENT_EARNED", "TRACKED_RECIPE_UPDATE", "CURRENCY_DISPLAY_UPDATE", "TRACKABLE_INFO_UPDATE",
        "TRACKING_TARGET_INFO_UPDATE", "PERKS_ACTIVITIES_TRACKED_UPDATED", "PERKS_ACTIVITY_COMPLETED",
        "INITIATIVE_TASKS_TRACKED_UPDATED",
        "PERKS_ACTIVITIES_TRACKED_LIST_CHANGED", "INITIATIVE_TASKS_TRACKED_LIST_CHANGED", "NEIGHBORHOOD_INITIATIVE_UPDATED",
        "TRANSMOG_COLLECTION_SOURCE_ADDED", "HOUSE_DECOR_ADDED_TO_CHEST", "CRITERIA_COMPLETE", "SCENARIO_UPDATE", "SCENARIO_CRITERIA_UPDATE", "QUEST_AUTOCOMPLETE",
        "SCENARIO_COMPLETED", "SCENARIO_BONUS_VISIBILITY_UPDATE" }) do
        pcall(ev.RegisterEvent, ev, name)
    end
    ev:RegisterEvent("PLAYER_MONEY")
    ev:SetScript("OnEvent", function(_, event, id, _, elapsed, duration)
        if event == "PLAYER_MONEY" then
            -- (only while a quest shown still asks for money)
            if C.needsMoney and C.queueRender then C.queueRender() end
            return
        end
        if event == "TRACKED_ACHIEVEMENT_UPDATE" then C.achievementClock(id, elapsed, duration) end
        if event == "PLAYER_LOGIN" then
            hookFold()
            if hooksecurefunc then hookKept() end
            if hooksecurefunc and type(_G.AddAutoQuestPopUp) == "function" then
                -- (a pop-up unfolds the tracker, as the game's does)
                hooksecurefunc("AddAutoQuestPopUp", function()
                    local s = S.settings()
                    if s.collapsed then
                        s.collapsed, s.autoFolded = false, nil
                        C.foldOverride = true -- (not folded again by the fight or the instance)
                    end
                    if C.queueRender then C.queueRender() end
                end)
            end
            if hooksecurefunc and type(_G.RemoveAutoQuestPopUp) == "function" then
                hooksecurefunc("RemoveAutoQuestPopUp", function() if C.queueRender then C.queueRender() end end)
            end
            return
        end
        if C.queueRender then C.queueRender() end
    end)
end
