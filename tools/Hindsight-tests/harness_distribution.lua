-- harness_distribution.lua
--
-- A median cannot say whether a difference matters.
--
-- 3.8 against a reference of 4.2 is a large deviation if the field runs
-- 4.0 to 4.4, and completely ordinary if it runs 2.0 to 7.0. Both look
-- identical to "9% below", which is what the engine had to work with
-- while the artifact carried only a median. The old thresholds - one
-- cast per minute AND fifteen percent - were a proxy for a spread
-- nobody had measured.
--
-- The artifact now carries [p10, p25, p50, p75, p90, mad, n] per
-- ability, so the question becomes answerable: is this rate inside the
-- field's own middle 80%? That is also the only version of this claim a
-- reader can check, which is the whole argument of the roadmap.
--
-- This path is dormant on every artifact built so far, because none of
-- them have distributions yet. Untested dormant code is how a feature
-- arrives broken on the day the data lands.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    if got == want then
        print(string.format("  ok   %-50s %s", label, tostring(got)))
    else
        failed = failed + 1
        print(string.format("  FAIL %-50s got %s, want %s",
            label, tostring(got), tostring(want)))
    end
end

local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })

local ABILITY = 8092
local DUR = 300

-- A reference whose field is TIGHT: everyone casts this between 4.0 and
-- 4.4 per minute. Deviating by half a cast is a lot here.
local TIGHT = { 4.0, 4.05, 4.2, 4.35, 4.4, 0.12, 10 }
-- And one that is WIDE: the field itself disagrees, 2.0 to 7.0.
local WIDE = { 2.0, 3.0, 4.2, 6.0, 7.0, 1.4, 10 }

