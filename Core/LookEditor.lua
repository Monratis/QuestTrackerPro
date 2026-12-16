-- Quest Tracker Pro: the look editor (in the options window). A large sample of the tracker: click a part of it
-- (title bar, section name, quest card, quest, objective, bar, the window itself) and change that part beside it.
-- Changing a built-in look makes the player's own copy (Core/Looks.lua), which can be shared as a text code.
-- Everything here is built when the window is first opened; nothing runs while it is closed.
local _, ns = ...
local L = ns.L
local T = ns.Theme
local Looks = ns.Looks

local function settings()
    return ns.InitDB().quests
end

-- The look in use, when it is one of the player's own.
local function current()
    return Looks.Get(settings().theme)
end

-- Fields only some styles draw: greyed while the others are chosen. get(key) reads the look.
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
    questzone = function() return true end,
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
                e:SetColorTexture(1, 0.82, 0, 1)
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
        local pad = math.max(4, lay.pad or 4)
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
            local x = pad
            if hdr.iconAtlas and atlas(hdr.iconAtlas, x, ty, 14, 14, "ARTWORK") then
                x = x + 19
            elseif hdr.icon and not hdr.iconAtlas then
                image(hdr.icon, x, ty, 14, t.accent)
                x = x + 19
            end
            local fs = text(zone, headSize, zoneC, x, ty, nil, nil, "head")
            if not t.noHeadCount then text("(3/40)", textSize, t.dim, x + math.ceil(fs:GetStringWidth()) + 6, ty + 1) end
        else
            local fs = text(t.noHeadCount and zone or (zone .. "  |cff9aa0a8(3/40)|r"), headSize, zoneC, pad, ty, w,
                "CENTER", "head")
            local ix = math.max(pad, math.floor((boxW - math.ceil(fs:GetStringWidth())) / 2) - 19)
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
            if done then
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
            if done and t.doneStrike then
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
            line(L.LOOK_SAMPLE_DONE, t.dim, tx, true)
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

