-- harness_otherbuild.lua
--
-- A pull recorded on another build is READ against that build, not
-- refused.
--
-- A player running six keys a night and respeccing for each one had
-- every pull refused. The reference is resolved from the LIVE
-- character, so a key recorded on Oracle was compared against whatever
-- they were wearing when they opened the window, and the addon
-- declined rather than mix two rotations.
--
-- The reasoning was right and the conclusion was wrong. An Oracle pull
-- is comparable - to the Oracle reference. Only the insistence on the
-- CURRENT build made it incomparable, and the screen said "nothing
-- recorded yet" about data that was recorded and correct.
--
-- Driven through NS.CurrentHeroTree and the override, because a copy
-- of the rule here would agree with itself and prove nothing.

local M = dofile("wowstub.lua")

local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-46s got %-12s want %s",
        ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end

local NS = M.mustLoad({ "Theme.lua", "Core.lua" })

print("the hero tree can be resolved from stored data")
-- BucketSubTree returns a DECLARED subtree id without consulting the
-- client, so a pull's stored buildKey is enough to pick its bucket.
NS.HeroTreeOverride = 20
NS.HeroTreeOverrideName = "Oracle"
local sub, name = NS.CurrentHeroTree()
check("the override is honoured", sub, 20)
check("and carries the name", name, "Oracle")

print("and the live client is used when there is no override")
NS.HeroTreeOverride, NS.HeroTreeOverrideName = nil, nil
local liveSub = NS.CurrentHeroTree()
-- Offline there is no client, so nil is the correct answer here. What
-- matters is that clearing the override RESTORES the live path rather
-- than leaving the stale value behind - a leaked override would make
-- every later comparison silently wrong.
check("the override does not leak", liveSub, nil)

print("a build key carries both halves")
-- "Priest:Discipline:20" - spec and subtree. If this pattern ever
-- changes, the comparison must refuse rather than guess, which is what
-- the unparseable branch is for.
local function parse(k)
    local spec, s = tostring(k):match("^(.*):(%d+)$")
    return spec, tonumber(s)
end
local sp, sb = parse("Priest:Discipline:20")
check("spec", sp, "Priest:Discipline")
check("subtree", sb, 20)
local bad = parse("Priest:Discipline")
check("an unparseable key yields nothing", bad, nil)

print("the source states the contract")
do
    local raw = io.open("Hindsight/Rotation.lua"):read("*a")
    local code = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        code[#code + 1] = cut and line:sub(1, cut - 1) or line
    end
    code = table.concat(code, "\n")
    -- Overrides must be restored immediately: nothing outside this one
    -- comparison may see them.
    check("the override is restored",
        code:find("NS.SpecKeyOverride = restoreSpec", 1, true) ~= nil, true)
    -- An unlabelled comparison against a build you are not wearing is
    -- two populations on one screen.
    check("the caller is told to label it",
        code:find("otherBuild = otherBuild", 1, true) ~= nil, true)
    -- No reference for that build is still a refusal. Showing the
    -- wrong bucket would be worse than showing nothing.
    check("a missing reference still refuses",
        code:find("There is no reference for that build", 1, true) ~= nil,
        true)
end

print("the pull records the build itself, deduplicated")
-- buildKey is spec plus subtree: enough to pick the reference bucket,
-- NOT enough to reconstruct what was talented, because two loadouts on
-- one hero tree share a key. Without the build itself, a past pull's
-- cast rates could be compared while BUILD had nothing to show - and
-- showing CURRENT talents beside an old pull's casts would be two
-- builds on one screen.
do
    local raw = io.open("Hindsight/Rotation.lua"):read("*a")
    local code = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        code[#code + 1] = cut and line:sub(1, cut - 1) or line
    end
    code = table.concat(code, "\n")

    -- Keyed by the loadout string: unique per loadout, already the
    -- addon's canonical form, and importable - so the snapshot doubles
    -- as "the build I ran that key on".
    check("a build pool exists",
        code:find("MythicMirrorDB.builds", 1, true) ~= nil, true)
    check("the pull references it",
        code:find("p.build = str", 1, true) ~= nil, true)
    -- Deduplicated: six keys on six builds cost six snapshots, not
    -- fifty-one.
    check("written only when absent",
        code:find("if not MythicMirrorDB.builds%[encoded%]") ~= nil, true)
    -- BOTH forms. The entry map is what a comparison consumes; the
    -- string is what a player can paste back in.
    check("the entry map is stored",
        code:find("entries = copy", 1, true) ~= nil, true)
    -- A snapshot failure must cost the snapshot and nothing else - the
    -- pull is already complete when this runs - AND must be visible. A
    -- bare pcall satisfied the first and failed the second: the feature
    -- that cannot be backfilled would quietly not record, with nothing
    -- on any screen saying so. NS.Guard writes to MythicMirrorDB.errors,
    -- which the self test already reports.
    -- NS.GuardED. This check read "NS.Guard(function()" and so pinned
    -- the 1.8.4 bug as the contract: Guard exists only on NS.MM, the
    -- call threw inside EndPull, and no pull saved for two releases -
    -- while this, the one check on the line, stayed green. A source
    -- check can confirm the right words are present; it cannot confirm
    -- they run. harness_pullsave drives a pull through EndPull for real.
    check("failures are contained",
        code:find("NS.Guarded(function()", 1, true) ~= nil, true)
    check("and recorded where the self test looks",
        code:find('"buildSnapshot"', 1, true) ~= nil, true)
    check("not swallowed by a bare pcall",
        code:find("pcall(function()", 1, true), nil)
end

print(failed == 0 and "harness_otherbuild: all passed"
    or ("harness_otherbuild: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
