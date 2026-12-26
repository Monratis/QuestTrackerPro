-- Calls that run the game's own UI from addon code. On Forever that taints it: the map's quest pins
-- (SetPassThroughButtons) and the gamepad (SetPreferredGamepadInteractTarget) get blocked and blamed on us.
local BANNED = {
    "OpenWorldMap%s*%(", "OpenWorldMap%s*,", "OpenQuestLog%s*%(", "ToggleQuestLog%s*%(", "ToggleWorldMap%s*%(",
    "OpenToQuestDetails%s*%(", "ShowUIPanel%s*[%(,]", "HideUIPanel%s*[%(,]", "StaticPopup_Show%s*%(",
    "StaticPopupDialogs[%.%[]", "EventRegistry:TriggerEvent",
    "PanAndZoomTo", "SetPanTarget", "SetZoomTarget", "InstantPanAndZoom", ":SetMapID%s*%(",
}
local passed, failed = 0, 0
for line in io.lines("QuestTrackerPro.toc") do
    local path = line:match("^%s*([^#%s].-%.lua)%s*$")
    if path then
        local f = assert(io.open((path:gsub("\\", "/")), "rb"))
        local n, clean = 0, true
        for code in (f:read("a") .. "\n"):gmatch("([^\n]*)\n") do
            n = n + 1
            code = code:gsub("%-%-.*", "")
            for _, pattern in ipairs(BANNED) do
                if code:find(pattern) then
                    clean = false
                    print(("FAIL: %s:%d taints the game's UI: %s"):format(path, n, pattern))
                end
            end
        end
        f:close()
        if clean then passed = passed + 1 else failed = failed + 1 end
    end
end
print(("No-taint Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 or passed == 0 then os.exit(1) end
