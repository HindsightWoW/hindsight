-- harness_heropopulation.lua
--
-- A REFERENCE WHOSE WHOLE FIELD PLAYS YOUR TREE IS YOUR TREE'S REFERENCE.
--
-- The generator emits hero buckets only when the field is split. When
-- every sampled parse plays one tree it emits no buckets at all, and
-- records the fact in heroPopulation - counted from each parse's own
-- talent entries against client trait data, not inferred.
--
-- HeroProfile read "no buckets" as "could not split" and returned
-- mode = "unsegmented", which the UI renders as "it mixes <tree> with the
-- other tree ... not scored". Live: Ula'tek, Preservation, 25 of 25
-- Flameshaper, told a Flameshaper the reference mixed both trees.
-- In the 2026-09-14 artifact that shape is 367 of 680 profiles.
--
-- Rules pinned here:
--   all of the field on your tree, n >= HERO_MIN_SAMPLES  -> hero
--   all of the field on your tree, n <  HERO_MIN_SAMPLES  -> thin
--   all of the field on the OTHER tree                    -> unchanged
--   any mix, however lopsided                             -> unchanged
--   no population at all                                  -> unchanged
-- "Unchanged" means exactly what the code returned before this rule.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-52s got %-12s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })
local realHeroProfile = NS.HeroProfile

local MINE, OTHER = 37, 38

-- The cast route is forced to refuse, as it did live: the point is what
-- happens when talent-level ground truth exists and casts cannot decide.
NS.SpecHeroSpells = function() return nil, {}, {} end

local function info(pop, samples)
    local prof = { spec = "Preservation", samples = samples or 25,
                   castSamples = 20, cpm = { ["355913"] = 10.7 },
                   heroPopulation = pop }
    NS.MyProfile = function() return prof, "Evoker:Preservation" end
    NS.CurrentHeroTree = function() return MINE, "Flameshaper" end
    local _p, _k, hi = realHeroProfile()
    return hi or {}
end

print("the whole field plays your tree")
local a = info({ [tostring(MINE)] = 25 })
check("mode", a.mode, "hero")
check("established by population", a.confidence, "population")
check("samples is the population count", a.samples, 25)
check("name carried", a.name, "Flameshaper")

print("the whole field plays your tree, but too few of them")
local b = info({ [tostring(MINE)] = 3 }, 3)
check("mode", b.mode, "thin")
check("samples", b.samples, 3)

print("the whole field plays the OTHER tree - unchanged")
local c = info({ [tostring(OTHER)] = 25 })
check("mode", c.mode, "unsegmented")

print("24 of 25 on your tree - still a mix, unchanged")
local d = info({ [tostring(MINE)] = 24, [tostring(OTHER)] = 1 })
check("mode", d.mode, "unsegmented")

print("no population recorded - unchanged")
local e = info(nil)
check("mode", e.mode, "unsegmented")

print("25 builds sampled, only 20 placed by trait data - unchanged")
-- Five parses the trait data could not place are still in the talent
-- histogram. They may be on either tree, so the field is not known to
-- be yours, and hero talents must not be unblinded on a guess.
local g = info({ [tostring(MINE)] = 20 }, 25)
check("mode", g.mode, "unsegmented")

print("numeric keys read the same as string keys")
local f = info({ [MINE] = 25 })
check("mode", f.mode, "hero")

print(failed == 0 and "harness_heropopulation: all passed"
    or ("harness_heropopulation: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
