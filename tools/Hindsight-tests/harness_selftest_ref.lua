-- harness_selftest_ref.lua
--
-- THE SELF TEST ASKS THE SAME QUESTION THE COMPARISON ANSWERS (2026-09-29).
--
-- A Flameshaper Preservation self test failed "reference contains only
-- this spec's abilities: 1 unexplained, Twin Flame at 18.9/min". Twin
-- Flame 1265991 is a proc, not a button. The comparison excludes a
-- reference id the client cannot cast when the recorded pull shows zero
-- casts of it - so no Twin Flame row ever reached the screen. The self
-- test asked ReferenceCasts without the pull, where only the "over 20 a
-- minute" rule applies, and 18.9 slipped under it. Same inputs now.

local M = dofile("wowstub.lua")
local fails = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        fails = fails + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

local TWIN, EB = 1265991, 355913
M.set("IsPlayerSpell", function(id) return id == EB end)
M.set("IsSpellKnown", function(id) return id == EB end)
M.set("IsSpellKnownOrOverridesKnown", function(id) return id == EB end)
local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })

check("the check is a function the self test calls",
    type(NS.UnexplainedRefAbilities) == "function"
    and type(NS.RefCheckVerdict) == "function")
if type(NS.RefCheckVerdict) == "function" then
    -- The comparison files a proc the client cannot cast (and the pull
    -- never cast) as FOREIGN: shown, never scored. One or two of those is
    -- a proc or an untaken talent; a reference built from the wrong spec
    -- brings many. The count separates them - a share would not: Twin
    -- Flame alone is near a quarter of a Preservation reference's casts.
    check("none unexplained: clean", NS.RefCheckVerdict(0) == "clean")
    check("one (Twin Flame): shown, not scored - not a FAIL",
        NS.RefCheckVerdict(1) == "minor", NS.RefCheckVerdict(1))
    check("two: still minor", NS.RefCheckVerdict(2) == "minor")
    check("three or more: a wrong reference - FAIL",
        NS.RefCheckVerdict(3) == "serious", NS.RefCheckVerdict(3))
    local prof = { cpm = { [tostring(TWIN)] = 18.9, [tostring(EB)] = 10.7 } }
    local pull = { counts = { [EB] = 45 }, duration = 263, kind = "boss" }
    local _, n, big = NS.UnexplainedRefAbilities(prof, pull, {})
    check("Twin Flame is the one found", n == 1 and big and big[1] == TWIN)
    local cast = { counts = { [EB] = 45, [TWIN] = 80 }, duration = 263 }
    _, n = NS.UnexplainedRefAbilities(prof, cast, {})
    check("an id the player did cast is explained by the cast", n == 0, n)
end

print(fails == 0 and "harness_selftest_ref: all passed"
    or ("harness_selftest_ref: " .. fails .. " FAILED"))
os.exit(fails == 0 and 0 or 1)
