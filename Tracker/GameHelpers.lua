-- Quest Tracker Pro, tracker: what the game hangs on its own tracker, unseen under ours: the "Find Group" button,
-- the reward preview of bonus objectives and world quests, and the tutorial arrows.
local _, ns = ...
local S = ns.TrackerShare
local C = S.C
local lines = S.lines

---------------------------------------------------------------------------
-- Find Group
---------------------------------------------------------------------------
C.GROUP_W = 18

-- (our own memory of the answer: asking through QuestUtil would fill the cache the game's tracker reads, from our code)
local groupable = {}
function C.canGroup(questID)
    if S.settings().findGroup == false then return false end
    local lfg = _G.C_LFGList
    if not (questID and LFGListUtil_FindQuestGroup and lfg and lfg.CanCreateQuestGroup) then return false end
    if groupable[questID] == nil then
        local ok, yes = pcall(lfg.CanCreateQuestGroup, questID)
        if not ok then return false end
        groupable[questID] = yes == true
    end
    return groupable[questID]
end

local function groupEnter(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(TOOLTIP_TRACKER_FIND_GROUP_BUTTON or "Find Group", 1, 1, 1)
    GameTooltip:Show()
end

-- The game's green eye at the right end of a quest's title line (the line was drawn C.GROUP_W short).
function C.groupButton(line, questID)
    local b = line.group
    if not b then
        b = CreateFrame("Button", nil, line)
        b:SetSize(16, 16)
        b:SetPoint("TOPLEFT", line, "TOPRIGHT", 2, 1)
        b:SetNormalTexture("Interface\\Buttons\\UI-SquareButton-Up")
        b:SetPushedTexture("Interface\\Buttons\\UI-SquareButton-Down")
        local eye = b:CreateTexture(nil, "OVERLAY")
        eye:SetAtlas("socialqueuing-icon-eye")
        eye:SetSize(9, 9)
        eye:SetPoint("CENTER", -1, 0)
        b:SetScript("OnClick", function(self)
            -- (the group finder's window cannot be opened from an addon in a fight)
            if InCombatLockdown and InCombatLockdown() then return end
            LFGListUtil_FindQuestGroup(self.questID, true)
        end)
        b:SetScript("OnEnter", groupEnter)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        line.group = b
    end
    b.questID = questID
    b:Show()
end

---------------------------------------------------------------------------
-- Rewards of a bonus objective or world quest, on hover (the game's tracker shows them there)
---------------------------------------------------------------------------
local function money(amount)
    if GetMoneyString then return GetMoneyString(amount) end
    return ("%dg %ds %dc"):format(math.floor(amount / 10000), math.floor(amount / 100) % 100, amount % 100)
end

function C.rewardLines(questID)
    local out = {}
    local function add(text, icon) out[#out + 1] = icon and ("|T%s:14:14|t %s"):format(icon, text) or text end
    local xp = GetQuestLogRewardXP and GetQuestLogRewardXP(questID) or 0
    if xp > 0 then add(("%d %s"):format(xp, XP or "XP")) end
    local coins = GetQuestLogRewardMoney and GetQuestLogRewardMoney(questID) or 0
    if coins > 0 then add(money(coins)) end
    for i = 1, GetNumQuestLogRewards and GetNumQuestLogRewards(questID) or 0 do
        local name, icon, count = GetQuestLogRewardInfo(i, questID)
        if name then add((count or 1) > 1 and ("%s x%d"):format(name, count) or name, icon) end
    end
    local Q = C_QuestLog
    for _, c in ipairs(Q.GetQuestRewardCurrencies and Q.GetQuestRewardCurrencies(questID) or {}) do
        add(("%s x%d"):format(c.name or "?", c.totalRewardAmount or 1), c.texture)
    end
    local honor = GetQuestLogRewardHonor and GetQuestLogRewardHonor(questID) or 0
    if honor > 0 then add(("%d %s"):format(honor, HONOR or "Honor")) end
    return out
end

function C.taskTooltip(owner, questID, title)
    if not S.settings().taskRewards then return end -- (an option, off: no more on screen than asked for)
    GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
    GameTooltip:AddLine(title, 1, 0.82, 0)
    if HaveQuestRewardData and not HaveQuestRewardData(questID) then
        if C_TaskQuest and C_TaskQuest.RequestPreloadRewardData then C_TaskQuest.RequestPreloadRewardData(questID) end
        GameTooltip:AddLine(RETRIEVING_DATA or "...", 0.6, 0.6, 0.6)
    else
        local list = C.rewardLines(questID)
        if #list > 0 then GameTooltip:AddLine(QUEST_REWARDS or "Rewards", 1, 0.82, 0) end
        for _, text in ipairs(list) do GameTooltip:AddLine(text, 1, 1, 1) end
    end
    GameTooltip:Show()
end

---------------------------------------------------------------------------
-- Tutorial arrows and tips that point at the game's tracker: at ours instead
---------------------------------------------------------------------------
-- What of the game's tracker a region is: true, the quest of its block and whether it is the quest item.
local function inGameTracker(region)
    local tracker = _G.ObjectiveTrackerFrame
    local questID, item
    local at = region
    for _ = 1, 12 do
        if not at then return false end
        if at == tracker then return true, questID, item end
        local parent = at.GetParent and at:GetParent()
        if parent and parent.ItemButton == at then item = true end
        if not questID and type(at.id) == "number" then questID = at.id end
        at = parent
    end
    return false
end

-- A stand-in of ours the arrow hangs on: it follows the quest's line from draw to draw.
local stands = {}
local function place(stand)
    local at
    for i = 1, C.used or 0 do
        local l = lines[i]
        if l and l.head and l.questID == stand.questID and l:IsShown() then
            at = l
            break
        end
    end
    stand.frame:ClearAllPoints()
    if not at then
        stand.frame:SetAllPoints(C.frame)
    elseif stand.item then
        stand.frame:SetSize(S.ITEM_SIZE or 20, S.ITEM_SIZE or 20)
        stand.frame:SetPoint("TOPRIGHT", at, "TOPLEFT", -3, 0)
    else
        stand.frame:SetAllPoints(at)
    end
end

function C.tutorialTarget(region)
    local ok, inside, questID, item = pcall(inGameTracker, region)
    if not (ok and inside and C.frame) or S.settings().enabled == false then return nil end
    local key = (questID or 0) .. (item and "i" or "")
    local stand = stands[key]
    if not stand then
        stand = { frame = CreateFrame("Frame", nil, UIParent), questID = questID, item = item }
        stands[key] = stand
    end
    place(stand)
    return stand.frame
end

-- Moves every anchor a shown tip has on the game's tracker over to ours.
function C.moveTip(tip, region)
    local target = tip and C.tutorialTarget(region)
    if not target then return false end
    local points = {}
    for i = 1, tip:GetNumPoints() do points[i] = { tip:GetPoint(i) } end
    tip:ClearAllPoints()
    for _, p in ipairs(points) do
        -- (its sideways gap was for the game's wider block)
        if p[2] == region then tip:SetPoint(p[1], target, p[3], 0, p[5]) else tip:SetPoint(unpack(p, 1, 5)) end
    end
    return true
end

-- The rewards that pop up beside a finished bonus objective or world quest: the game puts them by its own block,
-- unseen under ours, so beside our tracker.
function C.moveToast(manager, block)
    local pool = manager and manager.rewardsToastPool
    if not (pool and C.frame and C.frame:IsShown()) or S.settings().enabled == false then return end
    for toast in pool:EnumerateActive() do
        if toast.block == block then
            toast:ClearAllPoints()
            -- (the side with room: a tracker at the left edge has it on the right)
            local x = C.frame:GetCenter()
            if x and x * C.frame:GetEffectiveScale() < UIParent:GetWidth() * UIParent:GetEffectiveScale() / 2 then
                toast:SetPoint("TOPLEFT", C.frame, "TOPRIGHT", 6, 0)
            else
                toast:SetPoint("TOPRIGHT", C.frame, "TOPLEFT", -6, 0)
            end
        end
    end
end

local hooked = {}
local function hookTips()
    local manager = _G.ObjectiveTrackerManager
    if manager and manager.ShowRewardsToast and not hooked.toast then
        hooked.toast = true
        hooksecurefunc(manager, "ShowRewardsToast", function(self, _, _, block) C.moveToast(self, block) end)
    end
    for _, name in ipairs({ "TutorialPointerFrame", "NPE_TutorialPointerFrame" }) do
        local pointer = _G[name]
        if pointer and pointer.Show and not hooked[name] then
            hooked[name] = true
            hooksecurefunc(pointer, "Show", function(self, _, _, region)
                local tip = self.InUseFrames and self.InUseFrames[(self.NextID or 0) - 1]
                C.moveTip(tip, region)
            end)
        end
    end
    local help = _G.HelpTip
    if help and help.Show and help.framePool and not hooked.help then
        hooked.help = true
        hooksecurefunc(help, "Show", function(self, parent, _, region)
            region = region or parent
            for tip in self.framePool:EnumerateActive() do
                if tip.relativeRegion == region then C.moveTip(tip, region) end
            end
        end)
    end
end

if CreateFrame and hooksecurefunc then
    local ev = CreateFrame("Frame")
    ev:RegisterEvent("PLAYER_LOGIN")
    ev:RegisterEvent("ADDON_LOADED")
    ev:SetScript("OnEvent", hookTips)
end

local renderBody = C.renderBody
function C.renderBody(...)
    renderBody(...)
    for _, stand in pairs(stands) do place(stand) end
end
