-- harness_majoritybucket.lua
--
-- ONE BUCKET IS NOT THE WHOLE SAMPLE.
--
-- The generator now emits a lone bucket for a field that is mostly one
-- hero tree (majority_tree_split): 24 Flameshaper parses, 1 Chronowarden
-- parse left out. HeroProfile had a shortcut written for split fields:
-- "every bucket is identified and all of them are yours, so the whole
-- sample is your tree" - and returned the WHOLE profile. With a lone
-- bucket that shortcut hands back the field with the outlier still in
-- it, and the generator fix does nothing.
--
-- Rules pinned here:
--   lone bucket on your tree, not covering the sample -> that bucket
--   buckets that DO cover the sample, all yours        -> whole profile
--                                                          (unchanged)
--   usual two-bucket split, one yours                  -> your bucket
--                                                          (unchanged)
--   lone bucket on the OTHER tree                      -> nomatch, and it
--                                                          says how many
--                                                          parses ARE yours
--   hero share on the tree header                      -> only when the
--                                                          reference splits

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-54s got %-12s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })
local realHeroProfile = NS.HeroProfile
NS.SpecHeroSpells = function() return nil, {}, {} end

local FS, CW = 37, 38
local FS_BUCKET = { sig = { 900 }, subTree = FS, samples = 24,
                    castSamples = 19, cpm = { ["355913"] = 10.9 } }
local CW_BUCKET = { sig = { 910 }, subTree = CW, samples = 6,
                    castSamples = 5, cpm = { ["355913"] = 9.1 } }

local function info(prof, sub, name)
    NS.MyProfile = function() return prof, "Evoker:Preservation" end
    NS.CurrentHeroTree = function() return sub, name end
    -- The client's hero entries, as harness_heroconfidence stubs them:
    -- HeroProfile asks for these before it reads any bucket.
    local own = (sub == FS) and { [900] = true } or { [910] = true }
    NS.HeroEntrySet = function() return own end
    NS.AllHeroEntrySet = function() return { [900] = true, [910] = true } end
    local _p, _k, hi, bucket = realHeroProfile()
    return hi or {}, bucket
end

local function prof(heroes, samples, pop)
    return { spec = "Preservation", samples = samples, castSamples = 20,
             cpm = { ["355913"] = 10.7 }, heroes = heroes,
             heroPopulation = pop }
end

print("lone Flameshaper bucket, 24 of 25, player on Flameshaper")
local p1 = prof({ FS_BUCKET }, 25, { ["37"] = 24, ["38"] = 1 })
local a, ab = info(p1, FS, "Flameshaper")
check("mode", a.mode, "hero")
check("compared against the bucket, not the field", a.bucket, FS_BUCKET)
check("bucket returned as fourth value", ab, FS_BUCKET)
check("samples are the bucket's", a.samples, 24)
check("route", a.confidence, "declared")

print("one bucket that covers the whole sample - unchanged")
local whole = { sig = { 900 }, subTree = FS, samples = 25,
                castSamples = 20, cpm = { ["355913"] = 10.7 } }
local b = info(prof({ whole }, 25, { ["37"] = 25 }), FS, "Flameshaper")
check("mode", b.mode, "hero")
check("whole profile, no bucket", b.bucket, nil)

print("ordinary two-bucket split - unchanged")
local c = info(prof({ FS_BUCKET, CW_BUCKET }, 30,
    { ["37"] = 24, ["38"] = 6 }), CW, "Chronowarden")
check("mode", c.mode, "hero")
check("the player's bucket", c.bucket, CW_BUCKET)

print("lone Flameshaper bucket, player on Chronowarden")
local d = info(p1, CW, "Chronowarden")
check("mode", d.mode, "nomatch")
check("says how many parses are on your tree", d.popMine, 1)

print("hero share on the tree header")
-- A readable loadout, the same stub harness_loadout uses: BuildDiff
-- returns nothing at all without one.
NS.MyTalents = function()
    return { nodes = { [900] = 1 }, entries = { [800] = 1 }, spells = {},
             nodeList = { 900 }, entryList = { 800 }, spellList = {},
             granted = 0 }
end
-- Control first: a real split must still carry its share, or the
-- check below proves nothing about the lone-bucket case.
local p2 = prof({ FS_BUCKET, CW_BUCKET }, 30, { ["37"] = 24, ["38"] = 6 })
NS.HeroProfile = function() return p2, "Evoker:Preservation",
    { mode = "hero", name = "Flameshaper", samples = 24,
      confidence = "declared", bucket = FS_BUCKET }, FS_BUCKET end
NS.MyProfile = function() return p2, "Evoker:Preservation" end
NS.InvalidateDiff("test")
local okc, dc = pcall(NS.BuildDiff)
check("control: a two-bucket split shows its share",
    okc and dc and dc.heroShare and dc.heroShare.pct, 80)

NS.HeroProfile = function() return p1, "Evoker:Preservation",
    { mode = "hero", name = "Flameshaper", samples = 24,
      confidence = "declared", bucket = FS_BUCKET }, FS_BUCKET end
NS.MyProfile = function() return p1, "Evoker:Preservation" end
NS.InvalidateDiff("test")
local ok, diff = pcall(NS.BuildDiff)
check("BuildDiff ran", ok, true)
check("no 100% share from a lone bucket", ok and diff and diff.heroShare, nil)

print(failed == 0 and "harness_majoritybucket: all passed"
    or ("harness_majoritybucket: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
