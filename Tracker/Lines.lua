-- Quest Tracker Pro, tracker: The lines: hover, click, line and card drawing, section headers, spotted-mob glow.
-- Part of the tracker (Tracker/*.lua, loaded in .toc order): the names its files share come through
-- ns.TrackerShare (see the end of Tracker/Base.lua); state that changes while playing is kept in C.
local _, ns = ...
local L = ns.L
local S = ns.TrackerShare
local C = S.C
local FONT_HEAD, FONT_TEXT, FONT_TITLE, QDB, areaName, buyText = S.FONT_HEAD, S.FONT_TEXT, S.FONT_TITLE, S.QDB, S.areaName, S.buyText
local canon, difficultyRGB, field, journalQuest, journalStartPoint, journalText = S.canon, S.difficultyRGB, S.field, S.journalQuest, S.journalStartPoint, S.journalText
local journalWaypoint, lines, linkQuest, makePortrait, openJournal, pointTo = S.journalWaypoint, S.lines, S.linkQuest, S.makePortrait, S.openJournal, S.pointTo
local questZone, readyAt, setPortrait, settings, showDetails = S.questZone, S.readyAt, S.setPortrait, S.settings, S.showDetails

---------------------------------------------------------------------------
-- Tracker lines
---------------------------------------------------------------------------

local function lineEnter(self)
    C.hideCard()
    if C.abandonHover and self.abandon:IsShown() then self.abandon.icon:SetAlpha(0.45) end
    -- Blizzard theme: a quest's title turns white under the mouse, as in the game's tracker.
    if C.hoverWhite and self.head and self.text then self.text:SetTextColor(1, 1, 1) end
    -- (the game's other entries: the row lights up, their own text says the rest)
    if self.kind == "extra" and not self.section then
        if self.extra and self.extra.tooltip then self.extra.tooltip(self) end
        return
    end
    if self.section then
        -- Brightened to the text colour (the title colour may be a dark class colour).
        if self.mark and self.mark:IsShown() then
            self.mark:SetVertexColor(C.text[1], C.text[2], C.text[3])
        end
        if self.right and self.right:IsShown() then
            self.right:SetTextColor(C.text[1], C.text[2], C.text[3])
        end
        if self.section == "weekly" then
            local label = C.weeklyResetLabel(C.weeklyResetSeconds())
            if label then
                local side = C.tipSideFor(self)
                GameTooltip:SetOwner(self, side == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
                GameTooltip:SetText(L.QT_WEEKLY_HEAD, 1, 0.82, 0)
                local fmt = self.weeklyDone and L.QT_WEEKLY_TIP_NEXT or L.QT_WEEKLY_TIP_LEFT
                GameTooltip:AddLine(fmt:format(label), 1, 1, 1)
                GameTooltip:Show()
            end
        end
        return
    end
    local side = C.tipSideFor(self)
    local anchor = side == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT"
    if self.kind == "next" and self.nextZone then
        local z = self.nextZone
        GameTooltip:SetOwner(self, anchor)
        GameTooltip:SetText(z.name, C.done[1], C.done[2], C.done[3])
        GameTooltip:AddLine(L.QT_NEXT_TIP:format(z.count), 0.9, 0.9, 0.9, true)
        for i = 1, math.min(8, #z.quests) do
            local q = z.quests[i]
            local c = { difficultyRGB(q.level) }
            GameTooltip:AddLine(("[%s] %s"):format(tostring(q.level or "?"), field(QDB.Quest, q.id, "name") or ("#" .. q.id)),
                c[1], c[2], c[3])
        end
        if #z.quests > 8 then GameTooltip:AddLine("...", 0.7, 0.7, 0.7) end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.QT_NEXT_CLICK:format(z.hub.label), 0.4, 1, 0.4)
        GameTooltip:Show()
        return
    end
    if self.kind == "hearth" and self.hearth then
        local h = self.hearth
        GameTooltip:SetOwner(self, anchor)
        GameTooltip:SetText(h.spell or L.QT_HEARTH:format(h.name), C.done[1], C.done[2], C.done[3])
        for _, q in ipairs(h.quests) do GameTooltip:AddLine("- " .. q.title, 0.9, 0.9, 0.9, true) end
        if h.xp > 0 then GameTooltip:AddLine(L.QT_D_XP:format(h.xp), 0.7, 0.7, 0.7) end
        if h.levelUp then GameTooltip:AddLine(L.QT_HEARTH_LEVEL, C.done[1], C.done[2], C.done[3]) end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(h.spell and L.QT_JUMP_TIP:format(h.spell) or L.QT_HEARTH_TIP, C.info[1], C.info[2],
            C.info[3], true)
        GameTooltip:Show()
        return
    end
    if self.kind == "turnin" and self.advice then
        local a = self.advice
        GameTooltip:SetOwner(self, anchor)
        GameTooltip:SetText(L.QT_TURNIN_AT:format(a.name or "?"), C.done[1], C.done[2], C.done[3])
        for _, q in ipairs(a.quests) do GameTooltip:AddLine("- " .. q.title, 0.9, 0.9, 0.9, true) end
        if a.xp > 0 then GameTooltip:AddLine(L.QT_D_XP:format(a.xp), 0.7, 0.7, 0.7) end
        GameTooltip:AddLine(" ")
        for _, r in ipairs(a.reasons) do GameTooltip:AddLine(r, C.info[1], C.info[2], C.info[3], true) end
        if #a.next > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(L.QT_TURNIN_NEXT_TIP, C.purple[1], C.purple[2], C.purple[3])
            for _, id in ipairs(a.next) do
                GameTooltip:AddLine("- " .. (field(QDB.Quest, id, "name") or ("#" .. id)), 0.9, 0.9, 0.9, true)
            end
        end
        if #a.later > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(L.QT_TURNIN_LATER_TIP, C.warn[1], C.warn[2], C.warn[3])
            for _, id in ipairs(a.later) do
                local ql = field(QDB.Quest, id, "questLevel") or 0
                GameTooltip:AddLine("- " .. (field(QDB.Quest, id, "name") or ("#" .. id)) .. "  |cff8f949e("
                    .. readyAt(ql) .. ")|r", 0.9, 0.9, 0.9, true)
            end
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.QT_CLICK_TURNIN, 0.4, 1, 0.4)
        GameTooltip:Show()
        return
    end
    if self.kind == "drop" and self.dropItem then
        GameTooltip:SetOwner(self, anchor)
        GameTooltip:SetItemByID(self.dropItem)
        C.addItemSourceTooltip(GameTooltip, self.dropItem)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.QT_SRC_CLICK, 0.4, 1, 0.4)
        local boss = C.itemBossSources(self.dropItem)
        if boss and C.wwtCanOpen() then
            GameTooltip:AddLine(L.QT_SRC_CLICK_WWT:format(boss[1].name), 0.4, 1, 0.4)
        end
        GameTooltip:AddLine(L.QT_SRC_CLICK_DETAILS, 0.4, 1, 0.4)
        GameTooltip:Show()
        return
    end
    if self.kind == "route" and self.route then
        GameTooltip:SetOwner(self, anchor)
        GameTooltip:SetText(self.route.item or "?", 1, 0.82, 0)
        GameTooltip:AddLine(L.QT_WEEKLY_ROUTE_TIP:format(self.route.boss or "?", self.route.dungeon or "?"), 1, 1, 1, true)
        GameTooltip:AddLine(L.QT_WEEKLY_ROUTE_CLICK, 0.4, 1, 0.4)
        GameTooltip:Show()
        return
    end
    if self.kind == "wwt_wish" and self.wwtWish then
        local w = self.wwtWish
        GameTooltip:SetOwner(self, anchor)
        GameTooltip:SetItemByID(w.itemID)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(L.QT_WWT_WISH_TIP:format(w.bossName or "?"), 1, 0.82, 0, true)
        GameTooltip:AddLine(L.QT_WWT_WISH_CLICK, 0.4, 1, 0.4)
        GameTooltip:Show()
        return
    end
    local id = self.questID
    if not id then return end
    GameTooltip:SetOwner(self, anchor)
    if self.kind == "buy" and self.buy then
        GameTooltip:SetText(self.title or ("#" .. id), 1, 0.82, 0)
        GameTooltip:AddLine(buyText(self.buy), 1, 0.75, 0.3, true)
        local z = questZone(id)
        if z then GameTooltip:AddLine(L.QT_QUEST_IN:format(areaName(z)), 0.7, 0.7, 0.7) end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(self.buy.pick and L.QT_CLICK_SPOT or L.QT_CLICK_VENDOR, 0.4, 1, 0.4)
        GameTooltip:AddLine(L.QT_CLICK_LINK, 0.4, 1, 0.4)
        GameTooltip:Show()
        return
    end
    GameTooltip:SetText(self.title or field(QDB.Quest, id, "name") or ("#" .. id), 1, 0.82, 0)
    local z = questZone(id)
    if z then GameTooltip:AddLine(areaName(z), 0.7, 0.7, 0.7) end
    -- A step of a key chain (Onyxia attunement, Tier 0.5): the icon beside its name says which.
    local fc = C.chainGroup(id)
    if fc and fc.tip then
        local line = fc.step and ("%s  %d/%d"):format(fc.tip, fc.step, fc.total) or fc.tip
        GameTooltip:AddLine(line, C.purple[1], C.purple[2], C.purple[3])
    end
    if self.take then
        local t = self.take
        local entry = journalQuest(id)
        local pickup = entry and journalText(id, entry, "pickup")
        if t.inside then GameTooltip:AddLine(L.QT_TAKE_IN_DUNGEON, C.purple[1], C.purple[2], C.purple[3], true) end
        if pickup then GameTooltip:AddLine(L.QT_PICKUP:format(pickup), 1, 1, 1, true) end
        if t.leads then GameTooltip:AddLine(L.QT_LEADS_TO:format(t.leads), C.info[1], C.info[2], C.info[3], true) end
        if t.loot then GameTooltip:AddLine(t.loot, 1, 0.82, 0, true) end
        if t.pickup then
            GameTooltip:AddLine(L.QT_PICKUP_FROM:format(t.giver or "?"), 1, 1, 1, true)
            local text = field(QDB.Quest, id, "objectivesText")
            if type(text) == "table" and text[1] then GameTooltip:AddLine(text[1], 0.9, 0.9, 0.9, true) end
        end
        GameTooltip:AddLine(" ")
        local how = (t.here and t.loot and L.QT_CLICK_JOURNAL_OPEN) or (t.inside and not t.here and L.QT_CLICK_ENTRANCE)
            or L.QT_CLICK_TAKE
        GameTooltip:AddLine(how, 0.4, 1, 0.4)
        if t.pickup then GameTooltip:AddLine(L.QT_PICKUP_RCLICK, 0.4, 1, 0.4) end
        GameTooltip:AddLine(L.QT_CLICK_LINK, 0.4, 1, 0.4)
        GameTooltip:Show()
        return
    end
    if self.kind ~= "avail" then
        if C_QuestLog.IsFailed and C_QuestLog.IsFailed(id) then
            GameTooltip:AddLine(FAILED or "Failed", C.warn[1], C.warn[2], C.warn[3])
        else
            local left, total = C.timeLeft(id)
            if left then
                local col = C.timerColor(left, total)
                GameTooltip:AddLine(C.timerText(left), col[1], col[2], col[3])
            end
        end
    end
    for _, w in ipairs(C.worth(id)) do GameTooltip:AddLine(w[1], w[2][1], w[2][2], w[2][3], true) end
    local text = field(QDB.Quest, id, "objectivesText")
    if type(text) == "table" and text[1] then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(text[1], 0.9, 0.9, 0.9, true)
    end
    C.addPartyTooltip(GameTooltip, id)
    GameTooltip:AddLine(" ")
    if self.kind == "share" then
        GameTooltip:AddLine(L.QT_TOGETHER_SHARE_CLICK, 0.4, 1, 0.4)
        GameTooltip:Show()
        return
    end
    GameTooltip:AddLine(L.QT_CLICK_DETAILS, 0.4, 1, 0.4)
    GameTooltip:AddLine(self.kind == "avail" and L.QT_CLICK_GO_GIVER or L.QT_CLICK_GO, 0.4, 1, 0.4)
    if self.kind ~= "avail" then
        GameTooltip:AddLine(L.QT_CLICK_MENU, 0.4, 1, 0.4)
        GameTooltip:AddLine(L.QT_CLICK_SHARE, 0.4, 1, 0.4)
    end
    local entry = journalQuest(id)
    if entry and entry.dungeon then GameTooltip:AddLine(L.QT_CLICK_JOURNAL, 0.4, 1, 0.4) end
    GameTooltip:AddLine(L.QT_CLICK_LINK, 0.4, 1, 0.4)
    GameTooltip:Show()
    -- The upgrade it leads to, in a small card beside the tooltip.
    local u, r, from = C.bestFor(id)
    if u then C.showCard(GameTooltip, u, r, from ~= id and from or nil, side) end
end

local function lineClick(self, mouse)
    if self.kind == "extra" and not self.section then
        if self.extra and self.extra.click then self.extra.click(self, mouse) end
        return
    end
    if self.section then
        local s = settings()
        local prevH = C.frame and C.frame:GetHeight() or C.HEADER_H
        if IsShiftKeyDown() and C.renderedSections and #C.renderedSections > 0 then
            local anyOpen = false
            for _, k in ipairs(C.renderedSections) do
                if not s.closed[k] then
                    anyOpen = true
                    break
                end
            end
            for _, k in ipairs(C.renderedSections) do
                s.closed[k] = anyOpen and true or nil
            end
            -- (dungeons under the folded common header are not drawn: opening all opens them too)
            if not anyOpen then
                for k in pairs(s.closed) do
                    if type(k) == "string" and k:find("^dungeon:") then s.closed[k] = nil end
                end
            end
            C.pendingFold = { kind = "section", fromH = prevH }
        else
            s.closed[self.section] = not s.closed[self.section]
            C.pendingFold = { kind = "section", key = self.section, fromH = prevH,
                closing = s.closed[self.section] and true or false }
        end
        C.queueRender(true)
        return
    end
    if self.kind == "hidden" then C.hiddenMenu(self, self.hiddenList) return end
    if self.kind == "hearth" then return end -- (the Hearthstone is the player's own click: a protected action)
    if self.kind == "next" and self.nextZone then
        local h = self.nextZone.hub
        C.waypoint(h.map, h.x, h.y, h.label .. " - " .. self.nextZone.name)
        ns.say(L.QT_GO_POINT:format(h.label .. " (" .. self.nextZone.name .. ")"))
        return
    end
    if self.kind == "turnin" and self.advice then
        local a = self.advice
        pointTo(a.point.area, a.point.x, a.point.y, (a.name or "?") .. " - " .. L.QT_TURNIN)
        ns.say(L.QT_GO_SET:format(a.name or "?", areaName(canon(a.point.area)), a.point.x, a.point.y))
        return
    end
    if self.kind == "drop" and self.dropItem then
        local boss = C.itemBossSources(self.dropItem)
        if IsShiftKeyDown() then
            linkQuest(self.questID, self.title)
        elseif IsControlKeyDown() and boss and C.openBossInWWT(boss[1]) then
            return
        elseif mouse == "RightButton" then
            showDetails(self.questID)
        else
            C.goItemSource(self.dropItem)
        end
        return
    end
    if self.kind == "route" and self.route and mouse ~= "RightButton" and not IsShiftKeyDown() then
        C.goDungeon(self.route.dungeon, self.route.boss)
        return
    end
    if self.kind == "wwt_wish" and self.wwtWish then
        local wwt = _G.WhoWonThatAPI
        if type(wwt) == "table" and type(wwt.OpenDungeon) == "function" then
            pcall(wwt.OpenDungeon, self.wwtWish.dungeonKey or self.wwtWish.dungeonName)
        end
        return
    end
    local id = self.questID
    if not id then return end
    if self.kind == "share" and mouse ~= "RightButton" and not IsShiftKeyDown() then
        C.shareQuest(id)
        return
    end
    -- A dungeon quest still to be taken: where to get it.
    if self.take and mouse ~= "RightButton" and not IsShiftKeyDown() and not IsControlKeyDown() then
        -- Inside the dungeon already, a drop is looted here: its journal page tells from whom.
        if self.take.here and self.take.loot then
            if not openJournal(id) then showDetails(id) end
        else
            C.goTake(self.take)
        end
        return
    end
    if mouse == "RightButton" and IsControlKeyDown() then
        if self.kind ~= "avail" then C.shareQuest(id) end
    elseif IsShiftKeyDown() then
        -- (as in the game's: with no chat line open, Shift stops tracking; ours puts the quest away)
        if self.kind ~= "avail" and C.chatActive and not C.chatActive() and C.hideQuest
            and (not C.canUntrack or C.canUntrack()) then C.hideQuest(id)
        else linkQuest(id, self.title) end
    elseif self.kind == "buy" and self.buy then
        local v = self.buy.vendor
        pointTo(v.area, v.x, v.y, v.name .. " - " .. self.buy.name)
    elseif IsControlKeyDown() then
        openJournal(id)
    elseif mouse == "RightButton" then
        if self.kind ~= "avail" then C.questMenu(self, id, self.title) else showDetails(id) end
    elseif IsAltKeyDown() then
        if self.kind == "avail" then
            if not journalWaypoint(journalStartPoint(id), self.title) then C.goThere(id, "giver", self.title) end
        else
            local complete = C_QuestLog.IsComplete(id)
            local entry = journalQuest(id)
            if complete or not (entry and journalWaypoint(entry.q.objectiveMap, self.title)) then
                C.goThere(id, complete and "turnin" or "objective", self.title)
            end
        end
    else
        -- A quest that completes itself is turned in by the click, as in the game's tracker.
        local index = self.kind ~= "avail" and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(id)
        local info = index and C_QuestLog.GetInfo(index)
        if info and info.isAutoComplete and C_QuestLog.IsComplete(id) and ShowQuestComplete then
            if RemoveAutoQuestPopUp then RemoveAutoQuestPopUp(id) end
            ShowQuestComplete(id)
            return
        end
        -- (a click on a quest leads there too)
        local closed = showDetails(id)
        if ns.Arrow and ns.Arrow.Choose then ns.Arrow.Choose(id, closed) end
    end
end

local function acquire()
    -- `used` only counts lines that exist: a build cut short (the game's "script ran too long") must not leave
    -- it ahead of `lines`, or every later pass crashes on lines[i]:Hide().
    local n = C.used + 1
    local l = lines[n]
    if not l then
        l = CreateFrame("Button", nil, C.content)
        l:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        l.hl = l:CreateTexture(nil, "HIGHLIGHT")
        l.hl:SetPoint("TOPLEFT", -2, 1)
        l.hl:SetPoint("BOTTOMRIGHT", 2, -1)
        l.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
        -- Lights up softly while a quest mob of this quest is spotted (C.spotGlow).
        l.spot = l:CreateTexture(nil, "BACKGROUND", nil, 1)
        l.spot:SetPoint("TOPLEFT", -2, 1)
        l.spot:SetPoint("BOTTOMRIGHT", 2, -1)
        l.spot:Hide()
        l.chipBg = l:CreateTexture(nil, "BACKGROUND")
        l.chip = l:CreateFontString(nil, "OVERLAY", FONT_TEXT)
        l.chip:SetJustifyH("CENTER")
        l.mark = l:CreateTexture(nil, "ARTWORK")
        l.text = l:CreateFontString(nil, "OVERLAY", FONT_TEXT)
        l.text:SetJustifyH("LEFT")
        l.text:SetJustifyV("TOP")
        l.right = l:CreateFontString(nil, "OVERLAY", FONT_TEXT)
        l.right:SetJustifyH("RIGHT")
        -- The X at the right of a quest's title: abandon it (the game asks first).
        local x = CreateFrame("Button", nil, l)
        x:SetSize(C.abandonW, C.abandonW)
        x:SetPoint("TOPRIGHT", 0, 0)
        x.icon = x:CreateTexture(nil, "ARTWORK")
        x.icon:SetAllPoints()
        x.icon:SetTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
        x.icon:SetAlpha(0.45)
        x:SetScript("OnEnter", function(self)
            C.hideCard()
            self.icon:SetAlpha(1)
            local p = self:GetParent()
            GameTooltip:SetOwner(self, C.tipSideFor(self) == "right" and "ANCHOR_RIGHT" or "ANCHOR_LEFT")
            GameTooltip:SetText(L.QT_ABANDON_TIP, 1, 0.5, 0.4)
            if p and p.title and p.title ~= "" then
                GameTooltip:AddLine(p.title, 1, 1, 1, true)
            end
            GameTooltip:Show()
        end)
        x:SetScript("OnLeave", function(self)
            self.icon:SetAlpha(C.abandonHover and 0 or 0.45)
            GameTooltip:Hide()
        end)
        x:SetScript("OnClick", function(self) C.abandonQuest(self:GetParent().questID) end)
        l.abandon = x
        l.right:SetWordWrap(false)
        l.barBg = l:CreateTexture(nil, "BACKGROUND")
        l.barBg:SetColorTexture(C.barBg[1], C.barBg[2], C.barBg[3], C.barBg[4])
        l.bar = l:CreateTexture(nil, "ARTWORK")
        l.rule = l:CreateTexture(nil, "BACKGROUND")
        l.rule:SetColorTexture(C.rule[1], C.rule[2], C.rule[3], C.rule[4])
        l.rule:SetHeight(1)
        l:SetScript("OnClick", lineClick)
        l:SetScript("OnEnter", lineEnter)
        l:SetScript("OnLeave", function(self)
            if C.abandonHover then self.abandon.icon:SetAlpha(0) end
            if self.head and self.textColor and C.hoverWhite then
                local tc = self.textColor
                self.text:SetTextColor(tc[1], tc[2], tc[3])
            end
            if self.section then
                if self.mark and self.mark:IsShown() then
                    self.mark:SetVertexColor(C.accent[1], C.accent[2], C.accent[3])
                end
                if self.right and self.right:IsShown() then
                    local rc = self.rightColor or C.dim
                    self.right:SetTextColor(rc[1], rc[2], rc[3])
                end
            end
            C.hideTips()
        end)
        lines[n] = l
    end
    C.used = n
    l:SetAlpha(1)
    l.kind, l.questID, l.section, l.title, l.buy, l.advice, l.wwtWish, l.dropItem = nil, nil, nil, nil, nil, nil, nil, nil
    l.take, l.head, l.rightColor, l.weeklyDone = nil, nil, nil, nil
    l.padStart = nil
    l.spot:Hide()
    l.chip:Hide()
    l.chipBg:Hide()
    if l.chipShape then ns.Shapes.Hide(l.chipShape) end
    if l.plateShape then ns.Shapes.Hide(l.plateShape) end
    if l.rule2 then l.rule2:Hide() end
    l.mark:Hide()
    l.right:Hide()
    l.abandon:Hide()
    l.abandon.icon:SetAlpha(C.abandonHover and 0 or 0.45)
    if l.pulseAnim then l.pulseAnim:Stop() end
    if l.flashAnim then
        l.flashAnim:Stop()
        l.flashTex:SetAlpha(0)
    end
    if l.bar then C.stopTween(l.bar) end
    if l.shapeTween then C.stopTween(l.shapeTween) end
    if l.poiBg then l.poiBg:Hide() l.poi:Hide() end
    if l.secBtn then l.secBtn:Hide() end
    l.barBg:Hide()
    l.bar:Hide()
    l.rule:Hide()
    if l.barEdge then l.barEdge:Hide() end
    if l.spark then l.spark:Hide() end
    if l.segs then for i = 1, #l.segs do l.segs[i]:Hide() end end
    if l.caps then for i = 1, 4 do l.caps[i]:Hide() end end
    if l.trackShape then
        ns.Shapes.Hide(l.trackShape)
        ns.Shapes.Hide(l.fillShape)
        l.shapeW = nil
    end
    if l.strike then l.strike:Hide() end
    if l.sband then l.sband:Hide() end
    if l.sink then l.sink:Hide() end
    if l.gold then l.gold:Hide() end
    if l.medal then l.medal:Hide() l.medalBg:Hide() end
    if l.face then l.face:Hide() end
    l:Show()
    return l
end

-- The Classic look's round quest icon left of a title ("turnin": finished, else in progress), the game's own art.
C.POI_W = 24
function C.paintPoi(l, state, size)
    if not l.poiBg then
        l.poiBg = l:CreateTexture(nil, "BACKGROUND", nil, 2)
        l.poi = l:CreateTexture(nil, "ARTWORK")
    end
    local art = state == "turnin" and "UI-QuestIcon-TurnIn-Normal" or "Quest-In-Progress-Icon-yellow"
    for _, t in ipairs({ l.poiBg, l.poi }) do
        t:SetSize(30, 30)
        t:ClearAllPoints()
        t:SetPoint("CENTER", l, "TOPLEFT", C.POI_W / 2 - 2, -math.floor(size / 2) - 5)
    end
    l.poiBg:SetShown(ns.Theme.SetAtlasSafe(l.poiBg, "UI-QuestPoi-QuestNumber") and true or false)
    l.poi:SetShown(ns.Theme.SetAtlasSafe(l.poi, art) and true or false)
end

-- The level number's box in the player's own shape.
function C.paintChip(l, c, size)
    local o = C.chipShape
    l.chipBg:SetColorTexture(0, 0, 0, 0)
    if not l.chipShape then l.chipShape = { n = 0 } end
    ns.Shapes.Paint(l.chipShape, l, 0, -1, C.chipW, size + 4, { shape = o.shape, corners = o.corners, size = o.size,
        edgeW = o.edgeW, fill = { c[1], c[2], c[3], 0.25 }, sub = -1,
        edge = o.edgeW > 0 and { c[1], c[2], c[3], 0.9 } or nil })
end

-- A section's divider as the look wants it: solid, fading out, dashed or double, 1-3 px. A look without a wish
-- leaves it alone (but restores a line another look had styled).
function C.paintRule(l)
    local style, h = C.ruleStyle, C.ruleH or 1
    local rule, c = l.rule, C.rule
    if not style and not l.ruleStyled then return end
    l.ruleStyled = style and true or nil
    if rule.SetHorizTile then rule:SetHorizTile(style == "dots") end
    rule:SetHeight(h)
    rule:SetVertexColor(1, 1, 1, 1)
    local strong = math.min(1, (c[4] or 1) * 2)
    if style == "dots" then
        rule:SetTexture("Interface\\AddOns\\QuestTrackerPro\\Media\\Dashes", "REPEAT", "CLAMP")
        rule:SetVertexColor(c[1], c[2], c[3], strong)
    elseif style == "fade" then
        rule:SetColorTexture(1, 1, 1, 1)
        if not ns.Theme.Gradient(rule, "HORIZONTAL", c[1], c[2], c[3], strong, c[1], c[2], c[3], 0) then
            rule:SetColorTexture(c[1], c[2], c[3], c[4])
        end
    else
        rule:SetColorTexture(c[1], c[2], c[3], c[4])
    end
    if style == "double" then
        if not l.rule2 then l.rule2 = l:CreateTexture(nil, "BACKGROUND") end
        l.rule2:ClearAllPoints()
        l.rule2:SetPoint("BOTTOMLEFT", rule, "TOPLEFT", 0, 2)
        l.rule2:SetPoint("BOTTOMRIGHT", rule, "TOPRIGHT", 0, 2)
        l.rule2:SetHeight(h)
        l.rule2:SetColorTexture(c[1], c[2], c[3], c[4])
        l.rule2:Show()
    end
end

-- The painted look (C.painted): strokes of ink under the blocks, strokes of gold under what matters, medals for
-- the quest levels.
do
    local MEDIA = "Interface\\AddOns\\QuestTrackerPro\\Media\\"
    function C.paintInk(tex, alpha, flip)
        tex:SetTexture(MEDIA .. "Ink.tga")
        tex:SetVertexColor(0.043, 0.043, 0.055, alpha)
        if flip then tex:SetTexCoord(1, 0, 0, 1) else tex:SetTexCoord(0, 1, 0, 1) end
    end
    function C.paintGold(tex, alpha)
        tex:SetTexture(MEDIA .. "GoldStroke.tga")
        tex:SetVertexColor(0.90, 0.65, 0.24, alpha)
    end
    -- The quest's level in a ring of its difficulty colour; "?" in gold once it is ready to turn in.
    function C.paintMedal(l, color, ready, size)
        if not l.medal then
            l.medalBg = l:CreateTexture(nil, "BACKGROUND", nil, 1)
            l.medalBg:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask")
            l.medalBg:SetVertexColor(0.047, 0.039, 0.035, 0.95)
            l.medal = l:CreateTexture(nil, "BACKGROUND", nil, 2)
            l.medal:SetTexture(MEDIA .. "Medal.tga")
        end
        local c = ready and { 0.91, 0.76, 0.38 } or color
        local y = -math.floor(size / 2)
        l.medalBg:SetSize(18, 18)
        l.medalBg:ClearAllPoints()
        l.medalBg:SetPoint("CENTER", l, "TOPLEFT", C.chipW / 2, y)
        l.medal:SetSize(24, 24)
        l.medal:ClearAllPoints()
        l.medal:SetPoint("CENTER", l.medalBg, "CENTER", 0, 0)
        if l.medal.SetDesaturated then l.medal:SetDesaturated(true) end
        l.medal:SetVertexColor(c[1], c[2], c[3])
        l.chip:ClearAllPoints()
        l.chip:SetPoint("CENTER", l.medalBg, "CENTER", 0, 0)
        if ready then
            l.chip:SetText("?")
            l.chip:SetTextColor(c[1], c[2], c[3])
        end
        l.medalBg:Show()
        l.medal:Show()
    end
end

-- Behind a section label: the game's secondary header art centred on the text (C.sectionArt) with its fold button,
-- or a flat plate (C.sectionPlate).
function C.paintSectionBand(l, w, size, button)
    if not l.sband then l.sband = l:CreateTexture(nil, "BACKGROUND", nil, -2) end
    l.sband:ClearAllPoints()
    if l.brushLine then l.brushLine:Hide() end
    l.sband:SetVertexColor(1, 1, 1, 1)
    l.sband:SetTexCoord(0, 1, 0, 1)
    if C.painted then
        if not l.sink then l.sink = l:CreateTexture(nil, "BACKGROUND", nil, -3) end
        C.paintInk(l.sink, 0.95)
        l.sink:ClearAllPoints()
        l.sink:SetPoint("LEFT", l, "TOPLEFT", -8, -size / 2)
        l.sink:SetSize(w + 16, size + 11)
        l.sink:Show()
        C.paintGold(l.sband, 0.5)
        l.sband:SetPoint("LEFT", l, "TOPLEFT", -10, -size / 2)
        l.sband:SetSize(math.min(w + 16, math.ceil(l.text:GetStringWidth()) + 80), size + 13)
        l.sband:Show()
        l.rule:Hide()
        return
    end
    if C.sectionBrush then
        if not l.brushLine then
            l.brushLine = l:CreateTexture(nil, "BORDER")
            l.brushLine:SetHeight(1)
            l.brushLine:SetTexture("Interface\\Buttons\\WHITE8X8")
            if l.brushLine.SetGradient and CreateColor then
                l.brushLine:SetGradient("HORIZONTAL", CreateColor(0.89, 0.75, 0.47, 0.85), CreateColor(0.89, 0.75, 0.47, 0))
            end
        end
        l.brushLine:ClearAllPoints()
        l.brushLine:SetPoint("BOTTOMLEFT", l, "TOPLEFT", 0, -size - 4)
        l.brushLine:SetWidth(w)
        l.brushLine:Show()
        l.sband:SetTexture("Interface\\AddOns\\QuestTrackerPro\\Media\\CanvasBrush.tga")
        l.sband:SetVertexColor(0.78, 0.58, 0.28, 0.6)
        l.sband:SetPoint("TOPLEFT", -6, 5)
        l.sband:SetSize(w * 0.85, size + 9)
        l.sband:Show()
        l.rule:Hide()
        return
    elseif C.sectionArt and ns.Theme.SetAtlasSafe(l.sband, C.sectionArt) then
        l.sband:SetSize(w + 24, 30)
        l.sband:SetPoint("CENTER", l, "TOPLEFT", w / 2, -size / 2)
        if button then
            if not l.secBtn then l.secBtn = l:CreateTexture(nil, "ARTWORK") end
            l.secBtn:SetSize(16, 16)
            l.secBtn:ClearAllPoints()
            l.secBtn:SetPoint("RIGHT", l, "TOPRIGHT", -2, -size / 2)
            l.secBtn:SetShown(ns.Theme.SetAtlasSafe(l.secBtn, button) and true or false)
        end
    elseif C.sectionPlate and C.plateShape then
        local o = C.plateShape
        if not l.plateShape then l.plateShape = { n = 0 } end
        ns.Shapes.Paint(l.plateShape, l, 0, -3, w + 6, size + 6, { shape = o.shape, corners = o.corners,
            size = o.size, edgeW = o.edgeW, fill = C.sectionPlate, sub = -2,
            edge = o.edgeW > 0 and { C.accent[1], C.accent[2], C.accent[3], 0.7 } or nil })
        l.sband:Hide()
        l.rule:Show()
        return
    elseif C.sectionPlate then
        local p = C.sectionPlate
        l.sband:SetColorTexture(p[1], p[2], p[3], p[4])
        l.sband:SetPoint("TOPLEFT", 0, 3)
        l.sband:SetPoint("BOTTOMRIGHT", 6, 1) -- (past the line: its count keeps a margin)
        l.rule:Show()
    else
        l.rule:Show()
        return
    end
    l.sband:Show()
end

-- A card round a block of lines in the sections that draw none otherwise (themes with C.cardAll). Not inside
-- another card.
function C.blockBegin(y, stripe)
    if not C.cardAll or C.cardTop then return y end
    return C.cardBegin(y, stripe)
end

function C.blockEnd(y, tint)
    if not C.cardAll or not C.cardTop then return y end
    return C.cardEnd(y, tint) + C.lay.questGap
end

-- Adds one line at y (from the top of the content) and returns the y below it, and the line.
-- color: { r, g, b }. o (optional): chip = level text + chipColor; icon (+ iconSize, iconColor, rotate) in the
-- mark column; right = text at the right edge (+ rightColor); bar = progress 0-1 (+ barColor); rule = a divider
-- below; flat = no hover highlight; npc = the NPC's face at the left (FACE_SIZE).
local FACE_SIZE = 30
-- Quest cards: each quest of the log sits on a card of its own (the theme's C.card), so it is clear where one quest
-- ends and the next begins. Lines added while a card is open (C.cardTop) are inset into it. All on C: the main
-- chunk has no locals to spare, and render() is near Lua 5.1's 60 upvalues.
C.CARD_IN = 4
C.lay = C.lay or { questGap = 5, cardTop = 4, cardBottom = 3 }
C.qcards, C.usedQC = {}, 0

function C.resetQuestCards()
    for i = 1, C.usedQC do
        ns.Theme.HideCard(C.qcards[i])
        if C.qcards[i].ink then C.qcards[i].ink:Hide() end
    end
    C.usedQC, C.cardTop = 0, nil
end

-- stripe (optional): the colour of the strip at the card's left (the quest's level colour).
function C.cardBegin(y, stripe)
    C.cardTop, C.cardStripe = y, stripe
    return y + C.lay.cardTop
end

-- Closes the open card at y (as addLine returned it); tint colours its border (a quest ready to turn in).
function C.cardEnd(y, tint)
    local top = C.cardTop
    if not top then return y end
    local bottom = y - C.LINE_GAP + C.lay.cardBottom
    C.usedQC = C.usedQC + 1
    local c = C.qcards[C.usedQC]
    if not c then
        c = ns.Theme.MakeCard(C.content)
        C.qcards[C.usedQC] = c
    end
    ns.Theme.PaintCard(c, C.content, 0, top, C.WIDTH - 2 * C.PAD, bottom - top, C.card, tint, C.cardStripe)
    if C.painted then
        if not c.ink then c.ink = C.content:CreateTexture(nil, "BACKGROUND", nil, -8) end
        C.paintInk(c.ink, 0.92, C.usedQC % 2 == 0)
        c.ink:ClearAllPoints()
        c.ink:SetPoint("TOPLEFT", C.content, "TOPLEFT", -8, -(top - 4))
        c.ink:SetSize(C.WIDTH - 2 * C.PAD + 16, bottom - top + 8)
        c.ink:Show()
    end
    C.cardTop, C.cardStripe = nil, nil
    return bottom
end

-- A finished objective's look: the game's check, a mark of the look's own, or none.
function C.doneOpts()
    local m, o = C.doneMark, nil
    if not m then
        o = { icon = C.check, iconAtlas = C.checkAtlas }
    elseif m.none then
        o = { markW = C.markW }
    else
        o = { icon = m.tex, iconSize = m.size, iconColor = m.color, rotate = m.rotate }
    end
    o.strike = C.doneStrike
    return o
end

-- An unfinished objective's look: a dot in the accent colour, or the game's own grey "-" (Blizzard theme).
-- need (optional): how many the objective asks for (a segmented bar draws one segment per item).
function C.objectiveOpts(bar, need)
    local o
    if C.objNub then
        o = { icon = C.dot, iconAtlas = C.objNub, iconSize = 10, iconColor = C.objective, bar = bar,
            iconH = C.objDash and 2 or nil, iconSizeFallback = 6 }
    elseif C.objDash then
        o = { icon = C.dot, iconSize = 6, iconH = 2, iconColor = C.objective, bar = bar }
    else
        local b = C.bullet
        if b and b.tex then
            o = { icon = b.tex, iconSize = b.size or 8, iconColor = b.color or C.accent, bar = bar, rotate = b.rotate }
        else
            o = { icon = C.dot, iconSize = 5, iconColor = C.accent, bar = bar }
        end
    end
    o.barMax = need
    if C.poi then o.markW = 8 end
    return o
end

-- Themes that show an objective's count at the right (C.countRight): "Thief slain: 6/10" becomes the text
-- "Thief slain" and, in o.right, "6/10". Other themes, or text without a count, come back unchanged.
function C.splitCount(text, o, done)
    if not (C.countRight and type(text) == "string") then return text, o end
    local name, count = text:match("^(.-):%s*(%d+%s*/%s*%d+)$")
    if not name then count, name = text:match("^(%d+%s*/%s*%d+)%s+(.+)$") end
    if not (name and name ~= "") then return text, o end
    o = o or {}
    o.right = count
    o.rightColor = done and (C.doneText or C.dim) or C.text
    return name, o
