-- Quest Tracker Pro: the settings picked from pictures in the Monra Addons hub (Monra - Libraries 1.3 or newer).
-- Each function returns the cards of one setting: { value, label, note, build(frame, width) -> height, repaint }.
local _, ns = ...
local L = ns.L

local Pictures = {}
ns.PanelPictures = Pictures

local MAX_OWN = 2 -- own looks beside the built-in ones; the rest stay in the look editor

local function box(frame, width, height, alpha)
    local f = CreateFrame("Frame", nil, frame)
    f:SetSize(width, height)
    f:SetPoint("TOP", frame, "TOP")
    local back = f:CreateTexture(nil, "BACKGROUND")
    back:SetAllPoints()
    back:SetColorTexture(0, 0, 0, alpha or 0.45)
    return f
end

-- ===== the tracker's theme: a small tracker drawn in each =====
function Pictures.Themes(current)
    local T = ns.Theme
    local ids, own = {}, {}
    for _, entry in ipairs(T.List()) do
        if entry.own then
            -- the one in use first
            if entry.id == current then table.insert(own, 1, entry) else own[#own + 1] = entry end
        elseif entry.shared then
            -- one picture for the lot, plus the one in use
            if entry.id == current then ids[#ids + 1] = entry end
        elseif entry.id == "auto" or not T.IsThemeAvailable or T.IsThemeAvailable(entry.id) then
            ids[#ids + 1] = entry
        end
    end
    for i = 1, math.min(MAX_OWN, #own) do ids[#ids + 1] = own[i] end
    local out = {}
    for _, entry in ipairs(ids) do
        out[#out + 1] = { value = entry.id, label = (entry.own or entry.shared) and entry.label or T.CardLabel(entry.id),
            build = function(frame, width)
                local mini = ns.MiniTracker(frame, 0, 0, width, 100, { noTurnIn = true })
                local function Paint() mini:Paint(entry.id, true) end
                Paint()
                return 100, Paint
            end }
    end
    return out
end

-- ===== the quest marker on nameplates: the addon's own mark beside a health bar like the game's =====
local function plate(marker)
    return function(frame, width)
        local f = box(frame, width, 44, 0.25)
        local bar = CreateFrame("StatusBar", nil, f)
        bar:SetPoint("LEFT", 30, -4)
        bar:SetPoint("RIGHT", -8, -4)
        bar:SetHeight(14)
        bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
        bar:SetStatusBarColor(0.8, 0.1, 0.1)
        bar:SetMinMaxValues(0, 1)
        bar:SetValue(0.7)
        ns.QuestMarkPicture(bar, marker)
        return 44
    end
end

function Pictures.Marker()
    return {
        { value = "square", label = L.OPT_MARKER_SQUARE, build = plate("square") },
        { value = "star", label = L.OPT_MARKER_STAR, build = plate("star") },
        { value = "off", label = L.OPT_MARKER_OFF, build = plate("off") },
    }
end

-- ===== on or off: the thing itself, as the game draws it, and the same spot without it =====
local BOX_H = { arrow = 100, itemButton = 84, lootToast = 60 }
local DRAW = {}

function DRAW.arrow(f)
    local arrow = ns.ArrowPicture(f, L.THEME_PREVIEW_Q1, L.QT_LOC_YARDS:format(340))
    arrow:SetPoint("TOP", 0, -8)
end

function DRAW.itemButton(f)
    local button = ns.ItemButtonPicture(f, "Interface\\Icons\\INV_Misc_Herb_07")
    button:SetPoint("BOTTOM", 0, 12)
end

function DRAW.lootToast(f, width)
    local card, w, h = ns.ToastPicture(f, { title = L.SU_MOCK_TOAST_ITEM, sub = L.THEME_PREVIEW_Q1, right = "3/8",
        frac = 0.375, icon = "Interface\\Icons\\INV_Fabric_Linen_01" })
    local scale = math.min(1, (width - 8) / w, (BOX_H.lootToast - 6) / h)
    card:SetScale(scale)
    card:SetPoint("CENTER")
end

-- Cards "on" and "off" for a checkbox; `kind` is a key of DRAW.
function Pictures.OnOff(kind)
    local function card(on)
        return function(frame, width)
            local f = box(frame, width, BOX_H[kind], on and 0.45 or 0.15)
            if on then DRAW[kind](f, width) end
            return BOX_H[kind]
        end
    end
    return {
        { value = true, label = _G.VIDEO_OPTIONS_ENABLED or "Enabled", build = card(true) },
        { value = false, label = _G.VIDEO_OPTIONS_DISABLED or "Disabled", build = card(false) },
    }
end
