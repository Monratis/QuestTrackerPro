-- With a controller (Monra - Libraries' MonraGamepad) a window the player opens is walked with the D-pad.
local ns = {}
local queue, seen = {}, {}
_G.C_Timer = { After = function(_, fn) queue[#queue + 1] = fn end }
_G.CreateFrame = function()
    return setmetatable({}, { __index = function() return function() end end })
end
_G.MonraGamepad = {
    CreatePromptBar = function(_, prompts) return { prompts = prompts } end,
    AttachNav = function(frame, opts)
        seen[#seen + 1] = { frame = frame, opts = opts }
        return {}
    end,
}

local source = io.open("Core/Core.lua", "rb"):read("*a"):gsub("\r\n", "\n")
-- only the helper: the rest of Core.lua wants the whole game
local body = assert(source:match("\nfunction ns%.PadWindow.-\nend\n"), "ns.PadWindow not found")
assert(load("local ns = ...\n" .. body))(ns)

local window = { CloseButton = {} }
ns.PadWindow(window, { onTab = function() end })
ns.PadWindow(window)
assert(#seen == 0, "attached only once the window is built")
for _, fn in ipairs(queue) do fn() end
assert(#seen == 1, "attached once")
assert(seen[1].opts.auto, "walked by the D-pad")
assert(window.CloseButton.padSkip, "B closes, the D-pad does not stop on the X")
assert(#seen[1].opts.promptBar.prompts == 5, "the tab hint is shown")
print("Controller Tests finished: 5 passed, 0 failed")
