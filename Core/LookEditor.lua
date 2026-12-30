-- Quest Tracker Pro: the look editor (in the options window). A large sample of the tracker: click a part of it
-- (title bar, section name, quest card, quest, objective, bar, the window itself) and change that part beside it.
-- Changing a built-in look makes the player's own copy (Core/Looks.lua), which can be shared as a text code.
-- Everything here is built when the window is first opened; nothing runs while it is closed.
local _, ns = ...
local L = ns.L
local T = ns.Theme
local Looks = ns.Looks
local UI = ns.LookUI

local function settings()
    return ns.InitDB().quests
end

-- The look in use, when it is one of the player's own.
local function current()
    return Looks.Get(settings().theme)
end

-- Fields only some styles draw: not shown while the others are chosen. get(key) reads the look.
local function boxed(get)
    local c = get("card")
    return c == "box" or c == "framed" or c == "round"
end
local function anyCard(get) return get("card") ~= "none" end
local function anyBar(get) return get("bar") ~= "none" end
local USED = {
    border = function(get) return get("frame") ~= "none" or get("winshape") ~= "auto" end,
    frame = function(get) return get("winshape") == "auto" end,
    bgtex = function(get) return get("winshape") == "auto" end,
    edge = function(get) return get("winshape") == "auto" end,
    bulletsize = function(get) local b = get("bullet") return b ~= "dash" and b ~= "none" end,
    rulestyle = function(get) return get("sec") == "line" or get("sec") == "plate" end,
    ruleh = function(get) return get("sec") == "line" or get("sec") == "plate" end,
    line = function(get) return get("head") ~= "art" and get("headline") ~= "none" end,
    band = function(get) return get("head") ~= "art" end,
    plate = function(get) return get("sec") == "plate" end,
    rule = function(get) return get("sec") ~= "art" end,
    cardbg = boxed,
    cardtex = function(get)
        local c = get("card")
        -- (a framed card takes no shape: its texture still draws)
        return c == "framed" or (c == "box" and get("cardshape") == "auto")
    end,
    -- (a chosen shape the style does not draw)
    cardshape = function(get)
        local c = get("card")
        return get("cardshape") == "auto" or c == "box" or c == "round"
    end,
    barshape = function(get)
        local b = get("bar")
        return get("barshape") == "auto" or (b ~= "none" and b ~= "segments")
    end,
    cardgrad = function(get) return boxed(get) and get("card") ~= "framed" end,
    cardbg2 = function(get) return boxed(get) and get("card") ~= "framed" and get("cardgrad") end,
    band2 = function(get) return get("bandgrad") and get("head") ~= "art" end,
    bandtex = function(get) return get("head") ~= "art" and get("hbshape") == "auto" end,
    bandgrad = function(get) return get("head") ~= "art" end,
    bartex = function(get)
        local b = get("bar")
        return (b == "flat" or b == "gloss" or b == "status") and get("barshape") == "auto"
    end,
    bargrad = function(get) local b = get("bar") return b == "flat" or b == "gloss" or b == "status" end,
    bar2 = function(get) return get("bargrad") and anyBar(get) end,
    barown = anyBar,
    barfill = function(get) return get("barown") and anyBar(get) end,
    abandonhover = function(get) return get("abandon") end,
    hidedone = function() return true end,
    check = function(get) return not get("hidedone") end,
    strike = function(get) return not get("hidedone") end,
    donetext = function(get) return not get("hidedone") end,
    donecol = function(get) return not get("hidedone") and get("donetext") == "own" end,
    checkcol = function(get)
        local c = get("check")
        return not get("hidedone") and c ~= "modern" and c ~= "classic" and c ~= "none"
    end,
    cardin = boxed,
    cardedge = function(get) local c = get("card") return c == "lines" or c == "box" or c == "framed" end,
    cardpad = anyCard,
    cardstripe = anyCard,
    cardtint = anyCard,
    cardall = anyCard,
    barbg = anyBar,
    barh = anyBar,
}

-- Rows that are not there at all while they would change nothing.
local SHOWN = {}
local PARTS = { "win", "hb", "pl", "card", "chip" }
for _, p in ipairs(PARTS) do
    local function on(get)
        if p == "card" then
            local c = get("card")
            if c ~= "box" and c ~= "round" then return false end
        end
        return get(p .. "shape") ~= "auto"
    end
    local function cornered(get) return on(get) and get(p .. "shape") ~= "square" end
    SHOWN[p .. "corners"], SHOWN[p .. "size"], SHOWN[p .. "edgew"] = cornered, cornered, on
end

local function locOn(get) return get("loc") ~= "off" end
SHOWN.locpos, SHOWN.loczone, SHOWN.loccoords, SHOWN.locdist, SHOWN.loccol = locOn, locOn, locOn, locOn, locOn

-- Fields picked by clicking a small drawing of each choice.
local PICTURES = { barshape = true, itemshape = true }
for _, p in ipairs(PARTS) do PICTURES[p .. "shape"], PICTURES[p .. "corners"] = true, true end

---------------------------------------------------------------------------
-- The sample tracker: drawn from the knobs the tracker itself reads, its parts clickable
---------------------------------------------------------------------------

local ELEMENTS = { "window", "head", "sec", "card", "quest", "loc", "obj", "bar", "text", "fx", "layout" }
-- The same parts as the wide editor lists them.
local NAV = {
    { "WINDOW", { "window", "head", "layout" } },
    { "CONTENT", { "sec", "card", "quest", "loc", "obj", "bar" } },
    { "STYLE", { "text", "fx" } },
}
local DEPTH = { window = 0, card = 1, head = 2, sec = 2, quest = 3, obj = 3, loc = 3, bar = 4 }

