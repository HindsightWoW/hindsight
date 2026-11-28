-- "not in the reference" was saying two different things.
--
-- THE DEFECT. The reference cpm table drops any ability whose median is
-- under 0.5/min. That filter was written to keep one-off utility casts
-- out of a RATE comparison and it does exactly that. The consequence is
-- structural: a three-minute cooldown on a five-minute fight sits at
-- 0.2 to 0.4/min, so it can never appear in a per-minute table at any
-- floor value. Across the shipped artifact, 444 of 578 profiles have at
-- least one ability in the opener with no cpm entry.
--
-- The addon then told the player "not in the reference for this fight",
-- which is false for every one of them: the opener is standing proof
-- the reference pressed it. A live report showed Vampiric Touch that
-- way on a Shadow Priest.
--
-- THE FIX NEEDS NO NEW DATA. The opener is already in the artifact, so
-- the two cases can be told apart today - before any regeneration.
--
-- WHAT THIS DOES NOT COVER, on purpose. A player-only row is only built
-- when the player's own rate clears 1/min, so this only ever shows for
-- an ability the PLAYER presses normally while the field's median falls
-- under 0.5 - maintenance DoTs and the like. A true once-per-fight
-- cooldown never produced a row on either side, so it was never
-- displaying the wrong sentence. The fix is narrower than the 444
-- profiles suggest, and this note exists so nobody reads that number as
-- the user-visible count.
--
-- Run: lua5.1 harness_refrare.lua

local M = dofile("wowstub.lua")
local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })

local fails = 0
local function check(label, got, want)
    local okk = (got == want)
    io.write(string.format("  %s %-48s got=%s\n",
        okk and "ok  " or "FAIL", label, tostring(got)))
    if not okk then fails = fails + 1 end
end

-- cpm knows only 100. The opener also holds 200, which is proof the
-- reference cast it while its rate stayed under the floor. 300 is in
-- neither, so it is genuinely unseen. The player presses all three
-- above 1/min so that all three produce a row.
local function profile(opener)
    return { cpm = { [100] = 5.0 }, opener = opener,
             openerAgree = { 18, 9, 14, 7 },
             samples = 20, castSamples = 20, openerSamples = 20 }
end
local function drive(opener, counts)
    NS.HeroProfile = function() return profile(opener), "key", "hero" end
    NS.SelectedPull = function()
        return { counts = counts, duration = 600, casts = {} }
    end
    local out, why = NS.RotationDiff()
    assert(out, "RotationDiff refused: " .. tostring(why))
    local by = {}
    for _, r in ipairs(out.ratesAll or out.rates or {}) do by[r.id] = r end
    return by
end

io.write("an ability in the opener is not an ability nobody casts\n")
local by = drive({ 100, 200, 100, 200 },
                 { [100] = 50, [200] = 20, [300] = 20 })
check("100 is compared, so carries no flag", by[100] and by[100].noRef, nil)
check("200 has no cpm entry", by[200] and by[200].noRef, true)
check("200 is marked rare, because the opener has it",
    by[200] and by[200].refRare, true)
check("300 has no cpm entry", by[300] and by[300].noRef, true)
check("300 is NOT marked rare, being in neither table",
    by[300] and by[300].refRare, nil)

io.write("an empty opener cannot rescue anything\n")
-- An encounter built without --casts has no opener. Every unmatched
-- ability must fall back to the stricter sentence rather than claiming
-- the reference cast it.
by = drive({}, { [100] = 50, [200] = 20, [300] = 20 })
check("200 unmatched with no opener to check", by[200] and by[200].noRef, true)
check("200 not marked rare", by[200] and by[200].refRare, nil)
check("300 not marked rare", by[300] and by[300].refRare, nil)

io.write("nil is not an identity\n")
-- Canon returns nil for an id it has no relation for, and nil == nil is
-- true in Lua. Comparing canons directly matched ANY unrecognised
-- opener id against ANY unrecognised id of the player's, which on a new
-- patch is most of them. 300 is absent from this opener; a nil-equals-
-- nil match would mark it rare anyway.
by = drive({ 999001, 999002 }, { [100] = 50, [300] = 20 })
check("an unknown opener id does not match an unknown cast",
    by[300] and by[300].refRare, nil)

