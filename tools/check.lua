-- Local build check for Quest Tracker Pro. Run from the repo root:
--   lua tools/check.lua          (everything)
--   lua tools/check.lua --fast   (no unit tests)
-- Exits with 1 when anything is wrong. Runs in the pre-commit hook (.githooks) and in CI.
--
-- 1. Every addon .lua file compiles.
-- 2. No Lua 5.3+ syntax (the game parses Lua 5.1: `//`, `&`, `|`, `~`, `<<`, `>>`, `goto` break the whole file).
-- 3. Every L.KEY used in the code exists in the enUS locale, and every translation has the same format
--    placeholders as enUS (a missing or extra %s is a format error in game).
-- 4. Every tests/test_*.lua passes.

local FAST = arg and arg[1] == "--fast"
local LUA = arg and arg[-1] or "lua"

local problems = 0
local function bad(msg)
    problems = problems + 1
    io.stderr:write("  ERROR: " .. msg .. "\n")
end

local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("a")
    f:close()
    return s
end

local function listFiles(pattern)
    local isWin = package.config:sub(1, 1) == "\\"
    local cmd = isWin and ('dir /b "' .. pattern:gsub("/", "\\") .. '" 2>nul') or ("ls -1 " .. pattern .. " 2>/dev/null")
    local out = {}
    local p = io.popen(cmd)
    if p then
        local dir = pattern:match("^(.*/)") or ""
        for line in p:lines() do
            line = line:gsub("\r$", "")
            if line ~= "" then
                if isWin then line = dir .. line end
                out[#out + 1] = line
            end
        end
        p:close()
    end
    table.sort(out)
    return out
end

-- The addon files: everything in the .toc that is a .lua file.
local addonFiles = {}
do
    local toc = readFile("QuestTrackerPro.toc")
    if not toc then
        io.stderr:write("Run from the repo root (QuestTrackerPro.toc not found).\n")
        os.exit(1)
    end
    for line in toc:gmatch("[^\r\n]+") do
        line = line:match("^%s*(.-)%s*$")
        if line:sub(1, 2) ~= "##" and line:lower():match("%.lua$") then
            addonFiles[#addonFiles + 1] = (line:gsub("\\", "/"))
        end
    end
end

-- The enUS locale file (its path in the .toc).
local LOCALES = "Locales.lua"
for _, path in ipairs(addonFiles) do
    if path:match("([^/]+)$") == "Locales.lua" then LOCALES = path end
end

---------------------------------------------------------------------------------------------------
-- 1. Compile
print("[1/4] Syntax")
local sources = {}
for _, path in ipairs(addonFiles) do
    local src = readFile(path)
    if not src then
        bad(path .. ": listed in the .toc but missing")
    else
        sources[path] = src
        local ok, err = load(src, "@" .. path)
        if not ok then bad(err) end
    end
end

-- Shared libraries (libs/) are byte-identical copies of the canonical file next to the repo (D:\ai\shared): never
-- edited here. Checked when the canonical file is there (not in CI).
for _, path in ipairs(addonFiles) do
    if path:match("^libs/") and sources[path] then
        local canonical = readFile("../shared/" .. path:match("([^/]+)$"))
        if canonical and canonical ~= sources[path] then
            bad(path .. ": differs from ../shared/" .. path:match("([^/]+)$") .. " (copy the shared file, never edit the copy)")
        end
    end
end

---------------------------------------------------------------------------------------------------
-- 2. Lua 5.1 compatibility: a small lexer that skips strings and comments, then looks at operators.
print("[2/4] Lua 5.1 syntax (no 5.3+ operators, no goto)")

local function longBracketEnd(src, i)
    -- src:sub(i) starts with "[" ; returns the end index of the long bracket or nil when it is not one
    local eq = src:match("^%[(=*)%[", i)
    if not eq then return nil end
    local close = "]" .. eq .. "]"
    local _, e = src:find(close, i + #eq + 2, true)
    return e or #src
end

local function scan51(path, src)
    local i, n, line = 1, #src, 1
    local function at() return path .. ":" .. line end
    while i <= n do
        local c = src:sub(i, i)
        if c == "\n" then
            line = line + 1
            i = i + 1
        elseif src:sub(i, i + 1) == "--" then
            local e = src:sub(i + 2, i + 2) == "[" and longBracketEnd(src, i + 2)
            if not e then e = (src:find("\n", i, true) or n + 1) - 1 end
            for _ in src:sub(i, e):gmatch("\n") do line = line + 1 end
            i = e + 1
        elseif c == "[" and longBracketEnd(src, i) then
            local e = longBracketEnd(src, i)
            for _ in src:sub(i, e):gmatch("\n") do line = line + 1 end
            i = e + 1
        elseif c == '"' or c == "'" then
            local j = i + 1
            while j <= n do
                local d = src:sub(j, j)
                if d == "\\" then
                    if src:sub(j + 1, j + 1) == "\n" then line = line + 1 end
                    j = j + 2
                elseif d == c or d == "\n" then
                    break
                else
                    j = j + 1
                end
            end
            i = j + 1
        elseif c:match("[%a_]") then
            local word = src:match("^[%w_]+", i)
            if word == "goto" then bad(at() .. ": 'goto' (not Lua 5.1)") end
            i = i + #word
        elseif c:match("%d") then
            i = i + #src:match("^[%w_%.]+", i)
        else
            local two = src:sub(i, i + 1)
            if two == "//" or two == "<<" or two == ">>" then
                bad(at() .. ": operator '" .. two .. "' (Lua 5.3+, use math.floor / bit.*)")
                i = i + 2
            elseif two == "~=" or two == "::" then
                if two == "::" then bad(at() .. ": label '::' (not Lua 5.1)") end
                i = i + 2
            elseif c == "&" or c == "|" or c == "~" then
                bad(at() .. ": operator '" .. c .. "' (Lua 5.3+, use bit.band / bit.bor / bit.bxor)")
                i = i + 1
            else
                i = i + 1
            end
        end
    end
end

for _, path in ipairs(addonFiles) do
    if sources[path] then scan51(path, sources[path]) end
end

-- Lua 5.1 (the game) allows at most 60 upvalues per function; luac 5.4 allows 255, so a function that grew past 60
-- compiles here and then fails to load in game. Read them from the luac listing (5.4 counts _ENV, 5.1 does not).
do
    local luacPath = LUA:gsub("lua$", "luac"):gsub("lua%.exe$", "luac.exe")
    local probe = luacPath ~= LUA and io.popen('"' .. luacPath .. '" -v 2>&1')
    local ver = probe and probe:read("a") or ""
    if probe then probe:close() end
    if not ver:find("Lua", 1, true) then
        print("  (luac not found next to lua: upvalue limit not checked)")
    else
        local tightest = {}
        for _, path in ipairs(addonFiles) do
            local cmd = '"' .. luacPath .. '" -l -l -p "' .. path .. '" 2>&1'
            if package.config:sub(1, 1) == "\\" then cmd = '"' .. cmd .. '"' end -- (cmd.exe strips one outer pair)
            local p = io.popen(cmd)
            if p then
                local where, count
                local function flush()
                    if where and count and count > 60 then
                        bad(("%s: function %s has %d upvalues (Lua 5.1 allows 60; the game fails to load the file)"):format(path, where, count))
                    end
                    where, count = nil, nil
                end
                -- Local variables: at most 200 alive at once in one function (the same in 5.1). One more and the
                -- whole file does not load in game: keep LOCALS_MARGIN free so a change never lands on the edge.
                local ivals, inLocals, fnPeak, fnPeakAt = nil, false, 0, nil
                local function flushLocals(fnName)
                    if ivals then
                        local ev = {}
                        for _, r in ipairs(ivals) do
                            ev[#ev + 1] = { r[1], 1 }
                            ev[#ev + 1] = { r[2], -1 }
                        end
                        table.sort(ev, function(x, y)
                            if x[1] ~= y[1] then return x[1] < y[1] end
                            return x[2] < y[2]
                        end)
                        local cur, peak = 0, 0
                        for _, e in ipairs(ev) do
                            cur = cur + e[2]
                            if cur > peak then peak = cur end
                        end
                        if peak > fnPeak then fnPeak, fnPeakAt = peak, fnName end
                    end
                    ivals, inLocals = nil, false
                end
                local lastFn
                for line in p:lines() do
                    local fn = line:match("^function <([^>]*)>") or line:match("^main <([^>]*)>")
                    if fn then
                        flushLocals(lastFn)
                        lastFn = fn
                    end
                    if line:match("^locals %(") then
                        ivals, inLocals = {}, true
                    elseif inLocals then
                        local s, e = line:match("^%s+%d+%s+.-%s+(%d+)%s+(%d+)%s*$")
                        if s then ivals[#ivals + 1] = { tonumber(s), tonumber(e) } else inLocals = false end
                    end
                    local n = line:match("^upvalues %((%d+)%)")
                    if n then
                        count = tonumber(n)
                        where = lastFn
                        -- the next lines list the names; _ENV is not an upvalue in 5.1
                    elseif where and line:match("^%s+%d+%s+_ENV%s") then
                        count = count - 1
                    elseif where and not line:match("^%s+%d+%s") then
                        flush()
                    end
                end
                flush()
                flushLocals(lastFn)
                p:close()
                local LOCALS_LIMIT, LOCALS_MARGIN = 200, 25
                if fnPeak > LOCALS_LIMIT - LOCALS_MARGIN then
                    bad(("%s: %d local variables alive at once in %s (the game allows %d; keep %d free: put new state in a do ... end block or a table field)")
                        :format(path, fnPeak, tostring(fnPeakAt), LOCALS_LIMIT, LOCALS_MARGIN))
                end
                tightest[#tightest + 1] = { path = path, n = fnPeak }
            end
        end
        table.sort(tightest, function(x, y) return x.n > y.n end)
        local top = {}
        for i = 1, math.min(3, #tightest) do top[i] = ("%s %d"):format(tightest[i].path, tightest[i].n) end
        print("  local variables (most alive at once, limit 200): " .. table.concat(top, ", "))
    end
end

---------------------------------------------------------------------------------------------------
-- 3. Locale keys and format placeholders
print("[3/4] Locale keys and format placeholders")

local function loadLocale(locale)
    local ns = {}
    local env = setmetatable({ GetLocale = function() return locale end }, { __index = _G })
    local chunk, err = load(sources[LOCALES] or "", "@" .. LOCALES, "t", env)
    if not chunk then return nil, err end
    local ok, e = pcall(chunk, "QuestTrackerPro", ns)
    if not ok then return nil, e end
    return ns.L
end

-- "%d of %2$s" -> { [1] = "d", [2] = "s" }, plus the count of plain (non-positional) placeholders.
local function placeholders(s)
    local list, nextPos = {}, 1
    local i = 1
    while true do
        local p = s:find("%", i, true)
        if not p then break end
        if s:sub(p + 1, p + 1) == "%" then
            i = p + 2
        else
            local _, conv, e = s:match("^(%d*)%$?[-+ #0]*%d*%.?%d*([%a])()", p + 1)
            local explicit = s:match("^(%d+)%$", p + 1)
            if not conv then
                -- a literal "%" in plain text ("Drop rates (%)"), not a placeholder
                i = p + 1
            else
                local idx
                if explicit then idx = tonumber(explicit) else idx = nextPos; nextPos = nextPos + 1 end
                if list[idx] and list[idx] ~= conv then
                    return nil, "argument " .. idx .. " used as %" .. list[idx] .. " and %" .. conv
                end
                list[idx] = conv
                i = e
            end
        end
    end
    return list
end

local function sameArgs(a, b)
    -- %d and %i are the same; numbers formatted with %s are fine, so only the count and number types matter
    local function norm(c)
        if c == "i" or c == "d" then return "d" end
        if c == "s" then return "s" end
        return "n"
    end
    local n = 0
    for k in pairs(a) do n = math.max(n, k) end
    for k in pairs(b) do n = math.max(n, k) end
    for k = 1, n do
        local x, y = a[k], b[k]
        if (x == nil) ~= (y == nil) then return false end
        if x and norm(x) ~= norm(y) and not (norm(y) == "s") then return false end
    end
    return true
end

local en, err = loadLocale("enUS")
if not en then
    bad("Locales.lua does not load: " .. tostring(err))
else
    for key, text in pairs(en) do
        if type(text) == "string" and text:find("%", 1, true) then
            local _, perr = placeholders(text)
            if perr then bad("enUS " .. key .. ": " .. perr) end
        end
    end
    -- Keys used in the code
    for _, path in ipairs(addonFiles) do
        if path ~= LOCALES and sources[path] then
            local ln = 0
            for lineText in (sources[path] .. "\n"):gmatch("([^\n]*)\n") do
                ln = ln + 1
                local code = lineText:gsub("%-%-.*$", "")
                for key in code:gmatch("%f[%w_]L%.([%a_][%w_]*)") do
                    if en[key] == nil then bad(path .. ":" .. ln .. ": L." .. key .. " is not in the enUS locale") end
                end
            end
        end
    end
    -- Translations
    local locales = {}
    for name in (sources[LOCALES] or ""):gmatch("\n    (%a%a%u%u) = {") do locales[#locales + 1] = name end
    for _, locale in ipairs(locales) do
        if locale ~= "enUS" then
            local tr, lerr = loadLocale(locale)
            if not tr then
                bad("Locales.lua (" .. locale .. ") does not load: " .. tostring(lerr))
            else
                for key, text in pairs(tr) do
                    local base = en[key]
                    if base == nil then
                        bad(locale .. " " .. key .. ": not in enUS")
                    elseif type(text) == "string" and type(base) == "string" and text ~= base then
                        local a = placeholders(base)
                        local b, perr = placeholders(text)
                        if perr then
                            bad(locale .. " " .. key .. ": " .. perr)
                        elseif a and not sameArgs(a, b) then
                            bad(locale .. " " .. key .. ": placeholders differ from enUS (" .. base .. "  vs  " .. text .. ")")
                        end
                    end
                end
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- 4. Unit tests
if FAST then
    print("[4/4] Unit tests skipped (--fast)")
else
    print("[4/4] Unit tests")
    local tests = listFiles("tests/test_*.lua")
    if #tests == 0 then bad("no tests found in tests/") end
    for _, t in ipairs(tests) do
        local cmd = '"' .. LUA .. '" "' .. t .. '" 2>&1'
        -- cmd.exe strips the outer quotes of a command that starts with one
        if package.config:sub(1, 1) == "\\" then cmd = '"' .. cmd .. '"' end
        local p = io.popen(cmd)
        local out = p:read("a")
        local ok, _, code = p:close()
        local summary = out:match("([^\n]*[Tt]ests finished[^\n]*)") or "(no summary)"
        if ok and code == 0 and out:find("finished", 1, true) then
            print("  " .. t .. ": " .. summary)
        else
            bad(t .. " failed:\n" .. out)
        end
    end
end

if problems > 0 then
    io.stderr:write(("\nCHECK FAILED: %d problem(s).\n"):format(problems))
    os.exit(1)
end
print("\nAll checks passed.")
