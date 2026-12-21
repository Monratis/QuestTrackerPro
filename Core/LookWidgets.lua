-- Quest Tracker Pro: the look editor's own controls. Flat and always the same: the editor does not put on the look
-- being edited, so that the look shows only on the sample.
local _, ns = ...
local UI = {}
ns.LookUI = UI

local WHITE = "Interface\\Buttons\\WHITE8X8"

UI.bg = { 0.07, 0.078, 0.10, 0.98 }
UI.panel = { 0.10, 0.114, 0.145, 1 }
UI.line = { 0.20, 0.22, 0.28, 1 }
UI.field = { 0.15, 0.166, 0.208, 1 }
UI.sunken = { 0.052, 0.06, 0.078, 1 }
UI.text = { 0.91, 0.915, 0.935, 1 }
UI.dim = { 0.60, 0.63, 0.70, 1 }
UI.faint = { 0.43, 0.46, 0.53, 1 }
UI.accent = { 0.94, 0.71, 0.16, 1 }
UI.ink = { 0.09, 0.075, 0.04, 1 }

local function color(t, c, a)
    t:SetColorTexture(c[1], c[2], c[3], a or c[4] or 1)
end

local function textColor(fs, c)
    fs:SetTextColor(c[1], c[2], c[3])
end

-- A filled rectangle with an optional hairline edge; returns f:paint(fill, edge) to change both.
function UI.Box(f, fill, edge)
    if not f.uiBg then
        f.uiBg = f:CreateTexture(nil, "BACKGROUND", nil, -6)
        f.uiBg:SetAllPoints()
        f.uiEdges = {}
        for i, pts in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" },
            { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
            local e = f:CreateTexture(nil, "BORDER")
            e:SetPoint(pts[1], 0, 0)
            e:SetPoint(pts[2], 0, 0)
            if i <= 2 then e:SetHeight(1) else e:SetWidth(1) end
            f.uiEdges[i] = e
        end
    end
    function f.paint(_, newFill, newEdge)
        color(f.uiBg, newFill or UI.field, newFill and newFill[4] or nil)
        for _, e in ipairs(f.uiEdges) do
            e:SetShown(newEdge ~= nil)
            if newEdge then color(e, newEdge) end
        end
    end
    f:paint(fill, edge)
    return f
end

function UI.Text(parent, str, c, font)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
    fs:SetText(str or "")
    textColor(fs, c or UI.text)
    return fs
end

-- A flat button. b:SetOn(true) marks it chosen.
function UI.Button(parent, caption, width, height)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(width or 100, height or 24)
    UI.Box(b, UI.field)
    b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.label:SetPoint("LEFT", 6, 0)
    b.label:SetPoint("RIGHT", -6, 0)
    b.label:SetWordWrap(false)
    if b.SetFontString then b:SetFontString(b.label) end
    b:SetText(caption or "")
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.08)
    local function repaint()
        local off = b.IsEnabled and not b:IsEnabled()
        if b.on then
            b:paint(UI.accent)
            textColor(b.label, UI.ink)
        else
            b:paint(b.quiet and { 0, 0, 0, 0 } or UI.field)
            textColor(b.label, off and UI.faint or (b.tone or UI.text))
        end
    end
    function b:SetOn(on)
        self.on = on and true or false
        repaint()
    end
    b.repaint = repaint
    b:SetScript("OnEnable", repaint)
    b:SetScript("OnDisable", repaint)
    -- (SetText may hand the button's own font object back to the label)
    b:SetScript("OnShow", repaint)
    repaint()
    return b
end

-- Choices side by side in one bar; returns the frame, with f:Set(id).
function UI.Segmented(parent, width, items, onPick)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(width, 22)
    UI.Box(f, UI.sunken)
    local buttons, n = {}, #items
    local w = (width - 4 - (n - 1) * 2) / n
    for i, item in ipairs(items) do
        local b = UI.Button(f, item.label, w, 18)
        b.label:SetPoint("LEFT", 1, 0)
        b.label:SetPoint("RIGHT", -1, 0)
        b.quiet, b.tone = true, UI.dim
        b:SetPoint("TOPLEFT", 2 + (i - 1) * (w + 2), -2)
        b:SetScript("OnClick", function() onPick(item.id) end)
        b.repaint()
        buttons[item.id] = b
    end
    f.buttons = buttons
    function f:Set(id)
        for key, b in pairs(buttons) do b:SetOn(key == id) end
    end
    return f
end

-- A slider over min..max. f:Set(v) shows a value; dragging or clicking the track calls onChange(v).
function UI.Slider(parent, width, lo, hi, step, fmt, onChange)
    local f = CreateFrame("Button", nil, parent)
    f:SetSize(width, 18)
    local trackW = width - 42
    local back = f:CreateTexture(nil, "BACKGROUND")
    back:SetPoint("LEFT", 0, 0)
    back:SetSize(trackW, 4)
    color(back, UI.sunken)
    local done = f:CreateTexture(nil, "ARTWORK")
    done:SetPoint("LEFT", 0, 0)
    done:SetHeight(4)
    color(done, UI.accent)
    local knob = f:CreateTexture(nil, "OVERLAY")
    knob:SetSize(12, 12)
    knob:SetTexture("Interface\\AddOns\\QuestTrackerPro\\Media\\Dot")
    local value = UI.Text(f, "", UI.text)
    value:SetPoint("RIGHT", 0, 0)
    value:SetWidth(38)
    value:SetJustifyH("RIGHT")

    function f:Set(v)
        self.value = v
        local frac = hi > lo and math.max(0, math.min(1, (v - lo) / (hi - lo))) or 0
        done:SetWidth(math.max(1, frac * (trackW - 12) + 6))
        knob:ClearAllPoints()
        knob:SetPoint("LEFT", frac * (trackW - 12), 0)
        value:SetText(fmt and fmt(v) or tostring(v))
    end

    local function fromCursor()
        local left, scale = f:GetLeft(), f:GetEffectiveScale()
        if not (left and scale and scale > 0 and GetCursorPosition) then return end
        local frac = math.max(0, math.min(1, (GetCursorPosition() / scale - left - 6) / (trackW - 12)))
        local v = math.min(hi, lo + math.floor(frac * (hi - lo) / step + 0.5) * step)
        -- (held still, nothing is sent again: the value shown back may be rounded differently)
        if v == f.sent then return end
        f.sent = v
        if v ~= f.value then
            f:Set(v)
            onChange(v)
        end
    end
    local function stop()
        f:SetScript("OnUpdate", nil)
        UI.dragging = false
    end
    -- (the number beside the track is not part of it: a click there would read as the far end)
    if f.SetHitRectInsets then f:SetHitRectInsets(0, width - trackW, 0, 0) end
    f:SetScript("OnMouseDown", function(_, button)
        if button and button ~= "LeftButton" then return end
        UI.dragging = true
        f.sent = nil
        fromCursor()
        f:SetScript("OnUpdate", function()
            if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then return stop() end
            fromCursor()
        end)
    end)
    f:SetScript("OnMouseUp", stop)
    f:SetScript("OnHide", stop)
    f:Set(lo)
    return f
end

-- An on/off switch with the check button's methods.
function UI.Switch(parent, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(32, 16)
    local back = b:CreateTexture(nil, "BACKGROUND")
    back:SetAllPoints()
    local knob = b:CreateTexture(nil, "ARTWORK")
    knob:SetSize(12, 12)
    knob:SetTexture(WHITE)
    function b:SetChecked(on)
        self.checked = on and true or false
        color(back, self.checked and UI.accent or UI.line)
        knob:ClearAllPoints()
        knob:SetPoint(self.checked and "RIGHT" or "LEFT", self.checked and -2 or 2, 0)
    end
    function b:GetChecked() return self.checked end
    b:SetScript("OnClick", function(self)
        self:SetChecked(not self.checked)
        onClick(self)
    end)
    b:SetChecked(false)
    return b
end

-- A colour square; lit under the mouse.
function UI.Swatch(parent, w, h)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(w, h)
    local edge = b:CreateTexture(nil, "BACKGROUND")
    edge:SetAllPoints()
    color(edge, UI.line)
    b.tex = b:CreateTexture(nil, "ARTWORK")
    b.tex:SetPoint("TOPLEFT", 1, -1)
    b.tex:SetPoint("BOTTOMRIGHT", -1, 1)
    b:SetScript("OnEnter", function() color(edge, UI.text) end)
    b:SetScript("OnLeave", function() color(edge, UI.line) end)
    return b
end

-- The arrow of a button that opens a list.
function UI.Arrow(b)
    local t = b:CreateTexture(nil, "OVERLAY")
    t:SetSize(9, 9)
    t:SetPoint("RIGHT", -8, 0)
    t:SetTexture("Interface\\AddOns\\QuestTrackerPro\\Media\\GlyphChevron")
    t:SetVertexColor(UI.dim[1], UI.dim[2], UI.dim[3], 1)
    if t.SetRotation then t:SetRotation(-math.pi / 2) end
    if b.label then b.label:SetPoint("RIGHT", -20, 0) end
    return t
end

-- A scrolled column with a thin bar: returns the frame and the child to fill (its width is the caller's).
-- f:Fit(height) after the child's content changes.
function UI.Scroll(parent)
    local f = CreateFrame("ScrollFrame", nil, parent)
    local child = CreateFrame("Frame", nil, f)
    child:SetSize(1, 1)
    f:SetScrollChild(child)
    local bar = CreateFrame("Button", nil, parent)
    bar:SetWidth(8)
    bar:SetPoint("TOPLEFT", f, "TOPRIGHT", 6, 0)
    bar:SetPoint("BOTTOMLEFT", f, "BOTTOMRIGHT", 6, 0)
    local track = bar:CreateTexture(nil, "BACKGROUND")
    track:SetPoint("TOPLEFT", 2, 0)
    track:SetPoint("BOTTOMRIGHT", -2, 0)
    color(track, UI.sunken)
    local thumb = bar:CreateTexture(nil, "ARTWORK")
    thumb:SetWidth(4)
    color(thumb, UI.faint)

    local height = 1
    local function view() return f:GetHeight() or 0 end
    local function range() return math.max(0, height - view()) end
    local function scrollTo(v)
        v = math.max(0, math.min(range(), v))
        if f.UpdateScrollChildRect then f:UpdateScrollChildRect() end
        f:SetVerticalScroll(v)
        local h, r = view(), range()
        if r <= 0 then return end
        local size = math.max(24, h * h / height)
        thumb:SetHeight(size)
        thumb:ClearAllPoints()
        thumb:SetPoint("TOP", bar, "TOP", 0, -(h - size) * v / r)
    end
    function f:Fit(h)
        height = math.max(1, h)
        child:SetHeight(height)
        bar:SetShown(range() > 0)
        scrollTo(self:GetVerticalScroll() or 0)
    end
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function(self, delta) scrollTo((self:GetVerticalScroll() or 0) - delta * 40) end)

    local function fromCursor()
        local top, scale = bar:GetTop(), bar:GetEffectiveScale()
        if not (top and scale and scale > 0 and GetCursorPosition) then return end
        local _, cy = GetCursorPosition()
        local h = view()
        local size = math.max(24, h * h / height)
        if h > size then scrollTo((top - cy / scale - size / 2) / (h - size) * range()) end
    end
    local function stop() bar:SetScript("OnUpdate", nil) end
    bar:SetScript("OnMouseDown", function(_, button)
        if button and button ~= "LeftButton" then return end
        fromCursor()
        bar:SetScript("OnUpdate", function()
            if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then return stop() end
            fromCursor()
        end)
    end)
    bar:SetScript("OnMouseUp", stop)
    bar:SetScript("OnHide", stop)
    return f, child
end
