-- ns.MapGround (Core/Core.lua): our drawings on the world map count up from where Blizzard's own art ends (its
-- pins sit at fixed levels from 2000), not from the canvas, which is under all of them.
local src = assert(io.open("Core/Core.lua", "r")):read("*a"):gsub("\r\n", "\n")
local body = assert(src:match("\nfunction ns%.MapGround%(map%).-\nend\n"), "ns.MapGround not found")
local ns = {}
assert(load("local ns = ..." .. body))(ns)

local failed = 0
local function check(ok, what)
    if not ok then failed = failed + 1; print("FAIL: " .. what) end
end
local canvas = { GetFrameLevel = function() return 3 end }
local plain = { GetCanvas = function() return canvas end }
check(ns.MapGround(plain) == 3, "no level manager: the canvas's level")
local levels = { GetValidFrameLevel = function(_, kind)
    return kind == "PIN_FRAME_LEVEL_MAP_HIGHLIGHT" and 2009 or 2000
end }
local map = { GetCanvas = plain.GetCanvas, GetPinFrameLevelsManager = function() return levels end }
check(ns.MapGround(map) == 2008, "with the game's levels: under the highlight, over explored ground")

print(("Map Ground Tests finished: %d failed"):format(failed))
if failed > 0 then os.exit(1) end
