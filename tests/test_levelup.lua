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
_G.GameTooltip = { Hide = function() end }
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
    function f:IsMouseOver() return self._over == true end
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
local watchView, openCalls, canScore, linked = nil, 0, true, nil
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
    ShowLink = function(_, url) linked = url end,
    ArrowBadge = function(parent)
        local b = _G.CreateFrame("Button", nil, parent)
        b.paint = function() end
        return b
    end,
    Trainer = {
        Enabled = function() return true end,
        Groups = function() return groups end,
        Name = function(e) return "Spell" .. e.id end,
    },
    TrainerPage = { PriceText = function(e) return (e.price or 0) .. "c" end },
    Auction = {
        CanScore = function() return canScore end,
        Scorer = function() return function() return 10 end end,
        Compare = function() return 5, 10 end,
        Rows = function() return {} end,
        Shared = {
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

-- Without a list for the level the card says so and shows the arrow; it does not wait for the search.
local said = false
for _, t in ipairs(lastTexts) do
    if t == "LU_NOT_READY" then said = true end
end
check(said, "says the upgrades were not ready")
clock = clock + 21
luFrame._scripts.OnUpdate(luFrame)
check(not luFrame:IsShown(), "a list not ready does not keep it open")

-- Without Pawn or GearQuest: says so, with a button for each that gives the address.
canScore, lastTexts = false, {}
ns.LevelUp.Preview()
local need = false
for _, t in ipairs(lastTexts) do
    if t == "LU_NEED_SCORER" then need = true end
end
check(need, "says Pawn or GearQuest is needed")
check(#luFrame.links == 2, "a button for each")
luFrame.links[2]._scripts.OnClick()
check(linked and linked:find("gearquest", 1, true), "the button gives the address")
check(not luFrame:IsShown(), "the card makes way for the address box")
canScore = true

-- A mouse resting on it does not keep it open for ever.
ns.LevelUp.Preview()
luFrame._over = true
clock = clock + 30
luFrame._scripts.OnUpdate(luFrame)
check(luFrame:IsShown(), "the mouse holds it")
clock = clock + 16
luFrame._scripts.OnUpdate(luFrame)
check(not luFrame:IsShown(), "closes by itself even under the mouse")
luFrame._over = false

-- Left alone it stays a while, then goes.
ns.LevelUp.Preview()
clock = clock + 18
luFrame._scripts.OnUpdate(luFrame)
check(luFrame:IsShown(), "stays long enough to read")
clock = clock + 3
luFrame._scripts.OnUpdate(luFrame)
check(not luFrame:IsShown(), "closes by itself")

-- The game's level-up toast ends under the card, and the tracker's notifications wait for it to close.
local held, played = {}, 0
ns.TrackerShare = { C = { holdToasts = function(on) held[#held + 1] = on end } }
_G.Enum = { EventToastEventType = { LevelUp = 7 } }
_G.EventToastManagerFrame = {}
_G.TopBannerMgr = { currentBanner = { frame = {
    hideAutomatically = true, toastInfo = { eventType = 7 },
    GetParent = function() return _G.EventToastManagerFrame end,
    hideAnim = { IsPlaying = function() return false end, GetDuration = function() return 1 end,
        Play = function() played = played + 1 end },
} } }
ns.LevelUp.Preview()
luFrame._scripts.OnShow(luFrame)
check(played == 1 and held[#held] == true, "card up: banner ended, notifications held")
luFrame:Hide()
luFrame._scripts.OnHide(luFrame)
check(held[#held] == false, "card gone: notifications released")
_G.TopBannerMgr.currentBanner.frame.toastInfo.eventType = 1
ns.LevelUp.Preview()
luFrame._scripts.OnShow(luFrame)
check(played == 1, "other banners are left alone")

-- The percent is the shared one (A.Percent): a few points over next to nothing must not read as +1000%.
local row
ns.Auction.Compare = function() return 10, 1 end
ns.Auction.Percent = function(delta, base) return delta / (base + 32) end
ns.Auction.Cost = function() return 0 end
ns.Auction.Rows = function(all) row = all[1]; return {} end
ns.Auction.Shared.found, ns.Auction.Shared.level = { { link = "item:1" } }, 60
ns.LevelUp.Preview()
check(row and row.pct == 10 / 33, "level up percent goes through A.Percent")

-- the talent plan spent the new point by itself: the screen says which
local function said2(text)
    for _, t in ipairs(lastTexts) do if t == text then return true end end
    return false
end
local planned, byItself = { { name = "Improved Heroic Strike", icon = 132282, rank = 2, max = 3, level = 12 } }, true
local heard
_G.MonraUITalentPlan = {
    OnLearned = function(fn) heard = fn end,
    Recent = function() return planned, byItself end,
    Next = function() return { name = "Deflection", icon = 132269 } end,
}
ns.LevelUp.Preview()
check(said2("LU_TALENT_AUTO"), "says the talent was learned for the player")
check(said2("|T132282:14|t  Improved Heroic Strike  2/3"), "names the talent with its icon and rank")
byItself = false
ns.LevelUp.Preview()
check(said2("LU_TALENT_PLAN"), "says it was the plan's when the player pressed Learn")
planned = {}
ns.LevelUp.Preview()
check(said2("LU_TALENT_NEXT") and said2("|T132269:14|t  Deflection"), "else says which talent comes next in the plan")
check(type(heard) == "function", "the plan can tell the screen it spent points")
_G.MonraUITalentPlan = nil

print(("LevelUp Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
