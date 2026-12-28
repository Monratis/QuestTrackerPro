-- The right answer to an NPC's lore question is marked, and nothing else is.
-- Run with: lua.exe tests/test_gossip_answers.lua
local passed, failed = 0, 0
local function check(cond, msg)
    if cond then passed = passed + 1 else failed = failed + 1; io.stderr:write("FAIL: " .. msg .. "\n") end
end

local npc, question, handler = "Parqual Fintallas", "Which creature became the Lich King?", nil

local function texture()
    return setmetatable({}, { __index = function() return function() end end })
end

local function newFrame()
    local f = { shown = true }
    f.SetAllPoints, f.RegisterEvent = function() end, function() end
    f.SetScript = function(_, _, fn) handler = fn end
    f.SetShown = function(self, on) self.shown = on end
    f.CreateTexture = texture
    return f
end

local marked = {}
local function row(text)
    local r = { text = text }
    r.GetText = function(self) return self.text end
    return r
end

local rows = { row("Gul'dan is my answer."), row("Ner'zhul is my answer.") }
local box = { GetFrames = function() return rows end, Update = function() end }
local env = setmetatable({
    GossipFrame = { GreetingPanel = { ScrollBox = box } },
    UnitName = function() return npc end,
    C_GossipInfo = { GetText = function() return question end },
    C_Timer = { After = function(_, f) f() end },
    CreateFrame = function(_, _, parent)
        local f = newFrame()
        if parent then marked[parent] = f end
        return f
    end,
    hooksecurefunc = function(t, name, fn)
        local old = t[name]
        t[name] = function(...) old(...); fn(...) end
    end,
}, { __index = _G })
assert(loadfile("Quests/Answers.lua", "t", env))("QuestTrackerPro", {})

local function shown(r) return marked[r] ~= nil and marked[r].shown end

handler()
check(shown(rows[2]) and not shown(rows[1]), "only the right answer is marked")

rows[2].text = "Goodbye."
box:Update()
check(not shown(rows[2]), "a reused row loses the mark")

rows[2].text, question = "Ner'zhul is my answer.", "Who led the Horde through the Dark Portal?"
handler()
check(not shown(rows[2]), "another question of the same NPC is not guessed")

npc, question = "Braug Dimspirit", nil
rows[1].text = "Neltharion is my answer."
handler()
check(shown(rows[1]) and not shown(rows[2]), "Braug's answer is marked")

npc = "Innkeeper Norman"
handler()
check(not shown(rows[1]), "other NPCs: nothing marked")

print(("Gossip Answers Tests finished: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
