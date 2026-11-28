-- harness_divergence.lua
--
-- How a rate that differs from the reference is described.
--
-- This replaced T.Verdict, which returned green "on target", amber
-- "over" and red "under". Three things were wrong with that and they
-- compounded:
--
--   red said a rate below the field was harm, when red is reserved for
--   something that actually cost the player;
--
--   "on target" said the reference is a target, when it is fifteen
--   people's median and the addon's whole argument is that it is
--   evidence rather than an instruction;
--
--   and "under" is a verdict on the reader, where "less often" is a
--   description of the same fact.
--
-- The call site's own comment had already made half the case: casting
-- MORE than the field was flagged amber, it implied a mistake, and it
-- made people distrust the column.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-46s got %-22s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local T = M.mustLoad({ "Theme.lua" }).T
assert(type(T.Divergence) == "function", "Divergence is missing")
assert(T.Verdict == nil, "the graded version is still present")

local function word(mine, theirs)
    local _, w = T.Divergence(mine, theirs)
    return w
end
local function colour(mine, theirs)
    local c = T.Divergence(mine, theirs)
    return (c == T.muted) and "muted" or (c == T.text) and "bright" or "other"
end

print("nothing is described as right or wrong")
check("below the field", word(2.0, 4.0), "less often")
check("above the field", word(6.0, 4.0), "more often")
check("within noise", word(4.0, 4.0), "")
check("absent from the reference", word(3.0, 0), "not in the reference")

print("no verdict vocabulary survives")
for _, bad in ipairs({ "on target", "under", "over", "low", "bad", "wrong" }) do
    local hit = false
    for _, pair in ipairs({ {2, 4}, {6, 4}, {4, 4}, {3, 0} }) do
        if word(pair[1], pair[2]) == bad then hit = true end
    end
    check("never says '" .. bad .. "'", hit, false)
end

print("emphasis is brightness, not hue")
-- The colour was doing real work: finding the divergent rows in a list
-- of twenty. Contrast keeps that job without marking anything a
-- failure.
check("divergent rows are bright", colour(2.0, 4.0), "bright")
check("matching rows recede", colour(4.0, 4.0), "muted")
check("the 10% band is noise", colour(4.3, 4.0), "muted")
check("just outside it is not", colour(4.5, 4.0), "bright")

print("no danger colour is ever returned")
-- Red means something cost the player. A cast rate is not that.
for _, pair in ipairs({ {0, 4}, {2, 4}, {6, 4}, {4, 4}, {3, 0} }) do
    local c = T.Divergence(pair[1], pair[2])
    check(string.format("%.1f vs %.1f", pair[1], pair[2]),
          c == T.danger, false)
end

print(failed == 0 and "harness_divergence: all passed"
    or ("harness_divergence: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
