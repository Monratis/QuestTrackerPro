-- Quest Tracker Pro, tracker: Blizzard's quest tracker, muted while ours is on.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local S = ns.TrackerShare
local C = S.C

---------------------------------------------------------------------------
-- Blizzard's tracker, muted while ours is on
---------------------------------------------------------------------------
-- Muted, not hidden: Blizzard's tracker stays shown but at
-- alpha 0 and click-through. No Hide(): its OnHide relayouts the managed frame container from our code, which
-- taints it. Only the tracker's named click sinks are switched off (never by walking children), and only frames
-- that were on, so the restore cannot turn on something Blizzard left off. EnableMouse runs no script and these
-- frames are not protected, so it is taint-free and legal in combat.

local setBlizzardMuted
do
local SUB_TRACKERS = { "ScenarioObjectiveTracker", "UIWidgetObjectiveTracker", "CampaignQuestObjectiveTracker",
    "QuestObjectiveTracker", "AdventureObjectiveTracker", "AchievementObjectiveTracker",
    "MonthlyActivitiesObjectiveTracker", "ProfessionsRecipeTracker", "BonusObjectiveTracker",
    "WorldQuestObjectiveTracker", "InitiativeTasksObjectiveTracker" }

-- These two draw through the UI widget pool GameTooltip shares; touching their blocks taints it.
local function sharesWidgetPool(tracker)
    return tracker == _G.ScenarioObjectiveTracker or tracker == _G.UIWidgetObjectiveTracker
end

-- The scenario block and the zone widgets stay the game's own, seen through the muted tracker: stages, timers and
-- event bars as they are, with nothing of theirs touched (a draw flag only).
local function keepSeen(on)
    for _, name in ipairs({ "ScenarioObjectiveTracker", "UIWidgetObjectiveTracker" }) do
        local t = _G[name]
        if t and t.SetIgnoreParentAlpha then t:SetIgnoreParentAlpha(on) end
    end
end
S.keptTrackers = { "ScenarioObjectiveTracker", "UIWidgetObjectiveTracker" }

local mouseOffSet = setmetatable({}, { __mode = "k" }) -- frame -> 1 clicks, 2 motion, 3 both
local hookedTrackers = setmetatable({}, { __mode = "k" })
local muted, blizzardHooked, muteCombatPending = false, false, false

local function mouseOff(f)
    if not (f and f.IsMouseEnabled) or mouseOffSet[f] then return end
    if InCombatLockdown and InCombatLockdown() then
        muteCombatPending = true
        return
    end
    local mode
    if f.IsMouseClickEnabled and f.IsMouseMotionEnabled then
        mode = (f:IsMouseClickEnabled() and 1 or 0) + (f:IsMouseMotionEnabled() and 2 or 0)
    else
        mode = f:IsMouseEnabled() and 3 or 0
    end
    if mode == 0 then return end
    mouseOffSet[f] = mode
    f:EnableMouse(false)
end

local function blockMouseOff(block)
    mouseOff(block)
    mouseOff(block.HeaderButton)
    mouseOff(block.ItemButton)
    mouseOff(block.poiButton)
    if type(block.usedLines) == "table" then
        for _, line in pairs(block.usedLines) do
            if type(line) == "table" then mouseOff(line) end
        end
    end
    if type(block.addedRegions) == "table" then
        for region in pairs(block.addedRegions) do
            if type(region) == "table" then
                mouseOff(region)
                mouseOff(region.Bar)
            end
        end
    end
end

local function eachTracker(fn)
    local seen = {}
    local otf = _G.ObjectiveTrackerFrame
    local modules = otf and (otf.modules or otf.MODULES)
    if type(modules) == "table" then
        for _, t in ipairs(modules) do
            if t and not seen[t] then
                seen[t] = true
                fn(t)
            end
        end
    end
    for _, name in ipairs(SUB_TRACKERS) do
        local t = _G[name]
        if t and not seen[t] then
            seen[t] = true
            fn(t)
        end
    end
end

local function trackerMouseOff(tracker)
    -- (the two kept in sight keep their own button too)
    if sharesWidgetPool(tracker) then return end
    if tracker.Header then mouseOff(tracker.Header.MinimizeButton) end
    if type(tracker.usedBlocks) ~= "table" then return end
    for _, byTemplate in pairs(tracker.usedBlocks) do
        if type(byTemplate) == "table" then
            for _, block in pairs(byTemplate) do
                if type(block) == "table" then blockMouseOff(block) end
            end
        end
    end
end