-- box: the frame to draw in. resolve() returns the theme; selected() the chosen part; pick(key) on a click.
-- Returns paint().
local function newPreview(box, boxW, resolve, selected, pick)
    -- (framed cards are child frames of the box: what is written on them sits one level above)
    local body = CreateFrame("Frame", nil, box)
    body:SetAllPoints(box)
    body:SetFrameLevel(box:GetFrameLevel() + 3)
    local texts, nText = {}, 0
    local texs, nTex = {}, {}                 -- per draw layer
    local cards, nCard = {}, 0
    local hits, nHit = {}, 0
    local bars, nBar = {}, 0                  -- shaped bar pieces
    local face, shadow

    local function text(str, size, c, x, y, w, justify, part)
        nText = nText + 1
        local fs = texts[nText]
        if not fs then
            fs = body:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            fs:SetWordWrap(false)
            texts[nText] = fs
        end
        local f = (part and face.parts and face.parts[part]) or face.look
        local fallback = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
        if not pcall(fs.SetFont, fs, f.path or fallback, size, f.flags or "") then
            pcall(fs.SetFont, fs, fallback, size, f.flags or "")
        end
        fs:SetShadowOffset(shadow and 1 or 0, shadow and -1 or 0)
        fs:SetShadowColor(0, 0, 0, 0.85)
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", box, "TOPLEFT", x, -y)
        fs:SetWidth(w or 0)
        fs:SetJustifyH(justify or "LEFT")
        fs:SetText(str)
        fs:SetTextColor(c[1], c[2], c[3])
        fs:Show()
        return fs
    end

    local function tex(x, y, w, h, layer)
        layer = layer or "BACKGROUND"
        local pool = texs[layer]
        if not pool then
            pool = {}
            texs[layer] = pool
        end
        nTex[layer] = (nTex[layer] or 0) + 1
        local t = pool[nTex[layer]]
        if not t then
            t = body:CreateTexture(nil, layer)
            pool[nTex[layer]] = t
        end
        t:SetTexCoord(0, 1, 0, 1)
        t:SetVertexColor(1, 1, 1, 1)
        if t.SetRotation then t:SetRotation(0) end
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", box, "TOPLEFT", x, -y)
        t:SetSize(math.max(1, w), math.max(1, h))
        t:Show()
        return t
    end

    local function fill(x, y, w, h, c, a, layer)
        local t = tex(x, y, w, h, layer)
        t:SetColorTexture(c[1], c[2], c[3], a or c[4] or 1)
        return t
    end

    local function atlas(name, x, y, w, h, layer)
        local t = tex(x, y, w, h, layer)
        if not T.SetAtlasSafe(t, name) then
            t:Hide()
            return nil
        end
        return t
    end

    local function image(file, x, y, size, c)
        local t = tex(x, y, size, size, "ARTWORK")
        t:SetTexture(file)
        t:SetVertexColor(c[1], c[2], c[3], 1)
    end

    -- A clickable part: lit under the mouse, framed while chosen.
    local function region(key, x, y, w, h)
        nHit = nHit + 1
        local b = hits[nHit]
        if not b then
            b = CreateFrame("Button", nil, box)
            local hl = b:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetColorTexture(1, 1, 1, 0.09)
            b.edges = {}
            for i, pts in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" },
                { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
                local e = b:CreateTexture(nil, "OVERLAY")
                e:SetPoint(pts[1], 0, 0)
                e:SetPoint(pts[2], 0, 0)
                if i <= 2 then e:SetHeight(1) else e:SetWidth(1) end
                e:SetColorTexture(UI.accent[1], UI.accent[2], UI.accent[3], 1)
                b.edges[i] = e
            end
            b:SetScript("OnClick", function(self) pick(self.element) end)
            b:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(L["LOOK_E_" .. self.element:upper()])
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", ns.HideTooltip)
            hits[nHit] = b
        end
        b.element = key
        b:SetFrameLevel(box:GetFrameLevel() + 5 + DEPTH[key])
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", box, "TOPLEFT", x, -y)
        b:SetSize(math.max(4, w), math.max(4, h))
        b:Show()
    end

    local function card(left, top, w, h, look, tint, stripe)
        nCard = nCard + 1
        local c = cards[nCard]
        if not c then
            c = T.MakeCard(box)
            cards[nCard] = c
        end
        T.PaintCard(c, box, left, top, w, h, look, tint, stripe)
    end

    return function()
        local t = resolve()
        local bd, lay = t.backdrop, t.layout or {}
        face = { look = t.font or {}, parts = t.fonts }
        shadow = face.look.shadow
        for i = 1, nText do texts[i]:Hide() end
        for _, pool in pairs(texs) do
            for i = 1, #pool do pool[i]:Hide() end
        end
        for i = 1, nCard do T.HideCard(cards[i]) end
        for i = 1, nBar do ns.Shapes.Hide(bars[i]) end
        nBar = 0
        for i = 1, nHit do hits[i]:Hide() end
        nText, nCard, nHit = 0, 0, 0
        wipe(nTex)

        local boxH = box:GetHeight()
        local function shapeAt(x, y, w, h, o, fillColor, edgeColor, grad, sub)
            nBar = nBar + 1
            bars[nBar] = bars[nBar] or { n = 0 }
            ns.Shapes.Paint(bars[nBar], body, x, y, w, h, { shape = o.shape, corners = o.corners, size = o.size,
                edgeW = o.edgeW, fill = fillColor, grad = grad, edge = o.edgeW > 0 and edgeColor or nil,
                sub = sub or -6 })
        end
        if bd.shape then
            local o = bd.shape
            if box.SetBackdrop then box:SetBackdrop(nil) end
            ns.Shapes.Frame(box, { shape = o.shape, corners = o.corners, size = o.size, edgeW = o.edgeW,
                fill = { t.bg[1], t.bg[2], t.bg[3], t.trackerBgAlpha or t.bg[4] },
                edge = o.edgeW > 0 and t.border or nil, sub = -8 })
        elseif box.SetBackdrop then
            ns.Shapes.Frame(box, nil)
            box:SetBackdrop({ bgFile = bd.bgFile or "Interface\\Buttons\\WHITE8X8", edgeFile = bd.edgeFile,
                edgeSize = bd.edgeSize or 0, insets = bd.insets })
            box:SetBackdropColor(t.bg[1], t.bg[2], t.bg[3], t.trackerBgAlpha or t.bg[4])
            if box.SetBackdropBorderColor and bd.edgeFile then
                box:SetBackdropBorderColor(t.border[1], t.border[2], t.border[3],
                    t.trackerEdge == false and 0 or (t.border[4] or 1))
            end
        end
        region("window", 0, 0, boxW, boxH)

        local size = settings().fontSize or 13
        local titleSize = math.max(9, size + (lay.titleDelta or 0))
        local textSize = math.max(9, size + (lay.textDelta or -2))
        local headSize = math.max(9, size + (lay.headDelta or 1))
        local pad = lay.pad or 4
        local headPad = math.max(pad, 4)
        local w = boxW - 2 * pad
        local sec, hdr = t.section or {}, t.header or {}
        local headH = lay.headerH or 22
        local lineGap = lay.lineGap or 1

        -- Title bar: the zone and its count.
        local lcol = t.lineColor or t.accent
        if t.headerArt then
            atlas(t.headerArt, -8, headH / 2 - 20, boxW + 16, 40)
        elseif t.headShape then
            local hi = bd.headerInset or 1
            shapeAt(hi, hi, boxW - 2 * hi, headH - hi, t.headShape, t.band, { lcol[1], lcol[2], lcol[3], 0.8 },
                t.band2, -5)
        else
            T.Paint(tex(1, 1, boxW - 2, headH - 2), t.bandTex, t.band, t.band2)
        end
        local zoneC = (hdr.color == "accent") and t.accent or t.title
        local ty = math.floor((headH - headSize) / 2)
        local zone = L.THEME_PREVIEW_ZONE
        if hdr.align == "left" then
            local x = headPad
            if hdr.iconAtlas and atlas(hdr.iconAtlas, x, ty, 14, 14, "ARTWORK") then
                x = x + 19
            elseif hdr.icon and not hdr.iconAtlas then
                image(hdr.icon, x, ty, 14, t.accent)
                x = x + 19
            end
            local fs = text(zone, headSize, zoneC, x, ty, nil, nil, "head")
            if not t.noHeadCount then text("(3/40)", textSize, t.dim, x + math.ceil(fs:GetStringWidth()) + 6, ty + 1) end
        else
            local fs = text(t.noHeadCount and zone or (zone .. "  |cff9aa0a8(3/40)|r"), headSize, zoneC, headPad, ty,
                boxW - 2 * headPad, "CENTER", "head")
            local ix = math.max(headPad, math.floor((boxW - math.ceil(fs:GetStringWidth())) / 2) - 19)
            if hdr.iconAtlas then
                atlas(hdr.iconAtlas, ix, ty, 14, 14, "ARTWORK")
            elseif hdr.icon then
                image(hdr.icon, ix, ty, 14, t.accent)
            end
        end
        local lc = t.lineColor or t.accent
        if not t.headerArt and (t.headerLineAlpha or 0.45) > 0 then
            fill(1, hdr.lineTop and 0 or (headH - 1), boxW - 2, 1, lc, t.headerLineAlpha or 0.45, "BORDER")
        end
        region("head", 0, 0, boxW, headH)

        local y = headH + 8

        -- A section's name.
        local function section(name, count)
            local label = name
            if sec.upper or not sec.style then label = label:upper() end
            local secSize = lay.secDelta and math.max(9, size + lay.secDelta)
                or (sec.font == "head" and headSize) or (sec.font == "text" and textSize) or titleSize
            local secC = sec.color == "dim" and t.dim or t.accent
            if t.sectionArt then
                atlas(t.sectionArt, pad - 8, y + secSize / 2 - 15, w + 16, 30)
                atlas("ui-questtrackerbutton-secondary-collapse", pad + w - 16, y + secSize / 2 - 8, 16, 16, "ARTWORK")
            elseif t.sectionPlate and t.plateShape then
                shapeAt(pad, y - 3, w, secSize + 7, t.plateShape, t.sectionPlate,
                    { t.accent[1], t.accent[2], t.accent[3], 0.7 })
            elseif t.sectionPlate then
                fill(pad, y - 3, w, secSize + 7, t.sectionPlate)
            end
            local inset = t.sectionPlate and 6 or 0
            if sec.icon then
                local s = sec.iconSize or 12
                local i = tex(pad + inset, y + (secSize - s) / 2, s, s, "ARTWORK")
                i:SetTexture(sec.icon)
                i:SetVertexColor(t.accent[1], t.accent[2], t.accent[3], 1)
                if i.SetRotation then i:SetRotation(sec.rotate or 0) end
                inset = inset + s + 5
            end
            local justify = sec.align == "center" and "CENTER" or "LEFT"
            if sec.count == "brackets" then
                text(label .. " (" .. count .. ")", secSize, secC, pad + inset, y, w - inset, justify, "sec")
            else
                text(label, secSize, secC, pad + inset, y, w - inset, justify, "sec")
                if sec.count ~= "none" then text(tostring(count), textSize, t.dim, pad, y + 1, w - 6, "RIGHT") end
            end
            if not t.sectionArt and sec.rule ~= false then
                local style, rh = t.ruleStyle, t.ruleH or 1
                if style == "dots" then
                    for dx = 0, w - 4, 8 do fill(pad + dx, y + secSize + 3, 4, rh, t.rule, 1, "BORDER") end
                else
                    local line = fill(pad, y + secSize + 3, w, rh, t.rule, t.rule[4], "BORDER")
                    if style == "fade" then
                        line:SetColorTexture(1, 1, 1, 1)
                        T.Gradient(line, "HORIZONTAL", t.rule[1], t.rule[2], t.rule[3], 0.8, t.rule[1], t.rule[2],
                            t.rule[3], 0)
                    elseif style == "double" then
                        fill(pad, y + secSize + 1 - rh, w, rh, t.rule, t.rule[4], "BORDER")
                    end
                end
            end
            region("sec", pad, y - 3, w, secSize + 8)
            y = y + secSize + 6 + (lay.headGap or 1) + 2
        end

        local cardIn, cardTop, cardBottom = lay.cardIn or 4, lay.cardTop or 4, lay.cardBottom or 3
        local x = pad + cardIn
        local right = pad + w - cardIn

        -- A quest's title line with its mark; returns where the text starts.
        local function title(name, level, done)
            local tx = x
            local color = t.questTitle
            if done and not t.poi then color = t.done end
            if t.poi then
                atlas("UI-QuestPoi-QuestNumber", x - 5, y - 8, 30, 30, "BORDER")
                atlas(done and "UI-QuestIcon-TurnIn-Normal" or "Quest-In-Progress-Icon-yellow", x - 5, y - 8,
                    30, 30, "ARTWORK")
                tx = x + 24
            end
            if t.levelInTitle then
                if not t.noLevel then name = ("[%d] %s"):format(level, name) end
            elseif not t.poi and not t.noLevel then
                local c = done and t.done or { 1, 0.82, 0 }
                if t.chipShape then
                    shapeAt(x, y - 1, 18, titleSize + 3, t.chipShape, { c[1], c[2], c[3], 0.25 },
                        { c[1], c[2], c[3], 0.9 })
                elseif t.chipBox or not t.cardAll then
                    fill(x, y - 1, 18, titleSize + 2, c, t.chipBox and 0.22 or 0.16)
                end
                text(tostring(level), textSize, c, x, y + 1, 18, "CENTER")
                tx = x + 24
            end
            text(name, titleSize, color, tx, y, right - tx, nil, "title")
            region("quest", x - 2, y - 2, right - x + 4, titleSize + 4)
            y = y + titleSize + lineGap + 2
            return tx
        end

        -- An objective or a closing line under a title; returns where its text starts.
        local function line(str, color, tx, done, count, part)
            local ox = t.levelInTitle and not t.poi and (x + 2) or tx
            local mine = done == "obj" and t.doneMark
            if mine then
                if mine.tex then
                    local i = tex(ox + (8 - mine.size) / 2, y + (textSize - mine.size) / 2, mine.size, mine.size,
                        "ARTWORK")
                    i:SetTexture(mine.tex)
                    i:SetVertexColor(mine.color[1], mine.color[2], mine.color[3], 1)
                    if i.SetRotation then i:SetRotation(mine.rotate or 0) end
                end
            elseif done then
                atlas(t.checkAtlas or "Tracker-Check", ox, y - 1, 12, 12, "ARTWORK")
            elseif t.objDash then
                fill(ox + 2, y + textSize / 2, 5, 1.5, color, 1, "ARTWORK")
            elseif t.bullet and t.bullet.tex then
                local s = t.bullet.size or 8
                local i = tex(ox + (8 - s) / 2, y + (textSize - s) / 2, s, s, "ARTWORK")
                i:SetTexture(t.bullet.tex)
                local c = t.bullet.color or t.accent
                i:SetVertexColor(c[1], c[2], c[3], 1)
                if i.SetRotation then i:SetRotation(t.bullet.rotate or 0) end
                if s < 1 then i:Hide() end
            else
                fill(ox + 2, y + textSize / 2 - 2, 4, 4, t.accent, 1, "ARTWORK")
            end
            local fs = text(str, textSize, color, ox + 11, y, right - ox - 11, nil, "text")
            if done == "obj" and t.doneStrike then
                fill(ox + 11, y + textSize / 2, math.min(right - ox - 11, fs:GetStringWidth()), 1, color, 0.75,
                    "OVERLAY")
            end
            if count then text(count, textSize, t.objective or t.text, ox, y, right - ox, "RIGHT", "text") end
            region(part or "obj", ox - 2, y - 2, right - ox + 4, textSize + 4)
            y = y + textSize + lineGap + 2
            return ox + 11
        end

        -- Where to go, as the location settings write it (a sample).
        local function place()
            local o, parts = t.loc, {}
            if o.zone then parts[#parts + 1] = L.THEME_PREVIEW_ZONE end
            if o.coords then parts[#parts + 1] = "52, 28" end
            if o.dist then parts[#parts + 1] = L.QT_LOC_YARDS:format(340) end
            return table.concat(parts, "  ")
        end
        local function placeLine(tx)
            text(place(), textSize, t.loc.color, tx + 11, y, right - tx - 11, nil, "text")
            region("loc", tx, y - 1, right - tx, textSize + 2)
            y = y + textSize + lineGap + 2
        end

        local function objective(str, tx, frac)
            local count
            if t.countRight then
                local name, n = str:match("^(.-):%s*(%d+%s*/%s*%d+)$")
                if name then str, count = name, n end
            end
            local ox = line(str, t.objective or t.text, tx, false, count)
            local bar = t.bar or {}
            if bar.style == "none" then return end
            local bh, bw = bar.h or 3, right - ox
            if bar.shape then
                local function paint(width, color, alpha, color2, layer)
                    nBar = nBar + 1
                    bars[nBar] = bars[nBar] or { n = 0 }
                    ns.Shapes.PaintBar(bars[nBar], body, ox, y, width, bh, bar.shape, color, alpha, color2, layer, 0)
                end
                paint(bw, t.barBg, t.barBg[4], nil, "BORDER")
                paint(bw * frac, bar.fill or t.accent, 0.95, bar.grad, "ARTWORK")
            elseif bar.style == "segments" then
                local n, gap = 8, 2
                local sw, filled = (bw - gap * (n - 1)) / n, math.floor(n * frac + 0.5)
                for k = 1, n do
                    fill(ox + (k - 1) * (sw + gap), y, sw, bh, k <= filled and (bar.fill or t.accent) or t.barBg,
                        k <= filled and 0.95 or t.barBg[4], "BORDER")
                end
            else
                local track = tex(ox, y, bw, bh, "BORDER")
                local done = tex(ox, y, bw * frac, bh, "ARTWORK")
                T.StyleBar(track, done, nil, bar, t.accent, t.barBg)
            end
            region("bar", ox - 2, y - 3, bw + 4, bh + 6)
            y = y + bh + 4
        end

        local function quest(name, level, done, body2)
            local top = y
            y = y + cardTop
            local tx = title(name, level, done)
            body2(tx)
            y = y + cardBottom
            card(pad, top, w, y - top, t.card, done and t.done or nil, done and { 0.25, 0.9, 0.4 } or { 1, 0.82, 0 })
            region("card", pad, top, w, y - top)
            y = y + math.max(4, lay.questGap or 5)
        end

        -- (the quest mark: the player's own look may take level or icon away)
        section(L.THEME_PREVIEW_SEC or "Quests here", 2)
        quest(L.THEME_PREVIEW_Q1, 12, false, function(tx)
            if not t.noQuestZone then
                text(L.QT_QUEST_IN:format(L.THEME_PREVIEW_ZONE), textSize, t.dim, tx, y, right - tx, nil, "text")
                region("quest", tx, y - 1, right - tx, textSize + 2)
                y = y + textSize + lineGap + 2
            end
            if t.loc and t.loc.all then placeLine(tx) end
            objective(L.THEME_PREVIEW_OBJ, tx, 0.375)
            if not t.hideDone then line(L.LOOK_SAMPLE_DONE, t.doneText or t.dim, tx, "obj") end
        end)
        quest(L.THEME_PREVIEW_Q2, 10, true, function(tx)
            if t.poi then
                text(L.QT_COMPLETE .. (t.noTurnIn and "" or "  |cff8f949eMarshal Dughan|r"), textSize, t.dim, tx + 8, y,
                    right - tx - 8, nil, "text")
                region("obj", tx, y - 2, right - tx, textSize + 4)
                y = y + textSize + lineGap + 2
            else
                local tail = ""
                if t.loc and t.loc.after then
                    local c = t.loc.color
                    tail = ("  |cff%02x%02x%02x%s|r"):format(c[1] * 255, c[2] * 255, c[3] * 255, place())
                end
                line(L.QT_COMPLETE .. (t.noTurnIn and "" or "  |cff8f949eMarshal Dughan|r") .. tail, t.done, tx, true)
            end
            if t.loc and not (t.loc.after and not t.poi) then placeLine(tx) end
        end)
        y = y + (lay.sectionGap or 4)
        section(L.LOOK_SAMPLE_SEC, 1)
        quest(L.LOOK_SAMPLE_Q3, 15, false, function(tx)
            objective(L.LOOK_SAMPLE_OBJ, tx, 0.75)
            line(L.LOOK_SAMPLE_HINT, t.info, tx)
        end)

        -- The chosen part framed (the first place it shows).
        local chosen, framed = selected(), false
        for i = 1, nHit do
            local b = hits[i]
            local on = not framed and b.element == chosen
            framed = framed or on
            for _, e in ipairs(b.edges) do e:SetShown(on) end
        end
    end
end

local codeWin

local function codeWindow()
    if codeWin then return codeWin end
    local f = CreateFrame("Frame", "QuestTrackerProLookCodeFrame", UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(460, 240)
    f:SetPoint("CENTER", 0, 60)
    f:SetFrameStrata("FULLSCREEN")
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:Hide()
    tinsert(UISpecialFrames, "QuestTrackerProLookCodeFrame")
    if MonraScale then MonraScale.Register(f, { fit = true }) end
    if ns.PadWindow then ns.PadWindow(f) end

    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.title:SetPoint("TOP", 0, -5)
    f.hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.hint:SetPoint("TOPLEFT", 14, -32)
    f.hint:SetWidth(432)
    f.hint:SetJustifyH("LEFT")

    local sf = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 14, -68)
    sf:SetPoint("BOTTOMRIGHT", -34, 62)
    if T.SkinScrollBar and sf.ScrollBar then T.SkinScrollBar(sf.ScrollBar) end
    local edit = CreateFrame("EditBox", nil, sf)
    edit:SetMultiLine(true)
    edit:SetAutoFocus(false)
    edit:SetFontObject("ChatFontNormal")
    edit:SetSize(406, 120)
    edit:SetMaxLetters(Looks.CODE_MAX * 2)
    edit:SetScript("OnEscapePressed", function() f:Hide() end)
    sf:SetScrollChild(edit)
    -- (a click anywhere in the box writes into it, not only on a line that already has text)
    sf:EnableMouse(true)
    sf:SetScript("OnMouseDown", function() edit:SetFocus() end)
    f.edit = edit

    f.layout = ns.MakeCheck(f, 10, 0, L.LOOK_IMPORT_LAYOUT, function() end)
    f.layout:ClearAllPoints()
    f.layout:SetPoint("BOTTOMLEFT", 10, 34)

    f.error = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.error:SetPoint("BOTTOMLEFT", 14, 18)
    f.error:SetTextColor(1, 0.45, 0.35)
    f.ok = ns.MakeButton(f, L.LOOK_IMPORT_DO, 120)
    f.ok:SetPoint("BOTTOMRIGHT", -12, 12)

    if T.RegisterDialog then T.RegisterDialog(f, { close = f.CloseButton, inset = f.Inset }) end
    codeWin = f
    return f
end

local function showShare(look)
    local f = codeWindow()
    -- (broken into lines so the box shows it all; a pasted code may have any white space in it)
    local s = settings()
    local C = ns.TrackerShare and ns.TrackerShare.C
    local layout = { order = C and C.sectionOrder and C.sectionOrder(), hidden = s.sectionHidden,
        width = s.width, height = s.maxHeight }
    local code = Looks.Encode(look.name, look.v, layout):gsub(("."):rep(56), "%0\n")
    f.title:SetText(L.LOOK_SHARE_TITLE:format(look.name))
    f.hint:SetText(L.LOOK_SHARE_HINT)
    f.error:SetText("")
    f.ok:Hide()
    f.layout:Hide()
    -- (the code stays whole: typing over it is put back)
    f.edit:SetScript("OnTextChanged", function(self, byUser)
        if byUser then
            self:SetText(code)
            self:HighlightText()
        end
    end)
    f.edit:SetText(code)
    f:Show()
    f.edit:SetFocus()
    f.edit:HighlightText()
end

local IMPORT_ERRORS = { empty = "LOOK_ERR_EMPTY", format = "LOOK_ERR_FORMAT", version = "LOOK_ERR_VERSION",
    damaged = "LOOK_ERR_DAMAGED" }

-- Adds the look of a pasted code; returns its id, else nil and the message to show.
-- withLayout: also take the sharer's section order, hidden sections and tracker size, if the code has them.
function Looks.Import(code, withLayout)
    local name, values, layout = Looks.Decode(code)
    if not name then return nil, L[IMPORT_ERRORS[values] or "LOOK_ERR_FORMAT"] end
    local id = Looks.Add(name, values)
    if not id then return nil, L.LOOK_ERR_FULL:format(Looks.MAX) end
    if withLayout and layout then
        local s = settings()
        if layout.order and #layout.order > 0 then s.sectionOrder = layout.order end
        if layout.hidden then
            -- (in place: the Settings panel's checkboxes hold on to this table)
            s.sectionHidden = s.sectionHidden or {}
            wipe(s.sectionHidden)
            for key in pairs(layout.hidden) do s.sectionHidden[key] = true end
        end
        if layout.width then s.width = math.max(220, math.min(700, layout.width)) end
        if layout.height then s.maxHeight = layout.height end
    end
    return id
end

local function showImport(onDone)
    local f = codeWindow()
    f.title:SetText(L.LOOK_IMPORT_TITLE)
    f.hint:SetText(L.LOOK_IMPORT_HINT)
    f.error:SetText("")
    f.edit:SetScript("OnTextChanged", function() f.error:SetText("") end)
    f.edit:SetText("")
    f.ok:Show()
    f.layout:Show()
    f.layout:SetChecked(false)
    f.ok:SetScript("OnClick", function()
        local id, why = Looks.Import(f.edit:GetText(), f.layout:GetChecked() and true or false)
        if not id then
            f.error:SetText(why)
            return
        end
        f:Hide()
        onDone(id)
    end)
    f:Show()
    f.edit:SetFocus()
end

---------------------------------------------------------------------------
---------------------------------------------------------------------------
-- The editor
---------------------------------------------------------------------------

-- textSizeHere: the tracker's text size is set in the editor's Layout part (the page has no row of its own).
function T.BuildOptions(pg, y, pageW, onApply, textSizeHere)
    pg:HookScript("OnHide", T.CloseMenu)

    -- A wide page has the sample on the left and the chosen part's settings on the right.
    local wide = pageW >= 700
    local fullW = pageW - 24
    local updaters = {}
    local element = "window"
    local hoverThemeId, previewBox, updatePreview, saidFull
    local snapshot                       -- a built-in look's values, read once per refresh

    -- While a slider is dragged the tracker is re-skinned at most ten times a second, not on every step.
    local pending
    local function applyNow()
        pending = false
        if onApply then onApply() end
    end
    local function apply()
        if not (UI.dragging and C_Timer and C_Timer.After) then return applyNow() end
        if pending then return end
        pending = true
        C_Timer.After(0.1, applyNow)
    end
    local function use(id)
        settings().theme = id
        hoverThemeId = nil
        apply()
    end
    local function redraw()
        T.CloseMenu()
        for _, fn in ipairs(updaters) do fn() end
    end

    local function snap()
        if not snapshot then snapshot = Looks.Snapshot(T.Resolve()) end
        return snapshot
    end
    local function value(key)
        local own = current()
        if own then return Looks.Value(own.id, key) end
        return snap()[key]
    end
    -- The player's own look in use; a built-in one is copied first. nil with no room for another.
    local function ensureOwn()
        local own = current()
        if own then return own.id end
        local from = T.ThemeLabel(settings().theme or "auto"):gsub("%s*%(.*%)", "")
        local id = Looks.Add(L.LOOK_COPY_NAME:format(from), snap())
        if not id then
            local now = GetTime and GetTime() or 0
            if not saidFull or now - saidFull > 3 then ns.say(L.LOOK_ERR_FULL:format(Looks.MAX)) end
            saidFull = now
            return nil
        end
        settings().theme = id
        return id
    end
    local function same(a, b)
        if type(a) ~= "table" then return a == b end
        for i = 1, 4 do
            if math.abs((a[i] or 1) - (b[i] or 1)) > 0.004 then return false end
        end
        return true
    end
    local function set(key, v)
        if not current() and same(snap()[key], v) then return end
        local id = ensureOwn()
        if not (id and Looks.Set(id, key, v)) then
            -- (not taken: the control goes back to what the look says)
            if pg.refreshTheme then pg.refreshTheme() end
            return
        end
        -- (a shape shows only on a style that draws one: picking a shape switches to it)
        if v ~= "auto" and key == "cardshape" then
            local c = Looks.Value(id, "card")
            if c ~= "box" and c ~= "round" then Looks.Set(id, "card", "box") end
        elseif v ~= "auto" and key == "hbshape" then
            Looks.Set(id, "head", "band")
        elseif v ~= "auto" and key == "plshape" then
            Looks.Set(id, "sec", "plate")
        elseif v ~= "auto" and key == "chipshape" then
            local m = Looks.Value(id, "mark")
            if m ~= "number" and m ~= "box" then Looks.Set(id, "mark", "box") end
        elseif v ~= "auto" and key == "barshape" then
            local b = Looks.Value(id, "bar")
            if b == "none" or b == "segments" then Looks.Set(id, "bar", "flat") end
        end
        apply()
    end

    -- The colour picker and the name box leave the window clickable: each keeps the look it was opened for.
    local pickerFor, nameBox
    local function closePicker()
        if pickerFor and ColorPickerFrame then ColorPickerFrame:Hide() end
        pickerFor = nil
    end
    pg:HookScript("OnHide", closePicker)

    ---------------------------------------------------------------- the looks: the built-in ones, the player's own
    local TOP = y - 4
    local cardW, gap = 76, 4
    local cards = {}
    for i, entry in ipairs(T.LIST) do
        local card = CreateFrame("Button", nil, pg)
        card.themeId = entry.id
        card:SetSize(cardW, 26)
        card:SetPoint("TOPLEFT", 12 + (i - 1) * (cardW + gap), TOP)
        UI.Box(card, UI.field)
        card.dot = card:CreateTexture(nil, "ARTWORK")
        card.dot:SetSize(8, 8)
        card.dot:SetPoint("LEFT", 8, 0)
        card.label = UI.Text(card, T.CardLabel(entry.id))
        card.label:SetPoint("LEFT", card.dot, "RIGHT", 6, 0)
        card.label:SetPoint("RIGHT", -4, 0)
        card.label:SetJustifyH("LEFT")
        card.label:SetWordWrap(false)
        local hl = card:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.08)
        card:SetScript("OnEnter", function(self)
            hoverThemeId = self.themeId
            if updatePreview then updatePreview() end
        end)
        card:SetScript("OnLeave", function()
            if hoverThemeId then
                hoverThemeId = nil
                if updatePreview then updatePreview() end
            end
        end)
        card:SetScript("OnClick", function(self)
            if self.themeId ~= "monra" then return use(self.themeId) end
            -- the Monra card: the theme of Monra Addons, or one of the shared ones for the tracker alone
            local items = { { id = "monra", label = L.THEME_MONRA_SAME } }
            for _, shared in ipairs(T.SHARED) do items[#items + 1] = { id = shared.id, label = shared.label } end
            T.OpenMenu(self, items, settings().theme, use, UI)
        end)
        cards[i] = card
    end

    local function paintCardLook(card, pt, chosen)
        card:paint(chosen and { 0.23, 0.20, 0.12, 1 } or UI.field, chosen and UI.accent or nil)
        card.dot:SetColorTexture(pt.accent[1], pt.accent[2], pt.accent[3], 1)
        card.label:SetTextColor(chosen and UI.accent[1] or UI.text[1], chosen and UI.accent[2] or UI.text[2],
            chosen and UI.accent[3] or UI.text[3])
    end

    -- Wide: built-ins, own looks, new and import on one line. Narrow: own looks under the built-ins.
    local mineX = wide and (12 + #T.LIST * (cardW + gap) + 8) or 12
    local row = wide and 0 or 1
    -- wide: what is left of the line before "new" and "import", which stand at its right end
    local mineWide = math.max(100, math.min(190, 12 + fullW - 110 - gap - 140 - gap - mineX))
    local mine = UI.Button(pg, "", wide and mineWide or 180, 26)
    mine:SetPoint("TOPLEFT", mineX, TOP - row * 30)
    UI.Arrow(mine)
    mine:SetScript("OnClick", function(self)
        local items = {}
        local function remove(id)
            Looks.Remove(id)
            if settings().theme == id then use("auto") else apply() end
            redraw()
        end
        for _, look in ipairs(Looks.List()) do
            items[#items + 1] = { id = look.id, label = look.name, onDelete = remove }
        end
        if #items == 0 then return end
        T.OpenMenu(self, items, settings().theme, use, UI)
    end)
    updaters[#updaters + 1] = function()
        local own, n = current(), #Looks.List()
        mine:SetText(own and own.name or (n == 0 and L.LOOK_MINE_NONE or L.LOOK_MINE_PICK:format(n)))
        mine:SetEnabled(n > 0)
        mine.tone = own and UI.accent or nil
        mine:repaint()
    end

    local function newLook()
        local own = current()
        local from = own and own.name or T.ThemeLabel(settings().theme or "auto"):gsub("%s*%(.*%)", "")
        local id = Looks.Add(L.LOOK_COPY_NAME:format(from), own and own.v or snap())
        if id then use(id) else ns.say(L.LOOK_ERR_FULL:format(Looks.MAX)) end
    end
    local import = UI.Button(pg, L.LOOK_IMPORT, wide and 110 or 130, 26)
    if wide then
        import:SetPoint("TOPRIGHT", pg, "TOPLEFT", 12 + fullW, TOP)
    else
        import:SetPoint("TOPLEFT", 12, TOP - 2 * 30)
    end
    import:SetScript("OnClick", function() showImport(use) end)
    local make = UI.Button(pg, L.LOOK_NEW, wide and 140 or 180, 26)
    if wide then
        make:SetPoint("RIGHT", import, "LEFT", -gap, 0)
    else
        make:SetPoint("LEFT", import, "RIGHT", gap, 0)
    end
    make:SetScript("OnClick", newLook)

    ---------------------------------------------------------------- the look in use: name, share, delete / reset
    local second = TOP - (wide and 1 or 3) * 32
    -- (narrow: share and delete go under the name)
    local third = wide and second or second - 28
    local nameLbl = UI.Text(pg, L.LOOK_NAME, UI.dim)
    nameLbl:SetPoint("TOPLEFT", 12, second - 6)
    local name = CreateFrame("EditBox", nil, pg)
    name.monraField = true -- the pad keyboard may fill it
    name:SetSize(210, 22)
    name:SetPoint("TOPLEFT", 66, second)
    UI.Box(name, UI.sunken, UI.line)
    name:SetFontObject("GameFontHighlightSmall")
    name:SetTextInsets(7, 7, 0, 0)
    name:SetAutoFocus(false)
    name:SetMaxLetters(Looks.NAME_MAX)
    nameBox = name
    local function rename()
        local look = name.lookId and Looks.Get(name.lookId)
        if look and name:GetText() ~= look.name then
            Looks.Rename(look.id, name:GetText())
            apply()
        end
    end
    name:SetScript("OnEnterPressed", function(self)
        rename()
        self:ClearFocus()
    end)
    name:SetScript("OnEditFocusLost", rename)
    name:SetScript("OnEscapePressed", function(self)
        local look = self.lookId and Looks.Get(self.lookId)
        self:SetText(look and look.name or "")
        self:ClearFocus()
    end)

    local share = UI.Button(pg, L.LOOK_SHARE, 110, 22)
    share:SetPoint("TOPLEFT", wide and 282 or 12, third)
    share:SetScript("OnClick", function()
        local own = current()
        if own then showShare(own) end
    end)
    local armed
    local delete = UI.Button(pg, L.LOOK_DELETE, 120, 22)
    delete:SetPoint("LEFT", share, "RIGHT", gap, 0)
    delete:SetScript("OnClick", function(self)
        local own = current()
        if not own then return end
        -- Deleting a look cannot be taken back: a second click confirms it.
        if armed ~= own.id then
            armed = own.id
            self:SetText(L.LOOK_DELETE_SURE)
            return
        end
        armed = nil
        Looks.Remove(own.id)
        use("auto")
    end)
    local reset = UI.Button(pg, L.THEME_RESET, 160, 22)
    reset:SetPoint("TOPLEFT", 12, second)
    reset:SetScript("OnClick", function() T.ResetOverrides() end)
    local note = UI.Text(pg, L.LOOK_COPY_NOTE, UI.dim)
    note:SetPoint("LEFT", reset, "RIGHT", 10, 0)
    note:SetWidth(fullW - 170)
    note:SetJustifyH("LEFT")

    -- Another look is on: a name still being typed goes to the look it was typed for, and its picker closes.
    updaters[#updaters + 1] = function()
        snapshot = nil
        local own = current()
        local id = own and own.id
        if nameBox.lookId and nameBox.lookId ~= id then
            local typed = nameBox:HasFocus() and nameBox:GetText()
            local was = nameBox.lookId
            nameBox.lookId = nil
            if typed then Looks.Rename(was, typed) end
            nameBox:ClearFocus()
        end
        if pickerFor and pickerFor ~= (id or "new") then closePicker() end
        share:SetShown(own ~= nil)
        delete:SetShown(own ~= nil)
        reset:SetShown(own == nil)
        note:SetShown(own == nil)
        nameLbl:SetShown(own ~= nil)
        name:SetShown(own ~= nil)
        if own and not name:HasFocus() then
            name.lookId = own.id
            name:SetText(own.name)
            name:SetCursorPosition(0)
        end
        armed = nil
        delete:SetText(L.LOOK_DELETE)
    end

    y = third - 30
    local divider = pg:CreateTexture(nil, "ARTWORK")
    divider:SetPoint("TOPLEFT", 12, y)
    divider:SetSize(fullW, 1)
    divider:SetColorTexture(UI.line[1], UI.line[2], UI.line[3], 1)
    y = y - 8
    local top = y

    ---------------------------------------------------------------- the parts: a list at the left (narrow: a grid)
    local RAIL, STAGE_W, STAGE_H = 128, 386, 500
    local chips = {}
    local function pick(key)
        element = key
        redraw()
    end
    local function chip(key, w)
        local b = UI.Button(pg, L["LOOK_E_" .. key:upper()], w, 24)
        b.lookGroup = key
        b:SetScript("OnClick", function() pick(key) end)
        chips[key] = b
        return b
    end
    if wide then
        local ly = top
        for _, group in ipairs(NAV) do
            local head = UI.Text(pg, L["LOOK_NAV_" .. group[1]], UI.faint)
            head:SetPoint("TOPLEFT", 18, ly - 6)
            ly = ly - 24
            for _, key in ipairs(group[2]) do
                local b = chip(key, RAIL)
                b.quiet = true
                b.label:SetJustifyH("LEFT")
                b.label:SetPoint("LEFT", 10, 0)
                b:SetPoint("TOPLEFT", 12, ly)
                b.repaint()
                ly = ly - 26
            end
            ly = ly - 6
        end
    else
        local perRow = 4
        local chipW = math.floor((math.min(380, fullW) - (perRow - 1) * 4) / perRow)
        for i, key in ipairs(ELEMENTS) do
            chip(key, chipW):SetPoint("TOPLEFT", 12 + ((i - 1) % perRow) * (chipW + 4),
                y - math.floor((i - 1) / perRow) * 28)
        end
        y = y - math.ceil(#ELEMENTS / perRow) * 28 - 4
    end

    ---------------------------------------------------------------- the sample, on a patch of the world
    local stageW = wide and STAGE_W or math.min(380, fullW)
    local stageH = wide and STAGE_H or 420
    local stage = CreateFrame("Frame", nil, pg)
    stage:SetSize(stageW, stageH)
    stage:SetPoint("TOPLEFT", wide and (12 + RAIL + 8) or 12, y)
    -- (sky over land: the tracker floats over the game, so it is judged over light and dark alike)
    local bands = { { 0, 0.55, { 0.30, 0.43, 0.55 }, { 0.47, 0.55, 0.47 } },
        { 0.55, 1, { 0.47, 0.55, 0.47 }, { 0.16, 0.18, 0.12 } } }
    for _, b in ipairs(bands) do
        local t = stage:CreateTexture(nil, "BACKGROUND", nil, -7)
        t:SetPoint("TOPLEFT", 0, -b[1] * stageH)
        t:SetSize(stageW, (b[2] - b[1]) * stageH)
        t:SetColorTexture(1, 1, 1, 1)
        T.Gradient(t, "VERTICAL", b[4][1], b[4][2], b[4][3], 1, b[3][1], b[3][2], b[3][3], 1)
    end
    local pvW, pvH = stageW - 36, stageH - 44
    previewBox = CreateFrame("Frame", nil, stage, BackdropTemplateMixin and "BackdropTemplate" or nil)
    previewBox:SetSize(pvW, pvH)
    previewBox:SetPoint("TOP", 0, -10)
    pg.previewBox = previewBox
    pg.themeCards = cards
    local pill = CreateFrame("Frame", nil, stage)
    pill:SetSize(stageW - 24, 20)
    pill:SetPoint("BOTTOM", 0, 8)
    UI.Box(pill, { 0, 0, 0, 0.6 })
    local pvCaption = UI.Text(pill, "")
    pvCaption:SetPoint("CENTER")
    pvCaption:SetWidth(stageW - 32)
    pvCaption:SetWordWrap(false)
    updatePreview = newPreview(previewBox, pvW, function()
        if hoverThemeId then
            pvCaption:SetText(L.THEME_PREVIEW_FMT:format(T.ThemeLabel(hoverThemeId)))
            return T.Resolve(hoverThemeId, true)
        end
        pvCaption:SetText(L.LOOK_CLICK_HINT)
        return T.Resolve()
    end, function() return element end, pick)
    local leftBottom = y - stageH - 6

    ---------------------------------------------------------------- the chosen part's settings
    local colX = wide and (12 + RAIL + 8 + STAGE_W + 8) or 12
    local colW = wide and (12 + fullW - colX) or math.min(380, fullW)
    local colTop = wide and top or leftBottom
    local side = CreateFrame("Frame", nil, pg)
    side:SetPoint("TOPLEFT", colX, colTop)
    side:SetSize(colW, wide and STAGE_H or 40)
    UI.Box(side, UI.panel)
    local partTitle = UI.Text(side, "", UI.text, "GameFontNormalLarge")
    partTitle:SetPoint("TOPLEFT", 12, -10)
    partTitle:SetTextColor(UI.text[1], UI.text[2], UI.text[3])

    -- Wide: the settings scroll inside their column. Narrow: they run down the page.
    local host, scroll = side, nil
    local cw = colW - (wide and 34 or 24)
    if wide then
        scroll, host = UI.Scroll(side)
        scroll:SetPoint("TOPLEFT", 12, -38)
        scroll:SetPoint("BOTTOMRIGHT", -22, 8)
        host:SetWidth(cw)
    end

    local LABEL_W = 116
    local CTRL_W = cw - LABEL_W - 6

    local function label(parent, ly, str, w)
        local fs = UI.Text(parent, str, UI.dim)
        fs:SetPoint("TOPLEFT", 0, ly - 5)
        fs:SetWidth(w or LABEL_W)
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
        return fs
    end

    local function choiceLabel(f, c)
        if c:match("^%d+$") then return c end
        return L[("LOOK_C_%s_%s"):format(f.as or f.key, c):upper()]
    end

    -- A bar of choices takes the room its longest name needs: beside the label, under it, or not at all.
    local function segmentFit(items)
        local longest = 0
        for _, item in ipairs(items) do longest = math.max(longest, #item.label) end
        local need = #items * (longest * 6 + 8) + 4
        if need <= CTRL_W then return "beside" end
        if need <= cw then return "under" end
    end

    -- A button that opens the list of choices.
    local function selector(parent, caption, getItems, getId, getLabel, onPick, list)
        label(parent, 0, caption)
        local btn = UI.Button(parent, "", CTRL_W, 22)
        btn:SetPoint("TOPLEFT", LABEL_W + 6, 0)
        btn:SetScript("OnClick", function(self)
            T.OpenMenu(self, getItems(), getId(), onPick, UI)
        end)
        UI.Arrow(btn)
        list[#list + 1] = function() btn:SetText(getLabel(getId())) end
        return 28
    end

    -- One small button per choice, with the shape drawn on it.
    local function pictures(parent, f, caption, list)
        local n = #f.choices
        local beside = n * 30 <= CTRL_W
        local left, at = beside and (LABEL_W + 6) or 0, beside and 0 or -20
        local room = beside and CTRL_W or cw
        local bw = math.min(34, math.floor(room / n) - 3)
        label(parent, 0, caption, not beside and cw or nil)
        local buttons = {}
        for i, c in ipairs(f.choices) do
            local b = CreateFrame("Button", nil, parent)
            b:SetSize(bw, 24)
            b:SetPoint("TOPLEFT", left + (i - 1) * (bw + 3), at)
            UI.Box(b, UI.sunken)
            local hl = b:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetColorTexture(1, 1, 1, 0.12)
            local ink = { 0.82, 0.84, 0.90, 1 }
            if c == "auto" then
                local fs = UI.Text(b, "A")
                fs:SetPoint("CENTER")
            elseif f.key == "itemshape" then
                local pic = b:CreateTexture(nil, "ARTWORK")
                pic:SetPoint("CENTER")
                pic:SetSize(16, 16)
                pic:SetTexture("Interface\\AddOns\\QuestTrackerPro\\Media\\Mask" .. c:sub(1, 1):upper() .. c:sub(2))
            elseif f.key == "barshape" then
                ns.Shapes.PaintBar({ n = 0 }, b, 3, 8, bw - 6, 8, c, ink, 1, nil, "ARTWORK", 0)
            else
                ns.Shapes.Paint({ n = 0 }, b, 4, 4, bw - 8, 16, {
                    shape = f.as == "cardcorners" and "round" or c,
                    corners = f.as == "cardcorners" and c or "all",
                    size = 6, fill = ink, layer = "ARTWORK", sub = 0 })
            end
            b:SetScript("OnClick", function() set(f.key, c) end)
            b:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:SetText(choiceLabel(f, c))
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", ns.HideTooltip)
            buttons[c] = b
        end
        list[#list + 1] = function()
            local now = value(f.key) or f.def
            for c, b in pairs(buttons) do
                b:paint(c == now and { 0.36, 0.29, 0.10, 1 } or UI.sunken, c == now and UI.accent or nil)
            end
        end
        return beside and 30 or 50
    end

    -- A slider over a list of choices in order.
    local function steps(parent, f, caption, list)
        label(parent, 0, caption)
        local sl = UI.Slider(parent, CTRL_W, 1, #f.choices, 1, function(i) return f.choices[i] end,
            function(i) set(f.key, f.choices[i]) end)
        sl:SetPoint("TOPLEFT", LABEL_W + 6, -2)
        list[#list + 1] = function()
            local now = value(f.key) or f.def
            for i, c in ipairs(f.choices) do
                if c == now then sl:Set(i) end
            end
        end
        return 28
    end

    -- Colours one click away; the big square opens the game's picker for any other.
    local PRESETS = { { 0.95, 0.95, 0.95 }, { 0.95, 0.76, 0.25 }, { 0.35, 0.68, 0.96 }, { 0.37, 0.77, 0.42 },
        { 0.90, 0.33, 0.30 }, { 0.70, 0.52, 0.95 }, { 0.06, 0.07, 0.10 } }

    local function colorRow(parent, f, caption, list)
        label(parent, 0, caption)
        local sw = UI.Swatch(parent, 34, 20)
        sw:SetPoint("TOPLEFT", LABEL_W + 6, -1)
        sw:HookScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(L.LOOK_PICK_COLOR)
            GameTooltip:Show()
        end)
        sw:HookScript("OnLeave", ns.HideTooltip)
        sw:SetScript("OnClick", function()
            local c = value(f.key)
            if not c then return end
            local own = current()
            local id = own and own.id
            pickerFor = id or "new"
            T.OpenColorPicker(c[1], c[2], c[3], function(r, g, b)
                if not id then
                    -- (the picker reports the colour it opens with: no copy for that)
                    if same(c, { r, g, b, c[4] }) then return end
                    id = ensureOwn()
                    if not id then return end
                    pickerFor = id
                end
                local now = Looks.Value(id, f.key)
                if now and Looks.Set(id, f.key, { r, g, b, now[4] }) then apply() end
            end, function()
                if id and Looks.Set(id, f.key, c) then apply() end
            end)
        end)
        local dot = math.min(18, math.floor((CTRL_W - 40) / #PRESETS) - 2)
        for i, p in ipairs(PRESETS) do
            local b = UI.Swatch(parent, dot, dot)
            b:SetPoint("TOPLEFT", LABEL_W + 46 + (i - 1) * (dot + 2), -2)
            b.tex:SetColorTexture(p[1], p[2], p[3], 1)
            b:SetScript("OnClick", function()
                local c = value(f.key)
                if c then set(f.key, { p[1], p[2], p[3], c[4] }) end
            end)
        end
        local alpha
        if f.alpha then
            alpha = UI.Slider(parent, CTRL_W, 0, 1, 0.05, function(v) return ("%d%%"):format(math.floor(v * 100 + 0.5)) end,
                function(v)
                    local c = value(f.key)
                    if c then set(f.key, { c[1], c[2], c[3], v }) end
                end)
            alpha:SetPoint("TOPLEFT", LABEL_W + 6, -24)
            local lbl = UI.Text(parent, L.LOOK_OPACITY, UI.faint)
            lbl:SetPoint("TOPRIGHT", parent, "TOPLEFT", LABEL_W, -28)
        end
        list[#list + 1] = function()
            local c = value(f.key)
            if not c then return end
            sw.tex:SetColorTexture(c[1], c[2], c[3], 1)
            if alpha then alpha:Set(c[4]) end
        end
        return f.alpha and 48 or 28
    end

    -- Builds one field's row; returns its height.
    local function fieldRow(parent, f, list)
        local caption = L["LOOK_F_" .. (f.as or f.key):upper()]
        if PICTURES[f.key] then
            return pictures(parent, f, caption, list)
        elseif f.as == "cardsize" then
            return steps(parent, f, caption, list)
        elseif f.kind == "color" then
            return colorRow(parent, f, caption, list)
        elseif f.kind == "choice" then
            local items = {}
            for _, c in ipairs(f.choices) do items[#items + 1] = { id = c, label = choiceLabel(f, c) } end
            local fit = segmentFit(items)
            if not fit then
                return selector(parent, caption, function() return items end, function() return value(f.key) end,
                    function(c) return choiceLabel(f, c) end, function(c) set(f.key, c) end, list)
            end
            local under = fit == "under"
            label(parent, 0, caption, under and cw or nil)
            local seg = UI.Segmented(parent, under and cw or CTRL_W, items, function(c) set(f.key, c) end)
            seg:SetPoint("TOPLEFT", under and 0 or (LABEL_W + 6), under and -20 or 0)
            list[#list + 1] = function() seg:Set(value(f.key)) end
            return under and 48 or 28
        elseif f.kind == "font" then
            return selector(parent, caption, function() return T.FontChoices() end,
                function() return value(f.key) end, function(id) return T.FontLabel(id) end,
                function(id) set(f.key, id) end, list)
        elseif f.kind == "media" then
            return selector(parent, caption, function() return T.MediaChoices(f.media) end,
                function() return value(f.key) end, function(id) return T.MediaLabel(f.media, id) end,
                function(id) set(f.key, id) end, list)
        elseif f.kind == "num" then
            label(parent, 0, caption)
            local sl = UI.Slider(parent, CTRL_W, f.min, f.max, f.step or 1, nil, function(v) set(f.key, v) end)
            sl:SetPoint("TOPLEFT", LABEL_W + 6, -2)
            list[#list + 1] = function()
                local v = value(f.key)
                if v ~= nil then sl:Set(v) end
            end
            return 28
        end
        label(parent, 0, caption, cw - 40)
        local sw = UI.Switch(parent, function(self) set(f.key, self:GetChecked() and true or false) end)
        sw:SetPoint("TOPRIGHT", parent, "TOPLEFT", cw, -3)
        list[#list + 1] = function() sw:SetChecked(value(f.key) and true or false) end
        return 26
    end

    -- Window opacity and "full on mouse-over" belong to the player, whichever look is on.
    local function playerRows(parent, list)
        local lbl = label(parent, 0, "", cw)
        local function alphaNow()
            local a = settings().themeWindowAlpha
            return type(a) == "number" and a or 1
        end
        local sl = UI.Slider(parent, cw, 0.1, 1, 0.05, function(v) return ("%d%%"):format(math.floor(v * 100 + 0.5)) end,
            function(v)
                v = math.floor(v * 20 + 0.5) / 20
                settings().themeWindowAlpha = v < 1 and v or nil
                apply()
            end)
        sl:SetPoint("TOPLEFT", 0, -22)
        local hoverLbl = label(parent, -46, L.THEME_HOVER_FULL, cw - 40)
        local hover = UI.Switch(parent, function(self)
            settings().themeHoverFull = self:GetChecked() and true or false
            apply()
        end)
        hover:SetPoint("TOPRIGHT", parent, "TOPLEFT", cw, -49)
        list[#list + 1] = function()
            local a = alphaNow()
            lbl:SetText(L.THEME_WINDOW_ALPHA:format(("%d%%"):format(math.floor(a * 100 + 0.5))))
            sl:Set(a)
            hover:SetChecked(settings().themeHoverFull ~= false)
            hover:SetShown(a < 1)
            hoverLbl:SetShown(a < 1)
        end
        return 72
    end

    local groups = {}
    for _, def in ipairs(Looks.GROUPS) do groups[def.id] = def end

    -- Size and sections: this character's tracker, whichever look is on. A share code takes them along.
    local function layoutRows(f, list)
        local ly = 0
        -- (quiet: the change re-skins by itself)
        local function size(caption, lo, hi, step, now, change, quiet)
            label(f, ly, caption)
            local sl = UI.Slider(f, CTRL_W, lo, hi, step, nil, function(v)
                change(v)
                if not quiet then apply() end
            end)
            sl:SetPoint("TOPLEFT", LABEL_W + 6, ly - 2)
            list[#list + 1] = function() sl:Set(math.floor(now() + 0.5)) end
            ly = ly - 28
        end
        local function stored(caption, key, fieldName, step, lo, hi, fallback)
            size(caption, lo, hi, step, function()
                local C = ns.TrackerShare and ns.TrackerShare.C
                return settings()[key] or (C and C[fieldName]) or fallback
            end, function(v) settings()[key] = v end)
        end
        local C = ns.TrackerShare and ns.TrackerShare.C
        if textSizeHere and C and C.setSize then
            size(L.LOOK_TEXT_SIZE, 10, 18, 1, function() return settings().fontSize or 13 end,
                function(v) C.setSize(v - (settings().fontSize or 13)) end, true)
        end
        stored(L.LOOK_WIDTH, "width", "WIDTH", 10, 220, 700, 300)
        stored(L.LOOK_HEIGHT, "maxHeight", "MAX_HEIGHT", 20, 100, 1000, 460)
        local sections = UI.Button(f, L.LOOK_SECTIONS, cw, 24)
        sections:SetPoint("TOPLEFT", 0, ly - 6)
        sections:SetScript("OnClick", function()
            if ns.OpenSectionsPage then ns.OpenSectionsPage() end
        end)
        ly = ly - 40
        local hint = UI.Text(f, L.LOOK_LAYOUT_HINT, UI.dim)
        hint:SetPoint("TOPLEFT", 0, ly)
        hint:SetWidth(cw)
        hint:SetJustifyH("LEFT")
        return ly - 34
    end
    -- Copies one part's shape to the window, title bar, section plates, cards, level badges and bars.
    local SAME = { window = "win", head = "hb", sec = "pl", card = "card", quest = "chip" }
    local function everywhere(from)
        local id = ensureOwn()
        if not id then return end
        local shape, corners = Looks.Value(id, from .. "shape"), Looks.Value(id, from .. "corners")
        local size, edgeW = Looks.Value(id, from .. "size"), Looks.Value(id, from .. "edgew")
        for _, p in ipairs(PARTS) do
            Looks.Set(id, p .. "shape", shape)
            Looks.Set(id, p .. "corners", corners)
            -- (the small badge takes the largest size it has)
            if not Looks.Set(id, p .. "size", size) then Looks.Set(id, p .. "size", "8") end
            Looks.Set(id, p .. "edgew", edgeW)
        end
        Looks.Set(id, "barshape", (shape == "scoop" or shape == "step") and "chamfer" or shape)
        apply()
    end

    local panels = {}
    -- One panel per part, built the first time it is chosen.
    local function panel(key)
        if panels[key] then return panels[key] end
        local f = CreateFrame("Frame", nil, host)
        f:SetPoint("TOPLEFT", wide and 0 or 12, wide and 0 or -38)
        local list, ly = {}, 0
        if key == "layout" then ly = layoutRows(f, list) end
        local base, rows = ly, {}
        for _, field in ipairs(groups[key] and groups[key].fields or {}) do
            local r = CreateFrame("Frame", nil, f)
            local h = fieldRow(r, field, list)
            r:SetSize(cw, h)
            rows[#rows + 1] = { row = r, h = h, shown = SHOWN[field.key], used = USED[field.key] }
        end
        local extra
        if key == "window" then
            extra = CreateFrame("Frame", nil, f)
            extra:SetSize(cw, playerRows(extra, list))
        end
        local all = SAME[key] and UI.Button(f, L.LOOK_SHAPE_ALL, cw, 24)
        if all then
            all:SetScript("OnClick", function() everywhere(SAME[key]) end)
        end
        -- Stacked again on every refresh: rows that change nothing right now leave no gap.
        local function stack()
            local at = base
            for _, r in ipairs(rows) do
                local on = (not r.shown or r.shown(value)) and (not r.used or r.used(value)) and true or false
                r.row:SetShown(on)
                if on then
                    r.row:ClearAllPoints()
                    r.row:SetPoint("TOPLEFT", 0, at)
                    at = at - r.h
                end
            end
            if all then
                local on = SHOWN[SAME[key] .. "edgew"](value)
                all:SetShown(on)
                if on then
                    all:ClearAllPoints()
                    all:SetPoint("TOPLEFT", 0, at - 6)
                    at = at - 34
                end
            end
            if extra then
                extra:ClearAllPoints()
                extra:SetPoint("TOPLEFT", 0, at - 10)
                at = at - 10 - 72
            end
            f.height = math.max(1, -at)
            f:SetSize(cw, f.height)
        end
        f.refresh = function()
            stack()
            for _, fn in ipairs(list) do fn() end
        end
        panels[key] = f
        return f
    end

    updaters[#updaters + 1] = function()
        partTitle:SetText(L["LOOK_E_" .. element:upper()])
        for key, b in pairs(chips) do b:SetOn(key == element) end
        for key, f in pairs(panels) do
            if key ~= element then f:Hide() end
        end
        local f = panel(element)
        f:Show()
        f.refresh()
        if scroll and side.element ~= element then scroll:SetVerticalScroll(0) end
        side.element = element
        if scroll then scroll:Fit(f.height) end
        if not wide then side:SetHeight(f.height + 46) end
    end
    updaters[#updaters + 1] = function()
        local curId = settings().theme or "auto"
        if curId ~= "auto" and not T.IsThemeAvailable(curId) then curId = "auto" end
        for _, card in ipairs(cards) do
            local id, chosen = card.themeId, card.themeId == curId
            if id == "monra" and T.IsMonraLook and T.IsMonraLook(curId) then id, chosen = curId, true end
            paintCardLook(card, T.Resolve(id, true), chosen)
        end
        updatePreview()
    end

    pg.refreshTheme = function()
        for _, fn in ipairs(updaters) do fn() end
    end
    pg.refreshTheme()

    if wide then return math.min(leftBottom, top - STAGE_H - 6) end
    -- (narrow: the page is as tall as the longest panel needs)
    local rows = 0
    for _, def in ipairs(Looks.GROUPS) do rows = math.max(rows, #def.fields) end
    return leftBottom - (46 + rows * 40 + 80)
end
