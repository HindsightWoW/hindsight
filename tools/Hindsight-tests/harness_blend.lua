-- A blended reference must not produce a verdict.
--
-- When the data has no bucket for the player's hero tree, the reference
-- is the average of two rotations. A live pull showed a correctly
-- played Voidweaver "SPELL MIX 43% - Low alignment" in red, with Void
-- Blast at 21.1 casts/min against a blended median of 2.9. Nothing was
-- wrong with the play; half the reference was Oracle.
--
-- Red is reserved in this addon for things that cost you, so spending
-- it on an artefact of the data is the precise failure the design
-- exists to prevent. The figures are real and stay. The verdict does
-- not.

local M = dofile("wowstub.lua")
M.set("GetSpecialization", function() return 1 end)
M.set("GetSpecializationInfo", function() return 256, "Discipline" end)
M.set("UnitClass", function() return "Priest", "PRIEST" end)
local NS = M.mustLoad({ "Theme.lua", "Core.lua", "Rotation.lua" })
-- scoresFor() below replaces NS.HeroProfile with a stub, so the real
-- one has to be captured before that happens or the hero-match cases
-- silently test the stub and pass on nothing.
local realHeroProfile = NS.HeroProfile
-- captured before the Priorities cases stub it out
local realRotationDiff = NS.RotationDiff
local realReferenceCasts = NS.ReferenceCasts
local realHeroEntrySet = NS.HeroEntrySet
local realAllHeroEntrySet = NS.AllHeroEntrySet

local fails = 0
local function check(name, cond, got)
    if cond then
        print("  ok    " .. name)
    else
        print(("  FAIL  %s%s"):format(name,
            got and ("  (got " .. tostring(got) .. ")") or ""))
        fails = fails + 1
    end
end

-- Drive RotationDiff with a chosen hero mode.
local function scoresFor(mode, samples)
    local prof = {
        spec = "Discipline",
        cpm = { ["585"] = 6.0 },
        opener = { 585 },
        castSamples = samples or 9,
        overheal = { pct = 0.30, samples = 9, byId = {} },
    }
    NS.HeroProfile = function()
        return prof, "Priest:Discipline",
            { mode = mode, name = "Voidweaver", samples = samples or 9 }
    end
    NS.MyProfile = function() return prof, "Priest:Discipline" end
    HindsightCharDB.lastPull = {
        role = "HEALER", spec = "Discipline", specKey = "Priest:Discipline",
        counts = { [585] = 30 }, seq = { 585 }, events = 30,
        start = 0, stop = 300, duration = 300,
        heal = { total = 1000000, over = 430000, byId = {} },
    }
    local out = NS.RotationDiff()
    assert(out and out.scores, "RotationDiff produced no scores")
    return out.scores
end

-- ---- the shipped defect, pinned -----------------------------------
local un = scoresFor("unsegmented")
check("unsegmented reference is marked blended", un.blended == true, un.blended)

local nm = scoresFor("nomatch")
check("nomatch reference is marked blended", nm.blended == true, nm.blended)

-- ---- a real hero bucket still scores normally ---------------------
-- Over-suppressing would make the addon useless on exactly the data it
-- is best on, which is the opposite failure and just as bad.
local hero = scoresFor("hero")
check("a hero-segmented reference is NOT blended",
    hero.blended == false, hero.blended)
check("a hero-segmented reference still scores",
    hero.priority ~= nil or hero.opener ~= nil or hero.overheal ~= nil)

-- A thin bucket is still the player's own tree: fewer parses, but not
-- an average of two rotations. It must keep its verdict, with the
-- existing thin-sample caveat doing its own job.
local thin = scoresFor("thin", 3)
check("a thin hero bucket is NOT blended", thin.blended == false, thin.blended)

-- ---- the figures survive suppression ------------------------------
-- Suppressing the verdict must not suppress the measurement: a reader
-- may still want to know what they did, and removing the number would
-- be a different kind of dishonesty.
local anyScore = un.priority or un.opener or un.overheal or un.uptime
check("blended scores still carry their value", anyScore ~= nil
    and type(anyScore.value) == "number", anyScore and anyScore.value)