io.write("a share of the field, not a head count\n")
-- The weak rule was `agree < 2`, so at twenty samples it stood down
-- only the positions exactly one player reached and scored two-of-twenty
-- as a reference. Measured across the artifact, per-position agreement
-- has a median of 0.20 and 84% of positions sit below half: openers
-- diverge in ORDER far more than in content, so an absolute cutoff reads
-- noise as consensus. 15% is where agreement stops being separable from
-- landing at random.
local function weakAt(agree, samples)
    NS.HeroProfile = function()
        return { cpm = { [100] = 5.0 }, opener = { 100, 200 },
                 openerAgree = { samples, agree },
                 samples = samples, castSamples = samples,
                 openerSamples = samples }, "key", "hero"
    end
    NS.SelectedPull = function()
        return { counts = { [100] = 50, [200] = 50 }, duration = 600,
                 casts = {} }
    end
    local out = assert(NS.RotationDiff())
    return out.opener and out.opener[2] and out.opener[2].weak or false
end
check("1 of 20 stands down (below the absolute floor)", weakAt(1, 20), true)
check("2 of 20 stands down (10%, was scored before)", weakAt(2, 20), true)
-- 3 of 20 is EXACTLY 15%. The rule is "fewer than 15% stands down", so
-- this is the first scored row - and it is the case that made the
-- threshold integer arithmetic, because as a float ratio the comparison
-- was between two inexact doubles and could have landed either way.
check("3 of 20 is scored (exactly 15%, the boundary)", weakAt(3, 20), false)
check("2 of 15 stands down (13%, boundary on another sample count)",
    weakAt(2, 15), true)
check("4 of 20 is scored (20%, the measured median)", weakAt(4, 20), false)
check("20 of 20 is scored", weakAt(20, 20), false)
-- Small-sample profiles exist in the artifact (2 to 7 logs). A share is
-- too coarse there on its own, so the absolute floor stays underneath.
check("1 of 2 stands down on a 2-log profile", weakAt(1, 2), true)

io.write("brightness comes from the field, not a flat ten percent\n")
-- T.Divergence used a hardcoded plus-or-minus-10%, which treats every
-- ability as equally variable. 3.8 against 4.2 is way out if the field
-- runs 4.0 to 4.4 and ordinary if it runs 2.0 to 7.0; a ratio cannot
-- tell those apart. Where a distribution exists the band decides.
local T = NS.T
local function word(mine, theirs, band)
    local _, w = T.Divergence(mine, theirs, band)
    return w
end
check("inside the field's band is not a finding",
    word(3.8, 4.2, "within"), "")
check("below the band reads low", word(3.8, 4.2, "below"), "less often")
check("above the band reads high", word(4.6, 4.2, "above"), "more often")
-- Same two numbers, opposite verdicts, decided by the population.
-- This is the whole point of the change.
check("a 10% gap inside a wide field says nothing",
    word(3.8, 4.2, "within"), "")
check("the same 10% gap outside a tight field speaks",
    word(3.8, 4.2, "below"), "less often")
-- No distribution: the ratio is still the fallback, unchanged.
check("no band falls back to the ratio (within 10%)",
    word(4.0, 4.2, nil), "")
check("no band falls back to the ratio (outside 10%)",
    word(6.0, 4.2, nil), "more often")
check("no reference is still its own message",
    word(1.0, 0, nil), "not in the reference")

-- THE REFERENCE COLUMN MUST AGREE WITH THE SENTENCE BESIDE IT.
--
-- Both cases wrote "not matched" into the REFERENCE column, and then
-- the cell alongside said "cast by the reference, too rarely to compare
-- rates". One row claimed the field never cast the ability and, four
-- inches later, that it did. Vampiric Touch read exactly that way on a
-- live screen.
--
-- refRare means the field DOES cast it, below the rate table's 0.5/min
-- floor. "Not matched" is only true of the other case.
do
    local raw = io.open("Hindsight/UI_Execution.lua"):read("*a")
    local lines = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        lines[#lines + 1] = cut and line:sub(1, cut - 1) or line
    end
    local code = table.concat(lines, "\n")
    check("the two cases get different words",
        code:find('rr.refRare and "rarely cast" or "not matched"', 1, true)
            ~= nil, true)
end

io.write(fails == 0 and "harness_refrare: all passed\n"
    or ("harness_refrare: " .. fails .. " FAILED\n"))
os.exit(fails == 0 and 0 or 1)
