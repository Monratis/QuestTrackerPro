-- Quest Tracker Pro, tracker: Timed quests: countdowns painted in place every second.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local FONT_TEXT = S.FONT_TEXT

---------------------------------------------------------------------------
-- Timed quests: active countdowns from C_QuestLog.GetQuestTimers() and total
-- duration from C_QuestLog.GetTimeAllowed(), painted in place every second.
---------------------------------------------------------------------------
do
    local timerEnd = {}     -- questID -> GetTime() when its timer expires
    local timerTotal = {}   -- questID -> total allowed seconds (or nil)
    local timerLines = {}   -- { line, questID, total, height } placed by last render
    local tickArmed = false
    local expireQueued = {} -- questID -> true once 0s refresh was queued
    local red = { 1, 0.3, 0.3 }

    local function formatClock(sec)
        sec = math.max(0, math.floor(sec))
        if SecondsToClock then return SecondsToClock(sec) end
        local h = math.floor(sec / 3600)
        local m = math.floor((sec % 3600) / 60)
        local s = sec % 60
        if h > 0 then return ("%d:%02d:%02d"):format(h, m, s) end
        return ("%02d:%02d"):format(m, s)
    end

    function C.timerText(left)
        local prefix = (TIME_REMAINING and TIME_REMAINING ~= "") and TIME_REMAINING or L.QT_TIME_LEFT
        return prefix .. " " .. formatClock(left)
    end

    function C.timerColor(left, total)
        if total and total > 0 then
            local pct = left / total
            if pct <= 0.15 or left <= 20 then return red end
            if pct <= 0.33 or left <= 60 then return C.warn end
            return C.info
        end
        if left <= 20 then return red end
        if left <= 60 then return C.warn end
        return C.info
    end

    function C.hasTimer(questID)
        return questID ~= nil and timerEnd[questID] ~= nil
    end

    function C.timeLeft(questID)
        local ends = questID and timerEnd[questID]
        if not ends then return nil end
        return math.max(0, ends - GetTime()), timerTotal[questID]
    end

    function C.clearTimerLines()
        wipe(timerLines)
    end

    function C.refreshTimers()
        wipe(timerEnd)
        wipe(timerTotal)
        wipe(timerLines)
        local timers = C_QuestLog and C_QuestLog.GetQuestTimers and C_QuestLog.GetQuestTimers()
        if type(timers) ~= "table" then
            wipe(expireQueued)
            return
        end
        local now = GetTime()
        local active = {}
        for _, t in ipairs(timers) do
            local id = type(t) == "table" and t.questID
            local rem = type(t) == "table" and t.questTimer
            if id and type(rem) == "number" and rem > 0 then
                local failed = C_QuestLog.IsFailed and C_QuestLog.IsFailed(id)
                if not failed then
                    active[id] = true
                    timerEnd[id] = now + rem
                    if C_QuestLog.GetTimeAllowed then
                        local ok, total = pcall(C_QuestLog.GetTimeAllowed, id)
                        if ok and type(total) == "number" and total > 0 then
                            timerTotal[id] = total
                        end
                    end
                end
            end
        end
        for id in pairs(expireQueued) do
            if not active[id] then expireQueued[id] = nil end
        end
    end

    local function paintLine(entry, now)
        local l = entry.line
        local ends = timerEnd[entry.questID]
        if not ends then return false end
        local left = math.max(0, ends - now)
        local text = C.timerText(left)
        if l.text:GetText() ~= text then
            l.text:SetText(text)
            if math.ceil(l.text:GetStringHeight()) ~= entry.height then return false end
        end
        local col = C.timerColor(left, entry.total)
        l.text:SetTextColor(col[1], col[2], col[3])
        l.mark:SetVertexColor(col[1], col[2], col[3])
        if entry.total and entry.total > 0 and l.barBg:IsShown() then
            local f = math.max(0, math.min(1, left / entry.total))
            if f > 0 then
                l.bar:SetWidth(math.max(1, l.barBg:GetWidth() * f))
                l.bar:SetColorTexture(col[1], col[2], col[3], 0.9)
                l.bar:Show()
            else
                l.bar:Hide()
            end
        end
        if left <= 0 and not expireQueued[entry.questID] then
            expireQueued[entry.questID] = true
            C_Timer.After(0.5, function() C.queueRender() end)
        end
        return true
    end

    local function onTick()
        tickArmed = false
        if #timerLines == 0 or not (C.frame and C.frame:IsShown()) then return end
        local now = GetTime()
        for _, entry in ipairs(timerLines) do
            if not paintLine(entry, now) then
                C.queueRender()
                break
            end
        end
        C.armTimerTick()
    end

    function C.armTimerTick()
        if tickArmed or #timerLines == 0 or not (C.frame and C.frame:IsShown()) then return end
        local now = GetTime()
        local wait = 1
        for _, entry in ipairs(timerLines) do
            local ends = timerEnd[entry.questID]
            if ends then
                local left = ends - now
                if left > 0 then
                    local frac = left - math.floor(left)
                    if frac < wait then wait = frac end
                end
            end
        end
        tickArmed = true
        C_Timer.After(wait + 0.02, onTick)
    end

    function C.addTimerLine(y, x, questID, title, addLineFn)
        local ends = timerEnd[questID]
        if not ends then return y end
        local left = math.max(0, ends - GetTime())
        local total = timerTotal[questID]
        local col = C.timerColor(left, total)
        local pct = (total and total > 0) and math.max(0, math.min(1, left / total)) or nil
        local sl
        y, sl = addLineFn(y, x, C.timerText(left), FONT_TEXT, col, {
            icon = C.dot, iconSize = 5, iconColor = col, bar = pct, barColor = col,
        })
        sl.kind, sl.questID, sl.title = "quest", questID, title
        timerLines[#timerLines + 1] = {
            line = sl, questID = questID, total = total, height = math.ceil(sl.text:GetStringHeight()),
        }
        return y
    end
end

