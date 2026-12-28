-- harness_castprofile.lua
--
-- CAST DATA IS SCORED AGAINST YOUR HERO TREE, NEVER THE BLEND.
--
-- HeroProfile returns the blend of both trees first when the client
-- DECLARES the tree, and Execution scored against it. An Archon Shadow
-- Priest in The Blinding Vale - an off-meta build, reported live - was
-- compared against a Mind Blast rate of 11.11 a minute: the blend's
-- Mind Blast plus Voidweaver's Void Blast, which folds into it as the
-- same button. The Archon field casts 6.04. The self test flagged it
-- as a Voidweaver ability in an Archon reference; Execution had been
-- silently scoring the same blend.
--
-- Driven on the shipped reference data, with the client stubbed to
-- declare each tree in turn.

local M = dofile("wowstub.lua")

local failed = 0
local function check(name, cond, got)
    if cond then
        print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

local declared = 19   -- Archon
M.set("UnitClass", function() return "Priest", "PRIEST", 5 end)
M.set("GetSpecialization", function() return 3 end)
M.set("GetSpecializationInfo", function() return 258, "Shadow" end)
M.set("C_ClassTalents", {
    GetActiveHeroTalentSpec = function() return declared end,
    GetActiveConfigID = function() return 1 end,
})
M.set("C_Traits", {
    GetSubTreeInfo = function()
        return { name = (declared == 19) and "Archon" or "Voidweaver",
                 isActive = true }
    end,
    GetConfigInfo = function() return { treeIDs = { 1 } } end,
})

local NS = M.mustLoad({ "SpecData.lua", "Theme.lua", "MM_Core.lua",
    "MM_Verdicts.lua", "MM_Analysis.lua", "MM_Session.lua", "Core.lua",
    "Encode.lua", "Rotation.lua" })
assert(type(NS.CastProfile) == "function", "NS.CastProfile is missing")

