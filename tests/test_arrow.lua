-- Arrow.lua: the turn of the arrow and the distance to a path's leg.
local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
_G.math.atan2 = math.atan2 or math.atan
local ns = { L = setmetatable({}, { __index = function(_, k) return k end }) }
assert(dofile("tests/files.lua")(".")("Arrow.lua"))("QuestTrackerPro", ns)
local T = ns.Arrow._test
local pi = math.pi
-- World x north, y west. Facing north, a target to the west: a quarter turn counter-clockwise (left).
check(math.abs(T.angle(0, 0, 0, 100, 0) - pi / 2) < 1e-9, "west while facing north: +pi/2")
check(math.abs(T.angle(0, 0, 100, 0, 0)) < 1e-9, "north while facing north: straight on")
-- Facing west, a target to the north: a quarter turn clockwise (right).
check(math.abs(T.angle(0, 0, 100, 0, pi / 2) + pi / 2) < 1e-9, "north while facing west: -pi/2")
check(math.abs(T.toLeg(50, 30, { x = 0, y = 0 }, { x = 100, y = 0 }) - 30) < 1e-9, "beside a leg")
check(math.abs(T.toLeg(-40, 30, { x = 0, y = 0 }, { x = 100, y = 0 }) - 50) < 1e-9, "before a leg's start")
-- The way follows a player who runs beside the path: it meets the path ahead smoothly, never via a corner behind.
do
    local pts = { { x = 0, y = 0 }, { x = 100, y = 0 }, { x = 100, y = 100 } }
    T.advancePath(pts, 40, 8)
    local v = T.lead(40, 8)
    check(v and v[1].y == 0 and v[1].x > 40 and v[1].x < 100, "off by 8: merges on the leg ahead, not at the corner")
    check(math.abs(v[1].x - 60) < 1e-6, "8 yd off: merge 20 yd on (2.5 x offset)")
    check(v[2] == pts[2] and v[3] == pts[3], "then the path itself")
    v = T.lead(40, 0)
    check(math.abs(v[1].x - 50) < 1e-6, "on the path: merge 10 yd on")
    v = T.lead(95, 2)
    check(v[1] == pts[2], "a sharp corner is never cut: the merge stops at it")
    local bend = { { x = 0, y = 0 }, { x = 100, y = 0 }, { x = 200, y = 20 } }
    T.advancePath(bend, 95, 2)
    v = T.lead(95, 2)
    check(v[1].x > 100 and v[1].y > 0, "a gentle bend: the merge runs round it")
    local st = { { x = 0, y = 0 }, { x = 100, y = 0 }, straight = true }
    T.advancePath(st, 40, 8)
    check(T.lead(40, 8) == nil, "a guessed straight way: no merge")
    local lift = { { x = 0, y = 0 }, { x = 50, y = 0, link = true }, { x = 50, y = 0 }, { x = 150, y = 0 } }
    T.advancePath(lift, 50, 1)
    v = T.lead(50, 1)
    check(v and v[1].x >= 50 and v[2] ~= lift[2], "at a lift's top the merge is not its bottom")
    check(T.lead(40, 200) == nil, "far off the path: none (a new path is asked for)")
end
-- The time left goes by the player's real speed: a mount, a buff or a faster race changes it, standing still keeps it.
do
    local f = T.trackSpeed
    f(0, 0, nil, nil, 100, false)
    check(math.abs(f(10, 0, 0, 0, 101, false) - 10) < 1e-9, "10 yd in a second: 10 yd/s")
    check(math.abs(f(10, 0, 10, 0, 102, false) - 10) < 1e-9, "standing still keeps the speed")
    check(math.abs(f(10, 500, 10, 0, 103, false) - 10) < 1e-9, "a jump (teleport) is not a speed")
    local v = f(10, 514, 10, 500, 104, false)
    check(v > 10 and v < 14, "faster now: eased toward it")
    check(f(10, 514, 10, 514, 105, true) == nil, "mounted or dismounted: measured afresh")
