local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C

-- The quest list beside the world map (M) is the game's (EllesmereUI only restyles it): we add a short tag on a
-- quest's row and our own tooltip left of it, over the map (further left when the game's tooltip or EllesmereUI's
-- quest card has no room on the right and takes that place). Nothing of Blizzard's is moved or replaced.

local tags = setmetatable({}, { __mode = "k" }) -- row -> our tag
local tip, tipRow

local function on()
    return S.settings().mapInfo ~= false
end

-- The tooltip's lines: { text, color }.
function C.mapLines(id)
    local out = {}
    local A = ns.Arrow
    if C.picked() == id and A and A.RouteOn and A.RouteOn() then out[#out + 1] = { L.QM_PICKED, C.accent } end
    local ok, d = pcall(C.questDistance, id, C_QuestLog.IsComplete(id) and "turnin" or "objective", S.playerPos())
    if ok and d then out[#out + 1] = { L.QT_LOC_YARDS:format(math.floor(d + 0.5)), C.text } end
    local ok2, worth = pcall(C.worth, id)
    if ok2 and worth then
        for _, w in ipairs(worth) do out[#out + 1] = w end
    end
    return out
end

local function hideTip(row)
    if tip and (not row or tipRow == row) then tip:Hide() end
end

local EUI_CARD = 288 -- EllesmereUI's quest card and its gap

local function place(row)
    local eui = _G.EllesmereUI and _G.EllesmereUI._ModuleNS and _G.EllesmereUI._ModuleNS.EllesmereUIQuestTracker
    if eui and eui.UseCustomTracker and eui.UseCustomTracker() then
        local qm = _G.QuestMapFrame
        local right = qm and qm:GetRight()
        if right and right * qm:GetEffectiveScale() + EUI_CARD * UIParent:GetEffectiveScale()
            > UIParent:GetWidth() * UIParent:GetEffectiveScale() then
            tip:SetPoint("TOPRIGHT", row, "TOPLEFT", -8 - EUI_CARD, 0)
            return
        end
    elseif GameTooltip:IsShown() and GameTooltip:IsOwned(row) then
        local theirs, ours = GameTooltip:GetRight(), row:GetLeft()
        if theirs and ours and theirs * GameTooltip:GetEffectiveScale() <= ours * row:GetEffectiveScale() + 1 then
            tip:SetPoint("TOPRIGHT", GameTooltip, "TOPLEFT", -4, 0)
            return
        end
    end
    tip:SetPoint("TOPRIGHT", row, "TOPLEFT", -8, 0)
end

local function enter(row)
    local id = row.questID
    if not (on() and id) then return end
    local lines = C.mapLines(id)
    local party = ns.PartyProgress and ns.PartyProgress.Get(id)
    if #lines == 0 and not party then return end
    tip = tip or CreateFrame("GameTooltip", "MonraQBMapTip", UIParent, "GameTooltipTemplate")
    tipRow = row
    tip:SetOwner(row, "ANCHOR_NONE")
    tip:ClearAllPoints()
    place(row)
    tip:SetMinimumWidth(240)
    tip:AddLine("Quest Buddy", C.accent[1], C.accent[2], C.accent[3])
    for _, w in ipairs(lines) do tip:AddLine(w[1], w[2][1], w[2][2], w[2][3], true) end
    C.addPartyTooltip(tip, id)
    tip:Show()
end

-- The tag sits left of whatever the game shows at the row's right end, and only where the title leaves room.
local function tag(row)
    local fs = tags[row]
    if fs then fs:Hide() end
    local id = row.questID
    if not (on() and id and row.Text) then return end
    local ok, text, color = pcall(C.tag, id)
    if not (ok and text) then return end
    if not fs then
        fs = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        tags[row] = fs
    end
    fs:SetText(text)
    fs:SetTextColor(color[1], color[2], color[3])
    local function num(v)
        if issecretvalue and issecretvalue(v) then return nil end
        return type(v) == "number" and v or nil
    end
    local edge
    for _, part in ipairs({ row.Checkbox, row.TagText, row.TagTexture, row.StorylineTexture }) do
        local left = part and part:IsShown() and num(part:GetLeft())
        if left and (not edge or left < edge) then edge = left end
    end
    local start, right = num(row.Text:GetLeft()), num(row:GetRight())
    local tw, fw = num(row.Text:GetStringWidth()), num(fs:GetStringWidth())
    if not (edge and start and right and tw and fw) or edge - (start + tw) < fw + 8 then
        fs:Hide()
        return
    end
    fs:ClearAllPoints()
    fs:SetPoint("TOP", row.Text, "TOP", 0, 0)
    fs:SetPoint("RIGHT", row, "RIGHT", edge - right - 4, 0)
    fs:Show()
end

local hooked = setmetatable({}, { __mode = "k" })
function C.decorateMapList()
    local pool = _G.QuestScrollFrame and _G.QuestScrollFrame.titleFramePool
    if not pool then return end
    hideTip()
    for row in pool:EnumerateActive() do
        if not hooked[row] then
            hooked[row] = true
            row:HookScript("OnEnter", enter)
            row:HookScript("OnLeave", hideTip)
            row:HookScript("OnHide", hideTip)
        end
        tag(row)
    end
end

if CreateFrame then
    local ev = CreateFrame("Frame")
    ev:RegisterEvent("PLAYER_LOGIN")
    ev:SetScript("OnEvent", function()
        if hooksecurefunc and type(_G.QuestLogQuests_Update) == "function" then
            hooksecurefunc("QuestLogQuests_Update", C.decorateMapList)
        end
    end)
end
