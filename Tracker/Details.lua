-- Quest Tracker Pro, tracker: Quest details: our own quest window.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local QDB, areaName, canon, difficultyRGB, done, field = S.QDB, S.areaName, S.canon, S.difficultyRGB, S.done, S.field
local getIcon, here, itemInfo, itemLabel, itemName, journalQuest = S.getIcon, S.here, S.itemInfo, S.itemLabel, S.itemName, S.journalQuest
local journalText, linkQuest, loadZones, makePortrait, names, onQuest = S.journalText, S.linkQuest, S.loadZones, S.makePortrait, S.names, S.onQuest
local playerPos, pointTo, questZone, setPortrait, settings, showInLog = S.playerPos, S.pointTo, S.questZone, S.setPortrait, S.settings, S.showInLog
local zone = S.zone

---------------------------------------------------------------------------
-- Quest details: our own window (Blizzard's map and quest frames taint when opened from addon code on Forever).
-- What the quest is about, its objectives, why it is worth doing (rewards, upgrades, chain), and buttons to go.
-- Built from quest log reads for quests in the log, from QuestieDB for the others. Works in combat.
---------------------------------------------------------------------------

local showDetails
function C.setupDetails()
    local DW, DH = 500, 560
    local SIDE_W = 270 -- the quest chain panel, to the right of the window's main column
    local win, sf, child, scrollBar
    local texts, rows, marks, callouts, cards = {}, {}, {}, {}, {}
    local usedT, usedR, usedM, usedCal, usedCard = 0, 0, 0, 0, 0
    local current

    local function metrics()
        local hi = (C.backdrop and C.backdrop.headerInset) or 1
        local pad = math.max(9, (C.backdrop and C.backdrop.pad or 4) + 5)
        local cw = DW - 2 * pad - 8
        return hi, pad, cw
    end

    local function proseColor()
        return {
            C.text[1] * 0.88 + C.dim[1] * 0.12,
            C.text[2] * 0.88 + C.dim[2] * 0.12,
            C.text[3] * 0.88 + C.dim[3] * 0.12,
        }
    end

    local function readingColor()
        return {
            math.min(1, C.text[1] * 0.94 + 0.04),
            math.min(1, C.text[2] * 0.93 + 0.03),
            math.min(1, C.text[3] * 0.90 + 0.02),
        }
    end

    local function hairlineBorder()
        local b = C.border
        if not b or (b[4] or 0) < 0.12 or (b[1] + b[2] + b[3]) < 0.25 then
            return { C.accent[1] * 0.4 + 0.55, C.accent[2] * 0.4 + 0.55, C.accent[3] * 0.4 + 0.55, 0.22 }
        end
        return { b[1], b[2], b[3], math.max(0.32, b[4] or 0.45) }
    end

    local function surfaceBg(tint, ratio, alpha)
        local r = C.band[1] * 0.65 + C.bg[1] * 0.35
        local g = C.band[2] * 0.65 + C.bg[2] * 0.35
        local b = C.band[3] * 0.65 + C.bg[3] * 0.35
        if tint and ratio and ratio > 0 then
            r = r * (1 - ratio) + tint[1] * ratio
            g = g * (1 - ratio) + tint[2] * ratio
            b = b * (1 - ratio) + tint[3] * ratio
        end
        return { r, g, b, alpha or 0.72 }
    end

    local function sunkenBg()
        return { C.bg[1] * 0.65, C.bg[2] * 0.65, C.bg[3] * 0.65, 0.78 }
    end

    local function cardBorder(tint, alpha)
        if tint then return { tint[1], tint[2], tint[3], alpha or 0.42 } end
        local hb = hairlineBorder()
        local rl = C.rule or hb
        return {
            hb[1] * 0.62 + rl[1] * 0.38,
            hb[2] * 0.62 + rl[2] * 0.38,
            hb[3] * 0.62 + rl[3] * 0.38,
            math.max(0.22, math.min(0.46, (hb[4] or 0.32) * 0.75)),
        }
    end

    local function contrastOn(col)
        if (0.299 * col[1] + 0.587 * col[2] + 0.114 * col[3]) > 0.62 then
            return 0.08, 0.08, 0.08
        end
        return 1, 0.98, 0.94
    end

    local function titleColor(level)
        local r, g, b = difficultyRGB(level)
        if r < 0.58 and math.abs(r - g) < 0.05 and math.abs(g - b) < 0.05 then
            return 0.72, 0.72, 0.72
        end
        return r, g, b
    end

    local function text(y, x, s, font, color, spacing)
        usedT = usedT + 1
        local fs = texts[usedT]
        if not fs then
            fs = child:CreateFontString(nil, "OVERLAY")
            fs:SetJustifyH("LEFT")
            fs:SetJustifyV("TOP")
            texts[usedT] = fs
        end
        local _, _, cw = metrics()
        fs:SetFontObject(font or C.dfont.body)
        if fs.SetSpacing then fs:SetSpacing(spacing or 0) end
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", x, -y)
        fs:SetWidth(math.max(40, cw - x - 2))
        fs:SetText(s)
        local c = color or C.text
        fs:SetTextColor(c[1], c[2], c[3])
        fs:Show()
        return y + math.ceil(fs:GetStringHeight()) + 4
    end

    local function cardText(y, s, opts)
        opts = opts or C.none
        local _, _, cw = metrics()
        usedCard = usedCard + 1
        local box = cards[usedCard]
        if not box then
            box = CreateFrame("Frame", nil, child, BackdropTemplateMixin and "BackdropTemplate" or nil)
            box.bg = box:CreateTexture(nil, "BACKGROUND")
            box.bg:SetAllPoints()
            box.bar = box:CreateTexture(nil, "BORDER")
            box.bar:SetPoint("TOPLEFT", 1, -1)
            box.bar:SetPoint("BOTTOMLEFT", 1, 1)
            box.bar:SetWidth(2)
            box.ico = box:CreateTexture(nil, "ARTWORK")
            box.fs = box:CreateFontString(nil, "OVERLAY")
            box.fs:SetJustifyH("LEFT")
            box.fs:SetJustifyV("TOP")
            box.fs:SetWordWrap(true)
            cards[usedCard] = box
        end
        local padX = opts.padX or 10
        local padY = opts.padY or 7
        local hasIcon = opts.icon ~= nil
        local iconGap = hasIcon and 20 or 0
        local leftPad = (opts.bar and (padX + 2) or padX) + iconGap
        local font = opts.font or C.dfont.body
        local shown, place = s or "", nil
        if opts.questID and not opts.done then shown, place = C.placeLink(opts.questID, shown) end
        local clickable = place ~= nil or (opts.go and opts.questID ~= nil)
        box.fs:SetFontObject(font)
        if box.fs.SetSpacing then box.fs:SetSpacing(opts.spacing or 2) end
        box.fs:ClearAllPoints()
        box.fs:SetPoint("TOPLEFT", box, "TOPLEFT", leftPad, -padY)
        box.fs:SetWidth(math.max(40, cw - leftPad - padX - (clickable and 20 or 0)))
        box.fs:SetText(shown)
        local c = opts.color or C.text
        box.fs:SetTextColor(c[1], c[2], c[3])
        box.place = place
        box.goQuest = opts.go and opts.questID or nil
        if not box.placeInit then
            box.placeInit = true
            box:SetScript("OnMouseUp", function(self, button)
                local pl = self.place
                if button ~= "LeftButton" then return end
                if pl then
                    C.forQuest(current, C.waypoint, pl.map, pl.x, pl.y, pl.name)
                elseif self.goQuest then
                    C.goThere(self.goQuest, win.mode, win.title:GetText())
                end
            end)
            box:SetScript("OnEnter", function(self)
                if not (self.place or self.goQuest) then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if self.place then
                    GameTooltip:SetText(L.QT_CLICK_PLACE:format(self.place.name), 0.3, 0.72, 1)
                else
                    GameTooltip:SetText(win.mode == "giver" and L.QT_CLICK_GO_GIVER or L.QT_CLICK_GO, 0.4, 1, 0.4)
                end
                GameTooltip:Show()
            end)
            box:SetScript("OnLeave", function() GameTooltip:Hide() end)
        end
        box:EnableMouse(clickable)
        if clickable and not box.goIcon then
            box.goIcon = box:CreateTexture(nil, "ARTWORK")
            box.goIcon:SetSize(12, 12)
            box.goIcon:SetPoint("RIGHT", box, "RIGHT", -8, 0)
            box.goIcon:SetTexture(C.arrow)
            box.hl = box:CreateTexture(nil, "HIGHLIGHT")
            box.hl:SetAllPoints()
        end
        if box.goIcon then
            box.goIcon:SetShown(clickable)
            box.goIcon:SetVertexColor(C.accent[1], C.accent[2], C.accent[3], 0.95)
            box.hl:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.16)
            box.hl:SetShown(clickable)
        end

        local th = math.max(hasIcon and (opts.iconSize or 12) or 12, math.ceil(box.fs:GetStringHeight() or 12))
        local h = th + padY * 2
        box:ClearAllPoints()
        box:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
        box:SetSize(cw, h)

        local bg = opts.bg or surfaceBg(nil, 0, 0.72)
        local br = opts.border or cardBorder(nil)
        if box.SetBackdrop then
            box.bg:Hide()
            box:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
            box:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 0.72)
            box:SetBackdropBorderColor(br[1], br[2], br[3], br[4] or 0.30)
        else
            box.bg:Show()
            box.bg:SetColorTexture(bg[1], bg[2], bg[3], bg[4] or 0.72)
        end
        if opts.bar then
            box.bar:SetWidth(opts.barW or 2)
            box.bar:SetColorTexture(opts.bar[1], opts.bar[2], opts.bar[3], opts.barA or 0.85)
            box.bar:Show()
        else
            box.bar:Hide()
        end
        if hasIcon then
            local sz = opts.iconSize or 12
            local fo = _G[font]
            local fh = fo and select(2, fo:GetFont()) or 14
            local cy = padY + math.floor(fh * 0.54 + 0.5)
            box.ico:SetTexture(opts.icon)
            box.ico:SetSize(sz, sz)
            box.ico:ClearAllPoints()
            box.ico:SetPoint("CENTER", box, "TOPLEFT", (opts.bar and 16 or 14), -cy)
            local ic = opts.iconColor or { 1, 1, 1 }
            box.ico:SetVertexColor(ic[1], ic[2], ic[3])
            box.ico:Show()
        else
            box.ico:Hide()
        end
        box:Show()
        return y + h + (opts.gap or 5)
    end

    local function mark(y, tex, color, size, font)
        usedM = usedM + 1
        local t = marks[usedM]
        if not t then
            t = child:CreateTexture(nil, "ARTWORK")
            marks[usedM] = t
        end
        size = size or 12
        local fo = _G[font or C.dfont.body]
        local fh = fo and select(2, fo:GetFont()) or 14
        local cy = math.floor(fh * 0.54 + 0.5)
        t:SetTexture(tex)
        t:SetSize(size, size)
        t:ClearAllPoints()
        t:SetPoint("CENTER", child, "TOPLEFT", C.markW / 2 - 2, -(y + cy))
        local c = color or { 1, 1, 1 }
        t:SetVertexColor(c[1], c[2], c[3])
        t:Show()
    end

    local function callout(y, s, color)
        usedCal = usedCal + 1
        local box = callouts[usedCal]
        local _, _, cw = metrics()
        if not box then
            box = CreateFrame("Frame", nil, child)
            box.bg = box:CreateTexture(nil, "BACKGROUND")
            box.bg:SetAllPoints()
            box.bar = box:CreateTexture(nil, "BORDER")
            box.bar:SetPoint("TOPLEFT", 0, 0)
            box.bar:SetPoint("BOTTOMLEFT", 0, 0)
            box.bar:SetWidth(2)
            box.fs = box:CreateFontString(nil, "OVERLAY")
            box.fs:SetJustifyH("LEFT")
            box.fs:SetJustifyV("TOP")
            box.fs:SetPoint("TOPLEFT", 11, -7)
            callouts[usedCal] = box
        end
        box.fs:SetFontObject(C.dfont.body)
        if box.fs.SetSpacing then box.fs:SetSpacing(3) end
        box.fs:SetWidth(math.max(40, cw - 20))
        box.fs:SetText(s)
        local c = color or C.info
        box.fs:SetTextColor(c[1], c[2], c[3])
        local cb = surfaceBg(c, 0.22, 0.76)
        box.bg:SetColorTexture(cb[1], cb[2], cb[3], cb[4])
        box.bar:SetColorTexture(c[1], c[2], c[3], 0.90)
        local h = math.ceil(box.fs:GetStringHeight()) + 14
        box:ClearAllPoints()
        box:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
        box:SetSize(cw, h)
        box:Show()
        return y + h + 6
    end

    local function section(y, label)
        if y > 4 then y = y + 14 end
        local _, _, cw = metrics()
        local ny = text(y, 0, label:upper(), C.dfont.small, C.accent)
        usedM = usedM + 1
        local t = marks[usedM]
        if not t then
            t = child:CreateTexture(nil, "ARTWORK")
            marks[usedM] = t
        end
        t:SetTexture(C.dot)
        t:SetVertexColor(C.rule[1], C.rule[2], C.rule[3], C.rule[4])
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -(ny - 1))
        t:SetSize(cw, 1)
        t:Show()
        return ny + 8
    end

    local function rowEnter(self)
        if not self.itemID then return end
        C.hideCard()
        GameTooltip:SetOwner(self, C.tipSideFor(self, win) == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
        GameTooltip:SetItemByID(self.itemID)
        GameTooltip:Show()
        local u = C.upgrade(self.itemID)
        if u then
            C.addUpgradeLines(GameTooltip, u, self.reward, nil)
            if u.needsTrain then
                local _, npc = C.trainInfo(u)
                if npc then GameTooltip:AddLine(L.QT_CLICK_TRAIN, 0.4, 1, 0.4) end
            end
            GameTooltip:Show()
        end
        local r = self.reward
        if r and r.wwtVal and r.wwtVal > 0 then
            local srcLabel = r.wwtSrc == "disenchant" and L.QT_WWT_VAL_DE
                or (r.wwtSrc == "vendor" and L.QT_WWT_VAL_VENDOR or L.QT_WWT_VAL_AH)
            local fmt = r.wwtBestChoice and L.QT_WWT_VALUE_BEST or L.QT_WWT_VALUE
            GameTooltip:AddLine(fmt:format(srcLabel, ns.ValueText(r.wwtVal)), 0.88, 0.74, 0.45)
            GameTooltip:Show()
        end
    end

    local function reward(y, r)
        usedR = usedR + 1
        local b = rows[usedR]
        local _, _, cw = metrics()
        if not b then
            b = CreateFrame("Button", nil, child, BackdropTemplateMixin and "BackdropTemplate" or nil)
            b.iconBrd = b:CreateTexture(nil, "BORDER")
            b.iconBrd:SetSize(34, 34)
            b.iconBrd:SetPoint("LEFT", 5, 0)
            b.icon = b:CreateTexture(nil, "ARTWORK")
            b.icon:SetSize(32, 32)
            b.icon:SetPoint("CENTER", b.iconBrd, "CENTER")
            b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            b.name = b:CreateFontString(nil, "OVERLAY", C.dfont.body)
            b.name:SetPoint("LEFT", b.iconBrd, "RIGHT", 9, 0)
            b.name:SetJustifyH("LEFT")
            b.name:SetWordWrap(false)
            b.tag = b:CreateFontString(nil, "OVERLAY", C.dfont.small)
            b.tag:SetPoint("RIGHT", -8, 0)
            b.tag:SetJustifyH("RIGHT")
            b.hl = b:CreateTexture(nil, "HIGHLIGHT")
            b.hl:SetAllPoints()
            b:RegisterForClicks("LeftButtonUp")
            b:SetScript("OnEnter", rowEnter)
            b:SetScript("OnLeave", C.hideTips)
            b:SetScript("OnClick", function(self)
                if not self.itemID then return end
                if IsModifiedClick and IsModifiedClick("CHATLINK") and ChatEdit_InsertLink then
                    local link = itemInfo and select(2, itemInfo(self.itemID))
                    if link then ChatEdit_InsertLink(link) end
                    return
                end
                local u = C.upgrade(self.itemID)
                if u and u.needsTrain then
                    local _, npc = C.trainInfo(u)
                    if npc then C.goNpc(npc, u.trainSkill) end
                end
            end)
            rows[usedR] = b
        end
        local ib = C.itemBorder or C.border
        b.iconBrd:SetColorTexture(ib[1], ib[2], ib[3], ib[4] or 0.9)
        b.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
        b.itemID, b.reward = r.itemID, r
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
        b:SetSize(cw, 42)
        b.icon:SetTexture(r.tex or (getIcon and getIcon(r.itemID)) or 134400)
        local q = r.quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[r.quality]
        local name = (r.name or itemName(r.itemID)) .. ((r.count or 1) > 1 and (" x" .. r.count) or "")
        b.name:SetFontObject(C.dfont.body)
        b.name:SetText(name)
        if q then b.name:SetTextColor(q.r, q.g, q.b) else b.name:SetTextColor(C.text[1], C.text[2], C.text[3]) end
        local u = C.upgrade(r.itemID)
        local tagText = u and C.upgradeText(u) or ""
        local tc = (u and u.needsTrain) and C.shop or (C.upgradeBig(u) and C.done or C.dim)
        local featured = C.upgradeBig(u)
        if tagText == "" and r.wwtVal and r.wwtVal > 0 then
            local suffix = r.wwtSrc == "disenchant" and (" " .. L.QT_WWT_VAL_DE) or ""
            tagText = (r.wwtBestChoice and "|cffffd100* |r" or "") .. ns.ValueText(r.wwtVal) .. suffix
            tc = r.wwtBestChoice and C.shop or C.dim
            if r.wwtBestChoice then featured = true end
        end
        b.featured = featured and tc or nil
        if b.SetBackdrop then
            b:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
            if b.featured then
                local rbg = surfaceBg(b.featured, 0.18, 0.76)
                local rbr = cardBorder(b.featured, 0.50)
                b:SetBackdropColor(rbg[1], rbg[2], rbg[3], rbg[4])
                b:SetBackdropBorderColor(rbr[1], rbr[2], rbr[3], rbr[4])
            else
                local rbg = surfaceBg(nil, 0, 0.68)
                local rbr = cardBorder(nil)
                b:SetBackdropColor(rbg[1], rbg[2], rbg[3], rbg[4])
                b:SetBackdropBorderColor(rbr[1], rbr[2], rbr[3], rbr[4])
            end
        end
        b.tag:SetFontObject(C.dfont.small)
        b.tag:SetText(tagText)
        b.tag:SetTextColor(tc[1], tc[2], tc[3])
        b.name:ClearAllPoints()
        b.name:SetPoint("LEFT", b.iconBrd, "RIGHT", 9, 0)
        b.name:SetPoint("RIGHT", b.tag, "LEFT", -8, 0)
        b:Show()
        return y + 46
    end

    local function updateScrollBar()
        if not (sf and scrollBar) then return end
        local sfH = sf:GetHeight()
        if not sfH or sfH < 10 then
            sfH = DH - (win.hi or 1) - (win.bandH or 62) - 8 - 56
        end
        local childH = math.max(1, child:GetHeight() or 1)
        local maxScroll = math.max(0, childH - sfH)
        local curScroll = math.max(0, math.min(maxScroll, sf:GetVerticalScroll() or 0))
        if win.topFade then
            win.topFade:SetShown(maxScroll > 1 and curScroll > 2)
        end
        if win.botFade then
            win.botFade:SetShown(maxScroll > 1 and curScroll < maxScroll - 2)
        end
        if maxScroll <= 1 then
            scrollBar:Hide()
            return
        end
        scrollBar:Show()
        local trackH = scrollBar:GetHeight()
        if not trackH or trackH < 10 then trackH = sfH end
        local thumbH = math.max(24, math.floor(trackH * (sfH / childH)))
        local offset = math.floor((curScroll / maxScroll) * math.max(0, trackH - thumbH))
        scrollBar.thumbH = thumbH
        scrollBar.thumb:SetHeight(thumbH)
        scrollBar.thumb:ClearAllPoints()
        scrollBar.thumb:SetPoint("TOP", scrollBar, "TOP", 0, -offset)
    end

    local function updateLayout()
        if not win then return end
        local hi, pad, cw = metrics()
        win.band:ClearAllPoints()
        win.band:SetPoint("TOPLEFT", hi, -hi)
        win.band:SetPoint("TOPRIGHT", -hi, -hi)
        win.close:ClearAllPoints()
        win.close:SetPoint("TOPRIGHT", win.band, "TOPRIGHT", -(pad - hi - 2), -10)
        win.title:ClearAllPoints()
        win.title:SetPoint("TOPLEFT", win.band, "TOPLEFT", pad - hi, -12)
        win.share:ClearAllPoints()
        win.share:SetPoint("RIGHT", win.close, "LEFT", -6, 0)
        win.title:SetPoint("RIGHT", win.share, "LEFT", -10, 0)
        win.meta:ClearAllPoints()
        win.meta:SetPoint("TOPLEFT", win.title, "BOTTOMLEFT", 0, -5)
        win.meta:SetPoint("RIGHT", win.band, "RIGHT", -(pad - hi), 0)

        local titleH = math.max(17, math.ceil(win.title:GetStringHeight() or 18))
        local metaH = math.max(13, math.ceil(win.meta:GetStringHeight() or 14))
        local pillH = 0
        if win.statusPill and win.statusPill:IsShown() then
            win.statusPill:ClearAllPoints()
            win.statusPill:SetPoint("TOPLEFT", win.meta, "BOTTOMLEFT", 0, -7)
            pillH = win.statusPill:GetHeight() + 7
            if win.costPill and win.costPill:IsShown() then
                win.costPill:ClearAllPoints()
                win.costPill:SetPoint("LEFT", win.statusPill, "RIGHT", 6, 0)
            end
            if win.worthPill and win.worthPill:IsShown() then
                win.worthPill:ClearAllPoints()
                local after = (win.costPill and win.costPill:IsShown()) and win.costPill or win.statusPill
                win.worthPill:SetPoint("LEFT", after, "RIGHT", 6, 0)
            end
        end
        local bandH = math.max(62, 12 + titleH + 5 + metaH + pillH + 12)
        win.hi, win.bandH = hi, bandH
        win.band:SetHeight(bandH)

        sf:ClearAllPoints()
        sf:SetPoint("TOPLEFT", win, "TOPLEFT", pad, -(hi + bandH + 6))
        sf:SetPoint("BOTTOMRIGHT", win, "BOTTOMLEFT", DW - pad - 8, 52)
        child:SetWidth(cw)

        if win.topFade then
            win.topFade:ClearAllPoints()
            win.topFade:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, 0)
            win.topFade:SetPoint("TOPRIGHT", sf, "TOPRIGHT", 0, 0)
        end
        if win.botFade then
            win.botFade:ClearAllPoints()
            win.botFade:SetPoint("BOTTOMLEFT", sf, "BOTTOMLEFT", 0, 0)
            win.botFade:SetPoint("BOTTOMRIGHT", sf, "BOTTOMRIGHT", 0, 0)
        end
        if win.fadeLayer then
            win.fadeLayer:SetFrameLevel(sf:GetFrameLevel() + 5)
        end

        scrollBar:ClearAllPoints()
        scrollBar:SetPoint("TOPRIGHT", win, "TOPLEFT", DW - (pad - 2), -(hi + bandH + 6))
        scrollBar:SetPoint("BOTTOMRIGHT", win, "BOTTOMLEFT", DW - (pad - 2), 52)

        win.foot:ClearAllPoints()
        win.foot:SetPoint("BOTTOMLEFT", hi, 44)
        win.foot:SetPoint("BOTTOMRIGHT", win, "BOTTOMLEFT", DW - hi, 44)

        local innerW = DW - 2 * pad
        local goW = math.max(106, math.floor(innerW * 0.28))
        local secW = math.max(72, math.floor(innerW * 0.19))
        local abW = math.max(90, math.floor(innerW * 0.23))
        win.go:SetWidth(goW)
        win.go:ClearAllPoints()
        win.go:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", pad, 10)
        win.map:SetWidth(secW)
        win.map:ClearAllPoints()
        win.map:SetPoint("LEFT", win.go, "RIGHT", 8, 0)
        win.link:SetWidth(secW)
        win.link:ClearAllPoints()
        win.link:SetPoint("LEFT", win.map, "RIGHT", 8, 0)
        win.abandon:SetWidth(abW)
        win.abandon:ClearAllPoints()
        win.abandon:SetPoint("BOTTOMRIGHT", win, "BOTTOMLEFT", DW - pad, 10)
        if win.side then
            win.side:ClearAllPoints()
            win.side:SetPoint("TOPLEFT", win, "TOPLEFT", DW, -(hi + bandH + 6))
            win.side:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -pad, 10)
        end
    end

    local function makeDetailButton(parent, label, width, kind)
        local b = CreateFrame("Button", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        b:SetSize(width, 28)
        b:RegisterForClicks("LeftButtonUp")
        if b.SetMotionScriptsWhileDisabled then b:SetMotionScriptsWhileDisabled(true) end
        b.kind = kind or "secondary"
        local fs = b:CreateFontString(nil, "OVERLAY", C.dfont.small)
        fs:SetPoint("LEFT", 6, 0)
        fs:SetPoint("RIGHT", -6, 0)
        fs:SetJustifyH("CENTER")
        fs:SetWordWrap(false)
        b.label = fs
        function b:SetText(txt)
            self.label:SetText(txt or "")
        end
        function b:GetText()
            return self.label:GetText()
        end
        b:SetText(label)
        function b:Paint()
            local enabled = self:IsEnabled()
            local hb = hairlineBorder()
            local bgR, bgG, bgB, bgA
            local brR, brG, brB, brA
            local txR, txG, txB, txA = C.text[1], C.text[2], C.text[3], 1
            if not enabled then
                local dbg = surfaceBg(nil, 0, 0.28)
                bgR, bgG, bgB, bgA = dbg[1], dbg[2], dbg[3], dbg[4]
                brR, brG, brB, brA = hb[1], hb[2], hb[3], hb[4] * 0.45
                txR, txG, txB, txA = C.dim[1], C.dim[2], C.dim[3], 0.48
            elseif self.kind == "primary" then
                bgR, bgG, bgB = C.accent[1], C.accent[2], C.accent[3]
                bgA = self.pressed and 0.36 or (self.hot and 0.28 or 0.18)
                brR, brG, brB = C.accent[1], C.accent[2], C.accent[3]
                brA = self.hot and 0.92 or 0.60
                txR, txG, txB = contrastOn(C.accent)
            elseif self.kind == "danger" then
                bgR, bgG, bgB = 0.85, 0.20, 0.18
                bgA = self.pressed and 0.36 or (self.hot and 0.26 or 0.14)
                brR, brG, brB = 0.90, 0.28, 0.25
                brA = self.hot and 0.90 or 0.50
                if self.hot then txR, txG, txB = 1, 0.80, 0.76 else txR, txG, txB = 0.96, 0.58, 0.54 end
            else
                local sbg = surfaceBg(self.hot and C.accent or nil, self.hot and 0.10 or 0, self.pressed and 0.96 or (self.hot and 0.88 or 0.68))
                bgR, bgG, bgB, bgA = sbg[1], sbg[2], sbg[3], sbg[4]
                if self.hot then
                    brR, brG, brB, brA = C.accent[1], C.accent[2], C.accent[3], 0.72
                    txR, txG, txB = C.title[1], C.title[2], C.title[3]
                else
                    brR, brG, brB, brA = hb[1], hb[2], hb[3], hb[4]
                end
            end
            if self.SetBackdrop then
                self:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
                self:SetBackdropColor(bgR, bgG, bgB, bgA)
                self:SetBackdropBorderColor(brR, brG, brB, brA)
            end
            self.label:SetFontObject(C.dfont.small)
            self.label:SetTextColor(txR, txG, txB, txA)
        end
        b:SetScript("OnEnter", function(self)
            self.hot = true
            self:Paint()
            if self.tipFn then self:tipFn() end
        end)
        b:SetScript("OnLeave", function(self)
            self.hot = false
            self.pressed = false
            self:Paint()
            GameTooltip:Hide()
        end)
        b:SetScript("OnMouseDown", function(self)
            if not self:IsEnabled() then return end
            self.pressed = true
            self:Paint()
        end)
        b:SetScript("OnMouseUp", function(self)
            self.pressed = false
            self:Paint()
        end)
        b:SetScript("OnEnable", b.Paint)
        b:SetScript("OnDisable", b.Paint)
        b:Paint()
        return b
    end

    local function makeCloseButton(parent)
        local b = CreateFrame("Button", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        b:SetSize(24, 24)
        b:RegisterForClicks("LeftButtonUp")
        if b.CreateLine then
            local function diag(x1, y1, x2, y2)
                local ln = b:CreateLine(nil, "ARTWORK")
                ln:SetThickness(1.6)
                ln:SetStartPoint("CENTER", x1, y1)
                ln:SetEndPoint("CENTER", x2, y2)
                return ln
            end
            b.x1 = diag(-5, 5, 5, -5)
            b.x2 = diag(-5, -5, 5, 5)
        else
            b.glyph = b:CreateFontString(nil, "OVERLAY", C.dfont.title)
            b.glyph:SetPoint("CENTER", 0, 1)
            b.glyph:SetText("x")
        end
        function b:Paint()
            local hb = hairlineBorder()
            local sbg = surfaceBg(nil, 0, 0.55)
            local bgR, bgG, bgB, bgA = sbg[1], sbg[2], sbg[3], sbg[4]
            local brR, brG, brB, brA = hb[1], hb[2], hb[3], hb[4] * 0.85
            local fgR, fgG, fgB = proseColor()[1], proseColor()[2], proseColor()[3]
            if self.hot or self.pressed then
                bgR, bgG, bgB = 0.88, 0.24, 0.22
                bgA = self.pressed and 0.42 or 0.28
                brR, brG, brB, brA = 0.95, 0.36, 0.32, 0.85
                fgR, fgG, fgB = 1, 0.92, 0.90
            end
            if self.SetBackdrop then
                self:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
                self:SetBackdropColor(bgR, bgG, bgB, bgA)
                self:SetBackdropBorderColor(brR, brG, brB, brA)
            end
            if self.x1 then
                self.x1:SetColorTexture(fgR, fgG, fgB, 1)
                self.x2:SetColorTexture(fgR, fgG, fgB, 1)
            elseif self.glyph then
                self.glyph:SetTextColor(fgR, fgG, fgB)
            end
        end
        b:SetScript("OnEnter", function(self)
            self.hot = true
            self:Paint()
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetText(CLOSE or "Close", 1, 1, 1)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function(self)
            self.hot = false
            self.pressed = false
            self:Paint()
            GameTooltip:Hide()
        end)
        b:SetScript("OnMouseDown", function(self)
            self.pressed = true
            self:Paint()
        end)
        b:SetScript("OnMouseUp", function(self)
            self.pressed = false
            self:Paint()
        end)
        b:SetScript("OnClick", function() win:Hide() end)
        b:Paint()
        return b
    end

    local function setStatusPill(label, col, p)
        p = p or (win and win.statusPill)
        if not p then return end
        if not label or not col then
            p:Hide()
            return
        end
        p.label:SetFontObject(C.dfont.small)
        p.label:SetText(label)
        p.label:SetTextColor(col[1], col[2], col[3])
        local tw = math.max(34, math.ceil(p.label:GetStringWidth() or 40))
        p:SetSize(tw + 16, 20)
        if p.SetBackdrop then
            p:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
            p:SetBackdropColor(col[1], col[2], col[3], 0.14)
            p:SetBackdropBorderColor(col[1], col[2], col[3], 0.45)
        end
        p:Show()
    end

    -- The "where to look" cards of the quest (split from refresh: Lua 5.1 allows 60 upvalues per function).
    local function renderLook(y, id, complete, pc, cw)
        -- Where to look: the mobs, objects and places the objectives name (and the few that drop a quest item), each
        -- with its model, rank, level and the places it is at. Every place is a button: it puts a waypoint there, so
        -- the player can run from one to the next. The player's own zone comes first, the nearest place first.
        win.mobRows = win.mobRows or {}
        local usedMob = 0
        local function placeClick(self)
            if self.area then C.forQuest(current, pointTo, self.area, self.px, self.py, self.title) end
        end
        if not complete then
            loadZones()
            local pos = playerPos()
            for _, t in ipairs(C.lookTargets(id)) do
              if C.lookOpen(id, t) then
                local npc = t.kind == "npc" and t.id or nil
                local rank = npc and field(QDB.Npc, npc, "rank")
                local lo, hi = npc and field(QDB.Npc, npc, "minLevel"), npc and field(QDB.Npc, npc, "maxLevel")
                local spawns = t.spawns or field(t.ent, t.id, "spawns")
                local routes = npc and field(QDB.Npc, npc, "waypoints")
                local acc, total = {}, 0
                local function gather(area, coords, isSpawn)
                    if type(coords) ~= "table" then return end
                    for _, c in ipairs(coords) do
                        if type(c) == "table" and c[1] and c[2] and c[1] >= 0 then
                            local z = acc[area] or { area = area, pts = {} }
                            z.pts[#z.pts + 1] = c
                            acc[area] = z
                            if isSpawn then total = total + 1 end
                        end
                    end
                end
                if type(spawns) == "table" then
                    for area, coords in pairs(spawns) do gather(area, coords, true) end
                end
                local patrols = false
                if type(routes) == "table" then
                    for area, list in pairs(routes) do
                        for _, route in ipairs(type(list) == "table" and list or {}) do
                            if type(route) == "table" and #route >= 2 then
                                patrols = true
                                gather(area, route, false)
                            end
                        end
                    end
                end
                local zones = {}
                for area, z in pairs(acc) do
                    -- Spots closer than one grid cell (8% of the map) count as one place.
                    local cells = {}
                    for _, c in ipairs(z.pts) do
                        local k = math.floor(c[1] / 8) * 100 + math.floor(c[2] / 8)
                        local cell = cells[k] or { x = 0, y = 0, n = 0 }
                        cell.x, cell.y, cell.n = cell.x + c[1], cell.y + c[2], cell.n + 1
                        cells[k] = cell
                    end
                    local places = {}
                    for _, cell in pairs(cells) do
                        places[#places + 1] = { x = cell.x / cell.n, y = cell.y / cell.n, n = cell.n }
                    end
                    local mine = pos and pos.map and pos.map == (zone.areaToMap[area] or zone.areaToMap[canon(area)])
                    table.sort(places, function(a, b)
                        if mine then
                            local da = (a.x - pos.x) ^ 2 + (a.y - pos.y) ^ 2
                            local db = (b.x - pos.x) ^ 2 + (b.y - pos.y) ^ 2
                            if da ~= db then return da < db end
                        end
                        if a.n ~= b.n then return a.n > b.n end
                        return a.x < b.x
                    end)
                    zones[#zones + 1] = { area = area, name = areaName(canon(area)), n = #z.pts, places = places,
                        here = canon(area) == here.area }
                end
                table.sort(zones, function(a, b)
                    if a.here ~= b.here then return a.here end
                    if a.n ~= b.n then return a.n > b.n end
                    return a.name < b.name
                end)
                local rare = rank == 2 or rank == 4
                local head = {}
                local friendly = npc and C.friendlyOnly(npc)
                if friendly then
                    head[#head + 1] = L.QT_D_TALK
                elseif npc then
                    local tag = rare and L.QT_D_RARE or (rank == 3 and L.QT_BOSS_HINT) or (rank == 1 and L.QT_D_ELITE) or nil
                    local validLo = type(lo) == "number" and lo > 0 and lo < 999
                    local validHi = validLo and type(hi) == "number" and hi > lo and hi < 999
                    local lvl = validLo and (validHi and (lo .. "-" .. hi) or tostring(lo)) or "??"
                    head[#head + 1] = L.QT_D_LEVEL:format(lvl) .. (tag and ("  ·  " .. tag) or "")
                elseif t.kind == "obj" then
                    head[#head + 1] = L.QT_D_OBJECT
                else
                    head[#head + 1] = L.QT_D_SPOT_HINT
                end
                if #t.drops > 0 then
                    local verb = friendly and L.QT_D_GIVES or npc and L.QT_D_DROPS or L.QT_D_FOUND
                    head[#head + 1] = "|cff8fd0ff" .. verb:format(table.concat(t.drops, ", ")) .. "|r"
                    if friendly then
                        for _, item in ipairs(t.items) do
                            local trade = C.tradeText(item, t.name)
                            if trade then head[#head + 1] = "|cffffd100" .. trade .. "|r" end
                        end
                    end
                end
                -- A vendor: what it sells for the quest and the price (when known for sure).
                if t.sells and #t.sells > 0 then
                    local parts = {}
                    for _, itemID in ipairs(t.sells) do
                        local price = C.buyPrice(itemID)
                        local money = price and ns.FormatMoney(price)
                        parts[#parts + 1] = itemLabel(itemID) .. (money and (" (" .. money .. ")") or "")
                    end
                    head[#head + 1] = "|cffffd100" .. L.QT_D_SELLS:format(table.concat(parts, ", ")) .. "|r"
                end
                usedMob = usedMob + 1
                if usedMob == 1 then y = section(y, L.QT_D_LOOK) end
                local row = win.mobRows[usedMob]
                if not row then
                    row = CreateFrame("Frame", nil, child, BackdropTemplateMixin and "BackdropTemplate" or nil)
                    -- The face (a flat round portrait); an icon in its place for an object or a spot.
                    row.face = makePortrait(row, 64)
                    row.face:SetPoint("TOPLEFT", 10, -10)
                    row.noModel = row:CreateTexture(nil, "ARTWORK")
                    row.noModel:SetSize(40, 40)
                    row.noModel:SetPoint("CENTER", row.face, "CENTER")
                    row.noModel:Hide()
                    row.name = row:CreateFontString(nil, "OVERLAY")
                    row.name:SetJustifyH("LEFT")
                    row.name:SetWordWrap(false)
                    row.info = row:CreateFontString(nil, "OVERLAY")
                    row.info:SetJustifyH("LEFT")
                    row.info:SetJustifyV("TOP")
                    row.info:SetWordWrap(true)
                    row.note = row:CreateFontString(nil, "OVERLAY")
                    row.note:SetJustifyH("LEFT")
                    row.note:SetJustifyV("TOP")
                    row.note:SetWordWrap(true)
                    row.zoneLbl, row.places = {}, {}
                    win.mobRows[usedMob] = row
                end
                local col = rare and C.purple or ((rank == 1 or rank == 3) and C.warn or C.text)
                local left, tw = 84, math.max(40, cw - 94)
                row.name:SetFontObject(C.dfont.body)
                row.name:ClearAllPoints()
                row.name:SetPoint("TOPLEFT", row, "TOPLEFT", left, -8)
                row.name:SetWidth(tw)
                row.name:SetText(t.name)
                row.name:SetTextColor(col[1], col[2], col[3])
                row.info:SetFontObject(C.dfont.small)
                if row.info.SetSpacing then row.info:SetSpacing(3) end
                row.info:ClearAllPoints()
                row.info:SetPoint("TOPLEFT", row, "TOPLEFT", left, -26)
                row.info:SetWidth(tw)
                row.info:SetText(table.concat(head, "\n"))
                row.info:SetTextColor(pc[1], pc[2], pc[3])
                local cy = 26 + math.ceil(row.info:GetStringHeight() or 12) + 6
                -- A mob in a dungeon (a boss, or trash such as the Blackrock Bracer droppers): its dungeon / wing; a
                -- click shows the entrance on the map, a right-click opens it in the Dungeon Journal.
                local dungeon = npc and not friendly and (C.isBoss(npc) and C.bossDungeon(npc, t.name) or C.npcWing(npc))
                    or nil
                if dungeon then
                    local b = row.dungeonBtn
                    if not b then
                        b = CreateFrame("Button", nil, row)
                        b.bg = b:CreateTexture(nil, "BACKGROUND")
                        b.bg:SetAllPoints()
                        b.icon = b:CreateTexture(nil, "ARTWORK")
                        b.icon:SetSize(12, 12)
                        b.icon:SetPoint("LEFT", 5, 0)
                        b.icon:SetTexture(C.portal)
                        b.fs = b:CreateFontString(nil, "OVERLAY")
                        b.fs:SetPoint("LEFT", b.icon, "RIGHT", 4, 0)
                        b.hl = b:CreateTexture(nil, "HIGHLIGHT")
                        b.hl:SetAllPoints()
                        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
                        b:SetScript("OnClick", function(self, button)
                            if button == "RightButton" and C.openDungeonJournal(self.dungeon) then return end
                            C.goDungeon(self.dungeon, self.boss)
                        end)
                        b:SetScript("OnEnter", function(self)
                            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                            GameTooltip:SetText(self.dungeon or "?", 1, 0.82, 0)
                            GameTooltip:AddLine(L.QT_D_DUNGEON_TIP, 0.4, 1, 0.4)
                            if C.canOpenDungeonJournal(self.dungeon) then
                                GameTooltip:AddLine(L.QT_D_DUNGEON_JOURNAL_TIP, 0.4, 1, 0.4)
                            end
                            GameTooltip:Show()
                        end)
                        b:SetScript("OnLeave", C.hideTips)
                        row.dungeonBtn = b
                    end
                    b.dungeon, b.boss = dungeon, t.name
                    b.bg:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.14)
                    b.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
                    b.fs:SetFontObject(C.dfont.small)
                    b.fs:SetText(L.QT_D_DUNGEON_MAP:format(dungeon))
                    b.fs:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
                    b:SetSize(math.min(tw, math.ceil(b.fs:GetStringWidth() or 100) + 26), 19)
                    b:ClearAllPoints()
                    b:SetPoint("TOPLEFT", row, "TOPLEFT", left, -cy)
                    b:Show()
                    cy = cy + 25
                elseif row.dungeonBtn then
                    row.dungeonBtn:Hide()
                end
                local usedZ, usedP = 0, 0
                local title = field(QDB.Quest, id, "name")
                for zi = 1, math.min(#zones, 3) do
                    local z = zones[zi]
                    usedZ = usedZ + 1
                    local lbl = row.zoneLbl[usedZ]
                    if not lbl then
                        lbl = row:CreateFontString(nil, "OVERLAY")
                        lbl:SetJustifyH("LEFT")
                        row.zoneLbl[usedZ] = lbl
                    end
                    lbl:SetFontObject(C.dfont.small)
                    lbl:ClearAllPoints()
                    lbl:SetPoint("TOPLEFT", row, "TOPLEFT", left, -cy)
                    lbl:SetText(L.QT_D_ZONE_PLACES:format(z.name))
                    lbl:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
                    lbl:Show()
                    cy = cy + 16
                    local px = left
                    for pi = 1, math.min(#z.places, 8) do
                        usedP = usedP + 1
                        local b = row.places[usedP]
                        if not b then
                            b = CreateFrame("Button", nil, row)
                            b.bg = b:CreateTexture(nil, "BACKGROUND")
                            b.bg:SetAllPoints()
                            b.fs = b:CreateFontString(nil, "OVERLAY")
                            b.fs:SetPoint("CENTER")
                            b.hl = b:CreateTexture(nil, "HIGHLIGHT")
                            b.hl:SetAllPoints()
                            b:RegisterForClicks("LeftButtonUp")
                            b:SetScript("OnClick", placeClick)
                            b:SetScript("OnEnter", function(self)
                                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                                GameTooltip:AddLine(L.QT_D_PLACE_TIP, 0.4, 1, 0.4)
                                GameTooltip:Show()
                            end)
                            b:SetScript("OnLeave", C.hideTips)
                            row.places[usedP] = b
                        end
                        b.bg:SetColorTexture(C.info[1], C.info[2], C.info[3], 0.16)
                        b.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
                        b.fs:SetFontObject(C.dfont.small)
                        b.fs:SetText(("%d, %d"):format(z.places[pi].x + 0.5, z.places[pi].y + 0.5))
                        b.fs:SetTextColor(C.info[1], C.info[2], C.info[3])
                        local bw = 62
                        if px + bw > left + tw and px > left then
                            px = left
                            cy = cy + 22
                        end
                        b:SetSize(bw, 19)
                        b:ClearAllPoints()
                        b:SetPoint("TOPLEFT", row, "TOPLEFT", px, -cy)
                        b.area, b.px, b.py, b.title = z.area, z.places[pi].x, z.places[pi].y, t.name .. (title and (" - " .. title) or "")
                        b:Show()
                        px = px + bw + 4
                    end
                    cy = cy + 25
                end
                for i = usedZ + 1, #row.zoneLbl do row.zoneLbl[i]:Hide() end
                for i = usedP + 1, #row.places do row.places[i]:Hide() end
                local notes = {}
                if rare then notes[#notes + 1] = "|cffb899ff" .. L.QT_D_RARE_NOTE .. "|r" end
                if patrols then notes[#notes + 1] = "|cff8fd0ff" .. L.QT_D_PATROL .. "|r" end
                if not rare and total > 0 and total <= 3 and t.kind ~= "spot" then
                    notes[#notes + 1] = "|cffffa040" .. L.QT_D_FEW_SPAWNS .. "|r"
                end
                local noteText = #notes > 0 and table.concat(notes, "\n") or nil
                row.note:SetFontObject(C.dfont.small)
                if row.note.SetSpacing then row.note:SetSpacing(3) end
                row.note:ClearAllPoints()
                row.note:SetPoint("TOPLEFT", row, "TOPLEFT", left, -cy)
                row.note:SetWidth(tw)
                row.note:SetText(noteText or "")
                if noteText then
                    cy = cy + math.ceil(row.note:GetStringHeight() or 12) + 6
                end
                local h = math.max(96, cy + 6)
                local bg = surfaceBg(rare and C.purple or nil, rare and 0.14 or 0, 0.74)
                local br = cardBorder(rare and C.purple or nil, rare and 0.36 or nil)
                if row.SetBackdrop then
                    row:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
                    row:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 0.72)
                    row:SetBackdropBorderColor(br[1], br[2], br[3], br[4] or 0.3)
                end
                row:ClearAllPoints()
                row:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
                row:SetSize(cw, h)
                row:Show()
                if npc then
                    row.noModel:Hide()
                    row.face:Show()
                    setPortrait(row.face, npc)
                else
                    -- No face for an object or a place: an icon in its place.
                    row.face:Hide()
                    row.noModel:SetTexture(t.kind == "obj" and "Interface/Icons/INV_Misc_Gear_01" or "Interface/Icons/INV_Misc_Map_01")
                    row.noModel:SetDesaturated(false)
                    row.noModel:SetAlpha(1)
                    row.noModel:Show()
                end
                y = y + h + 5
              end
            end
        end
        for i = usedMob + 1, #win.mobRows do win.mobRows[i]:Hide() end
        return y
    end

    local function refresh()
        if not (win and win:IsShown() and current) then return end
        usedT, usedR, usedM, usedCal, usedCard = 0, 0, 0, 0, 0
        local id = current
        local logIndex = C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(id)
        local inLog = logIndex and logIndex > 0 and onQuest(id)
        local complete = inLog and C_QuestLog.IsComplete(id)
        local failed = inLog and C_QuestLog.IsFailed and C_QuestLog.IsFailed(id)
        -- Turned in already (not in the log): the player cannot take it again, and must see that at once.
        local alreadyDone = not inLog and done(id)
        if inLog and not failed and not (C.frame and C.frame:IsShown()) then C.refreshTimers() end
        local left, total
        if inLog and not failed then left, total = C.timeLeft(id) end
        local level = field(QDB.Quest, id, "questLevel")
        if inLog then
            local info = C_QuestLog.GetInfo(logIndex)
            level = info and (info.level or info.difficultyLevel) or level
        end
        local title = (inLog and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(id))
            or field(QDB.Quest, id, "name") or ("#" .. id)
        win.title:SetFontObject(C.dfont.title)
        win.title:SetText(title)
        win.title:SetTextColor(titleColor(level))
        local meta = {}
        meta[#meta + 1] = L.QT_D_LEVEL:format(level or 0)
        local z = questZone(id)
        if z then meta[#meta + 1] = areaName(z) end
        win.metaBase = table.concat(meta, "  ·  ")
        win.timedQuest = left and id or nil
        if left then
            local col = C.timerColor(left, total)
            meta[#meta + 1] = ("|cff%02x%02x%02x%s|r"):format(math.floor(col[1] * 255), math.floor(col[2] * 255), math.floor(col[3] * 255), C.timerText(left))
        elseif C.isWeekly(id, title) and not alreadyDone then
            local sec = C.weeklyResetSeconds()
            if sec then
                meta[#meta + 1] = ("|cff%02x%02x%02x%s|r"):format(math.floor(C.accent[1] * 255),
                    math.floor(C.accent[2] * 255), math.floor(C.accent[3] * 255),
                    L.QT_WEEKLY_RESETS:format(C.weeklyTimeText(sec)))
            end
        end
        win.meta:SetFontObject(C.dfont.small)
        win.meta:SetText(table.concat(meta, "  ·  "))
        local pc = proseColor()
        win.meta:SetTextColor(pc[1], pc[2], pc[3])
        if failed then
            setStatusPill(FAILED or "Failed", C.warn)
        elseif complete then
            setStatusPill(L.QT_COMPLETE, C.done)
        elseif alreadyDone then
            setStatusPill(L.QT_D_ALREADY_DONE, C.done)
        elseif not inLog then
            setStatusPill(L.QT_D_NOT_TAKEN, C.shop)
        else
            setStatusPill(L.QL_IN_LOG, C.info)
        end
        C.setT05CostPill(win.costPill, inLog and id)
        -- Why it is worth doing (an upgrade, a breadcrumb): a tag beside the status, the details on hover.
        win.worthLines = C.worth(id, true)
        local wtag, wcol = C.tag(id, true)
        if #win.worthLines > 0 and wtag then
            setStatusPill(wtag, wcol, win.worthPill)
        else
            setStatusPill(nil, nil, win.worthPill)
        end
        win.tree = C.chainTree(id)
        win.side:SetShown(win.tree ~= nil)
        win:SetWidth(win.tree and DW + win.sideW or DW)
        updateLayout()

        local _, _, cw = metrics()
        local y = 2
        if alreadyDone then
            local note = L.QT_D_ALREADY_DONE_NOTE
            if C.isWeekly(id, title) then
                local label = C.weeklyResetLabel(C.weeklyResetSeconds())
                note = label and L.QT_D_WEEKLY_DONE_NOTE:format(label) or L.QT_D_WEEKLY_DONE_NOTE_PLAIN
            end
            y = cardText(y, "|T" .. C.check .. ":14:14|t  " .. note, {
                bg = surfaceBg(C.done, 0.22, 0.80),
                border = cardBorder(C.done, 0.60),
                bar = C.done,
                barA = 1,
                color = C.done,
                padY = 8,
                gap = 6,
            })
        end
        y = section(y, L.QT_D_OBJECTIVES)
        -- A finished quest has nothing left to do here: its objectives fold into one line (click to open them).
        C.objOpen = C.objOpen or {}
        local showObj = not complete or C.objOpen[id] == true
        local tg = win.objToggle
        if complete then
            if not tg then
                tg = CreateFrame("Button", nil, child, BackdropTemplateMixin and "BackdropTemplate" or nil)
                tg.fs = tg:CreateFontString(nil, "OVERLAY")
                tg.fs:SetPoint("LEFT", 12, 0)
                tg.fs:SetPoint("RIGHT", -12, 0)
                tg.fs:SetJustifyH("LEFT")
                tg.fs:SetWordWrap(false)
                tg.hl = tg:CreateTexture(nil, "HIGHLIGHT")
                tg.hl:SetAllPoints()
                tg:RegisterForClicks("LeftButtonUp")
                tg:SetScript("OnClick", function(self)
                    if self.questID then
                        C.objOpen[self.questID] = not C.objOpen[self.questID]
                        refresh()
                    end
                end)
                win.objToggle = tg
            end
            tg.questID = id
            local bg = surfaceBg(C.done, 0.15, 0.68)
            local br = cardBorder(C.done, 0.34)
            if tg.SetBackdrop then
                tg:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
                tg:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 0.7)
                tg:SetBackdropBorderColor(br[1], br[2], br[3], br[4] or 0.3)
            end
            tg.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
            tg.fs:SetFontObject(C.dfont.body)
            tg.fs:SetText((showObj and L.QT_D_OBJ_HIDE or L.QT_D_OBJ_DONE))
            tg.fs:SetTextColor(C.done[1], C.done[2], C.done[3])
            tg:ClearAllPoints()
            tg:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
            tg:SetSize(cw, 28)
            tg:Show()
            y = y + 32
        elseif tg then
            tg:Hide()
        end
        local description, objectivesText
        if inLog and GetQuestLogQuestText then
            local ok, d, o = pcall(GetQuestLogQuestText, logIndex)
            if ok then description, objectivesText = d, o end
        end
        local hadLiveObj = false
        if inLog and showObj then
            for _, o in ipairs(C_QuestLog.GetQuestObjectives(id) or {}) do
                if o.text and o.text ~= "" then
                    hadLiveObj = true
                    if o.finished then
                        y = cardText(y, o.text, {
                            bg = surfaceBg(C.done, 0.15, 0.68),
                            border = cardBorder(C.done, 0.34),
                            bar = C.done,
                            barA = 0.75,
                            icon = C.check,
                            iconSize = 14,
                            color = { C.done[1] * 0.55 + C.dim[1] * 0.45, C.done[2] * 0.55 + C.dim[2] * 0.45, C.done[3] * 0.55 + C.dim[3] * 0.45 },
                            padY = 7,
                            gap = 5,
                        })
                    else
                        y = cardText(y, o.text, {
                            bg = surfaceBg(nil, 0, 0.74),
                            border = cardBorder(nil),
                            bar = C.accent,
                            barA = 0.85,
                            icon = C.dot,
                            iconSize = 6,
                            iconColor = C.accent,
                            color = C.text,
                            padY = 7,
                            gap = 5,
                            questID = id,
                            go = true,
                        })
                    end
                end
            end
        end
        if not (objectivesText and objectivesText ~= "") then
            local t = field(QDB.Quest, id, "objectivesText")
            if type(t) == "table" then objectivesText = table.concat(t, "\n") end
        end
        if showObj and objectivesText and objectivesText ~= "" then
            if hadLiveObj then
                y = cardText(y + 1, objectivesText, {
                    bg = sunkenBg(),
                    border = cardBorder(nil),
                    font = C.dfont.small,
                    color = pc,
                    spacing = 3,
                    padY = 7,
                    gap = 5,
                    questID = id,
                    go = true,
                })
            else
                y = cardText(y, objectivesText, {
                    bg = surfaceBg(nil, 0, 0.74),
                    border = cardBorder(nil),
                    bar = C.accent,
                    barA = 0.65,
                    color = C.text,
                    spacing = 3,
                    padY = 8,
                    gap = 5,
                    questID = id,
                    go = true,
                })
            end
        end

        -- The Dungeon Journal's guide, when it has this quest.
        local entry = journalQuest(id)
        if entry then
            local firstNote = true
            for _, key in ipairs({ "objective", "warning" }) do
                local s = (showObj or key ~= "objective") and journalText(id, entry, key)
                if s then
                    if firstNote then y = y + 3; firstNote = false end
                    y = callout(y, s, key == "warning" and C.warn or C.info)
                end
            end
        end

        y = renderLook(y, id, complete, pc, cw)

        local whereLines = {}
        local whereGo = {} -- { ent, id } the start / turn-in NPCs and objects, each a button that marks it on the map
        local by = field(QDB.Quest, id, inLog and "finishedBy" or "startedBy")
        if type(by) == "table" then
            local n = 0
            for _, ent in ipairs({ { QDB.Npc, by[1] }, { QDB.Object, by[2] } }) do
                for _, eid in ipairs(type(ent[2]) == "table" and ent[2] or {}) do
                    if n < 3 and field(ent[1], eid, "name") and type(field(ent[1], eid, "spawns")) == "table" then
                        n = n + 1
                        whereGo[n] = { ent[1], eid }
                    end
                end
            end
        end
        if type(by) == "table" then
            local who = names(QDB.Npc, by[1])
            if who == "" then who = names(QDB.Object, by[2]) end
            if who == "" and not inLog then who = names(QDB.Item, by[3]) end
            if who ~= "" and #whereGo == 0 then
                whereLines[#whereLines + 1] = (inLog and L.QT_ENDS or L.QT_STARTS):format("|cffffffff" .. who .. "|r")
            end
        end
        local minLevel = field(QDB.Quest, id, "requiredLevel")
        if not inLog and minLevel and minLevel > 0 then
            whereLines[#whereLines + 1] = L.QT_REQ_LEVEL:format(minLevel)
        end
        win.whereLinks = win.whereLinks or {}
        if #whereLines > 0 or #whereGo > 0 then
            y = section(y, L.QT_D_WHERE)
        end
        -- Each start / turn-in NPC (or object) is a line whose name is blue and underlined: a click marks it on the map.
        for i, g in ipairs(whereGo) do
            local b = win.whereLinks[i]
            if not b then
                b = CreateFrame("Button", nil, child, BackdropTemplateMixin and "BackdropTemplate" or nil)
                b.pre = b:CreateFontString(nil, "OVERLAY")
                b.pre:SetJustifyH("LEFT")
                b.nm = b:CreateFontString(nil, "OVERLAY")
                b.nm:SetJustifyH("LEFT")
                b.line = b:CreateTexture(nil, "ARTWORK")
                b.line:SetHeight(1)
                b:RegisterForClicks("LeftButtonUp")
                b:SetScript("OnClick", function(self)
                    if self.ent then C.forQuest(current, C.goEntity, self.ent, self.eid, self.title) end
                end)
                b:SetScript("OnEnter", function(self)
                    self.nm:SetTextColor(1, 1, 1)
                    self.line:SetColorTexture(1, 1, 1, 1)
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                    GameTooltip:AddLine(L.QT_D_PLACE_TIP, 0.4, 1, 0.4)
                    GameTooltip:Show()
                end)
                b:SetScript("OnLeave", function(self)
                    self.nm:SetTextColor(C.info[1], C.info[2], C.info[3])
                    self.line:SetColorTexture(C.info[1], C.info[2], C.info[3], 0.9)
                    C.hideTips()
                end)
                win.whereLinks[i] = b
            end
            b.ent, b.eid, b.title = g[1], g[2], field(QDB.Quest, id, "name")
            local fmt = inLog and L.QT_ENDS or L.QT_STARTS
            local pfx = fmt:match("^(.-)%%s")
            b.pre:SetFontObject(C.dfont.body)
            b.pre:SetText(pfx or "")
            b.pre:SetTextColor(pc[1], pc[2], pc[3])
            b.nm:SetFontObject(C.dfont.body)
            b.nm:SetText(field(g[1], g[2], "name") or "?")
            b.nm:SetTextColor(C.info[1], C.info[2], C.info[3])
            b.pre:ClearAllPoints()
            b.pre:SetPoint("LEFT", b, "LEFT", 12, 0)
            b.nm:ClearAllPoints()
            b.nm:SetPoint("LEFT", b.pre, "RIGHT", 0, 0)
            b.nm:SetWidth(math.max(20, math.min(b.nm:GetStringWidth() + 2, cw - 24 - b.pre:GetStringWidth())))
            b.line:SetColorTexture(C.info[1], C.info[2], C.info[3], 0.9)
            b.line:ClearAllPoints()
            b.line:SetPoint("TOPLEFT", b.nm, "BOTTOMLEFT", 0, 0)
            b.line:SetPoint("TOPRIGHT", b.nm, "BOTTOMRIGHT", 0, 0)
            local bg = surfaceBg(C.info, 0.08, 0.72)
            local br = cardBorder(nil)
            if b.SetBackdrop then
                b:SetBackdrop({ bgFile = C.dot, edgeFile = C.dot, edgeSize = 1 })
                b:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 0.72)
                b:SetBackdropBorderColor(br[1], br[2], br[3], br[4] or 0.3)
            end
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
            b:SetSize(cw, 30)
            b:Show()
            y = y + 33
        end
        for i = #whereGo + 1, #win.whereLinks do win.whereLinks[i]:Hide() end
        if #whereLines > 0 then
            y = cardText(y, table.concat(whereLines, "\n"), {
                bg = surfaceBg(C.info, 0.08, 0.72),
                border = cardBorder(nil),
                bar = C.info,
                barA = 0.65,
                color = pc,
                spacing = 4,
                padY = 8,
                gap = 3,
            })
        end

        local rewards = C.rewards(id)
        local xp = inLog and GetQuestLogRewardXP and select(2, pcall(GetQuestLogRewardXP, id))
        local money = inLog and GetQuestLogRewardMoney and select(2, pcall(GetQuestLogRewardMoney, id))
        xp = type(xp) == "number" and xp or 0
        money = type(money) == "number" and money or 0
        if #rewards > 0 or xp > 0 or money > 0 then
            for _, r in ipairs(rewards) do
                r.wwtVal, r.wwtSrc, r.wwtBestChoice = nil, nil, nil
            end
            local hasChoiceUpgrade, bestChoiceVal, bestChoiceRow = false, 0, nil
            local choiceCount = 0
            for _, r in ipairs(rewards) do
                r.wwtVal, r.wwtSrc = ns.ItemValue(r.itemID)
                if r.choice then
                    choiceCount = choiceCount + 1
                    if C.upgrade(r.itemID) then hasChoiceUpgrade = true end
                    if r.wwtVal and r.wwtVal > bestChoiceVal then
                        bestChoiceVal, bestChoiceRow = r.wwtVal, r
                    end
                end
            end
            if choiceCount > 1 and not hasChoiceUpgrade and bestChoiceRow and bestChoiceVal > 0 then
                bestChoiceRow.wwtBestChoice = true
            end
            y = section(y, L.QT_D_REWARDS)
            local line = {}
            if xp > 0 then line[#line + 1] = L.QT_D_XP:format(xp) end
            if money > 0 then line[#line + 1] = ns.FormatMoney(money) end
            if #line > 0 then
                y = cardText(y, table.concat(line, "   ·   "), {
                    bg = surfaceBg(C.shop, 0.14, 0.72),
                    border = cardBorder(C.shop, 0.36),
                    color = C.text,
                    padY = 7,
                    gap = #rewards > 0 and 6 or 4,
                })
            end
            local choiceShown = false
            for _, r in ipairs(rewards) do
                if r.choice and not choiceShown then
                    choiceShown = true
                    y = text(y + 2, 0, L.QT_D_CHOICE, C.dfont.small, pc)
                end
                y = reward(y, r)
            end
        end

        -- The quest chain, in the panel on the right: a progress bar, then every step with the zone it is done in;
        -- done steps ticked, the one shown marked, the ones in the log blue, the next one tagged. A click opens it.
        win.chainRows = win.chainRows or {}
        local usedC = 0
        local tree = win.tree
        if tree then
            local side = win.side
            local _, sidePad = metrics()
            local sideCw = win.sideW - sidePad - 14
            side.child:SetWidth(sideCw)
            local hb = cardBorder(nil)
            side.line:SetColorTexture(hb[1], hb[2], hb[3], hb[4])
            side.title:SetFontObject(C.dfont.small)
            side.title:SetTextColor(C.accent[1], C.accent[2], C.accent[3])
            side.title:SetText(L.QT_D_CHAIN:upper())
            side.count:SetFontObject(C.dfont.small)
            side.count:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
            -- Steps: the alternatives of one step (a quest handing out a random one) count once.
            local order, stepOf, stepDone, stepLog = {}, {}, {}, {}
            for i, n in ipairs(tree) do
                local key = n.group and ("g" .. n.group) or ("q" .. n.id)
                stepOf[i] = key
                if stepDone[key] == nil then
                    order[#order + 1] = key
                    stepDone[key] = false
                end
                if done(n.id) then stepDone[key] = true end
                if onQuest(n.id) then stepLog[key] = true end
            end
            local doneCount, nextKey = 0, nil
            for _, key in ipairs(order) do
                if stepDone[key] then
                    doneCount = doneCount + 1
                elseif not nextKey then
                    nextKey = key
                end
            end
            side.count:SetText(L.QT_D_CHAIN_DONE:format(doneCount, #order))
            side.barBg:SetColorTexture(C.barBg[1], C.barBg[2], C.barBg[3], math.max(0.35, C.barBg[4] or 0.4))
            side.barFill:SetColorTexture(C.done[1], C.done[2], C.done[3], 0.95)
            side.barFill:SetWidth(math.max(0.01, (sideCw - 2) * doneCount / math.max(1, #order)))
            local sy, curY = 0, 0
            for i, n in ipairs(tree) do
                usedC = usedC + 1
                local b = win.chainRows[usedC]
                if not b then
                    b = CreateFrame("Button", nil, side.child)
                    b.curBg = b:CreateTexture(nil, "BACKGROUND")
                    b.curBg:SetAllPoints()
                    b.curBg:Hide()
                    b.curBar = b:CreateTexture(nil, "BORDER")
                    b.curBar:SetPoint("TOPLEFT", 0, 0)
                    b.curBar:SetPoint("BOTTOMLEFT", 0, 0)
                    b.curBar:SetWidth(3)
                    b.curBar:Hide()
                    b.icon = b:CreateTexture(nil, "ARTWORK")
                    b.tag = b:CreateFontString(nil, "OVERLAY")
                    b.tag:SetPoint("TOPRIGHT", -6, -5)
                    b.label = b:CreateFontString(nil, "OVERLAY")
                    b.label:SetJustifyH("LEFT")
                    b.label:SetWordWrap(false)
                    b.zone = b:CreateFontString(nil, "OVERLAY")
                    b.zone:SetJustifyH("LEFT")
                    b.zone:SetWordWrap(false)
                    b.hl = b:CreateTexture(nil, "HIGHLIGHT")
                    b.hl:SetAllPoints()
                    b:RegisterForClicks("LeftButtonUp")
                    b:SetScript("OnClick", function(self)
                        if self.questID and self.questID ~= current then showDetails(self.questID) end
                    end)
                    b:SetScript("OnEnter", function(self)
                        if self.questID == current then return end
                        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
                        GameTooltip:AddLine(self.label:GetText() or "", 1, 1, 1)
                        GameTooltip:AddLine(L.QT_CLICK_DETAILS, 0.4, 1, 0.4)
                        GameTooltip:Show()
                    end)
                    b:SetScript("OnLeave", C.hideTips)
                    win.chainRows[usedC] = b
                end
                b.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
                local q = n.id
                local lvl = field(QDB.Quest, q, "questLevel")
                local name = field(QDB.Quest, q, "name") or ("#" .. q)
                local z = questZone(q)
                local zoneText = z and areaName(z) or nil
                if n.alt then
                    local one = L.QT_D_CHAIN_ONEOF:format(n.alt)
                    zoneText = zoneText and (one .. "  ·  " .. zoneText) or one
                end
                local x = math.min(n.depth, 3) * 10
                local h = zoneText and 36 or 24
                b.questID = q
                b:ClearAllPoints()
                b:SetPoint("TOPLEFT", side.child, "TOPLEFT", x, -sy)
                b:SetSize(sideCw - x, h)
                b.label:SetFontObject(C.dfont.body)
                b.label:SetText(("[%s] %s"):format(lvl and lvl > 0 and lvl or "?", name))
                b.zone:SetFontObject(C.dfont.small)
                b.zone:SetText(zoneText or "")
                b.zone:SetTextColor(C.dim[1], C.dim[2], C.dim[3])
                local col, tex, size, tint
                if n.current then
                    col, tex, size, tint = C.accent, C.arrow, 13, C.accent
                    b.curBg:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.14)
                    b.curBg:Show()
                    b.curBar:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.90)
                    b.curBar:Show()
                    curY = sy
                else
                    b.curBg:Hide()
                    b.curBar:Hide()
                    if done(q) then
                        col, tex, size, tint = C.dim, C.check, 13, nil
                    elseif onQuest(q) then
                        col, tex, size, tint = C.info, C.dot, 6, C.info
                    else
                        local r, g, bl = difficultyRGB(lvl)
                        col, tex, size, tint = { r, g, bl }, C.dot, 6, C.dim
                    end
                end
                local isNext = stepOf[i] == nextKey and not stepLog[nextKey] and not done(q)
                b.tag:SetFontObject(C.dfont.small)
                b.tag:SetText(isNext and L.QT_D_CHAIN_NEXT or "")
                b.tag:SetTextColor(C.shop[1], C.shop[2], C.shop[3])
                b.icon:SetTexture(tex)
                b.icon:SetSize(size, size)
                b.icon:ClearAllPoints()
                b.icon:SetPoint("TOPLEFT", (14 - size) / 2 + 5, -(5 + (13 - math.min(size, 13)) / 2))
                b.label:ClearAllPoints()
                b.label:SetPoint("TOPLEFT", 24, -4)
                b.label:SetPoint("RIGHT", b.tag, "LEFT", -4, 0)
                b.zone:ClearAllPoints()
                b.zone:SetPoint("TOPLEFT", 24, -20)
                b.zone:SetPoint("RIGHT", -6, 0)
                local t = tint or { 1, 1, 1 }
                b.icon:SetVertexColor(t[1], t[2], t[3])
                b.label:SetTextColor(col[1], col[2], col[3])
                b:Show()
                sy = sy + h + 2
            end
            side.child:SetHeight(math.max(1, sy))
            if win.sideFor ~= id then
                win.sideFor = id
                local sfH = side.sf:GetHeight()
                if not sfH or sfH < 10 then sfH = 400 end
                side.sf:SetVerticalScroll(math.max(0, math.min(math.max(0, sy - sfH), curY - 70)))
            end
        end
        for i = usedC + 1, #win.chainRows do win.chainRows[i]:Hide() end

        if description and description ~= "" then
            y = section(y, L.QT_D_DESCRIPTION)
            y = cardText(y, description, {
                bg = sunkenBg(),
                border = cardBorder(nil),
                padX = 12,
                padY = 10,
                spacing = 4,
                color = readingColor(),
                gap = 4,
            })
        end

        for i = usedT + 1, #texts do texts[i]:Hide() end
        for i = usedR + 1, #rows do rows[i]:Hide() end
        for i = usedM + 1, #marks do marks[i]:Hide() end
        for i = usedCal + 1, #callouts do callouts[i]:Hide() end
        for i = usedCard + 1, #cards do cards[i]:Hide() end
        child:SetHeight(math.max(1, y + 6))
        local sfH = sf:GetHeight()
        if not sfH or sfH < 10 then
            sfH = DH - (win.hi or 1) - (win.bandH or 62) - 8 - 56
        end
        local maxScroll = math.max(0, (y + 6) - sfH)
        if sf:GetVerticalScroll() > maxScroll then sf:SetVerticalScroll(maxScroll) end
        updateScrollBar()

        -- Buttons: go there, map (in the log), link, abandon (in the log).
        win.mode = complete and "turnin" or (inLog and "objective" or "giver")
        win.go:SetText(complete and L.QT_D_GO_TURNIN or (inLog and L.QT_D_GO or L.QT_D_GO_GIVER))
        win.go:SetEnabled(not alreadyDone)
        win.map:SetEnabled(inLog and not InCombatLockdown() or false)
        win.inLog = inLog
        win.abandon:SetEnabled(inLog and not InCombatLockdown() or false)
        win.share:SetEnabled(inLog and IsInGroup() and not InCombatLockdown() or false)
        win.share:Paint()
        win.go:Paint()
        win.map:Paint()
        win.link:Paint()
        win.abandon:Paint()
    end

    local function place()
        local pos = settings().detailPos
        win:ClearAllPoints()
        if pos then
            local x, y = pos[3], pos[4]
            if MonraScale then x, y = MonraScale.FromSaved(win, x, y) end
            win:SetPoint(pos[1], UIParent, pos[2], x, y)
        elseif C.frame and C.frame:IsShown() then
            -- Beside the tracker, on the side facing the middle of the screen.
            local cx = C.frame:GetCenter()
            local uiW = UIParent:GetWidth()
            local left = cx and uiW and (cx * C.frame:GetEffectiveScale() > uiW * UIParent:GetEffectiveScale() / 2)
            if left then
                win:SetPoint("TOPRIGHT", C.frame, "TOPLEFT", -8, 0)
            else
                win:SetPoint("TOPLEFT", C.frame, "TOPRIGHT", 8, 0)
            end
        else
            win:SetPoint("CENTER")
        end
        C.besideOtherWindow(win, _G.WhoWonThatLootBook)
    end

    local function build()
        win = CreateFrame("Frame", "QuestTrackerProDetailsFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        win:SetSize(DW, DH)
        -- Above the world map (HIGH) and whatever map addons pin on it, such as a cursor coordinates box.
        win:SetFrameStrata("DIALOG")
        if win.SetToplevel then win:SetToplevel(true) end
        win:SetClampedToScreen(true)
        win:SetMovable(true)
        win:EnableMouse(true)
        win:RegisterForDrag("LeftButton")
        win:SetScript("OnDragStart", win.StartMoving)
        if MonraScale then
            MonraScale.Register(win, { fit = true, place = function() if settings().detailPos then place() end end })
        end
        win:SetScript("OnDragStop", function(self)
            self:StopMovingOrSizing()
            local point, _, relativePoint, x, y = self:GetPoint()
            if MonraScale then x, y = MonraScale.ToSaved(self, x, y) end
            settings().detailPos = { point, relativePoint, x, y }
        end)
        local band = win:CreateTexture(nil, "BACKGROUND", nil, 1)
        win.band = band
        local sheen = win:CreateTexture(nil, "BACKGROUND", nil, 2)
        sheen:SetAllPoints(band)
        if sheen.SetGradient and CreateColor then
            sheen:SetColorTexture(1, 1, 1, 1)
            sheen:SetGradient("VERTICAL", CreateColor(1, 1, 1, 0), CreateColor(1, 1, 1, 0.05))
        else
            sheen:SetColorTexture(1, 1, 1, 0.02)
        end
        win.sheen = sheen
        local line = win:CreateTexture(nil, "BORDER")
        line:SetPoint("TOPLEFT", band, "BOTTOMLEFT")
        line:SetPoint("TOPRIGHT", band, "BOTTOMRIGHT")
        line:SetHeight(1)
        win.line = line
        win.close = makeCloseButton(win)
        win.close.padSkip = true
        -- Top right, beside the close button: share the quest with the party.
        win.share = makeDetailButton(win, L.QT_D_SHARE, 60, "secondary")
        win.share:SetHeight(24)
        win.share:SetScript("OnClick", function()
            if current and win.inLog then C.shareQuest(current) end
        end)
        win.share.tipFn = function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(L.QT_D_SHARE_TIP, 1, 1, 1)
            if not win.inLog then
                GameTooltip:AddLine(L.QT_D_NOT_TAKEN, C.dim[1], C.dim[2], C.dim[3], true)
            elseif not IsInGroup() then
                GameTooltip:AddLine(L.QT_SHARE_NO_GROUP, C.dim[1], C.dim[2], C.dim[3], true)
            elseif InCombatLockdown() then
                GameTooltip:AddLine(L.QC_COMBAT, C.warn[1], C.warn[2], C.warn[3], true)
            end
            GameTooltip:Show()
        end
        win.title = win:CreateFontString(nil, "OVERLAY", C.dfont.title)
        win.title:SetJustifyH("LEFT")
        win.title:SetWordWrap(true)
        if win.title.SetSpacing then win.title:SetSpacing(2) end
        win.meta = win:CreateFontString(nil, "OVERLAY", C.dfont.small)
        win.meta:SetJustifyH("LEFT")
        win.meta:SetWordWrap(true)

        local pill = CreateFrame("Frame", nil, win, BackdropTemplateMixin and "BackdropTemplate" or nil)
        pill.label = pill:CreateFontString(nil, "OVERLAY", C.dfont.small)
        pill.label:SetPoint("CENTER", 0, 0)
        pill.label:SetWordWrap(false)
        pill:Hide()
        win.statusPill = pill

        -- Tier 0.5 chain: the gold still to spend, beside the status; hovering it breaks it down per gear piece.
        local cost = CreateFrame("Frame", nil, win, BackdropTemplateMixin and "BackdropTemplate" or nil)
        cost.label = cost:CreateFontString(nil, "OVERLAY", C.dfont.small)
        cost.label:SetPoint("CENTER", 0, 0)
        cost.label:SetWordWrap(false)
        cost:EnableMouse(true)
        cost:SetScript("OnEnter", function(self)
            if not self.summary then return end
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
            C.t05Tooltip(GameTooltip, self.summary)
            GameTooltip:Show()
        end)
        cost:SetScript("OnLeave", function() GameTooltip:Hide() end)
        cost:Hide()
        win.costPill = cost

        local worthPill = CreateFrame("Frame", nil, win, BackdropTemplateMixin and "BackdropTemplate" or nil)
        worthPill.label = worthPill:CreateFontString(nil, "OVERLAY")
        worthPill.label:SetPoint("CENTER", 0, 0)
        worthPill.label:SetWordWrap(false)
        worthPill:EnableMouse(true)
        worthPill:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
            GameTooltip:SetText(L.QT_D_WORTH, 1, 1, 1)
            for _, w in ipairs(win.worthLines or {}) do
                GameTooltip:AddLine(w[1], w[2][1], w[2][2], w[2][3], true)
            end
            GameTooltip:Show()
        end)
        worthPill:SetScript("OnLeave", function() GameTooltip:Hide() end)
        worthPill:Hide()
        win.worthPill = worthPill

        sf = CreateFrame("ScrollFrame", nil, win)
        child = CreateFrame("Frame", nil, sf)
        child:SetSize(DW - 40, 1)
        sf:SetScrollChild(child)
        sf:EnableMouseWheel(true)
        local function scrollBy(delta)
            local sfH = sf:GetHeight()
            if not sfH or sfH < 10 then return end
            local maxScroll = math.max(0, child:GetHeight() - sfH)
            sf:SetVerticalScroll(math.min(maxScroll, math.max(0, sf:GetVerticalScroll() - delta * 40)))
            updateScrollBar()
        end
        sf:SetScript("OnMouseWheel", function(_, delta) scrollBy(delta) end)
        sf:SetScript("OnSizeChanged", function() updateScrollBar() end)

        local edgeFrame = CreateFrame("Frame", nil, win, BackdropTemplateMixin and "BackdropTemplate" or nil)
        edgeFrame:SetAllPoints(win)
        if edgeFrame.EnableMouse then edgeFrame:EnableMouse(false) end
        edgeFrame:Hide()
        win.edgeFrame = edgeFrame

        local fadeLayer = CreateFrame("Frame", nil, win)
        fadeLayer:SetAllPoints(sf)
        fadeLayer:EnableMouse(false)
        fadeLayer:SetFrameLevel(sf:GetFrameLevel() + 5)
        win.fadeLayer = fadeLayer

        if fadeLayer.CreateTexture and CreateColor then
            local topFade = fadeLayer:CreateTexture(nil, "OVERLAY")
            topFade:SetHeight(10)
            topFade:SetColorTexture(1, 1, 1, 1)
            if topFade.SetGradient then
                topFade:SetGradient("VERTICAL", CreateColor(0, 0, 0, 0), CreateColor(0, 0, 0, 0.42))
            else
                topFade:SetColorTexture(0, 0, 0, 0.16)
            end
            topFade:Hide()
            win.topFade = topFade

            local botFade = fadeLayer:CreateTexture(nil, "OVERLAY")
            botFade:SetHeight(12)
            botFade:SetColorTexture(1, 1, 1, 1)
            if botFade.SetGradient then
                botFade:SetGradient("VERTICAL", CreateColor(0, 0, 0, 0.45), CreateColor(0, 0, 0, 0))
            else
                botFade:SetColorTexture(0, 0, 0, 0.18)
            end
            botFade:Hide()
            win.botFade = botFade
        end

        scrollBar = CreateFrame("Frame", nil, win)
        scrollBar:SetWidth(6)
        scrollBar:EnableMouse(true)
        scrollBar:EnableMouseWheel(true)
        scrollBar.track = scrollBar:CreateTexture(nil, "BACKGROUND")
        scrollBar.track:SetPoint("TOP", 0, 0)
        scrollBar.track:SetPoint("BOTTOM", 0, 0)
        scrollBar.track:SetWidth(2)
        local thumb = CreateFrame("Frame", nil, scrollBar)
        thumb:SetWidth(6)
        thumb:EnableMouse(true)
        thumb.tex = thumb:CreateTexture(nil, "ARTWORK")
        thumb.tex:SetPoint("TOP", 0, 0)
        thumb.tex:SetPoint("BOTTOM", 0, 0)
        thumb.tex:SetWidth(4)
        function scrollBar:Tint(hot)
            local tb = C.barBg
            self.track:SetColorTexture(tb[1], tb[2], tb[3], math.max(0.20, (tb[4] or 0.4) * 0.45))
            if hot then
                thumb.tex:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.88)
                thumb.tex:SetWidth(5)
            else
                thumb.tex:SetColorTexture(C.text[1], C.text[2], C.text[3], 0.28)
                thumb.tex:SetWidth(4)
            end
        end
        scrollBar.thumb = thumb
        scrollBar.padSkip, thumb.padSkip = true, true -- LT / RT scroll
        scrollBar:Tint(false)
        thumb:SetScript("OnEnter", function() scrollBar:Tint(true) end)
        thumb:SetScript("OnLeave", function(self) if not self.dragging then scrollBar:Tint(false) end end)
        thumb:SetScript("OnMouseDown", function(self, mouse)
            if mouse ~= "LeftButton" then return end
            local _, cy = GetCursorPosition()
            self.dragging = { y = cy / self:GetEffectiveScale(), start = sf:GetVerticalScroll() }
            self:SetScript("OnUpdate", function(me)
                local _, ny = GetCursorPosition()
                local range = scrollBar:GetHeight() - (scrollBar.thumbH or 24)
                local maxScroll = child:GetHeight() - sf:GetHeight()
                if range <= 0 or maxScroll <= 0 then return end
                local moved = me.dragging.y - ny / me:GetEffectiveScale()
                sf:SetVerticalScroll(math.min(maxScroll, math.max(0, me.dragging.start + moved * maxScroll / range)))
                updateScrollBar()
            end)
        end)
        thumb:SetScript("OnMouseUp", function(self)
            self.dragging = nil
            self:SetScript("OnUpdate", nil)
            if not self:IsMouseOver() then scrollBar:Tint(false) end
        end)
        scrollBar:SetScript("OnMouseDown", function(_, mouse)
            if mouse ~= "LeftButton" then return end
            local _, cy = GetCursorPosition()
            cy = cy / scrollBar:GetEffectiveScale()
            local page = sf:GetHeight() * 0.85
            local maxScroll = math.max(0, child:GetHeight() - sf:GetHeight())
            if cy > thumb:GetTop() then
                sf:SetVerticalScroll(math.max(0, sf:GetVerticalScroll() - page))
            elseif cy < thumb:GetBottom() then
                sf:SetVerticalScroll(math.min(maxScroll, sf:GetVerticalScroll() + page))
            end
            updateScrollBar()
        end)
        scrollBar:SetScript("OnMouseWheel", function(_, delta) scrollBy(delta) end)
        scrollBar:Hide()

        -- The quest chain, beside the main column.
        local side = CreateFrame("Frame", nil, win)
        win.side = side
        win.sideW = SIDE_W
        side:Hide()
        side.line = side:CreateTexture(nil, "BORDER")
        side.line:SetPoint("TOPLEFT", 0, 0)
        side.line:SetPoint("BOTTOMLEFT", 0, 0)
        side.line:SetWidth(1)
        side.title = side:CreateFontString(nil, "OVERLAY")
        side.title:SetPoint("TOPLEFT", 12, -2)
        side.title:SetJustifyH("LEFT")
        side.count = side:CreateFontString(nil, "OVERLAY")
        side.count:SetPoint("TOPRIGHT", -2, -2)
        side.count:SetJustifyH("RIGHT")
        side.barBg = side:CreateTexture(nil, "ARTWORK")
        side.barBg:SetPoint("TOPLEFT", 12, -22)
        side.barBg:SetPoint("TOPRIGHT", -2, -22)
        side.barBg:SetHeight(5)
        side.barFill = side:CreateTexture(nil, "OVERLAY")
        side.barFill:SetPoint("TOPLEFT", side.barBg, "TOPLEFT", 0, 0)
        side.barFill:SetHeight(5)
        side.sf = CreateFrame("ScrollFrame", nil, side)
        side.sf:SetPoint("TOPLEFT", 12, -36)
        side.sf:SetPoint("BOTTOMRIGHT", -2, 0)
        side.child = CreateFrame("Frame", nil, side.sf)
        side.child:SetSize(SIDE_W - 30, 1)
        side.sf:SetScrollChild(side.child)
        side.sf:EnableMouseWheel(true)
        side.sf:SetScript("OnMouseWheel", function(self, delta)
            local maxScroll = math.max(0, side.child:GetHeight() - self:GetHeight())
            self:SetVerticalScroll(math.min(maxScroll, math.max(0, self:GetVerticalScroll() - delta * 40)))
        end)

        local foot = win:CreateTexture(nil, "BORDER")
        foot:SetHeight(1)
        win.foot = foot
        win.go = makeDetailButton(win, L.QT_D_GO, 80, "primary")
        win.go:SetScript("OnClick", function()
            if current then C.goThere(current, win.mode, win.title:GetText()) end
        end)
        win.go.tipFn = function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(self:GetText() or L.QT_D_GO, 1, 1, 1)
            if self:IsEnabled() then
                GameTooltip:AddLine(win.mode == "giver" and L.QT_CLICK_GO_GIVER or L.QT_CLICK_GO, 0.4, 1, 0.4, true)
            else
                GameTooltip:AddLine(L.QT_D_ALREADY_DONE_NOTE, C.done[1], C.done[2], C.done[3], true)
            end
            GameTooltip:Show()
        end

        win.map = makeDetailButton(win, L.QT_D_MAP, 80, "secondary")
        win.map:SetScript("OnClick", function()
            if current and win.inLog then showInLog(current) end
        end)
        win.map.tipFn = function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(L.QT_D_MAP, 1, 1, 1)
            if not win.inLog then
                GameTooltip:AddLine(L.QT_D_NOT_TAKEN, C.dim[1], C.dim[2], C.dim[3], true)
            elseif InCombatLockdown() then
                GameTooltip:AddLine(L.QC_COMBAT, C.warn[1], C.warn[2], C.warn[3], true)
            else
                GameTooltip:AddLine(L.QT_CLICK_MAP, 0.4, 1, 0.4, true)
            end
            GameTooltip:Show()
        end

        win.link = makeDetailButton(win, L.QT_D_LINK, 80, "secondary")
        win.link:SetScript("OnClick", function()
            if current then linkQuest(current, win.title:GetText()) end
        end)
        win.link.tipFn = function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(L.QT_D_LINK, 1, 1, 1)
            GameTooltip:AddLine(L.QT_CLICK_LINK, 0.4, 1, 0.4, true)
            GameTooltip:Show()
        end

        win.abandon = makeDetailButton(win, L.QT_D_ABANDON, 80, "danger")
        win.abandon:SetScript("OnClick", function()
            if current and win.inLog then C.abandonQuest(current) end
        end)
        win.abandon.tipFn = function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(L.QT_ABANDON_TIP, 1, 0.5, 0.4)
            local title = win.title and win.title:GetText()
            if title and title ~= "" then
                GameTooltip:AddLine(title, 1, 1, 1, true)
            end
            if not win.inLog then
                GameTooltip:AddLine(L.QT_D_NOT_TAKEN, C.dim[1], C.dim[2], C.dim[3], true)
            elseif InCombatLockdown() then
                GameTooltip:AddLine(L.QC_COMBAT, C.warn[1], C.warn[2], C.warn[3], true)
            end
            GameTooltip:Show()
        end

        win:SetScript("OnShow", function(self)
            self:RegisterEvent("QUEST_LOG_UPDATE")
            self:RegisterEvent("PLAYER_REGEN_DISABLED")
            self:RegisterEvent("PLAYER_REGEN_ENABLED")
            self:RegisterEvent("GROUP_ROSTER_UPDATE") -- (the Share button)
        end)
        win:SetScript("OnHide", function(self)
            self:UnregisterAllEvents()
            current = nil
            self.timedQuest = nil
        end)
        win:SetScript("OnUpdate", function(self, elapsed)
            if not self.timedQuest then return end
            self.timerElapsed = (self.timerElapsed or 0) + elapsed
            if self.timerElapsed < 0.25 then return end
            self.timerElapsed = 0
            local l, tot = C.timeLeft(self.timedQuest)
            if l and l > 0 then
                local col = C.timerColor(l, tot)
                local colored = ("|cff%02x%02x%02x%s|r"):format(math.floor(col[1] * 255), math.floor(col[2] * 255), math.floor(col[3] * 255), C.timerText(l))
                self.meta:SetText((self.metaBase or "") .. "  ·  " .. colored)
            else
                self.timedQuest = nil
                refresh()
            end
        end)
        win:SetScript("OnEvent", function() refresh() end)
        tinsert(UISpecialFrames, "QuestTrackerProDetailsFrame")
        if ns.PadWindow then ns.PadWindow(win) end
        win:Hide()
        function C.skinDetails()
            if not win then return end
            local hb = hairlineBorder()
            local airy = (C.themeId == "glass" or C.themeId == "minimal")
            C.setBackdrop(win, math.max(airy and 0.45 or 0.84, C.bg[4] or 0.94))
            if win.edgeFrame then
                local own = C.backdrop and (C.backdrop.edgeFile or C.backdrop.shape)
                if not own and win.edgeFrame.SetBackdrop then
                    win.edgeFrame:SetBackdrop({ edgeFile = C.dot, edgeSize = 1 })
                    if win.edgeFrame.SetBackdropBorderColor then
                        win.edgeFrame:SetBackdropBorderColor(hb[1], hb[2], hb[3], hb[4])
                    end
                    win.edgeFrame:Show()
                else
                    win.edgeFrame:Hide()
                end
            end
            -- (a shaped window: the square header band and edge shades would cover its corners)
            local square = not (C.backdrop and C.backdrop.shape)
            win.band:SetShown(square)
            if win.topFade then win.topFade:SetShown(square) end
            if win.botFade then win.botFade:SetShown(square) end
            win.band:SetColorTexture(C.band[1], C.band[2], C.band[3], math.max(airy and 0.62 or 0.86, C.band[4] or 0.94))
            win.line:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], math.max(0.50, C.headerLineAlpha or 0.50))
            win.foot:SetColorTexture(hb[1], hb[2], hb[3], hb[4] * 0.75)
            if win.topFade and CreateColor then
                win.topFade:SetColorTexture(1, 1, 1, 1)
                if win.topFade.SetGradient then
                    win.topFade:SetGradient("VERTICAL", CreateColor(C.bg[1], C.bg[2], C.bg[3], 0), CreateColor(C.bg[1], C.bg[2], C.bg[3], 0.82))
                else
                    win.topFade:SetColorTexture(C.bg[1], C.bg[2], C.bg[3], 0.25)
                end
            end
            if win.botFade and CreateColor then
                win.botFade:SetColorTexture(1, 1, 1, 1)
                if win.botFade.SetGradient then
                    win.botFade:SetGradient("VERTICAL", CreateColor(C.bg[1], C.bg[2], C.bg[3], 0.84), CreateColor(C.bg[1], C.bg[2], C.bg[3], 0))
                else
                    win.botFade:SetColorTexture(C.bg[1], C.bg[2], C.bg[3], 0.28)
                end
            end
            win.title:SetFontObject(C.dfont.title)
            local pc = proseColor()
            win.meta:SetFontObject(C.dfont.small)
            win.meta:SetTextColor(pc[1], pc[2], pc[3])
            if win.statusPill and win.statusPill.label then
                win.statusPill.label:SetFontObject(C.dfont.small)
            end
            win.close:Paint()
            win.share:Paint()
            scrollBar:Tint(scrollBar.thumb and (scrollBar.thumb:IsMouseOver() or scrollBar.thumb.dragging))
            win.go:Paint()
            win.map:Paint()
            win.link:Paint()
            win.abandon:Paint()
            local ib = C.itemBorder or C.border
            for _, b in ipairs(rows) do
                if b.hl then b.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4]) end
                if b.iconBrd then b.iconBrd:SetColorTexture(ib[1], ib[2], ib[3], ib[4] or 0.9) end
            end
            for _, b in ipairs(win.chainRows or {}) do
                if b.hl then b.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4]) end
            end
            updateLayout()
            if win:IsShown() then refresh() end
        end
        C.skinDetails()
    end

    -- Opens the window on a quest; the same quest again closes it. nil: just repaint (rewards loaded).
    function showDetails(id)
        if id == nil then
            refresh()
            return
        end
        if not win then build() end
        if win:IsShown() and current == id then
            win:Hide()
            return true -- (closed)
        end
        current = id
        place()
        win:Show()
        C.besideOtherWindow(win, _G.WhoWonThatLootBook) -- (a hidden window may not know its edges yet)
        sf:SetVerticalScroll(0)
        refresh()
    end
end
C.setupDetails()

-- For the Tracker/ files after this one.
S.showDetails = showDetails