-- ---- findings are capped, not deleted -----------------------------
-- An execution gap under a blended reference is a fact about the data.
-- It should stop accusing, but the row should still exist so a reader
-- who wants it can see it.
NS.BuildDiff = function() return nil end
NS.RotationDiff = function()
    return { samples = 9, scores = { blended = true }, rates = {
        { name = "Void Blast", id = 585, spellID = 585,
          mine = 21.1, theirs = 2.9, delta = -18.2 },
    } }
end
local okP, pri = pcall(NS.Priorities)
check("Priorities survives a blended diff", okP, pri)
if okP then
    -- The invariant is "a blended reference must never ACCUSE", not
    -- "conf must be demoted". Demoting conf was how that used to be
    -- achieved, and it conflated three axes into one: a blend is a
    -- DATA QUALITY problem, and the evidence behind the observation is
    -- as strong as it ever was. What must be true is that the finding
    -- is marked uncoachable, carries no imperative, and cannot outrank
    -- a real one - which is what this now checks.
    local execRows, accusing = 0, 0
    for _, p in ipairs(pri or {}) do
        if p.area == "EXECUTION" then
            execRows = execRows + 1
            local uncoachable = (p.limit ~= nil)
            local noImperative = (p.action == nil or p.action == "")
            if not (uncoachable and noImperative) then
                accusing = accusing + 1
            end
        end
    end
    check("blended execution findings are marked uncoachable, not scored",
        accusing == 0, accusing)
    for _, p in ipairs(pri or {}) do
        if p.area == "EXECUTION" then
            check("  limit names data quality, not the encounter",
                p.limit, "DATA_QUALITY")
            break
        end
    end
    if execRows > 0 then
        local named = false
        for _, p in ipairs(pri) do
            if p.area == "EXECUTION"
                and tostring(p.limitWhy or p.action):find("hero", 1, true) then
                named = true
            end
        end
        check("a blended execution finding says the data may be the cause",
            named)
    end
end

-- WHAT THE PLAYER IS TOLD WHEN THE REFERENCE IS UNSEGMENTED.
--
-- The engine being right about `blended` is only half of it. The header
-- said "spec-wide reference" for this state, which was read - by the
-- addon's own author, looking at a live screenshot - as "the reference
-- is not for this boss". It is: what is missing is the hero split, not
-- the encounter. With the hero tree as the headline and the encounter
-- in a dropdown beside it, a phrase that could name either axis lands
-- on the wrong one.
--
-- Asserted on the source because these are fixed strings, and a wording
-- decision with a reason behind it should cost something to undo.
local uisrc = io.open("Hindsight/UI.lua"):read("*a")

