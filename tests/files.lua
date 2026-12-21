-- Addon files for the tests, found by their bare name ("Route.lua") through QuestTrackerPro.toc, so a test does
-- not depend on the folder a file sits in. "QuestTracker.lua" is the tracker: every Tracker/ file in .toc order,
-- run as one chunk with the same arguments (the files once were one QuestTracker.lua).
--
--   local addonfile = dofile(ROOT .. "/tests/files.lua")(ROOT)
--   local chunk, err = addonfile("Route.lua")         -- like loadfile; mode and env are passed on
return function(root)
    if root == nil or root == "" then root = "." end
    local byName, tracker = {}, {}
    for line in io.lines(root .. "/QuestTrackerPro.toc") do
        line = line:gsub("\r$", ""):match("^%s*(.-)%s*$")
        if line ~= "" and line:sub(1, 2) ~= "##" then
            local path = line:gsub("\\", "/")
            byName[path:match("([^/]+)$")] = path
            byName[path] = path
            if path:match("^Tracker/") then tracker[#tracker + 1] = path end
        end
    end

    local function load1(path, mode, env)
        if env ~= nil then return loadfile(root .. "/" .. path, mode or "bt", env) end
        return loadfile(root .. "/" .. path, mode)
    end

    return function(name, mode, env)
        if name == "QuestTracker.lua" then
            local chunks = {}
            for i, path in ipairs(tracker) do
                local chunk, err = load1(path, mode, env)
                if not chunk then return nil, err end
                chunks[i] = chunk
            end
            return function(...)
                for _, chunk in ipairs(chunks) do chunk(...) end
            end
        end
        -- Core/Conflicts.lua needs Monra - Libraries, which the game loads first
        if name == "Conflicts.lua" and env == nil and not _G.MonraConflicts then
            assert(loadfile(root .. "/../MonraLibraries/Libs/MonraConflicts.lua"))()
        end
        local path = byName[name]
        if not path then return nil, name .. ": not in QuestTrackerPro.toc" end
        return load1(path, mode, env)
    end
end
