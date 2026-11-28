-- harness_openerbuff.lua
--
-- A class buff is not an opening cast.
--
-- A live screen read "Your first cast differs: the field opens with
-- Mind Blast, you opened with Power Word: Fortitude", and then scored
-- the whole opener against a sequence shifted by one position. Fortitude
-- is an hour-long raid buff. Casting it in the ten seconds before a pull
-- is correct play and has nothing to do with a rotation - so OPENER
-- "6 of 9" and its "Low alignment" verdict were partly an artefact of
-- counting a buff as a cast.

local M = dofile("wowstub.lua")
local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-46s got %-8s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

print("the buffs are recognised")
check("Power Word: Fortitude", NS.IsRaidBuff(21562), true)
check("Arcane Intellect", NS.IsRaidBuff(1459), true)
check("Battle Shout", NS.IsRaidBuff(6673), true)
check("Mark of the Wild", NS.IsRaidBuff(1126), true)

print("and nothing else is")
-- The list must stay a list. A heuristic that also caught rotational
-- casts would silently shorten openers, which is worse than the bug.
check("Mind Blast is not a buff", NS.IsRaidBuff(8092), false)
check("Shadow Word: Pain is not", NS.IsRaidBuff(589), false)
check("Power Infusion is not", NS.IsRaidBuff(10060), false)
check("nil is not", NS.IsRaidBuff(nil), false)

print("it is a separate claim from Rotational")
-- Rotational also governs the cast-rate table, where these are real
-- castable player spells and the general rule should keep saying so.
-- This is the narrower claim, applied only where openers are built.
do
    local raw = io.open("Hindsight/Rotation.lua"):read("*a")
    local lines = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        lines[#lines + 1] = cut and line:sub(1, cut - 1) or line
    end
    local code = table.concat(lines, "\n")

    -- Scoped to the function BODY. A first version matched
    -- "Rotational(id) .- IsRaidBuff" across the whole file, and `.-`
    -- spans newlines in Lua patterns, so it found the opener filter
    -- 400 lines later and reported a fault that was not there.
    local a = code:find("local function Rotational(id)", 1, true)
    local b = a and code:find("\nend", a, true)
    local body = (a and b) and code:sub(a, b) or nil
    check("the function was located", body ~= nil, true)
    check("Rotational does not consult the list",
        body ~= nil and body:find("IsRaidBuff", 1, true) == nil, true)
    check("the opener filter does",
        code:find("Rotational(c) and not NS.IsRaidBuff(c)", 1, true) ~= nil,
        true)
    -- BOTH SIDES. Dropping only from the player's sequence would shift
    -- every position and turn one pre-pull buff into an opener that
    -- "differs" the whole way down - the exact failure being fixed.
    local n = 0
    for _ in code:gmatch("if OpenerCast%(c%) then") do n = n + 1 end
    check("reference and player are filtered alike", n, 2)
end

print(failed == 0 and "harness_openerbuff: all passed"
    or ("harness_openerbuff: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
