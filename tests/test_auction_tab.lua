-- Auction/Tab.lua: buying from the tab and from the upgrade window, in our own dialog.
local ROOT = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]tests[/\\][^/\\]*$")) or "."
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, label)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. label) end
end

-- A frame, texture or font string that takes anything and remembers its text, visibility and scripts.
local made = {}
local function widget()
    local w = { shown = true, scripts = {}, events = {} }
    made[#made + 1] = w
    return setmetatable(w, { __index = function(_, key)
        if key == "SetText" then return function(self, t) self.value = t end end
        if key == "GetText" then return function(self) return self.value or "" end end
        if key == "Show" then return function(self)
            local was = self.shown
            self.shown = true
            if not was and self.scripts.OnShow then self.scripts.OnShow(self) end
        end end
        if key == "Hide" then return function(self) self.shown = false end end
        if key == "SetShown" then return function(self, v) if v then self:Show() else self:Hide() end end end
        if key == "IsShown" or key == "IsVisible" then return function(self) return self.shown end end
        if key == "SetScript" then return function(self, name, fn) self.scripts[name] = fn end end
        if key == "RegisterEvent" then return function(self, e) self.events[e] = true end end
        if key == "UnregisterAllEvents" then return function(self) self.events = {} end end
        if key == "CreateTexture" or key == "CreateFontString" then return function() return widget() end end
        if key:match("^Get") then return function() return 100 end end
        if key:match("^%u") then return function() end end
        return nil
    end })
end
_G.CreateFrame = function() return widget() end
_G.UIParent, _G.GameTooltip, _G.AuctionHouseFrame = widget(), widget(), widget()

local clock, money, bid = 100, 100000, nil
_G.GetTime = function() return clock end
_G.GetMoney = function() return money end
_G.C_Timer = { After = function() end }
_G.hooksecurefunc = function() end
_G.C_Item = { GetItemInfo = function() return "Good Helm", "|h[Good Helm]|h", 2, 1, 1, "", "", 1, "", 134 end }
_G.C_AuctionHouse = {
    PlaceBid = function(id, price) bid = { id, price } end,
    SendBrowseQuery = function() end,
    SendSearchQuery = function() end,
    GetNumItemSearchResults = function() return 1 end,
    GetItemSearchResultInfo = function()
        return { itemLink = "|h[Good Helm]|h", buyoutAmount = 4000, auctionID = 77 }
    end,
}

local selected, tabPage
local lib = {
    CreateTab = function(_, _, page) tabPage = page; page:Hide() end,
    GetButton = function() return widget() end,
    SetSelected = function() selected = true; tabPage:Show() end,
}
_G.LibStub = function() return lib end

local color = { 1, 1, 1, 1 }
local theme = { bg = color, border = color, accent = color, text = color, dim = color, title = color, done = color,
    warn = color, band = color, shop = color, purple = color }
local said, asks, auctionator, houseOpen = {}, {}, true, true
local settings = { ahUpgrades = true }
local options = { maxGold = 0, maxSilver = 0, topN = 5, scale = {} }
local A = {
    SLOTS = { INVTYPE_HEAD = { 1 } },
    Settings = function() return options end,
    HasPriceSource = function() return true end,
    HasAuctionator = function() return auctionator end,
    CanScan = function() return true end,
    HouseOpen = function() return houseOpen end,
    Engines = function() return { { id = "pawn", name = "Pawn" } } end,
    Engine = function() return { id = "pawn" } end,
    Scale = function() return { id = "s" }, { { id = "s", name = "S" } } end,
    Ahead = function() return 0 end,
    Rows = function() return {} end,
    Refresh = function() return false end,
    OpenInAuctionator = function() return false end,
    AskAuctions = function(item, opts) asks[#asks + 1] = { item = item, opts = opts }; return { event = function() end } end,
    Shared = { Busy = function() return false end, Watch = function() end, Open = function() end, Pace = function() end, Update = function() end,
        Invalidate = function() end },
}
local L = setmetatable({}, { __index = function(_, k) return k end })
local ns = {
    L = L, Auction = A, say = function(text) said[#said + 1] = text end,
    InitDB = function() return { quests = settings } end,
    FormatMoney = tostring,
    Theme = { Resolve = function() return theme end, OnChange = function() end },
    AddonNotice = function() return widget() end,
}
assert(addonfile("Tab.lua"))("QuestTrackerPro", ns)

local function labelled(text)
    for _, w in ipairs(made) do
        if rawget(w, "label") and w.label.value == text and w.scripts.OnClick then return w end
    end
end

local item = { itemID = 2, link = "item:2", shownLink = "item:2", name = "Good Helm", quality = 2, price = 4000,
    delta = 5, pct = 0.5, invType = "INVTYPE_HEAD" }

-- From the upgrade window: the tab is selected and the dialog asks for the live auctions.
check(A.BuyHere(item) == true and selected, "the auction window turns to our tab")
check(#asks == 1 and asks[1].item == item, "and looks up the item's auctions, Auctionator or not")
check(asks[1].opts.results("key") == true, "the answer is read")
local buy
for _, w in ipairs(made) do
    if rawget(w, "label") and w.label.value == "AU_BUY" and w.scripts.OnClick and not w.off then buy = w end
end
check(buy ~= nil, "Buy can be clicked")
if buy then buy.scripts.OnClick(buy) end
check(bid and bid[1] == 77 and bid[2] == 4000, "one click buys the cheapest at its live price")
if buy then
    bid = nil
    buy.scripts.OnClick(buy)
    check(bid == nil, "no second payment while the answer is awaited")
    check(A.BuyHere(item) == true and #asks == 1 and said[#said] == "AU_BUY_WAIT",
        "another buy does not throw the waiting one away")
end

-- What cannot be bought here says why.
check(A.BuyHere({ extra = "ammo" }) == false and A.WhyNotBuy({ extra = "ammo" }) == "AU_BUY_AMMO", "ammo")
settings.ahUpgrades, auctionator = false, false
check(A.BuyHere(item) == false and A.WhyNotBuy(item) == "AU_BUY_NEED_TAB", "the tab switched off")
settings.ahUpgrades, houseOpen = true, false
check(A.BuyHere(item) == false and A.WhyNotBuy(item) == "AU_SEARCH_FAILED", "the auction house closed")

print(("Auction Tab Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
