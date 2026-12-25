-- Quest Tracker Pro, tracker: The refresh: drawing the tracker, the footer, the frame itself and its placement.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local FONT_HEAD, FONT_TEXT, MIN_BODY_H, areaName, here, lines = S.FONT_HEAD, S.FONT_TEXT, S.MIN_BODY_H, S.areaName, S.here, S.lines
local scrollTo, settings, syncItems, updateScrollBar = S.scrollTo, S.settings, S.syncItems, S.updateScrollBar

-- An error part way through the refresh used to leave the lines drawn but the frame a bare header bar (the height
-- is set last), with nothing said when Lua errors are hidden. Report it in the error window, and still open the
-- tracker over what was drawn.
-- /qb perf: how much time the tracker's own work takes (each event, the redraw, the item checks), measured only
-- while switched on - off, it costs one flag test. Printed when switched off again.
do
    local stats, since = {}, nil
    function C.perfAdd(key, ms)
        local s = stats[key]
        if not s then
            s = { n = 0, total = 0, max = 0 }
            stats[key] = s
        end
        s.n, s.total = s.n + 1, s.total + ms
        if ms > s.max then s.max = ms end
    end
    -- The parts of one render: the time since the last mark under "render/<name>" (no name: the render starts).
    local markAt
    function C.perfMark(name)
        local t = debugprofilestop()
        if name and markAt then C.perfAdd("render/" .. name, t - markAt) end
        markAt = t
    end
    -- A lap: the time since t0 under key; returns now (the next lap's start).
    function C.perfLap(key, t0)
        local t = debugprofilestop()
        C.perfAdd(key, t - t0)
        return t
    end
    -- Runs fn(...) and counts its time under key when measuring.
    local function counted(key, t0, ...)
        C.perfAdd(key, debugprofilestop() - t0)
        return ...
    end
    function C.perfRun(key, fn, ...)
        if not C.perfOn then return fn(...) end
        return counted(key, debugprofilestop(), fn(...))
    end
    -- (for the other files: ns.Perf.run(key, fn, ...) measures while on; ns.Perf.wrap(key, fn) gives fn measured)
    ns.Perf = { run = function(...) return C.perfRun(...) end, on = function() return C.perfOn == true end }
    function C.perfToggle()
        if not debugprofilestop then return end
        if not C.perfOn then
            wipe(stats)
            since, markAt = GetTime(), nil
            if UpdateAddOnMemoryUsage and GetAddOnMemoryUsage then
                UpdateAddOnMemoryUsage()
                C.perfMem0 = GetAddOnMemoryUsage("QuestTrackerPro")
            end
            C.perfOn = true
            print("|cff66ccffQTP|r perf: measuring. Play a while, then /qb perf again for the results.")
            return
        end
        C.perfOn = false
        local secs = math.max(1, GetTime() - (since or GetTime()))
        local keys, sum = {}, 0
        for k, s in pairs(stats) do
            keys[#keys + 1] = k
            -- (the parts of a render are in the render's own time already)
            if k:sub(1, 7) ~= "render/" and k:sub(1, 5) ~= "card/" and k ~= "arrow repath" and k ~= "arrow next step"
                and k ~= "route" and k ~= "route pickups" and k ~= "footer" then
                sum = sum + s.total
            end
        end
        table.sort(keys, function(a, b) return stats[a].total > stats[b].total end)
        -- (in chat as before, and in a window, every line, selected for Ctrl+C)
        local lines = {}
        local meta = C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata
        lines[1] = ("Monra - Quest Buddy %s perf: %.0f s, %.1f ms in all (%.2f ms per second)"):format(
            meta and meta("QuestTrackerPro", "Version") or "?", secs, sum, sum / secs)
        for i = 1, #keys do
            local s = stats[keys[i]]
            lines[#lines + 1] = ("  %s: %d x, %.1f ms (avg %.2f, max %.2f)"):format(keys[i], s.n, s.total,
                s.total / s.n, s.max)
        end
        lines[#lines + 1] = "  (in all counts each moment once: route, footer, card/... are inside render, arrow repath/next step inside arrow)"
        -- Memory: at the start, now, and after a full garbage collection (what is really kept; the rest was garbage
        -- not collected yet). The collection is a one-off stall of the game, only here.
        if UpdateAddOnMemoryUsage and GetAddOnMemoryUsage then
            UpdateAddOnMemoryUsage()
            local now = GetAddOnMemoryUsage("QuestTrackerPro") or 0
            collectgarbage("collect")
            UpdateAddOnMemoryUsage()
            local kept = GetAddOnMemoryUsage("QuestTrackerPro") or 0
            lines[#lines + 1] = ("  memory: %.0f KB at start, %.0f KB now, %.0f KB kept after a collection"):format(
                C.perfMem0 or 0, now, kept)
            lines[#lines + 1] = ("  all addons' Lua memory after it: %.0f KB"):format(collectgarbage("count"))
        end
        print("|cff66ccffQTP|r " .. lines[1])
        -- (in chat the main entries; the parts of a render and of a card only in the window)
        local shown = 0
        for i = 2, #lines do
            local l = lines[i]
            if shown < 15 and not (l:find("^  render/") or l:find("^  card/")) then
                print(l)
                shown = shown + 1
            end
        end
        if ns.ShowText then ns.ShowText("Monra - Quest Buddy - /qb perf", table.concat(lines, "\n")) end
    end
end

-- The levelling pace strip pinned under the list (Pace.lua): XP an hour, the time to the next level and the XP
-- waiting in finished quests. Outside the scroll area, so it stays at the bottom; its height is part of C.chromeH()
-- while shown, so sizing, resizing and the fold animation all leave room for it.
do
    local foot
    local function footActive()
        local s = settings()
        return s.paceFooter ~= false and not s.collapsed and ns.Pace ~= nil and ns.Pace.Active() or false
    end
    local function footHeight()
        local f = _G[FONT_TEXT]
        local _, size = f and f:GetFont()
        return math.floor((size or 12) + 10)
    end
    local paint
    local function paintBody()
        local a, d, ok = C.accent or C.dim, C.dim, C.done or { 0.4, 1, 0.4 }
        local P = ns.Pace
        local st = P.Stats()
        foot.line:SetColorTexture(a[1], a[2], a[3], 0.35)
        foot.text:SetTextColor(d[1], d[2], d[3])
        foot.text:SetText(P.Line(st) or "")
        local right, green = P.Right(st)
        foot.right:SetText(right or "")
        if green then
            foot.right:SetTextColor(ok[1], ok[2], ok[3])
        else
            foot.right:SetTextColor(d[1], d[2], d[3])
        end
        -- (the right text never takes more than half the strip: the pace keeps its room)
        local fw = foot:GetWidth() or 0
        foot.paintedW = fw
        if right and fw > 0 then
            foot.right:SetWidth(math.min(foot.right:GetStringWidth() + 2, fw * 0.5))
        end
    end
    function C.buildFooter()
        foot = CreateFrame("Frame", nil, C.frame)
        foot:SetPoint("TOPLEFT", C.scroll, "BOTTOMLEFT", 0, 0)
        foot:SetPoint("TOPRIGHT", C.scroll, "BOTTOMRIGHT", 0, 0)
        foot:SetHeight(1)
        foot:EnableMouse(true)
        if foot.SetHitRectInsets then foot:SetHitRectInsets(0, 18, 0, 0) end -- the resize grip keeps its corner
        foot.line = foot:CreateTexture(nil, "ARTWORK")
        foot.line:SetPoint("TOPLEFT", 0, -2)
        foot.line:SetPoint("TOPRIGHT", 0, -2)
        foot.line:SetHeight(1)
        -- One line of text: the pace on the left, handing in on the right.
        foot.right = foot:CreateFontString(nil, "OVERLAY", FONT_TEXT)
        foot.right:SetPoint("BOTTOMRIGHT", foot, "BOTTOMRIGHT", -20, 3) -- (the resize grip keeps its corner)
        foot.right:SetJustifyH("RIGHT")
        foot.right:SetWordWrap(false)
        foot.text = foot:CreateFontString(nil, "OVERLAY", FONT_TEXT)
        foot.text:SetPoint("BOTTOMLEFT", foot, "BOTTOMLEFT", 2, 3)
        foot.text:SetPoint("RIGHT", foot.right, "LEFT", -6, 0)
        foot.text:SetJustifyH("LEFT")
        foot.text:SetWordWrap(false)
        paint = function() return C.perfRun("footer", paintBody) end
        -- (a new width re-caps the right text; a height change comes with a render that paints anyway)
        foot:SetScript("OnSizeChanged", function()
            if (C.footH or 0) > 0 and foot:GetWidth() ~= foot.paintedW then paint() end
        end)
        foot:SetScript("OnEnter", function(self)
            if not ns.Pace then return end
            GameTooltip:SetOwner(self, C.tipSideFor(self) == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
            ns.Pace.Tooltip(GameTooltip)
            GameTooltip:Show()
        end)
        foot:SetScript("OnLeave", function() ns.HideTooltip() end)
        foot:Hide()
        -- It goes with the list: hidden with it, faded with it, and out of the way while the list is too short
        -- for it (the first moments of the unfold animation).
        C.scroll:HookScript("OnHide", function() foot:Hide() end)
        C.scroll:HookScript("OnShow", function() foot:SetShown((C.footH or 0) > 0) end)
        hooksecurefunc(C.scroll, "SetAlpha", function(_, alpha) foot:SetAlpha(alpha) end)
        hooksecurefunc(C.scroll, "SetHeight", function(_, h)
            if (C.footH or 0) > 0 and C.scroll:IsShown() then
                foot:SetShown(h > C.footH or not (C.isFoldAnimating and C.isFoldAnimating()))
            end
        end)
        C.foot = foot
        if ns.Pace then ns.Pace.onChange = C.updateFooter end
    end
    -- Before the frame is sized (C.finishRenderBody): shown or not, its height, its text.
    function C.syncFooter()
        if not foot then return end
        local on = footActive()
        C.footH = on and footHeight() or 0
        foot:SetHeight(math.max(1, C.footH))
        foot:SetShown(on and C.scroll:IsShown())
        if on then paint() end
    end
    -- An XP change: the text at once; a redraw only when the strip comes or goes.
    function C.updateFooter()
        if not foot then return end
        local on = footActive()
        if not on and settings().collapsed then
            -- Folded: the frame is only the header; nothing to redraw.
            C.footH = 0
            foot:Hide()
            return
        end
        if on ~= ((C.footH or 0) > 0) then
            C.queueRender()
            return
        end
        if on then paint() end
    end
end

-- the tallest the list may be on this screen at the tracker's size
function C.screenRoom(chrome)
    local screen = UIParent.GetHeight and UIParent:GetHeight()
    if not screen then return C.MAX_HEIGHT end
    local scale = C.frame and C.frame.GetScale and C.frame:GetScale() or 1
    return math.max(100, screen / scale - chrome - 40)
end

local function render()
    if C.warming then return end -- QuestieDB data is still being read, a frame at a time (C.warmThenRefresh)
    if C.perfOn and not C.perfInRender then
        C.perfInRender = true
        C.perfRun("render", render)
        C.perfInRender = false
        return
    end
    local stack
    local ok, err = xpcall(C.renderBody, function(e)
        stack = debugstack and debugstack(2, 20, 0) or nil
        return e
    end)
    if ok then return end
    if ns.ReportError then ns.ReportError(err, stack) end
    if C.frame and C.frame:IsShown() and not C.frame.sizing and not settings().collapsed
        and not (C.isFoldAnimating and C.isFoldAnimating()) then
        local h = C.MAX_HEIGHT
        C.content:SetHeight(h)
        C.scroll:Show()
        C.scroll:SetAlpha(1)
        C.scroll:SetHeight(h)
        C.frame:SetHeight(C.chromeH() + h)
        updateScrollBar()
    end
end

local pending = false
function C.queueRender(now)
    if not now and C.onTaxi() then
        C.renderAfterTaxi = true
        return
    end
    if now then
        pending = false
        render()
        return
    end
    if pending then return end
    pending = true
    C_Timer.After(0.2, function()
        if pending then
            pending = false
            render()
        end
    end)
end

-- WoW's own layout cache (layout-local.txt) remembers a dragged named frame's anchor and size, and puts them
-- back after /reload over ours, e.g. a folded 22px bar. We save the position ourselves, so keep ours out of it.
function C.forgetLayout()
    if C.frame.SetUserPlaced then C.frame:SetUserPlaced(false) end
end

local function placeFrame()
    local pos = settings().pos
    C.forgetLayout()
    C.frame:ClearAllPoints()
    if pos then
        local x, y = pos[3], pos[4]
        if MonraScale then x, y = MonraScale.FromSaved(C.frame, x, y) end
        C.frame:SetPoint(pos[1], UIParent, pos[2], x, y)
    else
        local k = C.frame.GetScale and C.frame:GetScale() or 1
        C.frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -80 / k, -260 / k)
    end
    C_Timer.After(0, syncItems)
end

local function createFrame()
    -- Unnamed frame so WoW's layout-local.txt never reads stale cached dimensions (e.g. a 22px height) or saves it.
    C.frame = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    _G.QuestTrackerProFrame = C.frame
    -- With a controller the tracker takes the pad when asked (/mlib pad): D-pad between its lines, A clicks, B back.
    -- (Y uses the item offered beside it: without that no pad could reach its button)
    if ns.PadWindow then
        ns.PadWindow(C.frame, { beside = true, hint = false, secureKey = "PAD4",
            secureButton = function() return C.padItemButton and C.padItemButton() end })
    end
    C.frame:SetSize(C.WIDTH, C.HEADER_H)
    C.frame:SetFrameStrata("MEDIUM")
    C.frame:SetClampedToScreen(true)
    C.frame:SetMovable(true)
    C.frame:SetResizable(true)
    if C.frame.SetDontSavePosition then C.frame:SetDontSavePosition(true) end
    local function setResizeBounds(minW, minH, maxW, maxH)
        if C.frame.SetResizeBounds then
            C.frame:SetResizeBounds(minW, minH, maxW, maxH)
        elseif C.frame.SetMinResize then
            C.frame:SetMinResize(minW, minH)
            C.frame:SetMaxResize(maxW, maxH)
        end
    end
    local function defaultBounds()
        local k = C.frame.GetScale and C.frame:GetScale() or 1
        local maxScreenH = math.max(400, math.floor((UIParent:GetHeight() or 1000) / k - 40))
        local chrome = C.chromeH()
        return 220, chrome + MIN_BODY_H, 700, math.min(chrome + 1000, maxScreenH)
    end
    setResizeBounds(defaultBounds())
    local function savePos(pinRight)
        C.forgetLayout()
        local top, uiTop = C.frame:GetTop(), UIParent:GetTop()
        if not (top and uiTop) then return end
        -- (UIParent's edges in the tracker's own units; what is saved is in units without the shared size)
        local k = C.frame.GetScale and C.frame:GetScale() or 1
        uiTop = uiTop / k
        local function saved(x, y)
            if MonraScale then return MonraScale.ToSaved(C.frame, x, y) end
            return x, y
        end
        if pinRight then
            local right, uiRight = C.frame:GetRight(), UIParent:GetRight()
            if right and uiRight then
                local x, y = right - uiRight / k, top - uiTop
                C.frame:ClearAllPoints()
                C.frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", x, y)
                settings().pos = { "TOPRIGHT", "TOPRIGHT", saved(x, y) }
            end
        else
            local left, uiLeft = C.frame:GetLeft(), UIParent:GetLeft()
            if left and uiLeft then
                local x, y = left - uiLeft / k, top - uiTop
                C.frame:ClearAllPoints()
                C.frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x, y)
                settings().pos = { "TOPLEFT", "TOPLEFT", saved(x, y) }
            end
        end
    end
    C.savePos = savePos
    if C.frame.SetBackdrop then
        C.frame:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8",
            edgeSize = 1 })
        C.frame:SetBackdropColor(C.bg[1], C.bg[2], C.bg[3], C.bg[4])
        C.frame:SetBackdropBorderColor(C.border[1], C.border[2], C.border[3], C.border[4])
    end
    placeFrame()
    C.frame:Hide()
    if MonraScale then
        MonraScale.Register(C.frame, { place = function()
            setResizeBounds(defaultBounds())
            placeFrame()
            -- (not at once: Register calls this while the frame is still being built, before C.head)
            if C.queueRender then C.queueRender() end
        end })
    end
    C.frame:HookScript("OnHide", function()
        if C.cancelFoldAnim then C.cancelFoldAnim() end
        if C.head then C.head:SetScript("OnUpdate", nil) end
        if C.frame.moving then
            C.frame.moving = false
            C.frame:StopMovingOrSizing()
            C.forgetLayout()
        end
        if C.frame.sizing then
            for _, rh in ipairs(C.frame.resizeHandles or C.none) do
                rh:SetScript("OnUpdate", nil)
            end
            C.frame.sizing = false
            C.frame:StopMovingOrSizing()
            C.forgetLayout()
            setResizeBounds(defaultBounds())
            C.applySize()
        end
        syncItems()
    end)

    C.head = CreateFrame("Button", nil, C.frame)
    C.head:SetPoint("TOPLEFT", 1, -1)
    C.head:SetPoint("TOPRIGHT", -1, -1)
    C.head:SetHeight(C.HEADER_H - 2)
    C.head:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    C.head:RegisterForDrag("LeftButton")
    local band = C.head:CreateTexture(nil, "BACKGROUND")
    band:SetAllPoints()
    band:SetColorTexture(C.band[1], C.band[2], C.band[3], C.band[4])
    C.head.band = band
    C.head.hl = C.head:CreateTexture(nil, "HIGHLIGHT")
    C.head.hl:SetAllPoints()
    C.head.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
    local line = C.head:CreateTexture(nil, "BORDER")
    line:SetPoint("BOTTOMLEFT")
    line:SetPoint("BOTTOMRIGHT")
    line:SetHeight(1)
    line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], C.headerLineAlpha or 0.45)
    C.head.line = line
    C.head.arrow = C.head:CreateTexture(nil, "ARTWORK")
    C.head.arrow:SetTexture(C.arrow)
    C.head.arrow:SetSize(12, 12)
    C.head.arrow:SetVertexColor(C.dim[1], C.dim[2], C.dim[3])
    C.head.arrow:SetPoint("RIGHT", -C.HEAD_PAD, 0)
    C.head.count = C.head:CreateFontString(nil, "OVERLAY", FONT_TEXT)
    C.head.count:SetPoint("LEFT", C.HEAD_PAD, 0)
    C.head.count:SetJustifyH("LEFT")
    C.head.count:SetWordWrap(false)
    C.head.countVal = 0
    function C.head.updateCountColor(n)
        C.head.countVal = n or 0
        if C.head.countVal >= 40 then
            C.head.count:SetTextColor(1, 0.35, 0.35)
        elseif C.head.countVal >= 35 then
            C.head.count:SetTextColor(C.warn[1], C.warn[2], C.warn[3])
        else
            C.head.count:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
        end
    end
    C.head.updateCountColor(0)
    C.head.text = C.head:CreateFontString(nil, "OVERLAY", FONT_HEAD)
    C.head.text:SetPoint("LEFT", C.head.count, "RIGHT", 6, 0)
    C.head.text:SetPoint("RIGHT", C.head.arrow, "LEFT", -6, 0)
    C.head.text:SetJustifyH("CENTER")
    C.head.text:SetWordWrap(false)

    -- The upgrade window's button (Auction/UpgradeWindow.lua), at the left end of the bar while the feature is on.
    local up = ns.ArrowBadge(C.head, 18)
    up:SetPoint("LEFT", C.head, "LEFT", C.HEAD_PAD - 3, 0)
    local function paintUp(hot) up.paint(hot, C.done) end
    up:SetScript("OnEnter", function(self)
        C.hideCard()
        paintUp(true)
        GameTooltip:SetOwner(self, C.tipSideFor(C.head) == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
        local gear = ns.UpgradeWindow ~= nil and ns.UpgradeWindow.GearEnabled()
        GameTooltip:SetText(gear and L.UP_BUTTON or L.TR_BUTTON)
        if gear then GameTooltip:AddLine(L.UP_BUTTON_TIP, 1, 1, 1, true) end
        if ns.Trainer and ns.Trainer.Enabled() then GameTooltip:AddLine(L.TR_BUTTON_TIP, 1, 1, 1, true) end
        GameTooltip:Show()
    end)
    up:SetScript("OnLeave", function()
        paintUp(false)
        ns.HideTooltip()
    end)
    up:SetScript("OnClick", function()
        ns.HideTooltip()
        if ns.UpgradeWindow then ns.UpgradeWindow.Toggle() end
    end)
    up:Hide()
    C.head.up = up
    -- Shown while the feature is on. Returns how much of the bar's left end it takes.
    local function placeUp()
        local on = ns.UpgradeWindow ~= nil and ns.UpgradeWindow.Enabled()
        up:SetShown(on)
        if not on then return 0 end
        up:ClearAllPoints()
        up:SetPoint("LEFT", C.head, "LEFT", C.HEAD_PAD - 3, 0)
        paintUp(up:IsMouseOver())
        return 20
    end

    -- The fold arrow at the right of the bar points down when open and right when folded (the fold animation
    -- turns it); dim, accent while the mouse is over the bar.
    function C.updateHeaderFold(hot)
        if not (C.head and C.head.arrow) then return end
        local isHot = hot ~= nil and hot or C.head:IsMouseOver()
        -- The Classic look: the game's own collapse button.
        local art = C.nativeHead and ("ui-questtrackerbutton-" .. (settings().collapsed and "expand" or "collapse") .. "-all")
        if art and ns.Theme.SetAtlasSafe(C.head.arrow, art) then
            C.head.arrow.native = true
            C.head.arrow:SetSize(18, 19)
            C.head.arrow:SetVertexColor(1, 1, 1)
            if C.head.arrow.SetRotation then C.head.arrow:SetRotation(0) end
            return
        end
        if C.head.arrow.native then
            C.head.arrow.native = nil
            C.head.arrow:SetTexture(C.arrow)
            C.head.arrow:SetTexCoord(0, 1, 0, 1)
            C.head.arrow:SetSize(12, 12)
        end
        local ac = isHot and C.accent or C.dim
        C.head.arrow:SetVertexColor(ac[1], ac[2], ac[3])
    end

    -- The title bar's art: filling the bar, or (the game's header, C.nativeHead) 40 tall and past both sides.
    function C.placeHeadBand(head)
        head.band:ClearAllPoints()
        if C.nativeHead then
            head.band:SetPoint("CENTER", head, "CENTER", 0, 0)
            head.band:SetSize(C.WIDTH + 30, 40)
        else
            head.band:SetAllPoints(head)
        end
    end

    function C.layoutHeader(questCount)
        if not (C.head and C.head.count and C.head.text and C.head.arrow) then return end
        if questCount ~= nil then
            C.head.count:SetText(("%d/40"):format(questCount))
            if C.head.updateCountColor then C.head.updateCountColor(questCount) end
        end
        local hs = C.header
        local upW = placeUp()
        C.head.count:SetAlpha(C.noHeadCount and 0 or 1)
        C.head.text:SetWidth(0) -- only the centred header sets a width of its own
        if hs and hs.align == "left" then
            -- The theme's own header: its icon, the title flush left, the count in brackets right after it.
            if not C.head.icon then C.head.icon = C.head:CreateTexture(nil, "ARTWORK") end
            local isz = (hs.icon or hs.iconAtlas) and (hs.iconSize or 13) or -5 -- no icon: the title starts at the edge
            if hs.icon or hs.iconAtlas then
                -- The game's art in its own colours (hs.iconAtlas), else a white texture in the accent.
                if hs.iconAtlas and ns.Theme.SetAtlasSafe(C.head.icon, hs.iconAtlas) then
                    C.head.icon:SetVertexColor(1, 1, 1)
                else
                    C.head.icon:SetTexture(hs.icon or "Interface\\AddOns\\QuestTrackerPro\\Media\\Star")
                    C.head.icon:SetVertexColor(C.accent[1], C.accent[2], C.accent[3])
                end
                C.head.icon:SetSize(isz, isz)
                C.head.icon:ClearAllPoints()
                C.head.icon:SetPoint("LEFT", C.HEAD_PAD + upW, 0)
                C.head.icon:Show()
            else
                C.head.icon:Hide()
            end
            if questCount ~= nil then C.head.count:SetText(("(%d/40)"):format(questCount)) end
            C.head.text:SetJustifyH("LEFT")
            C.head.text:ClearAllPoints()
            C.head.text:SetPoint("LEFT", C.HEAD_PAD + upW + isz + 5, 0)
            C.head.count:ClearAllPoints()
            C.head.count:SetPoint("LEFT", C.head.text, "LEFT", math.ceil(C.head.text:GetStringWidth() or 0) + 6, 0)
            C.head.text:SetPoint("RIGHT", C.head.arrow, "LEFT", -6, 0)
            return
        end
        if hs and hs.align == "center" then
            -- The zone and its count "(17/40)" as one group in the middle of the bar (narrowed only if too long).
            -- The theme's icon, if any, leads the group.
            local iconW = 0
            if hs.icon or hs.iconAtlas then
                if not C.head.icon then C.head.icon = C.head:CreateTexture(nil, "ARTWORK") end
                if hs.iconAtlas and ns.Theme.SetAtlasSafe(C.head.icon, hs.iconAtlas) then
                    C.head.icon:SetVertexColor(1, 1, 1)
                else
                    C.head.icon:SetTexture(hs.icon)
                    C.head.icon:SetVertexColor(C.accent[1], C.accent[2], C.accent[3])
                end
                C.head.icon:SetSize(hs.iconSize or 13, hs.iconSize or 13)
                iconW = (hs.iconSize or 13) + 5
                C.head.icon:Show()
            elseif C.head.icon then
                C.head.icon:Hide()
            end
            if questCount ~= nil then C.head.count:SetText(("(%d/40)"):format(questCount)) end
            local barW = C.frame:GetWidth() or C.WIDTH
            local countW = C.noHeadCount and -5 or math.ceil(C.head.count:GetStringWidth() or 0)
            local side = C.HEAD_PAD + 12 + 6 + upW -- room for the buttons, kept on both sides so the group stays centred
            local maxW = math.max(20, barW - 2 * side - countW - 5 - iconW)
            local titleW = math.ceil((C.head.text.GetUnboundedStringWidth and C.head.text:GetUnboundedStringWidth())
                or C.head.text:GetStringWidth() or 0)
            titleW = math.min(titleW, maxW)
            local x = math.floor((barW - iconW - titleW - 5 - countW) / 2 + 0.5) + iconW
            if iconW > 0 then
                C.head.icon:ClearAllPoints()
                C.head.icon:SetPoint("LEFT", x - iconW, 0)
            end
            C.head.text:SetJustifyH("LEFT")
            C.head.text:ClearAllPoints()
            C.head.text:SetPoint("LEFT", x, 0)
            C.head.text:SetWidth(titleW + 1)
            C.head.count:ClearAllPoints()
            C.head.count:SetPoint("LEFT", C.head.text, "LEFT", titleW + 5, 0)
            return
        end
        if C.head.icon then C.head.icon:Hide() end
        C.head.text:SetJustifyH("CENTER")
        C.head.count:ClearAllPoints()
        C.head.count:SetPoint("LEFT", C.HEAD_PAD + upW, 0)
        local countW = math.ceil(C.head.count:GetStringWidth() or 0)
        local leftInset = C.HEAD_PAD + upW + countW + 6
        local rightInset = C.HEAD_PAD + 12 + 6
        local symInset = math.max(leftInset, rightInset)
        local barW = C.frame:GetWidth() or C.WIDTH
        local titleW = math.ceil((C.head.text.GetUnboundedStringWidth and C.head.text:GetUnboundedStringWidth())
            or C.head.text:GetStringWidth() or 0)
        C.head.text:ClearAllPoints()
        if titleW > 0 and titleW <= (barW - 2 * symInset) then
            C.head.text:SetPoint("LEFT", symInset, 0)
            C.head.text:SetPoint("RIGHT", -symInset, 0)
        else
            C.head.text:SetPoint("LEFT", leftInset, 0)
            C.head.text:SetPoint("RIGHT", -rightInset, 0)
        end
    end
    C.head:SetScript("OnDragStart", function()
        if settings().locked or C.frame.sizing then return end
        C.frame.moving = true
        C.frame:StartMoving()
        if InCombatLockdown() then
            C.syncPending = true
            return
        end
        C.head:SetScript("OnUpdate", function()
            if InCombatLockdown() then
                C.syncPending = true
                C.head:SetScript("OnUpdate", nil)
            else
                syncItems(true)
            end
        end)
    end)
    C.head:SetScript("OnDragStop", function()
        C.head:SetScript("OnUpdate", nil)
        if not C.frame.moving then return end
        C.frame.moving = false
        C.frame:StopMovingOrSizing()
        local cx = C.frame:GetCenter()
        local uiW = (UIParent:GetWidth() or 0) / (C.frame.GetScale and C.frame:GetScale() or 1)
        savePos(cx and uiW > 0 and cx > uiW / 2)
        C.dodged = nil -- (dragged: the player's own place now)
        syncItems()
        C_Timer.After(0, syncItems)
    end)
    C.head:SetScript("OnClick", function(_, mouse)
        if mouse == "RightButton" then
            if ns.OpenWindow then ns.OpenWindow() end
        elseif IsControlKeyDown() and type(_G.WhoWonThatAPI) == "table" and type(_G.WhoWonThatAPI.OpenDungeon) == "function" then
            pcall(_G.WhoWonThatAPI.OpenDungeon, here.dungeon and (here.instanceName or areaName(here.area)) or nil)
        else
            local s = settings()
            local prevH = C.frame:GetHeight() or C.HEADER_H
            local prevRot = C.head.arrowRot or (s.collapsed and 0 or -math.pi / 2)
            s.collapsed = not s.collapsed
            if C.foldByHand then C.foldByHand() end
            C.pendingFold = { kind = "tracker", fromH = prevH, fromRot = prevRot }
            C.queueRender(true)
        end
    end)
    C.head:SetScript("OnEnter", function(self)
        C.hideCard()
        if C.updateHeaderFold then C.updateHeaderFold(true) end
        GameTooltip:SetOwner(self, C.tipSideFor(self) == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
        GameTooltip:SetText(L.QT_TITLE)
        GameTooltip:AddLine(L.QT_AREA:format(areaName(here.area) .. (here.area and (" (" .. here.area .. ")") or "")),
            1, 1, 1)
        GameTooltip:AddLine(L.QT_DRAG, 0.4, 1, 0.4)
        if type(_G.WhoWonThatAPI) == "table" then
            GameTooltip:AddLine(L.QT_WWT_OPEN_BOOK, 0.4, 1, 0.4)
        end
        GameTooltip:Show()
    end)
    C.head:SetScript("OnLeave", function()
        if C.updateHeaderFold then C.updateHeaderFold(false) end
        ns.HideTooltip()
    end)

    C.scroll = CreateFrame("ScrollFrame", nil, C.frame)
    C.scroll:SetPoint("TOPLEFT", C.PAD, -(C.HEADER_H + (C.topGap or 2)))
    C.scroll:SetWidth(C.WIDTH - 2 * C.PAD)
    C.scroll:SetHeight(1)
    C.content = CreateFrame("Frame", nil, C.scroll)
    C.content:SetSize(C.WIDTH - 2 * C.PAD, 1)
    C.scroll:SetScrollChild(C.content)
    C.buildFooter()
    C.scroll:EnableMouseWheel(true)
    C.scroll:SetScript("OnMouseWheel", function(self, delta)
        scrollTo(self:GetVerticalScroll() - delta * 30)
        syncItems()
    end)

    -- Overlay scroll bar in the right padding, as in modern UIs: a thin pill without a track that fades in while the
    -- mouse is over the tracker or it scrolls, and fades out after. Drag the thumb, or click above/below it to page.
    C.scrollBar = CreateFrame("Frame", nil, C.frame)
    C.scrollBar:SetPoint("TOPRIGHT", C.frame, "TOPRIGHT", -1, -(C.HEADER_H + (C.topGap or 2) + 1))
    C.scrollBar:SetWidth(8) -- the hit area; the pill drawn inside is thinner
    C.scrollBar:EnableMouse(true)
    C.scrollBar:EnableMouseWheel(true)
    C.scrollBar:SetAlpha(0)
    C.scrollBar:Hide()
    local thumb = CreateFrame("Frame", nil, C.scrollBar)
    thumb:SetWidth(8)
    thumb:EnableMouse(true)
    thumb.tex = thumb:CreateTexture(nil, "ARTWORK")
    thumb.tex:SetPoint("TOPRIGHT", -2, 0)
    thumb.tex:SetPoint("BOTTOMRIGHT", -2, 0)
    thumb.tex:SetWidth(3)
    local function tint(hot)
        if hot then
            thumb.tex:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.75)
            thumb.tex:SetWidth(4)
        else
            thumb.tex:SetColorTexture(C.text[1], C.text[2], C.text[3], 0.22)
            thumb.tex:SetWidth(3)
        end
    end
    tint(false)
    C.scrollBar.thumb = thumb
    C.scrollBar.tint = tint
    local sbElapsed, sbWant = 0, nil
    C.scrollBar:SetScript("OnUpdate", function(self, elapsed)
        local a = self:GetAlpha()
        -- Settled: look at the mouse again only every 0.05 s.
        if a == sbWant then
            sbElapsed = sbElapsed + elapsed
            if sbElapsed < 0.05 then return end
        end
        sbElapsed = 0
        local want = (C.frame:IsMouseOver() or thumb.dragging or GetTime() - (self.lastScroll or 0) < 1.2) and 1 or 0
        sbWant = want
        if a == want then return end
        local step = elapsed * (want > a and 8 or 3)
        self:SetAlpha(want > a and math.min(want, a + step) or math.max(want, a - step))
    end)
    thumb:SetScript("OnEnter", function() tint(true) end)
    thumb:SetScript("OnLeave", function(self) if not self.dragging then tint(false) end end)
    thumb:SetScript("OnMouseDown", function(self, mouse)
        if mouse ~= "LeftButton" then return end
        local _, cy = GetCursorPosition()
        self.dragging = { y = cy / self:GetEffectiveScale(), start = C.scroll:GetVerticalScroll() }
        self:SetScript("OnUpdate", function(me)
            local _, ny = GetCursorPosition()
            local range = C.scrollBar:GetHeight() - (C.scrollBar.thumbH or 20)
            local maxScroll = C.content:GetHeight() - C.scroll:GetHeight()
            if range <= 0 or maxScroll <= 0 then return end
            local moved = me.dragging.y - ny / me:GetEffectiveScale()
            scrollTo(me.dragging.start + moved * maxScroll / range)
            syncItems(true)
        end)
    end)
    thumb:SetScript("OnMouseUp", function(self)
        self.dragging = nil
        self:SetScript("OnUpdate", nil)
        if not self:IsMouseOver() then tint(false) end
    end)
    C.scrollBar:SetScript("OnMouseDown", function(self, mouse)
        if mouse ~= "LeftButton" then return end
        local _, cy = GetCursorPosition()
        cy = cy / self:GetEffectiveScale()
        local page = C.scroll:GetHeight() * 0.9
        if cy > thumb:GetTop() then
            scrollTo(C.scroll:GetVerticalScroll() - page)
        elseif cy < thumb:GetBottom() then
            scrollTo(C.scroll:GetVerticalScroll() + page)
        end
        syncItems()
    end)
    C.scrollBar:SetScript("OnMouseWheel", function(_, delta)
        scrollTo(C.scroll:GetVerticalScroll() - delta * 30)
        syncItems()
    end)

    -- Resize handles: visible corner grip at bottom-right plus subtle edge / bottom-left strips.
    C.frame.resizeHandles = {}
    local function addHandle(edge, lockW, lockH, pinRight, isGrip)
        local h = CreateFrame("Frame", nil, C.frame)
        h:EnableMouse(true)
        local function setHot(hot)
            if h.gripTex then
                if hot then
                    h.gripTex:SetVertexColor(C.accent[1], C.accent[2], C.accent[3], 1)
                else
                    h.gripTex:SetVertexColor(C.dim[1], C.dim[2], C.dim[3], 0.65)
                end
            end
            if h.hl then
                for _, t in ipairs(h.hl) do t:SetShown(hot) end
            end
        end
        if isGrip then
            h:SetSize(16, 16)
            h:SetPoint("BOTTOMRIGHT", -1, 1)
            h.gripTex = h:CreateTexture(nil, "OVERLAY")
            h.gripTex:SetAllPoints()
            h.gripTex:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
            setHot(false)
        else
            h.hl = {}
            local function line()
                local t = h:CreateTexture(nil, "OVERLAY")
                t:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.65)
                t:Hide()
                h.hl[#h.hl + 1] = t
                return t
            end
            if edge == "RIGHT" then
                h:SetPoint("TOPLEFT", C.frame, "TOPRIGHT", -2, -C.HEADER_H)
                h:SetPoint("BOTTOMRIGHT", C.frame, "BOTTOMRIGHT", 4, 16)
                local t = line()
                t:SetPoint("TOPRIGHT", C.frame, "TOPRIGHT", 0, -C.HEADER_H)
                t:SetPoint("BOTTOMRIGHT", C.frame, "BOTTOMRIGHT", 0, 16)
                t:SetWidth(2)
            elseif edge == "LEFT" then
                h:SetPoint("TOPLEFT", C.frame, "TOPLEFT", -4, -C.HEADER_H)
                h:SetPoint("BOTTOMRIGHT", C.frame, "BOTTOMLEFT", 2, 12)
                local t = line()
                t:SetPoint("TOPLEFT", C.frame, "TOPLEFT", 0, -C.HEADER_H)
                t:SetPoint("BOTTOMLEFT", C.frame, "BOTTOMLEFT", 0, 12)
                t:SetWidth(2)
            elseif edge == "BOTTOM" then
                h:SetPoint("TOPLEFT", C.frame, "BOTTOMLEFT", 12, 2)
                h:SetPoint("BOTTOMRIGHT", C.frame, "BOTTOMRIGHT", -16, -4)
                local t = line()
                t:SetPoint("BOTTOMLEFT", C.frame, "BOTTOMLEFT", 12, 0)
                t:SetPoint("BOTTOMRIGHT", C.frame, "BOTTOMRIGHT", -16, 0)
                t:SetHeight(2)
            elseif edge == "BOTTOMLEFT" then
                h:SetSize(14, 14)
                h:SetPoint("BOTTOMLEFT", -2, -2)
                local t1, t2 = line(), line()
                t1:SetPoint("BOTTOMLEFT", C.frame, "BOTTOMLEFT", 0, 0)
                t1:SetSize(2, 10)
                t2:SetPoint("BOTTOMLEFT", C.frame, "BOTTOMLEFT", 0, 0)
                t2:SetSize(10, 2)
            end
        end

        local startH, wasClipped, lastRenderW, lastRenderAt = 0, false, 0, 0
        local function finish(self)
            self:SetScript("OnUpdate", nil)
            if C.frame.sizing ~= edge then return end
            C.frame.sizing = false
            C.frame:StopMovingOrSizing()
            setResizeBounds(defaultBounds())
            local pr = pinRight
            if pr == nil then
                local cx = C.frame:GetCenter()
                local uiW = (UIParent:GetWidth() or 0) / (C.frame.GetScale and C.frame:GetScale() or 1)
                pr = cx and uiW > 0 and cx > uiW / 2
            end
            -- (moved clear of a scenario block: that is not the place to remember)
            if not C.dodged then savePos(pr) end
            local s = settings()
            if not lockW then
                s.width = math.max(220, math.min(700, math.floor(C.frame:GetWidth() + 0.5)))
            end
            if not lockH then
                local finalH = math.floor(C.frame:GetHeight() + 0.5)
                local chrome = C.chromeH()
                local newMaxH = math.max(MIN_BODY_H, math.min(1000, finalH - chrome))
                if edge == "BOTTOM" or wasClipped or math.abs(finalH - startH) >= 12 then
                    s.maxHeight = newMaxH
                end
            end
            C.applySize()
            C.scroll:SetWidth(C.WIDTH - 2 * C.PAD)
            C.content:SetWidth(C.WIDTH - 2 * C.PAD)
            render()
            syncItems()
            if not self:IsMouseOver() then setHot(false) end
        end

        h:SetScript("OnEnter", function(self)
            setHot(true)
            if isGrip then
                C.hideCard()
                GameTooltip:SetOwner(self, C.tipSideFor(self) == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
                GameTooltip:SetText(L.QT_RESIZE_TIP)
                GameTooltip:Show()
            end
        end)
        h:SetScript("OnLeave", function(self)
            if C.frame.sizing ~= edge then setHot(false) end
            if isGrip then ns.HideTooltip() end
        end)
        h:SetScript("OnMouseDown", function(self, mouse)
            if mouse ~= "LeftButton" or settings().locked or settings().collapsed or C.frame.sizing or C.frame.moving then return end
            if C.cancelFoldAnim then C.cancelFoldAnim() end
            C.hideCard()
            ns.HideTooltip()
            local curW = math.floor(C.frame:GetWidth() + 0.5)
            startH = math.floor(C.frame:GetHeight() + 0.5)
            wasClipped = C.content:GetHeight() > C.scroll:GetHeight() + 1
            lastRenderW, lastRenderAt = curW, 0
            local minW, minH, maxW, maxH = defaultBounds()
            setResizeBounds(lockW and curW or minW, lockH and startH or minH, lockW and curW or maxW, lockH and startH or maxH)
            C.frame.sizing = edge
            C.frame:StartSizing(edge)
            setHot(true)
            self:SetScript("OnUpdate", function()
                local w = math.floor(C.frame:GetWidth() + 0.5)
                local fh = math.floor(C.frame:GetHeight() + 0.5)
                local cw = math.max(40, w - 2 * C.PAD)
                local sh = math.max(1, fh - C.chromeH())
                C.WIDTH = w
                C.scroll:SetWidth(cw)
                C.content:SetWidth(cw)
                C.scroll:SetHeight(sh)
                local maxScroll = math.max(0, C.content:GetHeight() - sh)
                if C.scroll:GetVerticalScroll() > maxScroll then C.scroll:SetVerticalScroll(maxScroll) end
                updateScrollBar()
                if not lockW and math.abs(w - lastRenderW) >= 4 and GetTime() - lastRenderAt >= 0.06 then
                    lastRenderW = w
                    lastRenderAt = GetTime()
                    render()
                elseif not InCombatLockdown() then
                    syncItems(true)
                else
                    C.syncPending = true
                end
            end)
        end)
        h:SetScript("OnMouseUp", function(self, mouse)
            if mouse == "LeftButton" then finish(self) end
        end)
        h:SetScript("OnHide", function(self)
            if C.frame.sizing == edge then finish(self) end
            setHot(false)
        end)
        h.setHot = setHot
        h.edge = edge
        C.frame.resizeHandles[#C.frame.resizeHandles + 1] = h
    end

    addHandle("BOTTOMRIGHT", false, false, false, true)
    addHandle("BOTTOMLEFT", false, false, true, false)
    addHandle("RIGHT", false, true, false, false)
    addHandle("LEFT", false, true, true, false)
    addHandle("BOTTOM", true, false, nil, false)

    -- Window opacity: the whole tracker (text too), back to full while the mouse is over it if wanted.
    local fadeElapsed = 0
    C.frame:HookScript("OnUpdate", function(self, elapsed)
        local base = C.windowAlpha or 1
        -- (a look of the player's own may fade the tracker in combat; hovering still brings it back)
        if C.combatAlpha and InCombatLockdown() then base = base * C.combatAlpha end
        local a = self:GetAlpha()
        if base >= 1 and a >= 1 then return end
        fadeElapsed = fadeElapsed + elapsed
        if fadeElapsed < 0.05 then return end
        local step = fadeElapsed * 4
        fadeElapsed = 0
        local want = base
        if base < 1 and C.hoverFull ~= false and (self:IsMouseOver() or self.moving or self.sizing) then want = 1 end
        if math.abs(a - want) < 0.001 then return end
        self:SetAlpha(want > a and math.min(want, a + step) or math.max(want, a - step))
    end)

    function C.skinTracker()
        if C.head.up and C.head.up.paint then C.head.up.paint(false, C.done) end
        if not C.frame then return end
        -- (the arrow's panel beside it wears the same look)
        if ns.ArrowPanel and ns.ArrowPanel.Restyle then C_Timer.After(0, ns.ArrowPanel.Restyle) end
        if ns.UpgradeWindow then C_Timer.After(0, ns.UpgradeWindow.Restyle) end
        if not C.frame:IsMouseOver() then C.frame:SetAlpha(C.windowAlpha or 1) end
        local hi = (C.backdrop and C.backdrop.headerInset) or 1
        C.applySize()
        -- A theme may draw the tracker with no window behind it (Blizzard: as the game's own tracker).
        C.setBackdrop(C.frame, C.trackerBgAlpha)
        if C.trackerEdge == false and C.frame.SetBackdropBorderColor then C.frame:SetBackdropBorderColor(0, 0, 0, 0) end
        C.head:ClearAllPoints()
        C.head:SetPoint("TOPLEFT", hi, -hi)
        C.head:SetPoint("TOPRIGHT", -hi, -hi)
        C.head:SetHeight(C.HEADER_H - hi)
        C.head.band:SetTexCoord(0, 1, 0, 1)
        ns.Theme.Paint(C.head.band, C.bandTex, C.band, C.band2)
        -- Blizzard theme: the game's own tracker header art behind the zone name.
        if C.headerArt then ns.Theme.SetAtlasSafe(C.head.band, C.headerArt) end
        C.placeHeadBand(C.head)
        C.paintHead(C.head)
        if C.head.hl then C.head.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4]) end
        -- (no line under the header art: the art has its own rim)
        local lc = C.lineColor or C.accent
        C.head.line:SetColorTexture(lc[1], lc[2], lc[3], C.headerArt and 0 or (C.headerLineAlpha or 0.45))
        -- The accent line under the title bar, or along the window's top edge (C.header.lineTop).
        C.head.line:ClearAllPoints()
        local lineTop = C.header and C.header.lineTop
        -- (a line along the top edge stops short of a shaped window's corners)
        local cut = lineTop and C.backdrop and C.backdrop.shape and C.backdrop.stripeInset or 0
        C.head.line:SetPoint(lineTop and "TOPLEFT" or "BOTTOMLEFT", cut, lineTop and hi or 0)
        C.head.line:SetPoint(lineTop and "TOPRIGHT" or "BOTTOMRIGHT", -cut, lineTop and hi or 0)
        if not (C.isFoldAnimating and C.isFoldAnimating()) then
            C.head.line:SetAlpha(1)
            C.head.line:SetShown(not settings().collapsed)
        end
        C.head.arrow:ClearAllPoints()
        C.head.arrow:SetPoint("RIGHT", -C.HEAD_PAD, 0)
        if C.updateHeaderFold then C.updateHeaderFold() end
        if C.head.count then
            C.head.count:ClearAllPoints()
            C.head.count:SetPoint("LEFT", C.HEAD_PAD + (C.head.up and C.head.up:IsShown() and 20 or 0), 0)
            if C.head.updateCountColor then C.head.updateCountColor(C.head.countVal or 0) end
        end
        local htc = (C.header and C.header.color == "accent") and C.accent or C.title
        C.head.text:SetTextColor(htc[1], htc[2], htc[3])
        if C.layoutHeader then C.layoutHeader() end
        C.scroll:ClearAllPoints()
        C.scroll:SetPoint("TOPLEFT", C.PAD, -(C.HEADER_H + (C.topGap or 2)))
        C.scroll:SetWidth(C.WIDTH - 2 * C.PAD)
        C.content:SetWidth(C.WIDTH - 2 * C.PAD)
        C.scrollBar:ClearAllPoints()
        C.scrollBar:SetPoint("TOPRIGHT", C.frame, "TOPRIGHT", -math.max(1, hi), -(C.HEADER_H + (C.topGap or 2) + 1))
        if C.scrollBar.tint then
            C.scrollBar.tint(C.scrollBar.thumb and (C.scrollBar.thumb:IsMouseOver() or C.scrollBar.thumb.dragging))
        end
        for _, rh in ipairs(C.frame.resizeHandles or {}) do
            if rh.edge == "RIGHT" then
                rh:ClearAllPoints()
                rh:SetPoint("TOPLEFT", C.frame, "TOPRIGHT", -2, -C.HEADER_H)
                rh:SetPoint("BOTTOMRIGHT", C.frame, "BOTTOMRIGHT", 4, 16)
                if rh.hl and rh.hl[1] then
                    rh.hl[1]:ClearAllPoints()
                    rh.hl[1]:SetPoint("TOPRIGHT", C.frame, "TOPRIGHT", 0, -C.HEADER_H)
                    rh.hl[1]:SetPoint("BOTTOMRIGHT", C.frame, "BOTTOMRIGHT", 0, 16)
                end
            elseif rh.edge == "LEFT" then
                rh:ClearAllPoints()
                rh:SetPoint("TOPLEFT", C.frame, "TOPLEFT", -4, -C.HEADER_H)
                rh:SetPoint("BOTTOMRIGHT", C.frame, "BOTTOMLEFT", 2, 12)
                if rh.hl and rh.hl[1] then
                    rh.hl[1]:ClearAllPoints()
                    rh.hl[1]:SetPoint("TOPLEFT", C.frame, "TOPLEFT", 0, -C.HEADER_H)
                    rh.hl[1]:SetPoint("BOTTOMLEFT", C.frame, "BOTTOMLEFT", 0, 12)
                end
            end
            if rh.hl then
                for _, t in ipairs(rh.hl) do
                    t:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.65)
                end
            end
            if rh.setHot then rh.setHot(rh:IsMouseOver() or C.frame.sizing == rh.edge) end
        end
        for _, l in ipairs(lines) do
            if l.hl then l.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4]) end
            if l.barBg then l.barBg:SetColorTexture(C.barBg[1], C.barBg[2], C.barBg[3], C.barBg[4]) end
            if l.rule then l.rule:SetColorTexture(C.rule[1], C.rule[2], C.rule[3], C.rule[4]) end
        end
    end
    C.skinTracker()

    function C.updateResize()
        if not C.frame or not C.frame.resizeHandles then return end
        local s = settings()
        local show = not s.locked and not s.collapsed
        local lvl = C.frame:GetFrameLevel() + 10
        for _, h in ipairs(C.frame.resizeHandles) do
            h:SetFrameLevel(lvl)
            h:SetShown(show)
        end
    end
    C.updateResize()
end

-- For the Tracker/ files after this one.
S.createFrame, S.placeFrame = createFrame, placeFrame
