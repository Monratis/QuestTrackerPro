-- Quest Tracker Pro, tracker: the tracker and its pop-ups in the Monra edit mode (MonraLibraries 1.4.1.11).
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua).
local _, ns = ...
local S = ns.TrackerShare
local C = S.C
local settings, placeFrame, placeBig, placeAlert = S.settings, S.placeFrame, S.placeBig, S.placeAlert

local GROUP = "Quest Buddy"

-- A pop-up whose place is saved under settings()[key] as { point, relativePoint, x, y }.
local function popup(M, id, label, frame, key, anchor, place)
    if not frame then return end
    M.RegisterPoint({
        key = "QuestBuddy:" .. id, group = GROUP, label = label, frame = frame, anchor = anchor,
        get = function() return settings()[key] end,
        put = function(saved) settings()[key] = saved end,
        set = function(point, x, y)
            if MonraScale then x, y = MonraScale.ToSaved(frame, x, y) end
            settings()[key] = { point, point, x, y }
        end,
        place = place,
    })
end

-- The tracker grows from its top corner: its own savePos picks the corner from where it now stands.
local function tracker(M)
    local frame = C.frame
    if not frame then return end
    M.Register({
        key = "QuestBuddy:tracker", group = GROUP, label = "Quest tracker", frame = frame, anchor = "TOP",
        load = function() end,
        save = function(x, y)
            if not x then
                settings().pos = nil
                return placeFrame()
            end
            local k = frame:GetScale() or 1
            frame:ClearAllPoints()
            frame:SetPoint("CENTER", UIParent, "CENTER", x / k, y / k)
            C.savePos(x > 0)
        end,
        snapshot = function() return settings().pos end,
        restore = function(was)
            settings().pos = was
            placeFrame()
        end,
        shown = function() return frame:IsShown() end,
    })
end

local function register()
    local M = _G.MonraEditMode
    if not (M and M.RegisterPoint) then return end
    tracker(M)
    -- (a secure button: the edit mode never moves anything in a fight)
    popup(M, "item", "Quest item button", C.big, "itemPos", "CENTER", placeBig)
    popup(M, "alert", "Quest alert", C.alertFrame, "alertPos", "TOP", placeAlert)
    popup(M, "toasts", "Progress messages", C.toastFrame(), "toastPos", "TOP", function() C.placeToasts(true) end)
    popup(M, "loot", "Loot reminder", C.lootBannerFrame(), "lootReminderPos", "TOP",
        function() C.placeLootBanner(true) end)
    if ns.Arrow and ns.Arrow.EditFrame then ns.Arrow.EditFrame() end
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
-- a frame later: the tracker builds its windows on the same event
events:SetScript("OnEvent", function() C_Timer.After(0, register) end)