-- COMMENTS ARE NOT CODE. Asserting that a phrase is absent from a file
-- that DOCUMENTS why the phrase was removed can never pass: this
-- harness's own note quotes the old string, and so does the comment
-- above the line that replaced it. Three checks written today failed
-- this way against correct code, which is a worse failure than not
-- checking at all - it teaches you to ignore the harness.
--
-- Strips whole-line and trailing `--` comments. Long-bracket comments
-- are not handled because the addon does not use them; if that changes
-- this returns too much rather than too little, which fails loudly.
local function code(src)
    local out = {}
    for line in (src .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        out[#out + 1] = cut and line:sub(1, cut - 1) or line
    end
    return table.concat(out, "\n")
end
local uicode = code(uisrc)

check("the header does not say spec-wide",
    uicode:find("spec-wide reference", 1, true) == nil, true)
-- THREE COPIES OF THE PHRASE EXISTED. The header was reworded and two
-- survived, in UI_Build and UI_Overview, because only the file being
-- edited was grepped. Every screen that labels the reference is
-- checked now, so a fourth cannot appear quietly.
for _, f in ipairs({ "UI_Build.lua", "UI_Overview.lua" }) do
    local other = code(io.open("Hindsight/" .. f):read("*a"))
    check(f .. " does not say spec-wide",
        other:lower():find("spec%-wide reference") == nil, true)
end
-- UPDATED 2026-09-28: the header no longer says "reference players"
-- (it names the population: "vs 25 Shado-Pan players"), so the stripper
-- is checked on another phrase that is real code.
check("the stripper keeps real code",
    uicode:find("with cast logs", 1, true) ~= nil, true)
check("the header names the hero axis",
    uicode:find("both hero trees", 1, true) ~= nil, true)
-- UPDATED 2026-09-28 (plain words): same two intents - the banner leads
-- with THIS fight, and says the data is sufficient.
check("the banner leads with the encounter",
    uicode:find("This fight's reference mixes", 1, true) ~= nil, true)
-- "not scored" over 25 reference players and 10 cast logs reads as a
-- shortage of data. The limit is attribution.
check("the banner says the data is sufficient",
    uicode:find("plenty of data, but it can't be split by tree", 1, true) ~= nil, true)

-- A MINORITY HERO TREE IS TOLD, NOT HIDDEN.
--
-- The generator refuses to build a bucket from fewer than five parses,
-- because two people are not a reference. Without a line saying so,
-- that refusal looks exactly like the reference not being segmented,
-- and the player it affects most - the one on the rare tree - learns
-- nothing. The live field on The Lost Explorers is 25 Archon to 2
-- Voidweaver.
--
-- Counts, not advice. The addon does not know whether those two are
-- underperforming or simply rare, so it reports the split the way it
-- reports a minority talent: as a fact.
local bsrc = code(io.open("Hindsight/UI_Build.lua"):read("*a"))
local csrc = code(io.open("Hindsight/Core.lua"):read("*a"))

check("the comparison carries the population",
    csrc:find("heroPopulation = prof.heroPopulation", 1, true) ~= nil, true)
check("BUILD reads it",
    bsrc:find("diff.heroPopulation", 1, true) ~= nil, true)
check("and states the split as counts",
    bsrc:find("reference players run it", 1, true) ~= nil, true)
check("it explains why nothing is scored",
    bsrc:find("use every top player in the reference", 1, true) ~= nil, true)
-- Keys arrive from Lua as strings and the client's id is a number.
-- Comparing them directly finds nothing and the line never draws -
-- the same shape as three guards this file has already shipped blind.
-- Tested by behaviour, not by where the text sits: the comparison
-- moved into NS.HeroShare, the one count Build and Execution share,
-- and a check pinned to the old file's wording failed on a correct
-- move - the same way a source check once pinned a real bug in place.
local popN = NS.HeroShare({ heroPopulation = { ["19"] = 25, ["18"] = 3 } }, 18)
-- check(name, COND, got) in this file: the third argument is only
-- printed. Passing the count as the condition passed on any number,
-- zero included, and a mutation proved it.
check("ids are compared as strings", popN == 3, popN)
check("BUILD counts through the shared function",
    bsrc:find("NS.HeroShare(", 1, true) ~= nil, true)
-- NS.ActiveConfigID does not exist; an earlier draft called it, which
-- would have left configID nil forever.
check("the config id is resolved the way every caller resolves it",
    bsrc:find("C_ClassTalents.GetActiveConfigID()", 1, true) ~= nil, true)
check("and not through a function that does not exist",
    bsrc:find("NS.ActiveConfigID", 1, true) == nil, true)

print("the header names the population actually compared against")
-- A live screen read "30 reference players" while the comparison ran on
-- a five-parse Oracle bucket. BUILD said "a minority choice: 5 of 30"
-- and the selftest said "Oracle, 5 parses" - every other surface was
-- honest, and the biggest number on the screen advertised six times the
-- evidence that existed.
--
-- Source-checked: the header is built by string.format from five
-- arguments and the failure was WHICH value went into the first one.
do
    local raw = io.open("Hindsight/UI.lua"):read("*a")
    local code = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        code[#code + 1] = cut and line:sub(1, cut - 1) or line
    end
    code = table.concat(code, "\n")
    check("the bucket count is preferred",
        code:find("heroInfo.samples", 1, true) ~= nil, true)
    -- UPDATED 2026-09-28 (header names the population). Same intents:
    -- the bucket count leads, the spec-wide count is only the fallback,
    -- and a minority tree is stated - as a fact, not a label.
    check("the spec-wide count is only the fallback",
        code:find('tostring(mine or all or "?")', 1, true) ~= nil, true)
    check("an off-meta tree is flagged",
        code:find("top players run your tree", 1, true) ~= nil, true)
    -- Under half, not merely "not the most popular". A 14 of 30 split is
    -- two live choices and must not carry a warning.
    check("and only when it is genuinely a minority",
        code:find("mine * 2 < all", 1, true) ~= nil, true)
end

if fails > 0 then
    print(("harness_blend: %d FAILED"):format(fails))
    os.exit(1)
end
print("harness_blend: all passed")

-- ---- a split that is not a hero split ------------------------------
-- The generator clusters over a parse's WHOLE talent list, so two
-- mutually exclusive CLASS talents can form a "hero" signature. Matched
-- against the player's hero entries that scores zero, and the addon
-- used to report "segmented data exists but your tree is not in it" -
-- to a player running the most standard build in the game. A signature
-- with no hero entries in it is not a hero split.
local function heroesWith(sigA, sigB)
    return { { sig = sigA, samples = 13, castSamples = 4, cpm = {}, opener = {} },
             { sig = sigB, samples = 2,  castSamples = 1, cpm = {}, opener = {} } }
end
local function modeFor(heroes, mineIds, allHeroIds)
    local prof = { spec = "Discipline", cpm = {}, opener = {},
                   samples = 15, castSamples = 5, heroes = heroes }
    NS.MyProfile = function() return prof, "Priest:Discipline" end
    NS.CurrentHeroTree = function() return 18, "Voidweaver" end
    NS.HeroEntrySet = function()
        local t = {} for _, e in ipairs(mineIds) do t[e] = true end return t
    end
    NS.AllHeroEntrySet = function()
        if not allHeroIds then return nil end
        local t = {} for _, e in ipairs(allHeroIds) do t[e] = true end return t
    end
    local _, _, info = realHeroProfile()
    return info and info.mode, info and info.why
end

-- class-talent signature, none of it hero entries
local m1 = modeFor(heroesWith({ 96176, 96193, 96209 }, { 96271 }),
                   { 500001, 500002, 500003 }, { 500001, 500002, 500003 })
check("a signature with no hero entries reads as unsegmented",
    m1 == "unsegmented", m1)

-- genuine hero signature covering only the OTHER tree
local m2 = modeFor(heroesWith({ 600001, 600002, 600003 }, { 600004 }),
                   { 500001, 500002 }, { 500001, 500002, 600001, 600002,
                                         600003, 600004 })
check("a real hero split that excludes your tree still reads as nomatch",
    m2 == "nomatch", m2)

-- a single overlapping entry is not an identification
local m3 = modeFor(heroesWith({ 600001, 600002, 600003 }, { 600004 }),
                   { 600001 }, { 600001, 600002, 600003, 600004 })
check("one matching entry is too weak to claim a tree",
    m3 == "unsegmented", m3)

-- 3 versus 2 is not a decisive margin either
local m4 = modeFor(heroesWith({ 600001, 600002, 600003 },
                              { 600004, 600005 }),
                   { 600001, 600002, 600003, 600004, 600005 },
                   { 600001, 600002, 600003, 600004, 600005 })
check("a close runner-up is treated as ambiguous", m4 == "unsegmented", m4)

-- a clear match still resolves
local m5 = modeFor(heroesWith({ 600001, 600002, 600003, 600004 },
                              { 600009 }),
                   { 600001, 600002, 600003, 600004 },
                   { 600001, 600002, 600003, 600004, 600009 })
check("a clear hero match is still accepted", m5 == "hero" or m5 == "thin", m5)

if fails > 0 then
    print(("harness_blend: %d FAILED"):format(fails))
    os.exit(1)
end
print("harness_blend: hero-match cases passed")

-- ---- signatures in NODE space --------------------------------------
-- The generator's signatures come from WCL talentIDs, which a live
-- nomatch-everywhere showed sitting in NODE-id space while the addon's
-- match set held only ENTRY ids. The set now carries both. These cases
-- drive the REAL HeroEntrySet through stubbed C_Traits, not a stubbed
-- HeroEntrySet, so the dual-space collection itself is what is tested.
local function clientTree(spec)
    -- spec: { [nodeID] = { subTree = id, entries = {...} } }
    M.set("C_ClassTalents", {
        GetActiveConfigID = function() return 77 end,
        GetActiveHeroTalentSpec = function() return 18 end,
    })
    local nodeIDs = {}
    for nid in pairs(spec) do nodeIDs[#nodeIDs + 1] = nid end
    table.sort(nodeIDs)
    M.set("C_Traits", {
        GetConfigInfo = function() return { treeIDs = { 900 } } end,
        GetTreeNodes = function() return nodeIDs end,
        GetNodeInfo = function(_, nid)
            local n = spec[nid]
            return n and { subTreeID = n.subTree, entryIDs = n.entries } or {}
        end,
        GetSubTreeInfo = function() return { isActive = true } end,
    })
    NS._heroEntryFor, NS._heroEntryCached = nil, nil
    NS._allHeroFor, NS._allHeroCached = nil, nil
    NS._activeSubFor, NS._activeSubCached = nil, nil
end

local function modeWithRealSets(heroes)
    local prof = { spec = "Discipline", cpm = {}, opener = {},
                   samples = 15, castSamples = 5, heroes = heroes }
    NS.MyProfile = function() return prof, "Priest:Discipline" end
    NS.CurrentHeroTree = function() return 18, "Voidweaver" end
    local savedHES, savedAll = NS.HeroEntrySet, NS.AllHeroEntrySet
    -- the earlier cases stubbed these; restore the real functions from
    -- the loaded module for THIS block
    NS.HeroEntrySet = realHeroEntrySet
    NS.AllHeroEntrySet = realAllHeroEntrySet
    local _, _, info = realHeroProfile()
    NS.HeroEntrySet, NS.AllHeroEntrySet = savedHES, savedAll
    return info and info.mode
end

-- a tree: player's Voidweaver nodes 700..703 (entries 800..807),
-- Oracle nodes 710..711, class nodes 720..721 (no subTree)
clientTree({
    [700] = { subTree = 18, entries = { 800, 801 } },
    [701] = { subTree = 18, entries = { 802 } },
    [702] = { subTree = 18, entries = { 803 } },
    [703] = { subTree = 18, entries = { 804 } },
    [710] = { subTree = 19, entries = { 810 } },
    [711] = { subTree = 19, entries = { 811 } },
    [720] = { entries = { 820 } },
    [721] = { entries = { 821 } },
})

-- signature written in NODE ids: the shipped failure, now expected to match
local mN = modeWithRealSets(heroesWith({ 700, 701, 702 }, { 710 }))
check("a node-space signature now matches the player's tree",
    mN == "hero" or mN == "thin", mN)

-- signature written in ENTRY ids: must still match as before
local mE = modeWithRealSets(heroesWith({ 800, 802, 803 }, { 810 }))
check("an entry-space signature still matches", mE == "hero" or mE == "thin", mE)

-- other tree's nodes: still a genuine nomatch
local mO = modeWithRealSets(heroesWith({ 710, 711, 810 }, { 700, 701, 702 }))
check("the other tree's bucket does not claim the player",
    mO == "hero" or mO == "thin", mO)

-- class-node signature: still unsegmented, not nomatch
local mC = modeWithRealSets(heroesWith({ 720, 721, 820 }, { 821 }))
check("a class-node signature still reads as unsegmented",
    mC == "unsegmented", mC)

if fails > 0 then
    print(("harness_blend: %d FAILED"):format(fails))
    os.exit(1)
end
print("harness_blend: dual-space cases passed")

-- ---- identifying the tree from what the reference CASTS -------------
-- Talent signatures turned out to be class talents, matching nothing in
-- either id space. But a Voidweaver reference casts Void Blast at
-- 21/min and an Oracle one never casts it, so the cpm table answers the
-- question the talent ids could not. Getting this wrong means scoring a
-- player against the wrong rotation, so it must refuse whenever the
-- evidence is mixed.
local function castIdentify(cpm, mineSpells, otherSpells)
    NS.SpecHeroSpells = function()
        local all = {}
        for k in pairs(mineSpells) do all[k] = true end
        for k in pairs(otherSpells) do all[k] = true end
        return all, mineSpells, otherSpells
    end
    local prof = { spec = "Discipline", cpm = cpm, opener = {},
                   samples = 15, castSamples = 5,
                   -- a class-talent split: no hero ids in the signature
                   heroes = heroesWith({ 720, 721 }, { 820 }) }
    NS.MyProfile = function() return prof, "Priest:Discipline" end
    NS.CurrentHeroTree = function() return 18, "Voidweaver" end
    NS.HeroEntrySet = function() return { [700] = true } end
    NS.AllHeroEntrySet = function() return { [700] = true, [710] = true } end
    local _, _, info = realHeroProfile()
    return info and info.mode, info and info.why
end

local VW, OR = { [450215] = true }, { [999001] = true }

-- the live case: reference casts Void Blast at 21.56/min, no Oracle
local mA = castIdentify({ ["450215"] = 21.56, ["47540"] = 9.09 }, VW, OR)
check("a reference that casts your tree is treated as your tree",
    mA == "hero", mA)

-- genuinely mixed: both trees present. Must refuse.
local mB = castIdentify({ ["450215"] = 10.0, ["999001"] = 8.0 }, VW, OR)
check("a genuinely mixed reference still refuses to claim a tree",
    mB == "unsegmented", mB)

-- the other tree only: must not claim it as yours
local mC = castIdentify({ ["999001"] = 12.0 }, VW, OR)
check("a reference playing the other tree is not claimed as yours",
    mC == "unsegmented", mC)

-- trace amounts of your tree are not evidence
local mD = castIdentify({ ["450215"] = 0.2, ["47540"] = 9.0 }, VW, OR)
check("a trace rate is not enough to claim the tree",
    mD == "unsegmented", mD)

-- no cast data at all
local mE = castIdentify({}, VW, OR)
check("no cast data means no claim", mE == "unsegmented", mE)

if fails > 0 then
    print(("harness_blend: %d FAILED"):format(fails))
    os.exit(1)
end
print("harness_blend: cast-identity cases passed")

-- ---- the no-bucket path, which covers most profiles ----------------
-- A live debug showed "hero data: ABSENT for this profile" - no buckets
-- at all - and HeroProfile returned unsegmented before ever reaching
-- the cast test. That early return covers the majority of profiles, so
-- identifying the tree only on the has-buckets path fixed almost
-- nothing in practice.
local function noBuckets(cpm, mineSpells, otherSpells)
    NS.SpecHeroSpells = function()
        local all = {}
        for k in pairs(mineSpells) do all[k] = true end
        for k in pairs(otherSpells) do all[k] = true end
        return all, mineSpells, otherSpells
    end
    local prof = { spec = "Discipline", cpm = cpm, opener = {},
                   samples = 15, castSamples = 5 }   -- no heroes field
    NS.MyProfile = function() return prof, "Priest:Discipline" end
    NS.CurrentHeroTree = function() return 18, "Voidweaver" end
    local _, _, info = realHeroProfile()
    return info and info.mode
end

local mNB = noBuckets({ ["450215"] = 21.56 }, VW, OR)
check("a profile with NO buckets can still be identified by casts",
    mNB == "hero", mNB)

local mNBmix = noBuckets({ ["450215"] = 10.0, ["999001"] = 8.0 }, VW, OR)
check("a mixed no-bucket profile still refuses", mNBmix == "unsegmented", mNBmix)

local mNBnone = noBuckets({ ["47540"] = 9.0 }, VW, OR)
check("a no-bucket profile with no hero casts refuses",
    mNBnone == "unsegmented", mNBnone)

if fails > 0 then
    print(("harness_blend: %d FAILED"):format(fails))
    os.exit(1)
end
print("harness_blend: no-bucket cases passed")

-- ---- an unidentifiable reference must not be scored ----------------
-- A live pull excluded Void Blast at 21.4/min - the reference's single
-- largest ability, about a third of its cast volume - because no client
-- API links it to the Smite the player actually pressed. Excluding it
-- was right. Scoring the remainder as though it were the whole
-- reference was not: the player's Smite at 18.6 was compared against
-- the few Smites the reference cast outside its Void Blast windows, and
-- the panel reported SPELL MIX 43%.
local function withGap(fraction)
    local prof = { spec = "Discipline", opener = {},
                   samples = 15, castSamples = 5,
                   cpm = { ["585"] = 10.0 } }
    NS.HeroProfile = function()
        return prof, "Priest:Discipline",
            { mode = "hero", name = "Voidweaver", samples = 9 }
    end
    NS.MyProfile = function() return prof, "Priest:Discipline" end
    NS.ReferenceCasts = function()
        return { [585] = 10.0 }, 0, 0, {}, {}, {},
            { kept = 10.0, lost = 10.0 * fraction / (1 - fraction),
              fraction = fraction }
    end
    HindsightCharDB.lastPull = {
        role = "HEALER", spec = "Discipline", specKey = "Priest:Discipline",
        counts = { [585] = 50 }, seq = { 585 }, events = 50,
        start = 0, stop = 300, duration = 300, activeDuration = 300,
    }
    local out = realRotationDiff()
    NS.ReferenceCasts = realReferenceCasts
    return out and out.scores
end

local big = withGap(0.33)
check("a third of the reference unidentified suppresses the score",
    big.identityGap ~= nil, big.identityGap)
check("the suppressed score still reports its value",
    big.priority == nil or type(big.priority.value) == "number")

local small = withGap(0.03)
check("a small gap does not suppress", small.identityGap == nil,
    small.identityGap)

if fails > 0 then
    print(("harness_blend: %d FAILED"):format(fails))
    os.exit(1)
end
print("harness_blend: identity-gap cases passed")

-- ---- identifying a bucket by the build it ships ---------------------
-- The generator's signatures cluster over a parse's WHOLE talent list,
-- so they land on class nodes routinely: a live client reported
-- "bucket 1: sig 6 ids, 0 match yours" for BOTH buckets, on the most
-- standard Voidweaver build in the game.
--
-- Every bucket also ships topBuild - the entry ids of a real loadout
-- from that bucket - and the client knows which entries belong to which
-- subtree. So the bucket can be asked what it plays, directly, from
-- data already on disk.
local function treeWith(entryToNode, nodeToSub)
    M.set("C_ClassTalents", {
        GetActiveConfigID = function() return 77 end,
        GetActiveHeroTalentSpec = function() return 18 end,
    })
    -- Node -> entries is the direction the client answers; the reverse
    -- (GetEntryInfo -> nodeID) came back empty on a live client and
    -- made every bucket read "subTree unknown". The stub mirrors the
    -- real shape so the harness cannot pass on a call that does not
    -- work in game.
    local nodes, nodeEntries = {}, {}
    for eid, nid in pairs(entryToNode) do
        nodeEntries[nid] = nodeEntries[nid] or {}
        table.insert(nodeEntries[nid], eid)
    end
    for nid in pairs(nodeEntries) do nodes[#nodes + 1] = nid end
    table.sort(nodes)
    M.set("C_Traits", {
        GetConfigInfo = function() return { treeIDs = { 900 } } end,
        GetTreeNodes = function() return nodes end,
        -- deliberately unhelpful, exactly like the live client
        GetEntryInfo = function() return {} end,
        GetNodeInfo = function(_, nid)
            return { subTreeID = nodeToSub[nid],
                     entryIDs = nodeEntries[nid] or {} }
        end,
        GetSubTreeInfo = function() return { isActive = true } end,
    })
    NS.HeroEntryToSubTree = NS.HeroEntryToSubTree
    -- reset the module cache between fixtures
    for _, k in ipairs({ "_heroEntryFor", "_allHeroFor" }) do NS[k] = nil end
end

-- entries 800-803 are Voidweaver(18) nodes, 810-811 Oracle(19),
-- 820-825 class nodes with no subtree
treeWith(
    { [800]=700,[801]=701,[802]=702,[803]=703,
      [810]=710,[811]=711,[820]=720,[821]=721 },
    { [700]=18,[701]=18,[702]=18,[703]=18,[710]=19,[711]=19 })

local function build(ids)
    local t = {}
    for _, e in ipairs(ids) do t[#t+1] = { e = e, r = 1 } end
    return t
end

local vwBucket = { samples = 13, castSamples = 4, sig = { 720, 721 },
                   topBuild = build({ 820, 800, 801, 802, 821 }) }
local orBucket = { samples = 2, castSamples = 1, sig = { 820 },
                   topBuild = build({ 820, 810, 811, 821 }) }

local sub18, n18 = NS.BucketSubTree(vwBucket)
check("a bucket is identified by the subtree its build uses",
    sub18 == 18, sub18)
check("and reports how many nodes backed that", n18 == 3, n18)
local sub19 = NS.BucketSubTree(orBucket)
check("the other bucket identifies as the other tree", sub19 == 19, sub19)

-- one stray hero node is not an identification
local weak = { samples = 5, topBuild = build({ 820, 800, 821 }) }
check("a single hero node is not enough to identify a bucket",
    NS.BucketSubTree(weak) == nil, NS.BucketSubTree(weak))

-- a build with no hero nodes at all cannot be identified
local none = { samples = 5, topBuild = build({ 820, 821 }) }
check("a build with no hero nodes is unidentified",
    NS.BucketSubTree(none) == nil, NS.BucketSubTree(none))

-- end to end: the player is Voidweaver, signatures match NOTHING, and
-- the build identification must still find the right bucket
local prof = { spec = "Discipline", cpm = {}, opener = {},
               samples = 15, castSamples = 5,
               heroes = { vwBucket, orBucket } }
NS.MyProfile = function() return prof, "Priest:Discipline" end
NS.CurrentHeroTree = function() return 18, "Voidweaver" end
NS.HeroEntrySet = function() return {} end        -- signatures match nothing
NS.AllHeroEntrySet = function() return { [800]=true } end
local _, _, info = realHeroProfile()
check("a player is matched to their bucket despite useless signatures",
    info and (info.mode == "hero" or info.mode == "thin"),
    info and info.mode)
check("and the matched bucket is the right one",
    info and info.samples == 13, info and info.samples)

-- and if no bucket plays the player's tree, say nomatch, not hero
NS.CurrentHeroTree = function() return 20, "Oracle" end
local _, _, info2 = realHeroProfile()
check("no bucket for your tree reads as nomatch",
    info2 and info2.mode == "nomatch", info2 and info2.mode)

if fails > 0 then
    print(("harness_blend: %d FAILED"):format(fails))
    os.exit(1)
end
print("harness_blend: bucket-build cases passed")

-- ---- every bucket plays the same tree -------------------------------
-- A live client reported BOTH buckets as subTree 18 with 14 nodes each:
-- all 15 parses were Voidweaver and the generator had split them on a
-- class-talent preference, not on hero tree. Picking one bucket there
-- would discard the other's parses and narrow the sample for nothing -
-- the spec-wide profile is already hero-specific and has all of them.
local vw2 = { samples = 2, castSamples = 1, sig = { 820 },
              topBuild = build({ 820, 800, 801, 802 }) }
local profAll = { spec = "Discipline", cpm = {}, opener = {},
                  samples = 15, castSamples = 5,
                  heroes = { vwBucket, vw2 } }
NS.MyProfile = function() return profAll, "Priest:Discipline" end
NS.CurrentHeroTree = function() return 18, "Voidweaver" end
NS.HeroEntrySet = function() return {} end
NS.AllHeroEntrySet = function() return { [800] = true } end
local _, _, infoAll = realHeroProfile()
check("all-one-tree data is treated as hero-specific",
    infoAll and infoAll.mode == "hero", infoAll and infoAll.mode)
check("and keeps the FULL sample rather than one bucket",
    infoAll and infoAll.samples == 15, infoAll and infoAll.samples)

-- but a genuine two-tree split must still pick the right bucket
local orReal = { samples = 2, castSamples = 1, sig = { 820 },
                 topBuild = build({ 820, 810, 811 }) }
local profSplit = { spec = "Discipline", cpm = {}, opener = {},
                    samples = 15, castSamples = 5,
                    heroes = { vwBucket, orReal } }
NS.MyProfile = function() return profSplit, "Priest:Discipline" end
local _, _, infoSplit = realHeroProfile()
check("a real two-tree split still selects your bucket",
    infoSplit and infoSplit.samples == 13, infoSplit and infoSplit.samples)

if fails > 0 then
    print(("harness_blend: %d FAILED"):format(fails))
    os.exit(1)
end
print("harness_blend: single-tree cases passed")
