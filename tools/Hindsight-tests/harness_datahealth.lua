-- harness_datahealth.lua
--
-- The Settings screen reports what the artifact can DRIVE.
--
-- 1.8.0 shipped carrying the 1.0 artifact. The checksum verified, the
-- hero contract held, 33 harnesses passed, and every analytical feature
-- added since 1.4.0 was silently dormant - no distributions, no band
-- rule, no fight-determined marks. Nothing in the client said so, and
-- finding it needed a tool written afterwards. This screen exists so
-- the answer is on screen at /reload.
--
-- ITS OWN FILE, deliberately. These checks first lived at the end of
-- harness_blend, where they passed even when the fixture was stripped
-- of distributions - something in that file's accumulated state made
-- the result not depend on the input. An assertion that passes for a
-- reason you cannot explain is not evidence, whichever way it reports.
-- A fresh process with one fixture is cheaper than understanding the
-- interference.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-46s got %-10s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local function health(prof, contextual)
    -- A FRESH NS EVERY TIME. DataHealth caches against the reference
    -- table identity, so reusing one NS across fixtures would test the
    -- cache rather than the count - which is exactly how the first
    -- version of these checks fooled itself.
    local NS = M.mustLoad({ "Core.lua" })
    NS.ReferenceMeta = { season = "season-mn-2", generated = "2026-09-12",
        traitBuild = "12.1.0.69497", sha256 = "afadd3cf65f857c4bf12" }
    NS.Reference = {
        __byEncounter = { ["3497"] = { __name = "X",
            ["Priest:Shadow"] = prof,
            ["Mage:Frost"] = { samples = 25 } } },
        __contextual = contextual,
    }
    return NS.DataHealth()
end

local FULL = { samples = 25, heroes = { {}, {} }, cpmDist = {} }
local NODIST = { samples = 25, heroes = { {}, {} } }

print("the population is counted, and __name is not a profile")
local h = health(FULL, { ["Priest:Shadow"] = {} })
check("profiles", h.profiles, 2)
check("encounters", h.encounters, 1)
check("segmented profiles", h.segmented, 1)
check("hero buckets", h.buckets, 2)
check("profiles with distributions", h.withDist, 1)
check("checksum is twelve characters", #h.checksum, 12)

print("DRIVES is the line that matters")
check("distributions and marks reads 1.8.0", h.drives, "1.8.0")

print("and it drops when the artifact cannot run the engine")
-- THE FAILURE OF THIS MONTH. An artifact with no distributions is not
-- damaged - it is the state the addon tolerates, and it falls back
-- quietly by design. That is right in a fight and invisible in a
-- release, which is why it has to be said here.
local h2 = health(NODIST, { ["Priest:Shadow"] = {} })
check("no distributions", h2.withDist, 0)
check("drives drops to 1.4.x", h2.drives, "1.4.x")

print("marks without distributions is still 1.4.x")
-- Both are required for 1.8.0; either alone is not.
local h3 = health(NODIST, {})
check("no marks either", h3.ctxSpecs, 0)
check("still 1.4.x", h3.drives, "1.4.x")

print("distributions without marks stops at 1.7.1")
local h4 = health(FULL, {})
check("distributions present", h4.withDist, 1)
check("but no marks", h4.ctxSpecs, 0)
check("so 1.7.1", h4.drives, "1.7.1")

print(failed == 0 and "harness_datahealth: all passed"
    or ("harness_datahealth: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
