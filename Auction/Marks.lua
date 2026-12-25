-- Quest Tracker Pro, upgrade marks: with our own weights in use, an item's tooltip says its score and how much of an
-- upgrade it is, and the bags - the game's own or any bag addon's - put an arrow on upgrades (Pawn and GearQuest
-- show their own).
local _, ns = ...
-- (measured by /qb perf; some tests load a file without Core.lua)
local function perfed(key, fn) return ns.Measured and ns.Measured(key, fn) or fn end

local A = ns.Auction
local L = ns.L

local M = {}
A.Marks = M

-- link -> what was said about it; worn = the equipment compared against, scored. Both until Forget.
local known, worn, scorer = {}, nil, nil
local listeners = {} -- bag addons that draw the arrows themselves
-- button -> the item and icon it showed when its arrow was last worked out (false: none)
local seenLink, seenIcon = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })

local function secret(v)
    return issecretvalue and issecretvalue(v) or false
end

local function instant(link)
    local get = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    return get(link)
end

-- Are our weights the ones scoring? Second: are they to be shown on items?
-- (by the general choice, never by the one made in the auction lists: so is everything else in this file)
local function active()
    local engine = A.Engine()
    local ours = engine ~= nil and engine.id == "qtp"
    return ours, ours and ns.InitDB().quests.scoreMarks ~= false
end

-- What is worn, scored; nil while some of it cannot be read yet.
local function equipped()
    if worn then return worn end
    local out = {}
    for slot = 1, 18 do
        local link = slot ~= 4 and GetInventoryItemLink("player", slot) -- (4: the shirt)
        if link then
            local itemID, _, _, invType, _, classID, subClassID = instant(link)
            -- (a fishing pole in hand is not the weapon to beat)
            if not (slot == 16 and classID == 2 and subClassID == 20) then
                local score = scorer(link)
                if not score then return nil end
                out[slot] = { score = score, itemID = itemID, invType = invType, link = link }
            end
        end
    end
    worn = out
    return out
end

function M.Active() return A.AsGlobal(active) end

-- { score, pct (of an upgrade), empty, level (when it can only be worn later) } for an item of gear this character
-- can use; false for anything else; nil while it cannot be read yet.
local function judge(link)
    if type(link) ~= "string" or secret(link) or not M.Active() then return false end
    local said = known[link]
    if said ~= nil then return said end
    scorer = scorer or A.Scorer()
    if not scorer then return false end
    local itemID, _, _, invType = instant(link)
    if not (itemID and invType and A.SLOTS[invType] and A.SLOTS[invType][1] <= 18) then
        known[link] = false
        return false
    end
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local name, _, _, _, reqLevel = getInfo(link)
    if not name then return nil end
    local level = UnitLevel("player")
    reqLevel = tonumber(reqLevel) or 0
    local C = ns.TrackerShare and ns.TrackerShare.C
    if C and C.canUse and not C.canUse(itemID, math.max(level, reqLevel)) then
        known[link] = false
        return false
    end
    local score, now = scorer(link), equipped()
    if not score or not now then return nil end
    said = { score = score, level = reqLevel > level and reqLevel or nil }
    local isWorn = false
    for _, have in pairs(now) do
        if have.link == link then isWorn = true end
    end
    if score > 0 and not isWorn then
        local delta, base = A.Compare({ itemID = itemID, invType = invType, link = link, score = score }, now,
            CanDualWield and CanDualWield())
        if delta and delta > 0.001 then
            if base > 0 then said.pct = A.Percent(delta, base, now) else said.empty = true end
        end
    end
    known[link] = said
    return said
end

function M.Check(link) return A.AsGlobal(judge, link) end

local used -- the scale and weights the lists were compared with when talents last changed

local TALENT_EVENTS = { CHARACTER_POINTS_CHANGED = true, TRAIT_CONFIG_UPDATED = true, PLAYER_TALENT_UPDATE = true }

local function generalScale()
    if not M.Active() then return nil end
    local scale, _, engine = A.Scale()
    if not scale then return nil end
    -- (the level is in the stamp: a new level alone is heard by the others)
    local stamp = engine.stamp and engine.stamp(scale.id) or scale.id
    return (stamp:gsub("@%d+,", "@,"))
