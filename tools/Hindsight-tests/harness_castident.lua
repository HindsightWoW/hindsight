-- harness_castident.lua
--
-- When may the addon conclude that an unsegmented reference plays YOUR
-- hero tree?
--
-- The generator only emits hero buckets when two trees each clear two
-- parses. On raid bosses the field converges on one tree, so it emits
-- none - and the profile arrives "unsegmented", which the addon used
-- to treat as "mixed", which meant nothing on the tab could be scored.
-- An entire raid tier read "reference mixes both hero trees" when the
-- reference in fact mixed nothing at all.
--
-- CastIdent is the way out: if the reference's cast rates show your
-- tree and not the other, the reference plays your tree. The original
-- test demanded a full cast per minute from your tree before it would
-- say so, which a hero tree can rarely supply - hero talents mostly
-- modify existing spells rather than adding castable ones. A live
-- client reported 0.9/min across one spell, with ZERO of the other
-- tree's seventeen spells anywhere in twenty entries, and was refused.
--
-- What this pins is the shape of the new rule, and - more importantly
-- - the three cases where it must still refuse.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-52s got %-9s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local NS = M.mustLoad({ "Theme.lua", "Core.lua" })

-- Your tree owns 100..117, the other owns 200..216: eighteen and
-- seventeen spells, the counts the live client reported.
local MINE, OTHER = {}, {}
for i = 100, 117 do MINE[i] = true end
for i = 200, 216 do OTHER[i] = true end

-- A cast-rate table of twenty entries, of which most are baseline
-- spec spells belonging to neither tree - which is what a real one
-- looks like.
local function cpm(mineIds, otherIds, filler)
    local t = {}
    for _, id in ipairs(mineIds) do t[tostring(id)] = 0.9 end
    for _, id in ipairs(otherIds) do t[tostring(id)] = 0.9 end
    for i = 1, (filler or 19) do t[tostring(9000 + i)] = 4.0 end
    return t
end

local function ident(mineIds, otherIds, filler)
    NS.SpecHeroSpells = function() return "Archon", MINE, OTHER end
    local prof = { samples = 15, castSamples = 10,
                   cpm = cpm(mineIds, otherIds, filler) }
    return NS.CastIdentifiedTree and NS.CastIdentifiedTree(prof, "Archon")
end

print("the live case: one of yours, none of theirs, twenty entries")
local r = ident({ 100 }, {})
check("identified", r and r.mode, "hero")
check("named", r and r.name, "Archon")
check("flagged as by-exclusion", r and r.byExclusion, true)

print("still refused when the other tree is present at all")
-- The pre-existing ratio rule owns this case and must keep it: a
-- reference showing both trees is genuinely mixed.
local r2 = ident({ 100 }, { 200 })
check("not identified", r2 and r2.mode or nil, nil)

print("still refused when NEITHER tree appears")
-- Absence of the other tree proves nothing if your own is absent too.
-- Without this guard the reference would be credited to whoever asked,
-- which is the failure mode the whole hero system exists to prevent.
local r3 = ident({}, {})
check("not identified", r3 and r3.mode or nil, nil)

print("still refused when the table is too small to have an absence")
-- Nothing is missing from a table of three. Four entries, one of
-- yours: not enough for "the other tree is absent" to be a claim.
local r4 = ident({ 100 }, {}, 3)
check("not identified", r4 and r4.mode or nil, nil)

print("a reference that is loudly your tree still identifies")
-- The original rate path, unchanged: several of your spells at real
-- rates, none of theirs.
local r5 = ident({ 100, 101, 102 }, {})
check("identified", r5 and r5.mode, "hero")


print("a cast-identified tree does not unblind hero talents on its own")
-- CastIdentifiedTree reads the CAST LOGS; the talent histogram comes
-- from the SAMPLED BUILDS, and the two are different populations. Ten
-- logged Archon players say nothing about the other five builds, so a
-- by-exclusion identification is re-checked here against the build
-- evidence itself.
do
    NS.AllHeroEntrySet = function() return { [100] = true, [200] = true } end
    NS.HeroEntrySet = function() return { [100] = true } end
    local byExcl = { mode = "hero", name = "Archon", byExclusion = true }
    local hard   = { mode = "hero", name = "Archon" }

    -- Profiles carry `nodes` keyed by talent id AS A STRING, read
    -- through NS.RefNodes - the shape BuildDiff uses. RefNodes treats a
    -- NUMERIC key as a list index and the value as the id, so a fixture
    -- written `[200] = 3` describes talent 3, not talent 200: the mixed
    -- case below passed for entirely the wrong reason until the keys
    -- were quoted. An earlier fixture invented an `entries` field
    -- that profiles do not have, which is how a check that iterated
    -- nothing still passed its tests.
    -- A build carrying an entry from the OTHER tree: stay blind.
    local mixed = { nodes = { ["200"] = 3 } }
    check("other tree in builds -> still blinded",
        NS.HeroBlindSet(byExcl, mixed) and true or false, true)

    -- Only your own tree in the builds: safe to compare hero talents.
    local clean = { nodes = { ["100"] = 12 } }
    check("only your tree -> hero talents compared",
        NS.HeroBlindSet(byExcl, clean) and true or false, false)

    -- A hard identification (real hero buckets) is unaffected: it was
    -- segmented by the generator from the builds themselves.
    check("segmented profile unaffected",
        NS.HeroBlindSet(hard, mixed) and true or false, false)


    -- Nothing recognised is not proof of absence. If the profile's
    -- histogram contains no hero entry this code can identify at all,
    -- the id spaces are not lining up - and "no other-tree entries
    -- found" is then a statement about the comparison failing, not
    -- about the builds. Blinded, and said out loud in /hind debug.
    NS.HeroEntrySet = function() return { [100] = true } end
    local unknown = { nodes = { ["7777"] = 9 } }
    check("no hero entries recognised -> blinded",
        NS.HeroBlindSet(byExcl, unknown) and true or false, true)
    check("and the basis is recorded",
        (NS.lastHeroBlind or ""):find("no hero entries recognised") ~= nil, true)

    -- Client could not report hero entries: blind rather than guess.
    NS.HeroEntrySet = function() return nil end
    check("no client hero set -> blinded",
        NS.HeroBlindSet(byExcl, clean) and true or false, true)
end

print(failed == 0 and "harness_castident: all passed"
    or ("harness_castident: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
