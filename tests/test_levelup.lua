-- LevelUp.lua: circular portrait framing, trainer spells fallback for odd levels, and keeping search alive.
local ROOT = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]tests[/\\][^/\\]*$")) or "."
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, label)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. label) end
end

local clock, playerModels, portraitCalls, maskCalls, lastTexts = 100, 0, 0, 0, {}
_G.GetTime = function() return clock end
_G.GetMoney = function() return 50000 end
_G.UnitLevel = function() return 17 end
_G.GetMaxPlayerLevel = function() return 60 end
_G.CanDualWield = function() return false end
_G.GetInventoryItemLink = function() return nil end
_G.SetPortraitTexture = function(tex, unit)
    if tex and unit == "player" then portraitCalls = portraitCalls + 1 end
end
_G.UISpecialFrames = {}
_G.STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF"
_G.QuestTrackerProFontText = { GetFont = function() return "font", 12, "" end }
_G.C_Timer = { After = function() end }

local function mkRegion()
    local r = { shown = false }
    function r:SetTexture() end
    function r:SetTexCoord() end
    function r:SetBlendMode() end
    function r:SetSize() end
    function r:SetAllPoints() end
    function r:SetPoint() end
    function r:ClearAllPoints() end
    function r:SetVertexColor() end
    function r:SetColorTexture() end
    function r:SetWidth() end
    function r:SetFont() end
    function r:SetShadowOffset() end
    function r:SetShadowColor() end
    function r:SetJustifyH() end
    function r:SetWordWrap() end
    function r:SetText(t) self._text = t; lastTexts[#lastTexts + 1] = t end
    function r:SetTextColor() end
    function r:AddMaskTexture() maskCalls = maskCalls + 1 end
    function r:Show() self.shown = true end
    function r:Hide() self.shown = false end
    function r:IsShown() return self.shown end
    function r:CreateAnimationGroup()
        return {
            CreateAnimation = function() return { SetFromAlpha = function() end, SetToAlpha = function() end, SetDuration = function() end, SetDegrees = function() end } end,
            SetLooping = function() end, Play = function() end, Stop = function() end,
        }
    end
    return r
end

local luFrame
_G.CreateFrame = function(kind, name)
    if kind == "PlayerModel" then playerModels = playerModels + 1 end
    local f = mkRegion()
    f._scripts, f._events = {}, {}
    function f:SetFrameStrata() end
    function f:GetFrameLevel() return 1 end
    function f:SetFrameLevel() end
    function f:SetClampedToScreen() end
    function f:EnableMouse() end
    function f:SetScale() end
    function f:SetAlpha(a) self._alpha = a end
    function f:IsMouseOver() return false end
    function f:RegisterForClicks() end
    function f:RegisterEvent(e) self._events[e] = true end
    function f:UnregisterAllEvents() self._events = {} end
    function f:SetScript(k, fn) self._scripts[k] = fn end
    function f:CreateTexture() return mkRegion() end
    function f:CreateMaskTexture() return mkRegion() end
    function f:CreateFontString() return mkRegion() end
    if name == "QuestTrackerProLevelUp" then luFrame = f end
    return f
end
_G.UIParent = { GetHeight = function() return 900 end }

local groups = {
    { key = "soon", entries = { { id = 1062, level = 18, price = 1500, icon = 1, rank = "Rank 2" } } },
}
local watchView, openCalls, sharedJob = nil, 0, { scoring = true, done = 25, total = 100 }
local ns = {
    L = setmetatable({}, { __index = function(_, k)
        if k == "LU_SOON" then return "Coming next (%d)" end
        if k == "LU_ABILITIES" then return "To train now (%d)" end
        if k == "LU_SEARCHING_PCT" then return "Looking for upgrades... (%d%%)" end
        if k == "LU_LEVEL" then return "Level %d" end
        if k == "LU_TALENT" then return "Talents %d" end
        if k == "LU_SOON_LEVEL" then return "Lv %d" end
        if k == "LU_TOTAL" then return "Total %s" end
        return k
    end }),
    InitDB = function() return { quests = { levelUpScreen = true } } end,
    FormatMoney = function(c) return c .. "c" end,
    QT = {
        look = function() return { accent = { 1, 0.8, 0.2 }, done = { 0.3, 1, 0.3 }, text = { 1, 1, 1 }, dim = { 0.7, 0.7, 0.7 }, info = { 0.4, 0.8, 1 }, purple = { 0.7, 0.5, 1 } } end,
        fonts = { text = "QuestTrackerProFontText" },
    },
    Trainer = {
        Enabled = function() return true end,
        Groups = function() return groups end,
        Name = function(e) return "Spell" .. e.id end,
    },
    TrainerPage = { PriceText = function(e) return (e.price or 0) .. "c" end },
    Auction = {
        CanScore = function() return true end,
        Scorer = function() return function() return 10 end end,
        Compare = function() return 5, 10 end,
        Rows = function() return {} end,
        Shared = {
            job = sharedJob,
            Watch = function(v) watchView = v end,
            Open = function() openCalls = openCalls + 1 end,
            Update = function() end,
            Pace = function() end,
        },
    },
}
assert(addonfile("LevelUp.lua"))("QuestTrackerPro", ns)

ns.LevelUp.Preview()
check(playerModels == 0, "uses circular SetPortraitTexture rather than square PlayerModel")
check(portraitCalls == 1 and maskCalls == 1, "renders masked circular player portrait")
local hasSoon = false
for _, t in ipairs(lastTexts) do
    if t == "Coming next (1)" then hasSoon = true end
end
check(hasSoon, "shows upcoming trainer spells when nothing is trainable at odd level")
check(openCalls == 1, "starts upgrade search on preview")

-- Progress updates text in place and keeps the window open while the search is still running.
watchView.changed("progress")
local pctShown = false
for _, t in ipairs(lastTexts) do
    if t == "Looking for upgrades... (25%)" then pctShown = true end
end
check(pctShown, "updates search progress percent while running")

clock = clock + 25
luFrame._scripts.OnUpdate(luFrame)
check(luFrame:IsShown(), "stays open past STAYS while upgrade search is running")

sharedJob = nil
ns.Auction.Shared.job = nil
clock = clock + 10
luFrame._scripts.OnUpdate(luFrame)
check(not luFrame:IsShown(), "closes normally once search is no longer running")

print(("LevelUp Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