end

local function scaleNow() return A.AsGlobal(generalScale) end

-- Gear, level, talents or the choice of scoring changed.
function M.Forget()
    wipe(known)
    wipe(seenLink) -- (the same item may now be worth something else)
    worn, scorer = nil, nil
    for _, listener in ipairs(listeners) do
        local ok, err = pcall(listener)
        if not ok and geterrorhandler then geterrorhandler()(err) end
    end
end

function M.OnChanged(listener)
    listeners[#listeners + 1] = listener
end

---------------------------------------------------------------------------
-- Tooltips
---------------------------------------------------------------------------
function M.AddLines(tip, link)
    if not select(2, M.Active()) then return end
    local said = M.Check(link)
    if not said or said.score <= 0 then return end
    local verdict = ""
    if said.empty then
        verdict = "  |cff40ff40" .. L.MARK_EMPTY .. "|r"
    elseif said.pct then
        verdict = "  |cff40ff40" .. A.PercentText(said.pct, L.MARK_UPGRADE) .. "|r"
    end
    if verdict ~= "" and said.level then verdict = verdict .. " " .. L.MARK_LEVEL:format(said.level) end
    tip:AddLine(L.MARK_SCORE:format(said.score) .. verdict, 0.55, 0.85, 1)
    tip:Show()
end

local function ours(tip)
    return tip == GameTooltip or tip == ItemRefTooltip or tip == ShoppingTooltip1 or tip == ShoppingTooltip2
end

local function onItem(tip)
    if not (tip and ours(tip)) then return end
    local link
    if TooltipUtil and TooltipUtil.GetDisplayedItem then
        link = select(2, TooltipUtil.GetDisplayedItem(tip))
    elseif tip.GetItem then
        link = select(2, tip:GetItem())
    end
    if not secret(link) and link then M.AddLines(tip, link) end
end

if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onItem)
elseif GameTooltip and GameTooltip.HookScript then
    GameTooltip:HookScript("OnTooltipSetItem", onItem)
    if ItemRefTooltip then ItemRefTooltip:HookScript("OnTooltipSetItem", onItem) end
end

