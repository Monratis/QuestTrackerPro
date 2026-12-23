-- The upgrade window around Auctionator's scan: the footer's scan button, how far the scan is, and no scan asked for
-- with the auction house closed (Auctionator would never end it).
local ROOT = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]tests[/\\][^/\\]*$")) or "."
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, label)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. label) end
end

-- A frame, texture or font string that takes anything and remembers its text, visibility and scripts.
local function widget()
    local w = { shown = true, scripts = {} }
    return setmetatable(w, { __index = function(_, key)
        if key == "SetText" then return function(self, t) self.value = t end end
        if key == "GetText" then return function(self) return self.value end end
        if key == "Show" then return function(self) self.shown = true end end
        if key == "Hide" then return function(self) self.shown = false end end
        if key == "SetShown" then return function(self, v) self.shown = v and true or false end end
        if key == "IsShown" then return function(self) return self.shown end end
        if key == "SetScript" then return function(self, name, fn) self.scripts[name] = fn end end
        if key == "CreateTexture" or key == "CreateFontString" then return function() return widget() end end
        if key:match("^Get") then
            return function()
                if key == "GetFont" then return "font", 12 end
                if key == "GetStringHeight" then return 12 end
                if key == "GetHeight" then return 5000 end
                return 100
            end
        end
        if key:match("^%u") then return function() end end
        return nil
    end })
end

local made = {}
_G.CreateFrame = function()
    local w = widget()
    made[#made + 1] = w
    return w
end
_G.UIParent = widget()
_G.GameTooltip = widget()
_G.GetTime = function() return 100 end
_G.GetMoney = function() return 0 end
_G.C_Timer = { After = function() end }

local asked, said = 0, nil
local A = {
    PercentText = function(pct) return ("+%d%%"):format(math.floor(pct * 100 + 0.5)) end,
    CanScore = function() return true end,
    HasAuctionator = function() return true end,
    HouseOpen = function() return false end,
    HasPriceSource = function() return true end,
    CanScan = function() return true end,
    Refresh = function() asked = asked + 1; return false end,
    RefreshProblem = function() return "AU_REFRESH_FAILED" end,
    Scale = function() return nil end,
    Picks = function() return {} end,
    Dungeons = function() return {} end,
    CloseDropdown = function() end,
    Shared = { Watch = function() end, Open = function() end, Pace = function() end, Update = function() end },
}
local color = { 1, 1, 1, 1 }
local look = { accent = color, text = color, dim = color, title = color, bg = color, hover = color, warn = color,
    done = color }
local L = setmetatable({}, { __index = function(_, k) return k end })
local ns = {
    L = L, Auction = A, say = function(text) said = text end,
    InitDB = function() return { quests = { upgradeWindow = true } } end,
    QT = { look = function() return look end, fonts = { text = "t", title = "h", head = "d" },
        headerHeight = function() return 24 end, skin = function() end, sideFor = function() return "right" end },
    Theme = { OnChange = function() end },
    AddonNotice = function() return widget() end,
}
A.Shared.Busy = function() return A.Shared.scanning and true or false end
assert(addonfile("UpgradeWindow.lua"))("QuestTrackerPro", ns)
local W = ns.UpgradeWindow

W.Toggle()
local window = made[#made]
for _, f in ipairs(made) do
    if f.refresh then window = f end
end
check(window.refresh and window.refresh.shown, "the footer offers a scan")
check(window.progress and not window.progress.shown, "and no progress bar while nothing is scanned")
window.refresh.scripts.OnClick(window.refresh)
check(asked == 1 and said == "UP_SCAN_CLOSED", "with the auction house closed it says to open it")
A.HouseOpen = function() return true end
window.refresh.scripts.OnClick(window.refresh)
check(said == "AU_REFRESH_FAILED", "a scan that cannot start is said")

A.Shared.scanning, A.Shared.scanned = true, 0.45
W.Restyle()
check(not window.refresh.shown and window.progress.shown, "while scanning: the bar instead of the button")
check(window.age.value == "AU_SCANNING 45%", "the footer says how far the scan is")
check(window.message.value == "AU_SCANNING\n45%", "so does the empty list")

-- A row clicked during a scan sends no search into it.
local opened = 0
A.OpenInAuctionator = function() opened = opened + 1; return true end
_G.GetItemInfo = function() return "Belt", "item:1" end
ns.FormatMoney = function(v) return tostring(v) end
local item = { itemID = 1, shownLink = "item:1", name = "Belt", icon = 1, price = 5, delta = 3, pct = 0.1,
    invType = "INVTYPE_WAIST" }
A.Cost, A.NoteText, A.SetText = function(i) return i.price end, function() end, function() end
A.Picks = function() return { { group = "INVTYPE_WAIST", best = item } } end
A.WornFor = function() return nil end
A.Group = function() return "INVTYPE_WAIST" end
A.Shared.found = {}
W.Restyle()
local row
for _, f in ipairs(made) do
    if f.item then row = f end
end
check(row ~= nil, "the pick has its row")
said = nil
if row then row.scripts.OnClick(row, "LeftButton") end
check(opened == 0 and said == "UP_WAIT_SCAN", "a click during a scan waits for its end")
A.Shared.scanning = false
if row then row.scripts.OnClick(row, "LeftButton") end
check(opened == 1, "and opens the item after it")

-- A slot with nothing to offer still shows: its heading, what is worn and that nothing was found.
A.Picks = function() return {} end
A.Shared.worn = { [16] = { link = "|h[Old Sword]|h", itemID = 9, invType = "INVTYPE_2HWEAPON" } }
_G.GetItemIcon = function() return 9 end
W.Restyle()
local weapon, rows, offhand = nil, 0, false
for _, f in ipairs(made) do
    if f.none and f.shown then
        rows = rows + 1
        if f.none.empty == "MAINHANDSLOT" then weapon = f end
        if f.none.empty == "SECONDARYHANDSLOT" then offhand = true end
    end
end
check(rows == 14, "every slot without a pick has its row")
check(weapon and weapon.shown, "the weapon shows though nothing was found for it")
check(not offhand, "no off hand beside a two-hander")

-- An item the client could not give is left out quietly: the footer says the prices' age as usual.
A.Shared.unread, A.Shared.age = 1, 0
W.Restyle()
check(window.age.value == "AU_AGE_TODAY", "nothing about what could not be read")

-- The auction house closed: Auctionator is not asked to scan.
A = {}
ns.Auction = A
assert(addonfile("Score.lua"))("QuestTrackerPro", ns)
assert(addonfile("Finder.lua"))("QuestTrackerPro", ns)
A = ns.Auction
local scans = 0
_G.Auctionator = { State = { IncrementalScanFrameRef = { InitiateScan = function() scans = scans + 1 end } } }
check(not A.Refresh() and scans == 0, "no scan with the auction house closed")
_G.AuctionHouseFrame = widget()
check(A.Refresh() and scans == 1, "a scan with it open")

print(("Upgrade Window Scan Tests finished: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