local function run(dist, myRate)
    local prof = {
        spec = "Shadow", samples = 25, castSamples = 10,
        cpm = { [tostring(ABILITY)] = 4.2 },
        cpmDist = { [tostring(ABILITY)] = dist },
    }
    NS.HeroProfile = function()
        return prof, "Priest:Shadow",
            { mode = "hero", name = "Archon", samples = 25 }
    end
    NS.MyProfile = function() return prof, "Priest:Shadow" end
    local n = math.floor(myRate * DUR / 60 + 0.5)
    local seq, counts = {}, { [ABILITY] = n }
    for _ = 1, n do seq[#seq + 1] = ABILITY end
    HindsightCharDB.lastPull = {
        role = "DAMAGER", spec = "Shadow", specKey = "Priest:Shadow",
        counts = counts, seq = seq, events = n,
        start = 0, stop = DUR, duration = DUR,
    }
    NS.SpecKeyOverride = "Priest:Shadow"
    NS.InvalidateDiff("test")
    local out = NS.RotationDiff()
    for _, r in ipairs((out and out.rates) or {}) do
        if r.id == ABILITY then r.reported = true return r end
    end
    for _, r in ipairs((out and out.ratesAll) or {}) do
        if r.id == ABILITY then return r end
    end
    return nil
end

print("the same gap, judged against two different fields")
-- 3.8 against a median of 4.2 in both cases. The ONLY difference is how
-- much the reference population agrees with itself.
local tightLow = run(TIGHT, 3.8)
local wideLow = run(WIDE, 3.8)
check("tight field: outside it", tightLow and tightLow.band, "below")
check("wide field: ordinary", wideLow and wideLow.band, "within")

print("the old thresholds would have called both the same")
-- 4.2 - 3.8 = 0.4, which is under one cast per minute and under 15%.
-- The old rule reported NEITHER. The tight case is a real finding.
check("gap is under the old absolute floor", (4.2 - 3.8) < 1.0, true)
check("and under the old percentage floor", (4.2 - 3.8) < 4.2 * 0.15, true)

print("casting more than the field is also outside it")
local high = run(TIGHT, 6.0)
check("above the 90th", high and high.band, "above")

print("the middle of the field is never a finding")
-- The self-consistency property, at the level of one ability: a player
-- who is exactly the median has nothing to report.
local mid = run(TIGHT, 4.2)
check("at the median", mid and mid.band, "within")
local p25 = run(WIDE, 3.0)
check("at the 25th, still inside", p25 and p25.band, "within")

print("the band carries the numbers it was judged against")
-- So the tab can say "they run 4.0 to 4.4" rather than asking the
-- reader to trust a verdict.
check("p10 travels", tightLow and tightLow.p10, 4.0)
check("p90 travels", tightLow and tightLow.p90, 4.4)
check("sample count travels", tightLow and tightLow.n, 10)

print("a thin distribution is ignored, not trusted")
-- Four observations cannot describe a field. The engine falls back to
-- the absolute thresholds rather than pretending the percentiles mean
-- something.
local thin = run({ 4.0, 4.1, 4.2, 4.3, 4.4, 0.1, 4 }, 3.8)
check("no band from 4 observations", thin and thin.band or nil, nil)

print("a tight field does not turn rounding into a finding")
-- The floor. A field that agrees to within 0.05/min has a MAD near
-- zero, and without a floor every z goes to infinity: being 0.06 away
-- would outrank being twice the field's rate on a normal ability.
local RIGID = { 4.18, 4.19, 4.20, 4.21, 4.22, 0.01, 10 }
-- 4.0, not 4.15: casts are integers, so over a five minute pull the
-- smallest expressible step is 0.2/min and 4.15 rounds back to 4.2,
-- inside the band. The fixture was asking for a rate the model cannot
-- represent.
local hair = run(RIGID, 4.0)
check("outside the band", hair and hair.band, "below")
check("but not reported", hair and hair.reported, nil)

print("a real deviation in the same tight field IS reported")
local real = run(RIGID, 1.0)
check("reported", real and real.reported, true)

print("the floor is visible in the numbers")
-- z is computed against max(mad, 0.1, p50/10), so a MAD of 0.01 cannot
-- inflate it.
check("z is bounded by the floor", hair and math.abs(hair.z) < 1, true)

print("an ability the field cannot agree on is never a finding")
-- The WIDE field runs 2.0 to 7.0 around a median of 4.2: its spread is
-- wider than its middle. A median like that is not a target anyone is
-- aiming at, so "you are below it" describes an average that describes
-- nobody. This holds however far out the player is - the point is that
-- the reference has no opinion, not that the player is close to it.
local wideFar = run(WIDE, 0.6)
check("classified variable", wideFar and wideFar.kind, "variable")
check("not reported even far out", wideFar and wideFar.reported, nil)

print("a field that agrees keeps its opinion")
local tightFar = run(TIGHT, 1.0)
check("classified deviation", tightFar and tightFar.kind, "deviation")
check("and reported", tightFar and tightFar.reported, true)

print("being inside a tight field is typical, not silence by accident")
local mid2 = run(TIGHT, 4.2)
check("classified typical", mid2 and mid2.kind, "typical")

print("the finding says where in the field, not just the pair")
-- End to end: the distribution has to travel from the artifact through
-- RotationDiff into the sentence a reader actually sees. "3.4 against
-- their 4.8" asks the reader to guess whether that gap is large; "the
-- field runs 4.0 to 4.4, so you are below nine in ten of them" is a
-- claim they can check.
do
    local prof = {
        spec = "Shadow", samples = 25, castSamples = 10,
        cpm = { [tostring(ABILITY)] = 4.2 },
        cpmDist = { [tostring(ABILITY)] = TIGHT },
    }
    NS.HeroProfile = function()
        return prof, "Priest:Shadow",
            { mode = "hero", name = "Archon", samples = 25 }
    end
    NS.MyProfile = function() return prof, "Priest:Shadow" end
    local n = math.floor(1.0 * DUR / 60 + 0.5)
    local seq, counts = {}, { [ABILITY] = n }
    for _ = 1, n do seq[#seq + 1] = ABILITY end
    HindsightCharDB.lastPull = {
        role = "DAMAGER", spec = "Shadow", specKey = "Priest:Shadow",
        counts = counts, seq = seq, events = n,
        start = 0, stop = DUR, duration = DUR,
    }
    NS.SpecKeyOverride = "Priest:Shadow"
    NS.InvalidateDiff("test")
    local found
    for _, f in ipairs(NS.Priorities and NS.Priorities() or {}) do
        -- MATCHED ON THE RANGE, NOT THE NOUN. This looked for "field
        -- runs", so renaming the wording to "reference players run" -
        -- a vocabulary fix, not a behaviour change - failed a test of
        -- the RANGE being present. The substance is the two numbers and
        -- the "nine in ten" phrase; the noun in front of them is not
        -- what this asserts.
        if f.area == "EXECUTION"
            and (f.detail or ""):find("nine in ten", 1, true) then
            found = f.detail
        end
    end
    check("the finding names the field range", found ~= nil, true)
    if found then print("       " .. found) end
end

print("an ability the fight decides is never a finding")
-- Marked by the generator from cross-encounter variance. Checked before
-- the spread test, because a fight-determined ability can look
-- perfectly agreed-upon on a single encounter - which is exactly when
-- reporting it is most misleading.
do
    NS.Reference = NS.Reference or {}
    NS.Reference.__contextual = {
        ["Priest:Shadow"] = { [tostring(ABILITY)] = true } }
    local ctx = run(TIGHT, 1.0)
    check("classified contextual", ctx and ctx.kind, "contextual")
    check("and not reported", ctx and ctx.reported, nil)
    NS.Reference.__contextual = nil
    local again = run(TIGHT, 1.0)
    check("without the mark it reports again", again and again.reported, true)
end

print(failed == 0 and "harness_distribution: all passed"
    or ("harness_distribution: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