---------------------------------------------------------------------------
-- Bags: the game's and any addon's
---------------------------------------------------------------------------
-- A bag addon cannot let an item be used without the game's own item button, so those are what is looked for, a few
-- frames at a time (there is no list of them, and no event when one is made). The game lists frames in the order
-- they were made and never drops one: after the first walk only those past the last one seen are new. Walking all of
-- them again and again cost slow computers steady time, so that is done once in a long while, a little at a time
-- (for a frame that became an item button after it was passed).
local PER_TICK, REST, PAINT_EVERY = 1000, 20, 3
local PER_TICK_AGAIN, FULL_EVERY = 200, 600 -- frames a tick on a repeat walk; ticks between two (a minute)
local buttons = setmetatable({}, { __mode = "k" })
-- (our own table: nothing is written on the game's buttons)
local arrows = setmetatable({}, { __mode = "k" })
local cursor, resting, ticks, drawn = nil, 0, 0, false
-- (the repeat walk has a place of its own: new frames are still looked for past `cursor` while it goes on)
local walked, sinceFull, again, back = false, 0, false, nil

local function isItemButton(frame)
    if frame.IsForbidden and frame:IsForbidden() then return false end
    -- (a bag addon that draws our arrow itself marks its buttons)
    if frame.QTPArrowOwned or type(frame.GetBagID) ~= "function" then return false end
    return (frame.UpdateNewItem or frame.UpdateJunkItem or frame.UpdateExtended) ~= nil
end

-- Looks at up to `count` frames after `from`: the last one seen, and whether that was the end of the list.
local function walk(from, count)
    for _ = 1, count do
        local frame = EnumerateFrames(from)
        if not frame then return from, true end
        from = frame
        if isItemButton(frame) then buttons[frame] = true end
    end
    return from, false
end

local function look()
    local done
    sinceFull = sinceFull + 1
    if resting > 0 then
        resting = resting - 1
    else
        cursor, done = walk(cursor, PER_TICK)
        if done then resting, walked = REST, true end
    end
    if walked and sinceFull >= FULL_EVERY then
        back, sinceFull, again = nil, 0, true
    end
    if again then
        back, done = walk(back, PER_TICK_AGAIN)
        again = not done
    end
end

-- What the button shows now: the item's link and the icon on it. Both are plain values (no table is made), so
-- this is cheap enough to ask a few times a second.
local function shown(button)
    local ok, bag = pcall(button.GetBagID, button)
    if not ok or type(bag) ~= "number" then return nil end
    local slot = button:GetID()
    local link
    if C_Container.GetContainerItemLink then
        local got, value = pcall(C_Container.GetContainerItemLink, bag, slot)
        if got then link = value end
    else
        local got, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
        if got and type(info) == "table" then link = info.hyperlink end
    end
    if secret(link) then link = nil end
    local name = button.GetName and button:GetName()
    local icon = button.icon or button.Icon or (name and _G[name .. "IconTexture"])
    local texture = icon and icon.GetTexture and icon:GetTexture()
    if secret(texture) then texture = nil end
    return link, texture, bag, slot
end

-- A button away from a bag frame (another character's view, a kept bank) may name a slot that holds something
-- else: the icons then differ.
local function sameIcon(bag, slot, texture)
    if type(texture) ~= "number" then return true end
    local got, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
    local file = got and type(info) == "table" and info.iconFileID
    return type(file) ~= "number" or secret(file) or file == texture
end

-- Worked out again only when the button shows another item (a new one, a moved one, another tab) or after
-- Forget (other gear, level or talents).
local function paintButton(button)
    -- (Pawn lights the game's own arrow by its weights, again with every bag change: ours are the ones chosen)
    if button.UpgradeIcon then button.UpgradeIcon:Hide() end
    local link, texture, bag, slot = shown(button)
    link, texture = link or false, texture or false
    if seenLink[button] == link and seenIcon[button] == texture then return end
    local said = link and sameIcon(bag, slot, texture) and M.Check(link)
    local show = said and (said.pct or said.empty) and not said.level
    local arrow = arrows[button]
    if show and not arrow then
        arrow = button:CreateTexture(nil, "OVERLAY", nil, 7)
        arrow:SetAtlas("bags-greenarrow", true)
        arrow:SetPoint("TOPLEFT", 1, -1)
        arrows[button] = arrow
    end
    if arrow then arrow:SetShown(show and true or false) end
    -- (nil: the item cannot be read yet, asked again next time - and the item shown before is forgotten too, or
    -- coming back to it would leave its arrow hidden)
    if said == nil then
        seenLink[button], seenIcon[button] = nil, nil
    else
        seenLink[button], seenIcon[button] = link, texture
    end
end

function M.Tick()
    if not (EnumerateFrames and C_Container and C_Container.GetContainerItemInfo) then return end
    if not select(2, M.Active()) then
        if drawn then
            for _, arrow in pairs(arrows) do arrow:Hide() end
            wipe(seenLink)
            drawn = false
        end
        return
    end
    look()
    ticks = ticks + 1
    if ticks < PAINT_EVERY then return end
    ticks, drawn = 0, true
    for button in pairs(buttons) do
        if button:IsVisible() then paintButton(button) end
    end
end

if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(0.1, perfed("bag arrows", M.Tick)) end

---------------------------------------------------------------------------
local watcher = CreateFrame and CreateFrame("Frame")
if watcher then
    for _, event in ipairs({ "PLAYER_LOGIN", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "CHARACTER_POINTS_CHANGED",
        "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE" }) do
        pcall(watcher.RegisterEvent, watcher, event)
    end
    -- (after the other files have heard it too: a new level or talent is then the one read)
    watcher:SetScript("OnEvent", perfed("bag arrows events", function(_, event)
        if event == "PLAYER_LOGIN" then
            if C_Timer and C_Timer.After then C_Timer.After(5, function() used = scaleNow() end) end
            return
        end
        local function forget()
            -- (talents pick our spec and change its weights: the lists and quest rewards are then compared again)
            local now = TALENT_EVENTS[event] and scaleNow()
            if now and now ~= used then
                used = now
                A.EngineChanged()
            else
                M.Forget()
            end
        end
        if C_Timer and C_Timer.After then C_Timer.After(0, forget) else forget() end
    end))
end
