-- The few NPCs that ask a lore question: the right answer is marked green in the game's conversation window.
-- Only answers that are certain are listed. A question not listed here is left unmarked.
local _, ns = ...

-- npc: its English name. asks: words the question must hold (where the NPC may ask more than one thing).
local QUIZ = {
    { npc = "Parqual Fintallas", asks = "Lich King", answer = "Ner'zhul" },
    { npc = "Braug Dimspirit", answer = "Neltharion" },
}

local marks = setmetatable({}, { __mode = "k" }) -- option row -> our mark on it

local function readable(value)
    return type(value) == "string" and not (issecretvalue and issecretvalue(value))
end

local function rightAnswer()
    local name = UnitName("npc")
    local asked = C_GossipInfo and C_GossipInfo.GetText and C_GossipInfo.GetText()
    if not readable(name) then return end
    for _, quiz in ipairs(QUIZ) do
        if quiz.npc == name and (not quiz.asks or (readable(asked) and asked:find(quiz.asks, 1, true))) then
            return quiz.answer
        end
    end
end

-- A frame of its own on the row, so that a skin which strips a row's textures leaves it alone.
local function newMark(row)
    local mark = CreateFrame("Frame", nil, row)
    mark:SetAllPoints()
    local wash = mark:CreateTexture(nil, "BACKGROUND")
    wash:SetAllPoints()
    wash:SetColorTexture(0.2, 0.9, 0.3, 0.22)
    local bar = mark:CreateTexture(nil, "ARTWORK")
    bar:SetPoint("TOPLEFT")
    bar:SetPoint("BOTTOMLEFT")
    bar:SetWidth(3)
    bar:SetColorTexture(0.3, 1, 0.4, 1)
    local tick = mark:CreateTexture(nil, "OVERLAY")
    tick:SetSize(16, 16)
    tick:SetPoint("RIGHT", -8, 0)
    tick:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
    return mark
end

-- rows are reused by the game's list: every one of them is set or cleared each time
local function apply(box)
    local answer = rightAnswer()
    for _, row in ipairs(box:GetFrames() or {}) do
        local text = answer and row.GetText and row:GetText()
        local right = readable(text) and text:find(answer, 1, true) ~= nil
        if right and not marks[row] then marks[row] = newMark(row) end
        if marks[row] then marks[row]:SetShown(right) end
    end
end

local hooked

local function refresh()
    local panel = GossipFrame and GossipFrame.GreetingPanel
    local box = panel and panel.ScrollBox
    if not (box and box.GetFrames) then return end
    if not hooked and box.Update then
        hooked = true
        hooksecurefunc(box, "Update", apply)
    end
    apply(box)
end

local events = CreateFrame("Frame")
events:RegisterEvent("GOSSIP_SHOW")
events:SetScript("OnEvent", function()
    -- (the game fills the list after the event)
    C_Timer.After(0, refresh)
end)
