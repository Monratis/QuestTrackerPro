-- Quest Tracker Pro: shaped boxes and bars (rounded, cut, scooped, stepped, slanted) for the player's own looks.
-- A box is corner pieces from Media\Shape*.tga (tools/media/shapes.py) with flat quads between them; no two pieces
-- overlap, so translucent colours stay even. Textures are pooled per set and only made when a shape needs them.
local _, ns = ...

local S = {}
ns.Shapes = S

local MEDIA = "Interface\\AddOns\\QuestTrackerPro\\Media\\"
local WHITE = "Interface\\Buttons\\WHITE8X8"

S.SIZES = { 4, 6, 8, 10, 12, 16 }
S.FILES = { round = MEDIA .. "ShapeRound", chamfer = MEDIA .. "ShapeChamfer", scoop = MEDIA .. "ShapeScoop",
    step = MEDIA .. "ShapeStep" }

-- Which corners a choice shapes: top left, top right, bottom left, bottom right.
S.CORNERS = {
    all = { true, true, true, true },
    top = { true, true, false, false },
    bottom = { false, false, true, true },
    left = { true, false, true, false },
    right = { false, true, false, true },
    diag = { true, false, false, true },
    anti = { false, true, true, false },
    -- (not a choice: a title bar under a window with one shaped top corner)
    topleft = { true, false, false, false },
    topright = { false, true, false, false },
}

-- The atlas (256 px): cells of 24 px on a 32 px pitch; columns are SIZES, rows: fill without an outline, then
-- fill and outline for the widths 1, 2 and 3.
local function coords(col, row, flipH, flipV)
    local l, t = (col * 32 + 4) / 256, (row * 32 + 4) / 256
    local r, b = l + 24 / 256, t + 24 / 256
    if flipH then l, r = r, l end
    if flipV then t, b = b, t end
    return l, r, t, b
end

local function piece(set, parent, layer, sub)
    set.n = set.n + 1
    local t = set[set.n]
    if not t then
        t = parent:CreateTexture(nil, "BACKGROUND")
        -- (without this a seam between two pieces flickers while the tracker scrolls)
        if t.SetSnapToPixelGrid then
            t:SetSnapToPixelGrid(false)
            t:SetTexelSnappingBias(0)
        end
        set[set.n] = t
    end
    if t.SetDrawLayer then t:SetDrawLayer(layer or "BACKGROUND", sub or -6) end
    return t
end

local function finish(set)
    for i = set.n + 1, #set do set[i]:Hide() end
end

function S.Hide(set)
    set.n = 0
    finish(set)
end

local function mix(a, b, f)
    return a + (b - a) * f
end

-- The colour of one piece spanning x0..x1 of a width w: flat, or its slice of the gradient towards c2.
local function tint(t, x0, x1, w, c, alpha, c2)
    if c2 then
        local f0, f1 = x0 / w, x1 / w
        local a2 = c2[4] or 1
        if ns.Theme.Gradient(t, "HORIZONTAL",
            mix(c[1], c2[1], f0), mix(c[2], c2[2], f0), mix(c[3], c2[3], f0), mix(alpha, a2, f0),
            mix(c[1], c2[1], f1), mix(c[2], c2[2], f1), mix(c[3], c2[3], f1), mix(alpha, a2, f1)) then
            return
        end
    end
    t:SetVertexColor(c[1], c[2], c[3], alpha)
end

-- A whole number of screen pixels, so hairlines do not blur or vanish at odd UI scales.
local function snap(parent, v)
    if v > 0 and PixelUtil and PixelUtil.GetNearestPixelSize then
        return PixelUtil.GetNearestPixelSize(v, parent:GetEffectiveScale(), 1)
    end
    return v
end

local function put(t, parent, x, y, w, h)
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
    t:SetSize(w, h)
    t:Show()
end