end

-- Effects of a player's own look (C.fxSmooth, C.fxFlash, C.fxPulse). The game's animation groups run the flash and
-- the pulse; one OnUpdate runs while a bar is growing and stops with the last one. What a quest's objective had is
-- remembered by quest and objective, not by line: lines are reused.
do
    local seen, barSeen, tweens = {}, {}, {}
    local driver
    local TIME = 0.35

    local function step(_, elapsed)
        for bar, t in pairs(tweens) do
            t.at = t.at + elapsed
            local p = math.min(1, t.at / TIME)
            bar:SetWidth(math.max(1, t.from + (t.to - t.from) * p))
            if p >= 1 then tweens[bar] = nil end
        end
        if not next(tweens) then driver:SetScript("OnUpdate", nil) end
    end
    function C.stopTween(bar)
        tweens[bar] = nil
    end

    local function loop(region, kind, fromA, toA, duration)
        if not region.CreateAnimationGroup then return nil end
        local g = region:CreateAnimationGroup()
        if not g then return nil end
        local a = g:CreateAnimation("Alpha")
        a:SetFromAlpha(fromA)
        a:SetToAlpha(toA)
        a:SetDuration(duration)
        if kind then g:SetLooping(kind) end
        return g
    end

    function C.lineEffects(l, o)
        -- A bar grows from what it showed before.
        if C.fxSmooth and o.key and o.bar then
            local was = barSeen[o.key]
            barSeen[o.key] = o.bar
            -- (a shaped bar is repainted at each width instead of resizing one texture)
            local bar = l.bar
            if l.shapeW then
                l.shapeTween = l.shapeTween or { SetWidth = function(_, width) l.paintShape(width) end }
                bar = l.shapeTween
            end
            if was and was < o.bar and (l.shapeW or l.bar:IsShown()) then
                local to = l.shapeW or l.bar:GetWidth()
                local from = to * (was / o.bar)
                bar:SetWidth(math.max(1, from))
                tweens[bar] = { from = from, to = to, at = 0 }
                driver = driver or CreateFrame("Frame")
                driver:SetScript("OnUpdate", step)
            end
        end
        -- A flash over an objective that moved on.
        if C.fxFlash and o.key and o.prog then
            local was = seen[o.key]
            seen[o.key] = o.prog
            if was and o.prog > was then
                if not l.flashTex then
                    l.flashTex = l:CreateTexture(nil, "OVERLAY")
                    l.flashTex:SetAllPoints(l)
                    l.flashAnim = loop(l.flashTex, nil, 1, 0, 0.9)
                    if l.flashAnim and l.flashAnim.SetScript then
                        l.flashAnim:SetScript("OnFinished", function() l.flashTex:SetAlpha(0) end)
                    end
                end
                if l.flashAnim then
                    l.flashTex:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.35)
                    l.flashTex:SetAlpha(1)
                    l.flashAnim:Play()
                end
            end
        end
        -- A quest ready to turn in breathes.
        if C.fxPulse and o.pulse then
            l.pulseAnim = l.pulseAnim or loop(l.text, "BOUNCE", 1, 0.4, 0.9)
            if l.pulseAnim then l.pulseAnim:Play() end
        end
    end
