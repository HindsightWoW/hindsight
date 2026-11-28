-- Guarded calls must not truncate multiple returns.
--
-- In Lua, `local a, b = cond and f()` keeps exactly ONE value: `and`
-- adjusts its right operand to a single result, so every return past
-- the first silently becomes nil. `or` does the same. The code reads
-- like a nil-guard and behaves like a truncation.
--
-- This shipped in seven places. The visible symptom was /hind debug
-- printing "client hero tree: Oracle (subTree 20)" and the self test,
-- one line later in the same session, printing "hero tree resolves:
-- unnamed (20)" - two call sites of the SAME function disagreeing,
-- because one truncated the name away. The others were worse and
-- quieter: a hero-tree swap never invalidated the cached diff, the
-- talent export dropped its hero argument, and the flag warning about
-- an unmapped spec id could never fire.
--
-- This is a source check rather than a behavioural one. The pattern is
-- invisible at runtime - every truncated value is a legal nil - so the
-- only place to catch it is the text.

local fails = 0
local function check(name, cond, got)
    if cond then
        print("  ok    " .. name)
    else
        print(("  FAIL  %s%s"):format(name,
            got and ("\n          " .. tostring(got)) or ""))
        fails = fails + 1
    end
end

local FILES = {
    "Core.lua", "Rotation.lua", "UI.lua", "Encode.lua", "Demo.lua",
    "MM_Core.lua", "MM_Analysis.lua", "MM_Session.lua", "MM_Verdicts.lua",
    "Mitigation.lua", "Settings.lua", "Minimap.lua", "Theme.lua",
}

-- A multiple assignment whose right side is a guarded call:
--     local a, b = <anything> and f(...)
--     local a, b = <anything> and f(...) or g(...)
-- A single-target assignment is fine, which is why the comma matters.
-- Two patterns, because the assignment can wrap. A real instance of
-- this bug was written as
--     local _, mineSpells, otherSpells =
--         NS.SpecHeroSpells and NS.SpecHeroSpells()
-- and a per-line check saw only a bare `local a, b, c =` on one line
-- and a guarded call on the next, matching neither. The scan now joins
-- a continuation line before testing.
local BAD = "^%s*local%s+[%w_]+%s*,.*=.*%sand%s+[%w_.:]+%s*%("
-- a multiple assignment whose right-hand side is empty: the value is on
-- the following line, so the two must be tested together
local OPEN = "^%s*local%s+[%w_]+%s*,[%w_%s,]*=%s*$"

local hits = {}
for _, file in ipairs(FILES) do
    local fh = io.open("Hindsight/" .. file, "r")
    if fh then
        local n, pending, pendingLine, n2 = 0, nil, 0, nil
        for line in fh:lines() do
            n = n + 1
            -- strip trailing comment so a commented example cannot trip it
            local code = line:gsub("%-%-.*$", "")
            if pending then
                code, n2 = pending .. " " .. code:gsub("^%s+", ""), n
                n = pendingLine
                pending = nil
            elseif code:find(OPEN) then
                pending, pendingLine = code:gsub("%s+$", ""), n
            end
            if code:find(BAD) then
                hits[#hits + 1] = ("%s:%d  %s"):format(file, n,
                    (code:gsub("^%s+", "")))
            end
            if n2 then n = n2; n2 = nil end
        end
        fh:close()
    end
end

check("no guarded call truncates a multiple assignment",
    #hits == 0, table.concat(hits, "\n          "))

-- The pattern itself has to be right, or the check above passes by
-- being blind. Prove it matches the shipped form and spares the safe one.
local function matches(s) return (s:find(BAD)) ~= nil end
check("detector catches the shipped form",
    matches("    local sub, heroName = NS.CurrentHeroTree and NS.CurrentHeroTree()"))
check("detector catches the or-chained form",
    matches("    local prof, key = NS.HeroProfile and NS.HeroProfile() or NS.MyProfile()"))
check("detector catches a three-target assignment",
    matches("    local a, b, c = NS.Thing and NS.Thing()"))
check("detector spares a single-target guard",
    not matches("    local sel = NS.SelectedEncounter and NS.SelectedEncounter()"))
check("detector spares the corrected form",
    not matches("    if NS.CurrentHeroTree then sub, heroName = NS.CurrentHeroTree() end"))
check("detector spares a plain multiple assignment",
    not matches("    local prof, key, hero = NS.HeroProfile()"))
-- the wrapped form, joined as the scan joins it
check("detector catches a wrapped guarded call",
    matches("    local _, a, b = NS.X and NS.X()"))

if fails > 0 then
    print(("harness_truncation: %d FAILED"):format(fails))
    os.exit(1)
end
print("harness_truncation: all passed")