end
-- A stop with an objective and a quest handed in at the same place: both named in the title.
_G.C_QuestLog = { GetTitleForQuestID = function(id) return "Q" .. id end }
ns.L.ARROW_DO, ns.L.ARROW_ALSO, ns.L.ARROW_TURNIN, ns.L.ARROW_MORE = "%s: %s", "%s | %s", "Hand in: %s", "%s +%d"
local title = T.stepTitle({ kind = "obj", label = "Wolves", quests = { 1, 2 }, turnins = { 2 }, doing = { [1] = true } })
check(title == "Wolves: Q1 | Hand in: Q2", "mixed title: " .. title)
check(T.stepTitle({ kind = "obj", label = "W", quests = { 1 }, turnins = { 1 }, doing = { [1] = true } }) == "W: Q1",
    "a quest done and handed in at one place: named once")
check(T.stepTitle({ kind = "turnin", quests = { 3 } }) == "Hand in: Q3", "turn-in title")
-- A waypoint for a quest lets go only on real progress: of its own objective, the quest complete or gone; never on
-- an empty read (a loading screen) or another objective finishing.
do
    local objs, complete, inLog = { { finished = false }, { finished = false } }, false, true
    ns.QT = { onQuest = function() return inLog end }
    _G.C_QuestLog.IsComplete = function() return complete end
    _G.C_QuestLog.GetQuestObjectives = function() return objs end
    local t = { forQuest = 5, forObjective = 2 }
    t.progress = T.progress(5, 2)
    check(not T.served(t), "nothing moved: kept")
    objs = {}
    check(not T.served(t), "empty read: kept")
    objs = { { finished = true }, { finished = false } }
    check(not T.served(t), "another objective finished: kept")
    objs = { { finished = true }, { finished = true } }
    check(T.served(t), "its objective finished: served")
    local w = { forQuest = 5 }
    objs = { { finished = false } }
    w.progress = T.progress(5)
    complete = true
    check(T.served(w), "quest complete: served")
    complete, inLog = false, false
    check(T.served(w), "quest gone: served")
end
-- In game GetUnitSpeed may answer a secret number: comparing it raised "attempt to compare a secret number value"
-- every tick. Moving is told from the player's own place instead.
do
    local fh = io.open("Levelling/Arrow.lua", "r")
    local src = fh and fh:read("*a") or ""
    if fh then fh:close() end
    check(src ~= "" and not src:find("GetUnitSpeed%s*%(", 1), "Arrow.lua compares no GetUnitSpeed value")
end
-- The player's cave is a local of the file: declared below the code that reads it, the read was of a global (nil).
do
    local fh = assert(io.open("Levelling/Arrow.lua", "r"))
    local src = fh:read("a")
    fh:close()
    check(assert(src:find("local playerCave", 1, true)) < assert(src:find("playerCave == target.cave", 1, true)),
        "Arrow.lua declares playerCave before it reads it")
end
-- At the level cap there is no guide: the arrow leads only to the quest the player picked in the game.
do
    local level, st, inLog = 59, 7, true
    _G.UnitLevel = function() return level end
    _G.GetMaxPlayerLevel = function() return 60 end
    _G.C_SuperTrack = { GetSuperTrackedQuestID = function() return st end }
    ns.QT = { onQuest = function() return inLog end }
    check(not T.capped(), "level 59: the guide")
    level = 60
    check(T.capped(), "level 60: no guide")
    check(T.pickedQuest() == 7, "the game's pick is the arrow's quest")
    inLog = false
    check(T.pickedQuest() == nil, "a pick no longer in the log: nothing")
    inLog, st = true, 0
    check(T.pickedQuest() == nil, "nothing picked: nothing")
end
-- A ghost is led to the body: found on the player's map or a parent of it; alive: nothing.
do
    local ghost, at = true, { [20] = { 0.25, 0.5 } }
    _G.UnitIsGhost = function() return ghost end
    _G.C_Map = {
        GetBestMapForUnit = function() return 10 end,
        GetMapInfo = function(m) return { parentMapID = m == 10 and 20 or 0 } end,
    }
    _G.C_DeathInfo = { GetCorpseMapPosition = function(m)
        local p = at[m]
        return p and { GetXY = function() return p[1], p[2] end } or nil
    end }
    local m, x, y = T.corpseSpot()
    check(m == 20 and math.abs(x - 25) < 1e-9 and math.abs(y - 50) < 1e-9, "ghost: body on the parent map")
    at = {}
    check(T.corpseSpot() == nil, "body not known: nothing")
    ghost, at = false, { [10] = { 0.1, 0.1 } }
    check(T.corpseSpot() == nil, "alive: nothing")
