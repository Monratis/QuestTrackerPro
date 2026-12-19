-- The class spells beside the spellbook: comes and goes with the spellbook's page, stays closed once closed until
-- it is opened again, follows its switch, and lists the trainer page's lines.
local ROOT = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]tests[/\\][^/\\]*$")) or "."
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, label)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. label) end
end

-- A frame, texture or font string that takes anything and remembers its text, visibility and scripts.
local function widget()
    local w = { shown = true, scripts = {}, points = {} }
    local function run(self, name) if self.scripts[name] then self.scripts[name](self) end end
    return setmetatable(w, { __index = function(_, key)
        if key == "SetText" then return function(self, t) self.value = t end end
        if key == "GetText" then return function(self) return self.value or "" end end
        if key == "Show" then return function(self) if not self.shown then self.shown = true; run(self, "OnShow") end end end
        if key == "Hide" then return function(self) if self.shown then self.shown = false; run(self, "OnHide") end end end
        if key == "SetShown" then return function(self, v) self.shown = v and true or false end end
        if key == "IsShown" or key == "IsVisible" then return function(self) return self.shown end end
        if key == "SetScript" or key == "HookScript" then return function(self, name, fn) self.scripts[name] = fn end end
        if key == "SetPoint" then return function(self, ...) self.points[#self.points + 1] = { ... } end end
        if key == "ClearAllPoints" then return function(self) self.points = {} end end
        if key == "CreateTexture" or key == "CreateFontString" then return function() return widget() end end
        if key:match("^Get") then
            return function()
                if key == "GetFont" then return "font", 12 end
                if key == "GetStringHeight" then return 12 end
                return 400
            end
        end
        if key:match("^%u") then return function() end end
        return nil
    end })
end

local made = {}
_G.CreateFrame = function(_, name)
    local w = widget()
    made[#made + 1] = w
    if name then made[name] = w end
    return w
end
_G.UIParent = widget()
_G.GameTooltip = widget()
_G.C_Timer = { After = function(_, fn) fn() end }

local quests = { trainerList = true }
local color = { 1, 1, 1, 1 }
local look = { accent = color, text = color, dim = color, title = color, bg = color, hover = color, warn = color }
local painted = 0
local ns = {
    L = setmetatable({ TR_TITLE = "Class spells %d" }, { __index = function(_, k) return k end }),
    InitDB = function() return { quests = quests } end,
    QT = { look = function() return look end, fonts = { text = "t", title = "h", head = "d" },
        headerHeight = function() return 24 end, skin = function() end },
    Theme = { OnChange = function() end },
    Trainer = { Enabled = function() return quests.trainerList end, Level = function() return 12 end,
        Scanned = function() return false end },
    TrainerPage = {
        Lines = function() return { { head = "Ready", key = "trainer:available", note = "" }, { spell = { level = 12 } } } end,
        Parts = function(r) r.spellParts = r.spellParts or {} end,
        Paint = function() painted = painted + 1 end,
    },
}

-- The spellbook is not loaded yet: the panel waits for it.
assert(addonfile("SpellBookPanel.lua"))("QuestTrackerPro", ns)
local B = ns.SpellBookPanel
local events = made[#made]
check(not B.IsShown(), "nothing before the spellbook")

local outer, page = widget(), widget()
page.shown = false
outer.SpellBookFrame = page
_G.PlayerSpellsFrame = outer
events.scripts.OnEvent(events, "ADDON_LOADED", "Blizzard_PlayerSpells")
check(page.scripts.OnShow and page.scripts.OnHide, "the spellbook's page is hooked")
check(not B.IsShown(), "not before the page is shown")

local function open() page.shown = true; page.scripts.OnShow(page) end
local function close() page.shown = false; page.scripts.OnHide(page) end

open()
local frame = made.QuestTrackerProSpellPanel
check(B.IsShown(), "shown with the spellbook")
check(frame.points[1][2] == outer and frame.points[1][3] == "TOPRIGHT" and frame.points[2][3] == "BOTTOMRIGHT",
    "pinned to the window's right side, as tall as it")
check(painted > 0, "its spells are drawn")
close()
check(not B.IsShown(), "gone with the spellbook")

-- Closed by hand: stays closed through repaints, back on the next opening.
open()
for _, w in ipairs(made) do
    -- (the close button: the only one with both hover scripts)
    if w.scripts.OnClick and w.scripts.OnEnter and w.scripts.OnLeave and not w.scripts.OnSizeChanged
        and not w.hl then
        w.scripts.OnClick(w)
        break
    end
end
check(not B.IsShown(), "the X closes it")
B.Update()
check(not B.IsShown(), "and it stays closed")
close(); open()
check(B.IsShown(), "back with the next opening")

quests.spellBookPanel = false
B.Update()
check(not B.IsShown(), "the switch hides it")
quests.spellBookPanel = true
B.Update()
check(B.IsShown(), "and shows it again")
quests.trainerList = false
B.Update()
check(not B.IsShown(), "no spells page, no panel")

print(("Spellbook Panel Tests finished: %d passed, %d failed"):format(passed, failed))
os.exit(failed == 0 and 0 or 1)