-- Paints a box at left/top (from parent's TOPLEFT, top downward) of size w x h.
-- o: shape ("square" or a key of S.FILES), size (corner, one of S.SIZES), corners (a key of S.CORNERS),
-- fill = { r, g, b, a }, grad = the colour at the right, edge = the outline's colour, edgeW = 0..3,
-- layer / sub = draw layer.
function S.Paint(set, parent, left, top, w, h, o)
    set.n = 0
    local fill, edge = o.fill, o.edge
    local e = edge and math.max(0, math.min(3, o.edgeW or 1)) or 0
    local file = S.FILES[o.shape]
    local col, r = 0, 0
    if file then
        -- The largest corner size up to the chosen one that fits the box.
        local room = math.floor(math.min(w, h) / 2) - e
        for i, size in ipairs(S.SIZES) do
            if size <= (o.size or 8) and size <= room then col, r = i - 1, size end
        end
        if r == 0 then file = nil end
    end
    local c = file and (r + e) or e
    local ew = e > 0 and snap(parent, e) or 0
    local fa = fill[4] or 0.4

    local function solid(x, y, pw, ph, colour, alpha, c2)
        if pw <= 0.01 or ph <= 0.01 then return end
        local t = piece(set, parent, o.layer, o.sub)
        t:SetTexture(WHITE)
        t:SetTexCoord(0, 1, 0, 1)
        tint(t, x - left, x - left + pw, w, colour, alpha, c2)
        put(t, parent, x, y, pw, ph)
    end

    -- Straight parts: the outline's four sides, then the fill as a middle band and two caps.
    if e > 0 then
        local ea = edge[4] or 1
        solid(left + c, top, w - 2 * c, ew, edge, ea)
        solid(left + c, top + h - ew, w - 2 * c, ew, edge, ea)
        solid(left, top + c, ew, h - 2 * c, edge, ea)
        solid(left + w - ew, top + c, ew, h - 2 * c, edge, ea)
    end
    solid(left + c, top + ew, w - 2 * c, c - ew, fill, fa, o.grad)
    solid(left + c, top + h - c, w - 2 * c, c - ew, fill, fa, o.grad)
    solid(left + ew, top + c, w - 2 * ew, h - 2 * c, fill, fa, o.grad)

    -- The corners: a shaped one from the atlas, a plain one from flat quads.
    if c > 0 then
        local shaped = S.CORNERS[o.corners or "all"] or S.CORNERS.all
        local fillRow = e == 0 and 0 or (2 * e - 1)
        for k = 1, 4 do
            local flipH, flipV = k == 2 or k == 4, k >= 3
            local x = flipH and (left + w - c) or left
            local y = flipV and (top + h - c) or top
            if file and shaped[k] then
                local function corner(row, colour, alpha, c2)
                    local t = piece(set, parent, o.layer, o.sub)
                    t:SetTexture(file)
                    t:SetTexCoord(coords(col, row, flipH, flipV))
                    tint(t, x - left, x - left + c, w, colour, alpha, c2)
                    put(t, parent, x, y, c, c)
                end
                corner(fillRow, fill, fa, o.grad)
                if e > 0 then corner(fillRow + 1, edge, edge[4] or 1) end
            else
                solid(flipH and x or (x + ew), flipV and y or (y + ew), c - ew, c - ew, fill, fa, o.grad)
                if e > 0 then
                    local ea = edge[4] or 1
                    solid(x, flipV and (y + c - ew) or y, c, ew, edge, ea)
                    solid(flipH and (x + c - ew) or x, flipV and y or (y + ew), ew, c - ew, edge, ea)
                end
            end
        end
    end
    finish(set)
end

local function paintFrame(f)
    local spec = f.qtpSpec
    if not spec then return end
    local w, h = f:GetWidth() or 0, f:GetHeight() or 0
    if w < 2 or h < 2 then return S.Hide(f.qtpShape) end
    S.Paint(f.qtpShape, f, 0, 0, w, h, spec)
end

-- A whole frame as a shaped box (the tracker window, a popup, a title bar), repainted as it changes size.
-- spec as for S.Paint, or nil to take the shape off again.
function S.Frame(f, spec)
    f.qtpSpec = spec
    if not spec then
        if f.qtpShape then S.Hide(f.qtpShape) end
        return
    end
    if not f.qtpShape then
        f.qtpShape = { n = 0 }
        if f.HookScript then f:HookScript("OnSizeChanged", paintFrame) end
    end
    paintFrame(f)
end

-- New colours for a frame shaped by S.Frame (its backdrop's colour setters do nothing then). fill and edge are
-- optional; a shape without an outline keeps none. False on a frame with no shape.
function S.Recolor(f, fill, edge)
    local spec = f.qtpSpec
    if not spec then return false end
    spec.fill = fill or spec.fill
    if edge and (spec.edgeW or 0) > 0 then spec.edge = edge end
    paintFrame(f)
    return true
end

-- How wide each end of a shaped bar of height h is (0 for square ends).
function S.BarEnd(shape, h)
    if shape == "slant" then return h end
    if shape == "round" or shape == "chamfer" then return h / 2 end
    return 0
end

-- A bar at x/top of size w x h with shaped ends; w is at least the two ends. color2: gradient to the right.
function S.PaintBar(set, parent, x, top, w, h, shape, color, alpha, color2, layer, sub)
    set.n = 0
    local ends = S.BarEnd(shape, h)
    w = math.max(w, 2 * ends, 1)

    local function add(file, px, py, pw, ph, l, r, t, b)
        if pw <= 0.01 then return end
        local tex = piece(set, parent, layer, sub)
        tex:SetTexture(file)
        tex:SetTexCoord(l, r, t, b)
        tint(tex, px - x, px - x + pw, w, color, alpha, color2)
        put(tex, parent, px, py, pw, ph)
    end

    if shape == "slant" then
        -- A parallelogram: the cut corner of the chamfer atlas is the slanted end.
        add(S.FILES.chamfer, x, top, ends, h, coords(0, 0))
        add(S.FILES.chamfer, x + w - ends, top, ends, h, coords(0, 0, true, true))
    elseif ends > 0 then
        local file = S.FILES[shape]
        for k = 1, 4 do
            local flipH, flipV = k == 2 or k == 4, k >= 3
            add(file, flipH and (x + w - ends) or x, flipV and (top + h / 2) or top, ends, h / 2,
                coords(0, 0, flipH, flipV))
        end
    end
    add(WHITE, x + ends, top, w - 2 * ends, h, 0, 1, 0, 1)
    finish(set)
end
