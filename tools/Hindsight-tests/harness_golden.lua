-- harness_golden.lua
--
-- Phase 1 of the roadmap: does the engine reach SENSIBLE CONCLUSIONS?
--
-- Every other harness asks whether a function computes what it was
-- written to compute. This one asks a different question, the one that
-- decides whether the product is any good: given a pull we can describe
-- in one sentence, does the engine say the thing a coach would say?
--
-- Each fixture is a scenario with a known correct answer. They are not
-- "golden" because the player is good. They are golden because we know
-- in advance what the engine should conclude, so a change to the model
-- can be judged rather than merely observed. That is the whole point of
-- building these BEFORE the statistics change: when V2 arrives, this
-- file is how we tell "better" from "different".
--
-- The reference is deliberately synthetic. Real parses would make the
-- expected answer a matter of opinion, and an assertion nobody can
-- defend is worse than no assertion.

local M = dofile("wowstub.lua")

local failed, pending = 0, 0
local function ok(msg) print("  ok   " .. msg) end
local function fail(msg)
    failed = failed + 1
    print("  FAIL " .. msg)
end
local function check(label, got, want)
    if got == want then ok(string.format("%-52s %s", label, tostring(got)))
    else fail(string.format("%-52s got %s, want %s",
        label, tostring(got), tostring(want))) end
end

-- A KNOWN GAP, recorded rather than asserted.
--
-- Some fixtures describe behaviour the engine does not have yet. Making
-- them hard failures would block every release until the phase that
-- fixes them, and deleting them would lose the definition of done. So
-- they report PENDING, and shout when they start passing - which is the
-- moment somebody should come back and promote them.
local function expect_later(label, got, want, phase)
    if got == want then
        print(string.format("  ==>  NOW PASSING, promote it: %s  (%s)",
            label, phase))
    else
        pending = pending + 1
        print(string.format("  ..   pending %-44s got %s, want %s  (%s)",
            label, tostring(got), tostring(want), phase))
    end
end

local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })

-- ------------------------------------------------------------------
-- The world these fixtures live in
-- ------------------------------------------------------------------
-- Five abilities, one reference opener, steady rates. Small enough to
-- reason about by hand, which is the only way an expected answer can be
-- defended.
local A, B, C, D, E = 100, 101, 102, 103, 104
local REF_OPENER = { A, B, C, D, E }
local REF_CPM = { ["100"] = 6.0, ["101"] = 4.0, ["102"] = 3.0,
                  ["103"] = 2.0, ["104"] = 1.0 }

local function scenario(opts)
    local prof = {
        spec = "Discipline",
        samples = opts.samples or 15,
        castSamples = opts.castSamples or 10,
        cpm = opts.cpm or REF_CPM,
        opener = opts.opener or REF_OPENER,
        openerAgree = opts.agree or { 9, 9, 9, 9, 9 },
    }
    NS.HeroProfile = function()
        return prof, "Priest:Discipline",
            { mode = opts.heroMode or "hero", name = "Voidweaver",
              samples = prof.samples }
    end
    NS.MyProfile = function() return prof, "Priest:Discipline" end

    local counts = {}
    for _, id in ipairs(opts.seq or {}) do
        counts[id] = (counts[id] or 0) + 1
    end
    HindsightCharDB.lastPull = {
        role = "DAMAGER", spec = "Discipline", specKey = "Priest:Discipline",
        counts = counts, seq = opts.seq or {}, events = #(opts.seq or {}),
        start = 0, stop = 300, duration = opts.duration or 300,
        label = opts.label, encounterID = opts.encounterID,
        kind = opts.kind,
    }
    return NS.RotationDiff()
end

-- How many opener positions the engine calls a real divergence. This is
-- the number a player reads as "things you did wrong in the opener".
local function divergences(out)
    local n = 0
    for _, o in ipairs(out and out.opener or {}) do
        -- `shifted` joined this list when Phase 3 landed: a row that
        -- matched a slot over BECAUSE of an insertion flagged elsewhere
        -- is not its own divergence. Without it, collapsing a run of
        -- off-by-ones into one event turned the rest of the run into
        -- false divergences - the precise thing fixture C exists to
        -- catch, and it did.
        if not o.weak and not o.same and not o.noCast and not o.near
            and not o.shifted then
            n = n + 1
        end
    end
    return n