end

-- The hover highlight of a line in the theme's colour. Painted once per theme change, not per redraw.
function C.paintHover(l)
    l.hlGen = C.lookGen
    l.hl:SetColorTexture(C.hover[1], C.hover[2], C.hover[3], C.hover[4])
end

-- A segmented bar (C.bar.style "segments"): one block per item asked for, filled ones in the bar's colour.
function C.barSegments(l, x, y, w, h, need, frac, color, track)
    l.segs = l.segs or {}
    local gap = 2
    local sw = (w - gap * (need - 1)) / need
    local got = math.floor(frac * need + 0.5)
    for i = 1, need do
        local t = l.segs[i]
        if not t then
            t = l:CreateTexture(nil, "ARTWORK")
            l.segs[i] = t
        end
        local c = i <= got and color or track
        t:SetColorTexture(c[1], c[2], c[3], i <= got and 0.95 or (c[4] or 1))
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", l, "TOPLEFT", x + (i - 1) * (sw + gap), y)
        t:SetSize(math.max(1, sw), h)
        t:Show()
    end
end

-- One half-circle end of a pill bar (Media\Dot cut in half), at x / y from the line's top left.
function C.barCap(l, t, side, x, y, r, bh, color, alpha)
    t:ClearAllPoints()
    t:SetPoint("TOPLEFT", l, "TOPLEFT", x, y)
    t:SetSize(r, bh)
    if side == "L" then t:SetTexCoord(0, 0.5, 0, 1) else t:SetTexCoord(0.5, 1, 0, 1) end
    t:SetVertexColor(color[1], color[2], color[3], alpha)
    t:Show()