end
-- Jump button arms item/spell attributes cleanly and ArrowPanel clears wrapped 2-line texts above panel.sep.
do
    local frames, regions = {}, {}
    local function mkRegion(kind, parent)
        local r = { kind = kind, parent = parent, shown = true, _points = {} }
        regions[#regions + 1] = r
        function r:SetAllPoints() end
        function r:ClearAllPoints() self._points = {} end
        function r:SetPoint(p, ...) self._points[#self._points + 1] = { p, ... } end
        function r:SetSize(w, h) self._w, self._h = w, h end
        function r:SetWidth(w) self._w = w end
        function r:SetHeight(h) self._h = h end
        function r:SetTexture(tex) self._tex = tex end
        function r:SetTexCoord() end
        function r:SetColorTexture() end
        function r:SetVertexColor() end
        function r:SetRotation() end
        function r:SetAlpha(a) self._alpha = a end
        function r:GetAlpha() return self._alpha or 1 end
        function r:SetBlendMode() end
        function r:SetFont() end
        function r:SetFontObject() end
        function r:SetShadowOffset() end
        function r:SetShadowColor() end
        function r:SetJustifyH() end
        function r:SetWordWrap() end
        function r:SetMaxLines() end
        function r:SetText(t) self._text = t end
        function r:SetTextColor() end
        function r:GetText() return self._text end
        function r:GetStringHeight() return self._sh or 14 end
        function r:Show() self.shown = true end
        function r:Hide() self.shown = false end
        function r:SetShown(on) self.shown = on and true or false end
        function r:IsShown() return self.shown end
        function r:CreateAnimationGroup()
            local g = {}
            function g:CreateAnimation() return { SetFromAlpha = function() end, SetToAlpha = function() end, SetDuration = function() end, SetSmoothing = function() end } end
            function g:SetLooping() end
            function g:Play() self.playing = true end
            function g:Stop() self.playing = false end
            function g:IsPlaying() return self.playing == true end
            return g
        end
        return r
    end
    local function mkFrame(kind, name, parent, template)
        local f = mkRegion(kind, parent)
        f.name, f.template, f._attrs, f._scripts = name, template, {}, {}
        f._w, f._h = 44, 44
        function f:GetSize() return self._w, self._h end
        function f:GetWidth() return self._w end
        function f:GetHeight() return self._h end
        function f:GetLeft() return 100 end
        function f:GetTop() return 400 end
        function f:GetRight() return 300 end
        function f:GetEffectiveScale() return 1 end
        function f:GetEffectiveAlpha() return 1 end
        function f:GetFrameStrata() return "MEDIUM" end
        function f:SetFrameStrata() end
        function f:GetFrameLevel() return 10 end
        function f:SetFrameLevel() end
        function f:SetScale() end
        function f:SetParent(p) self.parent = p end
        function f:SetMovable() end
        function f:EnableMouse() end
        function f:SetClampedToScreen() end
        function f:RegisterForDrag() end
        function f:RegisterForClicks() end
        function f:RegisterEvent() end
        function f:SetScript(k, fn) self._scripts[k] = fn end
        function f:HookScript(k, fn)
            local prev = self._scripts[k]
            self._scripts[k] = function(...) if prev then prev(...) end fn(...) end
        end
        function f:SetAttribute(k, v) self._attrs[k] = v end
        function f:SetHighlightTexture() end
        function f:SetBackdropColor() end
        function f:SetBackdropBorderColor() end
        function f:CreateTexture(_, layer) return mkRegion("Texture:" .. tostring(layer), self) end
        function f:CreateFontString(_, layer) return mkRegion("FontString:" .. tostring(layer), self) end
        function f:IsVisible() return self.shown and (not self.parent or not self.parent.IsVisible or self.parent:IsVisible()) end
        frames[#frames + 1] = f
        if name then _G[name] = f end
        return f
    end
    _G.UIParent = mkFrame("Frame", "UIParent")
    _G.UIParent._w, _G.UIParent._h = 1024, 768
    _G.CreateFrame = mkFrame
    _G.InCombatLockdown = function() return false end
    _G.UnitLevel = function() return 20 end
    _G.hooksecurefunc = function() end
    _G.C_Timer = { After = function(_, fn) fn() end, NewTicker = function() return { Cancel = function() end } end }
    _G.C_Item = { GetItemIconByID = function(id) return id == 6948 and 134414 or 134400 end }
    _G.C_Spell = { GetSpellTexture = function(id) return id == 18960 and 135758 or 134400 end }
    _G.QuestTrackerProFrame = mkFrame("Frame", "QuestTrackerProFrame", _G.UIParent)
    _G.QuestTrackerProFontText = { GetFont = function() return "font", 12 end }
    _G.QuestTrackerProFontTitle = { GetFont = function() return "font", 13 end }
    local ns2 = {
        L = setmetatable({}, { __index = function(_, k) return k end }),
        DockGlyph = function() return function() end end,
        TrackerShare = { C = {} },
        Route = {
            Next = function() end,
            Steps = function() return { { key = "s1", kind = "turnin", quests = { 1 }, label = "Inn" } } end,
            StepsGen = function() return 1 end,
        },
        QT = {
            settings = function() return { arrowAttached = true, enabled = true, arrowPanelOpen = true, waypointArrow = true, arrowRoute = true, routeOrder = true } end,
            look = function() return { accent = { 1, 0.8, 0.2 }, done = { 0.3, 1, 0.3 }, text = { 1, 1, 1 }, dim = { 0.7, 0.7, 0.7 }, title = { 1, 0.9, 0.5 }, hover = { 1, 1, 1, 0.1 }, rule = { 1, 1, 1, 0.3 }, border = { 1, 1, 1, 0.2 } } end,
            fonts = { text = "QuestTrackerProFontText", title = "QuestTrackerProFontTitle", head = "QuestTrackerProFontTitle" },
            headerHeight = function() return 24 end,
            skin = function() end,
            sideFor = function() return "left" end,
        },
    }
    assert(dofile("tests/files.lua")(".")("Arrow.lua"))("QuestTrackerPro", ns2)
    assert(dofile("tests/files.lua")(".")("ArrowPanel.lua"))("QuestTrackerPro", ns2)
    local A2, AP2 = ns2.Arrow, ns2.ArrowPanel
    local btn = A2._test.setJump({ key = "hearth", itemID = 6948, place = "Gallows' End Tavern" })
    check(btn and btn:IsShown() and btn._attrs.type1 == "item" and btn._attrs.item1 == "item:6948" and btn._attrs.spell1 == nil,
        "hearthstone jump shows clickable item button")
    btn = A2._test.setJump({ key = 18960, spellID = 18960, spellName = "Teleport: Moonglade", spell = "Teleport: Moonglade" })
    check(btn and btn:IsShown() and btn._attrs.type1 == "spell" and btn._attrs.spell1 == "Teleport: Moonglade" and btn._attrs.item1 == nil,
        "teleport jump switches clickable button to spell")
    check(_G.QuestTrackerProArrow.jumpArt.icon._tex == 135758, "teleport jump shows the spell's own icon")
    -- Wrapped 2-line title + 2-line subtitle pushes panel.sep cleanly below the text.
    local arrowFrame = _G.QuestTrackerProArrow
    for _, r in ipairs(regions) do
        if r.kind and r.kind:find("^FontString:") and r.parent == arrowFrame then r._sh = 30 end
    end
    AP2.Refresh(true)
    local panel = _G.QuestTrackerProArrowPanel
    local sepY = panel and panel.sep and panel.sep._points[1] and panel.sep._points[1][3] or 0
    local neededBottom = -(24 + 6 + A2.TextHeight())
    check(sepY <= neededBottom - 6, ("panel separator (%d) sits cleanly below wrapped text (%d)"):format(sepY, neededBottom))
    -- A fight starts: the button must not stay clickable while it can no longer follow the arrow.
    for _, f in ipairs(frames) do
        if f._scripts.OnEvent then f._scripts.OnEvent(f, "PLAYER_REGEN_DISABLED") end
    end
    check(not btn:IsShown(), "the jump button is off during a fight")
    A2._test.jumpUI.sync()
    check(btn:IsShown(), "and back after it")
    -- In a fight the game hides a spell's cooldown: comparing it raised an error inside CooldownFrame_Set.
    local secret = setmetatable({}, { __name = "secret" })
    _G.issecretvalue = function(v) return v == secret end
    _G.GetSpellCooldown = function() return secret, secret, 1 end
    _G.CooldownFrame_Set = function(_, start) return start > 0 end
    local ok, err = pcall(A2._test.jumpUI.sync)
    check(ok, "a secret cooldown is not handed to CooldownFrame_Set: " .. tostring(err))
    _G.issecretvalue, _G.GetSpellCooldown, _G.CooldownFrame_Set = nil, nil, nil
    A2._test.setJump(nil)
    check(not btn:IsShown() and btn._attrs.type1 == nil, "clearing jump hides and disarms button")
end
-- Passing waypoints smoothly without flipping backwards, including stale async paths and sharp corners.
do
    local road = { { x = 0, y = 0 }, { x = 30, y = 0 }, { x = 80, y = 0 }, { x = 140, y = 0 } }
    check(T.advancePath(road, 34, 10, false) == 3, "past road waypoint 10 yd to the side: aims forward at 3")
    local async = { { x = 0, y = 0, z = 1 }, { x = 8, y = 0, z = 1 }, { x = 22, y = 0, z = 1 }, { x = 80, y = 0, z = 1 } }
    check(T.advancePath(async, 25, 4, false) == 4, "async path arriving after moving forward: skips stale points")
    local hairpin = { { x = 0, y = 0 }, { x = 50, y = 0 }, { x = 0, y = 10 } }
    check(T.advancePath(hairpin, 35, 3, false) == 2, "hairpin corner: does not cut back before reaching corner")
    local cave = { { x = 0, y = 0 }, { x = 20, y = 0 }, { x = 25, y = 0, cave = true } }
    check(T.advancePath(cave, 22, 0, false) == 2, "cave point outside: not skipped from outside")
    local meshBend = { { x = 0, y = 0, z = 1 }, { x = 30, y = 0, z = 1 }, { x = 60, y = 20, z = 1 } }
    check(T.advancePath(meshBend, 35, 14, false) == 2, "mesh gentle bend far from next leg: does not cut corner")
    check(T.advancePath(meshBend, 35, 4, false) == 3, "mesh gentle bend close to next leg: advances smoothly")
    -- A tower's ramp (Orgrimmar flight master): the way winds up over itself. A player at the foot, with the point a
    -- loop higher right above on the map, is not given the top (the arrow would point through the wall).
    local ramp = {}
    for k = 0, 16 do
        local a, r = k * math.pi / 4, 12 - k * 0.06
        ramp[#ramp + 1] = { x = r * math.cos(a), y = r * math.sin(a), z = k }
    end
    ramp[#ramp + 1] = { x = 0, y = 0, z = 17 }
    check(T.advancePath(ramp, 12, 0, false) <= 3, "winding ramp: a point a loop higher is no shortcut")
end
-- No shortcut is looked for while the player is on the leg being walked (each look is a route search).
do
    local way = { { x = 0, y = 0 }, { x = 100, y = 0 }, { x = 200, y = 0 } }
    T.advancePath(way, 40, 10)
    check(T.onPath(40, 10), "10 yd beside the leg: on the way")
    check(not T.onPath(40, 80), "80 yd off: looked at again")
    T.advancePath({ { x = 0, y = 0 }, { x = 100, y = 0 }, straight = true }, 40, 0)
    check(T.onPath(40, 0) and not T.onPath(40, 80), "a straight guess: looked at again only off its line")
end
-- A tunnel drawn along its bends is walked: a point of it passed wide does not hold the arrow there.
do
    local function pt(x) return { x = x, y = 0, link = "Tunnel", shaped = true } end
    local way = { { x = 0, y = 0 }, pt(30), pt(60), pt(90), pt(120), pt(150), { x = 200, y = 0 } }
    T.advancePath(way, 1, 0)
    local at
    for x = 2, 190, 2 do
        -- (25 yd to the side around the point at 60)
        at = T.walkOn(x, (x > 36 and x < 84) and 25 or 0)
    end
    check(at == #way, "a shaped point missed by 25 yd: the arrow goes on to the exit, idx " .. tostring(at))
end
print(("Arrow Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
