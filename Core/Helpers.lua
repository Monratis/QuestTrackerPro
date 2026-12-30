-- Quest Tracker Pro: small functions more than one file needs.
local _, ns = ...

-- A field of a QuestieDB entry ("Quest", "Npc", "Item"...), with our Forever fixes on quests and items; else nil.
function ns.DBField(entity, id, key)
    local QDB = ns.LibQuestieDB
    if not (QDB and QDB[entity] and id) then return nil end
    local ok, v = pcall(QDB[entity].Get, id, key)
    if entity == "Quest" then return ns.FixQuestField(id, key, ok and v or nil) end
    if entity == "Item" then return ns.FixItemField(id, key, ok and v or nil) end
    if not ok then return nil end
    return v or nil
end

-- OpenMap's stitched world map (when it shows): its art covers the canvas, and the map under the view is a
-- continent. Its API places a zone's point on that map and tells the level its art reaches.
function ns.StitchedMap()
    local api = _G.OpenMapAPI
    if api and api.IsStitched and api.WorldFromMap and api.MapFromWorld then
        local ok, on = pcall(api.IsStitched)
        if ok and on then return api end
    end
end

-- OpenMap's controller view (the game's Gamepad UI): a canvas of its own over the world map, with Blizzard's made
-- see-through under it, so marks have to go on that one. While it is on screen: its API, the canvas, the uiMapID
-- the canvas covers and a string that changes as the view pans or zooms.
function ns.PadMap()
    local api = _G.OpenMapAPI
    if not (api and api.GetPadMap and api.WorldFromMap and api.MapFromWorld) then return end
    local ok, canvas, mapID, u, v, zoom = pcall(api.GetPadMap)
    if not (ok and canvas and mapID) then return end
    return api, canvas, mapID, ("%.4f:%.4f:%.3f"):format(u or 0, v or 0, zoom or 0)
end

-- The controller's cursor on the world map (the game's own, as OpenMap's controller view reads it): screen pixels,
-- or nil while the pad is not on the map.
function ns.PadCursor(map)
    local soft = _G.SoftCursor
    if not (soft and soft:IsShown()) then return end
    if map.IsCanvasGamepadFocus and not map:IsCanvasGamepadFocus() then return end
    local left, bottom, w, h = soft:GetRect()
    if not left then return end
    local scale = soft:GetEffectiveScale()
    return (left + w / 2) * scale, (bottom + h / 2) * scale
end

-- A draw run inside Blizzard's map calls (OnShow, OnMapChanged): an error of ours is reported but never stops the
-- map's own code, nor the next draws (failed() clears what would hold them back).
function ns.SafeDraw(draw, failed)
    return function()
        local ok, err = pcall(draw)
        if not ok then
            failed()
            local handler = geterrorhandler and geterrorhandler()
            if handler then handler(err) end
        end
    end
end

---------------------------------------------------------------------------
-- Widgets of our own windows (the tracker's fonts: ns.QT.fonts)
---------------------------------------------------------------------------
function ns.FontSize()
    local f = _G[ns.QT.fonts.text]
    local size
    -- (not "f and f:GetFont()": "and" keeps the first result only, the size would be lost)
    if f then
        local _
        _, size = f:GetFont()
    end
    -- (a font not set up yet reports 0)
    return (size and size > 0) and size or 12
end

function ns.Color(fs, c, alpha)
    fs:SetTextColor(c[1], c[2], c[3], alpha or 1)
end

function ns.Fill(tex, c, alpha)
    tex:SetColorTexture(c[1], c[2], c[3], alpha or c[4] or 1)
end

function ns.Label(parent, font, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or ns.QT.fonts.text)
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    return fs
end