-- REWRITTEN (owner, Dec 28): was 12859, The Blinding Vale. On the Dec 28
-- data 7 of its 20 top Shadow Priests run Voidweaver, under the half of the
-- field a rate row needs (blueprint_fetch's CPM_MIN_SHARE), so its blend has no
-- Void Blast and the block below had nothing to pin. Ruby Life Pools has both
-- buckets (11 Voidweaver, 9 Archon) and a blend that keeps Void Blast
HindsightDB.encounter = "112521"   -- Ruby Life Pools
local function fresh()
    -- The talent/hero caches are keyed on config, which the stub never
    -- changes; clear them so switching trees is seen.
    NS._activeSubFor, NS._activeSubCached = nil, nil
    NS._names, NS._treeMap, NS._role = nil, nil, nil
end
local function refRate(prof, id)
    local ref = NS.ReferenceCasts(prof, {}, 5) or {}
    local r = ref[id] or ref[tostring(id)]
    return type(r) == "table" and (r.rate or r.theirs) or r
end
local function near(a, b) return a and b and math.abs(a - b) < 0.01 end

local MIND_BLAST, VOID_BLAST = 8092, "450983"

print("an Archon player is scored against the Archon field")
fresh()
local base, _, hero, bucket = NS.HeroProfile()
local cast = NS.CastProfile()
check("the client declared Archon", hero and hero.name == "Archon",
    hero and hero.name)
check("and the data has an Archon bucket", bucket and bucket.subTree == 19,
    bucket and bucket.subTree)
check("the blend carries Voidweaver's Void Blast",
    base.cpm[VOID_BLAST] ~= nil)
check("the scored profile does not", cast and cast.cpm[VOID_BLAST] == nil,
    cast and cast.cpm[VOID_BLAST])
local mb = refRate(cast, MIND_BLAST)
check("Mind Blast is the Archon field's 6.04, not 11.11",
    near(mb, bucket.cpm[tostring(MIND_BLAST)]), mb)
-- UPDATED 2026-09-27 (distinct-id rule). The blend used to read 11.11
-- for Mind Blast because Voidweaver's Void Blast was FOLDED into it.
-- Nothing folds now: the blend's Mind Blast is Mind Blast alone, and
-- Void Blast keeps its own rate. What this block pins is unchanged -
-- an Archon player is scored against the Archon bucket (6.04 above),
-- never against the blend.
check("the blend's Mind Blast is Mind Blast alone, not Void Blast added",
    refRate(base, MIND_BLAST) ~= nil
    and not near(refRate(base, MIND_BLAST), 11.11), refRate(base, MIND_BLAST))
check("and the blend keeps Void Blast as its own ability",
    refRate(base, tonumber(VOID_BLAST)) ~= nil, refRate(base, tonumber(VOID_BLAST)))
check("its sample size is the bucket's, not the blend's",
    cast.castSamples == bucket.castSamples, cast.castSamples)
check("what is not cast data still comes from the base",
    cast.loadout == base.loadout and cast.samples == base.samples)

print("a Voidweaver player is scored against the Voidweaver field")
declared = 18
fresh()
local _, _, vhero, vbucket = NS.HeroProfile()
local vcast = NS.CastProfile()
check("the client declared Voidweaver", vhero and vhero.name == "Voidweaver",
    vhero and vhero.name)
check("Void Blast is in their reference", vcast and vcast.cpm[VOID_BLAST] ~= nil)
check("from their own bucket", vcast and vcast.castSamples == vbucket.castSamples)
declared = 19

print("a tree with no cast logs is refused, not blended")
-- The off-meta tree has the thinnest bucket; blending is what
-- misrepresents it most. No data must read as no data.
fresh()
local realHP = NS.HeroProfile
NS.HeroProfile = function()
    local p, k, h, b = realHP()
    local empty = { samples = 4, subTree = 19 }
    local h2 = {}
    for kk, vv in pairs(h or {}) do h2[kk] = vv end
    h2.bucket = empty
    return p, k, h2, empty
end
local refused, _, _, why = NS.CastProfile()
check("nothing is scored", refused == nil)
check("and the reason names the tree", type(why) == "string"
    and why:find("No Archon cast logs", 1, true) ~= nil, why)
local rd, rwhy = NS.RotationDiff()
check("Execution refuses with that reason", rd == nil
    and type(rwhy) == "string" and rwhy:find("Archon", 1, true) ~= nil, rwhy)
NS.HeroProfile = realHP

print("data with no hero split and no population is scored whole")
-- Narrowed from "no hero split is scored whole": that faked an unsplit
-- Blinding Vale, whose players are 25 Archon to 25 Voidweaver, and an
-- even mix is exactly what must NOT be scored whole. With no population
-- recorded there is nothing to say who the players are, so the field
-- stands as before.
fresh()
NS.HeroProfile = function()
    local p, k = realHP()
    local q = {}
    for kk, vv in pairs(p) do q[kk] = vv end
    q.heroPopulation = nil
    return q, k, { mode = "unsegmented" }
end
local whole = NS.CastProfile()
check("the whole field is the reference", whole ~= nil
    and whole.cpm == realHP().cpm)
NS.HeroProfile = function()
    local p, k = realHP()
    return p, k, { mode = "unsegmented", name = "Archon" }
end
local even, _, evenHero = NS.CastProfile()
check("an even mix keeps its figures, unscored, with its split",
    even ~= nil and evenHero.pop and evenHero.pop.pctKind == "unknown",
    evenHero and evenHero.pop and evenHero.pop.pctKind)
NS.HeroProfile = realHP

print("Execution asks for the scored profile, at both entry points")
-- Source-checked because both calls sit behind a recorded pull; the
-- behaviour above is exercised directly. Scoped to RotationDiff's body
-- so a HeroProfile call elsewhere in the file cannot satisfy it.
do
    local src = assert(io.open("Hindsight/Rotation.lua")):read("*a")
    local s = src:find("function NS.RotationDiff()", 1, true)
    local e = s and src:find("\nfunction ", s + 1, true)
    local body = s and src:sub(s, e or #src) or ""
    local n = 0
    for _ in body:gmatch("NS%.CastProfile%(%)") do n = n + 1 end
    check("both entry points use CastProfile", n == 2, n)
    check("neither uses HeroProfile", body:find("NS.HeroProfile()", 1, true) == nil)
end

print("a proc form of a known spell is not foreign")
-- Surge of Insanity turns Mind Flay into Mind Flay: Insanity (391403).
-- The client does not report the proc id as known while the proc is
-- down; the self test failed on it although Execution already folds it
-- into Mind Flay.
do
    if NS.RegisterShippedRelations then pcall(NS.RegisterShippedRelations) end
    local realIPS, realISK = IsPlayerSpell, IsSpellKnown
    M.set("IsPlayerSpell", function(id) return id == 15407 end)
    M.set("IsSpellKnown", function() return false end)
    -- UPDATED 2026-09-27: Mind Flay: Insanity is its own ability now,
    -- recognised as a press of Mind Flay through the pressed_via link.
    check("Mind Flay: Insanity keeps its own id",
        NS.Canon and NS.Canon(391403) == 391403, NS.Canon and NS.Canon(391403))
    check("and is linked to the Mind Flay button for castability",
        NS.PressedVia and NS.PressedVia(391403) == 15407)
    check("so it counts as known", NS.RefSpellKnown(391403) == true)
    check("plain Mind Flay is known", NS.RefSpellKnown(15407) == true)
    -- Fireball: no link takes it to anything a priest knows. (Not
    -- Void Blast - it is pressed on Mind Blast's button, which a real
    -- Archon player knows, so it would pass here only because the stub
    -- does not.)
    check("an ability you really lack is still not known",
        NS.RefSpellKnown(133) == false)
    M.set("IsPlayerSpell", realIPS); M.set("IsSpellKnown", realISK)
end

print("an unsplit reference says whose figures they are")
-- Unsplit references keep the blended path (figures shown, not scored);
-- heroPopulation says which tree the top players run, and that becomes
-- a finding.
--
-- FIXTURES, NOT A SEASON (2026-09-28). This section read real shipped
-- encounters - "The Coiled Altar: 25 Archon, 3 Voidweaver", "Vashnik:
-- 25 Rider, 16 San'layn" - and the first rerun changed every one of
-- those fields, so the checks failed while the addon described the new
-- data correctly. Each scenario is now a test encounter with exactly the
-- population it is about, on a real profile of the right spec copied
-- from whichever encounter this season's data has it in. The wording
-- and confidence checks are unchanged.
local function DeepCopy(v)
    if type(v) ~= "table" then return v end
    local o = {}
    for k, x in pairs(v) do o[k] = DeepCopy(x) end
    return o
end
local function Fixture(eid, specKey, pop)
    local ids = {}
    for id, enc in pairs(NS.Reference.__byEncounter) do
        if type(enc) == "table" and type(enc[specKey]) == "table"
           and enc[specKey].cpm then
            ids[#ids + 1] = tostring(id)
        end
    end
    table.sort(ids)
    assert(ids[1], "no " .. specKey .. " profile anywhere in this season's data")
    local copy = DeepCopy(NS.Reference.__byEncounter[ids[1]][specKey])
    copy.heroes = nil                 -- unsplit: the path this section is about
    copy.heroPopulation = pop
    NS.Reference.__byEncounter[eid] = { __name = "Fixture " .. eid,
        __zone = "Test", __kind = "raid", [specKey] = copy }
end
Fixture("99001", "Priest:Shadow", { ["19"] = 25, ["18"] = 3 })   -- 25 Archon, 3 Voidweaver
Fixture("99002", "Priest:Shadow", { ["19"] = 25 })               -- 25 Archon, none else
Fixture("99003", "Priest:Shadow", { ["18"] = 25, ["19"] = 25 })  -- both at the cap
Fixture("99004", "Death Knight:Unholy", { ["31"] = 25, ["32"] = 16 }) -- a real mix
do
    local NAMES = { [18] = "Voidweaver", [19] = "Archon",
                    [31] = "Rider of the Apocalypse", [32] = "San'layn" }
    local function onTree(sub)
        declared = sub
        M.set("C_Traits", {
            GetSubTreeInfo = function(_, sid)
                return { name = NAMES[tonumber(sid)], isActive = (tonumber(sid) == sub) }
            end,
            GetConfigInfo = function() return { treeIDs = { 1 } } end,
        })
        fresh()
    end
    local function treeFinding()
        for _, p in ipairs(NS.Priorities() or {}) do
            if p.heroTree then return p end
        end
    end

    -- 25 Archon, 3 Voidweaver, no split.
    HindsightDB.encounter = "99001"
    onTree(18)
    local p, _, h = NS.CastProfile()
    check("a Voidweaver still sees the figures", p ~= nil)
    check("which stay on the unscored path", h and h.mode == "unsegmented",
        h and h.mode)
    check("with the split attached", h and h.pop and h.pop.mine == 3
        and h.pop.total == 28 and h.pop.topName == "Archon",
        h and h.pop and (h.pop.mine .. "/" .. h.pop.total .. " " .. tostring(h.pop.topName)))
    local f = treeFinding()
    check("the tree choice is a finding", f ~= nil)
    check("named for the tree the top players run",
        f and f.title == "Top players here run Archon", f and f.title)
    check("as an upper bound, since Archon filled its places",
        f and f.detail:find("At most 11% of top players here run Voidweaver", 1, true) ~= nil,
        f and f.detail)
    check("at high confidence", f and f.conf == "high", f and f.conf)
    onTree(19)
    check("an Archon there gets no tree finding", treeFinding() == nil)

    -- 25 Archon, no Voidweaver at all.
    HindsightDB.encounter = "99002"
    onTree(18)
    local f2 = treeFinding()
    check("nobody on your tree is said plainly", f2 and f2.detail:find(
        "None of the top players sampled here run Voidweaver; all 25 run Archon.",
        1, true) ~= nil, f2 and f2.detail)

    -- 25 and 25. Both at the selection cap, so the counts cannot say
    -- which tree is more common - no finding.
    HindsightDB.encounter = "99003"
    onTree(18)
    check("both trees at the cap: no claim either way", treeFinding() == nil)

    -- Unholy: 25 Rider, 16 San'layn - a real mix.
    M.set("UnitClass", function() return "Death Knight", "DEATHKNIGHT", 6 end)
    M.set("GetSpecialization", function() return 3 end)
    M.set("GetSpecializationInfo", function() return 252, "Unholy" end)
    NS._classFile, NS._className = nil, nil
    HindsightDB.encounter = "99004"
    onTree(32)
    local f3 = treeFinding()
    check("the minority of a real mix is told", f3 and f3.detail:find(
        "At most 39% of top players here run San'layn", 1, true) ~= nil,
        f3 and f3.detail)
    check("at medium confidence - 16 of 41 is not rare", f3 and f3.conf == "medium",
        f3 and f3.conf)
    onTree(31)
    check("the majority is not", treeFinding() == nil)
    M.set("UnitClass", function() return "Priest", "PRIEST", 5 end)
    M.set("GetSpecialization", function() return 3 end)
    M.set("GetSpecializationInfo", function() return 258, "Shadow" end)
    NS._classFile, NS._className = nil, nil
    HindsightDB.encounter = "112521"
    onTree(19)

    -- Recorded selection settings win over the inference: unstratified
    -- data (perTree = 0) means the counts ARE the field, so exact.
    NS.ReferenceMeta.perTree = 0
    HindsightDB.encounter = "99001"
    onTree(18)
    local f4 = treeFinding()
    check("unstratified counts are exact", f4 and f4.detail:find(
        "11% of top players here run Voidweaver (3 of 28)", 1, true) ~= nil,
        f4 and f4.detail)
    NS.ReferenceMeta.perTree = nil
    HindsightDB.encounter = "112521"
    onTree(19)
end

print(failed == 0 and "harness_castprofile: all passed"
    or ("harness_castprofile: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
