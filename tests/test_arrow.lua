-- Arrow.lua: the turn of the arrow and the distance to a path's leg.
local passed, failed = 0, 0
local function check(ok, what)
    if ok then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. what) end
end
_G.math.atan2 = math.atan2 or math.atan
local ns = { L = setmetatable({}, { __index = function(_, k) return k end }) }
assert(loadfile("Arrow.lua"))("QuestTrackerPro", ns)
local T = ns.Arrow._test
local pi = math.pi
-- World x north, y west. Facing north, a target to the west: a quarter turn counter-clockwise (left).
check(math.abs(T.angle(0, 0, 0, 100, 0) - pi / 2) < 1e-9, "west while facing north: +pi/2")
check(math.abs(T.angle(0, 0, 100, 0, 0)) < 1e-9, "north while facing north: straight on")
-- Facing west, a target to the north: a quarter turn clockwise (right).
check(math.abs(T.angle(0, 0, 100, 0, pi / 2) + pi / 2) < 1e-9, "north while facing west: -pi/2")
check(math.abs(T.toLeg(50, 30, { x = 0, y = 0 }, { x = 100, y = 0 }) - 30) < 1e-9, "beside a leg")
check(math.abs(T.toLeg(-40, 30, { x = 0, y = 0 }, { x = 100, y = 0 }) - 50) < 1e-9, "before a leg's start")
print(("Arrow Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
