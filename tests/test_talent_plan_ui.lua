-- Talent plan, the window side: hooks the game's talent window, the Plan button, overlays over the real talent
-- buttons (clicks plan, right-clicks take out, badges show the order), the panel with its rows, the switch.
local ROOT = (debug.getinfo(1, "S").source:match("^@(.*)[/\\]tests[/\\][^/\\]*$")) or "."
local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)

local passed, failed = 0, 0
local function check(cond, label)
    if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. label) end
end

local made = {}
local function widget(name)
    local w = { shown = true, scripts = {}, points = {}, name = name, texts = {} }
    local function run(self, n) if self.scripts[n] then self.scripts[n](self) end end
    return setmetatable(w, { __index = function(_, key)
        if key == "SetText" then return function(self, t) self.value = t end end
        if key == "GetText" then return function(self) return self.value or "" end end
        if key == "Show" then return function(self) if not self.shown then self.shown = true; run(self, "OnShow") end end end
        if key == "Hide" then return function(self) if self.shown then self.shown = false; run(self, "OnHide") end end end
        if key == "SetShown" then return function(self, v) self.shown = v and true or false end end
        if key == "IsShown" or key == "IsVisible" then return function(self) return self.shown end end
        if key == "SetScript" then return function(self, n, fn) self.scripts[n] = fn end end
        if key == "HookScript" then return function(self, n, fn)
            local old = self.scripts[n]
            self.scripts[n] = old and function(...) old(...); fn(...) end or fn
        end end
        if key == "GetScript" then return function(self, n) return self.scripts[n] end end
        if key == "SetPoint" then return function(self, ...) self.points[#self.points + 1] = { ... } end end
        if key == "ClearAllPoints" then return function(self) self.points = {} end end
        if key == "SetParent" then return function(self, p) self.parent = p end end
        if key == "GetParent" then return function(self) return self.parent end end
        if key == "CreateTexture" or key == "CreateFontString" then return function() return widget() end end
        if key == "GetFrameStrata" then return function() return "HIGH" end end
        if key == "GetFrameLevel" or key == "GetWidth" or key == "GetHeight" or key == "GetStringWidth" then
            return function() return 30 end
        end
        if key:match("^Get") then return function() return 0 end end
        if key:match("^%u") then return function() end end
        return nil
    end })
end
_G.CreateFrame = function(_, name, parent)
    local w = widget(name)
    w.parent = parent
    made[#made + 1] = w
    if name then made[name] = w end
    return w
end
_G.UIParent, _G.GameTooltip = widget(), widget()
_G.GameTooltip.IsOwned = function() return false end
_G.C_Timer = { After = function(_, fn) fn() end }
_G.UnitClass = function() return "Warrior", "WARRIOR" end
_G.InCombatLockdown = function() return false end
_G.GetMaxPlayerLevel = function() return 60 end
_G.GetTime = function() return 100 end
local said, warned = {}, {}
_G.DEFAULT_CHAT_FRAME = { AddMessage = function(_, t) said[#said + 1] = t end }
_G.UIErrorsFrame = { AddMessage = function(_, t) warned[#warned + 1] = t end }
_G.StaticPopupDialogs = {}

local ranks = { [1] = 0, [2] = 0, [3] = 0 }
local nodes = {
    [1] = { posX = 0, posY = 0, maxRanks = 5, visibleEdges = { { targetNode = 3 } } },
    [2] = { posX = 600, posY = 0, maxRanks = 5 },
    [3] = { posX = 0, posY = 600, maxRanks = 1 },
}
local free, commits, bought = 0, 0, {}
_G.C_SpecializationInfo = { GetActiveSpecGroup = function() return 1 end, GetCombatConfigIDForSpecGroup = function() return 7 end }
_G.C_Traits = {
    GetConfigInfo = function() return { treeIDs = { 1 } } end,
    GetTreeNodes = function() return { 1, 2, 3 } end,
    GetNodeInfo = function(_, id)
        local info = {}
        for k, v in pairs(nodes[id]) do info[k] = v end
        info.ranksPurchased, info.entryIDs = ranks[id], { id }
        return info
    end,
    GetEntryInfo = function(_, id) return { definitionID = id } end,
    GetDefinitionInfo = function(id) return { overrideName = "Talent " .. id, overrideIcon = id } end,
    GetTreeCurrencyInfo = function() return { { quantity = free } } end,
    PurchaseRank = function(_, id) bought[#bought + 1] = id; ranks[id] = ranks[id] + 1; return true end,
    CommitConfig = function() commits = commits + 1; return true end,
}

-- the game's window: a talents page with its pooled buttons
local outer, tf = widget(), widget()
tf.shown = false
outer.TalentsFrame = tf
outer.IsInspecting = function() return false end
local buttons = {}
for id = 1, 3 do
    local b = widget()
    b.nodeID = id
    b.entered, b.left = 0, 0
    b.scripts.OnEnter = function(self) self.entered = self.entered + 1 end
    b.scripts.OnLeave = function(self) self.left = self.left + 1 end
    b.parent = tf
    buttons[id] = b
end
tf.EnumerateAllTalentButtons = function()
    local i = 0
    return function()
        i = i + 1
        if buttons[i] then return i, buttons[i] end
    end
end
_G.PlayerSpellsFrame = outer

local quests = { talentPlan = true }
local look = { accent = { 1, 0.8, 0 }, text = { 1, 1, 1 }, dim = { 0.5, 0.5, 0.5 }, title = { 1, 1, 1 }, bg = { 0, 0, 0 } }
local skinned = 0
local ns = {
    L = setmetatable({}, { __index = function(_, k) return k end }),
    InitDB = function() return { quests = quests } end,
    QT = { look = function() return look end, fonts = { text = "t", title = "h", head = "d" },
        headerHeight = function() return 24 end, skin = function() skinned = skinned + 1 end },
    Theme = { OnChange = function() end },
}
assert(addonfile("TalentPlan.lua"))("QuestTrackerPro", ns)
local P = ns.TalentPlan

check(made.QuestTrackerProTalentPlanButton == nil, "no button before the talents are opened")
tf.shown = true
tf.scripts.OnShow(tf)
local plan = made.QuestTrackerProTalentPlanButton
check(plan and plan.shown, "the Plan button comes with the talents")
local overlays = {}
for _, w in ipairs(made) do if w.btn then overlays[w.btn.nodeID] = w end end
check(overlays[1] and overlays[2] and overlays[3], "an overlay over each talent button")
check(not overlays[1].mouse, "overlays pass the mouse through until planning")

-- plan mode
plan.scripts.OnClick(plan)
local panel = made.QuestTrackerProTalentPlan
check(panel and panel.shown, "Plan opens the panel")
check(panel.points[1][2] == outer and panel.points[1][3] == "TOPRIGHT", "pinned to the window's right side")
for _ = 1, 5 do overlays[1].scripts.OnClick(overlays[1], "LeftButton") end
check(#P.Steps() == 5, "left clicks plan points")
check(overlays[1].text.value == "1-5", "the badge shows the order of the points")
overlays[3].scripts.OnClick(overlays[3], "LeftButton")
check(#P.Steps() == 6 and overlays[3].text.value == "6", "the second row opens after five points")
overlays[2].scripts.OnClick(overlays[2], "LeftButton")
check(overlays[2].text.value == "7", "another talent gets the next number")
overlays[1].scripts.OnClick(overlays[1], "RightButton")
check(#P.Steps() == 7 and (warned[#warned] or ""):find("TP_NEEDED_BY", 1, true), "a point under another talent stays, and says which")
overlays[2].scripts.OnClick(overlays[2], "RightButton")
check(#P.Steps() == 6, "right-click takes the point out")
overlays[2].scripts.OnClick(overlays[2], "RightButton")
check((warned[#warned] or ""):find("TP_NOT_PLANNED", 1, true), "right-click on an unplanned talent says so")
P.Add(2)
overlays[2].scripts.OnClick(overlays[2], "RightButton")
check(#P.Steps() == 6 and overlays[2].text.shown == false, "right click takes the last point out")

-- the real tooltip is the game's own
overlays[1].scripts.OnEnter(overlays[1])
overlays[1].scripts.OnLeave(overlays[1])
check((buttons[1].entered or 0) == 0, "hovering does not run the game's own handlers (that would taint them)")

-- the panel's rows
local rows = 0
for _, w in ipairs(made) do if w.index == 1 and w.node == 1 then rows = rows + 1 end end
check(rows == 1, "a row for the first point")
local firstRow
for _, w in ipairs(made) do if w.index == 6 and w.node == 3 then firstRow = w end end
check(firstRow ~= nil, "a row for the sixth point")
firstRow.scripts.OnEnter(firstRow)
check(overlays[3].glow.shown, "hovering a row lights its talent")
firstRow.scripts.OnLeave(firstRow)

-- learned points
ranks[1] = 5
P.Repaint()
check(not overlays[1].text.shown or overlays[1].text.shown == false, "learned points have no number")
ranks[1] = 0

-- the window shows the other spec: its own plan, and no points are spent from it
tf.primarySpecTabID, tf.secondarySpecTabID = 11, 12
tf.GetTab = function() return 12 end
P.Repaint()
check(#P.Steps() == 0, "the window on the other spec shows that spec's plan")
free = 2
for _, w in ipairs(made) do
    if w.scripts.OnClick and w.label and w.label.value == "TP_LEARN" then w.scripts.OnClick(w) end
end
check(#bought == 0, "nothing is spent while the other spec is shown")
tf.GetTab = function() return 11 end
P.Repaint()

-- the panel's buttons
free = 2
for _, w in ipairs(made) do
    if w.scripts.OnClick and w.label and w.label.value == "TP_LEARN" then w.scripts.OnClick(w) end
end
check(#bought == 2 and bought[1] == 1 and bought[2] == 1 and commits == 1, "Learn next spends the free points in order")

-- leaving plan mode spends the planned points, though the talent window stays open (still in plan mode here)
quests.talentAutoLearn = true
free = 1
local before = #bought
P.Update()
check(panel.shown and #bought == before, "nothing is spent by itself in plan mode")
plan.scripts.OnClick(plan)
check(not panel.shown and tf.shown and #bought > before, "leaving plan mode spends with the window still open")
before = #bought
P.Update()
check(#bought == before, "later looks with the window open spend nothing again")
plan.scripts.OnClick(plan)
check(panel.shown and #bought == before, "nor does entering plan mode")
quests.talentAutoLearn = false
plan.scripts.OnClick(plan)

-- closing
tf.shown = false
tf.scripts.OnHide(tf)
check(not panel.shown, "the panel goes with the talents")
tf.shown = true
tf.scripts.OnShow(tf)
check(not panel.shown and plan.shown, "back with the button, not in plan mode")

-- the switch
quests.talentPlan = false
P.Update()
check(not plan.shown and not overlays[1].shown, "off: no button and no numbers")
tf.scripts.OnShow(tf)
check(not plan.shown, "and the talents do not bring it back")
quests.talentPlan = true
P.Update()
tf.scripts.OnShow(tf)
check(plan.shown, "on again")

print(("Talent Plan UI Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