-- Blocks Blizzard hands out while muted come through AddBlock already laid out.
local function hookTracker(tracker)
    if hookedTrackers[tracker] or sharesWidgetPool(tracker) or not tracker.AddBlock then return end
    hookedTrackers[tracker] = true
    hooksecurefunc(tracker, "AddBlock", function(_, block)
        if muted and block then blockMouseOff(block) end
    end)
    if tracker.AddObjective then
        hooksecurefunc(tracker, "AddObjective", function(_, block)
            if muted and block then blockMouseOff(block) end
        end)
    end
end

-- Classic clients have QuestWatchFrame instead of the modern ObjectiveTrackerFrame.
local function blizzardTracker()
    return _G.ObjectiveTrackerFrame or _G.QuestWatchFrame
end

local function isGamepadStyle()
    local mg = _G.MonraGamepad
    if type(mg) == "table" and type(mg.IsGamepadStyle) == "function" then
        local ok, isPad = pcall(mg.IsPadInterface or mg.IsGamepadStyle)
        if ok then return isPad == true end
    end
    return false
end

local wantBlizzardMuted = false

function setBlizzardMuted(on)
    wantBlizzardMuted = on and true or false
    local q = ns.db and ns.db.quests
    if on and q and q.padShow == false and isGamepadStyle() then on = false end
    local otf = blizzardTracker()
    if not otf then return end
    if not on and not muted then return end
    if on and not blizzardHooked then
        blizzardHooked = true
        -- Edit Mode, managed frames and other addons set the alpha back.
        hooksecurefunc(otf, "SetAlpha", function(self, a)
            if muted and a ~= 0 then
                if InCombatLockdown and InCombatLockdown() then
                    muteCombatPending = true
                else
                    self:SetAlpha(0)
                end
            end
        end)
        local qtf = _G.QuestTimerFrame
        if qtf and qtf.SetAlpha then
            hooksecurefunc(qtf, "SetAlpha", function(self, a)
                if muted and a ~= 0 and self.GetParent and self:GetParent() ~= otf then
                    if InCombatLockdown and InCombatLockdown() then
                        muteCombatPending = true
                    else
                        self:SetAlpha(0)
                    end
                end
            end)
        end
        if otf == _G.ObjectiveTrackerFrame then
            eachTracker(hookTracker)
            if otf.AddModule then
                hooksecurefunc(otf, "AddModule", function(_, module)
                    if not module then return end
                    C_Timer.After(0, function()
                        hookTracker(module)
                        if muted then trackerMouseOff(module) end
                    end)
                end)
            end
        end
    end
    muted = on
    keepSeen(on)
    if InCombatLockdown and InCombatLockdown() then
        muteCombatPending = true
        return
    end
    if on then
        otf:SetAlpha(0)
        local master = otf.HeaderMenu or otf.Header
        if master then
            mouseOff(master.MinimizeButton)
            mouseOff(master.FilterButton)
        end
        if otf == _G.ObjectiveTrackerFrame then eachTracker(trackerMouseOff) else mouseOff(otf) end
        local qtf = _G.QuestTimerFrame
        if qtf then
            mouseOff(qtf)
            if qtf.GetParent and qtf:GetParent() ~= otf and qtf.SetAlpha then qtf:SetAlpha(0) end
        end
    else
        -- Restore exactly what was switched off, wherever Blizzard's pools moved those frames since.
        local inCombat = InCombatLockdown and InCombatLockdown()
        for f, mode in pairs(mouseOffSet) do
            if inCombat and f.IsProtected and f:IsProtected() then
                muteCombatPending = true
            else
                mouseOffSet[f] = nil
                if mode == 3 or not f.SetMouseClickEnabled then
                    f:EnableMouse(true)
                elseif mode == 1 then
                    pcall(f.SetMouseClickEnabled, f, true)
                else
                    pcall(f.SetMouseMotionEnabled, f, true)
                end
            end
        end
        otf:SetAlpha(1)
        local qtf = _G.QuestTimerFrame
        if qtf and qtf.GetParent and qtf:GetParent() ~= otf and qtf.SetAlpha then qtf:SetAlpha(1) end
    end
end
function C.flushBlizzardMute()
    if muteCombatPending then
        muteCombatPending = false
        setBlizzardMuted(wantBlizzardMuted)
    end
end
if type(_G.MonraGamepad) == "table" and type(_G.MonraGamepad.OnStyleChanged) == "function" then
    _G.MonraGamepad.OnStyleChanged(function()
        if C.renderBody then
            C.renderBody()
        else
            setBlizzardMuted(wantBlizzardMuted)
        end
    end)
end
end -- muting

-- For the Tracker/ files after this one.
S.setBlizzardMuted = setBlizzardMuted