end

local function rate_findings(out)
    return #((out and out.rates) or {})
end

-- ------------------------------------------------------------------
print("A. a player who matches the reference is told nothing is wrong")
-- The most important fixture in the file. An engine that cannot stay
-- quiet about a good pull will cry wolf on every pull, and no amount of
-- statistical sophistication rescues that.
do
    -- Matching means matching RATES. The first version of this fixture
    -- cast each ability once across five minutes and expected silence,
    -- which is 0.2/min against a reference of 6.0: the engine was right
    -- to complain and the fixture was wrong. An expected answer nobody
    -- checked is how a test suite starts lying.
    local seq = { A, B, C, D, E }        -- the opener, then the rates
    for _ = 1, 29 do seq[#seq + 1] = A end   -- 30 casts / 300s = 6.0
    for _ = 1, 19 do seq[#seq + 1] = B end   -- 20 -> 4.0
    for _ = 1, 14 do seq[#seq + 1] = C end   -- 15 -> 3.0
    for _ = 1, 9  do seq[#seq + 1] = D end   -- 10 -> 2.0
    for _ = 1, 4  do seq[#seq + 1] = E end   --  5 -> 1.0
    local out = scenario({ seq = seq })
    check("opener divergences", divergences(out), 0)
    check("cast-rate findings", rate_findings(out), 0)
end

print("B. one wrong opener cast is one finding")
do
    -- Position 3 replaced. Positions 4 and 5 are still correct.
    local out = scenario({ seq = { A, B, E, D, E } })
    check("opener divergences", divergences(out), 1)
end

print("C. an inserted filler does not cascade into false divergences")
do
    -- The player casts an extra ability at position 3 and then continues
    -- the reference opener, so every later position is shifted by one.
    --
    -- The roadmap assumed this produced a cascade of wrong answers. It
    -- does not. The engine's `near` rule already recognises a shifted
    -- cast and marks it OFF BY ONE rather than a divergence, so the
    -- player is told nothing false. Recorded here because the
    -- assumption was wrong in the SAFE direction and Phase 3 is
    -- therefore smaller than planned.
    local out = scenario({ seq = { A, B, E, C, D, E } })
    check("no false divergences", divergences(out), 0)
    local near = 0
    for _, o in ipairs(out and out.opener or {}) do
        if o.near then near = near + 1 end
    end
    check("shifted positions marked off-by-one", near > 0, true)
    -- Phase 3, landed 2026-09-13: named as ONE insertion instead of
    -- three separate off-by-ones. The run head carries shiftRun and
    -- shiftDir; the rest of the run carries `shifted` and is not a
    -- divergence.
    check("reported as a single insertion", near, 1)
    local head
    for _, o in ipairs(out and out.opener or {}) do
        if o.near then head = o end
    end
    check("the head names the run length", head and head.shiftRun, 3)
    check("and the direction", head and head.shiftDir, 1)
    local shifted = 0
    for _, o in ipairs(out and out.opener or {}) do
        if o.shifted then shifted = shifted + 1 end
    end
    check("the rest of the run is marked shifted", shifted, 2)
end

print("C2. two separate insertions stay two events")
do
    -- A run is only collapsed while the shift is the SAME. Two extra
    -- casts are two decisions and must not be folded into one, which is
    -- the way this optimisation would start lying.
    -- AND THIS IS WHERE THE PHASE 3 WORK ACTUALLY REMAINS.
    --
    -- After one insertion the player is a slot behind; after two they
    -- are TWO behind, and `near` only looks one either side. So the
    -- second insertion is a real divergence under the current engine -
    -- with or without the run collapse, which changed nothing here.
    --
    -- The collapse solves the reporting of ONE shift. Following a
    -- compounding shift needs true alignment, which is the open box:
    -- "sequence alignment with insertion and deletion handling".
    -- Recorded as pending rather than asserted, because asserting it
    -- would be asserting something that is not true.
    local out = scenario({ seq = { A, B, E, C, E, D, E } })
    local near = 0
    for _, o in ipairs(out and out.opener or {}) do
        if o.near then near = near + 1 end
    end
    -- Landed 2026-09-13. `near` is now computed against a RUNNING
    -- offset rather than plus-or-minus one, so a second insertion is
    -- found where the player actually is by then instead of being
    -- reported as a divergence for a cast they did make.
    check("two insertions, two events", near >= 2, true)
    check("still no false divergences", divergences(out), 0)
end

print("C3. a single off-by-one is not dressed up as a run")
do
    -- One shifted position and nothing after it. The head must NOT
    -- claim a run, or a one-slot slip reads as an inserted cast.
    local out = scenario({ seq = { A, B, E, C } })
    local head
    for _, o in ipairs(out and out.opener or {}) do
        if o.near then head = o end
    end
    check("no run length claimed", head and head.shiftRun, nil)
end

print("D. a thin reference carries its own sample size")
do
    -- The first version asserted `warnShort`, which is about the PULL
    -- being under three minutes, not about the reference being thin.
    -- Two different kinds of caution with similar names; the fixture
    -- was wrong, not the engine.
    --
    -- What matters is that the evidence count survives into the output,
    -- because every confidence label downstream is computed from it.
    local out = scenario({ seq = { A, B, C, D, E }, samples = 2,
                           castSamples = 2 })
    check("cast sample count travels", out and out.castSamples, 2)

    -- And a short pull is flagged separately, which is what warnShort
    -- actually means.
    local short = scenario({ seq = { A, B, C, D, E }, duration = 60 })
    check("a 60s pull is flagged as short",
        (short and short.warnShort) and true or false, true)
end

print("E. a reference whose hero tree is unknown is not scored")
do
    local out = scenario({ seq = { A, B, C, D, E }, heroMode = "unsegmented" })
    -- The addon's rule: an unidentified hero reference produces figures
    -- without a verdict. `scores` is where a verdict would live.
    local blended = out and out.scores and out.scores.blended
    check("blended, so not scored", blended and true or false, true)
end

print("F. a key is not compared against raid cast rates")
do
    -- The comparison needs BOTH sides to say what they are: the
    -- selected encounter's kind and the pull's kind. The first version
    -- set only the pull, so the engine had nothing to compare against
    -- and correctly stayed quiet.
    local prev = NS.SelectedEncounter
    NS.SelectedEncounter = function()
        return { id = "3492", name = "Ula'tek", kind = "raid" }
    end
    local out = scenario({ seq = { A, B, C, D, E }, kind = "key" })
    check("raid reference against a key is flagged",
        (out and out.warnEncounter) and true or false, true)

    -- And the same fight type is NOT flagged, or the warning would be
    -- background noise on every pull.
    local same = scenario({ seq = { A, B, C, D, E }, kind = "boss" })
    check("a raid pull on a raid reference is not flagged",
        (same and same.warnEncounter) and true or false, false)
    NS.SelectedEncounter = prev
end

print("G. an ability the reference itself disagrees on is not a finding")
do
    -- Every sampled parse used a different rate for E. A median of a
    -- population that does not agree is not a target, and reporting a
    -- deviation from it manufactures a finding out of variance.
    local out = scenario({
        seq = { A, B, C, D },              -- player never casts E
        agree = { 9, 9, 9, 9, 1 },         -- position 5 is not agreed
    })
    check("position 5 is not a divergence",
        (out and out.opener and out.opener[5]
            and out.opener[5].weak) and true or false, true)
end

print("H. a consistent real difference IS reported")
do
    -- The counterweight to every check above. An engine tuned only to
    -- avoid false positives is an engine that says nothing.
    local out = scenario({ seq = { A, A, A, A, A, A, A, A } })
    check("at least one finding", rate_findings(out) > 0
        or divergences(out) > 0, true)
end

print("")
if pending > 0 then
    print(string.format("%d pending: behaviour a later phase is meant to add",
        pending))
end
print(failed == 0 and "harness_golden: all passed"
    or ("harness_golden: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