end

local function addLine(y, x, text, font, color, o)
    o = o or C.none
    local l = acquire()
    if l.group then l.group:Hide() end -- (the Find Group eye: GameHelpers.lua)
    local inCard = C.cardTop and C.CARD_IN or 0
    local padR = o.rightPad or inCard
    x = x + inCard
    local w = C.WIDTH - 2 * C.PAD - x - padR
    local fo = _G[font]
    local size = fo and select(2, fo:GetFont()) or 12
    local tx = 0
    if o.npc then
        if not l.face then
            l.face = makePortrait(l, FACE_SIZE)
            l.face:SetPoint("TOPLEFT", 0, 0)
            l.face:EnableMouse(false)
        end
        setPortrait(l.face, o.npc)
        l.face:Show()
        tx = FACE_SIZE + 7
    elseif o.chip and C.levelInTitle then
        -- "[26] Title", the level in its colour, as the game's quest log writes it.
        if C.noLevel then
            text = text
        elseif C.plainLevel then
            text = ("[%s] %s"):format(o.chip, text)
        else
            local c = o.chipColor or C.text
            text = ("|cff%02x%02x%02x[%s]|r %s"):format(math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5),
                math.floor(c[3] * 255 + 0.5), o.chip, text)
        end
        if o.poi then
            C.paintPoi(l, o.poi, size)
            tx = C.POI_W
        end
    elseif o.chip and not C.noLevel then
        local c = o.chipColor or C.text
        l.chip:SetFontObject(FONT_TEXT)
        l.chip:SetText(o.chip)
        l.chip:SetTextColor(c[1], c[2], c[3])
        l.chip:ClearAllPoints()
        l.chip:SetPoint("TOPLEFT", 0, -1)
        l.chip:SetWidth(C.chipW)
        l.chipBg:ClearAllPoints()
        l.chipBg:SetPoint("TOPLEFT", l.chip, "TOPLEFT", 0, 2)
        l.chipBg:SetPoint("BOTTOMRIGHT", l.chip, "BOTTOMRIGHT", 0, -2)
        -- On a card the level's colour is the card's strip: the number alone, no box.
        -- (C.chipBox: a theme that keeps the box on its cards too)
        l.chipBg:SetColorTexture(c[1], c[2], c[3], (C.cardTop and not C.chipBox) and 0 or (C.chipBox and 0.22 or 0.16))
        l.chip:Show()
        l.chipBg:Show()
        if C.chipShape then C.paintChip(l, c, size) end
        tx = C.chipW + 4
        if C.painted then
            l.chipBg:Hide()
            C.paintMedal(l, c, o.pulse, size)
            tx = C.chipW + 8
        end
    elseif o.icon then
        local s = o.iconSize or math.floor(size * 0.95)
        local c = o.iconColor or { 1, 1, 1 }
        l.mark:SetTexCoord(0, 1, 0, 1)
        if o.iconAtlas and ns.Theme.SetAtlasSafe(l.mark, o.iconAtlas) then
            -- The game's own art, in its own colours.
            l.mark:SetSize(s, s)
            l.mark:SetVertexColor(1, 1, 1)
        else
            if o.iconAtlas then s = o.iconSizeFallback or s end
            l.mark:SetTexture(o.icon)
            l.mark:SetSize(s, o.iconH or s)
            l.mark:SetVertexColor(c[1], c[2], c[3])
        end
        if l.mark.SetRotation then l.mark:SetRotation(o.rotate or 0) end
        l.mark:ClearAllPoints()
        local mw, mx = o.markW or C.markW, nil
        if C.poi then
            if o.iconAtlas and o.iconAtlas == C.checkAtlas then
                -- The game's check hangs left of the dash column.
                mw, mx = 8, -3
                l.mark:SetSize(14, 14)
            elseif x == inCard and not o.markW then
                -- A title-level line ("!" of a quest to take): in the quest icons' column.
                mw = C.POI_W
            end
        end
        l.mark:SetPoint("CENTER", l, "TOPLEFT", mx or (mw / 2 - 1), -math.floor(size / 2) - 1)
        l.mark:Show()
        tx = mw
    elseif o.markW then
        tx = o.markW
    end
    local rw = 0
    if o.abandon and not C.noAbandon then
        -- Centred on the title's first line.
        l.abandon:ClearAllPoints()
        l.abandon:SetPoint("TOPRIGHT", 0, -math.max(0, math.floor((size - C.abandonW) / 2 + 0.5)))
        l.abandon:Show()
        rw = C.abandonW + 6
    end
    if o.button and C.sectionArt then rw = 20 end -- (the section's fold button has the right end)
    -- The right-hand note is in the smaller text font: dropped onto the title's baseline.
    local rfo = _G[FONT_TEXT]
    local rsize = rfo and select(2, rfo:GetFont()) or size
    l.right:ClearAllPoints()
    l.right:SetPoint("TOPRIGHT", -rw, -math.max(0, size - rsize))
    if o.right then
        local c = o.rightColor or C.dim
        l.rightColor = c
        l.right:SetFontObject(FONT_TEXT)
        l.right:SetText(o.right)
        l.right:SetTextColor(c[1], c[2], c[3])
        l.right:Show()
        rw = rw + math.ceil(l.right:GetStringWidth()) + 8
    end
    local c = color or C.text
    l.text:SetFontObject(font)
    l.text:ClearAllPoints()
    if o.center then
        -- In the middle of the line: as far in from both sides as the wider one.
        local inset = math.max(tx, rw)
        l.text:SetPoint("TOPLEFT", inset, 0)
        l.text:SetWidth(math.max(40, w - 2 * inset))
        l.text:SetJustifyH("CENTER")
    else
        l.text:SetPoint("TOPLEFT", tx, 0)
        l.text:SetWidth(math.max(40, w - tx - rw))
        l.text:SetJustifyH("LEFT")
    end
    l.text:SetText(text)
    l.text:SetTextColor(c[1], c[2], c[3])
    local h = math.max(math.ceil(l.text:GetStringHeight()), size, o.npc and FACE_SIZE or 0)
    if C.painted and o.pulse and o.chip then
        if not l.gold then l.gold = l:CreateTexture(nil, "BACKGROUND", nil, -1) end
        C.paintGold(l.gold, 0.55)
        l.gold:ClearAllPoints()
        l.gold:SetPoint("LEFT", l, "TOPLEFT", tx - 14, -math.floor(size / 2))
        l.gold:SetSize(math.min(w - tx + 14, math.ceil(l.text:GetStringWidth()) + 60), size + 14)
        l.gold:Show()
    end
    if o.strike then
        -- A finished objective crossed out, as wide as its text.
        if not l.strike then l.strike = l:CreateTexture(nil, "OVERLAY") end
        l.strike:ClearAllPoints()
        l.strike:SetPoint("LEFT", l.text, "TOPLEFT", 0, -math.floor(size / 2) - 1)
        l.strike:SetSize(math.min(math.ceil(l.text:GetStringWidth()), math.max(40, w - tx - rw)), 1)
        l.strike:SetColorTexture(c[1], c[2], c[3], 0.75)
        l.strike:Show()
    end
    -- (a theme without bars keeps only the ones with a meaning of their own: a timer, the weekly meter)
    if o.bar and not (C.bar and C.bar.style == "none" and not (o.barColor or o.barH)) then
        local bw = o.barW or (w - tx)
        -- On a card the bar is thin and close under its text: the gap between quests stays the larger one.
        local slim = inCard > 0 and not o.barH
        -- The theme's bar (C.bar: style, height); a bar with its own height and colours keeps them flat.
        local look = (o.barH or o.barColor or o.barTrack) and C.none or C.bar
        local bh = o.barH or (look and look.h) or (slim and 2 or 3)
        -- (the painted look's bar is a short brush stroke)
        local brush = C.painted and not (o.barH or o.barColor or o.barTrack)
        if brush then bw, bh = math.min(bw, 170), 6 end
        -- The track: the bar's own hue, lighter (o.barTrack), else the neutral one.
        local tc = o.barTrack or C.barBg
        local gap = slim and 2 or 3
        if not l.barEdge then
            l.barEdge = l:CreateTexture(nil, "BACKGROUND", nil, -1)
        end
        l.barBg:ClearAllPoints()
        l.barBg:SetPoint("TOPLEFT", tx, -(h + gap))
        l.barBg:SetSize(bw, bh)
        l.barEdge:ClearAllPoints()
        l.barEdge:SetPoint("TOPLEFT", l.barBg, "TOPLEFT", -1, 1)
        l.barEdge:SetPoint("BOTTOMRIGHT", l.barBg, "BOTTOMRIGHT", 1, -1)
        local bc = o.barColor or C.accent
        local pill = look and look ~= C.none and look.round
        local shape = look and look ~= C.none and look.shape
        if shape then
            -- The player's own bar shape (Core/Shapes.lua) in place of the two flat textures.
            l.barEdge:Hide()
            l.barBg:ClearAllPoints()
            l.barBg:SetPoint("TOPLEFT", tx, -(h + gap))
            l.barBg:SetSize(bw, bh)
            l.barBg:SetColorTexture(0, 0, 0, 0)
            l.barBg:Show()
            if not l.trackShape then l.trackShape, l.fillShape = { n = 0 }, { n = 0 } end
            ns.Shapes.PaintBar(l.trackShape, l, tx, h + gap, bw, bh, shape, tc, tc[4] or 1, nil, "BACKGROUND", 0)
            local f = math.max(0, math.min(1, o.bar))
            if f > 0 then
                local fill, top, grad = look.fill or bc, h + gap, look.grad
                l.shapeW = math.max(2 * ns.Shapes.BarEnd(shape, bh), bw * f)
                l.paintShape = function(width)
                    ns.Shapes.PaintBar(l.fillShape, l, tx, top, width, bh, shape, fill, 0.95, grad, "ARTWORK", 0)
                end
                l.paintShape(l.shapeW)
            end
        elseif pill then
            -- A pill: the track and the fill are a flat middle with a half circle (Media\Dot) at each end.
            ns.Theme.StyleBar(l.barBg, l.bar, l.barEdge, { style = "flat", fill = look.fill }, bc, tc)
            if l.barEdge then l.barEdge:Hide() end
            if not l.caps then
                l.caps = {}
                for i = 1, 4 do
                    l.caps[i] = l:CreateTexture(nil, i <= 2 and "BACKGROUND" or "ARTWORK")
                    l.caps[i]:SetTexture(C.dot == nil and "" or "Interface\\AddOns\\QuestTrackerPro\\Media\\Dot")
                end
            end
            local r = bh / 2
            local fc2 = look.fill or bc
            l.barBg:ClearAllPoints()
            l.barBg:SetPoint("TOPLEFT", tx + r, -(h + gap))
            l.barBg:SetSize(math.max(1, bw - bh), bh)
            local cap, cy = C.barCap, -(h + gap)
            cap(l, l.caps[1], "L", tx, cy, r, bh, tc, tc[4] or 1)
            cap(l, l.caps[2], "R", tx + bw - r, cy, r, bh, tc, tc[4] or 1)
            l.barBg:Show()
            local f = math.max(0, math.min(1, o.bar))
            if f > 0 then
                local fw = math.max(bh, bw * f)
                l.bar:ClearAllPoints()
                l.bar:SetPoint("TOPLEFT", l.barBg, "TOPLEFT", 0, 0)
                l.bar:SetSize(math.max(1, fw - bh), bh)
                l.bar:Show()
                cap(l, l.caps[3], "L", tx, cy, r, bh, fc2, 0.95)
                cap(l, l.caps[4], "R", tx + fw - r, cy, r, bh, fc2, 0.95)
                if look.spark then
                    if not l.spark then l.spark = l:CreateTexture(nil, "OVERLAY", nil, 1) end
                    l.spark:SetTexture(look.spark)
                    l.spark:SetVertexColor(1, 1, 1, 0.95)
                    l.spark:SetSize(bh * 2 + 2, bh * 2 + 2)
                    l.spark:ClearAllPoints()
                    l.spark:SetPoint("CENTER", l.caps[4], "RIGHT", 0, 0)
                    l.spark:Show()
                end
            end
        elseif look and look.style == "segments" and o.barMax and o.barMax > 1 and o.barMax <= 10 then
            l.barEdge:Hide()
            C.barSegments(l, tx, -(h + gap), bw, bh, o.barMax, math.max(0, math.min(1, o.bar)), look.fill or bc, tc)
        else
        ns.Theme.StyleBar(l.barBg, l.bar, l.barEdge, look ~= C.none and look or nil, bc, tc)
        if brush then
            if l.barEdge then l.barEdge:Hide() end
            l.barBg:SetTexture("Interface\\AddOns\\QuestTrackerPro\\Media\\CanvasBrush.tga")
            l.barBg:SetVertexColor(1, 1, 1, 0.22)
            l.bar:SetTexture("Interface\\AddOns\\QuestTrackerPro\\Media\\CanvasBrush.tga")
            l.bar:SetVertexColor(1, 0.77, 0.31, 1)
        end
        l.barBg:Show()
        local f = math.max(0, math.min(1, o.bar))
        if f > 0 then
            -- The stat bar art has a rim: the fill sits inside it.
            local inset = look and look.style == "stat" and l.bar.GetAtlas and l.bar:GetAtlas() and 1 or 0
            l.bar:ClearAllPoints()
            l.bar:SetPoint("TOPLEFT", l.barBg, "TOPLEFT", inset, -inset)
            l.bar:SetSize(math.max(1, (bw - 2 * inset) * f), math.max(1, bh - 2 * inset))
            l.bar:Show()
            -- The theme's spark (C.bar.spark): a bright mark where the fill ends.
            if look and look.spark and look ~= C.none then
                if not l.spark then l.spark = l:CreateTexture(nil, "OVERLAY", nil, 1) end
                l.spark:SetTexture(look.spark)
                l.spark:SetVertexColor(1, 1, 1, 0.95)
                l.spark:SetSize(bh * 2 + 2, bh * 2 + 2)
                l.spark:ClearAllPoints()
                l.spark:SetPoint("CENTER", l.bar, "RIGHT", 0, 0)
                l.spark:Show()
            end
        end
        end
        h = h + gap + bh
    end
    if C.fxSmooth or C.fxFlash or C.fxPulse then C.lineEffects(l, o) end
    if o.rule then
        l.rule:ClearAllPoints()
        l.rule:SetPoint("BOTTOMLEFT", 0, 0)
        l.rule:SetPoint("BOTTOMRIGHT", 0, 0)
        h = h + 4
        -- A section header on the game's own header art (Blizzard and Classic), on a plate (Slate), else the divider.
        if C.sectionArt or C.sectionPlate or C.sectionBrush then
            C.paintSectionBand(l, w, size, o.button)
        elseif C.headerArt then
            if not l.sband then l.sband = l:CreateTexture(nil, "BACKGROUND", nil, -2) end
            l.sband:ClearAllPoints()
            l.sband:SetPoint("TOPLEFT", -2, 3)
            l.sband:SetPoint("BOTTOMRIGHT", 2, -1)
            if ns.Theme.SetAtlasSafe(l.sband, C.headerArt) then
                l.sband:Show()
            else
                l.sband:Hide()
                l.rule:Show()
            end
        else
            l.rule:Show()
        end
        if l.rule:IsShown() then C.paintRule(l) end
    end
    l.textColor = c
    if l.hlGen ~= C.lookGen then C.paintHover(l) end
    l.hl:SetShown(not o.flat)
    l:ClearAllPoints()
    l:SetPoint("TOPLEFT", C.content, "TOPLEFT", x, -y)
    l:SetSize(w, h)
    return y + h + C.LINE_GAP, l
end

-- A spotted quest mob (rare spotter): the titles of its quests in the tracker light up softly in the quest's
-- colour for a few seconds, pulsing gently and fading out. Lines are redrawn meanwhile: each frame looks again.
do
local SPOT_GLOW = 8 -- seconds
local glowUntil = {} -- questID -> time
local lootQuests = {} -- questID -> true while an unlooted 100% drop sits on a corpse
local driver
local function glowTick()
    local now, any = GetTime(), false
    for q, untilT in pairs(glowUntil) do
        if now >= untilT then glowUntil[q] = nil else any = true end
    end
    if next(lootQuests) then any = true end
    for i = 1, C.used do
        local l = lines[i]
        local hasLoot = l.head and lootQuests[l.questID]
        local untilT = l.head and glowUntil[l.questID]
        if hasLoot then
            local a = hasLoot == "subtle"
                and (0.07 + 0.05 * (0.5 + 0.5 * math.sin(now * 3.5)))
                or (0.16 + 0.14 * (0.5 + 0.5 * math.sin(now * 5.5)))
            l.spot:SetColorTexture(1.0, 0.82, 0.12, a)
            l.spot:Show()
        elseif untilT then
            local left = untilT - now
            local fade = math.min(1, left / 1.5, (SPOT_GLOW - left) / 0.3)
            local a = (0.14 + 0.12 * (0.5 + 0.5 * math.sin(now * 5))) * math.max(0, fade)
            local r, g, b = difficultyRGB(type(l.head) == "number" and l.head or nil)
            l.spot:SetColorTexture(r, g, b, a)
            l.spot:Show()
        elseif l.spot:IsShown() then
            l.spot:Hide()
        end
    end
    if not any then driver:SetScript("OnUpdate", nil) end
end
function C.spotGlow(questIDs)
    local untilT = GetTime() + SPOT_GLOW
    for _, q in ipairs(questIDs) do glowUntil[q] = untilT end
    driver = driver or CreateFrame("Frame")
    driver:SetScript("OnUpdate", glowTick)
end
function C.setLootGlow(questMap)
    wipe(lootQuests)
    if type(questMap) == "table" then
        for q, v in pairs(questMap) do
            if v then lootQuests[q] = v end
        end
    end
    if next(lootQuests) or next(glowUntil) then
        driver = driver or CreateFrame("Frame")
        driver:SetScript("OnUpdate", glowTick)
    elseif driver then
        glowTick()
    end
end
end

-- Space before the next section header: consecutive collapsed plain headers stay tight.
function C.sectionGap(y)
    if C.lastClosedY == y then
        if C.sectionArt or C.sectionPlate or C.sectionBrush or C.painted then
            return C.lay.sectionGap or 4
        end
        return 0
    end
    return C.lay.sectionGap or 4
end

-- A section header: arrow (down open, right closed), label, count at the right, a divider.
local function addSection(y, key, label, count)
    C.lastClosedY = nil
    if C.painted then y = y + 6 end -- (its stroke stands clear of the block above)
    local closed = settings().closed[key]
    if C.renderedSections then C.renderedSections[#C.renderedSections + 1] = key end
    local name = (label:gsub("%s*%(%%d%)", "")):upper()
    local l
    local sec = C.section
    local plainClosed = closed and not (C.sectionArt or C.sectionPlate or C.sectionBrush or C.painted)
    if sec and sec.style == "flush" then
        -- The theme's own header: its icon (dim when folded), the title flush left, the count in brackets or at the right.
        local title = (label:gsub("%s*%(%%d%)", ""))
        if sec.upper then title = title:upper() end
        local brackets = sec.count == "brackets"
        -- The header's colour: the accent, or the quiet "dim" a theme asks for (a folded one is dimmer still).
        local sc = sec.color == "dim" and C.dim or C.accent
        if closed then sc = { C.dim[1] * 0.7, C.dim[2] * 0.7, C.dim[3] * 0.7 } end
        y, l = addLine(y, 0, brackets and ("%s (%s)"):format(title, tostring(count)) or title,
            (sec.font == "own" and "QTPSecFont") or (sec.font == "text" and FONT_TEXT)
                or (sec.font == "head" and FONT_HEAD) or FONT_TITLE, sc, {
            icon = sec.icon, iconSize = sec.iconSize or 12, iconColor = closed and C.dim or C.accent,
            right = (not brackets and sec.count ~= "none") and tostring(count) or nil, rule = sec.rule ~= false,
            rotate = sec.rotate,
            button = C.sectionArt and ("ui-questtrackerbutton-secondary-" .. (closed and "expand" or "collapse")),
            markW = (C.cardAll and not sec.icon) and 6 or nil, rightPad = C.sectionPlate and 6 or nil,
            center = sec.align == "center" })
        l.section = key
        local outY = y + (plainClosed and 0 or (C.lay.headGap or 1))
        if closed then C.lastClosedY = outY end
        return outY, closed
    end
    y, l = addLine(y, 0, name, FONT_TEXT, C.accent, {
        icon = C.arrow, iconSize = 12, iconColor = C.accent, rotate = closed and 0 or -math.pi / 2,
        right = tostring(count), rule = true, center = true })
    l.section = key
    local outY = y + (plainClosed and 0 or 1)
    if closed then C.lastClosedY = outY end
    return outY, closed
end

-- For the Tracker/ files after this one.
S.FACE_SIZE, S.addLine, S.addSection = FACE_SIZE, addLine, addSection