function T.BuildOptions(pg, y, pageW, onApply)
    pg:HookScript("OnHide", T.CloseMenu)

    -- A wide page has the sample on the left and the chosen part's settings on the right.
    local wide = pageW >= 700
    local fullW = pageW - 24
    local updaters = {}
    local element = "window"
    local hoverThemeId, previewBox, updatePreview
    local snapshot                       -- a built-in look's values, read once per refresh

    local function apply()
        if onApply then onApply() end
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
            ns.say(L.LOOK_ERR_FULL:format(Looks.MAX))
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
        if not (id and Looks.Set(id, key, v)) then return end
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

    ---------------------------------------------------------------- header, the built-in looks, the player's
    local head = pg:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    head:SetPoint("TOPLEFT", 12, y - 4)
    head:SetText(L.THEME_SECTION)
    local activeLbl = pg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    activeLbl:SetPoint("TOPRIGHT", pg, "TOPLEFT", 12 + fullW, y - 6)
    activeLbl:SetJustifyH("RIGHT")
    local rule = pg:CreateTexture(nil, "ARTWORK")
    rule:SetPoint("TOPLEFT", 12, y - 20)
    rule:SetSize(fullW, 1)
    rule:SetColorTexture(1, 0.82, 0, 0.35)
    y = y - 26

    local gap, cardH = 6, 28
    local cardW = wide and 110 or math.floor((fullW - 3 * gap) / #T.LIST)
    local cards = {}
    for i, entry in ipairs(T.LIST) do
        local card = CreateFrame("Button", nil, pg, BackdropTemplateMixin and "BackdropTemplate" or nil)
        card.themeId = entry.id
        card:SetSize(cardW, cardH)
        card:SetPoint("TOPLEFT", 12 + (i - 1) * (cardW + gap), y)
        card.dot = card:CreateTexture(nil, "ARTWORK")
        card.dot:SetSize(6, 6)
        card.dot:SetPoint("LEFT", 8, 0)
        card.label = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        card.label:SetPoint("LEFT", card.dot, "RIGHT", 6, 0)
        card.label:SetPoint("RIGHT", -4, 0)
        card.label:SetJustifyH("LEFT")
        card.label:SetWordWrap(false)
        card.label:SetText(T.CardLabel(entry.id))
        card.hl = card:CreateTexture(nil, "HIGHLIGHT")
        card.hl:SetAllPoints()
        card.hl:SetColorTexture(1, 1, 1, 0.08)
        card.selEdges = {}
        for k, pts in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" },
            { "TOPLEFT", "BOTTOMLEFT" }, { "TOPRIGHT", "BOTTOMRIGHT" } }) do
            local e = card:CreateTexture(nil, "OVERLAY")
            e:SetPoint(pts[1], 0, 0)
            e:SetPoint(pts[2], 0, 0)
            if k <= 2 then e:SetHeight(2) else e:SetWidth(2) end
            card.selEdges[k] = e
        end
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
        card:SetScript("OnClick", function(self) use(self.themeId) end)
        cards[i] = card
    end

    local function paintCardLook(card, pt, chosen)
        if card.SetBackdrop then
            card:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8",
                edgeSize = 1 })
            card:SetBackdropColor(pt.bg[1], pt.bg[2], pt.bg[3], math.max(0.55, pt.bg[4] or 0.8))
            if chosen then
                card:SetBackdropBorderColor(pt.accent[1], pt.accent[2], pt.accent[3], 1)
            else
                card:SetBackdropBorderColor(0.45, 0.45, 0.45, 0.45)
            end
        end
        card.dot:SetColorTexture(pt.accent[1], pt.accent[2], pt.accent[3], 1)
        card.label:SetTextColor(pt.title[1], pt.title[2], pt.title[3])
        for _, edge in ipairs(card.selEdges) do
            edge:SetShown(chosen)
            edge:SetColorTexture(pt.accent[1], pt.accent[2], pt.accent[3], 0.95)
        end
    end

    local mineX = 12 + #T.LIST * (cardW + gap) + 8
    if not wide then
        mineX = 12
        y = y - cardH - 4
    end
    local mineLbl = pg:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    mineLbl:SetPoint("TOPLEFT", mineX, y - 8)
    mineLbl:SetText(L.LOOK_MINE)
    local mine = ns.MakeButton(pg, "", math.min(240, 12 + fullW - mineX - 80))
    mine:SetPoint("TOPLEFT", mineX + 80, y - 3)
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
        T.OpenMenu(self, items, settings().theme, use)
    end)
    updaters[#updaters + 1] = function()
        local own, n = current(), #Looks.List()
        mine:SetText(own and own.name or (n == 0 and L.LOOK_MINE_NONE or L.LOOK_MINE_PICK:format(n)))
        mine:SetEnabled(n > 0)
    end
    y = y - cardH - 6

    ---------------------------------------------------------------- new, import, share, delete, name
    local function newLook()
        local own = current()
        local from = own and own.name or T.ThemeLabel(settings().theme or "auto"):gsub("%s*%(.*%)", "")
        local id = Looks.Add(L.LOOK_COPY_NAME:format(from), own and own.v or snap())
        if id then use(id) else ns.say(L.LOOK_ERR_FULL:format(Looks.MAX)) end
    end
    local bw = wide and 120 or math.floor((fullW - gap) / 2)
    local function toolbar(caption, width, col, row, onClick)
        local b = ns.MakeButton(pg, caption, width)
        b:SetPoint("TOPLEFT", col, y - row * 26)
        b:SetScript("OnClick", onClick)
        return b
    end
    toolbar(L.LOOK_NEW, wide and 160 or bw, 12, 0, newLook)
    toolbar(L.LOOK_IMPORT, bw, wide and (12 + 160 + gap) or (12 + bw + gap), 0, function() showImport(use) end)
    local thirdX = wide and (12 + 160 + 120 + 2 * gap) or 12
    local thirdRow = wide and 0 or 1
    local fourthX = wide and (thirdX + 120 + gap) or (12 + bw + gap)
    local share = toolbar(L.LOOK_SHARE, bw, thirdX, thirdRow, function()
        local own = current()
        if own then showShare(own) end
    end)
    local armed
    local delete = toolbar(L.LOOK_DELETE, bw, fourthX, thirdRow, function(self)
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
    local reset = toolbar(L.THEME_RESET, wide and 160 or bw, thirdX, thirdRow, function() T.ResetOverrides() end)

    local nameRow = wide and 0 or 2
    local nameX = wide and (fourthX + 120 + 16) or 12
    local nameLbl = pg:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    nameLbl:SetPoint("TOPLEFT", nameX, y - nameRow * 26 - 5)
    nameLbl:SetText(L.LOOK_NAME)
    local name = CreateFrame("EditBox", nil, pg, "InputBoxTemplate")
    name:SetSize(math.min(200, 12 + fullW - nameX - 66), 20)
    name:SetPoint("TOPLEFT", nameX + 60, y - nameRow * 26)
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
    y = y - (wide and 1 or 3) * 26 - 6

    local divider = pg:CreateTexture(nil, "ARTWORK")
    divider:SetPoint("TOPLEFT", 12, y)
    divider:SetSize(fullW, 1)
    divider:SetColorTexture(1, 1, 1, 0.10)
    y = y - 8
    local top = y

    ---------------------------------------------------------------- the parts, and the sample to click
    local pvW = wide and 370 or math.min(380, fullW)
    local perRow = 5
    local chipW = math.floor((pvW - (perRow - 1) * 4) / perRow)
    local chips = {}
    local function pick(key)
        element = key
        redraw()
    end
    for i, key in ipairs(ELEMENTS) do
        local chip = ns.MakeButton(pg, L["LOOK_E_" .. key:upper()], chipW)
        chip.lookGroup = key
        chip:SetPoint("TOPLEFT", 12 + ((i - 1) % perRow) * (chipW + 4), y - math.floor((i - 1) / perRow) * 24)
        chip:SetScript("OnClick", function() pick(key) end)
        chips[key] = chip
    end
    y = y - math.ceil(#ELEMENTS / perRow) * 24 - 2
    local pvCaption = pg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    pvCaption:SetPoint("TOPLEFT", 14, y)
    pvCaption:SetWidth(pvW)
    pvCaption:SetJustifyH("LEFT")
    pvCaption:SetTextColor(0.72, 0.74, 0.80)
    y = y - 16
    local pvH = 370
    previewBox = CreateFrame("Frame", nil, pg, BackdropTemplateMixin and "BackdropTemplate" or nil)
    previewBox:SetSize(pvW, pvH)
    previewBox:SetPoint("TOPLEFT", 12, y)
    pg.previewBox = previewBox
    pg.themeCards = cards
    updatePreview = newPreview(previewBox, pvW, function()
        if hoverThemeId then
            pvCaption:SetText(L.THEME_PREVIEW_FMT:format(T.ThemeLabel(hoverThemeId)))
            return T.Resolve(hoverThemeId, true)
        end
        pvCaption:SetText(L.LOOK_CLICK_HINT)
        return T.Resolve()
    end, function() return element end, pick)
    local leftBottom = y - pvH - 6

    ---------------------------------------------------------------- the chosen part's settings
    local colX = wide and (12 + pvW + 18) or 12
    local colW = wide and (pageW - colX - 8) or fullW
    local colTop = wide and top or leftBottom
    local ctrlX = wide and 190 or 150
    local ctrlW = math.min(220, colW - ctrlX)

    local function label(parent, lx, ly, str, font)
        local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
        fs:SetPoint("TOPLEFT", lx, ly - 4)
        fs:SetText(str)
        return fs
    end
    local function swatchButton(parent, w, h)
        local b = CreateFrame("Button", nil, parent)
        b:SetSize(w, h)
        b.brd = b:CreateTexture(nil, "BACKGROUND")
        b.brd:SetAllPoints()
        b.brd:SetColorTexture(0.45, 0.45, 0.50, 0.9)
        b.tex = b:CreateTexture(nil, "ARTWORK")
        b.tex:SetPoint("TOPLEFT", 2, -2)
        b.tex:SetPoint("BOTTOMRIGHT", -2, 2)
        b:SetScript("OnEnter", function(self) self.brd:SetColorTexture(1, 0.82, 0, 1) end)
        b:SetScript("OnLeave", function(self) self.brd:SetColorTexture(0.45, 0.45, 0.50, 0.9) end)
        return b
    end
    local function selector(parent, ly, caption, getItems, getId, getLabel, onPick, list)
        label(parent, 2, ly, caption)
        local btn = ns.MakeButton(parent, "", ctrlW)
        btn:SetPoint("TOPLEFT", ctrlX, ly)
        btn:SetScript("OnClick", function(self)
            T.OpenMenu(self, getItems(), getId(), onPick)
        end)
        list[#list + 1] = function() btn:SetText(getLabel(getId())) end
    end

    local function choiceLabel(f, c)
        if c:match("^%d+$") then return c end
        return L[("LOOK_C_%s_%s"):format(f.as or f.key, c):upper()]
    end

    -- One small button per choice, with the shape drawn on it.
    local function pictures(parent, f, caption, list)
        label(parent, 2, 0, caption)
        local n = #f.choices
        local bw = math.min(32, math.floor((colW - ctrlX) / n) - 2)
        local buttons = {}
        for i, c in ipairs(f.choices) do
            local b = CreateFrame("Button", nil, parent)
            b:SetSize(bw, 22)
            b:SetPoint("TOPLEFT", ctrlX + (i - 1) * (bw + 2), 0)
            b.back = b:CreateTexture(nil, "BACKGROUND", nil, -8)
            b.back:SetAllPoints()
            local hl = b:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetColorTexture(1, 1, 1, 0.12)
            local ink = { 0.85, 0.87, 0.92, 1 }
            if c == "auto" then
                local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                fs:SetPoint("CENTER")
                fs:SetText("A")
            elseif f.key == "itemshape" then
                local pic = b:CreateTexture(nil, "ARTWORK")
                pic:SetPoint("CENTER")
                pic:SetSize(16, 16)
                pic:SetTexture("Interface\\AddOns\\QuestTrackerPro\\Media\\Mask" .. c:sub(1, 1):upper() .. c:sub(2))
            elseif f.key == "barshape" then
                ns.Shapes.PaintBar({ n = 0 }, b, 3, 7, bw - 6, 8, c, ink, 1, nil, "ARTWORK", 0)
            else
                ns.Shapes.Paint({ n = 0 }, b, 4, 3, bw - 8, 16, {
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
                if c == now then
                    b.back:SetColorTexture(1, 0.82, 0, 0.55)
                else
                    b.back:SetColorTexture(1, 1, 1, 0.08)
                end
            end
        end
    end

    -- "- value +" over a list of choices in order.
    local function steps(parent, f, caption, list)
        label(parent, 2, 0, caption)
        local minus = ns.MakeButton(parent, "-", 24)
        minus:SetPoint("TOPLEFT", ctrlX, 0)
        local val = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        val:SetPoint("LEFT", minus, "RIGHT", 4, 0)
        val:SetWidth(38)
        val:SetJustifyH("CENTER")
        local plus = ns.MakeButton(parent, "+", 24)
        plus:SetPoint("LEFT", val, "RIGHT", 4, 0)
        local function at()
            local now = value(f.key) or f.def
            for i, c in ipairs(f.choices) do
                if c == now then return i end
            end
            return 1
        end
        minus:SetScript("OnClick", function() set(f.key, f.choices[math.max(1, at() - 1)]) end)
        plus:SetScript("OnClick", function() set(f.key, f.choices[math.min(#f.choices, at() + 1)]) end)
        list[#list + 1] = function()
            local i = at()
            val:SetText(f.choices[i])
            minus:SetEnabled(i > 1)
            plus:SetEnabled(i < #f.choices)
        end
    end

    local function fieldRow(parent, f, list)
        local caption = L["LOOK_F_" .. (f.as or f.key):upper()]
        if PICTURES[f.key] then
            pictures(parent, f, caption, list)
        elseif f.as == "cardsize" then
            steps(parent, f, caption, list)
        elseif f.kind == "color" then
            label(parent, 2, 0, caption)
            local sw = swatchButton(parent, 44, 20)
            sw:SetPoint("TOPLEFT", ctrlX, -1)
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
            local pct, minus, plus
            if f.alpha then
                local function step(d)
                    local c = value(f.key)
                    if c then set(f.key, { c[1], c[2], c[3], math.floor((c[4] + d) * 20 + 0.5) / 20 }) end
                end
                minus = ns.MakeButton(parent, "-", 24)
                minus:SetPoint("LEFT", sw, "RIGHT", 10, 0)
                minus:SetScript("OnClick", function() step(-0.10) end)
                pct = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                pct:SetPoint("LEFT", minus, "RIGHT", 4, 0)
                pct:SetWidth(38)
                pct:SetJustifyH("CENTER")
                plus = ns.MakeButton(parent, "+", 24)
                plus:SetPoint("LEFT", pct, "RIGHT", 4, 0)
                plus:SetScript("OnClick", function() step(0.10) end)
            end
            list[#list + 1] = function()
                local c = value(f.key)
                if not c then return end
                sw.tex:SetColorTexture(c[1], c[2], c[3], 1)
                if pct then
                    pct:SetText(("%d%%"):format(math.floor(c[4] * 100 + 0.5)))
                    minus:SetEnabled(c[4] > 0.001)
                    plus:SetEnabled(c[4] < 0.999)
                end
            end
        elseif f.kind == "choice" then
            local function str(c) return choiceLabel(f, c) end
            selector(parent, 0, caption, function()
                local out = {}
                for _, c in ipairs(f.choices) do out[#out + 1] = { id = c, label = str(c) } end
                return out
            end, function() return value(f.key) end, str, function(c) set(f.key, c) end, list)
        elseif f.kind == "font" then
            selector(parent, 0, caption, function() return T.FontChoices() end,
                function() return value(f.key) end, function(id) return T.FontLabel(id) end,
                function(id) set(f.key, id) end, list)
        elseif f.kind == "media" then
            selector(parent, 0, caption, function() return T.MediaChoices(f.media) end,
                function() return value(f.key) end, function(id) return T.MediaLabel(f.media, id) end,
                function(id) set(f.key, id) end, list)
        elseif f.kind == "num" then
            label(parent, 2, 0, caption)
            local minus = ns.MakeButton(parent, "-", 24)
            minus:SetPoint("TOPLEFT", ctrlX, 0)
            local val = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            val:SetPoint("LEFT", minus, "RIGHT", 4, 0)
            val:SetWidth(38)
            val:SetJustifyH("CENTER")
            local plus = ns.MakeButton(parent, "+", 24)
            plus:SetPoint("LEFT", val, "RIGHT", 4, 0)
            minus:SetScript("OnClick", function() set(f.key, (value(f.key) or f.def) - (f.step or 1)) end)
            plus:SetScript("OnClick", function() set(f.key, (value(f.key) or f.def) + (f.step or 1)) end)
            list[#list + 1] = function()
                local v = value(f.key)
                if v == nil then return end
                val:SetText(tostring(v))
                minus:SetEnabled(v > f.min)
                plus:SetEnabled(v < f.max)
            end
        else
            local check = ns.MakeCheck(parent, -2, 0, caption, function(self)
                set(f.key, self:GetChecked() and true or false)
            end)
            list[#list + 1] = function() check:SetChecked(value(f.key) and true or false) end
        end
    end

    -- Window opacity and "full on mouse-over" belong to the player, whichever look is on.
    local function playerRows(parent, ly, list)
        local lbl = label(parent, 2, ly, "")
        local minus = ns.MakeButton(parent, "-", 24)
        minus:SetPoint("TOPLEFT", ctrlX, ly)
        local plus = ns.MakeButton(parent, "+", 24)
        plus:SetPoint("LEFT", minus, "RIGHT", 4, 0)
        local function step(d)
            local s = settings()
            local a = type(s.themeWindowAlpha) == "number" and s.themeWindowAlpha or 1
            a = math.max(0.1, math.min(1, math.floor((a + d) * 20 + 0.5) / 20))
            s.themeWindowAlpha = a < 1 and a or nil
            apply()
        end
        minus:SetScript("OnClick", function() step(-0.10) end)
        plus:SetScript("OnClick", function() step(0.10) end)
        ly = ly - 26
        local hover = ns.MakeCheck(parent, -2, ly, L.THEME_HOVER_FULL, function(self)
            settings().themeHoverFull = self:GetChecked() and true or false
            apply()
        end)
        list[#list + 1] = function()
            local s = settings()
            local a = type(s.themeWindowAlpha) == "number" and s.themeWindowAlpha or 1
            lbl:SetText(L.THEME_WINDOW_ALPHA:format(("%d%%"):format(math.floor(a * 100 + 0.5))))
            minus:SetEnabled(a > 0.101)
            plus:SetEnabled(a < 0.999)
            hover:SetChecked(s.themeHoverFull ~= false)
            hover:SetEnabled(a < 1)
            if hover.label then hover.label:SetAlpha(a < 1 and 1 or 0.45) end
        end
        return ly - 28
    end

    local groups = {}
    for _, def in ipairs(Looks.GROUPS) do groups[def.id] = def end
    local ROW = 25

    -- Size and sections: this character's tracker, whichever look is on. A share code takes them along.
    local function layoutRows(f, list)
        local ly = 0
        local function size(caption, key, fieldName, step, lo, hi, fallback)
            local lbl = label(f, 2, ly, caption)
            local minus = ns.MakeButton(f, "-", 24)
            minus:SetPoint("TOPLEFT", ctrlX, ly)
            local val = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            val:SetPoint("LEFT", minus, "RIGHT", 4, 0)
            val:SetWidth(44)
            val:SetJustifyH("CENTER")
            local plus = ns.MakeButton(f, "+", 24)
            plus:SetPoint("LEFT", val, "RIGHT", 4, 0)
            local function now()
                local C = ns.TrackerShare and ns.TrackerShare.C
                return settings()[key] or (C and C[fieldName]) or fallback
            end
            local function change(d)
                settings()[key] = math.max(lo, math.min(hi, math.floor(now() + d + 0.5)))
                apply()
            end
            minus:SetScript("OnClick", function() change(-step) end)
            plus:SetScript("OnClick", function() change(step) end)
            list[#list + 1] = function() val:SetText(tostring(math.floor(now() + 0.5))) end
            ly = ly - ROW
        end
        size(L.LOOK_WIDTH, "width", "WIDTH", 10, 220, 700, 300)
        size(L.LOOK_HEIGHT, "maxHeight", "MAX_HEIGHT", 20, 100, 1000, 460)
        local sections = ns.MakeButton(f, L.LOOK_SECTIONS, 260)
        sections:SetPoint("TOPLEFT", 0, ly - 6)
        sections:SetScript("OnClick", function()
            if ns.OpenSectionsWindow then ns.OpenSectionsWindow() end
        end)
        ly = ly - 40
        local hint = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        hint:SetPoint("TOPLEFT", 2, ly)
        hint:SetWidth(colW - 4)
        hint:SetJustifyH("LEFT")
        hint:SetText(L.LOOK_LAYOUT_HINT)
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
        local f = CreateFrame("Frame", nil, pg)
        f:SetPoint("TOPLEFT", colX, colTop - 24)
        local list, ly = {}, 0
        if key == "layout" then ly = layoutRows(f, list) end
        local base, rows = ly, {}
        for _, field in ipairs(groups[key] and groups[key].fields or {}) do
            local row = CreateFrame("Frame", nil, f)
            row:SetSize(colW, ROW - 1)
            fieldRow(row, field, list)
            local used = USED[field.key]
            if used then
                list[#list + 1] = function() row:SetAlpha(used(value) and 1 or 0.4) end
            end
            rows[#rows + 1] = { row = row, shown = SHOWN[field.key] }
        end
        local extra
        if key == "window" then
            extra = CreateFrame("Frame", nil, f)
            extra:SetSize(colW, 1)
            extra:SetHeight(-playerRows(extra, 0, list))
        end
        local same = SAME[key] and ns.MakeButton(f, L.LOOK_SHAPE_ALL, 260)
        if same then
            same:SetScript("OnClick", function() everywhere(SAME[key]) end)
        end
        -- Stacked again on every refresh: rows that change nothing right now leave no gap.
        local function stack()
            local at = base
            for _, r in ipairs(rows) do
                local on = not r.shown or r.shown(value)
                r.row:SetShown(on)
                if on then
                    r.row:ClearAllPoints()
                    r.row:SetPoint("TOPLEFT", 0, at)
                    at = at - ROW
                end
            end
            if same then
                local on = SHOWN[SAME[key] .. "edgew"](value)
                same:SetShown(on)
                if on then
                    same:ClearAllPoints()
                    same:SetPoint("TOPLEFT", 0, at - 6)
                    at = at - 32
                end
            end
            if extra then
                extra:ClearAllPoints()
                extra:SetPoint("TOPLEFT", 0, at - 8)
                at = at - 8 - extra:GetHeight()
            end
            f:SetSize(colW, math.max(1, -at))
        end
        f.refresh = function()
            stack()
            for _, fn in ipairs(list) do fn() end
        end
        panels[key] = f
        return f
    end

    local partTitle = pg:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    partTitle:SetPoint("TOPLEFT", colX, colTop)
    local note = pg:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    note:SetJustifyH("LEFT")
    note:SetTextColor(0.72, 0.74, 0.80)
    note:SetWidth(colW)

    updaters[#updaters + 1] = function()
        partTitle:SetText(L["LOOK_E_" .. element:upper()])
        for key, chip in pairs(chips) do
            if chip.LockHighlight then
                if key == element then chip:LockHighlight() else chip:UnlockHighlight() end
            end
        end
        for key, f in pairs(panels) do
            if key ~= element then f:Hide() end
        end
        local f = panel(element)
        f:Show()
        f.refresh()
        note:ClearAllPoints()
        note:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 0, -8)
        note:SetText(L.LOOK_COPY_NOTE)
        note:SetShown(current() == nil and element ~= "layout")
    end
    updaters[#updaters + 1] = function()
        local curId = settings().theme or "auto"
        if curId ~= "auto" and not T.IsThemeAvailable(curId) then curId = "auto" end
        activeLbl:SetText(T.ThemeLabel(curId))
        for _, card in ipairs(cards) do
            paintCardLook(card, T.Resolve(card.themeId, true), card.themeId == curId)
        end
        updatePreview()
    end

    pg.refreshTheme = function()
        for _, fn in ipairs(updaters) do fn() end
    end
    pg.refreshTheme()

    -- The page is as tall as the tallest panel needs.
    local rows = 0
    for _, def in ipairs(Looks.GROUPS) do rows = math.max(rows, #def.fields) end
    local rightH = 24 + rows * ROW + 68
    if wide then return math.min(leftBottom, top - rightH) end
    return leftBottom - rightH
end
